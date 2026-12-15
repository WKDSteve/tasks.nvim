-- TESTS/tasks_read_scope_gate_spec.lua -- the vault gate reads in one read scope (`fsio.read_scope`): inside it the
-- listing of the vault root (`vault.dir_listed`) and of a Backlog bucket (`scan.find_done`) are made once, not once per
-- question; outside a scope the disk answers every time. `check.run` and `ci.run` open the scope themselves.

---@diagnostic disable: need-check-nil
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local fsio = require("tasks_nvim.fsio")
  local scan = require("tasks_nvim.scan")
  local vault = require("tasks_nvim.vault")
  local uv = vim.uv or vim.loop

  local root = F.vault(H)
  local tasks_dir = root .. "/lib.nvim/Backlog/TASKS"
  H.write(
    tasks_dir .. "/2026-11-27_alpha.md",
    F.text(F.meta("Alpha", "done", { { "created", "2026-11-20" } }))
  )
  H.write(
    tasks_dir .. "/2026-11-28_beta.md",
    F.text(F.meta("Beta", "done", { { "created", "2026-11-20" } }))
  )

  ---Run `fn` and count the `fs_scandir` calls on `dir`.
  ---@param dir string
  ---@param fn fun()
  ---@return integer
  local function scandirs(dir, fn)
    local real = uv.fs_scandir
    local n = 0
    uv.fs_scandir = function(path, ...)
      if fsio.norm(path) == fsio.norm(dir) then
        n = n + 1
      end
      return real(path, ...)
    end
    local okk, err = pcall(fn)
    uv.fs_scandir = real
    assert(okk, err)
    return n
  end

  -- lists the vault root once per read scope for dir_listed
  do
    local inside = scandirs(root, function()
      fsio.read_scope(function()
        for _ = 1, 20 do
          ok(vault.dir_listed(root, "lib.nvim"))
          ok(not vault.dir_listed(root, "LIB.NVIM"))
        end
      end)
    end)
    eq(inside, 1)
    local outside = scandirs(root, function()
      for _ = 1, 3 do
        ok(vault.dir_listed(root, "lib.nvim"))
      end
    end)
    eq(outside, 3)
  end

  -- lists a Backlog bucket once per read scope for find_done
  do
    local found = {}
    local n = scandirs(tasks_dir, function()
      fsio.read_scope(function()
        for _ = 1, 5 do
          found[#found + 1] = scan.find_done("lib.nvim/alpha", { root = root })
          found[#found + 1] = scan.find_done("lib.nvim/beta", { root = root })
          eq(scan.find_done("lib.nvim/gamma", { root = root }), nil)
          eq(#scan.find_done_all("lib.nvim/alpha", { root = root }), 1)
        end
      end)
    end)
    eq(n, 1)
    eq(found[1].title, "Alpha")
    eq(found[2].title, "Beta")
    eq(#found, 10)
  end

  -- still sees a new finished file outside a scope
  do
    eq(scan.find_done("lib.nvim/delta", { root = root }), nil)
    H.write(
      tasks_dir .. "/2026-11-29_delta.md",
      F.text(F.meta("Delta", "done", { { "created", "2026-11-20" } }))
    )
    eq(scan.find_done("lib.nvim/delta", { root = root }).title, "Delta")
  end
end
