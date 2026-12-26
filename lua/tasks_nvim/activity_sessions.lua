---@module 'tasks_nvim.activity_sessions'
-- @scans-data: reads the history of the repository of a task vault
---@brief Working sessions from the commits of the vault (`tasks.activity` with `by: session`).
---@description
--- A session is a run of commits with at most `gap` minutes between two of them; it belongs to the day it began (the
--- clock of this machine). A task counts as made by the commit that adds its file below `ROADMAP/tasks/`, as finished
--- by the commit that brings its file into `Backlog/`; a move (`move_area`, a rename) is neither. One `git log` call,
--- no file of the vault is read. The commits of a day or a week (`by_rows`) are counted by the day of each commit, so
--- they add up over midnight, where a session does not.
---
--- A caller may hand in further commit times (those of the code repositories, say): they make and lengthen sessions and
--- are counted, but name no task, so what was made and finished stays what the vault says.
---
--- Not its job: the figures per day (`activity`), reading the code repositories, the contract document
--- (`contract.activity`).

local git_cmd = require("tasks_nvim.git_cmd")
local proc = require("tasks_nvim.proc")
local vault = require("tasks_nvim.vault")

local M = {}

M.GAP_DEFAULT = 60
M.GAP_MIN = 30
M.GAP_MAX = 240
---The most commits read; the newest are kept.
M.MAX_COMMITS = 20000
---The largest commit time taken from a caller (the year 9999): `os.date` refuses what is far beyond.
M.MAX_TIME = 253402214400
M.TIMEOUT_MS = 20000
---The most ids a session names in each of its two lists; its counts are never cut.
M.MAX_IDS = 200
---How far before the window the history is read, so that a session that began earlier is not taken for one of it.
local LEAD_DAYS = 2

---@class Tasks.Session
---@field start string     # `YYYY-MM-DDTHH:MM`, local
---@field end string
---@field commits integer
---@field created integer
---@field finished integer
---@field created_ids string[]   # `<area>/<slug>` where the commit put the file, each once, at most `MAX_IDS`
---@field finished_ids string[]
---@field ids_truncated? true    # one of the two lists was cut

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

---The id of a task whose file lies at `path`.
---@param path string
---@param slug string
---@return string
local function id_of(path, slug)
  return path:match("^[^/]+") .. "/" .. slug
end

