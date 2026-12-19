-- TESTS/tasks_time_open_spec.lua -- an open calendar entry (`- HH:MM- type: title`, capability `time_open_entries`):
-- the line both ways, the rules of `validate` (no end, never imported, never day-long), the minutes up to now on its
-- own day and nothing on another (`time_entries.resolve_open`), `time_add` without an end, `time_set` with an end that
-- closes it (and its inverse that opens it again), the documents `tasks.time_entries` and `tasks.time_stats` with their
-- `open` and a revision that moves with the clock, and the `check` code `time-open-past`. Every name and time is
-- invented.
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
  local function etag_of(date)
    return require("tasks_nvim.fsio").etag(H.read(path_of(date)))
  end

  -- ── the line both ways ──
  local e = assert(te.parse_line("- 13:00- work: Review #sap-100001"))
  ok(e.open, "a time with a dash and no end is open")
  eq(e.start, "13:00")
  eq(e["end"], nil)
  eq(e.minutes, 0, "nothing counted before it is resolved")
  eq(e.title, "Review")
  eq(e.tags, { "sap-100001" })
  eq(te.entry_line(e), "- 13:00- work: Review #sap-100001")
  local back = assert(te.parse_line(te.entry_line(e)))
  ok(back.open)
  eq(back.start, "13:00")
  local r, _, code = te.parse_line("- 13:00 work: Review")
  eq(r, nil, "a time without the dash is no time")
  eq(code, "time-bad-time")
  r, _, code = te.parse_line("- 25:00- work")
  eq(r, nil)
  eq(code, "time-bad-time")

  -- an open entry sorts after a closed one of the same beginning
  local day = te.parse(
    "---\ndate: " .. TODAY .. "\n---\n\n- 09:00- work: B\n- 09:00-09:30 break\n",
    { path = path_of(TODAY), area = AREA, date = TODAY }
  )
  ok(day.valid, vim.inspect(day.errors))
  local text = te.render(day, TODAY)
  ok(text:find("- 09:00-09:30 break\n- 09:00- work: B", 1, true), text)

  -- ── validate ──
  local v, err = te.validate({ start = "10:00", open = true, type = "work" })
  ok(v and v.open and v["end"] == nil, tostring(err))
  v, err = te.validate({ start = "10:00", ["end"] = "11:00", open = true, type = "work" })
  eq(v, nil)
  has(err, "an open entry has no end")
  v, err = te.validate({ all_day = true, open = true, type = "absence", reason = "sick" })
  eq(v, nil, "a day-long entry is never open")
  ok(err)
  v, err = te.validate({ open = true, type = "work" })
  eq(v, nil, "an open entry needs its beginning")
  ok(err)
  v, err = te.validate({ start = "10:00", open = "yes", type = "work" })
  eq(v, nil)
  ok(err)
  v, err = te.validate(
    { start = "10:00", open = true, type = "work", source = "demo", key = "k1" },
    { import = true }
  )
  eq(v, nil, "an import never brings an open entry")
  has(err, "an imported entry has an end")
  v = te.validate({ start = "10:00", type = "work" })
  eq(v, nil, "a missing end is no open entry: it must be asked for")

  -- ── up to now ──
  local days = {
    {
      date = YESTERDAY,
      entries = { assert(te.parse_line("- 16:00- work: Forgotten")) },
    },
    {
      date = TODAY,
      entries = {
        assert(te.parse_line("- 08:00- work: Running")),
        assert(te.parse_line("- 11:00- note: Later")),
        assert(te.parse_line("- 07:00-07:30 travel")),
      },
    },
    { date = "2026-10-04", entries = { assert(te.parse_line("- 08:00- work: Tomorrow")) } },
  }
  te.resolve_open(days, TODAY, "09:45")
  eq(days[1].entries[1].minutes, 0, "a day gone by counts nothing")
  eq(days[1].entries[1].upto, nil)
  eq(days[1].entries[1].live, nil)
  eq(days[2].entries[1].minutes, 105, "today: up to now")
  eq(days[2].entries[1].upto, "09:45")
  ok(days[2].entries[1].live)
  eq(days[2].entries[2].minutes, 0, "not begun yet")
  ok(days[2].entries[2].live, "it will grow with the clock")
  eq(days[2].entries[3].minutes, 30, "a closed entry stays")
  eq(days[3].entries[1].minutes, 0, "a day to come counts nothing")

  -- ── time_add without an end, time_set that closes it ──
  local res = one({
    op = "time_add",
    area = AREA,
    date = TODAY,
    entry = { start = "08:00", open = true, type = "work", title = "Review" },
  })
  ok(res.ok, vim.inspect(res))
  has(H.read(path_of(TODAY)), "- 08:00- work: Review\n")
  local id = res.id
  res = one({
    op = "time_add",
    area = AREA,
    date = TODAY,
    entry = { start = "08:00", ["end"] = "09:00", open = true, type = "work" },
  })
  eq(res.error.code, "invalid_argument", "an end and open at once")

  -- the documents: the minutes up to now, `open` on the sums and the figures
  local doc = call("time_entries", { since = YESTERDAY, ["until"] = TODAY }, "09:30")
  eq(#doc.items, 1)
  eq(doc.items[1].open, true)
  eq(doc.items[1]["end"], nil)
  eq(doc.items[1].minutes, 90)
  eq(doc.totals[1].open, true)
  local later = call("time_entries", { since = YESTERDAY, ["until"] = TODAY }, "09:31")
  eq(later.items[1].minutes, 91)
  ok(later.rev ~= doc.rev, "the revision moves with the clock while an open entry of today counts")
  local stats = call("time_stats", { since = YESTERDAY, ["until"] = TODAY }, "09:30")
  eq(stats.open, true)
  eq(stats.days[2].work, 90)
  eq(stats.days[2].open, true)
  eq(stats.days[2].first, "08:00")
  eq(stats.days[2]["last"], "09:30")
  eq(stats.days[1].open, nil)
  local slot_minutes = 0
  for _, q in ipairs(stats.quarters) do
    for _, s in ipairs(q.by_type) do
      slot_minutes = slot_minutes + s.minutes
    end
  end
  eq(slot_minutes, 90, "the quarter hours run up to now")
  ok(vim.tbl_contains(call("hello").capabilities, "time_open_entries"))

  -- close it: the end given, open goes; the inverse opens it again
  res = one({ op = "time_set", id = id, patch = { ["end"] = "09:15" }, if_match = etag_of(TODAY) })
  ok(res.ok, vim.inspect(res))
  has(H.read(path_of(TODAY)), "- 08:00-09:15 work: Review\n")
  local inverse = res.inverse
  eq(inverse.op, "time_set")
  res = one(inverse)
  ok(res.ok, vim.inspect(res))
  has(H.read(path_of(TODAY)), "- 08:00- work: Review\n")
  -- open again on purpose, from a closed entry
  one({ op = "time_set", id = id, patch = { ["end"] = "09:15" } })
  res = one({ op = "time_set", id = id, patch = { open = true } })
  ok(res.ok, vim.inspect(res))
  has(H.read(path_of(TODAY)), "- 08:00- work: Review\n")
  res = one({ op = "time_set", id = id, patch = { ["end"] = "09:15", open = true } })
  eq(res.error.code, "invalid_argument", "an end and open at once")
  -- day-long drops the open beginning
  res = one({ op = "time_set", id = id, patch = { all_day = true } })
  ok(res.ok, vim.inspect(res))
  has(H.read(path_of(TODAY)), "- all-day work: Review\n")
  res = one(res.inverse)
  ok(res.ok, vim.inspect(res))
  has(H.read(path_of(TODAY)), "- 08:00- work: Review\n")

  -- ── check ──
  H.write(path_of(YESTERDAY), "---\ndate: " .. YESTERDAY .. "\n---\n\n- 16:00- work: Forgotten\n")
  local codes = {}
  for _, f in
    ipairs(check.run({ root = root, area = AREA, today = TODAY, ui_words = false }).findings)
  do
    if f.code:match("^time%-") then
      codes[#codes + 1] = f.code .. " " .. (f.path or f.file or "")
    end
  end
  eq(#codes, 1, vim.inspect(codes))
  ok(codes[1]:find("time-open-past", 1, true) and codes[1]:find(YESTERDAY, 1, true), codes[1])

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
  local added = run({ "time", "add", AREA, "2026-10-05", "10:00-", "work", "Call" })
  eq(added.code, 0, added.err)
  has(H.read(path_of("2026-10-05")), "- 10:00- work: Call\n")
  local listed = run({ "time", "list", "--since=2026-10-05" })
  eq(listed.code, 0, listed.err)
  has(listed.out, "10:00-\t")

  -- ── today and now are one reading of the clock ──
  -- a clock that stands at 23:59 on the fixture's day: the day and the time both come from that moment, not from two
  -- readings (the real date next to a fixed time would give no open entry of today at all)
  H.write(path_of(TODAY), "---\ndate: " .. TODAY .. "\n---\n\n- 23:00- work: Late\n")
  local real_time = os.time
  local moment = os.time({ year = 2026, month = 10, day = 3, hour = 23, min = 59 })
  os.time = function(t) -- luacheck: ignore 122
    if t == nil then
      return moment
    end
    return real_time(t)
  end
  local fixed_ok, fixed = pcall(function()
    local reply = api.call(
      "time_entries",
      { params = { since = YESTERDAY, ["until"] = TODAY } },
      { root = root }
    )
    return vim.json.decode(reply)
  end)
  os.time = real_time -- luacheck: ignore 122
  assert(fixed_ok, tostring(fixed))
  local late
  for _, item in ipairs(fixed.items) do
    if item.start == "23:00" then
      late = item
    end
  end
  eq(late and late.open, true, "the open entry of the day of the clock counts")
  eq(late and late.minutes, 59, "... up to the time of the same reading")

  -- ── an open entry of today in a file with its own zone ──
  H.write(
    path_of(TODAY),
    "---\ndate: " .. TODAY .. "\ntz: Europe/Vienna\n---\n\n- 08:00- work: Review\n"
  )
  local zoned = {}
  for _, f in
    ipairs(check.run({ root = root, area = AREA, today = TODAY, ui_words = false }).findings)
  do
    if f.code == "time-open-tz" then
      zoned[#zoned + 1] = f.message
    end
  end
  eq(#zoned, 1, vim.inspect(zoned))
  has(zoned[1], "Europe/Vienna")
end
