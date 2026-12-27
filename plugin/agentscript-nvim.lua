if vim.g.loaded_agentscript_nvim then
  return
end
vim.g.loaded_agentscript_nvim = true

vim.api.nvim_create_user_command('AgentScriptInstall', function()
  require('agentscript-nvim.install').install()
end, { desc = 'Install a version-verified @sf-agentscript/lsp-server into stdpath("data")' })

vim.api.nvim_create_user_command('AgentScriptRollback', function()
  require('agentscript-nvim.install').rollback()
end, { desc = 'Verify and restore the previous managed language server' })

vim.api.nvim_create_user_command('AgentScriptTSBuild', function(args)
  require('agentscript-nvim.treesitter').install(
    nil,
    { version = args.args ~= '' and args.args or nil, force = args.bang }
  )
end, {
  nargs = '?',
  bang = true,
  desc = 'Build + verify the published AgentScript tree-sitter grammar (or [version]) into stdpath("data")',
})

vim.api.nvim_create_user_command('AgentScriptValidate', function(args)
  require('agentscript-nvim.sf').validate(args.args ~= '' and args.args or nil)
end, {
  nargs = '?',
  complete = function(arglead)
    return require('agentscript-nvim.sf').complete(arglead)
  end,
  desc = 'Compile the current authoring bundle (or [name]) on the org and show its errors',
})

vim.api.nvim_create_user_command('AgentScriptPreview', function(args)
  require('agentscript-nvim.sf').preview(args.args ~= '' and args.args or nil, args.bang)
end, {
  nargs = '?',
  bang = true,
  complete = function(arglead)
    return require('agentscript-nvim.sf').complete(arglead)
  end,
  desc = 'Chat with the current authoring bundle (or [name]) in a preview session; ! uses live actions',
})

vim.api.nvim_create_user_command('AgentScriptPreviewEnd', function(args)
  require('agentscript-nvim.sf').preview_end(args.args ~= '' and args.args or nil)
end, {
  nargs = '?',
  complete = function(arglead)
    return require('agentscript-nvim.sf').complete_preview_end(arglead)
  end,
  desc = 'End the active preview session for the current bundle (or [name]) and close its split',
})

vim.api.nvim_create_user_command('AgentScriptPublish', function(args)
  local sf = require('agentscript-nvim.sf')
  local opts, err = sf.parse_publish_args(args.fargs, args.bang)
  if not opts then
    vim.notify('agentscript-nvim: ' .. err, vim.log.levels.ERROR)
    return
  end
  sf.publish(opts)
end, {
  nargs = '*',
  bang = true,
  complete = function(arglead)
    return require('agentscript-nvim.sf').complete_publish(arglead)
  end,
  desc = 'Publish the current authoring bundle (or [name]) to the org; ! passes --skip-retrieve',
})

vim.api.nvim_create_user_command('AgentScriptMcpActions', function(args)
  require('agentscript-nvim.sf').mcp_actions_command(args.fargs)
end, {
  nargs = '*',
  complete = function(arglead)
    return require('agentscript-nvim.sf').complete_mcp_actions(arglead)
  end,
  desc = 'Generate MCP server tool action blocks into the current authoring bundle',
})

vim.api.nvim_create_user_command('AgentScriptMcpList', function(args)
  require('agentscript-nvim.sf').mcp_list_command(args.fargs)
end, {
  nargs = '*',
  complete = function(arglead)
    return require('agentscript-nvim.sf').complete_mcp_list(arglead)
  end,
  desc = 'Browse org MCP servers and allowlisted tools with vim.ui.select and inject them into the bundle',
})

vim.api.nvim_create_user_command('AgentScriptTestRun', function(args)
  require('agentscript-nvim.sf').test_run_command(args.fargs)
end, {
  nargs = '*',
  complete = function(arglead)
    return require('agentscript-nvim.sf').complete_test_run(arglead)
  end,
  desc = 'Run sf agent test run [name] and populate diagnostics and quickfix on failures',
})

-- Auto-setup with defaults; call require('agentscript-nvim').setup({...}) from
-- your config to override (setup is idempotent and re-applies options).
if vim.g.agentscript_nvim_no_auto_setup ~= 1 then
  require('agentscript-nvim').setup()
end
