-- TESTS/tasks_report_named_by_spec.lua -- who names a report (`tasks_nvim.reports` `naming`, document
-- `tasks.report_named_by`, CLI `tasks report-named-by`): documents and open tasks that name it by its id or by a link
-- to its file, by the rules of `tasks.report`; not the document itself, no longer name that starts the same, no
-- finished task; and a text changed after a call is read anew.
-- @scans-data: the folders it lists are the fixture vault in the temp folder

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local api = require("tasks_nvim.api")
  local cli = require("tasks_nvim.cli")
  local reports = require("tasks_nvim.reports")

  local root = F.vault(H)
  local dir = root .. "/lib.nvim/ROADMAP/reports"
  local refs = root .. "/lib.nvim/ROADMAP/nachschlagewerke"
  local other = root .. "/cascade.nvim/ROADMAP/reports"
  F.task(H, root, "lib.nvim", "alpha", F.meta("Alpha", "open"), "See `lib.nvim/ref/target`.\n")
  F.task(
    H,
    root,
    "cascade.nvim",
    "beta",
    F.meta("Beta", "blocked"),
    "[it](../../../lib.nvim/ROADMAP/nachschlagewerke/target.md)\n"
  )
  F.task(H, root, "lib.nvim", "gamma", F.meta("Gamma", "open"), "Only the word target.\n")
  H.write(
    root .. "/lib.nvim/Backlog/TASKS/2026-01-02_done-one.md",
    "---\ntitle: Done one\nstatus: done\n---\n\n`lib.nvim/ref/target`\n"
  )
  H.write(refs .. "/target.md", "# Target\n\nStand 2026-01-09\n\nItself: `lib.nvim/ref/target`.\n")
  H.write(refs .. "/target-two.md", "# Target two\n")
  H.write(refs .. "/with (blank).md", "# With blank\n")
  H.write(dir .. "/target.md", "# The report of the same name\n")
  H.write(dir .. "/2026-01-03_by-id.md", "# By id\n\nSee lib.nvim/ref/target.\n")
  H.write(
    dir .. "/2026-01-08_by-link.md",
    "# By link\n\n[a](../nachschlagewerke/target.md#x) [b](<../nachschlagewerke/with (blank).md>)\n"
  )
  H.write(
    dir .. "/2026-01-07_longer.md",
    "# Longer\n\n`lib.nvim/ref/target-two` `lib.nvim/target`\n"
  )
  H.write(
    other .. "/2026-01-06_far.md",
    "# Far\n\n[c](../../../lib.nvim/ROADMAP/nachschlagewerke/with%20%28blank%29.md)\n"
  )
  H.write(
    other .. "/2026-01-05_gone.md",
    "# Gone\n\n[wrong folder](../nachschlagewerke/target.md) `cascade.nvim/ref/target`\n"
  )

  local function call(id)
    local text = api.call(
      "report_named_by",
      { params = { id = id } },
      { root = root, today = F.TODAY }
    )
    return vim.json.decode(text), text
  end
  local function ids(doc)
    return vim.tbl_map(function(i)
      return i.kind .. " " .. i.id
    end, doc.items)
  end

  -- ── by id and by link, documents newest first, then the open tasks ──
  local doc, text = call("lib.nvim/ref/target")
  eq(doc.kind, "tasks.report_named_by", text)
  eq(doc.id, "lib.nvim/ref/target")
  eq(ids(doc), {
    "report lib.nvim/2026-01-08_by-link",
    "report lib.nvim/2026-01-03_by-id",
    "task cascade.nvim/beta",
    "task lib.nvim/alpha",
  })
  eq(doc.total, 4)
  eq(doc.items[1].title, "By link")
  eq(doc.items[1].date, "2026-01-08")
  eq(doc.items[3].status, "blocked")
  ok(not text:find(root, 1, true), "no path of this machine")

  -- the report of the same name is another document
  eq(ids((call("lib.nvim/target"))), { "report lib.nvim/2026-01-07_longer" })
  eq(ids((call("lib.nvim/ref/target-two"))), { "report lib.nvim/2026-01-07_longer" })
  -- a link address with escapes, or in angle brackets
  eq(ids((call("lib.nvim/ref/with (blank)"))), {
    "report lib.nvim/2026-01-08_by-link",
    "report cascade.nvim/2026-01-06_far",
  })
  -- the same answer as the other direction gives
  for _, item in ipairs(doc.items) do
    if item.kind == "report" then
      local out = vim.json.decode(
        (api.call("report", { params = { id = item.id } }, { root = root, today = F.TODAY }))
      )
      ok(
        vim.iter(out.refs):any(function(r)
          return r.target == "lib.nvim/ref/target"
        end),
        item.id
      )
    end
  end

  -- nobody: an empty list, not an error; no such document: not_found
  local none, none_text = call("lib.nvim/2026-01-03_by-id")
  eq(none.items, {})
  has(none_text, '"items":[]')
  eq(call("lib.nvim/ref/nope").code, "not_found")
  eq(call("no-slash").code, "invalid_argument")

  -- ── a file is opened once while it stays as it is, and again when it changed ──
  local past = os.time() - 60
  local function age(path)
    assert(vim.uv.fs_utime(path, past, past))
  end
  local link = dir .. "/2026-01-08_by-link.md"
  local clock = reports.clock
  -- the change time cannot be set back: the clock goes ahead instead
  reports.clock = function()
    return clock() + 60
  end
  local passed, err = pcall(function()
    call("lib.nvim/ref/target")
    reports.counts.reads = 0
    eq(#call("lib.nvim/ref/target").items, 4)
    eq(reports.counts.reads, 0, "nothing changed: nothing is opened")
    H.write(link, "# By link\n\nNames nobody now, nor does it.\n")
    age(link)
    eq(ids((call("lib.nvim/ref/target")))[1], "report lib.nvim/2026-01-03_by-id")
    eq(reports.counts.reads, 1, "only the file that changed")
  end)
  reports.clock = clock
  ok(passed, tostring(err))

  -- ── the command line ──
  local function run(argv)
    local out, warned = {}, {}
    local code = cli.run(vim.list_extend(argv, { "--vault=" .. root }), {
      out = function(t)
        out[#out + 1] = t
      end,
      err = function(t)
        warned[#warned + 1] = t
      end,
    })
    return { code = code, out = table.concat(out), err = table.concat(warned) }
  end
  local shown = run({ "report-named-by", "lib.nvim/ref/target" })
  eq(shown.code, 0, shown.err)
  has(shown.out, "report\tlib.nvim/2026-01-03_by-id\t2026-01-03\tBy id")
  has(shown.out, "task\tcascade.nvim/beta\tblocked\tBeta")
  eq(run({ "report-named-by" }).code, 2)
  eq(run({ "report-named-by", "lib.nvim/gone" }).code, 1)
end
