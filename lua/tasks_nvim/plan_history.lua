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
--- A task finished as "belongs to another one" or "not applicable" is finished here too.
---
--- The day of a commit is the day of its committer time on this machine (the clock `model.today` reads). Only reads.
--- Not its job: the readiness of the tasks (`plan`), the pace and the forecast (`plan_compare`), the series per area
--- (`history`), the output (`cli_contract`).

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

---`git` in `dir`, or nil and what it said.
---@param dir string
---@param args string[]
---@param stdin? string
---@return string|nil stdout
---@return string|nil err
local function git(dir, args, stdin)
  local cmd = { "-C", dir, "--literal-pathspecs", "-c", "core.quotepath=off" }
  local ok, res = pcall(function()
    return vim
      .system(git_cmd.cmd(vim.list_extend(cmd, args)), { text = true, stdin = stdin })
      :wait(M.TIMEOUT_MS)
  end)
  if not ok then
    return nil, "git cannot be started"
  end
  if res.code == 124 then
    return nil, ("git %s took longer than %d s"):format(args[1], M.TIMEOUT_MS / 1000)
  end
  if proc.code(res) ~= 0 then
    return nil, ("git %s failed"):format(args[1])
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

---When each file first had what is asked for: the plan files the file itself, the task files the line of the plan.
---@param root string
---@param id string
---@param plan_files string[]
---@param task_files string[]
---@return table<string, integer>|nil first  # file -> committer time
---@return string|nil err
local function first_commits(root, id, plan_files, task_files)
  local shallow, serr = git(root, { "rev-parse", "--is-shallow-repository" })
  if not shallow then
    return nil, serr == "git cannot be started" and serr or "the vault is in no git repository"
  end
  if vim.trim(shallow) == "true" then
    return nil, "the clone is shallow, its history is cut off"
  end
  local is_plan = {}
  for _, f in ipairs(plan_files) do
    is_plan[f] = true
  end
  -- the paths go through stdin: a plan of a hundred tasks is longer than a command line of Windows may be
  local paths = vim.list_extend(vim.list_slice(plan_files, 1), task_files)
  local out, err = git(root, {
    "log",
    "--stdin",
    "--relative",
    "--no-renames",
    "--no-ext-diff",
    "--no-textconv",
    "--no-color",
    "--src-prefix=a/",
    "--dst-prefix=b/",
    "--format=commit %ct",
    "-p",
    "-U0",
  }, "HEAD\n--\n" .. table.concat(paths, "\n") .. "\n")
  if not out then
    return nil, err
  end
  local first, time, file = {}, nil, nil
  -- newest first: what is written last is the oldest commit
  for line in vim.gsplit(out, "\n", { plain = true }) do
    local at = line:match("^commit (%d+)$")
    if at then
      time, file = tonumber(at), nil
    elseif line:sub(1, 6) == "+++ b/" then
      -- git puts a tab behind a name with a blank in it
      file = line:sub(7):gsub("\t$", "")
      if is_plan[file] then
        first[file] = time
      end
    elseif file and not is_plan[file] and line:sub(1, 6) == "+plan:" then
      if names_plan(line:sub(7), id) then
        first[file] = time
      end
    end
  end
  return first, nil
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
---@return { id: string, area: string, slug: string, path: string, title: string, phase_order: string[] }|nil plan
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

---The figures of a plan.
---@param id string  # `<area>/<slug>`, an open or a finished plan
---@param opts? { root?: string, today?: string }
---@return Tasks.PlanHistory|nil
---@return string|nil err
function M.of(id, opts)
  opts = opts or {}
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

  ---@type { state: "done"|"doing"|"open", phase: string, files: string[] }[]
  local members = {}
  local held = claims.valid(root)
  for _, t in ipairs(plans.members(id, all)) do
    if t.location == "roadmap" then
      members[#members + 1] = {
        state = claims.shown_status(t.status, held[t.id]) == "doing" and "doing" or "open",
        phase = t.phase or "",
        files = files_of(root, t, "tasks"),
      }
    end
  end
  for _, t in ipairs(plans.members(id, projects.finished_items({ root = root }))) do
    if projects.finished_kind(t) == "task" then
      members[#members + 1] =
        { state = "done", phase = t.phase or "", files = files_of(root, t, "tasks") }
    end
  end

  local plan_files, task_files = files_of(root, file, "plans"), {}
  for _, m in ipairs(members) do
    vim.list_extend(task_files, m.files)
  end
  local first, why = first_commits(root, id, plan_files, task_files)
  local today = opts.today or model.today()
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
  for _, m in ipairs(members) do
    by_phase[m.phase] = by_phase[m.phase] or zero()
    local joined = first
      and ((first_day(m.files, first) or today) <= start and "at_start" or "added")
    for _, f in ipairs({ sum, by_phase[m.phase] }) do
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
    finished = finished == true,
    start = start,
    history = first ~= nil,
    why = why,
    figures = sum,
    stages = vim.tbl_map(function(phase)
      return vim.tbl_extend("force", { phase = phase }, by_phase[phase])
    end, order),
  }
end

return M
