local state = require('filess.state')
local util = require('filess.util')
local icons = require('filess.icons')
local clipboard = require('filess.clipboard')

local M = {}

local ns_status = vim.api.nvim_create_namespace('filess_status')
-- Status is a transient, non-focusable hover buffer built with
-- vim.lsp.util.open_floating_preview. It opens at the cursor and closes on
-- cursor movement instead of staying around as a window.
local hover = { buf = nil, win = nil, explorer = nil }

local function ensure(explorer)
  explorer.status = explorer.status or {}
  return explorer.status
end

local function status_width(explorer)
  local width = explorer.opts.windows.width_status or 40
  return math.max(1, math.min(width, vim.o.columns - 2))
end

local action_prefixes = {
  create = 'N',
  delete = 'D',
  copy = 'C',
  move = 'M',
  rename = 'R',
}
local prefix_width = 1

local function action_prefix(action)
  local keyword = action_prefixes[action.action] or action.action:upper():sub(1, prefix_width)
  return string.format('%-' .. prefix_width .. 's ', keyword)
end

local function action_lines(action, root)
  local prefix = action_prefix(action)
  local result = {}

  local function add_path(prefix_text, path)
    local shown = path and util.relative_path(path, root) or '?'
    table.insert(result, prefix_text .. shown)
  end

  if action.action == 'create' then
    add_path(prefix, action.to)
  elseif action.to == nil then
    add_path(prefix, action.from)
  else
    add_path(prefix, action.from)
    add_path(string.rep(' ', prefix_width + 1) .. '-> ', action.to)
  end

  return result
end

local function pending_actions(explorer)
  local ok_require, sync = pcall(require, 'filess.sync')
  if not ok_require then return {} end
  local ok, actions = pcall(sync.compute, explorer)
  return ok and actions or {}
end

