---@module 'tasks_nvim.busy'
---@brief Who writes in a repository right now: a view derived from the vault and git, nothing to record.
---@description
--- `tasks busy <repo>` answers, before a brief, whether somebody else is already working in a repository. It puts three
--- things side by side, all read, nothing written:
---
---  - the tasks of the area of the same name that somebody works on: a valid claim (`.claims/`, and those of other
---    machines when the vault shares them, `claim_refs`) or `status: doing`
---  - every worktree of the repository (`git worktree list`) with uncommitted changes or commits that are not on the
---    base (`origin/main`): path, branch, and how long ago the newest of those changes was made
---  - the commits on the base within a time window (`--since`, default 2 hours): who just landed what
---
--- The worktrees testing.nvim makes for a run (`<temp>/testing/snap/<id>/tree`) are its own and never count. Nothing is
--- fetched unless asked (`fetch = true`: the repository and the claims): both are what this machine last saw.
---
--- A session that works in the main checkout and commits nothing shows only by its uncommitted changes there.
---
--- Not its job: reserving (`claims`), refusing a write, the worktrees of any other machine.

local git_cmd = require("tasks_nvim.git_cmd")
local claims = require("tasks_nvim.claims")
local proc = require("tasks_nvim.proc")

local M = {}

---The time window of the commits when nothing is said (2 hours), in seconds.
M.DEFAULT_SINCE = 2 * 3600

---The longest window (30 days), in seconds.
M.MAX_SINCE = 30 * 86400

---The base the worktrees and the commits are measured against.
M.DEFAULT_BASE = "origin/main"

---@class Tasks.BusyTask
---@field id string
---@field title string
---@field status string
---@field by? string     # The owner of a valid claim.
---@field until_? string # Its end.

---@class Tasks.BusyWorktree
---@field path string
---@field branch? string  # nil: detached.
---@field dirty integer   # Changed or new files.
---@field ahead? integer  # Commits not on the base (nil: no base to measure against).
---@field age? integer    # Seconds since the newest of those changes.

---@class Tasks.BusyCommit
---@field sha string
---@field time integer   # Committer time, seconds since the epoch.
---@field files string[]

---@class Tasks.BusyReport
---@field repo string
---@field dir string
---@field area? string            # The area of the same name, when the vault has one.
---@field tasks Tasks.BusyTask[]
---@field worktrees Tasks.BusyWorktree[]
---@field commits Tasks.BusyCommit[]
---@field busy boolean
---@field notes string[]          # What could not be read (a missing base, a worktree git could not ask).

---`90s`, `30m`, `2h`, `1d`, a bare number of seconds.
---@param text any
---@return integer|nil seconds
---@return string|nil err
function M.parse_since(text)
  local n, unit = tostring(text):match("^(%d+)([smhd]?)$")
  if not n then
    return nil, ("--since '%s' is not like 30m, 2h or 1d"):format(tostring(text))
  end
  local seconds = tonumber(n) * ({ [""] = 1, s = 1, m = 60, h = 3600, d = 86400 })[unit]
  if seconds < 1 then
    return nil, "--since must be longer than zero"
  end
  if seconds > M.MAX_SINCE then
    return nil, ("--since reaches back at most %d days"):format(M.MAX_SINCE / 86400)
  end
  return seconds, nil
end

---A duration in one short word: `45s`, `12m`, `3h`, `2d`.
---@param seconds integer|nil
---@return string
function M.fmt_age(seconds)
  if not seconds then
    return "-"
  end
  if seconds < 60 then
    return ("%ds"):format(math.max(seconds, 0))
  elseif seconds < 3600 then
    return ("%dm"):format(math.floor(seconds / 60))
  elseif seconds < 86400 then
    return ("%dh"):format(math.floor(seconds / 3600))
  end
  return ("%dd"):format(math.floor(seconds / 86400))
end

---@param path string
---@return string
local function norm(path)
  local p = path:gsub("\\", "/"):gsub("/+$", "")
  return p
end

