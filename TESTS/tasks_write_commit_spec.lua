-- TESTS/tasks_write_commit_spec.lua -- `new`, `path-new`, `plan-close`, `project-close` and `reopen` take `--commit` as
-- `done` does: what the command wrote in the vault is committed at once from a staging area of its own (`tasks commit`);
-- without `--commit` one line `commit-paths` lists it. Files another session left in the tree, changed, staged or new,
-- stay out either way.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local index = require("tasks_nvim.index")
  local cli = require("tasks_nvim.cli")

  local root = F.vault(H)
  local area = "lib.nvim"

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
    local code = cli.run(
      vim.list_extend(vim.deepcopy(args), { "--vault=" .. root, "--today=" .. F.TODAY }),
      { out = put, err = put }
    )
    return code, table.concat(said, "\n")
  end
  ---@return string
  local function head()
    return vim.trim(git({ "rev-parse", "HEAD" }))
  end
  ---@return string[]
  local function head_files()
    local files =
      vim.split(vim.trim(git({ "show", "--name-only", "--no-renames", "--format=", "HEAD" })), "\n")
    table.sort(files)
    return files
  end
  ---@param said string
  ---@return string[]
  local function listed(said)
    local line = said:match("commit%-paths\t([^\n]*)")
    ok(line, "a commit-paths line: " .. said)
    local paths = vim.split(line, " ", { plain = true })
    table.sort(paths)
    return paths
  end
  ---@param list string[]
  ---@param needle string
  ---@return boolean
  local function any(list, needle)
    for _, p in ipairs(list) do
      if p:find(needle, 1, true) then
        return true
      end
    end
    return false
  end
  ---@param list string[]
  ---@param what string
  local function no_foreign(list, what)
    for _, p in ipairs(list) do
      ok(not p:find("foreign", 1, true), what .. ": no foreign file: " .. table.concat(list, ","))
      ok(not p:find("keep.md", 1, true), what .. ": not their edit: " .. table.concat(list, ","))
    end
  end
  ---@param kind "plans"|"projects"
  ---@param slug string
  ---@param extra? string
  local function container(kind, slug, extra)
    H.write(
      ("%s/%s/ROADMAP/%s/%s.md"):format(root, area, kind, slug),
      "---\ntitle: "
        .. slug
        .. "\nstatus: doing\nareas: [lib.nvim]\nphase_order: []\n"
        .. (extra or "")
        .. "created: 2026-01-01\nupdated: 2026-01-01\n---\n\nx\n"
    )
  end

  eq(select(2, git({ "init", "-q" })), 0, "git init")
  git({ "config", "core.autocrlf", "false" })
  git({ "config", "user.name", "t" })
  git({ "config", "user.email", "t@example.org" })
  git({ "config", "commit.gpgsign", "false" })

  F.task(H, root, area, "keep", F.meta("Keep", "open"))
  F.task(H, root, area, "back-one", F.meta("Back one", "open"))
  F.task(H, root, area, "back-two", F.meta("Back two", "open"))
  F.task(H, root, "cascade.nvim", "other", F.meta("Other", "open"))
  container("plans", "lone")
  container("projects", "bare")
  ok(index.write_all({ root = root }), "seed indexes")
  git({ "add", "." })
  eq(select(2, git({ "commit", "-q", "-m", "seed" })), 0, "seed commit")

  -- Another session: a staged new task, a changed task (tree only) and an untracked one.
  F.task(H, root, "cascade.nvim", "foreign-staged", F.meta("Foreign staged", "open"))
  git({ "add", "--", "cascade.nvim/ROADMAP/tasks/foreign-staged.md" })
  F.task(H, root, area, "foreign-new", F.meta("Foreign new", "open"))
  local keep_file = root .. "/lib.nvim/ROADMAP/tasks/keep.md"
  H.write(keep_file, H.read(keep_file) .. "\nTheir edit.\n")

  -- new: listed without --commit, committed with it.
  local before = head()
  local code, said = run({ "new", area, "Fresh one", "--slug=fresh" })
  eq(code, 0, said)
  local paths = listed(said)
  eq(table.concat(paths, ","), "lib.nvim/ROADMAP/tasks/fresh.md", "new: only its file")
  eq(head(), before, "new: nothing committed")
  code, said = run({ "new", area, "Fresh two", "--slug=fresh-two", "--commit" })
  eq(code, 0, said)
  ok(said:find("committed\t", 1, true), "new --commit says committed: " .. said)
  ok(not said:find("commit-paths", 1, true), "no list when it committed: " .. said)
  eq(
    table.concat(head_files(), ","),
    "lib.nvim/ROADMAP/TASKS.md,lib.nvim/ROADMAP/tasks/fresh-two.md",
    "new --commit: its file and the index"
  )
  eq(vim.trim(git({ "log", "-1", "--format=%s" })), "new: lib.nvim Fresh two", "default message")
  ok(
    not git({ "show", "HEAD:lib.nvim/ROADMAP/TASKS.md" }):find("foreign-new", 1, true),
    "the foreign task is not in the committed index"
  )

  -- path-new
  code, said = run({ "path-new", area, "Learn it", "--slug=learn-it" })
  eq(code, 0, said)
  paths = listed(said)
  eq(table.concat(paths, ","), "lib.nvim/ROADMAP/paths/learn-it.md", "path-new: only its file")
  git({ "rm", "-q", "--cached", "--ignore-unmatch", "--", "lib.nvim/ROADMAP/paths/learn-it.md" })
  vim.fn.delete(root .. "/lib.nvim/ROADMAP/paths/learn-it.md")
  code, said = run({ "path-new", area, "Learn it", "--slug=learn-it", "--commit" })
  eq(code, 0, said)
  ok(any(head_files(), "lib.nvim/ROADMAP/paths/learn-it.md"), "path-new --commit: the path")
  eq(vim.trim(git({ "log", "-1", "--format=%s" })), "path-new: lib.nvim Learn it")

  -- plan-close (listed) and project-close (committed)
  code, said = run({ "plan-close", "lib.nvim/lone" })
  eq(code, 0, said)
  paths = listed(said)
  ok(any(paths, "lone"), "plan-close: the plan's files: " .. table.concat(paths, ","))
  no_foreign(paths, "plan-close")
  ok(not any(paths, "fresh.md"), "plan-close: not the earlier new: " .. table.concat(paths, ","))
  before = head()
  code, said = run({ "project-close", "lib.nvim/bare", "--commit" })
  eq(code, 0, said)
  ok(head() ~= before, "project-close --commit committed: " .. said)
  local files = head_files()
  ok(any(files, "bare"), "project-close: the project's files: " .. table.concat(files, ","))
  ok(
    not any(files, "lone"),
    "project-close: not the plan closed before: " .. table.concat(files, ",")
  )
  no_foreign(files, "project-close")
  eq(vim.trim(git({ "log", "-1", "--format=%s" })), "project-close: lib.nvim/bare")

  -- reopen: a finish committed first, then brought back (listed, then committed with a message of its own)
  code, said = run({ "done", "lib.nvim/back-one", "--no-next", "--commit" })
  eq(code, 0, said)
  code, said = run({ "reopen", "lib.nvim/back-one" })
  eq(code, 0, said)
  paths = listed(said)
  ok(
    any(paths, "lib.nvim/ROADMAP/tasks/back-one.md"),
    "reopen: the task file: " .. table.concat(paths, ",")
  )
  ok(any(paths, "Backlog/TASKS/"), "reopen: the removed backlog file: " .. table.concat(paths, ","))
  no_foreign(paths, "reopen")
  code, said = run({ "done", "lib.nvim/back-two", "--no-next", "--commit" })
  eq(code, 0, said)
  code, said = run({ "reopen", "lib.nvim/back-two", "--commit", "--commit-message=back two" })
  eq(code, 0, said)
  eq(vim.trim(git({ "log", "-1", "--format=%s" })), "back two", "the message")
  files = head_files()
  ok(
    any(files, "lib.nvim/ROADMAP/tasks/back-two.md"),
    "reopen --commit: " .. table.concat(files, ",")
  )
  ok(
    not any(files, "back-one"),
    "reopen --commit: not the earlier reopen: " .. table.concat(files, ",")
  )
  no_foreign(files, "reopen --commit")

  -- The foreign work is untouched: staged stays staged, tree changes stay in the tree.
  eq(
    vim.trim(git({ "diff", "--cached", "--name-only" })),
    "cascade.nvim/ROADMAP/tasks/foreign-staged.md",
    "their staged file stays staged"
  )
  local status = git({ "status", "--porcelain", "-uall" })
  ok(status:find("lib.nvim/ROADMAP/tasks/keep.md", 1, true), "their edit is still uncommitted")
  ok(status:find("lib.nvim/ROADMAP/tasks/foreign-new.md", 1, true), "their new file too")
  ok(status:find("lib.nvim/ROADMAP/tasks/fresh.md", 1, true), "the listed new is not committed")

  -- --commit-message needs --commit, for every one of them; a failed command neither lists nor commits.
  for _, args in ipairs({
    { "reopen", "lib.nvim/keep" },
    { "new", area, "X" },
    { "path-new", area, "Y" },
    { "plan-close", "lib.nvim/none" },
    { "project-close", "lib.nvim/none" },
  }) do
    code = run(vim.list_extend(args, { "--commit-message=x" }))
    eq(code, 2, args[1] .. ": --commit-message needs --commit")
  end
  code, said = run({ "plan-close", "lib.nvim/none", "--commit" })
  eq(code, 1, said)
  ok(not said:find("commit-paths", 1, true), "a failed command lists nothing: " .. said)
end
