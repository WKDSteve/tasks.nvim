-- TESTS/tasks_test_git_config_spec.lua -- the repositories of the specs do not read the machine's global git config
-- (TESTS/harness.lua): no global hook runs at their commits, no global setting decides a test.

return function(H)
  local res = vim.system({ "git", "config", "--global", "--list" }, { text = true }):wait()
  local seen = vim.split(vim.trim(res.stdout or ""), "\n", { plain = true })
  table.sort(seen)
  local want = { "core.fsync=none", "gc.auto=0", "maintenance.auto=false" }
  H.eq(seen, want, "a spec sees TESTS/gitconfig and nothing of the machine's")

  local R =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/vault_remote_fixture.lua")(H)
  local root, other = R.setup_remote()
  for name, dir in pairs({ root = root, other = other }) do
    H.eq(R.git(dir, { "config", "core.hooksPath" }), "", name .. ": no hooks folder from outside")
    H.eq(R.git(dir, { "config", "user.email" }), "t@example.org", name .. ": the fixture's author")
    H.eq(R.git(dir, { "config", "core.autocrlf" }), "false", name .. ": line endings stay")
    H.eq(R.git(dir, { "config", "commit.gpgsign" }), "false", name .. ": nothing is signed")
    H.eq(R.git(dir, { "rev-parse", "--abbrev-ref", "@{upstream}" }), "origin/main", name)
  end
end
