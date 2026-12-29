-- TESTS/tasks_path_due_spec.lua -- the day a learning path is aimed at (`due:`, capability `path_due`): read, written by
-- `path_set` with its inverse, refused when it is no day; the days left and the hours a week until then; the revision
-- that follows the day; whether a forecast ends in time.
-- @scans-data: the spec lists its fixture vault in the temp folder only

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local contract = require("tasks_nvim.contract")
  local path_due = require("tasks_nvim.path_due")
  local ops_mod = require("tasks_nvim.ops")
  local check = require("tasks_nvim.check")

  local root = F.vault(H)
  local A = "lib.nvim"
  local file = root .. "/" .. A .. "/ROADMAP/paths/dex.md"
  local function put(head, points)
    H.write(
      file,
      "---\ntitle: DEX\nstatus: doing\n"
        .. head
        .. "created: 2026-12-01\nupdated: 2026-12-01\n---\n\n## Lernpunkte\n\n"
        .. points
    )
  end
  local HOURS =
    "- [ ] Eins {h=4-6} {done_h=1} {#eins}\n- [x] Zwei {h=3} {#zwei}\n- [ ] Drei {h=11} {#drei}\n"
  ---@param today string
  local function read(today)
    local doc = assert(contract.path(A .. "/dex", { root = root, today = today }))
    local list = assert(contract.paths({}, { root = root, today = today }))
    local entry
    for _, p in ipairs(list.items) do
      entry = p.id == A .. "/dex" and p or entry
    end
    eq(entry.due_plan, doc.path.due_plan, "both documents say the same")
    eq(entry.due, doc.path.due)
    return doc.path, doc.rev, list.rev
  end

  -- without a day nothing is said, and the revision does not follow the day
  put("", HOURS)
  local p, rev, list_rev = read("2026-12-22")
  eq(p.due, nil)
  eq(p.due_plan, nil)
  local _, same_rev, same_list = read("2026-12-23")
  eq({ same_rev, same_list }, { rev, list_rev })

  -- 14 to 16 open hours over two weeks
  put("due: 2027-01-05\n", HOURS)
  p, rev, list_rev = read("2026-12-22")
  eq(p.due, "2027-01-05")
  eq(p.due_plan, { in_days = 14, weekly_min = 7, weekly_max = 8 })
  local _, next_rev, next_list = read("2026-12-23")
  ok(next_rev ~= rev and next_list ~= list_rev, "another day, another document")
  -- less than a week, and the day itself: the whole rest, never more than there is
  eq(read("2027-01-03").due_plan, { in_days = 2, weekly_min = 14, weekly_max = 16 })
  eq(read("2027-01-05").due_plan, { in_days = 0, weekly_min = 14, weekly_max = 16 })
  -- passed: the days say so, nothing is asked for
  eq(read("2027-01-06").due_plan, { in_days = -1 })

  -- no hours planned: no figure, not 0 (hours only noted are no plan either)
  put("due: 2027-01-05\n", "- [ ] Eins {#eins}\n")
  eq(read("2026-12-22").due_plan, { in_days = 14 })
  put("due: 2027-01-05\n", "- [ ] Eins {done_h=2} {#eins}\n")
  eq(read("2026-12-22").due_plan, { in_days = 14 })

  -- a day that is none: a fault of the file, no day of the path
  put("due: bald\n", HOURS)
  p = read("2026-12-22")
  eq(p.due, nil)
  eq(p.due_plan, nil)
  eq(p.valid, false)
  local codes = {}
  for _, f in ipairs(assert(check.run({ root = root, area = A, today = "2026-12-22" })).findings) do
    codes[#codes + 1] = f.code
  end
  ok(vim.tbl_contains(codes, "bad-date"), vim.inspect(codes))

  -- written by `path_set`, with the way back
  put("", HOURS)
  local function run(patch)
    return ops_mod.run(
      { ops = { { op = "path_set", id = A .. "/dex", patch = patch } } },
      { root = root, today = "2026-12-22" }
    )
  end
  local res = assert(run({ due = "2027-01-05" })).results[1]
  eq(res.outcome, "changed", vim.inspect(res))
  has(H.read(file), "\ndue: 2027-01-05\n")
  local back = assert(run(res.inverse.patch)).results[1]
  eq(back.outcome, "changed", vim.inspect(back))
  eq(H.read(file):find("due:", 1, true), nil)
  for _, bad in ipairs({ "05.01.2027", "2027-02-30", "morgen" }) do
    local doc, err = run({ due = bad })
    local why = err or (doc.results[1] and doc.results[1].error) or doc.error
    eq(why and why.code, "invalid_argument", bad .. ": " .. vim.inspect(doc or err))
  end
  ok(vim.tbl_contains(contract.CAPABILITIES, "path_due"))

  -- whether a forecast ends by the day
  local lernbaum = require("tasks_nvim.lernbaum")
  local function outlook(fc, due, points)
    local tree = lernbaum.parse("## Lernpunkte\n\n" .. (points or "- [ ] Eins {h=4-6}\n"))
    return path_due.outlook({ due = due or "2027-01-19", tree = tree }, "2027-01-05", fc)
  end
  eq(outlook({ hours_min = 1, hours_max = 2 }), "in_time", "two weeks to the day")
  eq(outlook({ hours_min = 2, hours_max = 3 }), "tight")
  eq(outlook({ hours_min = 3, hours_max = 4 }), "late")
  eq(outlook({ hours_min = 3, hours_max = 4, points = 1 }), "late", "the hours come first")
  eq(outlook({ points = 2 }), "in_time")
  eq(outlook({ points = 1 }, "2027-01-01"), "late", "a day that has passed")
  eq(outlook(nil), nil)
  eq(outlook({}), nil)
  eq(path_due.outlook({}, "2027-01-05", { points = 1 }), nil, "no day")
  -- hours noted without a plan: the rest of 0 hours is no rest that is done, the points speak
  local noted = "- [ ] Eins {done_h=2}\n"
  eq(outlook({ hours_min = 0, hours_max = 0, points = 9 }, nil, noted), "late")
  eq(outlook({ hours_min = 0, hours_max = 0 }, nil, noted), nil)
end
