-- :AgentScriptValidate, :AgentScriptPreview, :AgentScriptPreviewEnd,
-- :AgentScriptPublish, :AgentScriptMcpActions, :AgentScriptMcpList, and
-- :AgentScriptTestRun, all through the Salesforce CLI. These talk to an
-- authenticated org.

local install = require('agentscript-nvim.install')

local M = {}

M.ns = vim.api.nvim_create_namespace('agentscript-sf')
M.test_ns = vim.api.nvim_create_namespace('agentscript-sf-test')
local prompt_ns = vim.api.nvim_create_namespace('agentscript-sf-prompt')

M.VALIDATE_TIMEOUT_MS = 120000
M.PUBLISH_TIMEOUT_MS = 180000
M.MCP_ACTIONS_TIMEOUT_MS = 120000
M.LIST_TIMEOUT_MS = 60000
M.TEST_RUN_TIMEOUT_MS = 660000
M.START_TIMEOUT_MS = 120000
M.SEND_TIMEOUT_MS = 60000
M.END_TIMEOUT_MS = 60000
-- How long quitting Neovim waits for open previews to end.
M.EXIT_WAIT_MS = 10000

M.INSTALL_DOC =
  'https://developer.salesforce.com/docs/atlas.en-us.sfdx_setup.meta/sfdx_setup/sfdx_setup_install_cli.htm'

local function notify(msg, level)
  vim.notify('agentscript-nvim: ' .. msg, level or vim.log.levels.INFO)
end

--- sf's human-readable errors wrap across lines and start with »; flatten.
function M.one_line(s)
  return vim.trim(((s or ''):gsub('»', ''):gsub('%s+', ' ')))
end

local one_line = M.one_line

--- Full path of sf on PATH, or nil. On Windows exepath() follows 'shell',
--- and with a POSIX shell it returns npm's extensionless sh script, which
--- can't be spawned; ask for the .cmd first.
---@return string?
function M.exe()
  local exe = vim.fn.has('win32') == 1 and vim.fn.exepath('sf.cmd') or ''
  exe = exe ~= '' and exe or vim.fn.exepath('sf')
  return exe ~= '' and exe or nil
end

local resolved -- { exe = <sf on PATH>, prefix = <argv that runs it> }

