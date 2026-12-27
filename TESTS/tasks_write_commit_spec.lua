-- TESTS/tasks_write_commit_spec.lua -- `new`, `path-new`, `plan-close` and `project-close` take `--commit` as `done`
-- does: what the command wrote in the vault is committed at once from a staging area of its own (`tasks commit`);
-- without `--commit` one line `commit-paths` lists it. Files another session left in the tree, changed, staged or new,
-- stay out either way. `reopen` is in tasks_write_commit_reopen_spec.lua.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local W =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/write_commit_fixture.lua")(H)
  local root, area, git, run, head, head_files = W.root, W.area, W.git, W.run, W.head, W.head_files
  local listed, any, no_foreign = W.listed, W.any, W.no_foreign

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
  ok(
    any(paths, "lib.nvim/ROADMAP/milestones/plan-lone.md"),
    "plan-close: the milestone it made: " .. table.concat(paths, ",")
  )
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

  local status = W.foreign_untouched()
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
