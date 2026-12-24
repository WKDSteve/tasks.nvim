-- TESTS/tasks_activity_cmd_spec.lua -- `:Tasks activity`: the periods and how they turn, the float with the figures of
-- `tasks activity`, the sessions below them, and what the command line refuses.
-- @scans-data: the vault it reads is a fixture in the temp folder

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local cli = require("tasks_nvim.cli")
  local model = require("tasks_nvim.model")
  local cmd = require("tasks_nvim.ui.activity_cmd")

  -- ── periods ──
  local TODAY = "2026-03-04" -- a Wednesday
  local function span(p)
    return p and (p.since .. " " .. p["until"]) or nil
  end
  local function period(from, to)
    return cmd.period(from, to, TODAY)
  end
  eq(span(period()), "2026-03-02 2026-03-08", "the week of today, from Monday")
  eq(span(period("week")), "2026-03-02 2026-03-08")
  eq(span(period("month")), "2026-03-01 2026-03-31")
  eq(span(period("2026-02-10", "2026-02-12")), "2026-02-10 2026-02-12")
  eq(span(period("1w")), "2026-02-25 2026-03-04", "one day reaches up to today")
  for _, bad in ipairs({
    { "soon" },
    { "2026-02-30" },
    { "2026-03-02", "soon" },
    { "2026-03-03", "2026-03-02" },
    { "week", "2026-03-02" },
  }) do
    local p, err = period(bad[1], bad[2])
    eq(p, nil, table.concat(bad, " "))
    ok(type(err) == "string")
  end

  eq(span(cmd.turn(period("week"), -1)), "2026-02-23 2026-03-01")
  eq(span(cmd.turn(period("week"), 1)), "2026-03-09 2026-03-15")
  eq(span(cmd.turn(period("month"), -1)), "2026-02-01 2026-02-28", "a month has its own length")
  eq(span(cmd.turn(period("month"), 1)), "2026-04-01 2026-04-30")
  local december = cmd.period("month", nil, "2026-12-31")
  eq(span(cmd.turn(december, 1)), "2027-01-01 2027-01-31")
  eq(span(cmd.turn(period("2026-02-10", "2026-02-12"), -1)), "2026-02-07 2026-02-09")
  eq(span(cmd.turn(period("2026-02-10", "2026-02-12"), 1)), "2026-02-13 2026-02-15")
  eq(span(cmd.turn(period("today"), -1)), "2026-03-03 2026-03-03", "one day turns by one day")
  eq(cmd.turn({ kind = "days", since = "0000-01-01", ["until"] = "0000-01-03" }, -1), nil)

  -- ── a vault with a history ──
  local root = H.tmpdir()
  local function git(args, at)
    local res = vim
      .system(
        vim.list_extend({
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
        }, args),
        { text = true, env = at and { GIT_AUTHOR_DATE = at, GIT_COMMITTER_DATE = at } or nil }
      )
      :wait()
    ok(res.code == 0, table.concat(args, " ") .. ": " .. (res.stderr or ""))
  end
  local function task(path, created, effort)
    H.write(
      root .. "/" .. path,
      ("---\ntitle: t\nstatus: open\ncreated: %s\n%s---\n\nText.\n"):format(
        created,
        effort and ("effort: " .. effort .. "\n") or ""
      )
    )
  end
  local noon = os.time({ year = 2026, month = 3, day = 3, hour = 12 })
  task("app/ROADMAP/tasks/a.md", "2026-03-03", "M")
  task("app/ROADMAP/tasks/b.md", "2026-03-03")
  task("app/Backlog/TASKS/2026-03-04_c.md", "2026-02-24", "S")
  task("app/Backlog/TASKS/2026-02-25_d.md", "2026-02-24", "S")
  git({ "init", "-q" })
  git({ "add", "-A" })
  git({ "commit", "-q", "-m", "c" }, ("%d +0000"):format(noon))
  H.write(root .. "/app/notes.md", "A line.\n")
  git({ "add", "-A" })
  git({ "commit", "-q", "-m", "c" }, ("%d +0000"):format(noon + 40 * 60))

  ---The figures `tasks activity` prints for a window: per row the cells the float shows too.
  local function printed(since, until_)
    local out = {}
    local code = cli.run({
      "activity",
      "--since=" .. since,
      "--until=" .. until_,
      "--vault=" .. root,
    }, {
      out = function(line)
        if line:sub(1, 1) ~= "#" then
          local c = vim.split(line, "\t", { plain = true })
          out[#out + 1] = table.concat({ c[1], c[3], c[4], c[5], c[7], c[9], c[11], c[12] }, " ")
        end
      end,
      err = function() end,
    })
    eq(code, 0)
    return out
  end
  ---The rows of the first table of the float, blanks as one.
  local function shown(lines)
    local out = {}
    for i = 2, #lines do
      out[#out + 1] = (vim.trim(lines[i]):gsub("%s+", " "))
      if vim.startswith(lines[i], "total") then
        return out
      end
    end
  end

  local env_was, notify_was, today_was = vim.env.TASKS_VAULT, vim.notify, model.today
  vim.env.TASKS_VAULT = root
  local said = {}
  vim.notify = function(msg)
    said[#said + 1] = tostring(msg)
  end
  ---@diagnostic disable-next-line: duplicate-set-field
  model.today = function()
    return TODAY
  end
  local function here()
    return vim.api.nvim_buf_get_lines(0, 0, -1, false)
  end
  local function title()
    return vim.api.nvim_win_get_config(0).title[1][1]
  end
  local function press(key)
    vim.api.nvim_feedkeys(vim.keycode(key), "xt", false)
  end

  local done, err = pcall(function()
    require("tasks_nvim.bindings.usrcmds").register()
    local before = vim.api.nvim_get_current_win()

    vim.cmd("Tasks activity")
    local win = vim.api.nvim_get_current_win()
    ok(win ~= before, "a float of its own")
    eq(vim.api.nvim_win_get_config(win).relative, "editor")
    has(title(), "2026-03-02 to 2026-03-08")
    eq(shown(here()), printed("2026-03-02", "2026-03-08"), "the figures of the command line")
    eq(#shown(here()), 8, "seven days and the sum")
    local text = table.concat(here(), "\n")
    has(text, "without an effort: 1 made, 0 done")
    local first = os.date("%Y-%m-%d %H:%M", noon) --[[@as string]]
    has(
      text,
      first .. "  " .. os.date("%H:%M", noon + 40 * 60),
      "one session, its end the same day"
    )
    eq(vim.bo.modifiable, false)

    press("p")
    eq(vim.api.nvim_get_current_win(), win, "the same float")
    has(title(), "2026-02-23 to 2026-03-01")
    eq(shown(here()), printed("2026-02-23", "2026-03-01"))
    has(table.concat(here(), "\n"), "\nnone\n", "no session in that week")
    press("n")
    press("n")
    has(title(), "2026-03-09 to 2026-03-15")
    press("q")
    ok(not vim.api.nvim_win_is_valid(win), "q closes it")
    eq(vim.api.nvim_get_current_win(), before)

    -- a pause shorter than the 40 minutes between the commits makes two sessions
    vim.cmd("Tasks activity 2026-03-03 2026-03-03 --gap=30 --area=app")
    text = table.concat(here(), "\n")
    has(title(), ", app")
    has(text, "more than 30 minutes")
    local _, runs = text:gsub("\n2026%-03%-%d%d %d%d:%d%d", "")
    eq(runs, 2)
    press("<Esc>")

    vim.cmd("Tasks activity 2026-01-01 2026-03-08")
    has(here()[1], "week", "a long window has a row per week")
    press("q")

    said = {}
    for _, line in ipairs({
      "Tasks activity soon",
      "Tasks activity week --gap=x",
      "Tasks activity week --gap=5",
    }) do
      vim.cmd(line)
      eq(vim.api.nvim_get_current_win(), before, line .. ": no float")
    end
    local heard = table.concat(said, "\n")
    has(heard, "a period is week, month")
    has(heard, "--gap must be a number")
    has(heard, "30 to 240")
    eq(#said, 3, "each says why")
  end)

  model.today = today_was
  vim.notify = notify_was
  vim.env.TASKS_VAULT = env_was
  if not done then
    error(err, 0)
  end
end
