-- Git status decorations. Status is read asynchronously with a single
-- `git status` per repository and cached until the next refresh.
local util = require('filess.util')

local M = {}

local status_hl = {
  A = 'FilessGitAdded',
  M = 'FilessGitModified',
  D = 'FilessGitDeleted',
  R = 'FilessGitRenamed',
  C = 'FilessGitCopied',
  T = 'FilessGitModified',
  U = 'FilessGitConflict',
  ['?'] = 'FilessGitUntracked',
}

-- Higher value wins when a status bubbles up to a parent directory.
local status_priority = { U = 8, R = 7, C = 6, A = 5, D = 4, M = 3, T = 2, ['?'] = 1 }

local cache = {}
local disabled = false
local refresh_pending = false

M.root = function(path)
  if path == nil or path == '' then return nil end
  local dir = util.is_dir(path) and path or util.parent(path)
  if dir == nil then return nil end
  local root = vim.fs.root(dir, '.git')
  if root == nil then return nil end
  return util.norm(root)
end

local function code_for(xy)
  local x, y = xy:sub(1, 1), xy:sub(2, 2)
  if x == '!' then return nil end
  if x == '?' then return '?' end
  if x == 'U' or y == 'U' or (x == 'A' and y == 'A') or (x == 'D' and y == 'D') then return 'U' end
  local px, py = status_priority[x] or 0, status_priority[y] or 0
  if px == 0 and py == 0 then return nil end
  return px >= py and x or y
end

local function add_dir(data, root, abs_path, code)
  local dir = util.parent(abs_path)
  while dir ~= nil and dir ~= root and util.is_under(root, dir) do
    local old = data.dirs[dir]
    if old == nil or (status_priority[code] or 0) > (status_priority[old] or 0) then
      data.dirs[dir] = code
    end
    dir = util.parent(dir)
  end
end

local function parse(root, stdout)
  local data = { files = {}, dirs = {}, ignored_files = {}, ignored_dirs = {} }
  local tokens = vim.split(stdout or '', '\0', { plain = true })
  local index = 1
  while index <= #tokens do
    local entry = tokens[index]
    index = index + 1
    if #entry >= 4 then
      local x, y = entry:sub(1, 1), entry:sub(2, 2)
      local path = entry:sub(4)
      local old_path
      if x == 'R' or y == 'R' or x == 'C' or y == 'C' then
        -- With `-z` a rename/copy has its original path in the next token.
        old_path = tokens[index]
        index = index + 1
      end

      if x == '!' then
        local clean = util.strip_trailing_slash(path)
        local abs = util.join(root, clean)
        if util.ends_with_slash(path) then
          data.ignored_dirs[abs] = true
        else
          data.ignored_files[abs] = true
        end
      elseif path ~= nil and path ~= '' then
        local code = code_for(x .. y)
        if code ~= nil then
          local abs = util.join(root, path)
          data.files[abs] = code
          add_dir(data, root, abs, code)
        end
      end

      if old_path ~= nil and old_path ~= '' then
        -- The old directory of a rename/copy still changed.
        add_dir(data, root, util.join(root, old_path), 'D')
      end
    end
  end
  return data
end

local function refresh_decorations()
  if refresh_pending then return end
  refresh_pending = true
  vim.schedule(function()
    refresh_pending = false
    local ok, explorer_mod = pcall(require, 'filess.explorer')
    if not ok then return end
    local state = require('filess.state')
    for _, explorer in pairs(state.explorers) do
      if not explorer.closing then explorer_mod.refresh_decorations(explorer) end
    end
  end)
end

local update

local function finish(root, out)
  vim.schedule(function()
    local root_cache = cache[root] or {}
    root_cache.loading = false
    root_cache.updated = vim.uv.now()
    if out ~= nil and out.code == 0 then
      local data = parse(root, out.stdout)
      root_cache.files = data.files
      root_cache.dirs = data.dirs
      root_cache.ignored_files = data.ignored_files
      root_cache.ignored_dirs = data.ignored_dirs
    end
    cache[root] = root_cache
    if root_cache.rerun then
      root_cache.rerun = false
      update(root)
    else
      refresh_decorations()
    end
  end)
end

update = function(root)
  if disabled then return end
  local root_cache = cache[root]
  if root_cache == nil then
    root_cache = {}
    cache[root] = root_cache
  end
  if root_cache.loading then
    root_cache.rerun = true
    return
  end
  root_cache.loading = true
  local ok = pcall(vim.system, {
    'git',
    '--no-optional-locks',
    'status',
    '--porcelain=v1',
    '-z',
    '--ignored=matching',
    '--untracked-files=all',
  }, { text = true, cwd = root }, function(out) finish(root, out) end)
  if not ok then
    -- No usable git executable; do not retry for every view.
    disabled = true
    root_cache.loading = false
  end
end

local function content_for(explorer)
  if explorer ~= nil and explorer.opts ~= nil and explorer.opts.content ~= nil then
    return explorer.opts.content
  end
  local ok, state = pcall(require, 'filess.state')
  if ok and state.config ~= nil and state.config.content ~= nil then return state.config.content end
  return {}
end

M.ensure = function(explorer, path)
  if disabled or content_for(explorer).git == false then return end
  local root = M.root(path)
  if root == nil then return end
  local root_cache = cache[root]
  local now = vim.uv.now()
  if root_cache ~= nil
    and (root_cache.loading or (root_cache.updated ~= nil and now - root_cache.updated < 1500))
  then
    return
  end
  update(root)
end

M.refresh = function(explorer, force)
  if disabled or content_for(explorer).git == false then return end
  local roots = {}
  for path in pairs(explorer ~= nil and explorer.views or {}) do
    local root = M.root(path)
    if root ~= nil then roots[root] = true end
  end
  local now = vim.uv.now()
  for root in pairs(roots) do
    local root_cache = cache[root]
    if force then
      if root_cache ~= nil and root_cache.loading then
        root_cache.rerun = true
      else
        update(root)
      end
    elseif root_cache == nil
      or (not root_cache.loading and (root_cache.updated == nil or now - root_cache.updated > 1500))
    then
      update(root)
    end
  end
end

M.refresh_all = function(force)
  local state = require('filess.state')
  for _, explorer in pairs(state.explorers) do
    if not explorer.closing then M.refresh(explorer, force) end
  end
end

M.status = function(root, path)
  if root == nil or path == nil then return nil end
  local root_cache = cache[root]
  if root_cache == nil then return nil end
  local abs = util.norm(path)
  local code = root_cache.files and root_cache.files[abs] or root_cache.dirs and root_cache.dirs[abs]
  if code == nil then return nil end
  return { code = code, hl = status_hl[code] or 'FilessGitModified' }
end

M.ignored = function(root, path)
  if root == nil or path == nil then return false end
  local root_cache = cache[root]
  if root_cache == nil then return false end
  local abs = util.norm(path)
  if root_cache.ignored_files and root_cache.ignored_files[abs] then return true end
  for dir in pairs(root_cache.ignored_dirs or {}) do
    if abs == dir or util.is_under(dir, abs) then return true end
  end
  return false
end

-- Test helper: parse porcelain output without running git.
M._parse = parse

M.setup = function()
  local group = vim.api.nvim_create_augroup('FilessGit', { clear = true })
  vim.api.nvim_create_autocmd({ 'FocusGained', 'BufWritePost', 'DirChanged' }, {
    group = group,
    callback = function() M.refresh_all(true) end,
  })
end

return M
