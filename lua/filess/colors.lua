-- Adaptive pending-state colors.
--
-- The explorer uses semantic colors from the active color scheme instead of
-- hard-coded hex values:
--   * blue is synthesized from DiffDelete + DiffAdd (with a Directory
--     fallback),
--   * green comes from DiffAdd,
--   * yellow comes from DiagnosticWarn / DiffChange.
-- Backgrounds are a light tint of the accent over Normal, and foregrounds are
-- nudged only as much as needed for readable contrast.
local M = {}

local function clamp(value, min, max)
  return math.max(min, math.min(max, value))
end

local function split(rgb)
  return math.floor(rgb / 65536) % 256, math.floor(rgb / 256) % 256, rgb % 256
end

local function join(r, g, b)
  return math.floor(r) * 65536 + math.floor(g) * 256 + math.floor(b)
end

local function to_rgb(value)
  if type(value) == 'number' and value >= 0 then return value end
  if type(value) == 'string' then
    local hex = value:match('^#(%x%x%x%x%x%x)$')
    if hex ~= nil then return tonumber(hex, 16) end
  end
  return nil
end

local function get_color(name, attr)
  local ok, hl = pcall(vim.api.nvim_get_hl, 0, { name = name, link = false })
  if not ok or type(hl) ~= 'table' then return nil end
  local value = hl[attr]
  if (value == 'fg' or value == 'bg') and name ~= 'Normal' then
    return get_color('Normal', value)
  end
  return to_rgb(value)
end

local function blend(fg, bg, weight)
  local fr, fg_g, fb = split(fg)
  local br, bg_g, bb = split(bg)
  return join(
    fr * weight + br * (1 - weight),
    fg_g * weight + bg_g * (1 - weight),
    fb * weight + bb * (1 - weight)
  )
end

local function rgb_to_hsl(rgb)
  local r, g, b = split(rgb)
  r, g, b = r / 255, g / 255, b / 255
  local max_value = math.max(r, g, b)
  local min_value = math.min(r, g, b)
  local h, s, l = 0, 0, (max_value + min_value) / 2

  if max_value ~= min_value then
    local delta = max_value - min_value
    s = l > 0.5 and delta / (2 - max_value - min_value) or delta / (max_value + min_value)
    if max_value == r then
      h = (g - b) / delta + (g < b and 6 or 0)
    elseif max_value == g then
      h = (b - r) / delta + 2
    else
      h = (r - g) / delta + 4
    end
    h = h / 6
  end

  return h * 360, s, l
end

local function hsl_to_rgb(h, s, l)
  h = (h % 360) / 360

  local function hue(p, q, t)
    if t < 0 then t = t + 1 end
    if t > 1 then t = t - 1 end
    if t < 1 / 6 then return p + (q - p) * 6 * t end
    if t < 1 / 2 then return q end
    if t < 2 / 3 then return p + (q - p) * (2 / 3 - t) * 6 end
    return p
  end

  local r, g, b
  if s == 0 then
    r, g, b = l, l, l
  else
    local q = l < 0.5 and l * (1 + s) or l + s - l * s
    local p = 2 * l - q
    r = hue(p, q, h + 1 / 3)
    g = hue(p, q, h)
    b = hue(p, q, h - 1 / 3)
  end
  return join(math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5))
end

local function luminance(rgb)
  local function channel(value)
    value = value / 255
    return value <= 0.03928 and value / 12.92 or ((value + 0.055) / 1.055) ^ 2.4
  end
  local r, g, b = split(rgb)
  return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b)
end

local function contrast(a, b)
  local first, second = luminance(a), luminance(b)
  if first < second then first, second = second, first end
  return (first + 0.05) / (second + 0.05)
end

local function readable(color, background, target)
  if contrast(color, background) >= target then return color end
  local h, s, l = rgb_to_hsl(color)
  local step = luminance(background) > 0.5 and -0.05 or 0.05
  for _ = 1, 20 do
    l = clamp(l + step, 0, 1)
    local candidate = hsl_to_rgb(h, s, l)
    if contrast(candidate, background) >= target then return candidate end
  end
  return luminance(background) > 0.5 and 0x000000 or 0xFFFFFF
