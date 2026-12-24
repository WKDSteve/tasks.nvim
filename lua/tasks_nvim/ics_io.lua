---@module 'tasks_nvim.ics_io'
---@brief Calendar entries in and out: an iCalendar file (RFC 5545, `VEVENT`) read as a `time-blocks/1` document
---@brief (`to_blocks`), and calendar entries written as one (`from_entries`). No file is touched.
---@description
--- `to_blocks(text, opts)` reads the events of a `VCALENDAR` and gives the document `time_import` takes. Nothing is
--- written and nothing is asked of a service: plain text in, a table out (like `contacts_io` for vCard).
---
--- What an event becomes:
---   - `SUMMARY` the `title` (one line, braces made round, cut at the engine's limit; a title that ends in a `#word`
---     gets it in parentheses, so it does not read back as a tag);
---   - `DTSTART`/`DTEND` (or `DURATION`) the `date`, `start` and `end`, in the zone of the document; an event over
---     midnight is one entry per day (`24:00` and `00:00` at the seams); a day-long event (`VALUE=DATE`, the end not
---     included) one `all_day` entry per day;
---   - `UID` and the day the `key` (`<uid>:<YYYY-MM-DD>`; a UID with other signs than the key allows, or too long, is
---     replaced by a hash of it, so a second import of the same file finds the same keys);
---   - `CATEGORIES` the `tags`; a category that is a type of the engine (`work`, `absence`, ...) gives the `type` when
---     `opts.type` is not given, and with `absence` a reason word (`vacation`, ...) the `reason` (casedesk writes its
---     type as the first category). Else the type is `opts.type`, by default `note`.
---
--- Left out on purpose: participants (`ATTENDEE`, `ORGANIZER`), the place (`LOCATION`), the text (`DESCRIPTION`),
--- alarms. A calendar entry is no meeting; whoever needs the participants makes a meeting.
---
--- Times: a time with `Z` is UTC, one with `TZID` is in that zone, one without either is floating (the reader's wall
--- time, taken as it is). The zone of a `TZID` comes from the `VTIMEZONE` of the file, else from the zones this module
--- knows (`ZONES`: current rules of the EU and the US and some zones without summer time, under their IANA and their
--- Windows names). The zone of the document is `opts.tz`, else the calendar's `X-WR-TIMEZONE` (Google), else the zone
--- of the first event that has one (a Windows name taken as its IANA name). A file of day-long or floating events only
--- needs none.
---
--- A window (`opts.from` to `opts.to`, both days, both or neither) keeps the entries of those days only and reads a
--- series: `RRULE` (`FREQ` `DAILY`, `WEEKLY`, `MONTHLY`, `YEARLY` with `INTERVAL`, `COUNT`, `UNTIL`, `BYDAY`,
--- `BYMONTHDAY`, `BYMONTH`, `BYSETPOS`, `WKST`), `RDATE`, `EXDATE` and the events that stand in for one occurrence
--- (`RECURRENCE-ID`, a cancelled one takes its occurrence away). The time of day is that of the zone of the event, so a
--- series keeps its wall time over a change of summer time. A rule of another kind is named in `messages` and only its
--- first occurrence is read. Without a window a series is named in `messages` and only its first occurrence is read,
--- the others are not asked for.
--- An event that is `CANCELLED` is left out and named. No message names a title or a person: events are named by their
--- number in the file.

local contacts_io = require("tasks_nvim.contacts_io")
local fsio = require("tasks_nvim.fsio")
local meetings = require("tasks_nvim.meetings")
local time_entries = require("tasks_nvim.time_entries")

local M = {}

---Most events one file may hold; the rest is not read.
M.MAX_EVENTS = 5000

---Most days one event may cover (a longer one is left out and named).
M.MAX_SPAN_DAYS = 366

---Most periods (days, weeks, months, years) of all series together that one read walks through; beyond that the
---series are cut and said so.
M.MAX_STEPS = 1000000

---Largest `INTERVAL` of a rule that is computed.
M.MAX_INTERVAL = 10000

-- Most steps one series may take (a step is a period, or a day a rule names in it): one series cannot use up the
-- budget of the file, so that a later one is still read
M.MAX_SERIES_STEPS = 50000

---Most sections of one zone that may repeat every year (`RRULE`): they are the only ones that are worked out again
---for each year asked for, so a zone with more is not computed. A zone export holds a few dozen at most; sections
---that name single days are looked up, whatever their number.
M.MAX_ZONE_RULES = 200

-- The longest link of an event, in bytes
M.MAX_LINK = 2000

---Most lines of the report; how many more there were is said in one last line. A calendar comes from somebody else: a
---line per occurrence would make an answer many times longer than the text.
M.MAX_MESSAGES = 200

-- The join services whose link is taken out of the place or the description of an event (with their sub-domains)
M.LINK_HOSTS = { "teams.microsoft.com", "zoom.us" }

---The source of the document when `opts.source` does not name one.
M.DEFAULT_SOURCE = "ics"

---The type of an entry when neither `opts.type` nor a category gives one.
M.DEFAULT_TYPE = "note"

-- ── the calendar ────────────────────────────────────────────────────────────

---The number of a day, counted from 1970-01-01 (proleptic Gregorian).
---@param y integer
---@param m integer
---@param d integer
---@return integer
function M.day_number(y, m, d)
  y = m <= 2 and y - 1 or y
  local era = math.floor(y / 400)
  local yoe = y - era * 400
  local mp = (m + 9) % 12
  local doy = math.floor((153 * mp + 2) / 5) + d - 1
  local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
  return era * 146097 + doe - 719468
end

---The day of a day number.
---@param n integer
---@return integer y
---@return integer m
---@return integer d
function M.civil(n)
  n = n + 719468
  local era = math.floor(n / 146097)
  local doe = n - era * 146097
  local yoe = math.floor(
    (doe - math.floor(doe / 1460) + math.floor(doe / 36524) - math.floor(doe / 146096)) / 365
  )
  local y = yoe + era * 400
  local doy = doe - (365 * yoe + math.floor(yoe / 4) - math.floor(yoe / 100))
  local mp = math.floor((5 * doy + 2) / 153)
  local d = doy - math.floor((153 * mp + 2) / 5) + 1
  local m = mp < 10 and mp + 3 or mp - 9
  return m <= 2 and y + 1 or y, m, d
end

---`YYYY-MM-DD` of a day number.
---@param n integer
---@return string
local function iso(n)
  local y, m, d = M.civil(n)
  return ("%04d-%02d-%02d"):format(y, m, d)
end

---The weekday of a day number, 0 Sunday .. 6 Saturday.
---@param n integer
---@return integer
local function weekday(n)
  return (n + 4) % 7
end

---The days of a month.
---@param y integer
---@param m integer
---@return integer
local function month_days(y, m)
  if m == 12 then
    return 31
  end
  return M.day_number(y, m + 1, 1) - M.day_number(y, m, 1)
end

local WEEKDAYS = { SU = 0, MO = 1, TU = 2, WE = 3, TH = 4, FR = 5, SA = 6 }

-- ── content lines ───────────────────────────────────────────────────────────

