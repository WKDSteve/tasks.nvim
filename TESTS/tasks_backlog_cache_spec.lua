-- TESTS/tasks_backlog_cache_spec.lua -- the finished tasks kept between calls (`tasks_nvim.backlog_cache`): a call
-- that finds every Backlog folder as it was is served from the cache, a changed, new or deleted task file (its folder
-- changed) is seen on the next call, a file edited in place shows up after `SWEEP_SECONDS`, and a folder too young to
-- be trusted scans again. `tasks.finished` reads through it.

---@diagnostic disable: need-check-nil
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local cache = require("tasks_nvim.backlog_cache")
  local contract = require("tasks_nvim.contract")
  local model = require("tasks_nvim.model")
  local uv = vim.uv or vim.loop

  local root = F.vault(H)
  local tasks_dir = root .. "/lib.nvim/Backlog/TASKS"
  local features_dir = root .. "/lib.nvim/Backlog/FEATURES"

  -- a fixed clock: the folders get times well in the past (never "racy"), and every step moves them to a new one
  local NOW = os.time()
  local clock = NOW
  cache.clock = function()
    return clock
  end
  local age = 1000
  ---@param dir string
  local function settle(dir)
    age = age + 10
    assert(uv.fs_utime(dir, NOW - age, NOW - age))
  end
  local function settle_all()
    settle(tasks_dir)
    settle(features_dir)
  end
  ---@param path string
  ---@param title string
  local function write(path, title)
    H.write(path, F.text(F.meta(title, "done", { { "created", "2026-11-20" } })))
    -- an old file time too, so the parse cache keeps it (a change must be found by the size or the time)
    assert(uv.fs_utime(path, NOW - 5000, NOW - 5000))
  end
  ---@return table<string, string> titles  slug -> title
  ---@return integer hits
  ---@return integer scans
  local function look()
    local before = vim.deepcopy(cache.counts)
    local entries = assert(cache.entries(root, "lib.nvim"))
    local titles = {}
    for _, e in ipairs(entries) do
      titles[e.task.slug] = e.task.title
    end
    return titles, cache.counts.hits - before.hits, cache.counts.scans - before.scans
  end

  cache.reset()
  model.reset_parse_cache()
  write(tasks_dir .. "/2026-11-27_alpha.md", "Alpha")
  write(tasks_dir .. "/2026-11-28_beta.md", "Beta")
  settle_all()

  -- ── the first call scans, the second is served ─────────────────────────────
  local titles, hits, scans = look()
  eq(titles, { alpha = "Alpha", beta = "Beta" })
  eq({ hits, scans }, { 0, 1 }, "the first call scans")
  titles, hits, scans = look()
  eq(titles, { alpha = "Alpha", beta = "Beta" })
  eq({ hits, scans }, { 1, 0 }, "nothing changed: served from the cache")

  -- newest first, the same day by id, undated last
  write(tasks_dir .. "/undated.md", "Undated")
  write(tasks_dir .. "/2026-11-28_aaa.md", "Aaa")
  settle(tasks_dir)
  local order = vim.tbl_map(function(e)
    return e.task.slug
  end, assert(cache.entries(root, "lib.nvim")))
  eq(order, { "aaa", "beta", "alpha", "undated" })
  os.remove(tasks_dir .. "/undated.md")
  os.remove(tasks_dir .. "/2026-11-28_aaa.md")
  settle(tasks_dir)
  look()

  -- ── a changed file: written through a temp sibling and a rename, its folder changed ───────────────────────────
  write(tasks_dir .. "/2026-11-27_alpha.md", "Alpha, renamed")
  settle(tasks_dir)
  titles, hits, scans = look()
  eq(titles.alpha, "Alpha, renamed", "a changed file is seen")
  eq({ hits, scans }, { 0, 1 })

  -- ── a new file, in the other bucket ────────────────────────────────────────
  write(features_dir .. "/2026-11-28_gamma.md", "Gamma")
  settle(features_dir)
  titles = look()
  eq(titles.gamma, "Gamma", "a new file is seen")

  -- ── a deleted file ─────────────────────────────────────────────────────────
  ok(os.remove(tasks_dir .. "/2026-11-28_beta.md"))
  settle(tasks_dir)
  titles = look()
  eq(titles.beta, nil, "a deleted file is gone")

  -- ── a folder task: a change inside its folder is seen, though the bucket stays as it was ──────────────────────
  vim.fn.mkdir(tasks_dir .. "/2026-11-28_delta", "p")
  write(tasks_dir .. "/2026-11-28_delta/2026-11-28_delta.md", "Delta")
  settle(tasks_dir .. "/2026-11-28_delta")
  settle(tasks_dir)
  titles = look()
  eq(titles.delta, "Delta", "a folder task is read")
  write(tasks_dir .. "/2026-11-28_delta/2026-11-28_delta.md", "Delta, edited")
  settle(tasks_dir .. "/2026-11-28_delta")
  titles, hits, scans = look()
  eq(titles.delta, "Delta, edited", "a change inside a folder task's folder is seen")
  eq({ hits, scans }, { 0, 1 })

  -- ── a file edited in place (no folder changed): seen after SWEEP_SECONDS ─────────────────────────────────────
  settle(tasks_dir)
  look()
  write(tasks_dir .. "/2026-11-27_alpha.md", "Alpha, by hand and longer")
  -- the folder back to the very time it had (whole seconds, so nothing is lost on the way)
  assert(uv.fs_utime(tasks_dir, NOW - age, NOW - age))
  titles, hits = look()
  eq(hits, 1, "in place: the folders look the same, the cache answers")
  eq(titles.alpha, "Alpha, renamed", "the edit in place is not seen yet")
  clock = clock + cache.SWEEP_SECONDS
  titles, hits, scans = look()
  eq({ hits, scans }, { 0, 1 }, "after SWEEP_SECONDS the area is scanned again")
  eq(titles.alpha, "Alpha, by hand and longer", "and the edit in place is seen")

  -- ── a folder too young to be trusted: the next call scans again ────────────────────────────────────────────
  assert(uv.fs_utime(tasks_dir, clock, clock))
  look()
  local _, hits2, scans2 = look()
  eq({ hits2, scans2 }, { 0, 1 }, "a young folder is never trusted")
  settle_all()
  look()
  _, hits2 = look()
  eq(hits2, 1, "once it is old, it is trusted again")

  -- ── tasks.finished reads through it ───────────────────────────────────────
  assert(contract.finished({ area = "lib.nvim", limit = 100 }, { root = root }))
  local before = cache.counts.hits
  local doc = assert(contract.finished({ area = "lib.nvim", limit = 100 }, { root = root }))
  ok(cache.counts.hits > before, "tasks.finished asks the cache")
  eq(doc.total, 3)
  write(tasks_dir .. "/2026-11-28_epsilon.md", "Epsilon")
  settle(tasks_dir)
  doc = assert(contract.finished({ area = "lib.nvim", limit = 100 }, { root = root }))
  eq(doc.total, 4, "a new finished task is counted on the next call")
  eq(doc.items[1].done, "2026-11-28")

  -- ── tasks.history reads through it too: `done` and `created` of the day ──────────────────────────────────────
  ---@return table point  the day 2026-11-28
  local function history_day()
    local h = assert(
      contract.history(
        { area = "lib.nvim", since = "2026-11-28", ["until"] = "2026-11-28" },
        { root = root }
      )
    )
    return h.points[1]
  end
  history_day()
  before = cache.counts.hits
  local day = history_day()
  ok(cache.counts.hits > before, "tasks.history asks the cache")
  eq(day.done, 3, "gamma, delta and epsilon were finished on the day")
  write(tasks_dir .. "/2026-11-28_zeta.md", "Zeta")
  settle(tasks_dir)
  eq(history_day().done, 4, "a new finished task is counted on the next call")

  -- ── the snapshot reads through it: the reminders of finished tasks and the finished items of the projects ─────
  local projects = require("tasks_nvim.projects")
  local function reminder_ids()
    local snap = assert(contract.snapshot({ root = root }))
    return vim.tbl_map(function(r)
      return r.id
    end, snap.reminders)
  end
  H.write(
    tasks_dir .. "/2026-11-28_eta.md",
    F.text(F.meta("Eta", "done", { { "created", "2026-11-20" }, { "remind", "2026-12-05" } }))
  )
  assert(uv.fs_utime(tasks_dir .. "/2026-11-28_eta.md", NOW - 5000, NOW - 5000))
  settle(tasks_dir)
  eq(reminder_ids(), { "lib.nvim/eta" }, "a finished task with a reminder is in the snapshot")
  before = cache.counts.hits
  eq(reminder_ids(), { "lib.nvim/eta" })
  ok(cache.counts.hits > before, "the snapshot asks the cache")
  H.write(
    tasks_dir .. "/2026-11-28_theta.md",
    F.text(F.meta("Theta", "done", { { "created", "2026-11-20" }, { "remind", "2026-12-01" } }))
  )
  assert(uv.fs_utime(tasks_dir .. "/2026-11-28_theta.md", NOW - 5000, NOW - 5000))
  settle(tasks_dir)
  eq(
    reminder_ids(),
    { "lib.nvim/theta", "lib.nvim/eta" },
    "a new reminder is seen, the oldest date first"
  )
  local slugs = {}
  for _, item in ipairs(projects.finished_items({ root = root })) do
    slugs[item.slug] = true
  end
  ok(
    slugs.theta and slugs.zeta and slugs.alpha,
    "projects.finished_items gives every finished task"
  )
  before = cache.counts.hits
  projects.finished_items({ root = root })
  ok(cache.counts.hits > before, "projects.finished_items asks the cache")

  cache.clock = os.time
  cache.reset()

  -- ── the parse cache, full: it keeps what it has (clearing it emptied it on every scan of a bigger vault) ────────
  local max = model.PARSE_CACHE_MAX
  model.PARSE_CACHE_MAX = 3
  model.reset_parse_cache()
  local paths = {}
  for i = 1, 4 do
    paths[i] = tasks_dir .. ("/2026-11-0%d_full-%d.md"):format(i, i)
    write(paths[i], "Full " .. i)
  end
  local parse_text, parses = model.parse_text, 0
  model.parse_text = function(...)
    parses = parses + 1
    return parse_text(...)
  end
  for _ = 1, 2 do
    for _, p in ipairs(paths) do
      model.from_file(p, { area = "lib.nvim", location = "backlog" })
    end
  end
  eq(parses, 5, "four files, three kept: the second round parses only the one that did not fit")

  -- full of a file that is gone (`done` moves files): the dead entry makes room for a new one
  ok(os.remove(paths[1]))
  -- the look for dead entries is spaced out (a stat per entry); here it may run again at once
  local prune_seconds = model.PARSE_CACHE_PRUNE_SECONDS
  model.PARSE_CACHE_PRUNE_SECONDS = 0
  parses = 0
  for _ = 1, 2 do
    model.from_file(paths[4], { area = "lib.nvim", location = "backlog" })
  end
  eq(parses, 1, "the dead entry was dropped, the new file is kept: the second look is no parse")

  model.parse_text = parse_text
  model.PARSE_CACHE_PRUNE_SECONDS = prune_seconds
  model.PARSE_CACHE_MAX = max
  model.reset_parse_cache()
end
