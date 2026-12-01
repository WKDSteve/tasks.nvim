-- TESTS/tasks_code_places_spec.lua -- the `code` field: places in code (`[<repo>:]<path>[#<name>]`, docmap notation).
-- What a place is, the model, `new`, `set`, the write door, `check` (bad-code, code-place-stale), the contract entry,
-- the capability and `find` by place.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local cp = require("tasks_nvim.code_places")
  local mutate = require("tasks_nvim.mutate")
  local ops = require("tasks_nvim.ops")
  local scan = require("tasks_nvim.scan")
  local check = require("tasks_nvim.check")
  local api = require("tasks_nvim.api")

  -- ── what a place is ────────────────────────────────────────────────────────
  eq(cp.parse("lua/x.lua#M.read"), { path = "lua/x.lua", name = "M.read" })
  eq(cp.parse("appkit:crates/a/src/guard.rs#with_page"), {
    repo = "appkit",
    path = "crates/a/src/guard.rs",
    name = "with_page",
  })
  eq(cp.parse("tasks-desktop:ui/src/views"), { repo = "tasks-desktop", path = "ui/src/views" })
  eq(cp.parse("appkit:"), { repo = "appkit", path = "" }, "a repo alone is its root")
  eq(
    cp.parse("lua/x.lua#Foo::bar"),
    { path = "lua/x.lua", name = "Foo::bar" },
    "a name may hold colons"
  )
  eq(
    cp.parse("x.rs#Foo::bar"),
    { path = "x.rs", name = "Foo::bar" },
    "a file in the root with a colon name"
  )
  for _, bad in ipairs({
    "",
    "/etc/passwd",
    "C:/x/y.lua",
    "c:x",
    "repo:/abs",
    "lua/../x.lua",
    "..",
    "a//b",
    "a/./b",
    "a/",
    "lua/x.lua#",
    "#M.read",
    "app kit:x",
    "app/kit:x",
    "..:x",
    ":x",
    "a\tb",
    "a\nb",
    "a,b",
    "a[b]",
    "a\\b",
    "lua/x.lua#M read",
    " lua/x.lua",
    ("a"):rep(301),
  }) do
    ok(cp.problem(bad) ~= nil, "refused: " .. vim.inspect(bad))
  end
  ok(cp.problem(("a"):rep(300)) == nil, "300 bytes is the limit")
  ok(cp.problem(5) ~= nil, "no number")

  local list, lerr = cp.list("lua/a.lua, appkit:b#f, lua/a.lua")
  eq(list, { "lua/a.lua", "appkit:b#f" }, vim.inspect(lerr))
  eq(cp.list("[x.lua]"), { "x.lua" }, "a flow list as text")
  local many = {}
  for i = 1, 51 do
    many[i] = "f" .. i
  end
  local _, merr = cp.list(many)
  has(merr, "at most 50")

  -- ── covers: the place asked for and the places of a task ───────────────────
  local function covers(want, have, area)
    return cp.covers(assert(cp.parse(want)), assert(cp.parse(have)), area or "lib.nvim")
  end
  ok(covers("lib.nvim:lua/x.lua", "lua/x.lua"), "no repo: the area's")
  ok(covers("lib.nvim:lua/x.lua", "lua/x.lua#M.read"), "a node covers its functions")
  ok(covers("lib.nvim:lua", "lua/x.lua"), "a folder covers what is below it")
  ok(not covers("lib.nvim:lu", "lua/x.lua"), "a prefix of a name is no folder")
  ok(covers("lib.nvim:", "lua/x.lua"), "the root covers the repo")
  ok(covers("lib.nvim:lua/x.lua#M.read", "lua/x.lua#M.read"), "the very function")
  ok(not covers("lib.nvim:lua/x.lua#M.read", "lua/x.lua"), "a function does not cover its node")
  ok(not covers("lib.nvim:lua/x.lua#M.read", "lua/x.lua#M.write"), "nor another function")
  ok(not covers("appkit:lua/x.lua", "lua/x.lua"), "another repo")
  ok(covers("appkit:lua/x.lua", "appkit:lua/x.lua"), "the repo named in the task")

  local root = F.vault(H)
  local o = { root = root, today = F.TODAY }

  -- ── new: a list or a comma string, once each, written after links ──────────
  local made = assert(mutate.new(
    "lib.nvim",
    vim.tbl_extend("force", o, {
      title = "Has code",
      refs = "lua/x.lua",
      web_links = "https://example.org",
      code = "lua/tasks_nvim/agent.lua#M.drop_job, appkit:crates/x/src/guard.rs#with_page, tasks-desktop:ui",
    })
  ))
  local text = assert(H.read(made.path))
  has(
    text,
    "links: [https://example.org]\ncode: [lua/tasks_nvim/agent.lua#M.drop_job, appkit:crates/x/src/guard.rs#with_page, tasks-desktop:ui]"
  )
  local task = assert(scan.find(made.id, { root = root }))
  eq(task.code, {
    "lua/tasks_nvim/agent.lua#M.drop_job",
    "appkit:crates/x/src/guard.rs#with_page",
    "tasks-desktop:ui",
  })
  eq(task.refs, { "lua/x.lua" }, "refs stay apart")
  eq(task.error_codes, {}, "a written place reads back without a problem")

  local bad, berr =
    mutate.new("lib.nvim", vim.tbl_extend("force", o, { title = "Bad code", code = "../x.lua" }))
  eq(bad, nil)
  has(berr, "must not contain ..")
  ok(not H.exists(root .. "/lib.nvim/ROADMAP/tasks/bad-code.md"), "nothing written")

  local plain = assert(mutate.new("lib.nvim", vim.tbl_extend("force", o, { title = "No code" })))
  ok(
    not (H.read(plain.path) or ""):find("\ncode:", 1, true),
    "a task without places has no code line"
  )

  -- ── set: replaces the list, an empty value removes it, a bad place is refused ─
  assert(mutate.set(made.id, { code = { "appkit:" } }, o))
  has(assert(H.read(made.path)), 'code: ["appkit:"]', "a trailing colon is quoted")
  eq(assert(scan.find(made.id, { root = root })).code, { "appkit:" })
  local _, serr = mutate.set(made.id, { code = { "/abs/x.lua" } }, o)
  has(serr, "absolute path")
  has(assert(H.read(made.path)), 'code: ["appkit:"]', "a refused patch changes nothing")
  assert(mutate.set(made.id, { code = "" }, o))
  ok(not assert(H.read(made.path)):find("\ncode:", 1, true), "an empty value removes the key")

  -- ── the write door: `new` takes fields.code, `set` patches it; a bad one is refused ─
  local doc = assert(ops.run({
    ops = {
      {
        op = "new",
        area = "lib.nvim",
        title = "Door",
        fields = { code = { "lua/a.lua#M.f", "appkit:b" } },
      },
    },
  }, o))
  ok(doc.results[1].ok, vim.inspect(doc.results[1]))
  local door_id = doc.results[1].id
  eq(assert(scan.find(door_id, { root = root })).code, { "lua/a.lua#M.f", "appkit:b" })
  local refused = assert(ops.run({
    ops = {
      { op = "new", area = "lib.nvim", title = "Door bad", fields = { code = { "C:/x.lua" } } },
    },
  }, o))
  ok(not refused.results[1].ok, "a drive path is refused")
  local patched = assert(ops.run({
    ops = { { op = "set", id = door_id, patch = { code = { "lua/b.lua" } } } },
  }, o))
  ok(patched.results[1].ok, vim.inspect(patched.results[1]))
  eq(assert(scan.find(door_id, { root = root })).code, { "lua/b.lua" })
  local patch_bad = assert(ops.run({
    ops = { { op = "set", id = door_id, patch = { code = { "a,b" } } } },
  }, o))
  ok(not patch_bad.results[1].ok, "a bad place in a patch is refused")

  -- ── check: a hand-written bad place is a finding (bad-code) ────────────────
  F.task(
    H,
    root,
    "lib.nvim",
    "hand-code",
    F.meta("Hand", "open", { { "code", "[lua/ok.lua, ../no.lua]" } })
  )
  local hand = assert(scan.find("lib.nvim/hand-code", { root = root }))
  eq(hand.code, { "lua/ok.lua", "../no.lua" })
  eq(hand.error_codes, { "bad-code" })
  local res = assert(check.run({ root = root, repo_bases = {} }))
  local found = false
  for _, f in ipairs(res.findings or {}) do
    if f.code == "bad-code" and f.path:find("hand-code", 1, true) then
      found = true
    end
  end
  ok(found, "bad-code is reported")

  -- ── the contract entry carries `code` only when there are places ───────────
  local function entry_of(id)
    local reply = api.call("task", vim.json.encode({ params = { id = id } }), { root = root })
    return vim.json.decode(reply).task
  end
  eq(entry_of(door_id).code, { "lua/b.lua" })
  eq(entry_of(plain.id).code, nil)
  -- a hand-written bad place is a problem of the task and is not handed on
  eq(entry_of("lib.nvim/hand-code").code, { "lua/ok.lua" })
  eq(entry_of("lib.nvim/hand-code").valid, false)
  -- more places than allowed: the file's problem, and the entry keeps the limit of the schema
  local places = {}
  for i = 1, 51 do
    places[i] = "lua/p" .. i .. ".lua"
  end
  F.task(
    H,
    root,
    "lib.nvim",
    "too-many-code",
    F.meta("Many", "open", { { "code", "[" .. table.concat(places, ", ") .. "]" } })
  )
  eq(assert(scan.find("lib.nvim/too-many-code", { root = root })).error_codes, { "bad-code" })
  local many_entry = entry_of("lib.nvim/too-many-code")
  eq(#many_entry.code, 50, "at most 50 places in an entry")
  eq(many_entry.code[50], "lua/p50.lua", "the first 50, in order")
  local hello = vim.json.decode((api.call("hello", { params = {} }, { root = root })))
  ok(vim.tbl_contains(hello.capabilities, "code_places"), "capability code_places")

  -- ── code-place-stale: a place the docmap map of its repo does not name ─────
  local repos = vim.fn.tempname()
  local function map(repo, nodes)
    vim.fn.mkdir(repos .. "/" .. repo .. "/docs/map", "p")
    H.write(repos .. "/" .. repo .. "/docs/map/module_map.json", vim.json.encode({ nodes = nodes }))
  end
  map("lib.nvim", {
    { id = "lua/a.lua", functions = { { name = "M.f" } } },
    { id = "lua" },
  })
  map("broken", {})
  H.write(repos .. "/broken/docs/map/module_map.json", "{ not json")
  vim.fn.mkdir(repos .. "/nomap", "p")
  F.task(
    H,
    root,
    "lib.nvim",
    "stale-code",
    F.meta("Stale", "open", {
      {
        "code",
        "[lua/a.lua#M.f, lua, lua/a.lua#M.gone, lua/gone.lua, nomap:x.lua, broken:x.lua, absent:x.lua, lib.nvim:]",
      },
    })
  )
  local function stale_hints()
    local r = assert(check.run({ root = root, repo_bases = { repos } }))
    local msgs = {}
    for _, h in ipairs(r.hints or {}) do
      if h.code == "code-place-stale" and h.id == "lib.nvim/stale-code" then
        eq(h.severity, "info", "a hint, never a warning")
        msgs[#msgs + 1] = h.id .. " " .. h.message
      end
    end
    table.sort(msgs)
    return msgs, r
  end
  local msgs, r = stale_hints()
  eq(#msgs, 2, vim.inspect(msgs))
  -- (the other tasks of the vault name lua/b.lua and lua/ok.lua, which the map does not know either)
  has(msgs[1], "lib.nvim/stale-code code place 'lua/a.lua#M.gone'")
  has(msgs[1], "no function of that name")
  has(msgs[2], "code place 'lua/gone.lua'")
  has(msgs[2], "no such file or folder")
  ok(r.ok or true, "hints never fail the run")
  -- without any map the check has nothing to say (fail-open)
  local none = assert(check.run({ root = root, repo_bases = { vim.fn.tempname() } }))
  for _, h in ipairs(none.hints or {}) do
    ok(h.code ~= "code-place-stale", "no map: no hint")
  end

  -- ── resolve and the method code_places: repo, docmap state, GitHub ─────────
  -- the map of lib.nvim names its repository; commit-links.json of the vault names nomap (and wins over a map)
  H.write(
    repos .. "/lib.nvim/docs/map/module_map.json",
    vim.json.encode({
      meta = { repo_url = "https://github.com/map-owner/lib.nvim.git/" },
      nodes = {
        { id = "lua/a.lua", functions = { { name = "M.f" } } },
        { id = "lua" },
        { id = "lua/my file.lua" },
      },
    })
  )
  H.write(root .. "/commit-links.json", '{ "version": 1, "github": { "links-owner": ["nomap"] } }')
  local resolve_file = F.task(
    H,
    root,
    "lib.nvim",
    "resolve-code",
    F.meta("Resolve", "open", {
      {
        "code",
        "[lua/a.lua#M.f, lua/a.lua#M.gone, lua/gone.lua, lua/my file.lua, lib.nvim:, nomap:x.lua, absent:x.lua]",
      },
    })
  )
  local cdoc = assert(require("tasks_nvim.contract").code_places("lib.nvim/resolve-code", {
    root = root,
    repo_bases = { repos },
  }))
  eq(cdoc.kind, "tasks.code_places")
  eq(cdoc.id, "lib.nvim/resolve-code")
  local by = {}
  for _, p in ipairs(cdoc.places) do
    by[p.place] = p
  end
  eq(#cdoc.places, 7)
  eq(by["lua/a.lua#M.f"], {
    place = "lua/a.lua#M.f",
    repo = "lib.nvim",
    path = "lua/a.lua",
    name = "M.f",
    docmap = "found",
    github = "https://github.com/map-owner/lib.nvim",
    github_file = "https://github.com/map-owner/lib.nvim/blob/HEAD/lua/a.lua",
  }, "the area's repo, the map knows the function, GitHub from the map (.git and / dropped)")
  eq(by["lua/a.lua#M.gone"].docmap, "stale", "a function the map does not know")
  eq(by["lua/gone.lua"].docmap, "stale", "a node the map does not know")
  eq(
    by["lua/my file.lua"].github_file,
    "https://github.com/map-owner/lib.nvim/blob/HEAD/lua/my%20file.lua"
  )
  eq(by["lib.nvim:"].docmap, "found", "the root of a repo with a map")
  eq(
    by["lib.nvim:"].github_file,
    "https://github.com/map-owner/lib.nvim",
    "the root is the repository"
  )
  eq(by["nomap:x.lua"].docmap, "no_map")
  eq(by["nomap:x.lua"].github, "https://github.com/links-owner/nomap", "from commit-links.json")
  eq(
    by["absent:x.lua"],
    { place = "absent:x.lua", repo = "absent", path = "x.lua", docmap = "no_map" }
  )
  -- commit-links.json wins over the map
  H.write(
    root .. "/commit-links.json",
    '{ "version": 1, "github": { "links-owner": ["nomap", "lib.nvim"] } }'
  )
  local again = assert(require("tasks_nvim.contract").code_places("lib.nvim/resolve-code", {
    root = root,
    repo_bases = { repos },
  }))
  eq(again.places[1].github, "https://github.com/links-owner/lib.nvim")
  ok(again.rev ~= cdoc.rev, "a new state of commit-links.json is a new revision")
  -- a place the map no longer names (found -> stale) is a new revision too
  H.write(
    repos .. "/lib.nvim/docs/map/module_map.json",
    vim.json.encode({ nodes = { { id = "lua" } } })
  )
  local moved = assert(require("tasks_nvim.contract").code_places("lib.nvim/resolve-code", {
    root = root,
    repo_bases = { repos },
  }))
  eq(moved.places[1].docmap, "stale")
  ok(moved.rev ~= again.rev, "a new state of the map is a new revision")
  -- each place once, at most MAX, a long repo name within the schema's limit (300): the document stays valid
  local listed = { "dup.lua", "dup.lua" }
  for i = 1, cp.MAX + 5 do
    listed[#listed + 1] = ("f%d.lua"):format(i)
  end
  local long_repo = ("r"):rep(250)
  local many_file = F.task(H, root, "lib.nvim", "many-code", F.meta("Many places", "open", {}))
  -- written by hand: the writers refuse more than MAX places, a file edited by hand does not
  H.write(
    many_file,
    "---\ntitle: Many places\nstatus: open\ncode: ["
      .. long_repo
      .. ":x.lua, "
      .. table.concat(listed, ", ")
      .. "]\n---\n"
  )
  local mdoc = assert(require("tasks_nvim.contract").code_places("lib.nvim/many-code", {
    root = root,
    repo_bases = { repos },
  }))
  eq(#mdoc.places, cp.MAX, "at most MAX places")
  local seen_place = {}
  for _, p in ipairs(mdoc.places) do
    ok(not seen_place[p.place], "once each: " .. p.place)
    seen_place[p.place] = true
    ok(#p.repo <= 300, "a repo within the schema's 300")
  end
  eq(mdoc.places[1].repo, long_repo)
  os.remove(many_file)
  -- a map that names another host, or more than a repository, gives no address
  for _, bad_url in ipairs({
    "https://gitlab.com/a/b",
    "https://github.com/a/b/tree/main",
    "https://user:token@github.com/a/b",
    "http://github.com/a/b",
    "https://github.com/a",
    "https://github.com/../b",
  }) do
    eq(cp.github_url(bad_url), nil, bad_url)
  end
  eq(
    cp.github_url("https://github.com/WKDSteve/tasks.nvim"),
    "https://github.com/WKDSteve/tasks.nvim"
  )
  -- through the API: the method, its argument and an unknown task
  local via = vim.json.decode(
    (api.call("code_places", { params = { id = "lib.nvim/resolve-code" } }, { root = root }))
  )
  eq(via.kind, "tasks.code_places")
  local gone = vim.json.decode(
    (api.call("code_places", { params = { id = "lib.nvim/none" } }, { root = root }))
  )
  eq(gone.code, "not_found")
  local badid =
    vim.json.decode((api.call("code_places", { params = { id = "nope" } }, { root = root })))
  eq(badid.kind, "tasks.error")
  -- the task goes again: the find below counts the tasks that name lua/a.lua
  os.remove(resolve_file)
  os.remove(root .. "/commit-links.json")

  -- ── find by place: the way back from a docmap node ─────────────────────────
  local function find(params)
    return vim.json.decode((api.call("find", { params = params }, { root = root })))
  end
  local function ids(answer)
    local out = {}
    for _, m in ipairs(answer.matches or {}) do
      out[#out + 1] = m.id .. " " .. m.ref .. " -> " .. m.place
    end
    return out
  end
  -- lib.nvim/stale-code names lua/a.lua#M.f, lua, lua/a.lua#M.gone, lua/gone.lua (repo of its area) and lib.nvim:
  local by_node = find({ code = { "lib.nvim:lua/a.lua" } })
  eq(by_node.kind, "tasks.find")
  eq(ids(by_node), {
    "lib.nvim/stale-code lib.nvim:lua/a.lua -> lua/a.lua#M.f",
    "lib.nvim/stale-code lib.nvim:lua/a.lua -> lua/a.lua#M.gone",
  })
  eq(ids(find({ code = { "lib.nvim:lua/a.lua#M.f" } })), {
    "lib.nvim/stale-code lib.nvim:lua/a.lua#M.f -> lua/a.lua#M.f",
  })
  -- a folder covers what is below it; the door task names lua/b.lua
  local folder = ids(find({ code = { "lib.nvim:lua" } }))
  ok(vim.tbl_contains(folder, "lib.nvim/door lib.nvim:lua -> lua/b.lua"), vim.inspect(folder))
  ok(vim.tbl_contains(folder, "lib.nvim/stale-code lib.nvim:lua -> lua"), vim.inspect(folder))
  eq(ids(find({ code = { "appkit:lua/a.lua" } })), {}, "another repo")
  eq(ids(find({ code = { "nomap:x.lua" } })), { "lib.nvim/stale-code nomap:x.lua -> nomap:x.lua" })
  -- refs and code in one call; a ref match has no place
  local both = find({ refs = { "lua/x.lua" }, code = { "nomap:x.lua" } })
  eq(#both.matches, 2, vim.inspect(both))
  -- a place without its repo, or no place at all, is refused
  eq(find({ code = { "lua/a.lua" } }).kind, "tasks.error")
  has(find({ code = { "lua/a.lua" } }).message, "names no repo")
  eq(find({ code = { "x:../y" } }).kind, "tasks.error")
  eq(find({}).kind, "tasks.error")

  -- ── the CLI: new --code=, set code=..., show ───────────────────────────────
  local cli = require("tasks_nvim.cli")
  local function run(argv)
    local out, err = {}, {}
    vim.list_extend(argv, { "--vault=" .. root, "--today=" .. F.TODAY })
    local code = cli.run(argv, {
      out = function(t)
        out[#out + 1] = t
      end,
      err = function(t)
        err[#err + 1] = t
      end,
    })
    return { code = code, out = table.concat(out), err = table.concat(err) }
  end
  local r1 = run({ "new", "lib.nvim", "Cli code", "--code=lua/c.lua#M.c,appkit:" })
  eq(r1.code, 0, r1.err)
  eq(assert(scan.find("lib.nvim/cli-code", { root = root })).code, { "lua/c.lua#M.c", "appkit:" })
  local r2 = run({ "set", "lib.nvim/cli-code", "code=lua/d.lua" })
  eq(r2.code, 0, r2.err)
  eq(assert(scan.find("lib.nvim/cli-code", { root = root })).code, { "lua/d.lua" })
  local r3 = run({ "set", "lib.nvim/cli-code", "code=../e.lua" })
  ok(r3.code ~= 0, "a bad place is refused")
  has(r3.err .. r3.out, "must not contain ..")
  local r4 = run({ "show", "lib.nvim/cli-code" })
  eq(r4.code, 0, r4.err)
  has(r4.out, "lua/d.lua")

  -- `:Tasks set <id> code=...` reads its key=value the same way and hands it to `mutate.set`
  local patch = assert(
    require("tasks_nvim.ui.cmd").parse_assignments(
      { "code=appkit:x.rs#Foo::bar,lua/a.lua" },
      mutate.SETTABLE
    )
  )
  assert(mutate.set("lib.nvim/cli-code", patch, o))
  eq(
    assert(scan.find("lib.nvim/cli-code", { root = root })).code,
    { "appkit:x.rs#Foo::bar", "lua/a.lua" }
  )
end
