-- TESTS/contract_golden.lua -- the golden files of the contract: which documents, how they are asked for, how they
-- are rendered. Shared by the spec (compares) and TESTS/golden/regenerate.lua (writes), so the two cannot drift.

local G = {}

G.dir = vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/golden/tasks-export-1"

---The day the write cases run on (`updated` of a changed task, the date in a finished file's name).
G.today = "2026-01-02"
G.time = "09:30"

---The version tag of a task file of the vault.
---@param root string
---@param id string
---@return string
local function etag(root, id)
  return assert(require("tasks_nvim.scan").find(id, { root = root })).etag
end

---A JSON request text.
---@param value table
---@return string
local function encode(value)
  return vim.json.encode(value)
end

---Two learning paths for the golden cases `paths` and `path`.
---@param root string
local function write_learning_paths(root)
  local dir = root .. "/lib.nvim/ROADMAP/paths"
  vim.fn.mkdir(dir, "p")
  local function put(path, text)
    local fh = assert(io.open(path, "wb"))
    fh:write(text)
    fh:close()
  end
  put(
    dir .. "/lua-lernen.md",
    table.concat({
      "---",
      "title: Lua lernen",
      "status: doing",
      "areas: [lib.nvim]",
      'icon: "\240\159\166\128"',
      "created: 2026-01-01",
      "updated: 2026-01-05",
      "---",
      "",
      "Plugins schreiben können.",
      "",
      "## Lernpunkte",
      "",
      "- [ ] Lua lernen {#lua}",
      "  - [ ] Syntax {#syntax}",
      "    - [x] [Manual](https://www.lua.org/manual/5.4/)",
      "      > Notiz: Rangfolge von `..` und `^`.",
      "    - [~] Programming in Lua \226\128\147 Grund: nur Kapitel 1",
      "  - [ ] C-Compiler \226\134\146 lib.nvim/c-compiler {#cc}",
      "  - [-] JIT \226\128\147 Grund: nicht nötig",
      "  - [!] Profiler {#prof}",
      "  - [~] Ohne Grund",
      "",
    }, "\n")
  )
  put(
    dir .. "/leer.md",
    "---\ntitle: Leer\nstatus: planning\ncreated: 2026-01-02\nupdated: 2026-01-02\n---\n\nNoch kein Baum.\n"
  )
end

---Two open tasks for the golden cases `task-tree` and `task-tree-none`: one with a learning tree of its own (what a point
---promoted from a path brings along: a note, a link, a state with its reason, a point promoted on, a key used twice) and
---one without the section.
---@param root string
local function write_task_with_tree(root)
  local dir = root .. "/lib.nvim/ROADMAP/tasks"
  vim.fn.mkdir(dir, "p")
  local function put(path, text)
    local fh = assert(io.open(path, "wb"))
    fh:write(text)
    fh:close()
  end
  put(
    dir .. "/lernstoff.md",
    table.concat({
      "---",
      "title: Lernstoff",
      "status: open",
      "created: 2026-01-01",
      "updated: 2026-01-05",
      "---",
      "",
      "Aus einem Punkt eines Pfads befördert.",
      "",
      "## Lernpunkte",
      "",
      "- [ ] Tabellen {#tabellen}",
      "  - [x] [Referenz](https://www.lua.org/manual/5.4/#2.5.7)",
      "    > Notiz: `#` zählt nur die Folge.",
      "  - [~] Metatabellen \226\128\147 Grund: später",
      "  - [ ] Weiterführend \226\134\146 lib.nvim/weiterfuehrend {#weiter}",
      "  - [ ] Doppelt {#tabellen}",
      "",
    }, "\n")
  )
  put(
    dir .. "/ohne-baum.md",
    "---\ntitle: Ohne Baum\nstatus: open\ncreated: 2026-01-02\nupdated: 2026-01-02\n---\n\nNur Text.\n"
  )
end

---Write the task of the golden cases `chapters` and `result-chapters`: a folder task with three recordings.
---Finished tasks that name their machines, and one claim that runs on a pool machine.
---@param root string
local function machines_of(root)
  local function put(path, text)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local fh = assert(io.open(path, "wb"))
    fh:write(text)
    fh:close()
  end
  for stem, on in pairs({
    ["2026-01-09_both"] = "worked_on: [alpha-pc, pool-1]\nfinished_on: alpha-pc\n",
    ["2026-01-10_there"] = "worked_on: [pool-1]\nfinished_on: Alpha-PC\n",
    ["2026-01-10_closed"] = "finished_on: alpha-pc\n",
    ["2026-01-10_nowhere"] = "",
  }) do
    put(
      root .. "/lib.nvim/Backlog/TASKS/" .. stem .. ".md",
      ("---\ntitle: %s\nstatus: done\ncreated: 2026-01-08\n%s---\n"):format(stem:sub(12), on)
    )
  end
  put(
    require("tasks_nvim.claims").dir(root) .. "/lib.nvim/alpha.json",
    '{ "by": "x", "host": "alpha-pc", "on": "pool-1", "since": "2025-12-31T23:00:00Z", "until": "2099-01-01T00:00:00Z" }\n'
  )
end

---A history of three commits for the vault: two in one session, one on the next day. The times are those of a wall clock
---(`os.time`), so the document is the same in every zone.
---@param root string
local function history_of(root)
  local function git(args, at)
    local day = at and ("%d +0000"):format(at) or nil
    local cmd = { "git", "-C", root, "-c", "user.name=t", "-c", "user.email=t@example.invalid" }
    vim.list_extend(cmd, { "-c", "commit.gpgsign=false", "-c", "core.hooksPath=none" })
    vim.list_extend(cmd, { "-c", "core.autocrlf=false", "-c", "core.safecrlf=false" })
    local res = vim
      .system(vim.list_extend(cmd, args), {
        text = true,
        env = day and { GIT_AUTHOR_DATE = day, GIT_COMMITTER_DATE = day } or nil,
      })
      :wait()
    assert(res.code == 0, table.concat(args, " ") .. ": " .. (res.stderr or ""))
  end
  local function commit(day, hour, min, files)
    for path, text in pairs(files) do
      vim.fn.mkdir(vim.fs.dirname(root .. "/" .. path), "p")
      local f = assert(io.open(root .. "/" .. path, "wb"))
      f:write(text)
      f:close()
      git({ "add", "--", path })
    end
    git(
      { "commit", "-q", "-m", "c" },
      os.time({ year = 2026, month = 1, day = day, hour = hour, min = min })
    )
  end
  git({ "init", "-q" })
  commit(10, 9, 0, {
    ["lib.nvim/ROADMAP/tasks/session-one.md"] = "---\ntitle: Session one\nstatus: open\ncreated: 2026-01-10\n---\n",
  })
  commit(10, 9, 40, {
    ["lib.nvim/ROADMAP/tasks/session-two.md"] = "---\ntitle: Session two\nstatus: open\ncreated: 2026-01-10\n---\n",
    ["lib.nvim/Backlog/TASKS/2026-01-10_session-old.md"] = "---\ntitle: Session old\nstatus: done\ncreated: 2026-01-10\n---\n",
  })
  commit(11, 14, 5, { ["lib.nvim/NOTES/session.md"] = "A note.\n" })
end

---A plan that grows over three commits: two tasks with it, one more later, one finished, one parked.
---@param root string
local function plan_history_of(root)
  local tasks = "lib.nvim/ROADMAP/tasks/"
  local function text(title, status, more)
    return ("---\ntitle: %s\nstatus: %s\n%screated: 2025-12-01\n---\n"):format(
      title,
      status,
      more or ""
    )
  end
  local member = "plan: lib.nvim/grown\n"
  local function commit(day, files)
    for path, content in pairs(files) do
      vim.fn.mkdir(vim.fs.dirname(root .. "/" .. path), "p")
      local f = assert(io.open(root .. "/" .. path, "wb"))
      f:write(content)
      f:close()
    end
    local at = ("%d +0000"):format(os.time({ year = 2025, month = 12, day = day, hour = 12 }))
    for _, args in ipairs({ { "add", "--", "lib.nvim" }, { "commit", "-q", "-m", "c" } }) do
      local cmd = { "git", "-C", root, "-c", "user.name=t", "-c", "user.email=t@example.invalid" }
      vim.list_extend(cmd, { "-c", "commit.gpgsign=false", "-c", "core.hooksPath=none" })
      vim.list_extend(cmd, { "-c", "core.autocrlf=false", "-c", "core.safecrlf=false" })
      local res = vim
        .system(vim.list_extend(cmd, args), {
          text = true,
          env = { GIT_AUTHOR_DATE = at, GIT_COMMITTER_DATE = at },
        })
        :wait()
      assert(res.code == 0, table.concat(args, " ") .. ": " .. (res.stderr or ""))
    end
  end
  assert(vim.system({ "git", "init", "-q", root }):wait().code == 0, "git init")
  commit(10, {
    ["lib.nvim/ROADMAP/plans/grown.md"] = text("Grown", "doing"),
    [tasks .. "grown-one.md"] = text("Grown one", "open", member),
    [tasks .. "grown-two.md"] = text("Grown two", "parked", member),
  })
  commit(15, { [tasks .. "grown-three.md"] = text("Grown three", "open", member) })
  assert(os.remove(root .. "/" .. tasks .. "grown-one.md"))
  commit(20, {
    ["lib.nvim/Backlog/TASKS/2025-12-20_grown-one.md"] = text("Grown one", "done", member),
  })
end

---@param root string
local function write_recordings(root)
  local dir = root .. "/lib.nvim/ROADMAP/tasks/lesson"
  vim.fn.mkdir(dir .. "/assets/videos", "p")
  local function put(name, text)
    local fh = assert(io.open(dir .. "/" .. name, "wb"))
    fh:write(text)
    fh:close()
  end
  put(
    "lesson.md",
    "---\ntitle: Lesson\nstatus: open\ncreated: 2026-10-01\n---\n\nThree recordings.\n"
  )
  for _, name in ipairs({ "one.webm", "three.mp4", "two.mp4" }) do
    put("assets/videos/" .. name, "video")
  end
  put(
    "assets/videos/one.chapters.vtt",
    table.concat({
      "WEBVTT",
      "",
      "00:00:00.000 --> 00:05:12.000",
      "Einleitung",
      "",
      "00:05:12.000 --> 99:59:59.999",
      "Fragen &amp; Antworten",
      "",
    }, "\n")
  )
  put(
    "assets/videos/two.chapters.vtt",
    "WEBVTT\n\n00:10.000 --> 00:20.000\nEins\n\nspäter\nZwei\n"
  )
end

---Write the plans and tasks of the golden cases of `touches`: the plan `ship` with a member that plays into `docs`, the
---plan `docs` that plays into `hub`, a task of `hub` and a task without a plan that plays into `hub` and `docs`.
---@param root string
local function write_touches(root)
  local function put(path, text)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local fh = assert(io.open(path, "wb"))
    fh:write(text)
    fh:close()
  end
  local plans_dir = root .. "/lib.nvim/ROADMAP/plans"
  local tasks_dir = root .. "/lib.nvim/ROADMAP/tasks"
  ---@param dir string
  ---@param slug string
  ---@param head string[]  # the frontmatter lines after `title`
  ---@param body string
  local function file(dir, slug, head, body)
    local lines = { "---" }
    vim.list_extend(lines, head)
    vim.list_extend(lines, { "created: 2026-01-01", "---", "", body, "" })
    put(dir .. "/" .. slug .. ".md", table.concat(lines, "\n"))
  end
  file(plans_dir, "ship", { "title: Ship", "status: doing" }, "Goal.")
  file(plans_dir, "docs", { "title: Docs", "status: doing", "touches: [lib.nvim/hub]" }, "Goal.")
  file(plans_dir, "hub", { "title: Hub", "status: doing" }, "Goal.")
  file(tasks_dir, "ship-it", {
    "title: Ship it",
    "status: open",
    "plan: lib.nvim/ship",
    "touches: [lib.nvim/docs]",
  }, "A summary.")
  file(
    tasks_dir,
    "docs-page",
    { "title: Docs page", "status: open", "plan: lib.nvim/docs" },
    "A summary."
  )
  file(
    tasks_dir,
    "hub-door",
    { "title: Hub door", "status: open", "plan: lib.nvim/hub" },
    "A summary."
  )
  file(tasks_dir, "cross-cut", {
    "title: Cross cut",
    "status: open",
    'touches: [lib.nvim/hub, "[[docs]]"]',
  }, "A summary.")
end

---Learning paths and projects that build on each other, for the golden cases `paths-requires`, `snapshot-requires`
---and `result-requires`: a path that waits under the hard gate (levels, the line of the whole path held open), one
---whose requirement is finished, one naming an id that exists nowhere, an id of another vault and a broken entry, and a
---project that waits for another.
---@param root string
local function write_requires(root)
  local function put(path, text)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local fh = assert(io.open(path, "wb"))
    fh:write(text)
    fh:close()
  end
  local paths_dir = root .. "/lib.nvim/ROADMAP/paths"
  put(
    paths_dir .. "/hobby.md",
    "---\ntitle: Elektronik Hobby\nstatus: doing\ncreated: 2026-01-01\nupdated: 2026-01-01\n---\n\n"
      .. "## Lernpunkte\n\n- [ ] Ohmsches Gesetz {#ohm}\n"
  )
  put(
    paths_dir .. "/digital.md",
    table.concat({
      "---",
      "title: Digitaltechnik",
      "status: doing",
      "requires: [lib.nvim/hobby, lib.nvim/grundlagen]",
      "requires_gate: hard",
      "created: 2026-01-02",
      "updated: 2026-01-02",
      "---",
      "",
      "## Lernpunkte",
      "",
      "- [x] Gatter {#gatter}",
      "",
      "## Level",
      "",
      "- [ ] 50 %",
      "- [ ] Pfad fertig \194\183 Belohnung: L\195\182tstation",
      "",
    }, "\n")
  )
  put(
    paths_dir .. "/weiter.md",
    '---\ntitle: Weiter\nstatus: planning\nrequires: [lib.nvim/grundlagen, lib.nvim/nirgends, "work:lib.nvim/x", kein id]\n'
      .. "created: 2026-01-03\nupdated: 2026-01-03\n---\n\nNoch kein Baum.\n"
  )
  -- the finished requirement: a path closed into the Backlog
  put(
    root .. "/lib.nvim/Backlog/FEATURES/2026-01-04_grundlagen.md",
    "---\ntitle: Grundlagen\nstatus: done\nclosed_kind: path\ncreated: 2026-01-01\nupdated: 2026-01-04\n---\n\nFertig.\n"
  )
  local projects_dir = root .. "/lib.nvim/ROADMAP/projects"
  put(
    projects_dir .. "/hobby-niveau.md",
    "---\ntitle: Hobby-Niveau\nstatus: doing\ncreated: 2026-01-01\nupdated: 2026-01-01\n---\n\nErst das.\n"
  )
  put(
    projects_dir .. "/digital-projekt.md",
    "---\ntitle: Digital-Projekt\nstatus: planning\nrequires: [lib.nvim/hobby-niveau]\n"
      .. "requires_gate: hard\ncreated: 2026-01-02\nupdated: 2026-01-02\n---\n\nDanach.\n"
  )
end

---A learning project for the golden case `snapshot-project-paths` (capabilities `project_paths`, `project_kind`): one path
---half way, one finished into the Backlog, and a project without any.
---@param root string
local function write_project_paths(root)
  local function put(path, text)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local fh = assert(io.open(path, "wb"))
    fh:write(text)
    fh:close()
  end
  put(
    root .. "/lib.nvim/ROADMAP/projects/elektronik.md",
    "---\ntitle: Elektronik\nstatus: doing\nproject_kind: learning\ncreated: 2026-01-01\nupdated: 2026-01-01\n---\n\nLernen.\n"
  )
  put(
    root .. "/lib.nvim/ROADMAP/projects/leer.md",
    "---\ntitle: Leer\nstatus: doing\ncreated: 2026-01-01\nupdated: 2026-01-01\n---\n\nKeine Pfade.\n"
  )
  put(
    root .. "/lib.nvim/ROADMAP/paths/halb.md",
    "---\ntitle: Halb\nstatus: doing\nproject: lib.nvim/elektronik\ncreated: 2026-01-02\nupdated: 2026-01-02\n---\n\n"
      .. "## Lernpunkte\n\n- [x] Strom {#strom}\n- [ ] Spannung {#spannung}\n"
  )
  put(
    root .. "/lib.nvim/Backlog/FEATURES/2026-01-04_fertig.md",
    "---\ntitle: Fertig\nstatus: done\nclosed_kind: path\nproject: lib.nvim/elektronik\ncreated: 2026-01-01\nupdated: 2026-01-04\n---\n\nFertig.\n"
  )
end

---A plan with learning paths for the golden case `snapshot-path-plan` (capability `path_plan`): the work stands in the
---second stage, one path of the first is half way, one of the second not begun, one finished into the Backlog.
---@param root string
local function write_path_plan(root)
  local function put(path, text)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local fh = assert(io.open(path, "wb"))
    fh:write(text)
    fh:close()
  end
  local dates = "created: 2026-01-01\nupdated: 2026-01-02\n---\n\n"
  local road = root .. "/lib.nvim/ROADMAP/"
  put(
    road .. "plans/kernel.md",
    "---\ntitle: Kernel\nstatus: doing\nphase_order: [grundlagen, bau]\n"
      .. dates
      .. "Ein Kernel.\n"
  )
  put(
    road .. "tasks/bootloader.md",
    "---\ntitle: Bootloader\nstatus: open\nplan: lib.nvim/kernel\nphase: bau\n"
      .. dates
      .. "Text.\n"
  )
  put(
    road .. "paths/speicher.md",
    "---\ntitle: Speicher\nstatus: doing\nplan: lib.nvim/kernel\nphase: grundlagen\n"
      .. dates
      .. "## Lernpunkte\n\n- [x] Seiten {#seiten}\n- [ ] Tabellen {#tabellen}\n"
  )
  put(
    road .. "paths/treiber.md",
    "---\ntitle: Treiber\nstatus: planning\nplan: lib.nvim/kernel\nphase: bau\n"
      .. dates
      .. "## Lernpunkte\n\n- [ ] Ports {#ports}\n"
  )
  put(
    root .. "/lib.nvim/Backlog/FEATURES/2026-01-04_boot.md",
    "---\ntitle: Boot\nstatus: done\nclosed_kind: path\nplan: lib.nvim/kernel\nphase: grundlagen\n"
      .. dates
      .. "Fertig.\n"
  )
end

---Overview projects for the golden case `snapshot-project-includes` (capability `project_includes`): one that includes the
---two of `write_project_paths`, a finished one and an id nobody has, and has a path of its own.
---@param root string
local function write_project_includes(root)
  write_project_paths(root)
  local function put(path, text)
    local fh = assert(io.open(path, "wb"))
    fh:write(text)
    fh:close()
  end
  put(
    root .. "/lib.nvim/ROADMAP/projects/technik.md",
    "---\ntitle: Technik\nstatus: doing\nincludes: [lib.nvim/elektronik, lib.nvim/leer, lib.nvim/altes, lib.nvim/nirgends]\n"
      .. "created: 2026-01-01\nupdated: 2026-01-01\n---\n\nAlles zusammen.\n"
  )
  put(
    root .. "/lib.nvim/ROADMAP/paths/eigener.md",
    "---\ntitle: Eigener\nstatus: planning\nproject: lib.nvim/technik\ncreated: 2026-01-02\nupdated: 2026-01-02\n---\n\n"
      .. "## Lernpunkte\n\n- [ ] Start {#start}\n"
  )
  put(
    root .. "/lib.nvim/Backlog/FEATURES/2026-01-05_altes.md",
    "---\ntitle: Altes\nstatus: done\nclosed_kind: project\ncreated: 2026-01-01\nupdated: 2026-01-05\n---\n\nFertig.\n"
  )
end

---Three milestones for the golden cases `milestones`, `milestone` and `result-milestone`: one over a plan, a task, a
---finished task and a task of another area with a `due` passed and a history; one of `close: manual` reached by hand;
---one broken (a bad status, a member that exists nowhere).
---@param root string
local function write_milestones(root)
  local dir = root .. "/lib.nvim/ROADMAP/milestones"
  vim.fn.mkdir(dir, "p")
  local function put(path, text)
    local fh = assert(io.open(path, "wb"))
    fh:write(text)
    fh:close()
  end
  put(
    dir .. "/release-1.md",
    table.concat({
      "---",
      'title: "Release 1"',
      "status: doing",
      "due: 2026-01-01",
      "includes: [lib.nvim/the-plan, lib.nvim/beta, lib.nvim/old-done, cascade.nvim/zeta]",
      "reached: 2025-12-20",
      "created: 2025-12-01",
      "updated: 2025-12-21",
      "---",
      "",
      "Die erste Ausgabe.",
      "",
      "## Verlauf",
      "",
      "- 2025-12-20 reached",
      "- 2025-12-21 opened again: lib.nvim/beta is open",
      "",
    }, "\n")
  )
  put(
    dir .. "/abnahme.md",
    table.concat({
      "---",
      'title: "Abnahme"',
      "status: done",
      "includes: [lib.nvim/old-done]",
      "close: manual",
      "reached: 2026-01-02",
      "created: 2025-12-01",
      "updated: 2026-01-02",
      "---",
      "",
      "## Verlauf",
      "",
      "- 2026-01-02 reached (closed by hand)",
      "",
    }, "\n")
  )
  put(
    dir .. "/kaputt.md",
    table.concat({
      "---",
      'title: "Kaputt"',
      "status: someday",
      "includes: [lib.nvim/nowhere]",
      "---",
      "",
    }, "\n")
  )
end

---A path of two exercises (capabilities `learn_next_needs_result`, `path_needs_result`): the one with a `Nachweis` and
---no `Ergebnis` needs a result, the one whose result is written does not.
---@param root string
local function write_exercise_path(root)
  vim.fn.mkdir(root .. "/lib.nvim/ROADMAP/paths", "p")
  local fh = assert(io.open(root .. "/lib.nvim/ROADMAP/paths/uebungen.md", "wb"))
  fh:write(table.concat({
    "---",
    "title: Übungen",
    "status: doing",
    "created: 2026-01-01",
    "updated: 2026-01-02",
    "---",
    "",
    "## Lernpunkte",
    "",
    "- [ ] Übung: Dateien anlegen {#dateien}",
    "  > **Aufgabe:** Lege drei Dateien an.",
    "  > **Nachweis:** Ausgabe von `ls -l` einfügen.",
    "  > **Ergebnis:**",
    "- [ ] Übung: Rechte setzen {#rechte}",
    "  > **Aufgabe:** Setze die Rechte.",
    "  > **Nachweis:** Ausgabe von `ls -l` einfügen.",
    "  > **Ergebnis:** -rw-r--r-- a.txt",
    "",
  }, "\n"))
  fh:close()
end

---A learning path with XP and levels, and the promoted task it names with its own `xp:`, for the golden cases
---`path-xp` and `result-path-xp`.
---@param root string
local function write_xp_path(root)
  local function put(path, text)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local fh = assert(io.open(path, "wb"))
    fh:write(text)
    fh:close()
  end
  put(
    root .. "/lib.nvim/ROADMAP/tasks/c-compiler.md",
    "---\ntitle: C-Compiler\nstatus: open\nxp: 60\npoint: lib.nvim/rust-lernen#cc\n"
      .. "created: 2026-01-01\nupdated: 2026-01-01\n---\n\nThe compiler.\n"
  )
  put(
    root .. "/lib.nvim/ROADMAP/paths/rust-lernen.md",
    table.concat({
      "---",
      "title: Rust lernen",
      "status: doing",
      "tags: [on-workstation, rust]",
      "created: 2026-01-01",
      "updated: 2026-01-05",
      "---",
      "",
      "## Lernpunkte",
      "",
      "- [ ] Rust lernen {#rust}",
      "  - [x] Das Buch {xp=30} {#book}",
      "  - [~] Rustlings \226\128\147 Grund: nur die Hälfte {xp=20}",
      "  - [ ] C-Compiler \226\134\146 lib.nvim/c-compiler {xp=40} {#cc}",
      "  - [-] Embedded \226\128\147 Grund: nicht nötig {xp=50}",
      "  - [ ] Ohne XP {machine=wsl} {#plain}",
      "  - [ ] Vertiefung {optional} {#deep}",
      "    - [x] Nomicon (Kap. 1) {xp=5}",
      "    - [ ] [Rust Reference](https://doc.rust-lang.org/reference/) {xp=5}",
      "- [ ] Literatur {optional} {#lit}",
      "  - [x] Ein Buch {xp=10} {#lit-a}",
      "  - [ ] Noch ein Buch {xp=10} {safety}",
      "",
      "## Level",
      "",
      "- [x] 30 XP \194\183 Einsteiger \194\183 Badge assets/badges/stern.png \194\183 Belohnung: großes Eis",
      "- [ ] 50 % \194\183 Badge assets/badges/mond.svg \194\183 Belohnung: Kino",
      "- [ ] 100 XP \194\183 Belohnung: ein Buch",
      "- [ ] 20 XP",
      "- [ ] Pfad fertig \194\183 Belohnung: Wochenende am See",
      "",
    }, "\n")
  )
end

---A path with three questions and two answers (capability `learn_questions`).
---@param root string
function G.write_questions(root)
  local function put(path, text)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local fh = assert(io.open(path, "wb"))
    fh:write(text)
    fh:close()
  end
  local key = require("tasks_nvim.selfcheck").key
  put(
    root .. "/lib.nvim/ROADMAP/paths/fragen.md",
    table.concat({
      "---",
      "title: Fragen",
      "status: doing",
      "created: 2026-01-01",
      "updated: 2026-01-01",
      "---",
      "",
      "## Selbstcheck",
      "",
      "1. Was ist ein Agent?",
      "   - Ein Programm auf dem Rechner, der die Tests ausführt.",
      "2. Was ist `move`?",
      "3. Wozu ein Lock?",
      "",
    }, "\n")
  )
  local encode_row = require("tasks_nvim.question_answers").encode_row
  local function row(text, known)
    return encode_row({
      day = "2026-01-01",
      at = "2026-01-01T08:00:00Z",
      path = "lib.nvim/fragen",
      q = key(text),
      known = known,
    })
  end
  put(
    root .. "/_Telemetry/history/answers-2026-01.jsonl",
    row("Was ist ein Agent?", false) .. "\n" .. row("Was ist `move`?", true) .. "\n"
  )
end

---Learning paths for the golden cases of the learning views (`learn-next`, …): a running path with stages, hours,
---XP, machine and safety marks, an optional subtree and a blocked point; an idle path of a begun project; an idle path
---without one; a parked one.
---@param root string
function G.write_learn_paths(root)
  local function put(path, text)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local fh = assert(io.open(path, "wb"))
    fh:write(text)
    fh:close()
  end
  local dir = root .. "/lib.nvim/ROADMAP/paths"
  put(
    root .. "/lib.nvim/ROADMAP/projects/os.md",
    "---\ntitle: Betriebssysteme\nstatus: doing\ncreated: 2026-01-01\nupdated: 2026-01-01\n---\n\nDas Projekt.\n"
  )
  put(
    dir .. "/prozesse.md",
    table.concat({
      "---",
      "title: Prozesse",
      "status: doing",
      "project: lib.nvim/os",
      "competence: lib.nvim/betriebssysteme",
      "competence_target: {t: 4, p: 3.5}",
      "due: 2026-02-27",
      'icon: "\240\159\167\160"',
      "created: 2026-01-01",
      "updated: 2026-01-03",
      "---",
      "",
      "## Lernpunkte",
      "",
      "- [ ] Stufe 1 \194\183 Grundlagen {#s1}",
      "  - [x] Was ist ein Prozess {xp=10}",
      "  - [!] Scheduler {#sched}",
      "  - [ ] Woche 1: fork und exec {h=4-6} {done_h=2} {xp=20} {#w1}",
      "    - [ ] [man fork](https://man7.org/linux/man-pages/man2/fork.2.html) {xp=5}",
      "      > Notiz: Rückgabewert prüfen.",
      "    - [ ] Nachweis: eine Shell in C {for=p3} {#shell}",
      "  - [ ] Treiber laden {machine=private} {safety} {#drv}",
      "- [ ] Stufe 2 \194\183 Speicher {#s2}",
      "  - [ ] Seitentabellen {h=2} {#pt}",
      "  - [ ] Extras {optional}",
      "    - [ ] Huge Pages",
      "",
    }, "\n")
  )
  local cdir = root .. "/lib.nvim/ROADMAP/competences"
  put(
    cdir .. "/betriebssysteme.md",
    table.concat({
      "---",
      'title: "Betriebssysteme"',
      'group: "Informatik-Kern"',
      "t: 3",
      "p: 1",
      "target_12: 4",
      "target_24: {t: 5, p: 4.5}",
      "assessed: 2026-10-29",
      "---",
      "Stallings Kap. 1\226\128\1478 gelesen. Nachweis 4: eigene Shell in C.",
      "",
    }, "\n")
  )
  put(
    cdir .. "/netze.md",
    "---\ntitle: Netze\ngroup: Informatik-Kern\nt: ?\np: 9\nlevel: hoch\n---\n"
  )
  put(
    dir .. "/signale.md",
    table.concat({
      "---",
      "title: Signale",
      "status: planning",
      "project: lib.nvim/os",
      "created: 2026-01-01",
      "updated: 2026-01-05",
      "---",
      "",
      "## Lernpunkte",
      "",
      "- [ ] SIGTERM und SIGKILL ![Ablauf](assets/signale.svg) {#term}",
      "  > Quelle: APUE, Kapitel 10.",
      "- [ ] Ergebnis: ein Handler {for=t2} {#handler}",
      "",
    }, "\n")
  )
  put(
    dir .. "/spaeter.md",
    "---\ntitle: Später\nstatus: planning\ncreated: 2026-01-01\nupdated: 2026-01-06\n---\n\n## Lernpunkte\n\n- [ ] Irgendwann\n"
  )
  put(
    root .. "/lib.nvim/Backlog/FEATURES/2026-01-02_shell.md",
    table.concat({
      "---",
      "title: Shell",
      "status: done",
      "closed_kind: path",
      "created: 2026-01-01",
      "updated: 2026-01-02",
      "---",
      "",
      "## Lernpunkte",
      "",
      "- [x] [Bash-Handbuch](https://www.gnu.org/software/bash/manual/) {#bash}",
      "  > Notiz: `set -euo pipefail` am Anfang.",
      "- [x] Nachweis: ein Skript mit Tests {for=p2} {#skript}",
      "",
    }, "\n")
  )
  put(
    dir .. "/pause.md",
    "---\ntitle: Pause\nstatus: parked\ncreated: 2026-01-01\nupdated: 2026-01-07\n---\n\n## Lernpunkte\n\n- [ ] Ruht\n"
  )
end

---A series of the learning figures for the golden case `learn-history` (and the spec): `prozesse` from the first day
---of the series (where it starts), a level reached and a reward granted; `signale` appearing later; one broken line.
---@param root string
function G.write_learn_series(root)
  local dir = root .. "/_Telemetry/history"
  vim.fn.mkdir(dir, "p")
  local function row(day, path, fields)
    local obj = vim.tbl_extend("force", {
      v = 1,
      day = day,
      path = path,
      area = "lib.nvim",
      at = day .. "T20:00:00Z",
      learned = 0,
      seen = 0,
      dropped = 0,
      open = 0,
      total = 0,
      xp = 0,
      done_h = 0,
    }, fields)
    return require("tasks_nvim.learn_history").encode_row(obj)
  end
  local lines = {
    row("2026-01-02", "lib.nvim/prozesse", { learned = 1, open = 6, total = 7, xp = 10 }),
    row(
      "2026-01-03",
      "lib.nvim/prozesse",
      { learned = 2, open = 5, total = 7, xp = 15, done_h = 2, level = 1, reached = { "1" } }
    ),
    row("2026-01-04", "lib.nvim/signale", { open = 2, total = 2 }),
    row("2026-01-05", "lib.nvim/prozesse", {
      learned = 3,
      seen = 1,
      open = 3,
      total = 7,
      xp = 35,
      done_h = 3.5,
      level = 1,
      reached = { "1" },
      given = { "1" },
    }),
    row("2026-01-05", "lib.nvim/signale", { learned = 1, open = 1, total = 2 }),
    "{broken",
  }
  local fh = assert(io.open(dir .. "/learn-2026-01.jsonl", "wb"))
  fh:write(table.concat(lines, "\n") .. "\n")
  fh:close()
end

---Write the meetings of the golden cases `meetings`, `meeting` and `task-with-meetings` into `root`.
---@param root string
function G.write_meetings(root)
  local function write(path, text)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local fh = assert(io.open(path, "wb"))
    fh:write(text)
    fh:close()
  end
  local dir = root .. "/lib.nvim/MEETINGS"
  write(
    dir .. "/sync/sync.md",
    table.concat({
      "---",
      'title: "Sync on alpha"',
      "status: planned",
      "date: 2026-01-12",
      'time: "14:00"',
      'end: "15:30"',
      "tz: Europe/Vienna",
      "location: Room 3",
      "online: https://teams.microsoft.com/l/meetup-join/abc",
      "tasks: [lib.nvim/alpha, lib.nvim/beta]",
      "notify: [-15m, -1d@18:00]",
      "notify_to: [me@example.org]",
      "image: assets/images/cover.png",
      "icon: handshake",
      "tags: [sync]",
      "created: 2026-01-02",
      "---",
      "",
      "Where alpha stands.",
      "",
      "## Agenda",
      "- [x] State",
      "- [ ] Next steps",
      "",
      "## Teilnehmer",
      "- [x] Rick <rick@example.org> (Organisator)",
      "- [ ] Stefan (Ich)",
      "",
      "## Unterlagen",
      "- [Slides](assets/slides.pdf)",
      "- https://example.org/wiki",
      "",
      "## Folgeaufgaben",
      "- [ ] Write it down -> lib.nvim/gamma",
      "- [x] Ask Rick",
      "",
    }, "\n")
  )
  write(dir .. "/sync/assets/images/cover.png", "png")
  write(
    dir .. "/kickoff.md",
    "---\ntitle: Kickoff\nstatus: done\ndate: 2026-01-05\nduration: 48h\ntasks: [lib.nvim/alpha]\n"
      .. "icon: handshake\n---\n\nThe start.\n\n## Ergebnis\nAgreed.\n"
  )
  write(
    dir .. "/old-word.md",
    "---\ntitle: Broken\nstatus: held\ndate: 2026-01-20\n---\n\nOld word.\n"
  )
  write(dir .. "/someday.md", "---\ntitle: Someday\nstatus: planned\n---\n\nNo date yet.\n")
end

---Write the checklists of the golden cases `checklists`, `checklist` and `result-checklists` into `root` (made-up
---entries): a list "Einkauf" with an open entry with a text and tags, a ticked one, one with an attachment (folder form)
---and one written by hand without a title; an empty list "Ideen" (no `class:`: it reads `internal`; "Einkauf" says `public`); a folder `_list-ohne-datei/` without its `list.md`.
---@param root string
function G.write_checklists(root)
  local function write(path, text)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local fh = assert(io.open(path, "wb"))
    fh:write(text)
    fh:close()
  end
  local dir = root .. "/_list-einkauf"
  write(
    dir .. "/list.md",
    "---\ntitle: Einkauf\ncreated: 2026-01-01T08:00:00Z\nclass: public\n---\n"
  )
  write(
    dir .. "/20260110-090000-milch-kaufen.md",
    "---\ntitle: Milch kaufen\ncreated: 2026-01-10T09:00:00Z\ntags: [laden, bio]\nupdated: 2026-01-10\n---\n\nDie laktosefreie.\n"
  )
  write(
    dir .. "/20260109-080000-anrufen.md",
    "---\ntitle: Anrufen\ncreated: 2026-01-09T08:00:00Z\ndone: 2026-01-09\ntags: [laden]\nupdated: 2026-01-09\n---\n"
  )
  write(
    dir .. "/20260111-100000-skizze/20260111-100000-skizze.md",
    "---\ntitle: Skizze\ncreated: 2026-01-11T10:00:00Z\nupdated: 2026-01-11\n---\n"
  )
  write(dir .. "/20260111-100000-skizze/assets/images/board.png", "png")
  write(dir .. "/by-hand.md", "# Einfach so notiert\n\nOhne Kopf.\n")
  write(root .. "/_list-ideen/list.md", "---\ntitle: Ideen\ncreated: 2026-01-02T08:00:00Z\n---\n")
  vim.fn.mkdir(root .. "/_list-ohne-datei", "p")
end

---Write the list of the golden cases `checklist-order` and `result-entry-move` into `root` (made-up entries): "Reihenfolge"
---with two entries without a rank (the newer on top) and two with one, the older with the lower rank.
---@param root string
function G.write_checklist_order(root)
  local dir = root .. "/_list-reihenfolge"
  vim.fn.mkdir(dir, "p")
  local function write(name, text)
    local fh = assert(io.open(dir .. "/" .. name, "wb"))
    fh:write(text)
    fh:close()
  end
  write("list.md", "---\ntitle: Reihenfolge\ncreated: 2026-01-01T07:00:00Z\n---\n")
  write(
    "20260120-080000-neu.md",
    "---\ntitle: Neu\ncreated: 2026-01-20T08:00:00Z\nupdated: 2026-01-20\n---\n"
  )
  write(
    "20260115-080000-auch-neu.md",
    "---\ntitle: Auch neu\ncreated: 2026-01-15T08:00:00Z\nupdated: 2026-01-15\n---\n"
  )
  write(
    "20260101-080000-zuerst.md",
    "---\ntitle: Zuerst\ncreated: 2026-01-01T08:00:00Z\nrank: 1000\nupdated: 2026-01-01\n---\n"
  )
  write(
    "20260118-080000-danach.md",
    "---\ntitle: Danach\ncreated: 2026-01-18T08:00:00Z\nrank: 2000\nupdated: 2026-01-18\n---\n"
  )
end

---Write the lists of the golden cases `checklist-favorite` and `result-entry-favorite` into `root` (made-up entries): the
---list of `write_checklist_order` with "Danach" pinned on top (`favorite: true`), and an empty list "Ablage".
---@param root string
function G.write_checklist_favorite(root)
  G.write_checklist_order(root)
  local function write(path, text)
    local fh = assert(io.open(path, "wb"))
    fh:write(text)
    fh:close()
  end
  write(
    root .. "/_list-reihenfolge/20260118-080000-danach.md",
    "---\ntitle: Danach\ncreated: 2026-01-18T08:00:00Z\nrank: 2000\nfavorite: true\nupdated: 2026-01-18\n---\n"
  )
  vim.fn.mkdir(root .. "/_list-ablage", "p")
  write(root .. "/_list-ablage/list.md", "---\ntitle: Ablage\ncreated: 2026-01-02T07:00:00Z\n---\n")
end

---Write the list of the golden cases `checklist-nest` and `result-entry-nest` into `root` (made-up entries): the list of
---`write_checklist_order` with "Auch neu" nested under "Zuerst" and "Neu" under "Auch neu" (two levels), and an entry
---"Waise" whose parent is not in the list (it stands at the top).
---@param root string
function G.write_checklist_nest(root)
  G.write_checklist_order(root)
  local dir = root .. "/_list-reihenfolge"
  local function write(name, text)
    local fh = assert(io.open(dir .. "/" .. name, "wb"))
    fh:write(text)
    fh:close()
  end
  write(
    "20260115-080000-auch-neu.md",
    "---\ntitle: Auch neu\ncreated: 2026-01-15T08:00:00Z\nparent: 20260101-080000-zuerst\nupdated: 2026-01-15\n---\n"
  )
  write(
    "20260120-080000-neu.md",
    "---\ntitle: Neu\ncreated: 2026-01-20T08:00:00Z\nparent: 20260115-080000-auch-neu\nupdated: 2026-01-20\n---\n"
  )
  write(
    "20260110-080000-waise.md",
    "---\ntitle: Waise\ncreated: 2026-01-10T08:00:00Z\nparent: 20251201-080000-geloescht\nupdated: 2026-01-10\n---\n"
  )
end

---Write the calendar entries of the golden cases `time-entries` and `result-time-import` into `root`: a day with an
---imported entry, one changed by hand, a manual one with a note and a day-long absence, and a day with a broken line
---(still read, with its problem).
---@param root string
function G.write_time(root)
  local dir = root .. "/lib.nvim/TIME"
  vim.fn.mkdir(dir, "p")
  local function write(path, text)
    local fh = assert(io.open(path, "wb"))
    fh:write(text)
    fh:close()
  end
  write(
    dir .. "/2026-01-05.md",
    table.concat({
      "---",
      "date: 2026-01-05",
      "tz: Europe/Vienna",
      "updated: 2026-01-05",
      "---",
      "",
      "- 08:00-08:30 travel: Train",
      "  late again",
      "- 09:00-10:15 work: Case 100001 #sap-100001 {aid=ab12cd34ef56 source=demo key=pc1:1 certainty=likely sum=6f1d1f0c0c11}",
      "- 12:00-12:30 break {source=demo key=pc1:2 sum=df7aa3dc42ac}",
      "- 13:00-14:00 online_meeting: XDU standup {project=xdu-migration case_kind=sap case_flow=fts}",
      "- 14:00-14:30 customer_call: XDU test {project=xdu-migration case_kind=cs}",
      "",
    }, "\n")
  )
  write(
    dir .. "/2026-01-06.md",
    table.concat({
      "---",
      "date: 2026-01-06",
      "---",
      "",
      "- all-day absence/vacation: Away",
      "- 9 to 5 work",
      "",
    }, "\n")
  )
  -- an attachment of the entry with the stable key `ab12cd34ef56`: it shows in `assets` of that item
  vim.fn.mkdir(dir .. "/assets/ab12cd34ef56/screenshots", "p")
  local shot = assert(io.open(dir .. "/assets/ab12cd34ef56/screenshots/shot.png", "wb"))
  shot:write("PNG-golden")
  shot:close()
end

---Write the types file of the golden cases `time-custom-types` and `time-custom-stats` into `root` (`time-types.json`: a
---category that counts as nothing with one type, a type of the built-in work time, a hidden type and one entry that is
---wrong and left out) and a day with an entry of each.
---@param root string
function G.write_time_types(root, whole)
  local function write(path, text)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local fh = assert(io.open(path, "wb"))
    fh:write(text)
    fh:close()
  end
  write(
    root .. "/time-types.json",
    table.concat({
      "{",
      '  "version": 1,',
      '  "hidden": { "types": ["travel"], "categories": [] },',
      '  "categories": [',
      '    { "name": "volunteering", "label": { "de": "Ehrenamt", "en": "Volunteering" }, "counts_as": "none", "colour": 3 }',
      "  ],",
      '  "types": [',
      '    { "name": "club", "category": "volunteering", "mark": "V", "label": { "de": "Verein", "en": "Club" } },',
      '    { "name": "on_call", "category": "work_time", "label": { "de": "Bereitschaft", "en": "On call" } }'
        .. (
          whole and ""
          or ',\n    { "name": "wrong", "category": "nowhere", "label": { "de": "Falsch", "en": "Wrong" } }'
        ),
      "  ]",
      "}",
      "",
    }, "\n")
  )
  write(
    root .. "/lib.nvim/TIME/2026-01-05.md",
    table.concat({
      "---",
      "date: 2026-01-05",
      "---",
      "",
      "- 08:00-09:00 travel: Train",
      "- 09:00-11:00 on_call: Pager",
      "- 10:00-12:00 work: Report",
      "- 18:00-19:30 club: Board meeting",
      "",
    }, "\n")
  )
end

---Write the study time of the golden case `time-study` into `root`, beside work time of the same day (`G.write_time`)
---that must not be in the document.
---@param root string
function G.write_study(root)
  G.write_time(root)
  local dir = root .. "/lib.nvim/STUDY"
  vim.fn.mkdir(dir, "p")
  local fh = assert(io.open(dir .. "/2026-01-05.md", "wb"))
  fh:write(table.concat({
    "---",
    "date: 2026-01-05",
    "---",
    "",
    "- 09:00-09:45 training: Rust book #rust {path=lib.nvim/rust#ownership}",
    "- 20:00-21:30 online_training: Course {path=lib.nvim/rust}",
    "",
  }, "\n"))
  fh:close()
end

---Write the time of the golden case `time-by-path` into `root`: work and study time at one path (at a point, at one that
---is gone, at none; 15 minutes in both calendars at once) and work time at a path that does not exist.
---@param root string
function G.write_time_by_path(root)
  local function write(path, lines)
    vim.fn.mkdir(vim.fs.dirname(root .. "/lib.nvim/" .. path), "p")
    local fh = assert(io.open(root .. "/lib.nvim/" .. path, "wb"))
    fh:write(table.concat(lines, "\n"))
    fh:close()
  end
  write("ROADMAP/paths/rust.md", {
    "---",
    "title: Rust",
    "status: doing",
    "areas: [lib.nvim]",
    "---",
    "",
    "## Lernpunkte",
    "",
    "- [ ] Ownership {#ownership}",
    "",
  })
  write("TIME/2026-01-05.md", {
    "---",
    "date: 2026-01-05",
    "---",
    "",
    "- 09:00-10:00 training: Course {path=lib.nvim/rust#ownership}",
    "- 11:00-11:30 training {path=lib.nvim/gone}",
    "- 13:00-15:00 work: No path",
    "",
  })
  write("STUDY/2026-01-05.md", {
    "---",
    "date: 2026-01-05",
    "---",
    "",
    "- all-day training {path=lib.nvim/rust}",
    "- 09:45-10:30 training: Book {path=lib.nvim/rust#ownership}",
    "- 20:00-20:20 training {path=lib.nvim/rust#dropped}",
    "",
  })
end

---Write the open calendar entries of the golden cases `time-open-entries` and `time-open-stats` into `root`: one begun
---today (`G.today`) that counts up to `G.time`, a closed one before it, and one of the day before that was never ended
---(it counts nothing).
---@param root string
function G.write_time_open(root)
  local dir = root .. "/lib.nvim/TIME"
  vim.fn.mkdir(dir, "p")
  local function write(path, text)
    local fh = assert(io.open(path, "wb"))
    fh:write(text)
    fh:close()
  end
  write(
    dir .. "/2026-01-01.md",
    table.concat({ "---", "date: 2026-01-01", "---", "", "- 16:00- work: Forgotten", "" }, "\n")
  )
  write(
    dir .. "/2026-01-02.md",
    table.concat({
      "---",
      "date: 2026-01-02",
      "---",
      "",
      "- 07:30-08:00 travel: Train",
      "- 08:00- work: Review #sap-100001",
      "  still running",
      "",
    }, "\n")
  )
end

---Write the calendar entries of the golden cases `time-open-start` and `time-open-start-stats` into `root`: two of which
---only the end is known, one today between closed ones and one alone on the day before.
---@param root string
function G.write_time_open_start(root)
  local dir = root .. "/lib.nvim/TIME"
  vim.fn.mkdir(dir, "p")
  local function write(path, lines)
    local fh = assert(io.open(path, "wb"))
    fh:write(table.concat(lines, "\n") .. "\n")
    fh:close()
  end
  write(
    dir .. "/2026-01-01.md",
    { "---", "date: 2026-01-01", "---", "", "- -16:00 work: Call #sap-100001" }
  )
  write(dir .. "/2026-01-02.md", {
    "---",
    "date: 2026-01-02",
    "---",
    "",
    "- 07:30-08:00 travel: Train",
    "- -09:00 work: Review",
    "- 09:30-10:00 work: Case",
  })
end

---Write the contacts of the golden cases `contacts` and `contact` into `root`: one with every field and a folder, one
---plain, one with a zone that is none (still listed, with its problem).
---@param root string
function G.write_contacts(root)
  local function write(path, text)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local fh = assert(io.open(path, "wb"))
    fh:write(text)
    fh:close()
  end
  local dir = root .. "/lib.nvim/CONTACTS"
  write(
    dir .. "/rick-beispiel/rick-beispiel.md",
    table.concat({
      "---",
      'name: "Rick Beispiel"',
      'org: "Beispiel GmbH"',
      'role: "Support, T2"',
      "emails: [rick@example.org, r.beispiel@example.org]",
      'phones: ["+43 1 2345678"]',
      "tz: Europe/Vienna",
      "tags: [t2, kunde]",
      "created: 2026-01-02",
      "updated: 2026-01-09",
      "---",
      "",
      "Contact at the customer for the T2 cases.",
      "",
      "## Notizen",
      "",
      "Prefers mail over calls.",
      "",
    }, "\n")
  )
  write(dir .. "/rick-beispiel/assets/card.png", "png")
  write(
    dir .. "/anna-muster.md",
    "---\nname: Anna Muster\norg: Muster AG\nemails: [anna@example.org]\ntags: [kunde]\n---\n\nSales.\n"
  )
  write(dir .. "/bad-zone.md", "---\nname: Bad Zone\ntz: Vienna\n---\n\nWrong zone.\n")
end

---Write the two decisions of the golden case `decisions` into `root` (fixed text: no clock, no machine).
---@param root string
function G.write_decisions(root)
  local dir = root .. "/lib.nvim/ROADMAP/decisions"
  vim.fn.mkdir(dir, "p")
  local function write(name, head, answer, ticks)
    local fh = assert(io.open(dir .. "/" .. name .. ".md", "wb"))
    local lines = { "---" }
    vim.list_extend(lines, head)
    vim.list_extend(lines, {
      "---",
      "",
      "## Kontext",
      "",
      "Both ways work; one had to be taken.",
      "",
      "## Offene Fragen",
      "",
      "### Which format? [q1]",
      "- [" .. ticks[1] .. "] One file per decision",
      "      No conflicts between sessions.",
      "- [" .. ticks[2] .. "] One index file",
      "",
      "## Antwort",
      "",
      answer,
    })
    fh:write(table.concat(lines, "\n"))
    fh:close()
  end
  write("2026-01-10_format", {
    "title: Format of the decisions",
    "decided: 2026-01-10T18:30:00+01:00",
    "by: orch-engine",
    "chosen: 1",
    "weight: important",
    "reversible: true",
    "status: open",
    "host: STEVESPC",
    "task: lib.nvim/alpha",
    "refs: [lib.nvim@abc1234]",
  }, "", { " ", " " })
  write("2026-01-09_index", {
    "title: Where the list lives",
    "decided: 2026-01-09T08:00:00+01:00",
    "by: orch-engine",
    "chosen: 1",
    "weight: normal",
    "reversible: false",
    "status: other",
    "answered: 2026-01-09T12:00:00+01:00",
    "follow: lib.nvim/alpha",
  }, "Both, please.\n", { " ", "x" })
end

---Write the reports of the golden cases `reports` and `report` into `root`: a report with every kind of reference (a
---task open and finished, a typo, a reference work by its link and by its id, a file in its folder of data, a link out of the vault, a web
---address, a commit, a mail address that is no commit, another report by its id), an older one with a frontmatter
---title, one with neither day nor heading, and a reference work with its day in a `Stand` line.
---@param root string
function G.write_reports(root)
  local function write(path, text)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local fh = assert(io.open(path, "wb"))
    fh:write(text)
    fh:close()
  end
  local dir = root .. "/lib.nvim/ROADMAP/reports"
  write(
    dir .. "/2026-01-10_golden-report.md",
    table.concat({
      "# Golden report",
      "",
      "Open `lib.nvim/alpha`, finished `lib.nvim/old-done`, a typo `lib.nvim/no-such-task`.",
      "See [the status](../nachschlagewerke/status.md), [the data](2026-01-10_golden-report-daten/data.csv),",
      "[outside](../../../../outside.txt), [gone](gone.csv) and [the web](https://example.org/x).",
      "Commit tasks.nvim@1a2b3c4d, a mail rick@deadbeef.com, the older report `lib.nvim/2026-01-05_older`.",
      "The reference work by its id `lib.nvim/ref/status`.",
      "",
    }, "\n")
  )
  write(dir .. "/2026-01-10_golden-report-daten/data.csv", "a;b\n1;2\n")
  write(dir .. "/2026-01-05_older.md", "---\ntitle: Older report\n---\n\nNo heading in the text.\n")
  write(dir .. "/notes-without-day.md", "Just notes, no heading.\n")
  write(
    root .. "/lib.nvim/ROADMAP/nachschlagewerke/status.md",
    "---\ntags: [golden, state]\n---\n# Status\n\nStand 2026-01-09\n"
  )
end

---Write what the golden case `code-places` reads: a task with places in code, the docmap map of its area's repo in a
---folder of repos beside `root` (`meta.repo_url` names it on GitHub), a repo without a map, and `commit-links.json`
---of the vault naming that one.
---@param root string
---@return string repos  the folder that holds the repos
function G.write_code(root)
  local function write(path, text)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local fh = assert(io.open(path, "wb"))
    fh:write(text)
    fh:close()
  end
  local repos = vim.fs.dirname(root) .. "/golden-repos"
  write(
    repos .. "/lib.nvim/docs/map/module_map.json",
    vim.json.encode({
      meta = { repo_url = "https://github.com/golden-owner/lib.nvim" },
      nodes = { { id = "lua/x.lua", functions = { { name = "M.read" } } }, { id = "lua" } },
    })
  )
  vim.fn.mkdir(repos .. "/cascade.nvim", "p")
  write(
    root .. "/commit-links.json",
    '{ "version": 1, "github": { "golden-links": ["cascade.nvim"] } }\n'
  )
  write(
    root .. "/lib.nvim/ROADMAP/tasks/golden-code.md",
    table.concat({
      "---",
      "title: Golden code",
      "status: open",
      "code: [lua/x.lua#M.read, lua/x.lua#M.gone, lua/old.lua, cascade.nvim:lua/c.lua, lib.nvim:]",
      "---",
      "",
      "The places in code.",
      "",
    }, "\n")
  )
  return repos
end

---Write the rules-vault of the golden cases `report-rules` and `rule` beside `root` (not in the vault: a rules-vault is
---a vault of its own) and a report that names its rules: one found once, a typo, and one two rulesets have.
---@param root string
---@return string rules  the rules-vault
function G.write_rules(root)
  local function write(path, text)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local fh = assert(io.open(path, "wb"))
    fh:write(text)
    fh:close()
  end
  local rules = vim.fs.dirname(root) .. "/golden-rules-vault"
  write(
    rules .. "/rulesets/work/_rules/ABC/ABC-12.md",
    "---\nid: ABC-12\nseverity: critical\nfamily: ABC\n---\n\n#### `ABC-12` - Shared checkouts stay untouched\n\nThe text of the rule.\n"
  )
  write(rules .. "/rulesets/work/_rules/DUP/DUP-01.md", "# `DUP-01` - In work\n")
  write(rules .. "/rulesets/web/_rules/DUP/DUP-01.md", "# `DUP-01` - In web\n")
  write(
    root .. "/lib.nvim/ROADMAP/reports/2026-01-11_golden-rules.md",
    "# Golden rules\n\nKept by `ABC-12`; a typo ABC-13 and DUP-01 of two rulesets stay text.\n"
  )
  return rules
end

---The contacts of `write_contacts` and two meetings whose participants resolve to them: by a name that links to the
---contact, by the address, and a line no contact has (golden cases `meeting-participants`, `contact-history`).
---@param root string
function G.write_participants(root)
  G.write_contacts(root)
  local function write(path, text)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local fh = assert(io.open(path, "wb"))
    fh:write(text)
    fh:close()
  end
  local dir = root .. "/lib.nvim/MEETINGS"
  write(
    dir .. "/standup.md",
    table.concat({
      "---",
      'title: "Standup"',
      "status: planned",
      "date: 2026-01-13",
      'time: "09:00"',
      "---",
      "",
      "Daily.",
      "",
      "## Teilnehmer",
      "- [x] [Rick](lib.nvim/rick-beispiel) (Lead)",
      "- [ ] Anna <ANNA@example.org>",
      "- [ ] Stranger <stranger@example.org>",
      "",
    }, "\n")
  )
  write(
    dir .. "/retro.md",
    "---\ntitle: Retro\nstatus: done\ndate: 2026-01-09\n---\n\nLooking back.\n\n## Teilnehmer\n- Rick <r.beispiel@example.org> (Gast)\n"
  )
end

---Write a weekly series with an excepted day, an end and one occurrence that has its file (moved by a day) into
---`root`: the golden cases `meetings-series`, `meeting-occurrence` and `result-meeting-series`.
---@param root string
function G.write_series(root)
  local function write(path, text)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local fh = assert(io.open(path, "wb"))
    fh:write(text)
    fh:close()
  end
  local dir = root .. "/lib.nvim/MEETINGS"
  write(
    dir .. "/one-on-one.md",
    table.concat({
      "---",
      'title: "1:1 Rick"',
      "status: planned",
      "date: 2026-01-05",
      'time: "10:00"',
      "duration: 30m",
      "tasks: [lib.nvim/alpha]",
      "repeat: weekly",
      "repeat_until: 2026-02-02",
      "except: [2026-01-19]",
      "created: 2026-01-02",
      "---",
      "",
      "## Agenda",
      "- [ ] Blockers",
      "",
      "## Protokoll",
      "",
    }, "\n")
  )
  write(
    dir .. "/one-on-one-2026-01-12.md",
    table.concat({
      "---",
      'title: "1:1 Rick"',
      "status: done",
      "date: 2026-01-13",
      'time: "10:00"',
      "duration: 30m",
      "tasks: [lib.nvim/alpha]",
      "series: lib.nvim/one-on-one",
      "created: 2026-01-12",
      "---",
      "",
      "## Ergebnis",
      "Agreed.",
      "",
    }, "\n")
  )
end

---Each case: the file name (without `.json`), the method and the request text (`nil`: no request; a function builds it
---from the vault it runs on). `fresh`: the case WRITES, so it runs on a vault of its own and cannot change what the
---other cases see.
---@type { name: string, method: string, request: string|(fun(root: string): string)|nil, fresh: boolean|nil }[]
G.cases = {
  { name = "hello", method = "hello" },
  { name = "snapshot", method = "snapshot" },
  { name = "list-page", method = "list", request = '{"params":{"limit":5,"offset":0}}' },
  { name = "order-roi", method = "order", request = '{"params":{"sort":"roi"}}' },
  -- the order to work through an area (capability `work_order`)
  { name = "work-order", method = "work_order", request = '{"params":{"area":"lib.nvim"}}' },
  -- the claims of other machines (capability `claims_refresh`): a vault that shares none, and one whose `origin` did not
  -- answer 40 seconds ago (too soon to ask again) and last did ten minutes ago
  { name = "claims-refresh-off", method = "claims_refresh" },
  {
    name = "claims-refresh",
    method = "claims_refresh",
    fresh = true,
    request = function(root)
      local res = vim.system({ "git", "-C", root, "init", "-q" }, { text = true }):wait()
      assert(res.code == 0, res.stderr)
      local function put(path, text)
        vim.fn.mkdir(vim.fs.dirname(path), "p")
        local fh = assert(io.open(path, "wb"))
        fh:write(text)
        fh:close()
      end
      put(root .. "/claims.json", '{ "schema": 1, "share": "origin" }\n')
      local claims = require("tasks_nvim.claims")
      local now = claims.parse_time("2026-01-01T00:00:00Z")
      local mirror = require("tasks_nvim.claim_refs").mirror_dir(root)
      put(mirror .. "/asked", ("%d failed %d\n"):format(now - 40, now - 600))
      put(
        mirror .. "/lib.nvim/alpha.json",
        '{ "by": "x", "since": "2025-12-31T23:00:00Z", "until": "2099-01-01T00:00:00Z" }\n'
      )
      return "{}"
    end,
  },
  { name = "lists-builtin", method = "lists" },
  -- a list of the configuration that leaves tasks out by tag (capability `list_not_tag`)
  {
    name = "lists-not-tag",
    method = "lists",
    config_lists = {
      quiet = {
        desc = "Open tasks without the acceptance",
        status = "open",
        not_tag = "needs-live-test",
      },
    },
  },
  { name = "groupings", method = "groupings" },
  { name = "views", method = "views" },
  { name = "task-alpha", method = "task", request = '{"params":{"id":"lib.nvim/alpha"}}' },
  {
    -- a claim that says where, on which machine and from which chat (capability `claim_place`); it runs until 2099,
    -- so `expired` stays false whatever the clock of the run
    name = "claim-place",
    method = "task",
    fresh = true,
    request = function(root)
      local claims = require("tasks_nvim.claims")
      local path = claims.path(root, "lib.nvim/alpha") --[[@as string]]
      assert(claims.ensure_dir(root))
      vim.fn.mkdir(vim.fs.dirname(path), "p")
      local fh = assert(io.open(path, "wb"))
      fh:write(table.concat({
        "{",
        '  "by": "tn-claim",',
        '  "host": "STEVESPC",',
        '  "ip": "100.64.0.7",',
        '  "on": "OHANA",',
        '  "role": "private",',
        '  "session": { "id": "1a2b3c4d-5e6f", "title": "tasks.nvim claim fields" },',
        '  "since": "2026-01-01T00:00:00Z",',
        '  "until": "2099-01-01T00:00:00Z",',
        '  "where": { "branch": "claude/x", "repo": "tasks.nvim", "worktree": "tn-claim" }',
        "}",
        "",
      }, "\n"))
      fh:close()
      return '{"params":{"id":"lib.nvim/alpha"}}'
    end,
  },
  {
    -- a task whose hard blocker is due after it starts and whose soft one is not (capability `late_blockers`)
    name = "task-late-blocker",
    method = "task",
    fresh = true,
    request = function(root)
      local function write(slug, extra)
        local path = root .. "/lib.nvim/ROADMAP/tasks/" .. slug .. ".md"
        vim.fn.mkdir(vim.fs.dirname(path), "p")
        local fh = assert(io.open(path, "wb"))
        fh:write(
          ("---\ntitle: %s\nstatus: open\n%screated: 2026-01-01\nupdated: 2026-01-01\n---\n\nLate.\n"):format(
            slug,
            extra
          )
        )
        fh:close()
      end
      write("late-blocker", "due: 2026-03-10\n")
      write("early-blocker", "due: 2026-02-20\n")
      write(
        "waits-on-late",
        "start: 2026-03-01\ndue: 2026-03-20\nblocked_by: [lib.nvim/late-blocker]\nafter: [lib.nvim/early-blocker]\n"
      )
      return '{"params":{"id":"lib.nvim/waits-on-late"}}'
    end,
  },
  {
    -- a task in its folder form with a board and a screenshot (capability `task_assets`): the other files of its
    -- folder, relative to it, sorted; the task file itself is none of them
    name = "task-folder-assets",
    method = "task",
    fresh = true,
    request = function(root)
      local dir = root .. "/lib.nvim/ROADMAP/tasks/boarded"
      local function write(path, text)
        vim.fn.mkdir(vim.fs.dirname(path), "p")
        local fh = assert(io.open(path, "wb"))
        fh:write(text)
        fh:close()
      end
      write(
        dir .. "/boarded.md",
        "---\ntitle: Boarded\nstatus: open\ncreated: 2026-01-01\nupdated: 2026-01-01\n---\n\nDrawn.\n"
      )
      write(dir .. "/assets/boards/sketch.ink.json", '{"schema":"tasks-ink/1","pages":[]}\n')
      write(dir .. "/assets/boards/sketch.svg", "<svg/>\n")
      write(dir .. "/assets/screenshots/shot.png", "png")
      return '{"params":{"id":"lib.nvim/boarded"}}'
    end,
  },
  {
    -- a routine with its finished rounds (capability `rounds`): two earlier rounds of the same stem, newest first; a
    -- finished task of that stem without `repeat` and a routine of another stem are no rounds of it
    name = "task-routine",
    method = "task",
    fresh = true,
    request = function(root)
      local function write(path, text)
        vim.fn.mkdir(vim.fs.dirname(path), "p")
        local fh = assert(io.open(path, "wb"))
        fh:write(text)
        fh:close()
      end
      local function file(title, status, extra)
        return ("---\ntitle: %s\nstatus: %s\n%screated: 2026-01-01\nupdated: 2026-01-01\n---\n\nA routine.\n"):format(
          title,
          status,
          extra
        )
      end
      write(
        root .. "/lib.nvim/ROADMAP/tasks/backup-check-2026-03-01.md",
        file("Backup check", "open", "repeat: 4w\ndue: 2026-03-01\n")
      )
      write(
        root .. "/lib.nvim/Backlog/TASKS/2026-01-03_backup-check.md",
        file(
          "Backup check",
          "done",
          "repeat: 4w\ndue: 2026-01-01\ndone_in: lib.nvim@aaa1111\ncommits: [lib.nvim@aaa1111]\n"
        )
      )
      write(
        root .. "/lib.nvim/Backlog/TASKS/2026-02-02_backup-check-2026-01-31.md",
        file("Backup check", "done", "repeat: 4w\ndue: 2026-01-31\n")
      )
      write(
        root .. "/lib.nvim/Backlog/TASKS/2026-01-05_backup-check-2026-01-04.md",
        file("Backup check, once", "done", "due: 2026-01-04\n")
      )
      write(
        root .. "/lib.nvim/Backlog/TASKS/2026-01-06_backup-checks.md",
        file("Other routine", "done", "repeat: 1w\ndue: 2026-01-05\n")
      )
      return '{"params":{"id":"lib.nvim/backup-check-2026-03-01"}}'
    end,
  },
  {
    -- a finished task read from its area's Backlog (capability `task_finished`): its commits and done_in, its body,
    -- `finished`, no readiness and no rounds; how it ended and the learning point it came from (capability `outcome`);
    -- the CI state of its commits (capability `ci`)
    name = "task-finished",
    method = "task",
    fresh = true,
    request = function(root)
      local path = root .. "/lib.nvim/Backlog/FEATURES/2026-01-09_shipped.md"
      vim.fn.mkdir(vim.fs.dirname(path), "p")
      local fh = assert(io.open(path, "wb"))
      fh:write(
        "---\ntitle: Shipped\nstatus: done\nkind: feature\ndone_in: lib.nvim@bbb2222\n"
          .. "commits: [lib.nvim@bbb2222]\nci: red\noutcome: seen\noutcome_reason: only chapter 1\n"
          .. "point: lib.nvim/lua-path#cc\ncreated: 2026-01-01\nupdated: 2026-01-09\n---\n\n"
          .. "## Akzeptanz\n\n- [x] it ships\n"
      )
      fh:close()
      return '{"params":{"id":"lib.nvim/shipped","finished":true}}'
    end,
  },
  {
    -- the open learning paths with their progress (capability `paths`): one with a tree of every state, a promoted
    -- point, a note and an image; one without a tree
    name = "paths",
    method = "paths",
    fresh = true,
    request = function(root)
      write_learning_paths(root)
      return '{"params":{}}'
    end,
  },
  {
    -- one learning path with its tree as a flat list (capability `path`): states, the derived state of a parent,
    -- progress per point, key, reason, arrow, link, image, note, and the problems of the tree
    name = "path",
    method = "path",
    fresh = true,
    request = function(root)
      write_learning_paths(root)
      return '{"params":{"id":"lib.nvim/lua-lernen"}}'
    end,
  },
  {
    -- the tree of an open task, the section `## Lernpunkte` of its file (capability `task_tree`): the points as
    -- `tasks.path` has them, the version of the file for `if_match`, a problem of the tree (a key used twice)
    name = "task-tree",
    method = "task_tree",
    fresh = true,
    request = function(root)
      write_task_with_tree(root)
      return '{"params":{"id":"lib.nvim/lernstoff"}}'
    end,
  },
  {
    -- a task without `## Lernpunkte`: no tree, no error (capability `task_tree`)
    name = "task-tree-none",
    method = "task_tree",
    fresh = true,
    request = function(root)
      write_task_with_tree(root)
      return '{"params":{"id":"lib.nvim/ohne-baum"}}'
    end,
  },
  {
    -- what learning paths build on (capability `requires`): each requirement with its gate, kind and whether it is
    -- met, the open hard ones it waits for, its stage, a waiting path whose line of the whole path stays open in its
    -- level, and with `include_done` the finished path a requirement names
    name = "paths-requires",
    method = "paths",
    fresh = true,
    request = function(root)
      write_requires(root)
      return '{"params":{"include_done":true}}'
    end,
  },
  {
    -- the learning paths of a project in its rollup (capability `project_paths`): a project with two, one without
    name = "snapshot-project-paths",
    method = "snapshot",
    fresh = true,
    request = function(root)
      write_project_paths(root)
      return '{"params":{}}'
    end,
  },
  {
    -- the learning paths of a plan, apart from its tasks (capability `path_plan`)
    name = "snapshot-path-plan",
    method = "snapshot",
    fresh = true,
    request = function(root)
      write_path_plan(root)
      return '{"params":{}}'
    end,
  },
  {
    -- the plan and the stage a learning path names (capability `path_plan`)
    name = "paths-path-plan",
    method = "paths",
    fresh = true,
    request = function(root)
      write_path_plan(root)
      return '{"params":{"include_done":true}}'
    end,
  },
  {
    -- an overview project (capability `project_includes`): what it includes, open, finished and unknown, and the sums
    name = "snapshot-project-includes",
    method = "snapshot",
    fresh = true,
    request = function(root)
      write_project_includes(root)
      return '{"params":{}}'
    end,
  },
  {
    -- a project that waits for another under the hard gate (capability `requires`), in the snapshot's projects
    name = "snapshot-requires",
    method = "snapshot",
    fresh = true,
    request = function(root)
      write_requires(root)
      return '{"params":{}}'
    end,
  },
  {
    -- the release a plan and a project are due for (capability `release`): a stage and an exact tag, one repository each
    name = "snapshot-release",
    method = "snapshot",
    fresh = true,
    request = function(root)
      local function put(path, text)
        vim.fn.mkdir(vim.fs.dirname(path), "p")
        local fh = assert(io.open(path, "wb"))
        fh:write(text)
        fh:close()
      end
      put(
        root .. "/lib.nvim/ROADMAP/plans/ship.md",
        "---\ntitle: Ship\nstatus: doing\nrelease: [tasks.nvim@minor, appkit@v0.4.0]\ncreated: 2026-01-01\n---\n\nGoal.\n"
      )
      put(
        root .. "/lib.nvim/ROADMAP/projects/big.md",
        "---\ntitle: Big\nstatus: doing\nrelease: [appkit@patch]\ncreated: 2026-01-01\n---\n\nGoal.\n"
      )
      return '{"params":{}}'
    end,
  },
  {
    -- where the release of a plan, a project and a finished plan stands (capability `release_state`); no checkout is
    -- there, so the finished one is `unchecked` and the open ones `open` with the exact tag as the suggestion
    name = "release-state",
    method = "release_state",
    fresh = true,
    request = function(root)
      local function put(path, text)
        vim.fn.mkdir(vim.fs.dirname(path), "p")
        local fh = assert(io.open(path, "wb"))
        fh:write(text)
        fh:close()
      end
      put(
        root .. "/lib.nvim/ROADMAP/plans/ship.md",
        "---\ntitle: Ship\nstatus: doing\nrelease: [tasks.nvim@minor, appkit@v0.4.0]\ncreated: 2026-01-01\n---\n\nGoal.\n"
      )
      put(
        root .. "/lib.nvim/Backlog/FEATURES/2026-12-01_shipped.md",
        "---\ntitle: Shipped\nstatus: done\nclosed_kind: plan\nrelease: [appkit@v0.3.0]\ncreated: 2026-01-01\nupdated: 2026-12-01\n---\n\nGoal.\n"
      )
      return '{"params":{}}'
    end,
  },
  {
    -- the plans a task or a plan plays into (capability `touches`): `touches` on the task and on the plan, `touched_by`
    -- derived on the plans they name (`open`: the open tasks that play in, each once)
    name = "snapshot-touches",
    method = "snapshot",
    fresh = true,
    request = function(root)
      write_touches(root)
      return '{"params":{}}'
    end,
  },
  {
    -- the plans the open tasks play into as a grouping: `multi`, written by `set` (capability `touches`)
    name = "groupings-touches",
    method = "groupings",
    fresh = true,
    request = function(root)
      write_touches(root)
      return '{"params":{}}'
    end,
  },
  {
    -- writing `touches` (capability `touches`): `set` on a task (a wikilink resolved), `plan_set` on a plan, and the
    -- refusals with `details.problems`: an id that is no plan, the task's own plan, the plan itself
    name = "result-touches",
    method = "ops",
    fresh = true,
    request = function(root)
      write_touches(root)
      return encode({
        client_op_id = "golden-touches",
        ops = {
          { op = "set", id = "lib.nvim/hub-door", patch = { touches = { "[[ship]]" } } },
          { op = "plan_set", id = "lib.nvim/ship", patch = { touches = { "lib.nvim/hub" } } },
          { op = "set", id = "lib.nvim/docs-page", patch = { touches = { "lib.nvim/nirgends" } } },
          { op = "set", id = "lib.nvim/docs-page", patch = { touches = { "lib.nvim/docs" } } },
          { op = "plan_set", id = "lib.nvim/hub", patch = { touches = { "lib.nvim/hub" } } },
        },
      })
    end,
  },
  {
    -- writing what paths and projects build on (capability `requires`): path_new with a requirement, a circle and
    -- an unknown id refused (`details.problems`), a held path and a held project refused (`details.waiting_on`)
    name = "result-requires",
    method = "ops",
    fresh = true,
    request = function(root)
      write_requires(root)
      return encode({
        client_op_id = "golden-requires",
        ops = {
          {
            op = "path_new",
            area = "lib.nvim",
            title = "Mikrocontroller",
            requires = { "lib.nvim/digital" },
            requires_gate = "soft",
          },
          { op = "path_set", id = "lib.nvim/hobby", patch = { requires = { "lib.nvim/digital" } } },
          {
            op = "path_set",
            id = "lib.nvim/hobby",
            patch = { requires = { "lib.nvim/nirgends" } },
          },
          { op = "path_close", id = "lib.nvim/digital" },
          { op = "project_close", id = "lib.nvim/digital-projekt" },
        },
      })
    end,
  },
  {
    -- the milestones with their progress (capability `milestones`): a plan counted by its tasks, a finished task, a
    -- passed `due` (overdue), one reached by hand (`close: manual`), one broken
    name = "milestones",
    method = "milestones",
    fresh = true,
    request = function(root)
      write_milestones(root)
      return '{"params":{}}'
    end,
  },
  {
    -- one milestone with its members (kind, state, what each counts), its history and its body (capability
    -- `milestone`)
    name = "milestone",
    method = "milestone",
    fresh = true,
    request = function(root)
      write_milestones(root)
      return '{"params":{"id":"lib.nvim/release-1"}}'
    end,
  },
  {
    -- writing milestones (capabilities `milestone_new`, `milestone_set`): one made over a finished task is reached
    -- at once (`milestones_reached`), one refused for a member that exists nowhere, a `status: done` by hand refused
    -- while a member is open (`details.holding`), a change with its inverse
    name = "result-milestone",
    method = "ops",
    fresh = true,
    request = function(root)
      write_milestones(root)
      return encode({
        client_op_id = "golden-milestone",
        ops = {
          {
            op = "milestone_new",
            area = "cascade.nvim",
            title = "Altlast",
            due = "2026-02-01",
            includes = { "lib.nvim/old-done" },
          },
          {
            op = "milestone_new",
            area = "cascade.nvim",
            title = "Nirgends",
            includes = { "lib.nvim/nowhere" },
          },
          { op = "milestone_set", id = "lib.nvim/release-1", patch = { status = "done" } },
          { op = "milestone_set", id = "lib.nvim/release-1", patch = { due = "2026-03-01" } },
          -- reached at once by op 1: kept open by hand only with close: manual (details.hint)
          { op = "milestone_set", id = "cascade.nvim/altlast", patch = { status = "doing" } },
        },
      })
    end,
  },
  {
    -- XP and levels of a path (capability `xp`): the XP of a promoted task win over the point's, seen counts half,
    -- dropped not at all, a leaf without XP gets a suggestion; the levels with the one reached, the next with the XP
    -- missing, the rewards not granted yet, and a threshold that does not rise
    name = "path-xp",
    method = "path",
    fresh = true,
    request = function(root)
      write_xp_path(root)
      return '{"params":{"id":"lib.nvim/rust-lernen"}}'
    end,
  },
  {
    -- the exercises of a path (capability `path_needs_result`): the leaf with a `Nachweis` and no `Ergebnis` carries
    -- `needs_result`, as in `learn_next`; the one whose result is written does not
    name = "path-exercises",
    method = "path",
    fresh = true,
    request = function(root)
      write_exercise_path(root)
      return '{"params":{"id":"lib.nvim/uebungen"}}'
    end,
  },
  {
    -- the next points of the running paths (capability `learn_next`): open, not blocked, not optional, on the
    -- workstation (a point for the private machine is left out), two per path; an idle path of a begun project after
    -- the running one; an idle path without a project and a parked one not at all
    name = "learn-next",
    method = "learn_next",
    fresh = true,
    request = function(root)
      G.write_learn_paths(root)
      -- exercises (capability `learn_next_needs_result`): one with a `Nachweis` and no `Ergebnis` needs a result, one
      -- whose result is written and one without a `Nachweis` do not
      write_exercise_path(root)
      return '{"params":{"machine":"workstation","n":2}}'
    end,
  },
  {
    -- the notes, links and images of the points of all paths (capability `learn_notes`): a point with a link and a
    -- note, one with an image and a note, and with `include_done` those of a finished path
    name = "learn-notes",
    method = "learn_notes",
    fresh = true,
    request = function(root)
      G.write_learn_paths(root)
      return '{"params":{"include_done":true}}'
    end,
  },
  {
    -- the competences of the vault (capability `competences`): stages, a target for both axes and one per axis, the
    -- paths that name it, the scale in German; a broken file with a stage out of range and an unknown field, its
    -- `?` read as not assessed
    name = "competences",
    method = "competences",
    fresh = true,
    request = function(root)
      G.write_learn_paths(root)
      return '{"params":{}}'
    end,
  },
  {
    -- the evidence of all paths (capability `learn_evidence`): a `Nachweis:` and an `Ergebnis:` point with the stage
    -- they prove, the competence of their path, and with `include_done` the evidence of a finished path, given
    name = "learn-evidence",
    method = "learn_evidence",
    fresh = true,
    request = function(root)
      G.write_learn_paths(root)
      -- what a path delivers as a whole, from its head
      local fh = assert(io.open(root .. "/lib.nvim/ROADMAP/paths/prozesse.md", "ab"))
      fh:write(table.concat({
        "",
        "## Ziel und Kompetenzstufe",
        "",
        "- **Ergebnis-Artefakt:** eine [Shell](https://example.org/shell) mit Jobs",
        "  und Signalen {for=p3}",
        "",
      }, "\n"))
      fh:close()
      return '{"params":{"include_done":true}}'
    end,
  },
  {
    -- the series of the learning figures (capability `learn_history`): no step before its first day, the first row of
    -- a path on that day is where it starts, a path that appears later counts from nothing; the streak, a level
    -- reached and a reward granted by date, a broken line named
    name = "learn-history",
    method = "learn_history",
    fresh = true,
    request = function(root)
      G.write_learn_paths(root)
      G.write_learn_series(root)
      return '{"params":{"since":"2026-01-01","until":"2026-01-06","step":"day"}}'
    end,
  },
  {
    -- the hours of a path (capability `path_hours`): planned as a span, done, open; the sessions of `## Zeitplan`
    -- with their hours, their result and their state; a leaf with hours below a session counts in the session only
    name = "path-hours",
    method = "path",
    fresh = true,
    request = function(root)
      G.write_learn_paths(root)
      return '{"params":{"id":"lib.nvim/prozesse"}}'
    end,
  },
  {
    -- every level of every path in one request (capability `paths_levels`): reached ones with the day the series
    -- saw them reached and their reward granted, open ones with the XP or the percent missing
    name = "paths-levels",
    method = "paths",
    fresh = true,
    request = function(root)
      write_xp_path(root)
      G.write_learn_paths(root)
      local dir = root .. "/_Telemetry/history"
      vim.fn.mkdir(dir, "p")
      local fh = assert(io.open(dir .. "/learn-2026-01.jsonl", "wb"))
      fh:write(require("tasks_nvim.learn_history").encode_row({
        day = "2026-01-04",
        path = "lib.nvim/rust-lernen",
        area = "lib.nvim",
        at = "2026-01-04T08:00:00Z",
        learned = 1,
        seen = 1,
        dropped = 1,
        open = 2,
        total = 5,
        xp = 50,
        done_h = 0,
        level = 1,
        reached = { "1", "4" },
        given = { "1" },
      }) .. "\n")
      fh:close()
      return '{"params":{"levels":true,"area":"lib.nvim"}}'
    end,
  },
  {
    -- the XP of a point and the reward of a level written (capabilities `xp`, `path_reward`), each with its inverse;
    -- a level without a reward and both xp and xp_clear refused; the levels written (`path_levels`) and a bad one refused
    name = "result-path-xp",
    method = "ops",
    fresh = true,
    request = function(root)
      write_xp_path(root)
      local P = "lib.nvim/rust-lernen"
      return encode({
        client_op_id = "golden-path-xp",
        ops = {
          { op = "node_set", id = P, point = "plain", xp = 15 },
          { op = "node_set", id = P, point = "book", xp_clear = true },
          { op = "path_reward", id = P, level = "2", given = true },
          { op = "path_reward", id = P, level = "4", given = true },
          { op = "node_set", id = P, point = "plain", xp = 5, xp_clear = true },
          -- the levels written as a whole (capability `path_levels`), with the levels they had as the inverse
          {
            op = "path_levels",
            id = P,
            levels = {
              list = {
                { threshold = 10, unit = "xp", name = "Start", reward = "Tee" },
                { threshold = 60, unit = "percent", badge = "assets/badges/star.svg" },
              },
              done = { reward = "Kino" },
            },
          },
          { op = "path_levels", id = P, levels = { list = { { threshold = 0, unit = "xp" } } } },
          -- the old section had falling thresholds (no inverse above); removing the clean one carries it
          { op = "path_levels", id = P, levels = { list = {} } },
        },
      })
    end,
  },
  {
    -- the XP of two points and the rewards of two levels in one write (capability `path_xp`), then the way back; a point
    -- that is not there refuses the whole
    name = "result-path-xp-many",
    method = "ops",
    fresh = true,
    request = function(root)
      write_xp_path(root)
      local P = "lib.nvim/rust-lernen"
      return encode({
        client_op_id = "golden-path-xp-many",
        ops = {
          {
            op = "path_levels",
            id = P,
            levels = { list = { { threshold = 10, unit = "xp" } }, done = {} },
          },
          {
            op = "path_xp",
            id = P,
            points = { plain = 15, book = 30 },
            rewards = { ["1"] = "Tee", done = "Kino" },
          },
          { op = "path_xp", id = P, points = { plain = 5, nowhere = 5 } },
          { op = "path_xp", id = P },
        },
      })
    end,
  },
  {
    -- the questions of the self checks one by one (capability `learn_questions`): one missed and due, one known and
    -- later, one never answered; the answer the author wrote below a question
    name = "learn-questions",
    method = "learn_questions",
    fresh = true,
    request = function(root)
      G.write_questions(root)
      return '{"params":{"all":true}}'
    end,
  },
  {
    -- an answer written down (capability `learn_questions`): the day the question comes again; an unknown key refused
    name = "result-question-answer",
    method = "ops",
    fresh = true,
    request = function(root)
      G.write_questions(root)
      local key = require("tasks_nvim.selfcheck").key
      local P = "lib.nvim/fragen"
      return encode({
        client_op_id = "golden-question-answer",
        ops = {
          { op = "question_answer", id = P, key = key("Was ist ein Agent?"), known = true },
          { op = "question_answer", id = P, key = key("Gibt es nicht?"), known = true },
          { op = "question_answer", id = P, key = key("Wozu ein Lock?") },
        },
      })
    end,
  },
  {
    -- questions added to a path (capability `path_questions`), a heading among them made plain text, then taken out by
    -- text; both ways at once refused
    name = "result-path-questions",
    method = "ops",
    fresh = true,
    request = function(root)
      write_xp_path(root)
      local P = "lib.nvim/rust-lernen"
      return encode({
        client_op_id = "golden-path-questions",
        ops = {
          { op = "path_questions", id = P, add = { "Was ist ein Borrow?", "## Was ist `move`?" } },
          { op = "path_questions", id = P, add = { "Was ist ein Borrow?" } },
          { op = "path_questions", id = P, remove = { "Was ist `move`?" } },
          { op = "path_questions", id = P, add = { "a?" }, remove = { "b?" } },
        },
      })
    end,
  },
  {
    -- the meetings of a window (capability `meetings`): one with time, address, tasks, notifications and a folder,
    -- one all day, one broken (still listed with its problems), one without a date (counted in `undated`)
    name = "meetings",
    method = "meetings",
    fresh = true,
    request = function(root)
      G.write_meetings(root)
      return '{"params":{"since":"2026-01-01","until":"2026-03-31"}}'
    end,
  },
  {
    -- a line of the quick capture read into a proposal (capability `meeting_parse`): a weekday, a time span, a service
    -- word beside an address, a task, a notification and a word that looks like one but is none
    name = "meeting-parse",
    method = "meeting_parse",
    request = '{"params":{"text":"Mo 14:00-15:00 Sync mit Rick @teams https://teams.microsoft.com/l/x #lib.nvim/alpha !-15m !soon"}}',
  },
  {
    -- no day in the line: today, and `assumed` says so; a place with a blank
    name = "meeting-parse-assumed",
    method = "meeting_parse",
    request = '{"params":{"text":"Workshop 9:30 90m @Raum_3.14"}}',
  },
  {
    -- the contacts of the vault by name (capability `contacts`): one with every field and a folder, one plain, one
    -- broken (still listed with its problem, which names no value)
    name = "contacts",
    method = "contacts",
    fresh = true,
    request = function(root)
      G.write_contacts(root)
      return '{"params":{"area":"lib.nvim"}}'
    end,
  },
  {
    -- the calendar entries of a window (capability `time_entries`): by day, the day-long first, with the sums per day
    -- and type and over the window; an imported entry changed by hand is `edited`; a day with a broken line keeps the
    -- entries it could read and names the line in `problems`
    name = "time-entries",
    method = "time_entries",
    fresh = true,
    request = function(root)
      G.write_time(root)
      return '{"params":{"since":"2026-01-01","until":"2026-01-31"}}'
    end,
  },
  {
    -- a vault with types of its own (capability `time_custom_types`): `types`, `time_types` and `time_categories` list
    -- them after the built-in ones (`custom`), the hidden type says so, the wrong entry of the file is not there, and the
    -- hour two types of the work time share counts once
    name = "time-custom-types",
    method = "time_entries",
    fresh = true,
    request = function(root)
      G.write_time_types(root)
      return '{"params":{"since":"2026-01-05","until":"2026-01-05"}}'
    end,
  },
  {
    -- the figures of the same day (capability `time_custom_types`): the own type of the work time is in `work`, the own
    -- category has a row of its own
    name = "time-custom-stats",
    method = "time_stats",
    fresh = true,
    request = function(root)
      G.write_time_types(root)
      return '{"params":{"since":"2026-01-05","until":"2026-01-05"}}'
    end,
  },
  {
    -- the types and categories alone, to change them (capability `time_type_list`): the version of the file and what it
    -- says itself (`own`)
    name = "time-types",
    method = "time_type_list",
    fresh = true,
    request = function(root)
      G.write_time_types(root, true)
      return "{}"
    end,
  },
  {
    -- a file with an entry that is left out (capability `time_type_list`): the entry is named, there is no `own`
    name = "time-types-notes",
    method = "time_type_list",
    fresh = true,
    request = function(root)
      G.write_time_types(root)
      return "{}"
    end,
  },
  {
    -- the private study time of a window (capability `time_study`): the document names its calendar and so do the ids, no
    -- type counts as work time or lowers the target, there are no gaps, and the work time of the same day is not in it;
    -- the entries name a learning path and a point of it (capability `time_path`)
    name = "time-study",
    method = "time_entries",
    fresh = true,
    request = function(root)
      G.write_study(root)
      return '{"params":{"since":"2026-01-01","until":"2026-01-31","calendar":"study"}}'
    end,
  },
  {
    -- the time per learning path (capability `time_by_path`): work and study apart and as a sum, the minutes in both at
    -- once in `overlap`, a point that is gone and a path that does not exist kept as `missing`, the time without a
    -- point last
    name = "time-by-path",
    method = "time_by_path",
    fresh = true,
    request = function(root)
      G.write_time_by_path(root)
      return '{"params":{"since":"2026-01-01","until":"2026-01-31"}}'
    end,
  },
  {
    -- the figures of the calendar entries of a window (capability `time_stats`): every day, ISO week (the first one cut
    -- to the window), month and year with the sums by type, the day-long absence named on its day and counted as a day,
    -- the tags with the untagged row last, the weekdays and the quarter hours; the broken line is named in `problems`
    name = "time-stats",
    method = "time_stats",
    fresh = true,
    request = function(root)
      G.write_time(root)
      return '{"params":{"since":"2026-01-04","until":"2026-01-07"}}'
    end,
  },
  {
    -- the calendar entries of a window written as an iCalendar file (capability `time_export_ics`): UTC times from the
    -- zone of the day, the open entry left out, the broken line named
    name = "time-export-ics",
    method = "time_export_ics",
    fresh = true,
    request = function(root)
      G.write_time(root)
      -- the secret mixed into the UIDs, fixed here so that the answer is the same on every run
      vim.fn.mkdir(root .. "/.git", "p")
      vim.fn.writefile({ "0123456789abcdef0123456789abcdef" }, root .. "/.git/tasks-ics-salt", "b")
      return '{"params":{"from":"2026-01-04","to":"2026-01-07"}}'
    end,
  },
  {
    -- the meetings of a window as a calendar of their own (capability `time_export_calendars`): one with a zone, one over
    -- two days, a broken one named and left out
    name = "time-export-ics-meetings",
    method = "time_export_ics",
    fresh = true,
    request = function(root)
      G.write_meetings(root)
      vim.fn.mkdir(root .. "/.git", "p")
      vim.fn.writefile({ "0123456789abcdef0123456789abcdef" }, root .. "/.git/tasks-ics-salt", "b")
      return '{"params":{"from":"2026-01-01","to":"2026-01-31","calendar":"meetings","titles":"busy"}}'
    end,
  },
  {
    -- the open tasks with a date (capability `time_export_calendars`): the due day as a whole day, the reminder with an
    -- hour as a short event
    name = "time-export-ics-tasks",
    method = "time_export_ics",
    fresh = true,
    request = function(root)
      local fh = assert(io.open(root .. "/lib.nvim/ROADMAP/tasks/hand-in.md", "wb"))
      fh:write(
        "---\ntitle: Hand it in\nstatus: open\ndue: 2026-01-20\nremind: 2026-01-19\n"
          .. 'remind_at: "09:00"\ncreated: 2026-01-01\n---\n\nText.\n'
      )
      fh:close()
      vim.fn.mkdir(root .. "/.git", "p")
      vim.fn.writefile({ "0123456789abcdef0123456789abcdef" }, root .. "/.git/tasks-ics-salt", "b")
      return '{"params":{"from":"2026-01-01","to":"2026-01-31","calendar":"tasks","tz":"Europe/Vienna"}}'
    end,
  },
  {
    -- another program's calendar read for an overlay (capability `time_read_ics`): a series with an excepted day and an
    -- event over midnight in a window, nothing written
    name = "time-ics",
    method = "time_read_ics",
    fresh = true,
    request = function()
      local text = table.concat({
        "BEGIN:VCALENDAR",
        "VERSION:2.0",
        "BEGIN:VEVENT",
        "UID:standup",
        "DTSTART:20260105T090000",
        "DTEND:20260105T091500",
        "RRULE:FREQ=WEEKLY;COUNT=4",
        "EXDATE:20260112T090000",
        "SUMMARY:Standup",
        "CATEGORIES:work,team",
        "END:VEVENT",
        "BEGIN:VEVENT",
        "UID:night",
        "DTSTART:20260107T230000",
        "DTEND:20260108T003000",
        "SUMMARY:Night shift",
        "END:VEVENT",
        "BEGIN:VEVENT",
        "UID:broken",
        "SUMMARY:No start",
        "END:VEVENT",
        "END:VCALENDAR",
      }, "\r\n")
      return vim.json.encode({
        params = { text = text, from = "2026-01-01", to = "2026-01-31" },
      })
    end,
  },
  {
    -- open calendar entries (capability `time_open_entries`): the one begun today counts up to now (`G.time`), the sums
    -- that hold it say `open`; the one of a day gone by counts nothing and keeps `open`
    name = "time-open-entries",
    method = "time_entries",
    fresh = true,
    request = function(root)
      G.write_time_open(root)
      return '{"params":{"since":"2026-01-01","until":"2026-01-02"}}'
    end,
  },
  {
    -- the figures with an open entry of today (capability `time_open_entries`): its minutes up to now count, the
    -- document, its day, week, month, year and type rows say `open`, and its quarter hours run up to now
    name = "time-open-stats",
    method = "time_stats",
    fresh = true,
    request = function(root)
      G.write_time_open(root)
      return '{"params":{"since":"2026-01-01","until":"2026-01-02"}}'
    end,
  },
  {
    -- entries with an open beginning (capability `time_open_start`): each stands at its end and counts nothing, the
    -- sums that hold one say `open_start`, and nothing before such an end is a gap
    name = "time-open-start",
    method = "time_entries",
    fresh = true,
    request = function(root)
      G.write_time_open_start(root)
      return '{"params":{"since":"2026-01-01","until":"2026-01-02"}}'
    end,
  },
  {
    -- the figures with open beginnings (capability `time_open_start`): no minutes, `open_start` on every row that holds
    -- one, their ends in `first`/`last` of the day, no beginning in the quarter hours
    name = "time-open-start-stats",
    method = "time_stats",
    fresh = true,
    request = function(root)
      G.write_time_open_start(root)
      return '{"params":{"since":"2026-01-01","until":"2026-01-02"}}'
    end,
  },
  {
    -- the checklists of the vault by title, with their counts (capability `checklists`); a folder without its list.md is
    -- a list named by its slug
    name = "checklists",
    method = "checklists",
    fresh = true,
    request = function(root)
      G.write_checklists(root)
      return '{"params":{}}'
    end,
  },
  {
    -- one checklist, newest first (capability `checklists`): an entry with an attachment (folder form), an open one with
    -- a text and tags, a ticked one; an entry written by hand without a title is named by its heading and sorts last;
    -- the tags of the whole list with their counts
    name = "checklist",
    method = "checklist",
    fresh = true,
    request = function(root)
      G.write_checklists(root)
      return '{"params":{"id":"_list-einkauf"}}'
    end,
  },
  {
    -- the filter: open entries with the tag `laden` that hold the word "LAKTOSE" (case folded), made from 2026-01-10
    name = "checklist-filter",
    method = "checklist",
    fresh = true,
    request = function(root)
      G.write_checklists(root)
      return '{"params":{"id":"_list-einkauf","since":"2026-01-10","tag":"laden","q":"LAKTOSE","state":"open"}}'
    end,
  },
  {
    -- the list's own order (capability `entry_order`): the entries without a rank on top, newest first, then the ranked
    -- ones by rank (the older entry with the lower rank first), each with its `rank`
    name = "checklist-order",
    method = "checklist",
    fresh = true,
    request = function(root)
      G.write_checklist_order(root)
      return '{"params":{"id":"_list-reihenfolge"}}'
    end,
  },
  {
    -- a favorite (capability `entry_favorite`): pinned on top of the list before the entries without a rank, with
    -- `favorite: true`; the others carry no such field
    name = "checklist-favorite",
    method = "checklist",
    fresh = true,
    request = function(root)
      G.write_checklist_favorite(root)
      return '{"params":{"id":"_list-reihenfolge"}}'
    end,
  },
  {
    -- a list as a tree (capability `entry_nest`): each child right below its parent with `parent` and `depth`, one
    -- whose parent is gone at the top
    name = "checklist-nest",
    method = "checklist",
    fresh = true,
    request = function(root)
      G.write_checklist_nest(root)
      return '{"params":{"id":"_list-reihenfolge"}}'
    end,
  },
  {
    -- the contacts of an area as one CSV text (capability `contacts_export`): the valid ones by id, a phone that starts
    -- with + guarded by a leading ' against a spreadsheet formula, the broken one left out
    name = "contacts-export",
    method = "contacts_export",
    fresh = true,
    request = function(root)
      G.write_contacts(root)
      return '{"params":{"format":"csv","area":"lib.nvim","delimiter":";"}}'
    end,
  },
  {
    -- the recordings of a task with their chapters (capability `chapters`): one with chapters, one whose file holds a
    -- cue nobody can read, one without a file
    name = "chapters",
    method = "chapters",
    fresh = true,
    request = function(root)
      write_recordings(root)
      return '{"params":{"id":"lib.nvim/lesson"}}'
    end,
  },
  {
    -- writing chapters (capability `chapters`): a file made, a second write without the version refused, a recording
    -- that is not there
    name = "result-chapters",
    method = "ops",
    fresh = true,
    request = function(root)
      write_recordings(root)
      local id, asset = "lib.nvim/lesson", "assets/videos/three.mp4"
      return encode({
        client_op_id = "golden-chapters",
        ops = {
          {
            op = "chapters_set",
            id = id,
            asset = asset,
            chapters = {
              list = {
                { start_ms = 0, title = "Start & Ziel" },
                { start_ms = 61500, title = "Kapitel <2>" },
              },
            },
          },
          { op = "chapters_set", id = id, asset = asset, chapters = { list = {} } },
          {
            op = "chapters_set",
            id = id,
            asset = "assets/videos/none.mp4",
            chapters = { list = { { start_ms = 0, title = "x" } } },
          },
        },
      })
    end,
  },
  {
    -- one contact with its text and its notes (capability `contacts`)
    name = "contact",
    method = "contact",
    fresh = true,
    request = function(root)
      G.write_contacts(root)
      return '{"params":{"id":"lib.nvim/rick-beispiel"}}'
    end,
  },
  {
    -- the decisions of an area (capability `decisions`): an open one and one answered differently, with effects
    name = "decisions",
    method = "decisions",
    fresh = true,
    request = function(root)
      G.write_decisions(root)
      return '{"params":{"area":"lib.nvim"}}'
    end,
  },
  {
    -- the reports and reference works of an area (capability `reports`): newest first, one without the form all the
    -- same (its title from the file name), the files of its folder of data
    name = "reports",
    method = "reports",
    fresh = true,
    request = function(root)
      G.write_reports(root)
      return '{"params":{"area":"lib.nvim"}}'
    end,
  },
  {
    -- one report with its text and the references that lead somewhere (capability `reports`): a typo, a file that is
    -- gone, a link out of the vault, a web address and a mail address are not in the table
    name = "report",
    method = "report",
    fresh = true,
    request = function(root)
      G.write_reports(root)
      return '{"params":{"id":"lib.nvim/2026-01-10_golden-report"}}'
    end,
  },
  {
    -- who names a report (capability `report_named_by`): the newer report by its id
    name = "report-named-by",
    method = "report_named_by",
    fresh = true,
    request = function(root)
      G.write_reports(root)
      return '{"params":{"id":"lib.nvim/2026-01-05_older"}}'
    end,
  },
  {
    -- the finished tasks that name it too, when asked for (capability `report_named_by_finished`)
    name = "report-named-by-finished",
    method = "report_named_by",
    fresh = true,
    request = function(root)
      G.write_reports(root)
      local dir = root .. "/lib.nvim/Backlog/TASKS"
      vim.fn.mkdir(dir, "p")
      local fh = assert(io.open(dir .. "/2026-01-07_looked-at-it.md", "wb"))
      fh:write(table.concat({
        "---",
        "title: Looked at it",
        "status: done",
        "created: 2026-01-06",
        "updated: 2026-01-07",
        "---",
        "",
        "Followed lib.nvim/2026-01-05_older.",
        "",
      }, "\n"))
      fh:close()
      return '{"params":{"id":"lib.nvim/2026-01-05_older","finished":true}}'
    end,
  },
  {
    -- a report that names rules, with a rules-vault (capability `rule`): the rule found once is a reference with its
    -- ruleset; a typo and an id of two rulesets are text
    name = "report-rules",
    method = "report",
    fresh = true,
    request = function(root)
      G.write_rules(root)
      return '{"params":{"id":"lib.nvim/2026-01-11_golden-rules"}}'
    end,
    rules_vault = function(root)
      return vim.fs.dirname(root) .. "/golden-rules-vault"
    end,
  },
  {
    -- one rule of the rules-vault by its id (capability `rule`): the entry with its title (the heading without its id)
    -- and severity, and the text
    name = "rule",
    method = "rule",
    fresh = true,
    request = function(root)
      G.write_rules(root)
      return '{"params":{"id":"ABC-12"}}'
    end,
    rules_vault = function(root)
      return vim.fs.dirname(root) .. "/golden-rules-vault"
    end,
  },
  {
    -- the places in code of a task (capability `code_places`): found, a function the map does not know, a node it does
    -- not know, a repo without a map (GitHub from commit-links.json), the root of a repo; the repos are the case's own
    name = "code-places",
    method = "code_places",
    fresh = true,
    request = function(root)
      G.write_code(root)
      return '{"params":{"id":"lib.nvim/golden-code"}}'
    end,
    repo_bases = function(root)
      return { vim.fs.dirname(root) .. "/golden-repos" }
    end,
  },
  {
    -- the participants of a meeting resolved to contacts: by link, by address (case folded), none
    -- (capability `participant_contacts`)
    name = "meeting-participants",
    method = "meeting",
    fresh = true,
    request = function(root)
      G.write_participants(root)
      return '{"params":{"id":"lib.nvim/standup"}}'
    end,
  },
  {
    -- the history of a contact: the meetings whose participants resolve to it, the latest first
    -- (capability `participant_contacts`)
    name = "contact-history",
    method = "contact",
    fresh = true,
    request = function(root)
      G.write_participants(root)
      return '{"params":{"id":"lib.nvim/rick-beispiel"}}'
    end,
  },
  {
    -- one meeting with its body and the sections the engine reads (capability `meeting`)
    name = "meeting",
    method = "meeting",
    fresh = true,
    request = function(root)
      G.write_meetings(root)
      return '{"params":{"id":"lib.nvim/sync"}}'
    end,
  },
  {
    -- a meeting of a call with its files (capability `meeting_call_files`): the recording a file below
    -- `assets/videos/`, the transcript one below `assets/transcripts/`, and the recap as text without its comment
    name = "meeting-call-files",
    method = "meeting",
    fresh = true,
    request = function(root)
      local dir = root .. "/lib.nvim/MEETINGS/call"
      local function write(path, text)
        vim.fn.mkdir(vim.fs.dirname(path), "p")
        local fh = assert(io.open(path, "wb"))
        fh:write(text)
        fh:close()
      end
      write(
        dir .. "/call.md",
        table.concat({
          "---",
          'title: "Call with Rick"',
          "status: done",
          "date: 2026-01-14",
          'time: "10:00"',
          "duration: 30m",
          "online: https://zoom.us/j/123",
          "recording: assets/videos/call.mp4",
          "transcript: assets/transcripts/call.vtt",
          "created: 2026-01-02",
          "---",
          "",
          "## Zusammenfassung",
          "<!-- from the recap of the call -->",
          "Alpha ships in March.",
          "Rick writes the notes.",
          "",
          "## Protokoll",
          "- 10:05 Start",
          "",
        }, "\n")
      )
      write(dir .. "/assets/videos/call.mp4", "mp4")
      write(dir .. "/assets/transcripts/call.vtt", "WEBVTT\n\n00:00.000 --> 00:02.000\nHello\n")
      return '{"params":{"id":"lib.nvim/call"}}'
    end,
  },
  {
    -- a series in a window (capability `meeting_series`): its occurrences computed (`virtual`), one with a file in place
    -- of its day (moved a day), the excepted day and the days after `repeat_until` left out
    name = "meetings-series",
    method = "meetings",
    fresh = true,
    request = function(root)
      G.write_series(root)
      return '{"params":{"since":"2026-01-01","until":"2026-02-28"}}'
    end,
  },
  {
    -- an occurrence of a series without a file, read by its id (`<slug of the series>-<day>`)
    name = "meeting-occurrence",
    method = "meeting",
    fresh = true,
    request = function(root)
      G.write_series(root)
      return '{"params":{"id":"lib.nvim/one-on-one-2026-01-26"}}'
    end,
  },
  {
    -- a task entry with the meetings that name it (`meetings`, the earliest first)
    name = "task-with-meetings",
    method = "task",
    fresh = true,
    request = function(root)
      G.write_meetings(root)
      return '{"params":{"id":"lib.nvim/alpha"}}'
    end,
  },
  {
    -- the answer of a review job taken apart (capability `agent_answer`): its section and the follow-up it proposes
    name = "agent-answer-review",
    method = "agent_answer",
    request = vim.json.encode({
      params = {
        kind = "review-done",
        id = "lib.nvim/alpha",
        output = "Checked.\n\n<!-- review:begin -->\n## Prüfung\n\n- [x] it is done — erfüllt: a.lua:1\n"
          .. "- [ ] documented — offen\n\n### Folgetask (Vorschlag)\n\n- title: Document it\n"
          .. "- summary: The README names it.\n<!-- review:end -->\n",
      },
    }),
  },
  {
    -- the text of the meeting files with the place of a transcript (capability `meeting_bodies`), a page of them
    name = "meeting-bodies",
    method = "meeting_bodies",
    fresh = true,
    request = function(root)
      G.write_meetings(root)
      local dir = root .. "/lib.nvim/MEETINGS/call"
      vim.fn.mkdir(dir .. "/assets/transcripts", "p")
      local fh = assert(io.open(dir .. "/call.md", "wb"))
      fh:write(
        "---\ntitle: The call\nstatus: done\ndate: 2026-01-12\ntranscript: assets/transcripts/call.vtt\n---\n\n## Ergebnis\n\nWe ship it.\n"
      )
      fh:close()
      return '{"params":{"limit":2}}'
    end,
  },
  { name = "bodies-page", method = "bodies", request = '{"params":{"limit":3,"offset":1}}' },
  {
    name = "estimate",
    method = "estimate",
    request = '{"params":{"ids":["lib.nvim/alpha","lib.nvim/beta","lib.nvim/gamma"],"assume":[{"id":"lib.nvim/alpha","effort":"M","value":4}]}}',
  },
  -- the open plans side by side: the plan of the fixture with a finished member, its pace over the last weeks
  { name = "plancompare", method = "plan_compare" },
  -- how a plan grew (capability `plan_history`): from the commits, and from `created` where the vault has no repository
  {
    name = "planhistory",
    method = "plan_history",
    fresh = true,
    request = function(root)
      plan_history_of(root)
      return '{"params":{"id":"lib.nvim/grown"}}'
    end,
  },
  {
    name = "planhistory-created",
    method = "plan_history",
    request = '{"params":{"id":"lib.nvim/the-plan"}}',
  },
  { name = "planfor", method = "plan_for", request = '{"params":{"id":"cascade.nvim/iota"}}' },
  { name = "check", method = "check", request = '{"params":{"area":"lib.nvim"}}' },
  { name = "next", method = "next", request = '{"params":{"n":3}}' },
  {
    name = "next-not-category",
    method = "next",
    request = '{"params":{"n":3,"not_category":["learning"]}}',
  },
  { name = "areas", method = "areas" },
  { name = "waits", method = "waits" },
  {
    name = "find",
    method = "find",
    request = '{"params":{"refs":["docs/shared.md","lib.nvim@abc1234","testing-finding:0123456789abcdef"]}}',
  },
  {
    name = "find-code",
    method = "find",
    request = '{"params":{"code":["cascade.nvim:lua","lib.nvim:lua/x.lua"]}}',
  },
  {
    name = "intent-would-create",
    method = "intent",
    request = '{"params":{"intent":{"schema":"wkd-intent/1","action":"tasks.new","mode":"form","source":{"app":"testing","finding":"0123456789abcdef"},"finding":{"schema":"testing-finding/1","fp":"0123456789abcdef","class":"public","area":"lib.nvim","title":"parse_spec: an empty line ends the list","excerpt":"expected 2 items, got 1","repro":"scripts/test.sh --file parse_spec","where":{"file":"TESTS/parse_spec.lua","line":12}},"target":null}}}',
  },
  { name = "list-waits-for", method = "list", request = '{"params":{"waits_for":["mac"]}}' },
  {
    -- capability `list_query`: an effort bound downwards and the sums by area of every matching task
    name = "list-groups",
    method = "list",
    request = '{"params":{"effort":">=S","group_by":"area","limit":2}}',
  },
  { name = "links", method = "links" },
  { name = "finished", method = "finished", request = '{"params":{"limit":3}}' },
  {
    -- capability `finished_window`: since/until on the day a task was made
    name = "finished-created-window",
    method = "finished",
    request = '{"params":{"window":"created","since":"2025-01-01","limit":3}}',
  },
  {
    -- capability `finished_window_dates`: since/until on another day of the frontmatter (here: remind)
    name = "finished-remind-window",
    method = "finished",
    request = '{"params":{"window":"remind","since":"2025-01-01","limit":3}}',
  },
  {
    name = "finished-plan",
    method = "finished",
    request = '{"params":{"plan":"lib.nvim/the-plan"}}',
  },
  {
    name = "finished-window",
    method = "finished",
    request = '{"params":{"since":"2025-12-31","until":"2026-01-01"}}',
  },
  -- the finished tasks by the CI state of their commits (capability `finished_ci`): the shipped bug says green
  {
    name = "finished-ci",
    method = "finished",
    request = '{"params":{"ci":["green","red"]}}',
  },
  -- the series of the figures: a window around the rows of the fixture (a day before the first row, a carried day,
  -- a line that is no row), and the same by week for one area
  {
    name = "history",
    method = "history",
    request = '{"params":{"since":"2025-12-29","until":"2026-01-02"}}',
  },
  {
    name = "history-weeks",
    method = "history",
    request = '{"params":{"area":"lib.nvim","since":"2025-12-22","until":"2026-01-04","resolution":"week"}}',
  },
  -- what was reached on a day (capability `history_events`)
  {
    name = "history-events",
    method = "history",
    fresh = true,
    request = function(root)
      local function put(rel, lines)
        local path = root .. "/" .. rel
        vim.fn.mkdir(vim.fs.dirname(path), "p")
        local fh = assert(io.open(path, "wb"))
        fh:write("---\n" .. table.concat(lines, "\n") .. "\n---\n\nText.\n")
        fh:close()
      end
      local function done(day, slug, extra)
        put(
          "lib.nvim/Backlog/TASKS/" .. day .. "_" .. slug .. ".md",
          vim.list_extend({ "title: " .. slug, "status: done", "created: 2026-01-01" }, extra)
        )
      end
      done("2026-03-02", "stage-a", { "plan: lib.nvim/reach", "phase: first" })
      done("2026-03-03", "stage-b", { "plan: lib.nvim/reach", "phase: first" })
      done("2026-03-05", "reach", { "closed_kind: plan", "project: lib.nvim/goal" })
      done("2026-03-06", "goal", { "closed_kind: project" })
      return '{"params":{"since":"2026-03-01","until":"2026-03-07"}}'
    end,
  },
  -- the figures by field (capability `history_dimensions`): a day whose rows are not all new has none, the day after has all
  {
    name = "history-dimensions",
    method = "history",
    request = '{"params":{"since":"2026-02-01","until":"2026-02-04"}}',
  },
  -- what happened per day and per week (capability `activity`): made, finished, balance, effort and lead time over the
  -- turn of the year of the fixture; the shipped feature was made after it was finished (a lead time that is missing)
  {
    name = "activity",
    method = "activity",
    request = '{"params":{"since":"2025-12-29","until":"2026-01-02"}}',
  },
  {
    name = "activity-weeks",
    method = "activity",
    request = '{"params":{"since":"2025-12-24","until":"2026-01-06","by":"week"}}',
  },
  -- with a history (`history_of`): what a session made and finished by id, and the commits per day
  {
    name = "activity-sessions",
    method = "activity",
    fresh = true,
    request = function(root)
      history_of(root)
      return '{"params":{"since":"2026-01-10","until":"2026-01-12","by":"session"}}'
    end,
  },
  {
    name = "activity-commits",
    method = "activity",
    fresh = true,
    request = function(root)
      history_of(root)
      return '{"params":{"since":"2026-01-10","until":"2026-01-12","commits":true}}'
    end,
  },
  -- where tasks were worked on and finished (capability `machines`): one of two machines, one known only by its finish,
  -- one that names none; a claim that runs on a pool machine; then the same narrowed to one machine
  {
    name = "machines",
    method = "machines",
    fresh = true,
    request = function(root)
      machines_of(root)
      return '{"params":{"since":"2026-01-01","until":"2026-01-31"}}'
    end,
  },
  {
    name = "finished-machine",
    method = "finished",
    fresh = true,
    request = function(root)
      machines_of(root)
      return '{"params":{"machine":["ALPHA-PC"]}}'
    end,
  },
  {
    name = "activity-machine",
    method = "activity",
    fresh = true,
    request = function(root)
      machines_of(root)
      return '{"params":{"since":"2026-01-09","until":"2026-01-10","machine":["alpha-pc"]}}'
    end,
  },
  -- the recommended model family (capability `task_model`): an open task that names one, listed by the filter, and a
  -- finished one
  {
    name = "list-model",
    method = "list",
    fresh = true,
    request = function(root)
      local fh = assert(io.open(root .. "/lib.nvim/ROADMAP/tasks/modelled.md", "wb"))
      fh:write(
        "---\ntitle: Modelled\nstatus: open\nmodel: Opus\ncreated: 2026-01-01\nupdated: 2026-01-01\n---\n\nText.\n"
      )
      fh:close()
      return '{"params":{"model":["opus"]}}'
    end,
  },
  -- a ready task for another model is left out and counted
  {
    name = "next-model",
    method = "next",
    fresh = true,
    request = function(root)
      local fh = assert(io.open(root .. "/lib.nvim/ROADMAP/tasks/modelled.md", "wb"))
      fh:write(
        "---\ntitle: Modelled\nstatus: open\nmodel: Opus\ncreated: 2026-01-01\nupdated: 2026-01-01\n---\n\nText.\n"
      )
      fh:close()
      return '{"params":{"n":1,"model":"sonnet"}}'
    end,
  },
  -- what suits a machine of the user's file (capability `next_machine`), every other open task with its reason
  {
    name = "next-machine",
    method = "next",
    fresh = true,
    machines_file = '{"version":1,"public_areas":["lib.nvim"],"private_areas":["gone.nvim"],"machines":['
      .. '{"id":"box1","label":"Box","role":"private","systems":["linux"]}]}',
    request = function(root)
      local fh = assert(io.open(root .. "/lib.nvim/ROADMAP/tasks/for-windows.md", "wb"))
      fh:write(
        "---\ntitle: For Windows\nstatus: open\nactor: cdx\ntags: [needs-windows]\ncreated: 2026-01-01\nupdated: 2026-01-01\n---\n\nText.\n"
      )
      fh:close()
      return '{"params":{"n":1,"machine":"box1","why":true}}'
    end,
  },
  {
    name = "finished-model",
    method = "finished",
    fresh = true,
    request = function(root)
      local dir = root .. "/lib.nvim/Backlog/TASKS"
      vim.fn.mkdir(dir, "p")
      local fh = assert(io.open(dir .. "/2026-01-10_modelled.md", "wb"))
      fh:write("---\ntitle: Modelled\nstatus: done\nmodel: sonnet\ncreated: 2026-01-08\n---\n")
      fh:close()
      return '{"params":{"since":"2026-01-10","until":"2026-01-10"}}'
    end,
  },
  { name = "error-unsupported-schema", method = "list", request = '{"schema":2}' },
  { name = "error-unknown-parameter", method = "list", request = '{"params":{"colour":"red"}}' },
  { name = "donepreview", method = "done_preview", request = '{"params":{"id":"lib.nvim/delta"}}' },
  {
    -- routines that wait for the task (`repeat_after`, capability `done_preview_routines`): the preview names them, the
    -- one that has started already (it has a due date) and the one waiting for another task not
    name = "donepreview-starts-routines",
    method = "done_preview",
    fresh = true,
    request = function(root)
      local function routine(slug, head)
        local fh = assert(io.open(root .. "/lib.nvim/ROADMAP/tasks/" .. slug .. ".md", "wb"))
        fh:write(
          "---\ntitle: "
            .. slug
            .. "\nstatus: open\nrepeat: 1w,4w,12w\n"
            .. head
            .. "created: 2026-01-01\nupdated: 2026-01-01\n---\n\nAgain.\n"
        )
        fh:close()
      end
      routine("delta-review", "repeat_after: lib.nvim/delta\n")
      routine("delta-recap", "repeat_after: lib.nvim/delta\n")
      routine("delta-started", "repeat_after: lib.nvim/delta\ndue: 2026-01-08\n")
      routine("alpha-review", "repeat_after: lib.nvim/alpha\n")
      return '{"params":{"id":"lib.nvim/delta"}}'
    end,
  },
  {
    -- a ladder (capability `repeat_steps`): the open round carries `repeat` as a ladder, its `repeat_step` and what
    -- the routine started after; the preview of its last round says that the finish ends the routine
    name = "donepreview-ladder-last",
    method = "done_preview",
    fresh = true,
    request = function(root)
      local path = root .. "/lib.nvim/ROADMAP/tasks/review-2026-03-02.md"
      vim.fn.mkdir(vim.fs.dirname(path), "p")
      local fh = assert(io.open(path, "wb"))
      fh:write(
        "---\ntitle: Review\nstatus: open\nrepeat: 1w,4w,12w\nrepeat_step: 3\n"
          .. "repeat_after: lib.nvim/alpha\ndue: 2026-03-02\ncreated: 2026-01-01\nupdated: 2026-01-01\n---\n\nAgain.\n"
      )
      fh:close()
      return '{"params":{"id":"lib.nvim/review-2026-03-02"}}'
    end,
  },
  {
    -- the same ladder as a task entry (capability `repeat_steps`)
    name = "task-ladder",
    method = "task",
    fresh = true,
    request = function(root)
      local path = root .. "/lib.nvim/ROADMAP/tasks/review-2026-03-02.md"
      vim.fn.mkdir(vim.fs.dirname(path), "p")
      local fh = assert(io.open(path, "wb"))
      fh:write(
        "---\ntitle: Review\nstatus: open\nrepeat: 1w,4w,12w\nrepeat_step: 2\n"
          .. "repeat_after: lib.nvim/alpha#lua\ndue: 2026-03-02\ncreated: 2026-01-01\nupdated: 2026-01-01\n---\n\nAgain.\n"
      )
      fh:close()
      return '{"params":{"id":"lib.nvim/review-2026-03-02"}}'
    end,
  },
  {
    -- a finish that starts a routine waiting for it (`repeat_after`, capability `repeat_steps`): `routines_started`
    -- names it with its first due date, `changed_ids` carries it
    name = "result-routine-started",
    method = "ops",
    fresh = true,
    request = function(root)
      local mutate = require("tasks_nvim.mutate")
      local path = root .. "/lib.nvim/ROADMAP/tasks/delta-review.md"
      local fh = assert(io.open(path, "wb"))
      fh:write(
        "---\ntitle: Delta review\nstatus: open\nrepeat: 1w,4w,12w\nrepeat_after: lib.nvim/delta\n"
          .. "created: 2026-01-01\nupdated: 2026-01-01\n---\n\nAfter delta.\n"
      )
      fh:close()
      return encode({
        client_op_id = "golden-routine-started",
        ops = {
          {
            op = "done",
            id = "lib.nvim/delta",
            confirm = mutate.confirm_token("lib.nvim/delta", etag(root, "lib.nvim/delta")),
          },
        },
      })
    end,
  },
  {
    -- every operation as a dry run: nothing is written, the answer says what would happen
    name = "result-dry-run",
    method = "ops",
    request = function(root)
      return encode({
        client_op_id = "golden-dry",
        dry_run = true,
        ops = {
          {
            op = "set",
            id = "cascade.nvim/eta",
            patch = { summary = "Golden summary", tags = { "golden" } },
            if_match = etag(root, "cascade.nvim/eta"),
          },
          { op = "new", area = "cascade.nvim", title = "Golden new task", fields = { prio = 2 } },
          { op = "reorder", id = "lib.nvim/alpha-twin", before = "lib.nvim/alpha" },
          { op = "done", id = "lib.nvim/delta" },
          { op = "answer", id = "lib.nvim/alpha", question = "q1", option = 1 },
          { op = "move_area", id = "lib.nvim/alpha", to_area = "cascade.nvim" },
          {
            op = "plan_new",
            area = "lib.nvim",
            title = "Golden plan",
            phases = { "design", "build" },
          },
          { op = "history_record" },
        },
      })
    end,
  },
  {
    -- `new` with its relations: made with after, plan and phase; each relation that is wrong refused, nothing written
    name = "result-new-relations",
    method = "ops",
    fresh = true,
    request = function()
      local function new(title, fields)
        return { op = "new", area = "cascade.nvim", title = title, fields = fields }
      end
      return encode({
        client_op_id = "golden-new-relations",
        ops = {
          new(
            "Golden related task",
            { after = { "lib.nvim/alpha" }, plan = "lib.nvim/the-plan", phase = "test" }
          ),
          new("Golden dangling after", { after = { "lib.nvim/nowhere" } }),
          new("Golden unknown plan", { plan = "lib.nvim/no-plan" }),
          new("Golden unknown phase", { plan = "lib.nvim/the-plan", phase = "deploy" }),
          -- a phase that is no kebab-case word: the details name the character and a word that would do
          new("Golden umlaut phase", { phase = "einführung" }),
        },
      })
    end,
  },
  {
    -- projects through the door: made, a stage changed (with its inverse), refused changes, a gate, a task of the
    -- project itself, and a close that something holds open
    name = "result-projects",
    method = "ops",
    fresh = true,
    request = function()
      return encode({
        client_op_id = "golden-projects",
        ops = {
          {
            op = "project_new",
            area = "lib.nvim",
            title = "Golden project",
            phases = { "first", "second" },
            links = { "https://example.org/golden" },
          },
          {
            op = "plan_set",
            id = "lib.nvim/the-plan",
            patch = { phase = "second" },
          },
          { op = "plan_set", id = "lib.nvim/the-plan", patch = { phase = "nope" } },
          {
            op = "project_new",
            area = "lib.nvim",
            title = "Golden umlaut project",
            phases = { "testen", "einführung" },
          },
          { op = "project_set", id = "lib.nvim/the-project", patch = { gate = "hard" } },
          { op = "plan_close", id = "lib.nvim/the-plan" },
          {
            op = "new",
            area = "cascade.nvim",
            title = "Golden project task",
            fields = { project = "lib.nvim/the-project", phase = "second" },
          },
        },
      })
    end,
  },
  {
    -- `add_steps` for real: appended below the last step of a plan, a section made for a task without one, a step that
    -- is a list line refused (nothing written)
    name = "result-add-steps",
    method = "ops",
    fresh = true,
    request = function(root)
      return encode({
        client_op_id = "golden-add-steps",
        ops = {
          {
            op = "add_steps",
            id = "lib.nvim/alpha",
            steps = { "fourth -- Akzeptanz 1", "fifth" },
            if_match = etag(root, "lib.nvim/alpha"),
          },
          { op = "add_steps", id = "lib.nvim/beta", steps = "only step" },
          { op = "add_steps", id = "lib.nvim/gamma", steps = { "- [ ] a list line" } },
        },
      })
    end,
  },
  {
    -- `set_section` for real: a section added at the end (no inverse), then replaced (its inverse sets the old text)
    name = "result-set-section",
    method = "ops",
    fresh = true,
    request = function()
      return encode({
        client_op_id = "golden-set-section",
        ops = {
          {
            op = "set_section",
            id = "lib.nvim/alpha",
            heading = "## Prüfung",
            text = "- [x] first",
          },
          {
            op = "set_section",
            id = "lib.nvim/alpha",
            heading = "## Prüfung",
            text = "- [x] second",
          },
        },
      })
    end,
  },
  {
    -- meetings for real: made, a capture of each kind that has a section, a participant present, a follow-up made a
    -- task, closed with a result; a capture without text refused
    name = "result-meetings",
    method = "ops",
    fresh = true,
    request = function()
      local id = "lib.nvim/sync-2026-10-20"
      return encode({
        client_op_id = "golden-meetings",
        ops = {
          {
            op = "meeting_new",
            area = "lib.nvim",
            title = "Sync",
            fields = { date = "2026-10-20", time = "14:00", duration = "45m" },
            body = "## Teilnehmer\n\n- [ ] Rick (Organisator)",
          },
          {
            op = "meeting_capture",
            id = id,
            entry = { kind = "task", text = "Lizenz klären", at = "14:05" },
          },
          {
            op = "meeting_capture",
            id = id,
            entry = { kind = "decision", text = "Start Dezember", at = "14:06" },
          },
          { op = "meeting_capture", id = id, entry = { kind = "text", at = "14:07" } },
          { op = "meeting_attend", id = id, n = 1 },
          { op = "meeting_followups", id = id },
          { op = "meeting_close", id = id, result = "Vereinbart." },
        },
      })
    end,
  },
  {
    -- an outside appointment taken over (capability `meeting_source`): made once, the second time refused with the
    -- meeting that holds it, in a dry run too
    name = "result-meeting-source",
    method = "ops",
    fresh = true,
    request = function()
      local op = {
        op = "meeting_new",
        area = "lib.nvim",
        title = "Jour fixe",
        fields = { date = "2026-10-21", source = "h-0123456789abcdef01234567:2026-10-21" },
      }
      return encode({ client_op_id = "golden-meeting-source", ops = { op, op } })
    end,
  },
  {
    -- checklists for real (capability `checklists`): a list made and renamed (the inverses delete and put back), an
    -- entry made with `#tags` in its line (the inverse deletes), changed (the inverse puts back), deleted (the inverse
    -- makes it again), made a task of an area with its attachment (the entry is gone), a stale version a conflict, an
    -- id of no entry not found, a list that holds entries not deleted
    name = "result-checklists",
    method = "ops",
    fresh = true,
    request = function(root)
      G.write_checklists(root)
      return encode({
        client_op_id = "golden-checklists",
        ops = {
          {
            op = "checklist_new",
            title = "Support Fälle",
            fields = { created = "2026-01-12T06:00:00Z" },
          },
          { op = "checklist_set", id = "_list-support-faelle", title = "Support" },
          {
            op = "entry_add",
            list = "_list-support-faelle",
            title = "Ticket #sap anlegen #Hiva",
            fields = { created = "2026-01-12T07:00:00Z" },
          },
          {
            op = "entry_set",
            id = "_list-support-faelle/20260112-070000-ticket-anlegen",
            done = true,
            tags = { "sap" },
            body = "Mit Log.",
          },
          {
            op = "entry_set",
            id = "_list-einkauf/20260110-090000-milch-kaufen",
            done = true,
            if_match = "sha256:0000000000000000",
          },
          { op = "entry_delete", id = "_list-einkauf/20260109-080000-anrufen" },
          { op = "entry_promote", id = "_list-einkauf/20260111-100000-skizze", area = "lib.nvim" },
          { op = "entry_delete", id = "_list-einkauf/20990101-000000-nichts" },
          { op = "checklist_delete", id = "_list-einkauf" },
        },
      })
    end,
  },
  {
    -- `task_delete` (capability `task_delete`): refused without a version, on a stale one and for no open task; on the
    -- version the vault holds the task goes, without an inverse
    name = "result-task-delete",
    method = "ops",
    fresh = true,
    request = function(root)
      return encode({
        client_op_id = "golden-task-delete",
        ops = {
          { op = "task_delete", id = "lib.nvim/gamma" },
          { op = "task_delete", id = "lib.nvim/gamma", if_match = "sha256:0000000000000000" },
          { op = "task_delete", id = "lib.nvim/nope", if_match = "sha256:0000000000000000" },
          { op = "task_delete", id = "lib.nvim/gamma", if_match = etag(root, "lib.nvim/gamma") },
        },
      })
    end,
  },
  {
    -- entries moved in the list's own order (capability `entry_order`): a ranked entry to the top of the ranked part (a
    -- rank below the first), the newest unranked one between two ranks (the middle of the gap), each with the inverse
    -- that moves it back; both `before` and `after`, a move onto itself and a stale version refused
    name = "result-entry-move",
    method = "ops",
    fresh = true,
    request = function(root)
      G.write_checklist_order(root)
      return encode({
        client_op_id = "golden-entry-move",
        ops = {
          {
            op = "entry_move",
            id = "_list-reihenfolge/20260118-080000-danach",
            before = "_list-reihenfolge/20260101-080000-zuerst",
          },
          {
            op = "entry_move",
            id = "_list-reihenfolge/20260120-080000-neu",
            after = "_list-reihenfolge/20260118-080000-danach",
          },
          {
            op = "entry_move",
            id = "_list-reihenfolge/20260115-080000-auch-neu",
            before = "_list-reihenfolge/20260101-080000-zuerst",
            after = "_list-reihenfolge/20260118-080000-danach",
          },
          {
            op = "entry_move",
            id = "_list-reihenfolge/20260115-080000-auch-neu",
            before = "_list-reihenfolge/20260115-080000-auch-neu",
          },
          {
            op = "entry_move",
            id = "_list-reihenfolge/20260115-080000-auch-neu",
            after = "_list-reihenfolge/20260101-080000-zuerst",
            if_match = "sha256:0000000000000000",
          },
        },
      })
    end,
  },
  {
    -- favorites (capability `entry_favorite`) and moving an entry into another list (capability `entry_relist`): an
    -- entry pinned (the inverse unpins), a move across the favorites refused, the favorite unpinned (the inverse pins),
    -- an entry with a rank moved into the other list (the inverse moves it back with its rank), the same list refused
    name = "result-entry-nest",
    method = "ops",
    fresh = true,
    request = function(root)
      G.write_checklist_nest(root)
      return encode({
        client_op_id = "golden-entry-nest",
        ops = {
          -- out to the top (by "" ), in under another entry (by its id), and a loop refused
          { op = "entry_set", id = "_list-reihenfolge/20260115-080000-auch-neu", parent = "" },
          {
            op = "entry_set",
            id = "_list-reihenfolge/20260110-080000-waise",
            parent = "_list-reihenfolge/20260118-080000-danach",
          },
          {
            op = "entry_set",
            id = "_list-reihenfolge/20260115-080000-auch-neu",
            parent = "_list-reihenfolge/20260120-080000-neu",
          },
        },
      })
    end,
  },
  {
    -- what an entry does with the entries below it (capability `entry_children`): a point of a text made an entry
    -- nested under it (the inverse puts it back), an entry put back into its parent's text as a point (the inverse makes
    -- it again), a promote of an entry with children refused without `children`, then taken into the task as points
    name = "result-entry-children",
    method = "ops",
    fresh = true,
    request = function(root)
      G.write_checklist_nest(root)
      return encode({
        client_op_id = "golden-entry-children",
        ops = {
          {
            op = "entry_set",
            id = "_list-reihenfolge/20260101-080000-zuerst",
            body = "Vorher.\n\n- [ ] Brot\n- [x] Milch #laden\n  fettarm",
          },
          {
            op = "entry_from_item",
            id = "_list-reihenfolge/20260101-080000-zuerst",
            item = 2,
            created = "2026-01-21T08:00:00Z",
          },
          { op = "entry_to_item", id = "_list-reihenfolge/20260120-080000-neu" },
          {
            op = "entry_promote",
            id = "_list-reihenfolge/20260101-080000-zuerst",
            area = "lib.nvim",
          },
          {
            op = "entry_promote",
            id = "_list-reihenfolge/20260101-080000-zuerst",
            area = "lib.nvim",
            children = "take",
          },
        },
      })
    end,
  },
  {
    name = "result-entry-favorite",
    method = "ops",
    fresh = true,
    request = function(root)
      G.write_checklist_favorite(root)
      return encode({
        client_op_id = "golden-entry-favorite",
        ops = {
          { op = "entry_set", id = "_list-reihenfolge/20260120-080000-neu", favorite = true },
          {
            op = "entry_move",
            id = "_list-reihenfolge/20260115-080000-auch-neu",
            before = "_list-reihenfolge/20260118-080000-danach",
          },
          { op = "entry_set", id = "_list-reihenfolge/20260118-080000-danach", favorite = false },
          {
            op = "entry_relist",
            id = "_list-reihenfolge/20260101-080000-zuerst",
            list = "_list-ablage",
          },
          {
            op = "entry_relist",
            id = "_list-reihenfolge/20260115-080000-auch-neu",
            list = "_list-reihenfolge",
          },
        },
      })
    end,
  },
  {
    -- contacts for real: made (the inverse deletes), changed (the inverse puts back), deleted (the inverse makes it
    -- again), a mail address that is none refused without naming it, a stale version a conflict
    name = "result-contacts",
    method = "ops",
    fresh = true,
    request = function()
      return encode({
        client_op_id = "golden-contacts",
        ops = {
          {
            op = "contact_new",
            area = "lib.nvim",
            name = "Anna Muster",
            fields = { org = "Muster AG", emails = { "anna@example.org" }, tags = { "kunde" } },
          },
          {
            op = "contact_set",
            id = "lib.nvim/anna-muster",
            patch = { role = "Sales", phones = { "+43 1 2345678" } },
          },
          {
            op = "contact_new",
            area = "lib.nvim",
            name = "Zed",
            fields = { emails = { "zed@@" } },
          },
          {
            op = "contact_set",
            id = "lib.nvim/anna-muster",
            patch = { role = "Boss" },
            if_match = "sha256:0000000000000000",
          },
          { op = "contact_delete", id = "lib.nvim/anna-muster" },
        },
      })
    end,
  },
  {
    -- a vCard text imported as a dry run (capability `contacts_import`): one card would be made, one is a duplicate of
    -- the contact that holds its mail (named by id, never overwritten), one without a name is refused, an address that
    -- is none is named without its value
    name = "result-contacts-import",
    method = "ops",
    fresh = true,
    request = function(root)
      G.write_contacts(root)
      local card = table.concat({
        "BEGIN:VCARD",
        "VERSION:4.0",
        "FN:Neu Person",
        "EMAIL:neu@example.org",
        "EMAIL:kaputt@@",
        "END:VCARD",
        "BEGIN:VCARD",
        "VERSION:4.0",
        "FN:Anna Zwei",
        "EMAIL:ANNA@example.org",
        "END:VCARD",
        "BEGIN:VCARD",
        "VERSION:4.0",
        "EMAIL:noname@example.org",
        "END:VCARD",
        "",
      }, "\r\n")
      return encode({
        client_op_id = "golden-contacts-import",
        dry_run = true,
        ops = { { op = "contacts_import", area = "lib.nvim", text = card, as = "vcf" } },
      })
    end,
  },
  {
    -- a learning path from the text of a draft (capability `path_from_draft`): a sound draft with a marked point as a dry
    -- run (the path and the task it would make, nothing written), the same for real, and a draft with findings (an
    -- answer with the line and code of each, nothing written)
    name = "result-path-from-draft",
    method = "ops",
    fresh = true,
    request = function()
      local function draft(title, last)
        return table.concat({
          "---",
          "title: " .. title,
          "areas: [lib.nvim]",
          "---",
          "",
          "## Lernpunkte",
          "",
          "- [ ] Grundlagen {#grundlagen}",
          last,
          "",
        }, "\n")
      end
      local marked = draft("Lua lernen", "  - [ ] Tabellen {xp=5} {#tabellen} {promote effort=S}")
      return encode({
        client_op_id = "golden-path-from-draft",
        ops = {
          { op = "path_from_draft", area = "lib.nvim", text = marked },
          { op = "path_from_draft", area = "lib.nvim", text = marked, slug = "lua-zwei" },
          {
            op = "path_from_draft",
            area = "lib.nvim",
            text = draft("Kaputt", "  - [ ] Pfeil ins Leere → lib.nvim/gibt-es-nicht"),
          },
        },
      })
    end,
  },
  {
    name = "result-path-from-draft-dry",
    method = "ops",
    fresh = true,
    request = function()
      local text = table.concat({
        "---",
        "title: Lua lernen",
        "---",
        "",
        "## Lernpunkte",
        "",
        "- [ ] Grundlagen {#grundlagen}",
        "",
      }, "\n")
      return encode({
        client_op_id = "golden-path-from-draft-dry",
        dry_run = true,
        ops = { { op = "path_from_draft", area = "lib.nvim", text = text } },
      })
    end,
  },
  {
    -- an import of `time-blocks/1` (capability `time_ops`): an entry changed by hand stays (a conflict), one gone from the
    -- source goes, a new day is made, a day with a broken line is refused; then an entry added by hand and one
    -- changed, with their inverses
    name = "result-time-import",
    method = "ops",
    fresh = true,
    request = function(root)
      G.write_time(root)
      return encode({
        client_op_id = "golden-time-import",
        ops = {
          {
            op = "time_import",
            area = "lib.nvim",
            doc = {
              schema = "time-blocks/1",
              source = "demo",
              tz = "Europe/Vienna",
              entries = {
                {
                  date = "2026-01-05",
                  start = "09:00",
                  ["end"] = "10:30",
                  type = "work",
                  title = "Case 100001",
                  tags = { "sap-100001" },
                  key = "pc1:1",
                  certainty = "measured",
                },
                {
                  date = "2026-01-06",
                  start = "09:00",
                  ["end"] = "10:00",
                  type = "work",
                  key = "pc1:3",
                },
                {
                  date = "2026-01-07",
                  start = "13:00",
                  ["end"] = "14:00",
                  type = "work",
                  key = "pc1:4",
                },
              },
            },
          },
          {
            op = "time_add",
            area = "lib.nvim",
            date = "2026-01-08",
            entry = { all_day = true, type = "absence", reason = "sick", title = "Ill" },
          },
          { op = "time_set", id = "lib.nvim/2026-01-05#1", patch = { title = "Train, late" } },
        },
      })
    end,
  },
  {
    -- entries with a type word and an attribute the engine does not know: the way back of a removal and of a change of
    -- the type names both (capability `time_restore`)
    name = "result-time-restore",
    method = "ops",
    fresh = true,
    request = function(root)
      vim.fn.mkdir(root .. "/lib.nvim/TIME", "p")
      local fh = assert(io.open(root .. "/lib.nvim/TIME/2026-01-05.md", "wb"))
      fh:write(table.concat({
        "---",
        "date: 2026-01-05",
        "---",
        "",
        "- 08:00-09:00 study_time: Read {colour=red}",
        "- 09:00-10:00 study_time: Write",
        "",
      }, "\n"))
      fh:close()
      return encode({
        client_op_id = "golden-time-restore",
        ops = {
          { op = "time_remove", id = "lib.nvim/2026-01-05#1" },
          { op = "time_set", id = "lib.nvim/2026-01-05#1", patch = { type = "work" } },
        },
      })
    end,
  },
  {
    -- types of the vault (capability `time_types_edit`): one made (its way back is a removal), one that has an entry
    -- counting otherwise afterwards (`affected`), the same one refused as it is used, one changed on an old version
    name = "result-time-types",
    method = "ops",
    fresh = true,
    request = function(root)
      G.write_time_types(root, true)
      local function version()
        return require("tasks_nvim.fsio").etag(
          assert(require("tasks_nvim.fsio").read(root .. "/time-types.json"))
        )
      end
      return encode({
        client_op_id = "golden-time-types",
        ops = {
          {
            op = "time_type_remove",
            id = "club",
            if_match = version(),
          },
          {
            op = "time_category_set",
            id = "volunteering",
            patch = { counts_as = "work", colour = vim.NIL },
            if_match = version(),
          },
          {
            op = "time_type_set",
            id = "choir",
            patch = { label = { de = "Chor", en = "Choir" }, category = "volunteering" },
            if_match = version(),
          },
        },
      })
    end,
  },
  {
    -- time spent on learning points: one without a key gets one (the path file changes too), one that has a key keeps
    -- it, a position the path does not have is refused and nothing is written
    name = "result-time-point",
    method = "ops",
    fresh = true,
    request = function(root)
      vim.fn.mkdir(root .. "/lib.nvim/ROADMAP/paths", "p")
      local fh = assert(io.open(root .. "/lib.nvim/ROADMAP/paths/rust.md", "wb"))
      fh:write(table.concat({
        "---",
        "title: Rust",
        "status: doing",
        "areas: [lib.nvim]",
        "---",
        "",
        "## Lernpunkte",
        "",
        "- [ ] Ownership {#ownership}",
        "- [ ] Traits and generics",
        "",
      }, "\n"))
      fh:close()
      local function add(from, to, point)
        return {
          op = "time_add",
          calendar = "study",
          area = "lib.nvim",
          date = "2026-01-05",
          entry = { start = from, ["end"] = to, type = "training", path = "lib.nvim/rust" },
          point = point,
        }
      end
      return encode({
        client_op_id = "golden-time-point",
        ops = {
          add("19:00", "20:00", "#2"),
          add("20:00", "21:00", "ownership"),
          add("21:00", "22:00", "#9"),
        },
      })
    end,
  },
  {
    -- log lines: an open entry begun, the next line ends it and opens the next one, a time that is taken is refused
    name = "result-time-log",
    method = "ops",
    fresh = true,
    request = function()
      local function line(text)
        return { op = "time_log", area = "lib.nvim", date = G.today, text = text }
      end
      return encode({
        client_op_id = "golden-time-log",
        ops = { line("09:00 Review beginnen #sap-1"), line("10:07 Pause"), line("10:00 Test") },
      })
    end,
  },
  {
    -- an iCalendar text is refused (another program's calendar is an overlay, never vault data): `invalid_argument`
    -- with `details.problem` `ics_overlay_only`, and nothing is written
    name = "result-time-import-ics",
    method = "ops",
    fresh = true,
    request = function()
      local text = table.concat({
        "BEGIN:VCALENDAR",
        "VERSION:2.0",
        "PRODID:-//golden//EN",
        "BEGIN:VEVENT",
        "UID:golden-1@example.invalid",
        "DTSTART:20260105T090000Z",
        "DTEND:20260105T103000Z",
        "SUMMARY:Review",
        "END:VEVENT",
        "END:VCALENDAR",
        "",
      }, "\r\n")
      return encode({
        client_op_id = "golden-time-import-ics",
        ops = {
          { op = "time_import", area = "lib.nvim", ics = text, source = "outlook" },
        },
      })
    end,
  },
  {
    -- the first entry into an occurrence of a series makes its file (`created`); a cancellation is an entry too; a
    -- change that changes nothing leaves it computed
    name = "result-meeting-series",
    method = "ops",
    fresh = true,
    request = function(root)
      G.write_series(root)
      return encode({
        client_op_id = "golden-meeting-series",
        ops = {
          {
            op = "meeting_capture",
            id = "lib.nvim/one-on-one-2026-01-05",
            entry = { kind = "decision", text = "Ship it", at = "10:10" },
          },
          {
            op = "meeting_set",
            id = "lib.nvim/one-on-one-2026-01-26",
            patch = { status = "cancelled" },
          },
          {
            op = "meeting_set",
            id = "lib.nvim/one-on-one-2026-02-02",
            patch = { status = "planned" },
          },
        },
      })
    end,
  },
  {
    -- saved views for real: made, replaced on the version read, replaced on a stale one, deleted, a view that is not there
    name = "result-views",
    method = "ops",
    fresh = true,
    request = function(root)
      local views = require("tasks_nvim.views")
      local function view_etag(id)
        local area, slug = id:match("^([^/]+)/(.+)$")
        return require("tasks_nvim.fsio").etag(
          assert(require("tasks_nvim.fsio").read(views.path(root, area, slug)))
        )
      end
      return encode({
        client_op_id = "golden-views",
        ops = {
          {
            op = "view_save",
            area = "cascade.nvim",
            view = {
              title = "Golden view",
              display = "list",
              group_by = "kind",
              -- `no_tags` (capability `view_no_tags`): a tag in both lists is allowed, the exclusion wins
              select = {
                actors = { "me" },
                tags = { "golden", "ui" },
                no_tags = { "needs-live-test", "ui" },
              },
            },
          },
          {
            op = "view_save",
            area = "cascade.nvim",
            -- rows by the plans the tasks play into (capability `touches`)
            view = {
              title = "Golden touches",
              display = "matrix",
              group_by = "status",
              group_by2 = "touches",
            },
          },
          {
            op = "view_save",
            id = "lib.nvim/by-status",
            view = {
              title = "Columns by status",
              display = "columns",
              group_by = "status",
              collapsed = { "parked" },
            },
            if_match = view_etag("lib.nvim/by-status"),
          },
          {
            op = "view_save",
            id = "lib.nvim/by-status",
            view = { title = "Stale", display = "list", group_by = "status" },
            if_match = "sha256:0000000000000000",
          },
          {
            op = "view_delete",
            id = "lib.nvim/prio-by-actor",
            if_match = view_etag("lib.nvim/prio-by-actor"),
          },
          { op = "view_delete", id = "lib.nvim/not-there", if_match = "sha256:0000000000000000" },
        },
      })
    end,
  },
  {
    -- the same kinds of operations for real, on a vault of their own, with the failures a client has to handle
    name = "result-run",
    method = "ops",
    fresh = true,
    request = function(root)
      local mutate = require("tasks_nvim.mutate")
      return encode({
        client_op_id = "golden-run",
        ops = {
          {
            op = "set",
            id = "cascade.nvim/eta",
            patch = { summary = "Golden summary", tags = { "golden" } },
            if_match = etag(root, "cascade.nvim/eta"),
          },
          {
            op = "set",
            id = "lib.nvim/gamma",
            patch = { prio = 1 },
            if_match = "sha256:0000000000000000",
          },
          { op = "new", area = "cascade.nvim", title = "Golden new task", fields = { prio = 2 } },
          { op = "reorder", id = "lib.nvim/alpha-twin", before = "lib.nvim/alpha" },
          {
            op = "done",
            id = "lib.nvim/delta",
            confirm = mutate.confirm_token("lib.nvim/delta", etag(root, "lib.nvim/delta")),
          },
          { op = "set", id = "lib.nvim/alpha", patch = { blocked_by = { "lib.nvim/beta" } } },
          { op = "move_area", id = "lib.nvim/alpha", to_area = "cascade.nvim" },
        },
      })
    end,
  },
}

