local state = require('filess.state')
local util = require('filess.util')
local view_mod = require('filess.view')
local icons = require('filess.icons')
local line_index = require('filess.line_index')

local M = {}

local ns_panel = vim.api.nvim_create_namespace('filess_clipboard')

-- Forward declarations for helpers used by the entry management functions.
local remove_entry_impl
local clear_entries_impl
local close_panel_impl
local open_panel

local function ensure(explorer)
  explorer.clipboard = explorer.clipboard or {}
  explorer.clipboard.entries = explorer.clipboard.entries or {}
  explorer.clipboard.panel = explorer.clipboard.panel or {}
  if explorer.clipboard.incremental == nil then
    local configured = explorer.opts and explorer.opts.options
      and explorer.opts.options.incremental_clipboard
    explorer.clipboard.incremental = configured == true
  end
  explorer.clipboard.batch_seq = explorer.clipboard.batch_seq or 0
  return explorer.clipboard
end

local function refresh_decor(explorer)
  local ok, statuscolumn = pcall(require, 'filess.statuscolumn')
  if ok then
    for _, view in pairs(explorer.views or {}) do statuscolumn.refresh(explorer, view) end
  end
  local ok_explorer, explorer_mod = pcall(require, 'filess.explorer')
  if ok_explorer then
    if explorer.preview ~= nil then explorer.preview.path = nil end
    explorer_mod.update_preview(explorer)
  end
end

local function find_entry(explorer, path_id, op)
  local clipboard = ensure(explorer)
  for index, entry in ipairs(clipboard.entries) do
    if entry.path_id == path_id and (op == nil or entry.op == op) then return entry, index end
  end
  return nil, nil
end

local function remove_at(explorer, index)
  local clipboard = ensure(explorer)
  table.remove(clipboard.entries, index)
  M.refresh_panel(explorer)
  refresh_decor(explorer)
end

local function add_entries(explorer, items, op)
  local clipboard = ensure(explorer)
  local candidates = {}
  for _, item in ipairs(items) do
    local meta = item.meta
    if meta ~= nil and meta.path_id ~= nil and not meta.is_blank then
      table.insert(candidates, item)
    end
  end
  if #candidates == 0 then return 0 end

  -- Non-incremental mode keeps one batch at a time.
  if not clipboard.incremental then clear_entries_impl(explorer) end

  local batch = clipboard.batch_seq + 1
  local added = 0
  for _, item in ipairs(candidates) do
    local meta = item.meta
    if op == 'cut' then
      local _, copy_index = find_entry(explorer, meta.path_id, 'copy')
      if copy_index ~= nil then table.remove(clipboard.entries, copy_index) end
    end
    if find_entry(explorer, meta.path_id, op == 'cut' and 'cut' or nil) == nil then
      local entry = {
        op = op,
        path_id = meta.path_id,
        path = meta.path,
        name = meta.name,
        is_dir = meta.is_dir,
        is_link = meta.is_link,
        line = item.line,
        source_buf = item.view.buf,
        source_dir = item.view.path,
        batch = batch,
      }
      if op == 'cut' then entry.pasted = false end
      table.insert(clipboard.entries, entry)
      added = added + 1
    end
  end
  if added > 0 then clipboard.batch_seq = batch end
  return added
end

local function notify_empty(what)
  util.notify('filess: nothing to ' .. what, vim.log.levels.WARN)
end

-- Project-relative display paths, shared by the system clipboard export and
-- the clipboard panel. Paths outside the project stay absolute.
local function project_root()
  local cwd = util.norm(vim.fn.getcwd())
  return util.norm(vim.fs.root(cwd, '.git') or cwd)
end

