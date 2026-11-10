-- ~/.config/nvim/lua/git-widget/init.lua
-- Always-on Git widget: a small floating panel that shows live Git info
-- (status counts, last commit, current-line blame) and dodges away from
-- the cursor when it gets too close.

local M = {}

local config = {
  anchor = "NE",        -- preferred corner (top-right)
  dodge_anchor = "SW",  -- corner to flip to while the cursor is nearby
  margin = 3,           -- clearance (rows/cols) before the widget dodges
  debounce = 200,       -- ms to debounce refreshes on cursor moves
  poll_interval = 2000, -- ms between background refreshes (git in a split)
  width = 40,           -- fixed widget width in columns
  border = "rounded",
  auto_open = true,     -- open automatically on VimEnter
}

local state = {
  win = nil,
  buf = nil,
  anchor = nil,
  branch = nil,
  counts = nil,
  last_commit = nil,
  blame = nil,
}

-- ---------------------------------------------------------------- git helpers

local function buf_cwd()
  local name = vim.api.nvim_buf_get_name(0)
  if name ~= "" then
    return vim.fn.fnamemodify(name, ":p:h")
  end
  return vim.fn.getcwd()
end

--- Run a git command asynchronously and call cb(stdout | nil).
local function git(args, cb)
  local cmd = { "git" }
  vim.list_extend(cmd, args)
  vim.system(cmd, { cwd = buf_cwd(), text = true }, function(res)
    -- `vim.system` callbacks run in a fast-event context; schedule the
    -- callback so `cb` (which touches editor state via render()) runs safely.
    local out = res.code == 0 and vim.trim(res.stdout) or nil
    vim.schedule(function()
      cb(out)
    end)
  end)
end

local function parse_status(s)
  local counts = { staged = 0, unstaged = 0, untracked = 0 }
  if not s or s == "" then
    return counts
  end
  for line in (s .. "\n"):gmatch("(.-)\n") do
    if line ~= "" then
      local x, y = line:sub(1, 1), line:sub(2, 2)
      if x == "?" then
        counts.untracked = counts.untracked + 1
      else
        if x ~= " " then
          counts.staged = counts.staged + 1
        end
        if y ~= " " then
          counts.unstaged = counts.unstaged + 1
        end
      end
    end
  end
  return counts
end

local function parse_commit(s)
  if not s or s == "" then
    return nil
  end
  local hash, author, subject = s:match("^(%S+)%s+(%S+)%s+(.*)$")
  return { hash = hash, author = author, subject = subject }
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

