-- TESTS/tasks_vault_push_place_spec.lua -- `tasks push` from a linked worktree in another folder: the throwaway worktree sits next to the clone's main checkout (a folder the pre-push gate trusts), never next to the caller.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local vault_push = require("tasks_nvim.vault_push")
  local R =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/vault_remote_fixture.lua")(H)
  local git, setup_remote, add_task, remote_indexes_fresh =
    R.git, R.setup_remote, R.add_task, R.remote_indexes_fresh

  do
    local root, _, bare = setup_remote()
    -- the caller's worktree lives in a folder of its own (a session's scratchpad), far from the main checkout
    local scratch = H.tmpdir() .. "/scratch/deep"
    vim.fn.mkdir(scratch, "p")
    local linked = scratch .. "/vault"
    eq(
      select(2, git(root, { "worktree", "add", "-q", "--detach", linked, "origin/main" })),
      0,
      "linked worktree"
    )
    add_task(linked, "lib.nvim", "from-scratch")
    local common = git(root, { "rev-parse", "--path-format=absolute", "--git-common-dir" })
    local where = H.tmpdir() .. "/hook.top"
    H.write(
      common .. "/hooks/pre-push",
      ("#!/bin/sh\ngit rev-parse --show-toplevel > '%s'\nexit 0\n"):format(where)
    )
    vim.uv.fs_chmod(common .. "/hooks/pre-push", tonumber("755", 8))

    eq(
      vault_push.main_checkout(linked):lower(),
      vim.fs.normalize(root):lower(),
      "the main checkout of the linked worktree"
    )
    local res, err = vault_push.push({ root = linked, sync = false })
    ok(res, "push: " .. tostring(err))
    local ran_in = vim.fs.normalize(vim.trim(H.read(where)))
    eq(
      vim.fs.dirname(ran_in):lower(),
      vim.fs.dirname(vim.fs.normalize(root)):lower(),
      "the hook ran next to the main checkout, not in the scratch folder: " .. ran_in
    )
    ok(
      vim.fs.basename(ran_in):find(".tasks-push-vault-", 1, true),
      "in the throwaway folder: " .. ran_in
    )
    ok(not vim.uv.fs_stat(ran_in), "and it is gone afterwards")
    local check = remote_indexes_fresh(bare, "place")
    ok(H.read(check .. "/lib.nvim/ROADMAP/tasks/from-scratch.md"), "the commit is on the remote")
  end
end
