local config = require('filess.config')
local state = require('filess.state')

local M = {}

local highlights = {
  FilessNormal = { link = 'NormalFloat' },
  FilessBorder = { link = 'FloatBorder' },
  FilessBorderFocused = { link = 'FloatBorder' },
  FilessTitle = { link = 'FloatTitle' },
  FilessTitleFocused = { link = 'Title' },
  FilessCursorLine = { link = 'CursorLine' },
  FilessSignColumn = { link = 'SignColumn' },
  FilessCursorLineSign = { link = 'CursorLineSign' },
  FilessSelected = { link = 'Visual' },
  FilessCut = { link = 'DiffDelete' },
  FilessCopied = { link = 'DiffAdd' },
  FilessFileIcon = { link = 'Normal' },
  FilessDirIcon = { link = 'Directory' },
  FilessDirOpenIcon = { link = 'Directory' },
  FilessLinkIcon = { link = 'Special' },
  FilessNewIcon = { link = 'Comment' },
  FilessClipboardCut = { link = 'DiffDelete' },
  FilessClipboardCopy = { link = 'DiffAdd' },
  FilessStatusHeader = { link = 'Title' },
  FilessStatusCreate = { link = 'DiffAdd' },
  FilessStatusDelete = { link = 'DiffDelete' },
  FilessStatusChange = { link = 'DiffChange' },
  FilessStatusCopy = { link = 'MoreMsg' },
  FilessStatusMove = { link = 'Special' },
  FilessPendingCopySource = { link = 'MoreMsg' },
  FilessPendingMoveSource = { link = 'Comment' },
  FilessPendingTarget = { link = 'Added' },
  FilessPendingSource = { link = 'Comment' },
}

local function define_highlights()
  for name, value in pairs(highlights) do vim.api.nvim_set_hl(0, name, vim.tbl_extend('force', { default = true }, value)) end
end

local function set_command(name, command, description)
  pcall(vim.api.nvim_del_user_command, name)
  vim.api.nvim_create_user_command(name, command, { desc = description, nargs = '*', complete = 'dir' })
end

M.setup = function(opts)
  state.config = config.normalize(opts)
  define_highlights()

  _G.FilessGutterClick = function(minwid, clicks, button, mods)
    local ok, statuscolumn = pcall(require, 'filess.statuscolumn')
    if ok then statuscolumn.click(minwid, clicks, button, mods) end
  end

  local ok_mouse, mouse = pcall(require, 'filess.mouse')
  if ok_mouse then mouse.setup_menu() end

  local filess_group = vim.api.nvim_create_augroup('FilessGlobal', { clear = true })
  vim.api.nvim_create_autocmd({ 'BufEnter', 'MenuPopup' }, {
    group = filess_group,
    callback = function()
      local ok, mouse = pcall(require, 'filess.mouse')
      if ok then mouse.update_popup_menu() end
    end,
  })
  vim.api.nvim_create_autocmd('TabClosed', {
    group = filess_group,
    callback = function()
      for tabpage, explorer in pairs(state.explorers) do
        if not vim.api.nvim_tabpage_is_valid(tabpage) then
          state.remove_explorer(tabpage)
          if explorer.augroup ~= nil then pcall(vim.api.nvim_del_augroup_by_id, explorer.augroup) end
          require('filess.view').cleanup(explorer)
        end
      end
      local ok, mouse = pcall(require, 'filess.mouse')
      if ok then mouse.update_popup_menu() end
    end,
  })

  set_command('Filess', function(args)
    local path = args.args ~= '' and args.args or nil
    M.open(path)
  end, 'Open filess file explorer')

  set_command('FilessClose', function() M.close() end, 'Close filess file explorer')
  set_command('FilessToggle', function() M.toggle() end, 'Toggle filess file explorer')
  set_command('FilessSync', function() M.synchronize() end, 'Synchronize filess file explorer')
  set_command('FilessStatus', function() M.status() end, 'Toggle filess status window')

  return M
end

local function config_or_default()
  if state.config == nil then M.setup() end
  return state.config
end

M.open = function(path, opts)
  config_or_default()
  return require('filess.explorer').open(path, opts)
end

M.close = function()
  return require('filess.explorer').close()
end

M.toggle = function(path, opts)
  config_or_default()
  return require('filess.explorer').toggle(path, opts)
end

M.synchronize = function()
  return require('filess.sync').synchronize()
end

M.status = function()
  local explorer = state.active()
  if explorer == nil then
    vim.notify('filess: no active explorer', vim.log.levels.WARN, { title = 'filess' })
    return
  end
  return require('filess.status').toggle(explorer)
end

M.refresh = function()
  local explorer = state.active()
  if explorer == nil then return end
  return require('filess.explorer').refresh(explorer)
end

M.get_state = function()
  return require('filess.explorer').get_state()
end

return M
