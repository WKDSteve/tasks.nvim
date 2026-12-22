-- TESTS/tasks_time_spec.lua -- calendar entries that are no meetings (`<area>/TIME/<YYYY-MM-DD>.md`,
-- `tasks_nvim.time_entries`, `tasks_nvim.time_write`): the line format both ways, the exchange document
-- `time-blocks/1`, the import by key (a second run changes nothing, an entry changed by hand stays and is named, an
-- entry gone from the source goes, another source is never touched), the write door (`time_add`, `time_set`,
-- `time_remove` with their inverses and `if_match`, `time_import` with its dry run), the document `tasks.time_entries`
-- with its sums, and the `check` codes `time-*`. Every name and time is invented.
-- @scans-data: the folders it lists are the fixture vault in the temp folder

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local api = require("tasks_nvim.api")
  local check = require("tasks_nvim.check")
  local ops_mod = require("tasks_nvim.ops")
  local te = require("tasks_nvim.time_entries")
  local tw = require("tasks_nvim.time_write")

  local root = F.vault(H)
  local AREA = "lib.nvim"
  local function path_of(date)
    return root .. "/" .. AREA .. "/TIME/" .. date .. ".md"
  end
  local function run(list, dry)
    local doc, err = ops_mod.run(
      { ops = list, dry_run = dry or nil },
      { root = root, today = F.TODAY }
    )
    assert(doc, tostring(err))
    eq(doc.kind, "tasks.result", vim.inspect(doc))
    return doc
  end
  local function one(op, dry)
    return run({ op }, dry).results[1]
  end
  local function call(method, params)
    local text = api.call(method, { params = params or {} }, { root = root, today = F.TODAY })
    return vim.json.decode(text), text
  end
  local function etag_of(date)
    return require("tasks_nvim.fsio").etag(H.read(path_of(date)))
  end

  -- ── the line format ──
  local e = assert(
    te.parse_line(
      "- 09:00-10:15 work: Case C# fix #sap-100001 #urgent {source=demo key=pc1:1 certainty=likely sum=ABC123}"
    )
  )
  eq(e.start, "09:00")
  eq(e["end"], "10:15")
  eq(e.minutes, 75)
  eq(e.type, "work")
  eq(e.title, "Case C# fix", "a # inside the title is no tag")
  eq(e.tags, { "sap-100001", "urgent" })
  eq(e.source, "demo")
  eq(e.key, "pc1:1")
  eq(e.certainty, "likely")
  eq(e.sum, "abc123")
  local a = assert(te.parse_line("- all-day absence/vacation: Away"))
  ok(a.all_day)
  eq(a.reason, "vacation")
  eq(assert(te.parse_line("- 23:00-24:00 note")).minutes, 60, "24:00 ends a day")
  -- tags without a title: the line written reads back, and so does the one written without the colon
  local untitled = assert(
    te.validate({ start = "09:00", ["end"] = "10:00", type = "work", tags = { "a", "b.c" } })
  )
  eq(te.entry_line(untitled), "- 09:00-10:00 work: #a #b.c")
  for _, line in ipairs({ te.entry_line(untitled), "- 09:00-10:00 work #a #b.c {source=demo}" }) do
    local back = assert(te.parse_line(line))
    eq({ back.type, back.title, back.tags }, { "work", "", { "a", "b.c" } }, line)
  end
  for _, bad in ipairs({
    { "- 10:00-09:00 work", "time-bad-time" },
    { "- 09:00-10:00 work #a and more", "time-bad-type" },
    { "- 25:00-26:00 work", "time-bad-time" },
    { "- 09:00-10:00 Standup", "time-bad-type" },
    { "- 09:00-10:00 work/vacation", "time-bad-type" },
    { "- all-day absence/party", "time-bad-type" },
    { "- 09:00-10:00 work {source=a!b}", "time-bad-attr" },
    { "- 09:00-10:00 work {source=demo} and more {x}", "time-bad-attr" },
  }) do
    local r, _, code = te.parse_line(bad[1])
    eq(r, nil, bad[1])
    eq(code, bad[2], bad[1])
  end
  -- a line written and read again is the same entry
  local back = assert(te.parse_line(te.entry_line(e)))
  eq(te.sum_of(back), te.sum_of(e))
  eq(back.tags, e.tags)

  -- a day file with prose, a note and a broken line
  local day = te.parse(
    table.concat({
      "---",
      "date: 2026-11-30",
      "tz: Europe/Vienna",
      "---",
      "",
      "Free text stays.",
      "",
      "- 12:00-12:30 break",
      "- 08:00-09:00 work: Read #sap-100001",
      "  first line of a note",
      "  second line",
      "- 9:00 work",
      "",
    }, "\n"),
    { path = "x/2026-11-30.md", area = AREA, date = "2026-11-30" }
  )
  eq(#day.entries, 2)
  eq(day.entries[2].note, "first line of a note\nsecond line")
  eq(day.tz, "Europe/Vienna")
  eq(day.prose[1], "Free text stays.")
  ok(not day.valid)
  eq(day.error_codes, { "time-bad-time" })
  has(day.errors[1], "line 12", "the message names the line of the file")
  -- rendered: prose first (a line that could not be read is kept as prose), entries in order
  local text = te.render(day, "2026-12-01")
  ok(
    text:find(
      "Free text stays.\n\n%- 9:00 work\n\n%- 08:00%-09:00 work: Read #sap%-100001\n  first line",
      1
    ) ~= nil,
    text
  )

  -- ── the exchange document ──
  local function doc_of(entries, extra)
    return vim.tbl_extend(
      "force",
      { schema = "time-blocks/1", source = "demo", entries = entries },
      extra or {}
    )
  end
  for _, bad in ipairs({
    { { schema = "time-blocks/2", source = "demo", entries = {} }, "schema" },
    { { schema = "time-blocks/1", entries = {} }, "source" },
    {
      doc_of({ { date = "2026-12-01", start = "09:00", ["end"] = "10:00", type = "work" } }),
      "key",
    },
    {
      doc_of({
        { date = "2026-12-01", start = "09:00", ["end"] = "10:00", type = "work", key = "k" },
        { date = "2026-12-01", start = "10:00", ["end"] = "11:00", type = "work", key = "k" },
      }),
      "twice",
    },
    {
      doc_of({
        { date = "2026-12-01", all_day = true, type = "work", key = "k", title = "x #tag" },
      }),
      "#word",
    },
    {
      doc_of(
        { { date = "2026-12-03", start = "09:00", ["end"] = "10:00", type = "work", key = "k" } },
        { days = { "2026-12-01" } }
      ),
      "not in days",
    },
  }) do
    local r, err = te.read_doc(bad[1])
    eq(r, nil, bad[2])
    has(err, bad[2])
  end

  -- ── the import ──
  local doc = doc_of({
    {
      date = "2026-12-01",
      start = "09:00",
      ["end"] = "10:15",
      type = "work",
      title = "Case 100001",
      tags = { "sap-100001" },
      key = "pc1:1",
      certainty = "likely",
    },
    { date = "2026-12-01", start = "12:00", ["end"] = "12:30", type = "break", key = "pc1:2" },
    {
      date = "2026-12-02",
      start = "08:00",
      ["end"] = "09:00",
      type = "work",
      title = "Case 2",
      key = "pc1:3",
    },
  }, { tz = "Europe/Vienna" })

  -- a manual entry and one of another source on the first day are never touched
  assert(
    tw.add(
      AREA,
      "2026-12-01",
      { start = "07:00", ["end"] = "07:30", type = "travel", title = "Train" },
      {
        root = root,
        today = F.TODAY,
      }
    )
  )
  assert(tw.add(AREA, "2026-12-01", {
    start = "16:00",
    ["end"] = "17:00",
    type = "work",
    source = "other",
    key = "pc1:1",
  }, { root = root, today = F.TODAY }))

  -- a dry run writes nothing
  local before = H.read(path_of("2026-12-01"))
  local res = one({ op = "time_import", area = AREA, doc = doc }, true)
  ok(res.ok, vim.inspect(res))
  eq(res.outcome, "would_change")
  eq(res.report.added, 3)
  eq(H.read(path_of("2026-12-01")), before)
  ok(vim.fn.filereadable(path_of("2026-12-02")) == 0)

  res = one({ op = "time_import", area = AREA, doc = doc })
  eq(res.outcome, "changed")
  eq(res.report.added, 3)
  eq(res.changed_ids, { AREA .. "/2026-12-01", AREA .. "/2026-12-02" })
  local first = te.parse(
    H.read(path_of("2026-12-01")),
    { path = path_of("2026-12-01"), area = AREA, date = "2026-12-01" }
  )
  ok(first.valid, vim.inspect(first.errors))
  eq(#first.entries, 4)
  eq(first.entries[1].title, "Train", "sorted: the manual 07:00 first")
  eq(first.tz, "Europe/Vienna")

  -- a second run changes nothing
  res = one({ op = "time_import", area = AREA, doc = doc })
  eq(res.outcome, "unchanged")
  eq(res.report.unchanged, 3)
  eq(res.changed_ids, {})

  -- change the imported 09:00 entry by hand (it is #2 in the file), then import a changed title and drop the break
  local entry_id = AREA .. "/2026-12-01#2"
  res = one({ op = "time_set", id = entry_id, patch = { title = "Case 100001 read" } })
  eq(res.outcome, "changed", vim.inspect(res))
  local inverse = res.inverse
  eq(inverse.op, "time_set")
  eq(inverse.patch.title, "Case 100001")
  doc.entries[1].title = "Case 100001 new"
  table.remove(doc.entries, 2)
  doc.days = { "2026-12-01", "2026-12-02" }
  res = one({ op = "time_import", area = AREA, doc = doc })
  eq(res.report.kept, 1)
  eq(res.report.removed, 1)
  eq(res.report.conflicts, { { id = AREA .. "/2026-12-01", key = "pc1:1", why = "edited" } })
  local now = H.read(path_of("2026-12-01"))
  has(now, "Case 100001 read", "the change by hand stays")
  ok(not now:find("12:00-12:30 break", 1, true), "the entry gone from the source goes")
  has(now, "{source=other key=pc1:1", "another source with the same key is not touched")
  -- the undo was made on the version before the import: now it is a conflict
  res = one(inverse)
  eq(res.error.code, "conflict", vim.inspect(res))
  -- on the version of now it brings the imported text back; the entry then counts as unchanged again
  inverse.if_match = etag_of("2026-12-01")
  res = one(inverse)
  eq(res.outcome, "changed", vim.inspect(res))
  res = one({ op = "time_import", area = AREA, doc = doc })
  eq(res.report.replaced, 1, "unedited again: the new title comes")
  has(H.read(path_of("2026-12-01")), "Case 100001 new")

  -- a day without entries left from the source loses its file when nothing else is in it
  res = one({ op = "time_import", area = AREA, doc = doc_of({}, { days = { "2026-12-02" } }) })
  eq(res.report.removed, 1)
  ok(vim.fn.filereadable(path_of("2026-12-02")) == 0)

  -- another zone than the day's is refused for that day, the others go on
  res = one({
    op = "time_import",
    area = AREA,
    doc = doc_of({
      { date = "2026-12-01", start = "09:00", ["end"] = "10:00", type = "work", key = "z1" },
      { date = "2026-12-05", start = "09:00", ["end"] = "10:00", type = "work", key = "z2" },
    }, { tz = "UTC", source = "zone" }),
  })
  eq(res.report.failed, 1)
  eq(res.report.days[1].outcome, "failed")
  has(res.report.days[1].error, "Europe/Vienna")
  eq(res.report.days[2].outcome, "changed")

  -- ── add, change, remove with their inverses and if_match ──
  res = one({
    op = "time_add",
    area = AREA,
    date = "2026-12-03",
    entry = { all_day = true, type = "absence", reason = "sick", title = "Ill" },
    if_match = "",
  })
  eq(res.outcome, "created", vim.inspect(res))
  eq(res.id, AREA .. "/2026-12-03#1")
  eq(res.inverse.op, "time_remove")
  -- a stale version is a conflict
  res = one({
    op = "time_set",
    id = AREA .. "/2026-12-03#1",
    patch = { reason = "vacation" },
    if_match = "sha256:0",
  })
  eq(res.ok, false)
  eq(res.error.code, "conflict")
  res = one({
    op = "time_set",
    id = AREA .. "/2026-12-03#1",
    patch = { reason = "vacation" },
    if_match = etag_of("2026-12-03"),
  })
  eq(res.outcome, "changed", vim.inspect(res))
  has(H.read(path_of("2026-12-03")), "- all-day absence/vacation: Ill")
  -- where an entry came from is not changed by hand
  res = one({ op = "time_set", id = AREA .. "/2026-12-03#1", patch = { source = "x" } })
  eq(res.error.code, "invalid_argument")
  -- moved past its neighbour, the entry has another place: the inverse names that one, else an undo changes the other
  local moved = "2026-12-14"
  local two = "- 08:00-09:00 work: First\n- 10:00-11:00 break: Second"
  H.write(path_of(moved), "---\ndate: " .. moved .. "\n---\n\n" .. two .. "\n")
  res = one({
    op = "time_set",
    id = AREA .. "/" .. moved .. "#1",
    patch = { start = "12:00", ["end"] = "13:00" },
  })
  eq(res.id, AREA .. "/" .. moved .. "#1", "the answer names what was asked for")
  eq(res.inverse.id, AREA .. "/" .. moved .. "#2")
  has(H.read(path_of(moved)), "- 10:00-11:00 break: Second\n- 12:00-13:00 work: First")
  eq(one(res.inverse).ok, true)
  has(H.read(path_of(moved)), two)
  vim.fn.delete(path_of(moved))
  -- a reason only for an absence
  res = one({
    op = "time_add",
    area = AREA,
    date = "2026-12-03",
    entry = { all_day = true, type = "work", reason = "sick" },
  })
  eq(res.error.code, "invalid_argument")
  -- remove, then undo: the entry is back as it was
  res = one({ op = "time_remove", id = AREA .. "/2026-12-03#1" })
  eq(res.outcome, "changed", vim.inspect(res))
  ok(vim.fn.filereadable(path_of("2026-12-03")) == 0, "an emptied day loses its file")
  res = one(res.inverse)
  eq(res.outcome, "created", vim.inspect(res))
  has(H.read(path_of("2026-12-03")), "- all-day absence/vacation: Ill")
  -- an event taken over by a click (a source and a key, no sum) counts as imported until it is changed by hand
  local function taken()
    for _, x in
      ipairs(call("time_entries", { since = "2026-12-03", ["until"] = "2026-12-03" }).items)
    do
      if x.key == "h-0a1b:2026-12-03" then
        return x
      end
    end
  end
  res = one({
    op = "time_add",
    area = AREA,
    date = "2026-12-03",
    entry = {
      start = "12:00",
      ["end"] = "12:30",
      type = "meeting",
      title = "Planning",
      source = "ics.outlook",
      key = "h-0a1b:2026-12-03",
    },
  })
  eq(res.outcome, "changed", vim.inspect(res))
  eq(taken().edited, false)
  eq(one({ op = "time_set", id = taken().id, patch = { title = "Planning, long" } }).ok, true)
  eq(taken().edited, true)
  eq(one({ op = "time_remove", id = taken().id }).ok, true)
  -- put back by an undo, an entry without a sum gets none
  res = one({
    op = "time_add",
    id = AREA .. "/2026-12-03",
    entry = {
      start = "12:00",
      ["end"] = "12:30",
      type = "work",
      source = "demo",
      key = "h-0a1b:2026-12-03",
    },
  })
  eq(res.outcome, "changed", vim.inspect(res))
  ok(not H.read(path_of("2026-12-03")):find("sum=", 1, true), "no sum of its own")
  eq(one({ op = "time_remove", id = taken().id }).ok, true)
  -- a JSON null is a field not given
  res = one({
    op = "time_add",
    area = AREA,
    date = "2026-12-03",
    entry = { start = "10:00", ["end"] = "11:00", type = "note", reason = vim.NIL, title = vim.NIL },
  })
  eq(res.outcome, "changed", vim.inspect(res))
  -- an id without its place
  res = one({ op = "time_remove", id = AREA .. "/2026-12-03" })
  eq(res.error.code, "invalid_argument")
  res = one({ op = "time_remove", id = AREA .. "/2026-12-03#9" })
  eq(res.error.code, "not_found")

  -- ── the document ──
  local d = call("time_entries", { since = "2026-12-01", ["until"] = "2026-12-05" })
  eq(d.kind, "tasks.time_entries", vim.inspect(d))
  eq(d.items[1].date, "2026-12-01")
  eq(d.items[1].title, "Train")
  local by_type = {}
  for _, s in ipairs(d.totals) do
    by_type[s.type] = s
  end
  eq(by_type.travel.minutes, 30)
  eq(by_type.absence.days, 1)
  eq(by_type.absence.minutes, 0)
  ok(by_type.work.minutes >= 75 + 60 + 60)
  local dated =
    call("time_entries", { since = "2026-12-03", ["until"] = "2026-12-03", type = "absence" })
  eq(#dated.items, 1)
  eq(dated.items[1].reason, "vacation")
  eq(dated.items[1].id, AREA .. "/2026-12-03#1")
  local tagged =
    call("time_entries", { since = "2026-12-01", ["until"] = "2026-12-05", tag = "sap-100001" })
  eq(#tagged.items, 1)
  eq(tagged.items[1].source, "demo")
  eq(tagged.items[1].edited, false)
  local refused = call("time_entries", { since = "2026-12-05", ["until"] = "2026-12-01" })
  eq(refused.code, "invalid_argument")
  refused = call("time_entries", { since = "2025-01-01", ["until"] = "2026-12-01" })
  eq(refused.code, "invalid_argument", "a window is bounded")
  ok(vim.tbl_contains(call("hello").capabilities, "time_entries"))
  ok(vim.tbl_contains(call("hello").capabilities, "time_ops"))

  -- ── check ──
  H.write(
    root .. "/" .. AREA .. "/TIME/2026-12-09.md",
    "---\ndate: 2026-12-08\n---\n\n- 09:00-08:00 work\n"
  )
  H.write(root .. "/" .. AREA .. "/TIME/notes.md", "---\n---\n")
  local findings =
    check.run({ root = root, area = AREA, today = F.TODAY, ui_words = false }).findings
  local codes = {}
  for _, f in ipairs(findings) do
    if f.code:match("^time%-") then
      codes[#codes + 1] = f.code
    end
  end
  table.sort(codes)
  eq(codes, { "time-bad-time", "time-date-mismatch", "time-file-name" })
  -- a broken day is not written: its line would be lost
  res = one({
    op = "time_add",
    area = AREA,
    date = "2026-12-09",
    entry = { start = "10:00", ["end"] = "11:00", type = "work" },
  })
  eq(res.error.code, "invalid_argument")
  has(res.error.message, "mend it first")

  -- ── review fixes ──
  -- a zone that is none is refused before it reaches a file (the day could not be written again)
  res = one({
    op = "time_add",
    area = AREA,
    date = "2026-12-20",
    tz = "Nowhere",
    entry = { start = "10:00", ["end"] = "11:00", type = "work" },
  })
  eq(res.error.code, "invalid_argument", vim.inspect(res))
  ok(vim.fn.filereadable(path_of("2026-12-20")) == 0, "nothing written")

  -- an import that changes nothing leaves a file written by hand in its own shape
  local imported = assert(te.validate({
    start = "09:00",
    ["end"] = "10:00",
    type = "work",
    title = "Case 3",
    source = "demo",
    key = "h1",
  }))
  local by_hand = table.concat({
    "---",
    "date: 2026-12-21",
    "---",
    "",
    "",
    te.entry_line(vim.tbl_extend("force", imported, { sum = te.sum_of(imported) })),
    "",
  }, "\n")
  H.write(path_of("2026-12-21"), by_hand)
  res = one({
    op = "time_import",
    area = AREA,
    doc = doc_of({
      {
        date = "2026-12-21",
        start = "09:00",
        ["end"] = "10:00",
        type = "work",
        title = "Case 3",
        key = "h1",
      },
    }),
  })
  eq(res.outcome, "unchanged", vim.inspect(res))
  eq(res.report.unchanged, 1)
  eq(H.read(path_of("2026-12-21")), by_hand, "the file keeps its shape")

  -- one read lists at most MAX_ITEMS entries; the sums count them all
  local max = te.MAX_ITEMS
  te.MAX_ITEMS = 2
  local cut = call("time_entries", { since = "2026-12-01", ["until"] = "2026-12-31" })
  te.MAX_ITEMS = max
  eq(#cut.items, 2)
  eq(cut.truncated, true)
  local counted = 0
  for _, s in ipairs(cut.totals) do
    counted = counted + s.count
  end
  ok(counted > 2, "the totals count every entry: " .. counted)
end
