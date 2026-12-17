# AGENTS.md

Guidance for AI agents working in this repository.

## Repo layout (chezmoi dotfiles)

This is a [chezmoi](https://www.chezmoi.io/) dotfiles repo. Edit files **here**
(the source), never in the deployed paths — `chezmoi apply` overwrites those.

| Repo path                          | Deploys to        |
| ---------------------------------- | ----------------- |
| `private_dot_config/nvim/`         | `~/.config/nvim/` |
| `private_dot_config/tmux/`         | `~/.config/tmux/` |
| `private_dot_config/private_fish/` | `~/.config/fish/` |
| `.githooks/`                       | not deployed — secret-scanning git hooks (`git config core.hooksPath .githooks`) |
| `AGENTS.md`                        | not deployed (`.chezmoiignore`) |

Changes are not live in Neovim until deployed: `chezmoi apply ~/.config/nvim`.
To test without deploying, prepend the source dir to the runtimepath, e.g.
`nvim --headless --clean -l test.lua` with
`vim.opt.rtp:prepend(vim.fn.getcwd() .. "/private_dot_config/nvim")`.
Headless has no UI, so `screenrow()`/`screencol()` don't track the cursor — stub them.

Neovim is **0.12.6**. The config uses the native `vim.lsp.config()` /
`vim.lsp.enable()` LSP API — not the legacy `lspconfig[server].setup()`.
Plugins are managed by lazy.nvim (`lua/plugins/*.lua`, one spec per file).

## Git floating panel ("git-widget")

`private_dot_config/nvim/lua/git-widget/` — a plain local module (not a
lazy.nvim spec), set up in `init.lua`. No plugin dependencies; runs `git`
asynchronously via `vim.system`.

- `init.lua` — config, state, rendering, layout, modes, keymaps, `setup()`.
- `git.lua` — `run`/`out`/`run_sync`, `repo()`, porcelain `-z` status and log parsers.
- `actions.lua` — what the action-mode keys do (stage, commit editor, soft reset, open).

User-facing behaviour (modes, keys, commit/undo semantics, config) is
documented in `private_dot_config/nvim/doc/git-widget.txt` (`:help
git-widget`). **Update it when you change behaviour, keys or config.**
`setup()` regenerates `doc/tags` when the help file is newer; `doc/tags` is
generated in the deployed dir and is not tracked here.

Implementation notes:

- Passive mode is unfocusable; action mode (`M.focus()`) makes the float
  focusable and disables dodging. Each `render()` pushes the full window
  config via `layout()`.
- Git runs in `state.root` in action mode, captured on entry, because the
  widget buffer has no path. Passive mode follows the current buffer.
- Leaving the window any other way (`WinLeave`) returns to passive mode;
  `WinClosed` clears `state.win`/`state.buf`.
- `state.items` maps buffer lines to `{ kind = "file"|"commit", ... }` for the
  key handlers.

**Dodging:** when the cursor comes within `margin` cells of the *home* corner
(`config.anchor`) the widget moves to `config.dodge_anchor`, and goes back when
the home corner is clear. If the cursor is near both corners it stays put.
Bounds include the border; `screenrow()`/`screencol()` are 1-based while float
`row`/`col` are 0-based.

### Gotchas (verified on 0.12.6 — do not regress)

- **`vim.system` callbacks run in a fast-event context**: most `nvim_*` API
  calls raise `E5560`. `git.run()` wraps its callback in `vim.schedule()`.
  `vim.fn.timer_start` and `vim.defer_fn` callbacks are safe; raw
  `vim.uv.new_timer()` callbacks are fast and need `vim.schedule` too.
- **Don't `vim.trim()` porcelain output**: `git status --porcelain` lines start
  with a meaningful space (`" M"` = unstaged). Strip trailing whitespace only.
- **`nvim_win_set_config` needs `relative` (plus `row`/`col`) when changing a
  float's position/size/anchor**, else `Required 'relative' when reconfiguring
  floating window`. Title-only updates don't.

## LSP config

- `lua/lsp/init.lua`: `M.servers` list + `setup()` — sets capabilities via
  `vim.lsp.config("*", …)` and calls `vim.lsp.enable()` per server. Mason
  (`lua/plugins/mason.lua`) installs that same list.
- Per-server overrides: `lua/lsp/servers/<name>.lua`, registered in
  `lua/lsp/servers/init.lua`.
- nvim-lspconfig supplies server defaults through its `lsp/` dir; no
  `require("lspconfig")` needed.
- **Caveat:** mason-lspconfig's `automatic_enable` defaults to `true`, so *any*
  Mason-installed server is enabled, not only those in `M.servers`.
- **hh200** (`lua/hh200/`, `ftdetect/`, `ftplugin/`, `syntax/`) is a separate,
  dependency-free LSP client for the hh200 language, started from its ftplugin
  — it is not in `M.servers`.
