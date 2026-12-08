local state = require('filess.state')

local M = {}

local actions = {
  { 'n', 'close', 'close', function() require('filess.explorer').close() end },
  { 'n', 'go_in', 'go in', function() require('filess.explorer').go_in() end },
  { 'n', 'go_in_plus', 'go in and close', function() require('filess.explorer').go_in({ close_on_file = true }) end },
  { 'n', 'go_out', 'go out', function() require('filess.explorer').go_out() end },
  { 'n', 'go_out_plus', 'go out and trim', function() require('filess.explorer').go_out_plus() end },
  { 'n', 'trim_left', 'trim left', function(ex) require('filess.explorer').trim_left(ex) end },
  { 'n', 'trim_right', 'trim right', function(ex) require('filess.explorer').trim_right(ex) end },
  { 'n', 'reset', 'reset', function(ex) require('filess.explorer').reset(ex) end },
  { 'n', 'sync', 'synchronize', function() require('filess.sync').synchronize() end },
  { 'n', 'refresh', 'refresh', function() require('filess.explorer').refresh() end },
  { 'n', 'toggle_incremental', 'toggle incremental clipboard', function(ex) require('filess.clipboard').toggle_incremental(ex) end },
  { 'n', 'clear_clipboard', 'clear clipboard', function(ex) require('filess.clipboard').clear_all(ex) end },
  { 'n', 'clear_pending', 'clear pending changes', function(ex) require('filess.status').clear_pending(ex) end },
  { 'n', 'status', 'show status hover', function(ex) require('filess.status').hover(ex) end },
  { 'n', 'info', 'show entry info', function(ex) require('filess.info').hover(ex) end },
  { 'n', 'cut', 'cut', function() require('filess.clipboard').cut() end },
  { 'n', 'copy', 'copy', function() require('filess.clipboard').copy() end },
  { 'n', 'paste', 'paste', function() require('filess.clipboard').paste() end },
  { 'n', 'clear_selection', 'clear selection', function(ex) require('filess.selection').clear(ex) end },
}

local function native_visual(op)
  local register = vim.v.register
  if register == nil or register == '' then register = '"' end
  pcall(vim.cmd, 'normal! "' .. register .. op)
end

local visual_actions = {
  { 'd', 'linewise cut / visual delete', function(ex)
      if vim.fn.mode() == 'V' then
        require('filess.clipboard').cut_visual(ex)
      else
        native_visual('d')
      end
    end },
  { 'y', 'linewise copy / visual yank', function(ex)
      if vim.fn.mode() == 'V' then
        require('filess.clipboard').copy_visual(ex)
      else
        native_visual('y')
      end
    end },
}

local function map(buf, mode, lhs, action, desc)
  if lhs == nil or lhs == '' then return end
  vim.keymap.set(mode, lhs, function()
    local data = state.view(buf)
    if data ~= nil then action(data.explorer) end
  end, { buffer = buf, silent = true, nowait = true, desc = 'filess: ' .. desc })
end

M.setup_buffer = function(buf, explorer)
  for _, binding in ipairs(actions) do
    map(buf, binding[1], explorer.opts.mappings[binding[2]], binding[4], binding[3])
  end

  -- Visual selection uses the current range rather than the configured normal mapping.
  for _, binding in ipairs(visual_actions) do
    map(buf, 'x', binding[1], binding[3], binding[2])
  end
end

return M