---Unfold the lines (a line break followed by a blank or a tab continues the line; CRLF, CR and LF all end a line).
---@param text string
---@return string[]
local function unfold(text)
  if text:sub(1, 3) == "\239\187\191" then
    text = text:sub(4)
  end
  text = text:gsub("\r\n?", "\n")
  local out = {}
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do
    local first = line:sub(1, 1)
    if (first == " " or first == "\t") and #out > 0 then
      out[#out] = out[#out] .. line:sub(2)
    elseif line ~= "" then
      out[#out + 1] = line
    end
  end
  return out
end

---One content line: name, parameters (upper-case keys, quotes taken off), value. Nil when it has no colon.
---@param line string
---@return { name: string, params: table<string, string>, value: string }|nil
local function split_line(line)
  local quoted, colon = false, nil
  for i = 1, #line do
    local ch = line:sub(i, i)
    if ch == '"' then
      quoted = not quoted
    elseif ch == ":" and not quoted then
      colon = i
      break
    end
  end
  if not colon then
    return nil
  end
  local head, value = line:sub(1, colon - 1), line:sub(colon + 1)
  local parts, cur, q = {}, {}, false
  for i = 1, #head do
    local ch = head:sub(i, i)
    if ch == '"' then
      q = not q
      cur[#cur + 1] = ch
    elseif ch == ";" and not q then
      parts[#parts + 1] = table.concat(cur)
      cur = {}
    else
      cur[#cur + 1] = ch
    end
  end
  parts[#parts + 1] = table.concat(cur)
  local params = {}
  for i = 2, #parts do
    local k, v = parts[i]:match("^([^=]+)=(.*)$")
    if k then
      params[k:upper()] = (v:gsub('^"(.*)"$', "%1"))
    end
  end
  return { name = parts[1]:upper(), params = params, value = value }
end

---The text of a value: `\n` a line break, `\,` `\;` `\\` the sign itself.
---@param s string
---@return string
local function unescape(s)
  return (
    s:gsub("\\(.)", function(c)
      if c == "n" or c == "N" then
        return "\n"
      end
      return c
    end)
  )
end

---Split a list value at the commas that are not escaped; each part unescaped.
---@param s string
---@return string[]
local function split_list(s)
  local out, cur, i = {}, {}, 1
  while i <= #s do
    local ch = s:sub(i, i)
    if ch == "\\" and i < #s then
      cur[#cur + 1] = s:sub(i, i + 1)
      i = i + 2
    elseif ch == "," then
      out[#out + 1] = unescape(table.concat(cur))
      cur = {}
      i = i + 1
    else
      cur[#cur + 1] = ch
      i = i + 1
    end
  end
  out[#out + 1] = unescape(table.concat(cur))
  return out
end

---Read the components: the events (their properties; those of an alarm inside left out), the zones of the file and
---the properties of the calendar.
---@param lines string[]
---@return { events: table[], zones: table<string, table[]>, calendar: table<string, table>, too_many: boolean }
local function components(lines)
  local res = { events = {}, zones = {}, calendar = {}, too_many = false }
  local stack = {}
  local event, zone_id, zone_obs, obs
  for _, line in ipairs(lines) do
    local cl = split_line(line)
    if cl then
      local top = stack[#stack]
      if cl.name == "BEGIN" then
        local what = vim.trim(cl.value):upper()
        stack[#stack + 1] = what
        if what == "VEVENT" and top == "VCALENDAR" then
          if #res.events >= M.MAX_EVENTS then
            res.too_many = true
            event = nil
          else
            event = { props = {}, cats = {}, exdates = {}, rdates = {} }
            res.events[#res.events + 1] = event
          end
        elseif what == "VTIMEZONE" then
          zone_id, zone_obs = nil, {}
        elseif (what == "STANDARD" or what == "DAYLIGHT") and top == "VTIMEZONE" then
          obs = { props = {} }
          zone_obs[#zone_obs + 1] = obs
        end
      elseif cl.name == "END" then
        local what = vim.trim(cl.value):upper()
        -- close up to the component named (a missing END inside is forgiven)
        for i = #stack, 1, -1 do
          if stack[i] == what then
            for j = #stack, i, -1 do
              stack[j] = nil
            end
            break
          end
        end
        if what == "VEVENT" then
          event = nil
        elseif what == "VTIMEZONE" then
          if zone_id and zone_obs and #zone_obs > 0 then
            res.zones[zone_id] = zone_obs
          end
          zone_id, zone_obs = nil, nil
        elseif what == "STANDARD" or what == "DAYLIGHT" then
          obs = nil
        end
      elseif top == "VEVENT" and event then
        if cl.name == "CATEGORIES" then
          event.cats[#event.cats + 1] = cl.value
        elseif cl.name == "EXDATE" or cl.name == "RDATE" then
          local list = cl.name == "EXDATE" and event.exdates or event.rdates
          list[#list + 1] = cl
          event.props[cl.name] = event.props[cl.name] or cl
        elseif not event.props[cl.name] then
          event.props[cl.name] = cl
        end
      elseif top == "VTIMEZONE" and cl.name == "TZID" then
        zone_id = vim.trim(cl.value)
      elseif (top == "STANDARD" or top == "DAYLIGHT") and obs then
        if cl.name == "RDATE" then
          obs.rdates = obs.rdates or {}
          obs.rdates[#obs.rdates + 1] = cl.value
        elseif not obs.props[cl.name] then
          obs.props[cl.name] = cl
        end
      elseif top == "VCALENDAR" then
        res.calendar[cl.name] = res.calendar[cl.name] or cl
      end
    end
  end
  return res
end

-- ── times ───────────────────────────────────────────────────────────────────

---A `DATE` or `DATE-TIME` value: `{ date = true, day }` or `{ day, secs, utc?, tzid? }` (`secs` since midnight).
---@param cl { params: table<string, string>, value: string }
---@return table|nil
local function read_time(cl)
  local v = vim.trim(cl.value)
  local y, mo, d = v:match("^(%d%d%d%d)(%d%d)(%d%d)$")
  if y then
    mo, d = tonumber(mo), tonumber(d)
    if mo < 1 or mo > 12 or d < 1 or d > month_days(tonumber(y), mo) then
      return nil
    end
    return { date = true, day = M.day_number(tonumber(y), mo, d) }
  end
  local h, mi, s, z
  y, mo, d, h, mi, s, z = v:match("^(%d%d%d%d)(%d%d)(%d%d)T(%d%d)(%d%d)(%d%d)(Z?)$")
  if not y then
    return nil
  end
  mo, d, h, mi, s = tonumber(mo), tonumber(d), tonumber(h), tonumber(mi), tonumber(s)
  if
    mo < 1
    or mo > 12
    or d < 1
    or d > month_days(tonumber(y), mo)
    or h > 23
    or mi > 59
    or s > 60
  then
    return nil
  end
  local t = { day = M.day_number(tonumber(y), mo, d), secs = h * 3600 + mi * 60 + math.min(s, 59) }
  if z == "Z" then
    t.utc = true
  elseif cl.params.TZID and cl.params.TZID ~= "" then
    -- an old form writes the zone with a leading slash
    t.tzid = (cl.params.TZID:gsub("^/", ""))
  end
  return t
end

---A `DURATION` (`P1DT2H`, `-PT15M`, `P2W`) in seconds; `days` says whether it is made of days or weeks only.
---@param s string
---@return integer|nil secs
---@return boolean|nil days_only
function M.duration(s)
  s = vim.trim(s or "")
  local sign, rest = s:match("^([%+%-]?)P(.+)$")
  if not rest then
    return nil
  end
  local f = sign == "-" and -1 or 1
  local w = rest:match("^(%d+)W$")
  if w then
    return f * tonumber(w) * 7 * 86400, true
  end
  local dpart, tpart = rest:match("^(%d*D?)(.*)$")
  local days = dpart ~= "" and tonumber(dpart:match("^(%d+)D$")) or 0
  if dpart ~= "" and not dpart:match("^%d+D$") then
    return nil
  end
  local secs = 0
  if tpart ~= "" then
    local body = tpart:match("^T(.+)$")
    if not body then
      return nil
    end
    local total, seen = 0, false
    for num, unit in body:gmatch("(%d+)([HMS])") do
      seen = true
      total = total + tonumber(num) * (unit == "H" and 3600 or unit == "M" and 60 or 1)
    end
    if not seen or body:gsub("%d+[HMS]", "") ~= "" then
      return nil
    end
    secs = total
  end
  return f * (days * 86400 + secs), tpart == ""
end

-- ── zones ───────────────────────────────────────────────────────────────────

---A zone as observances: `{ onset = { day, secs } (local, in `from`), from, to, rule? = { month, nth, wd, monthdays? },
---rdates? = { {day, secs} }, until? }` (offsets in seconds east of UTC).

local H = 3600

---A zone with the summer time of the EU (since 1996: last Sunday of March and of October, at 01:00 UTC).
local function eu(std)
  return {
    {
      onset = { M.day_number(1996, 3, 31), H + std },
      from = std,
      to = std + H,
      rule = { month = 3, nth = -1, wd = 0 },
    },
    {
      onset = { M.day_number(1996, 10, 27), H + std + H },
      from = std + H,
      to = std,
      rule = { month = 10, nth = -1, wd = 0 },
    },
  }
end

---A zone with the summer time of the US (since 2007: second Sunday of March, first of November, at 02:00 local).
local function us(std)
  return {
    {
      onset = { M.day_number(2007, 3, 11), 2 * H },
      from = std,
      to = std + H,
      rule = { month = 3, nth = 2, wd = 0 },
    },
    {
      onset = { M.day_number(2007, 11, 4), 2 * H },
      from = std + H,
      to = std,
      rule = { month = 11, nth = 1, wd = 0 },
    },
  }
end

---A zone without summer time.
local function fixed(off)
  return { { onset = { M.day_number(1970, 1, 1), 0 }, from = off, to = off } }
end

---The zones this module knows when a file does not define them: name -> { iana, make, arg }. Current rules only (a
---time before the rule began is read with it all the same).
---@type table<string, { iana: string, make: fun(off: integer): table[], off: integer }>
M.ZONES = {}
do
  local function add(names, make, off)
    local iana = names[1]
    for _, n in ipairs(names) do
      M.ZONES[n] = { iana = iana, make = make, off = off }
    end
  end
  add(
    { "UTC", "Etc/UTC", "Etc/GMT", "GMT", "Z", "UTC+00:00", "Coordinated Universal Time" },
    fixed,
    0
  )
  add({ "Europe/London", "GMT Standard Time" }, eu, 0)
  for _, n in ipairs({ "Europe/Dublin", "Europe/Lisbon", "Atlantic/Canary", "Atlantic/Madeira" }) do
    add({ n }, eu, 0)
  end
  add({ "Europe/Vienna", "W. Europe Standard Time" }, eu, H)
  add({ "Europe/Budapest", "Central Europe Standard Time" }, eu, H)
  add({ "Europe/Warsaw", "Central European Standard Time" }, eu, H)
  add({ "Europe/Paris", "Romance Standard Time" }, eu, H)
  for _, n in ipairs({
    "Europe/Berlin",
    "Europe/Zurich",
    "Europe/Rome",
    "Europe/Madrid",
    "Europe/Amsterdam",
    "Europe/Brussels",
    "Europe/Prague",
    "Europe/Bratislava",
    "Europe/Ljubljana",
    "Europe/Zagreb",
    "Europe/Belgrade",
    "Europe/Luxembourg",
    "Europe/Copenhagen",
    "Europe/Stockholm",
    "Europe/Oslo",
    "Europe/Monaco",
    "Europe/Vaduz",
    "Europe/Malta",
  }) do
    add({ n }, eu, H)
  end
  add({ "Europe/Helsinki", "FLE Standard Time" }, eu, 2 * H)
  add({ "Europe/Athens", "GTB Standard Time" }, eu, 2 * H)
  add({ "Europe/Bucharest", "E. Europe Standard Time" }, eu, 2 * H)
  for _, n in ipairs({
    "Europe/Sofia",
    "Europe/Riga",
    "Europe/Tallinn",
    "Europe/Vilnius",
    "Europe/Kyiv",
    "Europe/Kiev",
  }) do
    add({ n }, eu, 2 * H)
  end
  add({ "America/New_York", "Eastern Standard Time" }, us, -5 * H)
  add({ "America/Chicago", "Central Standard Time" }, us, -6 * H)
  add({ "America/Denver", "Mountain Standard Time" }, us, -7 * H)
  add({ "America/Los_Angeles", "Pacific Standard Time" }, us, -8 * H)
  add({ "America/Phoenix", "US Mountain Standard Time" }, fixed, -7 * H)
  add({ "Europe/Moscow", "Russian Standard Time" }, fixed, 3 * H)
  add({ "Europe/Istanbul", "Turkey Standard Time" }, fixed, 3 * H)
  add({ "Asia/Dubai", "Arabian Standard Time" }, fixed, 4 * H)
  add({ "Asia/Kolkata", "India Standard Time", "Asia/Calcutta" }, fixed, 5 * H + 1800)
  add({ "Asia/Singapore", "Singapore Standard Time" }, fixed, 8 * H)
  add({ "Asia/Shanghai", "China Standard Time" }, fixed, 8 * H)
  add({ "Asia/Tokyo", "Tokyo Standard Time" }, fixed, 9 * H)
end

---An offset `+0100`, `-0530`, `+013045` in seconds.
---@param s string|nil
---@return integer|nil
local function read_offset(s)
  local sign, hh, mm, ss = vim.trim(s or ""):match("^([%+%-])(%d%d)(%d%d)(%d?%d?)$")
  if not sign then
    return nil
  end
  local v = tonumber(hh) * H + tonumber(mm) * 60 + (tonumber(ss) or 0)
  return sign == "-" and -v or v
end

---The numbers of a `BY` list, each once (a repeated one would only cost time); nil when a part is no number, is
---zero or is further from zero than `max`, and when there is none.
---@param s string
---@param max integer
---@return integer[]|nil
local function numbers(s, max)
  local out, have = {}, {}
  for part in s:gmatch("[^,]+") do
    local n = tonumber(part:match("^[%+%-]?%d+$"))
    if not n or n == 0 or math.abs(n) > max then
      return nil
    end
    if not have[n] then
      have[n] = true
      out[#out + 1] = n
    end
  end
  return #out > 0 and out or nil
end

---A yearly rule of an `RRULE`, or nil when it is one this module does not compute.
---@param value string
---@return table|nil
local function read_rule(value)
  local p = {}
  for k, v in value:gmatch("([%u%-]+)=([^;]+)") do
    p[k] = v
  end
  if p.FREQ ~= "YEARLY" or not p.BYMONTH or not p.BYMONTH:match("^%d+$") then
    return nil
  end
  local rule = { month = tonumber(p.BYMONTH) }
  if p.UNTIL then
    local y, mo, d = p.UNTIL:match("^(%d%d%d%d)(%d%d)(%d%d)")
    if y then
      rule["until"] = M.day_number(tonumber(y), tonumber(mo), tonumber(d))
    end
  end
  -- a month has 31 days: the list is walked for every year of every offset that is asked for
  local monthdays
  if p.BYMONTHDAY then
    monthdays = numbers(vim.trim(p.BYMONTHDAY), 31)
    if not monthdays then
      return nil
    end
  end
  if p.BYDAY then
    local nth, wd = p.BYDAY:match("^([%+%-]?%d*)(%u%u)$")
    -- a sign without a number, and the week 0, name no day
    if nth and nth ~= "" and (tonumber(nth) or 0) == 0 then
      return nil
    end
    if not wd or not WEEKDAYS[wd] then
      return nil
    end
    rule.wd = WEEKDAYS[wd]
    if nth ~= "" then
      rule.nth = tonumber(nth)
    elseif monthdays then
      rule.monthdays = monthdays
    else
      return nil
    end
  elseif monthdays and #monthdays == 1 and monthdays[1] > 0 then
    rule.monthday = monthdays[1]
  else
    return nil
  end
  return rule
end

---The observances of a `VTIMEZONE` of the file, or nil; with `why` when the zone is not computed.
---@param list table[]
---@return table[]|nil
---@return string|nil why
local function zone_of_file(list)
  local out = {}
  local rules = 0
  for _, o in ipairs(list) do
    local start = o.props.DTSTART and read_time(o.props.DTSTART)
    local from = read_offset(o.props.TZOFFSETFROM and o.props.TZOFFSETFROM.value)
    local to = read_offset(o.props.TZOFFSETTO and o.props.TZOFFSETTO.value)
    if start and from and to then
      local ob = { onset = { start.day, start.secs or 0 }, from = from, to = to }
      if o.props.RRULE then
        ob.rule = read_rule(o.props.RRULE.value)
        if ob.rule then
          rules = rules + 1
          if rules > M.MAX_ZONE_RULES then
            return nil, ("it has more than %d yearly rules"):format(M.MAX_ZONE_RULES)
          end
        end
      end
      for _, rd in ipairs(o.rdates or {}) do
        for _, part in ipairs(vim.split(rd, ",", { plain = true })) do
          local t = read_time({ params = {}, value = part })
          if t then
            ob.rdates = ob.rdates or {}
            ob.rdates[#ob.rdates + 1] = { t.day, t.secs or 0 }
          end
        end
      end
      out[#out + 1] = ob
    end
  end
  return #out > 0 and out or nil
end

---The day of a yearly rule in year `y`, or nil.
---@param rule table
---@param y integer
---@return integer|nil
local function rule_day(rule, y)
  local m = rule.month
  if m < 1 or m > 12 then
    return nil
  end
  local first, len = M.day_number(y, m, 1), month_days(y, m)
  if rule.monthday then
    return rule.monthday <= len and first + rule.monthday - 1 or nil
  end
  if rule.monthdays then
    for _, md in ipairs(rule.monthdays) do
      local dn = md > 0 and first + md - 1 or first + len + md
      if weekday(dn) == rule.wd then
        return dn
      end
    end
    return nil
  end
  if rule.nth > 0 then
    local dn = first + (rule.wd - weekday(first)) % 7 + (rule.nth - 1) * 7
    return dn < first + len and dn or nil
  end
  local last = first + len - 1
  local dn = last - (weekday(last) - rule.wd) % 7 + (rule.nth + 1) * 7
  return dn >= first and dn or nil
end

-- A change of a zone is `{ u, off, n }`: from the instant `u` the offset is `off`; `n` is the position of its section
-- (of two changes at one instant, the one of the earlier section counts)

---@param a table
---@param b table
local function before_change(a, b)
  if a[1] ~= b[1] then
    return a[1] < b[1]
  end
  return a[3] > b[3]
end

---The last change of a sorted list at or before `t`, or nil.
---@param list table[]
---@param t integer
---@return table|nil
local function last_change(list, t)
  local lo, hi = 1, #list
  while lo <= hi do
    local mid = math.floor((lo + hi) / 2)
    if list[mid][1] <= t then
      lo = mid + 1
    else
      hi = mid - 1
    end
  end
  return list[hi]
end

---What `offset_at` looks up, built once per zone: the changes on single days, sorted, the sections that repeat and
---the offset before the first change.
---@param obs table[]
---@return table
local function index_of(obs)
  if obs.index then
    return obs.index
  end
  local index = { fixed = {}, yearly = {}, years = {}, before = 0 }
  local earliest
  for n, o in ipairs(obs) do
    local function add(day, secs)
      index.fixed[#index.fixed + 1] = { day * 86400 + secs - o.from, o.to, n }
    end
    local first = o.onset[1] * 86400 + o.onset[2] - o.from
    if not earliest or first < earliest then
      earliest, index.before = first, o.from
    end
    add(o.onset[1], o.onset[2])
    for _, rd in ipairs(o.rdates or {}) do
      add(rd[1], rd[2])
    end
    if o.rule then
      index.yearly[#index.yearly + 1] = { o = o, n = n }
    end
  end
  table.sort(index.fixed, before_change)
  obs.index = index
  return index
end

---The changes the yearly sections of a zone make in year `y`, sorted (kept for the next time).
---@param index table
---@param y integer
---@return table[]
local function year_changes(index, y)
  local list = index.years[y]
  if not list then
    list = {}
    for _, r in ipairs(index.yearly) do
      local o = r.o
      local dn = rule_day(o.rule, y)
      if dn and dn >= o.onset[1] and (not o.rule["until"] or dn <= o.rule["until"]) then
        list[#list + 1] = { dn * 86400 + o.onset[2] - o.from, o.to, r.n }
      end
    end
    table.sort(list, before_change)
    index.years[y] = list
  end
  return list
end

---The offset of a zone at an instant (seconds since 1970 UTC).
---@param obs table[]
---@param t integer
---@return integer
local function offset_at(obs, t)
  local index = index_of(obs)
  local best = last_change(index.fixed, t)
  if #index.yearly > 0 then
    local y = M.civil(math.floor(t / 86400))
    for yy = y - 1, y do
      local c = last_change(year_changes(index, yy), t)
      if c and (not best or before_change(best, c)) then
        best = c
      end
    end
  end
  return best and best[2] or index.before
end

---A resolver of zone names: the zones of the file first, then `ZONES`.
---@param file_zones table<string, table[]>
---@return fun(name: string): table[]|nil
local function resolver(file_zones)
  local cache, whys = {}, {}
  return function(name)
    if cache[name] == nil then
      local obs
      if file_zones[name] then
        obs, whys[name] = zone_of_file(file_zones[name])
      end
      if not obs and M.ZONES[name] then
        local z = M.ZONES[name]
        obs = z.make(z.off)
      end
      cache[name] = obs or false
    end
    return cache[name] or nil, whys[name]
  end
end

---The instant of a wall time of a zone.
---@param obs table[]
---@param wall integer  # seconds since 1970 as if the wall time were UTC
---@return integer
local function to_utc(obs, wall)
  -- the offsets before and after a change near this time
  local before, after = offset_at(obs, wall - 86400), offset_at(obs, wall + 86400)
  local a, b = wall - before, wall - after
  local a_ok, b_ok = offset_at(obs, a) == before, offset_at(obs, b) == after
  if a_ok and b_ok then
    -- a time that happens twice is the first of the two (RFC 5545 3.3.5)
    return math.min(a, b)
  elseif a_ok then
    return a
  elseif b_ok then
    return b
  end
  -- a time the clock skips is read with the offset before the gap
  return a
end

-- ── series ──────────────────────────────────────────────────────────────────

---A rule of an event's `RRULE`, or nil when it is one this module does not compute. Days are day numbers.
---@param value string
---@return table|nil
local function read_series(value)
  local p = {}
  for k, v in value:gmatch("([%a%-]+)=([^;]+)") do
    p[k:upper()] = vim.trim(v):upper()
  end
  local freq = p.FREQ
  if freq ~= "DAILY" and freq ~= "WEEKLY" and freq ~= "MONTHLY" and freq ~= "YEARLY" then
    return nil
  end
  if p.BYWEEKNO or p.BYYEARDAY or p.BYHOUR or p.BYMINUTE or p.BYSECOND then
    return nil
  end
  local rule = { freq = freq, interval = 1, wkst = 1 }
  if p.INTERVAL then
    rule.interval = tonumber(p.INTERVAL:match("^%d+$"))
    if not rule.interval or rule.interval < 1 or rule.interval > M.MAX_INTERVAL then
      return nil
    end
  end
  if p.COUNT then
    rule.count = tonumber(p.COUNT:match("^%d+$"))
    if not rule.count then
      return nil
    end
  end
  if p.UNTIL then
    rule["until"] = read_time({ params = {}, value = p.UNTIL })
    if not rule["until"] then
      return nil
    end
  end
  if p.WKST then
    rule.wkst = WEEKDAYS[p.WKST]
    if not rule.wkst then
      return nil
    end
  end
  if p.BYDAY then
    rule.byday = {}
    local have = {}
    for part in p.BYDAY:gmatch("[^,]+") do
      local nth, wd = part:match("^([%+%-]?%d*)(%u%u)$")
      if not wd or not WEEKDAYS[wd] then
        return nil
      end
      local n = nth ~= "" and tonumber(nth) or nil
      if nth ~= "" and (not n or n == 0 or math.abs(n) > 5) then
        return nil
      end
      if n and freq ~= "MONTHLY" and freq ~= "YEARLY" then
        return nil
      end
      local id = wd .. tostring(n)
      if not have[id] then
        have[id] = true
        rule.byday[#rule.byday + 1] = { wd = WEEKDAYS[wd], nth = n }
      end
    end
  end
  if p.BYMONTHDAY then
    rule.bymonthday = numbers(p.BYMONTHDAY, 31)
    if not rule.bymonthday then
      return nil
    end
  end
  if p.BYMONTH then
    rule.bymonth = {}
    local list = numbers(p.BYMONTH, 12)
    if not list then
      return nil
    end
    for _, m in ipairs(list) do
      if m < 0 then
        return nil
      end
      rule.bymonth[m] = true
    end
  end
  if p.BYSETPOS then
    rule.bysetpos = numbers(p.BYSETPOS, 366)
    if not rule.bysetpos then
      return nil
    end
  end
  -- a weekday of a year without a month would count through the whole year: not computed
  if freq == "YEARLY" and rule.byday and not rule.bymonth then
    return nil
  end
  return rule
end

---The days of one month that a rule names.
---@param rule table
---@param y integer
---@param m integer
---@param start_dom integer  # Day of the month of the first occurrence.
---@param out integer[]
local function month_candidates(rule, y, m, start_dom, out)
  local first, len = M.day_number(y, m, 1), month_days(y, m)
  local function add(dom)
    if dom >= 1 and dom <= len then
      out[#out + 1] = first + dom - 1
    end
  end
  if rule.bymonthday then
    local wds
    if rule.byday then
      wds = {}
      for _, b in ipairs(rule.byday) do
        wds[b.wd] = true
      end
    end
    for _, md in ipairs(rule.bymonthday) do
      local dom = md > 0 and md or len + md + 1
      if not wds or wds[weekday(first + dom - 1)] then
        add(dom)
      end
    end
  elseif rule.byday then
    for _, b in ipairs(rule.byday) do
      local lead = (b.wd - weekday(first)) % 7 + 1
      if b.nth and b.nth > 0 then
        add(lead + (b.nth - 1) * 7)
      elseif b.nth then
        local last = lead + math.floor((len - lead) / 7) * 7
        add(last + (b.nth + 1) * 7)
      else
        for dom = lead, len, 7 do
          add(dom)
        end
      end
    end
  else
    add(start_dom)
  end
end

---The period `k` of a series: its first day and the days in it that the rule names, sorted, each once.
---@param rule table
---@param start integer  # Day of the first occurrence.
---@param k integer
---@return integer period_start
---@return integer[] days
local function period(rule, start, k)
  local y0, m0, d0 = M.civil(start)
  local out = {}
  local first
  local step = k * rule.interval
  if rule.freq == "DAILY" then
    first = start + step
    local _, m, dom = M.civil(first)
    local len = month_days((M.civil(first)), m)
    local fits = not rule.bymonth or rule.bymonth[m]
    if fits and rule.bymonthday then
      fits = false
      for _, md in ipairs(rule.bymonthday) do
        fits = fits or (md > 0 and md or len + md + 1) == dom
      end
    end
    if fits and rule.byday then
      fits = false
      for _, b in ipairs(rule.byday) do
        fits = fits or b.wd == weekday(first)
      end
    end
    if fits then
      out[1] = first
    end
  elseif rule.freq == "WEEKLY" then
    first = start - (weekday(start) - rule.wkst) % 7 + 7 * step
    for _, b in ipairs(rule.byday or { { wd = weekday(start) } }) do
      local d = first + (b.wd - rule.wkst) % 7
      local _, m = M.civil(d)
      if not rule.bymonth or rule.bymonth[m] then
        out[#out + 1] = d
      end
    end
  elseif rule.freq == "MONTHLY" then
    local index = y0 * 12 + (m0 - 1) + step
    local y, m = math.floor(index / 12), index % 12 + 1
    first = M.day_number(y, m, 1)
    if not rule.bymonth or rule.bymonth[m] then
      month_candidates(rule, y, m, d0, out)
    end
  else
    local y = y0 + step
    first = M.day_number(y, 1, 1)
    for m = 1, 12 do
      -- without BYMONTH a BYMONTHDAY names that day of every month (RFC 5545 3.3.10)
      if
        (rule.bymonth and rule.bymonth[m])
        or (not rule.bymonth and (rule.bymonthday ~= nil or m == m0))
      then
        month_candidates(rule, y, m, d0, out)
      end
    end
  end
  table.sort(out)
  local uniq = {}
  for _, d in ipairs(out) do
    if uniq[#uniq] ~= d then
      uniq[#uniq + 1] = d
    end
  end
  if rule.bysetpos then
    local picked = {}
    for _, pos in ipairs(rule.bysetpos) do
      local d = uniq[pos > 0 and pos or #uniq + pos + 1]
      if d then
        picked[#picked + 1] = d
      end
    end
    table.sort(picked)
    return first, picked
  end
  return first, uniq
end

---How many days each period of a rule holds, when that is the same for every period (no `BY` part narrows or widens
---it, and the day of the month exists in every month); else nil.
---@param rule table
---@param start integer
---@return integer|nil
local function per_period(rule, start)
  if rule.bymonth or rule.bymonthday or rule.bysetpos then
    return nil
  end
  if rule.freq == "WEEKLY" then
    return rule.byday and #rule.byday or 1
  end
  if rule.byday then
    return nil
  end
  local _, m, d = M.civil(start)
  if rule.freq == "MONTHLY" and d > 28 then
    return nil
  end
  if rule.freq == "YEARLY" and m == 2 and d == 29 then
    return nil
  end
  return 1
end

---The days from `lo` to `hi` a series falls on (the first occurrence counts as one even when the rule does not name
---its day). `past(day)` says whether an occurrence of that day is after the `UNTIL` of the rule. `budget.left` bounds
---the steps of the whole file, `M.MAX_SERIES_STEPS` those of this series.
---@param rule table
---@param start integer
---@param lo integer
---@param hi integer
---@param past fun(day: integer): boolean
---@param budget { left: integer }
---@return integer[] days
---@return boolean cut  # The steps ran out: days are missing.
local function series_days(rule, start, lo, hi, past, budget)
  local out = {}
  local count = rule.count
  if count == 0 then
    return out, false
  end
  -- a series has one occurrence a day at most: a count it cannot reach within the window is none
  if count and count > hi - start + 1 then
    count = nil
  end
  local seen = 0
  local function take(day)
    seen = seen + 1
    if day >= lo and day <= hi then
      out[#out + 1] = day
    end
  end
  take(start)
  -- it ended before the window began
  if rule["until"] and rule["until"].day + 1 < lo then
    return out, false
  end
  local k = 0
  -- the periods before the window need not be walked, unless their days must be counted and differ in number
  local per = count and per_period(rule, start) or nil
  if (not count or per) and lo > start then
    local longest = { DAILY = 1, WEEKLY = 7, MONTHLY = 31, YEARLY = 366 }
    k = math.max(0, math.floor((lo - start) / (longest[rule.freq] * rule.interval)) - 1)
    if per and k > 0 then
      local _, days = period(rule, start, 0)
      for _, d in ipairs(days) do
        if d > start then
          seen = seen + 1
        end
      end
      seen = seen + (k - 1) * per
    end
  end
  local left = M.MAX_SERIES_STEPS
  while not (count and seen >= count) do
    if left <= 0 or budget.left <= 0 then
      return out, true
    end
    local first, days = period(rule, start, k)
    local cost = math.max(1, #days)
    left, budget.left = left - cost, budget.left - cost
    if first > hi then
      break
    end
    for _, d in ipairs(days) do
      if d > start then
        if d > hi or past(d) or (count and seen >= count) then
          return out, false
        end
        take(d)
      end
    end
    k = k + 1
  end
  return out, false
end

-- ── the entries ─────────────────────────────────────────────────────────────

---Cut a text at `max` bytes, never inside a UTF-8 character.
---@param s string
---@param max integer
---@return string
local function cut(s, max)
  if #s <= max then
    return s
  end
  local j = max
  while j > 0 and s:byte(j + 1) and s:byte(j + 1) >= 0x80 and s:byte(j + 1) < 0xC0 do
    j = j - 1
  end
  return s:sub(1, j)
end

---The title of a `SUMMARY`: one line, no braces, at most the engine's length, not ending in a `#word`.
---@param s string
---@return string
local function title_of(s)
  local t = unescape(s):gsub("[%z\1-\31\127]", " "):gsub("{", "("):gsub("}", ")"):gsub("%s+", " ")
  t = vim.trim(t)
  t = vim.trim(cut(t, time_entries.MAX_TITLE - 2))
  local head, word = t:match("^(.-)(#[%w_.%-]+)$")
  if word and (head == "" or head:match("%s$")) then
    t = head .. "(" .. word .. ")"
  end
  return t
end

---`vim.fn.sha256` of Neovim 0.11 refuses a NUL byte (E976); `fsio.sha256` does not, but its sum of such a text is another.
---So only there: on 0.12 every key stays what it was.
---@param text string
---@return string
local function sha256(text)
  return vim.fn.has("nvim-0.12") == 1 and vim.fn.sha256(text) or fsio.sha256(text)
end

---The key of an event on a day: a hash of its UID, never the UID itself (a UID may hold an address).
---Hashed once per event: a UID may be as long as the file, and a series asks for every day.
---@param uid string|nil
---@param fallback string  # What names the event when it has no UID.
---@return string  # Without the day.
local function key_base(uid, fallback)
  local base = uid and vim.trim(unescape(uid)) or ""
  if base == "" then
    base = fallback
  end
  return "h-" .. sha256(base):sub(1, 24)
end

---`url` when it is an https address that may be given out: no user part, printable ASCII, at most `M.MAX_LINK` bytes;
---with `hosts` its host is one of them or a sub-domain of one.
---@param url string
---@param hosts? string[]
---@return string|nil
local function link_value(url, hosts)
  if #url > M.MAX_LINK or url:find("[^\33-\126]") or url:find('[<>"\\{}|^`]') then
    return nil
  end
  local authority = url:match("^[Hh][Tt][Tt][Pp][Ss]://([^/?#]*)")
  if not authority then
    return nil
  end
  -- a user part is no host name, so it is refused here too
  local host = authority:gsub(":%d+$", ""):lower()
  if not host:match("^[%w.%-]+$") then
    return nil
  end
  if not hosts then
    return url
  end
  for _, h in ipairs(hosts) do
    if host == h or host:sub(-#h - 1) == "." .. h then
      return url
    end
  end
  return nil
end

---The one link of an event: its `URL`, else the Teams property, else the first link of a known join service in its
---place or description. Nothing else of those two texts is read.
---@param props table<string, { value: string }>
---@return string|nil
local function link_of(props)
  for _, name in ipairs({ "URL", "X-MICROSOFT-SKYPETEAMSMEETINGURL" }) do
    local cl = props[name]
    local url = cl and link_value(vim.trim(unescape(cl.value)))
    if url then
      return url
    end
  end
  for _, name in ipairs({ "LOCATION", "DESCRIPTION" }) do
    local cl = props[name]
    if cl then
      for token in unescape(cl.value):gmatch("[Hh][Tt][Tt][Pp][Ss]://[^%s<>\"']+") do
        -- cut from the end: a pattern anchored there is tried at every character of a long run of marks
        local last = #token
        while last > 0 and token:find("^[.,;:!?%)%]]", last) do
          last = last - 1
        end
        local url = link_value(token:sub(1, last), M.LINK_HOSTS)
        if url then
          return url
        end
      end
    end
  end
  return nil
end

---`HH:MM` of minutes since midnight.
---@param m integer
---@return string
local function hm(m)
  return ("%02d:%02d"):format(math.floor(m / 60), m % 60)
end

---@class Tasks.IcsOpts
---@field tz? string      # The zone of the document (`Area/City`); else the calendar's or the first event's.
---@field type? string    # The type of every entry; else a category that is a type, else `note`.
---@field reason? string  # The reason of an `absence` (with `type = "absence"`).
---@field source? string  # `source` of the document, by default `ics`.
---@field from? string    # First day of the window (`YYYY-MM-DD`); only with `to`. A series is read in the window.
---@field to? string      # Last day of the window; at most `time_entries.MAX_DAYS` days from `from`.
---@field book? Tasks.TimeBook # The types of the vault (`time_types.load`); else the built-in ones.

---@class Tasks.IcsReport
---@field events integer     # Events read.
---@field entries integer    # Entries made of them.
---@field skipped integer    # Events left out (named in `messages`).
---@field messages string[]  # What was left out or read only in part, by the number of the event.

---Read an iCalendar text into a `time-blocks/1` document.
---@param text string
---@param opts? Tasks.IcsOpts
---@return table|nil doc
---@return Tasks.IcsReport|string report_or_err
function M.to_blocks(text, opts)
  opts = opts or {}
  if type(text) ~= "string" then
    return nil, "the calendar must be a text"
  end
  local source = opts.source or M.DEFAULT_SOURCE
  if not time_entries.is_source(source) then
    return nil, "source holds letters, digits, _ . - only"
  end
  if opts.type ~= nil and not time_entries.is_type(opts.type, opts.book) then
    return nil,
      ("type must be one of %s"):format(table.concat((opts.book or time_entries.BOOK).types, ", "))
  end
  if opts.reason ~= nil then
    if opts.type ~= "absence" then
      return nil, "only an absence has a reason"
    end
    if not time_entries.is_reason(opts.reason) then
      return nil, ("reason must be one of %s"):format(table.concat(time_entries.REASONS, ", "))
    end
  end
  if opts.tz ~= nil and not meetings.is_tz(opts.tz) then
    return nil, "tz is no time zone (Area/City or UTC)"
  end
  local win_from, win_to
  if opts.from ~= nil or opts.to ~= nil then
    local function day_of(v)
      local y, mo, d = tostring(v):match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
      if not y then
        return nil
      end
      y, mo, d = tonumber(y), tonumber(mo), tonumber(d)
      if mo < 1 or mo > 12 or d < 1 or d > month_days(y, mo) then
        return nil
      end
      return M.day_number(y, mo, d)
    end
    win_from, win_to = day_of(opts.from), day_of(opts.to)
    if not win_from or not win_to then
      return nil, "from and to must be days (YYYY-MM-DD), both or neither"
    end
    if win_from > win_to then
      return nil, "from is after to"
    end
    if win_to - win_from + 1 > time_entries.MAX_DAYS then
      return nil, ("a window holds %d days at most"):format(time_entries.MAX_DAYS)
    end
  end
  local lines = unfold(text)
  local found = false
  for _, l in ipairs(lines) do
    if not contacts_io.is_utf8(l) then
      return nil, "the calendar is no UTF-8 text"
    end
    if l:upper():match("^BEGIN:VCALENDAR%s*$") then
      found = true
    end
  end
  if not found then
    return nil, "the text is no iCalendar file (no BEGIN:VCALENDAR)"
  end
  local comp = components(lines)
  local zone = resolver(comp.zones)
  local report = { events = #comp.events, entries = 0, skipped = 0, messages = {} }
  local unsaid = 0
  local function say(fmt, ...)
    if #report.messages >= M.MAX_MESSAGES then
      unsaid = unsaid + 1
    else
      report.messages[#report.messages + 1] = fmt:format(...)
    end
  end
  if comp.too_many then
    say("more than %d events: the rest is not read", M.MAX_EVENTS)
  end

  -- the zone of the document
  local target = opts.tz
  if not target then
    local wr = comp.calendar["X-WR-TIMEZONE"]
    local name = wr and vim.trim(wr.value)
    if name and (M.ZONES[name] or meetings.is_tz(name)) then
      target = M.ZONES[name] and M.ZONES[name].iana or name
    end
  end
  if not target then
    for _, ev in ipairs(comp.events) do
      local cl = ev.props.DTSTART
      local name = cl and cl.params.TZID and cl.params.TZID:gsub("^/", "")
      if name and name ~= "" then
        if M.ZONES[name] then
          target = M.ZONES[name].iana
        elseif meetings.is_tz(name) and zone(name) then
          target = name
        end
        if target then
          break
        end
      end
    end
  end
  local target_obs
  if target then
    target_obs = zone(target)
  end

  -- the instant of a time, and whether it is floating (then it is the wall time itself)
  local function instant(t)
    local w = t.day * 86400 + t.secs
    if not t.utc and not t.tzid then
      return w, true
    end
    if t.utc then
      return w, false
    end
    local obs, why = zone(t.tzid)
    if not obs then
      local name = t.tzid:gsub("%c", ""):sub(1, 64)
      if why then
        return nil, false, ("the zone '%s' is not computed: %s"):format(name, why)
      end
      return nil, false, ("the zone '%s' is not known"):format(name)
    end
    return to_utc(obs, w), false
  end
  -- the wall time of an instant in the zone of the document
  local function wall_of(u, floating)
    if floating then
      return u
    end
    if not target_obs then
      if target then
        return nil, ("the zone of the document '%s' is not known"):format(target)
      end
      return nil, "a time in a zone, but the document has none (give tz)"
    end
    return u + offset_at(target_obs, u)
  end

  -- the wall time of the end of an occurrence that begins at the instant `u` (wall `a`). An end given as `DTEND` is
  -- the wall time of the instant `length` seconds later; a `DURATION` and a floating time are added to the wall time
  local function end_of(u, a, length, floating)
    if floating then
      return a + length
    end
    return (wall_of(u + length, false))
  end

  -- what an occurrence is known by: its day when day-long, else its instant
  local function mark(t)
    if t.date then
      return "d" .. t.day
    end
    local u = instant(t)
    return u and ("t" .. u) or nil
  end

  -- the occurrences other events of the same UID stand in for (`RECURRENCE-ID`), only asked for in a window
  local replaced = {}
  if win_from then
    for _, ev in ipairs(comp.events) do
      local rid = ev.props["RECURRENCE-ID"]
      local uid = ev.props.UID and ev.props.UID.value
      local t = rid and uid and read_time(rid)
      local m = t and mark(t)
      if m then
        replaced[uid] = replaced[uid] or {}
        replaced[uid][m] = true
      end
    end
  end

  -- the values of the lines of a list property (`EXDATE`, `RDATE`; a period gives its start)
  local function times_of(lines_of, start)
    local out = {}
    for _, cl in ipairs(lines_of) do
      for part in cl.value:gmatch("[^,]+") do
        local t = read_time({ params = cl.params, value = part:match("^[^/]*") })
        if t then
          -- a time without a zone is one of the zone of the start of its event
          if not t.date and not t.utc and not t.tzid then
            t.utc, t.tzid = start.utc, start.tzid
          end
          out[#out + 1] = t
        end
      end
    end
    return out
  end

  local budget = { left = M.MAX_STEPS }

  ---The starts of the occurrences of a series in the window, the first occurrence being `start`; `span` is how many
  ---days one occurrence reaches. Nil when the rule is one that is not computed.
  local function occurrences(ev, start, span)
    local p = ev.props
    local lo, hi = win_from - span - 2, win_to + 2
    local days, cut_short = { start.day }, false
    if p.RRULE then
      local rule = read_series(p.RRULE.value)
      if not rule then
        return nil
      end
      local lim = rule["until"]
      local function past(day)
        if not lim then
          return false
        end
        if start.date or lim.date then
          return day > lim.day
        end
        local t = { day = day, secs = start.secs, utc = start.utc, tzid = start.tzid }
        local u = day * 86400 + start.secs
        if lim.utc then
          u = instant(t)
        end
        return u ~= nil and u > lim.day * 86400 + lim.secs
      end
      days, cut_short = series_days(rule, start.day, lo, hi, past, budget)
    end
    local out, seen = {}, {}
    local uid = p.UID and p.UID.value
    local gone = not p["RECURRENCE-ID"] and uid and replaced[uid] or {}
    for _, t in ipairs(times_of(ev.exdates, start)) do
      local m = mark(t)
      if m then
        seen[m] = true
      end
    end
    local function add(t)
      local m = mark(t)
      if
        m
        and not seen[m]
        and not seen["d" .. t.day]
        and not gone[m]
        and not gone["d" .. t.day]
        and t.day >= lo
        and t.day <= hi
      then
        seen[m] = true
        out[#out + 1] = t
      end
    end
    for _, d in ipairs(days) do
      add({ date = start.date, day = d, secs = start.secs, utc = start.utc, tzid = start.tzid })
    end
    for _, t in ipairs(times_of(ev.rdates, start)) do
      if (t.date or false) == (start.date or false) then
        add(t)
      end
    end
    return out, cut_short
  end

  local entries, keys, timed, full = {}, {}, false, false
  for n, ev in ipairs(comp.events) do
    local p = ev.props
    local function skip(fmt, ...)
      report.skipped = report.skipped + 1
      say("event %d: " .. fmt, n, ...)
    end
    local status = p.STATUS and vim.trim(p.STATUS.value):upper()
    local start = p.DTSTART and read_time(p.DTSTART)
    if status == "CANCELLED" then
      skip("cancelled, left out")
    elseif not start then
      skip("no start (DTSTART) that can be read, left out")
    else
      local series = p.RRULE or p.RDATE
      if series and not win_from then
        say("event %d: repeats; only its first occurrence is read", n)
      end
      -- type, reason, tags from the categories
      local etype, reason = opts.type, opts.reason
      local tags, seen_tag, dropped = {}, {}, 0
      for _, raw in ipairs(ev.cats) do
        for _, c in ipairs(split_list(raw)) do
          c = vim.trim(c)
          local low = c:lower()
          if c == "" then -- luacheck: ignore 542
          elseif not opts.type and not etype and time_entries.is_type(low, opts.book) then
            etype = low
          elseif
            not opts.type
            and etype == "absence"
            and not reason
            and time_entries.is_reason(low)
          then
            reason = low
          else
            local tag = c:gsub("%s+", "-")
            if not time_entries.is_tag(tag) then
              dropped = dropped + 1
            elseif not seen_tag[tag:lower()] then
              if #tags < time_entries.MAX_TAGS then
                seen_tag[tag:lower()] = true
                tags[#tags + 1] = tag
              else
                dropped = dropped + 1
              end
            end
          end
        end
      end
      if dropped > 0 then
        say(
          "event %d: categories left out: %d (no tag of letters, digits, _ . -, or too many)",
          n,
          dropped
        )
      end
      etype = etype or M.DEFAULT_TYPE
      if etype ~= "absence" then
        reason = nil
      end
      local title = p.SUMMARY and title_of(p.SUMMARY.value) or ""
      local uid = p.UID and p.UID.value
      local fallback = (p.DTSTART.value or "") .. "|" .. (p.SUMMARY and p.SUMMARY.value or "")
      -- both of the event, not of the day: asked for once, however often it repeats
      local base, link, link_read = nil, nil, false

      -- how long one occurrence is: whole days when day-long, else seconds
      local problem, length, floating, by_end
      local stop = p.DTEND and read_time(p.DTEND)
      if p.DTEND and not stop then
        problem = "an end (DTEND) that cannot be read"
      end
      if not problem and start.date then
        -- day-long: the end is not included
        local last = start.day
        if stop then
          if not stop.date then
            problem = "a day-long start with a timed end"
          else
            last = stop.day - 1
          end
        elseif p.DURATION then
          local secs = M.duration(p.DURATION.value)
          if not secs then
            problem = "a duration that cannot be read"
          else
            last = start.day + math.max(1, math.ceil(secs / 86400)) - 1
          end
        end
        if not problem then
          length = math.max(last, start.day) - start.day + 1
          if length > M.MAX_SPAN_DAYS then
            problem = ("more than %d days"):format(M.MAX_SPAN_DAYS)
          end
        end
      elseif not problem then
        local from, is_floating, ferr = instant(start)
        floating = is_floating
        local to, a
        if not from then
          problem = ferr
        else
          a, problem = wall_of(from, floating)
        end
        if not problem and stop then
          if stop.date then
            problem = "a timed start with a day-long end"
          else
            local end_u, end_floating, terr = instant(stop)
            if not end_u then
              problem = terr
            else
              to, problem = wall_of(end_u, end_floating)
              -- the length is that of the instants; a floating end is taken as it stands
              if to then
                by_end = not (end_floating or floating)
                length = by_end and (end_u - from) or (to - a)
              end
            end
          end
        elseif not problem and p.DURATION then
          local secs = M.duration(p.DURATION.value)
          if not secs then
            problem = "a duration that cannot be read"
          else
            length = secs
          end
        elseif not problem then
          problem = "no end and no duration"
        end
        if not problem then
          local first = math.floor(a / 60)
          local last = math.floor(end_of(from, a, length, floating or not by_end) / 60)
          if last <= first then
            problem = "an end that is not after its start"
          elseif math.floor((last - 1) / 1440) - math.floor(first / 1440) + 1 > M.MAX_SPAN_DAYS then
            problem = ("more than %d days"):format(M.MAX_SPAN_DAYS)
          end
        end
      end

      if problem then
        skip("%s, left out", problem)
      else
        local starts = { start }
        if win_from then
          local span = start.date and length or math.ceil(length / 86400) + 1
          if series then
            local list, short = occurrences(ev, start, span)
            if list then
              starts = list
              if short then
                say(
                  "event %d: the series is too long to read all of it: some occurrences are missing",
                  n
                )
              end
            else
              say(
                "event %d: a repeat of a kind that is not computed; only its first occurrence is read",
                n
              )
            end
          elseif uid and replaced[uid] and not p["RECURRENCE-ID"] then
            -- a single event whose own start another one replaces
            local m = mark(start)
            if m and replaced[uid][m] then
              starts = {}
            end
          end
        end

        local made, wanted = 0, 0
        local stands_in = p["RECURRENCE-ID"] ~= nil
        for _, t in ipairs(starts) do
          local pieces = {}
          if t.date then
            for d = t.day, t.day + length - 1 do
              pieces[#pieces + 1] = { day = d, all_day = true }
            end
          else
            local u = instant(t)
            local a = u and wall_of(u, floating)
            if a then
              local first = math.floor(a / 60)
              local last = math.floor(end_of(u, a, length, floating or not by_end) / 60)
              for d = math.floor(first / 1440), math.floor((last - 1) / 1440) do
                local from_m = math.max(first, d * 1440) - d * 1440
                local to_m = math.min(last, (d + 1) * 1440) - d * 1440
                pieces[#pieces + 1] = {
                  day = d,
                  start = hm(from_m),
                  ["end"] = to_m == 1440 and "24:00" or hm(to_m),
                }
              end
            end
          end
          for _, piece in ipairs(pieces) do
            if not win_from or (piece.day >= win_from and piece.day <= win_to) then
              wanted = wanted + 1
              local date = iso(piece.day)
              base = base or key_base(uid, fallback)
              local key = base .. ":" .. date
              -- two occurrences on one day (a moved one onto the day of another) keep both
              if keys[key] and win_from and (series or stands_in) then
                local i = 2
                while keys[key .. ":" .. i] do
                  i = i + 1
                end
                key = key .. ":" .. i
              end
              if #entries >= time_entries.MAX_IMPORT then
                full = true
              elseif keys[key] then
                say("event %d: the day %s has an event of the same UID already, left out", n, date)
              else
                local raw = {
                  start = piece.start,
                  ["end"] = piece["end"],
                  all_day = piece.all_day or nil,
                  type = etype,
                  reason = reason,
                  title = title ~= "" and title or nil,
                  tags = #tags > 0 and tags or nil,
                  key = key,
                }
                local _, verr =
                  time_entries.validate(raw, { import = true, source = source, book = opts.book })
                if verr then
                  say("event %d: %s, left out", n, verr)
                else
                  keys[key] = true
                  raw.date = date
                  if not link_read then
                    link, link_read = link_of(p), true
                  end
                  raw.link = link
                  entries[#entries + 1] = raw
                  made = made + 1
                  timed = timed or (not t.date and (t.utc or t.tzid) ~= nil)
                end
              end
            end
          end
          if full then
            break
          end
        end
        if made == 0 and wanted > 0 then
          report.skipped = report.skipped + 1
        end
      end
    end
    if full then
      say("more than %d entries: the rest is left out", time_entries.MAX_IMPORT)
      break
    end
  end
  if unsaid > 0 then
    report.messages[#report.messages + 1] = ("%d more messages are not listed"):format(unsaid)
  end
  report.entries = #entries
  local doc = { schema = time_entries.SCHEMA, source = source, entries = entries }
  -- a zone only where a time was read in one: a file of day-long or floating events speaks for no zone
  if target and (timed or opts.tz) then
    local has_time = false
    for _, e in ipairs(entries) do
      has_time = has_time or e.start ~= nil
    end
    if has_time then
      doc.tz = target
    end
  end
  return doc, report
end

-- ── writing: calendar entries as an iCalendar file ──────────────────────────

---What a title is replaced by with `titles = "busy"`.
M.BUSY_TITLE = "Beschäftigt"

---The calendars an export can be, each a file of its own: the work time (what is written without a choice), the private
---study time, the meetings, the tasks with a date.
---@type string[]
M.EXPORTS = { "work", "study", "meetings", "tasks" }

---What tells the calendars apart: `product` is the end of the `PRODID` (a program that replaces a file of ours reads
---from it which calendar the file holds), `name` what another program lists the calendar as. The work time has no name:
---its text stays what subscribers have had from the beginning.
---@type table<string, { product: string, name?: string }>
M.EXPORT_HEADS = {
  work = { product = "time entries" },
  study = { product = "study time", name = "tasks: Lernzeit" },
  meetings = { product = "meetings", name = "tasks: Meetings" },
  tasks = { product = "tasks", name = "tasks: Aufgaben" },
}

---A `TEXT` value: backslash, semicolon, comma and line breaks escaped, other control characters taken as blanks.
---@param s string
---@return string
local function escape(s)
  -- a title that is no UTF-8 would make a file no program reads
  if not contacts_io.is_utf8(s) then
    s = s:gsub("[\128-\255]", "?")
  end
  return (
    s:gsub("\r\n?", "\n")
      :gsub("\194[\128-\159]", " ")
      :gsub("[%z\1-\9\11-\31\127]", " ")
      :gsub("\\", "\\\\")
      :gsub(";", "\\;")
      :gsub(",", "\\,")
      :gsub("\n", "\\n")
  )
end

---@param day integer  # day number
---@return string  # YYYYMMDD
local function basic_day(day)
  local y, m, d = M.civil(day)
  return ("%04d%02d%02d"):format(y, m, d)
end

---@param secs integer  # seconds since 1970
---@return string  # YYYYMMDDTHHMMSS
local function basic_time(secs)
  local day = math.floor(secs / 86400)
  local rest = secs - day * 86400
  return basic_day(day)
    .. ("T%02d%02d%02d"):format(math.floor(rest / 3600), math.floor(rest % 3600 / 60), rest % 60)
end

---@class Tasks.IcsWriteItem
---@field area string
---@field date string       # `YYYY-MM-DD`
---@field start? string     # `HH:MM`; absent for a day-long entry
---@field ["end"]? string   # `HH:MM` or `24:00`
---@field all_day? boolean
---@field type string
---@field reason? string
---@field title? string
---@field tags? string[]
---@field key? string
---@field tz? string        # The zone of the day.
---@field source? string
---@field end_date? string  # The day `end` is on, of a day-long entry its last day; absent: `date`.
---@field uid? string       # What the event is known by (an id); absent: made of the fields of a calendar entry.
---@field free? boolean     # The event takes no time: a calendar shows its owner as free.

---@class Tasks.IcsWriteOpts
---@field calendar? string       # One of `EXPORTS`, default `work`: the head, and a part of every UID.
---@field titles? "full"|"busy"  # Default `full`.
---@field tz? string             # The zone of the items that name none.
---@field salt? string           # Mixed into every UID, so that nobody can guess what an entry is from its UID.

---@class Tasks.IcsWriteReport
---@field events integer    # Events written.
---@field open integer      # Open entries (no end, or no beginning) left out.
---@field floating integer  # Timed events written without a zone (the zone of the day is not known to the engine).
---@field local_zone integer  # Timed events of no named zone, written as the wall time of this machine.

---Write entries as a `VCALENDAR`. Deterministic: the same entries give the same text (no clock is read). An open
---entry (no end, or no beginning) is left out. Times are written in UTC: from the zone of the entry, else `opts.tz`, else the wall time
---of this machine; a zone the engine cannot compute gives a floating time.
---@param items Tasks.IcsWriteItem[]
---@param opts? Tasks.IcsWriteOpts
---@return string text
---@return Tasks.IcsWriteReport report
function M.from_entries(items, opts)
  opts = opts or {}
  local busy = opts.titles == "busy"
  local calendar = opts.calendar or "work"
  local head = M.EXPORT_HEADS[calendar]
  -- no seed holds a line break, so two calendars never give the same UID; the work time keeps the UIDs it has always had
  local space = calendar == "work" and "" or (calendar .. "\n")
  local zone = resolver({})
  local report = { events = 0, open = 0, floating = 0, local_zone = 0 }
  local lines = {
    "BEGIN:VCALENDAR",
    "VERSION:2.0",
    "PRODID:-//tasks.nvim//" .. head.product .. "//EN",
    "CALSCALE:GREGORIAN",
    "METHOD:PUBLISH",
  }
  if head.name then
    lines[#lines + 1] = "X-WR-CALNAME:" .. escape(head.name)
  end
  local function number_of(date)
    local y, mo, d = date:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
    return y and M.day_number(tonumber(y), tonumber(mo), tonumber(d))
  end
  local used = {}
  for _, e in ipairs(items) do
    local day = number_of(e.date)
    local last = e.end_date and number_of(e.end_date) or day
    if not day then -- luacheck: ignore 542
    elseif not e.all_day and not (e.start and e["end"]) then
      report.open = report.open + 1
    else
      -- the key of the entry, else its beginning and type: never its title, so a renamed entry stays the same event
      -- and `busy` gives nothing away
      local seed = e.uid
        or table.concat({
          e.area,
          e.date,
          e.key or (e.all_day and ("all-day|" .. e.type) or (e.start .. "|" .. e.type)),
          e.source or "",
        }, "|")
      used[seed] = (used[seed] or 0) + 1
      local uid = vim.fn.sha256((opts.salt or "") .. "\n" .. space .. seed):sub(1, 32)
      if used[seed] > 1 then
        uid = uid .. "-" .. used[seed]
      end
      lines[#lines + 1] = "BEGIN:VEVENT"
      lines[#lines + 1] = "UID:" .. uid .. "@tasks.nvim"
      -- RFC 5545 wants a stamp; that of the day keeps the text the same from call to call
      lines[#lines + 1] = "DTSTAMP:" .. basic_day(day) .. "T000000Z"
      if e.all_day then
        lines[#lines + 1] = "DTSTART;VALUE=DATE:" .. basic_day(day)
        lines[#lines + 1] = "DTEND;VALUE=DATE:" .. basic_day(last + 1)
      else
        local name = e.tz or opts.tz
        local obs = name and zone(name)
        if name and not obs then
          report.floating = report.floating + 1
        elseif not name then
          report.local_zone = report.local_zone + 1
        end
        local walls, instants = {}, {}
        for i, hhmm in ipairs({ e.start, e["end"] }) do
          local h, mi = hhmm:match("^(%d%d):(%d%d)$")
          h, mi = tonumber(h), tonumber(mi)
          local on = i == 2 and last or day
          walls[i] = on * 86400 + h * 3600 + mi * 60
          if obs then
            instants[i] = to_utc(obs, walls[i])
          elseif name then
            instants[i] = walls[i]
          else
            -- no zone named: the wall time of this machine, as the calendar shows it
            local cy, cm, cd = M.civil(on)
            local u = os.time({ year = cy, month = cm, day = cd, hour = h, min = mi, sec = 0 })
            local back = os.date("!*t", u)
            instants[i] = M.day_number(back.year, back.month, back.day) * 86400
              + back.hour * 3600
              + back.min * 60
          end
        end
        -- an entry in the hour the clock skips keeps its length, never ending before it begins
        if instants[2] <= instants[1] then
          instants[2] = instants[1] + math.max(60, walls[2] - walls[1])
        end
        local utc = (obs or not name) and "Z" or ""
        lines[#lines + 1] = "DTSTART:" .. basic_time(instants[1]) .. utc
        lines[#lines + 1] = "DTEND:" .. basic_time(instants[2]) .. utc
      end
      local title = e.title ~= "" and e.title or e.type
      lines[#lines + 1] = "SUMMARY:" .. escape(busy and M.BUSY_TITLE or title)
      if e.free then
        lines[#lines + 1] = "TRANSP:TRANSPARENT"
        -- the same for Outlook, which shows a day-long event by its own field
        lines[#lines + 1] = "X-MICROSOFT-CDO-BUSYSTATUS:FREE"
      end
      lines[#lines + 1] = "END:VEVENT"
      report.events = report.events + 1
    end
  end
  lines[#lines + 1] = "END:VCALENDAR"
  local out = {}
  for i, line in ipairs(lines) do
    out[i] = contacts_io.fold(line) .. "\r\n"
  end
  return table.concat(out), report
end

return M
