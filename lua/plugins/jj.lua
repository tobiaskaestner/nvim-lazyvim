return {
  {
    "NicolasGB/jj.nvim",
    dependencies = { "folke/snacks.nvim" },
    cmd = { "J", "Jdiff", "Jvdiff", "Jhdiff", "Jread", "Jedit", "Jtabedit", "Jsplit", "Jvsplit", "Jbrowse" },
    opts = {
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
  },
}
