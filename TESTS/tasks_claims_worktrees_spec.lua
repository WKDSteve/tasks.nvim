-- TESTS/tasks_claims_worktrees_spec.lua -- the claims live in the git folder every worktree of a clone shares
-- (`git rev-parse --git-common-dir`): a claim made in one checkout holds in the other one (`read`, `list`, `guard`,
-- `acquire`, the CLI's `list`), and the checkouts keep no `.claims/` of their own. A claim an older tasks.nvim left in a
-- checkout is still read there and moves into the shared folder on the next write. A vault without git, or one below
-- the top of its repository, keeps its claims in `<root>/.claims` as before.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local R =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/vault_remote_fixture.lua")(H)
  local git, F = R.git, R.F
  local claims = require("tasks_nvim.claims")
  local index = require("tasks_nvim.index")
  local uv = vim.uv or vim.loop

  local root = F.vault(H)
  eq(select(2, git(root, { "init", "-q", "-b", "main" })), 0, "git init")
  R.configure(root)
  F.task(H, root, "lib.nvim", "shared", F.meta("Shared", "open"))
  F.task(H, root, "lib.nvim", "more", F.meta("More", "open"))
  F.task(H, root, "lib.nvim", "finish", F.meta("Finish", "open"))
  ok(index.write_all({ root = root }), "indexes")
  git(root, { "add", "." })
  eq(select(2, git(root, { "commit", "-q", "-m", "seed" })), 0, "seed commit")
  local wt = H.tmpdir() .. "/second-checkout"
  eq(select(2, git(root, { "worktree", "add", "-q", "--detach", wt, "HEAD" })), 0, "worktree")
  local common = git(root, { "rev-parse", "--path-format=absolute", "--git-common-dir" })
  local id = "lib.nvim/shared"

  -- one folder for both checkouts, in the shared git folder
  local function real(p)
    return uv.fs_realpath(p) or p
  end
  eq(real(claims.dir(root)), real(common .. "/.claims"), "the main checkout's folder")
  eq(claims.dir(wt), claims.dir(root), "the worktree's folder is the same")

  -- a claim in the main checkout holds in the worktree
  local res, err = claims.acquire(id, { root = root, by = "one" })
  ok(res, "claim in the main checkout: " .. tostring(err))
  ok(H.exists(common .. "/.claims/lib.nvim/shared.json"), "the claim is in the shared git folder")
  ok(not uv.fs_stat(root .. "/.claims"), "the main checkout keeps no .claims/")
  local seen = claims.read(wt, id)
  ok(seen and seen.by == "one", "the worktree reads the claim: " .. vim.inspect(seen))
  eq((claims.list(wt)[id] or {}).by, "one", "and lists it")
  local free, gerr = claims.guard(wt, id, { by = "two" })
  eq(free, nil, "a write of somebody else in the worktree is refused")
  ok(tostring(gerr):find("claimed by one", 1, true), tostring(gerr))
  local second, serr = claims.acquire(id, { root = wt, by = "two" })
  eq(second, nil, "a second claim in the worktree is refused")
  ok(tostring(serr):find("claimed by one", 1, true), tostring(serr))
  local code, said = R.run(wt, { "list", "lib.nvim" })
  eq(code, 0, said)
  ok(said:find("claim: one until", 1, true), "the CLI in the worktree shows the claim: " .. said)
  ok(not uv.fs_stat(wt .. "/.claims"), "the worktree keeps no .claims/ either")

  -- the owner gives it back from the other checkout
  ok(claims.release(id, { root = wt, by = "one" }), "release in the worktree")
  eq(claims.read(root, id), nil, "gone for the main checkout too")

  -- the move: an older tasks.nvim left a claim in the worktree's checkout
  H.write(
    wt .. "/.claims/lib.nvim/shared.json",
    '{\n  "by": "old",\n  "since": "2026-01-01T00:00:00Z",\n  "until": "2099-01-01T00:00:00Z"\n}\n'
  )
  eq((claims.read(wt, id) or {}).by, "old", "still read where it lies")
  eq((claims.list(wt)[id] or {}).by, "old", "and listed")
  eq(claims.read(root, id), nil, "the other checkout does not see it yet")
  ok(claims.acquire("lib.nvim/more", { root = wt, by = "two" }), "the next write in the worktree")
  eq((claims.read(root, id) or {}).by, "old", "moved: the main checkout sees it now")
  ok(not H.exists(wt .. "/.claims/lib.nvim/shared.json"), "the old file is gone")
  ok(claims.release(id, { root = root, by = "old" }), "and it is released as any claim")

  ---A claim file as an older or another tasks.nvim writes it.
  local function claim_doc(by, until_)
    return ('{\n  "by": "%s",\n  "since": "2026-01-01T00:00:00Z",\n  "until": "%s"\n}\n'):format(
      by,
      until_
    )
  end

  -- a claim left in a checkout and one in the shared folder, both valid: the one that runs longer wins (the shared one
  -- here), the old file goes on the next write
  ok(claims.acquire(id, { root = root, by = "one" }), "a shared claim")
  H.write(
    wt .. "/.claims/lib.nvim/shared.json",
    claim_doc("stale", claims.add_seconds(claims.now(), 600))
  )
  eq((claims.read(wt, id) or {}).by, "one", "the shared claim wins")
  eq((claims.list(wt)[id] or {}).by, "one", "also in the list")
  ok(claims.acquire("lib.nvim/more", { root = wt, by = "two", renew = true }), "a write")
  ok(not H.exists(wt .. "/.claims/lib.nvim/shared.json"), "the stale file is gone")
  eq((claims.read(root, id) or {}).by, "one", "the shared claim is untouched")
  ok(claims.release(id, { root = root, by = "one" }), "released")

  -- an expired claim in the shared folder never hides a valid one an older tasks.nvim left in the checkout
  H.write(common .. "/.claims/lib.nvim/shared.json", claim_doc("gone", "2026-01-01T04:00:00Z"))
  local old_file = wt .. "/.claims/lib.nvim/shared.json"
  H.write(old_file, claim_doc("X", "2099-01-01T00:00:00Z"))
  local held, _, where = claims.read(wt, id)
  eq((held or {}).by, "X", "read gives the valid old claim")
  eq(real(where or ""), real(old_file), "and names the file it lies in")
  eq((claims.list(wt)[id] or {}).by, "X", "list too")
  local taken, terr = claims.acquire(id, { root = wt, by = "Z" })
  eq(taken, nil, "a claim of somebody else is refused")
  ok(tostring(terr):find("claimed by X", 1, true), tostring(terr))
  ok(
    claims.acquire("lib.nvim/more", { root = wt, by = "two", renew = true }),
    "a write moves the old claims"
  )
  eq((claims.read(root, id) or {}).by, "X", "the valid claim moved over the expired one")
  ok(not H.exists(old_file), "the old file is gone")
  ok(claims.release(id, { root = root, by = "X" }), "released")

  -- check names the file of an orphaned old claim where it lies (not the shared folder, where there is none)
  local orphan = wt .. "/.claims/lib.nvim/finished.json"
  H.write(orphan, claim_doc("X", "2099-01-01T00:00:00Z"))
  local report = assert(require("tasks_nvim.check").run({ root = wt, area = "lib.nvim" }))
  local named
  for _, f in ipairs(report.findings) do
    if f.code == "claim-orphan" then
      named = f
    end
  end
  ok(named, "the orphaned old claim is found: " .. vim.inspect(report.findings))
  ok(
    named and named.path == orphan and tostring(named.message):find(orphan, 1, true),
    "and named where it lies: " .. vim.inspect(named)
  )
  vim.fn.delete(orphan)

  -- the move writes the text it read: a second read of the old file that fails (a lock of another program) never
  -- writes an empty claim and drops the valid one
  local fsio = require("tasks_nvim.fsio")
  H.write(common .. "/.claims/lib.nvim/shared.json", claim_doc("gone", "2026-01-01T04:00:00Z"))
  H.write(old_file, claim_doc("X", "2099-01-01T00:00:00Z"))
  local read, reads = fsio.read, 0
  fsio.read = function(p, ...)
    if fsio.norm(p) == fsio.norm(old_file) then
      reads = reads + 1
      if reads > 1 then
        return nil, "locked"
      end
    end
    return read(p, ...)
  end
  local moved_ok, moved_err =
    pcall(claims.acquire, "lib.nvim/more", { root = wt, by = "two", renew = true })
  fsio.read = read
  ok(moved_ok and moved_err, "a write moves the old claim: " .. tostring(moved_err))
  eq((claims.read(root, id) or {}).by, "X", "the claim moved whole")
  ok(claims.release(id, { root = root, by = "X" }), "released")

  -- the first read of the old file fails (a lock of another program): the move does not know the claim, so it keeps the
  -- file where it lies (still read) and moves it on a later write
  H.write(old_file, claim_doc("X", "2099-01-01T00:00:00Z"))
  local first_reads = 0
  fsio.read = function(p, ...)
    if fsio.norm(p) == fsio.norm(old_file) then
      first_reads = first_reads + 1
      return nil, "locked"
    end
    return read(p, ...)
  end
  local kept_ok, kept_err =
    pcall(claims.acquire, "lib.nvim/more", { root = wt, by = "two", renew = true })
  fsio.read = read
  ok(kept_ok and kept_err, "a write with an unreadable old claim: " .. tostring(kept_err))
  ok(first_reads > 0, "the old file was read")
  ok(H.exists(old_file), "the old claim that could not be read stays where it lies")
  eq((claims.read(wt, id) or {}).by, "X", "and still holds the task")
  ok(
    claims.acquire("lib.nvim/more", { root = wt, by = "two", renew = true }),
    "a later write moves it"
  )
  ok(not H.exists(old_file), "moved now")
  eq((claims.read(root, id) or {}).by, "X", "whole")
  ok(claims.release(id, { root = root, by = "X" }), "released")

  -- `done` in the worktree gives back the claim taken in the main checkout: nothing is left in the shared folder
  ok(claims.acquire("lib.nvim/finish", { root = root, by = "three" }), "claim in the main checkout")
  local dcode, dsaid = R.run(wt, { "done", "lib.nvim/finish", "--by=three" })
  eq(dcode, 0, dsaid)
  eq(claims.read(root, "lib.nvim/finish"), nil, "done in the worktree released the claim")
  ok(not H.exists(common .. "/.claims/lib.nvim/finish.json"), "no file left in the shared folder")

  -- a vault without git: the root, as before
  local plain = F.vault(H)
  F.task(H, plain, "lib.nvim", "alone", F.meta("Alone", "open"))
  eq(claims.dir(plain), plain .. "/.claims", "no git: the vault root")
  ok(claims.acquire("lib.nvim/alone", { root = plain, by = "one" }), "claim without git")
  ok(H.exists(plain .. "/.claims/lib.nvim/alone.json"), "in the vault root")
  eq(H.read(plain .. "/.claims/.gitignore"), "*\n", "never reaches git")

  -- a folder below the top of a repository: its own root (no `.git` there)
  local below = root .. "/lib.nvim"
  eq(claims.dir(below), below .. "/.claims", "below the top: the folder itself")
end
