-- TESTS/tasks_vault_commit_gone_spec.lua -- `tasks commit` of a path that is gone and was never committed: a task made,
-- staged (`git add`) and then finished before it was committed. `done --commit` lists the old path beside the finished
-- file; it is in the shared staging area only, and the commit's own staging area (built from HEAD) does not know it.

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local cli = require("tasks_nvim.cli")
  local mutate = require("tasks_nvim.mutate")

  local root = vim.fs.normalize(F.vault(H))

  ---@param args string[]
  ---@return string stdout
  ---@return integer code
  local function git(args)
    local res = vim.system(vim.list_extend({ "git", "-C", root }, args), { text = true }):wait()
    return res.stdout or "", res.code
  end
  ---@param args string[]
  ---@return integer code
  ---@return string said
  local function run(args)
    local said = {}
    local function put(s)
      said[#said + 1] = s
    end
    local code =
      cli.run(vim.list_extend(vim.deepcopy(args), { "--vault=" .. root }), { out = put, err = put })
    return code, table.concat(said, "\n")
  end

  eq(select(2, git({ "init", "-q" })), 0, "git init")
  git({ "config", "core.autocrlf", "false" })
  git({ "config", "user.name", "t" })
  git({ "config", "user.email", "t@example.org" })
  git({ "config", "commit.gpgsign", "false" })
  local hooks = H.tmpdir() .. "/hooks"
  vim.fn.mkdir(hooks, "p")
  git({ "config", "core.hooksPath", hooks })
  git({ "add", "." })
  eq(select(2, git({ "commit", "-q", "-m", "seed" })), 0, "seed commit")

  local made =
    assert(mutate.new("lib.nvim", { root = root, today = F.TODAY, title = "Short lived" }))
  git({ "add", "--", "lib.nvim/ROADMAP/tasks/short-lived.md" })

  local code, said = run({ "done", made.id, "--commit" })
  eq(code, 0, said)
  local listed = git({ "ls-tree", "-r", "--name-only", "HEAD" })
  ok(listed:find("lib.nvim/Backlog/TASKS/", 1, true), "the finished file is committed: " .. listed)
  ok(not listed:find("short-lived.md\nlib.nvim/ROADMAP", 1, true))
  eq(
    git({ "status", "--porcelain", "--", "lib.nvim/ROADMAP/tasks" }),
    "",
    "and the old path is no longer staged"
  )

  -- a path nothing knows is still refused: a typo must not read as committed
  code, said = run({ "commit", "lib.nvim/ROADMAP/tasks/never-was.md", "--message=x" })
  eq(code, 1, said)
  ok(said:find("never-was.md", 1, true), said)

  -- only such a path: nothing to commit, and the staging area is left as it was
  local other = assert(mutate.new("lib.nvim", { root = root, today = F.TODAY, title = "Dropped" }))
  git({ "add", "--", "lib.nvim/ROADMAP/tasks/dropped.md" })
  ok(os.remove(other.path))
  code, said = run({ "commit", "lib.nvim/ROADMAP/tasks/dropped.md", "--message=x" })
  eq(code, 1, said)
  ok(said:find("nothing to commit", 1, true), said)
end
