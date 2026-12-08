-- Keep the last explorer layout for reopening within this Neovim session.
-- Nothing is written to disk, so quitting Neovim starts fresh.
local state = require('filess.state')
local util = require('filess.util')

local M = {}

local snapshot = nil

local function clamp(value, min_value, max_value)
  return math.max(min_value, math.min(max_value, value))
end

local function enabled()
  local config = state.config
  if config == nil or config.options == nil then return true end
  return config.options.restore_session ~= false
end

local function valid_branch(branch)
  local res = {}
  if type(branch) ~= 'table' then return res end
  for _, path in ipairs(branch) do
    if type(path) ~= 'string' then break end
    local norm = util.norm(path)
    if not util.is_dir(norm) then break end
    if #res > 0 and util.parent(norm) ~= res[#res] then break end
    table.insert(res, norm)
  end
  return res
end

M.clear = function()
  snapshot = nil
end

M.save = function(explorer)
  if explorer == nil or not enabled() then return false end
  if not vim.api.nvim_tabpage_is_valid(explorer.tabpage) then return false end

  local branch = valid_branch(explorer.branch)
  if #branch == 0 then return false end

  local anchor = util.norm(explorer.anchor)
  if anchor == nil or not util.is_dir(anchor) then anchor = branch[1] end

  local views = {}
  for depth, path in ipairs(branch) do
    local view = explorer.views and explorer.views[path]
    if view ~= nil and view.buf ~= nil and vim.api.nvim_buf_is_valid(view.buf) then
      local win = explorer.win_by_depth and explorer.win_by_depth[depth]
      local saved_view
      if win ~= nil and vim.api.nvim_win_is_valid(win) then
        saved_view = vim.api.nvim_win_call(win, function() return vim.fn.winsaveview() end)
      end

      local lnum = saved_view and saved_view.lnum or (view.cursor and view.cursor[1]) or 1
      local col = saved_view and saved_view.col or (view.cursor and view.cursor[2]) or 0
      local meta = view.meta and view.meta[lnum]
      views[path] = {
        lnum = lnum,
        col = col,
        topline = saved_view and saved_view.topline or nil,
        cursor_path = meta and meta.path or nil,
        cursor_name = meta and meta.name or nil,
      }
    end
  end

  snapshot = {
    -- The layout belongs to the working directory the explorer was opened
    -- from; `:cd` afterwards must not bring the old anchor back.
    cwd = explorer.cwd or util.norm(vim.fn.getcwd()),
    anchor = anchor,
    branch = branch,
    depth_focus = math.floor(clamp(tonumber(explorer.depth_focus) or 1, 1, #branch)),
    views = views,
  }
  return true
end

M.load = function()
  if not enabled() or snapshot == nil then return nil end
  if snapshot.cwd ~= util.norm(vim.fn.getcwd()) then return nil end

  -- Drop columns that no longer form a chain of directories.
  local branch = valid_branch(snapshot.branch)
  if #branch == 0 then return nil end

  local anchor = snapshot.anchor
  if type(anchor) ~= 'string' or not util.is_dir(anchor) then anchor = branch[1] end

  return {
    anchor = anchor,
    branch = branch,
    depth_focus = math.floor(clamp(tonumber(snapshot.depth_focus) or 1, 1, #branch)),
    views = snapshot.views or {},
  }
end

local function cursor_for(view, saved_view)
  local lnum, by_path = saved_view.lnum, false
  local meta_list = view.meta or {}

  if saved_view.cursor_path ~= nil then
    local target = util.norm(saved_view.cursor_path)
    for index, meta in ipairs(meta_list) do
      if meta.path ~= nil and util.norm(meta.path) == target then
        lnum, by_path = index, true
        break
      end
    end
  end
  if not by_path and saved_view.cursor_name ~= nil then
    for index, meta in ipairs(meta_list) do
      if meta.name == saved_view.cursor_name then lnum = index; break end
    end
  end

  local line_count = math.max(1, vim.api.nvim_buf_line_count(view.buf))
  lnum = clamp(math.floor(lnum), 1, line_count)
  local line = vim.api.nvim_buf_get_lines(view.buf, lnum - 1, lnum, false)[1] or ''
  local col = clamp(math.floor(saved_view.col), 0, math.max(0, #line - 1))
  return lnum, col
end

local function restore_topline(win, lnum, topline)
  if topline == nil then return end
  local height = vim.api.nvim_win_get_height(win)
  local line_count = vim.api.nvim_buf_line_count(vim.api.nvim_win_get_buf(win))
  local max_topline = math.max(1, line_count - height + 1)
  topline = clamp(math.floor(topline), 1, max_topline)
  if lnum < topline then topline = lnum end
  if lnum > topline + height - 1 then topline = clamp(lnum - height + 1, 1, max_topline) end
  pcall(vim.api.nvim_win_call, win, function() vim.fn.winrestview({ topline = topline }) end)
end

M.apply = function(explorer, saved)
  if explorer == nil or saved == nil then return end

  -- Resolve cursors against the refreshed listings before touching windows.
  local cursors = {}
  for path, saved_view in pairs(saved.views) do
    local view = explorer.views and explorer.views[path]
    if view ~= nil and view.buf ~= nil and vim.api.nvim_buf_is_valid(view.buf) then
      local lnum, col = cursor_for(view, saved_view)
      cursors[path] = { lnum, col }
      view.cursor = { lnum, col }
    end
  end

  for depth, win in pairs(explorer.win_by_depth or {}) do
    if vim.api.nvim_win_is_valid(win) then
      local path = explorer.branch[depth]
      local cursor = path and cursors[util.norm(path)]
      if cursor ~= nil then
        pcall(vim.api.nvim_win_set_cursor, win, cursor)
        restore_topline(win, cursor[1], saved.views[util.norm(path)].topline)
      end
    end
  end
end

return M
