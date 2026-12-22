-- TESTS/tasks_ics_calendars_spec.lua -- the calendars `time_export_ics` writes beside the work time (capability
-- `time_export_calendars`): the private study time, the meetings and the open tasks with a date, each alone, with a
-- head, a name and UIDs of its own; the work time as it was. Every title is invented.
-- @scans-data: the folders it lists are the fixture vault in the temp folder

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local here = vim.fs.dirname(debug.getinfo(1, "S").source:sub(2))
  local F = dofile(here .. "/fixture.lua")
  local cli = require("tasks_nvim.cli")
  local contract = require("tasks_nvim.contract")
  local ics = require("tasks_nvim.ics_io")

  local root = F.vault(H)
  local AREA = "lib.nvim"
  local base = root .. "/" .. AREA
  local SALT = string.rep("ab", 16)
  local ZONE = "Europe/Vienna"
  local WINDOW = { from = "2026-12-01", to = "2026-12-31", tz = ZONE }

  local function export(calendar, extra)
    local params = vim.tbl_extend("force", WINDOW, { calendar = calendar }, extra or {})
    local doc, err = contract.time_export_ics(params, { root = root, ics_salt = SALT })
    ok(doc, vim.inspect(err))
    return doc
  end

  ---The events of a text by title: `{ uid, start, stop }`, each as written.
  local function events(text)
    local out = {}
    for block in text:gsub("\r\n ", ""):gmatch("BEGIN:VEVENT\r\n(.-)END:VEVENT\r\n") do
      out[block:match("SUMMARY:([^\r]*)")] = {
        uid = block:match("UID:([^\r]*)"),
        start = block:match("DTSTART[:;]([^\r]*)"),
        stop = block:match("DTEND[:;]([^\r]*)"),
        block = block,
      }
    end
    return out
  end

  ---What our own reader makes of a text: it must take every event, without a word.
  local function read_back(text)
    local blocks, report = ics.to_blocks(text, { tz = ZONE })
    ok(blocks, vim.inspect(report))
    eq(report.skipped, 0, vim.inspect(report.messages))
    eq(report.messages, {})
    return vim.tbl_map(function(e)
      local slot = e.all_day and "all-day" or (e.start .. "-" .. e["end"])
      return ("%s %s %s"):format(e.date, slot, e.title or "")
    end, blocks.entries)
  end

  local function meeting(slug, lines, body)
    H.write(
      base .. "/MEETINGS/" .. slug .. ".md",
      "---\n" .. table.concat(lines, "\n") .. "\n---\n" .. (body or "")
    )
  end
  local function task(slug, lines, folder)
    H.write(
      base .. "/" .. (folder or "ROADMAP/tasks") .. "/" .. slug .. ".md",
      "---\n" .. table.concat(lines, "\n") .. "\n---\n\nSECRET note in the body.\n"
    )
  end

  -- ── the work time first, before anything else is there ──
  H.write(
    base .. "/TIME/2026-12-07.md",
    "---\ndate: 2026-12-07\ntz: Europe/Vienna\n---\n\n- 09:00-10:00 work: Case\n"
  )
  local work = export(nil)
  eq(work.calendar, nil)
  eq(
    work.text,
    table.concat({
      "BEGIN:VCALENDAR",
      "VERSION:2.0",
      "PRODID:-//tasks.nvim//time entries//EN",
      "CALSCALE:GREGORIAN",
      "METHOD:PUBLISH",
      "BEGIN:VEVENT",
      "UID:"
        .. vim.fn.sha256(SALT .. "\nlib.nvim|2026-12-07|09:00|work|"):sub(1, 32)
        .. "@tasks.nvim",
      "DTSTAMP:20261207T000000Z",
      "DTSTART:20261207T080000Z",
      "DTEND:20261207T090000Z",
      "SUMMARY:Case",
      "END:VEVENT",
      "END:VCALENDAR",
      "",
    }, "\r\n"),
    "the bytes subscribers have had from the beginning"
  )

  -- ── study time: the same hour and type, a calendar of its own ──
  H.write(
    base .. "/STUDY/2026-12-07.md",
    "---\ndate: 2026-12-07\ntz: Europe/Vienna\n---\n\n- 09:00-10:00 work: Rust book #private {path=lib.nvim/rust}\n- 22:00- training\n"
  )
  local study = export("study")
  eq(study.calendar, "study")
  eq(study.count, 1)
  eq(study.open, 1)
  eq(read_back(study.text), { "2026-12-07 09:00-10:00 Rust book" })
  ok(events(study.text)["Rust book"].uid ~= events(work.text).Case.uid, "two calendars, two UIDs")
  eq(export(nil).text, work.text, "study time is never in the work time")
  eq(export("work").text, work.text, "the work time by name is the same text")
  eq(export("work").calendar, nil)

  -- ── meetings ──
  meeting("sync", {
    'title: "Sync with R"',
    "status: planned",
    "date: 2026-12-08",
    'time: "14:00"',
    'end: "15:00"',
    "tz: Europe/London",
    "location: SECRET room",
    "online: https://teams.microsoft.com/l/meetup-join/SECRET",
    "summary: SECRET summary",
    "tags: [secret-tag]",
    "notify: [-15m]",
    "notify_to: [secret@example.org]",
  }, "\nSECRET text\n\n## Participants\n- [ ] Secret Person <secret@example.org>\n")
  meeting("night", {
    "title: Night shift",
    "status: done",
    "date: 2026-12-09",
    'time: "23:00"',
    "duration: 2h",
  })
  meeting("fair", { "title: Fair", "status: planned", "date: 2026-11-30", "duration: 72h" })
  meeting("short", { "title: No end", "status: planned", "date: 2026-12-10", 'time: "23:45"' })
  meeting("off", { "title: Called off", "status: cancelled", "date: 2026-12-10" })
  meeting("typo", { "title: Typo", "status: canceled", "date: 2026-12-10" })
  meeting("other", { "title: Next year", "status: planned", "date: 2027-01-01" })
  meeting("weekly", {
    "title: Weekly",
    "status: planned",
    "date: 2026-12-01",
    'time: "10:00"',
    'end: "10:30"',
    "repeat: weekly",
    "repeat_until: 2026-12-22",
    "except: [2026-12-15]",
  })
  -- an occurrence with a file, moved by a day, and one called off
  meeting("weekly-2026-12-08", {
    "title: Weekly moved",
    "status: planned",
    "date: 2026-12-09",
    'time: "10:00"',
    'end: "10:30"',
    "series: lib.nvim/weekly",
  })
  meeting("weekly-2026-12-22", {
    "title: Weekly off",
    "status: cancelled",
    "date: 2026-12-22",
    'time: "10:00"',
    "series: lib.nvim/weekly",
  })
  local met = export("meetings")
  eq(met.calendar, "meetings")
  eq(read_back(met.text), {
    -- the day before the window is part of the meeting that touches it
    "2026-11-30 all-day Fair",
    "2026-12-01 all-day Fair",
    "2026-12-02 all-day Fair",
    "2026-12-01 10:00-10:30 Weekly",
    "2026-12-08 15:00-16:00 Sync with R",
    "2026-12-09 10:00-10:30 Weekly moved",
    "2026-12-09 23:00-24:00 Night shift",
    "2026-12-10 00:00-01:00 Night shift",
    "2026-12-10 23:45-24:00 No end",
    "2026-12-11 00:00-00:15 No end",
  })
  eq(met.count, 6)
  eq(events(met.text).Fair.start, "VALUE=DATE:20261130")
  eq(events(met.text).Fair.stop, "VALUE=DATE:20261203")
  eq(events(met.text)["Night shift"].start, "20261209T220000Z")
  eq(events(met.text)["Night shift"].stop, "20261210T000000Z")
  for _, never in ipairs({ "SECRET", "ecret", "teams", "Called off", "Weekly off", "Typo" }) do
    ok(not met.text:find(never, 1, true), "the meetings name " .. never)
  end
  eq(#met.problems, 1, vim.inspect(met.problems))
  eq(met.problems[1].id, "lib.nvim/typo")
  eq(met.problems[1].code, "meeting-bad-status")

  -- renamed and moved: the same event; called off: gone
  local uid = events(met.text)["Sync with R"].uid
  meeting("sync", {
    "title: Renamed",
    "status: planned",
    "date: 2026-12-18",
    'time: "08:00"',
    'end: "09:00"',
  })
  local moved = events(export("meetings").text)
  eq(moved.Renamed.uid, uid)
  eq(moved.Renamed.start, "20261218T070000Z")
  meeting("sync", { "title: Renamed", "status: cancelled", "date: 2026-12-18" })
  ok(not export("meetings").text:find(uid, 1, true), "a cancelled meeting leaves the calendar")

  -- ── tasks ──
  task("both", {
    'title: "Hand it in"',
    "status: open",
    "due: 2026-12-14",
    "start: 2026-12-03",
    "remind: 2026-12-13",
    'remind_at: "23:50"',
    "remind_to: [secret@example.org]",
    "tags: [secret-tag]",
    "links: [https://example.org/SECRET]",
    "summary: SECRET summary",
  })
  task("day-only", { "title: Only a day", "status: open", "remind: 2026-12-13" })
  task("start-only", { "title: Only a start", "status: open", "start: 2026-12-13" })
  task("parked", { "title: Parked", "status: parked", "due: 2026-12-16" })
  task("routine", {
    "title: Routine",
    "status: open",
    "due: 2026-12-15",
    "repeat: 1w",
    "repeat_from: due",
  })
  task("bad", { "title: Bad date", "status: open", "due: 2026-12-32" })
  task("later", { "title: Later", "status: open", "due: 2027-01-01" })
  task("2026-12-01_finished", {
    "title: Finished",
    "status: done",
    "due: 2026-12-17",
    "remind: 2026-12-17",
    'remind_at: "09:00"',
  }, "Backlog/TASKS")
  local todo = export("tasks")
  eq(todo.calendar, "tasks")
  eq(read_back(todo.text), {
    "2026-12-13 23:50-24:00 Hand it in",
    "2026-12-14 00:00-00:05 Hand it in",
    "2026-12-14 all-day Hand it in",
    "2026-12-15 all-day Routine",
    "2026-12-16 all-day Parked",
  })
  eq(todo.count, 4)
  eq(select(2, todo.text:gsub("TRANSP:TRANSPARENT\r\n", "")), 4, "a date of a task takes no time")
  ok(not met.text:find("TRANSP", 1, true), "a meeting does")
  for _, never in ipairs({ "SECRET", "ecret", "example" }) do
    ok(not todo.text:find(never, 1, true), "the tasks name " .. never)
  end
  eq(#todo.problems, 1, vim.inspect(todo.problems))
  eq(todo.problems[1].id, "lib.nvim/bad")
  local due = events(todo.text).Routine.uid
  task("routine", { "title: Renamed routine", "status: doing", "due: 2026-12-29" })
  local after = events(export("tasks").text)["Renamed routine"]
  eq(after.uid, due, "renamed and moved, the same event")
  eq(after.start, "VALUE=DATE:20261229")

  -- a meeting and a task with one id would still be two events
  meeting("routine", { "title: Same id", "status: planned", "date: 2026-12-29" })
  ok(events(export("meetings").text)["Same id"].uid ~= due)
  vim.fn.delete(base .. "/MEETINGS/routine.md")

  -- ── all of them: UIDs apart and silent, a head and a name each, busy, the area, the same text twice ──
  local seen, products = {}, {}
  for _, calendar in ipairs(ics.EXPORTS) do
    local doc = export(calendar)
    ok(doc.count > 0, calendar)
    for u in doc.text:gmatch("UID:([^\r\n]+)") do
      ok(not seen[u], "a UID of two calendars")
      ok(u:match("^%x+@tasks%.nvim$"), "a UID says more than a number: " .. u)
      seen[u] = true
    end
    local product = doc.text:match("PRODID:([^\r\n]+)")
    ok(not products[product], "a product of two calendars")
    products[product] = true
    local name = doc.text:match("X%-WR%-CALNAME:([^\r\n]+)")
    eq(name, ics.EXPORT_HEADS[calendar].name, calendar)
    eq(name == nil, calendar == "work", "every calendar but the work time has a name")
    eq(export(calendar).text, doc.text)
    eq(export(calendar).rev, doc.rev)
    local busy = export(calendar, { titles = "busy" })
    eq(busy.count, doc.count)
    for title in busy.text:gmatch("SUMMARY:([^\r\n]+)") do
      eq(title, ics.BUSY_TITLE)
    end
    ok(busy.rev ~= doc.rev)
    eq(export(calendar, { area = "cascade.nvim" }).count, 0, calendar .. " of another area")
    eq(export(calendar, { area = AREA }).text, doc.text)
    for line in doc.text:gmatch("([^\r\n]*)\r\n") do
      ok(#line <= 75, line)
    end
  end

  -- ── a client asks for it by the capability; a word nobody defined is refused ──
  ok(vim.tbl_contains(contract.CAPABILITIES, "time_export_calendars"))
  local none, err =
    contract.time_export_ics(vim.tbl_extend("force", WINDOW, { calendar = "all" }), { root = root })
  eq(none, nil)
  eq(err.code, "invalid_argument")
  has(err.message, "work, study, meetings, tasks")

  -- ── the CLI ──
  local function run(argv)
    local out, errs = {}, {}
    local function put(t)
      out[#out + 1] = t
    end
    local code = cli.run(vim.list_extend(argv, { "--vault=" .. root }), {
      out = put,
      bytes = put,
      err = function(t)
        errs[#errs + 1] = t
      end,
    })
    return code, table.concat(out), table.concat(errs)
  end
  local args = { "time", "export", "--from=2026-12-01", "--to=2026-12-31", "--tz=" .. ZONE }
  local code, out, errs = run(vim.list_extend({ unpack(args) }, { "--calendar=meetings" }))
  eq(code, 0, errs)
  has(out, "X-WR-CALNAME:tasks: Meetings\r\n")
  has(out, "SUMMARY:Night shift\r\n")
  code, out, errs = run(vim.list_extend({ unpack(args) }, { "--calendar=all" }))
  eq(code, 2, out)
  has(errs, "calendar must be one of")
end
