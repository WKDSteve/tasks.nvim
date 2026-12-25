-- TESTS/tasks_done_batch_spec.lua -- several `done` or `reopen` in one request whose tasks link to each other: a finish
-- mends the links in the open ones, and that is no change behind the caller's back. A change of somebody else still is.
-- @scans-data (what it lists is a fixture vault in a temp folder)

---@diagnostic disable: need-check-nil

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local ops = require("tasks_nvim.ops")
  local fsio = require("tasks_nvim.fsio")
  local mutate = require("tasks_nvim.mutate")
  local A = "lib.nvim"
  local N = 4

  local function slug(i)
    return ("t%02d"):format((i - 1) % N + 1)
  end
  local function open_file(root, i)
    return root .. "/" .. A .. "/ROADMAP/tasks/" .. slug(i) .. ".md"
  end
  local function done_file(root, i)
    return root .. "/" .. A .. "/Backlog/TASKS/" .. F.TODAY .. "_" .. slug(i) .. ".md"
  end
  local function vault_of(to)
    local root = F.vault(H)
    for i = 1, N do
      local body = ("\nSee [x](%s.md).\n"):format(slug(to(i)))
      F.task(H, root, A, slug(i), F.meta("Task " .. i, "open"), body)
    end
    return root
  end
  local function run(root, list)
    return assert(ops.run({ ops = list }, { root = root, today = F.TODAY }))
  end
  local function outcomes(doc)
    return vim.tbl_map(function(e)
      return e.ok and e.outcome or (e.error.code .. ": " .. e.error.message)
    end, doc.results)
  end
  local function all(what)
    local out = {}
    for i = 1, N do
      out[i] = what
    end
    return out
  end
  local function finish(root)
    local list = {}
    for i = 1, N do
      local id = A .. "/" .. slug(i)
      local etag = fsio.etag((assert(fsio.read(open_file(root, i)))))
      list[i] = { op = "done", id = id, confirm = mutate.confirm_token(id, etag) }
    end
    return list
  end
  local function reopen(root)
    local list = {}
    for i = 1, N do
      list[i] = {
        op = "reopen",
        id = A .. "/" .. slug(i),
        if_match = fsio.etag((assert(fsio.read(done_file(root, i))))),
      }
    end
    return list
  end

  local shapes = {
    ["a link to the next"] = function(i)
      return i + 1
    end,
    ["a link to the one before"] = function(i)
      return i + N - 1
    end,
    ["two link to each other"] = function(i)
      return i % 2 == 1 and i + 1 or i - 1
    end,
  }
  for name, to in pairs(shapes) do
    local root = vault_of(to)
    eq(outcomes(run(root, finish(root))), all("done"), name .. ", done")
    -- an open task follows the ones finished before it; the Backlog is history, a finish does not write to it
    local last = assert(fsio.read(done_file(root, N)), name)
    ok(last:find(F.TODAY .. "_" .. slug(to(N)) .. ".md", 1, true), name .. ": " .. last)
    eq(outcomes(run(root, reopen(root))), all("changed"), name .. ", reopen")
  end

  -- two requests: the caller carries `versions` over
  local pair = vault_of(shapes["two link to each other"])
  local ops_list = finish(pair)
  local first = run(pair, { ops_list[1] })
  eq(#(first.results[1].versions or {}), 1, "the finish names the task it mended a link in")
  local v = first.results[1].versions[1]
  eq(v.id, A .. "/" .. slug(2))
  eq(v.etag_after, fsio.etag((assert(fsio.read(open_file(pair, 2))))))
  eq(
    outcomes(run(pair, { ops_list[2] }))[1]:match("^conflict"),
    "conflict",
    "the old version is refused"
  )
  local confirm = mutate.confirm_token(v.id, v.etag_after)
  eq(outcomes(run(pair, { { op = "done", id = v.id, confirm = confirm } })), { "done" })
  -- a task reopened writes to the open ones that link to it
  F.task(
    H,
    pair,
    A,
    "seer",
    F.meta("Seer", "open"),
    ("\n[x](../../Backlog/TASKS/%s_t01.md)\n"):format(F.TODAY)
  )
  local again = run(pair, { { op = "reopen", id = A .. "/" .. slug(1) } })
  eq((again.results[1].versions or { {} })[1].id, A .. "/seer", "reopen names them too")

  -- somebody else changes a task between the read and the request: a conflict, although the request writes to it too
  for _, kind in ipairs({ "done", "reopen" }) do
    local root = vault_of(shapes["a link to the one before"])
    if kind == "reopen" then
      run(root, finish(root))
    end
    local list = kind == "done" and finish(root) or reopen(root)
    local victim = kind == "done" and open_file(root, 2) or done_file(root, 2)
    H.write(victim, fsio.read(victim) .. "\nA line of somebody else.\n")
    local doc = run(root, list)
    eq(doc.results[2].ok, false, kind)
    eq(doc.results[2].error.code, "conflict", kind)
    ok(fsio.read(victim):find("A line of somebody else.", 1, true), "and it is still there")
  end
end
