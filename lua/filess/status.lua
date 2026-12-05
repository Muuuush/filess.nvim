local state = require('filess.state')
local util = require('filess.util')
local icons = require('filess.icons')
local clipboard = require('filess.clipboard')
local path_index = require('filess.path_index')
local view_mod = require('filess.view')
local line_index = require('filess.line_index')

local M = {}

local ns_status = vim.api.nvim_create_namespace('filess_status')

local function ensure(explorer)
  explorer.status = explorer.status or {}
  return explorer.status
end

local function is_valid_win(win)
  return win ~= nil and vim.api.nvim_win_is_valid(win)
end

local function is_open(explorer)
  return is_valid_win(ensure(explorer).win)
end

local function show_icons_for(explorer, entries)
  return explorer.opts.content.icons ~= false and #entries > 0
end

local function status_border(explorer)
  return explorer.opts.windows.border == 'none' and 0 or 2
end

local function status_width(explorer)
  local width = explorer.opts.windows.width_status or 40
  return math.max(1, math.min(width, vim.o.columns - status_border(explorer)))
end

local function status_geometry(explorer, n_lines)
  local tabline = 0
  if vim.o.showtabline == 2 then
    tabline = 1
  elseif vim.o.showtabline == 1 and #vim.api.nvim_list_tabpages() > 1 then
    tabline = 1
  end
  local has_statusline = vim.o.laststatus > 0
  local max_height = vim.o.lines - vim.o.cmdheight - (tabline == 1 and 1 or 0) - (has_statusline and 1 or 0) - 2
  max_height = math.max(1, max_height)

  local border = status_border(explorer)
  local width = status_width(explorer)
  local height = math.max(1, math.min(n_lines, max_height))
  local row = tabline
  local col = math.max(0, vim.o.columns - width - border)
  return { width = width, height = height, row = row, col = col }
end

local function entry_label(entry)
  if entry.op == 'cut' then
    return entry.pasted and '[cut→]' or '[cut ]'
  end
  return '[copy]'
end

local function action_highlight(action)
  if action.action == 'create' then return 'FilessStatusCreate' end
  if action.action == 'delete' then return 'FilessStatusDelete' end
  if action.action == 'copy' then return 'FilessStatusCopy' end
  return 'FilessStatusChange'
end

local function action_lines(action, root, text_width)
  local keyword = action.action:upper()
  local hl = action_highlight(action)
  local result = {}

  local function add_path(prefix, path)
    local shown = path and util.relative_path(path, root) or '?'
    if text_width ~= nil then
      local available = text_width - vim.fn.strdisplaywidth(prefix)
      shown = util.truncate_left(shown, math.max(0, available))
    end
    table.insert(result, prefix .. shown)
  end

  if action.action == 'create' then
    add_path(keyword .. ' ', action.to)
  elseif action.to == nil then
    add_path(keyword .. ' ', action.from)
  else
    add_path(keyword .. ' ', action.from)
    add_path('  -> ', action.to)
  end

  return result, hl
end

local function pending_actions(explorer)
  local ok_require, sync = pcall(require, 'filess.sync')
  if not ok_require then return {} end
  local ok, actions = pcall(sync.compute, explorer)
  return ok and actions or {}
end

