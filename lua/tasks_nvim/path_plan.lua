---@module 'tasks_nvim.path_plan'
---@brief A learning path as part of a plan: its `plan:` and `phase:`, and what a plan says about its learning paths.
---@description
--- A path may name the plan whose work it prepares (`plan: <area>/<slug>`, at most one) and the stage it belongs to
--- (`phase: <word>`). The stage is one of the plan's `phase_order` when the path names a plan, else one of its
--- project's. `plan:` and `project:` may stand together: a curriculum orders the knowledge, the plan orders the work.
---
--- A path is no task of the plan. It counts apart: the tasks, days and progress of the plan stay as they are, an open
--- path of an earlier stage is a hint and holds nothing back, and it does not keep the plan open (finishing the plan
--- names it; the path stays open and keeps its reference). A project counts only the paths that name it themselves.
---
--- Not its job: writing the file (`tasks_nvim.plans`), the tree and its progress (`lernbaum`, `lernlevel`).

require("tasks_nvim.@types")

local model = require("tasks_nvim.model")
local vault = require("tasks_nvim.vault")
local wikilinks = require("tasks_nvim.wikilinks")

local M = {}

---Read `plan:` and `phase:` of a path file into `file` (`plan`, `plan_raw`, `phase`).
---@param meta table<string, any>
---@param file Tasks.PlanFile
---@param bad fun(code: string, message: string)
---@param resolver? Tasks.LinkResolver
function M.read(meta, file, bad, resolver)
  local plan = model.field_text(meta.plan, "plan", bad)
  if plan then
    local raw = vim.trim(plan)
    file.plan_raw = raw
    local kind, value = wikilinks.read(raw)
    if kind == "bad" then
      bad("plan-bad-plan", "plan: " .. value)
    elseif kind == "slug" then
      local ids = resolver and resolver.candidates(value) or {}
      if #ids == 1 then
        file.plan = ids[1]
      else
        file.link_problems = file.link_problems or {}
        table.insert(file.link_problems, {
          code = #ids == 0 and "wikilink-dangling" or "wikilink-ambiguous",
          field = "plan",
          raw = raw,
          candidates = vim.list_slice(ids, 1),
        })
      end
    else
      local _, slug, err = vault.parse_id(value)
      if err or not slug then
        bad("plan-bad-plan", "plan: " .. (err or ("expected <area>/<slug>, got " .. value)))
      else
        file.plan = value
      end
    end
  end
  local phase = model.field_text(meta.phase, "phase", bad)
  if phase then
    local err = vault.slug_error("phase", phase)
    if err then
      bad("bad-phase", err)
    else
      file.phase = phase
    end
  end
end

---@class Tasks.PathPlanProblem
---@field code "path-plan-unknown"|"path-plan-done"|"path-phase-unknown"|"path-phase-without-plan"
---@field key "plan"|"phase"
---@field target string
---@field message string

---What is wrong with the plan and the stage a path names; nil when nothing is. `path-plan-done` is a hint for a file
---that is there (its plan was finished before it) and a refusal only for a new reference.
---@param rel { plan?: string, plan_raw?: string, project?: string, project_raw?: string, phase?: string }
---@param look { plan: fun(id: string): { phase_order?: string[] }|nil, project: fun(id: string): { phase_order?: string[] }|nil, finished_plan: fun(id: string): boolean }
---@return Tasks.PathPlanProblem|nil
function M.problem(rel, look)
  local host_id, host = nil, nil
  if rel.plan then
    host_id, host = rel.plan, look.plan(rel.plan)
    if not host then
      local done = look.finished_plan(rel.plan)
      return {
        code = done and "path-plan-done" or "path-plan-unknown",
        key = "plan",
        target = rel.plan,
        message = done and ("plan " .. rel.plan .. " is finished, the learning path is still open")
          or ("no such open plan: " .. rel.plan),
      }
    end
  elseif rel.plan_raw then
    return nil -- a plan that could not be read or resolved has its own finding
  elseif rel.project then
    host_id, host = rel.project, look.project(rel.project)
  elseif rel.phase and not rel.project_raw then
    return {
      code = "path-phase-without-plan",
      key = "phase",
      target = rel.phase,
      message = "phase "
        .. rel.phase
        .. " names a stage of a plan or project, but the learning path names neither",
    }
  end
  local order = host and host.phase_order or {}
  if rel.phase and #order > 0 and not vim.tbl_contains(order, rel.phase) then
    return {
      code = "path-phase-unknown",
      key = "phase",
      target = rel.phase,
      message = ("phase '%s' is not in the phase_order of %s (%s)"):format(
        rel.phase,
        host_id,
        table.concat(order, ", ")
      ),
    }
  end
  return nil
