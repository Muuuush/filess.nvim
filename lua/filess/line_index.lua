-- Hidden per-line identity stored as extmarks. The buffer text contains only
-- file names; this keeps editing, mouse positioning, and conceal behavior out
-- of the metadata.
--
-- Range extmarks invalidate when their whole line is deleted, which gives a
-- reliable deletion. Replacing the whole line also invalidates the mark, so
-- an on_lines hook restores the old identity to the first new line of a
-- replacement. That keeps `ciw`/`cc` renames working while a line deletion
-- still means a deleted file.
local M = {}

local ns = vim.api.nvim_create_namespace('filess_line_index')
local next_instance = 0
local instance_path = {}
local instance_rows = {}
local attached = {}

local function alloc(path_id)
  next_instance = next_instance + 1
  instance_path[next_instance] = path_id
  return next_instance
end

local function line_marks(buf, lnum)
  return vim.api.nvim_buf_get_extmarks(buf, ns, { lnum - 1, 0 }, { lnum - 1, -1 }, { details = true })
end

local function valid_mark(mark)
  return mark[4] == nil or mark[4].invalid ~= true
end

local function remember(buf, instance, lnum)
  instance_rows[buf] = instance_rows[buf] or {}
  instance_rows[buf][instance] = lnum
end

local function rebuild_rows(buf)
  local rows = {}
  local marks = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })
  for _, mark in ipairs(marks) do
    if valid_mark(mark) then rows[mark[1]] = mark[2] + 1 end
  end
  instance_rows[buf] = rows
end

local function create_mark(buf, lnum, path_id)
  local instance = alloc(path_id)
  vim.api.nvim_buf_set_extmark(buf, ns, lnum - 1, 0, {
    id = instance,
    end_col = -1,
    end_right_gravity = true,
    invalidate = true,
    strict = false,
    undo_restore = true,
    right_gravity = true,
  })
  remember(buf, instance, lnum)
  return instance
end

local function on_lines(_, buf, _, first, last, new_last)
  if buf == nil or not vim.api.nvim_buf_is_valid(buf) then return end
  local old_rows = instance_rows[buf] or {}

  -- A replacement is reported as last > first with new_last > 0. Extmarks
  -- invalidated by it collect one past the first new line. Recover the
  -- identity that belonged to the first old line of the replaced block.
  if last > first and new_last > 0 then
    -- set_text() that replaces the entire line leaves the invalid mark on the
    -- same row; set_lines() leaves it one past the inserted block. Check both.
    local marker_rows = { first }
    if first + new_last ~= first then table.insert(marker_rows, first + new_last) end
    local candidate
    for _, marker_row in ipairs(marker_rows) do
      local marks = vim.api.nvim_buf_get_extmarks(buf, ns, { marker_row, 0 }, { marker_row, -1 }, { details = true })
      for _, mark in ipairs(marks) do
        if mark[4] ~= nil and mark[4].invalid == true and old_rows[mark[1]] == first + 1 then
          candidate = mark[1]
          break
        end
      end
      if candidate ~= nil then break end
    end
    if candidate ~= nil and first < vim.api.nvim_buf_line_count(buf) then
      local path_id = instance_path[candidate]
      pcall(vim.api.nvim_buf_del_extmark, buf, ns, candidate)
      if path_id ~= nil then create_mark(buf, first + 1, path_id) end
    end
  end

  rebuild_rows(buf)
end

M.ensure_attached = function(buf)
  if buf == nil or not vim.api.nvim_buf_is_valid(buf) or attached[buf] then return end
  attached[buf] = true
  instance_rows[buf] = instance_rows[buf] or {}
  vim.api.nvim_buf_attach(buf, false, {
    on_lines = on_lines,
    on_detach = function(_, detached_buf)
      attached[detached_buf] = nil
      instance_rows[detached_buf] = nil
    end,
  })
end

M.attach = function(buf, lnum, path_id)
  if buf == nil or not vim.api.nvim_buf_is_valid(buf) or path_id == nil then return nil end
  M.ensure_attached(buf)
  return create_mark(buf, lnum, path_id)
end

M.get = function(buf, lnum)
  if buf == nil or not vim.api.nvim_buf_is_valid(buf) then return nil, nil end
  for _, mark in ipairs(line_marks(buf, lnum)) do
    if valid_mark(mark) then
      local instance = mark[1]
      remember(buf, instance, lnum)
      return instance, instance_path[instance]
    end
  end
  return nil, nil
end

M.get_instance = function(buf, instance)
  if buf == nil or instance == nil or not vim.api.nvim_buf_is_valid(buf) then return nil, nil end
  local ok, pos = pcall(vim.api.nvim_buf_get_extmark_by_id, buf, ns, instance, { details = true })
  if not ok or pos == nil or pos[1] == nil then return nil, nil end
  if pos[3] ~= nil and pos[3].invalid == true then return nil, nil end
  local lnum = pos[1] + 1
  remember(buf, instance, lnum)
  return lnum, instance_path[instance]
end

M.path = function(instance)
  if instance == nil then return nil end
  return instance_path[instance]
end

M.clear_buffer = function(buf)
  if buf == nil or not vim.api.nvim_buf_is_valid(buf) then return end
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {})) do
    instance_path[mark[1]] = nil
  end
  pcall(vim.api.nvim_buf_clear_namespace, buf, ns, 0, -1)
  instance_rows[buf] = {}
end

M.clear_line = function(buf, lnum)
  if buf == nil or not vim.api.nvim_buf_is_valid(buf) then return end
  for _, mark in ipairs(line_marks(buf, lnum)) do
    instance_path[mark[1]] = nil
    pcall(vim.api.nvim_buf_del_extmark, buf, ns, mark[1])
  end
  rebuild_rows(buf)
end

M.reset = function()
  next_instance = 0
  instance_path = {}
  instance_rows = {}
  attached = {}
end

return M
