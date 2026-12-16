-- TESTS/tasks_vault_push_sweep_spec.lua -- `tasks push` tries a few times to remove its throwaway worktree, and takes away what earlier pushes left behind, but only what is safe to lose.

---@diagnostic disable: need-check-nil, param-type-mismatch, duplicate-set-field

return function(H)
  local eq, ok = H.eq, H.ok
  local vault_push = require("tasks_nvim.vault_push")
  local R =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/vault_remote_fixture.lua")(H)
  local git, setup_remote, add_task = R.git, R.setup_remote, R.add_task

  ---A worktree named like the throwaway one of a push, next to `root`, on `origin/main`.
  ---@param root string
  ---@param hex string
  ---@return string path
  ---@return string gitdir
  local function leftover(root, hex)
    local path = ("%s/.tasks-push-%s-%s"):format(vim.fs.dirname(root), vim.fs.basename(root), hex)
    eq(
      select(2, git(root, { "worktree", "add", "-q", "--detach", path, "origin/main" })),
      0,
      "leftover " .. hex
    )
    R.configure(path)
    local gd = git(path, { "rev-parse", "--path-format=absolute", "--git-dir" })
    return path, gd
  end

  ---Make a leftover look as if nobody touched it for two hours.
  ---@param path string
  ---@param gd string
  local function age(path, gd)
    local t = os.time() - 7200
    for _, p in ipairs({ path, gd, gd .. "/HEAD", gd .. "/index" }) do
      if vim.uv.fs_stat(p) then
        vim.uv.fs_utime(p, t, t)
      end
    end
  end

  local saved_remove = vault_push._remove_once
  local saved_pause = vault_push.REMOVE_PAUSE_MS
  vault_push.REMOVE_PAUSE_MS = 1

  -- sweep: only the clean, old leftover whose commits are all on the remote goes
  do
    local root = setup_remote()
    local landed_path, landed_gd = leftover(root, "a1")
    age(landed_path, landed_gd)
    local dirty_path, dirty_gd = leftover(root, "b2")
    H.write(dirty_path .. "/stray.txt", "work in progress\n")
    age(dirty_path, dirty_gd)
    local young_path = leftover(root, "c3")
    local local_path, local_gd = leftover(root, "d4")
    add_task(local_path, "lib.nvim", "never-pushed")
    age(local_path, local_gd)
    local locked_path, locked_gd = leftover(root, "a7")
    git(root, { "worktree", "lock", locked_path })
    age(locked_path, locked_gd)
    -- a folder of the same shape for another clone is none of this vault's business
    local foreign = ("%s/.tasks-push-%s-e5"):format(vim.fs.dirname(root), "elsewhere")
    vim.fn.mkdir(foreign, "p")

    local removed, kept = vault_push.sweep(root, root, "origin/main", { tries = 1 })
    eq(#removed, 1, "one leftover removed: " .. vim.inspect(removed))
    ok(removed[1]:lower():find("%-a1$"), "the landed one: " .. tostring(removed[1]))
    ok(not vim.uv.fs_stat(landed_path), "and its folder is gone")
    local why = {}
    for _, k in ipairs(kept) do
      why[vim.fs.basename(k.path):sub(-2)] = k.why
    end
    eq(why.b2, "has changes", "the dirty one stays")
    ok(why.a7 and why.a7:find("lock"), "the locked one stays: " .. tostring(why.a7))
    ok(why.c3 and why.c3:find("^too young"), "the young one stays: " .. tostring(why.c3))
    ok(
      why.d4 and why.d4:find("not on origin/main"),
      "the one with a local commit stays: " .. tostring(why.d4)
    )
    eq(why.e5, nil, "a folder of another clone is not looked at")
    ok(vim.uv.fs_stat(dirty_path .. "/stray.txt"), "the dirty one keeps its file")
    ok(vim.uv.fs_stat(young_path) and vim.uv.fs_stat(local_path), "young and local stay on disk")
    ok(vim.uv.fs_stat(foreign), "the foreign folder stays")
  end

  -- push: removing its own worktree is tried again, and an old leftover is swept along
  do
    local root = setup_remote()
    local old_path, old_gd = leftover(root, "f6")
    age(old_path, old_gd)
    add_task(root, "lib.nvim", "goes-out")
    local calls = 0
    vault_push._remove_once = function(top, wt, force)
      if force then
        calls = calls + 1
        if calls == 1 then
          return false -- a file is held open for a moment
        end
      end
      return saved_remove(top, wt, force)
    end
    local res, err = vault_push.push({ root = root, sync = false })
    vault_push._remove_once = saved_remove
    ok(res, "push: " .. tostring(err))
    eq(calls, 2, "the removal was tried a second time")
    eq(res.leftover, nil, "nothing left over")
    eq(#(res.swept or {}), 1, "the old leftover was swept: " .. vim.inspect(res.swept))
    ok(not vim.uv.fs_stat(old_path), "its folder is gone")
    local list = git(root, { "worktree", "list", "--porcelain" })
    ok(
      not list:find(".tasks-push-", 1, true),
      "no throwaway worktree is registered any more: " .. list
    )
  end

  -- push: when the removal keeps failing the path is reported after every try
  do
    local root = setup_remote()
    add_task(root, "lib.nvim", "stuck")
    local calls = 0
    vault_push._remove_once = function(_, _, force)
      if force then
        calls = calls + 1
      end
      return false
    end
    local res, err = vault_push.push({ root = root, sync = false })
    vault_push._remove_once = saved_remove
    ok(res, "push: " .. tostring(err))
    eq(calls, vault_push.REMOVE_TRIES, "tried as often as REMOVE_TRIES")
    ok(
      res.leftover and vim.uv.fs_stat(res.leftover),
      "the path is reported: " .. tostring(res.leftover)
    )
    git(root, { "worktree", "remove", "--force", res.leftover })
  end

  vault_push.REMOVE_PAUSE_MS = saved_pause
end
