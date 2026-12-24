---@module 'tasks_nvim.time_types'
---@brief The types and categories of the calendar entries of one vault: the built-in ones plus `<vault>/time-types.json`.
---@description
--- The engine has a fixed list of types (`time_entries.TYPES`). A vault can add its own and hide some of the list:
---
---     {
---       "version": 1,
---       "hidden": { "types": ["travel"], "categories": [] },
---       "categories": [
---         { "name": "volunteering", "label": { "de": "Ehrenamt", "en": "Volunteering" }, "counts_as": "none", "colour": 1 }
---       ],
---       "types": [
---         { "name": "club", "category": "volunteering", "mark": "V", "label": { "de": "Verein", "en": "Club" } }
---       ]
---     }
---
--- `load` makes a **book** of both (`Tasks.TimeBook`), the value every function of `time_entries` and `time_stats` that
--- asks about a type takes; without one they know the built-in types only. The rules:
---
---   - a type of the file names its category, a built-in one or one of the file. The category gives the effect
---     (`counts_as`), the type may differ with `counts_as_work` and `reduces_target`:
---
---     | `counts_as` | counts as work time | lowers the target | shares its minutes with | covers imported time |
---     |---|---|---|---|---|
---     | `work` | yes | no | the work time | yes |
---     | `break` | no | no | its category | yes |
---     | `absence` | no | no | its category | no |
---     | `none` | no | no | its category | yes |
---
---     A type that counts as work time always shares the minutes of the work time and covers, whatever its category:
---     else the same minute would count twice;
---   - a built-in name is taken: a type or category of the file has neither the name of a built-in type nor of a
---     built-in category, and no built-in effect or label can be changed;
---   - `hidden` means "do not offer it any more" and nothing else: an entry of a hidden type keeps its name and effect,
---     and a write, an import and an undo still take the word. A hidden category hides its types;
---   - an entry that is not right (an unknown key, a wrong value, a name given twice) is left out and named in `notes`,
---     the others apply. A file that cannot be used at all (`err`) leaves the built-in types.
---
--- The file is foreign text: it is read up to `MAX_FILE_BYTES`, a link is not followed, and a label or mark with a
--- control, invisible or re-ordering character is refused. Not its job: writing the file (`time_types_write`), and the
--- check of the day files (`check`).

local fsio = require("tasks_nvim.fsio")
local read_bounded = require("lib.nvim.fs.read_bounded")
local safe = require("lib.lua.strings.safe")
local te = require("tasks_nvim.time_entries")

local uv = vim.uv or vim.loop

local M = {}

---The file in the vault root.
M.FILE = "time-types.json"

---The file format version it accepts.
M.VERSION = 1

---A larger file is refused unread.
M.MAX_FILE_BYTES = 64 * 1024

---Most categories and types of the file, and most words of a list of `hidden`; what is beyond is left out.
M.MAX_CATEGORIES = 20
M.MAX_TYPES = 50
M.MAX_HIDDEN = 100

---The longest label and mark, in characters.
M.MAX_LABEL = 60
M.MAX_MARK = 4

