---@module 'tasks_nvim.filter_opts'
---@brief The textual filter options of a front end (`--status=a,b`, `--prio=<=2`) turned into a `Tasks.Filter`.
---@description
--- Shared by the headless CLI, the editor commands and the dashboard, so all of them read the same words the same
--- way. Unknown words are an error, never silently ignored; "no value" (`--status=`) is an error too.
---
--- Not its job: applying a filter (`model.filter`), the grammar of the commands (`ui.routes`).

local fsio = require("tasks_nvim.fsio")
local model = require("tasks_nvim.model")

local M = {}

---The keys `--missing` takes: the estimate fields a task may lack.
---@type table<string, boolean>
M.MISSING = { prio = true, effort = true, value = true }

---Split a comma list (`doing, decision`) into trimmed, non-empty items.
---@param s string
---@return string[]
function M.split_commas(s)
  local out = {}
  if type(s) ~= "string" then
    return out
  end
  for item in s:gmatch("[^,]+") do
    local t = fsio.trim(item)
    if t ~= "" then
      out[#out + 1] = t
    end
  end
  return out
end

---An effort word as the file spells it: size words are case-insensitive here
---(`s` -> `S`), day values stay as they are.
---@param s string
---@return string|nil effort  nil when it is no valid effort
local function normalize_effort(s)
  local t = fsio.trim(s)
  if t:match("^%a+$") then
    t = t:upper()
  end
  return model.is_effort(t) and t or nil
end

---Turn the textual filter options of a front end (`--status=a,b`, `--prio=<=2`,
---`--effort=S,M` / `<=M`, `--kind`, `--tag`, `--no-tag`, `--category`, `--severity`,
---`--waits-for=a,b|none`, `--stale=<days>`, `--blocked`, `--missing=prio,effort,value`; `--effort=>=XL` bounds
---downwards) into a `Tasks.Filter`.
---Shared by the headless CLI and the editor commands so both read the same
---words the same way. Unknown words are an error, never silently ignored.
---`stale` may be a number, a digit string or `refs` (same as `stale_refs`: a
---file named in `refs` changed since `updated`); `today` is passed through.
---@param opt { plan?: string, project?: string, phase?: string, status?: string, prio?: string|integer, effort?: string, kind?: string, tag?: string, not_tag?: string, category?: string, severity?: string, outcome?: string, ci?: string, model?: string, waits_for?: string, value?: string|integer, actor?: string, stale?: string|integer, stale_refs?: boolean, blocked?: boolean, reminders?: boolean, overdue?: boolean, due_before?: string, starts_after?: string, unestimated?: boolean, quick_win?: boolean, missing?: string, sheet?: string, claimed?: string, today?: string }
---@return Tasks.Filter|nil filter
---@return string|nil err
function M.parse(opt)
  ---@type Tasks.Filter
  local f = { today = opt.today }
  -- "No value" and "an invalid value" are different answers: `--status=` (a variable that expanded to
  -- nothing) is an error, not a filter that matches nothing and exits 0 (ERR-10).
  if opt.today ~= nil and not model.is_date(opt.today) then
    return nil, "--today must be YYYY-MM-DD, got '" .. tostring(opt.today) .. "'"
  end
  ---@param raw string
  ---@param flag string
  ---@return string[]|nil list
  ---@return string|nil err
  local function listed(raw, flag)
    local list = M.split_commas(raw)
    if #list == 0 then
      return nil, ("--%s needs a value"):format(flag)
    end
    return list, nil
  end
  if opt.status then
    local list, lerr = listed(opt.status, "status")
    if not list then
      return nil, lerr
    end
    f.status = list
    for _, s in ipairs(list) do
      if not model.is_status(s) then
        return nil, "unknown status in --status: " .. s
      end
    end
  end
  if opt.prio ~= nil then
    local raw = tostring(opt.prio)
    local max = raw:match("^<=(%d)$")
    if raw:sub(1, 2) == "<=" and not (max and model.to_prio(max)) then
      -- `<=0` and `<=9` used to be accepted and matched nothing (or everything) with exit 0.
      return nil, "--prio must be 1, 2, 3 (comma list) or <=1, <=2, <=3, got " .. raw
    end
    if max then
      f.prio_max = tonumber(max)
    else
      f.prio = {}
      local plist, perr = listed(raw, "prio")
      if not plist then
        return nil, perr
      end
      for _, p in ipairs(plist) do
        local n = model.to_prio(p)
        if not n then
          return nil, "--prio must be 1, 2, 3 (comma list) or <=N, got " .. raw
        end
        f.prio[#f.prio + 1] = n
      end
    end
  end
  if opt.kind then
    local list, lerr = listed(opt.kind, "kind")
    if not list then
      return nil, lerr
    end
    f.kind = list
    for _, k in ipairs(list) do
      if not model.is_kind(k) then
        return nil, "unknown kind in --kind: " .. k
      end
    end
  end
  if opt.tag then
    local list, lerr = listed(opt.tag, "tag")
    if not list then
      return nil, lerr
    end
    f.tag = list
  end
  if opt.not_tag then
    local list, lerr = listed(opt.not_tag, "no-tag")
    if not list then
      return nil, lerr
    end
    f.not_tag = list
  end
  if opt.category then
    local list, lerr = listed(opt.category, "category")
    if not list then
      return nil, lerr
    end
    f.category = list
    for _, c in ipairs(list) do
      if not model.is_category(c) then
        return nil, "unknown category in --category: " .. c
      end
    end
  end
  if opt.effort ~= nil then
    local raw = tostring(opt.effort)
    local max = raw:match("^<=(.+)$")
    local min = raw:match("^>=(.+)$")
    if max then
      f.effort_max = normalize_effort(max)
      if not f.effort_max then
        return nil, "--effort must be XS..XL or days like 0.5d after <=, got " .. raw
      end
    elseif min then
      -- the bound downwards, on the same scale of days (`model.effort_days`: XL is 5d, so `>=5d` is `>=XL`)
      f.effort_min = normalize_effort(min)
      if not f.effort_min then
        return nil, "--effort must be XS..XL or days like 5d after >=, got " .. raw
      end
    else
      f.effort = {}
      for _, e in ipairs(M.split_commas(raw)) do
        local norm = normalize_effort(e)
        if not norm then
          return nil, "unknown effort in --effort: " .. e
        end
        f.effort[#f.effort + 1] = norm
      end
      if #f.effort == 0 then
        return nil, "--effort needs a value (XS..XL, days like 0.5d, <=M or >=XL)"
      end
    end
  end
  if opt.severity then
    f.severity = M.split_commas(opt.severity)
    if #f.severity == 0 then
      return nil, "--severity needs a value (" .. table.concat(model.SEVERITIES, ", ") .. ")"
    end
    for _, v in
      ipairs(f.severity --[[@as string[] ]])
    do
      if not model.is_severity(v) then
        return nil, "unknown severity in --severity: " .. v
      end
    end
  end
  if opt.outcome then
    -- how a finished task ended; `none`: no outcome written (done as meant)
    f.outcome = M.split_commas(opt.outcome)
    if #f.outcome == 0 then
      return nil, "--outcome needs a value (" .. table.concat(model.OUTCOMES, ", ") .. ", none)"
    end
    for _, v in
      ipairs(f.outcome --[[@as string[] ]])
    do
      if v ~= "none" and not model.is_outcome(v) then
        return nil, "unknown outcome in --outcome: " .. v
      end
    end
  end
  if opt.model ~= nil then
    -- the recommended model, exact words; `none`: no `model` written
    local list, lerr = listed(opt.model, "model")
    if not list then
      return nil, lerr
    end
    f.model = {}
    for _, v in ipairs(list) do
      local word = model.model_filter_word(v)
      if not word then
        return nil, "invalid word in --model: " .. v
      end
      f.model[#f.model + 1] = word
    end
  end
  if opt.ci then
    -- the CI state of the task's commits; `none`: no `ci` written
    f.ci = M.split_commas(opt.ci)
    if #f.ci == 0 then
      return nil, "--ci needs a value (" .. table.concat(model.CI_STATES, ", ") .. ", none)"
    end
    for _, v in
      ipairs(f.ci --[[@as string[] ]])
    do
      if v ~= "none" and not model.is_ci(v) then
        return nil, "unknown ci state in --ci: " .. v
      end
    end
  end
  if opt.waits_for then
    -- the keys are the vault's own words, so only their shape is checked; `none`: parked without a reason
    local list, lerr = listed(opt.waits_for, "waits-for")
    if not list then
      return nil, lerr
    end
    for _, key in ipairs(list) do
      if not (model.is_waits_for(key) or key == model.WAITS_FOR_NONE) then
        return nil,
          ("invalid key in --waits-for: %s (lower-case words of a-z, 0-9 and -, or %s)"):format(
            key,
            model.WAITS_FOR_NONE
          )
      end
    end
    f.waits_for = list
  end
  if opt.value ~= nil then
    local raw = tostring(opt.value)
    local min = raw:match("^>=(%d)$")
    if raw:sub(1, 2) == ">=" and not (min and model.to_value(min)) then
      return nil, "--value must be 1..5 (comma list) or >=1 .. >=5, got " .. raw
    end
    if min then
      f.value_min = tonumber(min)
    else
      local vlist, verr = listed(raw, "value")
      if not vlist then
        return nil, verr
      end
      f.value = {}
      for _, v in ipairs(vlist) do
        local n = model.to_value(v)
        if not n then
          return nil, "--value must be 1..5 (comma list) or >=N, got " .. raw
        end
        f.value[#f.value + 1] = n
      end
    end
  end
  if opt.actor then
    local list, lerr = listed(opt.actor, "actor")
    if not list then
      return nil, lerr
    end
    f.actor = list
    for _, a in ipairs(list) do
      if not (model.is_actor(a) or a == "none") then
        return nil, "unknown actor in --actor: " .. a .. " (expected cdx, me, pair or none)"
      end
    end
  end
  if opt.stale ~= nil then
    local raw = tostring(opt.stale)
    if raw == "refs" then
      f.stale_refs = true
    elseif not raw:match("^%d+$") then
      return nil, ("--stale must be a whole number, got '%s' (or the word refs)"):format(raw)
    else
      f.stale = tonumber(raw)
    end
  end
  if opt.stale_refs then
    f.stale_refs = true
  end
  for _, name in ipairs({ "plan", "project", "phase" }) do
    if opt[name] ~= nil then
      local list, lerr = listed(opt[name], name)
      if not list then
        return nil, lerr
      end
      f[name] = list
    end
  end
  if opt.sheet ~= nil then
    local list, lerr = listed(opt.sheet, "sheet")
    if not list then
      return nil, lerr
    end
    local sheets = require("tasks_nvim.sheets")
    for _, s in ipairs(list) do
      if not (sheets.is_state(s) or s == "unknown" or s == "any" or s == "none") then
        return nil,
          ("unknown state in --sheet: %s (expected %s, unknown, any or none)"):format(
            s,
            table.concat(sheets.STATES, ", ")
          )
      end
    end
    f.sheet = list
  end
  if opt.claimed ~= nil then
    local list, lerr = listed(opt.claimed, "claimed")
    if not list then
      return nil, lerr
    end
    for _, c in ipairs(list) do
      if not vim.tbl_contains(require("tasks_nvim.claims").FILTER_VALUES, c) then
        return nil, ("unknown value in --claimed: %s (expected own, foreign or none)"):format(c)
      end
    end
    f.claimed = list
  end
  if opt.blocked then
    f.blocked = true
  end
  if opt.reminders then
    f.reminders = true
  end
  if opt.overdue then
    f.overdue = true
  end
  for _, pair in ipairs({ { "due_before", "due-before" }, { "starts_after", "starts-after" } }) do
    local value = opt[pair[1]]
    if value ~= nil then
      if not model.is_date(value) then
        return nil, ("--%s must be YYYY-MM-DD, got '%s'"):format(pair[2], tostring(value))
      end
      f[pair[1]] = value
    end
  end
  if opt.unestimated then
    f.unestimated = true
  end
  if opt.missing ~= nil then
    -- the keys a task lacks (prio stays optional, R18: this is where a person finds the ones without)
    local list, lerr = listed(opt.missing, "missing")
    if not list then
      return nil, lerr
    end
    for _, key in ipairs(list) do
      if not M.MISSING[key] then
        return nil, ("unknown key in --missing: %s (expected prio, effort or value)"):format(key)
      end
    end
    f.missing = list
  end
  if opt.quick_win then
    -- The shorthand IS a value and an effort bound: a second one beside it would be ambiguous, never silently dropped.
    if opt.value ~= nil or opt.effort ~= nil then
      return nil,
        "--quick-win sets the value and the effort bound itself; do not combine it with --value or --effort"
    end
    local th = require("tasks_nvim.estimate").thresholds()
    f.value_min = th.value
    f.effort_max = th.effort
  end
  return f, nil
end

return M
