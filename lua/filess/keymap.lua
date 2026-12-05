local state = require('filess.state')

local M = {}

local function explorer_for(buf)
  local data = state.view(buf)
  return data and data.explorer or nil
end

local function map(buf, mode, lhs, rhs, desc)
  if lhs == nil or lhs == '' then return end
  vim.keymap.set(mode, lhs, function()
    local explorer = explorer_for(buf)
    if explorer == nil then return end
    rhs(explorer)
  end, { buffer = buf, silent = true, nowait = true, desc = desc })
end

M.setup_buffer = function(buf, explorer)
  local config = explorer.opts
  local mappings = config.mappings

  map(buf, 'n', mappings.close, function(ex)
    require('filess.explorer').close()
  end, 'filess: close')

  map(buf, 'n', mappings.go_in, function(ex)
    require('filess.explorer').go_in()
  end, 'filess: go in')

  map(buf, 'n', mappings.go_in_plus, function(ex)
    require('filess.explorer').go_in({ close_on_file = true })
  end, 'filess: go in and close')

  map(buf, 'n', mappings.go_out, function(ex)
    require('filess.explorer').go_out()
  end, 'filess: go out')

  map(buf, 'n', mappings.go_out_plus, function(ex)
    require('filess.explorer').go_out_plus()
  end, 'filess: go out and trim')

  map(buf, 'n', mappings.trim_left, function(ex)
    require('filess.explorer').trim_left(ex)
  end, 'filess: trim left')

  map(buf, 'n', mappings.trim_right, function(ex)
    require('filess.explorer').trim_right(ex)
  end, 'filess: trim right')

  map(buf, 'n', mappings.reset, function(ex)
    require('filess.explorer').reset(ex)
  end, 'filess: reset')

  map(buf, 'n', mappings.sync, function(ex)
    require('filess.sync').synchronize()
  end, 'filess: synchronize')

  map(buf, 'n', mappings.refresh, function(ex)
    require('filess.explorer').refresh()
  end, 'filess: refresh')

  map(buf, 'n', mappings.toggle_clipboard, function(ex)
    require('filess.clipboard').toggle_panel()
  end, 'filess: toggle clipboard')

  map(buf, 'n', mappings.cut, function(ex)
    require('filess.clipboard').cut()
  end, 'filess: cut')

  map(buf, 'n', mappings.copy, function(ex)
    require('filess.clipboard').copy()
  end, 'filess: copy')

  map(buf, 'n', mappings.paste, function(ex)
    require('filess.clipboard').paste()
  end, 'filess: paste')

  map(buf, 'n', mappings.clear_selection, function(ex)
    require('filess.selection').clear(ex)
  end, 'filess: clear selection')

  if config.options.mouse ~= false then
    map(buf, 'n', mappings.context_menu, function(ex)
      require('filess.mouse').context_menu()
    end, 'filess: context menu')
  end

  -- Visual line selection acts directly on the current range.
  map(buf, 'x', 'd', function(ex)
    require('filess.clipboard').cut_visual()
  end, 'filess: cut visual selection')

  map(buf, 'x', 'y', function(ex)
    require('filess.clipboard').copy_visual()
  end, 'filess: copy visual selection')
end

return M
