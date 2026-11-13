-- diffview-plus: a maintained fork of sindrets/diffview.nvim (same `diffview`
-- module and commands) with a jj adapter next to git's. The <leader>g keys
-- drive it through git, the <leader>j keys through jj.
local git = require("util.git")
local vcs = require("util.vcs")
-- Git-only in a jj-mode repo, jj-only in a git-mode one (util/vcs.lua).
-- <leader>gx / <leader>jx (close) stay unguarded: closing a view is never
-- misleading.
local git_only, jj_only = vcs.git_only, vcs.jj_only

-- diffview-plus probes git first, or whatever `preferred_adapter` names, so
-- in a colocated repo one global setting decides git vs jj for every repo.
-- Pin the adapter to the repo's mode instead, so :Vcs git really means git
-- views and a typed :DiffviewOpen follows the same rule as the keys. The
-- repo is found the way diffview finds it (-C, a path argument, the
-- buffer's file, then cwd), so this also holds inside the jj.nvim log
-- window, whose lcd is the repo. Callers that pin an adapter themselves
-- (`--adapter=`, the worktree overview) are left alone.
local function pin_adapter_to_mode()
  local dv_vcs = require("diffview.vcs")
  local VCSAdapter = require("diffview.vcs.adapter").VCSAdapter
  local get_adapter = dv_vcs.get_adapter
  dv_vcs.get_adapter = function(opt)
    local ctx = opt.cmd_ctx or {}
    opt.cmd_ctx = ctx
    if not ctx.adapter_kind then
      local indicators = opt.top_indicators
      if not indicators then
        _, indicators = VCSAdapter.build_top_indicators(ctx.path_args or {}, ctx.cpath)
      end
      for _, path in ipairs(indicators) do
        local dir = vim.fn.isdirectory(path) == 1 and path or vim.fs.dirname(path)
        local marker = vim.fs.find({ ".git", ".jj" }, { upward = true, path = dir })[1]
        if marker then
          ctx.adapter_kind = vcs.mode_of(vim.fs.dirname(marker))
          break
        end
      end
    end
    return get_adapter(opt)
  end
end

-- Ask for a jj revset (seeded with `default`), then run `fn(root, revset)`
-- in the buffer's repo. The Lua API takes pre-split args, so a revset with
-- spaces needs no escaping.
local function with_revset(prompt, default, fn)
  return jj_only(function()
    local root = git.buf_root()
    vim.ui.input({ prompt = prompt, default = default }, function(revset)
      if revset and vim.trim(revset) ~= "" then
        fn(root, vim.trim(revset))
      end
    end)
  end)
end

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

    -- jj: what `jj diff` / `jj log` would show, as diffview tabs.
    {
      "<leader>jm",
      jj_only(function()
        local root = git.buf_root()
        -- With @ itself a merge (sitting ON the megamerge rather than on a
        -- change above it), diffview could only diff against one parent;
        -- show jj's own merge-aware `jj diff` instead (util/jj.lua).
        if require("util.jj").is_merge(root, "@") then
          require("util.jj").lcd_root()
          require("jj.diff").show_revision({ rev = "@", backend = "native" })
          return
        end
        require("diffview").open({ "-C" .. root })
      end),
      desc = "Diffview Changes in @",
    },
    {
      "<leader>jc",
      with_revset("Diff (rev = vs working copy, a..b, a...b = what b adds): ", "trunk()...@", function(root, revset)
        require("diffview").open({ "-C" .. root, revset })
      end),
      desc = "Diffview Revisions…",
    },
    {
      "<leader>jf",
      jj_only(function()
        require("diffview").file_history(nil, { "-C" .. git.buf_root(), vim.fn.expand("%:p") })
      end),
      desc = "File History (diffview)",
    },
    {
      "<leader>jH",
      jj_only(function()
        -- No -r: jj's own default log revset (revsets.log).
        require("diffview").file_history(nil, { "-C" .. git.buf_root() })
      end),
      desc = "Repo History (diffview)",
    },
    {
      "<leader>jr",
      jj_only(function()
        local root = git.buf_root()
        require("util.jj.revsets").pick({
          root = root,
          title = "History of revset",
          on_select = function(revset)
            require("diffview").file_history(nil, { "-C" .. root, "--revisions=" .. revset })
          end,
        })
      end),
      desc = "Revset History (diffview, revset library)…",
    },
    { "<leader>jx", "<cmd>DiffviewClose<cr>", desc = "Diffview Close" },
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
  config = function(_, opts)
    require("diffview").setup(opts)
    pin_adapter_to_mode()
  end,
}
