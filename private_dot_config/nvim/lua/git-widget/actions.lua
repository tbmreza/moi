-- git-widget/actions.lua: what the action-mode keys do.
-- new(ctx) where ctx = { state, refresh, leave_action }.

local git = require("git-widget.git")

local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = "git-widget" })
end

local function err_text(res)
  local t = vim.trim(res.stderr or "")
  return t ~= "" and t or vim.trim(res.stdout or "")
end

return function(ctx)
  local state = ctx.state
  local A = {}

  --- Run git in the repo root; notify on failure, call on_ok on success,
  --- then refresh either way.
  local function run(args, on_ok, o)
    git.run(args, vim.tbl_extend("force", { cwd = state.root }, o or {}), function(res)
      if res.code ~= 0 then
        notify(("git %s failed:\n%s"):format(args[1], err_text(res)), vim.log.levels.ERROR)
      elseif on_ok then
        on_ok(res)
      end
      ctx.refresh()
    end)
  end

  local function has_head()
    return #state.commits > 0
  end

  local function unstage_args(paths)
    if has_head() then
      return vim.list_extend({ "restore", "--staged", "--" }, paths)
    end
    -- No commits yet: there is no HEAD to restore from.
    return vim.list_extend({ "rm", "--cached", "-r", "-q", "--" }, paths)
  end

  --- Toggle staging for file items: staged ones get unstaged, the rest staged.
  function A.toggle(items)
    local add, unstage, seen = {}, {}, {}
    for _, it in ipairs(items) do
      if it.kind == "file" then
        if it.section == "staged" then
          table.insert(unstage, it.path)
          if it.orig then
            table.insert(unstage, it.orig) -- undo both halves of a rename
          end
        elseif not seen[it.path] then
          seen[it.path] = true
          table.insert(add, it.path)
        end
      end
    end
    -- Sequential, so a file selected in both sections ends up staged.
    local function do_add()
      if #add > 0 then
        run(vim.list_extend({ "add", "--" }, add))
      end
    end
    if #unstage > 0 then
      run(unstage_args(unstage), do_add)
    else
      do_add()
    end
  end

  function A.stage_all()
    run({ "add", "-A" })
  end

  function A.unstage_all()
    run(unstage_args({ "." }))
  end

  -- -------------------------------------------------------------- commit

  local function editor_lines(amend)
    local msg
    if state.draft then
      msg = state.draft -- message from a commit that failed
    elseif amend then
      local res = git.run_sync({ "log", "-1", "--format=%B" }, { cwd = state.root })
      msg = vim.split((res.stdout:gsub("%s+$", "")), "\n")
    else
      msg = { "" }
    end
    local lines = vim.list_extend({}, msg)
    vim.list_extend(lines, {
      "",
      "# :w to " .. (amend and "amend" or "commit") .. ", :q! to abort.",
      "# Lines starting with '#' are ignored.",
    })
    if #state.sections.staged > 0 then
      table.insert(lines, "#")
      table.insert(lines, "# Staged:")
      for _, e in ipairs(state.sections.staged) do
        table.insert(lines, "#   " .. e.letter .. " " .. e.path)
      end
    end
    return lines
  end

  function A.commit(amend)
    if amend and not has_head() then
      return notify("nothing to amend", vim.log.levels.WARN)
    end
    if not amend and #state.sections.staged == 0 then
      return notify("nothing staged", vim.log.levels.WARN)
    end

    local root, prev = state.root, state.prev_win
    local lines = editor_lines(amend)
    ctx.leave_action(false)

    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_name(buf, ("git-widget://%d/COMMIT_EDITMSG"):format(buf))
    vim.bo[buf].buftype = "acwrite"
    vim.bo[buf].bufhidden = "wipe"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].filetype = "gitcommit"
    vim.bo[buf].modified = false

    local width = math.min(80, vim.o.columns - 4)
    local height = math.min(math.max(#lines, 10), vim.o.lines - 6)
    local win = vim.api.nvim_open_win(buf, true, {
      relative = "editor",
      row = math.floor((vim.o.lines - height) / 2) - 1,
      col = math.floor((vim.o.columns - width) / 2),
      width = width,
      height = height,
      border = "rounded",
      title = amend and " amend " or " commit ",
      title_pos = "center",
    })
    vim.api.nvim_win_set_cursor(win, { 1, 0 })
    if not amend and not state.draft then
      vim.cmd.startinsert()
    end

    vim.api.nvim_create_autocmd("BufWriteCmd", {
      buffer = buf,
      callback = function()
        local msg = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
        local empty = true
        for _, l in ipairs(msg) do
          if not l:match("^#") and l:match("%S") then
            empty = false
            break
          end
        end
        if empty then
          return notify("empty message, not committing", vim.log.levels.WARN)
        end
        local args = { "commit", "--cleanup=strip", "-F", "-" }
        if amend then
          table.insert(args, 2, "--amend")
        end
        git.run(args, { cwd = root, stdin = table.concat(msg, "\n") .. "\n" }, function(res)
          if res.code ~= 0 then
            -- Keep the message: the editor may already be gone after :wq.
            state.draft = vim.tbl_filter(function(l)
              return not l:match("^#")
            end, msg)
            notify("commit failed (message kept for next cc):\n" .. err_text(res), vim.log.levels.ERROR)
            return
          end
          state.draft = nil
          if vim.api.nvim_buf_is_valid(buf) then
            vim.bo[buf].modified = false
          end
          if vim.api.nvim_win_is_valid(win) then
            vim.api.nvim_win_close(win, true)
          end
          if prev and vim.api.nvim_win_is_valid(prev) then
            vim.api.nvim_set_current_win(prev)
          end
          notify(vim.split(res.stdout, "\n")[1])
          ctx.refresh()
        end)
      end,
    })
  end

  -- -------------------------------------------------------------- reset

  local function in_progress()
    for _, f in ipairs({ "MERGE_HEAD", "rebase-merge", "rebase-apply", "CHERRY_PICK_HEAD", "REVERT_HEAD" }) do
      if vim.uv.fs_stat(state.gitdir .. "/" .. f) then
        return f
      end
    end
  end

  --- `git reset --soft HEAD~n`: undo the last n commits, keep their changes staged.
  function A.undo(n)
    local busy = in_progress()
    if busy then
      return notify(("%s present (merge/rebase in progress), not resetting"):format(busy), vim.log.levels.WARN)
    end
    run({ "reset", "--soft", "HEAD~" .. n }, function()
      local now = git.run_sync({ "log", "-1", "--format=%h %s" }, { cwd = state.root })
      notify(("undid %d commit%s, now at %s"):format(n, n == 1 and "" or "s", vim.trim(now.stdout)))
    end)
  end

  -- -------------------------------------------------------------- open

  function A.open(item)
    local root = state.root
    ctx.leave_action(true)
    if item.kind == "file" then
      vim.cmd.edit(vim.fn.fnameescape(root .. "/" .. item.path))
      return
    end
    local res = git.run_sync({ "show", "--stat", "-p", item.hash }, { cwd = root })
    if res.code ~= 0 then
      return notify(err_text(res), vim.log.levels.ERROR)
    end
    vim.cmd("botright new")
    local buf = vim.api.nvim_get_current_buf()
    vim.bo[buf].buftype = "nofile"
    vim.bo[buf].bufhidden = "wipe"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split((res.stdout:gsub("%s+$", "")), "\n"))
    vim.bo[buf].filetype = "git"
    vim.bo[buf].modifiable = false
    vim.keymap.set("n", "q", "<cmd>close<cr>", { buffer = buf, nowait = true })
  end

  return A
end
