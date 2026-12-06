local state = require('filess.state')
local util = require('filess.util')
local icons = require('filess.icons')
local clipboard = require('filess.clipboard')
local path_index = require('filess.path_index')
local view_mod = require('filess.view')
local line_index = require('filess.line_index')

local M = {}

local ns_status = vim.api.nvim_create_namespace('filess_status')
local delete_at_cursor
-- Status is a focusable hover buffer modeled on
-- vim.lsp.util.open_floating_preview. It is sized from the editor rather than
-- the source window; K focuses an open hover and q/Esc closes it.
local hover = { buf = nil, win = nil, group = nil, explorer = nil, prev_win = nil, source_buf = nil }

local function ensure(explorer)
  explorer.status = explorer.status or {}
  return explorer.status
end

local function status_width(explorer)
  local width = explorer.opts.windows.width_status or 40
  return math.max(1, math.min(width, vim.o.columns - 2))
end

local action_prefixes = {
  create = 'N',
  delete = 'D',
  copy = 'C',
  move = 'M',
  rename = 'R',
}
local prefix_width = 1

local function action_prefix(action)
  local keyword = action_prefixes[action.action] or action.action:upper():sub(1, prefix_width)
  return string.format('%-' .. prefix_width .. 's ', keyword)
end

local function action_lines(action, root)
  local prefix = action_prefix(action)
  local result = {}

  local function add_path(prefix_text, path)
    local shown = path and util.relative_path(path, root) or '?'
    table.insert(result, prefix_text .. shown)
  end

  if action.action == 'create' then
    add_path(prefix, action.to)
  elseif action.to == nil then
    add_path(prefix, action.from)
  else
    add_path(prefix, action.from)
    add_path(string.rep(' ', prefix_width + 1) .. '-> ', action.to)
  end

  return result
end

local function pending_actions(explorer)
  local ok_require, sync = pcall(require, 'filess.sync')
  if not ok_require then return {} end
  local ok, actions = pcall(sync.compute, explorer)
  return ok and actions or {}
end