---The directory of a repository: a path as given (absolute or with a slash), else `<repos_dir>/<repo>`.
---@param repo string
---@param repos_dir? string
---@return string|nil dir
---@return string|nil err
function M.repo_dir(repo, repos_dir)
  if type(repo) ~= "string" or repo == "" then
    return nil, "no repository given"
  end
  local dir
  if repo:find("[/\\]") then
    dir = repo
  else
    if type(repos_dir) ~= "string" or repos_dir == "" then
      return nil, "REPOS_DIR is not set: give the path of the repository"
    end
    dir = norm(repos_dir) .. "/" .. repo
  end
  dir = norm(dir)
  local st = (vim.uv or vim.loop).fs_stat(dir)
  if not st or st.type ~= "directory" then
    return nil, "no such repository: " .. dir
  end
  return dir, nil
end

---@param dir string
---@param args string[]
---@return string|nil out
---@return string|nil err
local function git(dir, args)
  local cmd = git_cmd.cmd(vim.list_extend({ "-C", dir }, args))
  local ok, job = pcall(vim.system, cmd, { text = true })
  if not ok then
    return nil, tostring(job)
  end
  local res = job:wait(30000)
  if proc.code(res) ~= 0 then
    local signal = res.signal or 0
    if signal ~= 0 then
      -- what it printed up to then is half an answer, no reason
      local said = vim.trim(res.stderr or "")
      local why = res.code == 124 and "no answer from git within 30 s"
        or ("git was killed by signal %d"):format(signal)
      return nil, said ~= "" and said or why
    end
    return nil, vim.trim((res.stderr or "") .. (res.stdout or ""))
  end
  return res.stdout or "", nil
end

---Whether a worktree is one testing.nvim made for a run (`…/testing/snap/<id>/tree`).
---@param path string
---@return boolean
function M.is_snapshot(path)
  return norm(path):match("/testing/snap/[^/]+/tree$") ~= nil
end

