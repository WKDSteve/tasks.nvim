-- TESTS/tasks_busy_spec.lua -- `tasks busy <repo>`: who writes in a repository now (`tasks_nvim.busy`), read only:
-- the claimed and doing tasks of the area of that name, the worktrees with changes or commits not on origin/main, the
-- fresh commits on origin/main. A fixture repository with a bare origin, two worktrees that hold work, one that holds
-- none and a testing.nvim snapshot that never counts.
-- The CLI of it: `tasks_busy_cli_spec`.
-- @scans-data: lists only its own fixture vault and repositories in the temp folder

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local busy = require("tasks_nvim.busy")
  local claims = require("tasks_nvim.claims")

  -- ── the small parts ────────────────────────────────────────────────────────
  eq(busy.parse_since("2h"), 7200)
  eq(busy.parse_since("30m"), 1800)
  eq(busy.parse_since("90"), 90)
  ok(select(2, busy.parse_since("soon")), "not a duration")
  ok(select(2, busy.parse_since("0m")), "not zero")
  has(select(2, busy.parse_since("40d")), "at most 30 days")
  eq(busy.fmt_age(45), "45s")
  eq(busy.fmt_age(720), "12m")
  eq(busy.fmt_age(3 * 3600 + 5), "3h")
  eq(busy.fmt_age(2 * 86400), "2d")
  eq(busy.fmt_age(nil), "-")
  ok(busy.is_snapshot("C:\\Users\\x\\AppData\\Local\\Temp\\testing\\snap\\1a2b3c4d-xy\\tree"))
  ok(busy.is_snapshot("/home/x/.local/state/nvim/testing/snap/1a2b3c4d-xy/tree/"))
  ok(not busy.is_snapshot("/repos/lib.nvim/.claude/worktrees/tree"))
  local parsed = busy.parse_worktrees(table.concat({
    "worktree C:/r/lib.nvim",
    "HEAD 1111111111111111111111111111111111111111",
    "branch refs/heads/main",
    "",
    "worktree C:/r/lib.nvim/wt",
    "HEAD 2222222222222222222222222222222222222222",
    "detached",
    "locked",
    "",
    "worktree C:/gone",
    "HEAD 3333333333333333333333333333333333333333",
    "detached",
    "prunable gitdir file points to non-existent location",
    "",
  }, "\n"))
  eq(#parsed, 3)
  eq(parsed[1], { path = "C:/r/lib.nvim", branch = "main" })
  eq(parsed[2].branch, nil, "detached")
  eq(parsed[3].prunable, true)

  local X = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/busy_fixture.lua")(H)
  local root, dir, wa, wb, wc, snap = X.root, X.dir, X.wa, X.wb, X.wc, X.snap
  local repos, fresh, claimed, by_hand, git = X.repos, X.fresh, X.claimed, X.by_hand, X.git

  -- what may not change: the vault's files, the repository's refs and state
  local function snapshot_vault()
    local out = {}
    for name, kind in vim.fs.dir(root, { depth = 10 }) do
      if kind == "file" then
        out[name] = H.read(root .. "/" .. name)
      end
    end
    return out
  end
  local vault_before = snapshot_vault()
  local refs_before = git(dir, { "for-each-ref", "--format=%(refname) %(objectname)" })
  local status_a_before = git(wa, { "status", "--porcelain" })

  -- ── collect ────────────────────────────────────────────────────────────────
  local report = assert(busy.collect({ repo = "lib.nvim", repos_dir = repos, root = root }))
  eq(report.repo, "lib.nvim")
  eq(report.area, "lib.nvim")
  eq(report.busy, true)
  local ids = vim.tbl_map(function(t)
    return t.id
  end, report.tasks)
  eq(ids, { by_hand, claimed }, "claimed and doing, not the expired claim, not the idle task")
  eq(report.tasks[2].by, "chat-1")
  ok(report.tasks[2].until_ > claims.now(), "the claim's end")
  eq(report.tasks[1].by, nil, "doing by hand names nobody")

  local by_path = {}
  for _, w in ipairs(report.worktrees) do
    by_path[w.path] = w
  end
  eq(vim.tbl_count(by_path), 2, vim.inspect(report.worktrees))
  local a, b = by_path[wa], by_path[wb]
  ok(a and b, "worktrees A and B")
  eq(a.branch, "a")
  eq(a.dirty, 2, "a changed and a new file")
  eq(a.ahead, 0)
  ok(a.age and a.age < 3600, "changed just now")
  eq(b.dirty, 0)
  eq(b.ahead, 1)
  eq(by_path[wc], nil, "a worktree that holds nothing is no writer")
  eq(by_path[dir], nil, "the main checkout is on origin/main and clean")
  eq(by_path[snap], nil, "the snapshot of testing.nvim never counts")

  eq(#report.commits, 1, "only the fresh commit, not the seed of 2020")
  eq(report.commits[1].sha, fresh)
  eq(report.commits[1].files, { "lua/fresh.lua" })

  -- the window of the commits
  local narrow = assert(busy.collect({
    repo = dir,
    root = root,
    since = 60,
    now = os.time() + 3600,
  }))
  eq(#narrow.commits, 0, "an hour later the commit is out of a minute's window")
  eq(narrow.repo, "lib.nvim", "a path is taken as it is")

  -- read only
  eq(snapshot_vault(), vault_before, "the vault is unchanged")
  eq(git(dir, { "for-each-ref", "--format=%(refname) %(objectname)" }), refs_before, "no ref moved")
  eq(git(wa, { "status", "--porcelain" }), status_a_before, "the worktree is as it was")
end
