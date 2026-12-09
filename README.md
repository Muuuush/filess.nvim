# filess.nvim

> **Warning**
>
> This is a personal "vibe coding" project. The API is not guaranteed to be
> stable, and breaking changes may happen at any time.

A Neovim file explorer inspired by mini.files: Miller columns, editable
directory buffers, gutter icons, mouse support, an incremental cut/copy
clipboard, status and entry-info hovers, LSP diagnostic counts, Git status, and
a remembered layout. See `doc/filess.txt` for the full reference.

## Requirements

- Neovim 0.10+
- Optional: `git` for Git status, `mini.icons` or `nvim-web-devicons` for icons
- Nerd Font and `mouse=a` recommended

## Install

lazy.nvim:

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
vim.pack.add({ 'https://github.com/Muuuush/filess.nvim' })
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
:Filess [path]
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

## Mappings

| Key | Action |
| --- | --- |
| `q` | Close the explorer |
| `l` / `L` | Enter directory or open file / also close |
| `h` / `H` | Go out / go out and trim the right side |
| `<` / `>` | Trim columns |
| `<BS>` | Reset to the anchor directory |
| `=` | Synchronize pending changes |
| `R` | Refresh from disk |
| `dd` / `yy` / `p` | Cut / copy / paste entries |
| `+` / `-` / `_` | Toggle incremental mode / clear clipboard / clear pending |
| `K` | Entry info hover |
| `<C-s>` | Clipboard and pending-changes hover |
| `<Esc>` | Clear selection |

In linewise Visual mode, `d` and `y` cut/copy selected entries. Character and
block selections keep native editing, so block edits can rename several names
at once.

## Editing

Directory buffers contain only names; per-line identity lives in extmarks.

- Add `name` to create a file, `name/` to create a directory.
- Add `dir/file.txt` or `dir/nested/` for nested entries.
- Edit a name to rename; remove a line to delete.
- Copy/cut a line and paste it into another directory.
- Existing targets are never overwritten. Deletes are permanent by default;
  `permanent_delete = false` moves them to `stdpath('data')/filess/trash`.

## Clipboard and hovers

`dd` cuts an entry and hides its line, `yy` copies, and `p` pastes. Pressing `u`
restores a hidden cut line and cancels that cut; multi-line cuts are one undo
step. `<C-s>` shows the clipboard and pending changes, and `K` shows entry
info. Paths are shown relative to the Git root or working directory. The cut
and copy operations also export paths to the `+` register.

## Diagnostics and Git

Files show the most severe LSP diagnostic as an icon and count: error overrides
warning, warning overrides information, information overrides hint. Git entries
show `M`, `A`, `D`, `R`, `C`, `T`, `U`, or `?`; directories aggregate their
children, and ignored entries are dimmed. Both are refreshed on `R`, after
synchronization, on `:write`, on focus, and on `:cd`.

Disable them with `content.diagnostics = false` and `content.git = false`.
Highlight groups are listed in `doc/filess.txt`.

## Icons, mouse, session

- Icons use a clickable one-cell `statuscolumn`; set `content.icons = false` to
  disable them.
- Mouse: click selects, double click opens, parent-column click goes back,
  Ctrl/Shift click toggles/ranges, right click opens the native `PopUp` menu.
- The last layout is remembered while Neovim runs. Set
  `options.restore_session = false` to disable it.

## License

MIT. See `LICENSE` and `NOTICE` for mini.files attribution.