local function build_content(explorer, text_width, entries)
  entries = entries or clipboard.get_entries(explorer)
  local actions = pending_actions(explorer)
  local root = util.project_root()
  local lines, highlights, entry_rows, action_rows = {}, {}, {}, {}

  local function add(text, hl)
    table.insert(lines, text)
    -- `false` keeps the highlight table aligned with line numbers when a
    -- line has no highlight (for example the blank separator).
    table.insert(highlights, hl or false)
    return #lines
  end

  local mode = explorer.clipboard.incremental and 'inc' or 'single'
  add(string.format('Clipboard (%d) [%s]', #entries, mode), 'FilessStatusHeader')
  for index, entry in ipairs(entries) do
    local label = entry_label(entry)
    local path = entry.pasted and entry.target_dir or entry.path
    local shown = path and util.relative_path(path, root) or '?'
    local available = text_width and (text_width - vim.fn.strdisplaywidth(label) - 1)
    if available ~= nil then shown = util.truncate_left(shown, math.max(0, available)) end
    local row = add(label .. ' ' .. shown, entry.op == 'cut' and 'FilessClipboardCut' or 'FilessClipboardCopy')
    entry_rows[row] = index
  end

  add('', nil)
  add(string.format('Pending changes (%d)', #actions), 'FilessStatusHeader')
  for index, action in ipairs(actions) do
    local action_texts, hl = action_lines(action, root, text_width)
    for _, text in ipairs(action_texts) do
      action_rows[add(text, hl)] = index
    end
  end

  return {
    entries = entries,
    actions = actions,
    lines = lines,
    highlights = highlights,
    entry_rows = entry_rows,
    action_rows = action_rows,
  }
end

local function set_buffer(explorer, content)
  local status = ensure(explorer)
  local buf = status.buf
  if buf == nil or not vim.api.nvim_buf_is_valid(buf) then return end

  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, content.lines)
  vim.bo[buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(buf, ns_status, 0, -1)

  local icons_enabled = explorer.opts.content.icons ~= false
  for index, _ in ipairs(content.lines) do
    local hl = content.highlights[index] or nil
    local entry_index = content.entry_rows[index]
    local entry = entry_index and content.entries[entry_index] or nil
    local sign_text, sign_hl
    if icons_enabled and entry ~= nil then
      local icon, icon_hl = icons.get(entry.name, entry.is_dir, false, entry.is_link)
      if icon ~= nil and icon ~= '' then
        sign_text = icon
        sign_hl = icon_hl or 'FilessFileIcon'
      end
    end
    if hl ~= nil or sign_text ~= nil then
      local opts = { priority = 10 }
      if hl ~= nil then opts.line_hl_group = hl end
      if sign_text ~= nil then
        opts.sign_text = sign_text
        opts.sign_hl_group = sign_hl
      end
      pcall(vim.api.nvim_buf_set_extmark, buf, ns_status, index - 1, 0, opts)
    end
  end

  status.entry_rows = content.entry_rows
  status.action_rows = content.action_rows
  status.actions = content.actions
end

local function update_window(explorer, content, height_lines)
  local status = ensure(explorer)
  if not is_valid_win(status.win) then return end
  local geometry = status_geometry(explorer, height_lines or #content.lines)
  local config = vim.api.nvim_win_get_config(status.win)
  config.title = { { ' Status ', 'FilessTitle' } }
  config.row, config.col = geometry.row, geometry.col
  config.width, config.height = geometry.width, geometry.height
  config.border = explorer.opts.windows.border
  pcall(vim.api.nvim_win_set_config, status.win, config)
end

M.refresh = function(explorer)
  if explorer == nil then return end
  local status = ensure(explorer)
  if not is_valid_win(status.win) then return end
  local buf = status.buf
  if buf == nil or not vim.api.nvim_buf_is_valid(buf) then return end

  local entries = clipboard.get_entries(explorer)
  local show_icons = show_icons_for(explorer, entries)
  vim.wo[status.win].signcolumn = show_icons and 'yes:1' or 'no'
  vim.wo[status.win].statuscolumn = show_icons and '%s' or ''

  local width = status_width(explorer)
  local info = vim.fn.getwininfo(status.win)[1]
  local text_width = width - (info ~= nil and info.textoff or (show_icons and 2 or 0))
  text_width = math.max(1, text_width)
  local wrap = vim.wo[status.win].wrap
  local content_width
  if not wrap then content_width = text_width end

  local content = build_content(explorer, content_width, entries)
  if #entries == 0 and #content.actions == 0 then
    M.close(explorer, { auto = true })
    return
  end

  local height_lines = #content.lines
  if wrap then
    height_lines = 0
    for _, line in ipairs(content.lines) do
      height_lines = height_lines + math.max(1, math.ceil(vim.fn.strdisplaywidth(line) / text_width))
    end
  end

  set_buffer(explorer, content)
  update_window(explorer, content, height_lines)
end

-- Pending change reversal ----------------------------------------------------

local function refresh_after_edit(explorer, view)
  if view ~= nil then
    view.edited = true
    view_mod.refresh_meta(explorer, view)
    view_mod.decorate(explorer, view)
  end
  local ok_explorer, explorer_mod = pcall(require, 'filess.explorer')
  if ok_explorer then
    explorer_mod.update_window_titles(explorer)
    if view ~= nil then explorer_mod.update_window_heights(explorer, view.path) end
    explorer_mod.update_preview(explorer)
  end
  M.refresh(explorer)
end

local function view_for_dir(explorer, dir)
  local view = explorer.views[util.norm(dir)]
  if view == nil or not vim.api.nvim_buf_is_valid(view.buf) then return nil end
  view_mod.refresh_meta(explorer, view)
  return view
end

local function undo_rename(explorer, action)
  local view = view_for_dir(explorer, action.dir)
  if view == nil then return false end

  local path_id = path_index.add(action.from)
  local lnum
  for index, meta in ipairs(view.meta) do
    if meta.path_id == path_id then
      lnum = index
      break
    end
  end
  if lnum == nil then return false end

  local original = util.relative_path(action.from, view.path)
  if original == nil then return false end
  local current = vim.api.nvim_buf_get_lines(view.buf, lnum - 1, lnum, false)[1]
  if util.norm(current) == util.norm(original) then return false end
  if util.ends_with_slash(current) or util.ends_with_slash(action.to or '') then
    original = original .. '/'
  end

  vim.api.nvim_buf_set_text(view.buf, lnum - 1, 0, lnum - 1, #current, { original })
  refresh_after_edit(explorer, view)
  return true
end

local function undo_create(explorer, action)
  local view = view_for_dir(explorer, action.dir)
  if view == nil then return false end

  local target = util.norm(action.to)
  for lnum, meta in ipairs(view.meta) do
    if meta.path_id == nil and not meta.is_blank then
      local full = util.join(action.dir, meta.name)
      if util.ends_with_slash(meta.name) then full = full .. '/' end
      if util.norm(full) == target then
        view_mod.delete_lines(explorer, view, { lnum })
        view_mod.decorate(explorer, view)
        local ok_explorer, explorer_mod = pcall(require, 'filess.explorer')
        if ok_explorer then explorer_mod.update_preview(explorer) end
        M.refresh(explorer)
        return true
      end
    end
  end
  return false
end

local function cut_entry_index(explorer, path)
  if path == nil then return nil end
  local entries = clipboard.get_entries(explorer)
  for index, entry in ipairs(entries) do
    if entry.op == 'cut' and entry.path ~= nil and util.norm(entry.path) == util.norm(path) then
      return index
    end
  end
  return nil
end

local function undo_delete(explorer, action)
  local cut_index = cut_entry_index(explorer, action.from)
  if cut_index ~= nil then
    clipboard.remove_entry(explorer, cut_index)
    M.refresh(explorer)
    return true
  end

  local view = view_for_dir(explorer, util.parent(action.from))
  if view == nil then return false end

  local is_dir = action.fs_type == 'directory' or util.type(action.from) == 'directory'
  local name = util.base(action.from)
  if is_dir then name = name .. '/' end
  view_mod.insert_line(explorer, view, name, is_dir, path_index.add(action.from))
  view_mod.decorate(explorer, view)
  local ok_explorer, explorer_mod = pcall(require, 'filess.explorer')
  if ok_explorer then explorer_mod.update_preview(explorer) end
  M.refresh(explorer)
  return true
end

local function undo_copy(explorer, action)
  local view = view_for_dir(explorer, action.dir)
  if view == nil then return false end

  if action.copy_instance ~= nil then
    local lnum = line_index.get_instance(view.buf, action.copy_instance)
    if lnum ~= nil then
      view_mod.delete_lines(explorer, view, { lnum })
      view_mod.decorate(explorer, view)
      local ok_explorer, explorer_mod = pcall(require, 'filess.explorer')
      if ok_explorer then explorer_mod.update_preview(explorer) end
      M.refresh(explorer)
      return true
    end
  end

  local source_id = path_index.add(action.from)
  local target = util.norm(action.to)
  local matches = {}
  for lnum, meta in ipairs(view.meta) do
    if meta.path_id == source_id then
      local full = util.join(action.dir, meta.name)
      if util.ends_with_slash(meta.name) then full = full .. '/' end
      if util.norm(full) == target then table.insert(matches, lnum) end
    end
  end
  if #matches == 0 then
    for lnum, meta in ipairs(view.meta) do
      if meta.path_id == source_id then table.insert(matches, lnum) end
    end
  end
  if #matches == 0 then return false end

  view_mod.delete_lines(explorer, view, { matches[#matches] })
  view_mod.decorate(explorer, view)
  local ok_explorer, explorer_mod = pcall(require, 'filess.explorer')
  if ok_explorer then explorer_mod.update_preview(explorer) end
  M.refresh(explorer)
  return true
end

local function undo_move(explorer, action)
  local cut_index = cut_entry_index(explorer, action.from)
  if cut_index ~= nil then
    clipboard.remove_entry(explorer, cut_index)
    M.refresh(explorer)
    return true
  end
  return undo_rename(explorer, action)
end

local function undo_action(explorer, action)
  if action == nil then return false end
  local ok = false
  if action.action == 'create' then
    ok = undo_create(explorer, action)
  elseif action.action == 'delete' then
    ok = undo_delete(explorer, action)
  elseif action.action == 'copy' then
    ok = undo_copy(explorer, action)
  elseif action.action == 'move' then
    ok = undo_move(explorer, action)
  elseif action.action == 'rename' then
    ok = undo_rename(explorer, action)
  end

  if ok then
    util.notify('filess: reverted ' .. tostring(action.action))
  else
    util.notify('filess: cannot revert this change', vim.log.levels.WARN)
  end
  return ok
end

local function undo_action_at_cursor(explorer)
  local status = ensure(explorer)
  if not is_valid_win(status.win) then return false end
  local lnum = vim.api.nvim_win_get_cursor(status.win)[1]
  local index = status.action_rows and status.action_rows[lnum]
  local action = index and status.actions and status.actions[index] or nil
  if action == nil then
    util.notify('filess: cursor is not on a pending change', vim.log.levels.WARN)
    return false
  end
  return undo_action(explorer, action)
end

local function undo_buffer_pending(explorer)
  local meta, view, lnum = view_mod.entry_at_cursor(explorer)
  if meta == nil or meta.is_blank or view == nil then
    util.notify('filess: no pending change on this line', vim.log.levels.WARN)
    return false
  end

  local current = vim.api.nvim_buf_get_lines(view.buf, lnum - 1, lnum, false)[1]
  local full = util.join(view.path, current)
  if util.ends_with_slash(current) then full = full .. '/' end
  for _, action in ipairs(pending_actions(explorer)) do
    if action.to ~= nil and util.norm(action.to) == util.norm(full) then
      return undo_action(explorer, action)
    end
  end

  local cut_index = cut_entry_index(explorer, path_index.get(meta.path_id))
  if cut_index ~= nil then
    clipboard.remove_entry(explorer, cut_index)
    util.notify('filess: reverted cut')
    return true
  end

  if meta.path_id == nil then
    view_mod.delete_lines(explorer, view, { lnum })
    view_mod.decorate(explorer, view)
    local ok_explorer, explorer_mod = pcall(require, 'filess.explorer')
    if ok_explorer then explorer_mod.update_preview(explorer) end
    M.refresh(explorer)
    util.notify('filess: reverted create')
    return true
  end

  util.notify('filess: no pending change on this line', vim.log.levels.WARN)
  return false
end

local function activate_line(explorer, lnum)
  local status = ensure(explorer)
  local entry_index = status.entry_rows and status.entry_rows[lnum]
  if entry_index ~= nil then
    clipboard.remove_entry(explorer, entry_index)
    return true
  end

  local action_index = status.action_rows and status.action_rows[lnum]
  if action_index ~= nil and status.actions and status.actions[action_index] ~= nil then
    return undo_action(explorer, status.actions[action_index])
  end
  return false
end

local function delete_at_cursor(explorer)
  local status = ensure(explorer)
  if not is_valid_win(status.win) then return end
  local lnum = vim.api.nvim_win_get_cursor(status.win)[1]
  if not activate_line(explorer, lnum) then
    util.notify('filess: nothing to delete or revert on this line', vim.log.levels.WARN)
  end
end

local function clear_with_confirm(explorer)
  if #clipboard.get_entries(explorer) == 0 then return end
  local choice = util.confirm('Clear filess clipboard?', '&Yes\n&No', 2)
  if choice ~= 1 then return end
  clipboard.clear_all(explorer)
end

local function open(explorer)
  local status = ensure(explorer)
  if is_valid_win(status.win) then
    M.refresh(explorer)
    return
  end

  local entries = clipboard.get_entries(explorer)
  local show_icons = show_icons_for(explorer, entries)
  local text_width = math.max(1, status_width(explorer) - (show_icons and 2 or 0))
  local content = build_content(explorer, text_width, entries)
  if #entries == 0 and #content.actions == 0 then return false end

  local geometry = status_geometry(explorer, #content.lines)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(buf, string.format('filess-status://%d', buf))
  vim.bo[buf].buftype = 'nofile'
  vim.bo[buf].bufhidden = 'wipe'
  vim.bo[buf].swapfile = false
  vim.bo[buf].buflisted = false
  vim.bo[buf].modifiable = true
  vim.bo[buf].filetype = 'filess-status'

  local prev_win = vim.api.nvim_get_current_win()
  local win = vim.api.nvim_open_win(buf, false, {
    relative = 'editor',
    row = geometry.row,
    col = geometry.col,
    width = geometry.width,
    height = geometry.height,
    style = 'minimal',
    border = explorer.opts.windows.border,
    title = { { ' Status ', 'FilessTitle' } },
    title_pos = 'center',
    zindex = 40,
  })
  vim.wo[win].signcolumn = show_icons and 'yes:1' or 'no'
  vim.wo[win].statuscolumn = show_icons and '%s' or ''
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].cursorline = true
  vim.wo[win].winhighlight = 'Normal:FilessNormal,FloatBorder:FilessBorder,FloatTitle:FilessTitle,SignColumn:FilessSignColumn'

  status.win, status.buf, status.prev_win = win, buf, prev_win
  status.dismissed = false
  set_buffer(explorer, content)

  local function map(lhs, fn, desc)
    vim.keymap.set('n', lhs, function() fn() end, { buffer = buf, silent = true, nowait = true, desc = desc })
  end
  map('q', function() M.close(explorer) end, 'filess: close status window')
  map('<Esc>', function() M.close(explorer) end, 'filess: close status window')
  map('d', function() delete_at_cursor(explorer) end, 'filess: delete or revert entry')
  map('D', function() clear_with_confirm(explorer) end, 'filess: clear clipboard')
  vim.keymap.set('n', '<LeftRelease>', function() M.click(explorer) end, {
    buffer = buf,
    silent = true,
    nowait = true,
    desc = 'filess: activate status entry',
  })

  local toggle = explorer.opts.mappings and explorer.opts.mappings.toggle_incremental
  if toggle ~= nil and toggle ~= '' then
    map(toggle, function() clipboard.toggle_incremental(explorer) end, 'filess: toggle incremental clipboard')
  end
  local clear_key = explorer.opts.mappings and explorer.opts.mappings.clear_clipboard
  if clear_key ~= nil and clear_key ~= '' then
    map(clear_key, function() clipboard.clear_all(explorer) end, 'filess: clear clipboard')
  end
  local undo_key = explorer.opts.mappings and explorer.opts.mappings.undo_pending
  if undo_key ~= nil and undo_key ~= '' then
    map(undo_key, function() M.undo_pending(explorer) end, 'filess: undo pending change')
  end

  M.refresh(explorer)
  return true
end

M.close = function(explorer, opts)
  if explorer == nil then return end
  opts = opts or {}
  local status = ensure(explorer)
  local win, buf, prev_win = status.win, status.buf, status.prev_win
  local was_focused = is_valid_win(win) and vim.api.nvim_get_current_win() == win

  if is_valid_win(win) then pcall(vim.api.nvim_win_close, win, true) end
  if buf ~= nil and vim.api.nvim_buf_is_valid(buf) then pcall(vim.api.nvim_buf_delete, buf, { force = true }) end
  if was_focused and is_valid_win(prev_win) then pcall(vim.api.nvim_set_current_win, prev_win) end

  status.win, status.buf, status.prev_win = nil, nil, nil
  status.entry_rows, status.action_rows, status.actions = nil, nil, nil
  status.dismissed = not opts.auto
end

M.auto_open = function(explorer, opts)
  explorer = explorer or state.active()
  if explorer == nil then return end
  opts = opts or {}
  local status = ensure(explorer)
  if opts.clipboard then status.dismissed = false end

  if is_valid_win(status.win) then
    M.refresh(explorer)
    return
  end
  if status.dismissed then return end
  if not open(explorer) then status.dismissed = false end
end

M.on_edit = function(explorer)
  if explorer == nil then return end
  local status = ensure(explorer)
  if is_valid_win(status.win) then
    M.refresh(explorer)
  elseif not status.dismissed then
    M.auto_open(explorer)
  end
end

M.toggle = function(explorer)
  explorer = explorer or state.active()
  if explorer == nil then return end
  if is_open(explorer) then
    M.close(explorer)
    return
  end
  if not open(explorer) then
    util.notify('filess: nothing to show', vim.log.levels.WARN)
  end
end

M.undo_pending = function(explorer)
  explorer = explorer or state.active()
  if explorer == nil then return end
  local status = ensure(explorer)
  if is_valid_win(status.win) and vim.api.nvim_get_current_buf() == status.buf then
    return undo_action_at_cursor(explorer)
  end
  return undo_buffer_pending(explorer)
end

M.click = function(explorer)
  explorer = explorer or state.active()
  if explorer == nil then return end
  local status = ensure(explorer)
  if not is_valid_win(status.win) then return end

  local pos = vim.fn.getmousepos()
  if pos == nil or pos.winid ~= status.win or pos.line == nil or pos.line < 1 then return end
  local lnum = pos.line
  pcall(vim.api.nvim_win_set_cursor, status.win, { lnum, math.max((pos.column or 1) - 1, 0) })
  activate_line(explorer, lnum)
end

M.is_open = is_open

return M
