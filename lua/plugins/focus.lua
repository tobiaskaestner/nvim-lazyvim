return {
  {
    "nvim-focus/focus.nvim",
    version = "*",
    enabled = true,
    event = "WinEnter",
    init = function()
      -- Global on/off for autoresize, next to LazyVim's other <leader>u toggles.
      -- Defined at VeryLazy rather than in config so the key works before the
      -- first WinEnter has loaded the plugin. Sets vim.g.focus_disable directly:
      -- focus's own focus_disable() is a no-op while the current buffer is
      -- exempt (neo-tree, pickers), so toggling from there would do nothing.
      vim.api.nvim_create_autocmd("User", {
        pattern = "VeryLazy",
        once = true,
        callback = function()
          Snacks.toggle({
            name = "Auto Resize Windows",
            get = function()
              return not vim.g.focus_disable
            end,
            set = function(state)
              vim.g.focus_disable = not state
              if state then
                require("focus").resize("autoresize")
              else
                vim.cmd("wincmd =")
              end
            end,
          }):map("<leader>uR")
        end,
      })
    end,
    opts = {
      autoresize = {
        enable = true,
        minwidth = 10,
        minheight = 5,
      },
      ui = {
        number = false,
        relativenumber = false,
        cursorline = false,
        signcolumn = false,
        winhighlight = false,
      },
    },
    config = function(_, opts)
      require("focus").setup(opts)

      -- Exempt sidebars, pickers and scratch windows from autoresize: they
      -- manage their own width, and letting focus stretch them on entry makes
      -- the layout jump around. Both FileType and BufEnter are needed — a
      -- buffer can be re-entered without its filetype firing again.
      local ignore_filetypes = { "neo-tree", "snacks_picker_list", "snacks_picker_preview" }
      local ignore_buftypes = { "nofile", "prompt", "popup", "quickfix" }

      vim.api.nvim_create_autocmd({ "FileType", "BufEnter" }, {
        group = vim.api.nvim_create_augroup("FocusDisable", { clear = true }),
        callback = function()
          if vim.tbl_contains(ignore_filetypes, vim.bo.filetype) then
            vim.b.focus_disable = true
          elseif vim.tbl_contains(ignore_buftypes, vim.bo.buftype) then
            vim.b.focus_disable = true
          end
        end,
      })
    end,
    keys = {
      { "<C-w>z", "<cmd>FocusMaximise<cr>", desc = "Maximize window" },
      { "<C-w>=", "<cmd>FocusEqualise<cr>", desc = "Equalize windows" },
    },
  },
}
