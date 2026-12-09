# filess.nvim

A Neovim file explorer with mini.files-style columns, editable directory
buffers, gutter icons, mouse support, an incremental cut/copy clipboard, a
`<C-s>` status hover for clipboard and pending changes, a `K` entry info hover,
LSP diagnostic counts, Git status decorations, and a remembered last layout.

This is an independent plugin inspired by mini.files (MIT; see `NOTICE`).

## Requirements

- Neovim 0.10+
- Neovim 0.11+ for LSP file-operation notifications
- Neovim 0.12+ for `vim.pack`
- Optional `git` executable for Git status decorations
- Optional `mini.icons` or `nvim-web-devicons`
- Nerd Font and `mouse=a` recommended

## Install

`lazy.nvim`:

```lua
{
  'Muuuush/filess.nvim',
  config = function()
    require('filess').setup()
  end,
}
```

`vim.pack` (Neovim 0.12+):

```lua
vim.pack.add({
  'https://github.com/Muuuush/filess.nvim',
})
require('filess').setup()
```

## Setup

```lua
require('filess').setup({
  windows = {
    preview = true,
    width_focus = 40,
    width_nofocus = 15,
    width_preview = 25,
    width_status = 40,
    max_number = math.huge,
    border = 'rounded',
  },
  options = {
    permanent_delete = true,
    confirm_delete_only = true,
    lsp_timeout = 1000,
    mouse = true,
    incremental_clipboard = false,
    restore_session = true,
  },
  content = {
    filter = nil,
    sort = nil,
    icons = true,
    diagnostics = true,
    git = true,
  },
  mappings = {
    close = 'q',
    go_in = 'l',
    go_in_plus = 'L',
    go_out = 'h',
    go_out_plus = 'H',
    trim_left = '<',
    trim_right = '>',
    reset = '<BS>',
    sync = '=',
    refresh = 'R',
    cut = 'dd',
    copy = 'yy',
    paste = 'p',
    toggle_incremental = '+',
    clear_clipboard = '-',
    clear_pending = '_',
    status = '<C-s>',
    info = 'K',
    clear_selection = '<Esc>',
  },
})
```

## Usage

```vim
:Filess
:Filess /path/to/directory
:Filess /path/to/file
:FilessClose
:FilessToggle
:FilessSync
:FilessStatus
```

```lua
require('filess').open(path, opts)
require('filess').close()
require('filess').toggle()
require('filess').synchronize()
require('filess').status()
require('filess').refresh()
require('filess').get_state()
```

`:FilessStatus` and `filess.status()` show the status hover. Opening a file
path selects that file in its parent directory.

## Navigation

`l` enters the directory under the cursor or opens a file, and `h` goes to the
parent directory. When the focused column is already the leftmost one, `h` opens
the parent of the anchor directory, so navigation can continue above the
directory used to open the explorer. `H` does the same and trims the columns to
the right. `<BS>` resets back to the anchor.

## Session restore

By default filess remembers the last explorer layout while Neovim is running:
open columns, the focused column, and per-column cursor and scroll positions.
Closing the explorer keeps it in memory; quitting Neovim discards it, so a
restart starts fresh.

Opening with no path (`:Filess`, `require('filess').open()`, or toggle) restores
that layout when the working directory is unchanged and the saved directories
still exist; otherwise it falls back to the current directory. Explicit paths
(`:Filess /path`) always open the requested path instead of the saved layout.
To disable remembering, set `options.restore_session = false`.

## Buffer editing

Directory buffers contain only file names; per-line identity is stored in
extmarks. Editing a line renames, deleting it deletes, and adding lines creates
files or directories.

- Create a file: add `name.txt`
- Create a directory: add `name/`
- Create nested entries: `dir/file.txt` or `dir/nested/`
- Rename: edit the filename
- Delete: remove the line
- Copy/move: copy or cut a line and paste it into another directory

Visual line mode (`V`) `d`/`y` cuts/copies files. Character and block
selections (`v`, `<C-v>`) keep native `d`/`y`, so block edits can rename
several names at once.

Press `=` to synchronize. Only deletions ask for confirmation by default
(`confirm_delete_only = false` confirms every sync). Existing targets are never
overwritten. Deletions are permanent unless `permanent_delete = false`, which
moves entries to `stdpath('data')/filess/trash`.

## Clipboard and status hover

`dd` cuts the current entry and removes it from the explorer immediately, so
the visible directory matches the post-sync state. `yy` copies it without
removing the source. Pressing `u` restores the hidden source line and cancels
that cut; for multi-line cuts one undo restores every hidden line. `p` pastes
available entries into the focused directory.

