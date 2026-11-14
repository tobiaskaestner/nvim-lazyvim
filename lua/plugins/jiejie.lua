-- TRIAL (jj workspace "jiejie", profile lazyvim-jiejie): jiejie.nvim in
-- place of jj.nvim. Research and verdict:
-- /wrk/z/ws-safety/claude/jj-integration/research-2026-11-14.md, section 3.
--
-- jiejie is fugitive-style: one status+log buffer (:J / :Jj) with short
-- keys named after jj's own aliases (g? lists them). It finds the repo
-- from the buffer's directory, so it needs no :lcd like jj.nvim does.
--
-- Both plugins define :J, :Jj and :JJ, so jj.nvim is off in this profile.
-- Gone with it: <leader>js/jS/jd/jn (the jiejie log shows the status, `ce`
-- describes, `cn` makes a new change), the jj.nvim log refresh and its F
-- key, and <leader>jm on a merge @ (plugins/diffview.lua calls jj.diff
-- there; on a non-merge @ it still works).
--
-- jiejie sets itself up in its plugin/jiejie.lua from vim.g.jiejie_config.
-- Do not add opts or config: lazy would call setup() a second time, and
-- that adds the dynamic views twice.

local jj_only = require("util.vcs").jj_only

-- <leader>jL / jb / jB: our pickers (util/jj/revsets.lua, bookmarks.lua),
-- with the picked revset shown as a jiejie dynamic view (same calls as
-- jiejie's own `sr`). The log opens first: its first load runs async, and
-- it must be done before the view changes, else it can draw over it. The
-- picker in between gives it that time.
local function log_with(pick, title)
  return jj_only(function()
    local root = require("jiejie.jujutsu").get_root()
    vim.cmd("Jj")
    local buf = vim.api.nvim_get_current_buf()
    root = vim.b[buf].jiejie_root or root
    if not root then
      return vim.notify("jiejie: no jj repo for this buffer", vim.log.levels.WARN)
    end
    pick({
      root = root,
      title = title,
      on_select = function(revset)
        local log_view = require("jiejie.log_view")
        local view = { id = "lzv:" .. revset, revset = revset }
        log_view.add_dynamic_view(view)
        log_view.set_log_view(buf, view)
        local dirty = require("jiejie.log_dirty_check")
        dirty.dirty_mark_content(buf)
        dirty.do_dirty_check()
      end,
    })
  end)
end

return {
  { "NicolasGB/jj.nvim", enabled = false },
  {
    "jceb/jiejie.nvim",
    cmd = { "J", "Jj", "JJ", "Jedit", "Jdiffsplit", "Jvdiffsplit", "Jhdiffsplit", "JcLog", "JlLog" },
    init = function()
      vim.g.jiejie_config = {
        -- jiejie's default is 10; a megamerge with a few PRs needs more.
        log_revisions = 30,
      }
    end,
    keys = {
      { "<leader>j", "", desc = "+jj" },
      { "<leader>jl", jj_only(function() vim.cmd("Jj") end), desc = "Log + status (jiejie)" },
      -- stylua: ignore start
      { "<leader>jL", log_with(function(o) require("util.jj.revsets").pick(o) end, "Log revset"), desc = "Log (revset library)…" },
      { "<leader>jb", log_with(function(o) require("util.jj.bookmarks").pick(o) end), desc = "Log (bookmark filter)…" },
      { "<leader>jB", log_with(function(o) require("util.jj.bookmarks").sync_pick(o) end), desc = "Bookmarks: local vs remote…" },
      -- stylua: ignore end
    },
  },
}
