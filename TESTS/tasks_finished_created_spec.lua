-- TESTS/tasks_finished_created_spec.lua -- `tasks.finished` and the day a task was made (capability
-- `finished_created`): every entry carries `created`, and `stats.created_in_window` counts the tasks of the window
-- that were made in it as well, so an overview can count "made in the window" over open AND finished tasks.

---@diagnostic disable: need-check-nil
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local contract = require("tasks_nvim.contract")

  local root = F.vault(H)
  ---@param area string
  ---@param file string  # below `<area>/Backlog/TASKS/`
  ---@param created? string
  local function finished(area, file, created)
    local meta = F.meta(file, "done")
    if created then
      meta[#meta + 1] = { "created", created }
    end
    H.write(root .. "/" .. area .. "/Backlog/TASKS/" .. file .. ".md", F.text(meta))
  end
  -- made and finished on the same day: the case the overview missed
  finished("lib.nvim", "2026-11-28_same-day", "2026-11-28")
  -- made earlier in the window, finished in it
  finished("lib.nvim", "2026-11-28_made-this-week", "2026-11-24")
  -- finished in the window, made before it
  finished("cascade.nvim", "2026-11-27_made-long-ago", "2026-10-01")
  -- finished in the window, no `created` written, and one with a word that is no day
  finished("cascade.nvim", "2026-11-26_no-created")
  finished("cascade.nvim", "2026-11-26_bad-created", "soon")
  -- made in the window, finished after it: not in the window at all
  finished("lib.nvim", "2026-11-30_finished-later", "2026-11-25")

  ok(vim.tbl_contains(contract.CAPABILITIES, "finished_created"), "capability finished_created")

  ---@param params table
  ---@return table doc
  local function ask(params)
    local doc, err =
      contract.finished(vim.tbl_extend("force", { limit = 100 }, params), { root = root })
    assert(doc, vim.inspect(err))
    return doc
  end

  local week = ask({ since = "2026-11-23", ["until"] = "2026-11-29" })
  eq(week.total, 5, "five finished in the week")
  eq(week.stats.created_in_window, 2, "two of them were made in the week too")
  local by_slug = {}
  for _, item in ipairs(week.items) do
    by_slug[item.slug] = item
  end
  eq(by_slug["same-day"].created, "2026-11-28", "an entry carries the day it was made")
  eq(by_slug["made-long-ago"].created, "2026-10-01")
  eq(by_slug["no-created"].created, nil, "only when the file says so")
  eq(by_slug["bad-created"].created, nil, "a word that is no day is left out")

  -- one day: the figure the overview shows for "today"
  local today = ask({ since = "2026-11-28", ["until"] = "2026-11-28" })
  eq(today.total, 2)
  eq(today.stats.created_in_window, 1, "only the one made today")

  -- the page does not narrow the figure
  eq(ask({ since = "2026-11-23", ["until"] = "2026-11-29", limit = 1 }).stats.created_in_window, 2)

  -- an open side holds every day: since only, and no window at all (those with a `created`)
  eq(
    ask({ since = "2026-11-25" }).stats.created_in_window,
    2,
    "made since the 25th and finished since it"
  )
  eq(ask({}).stats.created_in_window, 4, "without a window: every finished task with a day")

  -- the area narrows it like every other figure
  eq(
    ask({ area = "cascade.nvim", since = "2026-11-23", ["until"] = "2026-11-29" }).stats.created_in_window,
    0
  )
end
