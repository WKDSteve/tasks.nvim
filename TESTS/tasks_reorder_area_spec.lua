-- TESTS/tasks_reorder_area_spec.lua -- a move in the working order of an area (`batch.reorder_in_order`, `reorder` with the
-- basis `work_order`): it writes tasks of that area only, as few as the spot allows, and never the place of a claimed one.

---@diagnostic disable: need-check-nil

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local batch = require("tasks_nvim.batch")
  local claims = require("tasks_nvim.claims")
  local impl = require("tasks_nvim.impl_order")
  local plan_scope = require("tasks_nvim.plan_scope")
  local root = F.vault(H)

  local function task(area, slug, extra, status)
    F.task(H, root, area, slug, F.meta(slug, status or "open", extra or { { "prio", "2" } }))
    return area .. "/" .. slug
  end
  local function shown(area)
    local scope = assert(plan_scope.load({ root = root, area = area }))
    local out = {}
    for _, e in ipairs((impl.build(scope.plan, scope.index, { today = F.TODAY })).entries) do
      out[#out + 1] = e.id
    end
    return out
  end
  local function slugs(area)
    return table.concat(
      vim.tbl_map(function(id)
        return id:match("[^/]+$")
      end, shown(area)),
      " "
    )
  end
  local function order_of(id)
    local scope = assert(plan_scope.load({ root = root }))
    return scope.plan.nodes[id].task.order
  end
  local function move(id, spec, opts)
    return batch.reorder_in_order(
      id,
      spec,
      vim.tbl_extend("force", { root = root, area = "zeta", today = F.TODAY }, opts or {})
    )
  end

  -- two areas with tasks of one priority, status and stage: one group in the list of the plan over the whole vault
  for _, dir in ipairs({ "zeta", "yota" }) do
    vim.fn.mkdir(root .. "/" .. dir .. "/ROADMAP/tasks", "p")
  end
  for _, slug in ipairs({ "x1", "x2", "x3" }) do
    task("yota", slug)
  end
  for _, slug in ipairs({ "a", "b", "c", "d", "e" }) do
    task("zeta", slug)
  end
  eq(slugs("zeta"), "a b c d e")

  -- ── only the area, one file ────────────────────────────────────────────────
  local r = assert(move("zeta/a", { after = "zeta/c" }))
  eq(r.changed_ids, { "zeta/a" }, "a move between two others writes the moved task alone")
  eq(slugs("zeta"), "b c a d e")
  for _, slug in ipairs({ "x1", "x2", "x3" }) do
    eq(order_of("yota/" .. slug), nil, "a task of another area is not written")
  end
  eq(slugs("yota"), "x1 x2 x3")
  eq(r.inverse, { before = "zeta/b" })
  eq(r.group, "work_order|2")

  -- every place, one after the other, with one write each: the end, the front, by either neighbour
  assert(move("zeta/b", { after = "zeta/e" }))
  eq(slugs("zeta"), "c a d e b")
  local front = assert(move("zeta/d", {}))
  eq(front.changed_ids, { "zeta/d" })
  eq(slugs("zeta"), "d c a e b", "no neighbour named: the front")
  assert(move("zeta/e", { before = "zeta/c" }))
  eq(slugs("zeta"), "d e c a b")
  local same = assert(move("zeta/e", { after = "zeta/d" }))
  eq({ same.changed, #same.writes }, { false, 0 }, "it stands there already")

  -- halving the same gap again and again stays exact; where the numbers end, neighbours get new ones and nothing jumps
  for _ = 1, 45 do
    local ids = shown("zeta")
    local want = { ids[1], ids[3], ids[2], ids[4], ids[5] }
    assert(move(ids[3], { before = ids[2] }))
    eq(shown("zeta"), want)
  end

  -- a small number set by hand still goes first
  F.task(H, root, "zeta", "hand", F.meta("hand", "open", { { "prio", "2" }, { "order", "1" } }))
  eq(shown("zeta")[1], "zeta/hand")

  -- ── what is refused, with nothing written ──────────────────────────────────
  task("zeta", "high", { { "prio", "1" } })
  local _, err, info = move("zeta/a", { before = "zeta/high" })
  has(err, "another priority")
  eq(info.code, "conflict")
  task("zeta", "idea", { { "prio", "2" } }, "parked")
  _, err = move("zeta/a", { after = "zeta/idea" })
  has(err, "parked")
  _, err, info = move("zeta/idea", { after = "zeta/a" })
  has(err, "no place in the working order")
  eq(info.code, "invalid_argument")
  _, err, info = move("yota/x1", { after = "zeta/a" })
  has(err, "no such open task in zeta")
  eq(info.code, "not_found")
  _, err = move("zeta/a", { after = "yota/x1" })
  has(err, "no open task of this order")
  _, err = move("zeta/a", { after = "zeta/a" })
  has(err, "next to itself")
  _, err, info = move("zeta/a", { after = "zeta/hand" }, { max_writes = 0 })
  has(err, "more than 0 files")
  eq(info.code, "invalid_argument")
  _, err = move("zeta/a", { after = "zeta/hand", if_match = "0" })
  has(err, "changed since it was read")
  _, err = move("zeta/a", { after = "zeta/hand", group = "open|2" })
  has(err, "work_order|2")

  -- a task goes nowhere before what it waits for, and the thing it waits for not behind it
  task("zeta", "waits", { { "prio", "2" }, { "blocked_by", "[zeta/hand]" } }, "blocked")
  _, err = move("zeta/waits", { before = "zeta/hand" })
  has(err, "zeta/waits comes after zeta/hand, which it waits for")
  _, err = move("zeta/hand", { after = "zeta/waits" })
  has(err, "which it waits for")

  -- ── a claim of somebody else ───────────────────────────────────────────────
  local as = { by = "chat-2" }
  local before = slugs("zeta")
  local ids = vim.tbl_filter(function(id)
    return id ~= "zeta/hand" and id ~= "zeta/high" and id ~= "zeta/waits"
  end, shown("zeta"))
  local mine, near, far = ids[1], ids[2], ids[3]
  assert(claims.acquire(near, { root = root, by = "chat-1" }))
  assert(claims.acquire(far, { root = root, by = "chat-1" }))
  local past = assert(move(mine, { after = near }, as))
  eq(past.changed_ids, { mine }, "a claimed neighbour that is not written is no obstacle")
  _, err, info = move(near, { after = mine }, as)
  has(err, "is claimed by chat-1", "the moved task itself is")
  eq(info.code, "conflict")
  ok(slugs("zeta") ~= before)

  -- neighbours that share a place leave no room: one of them would be written, and it is claimed
  for _, slug in ipairs({ "s1", "s2", "s3" }) do
    F.task(H, root, "eta", slug, F.meta(slug, "open", { { "prio", "2" }, { "order", "5" } }))
  end
  local eta = { area = "eta", by = "chat-2" }
  local tight =
    assert(move("eta/s3", { after = "eta/s1" }, vim.tbl_extend("error", { dry_run = true }, eta)))
  eq(#tight.writes, 2, "s3 and one of the two")
  assert(claims.acquire("eta/s1", { root = root, by = "chat-1" }))
  local round = assert(move("eta/s3", { after = "eta/s1" }, eta))
  eq(round.changed_ids, { "eta/s2", "eta/s3" }, "the free one is written, not the claimed one")
  eq(slugs("eta"), "s1 s3 s2")
  for _, slug in ipairs({ "s1", "s2", "s3" }) do
    F.task(H, root, "eta", slug, F.meta(slug, "open", { { "prio", "2" }, { "order", "5" } }))
  end
  assert(claims.acquire("eta/s2", { root = root, by = "chat-1" }))
  _, err, info = move("eta/s3", { after = "eta/s1" }, eta)
  has(err, "is claimed by chat-1", "no way round: it says who has it")
  eq(info.code, "conflict")
  eq(order_of("eta/s3"), 5, "and nothing was written")

  -- ── the natural place is the order there was: due date, value per effort, effort, name ─────────────────────────
  local dues, efforts =
    { false, "2026-12-01", "2026-12-02", "2027-01-31" }, { false, "XS", "S", "M", "L", "XL", "2d" }
  local model = require("tasks_nvim.model")
  local all = {}
  for d, due in ipairs(dues) do
    for e, effort in ipairs(efforts) do
      for value = 0, 5 do
        local extra = { { "prio", "2" } }
        if due then
          extra[#extra + 1] = { "due", due }
        end
        if effort then
          extra[#extra + 1] = { "effort", effort }
        end
        if value > 0 then
          extra[#extra + 1] = { "value", tostring(value) }
        end
        all[#all + 1] =
          task("theta", ("t%d-%d-%d"):format((e * 7 + value) % 5, d, e * 10 + value), extra)
      end
    end
  end
  local scope = assert(plan_scope.load({ root = root, area = "theta" }))
  local function parts(id)
    local t = scope.plan.nodes[id].task
    return {
      t.due or "9999",
      -(model.roi(t) or -1),
      model.effort_days(t.effort) or math.huge,
      id,
    }
  end
  table.sort(all, function(a, b)
    local x, y = parts(a), parts(b)
    for i = 1, #x do
      if x[i] ~= y[i] then
        return x[i] < y[i]
      end
    end
    return false
  end)
  eq(shown("theta"), all)

  -- ── through the door ───────────────────────────────────────────────────────
  local function one(op)
    local text = require("tasks_nvim.api").call(
      "ops",
      vim.json.encode({ ops = { op } }),
      { root = root, today = F.TODAY }
    )
    return vim.json.decode(text).results[1]
  end
  local order = shown("zeta")
  local a, b = order[#order - 1], order[#order]
  local op = { op = "reorder", id = b, before = a, basis = "work_order" }
  local bare = one(op)
  eq(bare.error.code, "invalid_argument")
  has(bare.error.message, "needs the area")
  eq(one(vim.tbl_extend("force", op, { area = "nowhere" })).error.code, "not_found")
  local foreign = one(vim.tbl_extend("force", op, { before = "yota/x1", area = "zeta" }))
  eq(foreign.error.code, "conflict", "a task of another area is no neighbour")
  eq(
    one({ op = "reorder", id = b, before = a, area = "zeta" }).error.code,
    "invalid_argument",
    "the list of the plan has no area"
  )
  eq(shown("zeta"), order)
end
