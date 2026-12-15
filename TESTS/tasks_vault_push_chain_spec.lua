-- TESTS/tasks_vault_push_chain_spec.lua -- `tasks push <sha>` for a commit that builds on local commits origin/main does not have: refused with the missing ones and the command, `--with-parents` takes them along, names in any order go out oldest first, a predecessor an earlier push already landed by patch is no predecessor.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local R =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/vault_remote_fixture.lua")(H)
  local git, run, setup_remote, add_task, remote_indexes_fresh =
    R.git, R.run, R.setup_remote, R.add_task, R.remote_indexes_fresh

  -- 1. Two commits on the same file: `push HEAD` names the first instead of a conflict -------------------------------
  do
    local root, _, bare = setup_remote()
    local before = git(bare, { "rev-parse", "main" })
    local first = add_task(root, "lib.nvim", "chained")
    H.write(
      root .. "/lib.nvim/ROADMAP/tasks/chained.md",
      F.text(F.meta("chained", "open"), "\nEdited on top.\n")
    )
    git(root, { "commit", "-q", "-am", "edit chained" })
    local code, said = run(root, { "push", "HEAD", "--no-sync" })
    eq(code, 1, "refused: " .. said)
    ok(not said:find("not a generated file", 1, true), "no misleading conflict: " .. said)
    ok(said:find(first:sub(1, 7), 1, true), "names the missing commit: " .. said)
    ok(said:find("add chained", 1, true), "with its subject: " .. said)
    ok(
      said:find("tasks push " .. first:sub(1, 9) .. " ", 1, true),
      "and the command, oldest first: " .. said
    )
    ok(said:find("--with-parents", 1, true), "and the flag: " .. said)
    eq(git(bare, { "rev-parse", "main" }), before, "nothing went out")

    code, said = run(root, { "push", "HEAD", "--with-parents", "--no-sync" })
    eq(code, 0, "--with-parents: " .. said)
    ok(said:find("took along", 1, true), "names what it took along: " .. said)
    local check = remote_indexes_fresh(bare, "chain-one")
    ok(
      H.read(check .. "/lib.nvim/ROADMAP/tasks/chained.md"):find("Edited on top", 1, true),
      "both commits are on the remote"
    )
  end

  -- 2. Two commits without overlap: no conflict, so the old push sent the head alone and said "pushed" -------------
  do
    local root, _, bare = setup_remote()
    local before = git(bare, { "rev-parse", "main" })
    local first = add_task(root, "lib.nvim", "quiet-one")
    local second = add_task(root, "cascade.nvim", "quiet-two")
    local code, said = run(root, { "push", second, "--no-sync" })
    eq(code, 1, "refused, not a push of the head alone: " .. said)
    ok(said:find(first:sub(1, 7), 1, true), "names the missing commit: " .. said)
    eq(git(bare, { "rev-parse", "main" }), before, "nothing went out")

    -- both named, the newer first: they go out oldest first
    code, said = run(root, { "push", second, first, "--no-sync" })
    eq(code, 0, "both named: " .. said)
    local check = remote_indexes_fresh(bare, "chain-two")
    ok(H.read(check .. "/lib.nvim/ROADMAP/tasks/quiet-one.md"), "the first is on the remote")
    ok(H.read(check .. "/cascade.nvim/ROADMAP/tasks/quiet-two.md"), "and the second")
    local subjects = git(bare, { "log", "--format=%s", "-3", "main" })
    ok(subjects:find("add quiet%-two.*add quiet%-one"), "in the order of history: " .. subjects)
  end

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
