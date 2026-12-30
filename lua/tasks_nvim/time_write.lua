---@module 'tasks_nvim.time_write'
-- @scans-data: the folders it lists and the paths it names are task vaults, never the files of this plugin
---@brief Writing calendar entries: add one, change one, remove one, import the entries of a source.
---@description
--- Every write reads and writes the file of its day under that file's lock, on the version the caller read
--- (`if_match`, else the version on disk), and renders the whole file again (`time_entries.render`): the entries in
--- order, the prose above them. A day file that has a broken line is not written (the line would be lost): the change is
--- refused until the file is mended by hand. A day whose last entry goes keeps its file when something else stands in
--- it (prose, frontmatter keys of its own); a day file without entries, prose and such keys is removed.
---
--- `opts.calendar` names the calendar of a new entry (`work`, the default, or `study`); a change or removal reads it from
--- the id. An import has no such choice: it writes the work time only.
---
--- Not its job: the shape of a request (`ops`), reading (`time_entries`), the documents (`contract`).

local fsio = require("tasks_nvim.fsio")
local model = require("tasks_nvim.model")
local te = require("tasks_nvim.time_entries")
local vault = require("tasks_nvim.vault")

local M = {}

---@class Tasks.TimeEdit
---@field id string               # The day (`time_entries.day_id`).
---@field area string
---@field date string
---@field path string
---@field changed boolean
---@field created boolean
---@field removed boolean         # The file went (no entry and no prose left).
---@field etag_before? string
---@field etag_after? string
---@field day Tasks.TimeDay       # The day as it was read.
---@field n? integer              # `add`, `set`: the place of the entry in the file written.
---@field before? table           # `set`: the fields the entry had.
---@field removed_entry? table     # `remove`: the fields of the entry removed.

