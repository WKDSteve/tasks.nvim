---@module 'tasks_nvim.plan_history'
---@brief How a plan grew: its tasks at the start, those that came later, the finished ones, per stage.
---@description
--- The members are those of today: the open tasks with `plan: <id>` and the finished ones in the Backlogs. When each of
--- them joined is not in its file; it is in the history of the vault's repository, as the first commit whose text of
--- the task file has the line `plan: <id>` (an id or a wikilink, quoted or not).
---
---  - the start of the plan is the DAY of the first commit of its plan file: whoever makes a plan writes its tasks in
---    the commits right after, so a task that joined on that day (or before it) was there at the start;
---  - a task whose line no commit has yet joined today; a plan file that is not committed starts today;
---  - a task that was a member once and is none any more is not counted: the figures add up to the members of today;
---  - a task or a plan that changed its id (another area) joined under the new id: with the commit of the move;
---  - without a history to read (no repository, no git, a shallow clone) only today's figures are given, and why.
---
--- A task finished as "belongs to another one" or "not applicable" is finished here too; a parked one is open.
---
--- `M.series` gives the same members over time: a point for every day on which the plan grew or a task was finished.
---
--- The day of a commit is the day of its committer time on this machine (the clock `model.today` reads). Only reads.
--- Not its job: the readiness of the tasks (`plan`), the pace and the forecast (`plan_compare`), the series per area
--- (`history`), the output (`cli_contract`, `contract`).

local git_cmd = require("tasks_nvim.git_cmd")
local backlog_cache = require("tasks_nvim.backlog_cache")
local claims = require("tasks_nvim.claims")
local fsio = require("tasks_nvim.fsio")
local model = require("tasks_nvim.model")
local plans = require("tasks_nvim.plans")
local proc = require("tasks_nvim.proc")
local projects = require("tasks_nvim.projects")
local scan = require("tasks_nvim.scan")
local vault = require("tasks_nvim.vault")
local wikilinks = require("tasks_nvim.wikilinks")

local M = {}

---How long one question to git may take.
M.TIMEOUT_MS = 60000

---Up to this many folders are named to git; with more it reads the whole history (measured on a vault of 12 400
---commits: 0.3 s for 2 folders, 1.0 s for 14, 3.7 s for 48, 1.2 s without any).
M.MAX_FOLDERS = 12

---@class Tasks.PlanFigures
---@field total integer
---@field at_start? integer  # Only with a history.
---@field added? integer     # Came later; only with a history. `at_start + added == total`.
---@field done integer
---@field doing integer      # Begun or claimed.
---@field open integer       # Neither finished nor begun. `done + doing + open == total`.

---@class Tasks.PlanStage : Tasks.PlanFigures
---@field phase string       # "" for the tasks without a stage.

---@class Tasks.PlanHistory
---@field id string
---@field title string
---@field finished boolean   # The plan is finished (its file lies in the Backlog).
---@field start? string      # The day of the first commit of the plan file.
---@field history boolean    # The joining days are known.
---@field why? string        # Why they are not.
---@field figures Tasks.PlanFigures
---@field stages Tasks.PlanStage[]  # In the order of `phase_order`, then other stages by name, then "".

---@alias Tasks.PlanNoHistory "no_git"|"no_repository"|"shallow"|"git_failed"

---@class Tasks.PlanPoint
---@field day string
---@field total integer
---@field done integer

---@class Tasks.PlanSeries
---@field id string
---@field title string
---@field finished boolean
---@field start string         # The day of the first point.
---@field closed? string       # The day a finished plan was finished.
---@field basis "git"|"created" # What the day a task joined on is read from.
---@field unavailable? Tasks.PlanNoHistory  # Why it is not git.
---@field undated integer      # Finished tasks without a day: in `total` of the points, never in `done`.
---@field points Tasks.PlanPoint[]  # Oldest first, one per day on which a figure changed, and the last day.
---@field errors string[]      # What could not be read.

---@class Tasks.PlanMember
---@field task Tasks.Task
---@field state "done"|"doing"|"open"
---@field files string[]

---`git` in `dir`, or nil and what it said.
---@param dir string
---@param args string[]
---@param stdin? string
---@param bytes? boolean  # The answer as it is (else `\r\n` becomes `\n`).
---@return string|nil stdout
---@return string|nil err
---@return Tasks.PlanNoHistory|nil code
local function git(dir, args, stdin, bytes)
  local cmd = { "-C", dir, "--literal-pathspecs", "-c", "core.quotepath=off" }
  local ok, res = pcall(function()
    return vim
      .system(git_cmd.cmd(vim.list_extend(cmd, args)), { text = not bytes, stdin = stdin })
      :wait(M.TIMEOUT_MS)
  end)
  if not ok then
    return nil, "git cannot be started", "no_git"
  end
  if res.code == 124 then
    return nil, ("git %s took longer than %d s"):format(args[1], M.TIMEOUT_MS / 1000), "git_failed"
  end
  if proc.code(res) ~= 0 then
    return nil, ("git %s failed"):format(args[1]), "git_failed"
  end
  return res.stdout or "", nil
