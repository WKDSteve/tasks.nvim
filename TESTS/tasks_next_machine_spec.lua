-- TESTS/tasks_next_machine_spec.lua -- `tasks next --machine=<id>`: the user's file about their machines (read, refused
-- as a whole), one reason per task that is not offered, and the list to send, in which nothing private may stand.

return function(H)
  local eq, ok, has, lacks = H.eq, H.ok, H.has, H.lacks
  local api = require("tasks_nvim.api")
  local cli = require("tasks_nvim.cli")
  local rights = require("tasks_nvim.machine_rights")

  local TODAY = "2026-12-25"
  local root = H.tmpdir()
  local file = H.tmpdir() .. "/conf/machines.json"

  ---@param doc table|string
  local function write_file(doc)
    H.write(file, type(doc) == "string" and doc or vim.json.encode(doc))
  end
  ---@param id string
  ---@param fields? table<string, string>
  ---@param body? string
  local function task(id, fields, body)
    local area, slug = id:match("^([^/]+)/(.+)$")
    local all = vim.tbl_extend("force", {
      title = "Task " .. slug,
      status = "open",
      actor = "cdx",
      effort = "S",
      created = "2026-01-01",
      updated = "2026-01-01",
    }, fields or {})
    local lines = { "---" }
    for _, key in ipairs({
      "title",
      "status",
      "actor",
      "effort",
      "model",
      "tags",
      "blocked_by",
      "start",
      "category",
      "summary",
      "created",
      "updated",
    }) do
      if all[key] and all[key] ~= "" then
        lines[#lines + 1] = key .. ": " .. all[key]
      end
    end
    vim.list_extend(lines, { "---", "", body or "Text.", "" })
    H.write(("%s/%s/ROADMAP/tasks/%s.md"):format(root, area, slug), table.concat(lines, "\n"))
  end
  ---@param ... string
  local function run(...)
    local out, err = {}, {}
    local code = cli.run(vim.list_extend({ ... }, { "--vault=" .. root, "--today=" .. TODAY }), {
      out = function(t)
        out[#out + 1] = t
      end,
      err = function(t)
        err[#err + 1] = t
      end,
    })
    return { code = code, out = table.concat(out), err = table.concat(err) }
  end
  local function call(params)
    local request = vim.json.encode({ params = params })
    return vim.json.decode((api.call("next", request, { root = root, today = TODAY })))
  end

  local BOX = {
    id = "box1",
    label = "Testbox",
    names = { "OLD-BOX" },
    role = "private",
    systems = { "linux" },
    not_areas = { "Big.nvim" },
    max_effort = "M",
    models = { "sonnet" },
  }
  local DESK = {
    id = "desk",
    names = { "DESK-PC" },
    role = "private",
    systems = { "windows", "linux" },
    private = true,
    vault = true,
  }
  local OFFICE = { id = "office", role = "workstation", systems = { "windows" } }
  local FILE = {
    version = 1,
    public_areas = { "*.nvim", "takt" },
    private_areas = { "Secret.nvim" },
    machines = { BOX, DESK, OFFICE },
  }

  -- ── the tasks: one per reason ──────────────────────────────────────────────
  task("takt/plain")
  task("takt/for-linux", { tags = "[needs-linux, linux]", effort = "XS", model = "sonnet" })
  task("takt/about-windows", { tags = "[windows]", effort = "M" })
  task("takt/for-windows", { tags = "[needs-windows]" })
  task("takt/at-work", { tags = "[on-workstation]" })
  task("takt/not-at-work", { tags = "[not-on-workstation]", effort = "0.5d" })
  task("takt/for-me", { actor = "me" })
  task("takt/on-hold", { status = "parked" })
  task("takt/behind", { blocked_by = "[takt/plain]" })
  task("takt/to-decide", { status = "decision" })
  task("takt/begun", { status = "doing" })
  task("takt/held")
  task("takt/next-year", { start = "2027-01-04" })
  task("takt/huge", { effort = "L" })
  task("takt/unsized", { effort = "" })
  task("takt/for-opus", { model = "opus" })
  task("big.nvim/plugin")
  task("secret.nvim/hidden")
  task("newcomer/unlisted")
  task("ALL/shared")
  local claimed = run("claim", "takt/held", "--by=somebody")
  eq(claimed.code, 0, claimed.err)

  -- ── no machine asked for: the file is not even read ────────────────────────
  local saved = vim.env.TASKS_MACHINES_FILE
  vim.env.TASKS_MACHINES_FILE = file
  write_file("no JSON at all")
  local plain = run("next", "--actor=cdx", "--n=1")
  eq(plain.code, 0, plain.err)
  has(plain.out, "next: ")
  eq(call({ n = 0 }).machine, nil)
  eq(call({ n = 0 }).omitted, nil)

  -- ── where the file lies ────────────────────────────────────────────────────
  local function path_with(env)
    return rights.path(function(name)
      return env[name]
    end)
  end
  eq(path_with({ TASKS_MACHINES_FILE = "/x/m.json", HOME = "/h" }), "/x/m.json")
  eq(path_with({ XDG_CONFIG_HOME = "/c", HOME = "/h" }), "/c/tasks/machines.json")
  eq(path_with({ USERPROFILE = "/u", HOME = "" }), "/u/.config/tasks/machines.json")
  eq(path_with({}), nil)

  -- ── a file that is not there, or refused as a whole ────────────────────────
  vim.env.TASKS_MACHINES_FILE = file .. ".gone"
  local gone = run("next", "--machine=box1")
  eq(gone.code, 1)
  has(gone.err, "$TASKS_MACHINES_FILE")
  lacks(gone.err, file)
  eq(call({ machine = "box1" }).code, "not_found")
  vim.env.TASKS_MACHINES_FILE = file

  local function box(change)
    return { version = 1, machines = { vim.tbl_extend("force", BOX, change) } }
  end
  for why, doc in pairs({
    ["not valid JSON"] = "{",
    ["an object is expected"] = "[1]",
    ["unknown key 'colour'"] = { version = 1, machines = {}, colour = "red" },
    ["version has to be 1"] = { version = 2, machines = {} },
    ["machines has to be a list"] = { version = 1 },
    ["public_areas: '../x' is no name"] = { version = 1, machines = {}, public_areas = { "../x" } },
    ["box1: unknown key 'not_area'"] = box({ not_area = { "x" } }),
    ["machine 1: id has to be"] = box({ id = "BOX" }),
    ["machine 1: id has to be the one"] = box({ id = "here" }),
    ["box1: role has to be"] = box({ role = "server" }),
    ["box1: systems: 'beos'"] = box({ systems = { "beos" } }),
    ["box1: systems has to name"] = box({ systems = vim.empty_dict() }),
    ["box1: private has to be"] = box({ private = "yes" }),
    ["box1: max_effort has to be"] = box({ max_effort = "XXL" }),
    ["box1: models: 'two words'"] = box({ models = { "two words" } }),
    ["box1: areas has to be a list"] = box({ areas = "takt" }),
    ["twin: 'old-box' is there twice"] = {
      version = 1,
      machines = {
        BOX,
        { id = "twin", names = { "old-box" }, role = "private", systems = { "linux" } },
      },
    },
  }) do
    write_file(doc)
    local r = run("next", "--machine=box1")
    eq(r.code, 1, why)
    eq(r.out, "", why)
    has(r.err, "tasks/machines.json: ")
    has(r.err, why)
    eq(call({ machine = "box1" }).code, "invalid_argument", why)
  end
  -- an address is refused and not repeated, neither from the file nor from the call
  for _, name in ipairs({ "192.0.2.7", "2001:db8::7", "box.example.net" }) do
    write_file(box({ names = { name } }))
    local r = run("next", "--machine=box1")
    eq(r.code, 1, name)
    lacks(r.err, name)
  end
  write_file(string.rep(" ", rights.MAX_BYTES) .. "{}")
  has(run("next", "--machine=box1").err, "larger than")

  -- ── which machine ──────────────────────────────────────────────────────────
  write_file(FILE)
  local unknown = run("next", "--machine=nobody")
  eq(unknown.code, 1)
  has(unknown.err, "known: box1, desk, office")
  lacks(run("next", "--machine=192.0.2.9").err, "192.0.2.9")
  local parsed = assert(rights.load(file))
  eq(assert(rights.find(parsed, "old-box")).id, "box1", "a host name, whatever its case")
  eq(assert(rights.find(parsed, "here", "desk-pc")).id, "desk")
  local nowhere, err = rights.find(parsed, "here", "elsewhere")
  eq(nowhere, nil)
  has(assert(err).message, "this machine is not in")
  eq(rights.find(parsed, ""), nil)

  -- ── the reasons ────────────────────────────────────────────────────────────
  ---@param machine string
  ---@return table<string, string> reasons
  ---@return string[] offered
  ---@return table doc
  local function asked(machine, more)
    local doc = call(vim.tbl_extend("force", { machine = machine, why = true, n = 10 }, more or {}))
    eq(doc.kind, "tasks.next", vim.inspect(doc))
    local by, offered = {}, {}
    for _, e in ipairs(doc.omitted_tasks) do
      by[e.id] = e.reason
    end
    for _, t in ipairs(vim.list_extend({ doc.task }, doc.alternatives)) do
      offered[#offered + 1] = t.id
    end
    return by, offered, doc
  end
  local by, offered, doc = asked("box1")
  eq(by, {
    ["ALL/shared"] = "private_area",
    ["newcomer/unlisted"] = "private_area",
    ["secret.nvim/hidden"] = "private_area",
    ["big.nvim/plugin"] = "area",
    ["takt/at-work"] = "workstation_only",
    ["takt/for-windows"] = "system",
    ["takt/for-me"] = "actor",
    ["takt/on-hold"] = "parked",
    ["takt/behind"] = "blocked",
    ["takt/to-decide"] = "decision",
    ["takt/held"] = "claimed",
    ["takt/begun"] = "doing",
    ["takt/next-year"] = "later",
    ["takt/huge"] = "effort",
    ["takt/unsized"] = "effort_unknown",
    ["takt/for-opus"] = "model",
  })
  eq(offered, { "takt/for-linux", "takt/not-at-work", "takt/plain", "takt/about-windows" })
  eq(doc.machine, { id = "box1", label = "Testbox" })
  eq(doc.no_system, 3, "only one of the four names a system")
  eq(doc.omitted[1], { reason = "private_area", count = 3 })
  local sum = 0
  for _, e in ipairs(doc.omitted) do
    sum = sum + e.count
  end
  eq(sum, vim.tbl_count(by))
  eq(doc.machine_notes, nil)

  -- the same order as `next` without a machine (which holds eleven tasks at most)
  local order = {}
  local everyone = call({ actor = "cdx", n = 10 })
  for _, t in ipairs(vim.list_extend({ everyone.task }, everyone.alternatives)) do
    if vim.tbl_contains(offered, t.id) then
      order[#order + 1] = t.id
    end
  end
  ok(#order >= 3, "enough to compare")
  eq(order, vim.list_slice(offered, 1, #order))

  -- the workstation, and a machine that may have what is private
  local office = asked("office")
  eq(office["takt/not-at-work"], "not_on_workstation")
  eq(office["takt/at-work"], nil)
  eq(office["takt/for-linux"], "system")
  local desk, for_desk = asked("desk")
  eq(desk["secret.nvim/hidden"], nil)
  ok(vim.tbl_contains(for_desk, "ALL/shared"))
  -- a claim of the caller is work that runs as well
  eq(
    require("tasks_nvim.next_pick").why_not(
      { task = { id = "a/b", status = "open", actor = "cdx" }, open_blockers = {} },
      {
        own = { ["a/b"] = true },
        machine = {
          forbids = function() end,
          misfit = function() end,
        },
      }
    ),
    "claimed"
  )
  -- both tags of a task that cannot be: nobody gets it
  task("takt/both", { tags = "[on-workstation, not-on-workstation]" })
  eq(asked("box1")["takt/both"], "workstation_only")
  eq(asked("office")["takt/both"], "not_on_workstation")
  -- what the caller leaves out
  task("takt/learn", { category = "[learning]" })
  eq(asked("box1", { not_category = { "learning" } })["takt/learn"], "excluded")
  -- an empty list allows nothing, a missing one everything
  write_file(box({ areas = vim.empty_dict(), private = true }))
  has(run("next", "--machine=box1").err, "areas has to be a list")
  write_file((vim.json.encode(box({ private = true })):gsub('"id"', '"areas":[],"id"')))
  eq(select(2, asked("box1")), {})
  has(run("next", "--machine=box1").out, "empty: nothing here suits this machine now")

  -- a pattern that forbids nothing is most likely misspelt
  local typo = vim.deepcopy(FILE)
  typo.private_areas = { "secrt.nvim", "secret.nvim" }
  write_file(typo)
  has(run("next", "--machine=box1").err, "private_areas 'secrt.nvim' matches no area")
  eq(#select(3, asked("box1")).machine_notes, 1)
  write_file(FILE)

  -- ── the command line ───────────────────────────────────────────────────────
  local text = run("next", "--machine=box1")
  eq(text.code, 0, text.err)
  has(text.out, "next: takt/for-linux")
  has(text.out, "omitted: ")
  has(text.out, "private_area 3")
  has(text.out, "of the 5 offered name no system")
  lacks(text.out, "secret.nvim")
  has(run("next", "--machine=box1", "--why").out, "omitted: secret.nvim/hidden\tprivate_area")
  eq(vim.json.decode(run("next", "--machine=box1", "--json").out).machine.id, "box1")
  eq(vim.json.decode(run("next", "--json").out).kind, "tasks.next")
  for _, argv in ipairs({
    { "--why" },
    { "--format=list" },
    { "--machine=box1", "--format=list", "--why" },
    { "--machine=box1", "--format=list", "--json" },
  }) do
    eq(run("next", unpack(argv)).code, 2, table.concat(argv, " "))
  end
  eq(call({ why = true }).code, "invalid_argument")

  -- ── the list to send: nothing private, for no machine ──────────────────────
  task("takt/linked", {
    title = "'See [the guide](https://example.com/private/path)'",
    summary = "'Read https://example.com/x and [this](../../here.md) first'",
  })
  task("takt/names-it", { title = "Copy the Secret nvim colours" })
  task("takt/names-the-stem", { title = "Colours like in secret" })
  task("takt/secret-nvim-in-the-slug", { title = "Harmless" })
  task("takt/names-the-newcomer", { title = "Ask newcomer first" })
  task("takt/names-shared", { title = "After ALL/shared" })
  task("takt/on-a-machine", { title = "Measure on DESK-PC" })
  task("takt/summary-names-it", { title = "Harmless too", summary = "As in secret.nvim/hidden" })
  task("takt/has-an-address", { title = "Reach 192.0.2.7:5555 over adb" })
  task("takt/summary-has-one", { title = "Harmless number", summary = "The box is 192.0.2.7" })
  task("takt/has-a-drive-path", { title = "'Look into C:\\Users\\someone\\notes'" })
  task("takt/has-a-drive-slash", { title = "'Clone to e:/repos/thing'" })
  task("takt/has-a-share", { title = "'Copy from \\\\filer\\team\\x'" })
  task("takt/has-a-home", { title = "'Read /home/someone/.profile'" })
  task("takt/has-a-mac-home", { title = "'Read /Users/someone/Library'" })
  -- without its link the title reads as the private name
  task("takt/split-by-a-link", { title = "'Like sec[ret](x) does'" })
  task("takt/body-names-it", { title = "Harmless body" }, "Seen in secret.nvim/hidden.")
  -- `model:` is any one word, so it is asked about like a title
  task("takt/model-names-it", { title = "Harmless model", model = "secret.nvim", effort = "XS" })
  task("takt/all-of-it", { title = "Do it for ALL plugins", summary = "All of them" })
  for _, machine in ipairs({ "box1", "desk", "office" }) do
    local list = run("next", "--machine=" .. machine, "--format=list", "--n=50")
    eq(list.code, 0, list.err)
    local low = list.out:lower()
    for _, word in ipairs({
      "secret",
      "newcomer",
      "all/",
      "desk%-pc",
      "old%-box",
      "192%.0",
      "https?:",
      "%]%(",
      "someone",
      "repos/thing",
      "filer",
    }) do
      eq(low:find(word), nil, machine .. " may not get: " .. word .. "\n" .. list.out)
    end
    has(list.out, "`takt/summary-names-it` Harmless too")
    has(list.out, "`takt/summary-has-one` Harmless number")
    has(list.out, "Do it for ALL plugins")
    has(list.err, "left out: ")
    has(list.err, "private_text")
    lacks(list.out, "left out")
  end
  has(
    run("next", "--machine=desk", "--format=list", "--n=50").out,
    "`takt/model-names-it` Harmless model (XS)",
    "the task stays, its model does not"
  )
  local list = run("next", "--machine=box1", "--format=list", "--n=50").out
  eq(vim.split(list, "\n")[1], "# Next tasks for Testbox")
  has(list, "1. `takt/for-linux` Task for-linux (XS, sonnet, needs linux)")
  has(list, "See the guide")
  has(list, "   Read and this first")
  -- eight without --n, and what is private takes no place of them
  local _, places = run("next", "--machine=desk", "--format=list").out:gsub("\n%d+%. ", "")
  eq(places, 8)
  -- `--machine` is the only way to such a list
  local pick = assert(require("tasks_nvim.next_pick").pick_from_vault({
    root = root,
    today = TODAY,
    machine = "desk",
  }))
  ok(
    not pcall(require("tasks_nvim.next_list").lines, pick),
    "a pick not made for sending is refused"
  )

  ok(
    vim.tbl_contains(
      vim.json.decode((api.call("hello", "{}", { root = root }))).capabilities,
      "next_machine"
    )
  )
  vim.env.TASKS_MACHINES_FILE = saved
end