--- Resolve the argv prefix that runs sf. On Windows sf is a .cmd shim, and
--- cmd.exe cuts an argument at its first newline and re-parses its quotes,
--- so run sf's own node entry point (from `sf version --verbose`) instead.
---@param on_done fun(prefix: string[]?, err: string?)
function M.resolve(on_done)
  local exe = M.exe()
  if not exe then
    on_done(nil, 'sf not found on PATH; install the Salesforce CLI: ' .. M.INSTALL_DOC)
    return
  end
  -- An sf update can move run.js.
  if resolved and resolved.exe == exe and vim.uv.fs_stat(resolved.prefix[#resolved.prefix]) then
    on_done(resolved.prefix)
    return
  end
  if vim.fn.has('win32') == 0 then
    resolved = { exe = exe, prefix = { exe } }
    on_done(resolved.prefix)
    return
  end
  install.system({ exe, 'version', '--verbose', '--json' }, {}, M.SEND_TIMEOUT_MS, function(res)
    local ok, v = pcall(vim.json.decode, res.stdout or '')
    local root = ok and type(v) == 'table' and v.rootPath
    local run
    for _, name in ipairs(root and { 'run.js', 'run' } or {}) do
      local p = vim.fs.joinpath(root, 'bin', name)
      if vim.uv.fs_stat(p) then
        run = p
        break
      end
    end
    if not run then
      local why = one_line(res.stderr)
      on_done(nil, "could not find sf's run.js via `sf version --verbose`" .. (why ~= '' and ': ' .. why or ''))
      return
    end
    local node = vim.fs.joinpath(root, 'bin', 'node.exe')
    resolved = { exe = exe, prefix = { vim.uv.fs_stat(node) and node or 'node', '--no-deprecation', run } }
    on_done(resolved.prefix)
  end)
end

--- The .agent files of the project's authoring bundles, or of the one called
--- `name`. Searches the package directories only, like sf.
---@param root string
---@param name? string
---@return string[]
local function find_agents(root, name)
  local project = install.read_json(vim.fs.joinpath(root, 'sfdx-project.json')) or {}
  local found = {}
  for _, pkg in ipairs(type(project.packageDirectories) == 'table' and project.packageDirectories or {}) do
    if type(pkg.path) == 'string' then
      local files = vim.fs.find(name and name .. '.agent' or function(n)
        return vim.endswith(n, '.agent')
      end, { path = vim.fs.joinpath(root, pkg.path), type = 'file', limit = math.huge })
      for _, file in ipairs(files) do
        local dir = vim.fs.dirname(file)
        if
          vim.fs.basename(file) == vim.fs.basename(dir) .. '.agent'
          and vim.fs.basename(vim.fs.dirname(dir)) == 'aiAuthoringBundles'
        then
          table.insert(found, file)
        end
      end
    end
  end
  return found
end

---@class agentscript.Bundle
---@field name string api name, which is also the directory name
---@field root string directory holding sfdx-project.json; sf runs from here
---@field file? string the .agent file, if found locally

--- The current buffer's path if it is a file, else nil.
local function buf_file()
  local path = vim.api.nvim_buf_get_name(0)
  return vim.bo.buftype == '' and path ~= '' and path or nil
end

--- Where to look for sfdx-project.json from the current buffer.
local function start_dir()
  local path, here = buf_file(), vim.b.agentscript_bundle
  return path and vim.fs.dirname(path) or here and here.root or vim.fn.getcwd()
end

--- Resolve a bundle from an explicit api name, from the current buffer's
--- path, …/aiAuthoringBundles/<Name>/<Name>.agent, or from the preview
--- buffer it is called in.
---@param name? string
---@return agentscript.Bundle? bundle, string? err
function M.bundle(name)
  if not name and vim.b.agentscript_bundle then
    return vim.b.agentscript_bundle
  end
  local file
  if not name then
    file = buf_file()
    if not file then
      return nil, 'this buffer has no file; pass the bundle name'
    end
    local dir = vim.fs.dirname(file)
    name = vim.fs.basename(dir)
    local meta = vim.fs.joinpath(dir, name .. '.bundle-meta.xml')
    if not vim.uv.fs_stat(meta) then
      return nil, 'not an authoring bundle: no ' .. meta
    end
  end
  local start = start_dir()
  local root = vim.fs.root(start, 'sfdx-project.json')
  if not root then
    return nil, 'no sfdx-project.json above ' .. start .. '; sf agent commands run inside a Salesforce DX project'
  end
  return { name = name, root = root, file = file or find_agents(root, name)[1] }
end

--- Completion for the [name] argument: the bundles in the project.
---@param arglead string
---@return string[]
function M.complete(arglead)
  local root = vim.fs.root(start_dir(), 'sfdx-project.json')
  local names = {}
  for _, file in ipairs(root and find_agents(root) or {}) do
    local name = vim.fs.basename(vim.fs.dirname(file))
    if vim.startswith(name, arglead) then
      names[name] = true
    end
  end
  names = vim.tbl_keys(names)
  table.sort(names)
  return names
end

--- Bundles are only unique within a project.
---@param bundle agentscript.Bundle
local function key(bundle)
  return vim.fs.joinpath(bundle.root, bundle.name)
end

--- sf --json prints one JSON document, possibly after other output.
local function decode(stdout)
  for _, s in ipairs({ stdout, ('\n' .. stdout):match('\n({.*)') }) do
    local ok, v = pcall(vim.json.decode, s)
    if ok and type(v) == 'table' then
      return v
    end
  end
end

--- Run `sf <args> --json` from `cwd`. Calls on_done(result) on success, or
--- on_done(nil, one-line message, decoded error envelope, timed_out).
---@param cwd string
---@param args string[]
---@param timeout_ms integer
---@param on_done fun(result: table?, err: string?, envelope: table?, timed_out: boolean?)
function M.run_in(cwd, args, timeout_ms, on_done)
  M.resolve(function(prefix, err)
    if not prefix then
      on_done(nil, err)
      return
    end
    local cmd = vim.list_extend(vim.list_extend({}, prefix), args)
    table.insert(cmd, '--json')
    local org = require('agentscript-nvim').opts.target_org
    if org then
      vim.list_extend(cmd, { '--target-org', org })
    end
    install.system(cmd, { cwd = cwd }, timeout_ms, function(res)
      local env = decode(res.stdout or '')
      if res.code == 0 and env and type(env.result) == 'table' then
        on_done(env.result)
      elseif res.code == 124 then
        local sub = {}
        for _, a in ipairs(args) do
          if a:sub(1, 1) == '-' then
            break
          end
          table.insert(sub, a)
        end
        on_done(nil, ('sf %s %s'):format(table.concat(sub, ' '), res.stderr), nil, true)
      else
        local msg = env and type(env.message) == 'string' and env.message or res.stderr
        on_done(nil, one_line(msg ~= '' and msg or ('sf exited with code ' .. res.code)), env)
      end
    end)
  end)
end

--- Run `sf <args> --json` from the bundle's project.
---@param bundle agentscript.Bundle
---@param args string[]
---@param timeout_ms integer
---@param on_done fun(result: table?, err: string?, envelope: table?, timed_out: boolean?)
function M.run(bundle, args, timeout_ms, on_done)
  M.run_in(bundle.root, args, timeout_ms, on_done)
end

--- Diagnostics for a failed validate or publish: data.errors from sf's error
--- envelope, else the `[Ln X, Col Y]` suffix on each line of its message.
---@param bufnr integer
---@param envelope table?
---@param source? string defaults to 'sf agent validate'
---@return vim.Diagnostic[]?
function M.diagnostics(bufnr, envelope, source)
  local entries = {}
  local errors = envelope and type(envelope.data) == 'table' and envelope.data.errors
  if type(errors) == 'table' and #errors > 0 then
    for _, e in ipairs(errors) do
      if type(e.lineStart) == 'number' and type(e.colStart) == 'number' then
        table.insert(entries, {
          text = ('%s: %s'):format(e.errorType, e.description),
          lnum = e.lineStart,
          col = e.colStart,
          end_lnum = e.lineEnd,
          end_col = e.colEnd,
        })
      end
    end
  elseif envelope and type(envelope.message) == 'string' then
    for line in envelope.message:gmatch('[^\r\n]+') do
      local text, l, c = line:match('^(.-)%s*%[Ln (%d+), Col (%d+)%]%s*$')
      if text then
        table.insert(entries, { text = text, lnum = tonumber(l), col = tonumber(c) })
      end
    end
  end
  if #entries == 0 then
    return
  end

  vim.fn.bufload(bufnr)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  -- sf reports 0-based lines and 0-based columns counted in characters
  -- (UTF-16 code units, from the JS compiler); diagnostics want byte columns.
  local function pos(lnum, col)
    lnum = math.max(0, math.min(lnum, #lines - 1))
    local line = lines[lnum + 1] or ''
    local ok, byte = pcall(vim.str_byteindex, line, 'utf-16', col, false)
    return lnum, ok and byte or math.min(col, #line)
  end
  local diags = {}
  for _, e in ipairs(entries) do
    local lnum, col = pos(e.lnum, e.col)
    local d = {
      bufnr = bufnr,
      lnum = lnum,
      col = col,
      severity = vim.diagnostic.severity.ERROR,
      source = source or 'sf agent validate',
      message = e.text,
    }
    if type(e.end_lnum) == 'number' and type(e.end_col) == 'number' then
      d.end_lnum, d.end_col = pos(e.end_lnum, e.end_col)
    end
    table.insert(diags, d)
  end
  return diags
end

-- Update diagnostics and quickfix for compile-bearing sf commands (validate / publish).
local function apply_compile_outcome(bufnr, bundle_name, title, ok, envelope, source)
  local qf_title = vim.fn.getqflist({ title = 0 }).title
  local ours = qf_title == title
    or qf_title == ('sf agent validate ' .. bundle_name)
    or qf_title == ('sf agent publish ' .. bundle_name)
  if ok then
    if bufnr then
      vim.diagnostic.reset(M.ns, bufnr)
    end
    if ours then
      vim.fn.setqflist({}, 'r', { title = title, items = {} })
    end
    return true
  end
  local diags = bufnr and M.diagnostics(bufnr, envelope, source)
  if not diags then
    return false
  end
  vim.diagnostic.set(M.ns, bufnr, diags)
  vim.fn.setqflist({}, ours and 'r' or ' ', { title = title, items = vim.diagnostic.toqflist(diags) })
  return true, diags
end

-- The latest validate per bundle; results of earlier ones are dropped.
local validating = {}

--- :AgentScriptValidate [name]
---@param name? string
function M.validate(name)
  local bundle, err = M.bundle(name)
  if not bundle then
    notify(err, vim.log.levels.ERROR)
    return
  end
  local k = key(bundle)
  local gen = (validating[k] or 0) + 1
  validating[k] = gen
  local bufnr = bundle.file and vim.fn.bufadd(bundle.file)
  local title = 'sf agent validate ' .. bundle.name
  if bufnr and vim.bo[bufnr].modified then
    notify(bundle.name .. ' has unsaved changes; sf validates the file on disk', vim.log.levels.WARN)
  end
  notify('validating ' .. bundle.name .. ' on the org ...')
  M.run(
    bundle,
    { 'agent', 'validate', 'authoring-bundle', '--api-name', bundle.name },
    M.VALIDATE_TIMEOUT_MS,
    function(_, msg, envelope)
      if validating[k] ~= gen then
        return
      end
      if not msg then
        apply_compile_outcome(bufnr, bundle.name, title, true)
        notify('validated ' .. bundle.name)
        return
      end
      local applied, diags = apply_compile_outcome(bufnr, bundle.name, title, false, envelope, 'sf agent validate')
      if not applied then
        notify(msg, vim.log.levels.ERROR)
        return
      end
      notify(('%s: %d error%s'):format(bundle.name, #diags, #diags == 1 and '' or 's'), vim.log.levels.ERROR)
    end
  )
end

local PUBLISH_SOURCE_TYPES = { Bot = true }

local function is_safe_token(v)
  return type(v) == 'string' and v ~= '' and not v:match('^%-') and not v:match('[%c%s]')
end

local function normalize_tokens(val, label)
  if val == nil then
    return {}
  end
  local raw = type(val) == 'table' and val or { val }
  local out = {}
  for _, item in ipairs(raw) do
    if not is_safe_token(item) then
      return nil, ('invalid %s value: %s'):format(label, tostring(item))
    end
    table.insert(out, item)
  end
  return out
end

--- Shared strict allowlisting parser for `key=value` + optional positional args.
---@param fargs string[]
---@param spec { flag_hint: string, allowed: string, options: table<string, fun(opts: table, v: string): boolean?, string?>, positional?: { key: string, label: string }, init?: table }
---@return table? opts, string? err
local function parse_kv_args(fargs, spec)
  local opts = vim.deepcopy(spec.init or {})
  for _, token in ipairs(fargs or {}) do
    if token:sub(1, 1) == '-' then
      return nil, ("disallowed flag '%s'; %s"):format(token, spec.flag_hint)
    end
    local k, v = token:match('^([^=]+)=(.*)$')
    if k then
      local handler = spec.options[k]
      if not handler then
        return nil, ("unknown option '%s'; allowed: %s"):format(k, spec.allowed)
      end
      local ok, err = handler(opts, v)
      if not ok then
        return nil, err
      end
    elseif spec.positional then
      if opts[spec.positional.key] then
        return nil, ("unexpected argument '%s'"):format(token)
      end
      if not is_safe_token(token) then
        return nil, ("invalid %s '%s'"):format(spec.positional.label, token)
      end
      opts[spec.positional.key] = token
    else
      return nil, ("expected key=value option, got '%s'"):format(token)
    end
  end
  return opts
end

local function set_token_opt(field, label)
  return function(opts, v)
    if not is_safe_token(v) then
      return nil, ("invalid %s '%s'"):format(label, v)
    end
    opts[field] = v
    return true
  end
end

--- Parse `:AgentScriptPublish[!] [name] [source-type=Bot]` arguments with
--- strict flag allowlisting.
---@param fargs string[]
---@param bang? boolean
---@return table? opts, string? err
function M.parse_publish_args(fargs, bang)
  local function set_source_type(opts, v)
    if not PUBLISH_SOURCE_TYPES[v] then
      return nil, ("invalid source-type '%s'; allowed: Bot"):format(v)
    end
    opts.source_type = v
    return true
  end
  local function set_skip_retrieve(opts, v)
    if v ~= 'true' and v ~= 'false' then
      return nil, ("invalid skip-retrieve '%s'; expected true or false"):format(v)
    end
    opts.skip_retrieve = v == 'true'
    return true
  end
  return parse_kv_args(fargs, {
    init = { skip_retrieve = not not bang },
    flag_hint = 'use ! for --skip-retrieve or source-type=Bot',
    allowed = 'source-type, skip-retrieve',
    positional = { key = 'name', label = 'bundle name' },
    options = {
      ['source-type'] = set_source_type,
      source_type = set_source_type,
      ['skip-retrieve'] = set_skip_retrieve,
      skip_retrieve = set_skip_retrieve,
    },
  })
end

--- Completion for :AgentScriptPublish: bundle names and allowlisted options.
---@param arglead string
---@return string[]
function M.complete_publish(arglead)
  local items = M.complete(arglead)
  for _, opt in ipairs({ 'source-type=Bot' }) do
    if vim.startswith(opt, arglead) then
      table.insert(items, opt)
    end
  end
  table.sort(items)
  return items
end

-- Active publish per bundle; concurrent publishes of the same bundle are refused.
local publishing = {}

--- :AgentScriptPublish[!] [name] [source-type=Bot]
---@param name_or_opts? string|{ name?: string, skip_retrieve?: boolean, source_type?: string }
---@param on_done? fun(ok: boolean, msg: string, data?: table)
function M.publish(name_or_opts, on_done)
  local opts = type(name_or_opts) == 'table' and name_or_opts or { name = name_or_opts }
  local function fail(err_msg, data)
    notify(err_msg, vim.log.levels.ERROR)
    if on_done then
      on_done(false, err_msg, data)
    end
  end
  if opts.name ~= nil and not is_safe_token(opts.name) then
    fail(("invalid bundle name '%s'"):format(tostring(opts.name)))
    return
  end
  if opts.source_type ~= nil and not PUBLISH_SOURCE_TYPES[opts.source_type] then
    fail(("invalid source-type '%s'; allowed: Bot"):format(tostring(opts.source_type)))
    return
  end
  local bundle, err = M.bundle(opts.name)
  if not bundle then
    fail(err)
    return
  end
  local k = key(bundle)
  if publishing[k] then
    local busy_msg = 'publish of ' .. bundle.name .. ' is already running'
    notify(busy_msg, vim.log.levels.WARN)
    if on_done then
      on_done(false, busy_msg)
    end
    return
  end
  publishing[k] = true
  local bufnr = bundle.file and vim.fn.bufadd(bundle.file)
  local title = 'sf agent publish ' .. bundle.name
  if bufnr and vim.bo[bufnr].modified then
    notify(bundle.name .. ' has unsaved changes; sf publishes the file on disk', vim.log.levels.WARN)
  end
  local argv = { 'agent', 'publish', 'authoring-bundle', '--api-name', bundle.name }
  if opts.skip_retrieve then
    table.insert(argv, '--skip-retrieve')
  end
  if opts.source_type then
    vim.list_extend(argv, { '--source-type', opts.source_type })
  end
  notify('publishing ' .. bundle.name .. ' to the org ...')
  M.run(bundle, argv, M.PUBLISH_TIMEOUT_MS, function(result, msg, envelope)
    publishing[k] = nil
    if not msg and result and result.success ~= false then
      apply_compile_outcome(bufnr, bundle.name, title, true)
      local summary = type(result.summary) == 'table' and result.summary or nil
      local detail = ''
      if summary and (type(summary.deployed) == 'number' or type(summary.retrieved) == 'number') then
        detail = (' (deployed %d, retrieved %d)'):format(summary.deployed or 0, summary.retrieved or 0)
      end
      local ok_msg = 'published ' .. bundle.name .. detail
      notify(ok_msg)
      if on_done then
        on_done(true, ok_msg, result)
      end
      return
    end
    if not msg and result and result.success == false then
      local errs = type(result.errors) == 'table' and table.concat(result.errors, '; ') or ''
      msg = errs ~= '' and one_line(errs) or ('publish of ' .. bundle.name .. ' failed')
    end
    local applied, diags = apply_compile_outcome(bufnr, bundle.name, title, false, envelope, 'sf agent publish')
    if not applied then
      fail(msg, envelope)
      return
    end
    local err_msg = ('%s: %d error%s'):format(bundle.name, #diags, #diags == 1 and '' or 's')
    fail(err_msg, envelope)
  end)
end

--- Normalize path comparison across platforms (case-insensitive on Windows).
local function same_path(a, b)
  if not a or not b then
    return false
  end
  a, b = vim.fs.normalize(a), vim.fs.normalize(b)
  return vim.fn.has('win32') == 1 and a:lower() == b:lower() or a == b
end

--- Infer the enclosing top-level `subagent <name>:` (or `start_agent <name>:`)
--- block at 1-based `row` (defaults to the current cursor line). Stops at any
--- other column-0 top-level block so blocks like `config:` do not leak an
--- earlier subagent.
---@param bufnr? integer defaults to current buffer (0)
---@param row? integer 1-based line number; defaults to cursor row
---@return string?
function M.subagent_at_cursor(bufnr, row)
  bufnr = bufnr or 0
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return nil
  end
  if not row then
    row = vim.api.nvim_win_get_cursor(0)[1]
  end
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, row, false)
  for i = #lines, 1, -1 do
    local line = lines[i]
    if not line:match('^%s*$') and not line:match('^%s*#') and not line:match('^%s') then
      return line:match('^subagent%s+([%w_%-]+)%s*:%s*$')
        or line:match('^subagent%s+([%w_%-]+)%s*:%s*#')
        or line:match('^start_agent%s+([%w_%-]+)%s*:%s*$')
        or line:match('^start_agent%s+([%w_%-]+)%s*:%s*#')
    end
  end
  return nil
end

local function append_csv(dst, val, label)
  if val == '' then
    return nil, ('missing value for %s'):format(label)
  end
  for _, part in ipairs(vim.split(val, ',', { plain = true })) do
    part = vim.trim(part)
    if not is_safe_token(part) then
      return nil, ("invalid %s value '%s'"):format(label, part)
    end
    table.insert(dst, part)
  end
  return true
end

--- Parse `:AgentScriptMcpActions key=value ...` arguments with strict
--- allowlisting.
---@param fargs string[]
---@return table? opts, string? err
function M.parse_mcp_args(fargs)
  local set_server = set_token_opt('mcp_server_id', 'mcp-server-id')
  local set_bundle = set_token_opt('bundle', 'bundle name')
  local function csv_opt(field, label)
    return function(opts, v)
      return append_csv(opts[field], v, label)
    end
  end
  return parse_kv_args(fargs, {
    init = { tool = {}, asset_id = {}, subagent = {} },
    flag_hint = 'pass key=value options (mcp-server-id=..., tool=...)',
    allowed = 'mcp-server-id, tool, asset-id, subagent, bundle',
    options = {
      ['mcp-server-id'] = set_server,
      mcp_server_id = set_server,
      tool = csv_opt('tool', 'tool'),
      ['asset-id'] = csv_opt('asset_id', 'asset-id'),
      asset_id = csv_opt('asset_id', 'asset-id'),
      subagent = csv_opt('subagent', 'subagent'),
      bundle = set_bundle,
      ['authoring-bundle'] = set_bundle,
      authoring_bundle = set_bundle,
    },
  })
end

local function complete_bundle_kv(arglead, keys)
  local prefix = arglead:match('^(bundle=)') or arglead:match('^(authoring%-bundle=)')
  if prefix then
    local lead = arglead:sub(#prefix + 1)
    return vim.tbl_map(function(name)
      return prefix .. name
    end, M.complete(lead))
  end
  return vim.tbl_filter(function(k)
    return vim.startswith(k, arglead)
  end, keys)
end

--- Completion for :AgentScriptMcpActions key=value options.
---@param arglead string
---@return string[]
function M.complete_mcp_actions(arglead)
  return complete_bundle_kv(arglead, { 'asset-id=', 'bundle=', 'mcp-server-id=', 'subagent=', 'tool=' })
end

--- Pure non-interactive API for `sf agent mcp asset afscript`.
---@param opts { mcp_server_id: string, tool?: string|string[], asset_id?: string|string[], subagent?: string|string[], bundle?: string, authoring_bundle?: string, bufnr?: integer, row?: integer }
---@param on_done? fun(ok: boolean, msg: string, data?: table)
function M.mcp_actions(opts, on_done)
  opts = type(opts) == 'table' and opts or {}
  local function fail(err_msg, data)
    notify(err_msg, vim.log.levels.ERROR)
    if on_done then
      on_done(false, err_msg, data)
    end
  end
  if not is_safe_token(opts.mcp_server_id) then
    fail('mcp_server_id is required (pass mcp-server-id=<id>)')
    return
  end
  local tools, terr = normalize_tokens(opts.tool, 'tool')
  if not tools then
    fail(terr)
    return
  end
  local asset_ids, aerr = normalize_tokens(opts.asset_id, 'asset-id')
  if not asset_ids then
    fail(aerr)
    return
  end
  if #tools == 0 and #asset_ids == 0 then
    fail('at least one tool or asset-id is required (pass tool=<name> or asset-id=<id>)')
    return
  end
  local bundle_name = opts.bundle or opts.authoring_bundle
  if bundle_name ~= nil and not is_safe_token(bundle_name) then
    fail(("invalid bundle name '%s'"):format(tostring(bundle_name)))
    return
  end
  local bundle, berr = M.bundle(bundle_name)
  if not bundle then
    fail(berr)
    return
  end
  local subagents, serr = normalize_tokens(opts.subagent, 'subagent')
  if not subagents then
    fail(serr)
    return
  end
  if #subagents == 0 then
    local infer_buf = opts.bufnr or (same_path(buf_file(), bundle.file) and 0 or nil)
    local inferred = infer_buf and M.subagent_at_cursor(infer_buf, opts.row)
    if inferred then
      subagents = { inferred }
    else
      fail('subagent is required (move cursor into a subagent block or pass subagent=<name>)')
      return
    end
  end

  local argv = { 'agent', 'mcp', 'asset', 'afscript', '--mcp-server-id', opts.mcp_server_id }
  for _, t in ipairs(tools) do
    vim.list_extend(argv, { '--tool', t })
  end
  for _, id in ipairs(asset_ids) do
    vim.list_extend(argv, { '--asset-id', id })
  end
  vim.list_extend(argv, { '--authoring-bundle', bundle.name })
  for _, sa in ipairs(subagents) do
    vim.list_extend(argv, { '--subagent', sa })
  end

  local target_buf = bundle.file and vim.fn.bufnr(bundle.file) or -1
  if target_buf == -1 and opts.bufnr and vim.api.nvim_buf_is_valid(opts.bufnr) then
    target_buf = opts.bufnr
  end

  notify('generating MCP actions for ' .. bundle.name .. ' ...')
  M.run(bundle, argv, M.MCP_ACTIONS_TIMEOUT_MS, function(result, msg, envelope)
    if not result then
      fail(msg, envelope)
      return
    end
    local count = type(result.actions) == 'table' and #result.actions or 0
    local added, skipped = 0, 0
    local has_subagents = type(result.bundle) == 'table' and type(result.bundle.subagents) == 'table'
    if has_subagents then
      for _, sa in ipairs(result.bundle.subagents) do
        if type(sa.added) == 'table' then
          added = added + #sa.added
        end
        if type(sa.skipped) == 'table' then
          skipped = skipped + #sa.skipped
        end
      end
    end
    if target_buf ~= -1 and vim.api.nvim_buf_is_valid(target_buf) and vim.api.nvim_buf_is_loaded(target_buf) then
      if vim.bo[target_buf].modified then
        notify(
          bundle.name .. ' has unsaved changes; skipped reload so local edits are not clobbered',
          vim.log.levels.WARN
        )
      else
        pcall(vim.cmd, 'silent checktime ' .. target_buf)
      end
    end
    local detail = ''
    if has_subagents and skipped > 0 then
      detail = (' (%d added, %d already present)'):format(added, skipped)
    end
    local ok_msg = ('generated %d MCP action%s for %s%s'):format(count, count == 1 and '' or 's', bundle.name, detail)
    notify(ok_msg)
    if on_done then
      on_done(true, ok_msg, result)
    end
  end)
end

--- Interactive entry point for `:AgentScriptMcpActions`: prompts via
--- vim.ui.input only for omitted required arguments, then delegates to
--- M.mcp_actions().
---@param fargs string[]
function M.mcp_actions_command(fargs)
  local opts, err = M.parse_mcp_args(fargs)
  if not opts then
    notify(err, vim.log.levels.ERROR)
    return
  end
  local bundle, berr = M.bundle(opts.bundle)
  if not bundle then
    notify(berr, vim.log.levels.ERROR)
    return
  end
  if #opts.subagent == 0 then
    local inferred = same_path(buf_file(), bundle.file) and M.subagent_at_cursor(0)
    if inferred then
      opts.subagent = { inferred }
    end
  end
  local prompts = {}
  if not opts.mcp_server_id then
    table.insert(prompts, {
      prompt = 'MCP server ID (--mcp-server-id): ',
      apply = function(v)
        if not is_safe_token(v) then
          return nil, ("invalid mcp-server-id '%s'"):format(v)
        end
        opts.mcp_server_id = v
        return true
      end,
    })
  end
  if #opts.tool == 0 and #opts.asset_id == 0 then
    table.insert(prompts, {
      prompt = 'MCP tool name(s) (comma-separated): ',
      apply = function(v)
        return append_csv(opts.tool, v, 'tool')
      end,
    })
  end
  if #opts.subagent == 0 then
    table.insert(prompts, {
      prompt = 'Subagent name (--subagent): ',
      apply = function(v)
        return append_csv(opts.subagent, v, 'subagent')
      end,
    })
  end
  local function step(i)
    local p = prompts[i]
    if not p then
      M.mcp_actions(opts)
      return
    end
    vim.ui.input({ prompt = p.prompt }, function(input)
      if not input or vim.trim(input) == '' then
        notify('MCP action generation cancelled')
        return
      end
      local ok, perr = p.apply(vim.trim(input))
      if not ok then
        notify(perr, vim.log.levels.ERROR)
        return
      end
      step(i + 1)
    end)
  end
  step(1)
end

local function project_cwd()
  local start = start_dir()
  return vim.fs.root(start, 'sfdx-project.json') or start
end

--- List MCP servers registered in the target org via `sf agent mcp list --json`.
---@param on_done fun(servers: table[]?, err: string?)
function M.mcp_list_servers(on_done)
  M.run_in(project_cwd(), { 'agent', 'mcp', 'list' }, M.LIST_TIMEOUT_MS, function(result, msg)
    if not result then
      on_done(nil, msg)
      return
    end
    local servers = type(result.mcpServers) == 'table' and result.mcpServers or {}
    on_done(servers)
  end)
end

--- List MCP assets for a server via `sf agent mcp asset list --mcp-server-id <id> --json`.
---@param mcp_server_id string
---@param on_done fun(assets: table[]?, err: string?)
function M.mcp_list_assets(mcp_server_id, on_done)
  if not is_safe_token(mcp_server_id) then
    on_done(nil, ("invalid mcp-server-id '%s'"):format(tostring(mcp_server_id)))
    return
  end
  M.run_in(
    project_cwd(),
    { 'agent', 'mcp', 'asset', 'list', '--mcp-server-id', mcp_server_id },
    M.LIST_TIMEOUT_MS,
    function(result, msg)
      if not result then
        on_done(nil, msg)
        return
      end
      local assets = type(result.assets) == 'table' and result.assets or {}
      on_done(assets)
    end
  )
end

--- Interactive picker for `:AgentScriptMcpList`: selects an MCP server (unless
--- `opts.mcp_server_id` is given), then selects an allowlisted MCP tool via
--- `vim.ui.select`, and injects it via `M.mcp_actions()`.
---@param opts? { mcp_server_id?: string, bundle?: string, subagent?: string|string[] }
---@param on_done? fun(ok: boolean, msg: string, data?: table)
function M.mcp_pick(opts, on_done)
  opts = type(opts) == 'table' and opts or {}
  local function fail(msg)
    notify(msg, vim.log.levels.ERROR)
    if on_done then
      on_done(false, msg)
    end
  end
  local function cancel()
    notify('MCP tool selection cancelled')
    if on_done then
      on_done(false, 'MCP tool selection cancelled')
    end
  end

  -- Validate the target bundle and capture cursor subagent up front, before
  -- making org calls or letting the user switch buffers asynchronously.
  if opts.bundle ~= nil and not is_safe_token(opts.bundle) then
    fail(("invalid bundle name '%s'"):format(tostring(opts.bundle)))
    return
  end
  local bundle, berr = M.bundle(opts.bundle)
  if not bundle then
    fail(berr)
    return
  end
  local subagents, serr = normalize_tokens(opts.subagent, 'subagent')
  if not subagents then
    fail(serr)
    return
  end
  local initial_subagent = #subagents > 0 and subagents
    or (same_path(buf_file(), bundle.file) and M.subagent_at_cursor(0) or nil)

  local function pick_asset(server_id)
    notify('loading MCP tools for ' .. server_id .. ' ...')
    M.mcp_list_assets(server_id, function(assets, err)
      if not assets then
        fail(err)
        return
      end
      local tools = vim.tbl_filter(function(a)
        return type(a) == 'table' and (a.kind == nil or a.kind == 'MCP_TOOL') and a.active ~= false
      end, assets)
      if #tools == 0 then
        local msg = #assets == 0 and ('no MCP tools found for server ' .. server_id)
          or ('no allowlisted (active) MCP tools on server ' .. server_id .. '; run `sf agent mcp asset replace` first')
        notify(msg, vim.log.levels.WARN)
        if on_done then
          on_done(false, msg)
        end
        return
      end
      vim.ui.select(tools, {
        prompt = 'Select MCP tool (' .. server_id .. '):',
        format_item = function(item)
          local name = tostring(item.name or item.id or '')
          local desc = type(item.description) == 'string'
              and item.description ~= ''
              and (' - ' .. one_line(item.description))
            or ''
          local id = item.id and (' [' .. tostring(item.id) .. ']') or ''
          return name .. id .. desc
        end,
      }, function(choice)
        if not choice then
          cancel()
          return
        end
        local tool_name = type(choice.name) == 'string' and choice.name ~= '' and choice.name or nil
        local asset_id = not tool_name and choice.id or nil
        local req = {
          mcp_server_id = server_id,
          tool = tool_name,
          asset_id = asset_id,
          bundle = bundle.name,
          subagent = initial_subagent,
        }
        if not req.subagent then
          vim.ui.input({ prompt = 'Subagent name (--subagent): ' }, function(input)
            if not input or vim.trim(input) == '' then
              cancel()
              return
            end
            req.subagent = vim.trim(input)
            M.mcp_actions(req, on_done)
          end)
          return
        end
        M.mcp_actions(req, on_done)
      end)
    end)
  end

  if opts.mcp_server_id then
    pick_asset(opts.mcp_server_id)
    return
  end
  notify('loading MCP servers from the org ...')
  M.mcp_list_servers(function(servers, err)
    if not servers then
      fail(err)
      return
    end
    if #servers == 0 then
      local msg = 'no MCP servers found in the org'
      notify(msg, vim.log.levels.WARN)
      if on_done then
        on_done(false, msg)
      end
      return
    end
    vim.ui.select(servers, {
      prompt = 'Select MCP server:',
      format_item = function(s)
        local label = tostring(s.label or s.name or s.id or '')
        local id = s.id and (' (' .. tostring(s.id) .. ')') or ''
        local status = s.status and (' [' .. tostring(s.status) .. ']') or ''
        return label .. id .. status
      end,
    }, function(server)
      if not server or not server.id then
        cancel()
        return
      end
      pick_asset(tostring(server.id))
    end)
  end)
end

--- Completion for :AgentScriptMcpList key=value options.
---@param arglead string
---@return string[]
function M.complete_mcp_list(arglead)
  return complete_bundle_kv(arglead, { 'bundle=', 'mcp-server-id=', 'subagent=' })
end

--- Entry point for `:AgentScriptMcpList [mcp-server-id=<id> | <id>] [bundle=<name>] [subagent=<name>]`.
---@param fargs string[]
function M.mcp_list_command(fargs)
  local set_server = set_token_opt('mcp_server_id', 'mcp-server-id')
  local set_bundle = set_token_opt('bundle', 'bundle name')
  local opts, err = parse_kv_args(fargs, {
    flag_hint = 'pass mcp-server-id=<id> or omit to pick interactively',
    allowed = 'mcp-server-id, bundle, subagent',
    positional = { key = 'mcp_server_id', label = 'mcp-server-id' },
    options = {
      ['mcp-server-id'] = set_server,
      mcp_server_id = set_server,
      bundle = set_bundle,
      ['authoring-bundle'] = set_bundle,
      authoring_bundle = set_bundle,
      subagent = set_token_opt('subagent', 'subagent'),
    },
  })
  if not opts then
    notify(err, vim.log.levels.ERROR)
    return
  end
  M.mcp_pick(opts)
end

local TEST_RUNNERS = { ['agentforce-studio'] = true, ['testing-center'] = true }

--- Parse `:AgentScriptTestRun [name] [wait=<minutes>] [test-runner=agentforce-studio|testing-center]`.
---@param fargs string[]
---@return table? opts, string? err
function M.parse_test_run_args(fargs)
  local function set_wait(opts, v)
    local n = tonumber(v)
    if not n or math.floor(n) ~= n or n < 0 or n > 60 then
      return nil, ("invalid wait '%s'; expected integer minutes 0..60"):format(v)
    end
    opts.wait = n
    return true
  end
  local function set_runner(opts, v)
    if not TEST_RUNNERS[v] then
      return nil, ("invalid test-runner '%s'; allowed: agentforce-studio, testing-center"):format(v)
    end
    opts.test_runner = v
    return true
  end
  return parse_kv_args(fargs, {
    flag_hint = 'pass [name] [wait=<minutes>] [test-runner=...]',
    allowed = 'wait, test-runner',
    positional = { key = 'name', label = 'test name' },
    options = {
      wait = set_wait,
      ['test-runner'] = set_runner,
      test_runner = set_runner,
    },
  })
end

--- Local completion for :AgentScriptTestRun: aiEvaluationDefinition and
--- aiTestingDefinition metadata names plus allowlisted options.
---@param arglead string
---@return string[]
function M.complete_test_run(arglead)
  local root = vim.fs.root(start_dir(), 'sfdx-project.json')
  local names = {}
  if root then
    local project = install.read_json(vim.fs.joinpath(root, 'sfdx-project.json')) or {}
    for _, pkg in ipairs(type(project.packageDirectories) == 'table' and project.packageDirectories or {}) do
      if type(pkg.path) == 'string' then
        local files = vim.fs.find(function(n)
          return vim.endswith(n, '.aiEvaluationDefinition-meta.xml') or vim.endswith(n, '.aiTestingDefinition-meta.xml')
        end, { path = vim.fs.joinpath(root, pkg.path), type = 'file', limit = math.huge })
        for _, file in ipairs(files) do
          local base = vim.fs.basename(file)
          local name =
            base:gsub('%.aiEvaluationDefinition%-meta%.xml$', ''):gsub('%.aiTestingDefinition%-meta%.xml$', '')
          if vim.startswith(name, arglead) then
            names[name] = true
          end
        end
      end
    end
  end
  for _, opt in ipairs({ 'wait=10', 'test-runner=agentforce-studio', 'test-runner=testing-center' }) do
    if vim.startswith(opt, arglead) then
      names[opt] = true
    end
  end
  local out = vim.tbl_keys(names)
  table.sort(out)
  return out
end

--- Parse `sf agent test run --json` results (both Agentforce Studio and legacy
--- Testing Center formats) into summary counts, diagnostics, and quickfix items.
---@param result table
---@param bufnr? integer optional .agent buffer for inline diagnostics
---@return { total: integer, passed: integer, failed: integer, diags: vim.Diagnostic[], qf: table[] }
function M.test_diagnostics(result, bufnr)
  local cases = type(result) == 'table' and type(result.testCases) == 'table' and result.testCases or {}
  local lines = bufnr and vim.api.nvim_buf_is_valid(bufnr) and vim.api.nvim_buf_get_lines(bufnr, 0, -1, false) or nil
  local function find_subagent_line(name)
    if not lines or type(name) ~= 'string' or name == '' then
      return nil
    end
    for i, l in ipairs(lines) do
      local hit = l:match('^subagent%s+([%w_%-]+)%s*:') or l:match('^start_agent%s+([%w_%-]+)%s*:')
      if hit == name then
        return i - 1
      end
    end
    return nil
  end

  local total, passed, failed = #cases, 0, 0
  local diags, qf = {}, {}
  local function record_failure(case_num, check_name, msg, expected, actual)
    local detail = msg and msg ~= '' and one_line(msg) or 'assertion failed'
    if (expected and expected ~= '') or (actual and actual ~= '') then
      detail = detail .. (' (expected: %s, actual: %s)'):format(tostring(expected or ''), tostring(actual or ''))
    end
    local text = ('Test #%s [%s]: %s'):format(tostring(case_num), tostring(check_name), detail)
    local lnum = find_subagent_line(expected) or find_subagent_line(actual) or 0
    if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
      table.insert(diags, {
        bufnr = bufnr,
        lnum = lnum,
        col = 0,
        severity = vim.diagnostic.severity.ERROR,
        source = 'sf agent test',
        message = text,
      })
      table.insert(qf, { bufnr = bufnr, lnum = lnum + 1, col = 1, type = 'E', text = text })
    else
      table.insert(qf, { text = text, type = 'E' })
    end
  end

  for idx, tc in ipairs(cases) do
    local num = tc.testNumber or idx
    if type(tc.testScorerResults) == 'table' then
      -- Agentforce Studio format
      local case_ok = #tc.testScorerResults > 0
      if not case_ok then
        record_failure(num, 'execution', 'no scorer results returned')
      end
      for _, scorer in ipairs(tc.testScorerResults) do
        local ok, parsed =
          pcall(vim.json.decode, type(scorer.scorerResponse) == 'string' and scorer.scorerResponse or '{}')
        parsed = ok and type(parsed) == 'table' and parsed or {}
        if type(parsed.status) ~= 'string' or parsed.status:upper() ~= 'PASS' then
          case_ok = false
          record_failure(num, scorer.scorerName or 'scorer', parsed.reasoning, parsed.expectedValue, parsed.actualValue)
        end
      end
      if case_ok then
        passed = passed + 1
      else
        failed = failed + 1
      end
    elseif type(tc.testResults) == 'table' then
      -- Legacy Testing Center format
      local case_ok = type(tc.status) ~= 'string' or tc.status:upper() ~= 'ERROR'
      local recorded = false
      for _, r in ipairs(tc.testResults) do
        local is_fail = r.result == 'FAILURE' or r.status == 'ERROR'
        if is_fail then
          case_ok = false
          recorded = true
          record_failure(
            num,
            r.name or 'assertion',
            r.errorMessage or r.metricExplainability or r.result,
            r.expectedValue,
            r.actualValue
          )
        end
      end
      if not case_ok and not recorded then
        record_failure(num, 'execution', tc.status or 'ERROR')
      end
      if case_ok then
        passed = passed + 1
      else
        failed = failed + 1
      end
    else
      failed = failed + 1
      record_failure(num, 'execution', 'unexpected test case payload')
    end
  end
  return { total = total, passed = passed, failed = failed, diags = diags, qf = qf }
end

local testing = {}

--- Run `sf agent test run --api-name <name> [--wait <minutes>] --json` and
--- populate inline diagnostics (`sf.test_ns`) and quickfix entries on failure.
---@param name_or_opts string|{ name: string, wait?: integer, test_runner?: string, bufnr?: integer }
---@param on_done? fun(ok: boolean, msg: string, data?: table)
function M.test_run(name_or_opts, on_done)
  local opts = type(name_or_opts) == 'table' and name_or_opts or { name = name_or_opts }
  local function fail(err_msg, data)
    notify(err_msg, vim.log.levels.ERROR)
    if on_done then
      on_done(false, err_msg, data)
    end
  end
  if not is_safe_token(opts.name) then
    fail('test API name is required (pass :AgentScriptTestRun <name>)')
    return
  end
  local wait = opts.wait == nil and 10 or opts.wait
  if type(wait) ~= 'number' or math.floor(wait) ~= wait or wait < 0 or wait > 60 then
    fail(("invalid wait '%s'; expected integer minutes 0..60"):format(tostring(wait)))
    return
  end
  if opts.test_runner ~= nil and not TEST_RUNNERS[opts.test_runner] then
    fail(("invalid test-runner '%s'; allowed: agentforce-studio, testing-center"):format(tostring(opts.test_runner)))
    return
  end

  local cwd = project_cwd()
  local k = vim.fs.joinpath(cwd, opts.name)
  if testing[k] then
    local busy = 'agent test ' .. opts.name .. ' is already running'
    notify(busy, vim.log.levels.WARN)
    if on_done then
      on_done(false, busy)
    end
    return
  end
  testing[k] = true

  local argv = { 'agent', 'test', 'run', '--api-name', opts.name }
  if wait > 0 then
    vim.list_extend(argv, { '--wait', tostring(wait) })
  end
  if opts.test_runner then
    vim.list_extend(argv, { '--test-runner', opts.test_runner })
  end

  local bundle = M.bundle()
  local bufnr = opts.bufnr
  if not bufnr and bundle and bundle.file then
    bufnr = vim.fn.bufadd(bundle.file)
    vim.fn.bufload(bufnr)
  end

  local timeout_ms = opts.wait == nil and M.TEST_RUN_TIMEOUT_MS
    or (wait > 0 and (wait + 1) * 60000 or M.VALIDATE_TIMEOUT_MS)
  local title = 'sf agent test ' .. opts.name
  notify('running agent test ' .. opts.name .. ' ...')
  M.run_in(cwd, argv, timeout_ms, function(result, msg, envelope)
    testing[k] = nil
    -- Legacy Testing Center sets exitCode=1 when a test case has status=ERROR
    -- while still emitting the full testCases payload in envelope.result.
    local data = result
      or (
        envelope
        and type(envelope.result) == 'table'
        and type(envelope.result.testCases) == 'table'
        and envelope.result
      )
    if not data then
      fail(msg, envelope)
      return
    end
    if (data.status == 'NEW' or data.status == 'IN_PROGRESS') and type(data.testCases) ~= 'table' then
      local run_id = tostring(data.runId or '')
      local info = ('agent test %s %s (runId: %s); run `sf agent test resume --job-id %s`'):format(
        opts.name,
        data.status == 'NEW' and 'started' or 'still in progress',
        run_id,
        run_id
      )
      notify(info)
      if on_done then
        on_done(true, info, data)
      end
      return
    end
    -- If result names a subject bundle we have locally and no explicit bufnr was set, prefer it.
    if not opts.bufnr and type(data.subjectName) == 'string' then
      local sub_bundle = M.bundle(data.subjectName)
      if sub_bundle and sub_bundle.file then
        bufnr = vim.fn.bufadd(sub_bundle.file)
        vim.fn.bufload(bufnr)
      end
    end
    local parsed = M.test_diagnostics(data, bufnr)
    local ours = vim.fn.getqflist({ title = 0 }).title == title
    if parsed.failed == 0 then
      if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
        vim.diagnostic.reset(M.test_ns, bufnr)
      end
      if ours then
        vim.fn.setqflist({}, 'r', { title = title, items = {} })
      end
      local ok_msg = ('test %s: %d/%d passed'):format(opts.name, parsed.passed, parsed.total)
      notify(ok_msg)
      if on_done then
        on_done(true, ok_msg, data)
      end
      return
    end
    if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
      vim.diagnostic.set(M.test_ns, bufnr, parsed.diags)
    end
    vim.fn.setqflist({}, ours and 'r' or ' ', { title = title, items = parsed.qf })
    local err_msg = ('test %s: %d/%d passed, %d failed'):format(opts.name, parsed.passed, parsed.total, parsed.failed)
    fail(err_msg, data)
  end)
end

--- Entry point for `:AgentScriptTestRun [name] [wait=<m>] [test-runner=...]`.
--- When `[name]` is omitted, fetches `sf agent test list --json` and prompts via `vim.ui.select`.
---@param fargs string[]
function M.test_run_command(fargs)
  local opts, err = M.parse_test_run_args(fargs)
  if not opts then
    notify(err, vim.log.levels.ERROR)
    return
  end
  if opts.name then
    M.test_run(opts)
    return
  end
  notify('loading agent tests from the org ...')
  M.run_in(project_cwd(), { 'agent', 'test', 'list' }, M.LIST_TIMEOUT_MS, function(result, msg)
    if not result then
      notify(msg, vim.log.levels.ERROR)
      return
    end
    if #result == 0 then
      notify('no agent tests found in the org', vim.log.levels.WARN)
      return
    end
    vim.ui.select(result, {
      prompt = 'Select agent test:',
      format_item = function(t)
        local kind = t.type == 'AiEvaluationDefinition' and 'testing-center' or 'agentforce-studio'
        return ('%s [%s]'):format(tostring(t.fullName or t.id or ''), kind)
      end,
    }, function(choice)
      if not choice or not choice.fullName then
        notify('agent test run cancelled')
        return
      end
      opts.name = choice.fullName
      M.test_run(opts)
    end)
  end)
end

-- Preview sessions by project and bundle name.
M.sessions = {}

local exiting = false

local PROMPT = '> '

-- The prompt row is an extmark so it follows the user's edits above it.
local function prompt_row(s)
  return vim.api.nvim_buf_get_extmark_by_id(s.buf, prompt_ns, s.mark, {})[1]
end

local function set_prompt_row(s, row)
  s.mark = vim.api.nvim_buf_set_extmark(s.buf, prompt_ns, row, 0, { id = s.mark, right_gravity = false })
end

local function append(s, lines)
  if not vim.api.nvim_buf_is_valid(s.buf) then
    return
  end
  local row = prompt_row(s)
  vim.api.nvim_buf_set_lines(s.buf, row, row, false, lines)
  set_prompt_row(s, row + #lines)
end

local function prefixed(label, text)
  local lines = vim.split(text, '\r?\n')
  lines[1] = label .. ': ' .. lines[1]
  return lines
end

local function send(s)
  local row = prompt_row(s)
  local lines = vim.api.nvim_buf_get_lines(s.buf, row, -1, false)
  lines[1] = (lines[1] or ''):gsub('^>%s?', '')
  local text = table.concat(lines, '\n')
  if vim.trim(text) == '' then
    return
  end
  if s.busy then
    notify('still waiting for the agent', vim.log.levels.WARN)
    return
  end
  s.busy = true
  local user = prefixed('user', text)
  vim.api.nvim_buf_set_lines(s.buf, row, -1, false, vim.list_extend(vim.list_extend({}, user), { PROMPT }))
  set_prompt_row(s, row + #user)
  vim.api.nvim_win_set_cursor(0, { vim.api.nvim_buf_line_count(s.buf), #PROMPT })
  M.run(
    s.bundle,
    { 'agent', 'preview', 'send', '--authoring-bundle', s.bundle.name, '--session-id', s.id, '--utterance', text },
    M.SEND_TIMEOUT_MS,
    function(result, msg)
      s.busy = false
      if not result then
        append(s, prefixed('error', msg))
        return
      end
      local out = {}
      for _, m in ipairs(type(result.messages) == 'table' and result.messages or {}) do
        if type(m.message) == 'string' then
          vim.list_extend(out, prefixed(m.role or 'agent', m.message))
        end
      end
      append(s, #out > 0 and out or { 'agent: (no reply)' })
    end
  )
end

---@param on_done? fun()
local function end_session(s, on_done)
  if s.ended then
    return
  end
  s.ended = true
  if M.sessions[key(s.bundle)] == s then
    M.sessions[key(s.bundle)] = nil
  end
  M.run(
    s.bundle,
    { 'agent', 'preview', 'end', '--authoring-bundle', s.bundle.name, '--session-id', s.id },
    M.END_TIMEOUT_MS,
    function(result, msg)
      if result then
        notify(('ended preview of %s, traces in %s'):format(s.bundle.name, tostring(result.tracesPath)))
      else
        notify('ending preview of ' .. s.bundle.name .. ' failed: ' .. msg, vim.log.levels.WARN)
      end
      if on_done then
        on_done()
      end
    end
  )
end

local function open(s, live)
  local buf = vim.api.nvim_create_buf(false, true)
  s.buf = buf
  vim.api.nvim_create_autocmd('BufWipeout', {
    buffer = buf,
    once = true,
    callback = function()
      end_session(s)
    end,
  })
  vim.api.nvim_buf_set_name(buf, 'agentscript-preview://' .. key(s.bundle))
  vim.bo[buf].bufhidden = 'wipe'
  -- Undo would take back transcript lines under the prompt mark.
  vim.bo[buf].undolevels = -1
  vim.bo[buf].filetype = 'agentscript-preview'
  vim.b[buf].agentscript_bundle = s.bundle
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
    ('# %s preview, %s actions. <CR> sends the prompt.'):format(s.bundle.name, live and 'live' or 'simulated'),
    PROMPT,
  })
  set_prompt_row(s, 1)
  vim.api.nvim_open_win(buf, true, { split = 'below' })
  vim.api.nvim_win_set_cursor(0, { 2, #PROMPT })
  vim.keymap.set({ 'n', 'i' }, '<CR>', function()
    send(s)
  end, { buffer = buf, desc = 'Send the prompt to the agent' })
end

vim.api.nvim_create_autocmd('VimLeavePre', {
  group = vim.api.nvim_create_augroup('agentscript-sf', { clear = true }),
  callback = function()
    exiting = true
    local pending = 0
    local function done()
      pending = pending - 1
    end
    for _, s in pairs(M.sessions) do
      pending = pending + 1
      if s.id then
        end_session(s, done)
      else
        s.on_started = done
      end
    end
    vim.wait(M.EXIT_WAIT_MS, function()
      return pending == 0
    end, 50)
  end,
})

--- :AgentScriptPreview[!] [name]
---@param name? string
---@param live? boolean use live actions instead of simulated ones
function M.preview(name, live)
  local bundle, err = M.bundle(name)
  if not bundle then
    notify(err, vim.log.levels.ERROR)
    return
  end
  local k = key(bundle)
  local s = M.sessions[k]
  if s then
    if not s.buf then
      notify('preview of ' .. bundle.name .. ' is still starting')
      return
    end
    -- bufhidden=wipe: while the session lives, its buffer is in a window.
    vim.api.nvim_set_current_win(vim.fn.win_findbuf(s.buf)[1])
    return
  end
  s = { bundle = bundle }
  M.sessions[k] = s
  notify('starting preview of ' .. bundle.name .. ' ...')
  M.run(
    bundle,
    {
      'agent',
      'preview',
      'start',
      '--authoring-bundle',
      bundle.name,
      live and '--use-live-actions' or '--simulate-actions',
    },
    M.START_TIMEOUT_MS,
    function(result, msg, _, timed_out)
      if not result or type(result.sessionId) ~= 'string' then
        M.sessions[k] = nil
        if not s.cancel then
          msg = msg or 'sf agent preview start returned no sessionId'
          notify(msg .. (timed_out and '; is Agentforce turned on in the org?' or ''), vim.log.levels.ERROR)
        end
        if s.on_started then
          s.on_started()
        end
        return
      end
      s.id = result.sessionId
      if exiting or s.cancel then
        end_session(s, s.on_started)
        return
      end
      local ok, open_err = pcall(open, s, live)
      if not ok then
        if s.buf and vim.api.nvim_buf_is_valid(s.buf) then
          vim.api.nvim_buf_delete(s.buf, { force = true })
        end
        end_session(s)
        notify('could not open the preview of ' .. bundle.name .. ': ' .. open_err, vim.log.levels.ERROR)
      end
    end
  )
end

--- Completion for :AgentScriptPreviewEnd: active session bundle names.
---@param arglead string
---@return string[]
function M.complete_preview_end(arglead)
  local names = {}
  for _, s in pairs(M.sessions) do
    local name = s.bundle and s.bundle.name
    if name and vim.startswith(name, arglead) then
      names[name] = true
    end
  end
  local out = vim.tbl_keys(names)
  table.sort(out)
  return out
end

--- :AgentScriptPreviewEnd [name]
--- Explicitly end an active (or starting) preview session and close its split.
---@param name? string
---@param on_done? fun(ok: boolean, msg: string)
function M.preview_end(name, on_done)
  local target
  if name then
    local bundle = M.bundle(name)
    if bundle then
      target = M.sessions[key(bundle)]
    end
    if not target then
      for _, s in pairs(M.sessions) do
        if s.bundle and s.bundle.name == name then
          target = s
          break
        end
      end
    end
  else
    local bundle = M.bundle()
    if bundle then
      target = M.sessions[key(bundle)]
    end
    if not target then
      local open_sessions = vim.tbl_values(M.sessions)
      if #open_sessions == 1 then
        target = open_sessions[1]
      elseif #open_sessions > 1 then
        local names = vim.tbl_map(function(s)
          return s.bundle.name
        end, open_sessions)
        table.sort(names)
        local msg = 'multiple preview sessions open (' .. table.concat(names, ', ') .. '); pass [name]'
        notify(msg, vim.log.levels.WARN)
        if on_done then
          on_done(false, msg)
        end
        return
      end
    end
  end
  if not target then
    local msg = 'no active preview session' .. (name and (' for ' .. name) or '')
    notify(msg, vim.log.levels.WARN)
    if on_done then
      on_done(false, msg)
    end
    return
  end
  if not target.id then
    target.cancel = true
    local prev_cb = target.on_started
    target.on_started = function()
      if prev_cb then
        prev_cb()
      end
      if on_done then
        on_done(true, 'ended preview of ' .. target.bundle.name)
      end
    end
    notify('cancelling starting preview of ' .. target.bundle.name)
    return
  end
  local buf = target.buf
  end_session(target, function()
    if on_done then
      on_done(true, 'ended preview of ' .. target.bundle.name)
    end
  end)
  if buf and vim.api.nvim_buf_is_valid(buf) then
    vim.api.nvim_buf_delete(buf, { force = true })
  end
end

return M
