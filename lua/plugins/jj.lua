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

-- A jj.nvim action, guarded and pointed at the buffer's repo.
local function in_repo(fn)
  return jj_only(function()
    require("util.jj").lcd_root()
    fn()
  end)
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
          vim.ui.input({ prompt = "Log revset: ", default = "trunk()..@" }, function(revset)
            if revset and vim.trim(revset) ~= "" then
              require("jj.cmd").log({ revisions = vim.trim(revset) })
            end
          end)
        end),
        desc = "Log (revset)…",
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
    end,
  },
  {
    "folke/snacks.nvim",
    keys = {
      { "<leader>jj", jjui(), desc = "jjui (float)" },
    },
  },
}
