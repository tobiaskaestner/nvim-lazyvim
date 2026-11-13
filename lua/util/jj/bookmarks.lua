-- Bookmark filter for the log graph: show only some bookmarks' branches, or
-- hide some from the default log.
--
-- One row per bookmark NAME: its local bookmark and all its remote ones
-- (`foo`, `foo@origin`) are one branch here, so hiding `foo` doesn't leave
-- `foo@origin` behind. Each name is marked include [+], exclude [-] or
-- neither, and the marks become one revset (B = the marked names):
--
--   include  trunk() | B | trunk()..B
--            the branches from where they leave trunk, plus trunk itself;
--            B itself for branches already merged
--   exclude  (base) ~ ((trunk()..B) ~ ::(other bookmarks | @))
--            base = the default log (revsets.log, or the included set);
--            only commits that nothing else still visible builds on vanish,
--            so a stacked PR below a visible one stays
--
-- Marks are kept per repo for the session, so reopening the picker shows
-- the filter that is active.
local M = {}

---@class util.jj.bookmarks.Bookmark
---@field name string
---@field local_target? string   "commit_id description" of the local bookmark
---@field conflict? boolean       the local bookmark points at several commits
---@field remotes util.jj.bookmarks.Remote[]

---@class util.jj.bookmarks.Remote
---@field remote string
---@field tracked boolean
---@field synced boolean
---@field target? string
---@field ahead? integer   tracked only: commits the local bookmark has that this remote lacks (to push)
---@field behind? integer  tracked only: commits this remote has that the local bookmark lacks

---@class util.jj.bookmarks.Filter
---@field include table<string, true>
---@field exclude table<string, true>

---@type table<string, util.jj.bookmarks.Filter>
local filters = {}

---@param root string
---@return util.jj.bookmarks.Filter
function M.filter(root)
  filters[root] = filters[root] or { include = {}, exclude = {} }
  return filters[root]
end

local function jj(root, args)
  local argv = { "jj", "--ignore-working-copy", "--color", "never" }
  return vim.system(vim.list_extend(argv, args), { cwd = root, text = true }):wait()
end

