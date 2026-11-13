local git = require("util.git")
-- Git-only in a jj-mode repo (util/vcs.lua). <leader>gx (close) stays
-- unguarded: closing a view is never misleading.
local git_only = require("util.vcs").git_only

-- Pick a branch (local or remote) from the buffer's repo, then hand it to
-- `on_choice` along with diffview's -C flag for that same repo.
local function pick_branch(prompt, on_choice)
  local root = git.buf_root()
  local res = vim.system({ "git", "-C", root, "branch", "--all", "--format=%(refname:short)" }, { text = true }):wait()
  if res.code ~= 0 then
    vim.notify("Not a git repository: " .. root, vim.log.levels.ERROR)
    return
  end
  local branches = vim.split(vim.trim(res.stdout), "\n", { plain = true })
  vim.ui.select(branches, { prompt = prompt }, function(choice)
    if choice then
      on_choice(choice, git.cflag())
    end
  end)
end

return {
  "dlyongemallo/diffview-plus.nvim",
  main = "diffview",
  cmd = { "DiffviewOpen", "DiffviewClose", "DiffviewToggleFiles", "DiffviewFocusFiles", "DiffviewFileHistory" },
  keys = {
    {
      "<leader>gm",
      git_only(function()
        vim.cmd("DiffviewOpen " .. git.cflag())
      end),
      desc = "Diffview Worktree (dirty, vs index)",
    },
    {
      "<leader>gS",
      git_only(function()
        vim.cmd("DiffviewOpen --staged " .. git.cflag())
      end),
      desc = "Diffview Staged (vs HEAD)",
    },
    {
      "<leader>gh",
      git_only(function()
        vim.cmd("DiffviewFileHistory " .. git.cflag() .. " " .. vim.fn.expand("%:p"))
      end),
      desc = "File History",
    },
    {
      "<leader>gH",
      git_only(function()
        vim.cmd("DiffviewFileHistory " .. git.cflag())
      end),
      desc = "Branch History",
    },
    {
      "<leader>gc",
      git_only(function()
        pick_branch("Diff current branch against:", function(choice, cflag)
          -- `a...b` diffs merge-base(a, b) against b, so with HEAD on the right
          -- this is what THIS branch adds -- the review a PR shows. HEAD being
          -- the right end is also what makes --imply-local pay off: that side
          -- becomes the real on-disk files rather than blobs rebuilt from git,
          -- so LSP and diagnostics keep working while you read your own changes.
          vim.cmd("DiffviewOpen " .. cflag .. " " .. choice .. "...HEAD --imply-local")
        end)
      end),
      desc = "Diff branch against… (outgoing)",
    },
    {
      "<leader>gC",
      git_only(function()
        pick_branch("Review branch before merging:", function(choice, cflag)
          -- Mirror of <leader>gc, for reviewing a branch you are ABOUT to merge
          -- while sitting on the target: merge-base(HEAD, choice) against choice
          -- is what the picked branch would bring in. No --imply-local here --
          -- the side you read is `choice`, never HEAD, so it could only swap the
          -- merge-base side for a possibly-dirty worktree.
          vim.cmd("DiffviewOpen " .. cflag .. " HEAD..." .. choice)
        end)
      end),
      desc = "Review branch before merging (incoming)",
    },
    {
      "<leader>gr",
      git_only(function()
        pick_branch("Commit history in range against:", function(choice, cflag)
          vim.cmd("DiffviewFileHistory " .. cflag .. " --range=" .. choice .. "...HEAD")
        end)
      end),
      desc = "Commit history vs branch (range)",
    },
    { "<leader>gx", "<cmd>DiffviewClose<cr>", desc = "Diffview Close" },
  },
  opts = {
    view = {
      -- Show BASE (the common ancestor) next to OURS/THEIRS in the merge tool.
      -- An empty BASE at a conflict means neither side touched shared text --
      -- both merely inserted at the same line -- so <leader>ca (choose all)
      -- keeps both, and the region needs no real choice. The three references
      -- share the top row; LOCAL, the only editable buffer, gets full width.
      merge_tool = { layout = "diff4_mixed" },
    },
  },
}
