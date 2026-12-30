---@module 'tasks_nvim.time_stats'
---@brief The figures of the calendar entries over a window of days: sums per day, week, month and year by type, per tag,
---and the patterns over the weekdays and the quarter hours of the day.
---@description
--- Pure: `build` takes the days `time_entries.area`/`all` read and gives plain tables; `tasks_nvim.contract.time_stats`
--- makes the document `tasks.time_stats` of them. The rules:
---
---   - a timed entry counts with its minutes, a day-long entry (`all-day`) counts as a day (`days`), never as minutes,
---     and is named on its day (`all_day`);
---   - a hand-made entry has priority (`time_entries.apply_priority`): an imported one counts only where no hand-made
---     entry of `work`, `break`, `away` or `travel` is, and no minute of a type counts twice;
---   - an `absence` is summed per reason (`type` + `reason`), every other type per type;
---   - the times are the wall times of the day file as written (`tz` is not converted): an entry `09:00-10:00` counts
---     09:00 to 10:00 whatever zone its day names; the zones the window holds are listed (`zones`);
---   - an end `24:00` closes the day: an entry never spills into the next day (an entry over midnight is two entries);
---   - an open entry (`HH:MM-`) counts as far as `time_entries.resolve_open` gave it (up to now on its day, else
---     nothing); every row and sum that holds one of today (its minutes grow with the clock) says `open`;
---   - an entry with an open beginning (`-HH:MM`) counts no minute, on any day; every row and sum that holds one says
---     `open_start` (its length is missing there). In `first`/`last` of its day it stands with its end, the one time that
---     is known; `quarters` counts no beginning of it, and a day that has only an end at 24:00 has no `first`;
---   - every day, week (ISO, Monday to Sunday), month and year of the window is a row, also without entries, cut to the
---     window (`from`, `to`, `dates`; `partial` when the period reaches beyond it);
---   - `work` is the minutes of the types that count as work time (`time_entries.WORK_TYPES`: the category `work_time`
---     and the short `break`, not the `lunch_break`), `first`/`last` the beginning of the first and the end of the last
---     such entry of a day; `by_type` keeps each type apart and `by_category` sums the categories
---     (`time_entries.CATEGORY_OF`; a type outside every category is in none);
---   - the target (Soll) is not computed here: the entries of the types that lower it (`time_entries.TARGET_TYPES`,
---     `reduces_target` in `time_types`) are in `by_type` as days (day-long) or minutes; `unpaid` is summed apart;
---   - the tags: one row per tag (an entry with two tags counts in both rows), the entries without a tag in one row
---     without `tag`;
---   - the projects: one row per `project` (an entry without one is in no row), sorted by minutes; the cases: one row
---     per `case_kind` and `case_flow` (an entry without a `case_kind` is in no row);
---   - the patterns: per ISO weekday (1 Monday .. 7 Sunday) and per quarter hour of the day (96 slots, an entry counts
---     in each slot with the minutes it covers there; `first`/`last`: the days whose first `work` begins or whose last
---     `work` ends in the slot).
---
--- Room for the target (Soll/Ist): every period row is where a later `target` and `balance` go.

local model = require("tasks_nvim.model")
local te = require("tasks_nvim.time_entries")

local M = {}

---Most tag rows one document lists (then `tags_truncated`); the period rows count every entry.
M.MAX_TAGS = 500

---Slots of a day: a quarter hour each.
M.SLOTS = 96

---ISO weekday of a day: 1 Monday .. 7 Sunday.
---@param date string
---@return integer
function M.weekday(date)
  -- 1970-01-05 was a Monday
  return model.days_between("1970-01-05", date) % 7 + 1
end

---The ISO week of a day: `YYYY-Www` (the year of its Thursday), its Monday and its Sunday.
---@param date string
---@return string key
---@return string monday
---@return string sunday
function M.iso_week(date)
  local wd = M.weekday(date)
  local monday = model.add_days(date, 1 - wd) --[[@as string]]
  local thursday = model.add_days(monday, 3) --[[@as string]]
  local year = thursday:sub(1, 4)
  local doy = model.days_between(year .. "-01-01", thursday) --[[@as integer]]
  return ("%s-W%02d"):format(year, math.floor(doy / 7) + 1), monday, model.add_days(monday, 6) --[[@as string]]
end

---The last day of the month of a day.
---@param date string
---@return string
local function month_end(date)
  local y, m = tonumber(date:sub(1, 4)), tonumber(date:sub(6, 7))
  local ny, nm = y, m + 1
  if nm == 13 then
    ny, nm = y + 1, 1
  end
  return model.add_days(("%04d-%02d-01"):format(ny, nm), -1) --[[@as string]]
