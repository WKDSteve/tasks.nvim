-- TESTS/tasks_release_notes_spec.lua -- what is in `<repo>@<tag>`: tasks by the commits between two tags, and the
-- plans that name the tag.
-- @scans-data

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local notes = require("tasks_nvim.release_notes")
  local cli = require("tasks_nvim.cli")

  local repos, root = H.tmpdir(), H.tmpdir()
  local repo = repos .. "/app"
  vim.fn.mkdir(repo, "p")
  local function git(args)
    local cmd = vim.list_extend({
      "git",
      "-C",
      repo,
      "-c",
      "user.name=t",
      "-c",
      "user.email=t@example.invalid",
      "-c",
      "commit.gpgsign=false",
      "-c",
      "tag.gpgsign=false",
      "-c",
      "core.hooksPath=none",
    }, args)
    local res = vim.system(cmd, { text = true }):wait()
    ok(res.code == 0, table.concat(args, " ") .. ": " .. (res.stderr or ""))
    return vim.trim(res.stdout or "")
  end
  local function commit(msg)
    git({ "commit", "-q", "--allow-empty", "-m", msg })
    return git({ "rev-parse", "HEAD" })
  end
  git({ "init", "-q" })
  local old = commit("one")
  git({ "tag", "v0.1.0" })
  local mid = commit("two")
  local late = commit("three")
  git({ "tag", "v0.2.0" })
  local after = commit("four")

  local function file(path, lines)
    H.write(root .. "/" .. path, "---\n" .. table.concat(lines, "\n") .. "\n---\n\nText.\n")
  end
  local function task(path, title, sha, status)
    file(path, {
      "title: " .. title,
      "status: " .. status,
      "created: 2026-01-01",
      "updated: 2026-01-02",
      ("commits: [app@%s]"):format(sha),
    })
  end
  task("app/Backlog/TASKS/2026-01-02_before.md", "before", old:sub(1, 7), "done")
  task("app/Backlog/TASKS/2026-01-02_inside.md", "inside", mid:sub(1, 9), "done")
  task("app/ROADMAP/tasks/open.md", "open", late, "open")
  task("app/ROADMAP/tasks/later.md", "later", after:sub(1, 7), "open")
  task("app/ROADMAP/tasks/foreign.md", "foreign", "0123456789", "open")
  file("app/ROADMAP/plans/ship.md", {
    "title: Ship",
    "status: doing",
    'release: ["app@v0.2.0"]',
    "created: 2026-01-01",
    "updated: 2026-01-01",
  })

  -- a git call goes through `git_cmd`: a foreign checkout's configuration starts no program while it is only read
  local git_cmd = require("tasks_nvim.git_cmd")
  local cmd_was, asked = git_cmd.cmd, {}
  git_cmd.cmd = function(args, env)
    asked[args[3]] = true
    return cmd_was(args, env)
  end
  local doc, err = notes.collect("app@v0.2.0", { root = root, repos_dir = repos })
  git_cmd.cmd = cmd_was
  eq(asked, { ["rev-parse"] = true, ["for-each-ref"] = true, ["rev-list"] = true })
  ok(doc, err)
  eq(doc.previous, "v0.1.0")
  eq(#doc.tasks, 2, vim.inspect(doc.tasks))
  eq(doc.tasks[1].id, "app/inside")
  eq(doc.tasks[1].done, true)
  eq(doc.tasks[2].id, "app/open")
  eq(doc.tasks[2].done, false)
  eq(doc.targets[1].id, "app/ship")

  -- the first tag has the whole history behind it
  local first = notes.collect("app@v0.1.0", { root = root, repos_dir = repos })
  eq(first.previous, nil)
  eq(#first.tasks, 1)
  eq(#first.targets, 0)

  local said, warned = {}, {}
  local function run(args)
    said, warned = {}, {}
    vim.list_extend(args, { "--vault=" .. root, "--repos-dir=" .. repos })
    return cli.run(args, {
      out = function(line)
        said[#said + 1] = line
      end,
      err = function(line)
        warned[#warned + 1] = line
      end,
    })
  end
  eq(run({ "release-notes", "app@v0.2.0" }), 0)
  has(table.concat(said, "\n"), "app/inside")
  eq(run({ "release-notes", "app@v0.2.0", "--format=json" }), 0)
  eq(vim.json.decode(table.concat(said, "\n")).schema, "tasks-release-notes/1")
  -- a list that may be short says so with the exit code, in both formats
  local collect_was = notes.collect
  notes.collect = function(...)
    local found, why = collect_was(...)
    found.incomplete = { "app/ROADMAP/tasks/locked.md" }
    return found, why
  end
  eq(run({ "release-notes", "app@v0.2.0" }), 1)
  has(table.concat(warned, "\n"), "locked.md")
  eq(run({ "release-notes", "app@v0.2.0", "--format=json" }), 1)
  eq(#vim.json.decode(table.concat(said, "\n")).incomplete, 1)
  notes.collect = collect_was
  -- no answer is never an empty list
  eq(run({ "release-notes", "app@v9.9.9" }), 2)
  has(table.concat(warned, "\n"), "no tag v9.9.9")
  eq(#said, 0)
  eq(run({ "release-notes", "gone@v0.2.0" }), 2)
  has(table.concat(warned, "\n"), "no checkout")
  eq(run({ "release-notes", "app@minor" }), 2)
end
