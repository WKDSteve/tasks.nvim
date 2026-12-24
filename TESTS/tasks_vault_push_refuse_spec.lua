-- TESTS/tasks_vault_push_refuse_spec.lua -- `tasks push`: a conflict in a file that is not generated ends it, the file is named.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local R =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/vault_remote_fixture.lua")(H)
  local F = R.F
  local git, run, setup_remote = R.git, R.run, R.setup_remote

  -- A conflict in a file that is not generated: nothing is pushed, the file is named -------------------------------
  do
    local root, other, bare = setup_remote()
    local before = git(bare, { "rev-parse", "main" })
    H.write(root .. "/lib.nvim/ROADMAP/tasks/keep.md", F.text(F.meta("Keep mine", "open")))
    git(root, { "commit", "-q", "-am", "edit keep" })
    H.write(other .. "/lib.nvim/ROADMAP/tasks/keep.md", F.text(F.meta("Keep theirs", "open")))
    git(other, { "commit", "-q", "-am", "edit keep elsewhere" })
    git(other, { "push", "-q", "origin", "main" })
    local theirs = git(bare, { "rev-parse", "main" })
    local code, said = run(root, { "push" })
    eq(code, 1, "refused: " .. said)
    ok(said:find("lib.nvim/ROADMAP/tasks/keep.md", 1, true), "names the file: " .. said)
    eq(git(bare, { "rev-parse", "main" }), theirs, "the remote is as the other session left it")
    ok(before ~= theirs, "(the other session did push)")
    eq(
      select(2, git(root, { "worktree", "list", "--porcelain" }):gsub("worktree ", "")),
      1,
      "worktree removed"
    )
  end
end
