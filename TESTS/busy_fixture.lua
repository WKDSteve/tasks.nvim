-- TESTS/busy_fixture.lua -- the fixture of the `tasks busy` specs: a vault and a repositories folder with a bare
-- origin, two worktrees that hold work, one that holds none, a testing.nvim snapshot that never counts, and the tasks
-- of the area (one claimed, one doing by hand, one with an expired claim, one only open).

---@diagnostic disable: need-check-nil, param-type-mismatch

local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")

return function(H)
  local eq, ok = H.eq, H.ok
  local claims = require("tasks_nvim.claims")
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

  return {
    root = root,
    repos = repos,
    dir = dir,
    wa = wa,
    wb = wb,
    wc = wc,
    snap = snap,
    fresh = fresh,
    claimed = claimed,
    by_hand = by_hand,
    git = git,
    config = config,
    commit = commit,
    repo = repo,
  }
end
