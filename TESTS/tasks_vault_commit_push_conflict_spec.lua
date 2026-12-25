-- TESTS/tasks_vault_commit_push_conflict_spec.lua -- `tasks commit <path>... --push` when another session changed the same task file: the push ends and names the file.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local R =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/vault_remote_fixture.lua")(H)
  local F = R.F
  local git, run = R.git, R.run

  local root, other = R.setup_remote()
  local keep = "lib.nvim/ROADMAP/tasks/keep.md"
  H.write(other .. "/" .. keep, F.text(F.meta("Keep theirs", "open")))
  git(other, { "commit", "-q", "-am", "edit keep elsewhere" })
  eq(select(2, git(other, { "push", "-q", "origin", "main" })), 0, "the other session pushes")
  H.write(root .. "/" .. keep, F.text(F.meta("Keep mine", "open")))
  local code, said = run(root, { "commit", keep, "--message=edit keep", "--push" })
  eq(code, 1, "a real conflict: " .. said)
  ok(said:find("conflict in " .. keep, 1, true), "names the file: " .. said)
end
