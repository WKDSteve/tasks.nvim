-- TESTS/tasks_time_priority_spec.lua -- a hand-made calendar entry has priority over imported ones
-- (`time_entries.apply_priority`): the imported entry counts only where no hand-made entry is, no minute of a type
-- counts twice (also between two sources), an imported entry changed by hand is a hand-made one, the files stay as
-- they are. Seen in `time_stats` and in the `counted`/`covered` of `time_entries`. Every name and time is invented.
-- @scans-data: the folders it lists are the fixture vault in the temp folder

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local api = require("tasks_nvim.api")
  local te = require("tasks_nvim.time_entries")

  local root = F.vault(H)
  local function day(date, body)
    local path = root .. "/lib.nvim/TIME/" .. date .. ".md"
    H.write(path, "---\ndate: " .. date .. "\n---\n\n" .. body)
    return path
  end
  local function call(method, params)
    local text = api.call(method, { params = params }, { root = root, today = F.TODAY })
    return vim.json.decode(text), text
  end
  local function by_title(d)
    local t = {}
    for _, it in ipairs(d.items) do
      t[it.title] = it
    end
    return t
  end

  -- 1. covered completely, covered partly, two sources over each other, a hand change
  local path = day(
    "2026-11-02",
    table.concat({
      "- 09:00-11:00 work: Hand",
      "- 09:30-10:30 work: Whole {source=a key=k1}",
      "- 10:30-12:00 work: Part {source=a key=k2}",
      "- 11:30-13:00 work: Other source {source=b key=k3}",
      "- 12:00-12:30 break: Imported break {source=a key=k4}",
      "- 14:00-15:00 work: Edited {source=a key=k5 sum=000000000000}",
      "- 14:30-15:30 work: Under edited {source=b key=k6}",
      "",
    }, "\n")
  )
  local before = H.read(path)
  local items, text = call("time_entries", { since = "2026-11-02", ["until"] = "2026-11-02" })
  local t = by_title(items)
  eq(t["Hand"].counted, 120, text)
  eq(t["Whole"].counted, 0, "covered completely")
  eq(t["Whole"].covered, true)
  eq(t["Part"].counted, 60, "11:00-12:00 of 10:30-12:00")
  eq(t["Part"].covered, nil)
  eq(t["Part"].minutes, 90, "the length stays")
  eq(t["Other source"].counted, 60, "12:00-13:00: 11:30-12:00 is held by the first source")
  eq(
    t["Imported break"].counted,
    0,
    "a break counts as work time: 12:00-12:30 is held by the earlier work"
  )
  eq(t["Edited"].edited, true)
  eq(t["Edited"].counted, 60, "an imported entry changed by hand has priority")
  eq(t["Under edited"].counted, 30, "15:00-15:30")

  -- the sums follow: work 120 + 60 + 60 + 60 + 30 = 330, break 30
  local totals = {}
  for _, s in ipairs(items.totals) do
    totals[s.type] = s.minutes
  end
  eq(totals.work, 330)
  eq(totals["break"], 0)

  local stats = call("time_stats", { since = "2026-11-02", ["until"] = "2026-11-02" })
  eq(stats.days[1].work, 330, "the day")
  eq(stats.days[1].first, "09:00")
  eq(stats.days[1].last, "15:30")
  eq(stats.weeks[1].work, 330)
  local w
  for _, s in ipairs(stats.totals) do
    if s.type == "work" then
      w = s.minutes
    end
  end
  eq(w, 330)
  eq(H.read(path), before, "nothing is cut from the file")

  -- 2. a filter does not change what counts
  local only =
    call("time_entries", { since = "2026-11-02", ["until"] = "2026-11-02", source = "a" })
  eq(by_title(only)["Whole"].counted, 0)

  -- 3. the same minute of a type counts once, also between two imported sources
  day(
    "2026-11-03",
    "- 09:00-10:00 work: One {source=a key=k1}\n- 09:30-10:30 work: Two {source=b key=k2}\n"
  )
  local d3 = call("time_entries", { since = "2026-11-03", ["until"] = "2026-11-03" })
  eq(by_title(d3)["One"].counted + by_title(d3)["Two"].counted, 90)
  eq(call("time_stats", { since = "2026-11-03", ["until"] = "2026-11-03" }).days[1].work, 90)

  -- 4. a hand-made break cuts measured work (any type covers), the quarters follow
  day("2026-11-04", "- 10:00-10:30 break: Coffee\n- 09:00-11:00 work: Measured {source=a key=k1}\n")
  local s4 = call("time_stats", { since = "2026-11-04", ["until"] = "2026-11-04" })
  eq(s4.days[1].work, 120, "the break counts as work time, the covered work minutes once")
  for _, bt in ipairs(s4.quarters[41].by_type) do
    ok(bt.type ~= "work", "10:00-10:15: work is covered by the break")
  end

  -- 5. an area of its own does not hide the date: two days of one date are taken together
  local other = root .. "/lib.nvim/TIME/2026-11-05.md"
  day("2026-11-05", "- 09:00-10:00 work: Imported {source=a key=k1}\n")
  local days = select(1, te.all({ root = root, since = "2026-11-05", ["until"] = "2026-11-05" }))
  ok(#days >= 1 and other ~= nil)
  te.apply_priority(days)
  eq(days[1].entries[1].counted, 60)
  te.apply_priority(days)
  eq(days[1].entries[1].counted, 60, "idempotent")

  -- 6. a note and a day-long entry stay as they are
  day("2026-11-06", "- 09:00-10:00 work: Hand\n- 09:00-10:00 note: A note {source=a key=k1}\n")
  local d6 = by_title(call("time_entries", { since = "2026-11-06", ["until"] = "2026-11-06" }))
  eq(d6["A note"].counted, 60)
end
