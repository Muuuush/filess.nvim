-- LSP diagnostics shown after file names: only the most severe level is
-- displayed, with error overriding warning, warning overriding information.
local util = require('filess.util')

local M = {}

local severity_icons = {
  [vim.diagnostic.severity.ERROR] = { icon = '󰅚', hl = 'FilessDiagnosticError' },
  [vim.diagnostic.severity.WARN] = { icon = '󰀪', hl = 'FilessDiagnosticWarn' },
  [vim.diagnostic.severity.INFO] = { icon = '󰋽', hl = 'FilessDiagnosticInfo' },
  [vim.diagnostic.severity.HINT] = { icon = '󰌶', hl = 'FilessDiagnosticHint' },
}

local function buffer_for(path)
  local buf = vim.fn.bufnr(path)
  if buf < 0 then return nil end
  -- bufnr() matches patterns; make sure the full name really is the entry.
  if util.norm(vim.api.nvim_buf_get_name(buf)) ~= util.norm(path) then return nil end
  return buf
end

-- Build one normalized name -> buffer map per decoration pass. Calling
-- bufnr() for every entry is O(lines * buffers) on large directories.
M.buffers = function()
  local buffers = {}
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    local name = vim.api.nvim_buf_get_name(buf)
    if name ~= '' then buffers[util.norm(name)] = buf end
  end
  return buffers
end

M.get = function(path, buffers)
  if path == nil then return nil end
  local buf
  if buffers ~= nil then
    -- Entry paths are already normalized; skip normalize() for every line.
    buf = buffers[path]
  else
    buf = buffer_for(path)
  end
  if buf == nil then return nil end

  local diagnostics = vim.diagnostic.get(buf)
  if #diagnostics == 0 then return nil end

  local counts = {}
  for _, diagnostic in ipairs(diagnostics) do
    local severity = diagnostic.severity or vim.diagnostic.severity.ERROR
    counts[severity] = (counts[severity] or 0) + 1
  end

  for severity = vim.diagnostic.severity.ERROR, vim.diagnostic.severity.HINT do
    local count = counts[severity]
    if count ~= nil and count > 0 then
      local icon = severity_icons[severity]
      if icon == nil then return nil end
      return { severity = severity, count = count, icon = icon.icon, hl = icon.hl }
    end
  end
  return nil
end

local refresh_scheduled = false

M.refresh = function()
  if refresh_scheduled then return end
  refresh_scheduled = true
  vim.schedule(function()
    refresh_scheduled = false
    local ok_explorer, explorer_mod = pcall(require, 'filess.explorer')
    if not ok_explorer then return end
    local state = require('filess.state')
    for _, explorer in pairs(state.explorers) do
      if not explorer.closing then explorer_mod.refresh_decorations(explorer) end
    end
  end)
end

M.setup = function()
  local group = vim.api.nvim_create_augroup('FilessDiagnostics', { clear = true })
  vim.api.nvim_create_autocmd('DiagnosticChanged', {
    group = group,
    callback = function() M.refresh() end,
  })
end

return M
