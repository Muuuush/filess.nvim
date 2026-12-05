local util = require('filess.util')

local copied_system_text
vim.g.clipboard = {
  name = 'filess-test',
  copy = {
    ['+'] = function(lines) copied_system_text = table.concat(lines, '\n') end,
    ['*'] = function() end,
  },
  paste = {
    ['+'] = function() return {}, 'v' end,
    ['*'] = function() return {}, 'v' end,
  },
}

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

local function open(path, opts)
  local ok, err = pcall(function() require('filess').close() end)
  local ex = require('filess').open(path, opts)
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

local function status_entry_line(ex)
  for _, line in ipairs(vim.api.nvim_buf_get_lines(ex.status.buf, 0, -1, false)) do
    if line:find('%[copy%]') or line:find('%[cut') then return line end
  end
end

local function line_hl(view, lnum)
  local result
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(view.buf, -1, { lnum - 1, 0 }, { lnum - 1, -1 },
    { details = true })) do
    if mark[4] ~= nil and mark[4].line_hl_group ~= nil then result = mark[4].line_hl_group end
  end
  return result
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
  windows = { preview = false, width_focus = 25, width_nofocus = 12, width_status = 42 },
  options = { permanent_delete = true },
})
vim.o.columns = 120
vim.o.lines = 40

-- Config defaults -----------------------------------------------------------
section('config defaults')
do
  local config = require('filess.config')
  check(config.defaults.windows.width_focus == 40, 'focused column default width is 40')
  check(config.defaults.windows.width_status == 40, 'status width defaults to 40')
  check(config.defaults.mappings.toggle_incremental == '+', 'incremental toggle defaults to +')
  check(config.defaults.mappings.clear_clipboard == '-', 'clipboard clear defaults to -')
  check(config.defaults.mappings.undo_pending == '_', 'undo pending defaults to _')
  check(config.defaults.options.incremental_clipboard == false, 'incremental clipboard defaults to off')
  check(config.defaults.mappings.trim_left == '<' and config.defaults.mappings.trim_right == '>',
    'trim mappings default to < and >')
  check(config.defaults.mappings.reset == '<BS>', 'reset defaults to Backspace')
end

-- Adaptive pending colors ---------------------------------------------------
section('adaptive pending colors')
do
  local colors = require('filess.colors')
  local function hl(name) return vim.api.nvim_get_hl(0, { name = name, link = false }) end
  local normal = hl('Normal')
  local copy_source = hl('FilessPendingCopySource')
  local move_source = hl('FilessPendingMoveSource')
  local target = hl('FilessPendingTarget')
  local status_copy = hl('FilessStatusCopy')
  local status_move = hl('FilessStatusMove')

  check(copy_source.bg ~= nil and copy_source.bg ~= normal.bg,
    'copy source has a tinted background')
  check(move_source.bg == copy_source.bg, 'copy and move sources share the blue background')
  check(copy_source.fg ~= move_source.fg, 'move source uses a different text color')
  check(target.bg ~= nil and target.bg ~= copy_source.bg,
    'copy/move target has a separate green background')
  check(target.fg ~= nil and status_copy.fg ~= nil and status_move.fg ~= nil,
    'pending target and change colors are defined')
  check(status_copy.bg == nil and status_move.bg == nil,
    'status change colors only set the foreground')

  local original = vim.api.nvim_get_hl(0, { name = 'DiffAdd', link = false })
  vim.api.nvim_set_hl(0, 'DiffAdd', vim.tbl_extend('force', original, { bg = 0x123456 }))
  vim.cmd('doautocmd ColorScheme')
  local target_after = hl('FilessPendingTarget')
  check(target_after.bg ~= target.bg, 'target color follows DiffAdd color-scheme changes')
  vim.api.nvim_set_hl(0, 'DiffAdd', original)
  colors.apply()
end

-- Path helpers ---------------------------------------------------------------
section('path helpers')
do
  local cwd = vim.fn.getcwd()
  check(util.abs(cwd) == util.norm(cwd), 'an absolute cwd is not prefixed again')
  check(util.abs('relative.txt', cwd) == util.norm(cwd .. '/relative.txt'),
    'a relative path is resolved against the base directory')

  local base = new_root('pathbase')
  check(util.abs(base) == util.norm(base), 'an absolute base path is not prefixed again')
  check(util.join(base, 'child') == util.norm(base .. '/child'), 'join appends a relative name')
  check(util.join(base, base .. '/child') == util.norm(base .. '/child'), 'join keeps an absolute name')
  check(util.is_under(base, base .. '/child') == true, 'a child path is under its parent')
  check(util.is_under(base, base .. '2/child') == false, 'a sibling with a common prefix is not under')
  check(util.strip_trailing_slash('/') == '/', 'the filesystem root is preserved when stripping')
  if util.is_windows then
    check(util.norm('C:/') == 'C:/', 'drive roots keep their trailing slash')
    check(util.is_absolute('C:/Users') and util.is_absolute('C:\\Users'), 'drive paths are absolute')
    check(util.is_absolute('\\\\server\\share'), 'UNC paths are absolute')
    check(util.join('C:/', 'child') == 'C:/child', 'join does not duplicate the drive-root slash')
    check(util.is_under(base:lower(), base .. '/child') == true, 'path containment ignores case on Windows')
    check(util.ends_with_slash('dir\\'), 'a backslash marks a trailing directory separator')
    check(util.strip_trailing_slash('dir\\') == 'dir', 'strip_trailing_slash removes a backslash')
    check(util.strip_trailing_slash('C:/') == 'C:/', 'a drive root is preserved when stripping')
  end
