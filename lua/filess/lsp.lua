local util = require('filess.util')

local M = {}

local function uri(path)
  return vim.uri_from_fname(path)
end

local function clients_for(full_method)
  if vim.lsp == nil or vim.lsp.get_clients == nil then return {} end
  local ok, clients = pcall(vim.lsp.get_clients, { method = full_method })
  if not ok then return {} end
  return clients or {}
end

local function fs_type_of(action)
  if action.action == 'create' and util.ends_with_slash(action.to) then return 'folder' end
  if action.fs_type == 'directory' then return 'folder' end
  return 'file'
end

local function file_for(action, operation)
  local fs_type = fs_type_of(action)
  local res = { fs_type = fs_type }
  if operation == 'Create' and (action.action == 'create' or action.action == 'copy') then
    res.uri = uri(util.strip_trailing_slash(action.to or ''))
  elseif operation == 'Delete' and action.action == 'delete' then
    res.uri = uri(action.from)
  elseif operation == 'Rename' and (action.action == 'rename' or action.action == 'move') then
    res.oldUri = uri(action.from)
    res.newUri = uri(action.to)
  end
  if res.uri == nil and res.oldUri == nil then return nil end
  return res
end

local function make_filter(scheme, ref_fs_type, glob, ignore_case)
  local adjust_case = ignore_case and vim.fn.tolower or function(x) return x end
  local ok, glob_lpeg = pcall(vim.glob.to_lpeg, adjust_case(glob) or '**')
  if not ok then return function() return true end end
  return function(file)
    local file_uri = file.uri or file.oldUri
    if file_uri == nil then return false end
    if scheme ~= nil and file_uri:sub(1, #scheme + 1) ~= scheme .. ':' then return false end
    if ref_fs_type ~= nil and ref_fs_type ~= file.fs_type then return false end
    local fname = adjust_case(vim.uri_to_fname(file_uri))
    return glob_lpeg:match(fname) ~= nil
  end
end

local function filters_for(client, method)
  local caps = client.server_capabilities or {}
  local workspace = caps.workspace or {}
  local operations = workspace.fileOperations or {}
  local data = operations[method]
  if data == nil or data.filters == nil then return {} end

  local filters = {}
  for _, config in ipairs(data.filters) do
    local pattern = config.pattern or {}
    local options = type(pattern.options) == 'table' and pattern.options or {}
    table.insert(filters, make_filter(config.scheme, pattern.matches, pattern.glob or '**', options.ignoreCase))
  end
  return filters
end

local function passes_filters(filters, file)
  if #filters == 0 then return true end
  for _, filter in ipairs(filters) do
    if filter(file) then return true end
  end
  return false
end

local function send_client(client, method, files, timeout)
  local full_method = 'workspace/' .. method .. 'Files'
  local filters = filters_for(client, method)
  local params_files = {}
  for _, file in ipairs(files) do
    if passes_filters(filters, file) then
      table.insert(params_files, { uri = file.uri, oldUri = file.oldUri, newUri = file.newUri })
    end
  end
  if #params_files == 0 then return end

  if method:sub(1, 3) == 'did' then
    pcall(function() client:notify(full_method, { files = params_files }) end)
    return
  end

  if vim.fn.has('nvim-0.11') == 0 then return end
  local ok, response = pcall(function() return client:request_sync(full_method, { files = params_files }, timeout) end)
  if not ok or response == nil then return end
  local result = response.result
  if result ~= nil then
    pcall(vim.lsp.util.apply_workspace_edit, result, client.offset_encoding)
  end
end

local function run(method, operation, actions, results, timeout)
  local files = {}
  local is_will = method:sub(1, 4) == 'will'
  local needs_free_target = is_will and operation ~= 'Delete'

  for index, action in ipairs(actions) do
    if results == nil or (results[index] ~= nil and results[index].ok) then
      local file = file_for(action, operation)
      if file ~= nil then
        local target = action.to and util.strip_trailing_slash(action.to) or nil
        if not needs_free_target or target == nil or vim.uv.fs_lstat(target) == nil then
          table.insert(files, file)
        end
      end
    end
  end
  if #files == 0 then return end

  local full_method = 'workspace/' .. method .. 'Files'
  for _, client in ipairs(clients_for(full_method)) do
    send_client(client, method, files, timeout)
  end
end

M.will = function(actions, timeout)
  run('willCreate', 'Create', actions, nil, timeout)
  run('willDelete', 'Delete', actions, nil, timeout)
  run('willRename', 'Rename', actions, nil, timeout)
end

M.did = function(actions, results, timeout)
  run('didCreate', 'Create', actions, results, timeout)
  run('didDelete', 'Delete', actions, results, timeout)
  run('didRename', 'Rename', actions, results, timeout)
end

return M
