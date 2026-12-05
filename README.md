# filess.nvim

A Neovim file explorer with a mini.files-style column view, buffer editing for
file operations, gutter icons, mouse support, and an incremental cut/copy
clipboard.

This is an independent plugin. It is not a fork of mini.files, but part of its
implementation was used as a reference and adapted (MIT, see `NOTICE`).

## Status

Early implementation with headless integration tests. The core navigation,
buffer-editing synchronization, icons, preview, clipboard, and mouse flows are
working.

## Requirements

- Neovim 0.10+ (uses `statuscolumn` and extmark signs)
- Neovim 0.11+ for LSP file-operation notifications
- Optional: `mini.icons` or `nvim-web-devicons` for file-type icons
- A Nerd Font is recommended
- `mouse=a` (or at least normal-mode mouse) for the mouse layer

## Install

With `lazy.nvim`:

```lua
{
  'Muuuush/filess.nvim',
  config = function()
    require('filess').setup()
  end,
}
```

With Neovim's native package manager (Neovim 0.10+):

```sh
mkdir -p "${XDG_DATA_HOME:-$HOME/.local/share}/nvim/site/pack/plugins/start"
git clone https://github.com/Muuuush/filess.nvim.git \
  "${XDG_DATA_HOME:-$HOME/.local/share}/nvim/site/pack/plugins/start/filess.nvim"
```

Then add the setup call to `init.lua`:

```lua
require('filess').setup()
```

To keep the plugin lazy-loaded, clone it under `pack/plugins/opt` instead and
load it with `:packadd filess.nvim` (or `vim.cmd.packadd('filess.nvim')`)
before calling `setup()`:

```sh
mkdir -p "${XDG_DATA_HOME:-$HOME/.local/share}/nvim/site/pack/plugins/opt"
git clone https://github.com/Muuuush/filess.nvim.git \
  "${XDG_DATA_HOME:-$HOME/.local/share}/nvim/site/pack/plugins/opt/filess.nvim"
```

On Windows, use `%LOCALAPPDATA%\nvim-data\site\pack\plugins\start` (or `opt`)
as the target directory.

## Setup

```lua
require('filess').setup({
  windows = {
    preview = true,
    width_focus = 40,
    width_nofocus = 15,
    width_preview = 25,
    width_clipboard = 30,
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
    toggle_clipboard = '+',
    clear_clipboard = '-',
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
:FilessClipboard
```

Lua API:

```lua
require('filess').open(path, opts)
require('filess').close()
require('filess').toggle()
require('filess').synchronize()
require('filess').clipboard()
require('filess').refresh()
require('filess').get_state()
```

`:FilessClipboard` (and `filess.clipboard()`) toggles the clipboard panel
manually. The panel otherwise opens and closes automatically.
Opening a file path shows its parent directory with that file selected.

## Buffer editing

Each directory is an editable `nofile` buffer containing only file names.
Per-line identity is stored in extmarks, so editing a name does not expose
implementation prefixes in the text. Replacing the whole line keeps the entry
identity (a rename); deleting the line deletes the entry.

- Create a file: add a line like `name.txt`
- Create a directory: add a line like `name/`
- Create nested entries: `dir/file.txt` or `dir/nested/`
- Rename: edit the filename
- Delete: remove the whole line
- Copy: copy a line and paste it into another directory
- Move: cut a line and paste it into another directory

Press `=` to synchronize. File-system actions are computed from the diff
between the edited buffers and the directory's last known contents.

Confirmation behavior:

- Only deletions ask for confirmation by default
- Set `confirm_delete_only = false` to ask for every synchronization
- Other actions apply immediately and show a notification summary
- Existing targets are never overwritten
- Deletions are permanent by default; set `permanent_delete = false` to move
  them into `stdpath('data')/filess/trash`

## Incremental clipboard

`dd` marks the current line as cut instead of removing it from the buffer. The
line stays visible with a cut highlight, and is tracked in the clipboard panel.
You can navigate to other directories and cut more entries; `p` pastes all
available entries into the focused directory.

The incremental part is optional:

- `+` enables or disables incremental mode. It starts disabled. When enabled,
  cut/copy operations accumulate entries across directories. When disabled,
  each cut/copy operation replaces the previous batch, so the clipboard holds
  only the latest selection.
