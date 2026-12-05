local state = require('filess.state')
local util = require('filess.util')
local icons = require('filess.icons')
local clipboard = require('filess.clipboard')

local M = {}

local ns_status = vim.api.nvim_create_namespace('filess_status')

local function ensure(explorer)
  explorer.status = explorer.status or {}
  return explorer.status
end

local function is_valid_win(win)
  return win ~= nil and vim.api.nvim_win_is_valid(win)
end

local function is_open(explorer)
  return is_valid_win(ensure(explorer).win)
end

local function show_icons_for(explorer, entries)
  return explorer.opts.content.icons ~= false and #entries > 0
end

local function status_border(explorer)
  return explorer.opts.windows.border == 'none' and 0 or 2
end

local function status_width(explorer)
  local width = explorer.opts.windows.width_status or 30
  return math.max(1, math.min(width, vim.o.columns - status_border(explorer)))
end

local function status_geometry(explorer, n_lines)
  local tabline = 0
  if vim.o.showtabline == 2 then
    tabline = 1
  elseif vim.o.showtabline == 1 and #vim.api.nvim_list_tabpages() > 1 then
    tabline = 1
  end
  local has_statusline = vim.o.laststatus > 0
  local max_height = vim.o.lines - vim.o.cmdheight - (tabline == 1 and 1 or 0) - (has_statusline and 1 or 0) - 2
  max_height = math.max(1, max_height)

  local border = status_border(explorer)
  local width = status_width(explorer)
  local height = math.max(1, math.min(n_lines, max_height))
  local row = tabline
  local col = math.max(0, vim.o.columns - width - border)
  return { width = width, height = height, row = row, col = col }
end

local function entry_label(entry)
  if entry.op == 'cut' then
    return entry.pasted and '[cut→]' or '[cut ]'
  end
  return '[copy]'
end

local function action_highlight(action)
  if action.action == 'create' then return 'FilessStatusCreate' end
  if action.action == 'delete' then return 'FilessStatusDelete' end
  if action.action == 'copy' then return 'FilessStatusCopy' end
  return 'FilessStatusChange'
end

local function format_action(action, root, width)
  local prefix = action.action:upper() .. ' '
  local from = action.from and util.relative_path(action.from, root) or '?'
  local remaining = math.max(0, width - vim.fn.strdisplaywidth(prefix))

  if action.action == 'create' then
    local to = action.to and util.relative_path(action.to, root) or '?'
    return prefix .. util.truncate_left(to, remaining)
  end
  if action.to == nil then
    return prefix .. util.truncate_left(from, remaining)
  end

  local to = util.relative_path(action.to, root)
  local separator = ' -> '
  local paths_width = math.max(0, remaining - vim.fn.strdisplaywidth(separator))
  local from_width = math.floor(paths_width / 2)
  local to_width = paths_width - from_width
  return prefix
    .. util.truncate_left(from, from_width)
    .. separator
    .. util.truncate_left(to, to_width)
end

local function pending_actions(explorer)
  local ok_require, sync = pcall(require, 'filess.sync')
  if not ok_require then return {} end
  local ok, actions = pcall(sync.compute, explorer)
  return ok and actions or {}
end

