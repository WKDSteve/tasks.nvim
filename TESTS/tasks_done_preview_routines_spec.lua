-- TESTS/tasks_done_preview_routines_spec.lua -- `done_preview` names the routines the finish starts (`starts_routines`,
-- capability `done_preview_routines`): every open routine whose `repeat_after` waits for the task, a point of it or the
-- learning point it was promoted from, and that has no round yet - what `done` then reports as `routines_started`.
-- @scans-data: the spec lists its fixture vault in the temp folder only

---@diagnostic disable: need-check-nil
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local api = require("tasks_nvim.api")
  local contract = require("tasks_nvim.contract")
  local done_flow = require("tasks_nvim.done_flow")
  local mutate = require("tasks_nvim.mutate")
  local routine_after = require("tasks_nvim.routine_after")

  ok(
    vim.tbl_contains(contract.CAPABILITIES, "done_preview_routines"),
    "capability done_preview_routines"
  )

  local root = F.vault(H)
  local A = "lib.nvim"
  local TODAY = "2026-11-10"
  local o = { root = root, today = TODAY, index = false }
  local function with(extra)
    return vim.tbl_extend("force", o, extra)
  end
  local function preview(id)
    local doc = vim.json.decode(
      (
        api.call(
          "done_preview",
          vim.json.encode({ params = { id = id } }),
          { root = root, today = TODAY }
        )
      )
    )
    eq(doc.kind, "tasks.donepreview", vim.inspect(doc))
    return doc
  end

  local trigger = assert(mutate.new(A, with({ title = "Selbstcheck" })))
  local plain = assert(mutate.new(A, with({ title = "Nothing waits for me" })))

  -- nothing waits: the list is there and empty
  eq(preview(plain.id).starts_routines, {}, "no routine waits: an empty list")
  eq(assert(done_flow.preview(plain.id, o)).starts_routines, {})

  local function routine(title, extra)
    return assert(
      mutate.new(
        A,
        with(vim.tbl_extend("force", { title = title, repeat_every = "1w,4w,12w" }, extra))
      )
    )
  end
  local second = routine("Zweite Runde", { repeat_after = trigger.id })
  local first = routine("Erste Runde", { repeat_after = trigger.id })
  local on_point = routine("Nach einem Punkt", { repeat_after = trigger.id .. "#k" })
  routine("Schon gestartet", { repeat_after = trigger.id, due = "2026-11-17" })
  routine("Wartet auf anderes", { repeat_after = plain.id .. "-not" })

  local expected = {
    { id = first.id, after = trigger.id },
    { id = on_point.id, after = trigger.id .. "#k" },
    { id = second.id, after = trigger.id },
  }
  table.sort(expected, function(a, b)
    return a.id < b.id
  end)
  local doc = preview(trigger.id)
  eq(
    doc.starts_routines,
    expected,
    "the waiting routines, sorted by id; a started one and another's are not named"
  )
  eq(
    routine_after.waiting({ root = root, ids = { trigger.id } }),
    expected,
    "routine_after.waiting is what the preview names"
  )
  eq(routine_after.waiting({ root = root }), {}, "nothing asked for: nothing named")

  -- the preview reads the open tasks once: `waiting` gets the list of the chain's pass, no second scan of the vault
  local scan = require("tasks_nvim.scan")
  local real_open_tasks, second_scans = scan.open_tasks, 0
  scan.open_tasks = function(...)
    second_scans = second_scans + 1
    return real_open_tasks(...)
  end
  local ok_pv, pv = pcall(done_flow.preview, trigger.id, o)
  scan.open_tasks = real_open_tasks
  ok(ok_pv, tostring(pv))
  eq(pv.starts_routines, expected, "the same routines from the list of the chain's pass")
  eq(second_scans, 0, "done_preview does not scan the open tasks a second time")

  -- the learning point the task was promoted from: a routine waiting for exactly that point is named
  local promoted = assert(mutate.new(A, with({ title = "Aus einem Punkt" })))
  local text = H.read(promoted.path)
  H.write(promoted.path, (text:gsub("\nstatus:", "\npoint: " .. A .. "/some-path#pt\nstatus:", 1)))
  local on_origin = routine("Nach dem Ursprung", { repeat_after = A .. "/some-path#pt" })
  routine("Nach einem anderen Punkt", { repeat_after = A .. "/some-path#other" })
  eq(
    preview(promoted.id).starts_routines,
    { { id = on_origin.id, after = A .. "/some-path#pt" } },
    "the routine waiting for the point the task came from"
  )

  -- what the preview names is what the finish starts (the one on the point of the task needs that point: not here)
  local flow = assert(done_flow.run(trigger.id, with({ date = TODAY, pick_next = false })))
  local started = {}
  for _, r in ipairs(flow.routines_started) do
    started[#started + 1] = r.id
  end
  table.sort(started)
  local named = {}
  for _, r in ipairs(expected) do
    if r.after == trigger.id then
      named[#named + 1] = r.id
    end
  end
  table.sort(named)
  eq(started, named, "done starts the routines the preview named for the task")
end
