-- TESTS/tasks_started_spec.lua -- the day a task was begun (capability `started`): the first change to `doing`
-- (`set status=doing`) writes `started: <today>` and nothing writes it again; a claim writes no task file, so the finish
-- of a claimed task writes the day its claim began (when none is written yet); a task made as `doing`
-- is begun the day it is made; `reopen` leaves it; a person may set it by hand; the open entry and the finished entry
-- of `tasks-export/1` carry it.
-- @scans-data: the folders it lists are the fixture vault in the temp folder

---@diagnostic disable: need-check-nil
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local claims = require("tasks_nvim.claims")
  local contract = require("tasks_nvim.contract")
  local mutate = require("tasks_nvim.mutate")
  local scan = require("tasks_nvim.scan")

  local root = F.vault(H)
  local DAY1, DAY2, DAY3 = "2026-12-01", "2026-12-03", "2026-12-05"
  local function task(slug, status, extra)
    F.task(H, root, "lib.nvim", slug, F.meta(slug, status or "open", extra))
    return "lib.nvim/" .. slug
  end
  local function opts(today, extra)
    return vim.tbl_extend("force", { root = root, today = today, index = false }, extra or {})
  end
  local function started(id)
    local t = assert(scan.find(id, { root = root }))
    return t.started
  end

  ok(vim.tbl_contains(contract.CAPABILITIES, "started"), "capability started")

  -- ── a claim writes no task file; the finish writes the day the claim began ──
  local claimed = task("claimed")
  assert(
    claims.acquire(claimed, opts(DAY1, { by = "chat-1", for_ = "2h", now = DAY1 .. "T10:00:00Z" }))
  )
  eq(started(claimed), nil, "a claim writes no task file")
  -- a task begun by `set status=doing` keeps its day when it is claimed and finished later
  local begun = task("begun")
  assert(mutate.set(begun, { status = "doing" }, opts(DAY1)))
  assert(
    claims.acquire(begun, opts(DAY2, { by = "chat-1", for_ = "2h", now = DAY2 .. "T10:00:00Z" }))
  )
  assert(mutate.done(begun, opts(DAY3, { by = "chat-1" })))

  -- ── set status=doing ──
  local set_task = task("set-doing")
  local r = assert(mutate.set(set_task, { status = "doing" }, opts(DAY2)))
  eq(started(set_task), DAY2)
  -- the way back of the change puts the status back and leaves the day: it was begun
  assert(mutate.set(set_task, r.before, opts(DAY3)))
  eq(started(set_task), DAY2)
  assert(mutate.set(set_task, { status = "doing" }, opts(DAY3)))
  eq(started(set_task), DAY2, "doing again later: still the first day")
  -- another change of a task that is doing already writes nothing (an old task, doing before the engine knew it)
  local old = task("old-doing", "doing")
  assert(mutate.set(old, { status = "doing", prio = 1 }, opts(DAY3)))
  eq(started(old), nil, "not the first change to doing: no day is made up")
  assert(mutate.set(old, { prio = 2 }, opts(DAY3)))
  eq(started(old), nil)
  -- other status words begin nothing
  local blocked = task("blocked-one")
  assert(mutate.set(blocked, { status = "decision" }, opts(DAY2)))
  eq(started(blocked), nil, "decision is not doing")
  -- a dry run writes nothing
  local dry = task("dry")
  local d = assert(mutate.set(dry, { status = "doing" }, opts(DAY2, { dry_run = true })))
  ok(d.changed, "a dry run says it would change")
  eq(started(dry), nil)

  -- ── by hand ──
  local hand = task("by-hand")
  assert(mutate.set(hand, { started = "2026-11-20" }, opts(DAY2)))
  eq(started(hand), "2026-11-20", "a person may write the day")
  assert(mutate.set(hand, { status = "doing" }, opts(DAY3)))
  eq(started(hand), "2026-11-20", "a day written by hand is kept")
  local both = task("both")
  assert(mutate.set(both, { status = "doing", started = "2026-11-30" }, opts(DAY3)))
  eq(started(both), "2026-11-30", "a day given with the change wins")
  local _, bad = mutate.set(both, { started = "soon" }, opts(DAY3))
  ok(bad, "started is a day")
  -- `check` knows the field: a word that is no day in a file is `bad-date`
  local parsed = require("tasks_nvim.model").parse_text(
    "---\ntitle: X\nstatus: open\nstarted: soon\n---\n",
    { path = "x.md", area = "lib.nvim", slug = "x", location = "roadmap" }
  )
  ok(vim.tbl_contains(parsed.error_codes, "bad-date"), vim.inspect(parsed.error_codes))

  -- ── made as doing ──
  local made = assert(mutate.new("lib.nvim", {
    root = root,
    today = DAY2,
    title = "Made as doing",
    status = "doing",
    index = false,
  }))
  eq(started(made.id), DAY2, "a task made as doing is begun the day it is made")
  local made_open = assert(mutate.new("lib.nvim", {
    root = root,
    today = DAY2,
    title = "Made as open",
    index = false,
  }))
  eq(started(made_open.id), nil)

  -- ── the export: an open entry and a finished one ──
  local list = assert(contract.list({ limit = 100 }, { root = root }))
  local by_id = {}
  for _, item in ipairs(list.items) do
    by_id[item.id] = item
  end
  eq(by_id[set_task].started, DAY2)
  eq(by_id[made_open.id].started, nil, "absent when it never was begun")
  -- finished under its claim: the finish writes the day the claim began; reopened: the day stays
  assert(mutate.done(claimed, opts(DAY3, { by = "chat-1" })))
  local fin = assert(contract.finished({ limit = 100 }, { root = root }))
  local entry, begun_entry
  for _, item in ipairs(fin.items) do
    if item.id == claimed then
      entry = item
    elseif item.id == begun then
      begun_entry = item
    end
  end
  ok(entry, "the finished task is listed")
  eq(entry.started, DAY1, "the day of the claim")
  eq(begun_entry.started, DAY1, "a day already written is kept, not the claim's")
  assert(mutate.reopen(claimed, opts(DAY3)))
  eq(started(claimed), DAY1, "reopen leaves it")
end
