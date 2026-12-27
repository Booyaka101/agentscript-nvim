-- No network or user data: real npm/server stubs against an isolated install.
-- Run: nvim -l tests/test_upgrades.lua
local root = vim.fs.normalize(vim.fn.fnamemodify(arg[0], ':p:h:h'))
vim.opt.runtimepath:prepend(root)
local install = require('agentscript-nvim.install')
local tmp = vim.fn.tempname()
local failures = 0
local function check(ok, label)
  print((ok and 'PASS  ' or 'FAIL  ') .. label)
  if not ok then
    failures = failures + 1
  end
end
install.dir = function()
  return tmp
end
local version, behavior = '9.9.1', '9.9.1=ok'
install.resolve_latest = function(done)
  vim.schedule(function()
    done(version)
  end)
end
install.npm_install_cmd = function()
  return { 'node', vim.fs.joinpath(root, 'tests', 'fake_npm.js'), behavior }
end
local function run(action)
  local done, result, message = false, nil, nil
  action(function(ok, msg)
    done, result, message = true, ok, msg
  end)
  assert(
    vim.wait(15000, function()
      return done
    end, 10),
    'test action timed out'
  )
  return result, message
end
local function verify(js)
  return run(function(done)
    install.verify(js, done)
  end)
end
local function snapshot()
  return install.read_file(vim.fs.joinpath(tmp, 'active.json')), install.server_js()
end
local function unchanged(pointer, js, label)
  local now, cmd = snapshot()
  check(now == pointer and cmd == js and verify(js), label)
  check(not vim.uv.fs_stat(vim.fs.joinpath(tmp, 'install.lock')), label .. ': lock released')
end

local ok = run(install.install)
check(ok and install.state().version == version, 'initial install is verified')
local first_pointer, first_js = snapshot()
check(first_js:find('versions', 1, true) ~= nil, 'server resolves to immutable generation')

-- Invalid pointers must not be replaced or misreported as a legacy install.
local pointer_path = vim.fs.joinpath(tmp, 'active.json')
for _, content in ipairs({
  '{',
  '[]',
  '{"current":"../outside"}',
  '{"current":false}',
  '{"current":"versions/1-2","previous":{}}',
}) do
  assert(install.write_file(pointer_path, content))
  local accepted, message = run(install.install)
  check(not accepted and message:find('invalid active server pointer', 1, true), 'invalid pointer blocks install')
  check(
    install.read_file(pointer_path) == content and not install.cmd() and not install.state(),
    'invalid pointer is preserved and does not select legacy state'
  )
  accepted = run(install.rollback)
  check(not accepted, 'invalid pointer blocks rollback')
end
assert(install.write_file(pointer_path, first_pointer))

-- Unknown cleanup status must preserve staging and the lock for explicit recovery.
local system = install.system
install.system = function(_, _, _, done)
  done({ code = 124, cleanup_pending = true })
end
local accepted, message = run(install.install)
install.system = system
check(not accepted and message:find('lock retained', 1, true), 'unconfirmed npm cleanup retains lock')
check(vim.uv.fs_stat(vim.fs.joinpath(tmp, 'install.lock')), 'unsafe cleanup does not unlock')
vim.uv.fs_unlink(vim.fs.joinpath(tmp, 'install.lock')) -- stub launched no process
unchanged(first_pointer, first_js, 'unsafe cleanup: previous server untouched')

local saved_resolve = install.resolve_latest
install.resolve_latest = function(done)
  done(nil, true)
end
accepted, message = run(install.install)
install.resolve_latest = saved_resolve
check(not accepted and message:find('lock retained', 1, true), 'unconfirmed registry cleanup retains lock')
vim.uv.fs_unlink(vim.fs.joinpath(tmp, 'install.lock')) -- stub launched no process

local saved_verify = install.verify
install.verify = function(_, done)
  done(false, 'simulated cleanup failure', true)
end
accepted, message = run(install.install)
install.verify = saved_verify
check(not accepted and message:find('lock retained', 1, true), 'unconfirmed verification cleanup retains lock')
vim.uv.fs_unlink(vim.fs.joinpath(tmp, 'install.lock')) -- stub launched no verifier
unchanged(first_pointer, first_js, 'unconfirmed verification: active pointer untouched')

local marker = vim.fs.joinpath(tmp, 'child-marker')
local tree_result
install.system({ 'node', vim.fs.joinpath(root, 'tests', 'stub_process_tree.js'), marker }, {}, 1000, function(res)
  tree_result = res
end)
assert(
  vim.wait(10000, function()
    return tree_result ~= nil
  end, 10),
  'tree timeout did not finish'
)
check(tree_result.code == 124 and not tree_result.cleanup_pending, 'timeout confirms process-tree termination')
local marker_after = install.read_file(marker)
check(marker_after ~= nil, 'process-tree fixture started a writing child')
vim.wait(200, function()
  return false
end, 20)
check(install.read_file(marker) == marker_after, 'no child writes after timeout callback')