---Tasks made and finished by one commit, by id.
---@param commit Tasks.SessionCommit
---@return string[] created
---@return string[] finished
local function changes(commit)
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
  local created, finished = {}, {}
  for _, f in ipairs(commit.files) do
    if f.status == "A" then
      local o, d = open_slug(f.path), done_slug(f.path)
      if o and not left_open[o] and not left_done[o] then
        created[#created + 1] = id_of(f.path, o)
      elseif d and not left_done[d] and not left_other[d] then
        finished[#finished + 1] = id_of(f.path, d)
      end
    elseif f.status == "R" and open_slug(f.from or "") then
      local d = done_slug(f.path)
      if d then
        finished[#finished + 1] = id_of(f.path, d)
      end
    end
  end
  return created, finished
end

---@param at integer
---@return string
local function minute(at)
  return os.date("%Y-%m-%dT%H:%M", at) --[[@as string]]
end

---Add ids to one of the lists of a session: each once, no more than `MAX_IDS`. A file whose name is no slug is counted
---but not named: nothing could ask for that id.
---@param session Tasks.Session
---@param key "created_ids"|"finished_ids"
---@param ids string[]
---@param seen table<string, boolean>
local function name_ids(session, key, ids, seen)
  local list = session[key]
  for _, id in ipairs(ids) do
    if not seen[key .. id] and vault.valid_slug(id:match("/(.+)$")) then
      if #list < M.MAX_IDS then
        seen[key .. id] = true
        list[#list + 1] = id
      else
        session.ids_truncated = true
      end
    end
  end
end

---The commits that touch one of the areas, with only the files there; all of them without `areas`.
---@param commits Tasks.SessionCommit[]
---@param areas table<string, boolean>|nil
---@return Tasks.SessionCommit[]
local function within(commits, areas)
  if areas == nil then
    return vim.list_slice(commits, 1)
  end
  local list = {}
  for _, c in ipairs(commits) do
    local files = vim.tbl_filter(function(f)
      return areas[f.path:match("^([^/]+)/") or ""] == true
    end, c.files)
    if #files > 0 then
      list[#list + 1] = { at = c.at, files = files }
    end
  end
  return list
end

---The commit times of a caller as commits without files, from the same day on as the history of the vault is read.
---@param times integer[]
---@param since string
---@return Tasks.SessionCommit[]
function M.extra(times, since)
  local from = require("tasks_nvim.model").add_days(since, -LEAD_DAYS) or since
  local out = {}
  for _, at in ipairs(times) do
    if os.date("%Y-%m-%d", at) >= from then
      out[#out + 1] = { at = at, files = {} }
    end
  end
  return out
end

---Write into each row (`start`, `end`: days, both included) how many commits its days have (the clock of this machine).
---@param commits Tasks.SessionCommit[]
---@param rows table[]
---@param areas? table<string, boolean>
---@param extra? Tasks.SessionCommit[]  # of a caller (`extra`): counted whatever `areas` says, they have no files
function M.by_rows(commits, rows, areas, extra)
  local per_day = {}
  for _, c in ipairs(vim.list_extend(within(commits, areas), extra or {})) do
    local day = os.date("%Y-%m-%d", c.at) --[[@as string]]
    per_day[day] = (per_day[day] or 0) + 1
  end
  for _, row in ipairs(rows) do
    row.commits = 0
    for day, n in pairs(per_day) do
      if day >= row.start and day <= row["end"] then
        row.commits = row.commits + n
      end
    end
  end
end

---The sessions of the commits that began between `since` and `until`, oldest first.
---@param commits Tasks.SessionCommit[]
---@param opts { gap: integer, since: string, ["until"]: string, areas?: table<string, boolean>, extra?: Tasks.SessionCommit[] }
---@return Tasks.Session[]
function M.group(commits, opts)
  local list = vim.list_extend(within(commits, opts.areas), opts.extra or {})
  table.sort(list, function(a, b)
    return a.at < b.at
  end)
  local out, session, last, seen = {}, nil, nil, {}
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
      seen = {}
      session = {
        start = minute(c.at),
        ["end"] = minute(c.at),
        commits = 0,
        created = 0,
        finished = 0,
        created_ids = {},
        finished_ids = {},
      }
    end
    last = c.at
    local created, finished = changes(c)
    session["end"] = minute(c.at)
    session.commits = session.commits + 1
    session.created = session.created + #created
    session.finished = session.finished + #finished
    name_ids(session, "created_ids", created, seen)
    name_ids(session, "finished_ids", finished, seen)
  end
  close()
  return out
end

---The commits of the vault since shortly before `since`.
---@param root string
---@param since string
---@param opts? { times_only?: boolean }  # `times_only`: without the files of each commit, which cost most of the time.
---@return Tasks.SessionCommit[]|nil commits  # nil: no history to read
---@return boolean|string info                # truncated, or why there is none (`no_git`, `no_repository`, `git_failed`)
function M.read(root, since, opts)
  local from = require("tasks_nvim.model").add_days(since, -LEAD_DAYS)
  local args = {
    "-C",
    root,
    "-c",
    "core.quotepath=off",
    "log",
    "--no-merges",
    "--relative",
    "--format=%x01%ct",
    ("--since=%sT00:00:00"):format(from or since),
    "-n",
    tostring(M.MAX_COMMITS + 1),
  }
  if not (opts and opts.times_only) then
    vim.list_extend(args, { "-M", "--name-status" })
  end
  local cmd = git_cmd.cmd(vim.list_extend(args, { "--", "." }))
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
