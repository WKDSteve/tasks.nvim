---@module 'tasks_nvim.activity_sessions'
-- @scans-data: reads the history of the repository of a task vault
---@brief Working sessions from the commits of the vault (`tasks.activity` with `by: session`).
---@description
--- A session is a run of commits with at most `gap` minutes between two of them; it belongs to the day it began (the
--- clock of this machine). A task counts as made by the commit that adds its file below `ROADMAP/tasks/`, as finished
--- by the commit that brings its file into `Backlog/`; a move (`move_area`, a rename) is neither. One `git log` call,
--- no file of the vault is read.
---
--- Not its job: the figures per day (`activity`), the code repositories, the contract document (`contract.activity`).

local git_cmd = require("tasks_nvim.git_cmd")
local proc = require("tasks_nvim.proc")

local M = {}

M.GAP_DEFAULT = 60
M.GAP_MIN = 30
M.GAP_MAX = 240
---The most commits read; the newest are kept.
M.MAX_COMMITS = 20000
M.TIMEOUT_MS = 20000
---How far before the window the history is read, so that a session that began earlier is not taken for one of it.
local LEAD_DAYS = 2

---@class Tasks.Session
---@field start string     # `YYYY-MM-DDTHH:MM`, local
---@field end string
---@field commits integer
---@field created integer
---@field finished integer

---@class Tasks.SessionCommit
---@field at integer  # committer time, epoch seconds
---@field files { status: string, path: string, from?: string }[]

---@param out string  # `git log --format=%x01%ct --name-status`
---@return Tasks.SessionCommit[]
local function parse(out)
  local commits = {}
  local current
  for line in out:gmatch("[^\r\n]+") do
    local at = line:match("^\1(%d+)")
    if at then
      current = { at = tonumber(at), files = {} }
      commits[#commits + 1] = current
    elseif current then
      local status, rest = line:match("^(%a)%d*\t(.+)$")
      if status then
        local from, to = rest:match("^([^\t]+)\t([^\t]+)$")
        current.files[#current.files + 1] = { status = status, path = to or rest, from = from }
      end
    end
  end
  return commits
end

---The slug of the main file of an open task, or nil: `<area>/ROADMAP/tasks/<slug>.md` or `tasks/<slug>/<slug>.md`.
---@param path string
---@return string|nil
local function open_slug(path)
  local rest = path:match("^[^/]+/ROADMAP/tasks/(.+)%.md$")
  if not rest then
    return nil
  end
  local folder, name = rest:match("^([^/]+)/([^/]+)$")
  if folder then
    return folder == name and name or nil
  end
  return not rest:find("/", 1, true) and rest or nil
end

---The slug of the main file of a finished task, or nil: `<area>/Backlog/<kind>/<date>_<slug>.md`, or that in a folder.
---@param path string
---@return string|nil
local function done_slug(path)
  local rest = path:match("^[^/]+/Backlog/[^/]+/(.+)%.md$")
  if not rest then
    return nil
  end
  local folder, name = rest:match("^([^/]+)/([^/]+)$")
  if not folder then
    if rest:find("/", 1, true) then
      return nil
    end
    name = rest
  end
  local slug = name:match("^%d%d%d%d%-%d%d%-%d%d_(.+)$")
  if folder and slug then
    local of_folder = folder:match("^%d%d%d%d%-%d%d%-%d%d_(.+)$") or folder
    return of_folder == slug and slug or nil
  end
  return slug
end

---Tasks made and finished by one commit.
---@param commit Tasks.SessionCommit
---@return integer created
---@return integer finished
local function counts(commit)
  -- what the same commit takes away: a move that git did not see as a rename, or a plan that was closed
  local left_open, left_done, left_other = {}, {}, {}
  for _, f in ipairs(commit.files) do
    if f.status == "D" then
      local o, d = open_slug(f.path), done_slug(f.path)
      if o then
        left_open[o] = true
      elseif d then
        left_done[d] = true
      else
        local other = f.path:match("^[^/]+/ROADMAP/%a+/.-([^/]+)%.md$")
        if other then
          left_other[other] = true
        end
      end
    end
  end
  local created, finished = 0, 0
  for _, f in ipairs(commit.files) do
    if f.status == "A" then
      local o, d = open_slug(f.path), done_slug(f.path)
      if o and not left_open[o] and not left_done[o] then
        created = created + 1
      elseif d and not left_done[d] and not left_other[d] then
        finished = finished + 1
      end
    elseif f.status == "R" and done_slug(f.path) and open_slug(f.from or "") then
      finished = finished + 1
    end
  end
  return created, finished
end

---@param at integer
---@return string
local function minute(at)
  return os.date("%Y-%m-%dT%H:%M", at) --[[@as string]]
end

---The sessions of the commits that began between `since` and `until`, oldest first.
---@param commits Tasks.SessionCommit[]
---@param opts { gap: integer, since: string, ["until"]: string, areas?: table<string, boolean> }
---@return Tasks.Session[]
function M.group(commits, opts)
  local list = {}
  for _, c in ipairs(commits) do
    if opts.areas == nil then
      list[#list + 1] = c
    else
      local files = vim.tbl_filter(function(f)
        return opts.areas[f.path:match("^([^/]+)/") or ""] == true
      end, c.files)
      if #files > 0 then
        list[#list + 1] = { at = c.at, files = files }
      end
    end
  end
  table.sort(list, function(a, b)
    return a.at < b.at
  end)
  local out, session, last = {}, nil, nil
  local function close()
    if session then
      local day = session.start:sub(1, 10)
      if day >= opts.since and day <= opts["until"] then
        out[#out + 1] = session
      end
    end
  end
  for _, c in ipairs(list) do
    if not session or c.at - last > opts.gap * 60 then
      close()
      session =
        { start = minute(c.at), ["end"] = minute(c.at), commits = 0, created = 0, finished = 0 }
    end
    last = c.at
    local created, finished = counts(c)
    session["end"] = minute(c.at)
    session.commits = session.commits + 1
    session.created = session.created + created
    session.finished = session.finished + finished
  end
  close()
  return out
end

---The commits of the vault since shortly before `since`.
---@param root string
---@param since string
---@return Tasks.SessionCommit[]|nil commits  # nil: no history to read
---@return boolean|string info                # truncated, or why there is none (`no_git`, `no_repository`, `git_failed`)
function M.read(root, since)
  local from = require("tasks_nvim.model").add_days(since, -LEAD_DAYS)
  local cmd = git_cmd.cmd({
    "-C",
    root,
    "-c",
    "core.quotepath=off",
    "log",
    "--no-merges",
    "-M",
    "--relative",
    "--name-status",
    "--format=%x01%ct",
    ("--since=%sT00:00:00"):format(from or since),
    "-n",
    tostring(M.MAX_COMMITS + 1),
    "--",
    ".",
  })
  local ok, res = pcall(function()
    return vim.system(cmd, { text = true, timeout = M.TIMEOUT_MS }):wait()
  end)
  if not ok then
    return nil, "no_git"
  end
  if proc.code(res) ~= 0 then
    local err = res.stderr or ""
    if err:find("not a git repository", 1, true) then
      return nil, "no_repository"
    end
    if err:find("does not have any commits", 1, true) then
      return {}, false
    end
    return nil, "git_failed"
  end
  local commits = parse(res.stdout or "")
  local truncated = #commits > M.MAX_COMMITS
  if truncated then
    commits[#commits] = nil
  end
  return commits, truncated
end

return M