---The variables besides `TASKS_*` the engine reads that name this machine's setup or session.
G.MACHINE_VARS = { NVIM_CONFIG_DIR = true, CLAUDE_CODE_SESSION_ID = true, RULES_VAULT = true }

---Run `fn` with the clock and the engine info fixed, then put them back.
---@generic T
---@param fn fun(): T
---@return T
function G.fixed(fn)
  local contract = require("tasks_nvim.contract")
  local clock, engine = contract.clock, contract.engine_info
  -- The named lists of this machine are not part of a golden: no state file, none of the configuration.
  local lists, config = require("tasks_nvim.lists"), require("tasks_nvim.config")
  local lists_path, lists_cfg = lists.path(), config.get().lists or {}
  lists.set_path(vim.fn.tempname() .. "/none/lists.json")
  config.merge({ lists = {} })
  -- Nor the variables that point the engine at this machine's data or setup (`$TASKS_MARKER_DOCS` names documents
  -- of the real vault, and a note about one put a path of this machine into result-run.json): every `TASKS_*`
  -- and the few others the engine reads are gone while a golden is made, and back afterwards.
  local env = {}
  for name, value in pairs(vim.fn.environ()) do
    local upper = name:upper()
    if upper:match("^TASKS_") or G.MACHINE_VARS[upper] then
      env[name] = value
      vim.env[name] = nil
    end
  end
  contract.clock = function()
    return "2026-01-01T00:00:00Z"
  end
  contract.engine_info = function()
    return { version = "0.1.0-test", git = "0000000", nvim = "0.0.0" }
  end
  local ok, res = pcall(fn)
  for name, value in pairs(env) do
    vim.env[name] = value
  end
  contract.clock, contract.engine_info = clock, engine
  lists.set_path(lists_path)
  config.merge({ lists = lists_cfg })
  if not ok then
    error(res, 0)
  end
  return res
