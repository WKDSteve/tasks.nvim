---@module 'tasks_nvim.ui.time_cmd'
---@brief `:Tasks time ...`: the calendar entries that are no meetings in the editor: look at a window, add one, end one.
---@description
--- A thin layer: the picker (`vim.ui.select`), the words of the command line and the messages are here. What is shown is
--- the document `tasks.time_entries` (its entries, its totals, its types with their labels), every write goes through
--- the write door (`time_add`, `time_set`), so the editor does what the app and the CLI do and knows no type of its own.
---
--- Not its job: reading or writing the day files (`time_entries`, `time_write`), the figures of longer windows
--- (`tasks time stats`).

local contract = require("tasks_nvim.contract")
local model = require("tasks_nvim.model")
local te = require("tasks_nvim.time_entries")
local vault = require("tasks_nvim.vault")
local notify = require("lib.nvim.notify").create("[tasks]")

local M = {}

---How many days back `:Tasks time end` looks for an entry that is still open.
M.OPEN_DAYS = 7

---Send one operation through the write door; nil and a message on failure.
local run_op = require("tasks_nvim.ui.write_door").run

---Minutes as `H:MM`.
---@param n integer
---@return string
local function h_mm(n)
  return ("%d:%02d"):format(math.floor(n / 60), n % 60)
end

---The time now, `HH:MM`.
---@return string
local function now()
  return os.date("%H:%M") --[[@as string]]
end

---The document of a window, or nil after a message.
---@param params table
---@return table|nil doc
local function read(params)
  local doc, err = contract.time_entries(params)
  if not doc then
    notify.error(tostring(type(err) == "table" and err.message or err))
    return nil
  end
  for _, p in ipairs(doc.problems) do
    notify.warn(("%s: %s"):format(p.file, p.msg))
  end
  for _, dir in ipairs(doc.incomplete) do
    notify.warn("cannot read " .. dir)
  end
  return doc
end

---The time of an entry as it stands in its day: `09:00-10:30`, `09:00-` (open), `-10:30`, `all-day`.
---@param e table  # An item of `tasks.time_entries`.
---@return string
local function span(e)
  return e.all_day and te.ALL_DAY or ((e.start or "") .. "-" .. (e["end"] or ""))
end

---@class Tasks.TimeRow
---@field kind "entry"|"total"
---@field text string
---@field item? table     # The entry.
---@field type? string    # The type a total sums up.

