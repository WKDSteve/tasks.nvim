-- TESTS/tasks_time_study_spec.lua -- the private study time (`<area>/STUDY/<day>.md`, calendar `study`): the line format,
-- the operations and the commands of the calendar entries, and the wall between the two: no sum, target, gap, export or
-- import of the work time sees an entry of it, and no id of one calendar reaches the other.
-- @scans-data (what it lists is a fixture vault in a temp folder)

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local api = require("tasks_nvim.api")
  local check = require("tasks_nvim.check")
  local cli = require("tasks_nvim.cli")
  local contract = require("tasks_nvim.contract")
  local ops = require("tasks_nvim.ops")
  local te = require("tasks_nvim.time_entries")

  local root = F.vault(H)
  local AREA, DAY = "lib.nvim", "2026-12-07"
  local WINDOW = { since = DAY, ["until"] = DAY }
  local function path(folder, date)
    return root .. "/" .. AREA .. "/" .. folder .. "/" .. (date or DAY) .. ".md"
  end
  local function day_text(lines, date)
    return "---\ndate: " .. (date or DAY) .. "\n---\n\n" .. table.concat(lines, "\n") .. "\n"
  end
  local function run(op, dry)
    local res, err = ops.run({ ops = { op }, dry_run = dry }, { root = root, today = DAY })
    ok(res, vim.inspect(err))
    return res.results[1]
  end
  local function call(method, params)
    local doc = api.call(method, { params = params }, { root = root, today = DAY })
    return vim.json.decode(doc)
  end
  -- a document without what differs from run to run
  local function figures(doc)
    doc = vim.deepcopy(doc)
    doc.generated_at, doc.generated, doc.generator, doc.took_ms = nil, nil, nil, nil
    return doc
  end

  -- ── the work time of the day, before there is study time ──
  local WORK = {
    "- 09:00-10:00 work: Case {source=demo key=k1}",
    "- 12:00-13:00 training: Course at work",
  }
  H.write(path("TIME"), day_text(WORK))
  local work_text = H.read(path("TIME"))
  local before = {
    entries = contract.time_entries(WINDOW, { root = root, today = DAY }),
    stats = contract.time_stats(WINDOW, { root = root, today = DAY }),
    ics = contract.time_export_ics(
      { from = DAY, to = DAY },
      { root = root, today = DAY, ics_salt = "s" }
    ),
  }
  eq(before.stats.days[1].work, 120)
  eq(#before.entries.gaps, 1)

  -- ── add: over the measured hour, in the gap, after work, day-long, open ──
  local a = run({
    op = "time_add",
    calendar = "study",
    area = AREA,
    date = DAY,
    entry = { start = "09:00", ["end"] = "09:30", type = "training", title = "Rust book" },
  })
  ok(a.ok, vim.inspect(a))
  eq(a.id, "lib.nvim/STUDY/2026-12-07#1")
  eq(a.file, "lib.nvim/STUDY/2026-12-07.md")
  eq(a.outcome, "created")
  eq(a.changed_ids, { "lib.nvim/STUDY/2026-12-07" })
  for _, e in ipairs({
    { start = "10:30", ["end"] = "11:00", type = "work", title = "Private project" },
    { start = "20:00", ["end"] = "21:30", type = "online_training", tags = { "rust" } },
    { all_day = true, type = "vacation", title = "Study day" },
    { start = "22:00", open = true, type = "training" },
  }) do
    local r = run({ op = "time_add", calendar = "study", area = AREA, date = DAY, entry = e })
    ok(r.ok, vim.inspect(r))
  end
  eq(H.read(path("TIME")), work_text, "the file of the work time is not touched")
  has(H.read(path("STUDY")), "- 09:00-09:30 training: Rust book")

  -- ── the wall: every reader of the work time gives what it gave ──
  local after = {
    entries = contract.time_entries(WINDOW, { root = root, today = DAY }),
    stats = contract.time_stats(WINDOW, { root = root, today = DAY }),
    ics = contract.time_export_ics(
      { from = DAY, to = DAY },
      { root = root, today = DAY, ics_salt = "s" }
    ),
  }
  eq(figures(after.entries), figures(before.entries), "entries, sums, coverage and gaps")
  eq(figures(after.stats), figures(before.stats), "work, categories, first and last")
  eq(after.ics.text, before.ics.text, "the calendar export")
  eq(after.ics.count, 2)
  eq(after.ics.open, 0, "the open study entry is not even counted as left out")
  eq(after.entries.items[1].counted, 60, "study time by hand covers no measured work")
  eq(after.entries.calendar, nil)
  -- a calendar given by name is the same read
  eq(
    contract.time_entries(vim.tbl_extend("force", WINDOW, { calendar = "work" }), { root = root }).rev,
    after.entries.rev
  )
  -- neither the figures nor the export can be asked for study time
  for method, params in pairs({
    time_stats = { since = DAY, ["until"] = DAY, calendar = "study" },
    time_export_ics = { from = DAY, to = DAY, calendar = "study" },
  }) do
    local doc = call(method, params)
    eq(doc.code, "invalid_argument", method .. " must refuse a calendar")
  end

  -- ── an import: neither covered by study time nor written there ──
  local study_text = H.read(path("STUDY"))
  local doc = {
    schema = "time-blocks/1",
    source = "demo",
    entries = {
      { date = DAY, start = "09:00", ["end"] = "10:00", type = "work", title = "Case", key = "k1" },
      { date = DAY, start = "20:00", ["end"] = "21:00", type = "work", title = "Late", key = "k2" },
    },
  }
  local imp = run({ op = "time_import", area = AREA, doc = doc })
  ok(imp.ok, vim.inspect(imp))
  eq(imp.report.added, 1)
  eq(H.read(path("STUDY")), study_text, "an import leaves study time as it is")
  local e2 = contract.time_entries(WINDOW, { root = root, today = DAY })
  eq(e2.items[#e2.items].counted, 60, "the imported hour under a study entry counts whole")
  eq(contract.time_stats(WINDOW, { root = root, today = DAY }).days[1].work, 180)
  local refused, rerr = ops.run(
    { ops = { { op = "time_import", area = AREA, doc = doc, calendar = "study" } } },
    { root = root, today = DAY }
  )
  ok(
    not refused or not refused.results[1].ok,
    "an import has no calendar to choose: " .. vim.inspect(rerr)
  )
  eq(H.read(path("STUDY")), study_text)

  -- ── reading study time ──
  local s = call("time_entries", { since = DAY, ["until"] = DAY, calendar = "study" })
  eq(s.calendar, "study")
  eq(#s.items, 5)
  eq(s.items[1].id, "lib.nvim/STUDY/2026-12-07#1")
  eq(s.items[1].day, "lib.nvim/STUDY/2026-12-07")
  eq(s.items[1].area, AREA)
  eq(s.items[2].title, "Rust book")
  eq(s.gaps, {})
  local total = {}
  for _, t in ipairs(s.totals) do
    total[t.type] = t.minutes
  end
  eq(total.online_training, 90)
  for _, t in ipairs(s.time_types) do
    eq(t.counts_as_work, false, t.name .. " is no work time here")
    eq(t.reduces_target, false, t.name .. " lowers no target here")
  end
  eq(#s.time_types, #te.TYPES)
  local work_types = call("time_entries", WINDOW).time_types
  eq(work_types[1].counts_as_work, true, "the types of the work time keep their flags")
  local bad = call("time_entries", { since = DAY, ["until"] = DAY, calendar = "private" })
  eq(bad.code, "invalid_argument")
  -- an area without study time
  eq(#contract.time_entries({
    since = DAY,
    ["until"] = DAY,
    calendar = "study",
    area = "cascade.nvim",
  }, { root = root }).items, 0)

  -- ── set, remove and the way back act on the calendar of the id ──
  local set = run({
    op = "time_set",
    id = "lib.nvim/STUDY/2026-12-07#2",
    patch = { start = "11:00", ["end"] = "11:45" },
  })
  ok(set.ok, vim.inspect(set))
  eq(set.inverse.id, "lib.nvim/STUDY/2026-12-07#3", "the entry moved behind its neighbour")
  has(H.read(path("STUDY")), "- 11:00-11:45 training: Rust book")
  ok(run(set.inverse).ok)
  eq(H.read(path("STUDY")), study_text)
  local gone = run({ op = "time_remove", id = "lib.nvim/STUDY/2026-12-07#2" })
  ok(gone.ok, vim.inspect(gone))
  eq(gone.inverse.id, "lib.nvim/STUDY/2026-12-07")
  local imported = H.read(path("TIME"))
  ok(run(gone.inverse).ok, "the entry is put back into the study time")
  eq(H.read(path("STUDY")), study_text)
  eq(H.read(path("TIME")), imported)
  local clash = run({
    op = "time_add",
    calendar = "work",
    id = "lib.nvim/STUDY/2026-12-07",
    entry = { start = "05:00", ["end"] = "06:00", type = "work" },
  })
  eq(clash.ok, false)
  eq(clash.error.code, "invalid_argument")
  local unknown = run({
    op = "time_add",
    calendar = "private",
    area = AREA,
    date = DAY,
    entry = { start = "05:00", ["end"] = "06:00", type = "work" },
  })
  eq(unknown.ok, false)
  eq(unknown.error.code, "invalid_argument")
  eq(H.read(path("TIME")), imported)
  -- a dry run makes no folder, the last entry takes the file with it
  local dry = run({
    op = "time_add",
    calendar = "study",
    area = "cascade.nvim",
    date = DAY,
    entry = { start = "05:00", ["end"] = "06:00", type = "training" },
  }, true)
  eq(dry.outcome, "would_create")
  eq(vim.fn.isdirectory(root .. "/cascade.nvim/STUDY"), 0)

  -- ids
  eq({ te.parse_id("a/STUDY/2026-12-07#3") }, { "a", "2026-12-07", 3, "study" })
  eq({ te.parse_id("a/2026-12-07#3") }, { "a", "2026-12-07", 3, "work" })
  eq(te.parse_id("a/TIME/2026-12-07"), nil)
  eq(te.parse_id("a/b/STUDY/2026-12-07"), nil)
  eq(te.parse_id("STUDY/2026-12-07") --[[@as string]], "STUDY", "an area may have that name")

  -- ── check reads it like TIME/ ──
  H.write(
    path("STUDY", "2026-12-01"),
    day_text({ "- 9 to 5 training", "- 08:00-09:00 reading {mood=good}" }, "2026-12-01")
  )
  H.write(path("STUDY", "2026-12-02"), day_text({ "- 08:00- training" }, "2026-12-02"))
  local seen = {}
  local findings = assert(check.run({ root = root, areas = { AREA }, today = DAY }))
  for _, f in ipairs(findings.findings or findings) do
    if f.code:match("^time%-") then
      seen[f.code] = f.path
    end
  end
  for _, code in ipairs({
    "time-bad-time",
    "time-unknown-type",
    "time-unknown-attr",
    "time-open-past",
  }) do
    has(seen[code] or "", "/STUDY/2026-12-0", code)
  end

  -- ── the commands ──
  local function tasks(args)
    local out, err = {}, {}
    vim.list_extend(args, { "--vault=" .. root, "--today=" .. DAY })
    local code = cli.run(args, {
      out = function(x)
        out[#out + 1] = x
      end,
      err = function(x)
        err[#err + 1] = x
      end,
    })
    return code, table.concat(out), table.concat(err)
  end
  local out
  local code, _, err = tasks({
    "time",
    "add",
    AREA,
    "2026-12-08",
    "18:00-19:00",
    "training",
    "Go tour",
    "--calendar=study",
  })
  eq(code, 0, err)
  has(H.read(path("STUDY", "2026-12-08")), "- 18:00-19:00 training: Go tour")
  eq(vim.fn.filereadable(path("TIME", "2026-12-08")), 0)
  code, out = tasks({ "time", "list", "--since=2026-12-08", "--calendar=study" })
  eq(code, 0)
  has(out, "lib.nvim/STUDY/2026-12-08#1\t18:00-19:00\ttraining\tGo tour")
  code, out = tasks({ "time", "--since=2026-12-08" })
  eq(code, 0)
  ok(not out:find("Go tour", 1, true), "the list of the work time does not show it")
  code, _, err = tasks({ "time", "set", "lib.nvim/STUDY/2026-12-08#1", "--end=19:30" })
  eq(code, 0, err)
  has(H.read(path("STUDY", "2026-12-08")), "- 18:00-19:30 training: Go tour")
  for _, sub in ipairs({ "stats", "gaps", "set", "remove", "import", "export", "read" }) do
    code, _, err = tasks({ "time", sub, "--calendar=study" })
    eq(code, 2, sub)
    has(err, "does not take --calendar", sub)
  end
  code, _, err = tasks({ "time", "remove", "lib.nvim/STUDY/2026-12-08#1" })
  eq(code, 0, err)
  eq(vim.fn.filereadable(path("STUDY", "2026-12-08")), 0)
end
