-- TESTS/tasks_vault_push_sync_left_spec.lua -- `tasks push --sync`: only what the remote has is dropped from the checkout; another author's
-- commit and one that could not be picked stay local.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local R =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/vault_remote_fixture.lua")(H)
  local git, run, setup_remote, add_task = R.git, R.run, R.setup_remote, R.add_task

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

    local code, said = run(r, { "push", "--sync" })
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

    local code, said = run(r, { "push", "--sync" })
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
