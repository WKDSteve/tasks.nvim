-- TESTS/tasks_ics_io_spec.lua -- calendar entries from an iCalendar file (`tasks_nvim.ics_io`, `time_import` with
-- `ics`, the CLI `tasks time import <file.ics>`): the Outlook form (a VTIMEZONE of Windows names, folded lines,
-- escapes, an alarm, a series, a cancelled event), the Google form (UTC times, X-WR-TIMEZONE, a zone the file does not
-- define, DURATION), the file casedesk writes (day-long absences, floating times, the type as a category); times over
-- midnight and at the change of summer time; no participant, place or text of the event in the document. Every
-- calendar, name and address is invented (TESTS/fixtures/ics).
-- @scans-data: the folders it lists are the fixture vault in the temp folder

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local here = vim.fs.dirname(debug.getinfo(1, "S").source:sub(2))
  local F = dofile(here .. "/fixture.lua")
  local cli = require("tasks_nvim.cli")
  local ics = require("tasks_nvim.ics_io")
  local ops_mod = require("tasks_nvim.ops")
  local te = require("tasks_nvim.time_entries")

  local function fixture(name)
    local path = here .. "/fixtures/ics/" .. name
    local f = assert(io.open(path, "rb"))
    local t = f:read("*a")
    f:close()
    return t, path
  end
  ---A calendar of content lines (a line, or the list of lines of an event), CRLF like the standard says.
  local function cal(lines)
    local all = { "BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//spec//EN" }
    for _, l in ipairs(lines) do
      if type(l) == "table" then
        vim.list_extend(all, l)
      else
        all[#all + 1] = l
      end
    end
    all[#all + 1] = "END:VCALENDAR"
    return table.concat(all, "\r\n") .. "\r\n"
  end
  local function event(lines)
    local out = { "BEGIN:VEVENT" }
    vim.list_extend(out, lines)
    out[#out + 1] = "END:VEVENT"
    return out
  end
  local function by_key(doc)
    local m = {}
    for _, e in ipairs(doc.entries) do
      m[e.key] = e
    end
    return m
  end
  local function slot(e)
    if e.all_day then
      return e.date .. " all-day"
    end
    return e.date .. " " .. e.start .. "-" .. e["end"]
  end

  -- ── the Outlook form ──
  local outlook, outlook_path = fixture("outlook.ics")
  local doc, rep = ics.to_blocks(outlook)
  ok(doc, tostring(rep))
  eq(doc.schema, "time-blocks/1")
  eq(doc.source, "ics")
  -- the Windows name of the first event's zone is taken as its IANA name
  eq(doc.tz, "Europe/Vienna")
  eq(rep.events, 6)
  eq(rep.skipped, 1, "the cancelled event")
  local slots = vim.tbl_map(slot, doc.entries)
  eq(slots, {
    "2026-12-03 09:00-10:30",
    "2026-12-03 23:00-24:00",
    "2026-12-04 00:00-01:30",
    "2026-07-15 10:00-11:30",
    "2026-12-24 all-day",
    "2026-12-25 all-day",
    "2026-12-07 09:00-09:15",
  })
  local first = doc.entries[1]
  -- folded line, escapes, braces made round
  eq(first.title, "Review, Teil 1; mit (Klammern) und einer sehr langen Zeile")
  eq(first.type, "note", "no category is a type: the default")
  eq(
    first.tags,
    { "Rote-Kategorie" },
    "a category with a blank is a tag, one with a sign outside it is not"
  )
  -- a UID too long for a key is a hash of it, the same every time
  ok(first.key:match("^h%-%x+:2026%-12%-03$"), first.key)
  eq(ics.to_blocks(outlook).entries[1].key, first.key)
  eq(doc.entries[2].key, "outlook-night-1:2026-12-03")
  eq(doc.entries[3].key, "outlook-night-1:2026-12-04")
  eq(doc.entries[7].title, "Standup (#team)", "a title ending in a #word keeps it as text")
  has(table.concat(rep.messages, "\n"), "event 1: categories left out: 1")
  has(table.concat(rep.messages, "\n"), "event 5: repeats; only its first occurrence is read")
  has(table.concat(rep.messages, "\n"), "event 6: cancelled, left out")
  -- nothing of the participants, the place, the text or the alarm
  local shown = vim.json.encode(doc) .. table.concat(rep.messages, "\n")
  for _, never in ipairs({
    "Muster",
    "Beispiel",
    "mailto",
    "example",
    "Besprechungsraum",
    "vorbereiten",
    "Reminder",
  }) do
    ok(not shown:find(never, 1, true), "the document names " .. never)
  end
  -- every entry is one the engine takes as it is
  ok(te.read_doc(doc), "read_doc takes the document")
  -- the same file with CRLF gives the same document
  eq(ics.to_blocks((outlook:gsub("\r?\n", "\r\n"))), doc)

  -- ── the Google form ──
  local google = fixture("google.ics")
  local gdoc, grep = ics.to_blocks(google)
  ok(gdoc, tostring(grep))
  eq(gdoc.tz, "Europe/Vienna", "X-WR-TIMEZONE")
  eq(grep.messages, {})
  local g = by_key(gdoc)
  local focus = g["7kq3m2abc0def1ghi2jkl3mno4/google.com:2026-12-03"]
  ok(focus, vim.inspect(gdoc.entries))
  eq(slot(focus), "2026-12-03 09:00-10:15", "UTC in winter: +1")
  eq(focus.type, "work", "a category that is a type")
  eq(focus.tags, nil)
  eq(slot(g["summer-utc/google.com:2026-07-15"]), "2026-07-15 10:00-11:00", "UTC in summer: +2")
  eq(
    slot(g["la-call/google.com:2026-12-03"]),
    "2026-12-03 18:00-19:00",
    "a zone the file does not define"
  )
  eq(slot(g["allday-1/google.com:2026-12-05"]), "2026-12-05 all-day")
  eq(slot(g["duration-1/google.com:2026-12-06"]), "2026-12-06 11:00-11:45", "DURATION")
  ok(not vim.json.encode(gdoc):find("Café", 1, true), "no place")
  -- another zone for the document
  local lon = ics.to_blocks(google, { tz = "Europe/London" })
  eq(lon.tz, "Europe/London")
  eq(
    slot(by_key(lon)["7kq3m2abc0def1ghi2jkl3mno4/google.com:2026-12-03"]),
    "2026-12-03 08:00-09:15"
  )

  -- ── the file casedesk writes ──
  local pto = fixture("casedesk-pto.ics")
  local pdoc = assert(ics.to_blocks(pto))
  eq(pdoc.tz, nil, "day-long and floating times speak for no zone")
  local p = by_key(pdoc)
  local day = p["pto:2026-12-21/casedesk:2026-12-21"]
  ok(day, vim.inspect(pdoc.entries))
  eq({ day.all_day, day.type, day.reason, day.title }, { true, "absence", "vacation", "Urlaub" })
  local work = p["pc1:2026-12-04:1/casedesk:2026-12-04"]
  eq({ slot(work), work.type, work.tags }, { "2026-12-04 09:00-10:15", "work", { "sap-100001" } })
  -- an explicit type wins; the type words are tags then
  local as_note = ics.to_blocks(pto, { type = "travel" })
  eq(by_key(as_note)["pto:2026-12-21/casedesk:2026-12-21"].tags, { "absence", "vacation" })
  eq(by_key(as_note)["pto:2026-12-21/casedesk:2026-12-21"].reason, nil)
  local sick = ics.to_blocks(pto, { type = "absence", reason = "sick", source = "pto" })
  eq(sick.source, "pto")
  eq(sick.entries[1].reason, "sick")

  -- ── wrong options and files that are none ──
  local function refused(text, opts, needle)
    local d, err = ics.to_blocks(text, opts)
    eq(d, nil, needle)
    has(err, needle)
  end
  refused("hello", nil, "no iCalendar file")
  refused(pto, { type = "meeting" }, "type must be one of")
  refused(pto, { reason = "sick" }, "only an absence has a reason")
  refused(pto, { type = "absence", reason = "bored" }, "reason must be one of")
  refused(pto, { tz = "Vienna" }, "tz is no time zone")
  refused(pto, { source = "a b" }, "source holds")
  refused("BEGIN:VCALENDAR\r\nSUMMARY:\255\r\nEND:VCALENDAR\r\n", nil, "no UTF-8")

  -- ── events that are left out, and why ──
  local odd = cal({
    event({ "UID:no-start", "SUMMARY:x" }),
    event({ "UID:no-end", "DTSTART:20261203T090000" }),
    event({ "UID:backwards", "DTSTART:20261203T100000", "DTEND:20261203T090000" }),
    event({
      "UID:mars",
      "DTSTART;TZID=Mars/Olympus:20261203T090000",
      "DTEND;TZID=Mars/Olympus:20261203T100000",
    }),
    event({ "UID:mixed", "DTSTART;VALUE=DATE:20261203", "DTEND:20261203T100000" }),
    event({ "UID:dup", "DTSTART:20261203T090000", "DTEND:20261203T100000" }),
    event({ "UID:dup", "DTSTART:20261203T110000", "DTEND:20261203T120000" }),
    event({ "UID:ok", "DTSTART:20261203T130000", "DTEND:20261203T140000", "SUMMARY:fine" }),
  })
  local odoc, orep = ics.to_blocks(odd)
  ok(odoc, tostring(orep))
  local msgs = table.concat(orep.messages, "\n")
  has(msgs, "event 1: no start")
  has(msgs, "event 2: no end and no duration")
  has(msgs, "event 3: an end that is not after its start")
  has(msgs, "event 4: the zone 'Mars/Olympus' is not known")
  has(msgs, "event 5: a day-long start with a timed end")
  has(msgs, "event 7: the day 2026-12-03 has an event of the same UID already")
  eq(vim.tbl_map(slot, odoc.entries), { "2026-12-03 09:00-10:00", "2026-12-03 13:00-14:00" })
  eq(orep.skipped, 6)
  -- a UTC time and no zone for the document: named, not guessed
  local utc_only =
    ics.to_blocks(cal({ event({ "UID:u", "DTSTART:20261203T090000Z", "DURATION:PT1H" }) }))
  eq(utc_only.entries, {})
  local _, urep =
    ics.to_blocks(cal({ event({ "UID:u", "DTSTART:20261203T090000Z", "DURATION:PT1H" }) }))
  has(urep.messages[1], "the document has none (give tz)")
  -- a zone for the document the engine does not know: named as that
  local _, brep = ics.to_blocks(
    cal({ event({ "UID:u", "DTSTART:20261203T090000Z", "DURATION:PT1H" }) }),
    { tz = "America/Bogota" }
  )
  has(brep.messages[1], "the zone of the document 'America/Bogota' is not known")
  -- no UID: a hash of start and title, the same every time
  local nouid = cal({ event({ "DTSTART:20261203T090000", "DTEND:20261203T100000", "SUMMARY:a" }) })
  local k1 = ics.to_blocks(nouid).entries[1].key
  ok(k1:match("^h%-%x+:2026%-12%-03$"), k1)
  eq(ics.to_blocks(nouid).entries[1].key, k1)
  -- a day-long event without an end is one day; DURATION of days
  local days = ics.to_blocks(cal({
    event({ "UID:one", "DTSTART;VALUE=DATE:20261203" }),
    event({ "UID:three", "DTSTART;VALUE=DATE:20261228", "DURATION:P3D" }),
  }))
  eq(vim.tbl_map(slot, days.entries), {
    "2026-12-03 all-day",
    "2026-12-28 all-day",
    "2026-12-29 all-day",
    "2026-12-30 all-day",
  })

  -- ── the change of summer time, from the zones the module knows ──
  local function at(stamp, tz)
    local d =
      ics.to_blocks(cal({ event({ "UID:t", "DTSTART:" .. stamp, "DURATION:PT1M" }) }), { tz = tz })
    return slot(d.entries[1])
  end
  eq(at("20260329T005900Z", "Europe/Vienna"), "2026-03-29 01:59-02:00")
  eq(at("20260329T010000Z", "Europe/Vienna"), "2026-03-29 03:00-03:01")
  eq(at("20261025T005900Z", "Europe/Vienna"), "2026-10-25 02:59-03:00")
  eq(at("20261025T010000Z", "Europe/Vienna"), "2026-10-25 02:00-02:01")
  eq(at("20261101T053000Z", "America/New_York"), "2026-11-01 01:30-01:31", "EDT")
  eq(at("20261101T063000Z", "America/New_York"), "2026-11-01 01:30-01:31", "EST")
  eq(at("20260308T070000Z", "America/New_York"), "2026-03-08 03:00-03:01")
  eq(at("20261203T120000Z", "Asia/Kolkata"), "2026-12-03 17:30-17:31")
  -- a zone of the file wins over the one the module knows under that name
  local own = cal({
    "BEGIN:VTIMEZONE",
    "TZID:Europe/Vienna",
    "BEGIN:STANDARD",
    "DTSTART:19700101T000000",
    "TZOFFSETFROM:+0530",
    "TZOFFSETTO:+0530",
    "END:STANDARD",
    "END:VTIMEZONE",
    event({ "UID:o", "DTSTART;TZID=Europe/Vienna:20261203T120000", "DURATION:PT1H" }),
  })
  eq(slot(ics.to_blocks(own, { tz = "UTC" }).entries[1]), "2026-12-03 06:30-07:30")
  -- a duration
  eq({ ics.duration("PT1H30M") }, { 5400, false })
  eq({ ics.duration("P1W") }, { 604800, true })
  eq({ ics.duration("-P1DT2H") }, { -93600, false })
  eq(ics.duration("PT"), nil)
  eq(ics.duration("P1X"), nil)

  -- ── the write door: time_import with ics ──
  local root = F.vault(H)
  local AREA = "lib.nvim"
  local function one(op, dry)
    local d =
      assert(ops_mod.run({ ops = { op }, dry_run = dry or nil }, { root = root, today = F.TODAY }))
    return d.results[1]
  end
  local dry = one({ op = "time_import", area = AREA, ics = google }, true)
  ok(dry.ok, vim.inspect(dry))
  eq(dry.outcome, "would_change")
  eq(dry.report.ics.events, 5)
  eq(dry.report.ics.entries, 5)
  eq(
    vim.fn.filereadable(root .. "/" .. AREA .. "/TIME/2026-12-03.md"),
    0,
    "a dry run writes nothing"
  )
  local res = one({ op = "time_import", area = AREA, ics = google })
  ok(res.ok, vim.inspect(res))
  eq(res.outcome, "changed")
  eq(res.report.added, 5)
  local day_text = assert(io.open(root .. "/" .. AREA .. "/TIME/2026-12-03.md", "rb")):read("*a")
  has(
    day_text,
    "09:00-10:15 work: Fokuszeit {source=ics key=7kq3m2abc0def1ghi2jkl3mno4/google.com:2026-12-03"
  )
  has(day_text, "tz: Europe/Vienna")
  local again = one({ op = "time_import", area = AREA, ics = google })
  eq(again.outcome, "unchanged", "a second import of the same file changes nothing")
  eq(again.report.unchanged, 5)
  -- the shape of the request
  local function bad(op, code, needle)
    local r = one(op)
    eq(r.ok, false, vim.inspect(r))
    eq(r.error.code, code)
    has(r.error.message, needle)
  end
  bad({ op = "time_import", area = AREA }, "invalid_argument", "either doc or ics")
  bad(
    { op = "time_import", area = AREA, ics = google, doc = { schema = "time-blocks/1" } },
    "invalid_argument",
    "either"
  )
  bad(
    { op = "time_import", area = AREA, doc = gdoc, type = "work" },
    "invalid_argument",
    "go with ics"
  )
  bad({ op = "time_import", area = AREA, ics = "nothing" }, "invalid_argument", "no iCalendar file")
  bad(
    { op = "time_import", area = AREA, ics = pto, reason = "sick" },
    "invalid_argument",
    "only an absence"
  )
  bad(
    { op = "time_import", area = AREA, ics = string.rep("x", ops_mod.MAX_IMPORT_TEXT + 1) },
    "payload_too_large",
    "ics is longer"
  )
  -- the doc form is unchanged and carries no ics report
  local plain = one({ op = "time_import", area = AREA, doc = pdoc })
  ok(plain.ok, vim.inspect(plain))
  eq(plain.report.ics, nil)

  -- ── the CLI ──
  local function run(argv)
    local out, err = {}, {}
    local args = vim.list_extend(vim.deepcopy(argv), { "--vault=" .. root, "--today=" .. F.TODAY })
    local code = cli.run(args, {
      out = function(t)
        out[#out + 1] = t
      end,
      err = function(t)
        err[#err + 1] = t
      end,
    })
    return { code = code, out = table.concat(out), err = table.concat(err) }
  end
  local r = run({ "time", "import", outlook_path, "--area=" .. AREA, "--type=work", "--dry-run" })
  eq(r.code, 0, r.err)
  has(r.out, "ics\t6 events\t7 entries\t1 left out")
  has(r.err, "note: event 6: cancelled, left out")
  eq(vim.fn.filereadable(root .. "/" .. AREA .. "/TIME/2026-12-24.md"), 0, "dry run")
  r = run({ "time", "import", outlook_path, "--area=" .. AREA, "--type=work", "--format=json" })
  eq(r.code, 0, r.err)
  local entry = vim.json.decode(r.out)
  eq(entry.report.ics.entries, 7)
  has(
    assert(io.open(root .. "/" .. AREA .. "/TIME/2026-12-24.md", "rb")):read("*a"),
    "all-day work: Feiertage"
  )
  -- a file that does not end in .ics but begins like one
  local plain_path = vim.fn.tempname() .. ".txt"
  local fh = assert(io.open(plain_path, "wb"))
  fh:write(pto)
  fh:close()
  r = run({ "time", "import", plain_path, "--area=" .. AREA })
  eq(r.code, 0, r.err)
  -- the iCalendar options go with an iCalendar file only
  local json_path = vim.fn.tempname() .. ".json"
  fh = assert(io.open(json_path, "wb"))
  fh:write(vim.json.encode(pdoc))
  fh:close()
  r = run({ "time", "import", json_path, "--area=" .. AREA, "--type=work" })
  eq(r.code, 2)
  has(r.err, "--type goes with an iCalendar file (.ics) only")
  r = run({ "time", "import", outlook_path, "--area=" .. AREA, "--type=meeting" })
  eq(r.code, 2, "invalid_argument, like the other time commands")
  has(r.err, "type must be one of")
  os.remove(plain_path)
  os.remove(json_path)
end
