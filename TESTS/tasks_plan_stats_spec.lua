-- TESTS/tasks_plan_stats_spec.lua -- `tasks plan-stats`: the tasks a plan began with, those that came later, the
-- finished ones, per stage, from the git history of the vault; without a history the figures of today.
-- @scans-data: the spec lists its fixture vault in the temp folder only

---@diagnostic disable: need-check-nil
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local claims = require("tasks_nvim.claims")
  local cli = require("tasks_nvim.cli")
  local plan_history = require("tasks_nvim.plan_history")

  local root = F.vault(H)
  local AREA, PLAN = "lib.nvim", "lib.nvim/grow"

  local function git(dir, args, env)
    local res =
      vim.system(vim.list_extend({ "git", "-C", dir }, args), { text = true, env = env }):wait()
    eq(res.code, 0, "git " .. table.concat(args, " ") .. ": " .. tostring(res.stderr))
    return vim.trim(res.stdout or "")
  end
  ---Commit everything on a day (noon UTC: the same day in most zones, and every commit has the same hour).
  local function commit(day)
    git(root, { "add", "-A" })
    local at = day .. "T12:00:00Z"
    git(
      root,
      { "commit", "-q", "-m", "day " .. day },
      { GIT_AUTHOR_DATE = at, GIT_COMMITTER_DATE = at }
    )
  end
  local function put(rel, text)
    H.write(root .. "/" .. AREA .. "/" .. rel, text)
  end
  local function task(slug, plan, phase, status)
    local more = plan and { { "plan", plan } } or {}
    if phase then
      more[#more + 1] = { "phase", phase }
    end
    F.task(H, root, AREA, slug, F.meta(slug, status or "open", more))
  end
  local function run(args)
    local out = {}
    local function add(s)
      out[#out + 1] = s
    end
    local code = cli.run(vim.list_extend(args, { "--vault=" .. root }), { out = add, err = add })
    return { code = code, out = table.concat(out) }
  end
  local function figures(f)
    return { f.at_start, f.added, f.total, f.done, f.doing, f.open }
  end

  -- ── no repository: today's figures, and why there are no others ──
  put(
    "ROADMAP/plans/grow.md",
    "---\ntitle: Grow\nstatus: doing\nphase_order: [build, polish, ship]\n---\n\nGoal.\n"
  )
  task("one", PLAN, "build")
  local bare = assert(plan_history.of(PLAN, { root = root }))
  eq(bare.history, false)
  eq(bare.why, "the vault is in no git repository")
  eq(bare.start, nil)
  eq(figures(bare.figures), { nil, nil, 1, 0, 0, 1 })

  -- ── the start: a task before the plan had a file, and two in the commits of its day ──
  git(root, { "init", "-q", "-b", "main" })
  git(root, { "config", "user.name", "t" })
  git(root, { "config", "user.email", "t@example.org" })
  git(root, { "config", "commit.gpgsign", "false" })
  git(root, { "config", "core.autocrlf", "false" })
  git(root, { "config", "core.hooksPath", "/dev/null-no-hooks" })
  local plan_text = H.read(root .. "/" .. AREA .. "/ROADMAP/plans/grow.md")
  vim.fn.delete(root .. "/" .. AREA .. "/ROADMAP/plans/grow.md")
  commit("2026-03-01")
  put("ROADMAP/plans/grow.md", plan_text)
  task("two", '"[[grow]]"', "build")
  commit("2026-03-05")
  task("three", '"[[lib.nvim/grow]]"', "polish")
  task("other", "lib.nvim/grow-more")
  task("late-member")
  commit("2026-03-05")

  -- ── later: a new task, one that gets the plan now, one without a stage; a finished one keeps its day ──
  task("four", PLAN, "polish")
  task("late-member", PLAN, "extra")
  task("none", PLAN)
  local open_file = root .. "/" .. AREA .. "/ROADMAP/tasks/one.md"
  put("Backlog/TASKS/2026-03-09_one.md", (H.read(open_file):gsub("status: open", "status: done")))
  vim.fn.delete(open_file)
  commit("2026-03-09")
  task("two", '"[[grow]]"', "build", "doing")
  assert(claims.acquire("lib.nvim/four", { root = root, by = "somebody" }))

  local res = assert(plan_history.of(PLAN, { root = root }))
  eq(res.why, nil)
  eq(res.start, "2026-03-05")
  eq(res.finished, false)
  eq(figures(res.figures), { 3, 3, 6, 1, 2, 3 })
  local stages = {}
  for _, s in ipairs(res.stages) do
    stages[#stages + 1] = { s.phase, unpack(figures(s)) }
  end
  eq(stages, {
    { "build", 2, 0, 2, 1, 1, 0 },
    { "polish", 1, 1, 2, 0, 1, 1 },
    { "ship", 0, 0, 0, 0, 0, 0 },
    { "extra", 0, 1, 1, 0, 0, 1 },
    { "", 0, 1, 1, 0, 0, 1 },
  })

  -- ── what no commit has yet came today ──
  task("five", PLAN, "ship")
  eq(figures(assert(plan_history.of(PLAN, { root = root })).figures), { 3, 4, 7, 1, 2, 4 })
  vim.fn.delete(root .. "/" .. AREA .. "/ROADMAP/tasks/five.md")

  -- ── the command ──
  local text = run({ "plan-stats", PLAN })
  eq(text.code, 0, text.out)
  has(text.out, "start\t2026-03-05\n")
  has(text.out, "stage\tat start\tadded\ttotal\tdone\tdoing\topen\n")
  has(text.out, "polish\t1\t1\t2\t0\t1\t1\n")
  has(text.out, "(none)\t0\t1\t1\t0\t0\t1\n")
  has(text.out, "all\t3\t3\t6\t1\t2\t3\n")
  local doc = vim.json.decode(run({ "plan-stats", PLAN, "--format=json" }).out)
  eq(doc.id, PLAN)
  eq(doc.figures, res.figures)
  eq(#doc.stages, 5)
  eq(run({ "plan-stats", "lib.nvim/ghost" }).code, 1)
  eq(run({ "plan-stats" }).code, 2)
  eq(run({ "plan-stats", PLAN, "--format=xml" }).code, 2)

  -- ── a finished plan, and a clone whose history is cut off ──
  vim.fn.delete(root .. "/" .. AREA .. "/ROADMAP/plans/grow.md")
  put(
    "Backlog/FEATURES/2026-03-20_grow.md",
    (plan_text:gsub("status: doing", "status: done\nclosed_kind: plan"))
  )
  commit("2026-03-20")
  local done = assert(plan_history.of(PLAN, { root = root }))
  eq(done.finished, true)
  eq(done.start, "2026-03-05", "the day of its file while it was open")
  eq(done.stages, res.stages)

  local shallow = H.tmpdir() .. "/shallow"
  git(root, { "clone", "-q", "--depth=1", "file://" .. root, shallow })
  local cut = assert(plan_history.of(PLAN, { root = shallow }))
  eq(cut.history, false)
  ok(cut.why:find("shallow", 1, true), cut.why)
  has(run({ "plan-stats", PLAN }).out, "finished")
end
