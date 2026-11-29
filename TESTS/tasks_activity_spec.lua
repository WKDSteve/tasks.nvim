-- TESTS/tasks_activity_spec.lua -- `tasks.activity` (capability `activity`): tasks made and finished per day or week,
-- the balance, the effort of both and the lead time, from the files alone; and the command line `tasks activity`.

---@diagnostic disable: need-check-nil
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local activity = require("tasks_nvim.activity")
  local api = require("tasks_nvim.api")
  local cli = require("tasks_nvim.cli")
  local contract = require("tasks_nvim.contract")

  local root = F.vault(H)
  ---@param area string
  ---@param file string  # below `<area>/Backlog/TASKS/`, `YYYY-MM-DD_<slug>` or a name without a day
  ---@param extra table[]
  local function finished(area, file, extra)
    H.write(
      root .. "/" .. area .. "/Backlog/TASKS/" .. file .. ".md",
      F.text(F.meta(file, "done", extra))
    )
  end
  ---@param area string
  ---@param slug string
  ---@param extra table[]
  local function open(area, slug, extra)
    F.task(H, root, area, slug, F.meta(slug, "open", extra))
  end

  -- over the turn of the year: Mon 2025-12-29 .. Sun 2026-01-04 is one week
  finished("lib.nvim", "2025-12-30_a", { { "created", "2025-12-20" }, { "effort", "S" } }) -- lead 10
  finished("lib.nvim", "2025-12-31_b", { { "created", "2025-12-31" }, { "effort", "M" } }) -- lead 0, made that day
  finished("cascade.nvim", "2026-01-01_c", { { "created", "2025-12-29" } }) -- lead 3, no effort
  finished("cascade.nvim", "2026-01-02_d", { { "created", "2025-11-30" }, { "effort", "XS" } }) -- lead 33
  finished("cascade.nvim", "2026-01-02_no-created", {}) -- lead missing
  finished("cascade.nvim", "2026-01-02_made-later", { { "created", "2026-01-05" } }) -- made after done: missing
  -- a Backlog file without a day in its name: in no row, but its `created` still counts as made
  finished("lib.nvim", "undated-file", { { "created", "2025-12-31" } })
  -- open tasks made in the window (one with an effort, one without), one made before it
  open("lib.nvim", "open-new", { { "created", "2026-01-01" }, { "effort", "L" } })
  open("cascade.nvim", "open-bare", { { "created", "2026-01-01" } })
  open("lib.nvim", "open-old", { { "created", "2025-06-01" } })

  ok(vim.tbl_contains(contract.CAPABILITIES, "activity"), "capability activity")

  ---@param params table
  ---@return table doc
  local function ask(params)
    local doc, err = contract.activity(params, { root = root, today = "2026-01-10" })
    assert(doc, vim.inspect(err))
    return doc
  end

  -- ── by day, over the turn of the month and the year ────────────────────────
  local days = ask({ since = "2025-12-29", ["until"] = "2026-01-04" })
  eq(days.kind, "tasks.activity")
  eq(days.by, "day")
  eq(#days.rows, 7, "one row per day")
  eq(days.rows[1].start, "2025-12-29")
  eq(days.rows[3]["end"], "2025-12-31")
  eq(days.rows[4].start, "2026-01-01", "the year turns between two rows")
  local dec31 = days.rows[3]
  eq(dec31.finished, 1)
  eq(dec31.created, 2, "made that day: the finished one and the undated file")
  eq(dec31.balance, -1)
  eq(dec31.ratio, 0.5)
  eq(dec31.lead_days.median, 0, "made and finished on the same day")
  local jan1 = days.rows[4]
  eq(jan1.created, 2, "two open tasks made that day")
  eq(jan1.effort_days_new, require("tasks_nvim.model").effort_days("L"))
  eq(jan1.new_without_effort, 1)
  eq(jan1.finished, 1)
  eq(jan1.done_without_effort, 1)
  eq(jan1.ratio, 0.5)
  local jan2 = days.rows[5]
  eq(jan2.finished, 3)
  eq(jan2.created, 0)
  eq(jan2.ratio, nil, "no quotient when nothing was made")
  eq(jan2.balance, 3)
  eq(jan2.lead_days.count, 1)
  eq(jan2.lead_days.missing, 2, "no created and created after done are missing, not guessed")
  eq(days.rows[7].finished, 0)
  eq(days.rows[7].lead_days.median, nil, "no lead time without a finished task")
  eq(days.undated, 1, "the file without a day in its name")
  -- the sum of the window
  local total = days.total
  eq(total.start, "2025-12-29")
  eq(total["end"], "2026-01-04")
  eq(total.finished, 6)
  eq(total.created, 5, "made in the window, open or finished (b, c, undated file, two open)")
  eq(total.balance, 1)
  eq(total.lead_days.count, 4)
  eq(total.lead_days.missing, 2)
  -- leads 0, 3, 10, 33: the median of an even count is the mean of the middle two, p90 the nearest rank
  eq(total.lead_days.median, 6.5)
  eq(total.lead_days.p90, 33)

  -- ── by week: from Monday, cut to the window ────────────────────────────────
  local weeks = ask({ since = "2025-12-24", ["until"] = "2026-01-06", by = "week" })
  eq(weeks.by, "week")
  eq(#weeks.rows, 3)
  eq(
    { weeks.rows[1].start, weeks.rows[1]["end"] },
    { "2025-12-24", "2025-12-28" },
    "the first week is cut"
  )
  eq(
    { weeks.rows[2].start, weeks.rows[2]["end"] },
    { "2025-12-29", "2026-01-04" },
    "Monday to Sunday"
  )
  eq(
    { weeks.rows[3].start, weeks.rows[3]["end"] },
    { "2026-01-05", "2026-01-06" },
    "the last week is cut"
  )
  eq(weeks.rows[2].finished, 6)
  eq(weeks.rows[2].created, 5)
  eq(weeks.rows[3].created, 1, "made after it was finished: made on its own day all the same")
  eq(activity.week_start("2026-01-04"), "2025-12-29", "a Sunday belongs to the week before")
  eq(activity.week_start("2026-01-05"), "2026-01-05", "a Monday starts its own week")

  -- ── an empty window ───────────────────────────────────────────────────────
  local empty = ask({ since = "2025-07-01", ["until"] = "2025-07-03" })
  eq(#empty.rows, 3)
  eq(empty.total.finished, 0)
  eq(empty.total.created, 0)
  eq(empty.total.balance, 0)
  eq(empty.total.ratio, nil)
  eq(empty.total.lead_days, { count = 0, missing = 0 })

  -- ── an area ───────────────────────────────────────────────────────────────
  local lib = ask({ area = "lib.nvim", since = "2025-12-29", ["until"] = "2026-01-04" })
  eq(lib.area, "lib.nvim")
  eq(lib.total.finished, 2, "only the finished tasks of lib.nvim")
  eq(lib.total.created, 3, "b, the undated file and the open one of lib.nvim")
  eq(lib.undated, 1)

  -- ── the window and the arguments ──────────────────────────────────────────
  local default = ask({})
  eq(default["until"], "2026-01-10", "until is today by default")
  eq(default.since, "2025-10-13", "the 90 days up to it")
  local function refused(params, code)
    local doc, err = contract.activity(params, { root = root, today = "2026-01-10" })
    eq(doc, nil)
    eq(err.code, code, vim.inspect(params))
  end
  refused({ by = "month" }, "invalid_argument")
  refused({ since = "2026-01-02", ["until"] = "2026-01-01" }, "invalid_argument")
  refused({ since = "yesterday" }, "invalid_argument")
  refused({ since = "2020-01-01", ["until"] = "2026-01-01" }, "invalid_argument")
  refused({ area = "nowhere" }, "not_found")

  -- the dispatcher knows the method
  local text, code =
    api.call("activity", '{"params":{"since":"2026-01-01","until":"2026-01-02"}}', { root = root })
  eq(code, nil, text)
  eq(vim.json.decode(text).kind, "tasks.activity")

  -- ── the command line ──────────────────────────────────────────────────────
  ---@param argv string[]
  ---@return { code: integer, out: string, err: string }
  local function run(argv)
    local out, errs = {}, {}
    local c = cli.run(argv, {
      out = function(t)
        out[#out + 1] = t
      end,
      err = function(t)
        errs[#errs + 1] = t
      end,
    })
    return { code = c, out = table.concat(out), err = table.concat(errs) }
  end
  local flags = { "--vault=" .. root, "--today=2026-01-10" }
  local tsv =
    run(vim.list_extend({ "activity", "--since=2026-01-01", "--until=2026-01-02" }, flags))
  eq(tsv.code, 0, tsv.err)
  H.has(tsv.out, "# start\tend\tcreated\tfinished\tbalance\tratio")
  H.has(tsv.out, "2026-01-02\t2026-01-02\t0\t3\t3\t-\t")
  H.has(tsv.out, "total\t2026-01-02\t2\t4\t2\t2\t")
  H.has(tsv.err, "1 finished task(s) without a day in the file name")
  local json =
    run(vim.list_extend({ "activity", "cascade.nvim", "--by=week", "--format=json" }, flags))
  eq(json.code, 0, json.err)
  local doc = vim.json.decode(json.out)
  eq(doc.by, "week")
  eq(doc.area, "cascade.nvim")
  eq(
    run(vim.list_extend({ "activity", "--by=month" }, flags)).code,
    2,
    "a bad step is a bad request"
  )
  eq(run(vim.list_extend({ "activity", "--format=xml" }, flags)).code, 2)
  eq(run(vim.list_extend({ "activity", "a", "b" }, flags)).code, 2)
  eq(run(vim.list_extend({ "activity", "nowhere" }, flags)).code, 1, "an unknown area is not found")
end
