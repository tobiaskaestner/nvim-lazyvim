-- Autocmds are automatically loaded on the VeryLazy event
-- Default autocmds that are always set: https://github.com/LazyVim/LazyVim/blob/main/lua/lazyvim/config/autocmds.lua
--
-- Add any additional autocmds here
-- with `vim.api.nvim_create_autocmd`
--
-- Or remove existing autocmds by their group name (which is prefixed with `lazyvim_` for the defaults)
-- e.g. vim.api.nvim_del_augroup_by_name("lazyvim_wrap_spell")

-- ~/.config/nvim/lua/plugins/indent_rst.lua
-- Sets tabstop, shiftwidth to 3 and expands tabs to spaces for reStructuredText files.
vim.api.nvim_create_autocmd("FileType", {
  pattern = "rst",
  callback = function()
    vim.opt_local.tabstop = 3
    vim.opt_local.shiftwidth = 3
    vim.opt_local.expandtab = true
  end,
})

-- Mark column 100 in the active window only. Cleared on leave so inactive
-- splits stay clean; skipped for non-file buffers (pickers, neo-tree,
-- terminals). opt_local keeps the global value empty, so new splits do not
-- inherit the column.
local function active_colorcolumn()
  vim.opt_local.colorcolumn = vim.bo.buftype == "" and "100" or ""
end

local cc_group = vim.api.nvim_create_augroup("active_colorcolumn", { clear = true })
vim.api.nvim_create_autocmd({ "WinEnter", "BufWinEnter", "FileType" }, {
  group = cc_group,
  callback = active_colorcolumn,
})
-- Terminals and scratch buffers can get their buftype after entering the window.
vim.api.nvim_create_autocmd("OptionSet", {
  group = cc_group,
  pattern = "buftype",
  callback = active_colorcolumn,
})
vim.api.nvim_create_autocmd("WinLeave", {
  group = cc_group,
  callback = function()
    vim.opt_local.colorcolumn = ""
  end,
})
-- This file loads at VeryLazy, after the first window was entered.
active_colorcolumn()

-- Per-repo git/jj mode: the :Vcs command and the re-check on FocusGained.
-- Consumers (gitsigns, vcsigns, lualine, the <leader>g guards) only call
-- util.vcs.mode(), which needs no setup, so loading this late is fine.
require("util.vcs").setup()
