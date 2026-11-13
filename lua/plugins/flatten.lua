-- `nvim <file>` typed in a terminal inside this nvim opens the file here
-- instead of starting a nested nvim. The point is `jj describe` / `jj split`
-- / `git commit` run from a :terminal, a snacks float or jjui: the message
-- opens in this session and the command waits until the buffer is closed.
--
-- Loaded eagerly (lazy = false) with a high priority: a nested nvim must
-- hand over its files before anything else in its startup touches them.

-- Whether a nested nvim may hand itself over to this one. flatten runs a
-- guest's +cmd / --cmd commands on the *host*: a scripted
-- `nvim --headless "+Lazy! install" +qa` started from a terminal in here
-- once quit this whole session that way. So only plain, interactive
-- `nvim [files]` calls (what git and jj make) are forwarded; anything
-- headless, in ex mode or carrying commands runs as its own nvim.
local function may_forward()
  for _, arg in ipairs(vim.v.argv) do
    if arg == "--headless" or arg == "-es" or arg == "-Es" or arg == "--cmd" or arg == "-c" or arg:sub(1, 1) == "+" then
      return false
    end
  end
  return true
end

-- The floating snacks terminal (jjui, lazygit, a Snacks.terminal) the guest
-- was started from, hidden while a blocking buffer (commit / description) is
-- open and shown again afterwards, so the message isn't edited underneath the
-- float and you land back in the tool once it's written.
local hidden_term ---@type snacks.win?

return {
  "willothy/flatten.nvim",
  lazy = false,
  priority = 1001,
  init = function()
    -- jj's ui.editor is "vim" (~/.config/jj/config.toml), which outside zsh's
    -- alias is the real /usr/bin/vim. JJ_EDITOR beats ui.editor; terminals
    -- started from here inherit it (and NVIM_APPNAME), so jj in them starts
    -- this config's nvim, and flatten forwards it here. jj outside nvim is
    -- unaffected.
    vim.env.JJ_EDITOR = "nvim"
  end,
  opts = {
    -- A bare `nvim` in a terminal in here opens a nested session, rather
    -- than flatten's default of handing over nothing and exiting.
    nest_if_no_args = true,
    window = {
      -- First normal (non-float, non-terminal) window, or a split if there
      -- is none: never replaces the terminal the guest was started from.
      open = "smart",
    },
    block_for = {
      gitcommit = true,
      gitrebase = true,
      jjdescription = true,
    },
    hooks = {
      -- Runs on the guest at startup; nil = no host, so the guest stays a
      -- normal nvim.
      pipe_path = function()
        return may_forward() and vim.env.NVIM or nil
      end,
      pre_open = function()
        hidden_term = nil
        if not Snacks then
          return
        end
        local cur = vim.api.nvim_get_current_win()
        for _, term in ipairs(Snacks.terminal.list()) do
          if term.win == cur and term:is_floating() then
            hidden_term = term
            term:hide()
            return
          end
        end
      end,
      post_open = function(ctx)
        -- A non-blocking open (`nvim foo.c` from the float) stays in front;
        -- the terminal remains hidden until toggled.
        if not ctx.is_blocking then
          hidden_term = nil
        end
      end,
      block_end = function()
        local term = hidden_term
        hidden_term = nil
        if term and term:buf_valid() then
          vim.schedule(function()
            term:show()
            vim.cmd.startinsert()
          end)
        end
      end,
    },
  },
}