---Change the file of a day under its lock. `transform(day)` gives the entries afterwards (or nil and an error, with an
---optional info table); a day without a file is an empty day.
---@param area string
---@param date string
---@param transform fun(day: Tasks.TimeDay): table[]|false|nil, string|nil, table|nil  # `false`: nothing to change
---@param opts { root?: string, today?: string, if_match?: string, dry_run?: boolean, tz?: string, calendar?: string }
---@return Tasks.TimeEdit|nil
---@return string|nil err
---@return table|nil info
function M.edit_day(area, date, transform, opts)
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  if not vault.has_area(root, area) then
    return nil, "unknown area: " .. fsio.clean(tostring(area)), { code = "invalid_argument" }
  end
  if not model.is_date(date) then
    return nil, "the day is not a date (YYYY-MM-DD)", { code = "invalid_argument" }
  end
  -- a zone that is none would be written into the file, and the engine would not write that day again
  if opts.tz ~= nil and not require("tasks_nvim.meetings").is_tz(opts.tz) then
    return nil, "tz is no time zone (Area/City or UTC)", { code = "invalid_argument" }
  end
  if opts.calendar ~= nil and not te.is_calendar(opts.calendar) then
    return nil,
      "calendar must be one of " .. table.concat(te.CALENDARS, ", "),
      { code = "invalid_argument" }
  end
  local dir = te.dir(root, area, opts.calendar)
  local folder = vim.fs.basename(dir)
  local day_id = te.day_id(area, date, opts.calendar)
  if fsio.is_dir(dir) and vault.leaves(root, dir) then
    return nil,
      "the " .. folder .. " folder of " .. area .. " leaves the vault",
      { code = "forbidden" }
  end
  local path = te.day_path(root, area, date, opts.calendar)
  if fsio.is_link(path) then
    return nil,
      day_id .. " is a symbolic link or junction: it is not written through",
      {
        code = "forbidden",
      }
  end
  local today = opts.today or model.today()
  local result = { id = day_id, area = area, date = date, path = path, changed = false }
  local function run()
    local cur = fsio.is_file(path) and fsio.read(path) or nil
    if fsio.is_file(path) and not cur then
      return nil, "cannot read " .. result.id
    end
    local etag = cur and fsio.etag(cur) or nil
    result.etag_before, result.etag_after = etag, etag
    if opts.if_match ~= nil and opts.if_match ~= (etag or "") then
      return nil,
        ("%s is not the version the change was made on (it is %s, the change was made on %s)"):format(
          result.id,
          etag or "absent",
          tostring(opts.if_match)
        ),
        { code = "conflict", id = result.id, expected = opts.if_match, actual = etag }
    end
    local day = cur
        and te.parse(cur, { path = path, area = area, date = date, calendar = opts.calendar })
      or {
        id = result.id,
        area = area,
        date = date,
        path = path,
        entries = {},
        prose = {},
        errors = {},
        error_codes = {},
        valid = true,
      }
    result.day = day
    if not day.valid then
      return nil,
        ("%s has a line the engine cannot read: mend it first (%s)"):format(
          result.id,
          day.errors[1] or ""
        ),
        { code = "invalid_argument" }
    end
    if opts.tz and day.tz and opts.tz ~= day.tz then
      return nil,
        ("%s is kept in %s, the entries are in %s"):format(result.id, day.tz, opts.tz),
        { code = "invalid_argument" }
    end
    local entries, terr, tinfo = transform(day)
    -- `false`: the change changes nothing (an import that added, replaced and removed nothing): the file stays as it
    -- is, also when it was written by hand in another shape
    if entries == false then
      return true
    end
    if not entries then
      return nil, terr or "the change cannot be made", tinfo or { code = "invalid_argument" }
    end
    if #entries > te.MAX_DAY then
      return nil,
        ("a day takes %d entries at most"):format(te.MAX_DAY),
        { code = "payload_too_large" }
    end
    local empty = #entries == 0 and #day.prose == 0 and #(day.meta or {}) == 0
    local text
    if not empty then
      local shape = {
        date = date,
        tz = day.tz or opts.tz,
        meta = day.meta,
        prose = day.prose,
        entries = entries,
      }
      -- a file that uses CRLF keeps it (a new one is written with LF)
      local crlf = cur ~= nil and fsio.eol_of(cur) == "\r\n"
      local function rendered(day_updated)
        local out = te.render(shape, day_updated)
        if crlf then
          out = out:gsub("\n", "\r\n")
        end
        return out
      end
      text = rendered(today)
      -- the date of `updated` alone is no change
      if cur and rendered(day.updated or today) == cur then
        text = cur
      end
    end
    result.changed = (empty and cur ~= nil) or (not empty and text ~= cur)
    result.created = cur == nil and not empty
    result.removed = empty and cur ~= nil
    result.etag_after = text and fsio.etag(text) or nil
    if opts.dry_run or not result.changed then
      return true
    end
    if result.removed then
      local ok, err = fsio.remove(path)
      if not ok then
        return nil, "cannot remove " .. result.id .. ": " .. tostring(err)
      end
      return true
    end
    local made, mkerr = fsio.mkdirp(dir)
    if not made then
      return nil, "cannot create the " .. folder .. " folder of " .. area .. ": " .. tostring(mkerr)
    end
    local wrote, werr = fsio.write_atomic(path, text)
    if not wrote then
      return nil, "cannot write " .. result.id .. ": " .. tostring(werr)
    end
    return true
  end
  local ok, err, info
  if fsio.is_file(path) then
    ok, err, info = fsio.with_lock(path, run)
  else
    -- a new file: the lock needs its folder
    if not opts.dry_run then
      local made, mkerr = fsio.mkdirp(dir)
      if not made then
        return nil,
          "cannot create the " .. folder .. " folder of " .. area .. ": " .. tostring(mkerr)
      end
    end
    if fsio.is_dir(dir) then
      ok, err, info = fsio.with_lock(path, run)
    else
      ok, err, info = run()
    end
  end
  if not ok then
    return nil, err, info
  end
  return result, nil
end

---Where an entry of a list stands once the file is in order.
---@param list Tasks.TimeEntry[]
---@param e Tasks.TimeEntry
---@return integer|nil
local function place_of(list, e)
  local sorted = vim.list_slice(list, 1)
  table.sort(sorted, te.less)
  for i, x in ipairs(sorted) do
    if x == e then
      return i
    end
  end
  return nil
