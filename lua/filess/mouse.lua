local state = require('filess.state')
local util = require('filess.util')

local M = {}

local function explorer_for(buf)
  local data = state.view(buf)
  return data and data.explorer or nil
end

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
    view.cursor = { lnum, math.max(pos.column - 1, 0) }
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
  require('filess.explorer').update_window_heights(explorer)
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

local function menu_items(explorer, meta)
  local clipboard = explorer.clipboard
  local has_clipboard = clipboard ~= nil and clipboard.entries ~= nil and #clipboard.entries > 0
  local items = {
    { label = 'Open', run = function() require('filess.explorer').go_in() end },
    { label = 'Cut', run = function() require('filess.clipboard').cut(explorer) end },
    { label = 'Copy', run = function() require('filess.clipboard').copy(explorer) end },
    { label = 'Paste', enabled = has_clipboard, run = function() require('filess.clipboard').paste(explorer) end },
    { label = 'Rename', enabled = meta ~= nil, run = function() rename_at_cursor(explorer) end },
    { label = 'Delete', enabled = meta ~= nil, run = function() require('filess.clipboard').cut(explorer) end },
    { label = 'New File', run = function() insert_new_line(explorer, false) end },
    { label = 'New Folder', run = function() insert_new_line(explorer, true) end },
  }
  return items
end

M.open_menu = function(explorer, pos, meta)
  explorer = explorer or state.active()
  if explorer == nil then return end
  pos = pos or vim.fn.getmousepos()

  local explorer_mod = require('filess.explorer')
  local view = explorer_mod.current_view(explorer)
  local win = explorer.win_by_depth[explorer.depth_focus]
  if meta == nil and view ~= nil and win ~= nil and vim.api.nvim_win_is_valid(win) then
    local lnum = vim.api.nvim_win_get_cursor(win)[1]
    meta = view.meta[lnum]
  end

  -- Make the right-clicked entry the cursor entry as well: menu actions
  -- resolve their target through the current line.
  if meta ~= nil and view ~= nil and win ~= nil and vim.api.nvim_win_is_valid(win) then
    require('filess.view').refresh_meta(explorer, view)
    local lnum = require('filess.view').find_line_by_path_id(view, meta.path_id)
    if lnum ~= nil then pcall(vim.api.nvim_win_set_cursor, win, { lnum, 0 }) end
  end

  local ok_sel, selection = pcall(require, 'filess.selection')
  if ok_sel then
    if meta ~= nil and meta.path_id ~= nil then
      if not selection.is_selected(explorer, meta.path_id) then selection.set_only(explorer, meta) end
    else
      selection.clear(explorer)
    end
  end

  local items = menu_items(explorer, meta)
  local lines, labels = {}, {}
  for index, item in ipairs(items) do
    local prefix = item.enabled == false and '  ' or '  '
    table.insert(lines, prefix .. item.label)
    labels[index] = item
  end

  local max_width = 10
  for _, line in ipairs(lines) do max_width = math.max(max_width, vim.fn.strdisplaywidth(line)) end
  local width = math.min(40, max_width + 2)
  local height = #lines

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(buf, string.format('filess-menu://%d', buf))
  vim.bo[buf].buftype = 'nofile'
  vim.bo[buf].bufhidden = 'wipe'
  vim.bo[buf].swapfile = false
  vim.bo[buf].buflisted = false
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].filetype = 'filess-menu'

  local row = math.max(0, math.min(vim.o.lines - height - 3, (pos.screenrow or 2) - 2))
  local col = math.max(0, math.min(vim.o.columns - width - 2, (pos.screencol or 2) - 1))
  local win = vim.api.nvim_open_win(buf, true, {
    relative = 'editor',
    row = row,
    col = col,
    width = width,
    height = height,
    style = 'minimal',
    border = 'rounded',
    title = { { ' filess ', 'FilessTitle' } },
    title_pos = 'center',
    zindex = 150,
  })
  vim.wo[win].wrap = false
  vim.wo[win].signcolumn = 'no'
  vim.wo[win].statuscolumn = ''
  vim.wo[win].cursorline = true
  vim.wo[win].winhighlight = 'Normal:FilessNormal,FloatBorder:FilessBorder,FloatTitle:FilessTitle'

  local function close_menu()
    if vim.api.nvim_win_is_valid(win) then pcall(vim.api.nvim_win_close, win, true) end
    if vim.api.nvim_buf_is_valid(buf) then pcall(vim.api.nvim_buf_delete, buf, { force = true }) end
  end

  local function invoke()
    local lnum = vim.api.nvim_win_get_cursor(win)[1]
    local item = labels[lnum]
    if item == nil or item.enabled == false then return end
    close_menu()
    item.run()
  end

  vim.keymap.set('n', 'q', close_menu, { buffer = buf, silent = true, nowait = true })
  vim.keymap.set('n', '<Esc>', close_menu, { buffer = buf, silent = true, nowait = true })
  vim.keymap.set('n', '<CR>', invoke, { buffer = buf, silent = true, nowait = true })
  vim.keymap.set('n', '<LeftMouse>', function()
    local mouse = vim.fn.getmousepos()
    if mouse.winid ~= win then return end
    if mouse.line > 0 and mouse.line <= #labels then
      pcall(vim.api.nvim_win_set_cursor, win, { mouse.line, 0 })
    end
  end, { buffer = buf, silent = true })
  vim.keymap.set('n', '<2-LeftMouse>', invoke, { buffer = buf, silent = true })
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
  map('<RightMouse>', function()
    local pos, ex = vim.fn.getmousepos(), explorer_for(buf)
    if ex ~= nil then M.open_menu(ex, pos) end
  end)
end

return M
