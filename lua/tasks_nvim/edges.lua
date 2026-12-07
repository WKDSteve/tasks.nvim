---@module 'tasks_nvim.edges'
---@brief What a change of a task's relations would break, asked BEFORE the file is written.
---@description
--- `check` finds a bad `blocked_by`, `after`, `plan` or `phase` after the fact, in files. A front end that writes on
--- behalf of somebody else (an app, an agent) needs the same answer first, so it can refuse the change with a reason
--- instead of writing a file that `check` then reports. The rules are `check`'s, with the same codes:
---
---  - `blocked-by-self` / `after-self`: the task names itself
---  - `blocked-by-dangling` / `after-dangling`: the target exists nowhere (an open task or a finished one counts; a
---    finished blocker is allowed, it only blocks nobody)
---  - `blocked-by-cycle`: the hard edges (with the stage gates of the plan files) would form a circle through the task
---    (a soft `after` edge that closes a circle is not an error: the plan drops it with a warning)
---  - `plan-unknown`: the plan names no plan file (a finished plan is fine)
---  - `plan-phase`: the plan lists stages (`phase_order`) and the phase is not one of them; `check` warns, a change
---    that has not happened yet is refused
---  - `touches-unknown`, `touches-own-plan`, `bad-touches`: `touches` names no plan (open or finished), the task's own
---    plan, or a plan twice (`tasks_nvim.touches`; `check` warns of the own plan, a change is refused)
---  - `project-unknown`: the project names no project file (a finished project is fine); `task-plan-and-project`: the
---    task would have both `plan:` and `project:`; `project-phase`: the project lists stages and the phase is not one
---
--- Pure over one pass of the vault (`plan_scope.shared`); nothing is written. Not its job: the format of the values
--- (`mutate` checks them), the write.

local plan = require("tasks_nvim.plan")
local plan_scope = require("tasks_nvim.plan_scope")

local M = {}

---What a change proposes. A key that is absent is left as it is; an empty list or `false` removes the relation.
---@class Tasks.EdgeProposal
---@field blocked_by? string[]
---@field after? string[]
---@field plan? string|false
---@field project? string|false
---@field phase? string|false
---@field touches? string[]       # the plans the task plays into (an empty list removes the field)

---A task an earlier `new` of the same dry-run request would create: not on disk yet, but a node of the graph.
---@class Tasks.PendingTask
---@field id string
---@field slug string
---@field status string
---@field path string        # Vault path of its file, without `.md` (as a wikilink resolver names it).
---@field blocked_by string[]
---@field after? string[]
---@field plan? string
---@field phase? string

---A plan or project an earlier `plan_new`/`project_new` of the same dry-run request would create.
---@class Tasks.PendingFile
---@field id string
---@field kind "plan"|"project"|"path"
---@field slug string
---@field path string        # Vault path of its file, without `.md` (as a wikilink resolver names it).
---@field phase_order string[]

---@class Tasks.EdgeProblem
---@field code string        # The `check` code of the same fault.
---@field key string         # `blocked_by`, `after`, `plan`, `project` or `phase`.
---@field target? string     # The id, plan or phase that is wrong.
---@field message string
---@field members? string[]  # For a cycle: the tasks on it, the task first.

---@param list string[]
---@param value string
---@return boolean
local function has(list, value)
  return vim.tbl_contains(list, value)
end