for _, capabilities in ipairs({ 'null', 'false', '"not capabilities"' }) do
  local invalid_js = vim.fs.joinpath(tmp, 'bad-server.js')
  local response = '{"jsonrpc":"2.0","id":1,"result":{"capabilities":' .. capabilities .. '}}'
  assert(
    install.write_file(
      invalid_js,
      'process.stdin.once("data", () => { const body = '
        .. vim.json.encode(response)
        .. '; process.stdout.write(`Content-Length: ${Buffer.byteLength(body)}\\r\\n\\r\\n${body}`); });'
    )
  )
  local verified = verify(invalid_js)
  check(not verified, 'invalid capabilities rejected: ' .. capabilities)
end

local noisy_js = vim.fs.joinpath(tmp, 'noisy-server.js')
assert(
  install.write_file(noisy_js, 'process.stdin.once("data", () => process.stdout.write("x".repeat(1024 * 1024 + 1)));')
)
accepted, message = verify(noisy_js)
check(not accepted and message:find('output limit', 1, true), 'unbounded verification output rejected')

local lowercase_js = vim.fs.joinpath(tmp, 'lowercase-server.js')
assert(
  install.write_file(
    lowercase_js,
    'process.stdin.once("data", () => { const body = JSON.stringify({id:1,result:{capabilities:{}}});'
      .. ' process.stdout.write(`content-length: ${Buffer.byteLength(body)}\\r\\n\\r\\n${body}`); });'
  )
)
check(verify(lowercase_js), 'LSP header field names are case-insensitive')

for _, mode in ipairs({ 'crash', 'download-fail', 'missing', 'hang' }) do
  version, behavior = '9.9.2', '9.9.2=' .. mode
  local saved_timeout = install.INSTALL_TIMEOUT_MS
  install.INSTALL_TIMEOUT_MS = 300
  local accepted, message = run(install.install)
  install.INSTALL_TIMEOUT_MS = saved_timeout
  check(not accepted and message:find('previous version retained', 1, true), mode .. ': upgrade rejected')
  unchanged(first_pointer, first_js, mode .. ': previous server still initializes')
  local state = install.state()
  check(
    state.verified and state.version == '9.9.1' and state.rejected,
    mode .. ': health retains active version and rejection'
  )
end

version = nil
ok = run(install.install)
check(not ok, 'offline upgrade does not silently install historical pin')
unchanged(first_pointer, first_js, 'offline: active server untouched')

-- Hold resolution open: a second command cannot write or launch npm.
local resolve = install.resolve_latest
local pending
install.resolve_latest = function(done)
  pending = done
end
local completed = false
install.install(function()
  completed = true
end)
local busy, busy_message = run(install.install)
check(not busy and busy_message:find('install/rollback unavailable', 1, true), 'overlapping install rejected')
local rollback_busy = run(install.rollback)
check(not rollback_busy, 'rollback shares install lock')
check(not completed, 'first operation still owns lock')
pending(nil)
check(completed, 'first operation releases its own lock')
install.resolve_latest = resolve

-- A different Neovim process sees the same filesystem lock.
local fd = assert(vim.uv.fs_open(vim.fs.joinpath(tmp, 'install.lock'), 'wx', 384))
vim.uv.fs_close(fd)
local child = vim
  .system({
    vim.v.progpath,
    '--headless',
    '-u',
    'NONE',
    '-n',
    '-l',
    vim.fs.joinpath(root, 'tests', 'test_upgrade_lock.lua'),
    root,
    tmp,
  }, { text = true })
  :wait(10000)
check(child.code == 0, 'cross-process install lock rejects second Neovim')
vim.uv.fs_unlink(vim.fs.joinpath(tmp, 'install.lock'))

-- A filesystem activation failure cannot retire the existing command.
version, behavior = '9.9.2', '9.9.2=ok'
local write_json = install.write_json
install.write_json = function(path, value)
  if path == vim.fs.joinpath(tmp, 'active.json') then
    return nil, 'simulated disk failure'
  end
  return write_json(path, value)
end
ok = run(install.install)
install.write_json = write_json
check(not ok, 'failed pointer write rejects upgrade')
unchanged(first_pointer, first_js, 'failed activation: old pointer and server preserved')

install.write_json = function(path, value)
  if path:match('agentscript%-nvim%-state%.json$') then
    return nil, 'simulated state write failure'
  end
  return write_json(path, value)
