-- TLA+ treesitter parser (named "tlaplus", mapped to the "tla"
-- filetype) for highlighting and folds; it ships no indent queries.
return {
  {
    "nvim-treesitter/nvim-treesitter",
    opts = { ensure_installed = { "tlaplus" } },
  },
}
