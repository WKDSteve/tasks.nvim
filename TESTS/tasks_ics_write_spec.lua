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
  has(text, "CATEGORIES:absence,vacation\r\n")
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
  local back = assert(ics.to_blocks(text, { tz = "Europe/Vienna" }))
  local shown = vim.tbl_map(function(e)
    local slot = e.all_day and "all-day" or (e.start .. "-" .. e["end"])
    return ("%s %s %s %s"):format(e.date, slot, e.type, e.title or "")
  end, back.entries)
  eq(shown, {
    "2026-03-29 01:00-04:00 work Umstellung",
    "2026-10-24 23:00-24:00 work Nachtschicht",
    "2026-10-25 all-day absence Urlaub",
    "2026-10-25 00:00-01:30 work Nachtschicht",
    "2026-12-07 09:00-10:00 work " .. vim.trim(long),
    "2026-12-07 11:00-12:00 break break",
  })
  eq(back.entries[5].tags, { "kunde" })
  eq(back.entries[3].reason, "vacation")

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
  local u = os.time({ year = 2027, month = 1, day = 11, hour = 9, min = 0, sec = 0 })
  has(odd.text, "DTSTART:" .. os.date("!%Y%m%dT%H%M%S", u) .. "Z\r\n")
  has(odd.text, "DTSTART:20270112T090000\r\n")
  local named = assert(export({ from = "2027-01-11", to = "2027-01-11", tz = "Europe/Vienna" }))
  has(named.text, "DTSTART:20270111T080000Z\r\n")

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
  eq(vim.fn.glob(root .. "/**/*", true, true), before, "the export writes nothing into the vault")
end