end
ok = run(install.install)
install.write_json = write_json
check(not ok, 'failed generation state write rejects upgrade')
unchanged(first_pointer, first_js, 'failed state write: old pointer and server preserved')

local health_messages = {}
local health, sf = vim.health, package.loaded['agentscript-nvim.sf']
vim.health = setmetatable({}, {
  __index = function()
    return function(message)
      table.insert(health_messages, message)
    end
  end,
})
package.loaded['agentscript-nvim.sf'] = {
  exe = function()
    return nil
  end,
  INSTALL_DOC = 'test',
}
require('agentscript-nvim.health').check()
vim.health, package.loaded['agentscript-nvim.sf'] = health, sf
check(
  table.concat(health_messages, '\n'):find('server upgrade rejected; previous version retained', 1, true),
  'checkhealth reports rejected upgrade separately from active verification'
)

local plugin = require('agentscript-nvim')
plugin.opts.cmd = { 'node', 'user-command.js' }
ok = run(install.install)
check(ok and install.state().version == '9.9.2', 'successful upgrade activates new version')
check(vim.lsp.config.agentscript.cmd[2] == 'user-command.js', 'explicit cmd override survives install')
plugin.opts.cmd = nil
local second_pointer, second_js = snapshot()
check(first_js ~= second_js and verify(first_js), 'successful upgrade keeps old generation usable by existing clients')
check(not install.state().rejected, 'successful install clears rejected-upgrade health status')

local active_state_path = vim.fs.joinpath(tmp, install.active().current, 'agentscript-nvim-state.json')
local active_state = install.read_file(active_state_path)
vim.uv.fs_unlink(active_state_path)
check(not install.state(), 'successful last attempt cannot substitute for missing active verification state')
assert(install.write_file(active_state_path, active_state))

ok = run(install.rollback)
check(ok and install.server_js() == first_js, 'rollback verifies and restores previous generation')
ok = run(install.rollback)
check(ok and install.server_js() == second_js, 'rollback retains the replaced version for switching back')

install.write_json = function(path, value)
  if path == vim.fs.joinpath(tmp, 'active.json') then
    return nil, 'simulated rollback disk failure'
  end
  return write_json(path, value)
end
ok = run(install.rollback)
install.write_json = write_json
check(not ok, 'rollback pointer failure is reported')
unchanged(second_pointer, second_js, 'failed rollback activation: current version untouched')

-- Corrupting only the rollback candidate must not switch the active pointer.
assert(install.write_file(first_js, install.read_file(vim.fs.joinpath(root, 'tests', 'stub_server_crash.js'))))
ok = run(install.rollback)
check(not ok, 'broken rollback candidate rejected')
unchanged(second_pointer, second_js, 'failed rollback: current server still initializes')

-- Existing pre-generation installs work unchanged and remain rollback targets.
local legacy = tmp .. '-legacy'
install.dir = function()
  return legacy
end
local legacy_js = vim.fs.joinpath(legacy, 'node_modules', '@sf-agentscript', 'lsp-server', 'dist', 'index.js')
vim.fn.mkdir(vim.fs.dirname(legacy_js), 'p')
assert(install.write_file(legacy_js, install.read_file(vim.fs.joinpath(root, 'tests', 'stub_server_ok.js'))))
assert(
  install.write_json(
    vim.fs.joinpath(legacy, 'agentscript-nvim-state.json'),
    { version = '8.0.0', verified = true, path = 'current' }
  )
)
check(install.server_js() == legacy_js, 'legacy managed server still resolves')
ok = run(install.install)
check(ok and install.active().previous == '.', 'legacy upgrade records previous install without moving its files')
ok = run(install.rollback)
check(ok and install.server_js() == legacy_js and install.state().version == '8.0.0', 'legacy rollback succeeds')

-- LSP root_markers order: sfdx-project.json anchors Salesforce DX projects first.
local lsp_cfg = dofile(vim.fs.joinpath(root, 'lsp', 'agentscript.lua'))
check(
  vim.deep_equal(lsp_cfg.root_markers, { 'sfdx-project.json', 'package.json', '.git' }),
  'lsp/agentscript.lua root_markers prioritizes sfdx-project.json'
)

