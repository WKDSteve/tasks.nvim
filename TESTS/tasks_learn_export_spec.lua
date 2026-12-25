-- TESTS/tasks_learn_export_spec.lua -- `tasks learn export` (`tasks_nvim.learn_export`): study time and learning paths
-- with their files become a vault of their own that `check` finds nothing wrong with; no case goes along (in a text, a
-- tag, a name, a file), a link out of the export becomes its label, a promoted point gets its tree back, and the vault
-- it was taken from is not changed.
-- @scans-data: the folders it lists are the fixture vault and the export in the temp folder

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local cli = require("tasks_nvim.cli")
  local export = require("tasks_nvim.learn_export")
  local fsio = require("tasks_nvim.fsio")

  -- ── cases in a text ───────────────────────────────────────────────────────
  local function clean(s, words, drawn)
    return (export.clean(s, words, drawn))
  end
  for _, case in ipairs({
    { "aus sap-1571772 und CS-98.", "aus (removed) und (removed)." },
    { "SAP-1571772", "(removed)" },
    { "docs-12 bleibt, sap-gui auch", "docs-12 bleibt, sap-gui auch" },
    { "Fälle 948965, 1282227 und #1004926.", "Fälle (removed), (removed) und #(removed)." },
    { "„1282227“ (948965)", "„(removed)“ ((removed))" },
    { "1571772-Kunde", "(removed)-Kunde" },
    { "CS1234567 und INC0012345", "(removed) und (removed)" },
    -- what is no case
    { "KB0017068, 12345, 12345678901", "KB0017068, 12345, 12345678901" },
    { "am 20261224 und 2026-12-24", "am 20261224 und 2026-12-24" },
    { "20269999", "(removed)" },
    { "SAP-Hinweis 1234567 und 2345678", "SAP-Hinweis 1234567 und 2345678" },
    { "SAP Notes 1234567, 2345678", "SAP Notes 1234567, 2345678" },
    { "Footnote; Fall 1234567", "Footnote; Fall (removed)" },
    { "https://x.example/pages/1234567 1234567", "https://x.example/pages/1234567 (removed)" },
    { "1.234567 und 1234567.89", "1.234567 und 1234567.89" },
    { "https://x.example/sap-1571772", "https://x.example/(removed)" },
  }) do
    eq(clean(case[1]), case[2])
  end
  eq(clean("SWAT-5797, swat, SWATs", { "SWAT" }), "(removed), (removed), SWATs")
  eq(clean("Müller GmbH, Müllerin", { "Müller" }), "(removed) GmbH, Müllerin")
  eq(clean("a.b und axb", { "a.b" }), "(removed) und axb", "a word is no pattern")
  eq(clean('fill="#003049"', nil, true), 'fill="#003049"', "a colour is no case")
  eq(clean('id="sap-12"', nil, true), 'id="(removed)"')

  -- ── the vault ─────────────────────────────────────────────────────────────
  local base = fsio.norm(vim.fn.tempname())
  local root = base .. "/vault"
  local function write(rel, text)
    local path = root .. "/" .. rel
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    assert(fsio.write_atomic(path, text))
  end
  local function lines(...)
    return table.concat({ ... }, "\n") .. "\n"
  end
  vim.fn.mkdir(root, "p")
  assert(require("tasks_nvim.vault_ops").create_vault(root, { "Learning", "Work" }))
  write(
    "Learning/ROADMAP/paths/netz/netz.md",
    lines(
      "---",
      "title: Netz lernen",
      "status: doing",
      "project: Learning/curriculum",
      "plan: Work/umbau",
      "phase: grundlagen",
      "requires: [Learning/basis, Work/firma]",
      "links: [https://example.org/a, ../../../../Work/notes.md]",
      "tags: [netz, sap-1571772]",
      "competence: [Learning/netze, Learning/fehlt]",
      "created: 2026-01-01",
      "updated: 2026-01-02",
      "---",
      "",
      "Anlass: Fall 1571772. Siehe [das Buch](../../../../../books/net.pdf), [Basis](../basis.md),",
      "[Seite](https://example.org/a) und ![Bild](assets/a.svg), [![Logo](assets/a.svg)](../../../../Work/logo.md).",
      "Ticket SWAT-5797. Test: `[[ -f x ]]`, dazu [[Work/firma|die Firma]].",
      "",
      "```bash",
      "[x](../../weg.md) # sap-1571772",
      "```",
      "",
      "## Lernpunkte",
      "",
      "- [ ] Grundlagen {#grund}",
      "  - [ ] Schichten → Learning/schichten {xp=40} {#schichten}",
      "  - [ ] Ports → Learning/ports {#ports}",
      "  - [ ] Verweis → Work/fremd {xp=5} {#verweis}",
      "  - [ ] Szenario {xp=5} {#sap-1571772}"
    )
  )
  write("Learning/ROADMAP/paths/netz/assets/a.svg", '<svg fill="#003049"/>\n')
  write("Learning/ROADMAP/paths/netz/assets/log.txt", "error in sap-1571772\n")
  write("Learning/ROADMAP/paths/netz/assets/cs-77.txt", "nothing\n")
  write("Learning/ROADMAP/paths/netz/assets/pic.png", "\137PNG\0sap-1571772")
  write(
    "Learning/ROADMAP/paths/basis.md",
    lines(
      "---",
      "title: Basis",
      "status: planning",
      "created: 2026-01-01",
      "updated: 2026-01-01",
      "---",
      "",
      "## Lernpunkte",
      "",
      "- [ ] Eins {xp=5} {#eins}"
    )
  )
  for _, slug in ipairs({ "netze", "analysis" }) do
    write(
      "Learning/ROADMAP/competences/" .. slug .. ".md",
      lines("---", "title: " .. slug, "t: 2", "target_12: {t: 4, p: 4.5}", "---", "", "Aus cs-77.")
    )
  end
  local function task(rel, title, point, more)
    write(
      rel,
      lines(
        "---",
        "title: " .. title,
        "status: open",
        "xp: 15",
        "point: " .. point,
        "created: 2026-01-01",
        "updated: 2026-01-01",
        "---",
        "",
        "## Kontext",
        "",
        "Kunde Contoso.",
        "",
        "## Lernpunkte",
        "",
        more
      )
    )
  end
  task(
    "Learning/ROADMAP/tasks/schichten.md",
    "Schichten",
    "Learning/netz#schichten",
    "- [x] OSI, siehe [Notiz](../../notes/osi.md) {xp=25} {#osi}\n- [ ] Doppelt {xp=5} {#ports}"
  )
  write(
    "Learning/ROADMAP/tasks/ports.md",
    lines("---", "title: Ports", "status: open", "xp: 15", "created: 2026-01-01", "---")
  )
  task(
    "Work/ROADMAP/tasks/fremd.md",
    "Fremd",
    "Work/anderer#punkt",
    "- [ ] Gehört woanders hin {xp=1} {#fremd}"
  )
  write(
    "Learning/STUDY/2026-01-05.md",
    lines(
      "---",
      "date: 2026-01-05",
      "updated: 2026-01-05",
      "---",
      "",
      "- 09:00-10:00 training: Netz zu sap-1571772 #netz #cs-12 {source=casedesk key=pc1:1 path=Learning/netz#grund}",
      "  Notiz zu [x](../weg.md)",
      "- 10:00-11:00 training: Firma {path=Work/firma}"
    )
  )
  write(
    "Work/TIME/2026-01-05.md",
    lines("---", "date: 2026-01-05", "---", "", "- 09:00-10:00 work")
  )
  local row = {
    learned = 0,
    seen = 0,
    dropped = 0,
    open = 1,
    total = 1,
    xp = 0,
    done_h = 0,
    day = "2026-01-05",
    area = "Learning",
    at = "2026-01-05T10:00:00Z",
  }
  vim.fn.mkdir(root .. "/_Telemetry/history", "p")
  assert(require("tasks_nvim.learn_history").write_rows(root, {
    vim.tbl_extend("force", row, { path = "Learning/basis" }),
    vim.tbl_extend("force", row, { path = "Work/firma", area = "Work" }),
  }))

  ---Every file below `dir` with its content.
  local function snapshot(dir)
    local out = {}
    for name, kind in fsio.dir(dir, { depth = 20 }) do
      if kind == "file" then
        out[name] = assert(fsio.read(dir .. "/" .. name))
      end
    end
    return out
  end
  local before = snapshot(root)

  local function run(...)
    local out, err = {}, {}
    local c = cli.run(
      vim.list_extend({ "learn", "export" }, { "--vault=" .. root, "--today=2026-01-06", ... }),
      {
        out = function(t)
          out[#out + 1] = t
        end,
        err = function(t)
          err[#err + 1] = t
        end,
      }
    )
    return c, table.concat(out, "\n"), table.concat(err, "\n")
  end

  -- ── dry ───────────────────────────────────────────────────────────────────
  local dir = base .. "/out"
  local c, out, err = run("--dry-run", "--to=" .. dir)
  eq(c, 0, err)
  has(out, "would-export\t2 paths\t1 days\t7 files\t" .. dir)
  has(out, "mentioned\tSWAT-…\t1")
  has(out, "left-out\tfile\tLearning/ROADMAP/paths/netz/assets/log.txt\ta case in it\t1")
  has(out, "left-out\tfile\tLearning/ROADMAP/paths/netz/assets/cs-77.txt\ta case in its name\t1")
  has(out, "left-out\ttask\tLearning/ROADMAP/paths/netz/netz.md\tLearning/schichten\t1")
  has(out, "not-looked-into\t1 files")
  ok(not fsio.stat(dir), "a dry run writes nothing")

  -- ── written ───────────────────────────────────────────────────────────────
  c, out, err = run("--to=" .. dir, "--remove=SWAT")
  eq(c, 0, err)
  has(out, "exported\t2 paths\t1 days\t7 files\t" .. dir)
  eq(snapshot(root), before, "the vault is as it was")

  local got = snapshot(dir)
  local names = vim.tbl_filter(function(n)
    return not n:match("^tasks%-vault%.json$")
  end, vim.tbl_keys(got))
  table.sort(names)
  eq(names, {
    "Learning/ROADMAP/competences/analysis.md",
    "Learning/ROADMAP/competences/netze.md",
    "Learning/ROADMAP/paths/basis.md",
    "Learning/ROADMAP/paths/netz/assets/a.svg",
    "Learning/ROADMAP/paths/netz/assets/pic.png",
    "Learning/ROADMAP/paths/netz/netz.md",
    "Learning/STUDY/2026-01-05.md",
    "README.md",
    "_Telemetry/history/learn-2026-01.jsonl",
  })
  for name, text in pairs(got) do
    if name:match("%.md$") or name:match("%.jsonl$") then
      for _, word in ipairs({ "1571772", "cs-12", "SWAT", "Contoso", "casedesk", "Work/" }) do
        ok(not text:find(word, 1, true), name .. " holds " .. word)
      end
    end
  end

  local netz = got["Learning/ROADMAP/paths/netz/netz.md"]
  has(netz, "requires: [Learning/basis]")
  has(netz, "links: [https://example.org/a]")
  has(netz, "tags: [netz]")
  has(netz, "competence: [Learning/netze]")
  has(
    got["Learning/ROADMAP/competences/netze.md"],
    "target_12: {t: 4, p: 4.5}\n---\n\nAus (removed)."
  )
  ok(not netz:find("\nproject:", 1, true), "the project stays behind")
  ok(not netz:find("\nplan:", 1, true), "the plan stays behind")
  ok(not netz:find("\nphase:", 1, true), "and with it the stage, which means nothing alone")
  has(netz, "Anlass: Fall (removed). Siehe das Buch, [Basis](../basis.md),")
  has(netz, "[Seite](https://example.org/a) und ![Bild](assets/a.svg), ![Logo](assets/a.svg).")
  has(netz, "Test: `[[ -f x ]]`, dazu die Firma.")
  has(netz, "[x](../../weg.md) # (removed)", "code keeps its text, not the case")
  has(
    netz,
    lines(
      "- [ ] Grundlagen {#grund}",
      "  - [ ] Schichten {#schichten}",
      "    - [x] OSI, siehe Notiz {xp=25} {#osi}",
      "    - [ ] Doppelt {xp=5}",
      "  - [ ] Ports {xp=15} {#ports}",
      "  - [ ] Verweis {xp=5} {#verweis}",
      "  - [ ] Szenario {xp=5}"
    )
  )
  local day = got["Learning/STUDY/2026-01-05.md"]
  has(
    day,
    "- 09:00-10:00 training: Netz zu (removed) #netz {path=Learning/netz#grund}\n  Notiz zu x\n"
  )
  has(day, "- 10:00-11:00 training: Firma\n")
  has(got["_Telemetry/history/learn-2026-01.jsonl"], "Learning/basis")

  local checked = assert(require("tasks_nvim.check").run({ root = dir }))
  for _, issue in ipairs(checked.findings) do
    ok(issue.severity == "info", "check: " .. vim.inspect(issue))
  end

  local _ ---@type any
  -- ── where it may go, and what is asked for ────────────────────────────────
  c, _, err = run("--to=" .. dir)
  eq(c, 1)
  has(err, "the folder is not empty")
  c, _, err = run("--to=" .. root .. "/out")
  eq(c, 1)
  has(err, "apart from the vault")
  c, _, err = run("--to=" .. base)
  eq(c, 1)
  has(err, "apart from the vault")
  eq((run()), 2, "a target is needed")
  c, _, err = run("--dry-run", "--paths=Learning/nope")
  eq(c, 1)
  has(err, "no such learning path: Learning/nope")
  c, out = run("--dry-run", "--paths=Learning/netz")
  eq(c, 0)
  has(
    out,
    "would-export\t1 paths\t1 days\t5 files",
    "of the competences only the one the path names"
  )
  has(out, "left-out\tlink\tLearning/ROADMAP/paths/netz/netz.md\t../basis.md\t1")
  has(out, "left-out\treference\tLearning/ROADMAP/paths/netz/netz.md\trequires: Learning/basis\t1")
  c, out = run("--dry-run", "--area=Work")
  eq(c, 0)
  has(out, "would-export\t0 paths\t0 days\t0 files")

  -- a path called `paths` lies in the folder of all paths, and does not take that along
  write(
    "Learning/ROADMAP/paths/paths.md",
    lines("---", "title: Paths", "status: planning", "created: 2026-01-01", "---")
  )
  c, out = run("--dry-run", "--paths=Learning/paths")
  eq(c, 0)
  has(out, "would-export\t1 paths\t1 days\t2 files")

  vim.fn.delete(base, "rf")
end