end

---`HH:MM` of minutes since midnight (1440 is `24:00`).
---@param n integer
---@return string
local function hhmm(n)
  return ("%02d:%02d"):format(math.floor(n / 60), n % 60)
end

---The key of a sum: the type, an absence with its reason.
---@param e Tasks.TimeEntry
---@return string
local function sum_key(e)
  return e.reason and (e.type .. "/" .. e.reason) or e.type
end

---A list of sums by type, in the order of `types` (an absence by reason), and a function that adds one entry.
---@param types string[]
---@return table[] list
---@return fun(e: Tasks.TimeEntry, minutes?: integer)
local function sums(types)
  local order = {}
  for i, t in ipairs(types) do
    order[t] = i
  end
  local list, at = {}, {}
  local function add(e, minutes)
    local k = sum_key(e)
    local s = at[k]
    if not s then
      s = { type = e.type, reason = e.reason, minutes = 0, days = 0, count = 0 }
      at[k] = s
      list[#list + 1] = s
      table.sort(list, function(a, b)
        local oa, ob = order[a.type] or math.huge, order[b.type] or math.huge
        if oa ~= ob then
          return oa < ob
        end
        if a.type ~= b.type then
          return a.type < b.type
        end
        return (a.reason or "") < (b.reason or "")
      end)
    end
    s.count = s.count + 1
    if e.live then
      s.open = true
    end
    if e.open_start then
      s.open_start = true
    end
    if e.all_day then
      s.days = s.days + 1
    else
      s.minutes = s.minutes + (minutes or e.counted or e.minutes)
    end
  end
  return list, add
end

---The sums per category (`time_entries.CATEGORY_OF`) in the order of `time_entries.CATEGORIES`, and a function that adds
---one entry; an entry of a type outside every category is not in them.
---@param book Tasks.TimeBook
---@return table[] list
---@return fun(e: Tasks.TimeEntry, minutes?: integer)
local function category_sums(book)
  local list, at = {}, {}
  for _, c in ipairs(book.categories) do
    local row = { category = c.name, minutes = 0, days = 0, count = 0 }
    list[#list + 1] = row
    at[c.name] = row
  end
  local function add(e, minutes)
    local row = at[te.category(e.type, book) or ""]
    if not row then
      return
    end
    row.count = row.count + 1
    if e.live then
      row.open = true
    end
    if e.open_start then
      row.open_start = true
    end
    if e.all_day then
      row.days = row.days + 1
    else
      row.minutes = row.minutes + (minutes or e.counted or e.minutes)
    end
  end
  return list, add
end

---A period row: its key, its days cut to the window, and the sums of its entries.
---@param key string
---@param first string  the first day of the period
---@param last string   the last day of the period
---@param since string
---@param until_ string
---@param types string[]
---@param book Tasks.TimeBook
---@return table row
---@return fun(e: Tasks.TimeEntry)
local function period(key, first, last, since, until_, types, book)
  local from = first < since and since or first
  local to = last > until_ and until_ or last
  local by_type, add = sums(types)
  local by_category, add_category = category_sums(book)
  local row = {
    period = key,
    from = from,
    to = to,
    dates = model.days_between(from, to) + 1,
    partial = (first < since or last > until_) or nil,
    work = 0,
    by_type = by_type,
    by_category = by_category,
  }
  return row,
    function(e)
      add(e)
      add_category(e)
      if e.live then
        row.open = true
      end
      if e.open_start then
        row.open_start = true
      end
      if te.counts_as_work(e.type, book) and not e.all_day then
        row.work = row.work + (e.counted or e.minutes)
      end
    end
end

---@class Tasks.TimeStats
---@field zones string[]
---@field open? boolean           # An open entry of today is counted (its minutes grow, `time_entries.resolve_open`).
---@field open_start? boolean     # An entry with an open beginning is in the window (its length is missing).
---@field totals table[]
---@field days table[]
---@field weeks table[]
---@field months table[]
---@field years table[]
---@field tags table[]
---@field tags_truncated? boolean
---@field projects table[]        # One row per project (an entry without a project is in no row): minutes, days, count, by_type.
---@field cases table[]           # One row per case kind and flow (`case_kind` + `case_flow`): minutes, days, count.
---@field weekdays table[]
---@field quarters table[]

---The figures of the entries of `days` (as `time_entries.all` reads them) over the window `since` .. `until_`. A day
---outside the window or whose name is no day is skipped (the caller names its problems); a broken day counts with the
---entries it could read.
---@param days Tasks.TimeDay[]
---@param since string
---@param until_ string
---@param types string[]  the order of the types (`time_entries.TYPES`)
---@param book? Tasks.TimeBook  the types of the vault (`time_types.load`)
---@return Tasks.TimeStats
function M.build(days, since, until_, types, book)
  book = book or te.BOOK
  te.apply_priority(days, book)
  local totals, add_total_type = sums(types)
  local total_categories, add_total_category = category_sums(book)
  local function add_total(e)
    add_total_type(e)
    add_total_category(e)
  end
  local out = {
    by_category = total_categories,
    zones = {},
    totals = totals,
    days = {},
    weeks = {},
    months = {},
    years = {},
    tags = {},
    weekdays = {},
    quarters = {},
  }
  -- the rows of every period of the window, in order
  local day_add, week_add, month_add, year_add = {}, {}, {}, {}
  local week_of, month_of, year_of = {}, {}, {}
  local wd_add = {}
  for i = 1, 7 do
    local by_type, add = sums(types)
    local row = { weekday = i, dates = 0, worked = 0, work = 0, by_type = by_type }
    out.weekdays[i] = row
    wd_add[i] = function(e)
      add(e)
      if te.counts_as_work(e.type, book) and not e.all_day then
        row.work = row.work + (e.counted or e.minutes)
      end
    end
  end
  local slot_add = {}
  for s = 0, M.SLOTS - 1 do
    local by_type, add = sums(types)
    out.quarters[s + 1] = { slot = s, start = hhmm(s * 15), first = 0, last = 0, by_type = by_type }
    slot_add[s] = add
  end
  local date = since
  while date <= until_ do
    local row, add = period(date, date, date, since, until_, types, book)
    row.all_day = {}
    out.days[#out.days + 1] = row
    day_add[date] = { row = row, add = add }
    local wk, monday, sunday = M.iso_week(date)
    if not week_add[wk] then
      local r, a = period(wk, monday, sunday, since, until_, types, book)
      out.weeks[#out.weeks + 1] = r
      week_add[wk] = a
    end
    week_of[date] = wk
    local mk = date:sub(1, 7)
    if not month_add[mk] then
      local r, a = period(mk, mk .. "-01", month_end(date), since, until_, types, book)
      out.months[#out.months + 1] = r
      month_add[mk] = a
    end
    month_of[date] = mk
    local yk = date:sub(1, 4)
    if not year_add[yk] then
      local r, a = period(yk, yk .. "-01-01", yk .. "-12-31", since, until_, types, book)
      out.years[#out.years + 1] = r
      year_add[yk] = a
    end
    year_of[date] = yk
    local wrow = out.weekdays[M.weekday(date)]
    wrow.dates = wrow.dates + 1
    date = model.add_days(date, 1) --[[@as string]]
  end
  -- the entries
  local zones, tag_rows, tag_add = {}, {}, {}
  local untagged
  -- `begun`: the day's first beginning that is one (not the end of an entry with an open beginning)
  local first_of, last_of, begun = {}, {}, {}
  local function span(date_, from, to)
    first_of[date_] = math.min(first_of[date_] or from, from)
    last_of[date_] = math.max(last_of[date_] or to, to)
  end
  local function add_tag(tag, e)
    local k = tag or "\0"
    if not tag_add[k] then
      local by_type, add = sums(types)
      local row = { tag = tag, minutes = 0, days = 0, count = 0, by_type = by_type }
      tag_add[k] = function(x)
        add(x)
        row.count = row.count + 1
        if x.all_day then
          row.days = row.days + 1
        else
          row.minutes = row.minutes + (x.counted or x.minutes)
        end
      end
      if tag then
        tag_rows[#tag_rows + 1] = row
      else
        untagged = row
      end
    end
    tag_add[k](e)
  end
  -- the projects: one row per project (an entry without one is in no row), with the minutes per type as the tags have
  local project_rows, project_add = {}, {}
  local function add_project(e)
    local p = e.project
    if not p then
      return
    end
    if not project_add[p] then
      local by_type, add = sums(types)
      local row = { project = p, minutes = 0, days = 0, count = 0, by_type = by_type }
      project_add[p] = function(x)
        add(x)
        row.count = row.count + 1
        if x.live then
          row.open = true
        end
        if x.open_start then
          row.open_start = true
        end
        if x.all_day then
          row.days = row.days + 1
        else
          row.minutes = row.minutes + (x.counted or x.minutes)
        end
      end
      project_rows[#project_rows + 1] = row
    end
    project_add[p](e)
  end
  -- the cases: one row per case kind and flow (an entry without a `case_kind` is in no row)
  local case_rows, case_add = {}, {}
  local function add_case(e)
    if not e.case_kind then
      return
    end
    local k = e.case_kind .. "\0" .. (e.case_flow or "")
    if not case_add[k] then
      local row =
        { case_kind = e.case_kind, case_flow = e.case_flow, minutes = 0, days = 0, count = 0 }
      case_add[k] = function(x)
        row.count = row.count + 1
        if x.live then
          row.open = true
        end
        if x.open_start then
          row.open_start = true
        end
        if x.all_day then
          row.days = row.days + 1
        else
          row.minutes = row.minutes + (x.counted or x.minutes)
        end
      end
      case_rows[#case_rows + 1] = row
    end
    case_add[k](e)
  end
  for _, day in ipairs(days) do
    local d = day_add[day.date]
    if d and model.is_date(day.date) then
      if day.tz then
        zones[day.tz] = true
      end
      for _, e in ipairs(day.entries) do
        if e.live then
          out.open = true
        end
        if e.open_start then
          out.open_start = true
        end
        add_total(e)
        d.add(e)
        week_add[week_of[day.date]](e)
        month_add[month_of[day.date]](e)
        year_add[year_of[day.date]](e)
        wd_add[M.weekday(day.date)](e)
        if #e.tags == 0 then
          add_tag(nil, e)
        else
          for _, tag in ipairs(e.tags) do
            add_tag(tag, e)
          end
        end
        add_project(e)
        add_case(e)
        if e.all_day then
          d.row.all_day[#d.row.all_day + 1] = {
            id = day.id .. "#" .. e.n,
            area = day.area,
            type = e.type,
            reason = e.reason,
            title = e.title,
          }
        else
          -- only the parts that count (`time_entries.apply_priority`); an open entry covers its day up to now
          for _, seg in ipairs(e.segments or {}) do
            local from, to = seg[1], seg[2]
            for s = math.floor(from / 15), math.ceil(to / 15) - 1 do
              local lo, hi = math.max(from, s * 15), math.min(to, (s + 1) * 15)
              if hi > lo then
                slot_add[s](e, hi - lo)
              end
            end
            if te.counts_as_work(e.type, book) and to > from then
              span(day.date, from, to)
              begun[day.date] = math.min(begun[day.date] or from, from)
            end
          end
          if e.open_start and te.counts_as_work(e.type, book) then
            local to = te.minutes_of(e["end"], true) --[[@as integer]]
            span(day.date, to, to)
          end
        end
      end
    end
  end
  -- the beginning and the end of the work of each day
  for _, row in ipairs(out.days) do
    local f, l = first_of[row.period], last_of[row.period]
    if f then
      -- 24:00 is an end, never a beginning
      row.first, row["last"] = f < 1440 and hhmm(f) or nil, hhmm(l)
      if begun[row.period] == f then
        local q = out.quarters[math.floor(f / 15) + 1]
        q.first = q.first + 1
      end
      local q = out.quarters[math.floor((l - 1) / 15) + 1]
      q["last"] = q["last"] + 1
      local wrow = out.weekdays[M.weekday(row.period)]
      wrow.worked = wrow.worked + 1
    end
    table.sort(row.all_day, function(a, b)
      return a.id < b.id
    end)
  end
  for z in pairs(zones) do
    out.zones[#out.zones + 1] = z
  end
  table.sort(out.zones)
  -- the tags: most minutes first, then most days, then by name; the entries without a tag last
  table.sort(tag_rows, function(a, b)
    if a.minutes ~= b.minutes then
      return a.minutes > b.minutes
    end
    if a.days ~= b.days then
      return a.days > b.days
    end
    return a.tag < b.tag
  end)
  if #tag_rows > M.MAX_TAGS then
    tag_rows = vim.list_slice(tag_rows, 1, M.MAX_TAGS)
    out.tags_truncated = true
  end
  if untagged then
    tag_rows[#tag_rows + 1] = untagged
  end
  out.tags = tag_rows
  -- the projects: most minutes first, then most days, then by name
  table.sort(project_rows, function(a, b)
    if a.minutes ~= b.minutes then
      return a.minutes > b.minutes
    end
    if a.days ~= b.days then
      return a.days > b.days
    end
    return a.project < b.project
  end)
  out.projects = project_rows
  -- the cases: by kind, then by flow (no flow last)
  table.sort(case_rows, function(a, b)
    if a.case_kind ~= b.case_kind then
      return a.case_kind < b.case_kind
    end
    return (a.case_flow or "~") < (b.case_flow or "~")
  end)
  out.cases = case_rows
  return out
end

return M