local function build_content(explorer, text_width, entries)
  entries = entries or clipboard.get_entries(explorer)
  local actions = pending_actions(explorer)
  local root = util.project_root()
  local lines, highlights, entry_rows = {}, {}, {}

  local function add(text, hl)
    table.insert(lines, text)
    -- `false` keeps the highlight table aligned with line numbers when a
    -- line has no highlight (for example the blank separator).
    table.insert(highlights, hl or false)
    return #lines
  end

  local mode = explorer.clipboard.incremental and 'inc' or 'single'
  add(string.format('Clipboard (%d) [%s]', #entries, mode), 'FilessStatusHeader')
  for index, entry in ipairs(entries) do
    local label = entry_label(entry)
    local path = entry.pasted and entry.target_dir or entry.path
    local shown = path and util.relative_path(path, root) or '?'
    local available = text_width - vim.fn.strdisplaywidth(label) - 1
    shown = util.truncate_left(shown, math.max(0, available))
    local row = add(label .. ' ' .. shown, entry.op == 'cut' and 'FilessClipboardCut' or 'FilessClipboardCopy')
    entry_rows[row] = index
  end

  add('', nil)
  add(string.format('Pending changes (%d)', #actions), 'FilessStatusHeader')
  for _, action in ipairs(actions) do
    add(format_action(action, root, text_width), action_highlight(action))
  end

  return {
    entries = entries,
    actions = actions,
    lines = lines,
    highlights = highlights,
    entry_rows = entry_rows,
  }
end

local function set_buffer(explorer, content)
  local status = ensure(explorer)
  local buf = status.buf
  if buf == nil or not vim.api.nvim_buf_is_valid(buf) then return end

  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, content.lines)
  vim.bo[buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(buf, ns_status, 0, -1)

  local icons_enabled = explorer.opts.content.icons ~= false
  for index, _ in ipairs(content.lines) do
    local hl = content.highlights[index] or nil
    local entry_index = content.entry_rows[index]
    local entry = entry_index and content.entries[entry_index] or nil
    local sign_text, sign_hl
    if icons_enabled and entry ~= nil then
      local icon, icon_hl = icons.get(entry.name, entry.is_dir, false, entry.is_link)
      if icon ~= nil and icon ~= '' then
        sign_text = icon
        sign_hl = icon_hl or 'FilessFileIcon'
      end
    end
    if hl ~= nil or sign_text ~= nil then
      local opts = { priority = 10 }
      if hl ~= nil then opts.line_hl_group = hl end
      if sign_text ~= nil then
        opts.sign_text = sign_text
        opts.sign_hl_group = sign_hl
      end
      pcall(vim.api.nvim_buf_set_extmark, buf, ns_status, index - 1, 0, opts)
    end
  end

  status.entry_rows = content.entry_rows
end

local function update_window(explorer, content)
  local status = ensure(explorer)
  if not is_valid_win(status.win) then return end
  local geometry = status_geometry(explorer, #content.lines)
  local config = vim.api.nvim_win_get_config(status.win)
  config.title = { { ' Status ', 'FilessTitle' } }
  config.row, config.col = geometry.row, geometry.col
  config.width, config.height = geometry.width, geometry.height
  config.border = explorer.opts.windows.border
  pcall(vim.api.nvim_win_set_config, status.win, config)
end

M.refresh = function(explorer)
  if explorer == nil then return end
  local status = ensure(explorer)
  if not is_valid_win(status.win) then return end
  local buf = status.buf
  if buf == nil or not vim.api.nvim_buf_is_valid(buf) then return end

  local entries = clipboard.get_entries(explorer)
  local show_icons = show_icons_for(explorer, entries)
  vim.wo[status.win].signcolumn = show_icons and 'yes:1' or 'no'
  vim.wo[status.win].statuscolumn = show_icons and '%s' or ''

  local width = status_width(explorer)
  local info = vim.fn.getwininfo(status.win)[1]
  local text_width = width - (info ~= nil and info.textoff or (show_icons and 2 or 0))
  text_width = math.max(1, text_width)

  local content = build_content(explorer, text_width, entries)
  if #entries == 0 and #content.actions == 0 then
    M.close(explorer, { auto = true })
    return
  end

  set_buffer(explorer, content)
  update_window(explorer, content)
end

local function remove_entry_at_cursor(explorer)
  local status = ensure(explorer)
  if not is_valid_win(status.win) then return end
  local lnum = vim.api.nvim_win_get_cursor(status.win)[1]
  local index = status.entry_rows and status.entry_rows[lnum]
  if index == nil then
    util.notify('filess: cursor is not on a clipboard entry', vim.log.levels.WARN)
    return
  end
  clipboard.remove_entry(explorer, index)
end

local function clear_with_confirm(explorer)
  if #clipboard.get_entries(explorer) == 0 then return end
  local choice = util.confirm('Clear filess clipboard?', '&Yes\n&No', 2)
  if choice ~= 1 then return end
  clipboard.clear_all(explorer)
end

local function open(explorer)
  local status = ensure(explorer)
  if is_valid_win(status.win) then
    M.refresh(explorer)
    return
  end

  local entries = clipboard.get_entries(explorer)
  local show_icons = show_icons_for(explorer, entries)
  local text_width = math.max(1, status_width(explorer) - (show_icons and 2 or 0))
  local content = build_content(explorer, text_width, entries)
  if #entries == 0 and #content.actions == 0 then return false end

  local geometry = status_geometry(explorer, #content.lines)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(buf, string.format('filess-status://%d', buf))
  vim.bo[buf].buftype = 'nofile'
  vim.bo[buf].bufhidden = 'wipe'
  vim.bo[buf].swapfile = false
  vim.bo[buf].buflisted = false
  vim.bo[buf].modifiable = true
  vim.bo[buf].filetype = 'filess-status'

  local prev_win = vim.api.nvim_get_current_win()
  local win = vim.api.nvim_open_win(buf, false, {
    relative = 'editor',
    row = geometry.row,
    col = geometry.col,
    width = geometry.width,
    height = geometry.height,
    style = 'minimal',
    border = explorer.opts.windows.border,
    title = { { ' Status ', 'FilessTitle' } },
    title_pos = 'center',
    zindex = 40,
  })
  vim.wo[win].wrap = false
  vim.wo[win].signcolumn = show_icons and 'yes:1' or 'no'
  vim.wo[win].statuscolumn = show_icons and '%s' or ''
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].cursorline = true
  vim.wo[win].winhighlight = 'Normal:FilessNormal,FloatBorder:FilessBorder,FloatTitle:FilessTitle,SignColumn:FilessSignColumn'

  status.win, status.buf, status.prev_win = win, buf, prev_win
  status.dismissed = false
  set_buffer(explorer, content)

  local function map(lhs, fn, desc)
    vim.keymap.set('n', lhs, function() fn() end, { buffer = buf, silent = true, nowait = true, desc = desc })
  end
  map('q', function() M.close(explorer) end, 'filess: close status window')
  map('<Esc>', function() M.close(explorer) end, 'filess: close status window')
  map('d', function() remove_entry_at_cursor(explorer) end, 'filess: remove clipboard entry')
  map('D', function() clear_with_confirm(explorer) end, 'filess: clear clipboard')

  local toggle = explorer.opts.mappings and explorer.opts.mappings.toggle_incremental
  if toggle ~= nil and toggle ~= '' then
    map(toggle, function() clipboard.toggle_incremental(explorer) end, 'filess: toggle incremental clipboard')
  end
  local clear_key = explorer.opts.mappings and explorer.opts.mappings.clear_clipboard
  if clear_key ~= nil and clear_key ~= '' then
    map(clear_key, function() clipboard.clear_all(explorer) end, 'filess: clear clipboard')
  end

  M.refresh(explorer)
  return true
end

M.close = function(explorer, opts)
  if explorer == nil then return end
  opts = opts or {}
  local status = ensure(explorer)
  local win, buf, prev_win = status.win, status.buf, status.prev_win
  local was_focused = is_valid_win(win) and vim.api.nvim_get_current_win() == win

  if is_valid_win(win) then pcall(vim.api.nvim_win_close, win, true) end
  if buf ~= nil and vim.api.nvim_buf_is_valid(buf) then pcall(vim.api.nvim_buf_delete, buf, { force = true }) end
  if was_focused and is_valid_win(prev_win) then pcall(vim.api.nvim_set_current_win, prev_win) end

  status.win, status.buf, status.prev_win, status.entry_rows = nil, nil, nil, nil
  status.dismissed = not opts.auto
end

M.auto_open = function(explorer, opts)
  explorer = explorer or state.active()
  if explorer == nil then return end
  opts = opts or {}
  local status = ensure(explorer)
  if opts.clipboard then status.dismissed = false end

  if is_valid_win(status.win) then
    M.refresh(explorer)
    return
  end
  if status.dismissed then return end
  if not open(explorer) then status.dismissed = false end
end

M.on_edit = function(explorer)
  if explorer == nil then return end
  local status = ensure(explorer)
  if is_valid_win(status.win) then
    M.refresh(explorer)
  elseif not status.dismissed then
    M.auto_open(explorer)
  end
end

M.toggle = function(explorer)
  explorer = explorer or state.active()
  if explorer == nil then return end
  if is_open(explorer) then
    M.close(explorer)
    return
  end
  if not open(explorer) then
    util.notify('filess: nothing to show', vim.log.levels.WARN)
  end
end

M.is_open = is_open

return M
