-- TESTS/tasks_reopen_plan_spec.lua -- `reopen` of a finished plan (closed_kind: plan) brings it back to ROADMAP/plans
-- (a folder plan as a folder), not to ROADMAP/tasks; `done --no-plan-close` finishes the last open task of a plan
-- without finishing the plan and names it (`plan-kept`).
-- @scans-data: the spec lists its fixture vault in the temp folder only

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has, lacks = H.eq, H.ok, H.has, H.lacks
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local cli = require("tasks_nvim.cli")
  local mutate = require("tasks_nvim.mutate")
  local plans = require("tasks_nvim.plans")
  local scan = require("tasks_nvim.scan")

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
  local readme = root .. "/" .. AREA .. "/Backlog/README.md"

  -- ── done closes the plan of its last task; reopen brings the plan back as a plan ──
  local plan, task = plan_with_task("Umbau")
  local r = run({ "done", task, "--no-next" })
  eq(r.code, 0, r.err)
  has(r.out, "plan-closed\t" .. plan.id)
  local closed = assert(scan.find_done(plan.id, { root = root }))
  ok(closed.path:find("/Backlog/FEATURES/", 1, true), closed.path)
  r = run({ "reopen", plan.id })
  eq(r.code, 0, r.err)
  has(r.out, "reopened\t" .. plan.id)
  local back = root .. "/" .. AREA .. "/ROADMAP/plans/" .. plan.slug .. ".md"
  ok(H.exists(back), "the plan file is back in ROADMAP/plans")
  eq(H.exists(root .. "/" .. AREA .. "/ROADMAP/tasks/" .. plan.slug .. ".md"), false)
  eq(scan.find_done(plan.id, { root = root }), nil, "nothing is left in the Backlog")
  local text = H.read(back)
  has(text, "status: planning")
  lacks(text, "closed_kind")
  lacks(H.read(readme), "_" .. plan.slug .. ".md)", "its row left the Backlog README")
  ok(plans.find(plan.id, { root = root }), "it reads as an open plan again")
  eq(scan.find(plan.id, { root = root }), nil, "and is no task")

  -- a status other than a plan's is refused, the plan stays finished
  assert(plans.close(plan.id, o))
  r = run({ "reopen", plan.id, "--status=blocked" })
  eq(r.code, 1)
  has(r.err, "planning, doing or parked")
  ok(scan.find_done(plan.id, { root = root }), "still finished")
  r = run({ "reopen", plan.id, "--status=doing" })
  eq(r.code, 0, r.err)
  has(H.read(back), "status: doing")

  -- a folder plan comes back as a folder, assets whole
  local fplan = assert(plans.new(AREA, vim.tbl_extend("force", o, { title = "Ordnerplan" })))
  r = run({ "folderize", fplan.id })
  eq(r.code, 0, r.err)
  local folder = root .. "/" .. AREA .. "/ROADMAP/plans/" .. fplan.slug
  ok(H.exists(folder .. "/" .. fplan.slug .. ".md"), "folderized")
  H.write(folder .. "/assets/note.txt", "kept")
  assert(plans.close(fplan.id, o))
  eq(H.exists(folder), false, "closed: the folder left ROADMAP/plans")
  r = run({ "reopen", fplan.id })
  eq(r.code, 0, r.err)
  ok(H.exists(folder .. "/" .. fplan.slug .. ".md"), "the plan file is back in its folder")
  eq(H.read(folder .. "/assets/note.txt"), "kept", "the assets came with it")
  eq(scan.find_done(fplan.id, { root = root }), nil)

  -- a name an open plan holds is refused
  local again = assert(plans.new(AREA, vim.tbl_extend("force", o, { title = "Doppelt" })))
  assert(plans.close(again.id, o))
  local taken = root .. "/" .. AREA .. "/ROADMAP/plans/" .. again.slug .. ".md"
  H.write(taken, "---\ntitle: Doppelt\nstatus: planning\n---\n\nEin neuer Plan gleichen Namens.\n")
  r = run({ "reopen", again.id })
  eq(r.code, 1)
  has(r.err, "already")

  -- ── done --no-plan-close: the last task is done, the plan stays open and is named ──
  local keep, last = plan_with_task("Sammlung")
  r = run({ "done", last, "--no-next", "--no-plan-close", "--done-in=aufgegangen in anderer Task" })
  eq(r.code, 0, r.err)
  has(r.out, "plan-kept\t" .. keep.id)
  lacks(r.out, "plan-closed")
  ok(plans.find(keep.id, { root = root }), "the plan is open")
  eq(scan.find_done(keep.id, { root = root }), nil)
  ok(scan.find_done(last, { root = root }), "the task is finished")

  -- a task that does not end its plan names nothing
  local p2, t1 = plan_with_task("Zwei")
  assert(mutate.new(AREA, vim.tbl_extend("force", o, { title = "Zwei b", plan = p2.id })))
  r = run({ "done", t1, "--no-next", "--no-plan-close" })
  eq(r.code, 0, r.err)
  lacks(r.out, "plan-kept")

  -- ── the operation `done` of tasks-ops/1 takes `keep_plan`: the same finish, the plan named in `plans_kept` ──
  local api = require("tasks_nvim.api")
  ---@param id string
  ---@param extra? table
  ---@return table entry
  local function op_done(id, extra)
    local found = assert(scan.find(id, { root = root }))
    local entry = vim.tbl_extend(
      "force",
      { op = "done", id = id, confirm = mutate.confirm_token(id, found.etag) },
      extra or {}
    )
    local body =
      api.call("ops", vim.json.encode({ ops = { entry } }), { root = root, today = TODAY })
    local doc = vim.json.decode(body)
    eq(doc.kind, "tasks.result", body)
    return doc.results[1]
  end
  local kplan, ktask = plan_with_task("Operation behalten")
  local res = op_done(ktask, { keep_plan = true })
  eq(res.outcome, "done", vim.inspect(res))
  eq(res.plans_kept, { kplan.id })
  eq(#res.plans_closed, 0)
  ok(plans.find(kplan.id, { root = root }), "the plan is open")
  eq(scan.find_done(kplan.id, { root = root }), nil)
  ok(scan.find_done(ktask, { root = root }), "the task is finished")
  -- without the option the operation closes the plan, as before, and names nothing kept
  local cplan, ctask = plan_with_task("Operation schliessen")
  res = op_done(ctask)
  eq(res.plans_closed, { cplan.id })
  eq(res.plans_kept, nil)
  ok(scan.find_done(cplan.id, { root = root }), "the plan is finished")
end
