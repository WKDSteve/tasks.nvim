-- TESTS/tasks_review_nits_w1_spec.lua -- four review nits of the first Sonnet wave: `done --no-plan-close` names a
-- project it keeps open, `reopen` brings a finished project and a learning path back (file and folder), the
-- `## Lernpfade` heading at the very end of a file counts as there, `projects --of=X --write` without a file is a usage
-- error.
-- @scans-data: the spec lists its fixture vault in the temp folder only

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has, lacks = H.eq, H.ok, H.has, H.lacks
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local check = require("tasks_nvim.check")
  local cli = require("tasks_nvim.cli")
  local index = require("tasks_nvim.index")
  local mutate = require("tasks_nvim.mutate")
  local paths = require("tasks_nvim.paths")
  local plans = require("tasks_nvim.plans")
  local scan = require("tasks_nvim.scan")

  local TODAY = F.TODAY
  local A = "lib.nvim"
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

  -- ── done --no-plan-close names the project a task directly in it would have finished ──
  local project =
    assert(plans.new(A, vim.tbl_extend("force", o, { kind = "project", title = "Vorhaben" })))
  local first =
    assert(mutate.new(A, vim.tbl_extend("force", o, { title = "Eins", project = project.id })))
  local second =
    assert(mutate.new(A, vim.tbl_extend("force", o, { title = "Zwei", project = project.id })))
  local r = run({ "done", first.id, "--no-next" })
  eq(r.code, 0, r.err)
  r = run({ "done", second.id, "--no-next", "--no-plan-close", "--done-in=aufgegangen" })
  eq(r.code, 0, r.err)
  has(r.out, "plan-kept\t" .. project.id)
  ok(require("tasks_nvim.projects").find(project.id, { root = root }), "the project is still open")

  -- ── reopen of a finished project and of a learning path, as a file and as a folder ──
  local proj2 =
    assert(plans.new(A, vim.tbl_extend("force", o, { kind = "project", title = "Zurueck" })))
  assert(require("tasks_nvim.projects").close(proj2.id, o))
  ok(scan.find_done(proj2.id, { root = root }), "finished")
  r = run({ "reopen", proj2.id })
  eq(r.code, 0, r.err)
  ok(
    H.exists(root .. "/" .. A .. "/ROADMAP/projects/" .. proj2.slug .. ".md"),
    "project file is back"
  )
  eq(scan.find_done(proj2.id, { root = root }), nil)
  lacks(H.read(root .. "/" .. A .. "/ROADMAP/projects/" .. proj2.slug .. ".md"), "closed_kind")

  local path = assert(paths.new(A, vim.tbl_extend("force", o, { title = "Pfad eins" })))
  assert(paths.close(path.id, o))
  r = run({ "reopen", path.id })
  eq(r.code, 0, r.err)
  ok(H.exists(root .. "/" .. A .. "/ROADMAP/paths/" .. path.slug .. ".md"), "path file is back")
  eq(scan.find_done(path.id, { root = root }), nil)

  local fpath = assert(paths.new(A, vim.tbl_extend("force", o, { title = "Pfad Ordner" })))
  r = run({ "folderize", fpath.id })
  eq(r.code, 0, r.err)
  local folder = root .. "/" .. A .. "/ROADMAP/paths/" .. fpath.slug
  H.write(folder .. "/assets/note.txt", "kept")
  assert(paths.close(fpath.id, o))
  eq(H.exists(folder), false, "closed: the folder left ROADMAP/paths")
  r = run({ "reopen", fpath.id })
  eq(r.code, 0, r.err)
  ok(H.exists(folder .. "/" .. fpath.slug .. ".md"), "the path file is back in its folder")
  eq(H.read(folder .. "/assets/note.txt"), "kept", "the assets came with it")

  -- ── `## Lernpfade` as the last line, without a line break after it ──
  local proj3 =
    assert(plans.new(A, vim.tbl_extend("force", o, { kind = "project", title = "Ohne Umbruch" })))
  assert(paths.new(A, vim.tbl_extend("force", o, { title = "Haengt dran", project = proj3.id })))
  local pfile = root .. "/" .. A .. "/ROADMAP/projects/" .. proj3.slug .. ".md"
  local ptext = H.read(pfile):gsub("%s+$", "") .. "\n\n## Lernpfade"
  H.write(pfile, ptext)
  assert(index.write_area(A, o))
  local res = assert(check.run({ root = root, today = TODAY }))
  for _, f in ipairs(res.findings) do
    ok(
      not (f.code == "project-no-paths-section" and f.id == proj3.id),
      "the heading at the end of the file is there"
    )
  end

  -- ── projects --of=X --write (no file) is a usage error ──
  r = run({ "projects", "--of=" .. proj3.id, "--write" })
  eq(r.code, 2, r.out .. r.err)
  has(r.err, "option needs a value: --write")
end
