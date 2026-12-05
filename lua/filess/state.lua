local M = {
  config = nil,
  explorers = {},
  views = {},
}

M.get_explorer = function(tabpage)
  tabpage = tabpage or vim.api.nvim_get_current_tabpage()
  return M.explorers[tabpage]
end

M.set_explorer = function(explorer)
  M.explorers[explorer.tabpage] = explorer
end

M.remove_explorer = function(tabpage)
  M.explorers[tabpage] = nil
end

M.register_view = function(buf, explorer, view)
  M.views[buf] = { explorer = explorer, view = view }
end

M.unregister_view = function(buf)
  M.views[buf] = nil
end

M.view = function(buf)
  return M.views[buf]
end

M.explorer_by_win = function(win)
  win = win or vim.api.nvim_get_current_win()
  for _, explorer in pairs(M.explorers) do
    for depth, candidate in pairs(explorer.win_by_depth or {}) do
      if candidate == win then return explorer, depth end
    end
  end
  return nil, nil
end

M.explorer_by_buf = function(buf)
  local data = M.views[buf]
  return data and data.explorer or nil
end

M.active = function()
  return M.get_explorer(vim.api.nvim_get_current_tabpage())
end

return M
