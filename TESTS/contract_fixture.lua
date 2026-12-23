-- TESTS/contract_fixture.lua -- the synthetic vault the contract is tested and its golden files are made from.
-- Never the real vault, never anybody's private area: every name, title and path here is made up. Every date is fixed,
-- so the bytes of every file (and with them every `etag`, `rev` and `digest`) are the same on every machine and run.
--
-- What it holds, on purpose: every readiness state (ready, waiting, stuck, freed, parked with a `waits_for`, decision, a cycle, a
-- finished blocker), a plan file with phases, a same-file conflict, an absolute `refs:` entry, a hostile title, a
-- non-ASCII title, steps, a broken task, a task that says `done` inside `ROADMAP/`, and a task with a status nobody knows.

local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")

local M = {}

local DATE = "2026-01-01"

---@param H table
---@param root string
---@param area string
---@param slug string
---@param extra table[]   # `{ key, rawvalue }` lines after the title and status
---@param status? string
---@param title? string
---@param body? string
local function task(H, root, area, slug, extra, status, title, body)
  local meta = { { "title", title or ("Task " .. slug) }, { "status", status or "open" } }
  for _, kv in ipairs(extra) do
    meta[#meta + 1] = kv
  end
  meta[#meta + 1] = { "created", DATE }
  meta[#meta + 1] = { "updated", DATE }
  F.task(H, root, area, slug, meta, body or "\nA summary line for " .. slug .. ".\n")
end

---Build the vault under a fresh temp dir.
---@param H table
---@return string root  # forward slashes, no trailing slash
function M.build(H)
  local root = F.vault(H)
  vim.fn.mkdir(root .. "/lib.nvim/ROADMAP/tasks", "p")
  vim.fn.mkdir(root .. "/lib.nvim/ROADMAP/plans", "p")
  vim.fn.mkdir(root .. "/cascade.nvim/ROADMAP/tasks", "p")

  -- ready, with steps, tags, an absolute ref, a hostile title and a same-file ref shared with `alpha-twin`
  task(
    H,
    root,
    "lib.nvim",
    "alpha",
    {
      { "kind", "feature" },
      { "prio", "1" },
      { "effort", "S" },
      { "value", "5" },
      { "actor", "cdx" },
      { "tags", "[ui, docs]" },
      { "scope", "[ui, usercmd]" },
      {
        "refs",
        "[docs/shared.md, /abs/outside/secret.md, C:/Users/someone/private/notes.md, repo@abc1234]",
      },
    },
    "open",
    'Alpha <script>alert(1)</script> & "quotes" \\ slash',
    "\nThe body of alpha.\n\n## Plan\n\n- [x] 1. first\n- [ ] 2. second\n- [ ] 3. third (dropped)\n\n\n## Offene Fragen\n\n### Which format? [q1]\nA line of text.\n- [ ] Section (empfohlen)\n- [ ] Frontmatter\n\n### Settled already [q2]\n- [x] Yes\n- [ ] No\n\n<!-- testing:sheets:begin -->\n## Test sheets\n\n- **One** (`one`): automated part green, waiting for your judgement\n<!-- testing:sheets:states one=inbox two=green -->\n<!-- testing:sheets:end -->\n"
  )
  task(H, root, "lib.nvim", "alpha-twin", {
    { "prio", "1" },
    { "effort", "XS" },
    -- a learning task: `next` with `not_category` leaves it out
    { "category", "[learning]" },
    { "refs", "[docs/shared.md]" },
  }, "open", "Twin of alpha (same file)")

  -- waits for an open blocker; value without effort, effort without value
  task(H, root, "lib.nvim", "beta", {
    { "prio", "2" },
    { "effort", "2d" },
    { "blocked_by", "[lib.nvim/alpha]" },
    { "remind", "2026-01-20" },
    -- the day it was begun (capability `started`)
    { "started", "2025-12-29" },
  }, "doing", "Beta waits for alpha")
  task(
    H,
    root,
    "lib.nvim",
    "gamma",
    { { "prio", "3" }, { "value", "2" } },
    "decision",
    "Gamma is a decision"
  )

  -- parked, and a task stuck behind it
  task(
    H,
    root,
    "lib.nvim",
    "delta",
    { { "prio", "3" }, { "waits_for", "mac" } },
    "parked",
    "Delta is parked"
  )
  task(
    H,
    root,
    "lib.nvim",
    "epsilon",
    { { "blocked_by", "[lib.nvim/delta]" } },
    "blocked",
    "Epsilon is stuck behind a parked task"
  )

  -- a cycle over hard edges
  task(H, root, "lib.nvim", "cyc-a", { { "blocked_by", "[lib.nvim/cyc-b]" } }, "open", "Cycle A")
  task(H, root, "lib.nvim", "cyc-b", { { "blocked_by", "[lib.nvim/cyc-a]" } }, "open", "Cycle B")

  -- a fraction of `order`, non-ASCII text
  task(
    H,
    root,
    "lib.nvim",
    "order-a",
    { { "prio", "2" }, { "order", "1.5" }, { "effort", "M" } },
    "open",
    "Größe 日本 \240\159\152\128"
  )

  -- not in the list: a finished task left in ROADMAP, a status nobody knows
  task(H, root, "lib.nvim", "done-here", {}, "done", "Done but still in ROADMAP")
  task(H, root, "lib.nvim", "odd-status", {}, "wip", "A status nobody knows")

  -- broken: values out of range (still in the document, valid = false)
  task(
    H,
    root,
    "lib.nvim",
    "broken",
    { { "prio", "9" }, { "effort", "huge" } },
    "open",
    "Broken task"
  )

  -- a plan with phases; two tasks of it, a task that waits on `alpha` from another area, a finished blocker
  H.write(
    root .. "/lib.nvim/ROADMAP/plans/the-plan.md",
    "---\ntitle: The plan\nstatus: doing\nareas: [lib.nvim, cascade.nvim]\nphase_order: [build, test]\nproject: lib.nvim/the-project\nphase: first\nlinks: [https://example.org/issues/1]\ncreated: "
      .. DATE
      .. "\nupdated: "
      .. DATE
      .. "\n---\n\nA plan of the fixture vault.\n"
  )
  -- a project that holds the plan (and nothing else): the level above plans; in its folder form, with a link and an
  -- asset
  vim.fn.mkdir(root .. "/lib.nvim/ROADMAP/projects/the-project/assets", "p")
  H.write(root .. "/lib.nvim/ROADMAP/projects/the-project/assets/brief.pdf", "%PDF-1.4 brief")
  -- an icon and a cover (capability `icon`): the icon is there, the cover is not (`check`: `cover-missing`)
  H.write(root .. "/lib.nvim/ROADMAP/projects/the-project/assets/icon.svg", "<svg/>")
  H.write(
    root .. "/lib.nvim/ROADMAP/projects/the-project/the-project.md",
    "---\ntitle: The project\nstatus: doing\nareas: [lib.nvim]\nphase_order: [first, second]\nlinks: [https://example.org/brief]\nicon: assets/icon.svg\ncover: assets/cover.png\ncreated: "
      .. DATE
      .. "\nupdated: "
      .. DATE
      .. "\n---\n\nA project of the fixture vault.\n"
  )
  task(H, root, "cascade.nvim", "zeta", {
    { "prio", "2" },
    { "effort", "S" },
    { "value", "4" },
    { "actor", "me" },
    { "plan", "lib.nvim/the-plan" },
    { "phase", "build" },
  }, "open", "Zeta builds")
  task(
    H,
    root,
    "cascade.nvim",
    "eta",
    { { "effort", "S" }, { "plan", "lib.nvim/the-plan" }, { "phase", "test" } },
    "open",
    "Eta tests"
  )
  task(H, root, "cascade.nvim", "theta", {
    { "blocked_by", "[lib.nvim/old-done]" },
    { "refs", "[lib.nvim@abc1234, lua/x.lua]" },
    { "links", "[https://example.org/docs#intro, http://example.com]" },
    -- places in code (capability `code_places`): one in the area's repo, one in another repo
    { "code", "[lua/cascade/init.lua#M.setup, lib.nvim:lua/x.lua]" },
    -- an emoji icon (capability `icon`), U+1F980 written as bytes so the file stays ASCII
    { "icon", "\240\159\166\128" },
  }, "blocked", "Theta was blocked by a finished task")
  task(
    H,
    root,
    "cascade.nvim",
    "iota",
    { { "blocked_by", "[lib.nvim/alpha]" }, { "start", "2026-02-01" }, { "due", "2026-03-01" } },
    "open",
    "Iota waits across areas"
  )
  H.write(
    root .. "/lib.nvim/Backlog/TASKS/2026-01-02_old-done.md",
    "---\ntitle: Old and done\nstatus: done\ndone_in: lib.nvim@abc1234\nremind: 2026-02-01\ncreated: "
      .. DATE
      .. "\nupdated: "
      .. DATE
      .. "\n---\n\nFinished long ago.\n"
  )
  -- more finished tasks for `finished`: two areas, two months and weeks, a bucket each, no effort, no date in the name
  H.write(
    root .. "/lib.nvim/Backlog/TASKS/2025-12-30_shipped-bug.md",
    "---\ntitle: Shipped bug\nstatus: done\nkind: bug\nprio: 1\neffort: 2d\ntags: [fix]\nplan: lib.nvim/the-plan\nphase: build\ndone_in: lib.nvim@def5678\ncommits: [lib.nvim@def5678, buffer-ctx.nvim@1234abc]\nci: green\ncreated: "
      .. DATE
      .. "\nupdated: "
      .. DATE
      .. "\n---\n\nFixed.\n"
  )
  H.write(
    root .. "/cascade.nvim/Backlog/FEATURES/2025-12-31_shipped-feature.md",
    "---\ntitle: Shipped feature\nstatus: done\nkind: feature\nprio: 2\neffort: M\noutcome: learned\ncreated: "
      .. DATE
      .. "\nupdated: "
      .. DATE
      .. "\n---\n\nBuilt.\n"
  )
  H.write(
    root .. "/cascade.nvim/Backlog/TASKS/2026-01-02_no-effort.md",
    "---\ntitle: Done without an effort\nstatus: done\ncreated: "
      .. DATE
      .. "\nupdated: "
      .. DATE
      .. "\n---\n\nNo size.\n"
  )
  H.write(
    root .. "/lib.nvim/Backlog/TASKS/undated-leftover.md",
    "---\ntitle: Done, no date in the name\nstatus: done\nkind: task\ncreated: "
      .. DATE
      .. "\nupdated: "
      .. DATE
      .. "\n---\n\nMoved by hand.\n"
  )

  -- the series of the overview figures (`tasks_nvim.history`): two months, a day both areas have a row for, a line
  -- that is no row (the document names it and goes on)
  H.write(
    root .. "/_Telemetry/history/2025-12.jsonl",
    table.concat({
      '{"area":"lib.nvim","at":"2025-12-30T18:00:00Z","day":"2025-12-30","days":3.5,"open":4,"state":{"ready":2,"waiting":2},"status":{"blocked":1,"open":3},"v":1,"value":7,"with_effort":2,"with_value":2}',
      '{"area":"cascade.nvim","at":"2025-12-31T09:00:00Z","day":"2025-12-31","days":0,"open":1,"src":"git","state":{"parked":1},"status":{"parked":1},"v":1,"value":0,"with_effort":0,"with_value":0}',
      "",
    }, "\n")
  )
  H.write(
    root .. "/_Telemetry/history/2026-01.jsonl",
    table.concat({
      '{"area":"lib.nvim","at":"2026-01-01T08:00:00Z","day":"2026-01-01","days":5,"open":6,"state":{"decision":1,"ready":3,"stuck":1,"waiting":1},"status":{"blocked":1,"decision":1,"doing":1,"open":3},"v":1,"value":12,"with_effort":3,"with_value":4}',
      "not a row",
      "",
    }, "\n")
  )

  -- the figures by field (capability `history_dimensions`): lib.nvim writes them on 2026-02-02 and cascade.nvim a day
  -- later, so the point of the first day has none (cascade.nvim's last row is older and has none: never zeros made up)
  H.write(
    root .. "/_Telemetry/history/2026-02.jsonl",
    table.concat({
      '{"area":"lib.nvim","at":"2026-02-02T08:00:00Z","by_actor":{"cdx":4,"me":1,"none":1},"by_effort":{"M":2,"S":1,"days":1,"none":2},"by_kind":{"bug":1,"feature":3,"none":2},"by_prio":{"1":1,"3":2,"none":3},"by_severity":{"high":1,"none":5},"by_value":{"3":2,"5":1,"none":3},"day":"2026-02-02","days":5,"open":6,"state":{"decision":1,"ready":3,"stuck":1,"waiting":1},"status":{"blocked":1,"decision":1,"doing":1,"open":3},"v":1,"value":12,"with_effort":3,"with_value":4}',
      '{"area":"cascade.nvim","at":"2026-02-03T08:00:00Z","by_actor":{"none":1},"by_effort":{"none":1},"by_kind":{"task":1},"by_prio":{"2":1},"by_severity":{"none":1},"by_value":{"none":1},"day":"2026-02-03","days":0,"open":1,"state":{"parked":1},"status":{"parked":1},"v":1,"value":0,"with_effort":0,"with_value":0}',
      "",
    }, "\n")
  )

  -- saved views: one per way to draw, and one that is no view (a display nobody knows), which the document names as a problem
  vim.fn.mkdir(root .. "/lib.nvim/ROADMAP/views", "p")
  local function view(slug, head)
    H.write(
      root .. "/lib.nvim/ROADMAP/views/" .. slug .. ".md",
      "---\n" .. head .. "\ncreated: " .. DATE .. "\nupdated: " .. DATE .. "\n---\n\n"
    )
  end
  view(
    "by-status",
    "title: Columns by status\ndisplay: columns\ngroup_by: status\nsel_statuses: [open, doing, parked]"
  )
  view(
    "prio-by-actor",
    "title: Prio by actor\ndisplay: matrix\ngroup_by: prio\ngroup_by2: actor\ncollapsed: ['3']\n"
      .. "sel_areas: [lib.nvim, cascade.nvim]\nsel_tags: [golden]\nsel_no_tags: [needs-live-test]\nsel_query: build"
  )
  view("broken", "title: A view nobody can draw\ndisplay: cube\ngroup_by: status")
  return root
end

return M
