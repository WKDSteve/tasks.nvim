-- TESTS/tasks_ics_zone_limit_spec.lua -- a `VTIMEZONE` with very many sections must not hold up `ics_io.to_blocks`:
-- sections of single days are looked up, not walked for every time, and a zone with too many yearly rules is not
-- computed. The result for a zone with a long history stays what it was.

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local ics = require("tasks_nvim.ics_io")

  local function section(kind, start, from, to, extra)
    local out = {
      "BEGIN:" .. kind,
      "DTSTART:" .. start,
      "TZOFFSETFROM:" .. from,
      "TZOFFSETTO:" .. to,
    }
    vim.list_extend(out, extra or {})
    out[#out + 1] = "END:" .. kind
    return table.concat(out, "\r\n")
  end

  local function calendar(zone, sections, events)
    local all = { "BEGIN:VCALENDAR", "VERSION:2.0", "BEGIN:VTIMEZONE", "TZID:" .. zone }
    vim.list_extend(all, sections)
    all[#all + 1] = "END:VTIMEZONE"
    for i = 1, events do
      vim.list_extend(all, {
        "BEGIN:VEVENT",
        "UID:e" .. i .. "@example.invalid",
        "SUMMARY:Call",
        "DTSTART;TZID=" .. zone .. ":20260710T090000",
        "DTEND;TZID=" .. zone .. ":20260710T100000",
        "END:VEVENT",
      })
    end
    all[#all + 1] = "END:VCALENDAR"
    return table.concat(all, "\r\n") .. "\r\n"
  end

  local function timed(text)
    local t0 = vim.uv.hrtime()
    local doc, rep = ics.to_blocks(text, { tz = "UTC" })
    return doc, rep, (vim.uv.hrtime() - t0) / 1e9
  end

  -- ── a long history of single changes: every year its own two sections, read like the two rules ──
  local history = {}
  for year = 1900, 2040 do
    history[#history + 1] = section("DAYLIGHT", ("%d0329T020000"):format(year), "+0100", "+0200")
    history[#history + 1] = section("STANDARD", ("%d1025T030000"):format(year), "+0200", "+0100")
  end
  local doc = ics.to_blocks(calendar("Own/History", history, 1), { tz = "UTC" })
  ok(doc)
  eq(doc.entries[1].start, "07:00", "summer time from the section of 2026")

  -- ── very many sections of single days ──
  local many = {}
  for i = 1, 6000 do
    many[i] = section("STANDARD", ("19%02d0101T000000"):format(i % 70), "+0100", "+0100")
  end
  many[#many + 1] = section("DAYLIGHT", "20260301T020000", "+0100", "+0300")
  local doc2, _, secs = timed(calendar("Own/Many", many, 2000))
  ok(doc2)
  eq(doc2.entries[1].start, "06:00", "the last change before the event counts")
  ok(secs < 10, ("6000 sections and 2000 events took %.1f s"):format(secs))

  -- ── too many yearly rules: said, not computed ──
  local rules = {}
  for i = 1, ics.MAX_ZONE_RULES + 1 do
    rules[i] = section(
      "STANDARD",
      "19700101T000000",
      "+0100",
      "+0100",
      { "RRULE:FREQ=YEARLY;BYMONTH=" .. (i % 12 + 1) .. ";BYDAY=-1SU" }
    )
  end
  local doc3, rep3 = ics.to_blocks(calendar("Own/Rules", rules, 1), { tz = "UTC" })
  eq(#doc3.entries, 0)
  has(table.concat(rep3.messages, "\n"), "is not computed: it has more than")

  -- at the limit it is computed
  rules[#rules] = nil
  local doc4 = ics.to_blocks(calendar("Own/Rules", rules, 1), { tz = "UTC" })
  eq(#doc4.entries, 1)
  eq(doc4.entries[1].start, "08:00")
end
