local M = {}

M.notify = function(msg, level, title)
  vim.notify(msg, level or vim.log.levels.INFO, { title = title or 'filess' })
end

M.event = function(pattern, data)
  vim.api.nvim_exec_autocmds('User', { pattern = pattern, data = data or {} })
end

M.norm = function(path)
  if path == nil or path == '' then return path end
  path = vim.fs.normalize(path):gsub('\\', '/')
  if #path > 1 then path = path:gsub('/+$', '') end
  return path
end

M.abs = function(path, base)
  if path == nil or path == '' then return M.norm(base or vim.fn.getcwd()) end
  path = vim.fn.expand(path)
  if path:sub(1, 1) ~= '/' then path = (base or vim.fn.getcwd()) .. '/' .. path end
  return M.norm(path)
end

M.join = function(dir, name)
  if name == nil or name == '' then return M.norm(dir) end
  if name:sub(1, 1) == '/' then return M.norm(name) end
  if dir == '/' then return M.norm('/' .. name) end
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
  local prefix = parent == '/' and '/' or (parent .. '/')
  return child:sub(1, #prefix) == prefix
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

M.is_file = function(path)
  local fs_type = M.type(path)
  return fs_type == 'file'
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

M.parse_line = function(line)
  local id, name = line:match('^/(%d+)/(.*)$')
  if id ~= nil then return tonumber(id), name end
  return nil, line
end

M.format_line = function(id, name)
  return '/' .. tostring(id) .. '/' .. name
end

M.ends_with_slash = function(name)
  return name ~= nil and name:sub(-1) == '/'
end

M.strip_trailing_slash = function(name)
  if name == nil or name == '' then return name end
  return (name:gsub('/+$', ''))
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

M.sleep = function(ms)
  vim.wait(ms or 1, function() return false end)
end

M.basename_no_slash = function(name)
  local res = M.strip_trailing_slash(name)
  return res or name
end

return M
