-- TESTS/tasks_vault_commit_push_spec.lua -- `tasks commit <path>... --push`: the commit goes to the remote from a throwaway worktree, a conflict in the generated index is rendered anew, the shared checkout (its HEAD, its files, its staging area) stays as it is, and a second one does not trip over the first.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local R =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/vault_remote_fixture.lua")(H)
  local F = R.F
  local git, run, setup_remote, add_task, remote_indexes_fresh =
    R.git, R.run, R.setup_remote, R.add_task, R.remote_indexes_fresh

  local root, other, bare = setup_remote()

  -- Usage: nothing is committed for a wrong call, a dry run commits and pushes nothing.
  local seed = git(root, { "rev-parse", "HEAD" })
  F.task(H, root, "lib.nvim", "mine", F.meta("Mine", "open"))
  local mine = "lib.nvim/ROADMAP/tasks/mine.md"
  eq(run(root, { "commit", mine, "--message=m", "--attempts=2" }), 2, "--attempts needs --push")
  eq(run(root, { "commit", mine, "--message=m", "--push", "--attempts=0" }), 2, "a bad number")
  local code, said = run(root, { "commit", mine, "--message=m", "--push", "--dry-run" })
  eq(code, 0, "dry run: " .. said)
  eq(git(root, { "rev-parse", "HEAD" }), seed, "a dry run commits nothing")
  eq(git(bare, { "rev-parse", "main" }), seed, "and pushes nothing")

  -- The other session pushed a task of the same area first (a conflict in the generated TASKS.md); a third one left an
  -- edited, a new and a staged file in the shared checkout.
  add_task(other, "lib.nvim", "theirs")
  eq(select(2, git(other, { "push", "-q", "origin", "main" })), 0, "the other session pushes")
  H.write(root .. "/cascade.nvim/ROADMAP/tasks/other.md", F.text(F.meta("Other (edited)", "open")))
  F.task(H, root, "cascade.nvim", "foreign", F.meta("Foreign", "open"))
  F.task(H, root, "cascade.nvim", "foreign-staged", F.meta("Foreign staged", "open"))
  git(root, { "add", "--", "cascade.nvim/ROADMAP/tasks/foreign-staged.md" })
  local function foreign_state()
    return git(root, { "status", "--porcelain", "--", "cascade.nvim" })
      .. "\n"
      .. git(root, { "stash", "list" })
  end
  local foreign = foreign_state()

  code, said = run(root, { "commit", mine, "--message=add mine", "--push" })
  eq(code, 0, "commit and push: " .. said)
  ok(said:find("committed\t", 1, true), "says committed: " .. said)
  ok(said:find("pushed\t", 1, true), "and pushed: " .. said)
  ok(said:find("sync\tskipped (the main checkout", 1, true), "and leaves the checkout: " .. said)
  local first = git(root, { "rev-parse", "HEAD" })
  eq(git(root, { "rev-parse", "HEAD~1" }), seed, "the shared main was not rebased")
  eq(foreign_state(), foreign, "the files of the other session are as they were")
  local check = remote_indexes_fresh(bare, "first")
  local text = H.read(check .. "/lib.nvim/ROADMAP/TASKS.md")
  ok(text:find("mine", 1, true) and text:find("theirs", 1, true), "both tasks are in the index")
  ok(
    not vim.uv.fs_stat(check .. "/cascade.nvim/ROADMAP/tasks/foreign.md"),
    "the foreign file did not go out"
  )

  -- The local original differs from what landed in TASKS.md only: it is no missing predecessor of the next commit.
  ok(git(root, { "cherry", "origin/main", first }):find("^%+"), "(`git cherry` calls it missing)")
  F.task(H, root, "lib.nvim", "mine-two", F.meta("Mine two", "open"))
  local two = "lib.nvim/ROADMAP/tasks/mine-two.md"
  code, said = run(root, { "commit", two, "--message=add mine two", "--push" })
  eq(code, 0, "the second one goes out as well: " .. said)
  check = remote_indexes_fresh(bare, "second")
  ok(H.read(check .. "/" .. two), "the second task is on the remote")
  eq(
    git(bare, { "log", "--format=%s", "main", "--", mine }),
    "add mine",
    "and the first commit is there once"
  )
  code, said = run(root, { "push", "--dry-run" })
  eq(code, 0, "nothing is left: " .. said)
  ok(said:find("nothing to push", 1, true), "a push has nothing to do: " .. said)
end
