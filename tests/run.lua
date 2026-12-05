local util = require('filess.util')

local failures = 0
local function check(condition, message)
  if condition then
    print('ok   ' .. message)
  else
    failures = failures + 1
    print('FAIL ' .. message)
  end
end

local function section(name)
  print('\n== ' .. name .. ' ==')
end

local function write_file(path, content)
  vim.fn.mkdir(vim.fs.dirname(path), 'p')
  vim.fn.writefile(vim.split(content or '', '\n'), path)
end

local function new_root(name)
  local root = util.join(vim.fn.tempname(), name)
  vim.fn.mkdir(root, 'p')
  return root
end

local function open(path)
  local ok, err = pcall(function() require('filess').close() end)
  local ex = require('filess').open(path)
  assert(ex ~= nil, 'failed to open ' .. tostring(path))
  return ex
end

local function current_view(ex)
  return require('filess.explorer').current_view(ex)
end

local function line_of(view, name)
  require('filess.view').refresh_meta(require('filess.state').active(), view)
  for lnum, meta in ipairs(view.meta) do
    if meta.name == name then return lnum, meta end
  end
end

local function focus_line(ex, view, name)
  local lnum, meta = line_of(view, name)
  assert(lnum ~= nil, 'missing entry ' .. tostring(name))
  local win = ex.win_by_depth[ex.depth_focus]
  vim.api.nvim_win_set_cursor(win, { lnum, 0 })
  return lnum, meta
end

local function go_in(ex, name)
  local view = current_view(ex)
  focus_line(ex, view, name)
  require('filess.explorer').go_in()
end

local function select_name(ex, name)
  local view = current_view(ex)
  local _, meta = focus_line(ex, view, name)
  require('filess.selection').set_only(ex, meta)
  return meta
end

local function sync_with_answer(answer, ex)
  local original = util.confirm
  local calls = 0
  util.confirm = function() calls = calls + 1; return answer end
  local ok = require('filess.sync').synchronize(ex)
  util.confirm = original
  return ok, calls
end

local function close(ex)
  local original = util.confirm
  util.confirm = function() return 1 end
  require('filess').close()
  util.confirm = original
end

require('filess').setup({
  windows = { preview = false, width_focus = 25, width_nofocus = 12 },
  clipboard = { width = 42 },
  options = { permanent_delete = true },
})
vim.o.columns = 120
vim.o.lines = 40

