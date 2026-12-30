-- TESTS/tasks_time_worklog_spec.lua -- the worklog fields of a calendar entry: a project (claim/slug), the case kind
-- (`sap`/`cs`) and the case flow (`handover`/`fts`). The line format both ways, the strict validation, the sum that stays
-- what it was for an entry without the fields (no forced migration), the write door (`time_add`, `time_set` to set and to
-- clear), and the rollup of `tasks.time_stats` per project and per case (kind + flow). Every name and time is invented.
-- @scans-data: the folders it lists are the fixture vault in the temp folder

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local api = require("tasks_nvim.api")
  local ops_mod = require("tasks_nvim.ops")
  local te = require("tasks_nvim.time_entries")

  local root = F.vault(H)
  local AREA = "lib.nvim"
  local function run(op)
    local doc, err = ops_mod.run({ ops = { op } }, { root = root, today = F.TODAY })
    assert(
      doc,
      "ops: " .. (type(err) == "table" and (err.message or vim.json.encode(err)) or tostring(err))
    )
    local r = doc.results[1]
    assert(r == nil or r.ok ~= false, "op: " .. vim.json.encode(r))
    return doc.results[1]
  end
  local function stats(params)
    local text = api.call("time_stats", { params = params }, { root = root, today = F.TODAY })
    return vim.json.decode(text), text
  end
  local function read_entry(id)
    local area, date = id:match("^(.-)/(%d%d%d%d%-%d%d%-%d%d)#%d+$")
    local n = tonumber(id:match("#(%d+)$"))
    local day = te.from_file(te.day_path(root, area, date), { area = area, date = date })
    return day.entries[n]
  end

  -- ── the line format, both ways ──
  local line =
    "- 09:00-10:00 online_meeting: XDU standup {project=xdu-migration case_kind=sap case_flow=fts}"
  local e = assert(te.parse_line(line))
  eq(e.project, "xdu-migration")
  eq(e.case_kind, "sap")
  eq(e.case_flow, "fts")
  eq(te.entry_line(e), line, "the line reads back as it was written")

  -- a known attribute with a value the engine does not take is a hard error, not an unknown attribute
  local _, err_kind, code_kind = te.parse_line("- 09:00-10:00 work {case_kind=foo}")
  ok(err_kind ~= nil and code_kind == "time-bad-attr", "an unknown case_kind is refused")
  local _, _, code_flow = te.parse_line("- 09:00-10:00 work {case_flow=weekly}")
  eq(code_flow, "time-bad-attr", "an unknown case_flow is refused")

  -- ── strict validation ──
  local good = assert(te.validate({
    start = "09:00",
    ["end"] = "10:00",
    type = "work",
    project = "xdu-migration",
    case_kind = "cs",
    case_flow = "handover",
  }))
  eq(good.project, "xdu-migration")
  eq(good.case_kind, "cs")
  eq(good.case_flow, "handover")
  local _, bad_project =
    te.validate({ start = "09:00", ["end"] = "10:00", type = "work", project = "has space" })
  ok(bad_project and bad_project:find("project"), "a project with a blank is refused")
  local _, bad_flow =
    te.validate({ start = "09:00", ["end"] = "10:00", type = "work", case_flow = "nope" })
  ok(bad_flow and bad_flow:find("case_flow"), "an unknown case_flow is refused by validate")

  -- ── the sum: stable without the fields, different once a project is named (no forced migration) ──
  local plain = assert(te.parse_line("- 09:00-10:00 work: Call"))
  local plain_again = assert(te.parse_line("- 09:00-10:00 work: Call"))
  eq(
    te.sum_of(plain),
    te.sum_of(plain_again),
    "the sum of an entry without the fields is unchanged"
  )
  ok(te.sum_of(plain) ~= te.sum_of(good), "a project changes the sum")

  -- ── the write door: add with the fields, then change and clear them ──
  local added = run({
    op = "time_add",
    area = AREA,
    date = "2027-02-03",
    entry = {
      start = "09:00",
      ["end"] = "11:00",
      type = "online_meeting",
      title = "XDU cutover",
      project = "xdu-migration",
      case_kind = "sap",
      case_flow = "handover",
    },
  })
  ok(added.ok, "time_add accepts the fields")
  local back = read_entry(added.id)
  eq(back.project, "xdu-migration")
  eq(back.case_kind, "sap")
  eq(back.case_flow, "handover")

  -- change the flow and the project, and clear the case kind with a JSON null
  run({
    op = "time_set",
    id = added.id,
    patch = { project = "xdu-rollout", case_flow = "fts", case_kind = vim.NIL },
  })
  local changed = read_entry(added.id)
  eq(changed.project, "xdu-rollout", "the project changed")
  eq(changed.case_flow, "fts", "the flow changed")
  eq(changed.case_kind, nil, "the case kind was cleared")
  ok(changed.title == "XDU cutover", "a field the patch did not name stays")

  -- ── the rollup of tasks.time_stats, per project and per case ──
  run({
    op = "time_add",
    area = AREA,
    date = "2027-02-04",
    entry = {
      start = "13:00",
      ["end"] = "14:00",
      type = "customer_call",
      title = "XDU test",
      project = "xdu-rollout",
      case_kind = "cs",
      case_flow = "fts",
    },
  })
  run({
    op = "time_add",
    area = AREA,
    date = "2027-02-05",
    entry = {
      start = "08:00",
      ["end"] = "08:30",
      type = "work",
      title = "notes",
      project = "other",
    },
  })
  local d = stats({ since = "2027-02-01", ["until"] = "2027-02-28" })
  eq(d.kind, "tasks.time_stats")
  -- projects: xdu-rollout 120 min + 60 min = 180, most minutes first; other 30
  eq(#d.projects, 2, "two projects, the entry without one is in no row")
  eq(d.projects[1].project, "xdu-rollout")
  eq(d.projects[1].minutes, 180)
  eq(d.projects[1].count, 2)
  eq(d.projects[2].project, "other")
  eq(d.projects[2].minutes, 30)
  -- a project row keeps the minutes per type, as the tags do
  local by_type = {}
  for _, s in ipairs(d.projects[1].by_type) do
    by_type[s.type] = s.minutes
  end
  eq(by_type.online_meeting, 120)
  eq(by_type.customer_call, 60)
  -- cases: one row per kind and flow; here only cs/fts (the sap entry lost its kind above)
  eq(#d.cases, 1)
  eq(d.cases[1].case_kind, "cs")
  eq(d.cases[1].case_flow, "fts")
  eq(d.cases[1].minutes, 60)
end
