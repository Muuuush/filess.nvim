local state = require('filess.state')
local util = require('filess.util')

local M = {}

local function at_mouse()
  local pos = vim.fn.getmousepos()
  if pos == nil or pos.winid == 0 or not vim.api.nvim_win_is_valid(pos.winid) then return nil end
  local explorer, depth = state.explorer_by_win(pos.winid)
  if explorer == nil then return nil end
  local data = state.view(vim.api.nvim_win_get_buf(pos.winid))
  if data == nil or data.explorer ~= explorer then return nil end
  local view = data.view
  local lnum = pos.line
  local valid_line = lnum > 0 and lnum <= vim.api.nvim_buf_line_count(view.buf)

  vim.api.nvim_set_current_win(pos.winid)
  if valid_line then
    pcall(vim.api.nvim_win_set_cursor, pos.winid, { lnum, math.max(pos.column - 1, 0) })
    view.cursor = require('filess.view').tweak_cursor(pos.winid) or vim.api.nvim_win_get_cursor(pos.winid)
  end
  -- Cursor must be in place before set_depth/ensure_windows so a click on a
  -- different entry can trim the stale column to its right.
  require('filess.explorer').set_depth(explorer, depth, { focus = true })

  if not valid_line then return pos, explorer, view, nil, depth end
  return pos, explorer, view, view.meta[lnum], depth
end

local function refresh_preview(explorer)
  local ok, explorer_mod = pcall(require, 'filess.explorer')
  if ok then
    explorer_mod.update_preview(explorer)
    explorer_mod.update_window_titles(explorer)
  end
end

M.on_click = function(clicks, ctrl, shift)
  local pos, explorer, view, meta = at_mouse()
  if pos == nil then return end
  local ok_sel, selection = pcall(require, 'filess.selection')

  if clicks >= 2 then
    require('filess.explorer').go_in()
    return
  end

  if ok_sel then
    if shift then
      local anchor = explorer.selection_anchor
      if anchor ~= nil and anchor.view == view then
        selection.range(explorer, view, anchor.lnum, pos.line)
      else
        explorer.selection_anchor = { view = view, lnum = pos.line }
        selection.set_only(explorer, meta)
      end
    elseif ctrl then
      selection.toggle(explorer, meta)
      explorer.selection_anchor = { view = view, lnum = pos.line }
    else
      explorer.selection_anchor = { view = view, lnum = pos.line }
      -- Keep an existing multi-selection when clicking one of its rows. This
      -- makes it possible to double-click a selected directory and continue
      -- working with the selection in the new column.
      if meta == nil or meta.path_id == nil or not selection.is_selected(explorer, meta.path_id) then
        selection.set_only(explorer, meta)
      end
    end
  end
  refresh_preview(explorer)
end

local function focus_explorer_window(explorer, depth)
  local win = explorer.win_by_depth[depth or explorer.depth_focus]
  if win ~= nil and vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_set_current_win, win)
  end
end

local function insert_new_line(explorer, folder)
  local view = require('filess.explorer').current_view(explorer)
  local win = explorer.win_by_depth[explorer.depth_focus]
  if view == nil or win == nil or not vim.api.nvim_win_is_valid(win) then return end
  focus_explorer_window(explorer)
  local cursor = vim.api.nvim_win_get_cursor(win)
  vim.api.nvim_buf_set_lines(view.buf, cursor[1], cursor[1], false, { '' })
  vim.api.nvim_win_set_cursor(win, { cursor[1] + 1, 0 })
  view.edited = true
  require('filess.view').refresh_meta(explorer, view)
  require('filess.view').decorate(explorer, view)
  require('filess.explorer').update_window_heights(explorer, view.path)
  if folder then util.notify('End the name with / to create a directory', vim.log.levels.INFO) end
  vim.cmd('startinsert!')
end