-- Opening, layout, statuscolumn icons, preview -------------------------------
section('open / layout / icons / preview')
do
  local root = new_root('open')
  write_file(root .. '/sub/x.lua', 'x')
  write_file(root .. '/a.txt', 'a')
  write_file(root .. '/b.txt', 'b')
  write_file(root .. '/c.md', 'c')
  local ex = open(root)
  check(ex.anchor == util.norm(root), 'anchor is the opened directory')
  check(#ex.branch == 1 and ex.depth_focus == 1, 'initial branch/depth')
  check(ex.views[root] ~= nil, 'root view exists')
  local lines = vim.api.nvim_buf_get_lines(ex.views[root].buf, 0, -1, false)
  check(#lines == 4, 'root has four buffer lines')
  check(lines[1]:match('^/%d+sub$') ~= nil, 'directory line uses hidden path id')

  local win = ex.win_by_depth[1]
  check(vim.wo[win].statuscolumn == '%@v:lua.FilessGutterClick@%s', 'gutter is clickable statuscolumn')
  local signs = vim.api.nvim_buf_get_extmarks(ex.views[root].buf, -1, 0, -1, { details = true })
  local n_signs = 0
  for _, mark in ipairs(signs) do if mark[4].sign_text ~= nil then n_signs = n_signs + 1 end end
  check(n_signs == 4, 'one gutter icon per entry')

  -- Two columns fit on a 120-column screen.
  go_in(ex, 'sub')
  check(#ex.windows == 2, 'parent and child columns are visible')
  require('filess.explorer').go_out()

  -- Directory preview has gutter icons.
  ex.opts.windows.preview = true
  vim.api.nvim_win_set_cursor(win, { 1, 0 })
  require('filess.explorer').update_preview(ex)
  check(ex.preview.win ~= nil and ex.preview.path == util.norm(root .. '/sub'), 'preview points at selected directory')
  check(vim.wo[ex.preview.win].statuscolumn == '%s', 'directory preview has a sign gutter')
  local dir_signs = vim.api.nvim_buf_get_extmarks(ex.preview.buf, -1, 0, -1, { details = true })
  local n_dir_signs = 0
  for _, mark in ipairs(dir_signs) do if mark[4].sign_text ~= nil then n_dir_signs = n_dir_signs + 1 end end
  check(n_dir_signs == 1, 'directory preview shows entry icons')

  -- File preview uses the full width without a gutter.
  vim.api.nvim_win_set_cursor(win, { 2, 0 })
  require('filess.explorer').update_preview(ex)
  check(ex.preview.win ~= nil and ex.preview.path == util.norm(root .. '/a.txt'), 'preview points at selected file')
  check(vim.wo[ex.preview.win].statuscolumn == '' and vim.wo[ex.preview.win].signcolumn == 'no',
    'file preview does not reserve a sign gutter')
  local file_signs = vim.api.nvim_buf_get_extmarks(ex.preview.buf, -1, 0, -1, { details = true })
  local n_file_signs = 0
  for _, mark in ipairs(file_signs) do if mark[4].sign_text ~= nil then n_file_signs = n_file_signs + 1 end end
  check(n_file_signs == 0, 'file preview clears directory icons')
  local preview_lines = vim.api.nvim_buf_get_lines(ex.preview.buf, 0, -1, false)
  check(preview_lines[1] == 'a', 'preview shows file contents')
  close(ex)
end

-- Create / rename / delete via buffer edits ---------------------------------
section('create / rename / delete')
do
  local root = new_root('sync')
  write_file(root .. '/a.txt', 'a')
  write_file(root .. '/b.txt', 'b')
  write_file(root .. '/c.md', 'c')
  local ex = open(root)
  local view = ex.views[root]
  local lines = vim.api.nvim_buf_get_lines(view.buf, 0, -1, false)
  check(#lines == 3, 'three entries before edits')
  local a_id = lines[1]:match('^/(%d+)')
  local c_id = lines[3]:match('^/(%d+)')
  vim.api.nvim_buf_set_lines(view.buf, 0, -1, false, {
    '/' .. a_id .. 'aa.txt',
    '/' .. c_id .. 'c.md',
    'new.txt',
    'newdir/',
    'newdir/inner.txt',
  })
  local ok, calls = sync_with_answer(1, ex)
  check(ok == true, 'synchronize applied edits')
  check(calls == 1, 'delete confirmation was shown once')
  check(util.exists(root .. '/aa.txt'), 'rename target exists')
  check(not util.exists(root .. '/a.txt'), 'rename source removed')
  check(not util.exists(root .. '/b.txt'), 'deleted file removed')
  check(util.exists(root .. '/new.txt'), 'new file created')
  check(util.exists(root .. '/newdir'), 'new directory created')
  check(util.exists(root .. '/newdir/inner.txt'), 'nested file created')
  close(ex)
end

-- Cross-directory cut/paste (incremental clipboard) -------------------------
section('cross-directory cut and paste')
do
  local root = new_root('clip')
  write_file(root .. '/src/a.txt', 'a')
  write_file(root .. '/src/b.txt', 'b')
  write_file(root .. '/src/c.md', 'c')
  vim.fn.mkdir(root .. '/src/dst', 'p')
  local ex = open(root .. '/src')

  select_name(ex, 'a.txt')
  require('filess.clipboard').cut(ex)
  select_name(ex, 'c.md')
  require('filess.clipboard').cut(ex)
  check(#require('filess.clipboard').get_entries(ex) == 2, 'two cut entries collected across edits')
  local src_lines = vim.api.nvim_buf_get_lines(ex.views[ex.anchor].buf, 0, -1, false)
  check(#src_lines == 2, 'cut entries removed from source buffer')

  go_in(ex, 'dst')
  require('filess.clipboard').paste(ex)
  local dst = current_view(ex)
  local dst_lines = vim.api.nvim_buf_get_lines(dst.buf, 0, -1, false)
  check(#dst_lines == 2, 'two lines pasted into target directory')

  local ok, calls = sync_with_answer(1, ex)
  check(ok == true, 'cross-directory sync applied')
  check(calls == 0, 'moves do not ask for delete confirmation')
  check(util.exists(root .. '/src/b.txt'), 'unselected file stays in source')
  check(not util.exists(root .. '/src/a.txt') and util.exists(root .. '/src/dst/a.txt'), 'first cut file moved')
  check(not util.exists(root .. '/src/c.md') and util.exists(root .. '/src/dst/c.md'), 'second cut file moved')
  check(#require('filess.clipboard').get_entries(ex) == 0, 'cut entries consumed after sync')
  close(ex)
end

-- Buffer-local keymaps -------------------------------------------------------
section('dd / p keymaps')
do
  local root = new_root('keymap')
  write_file(root .. '/a.txt', 'a')
  write_file(root .. '/b.txt', 'b')
  local ex = open(root)
  local view = ex.views[root]
  local win = ex.win_by_depth[1]
  vim.api.nvim_set_current_win(win)
  vim.api.nvim_win_set_cursor(win, { 1, 0 })
  vim.api.nvim_feedkeys('dd', 'x', false)
  vim.wait(50)
  check(#require('filess.clipboard').get_entries(ex) == 1, 'dd mapping cuts current line')
  check(#vim.api.nvim_buf_get_lines(view.buf, 0, -1, false) == 1, 'dd removes the line')
  vim.api.nvim_feedkeys('p', 'x', false)
  vim.wait(50)
  check(#require('filess.clipboard').get_entries(ex) == 0, 'p mapping returns paste-back cut')
  check(#vim.api.nvim_buf_get_lines(view.buf, 0, -1, false) == 2, 'p restores the line')
  close(ex)
end

-- Visual line selection ------------------------------------------------------
section('visual selection cut')
do
  local root = new_root('visual')
  write_file(root .. '/a.txt', 'a')
  write_file(root .. '/b.txt', 'b')
  write_file(root .. '/c.txt', 'c')
  local ex = open(root)
  local view = ex.views[root]
  local win = ex.win_by_depth[1]
  vim.api.nvim_win_set_cursor(win, { 1, 0 })
  vim.api.nvim_feedkeys('Vj', 'x', false)
  vim.wait(20)
  vim.api.nvim_feedkeys('d', 'x', false)
  vim.wait(50)
  local lines = vim.api.nvim_buf_get_lines(view.buf, 0, -1, false)
  check(#require('filess.clipboard').get_entries(ex) == 2, 'visual d cuts both selected lines')
  check(#lines == 1 and lines[1]:find('c.txt') ~= nil, 'visual cut removes selected lines from buffer')
  close(ex)
end

-- Paste back into the source directory ---------------------------------------
section('paste cut back into source')
do
  local root = new_root('return')
  write_file(root .. '/a.txt', 'a')
  write_file(root .. '/b.txt', 'b')
  local ex = open(root)
  select_name(ex, 'a.txt')
  require('filess.clipboard').cut(ex)
  require('filess.clipboard').paste(ex)
  check(#require('filess.clipboard').get_entries(ex) == 0, 'pasting a cut back consumes the pending cut')
  local ok = sync_with_answer(1, ex)
  check(ok == true, 'paste-back sync completes')
  check(util.exists(root .. '/a.txt'), 'source file still exists after paste-back')
  local lines = vim.api.nvim_buf_get_lines(ex.views[root].buf, 0, -1, false)
  check(#lines == 2, 'source line is back in the buffer')
  close(ex)
end

-- Target conflicts are never overwritten -------------------------------------
section('target conflicts')
do
  local root = new_root('conflict')
  write_file(root .. '/src/a.txt', 'source')
  write_file(root .. '/src/dst/a.txt', 'target')
  local ex = open(root .. '/src')
  select_name(ex, 'a.txt')
  require('filess.clipboard').cut(ex)
  go_in(ex, 'dst')
  require('filess.clipboard').paste(ex)
  local ok = sync_with_answer(1, ex)
  check(ok == true, 'sync completes even when one action fails')
  local target_content = table.concat(vim.fn.readfile(root .. '/src/dst/a.txt'), '\n')
  check(target_content == 'target', 'existing target is not overwritten')
  check(util.exists(root .. '/src/a.txt'), 'failed move restores source after refresh')
  close(ex)
end

-- Recursive directory copy ---------------------------------------------------
section('recursive directory copy')
do
  local root = new_root('dircopy')
  write_file(root .. '/src/dir/sub/file.txt', 'file')
  vim.fn.mkdir(root .. '/src/dst', 'p')
  local ex = open(root .. '/src')
  select_name(ex, 'dir')
  require('filess.clipboard').copy(ex)
  go_in(ex, 'dst')
  require('filess.clipboard').paste(ex)
  local ok = sync_with_answer(1, ex)
  check(ok == true, 'directory copy sync applied')
  check(util.exists(root .. '/src/dir/sub/file.txt'), 'directory copy keeps source tree')
  check(util.exists(root .. '/src/dst/dir/sub/file.txt'), 'directory copy creates nested target tree')
  close(ex)
end

-- Copy and clipboard panel ---------------------------------------------------
section('copy / clipboard panel / cancel move')
do
  local root = new_root('copy')
  write_file(root .. '/src/a.txt', 'a')
  vim.fn.mkdir(root .. '/src/dst', 'p')
  local ex = open(root .. '/src')

  select_name(ex, 'a.txt')
  require('filess.clipboard').copy(ex)
  local entries = require('filess.clipboard').get_entries(ex)
  check(#entries == 1 and entries[1].op == 'copy', 'copy entry recorded')

  require('filess.clipboard').toggle_panel(ex)
  check(ex.clipboard.panel.win ~= nil, 'clipboard panel opens')
  local panel_lines = vim.api.nvim_buf_get_lines(ex.clipboard.panel.buf, 0, -1, false)
  check(panel_lines[1]:find('%[copy%]') ~= nil, 'panel lists copy entry')
  require('filess.clipboard').close_panel(ex)

  go_in(ex, 'dst')
  require('filess.clipboard').paste(ex)
  local ok = sync_with_answer(1, ex)
  check(ok == true, 'copy sync applied')
  check(util.exists(root .. '/src/a.txt'), 'copy keeps source')
  check(util.exists(root .. '/src/dst/a.txt'), 'copy creates target')
  check(#require('filess.clipboard').get_entries(ex) == 1, 'copy entry remains reusable after sync')

  -- Cut + paste + remove entry must undo the move.
  require('filess.explorer').set_depth(ex, 1, { focus = true })
  select_name(ex, 'a.txt')
  require('filess.clipboard').cut(ex)
  require('filess.explorer').set_depth(ex, 2, { focus = true })
  require('filess.clipboard').paste(ex)
  local after_paste = vim.api.nvim_buf_get_lines(current_view(ex).buf, 0, -1, false)
  check(#after_paste >= 1, 'cut item pasted')
  local cut_index
  for index, entry in ipairs(require('filess.clipboard').get_entries(ex)) do
    if entry.op == 'cut' then cut_index = index end
  end
  check(cut_index ~= nil, 'cut entry still tracked as pending')
  check(require('filess.clipboard').remove_entry(ex, cut_index) == true, 'remove pending cut entry')
  check(util.exists(root .. '/src/a.txt'), 'removing cut entry restores source file line')
  local src_view = ex.views[ex.anchor]
  local _, meta = line_of(src_view, 'a.txt')
  check(meta ~= nil, 'source line restored in buffer')
  close(ex)
end

-- Undo reconciliation --------------------------------------------------------
section('clipboard reconciles with undo')
do
  local root = new_root('undoclip')
  write_file(root .. '/src/a.txt', 'a')
  vim.fn.mkdir(root .. '/src/dst', 'p')
  local ex = open(root .. '/src')
  select_name(ex, 'a.txt')
  require('filess.clipboard').cut(ex)
  local entry = require('filess.clipboard').get_entries(ex)[1]
  local src = ex.views[ex.anchor]
  go_in(ex, 'dst')
  require('filess.clipboard').paste(ex)
  local dst = current_view(ex)
  check(#vim.api.nvim_buf_get_lines(dst.buf, 0, -1, false) == 1, 'target line exists before undo')

  -- Simulate `u` restoring the source line.
  require('filess.explorer').set_depth(ex, 1, { focus = true })
  require('filess.view').insert_line(ex, src, entry.line, entry.is_dir)
  require('filess.clipboard').reconcile(ex)
  check(#require('filess.clipboard').get_entries(ex) == 0, 'source undo removes cut entry')
  check(#vim.api.nvim_buf_get_lines(dst.buf, 0, -1, false) == 0 or
    vim.api.nvim_buf_get_lines(dst.buf, 0, -1, false)[1] == '', 'source undo removes pasted target line')
  check(line_of(src, 'a.txt') ~= nil, 'source line stays restored')
  close(ex)
end

-- Right-click menu paste -----------------------------------------------------
section('mouse context menu paste')
do
  local root = new_root('menupaste')
  write_file(root .. '/src/a.txt', 'a')
  vim.fn.mkdir(root .. '/src/dst', 'p')
  local ex = open(root .. '/src')
  select_name(ex, 'a.txt')
  require('filess.clipboard').copy(ex)
  go_in(ex, 'dst')
  local dst = current_view(ex)
  require('filess.mouse').open_menu(ex, { screenrow = 3, screencol = 20 }, dst.meta[1])
  local menu_win = vim.api.nvim_get_current_win()
  local menu_buf = vim.api.nvim_win_get_buf(menu_win)
  local menu_lines = vim.api.nvim_buf_get_lines(menu_buf, 0, -1, false)
  check(menu_lines[4]:find('Paste') ~= nil, 'context menu contains Paste')
  vim.api.nvim_win_set_cursor(menu_win, { 4, 0 })
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes('<CR>', true, false, true), 'x', false)
  vim.wait(50)
  local dst_lines = vim.api.nvim_buf_get_lines(dst.buf, 0, -1, false)
  check(#dst_lines == 1 and dst_lines[1]:find('a.txt') ~= nil, 'context menu Paste inserts clipboard entry')
  close(ex)
end

-- Clipboard panel layout, icons, focus --------------------------------------
section('clipboard panel layout')
do
  local root = new_root('panel')
  write_file(root .. '/a.txt', 'a')
  write_file(root .. '/b.txt', 'b')
  local ex = open(root)
  select_name(ex, 'a.txt')
  require('filess.clipboard').copy(ex)
  local focused = vim.api.nvim_get_current_win()
  require('filess.clipboard').toggle_panel(ex)
  local panel = ex.clipboard.panel
  local config = vim.api.nvim_win_get_config(panel.win)
  check(vim.api.nvim_get_current_win() == focused, 'opening clipboard does not steal focus')
  check(config.width == 42, 'clipboard width comes from setup')
  check(config.height == 1, 'clipboard height follows content')
  check(config.row == 0 and config.col == vim.o.columns - 42 - 2, 'clipboard is anchored top-right')
  check(config.zindex == 40, 'clipboard is below explorer and preview windows')
  check(vim.wo[panel.win].signcolumn == 'yes:1' and vim.wo[panel.win].statuscolumn == '%s',
    'clipboard has an icon gutter')

  local function panel_sign_count()
    local marks = vim.api.nvim_buf_get_extmarks(panel.buf, -1, 0, -1, { details = true })
    local n = 0
    for _, mark in ipairs(marks) do if mark[4].sign_text ~= nil then n = n + 1 end end
    return n
  end
  check(panel_sign_count() == 1, 'clipboard shows an icon per entry')

  select_name(ex, 'b.txt')
  require('filess.clipboard').copy(ex)
  check(vim.api.nvim_win_get_height(panel.win) == 2, 'clipboard height grows with entries')
  check(panel_sign_count() == 2, 'clipboard icons grow with entries')

  require('filess.clipboard').close_panel(ex)
  check(vim.api.nvim_get_current_win() == focused, 'closing an unfocused clipboard keeps focus')
  close(ex)
end

-- Delete confirmation "No" restores the source -------------------------------
section('delete confirmation / cancel')
do
  local root = new_root('delno')
  write_file(root .. '/a.txt', 'a')
  write_file(root .. '/b.txt', 'b')
  local ex = open(root)
  select_name(ex, 'b.txt')
  require('filess.clipboard').cut(ex)
  local ok, calls = sync_with_answer(2, ex)
  check(ok == false, 'sync returns false when discarded')
  check(calls == 1, 'delete confirmation was shown')
  check(util.exists(root .. '/b.txt'), 'file is not deleted on No')
  local _, meta = line_of(ex.views[root], 'b.txt')
  check(meta ~= nil, 'buffer line restored on No')
  check(#require('filess.clipboard').get_entries(ex) == 0, 'cut clipboard reconciled on No')
  close(ex)
end

-- Mouse handlers (with a mocked getmousepos) --------------------------------
section('mouse click / double click / gutter click')
do
  local root = new_root('mouse')
  write_file(root .. '/sub/x.lua', 'x')
  write_file(root .. '/a.txt', 'a')
  write_file(root .. '/b.txt', 'b')
  local ex = open(root)
  local win = ex.win_by_depth[1]
  local original_getmousepos = vim.fn.getmousepos

  local function mock(line, col)
    vim.fn.getmousepos = function()
      return { winid = win, line = line, column = col or 1, screenrow = line + 1, screencol = col or 1 }
    end
  end

  mock(2, 2)
  require('filess.mouse').on_click(1, false, false)
  check(vim.api.nvim_win_get_cursor(win)[1] == 2, 'single click moves cursor')
  check(next(ex.selection) ~= nil, 'single click selects entry')

  mock(3, 2)
  require('filess.mouse').on_click(1, true, false)
  local selected = 0
  for _ in pairs(ex.selection) do selected = selected + 1 end
  check(selected == 2, 'ctrl-click extends selection')

  require('filess.selection').clear(ex)
  mock(1, 2)
  require('filess.mouse').on_click(2, false, false)
  check(#ex.branch == 2 and ex.branch[2] == util.norm(root .. '/sub'), 'double click enters directory')

  local child = ex.win_by_depth[2]
  vim.fn.getmousepos = function()
    return { winid = child, line = 1, column = 1, screenrow = 2, screencol = 2 }
  end
  require('filess.statuscolumn').click(0, 1, 'l', ' ')
  check(ex.depth_focus == 2 and next(ex.selection) ~= nil, 'gutter click selects child entry')

  -- Click the parent column to go back.
  vim.fn.getmousepos = function()
    return { winid = win, line = 1, column = 2, screenrow = 2, screencol = 2 }
  end
  require('filess.mouse').on_click(1, false, false)
  check(ex.depth_focus == 1, 'clicking a parent column goes back')

  -- Clicking another parent entry must close the stale child column.
  mock(2, 2)
  require('filess.mouse').on_click(1, false, false)
  check(#ex.branch == 1 and ex.win_by_depth[2] == nil, 'mouse click trims stale child column')

  vim.fn.getmousepos = original_getmousepos
  close(ex)
end

-- Moving the cursor after go_out closes the stale child column ---------------
section('cursor move trims stale child column')
do
  local root = new_root('trimchild')
  write_file(root .. '/one/a.txt', 'a')
  write_file(root .. '/two/b.txt', 'b')
  local ex = open(root)
  go_in(ex, 'one')
  check(ex.branch[2] == util.norm(root .. '/one'), 'child column is open')
  require('filess.explorer').go_out()
  check(ex.branch[2] == util.norm(root .. '/one'), 'go_out keeps the current child column initially')

  local parent_win = ex.win_by_depth[1]
  local root_view = ex.views[root]
  local two_lnum = line_of(root_view, 'two')
  vim.api.nvim_set_current_win(parent_win)
  vim.api.nvim_win_set_cursor(parent_win, { two_lnum, 0 })
  vim.api.nvim_exec_autocmds('CursorMoved', {})
  check(#ex.branch == 1, 'moving to another entry trims the child column')
  check(ex.win_by_depth[2] == nil and #ex.windows == 1, 'stale child window is closed')

  go_in(ex, 'two')
  check(ex.branch[2] == util.norm(root .. '/two'), 'can enter the new entry after trimming')
  close(ex)
end

-- Window height follows content ----------------------------------------------
section('adaptive window height')
do
  local root = new_root('height')
  write_file(root .. '/a.txt', 'a')
  write_file(root .. '/b.txt', 'b')
  local ex = open(root)
  local root_view = ex.views[root]
  local win = ex.win_by_depth[1]
  check(vim.api.nvim_win_get_height(win) == 2, 'window height starts at two entries')

  vim.api.nvim_buf_set_lines(root_view.buf, -1, -1, false, { 'c.txt' })
  require('filess.view').on_edit(ex, root_view)
  check(vim.api.nvim_win_get_height(win) == 3, 'window grows when a line is added')

  vim.api.nvim_buf_set_lines(root_view.buf, 2, 3, false, {})
  require('filess.view').on_edit(ex, root_view)
  check(vim.api.nvim_win_get_height(win) == 2, 'window shrinks when a line is removed')
  close(ex)
end

-- Switching to a different child directory reuses the column window ---------
section('switch child directory after go_out')
do
  local root = new_root('switch')
  write_file(root .. '/one/a.txt', 'a')
  write_file(root .. '/two/b.txt', 'b')
  local ex = open(root)
  go_in(ex, 'one')
  check(ex.branch[2] == util.norm(root .. '/one'), 'entered first child')
  require('filess.explorer').go_out()
  check(ex.depth_focus == 1, 'went back to parent')
  local ok, err = pcall(go_in, ex, 'two')
  check(ok, 'entering a different child does not fail: ' .. tostring(err))
  check(ex.branch[2] == util.norm(root .. '/two'), 'branch points at second child')
  local child_view = ex.views[util.norm(root .. '/two')]
  check(child_view ~= nil, 'second child has a view')
  check(vim.api.nvim_win_get_buf(ex.win_by_depth[2]) == child_view.buf, 'reused column shows the new child buffer')
  close(ex)
end

-- Rename a directory and rebase the open branch ------------------------------
section('directory rename rebases branch')
do
  local root = new_root('rename')
  write_file(root .. '/parent/src/sub/x.lua', 'x')
  local ex = open(root .. '/parent')
  local view = ex.views[ex.anchor]
  go_in(ex, 'src')
  check(#ex.branch == 2, 'entered child directory')
  require('filess.explorer').set_depth(ex, 1, { focus = true })
  require('filess.view').refresh_meta(ex, view)
  local lnum = line_of(view, 'src')
  local line = vim.api.nvim_buf_get_lines(view.buf, lnum - 1, lnum, false)[1]
  vim.api.nvim_buf_set_lines(view.buf, lnum - 1, lnum, false, { (line:gsub('src$', 'src2')) })
  local ok = sync_with_answer(1, ex)
  check(ok == true, 'directory rename sync applied')
  check(ex.branch[2] == util.norm(root .. '/parent/src2'), 'branch path rebased')
  check(util.exists(root .. '/parent/src2/sub/x.lua'), 'directory contents moved')
  check(not util.exists(root .. '/parent/src'), 'old directory gone')
  close(ex)
end

-- Loaded buffer names follow moves -------------------------------------------
section('loaded buffer rename on move')
do
  local root = new_root('bufrename')
  write_file(root .. '/src/a.txt', 'a')
  vim.fn.mkdir(root .. '/src/dst', 'p')
  local target = vim.fn.bufadd(root .. '/src/a.txt')
  vim.fn.bufload(target)
  local ex = open(root .. '/src')
  select_name(ex, 'a.txt')
  require('filess.clipboard').cut(ex)
  go_in(ex, 'dst')
  require('filess.clipboard').paste(ex)
  local ok = sync_with_answer(1, ex)
  check(ok == true, 'move with loaded buffer syncs')
  check(util.exists(root .. '/src/dst/a.txt'), 'file moved')
  check(util.norm(vim.api.nvim_buf_get_name(target)) == util.norm(root .. '/src/dst/a.txt'), 'loaded buffer name updated')
  close(ex)
end

-- File -> directory conversion ----------------------------------------------
section('file to directory conversion')
do
  local root = new_root('convert')
  write_file(root .. '/a', 'a')
  local ex = open(root)
  local view = ex.views[root]
  local lines = vim.api.nvim_buf_get_lines(view.buf, 0, -1, false)
  vim.api.nvim_buf_set_lines(view.buf, 0, -1, false, { (lines[1]:gsub('a$', 'a/')) })
  local ok = sync_with_answer(1, ex)
  check(ok == true, 'conversion sync applied')
  check(util.is_dir(root .. '/a'), 'file replaced by directory')
  close(ex)
end

print('')
if failures > 0 then
  print(string.format('%d test(s) failed', failures))
  vim.cmd('cq')
else
  print('ALL TESTS PASSED')
  vim.cmd('qa!')
end
