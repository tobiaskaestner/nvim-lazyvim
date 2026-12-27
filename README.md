# nvim-lazyvim

A [LazyVim](https://github.com/LazyVim/LazyVim) configuration for working in
[west](https://docs.zephyrproject.org/latest/develop/west/index.html)
workspaces — Zephyr-style multi-repo trees with C/C++ and Python side by side.

Run it without disturbing another config:

```sh
NVIM_APPNAME=nvim-lazyvim nvim
```

## Profiles and syncing between machines

Each profile is a config folder with its own plugins and state, picked with
`NVIM_APPNAME`. All of them are worktrees of this one repo, one branch each:

| Folder in `~/.config` | Branch | What it is |
|---|---|---|
| `nvim-lazyvim` | `main` | daily config |
| `nvim-lazyvim-jj` | `profile/jj` | jj integration |
| `nvim-lazyvim-jiejie` | `profile/jiejie` | jiejie.nvim trial, on top of the jj work |

### Set up a machine (plain git)

```sh
git clone git@github.com:tobiaskaestner/nvim-lazyvim.git ~/.config/nvim-lazyvim
cd ~/.config/nvim-lazyvim
git worktree add ../nvim-lazyvim-jj profile/jj
git worktree add ../nvim-lazyvim-jiejie profile/jiejie
```

To update, run `git pull` in each folder. After setup and after every update,
run `:Lazy restore` in that profile to install the versions in its
`lazy-lock.json`.

### Work on a profile with jj

In a jj workspace git always reports a detached HEAD; that is normal. But
bookmarks (git's branches) do not follow new commits, so move the bookmark
before pushing. In the profile's folder, here for `profile/jj`:

```sh
# publish
jj commit -m "..."
jj bookmark move profile/jj --to @-
jj git push -b profile/jj

# get changes from another machine (with no local changes)
jj git fetch
jj new profile/jj
```

### Bring changes from `main` into the profiles

The profile branches do not pick up `main` by themselves. They share a stack
of commits, so one rebase moves both:

```sh
jj rebase -b profile/jj -o main
jj git push -b profile/jj -b profile/jiejie
```

If `lazy-lock.json` conflicts, resolve it before pushing. The rebase rewrites
history, so `git pull` will not work on the other machines. There, in each
profile's folder (this discards local changes and unpushed commits):

```sh
git fetch
git reset --hard '@{upstream}'
```

## The premise: cwd is the wrong root

Almost everything custom here follows from one fact about the west layout:

```
/wrk/z/ws-up/          ← west topdir: holds .west/ and .venv/, NOT a git repo
├── .west/
├── .venv/             ← the workspace virtualenv
├── zephyr/            ← a git repo
├── modules/…          ← more git repos
└── btr-shields/       ← a git repo (where you actually edit)
```

nvim usually gets launched from the topdir, so `cwd` is a directory that is not
a git repo at all. LazyVim's `<leader>g*` keymaps root themselves at
`LazyVim.root.git()`, which resolves through `root_spec`
([`lua/config/options.lua`](lua/config/options.lua)) — and that puts `.west`
first, so they silently resolved to the *wrong* (non-)repo instead of erroring.
The same one-level-off mismatch broke venv discovery for `nvim-dap-python` and
`neotest-python`.

So the config carries two root resolvers, and the custom keymaps come in pairs
scoped to one or the other:

| Resolver | Meaning |
|---|---|
| `util.git.buf_root()` | The git repo the **current buffer's file** lives in, independent of cwd. Falls back to the most recently used real-file buffer before ever falling back to cwd. |
| `util.git.west_root()` | The workspace topdir (the directory containing `.west`). |

Lowercase key = repo scope, uppercase = workspace scope: `<leader>fs` greps the
repo, `<leader>fS` greps the whole workspace.

## Layout

```
lua/
├── config/           LazyVim's own hooks
│   ├── lazy.lua      bootstrap
│   ├── options.lua   root_spec, guicursor, explorer choice
│   ├── autocmds.lua  filetype tweaks
│   └── keymaps.lua   EDITOR-GLOBAL maps only (see convention below)
├── plugins/          one file per plugin or concern; lazy.nvim imports all
└── util/             the actual code, plugin-independent
```

### `lua/util/`

| Module | What it is |
|---|---|
| [`git.lua`](lua/util/git.lua) | Root resolution (`buf_root`, `west_root`, `cflag`), the workspace interpreter (`west_python`), and GitHub slug resolution for octo (`gh_repo`, memoized — it shells out to `gh`). |
| [`text.lua`](lua/util/text.lua) | `selection_or_cword()` — seed a search from the visual selection or the word under the cursor. |
| [`neotree_grep.lua`](lua/util/neotree_grep.lua) | A custom neo-tree **source**: ripgrep results rendered as a folder tree, with each matching line nested under its file. Streams results in from a background `rg` with a spinner, a result cap and cancellation. |
| [`neotree_collapse_search.lua`](lua/util/neotree_collapse_search.lua) | Makes neo-tree's `/` search collapse folders that contain no further match, instead of fully expanding every matched directory's subtree. |
| [`gitfile.lua`](lua/util/gitfile.lua) | Browse a ref or a file's history and open that version in a read-only buffer, with live `git show` previews. |
| [`theme.lua`](lua/util/theme.lua) | Follows the system-wide catppuccin flavor — see below. |

The two neo-tree modules are the dense ones. Both carry long header comments
explaining *why* neo-tree needs the help — read those before changing them; the
non-obvious behaviour they work around is not discoverable from the plugin's
docs.

## Theme: follows kitty and tmux

`~/.config/current-theme` holds one word, `mocha` or `latte`. The `theme` shell
function (`~/.config/zsh/conf.d/05-functions.zsh`) writes it and reloads kitty
and tmux; nvim is simply a third reader of the same file.

```sh
theme toggle     # or: theme light / theme dark
```

Every running nvim retints immediately — no restart, no per-instance setup.
[`util/theme.lua`](lua/util/theme.lua) picks the colorscheme at startup and
watches the file (a debounced, non-recursive `fs_event` on `~/.config`), with
`FocusGained`/`VimResume` as a safety net for switches that happen while nvim is
suspended. An empty or unrecognised file leaves the current theme alone, so the
truncate window of `echo > file` can't cause a flash of the wrong colors.

`:Theme` re-reads the file and reapplies, if a switch is ever missed.

The shell function stays the **only writer**. Having nvim write the file too
would leave kitty and tmux stale, since switching properly means reloading them
as well; the clean way to make the switch available from inside nvim would be to
lift `theme()` into a standalone `~/.local/bin/theme` script that both the shell
and nvim call.

## Custom keymaps

Everything LazyVim already binds still applies. These are the additions and
overrides.

### Git — buffer's repo, not cwd

| Key | Action |
|---|---|
| `<leader>gg` | Lazygit |
| `<leader>gl` `<leader>gs` `<leader>gD` `<leader>gF` | Log / status / diff hunks / file history (snacks pickers) |
| `<leader>gm` `<leader>gS` | Diffview: worktree / staged |
| `<leader>gh` `<leader>gH` | Diffview file history / branch history |
| `<leader>gc` `<leader>gr` | Pick a branch → diff against it / commit range against it |
| `<leader>gx` | Close diffview |
| `<leader>gvr` `<leader>gvh` | View a file at a ref / from history, read-only |
| `<leader>ub` | Toggle inline blame |

### Explore & search

| Key | Action |
|---|---|
| `<leader>fs` / `<leader>fS` | Grep tree — repo / workspace |
| `<leader>rs` / `<leader>rS` | grug-far search & replace — repo / workspace |
| `<leader>fw` | Explorer at workspace root |
| `<leader>bE` / `<leader>bW` | Buffer explorer — repo / workspace |
| `<leader>fC` | Open this config in a new tab |
| `<leader>fP` | Show + copy the buffer's full path (wrapped to fit the notifier) |
| `<leader>cd` | `lcd` to the buffer's git root |

Inside the grep tree: `S` new search, `<C-c>` stop the running search (keeping
results), `<bs>` up, `.` set root, `W` toggle width.

### Debug

| Key | Action |
|---|---|
| `<leader>du` | Dap UI — opens in its own tab, reused by subprocess child sessions |
| `<leader>dS` `<leader>dR` | Switch session (flattened parent/child tree) / refresh UI |
| `<leader>df` | Re-centre on the current stack frame |
| `<leader>dPt` `<leader>dPc` | Debug test method / class (`justMyCode=false`) |

### GitHub (octo) — `<leader>o`

`op` list PRs · `oo` search PRs · `oi` list issues · `or`/`oR` start/resume
review · `os` submit · `oc` comment. All resolve the repo from the current
buffer via `util.git.gh_repo()`, so open a file in the target repo first.

### Windows

`<C-h/j/k/l>` move between nvim windows and fall through to the surrounding
**tmux** pane at the edge. `<C-w>z` maximise, `<C-w>=` equalise (focus.nvim).

### Shadowed LazyVim defaults

Two custom maps deliberately take keys LazyVim uses. Both are marked with a
`NOTE:` at the definition:

- `<leader>cd` — was *Line Diagnostics*
- `<leader>ub` — was *Dark Background* toggle

## Conventions

- **Keymaps live with their plugin.** `lua/config/keymaps.lua` holds only maps
  that belong to no plugin (tmux window nav, path display). Everything else goes
  in that plugin's spec under `keys`, so pressing the key is what loads the
  plugin. For a which-key group header, add an entry with an empty rhs and a
  `desc` (`{ "<leader>gv", "", desc = "+view read-only" }`).
- **Comments say why, not what.** This config leans on a lot of plugin
  behaviour that is surprising and undocumented upstream. Where something looks
  redundant it usually isn't — the reasoning is in the comment above it.
- **No hardcoded ignore lists.** The grep source deliberately has none; drop a
  `.ignore` at the west root to prune `build/`, `twister-out*/`, `zephyr-sdk-*/`
  and the like. ripgrep honours `.ignore` even outside a git repo.
- **Formatting:** stylua, 2-space indent, 120 columns
  ([`stylua.toml`](stylua.toml)).

Enabled LazyVim extras are tracked in [`lazyvim.json`](lazyvim.json).
