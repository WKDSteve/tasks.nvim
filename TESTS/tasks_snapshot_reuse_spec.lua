-- TESTS/tasks_snapshot_reuse_spec.lua -- what a second snapshot of a long-running engine (the hub) does not do again:
-- read the tree of a learning path whose text is the same, and look at every finished task of the vault once per
-- project. What it answers is the same as from a fresh reading.
-- @scans-data: the spec lists its fixture vault in the temp folder only

---@diagnostic disable: need-check-nil, duplicate-set-field
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line; the two functions
-- are wrapped to count their calls and put back.

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local contract = require("tasks_nvim.contract")
  local lernbaum = require("tasks_nvim.lernbaum")
  local paths = require("tasks_nvim.paths")
  local projects = require("tasks_nvim.projects")
  local root = F.vault(H)
  local function put(rel, text)
    H.write(root .. "/lib.nvim/" .. rel, text)
  end
  local function path_text(second)
    return "---\ntitle: Halb\nstatus: doing\nproject: lib.nvim/elektronik\n---\n\n## Lernpunkte\n\n- [x] Strom {xp=5} {#strom}\n"
      .. ("- [%s] Spannung → lib.nvim/spannung-messen {#spannung}\n"):format(second)
  end
  local function xp_task(xp)
    F.task(
      H,
      root,
      "lib.nvim",
      "spannung-messen",
      F.meta("Spannung messen", "open", { { "xp", tostring(xp) } })
    )
  end
  put("ROADMAP/projects/elektronik.md", "---\ntitle: Elektronik\nstatus: doing\n---\n\nLernen.\n")
  put(
    "ROADMAP/projects/aufbau.md",
    "---\ntitle: Aufbau\nstatus: doing\nrequires: [lib.nvim/elektronik]\n---\n\nDanach.\n"
  )
  put("ROADMAP/paths/halb.md", path_text(" "))
  xp_task(5)
  for i = 1, 20 do
    put(
      ("Backlog/TASKS/2026-01-04_fertig-%d.md"):format(i),
      ("---\ntitle: Fertig %d\nstatus: done\n%s---\n\nFertig.\n"):format(
        i,
        i == 1 and "project: lib.nvim/elektronik\n" or ""
      )
    )
  end

  local parsed, kinds = 0, 0
  local parse, finished_kind = lernbaum.parse, projects.finished_kind
  lernbaum.parse = function(...)
    parsed = parsed + 1
    return parse(...)
  end
  projects.finished_kind = function(...)
    kinds = kinds + 1
    return finished_kind(...)
  end
  local fine, err = pcall(function()
    local function rollup()
      parsed, kinds = 0, 0
      for _, p in ipairs(assert(contract.snapshot({ root = root })).projects) do
        if p.id == "lib.nvim/elektronik" then
          return p.rollup
        end
      end
    end
    local function xp_of(opts)
      for _, f in ipairs(assert(paths.all(vim.tbl_extend("force", { root = root }, opts)))) do
        if f.id == "lib.nvim/halb" then
          return f.tree.xp.possible, f.tree
        end
      end
    end

    -- ── the tree is read once ──
    local first = rollup()
    eq(first.paths_percent, 50)
    eq(first.tasks_done, 1)
    eq(parsed, 1, "one path, though the figures and the requirements both ask for it")
    -- the requirements ask for the kind of each finished task once; the two projects only for the one that is theirs
    ok(kinds <= 20 + 2, "finished_kind was asked " .. kinds .. " times")
    eq(rollup(), first)
    eq(parsed, 0, "nothing changed")

    -- ── a changed text is read again ──
    put("ROADMAP/paths/halb.md", path_text("x"))
    eq(rollup().paths_percent, 100)
    eq(parsed, 1)

    -- ── the XP comes from the task, also when the path stays as it is ──
    eq(xp_of({ shared = true }), 5 + 5)
    xp_task(12)
    parsed = 0
    eq(xp_of({ shared = true }), 5 + 12)
    eq(parsed, 0)

    -- ── a reader that may change the tree gets its own ──
    local _, shared = xp_of({ shared = true })
    local _, own = xp_of({})
    ok(own ~= shared, "not the shared tree")
    assert(lernbaum.set_xp(own, "strom", 99))
    eq(xp_of({ shared = true }), 5 + 12)
  end)
  lernbaum.parse, projects.finished_kind = parse, finished_kind
  assert(fine, err)
end
