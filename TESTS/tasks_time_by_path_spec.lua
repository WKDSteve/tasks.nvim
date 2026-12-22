-- TESTS/tasks_time_by_path_spec.lua -- the recorded time per learning path (`tasks_nvim.time_by_path`, the document
-- `tasks.time_by_path`, `tasks time paths`): work and private study time apart and as a sum, per path and per point;
-- what happens to overlapping, open and day-long entries, to the borders of the window, and to a point or path that is
-- gone. The figures of the work time (`time_stats`) see nothing of it.
-- @scans-data (what it lists is a fixture vault in a temp folder)

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local api = require("tasks_nvim.api")
  local cli = require("tasks_nvim.cli")
  local tbp = require("tasks_nvim.time_by_path")

  local root = F.vault(H)
  local TODAY = "2026-12-07"
  local function write(folder, date, lines, area)
    H.write(
      ("%s/%s/%s/%s.md"):format(root, area or "lib.nvim", folder, date),
      "---\ndate: " .. date .. "\n---\n\n" .. table.concat(lines, "\n") .. "\n"
    )
  end
  local function call(method, params, time)
    local text = api.call(
      method,
      { params = params },
      { root = root, today = TODAY, time = time or "12:00" }
    )
    return vim.json.decode(text), text
  end
  local function by_path(since, until_, more, time)
    local params =
      vim.tbl_extend("force", { since = since, ["until"] = until_ or since }, more or {})
    local doc, text = call("time_by_path", params, time)
    eq(doc.kind, "tasks.time_by_path", text)
    return doc, text
  end
  ---The minutes of a row: work, study, total, overlap.
  local function mins(r)
    return { r.work.minutes, r.study.minutes, r.total.minutes, r.overlap }
  end
  local function names(rows, k)
    return vim.tbl_map(function(r)
      return r[k] or "-"
    end, rows)
  end

  H.write(
    root .. "/lib.nvim/ROADMAP/paths/rust.md",
    "---\ntitle: Rust\nstatus: doing\nareas: [lib.nvim]\n---\n\n## Lernpunkte\n\n- [ ] Ownership {#own} {done_h=9}\n- [ ] Traits {#traits}\n"
  )
  H.write(
    root .. "/lib.nvim/Backlog/FEATURES/2026-11-01_go.md",
    "---\ntitle: Go\nstatus: done\nclosed_kind: path\n---\n\n## Lernpunkte\n\n- [x] Tour {#tour}\n"
  )

  -- ── nothing recorded: a document all the same, its lists are lists ──
  local none, none_text = by_path("2026-11-01")
  eq(mins(none.totals), { 0, 0, 0, 0 })
  has(none_text, '"paths":[]')

  -- ── both calendars, per path and per point; what is gone keeps its time ──
  write("TIME", "2026-12-01", {
    "- 08:00-09:00 training: Course {path=lib.nvim/rust#own}",
    "- 09:00-09:30 training {path=lib.nvim/rust}",
    "- 09:30-09:40 training {path=lib.nvim/rust#gone}",
    "- 10:00-12:00 work: No path",
    "- 13:00-13:25 training {path=lib.nvim/go#tour}",
    "- 14:00-14:05 training {path=lib.nvim/nowhere#x}",
  })
  write("STUDY", "2026-12-01", {
    "- 19:00-20:30 online_training {path=lib.nvim/rust#traits}",
    "- 20:30-21:00 work: the type does not make it work time {path=lib.nvim/rust#own}",
    "- 21:00-22:00 training: No path",
  })
  local d = by_path("2026-12-01")
  eq(names(d.paths, "id"), { "lib.nvim/rust", "lib.nvim/go", "lib.nvim/nowhere" })
  eq(names(d.paths, "state"), { "open", "done", "missing" })
  eq(names(d.paths, "title"), { "Rust", "Go", "-" })
  local rust = d.paths[1]
  eq(mins(rust), { 100, 120, 220, 0 })
  eq({ rust.work.count, rust.study.count, rust.total.count }, { 3, 2, 5 })
  eq(
    names(rust.points, "key"),
    { "own", "traits", "gone", "-" },
    "the time without a point is last"
  )
  eq(names(rust.points, "label"), { "Ownership", "Traits", "-", "-" })
  eq(names(rust.points, "missing"), { "-", "-", true, "-" })
  eq(vim.tbl_map(mins, rust.points), {
    { 60, 30, 90, 0 },
    { 0, 90, 90, 0 },
    { 10, 0, 10, 0 },
    { 30, 0, 30, 0 },
  })
  -- of a path that is finished or gone nothing is said about the point
  eq(d.paths[2].points[1].key, "tour")
  eq(d.paths[2].points[1].missing, nil)
  eq(d.paths[3].points[1].key, "x")
  eq(d.paths[3].points[1].missing, nil)
  eq(mins(d.totals), { 130, 120, 250, 0 }, "entries without a path are not in it")
  -- the work time is what it was: the study time and the path change nothing
  eq(call("time_stats", { since = "2026-12-01", ["until"] = "2026-12-01" }).days[1].work, 250)

  -- ── the same minutes in both calendars: in the sum twice, and named ──
  write("TIME", "2026-12-02", {
    "- 09:00-10:00 training {path=lib.nvim/rust#own}",
    "- 11:00-12:00 training {path=lib.nvim/rust#own}",
  })
  write("STUDY", "2026-12-02", {
    "- 09:45-10:30 training {path=lib.nvim/rust#own}",
    "- 11:50-12:00 training {path=lib.nvim/rust#traits}",
    "- 11:00-11:05 training {path=lib.nvim/go}",
  })
  d = by_path("2026-12-02")
  eq(mins(d.paths[1]), { 120, 55, 175, 25 })
  eq(mins(d.paths[1].points[1]), { 120, 45, 165, 15 })
  eq(mins(d.paths[1].points[2]), { 0, 10, 10, 0 }, "another point at the same time: the path's")
  eq(mins(d.paths[2]), { 0, 5, 5, 0 }, "another path at the same time: the total's")
  eq(mins(d.totals), { 120, 60, 180, 30 })
  -- the same hours on different days are no overlap
  write("STUDY", "2026-12-03", { "- 09:00-10:00 training {path=lib.nvim/rust#own}" })
  eq(by_path("2026-12-02", "2026-12-03").paths[1].overlap, 25)

  -- ── inside one calendar no minute counts twice, as in `time_stats`: an entry without a path takes its minutes too ──
  write("TIME", "2026-12-04", {
    "- 09:00-10:00 work: Hand-made",
    "- 09:30-11:00 training {source=demo key=k1 path=lib.nvim/rust}",
  })
  write("STUDY", "2026-12-04", { "- 10:00-10:30 training {path=lib.nvim/rust}" })
  d = by_path("2026-12-04")
  eq(mins(d.paths[1]), { 60, 30, 90, 30 }, "the study time takes nothing from the import")

  -- ── open, open beginning, day-long; the borders of the window and of the day ──
  write("TIME", "2026-12-06", {
    "- 22:00- training {path=lib.nvim/rust}",
    "- 23:00-24:00 training {path=lib.nvim/rust#own}",
  })
  write("STUDY", TODAY, {
    "- all-day training {path=lib.nvim/rust}",
    "- -08:00 training {path=lib.nvim/rust#traits}",
    "- 11:00- training {path=lib.nvim/rust#own}",
  })
  write("TIME", TODAY, { "- 11:30- training {path=lib.nvim/rust#own}" })
  d = by_path(TODAY)
  rust = d.paths[1]
  eq(mins(rust), { 30, 60, 90, 30 }, "both up to now")
  eq(rust.study.days, 1, "a day-long entry is a day, no minutes")
  eq({ rust.work.open, rust.study.open, rust.total.open }, { true, true, true })
  eq({ rust.work.open_start, rust.study.open_start, rust.total.open_start }, { nil, true, true })
  eq(names(rust.points, "key"), { "own", "traits", "-" })
  eq(rust.points[2].total, { minutes = 0, days = 0, count = 1, open_start = true })
  local later = by_path(TODAY, nil, nil, "12:10")
  eq(mins(later.paths[1]), { 40, 70, 110, 40 })
  ok(later.rev ~= d.rev, "the revision goes with the clock")
  eq(by_path(TODAY).rev, d.rev)
  -- the day before is outside; inside, its forgotten open entry counts nothing and says nothing
  d = by_path("2026-12-06")
  eq(mins(d.paths[1]), { 60, 0, 60, 0 })
  eq(d.paths[1].work, { minutes = 60, days = 0, count = 2 })

  -- ── what is said of the paths is in the revision ──
  local before = by_path("2026-12-01").rev
  local rust_file = root .. "/lib.nvim/ROADMAP/paths/rust.md"
  H.write(rust_file, (H.read(rust_file):gsub("{#traits}", "{#generics}")))
  d = by_path("2026-12-01")
  ok(d.rev ~= before)
  eq(d.paths[1].points[2].missing, true)

  -- ── the area is that of the day files ──
  write("STUDY", "2026-12-01", { "- 07:00-07:15 training {path=lib.nvim/rust}" }, "cascade.nvim")
  eq(mins(by_path("2026-12-01").totals), { 130, 135, 265, 0 })
  eq(mins(by_path("2026-12-01", nil, { area = "lib.nvim" }).totals), { 130, 120, 250, 0 })
  d = by_path("2026-12-01", nil, { area = "cascade.nvim" })
  eq(d.paths[1].id, "lib.nvim/rust")
  eq(mins(d.totals), { 0, 15, 15, 0 })

  -- ── a broken line is named, in either calendar, and the rest counts ──
  for _, folder in ipairs({ "TIME", "STUDY" }) do
    write(folder, "2026-11-20", { "- nonsense", "- 09:00-10:00 training {path=lib.nvim/rust}" })
  end
  d = by_path("2026-11-20")
  eq(names(d.problems, "id"), { "lib.nvim/2026-11-20", "lib.nvim/STUDY/2026-11-20" })
  eq(mins(d.totals), { 60, 60, 120, 60 })

  -- ── refused ──
  for _, params in ipairs({
    { since = "2026-12-02", ["until"] = "2026-12-01" },
    { since = "2026-13-01", ["until"] = "2026-12-01" },
    { since = "2025-01-01", ["until"] = "2026-12-01" },
    { since = "2026-12-01" },
    { since = "2026-12-01", ["until"] = "2026-12-01", calendar = "study" },
  }) do
    eq(call("time_by_path", params).code, "invalid_argument", vim.inspect(params))
  end
  eq(call("time_by_path", { since = TODAY, ["until"] = TODAY, area = "no.area" }).code, "not_found")

  -- ── the limits: the least time goes, the sums stay ──
  local te = require("tasks_nvim.time_entries")
  local entries = {}
  for i = 1, tbp.MAX_ROWS + 1 do
    entries[i] = assert(te.parse_line(("- 09:00-09:01 note {path=a/b#k%d}"):format(i)))
    entries[i].n = i
  end
  entries[#entries + 1] = assert(te.parse_line("- 10:00-10:01 note {path=a/b}"))
  entries[#entries].n = #entries
  local many = tbp.build({
    work = { { date = TODAY, area = "a", entries = entries } },
    study = {},
  }, TODAY, TODAY)
  eq(many.paths[1].points_truncated, true)
  eq(#many.paths[1].points, tbp.MAX_ROWS + 1)
  eq(many.paths[1].points[tbp.MAX_ROWS + 1].key, nil, "the time without a point is never left out")
  eq(many.paths[1].total.minutes, tbp.MAX_ROWS + 2)
  for i, e in ipairs(entries) do
    e.path = "a/p" .. i
  end
  many = tbp.build({
    work = {},
    study = { { date = TODAY, area = "a", entries = entries } },
  }, TODAY, TODAY)
  eq({ #many.paths, many.truncated }, { tbp.MAX_ROWS, true })
  eq(many.totals.study.minutes, tbp.MAX_ROWS + 2)

  -- ── tasks time paths ──
  local function tasks(...)
    local out, err = {}, {}
    local args = vim.list_extend({ "time", "paths" }, { ... })
    local code = cli.run(vim.list_extend(args, { "--vault=" .. root, "--today=" .. TODAY }), {
      out = function(x)
        out[#out + 1] = x
      end,
      err = function(x)
        err[#err + 1] = x
      end,
    })
    return code, table.concat(out), table.concat(err)
  end
  local _
  local code, out, err = tasks("--since=2026-12-01", "--until=2026-12-02", "--area=lib.nvim")
  eq(code, 0, err)
  has(out, "path\tlib.nvim/rust\twork 3:40\tstudy 2:55\ttotal 6:35 (overlap 0:25)\tRust\n")
  has(
    out,
    "point\tlib.nvim/rust#own\twork 3:00\tstudy 1:15\ttotal 4:15 (overlap 0:15)\tOwnership\n"
  )
  has(out, "point\tlib.nvim/rust#gone\twork 0:10\tstudy 0:00\ttotal 0:10\t(missing)\n")
  has(out, "point\tlib.nvim/rust\twork 0:30\tstudy 0:00\ttotal 0:30\t(no point)\n")
  has(out, "path\tlib.nvim/nowhere\twork 0:05\tstudy 0:00\ttotal 0:05\t(missing)\n")
  has(out, "total\t\twork 4:10\tstudy 3:00\ttotal 7:10 (overlap 0:30)\t\n")
  -- a path with time at no point has no point line
  code, out = tasks("--since=2026-12-04", "--until=2026-12-04")
  eq(code, 0)
  ok(not out:find("point\t", 1, true), out)
  -- this month to today without a window; a day-long entry is told apart
  code, out = tasks("--format=json")
  eq(code, 0)
  local doc = vim.json.decode(out)
  eq({ doc.since, doc["until"] }, { "2026-12-01", TODAY })
  _, out = tasks("--since=" .. TODAY)
  has(out, "+1d")
  code, _, err = tasks("--since=2026-11-20", "--until=2026-11-20")
  eq(code, 0)
  has(err, "warn: lib.nvim/STUDY/2026-11-20.md: line")
  for _, opt in ipairs({ "--calendar=study", "--type=work", "--by=day", "--path=lib.nvim/rust" }) do
    code, _, err = tasks(opt)
    eq(code, 2, opt)
    has(err, opt:match("^%-%-%a+"))
  end
  eq((tasks("--since=nope")), 2)
end