---The colour places a category can name (a number; which colour it is, is the reader's).
M.MAX_COLOUR = 12

---What a category can count as, with the effect it gives its types.
---@type table<string, { work: boolean, cover: boolean }>
M.COUNTS_AS = {
  work = { work = true, cover = true },
  ["break"] = { work = false, cover = true },
  absence = { work = false, cover = false },
  none = { work = false, cover = true },
}

---What the built-in categories count as, for a type of the file in one of them.
---@type table<string, string>
M.BUILTIN_COUNTS_AS = { work_time = "work", ["break"] = "break", absence = "absence" }

---@class Tasks.TimeTypesFile
---@field book Tasks.TimeBook
---@field notes string[]   # Entries of the file that were left out.
---@field err? string      # The file is there but cannot be used at all.
---@field etag? string     # The version of the file (`fsio.etag`); nil when there is none or it cannot be read.
---@field data? table      # What the file says, as it was read; nil when there is none or it cannot be used.
---@field digest? string   # The state of the file (its content, or why it cannot be used); nil when there is none.

---@param root string
---@return string
function M.path(root)
  return root .. "/" .. M.FILE
end

---A foreign word for a message.
---@param v any
---@return string
local function shown(v)
  if type(v) == "table" then
    return "a list or object"
  end
  return "'" .. safe.one_line(tostring(v), 40) .. "'"
end

---Whether `s` is a text of 1 to `max` characters without a blank at an end and without any character `safe.clean`
---would replace (control, invisible, re-ordering, broken UTF-8).
---@param s any
---@param max integer
---@return boolean
local function is_text(s, max)
  return type(s) == "string" and s ~= "" and vim.trim(s) == s and safe.clean(s, max) == s
end

---@param v any
---@return boolean
local function is_object(v)
  return type(v) == "table" and not (vim.islist(v) and next(v) ~= nil)
end

---The first key of `t` that `known` does not have, or nil (the smallest, so that a message does not change by chance).
---@param t table
---@param known table<string, boolean>
---@return string|nil
local function foreign_key(t, known)
  local found
  for k in pairs(t) do
    k = tostring(k)
    if not known[k] and (not found or k < found) then
      found = k
    end
  end
  return found
end

---The label of an entry of the file, or nil and what is wrong with it.
---@param v any
---@return { de: string, en: string }|nil
---@return string|nil err
---@return string|nil field
local function label_of(v)
  if not is_object(v) or foreign_key(v, { de = true, en = true }) then
    return nil, 'label must be { "de": …, "en": … }', "label"
  end
  for _, lang in ipairs({ "de", "en" }) do
    if not is_text(v[lang], M.MAX_LABEL) then
      return nil,
        ("label.%s must be a text of 1 to %d characters without control or invisible ones"):format(
          lang,
          M.MAX_LABEL
        ),
        "label." .. lang
    end
  end
  return { de = v.de, en = v.en }, nil
end

---What is wrong with the name of an entry of the file, or nil.
---@param name any
---@param taken table<string, any>  the names of the same kind given so far
---@return string|nil
local function name_error(name, taken)
  if not te.is_type_word(name) then
    return ("name must be lower-case letters, digits and _, a letter first, at most %d"):format(
      te.MAX_TYPE
    )
  end
  if te.is_type(name) or M.BUILTIN_COUNTS_AS[name] then
    return "the name is built in"
  end
  if taken[name] then
    return "the name is given twice"
  end
  return nil
end

---The keys an object of a JSON text gives twice: the decoder keeps the last one and says nothing, so a second `types` would
---drop the first list without a word. `file` names one outside the entries, `entries[<list>][<n>]` one inside an entry.
---@param text string  valid JSON
---@return { file?: string, entries: table<string, table<integer, string>> }
local function keys_given_twice(text)
  local out = { entries = {} }
  -- a frame per open bracket: an object has its `keys`, the `key` it is at and whether it waits for one (`want`); a list
  -- has the place it is `at`
  local stack, i = {}, 1
  while true do
    i = text:find('["{}%[%],]', i)
    if not i then
      return out
    end
    local c, top = text:sub(i, i), stack[#stack]
    if c == '"' then
      local j = i
      repeat
        j = text:find('["\\]', j + 1)
        local escaped = j and text:sub(j, j) == "\\"
        if escaped then
          j = j + 1
        end
      until not escaped
      if not j then
        return out
      end
      if top and top.keys and top.want then
        local key = text:sub(i + 1, j - 1)
        if key:find("\\", 1, true) then
          key = vim.json.decode(text:sub(i, j))
        end
        if top.keys[key] then
          local list = stack[1].key
          if stack[2] and stack[2].at and (list == "categories" or list == "types") then
            out.entries[list] = out.entries[list] or {}
            out.entries[list][stack[2].at] = key
          else
            out.file = out.file or key
          end
        end
        top.keys[key], top.key, top.want = true, key, false
      end
      i = j
    elseif c == "{" then
      stack[#stack + 1] = { keys = {}, want = true }
    elseif c == "[" then
      stack[#stack + 1] = { at = 1 }
    elseif c == "," then
      if top and top.keys then
        top.want = true
      elseif top then
        top.at = top.at + 1
      end
    else
      stack[#stack] = nil
    end
    i = i + 1
  end
end

---Walk a list of the file: `take` gives what is wrong with an entry, or nil. At most `max` entries are looked at.
---@param data table
---@param key string
---@param what string
---@param max integer
---@param notes string[]
---@param twice table<string, table<integer, string>>  `keys_given_twice(...).entries`
---@param fields table<integer, string>  per place in `notes`: the field of the entry that is wrong
---@param take fun(v: any): string|nil, string|nil
---@return string|nil err  the value is no list at all
local function each(data, key, what, max, notes, twice, fields, take)
  local list = data[key]
  if list == nil then
    return nil
  end
  if type(list) ~= "table" or not vim.islist(list) then
    return ("`%s` must be a list"):format(key)
  end
  for i, v in ipairs(list) do
    if i > max then
      notes[#notes + 1] = ("more than %d %s: the rest is left out"):format(max, key)
      break
    end
    local double = twice[key] and twice[key][i]
    local err, field
    if not is_object(v) then
      err = "expected an object"
    elseif double then
      err = ("the key %s is given twice"):format(shown(double))
    else
      err, field = take(v)
    end
    if err then
      local name = is_object(v) and v.name ~= nil and (" " .. shown(v.name)) or ""
      notes[#notes + 1] = ("%s %d%s: %s"):format(what, i, name, err)
      fields[#notes] = field
    end
  end
  return nil
end

local CATEGORY_KEYS = { name = true, label = true, counts_as = true, colour = true }
local TYPE_KEYS = {
  name = true,
  category = true,
  mark = true,
  label = true,
  counts_as_work = true,
  reduces_target = true,
}

---A book that starts as the built-in one and can be added to (the tables of `time_entries` are never changed).
---@return Tasks.TimeBook
local function copy_of_builtin()
  local b = te.BOOK
  return {
    types = vim.list_slice(b.types, 1),
    set = vim.deepcopy(b.set),
    category_of = vim.deepcopy(b.category_of),
    work = vim.deepcopy(b.work),
    target = vim.deepcopy(b.target),
    cover = vim.deepcopy(b.cover),
    labels = vim.deepcopy(b.labels),
    categories = vim.deepcopy(b.categories),
    marks = {},
    own = {},
    hidden = {},
  }
end

---Read `hidden` into the book.
---@param book Tasks.TimeBook
---@param v any
---@param notes string[]
---@return string|nil err
local function read_hidden(book, v, notes)
  if v == nil then
    return nil
  end
  if not is_object(v) or foreign_key(v, { types = true, categories = true }) then
    return '`hidden` must be { "types": […], "categories": […] }'
  end
  local rows = {}
  for _, c in ipairs(book.categories) do
    rows[c.name] = c
  end
  for _, kind in ipairs({ "types", "categories" }) do
    local list = v[kind]
    if list ~= nil and (type(list) ~= "table" or not vim.islist(list)) then
      return ("`hidden.%s` must be a list of names"):format(kind)
    end
    for i, name in ipairs(list or {}) do
      if i > M.MAX_HIDDEN then
        notes[#notes + 1] = ("more than %d names in hidden.%s: the rest is left out"):format(
          M.MAX_HIDDEN,
          kind
        )
        break
      end
      local is_name = type(name) == "string"
      if kind == "types" and is_name and book.set[name] then
        book.hidden[name] = true
      elseif kind == "categories" and is_name and rows[name] then
        rows[name].hidden = true
      else
        notes[#notes + 1] = ("hidden.%s: %s is not known"):format(kind, shown(name))
      end
    end
  end
  for _, t in ipairs(book.types) do
    local row = rows[book.category_of[t] or ""]
    if row and row.hidden then
      book.hidden[t] = true
    end
  end
  return nil
end

---Read the text of the file into a book.
---@param text string
---@return Tasks.TimeBook|nil book
---@return string[] notes  entries left out
---@return string|nil err  the text is no such file at all
---@return table|nil data  what the text says; with `notes` also what was left out
---@return string|nil field  what the first note is about, when it is one field of an entry (`mark`, `label.de`)
function M.decode(text)
  -- an editor of Windows may write a byte order mark
  text = text:gsub("^\239\187\191", "")
  local ok, data = pcall(vim.json.decode, text)
  if not ok or not is_object(data) then
    return nil, {}, "not a JSON object"
  end
  if data.version ~= M.VERSION then
    return nil, {}, ("unknown version %s (expected %d)"):format(shown(data.version), M.VERSION)
  end
  local twice = keys_given_twice(text)
  if twice.file then
    return nil, {}, ("the key %s is given twice"):format(shown(twice.file))
  end
  local extra =
    foreign_key(data, { version = true, hidden = true, categories = true, types = true })
  if extra then
    return nil, {}, ("unknown key %s"):format(shown(extra))
  end
  local book, notes = copy_of_builtin(), {}
  local counts_as = vim.deepcopy(M.BUILTIN_COUNTS_AS)
  local own_categories, own_types = {}, {}
  local fields = {} ---@type table<integer, string>
  local err = each(
    data,
    "categories",
    "category",
    M.MAX_CATEGORIES,
    notes,
    twice.entries,
    fields,
    function(v)
      local unknown = foreign_key(v, CATEGORY_KEYS)
      if unknown then
        return "unknown key " .. shown(unknown)
      end
      local nerr = name_error(v.name, own_categories)
      if nerr then
        return nerr, "name"
      end
      if type(v.counts_as) ~= "string" or not M.COUNTS_AS[v.counts_as] then
        return "counts_as must be work, break, absence or none", "counts_as"
      end
      local colour = v.colour
      if
        colour ~= nil
        and not (
          type(colour) == "number"
          and colour % 1 == 0
          and colour >= 1
          and colour <= M.MAX_COLOUR
        )
      then
        return ("colour must be a number from 1 to %d"):format(M.MAX_COLOUR), "colour"
      end
      local label, lerr, lfield = label_of(v.label)
      if not label then
        return lerr, lfield
      end
      own_categories[v.name] = true
      counts_as[v.name] = v.counts_as
      book.categories[#book.categories + 1] = {
        name = v.name,
        label = label,
        counts_as = v.counts_as,
        custom = true,
        colour = colour,
      }
      return nil
    end
  )
  if err then
    return nil, {}, err
  end
  err = each(data, "types", "type", M.MAX_TYPES, notes, twice.entries, fields, function(v)
    local unknown = foreign_key(v, TYPE_KEYS)
    if unknown then
      return "unknown key " .. shown(unknown)
    end
    local nerr = name_error(v.name, own_types)
    if nerr then
      return nerr, "name"
    end
    local effect = type(v.category) == "string" and M.COUNTS_AS[counts_as[v.category] or ""]
    if not effect then
      return ("category %s is not known"):format(shown(v.category)), "category"
    end
    for _, flag in ipairs({ "counts_as_work", "reduces_target" }) do
      if v[flag] ~= nil and type(v[flag]) ~= "boolean" then
        return flag .. " must be true or false", flag
      end
    end
    if v.mark ~= nil and (not is_text(v.mark, M.MAX_MARK) or v.mark:find("%s")) then
      return ("mark must be 1 to %d characters without a blank"):format(M.MAX_MARK), "mark"
    end
    local label, lerr, lfield = label_of(v.label)
    if not label then
      return lerr, lfield
    end
    local name = v.name
    own_types[name] = true
    book.types[#book.types + 1] = name
    book.set[name], book.own[name] = true, true
    book.category_of[name] = v.category
    book.labels[name] = label
    book.marks[name] = v.mark
    local work = effect.work
    if v.counts_as_work ~= nil then
      work = v.counts_as_work
    end
    book.work[name] = work or nil
    book.target[name] = v.reduces_target or nil
    book.cover[name] = (effect.cover or work) or nil
    return nil
  end)
  err = err or read_hidden(book, data.hidden, notes)
  if err then
    return nil, {}, err
  end
  return book, notes, nil, data, fields[1]
end

---The file as it is now, not what an open read scope remembers (`load`): for a write, under the lock of the file.
---@param root string
---@return Tasks.TimeTypesFile
function M.read(root)
  local path = M.path(root)
  local function unusable(why, etag)
    return {
      etag = etag,
      book = te.BOOK,
      notes = {},
      err = ("%s: %s"):format(M.FILE, why),
      digest = "unusable: " .. why,
    }
  end
  local st, _, code = uv.fs_lstat(path)
  if not st then
    if code == "ENOENT" or code == "ENOTDIR" then
      return { book = te.BOOK, notes = {} }
    end
    return unusable("cannot be read")
  end
  if st.type == "link" then
    return unusable("is a link, which is not followed")
  end
  if st.type ~= "file" then
    return unusable("is not a regular file")
  end
  if st.size > M.MAX_FILE_BYTES then
    return unusable(("is larger than %d bytes"):format(M.MAX_FILE_BYTES))
  end
  -- a file replaced between the look and the read is refused (it is not the one looked at): then the new one is read
  local text = read_bounded(path, M.MAX_FILE_BYTES, { follow_symlinks = false })
    or read_bounded(path, M.MAX_FILE_BYTES, { follow_symlinks = false })
  if not text then
    return unusable("cannot be read")
  end
  local book, notes, err, data = M.decode(text)
  if not book then
    return unusable(err, fsio.etag(text))
  end
  return {
    etag = fsio.etag(text),
    data = data,
    book = book,
    notes = vim.tbl_map(function(n)
      return ("%s: %s"):format(M.FILE, n)
    end, notes),
    digest = vim.fn.sha256(text),
  }
end

---The types and categories of a vault. Never raises: no file is the built-in ones, a broken one too, with `err`. Read
---once per read scope (`fsio.read_scope`). The value is shared: nobody changes it.
---@param root string
---@return Tasks.TimeTypesFile
function M.load(root)
  return fsio.scope_memo("time_types:" .. root, function()
    return M.read(root)
  end)
end

return M