- `-` clears every entry immediately.
- The panel opens automatically whenever the clipboard becomes non-empty,
  including after it was closed manually. It closes automatically when the last
  entry is removed or cleared.
- While the panel is open, `+` toggles the mode and `-` clears the clipboard.

Other behavior:

- Cut entries remain visible and tracked until synchronization
- Removing a pending cut clears the marker and removes any pasted target; the
  source line was already there and is not recreated
- Copy entries remain reusable until manually removed
- The clipboard is scoped to the current explorer session
- Panel paths are shown relative to the project root (the Git root, otherwise
  the current working directory); paths outside it stay absolute
- Long paths are truncated on the left with `…`, keeping the file name visible
- The panel opens in the top-right without stealing focus, sits below the
  explorer/preview windows, sizes its height to the entries, and shows file icons
- Configure its width and border with `windows.width_clipboard` and
  `windows.border` in `setup()`
- Start with incremental mode enabled by setting
  `options.incremental_clipboard = true` in `setup()`
- In the panel: `d` removes an entry, `D` clears everything with confirmation,
  `q` or `<Esc>` closes it

`=` after pasting cut entries produces moves. Cut entries that are never pasted
become deletions, matching mini.files' cut semantics. Source files stay on disk
until synchronization.

## System clipboard paths

Cut and copy write the operated entries' paths to the `+` register, one
per line. Paths inside the Git repository containing Neovim's current working
directory are relative to that repository root. If the working directory is
not in a Git repository, it is the base instead. Paths outside that base stay
absolute. This includes `dd`, `yy`, visual-mode `d`/`y`, and the right-click
Cut/Copy actions. With incremental mode enabled, the system clipboard gets the
latest operation's paths, while the filess clipboard continues accumulating
file entries. Clearing filess's clipboard does not clear the system clipboard.

Only paths that currently exist on disk are exported; new entries must be
synchronized first. Export requires a working Neovim clipboard provider.
In other buffers, paste the path text with `"+p` (or plain `p` when using
`clipboard=unnamedplus`). The system clipboard stores path text, not file
cut/copy operations.

## LSP file operations

When a client advertises file-operation support, synchronization sends
`will*` requests and `did*` notifications for creates, deletes, and renames.
Set `options.lsp_timeout` to `0` to disable both.

## Icons and status column

Icons are drawn in a one-cell gutter using extmark signs, not as buffer text.
The gutter is wrapped in a clickable `statuscolumn`:

```vim
set statuscolumn=%@v:lua.FilessGutterClick@%s
```

File-type icons come from `mini.icons`, then `nvim-web-devicons`, then a
built-in fallback. Directories use open/closed folder icons based on the current
branch. Directory previews and the clipboard panel use the same gutter icons.

## Mouse

- Single click: select/focus entry
- Double click directory: enter the next column
- Double click file: open it in the target window
- Click a parent column: go back to that column
- Ctrl+click: toggle multi-selection
- Shift+click: range selection
- Right click uses Neovim's native `PopUp` menu. In filess buffers it temporarily
  contains only filess actions, with no plugin prefix:
  - `Open`, `Cut`, `Copy`, `Paste`, `Rename`, `Delete`, `New File`, `New Folder`
  - Default Neovim entries are restored when leaving a filess buffer
  - The menu is flat because console/TUI popup menus do not support submenus
- Gutter clicks use the same actions as row clicks

Drag and drop is intentionally deferred.

## Known limitations

- Clipboard state is intentionally session-scoped; it is not persisted across
  explorer sessions or Neovim restarts.
- The system clipboard receives path text, not file cut/copy operations.
- No bookmarks, reveal-cwd, help window, or default directory explorer yet.
- Linux is the primary target. Windows/macOS path edge cases are not yet
  hardened.
- The clipboard operations are linear: if many entries share a basename,
  conflicts are reported by the sync pass and must be resolved in the buffer.

## Tests

```sh
./tests/run.sh
```

The test suite uses headless Neovim, temporary directories, mocked
`getmousepos()`, and asserts both buffer and filesystem state. It disables swap
files so loaded test buffers do not depend on the user's swap directory.

## License

MIT. See `LICENSE` and `NOTICE` for attribution to mini.files.