---What the picker shows: the entries of the window in their order, then what each type adds up to.
---@param doc table  # `tasks.time_entries`
---@return Tasks.TimeRow[]
function M.rows(doc)
  local label = {}
  for _, t in ipairs(doc.time_types) do
    label[t.name] = t.label.en
  end
  local out = {}
  for _, e in ipairs(doc.items) do
    local parts = {
      e.date,
      ("%-11s"):format(span(e)),
      ("%5s"):format(e.all_day and "" or h_mm(e.minutes)),
      e.type .. (e.reason and ("/" .. e.reason) or ""),
    }
    if (e.title or "") ~= "" then
      parts[#parts + 1] = e.title
    end
    if #e.tags > 0 then
      parts[#parts + 1] = "#" .. table.concat(e.tags, " #")
    end
    if e.path then
      parts[#parts + 1] = "-> " .. e.path
    end
    parts[#parts + 1] = "(" .. e.area .. ")"
    out[#out + 1] = { kind = "entry", item = e, text = table.concat(parts, "  ") }
  end
  for _, s in ipairs(doc.totals) do
    local sum = {}
    if s.minutes > 0 or s.days == 0 then
      sum[1] = h_mm(s.minutes) .. (s.open and " so far" or "")
    end
    if s.days > 0 then
      sum[#sum + 1] = ("%d day(s)"):format(s.days)
    end
    out[#out + 1] = {
      kind = "total",
      type = s.type,
      text = ("sum  %s  %s"):format(label[s.type] or s.type, table.concat(sum, " + ")),
    }
  end
  return out
end

---Open the day file of an entry, at its line.
---@param id string  # `<area>/<YYYY-MM-DD>#<n>`
function M.open(id)
  local area, date, n, calendar = te.parse_id(id)
  local root = require("tasks_nvim.vault").root()
  if not area or not date or not root then
    notify.error("no such entry: " .. id)
    return
  end
  local path = te.day_path(root, area, date, calendar)
  local ok, err = pcall(require("lib.nvim.buffer.open_literal"), path)
  if not ok then
    notify.error(("cannot open %s: %s"):format(id, tostring(err)))
    return
  end
  local day = te.from_file(path, { area = area, date = date, calendar = calendar })
  local entry = day and day.entries[n]
  if entry then
    pcall(vim.api.nvim_win_set_cursor, 0, { entry.line, 0 })
  end
end

---A day of the command line, or nil after a message.
---@param name string
---@param value string|nil
---@param default string
---@return string|nil
local function day_of(name, value, default)
  if value == nil then
    return default
  end
  local day = model.day_word(value, model.today())
  if not day then
    notify.error(("%s takes YYYY-MM-DD, today, <n>d or <n>w (days or weeks ago)"):format(name))
  end
  return day
end

---Show a window; a chosen entry opens its day file, a chosen sum the entries of its type.
---@param params table  # Of `contract.time_entries`.
local function show(params)
  local doc = read(params)
  if not doc then
    return
  end
  local window = params.since == params["until"] and params.since
    or (params.since .. " to " .. params["until"])
  if #doc.items == 0 then
    notify.info(("no entries, %s%s"):format(window, params.area and (" in " .. params.area) or ""))
    return
  end
  vim.ui.select(M.rows(doc), {
    prompt = "Time " .. window,
    format_item = function(row)
      return row.text
    end,
  }, function(row)
    if not row then
      return
    elseif row.kind == "entry" then
      M.open(row.item.id)
    elseif params.type == nil then
      show(vim.tbl_extend("force", params, { type = row.type }))
    end
  end)
end

---`:Tasks time [<area>] [--since=] [--until=] [--type=] [--calendar=]`: the entries of a window (default: today)
---with the sums per type. `--since` alone reaches up to today.
---@param ctx table
function M.list(ctx)
  local flags = ctx.flags or {}
  local today = model.today()
  local since = day_of("--since", flags.since, today)
  local until_ = since and day_of("--until", flags["until"], since > today and since or today)
  if not since or not until_ then
    return
  end
  show({
    since = since,
    ["until"] = until_,
    area = ctx.args and ctx.args.area or nil,
    type = flags.type,
    calendar = flags.calendar,
  })
end

---`:Tasks time add <area> <time> [<type>[/<reason>]] [<title...>] [--date=] [--calendar=] [--tags=a,b]`: `now` as the
---time begins an entry that is open. The first word after the time is the type when the engine has a type of that name;
---else every word is the title and the type is picked from the engine's list.
---@param ctx table
function M.add(ctx)
  local flags, words = ctx.flags or {}, vim.list_slice(ctx.rest or {}, 1)
  local time = ctx.args.time == "now" and (now() .. "-") or ctx.args.time
  local entry = te.time_fields(time)
  if not entry then
    notify.error("the time is now, HH:MM-HH:MM, HH:MM-, -HH:MM or all-day, not " .. time)
    return
  end
  local date = day_of("--date", flags.date, model.today())
  if not date then
    return
  end
  if flags.tags and flags.tags ~= "" then
    entry.tags = vim.split(flags.tags, ",", { plain = true, trimempty = true })
  end
  local root = vault.root()
  local book = root and require("tasks_nvim.time_types").load(root).book or nil
  -- a hidden type is not offered, but its name written out is still a type
  local types, names = {}, {}
  for _, t in ipairs(te.type_list(flags.calendar, book)) do
    names[t.name] = true
    if not t.hidden then
      types[#types + 1] = t
    end
  end
  local name, reason = (words[1] or ""):match("^([^/]+)/?(.*)$")

  ---@param chosen string
  local function write(chosen)
    entry.type = chosen
    entry.title = #words > 0 and table.concat(words, " ") or nil
    local done = run_op({
      op = "time_add",
      area = ctx.args.area,
      date = date,
      entry = entry,
      calendar = flags.calendar,
    })
    if done then
      notify.info(("%s %s added on %s"):format(time, chosen, date))
      vim.cmd("checktime")
    end
  end

  if name and names[name] then
    table.remove(words, 1)
    entry.reason = reason ~= "" and reason or nil
    write(name)
    return
  end
  vim.ui.select(types, {
    prompt = "Type",
    format_item = function(t)
      return ("%s  (%s / %s)"):format(t.name, t.label.de, t.label.en)
    end,
  }, function(t)
    if t then
      write(t.name)
    end
  end)
end

---`:Tasks time end [<area>] [--time=HH:MM]`: give the open entry its end (now, or the time given). With several open
---ones it asks which. One of an earlier day needs the time: now is not when it ended.
---@param ctx table
function M.finish(ctx)
  local today = model.today()
  local at = ctx.flags and ctx.flags.time or nil
  local open = {}
  for _, calendar in ipairs(te.CALENDARS) do
    local doc = read({
      since = model.add_days(today, -M.OPEN_DAYS),
      ["until"] = today,
      area = ctx.args and ctx.args.area or nil,
      calendar = calendar,
    })
    if not doc then
      return
    end
    vim.list_extend(
      open,
      vim.tbl_filter(function(row)
        return row.kind == "entry" and row.item.open == true
      end, M.rows(doc))
    )
  end

  ---@param row Tasks.TimeRow|nil
  local function close(row)
    if not row then
      return
    end
    local e = row.item --[[@as table]]
    if not at and e.date ~= today then
      notify.error(("%s was begun on %s: say when it ended (--time=HH:MM)"):format(e.id, e.date))
      return
    end
    local stop = at or now()
    -- the version that was read: an entry changed in between is refused, not ended by its place in the day
    if run_op({ op = "time_set", id = e.id, patch = { ["end"] = stop }, if_match = e.etag }) then
      notify.info(("%s %s-%s ended"):format(e.type, e.start, stop))
      vim.cmd("checktime")
    end
  end

  if #open == 0 then
    notify.info(("no open entry in the last %d days"):format(M.OPEN_DAYS))
  elseif #open == 1 then
    close(open[1])
  else
    vim.ui.select(open, {
      prompt = "End which entry?",
      format_item = function(row)
        return row.text
      end,
    }, close)
  end
end

return M
