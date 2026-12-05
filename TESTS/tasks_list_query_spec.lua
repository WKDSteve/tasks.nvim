-- TESTS/tasks_list_query_spec.lua -- the evaluations of `list` (capability `list_query`): several areas and groups in
-- one call (`list a,b`), `--effort=>=XL` bounding downwards in days, `--missing=prio,effort,value`, `--group-by=area`
-- with the sums of each area; the same in the shared filter parser, the named lists and the contract `list`.
-- @scans-data: the folders it lists are the fixture vault in the temp folder

---@diagnostic disable: need-check-nil
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local area_groups = require("tasks_nvim.area_groups")
  local cli = require("tasks_nvim.cli")
  local contract = require("tasks_nvim.contract")
  local estimate = require("tasks_nvim.estimate")
  local filter_opts = require("tasks_nvim.filter_opts")
  local lists = require("tasks_nvim.lists")
  local model = require("tasks_nvim.model")

  local root = F.vault(H)
  lists.set_path(H.tmpdir() .. "/state/lists.json")
  local function task(area, slug, extra)
    F.task(H, root, area, slug, F.meta(slug, "open", extra))
  end
  task("lib.nvim", "big", { { "effort", "XL" }, { "prio", "1" }, { "value", "3" } })
  task("lib.nvim", "huge", { { "effort", "6d" }, { "value", "2" } })
  task("lib.nvim", "mid", { { "effort", "L" }, { "prio", "2" } })
  task("cascade.nvim", "small", { { "effort", "S" }, { "value", "4" } })
  task("cascade.nvim", "none", { { "prio", "3" }, { "value", "1" } })
  task("nvim-config", "other", { { "effort", "M" }, { "prio", "2" }, { "value", "2" } })
  for _, area in ipairs({ "lib.nvim", "cascade.nvim", "nvim-config" }) do
    require("tasks_nvim.index").write_area(area, { root = root })
  end

  local function run(argv)
    local out, errs = {}, {}
    local args = vim.deepcopy(argv)
    vim.list_extend(args, { "--vault=" .. root, "--today=" .. F.TODAY })
    local code = cli.run(args, {
      out = function(t)
        out[#out + 1] = t
      end,
      err = function(t)
        errs[#errs + 1] = t
      end,
    })
    return { code = code, out = table.concat(out), err = table.concat(errs) }
  end
  local function ids(argv)
    local args = vim.deepcopy(argv)
    args[#args + 1] = "--format=ids"
    local r = run(args)
    eq(r.code, 0, r.err)
    local list = vim.split(vim.trim(r.out), "\n", { trimempty = true })
    table.sort(list)
    return list
  end

  -- ── several areas in one name ──
  local scope = assert(area_groups.resolve(root, "lib.nvim, cascade.nvim"))
  eq(scope.group, true)
  eq(scope.areas, { "cascade.nvim", "lib.nvim" })
  local none, nerr = area_groups.resolve(root, "lib.nvim,nope")
  eq(none, nil)
  has(nerr, "nope")
  eq(
    ids({ "list", "lib.nvim,cascade.nvim" }),
    { "cascade.nvim/none", "cascade.nvim/small", "lib.nvim/big", "lib.nvim/huge", "lib.nvim/mid" }
  )
  eq(run({ "list", "lib.nvim,nope" }).code, 1)
  -- the same name in estimate
  local est = run({ "estimate", "lib.nvim,nvim-config" })
  eq(est.code, 0, est.err)
  has(est.out, "4 tasks")

  -- ── --effort=>=X: at least that much, in days ──
  local f = assert(filter_opts.parse({ effort = ">=xl" }))
  eq(f.effort_min, "XL")
  eq(assert(filter_opts.parse({ effort = ">=5d" })).effort_min, "5d")
  local bad, berr = filter_opts.parse({ effort = ">=huge" })
  eq(bad, nil)
  has(berr, ">=")
  eq(ids({ "list", "--effort=>=XL" }), { "lib.nvim/big", "lib.nvim/huge" })
  eq(ids({ "list", "--effort=>=5d" }), { "lib.nvim/big", "lib.nvim/huge" })
  eq(ids({ "list", "--effort=>=L" }), { "lib.nvim/big", "lib.nvim/huge", "lib.nvim/mid" })

  -- ── --missing: what a task lacks ──
  eq(ids({ "list", "--missing=prio" }), { "cascade.nvim/small", "lib.nvim/huge" })
  eq(ids({ "list", "--missing=effort,value" }), { "cascade.nvim/none", "lib.nvim/mid" })
  local m, merr = filter_opts.parse({ missing = "prio,colour" })
  eq(m, nil)
  has(merr, "colour")
  eq(run({ "list", "--missing=" }).code, 2)
  -- prio stays optional: `check` says nothing about a task without one
  local chk = run({ "check", "lib.nvim" })
  ok(not chk.out:find("prio", 1, true), chk.out)

  -- ── --group-by=area ──
  local g = run({ "list", "lib.nvim,cascade.nvim", "--group-by=area" })
  eq(g.code, 0, g.err)
  local lines = vim.split(vim.trim(g.out), "\n", { trimempty = true })
  eq(#lines, 7, g.out)
  eq(lines[1], "# cascade.nvim\t2 tasks\t0.5 d from 1")
  ok(lines[2]:find("^cascade%.nvim/") and lines[3]:find("^cascade%.nvim/"), g.out)
  eq(lines[4], "# lib.nvim\t3 tasks\t14 d from 3")
  ok(lines[5]:find("^lib%.nvim/") and lines[7]:find("^lib%.nvim/"), g.out)
  eq(run({ "list", "--group-by=stage" }).code, 2)
  local gi = run({ "list", "lib.nvim,cascade.nvim", "--group-by=area", "--format=ids" })
  eq(gi.code, 0, gi.err)
  ok(not gi.out:find("#", 1, true), "ids carry no heading line: " .. gi.out)
  eq(vim.split(vim.trim(gi.out), "\n")[1]:match("^cascade"), "cascade")
  eq(run({ "list", "--group-by=area", "--done" }).code, 2)
  local groups = estimate.by_area(model.filter({
    { id = "a/x", area = "a", effort = "M" },
    { id = "b/y", area = "b" },
    { id = "a/z", area = "a", effort = "0.5d" },
  }, {}))
  eq(groups, {
    { area = "a", count = 2, days = 1.5, with_effort = 2 },
    { area = "b", count = 1, days = 0, with_effort = 0 },
  })
  -- a sum of day values is rounded to two places (the bits of 0.1 + 0.2 never reach a document)
  local tenths = estimate.by_area({
    { id = "a/x", area = "a", effort = "0.1d" },
    { id = "a/y", area = "a", effort = "0.2d" },
  })
  eq(tenths[1].days, 0.3)
  -- the json form carries the sums of every matching task, not only of the page
  local j = run({
    "list",
    "lib.nvim,cascade.nvim",
    "--group-by=area",
    "--format=json",
    "--limit=1",
  })
  eq(j.code, 0, j.err)
  local jdoc = vim.json.decode(j.out)
  eq(#jdoc.items, 1)
  eq(#jdoc.groups, 2)
  eq(jdoc.groups[2].area, "lib.nvim")
  eq(jdoc.groups[2].count, 3)

  -- ── the contract method `list` ──
  local doc = assert(contract.list({ effort = ">=XL", missing = { "prio" } }, { root = root }))
  eq(#doc.items, 1)
  eq(doc.items[1].id, "lib.nvim/huge")
  eq(doc.groups, nil, "no groups without group_by")
  local gdoc =
    assert(contract.list({ area = "lib.nvim,nvim-config", group_by = "area" }, { root = root }))
  eq(gdoc.total, 4)
  eq(#gdoc.groups, 2)
  eq(gdoc.groups[1].area, "lib.nvim")
  eq(gdoc.groups[1].days, 14)
  local _, gerr = contract.list({ group_by = "stage" }, { root = root })
  eq(gerr.code, "invalid_argument")
  local _, eerr = contract.list({ effort = ">=huge" }, { root = root })
  eq(eerr.code, "invalid_argument")
  ok(not eerr.message:find("^%-%-"), eerr.message)
  local _, xerr = contract.list({ missing = { "colour" } }, { root = root })
  eq(xerr.code, "invalid_argument")
  ok(vim.tbl_contains(contract.CAPABILITIES, "list_query"), "the capability list_query")

  -- ── named lists ──
  local def = assert(lists.normalize("big-ones", {
    area = "lib.nvim,cascade.nvim",
    effort = ">=L",
    missing = "value",
    group_by = "area",
  }))
  local resolved = assert(lists.resolve(def))
  eq(resolved.group_by, "area")
  eq(resolved.filter.effort_min, "L")
  eq(resolved.filter.missing, { "value" })
  local nb, nberr = lists.normalize("x", { group_by = "stage" })
  eq(nb, nil)
  has(nberr, "group_by")
  local back = lists.from_filter({ effort_min = "XL", missing = { "prio", "value" } })
  eq(back.effort, ">=XL")
  eq(back.missing, "prio,value")
  assert(lists.save("big-ones", def))
  eq(ids({ "list", "@big-ones" }), { "lib.nvim/mid" })
  -- a way to show is left over by a command that does not show lines: estimate takes the list
  local e2 = run({ "estimate", "@big-ones" })
  eq(e2.code, 0, e2.err)
  -- `lists save` writes the new words
  local saved = run({
    "lists",
    "save",
    "no-prio",
    "--missing=prio",
    "--group-by=area",
    "--area=lib.nvim,cascade.nvim",
  })
  eq(saved.code, 0, saved.err)
  local entry = assert(lists.get("no-prio"))
  eq(entry.def.missing, "prio")
  eq(entry.def.group_by, "area")
  local listed = run({ "list", "@no-prio" })
  eq(listed.code, 0, listed.err)
  has(listed.out, "# cascade.nvim\t1 task\t0.5 d from 1")
  has(listed.out, "# lib.nvim\t1 task\t6 d from 1")

  -- ── plan --write records the new words, so the refresh builds the same block ──
  local plan_scope = require("tasks_nvim.plan_scope")
  local attrs = assert(
    plan_scope.marker_attrs(
      { missing = "prio", effort = ">=L" },
      {},
      { area = "lib.nvim,cascade.nvim", root = root },
      "big"
    )
  )
  eq(attrs.missing, "prio")
  eq(attrs.effort, ">=L")
  eq(attrs.area, "lib.nvim,cascade.nvim")

  -- ── :Tasks list: the same words in the editor ──
  local vault = require("tasks_nvim.vault")
  local cmd = require("tasks_nvim.ui.cmd")
  vault.set_root(root)
  local opened, said = nil, {}
  local orig_dash, orig_notify = cmd.dashboard, vim.notify
  cmd.dashboard = function(v)
    opened = v
  end
  vim.notify = function(msg)
    said[#said + 1] = tostring(msg)
  end
  local ok_run, run_err = pcall(function()
    cmd.list({ flags = { ["group-by"] = "area" }, args = { area = "lib.nvim,cascade.nvim" } })
    ok(opened, "the dashboard opens")
    eq(#opened.tasks, 5)
    eq(opened.tasks[1].area, "cascade.nvim", "by area: cascade.nvim first")
    eq(opened.tasks[5].area, "lib.nvim")
    has(
      table.concat(said, "\n"),
      "By area: cascade.nvim: 2, 0.5 d from 1; lib.nvim: 3, 14 d from 3"
    )
    opened = nil
    cmd.list({ flags = { missing = "prio", effort = ">=L" }, args = {} })
    eq(#opened.tasks, 1)
    eq(opened.tasks[1].id, "lib.nvim/huge")
    opened, said = nil, {}
    cmd.list({ flags = { ["group-by"] = "stage" }, args = {} })
    eq(opened, nil, "an unknown grouping is refused")
    has(table.concat(said, "\n"), "group-by")
  end)
  cmd.dashboard, vim.notify = orig_dash, orig_notify
  vault.set_root(nil)
  ok(ok_run, tostring(run_err))
end
