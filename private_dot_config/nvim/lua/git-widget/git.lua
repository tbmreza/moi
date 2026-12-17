-- git-widget/git.lua: git process helpers and output parsers.

local M = {}

local function sys_opts(o)
  return { cwd = o.cwd, text = true, stdin = o.stdin }
end

local function failed(err)
  return { code = -1, stdout = "", stderr = tostring(err) }
end

--- Run git asynchronously; cb(res) gets the vim.system result table.
--- `vim.system` callbacks run in a fast-event context, so cb is scheduled.
--- o = { cwd = ..., stdin = ... }
function M.run(args, o, cb)
  o = o or {}
  local cmd = vim.list_extend({ "git" }, args)
  -- vim.system throws (rather than calling back) on e.g. a missing cwd.
  local ok, err = pcall(vim.system, cmd, sys_opts(o), function(res)
    vim.schedule(function()
      cb(res)
    end)
  end)
  if not ok then
    vim.schedule(function()
      cb(failed(err))
    end)
  end
end

--- Like run(), but cb gets stdout (trailing whitespace stripped) or nil on error.
--- Only trailing: porcelain lines start with a meaningful space.
function M.out(args, o, cb)
  M.run(args, o, function(res)
    cb(res.code == 0 and (res.stdout:gsub("%s+$", "")) or nil)
  end)
end

--- Synchronous run; returns the vim.system result table.
function M.run_sync(args, o)
  o = o or {}
  local ok, res = pcall(function()
    return vim.system(vim.list_extend({ "git" }, args), sys_opts(o)):wait()
  end)
  return ok and res or failed(res)
end

--- Repo root and absolute git dir for `dir`, or nil if not in a work tree.
function M.repo(dir)
  local res = M.run_sync({ "rev-parse", "--show-toplevel", "--absolute-git-dir" }, { cwd = dir })
  if res.code ~= 0 then
    return nil
  end
  return res.stdout:match("^([^\n]+)\n([^\n]+)")
end

local UNMERGED = { DD = true, AU = true, UD = true, UA = true, DU = true, AA = true, UU = true }

--- Parse `git status --porcelain=v1 -z` into sections:
--- { staged = {...}, unstaged = {...}, unmerged = {...}, untracked = {...} },
--- each entry { letter = "M", path = "a/b", orig = "old/path" | nil }.
function M.parse_status(s)
  local sec = { staged = {}, unstaged = {}, unmerged = {}, untracked = {} }
  local toks = vim.split(s or "", "\0", { plain = true })
  local i = 1
  while i <= #toks do
    local t = toks[i]
    if #t >= 4 then
      local x, y, path = t:sub(1, 1), t:sub(2, 2), t:sub(4)
      local orig
      if x == "R" or x == "C" then
        -- -z puts the rename source in the next token.
        i = i + 1
        orig = toks[i]
      end
      if UNMERGED[x .. y] then
        table.insert(sec.unmerged, { letter = "U", path = path })
      elseif x == "?" then
        table.insert(sec.untracked, { letter = "?", path = path })
      elseif x ~= "!" then
        if x ~= " " then
          table.insert(sec.staged, { letter = x, path = path, orig = orig })
        end
        if y ~= " " then
          table.insert(sec.unstaged, { letter = y, path = path })
        end
      end
    end
    i = i + 1
  end
  return sec
end

--- Parse `git log --format=%h%x09%an%x09%s` lines.
function M.parse_log(s)
  local commits = {}
  for line in vim.gsplit(s or "", "\n", { plain = true }) do
    local hash, author, subject = line:match("^(%x+)\t([^\t]*)\t(.*)$")
    if hash then
      table.insert(commits, { hash = hash, author = author, subject = subject })
    end
  end
  return commits
end

return M
