-- Persist the explorer layout (open columns, focused column, cursor and
-- scroll positions) so `:Filess` can restore it after close or restart.
local state = require('filess.state')
local util = require('filess.util')

local M = {}

local VERSION = 1

local function clamp(value, min_value, max_value)
  return math.max(min_value, math.min(max_value, value))
end

local function enabled()
  local config = state.config
  if config == nil or config.options == nil then return true end
  return config.options.restore_session ~= false
end

M.path = function()
  return vim.fn.stdpath('state') .. '/filess/session.json'
end

local function read(path)
  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok or type(lines) ~= 'table' or #lines == 0 then return nil end

  local decoded
  ok, decoded = pcall(vim.json.decode, table.concat(lines, '\n'))
  if not ok or type(decoded) ~= 'table' then return nil end
  if decoded.version ~= VERSION then return nil end
  return decoded
end

local function write(path, text)
  local dir = vim.fs.dirname(path)
  if not pcall(vim.fn.mkdir, dir, 'p') then return false end

  -- Write and rename so a crash cannot leave a half-written state file.
  local tmp = path .. '.tmp'
  local written = vim.fn.writefile({ text }, tmp)
  if written ~= 0 then
    pcall(vim.fn.delete, tmp)
    return false
  end
  local renamed = vim.uv.fs_rename(tmp, path)
  if renamed == nil then
    pcall(vim.fn.delete, tmp)
    return false
  end
  return true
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
      table.insert(views, {
        path = path,
        lnum = lnum,
        col = col,
        topline = saved_view and saved_view.topline or nil,
        cursor_path = meta and meta.path or nil,
        cursor_name = meta and meta.name or nil,
      })
    end
  end

  local data = {
    version = VERSION,
    anchor = anchor,
    branch = branch,
    depth_focus = math.floor(clamp(tonumber(explorer.depth_focus) or 1, 1, #branch)),
    views = views,
    saved_at = os.time(),
  }

  local ok, encoded = pcall(vim.json.encode, data)
  if not ok then return false end
  return write(M.path(), encoded)
end

M.load = function()
  if not enabled() then return nil end
  local data = read(M.path())
  if data == nil then return nil end

  -- Drop columns that no longer form a chain of directories.
  local branch = valid_branch(data.branch)
  if #branch == 0 then return nil end

  local anchor = type(data.anchor) == 'string' and util.norm(data.anchor) or nil
  if anchor == nil or not util.is_dir(anchor) then anchor = branch[1] end

  local views = {}
  if type(data.views) == 'table' then
    for _, item in ipairs(data.views) do
      if type(item) == 'table' and type(item.path) == 'string' then
        views[util.norm(item.path)] = {
          lnum = tonumber(item.lnum) or 1,
          col = tonumber(item.col) or 0,
          topline = tonumber(item.topline),
          cursor_path = type(item.cursor_path) == 'string' and item.cursor_path or nil,
          cursor_name = type(item.cursor_name) == 'string' and item.cursor_name or nil,
        }
      end
    end
  end

  return {
    anchor = anchor,
    branch = branch,
    depth_focus = math.floor(clamp(tonumber(data.depth_focus) or 1, 1, #branch)),
    views = views,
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
