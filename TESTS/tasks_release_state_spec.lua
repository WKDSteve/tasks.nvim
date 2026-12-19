-- TESTS/tasks_release_state_spec.lua -- where the release of a plan or project stands (`tasks_nvim.release`): the tags of
-- the local checkout, the states tagged / due / open / unchecked, the suggested tag, `check` (`release-due`,
-- `release-missing`), the document `tasks.release_state` and the command `tasks releases`.
-- @scans-data: the folders it lists are the fixture vault and the fixture repositories in the temp folder

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local release = require("tasks_nvim.release")
  local check = require("tasks_nvim.check")
  local contract = require("tasks_nvim.contract")

  -- ── the words: a release tag, the newest one, a stage on it ──
  eq(release.semver("v1.2.3"), { 1, 2, 3 })
  eq(release.semver("0.4.10"), { 0, 4, 10 })
  for _, no in ipairs({ "v1.2", "v1.2.3-rc1", "nightly", "latest", "v1.2.3.4" }) do
    eq(release.semver(no), nil, no)
  end
  local tags = {
    { name = "v0.2.0", date = "2026-11-01" },
    { name = "v0.10.0", date = "2026-12-01" },
    { name = "v0.9.0", date = "2026-11-20" },
    { name = "nightly", date = "2026-12-10" },
  }
  eq(release.latest(tags), "v0.10.0", "newest by version, not by text or date")
  eq(release.bump("v0.10.0", "major"), "v1.0.0")
  eq(release.bump("v0.10.0", "minor"), "v0.11.0")
  eq(release.bump("v0.10.0", "patch"), "v0.10.1")
  eq(release.bump("nightly", "minor"), nil)

  -- ── judge: one target against the tags ──
  local minor = { repo = "r", want = "minor" }
  local exact = { repo = "r", want = "v0.11.0" }
  eq(release.judge(minor, false, nil, tags), { state = "open", suggest = "v0.11.0" })
  eq(release.judge(exact, false, nil, nil), { state = "open", suggest = "v0.11.0" })
  eq(release.judge(minor, true, "2026-12-05", nil), { state = "unchecked" })
  eq(release.judge(exact, true, "2026-12-05", nil), { state = "unchecked" })
  eq(
    release.judge(minor, true, "2026-12-05", tags),
    { state = "due", suggest = "v0.11.0" },
    "no release tag since the day it was finished"
  )
  eq(
    release.judge(minor, true, "2026-11-10", tags),
    { state = "tagged", tag = "v0.9.0" },
    "the first release tag made on or after the day it was finished"
  )
  eq(
    release.judge(minor, true, "2026-12-01", tags),
    { state = "tagged", tag = "v0.10.0" },
    "the day itself counts"
  )
  eq(
    release.judge(exact, true, "2026-12-05", tags),
    { state = "due", suggest = "v0.11.0" },
    "the exact tag is missing"
  )
  eq(
    release.judge({ repo = "r", want = "v0.9.0" }, true, "2026-12-05", tags),
    { state = "tagged", tag = "v0.9.0" },
    "the exact tag exists, whenever it was made"
  )
  eq(
    release.judge({ repo = "r", want = "v0.4.0" }, true, "2026-12-05", { { name = "0.4.0" } }),
    { state = "tagged", tag = "0.4.0" },
    "a tag without the v is the same release"
  )
  eq(
    release.judge(minor, true, "2026-12-05", {}),
    { state = "due" },
    "no release tag at all: nothing to build on"
  )

  eq(release.overdue("2026-12-01", "2026-12-08"), true, "seven days")
  eq(release.overdue("2026-12-02", "2026-12-08"), false, "six days")
  eq(release.overdue(nil, "2026-12-08"), false, "no day, no warning")

  -- ── a repository folder with real tags ──
  local repos = H.tmpdir() .. "/repos"
  vim.fn.mkdir(repos, "p")
  local function git(dir, args, env)
    local res =
      vim.system(vim.list_extend({ "git", "-C", dir }, args), { text = true, env = env }):wait()
    eq(res.code, 0, "git " .. table.concat(args, " ") .. ": " .. tostring(res.stderr))
  end
  local function repo(name, releases)
    local dir = repos .. "/" .. name
    vim.fn.mkdir(dir, "p")
    git(dir, { "init", "-q", "-b", "main" })
    git(dir, { "config", "user.name", "t" })
    git(dir, { "config", "user.email", "t@example.org" })
    git(dir, { "config", "commit.gpgsign", "false" })
    git(dir, { "config", "tag.gpgsign", "false" })
    git(dir, { "config", "core.hooksPath", "/dev/null-no-hooks" })
    for i, r in ipairs(releases) do
      H.write(dir .. "/f.txt", tostring(i))
      git(dir, { "add", "--", "f.txt" })
      local date = r.date .. "T12:00:00+00:00"
      git(
        dir,
        { "commit", "-q", "-m", "c" .. i },
        { GIT_AUTHOR_DATE = date, GIT_COMMITTER_DATE = date }
      )
      git(dir, { "tag", r.tag })
    end
    return dir
  end
  repo("appkit", {
    { tag = "v0.2.0", date = "2026-11-01" },
    { tag = "v0.3.0", date = "2026-12-01" },
  })

  -- each repository is read once, none before it is asked for
  local asked = {}
  local reader = release.tag_reader(function(name)
    asked[#asked + 1] = name
    return release.checkout_of(repos)(name)
  end)
  eq(asked, {}, "building the reader reads nothing")
  local got = reader("appkit")
  eq(
    vim.tbl_map(function(t)
      return t.name .. "@" .. t.date
    end, got),
    { "v0.2.0@2026-11-01", "v0.3.0@2026-12-01" }
  )
  reader("appkit")
  reader("AppKit")
  eq(reader("ghost"), nil, "no checkout: no tags, no error")
  reader("ghost")
  eq(asked, { "appkit", "ghost" }, "once per repository, whatever the case")

  -- ── the vault: plans and projects, open and finished ──
  local root = F.vault(H)
  local function put(rel, text)
    H.write(root .. "/" .. rel, text)
  end
  local function plan(slug, extra)
    put(
      "lib.nvim/ROADMAP/plans/" .. slug .. ".md",
      "---\ntitle: "
        .. slug
        .. "\nstatus: doing\n"
        .. extra
        .. "created: 2026-01-01\n---\n\nGoal.\n"
    )
  end
  local function finished(day, slug, kind, rel)
    put(
      "lib.nvim/Backlog/FEATURES/" .. day .. "_" .. slug .. ".md",
      "---\ntitle: "
        .. slug
        .. "\nstatus: done\nclosed_kind: "
        .. kind
        .. "\nrelease: "
        .. rel
        .. "\ncreated: 2026-01-01\nupdated: "
        .. day
        .. "\n---\n\nGoal.\n"
    )
  end
  plan("open-stage", "release: [appkit@minor]\n")
  finished("2026-11-10", "tagged-stage", "plan", "[appkit@minor]")
  finished("2026-12-05", "due-stage", "plan", "[appkit@minor]")
  finished("2026-12-05", "due-exact", "project", "[appkit@v0.4.0]")
  finished("2026-12-18", "fresh-exact", "plan", "[appkit@v0.5.0]")
  finished("2026-12-05", "no-checkout", "plan", "[ghost@v1.0.0]")
  finished("2026-12-05", "no-release", "plan", "[]")

  local function states()
    local srcs = release.sources({ root = root })
    local out = {}
    for _, s in ipairs(release.states(srcs, reader)) do
      out[s.id:match("[^/]+$") .. "@" .. s.repo .. "@" .. s.want] = s.state
        .. (s.tag and (" " .. s.tag) or "")
        .. (s.suggest and (" ->" .. s.suggest) or "")
    end
    return out
  end
  eq(states(), {
    ["open-stage@appkit@minor"] = "open ->v0.4.0",
    ["tagged-stage@appkit@minor"] = "tagged v0.3.0",
    ["due-stage@appkit@minor"] = "due ->v0.4.0",
    ["due-exact@appkit@v0.4.0"] = "due ->v0.4.0",
    ["fresh-exact@appkit@v0.5.0"] = "due ->v0.5.0",
    ["no-checkout@ghost@v1.0.0"] = "unchecked",
  })

  -- ── check: release-due is a hint, release-missing a warning after seven days, unchecked is nothing ──
  local o = { root = root, today = "2026-12-20", repos_dir = repos }
  local function findings()
    local res = assert(check.run(o))
    local out = {}
    for _, f in ipairs(vim.list_extend(vim.deepcopy(res.findings), res.hints or {})) do
      if f.code == "release-due" or f.code == "release-missing" then
        out[#out + 1] = f.code .. " " .. f.id .. " " .. f.severity
      end
    end
    table.sort(out)
    return out
  end
  eq(findings(), {
    "release-due lib.nvim/due-stage info",
    "release-due lib.nvim/fresh-exact info",
    "release-missing lib.nvim/due-exact warn",
  })
  -- six days after the finish day the exact tag is still only a hint
  o.today = "2026-12-11"
  eq(findings(), {
    "release-due lib.nvim/due-exact info",
    "release-due lib.nvim/due-stage info",
    "release-due lib.nvim/fresh-exact info",
  }, "the exact tag of due-exact is only 6 days late: a hint")
  o.today = "2026-12-20"

  -- a tag made since: nothing due any more
  local appkit = repos .. "/appkit"
  H.write(appkit .. "/f.txt", "3")
  git(appkit, { "add", "--", "f.txt" })
  git(appkit, { "commit", "-q", "-m", "c3" }, {
    GIT_AUTHOR_DATE = "2026-12-19T12:00:00+00:00",
    GIT_COMMITTER_DATE = "2026-12-19T12:00:00+00:00",
  })
  git(appkit, { "tag", "v0.4.0" })
  reader = release.tag_reader(release.checkout_of(repos))
  eq(
    findings(),
    { "release-due lib.nvim/fresh-exact info" },
    "the exact and the stage tag now exist"
  )

  -- no git call without a finished plan that names a release; none for a vault without a field
  local calls = 0
  local orig = release.tag_reader
  release.tag_reader = function(dir_of)
    calls = calls + 1
    return orig(dir_of)
  end
  local plain = F.vault(H)
  eq(assert(check.run({ root = plain, today = "2026-12-20", repos_dir = repos })).errors, 0)
  eq(calls, 0, "a vault without a release: no reader is even built")
  release.tag_reader = orig

  -- ── the document ──
  ok(vim.tbl_contains(contract.CAPABILITIES, "release_state"))
  local doc = assert(contract.release_state({}, { root = root, repos_dir = repos }))
  eq(doc.kind, "tasks.release_state")
  local by = {}
  for _, i in ipairs(doc.items) do
    by[i.id:match("[^/]+$")] = i
  end
  eq(by["due-stage"].state, "tagged", "v0.4.0 was made on 2026-12-19")
  eq(by["due-stage"].tag, "v0.4.0")
  eq(by["fresh-exact"].suggest, "v0.5.0")
  eq(by["no-checkout"].state, "unchecked")
  eq(by["no-checkout"].tag, nil)
  eq(by["open-stage"].finished, false)
  eq(by["tagged-stage"].since, "2026-11-10")
  local _, err = contract.release_state({ area = "nope" }, { root = root, repos_dir = repos })
  eq(err.code, "not_found")
  local none =
    assert(contract.release_state({ area = "cascade.nvim" }, { root = root, repos_dir = repos }))
  eq(#none.items, 0, "an area filter")

  -- ── the command ──
  local lines = {}
  local code = require("tasks_nvim.cli").run(
    { "--vault=" .. root, "releases", "lib.nvim", "--repos-dir=" .. repos },
    {
      out = function(s)
        lines[#lines + 1] = s
      end,
      err = function(s)
        lines[#lines + 1] = s
      end,
    }
  )
  eq(code, 0)
  local text = table.concat(lines, "\n")
  ok(text:find("lib.nvim/fresh-exact\tappkit@v0.5.0\tdue\t\tv0.5.0", 1, true), text)
  ok(text:find("lib.nvim/no-checkout\tghost@v1.0.0\tunchecked", 1, true), text)
end