-- Fallback syntax: subagent & topic as agentscriptBlock, @subagent.* as agentscriptRef.
vim.cmd('syntax enable')
local syn_buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_set_current_buf(syn_buf)
vim.api.nvim_buf_set_lines(syn_buf, 0, -1, false, {
  'subagent order_status:',
  'topic legacy_topic:',
  '    go: @utils.transition to @subagent.order_status',
  '    | see @subagent.order_status',
})
vim.bo[syn_buf].filetype = 'agentscript'
vim.cmd('runtime! syntax/agentscript.vim')
check(
  vim.fn.synIDattr(vim.fn.synID(1, 1, true), 'name') == 'agentscriptBlock',
  'syntax: subagent highlights as agentscriptBlock'
)
check(
  vim.fn.synIDattr(vim.fn.synID(2, 1, true), 'name') == 'agentscriptBlock',
  'syntax: topic remains agentscriptBlock for backward compatibility'
)
check(
  vim.fn.synIDattr(vim.fn.synID(3, 30, true), 'name') == 'agentscriptRef'
    and vim.fn.synIDattr(vim.fn.synID(3, 32, true), 'name') == 'agentscriptRef'
    and vim.fn.synIDattr(vim.fn.synID(4, 13, true), 'name') == 'agentscriptRef',
  'syntax: @subagent.* matches cleanly as agentscriptRef'
)
vim.api.nvim_buf_delete(syn_buf, { force = true })

-- Semantic token capability recording and checkhealth optional tree-sitter messaging.
local sem_tmp = tmp .. '-semantic'
install.dir = function()
  return sem_tmp
end
version, behavior = '9.9.3', '9.9.3=semantic'
ok = run(install.install)
local sem_state = install.state()
check(ok and sem_state and sem_state.semanticTokens == true, 'install records semanticTokens=true from capabilities')

local function run_health_capture(mock_clients)
  local msgs = {}
  local saved_health = vim.health
  local saved_sf = package.loaded['agentscript-nvim.sf']
  local saved_ts = package.loaded['agentscript-nvim.treesitter']
  local saved_get_clients = vim.lsp.get_clients
  vim.health = setmetatable({}, {
    __index = function(_, kind)
      return function(message, advice)
        table.insert(msgs, { kind = kind, msg = message, advice = advice })
      end
    end,
  })
  package.loaded['agentscript-nvim.sf'] = {
    exe = function()
      return nil
    end,
    INSTALL_DOC = 'test',
  }
  package.loaded['agentscript-nvim.treesitter'] = {
    available = function()
      return false
    end,
  }
  vim.lsp.get_clients = function()
    return mock_clients or {}
  end
  require('agentscript-nvim.health').check()
  vim.health = saved_health
  package.loaded['agentscript-nvim.sf'] = saved_sf
  package.loaded['agentscript-nvim.treesitter'] = saved_ts
  vim.lsp.get_clients = saved_get_clients
  return msgs
end

local function health_text(msgs)
  local parts = {}
  for _, m in ipairs(msgs) do
    table.insert(parts, tostring(m.kind) .. ':' .. tostring(m.msg))
    if type(m.advice) == 'table' then
      for _, a in ipairs(m.advice) do
        table.insert(parts, 'advice:' .. tostring(a))
      end
    end
  end
  return table.concat(parts, '\n')
end

local txt_managed = health_text(run_health_capture({}))
check(
  txt_managed:find('optional: LSP semantic tokens supported by managed server', 1, true) ~= nil
    and txt_managed:find('C compiler', 1, true) == nil,
  'checkhealth: managed server semanticTokens marks tree-sitter optional without C compiler nudge'
)

-- Without semanticTokens in state, an active LSP client with semanticTokensProvider also suffices.
local no_sem_tmp = tmp .. '-nosem'
install.dir = function()
  return no_sem_tmp
end
version, behavior = '9.9.4', '9.9.4=ok'
ok = run(install.install)
check(
  ok and install.state() and install.state().semanticTokens == false,
  'install records semanticTokens=false when absent'
)

local txt_client = health_text(run_health_capture({
  {
    name = 'agentscript',
    server_capabilities = { semanticTokensProvider = { full = true } },
    supports_method = function()
      return true
    end,
  },
}))
check(
  txt_client:find('optional: LSP semantic tokens supported by active LSP client', 1, true) ~= nil
    and txt_client:find('C compiler', 1, true) == nil,
  'checkhealth: active LSP client semanticTokensProvider marks tree-sitter optional'
)

local txt_plain = health_text(run_health_capture({}))
check(
  txt_plain:find('using fallback regex syntax', 1, true) ~= nil and txt_plain:find('C compiler', 1, true) ~= nil,
  'checkhealth: without semanticTokens, keeps tree-sitter build hint'
)

vim.fn.delete(tmp, 'rf')
vim.fn.delete(legacy, 'rf')
vim.fn.delete(sem_tmp, 'rf')
vim.fn.delete(no_sem_tmp, 'rf')
print(failures == 0 and 'UPGRADE TESTS PASSED' or (failures .. ' TEST(S) FAILED'))
os.exit(failures == 0 and 0 or 1)
