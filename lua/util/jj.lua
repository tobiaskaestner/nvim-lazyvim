-- Small, read-only jj queries for the UI (statusline and the like).
--
-- Every query runs with --ignore-working-copy: a statusline must never
-- snapshot the working copy, or it would race the jj commands you run
-- yourself and litter the op log. The price is that a summary reflects the
-- repo as of the last jj operation, not unsaved-to-jj edits; live line
-- counts come from vcsigns instead (b:vcsigns_stats).
--
-- Freshness without polling: every jj operation, wherever it was run (a
-- shell, jjui, a plugin) and including the working-copy snapshot any plain
-- `jj` command starts with, replaces the file(s) in .jj/repo/op_heads/heads.
-- A non-recursive fs watcher on that directory triggers a re-query,
-- debounced, and the User event "JjOpChanged" (data = { root, since }, since
-- = vim.uv.now() of the first change in the burst) for views that show
-- history (plugins/jj.lua refreshes jj.nvim's log with it).
local M = {}

-- `jj log` template for the @ summary: change id, bookmarks on @, and the
-- states worth a glance (conflict, divergent, empty, undescribed).
local SUMMARY = table.concat({
  'separate(" ",',
  "change_id.shortest(8),",
  'bookmarks.join(" "),',
  'if(conflict, "conflict"),',
  'if(divergent, "divergent"),',
  'if(empty, "(empty)"),',
  'if(description, "", "(no description)"))',
}, " ")

---@class util.jj.Repo
---@field summary? string   last rendered @ summary
---@field running? boolean  a query is in flight
---@field dirty? boolean    an op landed while a query was in flight
---@field watcher? uv.uv_fs_event_t
---@field timer? uv.uv_timer_t

---@type table<string, util.jj.Repo>
local repos = {}

-- The repo store of a workspace: .jj/repo is a directory in the main
-- workspace and a file holding the store's path in secondary ones
-- (`jj workspace add`).
local function store_of(root)
  local repo = root .. "/.jj/repo"
  local stat = vim.uv.fs_stat(repo)
  if stat and stat.type == "file" then
    local f = io.open(repo)
    if f then
      local target = vim.trim(f:read("*a"))
      f:close()
      return vim.startswith(target, "/") and target or vim.fs.normalize(root .. "/.jj/" .. target)
    end
  end
  return repo
end

local function query(root)
  local repo = repos[root]
  if repo.running then
    repo.dirty = true
    return
  end
  repo.running = true
  vim.system(
    { "jj", "--ignore-working-copy", "--color", "never", "log", "--no-graph", "-r", "@", "-T", SUMMARY },
    { cwd = root, text = true },
    vim.schedule_wrap(function(res)
      repo.running = false
      repo.summary = res.code == 0 and vim.trim(res.stdout) or "?"
      if repo.dirty then
        repo.dirty = false
        return query(root)
      end
      vim.cmd.redrawstatus({ bang = true })
    end)
  )
end

local function watch(root)
  local repo = repos[root]
  local heads = store_of(root) .. "/op_heads/heads"
  local watcher, timer = vim.uv.new_fs_event(), vim.uv.new_timer()
  if not (watcher and timer) then
    return
  end
  repo.watcher, repo.timer = watcher, timer
  local since ---@type integer?
  watcher:start(heads, {}, function()
    since = since or vim.uv.now()
    -- One jj command can rewrite the heads dir several times.
    timer:stop()
    timer:start(
      150,
      0,
      vim.schedule_wrap(function()
        local data = { root = root, since = since }
        since = nil
        query(root)
        vim.api.nvim_exec_autocmds("User", { pattern = "JjOpChanged", data = data })
      end)
    )
  end)
end

--- Start watching the jj repo at `root` (idempotent). The statusline does
--- this for the repos it shows; call it for any other repo whose
--- JjOpChanged events you need.
---@param root string
function M.watch(root)
  M.summary(root)
end

--- Description of the repo's latest operation, e.g. "snapshot working copy"
--- or "split commit 1a2b…". Read-only (--ignore-working-copy), blocking.
---@param root string
---@return string?
function M.last_op(root)
  local res = vim
    .system(
      { "jj", "--ignore-working-copy", "--color", "never", "op", "log", "--no-graph", "-n", "1", "-T", "description" },
      { cwd = root, text = true }
    )
    :wait()
  return res.code == 0 and vim.trim(res.stdout) or nil
end

--- Point the current window at the buffer's repo with :lcd and return the
--- root. jj.nvim knows no repo but nvim's cwd, and in a west workspace that
--- is usually the topdir, which is no repo at all. Setting the cwd only for
--- the call is not enough: its log and status buffers turn the paths jj
--- prints into absolute ones against the cwd at the moment you press a key
--- in them, and their windows inherit the window-local cwd when they split
--- off this one. So the lcd stays, exactly like <leader>cd.
---@return string root
function M.lcd_root()
  local root = require("util.git").buf_root()
  if vim.fn.getcwd() ~= root then
    vim.cmd.lcd(vim.fn.fnameescape(root))
  end
  return root
end

--- Whether `rev` is a merge (more than one parent). diffview compares two
--- trees, so it can only show a merge against ONE of its parents, which with
--- a megamerge puts every other PR's changes on screen as if they were the
--- merge's own. `jj diff` compares against the merged parents instead, so
--- callers fall back to it for merges. A revset matching several revisions
--- answers for the first.
---@param root string
---@param rev string
---@return boolean
function M.is_merge(root, rev)
  local argv = { "jj", "--ignore-working-copy", "--color", "never", "log", "--no-graph" }
  vim.list_extend(argv, { "-r", rev, "-T", 'parents.len() ++ "\\n"' })
  local res = vim.system(argv, { cwd = root, text = true }):wait()
  local n = res.code == 0 and tonumber(vim.split(res.stdout, "\n")[1]) or 0
  return n > 1
end

--- One-line summary of @ in the jj repo at `root`, or nil while the first
--- query is still running. Cheap to call on every statusline redraw.
---@param root string
---@return string?
function M.summary(root)
  local repo = repos[root]
  if not repo then
    repo = {}
    repos[root] = repo
    watch(root)
    query(root)
  end
  return repo.summary
end

-- Run `jj <args>` in a float, in `cwd` (default: the buffer's repo). The
-- float stays after jj exits, so you read what it did; any key closes it.
-- When jj asks for a description, flatten opens it in this nvim and hides
-- the float meanwhile. A string goes through sh, so quoting works as in a
-- shell.
---@param args string|string[]
---@param cwd? string
function M.term(args, cwd)
  local cmd = type(args) == "string" and { "sh", "-c", "jj " .. args } or vim.list_extend({ "jj" }, args)
  Snacks.terminal.open(cmd, {
    cwd = cwd or require("util.git").buf_root(),
    auto_close = false,
    win = {
      style = "float",
      width = 0.95,
      height = 0.95,
      border = "rounded",
      title = " jj " .. (type(args) == "string" and args or table.concat(args, " ")) .. " ",
      title_pos = "center",
    },
  })
end

-- Ask for a jj command line, pre-filled with `default`, and run it with
-- M.term: the command is shown before it runs, and can be changed.
---@param default string
---@param cwd? string
function M.prompt(default, cwd)
  vim.ui.input({ prompt = "jj ", default = default }, function(line)
    if line and vim.trim(line) ~= "" then
      M.term(vim.trim(line), cwd)
    end
  end)
end

return M
