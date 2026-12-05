local util = require('filess.util')
local path_index = require('filess.path_index')

local M = {}

local function strip_slash(path)
  return util.strip_trailing_slash(util.norm(path))
end

local function ensure_parent(path)
  local parent = util.parent(path)
  if parent ~= nil then vim.fn.mkdir(parent, 'p') end
end

local function copy_path(from, to)
  local lstat = vim.uv.fs_lstat(from)
  if lstat == nil then return false end

  if lstat.type == 'link' then
    local target = vim.uv.fs_readlink(from)
    if target == nil then return false end
    local ok, err = vim.uv.fs_symlink(target, to)
    return ok ~= nil, err
  end

  if lstat.type == 'directory' then
    -- Read before creating `to` to allow copying a directory inside itself.
    local entries = util.read_dir(from)
    if entries == nil then return false end
    local ok = vim.fn.mkdir(to) == 1
    if not ok and not util.is_dir(to) then return false end
    for _, entry in ipairs(entries) do
      local child_ok = copy_path(entry.path, util.join(to, entry.name))
      if not child_ok then return false end
    end
    return true
  end

  if lstat.type == 'file' then
    local ok, err = vim.uv.fs_copyfile(from, to)
    return ok ~= nil, err
  end

  return false, 'unsupported file type'
end

M.create = function(raw_path)
  local is_dir = util.ends_with_slash(raw_path)
  local path = strip_slash(raw_path)
  if util.exists(path) then return false, 'target exists' end
  ensure_parent(path)
  local ok
  if is_dir then
    ok = vim.fn.mkdir(path) == 1 or util.is_dir(path)
  else
    ok = vim.fn.writefile({}, path) == 0
  end
  return ok
end

M.copy = function(from, to)
  from, to = util.norm(from), strip_slash(to)
  if util.exists(to) then return false, 'target exists' end
  if util.is_dir(from) and util.is_under(from, to) then return false, 'cannot copy directory into itself' end
  ensure_parent(to)
  local ok, err = copy_path(from, to)
  return ok, err
end

M.delete = function(path, permanent)
  path = util.norm(path)
  if not util.exists(path) then return false, 'missing source' end
  local ok
  if permanent then
    ok = vim.fn.delete(path, 'rf') == 0
  else
    ok = M.trash(path)
  end
  return ok
end

M.trash = function(path)
  local base = vim.fs.basename(path)
  local dir = util.norm(vim.fn.stdpath('data') .. '/filess/trash')
  vim.fn.mkdir(dir, 'p')
  local stamp = os.date('%Y%m%d-%H%M%S')
  local target = util.join(dir, stamp .. '-' .. base)
  local counter = 1
  while util.exists(target) do
    target = util.join(dir, stamp .. '-' .. counter .. '-' .. base)
    counter = counter + 1
  end
  local ok, err = vim.uv.fs_rename(path, target)
  if ok ~= nil then return true end
  if err == 'EXDEV' then
    if not copy_path(path, target) then return false end
    return vim.fn.delete(path, 'rf') == 0
  end
  return false
end

M.rename_loaded_buffers = function(from, to)
  from, to = util.norm(from), util.norm(to)
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].buftype == '' then
      local name = vim.api.nvim_buf_get_name(buf)
      if name ~= '' then
        name = util.norm(name)
        local new_name
        if name == from then
          new_name = to
        elseif util.is_under(from, name) then
          new_name = to .. name:sub(#from + 1)
        end
        if new_name ~= nil then pcall(vim.api.nvim_buf_set_name, buf, new_name) end
      end
    end
  end
end

M.update_cwd = function(from, to)
  from, to = util.norm(from), util.norm(to)
  local cwd = util.norm(vim.fn.getcwd())
  if cwd == from then
    pcall(vim.fn.chdir, to)
  elseif util.is_under(from, cwd) then
    pcall(vim.fn.chdir, to .. cwd:sub(#from + 1))
  end
end

M.move = function(from, to)
  from, to = util.norm(from), strip_slash(to)
  if util.exists(to) then return false, 'target exists' end
  ensure_parent(to)

  local ok, _, err = vim.uv.fs_rename(from, to)
  if ok == nil and err == 'EXDEV' then
    if not copy_path(from, to) then return false, 'cross-device copy failed' end
    ok = vim.fn.delete(from, 'rf') == 0
    if not ok then pcall(vim.fn.delete, to, 'rf') end
  end
  if ok == nil then return false, err end

  path_index.rebase(from, to)
  M.rename_loaded_buffers(from, to)
  M.update_cwd(from, to)
  return true
end

M.rename = M.move

return M
