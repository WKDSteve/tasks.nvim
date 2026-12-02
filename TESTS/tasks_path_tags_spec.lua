-- TESTS/tasks_path_tags_spec.lua -- the `tags:` of a learning path in the contract: `tasks.paths` and `tasks.path` carry
-- them (capability `path_tags`), only when the file has some, in the order of the file; a `path_set` of the tags shows in
-- the next read, and an emptied list takes the field away again.
-- @scans-data: the spec lists its fixture vault in the temp folder only

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local api = require("tasks_nvim.api")
  local ops_mod = require("tasks_nvim.ops")

  local root = F.vault(H)
  local A = "lib.nvim"
  local BODY = "\n## Lernpunkte\n\n- [ ] Eins {#eins}\n"
  local function put(slug, head)
    H.write(
      root .. "/" .. A .. "/ROADMAP/paths/" .. slug .. ".md",
      "---\n" .. head .. "---\n" .. BODY
    )
  end
  put("mit-tags", "title: Mit Tags\nstatus: doing\ntags: [on-workstation, rust]\n")
  put("ohne-tags", "title: Ohne Tags\nstatus: doing\n")
  put("leere-tags", "title: Leere Tags\nstatus: doing\ntags: []\n")
  put("doppelt", "title: Doppelt\nstatus: doing\ntags: [rust, rust, lua]\n")
  put("fertig", "title: Fertig\nstatus: doing\ntags: [on-workstation]\n")

  local function call(method, params)
    local text = api.call(method, { params = params or {} }, { root = root, today = F.TODAY })
    return vim.json.decode(text)
  end
  local function by_id(items, id)
    for _, e in ipairs(items) do
      if e.id == id then
        return e
      end
    end
  end

  ok(vim.tbl_contains(call("hello").capabilities, "path_tags"), "capability path_tags")

  -- a path with tags names them, in the order of the file; one without (or with an empty list) has no field
  local items = call("paths").items
  eq(by_id(items, A .. "/mit-tags").tags, { "on-workstation", "rust" }, "tasks.paths")
  eq(by_id(items, A .. "/ohne-tags").tags, nil, "no tags: no field")
  eq(by_id(items, A .. "/leere-tags").tags, nil, "an empty list: no field")
  eq(call("path", { id = A .. "/mit-tags" }).path.tags, { "on-workstation", "rust" }, "tasks.path")
  eq(call("path", { id = A .. "/ohne-tags" }).path.tags, nil, "tasks.path without tags")

  -- a write of the tags shows in the next read, an emptied list takes the field away
  local function set(patch)
    local doc, err = ops_mod.run(
      { ops = { { op = "path_set", id = A .. "/ohne-tags", patch = patch } } },
      { root = root, today = F.TODAY }
    )
    assert(doc, vim.inspect(err))
    return doc.results[1]
  end
  local res = set({ tags = { "not-on-workstation" } })
  eq(res.outcome, "changed", vim.inspect(res))
  eq(
    call("path", { id = A .. "/ohne-tags" }).path.tags,
    { "not-on-workstation" },
    "read after the write"
  )
  res = set({ tags = vim.NIL })
  eq(res.outcome, "changed", vim.inspect(res))
  eq(call("path", { id = A .. "/ohne-tags" }).path.tags, nil, "the field is gone after null")

  -- the file says what it says: a repeated tag stays (as the file has it; `check` is the place to flag it)
  eq(
    by_id(call("paths").items, A .. "/doppelt").tags,
    { "rust", "rust", "lua" },
    "repeated tags as in the file"
  )

  -- a finished path (read from the Backlog with include_done) carries its tags as an open one does
  local closed, cerr = ops_mod.run(
    { ops = { { op = "path_close", id = A .. "/fertig" } } },
    { root = root, today = F.TODAY }
  )
  assert(closed, vim.inspect(cerr))
  eq(closed.results[1].outcome, "closed", vim.inspect(closed.results[1]))
  eq(by_id(call("paths").items, A .. "/fertig"), nil, "not among the open paths")
  eq(
    by_id(call("paths", { include_done = true }).items, A .. "/fertig").tags,
    { "on-workstation" },
    "include_done"
  )
end
