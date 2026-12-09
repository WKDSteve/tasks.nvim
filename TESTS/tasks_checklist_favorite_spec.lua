---@diagnostic disable: need-check-nil, missing-fields
-- TESTS/tasks_checklist_favorite_spec.lua -- favorites of a checklist (`favorite`, capability `entry_favorite`) and the
-- move of an entry into another list (`entry_relist`, capability `entry_relist`): favorites on top, each part in its
-- own order; `entry_set` pins and unpins with an inverse; a move stays inside its part; a delete made again keeps the
-- pin; an entry moves with its attachments, loses its rank there and comes back with it; the refusals.

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local checklist = require("tasks_nvim.checklist")
  local contract = require("tasks_nvim.contract")
  local ops = require("tasks_nvim.ops")
  local fsio = require("tasks_nvim.fsio")

  local root = F.vault(H)

  local function run(list)
    local doc, err = ops.run({ ops = list }, { root = root, today = F.TODAY })
    eq(doc and doc.kind, "tasks.result", vim.inspect(err))
    return doc.results
  end
  local function one(op)
    return run({ op })[1]
  end
  local function order(list)
    return table.concat(
      vim.tbl_map(function(e)
        return e.title
      end, (checklist.entries(root, list))),
      " "
    )
  end
  local function entry(entry_id)
    local found = checklist.find(entry_id, root)
    ok(found, "entry " .. entry_id .. " exists")
    return checklist.parse(fsio.read(found.path), {
      list = found.list,
      slug = found.slug,
      path = found.path,
      folder = found.folder,
    })
  end

  local list = one({ op = "checklist_new", title = "Favoriten" }).id
  local other = one({ op = "checklist_new", title = "Andere" }).id
  local id = {}
  for i, name in ipairs({ "A", "B", "C", "D" }) do
    local r = one({
      op = "entry_add",
      list = list,
      title = name,
      fields = { created = ("2026-03-0%dT08:00:00Z"):format(i) },
    })
    eq(r.ok, true, vim.inspect(r))
    id[name] = r.id
  end
  eq(order(list), "D C B A", "no favorite: newest first")

  -- ── the order: favorites first ─────────────────────────────────────────────
  local fav = one({ op = "entry_set", id = id.B, favorite = true })
  eq(fav.ok, true, vim.inspect(fav))
  eq(fav.outcome, "changed", "pin: changed")
  eq(order(list), "B D C A", "pin: B on top")
  eq(entry(id.B).favorite, true, "pin: favorite read from the file")
  ok(
    fsio.read(entry(id.B).path):find("\nfavorite: true\n", 1, true),
    "pin: favorite: true in the frontmatter"
  )
  eq(fav.inverse.favorite, false, "pin: the inverse unpins")
  eq(
    one({ op = "entry_set", id = id.B, favorite = true }).outcome,
    "unchanged",
    "pin twice: unchanged"
  )
  eq(one({ op = "entry_set", id = id.A, favorite = true }).ok, true, "pin A")
  eq(order(list), "B A D C", "two favorites: newest first among them")

  -- the comparison itself: a favorite with a rank stands before an unranked other
  ok(
    checklist.in_order(
      { slug = "f", created = "2026-01-01T00:00:00Z", rank = 5000, favorite = true },
      { slug = "o", created = "2026-09-01T00:00:00Z" }
    ),
    "in_order: a ranked favorite before a new other"
  )

  -- the document carries it, and the capability is there
  local doc = contract.checklist({ id = list }, { root = root })
  eq(doc.items[1].favorite, true, "document: favorite on the first item")
  eq(doc.items[3].favorite, nil, "document: no favorite field on the others")
  ok(vim.tbl_contains(contract.CAPABILITIES, "entry_favorite"), "capability entry_favorite")
  ok(vim.tbl_contains(contract.CAPABILITIES, "entry_relist"), "capability entry_relist")

  -- ── a move stays inside its part ───────────────────────────────────────────
  local across = one({ op = "entry_move", id = id.C, before = id.B })
  eq(across.ok, false, "move across: refused")
  eq(across.error.code, "invalid_argument", "move across: invalid_argument")
  local up = one({ op = "entry_move", id = id.A, before = id.B })
  eq(up.ok, true, vim.inspect(up))
  eq(order(list), "A B D C", "move among favorites")
  local down = one({ op = "entry_move", id = id.D, after = id.C })
  eq(down.ok, true, vim.inspect(down))
  eq(order(list), "A B C D", "move among the others, below the favorites")

  -- ── unpin, and its way back ────────────────────────────────────────────────
  local unpin = one({ op = "entry_set", id = id.A, favorite = false })
  eq(unpin.ok, true, vim.inspect(unpin))
  eq(entry(id.A).favorite, nil, "unpin: gone from the file")
  ok(not fsio.read(entry(id.A).path):find("favorite", 1, true), "unpin: no favorite key left")
  eq(one(unpin.inverse).ok, true, "unpin: the inverse pins again")
  eq(entry(id.A).favorite, true, "unpin undone: a favorite again")
  local bad_doc, bad = ops.run(
    { ops = { { op = "entry_set", id = id.A, favorite = "yes" } } },
    { root = root, today = F.TODAY }
  )
  eq(bad_doc, nil, "favorite as text: the request is refused")
  eq(bad and bad.code, "invalid_argument", "favorite as text: invalid_argument")

  -- ── a delete made again keeps the pin ──────────────────────────────────────
  local del = one({ op = "entry_delete", id = id.A })
  eq(del.ok, true, vim.inspect(del))
  eq(del.inverse.fields.favorite, true, "delete: the inverse carries the pin")
  eq(one(del.inverse).ok, true, "delete undone")
  eq(entry(id.A).favorite, true, "delete undone: still a favorite")

  -- ── relist: into another list, and back ────────────────────────────────────
  local rank_before = entry(id.D).rank
  ok(rank_before ~= nil, "D has a rank after its move")
  local moved = one({ op = "entry_relist", id = id.D, list = other })
  eq(moved.ok, true, vim.inspect(moved))
  eq(moved.outcome, "moved", "relist: moved")
  eq(moved.from, id.D, "relist: from")
  local new_id = other .. "/" .. select(2, checklist.split_id(id.D))
  eq(moved.id, new_id, "relist: the same slug in the other list")
  eq(order(list), "A B C", "relist: gone from its list")
  eq(order(other), "D", "relist: in the other list")
  eq(entry(new_id).rank, nil, "relist: no rank in the new list")
  eq(moved.inverse.list, list, "relist: the inverse goes back")
  eq(moved.inverse.fields.rank, rank_before, "relist: the inverse carries the rank")
  local back = one(moved.inverse)
  eq(back.ok, true, vim.inspect(back))
  eq(order(list), "A B C D", "relist undone: back on its place")
  eq(entry(id.D).rank, rank_before, "relist undone: its rank again")

  -- a favorite stays one, with its attachments (the folder form)
  local att = run({ { op = "entry_set", id = id.B, body = "Text bleibt" } })[1]
  eq(att.ok, true, vim.inspect(att))
  local b = checklist.find(id.B, root)
  local dir = fsio.dirname(b.path) .. "/" .. b.slug
  fsio.mkdirp(dir .. "/assets/image")
  local text = fsio.read(b.path)
  fsio.write_atomic(dir .. "/" .. b.slug .. ".md", text)
  fsio.write_atomic(dir .. "/assets/image/pic.png", "PNG")
  fsio.remove(b.path)
  eq(checklist.find(id.B, root).folder, true, "B is in the folder form")
  local mb = one({ op = "entry_relist", id = id.B, list = other })
  eq(mb.ok, true, vim.inspect(mb))
  local nb = other .. "/" .. b.slug
  local fb = checklist.find(nb, root)
  eq(fb.folder, true, "relist folder: still the folder form")
  eq(
    fsio.read(fsio.dirname(fb.path) .. "/assets/image/pic.png"),
    "PNG",
    "relist folder: the attachment moved"
  )
  eq(fsio.is_dir(dir), false, "relist folder: the old folder is gone")
  eq(entry(nb).favorite, true, "relist folder: still a favorite")
  eq(entry(nb).body, "Text bleibt", "relist folder: its text")
  eq(order(other), "B", "relist folder: B alone in the other list")

  -- ── refusals ───────────────────────────────────────────────────────────────
  eq(
    one({ op = "entry_relist", id = id.C, list = list }).error.code,
    "invalid_argument",
    "same list"
  )
  eq(
    one({ op = "entry_relist", id = id.C, list = "_list-nope" }).error.code,
    "not_found",
    "no such list"
  )
  eq(
    one({ op = "entry_relist", id = id.C, list = "x" }).error.code,
    "invalid_argument",
    "no list id"
  )
  eq(one({ op = "entry_relist", id = id.C }).error.code, "invalid_argument", "list missing")
  local stale = one({ op = "entry_relist", id = id.C, list = other, if_match = "nope" })
  eq(stale.error.code, "conflict", "if_match of another version")
  eq(order(list), "A C D", "nothing moved on a refusal")
  -- the slug is taken in the target list
  local twin = one({
    op = "entry_add",
    id = other .. "/" .. select(2, checklist.split_id(id.C)),
    title = "Zwilling",
  })
  eq(twin.ok, true, vim.inspect(twin))
  eq(one({ op = "entry_relist", id = id.C, list = other }).error.code, "exists", "slug taken there")
  eq(order(list), "A C D", "slug taken: nothing moved")

  -- a dry run writes nothing
  local dry = ops.run(
    { dry_run = true, ops = { { op = "entry_relist", id = id.A, list = other } } },
    { root = root, today = F.TODAY }
  )
  eq(dry.results[1].outcome, "would_move", "dry run: would_move")
  eq(order(list), "A C D", "dry run: nothing moved")
end
