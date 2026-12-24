-- TESTS/tasks_contact_attach_spec.lua -- attachments of a contact: `attach`, `folderize` and `board_save` on a contact id
-- (`<area>/CONTACTS/<slug>.md` becomes `<slug>/<slug>.md`). Nothing a contact holds is ever lost on the way: one case
-- per form (plain, folder, both, a folder that is there already) and one per step the conversion can stop at (the move,
-- the links, the copy, the way back), a writer in between, a delete that meets an attachment, a link out of the vault.
-- @scans-data: the folders it lists are the fixture vault in the temp folder

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local contacts = require("tasks_nvim.contacts")
  local fsio = require("tasks_nvim.fsio")
  local mutate = require("tasks_nvim.mutate")
  local ops_mod = require("tasks_nvim.ops")

  local root = F.vault(H)
  local dir = root .. "/lib.nvim/CONTACTS"
  local uploads = H.tmpdir() .. "/uploads"
  F.task(H, root, "lib.nvim", "prep", F.meta("Prep", "open"))
  require("tasks_nvim.index").write_area("lib.nvim", { root = root })
  H.write(uploads .. "/card.png", "png")
  H.write(uploads .. "/board.json", '{"strokes":[]}')

  local MAIL = "rick@example.org"
  local PHONE = "+43 1 2345678"

  ---@param name string
  ---@param extra? string
  ---@return string
  local function text_of(name, extra)
    return table.concat({
      "---",
      'name: "' .. name .. '"',
      'org: "Beispiel GmbH"',
      "emails: [" .. MAIL .. "]",
      'phones: ["' .. PHONE .. '"]',
      "tz: Europe/Vienna",
      "tags: [kunde]",
      "shoe_size: 44",
      "created: 2026-01-02",
      "updated: 2026-01-02",
      "---",
      "",
      "Knows the old setup, see [the task](../ROADMAP/tasks/prep.md).",
      "",
      "## Notizen",
      "Likes tea." .. (extra or ""),
      "",
    }, "\n")
  end
  ---@return string id
  ---@return string text
  local function contact(slug, text)
    text = text or text_of(slug)
    H.write(dir .. "/" .. slug .. ".md", text)
    return "lib.nvim/" .. slug, text
  end
  local function find(id)
    return assert(contacts.find(id, { root = root }))
  end
  local function one(op, dry)
    local doc = assert(
      ops_mod.run(
        { ops = { op }, dry_run = dry or nil },
        { root = root, today = F.TODAY, attach = { upload_dir = uploads } }
      )
    )
    eq(doc.kind, "tasks.result", vim.inspect(doc))
    local answer = vim.json.encode(doc)
    ok(not answer:find(root, 1, true), "the answer names a path of this machine: " .. answer)
    -- only an inverse may hold the address: there it is the data that puts the contact back
    local entry = vim.deepcopy(doc.results[1])
    entry.inverse = nil
    answer = vim.json.encode(entry)
    ok(not answer:find(MAIL, 1, true), "the answer names a mail address: " .. answer)
    return doc.results[1]
  end
  local function attach(id, name, dry)
    return one({ op = "attach", id = id, from = "upload", upload = "card.png", name = name }, dry)
  end
  ---Everything a contact file says besides `updated` and the depth of its links.
  local function content(text)
    return (text:gsub("updated: [%d-]+", "updated: X"):gsub("%.%./%.%./ROADMAP", "../ROADMAP"))
  end
  ---The files below CONTACTS with their bytes.
  local function tree()
    local out = {}
    for name, kind in vim.fs.dir(dir, { depth = 5 }) do
      out[name] = kind == "file" and H.read(dir .. "/" .. name) or "(folder)"
    end
    return out
  end
  ---Replace functions of `fsio` while `body` runs, whatever it does.
  local function stubbed(stubs, body)
    local real = {}
    for key, fn in pairs(stubs) do
      real[key] = fsio[key]
      fsio[key] = fn
    end
    local ran, err = pcall(body)
    for key, fn in pairs(real) do
      fsio[key] = fn
    end
    assert(ran, err)
  end

  -- ── a plain file: it becomes the folder form and says what it said ──
  local id, before = contact("rick")
  local model_before = find(id)
  local untouched = tree()
  eq(attach(id, "card.png", true).outcome, "would_change")
  eq(tree(), untouched, "a dry run writes nothing")
  local made = attach(id, "card.png")
  eq(made.outcome, "changed", vim.inspect(made))
  eq(made.file, "lib.nvim/CONTACTS/rick/rick.md")
  eq(made.asset, "assets/card.png")
  eq(made.link, "![card.png](assets/card.png)")
  eq(made.etag_before, model_before.etag)
  ok(not H.exists(dir .. "/rick.md"), "the plain file moved")
  local rick = find(id)
  eq(rick.folder, true)
  eq(made.etag_after, rick.etag)
  eq(rick.updated, F.TODAY)
  for _, key in ipairs({ "name", "org", "emails", "phones", "tz", "tags", "created", "notes" }) do
    eq(rick[key], model_before[key], key)
  end
  ok(rick.valid, vim.inspect(rick.errors))
  local after = H.read(rick.path)
  eq(content(after), content(before), "every other byte stays, an unknown key too")
  has(after, "](../../ROADMAP/tasks/prep.md)", "its link names the same file")
  eq(H.read(dir .. "/rick/assets/card.png"), "png")
  eq(contacts.find("lib.nvim/rick", { root = root }).id, id)

  -- ── the folder form: a second file, a taken name, and the other operations go on ──
  eq(attach(id, "card.png").asset, "assets/card-2.png", "an attachment is never replaced")
  eq(H.read(dir .. "/rick/assets/card.png"), "png")
  eq(one({ op = "contact_set", id = id, patch = { role = "Lead" } }).ok, true)
  eq(one({ op = "append_note", id = id, text = "sent the card" }).ok, true)
  eq(find(id).role, "Lead")
  has(find(id).notes, "sent the card")
  local gone = one({ op = "contact_delete", id = id })
  eq(gone.error.code, "conflict", vim.inspect(gone))
  ok(H.exists(dir .. "/rick/assets/card-2.png"))

  -- line ends of Windows stay
  local crlf = contact("carl", (text_of("Carl"):gsub("\n", "\r\n")))
  eq(attach(crlf, "card.png").ok, true)
  local carl = assert(io.open(find(crlf).path, "rb")):read("*a")
  eq(select(2, carl:gsub("\r\n", "")), select(2, carl:gsub("\n", "")), "every line ends in CRLF")
  has(carl, "shoe_size: 44")

  -- ── folderize, and the links of other files to the contact ──
  local anna = contact("anna")
  contact("friend", text_of("Friend", " Works with [Anna](anna.md)."))
  F.task(
    H,
    root,
    "lib.nvim",
    "call",
    F.meta("Call", "open"),
    "\nCall [Anna](../../CONTACTS/anna.md).\n"
  )
  local f1 = assert(mutate.folderize(anna, { root = root }))
  eq(f1.changed, true)
  eq(content(H.read(f1.path)), content(text_of("anna")))
  has(H.read(dir .. "/friend.md"), "[Anna](anna/anna.md)", "a link of another contact follows")
  has(H.read(root .. "/lib.nvim/ROADMAP/tasks/call.md"), "(../../CONTACTS/anna/anna.md)")
  local f2 = assert(mutate.folderize(anna, { root = root }))
  eq(f2.changed, false)
  eq(f2.path, f1.path)

  -- ── a whiteboard ──
  local bob = contact("bob")
  local board =
    { op = "board_save", id = bob, name = "sketch", format = "ink", upload = "board.json" }
  local saved = one(board)
  eq(saved.outcome, "created", vim.inspect(saved))
  eq(saved.file, "lib.nvim/CONTACTS/bob/bob.md")
  ok(H.exists(dir .. "/bob/assets/boards/sketch.ink.json"))
  eq(content(H.read(find(bob).path)), content(text_of("bob")))
  eq(one(board).error.code, "conflict")

  -- ── a folder that is there already: refused, nothing in it and nothing of the contact changes ──
  local eve = contact("eve")
  H.write(dir .. "/eve/old-card.txt", "left by hand")
  local zoe = contact("zoe")
  vim.fn.mkdir(dir .. "/zoe", "p")
  local both = contact("both")
  H.write(dir .. "/both/both.md", text_of("The other one"))
  untouched = tree()
  for _, blocked in ipairs({ eve, zoe, both }) do
    local r = attach(blocked, "card.png")
    eq(r.ok, false, blocked)
    has(r.error.message, blocked == both and "as file and as folder" or "folder already exists")
    eq(
      one({ op = "board_save", id = blocked, name = "b", format = "ink", upload = "board.json" }).ok,
      false
    )
    ok(not mutate.folderize(blocked, { root = root }))
  end
  eq(tree(), untouched)

  -- ── it stops half way: the contact is what it was, byte for byte ──
  local function fail(what)
    return function()
      return false, "stubbed " .. what
    end
  end
  local mia = contact("mia")
  untouched = tree()
  local real_rename, real_write = fsio.rename, fsio.write_atomic
  stubbed({ rename = fail("move") }, function()
    has(attach(mia, "card.png").error.message, "stubbed move")
  end)
  eq(tree(), untouched, "the move failed")
  stubbed({ write_atomic = fail("write") }, function()
    has(attach(mia, "card.png").error.message, "stubbed write")
  end)
  eq(tree(), untouched, "writing its links failed")
  stubbed({ copy_whole = fail("copy") }, function()
    has(attach(mia, "card.png").error.message, "stubbed copy")
  end)
  eq(tree(), untouched, "the copy failed")

  -- the way back fails as well: the file stays in its folder, whole and readable
  local renames = 0
  local function rename_once(from, to)
    renames = renames + 1
    if renames == 1 then
      return real_rename(from, to)
    end
    return false, "stubbed move back"
  end
  stubbed({ write_atomic = fail("write"), rename = rename_once }, function()
    has(attach(mia, "card.png").error.message, "links one folder too high")
  end)
  eq(H.read(find(mia).path), text_of("mia"))
  eq(find(mia).folder, true)

  -- somebody writes the contact between the conversion and a copy that fails: that change stays
  local ned = contact("ned")
  stubbed({
    copy_whole = function()
      local path = find(ned).path
      assert(real_write(path, (H.read(path):gsub("Likes tea", "Likes coffee"))))
      return false, "stubbed copy"
    end,
  }, function()
    eq(attach(ned, "card.png").ok, false)
  end)
  has(find(ned).notes, "Likes coffee")

  -- the conversion holds the lock every writer of the contact takes
  local lea = contact("lea")
  local locked
  stubbed({
    rename = function(from, to)
      locked = vim.uv.fs_stat(dir .. "/.lea.md.lock") ~= nil
      return real_rename(from, to)
    end,
  }, function()
    eq(attach(lea, "card.png").ok, true)
  end)
  eq(locked, true, "the move happens under the lock of the plain file")
  ok(not H.exists(dir .. "/.lea.md.lock"), "and no lock stays behind")

  -- ── an attachment that arrives while a delete waits for the lock is not left without its contact ──
  local tom = contact("tom")
  assert(mutate.folderize(tom, { root = root }))
  local real_lock = fsio.with_lock
  stubbed({
    with_lock = function(path, fn, opts)
      H.write(dir .. "/tom/assets/late.txt", "late")
      return real_lock(path, fn, opts)
    end,
  }, function()
    eq(one({ op = "contact_delete", id = tom }).error.code, "conflict")
  end)
  eq(find(tom).name, "tom")
  -- the folder form with nothing attached still goes whole
  local uma = contact("uma")
  assert(mutate.folderize(uma, { root = root }))
  eq(one({ op = "contact_delete", id = uma }).outcome, "deleted")
  ok(not H.exists(dir .. "/uma"))

  -- ── `updated` cannot be written: attached all the same, and the note names no address ──
  local bad =
    contact("bad", "---\nname: Bad\n" .. MAIL .. "\n\nText, the frontmatter is not closed.\n")
  local noted = attach(bad, "card.png")
  eq(noted.ok, true, vim.inspect(noted))
  has(noted.notes[1], "updated was not set")
  has(H.read(find(bad).path), MAIL, "the line stays in the file")
  local fm = require("lib.nvim.markdown.frontmatter")
  local real_update = fm.update
  fm.update = function()
    return false, "cannot read the line " .. MAIL
  end
  local ran, quoted = pcall(attach, bad, "card.png")
  fm.update = real_update
  assert(ran, quoted)
  has(quoted.notes[1], "cannot read the line")

  -- ── a link out of the vault: nothing is written through it ──
  local outside = H.tmpdir()
  H.write(outside .. "/far/far.md", text_of("Far"))
  H.write(outside .. "/near.md", "See [Vic](../../lib.nvim/CONTACTS/vic.md).\n")
  local link = vim.uv.fs_symlink(outside .. "/far", dir .. "/far", { junction = true, dir = true })
  local area_link =
    vim.uv.fs_symlink(outside, root .. "/cascade.nvim/CONTACTS", { junction = true, dir = true })
  if not (link and area_link) then
    print("n/a  no symbolic link or junction can be made here")
    return
  end
  local far = attach("lib.nvim/far", "card.png")
  eq(far.ok, false)
  has(far.error.message, "symbolic link")
  eq(H.read(outside .. "/far/far.md"), text_of("Far"))
  ok(not H.exists(outside .. "/far/assets"))
  local vic = contact("vic")
  assert(mutate.folderize(vic, { root = root }))
  eq(H.read(outside .. "/near.md"), "See [Vic](../../lib.nvim/CONTACTS/vic.md).\n")
end
