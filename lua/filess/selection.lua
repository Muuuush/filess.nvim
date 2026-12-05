local state = require('filess.state')

local M = {}

local function refresh(explorer)
  local ok, statuscolumn = pcall(require, 'filess.statuscolumn')
  if not ok then return end
  for _, view in pairs(explorer.views or {}) do
    statuscolumn.refresh(explorer, view)
  end
end

local function ensure(explorer)
  explorer.selection = explorer.selection or {}
  return explorer.selection
end

M.refresh = refresh

M.clear = function(explorer)
  if explorer == nil then return end
  local selection = ensure(explorer)
  if next(selection) == nil then return end
  for key in pairs(selection) do selection[key] = nil end
  explorer.selection_anchor = nil
  refresh(explorer)
end

M.set_only = function(explorer, meta)
  local selection = ensure(explorer)
  for key in pairs(selection) do selection[key] = nil end
  if meta ~= nil and meta.path_id ~= nil then selection[meta.path_id] = true end
  refresh(explorer)
end

M.toggle = function(explorer, meta)
  if meta == nil or meta.path_id == nil then return end
  local selection = ensure(explorer)
  if selection[meta.path_id] then
    selection[meta.path_id] = nil
  else
    selection[meta.path_id] = true
  end
  refresh(explorer)
end

M.add = function(explorer, meta)
  if meta == nil or meta.path_id == nil then return end
  ensure(explorer)[meta.path_id] = true
  refresh(explorer)
end

M.is_selected = function(explorer, path_id)
  if explorer == nil or path_id == nil then return false end
  local selection = explorer.selection or {}
  return selection[path_id] == true
end

M.range = function(explorer, view, from_lnum, to_lnum)
  if view == nil then return end
  if from_lnum > to_lnum then from_lnum, to_lnum = to_lnum, from_lnum end
  local selection = ensure(explorer)
  for lnum = from_lnum, to_lnum do
    local meta = view.meta[lnum]
    if meta ~= nil and meta.path_id ~= nil then selection[meta.path_id] = true end
  end
  refresh(explorer)
end

M.items = function(explorer)
  if explorer == nil then return {} end
  local view, lnum, meta = nil, nil, nil
  local ok, view_mod = pcall(require, 'filess.view')
  if ok then meta, view, lnum = view_mod.entry_at_cursor(explorer) end
  if meta == nil or meta.is_blank then return {} end

  local selection = explorer.selection or {}
  local use_selection = meta.path_id ~= nil and selection[meta.path_id] == true
  if not use_selection then
    local line = vim.api.nvim_buf_get_lines(view.buf, lnum - 1, lnum, false)[1]
    return { { view = view, lnum = lnum, meta = meta, line = line } }
  end

  local res = {}
  for _, candidate in pairs(explorer.views) do
    if view_mod.is_valid_buf(candidate.buf) then
      local lines = vim.api.nvim_buf_get_lines(candidate.buf, 0, -1, false)
      for index, candidate_meta in ipairs(candidate.meta) do
        if candidate_meta.path_id ~= nil and selection[candidate_meta.path_id] then
          table.insert(res, { view = candidate, lnum = index, meta = candidate_meta, line = lines[index] })
        end
      end
    end
  end
  table.sort(res, function(a, b) return a.view.path < b.view.path end)
  return res
end

M.visual_items = function(explorer, view, from_lnum, to_lnum)
  if view == nil then return {} end
  if from_lnum > to_lnum then from_lnum, to_lnum = to_lnum, from_lnum end
  local lines = vim.api.nvim_buf_get_lines(view.buf, from_lnum - 1, to_lnum, false)
  local res = {}
  for offset, line in ipairs(lines) do
    local lnum = from_lnum + offset - 1
    local meta = view.meta[lnum]
    if meta ~= nil and not meta.is_blank then
      table.insert(res, { view = view, lnum = lnum, meta = meta, line = line })
    end
  end
  return res
end

M.current_view_and_meta = function(explorer)
  local ok, view_mod = pcall(require, 'filess.view')
  if not ok then return nil, nil, nil end
  local meta, view, lnum = view_mod.entry_at_cursor(explorer)
  return view, meta, lnum
end

return M
