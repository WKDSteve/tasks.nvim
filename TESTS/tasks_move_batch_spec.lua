-- TESTS/tasks_move_batch_spec.lua -- several `move_area` in one request whose tasks name or link to each other: a move
-- writes to the files of the others, and that is no change behind the caller's back. A change of somebody else still
-- is one. The way back (the inverses, last first) works too, in one request and in two.
-- @scans-data (what it lists is a fixture vault in a temp folder)

---@diagnostic disable: need-check-nil
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local ops = require("tasks_nvim.ops")
  local fsio = require("tasks_nvim.fsio")
  local A, B = "lib.nvim", "cascade.nvim"
  local N = 4

  local function slug(i)
    return ("t%02d"):format((i - 1) % N + 1)
  end
  local function file(root, area, s)
    return root .. "/" .. area .. "/ROADMAP/tasks/" .. s .. ".md"
  end

  -- the text without what a move there and back leaves: `updated`, and a list of one written without its brackets
  local function plain(root, s)
    local text = fsio.read(file(root, A, s)):gsub("updated: [^\n]*\n", "")
    return (text:gsub("(\n%l[%l_]*: )%[([^%],\n]*)%]\n", "%1%2\n"))
  end

  ---@param names fun(i: integer): { meta?: table[], body?: string }
  local function vault_of(names)
    local root = F.vault(H)
    for i = 1, N do
      local t = names(i)
      F.task(H, root, A, slug(i), F.meta("Task " .. i, "open", t.meta or {}), t.body)
    end
    return root
  end
  local function etag(root, area, s)
    return fsio.etag((assert(fsio.read(file(root, area, s)))))
  end
  local function request(root)
    local list = {}
    for i = 1, N do
      list[i] = {
        op = "move_area",
        id = A .. "/" .. slug(i),
        to_area = B,
        if_match = etag(root, A, slug(i)),
      }
    end
    return list
  end
  local function run(root, list)
    return assert(ops.run({ ops = list }, { root = root, today = F.TODAY }))
  end
  local function outcomes(doc)
    return vim.tbl_map(function(e)
      return e.ok and e.outcome or (e.error.code .. ": " .. e.error.message)
    end, doc.results)
  end
  local moved = {}
  for i = 1, N do
    moved[i] = "moved"
  end
  local function back(doc)
    local list = {}
    for i = #doc.results, 1, -1 do
      list[#list + 1] = doc.results[i].inverse
    end
    return list
  end

  local function link(i)
    return { body = ("\nSee [x](%s.md).\n"):format(slug(i)) }
  end
  local shapes = {
    ["blocked_by the next"] = function(i)
      return i < N and { meta = { { "blocked_by", "[" .. A .. "/" .. slug(i + 1) .. "]" } } } or {}
    end,
    ["a link to the next"] = function(i)
      return link(i + 1)
    end,
    ["a link to the one before"] = function(i)
      return link(i + N - 1)
    end,
    ["two name each other"] = function(i)
      local other = i % 2 == 1 and i + 1 or i - 1
      return { meta = { { "after", "[" .. A .. "/" .. slug(other) .. "]" } } }
    end,
  }
  for name, shape in pairs(shapes) do
    -- one request there, one back
    local root = vault_of(shape)
    local before = {}
    for i = 1, N do
      before[i] = plain(root, slug(i))
    end
    local there = run(root, request(root))
    eq(outcomes(there), moved, name)
    eq(outcomes(run(root, back(there))), moved, name .. ", back")
    for i = 1, N do
      eq(plain(root, slug(i)), before[i], name)
    end

    -- two requests: the caller carries `versions` over
    root = vault_of(shape)
    local all = request(root)
    local first = run(root, vim.list_slice(all, 1, 2))
    local rest = vim.list_slice(all, 3)
    for _, e in ipairs(first.results) do
      for _, v in ipairs(e.versions or {}) do
        for _, op in ipairs(rest) do
          if op.id == v.id and op.if_match == v.etag_before then
            op.if_match = v.etag_after
          end
        end
      end
    end
    eq(outcomes(run(root, rest)), { "moved", "moved" }, name .. ", the second request")
  end

  -- somebody else changes a task between the read and the request: a conflict, although the request writes to it too
  local root = vault_of(shapes["a link to the one before"])
  local list = request(root)
  local victim = file(root, A, slug(2))
  H.write(victim, fsio.read(victim) .. "\nA line of somebody else.\n")
  local doc = run(root, list)
  eq(doc.results[2].ok, false)
  eq(doc.results[2].error.code, "conflict")
  ok(fsio.read(victim):find("A line of somebody else.", 1, true), "and it is still there")

  -- the same, but the change comes while the request runs: after its first write to that task
  root = vault_of(function(i)
    return i == 3 and { body = "\n[x](t01.md) [y](t02.md)\n" } or {}
  end)
  list = request(root)
  victim = file(root, A, slug(3))
  local moves = require("tasks_nvim.moves")
  local real, calls = moves.move, 0
  moves.move = function(...)
    calls = calls + 1
    if calls == 2 then
      H.write(victim, fsio.read(victim) .. "\nA line of somebody else.\n")
    end
    return real(...)
  end
  local ran, res = pcall(run, root, list)
  moves.move = real
  ok(ran, tostring(res))
  eq(res.results[2].outcome, "moved")
  eq(res.results[3].ok, false, "the version from before is not carried over a foreign change")
  eq(res.results[3].error.code, "conflict")
end
