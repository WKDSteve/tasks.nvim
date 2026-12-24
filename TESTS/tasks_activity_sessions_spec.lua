-- TESTS/tasks_activity_sessions_spec.lua -- `tasks.activity` with `by: session`: the runs of commits of a vault with
-- fixed commit times, what they made and finished, the pause, and a vault without a repository.
-- @scans-data

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local api = require("tasks_nvim.api")
  local cli = require("tasks_nvim.cli")

  local root = H.tmpdir()
  local function git(args, at)
    local env = at and { GIT_AUTHOR_DATE = at, GIT_COMMITTER_DATE = at } or nil
    local cmd = vim.list_extend({
      "git",
      "-C",
      root,
      "-c",
      "user.name=t",
      "-c",
      "user.email=t@example.invalid",
      "-c",
      "commit.gpgsign=false",
      "-c",
      "core.hooksPath=none",
      "-c",
      "core.autocrlf=false",
    }, args)
    local res = vim.system(cmd, { text = true, env = env }):wait()
    ok(res.code == 0, table.concat(args, " ") .. ": " .. (res.stderr or ""))
  end

  local function write(path, text)
    H.write(root .. "/" .. path, text)
  end
  local function body(name)
    -- long enough for git to see a move as a rename
    return "---\ntitle: " .. name .. "\n---\n\n" .. ("A line about " .. name .. ".\n"):rep(8)
  end
  local function move(from, to)
    vim.fn.mkdir(vim.fs.dirname(root .. "/" .. to), "p")
    git({ "mv", from, to })
  end
  -- epochs, so that the pauses do not depend on the zone of this machine
  local base = os.time({ year = 2026, month = 3, day = 2, hour = 12 })
  local function commit(minutes)
    git({ "add", "-A" })
    git({ "commit", "-q", "--allow-empty", "-m", "c" }, ("%d +0000"):format(base + minutes * 60))
  end
  local function at(minutes)
    return os.date("%Y-%m-%dT%H:%M", base + minutes * 60)
  end

  local function call(params)
    local text = api.call(
      "activity",
      vim.json.encode({ params = params }),
      { root = root, today = "2026-03-10" }
    )
    local doc = vim.json.decode(text)
    return doc, text
  end
  local function rows(doc)
    local out = {}
    for _, s in ipairs(doc.sessions) do
      out[#out + 1] = table.concat({ s.start, s["end"], s.commits, s.created, s.finished }, " ")
    end
    return table.concat(out, "\n")
  end

  write("app/ROADMAP/tasks/a.md", body("a"))
  local window = { by = "session", since = "2026-03-01", ["until"] = "2026-03-09" }
  local doc = call(window)
  eq(doc.unavailable, "no_repository", "a vault without git says so")
  eq(#doc.sessions, 0, "and has no sessions")
  eq(#call({ since = "2026-03-01" }).rows, 10, "day still answers")

  git({ "init", "-q" })
  commit(0) -- a is made
  write("app/ROADMAP/tasks/b.md", body("b"))
  commit(20) -- b is made
  move("app/ROADMAP/tasks/a.md", "app/Backlog/TASKS/2026-03-02_a.md")
  commit(80) -- a is finished, exactly 60 minutes later
  move("app/ROADMAP/tasks/b.md", "other/ROADMAP/tasks/b.md")
  commit(141) -- a move to another area: nothing made, 61 minutes later
  write("other/ROADMAP/tasks/c/c.md", body("c"))
  write("other/ROADMAP/tasks/c/notes.md", body("notes"))
  commit(1000) -- one commit, folder form

  doc = call(window)
  eq(doc.gap, 60, "the default pause")
  eq(doc.truncated, false)
  eq(
    rows(doc),
    table.concat({
      ("%s %s 3 2 1"):format(at(0), at(80)),
      ("%s %s 1 0 0"):format(at(141), at(141)),
      ("%s %s 1 1 0"):format(at(1000), at(1000)),
    }, "\n"),
    "runs, what they made and finished; a move is neither"
  )
  eq(#doc.rows, 0, "no day rows")
  eq(#call(vim.tbl_extend("force", window, { gap = 61 })).sessions, 2, "a longer pause joins them")
  eq(
    rows(call(vim.tbl_extend("force", window, { area = "other" }))),
    table.concat({
      ("%s %s 1 0 0"):format(at(141), at(141)),
      ("%s %s 1 1 0"):format(at(1000), at(1000)),
    }, "\n"),
    "an area: only the commits that touch it"
  )
  local _, text = call(vim.tbl_extend("force", window, { gap = 10 }))
  has(text, "invalid_argument", "a pause below 30 is refused")
  _, text = call({ by = "day", gap = 60 })
  has(text, "invalid_argument", "gap belongs to by=session")

  local said = {}
  local code = cli.run({
    "activity",
    "--by=session",
    "--gap=240",
    "--since=2026-03-01",
    "--until=2026-03-09",
    "--vault=" .. root,
  }, {
    out = function(line)
      said[#said + 1] = line
    end,
    err = function() end,
  })
  eq(code, 0, "the command line")
  has(table.concat(said, "\n"), at(0) .. "\t", "names the first session")
  -- a reopen git does not see as a rename (the text changed): no new task
  vim.fn.delete(root .. "/app/Backlog/TASKS/2026-03-02_a.md")
  write("app/ROADMAP/tasks/a.md", "---\ntitle: a\n---\n\nRewritten from the start.\n")
  commit(3000)
  local all = call(window).sessions
  eq(all[#all].created, 0, "a reopened task is not a made one")
  vim.fn.delete(root, "rf")
end
