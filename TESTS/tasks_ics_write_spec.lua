-- TESTS/tasks_ics_write_spec.lua -- calendar entries written as an iCalendar file (`ics_io.from_entries`,
-- `time_export_ics`, `tasks time export`): UTC times from the zone of the day (over midnight, day-long, change of summer
-- time), escapes, folding at 75 octets, CRLF, stable UIDs, busy titles, open entries left out, a round trip through the
-- reader. Every title is invented.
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
  local dir = root .. "/" .. AREA .. "/TIME"
  vim.fn.mkdir(dir, "p")
  local long = "Ein sehr langer Titel mit Umlauten äöü, Komma; Semikolon und \\ Backslash, "
    .. string.rep("abcde ", 12)
    .. "Ende"
  local function day(date, lines, tz)
    local all = { "---", "date: " .. date }
    if tz ~= false then
      all[#all + 1] = "tz: " .. (tz or "Europe/Vienna")
    end
    all[#all + 1] = "---"
    all[#all + 1] = ""
    vim.list_extend(all, lines)
    local fh = assert(io.open(dir .. "/" .. date .. ".md", "wb"))
    fh:write(table.concat(all, "\n") .. "\n")
    fh:close()
  end
  day("2026-03-29", { "- 01:00-04:00 work: Umstellung" })
  day("2026-10-24", { "- 23:00-24:00 work: Nachtschicht {key=night:1}" })
  day(
    "2026-10-25",
    { "- 00:00-01:30 work: Nachtschicht {key=night:2}", "- all-day absence/vacation: Urlaub" }
  )
  day("2026-12-07", {
    "- 09:00-10:00 work: " .. long .. " #kunde",
    "- 11:00-12:00 break",
    "- 13:00- work: läuft noch",
  })

  local window = { from = "2026-03-01", to = "2026-12-31" }
  local function export(extra)
    local params = vim.tbl_extend("force", window, extra or {})
    return contract.time_export_ics(params, { root = root })
  end
  local doc, err = export()
  ok(doc, vim.inspect(err))
  eq(doc.kind, "tasks.time_export_ics")
  eq(doc.count, 6)
  eq(doc.open, 1, "the open entry is left out")
  eq(doc.floating, 0)
  eq(doc.titles, "full")
  local text = doc.text
  ok(text:sub(-2) == "\r\n")
  eq(select(2, text:gsub("\r\n", "")), select(2, text:gsub("\n", "")), "every line ends in CRLF")
  for line in text:gmatch("([^\r\n]*)\r\n") do
    ok(#line <= 75, "folded at 75 octets: " .. line)
  end
  has(text, "DTSTART:20260329T000000Z\r\n")
  has(text, "DTEND:20260329T020000Z\r\n", "01:00-04:00 over the change of summer time is two hours")
  has(text, "DTSTART:20261024T210000Z\r\n")
  has(text, "DTSTART;VALUE=DATE:20261025\r\nDTEND;VALUE=DATE:20261026\r\n")
  has(text, "SUMMARY:Urlaub\r\n")
  for _, never in ipairs({ "CATEGORIES", "vacation", "kunde" }) do
    ok(not text:find(never, 1, true), "the export names " .. never)
  end
  has((text:gsub("\r\n ", "")), "Komma\\; Semikolon und \\\\ Backslash\\, ")
  ok(not text:find("läuft noch", 1, true))
  -- the same entries, the same text and UIDs
  eq(export().text, text)
  local uids = {}
  for uid in text:gmatch("UID:([^\r\n]+)") do
    ok(not uids[uid], "one UID each")
    uids[uid] = true
  end
  eq(vim.tbl_count(uids), 6)

  -- ── the round trip through the reader ──
  -- only times and titles leave, so the reader makes notes of them
  local back = assert(ics.to_blocks(text, { tz = "Europe/Vienna" }))
  local shown = vim.tbl_map(function(e)
    local slot = e.all_day and "all-day" or (e.start .. "-" .. e["end"])
    return ("%s %s %s %s"):format(e.date, slot, e.type, e.title or "")
  end, back.entries)
  eq(shown, {
    "2026-03-29 01:00-04:00 note Umstellung",
    "2026-10-24 23:00-24:00 note Nachtschicht",
    "2026-10-25 all-day note Urlaub",
    "2026-10-25 00:00-01:30 note Nachtschicht",
    "2026-12-07 09:00-10:00 note " .. vim.trim(long),
    "2026-12-07 11:00-12:00 note break",
  })

  -- ── busy: no title, no category, the same events ──
  local busy = assert(export({ titles = "busy" }))
  eq(busy.count, 6)
  for _, never in ipairs({ "Urlaub", "vacation", "Umstellung", "kunde", "CATEGORIES" }) do
    ok(not busy.text:find(never, 1, true), "busy names " .. never)
  end
  eq(select(2, busy.text:gsub("SUMMARY:Beschäftigt\r\n", "")), 6)
  local buids = {}
  for uid in busy.text:gmatch("UID:([^\r\n]+)") do
    buids[uid] = true
  end
  eq(buids, uids, "the UID does not depend on the title")
  -- a renamed entry stays the same event
  day("2026-03-29", { "- 01:00-04:00 work: Umgestellt" })
  local renamed = assert(export()).text
  for uid in renamed:gmatch("UID:([^\r\n]+)") do
    ok(uids[uid], "UID kept after a rename")
  end

  -- ── a day without a zone and one in a zone the engine cannot compute ──
  day("2027-01-11", { "- 09:00-10:00 work: ohne Zone" }, false)
  day("2027-01-12", { "- 09:00-10:00 work: fremde Zone" }, "America/Bogota")
  local odd = assert(export({ from = "2027-01-01", to = "2027-01-31" }))
  eq(odd.count, 2)
  eq(odd.floating, 1, "the unknown zone only")
  eq(odd.local_zone, 1, "the day without a zone")
  ok(odd.text:find("DTSTART:202701%d%dT%d%d%d%d00Z\r\n"), odd.text)
  has(odd.text, "DTSTART:20270112T090000\r\n")
  local named = assert(export({ from = "2027-01-11", to = "2027-01-11", tz = "Europe/Vienna" }))
  has(named.text, "DTSTART:20270111T080000Z\r\n")

  -- ── the hour the clock skips and the one it repeats ──
  day("2027-03-28", { "- 02:00-03:00 work: eins", "- 02:15-03:00 work: zwei" })
  day("2027-10-31", { "- 02:30-04:00 work: doppelt" })
  local gap = assert(export({ from = "2027-03-28", to = "2027-03-28" }))
  has(gap.text, "DTSTART:20270328T010000Z\r\nDTEND:20270328T020000Z\r\n")
  has(gap.text, "DTSTART:20270328T011500Z\r\nDTEND:20270328T020000Z\r\n")
  eq(#assert(ics.to_blocks(gap.text, { tz = "Europe/Vienna" })).entries, 2)
  local twice = assert(export({ from = "2027-10-31", to = "2027-10-31" }))
  has(twice.text, "DTSTART:20271031T003000Z\r\n", "the first of the two times")

  -- ── the UID: secret, one per entry, the same from call to call ──
  local function uids_of(t)
    local out = {}
    for uid in t:gmatch("UID:([^\r\n]+)") do
      out[#out + 1] = uid
    end
    return out
  end
  day("2027-02-01", {
    "- 09:00-10:00 work: doppelt",
    "- 09:00-10:00 work: doppelt",
    "- 09:00-11:00 work: anders",
  })
  local one_day = { from = "2027-02-01", to = "2027-02-01" }
  local first = uids_of(assert(export(one_day)).text)
  eq(uids_of(assert(export(one_day)).text), first)
  eq(#first, 3)
  ok(first[1] ~= first[2] and first[2] ~= first[3] and first[1] ~= first[3])
  local salted =
    assert(contract.time_export_ics(one_day, { root = root, ics_salt = string.rep("ab", 16) }))
  for i, uid in ipairs(uids_of(salted.text)) do
    ok(uid ~= first[i], "the secret is part of the UID")
  end
  local guess = vim.fn.sha256("lib.nvim|2027-02-01|09:00|work|"):sub(1, 32)
  ok(not assert(export(one_day)).text:find(guess, 1, true), "the UID can be guessed")
  -- titles and zone make another revision
  ok(export(one_day).rev ~= export(vim.tbl_extend("force", one_day, { titles = "busy" })).rev)

  -- ── control characters of a title, and a window without entries ──
  day("2027-02-02", { "- 09:00-10:00 work: a\194\133b" })
  local c1 = assert(export({ from = "2027-02-02", to = "2027-02-02" }))
  ok(not c1.text:find("\194\133", 1, true))
  local none = assert(export({ from = "2028-01-01", to = "2028-01-31" }))
  eq(none.count, 0)
  eq(none.truncated, false)
  has(none.text, "BEGIN:VCALENDAR\r\n")
  has(none.text, "END:VCALENDAR\r\n")

  -- ── a secret file left empty (a crash while it was made) is made anew ──
  vim.fn.mkdir(root .. "/.git", "p")
  local salt_file = root .. "/.git/tasks-ics-salt"
  vim.fn.writefile({}, salt_file, "b")
  local healed = assert(export(one_day))
  eq(#vim.fn.readfile(salt_file, "b")[1], 32)
  eq(assert(export(one_day)).text, healed.text)

  -- ── an entry of another source leaves the UID of an equal one alone ──
  day("2027-02-03", { "- 09:00-10:00 work: x" })
  local third = { from = "2027-02-03", to = "2027-02-03" }
  local alone = uids_of(assert(export(third)).text)
  day("2027-02-03", { "- 09:00-10:00 work: a {source=demo}", "- 09:00-10:00 work: x" })
  local block =
    assert(export(third)).text:match("UID:" .. alone[1]:gsub("%p", "%%%0") .. "(.-)END:VEVENT")
  has(block or "", "SUMMARY:x", "the UID of the first entry went to the other one")

  -- ── a title that is no UTF-8, and more entries than one export holds ──
  local broken = ics.from_entries({
    { area = AREA, date = "2027-02-04", all_day = true, type = "note", title = "a\255b" },
  }, { salt = "x" })
  has(broken, "SUMMARY:a?b\r\n")
  local te = require("tasks_nvim.time_entries")
  local max = te.MAX_ITEMS
  te.MAX_ITEMS = 2
  local cut = export(one_day)
  te.MAX_ITEMS = max
  eq(cut.truncated, true)
  eq(cut.count, 2)

  -- ── wrong arguments ──
  local function refused(params, needle)
    local d, e = export(params)
    eq(d, nil, needle)
    has(e.message, needle)
  end
  refused({ from = "2026-02-30" }, "from and to must be days")
  refused({ to = "2026-01-01" }, "from is after to")
  refused({ from = "2020-01-01" }, "a window holds")
  refused({ titles = "none" }, "titles must be full or busy")
  refused({ area = "no.such" }, "unknown area")
  refused({ tz = "Vienna" }, "tz is no time zone")

  -- ── the CLI: stdout and --out give the same bytes; nothing is written to the vault ──
  local function run(argv)
    local out, errs = {}, {}
    local code = cli.run(vim.list_extend(vim.deepcopy(argv), { "--vault=" .. root }), {
      out = function(t)
        out[#out + 1] = t
      end,
      bytes = function(t)
        out[#out + 1] = t
      end,
      err = function(t)
        errs[#errs + 1] = t
      end,
    })
    return { code = code, out = table.concat(out), err = table.concat(errs) }
  end
  local before = vim.fn.glob(root .. "/**/*", true, true)
  local args = { "time", "export", AREA, "--from=2026-03-01", "--to=2026-12-31" }
  local printed = run(args)
  eq(printed.code, 0, printed.err)
  eq(printed.out, export().text)
  has(printed.err, "1 open entries")
  local out_path = vim.fn.tempname() .. ".ics"
  local written =
    run(vim.list_extend(vim.deepcopy(args), { "--out=" .. out_path, "--titles=busy" }))
  eq(written.code, 0, written.err)
  has(written.out, "exported\t6")
  local fh = assert(io.open(out_path, "rb"))
  eq(fh:read("*a"), export({ titles = "busy" }).text)
  fh:close()
  local bad = run({ "time", "export", "--from=2026-03-01" })
  eq(bad.code, 2, bad.err)
  local both = run(vim.list_extend(vim.deepcopy(args), { "--out=" .. out_path, "--format=json" }))
  eq(both.code, 2, both.out)
  local listed = run({ "time", "list", "--to=2026-03-01" })
  eq(listed.code, 2, listed.out)
  has(listed.err, "does not take --to")
  local counted = run({ "time", "stats", "--tz=Europe/Vienna" })
  eq(counted.code, 2, counted.out)
  has(counted.err, "does not take --tz")
  eq(vim.fn.glob(root .. "/**/*", true, true), before, "the export writes nothing into the vault")
end
