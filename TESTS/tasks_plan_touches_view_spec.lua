-- TESTS/tasks_plan_touches_view_spec.lua -- `:Tasks plan <id>` shows what the plan plays into (`touches`), who plays
-- into it (`touched_by`, with the number of open contributions) and the contributions as a list of their own, apart
-- from the progress; a plan without any of it reads as before, and a marker block never changes by itself.
-- @scans-data: the folders it lists are the fixture vault in the temp folder

---@diagnostic disable: need-check-nil
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local ok = H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local plans = require("tasks_nvim.plans")
  local plan_scope = require("tasks_nvim.plan_scope")
  local plan_view = require("tasks_nvim.plan_view")

  local root = F.vault(H)
  local ship = assert(plans.new("lib.nvim", { root = root, today = F.TODAY, title = "Ship" }))
  local docs = assert(plans.new("lib.nvim", { root = root, today = F.TODAY, title = "Docs" }))
  F.task(
    H,
    root,
    "lib.nvim",
    "ship-member",
    F.meta("Ship member", "open", { { "plan", ship.id } }),
    "\nA.\n"
  )
  local contrib = F.meta("Docs page", "open", { { "plan", docs.id } })
  contrib[#contrib + 1] = { "touches", "[" .. ship.id .. "]" }
  F.task(H, root, "lib.nvim", "docs-page", contrib, "\nA.\n")
  local function view(plan_id)
    local scope = assert(plan_scope.load({ root = root, plan_id = plan_id }))
    return plan_view.markdown(scope.plan, {
      title = scope.title,
      plan_file = scope.plan_file,
      touched_by = scope.touched_by,
      contributions = scope.contributions,
    }),
      scope
  end

  -- nobody touches the plan, it touches nothing: the text has neither line nor list
  local text = view(ship.id)
  ok(text:find("Touched by:", 1, true), "ship is touched by the task docs-page")
  local plain = view(docs.id)
  ok(not plain:find("Touched by:", 1, true), "nobody names docs")
  ok(not plain:find("Plays into:", 1, true))
  ok(not plain:find("Contributions", 1, true))

  -- the head names who plays into the plan, with the open contributions; the list is its own section
  ok(text:find("Touched by: `lib.nvim/docs-page` (1 open contribution)", 1, true), text)
  local sec = text:find("## Contributions from other plans", 1, true)
  ok(sec, "a list of its own")
  ok(text:find("lib.nvim/docs-page", sec, true))
  ok(
    not text:sub(1, sec):find("Docs page", 1, true),
    "the contribution is not among the plan's own tasks"
  )

  -- the plan names plans it plays into
  H.write(
    root .. "/lib.nvim/ROADMAP/plans/" .. ship.id:match("[^/]+$") .. ".md",
    "---\ntitle: Ship\nstatus: planning\ntouches: [" .. docs.id .. "]\n---\n\nGoal.\n"
  )
  local with = view(ship.id)
  ok(with:find("Plays into: `" .. docs.id .. "`", 1, true), with)

  -- a marker block (the generated text inside another document) is left as it was
  local block = plan_view.markdown(select(2, view(ship.id)).plan, {
    plan_file = select(2, view(ship.id)).plan_file,
    touched_by = select(2, view(ship.id)).touched_by,
    contributions = select(2, view(ship.id)).contributions,
    block = true,
  })
  ok(not block:find("Plays into:", 1, true) and not block:find("Touched by:", 1, true), block)
  ok(not block:find("Contributions", 1, true))
end
