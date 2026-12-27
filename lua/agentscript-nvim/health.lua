-- :checkhealth agentscript-nvim

local M = {}

local SOURCE_LABEL = {
  user = 'user-configured cmd',
  managed = 'managed install (:AgentScriptInstall)',
  path = 'agentscript-lsp on PATH',
  npx = 'npx fallback',
}

local function lsp_semantic_tokens(state)
  for _, client in ipairs(vim.lsp.get_clients({ name = 'agentscript' })) do
    local caps = client.server_capabilities
    local stp = caps and caps.semanticTokensProvider
    if
      (stp ~= nil and stp ~= false and stp ~= vim.NIL)
      or (type(client.supports_method) == 'function' and client:supports_method('textDocument/semanticTokens/full'))
    then
      return true, 'active LSP client'
    end
  end
  if state and state.semanticTokens == true then
    return true, 'managed server'
  end
  return false
end

local function check_plugin()
  local health = vim.health
  health.start('agentscript-nvim')

  if vim.fn.has('nvim-0.11') == 1 then
    health.ok('Neovim ' .. tostring(vim.version()))
  else
    health.error('Neovim 0.11+ required')
  end

  for _, tool in ipairs({ 'node', 'npm', 'npx' }) do
    if vim.fn.executable(tool) == 1 then
      health.ok(tool .. ': ' .. vim.fn.exepath(tool))
    else
      health.warn(tool .. ' not found on PATH (needed for the language server)')
    end
  end

  local agentscript = require('agentscript-nvim')
  local install = require('agentscript-nvim.install')
  local _, pointer_err = install.active()
  if pointer_err then
    health.error(pointer_err)
  end
  local cmd, source = agentscript.resolve_cmd(agentscript.opts)
  if not cmd then
    health.error('no language server available', { 'install Node.js, then run :AgentScriptInstall' })
    return
  end
  local msg = 'server: ' .. SOURCE_LABEL[source] .. ' -> ' .. table.concat(cmd, ' ')
  if source == 'npx' then
    health.warn(msg, {
      'npx runs whatever @sf-agentscript/lsp-server is currently published, unverified',
      'run :AgentScriptInstall for a version-verified local install (historical startup-crash background: salesforce/agentscript#73)',
    })
  else
    health.ok(msg)
  end

  local lock = vim.fs.joinpath(install.dir(), 'install.lock')
  if vim.uv.fs_stat(lock) then
    health.warn('server install/rollback lock: ' .. lock, {
      'an install may still be running in another Neovim',
      'after a crash, confirm its npm/node children have stopped before removing this lock',
    })
  end
  local state = install.state()
  if state then
    local line = ('managed install: %s via %s path — %s (%s)'):format(
      tostring(state.version),
      tostring(state.path),
      state.verified and 'verification passed' or 'verification FAILED',
      tostring(state.reason)
    )
    if state.verified then
      health.ok(line)
    else
      health.warn(line, { 'run :AgentScriptInstall to retry' })
    end
    if state.rejected then
      health.warn('server upgrade rejected; previous version retained: ' .. tostring(state.rejected.reason), {
        'run :AgentScriptInstall to retry',
      })
    end
    local active = install.active()
    if active and active.previous then
      health.info('previous server retained (:AgentScriptRollback verifies it before switching)')
    end
  elseif not pointer_err and install.server_js() then
    health.warn('managed install: verification state missing; run :AgentScriptInstall to verify a fresh generation')
  elseif not pointer_err then
    health.info('managed install: never run (:AgentScriptInstall installs a version-verified server)')
  end

  local has_semantic_tokens, sem_source = lsp_semantic_tokens(state)
  if has_semantic_tokens then
    health.ok('LSP semantic tokens: supported (' .. sem_source .. ')')
  end

  local ts = require('agentscript-nvim.treesitter')
  if ts.available() then
    local st = ts.state()
    if not st then
      health.warn('tree-sitter grammar: version unknown (built before agentscript-nvim 0.3.0): ' .. ts.parser_path(), {
        'run :AgentScriptTSBuild to build and verify the currently published grammar',
      })
    else
      local line = ('tree-sitter grammar: %s via %s path, %s (%s)'):format(
        tostring(st.version),
        tostring(st.path),
        st.verified and 'verification passed' or 'verification FAILED',
        tostring(st.reason)
      )
      if st.path == 'fallback' or st.path == 'pinned-offline' or not st.verified then
        health.warn(line, {
          'the pinned ' .. ts.PIN .. ' cannot parse 3.x syntax such as `escalate`',
          'run :AgentScriptTSBuild to retry the published grammar',
        })
      else
        health.ok(line)
        if st.path == 'requested' then
          health.info(
            'pinned by :AgentScriptTSBuild ' .. st.version .. '; run it with no argument to track the published grammar'
          )
        end
      end
      if type(st.rejected) == 'table' then
        health.warn(
          ('tree-sitter grammar: published %s failed to build or verify (%s): %s'):format(
            tostring(st.rejected.version),
            tostring(st.rejected.at),
            tostring(st.rejected.reason)
          ),
          { 'kept ' .. st.version .. '; run :AgentScriptTSBuild to retry' }
        )
      end
    end
  elseif has_semantic_tokens then
    health.ok(
      ('tree-sitter parser not built (optional: LSP semantic tokens supported by %s; fallback regex syntax covers non-LSP buffers)'):format(
        sem_source
      )
    )
  else
    health.info('tree-sitter parser not built (using fallback regex syntax)', {
      'run :AgentScriptTSBuild (needs npm, tar and a C compiler: cc/gcc/clang/zig)',
    })
  end
