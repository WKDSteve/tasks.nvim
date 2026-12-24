-- TESTS/tasks_vault_push_named_spec.lua -- `tasks push <sha>`: named commits only; a pre-push hook that refuses ends the push with its
-- words.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local R =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/vault_remote_fixture.lua")(H)
  local git, run, setup_remote, add_task, remote_indexes_fresh =
    R.git, R.run, R.setup_remote, R.add_task, R.remote_indexes_fresh

  -- Pushing named commits only, and a hook that refuses ------------------------------------------------------------
  do
    local root, _, bare = setup_remote()
    local first = add_task(root, "lib.nvim", "first")
    local second = add_task(root, "cascade.nvim", "second")
    local code, said = run(root, { "push", first, "--no-sync" })
    eq(code, 0, "push first: " .. said)
    local check = remote_indexes_fresh(bare, "four")
    ok(H.read(check .. "/lib.nvim/ROADMAP/tasks/first.md"), "the named commit went out")
    ok(
      not vim.uv.fs_stat(check .. "/cascade.nvim/ROADMAP/tasks/second.md"),
      "the other one did not"
    )
    ok(
      git(root, { "rev-list", "origin/main..HEAD" }):find(second, 1, true),
      "it is still local (--no-sync)"
    )

    local hook = git(root, { "rev-parse", "--path-format=absolute", "--git-common-dir" })
      .. "/hooks/pre-push"
    H.write(hook, "#!/bin/sh\necho refused-by-hook >&2\nexit 1\n")
    vim.uv.fs_chmod(hook, tonumber("755", 8))
    code, said = run(root, { "push" })
    eq(code, 1, "a refusing hook ends the push")
    ok(said:find("refused-by-hook", 1, true), "with its words, no retry loop: " .. said)

    -- what the hook writes to stdout arrives as well (git hands a hook's stdout to its own stderr): both streams are in
    -- the message of the refused push (`tasks.nvim/tasks-push-stdout-des-pre-push-hooks-ankommen-lassen-oder`)
    H.write(hook, "#!/bin/sh\necho stdout-line-of-hook\necho stderr-line-of-hook >&2\nexit 1\n")
    code, said = run(root, { "push" })
    eq(code, 1, "the hook still refuses")
    ok(said:find("stdout-line-of-hook", 1, true), "the stdout line of the hook arrives: " .. said)
    ok(said:find("stderr-line-of-hook", 1, true), "the stderr line arrives: " .. said)
  end
end
