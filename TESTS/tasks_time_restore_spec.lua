-- TESTS/tasks_time_restore_spec.lua -- the undo of a removed or changed calendar entry brings back what the engine does
-- not know of it: a type word and attributes a newer engine wrote. A new entry cannot say either.
-- @scans-data (what it lists is a fixture vault in a temp folder)

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local ops = require("tasks_nvim.ops")

  local root = F.vault(H)
  local AREA, DAY = "lib.nvim", "2026-12-07"
  -- a request and its answer cross the contract as JSON
  local function run(op)
    local sent = vim.json.decode(vim.json.encode(op), { luanil = { object = false } })
    local res, err = ops.run({ ops = { sent } }, { root = root, today = DAY })
    ok(res, vim.inspect(err))
    return res.results[1]
  end

  local lines = {
    "- all-day study_day {way=a/b}",
    "- 08:00-09:00 study_time: Read #x {source=demo key=k1 certainty=manual sum=abc way=lib.nvim/way#a}",
    "  a note",
    "- 09:00-10:00 work {colour=red shape=round=ish colour=blue}",
    "- 10:00-11:00 training {path=lib.nvim/rust path=lib.nvim/go}",
    "- 11:00-12:00 training {path=Rust}",
    "- 13:00- study_time",
  }
  local original = ("---\ndate: %s\nupdated: %s\n---\n\n%s\n"):format(
    DAY,
    DAY,
    table.concat(lines, "\n")
  )
  local COUNT = 6
  for calendar, folder in pairs({ [""] = "TIME", ["STUDY/"] = "STUDY" }) do
    local file = ("%s/%s/%s/%s.md"):format(root, AREA, folder, DAY)
    local id = ("%s/%s%s"):format(AREA, calendar, DAY)
    H.write(file, original)

    -- ── removed and put back: every entry, byte for byte ──
    for n = 1, COUNT do
      local gone = run({ op = "time_remove", id = id .. "#" .. n })
      ok(gone.ok, vim.inspect(gone))
      ok(H.read(file) ~= original)
      local back = run(gone.inverse)
      ok(back.ok, vim.inspect(back))
      eq(back.id, id .. "#" .. n)
      eq(H.read(file), original, "entry " .. n)
    end

    -- ── another type and back; the attributes stay on the way ──
    for _, n in ipairs({ 1, 2, 6 }) do
      local set = run({ op = "time_set", id = id .. "#" .. n, patch = { type = "work" } })
      ok(set.ok, vim.inspect(set))
      eq(set.inverse.patch.unknown_type, true)
      local back = run(set.inverse)
      ok(back.ok, vim.inspect(back))
      eq(H.read(file), original, "entry " .. n)
    end
    -- a known type has no mark, a change of something else neither
    local set = run({ op = "time_set", id = id .. "#3", patch = { type = "travel" } })
    eq(set.inverse.patch.unknown_type, nil)
    ok(run(set.inverse).ok)
    eq(H.read(file), original)

    -- ── what is no undo is refused, and nothing is written ──
    local function entry(more)
      return vim.tbl_extend("force", { start = "15:00", ["end"] = "16:00", type = "work" }, more)
    end
    local cal = folder == "STUDY" and "study" or nil
    local function new(more)
      return { op = "time_add", area = AREA, date = DAY, calendar = cal, entry = entry(more) }
    end
    local function put(more)
      return { op = "time_add", id = id, entry = entry(more) }
    end
    local function change(patch)
      return { op = "time_set", id = id .. "#3", patch = patch }
    end
    for _, c in ipairs({
      { new({ type = "study_time" }), "type must be one of" },
      { new({ type = "study_time", unknown_type = true }), "unknown field 'unknown_type'" },
      { new({ extra = { "a=b" } }), "unknown field 'extra'" },
      { put({ type = "study_time" }), "type must be one of" },
      { put({ type = "No Word", unknown_type = true }), "type must be one of" },
      { put({ type = "study_time", unknown_type = false }), "unknown_type must be true" },
      { put({ extra = "a=b" }), "extra must be a list" },
      { put({ extra = { "a" } }), "extra must be a list" },
      { put({ extra = { 7 } }), "extra must be a list" },
      { put({ extra = { "a=b c=d" } }), "extra must be a list" },
      { put({ extra = { "a=b}" } }), "extra must be a list" },
      { put({ extra = { "a=b\n- 16:00-17:00 work" } }), "extra must be a list" },
      { put({ extra = { "source=demo" } }), "source has a field of its own" },
      { put({ extra = { "path=lib.nvim/rust" } }), "path has a field of its own" },
      { change({ type = "study_time" }), "type must be one of" },
      { change({ unknown_type = true }), "unknown_type goes with type" },
      { change({ extra = { "a=b" } }), "unknown field 'extra'" },
    }) do
      local r = run(c[1])
      eq(r.ok, false, vim.inspect(c[1]))
      eq(r.error.code, "invalid_argument")
      has(r.error.message, c[2])
      eq(H.read(file), original)
    end

    -- ── a line written by hand that a new entry could not say: put back all the same ──
    local by_hand = {
      "- 08:00-09:00 work: Key alone {key=abc certainty=likely sum=" .. ("a"):rep(70) .. "}",
      "- 09:00-10:00 work: Long note",
      "  " .. ("n"):rep(2500),
      "- 10:00-11:00 work: Long tag #" .. ("t"):rep(80),
      "- 11:00-12:00 work: A {b} c {colour=red}",
      "- 12:00-13:00 work: Blank lines",
      "  one",
      "",
      "",
      "    two",
      "",
      "  three",
    }
    local hand = ("---\ndate: %s\nupdated: %s\n---\n\n%s\n"):format(
      DAY,
      DAY,
      table.concat(by_hand, "\n")
    )
    H.write(file, hand)
    for n = 1, 5 do
      local gone = run({ op = "time_remove", id = id .. "#" .. n })
      ok(gone.ok, vim.inspect(gone))
      ok(H.read(file) ~= hand)
      local back = run(gone.inverse)
      ok(back.ok, vim.inspect(back))
      eq(H.read(file), hand, "by hand, entry " .. n)
    end
    for _, c in ipairs({
      { new({ key = "abc" }), "belong to an entry with a source" },
      { new({ note = ("n"):rep(2500) }), "note is longer than" },
      { new({ tags = { ("t"):rep(80) } }), "a tag holds" },
      { new({ title = "A {b} c", source = "demo" }), "title must be one line" },
      { put({ tags = { "a b" } }), "a tag holds" },
      { put({ title = "A {b} c" }), "would not read back" },
      { put({ title = "A\n- 16:00-17:00 work" }), "would not read back" },
    }) do
      local r = run(c[1])
      eq(r.ok, false, vim.inspect(c[1]))
      has(r.error.message, c[2])
      eq(H.read(file), hand)
    end

    -- ── two `path`: without the first the second is not the path of the entry ──
    H.write(file, original)
    local bare = run({ op = "time_set", id = id .. "#4", patch = { path = vim.NIL } })
    ok(bare.ok, vim.inspect(bare))
    has(H.read(file), "- 10:00-11:00 training\n")
    -- one that names no learning path is only an unknown attribute
    ok(run({ op = "time_set", id = id .. "#5", patch = { path = vim.NIL } }).ok)
    has(H.read(file), "- 11:00-12:00 training {path=Rust}\n")
    H.write(file, original)

    -- an undo sent by a client that knows neither field works as it did
    local plain = run(put({ title = "Plain" }))
    ok(plain.ok, vim.inspect(plain))
    has(H.read(file), "- 15:00-16:00 work: Plain\n")
  end
end
