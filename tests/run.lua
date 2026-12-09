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

local function show_status(ex)
  require('filess.status').hover(ex)
  return require('filess.status').get_hover()
end

local function status_text(ex)
  local buf = require('filess.status').get_hover()
  if buf == nil or not vim.api.nvim_buf_is_valid(buf) then return '' end
  return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n')
end

local function status_entry_line(ex)
  local buf = require('filess.status').get_hover()
  if buf == nil or not vim.api.nvim_buf_is_valid(buf) then return nil end
  local first = math.huge
  for lnum in pairs(ex.status.entry_rows or {}) do first = math.min(first, lnum) end
  if first == math.huge then return nil end
  return vim.api.nvim_buf_get_lines(buf, first - 1, first, false)[1]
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
  options = { permanent_delete = true, restore_session = false },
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
  check(config.defaults.mappings.clear_pending == '_', 'clear pending defaults to _')
  check(config.defaults.mappings.status == '<C-s>', 'status hover defaults to <C-s>')
  check(config.defaults.mappings.info == 'K', 'entry info defaults to K')
  check(config.defaults.options.incremental_clipboard == false, 'incremental clipboard defaults to off')
  check(config.defaults.options.restore_session == true, 'session restore defaults to on')
  check(config.defaults.content.git == true, 'git decorations default to on')
  check(config.defaults.content.diagnostics == true, 'diagnostic decorations default to on')
  check(config.defaults.mappings.trim_left == '<' and config.defaults.mappings.trim_right == '>',
    'trim mappings default to < and >')
  check(config.defaults.mappings.reset == '<BS>', 'reset defaults to Backspace')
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
  check(#src_lines == 2 and src_lines[1] == 'dst' and src_lines[2] == 'b.txt',
    'cut entries disappear from the source buffer')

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
  check(#vim.api.nvim_buf_get_lines(view.buf, 0, -1, false) == 1, 'dd hides the cut line')
  vim.api.nvim_feedkeys('p', 'x', false)
  vim.wait(50)
  check(#require('filess.clipboard').get_entries(ex) == 0, 'p mapping returns paste-back cut')
  check(#vim.api.nvim_buf_get_lines(view.buf, 0, -1, false) == 2, 'p restores the line')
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
  local new_lnum = line_of(view, 'new.txt')
  vim.api.nvim_win_set_cursor(ex.win_by_depth[1], { new_lnum, 0 })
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
  show_status(ex)
  local status_line = status_entry_line(ex)
  check(status_line == 'src/main.lua', 'status hover shows the project-relative path')
  local buf = require('filess.status').get_hover()
  check(line_hl({ buf = buf }, ex.status.entry_rows and next(ex.status.entry_rows)) == 'FilessClipboardCopy',
    'clipboard entries use the clipboard highlight')

  select_name(ex, long_name)
  require('filess.clipboard').copy(ex)
  show_status(ex)
  status_line = status_entry_line(ex)
  check(status_line:find(long_name, 1, true) ~= nil, 'status hover keeps the whole entry name')
  check(status_line:find('…', 1, true) == nil, 'status hover does not truncate paths')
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
  vim.api.nvim_feedkeys('y', 'x', false)
  vim.wait(50)
  check(copied_system_text == root .. '/a.txt\n' .. root .. '/b.txt', 'visual y exports both paths')
  check(#require('filess.clipboard').get_entries(ex) == 2, 'visual y copies both selected lines')
  local lines = vim.api.nvim_buf_get_lines(view.buf, 0, -1, false)
  check(#lines == 3, 'visual copy keeps selected lines visible')

  vim.api.nvim_win_set_cursor(win, { 1, 0 })
  vim.api.nvim_feedkeys('Vj', 'x', false)
  vim.wait(20)
  vim.api.nvim_feedkeys('d', 'x', false)
  vim.wait(50)
  lines = vim.api.nvim_buf_get_lines(view.buf, 0, -1, false)
  check(#require('filess.clipboard').get_entries(ex) == 2, 'visual d cuts both selected lines')
  check(copied_system_text == root .. '/a.txt\n' .. root .. '/b.txt', 'visual d exports both paths')
  check(#lines == 1 and lines[1] == 'c.txt', 'visual cut hides the selected lines')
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
  show_status(ex)
  check(ex.status.win ~= nil, 'status hover opens')
  local text = status_text(ex)
  check(text:find('R ', 1, true) ~= nil, 'visual block edit lists renames')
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

-- Restoring a cut into an otherwise empty directory ------------------------
section('restore cut into empty directory')
do
  local root = new_root('emptyrestore')
  write_file(root .. '/only.txt', 'only')
  local ex = open(root)
  local view = ex.views[root]
  select_name(ex, 'only.txt')
  require('filess.clipboard').cut(ex)
  local lines = vim.api.nvim_buf_get_lines(view.buf, 0, -1, false)
  check(#lines == 1 and lines[1] == '', 'cutting the only entry leaves the empty placeholder')
  check(require('filess.clipboard').cancel_cut(ex, root .. '/only.txt') == true,
    'cancel the only pending cut')
  lines = vim.api.nvim_buf_get_lines(view.buf, 0, -1, false)
  check(#lines == 1 and lines[1] == 'only.txt', 'restoring replaces the empty placeholder')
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

-- Copy and status hover ------------------------------------------------------
section('copy / status hover / cancel move')
do
  local root = new_root('copy')
  write_file(root .. '/src/a.txt', 'a')
  vim.fn.mkdir(root .. '/src/dst', 'p')
  local ex = open(root .. '/src')

  select_name(ex, 'a.txt')
  require('filess.clipboard').copy(ex)
  local entries = require('filess.clipboard').get_entries(ex)
  check(#entries == 1 and entries[1].op == 'copy', 'copy entry recorded')
  check(ex.status.win == nil, 'copy no longer opens a persistent status window')
  show_status(ex)
  local copy_line = status_entry_line(ex)
  check(copy_line ~= nil, 'status hover lists the copy entry')
  check(copy_line:find('%[copy%]') == nil, 'clipboard entry has no copy prefix')
  check(ex.clipboard.incremental == false, 'incremental clipboard is off by default')
  vim.api.nvim_feedkeys('+', 'x', false)
  check(ex.clipboard.incremental == true, '+ enables incremental clipboard')
  vim.api.nvim_feedkeys('+', 'x', false)
  check(ex.clipboard.incremental == false, '+ disables incremental clipboard again')
  require('filess.status').close(ex)
  check(require('filess.status').get_hover() == nil, 'the status hover can be closed')
  select_name(ex, 'a.txt')
  require('filess.clipboard').copy(ex)
  show_status(ex)
  check(require('filess.status').get_hover() ~= nil, 'status hover reopens')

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
  check(line_of(src_view, 'a.txt') == nil, 'cut source line is hidden in the buffer')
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
  check(line_of(src_view, 'a.txt') ~= nil, 'cancelling restores the hidden source line')
  close(ex)
end

-- Status hover border follows windows.border -------------------------------
section('status hover border')
do
  local root = new_root('clipborder')
  write_file(root .. '/a.txt', 'a')
  write_file(root .. '/b.txt', 'b')
  write_file(root .. '/c.txt', 'c')
  write_file(root .. '/d.txt', 'd')
  write_file(root .. '/e.txt', 'e')
  write_file(root .. '/f.txt', 'f')
  write_file(root .. '/g.txt', 'g')
  write_file(root .. '/h.txt', 'h')
  local ex = open(root, { windows = { border = 'double' } })
  select_name(ex, 'a.txt')
  require('filess.clipboard').copy(ex)
  show_status(ex)
  local win = select(2, require('filess.status').get_hover())
  local border = vim.api.nvim_win_get_config(win).border
  check(border[1] == '╔' and border[2] == '═', 'status hover uses windows.border')
  require('filess.status').close(ex)
  ex.opts.windows.border = 'single'
  show_status(ex)
  win = select(2, require('filess.status').get_hover())
  border = vim.api.nvim_win_get_config(win).border
  check(border[1] == '┌' and border[2] == '─', 'status hover border follows runtime config changes')
  close(ex)
end

-- Status hover shows clipboard entries and pending changes -------------------
section('status hover content')
do
  local root = new_root('statuscontent')
  write_file(root .. '/a.txt', 'a')
  write_file(root .. '/b.txt', 'b')
  local ex = open(root)
  local status = require('filess.status')

  status.hover(ex)
  check(status.get_hover() ~= nil, 'status hover opens with nothing to show')
  local empty_text = status_text(ex)
  check(empty_text:find('Clipboard (0)', 1, true) ~= nil
    and empty_text:find('Pending changes (0)', 1, true) ~= nil,
    'empty status hover shows both empty sections')
  status.close(ex)

  local view = ex.views[root]
  local status_mapped = false
  for _, mapping in ipairs(vim.api.nvim_buf_get_keymap(view.buf, 'n')) do
    if mapping.lhs == '<C-S>' then status_mapped = true end
  end
  check(status_mapped, '<C-S> is mapped to the status hover')
  vim.api.nvim_buf_set_text(view.buf, 1, 0, 1, 1, { 'renamed' })
  require('filess.view').refresh_meta(ex, view)
  show_status(ex)
  local hover_win = select(2, status.get_hover())
  local source_win = vim.api.nvim_get_current_win()
  local hover_cfg = vim.api.nvim_win_get_config(hover_win)
  check(hover_cfg.focusable == true, 'status hover is focusable')
  check(hover_cfg.zindex > vim.api.nvim_win_get_config(source_win).zindex,
    'status hover is above the explorer window')
  check(vim.api.nvim_win_get_height(hover_win) > vim.api.nvim_win_get_height(source_win),
    'status hover height is not limited by the explorer window')

  status.hover(ex)
  check(vim.api.nvim_get_current_win() == hover_win, 'calling status again focuses the hover')
  vim.api.nvim_feedkeys('q', 'x', false)
  vim.wait(20)
  check(status.get_hover() == nil, 'q closes the status hover')
  check(vim.api.nvim_get_current_win() == source_win, 'closing the hover returns focus')

  show_status(ex)
  local lines = vim.api.nvim_buf_get_lines(select(1, status.get_hover()), 0, -1, false)
  local text = table.concat(lines, '\n')
  check(text:find('Pending changes (1)', 1, true) ~= nil, 'status shows the pending change count')
  check(text:find('R ', 1, true) ~= nil, 'status uses the short R prefix for renames')
  check(text:find('renamed.txt', 1, true) ~= nil, 'status shows the rename target')

  local count_empty = 0
  for _, line in ipairs(lines) do
    if line == '' then count_empty = count_empty + 1 end
  end
  check(count_empty == 0, 'status hover has no blank lines')

  local ns = vim.api.nvim_get_namespaces()['filess_status']
  local marks = vim.api.nvim_buf_get_extmarks(select(1, status.get_hover()), ns, 0, -1, { details = true })
  local hl_by_line = {}
  for _, mark in ipairs(marks) do
    hl_by_line[mark[2] + 1] = mark[4] and mark[4].line_hl_group
  end
  local clipboard_row, pending_row
  for index, line in ipairs(lines) do
    if line:find('Clipboard', 1, true) ~= nil then clipboard_row = index end
    if line:find('Pending changes', 1, true) ~= nil then pending_row = index end
  end
  check(hl_by_line[clipboard_row] == 'FilessStatusHeader', 'clipboard header uses the header highlight')
  check(hl_by_line[pending_row] == 'FilessStatusHeader', 'pending header uses the header highlight')
  check(hl_by_line[#lines] == nil, 'pending action has no status highlight')

  select_name(ex, 'a.txt')
  require('filess.clipboard').copy(ex)
  show_status(ex)
  lines = vim.api.nvim_buf_get_lines(select(1, status.get_hover()), 0, -1, false)
  text = table.concat(lines, '\n')
  check(text:find('Clipboard (1) [single]', 1, true) ~= nil, 'status shows the clipboard state')
  check(text:find('%[copy%]') == nil and text:find('%[cut') == nil,
    'clipboard entries have no cut/copy prefixes')
  local entry_row = next(ex.status.entry_rows)
  check(entry_row ~= nil and line_hl({ buf = select(1, status.get_hover()) }, entry_row) == 'FilessClipboardCopy',
    'clipboard entries keep the clipboard highlight')

  require('filess.clipboard').clear_all(ex)
  check(status.get_hover() ~= nil, 'clearing the clipboard keeps the hover open')
  show_status(ex)
  lines = vim.api.nvim_buf_get_lines(select(1, status.get_hover()), 0, -1, false)
  text = table.concat(lines, '\n')
  check(text:find('Clipboard (0)', 1, true) ~= nil, 'clearing shows an empty clipboard')
  check(text:find('Pending changes (1)', 1, true) ~= nil,
    'clearing the clipboard keeps pending changes visible')

  status.close(ex)
  check(status.get_hover() == nil, 'status hover closes on demand')
  vim.api.nvim_buf_set_text(view.buf, 0, 0, 0, 1, { 'A' })
  require('filess.view').refresh_meta(ex, view)
  status.refresh(ex)
  check(status.get_hover() == nil, 'edits do not reopen a closed status hover')
  show_status(ex)
  check(status.get_hover() ~= nil, 'status hover can reopen')
  vim.cmd('doautocmd CursorMoved')
  vim.wait(20)
  check(status.get_hover() == nil, 'status hover closes when the cursor moves')
  status.close(ex)
  close(ex)
end

-- Entry info hover -----------------------------------------------------------
section('entry info hover')
do
  local root = new_root('entryinfo')
  write_file(root .. '/a.lua', string.rep('x', 1500))
  write_file(root .. '/dir/b.txt', 'b')
  local ex = open(root)
  local info = require('filess.info')
  local view = ex.views[root]

  focus_line(ex, view, 'a.lua')
  info.hover(ex)
  local buf, win = info.get_hover()
  check(buf ~= nil and win ~= nil, 'K opens the entry info hover')
  local text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n')
  local path_line = text:match('Path: ([^\n]+)')
  check(path_line ~= nil and path_line:match('a%.lua$') ~= nil, 'info shows the entry path')
  check(text:find('Type: file', 1, true) ~= nil, 'info shows the entry type')
  local file_size = vim.uv.fs_stat(root .. '/a.lua').size
  check(text:find('Size: 1.5 KiB', 1, true) ~= nil, 'info shows the human-readable size')
  check(text:find(string.format('(%d bytes)', file_size), 1, true) ~= nil, 'info shows the exact size')
  check(text:find('Created: ', 1, true) ~= nil, 'info shows the creation time')
  check(text:match('Modified: %d%d%d%d%-%d%d%-%d%d %d%d:%d%d:%d%d') ~= nil,
    'info shows the modification time')
  check(text:find('Filetype: lua', 1, true) ~= nil, 'info shows the detected filetype')

  local hover_win = select(2, info.get_hover())
  local source_win = vim.api.nvim_get_current_win()
  local hover_cfg = vim.api.nvim_win_get_config(hover_win)
  check(hover_cfg.focusable == true, 'info hover is focusable')
  check(hover_cfg.title ~= nil and hover_cfg.title[1][1] == ' Info ', 'info hover has an Info title')
  info.hover(ex)
  check(vim.api.nvim_get_current_win() == hover_win, 'calling info again focuses the hover')
  vim.api.nvim_feedkeys('q', 'x', false)
  vim.wait(20)
  check(info.get_hover() == nil, 'q closes the info hover')
  check(vim.api.nvim_get_current_win() == source_win, 'closing the info hover returns focus')

  focus_line(ex, view, 'dir')
  info.hover(ex)
  buf = info.get_hover()
  text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n')
  check(text:find('Type: directory', 1, true) ~= nil, 'info labels directories')
  check(text:find('Filetype: directory', 1, true) ~= nil, 'info uses directory as the directory filetype')
  check(text:find('Size: 0 B …', 1, true) ~= nil, 'directory size starts incrementally')
  vim.wait(2000, function()
    text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n')
    return text:find('Size: 2 B', 1, true) ~= nil and text:find('…', 1, true) == nil
  end)
  check(text:find('Size: 2 B', 1, true) ~= nil, 'directory size finishes with the scanned total')
  vim.cmd('doautocmd CursorMoved')
  vim.wait(20)
  check(info.get_hover() == nil, 'info hover closes when the cursor moves')

  local k_info, ctrl_s_status = false, false
  for _, mapping in ipairs(vim.api.nvim_buf_get_keymap(view.buf, 'n')) do
    if mapping.lhs == 'K' then k_info = true end
    if mapping.lhs == '<C-S>' then ctrl_s_status = true end
  end
  check(k_info, 'K is mapped to the entry info hover')
  check(ctrl_s_status, '<C-S> is mapped to the status hover')
  close(ex)
end

-- Status hover d removes clipboard/pending entries --------------------------
section('status hover d')
do
  local root = new_root('statusd')
  write_file(root .. '/a.txt', 'a')
  write_file(root .. '/b.txt', 'b')
  local ex = open(root)
  local status = require('filess.status')
  local clipboard = require('filess.clipboard')
  local view = ex.views[root]

  select_name(ex, 'a.txt')
  clipboard.copy(ex)
  show_status(ex)
  status.hover(ex)
  local entry_row = next(ex.status.entry_rows)
  vim.api.nvim_win_set_cursor(select(2, status.get_hover()), { entry_row, 0 })
  vim.api.nvim_feedkeys('d', 'x', false)
  vim.wait(20)
  check(#clipboard.get_entries(ex) == 0, 'd removes the clipboard entry')
  check(status.get_hover() ~= nil, 'd keeps the empty status hover open')
  check(status_text(ex):find('Clipboard (0)', 1, true) ~= nil,
    'the empty clipboard section is refreshed')
  status.close(ex)

  local b_lnum = line_of(view, 'b.txt')
  vim.api.nvim_buf_set_text(view.buf, b_lnum - 1, 0, b_lnum - 1, 1, { 'B' })
  require('filess.view').refresh_meta(ex, view)
  show_status(ex)
  status.hover(ex)
  local action_row = next(ex.status.action_rows)
  vim.api.nvim_win_set_cursor(select(2, status.get_hover()), { action_row, 0 })
  vim.api.nvim_feedkeys('d', 'x', false)
  vim.wait(20)
  check(line_of(view, 'b.txt') ~= nil and line_of(view, 'B.txt') == nil,
    'd reverts the pending rename')
  check(status.get_hover() ~= nil, 'd keeps the hover open after the last pending change')
  check(status_text(ex):find('Pending changes (0)', 1, true) ~= nil,
    'the empty pending section is refreshed')
  status.close(ex)

  select_name(ex, 'a.txt')
  clipboard.cut(ex)
  check(line_of(view, 'a.txt') == nil, 'cut source hidden before d')
  show_status(ex)
  status.hover(ex)
  local cut_row = next(ex.status.action_rows)
  vim.api.nvim_win_set_cursor(select(2, status.get_hover()), { cut_row, 0 })
  vim.api.nvim_feedkeys('d', 'x', false)
  vim.wait(20)
  check(line_of(view, 'a.txt') ~= nil, 'd cancels the pending cut and restores the source')
  check(status.get_hover() ~= nil, 'd keeps the hover open after cancelling the cut')
  status.close(ex)
  close(ex)
end

-- Short pending prefixes ----------------------------------------------------
section('pending prefixes and icons')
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

  show_status(ex)
  local buf = select(1, status.get_hover())
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local function find_action(prefix)
    for index, line in ipairs(lines) do
      if line:sub(1, #prefix) == prefix and line:sub(#prefix + 1, #prefix + 1) == ' ' then
        return index, line
      end
    end
  end
  local rename_row, rename_line = find_action('R')
  local copy_row, copy_line = find_action('C')
  local delete_row, delete_line = find_action('D')
  local create_row, create_line = find_action('N')
  local move_row, move_line = find_action('M')
  check(rename_row and copy_row and delete_row and create_row and move_row,
    'status lists the short pending prefixes')
  check(rename_line:sub(1, 2) == 'R ' and copy_line:sub(1, 2) == 'C '
    and delete_line:sub(1, 2) == 'D ' and create_line:sub(1, 2) == 'N '
    and move_line:sub(1, 2) == 'M ',
    'pending prefixes are one column wide')
  check(lines[copy_row + 1]:sub(1, 5) == '  -> ',
    'two-path continuation aligns after the short prefix')

  check(line_hl({ buf = buf }, rename_row) == nil and line_hl({ buf = buf }, copy_row) == nil
    and line_hl({ buf = buf }, delete_row) == nil and line_hl({ buf = buf }, create_row) == nil,
    'pending actions have no status highlight')
  check(line_hl({ buf = buf }, next(ex.status.entry_rows)) == 'FilessClipboardCut',
    'the clipboard entry keeps its highlight')

  local count_empty = 0
  for _, line in ipairs(lines) do
    if line == '' then count_empty = count_empty + 1 end
  end
  check(count_empty == 0, 'pending status has no blank lines')

  local signs = 0
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, -1, 0, -1, { details = true })) do
    if mark[4] and mark[4].sign_text ~= nil then signs = signs + 1 end
  end
  check(signs >= 5, 'pending changes and clipboard entries have icons')

  check(line_of(view, 'del.txt') == nil and line_of(view, 'move.txt') == nil,
    'cut sources disappear from the explorer')
  check(line_of(view, 'copy.txt') ~= nil and line_of(view, 'Ren.txt') ~= nil,
    'copy sources and renamed lines stay visible')
  check(line_hl(view, line_of(view, 'Ren.txt')) == nil,
    'explorer lines have no pending highlight')
  local dst = ex.views[util.norm(root .. '/dst')]
  check(line_of(dst, 'copy.txt') ~= nil and line_of(dst, 'move.txt') ~= nil,
    'copy and move targets are visible')
  check(line_hl(dst, line_of(dst, 'copy.txt')) == nil and line_hl(dst, line_of(dst, 'move.txt')) == nil,
    'target lines have no pending highlight')
  close(ex)
end

-- Clear pending changes with _ ----------------------------------------------
section('clear pending changes')
do
  local root = new_root('clearpending')
  write_file(root .. '/a.txt', 'a')
  write_file(root .. '/b.txt', 'b')
  write_file(root .. '/c.txt', 'c')
  vim.fn.mkdir(root .. '/dst', 'p')
  local ex = open(root)
  local clipboard = require('filess.clipboard')
  local status = require('filess.status')
  local view = ex.views[root]

  local a_lnum = line_of(view, 'a.txt')
  vim.api.nvim_buf_set_text(view.buf, a_lnum - 1, 0, a_lnum - 1, 1, { 'A' })
  vim.api.nvim_buf_set_lines(view.buf, -1, -1, false, { 'new.txt' })
  local b_lnum = line_of(view, 'b.txt')
  require('filess.view').delete_lines(ex, view, { b_lnum })

  select_name(ex, 'A.txt')
  clipboard.copy(ex)
  go_in(ex, 'dst')
  clipboard.paste(ex)
  local dst = current_view(ex)
  check(vim.tbl_contains(vim.api.nvim_buf_get_lines(dst.buf, 0, -1, false), 'A.txt'),
    'copy target exists before clearing')

  require('filess.explorer').set_depth(ex, 1, { focus = true })
  select_name(ex, 'c.txt')
  clipboard.cut(ex)
  show_status(ex)
  local status_text_before = status_text(ex)
  check(status_text_before:find('Pending changes', 1, true) ~= nil,
    'pending changes are listed before clearing')

  local clear_mapping = false
  for _, mapping in ipairs(vim.api.nvim_buf_get_keymap(view.buf, 'n')) do
    if mapping.lhs == '_' then clear_mapping = true end
  end
  check(clear_mapping, '_ is mapped to clear pending changes')

  status.clear_pending(ex)
  check(status.get_hover() ~= nil, 'clearing pending keeps the status hover open')
  check(status_text(ex):find('Pending changes (0)', 1, true) ~= nil,
    'clearing pending refreshes the empty pending section')
  check(#require('filess.sync').compute(ex) == 0, 'clearing pending removes every pending action')
  check(not vim.tbl_contains(vim.api.nvim_buf_get_lines(dst.buf, 0, -1, false), 'A.txt'),
    'clearing pending removes pasted copy targets')
  local lines = vim.api.nvim_buf_get_lines(view.buf, 0, -1, false)
  check(vim.tbl_contains(lines, 'a.txt') and vim.tbl_contains(lines, 'b.txt')
    and vim.tbl_contains(lines, 'c.txt') and not vim.tbl_contains(lines, 'new.txt'),
    'clearing pending restores the on-disk directory state')

  local old_confirm = util.confirm
  local confirm_calls = 0
  util.confirm = function() confirm_calls = confirm_calls + 1; return 1 end
  local ok = require('filess').close()
  util.confirm = old_confirm
  check(ok ~= false and confirm_calls == 0,
    'closing after clearing pending does not ask about pending changes')
end

-- Copy targets stay separate from source renames ------------------------------
section('copy target tracking')
do
  local root = new_root('copytrack')
  write_file(root .. '/a.txt', 'a')
  vim.fn.mkdir(root .. '/dst', 'p')
  local ex = open(root)
  local clipboard = require('filess.clipboard')

  select_name(ex, 'a.txt')
  clipboard.copy(ex)
  go_in(ex, 'dst')
  clipboard.paste(ex)
  require('filess.explorer').set_depth(ex, 1, { focus = true })

  local view = ex.views[root]
  local a_lnum = line_of(view, 'a.txt')
  vim.api.nvim_buf_set_text(view.buf, a_lnum - 1, 0, a_lnum - 1, 1, { 'A' })
  require('filess.view').refresh_meta(ex, view)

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

  local dst = ex.views[root .. '/dst']
  check(vim.tbl_contains(vim.api.nvim_buf_get_lines(dst.buf, 0, -1, false), 'a.txt'),
    'copied target stays visible')
  check(vim.api.nvim_buf_get_lines(view.buf, a_lnum - 1, a_lnum, false)[1] == 'A.txt',
    'source rename stays visible')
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

  select_name(ex, 'b.txt')
  clipboard.copy(ex)
  local entries = clipboard.get_entries(ex)
  check(#entries == 1 and entries[1].name == 'b.txt',
    'non-incremental copy replaces the previous entry')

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

  check(clipboard.remove_entry(ex, 1) == true, 'removing the last entry succeeds')
  check(#clipboard.get_entries(ex) == 0, 'removing the last entry empties the clipboard')

  select_name(ex, 'a.txt')
  clipboard.copy(ex)
  clipboard.clear_all(ex)
  check(#clipboard.get_entries(ex) == 0, '- clears every entry')
  clipboard.clear_all(ex)
  check(#clipboard.get_entries(ex) == 0, 'clearing an empty clipboard is harmless')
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
  show_status(ex)
  local text = status_text(ex)
  check(text:find('D ', 1, true) ~= nil, 'the pending delete stays listed in the status hover')

  clipboard.clear_all(ex)
  check(#clipboard.get_entries(ex) == 0, 'clear removes the visible clipboard entries')
  check(#ex.clipboard.pending_cuts == 1, 'clear keeps the detached pending cut')
  check(has_delete(), 'clear does not cancel the pending delete')
  show_status(ex)
  check(status.get_hover() ~= nil, 'the status hover still shows the pending change')
  check(clipboard.cancel_cut(ex, root .. '/a.txt') == true, 'the retained pending cut can be cancelled')
  check(not has_delete(), 'cancelling the retained cut clears the pending delete')
  status.close(ex)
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
  check(line_of(src, 'a.txt') == nil, 'cut source stays hidden')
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
  vim.wait(50)
  check(entry.pasted == true, 'renaming a pasted target keeps the cut pasted')
  check(entry.target_instance ~= nil, 'renamed target keeps a tracked instance')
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
  check(line_of(ex.views[ex.anchor], 'a.txt') == nil, 'cut source stays hidden after clipboard removal')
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
  check(line_of(ex.views[ex.anchor], 'a.txt') ~= nil, 'cancelling restores the hidden source')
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
  check(line_of(view, 'b.txt') == nil, 'cut line is hidden before sync')
  local ok, calls = sync_with_answer(1, ex)
  check(ok == true and calls == 1, 'unpasted cut asks for delete confirmation')
  check(not util.exists(root .. '/b.txt'), 'unpasted cut deletes the file at sync')
  check(line_of(view, 'b.txt') == nil, 'deleted cut line disappears after refresh')
  check(#require('filess.clipboard').get_entries(ex) == 0, 'cut entry is consumed')
  close(ex)
end

-- Undo restores cut lines and cancels the cut --------------------------------
section('undo cut')
do
  local root = new_root('undocut')
  write_file(root .. '/a.txt', 'a')
  write_file(root .. '/b.txt', 'b')
  local ex = open(root)
  local view = ex.views[root]
  local win = ex.win_by_depth[1]
  vim.api.nvim_set_current_win(win)
  vim.api.nvim_win_set_cursor(win, { 1, 0 })

  vim.api.nvim_feedkeys('dd', 'x', false)
  vim.wait(50)
  check(#require('filess.clipboard').get_entries(ex) == 1, 'dd cut is recorded')
  check(line_of(view, 'a.txt') == nil, 'dd hides the source line')

  vim.api.nvim_feedkeys('u', 'x', false)
  vim.wait(100)
  check(line_of(view, 'a.txt') ~= nil, 'u restores the cut source line')
  check(#require('filess.clipboard').get_entries(ex) == 0, 'u removes the cut entry')
  check(#require('filess.sync').compute(ex) == 0, 'u leaves no pending file actions')

  -- Multi-line cuts stay a single undo step.
  vim.api.nvim_win_set_cursor(win, { 1, 0 })
  vim.api.nvim_feedkeys('Vj', 'x', false)
  vim.wait(20)
  vim.api.nvim_feedkeys('d', 'x', false)
  vim.wait(50)
  check(#require('filess.clipboard').get_entries(ex) == 2, 'visual cut records every entry')
  check(line_of(view, 'a.txt') == nil and line_of(view, 'b.txt') == nil, 'visual cut hides every line')
  vim.api.nvim_feedkeys('u', 'x', false)
  vim.wait(100)
  check(line_of(view, 'a.txt') ~= nil and line_of(view, 'b.txt') ~= nil,
    'one undo restores every cut line')
  check(#require('filess.clipboard').get_entries(ex) == 0, 'one undo clears every cut entry')
  check(#require('filess.sync').compute(ex) == 0, 'one undo leaves no pending actions')

  -- A visible duplicate (pasted copy) keeps the same path id; it must not be
  -- mistaken for the restored cut source.
  select_name(ex, 'a.txt')
  require('filess.clipboard').copy(ex)
  require('filess.clipboard').paste(ex)
  vim.wait(50)
  check(#require('filess.clipboard').get_entries(ex) == 1, 'copy entry is recorded for the duplicate')
  vim.api.nvim_win_set_cursor(win, { line_of(view, 'a.txt'), 0 })
  require('filess.clipboard').cut(ex)
  vim.wait(50)
  check(#require('filess.clipboard').get_entries(ex) == 1, 'visible duplicate does not cancel the cut')
  check(line_of(view, 'a.txt') ~= nil, 'the duplicate line stays visible')
  vim.api.nvim_feedkeys('u', 'x', false)
  vim.wait(100)
  check(#require('filess.clipboard').get_entries(ex) == 0, 'undo cancels the cut with a duplicate present')
  check(#require('filess.sync').compute(ex) == 0, 'undo leaves no pending actions with a duplicate present')
  close(ex)
end

-- Undoing a cut after pasting keeps the pasted line as a copy ---------------
section('undo cut after paste')
do
  local root = new_root('undocutpaste')
  write_file(root .. '/src/a.txt', 'a')
  vim.fn.mkdir(root .. '/src/dst', 'p')
  local ex = open(root .. '/src')
  select_name(ex, 'a.txt')
  require('filess.clipboard').cut(ex)
  go_in(ex, 'dst')
  require('filess.clipboard').paste(ex)
  check(line_of(current_view(ex), 'a.txt') ~= nil, 'pasted target exists before undo')
  require('filess.explorer').set_depth(ex, 1, { focus = true })
  local src_view = ex.views[ex.anchor]
  check(line_of(src_view, 'a.txt') == nil, 'cut source is hidden before undo')
  vim.api.nvim_feedkeys('u', 'x', false)
  vim.wait(100)
  check(line_of(src_view, 'a.txt') ~= nil, 'u restores the source line after a paste')
  check(#require('filess.clipboard').get_entries(ex) == 0, 'u forgets the pasted cut')
  local has_copy, has_delete = false, false
  for _, action in ipairs(require('filess.sync').compute(ex)) do
    if action.action == 'copy' and util.norm(action.to) == util.norm(root .. '/src/dst/a.txt') then has_copy = true end
    if action.action == 'delete' and util.norm(action.from) == util.norm(root .. '/src/a.txt') then has_delete = true end
  end
  check(has_copy and not has_delete, 'the remaining pasted target becomes a copy')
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

-- Going out above the anchor ------------------------------------------------
section('go out above anchor')
do
  local base = new_root('gooutparent')
  write_file(base .. '/one/two/leaf.txt', 'leaf')
  local two = util.norm(base .. '/one/two')
  local one = util.norm(base .. '/one')
  local ex = open(two)
  local ex_mod = require('filess.explorer')
  check(ex.anchor == two and ex.branch[1] == two, 'anchor is the opened directory')

  ex_mod.go_out()
  check(ex.branch[1] == one and ex.depth_focus == 1, 'h opens the parent above the anchor')
  check(ex.branch[2] == two, 'the previous root stays in the branch')
  local parent_win = ex.win_by_depth[1]
  local parent_view = ex.views[one]
  check(parent_win ~= nil and parent_view ~= nil, 'parent column is shown')
  local two_lnum = line_of(parent_view, 'two')
  check(two_lnum ~= nil and vim.api.nvim_win_get_cursor(parent_win)[1] == two_lnum,
    'parent column selects the previous root')

  ex_mod.go_out()
  check(ex.branch[1] == util.norm(base) and ex.depth_focus == 1, 'h can go above the new root')
  check(ex.branch[2] == one and ex.branch[3] == two, 'the old branch is kept')
  local base_view = ex.views[util.norm(base)]
  local one_lnum = line_of(base_view, 'one')
  check(vim.api.nvim_win_get_cursor(ex.win_by_depth[1])[1] == one_lnum,
    'each new parent selects the directory below it')

  ex_mod.reset(ex)
  check(#ex.branch == 1 and ex.branch[1] == two, 'reset still returns to the anchor')
  check(ex.depth_focus == 1, 'reset focuses the anchor')

  ex_mod.go_out_plus()
  check(#ex.branch == 1 and ex.branch[1] == one and ex.depth_focus == 1,
    'go out plus can step above the anchor and trims the branch')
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
  check(not vim.tbl_contains(preview_lines, 'b.txt'), 'preview hides the cut source entry')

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

-- Remember layout: columns, focus, cursor, and scroll ----------------------
section('session restore')
do
  local session = require('filess.session')
  local state = require('filess.state')

  local original_restore = state.config.options.restore_session
  state.config.options.restore_session = true
  session.clear()

  local root = new_root('session')
  vim.fn.mkdir(root .. '/sub', 'p')
  write_file(root .. '/sub/inner.txt', 'inner')
  for index = 1, 60 do
    write_file(root .. '/f' .. string.format('%02d', index) .. '.txt', 'x')
  end

  local ex = open(root)
  local view = ex.views[util.norm(root)]
  local win = ex.win_by_depth[1]
  vim.api.nvim_win_set_cursor(win, { line_of(view, 'f50.txt'), 0 })
  close(ex)

  local saved = session.load()
  check(saved ~= nil, 'closing the explorer remembers the layout')
  check(saved.anchor == util.norm(root), 'session remembers the anchor')
  check(#saved.branch == 1 and saved.branch[1] == util.norm(root), 'session remembers the columns')
  check(saved.depth_focus == 1, 'session remembers the focused column')
  local saved_view = saved.views[util.norm(root)]
  check(saved_view ~= nil and saved_view.cursor_name == 'f50.txt', 'session remembers the cursor entry')
  local saved_topline = saved_view and saved_view.topline

  local restored = require('filess').open()
  check(restored ~= nil and restored.anchor == util.norm(root), 'no-argument open restores the anchor')
  local restored_view = restored.views[util.norm(root)]
  local restored_win = restored.win_by_depth[1]
  local restored_lnum = vim.api.nvim_win_get_cursor(restored_win)[1]
  check(restored_view.meta[restored_lnum].name == 'f50.txt', 'restored cursor lands on the same entry')
  check(vim.fn.getwininfo(restored_win)[1].topline == saved_topline,
    'restored window keeps the scroll position')

  -- Columns and the focused depth are restored as well.
  close(restored)
  local branch_ex = open(root)
  go_in(branch_ex, 'sub')
  local child = branch_ex.views[util.norm(root .. '/sub')]
  vim.api.nvim_win_set_cursor(branch_ex.win_by_depth[2], { line_of(child, 'inner.txt'), 0 })
  close(branch_ex)

  saved = session.load()
  check(saved ~= nil and #saved.branch == 2, 'session remembers every open column')
  check(saved.depth_focus == 2, 'session remembers the focused column depth')

  restored = require('filess').open()
  check(#restored.branch == 2 and restored.branch[2] == util.norm(root .. '/sub'),
    'no-argument open restores the branch')
  check(restored.depth_focus == 2, 'no-argument open restores the focused column')
  local restored_child_win = restored.win_by_depth[2]
  local restored_child = restored.views[util.norm(root .. '/sub')]
  check(restored_child_win ~= nil and vim.api.nvim_get_current_win() == restored_child_win,
    'restored focus is on the remembered column')
  local child_cursor = restored_child_win and vim.api.nvim_win_get_cursor(restored_child_win)[1] or 0
  check(restored_child.meta[child_cursor] ~= nil and restored_child.meta[child_cursor].name == 'inner.txt',
    'restored child cursor lands on the same entry')
  close(restored)

  -- Explicit paths still open what was asked for.
  local other = new_root('sessionother')
  write_file(other .. '/only.txt', 'only')
  local explicit = require('filess').open(other)
  check(explicit.anchor == util.norm(other) and #explicit.branch == 1,
    'an explicit path is opened instead of the remembered layout')
  close(explicit)

  -- Missing directories fall back to the working directory.
  vim.fn.delete(root, 'rf')
  vim.fn.delete(other, 'rf')
  local fallback = require('filess').open()
  check(fallback ~= nil and fallback.anchor == util.norm(vim.fn.getcwd()),
    'a stale layout falls back to the working directory')
  close(fallback)

  -- The layout is runtime state only: a fresh Neovim has no layout.
  session.clear()
  check(session.load() == nil, 'clearing the runtime layout forgets it')
  local fresh = require('filess').open()
  check(fresh.anchor == util.norm(vim.fn.getcwd()), 'a cleared layout opens the working directory')
  close(fresh)

  -- The stored layout is tied to the working directory it was opened from.
  local original_cwd = vim.fn.getcwd()
  local session_root = new_root('sessioncwdanchor')
  write_file(session_root .. '/a.txt', 'a')
  close(open(session_root))
  local new_cwd = new_root('sessioncwd')
  vim.fn.chdir(new_cwd)
  check(session.load() == nil, 'a changed working directory ignores the remembered layout')
  local cwd_open = require('filess').open()
  check(cwd_open.anchor == util.norm(new_cwd), 'a changed working directory opens the new directory')
  require('filess.explorer').reset(cwd_open)
  check(cwd_open.branch[1] == util.norm(new_cwd), 'reset goes to the new working directory')
  close(cwd_open)

  -- Changing cwd while the explorer is open associates it with the old cwd.
  vim.fn.chdir(original_cwd)
  local session_root2 = new_root('sessioncwdanchor2')
  write_file(session_root2 .. '/a.txt', 'a')
  local before_cd = open(session_root2)
  vim.fn.chdir(new_cwd)
  close(before_cd)
  local after_cd = require('filess').open()
  check(after_cd.anchor == util.norm(new_cwd), 'a layout opened before :cd is not restored in the new cwd')
  close(after_cd)
  vim.fn.chdir(original_cwd)

  state.config.options.restore_session = false
  check(session.load() == nil, 'restore_session = false disables restoring')
  local scratch = new_root('sessiondisabled')
  write_file(scratch .. '/x.txt', 'x')
  local disabled = open(scratch)
  check(session.save(disabled) == false, 'restore_session = false disables saving')
  close(disabled)

  state.config.options.restore_session = original_restore
  session.clear()
end

-- Git status and diagnostic decorations --------------------------------------
section('git and diagnostics decorations')
do
  local git = require('filess.git')

  local parsed = git._parse('/repo', 'M  sub/mod.txt\0?? new.txt\0!! cache/\0R  renamed.txt\0old.txt\0')
  check(parsed.files['/repo/sub/mod.txt'] == 'M', 'parser reads modified files')
  check(parsed.files['/repo/new.txt'] == '?', 'parser reads untracked files')
  check(parsed.files['/repo/renamed.txt'] == 'R', 'parser reads renames')
  check(parsed.ignored_dirs['/repo/cache'] == true, 'parser reads ignored directories')
  check(parsed.dirs['/repo/sub'] == 'M', 'status bubbles up to parent directories')

  local root = new_root('decorations')
  write_file(root .. '/sub/mod.txt', 'mod')
  write_file(root .. '/clean.txt', 'clean')
  write_file(root .. '/.gitignore', 'ignored.txt\nignored-dir/\nsub/ignored.txt\n')
  local has_git = vim.fn.executable('git') == 1
  if has_git then
    vim.fn.system({ 'git', '-C', root, 'init', '-q' })
    vim.fn.system({ 'git', '-C', root, 'config', 'user.email', 'test@example.com' })
    vim.fn.system({ 'git', '-C', root, 'config', 'user.name', 'test' })
    vim.fn.system({ 'git', '-C', root, 'add', '-A' })
    vim.fn.system({ 'git', '-C', root, '-c', 'commit.gpgsign=false', 'commit', '-qm', 'init' })
    write_file(root .. '/sub/mod.txt', 'changed')
    write_file(root .. '/new.txt', 'new')
    write_file(root .. '/ignored.txt', 'ignored')
    write_file(root .. '/ignored-dir/inside.txt', 'inside')
    write_file(root .. '/sub/ignored.txt', 'ignored')
  end

  local ex = open(root)
  local view = ex.views[root]
  local decor_ns = vim.api.nvim_get_namespaces()['filess_decor']

  local function extmarks_at(lnum)
    return vim.api.nvim_buf_get_extmarks(view.buf, decor_ns, { lnum - 1, 0 }, { lnum - 1, -1 },
      { details = true, hl_name = true })
  end
  local function virt_text_for(name)
    local lnum = line_of(view, name)
    if lnum == nil then return nil end
    for _, mark in ipairs(extmarks_at(lnum)) do
      local details = mark[4]
      if details ~= nil and details.virt_text ~= nil then
        local text = ''
        for _, chunk in ipairs(details.virt_text) do text = text .. chunk[1] end
        return text
      end
    end
    return nil
  end
  local function hl_for(name)
    local lnum = line_of(view, name)
    if lnum == nil then return nil end
    for _, mark in ipairs(extmarks_at(lnum)) do
      local details = mark[4]
      if details ~= nil and details.hl_group ~= nil then return details.hl_group end
    end
    return nil
  end

  if has_git then
    vim.wait(3000, function()
      local text = virt_text_for('sub')
      return text ~= nil and text:find('M', 1, true) ~= nil
    end)
    local sub_text = virt_text_for('sub')
    check(sub_text ~= nil and sub_text:find('M', 1, true) ~= nil,
      'git status is aggregated onto the containing directory')
    local new_text = virt_text_for('new.txt')
    check(new_text ~= nil and new_text:find('?', 1, true) ~= nil, 'untracked files show a question mark')
    check(hl_for('ignored.txt') == 'FilessGitIgnored', 'ignored files are dimmed')
    check(hl_for('ignored-dir') == 'FilessGitIgnored', 'ignored directories are dimmed')
    check(virt_text_for('clean.txt') == nil, 'clean files have no git decoration')
  else
    print('skip git integration checks: git executable not found')
  end

  local diag_path = root .. '/clean.txt'
  local diag_buf = vim.fn.bufadd(diag_path)
  vim.fn.bufload(diag_buf)
  local diag_ns = vim.api.nvim_create_namespace('filess_test_diagnostics')
  local severity = vim.diagnostic.severity
  local function set_diags(list)
    vim.diagnostic.set(diag_ns, diag_buf, list)
    require('filess.decor').refresh(ex, view)
  end

  set_diags({ { lnum = 0, col = 0, severity = severity.INFO, message = 'info' } })
  local text = virt_text_for('clean.txt') or ''
  check(text:find('󰋽', 1, true) ~= nil and text:find('1', 1, true) ~= nil,
    'information diagnostics show their icon and count')

  set_diags({
    { lnum = 0, col = 0, severity = severity.INFO, message = 'info' },
    { lnum = 0, col = 1, severity = severity.WARN, message = 'warn' },
  })
  text = virt_text_for('clean.txt') or ''
  check(text:find('󰀪', 1, true) ~= nil and text:find('󰋽', 1, true) == nil,
    'warnings override information')

  set_diags({
    { lnum = 0, col = 0, severity = severity.ERROR, message = 'error one' },
    { lnum = 0, col = 1, severity = severity.ERROR, message = 'error two' },
    { lnum = 0, col = 2, severity = severity.WARN, message = 'warn' },
  })
  text = virt_text_for('clean.txt') or ''
  check(text:find('󰅚', 1, true) ~= nil and text:find('2', 1, true) ~= nil
    and text:find('󰀪', 1, true) == nil, 'errors override warnings and count errors')

  ex.opts.content.diagnostics = false
  require('filess.decor').refresh(ex, view)
  check(virt_text_for('clean.txt') == nil, 'content.diagnostics = false disables diagnostics')
  ex.opts.content.diagnostics = true

  vim.diagnostic.reset(diag_ns, diag_buf)
  require('filess.decor').refresh(ex, view)
  check(virt_text_for('clean.txt') == nil, 'removing diagnostics clears the decoration')

  -- The directory preview lists entries with the same decorations.
  ex.opts.windows.preview = true
  local function preview_marks(name)
    local buf = ex.preview.buf
    if buf == nil or not vim.api.nvim_buf_is_valid(buf) then return nil end
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    for lnum, line in ipairs(lines) do
      if line == name then
        return vim.api.nvim_buf_get_extmarks(buf, decor_ns, { lnum - 1, 0 }, { lnum - 1, -1 },
          { details = true, hl_name = true })
      end
    end
    return nil
  end
  local function preview_virt(name)
    for _, mark in ipairs(preview_marks(name) or {}) do
      local details = mark[4]
      if details ~= nil and details.virt_text ~= nil then
        local text = ''
        for _, chunk in ipairs(details.virt_text) do text = text .. chunk[1] end
        return text
      end
    end
    return nil
  end
  local function preview_hl(name)
    for _, mark in ipairs(preview_marks(name) or {}) do
      local details = mark[4]
      if details ~= nil and details.hl_group ~= nil then return details.hl_group end
    end
    return nil
  end

  focus_line(ex, view, 'sub')
  require('filess.explorer').update_preview(ex)
  check(ex.preview.path == util.norm(root .. '/sub'), 'preview shows the directory under the cursor')
  if has_git then
    vim.wait(1000, function() return preview_virt('mod.txt') ~= nil end)
    local preview_mod = preview_virt('mod.txt')
    check(preview_mod ~= nil and preview_mod:find('M', 1, true) ~= nil,
      'directory preview files show git status')
    check(preview_hl('ignored.txt') == 'FilessGitIgnored',
      'directory preview dims ignored files')
  end

  -- A pending new entry has no path; later preview lines must stay aligned.
  go_in(ex, 'sub')
  local sub_view = ex.views[util.norm(root .. '/sub')]
  vim.api.nvim_buf_set_lines(sub_view.buf, 0, 0, false, { 'pending.txt' })
  require('filess.view').refresh_meta(ex, sub_view)
  require('filess.explorer').go_out()
  focus_line(ex, view, 'sub')
  require('filess.explorer').update_preview(ex)
  if has_git then
    local pending_mod = preview_virt('mod.txt')
    check(pending_mod ~= nil and pending_mod:find('M', 1, true) ~= nil,
      'pending preview entries keep later decorations aligned')
  end

  local mod_path = root .. '/sub/mod.txt'
  local mod_buf = vim.fn.bufadd(mod_path)
  vim.fn.bufload(mod_buf)
  local preview_diag_ns = vim.api.nvim_create_namespace('filess_test_preview_diagnostics')
  vim.diagnostic.set(preview_diag_ns, mod_buf, {
    { lnum = 0, col = 0, severity = severity.WARN, message = 'preview warn' },
  })
  require('filess.explorer').update_preview(ex)
  local preview_mod = preview_virt('mod.txt') or ''
  check(preview_mod:find('󰀪', 1, true) ~= nil, 'directory preview files show diagnostics')
  vim.diagnostic.reset(preview_diag_ns, mod_buf)

  focus_line(ex, view, 'clean.txt')
  require('filess.explorer').update_preview(ex)
  check(ex.preview.path == util.norm(root .. '/clean.txt'), 'preview switches to file contents')
  check(#vim.api.nvim_buf_get_extmarks(ex.preview.buf, decor_ns, 0, -1, {}) == 0,
    'file preview has no entry decorations')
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
