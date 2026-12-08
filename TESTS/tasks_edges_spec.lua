-- TESTS/tasks_edges_spec.lua -- tasks.edges: a change of blocked_by / after / plan / phase is judged BEFORE it is
-- written, with the codes of `check`.

---@diagnostic disable: need-check-nil
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local edges = require("tasks_nvim.edges")
  local plans = require("tasks_nvim.plans")

  local root = F.vault(H)
  F.task(H, root, "lib.nvim", "a", F.meta("A", "open"))
  F.task(H, root, "lib.nvim", "b", F.meta("B", "open", { { "blocked_by", "lib.nvim/a" } }))
  F.task(H, root, "lib.nvim", "c", F.meta("C", "open", { { "blocked_by", "lib.nvim/b" } }))
  F.task(H, root, "cascade.nvim", "d", F.meta("D", "open"))
  F.task(H, root, "lib.nvim", "loose", F.meta("Loose", "open"))
  -- a finished task: a blocker that is met
  H.write(
    root .. "/lib.nvim/Backlog/TASKS/2026-09-01_finished.md",
    F.text(F.meta("Finished", "done"))
  )

  ---@param id string
  ---@param proposal table
  ---@return Tasks.EdgeProblem[]
  local function validate(id, proposal)
    local problems, err = edges.validate(id, proposal, { root = root })
    ok(problems, "validate failed: " .. tostring(err))
    return problems
  end

  ---@param problems Tasks.EdgeProblem[]
  ---@return string[]
  local function codes(problems)
    local out = {}
    for _, p in ipairs(problems) do
      out[#out + 1] = p.code
    end
    table.sort(out)
    return out
  end

  -- ── nothing proposed, nothing wrong ──────────────────────────────────────────
  eq(validate("lib.nvim/a", {}), {})

  -- ── self and dangling, for both edge kinds ───────────────────────────────────
  eq(
    codes(validate("lib.nvim/loose", { blocked_by = { "lib.nvim/loose" } })),
    { "blocked-by-self" }
  )
  eq(codes(validate("lib.nvim/loose", { after = { "lib.nvim/loose" } })), { "after-self" })
  local dangling = validate("lib.nvim/loose", { blocked_by = { "lib.nvim/nowhere", "lib.nvim/a" } })
  eq(codes(dangling), { "blocked-by-dangling" })
  eq(dangling[1].target, "lib.nvim/nowhere", "the problem names the target")
  eq(dangling[1].key, "blocked_by")
  has(dangling[1].message, "does not exist")
  eq(codes(validate("lib.nvim/loose", { after = { "lib.nvim/nowhere" } })), { "after-dangling" })

  -- an edge to a task of another area, and to a finished one, is fine
  eq(validate("lib.nvim/loose", { blocked_by = { "cascade.nvim/d" } }), {})
  eq(
    validate("lib.nvim/loose", { blocked_by = { "lib.nvim/finished" } }),
    {},
    "a met blocker blocks nobody"
  )
  eq(validate("lib.nvim/loose", { after = { "lib.nvim/finished" } }), {})

  -- removing relations is always fine
  eq(validate("lib.nvim/b", { blocked_by = {} }), {})

  -- ── a cycle through the task ─────────────────────────────────────────────────
  local cyc = validate("lib.nvim/a", { blocked_by = { "lib.nvim/c" } })
  eq(codes(cyc), { "blocked-by-cycle" })
  eq(
    cyc[1].members,
    { "lib.nvim/a", "lib.nvim/b", "lib.nvim/c" },
    "the members of the circle (the order `check` names them in), the task first"
  )
  has(cyc[1].message, "lib.nvim/a -> lib.nvim/b -> lib.nvim/c")
  eq(cyc[1].key, "blocked_by")
  -- a longer line is no cycle
  eq(validate("lib.nvim/loose", { blocked_by = { "lib.nvim/c" } }), {})
  -- a soft edge that would close a circle is not an error (the plan drops it with a warning)
  eq(validate("lib.nvim/a", { after = { "lib.nvim/c" } }), {})

  -- ── plan and phase ───────────────────────────────────────────────────────────
  local made = assert(plans.new("lib.nvim", {
    root = root,
    today = F.TODAY,
    title = "Ship",
    areas = "lib.nvim,cascade.nvim",
    phases = "clarify,build,ship",
  }))
  local other = assert(plans.new("lib.nvim", { root = root, today = F.TODAY, title = "Other" }))
  eq(other.id, "lib.nvim/other")

  eq(codes(validate("lib.nvim/loose", { plan = "lib.nvim/no-such-plan" })), { "plan-unknown" })
  -- a finished task, project or learning path shares the Backlog but is no plan; a finished plan is one
  H.write(
    root .. "/lib.nvim/Backlog/FEATURES/2026-09-02_old-project.md",
    "---\ntitle: Old project\nstatus: done\nclosed_kind: project\n---\n\nOver.\n"
  )
  H.write(
    root .. "/lib.nvim/Backlog/FEATURES/2026-09-03_old-path.md",
    "---\ntitle: Old path\nstatus: done\nclosed_kind: path\n---\n\nLearnt.\n"
  )
  H.write(
    root .. "/lib.nvim/Backlog/FEATURES/2026-09-04_old-plan.md",
    "---\ntitle: Old plan\nstatus: done\nclosed_kind: plan\n---\n\nGone.\n"
  )
  for _, slug in ipairs({ "finished", "old-project", "old-path" }) do
    eq(
      codes(validate("lib.nvim/loose", { plan = "lib.nvim/" .. slug })),
      { "plan-unknown" },
      "a finished " .. slug .. " is no plan"
    )
  end
  eq(validate("lib.nvim/loose", { plan = "lib.nvim/old-plan" }), {}, "a finished plan may be named")
  eq(
    codes(assert(edges.validate(nil, { plan = "lib.nvim/finished" }, { root = root, new = true }))),
    { "plan-unknown" },
    "new: a finished task as plan"
  )
  -- the same for project: a finished task, plan or path is no project; a finished project is one
  for _, slug in ipairs({ "finished", "old-plan", "old-path" }) do
    eq(
      codes(validate("lib.nvim/loose", { project = "lib.nvim/" .. slug })),
      { "project-unknown" },
      "a finished " .. slug .. " is no project"
    )
  end
  eq(
    validate("lib.nvim/loose", { project = "lib.nvim/old-project" }),
    {},
    "a finished project may be named"
  )
  eq(
    codes(
      assert(edges.validate(nil, { project = "lib.nvim/finished" }, { root = root, new = true }))
    ),
    { "project-unknown" },
    "new: a finished task as project"
  )
  -- without a root (the CLI with $TASKS_VAULT only, no --vault) the vault is the configured one, for the finished
  -- files too: a finished project or plan is still known
  local env_was = vim.env.TASKS_VAULT
  vim.env.TASKS_VAULT = root
  for _, case in ipairs({
    { { project = "lib.nvim/old-project" }, "a finished project without a root" },
    { { plan = "lib.nvim/old-plan" }, "a finished plan without a root" },
    { { touches = { "lib.nvim/old-plan" } }, "a finished plan in touches without a root" },
  }) do
    eq(assert(edges.validate(nil, case[1], { new = true })), {}, case[2])
  end
  vim.env.TASKS_VAULT = env_was
  eq(validate("lib.nvim/loose", { plan = made.id }), {})
  eq(validate("lib.nvim/loose", { plan = made.id, phase = "build" }), {})
  local bad_phase = validate("lib.nvim/loose", { plan = made.id, phase = "invented" })
  eq(codes(bad_phase), { "plan-phase" })
  eq(bad_phase[1].key, "phase")
  eq(bad_phase[1].target, "invented")
  has(bad_phase[1].message, "clarify, build, ship")
  -- a plan without stages takes any phase
  eq(validate("lib.nvim/loose", { plan = other.id, phase = "anything" }), {})
  -- removing plan and phase
  eq(validate("lib.nvim/loose", { plan = false, phase = false }), {})

  -- the phase of the task is judged against a NEW plan too
  assert(
    require("tasks_nvim.mutate").set(
      "lib.nvim/loose",
      { plan = made.id, phase = "ship" },
      { root = root, today = F.TODAY, index = false }
    )
  )
  eq(
    codes(validate("lib.nvim/loose", { plan = other.id })),
    {},
    "the new plan lists no stages, so the old phase is fine there"
  )
  local narrow = assert(plans.new("lib.nvim", {
    root = root,
    today = F.TODAY,
    title = "Narrow",
    phases = "one,two",
  }))
  eq(
    codes(validate("lib.nvim/loose", { plan = narrow.id })),
    { "plan-phase" },
    "moving to a plan that does not list the task's phase says so"
  )
  eq(validate("lib.nvim/loose", { plan = narrow.id, phase = "one" }), {})

  -- a gate between stages is a hard edge: a task of a later stage cannot be what an earlier one waits on
  local gated = assert(plans.new("cascade.nvim", {
    root = root,
    today = F.TODAY,
    title = "Gated",
    areas = "lib.nvim,cascade.nvim",
    phases = "first,second",
    gate = "hard",
  }))
  F.task(
    H,
    root,
    "lib.nvim",
    "early",
    F.meta("Early", "open", { { "plan", gated.id }, { "phase", "first" } })
  )
  F.task(
    H,
    root,
    "lib.nvim",
    "late",
    F.meta("Late", "open", { { "plan", gated.id }, { "phase", "second" } })
  )
  local gate = validate("lib.nvim/early", { blocked_by = { "lib.nvim/late" } })
  eq(
    codes(gate),
    { "blocked-by-cycle" },
    "the gate makes `late` wait on `early`, so `early` cannot wait on `late`"
  )

  -- a task that is not made yet can close a circle too: an open task waits on its coming id already
  F.task(
    H,
    root,
    "lib.nvim",
    "waiter",
    F.meta("Waiter", "open", {
      { "plan", gated.id },
      { "phase", "first" },
      { "blocked_by", "lib.nvim/coming" },
    })
  )
  local born = assert(
    edges.validate(
      "lib.nvim/coming",
      { plan = gated.id, phase = "second" },
      { root = root, new = true }
    )
  )
  eq(
    codes(born),
    { "blocked-by-cycle" },
    "the gate makes `coming` wait on `waiter`, which waits on it"
  )
  eq(born[1].members, { "lib.nvim/coming", "lib.nvim/waiter" })
  eq(
    assert(
      edges.validate(
        "lib.nvim/coming",
        { plan = gated.id, phase = "first" },
        { root = root, new = true }
      )
    ),
    {},
    "in the same stage nothing closes the circle"
  )

  -- ── an unknown task is an error, not a clean bill ────────────────────────────
  local none, err = edges.validate("lib.nvim/ghost", {}, { root = root })
  eq(none, nil)
  has(err, "no such open task")
end
