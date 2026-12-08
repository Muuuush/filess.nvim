local state = require('filess.state')
local util = require('filess.util')
local view_mod = require('filess.view')

local M = {}

local ns_info = vim.api.nvim_create_namespace('filess_info')
local hover = {
  buf = nil,
  win = nil,
  group = nil,
  explorer = nil,
  prev_win = nil,
  source_buf = nil,
  path = nil,
  content = nil,
  job = nil,
}

local function tabline_height()
  if vim.o.showtabline == 2 then return 1 end
  if vim.o.showtabline == 1 and #vim.api.nvim_list_tabpages() > 1 then return 1 end
  return 0
end

local function editor_height()
  local statusline = vim.o.laststatus > 0 and 1 or 0
  return math.max(1, vim.o.lines - vim.o.cmdheight - tabline_height() - statusline)
end

local function format_time(ts)
  if ts == nil or ts.sec == nil or ts.sec <= 0 then return nil end
  local ok, result = pcall(os.date, '%Y-%m-%d %H:%M:%S', ts.sec)
  if not ok then return nil end
  return result
end

local size_units = { 'B', 'KiB', 'MiB', 'GiB', 'TiB', 'PiB' }

local function format_size(size)
  if size == nil then return nil end
  if size < 1024 then return string.format('%d B', size) end
  local value, unit = size, 1
  while value >= 1024 and unit < #size_units do
    value = value / 1024
    unit = unit + 1
  end
  local scaled = math.floor(value * 10 + 0.5)
  local whole = math.floor(scaled / 10)
  local fraction = scaled % 10
  local text = fraction == 0 and tostring(whole) or (whole .. '.' .. fraction)
  return string.format('%s %s (%d bytes)', text, size_units[unit], size)end

local function filetype_for(path, is_dir)
  if is_dir then return 'directory' end
  if path == nil then return nil end
  local ok, filetype = pcall(vim.filetype.match, { filename = path })
  if ok and filetype ~= nil and filetype ~= '' then return filetype end
  return nil
end

local function entry_path(view, meta)
  if meta.path ~= nil then return util.norm(meta.path) end
  local name = util.strip_trailing_slash(meta.name)
  if name == nil or name == '' then return nil end
  return util.join(view.path, name)
end

local function build_content(view, meta)
  local path = entry_path(view, meta)
  local lines, size_row = {}, nil

  local function add(label, value)
    table.insert(lines, label .. ': ' .. (value or '-'))
    if label == 'Size' then size_row = #lines end
  end

  add('Path', path and util.relative_path(path) or '?')

  local lstat = path and vim.uv.fs_lstat(path) or nil
  local is_link = lstat ~= nil and lstat.type == 'link'
  local stat, link_target_type = lstat, nil
  if is_link then
    local target = vim.uv.fs_stat(path)
    if target ~= nil then
      stat, link_target_type = target, target.type
    else
      link_target_type = 'broken'
    end
  end
  local fs_type = stat and stat.type or nil
  local is_dir = fs_type == 'directory' or (stat == nil and meta.is_dir)

  local type_text
  if stat == nil then
    type_text = (is_dir and 'directory' or 'file') .. ' (not created)'
  elseif is_link then
    type_text = 'link -> ' .. (link_target_type or 'unknown')
  else
    type_text = fs_type
  end
  add('Type', type_text)

  local size_path = path
  if is_link and path ~= nil then
    local target = vim.uv.fs_realpath(path)
    if target ~= nil then add('Target', target) end
    size_path = target or path
  end

  local can_size_dir = is_dir and stat ~= nil and vim.fn.executable('du') == 1
  if stat == nil then
    add('Size', nil)
  elseif is_dir then
    -- Directory sizes are scanned asynchronously so K never blocks the editor.
    add('Size', can_size_dir and 'calculating...' or nil)
  else
    add('Size', format_size(stat.size))
  end
  add('Created', format_time(stat and stat.birthtime))
  add('Modified', format_time(stat and stat.mtime))
  add('Filetype', filetype_for(path, is_dir))

  return {
    lines = lines,
    path = path,
    size_path = size_path,
    size_row = size_row,
    needs_dir_size = can_size_dir,
  }
end

local function content_width(lines, max_width)
  local width = 20
  for _, line in ipairs(lines) do
    width = math.max(width, vim.fn.strdisplaywidth(line))
  end
  return math.max(1, math.min(width, max_width))
end

local function wrapped_height(lines, width)
  local height = 0
  for _, line in ipairs(lines) do
    local line_width = vim.fn.strdisplaywidth(line)
    height = height + math.max(1, math.ceil(math.max(1, line_width) / width))
  end
  return height
end

