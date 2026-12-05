local state = require('filess.state')
local util = require('filess.util')
local path_index = require('filess.path_index')
local fs = require('filess.fs')
local lsp = require('filess.lsp')

local M = {}

local function add_unique(list, seen, key, value)
  if seen[key] then return end
  seen[key] = true
  table.insert(list, value)
end

local function view_mod_is_valid(view)
  return view ~= nil and view.buf ~= nil and vim.api.nvim_buf_is_valid(view.buf)
end

M.compute = function(explorer)
  if explorer == nil then return {} end

  local ok_view, view_mod = pcall(require, 'filess.view')
  local create_list, raw_copy, delete_map = {}, {}, {}
  local seen_create, seen_copy = {}, {}
  local cut_source_dirs = {}
  local copy_target_actions = {}

  local ok_clipboard, clipboard_mod = pcall(require, 'filess.clipboard')
  local copy_targets, cut_entries = {}, {}
  if ok_clipboard and clipboard_mod.get_copy_targets ~= nil then
    copy_targets = clipboard_mod.get_copy_targets(explorer)
  end
  if ok_clipboard and clipboard_mod.get_cut_entries ~= nil then
    cut_entries = clipboard_mod.get_cut_entries(explorer)
  end

  -- Cuts are markers: the source line stays visible in its buffer. At sync a
  -- cut source behaves as removed, so a pasted target turns into a move and
  -- an unpasted cut turns into a deletion. Detached cuts remain pending even
  -- when they are no longer listed in the clipboard.
  for _, entry in ipairs(cut_entries) do
    if entry.op == 'cut' and entry.path ~= nil then
      delete_map[util.norm(entry.path)] = true
      if entry.path_id ~= nil and entry.source_dir ~= nil then
        cut_source_dirs[entry.path_id] = util.norm(entry.source_dir)
      end
    end
  end

  for dir_path, view in pairs(explorer.views) do
    if view.error == nil and view_mod_is_valid(view) then
      if ok_view then view_mod.refresh_meta(explorer, view) end
      local lines = vim.api.nvim_buf_get_lines(view.buf, 0, -1, false)
      local present = {}
      local norm_dir = util.norm(dir_path)

      for lnum, line in ipairs(lines) do
        local meta = view.meta[lnum]
        if meta == nil then
          meta = { path_id = nil, name = line, is_blank = util.trim(line) == '' }
        end
        local is_cut_source = meta.path_id ~= nil and cut_source_dirs[meta.path_id] == norm_dir
        local copy_target = meta.instance_id and copy_targets[meta.instance_id] or nil

        if copy_target ~= nil and not is_cut_source then
          local name_to = meta.name
          local to = util.join(dir_path, name_to)
          if util.ends_with_slash(name_to) then to = to .. '/' end
          if copy_target.source_path ~= nil and util.norm(copy_target.source_path) ~= util.norm(to) then
            table.insert(copy_target_actions, {
              action = 'copy',
              dir = dir_path,
              from = util.norm(copy_target.source_path),
              to = to,
              fs_type = copy_target.is_dir and 'directory' or 'file',
              copy_instance = meta.instance_id,
            })
          end
        elseif not meta.is_blank and not is_cut_source then
          local id, name = meta.path_id, meta.name
          local name_to = name
          local to = util.join(dir_path, name_to)
          if util.ends_with_slash(name_to) then to = to .. '/' end

          if id == nil then
            add_unique(create_list, seen_create, to, { action = 'create', dir = dir_path, to = to })
          else
            local from = meta.path or path_index.get(id)
            if from == nil then
              add_unique(create_list, seen_create, to, { action = 'create', dir = dir_path, to = to })
            elseif util.norm(from) ~= util.norm(to) or (util.ends_with_slash(name_to) and util.type(from) == 'file') then
              -- The entry's old path is not "present" at its old location.
              -- This lets the deletion pass below turn the diff into a move/rename.
              table.insert(raw_copy, { from = from, to = to, dir = dir_path, name = name_to })
            else
              present[id] = true
            end
          end
        end
      end

      for id in pairs(view.snapshot_ids or {}) do
        if not present[id] then
          local path = path_index.get(id)
          if path ~= nil then delete_map[path] = true end
        end
      end
    end
  end

  local move, rename, copy = {}, {}, {}
  local seen_move_from, seen_move_to = {}, {}

  for _, diff in ipairs(raw_copy) do
    local from, to = util.norm(diff.from), util.norm(diff.to)
    local from_type = util.type(from)
    local to_is_dir = util.ends_with_slash(diff.name)
    local same_place = from == to

    -- Appending `/` to an existing file means "delete file, create directory".
    if from_type == 'file' and to_is_dir and same_place then
      delete_map[from] = true
      add_unique(create_list, seen_create, to, { action = 'create', dir = diff.dir, to = to .. '/' })
    elseif not same_place then
      if delete_map[from] then
        delete_map[from] = nil
        local action = util.parent(from) == util.parent(to) and 'rename' or 'move'
        local list = action == 'rename' and rename or move
        local key = from .. '\0' .. to
        if not seen_move_from[from] and not seen_move_to[key] then
          seen_move_from[from] = true
          seen_move_to[key] = true
          table.insert(list, { action = action, dir = diff.dir, from = from, to = to, fs_type = from_type })
        end
      else
        local key = from .. '\0' .. to
        if not seen_copy[key] then
          seen_copy[key] = true
          table.insert(copy, { action = 'copy', dir = diff.dir, from = from, to = to, fs_type = from_type })
        end
      end
    end
  end

  for _, action in ipairs(copy_target_actions) do
    table.insert(copy, action)
  end

  -- A copy must run before a move/rename that consumes its source.
  local before_moves, kept_copy = {}, {}
  for _, action in ipairs(copy) do
    local source_moves = false
    for _, candidate in ipairs(move) do
      if candidate.from == action.from or util.is_under(candidate.from, action.from) then
        source_moves = true
        break
      end
    end
    if not source_moves then
      for _, candidate in ipairs(rename) do
        if candidate.from == action.from or util.is_under(candidate.from, action.from) then
          source_moves = true
          break
        end
      end
    end
    table.insert(source_moves and before_moves or kept_copy, action)
  end
  copy = kept_copy

  -- A deleted directory already removes its descendants. Deduplicate so a
  -- child line deleted in another column does not produce a second failing
  -- delete action.
  local delete_paths = {}
  for path in pairs(delete_map) do table.insert(delete_paths, path) end
  table.sort(delete_paths, function(a, b) return #a < #b end)
  local kept_deletes = {}
  for _, path in ipairs(delete_paths) do
    local covered = false
    for _, parent in ipairs(kept_deletes) do
      if util.is_under(parent, path) then covered = true; break end
    end
    if not covered then table.insert(kept_deletes, path) end
  end

  local delete = {}
  for _, path in ipairs(kept_deletes) do
    table.insert(delete, { action = 'delete', from = path, to = nil, fs_type = util.type(path) })
  end
  table.sort(delete, function(a, b) return a.from < b.from end)
  table.sort(create_list, function(a, b) return #a.to < #b.to end)

  -- Actions which touch a path that is going to be deleted must run before
  -- those deletes (for example moving an entry out of a removed directory).
  local before_delete, after_delete = {}, {}
  for _, list in ipairs({ move, rename, copy, create_list }) do
    for _, diff in ipairs(list) do
      local affected = false
      for _, del in ipairs(delete) do
        -- Actions reading a deleted path must run first. Actions that target
        -- that exact freed path (create/rename into it) must run after.
        if diff.from ~= nil and (del.from == diff.from or util.is_under(del.from, diff.from)) then
          affected = true
          break
        end
        if diff.to ~= nil and util.is_under(del.from, diff.to) then
          affected = true
          break
        end
      end
      table.insert(affected and before_delete or after_delete, diff)
    end
  end

  local res = {}
  vim.list_extend(res, before_moves)
  vim.list_extend(res, before_delete)
  vim.list_extend(res, delete)
  vim.list_extend(res, after_delete)
  return res
end

-- Line highlights for the explorer gutter/statuscolumn and directory preview.
-- Copy/move targets share the green target highlight; copy and move sources
-- use separate blue-background highlights. A cut which will be deleted uses
-- the delete color.
M.pending_line_highlights = function(explorer)
  local target, source = {}, {}
  for _, action in ipairs(M.compute(explorer)) do
    local from = action.from and util.norm(action.from) or nil
    local to = action.to and util.norm(action.to) or nil
    if action.action == 'create' then
      if to ~= nil then target[to] = 'FilessStatusCreate' end
    elseif action.action == 'delete' then
      if from ~= nil then source[from] = 'FilessStatusDelete' end
    elseif action.action == 'copy' then
      if to ~= nil then target[to] = 'FilessPendingTarget' end
      if from ~= nil then source[from] = 'FilessPendingCopySource' end
    elseif action.action == 'move' then
      if to ~= nil then target[to] = 'FilessPendingTarget' end
      if from ~= nil then source[from] = 'FilessPendingMoveSource' end
    elseif action.action == 'rename' then
      if to ~= nil then target[to] = 'FilessStatusChange' end
    end
  end
  return { source = source, target = target }
end

local function action_line(action, permanent)
  local action_name = action.action:upper()
  if action.action == 'delete' then
    return string.format('%s %s%s', action_name, action.from, permanent and ' (permanent)' or ' (to trash)')
  elseif action.action == 'create' then
    return string.format('%s %s', action_name, action.to)
  elseif action.action == 'copy' then
    return string.format('COPY %s => %s', action.from, action.to)
  else
    return string.format('%s %s => %s', action_name, action.from, action.to)
  end
end

local function confirm_actions(explorer, actions)
  local permanent = explorer.opts.options.permanent_delete
  local lines = {}
  local limit = 30
  for index, action in ipairs(actions) do
    if index > limit then
      table.insert(lines, string.format('... and %d more', #actions - limit))
      break
    end
    table.insert(lines, action_line(action, permanent))
  end
  local msg = 'filess: apply these file system actions?\n\n' .. table.concat(lines, '\n')
  local choice = util.confirm(msg, '&Yes\n&No\n&Cancel', 1)
  return choice
end

local function refresh_without_applying(explorer)
  local ok, explorer_mod = pcall(require, 'filess.explorer')
  if ok then explorer_mod.refresh(explorer, { force = true }) end
  local ok_clipboard, clipboard = pcall(require, 'filess.clipboard')
  if ok_clipboard then
    clipboard.reconcile(explorer)
    clipboard.clear_cut(explorer)
  end
end

local function rebase_action_path(path, from, to)
  if path == nil then return nil end
  if path == from then return to end
  if util.is_under(from, path) then return to .. path:sub(#from + 1) end
  return path
end

local function adjust_later_actions(actions, start_index, from, to)
  for index = start_index, #actions do
    local action = actions[index]
    action.from = rebase_action_path(action.from, from, to)
    action.to = rebase_action_path(action.to, from, to)
  end
end

local function apply_actions(explorer, actions)
  local results = {}
  local permanent = explorer.opts.options.permanent_delete
  for index, action in ipairs(actions) do
    local call_ok, ok, err = pcall(function()
      if action.action == 'create' then return fs.create(action.to) end
      if action.action == 'copy' then return fs.copy(action.from, action.to) end
      if action.action == 'move' or action.action == 'rename' then return fs.move(action.from, action.to) end
      if action.action == 'delete' then return fs.delete(action.from, permanent) end
      return false, 'unknown action'
    end)
    if not call_ok then
      ok, err = false, ok
    end
    results[index] = { ok = ok == true, err = err }
    if results[index].ok then
      local event_name = action.action:sub(1, 1):upper() .. action.action:sub(2)
      local to = action.to
      if action.action == 'create' and to ~= nil then to = util.strip_trailing_slash(to) end
      util.event('FilessAction' .. event_name, { action = action.action, from = action.from, to = to })
    end
    if results[index].ok and (action.action == 'move' or action.action == 'rename') then
      adjust_later_actions(actions, index + 1, action.from, action.to)
    end
  end
  return results
end

local function summarize(actions, results)
  local counts, failures = {}, {}
  for index, action in ipairs(actions) do
    if results[index] and results[index].ok then
      counts[action.action] = (counts[action.action] or 0) + 1
    else
      table.insert(failures, { action = action, err = results[index] and results[index].err or 'unknown' })
    end
  end

  local parts = {}
  for _, key in ipairs({ 'create', 'rename', 'move', 'copy', 'delete' }) do
    if counts[key] then table.insert(parts, string.format('%s %d', key, counts[key])) end
  end

  if #failures > 0 then
    local first = failures[1]
    local what = first.action.from or first.action.to or ''
    util.notify(string.format('filess: %d action(s) failed. First: %s (%s)', #failures, what,
      tostring(first.err or 'error')), vim.log.levels.ERROR)
  elseif #parts > 0 then
    util.notify('filess: ' .. table.concat(parts, ', '))
  end
end

M.synchronize = function(explorer)
  explorer = explorer or state.active()
  if explorer == nil then
    util.notify('No active filess explorer', vim.log.levels.WARN)
    return false
  end

  local clipboard_ok, clipboard = pcall(require, 'filess.clipboard')
  if clipboard_ok then clipboard.reconcile(explorer) end

  local actions = M.compute(explorer)
  if #actions == 0 then
    local ok, explorer_mod = pcall(require, 'filess.explorer')
    if ok then explorer_mod.refresh(explorer, { force = true }) end
    return true
  end

  local has_delete = false
  for _, action in ipairs(actions) do
    if action.action == 'delete' then has_delete = true; break end
  end

  local should_confirm = explorer.opts.options.confirm_delete_only and has_delete
    or not explorer.opts.options.confirm_delete_only
  if should_confirm then
    local choice = confirm_actions(explorer, actions)
    if choice == 2 then
      refresh_without_applying(explorer)
      util.notify('filess: synchronization cancelled, changes discarded', vim.log.levels.WARN)
      return false
    end
    if choice ~= 1 then return false end
  end

  local timeout = explorer.opts.options.lsp_timeout or 0
  if timeout > 0 then lsp.will(actions, timeout) end
  local results = apply_actions(explorer, actions)
  if timeout > 0 then lsp.did(actions, results, timeout) end

  local ok_explorer, explorer_mod = pcall(require, 'filess.explorer')
  if ok_explorer then explorer_mod.after_sync(explorer, actions, results) end
  local still_open = state.get_explorer(explorer.tabpage) == explorer
  if ok_explorer and still_open then explorer_mod.refresh(explorer, { force = true }) end

  if still_open and clipboard_ok then
    clipboard.reconcile(explorer)
    clipboard.clear_cut(explorer)
  end

  local ok_selection, selection = pcall(require, 'filess.selection')
  if ok_selection and still_open then selection.clear(explorer) end

  summarize(actions, results)
  return true
end

return M
