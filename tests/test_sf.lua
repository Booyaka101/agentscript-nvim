-- Headless test for :AgentScriptValidate and :AgentScriptPreview.
-- Run from the repo root:  nvim -l tests/test_sf.lua
--
-- A stub sf (tests/fake_sf.js) goes first on PATH, as a .cmd on Windows and a
-- shell script elsewhere. It replays output captured from a real org
-- (tests/fixtures/sf) and records the argv it was given, so every case here
-- checks both what the plugin sent and what it did with sf's answer.

local script = arg[0]
local root = vim.fs.normalize(vim.fn.fnamemodify(script, ':p:h:h'))
vim.opt.runtimepath:prepend(root)
vim.g.agentscript_nvim_no_auto_setup = 1
vim.cmd.runtime('plugin/agentscript-nvim.lua')
require('agentscript-nvim').setup()

local sf = require('agentscript-nvim.sf')
local opts = require('agentscript-nvim').opts

-- io.write, not print: after the <CR> keypresses print() drops newlines.
local failures = 0
local function check(ok, label, detail)
  if not ok then
    failures = failures + 1
  end
  io.write(('%s  %s%s\n'):format(ok and 'PASS' or 'FAIL', label, not ok and detail and (' — ' .. detail) or ''))
end

local notes = {}
vim.notify = function(msg, level)
  table.insert(notes, { msg = msg, level = level })
