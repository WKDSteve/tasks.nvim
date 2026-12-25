---@module 'tasks_nvim.machines'
---@brief On which machine a task was worked on (`worked_on`) and finished (`finished_on`), and what each machine did.
---@description
--- Two facts, kept apart, as one machine may finish what another one worked on:
---  - `worked_on`    the machines the work ran on, from the claims of the task (`on`, else `host`) or said by hand
---  - `finished_on`  the machine `done` ran on
---
--- One rule says which machines a finished task counts for (`of_task`), and every reader takes it from here: those of
--- `worked_on`; without any, that of `finished_on` (`by_finish`: known is only where it was finished); without both it
--- is a task of an unknown machine (`NONE` in a filter). A task of two machines counts for both, and once in a total.
---
--- A name is free (`$TASKS_MACHINE`, else the host name) and never an address: an IP address is refused, and of a name
--- with a domain (`ohana.tail1234.ts.net`) only the first label is kept. Case makes no other machine: `StevesPC` and
--- `STEVESPC` are one, shown as most tasks write it.
---
--- Pure counting: the caller hands in the files read and the claims. Not its job: reading the vault (`contract`), the
--- store of the claims (`claims`), writing the fields (`mutate`).

local M = {}

---The word of a filter for the tasks that name no machine. No machine can be called so.
M.NONE = "none"

---The most machines one task names.
M.MAX = 20

---@class Tasks.MachineTask
---@field worked_on? string[]
---@field finished_on? string

---A machine's name as it is written: 1 to 63 letters, digits and `_ -`, the first label of a longer name. `nil` for
---an address, for `none`, and for anything else that is no name.
---@param v any
---@return string|nil
function M.name(v)
  if type(v) ~= "string" then
    return nil
  end
  v = vim.trim(v)
  if require("tasks_nvim.claims").valid_ip(v) then
    return nil
  end
  local label = v:match("^([%w_-]+)$") or v:match("^([%w_-]+)%.[%w._-]+$")
  if not label or #label > 63 or label:lower() == M.NONE then
    return nil
  end
  return label
end

---What two spellings of one machine share.
---@param name string
---@return string
function M.key(name)
  return name:lower()
end