local function apply_content(buf, content)
  vim.api.nvim_buf_clear_namespace(buf, ns_info, 0, -1)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, content.lines)
  for index, line in ipairs(content.lines) do
    local label = line:match('^(%a[%w ]*):')
    if label ~= nil then
      pcall(vim.api.nvim_buf_set_extmark, buf, ns_info, index - 1, 0, {
        end_col = #label,
        hl_group = 'FilessInfoKey',
        priority = 20,
      })
    end
  end
end

local function fit_window(content)
  local win = hover.win
  if win == nil or not vim.api.nvim_win_is_valid(win) then return end
  if hover.buf == nil or vim.api.nvim_win_get_buf(win) ~= hover.buf then return end
  local border_width = hover.explorer ~= nil and hover.explorer.opts.windows.border == 'none' and 0 or 2
  local width = content_width(content.lines, math.max(1, vim.o.columns - border_width))
  local height = math.min(wrapped_height(content.lines, width), math.max(1, editor_height() - border_width))
  local config = vim.api.nvim_win_get_config(win)
  config.width, config.height = width, height
  config.col = math.max(0, math.min(config.col, vim.o.columns - width - border_width))
  pcall(vim.api.nvim_win_set_config, win, config)
end

local function set_size_line(buf, content, size)
  if content.size_row == nil then return end
  local line = 'Size: ' .. (format_size(size) or '-')
  content.lines[content.size_row] = line
  content.needs_dir_size = false
  if not vim.api.nvim_buf_is_valid(buf) then return end
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, content.size_row - 1, content.size_row, false, { line })
  vim.bo[buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(buf, ns_info, content.size_row - 1, content.size_row)
  pcall(vim.api.nvim_buf_set_extmark, buf, ns_info, content.size_row - 1, 0, {
    end_col = #'Size',
    hl_group = 'FilessInfoKey',
    priority = 20,
  })
  fit_window(content)
end

local function scan_dir_size(buf, content)
  if content.size_path == nil then
    set_size_line(buf, content, nil)
    return
  end
  local target = content.size_path
  local path = content.path
  local ok, job = pcall(vim.system, { 'du', '-sb', '--', target }, { text = true }, function(result)
    vim.schedule(function()
      if hover.buf ~= buf or hover.path ~= path then return end
      hover.job = nil
      local size = nil
      if result.stdout ~= nil then size = tonumber(result.stdout:match('^(%d+)')) end
      set_size_line(buf, content, size)
    end)
  end)
  if ok then
    hover.job = job
  else
    set_size_line(buf, content, nil)
  end
end

local function close_hover(explorer)
  if hover.job ~= nil then pcall(hover.job.kill, hover.job, 'sigterm') end
  local win, buf, group = hover.win, hover.buf, hover.group
  local owner, prev_win = hover.explorer, hover.prev_win
  local was_focused = win ~= nil and vim.api.nvim_get_current_win() == win
  hover.buf, hover.win, hover.group, hover.explorer = nil, nil, nil, nil
  hover.prev_win, hover.source_buf, hover.path, hover.content, hover.job = nil, nil, nil, nil, nil
  if group ~= nil then pcall(vim.api.nvim_del_augroup_by_id, group) end
  if win ~= nil and vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_win_close, win, true)
  end
  if buf ~= nil and vim.api.nvim_buf_is_valid(buf) then
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
  end
  if owner ~= nil and owner.info ~= nil then
    owner.info.buf, owner.info.win = nil, nil
  end
  if explorer ~= nil and explorer ~= owner and explorer.info ~= nil then
    explorer.info.buf, explorer.info.win = nil, nil
  end
  if was_focused and prev_win ~= nil and vim.api.nvim_win_is_valid(prev_win) then
    pcall(vim.api.nvim_set_current_win, prev_win)
  end
end

M.get_hover = function()
  if hover.win ~= nil and not vim.api.nvim_win_is_valid(hover.win) then
    close_hover()
  end
  return hover.buf, hover.win
end

