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
  doc = call({ since = "2026-03-01", commits = true })
  eq(doc.unavailable, "no_repository", "commits per day need a history")
  eq(doc.total.commits, nil, "and are not said to be none")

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
  local function ids(s)
    return table.concat(s.created_ids, ",") .. " | " .. table.concat(s.finished_ids, ",")
  end
  eq(ids(doc.sessions[1]), "app/a,app/b | app/a", "a session names what it made and finished")
  eq(ids(doc.sessions[2]), " | ", "a move names nothing")
  eq(ids(doc.sessions[3]), "other/c | ", "the folder form, and not its notes")
  eq(doc.sessions[1].ids_truncated, nil)
  eq(doc.total.commits, 5, "the commits of the window")
  eq(#call(vim.tbl_extend("force", window, { gap = 61 })).sessions, 2, "a longer pause joins them")
  eq(
    rows(call(vim.tbl_extend("force", window, { area = "other" }))),
    table.concat({
      ("%s %s 1 0 0"):format(at(141), at(141)),
      ("%s %s 1 1 0"):format(at(1000), at(1000)),
    }, "\n"),
    "an area: only the commits that touch it"
  )
  -- commit times of the caller (the code repositories): they make and lengthen sessions, and name no task
  local function epoch(minutes)
    return base + minutes * 60
  end
  -- at 100 it closes the gap between 80 and 141; at 1500 it is a session of its own; the last is long before
  local given = { epoch(100), epoch(1500), epoch(-30 * 24 * 60) }
  local more = call(vim.tbl_extend("force", window, { commit_times = given }))
  eq(
    rows(more),
    table.concat({
      ("%s %s 5 2 1"):format(at(0), at(141)),
      ("%s %s 1 1 0"):format(at(1000), at(1000)),
      ("%s %s 1 0 0"):format(at(1500), at(1500)),
    }, "\n"),
    "given times join the sessions of the vault; made and finished stay the vault's"
  )
  eq(more.total.commits, 7, "they are counted, the one before the window is not")
  eq(more.total.created, doc.total.created, "the sum of the files is untouched")
  eq(
    rows(call(vim.tbl_extend("force", window, { area = "other", commit_times = { epoch(1500) } }))),
    table.concat({
      ("%s %s 1 0 0"):format(at(141), at(141)),
      ("%s %s 1 1 0"):format(at(1000), at(1000)),
      ("%s %s 1 0 0"):format(at(1500), at(1500)),
    }, "\n"),
    "an area does not narrow them: the caller chose them"
  )
  eq(
    #call(vim.tbl_extend("force", window, { commit_times = {} })).sessions,
    #doc.sessions,
    "an empty list changes nothing"
  )
  for what, params in pairs({
    ["only by=session"] = { since = "2026-03-01", commit_times = { epoch(0) } },
    ["not a fraction"] = vim.tbl_extend("force", window, { commit_times = { 1.5 } }),
    ["not a text"] = vim.tbl_extend("force", window, { commit_times = { "1" } }),
    ["not negative"] = vim.tbl_extend("force", window, { commit_times = { -1 } }),
    ["not beyond the calendar"] = vim.tbl_extend("force", window, { commit_times = { 1e15 } }),
  }) do
    local _, refused = call(params)
    has(refused, "invalid_argument", what)
  end
  -- commits per day: by the day of the commit, also where a session runs over midnight
  local days = { since = "2026-03-01", ["until"] = "2026-03-04", commits = true }
  local function per_row(params)
    local d = call(params)
    return table.concat(
      vim.tbl_map(function(r)
        return r.commits
      end, d.rows),
      " "
    ) .. " = " .. tostring(d.total.commits)
  end
  eq(per_row(days), "0 4 1 0 = 5", "commits per day and their sum")
  eq(per_row(vim.tbl_extend("force", days, { area = "other" })), "0 1 1 0 = 2", "of an area")
  eq(per_row(vim.tbl_extend("force", days, { by = "week" })), "0 5 = 5", "commits per week")
  eq(
    call({ since = "2026-03-01", ["until"] = "2026-03-02", commits = true }).total.commits,
    4,
    "what lies behind the window is not counted"
  )
  local plain = call({ since = "2026-03-01" })
  eq(plain.total.commits, nil, "only when asked for")
  eq(plain.truncated, nil)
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
  said = {}
  code = cli.run({
    "activity",
    "--commits",
    "--since=2026-03-02",
    "--until=2026-03-02",
    "--vault=" .. root,
  }, {
    out = function(line)
      said[#said + 1] = line
    end,
    err = function() end,
  })
  eq(code, 0)
  has(said[1], "\tcommits", "the column of the commits")
  has(said[#said], "\t4", "and their sum")
  -- a reopen git does not see as a rename (the text changed): no new task
  vim.fn.delete(root .. "/app/Backlog/TASKS/2026-03-02_a.md")
  write("app/ROADMAP/tasks/a.md", "---\ntitle: a\n---\n\nRewritten from the start.\n")
  commit(3000)
  local all = call(window).sessions
  eq(#all[#all].created_ids, 0, "and is not named as one")
  eq(all[#all].created, 0, "a reopened task is not a made one")
  -- what a session names is bounded and each id once; its counts are neither
  local sessions = require("tasks_nvim.activity_sessions")
  local files = {}
  for i = 1, sessions.MAX_IDS + 5 do
    files[i] = { status = "A", path = ("app/ROADMAP/tasks/t%d.md"):format(i) }
  end
  local twice = { { status = "A", path = "app/ROADMAP/tasks/x.md" } }
  local odd = { { status = "A", path = "app/ROADMAP/tasks/No Slug.md" } }
  local span = { gap = 60, since = "2026-03-01", ["until"] = "2026-03-09" }
  local one = sessions.group({ { at = base, files = files } }, span)[1]
  eq(one.created, sessions.MAX_IDS + 5, "every task is counted")
  eq(#one.created_ids, sessions.MAX_IDS, "the list is cut")
  eq(one.ids_truncated, true, "and says so")
  one = sessions.group({
    { at = base, files = twice },
    { at = base + 60, files = twice },
    { at = base + 120, files = odd },
  }, span)[1]
  eq(one.created, 3)
  eq(table.concat(one.created_ids, ","), "app/x", "once, and no name that is no slug")
  eq(one.ids_truncated, nil)

  -- over midnight: one session of the first day, a commit on each of the two days
  local late = os.time({ year = 2026, month = 3, day = 4, hour = 23, min = 50 })
  local both = { { at = late, files = twice }, { at = late + 1200, files = odd } }
  eq(#sessions.group(both, span), 1)
  local two = {
    { start = "2026-03-04", ["end"] = "2026-03-04" },
    { start = "2026-03-05", ["end"] = "2026-03-05" },
  }
  sessions.by_rows(both, two)
  eq(two[1].commits .. " " .. two[2].commits, "1 1", "each commit on its own day")
  vim.fn.delete(root, "rf")
end
