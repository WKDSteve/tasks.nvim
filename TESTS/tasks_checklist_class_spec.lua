-- TESTS/tasks_checklist_class_spec.lua -- `class` of a checklist (`class:` of its `list.md`, capability
-- `checklist_class`): read as written, `internal` when the key is missing, always in `tasks.checklists` and
-- `tasks.checklist`; no operation writes it (`checklist_new` does not set it, `checklist_set` and `entry_*` leave it
-- as it is); `check` warns about a value outside public / internal / private.
-- @scans-data: the spec lists its fixture vault in the temp folder only

---@diagnostic disable: need-check-nil
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local api = require("tasks_nvim.api")
  local contract = require("tasks_nvim.contract")
  local check = require("tasks_nvim.check")
  local ops = require("tasks_nvim.ops")

  local root = F.vault(H)
  local function write_list(slug, head)
    H.write(
      root .. "/_list-" .. slug .. "/list.md",
      "---\ntitle: " .. slug .. "\n" .. head .. "---\n"
    )
  end
  write_list("offen", "class: public\n")
  write_list("ohne", "created: 2026-01-01T08:00:00Z\n")
  write_list("leer", "class:\n")
  write_list("fremd", "class: Geheim\n")
  write_list("zahl", "class: 7\n")
  vim.fn.mkdir(root .. "/_list-ohne-datei", "p")

  eq(
    vim.tbl_contains(contract.CAPABILITIES, "checklist_class"),
    true,
    "the capability is announced"
  )

  ---@param method string
  ---@param params? table
  ---@return table
  local function call(method, params)
    local text = api.call(
      method,
      params and vim.json.encode({ params = params }) or nil,
      { root = root, today = F.TODAY }
    )
    return vim.json.decode(text)
  end

  -- every list has `class` in `tasks.checklists`: the raw value, `internal` for a missing key, never absent
  local by_id = {}
  for _, item in ipairs(call("checklists").items) do
    by_id[item.id] = item
    eq(type(item.class), "string", item.id .. " carries a class")
  end
  eq(by_id["_list-offen"].class, "public")
  eq(by_id["_list-ohne"].class, "internal", "a missing key reads internal")
  eq(by_id["_list-leer"].class, "", "an empty value is not made prettier")
  eq(by_id["_list-fremd"].class, "Geheim", "an unknown value is handed on as written")
  eq(by_id["_list-zahl"].class, "7", "a number is its text")
  eq(by_id["_list-ohne-datei"].class, "internal", "a folder without its list.md reads internal")

  -- and in `tasks.checklist`
  eq(call("checklist", { id = "_list-offen" }).list.class, "public")
  eq(call("checklist", { id = "_list-ohne" }).list.class, "internal")
  eq(call("checklist", { id = "_list-fremd" }).list.class, "Geheim")

  -- no operation writes it
  local function run(list)
    local doc, err = ops.run({ ops = list }, { root = root, today = F.TODAY })
    eq(doc and doc.kind, "tasks.result", vim.inspect(err))
    return doc.results
  end
  local function head_of(slug)
    local text = H.read(root .. "/_list-" .. slug .. "/list.md")
    return (text:match("^%-%-%-\n(.-)\n%-%-%-")) or ""
  end
  local made = run({ { op = "checklist_new", title = "Neu angelegt" } })[1]
  eq(made.ok, true, vim.inspect(made))
  local lacks_class = head_of(made.id:gsub("^_list%-", ""))
  ok(not lacks_class:find("class", 1, true), "checklist_new sets no class: " .. lacks_class)
  eq(by_id["_list-offen"].class, "public")
  local renamed = run({ { op = "checklist_set", id = "_list-offen", title = "Umbenannt" } })[1]
  eq(renamed.ok, true, vim.inspect(renamed))
  has(H.read(root .. "/_list-offen/list.md"), "class: public")
  local entry = run({ { op = "entry_add", list = "_list-offen", title = "Ein Eintrag" } })[1]
  eq(entry.ok, true, vim.inspect(entry))
  run({ { op = "entry_set", id = entry.id, title = "Anders" } })
  has(H.read(root .. "/_list-offen/list.md"), "class: public")
  eq(
    head_of("fremd"):find("class: Geheim", 1, true) ~= nil,
    true,
    "an unknown class stays through the reading"
  )
  eq(
    call("checklist", { id = "_list-offen" }).list.class,
    "public",
    "still public after the writes"
  )

  -- check: a value outside public / internal / private is a warning; a missing key and a known word are fine
  local findings = assert(check.run({ root = root })).findings
  local bad = {}
  for _, f in ipairs(findings) do
    if f.code == "checklist-bad-class" then
      bad[#bad + 1] = f.message
    end
  end
  eq(#bad, 3, "the empty, the unknown and the numeric class: " .. vim.inspect(bad))
  for _, m in ipairs(bad) do
    has(m, "none of public, internal, private")
  end

  -- a broken `list.md` is never "no key" (an open list for a client that gates on the class): it reads as an empty
  -- class and `check` warns; only a missing file or a cleanly read head without the key is `internal`
  local function raw_list(slug, text)
    H.write(root .. "/_list-" .. slug .. "/list.md", text)
  end
  raw_list("kaputt-offen", "---\ntitle: x\nclass: private\n")
  raw_list("grossschrift", "---\ntitle: x\nClass: private\n---\n")
  raw_list("eingerueckt", "---\ntitle: x\n class: private\n---\n")
  raw_list("bom-crlf", "\239\187\191---\r\ntitle: x\r\nclass: private\r\n---\r\n")
  raw_list("bom-crlf-ohne", "\239\187\191---\r\ntitle: x\r\n---\r\n")
  raw_list("ohne-kopf", "no frontmatter at all\n")
  raw_list("nicht-lesbar", "---\ntitle: x\nclass: public\n---\n")
  local fsio = require("tasks_nvim.fsio")
  local plain_read = fsio.read
  fsio.read = function(path, known)
    if path:find("_list-nicht-lesbar", 1, true) then
      return nil, "stub: not readable"
    end
    return plain_read(path, known)
  end
  local lists_by_id = {}
  local lists_ok, lists_err = pcall(function()
    for _, l in ipairs(require("tasks_nvim.checklist").lists(root)) do
      lists_by_id[l.id] = l
    end
  end)
  fsio.read = plain_read
  ok(lists_ok, tostring(lists_err))
  eq(
    lists_by_id["_list-kaputt-offen"].class,
    "",
    "a head without its end is no `private`, no `internal`"
  )
  eq(lists_by_id["_list-grossschrift"].class, "", "`Class:` is a broken key, not a missing one")
  eq(lists_by_id["_list-eingerueckt"].class, "", "` class:` is a broken key, not a missing one")
  eq(lists_by_id["_list-bom-crlf"].class, "private", "a BOM and CRLF read like plain text")
  eq(
    lists_by_id["_list-bom-crlf-ohne"].class,
    "internal",
    "a clean head without the key is internal"
  )
  eq(
    lists_by_id["_list-ohne-kopf"].class,
    "internal",
    "a file without a head says nothing: internal"
  )
  eq(lists_by_id["_list-nicht-lesbar"].class, "", "an unreadable file is not an open list")
  for _, id in ipairs({
    "_list-kaputt-offen",
    "_list-grossschrift",
    "_list-eingerueckt",
    "_list-nicht-lesbar",
  }) do
    eq(lists_by_id[id].class_set, true, id .. ": the key must be taken as there")
  end
  local broken = {}
  fsio.read = function(path, known)
    if path:find("_list-nicht-lesbar", 1, true) then
      return nil, "stub: not readable"
    end
    return plain_read(path, known)
  end
  local run_ok, run_err = pcall(function()
    for _, f in ipairs(assert(check.run({ root = root })).findings) do
      if f.code == "checklist-bad-class" then
        broken[#broken + 1] = f.message
      end
    end
  end)
  fsio.read = plain_read
  ok(run_ok, tostring(run_err))
  eq(#broken, 7, "the three of before and the four broken ones: " .. vim.inspect(broken))
end
