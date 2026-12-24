---@module 'tasks_nvim.ui.activity_cmd'
---@brief `:Tasks activity`: what happened in a week, a month or a window of days, in a float that turns to the period
--- before and after.
---@description
--- A thin layer: the figures are those of the document `tasks.activity` (what `tasks activity` prints), asked twice per
--- period: the rows per day (per week for a long window) with their sum, and the runs of commits (`by = "session"`).
--- What a period is and how it turns is here, no figure is reckoned here.

local activity = require("tasks_nvim.activity")
local contract = require("tasks_nvim.contract")
local fsio = require("tasks_nvim.fsio")
local model = require("tasks_nvim.model")
local notify = require("lib.nvim.notify").create("[tasks]")

local M = {}

---A period of more days than this has one row per week.
M.DAY_ROWS = 31

---@class Tasks.ActivityPeriod
---@field kind "week"|"month"|"days"
---@field since string
---@field until string  # The last day, included; may lie in the future.

---The month `day` lies in.
---@param day string
---@return Tasks.ActivityPeriod
local function month_of(day)
  local first = day:sub(1, 8) .. "01"
  -- 31 days after the first of a month is always in the next one
  local next_first = model.add_days(first, 31):sub(1, 8) .. "01"
  return { kind = "month", since = first, ["until"] = model.add_days(next_first, -1) }
end

---The period of the command line: `week` (default), `month`, or a first and a last day (default: today).
---@param from string|nil
---@param to string|nil
---@param today string
---@return Tasks.ActivityPeriod|nil period
---@return string|nil err
function M.period(from, to, today)
  if from == nil or from == "week" or from == "month" then
    if to ~= nil then
      return nil, ("%s takes no second day"):format(from)
    end
    if from == "month" then
      return month_of(today)
    end
    local monday = activity.week_start(today)
    return { kind = "week", since = monday, ["until"] = model.add_days(monday, 6) }
  end
  local since = model.day_word(from, today)
  local until_ = to == nil and today or model.day_word(to, today)
  if not since or not until_ then
    return nil,
      "a period is week, month, or one or two days: YYYY-MM-DD, today, <n>d or <n>w (days or weeks ago)"
  end
  if since > until_ then
    return nil, "the first day is after the last one"
  end
  return { kind = "days", since = since, ["until"] = until_ }
end

---The period before (`dir` -1) or after (1): the week, the month, or as many days again.
---@param p Tasks.ActivityPeriod
---@param dir -1|1
---@return Tasks.ActivityPeriod|nil  # nil before the calendar begins.
function M.turn(p, dir)
  local beside = model.add_days(dir < 0 and p.since or p["until"], dir)
  if not beside or not model.is_date(beside) then
    return nil
  end
  if p.kind == "month" then
    return month_of(beside)
  end
  local length = model.days_between(p.since, p["until"])
  local other = model.add_days(beside, dir * length)
  if not other or not model.is_date(other) then
    return nil
  end
  return {
    kind = p.kind,
    since = dir < 0 and other or beside,
    ["until"] = dir < 0 and beside or other,
  }
end

---A figure as `tasks activity` prints it.
---@param v any
---@return string
local function fig(v)
  return v == nil and "-" or tostring(v)
end

---@param r table
---@return string[]
local function cells(r)
  return {
    fig(r.created),
    fig(r.finished),
    fig(r.balance),
    fig(r.effort_days_new),
    fig(r.effort_days_done),
    fig(r.lead_days.median),
    fig(r.lead_days.p90),
  }
end

