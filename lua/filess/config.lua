local M = {}

M.defaults = {
  content = {
    filter = nil,
    sort = nil,
    icons = true,
  },
  windows = {
    max_number = math.huge,
    preview = true,
    width_focus = 30,
    width_nofocus = 15,
    width_preview = 25,
    width_clipboard = 50,
    border = 'rounded',
  },
  options = {
    permanent_delete = true,
    confirm_delete_only = true,
    lsp_timeout = 1000,
    mouse = true,
    incremental_clipboard = false,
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
    copy_path = 'yp',
    paste = 'p',
    toggle_clipboard = '+',
    clear_clipboard = '-',
    clear_selection = '<Esc>',
  },
}

local function merge(base, extra)
  if extra == nil then return base end
  return vim.tbl_deep_extend('force', base, extra)
end

M.normalize = function(opts)
  local config = merge(vim.deepcopy(M.defaults), opts or {})
  if type(config.windows.max_number) ~= 'number' then config.windows.max_number = math.huge end
  if config.windows.max_number < 1 then config.windows.max_number = 1 end
  config.windows.width_focus = math.max(8, config.windows.width_focus)
  config.windows.width_nofocus = math.max(6, config.windows.width_nofocus)
  config.windows.width_preview = math.max(8, config.windows.width_preview)
  if type(config.windows.width_clipboard) ~= 'number' then config.windows.width_clipboard = 50 end
  config.windows.width_clipboard = math.max(20, math.floor(config.windows.width_clipboard))
  return config
end

return M
