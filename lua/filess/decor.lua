-- Inline decorations after entry names: Git status and LSP diagnostic counts.
-- Ignored Git entries get a dimmed name.
local state = require('filess.state')
local git = require('filess.git')
local diagnostics = require('filess.diagnostics')

local M = {}

local ns = vim.api.nvim_create_namespace('filess_decor')

M.clear = function(buf)
  if buf ~= nil and vim.api.nvim_buf_is_valid(buf) then
    pcall(vim.api.nvim_buf_clear_namespace, buf, ns, 0, -1)
  end
end

-- Decorate a listing that is not backed by an explorer view, such as the
-- directory preview buffer. `paths[lnum]` is the absolute entry path.
M.refresh_list = function(explorer, buf, dir_path, paths)
  if buf == nil or not vim.api.nvim_buf_is_valid(buf) then return end
  local view = { buf = buf, path = dir_path, meta = {} }
  for lnum = 1, #(paths or {}) do
    -- False/nil marks entries without a path (pending creation); keep the
    -- line slot so later paths stay aligned with their lines.
    local path = paths[lnum]
    if path ~= nil and path ~= false then
      view.meta[lnum] = { path = path, is_blank = false }
    end
  end
  M.refresh(explorer, view)
end

M.refresh = function(explorer, view)
  if view == nil or view.buf == nil or not vim.api.nvim_buf_is_valid(view.buf) then return end
  pcall(vim.api.nvim_buf_clear_namespace, view.buf, ns, 0, -1)
  if view.meta == nil or next(view.meta) == nil then return end

  local content = (explorer ~= nil and explorer.opts ~= nil and explorer.opts.content)
    or (state.config ~= nil and state.config.content)
    or {}
  local show_git = content.git ~= false
  local show_diagnostics = content.diagnostics ~= false
  if not show_git and not show_diagnostics then return end

  local lines = vim.api.nvim_buf_get_lines(view.buf, 0, -1, false)
  local root = show_git and git.root(view.path) or nil
  local buffers = show_diagnostics and diagnostics.buffers() or nil

  for lnum = 1, #lines do
    local line = lines[lnum]
    local meta = view.meta[lnum]
    if line ~= nil and meta ~= nil and meta.path ~= nil and not meta.is_blank then
      local chunks = {}
      local ignored = false
      if root ~= nil then
        local status = git.status(root, meta.path)
        if status ~= nil then
          chunks[#chunks + 1] = { ' ' .. status.code, status.hl }
        end
        ignored = git.ignored(root, meta.path)
      end
      if show_diagnostics then
        local diagnostic = diagnostics.get(meta.path, buffers)
        if diagnostic ~= nil then
          chunks[#chunks + 1] = {
            string.format(' %s %d', diagnostic.icon, diagnostic.count),
            diagnostic.hl,
          }
        end
      end
      if #chunks > 0 then
        pcall(vim.api.nvim_buf_set_extmark, view.buf, ns, lnum - 1, #line, {
          virt_text = chunks,
          virt_text_pos = 'inline',
          priority = 20,
          undo_restore = true,
        })
      end
      if ignored then
        pcall(vim.api.nvim_buf_set_extmark, view.buf, ns, lnum - 1, 0, {
          end_col = #line,
          hl_group = 'FilessGitIgnored',
          priority = 25,
          undo_restore = true,
        })
      end
    end
  end
end

return M