local function open_hover(explorer, content)
  local border = explorer.opts.windows.border
  local border_width = border == 'none' and 0 or 2
  local width = content_width(content.lines, math.max(1, vim.o.columns - border_width))
  local max_height = math.max(1, editor_height() - border_width)
  local height = math.min(wrapped_height(content.lines, width), max_height)

  local screen_row = vim.fn.screenrow()
  local screen_col = vim.fn.screencol()
  if screen_row <= 0 then screen_row = math.max(1, math.floor(editor_height() / 2)) end
  if screen_col <= 0 then screen_col = 1 end
  local below = editor_height() - screen_row
  local above = screen_row - 1
  local place_below = below >= height or below >= above
  local row = place_below and screen_row or math.max(0, screen_row - height - border_width)
  local statusline = vim.o.laststatus > 0 and 1 or 0
  local max_row = vim.o.lines - vim.o.cmdheight - statusline - height - border_width
  row = math.max(tabline_height(), math.min(row, max_row))
  local col = math.max(0, math.min(screen_col - 1, vim.o.columns - width - border_width))

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].filetype = 'filess-info'
  vim.bo[buf].bufhidden = 'wipe'
  vim.bo[buf].swapfile = false
  vim.bo[buf].modifiable = true
  apply_content(buf, content)

  local ok_win, win = pcall(vim.api.nvim_open_win, buf, false, {
    relative = 'editor',
    row = row,
    col = col,
    width = width,
    height = height,
    style = 'minimal',
    border = border,
    title = { { ' Info ', 'FilessTitle' } },
    title_pos = 'center',
    zindex = 60,
    focusable = true,
  })
  if not ok_win then
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
    util.notify('filess: cannot open info hover: ' .. tostring(win), vim.log.levels.WARN)
    return
  end
  vim.bo[buf].modifiable = false

  hover.buf, hover.win, hover.explorer = buf, win, explorer
  hover.path, hover.content = content.path, content
  hover.prev_win = vim.api.nvim_get_current_win()
  hover.source_buf = vim.api.nvim_get_current_buf()
  explorer.info = explorer.info or {}
  explorer.info.buf, explorer.info.win = buf, win

  vim.wo[win].signcolumn = 'no'
  vim.wo[win].statuscolumn = ''
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].wrap = true
  vim.wo[win].linebreak = true
  vim.wo[win].cursorline = false
  vim.wo[win].winhighlight = 'Normal:FilessNormal,FloatBorder:FilessBorder,FloatTitle:FilessTitle'

  local function close() close_hover(explorer) end
  vim.keymap.set('n', 'q', close, { buffer = buf, silent = true, nowait = true, desc = 'filess: close info hover' })
  vim.keymap.set('n', '<Esc>', close, { buffer = buf, silent = true, nowait = true, desc = 'filess: close info hover' })

  local group = vim.api.nvim_create_augroup('FilessInfoHover', { clear = true })
  hover.group = group
  local function close_if_not_focused()
    local target = hover.win
    vim.schedule(function()
      if target ~= nil and hover.win == target and vim.api.nvim_get_current_win() ~= target then
        close_hover(explorer)
      end
    end)
  end
  vim.api.nvim_create_autocmd({ 'CursorMoved', 'CursorMovedI', 'InsertCharPre', 'TextChanged', 'TextChangedI' }, {
    group = group,
    buffer = hover.source_buf,
    callback = close_if_not_focused,
  })
  vim.api.nvim_create_autocmd('BufLeave', {
    group = group,
    buffer = hover.source_buf,
    callback = close_if_not_focused,
  })
  vim.api.nvim_create_autocmd('BufLeave', {
    group = group,
    buffer = buf,
    callback = close_if_not_focused,
  })
  vim.api.nvim_create_autocmd('VimResized', {
    group = group,
    callback = function() close_hover(explorer) end,
  })

  if content.needs_dir_size then scan_dir_size(buf, content) end

  return buf, win
end

M.hover = function(explorer)
  explorer = explorer or state.active()
  if explorer == nil then
    util.notify('filess: no active explorer', vim.log.levels.WARN)
    return
  end

  local existing_buf, existing_win = M.get_hover()
  if existing_win ~= nil then
    pcall(vim.api.nvim_set_current_win, existing_win)
    return existing_buf, existing_win
  end

  local current_buf = vim.api.nvim_get_current_buf()
  local data = state.view(current_buf)
  local view = data ~= nil and data.view or explorer.views[explorer.branch[explorer.depth_focus]]
  if view == nil or not view_mod.is_valid_buf(view.buf) then return end
  if view.edited then view_mod.refresh_meta(explorer, view) end

  local lnum
  if current_buf == view.buf then
    lnum = vim.api.nvim_win_get_cursor(0)[1]
  else
    local win = explorer.win_by_depth[explorer.depth_focus]
    if win ~= nil and vim.api.nvim_win_is_valid(win) then
      lnum = vim.api.nvim_win_get_cursor(win)[1]
    end
  end
  lnum = lnum or (view.cursor and view.cursor[1]) or 1

  local meta = view.meta and view.meta[lnum]
  if meta == nil or meta.is_blank then
    util.notify('filess: no entry under cursor', vim.log.levels.WARN)
    return
  end

  -- Both hovers anchor near the cursor, so keep only one open at a time.
  local ok_status, status = pcall(require, 'filess.status')
  if ok_status then status.close(explorer) end

  return open_hover(explorer, build_content(view, meta))
end

M.close = function(explorer)
  close_hover(explorer)
end

return M
