-- TESTS/tasks_time_pause_spec.lua -- the types of breaks and absences (`lunch_break`, `pto`, `vacation`,
-- `paid_absence`, `unpaid`), the categories `break` and `absence`, the flags `counts_as_work` and `reduces_target`,
-- the sums per category, the line format and the iCalendar reader. Every name and time is invented.
-- @scans-data: the folders it lists are the fixture vault in the temp folder

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local api = require("tasks_nvim.api")
  local te = require("tasks_nvim.time_entries")
  local ics = require("tasks_nvim.ics_io")

  -- ── the tables ──
  for _, t in ipairs({ "lunch_break", "pto", "vacation", "paid_absence", "unpaid" }) do
    ok(te.is_type(t), t)
  end
  eq(te.is_type("lunchbreak"), false, "an unknown word stays unknown")
  eq(te.category("break"), "break")
  eq(te.category("lunch_break"), "break")
  for _, t in ipairs({ "absence", "pto", "vacation", "paid_absence", "unpaid" }) do
    eq(te.category(t), "absence", t)
  end
  eq(te.counts_as_work("break"), true, "the short break counts as work time")
  eq(te.counts_as_work("lunch_break"), false, "the lunch break does not")
  eq(te.counts_as_work("vacation"), false)
  eq(te.TARGET_TYPES.pto and te.TARGET_TYPES.vacation and te.TARGET_TYPES.paid_absence, true)
  eq(te.TARGET_TYPES.unpaid, nil, "unpaid does not lower the target")
  eq(te.TARGET_TYPES.absence, nil, "the older absence keeps its meaning")

  -- ── the line format, both ways ──
  for _, line in ipairs({
    "- 12:00-12:30 lunch_break",
    "- all-day pto: Brueckentag",
    "- all-day vacation: Sommer #urlaub",
    "- 14:00-15:00 paid_absence: Arzt",
    "- 15:00-16:00 unpaid",
  }) do
    local e = assert(te.parse_line(line))
    eq(te.entry_line(e), line)
  end
  eq(te.parse_line("- 12:00-12:30 lunch_break/sick") == nil, true, "only an absence has a reason")

  -- ── the documents ──
  local root = F.vault(H)
  local AREA = "lib.nvim"
  H.write(
    root .. "/" .. AREA .. "/TIME/2026-12-07.md",
    table.concat({
      "---",
      "date: 2026-12-07",
      "---",
      "",
      "- 08:00-12:00 work: Morning",
      "- 10:00-10:15 break",
      "- 12:00-12:45 lunch_break",
      "- 13:00-15:00 paid_absence: Visit",
      "- 15:00-15:30 unpaid",
      "",
    }, "\n")
  )
  H.write(
    root .. "/" .. AREA .. "/TIME/2026-12-08.md",
    "---\ndate: 2026-12-08\n---\n\n- all-day vacation: Trip\n"
  )
  H.write(
    root .. "/" .. AREA .. "/TIME/2026-12-09.md",
    "---\ndate: 2026-12-09\n---\n\n- all-day absence/vacation: Old form\n- all-day pto\n"
  )
  local function call(method, params)
    local text = api.call(method, { params = params }, { root = root, today = F.TODAY })
    return vim.json.decode(text)
  end
  local d = call("time_stats", { since = "2026-12-07", ["until"] = "2026-12-09" })
  local info = {}
  for _, t in ipairs(d.time_types) do
    info[t.name] = t
  end
  eq(info.lunch_break.counts_as_work, false)
  eq(info.lunch_break.category, "break")
  eq(info["break"].counts_as_work, true)
  eq(info.vacation.reduces_target, true)
  eq(info.pto.reduces_target, true)
  eq(info.paid_absence.reduces_target, true)
  eq(info.unpaid.reduces_target, false)
  eq(info.absence.reduces_target, false)
  eq(info.work.reduces_target, false)
  eq({ d.time_categories[1].name, d.time_categories[2].name, d.time_categories[3].name }, {
    "work_time",
    "break",
    "absence",
  })

  local day = d.days[1]
  -- the break lies inside the work line: work time counts once; the lunch break does not count
  eq(day.work, 240, "the break within work counts once, lunch break and absences are no work")
  eq(day.first, "08:00")
  eq(day["last"], "12:00", "the lunch break and the absences after it are no work time")
  local by = {}
  for _, s in ipairs(day.by_type) do
    by[s.type] = s.minutes
  end
  eq(by.lunch_break, 45)
  eq(by.paid_absence, 120)
  eq(by.unpaid, 30)
  eq(by["break"], 0, "the break was covered by the earlier work line, counted once")
  local cats = {}
  for _, c in ipairs(day.by_category) do
    cats[c.category] = c
  end
  eq(cats.work_time.minutes, 240)
  eq(cats["break"].minutes, 45, "the lunch break")
  eq(cats.absence.minutes, 150, "paid absence and unpaid together")

  local trip = d.days[2]
  eq(trip.work, 0)
  eq(trip.all_day[1].type, "vacation")
  local tcats = {}
  for _, c in ipairs(trip.by_category) do
    tcats[c.category] = c
  end
  eq(tcats.absence.days, 1, "a day-long vacation is a day, not minutes")
  eq(tcats.absence.minutes, 0)
  -- both forms of vacation in one day stay apart in by_type
  local seen = {}
  for _, s in ipairs(d.days[3].by_type) do
    seen[s.type .. (s.reason and ("/" .. s.reason) or "")] = s.days
  end
  eq(seen["absence/vacation"], 1)
  eq(seen.pto, 1)
  local total = {}
  for _, c in ipairs(d.by_category) do
    total[c.category] = c.days
  end
  eq(total.absence, 3, "totals per category: vacation, absence/vacation and pto days")

  -- a stand-alone break counts as work time, the lunch break next to it not
  H.write(
    root .. "/" .. AREA .. "/TIME/2026-12-10.md",
    "---\ndate: 2026-12-10\n---\n\n- 09:00-09:15 break\n- 12:00-12:30 lunch_break\n"
  )
  local d2 = call("time_stats", { since = "2026-12-10", ["until"] = "2026-12-10" })
  eq(d2.days[1].work, 15)
  eq({ d2.days[1].first, d2.days[1]["last"] }, { "09:00", "09:15" })

  -- ── iCalendar: a category that is a type gives the type ──
  local function ev(cat)
    return table.concat({
      "BEGIN:VCALENDAR",
      "VERSION:2.0",
      "PRODID:-//spec//EN",
      "BEGIN:VEVENT",
      "UID:a1@spec",
      "DTSTART:20261207T120000Z",
      "DTEND:20261207T123000Z",
      "SUMMARY:Gap",
      "CATEGORIES:" .. cat,
      "END:VEVENT",
      "END:VCALENDAR",
      "",
    }, "\r\n")
  end
  for _, t in ipairs({ "lunch_break", "pto", "paid_absence", "unpaid", "vacation" }) do
    local doc, rep = ics.to_blocks(ev(t), { tz = "Europe/Vienna" })
    ok(#doc.entries == 1, vim.inspect(rep))
    eq(doc.entries[1].type, t)
  end
  local doc = ics.to_blocks(ev("lunchtime"), { tz = "Europe/Vienna" })
  eq(doc.entries[1].type, ics.DEFAULT_TYPE, "an unknown word stays unknown")
end
