-- TESTS/tasks_vault_commit_push_linked_spec.lua -- `tasks commit <path>... --push` from a linked worktree: it is synced; a stale index named as a path is rendered.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local R =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/vault_remote_fixture.lua")(H)
  local F = R.F
  local git, run, add_task, remote_indexes_fresh = R.git, R.run, R.add_task, R.remote_indexes_fresh

  local root, other, bare = R.setup_remote()

  -- A linked worktree with a branch of its own belongs to the caller: it is brought to the remote.
  local linked = H.tmpdir() .. "/linked"
  eq(
    select(2, git(root, { "worktree", "add", "-q", "-b", "own", linked, "origin/main" })),
    0,
    "a linked worktree"
  )
  add_task(other, "cascade.nvim", "elsewhere")
  git(other, { "push", "-q", "origin", "main" })
  F.task(H, linked, "lib.nvim", "from-linked", F.meta("From linked", "open"))
  local code, said = run(linked, {
    "commit",
    "lib.nvim/ROADMAP/tasks/from-linked.md",
    "--message=add from linked",
    "--push",
  })
  eq(code, 0, "from a linked worktree: " .. said)
  ok(said:find("\nsynced", 1, true), "it is synced: " .. said)
  eq(git(linked, { "rev-parse", "HEAD" }), git(bare, { "rev-parse", "main" }), "on the remote's")

  -- A stale TASKS.md that is in HEAD: named as a path it is rendered anew instead of "nothing to commit".
  local rel = "lib.nvim/ROADMAP/TASKS.md"
  local fresh = git(linked, { "show", "HEAD:" .. rel })
  local stale = vim.tbl_filter(function(line)
    return not line:find("from-linked", 1, true)
  end, vim.split(fresh, "\n"))
  H.write(linked .. "/" .. rel, table.concat(stale, "\n") .. "\n")
  ok(#stale < #vim.split(fresh, "\n"), "(the index misses a task)")
  git(linked, { "commit", "-q", "-am", "a stale index" })
  code, said = run(linked, { "commit", rel, "--message=mend the index" })
  eq(code, 0, "the stale index is committed anew: " .. said)
  eq(git(linked, { "show", "HEAD:" .. rel }), fresh, "as its tasks render")
  remote_indexes_fresh(bare, "last")
end
