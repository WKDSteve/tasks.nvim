-- TESTS/tasks_busy_spec.lua -- `tasks busy <repo>`: who writes in a repository now (`tasks_nvim.busy`), read only:
-- the claimed and doing tasks of the area of that name, the worktrees with changes or commits not on origin/main, the
-- fresh commits on origin/main. A fixture repository with a bare origin, two worktrees that hold work, one that holds
-- none and a testing.nvim snapshot that never counts.
-- @scans-data: lists only its own fixture vault and repositories in the temp folder

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local busy = require("tasks_nvim.busy")
  local claims = require("tasks_nvim.claims")
  local cli = require("tasks_nvim.cli")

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

  -- ── a fixture: a vault and a repositories folder ───────────────────────────
  local root = F.vault(H)
  local repos = H.tmpdir() .. "/repos"
  vim.fn.mkdir(repos, "p")
  local OLD = "2020-01-01T10:00:00+00:00"
  local function git(dir, args, env)
    local res =
      vim.system(vim.list_extend({ "git", "-C", dir }, args), { text = true, env = env }):wait()
    eq(res.code, 0, "git " .. table.concat(args, " ") .. ": " .. tostring(res.stderr))
    return vim.trim(res.stdout or "")
  end
  local function config(dir)
    git(dir, { "config", "core.autocrlf", "false" })
    git(dir, { "config", "user.name", "t" })
    git(dir, { "config", "user.email", "t@example.org" })
    git(dir, { "config", "commit.gpgsign", "false" })
    git(dir, { "config", "core.hooksPath", "/dev/null-no-hooks" })
  end
  local function commit(dir, file, text, msg, date)
    H.write(dir .. "/" .. file, text)
    git(dir, { "add", "--", file })
    local env = date and { GIT_AUTHOR_DATE = date, GIT_COMMITTER_DATE = date } or nil
    git(dir, { "commit", "-q", "-m", msg }, env)
  end
  -- origin (bare), the clone `lib.nvim` (the area of the fixture vault has the same name)
  local function repo(name)
    local origin = repos .. "/" .. name .. ".git"
    vim.fn.mkdir(origin, "p")
    git(origin, { "init", "-q", "--bare", "-b", "main" })
    local dir = repos .. "/" .. name
    vim.fn.mkdir(dir, "p")
    git(dir, { "init", "-q", "-b", "main" })
    config(dir)
    git(dir, { "remote", "add", "origin", origin })
    commit(dir, "README.md", "seed\n", "seed", OLD)
    git(dir, { "push", "-q", "origin", "main" })
    git(dir, { "fetch", "-q", "origin" })
    return dir
  end
  local dir = repo("lib.nvim")
  -- a fresh commit on origin/main (someone just landed)
  commit(dir, "lua/fresh.lua", "return 1\n", "fresh")
  git(dir, { "push", "-q", "origin", "main" })
  git(dir, { "fetch", "-q", "origin" })
  local fresh = git(dir, { "rev-parse", "HEAD" })
  -- worktree A: uncommitted changes; worktree B: a commit not on origin/main; worktree C: nothing
  -- beside the main checkout: inside it they would be untracked files of the main checkout
  local wa, wb, wc = dir .. "-wt-a", dir .. "-wt-b", dir .. "-wt-c"
  git(dir, { "worktree", "add", "-q", "-b", "a", wa, "origin/main" })
  git(dir, { "worktree", "add", "-q", "-b", "b", wb, "origin/main" })
  git(dir, { "worktree", "add", "-q", "--detach", wc, "origin/main" })
  H.write(wa .. "/lua/fresh.lua", "return 2\n")
  H.write(wa .. "/new.txt", "new\n")
  config(wb)
  commit(wb, "lua/b.lua", "return 'b'\n", "b work")
  -- a testing.nvim snapshot, dirty and ahead: never counts
  local snap = H.tmpdir() .. "/testing/snap/1a2b3c4d-xy/tree"
  vim.fn.mkdir(vim.fs.dirname(snap), "p")
  git(dir, { "worktree", "add", "-q", "--detach", snap, "HEAD" })
  git(dir, { "worktree", "lock", snap })
  H.write(snap .. "/scratch.txt", "x\n")

  -- the tasks: one claimed, one doing by hand, one with an expired claim, one only open
  local function task(slug, status)
    local meta = F.meta("Task " .. slug, status, {
      { "created", "2026-09-01" },
      { "updated", "2026-09-02" },
    })
    F.task(H, root, "lib.nvim", slug, meta, "\nBody of " .. slug .. ".\n")
    return "lib.nvim/" .. slug
  end
  local claimed = task("claimed", "open")
  local by_hand = task("by-hand", "doing")
  local stale = task("stale", "open")
  task("idle", "open")
  assert(claims.acquire(claimed, { root = root, by = "chat-1", for_ = "2h", index = false }))
  assert(
    claims.acquire(
      stale,
      { root = root, by = "chat-old", for_ = "1h", now = "2020-01-01T10:00:00Z", index = false }
    )
  )
  -- the expired claim is still a file; the task is open again (as after a crash and a hand edit)
  require("tasks_nvim.mutate").set(stale, { status = "open" }, { root = root, by = "chat-old" })
  ok(claims.read(root, stale), "the expired claim is there")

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

  -- ── the CLI ────────────────────────────────────────────────────────────────
  local function run(argv)
    local out, err = {}, {}
    local saved = vim.env.REPOS_DIR
    vim.env.REPOS_DIR = repos
    local code = cli.run(vim.list_extend(vim.deepcopy(argv), { "--vault=" .. root }), {
      out = function(t)
        out[#out + 1] = t
      end,
      err = function(t)
        err[#err + 1] = t
      end,
    })
    vim.env.REPOS_DIR = saved
    return { code = code, out = table.concat(out, "\n"), err = table.concat(err, "\n") }
  end
  -- no fetch without --fetch: a new commit on the origin stays unseen
  local other = repos .. "/other-clone"
  git(repos, { "clone", "-q", repos .. "/lib.nvim.git", other })
  config(other)
  commit(other, "late.txt", "late\n", "late")
  git(other, { "push", "-q", "origin", "main" })

  local r = run({ "busy", "lib.nvim" })
  eq(r.code, 1, r.err)
  ok(r.out:find("task\t" .. vim.pesc(claimed) .. "\t%a+\tchat%-1\t"), r.out)
  has(r.out, "task\t" .. by_hand .. "\tdoing\t-\t-\t")
  has(r.out, "worktree\t" .. wb .. "\tb\tdirty=0\tahead=1\t")
  has(r.out, "worktree\t" .. wa .. "\ta\tdirty=2\tahead=0\t")
  has(r.out, "commit\t" .. fresh:sub(1, 8) .. "\t")
  ok(not r.out:find("late.txt", 1, true), "nothing fetched")
  ok(
    vim.trim(r.out):match("\nbusy\tlib%.nvim\t2 task%(s%), 2 worktree%(s%), 1 commit%(s%)$"),
    r.out
  )

  local j = run({ "busy", "lib.nvim", "--format=json" })
  eq(j.code, 1)
  local doc = vim.json.decode(j.out)
  eq(doc.state, "busy")
  eq(#doc.worktrees, 2)
  eq(doc.commits[1].sha, fresh)

  local f = run({ "busy", "lib.nvim", "--fetch" })
  has(f.out, "late.txt", "--fetch sees the new commit")

  -- a repository nobody works in: free, exit 0
  repo("quiet")
  local q = run({ "busy", "quiet" })
  eq(q.code, 0, q.err)
  eq(q.out, "free\tquiet\n")

  -- wrong use: exit 2
  eq(run({ "busy" }).code, 2)
  eq(run({ "busy", "nope" }).code, 2)
  has(run({ "busy", "nope" }).err, "no such repository")
  eq(run({ "busy", "lib.nvim", "--since=soon" }).code, 2)
  eq(run({ "busy", "lib.nvim", "--format=md" }).code, 2)
end