end

---The files a task or plan may have had under its id, relative to the vault: where it lies and, for a finished one,
---where it lay while it was open (both forms).
---@param root string
---@param item { area: string, slug: string, path: string }
---@param folder "tasks"|"plans"
---@return string[]
local function files_of(root, item, folder)
  local base = ("%s/ROADMAP/%s/%s"):format(item.area, folder, item.slug)
  local out = { base .. ".md", ("%s/%s.md"):format(base, item.slug) }
  local now = fsio.norm(item.path):sub(#fsio.norm(root) + 2)
  if not vim.tbl_contains(out, now) then
    out[#out + 1] = now
  end
  return out
end

---Whether the value of a `plan:` line names the plan `id`.
---@param raw string
---@param id string
---@return boolean
local function names_plan(raw, id)
  local text = vim.trim(raw)
  text = text:match('^"(.*)"$') or text:match("^'(.*)'$") or text
  local kind, value = wikilinks.read(vim.trim(text))
  if kind == "slug" then
    return value == id:match("([^/]+)$")
  end
  return kind ~= "bad" and value == id
end

---The folder of an area a task or plan file lies in (`<area>/ROADMAP/tasks`, `<area>/Backlog`), or the file itself.
---@param file string
---@return string
local function folder_of(file)
  return file:match("^(.-/ROADMAP/%a+)/") or file:match("^(.-/Backlog)/") or file
end

---Whether a text has a line `plan: <id>`.
---@param text string
---@param id string
---@return boolean
local function has_plan(text, id)
  for raw in ("\n" .. text):gmatch("\nplan:([^\n]*)") do
    if names_plan(raw, id) then
      return true
    end
  end
  return false
end

---Which of the versions (blobs) of files name the plan.
---@param root string
---@param id string
---@param oids string[]
---@return table<string, boolean>|nil named
---@return string|nil err
---@return Tasks.PlanNoHistory|nil code
local function naming(root, id, oids)
  local named = {}
  if #oids == 0 then
    return named
  end
  local out, err, code =
    git(root, { "cat-file", "--batch", "--buffer" }, table.concat(oids, "\n") .. "\n", true)
  if not out then
    return nil, err, code
  end
  local pos = 1
  while pos <= #out do
    -- `<oid> blob <size>`, a newline, the text, a newline
    local _, stop, oid, size = out:find("^(%x+) blob (%d+)\n", pos)
    if not stop then
      return nil, "git cat-file lacks a version of a file", "git_failed"
    end
    named[oid] = has_plan(out:sub(stop + 1, stop + tonumber(size)), id)
    pos = stop + tonumber(size) + 2
  end
  return named
end

---When each file first had what is asked for: the plan files the file itself, the task files the line of the plan.
---
---One question for the names and versions of the files, a second one for the texts of those that matter. Asking for
---the patches of the files took 15 s for a plan of 325 tasks: git compares every path of a commit with every path asked
---for, and a task has three. Folders are few; beyond `M.MAX_FOLDERS` of them the whole history is cheaper.
---@param root string
---@param id string
---@param plan_files string[]
---@param task_files string[]
---@return table<string, integer>|nil first  # file -> committer time
---@return string|nil err
---@return Tasks.PlanNoHistory|nil code
local function first_commits(root, id, plan_files, task_files)
  local shallow, serr, scode = git(root, { "rev-parse", "--is-shallow-repository" })
  if not shallow then
    if scode == "no_git" then
      return nil, serr, scode
    end
    return nil, "the vault is in no git repository", "no_repository"
  end
  if vim.trim(shallow) == "true" then
    return nil, "the clone is shallow, its history is cut off", "shallow"
  end

  ---@type table<string, "plan"|"task">
  local wanted = {}
  local folders, seen = {}, {}
  for kind, files in pairs({ plan = plan_files, task = task_files }) do
    for _, f in ipairs(files) do
      wanted[f] = kind
      local folder = folder_of(f)
      if not seen[folder] then
        seen[folder] = true
        folders[#folders + 1] = folder
      end
    end
  end
  local args = {
    "log",
    "--relative",
    "--no-renames",
    "--raw",
    "--no-abbrev",
    "--no-color",
    "--format=commit %ct",
    "HEAD",
  }
  if #folders <= M.MAX_FOLDERS then
    args[#args + 1] = "--"
    vim.list_extend(args, folders)
  end
  local out, err, code = git(root, args)
  if not out then
    return nil, err, code
  end

  local versions, oids, known, time = {}, {}, {}, nil
  for line in out:gmatch("[^\n]+") do
    if line:byte(1) == 58 then
      -- `:<mode> <mode> <oid> <oid> <status>`, a tab, the name; a regular file only, and not one that went away
      local oid, file = line:match("^:%d+ 100%d+ %x+ (%x+) %a\t(.+)$")
      if oid and wanted[file] then
        versions[#versions + 1] = { file = file, oid = oid, time = time }
        if wanted[file] == "task" and not known[oid] then
          known[oid] = true
          oids[#oids + 1] = oid
        end
      end
    else
      time = tonumber(line:match("^commit (%d+)$")) or time
    end
  end
  local named, nerr, ncode = naming(root, id, oids)
  if not named then
    return nil, nerr, ncode
  end
  local first = {}
  -- newest first: what is written last is the oldest commit
  for _, v in ipairs(versions) do
    if wanted[v.file] == "plan" or named[v.oid] then
      first[v.file] = v.time
    end
  end
  return first
end

---The earliest of the times the files have, as a day.
---@param files string[]
---@param first table<string, integer>
---@return string|nil
local function first_day(files, first)
  local at
  for _, f in ipairs(files) do
    if first[f] and (not at or first[f] < at) then
      at = first[f]
    end
  end
  return at and os.date("%Y-%m-%d", at) --[[@as string]] or nil
end

---The plan file `id` names, open or finished.
---@param root string
---@param id string
---@return { id: string, area: string, slug: string, path: string, title: string, created?: string, phase_order: string[] }|nil plan
---@return boolean|string finished  # Whether it is finished, or why there is none.
local function plan_of(root, id)
  local open, err = plans.find(id, { root = root })
  if open then
    return open, false
  end
  local area = vault.parse_id(id)
  if area and vault.has_area(root, area) then
    for _, item in ipairs(backlog_cache.tasks(root, area) or {}) do
      if item.id == id and projects.finished_kind(item) == "plan" then
        return {
          id = id,
          area = item.area,
          slug = item.slug,
          path = item.path,
          title = item.title,
          created = item.created,
          phase_order = plans.from_file(item.path, {
            area = item.area,
            slug = item.slug,
            location = "backlog",
          }).phase_order,
        },
          true
      end
    end
  end
  return nil, tostring(err)
end

---A plan with its members of today and when their files came.
---@param id string
---@param opts { root?: string, today?: string }
---@return { file: table, finished: boolean, members: Tasks.PlanMember[], plan_files: string[], first: table<string, integer>|nil, why: string|nil, code: Tasks.PlanNoHistory|nil, today: string, errors: string[] }|nil
---@return string|nil err
local function load(id, opts)
  local root, rerr = vault.root(opts)
  if not root then
    return nil, tostring(rerr)
  end
  local file, finished = plan_of(root, id)
  if not file then
    return nil, finished --[[@as string]]
  end
  local all, serr = scan.all({ root = root })
  if not all then
    return nil, tostring(serr)
  end

  ---@type Tasks.PlanMember[]
  local members = {}
  local held = claims.valid(root)
  for _, t in ipairs(plans.members(id, all)) do
    if t.location == "roadmap" then
      members[#members + 1] = {
        task = t,
        state = claims.shown_status(t.status, held[t.id]) == "doing" and "doing" or "open",
        files = files_of(root, t, "tasks"),
      }
    end
  end
  for _, t in ipairs(plans.members(id, projects.finished_items({ root = root }))) do
    if projects.finished_kind(t) == "task" then
      members[#members + 1] = { task = t, state = "done", files = files_of(root, t, "tasks") }
    end
  end

  local plan_files, task_files = files_of(root, file, "plans"), {}
  for _, m in ipairs(members) do
    vim.list_extend(task_files, m.files)
  end
  local first, why, code = first_commits(root, id, plan_files, task_files)
  return {
    file = file,
    finished = finished == true,
    members = members,
    plan_files = plan_files,
    first = first,
    why = why,
    code = code,
    today = opts.today or model.today(),
    errors = type(serr) == "table" and serr or {},
  }
end

---The figures of a plan.
---@param id string  # `<area>/<slug>`, an open or a finished plan
---@param opts? { root?: string, today?: string }
---@return Tasks.PlanHistory|nil
---@return string|nil err
function M.of(id, opts)
  local plan, err = load(id, opts or {})
  if not plan then
    return nil, err
  end
  local file, first, today, plan_files = plan.file, plan.first, plan.today, plan.plan_files
  local start = first and (first_day(plan_files, first) or today) or nil

  ---@return Tasks.PlanFigures
  local function zero()
    local known = first and 0 or nil
    return { total = 0, at_start = known, added = known, done = 0, doing = 0, open = 0 }
  end
  local sum, by_phase = zero(), {}
  for _, phase in ipairs(file.phase_order) do
    by_phase[phase] = zero()
  end
  for _, m in ipairs(plan.members) do
    local phase = m.task.phase or ""
    by_phase[phase] = by_phase[phase] or zero()
    local joined = first
      and ((first_day(m.files, first) or today) <= start and "at_start" or "added")
    for _, f in ipairs({ sum, by_phase[phase] }) do
      f.total = f.total + 1
      f[m.state] = f[m.state] + 1
      if joined then
        f[joined] = f[joined] + 1
      end
    end
  end

  local order, listed = {}, { [""] = true }
  for _, phase in ipairs(file.phase_order) do
    if not listed[phase] then
      listed[phase] = true
      order[#order + 1] = phase
    end
  end
  local others = vim.tbl_filter(function(phase)
    return not listed[phase]
  end, vim.tbl_keys(by_phase))
  table.sort(others)
  vim.list_extend(order, others)
  if by_phase[""] then
    order[#order + 1] = ""
  end
  return {
    id = id,
    title = file.title,
    finished = plan.finished,
    start = start,
    history = first ~= nil,
    why = plan.why,
    figures = sum,
    stages = vim.tbl_map(function(phase)
      return vim.tbl_extend("force", { phase = phase }, by_phase[phase])
    end, order),
  }
end

---The day in the name of a finished file, or of its folder.
---@param path string
---@return string|nil
local function done_day(path)
  return model.done_date(path) or model.done_date(vim.fs.dirname(path))
end

---How many tasks a plan had and how many of them were finished, day by day. The days a task joined on are those of
---`M.of`; without a history they are the `created` of the files. A task that is older than the plan counts from the
---first day of the plan, one finished before it joined from the day it joined on: `done` never exceeds `total`, and
---neither ever falls.
---@param id string  # `<area>/<slug>`, an open or a finished plan
---@param opts? { root?: string, today?: string }
---@return Tasks.PlanSeries|nil
---@return string|nil err
function M.series(id, opts)
  local plan, err = load(id, opts or {})
  if not plan then
    return nil, err
  end
  local first, today = plan.first, plan.today
  local closed = plan.finished and done_day(plan.file.path) or nil

  ---@param files string[]
  ---@param created string|nil
  ---@return string|nil
  local function came(files, created)
    if first then
      return first_day(files, first) or today
    end
    return model.is_date(created) and created or nil
  end
  -- A day after today is a clock or a slip of the pen: it counts as today.
  local function within(day, from)
    return day < from and from or (day > today and today or day)
  end

  local start = came(plan.plan_files, plan.file.created)
  if not start then
    for _, m in ipairs(plan.members) do
      local day = came(m.files, m.task.created)
      if day and (not start or day < start) then
        start = day
      end
    end
  end
  start = start and start < today and start or today

  local joined, ended, undated = {}, {}, 0
  for _, m in ipairs(plan.members) do
    local day = within(came(m.files, m.task.created) or start, start)
    joined[day] = (joined[day] or 0) + 1
    if m.state == "done" then
      local done = done_day(m.task.path)
      if done then
        done = within(done, day)
        ended[done] = (ended[done] or 0) + 1
      else
        undated = undated + 1
      end
    end
  end

  local days = { [start] = true, [closed and within(closed, start) or today] = true }
  for _, set in ipairs({ joined, ended }) do
    for day in pairs(set) do
      days[day] = true
    end
  end
  local order = vim.tbl_keys(days)
  table.sort(order)
  local points, total, done = {}, 0, 0
  for _, day in ipairs(order) do
    total, done = total + (joined[day] or 0), done + (ended[day] or 0)
    points[#points + 1] = { day = day, total = total, done = done }
  end
  return {
    id = id,
    title = plan.file.title,
    finished = plan.finished,
    start = start,
    closed = closed,
    basis = first and "git" or "created",
    unavailable = not first and (plan.code or "git_failed") or nil,
    undated = undated,
    points = points,
    errors = plan.errors,
  }
end

return M