local function relative_path(path, root)
  path = util.norm(path)
  if path == nil then return nil end
  if path == root then return '.' end
  if util.is_under(root, path) then
    local prefix = root:sub(-1) == '/' and root or (root .. '/')
    return path:sub(#prefix + 1)
  end
  return path
end

-- Keep the right side of the path (usually the file name) and mark the cut
-- with a leading ellipsis.
local function truncate_left(text, width)
  if text == nil then return nil end
  if width <= 0 then return '' end
  if vim.fn.strdisplaywidth(text) <= width then return text end

  local marker = '…'
  local available = width - vim.fn.strdisplaywidth(marker)
  if available <= 0 then return marker end

  local suffix, suffix_width = '', 0
  for index = vim.fn.strchars(text) - 1, 0, -1 do
    local char = vim.fn.strcharpart(text, index, 1)
    local char_width = vim.fn.strdisplaywidth(char)
    if suffix_width + char_width > available then break end
    suffix = char .. suffix
    suffix_width = suffix_width + char_width
  end
  return marker .. suffix
end

local function sync_system_clipboard(items)
  if vim.fn.has('clipboard') == 0 then return end
  local path_index = require('filess.path_index')
  local root = project_root()
  local paths, seen = {}, {}
  for _, item in ipairs(items) do
    local path = item.meta.path_id and path_index.get(item.meta.path_id)
    if path ~= nil and util.exists(path) and not seen[path] then
      table.insert(paths, relative_path(path, root))
      seen[path] = true
    end
  end
  if #paths == 0 then return end
  local ok, result = pcall(vim.fn.setreg, '+', table.concat(paths, '\n'), 'v')
  if not ok or result ~= 0 then
    util.notify('filess: could not copy paths to system clipboard', vim.log.levels.WARN)
  end
end

M.cut = function(explorer)
  explorer = explorer or state.active()
  if explorer == nil then return end
  M.reconcile(explorer)
  local ok, selection = pcall(require, 'filess.selection')
  if not ok then return end
  local items = selection.items(explorer)
  if #items == 0 then return notify_empty('cut') end
  local added = add_entries(explorer, items, 'cut')
  sync_system_clipboard(items)
  selection.clear(explorer)
  local explorer_mod = require('filess.explorer')
  explorer_mod.update_window_titles(explorer)
  explorer_mod.update_preview(explorer)
  M.auto_open_panel(explorer)
  refresh_decor(explorer)
  util.notify(string.format('filess: cut %d item(s)', added))
end

M.copy = function(explorer)
  explorer = explorer or state.active()
  if explorer == nil then return end
  M.reconcile(explorer)
  local ok, selection = pcall(require, 'filess.selection')
  if not ok then return end
  local items = selection.items(explorer)
  if #items == 0 then return notify_empty('copy') end
  local added = add_entries(explorer, items, 'copy')
  sync_system_clipboard(items)
  selection.clear(explorer)
  M.auto_open_panel(explorer)
  refresh_decor(explorer)
  util.notify(string.format('filess: copied %d item(s)', added))
end

local function visual_items(explorer)
  local view = require('filess.explorer').current_view(explorer)
  if view == nil then return {}, nil end
  local ok_view = pcall(vim.api.nvim_win_get_cursor, 0)
  local from_lnum, to_lnum
  local mode = vim.fn.mode()
  if mode ~= nil and mode:sub(1, 1) ~= '' and mode:find('[vV\22]') then
    -- The mapping runs while Visual mode is still active; marks are only
    -- finalized after leaving it.
    from_lnum, to_lnum = vim.fn.line('v'), vim.fn.line('.')
  else
    from_lnum, to_lnum = vim.fn.line("'<"), vim.fn.line("'>")
  end
  if not ok_view or from_lnum <= 0 or to_lnum <= 0 then
    local cursor = vim.api.nvim_win_get_cursor(0)
    from_lnum, to_lnum = cursor[1], cursor[1]
  end
  view_mod.refresh_meta(explorer, view)
  local ok, selection = pcall(require, 'filess.selection')
  if not ok then return {}, view end
  return selection.visual_items(explorer, view, from_lnum, to_lnum), view
end

M.cut_visual = function(explorer)
  explorer = explorer or state.active()
  if explorer == nil then return end
  M.reconcile(explorer)
  local items = visual_items(explorer)
  pcall(vim.cmd, 'normal! \27')
  if #items == 0 then return notify_empty('cut') end
  local added = add_entries(explorer, items, 'cut')
  sync_system_clipboard(items)
  M.auto_open_panel(explorer)
  refresh_decor(explorer)
  util.notify(string.format('filess: cut %d item(s)', added))
end

M.copy_visual = function(explorer)
  explorer = explorer or state.active()
  if explorer == nil then return end
  M.reconcile(explorer)
  local items = visual_items(explorer)
  pcall(vim.cmd, 'normal! \27')
  if #items == 0 then return notify_empty('copy') end
  local added = add_entries(explorer, items, 'copy')
  sync_system_clipboard(items)
  M.auto_open_panel(explorer)
  refresh_decor(explorer)
  util.notify(string.format('filess: copied %d item(s)', added))
end

local function target_view(explorer)
  local view = require('filess.explorer').current_view(explorer)
  if view == nil or not view_mod.is_valid_buf(view.buf) then return nil end
  return view
end

M.paste = function(explorer)
  explorer = explorer or state.active()
  if explorer == nil then return end
  M.reconcile(explorer)
  local clipboard = ensure(explorer)
  local view = target_view(explorer)
  if view == nil then return end

  local lines, line_paths, inserted_cuts, returned_cuts = {}, {}, {}, {}
  for _, entry in ipairs(clipboard.entries) do
    if entry.op == 'copy' then
      table.insert(lines, entry.line)
      table.insert(line_paths, entry.path_id)
      table.insert(inserted_cuts, false)
    elseif entry.op == 'cut' and not entry.pasted then
      if view.path == entry.source_dir then
        -- The source line never left the buffer. Pasting back into the same
        -- directory just cancels the pending cut.
        table.insert(returned_cuts, entry)
      else
        table.insert(lines, entry.line)
        table.insert(line_paths, entry.path_id)
        entry.pasted = true
        entry.target_buf = view.buf
        entry.target_dir = view.path
        table.insert(inserted_cuts, entry)
      end
    end
  end

  if #returned_cuts > 0 then
    local removed = {}
    for _, entry in ipairs(returned_cuts) do removed[entry] = true end
    local kept = {}
    for _, entry in ipairs(clipboard.entries) do
      if not removed[entry] then table.insert(kept, entry) end
    end
    clipboard.entries = kept
  end

  local function restore_returned_sources()
    for _, entry in ipairs(returned_cuts) do
      local data = entry.source_buf and state.view(entry.source_buf)
      local source = data and data.view
      if source ~= nil and view_mod.is_valid_buf(source.buf) then
        view_mod.refresh_meta(explorer, source)
        if view_mod.find_line_by_path_id(source, entry.path_id) == nil then
          view_mod.insert_line(explorer, source, entry.line, entry.is_dir, entry.path_id)
        end
      end
    end
  end

  if #lines == 0 then
    if #returned_cuts == 0 then return notify_empty('paste') end
    restore_returned_sources()
    M.refresh_panel(explorer)
    refresh_decor(explorer)
    require('filess.explorer').update_preview(explorer)
    util.notify(string.format('filess: cancelled %d cut(s)', #returned_cuts))
    return
  end

  local win = explorer.win_by_depth[explorer.depth_focus]
  if win == nil or not vim.api.nvim_win_is_valid(win) then win = vim.api.nvim_get_current_win() end
  local buffer_lines = vim.api.nvim_buf_get_lines(view.buf, 0, -1, false)
  local cursor = vim.api.nvim_win_get_cursor(win)
  local first_line
  if #buffer_lines == 1 and buffer_lines[1] == '' then
    -- Empty directories still have one placeholder line; do not leave it
    -- above pasted entries.
    vim.api.nvim_buf_set_lines(view.buf, 0, 1, false, lines)
    vim.api.nvim_win_set_cursor(win, { #lines, 0 })
    first_line = 1
  else
    vim.api.nvim_buf_set_lines(view.buf, cursor[1], cursor[1], false, lines)
    vim.api.nvim_win_set_cursor(win, { cursor[1] + #lines, 0 })
    first_line = cursor[1] + 1
  end
  view.cursor = vim.api.nvim_win_get_cursor(win)

  -- Attach line identities to every pasted line. Copy entries need this too:
  -- otherwise the paste looks like a brand-new file to the sync diff.
  for index, path_id in ipairs(line_paths) do
    local instance = line_index.attach(view.buf, first_line + index - 1, path_id)
    local entry = inserted_cuts[index]
    if entry then
      entry.target_instance = instance
    end
  end

  restore_returned_sources()

  view.edited = true
  view_mod.refresh_meta(explorer, view)
  view_mod.decorate(explorer, view)
  require('filess.explorer').update_window_titles(explorer)
  require('filess.explorer').update_window_heights(explorer, view.path)
  require('filess.explorer').update_preview(explorer)
  M.refresh_panel(explorer)
  refresh_decor(explorer)
  util.notify(string.format('filess: pasted %d line(s)', #lines))
end

local function view_for_entry(explorer, entry)
  local data = entry.source_buf and state.view(entry.source_buf) or nil
  if data ~= nil and data.view ~= nil and view_mod.is_valid_buf(data.view.buf) then return data.view end
  return explorer.views[entry.source_dir]
end

local function target_line_at_mark(explorer, entry)
  local data = state.view(entry.target_buf)
  local target = data and data.view
  if target == nil or not view_mod.is_valid_buf(target.buf) then return nil end
  view_mod.refresh_meta(explorer, target)

  local row = entry.target_instance and line_index.get_instance(entry.target_buf, entry.target_instance)
  if row ~= nil and row <= vim.api.nvim_buf_line_count(target.buf) then
    local meta = target.meta[row]
    if meta ~= nil and meta.path_id == entry.path_id then return row, target end
  end

  -- The line may have been replaced/renamed, which creates a fresh instance
  -- while keeping the path id. Reattach only when the path occurs exactly
  -- once; with a copy target sharing the same path id it would be ambiguous.
  local matches = {}
  for lnum, meta in ipairs(target.meta) do
    if meta.path_id == entry.path_id then table.insert(matches, lnum) end
  end
  if #matches == 1 then
    local lnum = matches[1]
    entry.target_instance = target.meta[lnum].instance_id
    return lnum, target
  end
  return nil
end

local function remove_target_line(explorer, entry)
  if not entry.pasted or entry.target_instance == nil or entry.target_buf == nil
    or not vim.api.nvim_buf_is_valid(entry.target_buf) then return end
  local marked, target = target_line_at_mark(explorer, entry)
  if marked ~= nil then view_mod.delete_lines(explorer, target, { marked }) end
end

local function restore_source(explorer, entry)
  local source = view_for_entry(explorer, entry)
  if source == nil or not view_mod.is_valid_buf(source.buf) then return false end
  view_mod.refresh_meta(explorer, source)
  if view_mod.find_line_by_path_id(source, entry.path_id) ~= nil then return true end
  view_mod.insert_line(explorer, source, entry.line, entry.is_dir, entry.path_id)
  return true
end

remove_entry_impl = function(explorer, index)
  local clipboard = ensure(explorer)
  local entry = clipboard.entries[index]
  if entry == nil then return false end

  if entry.op == 'cut' then
    if not restore_source(explorer, entry) then
      util.notify('filess: cannot restore source line for ' .. tostring(entry.path), vim.log.levels.ERROR)
      return false
    end
    remove_target_line(explorer, entry)
  end
  table.remove(clipboard.entries, index)
  return true
end

clear_entries_impl = function(explorer)
  local clipboard = ensure(explorer)
  for index = #clipboard.entries, 1, -1 do
    local entry = clipboard.entries[index]
    -- A missing source view only means the cut is cancelled; dropping the
    -- entry is still safe because the source file was never removed.
    if not remove_entry_impl(explorer, index) then
      if entry.op == 'cut' and entry.pasted then
        pcall(remove_target_line, explorer, entry)
      end
      table.remove(clipboard.entries, index)
    end
  end
end

local function trim_to_latest_batch(explorer)
  local clipboard = ensure(explorer)
  local latest = -1
  for _, entry in ipairs(clipboard.entries) do
    local batch = entry.batch or 0
    if batch > latest then latest = batch end
  end
  if latest < 0 then return end
  for index = #clipboard.entries, 1, -1 do
    if (clipboard.entries[index].batch or 0) < latest then
      local entry = clipboard.entries[index]
      if not remove_entry_impl(explorer, index) then
        if entry.op == 'cut' and entry.pasted then
          pcall(remove_target_line, explorer, entry)
        end
        table.remove(clipboard.entries, index)
      end
    end
  end
end

M.reconcile = function(explorer)
  if explorer == nil then return end
  local clipboard = ensure(explorer)
  local path_index = require('filess.path_index')
  local changed = false
  for index = #clipboard.entries, 1, -1 do
    local entry = clipboard.entries[index]
    local current_path = path_index.get(entry.path_id)
    if current_path ~= nil and current_path ~= entry.path then
      entry.path = current_path
      entry.source_dir = util.parent(current_path)
      changed = true
    end
    if entry.op == 'cut' and entry.pasted then
      -- The destination line disappeared (usually via `u` in the target
      -- buffer): the cut becomes available for another paste.
      local exists = entry.target_instance ~= nil and target_line_at_mark(explorer, entry) ~= nil
      if not exists then
        entry.pasted, entry.target_buf, entry.target_dir, entry.target_instance = false, nil, nil, nil
        changed = true
      end
    end
  end
  if changed then
    M.refresh_panel(explorer)
    refresh_decor(explorer)
  end
end

M.clear_cut = function(explorer)
  if explorer == nil then return end
  local clipboard = ensure(explorer)
  for index = #clipboard.entries, 1, -1 do
    if clipboard.entries[index].op == 'cut' then table.remove(clipboard.entries, index) end
  end
  M.refresh_panel(explorer)
  refresh_decor(explorer)
end

M.remove_entry = function(explorer, index)
  explorer = explorer or state.active()
  if explorer == nil then return false end
  local ok = remove_entry_impl(explorer, index)
  M.refresh_panel(explorer)
  refresh_decor(explorer)
  return ok
end

M.clear_all = function(explorer)
  explorer = explorer or state.active()
  if explorer == nil then return false end
  local clipboard = ensure(explorer)
  if #clipboard.entries == 0 then
    M.refresh_panel(explorer)
    return false
  end
  clear_entries_impl(explorer)
  M.refresh_panel(explorer)
  refresh_decor(explorer)
  util.notify('filess: clipboard cleared')
  return true
end

M.clear = function(explorer)
  explorer = explorer or state.active()
  if explorer == nil then return end
  local clipboard = ensure(explorer)
  if #clipboard.entries == 0 then return end
  local choice = util.confirm('Clear filess clipboard?', '&Yes\n&No', 2)
  if choice ~= 1 then return end
  M.clear_all(explorer)
end

M.toggle_incremental = function(explorer)
  explorer = explorer or state.active()
  if explorer == nil then return end
  local clipboard = ensure(explorer)
  clipboard.incremental = not clipboard.incremental
  if not clipboard.incremental then trim_to_latest_batch(explorer) end
  M.auto_open_panel(explorer)
  refresh_decor(explorer)
  if clipboard.incremental then
    util.notify('filess: incremental clipboard enabled')
  else
    util.notify('filess: incremental clipboard disabled (latest entry only)')
  end
end

M.get_entries = function(explorer)
  if explorer == nil then return {} end
  return ensure(explorer).entries
end

M.close_all = function(explorer)
  if explorer == nil then return end
  M.close_panel(explorer)
  if explorer.clipboard ~= nil then explorer.clipboard.entries = {} end
end

-- Clipboard panel -----------------------------------------------------------

local function panel_lines(explorer, text_width)
  local clipboard = ensure(explorer)
  local root = project_root()
  local lines = {}
  for _, entry in ipairs(clipboard.entries) do
    local label
    if entry.op == 'cut' then
      label = entry.pasted and '[cut→]' or '[cut ]'
    else
      label = '[copy]'
    end
    local path = entry.pasted and entry.target_dir or entry.path
    local shown = path and relative_path(path, root) or '?'
    if text_width ~= nil then
      local available = text_width - vim.fn.strdisplaywidth(label) - 1
      shown = truncate_left(shown, math.max(0, available))
    end
    table.insert(lines, string.format('%s %s', label, shown))
  end
  return lines
end

local function panel_statusline(explorer)
  local clipboard = ensure(explorer)
  local mode = clipboard.incremental and 'inc' or 'single'
  return string.format(' Clipboard (%d) [%s] ', #clipboard.entries, mode)
end

local function panel_geometry(explorer, n_lines)
  local tabline = 0
  if vim.o.showtabline == 2 then
    tabline = 1
  elseif vim.o.showtabline == 1 and #vim.api.nvim_list_tabpages() > 1 then
    tabline = 1
  end
  local has_statusline = vim.o.laststatus > 0
  local max_height = vim.o.lines - vim.o.cmdheight - (tabline == 1 and 1 or 0) - (has_statusline and 1 or 0) - 2
  max_height = math.max(1, max_height)

  local border = explorer.opts.windows.border == 'none' and 0 or 2
  local width = explorer.opts.windows and explorer.opts.windows.width_clipboard or 30
  width = math.max(1, math.min(width, vim.o.columns - border))
  local height = math.max(1, math.min(n_lines, max_height))
  local row = tabline
  local col = math.max(0, vim.o.columns - width - border)
  return { width = width, height = height, row = row, col = col }
end

M.refresh_panel = function(explorer)
  if explorer == nil then return end
  local clipboard = ensure(explorer)
  local panel = clipboard.panel or {}
  if panel.buf == nil or not vim.api.nvim_buf_is_valid(panel.buf) then return end
  if #clipboard.entries == 0 then
    close_panel_impl(explorer)
    return
  end

  local show_icons = explorer.opts.content.icons ~= false
  local window_ok = panel.win ~= nil and vim.api.nvim_win_is_valid(panel.win)
  if window_ok then
    vim.wo[panel.win].signcolumn = show_icons and 'yes:1' or 'no'
    vim.wo[panel.win].statuscolumn = show_icons and '%s' or ''
  end

  local geometry = panel_geometry(explorer, #clipboard.entries)
  local text_width = geometry.width - (show_icons and 2 or 0)
  if window_ok then
    local info = vim.fn.getwininfo(panel.win)[1]
    if info ~= nil then text_width = geometry.width - info.textoff end
  end
  text_width = math.max(1, text_width)

  vim.bo[panel.buf].modifiable = true
  local lines = panel_lines(explorer, text_width)
  vim.api.nvim_buf_set_lines(panel.buf, 0, -1, false, lines)
  vim.bo[panel.buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(panel.buf, ns_panel, 0, -1)
  for index, entry in ipairs(clipboard.entries) do
    local hl = entry.op == 'cut' and 'FilessClipboardCut' or 'FilessClipboardCopy'
    local opts = {
      line_hl_group = hl,
      priority = 10,
    }
    if show_icons then
      local icon, icon_hl = icons.get(entry.name, entry.is_dir, false, entry.is_link)
      if icon ~= nil and icon ~= '' then
        opts.sign_text = icon
        opts.sign_hl_group = icon_hl or 'FilessFileIcon'
      end
    end
    pcall(vim.api.nvim_buf_set_extmark, panel.buf, ns_panel, index - 1, 0, opts)
  end
  if window_ok then
    local config = vim.api.nvim_win_get_config(panel.win)
    config.title = { { panel_statusline(explorer), 'FilessTitle' } }
    config.row, config.col = geometry.row, geometry.col
    config.width, config.height = geometry.width, geometry.height
    config.border = explorer.opts.windows.border
    pcall(vim.api.nvim_win_set_config, panel.win, config)
  end
end

close_panel_impl = function(explorer)
  local clipboard = ensure(explorer)
  local panel = clipboard.panel
  if panel == nil then return end
  local was_focused = panel.win ~= nil and vim.api.nvim_win_is_valid(panel.win) and vim.api.nvim_get_current_win() == panel.win
  if panel.win ~= nil and vim.api.nvim_win_is_valid(panel.win) then pcall(vim.api.nvim_win_close, panel.win, true) end
  if panel.buf ~= nil and vim.api.nvim_buf_is_valid(panel.buf) then pcall(vim.api.nvim_buf_delete, panel.buf, { force = true }) end
  if was_focused and panel.prev_win ~= nil and vim.api.nvim_win_is_valid(panel.prev_win) then
    pcall(vim.api.nvim_set_current_win, panel.prev_win)
  end
  clipboard.panel = {}
end

M.close_panel = function(explorer)
  if explorer == nil then return end
  close_panel_impl(explorer)
end

local function panel_remove(explorer)
  local clipboard = ensure(explorer)
  local panel = clipboard.panel
  if panel.buf == nil or not vim.api.nvim_buf_is_valid(panel.buf) then return end
  if panel.win == nil or not vim.api.nvim_win_is_valid(panel.win) then return end
  local lnum = vim.api.nvim_win_get_cursor(panel.win)[1]
  remove_entry_impl(explorer, lnum)
  M.refresh_panel(explorer)
  refresh_decor(explorer)
end

local function panel_clear(explorer)
  local clipboard = ensure(explorer)
  if #clipboard.entries == 0 then return end
  local choice = util.confirm('Clear filess clipboard?', '&Yes\n&No', 2)
  if choice ~= 1 then return end
  M.clear_all(explorer)
end

local function panel_is_open(explorer)
  local panel = ensure(explorer).panel
  return panel.win ~= nil and vim.api.nvim_win_is_valid(panel.win)
end

open_panel = function(explorer)
  local clipboard = ensure(explorer)
  if #clipboard.entries == 0 then return end
  if panel_is_open(explorer) then
    M.refresh_panel(explorer)
    return
  end

  local geometry = panel_geometry(explorer, #clipboard.entries)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(buf, string.format('filess-clipboard://%d', buf))
  vim.bo[buf].buftype = 'nofile'
  vim.bo[buf].bufhidden = 'wipe'
  vim.bo[buf].swapfile = false
  vim.bo[buf].buflisted = false
  vim.bo[buf].modifiable = true
  vim.bo[buf].filetype = 'filess-clipboard'
  local prev_win = vim.api.nvim_get_current_win()
  local show_icons = explorer.opts.content.icons ~= false
  local win = vim.api.nvim_open_win(buf, false, {
    relative = 'editor',
    row = geometry.row,
    col = geometry.col,
    width = geometry.width,
    height = geometry.height,
    style = 'minimal',
    border = explorer.opts.windows.border,
    title = { { panel_statusline(explorer), 'FilessTitle' } },
    title_pos = 'center',
    zindex = 40,
  })
  vim.wo[win].wrap = false
  vim.wo[win].signcolumn = show_icons and 'yes:1' or 'no'
  vim.wo[win].statuscolumn = show_icons and '%s' or ''
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].cursorline = true
  vim.wo[win].winhighlight = 'Normal:FilessNormal,FloatBorder:FilessBorder,FloatTitle:FilessTitle,SignColumn:FilessSignColumn'

  clipboard.panel = { win = win, buf = buf, prev_win = prev_win }

  local function map(lhs, fn, desc)
    vim.keymap.set('n', lhs, function() fn() end, { buffer = buf, silent = true, nowait = true, desc = desc })
  end
  map('q', function() close_panel_impl(explorer) end, 'filess: close clipboard')
  local toggle = explorer.opts.mappings and explorer.opts.mappings.toggle_clipboard
  if toggle ~= nil and toggle ~= '' then
    map(toggle, function() M.toggle_incremental(explorer) end, 'filess: toggle incremental clipboard')
  end
  local clear_key = explorer.opts.mappings and explorer.opts.mappings.clear_clipboard
  if clear_key ~= nil and clear_key ~= '' then
    map(clear_key, function() M.clear_all(explorer) end, 'filess: clear clipboard')
  end
  map('d', function() panel_remove(explorer) end, 'filess: remove clipboard entry')
  map('D', function() panel_clear(explorer) end, 'filess: clear clipboard')
  map('<Esc>', function() close_panel_impl(explorer) end, 'filess: close clipboard')

  M.refresh_panel(explorer)
end

M.toggle_panel = function(explorer)
  explorer = explorer or state.active()
  if explorer == nil then return end
  if panel_is_open(explorer) then
    close_panel_impl(explorer)
  else
    open_panel(explorer)
  end
end

M.auto_open_panel = function(explorer)
  if explorer == nil then return end
  local clipboard = ensure(explorer)
  if #clipboard.entries == 0 then
    close_panel_impl(explorer)
    return
  end
  if panel_is_open(explorer) then
    M.refresh_panel(explorer)
  else
    open_panel(explorer)
  end
end

return M
