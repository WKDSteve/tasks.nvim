---@module 'tasks_nvim.history_events'
-- @scans-data: reads the plan files of the task vault it is given
---@brief The days something was reached: a plan or project finished, a stage of a plan emptied.
---@description
--- Read from the files alone, never from a file time. A finished plan or project is its file in a Backlog, its day the
--- date in the name. A stage is done when a finished task names that `plan:` and `phase:` and no open task anywhere in
--- the vault does; its day is the latest day of those tasks. What is opened again is gone from the answer.
---
--- Not its job: the series of the figures (`history`), the milestone files (`milestones`), the contract document.

local model = require("tasks_nvim.model")
local plans = require("tasks_nvim.plans")
local projects = require("tasks_nvim.projects")

local M = {}

---@class Tasks.HistoryEvent
---@field day string
---@field kind "plan_done"|"phase_done"|"project_done"
---@field id string       # The plan or project; for `phase_done` the plan of the stage.
---@field area string     # The area of that plan or project.
---@field phase? string   # `phase_done` only.
---@field project? string # The project of the plan, when it names one.

---@param text any
---@return string|nil
local function word(text)
  return type(text) == "string" and text ~= "" and text or nil
end

---The events of the window, oldest first (then kind, id, stage).
---@param ctx { root: string, open: Tasks.Task[], finished: table[], since: string, ["until"]: string, areas?: table<string, boolean> }  # `open` and `finished` of the whole vault
---@return Tasks.HistoryEvent[]
function M.collect(ctx)
  local out = {}
  ---@type table<string, string>  # plan id -> project id
  local project_of = {}
  for _, p in ipairs(plans.all({ root = ctx.root }) or {}) do
    project_of[p.id] = word(p.project)
  end
  local function add(event)
    local in_area = ctx.areas == nil or ctx.areas[event.area] == true
    if
      in_area
      and model.is_date(event.day)
      and event.day >= ctx.since
      and event.day <= ctx["until"]
    then
      out[#out + 1] = event
    end
  end
  ---@type table<string, { plan: string, phase: string, day: string }>
  local stages = {}
  local closed = {}
  for _, entry in ipairs(ctx.finished) do
    local item = entry.task
    local kind = projects.finished_kind(item)
    if kind == "plan" or kind == "project" then
      closed[#closed + 1] = { entry = entry, kind = kind }
      if kind == "plan" then
        -- the reader of the task resolved a wikilink; the raw frontmatter has it unresolved
        project_of[item.id] = word(item.project)
      end
    elseif kind == "task" and word(item.plan) and word(item.phase) then
      local key = item.plan .. "\n" .. item.phase
      local stage = stages[key] or { plan = item.plan, phase = item.phase, day = "" }
      if model.is_date(entry.done) and entry.done > stage.day then
        stage.day = entry.done
      end
      stages[key] = stage
    end
  end
  for _, task in ipairs(ctx.open) do
    if word(task.plan) and word(task.phase) then
      stages[task.plan .. "\n" .. task.phase] = nil
    end
  end
  for _, c in ipairs(closed) do
    local item = c.entry.task
    add({
      day = c.entry.done,
      kind = c.kind .. "_done",
      id = item.id,
      area = item.area,
      project = c.kind == "plan" and project_of[item.id] or nil,
    })
  end
  for _, stage in pairs(stages) do
    add({
      day = stage.day,
      kind = "phase_done",
      id = stage.plan,
      area = stage.plan:match("^([^/]+)/") or "",
      phase = stage.phase,
      project = project_of[stage.plan],
    })
  end
  table.sort(out, function(a, b)
    if a.day ~= b.day then
      return a.day < b.day
    end
    if a.kind ~= b.kind then
      return a.kind < b.kind
    end
    if a.id ~= b.id then
      return a.id < b.id
    end
    return (a.phase or "") < (b.phase or "")
  end)
  return out
end

return M
