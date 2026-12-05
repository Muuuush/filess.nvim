# filess.nvim

A Neovim file explorer with mini.files-style columns, editable directory
buffers, gutter icons, mouse support, an incremental cut/copy clipboard, and a
status window for clipboard and pending changes.

This is an independent plugin inspired by mini.files (MIT; see `NOTICE`).

## Requirements

- Neovim 0.10+
- Neovim 0.11+ for LSP file-operation notifications
- Neovim 0.12+ for `vim.pack`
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
  },
  content = {
    filter = nil,
    sort = nil,
    icons = true,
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
    undo_pending = '_',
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

`:FilessStatus` and `filess.status()` toggle the status window. Opening a file
path selects that file in its parent directory.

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

## Clipboard and status window

`dd` marks the current line as cut without removing it; `yy` copies it. Both
stay visible with a highlight and are tracked in the status window. `p` pastes
all available entries into the focused directory.

The status window also lists pending file changes: creates, renames, moves,
copies, and deletes that will run on `=`. Pending changes use the aligned
prefixes `NEW`, `RE`, `CP`, `MV`, and `DEL`.

- `+` toggles incremental mode (default off). On: entries accumulate across
  directories. Off: each cut/copy replaces the previous batch.
- `-` clears the clipboard entries. Pending file changes stay until they are
  reverted or synchronized.
- `_` reverts the pending change under the cursor, in the explorer or the
  status window.
- The window opens automatically for clipboard entries and pending edits.
  Closing it with `q`/`<Esc>` keeps it hidden until the next clipboard change
  or `:FilessStatus`.
- Clicking a clipboard entry removes it; clicking a pending change reverts it.
  Removing a cut from the clipboard only forgets the clipboard item; its
  pending move or delete remains.
- In the window: `d` removes the clipboard entry or reverts the pending change
  under the cursor, `D` clears with confirmation, `q` or `<Esc>` closes it.
- Pending changes with two paths use two lines.
- In the explorer, copy/move targets use a pale green background with blue
  text. Copy sources use a pale blue background with normal text; move sources
  use the same background with yellow text. A cut which will be deleted uses
  the delete highlight.
- These colors are derived from the active color scheme (`Del`/`New` colors,
  `Directory`, `DiagnosticWarn`, and `Normal`) and are rebuilt after
  `ColorScheme`.
- Paths are relative to the project root (Git root, otherwise the working
  directory); paths outside stay absolute. Long paths are left-truncated with
  `…`, unless `wrap` is enabled in the status window.
- The window uses `windows.width_status` and `windows.border`.

`=` after pasting cut entries performs moves; unpasted cuts become deletions.
Source files stay on disk until synchronization. The clipboard is session-scoped.

## System clipboard paths

Cut and copy also export existing paths to the `+` register, one per line,
relative to the project root when possible. In incremental mode the register
holds the latest operation's paths while the filess clipboard keeps
accumulating. New entries must be synchronized before they can be exported.

## LSP file operations

When a client supports file operations, synchronization sends `will*` requests
and `did*` notifications for creates, deletes, and renames. Set
`options.lsp_timeout = 0` to disable this.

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
