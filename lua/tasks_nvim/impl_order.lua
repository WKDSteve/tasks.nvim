---@module 'tasks_nvim.impl_order'
---@brief The order to work through the open tasks of a scope: computed from the files, stored nowhere.
---@description
--- A task never comes before one it waits for (`blocked_by`, a hard plan gate) or should come after (`after`, the stage
--- before of a plan). Among the tasks that can be next, the variant decides:
---
---  * `default`: priority (the best of its own and of what depends on it), then due date, value per effort, effort. These
---    are one number, the place of the task (`place_of`); a place set by hand (`order`, written by `reorder`) stands for
---    it. So a move writes one number between two places, and it outlives every new reckoning;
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

---@class Tasks.OrderFields
---@field prio? integer         # Its own or, with `prio_behind`, the better one of a task that waits for it.
---@field prio_behind? boolean
---@field placed? boolean       # Placed by hand (`order`), and the variant counts it.
---@field effort? string
---@field value? number
---@field due? string
---@field in_work? boolean      # Status `doing` and nobody holds a claim.

---@class Tasks.OrderEntry : Tasks.OrderFields
---@field id string
---@field why string
---@field actor? "cdx"|"me"|"pair"  # Who it is for, when the task says so.
---@field claimed_by? string        # Somebody has claimed it.

---@class Tasks.OrderHeld
---@field id string
---@field why string
---@field code "cycle"|"parked"|"decision"|"unknown_status"|"unknown_blocker"|"external"|"start"|"blocked"
---@field waits_for? string[]  # What it waits for (`unknown_blocker`, `external`, `blocked`).
---@field start? string        # The day it may start (`start`).

---@class Tasks.Order
---@field entries Tasks.OrderEntry[]  # In working order.
---@field held Tasks.OrderHeld[]      # Not ordered, with the reason; by id.

---What decided about a line, as fields: a reader words them in its own language. `sentence` words the same fields.
---@param node Tasks.PlanNode
---@param variant string|nil
---@param claimed string|nil
---@return Tasks.OrderFields
local function fields_of(node, variant, claimed)
  local t = node.task
  local prio = node.eff_prio or t.prio
  return {
    prio = prio,
    prio_behind = (prio and prio ~= t.prio) or nil,
    placed = (t.order and variant ~= "quick") and true or nil,
    effort = t.effort,
    value = t.value,
    due = t.due,
    in_work = (not claimed and t.status == "doing") or nil,
  }
end

