-- TESTS/tasks_checklist_order_spec.lua -- the own order of a checklist (`checklist.in_order`, `checklist.move`, the
-- operation `entry_move`): entries without a rank on top, newest first, then the ranked ones; a move up, down, to the
-- top, to the bottom and into the unranked part; no gap between two ranks; the filter and the document keep the order;
-- the inverse brings the order back; the refusals.

return function(H)
  local eq, ok = H.eq, H.ok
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

  ---The titles of a list in its order.
  ---@param list string
  ---@return string[]
  local function order(list)
    return vim.tbl_map(function(e)
      return e.title
    end, (checklist.entries(root, list)))
  end
  ---The rank of each entry of a list, by title (`false`: none).
  ---@param list string
  ---@return table<string, number|false>
  local function ranks(list)
    local out = {}
    for _, e in ipairs((checklist.entries(root, list))) do
      out[e.title] = e.rank or false
    end
    return out
  end

  local made = one({ op = "checklist_new", title = "Reihenfolge" })
  eq(made.ok, true, vim.inspect(made))
  local list = made.id
  local id = {}
  for i, name in ipairs({ "A", "B", "C", "D", "E" }) do
    local r = one({
      op = "entry_add",
      list = list,
      title = name,
      fields = { created = ("2026-02-0%dT08:00:00Z"):format(i) },
    })
    eq(r.ok, true, vim.inspect(r))
    id[name] = r.id
  end
  local function move(name, where, target, extra)
    local op = { op = "entry_move", id = id[name], [where] = id[target] }
    for k, v in pairs(extra or {}) do
      op[k] = v
    end
    return one(op)
  end

  -- ── the order without ranks: newest first ──────────────────────────────────
  eq(order(list), { "E", "D", "C", "B", "A" }, "no rank: newest first")

  -- ── the order with ranks (the comparison itself) ───────────────────────────
  local function e(slug, created, rank)
    return { slug = slug, created = created, rank = rank }
  end
  local mixed = {
    e("r2", "2026-01-01T00:00:00Z", 2000),
    e("u-old", "2026-01-01T00:00:00Z", nil),
    e("r1", "2026-01-09T00:00:00Z", 1000),
    e("u-new", "2026-01-09T00:00:00Z", nil),
    e("r1-older", "2026-01-02T00:00:00Z", 1000),
  }
  table.sort(mixed, checklist.in_order)
  eq(
    vim.tbl_map(function(x)
      return x.slug
    end, mixed),
    { "u-new", "u-old", "r1", "r1-older", "r2" },
    "the unranked first, newest first; then by rank, an equal rank newest first"
  )

  -- ── move down: the entries below that have no rank get one ─────────────────
  local down = move("E", "after", "C")
  eq(down.outcome, "changed", vim.inspect(down))
  eq(order(list), { "D", "C", "E", "B", "A" })
  eq(
    ranks(list),
    { D = false, C = false, E = 1000, B = 2000, A = 3000 },
    "the entries above stay unranked"
  )
  eq(#down.changed_ids, 3, "the moved one and the two below it")
  eq(down.changed_ids[1], id.E, "the moved entry is named first")
  eq(down.inverse.op, "entry_move")
  eq(down.inverse.before, id.D, "the way back: before the entry that followed it")

  -- the inverse brings the order back
  local back = one(vim.deepcopy(down.inverse))
  eq(back.outcome, "changed", vim.inspect(back))
  eq(order(list), { "E", "D", "C", "B", "A" }, "the inverse brings the order back")
  eq(back.changed_ids, { id.E }, "back on top by its age: only its rank goes")
  eq(ranks(list), { E = false, D = false, C = false, B = 2000, A = 3000 })
  -- and again, for the rest of the spec
  eq(move("E", "after", "C").outcome, "changed")
  eq(order(list), { "D", "C", "E", "B", "A" })

  -- ── move to the top: it and the unranked below it get ranks below the first rank ──
  local top = move("A", "before", "D")
  eq(top.outcome, "changed", vim.inspect(top))
  eq(order(list), { "A", "D", "C", "E", "B" })
  eq(ranks(list), { A = -2000, D = -1000, C = 0, E = 1000, B = 2000 })
  eq(top.inverse.after, id.B, "the last entry goes back after the one above it")

  -- ── move up inside the ranked part: one file, the middle of the gap ────────
  local up = move("B", "before", "E")
  eq(up.outcome, "changed", vim.inspect(up))
  eq(order(list), { "A", "D", "C", "B", "E" })
  eq(ranks(list).B, 500, "the middle of the gap")
  eq(up.changed_ids, { id.B }, "only the moved entry is written")

  -- ── move to the bottom ─────────────────────────────────────────────────────
  local bottom = move("A", "after", "E")
  eq(bottom.outcome, "changed", vim.inspect(bottom))
  eq(order(list), { "D", "C", "B", "E", "A" })
  eq(ranks(list).A, 2000, "a step below the last rank")
  eq(bottom.changed_ids, { id.A })

  -- ── a new entry comes on top ───────────────────────────────────────────────
  local f = one({
    op = "entry_add",
    list = list,
    title = "F",
    fields = { created = "2026-02-09T08:00:00Z" },
  })
  id.F = f.id
  eq(order(list), { "F", "D", "C", "B", "E", "A" }, "a new entry has no rank: on top")

  -- ── move into the unranked part: the ones above it stay unranked ───────────
  local into = move("A", "after", "F")
  eq(into.outcome, "changed", vim.inspect(into))
  eq(order(list), { "F", "A", "D", "C", "B", "E" })
  eq(ranks(list).F, false, "the entry above stays unranked")
  eq(ranks(list).A, false, "where it stands by its age: it only loses its rank")
  eq(into.changed_ids, { id.A })
  eq(into.inverse.after, id.E, "the way back: after the entry above it")

  -- ── already there: unchanged, no inverse ───────────────────────────────────
  local same = move("A", "before", "D")
  eq(same.outcome, "unchanged", vim.inspect(same))
  eq(same.inverse, nil)
  eq(same.changed_ids, {})
  same = move("A", "after", "F")
  eq(same.outcome, "unchanged", "after the entry above it")

  -- ── the filter and the document keep the order ─────────────────────────────
  for name, tag in pairs({ C = "x", E = "x", F = "x", D = "y" }) do
    eq(one({ op = "entry_set", id = id[name], tags = { tag } }).ok, true)
  end
  eq(
    vim.tbl_map(function(x)
      return x.title
    end, checklist.filter((checklist.entries(root, list)), { tag = "x" })),
    { "F", "C", "E" },
    "the hits of a filter in the list's order"
  )
  local doc = assert(contract.checklist({ id = list, tag = "x" }, { root = root }))
  eq(
    vim.tbl_map(function(x)
      return x.title
    end, doc.items),
    { "F", "C", "E" },
    "the document in the list's order"
  )
  eq({ doc.items[1].rank, doc.items[2].rank }, { nil, 0 }, "the document names the rank")
  local page = assert(contract.checklist({ id = list, limit = 2, offset = 2 }, { root = root }))
  eq(
    vim.tbl_map(function(x)
      return x.title
    end, page.items),
    { "D", "C" },
    "a page of the list's order"
  )
  ok(vim.tbl_contains(contract.CAPABILITIES, "entry_order"), "the capability entry_order")

  -- ── delete and undo: the entry comes back to its place ─────────────────────
  local gone = one({ op = "entry_delete", id = id.C })
  eq(gone.outcome, "deleted", vim.inspect(gone))
  eq(gone.inverse.fields.rank, 0, "the inverse carries the rank")
  eq(one(vim.deepcopy(gone.inverse)).outcome, "created")
  eq(order(list), { "F", "A", "D", "C", "B", "E" }, "made again at its place")
  eq(
    one({ op = "entry_add", list = list, title = "R", fields = { rank = "1" } }).error.code,
    "invalid_argument",
    "a rank as text"
  )

  -- ── no gap: the ranked entries below join until there is room ──────────────
  local tight = one({ op = "checklist_new", title = "Eng" }).id
  local tid = {}
  for i, name in ipairs({ "P", "Q", "R" }) do
    local r = one({
      op = "entry_add",
      list = tight,
      title = name,
      fields = { created = ("2026-03-0%dT08:00:00Z"):format(i), rank = i },
    })
    eq(r.ok, true, vim.inspect(r))
    tid[name] = r.id
  end
  eq(order(tight), { "P", "Q", "R" }, "ranks 1, 2, 3")
  local squeezed = one({ op = "entry_move", id = tid.R, before = tid.Q })
  eq(squeezed.outcome, "changed", vim.inspect(squeezed))
  eq(order(tight), { "P", "R", "Q" })
  eq(ranks(tight), { P = 1, R = 1001, Q = 2001 }, "P keeps its rank; R and Q are numbered anew")
  eq(squeezed.changed_ids, { tid.R, tid.Q })
  eq(one(vim.deepcopy(squeezed.inverse)).outcome, "changed")
  eq(order(tight), { "P", "Q", "R" }, "the inverse brings the order back")

  -- a rank at the edge: the ranked part is numbered anew
  local edge = one({ op = "checklist_new", title = "Rand" }).id
  local eid = {}
  for i, name in ipairs({ "X", "Y", "Z" }) do
    local r = one({
      op = "entry_add",
      list = edge,
      title = name,
      fields = {
        created = ("2026-04-0%dT08:00:00Z"):format(i),
        rank = i < 3 and checklist.MAX_RANK - 2 + i or nil,
      },
    })
    eid[name] = r.id
  end
  eq(order(edge), { "Z", "X", "Y" })
  local edged = one({ op = "entry_move", id = eid.Z, after = eid.Y })
  eq(edged.outcome, "changed", vim.inspect(edged))
  eq(order(edge), { "X", "Y", "Z" })
  eq(ranks(edge), { X = 1000, Y = 2000, Z = 3000 }, "numbered anew from the first ranked entry")

  -- a rank written badly by hand reads as none
  local bad = assert(checklist.find(eid.X, root))
  local fh = assert(io.open(bad.path, "rb"))
  local text = fh:read("*a")
  fh:close()
  text = text:gsub("rank: %d+", "rank: viel")
  fh = assert(io.open(bad.path, "wb"))
  fh:write(text)
  fh:close()
  eq(assert(checklist.find(eid.X, root)).rank, nil, "a rank that is no number is none")
  eq(order(edge), { "X", "Y", "Z" }, "unranked again: on top")

  -- ── the refusals ───────────────────────────────────────────────────────────
  local function code(op)
    local r = one(op)
    eq(r.ok, false, vim.inspect(r))
    return r.error.code
  end
  eq(code({ op = "entry_move", id = id.A }), "invalid_argument", "neither before nor after")
  eq(
    code({ op = "entry_move", id = id.A, before = id.D, after = id.F }),
    "invalid_argument",
    "both before and after"
  )
  eq(code({ op = "entry_move", id = id.A, before = id.A }), "invalid_argument", "onto itself")
  eq(code({ op = "entry_move", id = id.A, before = tid.P }), "invalid_argument", "another list")
  eq(
    code({ op = "entry_move", id = list .. "/20990101-000000-nichts", before = id.A }),
    "not_found",
    "no such entry"
  )
  eq(
    code({ op = "entry_move", id = id.A, before = list .. "/20990101-000000-nichts" }),
    "not_found",
    "no such target"
  )
  eq(
    code({ op = "entry_move", id = id.A, before = id.E, if_match = "sha256:0000000000000000" }),
    "conflict",
    "a stale version"
  )
  eq(order(list), { "F", "A", "D", "C", "B", "E" }, "a refused move changes nothing")

  -- a dry run writes nothing
  local doc_dry = ops.run(
    { dry_run = true, ops = { { op = "entry_move", id = id.A, after = id.E } } },
    { root = root, today = F.TODAY }
  )
  eq(doc_dry.results[1].outcome, "would_change", vim.inspect(doc_dry))
  eq(order(list), { "F", "A", "D", "C", "B", "E" }, "a dry run writes nothing")
end