---Check a proposed change of the relations of task `id`. With `opts.new` the task does not exist yet (`new` of
---`tasks-ops/1`): the relations are its first ones and `id` is the id it will get. A circle can still run through
---it: an open task may name that id in `blocked_by` already (a dangling blocker), and a hard stage gate then closes
---the circle. Without an `id` the circle is not looked for. `opts.pending` names ids that do not exist on disk yet but
---will before the change is written: the tasks earlier `new` operations of the same dry-run request would create (the
---real run makes them one after the other, so a relation to one of them is not dangling there either, and their own
---relations are edges a circle can run along). `opts.pending_files` does the same for the plans and projects earlier
---`plan_new`/`project_new` operations of that request would create.
---@param id string|nil
---@param proposal Tasks.EdgeProposal
---@param opts { root: string, shared?: Tasks.PlanShared, new?: boolean, pending?: table<string, Tasks.PendingTask>, pending_files?: table<string, Tasks.PendingFile> }
---@return Tasks.EdgeProblem[]|nil problems  # empty: the change breaks nothing
---@return string|nil err
function M.validate(id, proposal, opts)
  local shared = opts.shared
  if not shared then
    local err
    shared, err = plan_scope.shared(opts.root)
    if not shared then
      return nil, tostring(err)
    end
  end
  local index = shared.index
  local task = opts.new and {} or index.open[id]
  if not task then
    return nil, "no such open task: " .. tostring(id)
  end
  ---@type Tasks.EdgeProblem[]
  local problems = {}
  local pending = opts.pending or {}

  ---@param key "blocked_by"|"after"
  ---@param self_code string
  ---@param dangling_code string
  local function targets(key, self_code, dangling_code)
    for _, ref in ipairs(proposal[key] or {}) do
      if id ~= nil and ref == id then
        problems[#problems + 1] = {
          code = self_code,
          key = key,
          target = ref,
          message = key .. " names the task itself",
        }
      elseif not index.open[ref] and not index.is_done(ref) and not pending[ref] then
        problems[#problems + 1] = {
          code = dangling_code,
          key = key,
          target = ref,
          message = key .. " " .. ref .. " does not exist",
        }
      end
    end
  end
  targets("blocked_by", "blocked-by-self", "blocked-by-dangling")
  targets("after", "after-self", "after-dangling")

  -- plan and phase, as the task would have them afterwards
  local plan_id, phase = task.plan, task.phase
  if proposal.plan ~= nil then
    plan_id = proposal.plan or nil
  end
  if proposal.phase ~= nil then
    phase = proposal.phase or nil
  end
  local file
  if plan_id then
    for _, f in ipairs(shared.files) do
      if f.id == plan_id then
        file = f
        break
      end
    end
    local pending_file = (opts.pending_files or {})[plan_id]
    if not file and pending_file and pending_file.kind == "plan" then
      file = pending_file
    end
    -- a finished plan only: a finished task, project or path shares the Backlog but is no plan
    if
      not file
      and proposal.plan ~= nil
      and not require("tasks_nvim.touches").finished_plan_lookup(opts.root)(plan_id)
    then
      problems[#problems + 1] = {
        code = "plan-unknown",
        key = "plan",
        target = plan_id,
        message = "plan " .. plan_id .. " is no plan file (ROADMAP/plans/<slug>.md)",
      }
    end
  end
  if
    file
    and phase
    and #file.phase_order > 0
    and not has(file.phase_order, phase)
    and (proposal.plan ~= nil or proposal.phase ~= nil)
  then
    problems[#problems + 1] = {
      code = "plan-phase",
      key = "phase",
      target = phase,
      message = ("phase '%s' is not in the phase_order of %s (%s)"):format(
        phase,
        plan_id,
        table.concat(file.phase_order, ", ")
      ),
    }
  end

  -- the plans the task plays into (`tasks_nvim.touches`): plans of the vault (open, finished or made earlier in the same
  -- request), not its own plan, each once; `check` says the same of a file
  if proposal.touches ~= nil then
    -- a finished plan only: a finished task, project or path shares the Backlog but is no plan
    local finished_plan = require("tasks_nvim.touches").finished_plan_lookup(opts.root)
    local function is_plan(pid)
      for _, f in ipairs(shared.files) do
        if f.id == pid then
          return true
        end
      end
      local pending_file = (opts.pending_files or {})[pid]
      return (pending_file and pending_file.kind == "plan") or finished_plan(pid)
    end
    for _, p in ipairs(require("tasks_nvim.touches").problems(proposal.touches, plan_id, is_plan)) do
      problems[#problems + 1] = {
        code = p.code,
        key = "touches",
        target = p.target,
        message = p.message,
      }
    end
  end

  -- project: the other way to belong to something, never together with a plan; the phase then is a stage of it
  local project_id = task.project
  if proposal.project ~= nil then
    project_id = proposal.project or nil
  end
  if proposal.project ~= nil or proposal.plan ~= nil then
    if plan_id and project_id then
      problems[#problems + 1] = {
        code = "task-plan-and-project",
        key = proposal.project ~= nil and "project" or "plan",
        target = project_id,
        message = "a task has plan: or project:, not both",
      }
    end
  end
  if project_id and proposal.project ~= nil then
    local project_file
    for _, f in ipairs(shared.projects or {}) do
      if f.id == project_id then
        project_file = f
      end
    end
    local pending_file = (opts.pending_files or {})[project_id]
    if not project_file and pending_file and pending_file.kind == "project" then
      project_file = pending_file
    end
    -- a finished project only: a finished task, plan or path shares the Backlog but is no project
    if
      not project_file
      and not require("tasks_nvim.projects").finished_lookup(opts.root, "project")(project_id)
    then
      problems[#problems + 1] = {
        code = "project-unknown",
        key = "project",
        target = project_id,
        message = "project " .. project_id .. " is no project file (ROADMAP/projects/<slug>.md)",
      }
    end
  end
  if
    project_id
    and not plan_id
    and phase
    and (proposal.project ~= nil or proposal.phase ~= nil)
  then
    local candidates = vim.list_extend({}, shared.projects or {})
    local pending_file = (opts.pending_files or {})[project_id]
    if pending_file and pending_file.kind == "project" then
      candidates[#candidates + 1] = pending_file
    end
    for _, f in ipairs(candidates) do
      if f.id == project_id and #f.phase_order > 0 and not has(f.phase_order, phase) then
        problems[#problems + 1] = {
          code = "project-phase",
          key = "phase",
          target = phase,
          message = ("phase '%s' is not in the phase_order of %s (%s)"):format(
            phase,
            project_id,
            table.concat(f.phase_order, ", ")
          ),
        }
      end
    end
  end

  -- a circle through the task: judged on the whole graph with the change applied
  local changes_graph = proposal.blocked_by ~= nil or proposal.plan ~= nil or proposal.phase ~= nil
  if changes_graph and #problems == 0 and id ~= nil then
    local changed = vim.tbl_extend("force", {}, task)
    changed.id = id
    changed.blocked_by = proposal.blocked_by or task.blocked_by
    changed.plan = plan_id
    changed.phase = phase
    local open = {}
    for _, t in ipairs(shared.open) do
      open[#open + 1] = t.id == id and changed or t
    end
    if opts.new then
      -- the task that is about to be made: a node of the graph like the others
      changed.blocked_by = proposal.blocked_by or {}
      changed.after = proposal.after
      open[#open + 1] = changed
    end
    local pending_ids = vim.tbl_keys(pending)
    table.sort(pending_ids)
    for _, pid in ipairs(pending_ids) do
      if pid ~= id then
        open[#open + 1] = pending[pid]
      end
    end
    local after_index = plan.index(open, index.is_done, shared.files, shared.projects)
    local built = plan.build(open, after_index)
    for _, members in ipairs(built.cycles) do
      if #members > 1 and has(members, id) then
        -- name the circle starting at the task
        local from = 1
        for i, m in ipairs(members) do
          if m == id then
            from = i
          end
        end
        local ordered = {}
        for i = 0, #members - 1 do
          ordered[#ordered + 1] = members[(from - 1 + i) % #members + 1]
        end
        problems[#problems + 1] = {
          code = "blocked-by-cycle",
          key = proposal.blocked_by ~= nil and "blocked_by"
            or (proposal.plan ~= nil and "plan" or "phase"),
          message = "this would form a cycle: " .. table.concat(ordered, " -> "),
          members = ordered,
        }
        break
      end
    end
  end
  return problems, nil
end

---What is wrong with the `touches` of a new task (`touches-unknown`, `touches-own-plan`, `bad-touches`), for the front
---ends that write through `mutate.new` without judging relations (the form of `:Tasks new`, the CLI's `new`): the values
---as typed (ids or wikilinks, comma separated), read as `set` reads them. `own_plan` (as typed) is the task's own plan,
---only to tell `touches-own-plan`; its own faults are not reported here.
---@param touches string|string[]
---@param own_plan? string
---@param opts { root?: string }
---@return Tasks.EdgeProblem[]|nil problems  # empty when the touches are fine
---@return string|nil err                     # a value that is no id or wikilink at all
function M.touches_problems(touches, own_plan, opts)
  local mutate = require("tasks_nvim.mutate")
  local pairs_, perr = mutate.check_patch({ touches = touches }, { root = opts.root })
  if not pairs_ then
    return nil, perr
  end
  -- the own plan only tells `touches-own-plan`: a plan that cannot be read is its own fault, said where it is written
  if own_plan ~= nil then
    vim.list_extend(pairs_, mutate.check_patch({ plan = own_plan }, { root = opts.root }) or {})
  end
  ---@type Tasks.EdgeProposal
  local proposal = {}
  for _, kv in ipairs(pairs_) do
    -- one id comes back as a string, several as a list (as `set` writes them)
    if kv[1] == "touches" and type(kv[2]) == "string" then
      proposal.touches = { kv[2] }
    elseif kv[1] == "touches" and type(kv[2]) == "table" then
      proposal.touches = kv[2]
    elseif kv[1] == "plan" and type(kv[2]) == "string" then
      proposal.plan = kv[2]
    end
  end
  if not proposal.touches then
    return {}, nil
  end
  local problems, err = M.validate(nil, proposal, { root = opts.root, new = true })
  if not problems then
    return nil, err
  end
  local out = {}
  for _, p in ipairs(problems) do
    if p.key == "touches" then
      out[#out + 1] = p
    end
  end
  return out, nil
end

return M
