---@module 'tasks_nvim.ui.time_types_cmd'
---@brief `:Tasks time types`: the types and categories of the calendar entries: look, make, change, hide, remove.
---@description
--- A thin layer over the document `tasks.time_type_list` and the operations `time_type_set`, `time_type_remove`,
--- `time_category_set` and `time_category_remove`: a list (`vim.ui.select`), what can be done with the one picked, and a
--- question before a change that makes entries count otherwise (the dry run says how many).
---
--- Not its job: the rules of the file (`time_types`, `time_types_write`).

local confirm = require("tasks_nvim.ui.confirm")
local contract = require("tasks_nvim.contract")
local notify = require("lib.nvim.notify").create("[tasks]")

local M = {}

---@class Tasks.TimeTypesRow
---@field text string
---@field kind "type"|"category"
---@field item? table  # A row of `time_types` or `time_categories`; none: make a new one.

---What a category counts as, with the words the picker shows.
local COUNTS_AS = {
  { "work", "work time" },
  { "break", "a break" },
  { "absence", "an absence" },
  { "none", "none of them" },
}

---The rows of the picker: the types, the categories, then what makes a new one.
---@param doc table  # `tasks.time_type_list`
---@return Tasks.TimeTypesRow[]
function M.rows(doc)
  local out = {}
  local function add(kind, item)
    local parts = {
      ("%-8s"):format(kind),
      item.name,
      ("(%s / %s)"):format(item.label.de, item.label.en),
    }
    if kind == "type" and item.category then
      parts[#parts + 1] = "in " .. item.category
    end
    if item.counts_as_work or item.counts_as == "work" then
      parts[#parts + 1] = "counts as work"
    end
    if item.reduces_target then
      parts[#parts + 1] = "lowers the target"
    end
    parts[#parts + 1] = item.custom and "own" or nil
    parts[#parts + 1] = item.hidden and "hidden" or nil
    out[#out + 1] = { kind = kind, item = item, text = table.concat(parts, "  ") }
  end
  for _, t in ipairs(doc.time_types) do
    add("type", t)
  end
  for _, c in ipairs(doc.time_categories) do
    add("category", c)
  end
  out[#out + 1] = { kind = "type", text = "+ new type" }
  out[#out + 1] = { kind = "category", text = "+ new category" }
  return out
end

---Send a change; it asks first when entries would count otherwise.
---@param doc table  # The document it was made on.
---@param kind "type"|"category"
---@param name string
---@param patch table|nil  # none: remove it
local function send(doc, kind, name, patch)
  local op = {
    op = ("time_%s_%s"):format(kind, patch and "set" or "remove"),
    id = name,
    patch = patch,
    if_match = doc.etag or "",
  }
  local door = require("tasks_nvim.ui.write_door")
  local would = door.run(op, { dry_run = true })
  if not would then
    return
  end
  local function write()
    local entry = door.run(op)
    if entry then
      notify.info(("%s %s: %s"):format(kind, name, entry.outcome))
      vim.cmd("checktime")
    end
  end
  local a = would.affected
  if a and a.entries > 0 then
    confirm.yesno(
      ("%d entries (%s to %s) count otherwise after this, also in days gone by: %s\n\nChange %s?"):format(
        a.entries,
        a.since,
        a["until"],
        table.concat(a.changes, ", "),
        name
      ),
      "change",
      function(yes)
        if yes then
          write()
        end
      end
    )
    return
  end
  write()
end

---Ask for a line; nothing happens without one.
---@param prompt string
---@param default string|nil
---@param on_text fun(text: string)
local function ask(prompt, default, on_text)
  vim.ui.input({ prompt = prompt .. ": ", default = default }, function(text)
    if text then
      on_text(vim.trim(text))
    end
  end)
end

---@param label table|nil
---@param on_label fun(label: { de: string, en: string })
local function ask_label(label, on_label)
  ask("Name (de)", label and label.de, function(de)
    ask("Name (en)", label and label.en or de, function(en)
      on_label({ de = de, en = en })
    end)
  end)
end

---@param on_word fun(word: string)
local function ask_counts_as(on_word)
  vim.ui.select(COUNTS_AS, {
    prompt = "Its types count as",
    format_item = function(c)
      return c[2]
    end,
  }, function(c)
    if c then
      on_word(c[1])
    end
  end)
end

---@param doc table
---@param on_name fun(name: string)
local function ask_category(doc, on_name)
  local offered = vim.tbl_filter(function(c)
    return not c.hidden
  end, doc.time_categories)
  vim.ui.select(offered, {
    prompt = "Category",
    format_item = function(c)
      return ("%s  (%s / %s)"):format(c.name, c.label.de, c.label.en)
    end,
  }, function(c)
    if c then
      on_name(c.name)
    end
  end)
end

---@param doc table
---@param kind "type"|"category"
local function make(doc, kind)
  ask(("Word of the %s (a-z, 0-9, _)"):format(kind), nil, function(name)
    for _, t in ipairs(kind == "type" and doc.time_types or doc.time_categories) do
      if t.name == name then
        notify.error(("there is a %s %s"):format(kind, name))
        return
      end
    end
    ask_label(nil, function(label)
      if kind == "type" then
        ask_category(doc, function(category)
          send(doc, kind, name, { label = label, category = category })
        end)
      else
        ask_counts_as(function(word)
          send(doc, kind, name, { label = label, counts_as = word })
        end)
      end
    end)
  end)
end

---What can be done with the one picked, as `{ text, run }`.
---@param doc table
---@param row Tasks.TimeTypesRow
---@return { text: string, run: fun() }[]
local function actions(doc, row)
  local kind = row.kind
  local item = row.item --[[@as table]]
  local function set(patch)
    send(doc, kind, item.name, patch)
  end
  local own = {}
  for _, e in ipairs(doc.own[kind == "type" and "types" or "categories"]) do
    if e.name == item.name then
      own = e
    end
  end
  local list = {}
  local function add(text, run)
    list[#list + 1] = { text = text, run = run }
  end
  if vim.tbl_contains(doc.own.hidden[kind == "type" and "types" or "categories"], item.name) then
    add("show it again", function()
      set({ hidden = false })
    end)
  else
    add("hide it (not offered any more, its entries stay)", function()
      set({ hidden = true })
    end)
  end
  if not item.custom then
    return list
  end
  add("its name", function()
    ask_label(item.label, function(label)
      set({ label = label })
    end)
  end)
  if kind == "type" then
    add("its category", function()
      ask_category(doc, function(category)
        set({ category = category })
      end)
    end)
    add("its mark (empty: none)", function()
      ask("Mark", item.mark, function(mark)
        set({ mark = mark ~= "" and mark or vim.NIL })
      end)
    end)
    add(item.counts_as_work and "not work time" or "count as work time", function()
      set({ counts_as_work = not item.counts_as_work })
    end)
    if own.counts_as_work ~= nil then
      add("count as its category does", function()
        set({ counts_as_work = vim.NIL })
      end)
    end
    add(item.reduces_target and "do not lower the target" or "lower the target", function()
      set({ reduces_target = not item.reduces_target or vim.NIL })
    end)
  else
    add("what its types count as", function()
      ask_counts_as(function(word)
        set({ counts_as = word })
      end)
    end)
    add("its colour (1 to 12, empty: none)", function()
      ask("Colour", item.colour and tostring(item.colour), function(colour)
        set({ colour = colour == "" and vim.NIL or tonumber(colour) or colour })
      end)
    end)
  end
  add("remove it", function()
    send(doc, kind, item.name, nil)
  end)
  return list
end

---`:Tasks time types`: the types and categories of the vault; what is done with the one picked is asked next.
function M.list()
  local doc, err = contract.time_type_list({})
  if not doc then
    notify.error(tostring(type(err) == "table" and err.message or err))
    return
  end
  for _, note in ipairs(vim.list_extend(vim.list_slice(doc.incomplete, 1), doc.notes)) do
    notify.warn(note)
  end
  vim.ui.select(M.rows(doc), {
    prompt = "Types and categories",
    format_item = function(row)
      return row.text
    end,
  }, function(row)
    if not row then
      return
    elseif not doc.own then
      notify.error("time-types.json is not written before it is mended")
      return
    elseif not row.item then
      make(doc, row.kind)
      return
    end
    vim.ui.select(actions(doc, row), {
      prompt = row.item.name,
      format_item = function(action)
        return action.text
      end,
    }, function(action)
      if action then
        action.run()
      end
    end)
  end)
end

return M
