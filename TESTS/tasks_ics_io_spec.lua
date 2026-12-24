-- TESTS/tasks_ics_io_spec.lua -- calendar entries read from an iCalendar file (`tasks_nvim.ics_io`, a pure reader for
-- the overlay; `time_import` and `tasks time import <file.ics>` refuse it, nothing goes into the vault): the Outlook form (a VTIMEZONE of Windows names, folded lines,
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
  -- the key of the event `uid` on `date`: a hash, never the UID itself
  local function k(uid, date)
    return "h-" .. vim.fn.sha256(uid):sub(1, 24) .. ":" .. date
  end
  local function by_key(doc)
    local m = {}
    for _, e in ipairs(doc.entries) do
      m[e.key] = e
    end
    -- asked as "<uid with / for @>:<day>"
    return setmetatable({}, {
      __index = function(_, name)
        local uid, date = name:match("^(.*):(%d%d%d%d%-%d%d%-%d%d)$")
        return m[k((uid:gsub("/([%w.]+)$", "@%1")), date)]
      end,
    })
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
  eq(doc.entries[2].key, k("outlook-night-1", "2026-12-03"))
  eq(doc.entries[3].key, k("outlook-night-1", "2026-12-04"))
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
  refused(pto, { type = "standup" }, "type must be one of")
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

  -- ── a window: series, exceptions, moved occurrences ──
  local function series(lines, opts)
    local d, r = ics.to_blocks(cal(lines), opts)
    ok(d, tostring(r))
    ok(te.read_doc(d), "read_doc takes the document")
    return vim.tbl_map(slot, d.entries), r, d
  end
  local december = { from = "2026-12-01", to = "2026-12-31" }
  local function within(extra)
    return vim.tbl_extend("force", december, extra or {})
  end
  local function daily(rrule, more)
    local lines = { "UID:s", "DTSTART:20261203T090000", "DTEND:20261203T100000", "RRULE:" .. rrule }
    vim.list_extend(lines, more or {})
    return { event(lines) }
  end
  local function days_of(list)
    return vim.tbl_map(function(x)
      return x:sub(9, 10)
    end, list)
  end
  eq(days_of(series(daily("FREQ=DAILY;COUNT=3"), december)), { "03", "04", "05" })
  eq(
    days_of(series(daily("FREQ=DAILY;INTERVAL=2;UNTIL=20261209T090000"), december)),
    { "03", "05", "07", "09" },
    "UNTIL is included"
  )
  eq(
    days_of(
      series(daily("FREQ=DAILY;COUNT=4", { "EXDATE:20261204T090000,20261206T090000" }), december)
    ),
    { "03", "05" },
    "an excepted day counts towards COUNT"
  )
  eq(
    days_of(series(daily("FREQ=WEEKLY;BYDAY=MO,TH;COUNT=4"), december)),
    { "03", "07", "10", "14" }
  )
  eq(
    days_of(series(daily("FREQ=WEEKLY;INTERVAL=2;BYDAY=TH;UNTIL=20261231"), december)),
    { "03", "17", "31" }
  )
  -- the first occurrence counts even when the rule does not name its day
  eq(days_of(series(daily("FREQ=WEEKLY;BYDAY=MO;COUNT=3"), december)), { "03", "07", "14" })
  eq(
    days_of(
      series(daily("FREQ=MONTHLY;BYDAY=TU;BYSETPOS=2"), { from = "2027-01-01", to = "2027-03-31" })
    ),
    { "12", "09", "09" },
    "the second Tuesday of January, February, March"
  )
  eq(
    series(daily("FREQ=MONTHLY;BYDAY=-1FR"), { from = "2027-01-01", to = "2027-02-28" }),
    { "2027-01-29 09:00-10:00", "2027-02-26 09:00-10:00" }
  )
  eq(
    series(daily("FREQ=MONTHLY;BYMONTHDAY=-1"), { from = "2027-01-01", to = "2027-02-28" }),
    { "2027-01-31 09:00-10:00", "2027-02-28 09:00-10:00" }
  )
  -- a day a month does not have is skipped, not moved
  local end_of_month = {
    event({ "UID:m", "DTSTART:20270131T090000", "DTEND:20270131T100000", "RRULE:FREQ=MONTHLY" }),
  }
  eq(
    series(end_of_month, { from = "2027-01-01", to = "2027-04-30" }),
    { "2027-01-31 09:00-10:00", "2027-03-31 09:00-10:00" }
  )
  eq(
    series({
      event({ "UID:y", "DTSTART;VALUE=DATE:20201224", "RRULE:FREQ=YEARLY" }),
    }, { from = "2026-01-01", to = "2026-12-31" }),
    { "2026-12-24 all-day" },
    "a series from years ago"
  )
  eq(
    series({
      event({ "UID:y2", "DTSTART;VALUE=DATE:20200325", "RRULE:FREQ=YEARLY;BYMONTH=3;BYDAY=-1SU" }),
    }, { from = "2027-01-01", to = "2027-12-31" }),
    { "2027-03-28 all-day" }
  )
  -- a series far in the past does not walk every period
  local old = {
    event({ "UID:o", "DTSTART:19700105T090000", "DTEND:19700105T093000", "RRULE:FREQ=DAILY" }),
  }
  local far = series(old, { from = "2026-12-07", to = "2026-12-08" })
  eq(far, { "2026-12-07 09:00-09:30", "2026-12-08 09:00-09:30" })
  eq(
    #series(
      { event({ "UID:r", "DTSTART;VALUE=DATE:20261201", "RDATE;VALUE=DATE:20261205,20261220" }) },
      december
    ),
    3
  )
  -- one day-long occurrence of two days over the window edge
  eq(
    series({
      event({
        "UID:w",
        "DTSTART;VALUE=DATE:20261129",
        "DTEND;VALUE=DATE:20261201",
        "RRULE:FREQ=WEEKLY;COUNT=2",
      }),
    }, { from = "2026-12-01", to = "2026-12-07" }),
    { "2026-12-06 all-day", "2026-12-07 all-day" }
  )
  -- the wall time stays over the change of summer time (Vienna: 25 October 2026)
  local vienna = {
    event({
      "UID:t",
      "DTSTART;TZID=Europe/Vienna:20261019T090000",
      "DTEND;TZID=Europe/Vienna:20261019T100000",
      "RRULE:FREQ=WEEKLY;COUNT=2",
    }),
  }
  eq(
    series(vienna, { from = "2026-10-01", to = "2026-10-31", tz = "UTC" }),
    { "2026-10-19 07:00-08:00", "2026-10-26 08:00-09:00" }
  )
  -- an event over the change of summer time ends at the wall time of its end
  eq(
    series({
      event({
        "UID:dst",
        "DTSTART;TZID=Europe/Vienna:20261025T010000",
        "DTEND;TZID=Europe/Vienna:20261025T040000",
      }),
    }, { tz = "Europe/Vienna" }),
    { "2026-10-25 01:00-04:00" }
  )
  -- a moved and a cancelled occurrence
  local moved = {
    event({
      "UID:v",
      "DTSTART:20261207T090000",
      "DTEND:20261207T100000",
      "RRULE:FREQ=WEEKLY;COUNT=4",
      "SUMMARY:weekly",
    }),
    event({
      "UID:v",
      "RECURRENCE-ID:20261214T090000",
      "DTSTART:20261216T110000",
      "DTEND:20261216T120000",
      "SUMMARY:moved",
    }),
    event({
      "UID:v",
      "RECURRENCE-ID:20261221T090000",
      "DTSTART:20261221T090000",
      "DTEND:20261221T100000",
      "STATUS:CANCELLED",
    }),
  }
  local shifted, mrep, mdoc = series(moved, december)
  eq(shifted, { "2026-12-07 09:00-10:00", "2026-12-28 09:00-10:00", "2026-12-16 11:00-12:00" })
  eq(mrep.skipped, 1, "the cancelled occurrence")
  eq(mdoc.entries[3].key, k("v", "2026-12-16"))
  -- an occurrence moved onto the day of another keeps both
  local onto = series({
    event({
      "UID:v",
      "DTSTART:20261207T090000",
      "DTEND:20261207T100000",
      "RRULE:FREQ=DAILY;COUNT=2",
    }),
    event({
      "UID:v",
      "RECURRENCE-ID:20261207T090000",
      "DTSTART:20261208T150000",
      "DTEND:20261208T160000",
    }),
  }, december)
  eq(onto, { "2026-12-08 09:00-10:00", "2026-12-08 15:00-16:00" })
  -- a UTC series with an excepted instant given in a zone
  eq(
    series({
      event({
        "UID:x",
        "DTSTART:20261203T080000Z",
        "DURATION:PT1H",
        "RRULE:FREQ=DAILY;COUNT=2",
        "EXDATE;TZID=Europe/Vienna:20261204T090000",
      }),
    }, within({ tz = "Europe/Vienna" })),
    { "2026-12-03 09:00-10:00" }
  )
  -- outside the window nothing, and nothing is counted as left out
  local none, nrep = series(vienna, { from = "2027-05-01", to = "2027-05-31", tz = "UTC" })
  eq(none, {})
  eq(nrep.skipped, 0)
  -- a rule this module does not compute: named, the first occurrence stays
  local odd_rule, orule = series(daily("FREQ=HOURLY;COUNT=3"), december)
  eq(days_of(odd_rule), { "03" })
  has(orule.messages[1], "not computed")
  -- the Outlook form of a series with an excepted and a moved occurrence (Windows zone names)
  local olk = {
    event({
      "UID:olk",
      "DTSTART;TZID=W. Europe Standard Time:20261207T090000",
      "DTEND;TZID=W. Europe Standard Time:20261207T100000",
      "RRULE:FREQ=WEEKLY;UNTIL=20261228T080000Z;INTERVAL=1;BYDAY=MO;WKST=SU",
      "EXDATE;TZID=W. Europe Standard Time:20261214T090000",
      "SUMMARY:Jour fixe",
    }),
    event({
      "UID:olk",
      "RECURRENCE-ID;TZID=W. Europe Standard Time:20261221T090000",
      "DTSTART;TZID=W. Europe Standard Time:20261222T140000",
      "DTEND;TZID=W. Europe Standard Time:20261222T150000",
      "SUMMARY:Jour fixe (verschoben)",
    }),
  }
  eq(
    series(olk, december),
    { "2026-12-07 09:00-10:00", "2026-12-28 09:00-10:00", "2026-12-22 14:00-15:00" }
  )
  -- the bounds of a read: a series that runs out of steps is named, more than the engine takes is cut
  local many = {}
  for i = 1, 20 do
    many[i] = event({
      "UID:many" .. i,
      "DTSTART:20260101T090000",
      "DTEND:20260101T100000",
      "RRULE:FREQ=DAILY",
    })
  end
  local much = assert(ics.to_blocks(cal(many), { from = "2026-01-01", to = "2026-12-31" }))
  eq(#much.entries, te.MAX_IMPORT)
  local steps = ics.MAX_STEPS
  ics.MAX_STEPS = 3
  local cut_slots, cut_rep = series(daily("FREQ=DAILY;COUNT=10"), december)
  ics.MAX_STEPS = steps
  eq(#cut_slots, 3, "three periods walked, the first being that of the first occurrence")
  has(table.concat(cut_rep.messages, "\n"), "some occurrences are missing")
  -- without a window the series is as before
  local plain_slots, prep = series(daily("FREQ=DAILY;COUNT=3"))
  eq(#plain_slots, 1)
  has(prep.messages[1], "only its first occurrence is read")
  refused(pto, { from = "2026-12-01" }, "both or neither")
  refused(pto, { from = "2026-12-31", to = "2026-12-01" }, "from is after to")
  refused(pto, { from = "2026-02-30", to = "2026-03-01" }, "both or neither")
  refused(pto, { from = "2020-01-01", to = "2026-12-31" }, "a window holds")

  -- ── series that must not hang, and the budget of each series ──
  local function timed(lines, opts)
    local started = vim.uv.hrtime()
    local found, r = series(lines, opts)
    ok((vim.uv.hrtime() - started) / 1e9 < 5, "read within seconds")
    return found, r
  end
  local function said(r, needle)
    return table.concat(r.messages, "\n"):find(needle, 1, true) ~= nil
  end
  do
    local byday = string.rep("MO,TU,WE,TH,FR,SA,SU,", 600) .. "MO"
    local monthly = timed({
      event({
        "UID:h",
        "DTSTART:00010101T090000",
        "DTEND:00010101T100000",
        "RRULE:FREQ=MONTHLY;COUNT=999999999;BYDAY=" .. byday,
      }),
    }, december)
    eq(#monthly, 31, "every day of the window")
    local months, doms = {}, {}
    for i = 1, 12 do
      months[i] = i
    end
    for i = 1, 31 do
      doms[i] = i
    end
    local lines = {}
    for i = 1, 100 do
      lines[i] = event({
        "UID:y" .. i,
        "DTSTART:00010101T090000",
        "DTEND:00010101T100000",
        "RRULE:FREQ=YEARLY;UNTIL=20000101T000000;BYMONTH="
          .. table.concat(months, ",")
          .. ";BYMONTHDAY="
          .. table.concat(doms, ","),
      })
    end
    eq(#timed(lines, december), 0)
    -- a value repeated in a list is named once: it would cost time in every period
    for _, part in ipairs({
      "BYDAY=" .. string.rep("MO,", 40000),
      "BYMONTHDAY=" .. string.rep("1,", 60000),
    }) do
      local repeated = timed({
        event({
          "UID:r",
          "DTSTART:00010101T090000",
          "DTEND:00010101T100000",
          "RRULE:FREQ=MONTHLY;COUNT=999999;" .. part:sub(1, -2),
        }),
      }, december)
      ok(#repeated > 0)
    end
    -- the day list of a zone rule is walked for every time that is read: it holds days of a month, each once. The
    -- values here never fall on the weekday, so that the whole list would be walked
    local off_days = {}
    for i = 0, 399999 do
      off_days[#off_days + 1] = 4 + 7 * i
    end
    for _, list in ipairs({ string.rep("4,", 400000) .. "4", table.concat(off_days, ",") }) do
      local zoned = {
        {
          "BEGIN:VTIMEZONE",
          "TZID:Evil",
          "BEGIN:STANDARD",
          "DTSTART:19700101T000000",
          "TZOFFSETFROM:+0100",
          "TZOFFSETTO:+0100",
          "RRULE:FREQ=YEARLY;BYMONTH=3;BYDAY=SU;BYMONTHDAY=" .. list,
          "END:STANDARD",
          "END:VTIMEZONE",
        },
      }
      for i = 1, 1000 do
        zoned[#zoned + 1] = event({
          "UID:z" .. i,
          "DTSTART;TZID=Evil:20261201T090000",
          "DTEND;TZID=Evil:20261201T100000",
        })
      end
      ok(#timed(zoned, within({ tz = "Europe/Vienna" })) > 0)
    end
    -- a rule that ended before the window is not walked, even when it never names a day
    local _, ended = timed({
      event({
        "UID:e",
        "DTSTART:17000101T090000",
        "DTEND:17000101T100000",
        "RRULE:FREQ=DAILY;BYMONTH=2;BYMONTHDAY=30;COUNT=5;UNTIL=17010101T000000",
      }),
    }, december)
    ok(not said(ended, "too long"), vim.inspect(ended.messages))
    -- a long counted series is counted up to the window, not walked
    local counted = timed({
      event({
        "UID:c",
        "DTSTART:18600101T090000",
        "DTEND:18600101T100000",
        "RRULE:FREQ=DAILY;COUNT=60968",
      }),
    }, december)
    eq(days_of(counted), { "01", "02", "03" })
    -- long series that use their own steps up are named; a later event is read in full
    lines = {}
    for i = 1, 10 do
      lines[i] = event({
        "UID:m" .. i,
        "DTSTART:00010101T090000",
        "DTEND:00010101T100000",
        "RRULE:FREQ=MONTHLY;COUNT=700000;BYDAY=MO,TU,WE,TH,FR,SA,SU",
      })
    end
    lines[#lines + 1] = event({
      "UID:late",
      "DTSTART:20261201T110000",
      "DTEND:20261201T120000",
      "RRULE:FREQ=DAILY;COUNT=40",
    })
    local got, r = timed(lines, december)
    eq(#got, 31, "the later series is whole")
    ok(said(r, "event 1: the series is too long"), vim.inspect(r.messages))
    ok(not said(r, "event 11"), vim.inspect(r.messages))
  end

  -- ── a fold inside a character, a year by the day of the month, the UID never in the key ──
  do
    local folded = series({
      event({
        "UID:s",
        "DTSTART:20261203T090000",
        "DTEND:20261203T100000",
        "SUMMARY:\195\r\n \188ber",
      }),
    }, december)
    eq(#folded, 1)
    eq(#series({
      event({
        "UID:s",
        "DTSTART;VALUE=DATE:20260115",
        "RRULE:FREQ=YEARLY;BYMONTHDAY=15",
      }),
    }, { from = "2026-01-01", to = "2026-12-31" }), 12)
    local _, _, d = series({
      event({
        "UID:max.mustermann@firma.example",
        "DTSTART:20261203T090000",
        "DTEND:20261203T100000",
      }),
    }, december)
    ok(d.entries[1].key:match("^h%-%x+:2026%-12%-03$"), d.entries[1].key)
  end

  -- ── more than 5000 entries: cut, and said ──
  do
    local lines = {}
    for i = 1, 14 do
      lines[i] = event({
        "UID:d" .. i,
        "DTSTART:20260101T090000",
        "DTEND:20260101T100000",
        "RRULE:FREQ=DAILY",
      })
    end
    local got, r = series(lines, { from = "2026-01-01", to = "2026-12-31" })
    eq(#got, te.MAX_IMPORT)
    ok(said(r, "the rest is left out"), vim.inspect(r.messages))
  end

  -- ── exceptions without a zone, spring change, COUNT with UNTIL, leap day, the moved one first ──
  do
    local got = series({
      event({
        "UID:e",
        "DTSTART;TZID=Europe/Vienna:20261201T090000",
        "DTEND;TZID=Europe/Vienna:20261201T100000",
        "RRULE:FREQ=DAILY;COUNT=3",
        "EXDATE:20261202T090000",
      }),
    }, within({ tz = "UTC" }))
    eq(days_of(got), { "01", "03" })
    got = series({
      event({
        "UID:e",
        "DTSTART;VALUE=DATE:20261201",
        "RRULE:FREQ=DAILY;COUNT=3",
        "EXDATE;VALUE=DATE:20261202",
      }),
    }, december)
    eq(days_of(got), { "01", "03" })
    got = series({
      event({
        "UID:s",
        "DTSTART;TZID=Europe/Vienna:20260328T090000",
        "DTEND;TZID=Europe/Vienna:20260328T100000",
        "RRULE:FREQ=DAILY;COUNT=2",
      }),
    }, { from = "2026-03-01", to = "2026-03-31", tz = "UTC" })
    eq(got[1]:match("%d%d:%d%d%-%d%d:%d%d"), "08:00-09:00")
    eq(got[2]:match("%d%d:%d%d%-%d%d:%d%d"), "07:00-08:00")
    eq(days_of(series(daily("FREQ=DAILY;COUNT=9;UNTIL=20261204T090000"), december)), { "03", "04" })
    eq(#series({
      event({ "UID:l", "DTSTART;VALUE=DATE:20240229", "RRULE:FREQ=YEARLY;COUNT=5" }),
    }, { from = "2027-01-01", to = "2027-12-31" }), 0)
    got = series({
      event({
        "UID:r",
        "RECURRENCE-ID:20261204T090000",
        "DTSTART:20261210T090000",
        "DTEND:20261210T100000",
      }),
      event({
        "UID:r",
        "DTSTART:20261203T090000",
        "DTEND:20261203T100000",
        "RRULE:FREQ=DAILY;COUNT=2",
      }),
    }, december)
    table.sort(got)
    eq(days_of(got), { "03", "10" })
  end

  -- ── the one link of an event, and nothing else of its texts ──
  do
    local function link(more)
      local lines = { "UID:k", "DTSTART:20261203T090000", "DTEND:20261203T100000" }
      vim.list_extend(lines, more)
      local _, _, d = series({ event(lines) }, december)
      return d.entries[1].link, vim.inspect(d)
    end
    local teams = "https://teams.microsoft.com/l/meetup-join/19%3ameeting_abc%40thread.v2/0"
    local got, all = link({
      "DESCRIPTION:Geheime Agenda\\nJetzt beitreten <" .. teams .. ">\\nKennwort 4711",
    })
    eq(got, teams)
    for _, never in ipairs({ "Geheime", "Agenda", "4711" }) do
      ok(not all:find(never, 1, true), "the description leaks " .. never)
    end
    eq(
      link({ "LOCATION:Zoom https://acme.zoom.us/j/99?pwd=x." }),
      "https://acme.zoom.us/j/99?pwd=x"
    )
    eq(link({ "URL:https://example.org/e/1" }), "https://example.org/e/1")
    eq(
      link({
        "URL:https://example.org/e/1",
        "X-MICROSOFT-SKYPETEAMSMEETINGURL:" .. teams,
      }),
      "https://example.org/e/1"
    )
    eq(link({ "X-MICROSOFT-SKYPETEAMSMEETINGURL:" .. teams }), teams)
    eq(link({ "DESCRIPTION:no link here" }), nil)
    eq(link({ "DESCRIPTION:https://evil.example/zoom.us https://zoom.us.evil.example/j/1" }), nil)
    eq(link({ "URL:javascript:alert(1)", "LOCATION:http://zoom.us/j/1" }), nil)
    eq(link({ "URL:https://user@example.org/e" }), nil)
    eq(link({ "URL:http://example.org/e" }), nil)
    eq(link({ "URL:https://example.org/a b" }), nil)
    eq(link({ "URL:https://example.org/<script>" }), nil)
    eq(link({ "URL:https://example.org/ü" }), nil)
    eq(link({ "DESCRIPTION:https://evilzoom.us/j/1" }), nil)
    eq(link({ "URL:https://example.org/" .. string.rep("a", ics.MAX_LINK) }), nil)
  end

  -- ── no write door: another program's calendar is an overlay, never vault data (decision 2026-12-07) ──
  local root = F.vault(H)
  local AREA = "lib.nvim"
  local function one(op, dry)
    local d =
      assert(ops_mod.run({ ops = { op }, dry_run = dry or nil }, { root = root, today = F.TODAY }))
    return d.results[1]
  end
  local function no_day_file(date, why)
    eq(vim.fn.filereadable(root .. "/" .. AREA .. "/TIME/" .. date .. ".md"), 0, why)
  end
  local function overlay_only(op, dry)
    local r = one(op, dry)
    eq(r.ok, false, vim.inspect(r))
    eq(r.error.code, "invalid_argument")
    eq(r.error.details, { problem = "ics_overlay_only" })
    has(r.error.message, "overlay")
  end
  overlay_only({ op = "time_import", area = AREA, ics = google }, true)
  overlay_only({ op = "time_import", area = AREA, ics = google })
  no_day_file("2026-12-03", "an iCalendar text writes nothing")
  -- the fields that went with ics are refused for the same reason, never as unknown fields
  overlay_only({ op = "time_import", area = AREA, doc = gdoc, type = "work" })
  overlay_only({ op = "time_import", area = AREA, doc = pdoc, tz = "Europe/Vienna", source = "pto" })
  overlay_only({ op = "time_import", area = AREA, ics = pto, doc = pdoc })
  local missing = one({ op = "time_import", area = AREA })
  eq(missing.error.code, "invalid_argument")
  has(missing.error.message, "needs area and doc")
  -- the capability is gone, so a client does not offer the import
  local caps = require("tasks_nvim.contract").CAPABILITIES
  eq(vim.tbl_contains(caps, "time_import_ics"), false, "no capability time_import_ics")
  -- a time-blocks/1 document still goes in, without a report of an iCalendar text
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
  local r = run({ "time", "import", outlook_path, "--area=" .. AREA })
  eq(r.code, 2, r.err)
  has(r.err, "is an iCalendar file")
  has(r.err, "overlay")
  no_day_file("2026-12-24", "the CLI writes nothing of an .ics")
  -- `time read` and `time_read_ics` read and write nothing
  local contract = require("tasks_nvim.contract")
  ok(vim.tbl_contains(contract.CAPABILITIES, "time_read_ics"), "capability time_read_ics")
  for _, name in ipairs({ "outlook.ics", "google.ics", "casedesk-pto.ics" }) do
    local text, path = fixture(name)
    local read = assert(contract.time_read_ics({ text = text }, { root = root }))
    eq(read.kind, "tasks.time_ics")
    eq(#read.blocks.entries, read.report.entries, name)
    ok(read.report.entries > 0, name)
    local printed = run({ "time", "read", path, "--format=json" })
    eq(printed.code, 0, printed.err)
    local back = vim.json.decode(printed.out)
    eq(back.blocks.entries, vim.json.decode(vim.json.encode(read.blocks.entries)), name)
  end
  local listed = run({ "time", "read", outlook_path, "--from=2026-12-14", "--to=2026-12-20" })
  eq(listed.code, 0, listed.err)
  has(listed.out, "2026-12-14\t09:00-09:15\tnote\tStandup")
  local bad = run({ "time", "read", outlook_path, "--from=2026-12-14" })
  eq(bad.code, 2, bad.err)
  has(bad.err, "both or neither")
  local _, long = contract.time_read_ics(
    { text = string.rep("x", contract.MAX_ICS_TEXT + 1) },
    { root = root }
  )
  eq(long.code, "payload_too_large")
  has(long.message, ("is %d bytes"):format(contract.MAX_ICS_TEXT + 1))
  has(long.message, ("limit of %d bytes"):format(contract.MAX_ICS_TEXT))
  eq(contract.MAX_ICS_TEXT, ops_mod.MAX_IMPORT_TEXT)
  eq(vim.fn.isdirectory(root .. "/" .. AREA .. "/TIME"), 1, "made by the time_import above")
  for _, date in ipairs({ "2026-12-03", "2026-12-14", "2026-12-24" }) do
    no_day_file(date, "reading an .ics writes nothing")
  end
  -- a file that does not end in .ics but begins like one
  local plain_path = vim.fn.tempname() .. ".txt"
  local fh = assert(io.open(plain_path, "wb"))
  fh:write(outlook)
  fh:close()
  r = run({ "time", "import", plain_path, "--area=" .. AREA })
  eq(r.code, 2, r.err)
  has(r.err, "is an iCalendar file")
  -- a time-blocks/1 file still goes in
  local json_path = vim.fn.tempname() .. ".json"
  fh = assert(io.open(json_path, "wb"))
  fh:write(vim.json.encode(gdoc))
  fh:close()
  r = run({ "time", "import", json_path, "--area=" .. AREA, "--dry-run" })
  eq(r.code, 0, r.err)
  has(r.out, "would_change")
  os.remove(plain_path)
  os.remove(json_path)

  -- a calendar made to hurt: no error, a bounded report, and no work per day that an event needs once
  local year = { from = "2026-01-01", to = "2026-12-31", tz = "Europe/Vienna" }
  for _, by in ipairs({ "+SU", "-SU", "0SU" }) do
    local zoned = cal({
      {
        "BEGIN:VTIMEZONE",
        "TZID:Odd",
        "BEGIN:STANDARD",
        "DTSTART:19701025T030000",
        "RRULE:FREQ=YEARLY;BYMONTH=10;BYDAY=" .. by,
        "TZOFFSETFROM:+0200",
        "TZOFFSETTO:+0100",
        "END:STANDARD",
        "END:VTIMEZONE",
      },
      {
        "BEGIN:VEVENT",
        "UID:odd",
        "DTSTART;TZID=Odd:20260105T090000",
        "DTEND;TZID=Odd:20260105T100000",
        "END:VEVENT",
      },
    })
    local fine, odd_doc = pcall(ics.to_blocks, zoned, year)
    ok(fine, by .. ": " .. tostring(odd_doc))
    eq(#odd_doc.entries, 1, by)
    eq(odd_doc.entries[1].start, "09:00", by)
  end
  local same = {}
  for i = 1, 3 do
    same[i] = {
      "BEGIN:VEVENT",
      "UID:same",
      "DTSTART;VALUE=DATE:20260101",
      "DTEND;VALUE=DATE:20270101",
      "END:VEVENT",
    }
  end
  local same_doc, same_report = ics.to_blocks(cal(same), year)
  eq(#same_doc.entries, 365)
  eq(#same_report.messages, ics.MAX_MESSAGES + 1)
  eq(same_report.messages[#same_report.messages], "530 more messages are not listed")
  -- a NUL byte in a UID (a damaged file) is no error on Neovim 0.11 either, whose `vim.fn.sha256` refuses it (E976)
  local nul_ok, nul_doc = pcall(
    ics.to_blocks,
    cal({ event({ "UID:a\0b", "SUMMARY:Nul", "DTSTART;VALUE=DATE:20270201" }) })
  )
  ok(nul_ok, tostring(nul_doc))
  eq(#nul_doc.entries, 1)
  ok(nul_doc.entries[1].key:match("^h%-%x+:2027%-02%-01$"), nul_doc.entries[1].key)
  if vim.fn.has("nvim-0.12") == 1 then
    eq(nul_doc.entries[1].key, k("a\0b", "2027-02-01"), "the key it always had")
  end
  -- counted, not timed: the texts of an event are taken apart once, however often it repeats
  local sha, hashed = vim.fn.sha256, 0
  vim.fn.sha256 = function(...)
    hashed = hashed + 1
    return sha(...)
  end
  local gmatch, taken = string.gmatch, 0
  rawset(string, "gmatch", function(s, pattern)
    if pattern:find("[Tt][Tt][Pp][Ss]", 1, true) then
      taken = taken + 1
    end
    return gmatch(s, pattern)
  end)
  local read_ok, daily_doc = pcall(
    ics.to_blocks,
    cal({
      {
        "BEGIN:VEVENT",
        "UID:daily",
        "RRULE:FREQ=DAILY",
        "DTSTART:20260101T090000Z",
        "DTEND:20260101T100000Z",
        "DESCRIPTION:https://a.example/x https://zoom.us/j/1" .. string.rep(")", 2000),
        "END:VEVENT",
      },
    }),
    year
  )
  rawset(string, "gmatch", gmatch)
  vim.fn.sha256 = sha
  ok(read_ok, tostring(daily_doc))
  eq(#daily_doc.entries, 365)
  eq(daily_doc.entries[365].link, "https://zoom.us/j/1")
  eq(hashed, 1, "the UID is hashed once")
  eq(taken, 1, "the description is searched once")
  -- a run of marks that does not end the link: quadratic work took minutes here
  local began = vim.uv.hrtime()
  ics.to_blocks(
    cal({
      {
        "BEGIN:VEVENT",
        "UID:marks",
        "DTSTART:20260101T090000Z",
        "DTEND:20260101T100000Z",
        "DESCRIPTION:https://a" .. string.rep(")", 200000) .. "x",
        "END:VEVENT",
      },
    }),
    year
  )
  ok((vim.uv.hrtime() - began) / 1e9 < 20, "a long run of marks is read in one pass")
end
