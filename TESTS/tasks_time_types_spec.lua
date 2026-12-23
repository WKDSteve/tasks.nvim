-- TESTS/tasks_time_types_spec.lua -- the types of work time (`meeting`, `customer_call`, `internal_call`,
-- `online_meeting`, `training`, `online_training`, `administrative`) and the category `work_time`: the line format, the table `time_entries.CATEGORY_OF`, the
-- `time_types` of the documents, the sums, `first`/`last` and the balance, the overlap rule, the iCalendar reader.
-- Every name and time is invented.
-- @scans-data: the folders it lists are the fixture vault in the temp folder

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local api = require("tasks_nvim.api")
  local te = require("tasks_nvim.time_entries")
  local ics = require("tasks_nvim.ics_io")

  -- ── the types and the category table ──
  eq(vim.list_slice(te.TYPES, 1, 8), {
    "work",
    "meeting",
    "customer_call",
    "internal_call",
    "online_meeting",
    "training",
    "online_training",
    "administrative",
  }, "the new types follow work")
  for _, t in ipairs({ "work", "meeting", "customer_call", "internal_call", "online_meeting" }) do
    ok(te.is_type(t), t)
    eq(te.category(t), "work_time", t)
  end
  for _, t in ipairs({ "away", "travel", "note" }) do
    eq(te.category(t), nil, t .. " stays outside")
  end
  eq(te.category("nonsense"), nil)

  -- ── further training: work time, shown apart, covers an imported entry like any work ──
  for _, t in ipairs({ "training", "online_training" }) do
    ok(te.is_type(t), t)
    eq(te.category(t), "work_time", t)
    ok(te.counts_as_work(t), t .. " counts as work time")
    ok(not te.TARGET_TYPES[t], t .. " does not lower the target")
    ok(te.COVER_TYPES[t], t .. " covers an imported entry")
    local line = "- 09:00-10:30 " .. t .. ": Course"
    local parsed = assert(te.parse_line(line))
    eq(parsed.minutes, 90)
    eq(te.entry_line(parsed), line)
  end
  eq(te.TYPE_LABELS.training, { de = "Weiterbildung", en = "Training" })
  eq(te.TYPE_LABELS.online_training, { de = "Online-Weiterbildung", en = "Online training" })

  -- ── administrative work: work time like a meeting, does not lower the target, and its own word on the wire ──
  ok(te.is_type("administrative"), "administrative is a type")
  eq(te.category("administrative"), "work_time")
  ok(te.counts_as_work("administrative"), "administrative counts as work time")
  ok(not te.TARGET_TYPES.administrative, "administrative does not lower the target")
  ok(te.COVER_TYPES.administrative, "administrative covers an imported entry")
  eq(te.TYPE_LABELS.administrative, { de = "Administratives", en = "Administrative" })
  do
    local line = "- 13:00-13:45 administrative: Expense report"
    local parsed = assert(te.parse_line(line))
    eq(parsed.type, "administrative")
    eq(parsed.minutes, 45)
    eq(te.entry_line(parsed), line)
    local seen = {}
    for _, t in ipairs(te.TYPES) do
      ok(not seen[t], "no type is listed twice: " .. t)
      seen[t] = true
    end
  end

  -- ── the line format, both ways ──
  local e = assert(te.parse_line("- 09:00-10:00 customer_call: Sync #t1"))
  eq(e.type, "customer_call")
  eq(e.minutes, 60)
  eq(te.entry_line(e), "- 09:00-10:00 customer_call: Sync #t1")

  -- ── the documents ──
  local root = F.vault(H)
  local AREA = "lib.nvim"
  H.write(
    root .. "/" .. AREA .. "/TIME/2026-12-07.md",
    table.concat({
      "---",
      "date: 2026-12-07",
      "tz: Europe/Vienna",
      "---",
      "",
      "- 08:00-09:00 work: Plain",
      "- 09:00-10:00 customer_call: Call",
      "- 10:00-10:30 break",
      "- 10:30-11:00 internal_call: Chat",
      "- 11:00-11:30 meeting: Plan",
      "- 11:15-12:00 online_meeting: Webinar",
      "- 13:00-14:00 travel",
      "",
    }, "\n")
  )
  local function call(method, params)
    local text = api.call(method, { params = params }, { root = root, today = F.TODAY })
    return vim.json.decode(text), text
  end
  local d = call("time_stats", { since = "2026-12-07", ["until"] = "2026-12-07" })
  eq(d.types, te.TYPES)
  eq(d.time_types[2], {
    name = "meeting",
    category = "work_time",
    counts_as_work = true,
    reduces_target = false,
    label = { de = "Meeting", en = "Meeting" },
  })
  eq(d.time_types[#d.time_types].name, "note")
  eq(d.time_types[#d.time_types].category, nil, "a type outside every category has none")
  eq(d.time_categories[1].name, "work_time")
  local day = d.days[1]
  -- 60 work + 60 call + 30 break + 30 chat + 30 meeting + (11:30-12:00 of the webinar: 11:15-11:30 lies in the meeting) 30
  eq(
    day.work,
    60 + 60 + 30 + 30 + 30 + 30,
    "the types of the category count as work time, an overlap once"
  )
  eq(day.first, "08:00")
  eq(day["last"], "12:00", "the travel after it is no work time")
  local by = {}
  for _, s in ipairs(day.by_type) do
    by[s.type] = s.minutes
  end
  eq(by.customer_call, 60, "by_type keeps each type apart")
  eq(by.internal_call, 30)
  eq(by.meeting, 30)
  eq(by.online_meeting, 30, "the covered quarter hour counts once, for the earlier entry")
  eq(by.work, 60)
  eq(d.weekdays[1].work, day.work, "the pattern of the weekday counts the category")
  eq(d.weekdays[1].worked, 1)
  local e1 = call("time_entries", { since = "2026-12-07", ["until"] = "2026-12-07" })
  eq(e1.time_types, d.time_types)

  -- a day with only a call still has a first and a last
  H.write(
    root .. "/" .. AREA .. "/TIME/2026-12-08.md",
    "---\ndate: 2026-12-08\n---\n\n- 14:00-15:00 meeting: Solo\n"
  )
  local d2 = call("time_stats", { since = "2026-12-08", ["until"] = "2026-12-08" })
  eq(d2.days[1].work, 60)
  eq({ d2.days[1].first, d2.days[1]["last"] }, { "14:00", "15:00" })

  -- ── iCalendar: a category that is a type gives the type ──
  local text = table.concat({
    "BEGIN:VCALENDAR",
    "VERSION:2.0",
    "PRODID:-//spec//EN",
    "BEGIN:VEVENT",
    "UID:a1@spec",
    "DTSTART:20261207T090000Z",
    "DTEND:20261207T100000Z",
    "SUMMARY:Sync",
    "CATEGORIES:Customer_Call",
    "END:VEVENT",
    "END:VCALENDAR",
    "",
  }, "\r\n")
  local doc, rep = ics.to_blocks(text, { tz = "Europe/Vienna" })
  ok(#doc.entries == 1, vim.inspect(rep))
  eq(doc.entries[1].type, "customer_call")
end
