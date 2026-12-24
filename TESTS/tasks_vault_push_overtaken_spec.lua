-- TESTS/tasks_vault_push_overtaken_spec.lua -- `tasks push` when another session is a moment faster and git does not say
-- "rejected": a pre-push hook that notices the moved remote first, and a fetch that finds the ref locked.

---@diagnostic disable: need-check-nil, param-type-mismatch, duplicate-set-field

return function(H)
  local eq, ok = H.eq, H.ok
  local vault_push = require("tasks_nvim.vault_push")
  local R =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/vault_remote_fixture.lua")(H)
  local git, setup_remote, add_task = R.git, R.setup_remote, R.add_task

  ---@param root string
  ---@return string
  local function common_dir(root)
    return (git(root, { "rev-parse", "--path-format=absolute", "--git-common-dir" }))
  end
  ---@param root string
  ---@param lines string[]
  local function pre_push(root, lines)
    local hook = common_dir(root) .. "/hooks/pre-push"
    H.write(hook, "#!/bin/sh\n" .. table.concat(lines, "\n") .. "\n")
    vim.uv.fs_chmod(hook, tonumber("755", 8))
  end
  -- the words of the hook that guards against a dropped commit (tasks-vault, TOOLS/scripts/git-global-hooks/pre-push)
  local REFUSAL =
    'echo "pre-push: $remote_ref on the remote ($remote_sha) is not an ancestor of $local_ref;" >&2; exit 1'

  -- the other session is on the remote before the hook looks: fetched and pushed again
  do
    local root, other, bare = setup_remote()
    add_task(root, "cascade.nvim", "mine")
    add_task(other, "lib.nvim", "raced")
    local marker = H.tmpdir() .. "/raced.once"
    pre_push(root, {
      "read -r local_ref local_sha remote_ref remote_sha",
      ("if [ ! -f '%s' ]; then : > '%s'"):format(marker, marker),
      ("env -u GIT_DIR -u GIT_INDEX_FILE -u GIT_WORK_TREE -u GIT_COMMON_DIR git -C '%s' push -q origin main"):format(
        other
      ),
      REFUSAL,
      "fi",
      "exit 0",
    })
    local res, err = vault_push.push({ root = root, sync = false, pause_ms = 10 })
    ok(res, "push: " .. tostring(err))
    eq(res.attempt, 2, "the second attempt got through")
    local names = git(bare, { "ls-tree", "-r", "--name-only", "main" })
    ok(names:find("tasks/mine.md", 1, true), "own task on the remote")
    ok(names:find("tasks/raced.md", 1, true), "the other session's too")
  end

  -- it stays so: `attempts` ends it. Any other refusal of the hook ends it at once
  do
    local root, _, bare = setup_remote()
    add_task(root, "cascade.nvim", "mine")
    local before = git(bare, { "rev-parse", "main" })
    local log = H.tmpdir() .. "/calls"
    local count = ("echo call >> '%s'"):format(log)
    pre_push(root, { count, "read -r local_ref local_sha remote_ref remote_sha", REFUSAL })
    local res, err = vault_push.push({ root = root, sync = false, attempts = 2, pause_ms = 10 })
    eq(res, nil, "refused every time")
    ok(tostring(err):find("2 attempt(s)", 1, true), "says how often it tried: " .. tostring(err))
    eq(select(2, H.read(log):gsub("call", "")), 2, "two attempts, no more")

    H.write(log, "")
    pre_push(root, { count, 'echo "pre-push: a finding: x is not an ancestor of y" >&2', "exit 1" })
    res, err = vault_push.push({ root = root, sync = false, attempts = 3, pause_ms = 10 })
    eq(res, nil, "refused")
    ok(tostring(err):find("a finding", 1, true), "with the hook's words: " .. tostring(err))
    eq(select(2, H.read(log):gsub("call", "")), 1, "and not tried again")
    eq(git(bare, { "rev-parse", "main" }), before, "the remote did not move")
  end

  -- another session holds the lock of origin/main while we fetch: tried again, up to `attempts`
  do
    local root, other, bare = setup_remote()
    add_task(root, "cascade.nvim", "mine")
    add_task(other, "lib.nvim", "elsewhere")
    git(other, { "push", "-q", "origin", "main" })
    local lock = common_dir(root) .. "/refs/remotes/origin/main.lock"
    H.write(lock, "")
    local res, err = vault_push.push({ root = root, sync = false, attempts = 2, pause_ms = 1 })
    eq(res, nil, "a lock that stays ends the push")
    ok(tostring(err):find("refs/remotes/origin/main", 1, true), "and is named: " .. tostring(err))

    local sleep, slept = vim.uv.sleep, 0
    vim.uv.sleep = function()
      slept = slept + 1
      vim.uv.fs_unlink(lock)
    end
    res, err = vault_push.push({ root = root, sync = false, pause_ms = 1 })
    vim.uv.sleep = sleep
    ok(res, "the lock is gone at the second try: " .. tostring(err))
    ok(slept > 0, "(it did wait)")
    ok(
      git(bare, { "ls-tree", "-r", "--name-only", "main" }):find("tasks/mine.md", 1, true),
      "own task on the remote"
    )
  end
end
