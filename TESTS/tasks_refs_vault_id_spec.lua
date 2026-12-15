-- TESTS/tasks_refs_vault_id_spec.lua -- a `refs:` entry that names an id of the vault is read as an id (staleness does not look for it as a file), and `check` warns `ref-unknown` for one that names nothing; paths of the same shape and `repo@sha` stay what they are.
-- @scans-data (what it lists is a fixture vault in a temp folder)

---@diagnostic disable: need-check-nil

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local staleness = require("tasks_nvim.staleness")
  local plans = require("tasks_nvim.plans")

  -- ── classify ────────────────────────────────────────────────────────────────
  local areas = { ["lib.nvim"] = true, ["cascade.nvim"] = true, ALL = true }
  eq({ staleness.classify("lib.nvim/some-task", areas) }, { "id", "lib.nvim/some-task" }, "an id")
  eq(
    { staleness.classify("ALL/2026-12-06_querschnitt", areas) },
    { "id", "ALL/2026-12-06_querschnitt" },
    "a report id"
  )
  eq(
    { staleness.classify("lib.nvim/some-task") },
    { "path", "lib.nvim/some-task" },
    "no areas: a path"
  )
  eq({ staleness.classify("docs/x.md", areas) }, { "path", "docs/x.md" }, "an unknown area: a path")
  eq({ staleness.classify("lua/x", areas) }, { "path", "lua/x" }, "lua is no area")
  eq(
    { staleness.classify("lib.nvim/README.md", areas) },
    { "path", "lib.nvim/README.md" },
    "a file name with an extension"
  )
  eq(
    { staleness.classify("lib.nvim/lua/x.lua", areas) },
    { "path", "lib.nvim/lua/x.lua" },
    "three parts: a path"
  )
  eq(staleness.classify("lib.nvim@803de65", areas), "skip", "a commit")

  -- ── check ───────────────────────────────────────────────────────────────────
  local root = F.vault(H)
  F.task(H, root, "lib.nvim", "target", F.meta("Target", "open"))
  H.write(
    root .. "/cascade.nvim/Backlog/TASKS/2026-09-01_finished.md",
    F.text(F.meta("Finished", "done"))
  )
  local plan = assert(plans.new("lib.nvim", { root = root, today = F.TODAY, title = "Ship" }))
  F.task(
    H,
    root,
    "lib.nvim",
    "refers",
    F.meta("Refers", "open", {
      {
        "refs",
        ("[lib.nvim/target, cascade.nvim/finished, %s, lib.nvim/gone-away, docs/x.md, lib.nvim/README.md, lib.nvim@803de65]"):format(
          plan.id
        ),
      },
    })
  )
  local found = {}
  for _, f in
    ipairs(assert(require("tasks_nvim.check").run({ root = root, today = F.TODAY })).findings)
  do
    if f.code == "ref-unknown" then
      found[#found + 1] = f
    end
  end
  eq(#found, 1, "one ref names nothing: " .. vim.inspect(found))
  eq(found[1].id, "lib.nvim/refers", "on the task that has it")
  ok(found[1].message:find("lib.nvim/gone-away", 1, true), "naming it: " .. found[1].message)

  -- staleness does not look for an id as a file: it is skipped, only the path is unresolved
  staleness.reset_cache()
  local report = staleness.compute({
    {
      id = "lib.nvim/x",
      area = "lib.nvim",
      refs = { "lib.nvim/target", "lib.nvim/gone-away", "docs/x.md" },
      updated = "2026-10-01",
    },
  }, { root = root, repo_bases = { H.tmpdir() }, extra_bases = {} })
  eq(report.unresolved, 1, "only docs/x.md is unresolved: " .. vim.inspect(report))
  eq(report.skipped, 2, "the two ids are skipped")
end
