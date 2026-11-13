-- Revset library: jj's own `revset-aliases`, browsed and edited from nvim.
--
-- The library IS the jj config. New and edited aliases go to the user
-- config (~/.config/jj/config.toml, in dotfiles) through `jj config set
-- --user`, so the shell, jjui and nvim all know the same names. Repo and
-- built-in aliases are listed too (repo ones read-only: change them with
-- `jj config edit --repo`); editing a built-in one such as
-- immutable_heads() saves a user override, which is how jj means them to be
-- customized.
--
-- An alias is either a symbol (`mine`) or a function (`mine()`,
-- `landed(n)`). Picking one with parameters asks for each argument.
--
-- jj only parses an alias body when the alias is used, so saving checks it
-- first: the alias is evaluated once with every parameter set to none().
-- A syntax error or an unknown function refuses the save; a revision that
-- doesn't exist in this repo (a bookmark of another repo, say) is fine.
local M = {}

---@class util.jj.revsets.Alias
---@field decl string      as declared: "mine()", "landed(n)", "mine"
---@field name string      "landed"
---@field params? string[] nil for a symbol alias, {} for "mine()"
---@field body string
---@field source string    "default" | "user" | "repo" | "workspace"
---@field overridden boolean  shadowed by a later scope

local function jj(root, args)
  local argv = { "jj", "--ignore-working-copy", "--color", "never" }
  return vim.system(vim.list_extend(argv, args), { cwd = root, text = true }):wait()
end

-- A TOML basic string: what `jj config set` and --config parse as a string
-- whatever the revset looks like (`"main"` or `123` would otherwise become
-- TOML values of their own).
local function toml_str(s)
  return '"' .. s:gsub('[\\"]', "\\%0"):gsub("\n", "\\n"):gsub("\t", "\\t") .. '"'
end

local function key(decl)
  return "revset-aliases." .. toml_str(decl)
end

