-- TESTS/tasks_contact_text_spec.lua -- the text and the notes of an existing contact by operation (capability
-- `contact_text`): `set_body`, `set_section` and `append_note` take a contact id, write under the lock of the contact
-- file on the version `if_match` names, set `updated`, answer an `inverse` and never name a mail address or a phone
-- number in a failure. `tick_step` and `add_steps` take no contact.
-- @scans-data: the folders it lists are the fixture vault in the temp folder

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local contacts = require("tasks_nvim.contacts")
  local contract = require("tasks_nvim.contract")
  local fsio = require("tasks_nvim.fsio")
  local ops_mod = require("tasks_nvim.ops")

  local root = F.vault(H)
  require("tasks_nvim.index").write_area("lib.nvim", { root = root })

  local MAIL = "rick@example.org"
  local function contact_file(slug, body)
    local path = root .. "/lib.nvim/CONTACTS/" .. slug .. ".md"
    H.write(
      path,
      table.concat({
        "---",
        'name: "Rick Beispiel"',
        "emails: [" .. MAIL .. "]",
        "created: 2026-10-01",
        "updated: 2026-10-01",
        "---",
        "",
        body,
      }, "\n")
    )
    return path
  end
  local function one(op, dry)
    local doc, err = ops_mod.run(
      { ops = { op }, dry_run = dry or nil },
      { root = root, today = F.TODAY }
    )
    assert(doc, tostring(err))
    eq(doc.kind, "tasks.result", vim.inspect(doc))
    return doc.results[1]
  end
  local function read(id)
    return assert(contacts.find(id, { root = root }))
  end
  local function file_etag(path)
    return fsio.etag(assert(fsio.read(path)))
  end

  ok(vim.tbl_contains(contract.CAPABILITIES, "contact_text"), "the capability contact_text")

  local path = contact_file("rick", "Met at the fair.\n\n## Notizen\n\nPrefers mail.\n")
  local id = "lib.nvim/rick"

  -- ── set_body ──
  local before = read(id)
  local dry = one({ op = "set_body", id = id, body = "Changed in a dry run." }, true)
  ok(dry.ok, vim.inspect(dry))
  eq(dry.outcome, "would_change")
  eq(read(id).body, before.body, "a dry run writes nothing")

  local e0 = file_etag(path)
  local r = one({
    op = "set_body",
    id = id,
    body = "Met at the fair in May.\n\n## Notizen\n\nCall first.",
    if_match = e0,
  })
  ok(r.ok, vim.inspect(r))
  eq(r.outcome, "changed")
  eq(r.etag_before, e0)
  eq(r.etag_after, file_etag(path))
  eq(r.changed_ids, { id })
  local c = read(id)
  has(c.body, "Met at the fair in May.")
  eq(vim.trim(c.notes), "Call first.")
  eq(c.updated, F.TODAY, "set_body sets updated")
  eq(c.emails, { MAIL }, "the frontmatter stays")
  ok(r.inverse and r.inverse.op == "set_body", vim.inspect(r.inverse))
  eq(r.inverse.id, id)
  eq(r.inverse.if_match, r.etag_after)
  -- the undo brings the old text back
  local back = one(r.inverse)
  ok(back.ok, vim.inspect(back))
  has(read(id).body, "Met at the fair.")
  eq(vim.trim(read(id).notes), "Prefers mail.")

  -- ── set_section: the notes of a contact ──
  local s = one({
    op = "set_section",
    id = id,
    heading = "## Notizen",
    text = "Speaks German.\n\nLikes tea.",
  })
  ok(s.ok, vim.inspect(s))
  eq(s.outcome, "changed")
  eq(vim.trim(read(id).notes), "Speaks German.\n\nLikes tea.")
  has(read(id).body, "Met at the fair.", "the free text stays")
  ok(s.inverse and s.inverse.op == "set_section", vim.inspect(s.inverse))
  eq(s.inverse.text, "Prefers mail.")
  eq(
    one({
      op = "set_section",
      id = id,
      heading = "## Notizen",
      text = "Speaks German.\n\nLikes tea.",
    }).outcome,
    "unchanged"
  )
  ok(one(s.inverse).ok)
  eq(vim.trim(read(id).notes), "Prefers mail.")

  -- ── append_note ──
  local n = one({ op = "append_note", id = id, text = "Asked about the offer." })
  ok(n.ok, vim.inspect(n))
  eq(n.outcome, "changed")
  eq(n.inverse, nil, "append_note has no inverse")
  has(read(id).notes, "- " .. F.TODAY .. ": Asked about the offer.")
  has(read(id).notes, "Prefers mail.")

  -- a contact without a notes section gets one
  local bare_path = contact_file("bare", "Only a line.\n")
  ok(one({ op = "append_note", id = "lib.nvim/bare", text = "First note." }).ok)
  has(read("lib.nvim/bare").notes, "First note.")
  has(assert(fsio.read(bare_path)), "## Notizen")

  -- ── refusals ──
  local stale = one({ op = "set_body", id = id, body = "x", if_match = "sha256:0000000000000000" })
  eq(stale.ok, false)
  eq(stale.error.code, "conflict")
  eq(one({ op = "append_note", id = id, text = "two\nlines" }).ok, false)
  eq(one({ op = "set_section", id = id, heading = "## Notizen", text = "## Other" }).ok, false)
  -- a contact has no steps
  eq(one({ op = "add_steps", id = id, steps = { "a step" } }).ok, false)
  eq(one({ op = "tick_step", id = id, n = 1 }).ok, false)

  -- ── no phone number in a failure: a contact named after its number ──
  local NUM = "436641234567"
  contact_file(NUM, "## Notizen\n")
  local f = one({
    op = "set_body",
    id = "lib.nvim/" .. NUM,
    body = "x",
    if_match = "sha256:0000000000000000",
  })
  eq(f.ok, false)
  eq(f.error.code, "conflict")
  ok(not f.error.message:find("1234567", 1, true), "the number is scrubbed: " .. f.error.message)
  has(f.error.message, "sha256:0000000000000000", "the version tag stays readable")
  local f2 = one({
    op = "append_note",
    id = "lib.nvim/" .. NUM,
    text = "x",
    if_match = "sha256:0000000000000000",
  })
  ok(not f2.error.message:find("1234567", 1, true), f2.error.message)
  local f3 = one({
    op = "set_section",
    id = "lib.nvim/" .. NUM,
    heading = "## Notizen",
    text = "x",
    if_match = "sha256:1",
  })
  ok(not f3.error.message:find("1234567", 1, true), f3.error.message)
end