local function build_content(explorer, entries, actions)
  entries = entries or clipboard.get_entries(explorer)
  actions = actions or pending_actions(explorer)
  local root = util.project_root()
  local lines, highlights, entry_rows, action_rows, action_first_rows = {}, {}, {}, {}, {}

  local function add(text, hl)
    table.insert(lines, text)
    table.insert(highlights, hl or false)
    return #lines
  end

  local mode = explorer.clipboard.incremental and 'inc' or 'single'
  add(string.format('Clipboard (%d) [%s]', #entries, mode), false)
  for index, entry in ipairs(entries) do
    local shown = entry.path and util.relative_path(entry.path, root) or '?'
    local row = add(shown, entry.op == 'cut' and 'FilessClipboardCut' or 'FilessClipboardCopy')
    entry_rows[row] = index
  end

  add(string.format('Pending changes (%d)', #actions), false)
  for index, action in ipairs(actions) do
    local texts = action_lines(action, root)
    for line_index, text in ipairs(texts) do
      local row = add(text, false)
      action_rows[row] = index
      if line_index == 1 then action_first_rows[row] = true end
    end
  end

  return {
    entries = entries,
    actions = actions,
    lines = lines,
    highlights = highlights,
    entry_rows = entry_rows,
    action_rows = action_rows,
    action_first_rows = action_first_rows,
  }
end

local function action_icon(action)
  local path = action.to or action.from
  if path == nil then return nil, nil end
  local name = util.base(path)
  if name == nil or name == '' then name = path end

  local is_dir = action.fs_type == 'directory' or util.ends_with_slash(path)
  local is_link = false
  if not is_dir then
    local fs_type, link = util.type(path)
    is_dir = fs_type == 'directory'
    is_link = link
  end
  return icons.get(name, is_dir, false, is_link)
end

local function apply_content(explorer, buf, content)
  vim.api.nvim_buf_clear_namespace(buf, ns_status, 0, -1)
  local icons_enabled = explorer.opts.content.icons ~= false

  for index in ipairs(content.lines) do
    local hl = content.highlights[index] or nil
    local sign_text, sign_hl

    if icons_enabled then
      local entry_index = content.entry_rows[index]
      local entry = entry_index and content.entries[entry_index] or nil
      if entry ~= nil then
        sign_text, sign_hl = icons.get(entry.name, entry.is_dir, false, entry.is_link)
      elseif content.action_first_rows[index] then
        local action_index = content.action_rows[index]
        local action = action_index and content.actions[action_index] or nil
        if action ~= nil then sign_text, sign_hl = action_icon(action) end
      end
    end

    if sign_text == nil or sign_text == '' then sign_text, sign_hl = nil, nil end
    if hl ~= nil or sign_text ~= nil then
      local opts = { priority = 10 }
      if hl ~= nil then opts.line_hl_group = hl end
      if sign_text ~= nil then
        opts.sign_text = sign_text
        opts.sign_hl_group = sign_hl or 'FilessFileIcon'
      end
      pcall(vim.api.nvim_buf_set_extmark, buf, ns_status, index - 1, 0, opts)
    end
  end

  local status = ensure(explorer)
  status.entry_rows = content.entry_rows
  status.action_rows = content.action_rows
  status.actions = content.actions
end

local function close_hover(explorer)
  local win, buf, owner = hover.win, hover.buf, hover.explorer
  hover.win, hover.buf, hover.explorer = nil, nil, nil
  if win ~= nil then
    pcall(vim.api.nvim_del_augroup_by_name, 'nvim.preview_window_' .. win)
  end
  if win ~= nil and vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_win_close, win, true)
  end
  if buf ~= nil and vim.api.nvim_buf_is_valid(buf) then
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
  end
  if owner ~= nil and owner.status ~= nil then
    owner.status.buf, owner.status.win = nil, nil
    owner.status.entry_rows, owner.status.action_rows, owner.status.actions = nil, nil, nil
  end
  if explorer ~= nil and explorer ~= owner and explorer.status ~= nil then
    explorer.status.buf, explorer.status.win = nil, nil
    explorer.status.entry_rows, explorer.status.action_rows, explorer.status.actions = nil, nil, nil
  end
end

M.get_hover = function()
  if hover.win ~= nil and not vim.api.nvim_win_is_valid(hover.win) then
    close_hover()
  end
  return hover.buf, hover.win
end

M.is_open = function()
  local _, win = M.get_hover()
  return win ~= nil
end

M.hover = function(explorer)
  explorer = explorer or state.active()
  if explorer == nil then return end

  clipboard.reconcile(explorer)
  local entries = clipboard.get_entries(explorer)
  local actions = pending_actions(explorer)
  if #entries == 0 and #actions == 0 then
    close_hover()
    util.notify('filess: nothing to show', vim.log.levels.WARN)
    return
  end

  close_hover()
  local show_icons = explorer.opts.content.icons ~= false and (#entries > 0 or #actions > 0)
  local max_width = math.max(1, vim.o.columns - 2)
  local width = math.max(1, math.min(status_width(explorer) + (show_icons and 2 or 0), max_width))
  local content = build_content(explorer, entries, actions)

  -- open_floating_preview clamps to the space around the cursor. A short
  -- explorer window cannot fit a border, so use the native hover borderless
  -- there instead of failing the first attempt.
  local border = explorer.opts.windows.border
  local title = ' Status '
  if border ~= 'none' and vim.fn.winheight(0) < 7 then
    border = 'none'
    title = nil
  end

  local opts = {
    relative = 'editor',
    width = width,
    max_width = width,
    max_height = math.max(1, vim.o.lines - 4),
    wrap = true,
    wrap_at = width,
    focusable = false,
    close_events = {
      'CursorMoved',
      'CursorMovedI',
      'InsertCharPre',
      'TextChanged',
      'TextChangedI',
      'BufLeave',
      'WinLeave',
      'VimResized',
    },
    border = border,
    title = title,
    title_pos = 'center',
    zindex = 50,
  }

  local ok, buf, win = pcall(vim.lsp.util.open_floating_preview, content.lines, 'filess-status', opts)
  if not ok and opts.border ~= 'none' then
    -- A one-line explorer window has no room for a border. Keep the native
    -- hover and retry borderless instead of managing a fallback float.
    opts.border = 'none'
    opts.title = nil
    ok, buf, win = pcall(vim.lsp.util.open_floating_preview, content.lines, 'filess-status', opts)
  end
  if not ok or buf == nil or win == nil then
    util.notify('filess: cannot open status hover: ' .. tostring(buf), vim.log.levels.WARN)
    return
  end

  hover.buf, hover.win, hover.explorer = buf, win, explorer
  local status = ensure(explorer)
  status.buf, status.win = buf, win

  vim.bo[buf].filetype = 'filess-status'
  vim.wo[win].signcolumn = show_icons and 'yes:1' or 'no'
  vim.wo[win].statuscolumn = show_icons and '%s' or ''
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].winhighlight = 'Normal:FilessNormal,FloatBorder:FilessBorder,FloatTitle:FilessTitle,SignColumn:FilessSignColumn'
  apply_content(explorer, buf, content)
  return buf, win
end

M.close = function(explorer)
  close_hover(explorer)
end

M.refresh = function(explorer)
  close_hover(explorer)
end

M.on_edit = function() end

M.toggle = function(explorer)
  if M.is_open() then
    M.close()
    return
  end
  return M.hover(explorer)
end

M.clear_pending = function(explorer)
  explorer = explorer or state.active()
  if explorer == nil then return end

  local has_cuts = #clipboard.get_cut_entries(explorer) > 0
  local had_pending = #pending_actions(explorer) > 0 or has_cuts
  if had_pending then
    local ok, explorer_mod = pcall(require, 'filess.explorer')
    if ok then explorer_mod.refresh(explorer, { force = true }) end
  end
  clipboard.clear_pending(explorer)
  local ok_selection, selection = pcall(require, 'filess.selection')
  if ok_selection then selection.clear(explorer) end
  M.close(explorer)

  if had_pending then
    util.notify('filess: pending changes cleared')
  else
    util.notify('filess: no pending changes', vim.log.levels.WARN)
  end
end

return M
