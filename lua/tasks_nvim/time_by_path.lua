---@module 'tasks_nvim.time_by_path'
---@brief The recorded time per learning path over a window of days, and per point of it: from the work time, from the
---private study time, and their sum.
---@description
--- Pure: `build` takes the days of the two calendars (`time_entries.all`, read apart) and gives plain tables;
--- `tasks_nvim.contract.time_by_path` makes the document `tasks.time_by_path` of them. The rules:
---
---   - only an entry that names a path (`path`) counts here, whatever its type: the calendar it stands in says whether it
---     is `work` or `study`, not its type. So `work` is what `<area>/TIME/` holds, not the work time of `time_stats`;
---   - each calendar is counted as `time_stats` counts the work time: hand-made before imported and no minute of a type
---     or category twice (`time_entries.apply_priority`, over every entry of the calendar, also those without a path), a
---     day-long entry is a day, an open entry of today counts up to now (`open`), one with an open beginning counts no
---     minute (`open_start`), an entry never leaves its day and only the days of the window count;
---   - the calendars never cut each other: `total` is always `work` plus `study`. The minutes a row has in both at the
---     same time are in the sum twice and named in `overlap`: which of the two entries is wrong is not for the engine to
---     say, and a sum that left them out would not be the sum of the two figures beside it;
---   - an entry of a path without a point is in the point row without a `key`, the last one; a point or path that does
---     not exist (any more) keeps its row (who reads the paths says so: `contract.time_by_path`).

local te = require("tasks_nvim.time_entries")

local M = {}

---Most paths one document lists, and most points of one path (then `truncated`, `points_truncated`): the ones with the
---least time are left out, the sums still count them.
M.MAX_ROWS = 500

---@class Tasks.TimeByPathSum
---@field minutes integer
---@field days integer          # The day-long entries, never minutes.
---@field count integer
---@field open? boolean         # An open entry of today is in it.
---@field open_start? boolean   # An entry with an open beginning is in it (its length is missing).

---@class Tasks.TimeByPathRow
---@field id? string            # Of a path: `<area>/<slug>`.
---@field key? string           # Of a point; none for the time at the path without a point.
---@field work Tasks.TimeByPathSum
---@field study Tasks.TimeByPathSum
---@field total Tasks.TimeByPathSum
---@field overlap integer       # Minutes recorded in both calendars at the same time (twice in `total`).
---@field points? Tasks.TimeByPathRow[]
---@field points_truncated? boolean

---@param sum Tasks.TimeByPathSum
---@param e Tasks.TimeEntry
local function add_to(sum, e)
  sum.count = sum.count + 1
  if e.live then
    sum.open = true
  end
  if e.open_start then
    sum.open_start = true
  end
  if e.all_day then
    sum.days = sum.days + 1
  else
    sum.minutes = sum.minutes + (e.counted or e.minutes)
  end
end

---The minutes covered by both lists of parts of one day.
---@param a { [1]: integer, [2]: integer }[]
---@param b { [1]: integer, [2]: integer }[]
---@return integer
local function common(a, b)
  -- a set of minutes: the parts of one list may overlap each other (two types), and a day has only 1440
  local in_a, n = {}, 0
  for _, p in ipairs(a) do
    for m = p[1], p[2] - 1 do
      in_a[m] = true
    end
  end
  for _, p in ipairs(b) do
    for m = p[1], p[2] - 1 do
      if in_a[m] then
        in_a[m] = nil
        n = n + 1
      end
    end
  end
  return n
end

---A row, a function that adds an entry to it and one that closes it (`overlap`).
---@param row table
---@return Tasks.TimeByPathRow row
---@return fun(calendar: "work"|"study", date: string, e: Tasks.TimeEntry) add
---@return fun() close
local function new_row(row)
  for _, k in ipairs({ "work", "study", "total" }) do
    row[k] = { minutes = 0, days = 0, count = 0 }
  end
  row.overlap = 0
  local parts = { work = {}, study = {} }
  local function add(calendar, date, e)
    add_to(row[calendar], e)
    add_to(row.total, e)
    parts[calendar][date] = vim.list_extend(parts[calendar][date] or {}, e.segments or {})
  end
  local function close()
    for date, list in pairs(parts.work) do
      if parts.study[date] then
        row.overlap = row.overlap + common(list, parts.study[date])
      end
    end
  end
  return row, add, close
end

---Most time first, then most days, then by name; cut at `MAX_ROWS`.
---@param rows Tasks.TimeByPathRow[]
---@param name "id"|"key"
---@return Tasks.TimeByPathRow[] rows
---@return boolean|nil truncated
local function ordered(rows, name)
  table.sort(rows, function(a, b)
    if a.total.minutes ~= b.total.minutes then
      return a.total.minutes > b.total.minutes
    end
    if a.total.days ~= b.total.days then
      return a.total.days > b.total.days
    end
    return a[name] < b[name]
  end)
  if #rows > M.MAX_ROWS then
    return vim.list_slice(rows, 1, M.MAX_ROWS), true
  end
  return rows, nil
end

---The time per learning path of the days of both calendars (as `time_entries.all` reads them, after
---`time_entries.resolve_open`) over the window `since` .. `until_`. A day outside the window or whose name is no day is
---skipped (the caller names its problems).
---@param days { work: Tasks.TimeDay[], study: Tasks.TimeDay[] }
---@param since string
---@param until_ string
---@param book? Tasks.TimeBook  the types of the vault (`time_types.load`)
---@return { totals: Tasks.TimeByPathRow, paths: Tasks.TimeByPathRow[], truncated?: boolean }
function M.build(days, since, until_, book)
  local model = require("tasks_nvim.model")
  local totals, add_total, close_total = new_row({})
  local closers = { close_total }
  local paths, at = {}, {}
  local function path_at(id)
    if not at[id] then
      local row, add, close = new_row({ id = id })
      at[id] = { row = row, add = add, points = {}, keyed = {} }
      paths[#paths + 1] = row
      closers[#closers + 1] = close
    end
    return at[id]
  end
  local function point_at(p, key)
    -- "" is no key: the time at the path itself
    if not p.points[key] then
      local row, add, close = new_row({ key = key ~= "" and key or nil })
      p.points[key] = { row = row, add = add }
      if key ~= "" then
        p.keyed[#p.keyed + 1] = row
      end
      closers[#closers + 1] = close
    end
    return p.points[key]
  end
  for _, calendar in ipairs(te.CALENDARS) do
    te.apply_priority(days[calendar], book)
    for _, day in ipairs(days[calendar]) do
      if model.is_date(day.date) and day.date >= since and day.date <= until_ then
        for _, e in ipairs(day.entries) do
          if e.path then
            local id, key = e.path:match("^([^#]+)#?(.*)$")
            local p = path_at(id)
            add_total(calendar, day.date, e)
            p.add(calendar, day.date, e)
            point_at(p, key).add(calendar, day.date, e)
          end
        end
      end
    end
  end
  for _, close in ipairs(closers) do
    close()
  end
  for _, p in pairs(at) do
    p.row.points, p.row.points_truncated = ordered(p.keyed, "key")
    if p.points[""] then
      table.insert(p.row.points, p.points[""].row)
    end
  end
  local rows, truncated = ordered(paths, "id")
  return { totals = totals, paths = rows, truncated = truncated }
end

return M
