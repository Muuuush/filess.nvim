local state = require('filess.state')
local util = require('filess.util')
local path_index = require('filess.path_index')
local view_mod = require('filess.view')
local icons = require('filess.icons')

local M = {}
local ns_preview_sign = vim.api.nvim_create_namespace('filess_preview_sign')
local ns_preview_hl = vim.api.nvim_create_namespace('filess_preview_hl')

local function is_valid_win(win)
  return win ~= nil and vim.api.nvim_win_is_valid(win)
end

local function is_valid_buf(buf)
  return buf ~= nil and vim.api.nvim_buf_is_valid(buf)
end

local function clamp(value, min_value, max_value)
  return math.max(min_value, math.min(max_value, value))
end

local function get_explorer(explorer)
  return explorer or state.active()
end

local function border_width(explorer)
  return explorer.opts.windows.border == 'none' and 0 or 2
end

local function window_height()
  local tabline = 0
  if vim.o.showtabline == 2 then
    tabline = 1
  elseif vim.o.showtabline == 1 and #vim.api.nvim_list_tabpages() > 1 then
    tabline = 1
  end
  local has_statusline = vim.o.laststatus > 0
  local max_height = vim.o.lines - vim.o.cmdheight - (tabline == 1 and 1 or 0) - (has_statusline and 1 or 0) - 2
  return tabline, math.max(1, max_height)
end

local function content_height(view, max_height)
  local n_lines = vim.api.nvim_buf_line_count(view.buf)
  return math.max(1, math.min(n_lines, max_height))
end

local function cursor_path_for(explorer, depth)
  local path = explorer.branch[depth]
  local view = explorer.views[path]
  if view == nil or not view_mod.is_valid_buf(view.buf) then return nil end

  local win = explorer.win_by_depth[depth]
  local lnum = view.cursor and view.cursor[1] or 1
  if is_valid_win(win) then lnum = vim.api.nvim_win_get_cursor(win)[1] end
  if view.edited then view_mod.refresh_meta(explorer, view) end

  local meta = view.meta and view.meta[lnum]
  if meta == nil or meta.is_blank then return path .. '/\0' end
  if meta.path_id ~= nil then
    local indexed = path_index.get(meta.path_id)
    if indexed ~= nil then return util.norm(indexed) end
  end
  if meta.path ~= nil then return util.norm(meta.path) end

  local name = util.strip_trailing_slash(meta.name)
  if name == nil or name == '' then return path .. '/\0' end
  return util.join(path, name)
end

