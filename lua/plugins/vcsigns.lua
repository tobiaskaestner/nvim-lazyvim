-- Gutter signs for jj-mode repos (gitsigns covers git-mode ones; see
-- util/vcs.lua for the split). vcsigns asks jj for file contents with
-- --ignore-working-copy, so it never snapshots or races a jj command you run
-- yourself, and it works without a colocated .git too.
--
-- Diff base: target_commit = 0 means "the changes in @", i.e. what `jj diff`
-- shows. It is merge-aware, so with @ on top of (or being) a megamerge it
-- shows only your own edits, not the merged PR branches.
--
-- Hunk keys mirror LazyVim's gitsigns ones: ]h [h ]H [H and the ih text
-- object, with the actions under <leader>jh instead of <leader>gh. They are
-- buffer-local and tagged "(jj)" so the gitsigns side can tell them apart
-- when a repo flips mode.

local function act(name, opts)
  return function()
    require("vcsigns.actions")[name](opts and opts() or { bufnr = vim.api.nvim_get_current_buf() })
  end
end

local function set_maps(buf)
  local function map(mode, lhs, rhs, desc)
    vim.keymap.set(mode, lhs, rhs, { buffer = buf, silent = true, desc = desc .. " (jj)" })
  end
  local function count(n)
    return function()
      return { bufnr = buf, count = n or vim.v.count1 }
    end
  end
  -- stylua: ignore start
  map("n", "]h", function() if vim.wo.diff then vim.cmd.normal({ "]c", bang = true }) else act("hunk_next", count())() end end, "Next Hunk")
  map("n", "[h", function() if vim.wo.diff then vim.cmd.normal({ "[c", bang = true }) else act("hunk_prev", count())() end end, "Prev Hunk")
  map("n", "]H", act("hunk_next", count(9999)), "Last Hunk")
  map("n", "[H", act("hunk_prev", count(9999)), "First Hunk")
  map({ "o", "x" }, "ih", function() require("vcsigns.textobj").select_hunk(buf) end, "Select Hunk")
  map({ "n", "x" }, "<leader>jhr", function()
    -- In visual mode, reset every hunk the selection touches.
    local range = vim.fn.mode():find("[vV\22]") and { vim.fn.line("v"), vim.fn.line(".") } or nil
    require("vcsigns.actions").hunk_undo({ bufnr = buf, range = range })
  end, "Reset Hunk")
  map("n", "<leader>jhp", act("toggle_hunk_diff"), "Toggle Inline Hunk Diffs")
  map("n", "<leader>jhf", act("toggle_fold"), "Fold Unchanged Lines")
  map("n", "<leader>jhd", act("diffview"), "Diff This (side by side)")
  map("n", "<leader>jho", act("target_older_commit", count()), "Diff Base: Older")
  map("n", "<leader>jhn", act("target_newer_commit", count()), "Diff Base: Newer")
  map("n", "<leader>jhb", function()
    vim.ui.input({ prompt = "Diff base revset (empty = changes in @): " }, function(revset)
      if revset then
        require("vcsigns.actions").target_revset({ bufnr = buf, revset = revset ~= "" and revset or nil })
      end
    end)
  end, "Diff Base: Revset")
  -- stylua: ignore end
end

local function clear_maps(buf)
  for _, mode in ipairs({ "n", "x", "o" }) do
    for _, map in ipairs(vim.api.nvim_buf_get_keymap(buf, mode)) do
      if (map.desc or ""):find("(jj)", 1, true) then
        pcall(vim.keymap.del, mode, map.lhs, { buffer = buf })
      end
    end
  end
end

local function start(buf)
  require("vcsigns.actions").start_if_needed({ bufnr = buf })
  set_maps(buf)
end

local function stop(buf)
  require("vcsigns.actions").stop({ bufnr = buf })
  clear_maps(buf)
end

return {
  "algmyr/vcsigns.nvim",
  dependencies = { "algmyr/vclib.nvim", "lewis6991/async.nvim" },
  event = "LazyFile",
  keys = {
    -- The <leader>j group header itself is in plugins/jj.lua.
    { "<leader>jh", "", desc = "+hunks" },
  },
  opts = {
    -- We decide which buffers get signs (jj-mode ones), not vcsigns.
    auto_enable = false,
    target_commit = 0,
    -- Same glyphs as LazyVim's gitsigns, so the gutter looks alike in both
    -- modes.
    signs = { text = { add = "▎", change = "▎" } },
  },
  config = function(_, opts)
    require("vcsigns").setup(opts)
    local vcs = require("util.vcs")
    local group = vim.api.nvim_create_augroup("vcsigns.vcs_mode", { clear = true })

    -- Same deferral vcsigns' own auto_enable uses: buftype is not final at
    -- BufEnter yet (neovim#29419).
    local function maybe_start(buf)
      vim.defer_fn(function()
        if vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].buftype == "" and vcs.mode(buf) == "jj" then
          start(buf)
        end
      end, 100)
    end

    vim.api.nvim_create_autocmd("BufEnter", {
      group = group,
      callback = function(ev)
        maybe_start(ev.buf)
      end,
    })
    -- Buffers opened before this plugin loaded (LazyFile fires on the first
    -- file, after its BufEnter).
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_loaded(buf) then
        maybe_start(buf)
      end
    end

    vim.api.nvim_create_autocmd("User", {
      pattern = "VcsModeChanged",
      group = group,
      callback = function(ev)
        -- Scheduled so gitsigns' handler has run: in a flip to git, LazyVim's
        -- on_attach must not be overwritten by stale vcsigns maps, and in a
        -- flip to jj our maps must land after gitsigns dropped its own.
        vim.schedule(function()
          for _, buf in ipairs(vcs.bufs_in(ev.data.root)) do
            if ev.data.mode == "jj" then
              start(buf)
            else
              stop(buf)
            end
          end
        end)
      end,
    })
  end,
}
