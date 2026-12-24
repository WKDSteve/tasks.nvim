---@module 'tasks_nvim.impl_order'
---@brief The order to work through the open tasks of a scope: computed from the files, stored nowhere.
---@description
--- A task never comes before one it waits for (`blocked_by`, a hard plan gate) or should come after (`after`, the stage
--- before of a plan). Among the tasks that can be next, the variant decides:
---
---  * `default`: priority (the best of its own and of what depends on it), the place set by hand (`order`, written by
---    `reorder`), due date, value per effort, effort. So a move by hand outlives every new reckoning;
---  * `quick`: value per effort, effort, priority;
---  * with `first_plan`: the tasks of that plan and everything they wait for, before all others.
---
--- What cannot be started is not ordered but listed with the reason: parked, a decision, a `start` day still to come,
--- waiting on a task outside the scope, an unknown blocker, a cycle, and whatever is blocked by one of those. A soft edge
--- to such a task holds nothing back: "should come after" is no reason to wait without end.

local model = require("tasks_nvim.model")

local M = {}

M.VARIANTS = { "default", "quick" }

local EFFORT_UNKNOWN = math.huge

---@class Tasks.OrderEntry
---@field id string
---@field why string
---@field actor? "cdx"|"me"|"pair"  # Who it is for, when the task says so.
---@field claimed_by? string        # Somebody has claimed it.

---@class Tasks.Order
---@field entries Tasks.OrderEntry[]  # In working order.
---@field held Tasks.OrderEntry[]     # Not ordered, with the reason; by id.

---@param node Tasks.PlanNode
---@param variant string|nil
---@param claimed string|nil
---@return string
local function why(node, variant, claimed)
  local t = node.task
  local out = {}
  local prio = node.eff_prio or t.prio
  if prio then
    out[#out + 1] = prio == t.prio and ("prio " .. prio)
      or ("prio %d (a task behind it)"):format(prio)
  end
  if t.order and variant ~= "quick" then
    out[#out + 1] = "placed by hand"
  end
  if t.effort then
    out[#out + 1] = t.effort
  end
  if t.value then
    out[#out + 1] = "value " .. t.value
  end
  if t.due then
    out[#out + 1] = "due " .. t.due
  end
  if #out == 0 then
    out[1] = "no prio, effort or value"
  end
  local actor = model.actor(t)
  if actor and actor ~= "cdx" then
    out[#out + 1] = "for " .. actor
  end
  if claimed then
    out[#out + 1] = "claimed by " .. claimed
  elseif t.status == "doing" then
    out[#out + 1] = "in work"
  end
  return table.concat(out, ", ")
end

---@param node Tasks.PlanNode
---@return number[]|string[] parts
local function key_of(node, variant)
  local t = node.task
  local prio = node.eff_prio or t.prio or 4
  local roi = -(model.roi(t) or -1)
  local days = model.effort_days(t.effort) or EFFORT_UNKNOWN
  local due = t.due or "9999-99-99"
  if variant == "quick" then
    return { roi, days, prio, due, t.id }
  end
  return { prio, t.order or math.huge, due, roi, days, t.id }
end

---@return boolean
local function less(a, b)
  for i = 1, #a do
    if a[i] ~= b[i] then
      return a[i] < b[i]
    end
  end
  return false
end

---Why a task is not ordered by itself; nil when it can be.
---@param node Tasks.PlanNode
---@param today string
---@return string|nil
local function own_hold(node, today)
  if node.in_cycle or node.behind_cycle then
    return "in or behind a cycle"
  elseif node.state == "parked" then
    return "parked"
  elseif node.state == "decision" or node.task.status == "decision" then
    return "waits for a decision"
  elseif node.state == "unknown" then
    return "unknown status"
  elseif #node.unknown_blockers > 0 then
    return "unknown blocker " .. table.concat(node.unknown_blockers, ", ")
  elseif #node.external > 0 then
    return "waits for " .. table.concat(node.external, ", ")
  elseif model.not_started(node.task, today) then
    return "starts " .. node.task.start
  end
end

---@param plan Tasks.Plan       # Of the scope (`tasks_nvim.plan.build`).
---@param index Tasks.PlanIndex
---@param opts? { variant?: string, first_plan?: string, today?: string, claimed?: table<string, string> }
---  `claimed`: who holds a claim, by task id.
---@return Tasks.Order
function M.build(plan, index, opts)
  opts = opts or {}
  local claimed = opts.claimed or {}
  local today = opts.today or model.today()
  local nodes = plan.nodes
  -- what each task must follow, within the scope; a soft edge counts only where the plan accepted it (a later stage)
  local before = {}
  for id, node in pairs(nodes) do
    local list = {}
    for _, b in ipairs(node.open_blockers) do
      if nodes[b] then
        list[#list + 1] = b
      end
    end
    local soft = vim.list_extend({}, node.task.after or {})
    vim.list_extend(soft, index.phase_edges[id] or {})
    for _, b in ipairs(soft) do
      local other = nodes[b]
      if other and other.stage and node.stage and other.stage < node.stage then
        list[#list + 1] = b
      end
    end
    before[id] = list
  end

  local first = {}
  if opts.first_plan then
    local queue = {}
    for id, node in pairs(nodes) do
      if node.task.plan == opts.first_plan then
        first[id], queue[#queue + 1] = true, id
      end
    end
    while #queue > 0 do
      for _, b in ipairs(before[table.remove(queue)]) do
        if not first[b] then
          first[b], queue[#queue + 1] = true, b
        end
      end
    end
  end

  local held, rest = {}, {}
  for id, node in pairs(nodes) do
    local reason = own_hold(node, today)
    if reason then
      held[id] = reason
    else
      rest[id] = true
    end
  end

  -- what is blocked by a held task is held too, however long the chain
  local spread, behind = true, {}
  while spread do
    spread = false
    for id in pairs(rest) do
      for _, b in ipairs(nodes[id].open_blockers) do
        if held[b] then
          held[id], rest[id], spread = "waits", nil, true
          behind[#behind + 1] = id
          break
        end
      end
    end
  end
  -- the reason names the first held blocker the task lists; told only now, so it is the same on every call
  for _, id in ipairs(behind) do
    for _, b in ipairs(nodes[id].open_blockers) do
      if held[b] then
        held[id] = "waits for " .. b
        break
      end
    end
  end

  local keys = {}
  for id in pairs(rest) do
    keys[id] = key_of(nodes[id], opts.variant)
    table.insert(keys[id], 1, first[id] and 0 or 1)
  end
  local entries, placed = {}, {}
  while next(rest) do
    local best, best_key
    for id in pairs(rest) do
      local free = true
      for _, b in ipairs(before[id]) do
        -- a held task is no blocker here (what it blocks is held too): only a soft edge leads to it
        if not placed[b] and not held[b] then
          free = false
          break
        end
      end
      if free then
        local key = keys[id]
        if not best or less(key, best_key) then
          best, best_key = id, key
        end
      end
    end
    if not best then
      break
    end
    rest[best], placed[best] = nil, true
    entries[#entries + 1] = {
      id = best,
      why = why(nodes[best], opts.variant, claimed[best]),
      actor = model.actor(nodes[best].task),
      claimed_by = claimed[best],
    }
  end
  -- never silently left out: edges that lead in a circle the plan did not call one
  for id in pairs(rest) do
    held[id] = "in or behind a cycle"
  end

  local held_list = {}
  for id, reason in pairs(held) do
    held_list[#held_list + 1] = { id = id, why = reason }
  end
  table.sort(held_list, function(a, b)
    return a.id < b.id
  end)
  return { entries = entries, held = held_list }
end

return M
