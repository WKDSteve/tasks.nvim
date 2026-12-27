-- TESTS/tasks_lock_leftover_spec.lua -- a `set` that waits for the lock of a folder task while `done` moves the folder
-- leaves no empty folder behind (the lock file of a folder that is gone would make the folder again).

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local mutate = require("tasks_nvim.mutate")
  local fsio = require("tasks_nvim.fsio")
  local uv = vim.uv or vim.loop

  local root = F.vault(H)

  ---@param slug string
  ---@return string dir
  local function folder_task(slug)
    local dir = root .. "/lib.nvim/ROADMAP/tasks/" .. slug
    H.write(
      dir .. "/" .. slug .. ".md",
      "---\ntitle: Folded\nstatus: open\nprio: 2\ncreated: 2026-01-01\nupdated: 2026-01-01\n---\n\nx\n"
    )
    H.write(dir .. "/assets/a.txt", "a")
    return dir
  end
  ---@param slug string
  local function finish(slug)
    local res, err = mutate.done("lib.nvim/" .. slug, { root = root, today = F.TODAY })
    ok(res, "done: " .. tostring(err))
  end
  -- `done` runs while `set` waits for the lock another process holds.
  local dir = folder_task("waits")
  local lock = dir .. "/.waits.md.lock"
  H.write(lock, "1\nsomebody else")
  local ran = false
  vim.defer_fn(function()
    ran = true
    uv.fs_unlink(lock)
    finish("waits")
  end, 50)
  local res = mutate.set("lib.nvim/waits", { prio = 1 }, { root = root, today = F.TODAY })
  ok(ran, "done ran inside the wait")
  ok(not res, "set of a task that moved away is refused")
  eq(uv.fs_stat(dir), nil, "waits: no folder left behind")

  -- `done` runs between the read of `set` and its lock.
  dir = folder_task("early")
  local real = fsio.with_lock
  fsio.with_lock = function(path, fn, opts)
    fsio.with_lock = real
    finish("early")
    return real(path, fn, opts)
  end
  local ran_ok, set_res = pcall(mutate.set, "lib.nvim/early", { prio = 1 }, {
    root = root,
    today = F.TODAY,
  })
  fsio.with_lock = real
  ok(ran_ok, tostring(set_res))
  ok(not set_res, "set of a task that moved away is refused")
  eq(uv.fs_stat(dir), nil, "early: no folder left behind")

  -- A folder that was not there and got something written into it under the lock stays.
  local fresh = root .. "/lib.nvim/ROADMAP/fresh/deep/file.md"
  ok(fsio.with_lock(fresh, function()
    return H.write(fresh, "x\n") or true
  end))
  ok(uv.fs_stat(fresh), "what fn wrote stays")
end
