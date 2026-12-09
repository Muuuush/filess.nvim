local state = require('filess.state')
local path_index = require('filess.path_index')
local util = require('filess.util')
local icons = require('filess.icons')
local line_index = require('filess.line_index')

local M = {}

local function is_valid_buf(buf)
  return buf ~= nil and vim.api.nvim_buf_is_valid(buf)
end

local function sync_tick(view)
  if not is_valid_buf(view.buf) then return end
  view.synced_tick = vim.api.nvim_buf_get_changedtick(view.buf)
end

local function set_lines(view, lines)
  view.updating = true
  local undolevels = vim.bo[view.buf].undolevels
  vim.bo[view.buf].undolevels = -1
  vim.api.nvim_buf_set_lines(view.buf, 0, -1, false, lines)
  vim.bo[view.buf].undolevels = undolevels
  view.updating = false
  sync_tick(view)
end

local function branch_lookup(explorer)
  local res = {}
  for depth, path in ipairs(explorer.branch) do res[util.norm(path)] = depth end
  return res
end

local function infer_meta(explorer, view, lnum, line, branch)
  local instance_id, id = line_index.get(view.buf, lnum)
  local path = id and path_index.get(id) or nil
  local fs_type, is_link = nil, false
  if path ~= nil then fs_type, is_link = util.type(path) end

  local name = line
  local is_blank = util.trim(name) == ''
  local is_dir = fs_type == 'directory' or (fs_type == nil and util.ends_with_slash(name))
  local is_open = path ~= nil and branch[util.norm(path)] ~= nil
  local icon, icon_hl = icons.get(name, is_dir, is_open, is_link)
  if explorer.opts ~= nil and explorer.opts.content ~= nil and explorer.opts.content.icons == false then
    icon, icon_hl = nil, nil
  end

  return {
    lnum = lnum,
    instance_id = instance_id,
    path_id = id,
    path = path,
    name = name,
    is_blank = is_blank,
    is_new = id == nil and not is_blank,
    fs_type = fs_type,
    is_dir = is_dir,
    is_link = is_link,
    is_open = is_open,
    icon = icon,
    icon_hl = icon_hl,
  }
end

M.refresh_meta = function(explorer, view)
  if not is_valid_buf(view.buf) then return end
  local lines = vim.api.nvim_buf_get_lines(view.buf, 0, -1, false)
  local branch = branch_lookup(explorer)
  local meta = {}
  for lnum, line in ipairs(lines) do
    meta[lnum] = infer_meta(explorer, view, lnum, line, branch)
  end
  view.meta = meta
end

M.decorate = function(explorer, view)
  local ok, statuscolumn = pcall(require, 'filess.statuscolumn')
  if ok then statuscolumn.refresh(explorer, view) end
  local ok_decor, decor = pcall(require, 'filess.decor')
  if ok_decor then decor.refresh(explorer, view) end
end

