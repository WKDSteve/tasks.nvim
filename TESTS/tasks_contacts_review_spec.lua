-- TESTS/tasks_contacts_review_spec.lua -- smaller faults of the contacts: a dry run of an import names the ids the real
-- run makes, a second bad entry of a kind is refused, a mail address is a duplicate in any case (beyond ASCII too), an id
-- in another case finds no contact, a lone CR in a note does not break a vCard line, and an error of `tasks.contacts`
-- or `tasks.contact` does not say back a mail address or a number of the request.
-- @scans-data: the folders it lists are the fixture vault in the temp folder

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local api = require("tasks_nvim.api")
  local contacts = require("tasks_nvim.contacts")
  local io_ = require("tasks_nvim.contacts_io")
  local ops_mod = require("tasks_nvim.ops")

  local root = F.vault(H)
  local function one(op)
    local doc = assert(ops_mod.run({ ops = { op } }, { root = root, today = F.TODAY }))
    return doc.results[1], vim.json.encode(doc)
  end
  local function card(fn, more)
    return "BEGIN:VCARD\r\nVERSION:3.0\r\nFN:" .. fn .. "\r\n" .. (more or "") .. "END:VCARD\r\n"
  end
  local function import(text, dry)
    return assert(
      io_.import_text(
        text,
        "lib.nvim",
        { root = root, today = F.TODAY, format = "vcf", dry_run = dry }
      )
    )
  end
  local function ids(rep)
    return vim.tbl_map(function(c)
      return c.id
    end, rep.created)
  end

  -- 1. a dry run names the ids the real run makes, also when a later slug is taken on disk already
  H.write(root .. "/lib.nvim/CONTACTS/anna-2.md", "---\nname: Anna Zwei\n---\n\nThere.\n")
  local two_annas = card("Anna", "EMAIL:anna.one@example.org\r\n")
    .. card("Anna", "EMAIL:anna.two@example.org\r\n")
  local dry = import(two_annas, true)
  local real = import(two_annas)
  eq(ids(real), { "lib.nvim/anna", "lib.nvim/anna-3" }, vim.inspect(real))
  eq(ids(dry), ids(real), "the dry run named other ids than the import made")

  -- 2. a file with a bad mail address already refuses a second one, and takes a good one before it
  H.write(
    root .. "/lib.nvim/CONTACTS/half-bad.md",
    "---\nname: Half Bad\nemails: [one@@bad]\n---\n\nX.\n"
  )
  local second, second_doc = one({
    op = "contact_set",
    id = "lib.nvim/half-bad",
    patch = { emails = { "one@@bad", "two@@bad" } },
  })
  eq(second.ok, false, second_doc)
  eq(second.error.code, "invalid_argument", second_doc)
  local before_good, good_doc = one({
    op = "contact_set",
    id = "lib.nvim/half-bad",
    patch = { emails = { "fine@example.org", "one@@bad" } },
  })
  eq(before_good.ok, true, good_doc)

  -- 3. a mail address is a duplicate in any case, beyond ASCII as well
  H.write(
    root .. "/lib.nvim/CONTACTS/joerg.md",
    "---\nname: Jörg\nemails: [jörg@example.de]\n---\n\nX.\n"
  )
  local upper = import(card("Jörg Groß", "EMAIL:JÖRG@example.de\r\n"), true)
  eq(#upper.created, 0, vim.inspect(upper))
  eq(upper.duplicates[1] and upper.duplicates[1].of, "lib.nvim/joerg", vim.inspect(upper))
  local by_mail = contacts.index(assert(contacts.area("lib.nvim", { root = root })))
  eq(contacts.resolve({ email = "JÖRG@EXAMPLE.DE" }, by_mail), "lib.nvim/joerg")

  -- 4. an id in another case than the file finds no contact (on Windows and macOS the path lookup would)
  H.write(root .. "/lib.nvim/CONTACTS/Case-Anna.md", "---\nname: Case Anna\n---\n\nX.\n")
  eq(contacts.find("lib.nvim/case-anna", { root = root }), nil, "a second id for Case-Anna.md")
  H.write(
    root .. "/lib.nvim/CONTACTS/Folder-Anna/Folder-Anna.md",
    "---\nname: Folder Anna\n---\n\nX.\n"
  )
  eq(contacts.find("lib.nvim/folder-anna", { root = root }), nil, "a second id for Folder-Anna/")
  local cased, cased_doc =
    one({ op = "contact_set", id = "lib.nvim/case-anna", patch = { role = "x" } })
  eq(cased.ok, false, cased_doc)

  -- 5. a lone CR in a note is a line break of the note, not of the vCard
  local vcf = io_.write_vcf({
    { name = "Cr Note", emails = {}, phones = {}, tags = {}, notes = "one\rtwo\r\nthree" },
  })
  ok(not vcf:gsub("\r\n", ""):find("\r", 1, true), "a lone CR in the vCard: " .. vim.inspect(vcf))
  local back = io_.parse_vcf(vcf)
  eq(#back, 1, vim.inspect(back))
  eq(back[1].notes, "one\ntwo\nthree")

  -- 6. an error of tasks.contacts and tasks.contact does not say back a mail address or a number of the request
  local function read_call(method, params)
    return api.call(method, vim.json.encode({ params = params }), { root = root })
  end
  local area_err = read_call("contacts", { area = "leak@example.org" })
  has(area_err, "unknown area", area_err)
  ok(not area_err:find("leak@example.org", 1, true), "the area named a mail address: " .. area_err)
  local id_err = read_call("contact", { id = "lib.nvim/+49 30 1234567" })
  has(id_err, "invalid_argument", id_err)
  ok(not id_err:find("1234567", 1, true), "the id named a number: " .. id_err)

  -- 7. the revision of tasks.contact follows another holder of the same address, also when the address has a capital
  -- beyond ASCII (the index keys by `mail_key`, the lookup must too); a pure ASCII pair beside it
  local function rev_of(id)
    local doc = vim.json.decode((read_call("contact", { id = id })))
    ok(type(doc.rev) == "string", "a revision: " .. vim.inspect(doc))
    return doc.rev
  end
  for _, pair in ipairs({
    { "upper-joerg", "JÖRG@x.de", "lower-joerg", "jörg@x.de" },
    { "upper-anna", "Anna@x.de", "lower-anna", "anna@x.de" },
  }) do
    local first, first_mail, other, other_mail = pair[1], pair[2], pair[3], pair[4]
    H.write(
      root .. "/lib.nvim/CONTACTS/" .. first .. ".md",
      "---\nname: First\nemails: [" .. first_mail .. "]\n---\n\nX.\n"
    )
    H.write(
      root .. "/lib.nvim/CONTACTS/" .. other .. ".md",
      "---\nname: Second\nemails: [" .. other_mail .. "]\n---\n\nX.\n"
    )
    local before = rev_of("lib.nvim/" .. first)
    local changed, changed_doc =
      one({ op = "contact_set", id = "lib.nvim/" .. other, patch = { role = "changed" } })
    eq(changed.ok, true, changed_doc)
    ok(
      rev_of("lib.nvim/" .. first) ~= before,
      first_mail .. ": the revision did not follow the holder " .. other_mail
    )
  end
end