local function render()
  if not state.buf or not vim.api.nvim_buf_is_valid(state.buf) then
    return
  end

  local c = state.counts or {}
  local subject_w = math.max(10, config.width - 24)
  local lines = {
    string.format(" +%d  ~%d  ?%d", c.staged or 0, c.unstaged or 0, c.untracked or 0),
  }

  if state.last_commit then
    local lc = state.last_commit
    lines[#lines + 1] = string.format(" %s %s %s", lc.hash, lc.author, fit(lc.subject, subject_w))
  else
    lines[#lines + 1] = " no commits"
  end

  if state.blame then
    local b = state.blame
    lines[#lines + 1] = string.format(
      " %s %s %s",
      b.author or "?",
      b.abbrev_sha or "",
      fit(b.summary, subject_w)
    )
  else
    lines[#lines + 1] = " no blame"
  end

  vim.api.nvim_buf_set_lines(state.buf, 0, -1, false, lines)

  if state.win and vim.api.nvim_win_is_valid(state.win) then
    vim.api.nvim_win_set_config(state.win, {
      title = state.branch or "git",
      title_pos = "center",
    })
  end
end

local function refresh()
  if not state.buf or not vim.api.nvim_buf_is_valid(state.buf) then
    return
  end

  git({ "branch", "--show-current" }, function(branch)
    state.branch = branch
    render()
  end)
  git({ "status", "--porcelain=v1" }, function(status)
    state.counts = parse_status(status)
    render()
  end)
  git({ "log", "-1", "--pretty=format:%h %an %s" }, function(log)
    state.last_commit = parse_commit(log)
    render()
  end)

  -- Current-line blame (reuse gitsigns' `git blame` handling).
  local ok, gs = pcall(require, "gitsigns")
  if ok and gs.get_blame_line then
    local ok2, blame = pcall(gs.get_blame_line)
    state.blame = ok2 and blame or nil
  else
    state.blame = nil
  end
  render()
end

-- ---------------------------------------------------------------- positioning

local function anchor_position(a)
  if a == "SW" then
    return { row = math.max(0, vim.o.lines - 3), col = 0, anchor = "SW" }
  end
  return { row = 0, col = math.max(0, vim.o.columns - 2), anchor = "NE" }
end

local function window_size()
  local height = 3
  if state.buf and vim.api.nvim_buf_is_valid(state.buf) then
    height = vim.api.nvim_buf_line_count(state.buf)
  end
  return { width = config.width, height = height }
end

local function window_bounds(cfg)
  local top = cfg.anchor:find("N") and cfg.row or (cfg.row - cfg.height + 1)
  local left = cfg.anchor:find("W") and cfg.col or (cfg.col - cfg.width + 1)
  return {
    top = top,
    bottom = top + cfg.height - 1,
    left = left,
    right = left + cfg.width - 1,
  }
end

local function cursor_near(bounds)
  local r = vim.fn.screenrow()
  local c = vim.fn.screencol()
  return r >= bounds.top - config.margin
    and r <= bounds.bottom + config.margin
    and c >= bounds.left - config.margin
    and c <= bounds.right + config.margin
end

--- Flip to the dodge corner while the cursor is near the preferred corner.
local function update_anchor()
  if not state.win or not vim.api.nvim_win_is_valid(state.win) then
    return
  end
  local size = window_size()
  local pref = vim.tbl_extend("force", anchor_position(config.anchor), size)
  local target = cursor_near(window_bounds(pref)) and config.dodge_anchor or config.anchor

  if target ~= state.anchor then
    state.anchor = target
    vim.api.nvim_win_set_config(
      state.win,
      vim.tbl_extend("force", { relative = "editor" }, anchor_position(target), size)
    )
  end
end

-- ---------------------------------------------------------------- lifecycle

local function open()
  if state.win and vim.api.nvim_win_is_valid(state.win) then
    return
  end

  state.buf = vim.api.nvim_create_buf(false, true)
  state.anchor = config.anchor

  local opts = vim.tbl_extend("force", anchor_position(config.anchor), window_size())
  opts.relative = "editor"
  opts.style = "minimal"
  opts.border = config.border
  opts.title = ""
  opts.title_pos = "center"

  state.win = vim.api.nvim_open_win(state.buf, false, opts)
  vim.wo[state.win].winhl = "Normal:GitWidgetNormal,FloatBorder:GitWidgetBorder"

  refresh()
end

function M.close()
  if state.win and vim.api.nvim_win_is_valid(state.win) then
    vim.api.nvim_win_close(state.win, true)
  end
  state.win = nil
  if state.buf and vim.api.nvim_buf_is_valid(state.buf) then
    vim.api.nvim_buf_delete(state.buf, { force = true })
  end
  state.buf = nil
end

function M.toggle()
  if state.win and vim.api.nvim_win_is_valid(state.win) then
    M.close()
  else
    open()
  end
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

function M.setup(opts)
  config = vim.tbl_deep_extend("force", config, opts or {})

  vim.api.nvim_set_hl(0, "GitWidgetNormal", { link = "NormalFloat" })
  vim.api.nvim_set_hl(0, "GitWidgetBorder", { link = "FloatBorder" })

  local group = vim.api.nvim_create_augroup("GitWidget", { clear = true })

  vim.api.nvim_create_autocmd("ColorScheme", {
    group = group,
    callback = function()
      vim.api.nvim_set_hl(0, "GitWidgetNormal", { link = "NormalFloat" })
      vim.api.nvim_set_hl(0, "GitWidgetBorder", { link = "FloatBorder" })
    end,
  })

  vim.api.nvim_create_autocmd(
    { "CursorMoved", "CursorMovedI", "BufEnter", "BufWritePost", "FocusGained" },
    {
      group = group,
      callback = function()
        if state.win then
          update_anchor()
          schedule_refresh()
        end
      end,
    }
  )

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
