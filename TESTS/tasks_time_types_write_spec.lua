-- TESTS/tasks_time_types_write_spec.lua -- writing `<vault>/time-types.json` (`time_type_set`, `time_type_remove`,
-- `time_category_set`, `time_category_remove`) and reading it for that (`tasks.time_type_list`): only on the version read,
-- all or nothing, nothing used is removed, and what counts otherwise afterwards is said.
-- @scans-data (what it lists is a fixture vault in a temp folder)

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local contract = require("tasks_nvim.contract")
  local fsio = require("tasks_nvim.fsio")
  local ops = require("tasks_nvim.ops")
  local tt = require("tasks_nvim.time_types")

  local root = F.vault(H)
  local FILE = root .. "/time-types.json"
  local L = { de = "Verein", en = "Club" }

  local function send(op, dry)
    local doc = assert(ops.run({ ops = { op }, dry_run = dry }, { root = root, today = F.TODAY }))
    return doc.results[1]
  end
  local function etag()
    return assert(contract.time_type_list({}, { root = root })).etag or ""
  end
  ---Send on the version of now.
  local function now(name, id, patch, dry)
    return send({ op = name, id = id, patch = patch, if_match = etag() }, dry)
  end
  local function text()
    return fsio.read(FILE)
  end
  ---Refused, and the file is as it was.
  local function refused(entry, code, words, before)
    eq(entry.ok, false, words)
    eq(entry.error.code, code, entry.error.message)
    has(entry.error.message, words)
    eq(text(), before)
    return entry.error.details
  end
  local function day(folder, date, lines)
    H.write(
      ("%s/lib.nvim/%s/%s.md"):format(root, folder, date),
      ("---\ndate: %s\n---\n\n%s\n"):format(date, table.concat(lines, "\n"))
    )
  end

  -- ── without a file ──
  local doc = assert(contract.time_type_list({}, { root = root }))
  eq(doc.kind, "tasks.time_type_list")
  eq(doc.etag, nil)
  eq(doc.own.types, {})
  eq(#doc.time_types, #require("tasks_nvim.time_entries").TYPES)
  local none = send({ op = "time_category_set", id = "club_life", patch = { label = L } })
  refused(none, "invalid_argument", "if_match is needed", nil)
  local wrong = send({
    op = "time_category_set",
    id = "club_life",
    patch = { label = L, counts_as = "none" },
    if_match = "sha256:0123456789abcdef",
  })
  refused(wrong, "conflict", "is not the version", nil)
  eq(
    now("time_category_set", "club_life", { label = L, counts_as = "none" }, true).outcome,
    "would_create"
  )
  eq(text(), nil, "a dry run writes nothing")

  -- ── make ──
  local made = now("time_category_set", "club_life", { label = L, counts_as = "none", colour = 3 })
  eq(made.outcome, "created", vim.inspect(made.error))
  eq(made.file, "time-types.json")
  eq(made.etag_after, etag())
  eq(made.inverse.op, "time_category_remove")
  made = now("time_type_set", "club", { label = L, category = "club_life", mark = "V" })
  eq(made.outcome, "created", vim.inspect(made.error))
  eq(made.affected.entries, 0)
  eq(
    text(),
    table.concat({
      "{",
      '  "version": 1,',
      '  "categories": [',
      '    { "name": "club_life", "label": { "de": "Verein", "en": "Club" }, "counts_as": "none", "colour": 3 }',
      "  ],",
      '  "types": [',
      '    { "name": "club", "category": "club_life", "mark": "V", "label": { "de": "Verein", "en": "Club" } }',
      "  ]",
      "}",
      "",
    }, "\n")
  )
  now(
    "time_type_set",
    "choir",
    { label = { de = 'Chor "A/B" \\ Ö', en = "Choir" }, category = "club_life" }
  )
  has(text(), [["Chor \"A/B\" \\ Ö"]])
  eq(tt.load(root).book.labels.choir.de, 'Chor "A/B" \\ Ö')

  -- ── refused: the file stays as it was ──
  local before = text()
  for _, case in ipairs({
    { "time_type_set", "new", { label = L }, "category" },
    { "time_type_set", "new", { category = "club_life" }, "label" },
    { "time_type_set", "new", { category = "nowhere", label = L }, "not known" },
    { "time_type_set", "club_life", nil, "patch" },
    { "time_type_set", "break", { label = L }, "built in" },
    { "time_type_set", "work_time", { label = L, category = "club_life" }, "built in" },
    { "time_type_set", "Club", { label = L }, "lower-case" },
    { "time_type_set", "club", {}, "patch is empty" },
    { "time_type_set", "club", { name = "other" }, "unknown key 'name'" },
    { "time_type_set", "club", { counts_as = "work" }, "unknown key 'counts_as'" },
    { "time_type_set", "club", { label = { fr = "Club" } }, "label must be" },
    { "time_type_set", "club", { label = "Club" }, "label must be" },
    { "time_type_set", "club", { label = { de = "a\nb" } }, "label.de" },
    { "time_type_set", "club", { label = { de = "a\226\128\174b" } }, "label.de" },
    { "time_type_set", "club", { mark = "too long" }, "mark must be" },
    { "time_type_set", "club", { counts_as_work = "yes" }, "true or false" },
    { "time_type_set", "club", { hidden = 1 }, "hidden must be" },
    { "time_type_set", "club", { at = 3 }, "from 1 to 2" },
    { "time_type_set", "club", { at = 1.5 }, "from 1 to 2" },
    { "time_category_set", "break", { colour = 2 }, "built in" },
    { "time_category_set", "club_life", { counts_as = "play" }, "counts_as must be" },
    { "time_category_set", "club_life", { colour = 13 }, "colour must be" },
    { "time_category_set", "club_life", { colour = math.huge }, "colour must be" },
    { "time_category_set", "club_life", { label = vim.NIL }, "label must be" },
    { "time_category_remove", "work_time", nil, "built in" },
    { "time_type_remove", "lunch_break", nil, "built in" },
  }) do
    refused(now(case[1], case[2], case[3]), "invalid_argument", case[4], before)
  end
  refused(now("time_type_remove", "nothing"), "not_found", "no type 'nothing'", before)
  refused(
    send({ op = "time_type_set", id = "club", patch = { mark = "C" }, if_match = "" }),
    "conflict",
    "the change was made on none",
    before
  )

  -- ── change, place, hide; every step back gives the bytes of before ──
  ---@param name string
  ---@param id string
  ---@param patch table|nil
  local function there_and_back(name, id, patch, outcome)
    local was = text()
    local there = now(name, id, patch)
    eq(there.outcome, outcome or "changed", vim.inspect(there.error))
    ok(text() ~= was, "the file changed")
    local back = send(vim.json.decode(vim.json.encode(there.inverse)))
    eq(back.ok, true, vim.inspect(back.error))
    eq(text(), was, name .. " " .. id .. " is undone")
    local again = send(vim.json.decode(vim.json.encode(back.inverse)))
    eq(again.ok, true, vim.inspect(again.error))
    ok(text() ~= was, "and done again")
    send(vim.json.decode(vim.json.encode(again.inverse)))
    eq(text(), was)
  end
  there_and_back("time_type_set", "club", { mark = vim.NIL, label = { en = "Society" } })
  there_and_back("time_type_set", "club", { counts_as_work = true })
  there_and_back("time_type_set", "choir", { at = 1 })
  there_and_back("time_type_set", "club", { hidden = true })
  there_and_back("time_type_set", "travel", { hidden = true })
  there_and_back("time_category_set", "break", { hidden = true })
  there_and_back("time_category_set", "club_life", { colour = vim.NIL, label = { de = "Leben" } })
  there_and_back("time_type_remove", "club", nil, "removed")
  there_and_back("time_type_set", "band", { label = L, category = "break" }, "created")
  eq(now("time_type_set", "club", { mark = "V" }).outcome, "unchanged")
  eq(now("time_type_set", "club", { hidden = false }).inverse, nil)
  -- a hidden one that goes is not named in `hidden` any more, and comes back hidden
  now("time_type_set", "club", { hidden = true })
  there_and_back("time_type_remove", "club", nil, "removed")
  eq(tt.load(root).notes, {})
  now("time_type_set", "club", { hidden = false })
  eq(text(), before)

  -- ── what is used stays ──
  local details = refused(
    now("time_category_remove", "club_life"),
    "invalid_argument",
    "2 type(s) are in the category",
    before
  )
  eq(details.types, { "club", "choir" })
  day("TIME", "2026-11-02", { "- 08:00-09:00 club", "- 09:00-10:00 work" })
  day("STUDY", "2026-10-01", { "- 08:00-09:00 club" })
  details = refused(now("time_type_remove", "club"), "invalid_argument", "2 entries are", before)
  eq({ details.entries, details.since, details["until"] }, { 2, "2026-10-01", "2026-11-02" })
  eq(details.hint, "patch { hidden: true }")
  -- a day that cannot be read whole could name it
  day("TIME", "2026-11-03", { "- 08:00-09:00 choir work: what", "- 99:00 nonsense" })
  refused(now("time_type_remove", "choir"), "invalid_argument", "cannot be read whole", before)
  os.remove(root .. "/lib.nvim/TIME/2026-11-03.md")

  -- ── what counts otherwise ──
  local function affected(name, id, patch)
    local entry = now(name, id, patch, true)
    eq(entry.ok, true, vim.inspect(entry.error))
    eq(text(), before)
    return entry.affected
  end
  eq(affected("time_type_set", "club", { mark = "C" }), nil)
  eq(affected("time_type_set", "club", { hidden = true }), nil)
  local a = affected("time_type_set", "club", { reduces_target = true })
  eq({ a.entries, a.since, a["until"] }, { 1, "2026-11-02", "2026-11-02" }, "study has no target")
  eq(a.changes, { "reduces_target" })
  eq(a.types, { "club" })
  a = affected("time_category_set", "club_life", { counts_as = "work" })
  eq(a.types, { "club", "choir" })
  eq(a.changes, { "counts_as_work", "shared_minutes" })
  eq({ a.entries, a.since }, { 2, "2026-10-01" }, "shared minutes are counted in both calendars")
  -- a word nobody knew becomes a type
  day("TIME", "2026-11-04", { "- 08:00-09:00 band" })
  eq(affected("time_type_set", "band", { label = L, category = "club_life" }).entries, 1)
  day("TIME", "2026-11-05", { "- 99:00 nonsense" })
  eq(affected("time_type_set", "club", { reduces_target = true }).incomplete, true)
  eq(now("time_type_set", "club", { reduces_target = true }).affected.entries, 1)
  now("time_type_set", "club", { reduces_target = vim.NIL })
  eq(text(), before)

  -- ── a file the engine does not understand is not written ──
  local version = etag()
  for _, case in ipairs({
    { "{", "not a JSON object" },
    { '{ "version": 2 }', "unknown version" },
    { '{ "version": 1, "more": 1 }', "unknown key" },
    { '{ "version": 1, "types": [], "types": [] }', "given twice" },
    { '{ "version": 1, "types": [{ "name": "x" }] }', "mend it first" },
    { '{ "version": 1, "hidden": { "types": ["gone"] } }', "mend it first" },
  }) do
    H.write(FILE, case[1])
    refused(now("time_type_set", "travel", { hidden = true }), "invalid_argument", case[2], case[1])
    local d = assert(contract.time_type_list({}, { root = root }))
    eq(d.own, nil, "nothing to change")
    eq(#d.notes + #d.incomplete, 1)
  end
  H.write(FILE, before)
  eq(etag(), version)

  -- a file written by hand in another shape: read, and written in the one shape with the first change only
  local by_hand = '\239\187\191{"types":[],"version":1,\r\n"hidden":{"types":["travel","travel"]}}'
  H.write(FILE, by_hand)
  eq(now("time_type_set", "travel", { hidden = true }).outcome, "unchanged")
  eq(text(), by_hand)
  eq(now("time_type_set", "note", { hidden = true }).outcome, "changed")
  eq(
    text(),
    '{\n  "version": 1,\n  "hidden": { "types": ["travel", "note"], "categories": [] }\n}\n'
  )

  -- ── limits ──
  local many = { version = 1, categories = {}, types = {} }
  for i = 1, tt.MAX_TYPES do
    many.types[i] = { name = "t" .. i, label = L, category = "break" }
  end
  for i = 1, tt.MAX_CATEGORIES do
    many.categories[i] = { name = "c" .. i, label = L, counts_as = "none" }
  end
  H.write(FILE, vim.json.encode(many))
  local full = text()
  refused(
    now("time_type_set", "one_more", { label = L, category = "break" }),
    "invalid_argument",
    "at most 50 types",
    full
  )
  refused(
    now("time_category_set", "one_more", { label = L, counts_as = "none" }),
    "invalid_argument",
    "at most 20 categories",
    full
  )

  -- a link is not written through
  local target = root .. "/elsewhere.json"
  H.write(target, before)
  os.remove(FILE)
  if (vim.uv or vim.loop).fs_symlink(target, FILE) then
    local entry = now("time_type_set", "club", { mark = "C" })
    eq(entry.ok, false)
    has(entry.error.message, "is a link")
    eq(fsio.read(target), before)
    os.remove(FILE)
  else
    print("n/a  no symbolic links here")
  end

  -- nothing is left beside the file
  for name in vim.fs.dir(root) do
    ok(not name:find("^time%-types%.json."), "left behind: " .. name)
  end

  -- ── a refusal names the field ──
  H.write(FILE, '{ "version": 1 }\n')
  local untouched = text()
  local whole = { category = "work_time", label = L }
  for _, case in ipairs({
    { "type", "Bad Name", whole, "name" },
    { "type", "work_time", whole, "name" },
    { "type", "break", whole, "category" },
    { "type", "choir", { label = L }, "category" },
    { "type", "choir", { category = "gone", label = L }, "category" },
    { "type", "choir", { category = "work_time" }, "label" },
    { "type", "choir", { category = "work_time", label = { de = "Chor" } }, "label.en" },
    { "type", "choir", { category = "work_time", label = { de = " ", en = "Choir" } }, "label.de" },
    { "type", "choir", { category = "work_time", label = { fr = "x" } }, "label" },
    { "type", "choir", { category = "work_time", label = L, mark = "too long" }, "mark" },
    {
      "type",
      "choir",
      { category = "work_time", label = L, counts_as_work = "x" },
      "counts_as_work",
    },
    {
      "type",
      "choir",
      { category = "work_time", label = L, reduces_target = 1 },
      "reduces_target",
    },
    { "type", "choir", { category = "work_time", label = L, hidden = "x" }, "hidden" },
    { "type", "choir", { category = "work_time", label = L, at = 7 }, "at" },
    { "type", "choir", { category = "work_time", label = L, colour = 1 }, "colour" },
    { "type", "volunteer", {}, nil },
    { "category", "work_time", { colour = 2 }, "colour" },
    { "category", "pto", { counts_as = "none", label = L }, "name" },
    { "category", "music", { label = L }, "counts_as" },
    { "category", "music", { counts_as = "none", label = L, colour = 13 }, "colour" },
    { "category", "music", { counts_as = "none" }, "label" },
  }) do
    local entry = now(("time_%s_set"):format(case[1]), case[2], case[3])
    local what = vim.inspect(case)
    eq(entry.ok, false, what)
    eq(entry.error.code, "invalid_argument", what)
    eq((entry.error.details or {}).field, case[4], what .. entry.error.message)
  end
  eq(text(), untouched)
end