end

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
  check(lines[1] == 'sub', 'directory line contains only the name')
  local line_index = require('filess.line_index')
  local _, sub_path_id = line_index.get(ex.views[root].buf, 1)
  check(sub_path_id ~= nil, 'entry identity is stored in an extmark')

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
  local dir_preview_lines = vim.api.nvim_buf_get_lines(ex.preview.buf, 0, -1, false)
  check(dir_preview_lines[1] == 'x.lua', 'directory preview omits the trailing slash')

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
  vim.wo[ex.preview.win].spell = true
  require('filess.explorer').update_preview(ex)
  check(vim.wo[ex.preview.win].spell == false, 'preview disables spell checking')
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
  local line_index = require('filess.line_index')
  local lines = vim.api.nvim_buf_get_lines(view.buf, 0, -1, false)
  check(#lines == 3, 'three entries before edits')
  local _, a_id = line_index.get(view.buf, 1)
  check(a_id ~= nil, 'existing line has a path id')
  -- Rename a.txt -> aa.txt with a partial edit, like `ciw`.
  vim.api.nvim_buf_set_text(view.buf, 0, 0, 0, 1, { 'aa' })
  local _, renamed_id = line_index.get(view.buf, 1)
  check(renamed_id == a_id, 'partial line edit keeps the path id')
  -- Delete b.txt by removing its line.
  vim.api.nvim_buf_set_lines(view.buf, 1, 2, false, {})
  -- Add new entries.
  vim.api.nvim_buf_set_lines(view.buf, -1, -1, false, { 'new.txt', 'newdir/', 'newdir/inner.txt' })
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
  ex.clipboard.incremental = true -- this section exercises accumulation

  select_name(ex, 'a.txt')
  require('filess.clipboard').cut(ex)
  select_name(ex, 'c.md')
  require('filess.clipboard').cut(ex)
  check(#require('filess.clipboard').get_entries(ex) == 2, 'two cut entries collected across edits')
  local src_view = ex.views[ex.anchor]
  local src_lines = vim.api.nvim_buf_get_lines(src_view.buf, 0, -1, false)
  check(#src_lines == 4, 'cut entries stay visible in source buffer')
  local cut_marks = 0
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(src_view.buf, -1, 0, -1, { details = true })) do
    if mark[4].line_hl_group == 'FilessStatusDelete' then cut_marks = cut_marks + 1 end
  end
  check(cut_marks == 2, 'cut entries are marked like copies')

  go_in(ex, 'dst')
  require('filess.clipboard').paste(ex)
  local dst = current_view(ex)
  local dst_lines = vim.api.nvim_buf_get_lines(dst.buf, 0, -1, false)
  check(#dst_lines == 2, 'two lines pasted into target directory')
  local dst_win = ex.win_by_depth[ex.depth_focus]
  check(vim.fn.getwininfo(dst_win)[1].topline == 1, 'pasted window starts at the first line')
  local line_index = require('filess.line_index')
  local dst_ids = {}
  for index = 1, #dst_lines do
    local _, path_id = line_index.get(dst.buf, index)
    dst_ids[path_id] = true
  end
  local ids_ok = true
  for _, entry in ipairs(require('filess.clipboard').get_entries(ex)) do
    if not dst_ids[entry.path_id] then ids_ok = false end
  end
  check(ids_ok, 'pasted cut targets keep the source path ids')

  local ok, calls = sync_with_answer(1, ex)
  check(ok == true, 'cross-directory sync applied')
  check(calls == 0, 'moves do not ask for delete confirmation')
  check(util.exists(root .. '/src/b.txt'), 'unselected file stays in source')
  check(not util.exists(root .. '/src/a.txt') and util.exists(root .. '/src/dst/a.txt'), 'first cut file moved')
  check(table.concat(vim.fn.readfile(root .. '/src/dst/a.txt'), '\n') == 'a', 'moved cut keeps file contents')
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
  check(copied_system_text == root .. '/a.txt', 'dd exports the cut path')
  check(#vim.api.nvim_buf_get_lines(view.buf, 0, -1, false) == 2, 'dd keeps the line visible')
  vim.api.nvim_feedkeys('p', 'x', false)
  vim.wait(50)
  check(#require('filess.clipboard').get_entries(ex) == 0, 'p mapping returns paste-back cut')
  check(#vim.api.nvim_buf_get_lines(view.buf, 0, -1, false) == 2, 'p keeps the line in place')
  close(ex)
end

-- File operations export their latest paths to the system clipboard ---------
section('system clipboard paths')
do
  local root = new_root('paths')
  write_file(root .. '/a.txt', 'a')
  write_file(root .. '/b.txt', 'b')
  local ex = open(root)
  local view = current_view(ex)
  copied_system_text = 'unchanged'

  select_name(ex, 'a.txt')
  vim.api.nvim_feedkeys('yy', 'x', false)
  vim.wait(50)
  check(copied_system_text == root .. '/a.txt', 'yy exports the copied absolute path')
  check(#require('filess.clipboard').get_entries(ex) == 1, 'yy also keeps the file clipboard entry')

  require('filess.clipboard').toggle_incremental(ex)
  select_name(ex, 'b.txt')
  require('filess.clipboard').copy(ex)
  check(copied_system_text == root .. '/b.txt', 'system clipboard holds the latest batch')
  check(#require('filess.clipboard').get_entries(ex) == 2, 'incremental file clipboard still accumulates')

  local selection = require('filess.selection')
  local _, first = line_of(view, 'a.txt')
  local _, second = line_of(view, 'b.txt')
  selection.set_only(ex, first)
  selection.toggle(ex, second)
  focus_line(ex, view, 'a.txt')
  require('filess.clipboard').cut(ex)
  check(copied_system_text == root .. '/a.txt\n' .. root .. '/b.txt',
    'multi-selection exports newline-separated paths')
  check(#require('filess.clipboard').get_entries(ex) == 2, 'cut entries remain in the file clipboard')

  vim.api.nvim_buf_set_lines(view.buf, -1, -1, false, { 'new.txt' })
  require('filess.view').refresh_meta(ex, view)
  vim.api.nvim_win_set_cursor(ex.win_by_depth[1], { 3, 0 })
  require('filess.clipboard').copy(ex)
  check(copied_system_text == root .. '/a.txt\n' .. root .. '/b.txt',
    'unsynchronized new entry leaves system clipboard unchanged')
  require('filess.clipboard').clear_all(ex)
  check(copied_system_text == root .. '/a.txt\n' .. root .. '/b.txt',
    'clearing file clipboard leaves system clipboard unchanged')
  close(ex)
end

-- Paths inside the active project are relative -------------------------------
section('project-relative clipboard paths')
do
  local original_cwd = vim.fn.getcwd()
  local project = new_root('project-paths')
  vim.fn.mkdir(project .. '/.git', 'p')
  write_file(project .. '/src/main.lua', 'return true')
  local long_name = 'very-long-file-name-that-does-not-fit-in-the-status-window.txt'
  write_file(project .. '/src/' .. long_name, 'long')
  write_file(project .. '-other/outside.lua', 'return false')
  vim.fn.chdir(project .. '/src')

  local ex = open(project .. '/src')
  select_name(ex, 'main.lua')
  require('filess.clipboard').copy(ex)
  check(copied_system_text == 'src/main.lua', 'Git project path is relative to repository root')
  local status_line = status_entry_line(ex)
  check(status_line == '[copy] src/main.lua', 'status window shows the project-relative path')

  select_name(ex, long_name)
  require('filess.clipboard').copy(ex)
  status_line = status_entry_line(ex)
  check(status_line:find('…', 1, true) ~= nil, 'narrow status window marks left truncation')
  check(status_line:sub(-17) == 'status-window.txt', 'left truncation keeps the file name tail')
  check(not status_line:find('src/', 1, true), 'left truncation drops the leading path')
  local textoff = vim.fn.getwininfo(ex.status.win)[1].textoff
  check(vim.fn.strdisplaywidth(status_line) <= 42 - textoff,
    'truncated status line fits the window')
  vim.wo[ex.status.win].wrap = true
  require('filess.status').refresh(ex)
  status_line = status_entry_line(ex)
  check(status_line:find(long_name, 1, true) ~= nil, 'wrap keeps the whole entry name')
  check(status_line:find('…', 1, true) == nil, 'wrap disables left truncation')
  close(ex)

  ex = open(util.parent(project))
  select_name(ex, util.base(project))
  require('filess.clipboard').copy(ex)
  check(copied_system_text == '.', 'project root itself is copied as dot')
  close(ex)

  ex = open(project .. '-other')
  select_name(ex, 'outside.lua')
  require('filess.clipboard').copy(ex)
  check(copied_system_text == project .. '-other/outside.lua',
    'similarly named sibling directory stays absolute')
  close(ex)

  local plain = new_root('plain-paths')
  write_file(plain .. '/plain.txt', 'plain')
  vim.fn.chdir(plain)
  local original_fs_root = vim.fs.root
  vim.fs.root = function() return nil end
  ex = open(plain)
  select_name(ex, 'plain.txt')
  require('filess.clipboard').copy(ex)
  check(copied_system_text == 'plain.txt', 'working directory is the base outside Git')
  local fs_root = util.is_windows and (util.norm(plain):match('^(%a:)/') .. '/') or '/'
  local root_offset = util.is_windows and 4 or 2
  vim.fs.root = function() return fs_root end
  require('filess.clipboard').copy(ex)
  check(copied_system_text == plain:sub(root_offset) .. '/plain.txt',
    'filesystem root produces a relative path without dropping a character')
  close(ex)
  vim.fs.root = original_fs_root
  vim.fn.chdir(original_cwd)
end

-- ciw rename keeps the line identity ----------------------------------------
section('ciw rename preserves path id')
do
  local root = new_root('ciw')
  write_file(root .. '/alpha.txt', 'a')
  vim.fn.mkdir(root .. '/folder', 'p')
  local ex = open(root)
  local view = ex.views[root]
  local win = ex.win_by_depth[1]
  local line_index = require('filess.line_index')
  local esc = vim.api.nvim_replace_termcodes('<Esc>', true, false, true)

  local function place_at_name(name)
    local lnum = line_of(view, name)
    vim.api.nvim_win_set_cursor(win, { lnum, 0 })
    vim.api.nvim_exec_autocmds('CursorMoved', {})
    return lnum
  end

  local alpha_lnum = place_at_name('alpha.txt')
  local _, alpha_id = line_index.get(view.buf, alpha_lnum)
  vim.api.nvim_feedkeys('ciwbeta', 'x', false)
  vim.api.nvim_feedkeys(esc, 'x', false)
  vim.wait(50)
  local beta_lnum = line_of(view, 'beta.txt')
  local line = vim.api.nvim_buf_get_lines(view.buf, beta_lnum - 1, beta_lnum, false)[1]
  local _, beta_id = line_index.get(view.buf, beta_lnum)
  check(line == 'beta.txt', 'ciw rename edits only the visible name')
  check(beta_id == alpha_id, 'ciw rename keeps the line identity')
  local ok = sync_with_answer(1, ex)
  check(ok == true and util.exists(root .. '/beta.txt'), 'ciw rename creates the renamed file')
  check(not util.exists(root .. '/alpha.txt'), 'ciw rename removes the old name')
  check(table.concat(vim.fn.readfile(root .. '/beta.txt'), '\n') == 'a', 'ciw rename preserves contents')

  place_at_name('folder')
  vim.api.nvim_feedkeys('ciwfolder2', 'x', false)
  vim.api.nvim_feedkeys(esc, 'x', false)
  vim.wait(50)
  ok = sync_with_answer(1, ex)
  check(ok == true and util.is_dir(root .. '/folder2'), 'ciw renames a directory')
  check(not util.exists(root .. '/folder'), 'ciw removes the old directory name')
  close(ex)
end

-- Extmark line identity survives reorder, deletion, and undo ----------------
section('extmark line identity')
do
  local root = new_root('identity')
  write_file(root .. '/a.txt', 'a')
  write_file(root .. '/b.txt', 'b')
  write_file(root .. '/c.txt', 'c')
  local ex = open(root)
  local view = ex.views[root]
  local line_index = require('filess.line_index')
  local _, a_id = line_index.get(view.buf, 1)
  local _, b_id = line_index.get(view.buf, 2)
  local _, c_id = line_index.get(view.buf, 3)

  vim.api.nvim_buf_call(view.buf, function() vim.cmd('1move 3') end)
  require('filess.view').refresh_meta(ex, view)
  check(view.meta[1].name == 'b.txt' and view.meta[1].path_id == b_id,
    'reordered line keeps its identity')
  check(view.meta[3].name == 'a.txt' and view.meta[3].path_id == a_id,
    'moved line keeps its identity')

  vim.api.nvim_buf_call(view.buf, function() vim.cmd('1t 2') end)
  require('filess.view').refresh_meta(ex, view)
  local _, duplicate_id = line_index.get(view.buf, 3)
  check(view.meta[3].name == 'b.txt' and duplicate_id == nil,
    'duplicated line has no identity')

  -- Start a fresh undo block so the undo below restores only the deletion.
  vim.cmd('let &undolevels = &undolevels')
  vim.api.nvim_buf_set_lines(view.buf, 0, 1, false, {})
  require('filess.view').refresh_meta(ex, view)
  local _, after_delete_id = line_index.get(view.buf, 1)
  check(after_delete_id == c_id, 'deleted line identity is not inherited')
  check(view.meta[1].name == 'c.txt', 'line after deletion is the next entry')

  vim.cmd('undo')
  require('filess.view').refresh_meta(ex, view)
  local _, restored_id = line_index.get(view.buf, 1)
  check(restored_id == b_id, 'undo restores the deleted line identity')
  close(ex)
end

-- Deleting a middle line does not steal the next line's identity -------------
section('middle line deletion identity')
do
  local root = new_root('middelete')
  write_file(root .. '/a.txt', 'a')
  write_file(root .. '/b.txt', 'b')
  write_file(root .. '/c.txt', 'c')
  local ex = open(root)
  local view = ex.views[root]
  local line_index = require('filess.line_index')
  local _, c_id = line_index.get(view.buf, 3)
  vim.api.nvim_buf_set_lines(view.buf, 1, 2, false, {})
  require('filess.view').refresh_meta(ex, view)
  local _, second_id = line_index.get(view.buf, 2)
  check(second_id == c_id, 'deleting a middle line keeps the next line identity')
  check(vim.api.nvim_buf_get_lines(view.buf, 1, 2, false)[1] == 'c.txt',
    'line after a middle deletion is the next entry')
  close(ex)
end

-- Replacing a whole line through the buffer API keeps its identity -----------
section('whole-line replacement identity')
do
  local root = new_root('line-replace')
  write_file(root .. '/old.txt', 'x')
  local ex = open(root)
  local view = ex.views[root]
  local line_index = require('filess.line_index')
  local _, old_id = line_index.get(view.buf, 1)
  vim.api.nvim_buf_set_lines(view.buf, 0, 1, false, { 'new.txt' })
  require('filess.view').refresh_meta(ex, view)
  local _, new_id = line_index.get(view.buf, 1)
  check(view.meta[1].name == 'new.txt', 'whole-line replacement uses the new name')
  check(new_id == old_id, 'whole-line replacement keeps the path id')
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
  check(copied_system_text == root .. '/a.txt\n' .. root .. '/b.txt', 'visual d exports both paths')
  check(#lines == 3, 'visual cut keeps selected lines visible')
  vim.api.nvim_win_set_cursor(win, { 1, 0 })
  vim.api.nvim_feedkeys('Vj', 'x', false)
  vim.wait(20)
  vim.api.nvim_feedkeys('y', 'x', false)
  vim.wait(50)
  check(copied_system_text == root .. '/a.txt\n' .. root .. '/b.txt', 'visual y exports both paths')
  close(ex)
end

-- Visual block selection stays native text editing ---------------------------
section('visual block edit')
do
  local root = new_root('blockedit')
  write_file(root .. '/abc', 'a')
  write_file(root .. '/def', 'b')
  write_file(root .. '/ghi', 'c')
  local ex = open(root)
  local view = ex.views[root]
  local win = ex.win_by_depth[1]
  vim.api.nvim_win_set_cursor(win, { 1, 1 })
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes('<C-v>2j', true, false, true), 'x', false)
  vim.wait(20)
  vim.fn.setreg('b', '')
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes('"bd', true, false, true), 'x', false)
  vim.wait(50)
  local lines = vim.api.nvim_buf_get_lines(view.buf, 0, -1, false)
  check(lines[1] == 'ac' and lines[2] == 'df' and lines[3] == 'gi',
    'visual block d edits text instead of cutting files')
  check(vim.fn.getreg('b') == 'b\ne\nh', 'visual block d keeps the requested register')
  check(#require('filess.clipboard').get_entries(ex) == 0,
    'visual block d does not add clipboard entries')
  require('filess.view').on_edit(ex, view)
  check(ex.status.win ~= nil, 'visual block edit opens the status window')
  local status_text = table.concat(vim.api.nvim_buf_get_lines(ex.status.buf, 0, -1, false), '\n')
  check(status_text:find('RE  ', 1, true) ~= nil, 'visual block edit lists renames')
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

-- Copy and status window -----------------------------------------------------
section('copy / status window / cancel move')
do
  local root = new_root('copy')
  write_file(root .. '/src/a.txt', 'a')
  vim.fn.mkdir(root .. '/src/dst', 'p')
  local ex = open(root .. '/src')

  select_name(ex, 'a.txt')
  require('filess.clipboard').copy(ex)
  local entries = require('filess.clipboard').get_entries(ex)
  check(#entries == 1 and entries[1].op == 'copy', 'copy entry recorded')
  check(ex.status.win ~= nil, 'status window opens automatically after copy')
  check(vim.api.nvim_win_get_config(ex.status.win).width == 42,
    'status window uses windows.width_status')
  local copy_line = status_entry_line(ex)
  check(copy_line ~= nil and copy_line:find('%[copy%]') ~= nil, 'status window lists copy entry')
  check(ex.clipboard.incremental == false, 'incremental clipboard is off by default')
  vim.api.nvim_feedkeys('+', 'x', false)
  check(ex.clipboard.incremental == true, '+ enables incremental clipboard')
  check(ex.status.win ~= nil, 'status window stays open while the clipboard is non-empty')
  vim.api.nvim_feedkeys('+', 'x', false)
  check(ex.clipboard.incremental == false, '+ disables incremental clipboard again')
  require('filess.status').toggle(ex)
  check(ex.status.win == nil, 'the status window can still be closed manually')
  select_name(ex, 'a.txt')
  require('filess.clipboard').copy(ex)
  check(ex.status.win ~= nil, 'a new entry reopens the status window')

  go_in(ex, 'dst')
  require('filess.clipboard').paste(ex)
  local _, copy_target_id = require('filess.line_index').get(current_view(ex).buf, 1)
  check(copy_target_id == entries[1].path_id, 'pasted copy target keeps the source path id')
  local ok = sync_with_answer(1, ex)
  check(ok == true, 'copy sync applied')
  check(util.exists(root .. '/src/a.txt'), 'copy keeps source')
  check(util.exists(root .. '/src/dst/a.txt'), 'copy creates target')
  check(table.concat(vim.fn.readfile(root .. '/src/dst/a.txt'), '\n') == 'a', 'copy keeps file contents')
  check(#require('filess.clipboard').get_entries(ex) == 1, 'copy entry remains reusable after sync')

  -- Removing a cut from the clipboard must keep its pending move.
  require('filess.explorer').set_depth(ex, 1, { focus = true })
  select_name(ex, 'a.txt')
  require('filess.clipboard').cut(ex)
  go_in(ex, 'dst')
  require('filess.clipboard').paste(ex)
  local after_paste = vim.api.nvim_buf_get_lines(current_view(ex).buf, 0, -1, false)
  check(#after_paste >= 1, 'cut item pasted')
  local cut_index
  for index, entry in ipairs(require('filess.clipboard').get_entries(ex)) do
    if entry.op == 'cut' then cut_index = index end
  end
  check(cut_index ~= nil, 'cut entry still tracked as pending')
  check(require('filess.clipboard').remove_entry(ex, cut_index) == true, 'remove cut from clipboard')
  check(util.exists(root .. '/src/a.txt'), 'source file still exists before sync')
  local remaining = vim.api.nvim_buf_get_lines(current_view(ex).buf, 0, -1, false)
  check(#remaining == 2, 'clipboard removal keeps the copy and cut target lines')
  local src_view = ex.views[ex.anchor]
  local _, meta = line_of(src_view, 'a.txt')
  check(meta ~= nil, 'source line stays in the buffer')
  local has_move = false
  for _, action in ipairs(require('filess.sync').compute(ex)) do
    if action.action == 'move' and util.norm(action.from) == util.norm(root .. '/src/a.txt') then
      has_move = true
    end
  end
  check(has_move, 'removing a cut from the clipboard keeps the move pending')
  check(require('filess.clipboard').cancel_cut(ex, root .. '/src/a.txt') == true,
    'pending move can still be cancelled explicitly')
  local remaining_after = vim.api.nvim_buf_get_lines(current_view(ex).buf, 0, -1, false)
  check(#remaining_after == 1 and remaining_after[1] == 'a.txt',
    'cancelling the move removes only the pasted cut target')
  close(ex)
end

-- Status window border follows windows.border -------------------------------
section('status window border')
do
  local root = new_root('clipborder')
  write_file(root .. '/a.txt', 'a')
  local ex = open(root, { windows = { border = 'double' } })
  select_name(ex, 'a.txt')
  require('filess.clipboard').copy(ex)
  local border = vim.api.nvim_win_get_config(ex.status.win).border
  check(border[1] == '╔' and border[2] == '═', 'status window uses windows.border')
  ex.opts.windows.border = 'single'
  require('filess.status').refresh(ex)
  border = vim.api.nvim_win_get_config(ex.status.win).border
  check(border[1] == '┌' and border[2] == '─', 'status window border follows runtime config changes')
  close(ex)
end

-- Status window shows clipboard entries and pending changes -------------------
section('status window content')
do
  local root = new_root('statuscontent')
  write_file(root .. '/a.txt', 'a')
  write_file(root .. '/b.txt', 'b')
  local ex = open(root)
  local status = require('filess.status')

  status.toggle(ex)
  check(ex.status.win == nil, 'status window does not open with nothing to show')

  local view = ex.views[root]
  vim.api.nvim_buf_set_text(view.buf, 1, 0, 1, 1, { 'renamed' })
  require('filess.view').refresh_meta(ex, view)
  status.on_edit(ex)
  check(ex.status.win ~= nil, 'status window opens for pending changes')
  local lines = vim.api.nvim_buf_get_lines(ex.status.buf, 0, -1, false)
  local text = table.concat(lines, '\n')
  check(text:find('Pending changes (1)', 1, true) ~= nil, 'status shows the pending change count')
  check(text:find('RE  ', 1, true) ~= nil, 'status labels renames')
  check(text:find('renamed.txt', 1, true) ~= nil, 'status shows the rename target')

  local ns = vim.api.nvim_get_namespaces()['filess_status']
  local marks = vim.api.nvim_buf_get_extmarks(ex.status.buf, ns, 0, -1, { details = true })
  local hl_by_line = {}
  for _, mark in ipairs(marks) do
    hl_by_line[mark[2] + 1] = mark[4] and mark[4].line_hl_group
  end
  local pending_row
  for index, line in ipairs(lines) do
    if line:find('Pending changes', 1, true) ~= nil then pending_row = index end
  end
  check(hl_by_line[pending_row] == 'FilessStatusHeader', 'pending header keeps its highlight')
  check(hl_by_line[#lines] ~= nil and hl_by_line[#lines]:find('FilessStatus') == 1,
    'last pending change is highlighted')

  select_name(ex, 'a.txt')
  require('filess.clipboard').copy(ex)
  lines = vim.api.nvim_buf_get_lines(ex.status.buf, 0, -1, false)
  text = table.concat(lines, '\n')
  check(text:find('Clipboard (1) [single]', 1, true) ~= nil, 'status shows the clipboard state')
  check(text:find('%[copy%]') ~= nil and text:find('a.txt', 1, true) ~= nil,
    'status shows clipboard entries')

  require('filess.clipboard').clear_all(ex)
  lines = vim.api.nvim_buf_get_lines(ex.status.buf, 0, -1, false)
  text = table.concat(lines, '\n')
  check(text:find('Clipboard (0)', 1, true) ~= nil, 'clearing shows an empty clipboard')
  check(text:find('Pending changes (1)', 1, true) ~= nil,
    'clearing the clipboard keeps pending changes visible')
  check(ex.status.win ~= nil, 'status window stays open while pending changes remain')

  status.close(ex)
  vim.api.nvim_buf_set_text(view.buf, 0, 0, 0, 1, { 'A' })
  require('filess.view').refresh_meta(ex, view)
  status.on_edit(ex)
  check(ex.status.win == nil, 'manual close keeps the status window closed on later edits')
  status.toggle(ex)
  check(ex.status.win ~= nil, 'the status window can be reopened after a manual close')
  close(ex)
end

-- Pending prefixes and explorer highlights ------------------------------------
section('pending prefixes and explorer highlights')
do
  local root = new_root('pendingstyle')
  write_file(root .. '/ren.txt', 'ren')
  write_file(root .. '/del.txt', 'del')
  write_file(root .. '/copy.txt', 'copy')
  write_file(root .. '/move.txt', 'move')
  vim.fn.mkdir(root .. '/dst', 'p')
  local ex = open(root)
  local clipboard = require('filess.clipboard')
  local status = require('filess.status')
  local view = ex.views[root]
  local view_mod = require('filess.view')
  local explorer_mod = require('filess.explorer')

  local ren_lnum = line_of(view, 'ren.txt')
  vim.api.nvim_buf_set_text(view.buf, ren_lnum - 1, 0, ren_lnum - 1, 3, { 'Ren' })
  view_mod.refresh_meta(ex, view)
  vim.api.nvim_buf_set_lines(view.buf, -1, -1, false, { 'new.txt' })
  view_mod.refresh_meta(ex, view)

  select_name(ex, 'del.txt')
  clipboard.cut(ex)

  select_name(ex, 'copy.txt')
  clipboard.copy(ex)
  go_in(ex, 'dst')
  clipboard.paste(ex)
  explorer_mod.go_out()

  select_name(ex, 'move.txt')
  clipboard.cut(ex)
  go_in(ex, 'dst')
  clipboard.paste(ex)
  explorer_mod.go_out()

  status.on_edit(ex)
  view_mod.decorate(ex, view)
  local dst = ex.views[util.norm(root .. '/dst')]
  view_mod.decorate(ex, dst)

  local lines = vim.api.nvim_buf_get_lines(ex.status.buf, 0, -1, false)
  local function find_action(prefix)
    for index, line in ipairs(lines) do
      if line:sub(1, #prefix) == prefix and line:sub(#prefix + 1, #prefix + 1) == ' ' then
        return index, line
      end
    end
  end
  local rename_row, rename_line = find_action('RE')
  local copy_row, copy_line = find_action('CP')
  local move_row, move_line = find_action('MV')
  local delete_row, delete_line = find_action('DEL')
  local create_row, create_line = find_action('NEW')
  check(rename_row and copy_row and move_row and delete_row and create_row,
    'status lists all pending change prefixes')
  check(rename_line:sub(1, 4) == 'RE  ' and copy_line:sub(1, 4) == 'CP  '
    and move_line:sub(1, 4) == 'MV  ' and delete_line:sub(1, 4) == 'DEL '
    and create_line:sub(1, 4) == 'NEW ',
    'pending prefixes are padded and aligned')
  check(lines[rename_row + 1]:sub(1, 7) == '    -> '
    and lines[copy_row + 1]:sub(1, 7) == '    -> '
    and lines[move_row + 1]:sub(1, 7) == '    -> ',
    'two-path continuation lines line up with the prefix column')

  local function status_hl(lnum) return line_hl({ buf = ex.status.buf }, lnum) end
  check(status_hl(rename_row) == 'FilessStatusChange', 'rename uses the rename highlight')
  check(status_hl(copy_row) == 'FilessStatusCopy', 'copy uses the copy highlight')
  check(status_hl(move_row) == 'FilessStatusMove', 'move uses the move highlight')
  check(status_hl(delete_row) == 'FilessStatusDelete', 'delete uses the delete highlight')
  check(status_hl(create_row) == 'FilessStatusCreate', 'create uses the create highlight')

  check(line_hl(view, line_of(view, 'Ren.txt')) == 'FilessStatusChange',
    'explorer rename target uses the rename highlight')
  check(line_hl(view, line_of(view, 'del.txt')) == 'FilessStatusDelete',
    'explorer delete source uses the delete highlight')
  check(line_hl(view, line_of(view, 'copy.txt')) == 'FilessPendingCopySource',
    'explorer copy source uses the faint source highlight')
  check(line_hl(view, line_of(view, 'move.txt')) == 'FilessPendingMoveSource',
    'explorer move source uses the faint source highlight')
  check(line_hl(view, line_of(view, 'new.txt')) == 'FilessStatusCreate',
    'explorer create target uses the create highlight')
  check(line_hl(dst, line_of(dst, 'copy.txt')) == 'FilessPendingTarget',
    'explorer copy target uses the copy highlight')
  check(line_hl(dst, line_of(dst, 'move.txt')) == 'FilessPendingTarget',
    'explorer move target uses the move highlight')
  close(ex)
end

-- Status window revert: clipboard entries and pending changes -----------------
section('status window revert')
do
  local root = new_root('statusrevert')
  write_file(root .. '/a.txt', 'a')
  write_file(root .. '/b.txt', 'b')
  write_file(root .. '/c.txt', 'c')
  vim.fn.mkdir(root .. '/dst', 'p')
  local ex = open(root)
  local status = require('filess.status')
  local clipboard = require('filess.clipboard')
  local view = ex.views[root]

  -- Rename a.txt by editing one character.
  local a_lnum = line_of(view, 'a.txt')
  vim.api.nvim_buf_set_text(view.buf, a_lnum - 1, 0, a_lnum - 1, 1, { 'A' })
  require('filess.view').refresh_meta(ex, view)
  status.on_edit(ex)
  check(ex.status.win ~= nil, 'status opens for a rename')
  local status_lines = vim.api.nvim_buf_get_lines(ex.status.buf, 0, -1, false)
  local rename_row, target_row
  for index, line in ipairs(status_lines) do
    if line:match('^RE%s') then rename_row = index end
    if line:find('A.txt', 1, true) then target_row = index end
  end
  check(rename_row ~= nil and target_row == rename_row + 1, 'rename uses two lines')

  vim.api.nvim_set_current_win(ex.status.win)
  vim.api.nvim_win_set_cursor(ex.status.win, { target_row, 0 })
  vim.api.nvim_feedkeys('d', 'x', false)
  check(vim.api.nvim_buf_get_lines(view.buf, a_lnum - 1, a_lnum, false)[1] == 'a.txt',
    'status d reverts the rename')
  check(ex.status.win == nil, 'status closes after reverting the only change')

  -- Create a line, then undo it from the explorer buffer.
  vim.api.nvim_buf_set_lines(view.buf, -1, -1, false, { 'new.txt' })
  require('filess.view').refresh_meta(ex, view)
  status.on_edit(ex)
  local new_lnum
  for index, line in ipairs(vim.api.nvim_buf_get_lines(view.buf, 0, -1, false)) do
    if line == 'new.txt' then new_lnum = index end
  end
  vim.api.nvim_set_current_win(ex.win_by_depth[1])
  vim.api.nvim_win_set_cursor(ex.win_by_depth[1], { new_lnum, 0 })
  status.undo_pending(ex)
  check(not vim.tbl_contains(vim.api.nvim_buf_get_lines(view.buf, 0, -1, false), 'new.txt'),
    'explorer undo removes a created line')

  -- Delete b.txt and undo it from the status window.
  local b_lnum
  for index, line in ipairs(vim.api.nvim_buf_get_lines(view.buf, 0, -1, false)) do
    if line == 'b.txt' then b_lnum = index end
  end
  require('filess.view').delete_lines(ex, view, { b_lnum })
  status.on_edit(ex)
  local delete_row
  for index, line in ipairs(vim.api.nvim_buf_get_lines(ex.status.buf, 0, -1, false)) do
    if line:match('^DEL%s') then delete_row = index end
  end
  vim.api.nvim_set_current_win(ex.status.win)
  vim.api.nvim_win_set_cursor(ex.status.win, { delete_row, 0 })
  status.undo_pending(ex)
  check(vim.tbl_contains(vim.api.nvim_buf_get_lines(view.buf, 0, -1, false), 'b.txt'),
    'status undo restores a deleted line')

  -- Copy a.txt to dst; click the CP line to remove the target.
  select_name(ex, 'a.txt')
  clipboard.copy(ex)
  go_in(ex, 'dst')
  clipboard.paste(ex)
  local dst = current_view(ex)
  check(vim.tbl_contains(vim.api.nvim_buf_get_lines(dst.buf, 0, -1, false), 'a.txt'),
    'copy target exists')
  local copy_row
  for index, line in ipairs(vim.api.nvim_buf_get_lines(ex.status.buf, 0, -1, false)) do
    if line:match('^CP%s') then copy_row = index end
  end
  local old_getmousepos = vim.fn.getmousepos
  vim.fn.getmousepos = function() return { winid = ex.status.win, line = copy_row, column = 1 } end
  status.click(ex)
  vim.fn.getmousepos = old_getmousepos
  check(not vim.tbl_contains(vim.api.nvim_buf_get_lines(dst.buf, 0, -1, false), 'a.txt'),
    'status click reverts a copy target')
  check(#clipboard.get_entries(ex) == 1, 'reverting a copy keeps the clipboard entry')

  -- Click the clipboard entry line to remove it.
  local entry_row
  for index, line in ipairs(vim.api.nvim_buf_get_lines(ex.status.buf, 0, -1, false)) do
    if line:find('%[copy%]') then entry_row = index end
  end
  vim.fn.getmousepos = function() return { winid = ex.status.win, line = entry_row, column = 1 } end
  status.click(ex)
  vim.fn.getmousepos = old_getmousepos
  check(#clipboard.get_entries(ex) == 0, 'status click removes a clipboard entry')
  close(ex)
end

-- Copy targets stay separate from source renames ------------------------------
section('copy target tracking')
do
  local root = new_root('copytrack')
  write_file(root .. '/a.txt', 'a')
  vim.fn.mkdir(root .. '/dst', 'p')
  local ex = open(root)
  local clipboard = require('filess.clipboard')
  local status = require('filess.status')

  select_name(ex, 'a.txt')
  clipboard.copy(ex)
  go_in(ex, 'dst')
  clipboard.paste(ex)
  require('filess.explorer').set_depth(ex, 1, { focus = true })

  local view = ex.views[root]
  local a_lnum = line_of(view, 'a.txt')
  vim.api.nvim_buf_set_text(view.buf, a_lnum - 1, 0, a_lnum - 1, 1, { 'A' })
  require('filess.view').refresh_meta(ex, view)
  status.on_edit(ex)

  local actions = require('filess.sync').compute(ex)
  local copy_action, has_rename = nil, false
  for _, action in ipairs(actions) do
    if action.action == 'copy' then copy_action = action end
    if action.action == 'rename' then has_rename = true end
  end
  check(copy_action ~= nil and has_rename, 'copy and source rename stay separate')
  check(copy_action ~= nil and util.norm(copy_action.from) == util.norm(root .. '/a.txt'),
    'copy keeps its original source path')
  check(copy_action ~= nil and util.norm(copy_action.to) == util.norm(root .. '/dst/a.txt'),
    'copy target path is preserved')

  local copy_row
  for index, line in ipairs(vim.api.nvim_buf_get_lines(ex.status.buf, 0, -1, false)) do
    if line:match('^CP%s') then copy_row = index end
  end
  vim.api.nvim_set_current_win(ex.status.win)
  vim.api.nvim_win_set_cursor(ex.status.win, { copy_row + 1, 0 })
  status.undo_pending(ex)

  local dst = ex.views[root .. '/dst']
  check(not vim.tbl_contains(vim.api.nvim_buf_get_lines(dst.buf, 0, -1, false), 'a.txt'),
    'undo copy removes the copied target')
  check(vim.api.nvim_buf_get_lines(view.buf, a_lnum - 1, a_lnum, false)[1] == 'A.txt',
    'undo copy keeps the source rename')
  local has_copy_after = false
  for _, action in ipairs(require('filess.sync').compute(ex)) do
    if action.action == 'copy' then has_copy_after = true end
  end
  check(not has_copy_after, 'undo copy clears the pending copy action')
  close(ex)
end

-- Copy then rename source syncs correctly -------------------------------------
section('copy and source rename sync')
do
  local root = new_root('copytracksync')
  write_file(root .. '/a.txt', 'a')
  vim.fn.mkdir(root .. '/dst', 'p')
  local ex = open(root)
  select_name(ex, 'a.txt')
  require('filess.clipboard').copy(ex)
  go_in(ex, 'dst')
  require('filess.clipboard').paste(ex)
  require('filess.explorer').set_depth(ex, 1, { focus = true })

  local view = ex.views[root]
  local a_lnum = line_of(view, 'a.txt')
  vim.api.nvim_buf_set_text(view.buf, a_lnum - 1, 0, a_lnum - 1, 1, { 'A' })
  require('filess.view').refresh_meta(ex, view)
  require('filess.status').on_edit(ex)

  local ok = sync_with_answer(1, ex)
  check(ok == true, 'copy and rename sync applied')
  check(util.exists(root .. '/A.txt'), 'renamed source exists')
  check(not util.exists(root .. '/a.txt'), 'old source removed')
  check(util.exists(root .. '/dst/a.txt'), 'copy target exists')
  check(table.concat(vim.fn.readfile(root .. '/dst/a.txt'), '\n') == 'a', 'copy content preserved')
  close(ex)
end

-- Clipboard mode toggle and clear --------------------------------------------
section('clipboard mode toggle and clear')
do
  local root = new_root('clipmode')
  write_file(root .. '/a.txt', 'a')
  write_file(root .. '/b.txt', 'b')
  local ex = open(root)
  local clipboard = require('filess.clipboard')

  check(ex.clipboard.incremental == false, 'incremental mode starts disabled')

  select_name(ex, 'a.txt')
  clipboard.copy(ex)
  check(#clipboard.get_entries(ex) == 1, 'first copy is recorded')
  check(ex.status.win ~= nil, 'status window opens when the clipboard becomes non-empty')

  select_name(ex, 'b.txt')
  clipboard.copy(ex)
  local entries = clipboard.get_entries(ex)
  check(#entries == 1 and entries[1].name == 'b.txt',
    'non-incremental copy replaces the previous entry')
  check(ex.status.win ~= nil, 'replacement keeps the status window open')

  clipboard.toggle_incremental(ex)
  check(ex.clipboard.incremental == true, 'toggle enables incremental mode')
  select_name(ex, 'a.txt')
  clipboard.copy(ex)
  check(#clipboard.get_entries(ex) == 2, 'incremental mode accumulates entries')

  clipboard.toggle_incremental(ex)
  entries = clipboard.get_entries(ex)
  check(ex.clipboard.incremental == false, 'toggle disables incremental mode')
  check(#entries == 1 and entries[1].name == 'a.txt',
    'disabling keeps only the latest batch')
  check(ex.status.win ~= nil, 'status window stays open while non-empty')

  check(clipboard.remove_entry(ex, 1) == true, 'removing the last entry succeeds')
  check(#clipboard.get_entries(ex) == 0, 'removing the last entry empties the clipboard')
  check(ex.status.win == nil, 'removing the last entry closes the status window')

  select_name(ex, 'a.txt')
  clipboard.copy(ex)
  check(ex.status.win ~= nil, 'copying again reopens the status window')
  clipboard.clear_all(ex)
  check(#clipboard.get_entries(ex) == 0, '- clears every entry')
  check(ex.status.win == nil, 'clearing the clipboard closes the status window')
  clipboard.clear_all(ex)
  check(ex.status.win == nil, 'clearing an empty clipboard is harmless')
  close(ex)
end

-- Single clipboard replacement keeps pending cuts ---------------------------
section('single clipboard replacement keeps pending cuts')
do
  local root = new_root('replacementpending')
  write_file(root .. '/a.txt', 'a')
  write_file(root .. '/b.txt', 'b')
  local ex = open(root)
  local clipboard = require('filess.clipboard')
  local status = require('filess.status')

  select_name(ex, 'a.txt')
  clipboard.cut(ex)
  local function has_delete()
    for _, action in ipairs(require('filess.sync').compute(ex)) do
      if action.action == 'delete' and util.norm(action.from) == util.norm(root .. '/a.txt') then
        return true
      end
    end
    return false
  end
  check(has_delete(), 'unpasted cut starts a pending delete')

  select_name(ex, 'b.txt')
  clipboard.copy(ex)
  local entries = clipboard.get_entries(ex)
  check(#entries == 1 and entries[1].op == 'copy' and entries[1].name == 'b.txt',
    'single mode replaces the visible clipboard entry')
  check(#ex.clipboard.pending_cuts == 1, 'the detached cut remains pending')
  check(has_delete(), 'replacing the clipboard keeps the pending delete')
  local status_text = table.concat(vim.api.nvim_buf_get_lines(ex.status.buf, 0, -1, false), '\n')
  check(status_text:find('^DEL%s') ~= nil or status_text:find('\nDEL ') ~= nil,
    'the pending delete stays listed in the status window')

  clipboard.clear_all(ex)
  check(#clipboard.get_entries(ex) == 0, 'clear removes the visible clipboard entries')
  check(#ex.clipboard.pending_cuts == 1, 'clear keeps the detached pending cut')
  check(has_delete(), 'clear does not cancel the pending delete')
  check(ex.status.win ~= nil, 'the status window stays open for the pending change')
  check(clipboard.cancel_cut(ex, root .. '/a.txt') == true, 'the retained pending cut can be cancelled')
  check(not has_delete(), 'cancelling the retained cut clears the pending delete')
  check(ex.status.win == nil, 'the status window closes when nothing remains')
  close(ex)
end

-- Cut reconciliation when pasted target disappears ---------------------------
section('clipboard reconciles when pasted target disappears')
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
  check(#vim.api.nvim_buf_get_lines(dst.buf, 0, -1, false) == 1, 'target line exists after paste')

  -- Remove the pasted target line (as `u` would).
  require('filess.view').delete_lines(ex, dst, { 1 })
  require('filess.clipboard').reconcile(ex)
  check(#require('filess.clipboard').get_entries(ex) == 1, 'cut entry stays tracked')
  check(entry.pasted == false, 'cut becomes pending again when target disappears')
  check(line_of(src, 'a.txt') ~= nil, 'source line was never removed')
  close(ex)
end

-- Renaming a pending cut target keeps the clipboard relationship -------------
section('cut target rename')
do
  local root = new_root('targetrename')
  write_file(root .. '/src/a.txt', 'a')
  vim.fn.mkdir(root .. '/src/dst', 'p')
  local ex = open(root .. '/src')
  select_name(ex, 'a.txt')
  require('filess.clipboard').cut(ex)
  go_in(ex, 'dst')
  require('filess.clipboard').paste(ex)
  local dst = current_view(ex)
  local entry = require('filess.clipboard').get_entries(ex)[1]
  vim.api.nvim_buf_set_text(dst.buf, 0, 0, 0, 1, { 'b' })
  require('filess.view').refresh_meta(ex, dst)
  require('filess.clipboard').reconcile(ex)
  local _, target_meta = line_of(dst, 'b.txt')
  check(target_meta ~= nil and target_meta.path_id == entry.path_id, 'renamed target keeps the cut path id')
  local cut_index
  for index, candidate in ipairs(require('filess.clipboard').get_entries(ex)) do
    if candidate.op == 'cut' then cut_index = index end
  end
  check(require('filess.clipboard').remove_entry(ex, cut_index) == true, 'remove renamed cut from clipboard')
  check(line_of(dst, 'b.txt') ~= nil, 'renamed target line stays after clipboard removal')
  check(line_of(ex.views[ex.anchor], 'a.txt') ~= nil, 'source line stays after clipboard removal')
  local has_move = false
  for _, action in ipairs(require('filess.sync').compute(ex)) do
    if action.action == 'move' and util.norm(action.to) == util.norm(root .. '/src/dst/b.txt') then
      has_move = true
    end
  end
  check(has_move, 'renamed target still has a pending move')
  check(require('filess.clipboard').cancel_cut(ex, root .. '/src/a.txt') == true,
    'renamed pending move can be cancelled explicitly')
  check(line_of(dst, 'b.txt') == nil, 'cancelling the renamed move removes the target')
  close(ex)
end

-- Native context menu actions -----------------------------------------------
section('native context menu actions')
do
  local root = new_root('nativemenu')
  write_file(root .. '/src/a.txt', 'a')
  vim.fn.mkdir(root .. '/src/dst', 'p')
  local ex = open(root .. '/src')
  local paste_menu = vim.fn.menu_info('PopUp.Paste')
  check(paste_menu.display == 'Paste' and paste_menu.rhs:find('filess.mouse', 1, true) ~= nil,
    'context menu item has no prefix and uses filess actions')
  check(vim.tbl_isempty(vim.fn.menu_info('PopUp.Open in web browser')),
    'default PopUp entries are hidden in filess buffers')
  check(vim.tbl_isempty(vim.fn.menu_info('PopUp.Filess:\\ Paste')),
    'context menu is not installed as prefixed PopUp items')
  local right_click = false
  for _, mapping in ipairs(vim.api.nvim_buf_get_keymap(current_view(ex).buf, 'n')) do
    if mapping.lhs == '<RightMouse>' then right_click = true end
  end
  check(not right_click, 'no custom right-click mapping is needed')

  select_name(ex, 'a.txt')
  vim.cmd('emenu PopUp.Copy')
  check(copied_system_text == root .. '/src/a.txt', 'native menu Copy exports the path')
  go_in(ex, 'dst')
  vim.cmd('emenu PopUp.Paste')
  local dst_lines = vim.api.nvim_buf_get_lines(current_view(ex).buf, 0, -1, false)
  check(#dst_lines == 1 and dst_lines[1]:find('a.txt') ~= nil, 'native menu Paste inserts clipboard entry')
  close(ex)
  local restored = vim.fn.menu_info('PopUp.Paste')
  check(restored.display == 'Paste' and restored.rhs:find('filess.mouse', 1, true) == nil,
    'default PopUp menu is restored after closing')
  check(not vim.tbl_isempty(vim.fn.menu_info('PopUp.Open in web browser')),
    'default PopUp entries are restored after closing')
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

-- Unpasted cut deletes at sync ----------------------------------------------
section('unpasted cut deletes at sync')
do
  local root = new_root('cutdelete')
  write_file(root .. '/a.txt', 'a')
  write_file(root .. '/b.txt', 'b')
  local ex = open(root)
  local view = ex.views[root]
  select_name(ex, 'b.txt')
  require('filess.clipboard').cut(ex)
  check(#require('filess.clipboard').get_entries(ex) == 1, 'cut is pending')
  check(util.exists(root .. '/b.txt'), 'cut file stays on disk before sync')
  local cut_marks = 0
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(view.buf, -1, 0, -1, { details = true })) do
    if mark[4].line_hl_group == 'FilessStatusDelete' then cut_marks = cut_marks + 1 end
  end
  check(cut_marks == 1, 'cut line has a visual marker')
  local ok, calls = sync_with_answer(1, ex)
  check(ok == true and calls == 1, 'unpasted cut asks for delete confirmation')
  check(not util.exists(root .. '/b.txt'), 'unpasted cut deletes the file at sync')
  check(line_of(view, 'b.txt') == nil, 'deleted cut line disappears after refresh')
  check(#require('filess.clipboard').get_entries(ex) == 0, 'cut entry is consumed')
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

  -- Bare file names make the clicked buffer column match the mouse column.
  local root_view = ex.views[root]
  local a_lnum = line_of(root_view, 'a.txt')
  mock(a_lnum, 3)
  require('filess.mouse').on_click(1, false, false)
  check(vim.api.nvim_win_get_cursor(win)[2] == 2,
    'mouse click puts the cursor at the clicked name column')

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

-- Binary preview must not feed embedded newlines to nvim_buf_set_lines --------
section('binary preview')
do
  local root = new_root('binarypreview')
  local binary = root .. '/binary.bin'
  local fd = assert(vim.uv.fs_open(binary, 'w', 438))
  vim.uv.fs_write(fd, string.rep('a', 1024) .. '\0tail', 0)
  vim.uv.fs_close(fd)

  local ex = open(root)
  ex.opts.windows.preview = true
  select_name(ex, 'binary.bin')
  require('filess.explorer').update_preview(ex)
  local lines = vim.api.nvim_buf_get_lines(ex.preview.buf, 0, -1, false)
  check(lines[1] == '-Non-text file-', 'binary preview uses a safe placeholder')
  close(ex)
end

-- Directory preview reflects pending clipboard state ------------------------
section('directory preview pending state')
do
  local root = new_root('previewpending')
  write_file(root .. '/sub/a.txt', 'a')
  write_file(root .. '/sub/b.txt', 'b')
  vim.fn.mkdir(root .. '/dst', 'p')
  local ex = open(root)
  ex.opts.windows.preview = true
  go_in(ex, 'sub')
  select_name(ex, 'b.txt')
  require('filess.clipboard').cut(ex)
  require('filess.explorer').go_out()
  local root_win = ex.win_by_depth[1]
  local root_view = ex.views[root]
  local sub_lnum = line_of(root_view, 'sub')
  vim.api.nvim_win_set_cursor(root_win, { sub_lnum, 2 })
  require('filess.explorer').update_preview(ex)
  check(ex.preview.path == util.norm(root .. '/sub'), 'preview opens the pending source directory')
  local preview_lines = vim.api.nvim_buf_get_lines(ex.preview.buf, 0, -1, false)
  check(vim.tbl_contains(preview_lines, 'b.txt'), 'preview shows the cut source entry')
  local cut_hl = 0
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(ex.preview.buf, -1, 0, -1, { details = true })) do
    if mark[4].line_hl_group == 'FilessStatusDelete' then cut_hl = cut_hl + 1 end
  end
  check(cut_hl == 1, 'preview highlights the cut entry')

  -- Paste into dst, then preview dst and check the pending target line.
  local dst_lnum = line_of(root_view, 'dst')
  vim.api.nvim_win_set_cursor(root_win, { dst_lnum, 2 })
  require('filess.explorer').go_in()
  require('filess.clipboard').paste(ex)
  require('filess.explorer').go_out()
  vim.api.nvim_win_set_cursor(root_win, { dst_lnum, 2 })
  require('filess.explorer').update_preview(ex)
  check(ex.preview.path == util.norm(root .. '/dst'), 'preview opens the pending target directory')
  preview_lines = vim.api.nvim_buf_get_lines(ex.preview.buf, 0, -1, false)
  check(vim.tbl_contains(preview_lines, 'b.txt'), 'preview shows the pending pasted target')
  cut_hl = 0
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(ex.preview.buf, -1, 0, -1, { details = true })) do
    if mark[4].line_hl_group == 'FilessPendingTarget' then cut_hl = cut_hl + 1 end
  end
  check(cut_hl == 1, 'preview highlights the pending target')
  close(ex)
end

-- Trim and reset -----------------------------------------------------------
section('trim and reset windows')
do
  local root = new_root('trimreset')
  write_file(root .. '/one/two/three/leaf.txt', 'leaf')
  local ex = open(root)
  local ex_mod = require('filess.explorer')
  go_in(ex, 'one')
  go_in(ex, 'two')
  go_in(ex, 'three')
  ex_mod.go_out()
  check(#ex.branch == 4 and ex.depth_focus == 3, 'columns to both sides are open before trim')
  ex_mod.trim_left(ex)
  check(#ex.branch == 2 and ex.depth_focus == 1, 'trim left keeps the focused column and its child')
  check(ex.branch[1] == util.norm(root .. '/one/two'), 'trim left makes the focused directory the root')
  check(ex.branch[2] == util.norm(root .. '/one/two/three'), 'trim left keeps columns to the right')
  check(#ex.windows == 2 and ex.win_by_depth[3] == nil, 'trim left closes columns to the left')
  check(require('filess.explorer').current_view(ex).path == util.norm(root .. '/one/two'),
    'trim left focuses the retained directory')

  ex_mod.reset(ex)
  check(#ex.branch == 1 and ex.branch[1] == util.norm(root), 'reset returns to the anchor directory')
  check(ex.depth_focus == 1, 'reset focuses the anchor column')
  check(ex.views[util.norm(root)].cursor[1] == 1, 'reset puts the cursor on the first entry')

  go_in(ex, 'one')
  go_in(ex, 'two')
  go_in(ex, 'three')
  check(#ex.branch == 4 and ex.depth_focus == 4, 'four columns are open before right trim')
  ex_mod.go_out()
  check(#ex.branch == 4 and ex.depth_focus == 3, 'go_out prepares a right trim')
  ex_mod.trim_right(ex)
  check(#ex.branch == 3 and ex.depth_focus == 3, 'trim right drops columns to the right')
  check(ex.win_by_depth[4] == nil, 'trim right closes the stale window')

  ex_mod.reset(ex)
  local mappings = {}
  for _, mapping in ipairs(vim.api.nvim_buf_get_keymap(current_view(ex).buf, 'n')) do mappings[mapping.lhs] = true end
  check(mappings['<lt>'] and mappings['>'] and mappings['<BS>'] and mappings['+'] and mappings['-'] and mappings['_'],
    'trim, reset, clipboard, and undo mappings are installed')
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
  vim.api.nvim_buf_set_text(view.buf, lnum - 1, #line - 3, lnum - 1, #line, { 'src2' })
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
  vim.api.nvim_buf_set_text(view.buf, 0, #lines[1], 0, #lines[1], { '/' })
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