end

---The readable canonical text of one case.
---@param root string
---@param case { method: string, request: string|(fun(root: string): string)|nil, fresh: boolean|nil, machines_file: string|nil, rules_vault: (fun(root: string): string)|nil, repo_bases: (fun(root: string): string[])|nil, config_lists: table|nil }
---@param build? fun(): string  # Makes a vault of its own, for a case that writes.
---@return string
function G.render(root, case, build)
  if case.fresh then
    assert(build, "the case " .. tostring(case.method) .. " writes: it needs a vault of its own")
    root = build()
  end
  local request = case.request
  if type(request) == "function" then
    request = request(root)
  end
  -- a rules-vault of the case's own, by the setting (`fixed` empties `$RULES_VAULT` and puts the setting back after)
  local rules = case.rules_vault and case.rules_vault(root) or nil
  -- the folders of repos of the case's own (the setting `staleness.repo_bases`; never `$REPOS_DIR` of this machine)
  local bases = case.repo_bases and case.repo_bases(root) or nil
  local config = require("tasks_nvim.config")
  local staleness_cfg = vim.deepcopy(config.get().staleness or {})
  return G.fixed(function()
    -- the user's file about their machines, of the case's own (never the one of this machine)
    local machines_file = case.machines_file and vim.fn.tempname() or nil
    if machines_file then
      local fh = assert(io.open(machines_file, "wb"))
      fh:write(case.machines_file)
      fh:close()
      vim.env.TASKS_MACHINES_FILE = machines_file
    end
    if case.config_lists then
      config.merge({ lists = case.config_lists })
    end
    if rules then
      config.merge({ lists = {}, reports = { rules_vault = rules } })
    end
    if bases then
      config.merge({ lists = {}, staleness = { repo_bases = bases } })
    end
    local text = require("tasks_nvim.api").call(case.method, request, {
      root = root,
      indent = 2,
      today = G.today,
      time = G.time,
      repos_dir = root .. "/no-checkouts",
    })
    if machines_file then
      vim.env.TASKS_MACHINES_FILE = nil
      os.remove(machines_file)
    end
    if bases then
      config.merge({ lists = {}, staleness = { repo_bases = staleness_cfg.repo_bases or {} } })
    end
    return text .. "\n"
  end)
end

---@param name string
---@return { name: string, method: string, request: string|nil }
function G.case(name)
  for _, c in ipairs(G.cases) do
    if c.name == name then
      return c
    end
  end
  error("no golden case " .. name)
end

return G
