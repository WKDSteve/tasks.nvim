---@module 'tasks_nvim.time_entries'
-- @scans-data: the folders it lists and the paths it names are task vaults, never the files of this plugin
---@brief Calendar entries that are no meetings: one file per day under `<area>/TIME/`, one list line per entry.
---@description
--- A calendar entry records what was or is (work on a case, a break, an absence), not an appointment: it has no
--- participants, no notices and no status. A meeting (`tasks_nvim.meetings`) is the appointment. The entries of a day
--- live in `<area>/TIME/<YYYY-MM-DD>.md`:
---
---     ---
---     date: 2026-12-01
---     tz: Europe/Vienna
---     updated: 2026-12-01
---     ---
---
---     - 09:00-10:15 work: Case 1571772 #sap-1571772 {source=casedesk key=pc1:2026-12-01:1 certainty=likely sum=3f2a9c1b04de}
---       a note, indented under its entry
---     - all-day absence/vacation: Holiday
---     - 12:00-12:30 break
---     - 13:00- work: Review, still running
---     - -18:00 work: Call, begun at some time before
---
--- A line is `- <time> <type>[/<reason>][: <title>] [#tag ...] [{key=value ...}]`: the time is `HH:MM-HH:MM` (the end
--- after the beginning, `24:00` as an end), `HH:MM-` (an open entry: begun, not yet ended), `-HH:MM` (an entry
--- with an open beginning: only its end is known) or `all-day`; the type one
--- of `M.TYPES` or of the vault's own (`<vault>/time-types.json`, `tasks_nvim.time_types`), the reason one of `M.REASONS`
--- (only for `absence`); a type word the engine does not know (a newer engine or a vault of its own wrote it) is read and written
--- back as it is, but counts nothing and cannot be set, only put back by an undo (`check`: `time-unknown-type`), and so is
--- an unknown attribute (`time-unknown-attr`); tags are the words with a `#` at the end of the title; the braces hold where an imported entry came
--- from (`source`, `key`, `certainty`) and the check sum of what it said when it came (`sum`). An entry whose text no
--- longer has that sum was changed by hand: an import leaves it as it is (`M.merge`). `path=<area>/<slug>` or
--- `path=<area>/<slug>#<key>` is the learning path, or the point of it, the time was spent on; whether it exists is a
--- finding of `check` (`time-path-dangling`), never of the reader, and a value of another form is an unknown attribute. Lines
--- indented under an entry are its note. Every other line (prose, headings) is kept as it is, above the list, when the file is written.
---
--- An open entry (`open = true`, no `end`) counts on its own day from its beginning up to now (`M.resolve_open`, the
--- wall time of the machine or the caller's), on any other day nothing: a day gone by that still holds one is a finding
--- of `check` (`time-open-past`). It is closed by giving it an end (`time_set`); an import never brings one.
---
--- An entry with an open beginning (`open_start = true`, an `end`, no `start`) has no known length: it counts no minute
--- on any day and covers nothing, its place in the day is its end (`M.known_time`). Every sum it is in says so
--- (`open_start`), a day gone by that still holds one is the same finding of `check`. It is closed by giving it a
--- `start`; an import never brings one either.
---
--- The id of a day is `<area>/<date>`, of an entry `<area>/<date>#<n>` (`n` its place in the file, from 1): an entry is
--- changed on the version of the file the caller read (`if_match`), so a place that moved is a conflict, never a wrong
--- entry.
---
--- There are two calendars of this form (`M.CALENDARS`): `work`, the files above, and `study`, private study time in
--- `<area>/STUDY/<YYYY-MM-DD>.md`. Study time is never work time: no reader mixes the two. Every read and write is about
--- `work` unless its caller names `study`, so the figures (`time_stats`), the iCalendar export and an import know
--- `TIME/` only, and in a study document no type counts as work time or lowers the target (`M.type_list`). The id of a
--- study day is `<area>/STUDY/<date>`: it names its calendar, so it can never address an entry of the work time.
---
--- Pure where it can be: `parse`, `render`, `entry_line`, `sum_of`, `validate`, `merge` take and give values; `area`,
--- `find_day`, `all` read the disk. Not its job: writing (`time_write`), the documents (`contract`), the rule check
--- (`check`).

local fm = require("lib.nvim.markdown.frontmatter")
local fsio = require("tasks_nvim.fsio")
local meetings = require("tasks_nvim.meetings")
local model = require("tasks_nvim.model")
local sync_guard = require("tasks_nvim.sync_guard")
local vault = require("tasks_nvim.vault")

local M = {}

---The schema of the exchange document (`time_import`, the files a source writes).
M.SCHEMA = "time-blocks/1"

---The types of an entry. A new type is one more word here (and in the documents' enum).
---@type string[]
M.TYPES = {
  "work",
  "meeting",
  "customer_call",
  "internal_call",
  "online_meeting",
  "training",
  "online_training",
  "administrative",
  "break",
  "lunch_break",
  "away",
  "absence",
  "pto",
  "vacation",
  "paid_absence",
  "unpaid",
  "travel",
  "note",
}

---The category of each type that has one: `work_time` (Arbeitszeit), `break` (breaks) and `absence` (absences). A type
---without a row (`away`, `travel`, `note`) is outside every category. A category groups the types for the sums; whether a
---type counts as work time or lowers the target of the day is the type's own flag (`WORK_TYPES`, `TARGET_TYPES`), because
---`break` (short, counts as work) and `lunch_break` (does not) share one category.
---@type table<string, string>
M.CATEGORY_OF = {
  work = "work_time",
  meeting = "work_time",
  customer_call = "work_time",
  internal_call = "work_time",
  online_meeting = "work_time",
  training = "work_time",
  online_training = "work_time",
  administrative = "work_time",
  ["break"] = "break",
  lunch_break = "break",
  absence = "absence",
  pto = "absence",
  vacation = "absence",
  paid_absence = "absence",
  unpaid = "absence",
}

---The categories, with their labels (`de`, `en`) for a reader to show.
---@type { name: string, label: { de: string, en: string } }[]
M.CATEGORIES = {
  { name = "work_time", label = { de = "Arbeitszeit", en = "Work time" } },
  { name = "break", label = { de = "Pausen", en = "Breaks" } },
  { name = "absence", label = { de = "Abwesenheit", en = "Absence" } },
}

---The types whose minutes count as work time (`time_stats` `work`, first/last of a day): the category `work_time` and
---the short `break`; the `lunch_break` does not count.
---@type table<string, boolean>
M.WORK_TYPES = {
  work = true,
  meeting = true,
  customer_call = true,
  internal_call = true,
  online_meeting = true,
  training = true,
  online_training = true,
  administrative = true,
  ["break"] = true,
}

---The types that lower the target (Soll) of their day: PTO, vacation and paid absence do, `unpaid` does not, and a
---plain `absence` keeps its old meaning (it does not; its `reason` is detail only).
---@type table<string, boolean>
M.TARGET_TYPES = { pto = true, vacation = true, paid_absence = true }

---The labels of the types (`de`, `en`), for a reader to show.
---@type table<string, { de: string, en: string }>
M.TYPE_LABELS = {
  work = { de = "Arbeitszeit", en = "Work" },
  meeting = { de = "Meeting", en = "Meeting" },
  customer_call = { de = "Remote-Kundencall", en = "Remote customer call" },
  internal_call = { de = "Interner Call", en = "Internal call" },
  online_meeting = { de = "Online-Meeting", en = "Online meeting" },
  training = { de = "Weiterbildung", en = "Training" },
  online_training = { de = "Online-Weiterbildung", en = "Online training" },
  administrative = { de = "Administratives", en = "Administrative" },
  ["break"] = { de = "Kurze Pause", en = "Short break" },
  lunch_break = { de = "Mittagspause", en = "Lunch break" },
  pto = { de = "PTO", en = "PTO" },
  vacation = { de = "Urlaub", en = "Vacation" },
  paid_absence = { de = "Bezahlte Abwesenheit", en = "Paid absence" },
  unpaid = { de = "Unbezahlt", en = "Unpaid" },
  away = { de = "Weg", en = "Away" },
  absence = { de = "Abwesenheit", en = "Absence" },
  travel = { de = "Reise", en = "Travel" },
  note = { de = "Notiz", en = "Note" },
}

---The calendars: `work` (`<area>/TIME/`, the default everywhere) and `study` (`<area>/STUDY/`, private study time).
---@type string[]
M.CALENDARS = { "work", "study" }

---@param s any
---@return boolean
function M.is_calendar(s)
  return s == "work" or s == "study"
end

---The folder of a calendar in an area.
---@param root string
---@param area string
---@param calendar? string  # `work` (default) or `study`
---@return string
function M.dir(root, area, calendar)
  if calendar == "study" then
    return vault.study_dir(root, area)
  end
  return vault.time_dir(root, area)
end

---The id of a day: `<area>/<date>`, of study time `<area>/STUDY/<date>`.
---@param area string
---@param date string
---@param calendar? string
---@return string
function M.day_id(area, date, calendar)
  return area .. (calendar == "study" and "/STUDY/" or "/") .. date
end

---The category of a type, or nil.
---@param type_ any
---@param book? Tasks.TimeBook
---@return string|nil
function M.category(type_, book)
  return type(type_) == "string" and (book or M.BOOK).category_of[type_] or nil
end

---Whether the minutes of a type count as work time.
---@param type_ any
---@param book? Tasks.TimeBook
---@return boolean
function M.counts_as_work(type_, book)
  return type(type_) == "string" and (book or M.BOOK).work[type_] == true
end

---The key under which minutes of a type are counted once: the types that count as work time share one, every other type
---shares with its category, a type outside every category stands alone.
---@param type_ string
---@param book? Tasks.TimeBook
---@return string
function M.overlap_group(type_, book)
  book = book or M.BOOK
  if book.work[type_] then
    return "work_time"
  end
  return book.category_of[type_] or type_
end

---The types with their category, flags and labels, in the order of the book (the `time_types` of the contract): the
---built-in ones, then those of the vault (`custom`). In the calendar `study` no type counts as work time or lowers the
---target.
---@param calendar? string
---@param book? Tasks.TimeBook
---@return { name: string, category?: string, counts_as_work: boolean, reduces_target: boolean, label: { de: string, en: string }, custom?: true, mark?: string, hidden?: true }[]
function M.type_list(calendar, book)
  book = book or M.BOOK
  local out, work = {}, calendar ~= "study"
  for _, t in ipairs(book.types) do
    out[#out + 1] = {
      name = t,
      category = book.category_of[t],
      counts_as_work = work and book.work[t] == true,
      reduces_target = work and book.target[t] == true,
      label = book.labels[t],
      custom = book.own[t],
      mark = book.marks[t],
      hidden = book.hidden[t],
    }
  end
  return out
end

---The reasons of an `absence`.
---@type string[]
M.REASONS = { "vacation", "sick", "holiday", "comp_time" }

---How sure a source is of an entry.
---@type string[]
M.CERTAINTIES = { "measured", "likely", "manual" }

---The kinds of case an entry can name (`case_kind`): a SAP case or a Customer Support case. A free-form engine field;
---how a vault maps it to its own cases is the vault's affair.
---@type string[]
M.CASE_KINDS = { "sap", "cs" }

---The flow markers of a case entry (`case_flow`): a handover, or Follow the Sun.
---@type string[]
M.CASE_FLOWS = { "handover", "fts" }

---The word of a day-long entry.
M.ALL_DAY = "all-day"

---The longest type word a day file may hold.
M.MAX_TYPE = 40

---Limits of a field, in characters (bytes for the note).
M.MAX_TITLE = 300
M.MAX_NOTE = 2000
M.MAX_TAGS = 20
M.MAX_TAG = 60
M.MAX_KEY = 120
M.MAX_SOURCE = 40
M.MAX_PATH = 300
M.MAX_PROJECT = 60

---Most entries of one day, and of one import.
M.MAX_DAY = 500
M.MAX_IMPORT = 5000

---Most days one import or one read covers.
M.MAX_DAYS = 400

---Most entries one read lists (`tasks.time_entries`, then `truncated`); the sums count them all.
M.MAX_ITEMS = 5000

local TYPE_SET, REASON_SET, CERTAINTY_SET = {}, {}, {}
for _, t in ipairs(M.TYPES) do
  TYPE_SET[t] = true
end
for _, r in ipairs(M.REASONS) do
  REASON_SET[r] = true
end
for _, c in ipairs(M.CERTAINTIES) do
  CERTAINTY_SET[c] = true
end

---@param s any
---@param book? Tasks.TimeBook
---@return boolean
function M.is_type(s, book)
  return type(s) == "string" and (book or M.BOOK).set[s] == true
end

---A word that can be the name of a type: the engine reads it in a day file also when it does not know it.
---@param s any
---@return boolean
function M.is_type_word(s)
  return type(s) == "string" and #s <= M.MAX_TYPE and s:match("^[a-z][a-z0-9_]*$") ~= nil
end

---@param s any
---@return boolean
function M.is_reason(s)
  return REASON_SET[s] == true
end

---@param s any
---@return boolean
function M.is_certainty(s)
  return CERTAINTY_SET[s] == true
end

---A tag word: letters, digits, `_`, `.`, `-`.
---@param s any
---@return boolean
function M.is_tag(s)
  return type(s) == "string" and #s >= 1 and #s <= M.MAX_TAG and s:match("^[%w_.%-]+$") ~= nil
end

---A source name: letters, digits, `_`, `.`, `-`.
---@param s any
---@return boolean
function M.is_source(s)
  return type(s) == "string" and #s >= 1 and #s <= M.MAX_SOURCE and s:match("^[%w_.%-]+$") ~= nil
end

---A key of a source: letters, digits and `_ . : / -`, no blank.
---@param s any
---@return boolean
function M.is_key(s)
  return type(s) == "string" and #s >= 1 and #s <= M.MAX_KEY and s:match("^[%w_.:/%-]+$") ~= nil
end

---A project claim/slug (`project`): letters, digits, `_`, `.`, `-`, no blank, so it reads back as one attribute word.
---@param s any
---@return boolean
function M.is_project(s)
  return type(s) == "string" and #s >= 1 and #s <= M.MAX_PROJECT and s:match("^[%w_.%-]+$") ~= nil
end

---A stable entry key (`aid`): 6..32 lowercase letters and digits, no blank. The engine assigns it the first time an
---asset is attached to an entry and never changes it, so attachments keep their binding when the entry moves (`#n`
---changes) or an import rewrites the line. It is not part of `sum_of`: it is engine metadata, not imported content.
---@param s any
---@return boolean
function M.is_aid(s)
  return type(s) == "string" and s:match("^[0-9a-z]+$") ~= nil and #s >= 6 and #s <= 32
end

---Make a fresh `aid`: 16 lowercase base36 characters from `math.random`. The caller seeds `math.randomseed` (the
---writer does, once) and may pass `rng` for a deterministic id in tests.
---@param rng? fun(n: integer): integer   # like `math.random`; default `math.random`
---@return string
function M.new_aid(rng)
  rng = rng or math.random
  local digits, out = "0123456789abcdefghijklmnopqrstuvwxyz", {}
  for i = 1, 16 do
    local k = rng(36)
    out[i] = digits:sub(k, k)
  end
  return table.concat(out)
end

---Whether `s` is one of `M.CASE_KINDS` (`sap` | `cs`).
---@param s any
---@return boolean
function M.is_case_kind(s)
  return type(s) == "string" and vim.tbl_contains(M.CASE_KINDS, s)
end

---Whether `s` is one of `M.CASE_FLOWS` (`handover` | `fts`).
---@param s any
---@return boolean
function M.is_case_flow(s)
  return type(s) == "string" and vim.tbl_contains(M.CASE_FLOWS, s)
end

---The learning path an entry names, `<area>/<slug>`, or one point of it, `<area>/<slug>#<key>` (the form only: whether it
---exists is a matter of `check`).
---@param s any
---@return boolean
function M.is_path_ref(s)
  if type(s) ~= "string" or #s > M.MAX_PATH then
    return false
  end
  if s:find("#", 1, true) and not model.parse_point(s) then
    return false
  end
  local area, slug = vault.parse_id((s:gsub("#.*$", "")))
  return area ~= nil and slug ~= nil
end

---Minutes since midnight of `HH:MM` (`24:00` is 1440 when `as_end`), or nil.
---@param s any
---@param as_end? boolean
---@return integer|nil
function M.minutes_of(s, as_end)
  if as_end and s == "24:00" then
    return 1440
  end
  if not model.is_time(s) then
    return nil
  end
  local h, m = s:match("^(%d%d):(%d%d)$")
  return tonumber(h) * 60 + tonumber(m)
end

---The time of an entry as `time add` and `time set` take it: `HH:MM-HH:MM`, `HH:MM-` (open), `-HH:MM` (open
---beginning) or `all-day`.
---@param time string
---@return table|nil fields  # nil: none of the four forms
function M.time_fields(time)
  if time == "all-day" then
    return { all_day = true }
  end
  local from = time:match("^([^-]+)%-$")
  if from then
    return { start = from, open = true }
  end
  local to = time:match("^%-([^-]+)$")
  if to then
    return { ["end"] = to, open_start = true }
  end
  local start, stop = time:match("^([^-]+)%-(.+)$")
  return start and { start = start, ["end"] = stop } or nil
end

-- What a line of the short form says for the two words of a pause; every other line is work.
local LOG_WORDS = {
  pause = "break",
  ["break"] = "break",
  mittag = "lunch_break",
  mittagspause = "lunch_break",
}
-- A last word that only says that something begins here.
local LOG_VERBS = { beginnen = true, beginn = true, start = true, starten = true }

---The short form of a log line: `[HH:MM] <title> [beginnen] [#tag ...]`, or `[HH:MM] Pause`.
---@param text any
---@return { at?: string, type?: string, title: string, tags: string[] }|nil
---@return string|nil err
function M.parse_log(text)
  if type(text) ~= "string" or text:find("%c") then
    return nil, "the line must be one line of text"
  end
  local words = vim.split(vim.trim(text), "%s+", { trimempty = true })
  local out = { tags = {} }
  local h, m = (words[1] or ""):match("^(%d%d?):(%d%d)$")
  if h then
    out.at = ("%02d:%s"):format(tonumber(h), m)
    if not model.is_time(out.at) then
      return nil, "the time of the line is not HH:MM"
    end
    table.remove(words, 1)
  end
  while words[#words] and words[#words]:match("^#[%w_.%-]+$") do
    table.insert(out.tags, 1, table.remove(words):sub(2))
  end
  if #words > 1 and LOG_VERBS[words[#words]:lower()] then
    table.remove(words)
  end
  if #words == 0 then
    return nil, "the line names nothing to begin"
  end
  local word = #words == 1 and LOG_WORDS[words[1]:lower()] or nil
  out.type = word
  out.title = word and "" or table.concat(words, " ")
  return out
end

---@class Tasks.TimeEntry
---@field n integer               # Place in the file, from 1.
---@field all_day boolean
---@field start? string           # `HH:MM`; absent for a day-long entry and one with an open beginning.
---@field ["end"]? string         # `HH:MM` or `24:00`; absent for a day-long or an open entry.
---@field open? boolean           # Begun and not yet ended (`HH:MM-`).
---@field open_start? boolean     # Ended, its beginning is not known (`-HH:MM`).
---@field live? boolean          # An open entry of today (`M.resolve_open`): its minutes grow with the clock.
---@field upto? string            # An open entry: where it ends for now (`M.resolve_open`), nil when it counts nothing.
---@field counted? integer        # Minutes that count after `M.apply_priority` (a hand-made entry covers an imported one).
---@field covered? boolean         # No minute counts (`M.apply_priority`).
---@field segments? { [1]: integer, [2]: integer }[] # The counting parts, in minutes since midnight.
---@field minutes integer         # Length; 0 for a day-long entry and an open beginning, up to now for an open one (`M.resolve_open`).
---@field type string
---@field reason? string
---@field title string
---@field tags string[]
---@field note string
---@field source? string
---@field key? string
---@field certainty? string
---@field sum? string             # The check sum the entry had when it was imported.
---@field aid? string             # The stable entry key for attachments (`M.is_aid`), engine-assigned, kept across edits and imports.
---@field path? string            # The learning path (`<area>/<slug>`) or point (`<area>/<slug>#<key>`) it was spent on.
---@field project? string         # The project/working area it belongs to (a claim/slug, `M.is_project`).
---@field case_kind? string       # The kind of case (`M.CASE_KINDS`: `sap` | `cs`).
---@field case_flow? string       # The flow marker of a case (`M.CASE_FLOWS`: `handover` | `fts`).
---@field edited boolean          # Imported and changed since (`sum` differs).
---@field extra? string[]         # Attributes the engine does not know (`key=value`), kept as they were.
---@field line integer            # Line of the file (1-based, counted from the start of the file).

---The check sum of what an entry says (time, type, reason, title, tags, note): 12 hex digits. Where it came from does
---not count, so an entry with the same text from another key has the same sum. A learning path, a project and the case
---fields count only when there are some: the sum of every entry without is what it was before entries could name one.
---@param e table
---@return string
function M.sum_of(e)
  local parts = {
    e.all_day and M.ALL_DAY or ((e.start or "") .. "-" .. (e["end"] or "")),
    e.type or "",
    e.reason or "",
    e.title or "",
    table.concat(e.tags or {}, ","),
    e.note or "",
  }
  if e.path then
    -- no note can hold this byte (`M.validate`), so no note reads like a path
    parts[#parts + 1] = "\31path=" .. e.path
  end
  -- project and the case fields count only when there are some, each with its own byte, so that the sum of an entry
  -- without them is what it was before entries could name one (an import's edit check stays stable)
  for _, field in ipairs({ "project", "case_kind", "case_flow" }) do
    if e[field] then
      parts[#parts + 1] = "\31" .. field .. "=" .. e[field]
    end
  end
  return fsio.sha256(table.concat(parts, "\n")):sub(1, 12)
end

---The list line (and the note lines below it) of an entry.
---@param e table
---@return string
function M.entry_line(e)
  local time = e.all_day and M.ALL_DAY or ((e.start or "") .. "-" .. (e["end"] or ""))
  local line = "- " .. time .. " " .. e.type .. (e.reason and ("/" .. e.reason) or "")
  if e.title and e.title ~= "" then
    line = line .. ": " .. e.title
  elseif #(e.tags or {}) > 0 then
    -- without the colon the tags would read as a part of the type
    line = line .. ":"
  end
  for _, tag in ipairs(e.tags or {}) do
    line = line .. " #" .. tag
  end
  local attrs = {}
  if e.aid then
    attrs[#attrs + 1] = "aid=" .. e.aid
  end
  if e.source then
    attrs[#attrs + 1] = "source=" .. e.source
  end
  if e.key then
    attrs[#attrs + 1] = "key=" .. e.key
  end
  if e.certainty then
    attrs[#attrs + 1] = "certainty=" .. e.certainty
  end
  if e.sum then
    attrs[#attrs + 1] = "sum=" .. e.sum
  end
  if e.path then
    attrs[#attrs + 1] = "path=" .. e.path
  end
  if e.project then
    attrs[#attrs + 1] = "project=" .. e.project
  end
  if e.case_kind then
    attrs[#attrs + 1] = "case_kind=" .. e.case_kind
  end
  if e.case_flow then
    attrs[#attrs + 1] = "case_flow=" .. e.case_flow
  end
  vim.list_extend(attrs, e.extra or {})
  if #attrs > 0 then
    line = line .. " {" .. table.concat(attrs, " ") .. "}"
  end
  if e.note and e.note ~= "" then
    for _, l in ipairs(vim.split(e.note, "\n", { plain = true })) do
      line = line .. "\n" .. (l == "" and "" or ("  " .. l))
    end
  end
  return line
end

local BAD_TIME = "the time is not HH:MM-HH:MM, HH:MM-, -HH:MM or all-day"

local KNOWN_ATTRS = {
  source = true,
  key = true,
  certainty = true,
  sum = true,
  aid = true,
  project = true,
  case_kind = true,
  case_flow = true,
}

---Read one list line (without its note). A line that is no entry gives nil and why.
---@param line string
---@return table|nil entry
---@return string|nil err
---@return string|nil code
function M.parse_line(line)
  local rest = line:match("^%- (.*)$")
  if not rest then
    return nil, "not a list line", "time-bad-line"
  end
  rest = vim.trim(rest)
  local e = { tags = {}, note = "", title = "" }
  -- the time
  local time, after = rest:match("^(%S+)%s+(.*)$")
  if not time then
    return nil, "expected '<time> <type>'", "time-bad-line"
  end
  if time == M.ALL_DAY then
    e.all_day = true
    e.minutes = 0
  elseif time:match("^%d%d:%d%d%-$") then
    local s = time:sub(1, 5)
    if not M.minutes_of(s) then
      return nil, BAD_TIME, "time-bad-time"
    end
    e.all_day, e.start, e.open, e.minutes = false, s, true, 0
  elseif time:match("^%-%d%d:%d%d$") then
    local en = time:sub(2)
    local to = M.minutes_of(en, true)
    if not to then
      return nil, BAD_TIME, "time-bad-time"
    end
    if to == 0 then
      return nil, "nothing of the day lies before the end 00:00", "time-bad-time"
    end
    e.all_day, e["end"], e.open_start, e.minutes = false, en, true, 0
  else
    local s, en = time:match("^(%d%d:%d%d)%-(%d%d:%d%d)$")
    local from, to = M.minutes_of(s), M.minutes_of(en, true)
    if not from or not to then
      return nil, BAD_TIME, "time-bad-time"
    end
    if to <= from then
      return nil, "the end is not after the beginning", "time-bad-time"
    end
    e.all_day, e.start, e["end"], e.minutes = false, s, en, to - from
  end
  -- the attributes at the end
  local body, attrs = after:match("^(.-)%s*{([^{}]*)}%s*$")
  if body then
    after = body
    for pair in attrs:gmatch("%S+") do
      local k, v = pair:match("^([%w_]+)=(%S+)$")
      if not k then
        return nil, "an attribute is not key=value", "time-bad-attr"
      end
      if k == "source" and M.is_source(v) then
        e.source = v
      elseif k == "aid" and M.is_aid(v) then
        e.aid = v
      elseif k == "key" and M.is_key(v) then
        e.key = v
      elseif k == "certainty" and M.is_certainty(v) then
        e.certainty = v
      elseif k == "sum" and v:match("^%x+$") then
        e.sum = v:lower()
      elseif k == "path" and not e.path and M.is_path_ref(v) then
        e.path = v
      elseif k == "project" and M.is_project(v) then
        e.project = v
      elseif k == "case_kind" and M.is_case_kind(v) then
        e.case_kind = v
      elseif k == "case_flow" and M.is_case_flow(v) then
        e.case_flow = v
      elseif not KNOWN_ATTRS[k] then
        e.extra = e.extra or {}
        e.extra[#e.extra + 1] = pair
      else
        return nil, ("the value of the attribute '%s' is not valid"):format(k), "time-bad-attr"
      end
    end
  elseif after:find("[{}]") then
    return nil, "braces only at the end, around the attributes", "time-bad-attr"
  end
  -- the type, then the title
  local kind, title = after:match("^([%w_]+[/%w_]*):%s*(.*)$")
  if not kind then
    kind, title = after:match("^([%w_]+[/%w_]*)%s*$"), ""
  end
  if not kind then
    -- tags right after the type (`work #a #b`): what the engine wrote for an entry without a title until 2026-12-22
    local word, rest_tags = after:match("^([%w_]+[/%w_]*)%s+(#.*)$")
    if word and not (" " .. rest_tags):gsub("%s+#[%w_.%-]+", ""):find("%S") then
      kind, title = word, rest_tags
    end
  end
  if not kind then
    return nil, "expected the type after the time", "time-bad-type"
  end
  local t, reason = kind:match("^([%w_]+)/([%w_]+)$")
  t = t or kind
  -- whether the word is a known type is for the readers (they have the book of the vault): here only its form
  if not M.is_type_word(t) then
    return nil,
      ("unknown type '%s' (%s)"):format(fsio.clean(t), table.concat(M.TYPES, ", ")),
      "time-bad-type"
  end
  if reason then
    if t ~= "absence" then
      return nil, "only an absence has a reason", "time-bad-type"
    end
    if not M.is_reason(reason) then
      return nil,
        ("unknown reason '%s' (%s)"):format(fsio.clean(reason), table.concat(M.REASONS, ", ")),
        "time-bad-type"
    end
  end
  e.type, e.reason = t, reason
  -- the tags: the #words at the end of the title
  local tags = {}
  while true do
    local head, tag = title:match("^(.-)%s*#([%w_.%-]+)$")
    if not head or (head ~= "" and not title:match("%s#[%w_.%-]+$")) then
      break
    end
    table.insert(tags, 1, tag)
    title = head
  end
  e.title, e.tags = vim.trim(title), tags
  if #e.title > M.MAX_TITLE then
    return nil, ("the title is longer than %d characters"):format(M.MAX_TITLE), "time-too-long"
  end
  if #tags > M.MAX_TAGS then
    return nil, ("more than %d tags"):format(M.MAX_TAGS), "time-too-long"
  end
  return e, nil, nil
end

---@class Tasks.TimeDay
---@field id string               # `<area>/<date>`, of study time `<area>/STUDY/<date>` (`M.day_id`)
---@field area string
---@field calendar? "study"       # Study time; absent for the work time.
---@field date string
---@field path string
---@field tz? string
---@field entries Tasks.TimeEntry[]
---@field meta? string[]          # Frontmatter lines that are not `date`, `tz` or `updated`, as they stand.
---@field prose string[]          # The lines that are no entry, in order (blank lines at both ends dropped).
---@field errors string[]
---@field error_codes string[]
---@field valid boolean
---@field etag? string
---@field updated? string

---Whether the blank line `i` is one inside a note: the next line with a text is indented under the entry.
---@param lines string[]
---@param i integer
---@return boolean
local function note_goes_on(lines, i)
  for j = i + 1, #lines do
    if lines[j]:find("%S") then
      return lines[j]:match("^  ") ~= nil
    end
  end
  return false
end

---The keys the engine writes into the frontmatter of a day file itself.
local OWN_META = { date = true, tz = true, updated = true }

---The frontmatter lines of a day file that are not the engine's (another key with the lines below it, a comment), as
---they stand: a write of the day keeps them.
---@param entries { raw: string, key?: string }[]  # of `lib.nvim.markdown.frontmatter.parse`
---@return string[]
function M.other_meta(entries)
  local out, own = {}, false
  for _, e in ipairs(entries or {}) do
    if e.key then
      own = OWN_META[e.key] == true
    end
    if not own then
      out[#out + 1] = e.raw
    end
  end
  return out
end

---Read the text of a day file. Always gives a day; a broken file carries `errors` (`valid = false`) with the line
---number in each message, and the entries that could be read.
---@param text string
---@param ctx { path: string, area: string, date: string, calendar?: string }
---@return Tasks.TimeDay
function M.parse(text, ctx)
  local errors, codes = {}, {}
  local function bad(code, msg)
    errors[#errors + 1] = msg
    codes[#codes + 1] = code
  end
  ---@type Tasks.TimeDay
  local day = {
    id = M.day_id(ctx.area, ctx.date, ctx.calendar),
    area = ctx.area,
    calendar = ctx.calendar == "study" and "study" or nil,
    date = ctx.date,
    path = fsio.norm(ctx.path),
    entries = {},
    prose = {},
    errors = errors,
    error_codes = codes,
    valid = false,
  }
  if not model.is_date(ctx.date) then
    bad("time-file-name", "the file name is not a day (YYYY-MM-DD.md)")
  end
  local parsed, perr = fm.parse(text)
  if not parsed then
    bad("frontmatter-missing", "frontmatter unreadable: " .. tostring(perr))
    return day
  end
  local offset = 0
  if parsed.has_block then
    day.meta = M.other_meta(parsed.entries)
    local meta = parsed.meta
    local date = model.field_text(meta.date, "date", bad)
    if date and date ~= ctx.date then
      bad(
        "time-date-mismatch",
        ("date is %s, the file name says %s"):format(fsio.clean(date), ctx.date)
      )
    end
    local tz = model.field_text(meta.tz, "tz", bad)
    if tz then
      if meetings.is_tz(tz) then
        day.tz = tz
      else
        bad("time-bad-tz", "tz is no time zone (Area/City or UTC): " .. fsio.clean(tz))
      end
    end
    local updated = model.field_text(meta.updated, "updated", bad)
    day.updated = model.is_date(updated) and updated or nil
    -- the line the body starts on: the lines of the text before it
    local head = text:sub(1, #text - #(parsed.body or ""))
    offset = select(2, head:gsub("\n", ""))
  end
  local lines = vim.split(fsio.lf(parsed.body or ""), "\n", { plain = true })
  local current
  for i, line in ipairs(lines) do
    local at = offset + i
    if line:match("^%- ") then
      local e, err, code = M.parse_line(line)
      if e then
        e.n = #day.entries + 1
        e.line = at
        day.entries[#day.entries + 1] = e
        current = e
      else
        bad(code or "time-bad-line", ("line %d: %s"):format(at, err))
        current = nil
        day.prose[#day.prose + 1] = line
      end
    elseif current and line:match("^  ") then
      current.note = current.note == "" and line:sub(3) or (current.note .. "\n" .. line:sub(3))
    elseif current and line == "" and note_goes_on(lines, i) then
      -- a blank line inside a note
      current.note = current.note .. "\n"
    else
      current = nil
      day.prose[#day.prose + 1] = line
    end
  end
  for _, e in ipairs(day.entries) do
    e.note = e.note:gsub("%s+$", ""):gsub("^\n+", "")
    e.edited = e.sum ~= nil and e.sum ~= M.sum_of(e)
  end
  if #day.entries > M.MAX_DAY then
    bad("time-too-many", ("more than %d entries in one day"):format(M.MAX_DAY))
  end
  -- prose: the blank lines at both ends do not count
  while day.prose[1] == "" do
    table.remove(day.prose, 1)
  end
  while day.prose[#day.prose] == "" do
    table.remove(day.prose)
  end
  day.valid = #errors == 0
  return day
end

---The time an entry stands at in its day: its beginning, or its end when the beginning is open; nil when day-long.
---@param e table
---@return string|nil
function M.known_time(e)
  return e.start or e["end"]
end

---The order of the entries in a file: day-long first, then by beginning (an open beginning: by the end), end, and the
---place they had.
---@param a Tasks.TimeEntry
---@param b Tasks.TimeEntry
---@return boolean
function M.less(a, b)
  if a.all_day ~= b.all_day then
    return a.all_day
  end
  local at, bt = M.known_time(a), M.known_time(b)
  if not a.all_day and at ~= bt then
    return at < bt
  end
  -- what ended at a time (its beginning is open) before what begins at it
  if (a.open_start or false) ~= (b.open_start or false) then
    return a.open_start == true
  end
  -- an open entry after a closed one of the same beginning
  if not a.all_day and a["end"] ~= b["end"] then
    if a["end"] == nil or b["end"] == nil then
      return b["end"] == nil
    end
    return M.minutes_of(a["end"], true) < M.minutes_of(b["end"], true)
  end
  return (a.n or 0) < (b.n or 0)
end

---The text of a day file: the frontmatter, the prose, then the entries in order (`M.less`).
---@param day { date: string, tz?: string, meta?: string[], prose?: string[], entries: table[] }
---@param today string
---@return string
function M.render(day, today)
  local list = vim.list_slice(day.entries, 1)
  table.sort(list, M.less)
  local out = { "---", "date: " .. day.date }
  if day.tz then
    out[#out + 1] = "tz: " .. day.tz
  end
  out[#out + 1] = "updated: " .. today
  vim.list_extend(out, day.meta or {})
  out[#out + 1] = "---"
  out[#out + 1] = ""
  if day.prose and #day.prose > 0 then
    vim.list_extend(out, day.prose)
    out[#out + 1] = ""
  end
  for _, e in ipairs(list) do
    out[#out + 1] = M.entry_line(e)
  end
  return table.concat(out, "\n") .. "\n"
end

-- ── the exchange document and the entries of a request ──────────────────────

---Take the attributes the engine does not know of an entry put back (`extra`, `key=value` each) into `e`. One that would
---read back as something else than an unknown attribute is refused.
---@param e table
---@param list any
---@return boolean|nil ok
---@return string|nil err
local function take_extra(e, list)
  if type(list) ~= "table" or not vim.islist(list) then
    return nil, "extra must be a list of key=value"
  end
  for _, pair in ipairs(list) do
    local k, v
    if type(pair) == "string" then
      k, v = pair:match("^([%w_]+)=(%S+)$")
    end
    if not k or v:find("[{}]") then
      return nil, "extra must be a list of key=value, without a blank or braces"
    end
    if KNOWN_ATTRS[k] or (k == "path" and not e.path and M.is_path_ref(v)) then
      return nil, ("extra holds what the engine does not know: %s has a field of its own"):format(k)
    end
  end
  e.extra = #list > 0 and vim.list_slice(list, 1) or nil
  return true
end

---Whether the lines of an entry read back as this one entry.
---@param e table
---@return boolean
local function reads_back(e)
  local day = M.parse(M.entry_line(e) .. "\n", { path = "", area = "", date = "2000-01-01" })
  local x = day.entries[1]
  return day.valid
    and #day.entries == 1
    and #day.prose == 0
    and x.title == e.title
    and x.note == e.note
    and M.entry_line(x) == M.entry_line(e)
end

---Check one entry of a request (`time_add`, `time_set` after the patch, an entry of `time-blocks/1`) and give it in
---the form the file holds. `opts.import` asks for a `key` (an import replaces by it). `opts.unknown_type` lets
---`unknown_type = true` through, with which `type` may be a word the engine does not know. `opts.restore` is an undo that
---puts a removed entry back (`time_write.fields_of`): it takes `unknown_type`, the field `extra`, and everything else the
---reader takes of a line written by hand and a new entry may not say (a long note or tag, a key without a source, braces
---in the title), as long as the entry reads back as it was given.
---@param raw table
---`opts.book` holds the types of the vault.
---@param opts? { import?: boolean, source?: string, unknown_type?: boolean, restore?: boolean, book?: Tasks.TimeBook }
---@return table|nil entry
---@return string|nil err
function M.validate(raw, opts)
  opts = opts or {}
  if type(raw) ~= "table" then
    return nil, "an entry must be an object"
  end
  -- a JSON null is a field not given
  local given = {}
  for k, v in pairs(raw) do
    if v ~= vim.NIL then
      given[k] = v
    end
  end
  raw = given
  local known = {
    date = true,
    start = true,
    ["end"] = true,
    all_day = true,
    type = true,
    reason = true,
    title = true,
    tags = true,
    note = true,
    source = true,
    key = true,
    certainty = true,
    sum = true,
    aid = true,
    path = true,
    project = true,
    case_kind = true,
    case_flow = true,
    open = true,
    open_start = true,
    unknown_type = opts.unknown_type or opts.restore,
    extra = opts.restore,
  }
  for k in pairs(raw) do
    if not known[k] then
      return nil, ("unknown field '%s'"):format(fsio.clean(tostring(k)))
    end
  end
  local e = { tags = {}, note = "", title = "" }
  if raw.open ~= nil and raw.open ~= true and raw.open ~= false then
    return nil, "open must be true or false"
  end
  if raw.open_start ~= nil and raw.open_start ~= true and raw.open_start ~= false then
    return nil, "open_start must be true or false"
  end
  if raw.open == true and raw.open_start == true then
    return nil, "an entry is open at one side only (open or open_start)"
  end
  if raw.all_day == true then
    if raw.start ~= nil or raw["end"] ~= nil or raw.open == true or raw.open_start == true then
      return nil, "a day-long entry has no start or end and is never open"
    end
    e.all_day, e.minutes = true, 0
  elseif raw.open == true then
    if opts.import then
      return nil, "an imported entry has an end (open is for an entry begun by hand)"
    end
    if raw.all_day ~= nil and raw.all_day ~= false then
      return nil, "all_day must be true or false"
    end
    if raw["end"] ~= nil then
      return nil, "an open entry has no end (give the end to close it)"
    end
    if not M.minutes_of(raw.start) then
      return nil, "start must be HH:MM"
    end
    e.all_day, e.start, e.open, e.minutes = false, raw.start, true, 0
  elseif raw.open_start == true then
    if opts.import then
      return nil, "an imported entry has a start (open_start is for an entry made by hand)"
    end
    if raw.all_day ~= nil and raw.all_day ~= false then
      return nil, "all_day must be true or false"
    end
    if raw.start ~= nil then
      return nil, "an entry with an open beginning has no start (give the start to close it)"
    end
    local to = M.minutes_of(raw["end"], true)
    if not to then
      return nil, "end must be HH:MM (also 24:00)"
    end
    if to == 0 then
      return nil, "nothing of the day lies before the end 00:00"
    end
    e.all_day, e["end"], e.open_start, e.minutes = false, raw["end"], true, 0
  else
    if raw.all_day ~= nil and raw.all_day ~= false then
      return nil, "all_day must be true or false"
    end
    local from, to = M.minutes_of(raw.start), M.minutes_of(raw["end"], true)
    if not from or not to then
      return nil, "start and end must be HH:MM (end also 24:00), or all_day true"
    end
    if to <= from then
      return nil, "the end is not after the start"
    end
    e.all_day, e.start, e["end"], e.minutes = false, raw.start, raw["end"], to - from
  end
  if raw.unknown_type ~= nil and raw.unknown_type ~= true then
    return nil, "unknown_type must be true"
  end
  if not M.is_type(raw.type, opts.book) and not (raw.unknown_type and M.is_type_word(raw.type)) then
    return nil, ("type must be one of %s"):format(table.concat((opts.book or M.BOOK).types, ", "))
  end
  e.type = raw.type
  if raw.reason ~= nil and raw.reason ~= vim.NIL then
    if raw.type ~= "absence" then
      return nil, "only an absence has a reason"
    end
    if not M.is_reason(raw.reason) then
      return nil, ("reason must be one of %s"):format(table.concat(M.REASONS, ", "))
    end
    e.reason = raw.reason
  end
  if raw.title ~= nil and raw.title ~= vim.NIL then
    if type(raw.title) ~= "string" then
      return nil, "title must be a text"
    end
    local t = vim.trim(raw.title)
    if t:find("[%c{}]") and not opts.restore then
      return nil, "title must be one line without a control character or braces"
    end
    if #t > M.MAX_TITLE then
      return nil, ("title is longer than %d characters"):format(M.MAX_TITLE)
    end
    -- a title that ends in #words would read back as tags
    if t:match("%s#[%w_.%-]+$") or t:match("^#[%w_.%-]+$") then
      return nil, "title must not end in a #word (give it in tags)"
    end
    e.title = t
  end
  if raw.tags ~= nil and raw.tags ~= vim.NIL then
    if type(raw.tags) ~= "table" then
      return nil, "tags must be a list"
    end
    if #raw.tags > M.MAX_TAGS then
      return nil, ("tags take %d entries at most"):format(M.MAX_TAGS)
    end
    for _, tag in ipairs(raw.tags) do
      local long = opts.restore and type(tag) == "string" and tag:match("^[%w_.%-]+$") ~= nil
      if not M.is_tag(tag) and not long then
        return nil, "a tag holds letters, digits, _ . - only"
      end
      e.tags[#e.tags + 1] = tag
    end
  end
  if raw.note ~= nil and raw.note ~= vim.NIL then
    if type(raw.note) ~= "string" then
      return nil, "note must be a text"
    end
    -- as the reader gives it: no blank lines at either end
    local note = fsio.lf(raw.note):gsub("%s+$", ""):gsub("^\n+", "")
    if note:find("[%z\1-\8\11-\31\127]") and not opts.restore then
      return nil, "note must not contain a control character"
    end
    if #note > M.MAX_NOTE and not opts.restore then
      return nil, ("note is longer than %d bytes"):format(M.MAX_NOTE)
    end
    e.note = note
  end
  local source = raw.source ~= vim.NIL and raw.source or nil
  source = source or opts.source
  if source ~= nil then
    if not M.is_source(source) then
      return nil, "source holds letters, digits, _ . - only"
    end
    e.source = source
  end
  if raw.key ~= nil and raw.key ~= vim.NIL then
    if not M.is_key(raw.key) then
      return nil, "key holds letters, digits and _ . : / - only"
    end
    e.key = raw.key
  end
  if raw.certainty ~= nil and raw.certainty ~= vim.NIL then
    if not M.is_certainty(raw.certainty) then
      return nil, ("certainty must be one of %s"):format(table.concat(M.CERTAINTIES, ", "))
    end
    e.certainty = raw.certainty
  end
  if raw.sum ~= nil and raw.sum ~= vim.NIL then
    if
      type(raw.sum) ~= "string"
      or not raw.sum:match("^%x+$")
      or (#raw.sum > 64 and not opts.restore)
    then
      return nil, "sum must be hex digits"
    end
    e.sum = raw.sum:lower()
  end
  if raw.aid ~= nil and raw.aid ~= vim.NIL then
    if not M.is_aid(raw.aid) then
      return nil, "aid holds 6 to 32 lowercase letters and digits"
    end
    e.aid = raw.aid
  end
  if raw.path ~= nil then
    if not M.is_path_ref(raw.path) then
      return nil, "path must be a learning path <area>/<slug>, or a point of it <area>/<slug>#<key>"
    end
    e.path = raw.path
  end
  if raw.project ~= nil and raw.project ~= vim.NIL then
    if not M.is_project(raw.project) then
      return nil, ("project holds letters, digits, _ . - only, at most %d"):format(M.MAX_PROJECT)
    end
    e.project = raw.project
  end
  if raw.case_kind ~= nil and raw.case_kind ~= vim.NIL then
    if not M.is_case_kind(raw.case_kind) then
      return nil, ("case_kind must be one of %s"):format(table.concat(M.CASE_KINDS, ", "))
    end
    e.case_kind = raw.case_kind
  end
  if raw.case_flow ~= nil and raw.case_flow ~= vim.NIL then
    if not M.is_case_flow(raw.case_flow) then
      return nil, ("case_flow must be one of %s"):format(table.concat(M.CASE_FLOWS, ", "))
    end
    e.case_flow = raw.case_flow
  end
  if raw.extra ~= nil then
    local fine, xerr = take_extra(e, raw.extra)
    if not fine then
      return nil, xerr
    end
  end
  if (e.key or e.certainty or e.sum) and not e.source and not opts.restore then
    return nil, "key, certainty and sum belong to an entry with a source"
  end
  if opts.import and not e.key then
    return nil, "an imported entry needs a key"
  end
  if opts.restore and not reads_back(e) then
    return nil, "the entry would not read back as it was given"
  end
  e.edited = e.sum ~= nil and e.sum ~= M.sum_of(e)
  return e, nil
end

---Give the open entries of `days` their minutes and where they end for now: on `today` from the beginning up to
---`now` (`HH:MM`, nothing while `now` is not past the beginning), on any other day nothing (a day gone by that holds
---one is a finding of `check`; a day to come has not begun). An open entry of `today` is `live`: its minutes grow
---with the clock, also while it has not begun. Changes the entries in place; a closed entry stays as it is, and so does
---one with an open beginning (its length is not known, whatever the clock says).
---@param days Tasks.TimeDay[]
---@param today string  `YYYY-MM-DD`
---@param now string    `HH:MM`
function M.resolve_open(days, today, now)
  local at = M.minutes_of(now)
  for _, day in ipairs(days) do
    for _, e in ipairs(day.entries) do
      if e.open then
        local from = M.minutes_of(e.start)
        e.live = day.date == today or nil
        if day.date == today and at and from and at > from then
          e.minutes, e.upto = at - from, now
        else
          e.minutes, e.upto = 0, nil
        end
      end
    end
  end
end

---The time of day of a number of minutes since midnight (`24:00` for the end of the day).
---@param n integer
---@return string
local function clock_of(n)
  return ("%02d:%02d"):format(math.floor(n / 60), n % 60)
end

---@class Tasks.TimeGap
---@field date string
---@field start string     # `HH:MM`, the end of what came before.
---@field end string       # `HH:MM`, the beginning of what comes next.
---@field minutes integer  # Its length, at least 1.

---The gaps of each date: the stretches between two timed entries that no entry covers, by date and beginning. The days
---of one date are taken together, whatever their area, and every type covers (a note too: something was written down
---for that time). Nothing before the first entry or after the last is a gap, and nothing after the beginning of an open
---entry: it has no end yet, so what follows it is not known. The same the other way round: nothing before the end of an
---entry with an open beginning is a gap.
---@param days Tasks.TimeDay[]
---@return Tasks.TimeGap[]
function M.gaps(days)
  local by_date, dates = {}, {}
  for _, day in ipairs(days) do
    for _, e in ipairs(day.entries) do
      if not e.all_day then
        if not by_date[day.date] then
          by_date[day.date] = {}
          dates[#dates + 1] = day.date
        end
        table.insert(by_date[day.date], e)
      end
    end
  end
  table.sort(dates)
  local out = {}
  for _, date in ipairs(dates) do
    local list = by_date[date]
    table.sort(list, M.less)
    local reach
    for _, e in ipairs(list) do
      if e.open_start then
        reach = math.max(reach or 0, M.minutes_of(e["end"], true) --[[@as integer]])
      end
    end
    for _, e in ipairs(list) do
      if not e.open_start then
        local from = M.minutes_of(e.start) --[[@as integer]]
        if reach and from > reach then
          out[#out + 1] =
            { date = date, start = clock_of(reach), ["end"] = e.start, minutes = from - reach }
        end
        if e.open then
          break
        end
        reach = math.max(reach or 0, M.minutes_of(e["end"], true) --[[@as integer]])
      end
    end
  end
  return out
end

---The types a hand-made entry covers and an imported one can be covered in (`apply_priority`).
---@type table<string, boolean>
M.COVER_TYPES = {
  work = true,
  meeting = true,
  customer_call = true,
  internal_call = true,
  online_meeting = true,
  training = true,
  online_training = true,
  administrative = true,
  ["break"] = true,
  lunch_break = true,
  away = true,
  travel = true,
}

---What is known of the types of a vault. The functions here and in `time_stats` that ask about a type take one; without
---it they know the built-in types only (`M.BOOK`). `time_types.load` makes the one of a vault. Never changed.
---@class Tasks.TimeBook
---@field types string[]                        # In their order: built-in, then the vault's own.
---@field set table<string, boolean>
---@field category_of table<string, string>
---@field work table<string, boolean>           # Counts as work time.
---@field target table<string, boolean>         # Lowers the target of the day.
---@field cover table<string, boolean>          # Covers and is covered (`apply_priority`).
---@field labels table<string, { de: string, en: string }>
---@field categories { name: string, label: { de: string, en: string }, counts_as?: string, custom?: true, colour?: integer, hidden?: true }[]
---@field marks table<string, string>
---@field own table<string, true>               # The types of the vault's file.
---@field hidden table<string, true>            # Not offered any more; everything else as before.

---The built-in types.
---@type Tasks.TimeBook
M.BOOK = {
  types = M.TYPES,
  set = TYPE_SET,
  category_of = M.CATEGORY_OF,
  work = M.WORK_TYPES,
  target = M.TARGET_TYPES,
  cover = M.COVER_TYPES,
  labels = M.TYPE_LABELS,
  categories = M.CATEGORIES,
  marks = {},
  own = {},
  hidden = {},
}

---The parts of `from`..`to` that no interval of `taken` (sorted, disjoint) holds.
---@param from integer
---@param to integer
---@param taken { [1]: integer, [2]: integer }[]
---@return { [1]: integer, [2]: integer }[]
local function minus(from, to, taken)
  local out, at = {}, from
  for _, t in ipairs(taken) do
    if t[2] > at and t[1] < to then
      if t[1] > at then
        out[#out + 1] = { at, t[1] }
      end
      at = math.max(at, t[2])
    end
  end
  if at < to then
    out[#out + 1] = { at, to }
  end
  return out
end

---Add `parts` to `taken` (kept sorted and merged).
---@param taken { [1]: integer, [2]: integer }[]
---@param parts { [1]: integer, [2]: integer }[]
local function take(taken, parts)
  for _, p in ipairs(parts) do
    taken[#taken + 1] = { p[1], p[2] }
  end
  table.sort(taken, function(a, b)
    return a[1] < b[1]
  end)
  local merged = {}
  for _, t in ipairs(taken) do
    local last = merged[#merged]
    if last and t[1] <= last[2] then
      last[2] = math.max(last[2], t[2])
    else
      merged[#merged + 1] = t
    end
  end
  for i = #taken, 1, -1 do
    taken[i] = nil
  end
  for i, t in ipairs(merged) do
    taken[i] = t
  end
end

---Decide which minutes of the timed entries count (after `resolve_open`). A hand-made entry (no `source`, or an imported
---one changed by hand, `edited`) has priority: an imported entry counts only where no hand-made entry of any of the
---types that cover (`M.COVER_TYPES`, `book.cover`) is, and no minute of a type counts twice (also not between two sources). The
---days of one date are taken together, whatever their area. Sets on each timed entry `counted` (the minutes that
---count), `segments` (the parts of the day, in minutes since midnight, that count) and `covered` (true when none of
---its minutes count although it has some). A `note`, an `absence` and a day-long entry count as they are; an entry with
---an open beginning counts nothing and covers nothing (it gets no `segments`). Nothing is
---written to a file; idempotent.
---@param days Tasks.TimeDay[]
---@param book? Tasks.TimeBook
function M.apply_priority(days, book)
  book = book or M.BOOK
  local by_date = {}
  for _, day in ipairs(days) do
    by_date[day.date] = by_date[day.date] or {}
    local list = by_date[day.date]
    list[#list + 1] = day
  end
  for _, group in pairs(by_date) do
    local items = {}
    for _, day in ipairs(group) do
      for _, e in ipairs(day.entries) do
        local from = not e.all_day and M.minutes_of(e.start) or nil
        local to = from and M.minutes_of(e.open and e.upto or e["end"], true) or from
        if from then
          e.segments = { { from, to } }
          e.covered = nil
          e.counted = e.minutes
          if book.cover[e.type] and to > from then
            items[#items + 1] =
              { e = e, from = from, to = to, hand = e.source == nil or e.edited == true, day = day }
          end
        else
          e.counted = e.minutes
        end
      end
    end
    table.sort(items, function(a, b)
      if a.hand ~= b.hand then
        return a.hand
      end
      if a.from ~= b.from then
        return a.from < b.from
      end
      if a.day.area ~= b.day.area then
        return a.day.area < b.day.area
      end
      return a.e.n < b.e.n
    end)
    local hand_cover, same_type = {}, {}
    for _, it in ipairs(items) do
      -- the types of one category share their minutes: a call inside a `work` line counts once, as work time
      local cat = M.overlap_group(it.e.type, book)
      local taken = same_type[cat] or {}
      same_type[cat] = taken
      local parts = minus(it.from, it.to, taken)
      if not it.hand then
        local rest = {}
        for _, p in ipairs(parts) do
          vim.list_extend(rest, minus(p[1], p[2], hand_cover))
        end
        parts = rest
      end
      local n = 0
      for _, p in ipairs(parts) do
        n = n + p[2] - p[1]
      end
      it.e.segments, it.e.counted = parts, n
      it.e.covered = (n == 0) or nil
      take(taken, parts)
      if it.hand then
        take(hand_cover, { { it.from, it.to } })
      end
    end
  end
end

---Check a `time-blocks/1` document and sort its entries by day. `days` are the days it covers: its `days` list, else
---the days of its entries.
---@param doc any
---@param book? Tasks.TimeBook
---@return { source: string, tz?: string, days: string[], by_day: table<string, table[]> }|nil
---@return string|nil err
function M.read_doc(doc, book)
  if type(doc) ~= "table" then
    return nil, "the document must be an object"
  end
  local given = {}
  for k, v in pairs(doc) do
    if v ~= vim.NIL then
      given[k] = v
    end
  end
  doc = given
  if doc.schema ~= M.SCHEMA then
    return nil, ("schema must be %s"):format(M.SCHEMA)
  end
  for k in pairs(doc) do
    if not ({ schema = true, source = true, tz = true, days = true, entries = true })[k] then
      return nil, ("unknown field '%s' of the document"):format(fsio.clean(tostring(k)))
    end
  end
  if not M.is_source(doc.source) then
    return nil, "source must name where the entries come from (letters, digits, _ . -)"
  end
  if doc.tz ~= nil and not meetings.is_tz(doc.tz) then
    return nil, "tz is no time zone (Area/City or UTC)"
  end
  if type(doc.entries) ~= "table" then
    return nil, "entries must be a list"
  end
  if #doc.entries > M.MAX_IMPORT then
    return nil, ("entries take %d at most"):format(M.MAX_IMPORT)
  end
  local by_day, days, seen = {}, {}, {}
  local function add_day(d)
    if not seen[d] then
      seen[d] = true
      days[#days + 1] = d
      by_day[d] = by_day[d] or {}
    end
  end
  if doc.days ~= nil then
    if type(doc.days) ~= "table" then
      return nil, "days must be a list of days"
    end
    for _, d in ipairs(doc.days) do
      if not model.is_date(d) then
        return nil, "days must be YYYY-MM-DD"
      end
      add_day(d)
    end
  end
  local keys = {}
  for i, raw in ipairs(doc.entries) do
    if type(raw) ~= "table" or not model.is_date(raw.date) then
      return nil, ("entries[%d]: date must be YYYY-MM-DD"):format(i)
    end
    local copy = vim.deepcopy(raw)
    copy.date = nil
    if copy.source ~= nil and copy.source ~= doc.source then
      return nil, ("entries[%d]: source is not the source of the document"):format(i)
    end
    copy.sum = nil
    -- the link of a read calendar (`time_read_ics`) is shown, never kept in a day file
    copy.link = nil
    local e, err = M.validate(copy, { import = true, source = doc.source, book = book })
    if not e then
      return nil, ("entries[%d]: %s"):format(i, err)
    end
    if keys[e.key] then
      return nil, ("entries[%d]: the key is given twice"):format(i)
    end
    keys[e.key] = true
    e.sum = M.sum_of(e)
    e.edited = false
    if doc.days ~= nil and not seen[raw.date] then
      return nil, ("entries[%d]: the day is not in days"):format(i)
    end
    add_day(raw.date)
    table.insert(by_day[raw.date], e)
  end
  if #days > M.MAX_DAYS then
    return nil, ("an import covers %d days at most"):format(M.MAX_DAYS)
  end
  table.sort(days)
  return { source = doc.source, tz = doc.tz, days = days, by_day = by_day }, nil
end

---@class Tasks.TimeMerge
---@field entries table[]         # The entries of the day afterwards.
---@field added integer
---@field replaced integer
---@field removed integer
---@field unchanged integer
---@field kept integer            # Changed by hand: left as they were.
---@field conflicts { key: string, why: "edited"|"edited_gone" }[]

---What an import of `incoming` (all from `source`) makes of the entries of a day. An entry of another source, or of
---none, is never touched. An entry of the source is replaced by the incoming entry of its key, or removed when the
---import has none for its key, unless it was changed by hand (`edited`): then it stays, and the import names it.
---@param existing Tasks.TimeEntry[]
---@param incoming table[]
---@param source string
---@return Tasks.TimeMerge
function M.merge(existing, incoming, source)
  local res =
    { entries = {}, added = 0, replaced = 0, removed = 0, unchanged = 0, kept = 0, conflicts = {} }
  local by_key = {}
  for _, e in ipairs(incoming) do
    by_key[e.key] = e
  end
  local used = {}
  for _, old in ipairs(existing) do
    if old.source ~= source or not old.key then
      res.entries[#res.entries + 1] = old
    else
      local new = by_key[old.key]
      if old.edited then
        res.entries[#res.entries + 1] = old
        res.kept = res.kept + 1
        res.conflicts[#res.conflicts + 1] =
          { key = old.key, why = new and "edited" or "edited_gone" }
        if new then
          used[old.key] = true
        end
      elseif new then
        used[old.key] = true
        local same = old.sum == new.sum and old.certainty == new.certainty
        if same then
          res.unchanged = res.unchanged + 1
          res.entries[#res.entries + 1] = old
        else
          res.replaced = res.replaced + 1
          local copy = vim.deepcopy(new)
          -- the stable key and the unknown attributes are the entry's, not the source's: an import never drops the
          -- `aid` (and so never unbinds the attachments) of an entry it rewrites
          copy.n, copy.extra, copy.aid = old.n, old.extra, old.aid
          res.entries[#res.entries + 1] = copy
        end
      else
        res.removed = res.removed + 1
      end
    end
  end
  local next_n = #existing
  for _, e in ipairs(incoming) do
    if not used[e.key] then
      next_n = next_n + 1
      local copy = vim.deepcopy(e)
      copy.n = next_n
      res.entries[#res.entries + 1] = copy
      res.added = res.added + 1
    end
  end
  return res
end

-- ── the disk ─────────────────────────────────────────────────────────────────

---The path of the file of a day.
---@param root string
---@param area string
---@param date string
---@param calendar? string
---@return string
function M.day_path(root, area, date, calendar)
  return M.dir(root, area, calendar) .. "/" .. date .. ".md"
end

---Read the file of a day from disk. A day without a file is nil; an unreadable file or a link is a day with an error.
---@param path string
---@param ctx { area: string, date: string, calendar?: string }
---@return Tasks.TimeDay
function M.from_file(path, ctx)
  local full = { path = path, area = ctx.area, date = ctx.date, calendar = ctx.calendar }
  if fsio.is_link(path) then
    local d = M.parse("", full)
    d.errors = {
      "the day file is a symbolic link or junction; it is not read (the vault must not point outside itself)",
    }
    d.error_codes = { "symlink-task" }
    d.valid = false
    return d
  end
  local text, err = fsio.read(path)
  if not text then
    local d = M.parse("", full)
    d.errors = { "cannot read file: " .. tostring(err) }
    d.error_codes = { "unreadable" }
    d.valid = false
    return d
  end
  local d = M.parse(text, full)
  d.etag = fsio.etag(text)
  return d
end

---The day files of an area, by day; a file whose name is no day is read too (and says so), so `check` can name it.
---@param area string
---@param opts? { root?: string, since?: string, ["until"]?: string, calendar?: string }
---@return Tasks.TimeDay[]|nil days
---@return string[]|string|nil errors
function M.area(area, opts)
  opts = opts or {}
  local root, err = vault.root(opts)
  if not root then
    return nil, err
  end
  if not vault.valid_area(area) then
    return nil, "invalid area name: " .. tostring(area)
  end
  local dir = M.dir(root, area, opts.calendar)
  local out = {}
  if not fsio.is_dir(dir) then
    return out, {}
  end
  local escape = vault.leaves(root, dir)
  if escape then
    return out, { escape }
  end
  local names = {}
  for name, kind in fsio.dir(dir) do
    local date = name:match("^(.+)%.md$")
    if
      kind == "file"
      and date
      and (model.is_date(date) or not sync_guard.copy_at(dir .. "/" .. name))
    then
      names[#names + 1] = date
    end
  end
  table.sort(names)
  for _, date in ipairs(names) do
    local inside = (opts.since == nil or date >= opts.since)
      and (opts["until"] == nil or date <= opts["until"])
    if inside or not model.is_date(date) then
      out[#out + 1] = M.from_file(
        dir .. "/" .. date .. ".md",
        { area = area, date = date, calendar = opts.calendar }
      )
    end
  end
  return out, {}
end

---The days of every area (or of the areas of `opts.areas`), by area and day.
---@param opts? { root?: string, since?: string, ["until"]?: string, areas?: table<string, boolean>, calendar?: string }
---@return Tasks.TimeDay[]|nil days
---@return string[]|string|nil errors
function M.all(opts)
  opts = opts or {}
  local root, err = vault.root(opts)
  if not root then
    return nil, err
  end
  local out, errors = {}, {}
  for _, a in ipairs(vault.areas(root)) do
    if opts.areas == nil or opts.areas[a.name] then
      local list, errs = M.area(a.name, {
        root = root,
        since = opts.since,
        ["until"] = opts["until"],
        calendar = opts.calendar,
      })
      vim.list_extend(out, list or {})
      for _, e in ipairs(type(errs) == "table" and errs or {}) do
        errors[#errors + 1] = e
      end
    end
  end
  return out, errors
end

---Split an entry id `<area>/<date>#<n>` (or a day id `<area>/<date>`); an id of study time (`<area>/STUDY/<date>`) says
---so in the last value.
---@param id any
---@return string|nil area
---@return string|nil date
---@return integer|nil n
---@return string|nil calendar  # `work` or `study`
function M.parse_id(id)
  if type(id) ~= "string" then
    return nil
  end
  local day, n = id:match("^(.-)#(%d+)$")
  day = day or id
  local area, date = day:match("^(.+)/(%d%d%d%d%-%d%d%-%d%d)$")
  local calendar = "work"
  local study = area and area:match("^(.+)/STUDY$")
  if study then
    area, calendar = study, "study"
  end
  if not area or not vault.valid_area(area) or not model.is_date(date) then
    return nil
  end
  return area, date, n and tonumber(n) or nil, calendar
end

return M
