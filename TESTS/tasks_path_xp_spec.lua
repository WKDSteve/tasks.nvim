-- TESTS/tasks_path_xp_spec.lua -- the XP of several points and the rewards of the levels of a path in one write: the
-- operation `path_xp` of tasks-ops/1 (`paths.set_xp`), all or nothing, and its inverse byte for byte.
-- @scans-data: the spec lists its fixture vault in the temp folder only

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, has = H.eq, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local ops = require("tasks_nvim.ops")
  local fsio = require("tasks_nvim.fsio")
  local TODAY = "2026-11-21"
  local root = F.vault(H)
  local file = root .. "/lib.nvim/ROADMAP/paths/px.md"
  local ID = "lib.nvim/px"
  local TEXT = table.concat({
    "---",
    "title: Px",
    "status: doing",
    "updated: " .. TODAY,
    "---",
    "",
    "## Lernpunkte",
    "",
    "- [ ] A {#a}",
    "  - [ ] A1 {#a1}",
    "  - [x] A2 {xp=5}",
    "- [ ] B",
    "",
    "## Level",
    "",
    "- [ ] 50 XP · Start · Badge assets/badges/s.png",
    "- [x] 90 % · Belohnung: Eis",
    "- [ ] Pfad fertig",
    "",
    "Mehr dazu.",
    "",
  }, "\n")
  H.write(file, TEXT)
  local function one(op, dry)
    op.op, op.id = "path_xp", op.id or ID
    local doc, err = ops.run({ ops = { op }, dry_run = dry }, { root = root, today = TODAY })
    eq(doc and doc.kind, "tasks.result", vim.inspect(err))
    return doc.results[1]
  end

  local change =
    { points = { a1 = 10, ["#3"] = 20, ["#4"] = 0 }, rewards = { ["1"] = "Tee", done = "Kino" } }
  local d = one(vim.deepcopy(change), true)
  eq({ d.ok, d.outcome, d.inverse }, { true, "would_change", nil })
  eq(H.read(file), TEXT, "a dry run writes nothing")

  local r = one(vim.tbl_extend("force", change, { if_match = fsio.etag(TEXT) }))
  eq({ r.ok, r.outcome, r.changed_ids }, { true, "changed", { ID } })
  local out = H.read(file)
  has(out, "  - [ ] A1 {xp=10} {#a1}\n  - [x] A2 {xp=20}\n- [ ] B {xp=0}\n")
  has(out, "- [ ] 50 XP · Start · Badge assets/badges/s.png · Belohnung: Tee\n")
  has(out, "- [x] 90 % · Belohnung: Eis\n- [ ] Pfad fertig · Belohnung: Kino\n\nMehr dazu.\n")
  eq(r.inverse.points, { a1 = "", ["#3"] = 5, ["#4"] = "" })
  eq(r.inverse.rewards, { ["1"] = "", done = "" })
  eq(one(vim.deepcopy(change)).outcome, "unchanged")
  -- what the inverse writes is the file as it was, and its own inverse brings the change back
  local back = one(vim.deepcopy(r.inverse))
  eq(back.outcome, "changed")
  eq(H.read(file), TEXT, "byte for byte")
  eq(one(vim.deepcopy(back.inverse)).outcome, "changed")
  eq(H.read(file), out)
  H.write(file, TEXT)

  -- one wrong entry refuses the whole: the right one beside it is not written
  for what, op in pairs({
    ["a parent"] = { points = { a = 5, a1 = 5 } },
    ["no such point"] = { points = { nowhere = 5, a1 = 5 } },
    ["a point named twice"] = { points = { a1 = 5, ["#2"] = 6 } },
    ["XP that are no whole number"] = { points = { a1 = 1.5 } },
    ["XP below 0"] = { points = { a1 = -1 } },
    ["XP as text"] = { points = { a1 = "5" } },
    ["no such level"] = { points = { a1 = 5 }, rewards = { ["3"] = "x" } },
    ["a level that is no number"] = { points = { a1 = 5 }, rewards = { first = "x" } },
    ["a reward granted already"] = { points = { a1 = 5 }, rewards = { ["2"] = "Auto" } },
    ["a reward that parts the line"] = {
      points = { a1 = 5 },
      rewards = { ["1"] = "a · Badge b.png" },
    },
    ["a reward of two lines"] = { points = { a1 = 5 }, rewards = { ["1"] = "a\n## Notizen" } },
    ["a reward with a line separator"] = {
      rewards = { ["1"] = "a" .. vim.fn.nr2char(0x2028) .. "b" },
    },
    ["a reward that is no text"] = { rewards = { ["1"] = 5 } },
    ["nothing"] = {},
    ["two empty maps"] = { points = vim.empty_dict(), rewards = vim.empty_dict() },
  }) do
    local bad = one(op)
    eq({ bad.ok, bad.error and bad.error.code }, { false, "invalid_argument" }, what)
    eq(H.read(file), TEXT, what .. ": nothing is written")
  end
  eq(one({ points = { a1 = 5 }, if_match = "sha256:0000000000000000" }).error.code, "conflict")
  eq(one({ id = "lib.nvim/nope", points = { a1 = 5 } }).error.code, "not_found")

  -- levels with problems are not written over; the XP alone are
  H.write(file, (TEXT:gsub("%- %[x%] 90 %%", "- [x] 200 %%")))
  eq(one({ rewards = { ["1"] = "Tee" } }).error.code, "invalid_argument")
  eq(one({ points = { a1 = 5 } }).outcome, "changed")
end