end

---The lookups `problem` asks, on the files of the vault.
---@param root string
---@return { plan: fun(id: string): Tasks.PlanFile|nil, project: fun(id: string): Tasks.PlanFile|nil, finished_plan: fun(id: string): boolean }
function M.lookup(root)
  return {
    plan = function(id)
      return (require("tasks_nvim.plans").find(id, { root = root }))
    end,
    project = function(id)
      return (require("tasks_nvim.projects").find(id, { root = root }))
    end,
    finished_plan = require("tasks_nvim.projects").finished_lookup(root, "plan"),
  }
end

---The open learning paths of a plan, by id. A path whose status is `done` but still lies in `ROADMAP/paths/` is open.
---@param plan_id string
---@param path_files Tasks.PlanFile[]
---@return Tasks.PlanFile[]
function M.of_plan(plan_id, path_files)
  local out = {}
  for _, f in ipairs(path_files) do
    if f.plan == plan_id then
      out[#out + 1] = f
    end
  end
  table.sort(out, function(a, b)
    return a.id < b.id
  end)
  return out
end

---@class Tasks.PlanPaths
---@field total integer     # The learning paths of the plan, open and finished.
---@field done integer      # The finished ones.
---@field percent integer   # Their mean progress (a finished one counts 100 %), as `projects.rollup` counts it.
---@field open string[]     # The ids of the open ones.
---@field earlier string[]  # The open ones (not parked) of a stage before the first one with an open task: a hint.

---What the learning paths of a plan amount to; nil for a plan without any, so such a plan reads as before.
---@param plan Tasks.PlanFile
---@param ctx { paths: Tasks.PlanFile[], finished: Tasks.Task[], open: Tasks.Task[] }  # open paths, Backlog items, open tasks
---@return Tasks.PlanPaths|nil
function M.rollup(plan, ctx)
  local projects = require("tasks_nvim.projects")
  local rank = {}
  for i, name in ipairs(plan.phase_order or {}) do
    rank[name] = i
  end
  -- the stage the work stands in: the first one that has an open task
  local now
  for _, t in ipairs(ctx.open) do
    local r = t.plan == plan.id and t.status ~= "done" and t.phase and rank[t.phase] or nil
    if r and (not now or r < now) then
      now = r
    end
  end
  local out = { total = 0, done = 0, percent = 0, open = {}, earlier = {} }
  local sum = 0
  for _, f in ipairs(M.of_plan(plan.id, ctx.paths)) do
    out.total = out.total + 1
    out.open[#out.open + 1] = f.id
    sum = sum + projects.path_row(f).percent
    local r = f.phase and rank[f.phase]
    if now and r and r < now and f.status ~= "parked" then
      out.earlier[#out.earlier + 1] = f.id
    end
  end
  for _, item in ipairs(ctx.finished) do
    if item.plan == plan.id and projects.finished_kind(item) == "path" then
      out.total, out.done, sum = out.total + 1, out.done + 1, sum + 100
    end
  end
  if out.total == 0 then
    return nil
  end
  out.percent = math.floor(sum / out.total)
  return out
end

return M
