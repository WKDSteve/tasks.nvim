-- TESTS/tasks_time_log_spec.lua -- `time_log`: begin an entry at a time of the day, the running one ends there.
-- @scans-data (what it lists is a fixture vault in a temp folder)

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local ops = require("tasks_nvim.ops")
  local te = require("tasks_nvim.time_entries")

  local root = F.vault(H)
  local AREA, DAY = "lib.nvim", "2026-12-07"
  local file = ("%s/%s/TIME/%s.md"):format(root, AREA, DAY)
  local function run(op, today)
    local sent = vim.json.decode(vim.json.encode(op), { luanil = { object = false } })
    local res, err = ops.run({ ops = { sent } }, { root = root, today = today or DAY })
    ok(res, vim.inspect(err))
    return res.results[1]
  end
  local function log(more, today)
    return run(vim.tbl_extend("force", { op = "time_log", area = AREA, date = DAY }, more), today)
  end
  local function day(lines)
    H.write(
      file,
      ("---\ndate: %s\nupdated: %s\n---\n\n%s\n"):format(DAY, DAY, table.concat(lines, "\n"))
    )
    return H.read(file)
  end

  -- ── the short form ──
  local p = te.parse_log("9:30 Fall XY beginnen #sap-1 #a")
  eq(p.at, "09:30")
  eq(p.title, "Fall XY")
  eq(table.concat(p.tags, ","), "sap-1,a")
  eq(p.type, nil)
  eq(te.parse_log("Pause").type, "break")
  eq(te.parse_log("Pause").title, "")
  eq(te.parse_log("Pause planen").type, nil)
  eq(te.parse_log("start").title, "start")
  eq(te.parse_log("10:30"), nil)
  eq(te.parse_log("25:00 x"), nil)

  -- ── the open entry ends, the new one is open today; the undo gives the file back ──
  local before = day({ "- 09:00- work: Alt" })
  local r = log({ text = "10:30 Fall XY beginnen #sap-1" })
  ok(r.ok, vim.inspect(r))
  eq(r.id, AREA .. "/" .. DAY .. "#2")
  has(H.read(file), "- 09:00-10:30 work: Alt")
  has(H.read(file), "- 10:30- work: Fall XY #sap-1")
  local undone = run(r.inverse)
  ok(undone.ok, vim.inspect(undone))
  eq(H.read(file), before)
  eq(undone.inverse, nil)

  -- ── up to the next entry; a closed running entry is cut and restored ──
  before = day({ "- 09:00-11:00 work: Alt", "- 12:00-13:00 meeting: Spät" })
  r = log({ text = "Pause", at = "10:07" })
  ok(r.ok, vim.inspect(r))
  has(H.read(file), "- 09:00-10:00 work: Alt")
  has(H.read(file), "- 10:00-12:00 break")
  ok(run(r.inverse).ok)
  eq(H.read(file), before)

  -- ── nothing runs, another day: a quarter hour, no `previous` ──
  day({ "- 08:00-09:00 work: Alt" })
  r = log({ text = "14:00 X" }, "2026-12-08")
  ok(r.ok, vim.inspect(r))
  has(H.read(file), "- 14:00-14:15 work: X")
  eq(r.inverse.previous, nil)

  -- ── a dry run writes nothing ──
  before = day({ "- 09:00- work: Alt" })
  local res = ops.run(
    { ops = { { op = "time_log", area = AREA, date = DAY, text = "10:00 Y" } }, dry_run = true },
    { root = root, today = DAY }
  )
  ok(res and res.results[1].ok, vim.inspect(res))
  eq(H.read(file), before)

  -- ── `logged`: the preview says what would be written, the write says the same ──
  local function both(op, today)
    local dry = assert(ops.run({ ops = { op }, dry_run = true }, { root = root, today = today }))
    local wet = assert(ops.run({ ops = { op } }, { root = root, today = today }))
    ok(dry.results[1].ok and wet.results[1].ok, vim.inspect({ dry, wet }))
    eq(vim.json.encode(dry.results[1].logged), vim.json.encode(wet.results[1].logged))
    return vim.json.decode(vim.json.encode(wet.results[1].logged))
  end
  local line = { op = "time_log", area = AREA, date = DAY, text = "10:07 Fall XY beginnen #sap-1" }
  day({ "- 09:00- meeting: Alt" })
  ok(vim.deep_equal(both(line, DAY), {
    start = "10:00",
    open = true,
    type = "work",
    title = "Fall XY",
    tags = { "sap-1" },
    ended = { start = "09:00", ["end"] = "10:00", type = "meeting", title = "Alt" },
  }))
  day({ "- 12:00-13:00 work: Alt" })
  ok(vim.deep_equal(both({ op = "time_log", area = AREA, date = DAY, text = "10:00 Pause" }, DAY), {
    start = "10:00",
    ["end"] = "12:00",
    type = "break",
    title = "",
    tags = {},
  }))
  day({ "- 08:00-09:00 work: Alt" })
  eq(both(line, "2026-12-08")["end"], "10:15")

  -- ── with an end: rounded, the open entry ends, a longer one keeps the time after it ──
  local span = vim.tbl_extend("force", line, { ["end"] = "11:08" })
  day({ "- 09:00- work: Alt", "- 10:30-10:45 work: Kurz" })
  local spanned = both(span, DAY)
  eq(spanned["end"], "11:15")
  eq(spanned.ended["end"], "10:00")
  day({ "- 09:00-12:00 work: Alt" })
  eq(both(span, DAY).ended, nil)
  has(H.read(file), "- 09:00-12:00 work: Alt")
  has(H.read(file), "- 10:00-11:15 work: Fall XY #sap-1")
  day({ "- 09:00-11:00 work: Alt" })
  eq(both(span, DAY).ended["end"], "10:00")
  day({})
  eq(both(vim.tbl_extend("force", line, { ["end"] = "10:09" }), DAY)["end"], "10:15")
  eq(
    both(vim.tbl_extend("force", line, { text = "23:50 X", ["end"] = "24:00" }), DAY)["end"],
    "24:00"
  )
  for _, bad_end in ipairs({ "10:07", "09:00", "25:00", "x" }) do
    local refused = log({ text = "10:07 X", ["end"] = bad_end })
    eq(refused.ok, false)
    eq(refused.error.code, "invalid_argument")
  end

  -- ── an entry that began in this very minute keeps its beginning too ──
  day({ "- 10:05- work: Alt" })
  ok(log({ text = "10:05 Neu" }).ok)
  has(H.read(file), "- 10:05-10:15 work: Alt")

  -- ── rounding never puts the new entry before one that has begun already ──
  day({ "- 09:05- work: Alt" })
  ok(log({ text = "09:07 Neu" }).ok)
  has(H.read(file), "- 09:05-09:15 work: Alt")
  has(H.read(file), "09:15")
  day({ "- 09:00- work: Alt" })
  ok(log({ text = "09:07 Neu" }).ok)
  has(H.read(file), "- 09:00-09:15 work: Alt")
  before = day({ "- 09:00- work: Alt" })

  -- ── refused, and nothing is written ──
  local taken = log({ text = "09:00 Y" })
  eq(taken.ok, false)
  eq(taken.error.code, "conflict")
  eq(log({ text = "Y" }).ok, false)
  eq(log({ text = "10:00 Y", type = "nix" }).ok, false)
  eq(H.read(file), before)
  before = day({ "- 09:00-11:00 meeting: Termin {source=ics key=k sum=abc}" })
  local hand = log({ text = "10:00 Y" })
  eq(hand.ok, false)
  eq(hand.error.code, "conflict")
  eq(H.read(file), before)
  local bad = run({
    op = "time_remove",
    id = AREA .. "/" .. DAY .. "#1",
    previous = { n = 1, patch = { open = true } },
  })
  eq(bad.ok, false)
  eq(H.read(file), before)
end
