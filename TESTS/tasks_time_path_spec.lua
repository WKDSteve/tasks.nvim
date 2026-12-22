-- TESTS/tasks_time_path_spec.lua -- a calendar entry that names the learning path it was spent on, or a point of it
-- (`path=<area>/<slug>#<key>`): the line, the check sum of older entries, the operations with their way back, the
-- import, the document, the commands and the findings of `check`.
-- @scans-data (what it lists is a fixture vault in a temp folder)

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local check = require("tasks_nvim.check")
  local cli = require("tasks_nvim.cli")
  local contract = require("tasks_nvim.contract")
  local ops = require("tasks_nvim.ops")
  local te = require("tasks_nvim.time_entries")

  local root = F.vault(H)
  local AREA, DAY = "lib.nvim", "2026-12-07"
  local function path(folder, date)
    return root .. "/" .. AREA .. "/" .. folder .. "/" .. (date or DAY) .. ".md"
  end
  local function run(op)
    local res, err = ops.run({ ops = { op } }, { root = root, today = DAY })
    ok(res, vim.inspect(err))
    return res.results[1]
  end

  -- ── the line and its form ──
  local line =
    "- 19:00-20:30 training: Book #rust {source=demo key=k1 sum=abc path=lib.nvim/rust#own}"
  local e = assert(te.parse_line(line))
  eq(e.path, "lib.nvim/rust#own")
  eq(e.extra, nil, "it is no unknown attribute")
  eq(te.entry_line(e), line)
  eq(assert(te.parse_line("- all-day training {path=lib.nvim/rust}")).path, "lib.nvim/rust")
  for _, bad in ipairs({
    "rust",
    "lib.nvim/Rust",
    "lib.nvim/rust#",
    "lib.nvim/rust#Own",
    "lib.nvim/rust#3#4",
    "a/b/c",
    "#own",
  }) do
    local kept = assert(te.parse_line("- 19:00-20:30 training {path=" .. bad .. "}"), bad)
    eq(kept.path, nil, bad)
    eq(kept.extra, { "path=" .. bad }, "kept as it is")
    ok(not te.is_path_ref(bad), bad)
  end
  local twice = assert(te.parse_line("- 19:00-20:30 training {path=a/b path=a/c}"))
  eq({ twice.path, twice.extra }, { "a/b", { "path=a/c" } }, "one path, the second is kept")
  for _, bad in ipairs({ "x}y/rust#own", "x y/rust", "", 7, true, {} }) do
    local entry = { start = "09:00", ["end"] = "10:00", type = "training", path = bad }
    local r, err = te.validate(entry)
    eq(r, nil, vim.inspect(bad))
    has(err, "path must be a learning path")
  end

  -- ── the check sums written before entries could name a path (values of the engine at 8e4b89c) ──
  local plain =
    { start = "09:00", ["end"] = "10:15", type = "work", title = "Case", tags = { "x" } }
  eq(te.sum_of(plain), "266e22f72f90")
  local noted = vim.tbl_extend("force", plain, { note = "a\nb", all_day = false })
  eq(te.sum_of(noted), "64370257dec5")
  local pathed = vim.tbl_extend("force", plain, { path = "lib.nvim/rust" })
  ok(te.sum_of(pathed) ~= te.sum_of(plain), "a path is a part of what the entry says")
  ok(
    te.sum_of(pathed) ~= te.sum_of(vim.tbl_extend("force", plain, { note = "path=lib.nvim/rust" })),
    "no note reads like a path"
  )
  -- an old day file reads and renders as it did
  local old = "---\ndate: 2026-12-01\nupdated: 2026-12-01\n---\n\n"
    .. "- 09:00-10:15 work: Case #x {source=demo key=k1 sum=266e22f72f90}\n"
  local day = te.parse(old, { path = "x", area = AREA, date = "2026-12-01" })
  ok(day.valid)
  eq(day.entries[1].edited, false)
  eq(te.render(day, "2026-12-01"), old)

  -- ── the operations, in both calendars ──
  for calendar, folder in pairs({ work = "TIME", study = "STUDY" }) do
    local a = run({
      op = "time_add",
      calendar = calendar,
      area = AREA,
      date = DAY,
      entry = {
        start = "19:00",
        ["end"] = "20:00",
        type = "training",
        title = "Book",
        path = "lib.nvim/rust#own",
      },
    })
    ok(a.ok, vim.inspect(a))
    has(H.read(path(folder)), "- 19:00-20:00 training: Book {path=lib.nvim/rust#own}")
    local doc = contract.time_entries(
      { since = DAY, ["until"] = DAY, calendar = calendar },
      { root = root, today = DAY }
    )
    eq(doc.items[1].path, "lib.nvim/rust#own")
    -- another path, and back; none, and back; a change of something else keeps it
    for _, patch in ipairs({ { path = "lib.nvim/rust" }, { path = vim.NIL }, { title = "Else" } }) do
      local before = H.read(path(folder))
      local s = run({ op = "time_set", id = a.id, patch = patch })
      ok(s.ok, vim.inspect(s))
      local text = H.read(path(folder))
      ok(text ~= before)
      eq(text:find("rust#own", 1, true) ~= nil, patch.title ~= nil, vim.inspect(patch))
      ok(run(s.inverse).ok)
      eq(H.read(path(folder)), before, "the way back")
    end
    local before = H.read(path(folder))
    local gone = run({ op = "time_remove", id = a.id })
    ok(run(gone.inverse).ok, "a removed entry comes back with its path")
    eq(H.read(path(folder)), before)
    local bad = run({ op = "time_set", id = a.id, patch = { path = "no path" } })
    eq(bad.error.code, "invalid_argument")
    eq(H.read(path(folder)), before)
  end

  -- ── an import leaves the entry a path was given to, and the path with it ──
  local doc = {
    schema = "time-blocks/1",
    source = "demo",
    entries = {
      { date = "2026-12-03", start = "09:00", ["end"] = "10:00", type = "training", key = "k1" },
    },
  }
  ok(run({ op = "time_import", area = AREA, doc = doc }).ok)
  local linked = run({
    op = "time_set",
    id = AREA .. "/2026-12-03#1",
    patch = { path = "lib.nvim/rust" },
  })
  ok(linked.ok, vim.inspect(linked))
  local kept = H.read(path("TIME", "2026-12-03"))
  doc.entries[1]["end"] = "11:00"
  local again = run({ op = "time_import", area = AREA, doc = doc })
  eq(again.report.kept, 1)
  eq(H.read(path("TIME", "2026-12-03")), kept)

  -- the calendar export never names it
  local ics = contract.time_export_ics(
    { from = DAY, to = DAY },
    { root = root, today = DAY, ics_salt = "s" }
  )
  eq(ics.count, 1)
  ok(not ics.text:find("rust", 1, true))

  -- ── check: what does not exist is a finding, the day stays readable ──
  H.write(
    root .. "/" .. AREA .. "/ROADMAP/paths/rust.md",
    "---\ntitle: Rust\nstatus: doing\nareas: [lib.nvim]\n---\n\n## Lernpunkte\n\n- [ ] Ownership {#own}\n- [ ] Traits\n"
  )
  H.write(
    root .. "/" .. AREA .. "/Backlog/FEATURES/2026-11-01_go.md",
    "---\ntitle: Go\nstatus: done\nclosed_kind: path\n---\n\n## Lernpunkte\n\n- [x] Tour {#tour}\n"
  )
  local lines = {
    "- 08:00-09:00 training {path=lib.nvim/rust}",
    "- 09:00-10:00 training {path=lib.nvim/rust#own}",
    "- 10:00-11:00 training {path=lib.nvim/go#tour}",
    "- 11:00-12:00 training {path=lib.nvim/rust#gone}",
    "- 12:00-13:00 training {path=lib.nvim/nowhere}",
    "- 13:00-14:00 training {path=Rust}",
  }
  local text = "---\ndate: 2026-12-02\n---\n\n" .. table.concat(lines, "\n") .. "\n"
  H.write(path("TIME", "2026-12-02"), text)
  H.write(path("STUDY", "2026-12-02"), text)
  local found = { TIME = {}, STUDY = {} }
  for _, f in ipairs(assert(check.run({ root = root, areas = { AREA }, today = DAY })).findings) do
    if f.code:match("^time%-") then
      local folder = f.path:match("/(%u+)/2026%-12%-02%.md$")
      ok(folder, f.path .. ": " .. f.message)
      table.insert(found[folder], f.code .. " " .. (f.message:match("^line %d+") or ""))
      eq(f.severity, "warning")
    end
  end
  for folder, list in pairs(found) do
    table.sort(list)
    eq(list, {
      "time-path-dangling line 8",
      "time-path-dangling line 9",
      "time-unknown-attr line 10",
    }, folder)
  end
  local stats = contract.time_stats(
    { since = "2026-12-02", ["until"] = "2026-12-02" },
    { root = root, today = DAY }
  )
  eq(stats.days[1].work, 360, "every entry counts as before")
  eq(stats.problems, {})

  -- ── the commands ──
  local function tasks(...)
    local out, err = {}, {}
    local args = vim.list_extend({ "time" }, { ... })
    local code = cli.run(vim.list_extend(args, { "--vault=" .. root, "--today=" .. DAY }), {
      out = function(x)
        out[#out + 1] = x
      end,
      err = function(x)
        err[#err + 1] = x
      end,
    })
    return code, table.concat(out), table.concat(err)
  end
  local code, _, err = tasks(
    "add",
    AREA,
    "2026-12-08",
    "18:00-19:00",
    "training",
    "--calendar=study",
    "--path=lib.nvim/rust#own"
  )
  eq(code, 0, err)
  local out
  code, out = tasks("list", "--since=2026-12-08", "--calendar=study")
  eq(code, 0)
  has(out, "lib.nvim/STUDY/2026-12-08#1\t18:00-19:00\ttraining\t\t\tlib.nvim/rust#own")
  code, _, err = tasks("set", "lib.nvim/STUDY/2026-12-08#1", "--path=")
  eq(code, 0, err)
  has(H.read(path("STUDY", "2026-12-08")), "- 18:00-19:00 training\n")
  code, _, err = tasks("set", "lib.nvim/STUDY/2026-12-08#1", "--path=nope")
  eq(code, 2)
  has(err, "path must be a learning path")
  code, _, err = tasks("list", "--path=lib.nvim/rust")
  eq(code, 2, "list does not filter by it")
  has(err, "--path belongs to")
end
