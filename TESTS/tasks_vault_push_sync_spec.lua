-- TESTS/tasks_vault_push_sync_spec.lua -- what `tasks push` does with the checkout it was called from: the main one stays as it is unless --sync asks, a linked worktree is brought to the remote.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local R =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/vault_remote_fixture.lua")(H)
  local git, run, setup_remote, add_task = R.git, R.run, R.setup_remote, R.add_task

  local root, other, bare = setup_remote()
  local mine = add_task(root, "lib.nvim", "mine")
  add_task(other, "lib.nvim", "theirs")
  eq(select(2, git(other, { "push", "-q", "origin", "main" })), 0, "the other session pushes")
  -- another session's uncommitted edit: a rebase would have to stash it
  local edited = root .. "/lib.nvim/ROADMAP/tasks/mine.md"
  H.write(edited, H.read(edited) .. "\nan edit in progress\n")
  local before = git(root, { "status", "--porcelain" })

  local code, said = run(root, { "push", "--sync", "--no-sync" })
  eq(code, 2, "--sync and --no-sync together are a usage error: " .. said)
  eq(git(root, { "rev-parse", "HEAD" }), mine, "and nothing happened")

  code, said = run(root, { "push" })
  eq(code, 0, "push: " .. said)
  ok(said:find("pushed\t", 1, true), "it is pushed: " .. said)
  ok(said:find("\nsync\tskipped", 1, true), "the main checkout is not synced: " .. said)
  eq(git(root, { "rev-parse", "HEAD" }), mine, "HEAD did not move")
  eq(git(root, { "status", "--porcelain" }), before, "the uncommitted files are as they were")
  ok(
    git(bare, { "show", "main:lib.nvim/ROADMAP/tasks/mine.md" }):find("Mine", 1, true)
      or git(bare, { "ls-tree", "-r", "--name-only", "main" }):find("tasks/mine.md", 1, true),
    "the task is on the remote"
  )

  code, said = run(root, { "push" })
  eq(code, 0, "a second push: " .. said)
  ok(said:find("nothing to push", 1, true), "knows what landed although it is still here: " .. said)

  local linked = H.tmpdir() .. "/linked"
  local _, wcode = git(root, { "worktree", "add", "-q", "-b", "own", linked, "origin/main" })
  eq(wcode, 0, "a linked worktree")
  eq(select(2, git(other, { "pull", "-q", "--rebase" })), 0, "the other session catches up")
  add_task(other, "cascade.nvim", "elsewhere")
  eq(select(2, git(other, { "push", "-q", "origin", "main" })), 0, "the remote moves")
  add_task(linked, "lib.nvim", "from-linked")
  code, said = run(linked, { "push" })
  eq(code, 0, "from a linked worktree: " .. said)
  ok(said:find("\nsynced", 1, true), "that one is synced: " .. said)
  eq(git(linked, { "rev-parse", "HEAD" }), git(bare, { "rev-parse", "main" }), "on the remote's")

  ---A commit of another author: `tasks push` without a sha leaves it here.
  ---@param dir string
  ---@param file string
  ---@param text string
  ---@param subject string
  local function theirs_commit(dir, file, text, subject)
    H.write(dir .. "/" .. file, text)
    git(dir, { "add", "--", file })
    local _, c = git(dir, { "commit", "-q", "--author=x <x@example.org>", "-m", subject })
    eq(c, 0, "commit of another author: " .. subject)
  end
  ---@param dir string
  ---@return string subjects  of the commits that are only local, oldest first
  local function local_only(dir)
    return (git(dir, { "log", "--reverse", "--format=%s", "origin/main..HEAD" }))
  end

  -- the rebase marks a pushed commit `drop` in its own pick line only: a commit that names its short sha stays
  do
    local r = setup_remote()
    local sent = add_task(r, "lib.nvim", "sent")
    local subject = "follow-up to pick " .. sent:sub(1, 12)
    theirs_commit(r, "lib.nvim/theirs.txt", "not mine\n", subject)

    code, said = run(r, { "push", "--sync" })
    eq(code, 0, "push: " .. said)
    ok(said:find("\nsynced", 1, true), "synced: " .. said)
    eq(local_only(r), subject, "the commit that names the pushed one is still here")
    eq(H.read(r .. "/lib.nvim/theirs.txt"), "not mine\n", "with its file")
  end

  -- a commit that could not be picked is not on the remote: the rebase replays it, it is never dropped
  do
    local r, _, remote = setup_remote()
    local shared = "lib.nvim/shared.txt"
    theirs_commit(r, shared, "theirs\n", "of another author")
    H.write(r .. "/" .. shared, "theirs\nmine\n")
    local _, c = git(r, { "commit", "-q", "-a", "-m", "on top of theirs" })
    eq(c, 0, "my commit on top of theirs")
    add_task(r, "lib.nvim", "sent")

    code, said = run(r, { "push", "--sync" })
    eq(code, 0, "push: " .. said)
    ok(said:find("(it stays local)", 1, true), "one commit cannot be picked: " .. said)
    ok(said:find("\nsynced", 1, true), "synced: " .. said)
    eq(local_only(r), "of another author\non top of theirs", "the skipped commit stays local")
    eq(H.read(r .. "/" .. shared), "theirs\nmine\n", "with its change")
    local names = git(remote, { "ls-tree", "-r", "--name-only", "main" })
    ok(names:find("tasks/sent.md", 1, true), "the other commit went out: " .. names)
    ok(not names:find("shared.txt", 1, true), "the skipped one did not: " .. names)
  end
end