M.refresh = function(explorer, view, opts)
  if not is_valid_buf(view.buf) then return end
  opts = opts or {}
  local config = explorer.opts or state.config
  local filter = config.content.filter
  local sorter = config.content.sort
  local entries, err = util.read_dir(view.path, { filter = filter, sort = sorter })

  local old_cursor_id, old_cursor_name
  local old_win = vim.fn.bufwinid(view.buf)
  local cursor = old_win ~= -1 and vim.api.nvim_win_get_cursor(old_win) or view.cursor
  if cursor ~= nil and view.meta ~= nil then
    local old = view.meta[cursor[1]]
    if old ~= nil then
      old_cursor_id, old_cursor_name = old.path_id, old.name
    end
  end

  if entries == nil then
    local error_message = err or 'cannot read directory'
    if view.error ~= error_message then
      util.notify('Cannot read ' .. view.path .. ': ' .. tostring(error_message), vim.log.levels.WARN)
    end
    view.error = error_message
    view.snapshot_ids = {}
    set_lines(view, {})
    line_index.clear_buffer(view.buf)
    view.meta = {}
    M.decorate(explorer, view)
    util.event('FilessBufferUpdate', { buf_id = view.buf, win_id = vim.fn.bufwinid(view.buf) })
    return
  end

  local ids, lines, line_ids = {}, {}, {}
  for _, entry in ipairs(entries) do
    local id = path_index.add(entry.path)
    ids[id] = true
    table.insert(lines, entry.name)
    table.insert(line_ids, id)
  end

  set_lines(view, lines)
  line_index.clear_buffer(view.buf)
  for index, id in ipairs(line_ids) do line_index.attach(view.buf, index, id) end
  view.snapshot_ids = ids
  view.entries = entries
  view.error = nil
  view.edited = false
  view.loaded = true
  M.refresh_meta(explorer, view)

  -- Restore cursor by path id/name when possible.
  if not opts.keep_cursor then
    local target_lnum
    if old_cursor_id ~= nil then
      for lnum, meta in ipairs(view.meta) do
        if meta.path_id == old_cursor_id then target_lnum = lnum; break end
      end
    end
    if target_lnum == nil and old_cursor_name ~= nil then
      for lnum, meta in ipairs(view.meta) do
        if meta.name == old_cursor_name then target_lnum = lnum; break end
      end
    end
    local lnum = math.max(1, math.min(target_lnum or 1, math.max(1, #lines)))
    local win = vim.fn.bufwinid(view.buf)
    if win ~= -1 then pcall(vim.api.nvim_win_set_cursor, win, { lnum, 0 }) end
    view.cursor = { lnum, 0 }
  end

  M.decorate(explorer, view)
  util.event('FilessBufferUpdate', { buf_id = view.buf, win_id = vim.fn.bufwinid(view.buf) })
end

M.on_edit = function(explorer, view)
  if not is_valid_buf(view.buf) or view.updating then return end
  local tick = vim.api.nvim_buf_get_changedtick(view.buf)
  if view.synced_tick == tick then return end
  view.edited = true
  M.refresh_meta(explorer, view)
  -- Undo can restore a hidden cut source or remove a pasted target; keep the
  -- pending clipboard state in sync with the visible lines.
  local ok_clipboard, clipboard = pcall(require, 'filess.clipboard')
  if ok_clipboard then clipboard.on_view_edited(explorer, view) end
  M.decorate(explorer, view)
  local ok, explorer_mod = pcall(require, 'filess.explorer')
  if ok then
    explorer_mod.update_window_titles(explorer)
    explorer_mod.update_window_heights(explorer, view.path)
  end
end

M.ensure = function(explorer, path)
  path = util.norm(path)
  local view = explorer.views[path]
  if view ~= nil and is_valid_buf(view.buf) then return view end
  if view ~= nil then
    if view.buf ~= nil then state.unregister_view(view.buf) end
    explorer.views[path] = nil
  end

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(buf, string.format('filess://%d/%s', buf, path))
  vim.bo[buf].buftype = 'nofile'
  vim.bo[buf].bufhidden = 'hide'
  vim.bo[buf].swapfile = false
  vim.bo[buf].buflisted = false
  vim.bo[buf].modifiable = true
  vim.bo[buf].filetype = 'filess'
  vim.b[buf].filess_path = path

  view = {
    path = path,
    buf = buf,
    meta = {},
    snapshot_ids = {},
    edited = false,
    loaded = false,
    updating = false,
    cursor = { 1, 0 },
  }
  explorer.views[path] = view
  state.register_view(buf, explorer, view)

  local group = vim.api.nvim_create_augroup('FilessView' .. buf, { clear = true })
  -- Buffer attach fires for every change, including undo and API edits, unlike
  -- TextChanged which is skipped for undo of programmatic line removals.
  vim.api.nvim_buf_attach(buf, false, {
    on_lines = function()
      if not is_valid_buf(buf) or view.pending_edit then return end
      view.pending_edit = true
      vim.schedule(function()
        view.pending_edit = false
        if is_valid_buf(buf) then M.on_edit(explorer, view) end
      end)
    end,
  })
  vim.api.nvim_create_autocmd('BufWipeout', {
    group = group,
    buffer = buf,
    callback = function()
      state.unregister_view(buf)
      if explorer.views[path] and explorer.views[path].buf == buf then explorer.views[path] = nil end
    end,
  })

  local ok_keymap, keymap = pcall(require, 'filess.keymap')
  if ok_keymap then keymap.setup_buffer(buf, explorer) end

  local ok, mouse = pcall(require, 'filess.mouse')
  if ok then mouse.setup_buffer(buf, explorer) end

  util.event('FilessBufferCreate', { buf_id = buf, win_id = vim.fn.bufwinid(buf) })
  M.refresh(explorer, view)
  local ok_git, git = pcall(require, 'filess.git')
  if ok_git then git.ensure(explorer, path) end
  return view
end

M.entry_at_cursor = function(explorer)
  local view = explorer and explorer.views[explorer.branch[explorer.depth_focus]]
  if view == nil or not is_valid_buf(view.buf) then return nil end
  local win = explorer.win_by_depth and explorer.win_by_depth[explorer.depth_focus]
  if win == nil or not vim.api.nvim_win_is_valid(win) then return nil end
  local lnum = vim.api.nvim_win_get_cursor(win)[1]
  return view.meta[lnum], view, lnum
end

M.find_line_by_path_id = function(view, path_id)
  if view == nil or view.meta == nil then return nil end
  for lnum, meta in ipairs(view.meta) do
    if meta.path_id == path_id then return lnum end
  end
  return nil
end

M.insert_line = function(explorer, view, line, is_dir, path_id)
  if not is_valid_buf(view.buf) then return nil end
  local lines = vim.api.nvim_buf_get_lines(view.buf, 0, -1, false)
  local name = line
  local target
  if #lines == 0 or (#lines == 1 and util.trim(lines[1]) == '') then
    -- Replace the empty-directory placeholder instead of leaving a blank row.
    target = 1
    vim.api.nvim_buf_set_lines(view.buf, 0, -1, false, { line })
  else
    target = #lines + 1
    for i, candidate in ipairs(lines) do
      local c_meta = view.meta[i]
      local c_is_dir = c_meta and c_meta.is_dir or util.ends_with_slash(candidate)
      if is_dir and not c_is_dir then
        target = i; break
      elseif not is_dir and c_is_dir then
        -- Directories sort first; keep looking.
      elseif candidate:lower() > name:lower() then
        target = i; break
      end
    end
    vim.api.nvim_buf_set_lines(view.buf, target - 1, target - 1, false, { line })
  end
  if path_id ~= nil then line_index.attach(view.buf, target, path_id) end
  view.edited = true
  M.refresh_meta(explorer, view)
  M.decorate(explorer, view)
  require('filess.explorer').update_window_titles(explorer)
  require('filess.explorer').update_window_heights(explorer, view.path)
  return target
end

M.delete_lines = function(explorer, view, lnums, opts)
  if not is_valid_buf(view.buf) or #lnums == 0 then return end
  opts = opts or {}
  table.sort(lnums, function(a, b) return a > b end)
  local function remove_line(lnum)
    if lnum >= 1 and lnum <= vim.api.nvim_buf_line_count(view.buf) then
      vim.api.nvim_buf_set_lines(view.buf, lnum - 1, lnum, false, {})
    end
  end
  for index, lnum in ipairs(lnums) do
    if opts.join_undo then
      -- Join separate deletions into one undo block (e.g. a multi-line cut).
      vim.api.nvim_buf_call(view.buf, function()
        if index > 1 then pcall(vim.cmd, 'undojoin') end
        remove_line(lnum)
      end)
    else
      remove_line(lnum)
    end
  end
  view.edited = true
  M.refresh_meta(explorer, view)
  M.decorate(explorer, view)
  require('filess.explorer').update_window_titles(explorer)
  require('filess.explorer').update_window_heights(explorer, view.path)
end

M.cleanup = function(explorer)
  for _, view in pairs(explorer.views) do
    if view.buf ~= nil then state.unregister_view(view.buf) end
    if is_valid_buf(view.buf) then pcall(vim.api.nvim_buf_delete, view.buf, { force = true }) end
  end
  explorer.views = {}
end

M.is_valid_buf = is_valid_buf

return M
