-- TESTS/tasks_project_paths_contract_spec.lua -- `snapshot.projects[].rollup` counts the learning paths of a project
-- (capability `project_paths`: `paths_total`, `paths_done`, `paths_percent`), only for a project that has some, and a
-- change of such a path changes `rev` (the figures would otherwise be stale for a reader that keeps the document).
-- @scans-data: the spec lists its fixture vault in the temp folder only

---@diagnostic disable: need-check-nil
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local contract = require("tasks_nvim.contract")
  local root = F.vault(H)
  local function put(rel, text)
    H.write(root .. "/lib.nvim/" .. rel, text)
  end
  put("ROADMAP/projects/elektronik.md", "---\ntitle: Elektronik\nstatus: doing\n---\n\nLernen.\n")
  put("ROADMAP/projects/leer.md", "---\ntitle: Leer\nstatus: doing\n---\n\nKeine Pfade.\n")
  put(
    "ROADMAP/paths/halb.md",
    "---\ntitle: Halb\nstatus: doing\nproject: lib.nvim/elektronik\n---\n\n## Lernpunkte\n\n- [x] Strom {#strom}\n- [ ] Spannung {#spannung}\n"
  )
  put(
    "Backlog/FEATURES/2026-01-04_fertig.md",
    "---\ntitle: Fertig\nstatus: done\nclosed_kind: path\nproject: lib.nvim/elektronik\n---\n\nFertig.\n"
  )
  ok(vim.tbl_contains(contract.CAPABILITIES, "project_paths"), "capability project_paths")

  local function snap()
    local s = assert(contract.snapshot({ root = root }))
    local by_id = {}
    for _, p in ipairs(s.projects) do
      by_id[p.id] = p
    end
    return s, by_id
  end
  local s1, by_id = snap()
  eq(by_id["lib.nvim/elektronik"].rollup.paths_total, 2, "an open and a finished path")
  eq(by_id["lib.nvim/elektronik"].rollup.paths_done, 1)
  eq(by_id["lib.nvim/elektronik"].rollup.paths_percent, 75, "50 % and a finished one (100 %)")
  eq(by_id["lib.nvim/leer"].rollup.paths_total, nil, "a project without paths reads as before")
  eq(by_id["lib.nvim/leer"].rollup.paths_percent, nil)

  -- the path moves on: the figure and the revision change
  put(
    "ROADMAP/paths/halb.md",
    "---\ntitle: Halb\nstatus: doing\nproject: lib.nvim/elektronik\n---\n\n## Lernpunkte\n\n- [x] Strom {#strom}\n- [x] Spannung {#spannung}\n"
  )
  local s2, by_id2 = snap()
  eq(by_id2["lib.nvim/elektronik"].rollup.paths_percent, 100)
  ok(s1.rev ~= s2.rev, "a changed path of a project changes rev")
end
