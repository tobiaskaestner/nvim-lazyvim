-- gitsigns.detach() leaves the buffer-local maps LazyVim's on_attach made
-- (]h [h ]H [H, ih, <leader>gh*) behind, acting on nothing. Drop them -- but
-- not vcsigns' replacements, which are tagged "(jj)" and may already be in
-- place, since the two plugins react to the same mode change in either order.
local function drop_hunk_maps(buf)
  local exact = { ["]h"] = true, ["[h"] = true, ["]H"] = true, ["[H"] = true, ["ih"] = true }
  local leader_gh = vim.fn.keytrans(vim.keycode("<leader>gh"))
  for _, mode in ipairs({ "n", "x", "o" }) do
    for _, map in ipairs(vim.api.nvim_buf_get_keymap(buf, mode)) do
      local key = vim.fn.keytrans(map.lhs)
      if (exact[key] or vim.startswith(key, leader_gh)) and not (map.desc or ""):find("(jj)", 1, true) then
        pcall(vim.keymap.del, mode, map.lhs, { buffer = buf })
      end
    end
  end
end

return {
  "lewis6991/gitsigns.nvim",
  keys = {
    -- NOTE: shadows LazyVim's <leader>ub (Dark Background toggle).
    {
      "<leader>ub",
      function()
        require("gitsigns").toggle_current_line_blame()
      end,
      desc = "Toggle inline git blame",
    },
  },
  opts = function(_, opts)
    opts.current_line_blame = true
    opts.current_line_blame_opts = {
      delay = 300,
      virt_text_pos = "eol",
      ignore_whitespace = false,
    }
    opts.current_line_blame_formatter = "   <author>, <author_time:%R> · <summary>"

    -- Stay out of jj-mode repos (util.vcs explains why the git view of a
    -- colocated jj repo is wrong); vcsigns covers those buffers instead.
    -- Returning false from on_attach is gitsigns' documented way to decline
    -- a buffer. LazyVim's on_attach (]h/[h and the <leader>gh* hunk maps)
    -- still runs for git-mode buffers.
    local lazyvim_on_attach = opts.on_attach
    opts.on_attach = function(buf)
      if require("util.vcs").mode(buf) == "jj" then
        return false
      end
      if lazyvim_on_attach then
        return lazyvim_on_attach(buf)
      end
    end
  end,
  config = function(_, opts)
    require("gitsigns").setup(opts)

    -- A repo flipped mode (:Vcs, or converted to/from jj): (de)attach its
    -- open buffers now rather than on their next reload.
    vim.api.nvim_create_autocmd("User", {
      pattern = "VcsModeChanged",
      group = vim.api.nvim_create_augroup("gitsigns.vcs_mode", { clear = true }),
      callback = function(ev)
        local gs = require("gitsigns")
        for _, buf in ipairs(require("util.vcs").bufs_in(ev.data.root)) do
          if ev.data.mode == "jj" then
            gs.detach(buf)
            drop_hunk_maps(buf)
          else
            gs.attach(buf)
          end
        end
      end,
    })
  end,
}
