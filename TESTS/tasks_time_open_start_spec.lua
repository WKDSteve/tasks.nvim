-- TESTS/tasks_time_open_start_spec.lua -- a calendar entry of which only the end is known (`- -HH:MM type: title`,
-- capability `time_open_start`): the line both ways, its place in the day, the rules of `validate`, no minutes and no
-- cover on any day, the gaps, `time_add` and `time_set` with their inverses, the documents with `open_start`, `check`,
-- the import that never brings one and leaves one made by hand, the calendar export and the headless verbs. Every name
-- and time is invented.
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

  local root = F.vault(H)
  local AREA = "lib.nvim"
  local TODAY = F.TODAY -- 2026-10-03
  local YESTERDAY = "2026-10-02"
  local function path_of(date)
    return root .. "/" .. AREA .. "/TIME/" .. date .. ".md"
  end
  local function write_day(date, lines)
    H.write(
      path_of(date),
      "---\ndate: " .. date .. "\n---\n\n" .. table.concat(lines, "\n") .. "\n"
    )
  end
  local function one(op)
    local doc, err = ops_mod.run({ ops = { op } }, { root = root, today = TODAY })
    assert(doc, tostring(err))
    return doc.results[1]
  end
  local function call(method, params, time)
    local text = api.call(
      method,
      { params = params or {} },
      { root = root, today = TODAY, time = time }
    )
    return vim.json.decode(text)
  end
  local function parsed(date, lines)
    return te.parse(
      "---\ndate: " .. date .. "\n---\n\n" .. table.concat(lines, "\n") .. "\n",
      { path = path_of(date), area = AREA, date = date }
    )
  end

  -- ── the line both ways ──
  local e = assert(te.parse_line("- -10:00 work: Review #sap-100001"))
  eq(e.open_start, true)
  eq(e.open, nil)
  eq(e.start, nil)
  eq(e["end"], "10:00")
  eq(e.minutes, 0, "the length is not known")
  eq(te.entry_line(e), "- -10:00 work: Review #sap-100001")
  eq(assert(te.parse_line("- -24:00 work"))["end"], "24:00", "24:00 is an end")
  for _, line in ipairs({
    "- -25:00 work",
    "- -00:00 work",
    "- - work",
    "- -10:00- work",
    "- --10:00 work",
  }) do
    local r, _, code = te.parse_line(line)
    eq(r, nil, line)
    eq(code, "time-bad-time", line)
  end
  ok(
    te.sum_of(e) ~= te.sum_of(assert(te.parse_line("- 10:00- work: Review #sap-100001"))),
    "open at the other side is another text"
  )

  -- it stands at its end: after what began before, before what begins then
  local day = parsed(TODAY, {
    "- 10:00-11:00 work: C",
    "- -24:00 work: E",
    "- -10:00 work: B",
    "- 10:00- work: D",
    "- 09:00-09:30 break",
    "- all-day note",
  })
  ok(day.valid, vim.inspect(day.errors))
  local text = te.render(day, TODAY)
  has(
    text,
    "- all-day note\n- 09:00-09:30 break\n- -10:00 work: B\n- 10:00-11:00 work: C\n- 10:00- work: D\n- -24:00 work: E\n"
  )

  -- ── validate ──
  local v, err = te.validate({ ["end"] = "10:00", open_start = true, type = "work" })
  ok(v and v.open_start and v.start == nil and v.minutes == 0, tostring(err))
  ok(te.validate({ ["end"] = "24:00", open_start = true, type = "work" }))
  for what, raw in pairs({
    ["a missing start alone"] = { ["end"] = "10:00" },
    ["open_start = false"] = { ["end"] = "10:00", open_start = false },
    ["a start and open_start"] = { start = "09:00", ["end"] = "10:00", open_start = true },
    ["open at both sides"] = { open = true, open_start = true },
    ["no end"] = { open_start = true },
    ["an end at 00:00"] = { ["end"] = "00:00", open_start = true },
    ["a day-long one"] = { all_day = true, open_start = true },
    ["a word"] = { ["end"] = "10:00", open_start = "yes" },
  }) do
    raw.type = "work"
    v, err = te.validate(raw)
    eq(v, nil, what .. " is refused")
    ok(err)
  end
  v, err = te.validate(
    { ["end"] = "10:00", open_start = true, type = "work", source = "demo", key = "k1" },
    { import = true }
  )
  eq(v, nil, "an import never brings one")
  has(err, "an imported entry has a start")

  -- ── no minutes and no cover, whatever the clock says ──
  local days = {
    parsed(TODAY, {
      "- 08:00-10:00 work: Measured {source=demo key=k1}",
      "- -10:00 work: By hand",
      "- 09:00- work: Running",
    }),
  }
  te.resolve_open(days, TODAY, "09:30")
  te.apply_priority(days)
  local by = {}
  for _, x in ipairs(days[1].entries) do
    by[x.title] = x
  end
  eq(by["By hand"].minutes, 0)
  eq(by["By hand"].counted, 0)
  eq(by["By hand"].live, nil, "its minutes do not grow with the clock")
  eq(by["By hand"].segments, nil)
  eq(by["Measured"].counted, 90, "only the running entry covers the imported one")
  eq(by["Running"].counted, 30)

  -- ── the gaps ──
  local function gaps(lines)
    return vim.tbl_map(function(g)
      return g.start .. "-" .. g["end"]
    end, te.gaps({ parsed(TODAY, lines) }))
  end
  eq(
    gaps({ "- 06:00-07:00 work", "- 08:00-09:00 work", "- -10:00 work", "- 11:00-12:00 work" }),
    { "10:00-11:00" },
    "nothing before the open beginning's end is known to be free"
  )
  eq(gaps({ "- 08:00-12:00 work", "- -10:00 work", "- 13:00-14:00 work" }), { "12:00-13:00" })
  eq(gaps({ "- 08:00-09:00 work", "- -24:00 work" }), {})
  eq(gaps({ "- 08:00- work", "- -10:00 work", "- 11:00-12:00 work" }), {})

  -- ── time_add, and time_set that closes it ──
  local res = one({
    op = "time_add",
    area = AREA,
    date = TODAY,
    entry = { ["end"] = "10:00", open_start = true, type = "work", title = "Review" },
  })
  ok(res.ok, vim.inspect(res))
  local id = res.id
  local OPEN = "\n- -10:00 work: Review\n"
  has(H.read(path_of(TODAY)), OPEN)
  local function refused(patch, what)
    local before = H.read(path_of(TODAY))
    local x = one({ op = "time_set", id = id, patch = patch })
    eq(x.error and x.error.code, "invalid_argument", what)
    eq(H.read(path_of(TODAY)), before, what .. ": nothing written")
  end
  eq(
    one({
      op = "time_add",
      area = AREA,
      date = TODAY,
      entry = { ["end"] = "10:00", type = "work" },
    }).error.code,
    "invalid_argument",
    "a missing start alone"
  )
  -- every change below is taken back by its inverse
  local function there_and_back(patch, line, from)
    from = from or OPEN
    has(H.read(path_of(TODAY)), from)
    local x = one({ op = "time_set", id = id, patch = patch })
    ok(x.ok, vim.inspect(x))
    has(H.read(path_of(TODAY)), "\n" .. line .. "\n")
    local back = one(x.inverse)
    ok(back.ok, vim.inspect(back))
    has(H.read(path_of(TODAY)), from)
  end
  there_and_back({ start = "09:00" }, "- 09:00-10:00 work: Review")
  there_and_back({ ["end"] = "10:30" }, "- -10:30 work: Review")
  there_and_back({ title = "Other" }, "- -10:00 work: Other")
  there_and_back({ all_day = true }, "- all-day work: Review")
  there_and_back({ start = "09:00", open = true }, "- 09:00- work: Review")
  refused({ start = "09:00", open_start = true }, "a start and open_start at once")
  refused({ start = "10:00" }, "a start that is not before the end")
  refused({ open = true }, "open at both sides")
  refused({ open_start = false }, "closed without a start")
  -- from a closed entry, an open one and a day-long one
  ok(one({ op = "time_set", id = id, patch = { start = "09:00" } }).ok)
  there_and_back({ open_start = true }, "- -10:00 work: Review", "\n- 09:00-10:00 work: Review\n")
  refused({ start = vim.NIL }, "a start taken away without saying open_start")
  ok(one({ op = "time_set", id = id, patch = { open = true } }).ok)
  there_and_back(
    { open_start = true, ["end"] = "10:00" },
    "- -10:00 work: Review",
    "\n- 09:00- work: Review\n"
  )
  ok(one({ op = "time_set", id = id, patch = { all_day = true } }).ok)
  there_and_back(
    { open_start = true, ["end"] = "10:00" },
    "- -10:00 work: Review",
    "\n- all-day work: Review\n"
  )
  ok(one({ op = "time_set", id = id, patch = { open_start = true, ["end"] = "10:00" } }).ok)
  -- removed and put back
  res = one({ op = "time_remove", id = id })
  ok(res.ok, vim.inspect(res))
  ok(one(res.inverse).ok)
  has(H.read(path_of(TODAY)), OPEN)

  -- ── the documents ──
  write_day(YESTERDAY, { "- -24:00 work: Night" })
  write_day(
    TODAY,
    { "- 07:00-07:30 travel", "- -09:00 work: Review", "- 09:30-10:00 work: Case", "- -11:00 note" }
  )
  local window = { since = YESTERDAY, ["until"] = TODAY }
  local doc = call("time_entries", window, "09:30")
  eq(
    vim.tbl_map(function(i)
      return (i.start or "") .. "-" .. (i["end"] or "")
    end, doc.items),
    { "-24:00", "07:00-07:30", "-09:00", "09:30-10:00", "-11:00" },
    "ordered by the time that is known"
  )
  eq(doc.items[1].open_start, true)
  eq(doc.items[1].minutes, 0)
  eq(doc.items[1].open, nil)
  eq(doc.items[2].open_start, nil)
  for _, s in ipairs(doc.totals) do
    eq(s.open_start, s.type ~= "travel" and true or nil, s.type)
    eq(s.open, nil, "nothing grows")
  end
  eq(call("time_entries", window, "09:31").rev, doc.rev, "the clock changes nothing")

  local stats = call("time_stats", window, "09:30")
  eq(stats.open_start, true)
  eq(stats.open, nil)
  eq(stats.days[1].open_start, true)
  eq(stats.days[1].work, 0)
  eq(stats.days[1].first, nil, "24:00 is no beginning")
  eq(stats.days[1]["last"], "24:00")
  eq(stats.days[2].work, 30)
  eq(stats.days[2].first, "09:00", "the known end, not the missing beginning")
  eq(stats.days[2]["last"], "10:00")
  eq(stats.days[2].by_category[1].open_start, true)
  eq(stats.months[1].open_start, true)
  local firsts, lasts, minutes = 0, 0, 0
  for _, q in ipairs(stats.quarters) do
    firsts, lasts = firsts + q.first, lasts + q["last"]
    for _, s in ipairs(q.by_type) do
      minutes = minutes + s.minutes
    end
  end
  eq(firsts, 0, "no day of the window has a first beginning that is known")
  eq(lasts, 2)
  eq(minutes, 60)
  ok(vim.tbl_contains(call("hello").capabilities, "time_open_start"))

  -- the calendar export leaves it out and counts it
  local ics = call("time_export_ics", { from = TODAY, to = TODAY })
  eq(ics.count, 2)
  eq(ics.open, 2)

  -- ── check ──
  local found = {}
  for _, f in
    ipairs(check.run({ root = root, area = AREA, today = TODAY, ui_words = false }).findings)
  do
    if f.code:match("^time%-") then
      found[#found + 1] = f.code .. " " .. (f.path or f.file or "") .. " " .. f.message
    end
  end
  eq(#found, 1, vim.inspect(found))
  has(found[1], "time-open-past")
  has(found[1], YESTERDAY)
  has(found[1], "24:00 still has no beginning")

  -- ── an import leaves it ──
  local function import(entries)
    return one({
      op = "time_import",
      area = AREA,
      doc = { schema = "time-blocks/1", source = "demo", days = { TODAY }, entries = entries },
    })
  end
  local measured = { date = TODAY, start = "12:00", ["end"] = "13:00", type = "work", key = "k1" }
  ok(import({ measured }).ok)
  has(H.read(path_of(TODAY)), "- -09:00 work: Review\n")
  -- an imported entry whose beginning was opened by hand is one changed by hand
  local imported
  for _, i in ipairs(call("time_entries", { since = TODAY, ["until"] = TODAY }).items) do
    imported = i.key == "k1" and i.id or imported
  end
  ok(one({ op = "time_set", id = imported, patch = { open_start = true } }).ok)
  has(H.read(path_of(TODAY)), "- -13:00 work {source=demo key=k1")
  res = import({ measured })
  ok(res.ok, vim.inspect(res))
  has(H.read(path_of(TODAY)), "- -13:00 work {source=demo key=k1")
  res =
    import({ { date = TODAY, ["end"] = "15:00", open_start = true, type = "work", key = "k2" } })
  eq(res.error.code, "invalid_argument")

  -- ── the headless verbs ──
  local cli = require("tasks_nvim.cli")
  local function run(argv)
    local said, warned = {}, {}
    local status = cli.run(vim.list_extend(argv, { "--vault=" .. root, "--today=" .. TODAY }), {
      out = function(t)
        said[#said + 1] = t
      end,
      err = function(t)
        warned[#warned + 1] = t
      end,
    })
    return { code = status, out = table.concat(said), err = table.concat(warned) }
  end
  local DAY = "2026-10-05"
  local r = run({ "time", "add", AREA, DAY, "-10:00", "work", "Call" })
  eq(r.code, 0, r.err)
  has(H.read(path_of(DAY)), "- -10:00 work: Call\n")
  has(run({ "time", "list", "--since=" .. DAY }).out, "\t-10:00\twork\tCall")
  local entry = AREA .. "/" .. DAY .. "#1"
  r = run({ "time", "set", entry, "--start=09:00" })
  eq(r.code, 0, r.err)
  has(H.read(path_of(DAY)), "- 09:00-10:00 work: Call\n")
  r = run({ "time", "set", entry, "--time=-11:00" })
  eq(r.code, 0, r.err)
  has(H.read(path_of(DAY)), "- -11:00 work: Call\n")
  eq(run({ "time", "set", entry, "--start=" }).code, 2)
  eq(run({ "time", "set", entry, "--start=09:00", "--time=09:00-10:00" }).code, 2)
  r = run({ "time", "list", "--start=09:00" })
  eq(r.code, 2, "only time set takes --start")
  has(r.err, "--start belongs to time set")
end
