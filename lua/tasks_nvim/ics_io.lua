---@module 'tasks_nvim.ics_io'
---@brief Calendar entries in: an iCalendar file (RFC 5545, `VEVENT`) as a `time-blocks/1` document. Pure.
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
--- Not read in this version: a repeat (`RRULE`, `RDATE`) is named in `messages` and only its first occurrence is
--- read; an event that is `CANCELLED` is left out and named. No message names a title or a person: events are named by
--- their number in the file.

local contacts_io = require("tasks_nvim.contacts_io")
local meetings = require("tasks_nvim.meetings")
local time_entries = require("tasks_nvim.time_entries")

local M = {}

---Most events one file may hold; the rest is not read.
M.MAX_EVENTS = 5000

---Most days one event may cover (a longer one is left out and named).
M.MAX_SPAN_DAYS = 366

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
            event = { props = {}, cats = {} }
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
  if p.BYDAY then
    local nth, wd = p.BYDAY:match("^([%+%-]?%d*)(%u%u)$")
    if not wd or not WEEKDAYS[wd] then
      return nil
    end
    rule.wd = WEEKDAYS[wd]
    if nth ~= "" then
      rule.nth = tonumber(nth)
    elseif p.BYMONTHDAY then
      rule.monthdays = {}
      for md in p.BYMONTHDAY:gmatch("%-?%d+") do
        rule.monthdays[#rule.monthdays + 1] = tonumber(md)
      end
    else
      return nil
    end
  elseif p.BYMONTHDAY and p.BYMONTHDAY:match("^%d+$") then
    rule.monthday = tonumber(p.BYMONTHDAY)
  else
    return nil
  end
  return rule
end

---The observances of a `VTIMEZONE` of the file.
---@param list table[]
---@return table[]|nil
local function zone_of_file(list)
  local out = {}
  for _, o in ipairs(list) do
    local start = o.props.DTSTART and read_time(o.props.DTSTART)
    local from = read_offset(o.props.TZOFFSETFROM and o.props.TZOFFSETFROM.value)
    local to = read_offset(o.props.TZOFFSETTO and o.props.TZOFFSETTO.value)
    if start and from and to then
      local ob = { onset = { start.day, start.secs or 0 }, from = from, to = to }
      if o.props.RRULE then
        ob.rule = read_rule(o.props.RRULE.value)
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

---The offset of a zone at an instant (seconds since 1970 UTC).
---@param obs table[]
---@param t integer
---@return integer
local function offset_at(obs, t)
  local y = M.civil(math.floor(t / 86400))
  local best, best_off, earliest, earliest_off
  local function consider(day, secs, o)
    local u = day * 86400 + secs - o.from
    if u <= t and (not best or u > best) then
      best, best_off = u, o.to
    end
  end
  for _, o in ipairs(obs) do
    local first = o.onset[1] * 86400 + o.onset[2] - o.from
    if not earliest or first < earliest then
      earliest, earliest_off = first, o.from
    end
    consider(o.onset[1], o.onset[2], o)
    if o.rule then
      for yy = y - 1, y do
        local dn = rule_day(o.rule, yy)
        if dn and dn >= o.onset[1] and (not o.rule["until"] or dn <= o.rule["until"]) then
          consider(dn, o.onset[2], o)
        end
      end
    end
    for _, rd in ipairs(o.rdates or {}) do
      consider(rd[1], rd[2], o)
    end
  end
  return best_off or earliest_off or 0
end

---A resolver of zone names: the zones of the file first, then `ZONES`.
---@param file_zones table<string, table[]>
---@return fun(name: string): table[]|nil
local function resolver(file_zones)
  local cache = {}
  return function(name)
    if cache[name] == nil then
      local obs = file_zones[name] and zone_of_file(file_zones[name])
      if not obs and M.ZONES[name] then
        local z = M.ZONES[name]
        obs = z.make(z.off)
      end
      cache[name] = obs or false
    end
    return cache[name] or nil
  end
end

---The instant of a wall time of a zone.
---@param obs table[]
---@param wall integer  # seconds since 1970 as if the wall time were UTC
---@return integer
local function to_utc(obs, wall)
  local u = wall - offset_at(obs, wall)
  return wall - offset_at(obs, u)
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

---The key of an event on a day: its UID when the key allows it (an `@` read as `/`), else a hash of it.
---@param uid string|nil
---@param fallback string  # What names the event when it has no UID.
---@param date string
---@return string
local function key_of(uid, fallback, date)
  local base = uid and vim.trim(unescape(uid)) or ""
  if base == "" then
    base = "h-" .. vim.fn.sha256(fallback):sub(1, 24)
  else
    local clean = base:gsub("@", "/")
    if #clean + 1 + #date <= time_entries.MAX_KEY and clean:match("^[%w_.:/%-]+$") then
      base = clean
    else
      base = "h-" .. vim.fn.sha256(base):sub(1, 24)
    end
  end
  return base .. ":" .. date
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
  if not contacts_io.is_utf8(text) then
    return nil, "the calendar is no UTF-8 text"
  end
  local source = opts.source or M.DEFAULT_SOURCE
  if not time_entries.is_source(source) then
    return nil, "source holds letters, digits, _ . - only"
  end
  if opts.type ~= nil and not time_entries.is_type(opts.type) then
    return nil, ("type must be one of %s"):format(table.concat(time_entries.TYPES, ", "))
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
  local lines = unfold(text)
  local found = false
  for _, l in ipairs(lines) do
    if l:upper():match("^BEGIN:VCALENDAR%s*$") then
      found = true
      break
    end
  end
  if not found then
    return nil, "the text is no iCalendar file (no BEGIN:VCALENDAR)"
  end
  local comp = components(lines)
  local zone = resolver(comp.zones)
  local report = { events = #comp.events, entries = 0, skipped = 0, messages = {} }
  local function say(fmt, ...)
    report.messages[#report.messages + 1] = fmt:format(...)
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

  local entries, keys, timed = {}, {}, false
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
      if p.RRULE or p.RDATE then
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
          elseif not opts.type and not etype and time_entries.is_type(low) then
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
      local pieces, problem = {}, nil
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
          last = math.max(last, start.day)
          if last - start.day + 1 > M.MAX_SPAN_DAYS then
            problem = ("more than %d days"):format(M.MAX_SPAN_DAYS)
          else
            for d = start.day, last do
              pieces[#pieces + 1] = { date = iso(d), all_day = true }
            end
          end
        end
      elseif not problem then
        -- the wall time of a time in the zone of the document
        local function wall(t)
          local w = t.day * 86400 + t.secs
          if not t.utc and not t.tzid then
            return w
          end
          local obs = t.tzid and zone(t.tzid)
          if t.tzid and not obs then
            return nil, ("the zone '%s' is not known"):format(t.tzid:gsub("%c", ""):sub(1, 64))
          end
          if not target_obs then
            if target then
              return nil, ("the zone of the document '%s' is not known"):format(target)
            end
            return nil, "a time in a zone, but the document has none (give tz)"
          end
          local u = t.utc and w or to_utc(obs, w)
          return u + offset_at(target_obs, u)
        end
        local from, ferr = wall(start)
        local to
        if not from then
          problem = ferr
        elseif stop then
          if stop.date then
            problem = "a timed start with a day-long end"
          else
            local terr
            to, terr = wall(stop)
            problem = terr
          end
        elseif p.DURATION then
          local secs = M.duration(p.DURATION.value)
          if not secs then
            problem = "a duration that cannot be read"
          else
            to = from + secs
          end
        else
          problem = "no end and no duration"
        end
        if not problem then
          local a, b = math.floor(from / 60), math.floor(to / 60)
          if b <= a then
            problem = "an end that is not after its start"
          elseif math.floor((b - 1) / 1440) - math.floor(a / 1440) + 1 > M.MAX_SPAN_DAYS then
            problem = ("more than %d days"):format(M.MAX_SPAN_DAYS)
          else
            for d = math.floor(a / 1440), math.floor((b - 1) / 1440) do
              local s, e = math.max(a, d * 1440) - d * 1440, math.min(b, (d + 1) * 1440) - d * 1440
              pieces[#pieces + 1] =
                { date = iso(d), start = hm(s), ["end"] = e == 1440 and "24:00" or hm(e) }
            end
            timed = timed or (start.utc or start.tzid) ~= nil
          end
        end
      end
      if problem then
        skip("%s, left out", problem)
      else
        local made = 0
        for _, piece in ipairs(pieces) do
          local key = key_of(uid, fallback, piece.date)
          if keys[key] then
            say(
              "event %d: the day %s has an event of the same UID already, left out",
              n,
              piece.date
            )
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
            local _, verr = time_entries.validate(raw, { import = true, source = source })
            if verr then
              say("event %d: %s, left out", n, verr)
            else
              keys[key] = true
              raw.date = piece.date
              entries[#entries + 1] = raw
              made = made + 1
            end
          end
        end
        if made == 0 then
          report.skipped = report.skipped + 1
        end
      end
    end
  end
  if #entries > time_entries.MAX_IMPORT then
    return nil, ("the calendar makes more than %d entries"):format(time_entries.MAX_IMPORT)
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

return M
