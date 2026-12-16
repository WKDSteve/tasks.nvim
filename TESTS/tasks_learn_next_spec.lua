-- TESTS/tasks_learn_next_spec.lua -- the next points of the running learning paths (`learn.next_points`,
-- `tasks.learn_next`, `tasks learn next`): open, not blocked, not optional, on the machine, in document order, `n` of
-- them; which paths run (doing; idle only with a begun project; never parked or waiting); their order; the refusals.
-- The document itself is the golden `learn-next`.
-- @scans-data: the folders it lists are the fixture vault in the temp folder

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local here = vim.fs.dirname(debug.getinfo(1, "S").source:sub(2))
  local F = dofile(here .. "/fixture.lua")
  local G = dofile(here .. "/contract_golden.lua")
  local api = require("tasks_nvim.api")
  local cli = require("tasks_nvim.cli")
  local learn = require("tasks_nvim.learn")
  local lernbaum = require("tasks_nvim.lernbaum")

  -- ── pure: which points come next ───────────────────────────────────────────
  local tree = lernbaum.parse(table.concat({
    "## Lernpunkte",
    "",
    "- [ ] Stufe 1 {#s1}",
    "  - [x] Gelernt",
    "  - [!] Blockiert",
    "  - [~] Angeschaut – Grund: kurz",
    "  - [ ] Erst {#a}",
    "  - [?] Unbekannte Marke {#u}",
    "  - [ ] Nur privat {machine=private} {#p}",
    "  - [ ] Optional {optional}",
    "    - [ ] Darunter",
    "- [ ] Blatt als Stufe {#leaf}",
    "",
  }, "\n"))
  local function keys(points)
    return vim.tbl_map(function(n)
      return n.key or ("#" .. n.index)
    end, points)
  end
  eq(keys(learn.next_points(tree, { n = 10 })), { "a", "u", "p", "leaf" })
  eq(
    keys(learn.next_points(tree, { n = 10, machine = "workstation" })),
    { "a", "u", "leaf" },
    "a point for another machine is left out"
  )
  eq(keys(learn.next_points(tree)), { "a", "u", "p" }, "three by default")
  eq(keys(learn.next_points(tree, { n = 1 })), { "a" })
  eq(learn.stage_of(tree.by_key.a).key, "s1")
  eq(learn.stage_of(tree.by_key.leaf).key, "leaf", "a root is its own stage")
  eq(learn.next_points(lernbaum.parse("")), {})

  -- ── the document ──────────────────────────────────────────────────────────
  local root = F.vault(H)
  G.write_learn_paths(root)
  local function call(params)
    local text = api.call("learn_next", { params = params or {} }, { root = root, today = F.TODAY })
    local doc = vim.json.decode(text)
    return doc, doc.kind == "tasks.error" and doc.code or nil
  end
  local hello = vim.json.decode((api.call("hello", {}, { root = root })))
  ok(vim.tbl_contains(hello.capabilities, "learn_next"))

  local doc, code = call()
  eq(code, nil, vim.inspect(doc))
  -- `areas` as for learn_history: the same document for the area of the paths, nothing for none or another one
  local function paths_of(d)
    return vim.tbl_map(function(i)
      return i.path
    end, d.items)
  end
  local all_paths = paths_of(doc)
  eq(paths_of(call({ areas = { "lib.nvim" } })), all_paths)
  eq(paths_of(call({ area = "lib.nvim", areas = { "lib.nvim" } })), all_paths)
  eq(#call({ areas = {} }).items, 0, "an empty areas list names no path")
  eq(#call({ areas = { "cascade.nvim" } }).items, 0)
  eq(select(2, call({ areas = { "nope" } })), "not_found")
  eq(
    vim.tbl_map(function(i)
      return i.path .. ":" .. i.stage
    end, doc.items),
    { "lib.nvim/prozesse:doing", "lib.nvim/signale:idle" },
    "the running path first, the idle one of the begun project after it; no idle path without a project, no parked one"
  )
  eq(keys(doc.items[1].points), { "#5", "shell", "drv" }, "without a machine every machine counts")
  eq(doc.items[1].points[3].safety, true)
  eq(doc.items[1].points[3].machine, { "private" })
  eq(doc.machine, nil)

  -- the project not begun: its idle path is not running
  local proj = root .. "/lib.nvim/ROADMAP/projects/os.md"
  H.write(proj, (H.read(proj):gsub("status: doing", "status: planning")))
  local later = call()
  eq(#later.items, 1)
  ok(later.rev ~= doc.rev, "the project's status changes the rev")

  -- a point learned makes an idle path without status doing run (stage doing), newest first among the running
  local sp = root .. "/lib.nvim/ROADMAP/paths/spaeter.md"
  H.write(sp, (H.read(sp):gsub("%- %[ %] Irgendwann", "- [x] Gelernt\n- [ ] Irgendwann")))
  local run2 = call()
  eq(run2.items[1].path, "lib.nvim/spaeter", "updated 2026-01-06 comes before 2026-01-03")
  eq(run2.items[2].path, "lib.nvim/prozesse")

  -- a path with nothing left to learn is not listed
  H.write(sp, (H.read(sp):gsub("%- %[ %] Irgendwann", "- [x] Irgendwann")))
  eq(#call().items, 1)

  -- narrowed to paths and an area
  eq(
    #call({ paths = { "lib.nvim/signale" } }).items,
    0,
    "signale does not run while its project is not begun"
  )
  eq(#call({ paths = { "lib.nvim/prozesse" } }).items, 1)
  eq(#call({ area = "cascade.nvim" }).items, 0)

  -- a path that waits for a hard requirement does not run; once the requirement is finished elsewhere (outside the
  -- paths asked for) it runs, and the rev says so
  local pdir = root .. "/lib.nvim/ROADMAP/paths"
  H.write(
    pdir .. "/warte.md",
    "---\ntitle: Warte\nstatus: doing\nrequires: [lib.nvim/grund]\nrequires_gate: hard\n---\n\n"
      .. "## Lernpunkte\n\n- [ ] Danach {#danach}\n"
  )
  H.write(
    pdir .. "/grund.md",
    "---\ntitle: Grund\nstatus: doing\n---\n\n## Lernpunkte\n\n- [ ] Zuerst\n"
  )
  local waiting = call({ paths = { "lib.nvim/warte" } })
  eq(#waiting.items, 0, "a waiting path does not run")
  os.remove(pdir .. "/grund.md")
  H.write(
    root .. "/lib.nvim/Backlog/FEATURES/2026-01-02_grund.md",
    "---\ntitle: Grund\nstatus: done\nclosed_kind: path\n---\n\nFertig.\n"
  )
  local free = call({ paths = { "lib.nvim/warte" } })
  eq(#free.items, 1, "the requirement is finished: it runs")
  ok(free.rev ~= waiting.rev, "a requirement finished elsewhere gives a new rev")

  -- the version of the path file: a point is written on the version that was read, a change between is a conflict
  local function path_etag(id)
    local pdoc = vim.json.decode((api.call("path", { params = { id = id } }, { root = root })))
    return pdoc.path.etag
  end
  local read_etag = free.items[1].etag
  ok(type(read_etag) == "string" and read_etag:find("^sha256:"), vim.inspect(free.items[1]))
  eq(read_etag, path_etag("lib.nvim/warte"), "the same form as PathEntry.etag")
  local ops_mod = require("tasks_nvim.ops")
  local function node_set(etag)
    local res = assert(ops_mod.run({
      ops = {
        {
          op = "node_set",
          id = "lib.nvim/warte",
          point = "danach",
          state = "learned",
          if_match = etag,
        },
      },
    }, { root = root, today = F.TODAY }))
    return res.results[1]
  end
  eq(node_set(read_etag).outcome, "changed", "written on the version read")
  local stale = node_set(read_etag)
  eq(stale.ok, false)
  eq(stale.error.code, "conflict", "the file changed since it was read")
  -- learn_notes: each hit carries the version of its path file
  local notes = vim.json.decode(
    (
      api.call(
        "learn_notes",
        { params = { paths = { "lib.nvim/prozesse" } } },
        { root = root, today = F.TODAY }
      )
    )
  )
  ok(#notes.items > 0, vim.inspect(notes))
  for _, item in ipairs(notes.items) do
    eq(item.etag, path_etag("lib.nvim/prozesse"))
  end

  -- the refusals
  eq(select(2, call({ n = 0 })), "invalid_argument")
  eq(select(2, call({ n = 21 })), "invalid_argument")
  eq(select(2, call({ machine = "laptop" })), "invalid_argument")
  eq(select(2, call({ area = "nope" })), "not_found")
  eq(select(2, call({ colour = "red" })), "invalid_argument")

  -- ── the command line ──────────────────────────────────────────────────────
  local function run(argv)
    local out, err = {}, {}
    vim.list_extend(argv, { "--vault=" .. root, "--today=" .. F.TODAY })
    local c = cli.run(argv, {
      out = function(t)
        out[#out + 1] = t
      end,
      err = function(t)
        err[#err + 1] = t
      end,
    })
    return c, table.concat(out, "\n"), table.concat(err, "\n")
  end
  local c, out, err =
    run({ "learn", "next", "--machine=workstation", "--n=1", "--paths=lib.nvim/prozesse" })
  eq(c, 0, err)
  eq(
    vim.trim(out),
    "lib.nvim/prozesse\t#5\tStufe 1 · Grundlagen\t[man fork](https://man7.org/linux/man-pages/man2/fork.2.html)\t-"
  )
  c, out = run({ "learn", "next", "--format=json" })
  eq(c, 0)
  eq(vim.json.decode(out).kind, "tasks.learn_next")
  eq((run({ "learn", "next", "--machine=laptop" })), 2)

  -- without --machine the text filters by NVIM_MACHINE_ROLE, JSON stays whole, `all` switches it off
  local old_role = os.getenv("NVIM_MACHINE_ROLE")
  local function role(v)
    vim.uv.os_setenv("NVIM_MACHINE_ROLE", v or "")
  end
  local function go(argv)
    local c0, o, e = run(argv)
    eq(c0, 0, e)
    return o
  end
  local whole = go({ "learn", "next", "--n=20", "--machine=all" })
  ok(not whole:find("machine\t", 1, true), "all: no filter and no note")
  role("workstation")
  local ws = go({ "learn", "next", "--n=20" })
  has(ws, "machine\tworkstation\tfrom NVIM_MACHINE_ROLE", "the default filter is named")
  ok(whole:find("#drv", 1, true), "all: the private-only point is there")
  ok(not ws:find("#drv", 1, true), "the workstation does not get the private-only point")
  local js = vim.json.decode(go({ "learn", "next", "--n=20", "--format=json" }))
  eq(#js.items[1].points, 4, "json stays whole without --machine")
  role("")
  has(
    go({ "learn", "next", "--n=20" }),
    "machine\tprivate\tfrom NVIM_MACHINE_ROLE",
    "empty: private"
  )
  role("laptop")
  has(
    go({ "learn", "next", "--n=20" }),
    "note\tNVIM_MACHINE_ROLE 'laptop' is no machine",
    "unknown role: a note"
  )
  role(old_role)
  eq((run({ "learn", "next", "--format=xml" })), 2)
  eq((run({ "learn", "nope" })), 2)
  local c2, _, err2 = run({ "learn" })
  eq(c2, 2)
  has(err2, "usage: learn next")

  -- an exercise that needs a result (capability `learn_next_needs_result`): `needs_result` on the point with a
  -- `Nachweis` and no `Ergebnis`, the rule `node_set` refuses a plain `learned` by; gone once the result is written
  ok(vim.tbl_contains(hello.capabilities, "learn_next_needs_result"))
  local ue = root .. "/lib.nvim/ROADMAP/paths/uebungen.md"
  H.write(
    ue,
    table.concat({
      "---",
      "title: Übungen",
      "status: doing",
      "---",
      "",
      "## Lernpunkte",
      "",
      "- [ ] Übung mit Nachweis {#mit}",
      "  > **Aufgabe:** Lege drei Dateien an.",
      "  > **Nachweis:** Ausgabe von `ls -l` einfügen.",
      "- [ ] Übung ohne Nachweis {#ohne}",
      "  > **Aufgabe:** Lies die Manpage.",
      "- [ ] Einfacher Punkt {#einfach}",
      "",
    }, "\n")
  )
  local function flags(d)
    local seen = {}
    for _, p in ipairs(d.items[1].points) do
      seen[p.key] = p.needs_result == true
    end
    return seen
  end
  local ex_doc = call({ paths = { "lib.nvim/uebungen" } })
  eq(
    flags(ex_doc),
    { mit = true, ohne = false, einfach = false },
    "only the exercise with a Nachweis needs a result"
  )
  -- the tree of the path says the same of its leaves (capability `path_needs_result`), so a reader of the tree needs
  -- no copy of the rule
  ok(vim.tbl_contains(hello.capabilities, "path_needs_result"))
  local function tree_flags()
    local pdoc = vim.json.decode(
      (api.call("path", { params = { id = "lib.nvim/uebungen" } }, { root = root }))
    )
    local seen = {}
    for _, n in ipairs(pdoc.nodes) do
      seen[n.key] = n.needs_result == true
    end
    return seen
  end
  eq(tree_flags(), flags(ex_doc), "the tree flags the points learn_next flags")
  local refused = vim.json.decode((api.call(
    "ops",
    vim.json.encode({
      ops = {
        {
          op = "node_set",
          id = "lib.nvim/uebungen",
          point = "mit",
          state = "learned",
          if_match = ex_doc.items[1].etag,
        },
      },
    }),
    { root = root, today = F.TODAY }
  )))
  eq(refused.kind, "tasks.result", vim.inspect(refused))
  has(tostring(refused.results[1].error and refused.results[1].error.message), "needs a result")
  eq(refused.results[1].ok, false, "the point the document flags is the one node_set refuses")
  H.write(ue, (H.read(ue):gsub("(einfügen%.\n)", "%1  > **Ergebnis:** a b c\n", 1)))
  eq(
    flags(call({ paths = { "lib.nvim/uebungen" } })).mit,
    false,
    "with a result written it is a plain point"
  )
  eq(tree_flags().mit, false, "and the tree says so too")
end