end
local function last_note()
  return (notes[#notes] or {}).msg or ''
end

local is_win = vim.fn.has('win32') == 1
local sep = is_win and ';' or ':'
local tmp = vim.fs.joinpath(root, 'tests', 'tmp-sf')
vim.fn.delete(tmp, 'rf')
vim.fn.mkdir(tmp, 'p')

local function write(path, text)
  vim.fn.mkdir(vim.fs.dirname(path), 'p')
  local f = assert(io.open(path, 'wb'))
  f:write(text)
  f:close()
end
local function read(path)
  local f = assert(io.open(path, 'rb'))
  local s = f:read('*a')
  f:close()
  return s
end

-- The stub sf. On Windows it mirrors npm's layout: a .cmd on PATH and a
-- node entry point under <rootPath>/bin, which the plugin runs directly.
local fake_js = vim.fs.joinpath(root, 'tests', 'fake_sf.js')
local fakebin = vim.fs.joinpath(tmp, 'bin')
local sfroot = vim.fs.joinpath(tmp, 'sfroot')
if is_win then
  write(vim.fs.joinpath(sfroot, 'bin', 'run.js'), ('require(%s);\n'):format(vim.json.encode(fake_js)))
  write(vim.fs.joinpath(fakebin, 'sf.cmd'), '@echo off\r\nnode "' .. fake_js .. '" %*\r\n')
else
  write(vim.fs.joinpath(fakebin, 'sf'), '#!/bin/sh\nexec node "' .. fake_js .. '" "$@"\n')
  vim.uv.fs_chmod(vim.fs.joinpath(fakebin, 'sf'), 493) -- 0755
end
local log = vim.fs.joinpath(tmp, 'argv.jsonl')
vim.env.FAKE_SF_LOG = log
vim.env.FAKE_SF_ROOT = sfroot
local real_path = vim.env.PATH

local function calls()
  local out = {}
  if vim.uv.fs_stat(log) then
    for line in read(log):gmatch('[^\n]+') do
      table.insert(out, vim.json.decode(line))
    end
  end
  return out
end
local function last_call()
  local c = calls()
  return c[#c] or { args = {} }
end

-- A copy of the captured project, so cases can rewrite the .agent file.
local fixture_project = vim.fs.joinpath(root, 'tests', 'fixtures', 'sf', 'project')
local function copy_project(to)
  for name, type in vim.fs.dir(fixture_project, { depth = 10 }) do
    if type == 'file' then
      write(vim.fs.joinpath(to, name), read(vim.fs.joinpath(fixture_project, name)))
    end
  end
end
local project = vim.fs.joinpath(tmp, 'project')
local bundle_dir = vim.fs.joinpath(project, 'force-app', 'main', 'default', 'aiAuthoringBundles', 'Nvim_Probe')
local agent_file = vim.fs.joinpath(bundle_dir, 'Nvim_Probe.agent')
copy_project(project)
local agent_text = read(agent_file)

local function same_path(a, b)
  a, b = vim.fs.normalize(a), vim.fs.normalize(b)
  return is_win and a:lower() == b:lower() or a == b
end

--- Run an ex command and wait until it has notified `n` more times.
local function run(cmd, n)
  local before = #notes
  vim.cmd(cmd)
  local ok = vim.wait(15000, function()
    return #notes >= before + (n or 2)
  end, 20)
  if not ok then
    check(false, ':' .. cmd .. ' notified ' .. (n or 2) .. ' times', vim.inspect(vim.list_slice(notes, before + 1)))
  end
end

local function sf_diags()
  local d = vim.diagnostic.get(vim.fn.bufnr(agent_file), { namespace = sf.ns })
  table.sort(d, function(a, b)
    return a.lnum < b.lnum
  end)
  return d
end

local function edit(text)
  write(agent_file, text)
  vim.cmd('edit! ' .. vim.fn.fnameescape(agent_file))
end

-- sf missing: one error naming the install doc, nothing spawned ------------

local empty = vim.fs.joinpath(tmp, 'empty')
vim.fn.mkdir(empty, 'p')
vim.env.PATH = empty
edit(agent_text)
run('AgentScriptValidate', 1)
check(
  last_note():match('sf not found on PATH') and last_note():find(sf.INSTALL_DOC, 1, true),
  'sf missing: error names the install doc',
  last_note()
)
check(#calls() == 0, 'sf missing: nothing spawned')

vim.env.PATH = fakebin .. sep .. real_path

-- Not a bundle: one error saying what it looked for, nothing spawned -------

local loose = vim.fs.joinpath(project, 'loose', 'Loose.agent')
write(loose, agent_text)
vim.cmd('edit ' .. vim.fn.fnameescape(loose))
run('AgentScriptValidate', 1)
check(
  last_note():match('not an authoring bundle: no .*[/\\]loose%.bundle%-meta%.xml$') and not last_note():find('\n'),
  'no bundle-meta.xml: one-line error saying what it looked for',
  last_note()
)
check(#calls() == 0, 'no bundle-meta.xml: nothing spawned')

-- Completion: bundles in the package directories, not the rest of the project

local bundles = vim.fs.dirname(bundle_dir)
write(vim.fs.joinpath(bundles, 'Another_Bot', 'Another_Bot.agent'), agent_text)
write(vim.fs.joinpath(project, 'unpackaged', 'aiAuthoringBundles', 'Hidden', 'Hidden.agent'), agent_text)
local names = vim.fn.getcompletion('AgentScriptValidate ', 'cmdline')
check(
  vim.deep_equal(names, { 'Another_Bot', 'Nvim_Probe' }),
  'completion: bundles in packageDirectories',
  vim.inspect(names)
)
names = vim.fn.getcompletion('AgentScriptPreview! Nv', 'cmdline')
check(vim.deep_equal(names, { 'Nvim_Probe' }), 'completion: filters by prefix', vim.inspect(names))
vim.fn.delete(vim.fs.joinpath(bundles, 'Another_Bot'), 'rf')

-- validate pass -------------------------------------------------------------

vim.env.FAKE_SF_MODE = 'pass'
edit(agent_text)
local buf = vim.api.nvim_get_current_buf()
vim.diagnostic.set(sf.ns, buf, { { lnum = 0, col = 0, message = 'stale', severity = vim.diagnostic.severity.ERROR } })
run('AgentScriptValidate')
check(last_note() == 'agentscript-nvim: validated Nvim_Probe', 'validate pass: notifies', last_note())
check(#sf_diags() == 0, 'validate pass: clears the namespace')
local c = last_call()
check(
  vim.deep_equal(c.args, { 'agent', 'validate', 'authoring-bundle', '--api-name', 'Nvim_Probe', '--json' }),
  'validate pass: argv',
  vim.inspect(c.args)
)
check(same_path(c.cwd, project), 'validate pass: runs from the sfdx project root', c.cwd)
if is_win then
  local all = calls()
  check(
    #all == 2 and all[1].args[1] == 'version',
    'windows: resolves sf once via `sf version --verbose`',
    vim.inspect(vim.tbl_map(function(e)
      return e.args[1]
    end, all))
  )
end

opts.target_org = 'agentscript-dev'
run('AgentScriptValidate Nvim_Probe')
c = last_call()
check(
  vim.deep_equal(c.args, {
    'agent',
    'validate',
    'authoring-bundle',
    '--api-name',
    'Nvim_Probe',
    '--json',
    '--target-org',
    'agentscript-dev',
  }),
  'explicit name + target_org: argv',
  vim.inspect(c.args)
)
opts.target_org = nil

vim.env.FAKE_SF_MODE = 'noisy'
run('AgentScriptValidate')
check(last_note() == 'agentscript-nvim: validated Nvim_Probe', 'json after a line of other output', last_note())

-- validate fail: two errors as diagnostics and quickfix ---------------------

local function check_two_errors(label, with_ranges)
  local d = sf_diags()
  check(#d == 2, label .. ': two diagnostics', vim.inspect(d))
  if #d ~= 2 then
    return
  end
  local lines = vim.api.nvim_buf_get_lines(vim.fn.bufnr(agent_file), 0, -1, false)
  check(
    d[1].lnum == 41 and d[1].col == 51 and d[2].lnum == 42 and d[2].col == 50,
    label .. ': positions',
    ('%d:%d %d:%d'):format(d[1].lnum, d[1].col, d[2].lnum, d[2].col)
  )
  check(
    d[1].message == "CompilationError: 'nowhere' is not defined in subagent"
      and d[2].message == "CompilationError: 'elsewhere' is not defined in subagent",
    label .. ': messages',
    d[1].message .. ' | ' .. d[2].message
  )
  check(
    d[1].severity == vim.diagnostic.severity.ERROR and d[1].source == 'sf agent validate',
    label .. ': severity and source'
  )
  if with_ranges then
    check(
      lines[42]:sub(d[1].col + 1, d[1].end_col) == '@subagent.nowhere'
        and lines[43]:sub(d[2].col + 1, d[2].end_col) == '@subagent.elsewhere',
      label .. ': ranges cover the bad references',
      lines[42]:sub(d[1].col + 1, d[1].end_col) .. ' | ' .. lines[43]:sub(d[2].col + 1, d[2].end_col)
    )
  end
end

vim.env.FAKE_SF_MODE = 'fail'
run('AgentScriptValidate')
check(last_note() == 'agentscript-nvim: Nvim_Probe: 2 errors', 'validate fail: notifies the count', last_note())
check_two_errors('validate fail', true)
local qf = vim.fn.getqflist({ title = 0, items = 0 })
check(
  qf.title == 'sf agent validate Nvim_Probe'
    and #qf.items == 2
    and qf.items[1].lnum == 42
    and qf.items[1].col == 52
    and qf.items[2].lnum == 43
    and qf.items[2].col == 51
    and qf.items[1].bufnr == vim.fn.bufnr(agent_file)
    and qf.items[1].text:match('nowhere'),
  'validate fail: quickfix list',
  vim.inspect(qf)
)
local nr = vim.fn.getqflist({ nr = '$' }).nr
run('AgentScriptValidate')
check(
  vim.fn.getqflist({ nr = '$' }).nr == nr and #vim.fn.getqflist() == 2,
  'validate fail again: replaces its quickfix list instead of stacking another'
)

vim.env.FAKE_SF_MODE = 'pass'
run('AgentScriptValidate')
check(
  #sf_diags() == 0 and #vim.fn.getqflist() == 0,
  'validate pass after fail: clears diagnostics and its quickfix list'
)

-- Two validates in flight: the later one wins even if it returns first
vim.env.FAKE_SF_MODE = 'fail'
vim.env.FAKE_SF_DELAY = '1500'
local n_before = #calls()
run('AgentScriptValidate', 1)
vim.wait(5000, function()
  return #calls() > n_before
end, 20)
local slow_pid = last_call().pid
vim.env.FAKE_SF_MODE = 'pass'
vim.env.FAKE_SF_DELAY = nil
run('AgentScriptValidate')
vim.wait(10000, function()
  return not pcall(assert, vim.uv.kill(slow_pid, 0))
end, 50)
vim.wait(500)
check(
  last_note() == 'agentscript-nvim: validated Nvim_Probe' and #sf_diags() == 0,
  "concurrent validate: the earlier run's late failure is dropped",
  last_note()
)

vim.api.nvim_buf_set_lines(0, 0, 0, false, { '# unsaved' })
run('AgentScriptValidate', 3)
check(
  notes[#notes - 2].msg == 'agentscript-nvim: Nvim_Probe has unsaved changes; sf validates the file on disk'
    and notes[#notes - 2].level == vim.log.levels.WARN,
  'unsaved buffer: warns that sf reads the file on disk',
  notes[#notes - 2].msg
)
vim.cmd('edit!')

-- Fallback: no data.errors, positions from `[Ln X, Col Y]` ------------------

vim.env.FAKE_SF_MODE = 'fail-nodata'
run('AgentScriptValidate')
check_two_errors('fallback regex', false)

-- CRLF file: same columns ---------------------------------------------------

vim.env.FAKE_SF_MODE = 'fail'
edit((agent_text:gsub('\n', '\r\n')))
check(vim.bo.fileformat == 'dos', 'crlf: buffer reads as dos')
run('AgentScriptValidate')
check_two_errors('crlf', true)

-- Non-ASCII before the error: sf counts characters, diagnostics want bytes --

vim.env.FAKE_SF_MODE = 'unicode'
local unicode_line = '            go_to_escalatiön: @utils.transition to @subagent.nöwhere'
edit((agent_text:gsub('            go_to_escalation: @utils%.transition to @subagent%.nowhere', unicode_line)))
run('AgentScriptValidate')
local d = sf_diags()
local hit = vim.tbl_filter(function(x)
  return x.lnum == 41
end, d)[1]
check(
  #d == 4 and hit and hit.col == 26 and hit.end_col == #unicode_line,
  'unicode: character columns become byte columns',
  hit and ('col=%d end_col=%d #line=%d'):format(hit.col, hit.end_col, #unicode_line) or vim.inspect(d)
)
edit(agent_text)

-- No usable positions: sf's message as one line -----------------------------

vim.diagnostic.reset(sf.ns)
vim.env.FAKE_SF_MODE = 'noorg'
run('AgentScriptValidate')
check(
  last_note() == 'agentscript-nvim: No default environment found. Use -o or --target-org to specify an environment.',
  'no default org: shows NoDefaultEnvError message',
  last_note()
)
check(#sf_diags() == 0, 'no default org: no diagnostics')

vim.env.FAKE_SF_MODE = 'unknown'
run('AgentScriptValidate')
check(
  last_note():match('^agentscript%-nvim: Warning: agent frobnicate is not a sf command%.')
    and not last_note():find('[\n»]'),
  "plugin-agent missing: sf's unknown-command message on one line",
  last_note()
)

-- Timeout: reported once, on time, and the process is killed ----------------

vim.env.FAKE_SF_MODE = 'hang'
local saved = sf.VALIDATE_TIMEOUT_MS
sf.VALIDATE_TIMEOUT_MS = 1500
local t0 = vim.uv.hrtime()
run('AgentScriptValidate')
local ms = (vim.uv.hrtime() - t0) / 1e6
check(
  last_note():match('sf agent validate authoring%-bundle timed out after') and ms < 6000,
  'timeout: reported on time',
  ('%s after %dms'):format(last_note(), ms)
)
local pid = last_call().pid
local dead = vim.wait(10000, function()
  return not pcall(assert, vim.uv.kill(pid, 0))
end, 100)
check(dead, 'timeout: the hung sf is killed', 'pid ' .. tostring(pid))
sf.VALIDATE_TIMEOUT_MS = saved

saved = sf.START_TIMEOUT_MS
sf.START_TIMEOUT_MS = 1500
run('AgentScriptPreview')
check(
  last_note():match('sf agent preview start timed out after .*; is Agentforce turned on in the org%?$')
    and next(sf.sessions) == nil,
  'preview start timeout: asks whether Agentforce is on, no session left',
  last_note()
)
sf.START_TIMEOUT_MS = saved

-- Preview: start, three turns, end on wipeout -------------------------------

local function only_session()
  return select(2, next(sf.sessions))
end
local function wait_preview()
  vim.wait(15000, function()
    return vim.bo.filetype == 'agentscript-preview'
  end, 20)
  return vim.api.nvim_get_current_buf()
end
--- Type `text` at the prompt, which is always the last line, and send it.
local function say(pbuf, text)
  local lines = vim.split(text, '\n')
  lines[1] = '> ' .. lines[1]
  vim.api.nvim_buf_set_lines(pbuf, -2, -1, false, lines)
  vim.api.nvim_feedkeys(vim.keycode('<CR>'), 'x', false)
  local s = only_session()
  vim.wait(15000, function()
    return not s.busy
  end, 20)
end
local function send_argv(session, text)
  return {
    'agent',
    'preview',
    'send',
    '--authoring-bundle',
    'Nvim_Probe',
    '--session-id',
    session.id,
    '--utterance',
    text,
    '--json',
  }
end

vim.env.FAKE_SF_MODE = 'pass'
local src_win = vim.api.nvim_get_current_win()
run('AgentScriptPreview', 1)
local pbuf = wait_preview()
local pname = vim.api.nvim_buf_get_name(pbuf)
check(vim.bo.filetype == 'agentscript-preview', 'preview: opens the scratch split')
c = last_call()
check(
  vim.deep_equal(c.args, {
    'agent',
    'preview',
    'start',
    '--authoring-bundle',
    'Nvim_Probe',
    '--simulate-actions',
    '--json',
  }),
  'preview: start argv',
  vim.inspect(c.args)
)
local session = only_session()
check(session and session.id == '4a9ba646-a103-4d73-8dc4-8efaa8fb1af3', 'preview: stores result.sessionId')

local n_calls = #calls()
vim.api.nvim_set_current_win(src_win)
vim.cmd('AgentScriptPreview')
check(
  vim.api.nvim_get_current_buf() == pbuf and #calls() == n_calls and #vim.fn.win_findbuf(pbuf) == 1,
  'preview: a second call focuses the existing split'
)
vim.cmd('AgentScriptPreview')
check(
  vim.api.nvim_get_current_buf() == pbuf and #calls() == n_calls and vim.tbl_count(sf.sessions) == 1,
  'preview: called from the chat itself, stays on its session'
)

local turns = { 'Hi there', 'Can you say "hello"\non two lines?', 'I want to talk to a human' }
for i, text in ipairs(turns) do
  say(pbuf, text)
  c = last_call()
  check(
    vim.deep_equal(c.args, send_argv(session, text)),
    ('preview: turn %d sends the prompt as one argv element'):format(i),
    vim.inspect(c.args)
  )
end
local transcript = vim.api.nvim_buf_get_lines(pbuf, 0, -1, false)
local expected = {
  'user: Hi there',
  'agent: Hello! How can I assist you today?',
  'user: Can you say "hello"',
  'on two lines?',
  'agent: Hello!',
  'How can I help you with questions related to my capabilities?',
  'user: I want to talk to a human',
  'agent: I am connecting you to a human agent now. If you have any specific questions in the meantime, please let me know!',
  '> ',
}
check(
  vim.deep_equal(vim.list_slice(transcript, 2), expected),
  'preview: transcript, prompt last',
  table.concat(transcript, '\n')
)

vim.cmd('silent normal! u')
check(
  vim.deep_equal(vim.api.nvim_buf_get_lines(pbuf, 0, -1, false), transcript),
  'preview: undo leaves the transcript alone'
)
vim.api.nvim_buf_set_lines(pbuf, 1, 3, false, {})
say(pbuf, 'after an edit')
c = last_call()
transcript = vim.api.nvim_buf_get_lines(pbuf, -4, -1, false)
check(
  vim.deep_equal(c.args, send_argv(session, 'after an edit'))
    and vim.deep_equal(transcript, { 'user: after an edit', 'agent: Hello! How can I assist you today?', '> ' }),
  'preview: the prompt survives deleting transcript lines above it',
  vim.inspect(c.args) .. '\n' .. table.concat(transcript, '\n')
)

run('AgentScriptValidate')
c = last_call()
check(
  c.args[3] == 'authoring-bundle' and c.args[5] == 'Nvim_Probe' and same_path(c.cwd, project),
  "validate from the chat: validates the chat's bundle in its project",
  vim.inspect(c)
)

run('bwipeout ' .. pbuf, 1)
c = last_call()
check(
  vim.deep_equal(c.args, {
    'agent',
    'preview',
    'end',
    '--authoring-bundle',
    'Nvim_Probe',
    '--session-id',
    '4a9ba646-a103-4d73-8dc4-8efaa8fb1af3',
    '--json',
  }),
  'preview: wipeout runs end',
  vim.inspect(c.args)
)
local ended = vim.json.decode(read(vim.fs.joinpath(root, 'tests', 'fixtures', 'sf', 'preview-end.json')))
check(
  last_note() == 'agentscript-nvim: ended preview of Nvim_Probe, traces in ' .. ended.result.tracesPath,
  'preview: prints the trace location',
  last_note()
)
check(next(sf.sessions) == nil, 'preview: session forgotten after end')

-- Same bundle name in two projects: two sessions ----------------------------

local project2 = vim.fs.joinpath(tmp, 'project2')
copy_project(project2)
local agent_file2 = project2 .. agent_file:sub(#project + 1)
vim.cmd.edit(vim.fn.fnameescape(agent_file))
run('AgentScriptPreview', 1)
local pbuf1 = wait_preview()
vim.cmd.wincmd('p')
vim.cmd.edit(vim.fn.fnameescape(agent_file2))
run('AgentScriptPreview', 1)
local pbuf2 = wait_preview()
local starts = vim.tbl_filter(function(e)
  return e.args[3] == 'start'
end, calls())
check(
  pbuf1 ~= pbuf2
    and vim.tbl_count(sf.sessions) == 2
    and same_path(starts[#starts - 1].cwd, project)
    and same_path(starts[#starts].cwd, project2),
  'two projects, same bundle name: separate sessions, each run from its project'
)
run('silent bwipeout ' .. pbuf1 .. ' ' .. pbuf2, 2)
check(next(sf.sessions) == nil, 'two projects: both sessions end')

-- The split can't open: the session sf started is ended, not leaked ---------

local blocker = vim.api.nvim_create_buf(true, true)
vim.api.nvim_buf_set_name(blocker, pname)
vim.cmd.edit(vim.fn.fnameescape(agent_file))
local wins = #vim.api.nvim_list_wins()
local ends_before = #vim.tbl_filter(function(e)
  return e.args[3] == 'end'
end, calls())
run('AgentScriptPreview', 3)
local failed = vim.tbl_filter(function(n)
  return n.msg:match('could not open the preview of Nvim_Probe: .*E95')
end, notes)
check(
  #failed == 1
    and #vim.api.nvim_list_wins() == wins
    and next(sf.sessions) == nil
    and #vim.tbl_filter(function(e)
      return e.args[3] == 'end'
    end, calls()) == ends_before + 1,
  'preview window fails to open: error shown, session ended, nothing left open',
  vim.inspect(vim.list_slice(notes, #notes - 2))
)
vim.api.nvim_buf_delete(blocker, { force = true })

-- Start failure: error, no split ---------------------------------------------

vim.env.FAKE_SF_MODE = 'noorg'
wins = #vim.api.nvim_list_wins()
run('AgentScriptPreview')
check(
  last_note():match('No default environment found') and #vim.api.nvim_list_wins() == wins and next(sf.sessions) == nil,
  'preview start failure: error, no split, no session',
  last_note()
)

-- :AgentScriptPreviewEnd: explicit end, single sf call, cancel starting -----

vim.env.FAKE_SF_MODE = 'pass'
vim.cmd.edit(vim.fn.fnameescape(agent_file))
run('AgentScriptPreview', 1)
pbuf = wait_preview()
local end_comp = vim.fn.getcompletion('AgentScriptPreviewEnd ', 'cmdline')
check(vim.deep_equal(end_comp, { 'Nvim_Probe' }), 'preview end completion: active session names', vim.inspect(end_comp))
local ends_before_explicit = #vim.tbl_filter(function(e)
  return e.args[3] == 'end'
end, calls())
run('AgentScriptPreviewEnd', 1)
vim.wait(500)
local ends_after_explicit = #vim.tbl_filter(function(e)
  return e.args[3] == 'end'
end, calls())
check(
  ends_after_explicit == ends_before_explicit + 1 and not vim.api.nvim_buf_is_valid(pbuf) and next(sf.sessions) == nil,
  'AgentScriptPreviewEnd: closes split, ends session once (no double end on wipeout)',
  ('%d ends, valid=%s, sessions=%d'):format(
    ends_after_explicit - ends_before_explicit,
    tostring(vim.api.nvim_buf_is_valid(pbuf)),
    vim.tbl_count(sf.sessions)
  )
)
run('AgentScriptPreviewEnd', 1)
check(
  notes[#notes].level == vim.log.levels.WARN and last_note():find('no active preview session', 1, true) ~= nil,
  'AgentScriptPreviewEnd: warns when no session is open',
  last_note()
)

-- Cancel a still-starting preview via :AgentScriptPreviewEnd
vim.env.FAKE_SF_DELAY = '800'
local wins_before_cancel = #vim.api.nvim_list_wins()
local cancel_done, cancel_ok = false, nil
run('AgentScriptPreview', 1)
vim.env.FAKE_SF_DELAY = nil
sf.preview_end('Nvim_Probe', function(ok)
  cancel_done, cancel_ok = true, ok
end)
vim.wait(15000, function()
  return cancel_done
end, 20)
check(
  cancel_done and cancel_ok and next(sf.sessions) == nil and #vim.api.nvim_list_wins() == wins_before_cancel,
  'AgentScriptPreviewEnd: cancels a starting preview without opening a split'
)

-- Bang, and VimLeavePre ending every session exactly once -------------------

vim.env.FAKE_SF_MODE = 'pass'
run('AgentScriptPreview!', 1)
pbuf = wait_preview()
check(last_call().args[6] == '--use-live-actions', 'preview!: live actions', vim.inspect(last_call().args))

vim.env.FAKE_SF_MODE = 'expired'
say(pbuf, 'still there?')
local tail = vim.api.nvim_buf_get_lines(pbuf, -3, -1, false)
check(
  tail[1]
      == "error: Preview session '00000000-dead-beef-0000-000000000000' is invalid or has expired. " .. 'Start a new session with "sf agent preview start".'
    and tail[2] == '> ',
  "preview: a failed send shows sf's error in the transcript",
  table.concat(tail, '\n')
)

-- A second preview still starting when Neovim quits.
vim.env.FAKE_SF_MODE = 'pass'
vim.cmd.wincmd('p')
vim.cmd.edit(vim.fn.fnameescape(agent_file2))
vim.env.FAKE_SF_DELAY = '1500'
run('AgentScriptPreview', 1)
vim.env.FAKE_SF_DELAY = nil
local function ends()
  return #vim.tbl_filter(function(e)
    return e.args[3] == 'end'
  end, calls())
end
ends_before = ends()
wins = #vim.api.nvim_list_wins()
vim.api.nvim_exec_autocmds('VimLeavePre', {})
check(
  ends() == ends_before + 2 and next(sf.sessions) == nil and #vim.api.nvim_list_wins() == wins,
  'VimLeavePre: ends the open session and the one that was starting, opens nothing',
  ('%d ends, %d sessions, %d windows'):format(
    ends() - ends_before,
    vim.tbl_count(sf.sessions),
    #vim.api.nvim_list_wins()
  )
)
vim.cmd('bwipeout ' .. pbuf)
vim.wait(1000)
check(ends() == ends_before + 2, 'VimLeavePre then wipeout: end runs once per session')

-- :checkhealth runs the same sf the commands do -----------------------------

local run_health = dofile(vim.fs.joinpath(root, 'tests', 'health_helper.lua'))
local health_ok, report = run_health('silent checkhealth agentscript-nvim')
check(
  health_ok
    and report:find('sf: @salesforce/cli/2.151.7 win32-x64 node-v22.18.0', 1, true)
    and report:find('sf agent validate authoring-bundle --help exits 0', 1, true),
  'checkhealth: sf version and the agent command',
  report:match('agentscript%-nvim: sf.*') or report
)

-- subagent_at_cursor: indentation, comments, start_agent, non-subagent ------

local cur_buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_lines(cur_buf, 0, -1, false, {
  '# subagent ignored_comment:',
  'config:',
  '    subagent indented_not_a_block:',
  '    agent_name: "Support_Bot"',
  '',
  'start_agent router:',
  '    description: "Route user"',
  '',
  'subagent order_status:  # inline comment',
  '    # comment inside block',
  '    description: "Order status"',
  '',
  '    reasoning:',
  '        instructions: ->',
  '            | Check order',
  '# column-0 comment inside subagent',
  '    actions:',
  '',
  'topic legacy_topic:',
  '    description: "Legacy"',
  '',
  'subagent returns:',
  '    description: "Returns"',
})
check(sf.subagent_at_cursor(cur_buf, 1) == nil, 'subagent_at_cursor: top comment returns nil')
check(sf.subagent_at_cursor(cur_buf, 3) == nil, 'subagent_at_cursor: indented subagent inside config returns nil')
check(sf.subagent_at_cursor(cur_buf, 4) == nil, 'subagent_at_cursor: inside config returns nil')
check(sf.subagent_at_cursor(cur_buf, 6) == 'router', 'subagent_at_cursor: on start_agent header')
check(sf.subagent_at_cursor(cur_buf, 7) == 'router', 'subagent_at_cursor: inside start_agent body')
check(sf.subagent_at_cursor(cur_buf, 9) == 'order_status', 'subagent_at_cursor: header with inline comment')
check(sf.subagent_at_cursor(cur_buf, 10) == 'order_status', 'subagent_at_cursor: indented comment in subagent')
check(sf.subagent_at_cursor(cur_buf, 12) == 'order_status', 'subagent_at_cursor: blank line in subagent')
check(sf.subagent_at_cursor(cur_buf, 15) == 'order_status', 'subagent_at_cursor: deeply indented template line')
check(sf.subagent_at_cursor(cur_buf, 17) == 'order_status', 'subagent_at_cursor: after column-0 comment in subagent')
check(sf.subagent_at_cursor(cur_buf, 20) == nil, 'subagent_at_cursor: topic block stops scan and returns nil')
check(sf.subagent_at_cursor(cur_buf, 23) == 'returns', 'subagent_at_cursor: second subagent block')
vim.api.nvim_buf_delete(cur_buf, { force = true })

-- :AgentScriptPublish[!] [name] [source-type=Bot] ---------------------------

vim.env.FAKE_SF_MODE = 'pass'
edit(agent_text)
run('AgentScriptPublish')
c = last_call()
check(
  vim.deep_equal(c.args, { 'agent', 'publish', 'authoring-bundle', '--api-name', 'Nvim_Probe', '--json' }),
  'publish pass: default argv',
  vim.inspect(c.args)
)
check(
  last_note() == 'agentscript-nvim: published Nvim_Probe (deployed 1, retrieved 2)',
  'publish pass: summary notification',
  last_note()
)

run('AgentScriptPublish! Nvim_Probe source-type=Bot')
c = last_call()
check(
  vim.deep_equal(c.args, {
    'agent',
    'publish',
    'authoring-bundle',
    '--api-name',
    'Nvim_Probe',
    '--skip-retrieve',
    '--source-type',
    'Bot',
    '--json',
  }),
  'publish! + source-type=Bot: argv',
  vim.inspect(c.args)
)
check(
  last_note() == 'agentscript-nvim: published Nvim_Probe (deployed 1, retrieved 0)',
  'publish!: summary reflects skipped retrieve',
  last_note()
)

local pub_done, pub_ok, pub_msg = false, nil, nil
sf.publish({ name = 'Nvim_Probe', skip_retrieve = true, source_type = 'Bot' }, function(ok, msg)
  pub_done, pub_ok, pub_msg = true, ok, msg
end)
vim.wait(15000, function()
  return pub_done
end, 20)
check(
  pub_done and pub_ok and pub_msg:match('published Nvim_Probe') ~= nil,
  'publish Lua API: callback succeeds',
  pub_msg
)

local pub_comp = vim.fn.getcompletion('AgentScriptPublish ', 'cmdline')
check(
  vim.tbl_contains(pub_comp, 'Nvim_Probe') and vim.tbl_contains(pub_comp, 'source-type=Bot'),
  'publish completion: bundle names and source-type=Bot',
  vim.inspect(pub_comp)
)

-- Strict allowlisting rejects arbitrary flags/values without spawning sf.
local calls_before = #calls()
for _, bad in ipairs({
  'AgentScriptPublish --target-org=evil',
  'AgentScriptPublish source-type=Evil',
  'AgentScriptPublish unknown=1',
  'AgentScriptPublish Nvim_Probe ExtraArg',
}) do
  run(bad, 1)
  check(notes[#notes].level == vim.log.levels.ERROR, 'publish allowlist rejects: ' .. bad, last_note())
end
check(#calls() == calls_before, 'publish allowlist: nothing spawned on rejected args')

-- Publish compile error populates diagnostics + quickfix (reusing M.diagnostics)
vim.env.FAKE_SF_MODE = 'fail'
run('AgentScriptPublish')
check(last_note() == 'agentscript-nvim: Nvim_Probe: 2 errors', 'publish fail: notifies error count', last_note())
local pd = sf_diags()
local pqf = vim.fn.getqflist({ title = 0, items = 0 })
check(
  #pd == 2
    and pd[1].lnum == 41
    and pd[1].col == 51
    and pd[1].source == 'sf agent publish'
    and pqf.title == 'sf agent publish Nvim_Probe'
    and #pqf.items == 2,
  'publish fail: diagnostics and quickfix populated',
  vim.inspect({ diags = pd, qf = pqf })
)

vim.env.FAKE_SF_MODE = 'fail-nodata'
run('AgentScriptPublish')
check(#sf_diags() == 2, 'publish fail-nodata: regex fallback diagnostics')

vim.env.FAKE_SF_MODE = 'pass'
run('AgentScriptPublish')
check(#sf_diags() == 0 and #vim.fn.getqflist() == 0, 'publish pass after fail: clears diagnostics and quickfix')

vim.env.FAKE_SF_MODE = 'fail-soft'
run('AgentScriptPublish')
check(last_note():find('Publish rejected by org', 1, true) ~= nil, 'publish fail-soft: surfaces errors', last_note())

-- Concurrent publish guard: second publish of same bundle is refused
vim.env.FAKE_SF_MODE = 'pass'
vim.env.FAKE_SF_DELAY = '1200'
local p1_done, p2_done, p2_ok, p2_msg = false, false, nil, nil
local c_before_conc = #calls()
sf.publish({ name = 'Nvim_Probe' }, function()
  p1_done = true
end)
sf.publish({ name = 'Nvim_Probe' }, function(ok, msg)
  p2_done, p2_ok, p2_msg = true, ok, msg
end)
check(
  p2_done and p2_ok == false and tostring(p2_msg):match('already running') ~= nil,
  'concurrent publish guard: rejects second publish immediately',
  tostring(p2_msg)
)
vim.wait(15000, function()
  return p1_done
end, 20)
vim.env.FAKE_SF_DELAY = nil
check(#calls() == c_before_conc + 1, 'concurrent publish guard: only one sf process spawned')

-- Publish timeout clears guard and kills hung sf
vim.env.FAKE_SF_MODE = 'hang'
saved = sf.PUBLISH_TIMEOUT_MS
sf.PUBLISH_TIMEOUT_MS = 1500
run('AgentScriptPublish')
check(
  last_note():match('sf agent publish authoring%-bundle timed out after') ~= nil,
  'publish timeout: reported with subcommand name',
  last_note()
)
sf.PUBLISH_TIMEOUT_MS = saved
vim.env.FAKE_SF_MODE = 'pass'
run('AgentScriptPublish')
check(last_note():match('published Nvim_Probe') ~= nil, 'publish timeout: guard released for next publish', last_note())

-- :AgentScriptMcpActions and sf.mcp_actions() -------------------------------

-- Worked example: cursor inside `subagent escalation:` (line 48 of Nvim_Probe.agent)
edit(agent_text)
vim.api.nvim_win_set_cursor(0, { 48, 4 })
vim.env.FAKE_SF_MODE = 'pass'
run('AgentScriptMcpActions mcp-server-id=0XS000000000001 tool=lookup_order')
c = last_call()
check(
  vim.deep_equal(c.args, {
    'agent',
    'mcp',
    'asset',
    'afscript',
    '--mcp-server-id',
    '0XS000000000001',
    '--tool',
    'lookup_order',
    '--authoring-bundle',
    'Nvim_Probe',
    '--subagent',
    'escalation',
    '--json',
  }),
  'mcp_actions: cursor infers --authoring-bundle and --subagent',
  vim.inspect(c.args)
)
check(
  last_note() == 'agentscript-nvim: generated 1 MCP action for Nvim_Probe',
  'mcp_actions: notifies generated action count',
  last_note()
)
local reloaded = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n')
check(
  reloaded:find('# injected by sf agent mcp asset afscript (escalation)', 1, true) ~= nil,
  'mcp_actions: clean buffer reloaded via checktime'
)

-- Multiple tools, asset-ids, explicit subagent, multi-action skipped summary
edit(agent_text)
vim.env.FAKE_SF_MODE = 'mcp-multi'
local mcp_done, mcp_ok, mcp_msg = false, nil, nil
sf.mcp_actions({
  mcp_server_id = '0XS000000000001',
  tool = { 'lookup_order', 'cancel_order' },
  asset_id = '1XO000000000001',
  subagent = 'off_topic',
  bundle = 'Nvim_Probe',
}, function(ok, msg)
  mcp_done, mcp_ok, mcp_msg = true, ok, msg
end)
vim.wait(15000, function()
  return mcp_done
end, 20)
c = last_call()
check(
  mcp_done
    and mcp_ok
    and mcp_msg == 'generated 2 MCP actions for Nvim_Probe (1 added, 1 already present)'
    and vim.deep_equal(c.args, {
      'agent',
      'mcp',
      'asset',
      'afscript',
      '--mcp-server-id',
      '0XS000000000001',
      '--tool',
      'lookup_order',
      '--tool',
      'cancel_order',
      '--asset-id',
      '1XO000000000001',
      '--authoring-bundle',
      'Nvim_Probe',
      '--subagent',
      'off_topic',
      '--json',
    }),
  'mcp_actions Lua API: multiple tools + asset-id + skipped count',
  tostring(mcp_msg) .. ' | ' .. vim.inspect(c.args)
)

-- Modified-buffer safety: unsaved edits are NEVER clobbered by checktime
edit(agent_text)
vim.api.nvim_win_set_cursor(0, { 48, 4 })
vim.api.nvim_buf_set_lines(0, 0, 0, false, { '# MY UNSAVED LOCAL EDIT' })
check(vim.bo.modified == true, 'mcp_actions modified setup: buffer is dirty')
vim.env.FAKE_SF_MODE = 'pass'
mcp_done, mcp_ok = false, nil
local notes_before_mod = #notes
sf.mcp_actions({ mcp_server_id = '0XS000000000001', tool = 'lookup_order' }, function(ok)
  mcp_done, mcp_ok = true, ok
end)
vim.wait(15000, function()
  return mcp_done
end, 20)
local warn_notes = vim.tbl_filter(function(n)
  return n.level == vim.log.levels.WARN and n.msg:find('unsaved changes', 1, true) ~= nil
end, vim.list_slice(notes, notes_before_mod + 1))
local first_line = vim.api.nvim_buf_get_lines(0, 0, 1, false)[1]
local all_lines = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n')
check(
  mcp_done
    and mcp_ok
    and #warn_notes == 1
    and first_line == '# MY UNSAVED LOCAL EDIT'
    and all_lines:find('# injected by sf agent mcp asset afscript', 1, true) == nil,
  'mcp_actions modified-buffer safety: warns and preserves unsaved edits',
  vim.inspect({ warn = warn_notes, first = first_line })
)
vim.cmd('edit!')

-- Strict allowlisting and validation on mcp_actions
calls_before = #calls()
for _, bad in ipairs({
  'AgentScriptMcpActions --mcp-server-id=0XS1',
  'AgentScriptMcpActions foo=bar',
  'AgentScriptMcpActions bareword',
}) do
  run(bad, 1)
  check(notes[#notes].level == vim.log.levels.ERROR, 'mcp_actions allowlist rejects: ' .. bad, last_note())
end
-- Cursor inside config: without subagent= fails cleanly in non-interactive API
vim.api.nvim_win_set_cursor(0, { 8, 4 })
mcp_done, mcp_ok, mcp_msg = false, nil, nil
sf.mcp_actions({ mcp_server_id = '0XS1', tool = 'lookup_order' }, function(ok, msg)
  mcp_done, mcp_ok, mcp_msg = true, ok, msg
end)
check(
  mcp_done and mcp_ok == false and tostring(mcp_msg):match('subagent is required') ~= nil,
  'mcp_actions non-interactive: errors cleanly when cursor outside subagent',
  tostring(mcp_msg)
)
check(#calls() == calls_before, 'mcp_actions validation: nothing spawned on rejected calls')

-- Interactive :AgentScriptMcpActions prompts via vim.ui.input only for omitted args
edit(agent_text)
vim.api.nvim_win_set_cursor(0, { 48, 4 }) -- inside subagent escalation: so subagent is inferred, not prompted
local real_input = vim.ui.input
local prompts_seen = {}
local answers = { '0XS000000000009', 'lookup_order' }
vim.ui.input = function(o, cb)
  table.insert(prompts_seen, o.prompt)
  cb(table.remove(answers, 1))
end
run('AgentScriptMcpActions')
vim.ui.input = real_input
c = last_call()
check(
  #prompts_seen == 2
    and prompts_seen[1]:find('MCP server ID', 1, true) ~= nil
    and prompts_seen[2]:find('MCP tool', 1, true) ~= nil
    and vim.tbl_contains(c.args, '0XS000000000009')
    and vim.tbl_contains(c.args, 'escalation'),
  'mcp_actions interactive: prompts for missing server/tool, infers subagent from cursor',
  vim.inspect({ prompts = prompts_seen, args = c.args })
)

-- Interactive cancel: aborts cleanly without spawning sf
local cancel_calls = #calls()
vim.ui.input = function(_, cb)
  cb(nil)
end
run('AgentScriptMcpActions', 1)
vim.ui.input = real_input
check(
  #calls() == cancel_calls and last_note():find('cancelled', 1, true) ~= nil,
  'mcp_actions interactive cancel: aborts cleanly without spawning sf',
  last_note()
)

-- Cross-bundle safety: cursor inside current bundle must NOT leak subagent to a different explicit bundle
local other_bundle = vim.fs.joinpath(bundles, 'Other_Bot')
write(vim.fs.joinpath(other_bundle, 'Other_Bot.agent'), agent_text)
write(vim.fs.joinpath(other_bundle, 'Other_Bot.bundle-meta.xml'), '<AiAuthoringBundle/>')
edit(agent_text)
vim.api.nvim_win_set_cursor(0, { 48, 4 })
local cross_done, cross_ok, cross_msg = false, nil, nil
sf.mcp_actions({ mcp_server_id = '0XS1', tool = 'lookup_order', bundle = 'Other_Bot' }, function(ok, msg)
  cross_done, cross_ok, cross_msg = true, ok, msg
end)
check(
  cross_done and cross_ok == false and tostring(cross_msg):match('subagent is required') ~= nil,
  'mcp_actions cross-bundle: does not infer subagent from a different buffer',
  tostring(cross_msg)
)
vim.fn.delete(other_bundle, 'rf')

-- Publish modified-buffer warning
edit(agent_text)
vim.api.nvim_buf_set_lines(0, 0, 0, false, { '# unsaved publish edit' })
vim.env.FAKE_SF_MODE = 'pass'
run('AgentScriptPublish', 3)
check(
  notes[#notes - 2].msg == 'agentscript-nvim: Nvim_Probe has unsaved changes; sf publishes the file on disk'
    and notes[#notes - 2].level == vim.log.levels.WARN,
  'publish unsaved buffer: warns that sf reads the file on disk',
  notes[#notes - 2].msg
)
vim.cmd('edit!')

local mcp_comp = vim.fn.getcompletion('AgentScriptMcpActions bundle=', 'cmdline')
check(
  vim.deep_equal(mcp_comp, { 'bundle=Nvim_Probe' }),
  'mcp_actions completion: completes bundle= names',
  vim.inspect(mcp_comp)
)

-- :AgentScriptMcpList (vim.ui.select picker -> sf agent mcp asset afscript) -

edit(agent_text)
vim.api.nvim_win_set_cursor(0, { 48, 4 })
vim.env.FAKE_SF_MODE = 'pass'
local real_select = vim.ui.select
local select_prompts, select_counts = {}, {}
vim.ui.select = function(items, o, cb)
  table.insert(select_prompts, o.prompt)
  table.insert(select_counts, #items)
  cb(items[1])
end
local pick_done, pick_ok, pick_msg = false, nil, nil
sf.mcp_pick({}, function(ok, msg)
  pick_done, pick_ok, pick_msg = true, ok, msg
end)
vim.wait(15000, function()
  return pick_done
end, 20)
vim.ui.select = real_select
c = last_call()
check(
  pick_done
    and pick_ok
    and #select_prompts == 2
    and select_prompts[1]:find('Select MCP server', 1, true) ~= nil
    and select_prompts[2]:find('Select MCP tool', 1, true) ~= nil
    and select_counts[2] == 1 -- filters out inactive MCP_TOOL and non-tool MCP_RESOURCE
    and vim.deep_equal(c.args, {
      'agent',
      'mcp',
      'asset',
      'afscript',
      '--mcp-server-id',
      '0XS000000000001',
      '--tool',
      'McpTool__lookup_order',
      '--authoring-bundle',
      'Nvim_Probe',
      '--subagent',
      'escalation',
      '--json',
    }),
  'mcp_pick: two-step vim.ui.select filters active MCP tools and injects into cursor subagent',
  vim.inspect({ prompts = select_prompts, counts = select_counts, msg = pick_msg, args = c.args })
)

-- One-step :AgentScriptMcpList <server_id> skips server listing
select_prompts = {}
vim.ui.select = function(items, o, cb)
  table.insert(select_prompts, o.prompt)
  cb(items[1])
end
pick_done, pick_ok = false, nil
sf.mcp_pick({ mcp_server_id = '0XS000000000001' }, function(ok)
  pick_done, pick_ok = true, ok
end)
vim.wait(15000, function()
  return pick_done
end, 20)
vim.ui.select = real_select
check(
  pick_done and pick_ok and #select_prompts == 1 and select_prompts[1]:find('Select MCP tool', 1, true) ~= nil,
  'mcp_pick with server id: skips server picker and lists assets directly',
  vim.inspect(select_prompts)
)

-- All tools inactive -> warns to run sf agent mcp asset replace
vim.env.FAKE_SF_MODE = 'inactive'
pick_done, pick_ok, pick_msg = false, nil, nil
sf.mcp_pick({ mcp_server_id = '0XS000000000001' }, function(ok, msg)
  pick_done, pick_ok, pick_msg = true, ok, msg
end)
vim.wait(15000, function()
  return pick_done
end, 20)
check(
  pick_done and pick_ok == false and tostring(pick_msg):find('sf agent mcp asset replace', 1, true) ~= nil,
  'mcp_pick inactive tools: warns with allowlist hint',
  tostring(pick_msg)
)

-- Cancelled picker aborts cleanly
vim.env.FAKE_SF_MODE = 'pass'
vim.ui.select = function(_, _, cb)
  cb(nil)
end
pick_done, pick_ok, pick_msg = false, nil, nil
sf.mcp_pick({}, function(ok, msg)
  pick_done, pick_ok, pick_msg = true, ok, msg
end)
vim.wait(15000, function()
  return pick_done
end, 20)
vim.ui.select = real_select
check(
  pick_done and pick_ok == false and tostring(pick_msg):find('cancelled', 1, true) ~= nil,
  'mcp_pick cancel: aborts cleanly',
  tostring(pick_msg)
)

-- Non-bundle buffer fails up front before calling sf agent mcp list
vim.cmd('edit ' .. vim.fn.fnameescape(loose))
local calls_before_nonbundle = #calls()
pick_done, pick_ok, pick_msg = false, nil, nil
sf.mcp_pick({}, function(ok, msg)
  pick_done, pick_ok, pick_msg = true, ok, msg
end)
check(
  pick_done
    and pick_ok == false
    and #calls() == calls_before_nonbundle
    and tostring(pick_msg):find('not an authoring bundle', 1, true) ~= nil,
  'mcp_pick non-bundle: fails immediately before calling sf',
  tostring(pick_msg)
)

local mcp_list_comp = vim.fn.getcompletion('AgentScriptMcpList bundle=', 'cmdline')
check(
  vim.deep_equal(mcp_list_comp, { 'bundle=Nvim_Probe' }),
  'mcp_list completion: completes bundle= names',
  vim.inspect(mcp_list_comp)
)

-- test_diagnostics: expected subagent on line 1 (0-based 0) is not overwritten by actual
local line1_buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_lines(line1_buf, 0, -1, false, {
  'subagent first_subagent:',
  '    description: "Line 1"',
  'subagent second_subagent:',
  '    description: "Line 3"',
})
local line1_res = sf.test_diagnostics({
  testCases = {
    {
      testNumber = 1,
      testScorerResults = {
        {
          scorerName = 'topic_assertion',
          scorerResponse = '{"status":"FAIL","expectedValue":"first_subagent","actualValue":"second_subagent","reasoning":"wrong"}',
        },
      },
    },
  },
}, line1_buf)
check(
  #line1_res.diags == 1 and line1_res.diags[1].lnum == 0,
  'test_diagnostics: expected subagent on line 1 (lnum=0) is preserved over actual',
  vim.inspect(line1_res.diags)
)
vim.api.nvim_buf_delete(line1_buf, { force = true })

-- :AgentScriptTestRun (Agentforce Studio + legacy Testing Center) -----------

local eval_meta = vim.fs.joinpath(
  project,
  'force-app',
  'main',
  'default',
  'aiEvaluationDefinitions',
  'Nvim_Probe_Test.aiEvaluationDefinition-meta.xml'
)
write(eval_meta, '<AiEvaluationDefinition/>')
local test_comp = vim.fn.getcompletion('AgentScriptTestRun ', 'cmdline')
check(
  vim.tbl_contains(test_comp, 'Nvim_Probe_Test')
    and vim.tbl_contains(test_comp, 'test-runner=agentforce-studio')
    and vim.tbl_contains(test_comp, 'wait=10'),
  'test run completion: local metadata definitions and allowlisted options',
  vim.inspect(test_comp)
)

-- Studio pass
edit(agent_text)
vim.env.FAKE_SF_MODE = 'pass'
run('AgentScriptTestRun Nvim_Probe_Test wait=5 test-runner=agentforce-studio')
c = last_call()
check(
  vim.deep_equal(c.args, {
    'agent',
    'test',
    'run',
    '--api-name',
    'Nvim_Probe_Test',
    '--wait',
    '5',
    '--test-runner',
    'agentforce-studio',
    '--json',
  }),
  'test run pass: argv',
  vim.inspect(c.args)
)
check(last_note() == 'agentscript-nvim: test Nvim_Probe_Test: 2/2 passed', 'test run pass: summary', last_note())
check(
  #vim.diagnostic.get(vim.fn.bufnr(agent_file), { namespace = sf.test_ns }) == 0,
  'test run pass: test namespace clean'
)

-- Studio fail -> diagnostic pinned to `subagent escalation:` (line 47, 0-based 46) + quickfix
vim.env.FAKE_SF_MODE = 'fail'
run('AgentScriptTestRun Nvim_Probe_Test')
local tdiags = vim.diagnostic.get(vim.fn.bufnr(agent_file), { namespace = sf.test_ns })
local tqf = vim.fn.getqflist({ title = 0, items = 0 })
check(
  last_note() == 'agentscript-nvim: test Nvim_Probe_Test: 1/2 passed, 1 failed'
    and #tdiags == 1
    and tdiags[1].lnum == 46
    and tdiags[1].source == 'sf agent test'
    and tdiags[1].message:find('Routed to off_topic instead of escalation', 1, true) ~= nil
    and tqf.title == 'sf agent test Nvim_Probe_Test'
    and #tqf.items == 1
    and tqf.items[1].lnum == 47,
  'test run studio fail: diagnostic pinned to subagent escalation and quickfix populated',
  vim.inspect({ note = last_note(), diags = tdiags, qf = tqf })
)

-- Legacy Testing Center fail with exitCode=1 still extracts envelope.result.testCases
vim.env.FAKE_SF_MODE = 'legacy-fail'
run('AgentScriptTestRun Nvim_Probe_Test')
tdiags = vim.diagnostic.get(vim.fn.bufnr(agent_file), { namespace = sf.test_ns })
check(
  last_note() == 'agentscript-nvim: test Nvim_Probe_Test: 0/1 passed, 1 failed'
    and #tdiags == 1
    and tdiags[1].lnum == 46
    and tdiags[1].message:find('Expected topic escalation', 1, true) ~= nil,
  'test run legacy fail (exit 1): parses envelope.result.testCases into diagnostics',
  vim.inspect({ note = last_note(), diags = tdiags })
)

-- Pass clears previous test diagnostics and quickfix
vim.env.FAKE_SF_MODE = 'pass'
run('AgentScriptTestRun Nvim_Probe_Test')
check(
  #vim.diagnostic.get(vim.fn.bufnr(agent_file), { namespace = sf.test_ns }) == 0 and #vim.fn.getqflist() == 0,
  'test run pass after fail: clears test diagnostics and quickfix'
)

-- wait=0 starts async job and reports resume hint
run('AgentScriptTestRun Nvim_Probe_Test wait=0')
c = last_call()
check(
  not vim.tbl_contains(c.args, '--wait')
    and last_note():find('sf agent test resume --job-id 4KB000000000001', 1, true) ~= nil,
  'test run wait=0: omits --wait and prints resume command',
  last_note()
)

-- Interactive picker when [name] is omitted calls `sf agent test list`
vim.ui.select = function(items, _, cb)
  cb(items[1])
end
run('AgentScriptTestRun', 3)
vim.ui.select = real_select
c = last_call()
check(
  c.args[2] == 'test' and c.args[3] == 'run' and vim.tbl_contains(c.args, 'Nvim_Probe_Test'),
  'test run without name: lists org tests and runs selected definition',
  vim.inspect(c.args)
)

-- Allowlisting rejects disallowed flags without spawning sf
calls_before = #calls()
for _, bad in ipairs({
  'AgentScriptTestRun --api-name=foo',
  'AgentScriptTestRun Nvim_Probe_Test wait=99',
  'AgentScriptTestRun Nvim_Probe_Test test-runner=bogus',
  'AgentScriptTestRun Nvim_Probe_Test unknown=1',
}) do
  run(bad, 1)
  check(notes[#notes].level == vim.log.levels.ERROR, 'test run allowlist rejects: ' .. bad, last_note())
end
check(#calls() == calls_before, 'test run allowlist: nothing spawned on rejected args')

-- Concurrent test run guard
vim.env.FAKE_SF_DELAY = '1000'
local t1_done, t2_done, t2_ok, t2_msg = false, false, nil, nil
local c_before_tconc = #calls()
sf.test_run({ name = 'Nvim_Probe_Test' }, function()
  t1_done = true
end)
sf.test_run({ name = 'Nvim_Probe_Test' }, function(ok, msg)
  t2_done, t2_ok, t2_msg = true, ok, msg
end)
check(
  t2_done and t2_ok == false and tostring(t2_msg):find('already running', 1, true) ~= nil,
  'concurrent test run guard: rejects second overlapping run',
  tostring(t2_msg)
)
vim.wait(15000, function()
  return t1_done
end, 20)
vim.env.FAKE_SF_DELAY = nil
check(#calls() == c_before_tconc + 1, 'concurrent test run guard: only one sf process spawned')

-- Opt-in validate_on_save autocmd -------------------------------------------

edit(agent_text)
vim.bo.filetype = 'agentscript'
vim.env.FAKE_SF_MODE = 'pass'
local calls_before_save = #calls()
vim.cmd('silent write')
vim.wait(300)
check(#calls() == calls_before_save, 'validate_on_save default false: saving does not spawn sf')

require('agentscript-nvim').setup({ validate_on_save = true })
local notes_before_save = #notes
vim.cmd('silent write')
vim.wait(15000, function()
  return #notes >= notes_before_save + 2
end, 20)
check(
  last_note() == 'agentscript-nvim: validated Nvim_Probe',
  'validate_on_save=true: saving an authoring bundle triggers validation',
  last_note()
)

-- Loose .agent file outside an authoring bundle is a silent no-op on save
vim.cmd('edit ' .. vim.fn.fnameescape(loose))
vim.bo.filetype = 'agentscript'
calls_before_save = #calls()
notes_before_save = #notes
vim.cmd('silent write')
vim.wait(300)
check(
  #calls() == calls_before_save and #notes == notes_before_save,
  'validate_on_save=true: loose .agent file is a silent no-op on save',
  vim.inspect(vim.list_slice(notes, notes_before_save + 1))
)
require('agentscript-nvim').setup({ validate_on_save = false })

vim.env.PATH = real_path
vim.fn.delete(tmp, 'rf')
print(failures == 0 and 'SF TEST PASSED' or (failures .. ' TEST(S) FAILED'))
os.exit(failures == 0 and 0 or 1)
