-- TESTS/tasks_finished_fields_spec.lua -- `tasks.finished` carries the other days and the classification of a finished
-- task (capability `finished_dates`: `start`, `due`, `updated`, `remind`, `actor`, `category`, `severity`) and takes a
-- window on the day a task was made (capability `finished_window`: `window = "created"`), so a calendar treats
-- finished tasks like open ones and an overview counts the tasks made in a window whenever they were finished.

---@diagnostic disable: need-check-nil
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local contract = require("tasks_nvim.contract")

  local root = F.vault(H)
  ---@param area string
  ---@param file string  # below `<area>/Backlog/TASKS/`
  ---@param extra? table[]
  local function finished(area, file, extra)
    H.write(
      root .. "/" .. area .. "/Backlog/TASKS/" .. file .. ".md",
      F.text(F.meta(file, "done", extra))
    )
  end
  finished("lib.nvim", "2026-12-02_full", {
    { "created", "2026-11-20" },
    { "start", "2026-11-22" },
    { "due", "2026-11-30" },
    { "updated", "2026-12-02" },
    { "remind", "2026-12-10" },
    { "started", "2026-11-23" },
    { "actor", "cdx" },
    { "category", "[tests, ux]" },
    { "severity", "high" },
  })
  -- a file without any of them: the keys are absent, never empty
  finished("lib.nvim", "2026-12-01_bare", { { "created", "2026-11-05" } })
  -- words that are no day or no value are left out as well
  finished("cascade.nvim", "2026-11-28_bad", {
    { "created", "2026-11-21" },
    { "start", "soon" },
    { "due", "2026-13-45" },
    { "severity", "huge" },
  })
  -- made in November, finished in December: the case the overview missed
  finished("cascade.nvim", "2026-12-03_made-in-november", { { "created", "2026-11-25" } })
  -- no `created`: in no window on the day it was made
  finished("cascade.nvim", "2026-11-26_no-created")

  ok(vim.tbl_contains(contract.CAPABILITIES, "finished_dates"), "capability finished_dates")
  ok(vim.tbl_contains(contract.CAPABILITIES, "finished_window"), "capability finished_window")

  local function ask(params)
    local doc, err =
      contract.finished(vim.tbl_extend("force", { limit = 100 }, params), { root = root })
    assert(doc, vim.inspect(err))
    return doc
  end
  local function by_slug(doc)
    local out = {}
    for _, item in ipairs(doc.items) do
      out[item.slug] = item
    end
    return out
  end

  -- ── finished_dates ──
  local all = by_slug(ask({}))
  local full = all["full"]
  eq(full.start, "2026-11-22")
  eq(full.due, "2026-11-30")
  eq(full.updated, "2026-12-02")
  eq(full.remind, "2026-12-10")
  eq(full.actor, "cdx")
  -- the effective categories in the order an open task's entry has them (`model.categories`)
  local cats = vim.list_slice(full.category, 1)
  table.sort(cats)
  eq(cats, { "tests", "ux" })
  eq(full.severity, "high")
  local bare = all["bare"]
  for _, key in ipairs({ "start", "due", "updated", "remind", "category", "severity" }) do
    eq(bare[key], nil, "a file without " .. key .. " has no key")
  end
  local bad = all["bad"]
  eq(bad.start, nil, "a word that is no day is left out")
  eq(bad.due, nil, "a day that does not exist is left out")
  eq(bad.severity, nil, "a severity that is none is left out")

  -- ── finished_window: since/until on the day it was made ──
  local november = ask({ since = "2026-11-01", ["until"] = "2026-11-30", window = "created" })
  eq(november.total, 4, "the four made in November, whenever they were finished")
  local nov = by_slug(november)
  ok(nov["made-in-november"], "made in November, finished in December")
  ok(nov["full"] and nov["bare"] and nov["bad"], vim.inspect(vim.tbl_keys(nov)))
  eq(nov["no-created"], nil, "no `created`: in no window")
  eq(november.undated, 1, "undated counts the files without a `created`")
  -- the window on the day it was finished is the default and stays as it was
  local done_nov = ask({ since = "2026-11-01", ["until"] = "2026-11-30" })
  eq(done_nov.total, 2, "finished in November: bad and no-created")
  eq(done_nov.total, ask({ since = "2026-11-01", ["until"] = "2026-11-30", window = "done" }).total)
  -- an open side: made since a day
  eq(ask({ since = "2026-11-21", window = "created" }).total, 2, "made on or after 21 November")
  -- without a window it is every finished task, as before
  eq(ask({ window = "created" }).total, 5)

  -- ── finished_window_dates: since/until on another day of the frontmatter ──
  ok(
    vim.tbl_contains(contract.CAPABILITIES, "finished_window_dates"),
    "capability finished_window_dates"
  )
  -- only `full` carries all of them; `bad` has words that are no day for start and due, the others none at all
  local days = {
    start = "2026-11-22",
    due = "2026-11-30",
    updated = "2026-12-02",
    remind = "2026-12-10",
    started = "2026-11-23",
  }
  for field, day in pairs(days) do
    local inside = ask({ since = day, ["until"] = day, window = field })
    eq(inside.total, 1, field .. ": the one task whose " .. field .. " is that day")
    eq(inside.items[1].slug, "full", field)
    eq(inside.undated, 4, field .. ": the files without a day in " .. field .. " are undated")
    eq(
      ask({ ["until"] = "2026-11-01", window = field }).total,
      0,
      field .. ": nothing before the window"
    )
    eq(
      ask({ since = "2026-12-31", window = field }).total,
      0,
      field .. ": nothing after the window"
    )
    -- a window of every day still leaves out the tasks without the field
    eq(
      ask({ since = "2000-01-01", window = field }).total,
      1,
      field .. ": a task without it is in no window"
    )
    -- no window: every finished task, whatever the field
    eq(ask({ window = field }).total, 5, field .. ": without since/until every finished task")
  end
  -- the bounds are days of the field, both included
  eq(
    ask({ since = "2026-11-30", ["until"] = "2026-12-01", window = "due" }).total,
    1,
    "due on the first day"
  )
  eq(
    ask({ since = "2026-11-29", ["until"] = "2026-11-30", window = "due" }).total,
    1,
    "due on the last day"
  )
  eq(
    ask({ since = "2026-12-01", ["until"] = "2026-12-09", window = "due" }).total,
    0,
    "due before the window"
  )
  -- `bad` has `start: soon`: no day, so in no window on start
  eq(by_slug(ask({ since = "2000-01-01", window = "start" }))["bad"], nil, "a word that is no day")

  local _, err = contract.finished({ window = "closed" }, { root = root })
  eq(err.code, "invalid_argument")
  has(err.message, "window")
  has(err.message, "started")
  -- through the dispatcher: the parameter is known
  local text = require("tasks_nvim.api").call(
    "finished",
    { params = { window = "created", since = "2026-11-01" } },
    { root = root }
  )
  eq(vim.json.decode(text).kind, "tasks.finished")
end