end

-- A blue accent derived from the theme's deletion and insertion colors. The
-- hue is the complement of their average hue (red + green -> yellow -> blue),
-- which keeps the color tied to the color scheme instead of a fixed hex.
local function synthesize_blue(del, new)
  if del == nil or new == nil then return nil end
  local del_h, del_s, del_l = rgb_to_hsl(del)
  local new_h, new_s, new_l = rgb_to_hsl(new)
  local distance = math.abs(del_h - new_h)
  if distance > 180 then distance = 360 - distance end

  local hue = 220
  if distance >= 30 then
    local candidate = ((del_h + new_h) / 2 + 180) % 360
    if candidate >= 190 and candidate <= 290 then hue = candidate end
  end

  local saturation = clamp((del_s + new_s) / 2, 0.45, 0.9)
  local lightness = clamp((del_l + new_l) / 2, 0.35, 0.65)
  return hsl_to_rgb(hue, saturation, lightness)
end

local function palette()
  local background = vim.o.background == 'dark' and 0x000000 or 0xFFFFFF
  local normal_bg = get_color('Normal', 'bg') or get_color('NormalFloat', 'bg') or background
  local status_bg = get_color('NormalFloat', 'bg') or normal_bg
  local normal_fg = get_color('Normal', 'fg')
    or (luminance(normal_bg) > 0.5 and 0x000000 or 0xFFFFFF)

  local delete = get_color('DiffDelete', 'bg') or get_color('DiffDelete', 'fg')
    or get_color('ErrorMsg', 'fg') or 0xFF5555
  local insert = get_color('DiffAdd', 'bg') or get_color('DiffAdd', 'fg')
    or get_color('String', 'fg') or 0x55AA55
  local green = get_color('DiffAdd', 'bg') or get_color('DiffAdd', 'fg') or 0x2E8B57
  local yellow = get_color('DiagnosticWarn', 'fg') or get_color('DiffChange', 'fg')
    or get_color('WarningMsg', 'fg') or 0xD7AF00

  local synthesized_blue = synthesize_blue(delete, insert)
  local directory_blue = get_color('Directory', 'fg')
  local blue
  if synthesized_blue ~= nil and directory_blue ~= nil then
    -- Keep the third-primary hue from DEL/NEW but pull it toward the
    -- colorscheme's own blue so it does not drift into violet.
    blue = blend(synthesized_blue, directory_blue, 0.5)
  else
    blue = synthesized_blue or directory_blue or get_color('DiffChange', 'bg') or 0x5A8DEE
  end

  local blue_bg = blend(blue, normal_bg, 0.22)
  local green_bg = blend(green, normal_bg, 0.22)

  return {
    copy_source_fg = readable(normal_fg, blue_bg, 4.5),
    move_source_fg = readable(yellow, blue_bg, 4.5),
    target_fg = readable(blue, green_bg, 4.5),
    status_copy_fg = readable(blue, status_bg, 4.5),
    status_move_fg = readable(yellow, status_bg, 4.5),
    blue_bg = blue_bg,
    green_bg = green_bg,
  }
end

M.apply = function()
  local colors = palette()
  local groups = {
    FilessStatusCopy = { fg = colors.status_copy_fg },
    FilessStatusMove = { fg = colors.status_move_fg },
    FilessPendingCopySource = { fg = colors.copy_source_fg, bg = colors.blue_bg },
    FilessPendingMoveSource = { fg = colors.move_source_fg, bg = colors.blue_bg },
    FilessPendingTarget = { fg = colors.target_fg, bg = colors.green_bg },
    -- Backwards-compatible alias for the previous single source group.
    FilessPendingSource = { fg = colors.copy_source_fg, bg = colors.blue_bg },
  }
  for name, value in pairs(groups) do
    vim.api.nvim_set_hl(0, name, value)
  end
end

return M
