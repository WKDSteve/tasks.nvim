-- TESTS/tasks_no_tag_spec.lua -- `--no-tag=a,b`: leave out the tasks carrying one of these tags (e.g. the acceptance
-- lists, tag needs-live-test) in `tasks list`, `tasks next` (text and json), `:Tasks list` and the `f` menu of the
-- dashboard. Nothing is left out by default.

---@diagnostic disable: duplicate-set-field, need-check-nil, undefined-field
-- Why: the spec replaces dash.open with a test double; values are bound with eq()/ok() in the same body.

return function(H)
  local eq, ok, has, lacks = H.eq, H.ok, H.has, H.lacks
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local cli = require("tasks_nvim.cli")
  local model = require("tasks_nvim.model")
  local filter_opts = require("tasks_nvim.filter_opts")
  local vault = require("tasks_nvim.vault")

  local root = F.vault(H)
  F.task(H, root, "lib.nvim", "plain", F.meta("Plain", "open", { { "prio", "2" } }))
  F.task(
    H,
    root,
    "lib.nvim",
    "accept",
    F.meta("Accept", "open", { { "prio", "1" }, { "tags", "[needs-live-test, ui]" } })
  )
  F.task(H, root, "lib.nvim", "ui", F.meta("Ui", "open", { { "prio", "3" }, { "tags", "[ui]" } }))
  F.task(
    H,
    root,
    "lib.nvim",
    "docs",
    F.meta("Docs", "open", { { "prio", "3" }, { "tags", "[docs]" } })
  )
  local common = { "--vault=" .. root, "--today=" .. F.TODAY }

  ---@param argv string[]
  ---@return { code: integer, out: string, err: string }
  local function run(argv)
    local out, err = {}, {}
    local args = vim.deepcopy(argv)
    vim.list_extend(args, common)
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

  ---@param text string
  ---@return string[]
  local function sorted_lines(text)
    local out = vim.split((text:gsub("\n$", "")), "\n", { plain = true, trimempty = true })
    table.sort(out)
    return out
  end

  -- ── the filter itself ────────────────────────────────────────────────────
  local f = assert(filter_opts.parse({ not_tag = "needs-live-test, docs" }))
  eq(f.not_tag, { "needs-live-test", "docs" })
  local _, perr = filter_opts.parse({ not_tag = "" })
  has(
    tostring(perr),
    "--no-tag needs a value",
    "an empty value is an error, not a filter that drops nothing"
  )
  local tasks = {
    { id = "a/x", area = "a", tags = { "needs-live-test" } },
    { id = "a/y", area = "a", tags = {} },
    { id = "a/z", area = "a", tags = { "ui", "docs" } },
  }
  local kept = model.filter(tasks, { not_tag = { "needs-live-test", "docs" } })
  eq(#kept, 1)
  eq(kept[1].id, "a/y")
  eq(#model.filter(tasks, {}), 3, "no filter: nothing left out")

  -- ── tasks list ───────────────────────────────────────────────────────────
  local r = run({ "list", "--format=ids" })
  eq(r.code, 0)
  eq(
    sorted_lines(r.out),
    { "lib.nvim/accept", "lib.nvim/docs", "lib.nvim/plain", "lib.nvim/ui" },
    "by default the acceptance list is shown"
  )
  r = run({ "list", "--no-tag=needs-live-test", "--format=ids" })
  eq(r.code, 0)
  eq(sorted_lines(r.out), { "lib.nvim/docs", "lib.nvim/plain", "lib.nvim/ui" })
  r = run({ "list", "--no-tag=needs-live-test,docs", "--format=ids" })
  eq(
    sorted_lines(r.out),
    { "lib.nvim/plain", "lib.nvim/ui" },
    "a comma list leaves out every tag named"
  )
  r = run({ "list", "--tag=ui", "--no-tag=needs-live-test", "--format=ids" })
  eq(sorted_lines(r.out), { "lib.nvim/ui" }, "with --tag both apply")
  r = run({ "list", "--no-tag=needs-live-test" })
  eq(r.code, 0)
  lacks(r.out, "lib.nvim/accept", "the text form too")
  has(r.out, "lib.nvim/plain")
  r = run({ "list", "--no-tag=" })
  eq(r.code, 2)
  has(r.err, "--no-tag needs a value")
  r = run({ "list", "--no-tag=needs-live-test", "--format=json" })
  eq(r.code, 0)
  local doc = vim.json.decode(r.out)
  local json_ids = vim.tbl_map(function(t)
    return t.id
  end, doc.items)
  table.sort(json_ids)
  eq(
    json_ids,
    { "lib.nvim/docs", "lib.nvim/plain", "lib.nvim/ui" },
    "the json form leaves it out too"
  )
  has(run({ "list", "--help" }).out, "--no-tag=a,b", "the help names the option")

  -- ── tasks next ───────────────────────────────────────────────────────────
  r = run({ "next", "--n=1" })
  eq(r.code, 0)
  has(r.out, "lib.nvim/accept", "by default the acceptance list (prio 1) is the best task")
  r = run({ "next", "--n=1", "--no-tag=needs-live-test" })
  eq(r.code, 0)
  lacks(r.out, "lib.nvim/accept")
  has(r.out, "lib.nvim/plain", "the next best one instead")
  has(
    r.out,
    "left_out: 1 ready task(s) with an excluded tag (--no-tag)",
    "and it says what it left out"
  )
  r = run({ "next", "--n=3", "--no-tag=needs-live-test", "--format=json" })
  eq(r.code, 0)
  doc = vim.json.decode(r.out)
  eq(doc.task.id, "lib.nvim/plain")
  for _, alt in ipairs(doc.alternatives) do
    ok(alt.id ~= "lib.nvim/accept", "not among the runners-up either")
  end
  eq(
    doc.left_out,
    nil,
    "left_out of the document stays the count of not_category (no contract change)"
  )
  r = run({ "next", "--n=1", "--format=json" })
  eq(vim.json.decode(r.out).task.id, "lib.nvim/accept")
  r = run({ "next", "--no-tag=" })
  eq(r.code, 2)
  has(r.err, "--no-tag needs a value")

  -- ── plan, estimate, quickwins take the filters of list, this one too ─────
  r = run({ "plan", "lib.nvim", "--format=ids" })
  eq(r.code, 0)
  has(r.out, "lib.nvim/accept")
  r = run({ "plan", "lib.nvim", "--no-tag=needs-live-test", "--format=ids" })
  eq(r.code, 0)
  lacks(r.out, "lib.nvim/accept", "plan leaves it out")
  has(r.out, "lib.nvim/plain")
  r = run({ "estimate", "lib.nvim", "--no-tag=needs-live-test" })
  eq(r.code, 0, "estimate takes it: " .. r.err)
  r = run({ "quickwins", "lib.nvim", "--no-tag=needs-live-test" })
  eq(r.code, 0, "quickwins takes it: " .. r.err)
  -- a `plan --write` block records it, so the refresh after a finish builds the same block
  local attrs = assert(
    require("tasks_nvim.plan_scope").marker_attrs(
      { not_tag = "needs-live-test" },
      {},
      { area = "lib.nvim", root = root }
    )
  )
  eq(attrs.not_tag, "needs-live-test")
  local _, merr = require("tasks_nvim.plan_scope").marker_attrs(
    { not_tag = "a--b" },
    {},
    { area = "lib.nvim", root = root }
  )
  has(tostring(merr), "--no-tag=a--b cannot be recorded", "the error names the option as typed")

  -- ── :Tasks list --no-tag= (the picker) ───────────────────────────────────
  vault.set_root(root)
  local dash = require("tasks_nvim.ui.dash")
  local cmd = require("tasks_nvim.ui.cmd")
  local orig_open = dash.open
  local opened
  dash.open = function(v)
    opened = v
  end
  cmd.dashboard = nil
  cmd.list({ flags = {}, args = {} })
  eq(#opened.tasks, 4, "the picker shows the acceptance list by default")
  opened = nil
  cmd.list({ flags = { ["no-tag"] = "needs-live-test" }, args = {} })
  dash.open = orig_open
  local picked = vim.tbl_map(function(t)
    return t.id
  end, opened.tasks)
  table.sort(picked)
  eq(picked, { "lib.nvim/docs", "lib.nvim/plain", "lib.nvim/ui" })
  eq(opened.filter.not_tag, { "needs-live-test" }, "the filter the picker keeps")

  local flags = {}
  for _, route in ipairs(require("tasks_nvim.ui.routes").routes({ flat = true })) do
    if table.concat(route.path, " ") == "list" then
      for _, fl in ipairs(route.flags or {}) do
        flags[fl.name] = fl
      end
    end
  end
  ok(flags["no-tag"], "`:Tasks list` takes --no-tag=")

  -- ── the `f` menu of the dashboard ────────────────────────────────────────
  local core = require("tasks_nvim.ui.dash_core")
  ok(vim.tbl_contains(core.FILTER_DIMS, "no-tag"), "the f menu offers no-tag")
  eq(
    core.dim_choices("no-tag", { { tags = { "ui", "needs-live-test" } } }),
    { "needs-live-test", "ui" }
  )
  local nf = core.set_dim({}, "no-tag", "needs-live-test")
  eq(nf.not_tag, { "needs-live-test" })
  eq(core.chips(nf), { "without tag: needs-live-test" }, "the chip says what is hidden")
  eq(core.set_dim(nf, "no-tag", nil).not_tag, nil, "nil clears it")
  local stored = core.filter_to_options(nf)
  eq(stored.not_tag, "needs-live-test")
  eq(core.filter_from_stored(stored).not_tag, { "needs-live-test" }, "kept between sessions")

  -- the menu itself: `f`, then `no-tag`, then a tag the open tasks carry
  local orig_select = vim.ui.select
  local offered = {}
  local answers = { "no-tag", "needs-live-test" }
  vim.ui.select = function(items, opts, on_choice)
    offered[#offered + 1] = { prompt = opts.prompt, items = items }
    on_choice(table.remove(answers, 1))
  end
  local state = { root = root, filter = {}, persist = false }
  local after_calls = 0
  dash.set_filter(state, function()
    after_calls = after_calls + 1
  end)
  vim.ui.select = orig_select
  ok(vim.tbl_contains(offered[1].items, "no-tag"), "the f menu lists no-tag")
  eq(offered[2].prompt, "Filter no-tag")
  ok(
    vim.tbl_contains(offered[2].items, "needs-live-test")
      and vim.tbl_contains(offered[2].items, "docs"),
    "it offers the tags of the open tasks: " .. table.concat(offered[2].items, ",")
  )
  eq(state.filter.not_tag, { "needs-live-test" })
  eq(after_calls, 1)
end
