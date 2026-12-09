local state = require('filess.state')
local util = require('filess.util')
local view_mod = require('filess.view')
local line_index = require('filess.line_index')

local M = {}

-- Forward declarations for helpers used by the entry management functions.
local remove_entry_impl
local clear_entries_impl

local function ensure(explorer)
  explorer.clipboard = explorer.clipboard or {}
  explorer.clipboard.entries = explorer.clipboard.entries or {}
  -- Cuts that were removed from the clipboard stay here while their pending
  -- move/delete still exists. This keeps clipboard replacement independent
  -- from the pending file-system changes.
  explorer.clipboard.pending_cuts = explorer.clipboard.pending_cuts or {}
  explorer.clipboard.copy_targets = explorer.clipboard.copy_targets or {}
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

local function find_pending_cut(explorer, path_id)
  local clipboard = ensure(explorer)
  for index, entry in ipairs(clipboard.pending_cuts) do
    if entry.path_id == path_id then return entry, index end
  end
  return nil, nil
end

local function detach_cut(clipboard, entry)
  if entry.op ~= 'cut' then return end
  for _, candidate in ipairs(clipboard.pending_cuts) do
    if candidate == entry then return end
  end
  table.insert(clipboard.pending_cuts, entry)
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
    local existing = find_entry(explorer, meta.path_id, op == 'cut' and 'cut' or nil)
    if existing == nil then
      local pending_cut, pending_index
      if op == 'cut' then pending_cut, pending_index = find_pending_cut(explorer, meta.path_id) end
      if pending_cut ~= nil then
        -- Re-cut a file whose pending cut was detached from the clipboard.
        -- Reuse the entry so an already pasted target stays a move.
        table.remove(clipboard.pending_cuts, pending_index)
        pending_cut.path = meta.path
        pending_cut.name = meta.name
        pending_cut.is_dir = meta.is_dir
        pending_cut.is_link = meta.is_link
        pending_cut.line = item.line
        pending_cut.source_buf = item.view.buf
        pending_cut.source_dir = item.view.path
        pending_cut.source_instance = meta.instance_id
        pending_cut.batch = batch
        table.insert(clipboard.entries, pending_cut)
        added = added + 1
      else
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
          source_instance = meta.instance_id,
          batch = batch,
        }
        if op == 'cut' then entry.pasted = false end
        table.insert(clipboard.entries, entry)
        added = added + 1
      end
    end
  end
  if added > 0 then clipboard.batch_seq = batch end
  return added
end

local function notify_empty(what)
  util.notify('filess: nothing to ' .. what, vim.log.levels.WARN)
end

local function refresh_status(explorer)
  local ok, status = pcall(require, 'filess.status')
  if ok then status.refresh(explorer) end
end

local function hide_cut_sources(explorer, items)
  local by_view = {}
  for _, item in ipairs(items) do
    local entry = find_entry(explorer, item.meta.path_id, 'cut')
    if entry ~= nil and item.view ~= nil and item.lnum ~= nil then
      by_view[item.view] = by_view[item.view] or {}
      table.insert(by_view[item.view], item.lnum)
    end
  end
  for view, lnums in pairs(by_view) do
    if #lnums > 0 and view_mod.is_valid_buf(view.buf) then
      -- Hiding a cut is an undoable edit. Start a fresh undo block so `u`
      -- restores exactly this cut; the clipboard state then follows in
      -- on_view_edited().
      pcall(vim.api.nvim_buf_call, view.buf, function()
        vim.cmd('let &undolevels = &undolevels')
      end)
      local ok, err = pcall(view_mod.delete_lines, explorer, view, lnums, { join_undo = true })
      if not ok then
        util.notify('filess: cannot hide cut source: ' .. tostring(err), vim.log.levels.WARN)
      end
    end
  end
end

