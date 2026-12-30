-- TESTS/tasks_killed_readers_spec.lua -- the readers of the git history with a git that a signal ended: `vim.system`
-- reports it as `code = 0, signal = 9` with the output up to that point, and half a history is none. Every git runs
-- for real; only its end is told as a killed one, so this runs on Windows too.

---@diagnostic disable: need-check-nil, duplicate-set-field

return function(H)
  local eq, ok = H.eq, H.ok
  local R =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/vault_remote_fixture.lua")(H)
  local root = R.setup_remote()
  local rel = "lib.nvim/ROADMAP/tasks/keep.md"

  ---Run `fn` while every process that ends well is told to have been killed.
  ---@param fn fun(): any, any
  ---@param only? string  only the commands that have this word
  ---@param code? integer  what it is told to have ended with (124: a timeout)
  ---@return any, any
  local function killed(fn, only, code)
    local real = vim.system
    local function teller(cmd)
      return function(res)
        if res.code ~= 0 or (only and not vim.tbl_contains(cmd, only)) then
          return res
        end
        return vim.tbl_extend("force", res, { code = code or 0, signal = 9 })
      end
    end
    vim.system = function(cmd, opts, on_exit)
      local told = teller(cmd)
      local job = real(cmd, opts, on_exit and function(res)
        on_exit(told(res))
      end or nil)
      return {
        wait = function(_, timeout)
          return told(job:wait(timeout))
        end,
        kill = function(_, signal)
          return job:kill(signal)
        end,
      }
    end
    local ran, a, b = pcall(fn)
    vim.system = real
    if not ran then
      error(a, 0)
    end
    return a, b
  end

  local staleness = require("tasks_nvim.staleness")
  local function dates_async()
    local answer
    staleness.git_dates_async(root, { rel }, nil, function(dates, err)
      answer = { dates = dates, err = err }
    end)
    vim.wait(20000, function()
      return answer ~= nil
    end, 10)
    ok(answer, "git_dates_async answers")
    return answer.dates and answer.dates[rel], answer.err
  end

  local readers = {
    ["busy.commits"] = function()
      return require("tasks_nvim.busy").commits(root, "HEAD", 0)
    end,
    ["activity_sessions.read"] = function()
      return (require("tasks_nvim.activity_sessions").read(root, "2020-01-01"))
    end,
    ["vault_hook.status"] = function()
      return require("tasks_nvim.vault_hook").status({ root = root })
    end,
    ["code_ref.identity"] = function()
      return select(2, require("tasks_nvim.code_ref").identity(root))
    end,
    ["staleness.git_dates"] = function()
      local dates = staleness.git_dates(root, { rel })
      return dates and dates[rel]
    end,
    ["staleness.git_dates_async"] = dates_async,
  }
  for name, read in pairs(readers) do
    ok(read() ~= nil, name .. ": control, a git that ends has the answer")
    eq((killed(read)), nil, name .. ": a killed git has none")
  end
  local _, err = killed(dates_async)
  ok(tostring(err):find("exit 137", 1, true), "and the reason is told: " .. tostring(err))

  -- the reason is the signal or the time, never the half of a log git got to
  _, err = killed(readers["busy.commits"])
  eq(err, "git was killed by signal 9", "busy.commits: the reason of a killed git")
  _, err = killed(readers["busy.commits"], nil, 124)
  eq(err, "no answer from git within 30 s", "busy.commits: the reason of a git that was too slow")

  -- plan_history: each of its git calls
  local plan_file = root .. "/lib.nvim/ROADMAP/plans/way.md"
  H.write(plan_file, "---\ntitle: Way\nstatus: active\nphase_order: [one]\n---\n")
  R.git(root, { "add", "." })
  H.write(
    root .. "/lib.nvim/ROADMAP/tasks/on-the-way.md",
    "---\ntitle: On the way\nstatus: open\nplan: lib.nvim/way\ncreated: 2026-01-01\n---\n"
  )
  R.git(root, { "add", "." })
  R.git(root, { "commit", "-q", "-m", "a plan" })
  local function history()
    return assert(require("tasks_nvim.plan_history").of("lib.nvim/way", { root = root }))
  end
  local whole = history()
  ok(whole.history and whole.start, "plan_history: control, a git that ends has the days")
  for _, word in ipairs({ "rev-parse", "log", "cat-file" }) do
    local half = killed(history, word)
    eq(half.history, false, "plan_history: a killed git " .. word .. " has none")
    ok(half.why and half.why ~= "", "plan_history: and says why")
  end
end
