-- TESTS/tasks_write_race_spec.lua -- two writers at the same moment: a command that takes a task file away (`done`,
-- a move, `reopen`, a close of a plan) runs while a `set` of the same file is between its last look at the file and the rename of its new text. The second
-- writer is started from inside the atomic write of the first, so the moment is exact and needs no second process.

---@diagnostic disable: need-check-nil

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local mutate = require("tasks_nvim.mutate")
  local moves = require("tasks_nvim.moves")

  local TODAY = F.TODAY
  local cpdir = vim.fs.normalize(H.tmpdir()) .. "/checkpoints"
  local ATOMIC = "lib.nvim.fs.write.atomic"

  local function setup()
    local root = vim.fs.normalize(F.vault(H))
    return root, { root = root, today = TODAY, checkpoint_dir = cpdir }
  end

  ---Run `first`; while it writes `path`, after all its checks and before the file is replaced, run `second`.
  ---@param path string
  ---@param first fun(): any, any
  ---@param second fun(): any, any, any
  ---@return table a  # what `first` answered
  ---@return table b  # what `second` answered
  local function interleave(path, first, second)
    local real = require(ATOMIC)
    local b
    package.loaded[ATOMIC] = function(target, content, opts)
      if not b and target == path then
        b = { second() }
      end
      return real(target, content, opts)
    end
    local ran, a = pcall(function()
      return { first() }
    end)
    package.loaded[ATOMIC] = real
    if not ran then
      error(a, 0)
    end
    ok(b, "the second writer ran in the middle of the first")
    return a, b
  end

  -- ── done while a set writes ─────────────────────────────────────────────
  do
    local root, o = setup()
    local made = assert(mutate.new("lib.nvim", vim.tbl_extend("force", o, { title = "Race" })))
    local set, done = interleave(made.path, function()
      return mutate.set(made.id, { prio = 1 }, o)
    end, function()
      return mutate.done(made.id, o)
    end)
    ok(set[1], "the set that holds the file goes through: " .. tostring(set[2]))
    eq(done[1], nil, "done does not finish a task somebody is writing")
    eq(done[3] and done[3].code, "locked")
    ok(H.exists(made.path), "the task is still open")
    eq(vim.fn.glob(root .. "/lib.nvim/Backlog/TASKS/*.md"), "", "and not finished as well")
    ok(mutate.done(made.id, o), "a done afterwards works")
    ok(not H.exists(made.path))
  end

  -- ── a folder task leaves no lock file behind in the Backlog ─────────────
  do
    local _, o = setup()
    local made = assert(
      mutate.new("lib.nvim", vim.tbl_extend("force", o, { title = "Folder", folder = true }))
    )
    local done = assert(mutate.done(made.id, o))
    local left = {}
    for name in vim.fs.dir(vim.fs.dirname(done.to)) do
      left[#left + 1] = name
    end
    eq(left, { vim.fs.basename(done.to) }, "only the finished file is in the folder")
  end

  -- ── move while a set writes ─────────────────────────────────────────────
  do
    local root, o = setup()
    local made = assert(mutate.new("lib.nvim", vim.tbl_extend("force", o, { title = "Move me" })))
    local there = root .. "/cascade.nvim/ROADMAP/tasks/" .. made.slug .. ".md"
    local set, move = interleave(made.path, function()
      return mutate.set(made.id, { prio = 1 }, o)
    end, function()
      return moves.move(made.id, "cascade.nvim", o)
    end)
    ok(set[1], "the set that holds the file goes through: " .. tostring(set[2]))
    eq(move[1], nil, "move does not take away a task somebody is writing")
    eq(move[3] and move[3].code, "locked")
    ok(H.exists(made.path), "the task is where it was")
    ok(not H.exists(there), "and not in the other area as well")
    ok(moves.move(made.id, "cascade.nvim", o), "a move afterwards works")
    ok(H.exists(there) and not H.exists(made.path))
  end

  -- ── a moved folder task keeps no lock file ──────────────────────────────
  do
    local root, o = setup()
    local made =
      assert(mutate.new("lib.nvim", vim.tbl_extend("force", o, { title = "Box", folder = true })))
    assert(moves.move(made.id, "cascade.nvim", o))
    local left = {}
    for name in vim.fs.dir(root .. "/cascade.nvim/ROADMAP/tasks/" .. made.slug) do
      left[#left + 1] = name
    end
    eq(left, { made.slug .. ".md" }, "only the task file is in the folder")
  end

  -- ── reopen while a set writes into the finished file ────────────────────
  do
    local root, o = setup()
    local made = assert(mutate.new("lib.nvim", vim.tbl_extend("force", o, { title = "Again" })))
    local finished = assert(mutate.done(made.id, o)).to
    local open = root .. "/lib.nvim/ROADMAP/tasks/" .. made.slug .. ".md"
    local set, reopen = interleave(finished, function()
      return mutate.set(made.id, { ci = "green" }, o)
    end, function()
      return mutate.reopen(made.id, o)
    end)
    ok(set[1], "the set that holds the file goes through: " .. tostring(set[2]))
    eq(reopen[1], nil, "reopen does not take away a file somebody is writing")
    eq(reopen[3] and reopen[3].code, "locked")
    ok(H.exists(finished), "the finished file is where it was")
    ok(not H.exists(open), "and the task is not open as well")
    ok(mutate.reopen(made.id, o), "a reopen afterwards works")
    ok(H.read(open):find("ci: green", 1, true), "with what the set wrote")
    ok(not H.exists(finished))
  end

  -- ── reopen of a file that was written since it was read ─────────────────
  do
    local root, o = setup()
    local made = assert(mutate.new("lib.nvim", vim.tbl_extend("force", o, { title = "Edited" })))
    local finished = assert(mutate.done(made.id, o)).to
    local open = root .. "/lib.nvim/ROADMAP/tasks/" .. made.slug .. ".md"
    local fsio = require("tasks_nvim.fsio")
    local create = fsio.create_exclusive
    fsio.create_exclusive = function(path, content)
      if path == open then
        H.write(finished, H.read(finished) .. "\nA line of the editor.\n")
      end
      return create(path, content)
    end
    local ran, res, err, info = pcall(mutate.reopen, made.id, o)
    fsio.create_exclusive = create
    ok(ran, tostring(res))
    eq(res, nil, "reopen does not drop a line written meanwhile")
    eq(info and info.code, "conflict")
    ok(tostring(err):find("changed", 1, true), tostring(err))
    ok(H.read(finished):find("A line of the editor.", 1, true))
    ok(not H.exists(open), "nothing is left in ROADMAP")
  end

  -- ── a plan closed while a set writes its file ───────────────────────────
  for _, folder in ipairs({ false, true }) do
    local root, o = setup()
    local plans = require("tasks_nvim.plans")
    local made = assert(plans.new("lib.nvim", { root = root, today = TODAY, title = "Big plan" }))
    local path = vim.fs.normalize(made.path)
    if folder then
      local dir = path:gsub("%.md$", "")
      vim.fn.mkdir(dir, "p")
      assert((vim.uv or vim.loop).fs_rename(path, dir .. "/" .. vim.fs.basename(path)))
      path = dir .. "/" .. vim.fs.basename(path)
    end
    local set, close = interleave(path, function()
      return plans.set(made.id, { status = "doing" }, o)
    end, function()
      return plans.close(made.id, o)
    end)
    ok(set[1], "the set that holds the file goes through: " .. tostring(set[2]))
    eq(close[1], nil, "close does not take away a plan somebody is writing")
    ok(H.exists(path), "the plan is where it was")
    eq(vim.fn.glob(root .. "/lib.nvim/Backlog/FEATURES/*"), "", "and not finished as well")

    local done, err = plans.close(made.id, o)
    ok(done, "a close afterwards works: " .. tostring(err))
    ok(not H.exists(path))
    if folder then
      local left = {}
      for name in vim.fs.dir(vim.fs.dirname(done.to)) do
        left[#left + 1] = name
      end
      eq(left, { vim.fs.basename(done.to) }, "no lock file in the Backlog folder")
    end
  end
end