---A table with a left first column and right-aligned figures.
---@param out string[]
---@param rows string[][]  # The first one is the heading.
local function put_table(out, rows)
  local widths = {}
  for _, row in ipairs(rows) do
    for i, cell in ipairs(row) do
      widths[i] = math.max(widths[i] or 0, #cell)
    end
  end
  for _, row in ipairs(rows) do
    local parts = {}
    for i, cell in ipairs(row) do
      local pad = (" "):rep(widths[i] - #cell)
      parts[i] = i == 1 and (cell .. pad) or (pad .. cell)
    end
    out[#out + 1] = table.concat(parts, "  ")
  end
end

---The lines of the float.
---@param figures table  # `tasks.activity` by day or week.
---@param runs table     # `tasks.activity` by session.
---@return string[]
function M.lines(figures, runs)
  local out = {}
  local head = { figures.by, "made", "done", "balance", "days new", "days done", "lead", "p90" }
  local rows = { head }
  for _, r in ipairs(figures.rows) do
    rows[#rows + 1] = vim.list_extend({ r.start }, cells(r))
  end
  rows[#rows + 1] = vim.list_extend({ "total" }, cells(figures.total))
  put_table(out, rows)
  local t = figures.total
  if t.new_without_effort + t.done_without_effort > 0 then
    out[#out + 1] = ("without an effort: %d made, %d done"):format(
      t.new_without_effort,
      t.done_without_effort
    )
  end
  if figures.undated > 0 then
    out[#out + 1] = ("%d finished task(s) without a day in the file name, in no row"):format(
      figures.undated
    )
  end
  for _, e in ipairs(figures.incomplete) do
    out[#out + 1] = "skipped " .. fsio.clean(e)
  end
  out[#out + 1] = ""
  out[#out + 1] = ("Sessions (a pause of more than %d minutes ends one)"):format(runs.gap)
  if runs.unavailable then
    out[#out + 1] = "no sessions: " .. fsio.clean(runs.unavailable)
  elseif #runs.sessions == 0 then
    out[#out + 1] = "none"
  else
    local list = { { "start", "end", "commits", "made", "done" } }
    for _, s in ipairs(runs.sessions) do
      -- the end names its day only when it is another one
      local ends = s["end"]:sub(1, 10) == s.start:sub(1, 10) and s["end"]:sub(12) or s["end"]
      list[#list + 1] = {
        (s.start:gsub("T", " ")),
        (ends:gsub("T", " ")),
        fig(s.commits),
        fig(s.created),
        fig(s.finished),
      }
    end
    put_table(out, list)
  end
  if runs.truncated then
    out[#out + 1] = "only the newest commits were read"
  end
  out[#out + 1] = ""
  out[#out + 1] = "p before   n after   q close"
  return out
end

---The lines of a period, or nil and a message.
---@param p Tasks.ActivityPeriod
---@param query { area?: string, gap?: integer }
---@param opts? { root?: string, today?: string }
---@return string[]|nil lines
---@return string|nil err
function M.read(p, query, opts)
  local days = model.days_between(p.since, p["until"]) + 1
  local docs = {}
  for i, by in ipairs({ days > M.DAY_ROWS and "week" or "day", "session" }) do
    local doc, err = contract.activity({
      area = query.area,
      since = p.since,
      ["until"] = p["until"],
      by = by,
      gap = by == "session" and query.gap or nil,
    }, opts)
    if not doc then
      return nil, tostring(type(err) == "table" and err.message or err)
    end
    docs[i] = doc
  end
  return M.lines(docs[1], docs[2])
end

---Where the float lies for `lines`: centred, never larger than the editor.
---@param lines string[]
---@param title string
---@return table
local function layout(lines, title)
  local width = vim.fn.strdisplaywidth(title)
  for _, l in ipairs(lines) do
    width = math.max(width, vim.fn.strdisplaywidth(l))
  end
  width = math.min(width, math.max(10, vim.o.columns - 6))
  local height = math.min(#lines, math.max(3, vim.o.lines - 6))
  return {
    relative = "editor",
    row = math.max(0, math.floor((vim.o.lines - height) / 2) - 1),
    col = math.max(0, math.floor((vim.o.columns - width - 2) / 2)),
    width = width,
    height = height,
    border = "rounded",
    title = title,
    title_pos = "center",
  }
end

---Open the float on a period; `p` and `n` turn it to the one before and after, `q` and `<Esc>` close it.
---@param p Tasks.ActivityPeriod
---@param query { area?: string, gap?: integer }
---@return integer|nil win
function M.open(p, query)
  local buf, win ---@type integer, integer
  ---@param period Tasks.ActivityPeriod
  ---@return boolean shown
  local function show(period)
    local lines, err = M.read(period, query)
    if not lines then
      notify.error(tostring(err))
      return false
    end
    if not buf then
      buf = vim.api.nvim_create_buf(false, true)
      vim.bo[buf].bufhidden = "wipe"
      vim.bo[buf].filetype = "tasks-activity"
    end
    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].modifiable = false
    local place = layout(
      lines,
      (" Activity %s to %s%s "):format(
        period.since,
        period["until"],
        query.area and (", " .. query.area) or ""
      )
    )
    if win then
      vim.api.nvim_win_set_config(win, place)
      vim.api.nvim_win_set_cursor(win, { 1, 0 })
    else
      place.style = "minimal"
      win = vim.api.nvim_open_win(buf, true, place)
      vim.wo[win].wrap = false
    end
    p = period
    return true
  end
  if not show(p) then
    return nil
  end
  local function close()
    if vim.api.nvim_win_is_valid(win) then
      pcall(vim.api.nvim_win_close, win, true)
    end
  end
  local function map(lhs, fn, desc)
    vim.keymap.set("n", lhs, fn, { buffer = buf, nowait = true, silent = true, desc = desc })
  end
  local function turn(dir)
    return function()
      local other = M.turn(p, dir)
      if other then
        show(other)
      end
    end
  end
  map("p", turn(-1), "tasks: the period before")
  map("n", turn(1), "tasks: the period after")
  map("q", close, "tasks: close")
  map("<Esc>", close, "tasks: close")
  vim.api.nvim_create_autocmd({ "WinLeave", "BufLeave" }, {
    buffer = buf,
    once = true,
    callback = function()
      -- scheduled: a window cannot be closed from inside the event that is leaving it
      vim.schedule(close)
    end,
  })
  return win
end

---`:Tasks activity [week|month|<from> [<to>]] [--gap=60] [--area=]`
---@param ctx table
function M.run(ctx)
  local args, flags = ctx.args or {}, ctx.flags or {}
  local gap = flags.gap and tonumber(flags.gap)
  if flags.gap and not gap then
    notify.error("--gap must be a number of minutes")
    return
  end
  local p, err = M.period(args.from, args.to, model.today())
  if not p then
    notify.error(tostring(err))
    return
  end
  M.open(p, { area = flags.area, gap = gap })
end

return M
