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
---@field remotes {remote: string, tracked: boolean, synced: boolean, target?: string}[]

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
    'json(name) ++ "\\t" ++ json(remote) ++ "\\t" ++ tracked ++ "\\t" ++ synced ++ "\\t" ++ '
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
      local target = f[5] ~= "" and f[5] or nil
      if remote == vim.NIL or remote == nil then
        b.local_target = target or "(conflicted)"
      else
        b.remotes[#b.remotes + 1] =
          { remote = remote, tracked = f[3] == "true", synced = f[4] == "true", target = target }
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

  Snacks.picker.pick({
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
        -- in sync / tracked but out of sync / not tracked
        local hl = not r.tracked and "Comment" or r.synced and "DiagnosticOk" or "DiagnosticWarn"
        ret[#ret + 1] = { " @" .. r.remote .. (r.tracked and not r.synced and "≠" or ""), hl }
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

return M
