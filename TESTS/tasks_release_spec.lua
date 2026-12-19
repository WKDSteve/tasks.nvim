-- TESTS/tasks_release_spec.lua -- `release: [<repo>@<target>]` on a plan and a project (`tasks_nvim.release`): read,
-- judged by `check` (`release-bad`, `release-unknown-repo`), written by `plan-new` / `project-new` (`release`) and
-- `plan_set` / `project_set`, and exported in the snapshot (capability `release`).
-- @scans-data: the folders it lists are the fixture vault in the temp folder

---@diagnostic disable: need-check-nil
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local plans = require("tasks_nvim.plans")
  local check = require("tasks_nvim.check")
  local release = require("tasks_nvim.release")
  local ops = require("tasks_nvim.ops")
  local contract = require("tasks_nvim.contract")

  -- ── the words: a stage or an exact tag, nothing else ──
  for _, good in ipairs({ "major", "minor", "patch", "v0.1.0", "v12.3.45" }) do
    ok(release.is_want(good), good)
  end
  for _, bad in ipairs({ "Minor", "v1.2", "1.2.3", "v1.2.3-rc1", "latest", "", "v1.2.3.4" }) do
    ok(not release.is_want(bad), bad)
  end

  -- ── reading a plan and a project ──
  local function parse(value, kind)
    return plans.parse(
      "---\ntitle: P\nstatus: doing\nrelease: " .. value .. "\n---\n\nGoal.\n",
      { path = "/v/a/ROADMAP/plans/p.md", area = "a", kind = kind }
    )
  end
  local p = parse("[tasks.nvim@minor, appkit@v0.4.0]")
  ok(p.valid, table.concat(p.errors, "; "))
  eq(p.release, { { repo = "tasks.nvim", want = "minor" }, { repo = "appkit", want = "v0.4.0" } })
  eq(p.release_raw, { "tasks.nvim@minor", "appkit@v0.4.0" })
  local project = parse("[appkit@patch]", "project")
  ok(project.valid, table.concat(project.errors, "; "))
  eq(project.release, { { repo = "appkit", want = "patch" } }, "a project names it, too")
  eq(
    parse("appkit@major").release,
    { { repo = "appkit", want = "major" } },
    "a single text is a list of one"
  )
  eq(
    plans.parse("---\ntitle: P\nstatus: doing\n---\n\nGoal.\n", {
      path = "/v/a/ROADMAP/plans/p.md",
      area = "a",
    }).release,
    nil,
    "no field, no list"
  )
  for _, broken in ipairs({
    "[appkit]",
    "[appkit@huge]",
    "[appkit@v1.2]",
    "[@minor]",
    "[a b@minor]",
  }) do
    local f = parse(broken)
    ok(not f.valid, broken)
    eq(f.error_codes, { "release-bad" }, broken)
  end
  eq(parse("[appkit@minor, APPKIT@patch]").error_codes, { "release-bad" }, "a repository twice")
  eq(
    parse("[appkit@minor]", "path").error_codes,
    { "release-bad" },
    "a learning path names no release"
  )

  -- ── the vault: check ──
  local root = F.vault(H)
  local o = { root = root, today = F.TODAY }
  H.write(
    root .. "/commit-links.json",
    '{ "version": 1, "github": { "owner": ["appkit", "tasks.nvim"] } }'
  )
  local ship = assert(plans.new("lib.nvim", { root = root, today = F.TODAY, title = "Ship" }))
  local proj =
    assert(plans.new("lib.nvim", { root = root, today = F.TODAY, title = "Big", kind = "project" }))
  local function release_codes()
    local out = {}
    for _, f in ipairs(assert(check.run({ root = root })).findings) do
      if f.code:find("release", 1, true) then
        out[#out + 1] = (f.severity == "warn" and "warn:" or "") .. f.code .. " " .. tostring(f.id)
      end
    end
    table.sort(out)
    return out
  end
  eq(release_codes(), {}, "no field, no finding")

  local function set(id, op, value)
    return assert(ops.run({ ops = { { op = op, id = id, patch = { release = value } } } }, o)).results[1]
  end
  local r = set(ship.id, "plan_set", { "appkit@minor", "tasks.nvim@v0.2.0" })
  ok(r.ok, vim.inspect(r))
  eq(assert(plans.find(ship.id, { root = root })).release, {
    { repo = "appkit", want = "minor" },
    { repo = "tasks.nvim", want = "v0.2.0" },
  }, "plan_set writes and the file reads back")
  eq(release_codes(), {}, "known repositories, no finding")

  r = set(proj.id, "project_set", "appkit@patch")
  ok(r.ok, vim.inspect(r))
  eq(assert(require("tasks_nvim.projects").find(proj.id, { root = root })).release, {
    { repo = "appkit", want = "patch" },
  }, "project_set takes a text, too")

  -- a repository commit-links.json does not list: a warning on the plan and on the project
  ok(set(ship.id, "plan_set", { "unlisted@minor" }).ok)
  ok(set(proj.id, "project_set", { "Other@minor" }).ok)
  eq(release_codes(), {
    "warn:release-unknown-repo " .. proj.id,
    "warn:release-unknown-repo " .. ship.id,
  })
  -- no usable commit-links.json: nothing can be said, so nothing is
  H.write(root .. "/commit-links.json", "{ not json")
  eq(release_codes(), {}, "an unusable commit-links.json says nothing about the repositories")
  H.write(root .. "/commit-links.json", '{ "version": 1, "github": { "owner": ["appkit"] } }')

  -- the writes judge the form
  for _, bad in ipairs({
    { "appkit@huge" },
    { "appkit" },
    { "appkit@minor", "appkit@patch" },
    { "a/b@minor" },
  }) do
    local refused = set(ship.id, "plan_set", bad)
    eq(refused.ok, false, vim.inspect(bad))
    eq(refused.error.code, "invalid_argument", vim.inspect(bad))
  end
  ok(set(ship.id, "plan_set", vim.NIL).ok, "null removes the key")
  eq(assert(plans.find(ship.id, { root = root })).release, nil)

  -- a hand-written bad entry is a finding of check
  H.write(
    root .. "/lib.nvim/ROADMAP/plans/hand.md",
    "---\ntitle: Hand\nstatus: planning\nrelease: [appkit@sometime]\ncreated: 2026-10-03\nupdated: 2026-10-03\n---\n\nGoal.\n"
  )
  eq(release_codes(), {
    "release-bad lib.nvim/hand",
    "warn:release-unknown-repo " .. proj.id,
  })
  vim.fn.delete(root .. "/lib.nvim/ROADMAP/plans/hand.md")

  -- ── plan-new / project-new: --release / `release` ──
  local made = assert(plans.new("lib.nvim", {
    root = root,
    today = F.TODAY,
    title = "Made",
    release = "appkit@major,tasks.nvim@v1.0.0",
  }))
  eq(assert(plans.find(made.id, { root = root })).release, {
    { repo = "appkit", want = "major" },
    { repo = "tasks.nvim", want = "v1.0.0" },
  })
  local made_project = assert(plans.new("lib.nvim", {
    root = root,
    today = F.TODAY,
    title = "Made project",
    kind = "project",
    release = { "appkit@patch" },
  }))
  eq(assert(require("tasks_nvim.projects").find(made_project.id, { root = root })).release, {
    { repo = "appkit", want = "patch" },
  })
  local res, err =
    plans.new("lib.nvim", { root = root, today = F.TODAY, title = "Bad", release = "appkit@x" })
  eq(res, nil)
  ok(tostring(err):find("neither major, minor, patch", 1, true), err)
  res, err = plans.new(
    "lib.nvim",
    { root = root, today = F.TODAY, title = "Path", kind = "path", release = "appkit@minor" }
  )
  eq(res, nil)
  ok(tostring(err):find("no release", 1, true), err)
  local op = assert(ops.run({
    ops = {
      { op = "plan_new", area = "lib.nvim", title = "Via ops", release = { "appkit@minor" } },
    },
  }, o)).results[1]
  ok(op.ok, vim.inspect(op))

  -- ── the export: capability `release`, only where the file names some ──
  ok(vim.tbl_contains(contract.CAPABILITIES, "release"))
  ok(set(ship.id, "plan_set", { "appkit@minor" }).ok)
  local snap = assert(contract.snapshot(o))
  local by_id = {}
  for _, f in ipairs(snap.plans) do
    by_id[f.id] = f
  end
  eq(vim.deepcopy(by_id[ship.id].release), { { repo = "appkit", want = "minor" } })
  eq(by_id[made.id].release ~= nil, true)
  local without = assert(plans.new("lib.nvim", { root = root, today = F.TODAY, title = "Plain" }))
  snap = assert(contract.snapshot(o))
  for _, f in ipairs(snap.plans) do
    if f.id == without.id then
      eq(f.release, nil, "a plan without the field has none")
    end
  end
  local project_entry
  for _, f in ipairs(snap.projects) do
    if f.id == proj.id then
      project_entry = f
    end
  end
  eq(vim.deepcopy(project_entry.release), { { repo = "Other", want = "minor" } })
end
