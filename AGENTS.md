# AGENTS.md

Guidance for AI agents working in this repository.

## Repo layout (chezmoi dotfiles)

This is a [chezmoi](https://www.chezmoi.io/) dotfiles repo. Source files use
chezmoi path naming; run `chezmoi apply` to deploy them to the real home paths.

| Repo path                     | Deploys to          |
| ----------------------------- | ------------------- |
| `private_dot_config/nvim/`    | `~/.config/nvim/`   |
| `private_dot_config/tmux/`    | `~/.config/tmux/`   |
| `private_dot_config/private_fish/` | `~/.config/fish/` |

Neovim is **0.12.x**. The config uses the native `vim.lsp.config()` /
`vim.lsp.enable()` LSP API — not the legacy `lspconfig[server].setup()`.

## Git floating panel ("git-widget")

Location: `private_dot_config/nvim/lua/git-widget/init.lua`
(deploys to `~/.config/nvim/lua/git-widget/init.lua`).

A self-contained Lua module (not a lazy.nvim plugin — it lives under `lua/`,
which is always on the runtimepath). Wired up in `private_dot_config/nvim/init.lua`:

```lua
vim.keymap.set("n", "<leader>gw", function() require("git-widget").toggle() end, { desc = "Toggle Git widget" })
require("git-widget").setup()
```

### Behavior

- Small always-on floating window (`relative = "editor"`, `style = "minimal"`,
  `rounded` border), anchored top-right (`NE`).
- Border title = current branch. Body is three lines:
  1. `+staged ~unstaged ?untracked` (parsed from `git status --porcelain=v1`).
  2. Last commit — `hash author subject` (`git log -1`).
  3. Current-line blame — author / abbrev-sha / summary (gitsigns `get_blame_line()`).
- **Dodges the cursor:** on cursor move, if the cursor enters a `margin`-cell
  margin around the widget, it flips `NE` <-> `SW` (`update_anchor()`), then
  returns to the preferred corner when clear.
- Refreshes (debounced) on `CursorMoved`/`CursorMovedI`/`BufEnter`/`BufWritePost`/
  `FocusGained`, plus a background poll timer.

### Structure (single module, table `M`)

Public API: `M.setup(opts)`, `M.toggle()`, `M.close()`.

Internals:
- `config` — user-facing knobs (see below).
- `state` — `win`, `buf`, `anchor`, `branch`, `counts`, `last_commit`, `blame`.
- `git(args, cb)` — async `git` runner via `vim.system`, hands `stdout|nil` to `cb`.
- `refresh()` — fires the three `git` calls + blame; each result calls `render()`.
- `render()` — writes lines into `state.buf`, updates the window title.
- `update_anchor()` — cursor-proximity check + `nvim_win_set_config` to flip corner.
- `open()` / `close()` / `toggle()`.

### Config knobs (defaults)

```lua
anchor = "NE"        -- preferred corner
dodge_anchor = "SW"  -- corner to flip to while the cursor is nearby
margin = 3           -- clearance (rows/cols) before dodging
debounce = 200       -- ms to debounce refreshes on cursor moves
poll_interval = 2000 -- ms between background refreshes
width = 40           -- widget width in columns
border = "rounded"
auto_open = true     -- open on VimEnter
```

### Dependencies

- `lewis6991/gitsigns.nvim` — blame only; `require("gitsigns")` is `pcall`-guarded.
- `git` on PATH.
- No other plugin dependency.

### Gotchas (verified on nvim 0.12.6 — do not regress)

- **`vim.system` callbacks run in a fast-event context.** `nvim_buf_is_valid` /
  `nvim_win_is_valid` raise `E5560 ... must not be called in a fast event context`
  there. So `git()` must `vim.schedule()` its callback before it touches editor
  state. (`vim.schedule`, `vim.defer_fn`, and timer callbacks are *not* fast.)
- **`nvim_win_set_config` requires `relative` when reconfiguring position/size**
  (`row`/`col`/`width`/`height`/`anchor`) of a floating window, else it errors
  `Required 'relative' when reconfiguring floating window`. Title-only updates
  (`{ title = ..., title_pos = ... }`) do **not** need `relative`. Supplying
  `relative` also requires `row`/`col` (or `bufpos`).
- **`CursorMoved`/`CursorMovedI`/`TextChanged` autocmds are NOT a fast context**
  in 0.12.6 (`vim.in_fast_event()` is `false` there, even for real input). So
  `update_anchor()` may call `nvim_win_is_valid`/`nvim_buf_is_valid` directly.

## LSP config (current state)

- Split across `private_dot_config/nvim/lua/plugins/{mason,lsp,cmp}.lua` and
  `private_dot_config/nvim/lua/lsp/`.
- `lua/lsp/init.lua` is the single source of truth for servers:
  `M.servers` list + `setup()`, which sets `vim.lsp.config("*", { capabilities })`
  and `vim.lsp.enable(name)` per server.
- Per-server overrides live in `lua/lsp/servers/<name>.lua`, registered in
  `lua/lsp/servers/init.lua` (currently only `lua_ls`, tuned for Neovim dev).
- nvim-lspconfig ships server defaults in its `lsp/` dir, auto-resolved by
  `vim.lsp.enable()`; no `require("lspconfig")` needed.
