-- TESTS/tasks_time_set_spec.lua -- changing a calendar entry: `tasks time set` (time, end, type, title, tags, note; an
-- empty value removes; `--dry-run`; what it refuses). Every name and time is invented.
-- @scans-data: the folders it lists are the fixture vault in the temp folder

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")

  local root = F.vault(H)
  local AREA = "lib.nvim"
  local TODAY = F.TODAY
  local DAY = "2026-10-05"
  local ID = AREA .. "/" .. DAY .. "#"
  local path = root .. "/" .. AREA .. "/TIME/" .. DAY .. ".md"

  local function day(...)
    H.write(path, "---\ndate: " .. DAY .. "\n---\n\n" .. table.concat({ ... }, "\n") .. "\n")
  end
  ---The entry lines of the day file, as they stand.
  local function lines()
    local out = {}
    for line in H.read(path):gmatch("[^\r\n]+") do
      if line:match("^%- ") or line:match("^  ") then
        out[#out + 1] = line
      end
    end
    return out
  end
  local cli = require("tasks_nvim.cli")
  local function run(...)
    local said, warned = {}, {}
    local argv = vim.list_extend({ "time" }, { ... })
    local code = cli.run(vim.list_extend(argv, { "--vault=" .. root, "--today=" .. TODAY }), {
      out = function(t)
        said[#said + 1] = t
      end,
      err = function(t)
        warned[#warned + 1] = t
      end,
    })
    return { code = code, out = table.concat(said), err = table.concat(warned) }
  end

  local function set(...)
    return run("set", ...)
  end

  -- ── time set: an open entry is closed ──
  day(
    "- 08:00-09:00 study_time: Read #x {source=demo key=k1 certainty=manual path=lib.nvim/way#a}",
    "- 13:00- work: Review #sap-100001"
  )
  local r = set(ID .. "2", "--end=14:30", "--dry-run")
  eq(r.code, 0, r.err)
  has(r.out, "would_change\t" .. ID .. "2")
  eq(lines()[2], "- 13:00- work: Review #sap-100001", "a dry run writes nothing")
  r = set(ID .. "2", "--end=14:30")
  eq(r.code, 0, r.err)
  has(r.out, "changed\t" .. ID .. "2")
  eq(r.err, "", "it stayed where it was: no note")
  eq(lines(), {
    "- 08:00-09:00 study_time: Read #x {source=demo key=k1 certainty=manual path=lib.nvim/way#a}",
    "- 13:00-14:30 work: Review #sap-100001",
  }, "closed; the entry of an unknown type is written back as it was")

  -- ── every field ──
  r = set(ID .. "2", "--title=Call", "--tags=a,b", "--note=One line", "--type=internal_call")
  eq(r.code, 0, r.err)
  eq(lines()[2], "- 13:00-14:30 internal_call: Call #a #b")
  eq(lines()[3], "  One line")
  r = set(ID .. "2", "--title=", "--tags=", "--note=")
  eq(r.code, 0, r.err)
  eq(lines()[2], "- 13:00-14:30 internal_call")
  eq(#lines(), 2, "the note is gone")
  r = set(ID .. "2", "--time=13:15-")
  eq(r.code, 0, r.err)
  eq(lines()[2], "- 13:15- internal_call", "open again")
  -- the first of the day now: the note names the new place
  r = set(ID .. "2", "--time=07:00-07:30")
  eq(r.code, 0, r.err)
  has(r.err, "note: the entry is now " .. ID .. "1")
  eq(lines()[1], "- 07:00-07:30 internal_call")
  r = set(ID .. "1", "--time=all-day", "--type=absence/sick")
  eq(r.code, 0, r.err)
  eq(lines()[1], "- all-day absence/sick")
  r = set(ID .. "1", "--type=vacation")
  eq(r.code, 0, r.err)
  eq(lines()[1], "- all-day vacation", "another type has no reason")

  -- ── what it refuses, without a write ──
  local before = H.read(path)
  for _, case in ipairs({
    { {}, "usage" },
    { { ID .. "1", "x" }, "usage" },
    { { ID .. "1" }, "nothing to change" },
    { { ID .. "1", "--title" }, "needs a value" },
    { { ID .. "1", "--time=13:00" }, "--time takes" },
    { { ID .. "1", "--time=" }, "--time takes" },
    { { ID .. "1", "--time=13:00-", "--end=14:00" }, "do not go together" },
    { { ID .. "1", "--end=" }, "--end takes" },
    { { ID .. "1", "--type=" }, "--type takes" },
    { { ID .. "1", "--type=work/sick" }, "only an absence has a reason" },
    { { ID .. "1", "--type=study_time" }, "type must be one of" },
    { { ID .. "1", "--reason=sick" }, "does not take --reason" },
    { { ID .. "1", "--end=14:00" }, "HH:MM" },
    { { AREA .. "/" .. DAY, "--title=x" }, "expected <area>" },
  }) do
    r = set(unpack(case[1]))
    eq(r.code, 2, vim.inspect(case))
    has(r.err, case[2])
  end
  -- the options of `set` are no silent extra of its siblings
  r = run("add", AREA, DAY, "15:00-16:00", "work", "--title=x")
  eq(r.code, 2)
  has(r.err, "--title belongs to time set")
  r = set(ID .. "9", "--title=x")
  eq(r.code, 1, "no such entry")
  has(r.err, "not_found")
  ok(H.read(path) == before, "nothing was written")

  -- ── what else stands in the frontmatter (written by hand, or by another editor) stays ──
  H.write(
    path,
    "---\ndate: "
      .. DAY
      .. "\nmood: fine\ntags:\n  - a\n  - b\n# a remark\nupdated: 2026-01-01\n---\n\n- 09:00-10:00 work: Kept\n"
  )
  r = set(ID .. "1", "--title=Changed")
  eq(r.code, 0, r.err)
  local kept = H.read(path)
  has(kept, "mood: fine\ntags:\n  - a\n  - b\n# a remark\n")
  has(kept, "updated: " .. TODAY)
  ok(not kept:find("2026-01-01", 1, true), "the old date of the change is replaced")
  r = run("remove", ID .. "1")
  eq(r.code, 0, r.err)
  has(H.read(path), "mood: fine", "the last entry goes, what else the file says stays")

  -- ── a checkout with CRLF endings keeps them, and a change that says nothing new writes nothing ──
  local crlf = ("---\ndate: " .. DAY .. "\nupdated: 2026-01-01\n---\n\n- 09:00-10:00 work: Same\n"):gsub(
    "\n",
    "\r\n"
  )
  H.write(path, crlf)
  r = set(ID .. "1", "--title=Same")
  eq(r.code, 0, r.err)
  ok(H.read(path) == crlf, "nothing to change: the file stays byte for byte")
  r = set(ID .. "1", "--title=Other")
  eq(r.code, 0, r.err)
  local after = H.read(path)
  has(after, "work: Other\r\n")
  ok(not after:gsub("\r\n", ""):find("[\r\n]"), "no mixed endings")
end
