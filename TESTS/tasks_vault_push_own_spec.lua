-- TESTS/tasks_vault_push_own_spec.lua -- `tasks push` without a sha: only own commits the remote does not have by patch.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local R =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/vault_remote_fixture.lua")(H)
  local F = R.F
  local git, run, setup_remote, add_task, remote_indexes_fresh =
    R.git, R.run, R.setup_remote, R.add_task, R.remote_indexes_fresh

  -- A local original of a commit already pushed by its sha, and another author's commit: left out ---------------
  do
    local root, other, bare = setup_remote()
    local first = add_task(root, "lib.nvim", "first")
    -- the remote moves first, so the push makes a new commit with the same patch
    add_task(other, "cascade.nvim", "elsewhere")
    git(other, { "push", "-q", "origin", "main" })
    local code, said = run(root, { "push", first, "--no-sync" })
    eq(code, 0, "push first: " .. said)
    git(root, { "fetch", "-q" })
    local _, anc = git(root, { "merge-base", "--is-ancestor", first, "origin/main" })
    ok(anc ~= 0, "(the local original is not on the remote, only its patch)")

    F.task(H, root, "lib.nvim", "guest", F.meta("guest", "open"))
    require("tasks_nvim.index").write_area("lib.nvim", { root = root })
    git(root, { "add", "--", "lib.nvim" })
    git(root, { "-c", "user.email=guest@example.org", "commit", "-q", "-m", "guest" })
    local guest = git(root, { "rev-parse", "HEAD" })
    local second = add_task(root, "cascade.nvim", "second")

    code, said = run(root, { "push", "--dry-run" })
    eq(code, 0, said)
    ok(said:find("left-out\t" .. first:sub(1, 9) .. "\tits patch is on", 1, true), said)
    ok(said:find("left-out\t" .. guest:sub(1, 9) .. "\tanother author", 1, true), said)
    ok(said:find("would-push\t" .. second:sub(1, 9), 1, true), said)
    ok(
      not said:find("would-push\t" .. first:sub(1, 9), 1, true),
      "the landed one is not picked again"
    )

    code, said = run(root, { "push", "--no-sync" })
    eq(code, 0, said)
    local check = remote_indexes_fresh(bare, "own")
    ok(H.read(check .. "/cascade.nvim/ROADMAP/tasks/second.md"), "the own commit went out")
    ok(
      not vim.uv.fs_stat(check .. "/lib.nvim/ROADMAP/tasks/guest.md"),
      "the other author's did not"
    )
  end
end
