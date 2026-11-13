-- Make LazyVim's statusline mode-aware (util/vcs.lua): a git-mode buffer
-- shows its branch and gitsigns' line counts as before; a jj-mode buffer shows
-- the @ summary (change id, bookmarks, conflict/empty/undescribed) and
-- vcsigns' line counts. Note git's "branch" in a colocated jj repo is just
-- the detached HEAD's hash, so it is hidden there.
return {
  "nvim-lualine/lualine.nvim",
  opts = function(_, opts)
    local vcs = require("util.vcs")
    local function is(mode)
      return function()
        return vcs.mode(0) == mode
      end
    end

    for i, component in ipairs(opts.sections.lualine_b) do
      if component == "branch" or component[1] == "branch" then
        opts.sections.lualine_b[i] = { "branch", cond = is("git") }
        table.insert(opts.sections.lualine_b, i + 1, {
          function()
            return require("util.jj").summary(vcs.root(0)) or ""
          end,
          icon = "",
          cond = is("jj"),
        })
        break
      end
    end

    for _, component in ipairs(opts.sections.lualine_x) do
      if type(component) == "table" and component[1] == "diff" then
        local gitsigns_source = component.source
        component.source = function()
          if vcs.mode(0) == "jj" then
            return vim.b.vcsigns_stats
          end
          return gitsigns_source and gitsigns_source()
        end
        break
      end
    end
  end,
}
