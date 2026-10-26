-- Robot Framework (.robot, .resource): treesitter parser for highlighting,
-- folds and indents. Neovim already maps both extensions to filetype "robot".
return {
  {
    "nvim-treesitter/nvim-treesitter",
    opts = { ensure_installed = { "robot" } },
  },
}