local function rename_at_cursor(explorer)
  local meta, view, lnum = require('filess.view').entry_at_cursor(explorer)
  local win = explorer.win_by_depth[explorer.depth_focus]
  if meta == nil or win == nil or not vim.api.nvim_win_is_valid(win) then return end
  focus_explorer_window(explorer)
  local line = vim.api.nvim_buf_get_lines(view.buf, lnum - 1, lnum, false)[1]
  vim.api.nvim_win_set_cursor(win, { lnum, math.max(0, #line - 1) })
  vim.cmd('startinsert!')
end

local native_menu_active = false
local saved_mousemodel = nil

local menu_items = {
  { label = 'Filess:\\ Open', action = 'open' },
  { label = 'Filess:\\ Cut', action = 'cut' },
  { label = 'Filess:\\ Copy', action = 'copy' },
  { label = 'Filess:\\ Paste', action = 'paste' },
  { label = 'Filess:\\ Rename', action = 'rename' },
  { label = 'Filess:\\ Delete', action = 'delete' },
  { label = 'Filess:\\ New\\ File', action = 'new_file' },
  { label = 'Filess:\\ New\\ Folder', action = 'new_folder' },
}

local function add_menu_item(label, action)
  vim.cmd(string.format(
    'silent! nnoremenu <silent> PopUp.%s <Cmd>lua require("filess.mouse").native_action("%s")<CR>',
    label, action))
end

M.add_native_menu = function()
  if not native_menu_active then
    native_menu_active = true
    if vim.o.mousemodel ~= 'popup_setpos' then
      saved_mousemodel = vim.o.mousemodel
      vim.o.mousemodel = 'popup_setpos'
    end
  end

  -- Console/TUI PopUp menus do not support submenus (vim/vim#7539), so these
  -- are flat top-level items instead of a `Filess` submenu. Clear the old
  -- submenu layout when reloading the plugin in the same session.
  vim.cmd('silent! aunmenu PopUp.Filess')
  for _, item in ipairs(menu_items) do add_menu_item(item.label, item.action) end
end

M.remove_native_menu = function()
  -- Also clear a legacy `Filess` submenu after an in-session plugin reload.
  vim.cmd('silent! aunmenu PopUp.Filess')
  if not native_menu_active then return end
  native_menu_active = false
  for _, item in ipairs(menu_items) do
    vim.cmd('silent! aunmenu PopUp.' .. item.label)
  end
  if saved_mousemodel ~= nil then
    pcall(function() vim.o.mousemodel = saved_mousemodel end)
    saved_mousemodel = nil
  end
end

local function menu_present()
  local info = vim.fn.menu_info('PopUp.Filess:\\ Paste')
  return type(info) == 'table' and info.name ~= nil and info.name ~= ''
end

M.update_native_menu = function()
  local data = state.view(vim.api.nvim_get_current_buf())
  if data ~= nil and data.explorer.opts.options.mouse ~= false then
    if not menu_present() then M.add_native_menu() end
  else
    M.remove_native_menu()
  end
end

local function ensure_selection(explorer, meta)
  local ok, selection = pcall(require, 'filess.selection')
  if not ok then return end
  if meta ~= nil and meta.path_id ~= nil then
    if not selection.is_selected(explorer, meta.path_id) then selection.set_only(explorer, meta) end
  else
    selection.clear(explorer)
  end
end

M.native_action = function(action)
  local data = state.view(vim.api.nvim_get_current_buf())
  if data == nil then return end
  local explorer, view = data.explorer, data.view
  local win = vim.api.nvim_get_current_win()
  if not vim.api.nvim_win_is_valid(win) then return end

  if view.edited then require('filess.view').refresh_meta(explorer, view) end
  local lnum = vim.api.nvim_win_get_cursor(win)[1]
  local meta = view.meta and view.meta[lnum]

  if action == 'new_file' then return insert_new_line(explorer, false) end
  if action == 'new_folder' then return insert_new_line(explorer, true) end
  if action == 'paste' then return require('filess.clipboard').paste(explorer) end
  if action == 'open' then
    if meta ~= nil then require('filess.explorer').go_in() end
    return
  end
  if action == 'rename' then return rename_at_cursor(explorer) end
  if meta == nil or meta.path_id == nil then return end

  ensure_selection(explorer, meta)
  if action == 'cut' or action == 'delete' then
    require('filess.clipboard').cut(explorer)
  elseif action == 'copy' then
    require('filess.clipboard').copy(explorer)
  end
end

M.setup_buffer = function(buf, explorer)
  if not explorer.opts.options.mouse then return end
  local function map(lhs, fn)
    vim.keymap.set('n', lhs, fn, { buffer = buf, silent = true, nowait = true })
  end
  map('<LeftMouse>', function() M.on_click(1, false, false) end)
  map('<2-LeftMouse>', function() M.on_click(2, false, false) end)
  map('<C-LeftMouse>', function() M.on_click(1, true, false) end)
  map('<S-LeftMouse>', function() M.on_click(1, false, true) end)
end

return M
