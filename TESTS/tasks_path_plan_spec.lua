-- TESTS/tasks_path_plan_spec.lua -- a learning path as part of a plan (`tasks_nvim.path_plan`, capability `path_plan`):
-- `plan:` and `phase:` read, written and refused; the findings of `check`; the plan view with the hint of an earlier
-- stage; figures of the plan without its paths; closing the plan names the paths it leaves open.
-- @scans-data: the folders it lists are the fixture vault in the temp folder

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has, lacks = H.eq, H.ok, H.has, H.lacks
  local here = vim.fs.dirname(debug.getinfo(1, "S").source:sub(2))
  local F = dofile(here .. "/fixture.lua")
  local api = require("tasks_nvim.api")
  local check = require("tasks_nvim.check")
  local done_flow = require("tasks_nvim.done_flow")
  local paths = require("tasks_nvim.paths")
  local plan_view = require("tasks_nvim.plan_view")
  local plans = require("tasks_nvim.plans")
  local plan_scope = require("tasks_nvim.plan_scope")

  local root = F.vault(H)
  local opts = { root = root, today = "2026-11-19" }
  local A = "lib.nvim"
  local PLAN, COURSE = A .. "/kernel", A .. "/kurs"
  local road = root .. "/" .. A .. "/ROADMAP/"

  local function with(extra)
    return vim.tbl_extend("force", opts, extra)
  end
  assert(plans.new(A, with({ title = "Kernel", slug = "kernel", phases = "grundlagen,bau" })))
  assert(
    plans.new(A, with({ kind = "project", title = "Kurs", slug = "kurs", phases = "eins,zwei" }))
  )
  F.task(H, root, A, "boot", F.meta("Boot", "open", { { "plan", PLAN }, { "phase", "bau" } }))

  local function call(method, params)
    local doc = vim.json.decode((api.call(method, { params = params or {} }, { root = root })))
    ok(doc.kind ~= "tasks.error", vim.inspect(doc))
    return doc
  end
  local function op(entry)
    local d =
      vim.json.decode((api.call("ops", { client_op_id = "c", ops = { entry } }, { root = root })))
    return d.results[1]
  end
  local function code_of(r)
    return r.ok == false and r.error.code or "accepted"
  end
  local function findings()
    local out = {}
    local res = check.run({ root = root, areas = { A } })
    for _, list in ipairs({ res.findings, res.hints or {} }) do
      for _, f in ipairs(list) do
        if f.code:find("^path%-") then
          out[f.code] = f.severity
        end
      end
    end
    return out
  end

  -- ── made with a plan, a stage and a project at once ─────────────────────────
  local made = op({
    op = "path_new",
    area = A,
    title = "Speicher",
    plan = PLAN,
    phase = "grundlagen",
    project = COURSE,
  })
  eq(made.ok, true, vim.inspect(made))
  local ID = made.id
  local p = assert(paths.find(ID, opts))
  ok(p.valid, table.concat(p.errors, "; "))
  eq({ p.plan, p.phase, p.project }, { PLAN, "grundlagen", COURSE })
  eq(findings(), {})
  eq(call("path", { id = ID }).path.plan, PLAN)
  eq(call("path", { id = ID }).path.phase, "grundlagen")

  local function new_code(extra)
    local entry =
      vim.tbl_extend("force", { op = "path_new", area = A, title = "Anders", slug = "x" }, extra)
    return code_of(op(entry))
  end
  eq(new_code({ plan = A .. "/fehlt" }), "invalid_argument", "a plan nobody wrote")
  eq(new_code({ plan = PLAN, phase = "zwei" }), "invalid_argument", "the stage is the plan's")
  eq(new_code({ phase = "bau" }), "invalid_argument", "a stage of nothing")
  eq(new_code({ project = COURSE, phase = "bau" }), "invalid_argument", "not one of the project")
  ok(not H.read(road .. "paths/x.md"), "a refused path is not written")
  local by_project =
    op({ op = "path_new", area = A, title = "P", project = COURSE, phase = "zwei" })
  eq(by_project.ok, true, "without a plan the stage is the project's")
  assert(vim.uv.fs_unlink(road .. "paths/" .. by_project.slug .. ".md"))

  -- a dry run: the plan an earlier operation of the request would make
  local dry = vim.json.decode((api.call("ops", {
    client_op_id = "d",
    dry_run = true,
    ops = {
      { op = "plan_new", area = A, title = "Neu", slug = "neu", phases = { "a" } },
      { op = "path_new", area = A, title = "Dazu", plan = A .. "/neu", phase = "a" },
    },
  }, { root = root })))
  eq(dry.results[2].ok, true, vim.inspect(dry.results[2]))

  -- ── path_set: moved, refused, taken back ────────────────────────────────────
  local function set(patch)
    return op({ op = "path_set", id = ID, patch = patch })
  end
  eq(code_of(set({ phase = "zwei" })), "invalid_argument")
  eq(code_of(set({ plan = A .. "/fehlt" })), "invalid_argument")
  eq(code_of(set({ plan = "" })), "invalid_argument", "grundlagen is no stage of the project")
  local moved = set({ plan = "", phase = "eins" })
  eq(moved.ok, true, vim.inspect(moved))
  eq(assert(paths.find(ID, opts)).plan, nil)
  eq(op(moved.inverse).ok, true)
  p = assert(paths.find(ID, opts))
  eq({ p.plan, p.phase }, { PLAN, "grundlagen" }, "the inverse brings both back")

  -- ── check ───────────────────────────────────────────────────────────────────
  local file = road .. "paths/speicher.md"
  local good = H.read(file)
  local function broken(from, to)
    local text, n = good:gsub(vim.pesc(from), (to:gsub("%%", "%%%%")))
    eq(n, 1)
    H.write(file, text)
    local got = findings()
    H.write(file, good)
    return got
  end
  eq(broken("plan: " .. PLAN, "plan: lib.nvim/fehlt"), { ["path-plan-unknown"] = "error" })
  eq(broken("phase: grundlagen", "phase: dach"), { ["path-phase-unknown"] = "error" })
  eq(broken("plan: " .. PLAN, "plan: kein-id"), { ["path-bad-plan"] = "error" })
  -- a fault the file has already refuses no other change, and a stage under it cannot be judged
  H.write(file, (good:gsub("plan: lib.nvim/kernel", "plan: lib.nvim/fehlt")))
  eq(set({ project = "" }).ok, true, "the unknown plan is not this change's fault")
  eq(code_of(set({ plan = A .. "/auch-nicht" })), "invalid_argument", "another unknown one is")
  H.write(file, good)
  H.write(
    road .. "paths/lose.md",
    "---\ntitle: Lose\nstatus: planning\nphase: bau\n---\n\n## Lernpunkte\n\n- [ ] a {#a}\n"
  )
  eq(findings(), { ["path-phase-without-plan"] = "error" })
  assert(vim.uv.fs_unlink(road .. "paths/lose.md"))

  -- ── the plan names its paths, its own figures stay ──────────────────────────
  H.write(file, (good:gsub("## Lernpunkte.*", "## Lernpunkte\n\n- [x] a {#a}\n- [ ] b {#b}\n")))
  H.write(
    root .. "/" .. A .. "/Backlog/FEATURES/2026-11-10_alt.md",
    "---\ntitle: Alt\nstatus: done\nclosed_kind: path\nplan: "
      .. PLAN
      .. "\nphase: bau\n---\n\nX.\n"
  )
  local function plan_entry()
    for _, e in ipairs(call("snapshot").plans) do
      if e.id == PLAN then
        return e
      end
    end
  end
  eq(plan_entry().learning_paths, {
    total = 2,
    done = 1,
    percent = 75,
    open = { ID },
    earlier = { ID },
  })
  local scope = assert(plan_scope.load({ root = root, plan_id = PLAN }))
  local text = plan_view.markdown(scope.plan, {
    plan_file = scope.plan_file,
    learning_paths = scope.learning_paths,
  })
  has(text, "Learning: 2 paths, 75 %")
  has(text, "a hint, nothing waits for it): `" .. ID .. "`")
  has(text, "1 task \194\183 1 ready now", "a path is no task and holds nothing back")
  lacks(
    plan_view.markdown(scope.plan, {
      plan_file = scope.plan_file,
      learning_paths = scope.learning_paths,
      block = true,
    }),
    "Learning:",
    "a generated block of a document does not change by itself"
  )
  eq(plans.summary(scope.plan_file, opts).tasks, 0, "a finished path is no finished task")
  eq(#call("finished", { plan = PLAN }).items, 0)
  local compared = call("plan_compare", {})
  for _, row in ipairs(compared.plans or compared.rows or {}) do
    if row.id == PLAN then
      eq(row.tasks.done, 0, "nor in the comparison")
    end
  end

  -- the revision follows the path, also without any project that names it
  local both = H.read(file)
  local alone, cut = both:gsub("project: [^\n]*\n", "")
  eq(cut, 1)
  H.write(file, alone)
  local rev = call("snapshot").rev
  H.write(file, (H.read(file):gsub("%- %[ %] b", "- [x] b")))
  ok(
    call("snapshot").rev ~= rev,
    "a learned point changes the figures of the plan and the revision"
  )
  H.write(file, both)

  -- ── an open path does not hold the plan ─────────────────────────────────────
  local pv = call("done_preview", { id = A .. "/boot" })
  eq(pv.closes_plan, PLAN)
  eq(pv.paths_open, { ID })
  local flow = assert(done_flow.run(A .. "/boot", with({ confirm = pv.confirm, ack = true })))
  eq(flow.plans_closed, { PLAN })
  has(
    plan_view.plan_closed_text(PLAN, flow.plan_summaries[PLAN]),
    "learning path still open: " .. ID
  )
  p = assert(paths.find(ID, opts), "the path stays")
  eq(p.plan, PLAN)
  eq(findings(), { ["path-plan-done"] = "info" })
  eq(set({ title = "Speicher 2" }).ok, true)
  eq(set({ phase = "bau" }).ok, true, "the finished plan it has is no reason to refuse")
  eq(new_code({ plan = PLAN }), "invalid_argument", "a new path takes no finished plan")

  -- finished with both references, the path is no fault of the Backlog
  assert(paths.close(ID, opts))
  local after = check.run({ root = root, areas = { A } })
  for _, f in ipairs(after.findings) do
    ok(f.id ~= ID, vim.inspect(f))
  end

  -- plan_close by hand answers the same
  assert(plans.new(A, with({ title = "Zwei", slug = "zwei-plan" })))
  local other = op({ op = "path_new", area = A, title = "Rest", plan = A .. "/zwei-plan" })
  local closed = op({ op = "plan_close", id = A .. "/zwei-plan" })
  eq(closed.ok, true, vim.inspect(closed))
  eq(closed.paths_open, { other.id })
end
