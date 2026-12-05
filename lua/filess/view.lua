local state = require('filess.state')
local path_index = require('filess.path_index')
local util = require('filess.util')
local icons = require('filess.icons')

local M = {}

local function is_valid_buf(buf)
  return buf ~= nil and vim.api.nvim_buf_is_valid(buf)
end

M.name_offset = function(line)
  if line == nil then return 0 end
  local prefix = line:match('^/%d+/')
  return prefix ~= nil and #prefix or 0
end

-- Keep the cursor out of the concealed `/id` prefix. Without this, `ciw` and
-- similar word motions can edit the path id and turn a rename into a
-- delete+create pair.
M.tweak_cursor = function(win)
  win = win or vim.api.nvim_get_current_win()
  if win == nil or not vim.api.nvim_win_is_valid(win) then return nil end
  local buf = vim.api.nvim_win_get_buf(win)
  if not is_valid_buf(buf) then return nil end
  local cursor = vim.api.nvim_win_get_cursor(win)
  local line = vim.api.nvim_buf_get_lines(buf, cursor[1] - 1, cursor[1], false)[1]
  local offset = M.name_offset(line)
  if offset > 0 and cursor[2] < offset then
    local col = math.min(offset, math.max(0, #line - 1))
    pcall(vim.api.nvim_win_set_cursor, win, { cursor[1], col })
    return { cursor[1], col }
  end
  return cursor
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
  local id, name = util.parse_line(line)
  local path = id and path_index.get(id) or nil
  local fs_type, is_link = nil, false
  if path ~= nil then fs_type, is_link = util.type(path) end

  local is_blank = util.trim(name) == ''
  local is_dir = fs_type == 'directory' or (fs_type == nil and util.ends_with_slash(name))
  local is_open = path ~= nil and branch[util.norm(path)] ~= nil
  local icon, icon_hl = icons.get(name, is_dir, is_open, is_link)
  if explorer.opts ~= nil and explorer.opts.content ~= nil and explorer.opts.content.icons == false then
    icon, icon_hl = nil, nil
  end

  return {
    lnum = lnum,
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
    view.meta = {}
    M.decorate(explorer, view)
    util.event('FilessBufferUpdate', { buf_id = view.buf, win_id = vim.fn.bufwinid(view.buf) })
    return
  end

  entries = entries
  local ids, lines = {}, {}
  for _, entry in ipairs(entries) do
    local id = path_index.add(entry.path)
    ids[id] = true
    table.insert(lines, util.format_line(id, entry.name))
  end

  set_lines(view, lines)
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
    local line = lines[lnum] or ''
    local col = math.min(M.name_offset(line), math.max(0, #line - 1))
    local win = vim.fn.bufwinid(view.buf)
    if win ~= -1 then pcall(vim.api.nvim_win_set_cursor, win, { lnum, col }) end
    view.cursor = { lnum, col }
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
  M.decorate(explorer, view)
  local ok = pcall(require, 'filess.explorer')
  if ok then
    require('filess.explorer').update_window_titles(explorer)
    require('filess.explorer').update_window_heights(explorer, view.path)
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
  vim.api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI', 'InsertLeave' }, {
    group = group,
    buffer = buf,
    callback = function()
      if view.pending_edit then return end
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
  return view
end

M.get_entry = function(buf, lnum)
  local data = state.view(buf)
  if data == nil or data.view.meta == nil then return nil end
  return data.view.meta[lnum]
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

M.insert_line = function(explorer, view, line, is_dir)
  if not is_valid_buf(view.buf) then return nil end
  local lines = vim.api.nvim_buf_get_lines(view.buf, 0, -1, false)
  local _, name = util.parse_line(line)
  local target = #lines + 1
  for i, candidate in ipairs(lines) do
    local _, cname = util.parse_line(candidate)
    local c_meta = view.meta[i]
    local c_is_dir = c_meta and c_meta.is_dir or util.ends_with_slash(cname)
    if is_dir and not c_is_dir then
      target = i; break
    elseif not is_dir and c_is_dir then
      -- Directories sort first; keep looking.
    elseif cname:lower() > name:lower() then
      target = i; break
    end
  end
  vim.api.nvim_buf_set_lines(view.buf, target - 1, target - 1, false, { line })
  view.edited = true
  M.refresh_meta(explorer, view)
  M.decorate(explorer, view)
  require('filess.explorer').update_window_titles(explorer)
  require('filess.explorer').update_window_heights(explorer, view.path)
  return target
end

M.delete_lines = function(explorer, view, lnums)
  if not is_valid_buf(view.buf) or #lnums == 0 then return end
  table.sort(lnums, function(a, b) return a > b end)
  for _, lnum in ipairs(lnums) do
    if lnum >= 1 and lnum <= vim.api.nvim_buf_line_count(view.buf) then
      vim.api.nvim_buf_set_lines(view.buf, lnum - 1, lnum, false, {})
    end
  end
  view.edited = true
  M.refresh_meta(explorer, view)
  M.decorate(explorer, view)
  require('filess.explorer').update_window_titles(explorer)
  require('filess.explorer').update_window_heights(explorer, view.path)
end

M.mark_synced = function(explorer, view)
  view.edited = false
  sync_tick(view)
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