---@param f Tasks.OrderFields
---@param actor string|nil
---@param claimed string|nil
---@return string
local function sentence(f, actor, claimed)
  local out = {}
  if f.prio then
    out[#out + 1] = f.prio_behind and ("prio %d (a task behind it)"):format(f.prio)
      or ("prio " .. f.prio)
  end
  if f.placed then
    out[#out + 1] = "placed by hand"
  end
  if f.effort then
    out[#out + 1] = f.effort
  end
  if f.value then
    out[#out + 1] = "value " .. f.value
  end
  if f.due then
    out[#out + 1] = "due " .. f.due
  end
  if #out == 0 then
    out[1] = "no prio, effort or value"
  end
  if actor and actor ~= "cdx" then
    out[#out + 1] = "for " .. actor
  end
  if claimed then
    out[#out + 1] = "claimed by " .. claimed
  elseif f.in_work then
    out[#out + 1] = "in work"
  end
  return table.concat(out, ", ")
end

---A name as a fraction below 1 that keeps the order of the names (its first three characters).
---@param slug string
---@return number
local function name_part(slug)
  local out, unit = 0, 1
  for i = 1, 3 do
    local b = slug:byte(i)
    local rank = 0
    if b then
      if b < 48 then
        rank = 1
      elseif b <= 57 then
        rank = b - 46
      elseif b < 97 then
        rank = 12
      elseif b <= 122 then
        rank = b - 84
      else
        rank = 39
      end
    end
    unit = unit / 40
    out = out + rank * unit
  end
  return out
end

---The place of a task that has none by hand: its due day, value per effort, effort and name as one number that grows as
---they sort. Two tasks may share it; then the parts themselves decide. Value per effort counts in steps of under 2 %, the
---day of a due date from 2000 to 2099. Every such place is above `FIRST_PLACE`, so a small `order` (1, 2, 3) goes first.
local FIRST_PLACE = 1e8
---@param t Tasks.Task
---@return number
local function natural_place(t)
  local day = 37200
  local y, m, d = (t.due or ""):match("^(%d%d%d%d)%-(%d%d)%-(%d%d)")
  if y then
    day = (tonumber(y) - 2000) * 372 + (tonumber(m) - 1) * 31 + tonumber(d) - 1
    day = math.max(0, math.min(day, 37199))
  end
  local roi = model.roi(t)
  local worth = 999
  if roi and roi > 0 then
    worth = math.max(0, math.min(math.floor(500 - 40 * math.log(roi) / math.log(2)), 998))
  end
  local days = model.effort_days(t.effort)
  local size = 39
  if days and days > 0 then
    size = math.max(0, math.min(math.floor(8 + 3 * math.log(days) / math.log(2)), 38))
  end
  return FIRST_PLACE + (day * 1000 + worth) * 40 + size + name_part(t.id:match("[^/]+$") or "")
end

---The place of a task among those of its priority: the one set by hand, or its natural one.
---@param t Tasks.Task
---@return number
local function place_of(t)
  return t.order or natural_place(t)
end

---@param node Tasks.PlanNode
---@return integer
local function prio_of(node)
  return node.eff_prio or node.task.prio or 4
end

---@param node Tasks.PlanNode
---@return number[]|string[] parts
local function key_of(node, variant)
  local t = node.task
  local prio = prio_of(node)
  local roi = -(model.roi(t) or -1)
  local days = model.effort_days(t.effort) or EFFORT_UNKNOWN
  local due = t.due or "9999-99-99"
  if variant == "quick" then
    return { roi, days, prio, due, t.id }
  end
  return { prio, place_of(t), due, roi, days, t.id:match("[^/]+$") or "", t.id }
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
---@return { why: string, code: string, waits_for?: string[], start?: string }|nil
local function own_hold(node, today)
  if node.in_cycle or node.behind_cycle then
    return { code = "cycle", why = "in or behind a cycle" }
  elseif node.state == "parked" then
    return { code = "parked", why = "parked" }
  elseif node.state == "decision" or node.task.status == "decision" then
    return { code = "decision", why = "waits for a decision" }
  elseif node.state == "unknown" then
    return { code = "unknown_status", why = "unknown status" }
  elseif #node.unknown_blockers > 0 then
    return {
      code = "unknown_blocker",
      why = "unknown blocker " .. table.concat(node.unknown_blockers, ", "),
      waits_for = vim.list_extend({}, node.unknown_blockers),
    }
  elseif #node.external > 0 then
    return {
      code = "external",
      why = "waits for " .. table.concat(node.external, ", "),
      waits_for = vim.list_extend({}, node.external),
    }
  elseif model.not_started(node.task, today) then
    return { code = "start", why = "starts " .. node.task.start, start = node.task.start }
  end
end

---@param plan Tasks.Plan       # Of the scope (`tasks_nvim.plan.build`).
---@param index Tasks.PlanIndex
---@param opts? { variant?: string, first_plan?: string, today?: string, claimed?: table<string, string> }
---  `claimed`: who holds a claim, by task id.
---@return Tasks.Order
---@return table<string, string[]> before  # What each task must follow, within the scope.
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
          held[id], rest[id], spread = { code = "blocked" }, nil, true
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
        held[id].why, held[id].waits_for = "waits for " .. b, { b }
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
    local entry = fields_of(nodes[best], opts.variant, claimed[best])
    ---@cast entry Tasks.OrderEntry
    entry.id = best
    entry.actor = model.actor(nodes[best].task)
    entry.claimed_by = claimed[best]
    entry.why = sentence(entry, entry.actor, entry.claimed_by)
    entries[#entries + 1] = entry
  end
  -- never silently left out: edges that lead in a circle the plan did not call one
  for id in pairs(rest) do
    held[id] = { code = "cycle", why = "in or behind a cycle" }
  end

  local held_list = {}
  for id, reason in pairs(held) do
    reason.id = id
    held_list[#held_list + 1] = reason
  end
  table.sort(held_list, function(a, b)
    return a.id < b.id
  end)
  return { entries = entries, held = held_list }, before
end

---The least two places may lie apart: below it `order` as it is written (`batch.order_text`) no longer tells them apart.
M.MIN_GAP = 1e-5

---The number with the fewest decimals within a quarter of `room` of `mid`.
---@param mid number
---@param room number
---@return number
local function plain_near(mid, room)
  for decimals = 0, 5 do
    local unit = 10 ^ decimals
    local n = math.floor(mid * unit + 0.5) / unit
    if math.abs(n - mid) <= room / 4 then
      return n
    end
  end
  return mid
end

---@class Tasks.OrderMove
---@field writes Tasks.ReorderWrite[]  # The others first, the moved task last; empty: it stands there already.
---@field prio integer
---@field after? string   # Its neighbours before the move, among the ordered tasks of its priority.
---@field before? string

---Where a task goes in the working order (the `default` variant without a plan first), as the fewest places to write.
---Pure. A place is taken between two others; only where there is none (the neighbours share a place, or what a task
---waits for keeps it back) a run of neighbours gets new ones too.
---@param plan Tasks.Plan
---@param index Tasks.PlanIndex
---@param id string
---@param spec { after?: string, before?: string }  # None: the front of its priority.
---@param opts { today?: string, max_writes: integer, locked?: fun(id: string): string|nil }  # `locked`: why a task may not be written.
---@return Tasks.OrderMove|nil move
---@return string|nil err
---@return table|nil info
function M.plan_move(plan, index, id, spec, opts)
  local nodes = plan.nodes
  local order, edges = M.build(plan, index, { today = opts.today })
  local at, held = {}, {}
  for i, e in ipairs(order.entries) do
    at[e.id] = i
  end
  for _, h in ipairs(order.held) do
    held[h.id] = h.why
  end
  local function no_place(name)
    if held[name] then
      return ("%s has no place in the working order: %s"):format(name, held[name])
    end
    return ("%s is no open task of this order"):format(name)
  end
  if not at[id] then
    return nil, no_place(id), { code = nodes[id] and "invalid_argument" or "not_found" }
  end
  local prio = prio_of(nodes[id])
  for _, name in ipairs({ "after", "before" }) do
    local other = spec[name]
    if other == id then
      return nil, "a task cannot go next to itself", { code = "invalid_argument" }
    elseif other and not at[other] then
      return nil, no_place(other), { code = "conflict", id = id, key = name, expected = other }
    elseif other and prio_of(nodes[other]) ~= prio then
      return nil,
        ("%s has another priority than %s: change the priority to move it there"):format(other, id),
        { code = "conflict", id = id, key = name, expected = other }
    end
  end

  -- the tasks of its priority as listed, without it; `pos` of them come before it
  local list, now, slot = {}, 0, {}
  for _, e in ipairs(order.entries) do
    if e.id == id then
      now = #list
    elseif prio_of(nodes[e.id]) == prio then
      list[#list + 1] = e.id
      slot[e.id] = #list
    end
  end
  local pos = spec.after and slot[spec.after] or spec.before and slot[spec.before] - 1 or 0
  if spec.after and spec.before and slot[spec.before] ~= pos + 1 then
    return nil,
      ("%s and %s are no longer next to each other"):format(spec.after, spec.before),
      {
        code = "conflict",
        id = id,
        key = "neighbours",
        expected = spec.after .. " | " .. spec.before,
      }
  end
  ---@type Tasks.OrderMove
  local move = { writes = {}, prio = prio, after = list[now], before = list[now + 1] }
  if pos == now then
    return move
  end

  -- the whole order as asked: beside the neighbour, else in front of its priority
  local beside = spec.after or spec.before or list[1]
  local target, step = {}, {}
  for _, e in ipairs(order.entries) do
    if e.id ~= id then
      if e.id == beside and not spec.after then
        target[#target + 1] = id
      end
      target[#target + 1] = e.id
      if e.id == beside and spec.after then
        target[#target + 1] = id
      end
    end
  end
  for i, other in ipairs(target) do
    step[other] = i
  end
  -- from which step on a task can be next: behind the last one it waits for
  local free = {}
  for _, other in ipairs(target) do
    free[other] = 0
    for _, b in ipairs(edges[other]) do
      if step[b] then
        if step[b] > step[other] then
          return nil,
            ("%s comes after %s, which it waits for"):format(other, b),
            { code = "conflict", id = id, key = "waits_for", expected = b }
        end
        free[other] = math.max(free[other], step[b])
      end
    end
  end

  table.insert(list, pos + 1, id)
  local me, n = pos + 1, #list
  local place, asked = {}, {}
  for i, other in ipairs(list) do
    place[i] = place_of(nodes[other].task)
  end
  ---@return string|false
  local function locked(other)
    if asked[other] == nil then
      asked[other] = opts.locked and opts.locked(other) or false
    end
    return asked[other]
  end
  if locked(id) then
    return nil,
      locked(id), --[[@as string]]
      { code = "conflict", id = id }
  end

  ---The room for new places of the run `i..j`: above every task taken before it while one of the run could be next, below
  ---every task that could be next instead of its last one.
  local function room(i, j)
    local since = math.huge
    for k = i, j do
      since = math.min(since, free[list[k]])
    end
    local lo, hi = -math.huge, math.huge
    for k = 1, i - 1 do
      if step[list[k]] > since then
        lo = math.max(lo, place[k])
      end
    end
    for k = j + 1, n do
      if free[list[k]] < step[list[j]] then
        hi = math.min(hi, place[k])
      end
    end
    return lo, hi
  end
  local stopped_by
  for size = 1, math.min(n, opts.max_writes) do
    for i = math.max(1, me - size + 1), math.min(me, n - size + 1) do
      local lo, hi = room(i, i + size - 1)
      if hi - lo >= M.MIN_GAP * (size + 1) then
        if lo == -math.huge and hi == math.huge then
          lo = FIRST_PLACE
        end
        if lo == -math.huge then
          lo = hi - size - 1
        elseif hi == math.huge then
          hi = lo + size + 1
        end
        local gap = (hi - lo) / (size + 1)
        local writes, mine, taken = {}, nil, nil
        for k = i, i + size - 1 do
          local t = nodes[list[k]].task
          local value = plain_near(lo + gap * (k - i + 1), gap)
          if k == me then
            mine = { id = id, order = value, was = t.order }
          elseif value ~= t.order then
            taken = taken or locked(t.id) or nil
            writes[#writes + 1] = { id = t.id, order = value, was = t.order }
          end
        end
        if not taken then
          writes[#writes + 1] = mine
          move.writes = writes
          return move
        end
        stopped_by = stopped_by or taken
      end
    end
  end
  if stopped_by then
    return nil, stopped_by, { code = "conflict", id = id }
  end
  return nil,
    ("there is no place there without writing more than %d files"):format(opts.max_writes),
    { code = "invalid_argument" }
end

---The words of a request, before the vault is read.
---@param opts { variant?: string, actor?: string }
---@return string|nil err
function M.check(opts)
  if opts.variant ~= nil and not vim.tbl_contains(M.VARIANTS, opts.variant) then
    return "variant must be " .. table.concat(M.VARIANTS, " or ")
  end
  if opts.actor ~= nil and opts.actor ~= "none" and not model.is_actor(opts.actor) then
    return "actor must be cdx, me, pair or none"
  end
end

---The order of a loaded scope, as `tasks order` and `tasks.work_order` answer it: with the claims of the vault, and
---with `actor` only the lines of that actor (reckoned over all tasks: one for somebody else still blocks).
---@param scope Tasks.PlanScope
---@param root string  # Of the vault.
---@param opts { variant?: string, first_plan?: string, actor?: string, today?: string }  # Passed by `check`.
---@return Tasks.Order|nil order
---@return string|nil err  # No open task of the scope has `first_plan`.
function M.of_scope(scope, root, opts)
  if opts.first_plan ~= nil then
    local known = false
    for _, node in pairs(scope.plan.nodes) do
      known = known or node.task.plan == opts.first_plan
    end
    if not known then
      return nil, "no open task here has the plan " .. tostring(opts.first_plan)
    end
  end
  local claimed = {}
  for id, claim in pairs(require("tasks_nvim.claims").valid(root)) do
    claimed[id] = claim.by
  end
  local order = M.build(scope.plan, scope.index, {
    variant = opts.variant,
    first_plan = opts.first_plan,
    today = opts.today,
    claimed = claimed,
  })
  if opts.actor then
    order.entries = vim.tbl_filter(function(e)
      return (e.actor or "none") == opts.actor
    end, order.entries)
  end
  return order, nil
end

return M
