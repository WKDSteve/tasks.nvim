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
