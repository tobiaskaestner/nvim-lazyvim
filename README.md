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
| [`vcs.lua`](lua/util/vcs.lua) | Per-repo VCS mode (`jj` or `git`), the `:Vcs` command, the `VcsModeChanged` event and the `git_only()` keymap guard — see below. |
| [`jj.lua`](lua/util/jj.lua) | Read-only jj queries for the UI (the statusline's `@` summary, refreshed by watching jj's op heads instead of polling; `is_merge`), and `lcd_root()` for jj.nvim, which only knows cwd. Its op-heads watcher also fires `User JjOpChanged`. Also `term()` / `prompt()`: a jj command in a float that stays open after jj exits, run directly or from a pre-filled prompt. |
| [`jj/revsets.lua`](lua/util/jj/revsets.lua) | The revset library: list, check and save jj's `revset-aliases`, and the picker on top. |
| [`jj/bookmarks.lua`](lua/util/jj/bookmarks.lua) | Bookmarks grouped by name with their remotes' sync state; the bookmark filter (include / exclude marks per repo, and the revsets they make) and the local-vs-remote view. |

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

## jj and git side by side

Repos move to [jj](https://jj-vcs.github.io/jj/) one at a time, so one west
workspace — and one nvim session — mixes jj repos and git repos. There is no
editor-wide mode: each repo has its own, and a buffer follows its repo.

| Repo | Mode |
|---|---|
| has `.jj` (colocated or not) | `jj` |
| anything else | `git` |

Git tools have to step aside in a jj repo even when it is colocated, because
they show a wrong picture there. git sees `HEAD` detached at `@`'s *first*
parent. With `@` on a megamerge, every other PR branch then looks like staged
changes, so gitsigns, diffview and lazygit report changes that jj says don't
exist.

`:Vcs` shows the mode of the buffer's repo. `:Vcs git` / `:Vcs jj` force one
for this session, and `:Vcs auto` goes back to detection. A repo that gains or
loses `.jj` outside nvim (`jj git init --colocate` in a shell) is picked up on
`FocusGained`.

What changes with the mode:

| | git mode | jj mode |
|---|---|---|
| Gutter signs | gitsigns | [vcsigns](https://github.com/algmyr/vcsigns.nvim), the changes in `@` (what `jj diff` shows; merge-aware) |
| Hunk keys | `]h` `[h` `]H` `[H` `ih`, actions under `<leader>gh` | same motions, actions under `<leader>jh` |
| Statusline | branch + diff counts | `@`'s change id, bookmarks, conflict / empty / undescribed state |
| Diffview | git adapter | jj adapter |
| `<leader>g` | everything | refuses with a hint (`<leader>j` or `:Vcs git`) |
| `<leader>j` | refuses with a hint | everything |

Only the GitHub keys under `<leader>g` (`gB` `gY` `gi` `gI` `gp` `gP`) and
`<leader>gx` work in both modes: they never read the local history.

lazy.nvim can't unload a plugin, so a flip is handled by the plugins'
consumers: each asks `util.vcs.mode()` when it attaches to a buffer and
listens for the `User VcsModeChanged` event (`data = { root, mode }`) to
attach or detach when a repo flips.

Background queries (statusline, gutter signs) never snapshot the working
copy: they run with `--ignore-working-copy`, so they can't race a jj command
you run yourself or fill the op log. Freshness comes from a watcher on
`.jj/repo/op_heads/heads`, which every jj operation rewrites, wherever it was
run. Keys you press (jj.nvim, jjui) run plain jj and do snapshot, like jj in
a shell.

### Viewing jj history

- **diffview** is [diffview-plus](https://github.com/dlyongemallo/diffview-plus.nvim),
  a maintained fork of diffview.nvim (same commands and `diffview` module)
  with a jj adapter. In a colocated repo both adapters would match, and the
  fork's own `preferred_adapter` is one global choice. So
  [`plugins/diffview.lua`](lua/plugins/diffview.lua) pins the adapter to the
  repo's mode on every call, including a typed `:DiffviewOpen`.
- **A merge can't be shown in diffview.** diffview compares two trees, so it
  can only show a merge against *one* parent, which with `@` on the megamerge
  shows every other PR's changes as if they were `@`'s. `<leader>jm` on a
  merge `@`, and `<S-d>` on a merge in the jj.nvim log, show jj's own
  merge-aware `jj diff` instead (a float).
- **[jj.nvim](https://github.com/NicolasGB/jj.nvim) only knows cwd.** In a
  west workspace that is usually the topdir, which is no repo. Its keys
  therefore `:lcd` the current window to the buffer's repo first, the same as
  `<leader>cd`, and the lcd stays. It has to: its log and status windows split
  off that window and inherit the lcd, and they resolve the paths jj prints
  against the cwd at the moment you press a key in them. A `:J …` typed by hand
  runs wherever the window's cwd points.
- **The jj.nvim log follows the repo.** jj.nvim re-renders its log only after
  its own actions. Here, a log visible in the current tab also re-renders
  (same revset, focus stays where it was) after any other jj operation on
  its repo: a split from `<leader>je`, jjui, a shell. It uses the same
  op-heads watcher as the statusline. Pure working-copy snapshots don't
  count, because `jj log` makes one itself.
- **jjui** runs in a snacks float with the repo as cwd. An editor that jjui
  starts opens in this nvim (below), with the float hidden meanwhile.

### Revset library

Named revsets are jj's own `revset-aliases`, so the shell, jjui and nvim
share them. Wherever nvim asks for a revset (`<leader>jL`, `<C-r>` in the
jj.nvim log, `<leader>jr`), a picker lists them instead of a bare prompt:
your user aliases first, then repo ones (such as `trunk()`), then jj's
built-ins. The preview runs `jj log` on the alias.

| Key in the picker | Action |
|---|---|
| `<CR>` | Use the alias (asks for each parameter of e.g. `landed(n)`); with nothing matching, the typed text as a revset |
| `<S-CR>` | Use the typed text as a revset, even if aliases match |
| `<C-o>` | New alias, its body seeded with the typed text |
| `<C-e>` / `<C-x>` | Edit (and rename) / delete an alias |
| `<C-y>` | Yank the alias call |

New and edited aliases go to the **user** config (`jj config set --user`,
`~/.config/jj/config.toml` in dotfiles). Editing a built-in one such as
`immutable_heads()` saves a user override, which is how jj means them to be
customized. Repo aliases are read-only here (`jj config edit --repo`). jj
parses an alias body only when it is used, so a save first evaluates the
alias once with every parameter set to `none()`. A syntax error or an
unknown function refuses the save; a bookmark that doesn't exist in this
repo is fine, since the alias may be meant for others.

### Bookmark filter

`<leader>jb`, or `F` in the jj.nvim log, lists every bookmark name (local
and remote, one row per name) for showing some branches only or hiding
some. `<Tab>` cycles a name's mark: `[+]` include, `[-]` exclude, none.
`<CR>` opens the log of the marks; with nothing marked, of the bookmark
under the cursor. `<C-x>` clears all marks, and `<C-o>` applies them and saves
the revset in the [revset library](#revset-library). Marks are kept per
repo for the session, so reopening shows the active filter.

| Marks | Log |
|---|---|
| include B | `trunk() \| B \| trunk()..B`: the branches from where they leave trunk |
| exclude B | the default log (`revsets.log`, or the included set) minus the commits that only B reaches; anything another bookmark or `@` builds on stays, such as a PR stacked below a visible one |

The row shows where the name exists: `local`, then each remote, green when
in sync, yellow when tracked but out of sync (`↑2` commits to push, `↓1`
commits only the remote has), dim when not tracked. A name means its local
and remote bookmarks together, so hiding `foo` hides `foo@origin` too.

### Local vs remote bookmarks

`<leader>jB` lists the bookmark names by sync state, the ones needing
attention first. The state is part of the searchable text, so typing `ahead`
lists only those. The preview shows the local and remote targets from where
they leave trunk, and from where they part.

| State | Meaning |
|---|---|
| `conflict` | the local bookmark points at several commits: both sides moved and a fetch could not merge them |
| `diverged` | local and a tracked remote each have commits the other lacks |
| `behind` | a tracked remote has commits the local bookmark lacks |
| `ahead` | the local bookmark has commits to push |
| `deleted` | deleted locally but still tracked: a push deletes it on the remote |
| `untracked` | local, and on remotes under the same name, none of them tracked |
| `local` | tracks no remote: never pushed |
| `remote` | only on a remote, not tracked |
| `synced` | in sync with every tracked remote |

`jj git fetch` moves a tracked local bookmark along with its remote, so
`behind` and `diverged` are rare. They mean the local bookmark was moved
backwards or sideways.

`<CR>` opens that comparison in the log. The other keys don't run anything
yet: they put a jj command into a prompt, so you see it and can change it.
`<CR>` in the prompt runs it in a float.

| Key | Prompt |
|---|---|
| `<C-p>` | `git push --remote R -b NAME`; R is the tracked remote that differs, and no `--remote` (git.push) when none is tracked |
| `<C-t>` | `bookmark track NAME@R` for the first untracked remote; if that remote's commit differs from the local one, jj merges the two, possibly into a conflict |
| `<C-r>` | `bookmark set NAME -r NAME@R`, to the remote with commits the local lacks; `--allow-backwards` when that drops local commits |
| `<C-f>` | `git fetch` |

### Commit messages open here (flatten)

`jj describe`, `jj split` or `git commit` run from a terminal inside nvim (a
`:terminal`, a snacks float, jjui) open the message in **this** session, and
the command waits until you close the buffer. A floating terminal hides while
you write and comes back afterwards. This works because of
[flatten.nvim](https://github.com/willothy/flatten.nvim) plus `JJ_EDITOR=nvim`,
which is exported to every terminal started from here. jj outside nvim keeps
its own `ui.editor`.

Headless nvims and ones started with `+cmd` / `--cmd` / `-c` are **never**
forwarded. flatten runs a guest's commands on the host, so a scripted
`nvim --headless "+Lazy! install" +qa` started from a terminal in here once
quit the whole session.

### Editing changes: hunks and conflicts

jj starts its own tools for picking hunks and resolving conflicts, and
`~/.config/jj/config.toml` (dotfiles) points both at this config:

| jj setting | Tool | Used by |
|---|---|---|
| `ui.diff-editor = "hunk"` | [hunk.nvim](https://github.com/julienvincent/hunk.nvim) | `split`, `squash -i`, `diffedit`, `commit -i`, `restore -i` |
| `ui.merge-editor = "diffconflicts"` | [jj-diffconflicts](https://github.com/rafikdraoui/jj-diffconflicts) | `resolve` |

Each runs as a **nested** nvim (`NVIM_APPNAME=nvim-lazyvim`, `NVIM_TOOL` set)
in whatever terminal jj runs in: a shell, jjui, or the `<leader>je` float.
It can't open in this session: both tools end with `:qa` (accept) or `:cq`
(abort), and jj waits for the process to exit. flatten leaves them alone
because they start with `-c`. With `NVIM_TOOL` set, persistence is off, so a
tool instance never overwrites a session.

- **hunk**: a file tree plus a side-by-side diff. `a` toggles a line (a file,
  in the tree), `A` a hunk, `<leader><CR>` accepts, `q` aborts, `g?` lists
  the keys. Selected = what goes into the *first* change of a split, or what
  moves with `squash -i`.
- **diffconflicts**: a two-way diff of the conflict, plus a history tab with
  the base. Edit the left side, then `:w` and `:qa`; `:cq` aborts. It needs
  jj's default `diff` conflict-marker style.

`jj split` then asks for both descriptions in one buffer, here in this nvim
(flatten). Keep the `JJ: describe …` header lines, or jj rejects it.

A jj conflict is committed, so it can also be resolved **in place**: edit the
conflicted file in the working copy, remove the markers, and the next
snapshot sees it as resolved. [vcmarkers](https://github.com/algmyr/vcmarkers.nvim)
highlights the markers (jj and git styles) in any buffer that has some, and
the marker keys below exist only there.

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

All of these refuse in a jj-mode repo (see above).

### jj — `<leader>j`

All of these refuse in a git-mode repo, the mirror of `<leader>g`. Like the
git keys, they act on the buffer's repo, not on cwd.

| Key | Action |
|---|---|
| `<leader>jj` | [jjui](https://github.com/idursun/jjui) in a float, one per repo; toggling keeps its state |
| `<leader>jl` / `<leader>jL` | jj.nvim log / log of a revset from the [revset library](#revset-library) (`<C-r>` in the log changes it the same way) |
| `<leader>jb` | Log through the [bookmark filter](#bookmark-filter) (`F` in the log) |
| `<leader>jB` | [Local vs remote bookmarks](#local-vs-remote-bookmarks): push, track, reset, fetch |
| `<leader>js` / `<leader>jS` | Changed files: picker with diff preview / status buffer |
| `<leader>jd` `<leader>jn` | Describe `@` / new change on `@` |
| `<leader>jm` | Diffview: the changes in `@` (a merge `@` shows `jj diff` instead, see below) |
| `<leader>jc` | Diffview: revisions (`rev` = vs working copy, `a..b`, `a...b` = what `b` adds), seeded with `trunk()...@` |
| `<leader>jf` `<leader>jH` `<leader>jr` | Diffview history: this file / repo (jj's default log revset) / a revset from the library |
| `<leader>jx` | Close diffview |
| `<leader>jes` / `<leader>jeS` | Split `@` (hunk) / `jj split …` prompt, pre-filled `-r @` (add `-B <rev>` etc.) |
| `<leader>jeq` / `<leader>jeQ` | Squash parts of `@` into its parent / `jj squash -i …` prompt (`--from`/`--into`) |
| `<leader>jed` | Diffedit `@` |
| `<leader>jer` / `<leader>jeR` | Resolve the conflicts in `@` (diffconflicts, file by file) / list them |
| `<leader>j:` | Any jj command |

The `<leader>je` keys and `<leader>j:` run jj in a float, with the buffer's
repo as cwd. The float stays open after jj exits, so you can read what it
did, and any key closes it. Prompt input goes through `sh`, so quote revsets
the way you would in a shell (`'trunk()..@'`).

In the jj.nvim log, `<S-d>` diffs the revision under the cursor and `<S-h>`
(visual) opens the history of the selected range, both in diffview. The
other log keys (`e` edit, `d` describe, `r` rebase, `s` squash, `b` bookmark,
`p` push, …) are jj.nvim's defaults; `g?` lists them.

Hunk keys exist only in jj-mode buffers.

| Key | Action |
|---|---|
| `]h` `[h` `]H` `[H` / `ih` | Next / prev / last / first hunk, hunk text object |
| `<leader>jhr` | Reset hunk (in visual mode: every hunk the selection touches) |
| `<leader>jhp` `<leader>jhf` | Toggle inline hunk diffs / fold unchanged lines |
| `<leader>jhd` | Diff this file against the diff base, side by side |
| `<leader>jho` `<leader>jhn` `<leader>jhb` | Diff base: older / newer / any revset (empty = the changes in `@`) |

Conflict-marker keys exist only in buffers with conflict markers, in jj and
git mode alike.

| Key | Action |
|---|---|
| `]x` `[x` | Next / prev conflict |
| `<leader>ms` / `<leader>mS` | Keep the section under the cursor (its `+` lines) / verbatim, with `-`/`+` |
| `<leader>ma` | Keep all sides (every `+` line) |
| `<leader>mc` | Cycle jj's representation (which side is the snapshot, which the diff) |
| `<leader>mf` | Fold everything but the conflicts |
| `<leader>md` | diffconflicts' two-way diff in a new tab: edit the left side, `:w`, `:tabclose` (`u` undoes) |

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
