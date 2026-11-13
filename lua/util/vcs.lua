-- Per-repo VCS mode: is a repo driven as "git" or as "jj"?
--
-- Repos are being migrated to jj one at a time, and a west workspace mixes
-- both kinds in one nvim session, so there is no editor-wide mode: each
-- buffer's mode is its repo's mode.
--
--   auto (default)  `.jj` at the repo root → "jj", otherwise "git"
--   :Vcs git        force git tools in a colocated jj repo (session only)
--   :Vcs jj / auto  force jj (needs `.jj`) / back to detection
--
-- Why git tools must step aside in a jj repo even when it is colocated: git
-- sees HEAD detached at @'s FIRST parent. With a megamerge @ that makes every
-- other parent's changes look "staged", so gitsigns, diffview and lazygit
-- would report changes that jj says don't exist.
--
-- lazy.nvim cannot unload a plugin, so "switching" is done by the consumers:
-- they ask mode() when they attach, and listen for the User event
-- "VcsModeChanged" (data = { root, mode }) to re-attach when a repo flips —
-- after :Vcs, or when a repo gains or loses `.jj` (checked on FocusGained,
-- so `jj git init --colocate` in a shell is picked up on return).
local M = {}

local git = require("util.git")

---@type table<string, "git"|"jj">  root → forced mode
local overrides = {}
---@type table<string, "git"|"jj">  root → mode last announced
local known = {}

local function has_jj(root)
  local stat = vim.uv.fs_stat(root .. "/.jj")
  return stat ~= nil and stat.type == "directory"
end

local function has_git(root)
  return vim.uv.fs_stat(root .. "/.git") ~= nil
end

-- file → repo root (false = not in a repo). The statusline asks on every
-- redraw, and finding the root walks up the tree; a file's root only changes
-- when a repo is created or removed around it, so the cache is dropped on
-- FocusGained (see refresh()) and that's it.
---@type table<string, string|false>
local root_cache = {}

--- The repo root of buffer `buf`'s own file (no fallback to other buffers or
--- cwd: a scratch or terminal buffer has no mode). nil outside a repo.
---@param buf? integer
---@return string?
function M.root(buf)
  local name = vim.api.nvim_buf_get_name(buf or 0)
  if name == "" then
    return nil
  end
  local root = root_cache[name]
  if root == nil then
    root = git.root_of(name) or false
    -- Don't cache a miss for a file that doesn't exist yet: it may be
    -- written into a repo later.
    if root or vim.uv.fs_stat(name) then
      root_cache[name] = root
    end
  end
  return root or nil
end

--- Mode of the repo at `root`.
---@param root? string
---@return "git"|"jj"|nil
function M.mode_of(root)
  if not root then
    return nil
  end
  local forced = overrides[root]
  if forced == "jj" and has_jj(root) then
    return "jj"
  elseif forced == "git" and has_git(root) then
    return "git"
  end
  return has_jj(root) and "jj" or "git"
end

--- Mode of buffer `buf`'s repo.
---@param buf? integer
function M.mode(buf)
  return M.mode_of(M.root(buf))
end

--- Mode of the repo the keymaps act on: util.git.buf_root(), which falls back
--- to the most recently used file buffer, so a key pressed from a terminal or
--- picker still targets the repo you were just editing.
function M.keymap_mode()
  return M.mode_of(git.buf_root())
end

--- Loaded, file-backed buffers that live in `root`.
---@param root string
---@return integer[]
function M.bufs_in(root)
  local bufs = {}
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].buftype == "" and M.root(buf) == root then
      bufs[#bufs + 1] = buf
    end
  end
  return bufs
end

-- Announce `root`'s mode if it differs from what consumers last heard.
local function announce(root)
  local mode = M.mode_of(root)
  if known[root] == mode then
    return
  end
  local first = known[root] == nil
  known[root] = mode
  -- The first sighting of a repo is not a change: consumers attached to its
  -- buffers using mode() already.
  if not first then
    vim.api.nvim_exec_autocmds("User", { pattern = "VcsModeChanged", data = { root = root, mode = mode } })
  end
end

--- Re-check every repo with an open buffer (a repo may have been converted
--- to or from jj outside nvim).
function M.refresh()
  root_cache = {}
  local roots = {}
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    local root = vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].buftype == "" and M.root(buf)
    if root then
      roots[root] = true
    end
  end
  for root in pairs(roots) do
    announce(root)
  end
end

--- Wrap a git keymap action so it refuses to run in a jj-mode repo (the git
--- view of a colocated jj repo is misleading, see the header) and says how to
--- get it anyway.
---@param fn function
---@return function
function M.git_only(fn)
  return function(...)
    if M.keymap_mode() == "jj" then
      vim.notify(
        ("%s is a jj repo: <leader>g is git-only.\nUse <leader>j, or :Vcs git to drive this repo with git tools."):format(
          vim.fn.fnamemodify(git.buf_root(), ":~")
        ),
        vim.log.levels.WARN,
        { title = "VCS mode" }
      )
      return
    end
    return fn(...)
  end
end

--- The mirror of git_only(): wrap a jj keymap action so it refuses to run in a
--- git-mode repo (no `.jj`, or forced with :Vcs git).
---@param fn function
---@return function
function M.jj_only(fn)
  return function(...)
    if M.keymap_mode() ~= "jj" then
      vim.notify(
        ("%s is driven as git: <leader>j is jj-only.\nUse <leader>g, or `jj git init --colocate` / :Vcs auto."):format(
          vim.fn.fnamemodify(git.buf_root(), ":~")
        ),
        vim.log.levels.WARN,
        { title = "VCS mode" }
      )
      return
    end
    return fn(...)
  end
end

local function cmd_vcs(args)
  local root = git.buf_root()
  if not root or not (has_git(root) or has_jj(root)) then
    vim.notify("Not in a repo: " .. tostring(root), vim.log.levels.ERROR, { title = "VCS mode" })
    return
  end
  local want = args.fargs[1]
  if want == "jj" and not has_jj(root) then
    vim.notify("No .jj in " .. root .. " — run `jj git init --colocate` first.", vim.log.levels.ERROR)
    return
  elseif want == "git" and not has_git(root) then
    vim.notify("No .git in " .. root .. " (jj-only repo): git mode is impossible.", vim.log.levels.ERROR)
    return
  end
  -- What consumers attached with, before the override changes it.
  if known[root] == nil then
    known[root] = M.mode_of(root)
  end
  if want == "auto" then
    overrides[root] = nil
  elseif want then
    overrides[root] = want
  end
  announce(root)
  vim.notify(
    ("%s: %s (%s)"):format(
      vim.fn.fnamemodify(root, ":~"),
      M.mode_of(root),
      overrides[root] and "forced" or "auto"
    ),
    vim.log.levels.INFO,
    { title = "VCS mode" }
  )
end

function M.setup()
  vim.api.nvim_create_user_command("Vcs", cmd_vcs, {
    nargs = "?",
    desc = "Show or set the VCS mode of the buffer's repo (auto|jj|git)",
    complete = function()
      return { "auto", "jj", "git" }
    end,
  })
  local group = vim.api.nvim_create_augroup("util.vcs", { clear = true })
  vim.api.nvim_create_autocmd("FocusGained", { group = group, callback = M.refresh })
  -- Record each repo's mode on first sight, so a later flip is a change.
  vim.api.nvim_create_autocmd("BufReadPost", {
    group = group,
    callback = function(ev)
      local root = M.root(ev.buf)
      if root and known[root] == nil then
        known[root] = M.mode_of(root)
      end
    end,
  })
end

return M