---The names of some lists, each machine once, in the order (and the spelling) they first come; what is no name is
---left out.
---@param ... any[]|nil
---@return string[]
function M.merge(...)
  local out, seen = {}, {}
  for i = 1, select("#", ...) do
    for _, v in ipairs(select(i, ...) or {}) do
      local name = M.name(v)
      if name and not seen[M.key(name)] and #out < M.MAX then
        seen[M.key(name)] = true
        out[#out + 1] = name
      end
    end
  end
  return out
end

---A list a person or a program gives (`a,b`, `[a, b]` or a list): every entry has to be a name.
---@param value any
---@return string[]|nil names
---@return string|nil err
function M.parse(value)
  local raw = value
  if type(value) == "string" then
    raw = vim.split(value:match("^%s*%[(.*)%]%s*$") or value, ",", { plain = true })
  elseif type(value) ~= "table" or (next(value) ~= nil and not vim.islist(value)) then
    return nil, "machines are a list of names"
  end
  for _, v in ipairs(raw) do
    if not (type(v) == "string" and vim.trim(v) == "") and not M.name(v) then
      return nil,
        ("'%s' is no name of a machine (letters, digits, - and _; never an address)"):format(
          tostring(v)
        )
    end
  end
  local names = M.merge(raw)
  local distinct = {}
  for _, v in ipairs(raw) do
    local name = M.name(v)
    if name then
      distinct[M.key(name)] = true
    end
  end
  if vim.tbl_count(distinct) > M.MAX then
    return nil, ("a task names at most %d machines"):format(M.MAX)
  end
  return names, nil
end

---This machine.
---@return string|nil
function M.here()
  return M.name(require("tasks_nvim.claims").hostname())
end

---The machines a claim speaks of, oldest first: those it was taken over from (`worked`), then the one that runs the
---work (`on`, else `host`).
---@param claim Tasks.Claim|nil
---@return string[]
function M.of_claim(claim)
  if not claim then
    return {}
  end
  return M.merge(claim.worked, { claim.on or claim.host })
end

---The machines a finished task counts for (the one rule, see above).
---@param task Tasks.MachineTask
---@return string[] names  # Empty: unknown.
---@return boolean by_finish  # Only where it was finished is known.
function M.of_task(task)
  local worked = M.merge(task.worked_on)
  if #worked > 0 then
    return worked, false
  end
  local finished = M.name(task.finished_on)
  return finished and { finished } or {}, finished ~= nil
end

---A filter: the keys of the machines asked for (`none`: the tasks that name none).
---@param list any
---@return table<string, boolean>|nil set
---@return string|nil err
function M.filter(list)
  local set = {}
  if type(list) ~= "table" or #list == 0 or #list > M.MAX + 1 then
    return nil, ("machine must be a list of 1 to %d names (or none)"):format(M.MAX + 1)
  end
  for _, v in ipairs(list) do
    local none = type(v) == "string" and vim.trim(v):lower() == M.NONE
    local name = M.name(v)
    if not none and not name then
      return nil, ("machine '%s' is no name of a machine (or none)"):format(tostring(v))
    end
    set[name and M.key(name) or M.NONE] = true
  end
  return set, nil
end

---Does a finished task pass the filter?
---@param task Tasks.MachineTask
---@param set table<string, boolean>
---@return boolean
function M.matches(task, set)
  local names = M.of_task(task)
  if #names == 0 then
    return set[M.NONE] == true
  end
  for _, name in ipairs(names) do
    if set[M.key(name)] then
      return true
    end
  end
  return false
end

---@class Tasks.MachineSum
---@field name? string             # Absent for the tasks and claims that name no machine.
---@field here? boolean            # This is the machine that answers.
---@field finished integer         # Tasks of the window that count for it.
---@field by_finish integer        # Of those, the ones known only by where they were finished.
---@field closed integer           # Tasks of the window that were finished on it, whoever worked on them.
---@field days { day: string, count: integer }[]     # Oldest first, only days with a task.
---@field areas { area: string, count: integer }[]   # Most first.
---@field last? { id: string, title?: string, done: string }  # The last task that counts for it, of all days.
---@field claims table[]           # `{ id, claim }`: what is worked on there now, the latest claim first.

---What every machine of a vault did and does. A machine is there as soon as one task or valid claim names it, also with
---nothing in the window, so a reader has all names to choose from.
---@param input { since: string, until: string, finished: { task: Tasks.Task, done?: string }[], claims: table<string, Tasks.Claim>, here?: string }
---@return { machines: Tasks.MachineSum[], unknown: Tasks.MachineSum, total: integer }
function M.summary(input)
  local since, until_ = input.since, input["until"]
  local sums, spelled = {}, {}
  local function sum(name)
    local key = name and M.key(name) or M.NONE
    if not sums[key] then
      sums[key] = { finished = 0, by_finish = 0, closed = 0, days = {}, areas = {}, claims = {} }
      spelled[key] = {}
    end
    if name then
      spelled[key][name] = (spelled[key][name] or 0) + 1
    end
    return sums[key]
  end
  sum(nil)

  local total = 0
  for _, entry in ipairs(input.finished) do
    local t, day = entry.task, entry.done
    local names, by_finish = M.of_task(t)
    local inside = day ~= nil and day >= since and day <= until_
    total = total + (inside and 1 or 0)
    for i = 1, math.max(#names, 1) do
      local s = sum(names[i])
      if inside then
        s.finished = s.finished + 1
        s.by_finish = s.by_finish + (by_finish and 1 or 0)
        s.days[day] = (s.days[day] or 0) + 1
        s.areas[t.area] = (s.areas[t.area] or 0) + 1
      end
      -- a file name carries a day and no hour: of one day the first id stands for it, the same on every read
      if day and (not s.last or day > s.last.done or (day == s.last.done and t.id < s.last.id)) then
        s.last = { id = t.id, title = t.title, done = day }
      end
    end
    local closer = M.name(t.finished_on)
    if closer then
      local s = sum(closer)
      s.closed = s.closed + (inside and 1 or 0)
    end
  end
  for id, claim in pairs(input.claims) do
    local s = sum(M.name(claim.on or claim.host))
    s.claims[#s.claims + 1] = { id = id, claim = claim }
  end

  local here = input.here and M.key(input.here)
  local function row(key, s)
    local out = {
      finished = s.finished,
      by_finish = s.by_finish,
      closed = s.closed,
      last = s.last,
      claims = s.claims,
      days = {},
      areas = {},
    }
    if key ~= M.NONE then
      for name, n in pairs(spelled[key]) do
        local best = out.name and spelled[key][out.name]
        if not best or n > best or (n == best and name < out.name) then
          out.name = name
        end
      end
      out.here = key == here or nil
    end
    for day, n in pairs(s.days) do
      out.days[#out.days + 1] = { day = day, count = n }
    end
    table.sort(out.days, function(a, b)
      return a.day < b.day
    end)
    for area, n in pairs(s.areas) do
      out.areas[#out.areas + 1] = { area = area, count = n }
    end
    table.sort(out.areas, function(a, b)
      if a.count ~= b.count then
        return a.count > b.count
      end
      return a.area < b.area
    end)
    table.sort(out.claims, function(a, b)
      if a.claim.since ~= b.claim.since then
        return a.claim.since > b.claim.since
      end
      return a.id < b.id
    end)
    return out
  end

  local list = {}
  for key, s in pairs(sums) do
    if key ~= M.NONE then
      list[#list + 1] = row(key, s)
    end
  end
  table.sort(list, function(a, b)
    if a.finished ~= b.finished then
      return a.finished > b.finished
    end
    return M.key(a.name) < M.key(b.name)
  end)
  return { machines = list, unknown = row(M.NONE, sums[M.NONE]), total = total }
end

return M
