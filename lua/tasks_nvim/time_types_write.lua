---@module 'tasks_nvim.time_types_write'
---@brief Writing `<vault>/time-types.json`: make, change, hide and remove the types and categories of a vault.
---@description
--- One call changes one type or category, under the lock of the file and only on the version the caller read
--- (`if_match`, required: `""` when there is no file yet). All or nothing:
---
---   - a file `time_types` cannot use, or of which it leaves an entry out, is not written: the part it does not
---     understand would be lost. It is mended by hand first;
---   - the text that would be written is read by the same strict reader before it is written, so nothing gets in that the
---     reader would refuse;
---   - a type that an entry uses, and a category that a type uses, is not removed (an entry of a type that is gone counts
---     nothing): it is hidden instead (`hidden`, the only thing that can be said of a built-in one). A day file that
---     cannot be read whole could name the type too, so it stops a removal.
---
--- The figures are computed from the day files each time, so another effect holds for the days gone by as well:
--- `affected` says how many entries that is and from when to when, also in a dry run.
---
--- The file is written the same way every time (a line per type and category, their keys in one order), so that a change
--- is a small one in git. Not its job: reading the file (`time_types`), the shape of a request (`ops`).

local fsio = require("tasks_nvim.fsio")
local safe = require("lib.lua.strings.safe")
local te = require("tasks_nvim.time_entries")
local time_types = require("tasks_nvim.time_types")

local M = {}

---@alias Tasks.TimeTypeKind "type"|"category"

---Per kind: its list in the file, the keys of an entry in the order they are written, and the most there may be.
local KINDS = {
  type = {
    list = "types",
    keys = { "name", "category", "mark", "label", "counts_as_work", "reduces_target" },
    max = time_types.MAX_TYPES,
  },
  category = {
    list = "categories",
    keys = { "name", "label", "counts_as", "colour" },
    max = time_types.MAX_CATEGORIES,
  },
}

---@class Tasks.TimeTypesAffected
---@field entries integer
---@field since? string            # The day of the first and of the last of them.
---@field until? string
---@field types string[]           # The types that count otherwise now, with or without entries.
---@field changes string[]         # What changes: `counts_as_work`, `reduces_target`, `shared_minutes`.
---@field incomplete? true         # A day file could not be read whole: there may be more.

---@class Tasks.TimeTypesEdit
---@field path string
---@field changed boolean
---@field created boolean          # The type or category is new.
---@field removed boolean
---@field etag_before? string
---@field etag_after? string
---@field before? table            # The patch that undoes it (none for a new one: that is a removal).
---@field affected? Tasks.TimeTypesAffected  # Only when an effect changes.

---@param message string
---@param details? table
---@return nil, string, table
local function bad(message, details)
  return nil, message, { code = "invalid_argument", details = details }
end

---A JSON text of a value. A string keeps its characters (only what JSON demands is escaped): the file is read by people.
---@param v any
---@return string
local function encode(v)
  if type(v) ~= "string" then
    -- a number JSON has no word for (1e999) is written as none: the reader then says what the field takes
    local ok, text = pcall(vim.json.encode, v)
    return ok and text or "null"
  end
  return '"'
    .. v:gsub('[%c"\\]', function(c)
      return (c == '"' or c == "\\") and "\\" .. c or ("\\u%04x"):format(c:byte())
    end)
    .. '"'
end

