-- TESTS/tasks_plan_milestone_spec.lua -- a plan that is finished gets a milestone of its own (`<area>/plan-<slug>`),
-- reached on that day: by the last `done` (CLI, write door, batch) and by a close by hand. None when a milestone names
-- the plan already, with `milestone: none`, or on a dry run; a plan opened again uses the same file.
-- @scans-data: the spec lists its fixture vault in the temp folder only

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has, lacks = H.eq, H.ok, H.has, H.lacks
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local batch = require("tasks_nvim.batch")
  local cli = require("tasks_nvim.cli")
  local fsio = require("tasks_nvim.fsio")
  local milestones = require("tasks_nvim.milestones")
  local mutate = require("tasks_nvim.mutate")
  local ops = require("tasks_nvim.ops")
  local plans = require("tasks_nvim.plans")

  local TODAY = F.TODAY
  local AREA = "lib.nvim"
  local root = F.vault(H)
  local o = { root = root, today = TODAY, checkpoint_dir = H.tmpdir() .. "/cp" }
  local function run(argv)
    local out, err = {}, {}
    local args = vim.deepcopy(argv)
    vim.list_extend(args, { "--vault=" .. root, "--today=" .. TODAY })
    local code = cli.run(args, {
      out = function(t)
        out[#out + 1] = t
      end,
      err = function(t)
        err[#err + 1] = t
      end,
    })
    return { code = code, out = table.concat(out), err = table.concat(err) }
  end
  local function door(op, dry)
    local doc =
      assert(ops.run({ ops = { op }, dry_run = dry or nil }, { root = root, today = TODAY }))
    eq(doc.kind, "tasks.result", vim.inspect(doc))
    return doc.results[1]
  end
  ---@param title string
  ---@return table plan
  ---@return string task_id
  local function plan_with_task(title)
    local plan = assert(plans.new(AREA, vim.tbl_extend("force", o, { title = title })))
    local t = assert(
      mutate.new(AREA, vim.tbl_extend("force", o, { title = title .. " task", plan = plan.id }))
    )
    return plan, t.id
  end
  ---@param plan_id string
  ---@return Tasks.Milestone[]
  local function naming(plan_id)
    return vim.tbl_filter(function(m)
      return vim.tbl_contains(m.includes, plan_id)
    end, assert(milestones.all({ root = root })))
  end
  local function findings(id)
    local res = assert(require("tasks_nvim.check").run({ root = root, today = TODAY }))
    return vim.tbl_filter(function(f)
      return vim.startswith(f.code, "milestone-") and vim.inspect(f):find(id, 1, true) ~= nil
    end, res.findings)
  end

  -- ── the last task finishes the plan and its milestone ──
  local plan, task = plan_with_task("Umbau: der Kern")
  local r = run({ "done", task, "--no-next" })
  eq(r.code, 0, r.err)
  has(r.out, "plan-closed\t" .. plan.id)
  local id = AREA .. "/plan-" .. plan.slug
  has(r.out, "milestone-reached\t" .. id)
  local m = assert(milestones.find(id, { root = root }))
  ok(m.valid, vim.inspect(m.errors))
  eq(m.title, "Umbau: der Kern")
  eq(m.status, "done")
  eq(m.reached, TODAY)
  eq(table.concat(m.includes, ","), plan.id)
  eq(#m.history, 1, "one line in Verlauf")
  lacks(assert(fsio.read(m.path)), "<!--", "no template text is left")
  eq(vim.inspect(findings(id)), "{}", "check has nothing to say")

  -- ── opened again: the same file goes back, the next close reaches it again ──
  r = run({ "reopen", task })
  eq(r.code, 0, r.err)
  r = run({ "reopen", plan.id })
  eq(r.code, 0, r.err)
  eq(assert(milestones.find(id, { root = root })).status, "doing")
  r = run({ "done", task, "--no-next" })
  eq(r.code, 0, r.err)
  has(r.out, "milestone-reached\t" .. id)
  eq(#naming(plan.id), 1, "no second milestone for the same plan")

  -- ── a milestone that names the plan already, in any area and also a parked one ──
  local named, named_task = plan_with_task("Schon genannt")
  assert(milestones.new("cascade.nvim", {
    root = root,
    today = TODAY,
    title = "Release",
    status = "parked",
    includes = { named.id },
  }))
  r = run({ "done", named_task, "--no-next" })
  eq(r.code, 0, r.err)
  has(r.out, "plan-closed\t" .. named.id)
  eq(#naming(named.id), 1)
  eq(naming(named.id)[1].area, "cascade.nvim")

  -- ── milestone: none ──
  local quiet, quiet_task = plan_with_task("Ohne Meilenstein")
  r = run({ "set", quiet.id, "milestone=soft" })
  ok(r.code ~= 0, "only `none` is taken")
  r = run({ "set", quiet.id, "milestone=none" })
  eq(r.code, 0, r.err)
  r = run({ "done", quiet_task, "--no-next" })
  eq(r.code, 0, r.err)
  has(r.out, "plan-closed\t" .. quiet.id)
  eq(#naming(quiet.id), 0)

  -- ── the write door: a dry run writes nothing, the close names the milestone ──
  local bare = assert(plans.new(AREA, vim.tbl_extend("force", o, { title = "Leer" })))
  local dry = door({ op = "plan_close", id = bare.id }, true)
  eq(dry.ok, true, vim.inspect(dry))
  eq(#naming(bare.id), 0)
  local closed = door({ op = "plan_close", id = bare.id })
  eq(closed.ok, true, vim.inspect(closed))
  local bare_ms = AREA .. "/plan-" .. bare.slug
  eq(table.concat(closed.milestones_reached or {}, ","), bare_ms)
  ok(vim.tbl_contains(closed.changed_ids, bare_ms), vim.inspect(closed.changed_ids))

  -- ── a close by hand on the command line ──
  local hand = assert(plans.new(AREA, vim.tbl_extend("force", o, { title = "Von Hand" })))
  r = run({ "plan-close", hand.id })
  eq(r.code, 0, r.err)
  has(r.out, "milestone-reached\t" .. AREA .. "/plan-" .. hand.slug)

  -- ── a stack of finishes ──
  local p1, t1 = plan_with_task("Stapel eins")
  local p2, t2 = plan_with_task("Stapel zwei")
  local res = batch.done_many({ t1, t2 }, o)
  eq(#res.failed, 0, vim.inspect(res.failed))
  eq(#res.milestones_reached, 2, vim.inspect(res.milestones_reached))
  eq(#naming(p1.id) + #naming(p2.id), 2)

  -- ── a long slug stays below the limit, a taken one gets a number ──
  local long = assert(
    plans.new(AREA, vim.tbl_extend("force", o, { title = "Lang", slug = ("ab-"):rep(26) .. "z" }))
  )
  assert(
    fsio.write_atomic(
      root .. "/" .. AREA .. "/ROADMAP/tasks/plan-belegt.md",
      F.text(F.meta("Belegt", "open"))
    )
  )
  local taken = assert(plans.new(AREA, vim.tbl_extend("force", o, { title = "Belegt" })))
  for _, p in ipairs({ long, taken }) do
    eq(door({ op = "plan_close", id = p.id }).ok, true, p.id)
    eq(#naming(p.id), 1, p.id)
    ok(#naming(p.id)[1].slug <= milestones.MAX_SLUG + 2, naming(p.id)[1].slug)
  end
  eq(naming(taken.id)[1].slug, "plan-belegt-2")

  -- ── a milestone that cannot be made leaves the plan finished and says so ──
  local real = milestones.new
  ---@diagnostic disable-next-line: duplicate-set-field
  milestones.new = function()
    return nil, "no room"
  end
  local unlucky = assert(plans.new(AREA, vim.tbl_extend("force", o, { title = "Pech" })))
  local entry = door({ op = "plan_close", id = unlucky.id })
  milestones.new = real
  eq(entry.ok, true, vim.inspect(entry))
  has(vim.inspect(entry.notes), "no room")
  ok(plans.find(unlucky.id, { root = root }) == nil, "the plan is finished")
end
