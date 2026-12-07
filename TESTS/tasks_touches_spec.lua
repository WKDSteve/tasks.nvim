-- TESTS/tasks_touches_spec.lua -- `touches: [plan ids]` on a task and a plan (`tasks_nvim.touches`): read as ids or
-- wikilinks, judged by `check` (`touches-unknown`, `touches-own-plan`, `bad-touches`, a dangling `[[slug]]` as a link
-- problem), circles and a finished plan allowed, and never a membership: a task that touches a plan does not keep it
-- open (`closes_plan`, `plans.members`).
-- @scans-data: the folders it lists are the fixture vault in the temp folder

---@diagnostic disable: need-check-nil
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local model = require("tasks_nvim.model")
  local plans = require("tasks_nvim.plans")
  local scan = require("tasks_nvim.scan")
  local check = require("tasks_nvim.check")
  local done_flow = require("tasks_nvim.done_flow")

  -- ── reading: a task ──
  local function task_of(touches)
    return model.parse_text(
      F.text(F.meta("T", "open", { { "touches", touches } }), "\nA summary.\n"),
      { path = "/v/a/ROADMAP/tasks/t.md", area = "a" }
    )
  end
  local t = task_of("[a/one, '[[b/ROADMAP/plans/two]]', '[[three]]']")
  ok(t.valid, table.concat(t.errors or {}, "; "))
  eq(
    t.touches,
    { "a/one", "b/two", "[[three]]" },
    "ids, a path wikilink as its id, a bare one left for the scan"
  )
  eq(t.touches_raw, { "a/one", "[[b/ROADMAP/plans/two]]", "[[three]]" })
  eq(t.wikilinks, { { field = "touches", index = 3, slug = "three", raw = "[[three]]" } })
  eq(task_of("a/one").touches, { "a/one" }, "a single text is a list of one")
  eq(
    model.parse_text(F.text(F.meta("T", "open"), "\nA summary.\n"), {
      path = "/v/a/ROADMAP/tasks/t.md",
      area = "a",
    }).touches,
    nil,
    "no field, no list"
  )
  local broken = task_of("[not-an-id]")
  ok(not broken.valid)
  ok(vim.tbl_contains(broken.error_codes or broken.codes or {}, "bad-touches"), vim.inspect(broken))

  -- ── reading: a plan file, and a project that has no such field ──
  local function plan_of(touches, kind)
    return plans.parse(
      "---\ntitle: P\nstatus: doing\ntouches: " .. touches .. "\n---\n\nGoal.\n",
      { path = "/v/a/ROADMAP/plans/p.md", area = "a", kind = kind }
    )
  end
  local p = plan_of("[a/one, '[[b/ROADMAP/plans/two]]']")
  ok(p.valid, table.concat(p.errors, "; "))
  eq(p.touches, { "a/one", "b/two" })
  eq(p.touches_raw, { "a/one", "[[b/ROADMAP/plans/two]]" })
  local bad_plan = plan_of("[nope]")
  eq(bad_plan.error_codes, { "bad-touches" })
  local project = plan_of("[a/one]", "project")
  eq(project.error_codes, { "bad-touches" }, "a project names no plans it plays into")

  -- ── the vault: check ──
  local root = F.vault(H)
  local o = { root = root, today = F.TODAY }
  local ship = assert(plans.new("lib.nvim", { root = root, today = F.TODAY, title = "Ship" }))
  local docs = assert(plans.new("lib.nvim", { root = root, today = F.TODAY, title = "Docs" }))
  F.task(
    H,
    root,
    "lib.nvim",
    "last-member",
    F.meta("Last member", "doing", { { "plan", ship.id } }),
    "\nA summary.\n"
  )
  local function touches_codes()
    local out = {}
    for _, f in ipairs(assert(check.run({ root = root })).findings) do
      if f.code:find("touches", 1, true) or f.code:find("wikilink", 1, true) then
        out[#out + 1] = (f.severity == "warn" and "warn:" or "") .. f.code .. " " .. tostring(f.id)
      end
    end
    table.sort(out)
    return out
  end
  local function helper(touches, extra)
    local meta = F.meta("Helper", "open", extra)
    meta[#meta + 1] = { "touches", touches }
    F.task(H, root, "lib.nvim", "helper", meta, "\nA summary.\n")
  end

  -- a plan of the vault, by id and by a bare wikilink: no finding
  helper("[" .. ship.id .. ", '[[docs]]']")
  eq(touches_codes(), {})
  local all = assert(scan.all({ root = root }))
  local found
  for _, x in ipairs(all) do
    if x.id == "lib.nvim/helper" then
      found = x
    end
  end
  eq(found.touches, { ship.id, docs.id }, "the bare [[docs]] resolved to its id")

  -- an id that is no plan, the own plan, an id twice
  helper("[lib.nvim/never-written]")
  eq(touches_codes(), { "touches-unknown lib.nvim/helper" })
  helper("[" .. ship.id .. "]", { { "plan", ship.id } })
  eq(touches_codes(), { "warn:touches-own-plan lib.nvim/helper" })
  helper("[" .. docs.id .. ", " .. docs.id .. "]")
  eq(touches_codes(), { "bad-touches lib.nvim/helper" })
  -- a bare [[slug]] that names nothing is a link problem, never touches-unknown
  helper("['[[no-such-plan]]']")
  eq(touches_codes(), { "wikilink-dangling lib.nvim/helper" })
  for _, x in ipairs(assert(scan.all({ root = root }))) do
    if x.id == "lib.nvim/helper" then
      eq(x.touches, {}, "a link that names nothing leaves no id")
    end
  end

  -- a finished plan is no finding; circles between plans are allowed
  H.write(
    root .. "/lib.nvim/Backlog/FEATURES/2026-09-01_old-plan.md",
    "---\ntitle: Old plan\nstatus: done\n---\n\nGone.\n"
  )
  helper("[lib.nvim/old-plan]")
  eq(touches_codes(), {}, "a finished plan may be touched")
  local function plan_file(slug, extra)
    H.write(
      root .. "/lib.nvim/ROADMAP/plans/" .. slug .. ".md",
      "---\ntitle: " .. slug .. "\nstatus: planning\n" .. extra .. "---\n\nGoal.\n"
    )
  end
  plan_file("docs", "touches: [" .. ship.id .. "]\n")
  plan_file("ship", "touches: [" .. docs.id .. "]\n")
  eq(touches_codes(), {}, "two plans that touch each other")
  plan_file("docs", "touches: [" .. docs.id .. "]\n")
  eq(touches_codes(), { "warn:touches-own-plan lib.nvim/docs" })
  plan_file("docs", "touches: [lib.nvim/nothing-here]\n")
  eq(touches_codes(), { "touches-unknown lib.nvim/docs" })
  plan_file("docs", "")
  plan_file("ship", "")

  -- ── never a membership: a task that touches a plan does not keep it open ──
  helper("[" .. ship.id .. "]")
  local members = plans.members(ship.id, assert(scan.all({ root = root })))
  eq(#members, 1)
  eq(members[1].id, "lib.nvim/last-member", "the touching task is no member")
  local pv = assert(done_flow.preview("lib.nvim/last-member", o))
  eq(pv.closes_plan, ship.id, "finishing the last member closes the plan, whoever touches it")
end
