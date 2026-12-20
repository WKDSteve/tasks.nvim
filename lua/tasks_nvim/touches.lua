---@module 'tasks_nvim.touches'
---@brief The plans a task or a plan plays into: `touches: [plan ids]`.
---@description
--- `touches` says "plays into": a task or a plan names other plans it contributes to without belonging to them. It is
--- the cross-cut over several plans (decision `tasks.nvim/entscheidung-querschnitt-ueber-mehrere-plaene-touches`,
--- 2026-12-06). It never blocks, never keeps a plan open and is never counted among its members: `plan:` stays the one
--- membership, `closes_plan`, `plans.members`, the stages and the critical path do not read it. Circles are allowed (two
--- plans may touch each other), and a finished plan that is touched is no finding.
---
--- This module reads the field (`read`, for `model.parse_text` and `plans.parse`) and judges it for `check`
--- (`problems`). Not its job: the documents, the views, writing the field.

local fsio = require("tasks_nvim.fsio")
local vault = require("tasks_nvim.vault")
local wikilinks = require("tasks_nvim.wikilinks")

local M = {}

---@class Tasks.TouchesRead
---@field ids string[]                                         # the ids as written or resolved (a bare `[[slug]]` as written until it is resolved)
---@field raw string[]                                         # the entries as the file writes them
---@field pending { index: integer, slug: string, raw: string }[]  # bare `[[slug]]` entries: `index` into `ids`

---Read the entries of `touches:` (an id or a wikilink each). A malformed entry is `bad("bad-touches", ...)` and left
---out; a bare `[[slug]]` stays as written in `ids` and is named in `pending`, for the caller to resolve.
---@param list string[]   # the entries, already a list of trimmed strings (`model.field_list`)
---@param bad fun(code: string, msg: string)
---@return Tasks.TouchesRead
function M.read(list, bad)
  local out = { ids = {}, raw = {}, pending = {} }
  for _, entry in ipairs(list) do
    local text = vim.trim(entry)
    local form, value = wikilinks.read(text)
    local id
    if form == "bad" then
      bad("bad-touches", "touches: " .. value)
    elseif form == "id" then
      id = value
    elseif form == "slug" then
      id = text
      out.pending[#out.pending + 1] = { index = #out.ids + 1, slug = value, raw = text }
    else
      local _, slug, err = vault.parse_id(text)
      if err or not slug then
        bad(
          "bad-touches",
          "touches: " .. (err or ("expected <area>/<slug>, got " .. fsio.clean(text)))
        )
      else
        id = text
      end
    end
    out.raw[#out.raw + 1] = text
    if id then
      out.ids[#out.ids + 1] = id
    end
  end
  return out
end

---The ids a value of `touches` names, as a write takes it (`plan_set`): a list or a text split at commas (also in
---brackets), each an id or a wikilink resolved to its id. An id named twice stays twice: `problems` refuses it.
---@param value string[]|string
---@param resolver? Tasks.LinkResolver
---@return string[]|nil ids
---@return string|nil err
function M.ids_of(value, resolver)
  local items = value
  if type(value) ~= "table" then
    local text = vim.trim(tostring(value))
    if text:sub(1, 1) == "[" and text:sub(-1) == "]" and text:sub(1, 2) ~= "[[" then
      text = text:sub(2, -2)
    end
    items = vim.split(text, ",", { plain = true })
  end
  local out = {}
  for _, item in ipairs(items) do
    local text = vim.trim(tostring(item))
    if text ~= "" then
      if text:find("[\r\n]") then
        return nil, "touches: an entry must be one line"
      end
      local id, err = wikilinks.typed_id(text, "touches", resolver)
      if not id then
        return nil, err
      end
      out[#out + 1] = id
    end
  end
  return out, nil
end

---@class Tasks.TouchesProblem
---@field code "bad-touches"|"touches-own-plan"|"touches-unknown"
---@field level "error"|"warn"
---@field target string        # the id the problem is about
---@field message string

---A lookup "is `id` a finished plan": a closed plan file in the Backlog of its area (`projects.finished_kind`), never a
---finished task, project or learning path (they share the Backlog and its id namespace; `projects.finished_lookup`).
---@param root string|nil
---@return fun(id: string): boolean
function M.finished_plan_lookup(root)
  return require("tasks_nvim.projects").finished_lookup(root, "plan")
end

---What is wrong with the `touches` of a task or a plan, for `check`: an id named twice (`bad-touches`), the item's own
---plan or the plan itself (`touches-own-plan`, a warning: it says nothing), an id that is no plan of the vault, open or
---finished (`touches-unknown`). A finished plan is fine; a circle is fine.
---@param ids string[]
---@param own? string            # the task's `plan`, or the plan's own id
---@param is_plan fun(id: string): boolean  # an open plan file or a finished one
---@param self? boolean         # `own` is the plan whose `touches` these are (not a task's plan)
---@return Tasks.TouchesProblem[]
function M.problems(ids, own, is_plan, self)
  local out, seen = {}, {}
  for _, id in ipairs(ids or {}) do
    if seen[id] then
      out[#out + 1] = {
        code = "bad-touches",
        target = id,
        level = "error",
        message = "touches names " .. id .. " twice",
      }
    else
      seen[id] = true
      if own and id == own then
        out[#out + 1] = {
          code = "touches-own-plan",
          target = id,
          level = "warn",
          message = self and ("touches names " .. id .. ", the plan itself")
            or ("touches names " .. id .. ", which is its own plan: plan: already says so"),
        }
      elseif not is_plan(id) then
        out[#out + 1] = {
          code = "touches-unknown",
          target = id,
          level = "error",
          message = "touches " .. id .. ": no plan of that id (open or finished)",
        }
      end
    end
  end
  return out
end

---Per plan the open plans and open tasks whose `touches` name it, and `open`, the open tasks that play into it, each
---once: the ones that name it and the open members of the plans that name it. Derived, never written; only for a plan
---somebody names. The one reading behind `plans[].touched_by` of the contract and the plan view.
---@param files { id: string, touches?: string[] }[]   # the plan files
---@param open Tasks.Task[]                            # the open tasks
---@return table<string, { plans: string[], tasks: string[], open: integer }>
function M.touched_by(files, open)
  local plans_of, tasks_of = {}, {}
  for _, f in ipairs(files) do
    for _, pid in ipairs(f.touches or {}) do
      if pid ~= f.id then
        plans_of[pid] = plans_of[pid] or {}
        plans_of[pid][f.id] = true
      end
    end
  end
  for _, t in ipairs(open) do
    for _, pid in ipairs(t.touches or {}) do
      if pid ~= t.plan then
        tasks_of[pid] = tasks_of[pid] or {}
        tasks_of[pid][t.id] = true
      end
    end
  end
  local members = {}
  for _, t in ipairs(open) do
    if t.plan then
      members[t.plan] = members[t.plan] or {}
      members[t.plan][#members[t.plan] + 1] = t.id
    end
  end
  local out = {}
  for _, f in ipairs(files) do
    local by_plans, by_tasks = plans_of[f.id], tasks_of[f.id]
    if by_plans or by_tasks then
      local plan_ids = vim.tbl_keys(by_plans or {})
      local task_ids = vim.tbl_keys(by_tasks or {})
      table.sort(plan_ids)
      table.sort(task_ids)
      local counted = vim.deepcopy(by_tasks or {})
      for _, pid in ipairs(plan_ids) do
        for _, tid in ipairs(members[pid] or {}) do
          counted[tid] = true
        end
      end
      out[f.id] = { plans = plan_ids, tasks = task_ids, open = vim.tbl_count(counted) }
    end
  end
  return out
end

return M
