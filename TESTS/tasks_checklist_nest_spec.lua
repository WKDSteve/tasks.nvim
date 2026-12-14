-- TESTS/tasks_checklist_nest_spec.lua -- entries nested under others in a checklist (`checklist.tree`, `parent` of
-- `checklist.set`, the operation `entry_set` with `parent`): a child stands right below its parent in the tree, among its
-- siblings in the list's order; indent and outdent, a loop and too deep a tree refused; a parent that is gone puts its
-- children at the top; the document carries `parent` and `depth`; the inverses (of `entry_set` and of `entry_delete`)
-- bring the nesting back; `entry_relist` leaves the parent behind.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local checklist = require("tasks_nvim.checklist")
  local contract = require("tasks_nvim.contract")
  local ops = require("tasks_nvim.ops")

  local root = F.vault(H)

  ---@param list table[]
  ---@return table[] results
  local function run(list)
    local doc, err = ops.run({ ops = list }, { root = root, today = F.TODAY })
    eq(doc and doc.kind, "tasks.result", vim.inspect(err))
    return doc.results
  end
  local function one(op)
    return run({ op })[1]
  end

  local made = one({ op = "checklist_new", title = "Baum" })
  eq(made.ok, true, vim.inspect(made))
  local list = made.id
  local id = {}
  for i, name in ipairs({ "A", "B", "C", "D" }) do
    local r = one({
      op = "entry_add",
      list = list,
      title = name,
      fields = { created = ("2026-02-0%dT08:00:00Z"):format(i) },
    })
    eq(r.ok, true, vim.inspect(r))
    id[name] = r.id
  end

  ---The list as the tree shows it: "title@depth" in order.
  ---@return string
  local function shape()
    local ordered, depth = checklist.tree((checklist.entries(root, list)))
    return table.concat(
      vim.tbl_map(function(e)
        return e.title .. "@" .. depth[e.id]
      end, ordered),
      " "
    )
  end

  -- without a parent the tree is the list's order: the newest first
  eq(shape(), "D@0 C@0 B@0 A@0", "a list without nesting")

  -- indent: B under C (the entry above it), A under C too; C stands with its children below it
  local r = one({ op = "entry_set", id = id.B, parent = id.C })
  eq(r.ok, true, vim.inspect(r))
  eq(r.inverse.parent, "", "the way back puts it on top again")
  eq(one({ op = "entry_set", id = id.A, parent = id.C }).ok, true)
  eq(shape(), "D@0 C@0 B@1 A@1", "the children right below their parent, in the list's order")

  -- a second level: A under B; the slug names the parent as well as the id
  local _, aslug = checklist.split_id(id.A)
  local _, bslug = checklist.split_id(id.B)
  eq(one({ op = "entry_set", id = id.A, parent = bslug }).ok, true)
  eq(shape(), "D@0 C@0 B@1 A@2", "two levels")
  eq(assert(checklist.find(id.A, root)).parent, bslug, "the file holds the parent's slug")

  -- a loop is refused: C under its grandchild A
  local loop = one({ op = "entry_set", id = id.C, parent = id.A })
  eq(loop.ok, false, vim.inspect(loop))
  eq(loop.error.code, "invalid_argument")
  has(loop.error.message, "own child")
  -- itself, an entry that is not there, another list
  eq(one({ op = "entry_set", id = id.C, parent = id.C }).error.code, "invalid_argument")
  eq(one({ op = "entry_set", id = id.C, parent = list .. "/nicht-da" }).error.code, "not_found")
  eq(
    one({ op = "entry_set", id = id.C, parent = "_list-andere/20260101-080000-x" }).error.code,
    "invalid_argument"
  )

  -- the document: the tree with parent and depth
  local doc = assert(contract.checklist({ id = list }, { root = root }))
  local got = {}
  for _, item in ipairs(doc.items) do
    got[#got + 1] = ("%s@%d<%s"):format(item.title, item.depth, tostring(item.parent))
  end
  eq(
    table.concat(got, " "),
    ("D@0<nil C@0<nil B@1<%s A@2<%s"):format(id.C, id.B),
    "the document holds the tree"
  )
  -- filtered: a child whose parent is filtered out stands at the top of the page
  local only_a = assert(contract.checklist({ id = list, q = "A" }, { root = root }))
  eq(#only_a.items, 1)
  eq(only_a.items[1].depth, 0, "its parent is not on the page")
  eq(only_a.items[1].parent, nil)

  -- outdent: B to the top takes its child along
  local out = one({ op = "entry_set", id = id.B, parent = "" })
  eq(out.ok, true, vim.inspect(out))
  eq(out.inverse.parent, id.C, "the way back nests it under C again")
  eq(shape(), "D@0 C@0 B@0 A@1", "B at the top, A still below it")
  eq(one(out.inverse).ok, true, "the inverse")
  eq(shape(), "D@0 C@0 B@1 A@2", "the inverse brings the nesting back")

  -- too deep: a chain of MAX_DEPTH + 1 levels is refused at the last step
  local chain = { id.D }
  for i = 1, checklist.MAX_DEPTH do
    local e = one({
      op = "entry_add",
      list = list,
      title = "T" .. i,
      fields = { created = ("2026-03-%02dT08:00:00Z"):format(i) },
    })
    chain[#chain + 1] = e.id
  end
  for i = 2, checklist.MAX_DEPTH do
    eq(one({ op = "entry_set", id = chain[i], parent = chain[i - 1] }).ok, true, "level " .. i)
  end
  local deep = one({ op = "entry_set", id = chain[#chain], parent = chain[#chain - 1] })
  eq(deep.ok, true, "the last allowed level")
  local deeper = one({ op = "entry_set", id = id.C, parent = chain[#chain] })
  eq(deeper.ok, false, "one level more is refused")
  has(deeper.error.message, "deeper than")

  -- deleted parent: its child stands at the top; the inverse of the delete makes it again with its own parent
  local del = one({ op = "entry_delete", id = id.B })
  eq(del.ok, true, vim.inspect(del))
  eq(
    del.inverse.fields.parent,
    (select(2, checklist.split_id(id.C))),
    "the delete's inverse keeps the parent"
  )
  ok(
    shape():find("A@0", 1, true) ~= nil,
    "A stands at the top once its parent is gone: " .. shape()
  )
  eq(one(del.inverse).ok, true, "the delete undone")
  ok(shape():find("C@0 B@1 A@2", 1, true) ~= nil, "B is back under C, A under B: " .. shape())

  -- relist: the entry leaves its parent behind
  local other = one({ op = "checklist_new", title = "Ablage" })
  local moved = one({ op = "entry_relist", id = id.A, list = other.id })
  eq(moved.ok, true, vim.inspect(moved))
  eq(assert(checklist.find(moved.id, root)).parent, nil, "no parent in the new list")
  eq(aslug, (select(2, checklist.split_id(moved.id))), "it keeps its slug")

  -- a parent written by hand that loops: both still show, at the top first
  local loop_list = one({ op = "checklist_new", title = "Schleife" }).id
  local x = one({
    op = "entry_add",
    list = loop_list,
    title = "X",
    fields = { created = "2026-02-01T08:00:00Z" },
  })
  local y = one({
    op = "entry_add",
    list = loop_list,
    title = "Y",
    fields = { created = "2026-02-02T08:00:00Z" },
  })
  local function set_parent_by_hand(entry_id, parent_id)
    local e = assert(checklist.find(entry_id, root))
    local fh = assert(io.open(e.path, "rb"))
    local text = fh:read("*a")
    fh:close()
    text = text:gsub(
      "\ncreated:",
      "\nparent: " .. select(2, checklist.split_id(parent_id)) .. "\ncreated:"
    )
    fh = assert(io.open(e.path, "wb"))
    fh:write(text)
    fh:close()
  end
  set_parent_by_hand(x.id, y.id)
  set_parent_by_hand(y.id, x.id)
  local ordered, depth = checklist.tree((checklist.entries(root, loop_list)))
  eq(#ordered, 2, "no entry of a loop is lost")
  eq(depth[ordered[1].id], 0, "the first of the loop stands at the top")
  eq(depth[ordered[2].id], 1, "the other below it")
end
