-- jj inside nvim: jj.nvim's log, status and describe buffers, and jjui in a
-- float. Every key here is jj-only (util/vcs.lua) and acts on the buffer's
-- repo, like the <leader>g keys do for git.
--
-- jj.nvim knows no repo but nvim's cwd, so its keys :lcd the current window
-- to the buffer's repo first (util/jj.lua lcd_root explains why the lcd has
-- to stay). Its log and status windows split off that window and inherit
-- the lcd; :J typed by hand runs wherever the window's cwd points.
--
-- jj.nvim runs jj without --ignore-working-copy, so every call snapshots the
-- working copy. That's right for keys you press, but don't call it from
-- timers or the statusline (util/jj.lua is the read-only side).

local jj_only = require("util.vcs").jj_only

-- A jj.nvim action, guarded and pointed at the buffer's repo. The repo is
-- watched from then on, so its log can follow changes (setup_log_refresh).
local function in_repo(fn)
  return jj_only(function()
    local jj = require("util.jj")
    jj.watch(jj.lcd_root())
    fn()
  end)
end

-- jj.nvim re-renders its log only after the actions it runs itself, so a
-- split from <leader>je, jjui or a shell left it stale. This re-renders a
-- log that is visible in the current tab whenever its repo gets a new
-- operation (util/jj.lua JjOpChanged), except:
--   * jj.nvim already re-rendered it after that operation (its own action);
--   * the operation is a mere working-copy snapshot: `jj log` itself makes
--     one when files changed, so refreshing on those would re-run forever.
-- jj.nvim's refresh forgets the revset (<C-r>, <leader>jL), so log() is
-- wrapped to remember what is shown. It is wrapped in both modules because
-- jj.cmd copied the function at load time and both call their own copy.
local function setup_log()
  local log_mod, cmd = require("jj.cmd.log"), require("jj.cmd")
  local orig = log_mod.log
  local shown_opts, rendered_at = {}, 0
  local function filter_bookmarks()
    require("util.jj.bookmarks").pick({
      root = vim.fn.getcwd(),
      on_select = function(revset)
        cmd.log({ revisions = revset })
      end,
    })
  end
  local function log(opts)
    shown_opts, rendered_at = opts or {}, vim.uv.now()
    orig(opts)
    -- F: the bookmark filter (f is fetch). Not a jj.nvim keymap option, so
    -- set on each new log buffer.
    local buf = require("jj.ui.terminal").state.buf
    if buf and vim.api.nvim_buf_is_valid(buf) then
      vim.keymap.set("n", "F", filter_bookmarks, { buffer = buf, desc = "Filter bookmarks (include / exclude)" })
    end
  end
  log_mod.log, cmd.log = log, log

  -- <C-r> in the log: the revset library instead of a bare prompt (typing a
  -- revset that matches no alias still works). log_keymaps() looks the
  -- handler up on every render, so replacing it here is enough. The log
  -- window's lcd is its repo.
  log_mod.handle_log_change_revset = function()
    require("util.jj.revsets").pick({
      root = vim.fn.getcwd(),
      title = "Log revset",
      on_select = function(revset)
        log({ revisions = revset })
      end,
    })
  end

  vim.api.nvim_create_autocmd("User", {
    pattern = "JjOpChanged",
    group = vim.api.nvim_create_augroup("jj.log_refresh", { clear = true }),
    callback = function(ev)
      local term = require("jj.ui.terminal")
      if not term.is_log_buffer_open() or rendered_at >= ev.data.since then
        return
      end
      local win = vim.fn.win_findbuf(term.state.buf)[1]
      if
        not win
        or vim.api.nvim_win_get_tabpage(win) ~= vim.api.nvim_get_current_tabpage()
        or vim.fs.normalize(vim.fn.getcwd(win)) ~= vim.fs.normalize(ev.data.root)
      then
        return
      end
      if vim.startswith(require("util.jj").last_op(ev.data.root) or "", "snapshot working copy") then
        return
      end
      -- jj.nvim rebuilds the log from the current window (its lcd is the
      -- repo); focus returns to where you were.
      local cur = vim.api.nvim_get_current_win()
      vim.api.nvim_set_current_win(win)
      log(shown_opts)
      if cur ~= win and vim.api.nvim_win_is_valid(cur) then
        vim.api.nvim_set_current_win(cur)
      end
    end,
  })