---@param entry table
---@param keys string[]
---@return string
local function row(entry, keys)
  local parts = {}
  for _, k in ipairs(keys) do
    local v = entry[k]
    if k == "label" and type(v) == "table" then
      local texts = {}
      for _, lang in ipairs({ "de", "en" }) do
        if v[lang] ~= nil then
          texts[#texts + 1] = encode(lang) .. ": " .. encode(v[lang])
        end
      end
      parts[#parts + 1] = '"label": { ' .. table.concat(texts, ", ") .. " }"
    elseif v ~= nil then
      parts[#parts + 1] = encode(k) .. ": " .. encode(v)
    end
  end
  return "{ " .. table.concat(parts, ", ") .. " }"
end

---The names of `list` that are hidden: each once, the built-in ones first, both in their own order.
---@param data table
---@param kind Tasks.TimeTypeKind
---@return string[]
local function hidden_names(data, kind)
  local list = KINDS[kind].list
  local set, out = {}, {}
  for _, name in ipairs(data.hidden and data.hidden[list] or {}) do
    set[name] = true
  end
  local function take(name)
    if set[name] then
      out[#out + 1] = name
      set[name] = nil
    end
  end
  if kind == "type" then
    vim.tbl_map(take, te.TYPES)
  else
    for _, c in ipairs(te.CATEGORIES) do
      take(c.name)
    end
  end
  for _, e in ipairs(data[list] or {}) do
    take(e.name)
  end
  return out
end

---The text of the file: a line per entry, what is empty left out.
---@param data table  # As the file has it: `hidden`, `categories`, `types`.
---@return string
function M.render(data)
  local parts = { ('  "version": %d'):format(time_types.VERSION) }
  local hidden = { hidden_names(data, "type"), hidden_names(data, "category") }
  if #hidden[1] + #hidden[2] > 0 then
    local lists = vim.tbl_map(function(names)
      return "[" .. table.concat(vim.tbl_map(encode, names), ", ") .. "]"
    end, hidden)
    parts[2] = ('  "hidden": { "types": %s, "categories": %s }'):format(lists[1], lists[2])
  end
  for _, kind in ipairs({ "category", "type" }) do
    local spec = KINDS[kind]
    local rows = vim.tbl_map(function(e)
      return "    " .. row(e, spec.keys)
    end, data[spec.list] or {})
    if #rows > 0 then
      parts[#parts + 1] = ('  "%s": [\n%s\n  ]'):format(spec.list, table.concat(rows, ",\n"))
    end
  end
  return "{\n" .. table.concat(parts, ",\n") .. "\n}\n"
end

---The entries of the vault whose type is one of `types`, over both calendars and all days.
---@param root string
---@param counts fun(type_: string, calendar: string): boolean
---@return { entries: integer, since?: string, until?: string, unread?: string }
local function entries_of(root, counts)
  local out = { entries = 0 }
  for _, calendar in ipairs(te.CALENDARS) do
    local days, errors = te.all({ root = root, calendar = calendar })
    if not days or (type(errors) == "table" and #errors > 0) then
      out.unread = out.unread or "a folder of day files"
    end
    for _, day in ipairs(days or {}) do
      if not day.valid then
        out.unread = out.unread or day.id
      end
      for _, e in ipairs(day.entries) do
        if counts(e.type, calendar) then
          out.entries = out.entries + 1
          if not out.since or day.date < out.since then
            out.since = day.date
          end
          if not out["until"] or day.date > out["until"] then
            out["until"] = day.date
          end
        end
      end
    end
  end
  return out
end

---What entries of a type do in the figures: a word nobody knows counts nothing and covers nothing.
---@param book Tasks.TimeBook
---@param name string
---@return { counts_as_work: boolean, reduces_target: boolean, shared_minutes: string }
local function effect(book, name)
  return {
    counts_as_work = book.work[name] == true,
    reduces_target = book.target[name] == true,
    shared_minutes = te.overlap_group(name, book) .. (book.cover[name] and " covers" or ""),
  }
end

---The entries that count otherwise with `new` than with `old`, or nil when no type does.
---@param root string
---@param old Tasks.TimeBook
---@param new Tasks.TimeBook
---@return Tasks.TimeTypesAffected|nil
local function affected_by(root, old, new)
  local types, changes, shared = {}, {}, {}
  local seen = {}
  -- a type that is gone has no entries, so the types of the new book are all there are to look at
  for _, name in ipairs(new.types) do
    local a, b = effect(old, name), effect(new, name)
    if not vim.deep_equal(a, b) then
      types[#types + 1] = name
      shared[name] = a.shared_minutes ~= b.shared_minutes
      for k in pairs(a) do
        seen[k] = seen[k] or a[k] ~= b[k]
      end
    end
  end
  if #types == 0 then
    return nil
  end
  for _, k in ipairs({ "counts_as_work", "reduces_target", "shared_minutes" }) do
    if seen[k] then
      changes[#changes + 1] = k
    end
  end
  local found = entries_of(root, function(type_, calendar)
    -- study time is never work time and lowers no target: only shared minutes can change there
    return shared[type_] or (shared[type_] == false and calendar ~= "study")
  end)
  return {
    entries = found.entries,
    since = found.since,
    ["until"] = found["until"],
    types = types,
    changes = changes,
    incomplete = found.unread and true or nil,
  }
end

---@param list table[]
---@param name string
---@return integer|nil
local function place(list, name)
  for i, e in ipairs(list) do
    if e.name == name then
      return i
    end
  end
  return nil
end

---Say in `data` whether a type or category is hidden.
---@param data table
---@param kind Tasks.TimeTypeKind
---@param name string
---@param on boolean
local function set_hidden(data, kind, name, on)
  local list = KINDS[kind].list
  data.hidden = data.hidden or {}
  local names = vim.tbl_filter(function(n)
    return n ~= name
  end, data.hidden[list] or {})
  if on then
    names[#names + 1] = name
  end
  data.hidden[list] = names
end

---Refuse to remove what is used: a category by the types that name it, a type by the entries of it.
---@param root string
---@param data table
---@param kind Tasks.TimeTypeKind
---@param name string
---@return true|nil ok
---@return string|nil err
---@return table|nil info
local function unused(root, data, kind, name)
  local hint = "hide it instead (hidden: true): it is not offered any more and its entries stay"
  if kind == "category" then
    local users = {}
    for _, t in ipairs(data.types or {}) do
      if t.category == name then
        users[#users + 1] = t.name
      end
    end
    if #users > 0 then
      return bad(
        ("%d type(s) are in the category '%s' (%s): %s"):format(
          #users,
          name,
          table.concat(users, ", "),
          hint
        ),
        { hint = "patch { hidden: true }", types = users }
      )
    end
    return true
  end
  local found = entries_of(root, function(type_)
    return type_ == name
  end)
  if found.entries > 0 then
    return bad(
      ("%d entries are of the type '%s' (%s to %s): %s"):format(
        found.entries,
        name,
        found.since,
        found["until"],
        hint
      ),
      {
        hint = "patch { hidden: true }",
        entries = found.entries,
        since = found.since,
        ["until"] = found["until"],
      }
    )
  elseif found.unread then
    return bad(
      ("%s cannot be read whole, it may hold an entry of the type '%s': mend it first, or hide the type"):format(
        found.unread,
        name
      ),
      { hint = "patch { hidden: true }" }
    )
  end
  return true
end

---Put `patch` into the entry `name` of `data` (a new one when it has none).
---@param data table
---@param kind Tasks.TimeTypeKind
---@param name string
---@param patch table
---@return table|nil before  # The patch that undoes it.
---@return string|nil err
---@return table|nil info
local function apply(data, kind, name, patch)
  local spec = KINDS[kind]
  data[spec.list] = data[spec.list] or {}
  local list = data[spec.list]
  local at = place(list, name)
  local builtin = kind == "type" and te.is_type(name)
    or kind == "category" and time_types.BUILTIN_COUNTS_AS[name] ~= nil
  local known = { hidden = true, at = true }
  for _, k in ipairs(spec.keys) do
    known[k] = k ~= "name" or nil
  end
  local given = vim.tbl_keys(patch)
  table.sort(given, function(a, b)
    return tostring(a) < tostring(b)
  end)
  if #given == 0 then
    return bad("patch is empty")
  end
  for _, k in ipairs(given) do
    if not known[k] then
      return bad(
        ("patch: unknown key '%s' (a %s takes %s, hidden, at)"):format(
          safe.one_line(tostring(k), 40),
          kind,
          table.concat(vim.list_slice(spec.keys, 2), ", ")
        ),
        { field = safe.one_line(tostring(k), 40) }
      )
    elseif builtin and k ~= "hidden" then
      return bad(
        ("the %s '%s' is built in: it can only be hidden or shown (hidden)"):format(kind, name),
        { field = k }
      )
    end
  end
  local entry = at and list[at] or not builtin and { name = name } or nil
  local before = {}
  for _, k in ipairs(given) do
    local v = patch[k]
    if v == vim.NIL then
      v = nil
    end
    if k == "hidden" then
      if v ~= nil and type(v) ~= "boolean" then
        return bad("hidden must be true or false", { field = "hidden" })
      end
      before.hidden = vim.tbl_contains(hidden_names(data, kind), name)
    elseif k ~= "at" then
      ---@cast entry table
      before[k] = vim.deepcopy(entry[k])
      if before[k] == nil then
        before[k] = vim.NIL
      end
      if k == "label" and type(v) == "table" then
        for lang in pairs(v) do
          if lang ~= "de" and lang ~= "en" then
            return bad('label must be { "de": …, "en": … }', { field = "label" })
          end
        end
      end
      if k == "label" and type(v) == "table" and type(entry.label) == "table" then
        -- one language alone changes that one
        v = vim.tbl_extend("force", entry.label, v)
      end
      entry[k] = v
    end
  end
  if entry and not at then
    if #list >= spec.max then
      return bad(("a vault has at most %d %s of its own"):format(spec.max, spec.list))
    end
    list[#list + 1] = entry
  end
  if patch.at ~= nil and patch.at ~= vim.NIL then
    local to = patch.at
    if type(to) ~= "number" or to % 1 ~= 0 or to < 1 or to > #list then
      return bad(("at must be a place from 1 to %d"):format(#list), { field = "at" })
    end
    local from = place(list, name) --[[@as integer]]
    before.at = from
    table.insert(list, to, table.remove(list, from))
  end
  -- after the entry is in the list: a name is hidden only when there is one of it
  if patch.hidden ~= nil then
    set_hidden(data, kind, name, patch.hidden == true)
  end
  return before
end

---Change one type or category of the file. `patch` has the keys of the file's entry (`null` takes an optional one away),
---`hidden`, and `at`, its place among those of the vault; a name that is not there yet makes a new one. Without `patch`
---it is removed. There is no renaming: the entries name the type.
---@param root string
---@param kind Tasks.TimeTypeKind
---@param name any
---@param patch table|nil
---@param opts { if_match?: string, dry_run?: boolean }
---@return Tasks.TimeTypesEdit|nil
---@return string|nil err
---@return table|nil info  # `code`, for a conflict `expected` and `actual`, for a refusal `details`.
function M.change(root, kind, name, patch, opts)
  local spec = KINDS[kind]
  if not te.is_type_word(name) then
    return bad(
      ("the name of a %s is lower-case letters, digits and _, a letter first, at most %d"):format(
        kind,
        te.MAX_TYPE
      ),
      { field = "name" }
    )
  end
  if opts.if_match == nil then
    return bad(
      ("if_match is needed: the etag of %s that was read (empty when there is no file)"):format(
        time_types.FILE
      )
    )
  end
  local path = time_types.path(root)

  ---@return Tasks.TimeTypesEdit|nil
  ---@return string|nil err
  ---@return table|nil info
  local function run()
    local file = time_types.read(root)
    if opts.if_match ~= (file.etag or "") and not (file.err and not file.etag) then
      return nil,
        ("%s is not the version the change was made on (it is %s, the change was made on %s)"):format(
          time_types.FILE,
          file.etag or "absent",
          opts.if_match == "" and "none" or safe.one_line(opts.if_match, 40)
        ),
        { code = "conflict", expected = opts.if_match, actual = file.etag }
    end
    if file.err or #file.notes > 0 then
      return bad(
        ("%s has something the engine cannot read, which a write would lose: mend it first (%s)"):format(
          time_types.FILE,
          file.err or file.notes[1]
        )
      )
    end
    local old = file.data or {}
    local data = vim.deepcopy(old)
    local known = place(data[spec.list] or {}, name)
    local before
    if patch then
      local err, info
      before, err, info = apply(data, kind, name, patch)
      if not before then
        return nil, err, info
      end
    else
      if not known then
        if te.is_type(name) or time_types.BUILTIN_COUNTS_AS[name] then
          return bad(
            ("the %s '%s' is built in: it cannot be removed, only hidden (hidden: true)"):format(
              kind,
              name
            ),
            { hint = "patch { hidden: true }" }
          )
        end
        return nil, ("no %s '%s' in %s"):format(kind, name, time_types.FILE), { code = "not_found" }
      end
      local ok, err, info = unused(root, data, kind, name)
      if not ok then
        return nil, err, info
      end
      before = vim.deepcopy(data[spec.list][known])
      before.name = nil
      before.at = known
      before.hidden = vim.tbl_contains(hidden_names(data, kind), name) or nil
      table.remove(data[spec.list], known)
    end
    local text = M.render(data)
    -- the version is the reader's to accept: what it would refuse or leave out never gets into the file
    local book, notes, derr, _, field = time_types.decode(text)
    if not book or #notes > 0 then
      return bad(derr or notes[1], field and { field = field } or nil)
    end
    if #text > time_types.MAX_FILE_BYTES then
      return nil,
        ("%s would be larger than %d bytes"):format(time_types.FILE, time_types.MAX_FILE_BYTES),
        { code = "payload_too_large" }
    end
    ---@type Tasks.TimeTypesEdit
    local result = {
      path = path,
      -- a file written by hand in another shape is no change by itself
      changed = text ~= M.render(old),
      created = patch ~= nil and not known and place(data[spec.list] or {}, name) ~= nil,
      removed = patch == nil,
      etag_before = file.etag,
      etag_after = file.etag,
      before = before,
    }
    if not result.changed then
      return result
    end
    result.affected = affected_by(root, file.book, book)
    result.etag_after = fsio.etag(text)
    if opts.dry_run then
      return result
    end
    local wrote, werr = fsio.write_atomic(path, text)
    if not wrote then
      return nil, ("cannot write %s: %s"):format(time_types.FILE, tostring(werr))
    end
    return result
  end

  if opts.dry_run then
    return run()
  end
  return fsio.with_lock(path, run)
end

return M
