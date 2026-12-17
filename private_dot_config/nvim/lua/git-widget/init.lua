-- ~/.config/nvim/lua/git-widget/init.lua
-- Git widget: a small floating panel with two modes.
--   passive: always-on corner panel (status counts, last commit) that dodges
--            away from the cursor.
--   action:  focused, expanded panel for the status -> add -> commit -> undo
--            loop (file list, recent commits, single-key actions).

local git = require("git-widget.git")

local M = {}

local config = {
  anchor = "NE",        -- preferred corner (top-right)
  dodge_anchor = "SW",  -- corner to flip to while the cursor is nearby
  margin = 3,           -- clearance (rows/cols) before the widget dodges
  debounce = 200,       -- ms to debounce refreshes on cursor moves
  poll_interval = 2000, -- ms between background refreshes (git in a split)
  width = 40,           -- passive width; action mode widens to fit
  recent = 2,           -- commits listed under "Recent" in action mode
  border = "rounded",
  auto_open = true,     -- open automatically on VimEnter
}

local EMPTY = { staged = {}, unstaged = {}, unmerged = {}, untracked = {} }

local state = {
  win = nil,
  buf = nil,
  anchor = nil,
  mode = "passive",   -- "passive" | "action"
  root = nil,         -- repo root/git dir, fixed while in action mode
  gitdir = nil,
  prev_win = nil,     -- window to return to when leaving action mode
  repo = true,        -- false when the last status call failed
  branch = nil,
  ahead = nil,
  sections = EMPTY,
  commits = {},
  items = {},         -- action mode: buffer line -> { kind = "file"|"commit", ... }
  place_cursor = false,
  draft = nil,        -- commit message kept after a failed commit
}

local ns = vim.api.nvim_create_namespace("git-widget")

local SECTIONS = {
  { key = "staged", title = "Staged", hl = "GitWidgetStaged" },
  { key = "unmerged", title = "Unmerged", hl = "GitWidgetUnmerged" },
  { key = "unstaged", title = "Unstaged", hl = "GitWidgetUnstaged" },
  { key = "untracked", title = "Untracked", hl = "GitWidgetUntracked" },
}

local function buf_cwd()
  -- Special buffers (commit editor, terminals, ...) have no useful dir.
  local name = vim.api.nvim_buf_get_name(0)
  if name ~= "" and vim.bo.buftype == "" then
    return vim.fn.fnamemodify(name, ":p:h")
  end
  return state.root or vim.fn.getcwd()
end

-- ---------------------------------------------------------------- rendering

--- Truncate a string to at most `max` display cells, appending an ellipsis.
local function fit(s, max)
  if not s or s == "" then
    return ""
  end
  if vim.fn.strchars(s) <= max then
    return s
  end
  return vim.fn.strcharpart(s, 0, math.max(0, max - 1)) .. "…"
end

local function title()
  local t = state.branch or "git"
  if state.ahead and state.ahead > 0 then
    t = t .. " ↑" .. state.ahead
  end
  return " " .. t .. " "
end