`<C-s>` opens a read-only, focusable status hover listing the clipboard and pendingchanges. It is drawn in front of the explorer columns and is sized from the
editor rather than the source window, so a short explorer window does not limit
it. Press `<C-s>` again to focus it; `q`/`<Esc>` closes it. While unfocused, moving
the cursor in the explorer closes it. It does not auto-open.

In the focused hover, `d` removes the clipboard entry under the cursor or
reverts the pending change under the cursor. Clearing clipboard or pending
entries does not close the hover; an empty status can still be opened. `:FilessStatus`/`filess.status()` show the same hover.

Pending changes use the short prefixes `N` (new), `R` (rename), `C` (copy),
`M` (move), and `D` (delete). Two-path actions use a second line. Both section
titles use `FilessStatusHeader`, linked to `Title`.

- Clipboard entries are shown without `cut`/`copy` text prefixes. Their
  highlight identifies them; pending actions have no status highlight.
- Pending actions and clipboard entries show file icons.
- `+` toggles incremental mode (default off). On: entries accumulate across
  directories. Off: each cut/copy replaces the previous batch.
- `-` clears the clipboard entries. Pending file changes stay until they are
  cleared or synchronized.
- `_` clears all pending changes: buffer edits are discarded, cut sources are
  restored, and pasted copy/move targets are removed. Copy-only clipboard
  entries remain reusable.
- Removing a cut from the clipboard only forgets the clipboard item; its pending
  move or delete remains. Use `_` to clear all pending changes.
- Paths are relative to the project root (Git root, otherwise the working
  directory); paths outside stay absolute. Long paths wrap in the hover.
- The hover uses `windows.width_status` and `windows.border`.

`=` after pasting cut entries performs moves; unpasted cuts become deletions.
Source files stay on disk until synchronization. The clipboard is session-scoped.

## Entry info

`K` opens a small floating window with the basic information of the entry under
the cursor: path, type, size, creation time, modification time, and filetype.
Directory sizes are scanned incrementally in the background, so the number grows
about every 0.5 seconds while the editor stays responsive. Only one scan runs at
a time; closing the hover stops it. The hover is read-only and focusable; `q`/`<Esc>` closes it, and
moving the cursor in the explorer closes it. Creation time depends on filesystem
support; when it is unavailable the field shows `-`.

## System clipboard paths

Cut and copy also export existing paths to the `+` register, one per line,
relative to the project root when possible. In incremental mode the register
holds the latest operation's paths while the filess clipboard keeps
accumulating. New entries must be synchronized before they can be exported.

## LSP file operations

When a client supports file operations, synchronization sends `will*` requests
and `did*` notifications for creates, deletes, and renames. Set
`options.lsp_timeout = 0` to disable this.

## Diagnostics and Git status

Entries show extra information after their names, both in explorer columns and
in the directory preview. Both features are on by default; disable them with
`content.diagnostics = false` and `content.git = false`.

Diagnostics: the most severe level with diagnostics is shown as an icon and a
count. Errors override warnings, warnings override information, and information
overrides hints. Diagnostics come from Neovim's diagnostic cache, so only files
known to Neovim are considered.

Git: entries show a single status letter (`M` modified, `A` added, `D` deleted,
`R` renamed, `C` copied, `T` type changed, `U` conflict, `?` untracked).
Directories aggregate the status of their changed children. Ignored files and
directories are dimmed. Status refreshes on `R`, after synchronization, on
`:write`, when the editor regains focus, and on `:cd`. Reading is asynchronous,
so large repositories do not block the UI.

Highlight groups: `FilessDiagnosticError`, `FilessDiagnosticWarn`,
`FilessDiagnosticInfo`, `FilessDiagnosticHint`, `FilessGitAdded`,
`FilessGitModified`, `FilessGitDeleted`, `FilessGitRenamed`,
`FilessGitCopied`, `FilessGitUntracked`, `FilessGitConflict`, and
`FilessGitIgnored`.

## Icons and status column

Icons are extmark signs in a one-cell gutter wrapped by a clickable
`statuscolumn`:

```vim
set statuscolumn=%@v:lua.FilessGutterClick@%s
```

Providers: `mini.icons`, then `nvim-web-devicons`, then built-in fallbacks.
Set `content.icons = false` to disable icons.

## Mouse

- Single click: select/focus
- Double click directory: enter
- Double click file: open
- Click parent column: go back
- Ctrl+click: toggle selection
- Shift+click: range selection
- Right click: native `PopUp` menu with Open/Cut/Copy/Paste/Rename/Delete/
  New File/New Folder; default menu entries return when leaving the buffer
- Gutter click: same as row click

## License

MIT. See `LICENSE` and `NOTICE` for mini.files attribution.