---@param decl string
---@return string? name, string[]? params, string? err
function M.parse_decl(decl)
  decl = vim.trim(decl)
  local name, args = decl:match("^([%a_][%w_]*)%s*%((.-)%)$")
  if name then
    local params = {}
    for p in args:gmatch("[^,%s]+") do
      params[#params + 1] = p
    end
    return name, params
  end
  if decl:match("^[%a_][%w_]*$") then
    return decl, nil
  end
  return nil, nil, "not a symbol (mine) or a function (mine(), landed(n))"
end

-- `jj config list` names keys the TOML way: revset-aliases."landed(n)".
local function decl_of(name)
  local k = name:gsub("^revset%-aliases%.", "")
  if k:sub(1, 1) == '"' then
    local ok, s = pcall(vim.json.decode, k)
    return ok and s or k:sub(2, -2)
  end
  return k
end

local ORDER = { user = 1, workspace = 2, repo = 3, default = 4 }

--- Every revset alias jj knows in the repo at `root`: user, repo and
--- workspace scopes and jj's defaults, including overridden ones.
---@param root string
---@return util.jj.revsets.Alias[]
function M.list(root)
  local res = jj(root, {
    "config",
    "list",
    "revset-aliases",
    "--include-defaults",
    "--include-overridden",
    "-T",
    'json(name) ++ "\\t" ++ json(source) ++ "\\t" ++ json(value) ++ "\\t" ++ json(overridden) ++ "\\n"',
  })
  if res.code ~= 0 then
    vim.notify("jj config list failed:\n" .. (res.stderr or ""), vim.log.levels.ERROR)
    return {}
  end
  local list = {}
  for line in res.stdout:gmatch("[^\n]+") do
    local f = vim.split(line, "\t", { plain = true })
    local ok, name, source, body, overridden = pcall(function()
      return vim.json.decode(f[1]), vim.json.decode(f[2]), vim.json.decode(f[3]), vim.json.decode(f[4])
    end)
    if ok and type(body) == "string" then
      local decl = decl_of(name)
      local alias_name, params = M.parse_decl(decl)
      list[#list + 1] = {
        decl = decl,
        name = alias_name or decl,
        params = params,
        body = vim.trim(body),
        source = source,
        overridden = overridden == true,
      }
    end
  end
  table.sort(list, function(a, b)
    local oa, ob = ORDER[a.source] or 9, ORDER[b.source] or 9
    if oa ~= ob then
      return oa < ob
    end
    return a.decl < b.decl
  end)
  return list
end

--- How to call the alias with `args` (one per parameter).
---@param alias {name: string, params?: string[]}
---@param args? string[]
function M.call(alias, args)
  if not alias.params then
    return alias.name
  end
  return alias.name .. "(" .. table.concat(args or {}, ", ") .. ")"
end

--- Check that `decl = body` parses, by evaluating it once.
---@return boolean ok, string? err
function M.check(root, decl, body)
  local name, params, err = M.parse_decl(decl)
  if not name then
    return false, err
  end
  local dummies = vim.tbl_map(function()
    return "none()"
  end, params or {})
  local res = jj(root, {
    "--config",
    key(decl) .. "=" .. toml_str(body),
    "log",
    "--no-graph",
    "-n",
    "1",
    "-T",
    '""',
    "-r",
    M.call({ name = name, params = params }, dummies),
  })
  local stderr = res.stderr or ""
  if stderr:find("Failed to load", 1, true) or stderr:find("Failed to parse", 1, true) then
    return false, vim.trim(stderr)
  end
  return true
end

--- Save `decl = body` in the user config, after check(). With `old` (a
--- declaration being renamed), removes that one.
---@return boolean ok
function M.save(root, decl, body, old)
  local ok, err = M.check(root, decl, body)
  if not ok then
    vim.notify(("Not saved, %s doesn't parse:\n%s"):format(decl, err), vim.log.levels.ERROR, { title = "Revsets" })
    return false
  end
  local res = jj(root, { "config", "set", "--user", key(decl), toml_str(body) })
  if res.code ~= 0 then
    vim.notify("jj config set failed:\n" .. (res.stderr or ""), vim.log.levels.ERROR, { title = "Revsets" })
    return false
  end
  if old and old ~= decl then
    M.delete(root, old)
  end
  return true
end

---@return boolean ok
function M.delete(root, decl)
  local res = jj(root, { "config", "unset", "--user", key(decl) })
  if res.code ~= 0 then
    vim.notify("jj config unset failed:\n" .. (res.stderr or ""), vim.log.levels.ERROR, { title = "Revsets" })
  end
  return res.code == 0
end

-- Ask for each parameter of `alias`, then `cb(revset)`.
local function ask_args(alias, cb)
  local args = {}
  local function step(i)
    if i > #alias.params then
      return cb(M.call(alias, args))
    end
    vim.ui.input({ prompt = ("%s: %s = "):format(alias.decl, alias.params[i]) }, function(v)
      if v and vim.trim(v) ~= "" then
        args[i] = vim.trim(v)
        step(i + 1)
      end
    end)
  end
  step(1)
end

-- Ask for a declaration and a body (seeded), then `cb(decl, body)`, or
-- `cb()` when cancelled or invalid.
local function ask_alias(decl, body, cb)
  vim.ui.input({ prompt = "Alias (mine, mine(), stack(x)): ", default = decl }, function(d)
    d = d and vim.trim(d)
    if not d or d == "" then
      return cb()
    end
    local name, _, err = M.parse_decl(d)
    if not name then
      vim.notify(d .. ": " .. err, vim.log.levels.ERROR, { title = "Revsets" })
      return cb()
    end
    vim.ui.input({ prompt = d .. " = ", default = body }, function(b)
      if b and vim.trim(b) ~= "" then
        cb(d, vim.trim(b))
      else
        cb()
      end
    end)
  end)
end

local SOURCE_HL = { user = "DiagnosticOk", repo = "DiagnosticInfo", workspace = "DiagnosticInfo", default = "Comment" }

---@class util.jj.revsets.pick.Opts
---@field root string
---@field title? string
---@field on_select fun(revset: string)

--- The library as a picker. <CR> hands the revset to `on_select` (asking
--- for arguments first); with nothing matching, the typed text is used as
--- a revset as-is, and <S-CR> does that always. <C-o> new alias (body seeded
--- with the typed text), <C-e> edit, <C-x> delete, <C-y> yank.
---@param opts util.jj.revsets.pick.Opts
function M.pick(opts)
  local root = opts.root

  local function use(revset)
    vim.schedule(function()
      opts.on_select(revset)
    end)
  end

  -- Return to the picker after a prompt, with the list re-read.
  local function refresh(picker)
    vim.schedule(function()
      if not picker.closed then
        picker:find()
        picker:focus()
      end
    end)
  end

  local function typed(picker)
    return vim.trim(picker.input:get())
  end

  Snacks.picker.pick({
    source = "jj_revsets",
    title = opts.title or "Revsets",
    cwd = root,
    finder = function()
      return vim.tbl_map(function(a)
        return { text = a.decl .. " " .. a.body, alias = a, cwd = root }
      end, M.list(root))
    end,
    format = function(item)
      local a = item.alias
      local ret = {
        { ("%-28s"):format(a.decl), a.overridden and "DiagnosticDeprecated" or "SnacksPickerLabel" },
        { " " },
        { ("%-8s"):format(a.source), SOURCE_HL[a.source] or "Comment" },
        { " " },
        { (a.body:gsub("%s+", " ")), "SnacksPickerComment" },
      }
      return ret
    end,
    preview = function(ctx)
      local a = ctx.item.alias
      ctx.preview:set_title(a.decl .. " = " .. a.body:gsub("%s+", " "))
      -- No log for these: an overridden alias would show the effective
      -- definition, and one with parameters can't be called without them.
      local note
      if a.overridden then
        note = ("Overridden: a later scope redefines %s, this definition is not in effect."):format(a.decl)
      elseif a.params and #a.params > 0 then
        note = ("Takes %s; <CR> asks for them."):format(table.concat(a.params, ", "))
      end
      if note then
        ctx.preview:reset()
        ctx.preview:set_lines(vim.list_extend({ note, "" }, vim.split(a.body, "\n")))
        return
      end
      require("snacks.picker.preview").cmd(
        { "jj", "--ignore-working-copy", "log", "--color", "always", "-n", "200", "-r", M.call(a) },
        ctx,
        { term = true }
      )
    end,
    confirm = function(picker, item)
      local text = typed(picker)
      picker:close()
      if not item then
        if text ~= "" then
          use(text)
        end
      elseif item.alias.params and #item.alias.params > 0 then
        vim.schedule(function()
          ask_args(item.alias, opts.on_select)
        end)
      else
        use(M.call(item.alias))
      end
    end,
    actions = {
      revset_typed = function(picker)
        local text = typed(picker)
        if text ~= "" then
          picker:close()
          use(text)
        end
      end,
      revset_new = function(picker)
        ask_alias("", typed(picker), function(decl, body)
          if decl and M.save(root, decl, body) then
            picker.input:set("")
          end
          refresh(picker)
        end)
      end,
      revset_edit = function(picker, item)
        if not item then
          return
        end
        local a = item.alias
        if a.source == "repo" or a.source == "workspace" then
          vim.notify(
            ("%s is defined in the %s config; change it with `jj config edit --%s`."):format(a.decl, a.source, a.source),
            vim.log.levels.WARN,
            { title = "Revsets" }
          )
          return
        end
        ask_alias(a.decl, a.body, function(decl, body)
          -- Renaming a built-in keeps it: only a user alias moves.
          if decl then
            M.save(root, decl, body, a.source == "user" and a.decl or nil)
          end
          refresh(picker)
        end)
      end,
      revset_delete = function(picker, item)
        if not item then
          return
        end
        local a = item.alias
        if a.source ~= "user" then
          vim.notify(("%s is not in the user config (%s)."):format(a.decl, a.source), vim.log.levels.WARN, {
            title = "Revsets",
          })
          return
        end
        vim.ui.select({ "Delete", "Keep" }, { prompt = ("Delete %s = %s?"):format(a.decl, a.body) }, function(choice)
          if choice == "Delete" then
            M.delete(root, a.decl)
          end
          refresh(picker)
        end)
      end,
      revset_yank = function(_, item)
        if item then
          vim.fn.setreg("+", M.call(item.alias, item.alias.params))
          vim.notify("Yanked " .. M.call(item.alias, item.alias.params), vim.log.levels.INFO, { title = "Revsets" })
        end
      end,
    },
    win = {
      input = {
        keys = {
          ["<S-CR>"] = { "revset_typed", mode = { "i", "n" }, desc = "Use typed revset" },
          ["<C-o>"] = { "revset_new", mode = { "i", "n" }, desc = "New alias" },
          ["<C-e>"] = { "revset_edit", mode = { "i", "n" }, desc = "Edit alias" },
          ["<C-x>"] = { "revset_delete", mode = { "i", "n" }, desc = "Delete alias" },
          ["<C-y>"] = { "revset_yank", mode = { "i", "n" }, desc = "Yank alias call" },
        },
      },
    },
  })
end

return M
