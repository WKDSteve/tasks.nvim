-- TESTS/tasks_write_commit_reopen_spec.lua -- `reopen` takes `--commit` as `done` does (tasks_write_commit_spec.lua has
-- the other commands): the task file and the removed backlog file are committed or listed, nothing of an earlier
-- `reopen` and nothing of another session.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local W =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/write_commit_fixture.lua")(H)
  local git, run, head_files = W.git, W.run, W.head_files
  local listed, any, no_foreign = W.listed, W.any, W.no_foreign

  -- reopen: a finish committed first, then brought back (listed, then committed with a message of its own)
  local code, said = run({ "done", "lib.nvim/back-one", "--no-next", "--commit" })
  eq(code, 0, said)
  code, said = run({ "reopen", "lib.nvim/back-one" })
  eq(code, 0, said)
  local paths = listed(said)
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
  local files = head_files()
  ok(
    any(files, "lib.nvim/ROADMAP/tasks/back-two.md"),
    "reopen --commit: " .. table.concat(files, ",")
  )
  ok(
    not any(files, "back-one"),
    "reopen --commit: not the earlier reopen: " .. table.concat(files, ",")
  )
  no_foreign(files, "reopen --commit")

  W.foreign_untouched()
end