end

---The types of the vault a write is about; the built-in ones when there is no vault (the write itself says so).
---@param opts { root?: string }
---@return Tasks.TimeBook
local function book_of(opts)
  local root = vault.root(opts)
  return root and require("tasks_nvim.time_types").load(root).book or te.BOOK
end

---Add an entry to a day.
---@param area string
---@param date string
---@param raw table  # The entry (`time_entries.validate`).
---@param opts { root?: string, today?: string, if_match?: string, dry_run?: boolean, tz?: string, stamp?: boolean, calendar?: string, restore?: boolean }  # `restore`: a removed entry is put back, also what the engine does not know of it (`fields_of`).
---@return (Tasks.TimeEdit|{ n: integer })|nil
---@return string|nil
---@return table|nil
function M.add(area, date, raw, opts)
  local e, verr = te.validate(raw, { restore = opts.restore, book = book_of(opts) })
  if not e then
    return nil, verr, { code = "invalid_argument" }
  end
  -- An event taken over by a click names where it is from and has no sum yet: it gets the one an import gives, so that a
  -- change by hand shows later (`edited`). An entry put back (undo) stays as it was, with or without one.
  if opts.stamp and e.key and not e.sum then
    e.sum = te.sum_of(e)
  end
  local placed
  local r, err, info = M.edit_day(area, date, function(day)
    local list = vim.list_slice(day.entries, 1)
    e.n = #list + 1
    list[#list + 1] = e
    placed = place_of(list, e)
    return list
  end, opts)
  if not r then
    return nil, err, info
  end
  r.n = placed
  return r, nil
end

---The entry `n` of a day, or nil and an error.
---@param day Tasks.TimeDay
---@param n integer
---@return Tasks.TimeEntry|nil
---@return string|nil
local function entry_at(day, n)
  -- the place in the file: once the engine wrote a file it is the place in the order (`time_entries.less`); a file
  -- written by hand in another order is counted in its own order
  local e = day.entries[n]
  if not e then
    return nil, ("%s has no entry %d"):format(day.id, n)
  end
  return e, nil
end

---The fields of an entry as a request gives them (the inverse of a change). What the engine does not know of it is named
---too: the attributes in `extra`, and `unknown_type` beside a type word that is none of the engine and the vault.
---@param e Tasks.TimeEntry
---@param book? Tasks.TimeBook
---@return table
function M.fields_of(e, book)
  local out = { type = e.type, title = e.title, tags = vim.list_slice(e.tags, 1) }
  if e.all_day then
    out.all_day = true
  elseif e.open then
    out.start, out.open = e.start, true
  elseif e.open_start then
    out["end"], out.open_start = e["end"], true
  else
    out.start, out["end"] = e.start, e["end"]
  end
  out.reason = e.reason
  out.note = e.note ~= "" and e.note or nil
  out.source, out.key, out.certainty, out.sum = e.source, e.key, e.certainty, e.sum
  out.aid = e.aid
  out.path = e.path
  out.project, out.case_kind, out.case_flow = e.project, e.case_kind, e.case_flow
  out.extra = e.extra and vim.list_slice(e.extra, 1) or nil
  out.unknown_type = not te.is_type(e.type, book) or nil
  return out
end

---`old` with another end, or open again (`stop` nil). Everything else stays.
---@param old Tasks.TimeEntry
---@param stop string|nil
---@param book Tasks.TimeBook
---@return Tasks.TimeEntry|nil
---@return string|nil
local function with_end(old, stop, book)
  local fields = M.fields_of(old, book)
  fields["end"], fields.open = stop, stop == nil or nil
  local e, err = te.validate(fields, { restore = true, book = book })
  if not e then
    return nil, err
  end
  e.n, e.extra = old.n, old.extra
  return e
end

---Begin an entry at a time of the day (the log short form): the running entry, the last one that begins before it and
---ends after it or is open, ends there. The new one reaches to the next entry of the day; without one it is open on
---`today` and a quarter hour long on another day. Both changes are one write. The time is rounded to the quarter hour.
---@param area string
---@param date string
---@param fields { at: string, type: string, title?: string, tags?: string[] }
---@param opts { root?: string, today?: string, if_match?: string, dry_run?: boolean, tz?: string, calendar?: string }
---@return (Tasks.TimeEdit|{ n: integer, ended?: { n: integer, patch: table } })|nil
---@return string|nil
---@return table|nil
function M.log(area, date, fields, opts)
  local minutes = te.minutes_of(fields.at)
  if not minutes then
    return nil, "at must be HH:MM", { code = "invalid_argument" }
  end
  minutes = math.min(math.floor((minutes + 7) / 15) * 15, 24 * 60 - 15)
  local function hhmm(x)
    return ("%02d:%02d"):format(math.floor(x / 60), x % 60)
  end
  local at = hhmm(minutes)
  -- an end that is given: rounded like the beginning, at least a quarter hour after it
  local given = fields["end"] ~= nil and te.minutes_of(fields["end"], true) or nil
  if fields["end"] ~= nil and not given then
    return nil, "end must be HH:MM (also 24:00)", { code = "invalid_argument" }
  elseif given and given <= te.minutes_of(fields.at) then
    return nil, "the end is not after the start", { code = "invalid_argument" }
  end
  local today = opts.today or model.today()
  local book = book_of(opts)
  local placed, ended, logged
  local r, err, info = M.edit_day(area, date, function(day)
    local running, next_start
    -- an entry that began between the rounded and the real time keeps its beginning: round up instead
    local real = te.minutes_of(fields.at)
    for _, x in ipairs(day.entries) do
      local from = x.start and te.minutes_of(x.start)
      if from and from >= minutes and from <= real then
        minutes = math.min(math.ceil(real / 15) * 15, 24 * 60 - 15)
        at = hhmm(minutes)
        break
      end
    end
    for _, x in ipairs(day.entries) do
      local from = x.start and te.minutes_of(x.start)
      if from then
        if from == minutes then
          return nil,
            ("%s has an entry that begins at %s already"):format(day.id, at),
            { code = "conflict" }
        elseif from > minutes then
          next_start = math.min(next_start or from, from)
        elseif
          (x.open or te.minutes_of(x["end"], true) > minutes)
          and (not running or from > te.minutes_of(running.start))
        then
          running = x
        end
      end
    end
    local until_ = given
      and math.min(math.max(math.floor((given + 7) / 15) * 15, minutes + 15), 24 * 60)
    -- a span inside a longer entry takes none of the time after it: that entry stays, as beside one added by hand
    if until_ and running and not running.open and te.minutes_of(running["end"], true) > until_ then
      running = nil
    end
    local stop = until_ and hhmm(until_) or next_start and hhmm(next_start) or nil
    if not stop and date ~= today then
      stop = hhmm(minutes + 15)
    end
    local e, verr = te.validate({
      type = fields.type,
      title = fields.title,
      tags = fields.tags,
      start = at,
      ["end"] = stop,
      open = stop == nil or nil,
    }, { book = book })
    if not e then
      return nil, verr
    end
    local shortened
    if running then
      if running.source and running.edited then
        return nil,
          ("%s: the running entry is an imported one changed by hand, end it yourself"):format(
            day.id
          ),
          { code = "conflict" }
      end
      local serr
      shortened, serr = with_end(running, at, book)
      if not shortened then
        return nil, serr
      end
    end
    local list = {}
    for _, x in ipairs(day.entries) do
      list[#list + 1] = x == running and shortened or x
    end
    e.n = #list + 1
    list[#list + 1] = e
    placed = place_of(list, e)
    if running then
      ended = {
        n = place_of(list, shortened),
        patch = running.open and { open = true } or { ["end"] = running["end"] },
      }
    end
    logged = {
      start = e.start,
      ["end"] = e["end"],
      open = e.open,
      type = e.type,
      title = e.title,
      tags = e.tags,
      ended = running and {
        start = running.start,
        ["end"] = at,
        type = running.type,
        title = running.title,
      } or nil,
    }
    return list
  end, vim.tbl_extend("force", opts, { today = today }))
  if not r then
    return nil, err, info
  end
  r.n, r.ended, r.logged = placed, ended, logged
  return r, nil
end

---Change entry `n` of a day: `patch` maps fields to their new value (`vim.NIL` removes `reason`, `note`, `title`,
---`tags`, `path`, `project`, `case_kind`, `case_flow`). Where the entry came from stays; an imported entry changed this way counts as changed by hand. An `end`
---closes an open entry; `open = true` opens a closed one again (its end goes). The same for the other side: a `start`
---closes an open beginning, `open_start = true` opens it (the start goes). A `type` the engine does not know is taken with
---`unknown_type = true` beside it only (an undo); the unknown attributes of the entry stay whatever is changed.
---@param id string  # `<area>/<date>#<n>`, of study time `<area>/STUDY/<date>#<n>`
---@param patch table
---@param opts { root?: string, today?: string, if_match?: string, dry_run?: boolean }
---@return (Tasks.TimeEdit|{ before: table, n: integer })|nil
---@return string|nil
---@return table|nil
function M.set(id, patch, opts)
  local area, date, n, calendar = te.parse_id(id)
  if not area or not n then
    return nil, "id: expected <area>/<YYYY-MM-DD>#<n>", { code = "invalid_argument" }
  end
  -- the id says which calendar the entry is in, whatever the caller gave
  opts = vim.tbl_extend("force", opts, { calendar = calendar })
  if type(patch) ~= "table" or next(patch) == nil then
    return nil, "the patch is empty", { code = "invalid_argument" }
  end
  for k in pairs(patch) do
    if k == "source" or k == "key" or k == "sum" or k == "certainty" then
      return nil,
        "where an entry came from is not changed (" .. k .. ")",
        { code = "invalid_argument" }
    end
    if k == "aid" then
      return nil,
        "the entry key is engine-assigned and not changed by a patch (aid)",
        { code = "invalid_argument" }
    end
    if k == "extra" then
      return nil, "unknown field 'extra'", { code = "invalid_argument" }
    end
  end
  if patch.unknown_type ~= nil and patch.type == nil then
    return nil, "unknown_type goes with type", { code = "invalid_argument" }
  end
  if patch.open == true and patch["end"] ~= nil and patch["end"] ~= vim.NIL then
    return nil,
      "an open entry has no end (give the end alone to close it)",
      { code = "invalid_argument" }
  end
  if patch.open_start == true and patch.start ~= nil and patch.start ~= vim.NIL then
    return nil,
      "an entry with an open beginning has no start (give the start alone to close it)",
      { code = "invalid_argument" }
  end
  local before, placed
  local book = book_of(opts)
  ---@cast area string
  ---@cast date string
  local r, err, info = M.edit_day(area, date, function(day)
    local old, eerr = entry_at(day, n)
    if not old then
      return nil, eerr, { code = "not_found" }
    end
    before = M.fields_of(old, book)
    local merged = M.fields_of(old, book)
    -- the attributes are not the patch's: they go to the new entry as they are, below
    merged.extra, merged.unknown_type = nil, nil
    for k, v in pairs(patch) do
      if v == vim.NIL then
        merged[k] = nil
      else
        merged[k] = v
      end
    end
    if patch.all_day == true then
      merged.start, merged["end"], merged.open, merged.open_start = nil, nil, nil, nil
    elseif
      patch.start ~= nil
      or patch["end"] ~= nil
      or patch.open ~= nil
      or patch.open_start ~= nil
    then
      merged.all_day = nil
    end
    -- an end closes the entry; open again, it has none
    if patch.open == true then
      merged["end"] = nil
    elseif patch["end"] ~= nil and patch["end"] ~= vim.NIL and patch.open == nil then
      merged.open = nil
    end
    if merged.open == false then
      merged.open = nil
    end
    -- the same for the beginning
    if patch.open_start == true then
      merged.start = nil
    elseif patch.start ~= nil and patch.start ~= vim.NIL and patch.open_start == nil then
      merged.open_start = nil
    end
    if merged.open_start == false then
      merged.open_start = nil
    end
    if merged.type ~= "absence" and patch.type ~= nil then
      merged.reason = nil
    end
    local e, verr = te.validate(merged, { unknown_type = true, book = book })
    if not e then
      return nil, verr
    end
    e.n, e.extra = old.n, old.extra
    if patch.path == vim.NIL and e.extra then
      -- a second `path` written by hand is an unknown attribute while the entry has a first one: it would become the path
      local rest = vim.tbl_filter(function(pair)
        return not te.is_path_ref(pair:match("^path=(.*)$"))
      end, e.extra)
      e.extra = #rest > 0 and rest or nil
    end
    local list = {}
    for _, x in ipairs(day.entries) do
      list[#list + 1] = x == old and e or x
    end
    placed = place_of(list, e)
    return list
  end, opts)
  if not r then
    return nil, err, info
  end
  r.before, r.n = before, placed
  return r, nil
end

---Remove entry `n` of a day; the answer holds what it was (`removed_entry`) for an undo.
---@param id string
---`previous` puts the end of another entry of the day back in the same write (the undo of `log`).
---@param opts { root?: string, today?: string, if_match?: string, dry_run?: boolean, previous?: { n: integer, patch: table } }
---@return (Tasks.TimeEdit|{ removed_entry: table })|nil
---@return string|nil
---@return table|nil
function M.remove(id, opts)
  local area, date, n, calendar = te.parse_id(id)
  if not area or not n then
    return nil, "id: expected <area>/<YYYY-MM-DD>#<n>", { code = "invalid_argument" }
  end
  -- the id says which calendar the entry is in, whatever the caller gave
  opts = vim.tbl_extend("force", opts, { calendar = calendar })
  local gone
  ---@cast area string
  ---@cast date string
  local r, err, info = M.edit_day(area, date, function(day)
    local old, eerr = entry_at(day, n)
    if not old then
      return nil, eerr, { code = "not_found" }
    end
    local book = book_of(opts)
    gone = M.fields_of(old, book)
    local before, back
    if opts.previous then
      local p = opts.previous
      local patch = type(p) == "table" and p.patch or nil
      before = type(p) == "table" and day.entries[p.n] or nil
      if not before or before == old or not before.start or type(patch) ~= "table" then
        return nil, "previous: expected { n, patch } of another timed entry of the day"
      end
      if (patch.open == true) == (type(patch["end"]) == "string") then
        return nil, "previous: patch takes an end, or open = true"
      end
      local berr
      back, berr = with_end(before, patch.open ~= true and patch["end"] or nil, book)
      if not back then
        return nil, berr
      end
    end
    local list = {}
    for _, x in ipairs(day.entries) do
      if x ~= old then
        list[#list + 1] = x == before and back or x
      end
    end
    return list
  end, opts)
  if not r then
    return nil, err, info
  end
  r.removed_entry = gone
  return r, nil
end

---@class Tasks.TimeImport
---@field source string
---@field days { id: string, date: string, outcome: string, added: integer, replaced: integer, removed: integer, unchanged: integer, kept: integer, etag_after?: string, error?: string, code?: string }[]
---@field added integer
---@field replaced integer
---@field removed integer
---@field unchanged integer
---@field kept integer
---@field conflicts { id: string, key: string, why: string }[]
---@field failed integer
---@field changed_ids string[]

---Import a `time-blocks/1` document into an area (`time_entries.merge` per day). Each day is written on its own: a day
---that fails (a broken file, another zone) is named and the others go on.
---@param area string
---@param doc table
---@param opts { root?: string, today?: string, dry_run?: boolean }
---@return Tasks.TimeImport|nil
---@return string|nil err
---@return table|nil info
function M.import(area, doc, opts)
  local read, derr = te.read_doc(doc, book_of(opts))
  if not read then
    return nil, derr, { code = "invalid_argument" }
  end
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  if not vault.has_area(root, area) then
    return nil, "unknown area: " .. fsio.clean(tostring(area)), { code = "invalid_argument" }
  end
  local rep = {
    source = read.source,
    days = {},
    added = 0,
    replaced = 0,
    removed = 0,
    unchanged = 0,
    kept = 0,
    conflicts = {},
    failed = 0,
    changed_ids = {},
  }
  for _, date in ipairs(read.days) do
    local merged
    local r, err, info = M.edit_day(area, date, function(day)
      merged = te.merge(day.entries, read.by_day[date] or {}, read.source)
      if merged.added + merged.replaced + merged.removed == 0 then
        return false
      end
      return merged.entries
    end, { root = root, today = opts.today, dry_run = opts.dry_run, tz = read.tz })
    local id = area .. "/" .. date
    if not r then
      rep.failed = rep.failed + 1
      rep.days[#rep.days + 1] = {
        id = id,
        date = date,
        outcome = "failed",
        error = tostring(err),
        code = info and info.code or "io",
        added = 0,
        replaced = 0,
        removed = 0,
        unchanged = 0,
        kept = 0,
      }
    else
      for _, k in ipairs({ "added", "replaced", "removed", "unchanged", "kept" }) do
        rep[k] = rep[k] + merged[k]
      end
      for _, c in ipairs(merged.conflicts) do
        rep.conflicts[#rep.conflicts + 1] = { id = id, key = c.key, why = c.why }
      end
      local outcome = r.changed and (opts.dry_run and "would_change" or "changed") or "unchanged"
      rep.days[#rep.days + 1] = {
        id = id,
        date = date,
        outcome = outcome,
        added = merged.added,
        replaced = merged.replaced,
        removed = merged.removed,
        unchanged = merged.unchanged,
        kept = merged.kept,
        etag_after = (not opts.dry_run and r.changed) and r.etag_after or nil,
      }
      if r.changed and not opts.dry_run then
        rep.changed_ids[#rep.changed_ids + 1] = id
      end
    end
  end
  return rep, nil
end

local seeded = false
local function seed()
  if not seeded then
    math.randomseed((os.time() * 1000 + math.floor(((vim.uv or vim.loop).hrtime() / 1e6) % 1e6)))
    seeded = true
  end
end

---Make sure the entry `id` has a stable key (`aid`). When it has none, one is assigned and the day file is written on
---`if_match` under its lock; when it has one, nothing is written. The caller binds attachments to the returned `aid`.
---@param id string                         # `<area>/<YYYY-MM-DD>#<n>`
---@param opts { root?: string, today?: string, if_match?: string, dry_run?: boolean, aid?: string }  # `aid`: use this id when assigning (tests)
---@return table|nil res                    # { id, area, date, aid, calendar, changed, etag_after }
---@return string|nil err
---@return table|nil info
function M.ensure_aid(id, opts)
  opts = opts or {}
  local area, date, n, calendar = te.parse_id(id)
  if not area or not n then
    return nil, "id: expected <area>/<YYYY-MM-DD>#<n>", { code = "invalid_argument" }
  end
  local aid, had
  ---@cast area string
  ---@cast date string
  local r, err, info = M.edit_day(area, date, function(day)
    local old, eerr = entry_at(day, n)
    if not old then
      return nil, eerr, { code = "not_found" }
    end
    if old.aid then
      aid, had = old.aid, true
      return false
    end
    if opts.aid then
      if not te.is_aid(opts.aid) then
        return nil, "aid holds 6 to 32 lowercase letters and digits", { code = "invalid_argument" }
      end
      aid = opts.aid
    else
      seed()
      aid = te.new_aid()
    end
    old.aid = aid
    return day.entries
  end, {
    root = opts.root,
    today = opts.today,
    if_match = opts.if_match,
    dry_run = opts.dry_run,
    calendar = calendar,
  })
  if not r then
    return nil, err, info
  end
  return {
    id = id,
    area = area,
    date = date,
    aid = aid,
    calendar = calendar,
    changed = r.changed and not had or false,
    etag_after = (not opts.dry_run and r.changed) and r.etag_after or nil,
  }
end

return M
