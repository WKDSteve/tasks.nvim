-- TESTS/tasks_time_attach_spec.lua -- attachments of a calendar entry, bound to the stable key `aid` (not `#n`): the
-- key validator, the line round-trip, the sum that ignores the key, that `set` does not change it, that `merge` keeps
-- it when an import rewrites a line (so an attachment is never unbound), and the write door `time_attach`/`time_detach`
-- with the files laid out per entry under `assets/<aid>/<kind>/`. Every name, date and time is invented.
-- @scans-data: the folders it lists are the fixture vault in the temp folder

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local api = require("tasks_nvim.api")
  local ops_mod = require("tasks_nvim.ops")
  local te = require("tasks_nvim.time_entries")
  local fsio = require("tasks_nvim.fsio")

  local root = F.vault(H)
  local AREA = "lib.nvim"

  -- an upload folder with a file the caller "handed over"
  local inbox = H.tmpdir() .. "/uploads"
  vim.fn.mkdir(inbox, "p")
  local function put(name, text)
    local fd = assert(io.open(inbox .. "/" .. name, "wb"))
    fd:write(text)
    fd:close()
  end

  local function run(op, attach)
    local doc, err = ops_mod.run(
      { ops = { op } },
      { root = root, today = F.TODAY, attach = attach }
    )
    assert(
      doc,
      "ops: " .. (type(err) == "table" and (err.message or vim.json.encode(err)) or tostring(err))
    )
    return doc.results[1]
  end
  local function entries(params)
    local text = api.call("time_entries", { params = params }, { root = root, today = F.TODAY })
    return vim.json.decode(text)
  end
  local function item_of(id)
    local d = entries({ since = "2027-03-01", ["until"] = "2027-03-31" })
    for _, it in ipairs(d.items) do
      if it.id == id then
        return it
      end
    end
  end

  -- ── the key validator ──
  ok(te.is_aid("abc123"), "six lowercase word characters is a key")
  ok(te.is_aid("deadbeef1234"), "letters and digits are a key")
  ok(not te.is_aid("abc12"), "under six is no key")
  ok(not te.is_aid("Abc123"), "a capital letter is no key")
  ok(not te.is_aid("abc 12"), "a blank is no key")
  ok(not te.is_aid(("a"):rep(33)), "over 32 is no key")

  -- ── the line both ways; the key is not part of the sum ──
  local line =
    "- 09:00-10:00 work: Case {aid=keepaid12 source=demo key=k1 certainty=likely sum=6f1d1f0c0c11}"
  local e = assert(te.parse_line(line))
  eq(e.aid, "keepaid12", "the key is read from the braces")
  eq(te.entry_line(e), line, "the line reads back as it was written")
  local no_aid = assert(
    te.parse_line("- 09:00-10:00 work: Case {source=demo key=k1 certainty=likely sum=6f1d1f0c0c11}")
  )
  eq(te.sum_of(e), te.sum_of(no_aid), "the key is engine metadata, not part of the sum")

  -- ── an import keeps the key of the entry it rewrites (an attachment is never unbound) ──
  local old = {
    n = 1,
    source = "demo",
    key = "k1",
    sum = "oldsum",
    certainty = "likely",
    aid = "keepaid12",
    all_day = false,
    start = "09:00",
    ["end"] = "10:00",
    type = "work",
    title = "Case",
    tags = {},
    note = "",
    minutes = 60,
    edited = false,
  }
  local incoming = {
    source = "demo",
    key = "k1",
    sum = "newsum",
    certainty = "likely",
    all_day = false,
    start = "09:00",
    ["end"] = "10:30",
    type = "work",
    title = "Case longer",
    tags = {},
    note = "",
    minutes = 90,
  }
  local merged = te.merge({ old }, { incoming }, "demo")
  eq(merged.replaced, 1, "the entry is replaced by the newer import")
  eq(merged.entries[1].aid, "keepaid12", "the replaced entry keeps its stable key")

  -- ── the write door: add an entry, attach a file, read it back, attach another, detach ──
  local added = run({
    op = "time_add",
    area = AREA,
    date = "2027-03-10",
    entry = { start = "09:00", ["end"] = "10:00", type = "work", title = "Cutover" },
  })
  ok(added.ok, "time_add")
  ok(item_of(added.id) and item_of(added.id).aid == nil, "a fresh entry has no key and no assets")

  put("shot.png", "\137PNG\r\nfirst")
  local att = run({
    op = "time_attach",
    id = added.id,
    from = "upload",
    upload = "shot.png",
    name = "cutover.png",
    aid = "deadbeef12",
  }, { upload_dir = inbox })
  eq(att.ok, true, vim.inspect(att))
  eq(att.aid, "deadbeef12", "the entry got its stable key")
  eq(
    att.asset.link,
    "lib.nvim/TIME/assets/deadbeef12/screenshots/cutover.png",
    "the link is vault-relative"
  )
  ok(
    fsio.is_file(root .. "/lib.nvim/TIME/assets/deadbeef12/screenshots/cutover.png"),
    "the file is in the entry's asset folder"
  )
  ok(att.inverse and att.inverse.op == "time_detach", "the inverse detaches")

  -- the entry now reads back with the key and the asset
  local it = item_of(added.id)
  eq(it.aid, "deadbeef12", "time_entries carries the key")
  eq(#it.assets, 1, "one asset")
  eq(it.assets[1].name, "cutover.png")
  eq(it.assets[1].kind, "screenshot")

  -- the key is engine-assigned: a patch may not change it
  local patched = run({ op = "time_set", id = added.id, patch = { aid = "other0000" } })
  eq(patched.ok, false, "a patch that sets the key is refused")
  eq(patched.error.code, "invalid_argument")

  -- a second file of the same name gets a counter, the first is not replaced
  put("shot2.png", "\137PNG\r\nsecond")
  local again = run({
    op = "time_attach",
    id = added.id,
    from = "upload",
    upload = "shot2.png",
    name = "cutover.png",
  }, { upload_dir = inbox })
  eq(again.asset.name, "cutover-2.png", "a taken name gets a counter")
  eq(#item_of(added.id).assets, 2, "two assets now")

  -- detach the first; the file goes, the other stays
  local det = run({ op = "time_detach", id = added.id, name = "cutover.png" })
  eq(det.ok, true, vim.inspect(det))
  ok(
    not fsio.is_file(root .. "/lib.nvim/TIME/assets/deadbeef12/screenshots/cutover.png"),
    "the detached file is gone"
  )
  local left = item_of(added.id)
  eq(#left.assets, 1, "one asset left")
  eq(left.assets[1].name, "cutover-2.png")
  eq(left.aid, "deadbeef12", "the key stays after a detach")

  -- detaching a name that is not there is not_found
  local miss = run({ op = "time_detach", id = added.id, name = "nope.png" })
  eq(miss.ok, false, "detaching a missing asset is refused")
  eq(miss.error.code, "not_found")

  -- a detach name with a path step is refused up front, in a dry run too: no existence probe of a path with `..`
  local trav = run({ op = "time_detach", id = added.id, name = "../../secret.png" })
  eq(trav.ok, false, "a traversal name is refused")
  eq(trav.error.code, "invalid_argument", "a traversal name is an invalid argument, not not_found")
  local trav_dry = ops_mod.run(
    { ops = { { op = "time_detach", id = added.id, name = "../../secret.png" } }, dry_run = true },
    { root = root, today = F.TODAY }
  ).results[1]
  eq(trav_dry.ok, false, "a traversal name is refused in a dry run too")
  eq(trav_dry.error.code, "invalid_argument", "the dry run does not probe a `..` path")
end