local function sync_system_clipboard(items)
  if vim.fn.has('clipboard') == 0 then return end
  local path_index = require('filess.path_index')
  local root = util.project_root()
  local paths, seen = {}, {}
  for _, item in ipairs(items) do
    local path = item.meta.path_id and path_index.get(item.meta.path_id)
    if path ~= nil and util.exists(path) and not seen[path] then
      table.insert(paths, util.relative_path(path, root))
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
  hide_cut_sources(explorer, items)
  selection.clear(explorer)
  local explorer_mod = require('filess.explorer')
  explorer_mod.update_window_titles(explorer)
  explorer_mod.update_preview(explorer)
  refresh_status(explorer)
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
  refresh_status(explorer)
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
  hide_cut_sources(explorer, items)
  refresh_status(explorer)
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
  refresh_status(explorer)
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

  local lines, line_paths, inserted_cuts, inserted_copies, returned_cuts = {}, {}, {}, {}, {}
  for _, entry in ipairs(clipboard.entries) do
    if entry.op == 'copy' then
      table.insert(lines, entry.line)
      table.insert(line_paths, entry.path_id)
      table.insert(inserted_cuts, false)
      table.insert(inserted_copies, entry)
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
        table.insert(inserted_copies, false)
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
    refresh_status(explorer)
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
    local copy_entry = inserted_copies[index]
    if copy_entry and instance ~= nil then
      clipboard.copy_targets[instance] = {
        source_path = copy_entry.path,
        is_dir = copy_entry.is_dir,
        view = view,
      }
    end
  end

  restore_returned_sources()

  view.edited = true
  view_mod.refresh_meta(explorer, view)
  view_mod.decorate(explorer, view)
  require('filess.explorer').update_window_titles(explorer)
  require('filess.explorer').update_window_heights(explorer, view.path)
  require('filess.explorer').update_preview(explorer)
  refresh_status(explorer)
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
    -- Removing a cut from the clipboard only forgets the clipboard item. Its
    -- move/delete remains pending until the user reverts the pending action.
    detach_cut(clipboard, entry)
  end
  table.remove(clipboard.entries, index)
  return true
end

clear_entries_impl = function(explorer)
  local clipboard = ensure(explorer)
  for index = #clipboard.entries, 1, -1 do
    remove_entry_impl(explorer, index)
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
      remove_entry_impl(explorer, index)
    end
  end
end

local function reconcile_entries(explorer, entries)
  local path_index = require('filess.path_index')
  local changed = false
  for index = #entries, 1, -1 do
    local entry = entries[index]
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
  return changed
end

M.reconcile = function(explorer)
  if explorer == nil then return end
  local clipboard = ensure(explorer)
  local changed = reconcile_entries(explorer, clipboard.entries)
  if reconcile_entries(explorer, clipboard.pending_cuts) then changed = true end
  if changed then
    refresh_status(explorer)
    refresh_decor(explorer)
  end
end

-- Called after an explorer buffer edit and its meta refresh. Undoing a cut
-- restores its hidden source line, which cancels the pending cut. Undoing a
-- pasted target line makes the cut available for another paste.
M.on_view_edited = function(explorer, view)
  explorer = explorer or state.active()
  if explorer == nil or view == nil or not view_mod.is_valid_buf(view.buf) then return false end
  local clipboard = ensure(explorer)
  local changed = false

  local function reconcile(list)
    for index = #list, 1, -1 do
      local entry = list[index]
      if entry.op == 'cut' then
        if entry.source_buf == view.buf and entry.path_id ~= nil then
          -- Compare the line instance, not just the path id: a pasted copy can
          -- leave another visible line with the same path id.
          local restored = false
          for _, candidate in ipairs(view.meta) do
            if candidate.path_id == entry.path_id
              and (entry.source_instance == nil or candidate.instance_id == entry.source_instance) then
              restored = true
              break
            end
          end
          if restored then
            table.remove(list, index)
            changed = true
          end
        end
        if entry.pasted and entry.target_buf == view.buf then
          local row = entry.target_instance and line_index.get_instance(view.buf, entry.target_instance) or nil
          local meta = row ~= nil and view.meta[row] or nil
          local present = meta ~= nil and meta.path_id == entry.path_id
          if not present then
            -- A whole-line replacement (rename) keeps the path id on a new
            -- instance; accept it when the id occurs exactly once.
            local matches = {}
            for lnum, candidate in ipairs(view.meta) do
              if candidate.path_id == entry.path_id then matches[lnum] = candidate.instance_id end
            end
            local count = 0
            for _ in pairs(matches) do count = count + 1 end
            if count == 1 then
              for _, instance in pairs(matches) do entry.target_instance = instance end
              present = true
            end
          end
          if not present then
            entry.pasted, entry.target_buf, entry.target_dir, entry.target_instance = false, nil, nil, nil
            changed = true
          end
        end
      end
    end
  end

  reconcile(clipboard.entries)
  reconcile(clipboard.pending_cuts)
  if changed then
    refresh_status(explorer)
    refresh_decor(explorer)
  end
  return changed
