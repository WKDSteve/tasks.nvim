-- TESTS/tasks_reports_spec.lua -- reports and reference works of the vault (`tasks_nvim.reports`, documents
-- `tasks.reports` and `tasks.report`, CLI `tasks reports` and `tasks report`): the list with titles and days from
-- whatever form the file has, the files of the folder of data beside a report, and the table of references that lead
-- somewhere (a task open or finished, a report, a file of the vault, a commit), with nothing that does not exist (a
-- typo, a file that is gone, a path out of the vault, a web or mail address).
-- @scans-data: the folders it lists are the fixture vault in the temp folder

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local api = require("tasks_nvim.api")
  local cli = require("tasks_nvim.cli")
  local fsio_is_file = require("tasks_nvim.fsio").is_file

  local root = F.vault(H)
  F.task(H, root, "lib.nvim", "alpha", F.meta("Alpha", "open"))
  H.write(
    root .. "/lib.nvim/Backlog/TASKS/2026-01-02_old-done.md",
    "---\ntitle: Old done\nstatus: done\n---\n\nFinished.\n"
  )
  require("tasks_nvim.index").write_area("lib.nvim", { root = root })

  local dir = root .. "/lib.nvim/ROADMAP/reports"
  -- a file beside the vault that a link climbs to: it exists, and is still no reference
  H.write(vim.fs.dirname(root) .. "/outside.txt", "beside the vault\n")
  H.write(
    dir .. "/2026-01-10_spike.md",
    table.concat({
      "# Spike",
      "",
      "Open `lib.nvim/alpha`, finished `lib.nvim/old-done`, a typo `lib.nvim/alpah`, an area that is none `nope/alpha`.",
      "[status](../nachschlagewerke/status.md) [data](2026-01-10_spike-daten/a.csv) [gone](gone.csv)",
      "[out](../../../../outside.txt) [abs](/etc/passwd) [web](https://example.org/x) [anchor](#top)",
      "[the tool](../../../TOOLS/tool.md) [blank](2026-01-10_spike-daten/with%20blank.txt)",
      "lib.nvim@1a2b3c4 tasks.nvim@deadbeefcafe mail rick@deadbeef.com short x@abc12 `lib.nvim/2026-01-05_older`",
      "[angle](<2026-01-10_spike-daten/with blank.txt>) [hidden](../../../.hidden/x.txt) [same](../nachschlagewerke/same.md)",
      "A typo a hundred times: " .. ("lib.nvim/alpah "):rep(100),
      "Landed in cascade.nvim@abcdef1. [overview](2026-01-10_spike-daten/Übersicht.md)",
      "",
    }, "\n")
  )
  -- a report and a reference work of one name are two documents
  H.write(dir .. "/same.md", "# Same report\n")
  H.write(root .. "/lib.nvim/ROADMAP/nachschlagewerke/same.md", "# Same reference\n")
  H.write(root .. "/.hidden/x.txt", "hidden\n")
  H.write(dir .. "/2026-01-10_spike-daten/a.csv", "a;b\n")
  H.write(dir .. "/2026-01-10_spike-daten/with blank.txt", "x\n")
  H.write(dir .. "/2026-01-10_spike-daten/Übersicht.md", "# Übersicht\n")
  H.write(dir .. "/2026-01-10_spike-daten/deep/b.json", "{}\n")
  -- a folder of a longer report name belongs to that one, not to the shorter
  H.write(dir .. "/2026-01-10_spike-zwei.md", "# Spike zwei\n")
  H.write(dir .. "/2026-01-10_spike-zwei-daten/c.csv", "c\n")
  H.write(dir .. "/2026-01-05_older.md", "---\ntitle: Older report\n---\n\nText.\n")
  H.write(dir .. "/no-form.md", "Only words.\n")
  H.write(root .. "/lib.nvim/ROADMAP/nachschlagewerke/status.md", "# Status\n\nStand 2026-01-09\n")
  H.write(root .. "/TOOLS/tool.md", "# A tool\n")

  local function call(method, params)
    local text = api.call(method, { params = params or {} }, { root = root, today = F.TODAY })
    return vim.json.decode(text), text
  end

  -- ── the list ──
  local list, list_text = call("reports", { area = "lib.nvim" })
  eq(list.kind, "tasks.reports", list_text)
  local ids = vim.tbl_map(function(r)
    return r.id
  end, list.items)
  eq(ids, {
    "lib.nvim/2026-01-10_spike",
    "lib.nvim/2026-01-10_spike-zwei",
    "lib.nvim/ref/status",
    "lib.nvim/2026-01-05_older",
    "lib.nvim/no-form",
    "lib.nvim/ref/same",
    "lib.nvim/same",
  })
  local by = {}
  for _, r in ipairs(list.items) do
    by[r.id] = r
  end
  eq(by["lib.nvim/2026-01-10_spike"].title, "Spike")
  eq(by["lib.nvim/2026-01-10_spike"].date, "2026-01-10")
  eq(by["lib.nvim/2026-01-10_spike"].files, {
    "2026-01-10_spike-daten/a.csv",
    "2026-01-10_spike-daten/deep/b.json",
    "2026-01-10_spike-daten/with blank.txt",
    "2026-01-10_spike-daten/Übersicht.md",
  })
  eq(by["lib.nvim/2026-01-10_spike-zwei"].files, { "2026-01-10_spike-zwei-daten/c.csv" })
  eq(by["lib.nvim/2026-01-05_older"].title, "Older report", "the title of the frontmatter")
  eq(by["lib.nvim/no-form"].title, "no-form", "a file without the form: its name")
  eq(by["lib.nvim/no-form"].date, nil)
  eq(by["lib.nvim/ref/status"].kind, "reference")
  eq(by["lib.nvim/ref/status"].date, "2026-01-09", "a reference work: the day of its Stand line")
  ok(not list_text:find(root, 1, true), "no path of this machine")
  -- an id has only the signs a query of a hub takes as plain text (letters, digits, `.`, `_`, `-`, `/`)
  for _, id in ipairs(ids) do
    ok(id:match("^[%w%._%-/]+$") ~= nil, id .. " has a sign a query refuses")
  end
  eq(#call("reports", { area = "lib.nvim", kind = "reference" }).items, 2)
  -- one name in both folders: two ids, each opens its own document
  eq(call("report", { id = "lib.nvim/same" }).report.title, "Same report")
  eq(call("report", { id = "lib.nvim/ref/same" }).report.title, "Same reference")
  eq(
    call("report", { id = "lib.nvim/ref/2026-01-05_older" }).code,
    "not_found",
    "a report is no reference work"
  )
  eq(call("report", { id = "lib.nvim/ref/" }).code, "not_found")
  eq(call("reports", { kind = "memo" }).code, "invalid_argument")
  eq(call("reports", { area = "nope" }).code, "not_found")

  -- ── one report: only references that lead somewhere ──
  local doc, doc_text = call("report", { id = "lib.nvim/2026-01-10_spike" })
  eq(doc.kind, "tasks.report", doc_text)
  has(doc.text, "# Spike")
  local refs = {}
  for _, r in ipairs(doc.refs) do
    refs[r.raw] = r
  end
  eq(refs["lib.nvim/alpha"], { raw = "lib.nvim/alpha", kind = "task", target = "lib.nvim/alpha" })
  eq(refs["lib.nvim/old-done"].done, true)
  eq(refs["../nachschlagewerke/status.md"].kind, "report")
  eq(refs["../nachschlagewerke/status.md"].target, "lib.nvim/ref/status")
  eq(
    refs["../nachschlagewerke/same.md"].target,
    "lib.nvim/ref/same",
    "the reference work, not the report of its name"
  )
  eq(
    refs["2026-01-10_spike-daten/with blank.txt"].target,
    "lib.nvim/ROADMAP/reports/2026-01-10_spike-daten/with blank.txt",
    "a blank inside angle brackets"
  )
  eq(refs["../../../.hidden/x.txt"], nil, "nothing hidden of the vault")
  eq(
    refs["cascade.nvim@abcdef1"],
    { raw = "cascade.nvim@abcdef1", kind = "commit", repo = "cascade.nvim", sha = "abcdef1" },
    "a commit at the end of a sentence"
  )
  eq(
    refs["2026-01-10_spike-daten/a.csv"].target,
    "lib.nvim/ROADMAP/reports/2026-01-10_spike-daten/a.csv"
  )
  eq(
    refs["2026-01-10_spike-daten/with blank.txt"].target,
    "lib.nvim/ROADMAP/reports/2026-01-10_spike-daten/with blank.txt",
    "a blank written as %20: raw as a person reads it, the form a Markdown reader asks for"
  )
  eq(refs["2026-01-10_spike-daten/with%20blank.txt"], nil, "not the encoded form")
  eq(refs["2026-01-10_spike-daten/Übersicht.md"].kind, "file", "letters beyond ASCII as written")
  eq(refs["../../../TOOLS/tool.md"], {
    raw = "../../../TOOLS/tool.md",
    kind = "file",
    target = "TOOLS/tool.md",
  }, "a file of the vault outside the areas")
  eq(refs["lib.nvim/2026-01-05_older"].kind, "report", "a report by its id")
  eq(
    refs["lib.nvim@1a2b3c4"],
    { raw = "lib.nvim@1a2b3c4", kind = "commit", repo = "lib.nvim", sha = "1a2b3c4" }
  )
  eq(refs["tasks.nvim@deadbeefcafe"].kind, "commit")
  for _, raw in ipairs({
    "lib.nvim/alpah",
    "nope/alpha",
    "gone.csv",
    "../../../../outside.txt",
    "/etc/passwd",
    "https://example.org/x",
    "#top",
    "rick@deadbeef",
    "rick@deadbeef.com",
    "x@abc12",
  }) do
    eq(refs[raw], nil, raw .. " is no reference")
  end
  ok(not doc_text:find(root, 1, true), "no path of this machine")

  -- a link that leads out of the vault through a junction is no reference either
  local outside = H.tmpdir() .. "/outside"
  H.write(outside .. "/secret.txt", "secret\n")
  local link = dir .. "/2026-01-10_spike-link"
  if vim.uv.fs_symlink(outside, link, { junction = true, dir = true }) then
    H.write(
      dir .. "/2026-01-11_linked.md",
      "# Linked\n\n[secret](2026-01-10_spike-link/secret.txt)\n"
    )
    local linked = call("report", { id = "lib.nvim/2026-01-11_linked" })
    eq(linked.refs, {}, "a file behind a junction out of the vault")
    -- the linked folder is named like the spike (`…_spike-link`): its files would be the spike's, they are not
    for _, r in ipairs(call("reports", { area = "lib.nvim" }).items) do
      for _, f in ipairs(r.files) do
        ok(not f:find("secret", 1, true), r.id .. " lists a file behind the junction: " .. f)
      end
    end
  else
    print("n/a  no junction or symbolic link can be made here")
  end

  -- ids that are no report
  for _, id in ipairs({
    "lib.nvim/../ALL/x",
    "lib.nvim/2026-01-10_SPIKE",
    "lib.nvim/gone",
    "nope/x",
    "lib.nvim/.hidden",
    "lib.nvim/ref/../2026-01-05_older",
    "lib.nvim/ref/ref/status",
    "lib.nvim/a/b",
    "lib.nvim/ref",
  }) do
    eq(call("report", { id = id }).code, "not_found", id)
  end
  eq(call("report", { id = "nothing" }).code, "invalid_argument")

  -- a typo a hundred times is looked up once
  local vault_mod = require("tasks_nvim.vault")
  local resolve, asked = vault_mod.resolve_task, 0
  vault_mod.resolve_task = function(r, area, slug)
    if area == "lib.nvim" and slug == "alpah" then
      asked = asked + 1
    end
    return resolve(r, area, slug)
  end
  call("report", { id = "lib.nvim/2026-01-10_spike" })
  vault_mod.resolve_task = resolve
  eq(asked, 1, "one look for the typo, not one per time it stands there")

  -- the revision of a report covers the files that belong to it
  local rev_before = call("report", { id = "lib.nvim/2026-01-10_spike" }).rev
  H.write(dir .. "/2026-01-10_spike-daten/new.csv", "n\n")
  local rev_after = call("report", { id = "lib.nvim/2026-01-10_spike" }).rev
  ok(rev_before ~= rev_after, "a file added to its folder is a new revision")

  -- ── links to tasks, other spellings, folders that are no area, parentheses and dots ──
  local cdir = root .. "/cascade.nvim/ROADMAP/reports"
  H.write(
    root .. "/lib.nvim/ROADMAP/tasks/beta/beta.md",
    "---\ntitle: Beta\nstatus: open\n---\n\nA folder task.\n"
  )
  H.write(root .. "/_x/ROADMAP/reports/r.md", "# In a folder that is no area\n")
  H.write(cdir .. "/2026-01-11_v1.2.md", "# Version 1.2\n")
  H.write(cdir .. "/2026-01-12_edges-daten/x_(1).md", "# One\n")
  H.write(cdir .. "/2026-01-12_edges-daten/y(2).md", "# Two\n")
  H.write(
    cdir .. "/2026-01-12_edges.md",
    table.concat({
      "# Edges",
      "",
      "[task](../../../lib.nvim/ROADMAP/tasks/alpha.md) [folder task](../../../lib.nvim/ROADMAP/tasks/beta/beta.md)",
      "[finished](../../../lib.nvim/Backlog/TASKS/2026-01-02_old-done.md)",
      "[no area](../../../_x/ROADMAP/reports/r.md)",
      "[upper](../../../LIB.NVIM/ROADMAP/REPORTS/2026-01-05_OLDER.md) [tool](../../../TOOLS/TOOL.md)",
      "[paren](2026-01-12_edges-daten/x_(1).md) [escaped](2026-01-12_edges-daten/y\\(2\\).md)",
      "[unbalanced](2026-01-12_edges-daten/x_(1.md) and more)",
      "The release cascade.nvim/2026-01-11_v1.2. A file name lib.nvim/alpha.md stays the task.",
      "",
    }, "\n")
  )
  local edges = {}
  for _, r in ipairs(call("report", { id = "cascade.nvim/2026-01-12_edges" }).refs) do
    edges[r.raw] = r
  end
  -- 1. a link to a task file is the task, open (file or folder) or finished
  eq(edges["../../../lib.nvim/ROADMAP/tasks/alpha.md"], {
    raw = "../../../lib.nvim/ROADMAP/tasks/alpha.md",
    kind = "task",
    target = "lib.nvim/alpha",
  }, "a link to a task file")
  eq(edges["../../../lib.nvim/ROADMAP/tasks/beta/beta.md"].target, "lib.nvim/beta", "a folder task")
  eq(edges["../../../lib.nvim/ROADMAP/tasks/beta/beta.md"].kind, "task")
  eq(edges["../../../lib.nvim/Backlog/TASKS/2026-01-02_old-done.md"], {
    raw = "../../../lib.nvim/Backlog/TASKS/2026-01-02_old-done.md",
    kind = "task",
    target = "lib.nvim/old-done",
    done = true,
  }, "a link to a finished task")
  -- 2. a link in another case reaches the file on a disk that ignores case: the target has the spelling on disk
  if fsio_is_file(root .. "/TOOLS/TOOL.md") then
    eq(edges["../../../LIB.NVIM/ROADMAP/REPORTS/2026-01-05_OLDER.md"], {
      raw = "../../../LIB.NVIM/ROADMAP/REPORTS/2026-01-05_OLDER.md",
      kind = "report",
      target = "lib.nvim/2026-01-05_older",
    }, "a report in another case")
    eq(
      call("report", { id = "lib.nvim/2026-01-05_older" }).report.title,
      "Older report",
      "its id is found"
    )
    eq(edges["../../../TOOLS/TOOL.md"].target, "TOOLS/tool.md", "a file in another case")
  else
    eq(
      edges["../../../LIB.NVIM/ROADMAP/REPORTS/2026-01-05_OLDER.md"],
      nil,
      "a disk that keeps case"
    )
    eq(edges["../../../TOOLS/TOOL.md"], nil, "a disk that keeps case")
  end
  -- 3. a report folder outside an area is no report, only a file
  eq(edges["../../../_x/ROADMAP/reports/r.md"], {
    raw = "../../../_x/ROADMAP/reports/r.md",
    kind = "file",
    target = "_x/ROADMAP/reports/r.md",
  }, "a folder that is no area")
  -- 4. parentheses in a link address (balanced or escaped) and a dot in the name of a report
  eq(
    edges["2026-01-12_edges-daten/x_(1).md"].target,
    "cascade.nvim/ROADMAP/reports/2026-01-12_edges-daten/x_(1).md",
    "balanced parentheses"
  )
  eq(
    edges["2026-01-12_edges-daten/y(2).md"].target,
    "cascade.nvim/ROADMAP/reports/2026-01-12_edges-daten/y(2).md",
    "escaped parentheses"
  )
  eq(edges["2026-01-12_edges-daten/x_(1"], nil, "no half address")
  eq(edges["2026-01-12_edges-daten/x_(1.md"], nil, "unbalanced: no link")
  eq(edges["cascade.nvim/2026-01-11_v1.2"], {
    raw = "cascade.nvim/2026-01-11_v1.2",
    kind = "report",
    target = "cascade.nvim/2026-01-11_v1.2",
  }, "a report with a dot in its name, at the end of a sentence")
  eq(edges["cascade.nvim/2026-01-11_v1"], nil, "not cut at the dot")
  eq(edges["lib.nvim/alpha"].kind, "task", "a task id before a file extension")
  -- many `](` that no `)` closes, and many `<` no `>` closes, are read in linear time
  for name, unit in pairs({
    ["2026-01-13_unclosed"] = "](a ",
    ["2026-01-13_unclosed-angle"] = "](<a ",
  }) do
    H.write(cdir .. "/" .. name .. ".md", "# Unclosed\n\n" .. unit:rep(20000) .. "\n")
    local started = vim.uv.hrtime()
    eq(call("report", { id = "cascade.nvim/" .. name }).refs, {}, name)
    local ms = (vim.uv.hrtime() - started) / 1e6
    ok(ms < 3000, ("%s took %d ms"):format(name, ms))
  end

  -- ── the id of a reference work in running text: `<area>/ref/<name>` ──
  -- a report named `ref` beside it: `<area>/ref/<name>` never means that report, `<area>/ref` alone does
  H.write(cdir .. "/ref.md", "# A report named ref\n")
  H.write(
    root .. "/cascade.nvim/ROADMAP/nachschlagewerke/glossary.md",
    "# Glossary\n\nStand 2026-01-01\n"
  )
  H.write(
    cdir .. "/2026-01-15_ref-ids.md",
    table.concat({
      "# Reference ids",
      "",
      "The glossary `cascade.nvim/ref/glossary` and again cascade.nvim/ref/glossary.",
      "The file cascade.nvim/ref/glossary.md, the reference work lib.nvim/ref/same, the task `lib.nvim/alpha`.",
      "Gone: `cascade.nvim/ref/missing`, `lib.nvim/ref/2026-01-05_older`, `nope/ref/glossary`.",
      "",
    }, "\n")
  )
  local refids = {}
  for _, r in ipairs(call("report", { id = "cascade.nvim/2026-01-15_ref-ids" }).refs) do
    refids[r.raw] = r
  end
  eq(refids["cascade.nvim/ref/glossary"], {
    raw = "cascade.nvim/ref/glossary",
    kind = "report",
    target = "cascade.nvim/ref/glossary",
  }, "a reference work by its id, in backticks and at the end of a sentence")
  eq(
    refids["lib.nvim/ref/same"].target,
    "lib.nvim/ref/same",
    "the reference work, not the report of its name"
  )
  eq(refids["lib.nvim/alpha"].kind, "task", "a task beside it")
  eq(refids["cascade.nvim/ref"], nil, "`<area>/ref/<name>` never names the report `ref`")
  eq(refids["cascade.nvim/ref/missing"], nil, "no reference work of that name: nothing")
  eq(refids["lib.nvim/ref/2026-01-05_older"], nil, "a report is no reference work")
  eq(refids["nope/ref/glossary"], nil, "an area that is none")
  eq(vim.tbl_count(refids), 3, vim.inspect(refids))
  -- `<area>/ref` alone (no name after it) is the report `ref`
  H.write(
    cdir .. "/2026-01-15_ref-alone.md",
    "# Alone\n\nThe report cascade.nvim/ref. And cascade.nvim/ref/ too.\n"
  )
  eq(call("report", { id = "cascade.nvim/2026-01-15_ref-alone" }).refs, {
    { raw = "cascade.nvim/ref", kind = "report", target = "cascade.nvim/ref" },
  }, "`<area>/ref` alone")
  -- many `<area>/ref/` one after the other are read in linear time
  H.write(
    cdir .. "/2026-01-15_ref-many.md",
    "# Many\n\n" .. ("cascade.nvim/ref/"):rep(20000) .. "\n"
  )
  local ref_started = vim.uv.hrtime()
  call("report", { id = "cascade.nvim/2026-01-15_ref-many" })
  local ref_ms = (vim.uv.hrtime() - ref_started) / 1e6
  ok(ref_ms < 3000, ("many ref ids took %d ms"):format(ref_ms))

  -- a README.md (any case) describes its folder and is no document of it; a link to it is a file
  H.write(cdir .. "/README.md", "# Reports\n")
  H.write(
    root .. "/cascade.nvim/ROADMAP/nachschlagewerke/Readme.md",
    "# Nachschlagewerke\n\nStand 2026-01-01\n"
  )
  local cascade_ids = vim.tbl_map(function(r)
    return r.id
  end, call("reports", { area = "cascade.nvim" }).items)
  ok(
    vim.tbl_contains(cascade_ids, "cascade.nvim/2026-01-12_edges"),
    "the list has the reports of the area"
  )
  for _, id in ipairs(cascade_ids) do
    ok(not id:lower():find("readme", 1, true), id .. " is the README of its folder")
  end
  eq(call("report", { id = "cascade.nvim/README" }).code, "not_found", "a README is no report")
  eq(
    call("report", { id = "cascade.nvim/ref/Readme" }).code,
    "not_found",
    "a README is no reference work"
  )
  H.write(
    cdir .. "/2026-01-14_readme-link.md",
    "# Link\n\n[folder](README.md) [references](../nachschlagewerke/Readme.md)\n"
  )
  local readme_refs = {}
  for _, r in ipairs(call("report", { id = "cascade.nvim/2026-01-14_readme-link" }).refs) do
    readme_refs[r.raw] = r
  end
  eq(readme_refs["README.md"], {
    raw = "README.md",
    kind = "file",
    target = "cascade.nvim/ROADMAP/reports/README.md",
  }, "a link to a README is a file")
  eq(readme_refs["../nachschlagewerke/Readme.md"].kind, "file", "in any case")

  -- ── the command line ──
  local function run(argv)
    local out, err = {}, {}
    local args = vim.list_extend(vim.deepcopy(argv), { "--vault=" .. root })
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
  local listed = run({ "reports", "lib.nvim", "--kind=reference" })
  eq(listed.code, 0, listed.err)
  has(listed.out, "lib.nvim/ref/status\t2026-01-09\treference\tStatus")
  local shown = run({ "report", "lib.nvim/2026-01-10_spike" })
  eq(shown.code, 0, shown.err)
  has(shown.out, "ref\ttask\tlib.nvim/old-done\tdone")
  has(shown.out, "ref\tcommit\tlib.nvim@1a2b3c4")
  local json = run({ "report", "lib.nvim/2026-01-10_spike", "--format=json" })
  eq(vim.json.decode(json.out).kind, "tasks.report")
  eq(run({ "report" }).code, 2)
  eq(run({ "report", "lib.nvim/gone" }).code, 1)
end
