-- TESTS/tasks_time_gaps_spec.lua -- the gaps of a day (`time_entries.gaps`, capability `time_gaps`): the stretches
-- between two timed entries that no entry covers, over all areas and types of the date; in `tasks.time_entries`
-- whatever its filters leave out, and as `tasks time gaps`. The cases of the pure part are those of tasks-desktop's
-- `gaps` (timeEntries.test.ts), which this replaces. Every name and time is invented.
-- @scans-data: the folders it lists are the fixture vault in the temp folder

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local api = require("tasks_nvim.api")
  local te = require("tasks_nvim.time_entries")

  local DATE = "2026-10-05"

  ---The gaps of one day of entry lines, as `HH:MM-HH:MM`.
  local function gaps(...)
    local day = te.parse(
      "---\ndate: " .. DATE .. "\n---\n\n" .. table.concat({ ... }, "\n") .. "\n",
      { area = "lib.nvim", date = DATE, path = DATE .. ".md" }
    )
    eq(day.errors, {})
    return vim.tbl_map(function(g)
      eq(g.date, DATE)
      eq(g.minutes, te.minutes_of(g["end"], true) - te.minutes_of(g.start))
      return g.start .. "-" .. g["end"]
    end, te.gaps({ day }))
  end

  eq(
    gaps("- 09:00-10:00 work", "- 11:00-12:00 work", "- 13:00-14:00 work"),
    { "10:00-11:00", "12:00-13:00" },
    "between two entries, none before the first or after the last"
  )
  eq(gaps(), {})
  eq(gaps("- 09:00-10:00 work"), {})
  eq(gaps("- 09:00-10:00 work", "- 10:00-11:00 work"), {}, "touching")
  eq(gaps("- 09:00-11:00 work", "- 10:00-11:40 work"), {}, "overlapping")
  eq(
    gaps("- 13:00-14:00 work", "- 10:00-11:00 work", "- 09:00-12:00 work"),
    { "12:00-13:00" },
    "from the furthest end so far, whatever the order of the lines"
  )
  eq(gaps("- 00:00-01:00 work", "- 01:01-24:00 work"), { "01:00-01:01" }, "a minute is a gap")
  eq(
    gaps("- 09:00-10:00 work", "- 11:00- work", "- 14:00-15:00 work"),
    { "10:00-11:00" },
    "nothing after the beginning of an open entry"
  )
  eq(gaps("- 09:00- work", "- 14:00-15:00 work"), {})
  eq(gaps("- all-day travel", "- 09:00-10:00 work"), {}, "a day-long entry covers no hour")
  eq(
    gaps("- 09:00-10:00 work", "- 10:00-11:00 study_time", "- 12:00-13:00 note"),
    { "11:00-12:00" },
    "every type covers, an unknown one too"
  )

  -- ── the document: two areas are one day, a filter of the items changes no gap ──
  local root = F.vault(H)
  local function write(area, date, ...)
    H.write(
      root .. "/" .. area .. "/TIME/" .. date .. ".md",
      "---\ndate: " .. date .. "\n---\n\n" .. table.concat({ ... }, "\n") .. "\n"
    )
  end
  write("lib.nvim", DATE, "- 08:00-09:00 work: One", "- 12:00-13:00 break: Two")
  write("ALL", DATE, "- 09:30-11:00 meeting: Three")
  write("lib.nvim", "2026-10-06", "- 08:00-09:00 work: Four", "- 09:15-10:00 work: Five")
  local function doc(params)
    params.since, params["until"] = DATE, "2026-10-06"
    local text = api.call("time_entries", { params = params }, { root = root, today = F.TODAY })
    return vim.json.decode(text)
  end
  local all = {
    { date = DATE, start = "09:00", ["end"] = "09:30", minutes = 30 },
    { date = DATE, start = "11:00", ["end"] = "12:00", minutes = 60 },
    { date = "2026-10-06", start = "09:00", ["end"] = "09:15", minutes = 15 },
  }
  eq(doc({}).gaps, all)
  local narrowed = doc({ type = "break" })
  eq(#narrowed.items, 1)
  eq(narrowed.gaps, all, "a hidden type is still time spent")
  eq(doc({ area = "lib.nvim" }).gaps, {
    { date = DATE, start = "09:00", ["end"] = "12:00", minutes = 180 },
    all[3],
  })

  -- ── tasks time gaps ──
  local function run(...)
    local said, warned = {}, {}
    local argv = vim.list_extend({ "time", "gaps" }, { ... })
    local code = require("tasks_nvim.cli").run(
      vim.list_extend(argv, { "--vault=" .. root, "--today=" .. DATE }),
      {
        out = function(t)
          said[#said + 1] = t
        end,
        err = function(t)
          warned[#warned + 1] = t
        end,
      }
    )
    return { code = code, out = table.concat(said), err = table.concat(warned) }
  end
  local r = run()
  eq(r.code, 0, r.err)
  eq(r.out, DATE .. "\t09:00-09:30\t0:30\n" .. DATE .. "\t11:00-12:00\t1:00\n", "today")
  r = run("lib.nvim", "--since=" .. DATE, "--until=2026-10-06")
  eq(r.out, DATE .. "\t09:00-12:00\t3:00\n2026-10-06\t09:00-09:15\t0:15\n")
  r = run("--format=json")
  eq(#vim.json.decode(r.out).gaps, 2)
  r = run("--type=work")
  eq(r.code, 2)
  has(r.err, "does not take --type")
  r = run("no-such-area")
  ok(r.code ~= 0, "an unknown area")
end
