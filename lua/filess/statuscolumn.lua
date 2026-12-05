local state = require('filess.state')
local icons = require('filess.icons')
local util = require('filess.util')

local M = {}

local ns_sign = vim.api.nvim_create_namespace('filess_sign')
local ns_line = vim.api.nvim_create_namespace('filess_line')

local function clipboard_path_ids(explorer)
  local res = {}
  local clipboard = explorer.clipboard
  if clipboard == nil then return res end
  for _, entry in ipairs(clipboard.entries or {}) do
    if entry.path_id ~= nil then res[entry.path_id] = true end
  end
  return res
end

local function line_path(view, meta)
  if meta == nil or meta.name == nil then return nil end
  return util.norm(util.join(view.path, meta.name))
end

M.setup_window = function(win)
  vim.wo[win].signcolumn = 'yes:1'
  vim.wo[win].statuscolumn = '%@v:lua.FilessGutterClick@%s'
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].wrap = false
  vim.wo[win].foldenable = false
  vim.wo[win].cursorline = true
end

M.refresh = function(explorer, view)
  if view == nil or view.buf == nil or not vim.api.nvim_buf_is_valid(view.buf) then return end
  if view.meta == nil or next(view.meta) == nil then
    pcall(vim.api.nvim_buf_clear_namespace, view.buf, ns_sign, 0, -1)
    pcall(vim.api.nvim_buf_clear_namespace, view.buf, ns_line, 0, -1)
    return
  end

  local selected = explorer.selection or {}
  local clipboard_ids = clipboard_path_ids(explorer)
  local pending = { source = {}, target = {} }
  local ok_sync, sync = pcall(require, 'filess.sync')
  if ok_sync then
    local ok_pending, result = pcall(sync.pending_line_highlights, explorer)
    if ok_pending then pending = result end
  end
  -- sync.compute() refreshes view.meta for every view, so read it afterwards.
  local meta_by_line = view.meta or {}

  pcall(vim.api.nvim_buf_clear_namespace, view.buf, ns_sign, 0, -1)
  pcall(vim.api.nvim_buf_clear_namespace, view.buf, ns_line, 0, -1)

  local show_icons = not (explorer.opts ~= nil and explorer.opts.content ~= nil and explorer.opts.content.icons == false)
  for lnum, meta in ipairs(meta_by_line) do
    local icon, hl = meta.icon, meta.icon_hl
    if meta.is_blank then icon, hl = icons.new() end
    if not show_icons then icon, hl = nil, nil end
    if icon ~= nil and icon ~= '' then
      pcall(vim.api.nvim_buf_set_extmark, view.buf, ns_sign, lnum - 1, 0, {
        sign_text = icon,
        sign_hl_group = hl or 'FilessFileIcon',
        priority = 10,
        undo_restore = true,
      })
    end

    local line_hl
    local full = line_path(view, meta)
    if meta.path_id ~= nil and selected[meta.path_id] then
      line_hl = 'FilessSelected'
    elseif full ~= nil and pending.target[full] then
      line_hl = pending.target[full]
    elseif full ~= nil and pending.source[full] then
      line_hl = pending.source[full]
    elseif meta.path_id ~= nil and clipboard_ids[meta.path_id] then
      -- Reusable copy source (or a cut before its pending action is visible).
      line_hl = 'FilessPendingCopySource'
    end
    if line_hl ~= nil then
      pcall(vim.api.nvim_buf_set_extmark, view.buf, ns_line, lnum - 1, 0, {
        line_hl_group = line_hl,
        priority = 20,
        undo_restore = true,
      })
    end
  end
end

M.click = function(_, clicks, button, mods)
  local pos = vim.fn.getmousepos()
  if pos == nil or pos.winid == 0 or pos.line == 0 then return end
  if not vim.api.nvim_win_is_valid(pos.winid) then return end

  local explorer, depth = state.explorer_by_win(pos.winid)
  if explorer == nil then return end
  if explorer.opts.options.mouse == false then return end

  local data = state.view(vim.api.nvim_win_get_buf(pos.winid))
  if data == nil or data.explorer ~= explorer then return end
  local view = data.view
  local lnum = pos.line
  if lnum < 1 or lnum > vim.api.nvim_buf_line_count(view.buf) then return end

  vim.api.nvim_set_current_win(pos.winid)
  pcall(vim.api.nvim_win_set_cursor, pos.winid, { lnum, math.max(pos.column - 1, 0) })
  view.cursor = vim.api.nvim_win_get_cursor(pos.winid)

  local ok, explorer_mod = pcall(require, 'filess.explorer')
  if ok then explorer_mod.set_depth(explorer, depth, { focus = true }) end

  local meta = view.meta[lnum]
  if button == 'r' then return end

  if clicks >= 2 then
    local ok_explorer, explorer_mod = pcall(require, 'filess.explorer')
    if ok_explorer then explorer_mod.go_in() end
    return
  end

  local ok_sel, selection = pcall(require, 'filess.selection')
  if not ok_sel then return end
  if mods ~= nil and mods:find('c') then
    explorer.selection_anchor = { view = view, lnum = lnum }
    selection.toggle(explorer, meta)
  elseif mods ~= nil and mods:find('s') and explorer.selection_anchor ~= nil and explorer.selection_anchor.view == view then
    selection.range(explorer, view, explorer.selection_anchor.lnum, lnum)
  elseif meta == nil or meta.path_id == nil or not selection.is_selected(explorer, meta.path_id) then
    explorer.selection_anchor = { view = view, lnum = lnum }
    selection.set_only(explorer, meta)
  end

  if ok then explorer_mod.update_preview(explorer) end
  if ok then explorer_mod.update_window_titles(explorer) end
end

return M
