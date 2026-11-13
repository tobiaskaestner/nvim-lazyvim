-- Editing jj changes: choosing hunks and lines (split, squash -i, diffedit)
-- and resolving conflicts.
--
-- Two halves:
--
-- * jj starts the tools. ~/.config/jj/config.toml makes hunk.nvim jj's
--   ui.diff-editor and jj-diffconflicts its ui.merge-editor. jj runs each
--   one as a NESTED nvim (this config, NVIM_TOOL set) in the terminal jj
--   runs in. That works from a shell, from jjui and from the <leader>je keys
--   below alike. They can't run in this nvim: they end with :qa / :cq, and
--   jj waits for the process to exit (flatten never forwards an nvim started
--   with -c, plugins/flatten.lua).
--
-- * Conflict markers in an open file: vcmarkers highlights jj (and git)
--   markers wherever they are, and the marker keys below exist only in
--   buffers that have some. A jj conflict is committed, so resolving it in
--   the working copy is plain editing: remove the markers, and jj sees the
--   file as resolved at the next snapshot.

local jj_only = require("util.vcs").jj_only

-- Run `jj <args>` in a float with the buffer's repo as cwd. The float stays
-- after jj exits, so you read what it did; any key closes it. When jj asks
-- for a description, flatten opens it in this nvim and hides the float
-- meanwhile. A string goes through sh, so quoting works as in a shell.
---@param args string|string[]
local function jj_term(args)
  local cmd = type(args) == "string" and { "sh", "-c", "jj " .. args } or vim.list_extend({ "jj" }, args)
  Snacks.terminal.open(cmd, {
    cwd = require("util.git").buf_root(),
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

local function run(args)
  return jj_only(function()
    jj_term(args)
  end)
end

-- A jj command line, pre-filled, for the variants with arguments
-- (`split -B <pr>`, `squash --from x --into y -i`, …).
local function prompt(default)
  return jj_only(function()
    vim.ui.input({ prompt = "jj ", default = default }, function(line)
      if line and vim.trim(line) ~= "" then
        jj_term(vim.trim(line))
      end
    end)
  end)
end

-- Conflict-marker keys, set on a buffer once vcmarkers found markers in it.
-- Plain buffer keys, not under <leader>j: markers are the same in jj and git
-- mode.
local function set_marker_maps(buf)
  if vim.b[buf].conflict_maps then
    return
  end
  vim.b[buf].conflict_maps = true
  local function map(lhs, rhs, desc)
    vim.keymap.set("n", lhs, rhs, { buffer = buf, silent = true, desc = desc })
  end
  local function act(name)
    return function()
      require("vcmarkers.actions")[name](buf, vim.v.count1)
    end
  end
  map("]x", act("next_marker"), "Next Conflict")
  map("[x", act("prev_marker"), "Prev Conflict")
  pcall(function()
    require("which-key").add({ { "<leader>m", group = "conflict markers", buffer = buf } })
  end)
  map("<leader>ms", act("select_section_plus"), "Keep Section Under Cursor")
  map("<leader>mS", act("select_section_verbatim"), "Keep Section Verbatim (with -/+)")
  map("<leader>ma", act("select_all_plus"), "Keep All Sides")
  map("<leader>mc", act("cycle_marker"), "Cycle Diff Representation")
  map("<leader>mf", function()
    require("vcmarkers").fold.toggle(buf)
  end, "Fold Outside Conflicts")
  map("<leader>md", function()
    -- diffconflicts rewrites the buffer and adds a split; a tab keeps that
    -- apart from your layout. :w then :tabclose finishes, u undoes it.
    vim.cmd("tab split")
    vim.cmd("JJDiffConflicts")
  end, "Two-way Diff (tab; :w + :tabclose)")
end

return {
  {
    "julienvincent/hunk.nvim",
    dependencies = { "MunifTanjim/nui.nvim" },
    cmd = { "HunkDiffEditor", "HunkDiffView" },
    opts = {
      ui = {
        -- Like diffview's file panel: single-child dirs folded into one row.
        tree = { mode = "compact" },
        -- q exits without changes, which jj takes as "abort".
        confirm_before_quit = true,
      },
    },
  },
  {
    "rafikdraoui/jj-diffconflicts",
    cmd = "JJDiffConflicts",
    init = function()
      -- Its message says ":cq to abort", which is right in the nested nvim
      -- jj resolve starts, but would quit this session from <leader>md.
      vim.g.jj_diffconflicts_show_usage_message = vim.env.NVIM_TOOL == "diffconflicts"
    end,
  },
  {
    "algmyr/vcmarkers.nvim",
    dependencies = { "algmyr/vclib.nvim" },
    event = "LazyFile",
    opts = {},
    config = function(_, opts)
      require("vcmarkers").setup(opts)
      -- After vcmarkers' own BufEnter / FocusGained check, which starts
      -- tracking a buffer that has markers.
      vim.api.nvim_create_autocmd({ "BufEnter", "FocusGained" }, {
        group = vim.api.nvim_create_augroup("vcmarkers.keys", { clear = true }),
        callback = function(ev)
          if vim.b[ev.buf].vcmarkers_highlight_enabled then
            set_marker_maps(ev.buf)
          end
        end,
      })
      -- The buffer that triggered LazyFile has had its BufEnter already.
      local buf = vim.api.nvim_get_current_buf()
      require("vcmarkers.actions").start_if_markers(buf)
      if vim.b[buf].vcmarkers_highlight_enabled then
        set_marker_maps(buf)
      end
    end,
  },
  {
    "folke/snacks.nvim",
    keys = {
      -- stylua: ignore start
      { "<leader>je", "", desc = "+edit (hunk / resolve)" },
      { "<leader>jes", run({ "split" }), desc = "Split @" },
      { "<leader>jeS", prompt("split -r @ "), desc = "Split… (-r, -A/-B/-o, files)" },
      { "<leader>jeq", run({ "squash", "-i" }), desc = "Squash Parts of @ into Parent" },
      { "<leader>jeQ", prompt("squash -i --from @ --into "), desc = "Squash Parts… (--from/--into)" },
      { "<leader>jed", run({ "diffedit" }), desc = "Diffedit @" },
      { "<leader>jer", run({ "resolve" }), desc = "Resolve Conflicts in @ (diffconflicts)" },
      { "<leader>jeR", run({ "resolve", "--list" }), desc = "List Conflicts in @" },
      { "<leader>j:", prompt(""), desc = "jj Command…" },
      -- stylua: ignore end
    },
  },
  {
    -- A tool instance started by jj must not save (and so overwrite) the
    -- session of the directory it happens to run in.
    "folke/persistence.nvim",
    cond = vim.env.NVIM_TOOL == nil,
  },
}
