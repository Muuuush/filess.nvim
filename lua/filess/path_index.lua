-- Global path index shared by every filess buffer in this Neovim session.
-- Per-line extmarks in `filess.line_index` point at these stable path ids;
-- the buffer text itself contains only the file name.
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

return M