end

local function check_sf()
  local health = vim.health
  health.start(
    'agentscript-nvim: sf (:AgentScriptValidate, :AgentScriptPreview, :AgentScriptPublish, :AgentScriptMcpActions, :AgentScriptMcpList, :AgentScriptTestRun)'
  )
  local sf = require('agentscript-nvim.sf')
  local install = require('agentscript-nvim.install')
  if not sf.exe() then
    health.warn('sf not found on PATH', { 'install the Salesforce CLI: ' .. sf.INSTALL_DOC })
    return
  end
  -- The same argv the commands use, so this checks what they will run.
  local done, prefix, err = false, nil, nil
  sf.resolve(function(p, e)
    done, prefix, err = true, p, e
  end)
  vim.wait(sf.SEND_TIMEOUT_MS + 1000, function()
    return done
  end, 50)
  if not prefix then
    health.error(err or 'resolving sf timed out')
    return
  end
  -- Through install.system so a hung sf can't hold :checkhealth past the timeout.
  local res = {}
  local probes = { version = { '--version' }, help = { 'agent', 'validate', 'authoring-bundle', '--help' } }
  for name, args in pairs(probes) do
    install.system(vim.list_extend(vim.list_extend({}, prefix), args), {}, 30000, function(r)
      res[name] = r
    end)
  end
  vim.wait(31000, function()
    return res.version and res.help
  end, 50)
  local timed_out = { code = 124, stdout = '', stderr = 'timed out' }
  local v, h = res.version or timed_out, res.help or timed_out
  if v.code == 0 then
    health.ok('sf: ' .. sf.one_line(v.stdout))
  else
    health.warn(('sf --version exited %d: %s'):format(v.code, sf.one_line(v.stderr)))
  end
  if h.code == 0 then
    health.ok('sf agent validate authoring-bundle --help exits 0')
  else
    health.error(
      ('sf agent validate authoring-bundle --help exited %d: %s'):format(h.code, sf.one_line(h.stderr)),
      { 'update the Salesforce CLI; the agent commands ship with it: ' .. sf.INSTALL_DOC }
    )
  end
  local opts = require('agentscript-nvim').opts
  health.info('target org: ' .. (opts.target_org or "sf's default (set target_org in setup() to pin one)"))
  if opts.validate_on_save then
    health.info('validate_on_save: enabled (runs :AgentScriptValidate on authoring bundle saves)')
  end
end

function M.check()
  check_plugin()
  check_sf()
end

return M
