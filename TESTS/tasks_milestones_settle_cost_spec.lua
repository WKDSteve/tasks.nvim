-- TESTS/tasks_milestones_settle_cost_spec.lua -- `milestones.settle` and the document `tasks.milestones` list a Backlog
-- folder once, however many finished members the milestones have, and still judge by what is on the disk: a second call
-- sees what changed in between. The document reads all tasks only for a member that counts them (a plan, a project).

---@diagnostic disable: need-check-nil

return function(H)
  local eq = H.eq
  local milestones = require("tasks_nvim.milestones")
  local collect = require("lib.nvim.fs.collect_recursive")
  local root = H.tmpdir()
  local MEMBERS = 12

  H.write(root .. "/a/ROADMAP/TASKS.md", "# a\n")
  local ids = {}
  for i = 1, MEMBERS do
    ids[i] = ("a/fertig-%02d"):format(i)
    H.write(
      ("%s/a/Backlog/TASKS/2026-01-01_fertig-%02d.md"):format(root, i),
      "---\ntitle: Fertig\nstatus: done\n---\n"
    )
  end
  H.write(root .. "/a/ROADMAP/tasks/offen.md", "---\ntitle: Offen\nstatus: open\n---\n")
  local function milestone(slug, includes)
    H.write(
      root .. "/a/ROADMAP/milestones/" .. slug .. ".md",
      ("---\ntitle: %s\nstatus: doing\nincludes: [%s]\n---\n"):format(
        slug,
        table.concat(includes, ", ")
      )
    )
  end
  milestone("eins", ids)
  milestone("zwei", vim.list_extend({ "a/offen" }, ids))

  local real, listed = collect.files, {}
  collect.files = function(dir, ...)
    local d = vim.fs.normalize(dir)
    listed[d] = (listed[d] or 0) + 1
    return real(dir, ...)
  end
  local function settle(opts)
    listed = {}
    local res =
      milestones.settle(vim.tbl_extend("force", { root = root, today = "2026-01-02" }, opts or {}))
    eq(res.notes, {})
    return res, listed[vim.fs.normalize(root) .. "/a/Backlog/TASKS"] or 0
  end
  local ran, failure = pcall(function()
    local res, times = settle({ dry_run = true })
    eq(res.reached, { "a/eins" })
    eq(times, 1, ("the folder is listed %d times for %d members"):format(times, MEMBERS))

    eq(settle().reached, { "a/eins" })
    vim.uv.fs_rename(
      root .. "/a/ROADMAP/tasks/offen.md",
      root .. "/a/Backlog/TASKS/2026-01-02_offen.md"
    )
    eq(settle().reached, { "a/zwei" }, "what was finished since is seen")
    vim.uv.fs_rename(
      root .. "/a/Backlog/TASKS/2026-01-02_offen.md",
      root .. "/a/ROADMAP/tasks/offen.md"
    )
    eq(settle().reopened, { "a/zwei" }, "and what was opened again")

    local contract = require("tasks_nvim.contract")
    local backlog, tasks = "/a/Backlog/TASKS", "/a/ROADMAP/tasks"
    local function document()
      listed = {}
      local doc = assert(contract.milestones({}, { root = root, today = "2026-01-02" }))
      local progress = {}
      for _, m in ipairs(doc.items) do
        progress[m.slug] = { m.progress.done, m.progress.total }
      end
      return progress,
        function(folder)
          return listed[vim.fs.normalize(root) .. folder] or 0
        end
    end
    local progress, count = document()
    eq(progress, { eins = { MEMBERS, MEMBERS }, zwei = { MEMBERS, MEMBERS + 1 } })
    eq(count(backlog), 1, "the document lists the Backlog once")
    eq(count(tasks), 0, "members that are tasks need no list of all tasks")

    -- a plan counts its tasks, a project those of its plans: the open and the finished ones are read for them
    H.write(root .. "/a/ROADMAP/projects/pro.md", "---\ntitle: Pro\nstatus: doing\n---\n")
    H.write(
      root .. "/a/ROADMAP/plans/plan.md",
      "---\ntitle: Plan\nstatus: doing\nproject: a/pro\n---\n"
    )
    H.write(
      root .. "/a/ROADMAP/tasks/im-plan.md",
      "---\ntitle: Im Plan\nstatus: open\nplan: a/plan\n---\n"
    )
    H.write(
      root .. "/a/Backlog/TASKS/2026-01-01_im-plan-fertig.md",
      "---\ntitle: Fertig im Plan\nstatus: done\nplan: a/plan\n---\n"
    )
    milestone("drei", { "a/plan" })
    milestone("vier", { "a/pro" })
    progress, count = document()
    eq(progress.drei, { 1, 2 }, "the plan counts its open and its finished task")
    eq(progress.vier, { 1, 2 }, "the project counts the tasks of its plan")
    eq(count(tasks), 1, "all tasks are read once for both")
  end)
  collect.files = real
  assert(ran, failure)
end
