-- rerev: follow GitHub review threads across force-pushes and rebases.
-- Local plugin in /wrk/z/ws-safety/tools/rerev (Python CLI + this Lua UI).
-- Help: :help rerev
--
-- Works with the octo.nvim setup in octo.lua (GitHub side, <leader>o) and the
-- LazyVim extra ai.claudecode (Claude Code, <leader>a): in a thread view, `a`
-- hands the thread to Claude.
--
-- Like util.git, rerev takes the repository from the current buffer, not from
-- the cwd: open a file of the repository (for example doc/reqmgmt) first.
-- A clone with more than one GitHub remote needs, once:
--   git config rerev.repo OWNER/NAME
return {
  dir = "/wrk/z/ws-safety/tools/rerev",
  name = "rerev",
  cmd = "Rerev",
  keys = {
    { "<leader>R", "", desc = "+review (rerev)" },
    { "<leader>Ro", "<cmd>Rerev review<cr>", desc = "Review tab (open PRs, threads)" },
    { "<leader>RO", "<cmd>Rerev review fetch<cr>", desc = "Review tab: fetch all first" },
    { "<leader>Rp", "<cmd>Rerev overview<cr>", desc = "Open PRs as a picker" },
    { "<leader>Rf", "<cmd>Rerev fetch<cr>", desc = "Fetch PR" },
    { "<leader>Rt", "<cmd>Rerev threads<cr>", desc = "Threads of PR" },
    { "<leader>Rm", "<cmd>Rerev threads mine<cr>", desc = "My open threads" },
    { "<leader>Rd", "<cmd>Rerev rounddiff<cr>", desc = "Round diff since I looked" },
  },
  opts = {
    -- the snacks picker (see snacks.lua) shows the thread list with a preview
    picker = "snacks",
    -- R, U and r only show what they would post to GitHub; set to false to
    -- really resolve and reply. Confirmations (c, C, f, F, x) stay local
    -- either way.
    dry_run = false,
  },
}
