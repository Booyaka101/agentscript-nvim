-- Run a :checkhealth command and wait for completion across Neovim <= 0.12
-- (synchronous) and Neovim 0.13+ (vim.async, sets modifiable=false when done).
return function(cmd, opts)
  opts = opts or {}
  local ok, err = pcall(vim.cmd, cmd)
  if not ok then
    return false, tostring(err)
  end
  local bufnr = vim.api.nvim_get_current_buf()
  vim.wait(opts.timeout or 10000, function()
    return not vim.api.nvim_buf_is_valid(bufnr) or not vim.bo[bufnr].modifiable
  end, 20)
  local text = vim.api.nvim_buf_is_valid(bufnr)
    and table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), '\n')
    or ''
  if opts.wipe and vim.api.nvim_buf_is_valid(bufnr) then
    vim.cmd('bwipeout ' .. bufnr)
  end
  return true, text
end
