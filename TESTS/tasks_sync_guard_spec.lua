-- TESTS/tasks_sync_guard_spec.lua -- a vault inside the folder of a sync service: conflict copies are no tasks, a
-- @scans-data (what it lists is a fixture vault in a temp folder; a changed helper of TESTS/ selects it anyway)
-- damaged or changed file is not overwritten, a file that is only online is neither read nor written. The folders are
-- made up here: no service runs.

---@diagnostic disable: need-check-nil
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local check = require("tasks_nvim.check")
  local cli = require("tasks_nvim.cli")
  local fsio = require("tasks_nvim.fsio")
  local mutate = require("tasks_nvim.mutate")
  local scan = require("tasks_nvim.scan")
  local guard = require("tasks_nvim.sync_guard")
  local vault = require("tasks_nvim.vault")

  local AREA = "lib.nvim"

  local function run(root, args)
    local out, err = {}, {}
    local all = vim.list_extend({}, args)
    all[#all + 1] = "--vault=" .. root
    local code = cli.run(all, {
      out = function(l)
        out[#out + 1] = l
      end,
      err = function(l)
        err[#err + 1] = l
      end,
    })
    return code, table.concat(out, "\n"), table.concat(err, "\n")
  end

  ---@param slug string
  ---@param title string
  ---@param created? string
  local function text_of(slug, title, created)
    return ("---\ntitle: %s\nstatus: open\nactor: cdx\neffort: S\nvalue: 2\ncreated: %s\n---\n\nText of %s.\n"):format(
      title,
      created or "2026-10-01",
      slug
    )
  end

  local function write_task(root, name, text)
    local path = root .. "/" .. AREA .. "/ROADMAP/tasks/" .. name .. ".md"
    H.write(path, text)
    return path
  end

  local function ids(root)
    local open = assert(scan.open_tasks({ root = root, area = AREA }))
    local out = {}
    for _, t in ipairs(open) do
      out[#out + 1] = t.slug
    end
    table.sort(out)
    return out
  end

  local function findings(root, code)
    local out = {}
    for _, f in ipairs(assert(check.run({ root = root, today = F.TODAY })).findings) do
      if f.code == code then
        out[#out + 1] = f
      end
    end
    return out
  end

  -- ── clear names: always a copy ───────────────────────────────────────────
  do
    local root = F.vault(H)
    write_task(root, "alpha", text_of("alpha", "Alpha"))
    local copies = {
      "alpha (Ann's conflicted copy 2026-12-25)",
      "alpha (PC's Conflicted Copy 2026-12-25 (1))",
      "alpha (In Konflikt stehende Kopie von Ann 2026-12-25)",
      "alpha (Konfliktkopie von Ann 2026-12-25)",
      "alpha.sync-conflict-20261225-101500-ABCDEF1",
      "alpha_conf(1)",
    }
    for _, name in ipairs(copies) do
      write_task(root, name, text_of("alpha", "Something else entirely"))
    end
    eq(ids(root), { "alpha" }, "a conflict copy is no task")
    local found = findings(root, "sync-conflict")
    eq(#found, #copies, "check names every copy")
    for _, f in ipairs(found) do
      eq(f.severity, "error")
      eq(f.id, AREA .. "/alpha", "the finding is about the original")
      has(f.message, "alpha.md")
    end
    local got, err = scan.find(AREA .. "/" .. copies[4], { root = root })
    eq(got, nil, "a copy is not found by its name either")
    has(err, "invalid slug")
    local code, out = run(root, { "list", AREA })
    eq(code, 0)
    ok(not out:find("Something else", 1, true), "list shows no copy: " .. out)
    assert(require("tasks_nvim.index").write_area(AREA, { root = root }))
    local index = fsio.read(vault.index_path(root, AREA))
    ok(not index:find("Something else", 1, true), "nor does the index")
  end

  -- a clear name without its original is named as well, and says that the original is gone
  do
    local root = F.vault(H)
    write_task(root, "alpha.sync-conflict-20261225-101500-ABCDEF1", text_of("alpha", "Alpha"))
    eq(ids(root), {})
    has(findings(root, "sync-conflict")[1].message, "not there any more")
  end

  -- ── ambiguous names: only beside the original, and only the same task ─────
  do
    local root = F.vault(H)
    write_task(root, "alpha", text_of("alpha", "Alpha"))
    write_task(root, "alpha (1)", text_of("alpha", "Alpha"))
    write_task(root, "alpha-STEVESPC", text_of("alpha", "Alpha"))
    write_task(root, "alpha-TRI-0815", text_of("alpha", "Alpha"))
    eq(ids(root), { "alpha" }, "the same task beside the original is a copy")
    eq(#findings(root, "sync-conflict"), 3)
    has(findings(root, "sync-conflict")[1].message, "same text")
  end
  do
    local root = F.vault(H)
    write_task(root, "alpha", text_of("alpha", "Alpha"))
    -- a task of its own whose name only looks like a copy: nothing real may vanish from the list
    write_task(root, "alpha (1)", text_of("alpha", "The first part of alpha"))
    write_task(root, "alpha-PDF", text_of("alpha", "Alpha as PDF"))
    write_task(root, "alpha-WEB", text_of("alpha", "Alpha", "2026-10-02"))
    write_task(root, "alpha-laptop", text_of("alpha", "Alpha"))
    write_task(root, "alpha-DRAFT", "no frontmatter at all\n")
    write_task(root, "beta (2)", text_of("beta", "Beta"))
    write_task(root, "beta-STEVESPC", text_of("beta", "Beta"))
    eq(ids(root), {
      "alpha",
      "alpha (1)",
      "alpha-PDF",
      "alpha-WEB",
      "alpha-laptop",
      "beta (2)",
      "beta-STEVESPC",
    }, "another title, another day, a plain slug, no original: every one stays a task")
    eq(findings(root, "sync-conflict"), {})
    local seen = {}
    for _, t in ipairs((scan.area(AREA, { root = root }))) do
      seen[t.slug] = true
    end
    ok(seen["alpha-DRAFT"], "a file without a frontmatter is still told as the task it is not")
  end

  -- ── other kinds of files, the Backlog, a folder task ─────────────────────
  do
    local root = F.vault(H)
    local plans = root .. "/" .. AREA .. "/ROADMAP/plans/"
    H.write(plans .. "p.md", text_of("p", "Plan"))
    H.write(plans .. "p.sync-conflict-20261225-101500-ABCDEF1.md", text_of("p", "Plan"))
    eq(#vault.plan_files(root .. "/" .. AREA .. "/ROADMAP/plans"), 1, "no plan is made of a copy")
    local done = root .. "/" .. AREA .. "/Backlog/TASKS/"
    local finished = text_of("g", "G"):gsub("status: open", "status: done")
    H.write(done .. "2026-10-01_g.md", finished)
    H.write(done .. "2026-10-01_g-STEVESPC.md", finished)
    eq(#(scan.backlog(AREA, { root = root })), 1, "nor a finished task")
    write_task(root, "fold/fold", text_of("fold", "Fold"))
    write_task(root, "fold/fold_conf(1)", text_of("fold", "Fold"))
    eq(ids(root), { "fold" })
    eq(#findings(root, "sync-conflict"), 3)
    eq(findings(root, "nested-file"), {}, "the copy in the folder is not reported twice")
  end

  -- ── the snapshot names the copies its listings came across ───────────────
  do
    local contract = require("tasks_nvim.contract")
    require("tasks_nvim.backlog_cache").reset()
    local root = F.vault(H)
    write_task(root, "alpha", text_of("alpha", "Alpha"))
    local plain = assert(contract.snapshot({ root = root }))
    eq(plain.sync_conflicts, nil, "a vault without copies has no field")

    write_task(root, "alpha_conf(1)", text_of("alpha", "Alpha"))
    local plans = root .. "/" .. AREA .. "/ROADMAP/plans/"
    H.write(plans .. "p.sync-conflict-20261225-101500-ABCDEF1.md", text_of("p", "Plan"))
    local done = root .. "/" .. AREA .. "/Backlog/TASKS/"
    local finished = text_of("g", "G"):gsub("status: open", "status: done")
    H.write(done .. "2026-10-01_g.md", finished)
    H.write(done .. "2026-10-01_g-STEVESPC.md", finished)

    local want = {
      {
        file = AREA .. "/Backlog/TASKS/2026-10-01_g-STEVESPC.md",
        original = AREA .. "/Backlog/TASKS/2026-10-01_g.md",
        original_there = true,
      },
      {
        file = AREA .. "/ROADMAP/plans/p.sync-conflict-20261225-101500-ABCDEF1.md",
        original = AREA .. "/ROADMAP/plans/p.md",
        original_there = false,
      },
      {
        file = AREA .. "/ROADMAP/tasks/alpha_conf(1).md",
        original = AREA .. "/ROADMAP/tasks/alpha.md",
        original_there = true,
      },
    }
    local function named(doc)
      return vim.json.decode(vim.json.encode(doc.sync_conflicts or {}))
    end
    local first = assert(contract.snapshot({ root = root }))
    eq(named(first), want)
    eq(first.counts.listed, plain.counts.listed, "a copy is no task")
    ok(first.rev ~= plain.rev, "a new copy is a new revision")
    -- the finished tasks come from the cache now: their copies must come with them
    local cache = require("tasks_nvim.backlog_cache")
    local hits = cache.counts.hits
    eq(named(assert(contract.snapshot({ root = root }))), want)
    ok(cache.counts.hits > hits, "they did come from the cache")
  end

  -- ── the original beside a copy ───────────────────────────────────────────
  do
    local root = F.vault(H)
    local path = write_task(root, "alpha", text_of("alpha", "Alpha"))
    local copy =
      write_task(root, "alpha_conf(1)", text_of("alpha", "Alpha") .. "from the other device\n")
    local id = AREA .. "/alpha"
    local code, out, err = run(root, { "set", id, "effort=M", "--today=" .. F.TODAY })
    eq(code, 0, err)
    has(out, "changed")
    has(err, "alpha_conf(1).md")
    has(fsio.read(path), "effort: M")

    local before = assert(fsio.read(path))
    local function refused(what, res, rerr, info)
      eq(res, nil, what .. " is refused")
      has(rerr, "conflict copy", what)
      eq((info or {}).code, "forbidden", what)
      eq(fsio.read(path), before, what .. " changed nothing")
      ok(fsio.is_file(copy), what .. " left the copy alone")
    end
    refused("done", mutate.done(id, { root = root, today = F.TODAY }))
    refused("delete", mutate.delete(id, { root = root, if_match = fsio.etag(before) }))
    vim.fn.mkdir(root .. "/cascade.nvim/ROADMAP/tasks", "p")
    refused(
      "move",
      require("tasks_nvim.moves").move(id, "cascade.nvim", { root = root, today = F.TODAY })
    )
    local pic = H.tmpdir() .. "/pic.txt"
    H.write(pic, "x")
    local att, aerr = mutate.attach(id, pic, { root = root, today = F.TODAY })
    eq(att, nil, "a plain task is not made a folder")
    has(aerr, "conflict copy")
    ok(fsio.is_file(path), "the file is where it was")

    assert(fsio.remove(copy))
    ok(mutate.done(id, { root = root, today = F.TODAY }), "without the copy it is finished")
  end
  do
    local root = F.vault(H)
    local dir = root .. "/" .. AREA .. "/Backlog/TASKS/"
    local finished = text_of("g", "G"):gsub("status: open", "status: done")
    H.write(dir .. "2026-10-01_g.md", finished)
    H.write(dir .. "2026-10-01_g_conf(1).md", finished)
    local res, err = mutate.reopen(AREA .. "/g", { root = root, today = F.TODAY })
    eq(res, nil, "a finished task with a copy is not reopened")
    has(err, "conflict copy")
  end

  -- a new title does not make the copy a task of its own without a word: it counts by the title it had
  do
    local root = F.vault(H)
    local path = write_task(root, "beta", text_of("beta", "Beta"))
    write_task(root, "beta-STEVESPC", text_of("beta", "Beta") .. "from the other device\n")
    local code, _, err = run(root, { "set", AREA .. "/beta", "title=Gamma", "--today=" .. F.TODAY })
    eq(code, 0, err)
    has(fsio.read(path), "title: Gamma")
    has(err, "beta-STEVESPC.md")
    write_task(root, "delta", text_of("delta", "Delta"))
    write_task(root, "delta-STEVESPC", text_of("delta", "Delta"))
    local edited = assert(mutate.edit_text(AREA .. "/delta", function(t)
      return (t:gsub("title: Delta", "title: Epsilon"))
    end, { root = root, today = F.TODAY }))
    eq(edited.sync_copies, { "delta-STEVESPC.md" })
  end

  -- a plan is neither closed nor opened again, a task and a path are not renamed, a learning point not taken back
  do
    local root = F.vault(H)
    local o = { root = root, today = F.TODAY, checkpoint_dir = H.tmpdir() .. "/cp" }
    local function refused(what, path, call)
      local copy = path:gsub("%.md$", "_conf(1).md")
      H.write(copy, fsio.read(path))
      local before = fsio.read(path)
      local res, err, info = call()
      eq(res, nil, what .. " is refused")
      has(err, "conflict copy", what)
      eq((info or {}).code, "forbidden", what)
      eq(fsio.read(path), before, what .. " changed nothing")
      ok(fsio.is_file(copy), what .. " left the copy alone")
      assert(fsio.remove(copy))
    end
    local plans = require("tasks_nvim.plans")
    local plan = assert(plans.new(AREA, vim.tbl_extend("force", o, { title = "Umbau" })))
    refused("closing a plan", assert(plans.find(plan.id, { root = root })).path, function()
      return plans.close(plan.id, o)
    end)
    assert(plans.close(plan.id, o))
    refused("reopening it", assert(scan.find_done(plan.id, { root = root })).path, function()
      return mutate.reopen(plan.id, o)
    end)
    assert(mutate.reopen(plan.id, o), "without the copy it is reopened")

    local path = root .. "/" .. AREA .. "/ROADMAP/paths/rust.md"
    H.write(
      path,
      "---\ntitle: Rust\nstatus: doing\nupdated: "
        .. F.TODAY
        .. "\n---\n\n## Lernpunkte\n\n- [ ] Ownership {#own}\n  - [ ] Borrowing\n"
    )
    refused("renaming a path", path, function()
      return require("tasks_nvim.path_rename").rename(AREA .. "/rust", "rost", o)
    end)
    local promote = require("tasks_nvim.promote")
    local made = assert(promote.promote(AREA .. "/rust", "own", o))
    refused("taking a point back", assert(scan.find(made.id, { root = root })).path, function()
      return promote.unpromote(AREA .. "/rust", "own", o)
    end)
    assert(promote.unpromote(AREA .. "/rust", "own", o))
  end

  -- the copy of a report is no report, that of a day no day
  do
    local root = F.vault(H)
    local dir = root .. "/" .. AREA .. "/ROADMAP/reports/"
    H.write(dir .. "2026-10-01_look.md", "# Look\n")
    H.write(dir .. "2026-10-01_look_conf(1).md", "# Look\n")
    eq(#require("tasks_nvim.reports").all(root, { [AREA] = true }), 1)
    local entries = require("tasks_nvim.time_entries")
    local days = entries.dir(root, AREA) .. "/"
    H.write(days .. "2026-10-01.md", "---\ndate: 2026-10-01\n---\n")
    H.write(days .. "2026-10-01_conf(1).md", "---\ndate: 2026-10-01\n---\n")
    H.write(days .. "someday.md", "---\ndate: 2026-10-01\n---\n")
    local got = assert(entries.area(AREA, { root = root }))
    eq(#got, 2, "the day and the name that is no day, not the copy")
  end

  -- the generated index has no frontmatter and is seen by its heading, files that only open alike are a suspicion,
  -- other files stay what they are; a UTF-16 attachment is not damaged
  do
    local root = F.vault(H)
    local dir = root .. "/" .. AREA .. "/ROADMAP/"
    local index =
      "<!-- GENERATED by tasks.nvim (:Tasks index, render 1) -->\n# Tasks (%d)\n\nrows\n"
    H.write(dir .. "TASKS.md", index:format(1))
    H.write(dir .. "TASKS-OHANA.md", index:format(2))
    H.write(root .. "/" .. AREA .. "/Backlog/README.md", "# Backlog\n")
    H.write(root .. "/" .. AREA .. "/Backlog/README-OHANA.md", "# Backlog\n\nmore\n")
    H.write(dir .. "reports/2026-10-01_look.md", "# Look\n")
    H.write(dir .. "reports/2026-10-01_look-OHANA.md", "# Look\n\nmore\n")
    H.write(dir .. "reports/2026-10-02_run.md", "---\ntitle: Run\n---\n")
    H.write(dir .. "reports/2026-10-02_run-OHANA.md", "---\ntitle: Run\n---\nmore\n")
    -- somebody's own files: a translation, a page whose only same heading is a comment in a code block
    H.write(dir .. "notes/README.md", "# Demo\n")
    H.write(dir .. "notes/README-DE.md", "# Demo\n\nDeutsch\n")
    H.write(dir .. "reports/setup.md", "Intro.\n\n```sh\n# install it\n```\n")
    H.write(dir .. "reports/setup-Arch.md", "Intro for Arch.\n\n```sh\n# install it\n```\n")
    H.write(dir .. "reports/2026-10-01_look/out.md", "\255\254a\0b\0\n\0")
    H.write(dir .. "nachschlagewerke/x.md", "# X\n\nStand 2026-10-01\n")
    H.write(dir .. "nachschlagewerke/x-OHANA.md", "# X\n\nStand 2026-10-02\n")
    H.write(dir .. "ROADMAP.md", "# Roadmap\n")
    H.write(dir .. "ROADMAP-OHANA.md", "# Roadmap\n\nmore\n")
    local named, suspected = {}, {}
    for _, f in ipairs(findings(root, "sync-conflict")) do
      if f.severity == "error" then
        named[#named + 1] = f.message:match("^(.-) is the conflict copy")
      else
        suspected[#suspected + 1] = f.message:match("^(.-) may be the conflict copy")
      end
    end
    table.sort(named)
    table.sort(suspected)
    eq(named, { "TASKS-OHANA.md" })
    eq(suspected, {
      "2026-10-01_look-OHANA.md",
      "2026-10-02_run-OHANA.md",
      "README-DE.md",
      "README-OHANA.md",
      "ROADMAP-OHANA.md",
      "x-OHANA.md",
    })
    for _, f in ipairs(findings(root, "sync-conflict")) do
      ok(
        f.severity == "error" or not f.message:find("delete", 1, true),
        "no advice to delete: " .. f.message
      )
    end
    -- a suspected report stays in the list
    eq(#require("tasks_nvim.reports").all(root, { [AREA] = true }), 8)
    eq(findings(root, "file-damaged"), {})
  end

  -- the generated index: a damaged one is written anew, its copy has nothing to compare
  do
    local root = F.vault(H)
    write_task(root, "alpha", text_of("alpha", "Alpha"))
    local index = require("tasks_nvim.index")
    assert(index.write_area(AREA, { root = root }))
    local path = vault.index_path(root, AREA)
    local whole = assert(fsio.read(path))
    local half = whole:sub(1, math.floor(#whole / 2)) .. ("\0"):rep(64)
    H.write(path, half)
    H.write((path:gsub("%.md$", " (Ann's conflicted copy 2026-12-25).md")), whole .. "x\n")
    local found = findings(root, "file-damaged")
    eq(#found, 1)
    has(found[1].message, "writes it anew")
    found = findings(root, "sync-conflict")
    eq(#found, 1)
    has(found[1].message, "nothing is lost with it, delete the copy")
    local code, _, err = run(root, { "set", AREA .. "/alpha", "effort=M", "--today=" .. F.TODAY })
    eq({ code, err }, { 0, "" }, "set repairs the index")
    has(fsio.read(path), "Alpha")
    ok(not fsio.is_damaged(fsio.read(path)))
    -- one that is somebody's own is not touched
    local own = "# Mine\n" .. ("\0"):rep(8)
    H.write(path, own)
    eq((index.write_area(AREA, { root = root })), nil)
    eq(fsio.read(path), own)
  end

  -- an entry of a checklist: neither made a task, nor taken to another list, nor deleted
  do
    local root = F.vault(H)
    local checklist = require("tasks_nvim.checklist")
    local one = assert(checklist.list_new("One", { root = root }))
    local two = assert(checklist.list_new("Two", { root = root }))
    local entry = assert(checklist.add(one.id, "Milk", { root = root }))
    local copy = entry.path:gsub("%.md$", "_conf(1).md")
    H.write(copy, fsio.read(entry.path))
    eq(#(checklist.entries(root, one.id)), 1, "the copy is no entry")
    for what, call in pairs({
      promote = function()
        return checklist.promote(entry.id, AREA, { root = root, today = F.TODAY })
      end,
      relist = function()
        return checklist.relist(entry.id, two.id, { root = root })
      end,
      delete = function()
        return checklist.delete(entry.id, { root = root })
      end,
    }) do
      local res, err = call()
      eq(res, nil, what)
      has(err, "conflict copy", what)
      ok(fsio.is_file(entry.path) and fsio.is_file(copy), what)
    end
    eq(ids(root), {}, "no task was made")
  end

  -- a contact (its deletion asks no version of the caller)
  do
    local root = F.vault(H)
    local writer = require("tasks_nvim.contact_write")
    local path = root .. "/" .. AREA .. "/CONTACTS/ann.md"
    H.write(path, "---\nname: Ann\n---\n" .. ("\0"):rep(8))
    local res, err = writer.delete(AREA .. "/ann", { root = root })
    eq(res, nil, "a damaged file is not deleted: restore it first")
    has(err, "NUL")
    ok(fsio.is_file(path))
  end

  -- ── NUL bytes: half written, never sealed ────────────────────────────────
  do
    local root = F.vault(H)
    local zeros = ("\0"):rep(64)
    local damaged = text_of("alpha", "Alpha") .. zeros
    local path = write_task(root, "alpha", damaged)
    local id = AREA .. "/alpha"
    eq(ids(root), { "alpha" }, "the task stays listed")
    local found = findings(root, "file-damaged")
    eq(#found, 1)
    eq({ found[1].severity, found[1].id }, { "error", id })
    local function refused(what, res, err)
      eq(res, nil, what .. " is refused")
      has(err, "NUL", what)
      eq(fsio.read(path), damaged, what .. " left the file as it was")
    end
    refused("set", mutate.set(id, { effort = "M" }, { root = root, today = F.TODAY }))
    refused("done", mutate.done(id, { root = root, today = F.TODAY }))
    refused(
      "an edit",
      mutate.edit_text(id, function(t)
        return t .. "more\n"
      end, { root = root, today = F.TODAY })
    )
    local wrote, werr = fsio.write_atomic(path, "clean\n")
    refused("a whole new text", wrote or nil, werr)
    local clean = write_task(root, "beta", text_of("beta", "Beta"))
    ok(not fsio.write_atomic(clean, "half" .. zeros), "a damaged text is not written")
    ok(not fsio.create_exclusive(path:gsub("alpha", "gamma"), "half" .. zeros), "nor a new file")
    eq(fsio.read(clean), text_of("beta", "Beta"))
    -- a note of the vault that is no task
    H.write(root .. "/" .. AREA .. "/ROADMAP/ROADMAP.md", "# R\n" .. zeros)
    eq(#findings(root, "file-damaged"), 2, "any Markdown file of an area is looked at")
  end

  -- ── changed between the reading and the writing ──────────────────────────
  do
    local root = F.vault(H)
    local path = write_task(root, "alpha", text_of("alpha", "Alpha"))
    local brought = 0
    local real = fsio.write_atomic
    ---@diagnostic disable-next-line: duplicate-set-field
    fsio.write_atomic = function(p, content, opts)
      -- the service holds no lock of ours: it replaces the file while the change is being made
      if fsio.norm(p) == fsio.norm(path) then
        brought = brought + 1
        H.write(
          path,
          text_of("alpha", "Alpha") .. ("what the sync service brought (%d)\n"):format(brought)
        )
      end
      return real(p, content, opts)
    end
    local pass, res, err, info = pcall(
      mutate.set,
      AREA .. "/alpha",
      { effort = "M" },
      { root = root, today = F.TODAY }
    )
    local pass2, res2, err2, info2 = pcall(mutate.edit_text, AREA .. "/alpha", function(t)
      return t .. "mine\n"
    end, { root = root, today = F.TODAY })
    local pass3, res3, err3, info3 = pcall(fsio.update_frontmatter, path, { { "effort", "L" } })
    fsio.write_atomic = real
    ok(pass and pass2 and pass3, tostring(res) .. tostring(res2) .. tostring(res3))
    eq({ res, (info or {}).code }, { nil, "conflict" }, tostring(err))
    eq({ res2, (info2 or {}).code }, { nil, "conflict" }, tostring(err2))
    eq({ res3, (info3 or {}).code }, { false, "conflict" }, tostring(err3))
    eq(
      fsio.read(path),
      text_of("alpha", "Alpha") .. "what the sync service brought (3)\n",
      "the other change is still there, whole"
    )
  end

  -- ── only online: neither read nor written ────────────────────────────────
  do
    local root = F.vault(H)
    local path = write_task(root, "alpha", text_of("alpha", "Alpha"))
    write_task(root, "beta", text_of("beta", "Beta"))
    assert(require("tasks_nvim.index").write_area(AREA, { root = root }))
    local index = fsio.read(vault.index_path(root, AREA))
    local real = fsio.attributes
    local bits = 0x20 + 0x400000
    fsio.attributes = function(p)
      return fsio.norm(p) == fsio.norm(path) and bits or 0x20
    end
    -- a placeholder has no byte on the disk; with all of them there the system is not asked for the attributes
    local real_stat, real_lstat = vim.uv.fs_stat, vim.uv.fs_lstat
    local function placeholder(stat)
      return function(p, ...)
        local st, err = stat(p, ...)
        if st and fsio.norm(p) == fsio.norm(path) then
          st.blocks = 0
        end
        return st, err
      end
    end
    vim.uv.fs_stat, vim.uv.fs_lstat = placeholder(real_stat), placeholder(real_lstat)
    local pass, msg = pcall(function()
      for _, b in ipairs({ 0x20 + 0x400000, 0x40000, 0x1000 }) do
        bits = b
        local text, err, reason = fsio.read(path)
        eq({ text, reason }, { nil, fsio.ONLINE_ONLY }, ("bit 0x%x"):format(b))
        has(err, "online")
      end
      for _, b in ipairs({ 0x20, 0x80, 0x100000, 0x80000 }) do
        bits = b
        ok(fsio.read(path), ("0x%x is a file like any other"):format(b))
      end
      bits = 0x400000
      eq(ids(root), { "beta" })
      local code, _, err = run(root, { "list", AREA })
      eq(code, 0)
      has(err, "1 task file(s) not listed: the sync service holds them only online")
      ok(not err:find("unknown status", 1, true), "and no other reason is given: " .. err)
      local found = findings(root, "file-online-only")
      eq({ #found, found[1].severity }, { 1, "error" })
      local done, derr = mutate.set(AREA .. "/alpha", { effort = "M" }, { root = root })
      eq(done, nil)
      has(derr, "online")
      eq((mutate.done(AREA .. "/alpha", { root = root, today = F.TODAY })), nil)
      ok(not fsio.write_atomic(path, "new\n"), "nor is it replaced")
      local wrote = require("tasks_nvim.index").write_area(AREA, { root = root })
      eq(wrote, nil, "the index is not rewritten without the task")
    end)
    fsio.attributes = real
    vim.uv.fs_stat, vim.uv.fs_lstat = real_stat, real_lstat
    ok(pass, tostring(msg))
    eq(fsio.read(vault.index_path(root, AREA)), index)
    eq(ids(root), { "alpha", "beta" }, "it is there again once it is on this device")
  end

  -- a file that is only online is written over by no one, Markdown or not: the lines in it are not known here
  do
    local root = F.vault(H)
    eq(vim.system({ "git", "-C", root, "init", "-q" }):wait().code, 0)
    local path = root .. "/.gitattributes"
    H.write(path, "*.png binary\n")
    local real, real_stat, real_lstat = fsio.attributes, vim.uv.fs_stat, vim.uv.fs_lstat
    local function placeholder(stat)
      return function(p, ...)
        local st, err = stat(p, ...)
        if st and fsio.norm(p) == fsio.norm(path) then
          st.blocks = 0
        end
        return st, err
      end
    end
    fsio.attributes = function(p)
      return fsio.norm(p) == fsio.norm(path) and 0x400000 or 0x20
    end
    vim.uv.fs_stat, vim.uv.fs_lstat = placeholder(real_stat), placeholder(real_lstat)
    local pass, msg = pcall(function()
      local wrote, werr = fsio.write_atomic(path, "new\n")
      eq(wrote, false, "not a Markdown file, not written either")
      has(werr, "online")
      local res, err = require("tasks_nvim.vault_merge").install({ root = root })
      eq(res, nil, "install does not take the file for empty")
      has(err, "online")
    end)
    fsio.attributes = real
    vim.uv.fs_stat, vim.uv.fs_lstat = real_stat, real_lstat
    ok(pass, tostring(msg))
    eq(fsio.read(path), "*.png binary\n")
  end

  -- the real question to Windows: a file with OFFLINE set by hand, also with a name outside ASCII and a long path
  if require("lib.nvim.cross.platform.is_windows")() then
    local dir = H.tmpdir() .. "/größe"
    local path = dir .. "/ä.md"
    H.write(path, "x\n")
    ok(fsio.attributes(path), "the attributes are there")
    ok(not fsio.online_only(path))
    -- set through the API (a spec starts no process); a plain name, the wide form is what is under test above
    local ffi = require("ffi")
    pcall(
      ffi.cdef,
      'int __stdcall tasks_spec_set_attributes(const char *path, unsigned long bits) __asm__("SetFileAttributesA");'
    )
    local plain = H.tmpdir() .. "/plain.md"
    H.write(plain, "x\n")
    ok(ffi.C.tasks_spec_set_attributes(plain, 0x1000) ~= 0, "OFFLINE can be set")
    ok(fsio.online_only(plain), "OFFLINE is seen")
    eq(select(3, fsio.read(plain)), fsio.ONLINE_ONLY)
    ffi.C.tasks_spec_set_attributes(plain, 0x80)
    eq(fsio.read(plain), "x\n")
    eq(fsio.attributes(dir .. "/none.md"), nil)
    eq(fsio.attributes(dir .. "/" .. ("x"):rep(400) .. ".md"), nil)
  end

  -- ── a Git folder in the folder of a sync service ─────────────────────────
  do
    local base = H.tmpdir()
    local root = base .. "/OneDrive - Company/notes/vault"
    vim.fn.mkdir(root .. "/.git", "p")
    local git, service = guard.synced_git(root)
    eq({ git, service }, { fsio.norm(root .. "/.git"), "OneDrive" })
    vim.fn.delete(root .. "/.git", "rf")
    H.write(root .. "/.git", "gitdir: elsewhere\n")
    eq(guard.synced_git(root), nil, "a worktree has its Git folder elsewhere")
    vim.fn.mkdir(base .. "/.git", "p")
    eq(guard.synced_git(root), nil, "a Git folder above the synced one is not carried along")
    local st = base .. "/st"
    vim.fn.mkdir(st .. "/.stfolder", "p")
    vim.fn.mkdir(st .. "/v/.git", "p")
    eq(select(2, guard.synced_git(st .. "/v")), "Syncthing")

    local plain = F.vault(H)
    vim.fn.mkdir(plain .. "/.git", "p")
    eq(findings(plain, "sync-git"), {}, "a vault elsewhere is not warned about")
    H.write(plain .. "/.stfolder/x", "")
    local found = findings(plain, "sync-git")
    eq({ #found, found[1].severity }, { 1, "warn" })
  end
end
