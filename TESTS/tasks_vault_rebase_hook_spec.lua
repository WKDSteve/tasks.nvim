-- TESTS/tasks_vault_rebase_hook_spec.lua -- the vault's pre-rebase hook (`tasks hook install`): in the shared checkout
-- (the main one, `--git-dir` = `--git-common-dir`) `git rebase` and a `git pull --rebase` that has to rebase are
-- refused with a pointer to `tasks push` and a worktree of one's own; in a linked worktree both run, and so does the
-- sync of `tasks push` after a push. `install` sets `pull.rebase=true`; `hook status` reports both.
-- Its limit, pinned below: a pull that can fast-forward does not rebase, so no pre-rebase hook runs.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local R =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/vault_remote_fixture.lua")(H)
  local git, run, setup_remote, add_task = R.git, R.run, R.setup_remote, R.add_task
  local vault_hook = require("tasks_nvim.vault_hook")
  local F = R.F

  local root, other = setup_remote()
  -- `core.hooksPath` pinned to the repository's own hooks folder: a global one (as on the workstations) would decide
  -- on its own whether to hand over
  local hooks = vim.trim(git(root, { "rev-parse", "--path-format=absolute", "--git-common-dir" }))
    .. "/hooks"
  git(root, { "config", "core.hooksPath", hooks })
  git(root, { "config", "--unset", "pull.rebase" })

  ---git with the error text, optionally with an environment of its own.
  ---@param dir string
  ---@param args string[]
  ---@param env? table<string, string>
  ---@return integer code
  ---@return string stderr
  local function git_err(dir, args, env)
    local res =
      vim.system(vim.list_extend({ "git", "-C", dir }, args), { text = true, env = env }):wait()
    return res.code, (res.stdout or "") .. (res.stderr or "")
  end
  ---The remote one commit ahead (another session pushed).
  local n = 0
  local function remote_moves()
    n = n + 1
    -- the other clone has no work of its own: it takes origin/main as it is (no pull: its outcome depends on the
    -- machine's git config, a pull exited 128 on the hosted Windows runner)
    local fcode, ferr = git_err(other, { "fetch", "-q", "origin" })
    eq(fcode, 0, "their fetch " .. n .. ": " .. ferr)
    local rcode, rerr = git_err(other, { "reset", "-q", "--hard", "origin/main" })
    eq(rcode, 0, "they are up to date " .. n .. ": " .. rerr)
    add_task(other, "lib.nvim", "theirs-" .. n)
    local pcode, perr = git_err(other, { "push", "-q", "origin", "main" })
    eq(pcode, 0, "their push " .. n .. ": " .. perr)
  end

  -- Install and status.
  local st = vault_hook.status({ root = root })
  eq(st.rebase.state, "absent", "no pre-rebase hook yet")
  eq(st.pull_rebase_ok, false, "pull.rebase not set")
  local code, said = run(root, { "hook", "status" })
  eq(code, 1, "status of missing hooks exits 1: " .. said)
  code, said = run(root, { "hook", "install" })
  eq(code, 0, "install: " .. said)
  ok(said:find("pre-rebase\tinstalled\t", 1, true), "names the pre-rebase hook: " .. said)
  ok(said:find("post-merge\tinstalled\t", 1, true), "names the post-merge hook: " .. said)
  ok(said:find("pull.rebase\tset true", 1, true), "and the pull setting: " .. said)
  eq(git(root, { "config", "pull.rebase" }), "true", "pull.rebase is set")
  st = vault_hook.status({ root = root })
  eq(st.rebase.state, "installed", "the pre-rebase hook is installed")
  ok(st.pull_rebase_ok, "pull rebases")
  code, said = run(root, { "hook", "status" })
  eq(code, 0, "status of both hooks: " .. said)
  ok(said:find("pre-rebase\tinstalled\t", 1, true), "status names it: " .. said)
  code, said = run(root, { "hook", "install" })
  ok(code == 0 and said:find("pre-rebase\tunchanged\t", 1, true), "a second install: " .. said)

  -- Another pre-rebase hook is left alone; status says so and exits 1.
  local rebase_file = st.rebase.path
  local own = H.read(rebase_file)
  H.write(rebase_file, "#!/bin/sh\necho mine\nexit 0\n")
  eq(vault_hook.status({ root = root }).rebase.state, "foreign", "another hook is foreign")
  code, said = run(root, { "hook", "install" })
  eq(code, 0, "the pre-commit hook is still fine: " .. said)
  ok(said:find("pre-rebase\tforeign\t", 1, true), "names the foreign hook: " .. said)
  ok(H.read(rebase_file):find("echo mine", 1, true), "it is still there")
  eq(run(root, { "hook", "status" }), 1, "status of a foreign pre-rebase hook exits 1")
  H.write(rebase_file, own)

  -- The main checkout: a pull that has to rebase and a rebase are refused, nothing moves.
  add_task(root, "cascade.nvim", "mine-1")
  remote_moves()
  local head = git(root, { "rev-parse", "HEAD" })
  local pcode, perr = git_err(root, { "pull", "--rebase", "--autostash", "-q" })
  ok(pcode ~= 0, "pull --rebase --autostash in the shared checkout is refused: " .. perr)
  ok(perr:find("tasks push", 1, true), "naming tasks push: " .. perr)
  ok(perr:find("worktree", 1, true), "and a worktree of one's own: " .. perr)
  eq(git(root, { "rev-parse", "HEAD" }), head, "HEAD did not move")
  local rcode, rerr = git_err(root, { "rebase", "origin/main" })
  ok(rcode ~= 0, "a rebase is refused: " .. rerr)
  local plain_code = git_err(root, { "pull", "-q" })
  ok(plain_code ~= 0, "a plain pull rebases (pull.rebase=true) and is refused too")
  eq(git(root, { "stash", "list" }), "", "no autostash left")

  -- A linked worktree rebases as before.
  local wt = H.tmpdir() .. "/own-worktree"
  eq(select(2, git(root, { "worktree", "add", "-q", "--detach", wt, "HEAD" })), 0, "worktree")
  local wcode, werr = git_err(wt, { "rebase", "-q", "origin/main" })
  eq(wcode, 0, "a rebase in a worktree runs: " .. werr)
  git(root, { "worktree", "remove", "--force", wt })

  -- `tasks push --sync` rebases the shared checkout: the hook lets it through (TASKS_PUSH_SYNC).
  code, said = run(root, { "push", "--sync" })
  eq(code, 0, "push: " .. said)
  ok(said:find("\nsynced", 1, true), "the shared checkout is synced: " .. said)
  eq(
    git(root, { "rev-parse", "HEAD" }),
    git(root, { "rev-parse", "origin/main" }),
    "on origin/main"
  )
  local ecode, eerr = git_err(root, { "rebase", "origin/main" }, { TASKS_PUSH_SYNC = "1" })
  eq(ecode, 0, "with TASKS_PUSH_SYNC a rebase runs: " .. eerr)

  -- The limit: with nothing of its own the checkout fast-forwards, git rebases nothing, no pre-rebase hook runs. The
  -- post-merge hook warns afterwards, naming the staged file of another session.
  remote_moves()
  F.task(H, root, "cascade.nvim", "foreign-staged", F.meta("Foreign staged", "open"))
  git(root, { "add", "--", "cascade.nvim/ROADMAP/tasks/foreign-staged.md" })
  local fcode, ferr = git_err(root, { "pull", "-q", "--no-rebase", "--ff-only" })
  eq(fcode, 0, "a fast-forward pull is not caught by a pre-rebase hook: " .. ferr)
  ok(ferr:find("post-merge: WARNING", 1, true), "the post-merge hook warns: " .. ferr)
  ok(ferr:find("foreign-staged.md", 1, true), "naming what is staged: " .. ferr)
  ok(ferr:find("tasks push", 1, true), "and the way to do it: " .. ferr)
  -- with --autostash the stash comes back after the hook: it says so
  remote_moves()
  fcode, ferr = git_err(root, { "pull", "-q", "--rebase", "--autostash" })
  eq(fcode, 0, "an autostash pull fast-forwards too: " .. ferr)
  ok(ferr:find("an autostash comes back", 1, true), "the hook names the autostash: " .. ferr)
  ok(
    git(root, { "diff", "--cached", "--name-only" }):find("foreign-staged.md", 1, true),
    "their file is staged again afterwards"
  )
  git(root, { "reset", "-q", "--", "cascade.nvim/ROADMAP/tasks/foreign-staged.md" })

  -- A linked worktree merges without a word.
  local wt2 = H.tmpdir() .. "/own-worktree-2"
  eq(select(2, git(root, { "worktree", "add", "-q", "--detach", wt2, "HEAD" })), 0, "worktree 2")
  remote_moves()
  git(wt2, { "fetch", "-q" })
  local mcode, merr = git_err(wt2, { "merge", "-q", "--ff-only", "origin/main" })
  eq(mcode, 0, "a merge in a worktree runs: " .. merr)
  ok(not merr:find("post-merge", 1, true), "and no warning there: " .. merr)
  git(root, { "worktree", "remove", "--force", wt2 })

  -- Not the vault's shared checkout of a repository whose pull already rebases: install leaves the value alone.
  git(root, { "config", "pull.rebase", "merges" })
  code, said = run(root, { "hook", "install" })
  eq(code, 0, said)
  ok(not said:find("pull.rebase\tset", 1, true), "merges rebases already: " .. said)
  eq(git(root, { "config", "pull.rebase" }), "merges", "left as it was")
end
