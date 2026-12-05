-- Global path index shared by every filess buffer in this Neovim session.
-- A directory line stores `/id` followed by the entry name. Keeping the id in
-- the buffer text is what makes native yank/paste between directory buffers
-- work as copy/move detection later.
local util = require('filess.util')

local M = {}

local id_to_path = {}
local path_to_id = {}
local next_id = 0

local function normalized(path)
  return util.norm(path)
end

M.add = function(path)
  path = normalized(path)
  if path == nil then return nil end
  local existing = path_to_id[path]
  if existing ~= nil then return existing end

  next_id = next_id + 1
  id_to_path[next_id] = path
  path_to_id[path] = next_id
  return next_id
end

M.get = function(id)
  if id == nil then return nil end
  return id_to_path[id]
end

M.get_id = function(path)
  path = normalized(path)
  if path == nil then return nil end
  return path_to_id[path]
end

-- Update a single path. Used after a file/directory rename or move.
M.replace = function(from, to)
  from, to = normalized(from), normalized(to)
  local id = path_to_id[from]
  if id == nil then return nil end

  path_to_id[from] = nil
  id_to_path[id] = to
  path_to_id[to] = id
  return id
end

-- Rebase a moved/renamed directory subtree. This is stricter than mini.files'
-- path-index handling and keeps clipboard entries pointing at valid paths even
-- when an ancestor directory is moved.
M.rebase = function(from, to)
  from, to = normalized(from), normalized(to)
  if from == nil or to == nil then return end

  local moves = {}
  for path, id in pairs(path_to_id) do
    if path == from then
      table.insert(moves, { path = path, id = id, new_path = to })
    elseif util.is_under(from, path) then
      table.insert(moves, { path = path, id = id, new_path = to .. path:sub(#from + 1) })
    end
  end

  for _, move in ipairs(moves) do
    path_to_id[move.path] = nil
    id_to_path[move.id] = move.new_path
    path_to_id[move.new_path] = move.id
  end
end

M.remove = function(path)
  path = normalized(path)
  local id = path_to_id[path]
  if id == nil then return end
  path_to_id[path] = nil
  id_to_path[id] = nil
end

-- Test/debug helpers.
M.dump = function()
  return { id_to_path = vim.deepcopy(id_to_path), path_to_id = vim.deepcopy(path_to_id) }
end

M.reset = function()
  id_to_path, path_to_id, next_id = {}, {}, 0
end

return M
