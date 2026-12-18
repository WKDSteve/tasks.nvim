-- TESTS/tasks_checklist_order_spec.lua -- the own order of a checklist (`checklist.in_order`, `checklist.move`, the
-- operation `entry_move`): entries without a rank on top, newest first, then the ranked ones; a move up, down, to the
-- top, to the bottom and into the unranked part; no gap between two ranks; the filter and the document keep the order;
-- the inverse brings the order back; the refusals.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local checklist = require("tasks_nvim.checklist")
  local contract = require("tasks_nvim.contract")
  local ops = require("tasks_nvim.ops")
  local api = require("tasks_nvim.api")
  local fsio = require("tasks_nvim.fsio")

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
  local d_path = assert(checklist.find(id.D, root)).path
  local d_before = H.read(d_path)
  local d_etag = assert(checklist.find(id.D, root)).etag
  local top = move("A", "before", "D")
  eq(top.outcome, "changed", vim.inspect(top))
  eq(order(list), { "A", "D", "C", "E", "B" })
  eq(ranks(list), { A = -2000, D = -1000, C = 0, E = 1000, B = 2000 })
  eq(top.inverse.after, id.B, "the last entry goes back after the one above it")
  local d_after = H.read(d_path)
  ok(d_after:find("\nrank: %-1000\n") ~= nil, "D has its rank line")
  eq(
    (d_after:gsub("rank: %-1000\n", "")),
    d_before,
    "only the rank line comes in: updated and the rest stay"
  )
  ok(
    assert(checklist.find(id.D, root)).etag ~= d_etag,
    "the version of an entry ranked anew changes"
  )
  -- the inverse of a move to the top (an `after`) brings the order back; then the same move again
  eq(one(vim.deepcopy(top.inverse)).outcome, "changed")
  eq(order(list), { "D", "C", "E", "B", "A" }, "the inverse of the move to the top")
  eq(move("A", "before", "D").outcome, "changed")
  eq(order(list), { "A", "D", "C", "E", "B" })
  eq(
    ranks(list),
    { A = false, D = -1000, C = 0, E = 1000, B = 2000 },
    "above ranked entries only: on top without a rank"
  )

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
  -- the inverse of the shortcut gives it a rank again at the bottom; then the same move again
  eq(one(vim.deepcopy(into.inverse)).outcome, "changed")
  eq(order(list), { "F", "D", "C", "B", "E", "A" }, "the inverse of a move into the unranked part")
  eq(move("A", "after", "F").outcome, "changed")
  eq(order(list), { "F", "A", "D", "C", "B", "E" })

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
  eq(doc_dry.results[1].etag_after, nil, "a dry run has no version after")
  eq(doc_dry.results[1].changed_ids, {}, "a dry run changes nothing")
  eq(doc_dry.results[1].inverse, nil)
  eq(order(list), { "F", "A", "D", "C", "B", "E" }, "a dry run writes nothing")

  -- the right version: the move goes through
  local a_etag = assert(checklist.find(id.A, root)).etag
  local matched = move("A", "after", "E", { if_match = a_etag })
  eq(matched.outcome, "changed", vim.inspect(matched))
  eq(matched.etag_before, a_etag)
  eq(order(list), { "F", "D", "C", "B", "E", "A" })

  -- ── equal and negative ranks ───────────────────────────────────────────────
  local tie = one({ op = "checklist_new", title = "Gleich" }).id
  local gid = {}
  for i, spec in ipairs({ { "G1", -5 }, { "G2", -5 }, { "G3", 0 } }) do
    local r = one({
      op = "entry_add",
      list = tie,
      title = spec[1],
      fields = { created = ("2026-05-0%dT08:00:00Z"):format(i), rank = spec[2] },
    })
    eq(r.ok, true, vim.inspect(r))
    gid[spec[1]] = r.id
  end
  eq(order(tie), { "G2", "G1", "G3" }, "an equal rank: newest first")
  local between = one({ op = "entry_move", id = gid.G3, before = gid.G1 })
  eq(between.outcome, "changed", vim.inspect(between))
  eq(order(tie), { "G2", "G3", "G1" }, "between two equal ranks")
  eq(ranks(tie), { G2 = -5, G3 = 995, G1 = 1995 }, "no gap between -5 and -5: G1 is numbered anew")
  eq(one(vim.deepcopy(between.inverse)).outcome, "changed")
  eq(order(tie), { "G2", "G1", "G3" }, "the inverse brings the order back")
  local first = one({ op = "entry_move", id = gid.G1, before = gid.G2 })
  eq(first.outcome, "changed", vim.inspect(first))
  eq(order(tie), { "G1", "G2", "G3" })
  eq(ranks(tie).G1, false, "on top above ranked entries only: without a rank")
  local below = one({ op = "entry_move", id = gid.G3, before = gid.G2 })
  eq(below.outcome, "changed", vim.inspect(below))
  eq(order(tie), { "G1", "G3", "G2" })
  eq(ranks(tie).G3, -1005, "a step below a negative rank")

  -- ── a write that fails half way keeps the order of the others ──────────────
  local half = one({ op = "checklist_new", title = "Halb" }).id
  local hid = {}
  for i, name in ipairs({ "Z", "Y", "X", "W" }) do
    hid[name] = one({
      op = "entry_add",
      list = half,
      title = name,
      fields = { created = ("2026-06-0%dT08:00:00Z"):format(i) },
    }).id
  end
  eq(order(half), { "W", "X", "Y", "Z" })
  local x_path = assert(checklist.find(hid.X, root)).path
  local write_atomic = fsio.write_atomic
  fsio.write_atomic = function(path, body)
    if fsio.norm(path) == fsio.norm(x_path) then
      return nil, "EPERM: held by a scanner"
    end
    return write_atomic(path, body)
  end
  local okc, broken = pcall(one, { op = "entry_move", id = hid.Z, before = hid.W })
  fsio.write_atomic = write_atomic
  ok(okc, tostring(broken))
  eq(broken.ok, false, vim.inspect(broken))
  eq(broken.changed_ids, { hid.Y }, "the failure names what was written already")
  ok(broken.error.message:find("written already", 1, true), broken.error.message)
  local others = vim.tbl_filter(function(t)
    return t ~= "Z"
  end, order(half))
  eq(others, { "W", "X", "Y" }, "the others keep their order between two writes")

  -- ── another writer between the plan and the write: its change stays ────────
  local both = one({ op = "checklist_new", title = "Zugleich" }).id
  local nid = {}
  for i, name in ipairs({ "N", "M" }) do
    nid[name] = one({
      op = "entry_add",
      list = both,
      title = name,
      fields = { created = ("2026-07-0%dT08:00:00Z"):format(i) },
    }).id
  end
  local m_path = assert(checklist.find(nid.M, root)).path
  local with_lock = fsio.with_lock
  local edited = false
  fsio.with_lock = function(path, fn, o)
    if not edited and fsio.norm(path) == fsio.norm(m_path) then
      edited = true
      local fm_ = assert(io.open(m_path, "rb"))
      local cur = fm_:read("*a")
      fm_:close()
      fm_ = assert(io.open(m_path, "wb"))
      fm_:write((cur:gsub("title: M", "title: M neu")))
      fm_:close()
    end
    return with_lock(path, fn, o)
  end
  local okm, raced = pcall(one, { op = "entry_move", id = nid.N, before = nid.M })
  fsio.with_lock = with_lock
  ok(okm, tostring(raced))
  eq(raced.outcome, "changed", vim.inspect(raced))
  ok(edited, "the other writer came in between")
  local m_now = assert(checklist.find(nid.M, root))
  eq({ m_now.title, m_now.rank }, { "M neu", 2000 }, "the new title stays, the rank comes in")
  eq(order(both), { "N", "M neu" })

  -- ── an entry that cannot be read is named so ───────────────────────────────
  local broken_list = one({ op = "checklist_new", title = "Kaputt" }).id
  local kid = {}
  for i, name in ipairs({ "K1", "K2" }) do
    kid[name] = one({
      op = "entry_add",
      list = broken_list,
      title = name,
      fields = { created = ("2026-08-0%dT08:00:00Z"):format(i) },
    }).id
  end
  local k2 = assert(checklist.find(kid.K2, root))
  local k2_slug = vim.fs.basename(k2.path):sub(1, -4)
  local twin = vim.fs.dirname(k2.path) .. "/" .. k2_slug
  vim.fn.mkdir(twin, "p")
  local fh_twin = assert(io.open(twin .. "/" .. k2_slug .. ".md", "wb"))
  fh_twin:write("---\ntitle: K2\n---\n")
  fh_twin:close()
  local unreadable = one({ op = "entry_move", id = kid.K1, before = kid.K2 })
  eq(unreadable.ok, false, vim.inspect(unreadable))
  ok(
    unreadable.error.message:find("cannot be read", 1, true),
    "the target is named unreadable: " .. unreadable.error.message
  )
  unreadable = one({ op = "entry_move", id = kid.K2, after = kid.K1 })
  ok(
    unreadable.error.message:find("cannot be read", 1, true),
    "the moved entry is named unreadable: " .. unreadable.error.message
  )
  vim.fn.delete(twin, "rf")

  -- a file that cannot be read (rights, a lock of another program) is named so too, not as missing
  local read = fsio.read
  local k1_path = assert(checklist.find(kid.K1, root)).path
  local function unreadable_move(path, op)
    checklist.clear_cache() -- an unchanged file is not read again, so the stub must see a cold scan
    fsio.read = function(p, ...)
      if fsio.norm(p) == fsio.norm(path) then
        return nil, "permission denied"
      end
      return read(p, ...)
    end
    local okr, res = pcall(one, op)
    fsio.read = read
    ok(okr, tostring(res))
    return res
  end
  for _, case in ipairs({
    { k2.path, { op = "entry_move", id = kid.K1, before = kid.K2 }, "the target" },
    { k1_path, { op = "entry_move", id = kid.K1, after = kid.K2 }, "the moved entry" },
  }) do
    local res = unreadable_move(case[1], case[2])
    eq(res.ok, false, vim.inspect(res))
    ok(
      res.error.message:find("cannot be read", 1, true),
      case[3] .. " that cannot be read is named so: " .. vim.inspect(res.error)
    )
    has(res.error.message, "permission denied")
    eq(res.error.code, "io", "an error of the file system, not of the request")
  end

  -- ── ranks as the frontmatter writes them: exponent, fraction; no word, no hex ──
  local big = one({
    op = "entry_add",
    list = broken_list,
    title = "Gross",
    fields = { rank = 1e14 + 0.5 },
  })
  eq(big.ok, true, vim.inspect(big))
  local big_entry = assert(checklist.find(big.id, root))
  ok(big_entry.rank ~= nil, "a large rank written as 1e+14 is read again")
  ok(math.abs(big_entry.rank - (1e14 + 0.5)) <= 1, "and keeps its value")
  local function rank_in(text_rank)
    local e1 = assert(checklist.find(kid.K1, root))
    local fh_r = assert(io.open(e1.path, "rb"))
    local cur = fh_r:read("*a")
    fh_r:close()
    cur = cur:gsub("\nrank: [^\n]*", "")
    cur = cur:gsub("\ncreated:", "\nrank: " .. text_rank .. "\ncreated:")
    fh_r = assert(io.open(e1.path, "wb"))
    fh_r:write(cur)
    fh_r:close()
    return assert(checklist.find(kid.K1, root)).rank
  end
  eq(rank_in("2.5e3"), 2500, "an exponent")
  eq(rank_in("-2.5"), -2.5, "a negative fraction")
  eq(rank_in("0x10"), nil, "no hex number")
  eq(rank_in("1e16"), nil, "beyond MAX_RANK")
  eq(rank_in("viel"), nil, "no word")

  -- a JSON null as the rank is refused, not taken as none
  local null_text = api.call(
    "ops",
    '{"ops":[{"op":"entry_add","list":"'
      .. broken_list
      .. '","title":"Null","fields":{"rank":null}}]}',
    { root = root, today = F.TODAY }
  )
  local null_doc = vim.json.decode(null_text)
  eq(null_doc.results[1].error.code, "invalid_argument", null_text)
end
