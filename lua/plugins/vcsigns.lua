return {
  "algmyr/vcsigns.nvim",
  dependencies = { "algmyr/vclib.nvim", "lewis6991/async.nvim" },
  event = "LazyFile",
  opts = {
    -- We decide which buffers get signs (jj-mode ones), not vcsigns.
    auto_enable = false,
    target_commit = 0,
    -- Same glyphs as LazyVim's gitsigns, so the gutter looks alike in both
    -- modes.
    signs = { text = { add = "▎", change = "▎" } },
  },
}
