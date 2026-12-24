---@module 'tasks_nvim.includes'
---@brief Projects that are parts of an overview project: `includes: [<area>/<project>, ...]` in the overview's file.
---@description
--- The overview project owns the relation; the projects it includes stay unchanged and may be part of several
--- overviews. An included project may include others itself. The figures of an overview are those of the learning paths
--- of all projects below it and its own, each path once (`sum`). `includes` is no order: what comes first is said by
--- `requires` (`tasks_nvim.requires`).
---
--- This module reads the field (`read`, called by `plans.parse`), knows every project of the vault and what it includes
--- (`index`), walks down (`below`) and up (`above`), finds circles (`cycles`) and says what is wrong with a list a write
--- would set (`problems`).
---
--- Not its job: `check`'s findings, the overview table (`tasks_nvim.projects`).

local fsio = require("tasks_nvim.fsio")
local vault = require("tasks_nvim.vault")
local wikilinks = require("tasks_nvim.wikilinks")

local M = {}

---Read `includes` of a project file into `plan.includes` (ids, each once). A plan or path must not have it. `bad` takes
---the codes with the `plan-` prefix (`plans.parse` turns them into `path-...` / `project-...`).
---@param meta table
---@param plan Tasks.PlanFile
---@param bad fun(code: string, msg: string)
---@param resolver? Tasks.LinkResolver
function M.read(meta, plan, bad, resolver)
  if meta.includes == nil then
    return
  end
  if plan.kind ~= "project" then
    bad("plan-includes", "includes: only a project includes other projects")
    return
  end
  local seen = {}
  plan.includes = {}
  for _, raw in ipairs(require("tasks_nvim.model").field_list(meta.includes, "includes", bad)) do
    raw = vim.trim(raw)
    local kind, value = wikilinks.read(raw)
    local id
    if kind == "bad" then
      bad("plan-bad-includes", "includes: " .. value)
    elseif kind == "slug" then
      local ids = resolver and resolver.candidates(value) or {}
      if #ids == 1 then
        id = ids[1]
      else
        plan.link_problems = plan.link_problems or {}
        table.insert(plan.link_problems, {
          code = #ids == 0 and "wikilink-dangling" or "wikilink-ambiguous",
          field = "includes",
          raw = raw,
          candidates = vim.list_slice(ids, 1),
        })
      end
    else
      local _, slug, err = vault.parse_id(value)
      if err or not slug then
        bad(
          "plan-bad-includes",
          "includes: " .. (err or ("expected <area>/<slug>, got " .. fsio.clean(value)))
        )
      else
        id = value
      end
    end
    if id and seen[id] then
      bad("plan-bad-includes", "includes names " .. id .. " twice")
    elseif id then
      seen[id] = true
      plan.includes[#plan.includes + 1] = id
    end
  end
end

---@class Tasks.IncludesItem
---@field id string
---@field title string
---@field status string
---@field done boolean
---@field includes string[]
---@field file? Tasks.PlanFile  # The open file (absent for a finished one).

---@alias Tasks.IncludesIndex table<string, Tasks.IncludesItem>

---Whether any of the project files includes others: only then is an index worth making.
---@param files Tasks.PlanFile[]
---@return boolean
function M.any(files)
  for _, f in ipairs(files) do
    if f.includes and #f.includes > 0 then
      return true
    end
  end
  return false
end

---Every project of the vault by id, open (their files) and finished (the Backlogs), with what it includes.
---`opts.projects` and `opts.finished` take lists read already.
---@param opts { root?: string, projects?: Tasks.PlanFile[], finished?: Tasks.Task[] }
---@return Tasks.IncludesIndex
function M.index(opts)
  local projects = require("tasks_nvim.projects")
  local idx = {}
  for _, item in ipairs(opts.finished or projects.finished_items({ root = opts.root })) do
    if projects.finished_kind(item) == "project" then
      local raw = (item.meta or {}).includes
      idx[item.id] = {
        id = item.id,
        title = item.title or item.id,
        status = "done",
        done = true,
        includes = raw and require("tasks_nvim.requires").ids_of(raw, nil, "includes") or {},
      }
    end
  end
  for _, f in ipairs(opts.projects or projects.all({ root = opts.root }) or {}) do
    idx[f.id] = {
      id = f.id,
      title = f.title or f.id,
      status = f.status or "-",
      done = false,
      includes = f.includes or {},
      file = f,
    }
  end
  return idx
end

---The projects below `id`, itself left out: what it includes, what those include, each once, in the order of the
---files. Ids that are no project of the vault are left out; a circle ends where it closes.
---@param idx Tasks.IncludesIndex
---@param id string
---@return string[]
function M.below(idx, id)
  local out, seen = {}, { [id] = true }
  local function walk(at)
    for _, child in ipairs(idx[at] and idx[at].includes or {}) do
      if idx[child] and not seen[child] then
        seen[child] = true
        out[#out + 1] = child
        walk(child)
      end
    end
  end
  walk(id)
  return out
end

---The projects whose figures depend on one of `ids` (`below` reaches it), `ids` themselves left out, sorted.
---@param idx Tasks.IncludesIndex
---@param ids table<string, any>  # A set of ids.
---@return string[]
function M.above(idx, ids)
  local out = {}
  for id in pairs(idx) do
    if not ids[id] then
      for _, child in ipairs(M.below(idx, id)) do
        if ids[child] then
          out[#out + 1] = id
          break
        end
      end
    end
  end
  table.sort(out)
  return out
end

---The projects that name `id` in their own `includes`, sorted.
---@param idx Tasks.IncludesIndex
---@param id string
---@return string[]
function M.parents(idx, id)
  local out = {}
  for pid, it in pairs(idx) do
    if vim.tbl_contains(it.includes, id) then
      out[#out + 1] = pid
    end
  end
  table.sort(out)
  return out
end

---The way from `id` back to itself, or nil.
---@param idx Tasks.IncludesIndex
---@param id string
---@return string[]|nil ids  # `{ a, b }` for a -> b -> a.
local function circle_of(idx, id)
  local seen = {}
  local function walk(at, way)
    for _, child in ipairs(idx[at] and idx[at].includes or {}) do
      if child == id then
        return way
      elseif idx[child] and not seen[child] then
        seen[child] = true
        local found = walk(child, vim.list_extend(vim.list_slice(way, 1), { child }))
        if found then
          return found
        end
      end
    end
    return nil
  end
  return walk(id, { id })
end

---The circles, each once, from its first member by id.
---@param idx Tasks.IncludesIndex
---@return string[][]
function M.cycles(idx)
  local ids = vim.tbl_keys(idx)
  table.sort(ids)
  local out, told = {}, {}
  for _, id in ipairs(ids) do
    local way = not told[id] and circle_of(idx, id) or nil
    if way then
      for _, member in ipairs(way) do
        told[member] = true
      end
      out[#out + 1] = way
    end
  end
  return out
end

---@param way string[]
---@return string
function M.cycle_text(way)
  return table.concat(way, " -> ") .. " -> " .. way[1]
end

---What is wrong with `includes = list` on the project `id`: a name that is no project, a circle through the project.
---@param id string
---@param list string[]
---@param idx Tasks.IncludesIndex
---@return { code: string, key: string, target: string, message: string }[]
function M.problems(id, list, idx)
  local out = {}
  for _, child in ipairs(list) do
    if not idx[child] then
      out[#out + 1] = {
        code = "project-includes-unknown",
        key = "includes",
        target = child,
        message = "includes " .. child .. ": no project of that id (open or finished)",
      }
    end
  end
  local after = vim.tbl_extend("force", {}, idx)
  after[id] =
    vim.tbl_extend("force", idx[id] or { id = id, title = id, status = "-" }, { includes = list })
  local way = circle_of(after, id)
  if way then
    out[#out + 1] = {
      code = "project-includes-cycle",
      key = "includes",
      target = way[2] or id,
      message = "includes closes a circle: " .. M.cycle_text(way),
    }
  end
  return out
end

---The learning paths of the projects `ids` together: how many, how many finished, their mean progress. A path names
---one project, so it is counted once however often its project is included.
---@param ids string[]  # Each project once.
---@param paths Tasks.PlanFile[]  # The open path files.
---@param finished Tasks.Task[]
---@return { total: integer, done: integer, percent: integer }
function M.sum(ids, paths, finished)
  local projects = require("tasks_nvim.projects")
  local total, done, percent = 0, 0, 0
  for _, id in ipairs(ids) do
    for _, r in ipairs(projects.path_rows(id, paths, finished)) do
      total = total + 1
      done = done + (r.done and 1 or 0)
      percent = percent + r.percent
    end
  end
  return { total = total, done = done, percent = total > 0 and math.floor(percent / total) or 0 }
end

---The figures of a project with everything below it.
---@param idx Tasks.IncludesIndex
---@param id string
---@param paths Tasks.PlanFile[]
---@param finished Tasks.Task[]
---@return { total: integer, done: integer, percent: integer }
function M.sum_of(idx, id, paths, finished)
  return M.sum(vim.list_extend({ id }, M.below(idx, id)), paths, finished)
end

return M
