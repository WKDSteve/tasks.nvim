-- TESTS/tasks_machines_spec.lua -- on which machine a task was worked on (`worked_on`) and finished (`finished_on`):
-- `done` writes both, the claim's machine and its own, and they may differ; lists, the figures of a day and the
-- document `tasks.machines` count by one rule; two spellings are one machine; an address never gets into a file.

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has, lacks = H.eq, H.ok, H.has, H.lacks
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local api = require("tasks_nvim.api")
  local claims = require("tasks_nvim.claims")
  local cli = require("tasks_nvim.cli")
  local contract = require("tasks_nvim.contract")
  local machines = require("tasks_nvim.machines")
  local mutate = require("tasks_nvim.mutate")
  local ops = require("tasks_nvim.ops")
  local scan = require("tasks_nvim.scan")

  local TODAY = "2026-12-25"
  local root = F.vault(H)
  local o = { root = root, today = TODAY, checkpoint_dir = H.tmpdir() .. "/cp" }
  local saved = vim.env.TASKS_MACHINE
  local function on(name)
    vim.env.TASKS_MACHINE = name
  end

  ---@param argv string[]
  local function run(argv)
    local out, err = {}, {}
    local args = vim.list_extend(vim.deepcopy(argv), { "--vault=" .. root, "--today=" .. TODAY })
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
  local function new(title)
    return assert(mutate.new("lib.nvim", vim.tbl_extend("force", o, { title = title }))).id
  end
  local function text_of(id)
    return H.read(assert(scan.find_done(id, { root = root })).path)
  end
  local function claim(id, extra)
    local opts = { root = root, by = "chat", host = claims.hostname() }
    return assert(claims.acquire(id, vim.tbl_extend("force", opts, extra or {})))
  end
  local function finish(id, extra)
    local opts = vim.tbl_extend("force", o, { by = "chat" }, extra or {})
    return mutate.done(id, opts)
  end
  local function call(method, params)
    local request = vim.json.encode({ params = params })
    local text = api.call(method, request, { root = root, today = TODAY })
    return vim.json.decode(text)
  end

  -- ── names ──────────────────────────────────────────────────────────────────
  eq(machines.name(" StevesPC "), "StevesPC")
  eq(machines.name("ohana.tail1234.ts.net"), "ohana", "the domain is an address of a network")
  for _, bad in ipairs({ "192.168.1.5", "fe80::1", "none", "NONE", "a b", "a/b", "", ".x", "ä" }) do
    eq(machines.name(bad), nil, "no name: " .. bad)
  end
  eq(machines.merge({ "OHANA", "ohana" }, nil, { "Pi", "OHANA" }), { "OHANA", "Pi" })
  on("192.168.1.5")
  ok(claims.hostname() ~= "192.168.1.5", "an address is no chosen name")
  on("none")
  ok(machines.here() ~= nil, "`none` is no name: the host name counts")
  has(run({ "machines" }).err, "note: TASKS_MACHINE is no name of a machine")
  on("Pi")
  eq(run({ "machines" }).err, "")

  -- ── done writes both ───────────────────────────────────────────────────────
  on("STEVESPC")
  local alone = new("Alone")
  assert(finish(alone))
  has(text_of(alone), "finished_on: STEVESPC\n")
  lacks(text_of(alone), "worked_on", "without a claim nobody knows where it was worked on")
  eq({ machines.of_task(assert(scan.find_done(alone, { root = root }))) }, { { "STEVESPC" }, true })

  local pool = new("Pool")
  claim(pool, { on = "esprimo" })
  assert(finish(pool))
  has(text_of(pool), "worked_on: [esprimo]\nfinished_on: STEVESPC\n", "worked there, finished here")

  -- a task that goes from machine to machine keeps them all, also through a renewal
  local moved = new("Moved")
  on("OHANA")
  claim(moved)
  on("ohana")
  eq(claim(moved, { renew = true }).claim.worked, nil, "another spelling is no other machine")
  on("STEVESPC")
  claim(moved, { by = "other", force = true, note = "goes on here" })
  claim(moved, { by = "other", renew = true })
  assert(finish(moved, { by = "other" }))
  has(text_of(moved), "worked_on: [ohana, STEVESPC]\nfinished_on: STEVESPC\n")

  -- given back on the way: only when asked for is it written
  local given = new("Given back")
  on("OHANA")
  claim(given)
  local open_path = root .. "/" .. given:gsub("/", "/ROADMAP/tasks/", 1) .. ".md"
  eq(run({ "unclaim", given, "--by=chat" }).code, 0)
  lacks(H.read(open_path), "worked_on", "a claim writes no task file")
  claim(given)
  eq(run({ "unclaim", given, "--by=chat", "--worked" }).code, 0)
  has(H.read(open_path), "worked_on: [OHANA]\n")
  on("STEVESPC")
  assert(finish(given))
  has(
    text_of(given),
    "worked_on: [OHANA]\nfinished_on: STEVESPC\n",
    "no claim here: nobody worked here"
  )

  -- without an open file to write into, the claim (all that knows the machine) stays
  local gone = new("Gone")
  claim(gone)
  local gone_path = root .. "/" .. gone:gsub("/", "/ROADMAP/tasks/", 1) .. ".md"
  local gone_text = H.read(gone_path)
  vim.fn.delete(gone_path)
  local kept = run({ "unclaim", gone, "--by=chat", "--worked" })
  eq(kept.code, 1)
  has(kept.err, "not in this checkout")
  ok(claims.read(root, gone) ~= nil, "nothing was given back")
  H.write(gone_path, gone_text)
  local claim_text = H.read(claims.path(root, gone))
  assert(finish(gone))
  H.write(claims.path(root, gone), claim_text)
  kept = run({ "unclaim", gone, "--by=chat", "--worked" })
  eq(kept.code, 1)
  has(kept.err, "worked_on=<name>")

  -- said by hand, wrong names refused before anything is written
  local said = new("Said")
  local r = run({ "done", said, "--worked-on=10.0.0.7", "--no-next" })
  ok(r.code ~= 0, "an address is refused")
  has(r.err, "10.0.0.7")
  ok(scan.find_done(said, { root = root }) == nil, "and nothing was finished")
  r = run({ "done", said, "--worked-on=Pi,OHANA", "--finished-on=laptop", "--no-next" })
  eq(r.code, 0, r.err)
  has(text_of(said), "worked_on: [Pi, OHANA]\nfinished_on: laptop\n")
  r = run({ "set", said, "worked_on=[pi]", "finished_on=OHANA" })
  eq(r.code, 0, r.err)
  has(text_of(said), "worked_on: [pi]\nfinished_on: OHANA\n", "added later, in place")
  ok(run({ "set", said, "finished_on=1.2.3.4" }).code ~= 0, "an address is refused there too")
  has(run({ "show", said }).out, "OHANA")

  -- reopened: finished nowhere, still worked on there
  local back = new("Back")
  claim(back)
  assert(finish(back))
  assert(mutate.reopen(back, o))
  local again = H.read(root .. "/" .. back:gsub("/", "/ROADMAP/tasks/", 1) .. ".md")
  has(again, "worked_on: [STEVESPC]\n")
  lacks(again, "finished_on")
  on("OHANA")
  claim(back)
  assert(finish(back))
  has(text_of(back), "worked_on: [STEVESPC, OHANA]\n")
  has(text_of(back), "finished_on: OHANA\n")

  -- the write door
  local door = new("Door")
  local function door_done(extra, dry)
    local pv = call("done_preview", { id = door })
    return ops.run({
      dry_run = dry,
      ops = { vim.tbl_extend("force", { op = "done", id = door, confirm = pv.confirm }, extra) },
    }, { root = root, today = TODAY })
  end
  has(vim.inspect(door_done({ finished_on = "1.2.3.4" })), "invalid_argument")
  has(
    vim.inspect(door_done({ worked_on = { "1.2.3.4" } }, true)),
    "invalid_argument",
    "a dry run too"
  )
  door_done({ worked_on = { "Pi" } })
  has(text_of(door), "worked_on: [Pi]\nfinished_on: OHANA\n")

  -- ── who counts where ───────────────────────────────────────────────────────
  vim.fn.delete(root, "rf")
  root = F.vault(H)
  o.root = root
  local function filed(area, stem, extra)
    H.write(
      root .. "/" .. area .. "/Backlog/TASKS/" .. stem .. ".md",
      F.text(F.meta(stem:sub(12), "done", extra))
    )
  end
  local made = { "created", "2026-12-24" }
  filed(
    "lib.nvim",
    "2026-12-24_a",
    { made, { "worked_on", "[StevesPC]" }, { "finished_on", "StevesPC" } }
  )
  filed(
    "lib.nvim",
    "2026-12-25_b",
    { made, { "worked_on", "[STEVESPC, OHANA]" }, { "finished_on", "OHANA" } }
  )
  filed(
    "lib.nvim",
    "2026-12-25_c",
    { made, { "worked_on", "[STEVESPC]" }, { "finished_on", "STEVESPC" } }
  )
  filed("cascade.nvim", "2026-12-25_d", { made, { "finished_on", "OHANA" } })
  filed("cascade.nvim", "2026-12-25_e", { made })
  filed(
    "cascade.nvim",
    "2026-12-20_f",
    { made, { "worked_on", "[Pi]" }, { "finished_on", "10.0.0.7" } }
  )

  local WINDOW = { since = "2026-12-24", ["until"] = "2026-12-25" }
  local function ids(machine)
    local doc = call("finished", vim.tbl_extend("force", WINDOW, { machine = machine }))
    local out = vim.tbl_map(function(i)
      return i.slug
    end, doc.items)
    table.sort(out)
    eq(doc.total, #out)
    return table.concat(out)
  end
  eq(ids(nil), "abcde")
  eq(ids({ "stevespc" }), "abc", "two spellings, one machine")
  eq(ids({ "OHANA" }), "bd", "worked on it, or known only by the finish")
  eq(ids({ "OHANA", "none" }), "bde")
  eq(ids({ "none" }), "e")
  eq(ids({ "nobody" }), "")
  eq(call("finished", { machine = { "10.0.0.7" } }).code, "invalid_argument")
  local listed = run({ "list", "--done", "--machine=ohana", "--format=ids" })
  eq(listed.out, "cascade.nvim/d\nlib.nvim/b\n", listed.err)
  eq(run({ "list", "--machine=ohana" }).code, 2, "an open task was finished nowhere")

  -- the entry names both, and never what is no name
  local by = {}
  for _, item in ipairs(call("finished", {}).items) do
    by[item.slug] = item
  end
  eq({ by.b.worked_on, by.b.finished_on }, { { "STEVESPC", "OHANA" }, "OHANA" })
  eq({ by.e.worked_on, by.e.finished_on }, {})
  eq(by.f.finished_on, nil, "an address written by hand is not handed on")
  local whole = call("task", { id = "lib.nvim/b", finished = true }).task
  eq({ whole.worked_on, whole.finished_on }, { { "STEVESPC", "OHANA" }, "OHANA" })

  -- the figures of a day: finished is narrowed, the balance is not (a made task belongs to no machine)
  local all = call("activity", WINDOW).total
  local some = call("activity", vim.tbl_extend("force", WINDOW, { machine = { "OHANA" } })).total
  eq({ all.finished, all.finished_all }, { 5 })
  eq({ some.finished, some.finished_all, some.balance }, { 2, 5, all.balance })
  eq(some.lead_days.count + some.lead_days.missing, 2)
  eq(call("activity", { by = "session", machine = { "OHANA" } }).code, "invalid_argument")

  -- ── the document of the machines ───────────────────────────────────────────
  local open_id = new("Runs")
  claim(open_id, { on = "Pi" })
  on("ohana")
  local doc = call("machines", WINDOW)
  eq(doc.kind, "tasks.machines", vim.inspect(doc))
  eq({ doc.total, doc.claims_shared }, { 5, false }, "a task of two machines is one task")
  local rows = {}
  for _, m in ipairs(doc.machines) do
    rows[#rows + 1] = { m.name, m.here or false, m.finished, m.by_finish, m.closed, #m.claims }
  end
  eq(rows, {
    { "STEVESPC", false, 3, 0, 2, 0 },
    { "OHANA", true, 2, 1, 2, 0 },
    { "Pi", false, 0, 0, 0, 1 },
  }, "a machine without a task in the window is there")
  eq(doc.machines[1].days, {
    { day = "2026-12-24", count = 1 },
    { day = "2026-12-25", count = 2 },
  })
  eq(
    doc.machines[2].areas,
    { { area = "cascade.nvim", count = 1 }, { area = "lib.nvim", count = 1 } }
  )
  eq(doc.machines[1].last, { id = "lib.nvim/b", title = "b", done = "2026-12-25" })
  eq(doc.machines[3].last.done, "2026-12-20", "of all days")
  eq({ doc.machines[3].claims[1].id, doc.machines[3].claims[1].title }, { open_id, "Runs" })
  eq({ doc.unknown.finished, doc.unknown.name }, { 1 })
  lacks(vim.json.encode(doc), "10.0.0.7")
  eq(#call("machines", { area = "cascade.nvim" }).machines, 2, "an area narrows all of it")
  local lines = run({ "machines", "--since=2026-12-24" })
  eq(lines.code, 0, lines.err)
  has(lines.out, "STEVESPC\t3\t0\t2\t0\t2026-12-25\tlib.nvim/b\n")
  has(lines.out, "none\t1\t0\t0\t0\t")
  ok(vim.tbl_contains(contract.CAPABILITIES, "machines"), "capability machines")

  -- a routine starts its next round with neither
  local rid = new("Round")
  assert(
    mutate.set(rid, { ["repeat"] = "1w", due = TODAY, worked_on = "Pi", finished_on = "Pi" }, o)
  )
  local flow = assert(require("tasks_nvim.done_flow").run(rid, o))
  has(text_of(rid), "finished_on: ohana\n")
  local round = H.read(flow.next_round.path)
  lacks(round, "worked_on")
  lacks(round, "finished_on")

  vim.env.TASKS_MACHINE = saved
end