--- Every bookmark name in the repo, local and remote, grouped by name:
--- local ones first, then tracked remote ones, then the rest.
---@param root string
---@return util.jj.bookmarks.Bookmark[]
function M.list(root)
  local res = jj(root, {
    "bookmark",
    "list",
    "--all-remotes",
    "-T",
    'json(name) ++ "\\t" ++ json(remote) ++ "\\t" ++ tracked ++ "\\t" ++ synced ++ "\\t" ++ if(present, conflict, "deleted") ++ "\\t" ++ '
      -- A remote ref counts from its own side: its "behind" is what the
      -- local bookmark has on top of it.
      .. 'if(remote && tracked, self.tracking_behind_count().lower() ++ "\\t" ++ self.tracking_ahead_count().lower(), "\\t") ++ "\\t" ++ '
      .. 'if(normal_target, normal_target.commit_id().short(8) ++ " " ++ normal_target.description().first_line()) ++ "\\n"',
  })
  if res.code ~= 0 then
    vim.notify("jj bookmark list failed:\n" .. (res.stderr or ""), vim.log.levels.ERROR)
    return {}
  end
  local by_name, list = {}, {}
  for line in res.stdout:gmatch("[^\n]+") do
    local f = vim.split(line, "\t", { plain = true })
    local ok, name, remote = pcall(function()
      return vim.json.decode(f[1]), vim.json.decode(f[2])
    end)
    -- The "@git" remote of a colocated repo only mirrors the local bookmark.
    if ok and remote ~= "git" then
      local b = by_name[name]
      if not b then
        b = { name = name, remotes = {} }
        by_name[name] = b
        list[#list + 1] = b
      end
      -- The description may hold tabs: the target is the rest of the line.
      local rest = table.concat(f, "\t", 8)
      local target = rest ~= "" and rest or nil
      if remote == vim.NIL or remote == nil then
        -- A deleted local bookmark is still listed while a remote tracks it.
        if f[5] ~= "deleted" then
          b.local_target = target or "(conflicted)"
          b.conflict = f[5] == "true"
        end
      else
        b.remotes[#b.remotes + 1] = {
          remote = remote,
          tracked = f[3] == "true",
          synced = f[4] == "true",
          target = target,
          ahead = tonumber(f[6]),
          behind = tonumber(f[7]),
        }
      end
    end
  end
  for _, b in ipairs(list) do
    -- Counted against no local bookmark, ahead/behind mean nothing.
    if not b.local_target then
      for _, r in ipairs(b.remotes) do
        r.ahead, r.behind = nil, nil
      end
    end
  end
  local function rank(b)
    if b.local_target then
      return 1
    end
    for _, r in ipairs(b.remotes) do
      if r.tracked then
        return 2
      end
    end
    return 3
  end
  table.sort(list, function(a, b)
    local ra, rb = rank(a), rank(b)
    if ra ~= rb then
      return ra < rb
    end
    return a.name < b.name
  end)
  return list
end

-- A jj string literal.
local function str(s)
  return '"' .. s:gsub('[\\"]', "\\%0") .. '"'
end

--- The commits the bookmark names point at, local and remote.
---@param names string[]
function M.set(names)
  local parts = {}
  for _, n in ipairs(names) do
    parts[#parts + 1] = ("bookmarks(exact:%s) | remote_bookmarks(exact:%s)"):format(str(n), str(n))
  end
  return "(" .. table.concat(parts, " | ") .. ")"
end

--- The branches of `names`, from where they leave trunk.
---@param names string[]
function M.branches(names)
  local b = M.set(names)
  return ("trunk() | %s | (trunk()..%s)"):format(b, b)
end

local function sorted_keys(t)
  local keys = vim.tbl_keys(t)
  table.sort(keys)
  return keys
end

--- The default log revset of the repo (revsets.log).
---@param root string
function M.default_log(root)
  local res = jj(root, { "config", "get", "revsets.log" })
  return res.code == 0 and vim.trim(res.stdout) or "builtin_log()"
end

--- The revset of a filter, or nil when it marks nothing.
---@param root string
---@param filter util.jj.bookmarks.Filter
---@return string?
function M.revset(root, filter)
  local inc, exc = sorted_keys(filter.include), sorted_keys(filter.exclude)
  if #inc == 0 and #exc == 0 then
    return nil
  end
  local r = #inc > 0 and M.branches(inc) or M.default_log(root)
  if #exc > 0 then
    local x = M.set(exc)
    r = ("(%s) ~ ((trunk()..%s) ~ ::((bookmarks() | remote_bookmarks() | @) ~ %s))"):format(r, x, x)
  end
  return r
end

-- " @origin↑2↓1": green in sync, yellow tracked but not in sync (↑ commits
-- to push, ↓ commits only the remote has), dim not tracked.
---@param r util.jj.bookmarks.Remote
local function remote_chunk(r)
  local text = " @" .. r.remote
  if (r.ahead or 0) > 0 then
    text = text .. "↑" .. r.ahead
  end
  if (r.behind or 0) > 0 then
    text = text .. "↓" .. r.behind
  end
  if r.tracked and not r.synced and (r.ahead or 0) + (r.behind or 0) == 0 then
    text = text .. "≠"
  end
  return { text, not r.tracked and "Comment" or r.synced and "DiagnosticOk" or "DiagnosticWarn" }
end

local MARK = {
  include = { "[+]", "DiagnosticOk" },
  exclude = { "[-]", "DiagnosticError" },
  none = { "[ ]", "Comment" },
}

local function state_of(filter, name)
  return filter.include[name] and "include" or filter.exclude[name] and "exclude" or "none"
end

local NEXT = { none = "include", include = "exclude", exclude = "none" }

---@class util.jj.bookmarks.pick.Opts
---@field root string
---@field on_select fun(revset: string)

--- The filter as a picker. <Tab> cycles the mark of the bookmark under the
--- cursor (none → [+] → [-]), <C-x> clears every mark, <CR> applies the
--- marks (nothing marked: shows only the branch under the cursor), <C-o>
--- applies them and saves the revset in the revset library.
---@param opts util.jj.bookmarks.pick.Opts
function M.pick(opts)
  local root = opts.root
  local filter = M.filter(root)

  local function title()
    local inc, exc = #vim.tbl_keys(filter.include), #vim.tbl_keys(filter.exclude)
    return ("Bookmark filter  +%d  -%d   <Tab> mark  <C-x> clear  <C-o> save as alias"):format(inc, exc)
  end

  local function redraw(picker)
    picker.title = title()
    picker:update_titles()
    picker.list:update({ force = true })
  end

  local function apply(picker, item, save)
    local revset = M.revset(root, filter)
    if not revset then
      if not item then
        return
      end
      revset = M.branches({ item.bookmark.name })
    end
    picker:close()
    vim.schedule(function()
      if save then
        vim.ui.input({ prompt = "Save filter as alias (e.g. mine()): " }, function(decl)
          if decl and vim.trim(decl) ~= "" then
            require("util.jj.revsets").save(root, vim.trim(decl), revset)
          end
          opts.on_select(revset)
        end)
      else
        opts.on_select(revset)
      end
    end)
  end

  return Snacks.picker.pick({
    source = "jj_bookmarks",
    title = title(),
    cwd = root,
    finder = function()
      return vim.tbl_map(function(b)
        return { text = b.name, bookmark = b, cwd = root }
      end, M.list(root))
    end,
    format = function(item)
      local b = item.bookmark
      local mark = MARK[state_of(filter, b.name)]
      local ret = { { mark[1], mark[2] }, { " " }, { b.name, "SnacksPickerLabel" } }
      if b.local_target then
        ret[#ret + 1] = { " local", "DiagnosticInfo" }
      end
      for _, r in ipairs(b.remotes) do
        ret[#ret + 1] = remote_chunk(r)
      end
      local target = b.local_target or (b.remotes[1] and b.remotes[1].target) or ""
      ret[#ret + 1] = { "  " .. target, "SnacksPickerComment" }
      return ret
    end,
    preview = function(ctx)
      local b = ctx.item.bookmark
      ctx.preview:set_title(b.name)
      require("snacks.picker.preview").cmd(
        { "jj", "--ignore-working-copy", "log", "--color", "always", "-n", "200", "-r", M.branches({ b.name }) },
        ctx
      )
    end,
    confirm = function(picker, item)
      apply(picker, item, false)
    end,
    actions = {
      bookmark_cycle = function(picker, item)
        if not item then
          return
        end
        local name = item.bookmark.name
        local nxt = NEXT[state_of(filter, name)]
        filter.include[name], filter.exclude[name] = nil, nil
        if nxt ~= "none" then
          filter[nxt][name] = true
        end
        redraw(picker)
      end,
      bookmark_clear = function(picker)
        filter.include, filter.exclude = {}, {}
        redraw(picker)
      end,
      bookmark_save = function(picker, item)
        apply(picker, item, true)
      end,
    },
    win = {
      input = {
        keys = {
          ["<Tab>"] = { "bookmark_cycle", mode = { "i", "n" }, desc = "Cycle mark (+ / - / none)" },
          ["<C-x>"] = { "bookmark_clear", mode = { "i", "n" }, desc = "Clear all marks" },
          ["<C-o>"] = { "bookmark_save", mode = { "i", "n" }, desc = "Apply and save as alias" },
        },
      },
      list = {
        keys = {
          ["<Tab>"] = { "bookmark_cycle", desc = "Cycle mark (+ / - / none)" },
          ["<C-x>"] = { "bookmark_clear", desc = "Clear all marks" },
          ["<C-o>"] = { "bookmark_save", desc = "Apply and save as alias" },
        },
      },
    },
  })
end

-- Local vs remote ------------------------------------------------------------

-- The sync states of a bookmark name, most in need of attention first.
-- `jj git fetch` moves a tracked local bookmark along with its remote by
-- itself, so "behind" and "diverged" are rare: the local one was moved
-- backwards, or both moved and the fetch left a conflict.
local STATES = {
  { "conflict", "DiagnosticError", "the local bookmark points at several commits (both sides moved)" },
  { "diverged", "DiagnosticError", "local and remote each have commits the other lacks" },
  { "behind", "DiagnosticWarn", "the remote has commits the local bookmark lacks" },
  { "unsynced", "DiagnosticWarn", "tracked, but local and remote differ" },
  { "ahead", "DiagnosticInfo", "the local bookmark has commits to push" },
  { "deleted", "DiagnosticWarn", "deleted locally: a push deletes it on the remote" },
  { "untracked", "DiagnosticHint", "local; also on remotes it doesn't track (tracking merges them)" },
  { "local", "DiagnosticHint", "local only: tracks no remote, never pushed" },
  { "remote", "Comment", "only on a remote, not tracked" },
  { "synced", "DiagnosticOk", "in sync with every tracked remote" },
}
local RANK, STATE = {}, {}
for i, st in ipairs(STATES) do
  RANK[st[1]], STATE[st[1]] = i, { hl = st[2], desc = st[3] }
end

--- The sync state of a bookmark name (STATES), worst over its tracked remotes.
---@param b util.jj.bookmarks.Bookmark
function M.state(b)
  if b.conflict then
    return "conflict"
  end
  local worst
  local function seen(st)
    if not worst or RANK[st] < RANK[worst] then
      worst = st
    end
  end
  for _, r in ipairs(b.remotes) do
    if r.tracked then
      local ahead, behind = (r.ahead or 0) > 0, (r.behind or 0) > 0
      if not b.local_target then
        seen("deleted")
      elseif ahead and behind then
        seen("diverged")
      elseif behind then
        seen("behind")
      elseif ahead then
        seen("ahead")
      elseif not r.synced then
        seen("unsynced")
      else
        seen("synced")
      end
    end
  end
  if worst then
    return worst
  end
  if not b.local_target then
    return "remote"
  end
  return #b.remotes > 0 and "untracked" or "local"
end

--- Everything about one name: trunk, the local and remote targets, the
--- branches from where they leave trunk, and from where they part (for
--- targets on trunk, or one moved backwards).
---@param name string
function M.compare(name)
  local x = M.set({ name })
  return ("trunk() | %s | (trunk()..%s) | (fork_point(%s)::%s)"):format(x, x, x, x)
end

-- A shell word: jj.term runs a string through sh.
local function shq(s)
  return s:match("^[%w%._/@:+-]+$") and s or "'" .. s:gsub("'", [['\'']]) .. "'"
end

-- The remote an action on `b` is about: the first tracked remote matching
-- `want` (a predicate), else the first tracked one, else nil.
local function remote_for(b, want)
  local first
  for _, r in ipairs(b.remotes) do
    if r.tracked then
      if want(r) then
        return r
      end
      first = first or r
    end
  end
  return first
end

---@class util.jj.bookmarks.sync_pick.Opts
---@field root string
---@field on_select fun(revset: string)

--- Local vs remote bookmarks: one row per name with its sync state, how
--- far each tracked remote is ahead (↑ to push) or behind (↓), sorted by
--- what needs attention. The preview shows both sides from where they part.
--- The action keys put the jj command into a prompt, so you see (and can
--- change) what runs; it runs in a float (util/jj.lua term).
---@param opts util.jj.bookmarks.sync_pick.Opts
function M.sync_pick(opts)
  local root = opts.root
  local jj_util = require("util.jj")

  -- Close the picker, then offer `cmd` for the bookmark under the cursor.
  local function offer(picker, cmd)
    picker:close()
    vim.schedule(function()
      jj_util.prompt(cmd, root)
    end)
  end

  local function unsynced(r)
    return not r.synced
  end

  return Snacks.picker.pick({
    source = "jj_bookmark_sync",
    title = "Bookmarks: local vs remote   <C-p> push  <C-t> track  <C-r> reset to remote  <C-f> fetch",
    cwd = root,
    finder = function()
      local items = {}
      for _, b in ipairs(M.list(root)) do
        local st = M.state(b)
        -- The state is in the text, so typing "ahead" filters by it.
        items[#items + 1] = { text = b.name .. " " .. st, bookmark = b, state = st, cwd = root }
      end
      table.sort(items, function(a, b)
        if a.state ~= b.state then
          return RANK[a.state] < RANK[b.state]
        end
        return a.bookmark.name < b.bookmark.name
      end)
      return items
    end,
    format = function(item)
      local b = item.bookmark
      local ret = {
        { ("%-9s"):format(item.state), STATE[item.state].hl },
        { " " },
        { b.name, "SnacksPickerLabel" },
      }
      if b.local_target then
        ret[#ret + 1] = { " local", "DiagnosticInfo" }
      end
      for _, r in ipairs(b.remotes) do
        ret[#ret + 1] = remote_chunk(r)
      end
      local target = b.local_target or (b.remotes[1] and b.remotes[1].target) or ""
      ret[#ret + 1] = { "  " .. target, "SnacksPickerComment" }
      return ret
    end,
    preview = function(ctx)
      local b = ctx.item.bookmark
      ctx.preview:set_title(b.name .. ": " .. STATE[ctx.item.state].desc)
      require("snacks.picker.preview").cmd(
        { "jj", "--ignore-working-copy", "log", "--color", "always", "-n", "200", "-r", M.compare(b.name) },
        ctx
      )
    end,
    confirm = function(picker, item)
      picker:close()
      if item then
        vim.schedule(function()
          opts.on_select(M.compare(item.bookmark.name))
        end)
      end
    end,
    actions = {
      -- Pushes to the tracked remote that differs; with none tracked, to
      -- git.push (or origin), and the pushed bookmark gets tracked.
      bookmark_push = function(picker, item)
        if not item then
          return
        end
        local r = remote_for(item.bookmark, unsynced)
        offer(picker, ("git push%s -b %s"):format(r and " --remote " .. shq(r.remote) or "", shq(item.bookmark.name)))
      end,
      bookmark_track = function(picker, item)
        if not item then
          return
        end
        for _, r in ipairs(item.bookmark.remotes) do
          if not r.tracked then
            return offer(picker, "bookmark track " .. shq(item.bookmark.name .. "@" .. r.remote))
          end
        end
        vim.notify(item.bookmark.name .. ": every remote is tracked already", vim.log.levels.INFO)
      end,
      -- Moves the local bookmark to a remote's commit: the one with commits
      -- the local lacks first. Sideways or backwards needs --allow-backwards.
      bookmark_reset = function(picker, item)
        if not item then
          return
        end
        local b = item.bookmark
        local r = remote_for(b, function(x)
          return (x.behind or 0) > 0
        end) or b.remotes[1]
        if not r then
          return vim.notify(b.name .. " is on no remote", vim.log.levels.INFO)
        end
        local back = b.conflict or (r.ahead or 0) > 0
        offer(
          picker,
          ("bookmark set %s -r %s%s"):format(
            shq(b.name),
            shq(b.name .. "@" .. r.remote),
            back and " --allow-backwards" or ""
          )
        )
      end,
      bookmark_fetch = function(picker)
        offer(picker, "git fetch")
      end,
    },
    win = {
      input = {
        keys = {
          ["<C-p>"] = { "bookmark_push", mode = { "i", "n" }, desc = "Push (prompt)" },
          ["<C-t>"] = { "bookmark_track", mode = { "i", "n" }, desc = "Track remote (prompt)" },
          ["<C-r>"] = { "bookmark_reset", mode = { "i", "n" }, desc = "Set local to remote (prompt)" },
          ["<C-f>"] = { "bookmark_fetch", mode = { "i", "n" }, desc = "Fetch (prompt)" },
        },
      },
      list = {
        keys = {
          ["<C-p>"] = { "bookmark_push", desc = "Push (prompt)" },
          ["<C-t>"] = { "bookmark_track", desc = "Track remote (prompt)" },
          ["<C-r>"] = { "bookmark_reset", desc = "Set local to remote (prompt)" },
          ["<C-f>"] = { "bookmark_fetch", desc = "Fetch (prompt)" },
        },
      },
    },
  })
end

return M
