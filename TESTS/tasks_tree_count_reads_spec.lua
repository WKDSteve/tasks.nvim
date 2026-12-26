-- TESTS/tasks_tree_count_reads_spec.lua -- what the badge counts cost: an index file that did not change is not opened
-- again, and listing the areas does not ask twice about an entry the listing already named.
-- @scans-data: it lists its fixture vault in the temp folder only

---@diagnostic disable: duplicate-set-field
-- Why: the spec counts calls through test doubles of the uv functions on purpose.

return function(H)
  local eq = H.eq
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local counts = require("tasks_nvim.integrations.tree_counts")
  local index = require("tasks_nvim.index")
  local vault = require("tasks_nvim.vault")

  local root = F.vault(H)
  F.task(H, root, "lib.nvim", "alpha", F.meta("Alpha", "open"))
  H.write(root .. "/README.md", "a file beside the areas\n")
  local path = root .. "/lib.nvim/ROADMAP/TASKS.md"
  local function announce(n)
    H.write(path, index.GENERATED_MARK .. "\n# lib.nvim — offene Tasks (" .. n .. ")\n")
  end

  -- as if written a minute ago: only a file that has not just changed is remembered
  local function age()
    local past = os.time() - 60
    assert(vim.uv.fs_utime(path, past, past))
  end

  local open, lstat, stat = vim.uv.fs_open, vim.uv.fs_lstat, vim.uv.fs_stat
  local fine, why = pcall(function()
    local opened = 0
    vim.uv.fs_open = function(p, ...)
      if p == path then
        opened = opened + 1
      end
      return open(p, ...)
    end

    announce(3)
    age()
    eq(counts.read_count(path), 3)
    eq(counts.read_count(path), 3)
    eq(opened, 1, "an unchanged index is opened once")

    announce(12)
    opened = 0
    eq(counts.read_count(path), 12, "a written index is read again")
    eq(opened, 1)

    vim.fn.delete(path)
    eq(counts.read_count(path), 0, "a removed index counts nothing")
    announce(5)
    eq(counts.read_count(path), 5, "and one that comes back is read")

    -- two writes of the same length within one tick of the clock: the disk says nothing changed
    announce(7)
    local same = assert(stat(path))
    same.mtime = { sec = os.time(), nsec = 0 }
    vim.uv.fs_stat = function(p, ...)
      if p == path then
        return same
      end
      return stat(p, ...)
    end
    eq(counts.read_count(path), 7)
    announce(0)
    eq(
      counts.read_count(path),
      0,
      "a file written just now is read, whatever the disk says about it"
    )
    vim.uv.fs_stat = stat

    local asked = {}
    vim.uv.fs_lstat = function(p, ...)
      if p:sub(-#"/lib.nvim") == "/lib.nvim" then
        asked[#asked + 1] = p
      end
      return lstat(p, ...)
    end
    local names = vim.tbl_map(function(a)
      return a.name
    end, vault.scan_areas(root))
    eq(vim.tbl_contains(names, "lib.nvim"), true, "the area is found")
    eq(#asked, 0, "a folder the listing named is not asked again whether it is a link")
  end)
  vim.uv.fs_open, vim.uv.fs_lstat, vim.uv.fs_stat = open, lstat, stat
  if not fine then
    error(why, 0)
  end
end
