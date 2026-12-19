-- TESTS/tasks_relinked_report_spec.lua -- `done`, `reopen`, `move_area` of `tasks-ops/1` say how many links of other
-- files they mended (`relinked { links, files }`, only when there were some), and the CLI says it in one line after
-- `done`, `reopen` and `folderize`.
-- @scans-data: the spec lists its fixture vault in the temp folder only

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has, lacks = H.eq, H.ok, H.has, H.lacks
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local cli = require("tasks_nvim.cli")
  local mutate = require("tasks_nvim.mutate")
  local ops = require("tasks_nvim.ops")

  local root = F.vault(H)
  local o = { root = root, today = F.TODAY }
  local A = "lib.nvim"
  local function new(title, body)
    local made = assert(mutate.new(A, vim.tbl_extend("force", o, { title = title })))
    if body then
      H.write(made.path, H.read(made.path) .. body)
    end
    return made
  end
  local function run(argv)
    local out, err = {}, {}
    vim.list_extend(argv, { "--vault=" .. root, "--today=" .. F.TODAY })
    local code = cli.run(argv, {
      out = function(t)
        out[#out + 1] = t
      end,
      err = function(t)
        err[#err + 1] = t
      end,
    })
    return { code = code, out = table.concat(out, "\n"), err = table.concat(err, "\n") }
  end
  local function door(op)
    local doc = assert(ops.run({ ops = { op } }, o))
    return doc.results[1]
  end

  local function confirm_of(id)
    local task = assert(require("tasks_nvim.scan").find(id, { root = root }))
    return mutate.confirm_token(id, require("tasks_nvim.fsio").etag(H.read(task.path)))
  end

  -- the figure of an entry as a plain table (the entry holds a json object with a metatable)
  local function figure(entry)
    local r = entry.relinked
    return r and { links = r.links, files = r.files } or nil
  end

  -- the CLI: a task that another file links
  local x = new("Ziel")
  new("Nachbar", ("\n[Ziel](%s.md)\n"):format(x.slug))
  local r = run({ "done", x.id, "--no-next" })
  eq(r.code, 0, r.err)
  has(r.out, "relinked\t1 link(s) in 1 file(s)")
  r = run({ "reopen", x.id })
  eq(r.code, 0, r.err)
  has(r.out, "relinked\t1 link(s) in 1 file(s)")
  r = run({ "folderize", x.id })
  eq(r.code, 0, r.err)
  has(r.out, "relinked\t1 link(s) in 1 file(s)")

  -- a task nobody links: no line
  local lone = new("Allein")
  r = run({ "done", lone.id, "--no-next" })
  eq(r.code, 0, r.err)
  lacks(r.out, "relinked")

  -- the write door: the entries carry the figure
  local y = new("Ziel zwei")
  new("Nachbar zwei", ("\n[Ziel](%s.md)\n"):format(y.slug))
  local moved = door({ op = "move_area", id = y.id, to_area = "cascade.nvim" })
  ok(moved.ok, vim.inspect(moved))
  eq(figure(moved), { links = 1, files = 1 })
  local back = door({ op = "move_area", id = moved.new_id, to_area = A })
  eq(figure(back), { links = 1, files = 1 })
  local finished = door({ op = "done", id = y.id, confirm = confirm_of(y.id) })
  ok(finished.ok, vim.inspect(finished))
  eq(figure(finished), { links = 1, files = 1 })
  local reopened = door({ op = "reopen", id = y.id })
  eq(figure(reopened), { links = 1, files = 1 })
  local lone2 = new("Noch allein")
  local alone = door({ op = "done", id = lone2.id, confirm = confirm_of(lone2.id) })
  ok(alone.ok, vim.inspect(alone))
  eq(alone.relinked, nil, "no link mended: no field")
end
