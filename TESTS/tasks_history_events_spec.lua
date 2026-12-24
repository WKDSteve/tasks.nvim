-- TESTS/tasks_history_events_spec.lua -- `events` of `tasks.history`: the days a plan, a project or a stage of a plan
-- was reached, from the dates in the names of the Backlog files and never from a file time.
-- @scans-data

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok = H.eq, H.ok
  local api = require("tasks_nvim.api")

  local root = H.tmpdir()
  local function file(path, lines)
    H.write(root .. "/" .. path, "---\n" .. table.concat(lines, "\n") .. "\n---\n\nText.\n")
  end
  local function finished(area, day, slug, extra)
    local lines = { "title: " .. slug, "status: done", "created: 2026-01-01", "updated: " .. day }
    vim.list_extend(lines, extra)
    file(("%s/Backlog/TASKS/%s_%s.md"):format(area, day, slug), lines)
  end
  local function open(area, slug, extra)
    local lines =
      { "title: " .. slug, "status: open", "created: 2026-01-01", "updated: 2026-01-01" }
    vim.list_extend(lines, extra)
    file(("%s/ROADMAP/tasks/%s.md"):format(area, slug), lines)
  end

  file("app/ROADMAP/plans/build.md", {
    "title: Build",
    "status: doing",
    "project: app/big",
    "phase_order: [first, second]",
    "created: 2026-01-01",
    "updated: 2026-01-01",
  })
  -- the order they were finished in is known: first stage on the 3rd (its later task), the plan on the 5th
  finished("app", "2026-03-03", "b", { "plan: app/build", "phase: first" })
  finished("app", "2026-03-02", "a", { "plan: app/build", "phase: first" })
  finished("app", "2026-03-04", "c", { "plan: app/build", "phase: second" })
  open("other", "d", { "plan: app/build", "phase: second" })
  finished("app", "2026-03-05", "old", { "closed_kind: plan", 'project: "[[app/big]]"' })
  finished("app", "2026-03-06", "big", { "closed_kind: project" })

  local function events(params)
    local text = api.call(
      "history",
      vim.json.encode({ params = params }),
      { root = root, today = "2026-03-10" }
    )
    local doc = vim.json.decode(text)
    ok(doc.events, text)
    local out = {}
    for _, e in ipairs(doc.events) do
      out[#out + 1] = table.concat({ e.day, e.kind, e.id, e.phase or "-", e.project or "-" }, " ")
    end
    return table.concat(out, "\n")
  end

  eq(
    events({ since = "2026-03-01", ["until"] = "2026-03-10" }),
    table.concat({
      "2026-03-03 phase_done app/build first app/big",
      "2026-03-05 plan_done app/old - app/big",
      "2026-03-06 project_done app/big - -",
    }, "\n"),
    "stage, plan and project on their days; a stage with an open task in another area is not done"
  )
  eq(
    events({ since = "2026-03-05", ["until"] = "2026-03-05" }),
    "2026-03-05 plan_done app/old - app/big",
    "the window narrows the events"
  )
  eq(events({ area = "other", since = "2026-03-01" }), "", "an area narrows the events")
  -- what cannot be read in another area is named: the stages were computed without it
  local scan = require("tasks_nvim.scan")
  local real = scan.area
  scan.area = function(name, opts)
    if name == "other" then
      return {}, { "cannot read other/x.md" }
    end
    return real(name, opts)
  end
  local text = api.call(
    "history",
    vim.json.encode({ params = { area = "app", since = "2026-03-01" } }),
    { root = root, today = "2026-03-10" }
  )
  local narrowed = vim.json.decode(text)
  scan.area = real
  ok(vim.inspect(narrowed.incomplete):find("other/x.md", 1, true), vim.inspect(narrowed.incomplete))

  vim.fn.delete(root .. "/other/ROADMAP/tasks/d.md")
  ok(
    events({ area = "app", since = "2026-03-01" }):find(
      "2026-03-04 phase_done app/build second",
      1,
      true
    ),
    "the last open task gone: the stage is done on the day of the last finished one"
  )
  vim.fn.delete(root, "rf")
end
