-- TESTS/tasks_contract_task_tree_spec.lua -- the learning tree of an open task in the contract (capability `task_tree`,
-- `tasks.task_tree`): the points as `tasks.path` has them, the version of the file as the `if_match` of a write with the
-- task as the container, a task without the section, the refusals, and a `rev` that follows the file. The documents
-- themselves are the goldens `task-tree` and `task-tree-none`.
-- @scans-data: the folders it lists are the fixture vault in the temp folder

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local api = require("tasks_nvim.api")
  local ops_mod = require("tasks_nvim.ops")

  local root = F.vault(H)
  local function call(method, params)
    local text = api.call(method, { params = params or {} }, { root = root, today = F.TODAY })
    local doc = vim.json.decode(text)
    return doc, doc.kind == "tasks.error" and doc.code or nil
  end

  local hello = call("hello")
  ok(vim.tbl_contains(hello.capabilities, "task_tree"))

  local dir = root .. "/lib.nvim/ROADMAP/tasks"
  vim.fn.mkdir(dir, "p")
  H.write(
    dir .. "/lernstoff.md",
    table.concat({
      "---",
      "title: Lernstoff",
      "status: open",
      "created: 2026-01-01",
      "updated: 2026-01-05",
      "---",
      "",
      "Text above the tree.",
      "",
      "## Lernpunkte",
      "",
      "- [ ] Tabellen {#tabellen}",
      "  - [ ] Metatabellen {#meta}",
      "  - [x] Referenz",
      "",
    }, "\n")
  )
  H.write(
    dir .. "/ohne-baum.md",
    "---\ntitle: Ohne Baum\nstatus: open\ncreated: 2026-01-02\nupdated: 2026-01-02\n---\n\nNur Text.\n"
  )

  -- the tree of the section, the points as `tasks.path` has them
  local one = call("task_tree", { id = "lib.nvim/lernstoff" })
  eq(one.kind, "tasks.task_tree")
  eq(one.id, "lib.nvim/lernstoff")
  eq(one.title, "Lernstoff")
  eq(one.has_tree, true)
  eq(#one.nodes, 3)
  eq(one.nodes[1].key, "tabellen")
  eq(one.nodes[1].children, 2)
  eq(one.nodes[2].parent, 1)
  eq(one.nodes[2].derived, "open")
  eq(one.nodes[3].derived, "learned")
  eq(one.progress.learned, 1)
  eq(one.progress.open, 1)
  eq(one.tree_problems, {})
  ok(one.etag:find("^sha256:"), one.etag)

  -- no section: no tree, no error
  local none = call("task_tree", { id = "lib.nvim/ohne-baum" })
  eq(none.kind, "tasks.task_tree")
  eq(none.has_tree, false)
  eq(none.nodes, {})
  eq(none.progress.total, 0)

  -- a point promoted on: the XP of its task count as in a path (`xp`, where they come from), and the title is clipped
  H.write(
    dir .. "/weiter.md",
    table.concat({
      "---",
      "title: " .. string.rep("W", 600),
      "status: open",
      "xp: 30",
      "created: 2026-01-02",
      "updated: 2026-01-02",
      "---",
      "",
      "Text.",
      "",
    }, "\n")
  )
  H.write(
    dir .. "/uebergabe.md",
    table.concat({
      "---",
      "title: Uebergabe",
      "status: open",
      "created: 2026-01-01",
      "updated: 2026-01-05",
      "---",
      "",
      "## Lernpunkte",
      "",
      "- [ ] Weiter -> lib.nvim/weiter {#weiter}",
      "",
    }, "\n")
  )
  local promoted = call("task_tree", { id = "lib.nvim/uebergabe" })
  eq(promoted.nodes[1].promoted, "lib.nvim/weiter")
  eq(promoted.nodes[1].xp, 30, "the XP of the task the arrow names")
  eq(promoted.nodes[1].xp_from, "task")
  ok(promoted.xp ~= nil, "the tree has XP")
  local weiter = call("task_tree", { id = "lib.nvim/weiter" })
  ok(
    vim.fn.strchars(weiter.title) <= require("tasks_nvim.contract").LIMITS.title,
    "the title is clipped"
  )

  -- the refusals: a task that is not there, a path (not a task), a malformed id
  local _, missing = call("task_tree", { id = "lib.nvim/nope" })
  eq(missing, "not_found")
  local _, bad = call("task_tree", { id = "no-slash" })
  eq(bad, "invalid_argument")
  local _, noid = call("task_tree", {})
  eq(noid, "invalid_argument")

  -- the version: a point is written on the version that was read with the task as the container, a change between is
  -- a conflict
  local function node_set(etag)
    local res = assert(ops_mod.run({
      ops = {
        {
          op = "node_set",
          id = "lib.nvim/lernstoff",
          point = "meta",
          state = "learned",
          if_match = etag,
        },
      },
    }, { root = root, today = F.TODAY }))
    return res.results[1]
  end
  local first = node_set(one.etag)
  eq(first.outcome, "changed", "written on the version read")
  -- the entry carries the way back: the state the point had, on the version the write left
  eq(first.inverse.op, "node_set")
  eq(first.inverse.id, "lib.nvim/lernstoff")
  eq(first.inverse.point, "meta")
  eq(first.inverse.state, "open")
  eq(first.inverse.if_match, first.etag_after)
  local stale = node_set(one.etag)
  eq(stale.ok, false)
  eq(stale.error.code, "conflict", "the file changed since it was read")

  -- the rev follows the file: the point ticked is a new rev, a new etag and a new count
  local after = call("task_tree", { id = "lib.nvim/lernstoff" })
  ok(after.rev ~= one.rev, "a write is a new rev")
  ok(after.etag ~= one.etag, "and a new version of the file")
  eq(after.progress.learned, 2)
  eq(after.nodes[2].derived, "learned")
  eq(call("task_tree", { id = "lib.nvim/lernstoff" }).rev, after.rev, "unchanged: the same rev")

  -- the inverse puts the point back; the tree reads as before
  local back =
    assert(ops_mod.run({ ops = { first.inverse } }, { root = root, today = F.TODAY })).results[1]
  eq(back.outcome, "changed")
  local restored = call("task_tree", { id = "lib.nvim/lernstoff" })
  eq(restored.nodes[2].derived, "open")
  eq(restored.progress.learned, 1)

  -- a task that is no open path or task is refused as before, with a word that names both
  local refused = assert(ops_mod.run({
    ops = { { op = "node_set", id = "lib.nvim/nope", point = "meta", state = "learned" } },
  }, { root = root, today = F.TODAY })).results[1]
  eq(refused.ok, false)
  eq(refused.error.code, "not_found")
end
