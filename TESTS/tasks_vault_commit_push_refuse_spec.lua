-- TESTS/tasks_vault_commit_push_refuse_spec.lua -- `tasks commit <path>... --push` that cannot push: the commit stands and the message says how to go on; a remote that keeps moving is tried `--attempts` times; a foreign predecessor is not taken along. A conflict is in tasks_vault_commit_push_conflict_spec.lua, a linked worktree in tasks_vault_commit_push_linked_spec.lua (one file took 412 git processes, 200 s next to other runs).

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local R =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/vault_remote_fixture.lua")(H)
  local F = R.F
  local git, run, setup_remote, remote_indexes_fresh =
    R.git, R.run, R.setup_remote, R.remote_indexes_fresh

  local root, _, bare = setup_remote()
  local hooks = H.tmpdir() .. "/hooks"
  vim.fn.mkdir(hooks, "p")
  git(root, { "config", "core.hooksPath", hooks })
  local tries = H.tmpdir() .. "/tries"
  ---@param body string
  local function pre_push(body)
    H.write(hooks .. "/pre-push", "#!/bin/sh\n" .. body .. "\n")
    vim.uv.fs_chmod(hooks .. "/pre-push", 493)
  end
  ---@param area string
  ---@param slug string
  ---@return string path
  local function task(area, slug)
    F.task(H, root, area, slug, F.meta(slug, "open"))
    return area .. "/ROADMAP/tasks/" .. slug .. ".md"
  end

  -- A lock on the remote's ref (`cannot lock ref`) is tried again, as often as --attempts says; the commit stands.
  local seed = git(bare, { "rev-parse", "main" })
  pre_push(("echo x >> '%s'"):format(tries))
  H.write(bare .. "/refs/heads/main.lock", "")
  local locked = task("lib.nvim", "locked")
  local code, said =
    run(root, { "commit", locked, "--message=add locked", "--push", "--attempts=2" })
  eq(code, 1, "the push gives up: " .. said)
  ok(said:find("2 attempt(s) rejected", 1, true), "after two attempts: " .. said)
  eq(#vim.fn.readfile(tries), 2, "the hook ran for each of them")
  local sha = git(root, { "rev-parse", "--short=9", "HEAD" })
  ok(said:find("the commit " .. sha .. " stands", 1, true), "the commit stands: " .. said)
  ok(said:find("tasks push " .. sha .. " --no-sync", 1, true), "and how to go on: " .. said)
  eq(git(bare, { "rev-parse", "main" }), seed, "the remote did not move")
  vim.uv.fs_unlink(bare .. "/refs/heads/main.lock")

  -- A hook that refuses ends it at once, with its words.
  pre_push("echo refused-by-hook >&2; exit 1")
  code, said = run(root, { "push", sha, "--no-sync" })
  eq(code, 1, "the hook refuses: " .. said)
  vim.uv.fs_unlink(hooks .. "/pre-push")

  -- A commit that builds on one the remote has not is not pushed without it, and the message names it.
  local after = task("cascade.nvim", "after")
  code, said = run(root, { "commit", after, "--message=add after", "--push" })
  eq(code, 1, "a predecessor is missing: " .. said)
  ok(said:find("add locked", 1, true), "it is named: " .. said)
  eq(git(bare, { "rev-parse", "main" }), seed, "nothing went out")

  code, said = run(root, { "push", "--no-sync" })
  eq(code, 0, "both go out by hand: " .. said)
  remote_indexes_fresh(bare, "last")
end