local function passive_lines()
  if not state.repo then
    return { " not a git repo" }, {}
  end
  local s = state.sections
  local lines = {
    string.format(" +%d  ~%d  ?%d", #s.staged, #s.unstaged + #s.unmerged, #s.untracked),
  }
  local c = state.commits[1]
  if c then
    lines[2] = fit(string.format(" %s %s", c.hash, c.subject), config.width)
  else
    lines[2] = " no commits"
  end
  return lines, {}
end

local function action_lines()
  local lines, marks, items = {}, {}, {}
  local function header(t)
    table.insert(lines, " " .. t)
    table.insert(marks, { #lines - 1, 1, #lines[#lines], "GitWidgetHeader" })
  end

  local any = false
  for _, sec in ipairs(SECTIONS) do
    local list = state.sections[sec.key]
    if #list > 0 then
      any = true
      header(sec.title)
      for _, e in ipairs(list) do
        table.insert(lines, "   " .. e.letter .. " " .. e.path)
        table.insert(marks, { #lines - 1, 3, 4, sec.hl })
        items[#lines] = { kind = "file", section = sec.key, path = e.path, orig = e.orig }
      end
    end
  end
  if not any then
    table.insert(lines, " nothing to commit")
    table.insert(marks, { #lines - 1, 1, #lines[#lines], "GitWidgetDim" })
  end

  header("Recent")
  for i, c in ipairs(state.commits) do
    table.insert(lines, "   " .. c.hash .. " " .. c.subject)
    table.insert(marks, { #lines - 1, 3, 3 + #c.hash, "GitWidgetHash" })
    items[#lines] = { kind = "commit", hash = c.hash, index = i }
  end
  if #state.commits == 0 then
    table.insert(lines, "   no commits")
  end
  return lines, marks, items
end

local FOOTER = " s stage  cc commit  ca amend  R undo "

local function window_size()
  local lines = (state.buf and vim.api.nvim_buf_is_valid(state.buf))
      and vim.api.nvim_buf_get_lines(state.buf, 0, -1, false)
    or { "" }
  local width = config.width
  if state.mode == "action" then
    width = math.max(width, vim.fn.strdisplaywidth(FOOTER))
    for _, l in ipairs(lines) do
      width = math.max(width, vim.fn.strdisplaywidth(l) + 1)
    end
    width = math.min(width, vim.o.columns - 4)
  end
  local height = math.max(1, math.min(#lines, vim.o.lines - 4))
  return { width = width, height = height }
end

local function anchor_position(a)
  if a == "SW" then
    return { row = math.max(0, vim.o.lines - 3), col = 0, anchor = "SW" }
  end
  return { row = 0, col = math.max(0, vim.o.columns - 2), anchor = "NE" }
end

--- Push position, size, title and focusability to the window.
local function layout()
  if not state.win or not vim.api.nvim_win_is_valid(state.win) then
    return
  end
  local action = state.mode == "action"
  vim.api.nvim_win_set_config(
    state.win,
    vim.tbl_extend("force", {
      relative = "editor",
      focusable = action,
      title = title(),
      title_pos = "center",
      footer = action and FOOTER or "",
      footer_pos = "center",
    }, anchor_position(state.anchor), window_size())
  )
end

local function render()
  if not state.buf or not vim.api.nvim_buf_is_valid(state.buf) then
    return
  end
  local lines, marks, items
  if state.mode == "action" then
    lines, marks, items = action_lines()
  else
    lines, marks = passive_lines()
    items = {}
  end
  state.items = items

  vim.bo[state.buf].modifiable = true
  vim.api.nvim_buf_set_lines(state.buf, 0, -1, false, lines)
  vim.bo[state.buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(state.buf, ns, 0, -1)
  for _, m in ipairs(marks) do
    vim.api.nvim_buf_set_extmark(state.buf, ns, m[1], m[2], { end_col = m[3], hl_group = m[4] })
  end
  layout()

  -- On entering action mode, start on the first item.
  if state.place_cursor and next(items) then
    state.place_cursor = false
    local first = math.huge
    for l in pairs(items) do
      first = math.min(first, l)
    end
    vim.api.nvim_win_set_cursor(state.win, { first, 0 })
  end
end

local function refresh()
  if not state.buf or not vim.api.nvim_buf_is_valid(state.buf) then
    return
  end
  local o = { cwd = state.mode == "action" and state.root or buf_cwd() }

  git.out({ "branch", "--show-current" }, o, function(b)
    state.branch = b and (b ~= "" and b or "detached") or nil
    render()
  end)
  git.run({ "status", "--porcelain=v1", "-z" }, o, function(res)
    state.repo = res.code == 0
    state.sections = state.repo and git.parse_status(res.stdout) or EMPTY
    render()
  end)
  git.out({ "rev-list", "--count", "@{upstream}..HEAD" }, o, function(n)
    state.ahead = tonumber(n)
    render()
  end)
  git.out({ "log", "-" .. config.recent, "--format=%h%x09%an%x09%s" }, o, function(out)
    state.commits = git.parse_log(out)
    render()
  end)
end

-- ---------------------------------------------------------------- dodging

--- 0-based screen cells covered by a float with config `cfg`, border included.
local function window_bounds(cfg)
  local b = (config.border == "none" or config.border == "") and 0 or 1
  local h, w = cfg.height + 2 * b, cfg.width + 2 * b
  local top = cfg.anchor:find("N") and cfg.row or (cfg.row - h)
  local left = cfg.anchor:find("W") and cfg.col or (cfg.col - w)
  return {
    top = top,
    bottom = top + h - 1,
    left = left,
    right = left + w - 1,
  }
end

local function cursor_near(bounds)
  -- screenrow()/screencol() are 1-based; float bounds are 0-based.
  local r = vim.fn.screenrow() - 1
  local c = vim.fn.screencol() - 1
  return r >= bounds.top - config.margin
    and r <= bounds.bottom + config.margin
    and c >= bounds.left - config.margin
    and c <= bounds.right + config.margin
end

--- Passive mode: flip to the dodge corner while the cursor is near home.
local function update_anchor()
  if state.mode ~= "passive" or not state.win or not vim.api.nvim_win_is_valid(state.win) then
    return
  end
  local size = window_size()
  local function near(a)
    return cursor_near(window_bounds(vim.tbl_extend("force", anchor_position(a), size)))
  end
  -- Prefer the home corner; dodge when the cursor is near it. If the cursor
  -- is near both corners (tiny terminal), stay where we are.
  local target = config.anchor
  if near(config.anchor) then
    target = near(config.dodge_anchor) and state.anchor or config.dodge_anchor
  end
  if target ~= state.anchor then
    state.anchor = target
    layout()
  end
end

-- ---------------------------------------------------------------- modes

--- Back to passive. to_prev: also move focus back to the window we came from.
local function leave_action(to_prev)
  if state.mode ~= "action" then
    return
  end
  state.mode = "passive"
  if to_prev and state.prev_win and vim.api.nvim_win_is_valid(state.prev_win)
    and vim.api.nvim_get_current_win() == state.win then
    vim.api.nvim_set_current_win(state.prev_win)
  end
  render()
  update_anchor()
  refresh()
end

local actions = require("git-widget.actions")({
  state = state,
  refresh = refresh,
  leave_action = leave_action,
})

local function cursor_item()
  return state.items[vim.api.nvim_win_get_cursor(0)[1]]
end

local function set_keymaps(buf)
  local function map(modes, lhs, fn, desc, nowait)
    vim.keymap.set(modes, lhs, fn, { buffer = buf, desc = desc, nowait = nowait })
  end

  map("n", "s", function()
    local it = cursor_item()
    if it then
      actions.toggle({ it })
    end
  end, "Stage/unstage file", true)
  map("x", "s", function()
    local a, b = vim.fn.line("v"), vim.fn.line(".")
    local items = {}
    for l = math.min(a, b), math.max(a, b) do
      table.insert(items, state.items[l])
    end
    vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false)
    actions.toggle(items)
  end, "Stage/unstage selection", true)
  map("n", "S", actions.stage_all, "Stage all", true)
  map("n", "U", actions.unstage_all, "Unstage all", true)
  map("n", "cc", function()
    actions.commit(false)
  end, "Commit")
  map("n", "ca", function()
    actions.commit(true)
  end, "Amend last commit")
  map("n", "R", function()
    local n = vim.v.count
    if n == 0 then
      local it = cursor_item()
      if not it or it.kind ~= "commit" then
        return vim.notify("R: put the cursor on a commit, or give a count (3R)", vim.log.levels.WARN, { title = "git-widget" })
      end
      n = it.index
    end
    actions.undo(n)
  end, "Undo commits (reset --soft)", true)
  map("n", "<CR>", function()
    local it = cursor_item()
    if it then
      actions.open(it)
    end
  end, "Open file / show commit")
  map("n", "g?", function()
    leave_action(true) -- :help can't split a floating window
    vim.cmd.help("git-widget-keys")
  end, "Git widget help")
  for _, lhs in ipairs({ "q", "<Esc>" }) do
    map("n", lhs, function()
      leave_action(true)
    end, "Leave git widget", true)
  end
end

-- ---------------------------------------------------------------- lifecycle

local function open()
  if state.win and vim.api.nvim_win_is_valid(state.win) then
    return
  end

  state.buf = vim.api.nvim_create_buf(false, true)
  vim.bo[state.buf].filetype = "gitwidget"
  state.anchor = config.anchor
  state.mode = "passive"
  set_keymaps(state.buf)

  local opts = vim.tbl_extend("force", anchor_position(config.anchor), window_size())
  opts.relative = "editor"
  opts.style = "minimal"
  opts.border = config.border
  opts.focusable = false
  opts.title = title()
  opts.title_pos = "center"

  state.win = vim.api.nvim_open_win(state.buf, false, opts)
  vim.wo[state.win].winhl = "Normal:GitWidgetNormal,FloatBorder:GitWidgetBorder"
  vim.wo[state.win].wrap = false

  local win, buf = state.win, state.buf
  -- Leaving the widget any other way (mouse, <C-w>, opening a file) ends action mode.
  vim.api.nvim_create_autocmd("WinLeave", {
    buffer = buf,
    callback = function()
      vim.schedule(function()
        if state.win == win and vim.api.nvim_get_current_win() ~= win then
          leave_action(false)
        end
      end)
    end,
  })
  -- Closed by :q / :only etc.: drop our handles.
  vim.api.nvim_create_autocmd("WinClosed", {
    pattern = tostring(win),
    once = true,
    callback = function()
      if state.win == win then
        state.win, state.buf, state.mode = nil, nil, "passive"
      end
      vim.schedule(function()
        if vim.api.nvim_buf_is_valid(buf) then
          vim.api.nvim_buf_delete(buf, { force = true })
        end
      end)
    end,
  })

  refresh()
end

function M.close()
  if state.win and vim.api.nvim_win_is_valid(state.win) then
    vim.api.nvim_win_close(state.win, true)
  end
end

function M.toggle()
  if state.win and vim.api.nvim_win_is_valid(state.win) then
    M.close()
  else
    open()
  end
end

--- Enter action mode (opening the widget if needed).
function M.focus()
  open()
  if state.mode == "action" then
    vim.api.nvim_set_current_win(state.win)
    return
  end
  local root, gitdir = git.repo(buf_cwd())
  if not root then
    return vim.notify("not in a git repository", vim.log.levels.WARN, { title = "git-widget" })
  end
  state.root, state.gitdir = root, gitdir
  state.prev_win = vim.api.nvim_get_current_win()
  state.mode = "action"
  state.anchor = config.anchor
  state.place_cursor = true
  render()
  vim.api.nvim_set_current_win(state.win)
  refresh()
end

-- ---------------------------------------------------------------- setup

local refresh_t = 0
local function schedule_refresh()
  refresh_t = refresh_t + 1
  local t = refresh_t
  vim.defer_fn(function()
    if t == refresh_t then
      refresh()
    end
  end, config.debounce)
end

local function set_hl()
  for name, link in pairs({
    GitWidgetNormal = "NormalFloat",
    GitWidgetBorder = "FloatBorder",
    GitWidgetHeader = "Title",
    GitWidgetStaged = "Added",
    GitWidgetUnstaged = "Changed",
    GitWidgetUnmerged = "DiagnosticError",
    GitWidgetUntracked = "Comment",
    GitWidgetHash = "Identifier",
    GitWidgetDim = "Comment",
  }) do
    vim.api.nvim_set_hl(0, name, { link = link, default = true })
  end
end

--- lazy.nvim only generates help tags for plugins, not for doc/ in the
--- config dir; regenerate when the help file is newer than its tags.
local function ensure_helptags()
  local txt = vim.api.nvim_get_runtime_file("doc/git-widget.txt", false)[1]
  if not txt then
    return
  end
  local dir = vim.fs.dirname(txt)
  local src, tags = vim.uv.fs_stat(txt), vim.uv.fs_stat(dir .. "/tags")
  if not tags or tags.mtime.sec < src.mtime.sec then
    pcall(vim.cmd.helptags, vim.fn.fnameescape(dir))
  end
end

function M.setup(opts)
  config = vim.tbl_deep_extend("force", config, opts or {})
  set_hl()
  ensure_helptags()

  local group = vim.api.nvim_create_augroup("GitWidget", { clear = true })

  vim.api.nvim_create_autocmd("ColorScheme", { group = group, callback = set_hl })

  vim.api.nvim_create_autocmd(
    { "CursorMoved", "CursorMovedI", "BufEnter", "BufWritePost", "FocusGained" },
    {
      group = group,
      callback = function()
        -- Moving around inside the widget needs no refresh.
        if state.win and vim.api.nvim_get_current_buf() ~= state.buf then
          update_anchor()
          schedule_refresh()
        end
      end,
    }
  )

  vim.api.nvim_create_autocmd("VimResized", {
    group = group,
    callback = function()
      layout()
      update_anchor()
    end,
  })

  -- Periodic refresh to catch git operations run in a terminal/split.
  vim.fn.timer_start(config.poll_interval, function()
    if state.win then
      refresh()
    end
  end, { ["repeat"] = -1 })

  if config.auto_open then
    vim.api.nvim_create_autocmd("VimEnter", {
      group = group,
      once = true,
      callback = open,
    })
  end
end

return M
