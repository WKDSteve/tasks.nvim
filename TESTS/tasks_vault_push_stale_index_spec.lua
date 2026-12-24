-- TESTS/tasks_vault_push_stale_index_spec.lua -- `tasks push`: a pick the pre-commit hook refuses for a stale TASKS.md gets its index rendered
-- anew.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local R =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/vault_remote_fixture.lua")(H)
  local F = R.F
  local git, run, setup_remote, add_task, remote_indexes_fresh =
    R.git, R.run, R.setup_remote, R.add_task, R.remote_indexes_fresh

  -- The pre-commit hook refuses the pick of a commit with a stale TASKS.md: its index is rendered anew ------------
  do
    local root, other, bare = setup_remote()
    -- the commit's TASKS.md is stale (made before the hook), and the remote moved in the same area, so the pick
    -- conflicts in TASKS.md and its --continue meets the hook
    F.task(H, root, "lib.nvim", "stale", F.meta("stale", "open"))
    git(root, { "add", "--", "lib.nvim/ROADMAP/tasks/stale.md" })
    H.write(
      root .. "/lib.nvim/ROADMAP/TASKS.md",
      H.read(root .. "/lib.nvim/ROADMAP/TASKS.md"):gsub("\n$", "\nhand edit\n")
    )
    git(root, { "add", "--", "lib.nvim/ROADMAP/TASKS.md" })
    git(root, { "commit", "-q", "-m", "stale index" })
    local mine = add_task(root, "cascade.nvim", "mine")
    add_task(other, "lib.nvim", "theirs")
    git(other, { "push", "-q", "origin", "main" })
    local installed = require("tasks_nvim.vault_hook").install({ root = root })
    ok(installed, "the vault's pre-commit hook is installed")

    local code, said = run(root, { "push", "--no-sync" })
    eq(code, 0, "push: " .. said)
    ok(said:find("carried a stale index: rendered lib.nvim anew", 1, true), "says so: " .. said)
    ok(not said:find("\nskipped\t", 1, true), "nothing skipped: " .. said)
    local check = remote_indexes_fresh(bare, "hook")
    ok(H.read(check .. "/lib.nvim/ROADMAP/tasks/stale.md"), "the stale commit went out")
    ok(
      H.read(check .. "/cascade.nvim/ROADMAP/tasks/mine.md"),
      "and the next one: " .. mine:sub(1, 9)
    )
    ok(
      not H.read(check .. "/lib.nvim/ROADMAP/TASKS.md"):find("hand edit", 1, true),
      "no hand edit left"
    )
  end
end
