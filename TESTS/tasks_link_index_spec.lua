-- TESTS/tasks_link_index_spec.lua -- the index of link targets behind `relink.follow` (`tasks_nvim.link_index`): a second
-- move reads only what changed, and no link is missed because the index is old, damaged or from other code.

---@diagnostic disable: need-check-nil, param-type-mismatch
-- @scans-data: the spec lists only its own fixture vaults in the temp folder

return function(H)
  local eq, ok = H.eq, H.ok
  local index = require("tasks_nvim.link_index")
  local relink = require("tasks_nvim.relink")
  local uv = vim.uv or vim.loop
  local is_windows = vim.fn.has("win32") == 1

  local FILES = {
    ["a/ROADMAP/TASKS.md"] = "# a\n",
    ["b/ROADMAP/TASKS.md"] = "# b\n",
    ["a/ROADMAP/tasks/ziel.md"] = "# Ziel\n\n[n](nachbar.md)\n",
    ["a/ROADMAP/tasks/nachbar.md"] = "[z](ziel.md#teil) und `[c](ziel.md)`\n",
    ["a/ROADMAP/tasks/ordner/ordner.md"] = "[z](../ziel.md)\n",
    ["a/ROADMAP/tasks/ordner/assets/b.md"] = "nichts\n",
    ["a/ROADMAP/tasks/mit blank.md"] = "x\n",
    ["b/ROADMAP/plans/plan.md"] = "[o](../../../a/ROADMAP/tasks/ordner/assets/b.md) "
      .. "[b](../../../a/ROADMAP/tasks/mit%20blank.md)\n",
    ["b/ROADMAP/tasks/text.md"] = "ziel.md steht hier nur als Text\n",
    ["b/MEETINGS/m.md"] = "[z](<../../a/ROADMAP/tasks/ziel.md>)\n",
  }
  local function make(with_git)
    local root = H.tmpdir()
    for rel, text in pairs(FILES) do
      H.write(root .. "/" .. rel, text)
    end
    if with_git then
      vim.fn.mkdir(root .. "/.git", "p")
    end
    return root
  end
  ---Move `from` to `to` in `root` and let the links follow.
  local function move(root, from, to)
    vim.fn.mkdir(vim.fs.dirname(root .. "/" .. to), "p")
    assert(uv.fs_rename(root .. "/" .. from, root .. "/" .. to))
    local res = relink.follow(root, { { from = root .. "/" .. from, to = root .. "/" .. to } })
    eq(res.errors, {})
    return res
  end
  local function texts(root)
    local out = {}
    for _, p in ipairs(vim.fn.glob(root .. "/*/**/*.md", true, true)) do
      p = vim.fs.normalize(p)
      out[p:sub(#vim.fs.normalize(root) + 2)] = H.read(p)
    end
    return out
  end

  local real_clock = index.clock
  local ran, failure = pcall(function()
    -- the files are a minute old for the index
    index.clock = function()
      return os.time() + 60
    end

    -- the same moves with an index and without one (no git) give the same texts
    local root, plain = make(true), make(false)
    eq(index.path(plain), nil, "a vault without git has no index")
    local MOVES = {
      { "a/ROADMAP/tasks/ziel.md", "a/Backlog/TASKS/2026-01-01_ziel.md" },
      { "a/ROADMAP/tasks/ordner", "a/Backlog/TASKS/2026-01-02_ordner" },
      { "a/ROADMAP/tasks/mit blank.md", "b/ROADMAP/tasks/mit blank.md" },
      { "a/Backlog/TASKS/2026-01-01_ziel.md", "a/ROADMAP/tasks/ziel.md" },
    }
    for i, m in ipairs(MOVES) do
      local a, b = move(root, m[1], m[2]), move(plain, m[1], m[2])
      eq(a.links, b.links, "move " .. i)
      ok(a.links > 0, "move " .. i .. " has links to follow")
      eq(texts(root), texts(plain), "move " .. i)
      if i > 1 then
        ok(index.counts.hits > 0, "move " .. i .. " uses what the one before kept")
      end
    end
    ok(uv.fs_stat(index.path(root)), "the index is in the git folder")

    -- nothing changed: nothing is read, and the links are still found
    root = make(true)
    local away = { from = root .. "/a/none.md", to = root .. "/a/none2.md" }
    relink.follow(root, { away })
    eq(index.counts.hits, 0)
    relink.follow(root, { away })
    eq(index.counts.reads, 0, "a second look reads no file")
    local before = H.read(index.path(root))

    -- a change that keeps the size and sets the time back is seen (the change time moved)
    local text_md = root .. "/b/ROADMAP/tasks/text.md"
    local link = "[z](../../../a/ROADMAP/tasks/ziel.md)"
    local time = os.time() - 100
    local function put(text)
      H.write(text_md, text .. "\n")
      assert(uv.fs_utime(text_md, time, time))
      return uv.fs_stat(text_md)
    end
    local first = put((link:gsub("ziel", "ziey")))
    relink.follow(root, { away })
    vim.wait(30)
    local second = put(link)
    eq({ second.size, second.mtime }, { first.size, first.mtime }, "the case is the one meant")
    -- a new file nobody indexed
    H.write(root .. "/b/ROADMAP/tasks/neu.md", link .. "\n")
    move(root, "a/ROADMAP/tasks/ziel.md", "a/Backlog/TASKS/2026-01-01_ziel.md")
    local want = "[z](../../../a/Backlog/TASKS/2026-01-01_ziel.md)\n"
    eq(H.read(text_md), want, "same size, same time, other text")
    eq(H.read(root .. "/b/ROADMAP/tasks/neu.md"), want, "a new file")

    -- a file written a moment ago is not kept: the next write may carry the same time
    root = make(true)
    away = { from = root .. "/a/none.md", to = root .. "/a/none2.md" }
    index.clock = os.time
    relink.follow(root, { away })
    relink.follow(root, { away })
    eq(index.counts.hits, 0, "a young file is read again")
    index.clock = function()
      return os.time() + 60
    end

    -- an index that cannot be used is no index: damaged, of other code, with entries of another shape
    local foreign = vim.mpack.decode(before)
    for name in pairs(foreign.entries) do
      foreign.entries[name] = { "x", {} }
    end
    local odd = vim.deepcopy(foreign)
    odd.entries["/b/meetings/m.md"], odd.entries["/b/MEETINGS/m.md"] = 7, { 1 }
    for what, bytes in pairs({
      damaged = before:sub(1, 40),
      empty = "",
      shape = vim.mpack.encode(odd),
      list = vim.mpack.encode({ 1, 2 }),
    }) do
      root = make(true)
      H.write(index.path(root), bytes)
      eq(move(root, "a/ROADMAP/tasks/ziel.md", "a/ROADMAP/tasks/neu.md").links, 3, what)
    end
    root = make(true)
    local file = index.path(root)
    relink.follow(root, { { from = root .. "/a/none.md", to = root .. "/a/none2.md" } })
    local other = vim.mpack.decode(H.read(file))
    other.code = "older"
    for _, entry in pairs(other.entries) do
      entry[2] = {}
    end
    H.write(file, vim.mpack.encode(other))
    eq(move(root, "a/ROADMAP/tasks/ziel.md", "a/ROADMAP/tasks/neu.md").links, 3, "older code")

    -- an index that cannot be written costs nothing but time
    root = make(true)
    H.write(root .. "/.git/tasks-nvim", "a file where the folder should be")
    eq(move(root, "a/ROADMAP/tasks/ziel.md", "a/ROADMAP/tasks/neu.md").links, 3, "not writable")

    -- a host without mpack (the web variant) keeps no index: the links follow as without git, and nothing is written
    -- into the git folder
    root = make(true)
    local mpack = vim.mpack
    vim.mpack = nil
    local without, res = pcall(move, root, "a/ROADMAP/tasks/ziel.md", "a/ROADMAP/tasks/neu.md")
    local no_path = index.path(root)
    vim.mpack = mpack
    ok(without, "no mpack is no error: " .. tostring(res))
    eq(res.links, 3, "no mpack")
    eq(no_path, nil, "no mpack, no index")
    eq(vim.fn.glob(root .. "/.git/*", true, true), {}, "nothing is written into the git folder")

    if is_windows then
      root = make(true)
      H.write(root .. "/b/MEETINGS/m.md", "[z](../../A/roadmap/tasks/ZIEL.md)\n")
      eq(move(root, "a/ROADMAP/tasks/ziel.md", "a/ROADMAP/tasks/neu.md").links, 3, "other case")
    end
  end)
  index.clock = real_clock
  assert(ran, failure)
end
