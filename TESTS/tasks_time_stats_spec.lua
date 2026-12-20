-- TESTS/tasks_time_stats_spec.lua -- the figures of the calendar entries over a window (`tasks_nvim.time_stats`,
-- the document `tasks.time_stats`, `tasks time stats`): every period of the window is a row, also an empty day; the
-- ISO week over the turn of the year; a day-long absence counts as a day and is named on its day, never as minutes;
-- `24:00` closes the day; the wall times are counted as written, whatever zone the day names; a broken day file
-- counts with what it could read and is named; the tags with the untagged row last; the weekdays and the quarter
-- hours. Every name and time is invented.
-- @scans-data: the folders it lists are the fixture vault in the temp folder

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local api = require("tasks_nvim.api")
  local ts = require("tasks_nvim.time_stats")

  -- ── the calendar arithmetic ──
  eq(ts.weekday("2026-01-05"), 1, "a Monday")
  eq(ts.weekday("2026-01-04"), 7, "a Sunday")
  eq({ ts.iso_week("2025-12-29") }, { "2026-W01", "2025-12-29", "2026-01-04" })
  eq({ ts.iso_week("2027-01-01") }, { "2026-W53", "2026-12-28", "2027-01-03" }, "2026 has 53 weeks")
  eq(
    ts.iso_week("2021-01-03"),
    "2020-W53",
    "a Sunday in January can be in the last week of the year before"
  )
  eq(ts.iso_week("2024-12-30"), "2025-W01")

  local root = F.vault(H)
  local AREA = "lib.nvim"
  local function day(date, body, tz)
    H.write(
      root .. "/" .. AREA .. "/TIME/" .. date .. ".md",
      "---\ndate: " .. date .. "\n" .. (tz and ("tz: " .. tz .. "\n") or "") .. "---\n\n" .. body
    )
  end
  -- a Monday in Vienna, with a late entry up to midnight
  day(
    "2026-12-28",
    table.concat({
      "- 08:00-08:30 travel: Train",
      "- 08:50-12:00 work: Case one #sap-100001",
      "- 12:00-12:30 break",
      "- 12:30-17:10 work: Case two #sap-100002 #cs-7",
      "- 23:00-24:00 work: Late #sap-100001",
      "",
    }, "\n"),
    "Europe/Vienna"
  )
  -- a Tuesday in New York: its wall times count as written
  day("2026-12-29", "- 09:00-10:00 work: Call\n", "America/New_York")
  -- a Wednesday off, with a note of the day
  day("2026-12-30", "- all-day absence/vacation: Away\n- all-day note: Birthday #private\n")
  -- the turn of the year: a broken line, the entries it can read still count
  day("2027-01-01", "- all-day absence/holiday: New Year\n- 9 to 5 work\n- 10:00-10:15 away\n")
  -- outside the window: never counted
  day("2027-01-04", "- 09:00-17:00 work\n")

  local function call(params)
    local text = api.call("time_stats", { params = params }, { root = root, today = F.TODAY })
    return vim.json.decode(text), text
  end
  local d, text = call({ since = "2026-12-27", ["until"] = "2027-01-02" })
  eq(d.kind, "tasks.time_stats", text)
  eq(d.types, require("tasks_nvim.time_entries").TYPES)
  ok(not text:find(root, 1, true), "no path of this machine")

  -- every day of the window is a row, also an empty one
  eq(#d.days, 7)
  eq(d.days[1].period, "2026-12-27")
  eq(d.days[1].work, 0)
  eq(d.days[1].by_type, {})
  eq(d.days[1].all_day, {})
  eq(d.days[1].first, nil, "no work, no beginning")
  eq(d.days[7].period, "2027-01-02")

  -- the Monday: work, first and last, 24:00 closes the day
  local mon = d.days[2]
  eq(mon.period, "2026-12-28")
  eq(mon.work, 190 + 280 + 60 + 30, "the short break counts as work time")
  eq(mon.first, "08:50")
  eq(mon["last"], "24:00")
  eq(
    vim.tbl_map(function(s)
      return s.type
    end, mon.by_type),
    { "work", "break", "travel" },
    "in the order of the types"
  )

  -- the zone does not shift the wall times; the zones are named
  eq(d.days[3].first, "09:00")
  eq(d.days[3].work, 60)
  eq(d.zones, { "America/New_York", "Europe/Vienna" })

  -- a day-long absence counts as a day and is named on its day
  local wed = d.days[4]
  eq(wed.work, 0)
  eq(#wed.all_day, 2)
  eq(wed.all_day[1].id, AREA .. "/2026-12-30#1")
  eq(wed.all_day[1].reason, "vacation")
  eq(wed.all_day[2].type, "note")
  local absence = wed.by_type[1]
  eq(absence, { type = "absence", reason = "vacation", minutes = 0, days = 1, count = 1 })

  -- the broken day counts with what it could read, and is named
  local fri = d.days[6]
  eq(fri.period, "2027-01-01")
  eq(fri.all_day[1].reason, "holiday")
  eq(fri.by_type[1].type, "away")
  eq(fri.by_type[1].minutes, 15)
  eq(#d.problems, 1)
  eq(d.problems[1].id, AREA .. "/2027-01-01")
  eq(d.problems[1].code, "time-bad-time")

  -- the totals: absences by reason, never minutes for a day-long entry
  local totals = {}
  for _, s in ipairs(d.totals) do
    totals[s.type .. (s.reason and ("/" .. s.reason) or "")] = s
  end
  eq(totals.work.minutes, 530 + 60)
  eq(totals.work.count, 4)
  eq(totals["absence/vacation"].days, 1)
  eq(totals["absence/holiday"].days, 1)
  eq(totals["absence/holiday"].minutes, 0)
  eq(totals.note.days, 1)

  -- the periods: the ISO week over the turn of the year, months and years cut to the window
  eq(
    vim.tbl_map(function(r)
      return r.period
    end, d.weeks),
    { "2026-W52", "2026-W53" }
  )
  eq(d.weeks[1].from, "2026-12-27")
  eq(d.weeks[1].to, "2026-12-27")
  eq(d.weeks[1].partial, true)
  eq(d.weeks[1].dates, 1)
  eq(d.weeks[2].work, 620)
  eq(d.weeks[2].dates, 6)
  eq(
    vim.tbl_map(function(r)
      return r.period
    end, d.months),
    { "2026-12", "2027-01" }
  )
  eq(d.months[1].work, 620)
  eq(d.months[2].work, 0)
  eq(d.years[2].from, "2027-01-01")
  eq(d.years[2].partial, true)

  -- the tags: most minutes first, an entry with two tags in both, the untagged row last without a tag
  eq(
    vim.tbl_map(function(r)
      return r.tag or "-"
    end, d.tags),
    { "cs-7", "sap-100002", "sap-100001", "private", "-" }
  )
  eq(d.tags[1].minutes, 280)
  eq(d.tags[3].minutes, 190 + 60)
  eq(d.tags[3].count, 2)
  eq(d.tags[4].days, 1)
  eq(d.tags[4].minutes, 0)
  local untagged = d.tags[#d.tags]
  eq(untagged.tag, nil)
  eq(untagged.count, 6, "train, break, call, vacation, holiday, away")

  -- the weekdays: how many such days, how many with work
  eq(#d.weekdays, 7)
  eq(d.weekdays[1].dates, 1)
  eq(d.weekdays[1].worked, 1)
  eq(d.weekdays[1].work, 560)
  eq(d.weekdays[3].worked, 0, "the Wednesday off")
  eq(d.weekdays[7].dates, 1)

  -- the quarter hours: minutes covered in each slot, first and last of the days
  eq(#d.quarters, 96)
  local q = d.quarters
  eq(q[1].start, "00:00")
  eq(q[96].start, "23:45")
  eq(q[36].by_type, { { type = "work", minutes = 10, days = 0, count = 1 } }, "08:50-09:00")
  eq(q[33].by_type, { { type = "travel", minutes = 15, days = 0, count = 1 } }, "08:00-08:15")
  eq(q[35].by_type, {}, "08:30-08:45: nothing")
  eq(q[36].first, 1)
  eq(q[37].first, 1, "the call at 09:00")
  eq(q[96]["last"], 1, "24:00 ends in the last slot")
  eq(q[96].by_type[1].minutes, 15)
  eq(q[41].by_type, {
    { type = "work", minutes = 15, days = 0, count = 1 },
    { type = "away", minutes = 15, days = 0, count = 1 },
  }, "10:00-10:15: the case of Monday and the away of New Year")
  local slot_minutes = 0
  for _, row in ipairs(q) do
    for _, s in ipairs(row.by_type) do
      slot_minutes = slot_minutes + s.minutes
    end
  end
  eq(slot_minutes, 590 + 30 + 30 + 15, "the slots hold every timed minute once")

  -- an area narrows, a group too; an unknown one is refused
  local other = call({ since = "2026-12-27", ["until"] = "2027-01-02", area = "cascade.nvim" })
  eq(other.totals, {})
  eq(#other.days, 7, "the empty days are still rows")
  eq(call({ since = "2026-12-27", ["until"] = "2027-01-02", area = "nope" }).code, "not_found")
  -- the window
  eq(call({ since = "2027-01-02", ["until"] = "2026-12-27" }).code, "invalid_argument")
  eq(
    call({ since = "2025-01-01", ["until"] = "2026-12-31" }).code,
    "invalid_argument",
    "400 days at most"
  )
  eq(call({ since = "2026-12-27" }).code, "invalid_argument", "until is needed")
  eq(
    call({ since = "2026-12-27", ["until"] = "2027-01-02", type = "work" }).code,
    "invalid_argument"
  )
  local one = call({ since = "2026-12-28", ["until"] = "2026-12-28" })
  eq(#one.days, 1)
  eq(one.weeks[1].partial, true)
  ok(
    vim.tbl_contains(
      vim.json.decode((api.call("hello", {}, { root = root }))).capabilities,
      "time_stats"
    )
  )

  -- the rev follows the day files
  local before = d.rev
  day("2026-12-31", "- 09:00-09:15 work\n")
  local after = call({ since = "2026-12-27", ["until"] = "2027-01-02" })
  ok(after.rev ~= before, "a new day file changes the rev")
  eq(after.days[5].work, 15)

  -- ── tasks time stats ──
  local out, err = {}, {}
  local code = require("tasks_nvim.cli").run({
    "time",
    "stats",
    "--since=2026-12-27",
    "--until=2027-01-02",
    "--by=week",
    "--vault=" .. root,
    "--today=" .. F.TODAY,
  }, {
    out = function(x)
      out[#out + 1] = x
    end,
    err = function(x)
      err[#err + 1] = x
    end,
  })
  local cli_text = table.concat(out)
  eq(code, 0, table.concat(err))
  has(cli_text, "2026-W52\t2026-12-27..2026-12-27\twork 0:00\t\n")
  has(cli_text, "2026-W53\t2026-12-28..2027-01-02\twork 10:35\twork=10:05 break=0:30 away=0:15")
  has(cli_text, "absence/holiday=1d absence/vacation=1d")
  has(cli_text, "tag\tsap-100002\t4:40\twork=4:40\n")
  has(cli_text, "tag\t(none)\t")
  has(table.concat(err), "warn: lib.nvim/TIME/2027-01-01.md: line")
  out, err = {}, {}
  code = require("tasks_nvim.cli").run({ "time", "stats", "--by=fortnight", "--vault=" .. root }, {
    out = function(x)
      out[#out + 1] = x
    end,
    err = function(x)
      err[#err + 1] = x
    end,
  })
  eq(code, 2)
  has(table.concat(err), "--by must be day, week, month or year")

  -- a --since after today without --until is that one day, not "since is after until"
  out, err = {}, {}
  code = require("tasks_nvim.cli").run({
    "time",
    "stats",
    "--since=2026-12-28",
    "--by=day",
    "--vault=" .. root,
    "--today=" .. F.TODAY,
  }, {
    out = function(x)
      out[#out + 1] = x
    end,
    err = function(x)
      err[#err + 1] = x
    end,
  })
  eq(code, 0, table.concat(err))
  has(table.concat(out), "2026-12-28\t2026-12-28..2026-12-28\twork 9:20\t")

  -- an --until before this month without --since begins on the first of its own month (review of ffee5f0)
  out, err = {}, {}
  code = require("tasks_nvim.cli").run({
    "time",
    "stats",
    "--until=2026-09-30",
    "--by=month",
    "--vault=" .. root,
    "--today=" .. F.TODAY,
  }, {
    out = function(x)
      out[#out + 1] = x
    end,
    err = function(x)
      err[#err + 1] = x
    end,
  })
  eq(code, 0, table.concat(err))
  has(table.concat(out), "2026-09\t2026-09-01..2026-09-30\twork 0:00\t")

  -- ── a second vault: overlaps, two areas on one day, the bounds ──
  local root2 = F.vault(H)
  local function day2(area, date, body)
    H.write(
      root2 .. "/" .. area .. "/TIME/" .. date .. ".md",
      "---\ndate: " .. date .. "\n---\n\n" .. body
    )
  end
  local function call2(params)
    local t = api.call("time_stats", { params = params }, { root = root2, today = F.TODAY })
    return vim.json.decode(t)
  end
  -- overlapping entries of one type count each minute once (`time_entries.apply_priority`)
  day2("lib.nvim", "2026-03-02", "- 09:00-10:00 work: A\n- 09:30-10:30 work: B\n")
  -- the same day in a second area: summed, first and last over both
  day2("cascade.nvim", "2026-03-02", "- 07:30-08:00 work: Early\n- 18:00-18:15 work: Late\n")
  local o = call2({ since = "2026-03-02", ["until"] = "2026-03-02" })
  eq(o.days[1].work, 90 + 30 + 15, "the overlap counts once, the second area adds")
  eq(o.days[1].first, "07:30", "the earliest of both areas")
  eq(o.days[1]["last"], "18:15", "the latest of both areas")
  eq(o.weekdays[1].worked, 1, "one day, though two areas")
  local slot = o.quarters[9 * 4 + 2 + 1] -- 09:30
  eq(slot.start, "09:30")
  eq(slot.by_type, { { type = "work", minutes = 15, days = 0, count = 1 } })
  eq(o.quarters[9 * 4 + 1].by_type[1].minutes, 15, "09:00 is covered by A")
  eq(o.quarters[30 + 1].first, 1, "07:30 begins the day")
  eq(o.quarters[9 * 4 + 1].first, 0, "the first of lib.nvim is not the first of the day")

  -- the window: exactly 400 days pass, 401 are refused
  local model = require("tasks_nvim.model")
  local d400 = call2({ since = "2026-01-01", ["until"] = model.add_days("2026-01-01", 399) })
  eq(d400.kind, "tasks.time_stats", vim.inspect(d400.message))
  eq(#d400.days, 400)
  eq(
    call2({ since = "2026-01-01", ["until"] = model.add_days("2026-01-01", 400) }).code,
    "invalid_argument"
  )

  -- more than 500 tags: the ones with the fewest minutes go, the row without a tag stays last
  local a, b = {}, {}
  for i = 1, 300 do
    a[#a + 1] = ("- 08:00-08:15 work: x #t%03d"):format(i)
  end
  for i = 301, 502 do
    b[#b + 1] = ("- 08:00-08:15 work: x #t%03d"):format(i)
  end
  -- one tag with more minutes, so it is first and never cut
  b[#b + 1] = "- 09:00-11:00 work: big #t999"
  b[#b + 1] = "- 12:00-12:30 break"
  day2("lib.nvim", "2026-05-04", table.concat(a, "\n") .. "\n")
  day2("lib.nvim", "2026-05-05", table.concat(b, "\n") .. "\n")
  local many = call2({ since = "2026-05-04", ["until"] = "2026-05-05" })
  eq(many.problems, {})
  eq(many.tags_truncated, true)
  eq(#many.tags, ts.MAX_TAGS + 1, "500 tags and the row without a tag")
  eq(many.tags[1].tag, "t999")
  eq(many.tags[#many.tags].tag, nil)
  eq(many.tags[#many.tags].minutes, 30)
  eq(many.tags[ts.MAX_TAGS].tag, "t499", "a tie of minutes is cut by name")
  eq(
    many.days[2].work,
    15 + 120 + 30,
    "the period rows count every entry, cut or not (the same quarter hour once)"
  )
end
