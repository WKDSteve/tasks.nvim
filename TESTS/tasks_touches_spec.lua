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
    "---\ntitle: Old plan\nstatus: done\nclosed_kind: plan\n---\n\nGone.\n"
  )
  helper("[lib.nvim/old-plan]")
  eq(touches_codes(), {}, "a finished plan may be touched")
  -- a plan closed before `closed_kind` existed: told by the keys only a plan has
  H.write(
    root .. "/lib.nvim/Backlog/FEATURES/2026-08-01_older-plan.md",
    "---\ntitle: Older plan\nstatus: done\nphase_order: [a, b]\n---\n\nGone.\n"
  )
  helper("[lib.nvim/older-plan]")
  eq(touches_codes(), {}, "a plan closed before the mark may be touched")
  -- a finished task, project or learning path shares the Backlog but is no plan
  H.write(
    root .. "/lib.nvim/Backlog/TASKS/2026-11-01_old-bug.md",
    "---\ntitle: Old bug\nstatus: done\nkind: bug\n---\n\nFixed.\n"
  )
  H.write(
    root .. "/lib.nvim/Backlog/FEATURES/2026-11-02_old-feature.md",
    "---\ntitle: Old feature\nstatus: done\nkind: feature\n---\n\nShipped.\n"
  )
  H.write(
    root .. "/lib.nvim/Backlog/FEATURES/2026-11-03_old-project.md",
    "---\ntitle: Old project\nstatus: done\nclosed_kind: project\n---\n\nOver.\n"
  )
  H.write(
    root .. "/lib.nvim/Backlog/FEATURES/2026-11-04_old-path.md",
    "---\ntitle: Old path\nstatus: done\nclosed_kind: path\n---\n\nLearnt.\n"
  )
  for _, slug in ipairs({ "old-bug", "old-feature", "old-project", "old-path" }) do
    helper("[lib.nvim/" .. slug .. "]")
    eq(
      touches_codes(),
      { "touches-unknown lib.nvim/helper" },
      "a finished " .. slug .. " is no plan"
    )
  end
  helper("[lib.nvim/old-plan]")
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

  -- ── the contract: output, the derived touched_by, the grouping ──
  local contract = require("tasks_nvim.contract")
  local ops = require("tasks_nvim.ops")
  ok(vim.tbl_contains(contract.CAPABILITIES, "touches"), "capability touches")
  -- helper (no plan) touches ship, and so does the plan docs, which gets an open member of its own
  plan_file("docs", "touches: [" .. ship.id .. "]\n")
  F.task(
    H,
    root,
    "lib.nvim",
    "docs-member",
    F.meta("Docs member", "open", { { "plan", docs.id } }),
    "\nA summary.\n"
  )
  local snap = assert(contract.snapshot({ root = root }))
  local by_id = {}
  for _, pl in ipairs(snap.plans) do
    by_id[pl.id] = pl
  end
  eq(by_id[docs.id].touches, { ship.id })
  eq(by_id[docs.id].touched_by, nil, "nobody touches docs")
  eq(vim.deepcopy(by_id[ship.id].touched_by), {
    plans = { docs.id },
    tasks = { "lib.nvim/helper" },
    open = 2,
  }, "helper itself and the open member of docs; never the plan's own members")
  eq(by_id[ship.id].touches, nil)
  local helper_entry, member_entry
  for _, entry in ipairs(snap.tasks) do
    if entry.id == "lib.nvim/helper" then
      helper_entry = entry
    elseif entry.id == "lib.nvim/last-member" then
      member_entry = entry
    end
  end
  eq(helper_entry.touches, { ship.id })
  eq(member_entry.touches, nil, "a task without the field carries none")
  local groupings = assert(contract.groupings({ root = root }))
  local field
  for _, f in ipairs(groupings.fields) do
    if f.field == "touches" then
      field = f
    end
  end
  eq({ field.mode, field.multi, vim.deepcopy(field.values) }, { "set", true, { ship.id } })

  -- ── the contract: writing it (`set`, `plan_set`), judged like check ──
  local function run(op)
    return assert(ops.run({ ops = { op } }, { root = root, today = F.TODAY })).results[1]
  end
  local set = run({ op = "set", id = "lib.nvim/docs-member", patch = { touches = { "[[ship]]" } } })
  ok(set.ok, vim.inspect(set))
  local member = assert(scan.find("lib.nvim/docs-member", { root = root }))
  eq(member.touches, { ship.id }, "the wikilink resolved and written")
  local refused =
    run({ op = "set", id = "lib.nvim/docs-member", patch = { touches = { docs.id } } })
  eq(refused.ok, false)
  eq(refused.error.details.problems[1].code, "touches-own-plan")
  refused = run({
    op = "set",
    id = "lib.nvim/docs-member",
    patch = { touches = { ship.id, ship.id } },
  })
  eq(refused.error.details.problems[1].code, "bad-touches")
  refused =
    run({ op = "set", id = "lib.nvim/docs-member", patch = { touches = { "lib.nvim/nope" } } })
  eq(refused.error.details.problems[1].code, "touches-unknown")
  -- a finished task is no finished plan: refused by `set` and `plan_set`, a finished plan is taken
  for _, slug in ipairs({ "old-bug", "old-project" }) do
    refused = run({
      op = "set",
      id = "lib.nvim/docs-member",
      patch = { touches = { "lib.nvim/" .. slug } },
    })
    eq(refused.ok, false, vim.inspect(refused))
    eq(refused.error.details.problems[1].code, "touches-unknown", "set: " .. slug)
    refused = run({ op = "plan_set", id = ship.id, patch = { touches = { "lib.nvim/" .. slug } } })
    eq(refused.ok, false, vim.inspect(refused))
    eq(refused.error.details.problems[1].code, "touches-unknown", "plan_set: " .. slug)
  end
  local finished_ok =
    run({ op = "set", id = "lib.nvim/docs-member", patch = { touches = { "lib.nvim/old-plan" } } })
  ok(finished_ok.ok, vim.inspect(finished_ok))
  finished_ok =
    run({ op = "plan_set", id = ship.id, patch = { touches = { "lib.nvim/old-plan" } } })
  ok(finished_ok.ok, vim.inspect(finished_ok))
  ok(run({ op = "plan_set", id = ship.id, patch = { touches = vim.NIL } }).ok, "plan_set reset")
  local removed = run({ op = "set", id = "lib.nvim/docs-member", patch = { touches = vim.NIL } })
  ok(removed.ok, vim.inspect(removed))
  eq(
    assert(scan.find("lib.nvim/docs-member", { root = root })).touches,
    nil,
    "null removes the key"
  )
  local pset = run({ op = "plan_set", id = ship.id, patch = { touches = { "[[docs]]" } } })
  ok(pset.ok, vim.inspect(pset))
  eq(assert(plans.find(ship.id, { root = root })).touches, { docs.id })
  refused = run({ op = "plan_set", id = ship.id, patch = { touches = { ship.id } } })
  eq(refused.error.details.problems[1].code, "touches-own-plan")
  ok(refused.error.message:find("the plan itself", 1, true), refused.error.message)
  refused =
    run({ op = "plan_set", id = ship.id, patch = { touches = { docs.id } }, if_match = "sha256:0" })
  eq(refused.error.code, "conflict", "if_match is the version of the plan file")

  -- ── `new` takes `touches` in `fields`, judged as `set` judges it ──
  local function born(fields, title)
    return run({ op = "new", area = "lib.nvim", title = title or "Born touching", fields = fields })
  end
  local function born_code(fields)
    local e = born(fields)
    eq(e.ok, false, vim.inspect(e))
    eq(e.error.code, "invalid_argument", vim.inspect(e))
    return e.error.details.problems[1].code
  end
  eq(born_code({ touches = { "lib.nvim/nope" } }), "touches-unknown")
  eq(born_code({ touches = { "lib.nvim/old-bug" } }), "touches-unknown", "a finished task")
  eq(born_code({ touches = { ship.id, ship.id } }), "bad-touches")
  eq(born_code({ plan = docs.id, touches = { docs.id } }), "touches-own-plan")
  local made = born({ touches = { "[[ship]]", "lib.nvim/old-plan" } })
  ok(made.ok, vim.inspect(made))
  eq(
    assert(scan.find(made.id, { root = root })).touches,
    { ship.id, "lib.nvim/old-plan" },
    "new writes touches (the wikilink resolved), a finished plan included"
  )
  -- a plan an earlier `plan_new` of the same request makes: a dry run judges it as the real run does
  local probe = assert(ops.run({
    dry_run = true,
    ops = {
      { op = "plan_new", area = "lib.nvim", title = "Fresh plan" },
      {
        op = "new",
        area = "lib.nvim",
        title = "Born with fresh",
        fields = { touches = { "lib.nvim/fresh-plan" } },
      },
    },
  }, { root = root, today = F.TODAY }))
  ok(probe.ok, vim.inspect(probe))
  eq(probe.results[2].outcome, "would_create", vim.inspect(probe.results[2]))
end
