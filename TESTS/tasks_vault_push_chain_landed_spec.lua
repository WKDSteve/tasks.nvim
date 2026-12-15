-- TESTS/tasks_vault_push_chain_landed_spec.lua -- `tasks push <sha>` whose predecessor an earlier push already landed by patch (a detached worktree: no sync): that predecessor is none, the push goes out. Split from tasks_vault_push_chain_spec to keep each file well below the file timeout.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local R =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/vault_remote_fixture.lua")(H)
  local git, run, setup_remote, add_task, remote_indexes_fresh =
    R.git, R.run, R.setup_remote, R.add_task, R.remote_indexes_fresh

  -- 3. A predecessor whose patch an earlier push landed (detached worktree: no sync) is no predecessor ---------------
  do
    local root, other, bare = setup_remote()
    local first = add_task(root, "lib.nvim", "landed-first")
    -- the remote moves, so the pick of `first` becomes a commit of its own on the remote
    add_task(other, "cascade.nvim", "elsewhere")
    git(other, { "push", "-q", "origin", "main" })
    local code, said = run(root, { "push", first, "--no-sync" })
    eq(code, 0, "first push: " .. said)
    local _, anc = git(root, { "merge-base", "--is-ancestor", first, "origin/main" })
    eq(anc, 1, "(the local original is not an ancestor of the remote)")
    add_task(root, "lib.nvim", "landed-second")
    code, said = run(root, { "push", "HEAD", "--no-sync" })
    eq(code, 0, "the landed predecessor does not hold it up: " .. said)
    local check = remote_indexes_fresh(bare, "chain-three")
    ok(H.read(check .. "/lib.nvim/ROADMAP/tasks/landed-second.md"), "the second is on the remote")
  end
end
