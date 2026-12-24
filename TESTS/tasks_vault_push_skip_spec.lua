-- TESTS/tasks_vault_push_skip_spec.lua -- `tasks push`: a commit that cannot be picked is skipped and named while the others go out;
-- with --sync the checkout then stays as it was.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local R =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/vault_remote_fixture.lua")(H)
  local F = R.F
  local git, run, setup_remote, add_task, remote_indexes_fresh =
    R.git, R.run, R.setup_remote, R.add_task, R.remote_indexes_fresh

  -- One commit cannot be picked (a conflict in a task file): it is skipped and named, the others go out ----------
  do
    local root, other, bare = setup_remote()
    ---Both sides edit the same task file and commit it with their index.
    local function edit_keep(dir, title)
      H.write(dir .. "/lib.nvim/ROADMAP/tasks/keep.md", F.text(F.meta(title, "open")))
      ok(require("tasks_nvim.index").write_area("lib.nvim", { root = dir }), "index of " .. title)
      git(dir, { "commit", "-q", "-am", "edit " .. title })
    end
    edit_keep(root, "Keep mine")
    local clash = git(root, { "rev-parse", "HEAD" })
    local mine = add_task(root, "cascade.nvim", "mine")
    edit_keep(other, "Keep theirs")
    git(other, { "push", "-q", "origin", "main" })

    local code, said = run(root, { "push", "--no-sync" })
    eq(code, 0, "the others go out: " .. said)
    ok(said:find("skipped\t" .. clash:sub(1, 9), 1, true), "the clash is named: " .. said)
    ok(said:find("lib.nvim/ROADMAP/tasks/keep.md", 1, true), "with its file: " .. said)
    local check = remote_indexes_fresh(bare, "skip")
    ok(H.read(check .. "/cascade.nvim/ROADMAP/tasks/mine.md"), "mine went out: " .. mine:sub(1, 9))
    ok(H.read(check .. "/lib.nvim/ROADMAP/tasks/keep.md"):find("theirs", 1, true), "theirs stays")
    ok(git(root, { "rev-list", "origin/main..HEAD" }):find(clash, 1, true), "the clash stays local")

    -- with the sync: the skipped commit cannot be rebased either; the push still succeeded, so it is no failure, the
    -- checkout stays as it was and the output says to rebase by hand
    local next_one = add_task(root, "cascade.nvim", "next")
    local head_before = git(root, { "rev-parse", "HEAD" })
    code, said = run(root, { "push", "--sync" })
    eq(code, 0, "a skipped commit is no failed push: " .. said)
    ok(
      said:find("pushed\t", 1, true),
      "the next one went out: " .. next_one:sub(1, 9) .. " " .. said
    )
    ok(said:find("sync\tskipped (", 1, true), "the sync is skipped, not failed: " .. said)
    ok(said:find("rebase", 1, true), "and says what to do: " .. said)
    eq(git(root, { "rev-parse", "HEAD" }), head_before, "the checkout stays where it was")
    eq(git(root, { "diff", "--name-only", "--diff-filter=U" }), "", "nothing unmerged")
    eq(git(root, { "stash", "list" }), "", "no autostash left")
  end
end
