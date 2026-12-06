local state = require('filess.state')
local util = require('filess.util')
local icons = require('filess.icons')
local clipboard = require('filess.clipboard')

local M = {}

local ns_status = vim.api.nvim_create_namespace('filess_status')
-- Status is a transient, non-focusable hover buffer: it opens at the cursor
-- and closes on cursor movement instead of staying around as a window.
local hover = { buf = nil, win = nil, group = nil, explorer = nil }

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

local function action_lines(action, root, text_width)
  local prefix = action_prefix(action)
  local result = {}

  local function add_path(prefix_text, path)
    local shown = path and util.relative_path(path, root) or '?'
    if text_width ~= nil then
      local available = text_width - vim.fn.strdisplaywidth(prefix_text)
      shown = util.truncate_left(shown, math.max(0, available))
    end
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

local function build_content(explorer, text_width, entries, actions)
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
    if text_width ~= nil then
      shown = util.truncate_left(shown, math.max(0, text_width))
    end
    local row = add(shown, entry.op == 'cut' and 'FilessClipboardCut' or 'FilessClipboardCopy')
    entry_rows[row] = index
  end

  add(string.format('Pending changes (%d)', #actions), false)
  for index, action in ipairs(actions) do
    local texts = action_lines(action, root, text_width)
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
  local win, buf, group, owner = hover.win, hover.buf, hover.group, hover.explorer
  hover.win, hover.buf, hover.group, hover.explorer = nil, nil, nil, nil
  if group ~= nil then pcall(vim.api.nvim_del_augroup_by_id, group) end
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
  return hover.buf, hover.win
end

M.is_open = function()
  return hover.win ~= nil and vim.api.nvim_win_is_valid(hover.win)
end

local function wrapped_height(lines, width)
  local height = 0
  for _, line in ipairs(lines) do
    local line_width = vim.fn.strdisplaywidth(line)
    height = height + math.max(1, math.ceil(math.max(1, line_width) / width))
  end
  return height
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
  local text_width = math.max(1, width - (show_icons and 2 or 0))
  local max_height = math.max(1, vim.o.lines - 4)
  local content = build_content(explorer, nil, entries, actions)
  local height = math.min(wrapped_height(content.lines, text_width), max_height)

  local screenrow = vim.fn.screenrow()
  local screencol = vim.fn.screencol()
  if screenrow <= 0 then screenrow = math.max(1, math.floor(vim.o.lines / 2)) end
  if screencol <= 0 then screencol = 1 end

  local below = vim.o.lines - screenrow - vim.o.cmdheight - 2
  local above = screenrow - 2
  local place_below = below >= height or below >= above
  local row = place_below and screenrow or (screenrow - height - 1)
  row = math.max(0, math.min(row, vim.o.lines - height - 2))
  local col = math.max(0, math.min(screencol - 1, vim.o.columns - width - 2))

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].filetype = 'filess-status'
  vim.bo[buf].bufhidden = 'wipe'
  vim.bo[buf].swapfile = false
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, content.lines)

  local ok_win, win = pcall(vim.api.nvim_open_win, buf, false, {
    relative = 'editor',
    row = row,
    col = col,
    width = width,
    height = height,
    style = 'minimal',
    border = explorer.opts.windows.border,
    title = { { ' Status ', 'FilessTitle' } },
    title_pos = 'center',
    focusable = false,
    zindex = 50,
  })
  if not ok_win then
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
    util.notify('filess: cannot open status hover: ' .. tostring(win), vim.log.levels.WARN)
    return
  end
  hover.buf, hover.win, hover.explorer = buf, win, explorer
  local status = ensure(explorer)
  status.buf, status.win = buf, win

  vim.wo[win].signcolumn = show_icons and 'yes:1' or 'no'
  vim.wo[win].statuscolumn = show_icons and '%s' or ''
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].wrap = true
  vim.wo[win].linebreak = true
  vim.wo[win].winhighlight = 'Normal:FilessNormal,FloatBorder:FilessBorder,FloatTitle:FilessTitle,SignColumn:FilessSignColumn'
  apply_content(explorer, buf, content)
  vim.bo[buf].modifiable = false

  local group = vim.api.nvim_create_augroup('FilessStatusHover', { clear = true })
  hover.group = group
  vim.api.nvim_create_autocmd({
    'CursorMoved',
    'CursorMovedI',
    'InsertCharPre',
    'TextChanged',
    'TextChangedI',
    'BufLeave',
    'WinLeave',
    'VimResized',
  }, {
    group = group,
    callback = function() close_hover(explorer) end,
  })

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
