local M = {}

local is_windows = vim.fn.has('win32') == 1

M.is_windows = is_windows

-- Windows absolute paths use a drive letter (`C:/...`) or a UNC prefix
-- (`\\server\share`). A leading `/` is absolute on every platform.
local function is_absolute(path)
  if path == nil or path == '' then return false end
  local first = path:sub(1, 1)
  if first == '/' then return true end
  if is_windows and (first == '\\' or path:match('^%a:[/\\]') ~= nil) then return true end
  return false
end

M.is_absolute = is_absolute

M.notify = function(msg, level, title)
  vim.notify(msg, level or vim.log.levels.INFO, { title = title or 'filess' })
end

M.event = function(pattern, data)
  vim.api.nvim_exec_autocmds('User', { pattern = pattern, data = data or {} })
end

M.norm = function(path)
  if path == nil or path == '' then return path end
  path = vim.fs.normalize(path):gsub('\\', '/')
  -- Keep drive roots (`C:/`) intact instead of turning them into `C:`.
  if #path > 1 and path:sub(-1) == '/' and path:match('^%a:/$') == nil then
    path = path:gsub('/+$', '')
  end
  return path
end

M.abs = function(path, base)
  if path == nil or path == '' then return M.norm(base or vim.fn.getcwd()) end
  path = vim.fn.expand(path)
  if not is_absolute(path) then path = M.join(base or vim.fn.getcwd(), path) end
  return M.norm(path)
end

M.join = function(dir, name)
  if name == nil or name == '' then return M.norm(dir) end
  if is_absolute(name) then return M.norm(name) end
  if dir == nil or dir == '' then return M.norm(name) end
  dir = M.norm(dir)
  if dir:sub(-1) == '/' then return M.norm(dir .. name) end
  return M.norm(dir .. '/' .. name)
end

M.parent = function(path)
  return M.norm(vim.fs.dirname(path))
end

M.base = function(path)
  return vim.fs.basename(path)
end

M.is_under = function(parent, child)
  parent, child = M.norm(parent), M.norm(child)
  if parent == nil or child == nil or parent == child then return false end
  -- Windows paths are case-insensitive, so `C:/Users` contains `c:/users`.
  if is_windows then parent, child = parent:lower(), child:lower() end
  local prefix = parent:sub(-1) == '/' and parent or (parent .. '/')
  return child:sub(1, #prefix) == prefix
end

-- Project-relative display paths, shared by the system clipboard export and
-- the status window. Paths outside the project stay absolute.
M.project_root = function()
  local cwd = M.norm(vim.fn.getcwd())
  return M.norm(vim.fs.root(cwd, '.git') or cwd)
end

M.relative_path = function(path, root)
  path = M.norm(path)
  if path == nil then return nil end
  root = M.norm(root or M.project_root())
  if path == root then return '.' end
  if M.is_under(root, path) then
    local prefix = root:sub(-1) == '/' and root or (root .. '/')
    return path:sub(#prefix + 1)
  end
  return path
end

-- Keep the right side of the text (usually a file name) and mark the cut with
-- a leading ellipsis.
M.truncate_left = function(text, width)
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

M.exists = function(path)
  return vim.uv.fs_lstat(path) ~= nil
end

M.type = function(path)
  local stat = vim.uv.fs_lstat(path)
  if stat == nil then return nil, false end
  if stat.type ~= 'link' then return stat.type, false end
  local target = vim.uv.fs_stat(path)
  if target ~= nil then return target.type, true end
  return 'link', true
end

M.is_dir = function(path)
  local fs_type = M.type(path)
  return fs_type == 'directory'
end

M.default_sort = function(entries)
  local res = vim.deepcopy(entries)
  table.sort(res, function(a, b)
    local a_dir, b_dir = a.fs_type == 'directory', b.fs_type == 'directory'
    if a_dir ~= b_dir then return a_dir end
    local a_name, b_name = a.name:lower(), b.name:lower()
    if a_name == b_name then return a.name < b.name end
    return a_name < b_name
  end)
  return res
end

M.read_dir = function(path, opts)
  opts = opts or {}
  local scan, scan_err = vim.uv.fs_scandir(path)
  if scan == nil then return nil, scan_err end

  local entries = {}
  while true do
    local name, entry_type = vim.uv.fs_scandir_next(scan)
    if name == nil then break end
    local full = M.join(path, name)
    local fs_type, is_link = M.type(full)
    if fs_type == nil and entry_type ~= nil then fs_type, is_link = entry_type, false end
    local entry = { name = name, path = full, fs_type = fs_type, is_link = is_link }
    if opts.filter == nil or opts.filter(entry) then table.insert(entries, entry) end
  end

  entries = opts.sort and opts.sort(entries) or M.default_sort(entries)
  return entries
end

M.ends_with_slash = function(name)
  if name == nil or name == '' then return false end
  local last = name:sub(-1)
  return last == '/' or (is_windows and last == '\\')
end

M.strip_trailing_slash = function(name)
  if name == nil or name == '' then return name end
  local stripped = is_windows and name:gsub('[/\\]+$', '') or name:gsub('/+$', '')
  if stripped == '' then return name:sub(1, 1) end
  -- Strip `C:/` to `C:` would turn a drive root into a drive-relative path.
  if is_windows and stripped:match('^%a:$') ~= nil then return stripped .. '/' end
  return stripped
end

M.trim = function(str)
  return (str:gsub('^%s+', ''):gsub('%s+$', ''))
end

M.escape = function(path)
  return vim.fn.fnameescape(path)
end

M.confirm = function(msg, choices, default)
  return vim.fn.confirm(msg, choices, default or 1, 'Question')
end

return M
