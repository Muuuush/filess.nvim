local M = {}

local mini_ok, MiniIcons = pcall(require, 'mini.icons')
local devicons_ok, Devicons = pcall(require, 'nvim-web-devicons')

local fallback = {
  file = '',
  directory = '',
  directory_open = '',
  link = '',
  new = '',
}

local fallback_hl = {
  file = 'FilessFileIcon',
  directory = 'FilessDirIcon',
  directory_open = 'FilessDirOpenIcon',
  link = 'FilessLinkIcon',
  new = 'FilessNewIcon',
}

local cache = {}

local function width_ok(icon)
  if icon == nil or icon == '' then return false end
  local ok, width = pcall(vim.fn.strdisplaywidth, icon)
  return ok and width <= 1
end

local function first_ok(icon, hl, fallback_icon, fallback_group)
  if width_ok(icon) then return icon, hl end
  return fallback_icon, fallback_group
end

local function from_mini(name, is_dir)
  if not mini_ok then return nil, nil end
  local ok, icon, hl = pcall(MiniIcons.get, is_dir and 'directory' or 'file', name)
  if ok then return icon, hl end
  return nil, nil
end

local function from_devicons(name)
  if not devicons_ok then return nil, nil end
  local ext = name:match('%.([^.]+)$')
  local ok, icon, hl = pcall(Devicons.get_icon, name, ext, { default = false })
  if ok then return icon, hl end
  return nil, nil
end

M.get = function(name, is_dir, is_open, is_link)
  local key = table.concat({ name or '', is_dir and 'd' or 'f', is_open and 'o' or 'c', is_link and 'l' or 'n' }, '\0')
  if cache[key] ~= nil then return cache[key][1], cache[key][2] end

  local icon, hl
  if is_link then
    icon, hl = fallback.link, fallback_hl.link
  elseif is_dir then
    icon, hl = from_mini(name, true)
    if icon == nil then icon, hl = fallback.directory, fallback_hl.directory end
    if is_open then
      if width_ok(icon) then
        -- Keep provider colors but use a more explicit open-folder glyph.
        icon = fallback.directory_open
      else
        icon, hl = fallback.directory_open, fallback_hl.directory_open
      end
      if icon == fallback.directory_open and hl == nil then hl = fallback_hl.directory_open end
    end
  else
    icon, hl = from_mini(name, false)
    if icon == nil then icon, hl = from_devicons(name) end
    if icon == nil then icon, hl = fallback.file, fallback_hl.file end
  end

  icon, hl = first_ok(icon, hl, is_dir and (is_open and fallback.directory_open or fallback.directory) or fallback.file,
    is_link and fallback_hl.link or (is_dir and (is_open and fallback_hl.directory_open or fallback_hl.directory) or fallback_hl.file))
  cache[key] = { icon, hl }
  return icon, hl
end

M.new = function()
  return fallback.new, fallback_hl.new
end

M.fallback = fallback

return M
