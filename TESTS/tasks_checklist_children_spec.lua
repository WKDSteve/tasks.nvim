-- TESTS/tasks_checklist_children_spec.lua -- what an entry does with the entries below it (capability `entry_children`):
-- `tasks.checklist` counts them (`children`, `children_open`, over the whole list); `entry_promote` refuses an entry
-- with children unless `children` says take (they go into the task as points and leave the list) or keep (they stay,
-- one level up); a point of an entry's text becomes an entry nested under it (`entry_from_item`) and goes back
-- (`entry_to_item`), each the inverse of the other.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local checklist = require("tasks_nvim.checklist")
  local contract = require("tasks_nvim.contract")
  local ops = require("tasks_nvim.ops")

  local root = F.vault(H)
  local uploads = H.tmpdir() .. "/uploads"
  vim.fn.mkdir(uploads, "p")

  local function one(op)
    local doc, err = ops.run(
      { ops = { op } },
      { root = root, today = F.TODAY, attach = { upload_dir = uploads } }
    )
    eq(doc and doc.kind, "tasks.result", vim.inspect(err))
    return doc.results[1]
  end

  ---A new list with entries `names` (the first the oldest), nested by `under` (name -> name of its parent).
  ---@return string list, table<string, string> id
  local function make(title, names, under)
    local made = one({ op = "checklist_new", title = title })
    eq(made.ok, true, vim.inspect(made))
    local id = {}
    for i, name in ipairs(names) do
      local r = one({
        op = "entry_add",
        list = made.id,
        title = name,
        fields = { created = ("2026-02-%02dT08:00:00Z"):format(i) },
      })
      eq(r.ok, true, vim.inspect(r))
      id[name] = r.id
    end
    for child, parent in pairs(under or {}) do
      eq(one({ op = "entry_set", id = id[child], parent = id[parent] }).ok, true)
    end
    return made.id, id
  end

  local function body_of(entry_id)
    return assert(checklist.find(entry_id, root)).body
  end
  local function exists(entry_id)
    return checklist.find(entry_id, root) ~= nil
  end

  -- ── the count ──────────────────────────────────────────────────────────────
  do
    local list, id = make("Zählen", { "P", "C1", "C2", "G" }, { C1 = "P", C2 = "P", G = "C1" })
    eq(one({ op = "entry_set", id = id.C2, done = true }).ok, true)
    local doc = assert(contract.checklist({ id = list }, { root = root }))
    local by = {}
    for _, item in ipairs(doc.items) do
      by[item.title] = item
    end
    eq(by.P.children, 3, "every level below P")
    eq(by.P.children_open, 2, "C2 is ticked")
    eq(by.C1.children, 1)
    eq(by.C1.children_open, 1)
    eq(by.G.children, nil, "no children: absent")
    -- a filter does not hide that a child is still open
    doc = assert(contract.checklist({ id = list, state = "done" }, { root = root }))
    eq(#doc.items, 1)
    eq(doc.items[1].title, "C2")
    doc = assert(contract.checklist({ id = list, q = "P" }, { root = root }))
    eq(doc.items[1].children_open, 2, "counted over the whole list")
    ok(vim.tbl_contains(contract.CAPABILITIES, "entry_children"), "capability entry_children")
  end

  -- ── promote with children ──────────────────────────────────────────────────
  do
    local _, id = make("Befördern", { "P", "C1", "C2", "G" }, { C1 = "P", C2 = "P", G = "C1" })
    eq(one({ op = "entry_set", id = id.C2, done = true, body = "notes of C2" }).ok, true)
    eq(one({ op = "entry_set", id = id.G, tags = { "x" } }).ok, true)
    local refused = one({ op = "entry_promote", id = id.P, area = "lib.nvim" })
    eq(refused.ok, false, "an entry with children needs children=")
    has(refused.error.message, "children=take")
    eq(one({ op = "entry_promote", id = id.P, area = "lib.nvim", children = "maybe" }).ok, false)

    local r = one({ op = "entry_promote", id = id.P, area = "lib.nvim", children = "take" })
    eq(r.ok, true, vim.inspect(r))
    eq(r.left, nil, "nothing left behind")
    for _, name in ipairs({ "P", "C1", "C2", "G" }) do
      eq(exists(id[name]), false, name .. " left the list")
    end
    local text = assert(io.open(root .. "/" .. r.file, "rb")):read("*a")
    has(
      text,
      "- [x] C2\n  notes of C2\n- [ ] C1\n  - [ ] G #x",
      "the children as points in the list's order (newest first), nested, with text and tags"
    )
  end
  do
    local _, id = make("Behalten", { "Top", "P", "C1", "G" }, { P = "Top", C1 = "P", G = "C1" })
    local r = one({ op = "entry_promote", id = id.P, area = "lib.nvim", children = "keep" })
    eq(r.ok, true, vim.inspect(r))
    eq(exists(id.P), false)
    local _, top = checklist.split_id(id.Top)
    local _, c1 = checklist.split_id(id.C1)
    eq(assert(checklist.find(id.C1, root)).parent, top, "C1 moves up under P's parent")
    eq(assert(checklist.find(id.G, root)).parent, c1, "G stays under C1")
  end
  do
    local _, id = make("Anhang", { "P", "C" }, { C = "P" })
    H.write(uploads .. "/abc", "a note")
    local att = one({ op = "attach", id = id.C, from = "upload", upload = "abc", name = "a.txt" })
    eq(att.ok, true, vim.inspect(att))
    eq(assert(checklist.find(id.C, root)).folder, true, "C has attachments now")
    local r = one({ op = "entry_promote", id = id.P, area = "lib.nvim", children = "take" })
    eq(r.ok, false, "a child with attachments is not made a point")
    has(r.error.message, "attachments")
    eq(exists(id.P), true, "nothing changed")
    eq(
      one({ op = "entry_to_item", id = assert(checklist.find(id.C, root)).id }).ok,
      false,
      "nor put back into the text"
    )
  end

  -- ── a point of the text and back ───────────────────────────────────────────
  do
    local _, id = make("Punkte", { "P" })
    local text =
      "Intro\n\n- [ ] first\n- [x] second #tag\n  more of second\n\n  and more\n- third\n\nOutro"
    eq(one({ op = "entry_set", id = id.P, body = text }).ok, true)
    local page =
      assert(contract.checklist({ id = assert(checklist.find(id.P, root)).list }, { root = root }))
    eq(page.items[1].points, { "first", "second #tag", "third" }, "the document names the points")
    local items = checklist.items(text)
    eq(#items, 3)
    eq(items[2].title, "second #tag")
    eq(items[2].done, true)
    eq(items[2].body, "more of second\n\nand more")
    eq(items[3].checkbox, false)

    local r = one({ op = "entry_from_item", id = id.P, item = 2 })
    eq(r.ok, true, vim.inspect(r))
    eq(r.from, id.P)
    local child = assert(checklist.find(r.id, root))
    local _, pslug = checklist.split_id(id.P)
    eq(child.parent, pslug, "nested right under the entry")
    eq(child.title, "second")
    eq(child.tags, { "tag" })
    ok(child.done ~= nil, "ticked")
    eq(child.body, "more of second\n\nand more")
    eq(body_of(id.P), "Intro\n\n- [ ] first\n- third\n\nOutro", "the point left the text")

    -- the inverse puts it back where it stood
    eq(r.inverse.op, "entry_to_item")
    local back = one(r.inverse)
    eq(back.ok, true, vim.inspect(back))
    eq(exists(r.id), false, "the entry is gone")
    eq(
      body_of(id.P),
      "Intro\n\n- [ ] first\n- [x] second #tag\n  more of second\n\n  and more\n- third\n\nOutro"
    )
    -- and its inverse makes the entry again
    eq(back.inverse.op, "entry_from_item")
    eq(back.inverse.item, 2)

    eq(one({ op = "entry_from_item", id = id.P, item = 9 }).ok, false, "no ninth point")
  end
  do
    local _, id = make("Zurück", { "P", "C", "Solo" }, { C = "P" })
    eq(one({ op = "entry_set", id = id.P, body = "Some words." }).ok, true)
    eq(
      one({ op = "entry_to_item", id = id.Solo }).ok,
      false,
      "an entry at the top has no text to go to"
    )
    local r = one({ op = "entry_to_item", id = id.C })
    eq(r.ok, true, vim.inspect(r))
    eq(r.id, id.P)
    eq(body_of(id.P), "Some words.\n\n- C", "a plain point after the text")
    eq(exists(id.C), false)
  end
  do
    local _, id = make("Tiefe", { "P", "C", "G" }, { C = "P", G = "C" })
    local r = one({ op = "entry_to_item", id = id.C })
    eq(r.ok, false, "an entry with children stays")
    has(r.error.message, "below it")
  end
end