---The entries of `git worktree list --porcelain`.
---@param text string
---@return { path: string, branch?: string, prunable?: boolean, bare?: boolean }[]
function M.parse_worktrees(text)
  local out, cur = {}, nil
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do
    line = line:gsub("\r$", "")
    local path = line:match("^worktree (.+)$")
    if path then
      cur = { path = norm(path) }
      out[#out + 1] = cur
    elseif cur then
      local branch = line:match("^branch refs/heads/(.+)$") or line:match("^branch (.+)$")
      if branch then
        cur.branch = branch
      elseif line:match("^prunable") then
        cur.prunable = true
      elseif line == "bare" then
        cur.bare = true
      end
    end
  end
  return out
end

---The paths of `git status --porcelain -z` (the target of a rename, not its source).
---@param text string
---@return string[]
local function status_paths(text)
  local out = {}
  local fields = vim.split(text, "\0", { plain = true })
  local i = 1
  while i <= #fields do
    local entry = fields[i]
    if #entry > 3 then
      out[#out + 1] = entry:sub(4)
      -- a rename or copy carries its source in the next field
      if entry:sub(1, 1) == "R" or entry:sub(1, 1) == "C" then
        i = i + 1
      end
    end
    i = i + 1
  end
  return out
end

---What one worktree holds that is not on the base. `nil` when it holds nothing.
---@param wt { path: string, branch?: string }
---@param base string
---@param now integer
---@param notes string[]
---@return Tasks.BusyWorktree|nil
local function look_at(wt, base, now, notes)
  local uv = vim.uv or vim.loop
  local status, serr = git(wt.path, { "status", "--porcelain", "-z" })
  if not status then
    notes[#notes + 1] = ("cannot read the worktree %s: %s"):format(wt.path, tostring(serr))
    return nil
  end
  local newest
  local paths = status_paths(status)
  for _, rel in ipairs(paths) do
    local st = uv.fs_stat(wt.path .. "/" .. rel)
    local t = st and st.mtime and st.mtime.sec
    if t and (not newest or t > newest) then
      newest = t
    end
  end
  local ahead
  local count = git(wt.path, { "rev-list", "--count", base .. "..HEAD" })
  if count then
    ahead = tonumber(vim.trim(count))
  end
  if ahead and ahead > 0 then
    local ct = git(wt.path, { "log", "-1", "--format=%ct", "HEAD" })
    local t = ct and tonumber(vim.trim(ct))
    if t and (not newest or t > newest) then
      newest = t
    end
  end
  if #paths == 0 and not (ahead and ahead > 0) then
    return nil
  end
  return {
    path = wt.path,
    branch = wt.branch,
    dirty = #paths,
    ahead = ahead,
    age = newest and math.max(now - newest, 0) or nil,
  }
end

---The commits on the base newer than `since_epoch`, newest first.
---@param dir string
---@param base string
---@param since_epoch integer
---@return Tasks.BusyCommit[]|nil commits
---@return string|nil err
function M.commits(dir, base, since_epoch)
  -- `--since` keeps git from walking the whole history; the exact cut is made here, on the committer time
  local out, err = git(dir, {
    "log",
    base,
    "--no-renames",
    "--since=" .. tostring(since_epoch - 60),
    "--format=%x1e%H%x09%ct",
    "--name-only",
  })
  if not out then
    return nil, err
  end
  local list = {}
  for record in out:gmatch("\30([^\30]*)") do
    local lines = vim.split(record, "\n", { plain = true, trimempty = true })
    local sha, ct = (lines[1] or ""):match("^(%x+)\t(%d+)")
    local time = tonumber(ct)
    if sha and time and time >= since_epoch then
      local files = {}
      for i = 2, #lines do
        local f = vim.trim(lines[i])
        if f ~= "" then
          files[#files + 1] = f
        end
      end
      list[#list + 1] = { sha = sha, time = time, files = files }
    end
  end
  return list, nil
end

---The tasks of `area` somebody works on: a valid claim, or `status: doing`. Sorted by id.
---@param root string
---@param area string
---@param now string  # ISO time, UTC.
---@return Tasks.BusyTask[]
function M.tasks(root, area, now)
  local open = require("tasks_nvim.scan").open_tasks({ root = root, area = area }) or {}
  local valid = claims.valid(root, now)
  local out = {}
  for _, t in ipairs(open) do
    local claim = valid[t.id]
    if t.area == area and (claim or t.status == "doing") then
      out[#out + 1] = {
        id = t.id,
        title = t.title or "",
        status = t.status,
        by = claim and claim.by or nil,
        until_ = claim and claim.until_ or nil,
      }
    end
  end
  table.sort(out, function(a, b)
    return a.id < b.id
  end)
  return out
end

---@class Tasks.BusyOpts
---@field repo string
---@field repos_dir? string     # Default `$REPOS_DIR`.
---@field root? string          # The vault; without one, no tasks are named.
---@field since? integer        # Seconds, default `DEFAULT_SINCE`.
---@field base? string          # Default `origin/main`.
---@field fetch? boolean        # `git fetch origin` first, and the shared claims of the vault.
---@field now? integer          # Seconds since the epoch (specs).

---Look at a repository.
---@param opts Tasks.BusyOpts
---@return Tasks.BusyReport|nil report
---@return string|nil err
function M.collect(opts)
  local dir, derr = M.repo_dir(opts.repo, opts.repos_dir or vim.env.REPOS_DIR)
  if not dir then
    return nil, derr
  end
  local now = opts.now or os.time()
  local base = opts.base or M.DEFAULT_BASE
  local notes = {}
  if opts.fetch then
    local _, ferr = git(dir, { "fetch", "--quiet", "origin" })
    if ferr then
      notes[#notes + 1] = "git fetch: " .. ferr
    end
  end
  local list, werr = git(dir, { "worktree", "list", "--porcelain" })
  if not list then
    return nil, "not a git repository: " .. dir .. " (" .. tostring(werr) .. ")"
  end
  local has_base = git(dir, { "rev-parse", "--verify", "--quiet", base .. "^{commit}" }) ~= nil
  if not has_base then
    notes[#notes + 1] = ("no %s in %s: worktrees count by their uncommitted changes only"):format(
      base,
      dir
    )
  end
  local worktrees = {}
  for _, wt in ipairs(M.parse_worktrees(list)) do
    if not (wt.prunable or wt.bare or M.is_snapshot(wt.path)) then
      local found = look_at(wt, has_base and base or "HEAD", now, notes)
      if found then
        if not has_base then
          found.ahead = nil
        end
        worktrees[#worktrees + 1] = found
      end
    end
  end
  local commits = {}
  if has_base then
    local cs, cerr = M.commits(dir, base, now - (opts.since or M.DEFAULT_SINCE))
    if cs then
      commits = cs
    else
      notes[#notes + 1] = "git log: " .. tostring(cerr)
    end
  end
  local repo = dir:match("([^/]+)$")
  local area, tasks = nil, {}
  if opts.root and require("tasks_nvim.vault").valid_area(repo) then
    local uv = vim.uv or vim.loop
    if uv.fs_stat(opts.root .. "/" .. repo) then
      area = repo
      if opts.fetch then
        require("tasks_nvim.claim_refs").refresh(opts.root)
      end
      tasks = M.tasks(opts.root, repo, claims.now())
    end
  end
  return {
    repo = repo,
    dir = dir,
    area = area,
    tasks = tasks,
    worktrees = worktrees,
    commits = commits,
    busy = #tasks + #worktrees + #commits > 0,
    notes = notes,
  },
    nil
end

---The report as lines of tab-separated cells (the last line: `busy` or `free`).
---@param report Tasks.BusyReport
---@return string[]
function M.lines(report)
  local clean = require("tasks_nvim.fsio").clean
  local out = {}
  for _, t in ipairs(report.tasks) do
    out[#out + 1] = table.concat({
      "task",
      clean(t.id),
      t.status,
      t.by or "-",
      t.until_ or "-",
      clean(t.title),
    }, "\t")
  end
  for _, w in ipairs(report.worktrees) do
    out[#out + 1] = table.concat({
      "worktree",
      clean(w.path),
      clean(w.branch or "(detached)"),
      ("dirty=%d"):format(w.dirty),
      "ahead=" .. (w.ahead and tostring(w.ahead) or "?"),
      M.fmt_age(w.age),
    }, "\t")
  end
  for _, c in ipairs(report.commits) do
    local files = {}
    for i, f in ipairs(c.files) do
      if i > 8 then
        files[#files + 1] = ("+%d"):format(#c.files - 8)
        break
      end
      files[#files + 1] = clean(f)
    end
    out[#out + 1] = table.concat({
      "commit",
      c.sha:sub(1, 8),
      os.date("%Y-%m-%d %H:%M", c.time) --[[@as string]],
      table.concat(files, ", "),
    }, "\t")
  end
  if report.busy then
    out[#out + 1] = ("busy\t%s\t%d task(s), %d worktree(s), %d commit(s)"):format(
      report.repo,
      #report.tasks,
      #report.worktrees,
      #report.commits
    )
  else
    out[#out + 1] = "free\t" .. report.repo
  end
  return out
end

---The report as a JSON-ready table (`until`, the time as ISO UTC).
---@param report Tasks.BusyReport
---@return table
function M.to_json(report)
  local tasks, commits = {}, {}
  for _, t in ipairs(report.tasks) do
    tasks[#tasks + 1] = {
      id = t.id,
      title = t.title,
      status = t.status,
      by = t.by or vim.NIL,
      ["until"] = t.until_ or vim.NIL,
    }
  end
  local worktrees = {}
  for _, w in ipairs(report.worktrees) do
    worktrees[#worktrees + 1] = {
      path = w.path,
      branch = w.branch or vim.NIL,
      dirty = w.dirty,
      ahead = w.ahead or vim.NIL,
      age_seconds = w.age or vim.NIL,
    }
  end
  for _, c in ipairs(report.commits) do
    commits[#commits + 1] = {
      sha = c.sha,
      time = os.date("!%Y-%m-%dT%H:%M:%SZ", c.time),
      files = c.files,
    }
  end
  return {
    repo = report.repo,
    state = report.busy and "busy" or "free",
    area = report.area or vim.NIL,
    tasks = tasks,
    worktrees = worktrees,
    commits = commits,
    notes = report.notes,
  }
end

return M
