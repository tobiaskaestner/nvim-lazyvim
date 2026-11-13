return {
  "willothy/flatten.nvim",
  lazy = false,
  priority = 1001,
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
    },
}
