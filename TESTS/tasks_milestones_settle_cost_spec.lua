-- TESTS/tasks_milestones_settle_cost_spec.lua -- `milestones.settle` lists a Backlog folder once, however many finished
-- members the milestones have, and still judges by what is on the disk: a second call sees what changed in between.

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
    -- once for the ids of what is finished, once for the files by name
    H.ok(times <= 2, ("the folder is listed %d times for %d members"):format(times, MEMBERS))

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
  end)
  collect.files = real
  assert(ran, failure)
end
