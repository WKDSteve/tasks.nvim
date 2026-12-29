---@module 'tasks_nvim.path_due'
---@brief What the day a learning path is aimed at (`due:` in its head) asks for: the days left, the hours a week the
--- open rest takes until then, and whether the pace of the last weeks is enough.
---@description
--- The hours are those of the open points (`learn.hours`, a span where a point is planned as one). Less than a week left
--- asks for the whole rest, never for more than there is. A path that plans no hours has no figure (nothing is counted
--- as 0), a day that has passed neither. The pace says something only when there is a forecast
--- (`learn_history`, `forecast_weeks`): in hours when the path plans some, else in points.

local model = require("tasks_nvim.model")

local M = {}

---@param n number
---@return number
local function two_places(n)
  return math.floor(n * 100 + 0.5) / 100
end

---@class Tasks.PathDue
---@field in_days integer       # From today to the day; negative when it has passed.
---@field weekly_min? number    # Hours a week the open rest takes until then (its lower end).
---@field weekly_max? number    # Its upper end.

---What is left until the day of a path; nil when the path has none.
---@param f Tasks.PlanFile
---@param today string  # `YYYY-MM-DD`
---@return Tasks.PathDue|nil
function M.of(f, today)
  local days = f.due and model.days_between(today, f.due) or nil
  if not days then
    return nil
  end
  local out = { in_days = days }
  local h = f.tree and require("tasks_nvim.learn").hours(f.tree) or nil
  -- hours only noted, none planned: there is no plan to divide
  if days >= 0 and h and h.planned_max > 0 then
    local weeks = math.max(1, days / 7)
    out.weekly_min = two_places(h.open_min / weeks)
    out.weekly_max = two_places(h.open_max / weeks)
  end
  return out
end

---Whether a forecast ends by the day of the path: `in_time`, `tight` (only the lower end does) or `late`; nil without a
---forecast. The hours of a path that only notes some and plans none say nothing: their rest is 0 for want of a plan.
---@param f Tasks.PlanFile
---@param from string  # The day the forecast counts from.
---@param fc { points?: integer, hours_min?: integer, hours_max?: integer }|nil
---@return "in_time"|"tight"|"late"|nil
function M.outlook(f, from, fc)
  local days = f.due and model.days_between(from, f.due) or nil
  if not (days and fc) then
    return nil
  end
  local h = f.tree and require("tasks_nvim.learn").hours(f.tree) or nil
  local planned = h ~= nil and h.planned_max > 0
  local low = planned and fc.hours_min or fc.points
  local high = planned and fc.hours_max or fc.points
  if not (low and high) then
    return nil
  end
  if high * 7 <= days then
    return "in_time"
  end
  return low * 7 <= days and "tight" or "late"
end

return M