local function build_content(explorer, entries, actions)
  entries = entries or clipboard.get_entries(explorer)
  actions = actions or pending_actions(explorer)
  local root = util.project_root()
  local lines, highlights, entry_rows, action_rows, action_first_rows = {}, {}, {}, {}, {}

  local function add(text, hl)
    table.insert(lines, text)
    table.insert(highlights, hl or false)
    return #lines
  end

  local mode = explorer.clipboard.incremental and 'inc' or 'single'
  add(string.format('Clipboard (%d) [%s]', #entries, mode), false)
  for index, entry in ipairs(entries) do
    local shown = entry.path and util.relative_path(entry.path, root) or '?'
    local row = add(shown, entry.op == 'cut' and 'FilessClipboardCut' or 'FilessClipboardCopy')
    entry_rows[row] = index
  end

  add(string.format('Pending changes (%d)', #actions), false)
  for index, action in ipairs(actions) do
    local texts = action_lines(action, root)
    for line_index, text in ipairs(texts) do
      local row = add(text, false)
      action_rows[row] = index
      if line_index == 1 then action_first_rows[row] = true end
    end
  end

  return {
    entries = entries,
    actions = actions,
    lines = lines,
    highlights = highlights,
    entry_rows = entry_rows,
    action_rows = action_rows,
    action_first_rows = action_first_rows,
  }
end

local function action_icon(action)
  local path = action.to or action.from
  if path == nil then return nil, nil end
  local name = util.base(path)
  if name == nil or name == '' then name = path end

  local is_dir = action.fs_type == 'directory' or util.ends_with_slash(path)
  local is_link = false
  if not is_dir then
    local fs_type, link = util.type(path)
    is_dir = fs_type == 'directory'
    is_link = link
  end
  return icons.get(name, is_dir, false, is_link)
end

local function apply_content(explorer, buf, content)
  vim.api.nvim_buf_clear_namespace(buf, ns_status, 0, -1)
  local icons_enabled = explorer.opts.content.icons ~= false

  for index in ipairs(content.lines) do
    local hl = content.highlights[index] or nil
    local sign_text, sign_hl

    if icons_enabled then
      local entry_index = content.entry_rows[index]
      local entry = entry_index and content.entries[entry_index] or nil
      if entry ~= nil then
        sign_text, sign_hl = icons.get(entry.name, entry.is_dir, false, entry.is_link)
      elseif content.action_first_rows[index] then
        local action_index = content.action_rows[index]
        local action = action_index and content.actions[action_index] or nil
        if action ~= nil then sign_text, sign_hl = action_icon(action) end
      end
    end

    if sign_text == nil or sign_text == '' then sign_text, sign_hl = nil, nil end
    if hl ~= nil or sign_text ~= nil then
      local opts = { priority = 10 }
      if hl ~= nil then opts.line_hl_group = hl end
      if sign_text ~= nil then
        opts.sign_text = sign_text
        opts.sign_hl_group = sign_hl or 'FilessFileIcon'
      end
      pcall(vim.api.nvim_buf_set_extmark, buf, ns_status, index - 1, 0, opts)
    end
  end

  local status = ensure(explorer)
  status.entry_rows = content.entry_rows
  status.action_rows = content.action_rows
  status.actions = content.actions
end

local function tabline_height()
  if vim.o.showtabline == 2 then return 1 end
  if vim.o.showtabline == 1 and #vim.api.nvim_list_tabpages() > 1 then return 1 end
  return 0
end

local function editor_height()
  local statusline = vim.o.laststatus > 0 and 1 or 0
  return math.max(1, vim.o.lines - vim.o.cmdheight - tabline_height() - statusline)
end

local function wrapped_height(lines, width)
  local height = 0
  for _, line in ipairs(lines) do
    local line_width = vim.fn.strdisplaywidth(line)
    height = height + math.max(1, math.ceil(math.max(1, line_width) / width))
  end
  return height
end

local function close_hover(explorer)
  local win, buf, group = hover.win, hover.buf, hover.group
  local owner, prev_win = hover.explorer, hover.prev_win
  local was_focused = win ~= nil and vim.api.nvim_get_current_win() == win
  hover.win, hover.buf, hover.group, hover.explorer = nil, nil, nil, nil
  hover.prev_win, hover.source_buf = nil, nil
  if group ~= nil then pcall(vim.api.nvim_del_augroup_by_id, group) end
  if win ~= nil and vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_win_close, win, true)
  end
  if buf ~= nil and vim.api.nvim_buf_is_valid(buf) then
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
  end
  if owner ~= nil and owner.status ~= nil then
    owner.status.buf, owner.status.win = nil, nil
    owner.status.entry_rows, owner.status.action_rows, owner.status.actions = nil, nil, nil
  end
  if explorer ~= nil and explorer ~= owner and explorer.status ~= nil then
    explorer.status.buf, explorer.status.win = nil, nil
    explorer.status.entry_rows, explorer.status.action_rows, explorer.status.actions = nil, nil, nil
  end
  if was_focused and prev_win ~= nil and vim.api.nvim_win_is_valid(prev_win) then
    pcall(vim.api.nvim_set_current_win, prev_win)
  end
end

M.get_hover = function()
  if hover.win ~= nil and not vim.api.nvim_win_is_valid(hover.win) then
    close_hover()
  end
  return hover.buf, hover.win
end

M.is_open = function()
  local _, win = M.get_hover()
  return win ~= nil
end

-- Internal hover opener modeled on vim.lsp.util.open_floating_preview, but
-- sized from the editor instead of the source window. The result is a
-- read-only, focusable float: K focuses it when already open, q/Esc closes it.
local function open_hover(explorer, entries, actions)
  local show_icons = explorer.opts.content.icons ~= false and (#entries > 0 or #actions > 0)
  local border = explorer.opts.windows.border
  local border_size = border == 'none' and 0 or 2
  local width = math.max(1, math.min(status_width(explorer) + (show_icons and 2 or 0), vim.o.columns - border_size))
  local text_width = math.max(1, width - (show_icons and 2 or 0))
  local content = build_content(explorer, entries, actions)
  local max_height = math.max(1, editor_height() - border_size)
  local height = math.min(wrapped_height(content.lines, text_width), max_height)

  local screen_row = vim.fn.screenrow()
  local screen_col = vim.fn.screencol()
  if screen_row <= 0 then screen_row = math.max(1, math.floor(editor_height() / 2)) end
  if screen_col <= 0 then screen_col = 1 end
  local below = editor_height() - screen_row
  local above = screen_row - 1
  local place_below = below >= height or below >= above
  local row = place_below and screen_row or math.max(0, screen_row - height - border_size)
  local statusline = vim.o.laststatus > 0 and 1 or 0
  local max_row = vim.o.lines - vim.o.cmdheight - statusline - height - border_size
  row = math.max(tabline_height(), math.min(row, max_row))
  local col = math.max(0, math.min(screen_col - 1, vim.o.columns - width - border_size))

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].filetype = 'filess-status'
  vim.bo[buf].bufhidden = 'wipe'
  vim.bo[buf].swapfile = false
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, content.lines)

  local ok_win, win = pcall(vim.api.nvim_open_win, buf, false, {
    relative = 'editor',
    row = row,
    col = col,
    width = width,
    height = height,
    style = 'minimal',
    border = border,
    title = { { ' Status ', 'FilessTitle' } },
    title_pos = 'center',
    zindex = 60,
    focusable = true,
  })
  if not ok_win then
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
    util.notify('filess: cannot open status hover: ' .. tostring(win), vim.log.levels.WARN)
    return
  end

  hover.buf, hover.win, hover.explorer = buf, win, explorer
  hover.prev_win = vim.api.nvim_get_current_win()
  hover.source_buf = vim.api.nvim_get_current_buf()
  local status = ensure(explorer)
  status.buf, status.win = buf, win

  vim.wo[win].signcolumn = show_icons and 'yes:1' or 'no'
  vim.wo[win].statuscolumn = show_icons and '%s' or ''
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].wrap = true
  vim.wo[win].linebreak = true
  vim.wo[win].cursorline = true
  vim.wo[win].winhighlight = 'Normal:FilessNormal,FloatBorder:FilessBorder,FloatTitle:FilessTitle,SignColumn:FilessSignColumn,CursorLine:FilessCursorLine,CursorLineSign:FilessCursorLineSign'
  apply_content(explorer, buf, content)
  vim.bo[buf].modifiable = false

  local function close() close_hover(explorer) end
  vim.keymap.set('n', 'q', close, { buffer = buf, silent = true, nowait = true, desc = 'filess: close status hover' })
  vim.keymap.set('n', '<Esc>', close, { buffer = buf, silent = true, nowait = true, desc = 'filess: close status hover' })
  vim.keymap.set('n', 'd', function() delete_at_cursor(explorer) end, {
    buffer = buf,
    silent = true,
    nowait = true,
    desc = 'filess: delete clipboard or pending entry',
  })

  local group = vim.api.nvim_create_augroup('FilessStatusHover', { clear = true })
  hover.group = group
  local function close_if_not_focused()
    local target = hover.win
    vim.schedule(function()
      if target ~= nil and hover.win == target and vim.api.nvim_get_current_win() ~= target then
        close_hover(explorer)
      end
    end)
  end
  vim.api.nvim_create_autocmd({ 'CursorMoved', 'CursorMovedI', 'InsertCharPre', 'TextChanged', 'TextChangedI' }, {
    group = group,
    buffer = hover.source_buf,
    callback = close_if_not_focused,
  })
  vim.api.nvim_create_autocmd('BufLeave', {
    group = group,
    buffer = hover.source_buf,
    callback = close_if_not_focused,
  })
  vim.api.nvim_create_autocmd('BufLeave', {
    group = group,
    buffer = buf,
    callback = close_if_not_focused,
  })
  vim.api.nvim_create_autocmd('VimResized', {
    group = group,
    callback = function() close_hover(explorer) end,
  })

  return buf, win
end

M.hover = function(explorer)
  explorer = explorer or state.active()
  if explorer == nil then return end

  clipboard.reconcile(explorer)
  local entries = clipboard.get_entries(explorer)
  local actions = pending_actions(explorer)
  if #entries == 0 and #actions == 0 then
    close_hover()
    util.notify('filess: nothing to show', vim.log.levels.WARN)
    return
  end

  local existing_buf, existing_win = M.get_hover()
  if existing_win ~= nil then
    pcall(vim.api.nvim_set_current_win, existing_win)
    return existing_buf, existing_win
  end
  return open_hover(explorer, entries, actions)
end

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
        return true
      end
    end
  end
  return false
end

local function undo_delete(explorer, action)
  if clipboard.cancel_cut(explorer, action.from) then return true end

  local view = view_for_dir(explorer, util.parent(action.from))
  if view == nil then return false end

  local is_dir = action.fs_type == 'directory' or util.type(action.from) == 'directory'
  local name = util.base(action.from)
  if is_dir then name = name .. '/' end
  view_mod.insert_line(explorer, view, name, is_dir, path_index.add(action.from))
  view_mod.decorate(explorer, view)
  local ok_explorer, explorer_mod = pcall(require, 'filess.explorer')
  if ok_explorer then explorer_mod.update_preview(explorer) end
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
  return true
end

local function undo_move(explorer, action)
  if clipboard.cancel_cut(explorer, action.from) then return true end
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

local function activate_line(explorer, lnum)
  local status = ensure(explorer)
  local entry_index = status.entry_rows and status.entry_rows[lnum]
  if entry_index ~= nil then
    return clipboard.remove_entry(explorer, entry_index)
  end

  local action_index = status.action_rows and status.action_rows[lnum]
  local action = action_index and status.actions and status.actions[action_index] or nil
  if action ~= nil then return undo_action(explorer, action) end
  return false
end

local function refresh_hover(explorer, focus)
  close_hover(explorer)
  local entries = clipboard.get_entries(explorer)
  local actions = pending_actions(explorer)
  if #entries == 0 and #actions == 0 then return end
  local _, win = M.hover(explorer)
  if focus and win ~= nil then pcall(vim.api.nvim_set_current_win, win) end
end

delete_at_cursor = function(explorer)
  local status = ensure(explorer)
  local _, win = M.get_hover()
  if win == nil or status.buf == nil or vim.api.nvim_get_current_buf() ~= status.buf then return end
  local lnum = vim.api.nvim_win_get_cursor(win)[1]
  local was_focused = vim.api.nvim_get_current_win() == win
  if not activate_line(explorer, lnum) then
    util.notify('filess: nothing to delete or revert on this line', vim.log.levels.WARN)
    return
  end
  refresh_hover(explorer, was_focused)
end

M.close = function(explorer)
  close_hover(explorer)
end

M.refresh = function(explorer)
  close_hover(explorer)
end

M.on_edit = function() end

M.toggle = function(explorer)
  if M.is_open() then
    M.close()
    return
  end
  return M.hover(explorer)
end

M.clear_pending = function(explorer)
  explorer = explorer or state.active()
  if explorer == nil then return end

  local has_cuts = #clipboard.get_cut_entries(explorer) > 0
  local had_pending = #pending_actions(explorer) > 0 or has_cuts
  if had_pending then
    local ok, explorer_mod = pcall(require, 'filess.explorer')
    if ok then explorer_mod.refresh(explorer, { force = true }) end
  end
  clipboard.clear_pending(explorer)
  local ok_selection, selection = pcall(require, 'filess.selection')
  if ok_selection then selection.clear(explorer) end
  M.close(explorer)

  if had_pending then
    util.notify('filess: pending changes cleared')
  else
    util.notify('filess: no pending changes', vim.log.levels.WARN)
  end
end

return M