end

-- jj.nvim diff backend: diffview-plus, except for showing a merge, which
-- goes to jj.nvim's native `jj diff` view (util/jj.lua is_merge says why).
-- Everything else is diffview's own backend unchanged.
local function register_merge_aware_backend()
  local diff = require("jj.diff")
  local function via(kind)
    return function(opts)
      local merge = kind == "revision" and require("util.jj").is_merge(vim.fn.getcwd(), opts.rev)
      return diff.open(kind, vim.tbl_extend("force", opts, { backend = merge and "native" or "diffview" }))
    end
  end
  diff.register_backend("merge_aware", {
    diff_current = via("current"),
    show_revision = via("revision"),
    diff_revisions = via("revisions"),
    diff_history_revisions = via("history"),
  })
end

-- jjui in a floating snacks terminal, one per repo (Snacks keys terminals
-- by command + cwd), so toggling it hides and keeps its state.
-- `jj describe` / `jj split` started from jjui open their editor in this
-- nvim, with the float hidden meanwhile (plugins/flatten.lua).
local function jjui(args)
  return jj_only(function()
    local cmd = vim.list_extend({ "jjui" }, args or {})
    Snacks.terminal.toggle(cmd, {
      cwd = require("util.git").buf_root(),
      win = { style = "float", width = 0.95, height = 0.95, border = "rounded" },
    })
  end)
end

return {
  {
    "NicolasGB/jj.nvim",
    dependencies = { "folke/snacks.nvim" },
    cmd = { "J", "Jdiff", "Jvdiff", "Jhdiff", "Jread", "Jedit", "Jtabedit", "Jsplit", "Jvsplit", "Jbrowse" },
    keys = {
      { "<leader>j", "", desc = "+jj" },
      -- stylua: ignore start
      { "<leader>jl", in_repo(function() require("jj.cmd").log({}) end), desc = "Log" },
      {
        "<leader>jL",
        in_repo(function()
          require("util.jj.revsets").pick({
            root = vim.fn.getcwd(),
            title = "Log revset",
            on_select = function(revset)
              require("jj.cmd").log({ revisions = revset })
            end,
          })
        end),
        desc = "Log (revset library)…",
      },
      {
        "<leader>jb",
        in_repo(function()
          require("util.jj.bookmarks").pick({
            root = vim.fn.getcwd(),
            on_select = function(revset)
              require("jj.cmd").log({ revisions = revset })
            end,
          })
        end),
        desc = "Log (bookmark filter)…",
      },
      {
        "<leader>jB",
        in_repo(function()
          require("util.jj.bookmarks").sync_pick({
            root = vim.fn.getcwd(),
            on_select = function(revset)
              require("jj.cmd").log({ revisions = revset })
            end,
          })
        end),
        desc = "Bookmarks: local vs remote…",
      },
      { "<leader>js", in_repo(function() require("jj.picker").status() end), desc = "Status (picker)" },
      { "<leader>jS", in_repo(function() require("jj.cmd").status() end), desc = "Status (buffer)" },
      { "<leader>jd", in_repo(function() require("jj.cmd").describe() end), desc = "Describe @" },
      { "<leader>jn", in_repo(function() require("jj.cmd").new() end), desc = "New Change on @" },
      -- stylua: ignore end
    },
    opts = {
      -- Through diffview-plus, which plugins/diffview.lua pins to the jj
      -- adapter in jj-mode repos: <S-d> / <S-h> in the log open diffview
      -- tabs like the <leader>j diffview keys do. Merges are the exception
      -- (register_merge_aware_backend above).
      diff = { backend = "merge_aware" },
      -- The defaults are fixed hex colors picked for a dark theme; links
      -- follow the catppuccin flavor when it switches (util/theme.lua).
      highlights = {
        editor = { renamed = { link = "DiagnosticWarn" } },
        log = {
          selected = { link = "Visual" },
          targeted = { link = "DiagnosticOk" },
        },
      },
    },
    config = function(_, opts)
      require("jj").setup(opts)
      register_merge_aware_backend()
      setup_log()
    end,
  },
  {
    "folke/snacks.nvim",
    keys = {
      { "<leader>jj", jjui(), desc = "jjui (float)" },
    },
  },
}
