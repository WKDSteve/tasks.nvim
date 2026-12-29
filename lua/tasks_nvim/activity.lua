---@module 'tasks_nvim.activity'
---@brief What happened in the vault per day or week: tasks made, tasks finished, the balance, the effort and the lead
---time (`tasks.activity` of the contract).
---@description
--- Pure counting: the caller hands in what the files say (the `created` day and effort of every task, open or finished;
--- the day `done` ran and the `created` day of every finished task) and gets the rows of the window back. Nothing here
--- reads a file, so a series can be fetched once and played back in memory (the time travel of tasks-desktop).
---
--- Rules:
---  - a row is a day, or a week from Monday to Sunday cut to the window (the first and the last week may be shorter);
---  - `balance` is finished minus made (positive: the backlog shrinks); `ratio` is finished per made, absent when
---    nothing was made (no quotient of 0);
---  - the lead time is counted in whole days from `created` to the day in the name of the Backlog file, for the tasks
---    finished in the row; a task without a `created` day, or with one after the day it was finished, is counted
---    under `missing` and never estimated; `median` and `p90` (nearest rank) are absent when no task has a lead time;
---  - an effort that is not written is counted beside the sum (`*_without_effort`), never guessed.
---
--- Not its job: reading the vault, the window check, the document (`contract.activity`).

local model = require("tasks_nvim.model")

local M = {}

---@class Tasks.ActivityMade
---@field created string  # the day the task was made
---@field effort? string

---@class Tasks.ActivityFinished
---@field done string  # the day in the name of the Backlog file
---@field created? string
---@field effort? string
---@field other? boolean  # Of a machine that was not asked for: it counts in `finished_all` and the balance only.

---@class Tasks.ActivityLead
---@field count integer
---@field missing integer
---@field median? number
---@field p90? number

---@class Tasks.ActivityRow
---@field start string
---@field end string
---@field created integer
---@field finished integer
---@field finished_all? integer  # Of every machine, when the row was narrowed to some (`input.narrowed`).
---@field balance integer
---@field ratio? number
---@field effort_days_done number
---@field done_without_effort integer
---@field effort_days_new number
---@field new_without_effort integer
---@field lead_days Tasks.ActivityLead
---@field commits? integer  # Of the vault, from its history (`activity_sessions.by_rows`), only when asked for.

---To the hundredth.
---@param n number
---@return number
local function round2(n)
  return math.floor(n * 100 + 0.5) / 100
end

---The Monday of the week a day falls in. Plain day arithmetic, as in `contract`.
---@param date string
---@return string
function M.week_start(date)
  -- 1970-01-05 was a Monday
  local since_monday = model.days_between("1970-01-05", date) % 7
  return model.add_days(date, -since_monday) or date
end

---The median and the 90th percentile (nearest rank) of a list of whole days.
---@param leads integer[]
---@param missing integer
---@return Tasks.ActivityLead
local function lead_of(leads, missing)
  local n = #leads
  local out = { count = n, missing = missing }
  if n == 0 then
    return out
  end
  local s = vim.list_slice(leads, 1)
  table.sort(s)
  if n % 2 == 1 then
    out.median = s[(n + 1) / 2]
  else
    out.median = round2((s[n / 2] + s[n / 2 + 1]) / 2)
  end
  out.p90 = s[math.ceil(0.9 * n)]
  return out
end

---A fresh bucket.
---@param start string
---@param stop string
---@return table
local function bucket(start, stop)
  return {
    start = start,
    stop = stop,
    created = 0,
    finished = 0,
    all = 0,
    days_done = 0,
    done_without = 0,
    days_new = 0,
    new_without = 0,
    leads = {},
    missing = 0,
  }
end

---Add what one finished task says to a bucket.
local function add_finished(b, f)
  b.all = b.all + 1
  if f.other then
    return
  end
  b.finished = b.finished + 1
  local d = model.effort_days(f.effort)
  if d then
    b.days_done = b.days_done + d
  else
    b.done_without = b.done_without + 1
  end
  local lead = model.is_date(f.created) and model.days_between(f.created, f.done) or nil
  if lead and lead >= 0 then
    b.leads[#b.leads + 1] = lead
  else
    b.missing = b.missing + 1
  end
end

---Add what one made task says to a bucket.
local function add_made(b, m)
  b.created = b.created + 1
  local d = model.effort_days(m.effort)
  if d then
    b.days_new = b.days_new + d
  else
    b.new_without = b.new_without + 1
  end
end

---A bucket as a row.
---@param b table  # a `bucket`
---@param narrowed boolean|nil
---@return Tasks.ActivityRow
local function row_of(b, narrowed)
  return {
    start = b.start,
    ["end"] = b.stop,
    created = b.created,
    finished = b.finished,
    finished_all = narrowed and b.all or nil,
    -- a made task belongs to no machine: what is weighed against it is what all of them finished
    balance = b.all - b.created,
    ratio = b.created > 0 and round2(b.all / b.created) or nil,
    effort_days_done = round2(b.days_done),
    done_without_effort = b.done_without,
    effort_days_new = round2(b.days_new),
    new_without_effort = b.new_without,
    lead_days = lead_of(b.leads, b.missing),
  }
end

---How many rows a window holds.
---@param since string
---@param until_ string
---@param by "day"|"week"
---@return integer
function M.count(since, until_, by)
  if by == "week" then
    return model.days_between(M.week_start(since), M.week_start(until_)) / 7 + 1
  end
  return model.days_between(since, until_) + 1
end

---The rows of a window, oldest first, and their sum.
---@param input { since: string, until: string, by: "day"|"week", made: Tasks.ActivityMade[], finished: Tasks.ActivityFinished[], narrowed?: boolean }
---@return { rows: Tasks.ActivityRow[], total: Tasks.ActivityRow }
function M.rows(input)
  local since, until_ = input.since, input["until"]
  local buckets, of_day = {}, {}
  ---@type string|nil
  local day = since
  while day and day <= until_ do
    local key = input.by == "week" and M.week_start(day) or day
    local b = buckets[#buckets]
    if not b or b.key ~= key then
      b = bucket(day, day)
      b.key = key
      buckets[#buckets + 1] = b
    end
    b.stop = day
    of_day[day] = b
    day = model.add_days(day, 1)
  end
  local total = bucket(since, until_)
  for _, m in ipairs(input.made) do
    local b = of_day[m.created]
    if b then
      add_made(b, m)
      add_made(total, m)
    end
  end
  for _, f in ipairs(input.finished) do
    local b = of_day[f.done]
    if b then
      add_finished(b, f)
      add_finished(total, f)
    end
  end
  local rows = {}
  for i, b in ipairs(buckets) do
    rows[i] = row_of(b, input.narrowed)
  end
  return { rows = rows, total = row_of(total, input.narrowed) }
end

return M
