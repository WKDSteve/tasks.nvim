-- TESTS/tasks_busy_cli_spec.lua -- the CLI of `tasks busy <repo>` (`tasks_busy_spec` checks `busy.collect`): the
-- lines and the JSON of a busy repository, no fetch without --fetch, exit 0 for a free one, exit 2 for wrong use.
-- @scans-data: lists only its own fixture vault and repositories in the temp folder

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local cli = require("tasks_nvim.cli")

  local X = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/busy_fixture.lua")(H)
  local root, repos, wa, wb, fresh = X.root, X.repos, X.wa, X.wb, X.fresh
  local claimed, by_hand, git, config, commit, repo =
    X.claimed, X.by_hand, X.git, X.config, X.commit, X.repo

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