end

M.clear_cut = function(explorer)
  if explorer == nil then return end
  local clipboard = ensure(explorer)
  for index = #clipboard.entries, 1, -1 do
    if clipboard.entries[index].op == 'cut' then table.remove(clipboard.entries, index) end
  end
  for index = #clipboard.pending_cuts, 1, -1 do table.remove(clipboard.pending_cuts, index) end
  refresh_status(explorer)
  refresh_decor(explorer)
end

M.clear_pending = function(explorer)
  if explorer == nil then return end
  local clipboard = ensure(explorer)
  for index = #clipboard.entries, 1, -1 do
    if clipboard.entries[index].op == 'cut' then table.remove(clipboard.entries, index) end
  end
  clipboard.pending_cuts = {}
  clipboard.copy_targets = {}
  refresh_status(explorer)
  refresh_decor(explorer)
end

M.get_cut_entries = function(explorer)
  local res = {}
  if explorer == nil then return res end
  local clipboard = ensure(explorer)
  for _, entry in ipairs(clipboard.entries) do
    if entry.op == 'cut' then table.insert(res, entry) end
  end
  vim.list_extend(res, clipboard.pending_cuts)
  return res
end

M.cancel_cut = function(explorer, path)
  explorer = explorer or state.active()
  if explorer == nil or path == nil then return false end
  local clipboard = ensure(explorer)
  local target = util.norm(path)
  local lists = { clipboard.entries, clipboard.pending_cuts }
  for _, list in ipairs(lists) do
    for index = #list, 1, -1 do
      local entry = list[index]
      if entry.op == 'cut' and entry.path ~= nil and util.norm(entry.path) == target then
        if not restore_source(explorer, entry) then
          util.notify('filess: cannot restore source line for ' .. tostring(entry.path), vim.log.levels.WARN)
        end
        remove_target_line(explorer, entry)
        table.remove(list, index)
        refresh_status(explorer)
        refresh_decor(explorer)
        return true
      end
    end
  end
  return false
end

M.remove_entry = function(explorer, index)
  explorer = explorer or state.active()
  if explorer == nil then return false end
  local ok = remove_entry_impl(explorer, index)
  refresh_status(explorer)
  refresh_decor(explorer)
  return ok
end

M.clear_all = function(explorer)
  explorer = explorer or state.active()
  if explorer == nil then return false end
  local clipboard = ensure(explorer)
  if #clipboard.entries == 0 then
    refresh_status(explorer)
    return false
  end
  clear_entries_impl(explorer)
  refresh_status(explorer)
  refresh_decor(explorer)
  util.notify('filess: clipboard cleared')
  return true
end

M.toggle_incremental = function(explorer)
  explorer = explorer or state.active()
  if explorer == nil then return end
  local clipboard = ensure(explorer)
  clipboard.incremental = not clipboard.incremental
  if not clipboard.incremental then trim_to_latest_batch(explorer) end
  refresh_status(explorer)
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

local function prune_copy_targets(explorer)
  local clipboard = ensure(explorer)
  for instance, target in pairs(clipboard.copy_targets) do
    local view = target.view
    local keep = view ~= nil and view_mod.is_valid_buf(view.buf)
      and explorer.views[view.path] == view
    if keep then
      keep = line_index.get_instance(view.buf, instance) ~= nil
    end
    if not keep then clipboard.copy_targets[instance] = nil end
  end
  return clipboard.copy_targets
end

M.get_copy_targets = function(explorer)
  if explorer == nil then return {} end
  return prune_copy_targets(explorer)
end

return M
