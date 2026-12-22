-- TESTS/tasks_project_kind_spec.lua -- `project_kind: learning` marks a project of learning paths: written by
-- `project-new --template=learning`, changed and removed by `set` and `project_set`, handed on in
-- `snapshot.projects[]` (capability `project_kind`), judged by `check` (`project-bad-kind`, `project-kind-missing`),
-- and no fault of the finished project in the Backlog.
-- @scans-data: the spec lists its fixture vault in the temp folder only

---@diagnostic disable: need-check-nil
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has, lacks = H.eq, H.ok, H.has, H.lacks
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local check = require("tasks_nvim.check")
  local cli = require("tasks_nvim.cli")
  local contract = require("tasks_nvim.contract")
  local ops_mod = require("tasks_nvim.ops")
  local projects = require("tasks_nvim.projects")

  local TODAY = "2026-12-22"
  local root = F.vault(H)
  local A = "lib.nvim"
  local o = { root = root, today = TODAY }

  local function run(argv)
    local out, err = {}, {}
    vim.list_extend(argv, { "--vault=" .. root, "--today=" .. TODAY })
    local code = cli.run(argv, {
      out = function(t)
        out[#out + 1] = t
      end,
      err = function(t)
        err[#err + 1] = t
      end,
    })
    return code, table.concat(out), table.concat(err)
  end
  local function file_of(slug)
    return root .. "/" .. A .. "/ROADMAP/projects/" .. slug .. ".md"
  end
  local function put(rel, text)
    H.write(root .. "/" .. A .. "/" .. rel, text)
  end
  local function in_snapshot(id)
    for _, p in ipairs(assert(contract.snapshot({ root = root })).projects) do
      if p.id == id then
        return p
      end
    end
  end
  local function codes(id)
    local out = {}
    for _, f in ipairs(assert(check.run({ root = root })).findings) do
      if f.id == id then
        out[#out + 1] = f.severity .. " " .. f.code
      end
    end
    return out
  end

  ok(vim.tbl_contains(contract.CAPABILITIES, "project_kind"), "capability project_kind")

  -- ── the template writes the mark, a plain project has none ──
  local code, _, err = run({ "project-new", A, "Kurs", "--template=learning" })
  eq(code, 0, err)
  has(H.read(file_of("kurs")), "\nproject_kind: learning\n")
  eq(projects.find(A .. "/kurs", o).project_kind, "learning")
  eq(in_snapshot(A .. "/kurs").project_kind, "learning")
  code, _, err = run({ "project-new", A, "Arbeit" })
  eq(code, 0, err)
  lacks(H.read(file_of("arbeit")), "project_kind")
  eq(in_snapshot(A .. "/arbeit").project_kind, nil, "a project of work reads as before")
  -- a plan and a path of the same template carry no such key
  code, _, err = run({ "plan-new", A, "Lernplan", "--template=learning" })
  eq(code, 0, err)
  lacks(H.read(root .. "/" .. A .. "/ROADMAP/plans/lernplan.md"), "project_kind")

  -- ── set: takes it away, writes it, refuses another word (also over a value that is wrong already) ──
  code, _, err = run({ "set", A .. "/kurs", "project_kind=" })
  eq(code, 0, err)
  lacks(H.read(file_of("kurs")), "project_kind")
  code, _, err = run({ "set", A .. "/kurs", "project_kind=learning" })
  eq(code, 0, err)
  has(H.read(file_of("kurs")), "\nproject_kind: learning\n")
  code, _, err = run({ "set", A .. "/kurs", "project_kind=work" })
  ok(code ~= 0, "an unknown word is refused")
  has(err, "unknown project_kind 'work'")
  has(H.read(file_of("kurs")), "\nproject_kind: learning\n", "nothing written")
  local doc = assert(ops_mod.run({
    ops = { { op = "project_set", id = A .. "/arbeit", patch = { project_kind = "learning" } } },
  }, o))
  eq(doc.results[1].ok, true, vim.inspect(doc.results[1]))
  eq(in_snapshot(A .. "/arbeit").project_kind, "learning")
  doc = assert(ops_mod.run({ ops = { doc.results[1].inverse } }, o))
  eq(doc.results[1].ok, true, vim.inspect(doc.results[1]))
  eq(in_snapshot(A .. "/arbeit").project_kind, nil, "the inverse takes it away again")

  put(
    "ROADMAP/projects/falsch.md",
    "---\ntitle: Falsch\nstatus: planning\nproject_kind: hobby\n---\n\nText.\n"
  )
  ok(
    vim.tbl_contains(codes(A .. "/falsch"), "error project-bad-kind"),
    "check names the wrong word"
  )
  code, _, err = run({ "set", A .. "/falsch", "project_kind=work" })
  ok(code ~= 0, "one wrong word is not replaced by another")
  has(err, "unknown project_kind 'work'")

  -- ── check: learning paths, no plan, no mark ──
  local HINT = "info project-kind-missing"
  put("ROADMAP/projects/alt.md", "---\ntitle: Alt\nstatus: planning\n---\n\n## Lernpfade\n")
  ok(not vim.tbl_contains(codes(A .. "/alt"), HINT), "no path: nothing to say")
  put(
    "ROADMAP/paths/erster.md",
    "---\ntitle: Erster\nstatus: planning\nproject: lib.nvim/alt\n---\n\n## Lernpunkte\n\n- [ ] Eins {#eins}\n"
  )
  ok(vim.tbl_contains(codes(A .. "/alt"), HINT), "a path, no plan, no mark")
  -- a project of work with a path: an open plan, then the same plan finished
  put(
    "ROADMAP/plans/bau.md",
    "---\ntitle: Bau\nstatus: planning\nproject: lib.nvim/alt\n---\n\nText.\n"
  )
  ok(not vim.tbl_contains(codes(A .. "/alt"), HINT), "an open plan: a project of work")
  vim.fn.delete(root .. "/" .. A .. "/ROADMAP/plans/bau.md")
  put(
    "Backlog/FEATURES/2026-12-20_bau.md",
    "---\ntitle: Bau\nstatus: done\nclosed_kind: plan\nproject: lib.nvim/alt\n---\n\nText.\n"
  )
  ok(not vim.tbl_contains(codes(A .. "/alt"), HINT), "a finished plan counts too")
  vim.fn.delete(root .. "/" .. A .. "/Backlog/FEATURES/2026-12-20_bau.md")
  ok(vim.tbl_contains(codes(A .. "/alt"), HINT), "without the plan the hint is back")
  code, _, err = run({ "set", A .. "/alt", "project_kind=learning" })
  eq(code, 0, err)
  ok(not vim.tbl_contains(codes(A .. "/alt"), HINT), "marked: silent")

  -- ── a finished learning project is a sound Backlog file (`kind: learning` would be an unknown task kind) ──
  code, _, err = run({ "project-close", A .. "/kurs" })
  eq(code, 0, err)
  local closed
  for _, item in ipairs(projects.finished_items(o)) do
    if item.id == A .. "/kurs" then
      closed = item
    end
  end
  eq(closed.valid, true, vim.inspect(closed.errors))
  eq(closed.meta.project_kind, "learning", "the mark stays in the finished file")
end