-- Keep the branch in sync with cursors: if the focused (or parent) column
-- points at entry X, a column to the right must only remain when it shows X.
M.sync_cursor_and_branch = function(explorer, depth)
  explorer = get_explorer(explorer)
  if explorer == nil or depth == nil or depth < 1 or depth >= #explorer.branch then return false end

  local cursor_path = cursor_path_for(explorer, depth)
  if cursor_path == nil or util.norm(cursor_path) == util.norm(explorer.branch[depth + 1]) then
    return false
  end

  for index = depth + 1, #explorer.branch do explorer.branch[index] = nil end
  explorer.depth_focus = clamp(explorer.depth_focus, 1, math.max(1, #explorer.branch))
  return true
end

local function focused_depth(explorer)
  return clamp(explorer.depth_focus, 1, #explorer.branch)
end

local function title_for(explorer, path)
  local title = util.base(path)
  if title == nil or title == '' then title = path end
  local view = explorer.views[path]
  if view ~= nil and view.edited then title = title .. ' [+]' end
  return title
end

local function set_window_hl(win, focused)
  local parts = {
    'Normal:FilessNormal',
    'FloatBorder:' .. (focused and 'FilessBorderFocused' or 'FilessBorder'),
    'FloatTitle:' .. (focused and 'FilessTitleFocused' or 'FilessTitle'),
    'CursorLine:FilessCursorLine',
    'SignColumn:FilessSignColumn',
    'CursorLineSign:FilessCursorLineSign',
  }
  vim.wo[win].winhighlight = table.concat(parts, ',')
end

local function set_title(win, title, hl)
  local config = vim.api.nvim_win_get_config(win)
  config.title = { { ' ' .. title .. ' ', hl or 'FilessTitle' } }
  config.title_pos = 'center'
  pcall(vim.api.nvim_win_set_config, win, config)
end

local function create_window(explorer, view, depth, row, col, width, height)
  local config = {
    relative = 'editor',
    row = row,
    col = col,
    width = width,
    height = height,
    style = 'minimal',
    border = explorer.opts.windows.border,
    title = { { ' ' .. title_for(explorer, view.path) .. ' ', 'FilessTitle' } },
    title_pos = 'center',
    zindex = 50,
  }
  local win = vim.api.nvim_open_win(view.buf, false, config)
  vim.wo[win].scrolloff = 0
  vim.wo[win].sidescrolloff = 0
  vim.wo[win].spell = false
  set_window_hl(win, depth == explorer.depth_focus)
  local ok, statuscolumn = pcall(require, 'filess.statuscolumn')
  if ok then statuscolumn.setup_window(win) end
  util.event('FilessWindowOpen', { win_id = win, buf_id = view.buf })
  return win
end

local function close_preview(explorer)
  local preview = explorer.preview
  if preview == nil then return end
  if is_valid_win(preview.win) then pcall(vim.api.nvim_win_close, preview.win, true) end
  if is_valid_buf(preview.buf) then pcall(vim.api.nvim_buf_delete, preview.buf, { force = true }) end
  explorer.preview = { win = nil, buf = nil, path = nil }
end

local function preview_clipboard_ids(explorer)
  local res = {}
  for _, entry in ipairs((explorer and explorer.clipboard and explorer.clipboard.entries) or {}) do
    if entry.path_id ~= nil then res[entry.path_id] = true end
  end
  return res
end

local function preview_pending(explorer)
  local empty = { source = {}, target = {} }
  local ok, sync = pcall(require, 'filess.sync')
  if not ok then return empty end
  local ok_pending, result = pcall(sync.pending_line_highlights, explorer)
  return ok_pending and result or empty
end

local function preview_line_hl(pending, clipboard_ids, path, name, path_id)
  local full = util.norm(util.join(path, name))
  local hl = pending.target[full] or pending.source[full]
  if hl == nil and path_id ~= nil and clipboard_ids[path_id] then
    hl = 'FilessPendingCopySource'
  end
  return hl
end

local function preview_name(name)
  return (name:gsub('%z', '\\0'):gsub('\r', '\\r'):gsub('\n', '\\n'))
end

local function preview_line_is_text(line)
  return line:find('[\r\n]') == nil and line:find('%z') == nil
end

local function preview_from_view(explorer, view, max_lines)
  if not view_mod.is_valid_buf(view.buf) then return nil end
  view_mod.refresh_meta(explorer, view)
  local clipboard_ids = preview_clipboard_ids(explorer)
  local pending = preview_pending(explorer)
  local lines, icon_meta, hl_meta = {}, {}, {}

  for _, meta in ipairs(view.meta) do
    if #lines >= max_lines then break end
    if not meta.is_blank then
      local name = meta.name or ''
      if meta.is_dir then name = util.strip_trailing_slash(name) end
      if name ~= '' then
        name = preview_name(name)
        lines[#lines + 1] = name
        local icon, hl = icons.get(name, meta.is_dir, false, meta.is_link)
        icon_meta[#lines] = { icon = icon, hl = hl }
        local line_hl = preview_line_hl(pending, clipboard_ids, view.path, meta.name, meta.path_id)
        if line_hl ~= nil then hl_meta[#lines] = line_hl end
      end
    end
  end

  if #lines == 0 then return { '-Empty directory-' }, nil, nil end
  return lines, icon_meta, hl_meta
end

local function read_preview_lines(path, max_lines, explorer)
  local fs_type = util.type(path)
  if fs_type == 'directory' then
    local view = explorer and explorer.views[util.norm(path)]
    if view ~= nil and view.error == nil then
      local lines, icon_meta, hl_meta = preview_from_view(explorer, view, max_lines)
      if lines ~= nil then return lines, icon_meta, hl_meta end
    end

    local entries = util.read_dir(path)
    if entries == nil then return { '-No access-' }, nil, nil end
    local clipboard_ids = preview_clipboard_ids(explorer)
    local pending = preview_pending(explorer)
    local lines, icon_meta, hl_meta = {}, {}, {}
    for _, entry in ipairs(entries) do
      if #lines >= max_lines then break end
      local name = preview_name(entry.name)
      lines[#lines + 1] = name
      local icon, hl = icons.get(name, entry.fs_type == 'directory', false, entry.is_link)
      icon_meta[#lines] = { icon = icon, hl = hl }
      local path_id = path_index.get_id(entry.path)
      local line_hl = preview_line_hl(pending, clipboard_ids, path, entry.name, path_id)
      if line_hl ~= nil then hl_meta[#lines] = line_hl end
    end
    if #lines == 0 then return { '-Empty directory-' }, nil, nil end
    return lines, icon_meta, hl_meta
  end
  if fs_type ~= 'file' then return { '-Special file-' }, nil, nil end

  local fd = vim.uv.fs_open(path, 'r', 438)
  if fd == nil then return { '-No access-' }, nil, nil end
  local chunk = vim.uv.fs_read(fd, 1024, 0)
  vim.uv.fs_close(fd)
  if chunk ~= nil and chunk:find('\0', 1, true) ~= nil then return { '-Non-text file-' }, nil, nil end

  local ok, lines = pcall(vim.fn.readfile, path, '', max_lines)
  if not ok then return { '-No access-' }, nil, nil end
  if #lines == 0 then lines = { '' } end
  for _, line in ipairs(lines) do
    -- `readfile()` can turn a NUL byte into a newline inside a returned
    -- "line"; nvim_buf_set_lines() rejects such strings.
    if not preview_line_is_text(line) then return { '-Non-text file-' }, nil, nil end
  end
  return lines, nil, nil
end

M.update_preview = function(explorer)
  explorer = get_explorer(explorer)
  if explorer == nil or explorer.closing then return end
  if not explorer.opts.windows.preview then close_preview(explorer); return end

  local meta, view, lnum = view_mod.entry_at_cursor(explorer)
  local win = explorer.win_by_depth[explorer.depth_focus]
  if meta == nil or win == nil or not is_valid_win(win) then close_preview(explorer); return end
  if meta.path == nil or meta.is_blank then close_preview(explorer); return end

  local win_config = vim.api.nvim_win_get_config(win)
  local preview_width = explorer.opts.windows.width_preview
  local gap = border_width(explorer)
  local rightmost = win
  if explorer.windows ~= nil and #explorer.windows > 0 then
    rightmost = explorer.windows[#explorer.windows].win or win
  end
  if not is_valid_win(rightmost) then rightmost = win end
  local right_config = vim.api.nvim_win_get_config(rightmost)
  local preview_col = right_config.col + right_config.width + gap
  if preview_col + preview_width + gap > vim.o.columns then close_preview(explorer); return end

  local preview = explorer.preview
  local _, max_height = window_height()

  if not is_valid_buf(preview.buf) then
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_name(buf, string.format('filess-preview://%d', buf))
    vim.bo[buf].buftype = 'nofile'
    vim.bo[buf].bufhidden = 'wipe'
    vim.bo[buf].swapfile = false
    vim.bo[buf].buflisted = false
    vim.bo[buf].modifiable = true
    preview.buf, preview.path = buf, nil
    explorer.preview = preview
  end

  if preview.path ~= meta.path then
    preview.path = meta.path
    local lines, icon_meta, hl_meta = read_preview_lines(meta.path, max_height, explorer)
    vim.bo[preview.buf].modifiable = true
    vim.api.nvim_buf_set_lines(preview.buf, 0, -1, false, lines)
    pcall(vim.api.nvim_buf_clear_namespace, preview.buf, ns_preview_sign, 0, -1)
    pcall(vim.api.nvim_buf_clear_namespace, preview.buf, ns_preview_hl, 0, -1)
    if meta.is_dir and explorer.opts.content.icons ~= false and icon_meta ~= nil then
      for lnum, icon_data in ipairs(icon_meta) do
        if icon_data.icon ~= nil and icon_data.icon ~= '' then
          pcall(vim.api.nvim_buf_set_extmark, preview.buf, ns_preview_sign, lnum - 1, 0, {
            sign_text = icon_data.icon,
            sign_hl_group = icon_data.hl or 'FilessFileIcon',
            priority = 10,
          })
        end
      end
    end
    if hl_meta ~= nil then
      -- hl_meta can have holes (only pending entries are highlighted), so
      -- ipairs would stop at the first nil slot.
      for lnum = 1, #lines do
        local line_hl = hl_meta[lnum]
        if line_hl ~= nil then
          pcall(vim.api.nvim_buf_set_extmark, preview.buf, ns_preview_hl, lnum - 1, 0, {
            line_hl_group = line_hl,
            priority = 20,
          })
        end
      end
    end
    local filetype = ''
    if not meta.is_dir then
      local ok, ft = pcall(vim.filetype.match, { filename = meta.path })
      if ok and ft ~= nil then filetype = ft end
    end
    vim.bo[preview.buf].filetype = filetype
    vim.bo[preview.buf].modifiable = false
  end

  local preview_height = math.max(1, math.min(max_height, vim.api.nvim_buf_line_count(preview.buf)))
  if not is_valid_win(preview.win) then
    local preview_win = vim.api.nvim_open_win(preview.buf, false, {
      relative = 'editor',
      row = win_config.row,
      col = preview_col,
      width = preview_width,
      height = preview_height,
      style = 'minimal',
      border = explorer.opts.windows.border,
      title = { { ' Preview ', 'FilessTitle' } },
      title_pos = 'center',
      focusable = false,
      zindex = 49,
    })
    vim.wo[preview_win].signcolumn = 'no'
    vim.wo[preview_win].statuscolumn = ''
    vim.wo[preview_win].number = false
    vim.wo[preview_win].relativenumber = false
    vim.wo[preview_win].wrap = false
    vim.wo[preview_win].cursorline = false
    vim.wo[preview_win].winhighlight = 'Normal:FilessNormal,FloatBorder:FilessBorder,FloatTitle:FilessTitle'
    preview.win = preview_win
  else
    if vim.api.nvim_win_get_buf(preview.win) ~= preview.buf then
      pcall(vim.api.nvim_win_set_buf, preview.win, preview.buf)
    end
    local config = vim.api.nvim_win_get_config(preview.win)
    config.row, config.col = win_config.row, preview_col
    config.width, config.height = preview_width, preview_height
    pcall(vim.api.nvim_win_set_config, preview.win, config)
  end

  local show_gutter = meta.is_dir and explorer.opts.content.icons ~= false
  vim.wo[preview.win].signcolumn = show_gutter and 'yes:1' or 'no'
  vim.wo[preview.win].statuscolumn = show_gutter and '%s' or ''
  vim.wo[preview.win].spell = false
  vim.wo[preview.win].winhighlight =
    'Normal:FilessNormal,FloatBorder:FilessBorder,FloatTitle:FilessTitle,SignColumn:FilessSignColumn'
end

local function ensure_preview_window(explorer)
  M.update_preview(explorer)
end

M.update_window_titles = function(explorer)
  explorer = get_explorer(explorer)
  if explorer == nil then return end
  for depth, win in pairs(explorer.win_by_depth) do
    if is_valid_win(win) then
      local path = explorer.branch[depth]
      if path ~= nil then
        set_title(win, title_for(explorer, path), depth == explorer.depth_focus and 'FilessTitleFocused' or 'FilessTitle')
      end
      set_window_hl(win, depth == explorer.depth_focus)
    end
  end
end

local function ensure_view(explorer, path)
  local view = view_mod.ensure(explorer, path)
  return view
end

M.ensure_windows = function(explorer, opts)
  explorer = get_explorer(explorer)
  if explorer == nil or explorer.closing then return end
  if #explorer.branch == 0 then return end

  if not (opts ~= nil and opts.skip_sync) then
    for depth = 1, #explorer.branch - 1 do M.sync_cursor_and_branch(explorer, depth) end
  end
  if #explorer.branch == 0 then return end

  local tabline, max_height = window_height()
  local depth_focus = focused_depth(explorer)
  explorer.depth_focus = depth_focus

  local border = border_width(explorer)
  local max_content = math.max(1, vim.o.columns - border)
  local focus_w = math.min(explorer.opts.windows.width_focus, max_content)
  local nofocus_w = math.min(explorer.opts.windows.width_nofocus, max_content)
  local preview_w = explorer.opts.windows.preview and math.min(explorer.opts.windows.width_preview, max_content) or 0

  local max_screen = 1
  local remaining = vim.o.columns - (focus_w + border) - (preview_w > 0 and (preview_w + border) or 0)
  if remaining >= 0 then max_screen = 1 + math.floor(remaining / (nofocus_w + border)) end
  max_screen = math.max(1, max_screen)
  local n_panes = math.min(#explorer.branch, explorer.opts.windows.max_number or math.huge, max_screen)
  n_panes = math.max(1, math.floor(n_panes))

  local to = math.min(#explorer.branch, math.floor(depth_focus + 0.5 * n_panes))
  local from = math.max(1, to - n_panes + 1)
  to = math.min(#explorer.branch, from + n_panes - 1)

  local col = 0
  local wanted = {}
  for depth = from, to do
    local path = explorer.branch[depth]
    local view = ensure_view(explorer, path)
    local width = depth == depth_focus and focus_w or nofocus_w
    wanted[depth] = { view = view, width = width, col = col }
    col = col + width + border
  end

  for depth, win in pairs(explorer.win_by_depth) do
    if not is_valid_win(win) or depth < from or depth > to then
      -- Remove from the map *before* closing: WinClosed runs synchronously
      -- and must not interpret an intentional layout change as the user
      -- closing the explorer.
      explorer.win_by_depth[depth] = nil
      if is_valid_win(win) then pcall(vim.api.nvim_win_close, win, true) end
    end
  end

  for depth = from, to do
    local data = wanted[depth]
    local win = explorer.win_by_depth[depth]
    local height = content_height(data.view, max_height)
    if not is_valid_win(win) then
      win = create_window(explorer, data.view, depth, tabline, data.col, data.width, height)
      explorer.win_by_depth[depth] = win
    else
      if vim.api.nvim_win_get_buf(win) ~= data.view.buf then
        vim.api.nvim_win_set_buf(win, data.view.buf)
      end
      local config = vim.api.nvim_win_get_config(win)
      config.row, config.col = tabline, data.col
      config.width, config.height = data.width, height
      pcall(vim.api.nvim_win_set_config, win, config)
    end
  end

  explorer.windows = {}
  for depth = from, to do
    table.insert(explorer.windows, { depth = depth, win = explorer.win_by_depth[depth] })
  end

  M.update_window_titles(explorer)
  ensure_preview_window(explorer)
end

M.update_window_heights = function(explorer, changed_path)
  explorer = get_explorer(explorer)
  if explorer == nil or explorer.closing then return end
  local tabline, max_height = window_height()
  for depth, win in pairs(explorer.win_by_depth) do
    if is_valid_win(win) then
      local view = explorer.views[explorer.branch[depth]]
      if view ~= nil and view_mod.is_valid_buf(view.buf) then
        local height = content_height(view, max_height)
        local config = vim.api.nvim_win_get_config(win)
        if config.height ~= height or config.row ~= tabline then
          config.row, config.height = tabline, height
          pcall(vim.api.nvim_win_set_config, win, config)
        end

        -- Growing a window while the cursor is on the last line can leave
        -- topline beyond the valid range, exposing blank rows until a scroll.
        local line_count = vim.api.nvim_buf_line_count(view.buf)
        local max_topline = math.max(1, line_count - height + 1)
        local info = vim.fn.getwininfo(win)[1]
        if info ~= nil and info.topline > max_topline then
          vim.api.nvim_win_call(win, function()
            vim.fn.winrestview({ topline = max_topline })
          end)
        end
      end
    end
  end
  if changed_path ~= nil and explorer.preview ~= nil and explorer.preview.path ~= nil and util.norm(explorer.preview.path) == util.norm(changed_path) then
    explorer.preview.path = nil
  end
  M.update_preview(explorer)
end

local function focus_window(explorer)
  local win = explorer.win_by_depth[explorer.depth_focus]
  if is_valid_win(win) then
    pcall(vim.api.nvim_set_current_win, win)
  end
end

local function set_view_cursor(win, view)
  if not is_valid_win(win) or view == nil or not view_mod.is_valid_buf(view.buf) then return end
  local lines = vim.api.nvim_buf_get_lines(view.buf, 0, -1, false)
  local cursor = view.cursor or { 1, 0 }
  local lnum = clamp(cursor[1] or 1, 1, math.max(1, #lines))
  local line = lines[lnum] or ''
  local col = math.min(cursor[2] or 0, math.max(0, #line - 1))
  pcall(vim.api.nvim_win_set_cursor, win, { lnum, col })
  view.cursor = { lnum, col }
end

M.set_depth = function(explorer, depth, opts)
  explorer = get_explorer(explorer)
  if explorer == nil then return end
  opts = opts or {}
  depth = clamp(depth or explorer.depth_focus, 1, #explorer.branch)
  explorer.depth_focus = depth
  M.ensure_windows(explorer)
  if opts.focus ~= false then focus_window(explorer) end
  M.update_preview(explorer)
  M.update_window_titles(explorer)
end

M.refresh_decorations = function(explorer)
  explorer = get_explorer(explorer)
  if explorer == nil then return end
  for _, view in pairs(explorer.views) do
    if view_mod.is_valid_buf(view.buf) then
      view_mod.refresh_meta(explorer, view)
      view_mod.decorate(explorer, view)
    end
  end
end

M.current_view = function(explorer)
  explorer = get_explorer(explorer)
  if explorer == nil then return nil end
  return explorer.views[explorer.branch[explorer.depth_focus]]
end

M.current_entry = function(explorer)
  return view_mod.entry_at_cursor(get_explorer(explorer))
end

local function ensure_target_window(explorer)
  if is_valid_win(explorer.target_window) then return end
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(explorer.tabpage)) do
    if is_valid_win(win) and state.explorer_by_win(win) == nil then
      local config = vim.api.nvim_win_get_config(win)
      if config.relative == '' then
        explorer.target_window = win
        return
      end
    end
  end
  explorer.target_window = nil
end

M.open_file = function(path, close_after)
  local explorer = get_explorer()
  if explorer == nil or path == nil then return end
  ensure_target_window(explorer)
  if explorer.target_window == nil then
    util.notify('No target window to open file', vim.log.levels.ERROR)
    return
  end
  local ok, err = pcall(function()
    vim.api.nvim_win_call(explorer.target_window, function()
      vim.cmd('edit ' .. util.escape(path))
    end)
  end)
  if not ok then
    util.notify('Could not open file: ' .. tostring(err), vim.log.levels.ERROR)
    return
  end
  if close_after then M.close() end
end

M.go_in = function(opts)
  opts = opts or {}
  local explorer = get_explorer()
  if explorer == nil then return end
  local meta, view, lnum = view_mod.entry_at_cursor(explorer)
  if meta == nil or meta.is_blank then return end

  if meta.is_dir then
    if meta.path == nil or not util.is_dir(meta.path) then
      util.notify('Directory does not exist yet; synchronize first', vim.log.levels.WARN)
      return
    end
    local depth = explorer.depth_focus
    if explorer.branch[depth + 1] ~= meta.path then
      explorer.branch[depth + 1] = meta.path
      for index = depth + 2, #explorer.branch do explorer.branch[index] = nil end
    end
    explorer.depth_focus = depth + 1
    M.ensure_windows(explorer)
    M.refresh_decorations(explorer)
    focus_window(explorer)
    M.update_preview(explorer)
    return
  end

  if meta.path == nil then
    util.notify('File does not exist yet; synchronize first', vim.log.levels.WARN)
    return
  end
  M.open_file(meta.path, opts.close_on_file == true)
end

M.go_out = function()
  local explorer = get_explorer()
  if explorer == nil or explorer.depth_focus <= 1 then return end
  explorer.depth_focus = explorer.depth_focus - 1
  M.ensure_windows(explorer)
  M.refresh_decorations(explorer)
  focus_window(explorer)
  M.update_preview(explorer)
end

M.go_out_plus = function()
  local explorer = get_explorer()
  if explorer == nil then return end
  if explorer.depth_focus > 1 then explorer.depth_focus = explorer.depth_focus - 1 end
  for index = explorer.depth_focus + 1, #explorer.branch do explorer.branch[index] = nil end
  M.ensure_windows(explorer)
  M.refresh_decorations(explorer)
  focus_window(explorer)
  M.update_preview(explorer)
end

M.trim_left = function(explorer)
  explorer = get_explorer(explorer)
  if explorer == nil or explorer.depth_focus <= 1 then return end

  local focused_view = explorer.views[explorer.branch[explorer.depth_focus]]
  local focused_win = explorer.win_by_depth[explorer.depth_focus]
  if focused_view ~= nil and is_valid_win(focused_win) then
    focused_view.cursor = vim.api.nvim_win_get_cursor(focused_win)
  end

  local branch = {}
  for index = explorer.depth_focus, #explorer.branch do table.insert(branch, explorer.branch[index]) end
  explorer.branch = branch
  explorer.depth_focus = 1

  M.ensure_windows(explorer, { skip_sync = true })
  M.refresh_decorations(explorer)
  local win = explorer.win_by_depth[1]
  set_view_cursor(win, focused_view)
  -- Reassert the focus after window/autocmd churn from closing the left side.
  explorer.depth_focus = 1
  if is_valid_win(win) then pcall(vim.api.nvim_set_current_win, win) end
  M.update_preview(explorer)
  M.update_window_titles(explorer)
end

M.trim_right = function(explorer)
  explorer = get_explorer(explorer)
  if explorer == nil then return end
  for index = #explorer.branch, explorer.depth_focus + 1, -1 do explorer.branch[index] = nil end
  M.ensure_windows(explorer, { skip_sync = true })
  M.refresh_decorations(explorer)
  focus_window(explorer)
  M.update_preview(explorer)
  M.update_window_titles(explorer)
end

M.reset = function(explorer)
  explorer = get_explorer(explorer)
  if explorer == nil then return end
  explorer.branch = { explorer.anchor }
  explorer.depth_focus = 1
  for _, view in pairs(explorer.views) do view.cursor = { 1, 0 } end
  local ok_selection, selection = pcall(require, 'filess.selection')
  if ok_selection then selection.clear(explorer) end

  M.ensure_windows(explorer)
  M.refresh_decorations(explorer)
  focus_window(explorer)
  set_view_cursor(explorer.win_by_depth[1], explorer.views[explorer.anchor])
  M.update_preview(explorer)
  M.update_window_titles(explorer)
end

M.set_branch = function(paths, opts)
  local explorer = get_explorer()
  if explorer == nil then return end
  opts = opts or {}
  local branch = {}
  for _, path in ipairs(paths) do
    path = util.norm(path)
    if path ~= nil and util.is_dir(path) then table.insert(branch, path) end
  end
  if #branch == 0 then return end
  explorer.branch = branch
  explorer.depth_focus = clamp(opts.depth_focus or #branch, 1, #branch)
  M.ensure_windows(explorer)
  M.refresh_decorations(explorer)
  focus_window(explorer)
  M.update_preview(explorer)
end

local function rebase_path(path, from, to)
  if path == from then return to end
  if util.is_under(from, path) then return to .. path:sub(#from + 1) end
  return path
end

M.rebase = function(explorer, from, to)
  explorer = get_explorer(explorer)
  if explorer == nil then return end
  from, to = util.norm(from), util.norm(to)
  for index, path in ipairs(explorer.branch) do
    explorer.branch[index] = rebase_path(path, from, to)
  end
  explorer.anchor = rebase_path(explorer.anchor, from, to)
  local views = {}
  for path, view in pairs(explorer.views) do
    local new_path = rebase_path(path, from, to)
    view.path = new_path
    if is_valid_buf(view.buf) then
      pcall(vim.api.nvim_buf_set_name, view.buf, string.format('filess://%d/%s', view.buf, new_path))
    end
    views[new_path] = view
  end
  explorer.views = views
end

M.after_sync = function(explorer, actions, results)
  explorer = get_explorer(explorer)
  if explorer == nil then return end
  actions = actions or {}
  results = results or {}

  for index, action in ipairs(actions) do
    local result = results[index]
    if result ~= nil and result.ok and (action.action == 'move' or action.action == 'rename') then
      M.rebase(explorer, action.from, action.to)
    end
  end

  local last_valid = 0
  for depth, path in ipairs(explorer.branch) do
    local valid = util.is_dir(path)
    if valid and depth > 1 then valid = util.parent(path) == explorer.branch[depth - 1] end
    if valid then last_valid = depth else break end
  end
  if last_valid == 0 then
    util.notify('Anchor directory no longer exists', vim.log.levels.WARN)
    M.close({ force = true })
    return
  end
  for index = #explorer.branch, last_valid + 1, -1 do explorer.branch[index] = nil end
  explorer.depth_focus = clamp(explorer.depth_focus, 1, #explorer.branch)

  for path, view in pairs(explorer.views) do
    if not util.is_dir(path) then
      if is_valid_buf(view.buf) then pcall(vim.api.nvim_buf_delete, view.buf, { force = true }) end
      explorer.views[path] = nil
    end
  end

  ensure_target_window(explorer)
  M.ensure_windows(explorer)
  M.refresh_decorations(explorer)
  focus_window(explorer)
  M.update_preview(explorer)
end

M.refresh = function(explorer, opts)
  explorer = get_explorer(explorer)
  if explorer == nil then return end
  opts = opts or {}
  if not opts.force then
    local has_edits = false
    for _, view in pairs(explorer.views) do
      if view.edited then has_edits = true; break end
    end
    if has_edits then
      local choice = util.confirm('There are pending changes. Refresh and discard them?', '&Yes\n&No', 2)
      if choice ~= 1 then return end
    end
  end

  for path, view in pairs(explorer.views) do
    if util.is_dir(path) then
      view_mod.refresh(explorer, view)
    else
      if is_valid_buf(view.buf) then pcall(vim.api.nvim_buf_delete, view.buf, { force = true }) end
      explorer.views[path] = nil
    end
  end
  local last_valid = 0
  for depth, path in ipairs(explorer.branch) do
    local valid = util.is_dir(path)
    if valid and depth > 1 then valid = util.parent(path) == explorer.branch[depth - 1] end
    if valid then last_valid = depth else break end
  end
  if last_valid == 0 then
    util.notify('Anchor directory no longer exists', vim.log.levels.WARN)
    M.close({ tabpage = explorer.tabpage, force = true })
    return
  end
  for index = #explorer.branch, last_valid + 1, -1 do explorer.branch[index] = nil end
  explorer.depth_focus = clamp(explorer.depth_focus, 1, #explorer.branch)

  if explorer.preview ~= nil then explorer.preview.path = nil end
  local ok_clipboard, clipboard = pcall(require, 'filess.clipboard')
  if ok_clipboard then clipboard.reconcile(explorer) end
  M.ensure_windows(explorer)
  M.update_preview(explorer)
  local ok_status, status = pcall(require, 'filess.status')
  if ok_status then status.refresh(explorer) end
end

local function has_pending_changes(explorer)
  for _, view in pairs(explorer.views) do
    if view.edited then return true end
  end
  return false
end

M.close = function(opts)
  opts = opts or {}
  local tabpage = opts.tabpage or vim.api.nvim_get_current_tabpage()
  local explorer = state.get_explorer(tabpage)
  if explorer == nil then return nil end
  if explorer.closing then return false end

  if not opts.force and has_pending_changes(explorer) then
    local choice = util.confirm('There are pending file system actions. Close without synchronization?', '&Yes\n&No', 2)
    if choice ~= 1 then return false end
  end

  util.event('FilessExplorerClose', { explorer = explorer })
  explorer.closing = true
  local ok_status, status = pcall(require, 'filess.status')
  if ok_status then status.close(explorer) end

  close_preview(explorer)
  for depth, win in pairs(explorer.win_by_depth) do
    if is_valid_win(win) then pcall(vim.api.nvim_win_close, win, true) end
    explorer.win_by_depth[depth] = nil
  end
  explorer.windows = {}
  view_mod.cleanup(explorer)
  if explorer.augroup ~= nil then pcall(vim.api.nvim_del_augroup_by_id, explorer.augroup) end
  state.remove_explorer(tabpage)

  if is_valid_win(explorer.target_window) then
    pcall(vim.api.nvim_set_current_win, explorer.target_window)
  end
  if tabpage == vim.api.nvim_get_current_tabpage() then
    local ok_mouse, mouse = pcall(require, 'filess.mouse')
    if ok_mouse then mouse.update_popup_menu() end
  end
  explorer.closing = false
  return true
end

M.toggle = function(path, opts)
  if state.active() ~= nil then return M.close() end
  return M.open(path, opts)
end

local function setup_autocmds(explorer)
  local group = vim.api.nvim_create_augroup('FilessExplorer' .. explorer.tabpage, { clear = true })
  explorer.augroup = group

  vim.api.nvim_create_autocmd('WinEnter', {
    group = group,
    callback = function()
      if explorer.closing then return end
      local win = vim.api.nvim_get_current_win()
      local ex, depth = state.explorer_by_win(win)
      if ex ~= explorer then return end
      explorer.depth_focus = depth
      M.ensure_windows(explorer)
      M.update_preview(explorer)
      M.update_window_titles(explorer)
    end,
  })

  vim.api.nvim_create_autocmd('CursorMoved', {
    group = group,
    callback = function()
      if explorer.closing then return end
      local win = vim.api.nvim_get_current_win()
      local ex, depth = state.explorer_by_win(win)
      if ex ~= explorer then return end
      local data = state.view(vim.api.nvim_win_get_buf(win))
      if data ~= nil and data.view ~= nil then
        data.view.cursor = vim.api.nvim_win_get_cursor(win)
      end
      if M.sync_cursor_and_branch(explorer, depth) then M.ensure_windows(explorer) end
      if depth == explorer.depth_focus then M.update_preview(explorer) end
    end,
  })

  vim.api.nvim_create_autocmd('WinClosed', {
    group = group,
    callback = function(args)
      if explorer.closing then return end
      local closed = tonumber(args.match)
      if closed == nil then return end
      for _, win in pairs(explorer.win_by_depth) do
        if win == closed then
          vim.schedule(function()
            if not explorer.closing then M.close({ force = true }) end
          end)
          return
        end
      end
    end,
  })

  vim.api.nvim_create_autocmd('VimResized', {
    group = group,
    callback = function()
      if explorer.closing then return end
      M.ensure_windows(explorer)
      local ok_status, status = pcall(require, 'filess.status')
      if ok_status then status.refresh(explorer) end
    end,
  })
end

M.open = function(path, opts)
  path = util.abs(path or vim.fn.getcwd())
  local fs_type = util.type(path)
  if fs_type == nil then
    util.notify('Path does not exist: ' .. path, vim.log.levels.ERROR)
    return
  end

  local focus_name
  if fs_type ~= 'directory' then
    focus_name = util.base(path)
    path = util.parent(path)
    if not util.is_dir(path) then
      util.notify('Cannot open path: ' .. tostring(path), vim.log.levels.ERROR)
      return
    end
  end

  local tabpage = vim.api.nvim_get_current_tabpage()
  if state.get_explorer(tabpage) ~= nil then
    local closed = M.close()
    if closed == false then return nil end
  end

  local session_opts = require('filess.config').normalize(
    vim.tbl_deep_extend('force', vim.deepcopy(state.config), opts or {})
  )
  local explorer = {
    anchor = path,
    branch = { path },
    depth_focus = 1,
    views = {},
    windows = {},
    win_by_depth = {},
    target_window = vim.api.nvim_get_current_win(),
    tabpage = tabpage,
    opts = session_opts,
    clipboard = {
      entries = {},
      incremental = session_opts.options.incremental_clipboard == true,
    },
    status = {},
    selection = {},
    preview = {},
    closing = false,
  }
  state.set_explorer(explorer)
  setup_autocmds(explorer)

  M.ensure_windows(explorer)
  focus_window(explorer)

  if focus_name ~= nil then
    local view = explorer.views[path]
    if view ~= nil then
      for lnum, meta in ipairs(view.meta) do
        if meta.name == focus_name then
          local win = explorer.win_by_depth[1]
          if is_valid_win(win) then vim.api.nvim_win_set_cursor(win, { lnum, 0 }) end
          break
        end
      end
    end
  end

  M.update_preview(explorer)
  local ok_mouse, mouse = pcall(require, 'filess.mouse')
  if ok_mouse then mouse.update_popup_menu() end
  util.event('FilessExplorerOpen', { explorer = explorer })
  return explorer
end

M.get_explorer = function()
  return state.active()
end

M.get_state = function(explorer)
  explorer = get_explorer(explorer)
  if explorer == nil then return nil end
  local windows = {}
  for _, data in ipairs(explorer.windows or {}) do
    table.insert(windows, { win_id = data.win, path = explorer.branch[data.depth] })
  end
  return {
    anchor = explorer.anchor,
    branch = vim.deepcopy(explorer.branch),
    depth_focus = explorer.depth_focus,
    target_window = explorer.target_window,
    windows = windows,
  }
end

M.get_fs_entry = function(buf, lnum)
  buf = buf or vim.api.nvim_get_current_buf()
  lnum = lnum or vim.api.nvim_win_get_cursor(0)[1]
  local meta = view_mod.get_entry(buf, lnum)
  if meta == nil then return nil end
  return { fs_type = meta.is_dir and 'directory' or 'file', name = meta.name, path = meta.path }
end

return M
