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
  },
  {
    "algmyr/vcmarkers.nvim",
    dependencies = { "algmyr/vclib.nvim" },
    event = "LazyFile",
    opts = {},
  },
}
