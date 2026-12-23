-- TESTS/tasks_time_custom_types_spec.lua -- the types file of a vault (`<vault>/time-types.json`, `tasks_nvim.time_types`):
-- what it may say, what each `counts_as` does, a wrong entry left out while the others apply, a file that cannot be
-- used, and that a change of it is a new revision.
-- @scans-data (what it lists is a fixture vault in a temp folder)

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local api = require("tasks_nvim.api")
  local check = require("tasks_nvim.check")
  local ci = require("tasks_nvim.ci")
  local te = require("tasks_nvim.time_entries")
  local tt = require("tasks_nvim.time_types")
  local uv = vim.uv or vim.loop

  local L = { de = "Name", en = "Name" }
  local function category(name, counts_as, more)
    return vim.tbl_extend("force", { name = name, label = L, counts_as = counts_as }, more or {})
  end
  local function type_(name, cat, more)
    return vim.tbl_extend("force", { name = name, label = L, category = cat }, more or {})
  end
  local function decode(data)
    return tt.decode(vim.json.encode(vim.tbl_extend("force", { version = 1 }, data)))
  end

  -- ── the effect: the category gives it, a type may differ ──
  local book, notes, err = decode({
    categories = {
      category("c_work", "work"),
      category("c_break", "break"),
      category("c_absence", "absence"),
      category("c_none", "none", { colour = 12 }),
    },
    types = {
      type_("t_work", "c_work"),
      type_("t_break", "c_break"),
      type_("t_absence", "c_absence"),
      type_("t_none", "c_none"),
      type_("t_paid_break", "c_break", { counts_as_work = true }),
      type_("t_paid_off", "c_absence", { reduces_target = true }),
      type_("t_unpaid_work", "c_work", { counts_as_work = false }),
      type_("t_worked_off", "c_absence", { counts_as_work = true }),
      type_("t_in_built_in", "work_time"),
      type_("t_pause", "break"),
      type_("t_sick", "absence", { mark = "Kä" }),
    },
  })
  eq(err, nil)
  eq(notes, {})
  for name, want in pairs({
    -- work, target, overlap group, covers
    t_work = { true, false, "work_time", true },
    t_break = { false, false, "c_break", true },
    t_absence = { false, false, "c_absence", false },
    t_none = { false, false, "c_none", true },
    t_paid_break = { true, false, "work_time", true },
    t_paid_off = { false, true, "c_absence", false },
    t_unpaid_work = { false, false, "c_work", true },
    t_worked_off = { true, false, "work_time", true },
    t_in_built_in = { true, false, "work_time", true },
    t_pause = { false, false, "break", true },
    t_sick = { false, false, "absence", false },
  }) do
    eq({
      te.counts_as_work(name, book),
      book.target[name] == true,
      te.overlap_group(name, book),
      book.cover[name] == true,
    }, want, name)
    eq(te.is_type(name, book), true, name)
    eq(te.is_type(name), false, "only this book knows " .. name)
  end
  -- the built-in list is not touched
  eq(#te.TYPES, 18)
  eq(#te.CATEGORIES, 3)
  eq(te.counts_as_work("work", book), true)
  local study = te.type_list("study", book)
  for _, row in ipairs(study) do
    ok(not row.counts_as_work and not row.reduces_target, "study time is no work: " .. row.name)
  end

  -- ── a wrong entry is left out and named, the others apply ──
  local long = ("x"):rep(61)
  for what, bad in pairs({
    ["the name is built in"] = type_("work", "work_time"),
    ["the name is built in "] = type_("work_time", "work_time"),
    ["name must be"] = type_("Club", "work_time"),
    ["name must be "] = type_(("a"):rep(41), "work_time"),
    ["name must be  "] = type_(5, "work_time"),
    ["the name is given twice"] = type_("good", "work_time"),
    ["category 'nowhere' is not known"] = type_("bad", "nowhere"),
    ["category 'nil' is not known"] = { name = "bad", label = L },
    ["unknown key 'reduce_target'"] = type_("bad", "work_time", { reduce_target = true }),
    ["counts_as_work must be true or false"] = type_("bad", "work_time", { counts_as_work = 1 }),
    ["mark must be"] = type_("bad", "work_time", { mark = "ABCDE" }),
    ["mark must be "] = type_("bad", "work_time", { mark = "A B" }),
    ["mark must be  "] = type_("bad", "work_time", { mark = "" }),
    ["label must be"] = type_("bad", "work_time", { label = "Name" }),
    ["label.en must be"] = type_("bad", "work_time", { label = { de = "Name" } }),
    ["label.de must be"] = type_("bad", "work_time", { label = { de = long, en = "x" } }),
    -- control characters, a re-ordering one, an invisible one, a blank at the end
    ["label.de must be "] = type_("bad", "work_time", { label = { de = "a\27[31m", en = "x" } }),
    ["label.de must be  "] = type_("bad", "work_time", { label = { de = "a\nb", en = "x" } }),
    ["label.en must be "] = type_(
      "bad",
      "work_time",
      { label = { de = "x", en = "a\226\128\174b" } }
    ),
    ["label.en must be  "] = type_(
      "bad",
      "work_time",
      { label = { de = "x", en = "a\226\128\139b" } }
    ),
    ["label.en must be   "] = type_("bad", "work_time", { label = { de = "x", en = "x " } }),
    ["expected an object"] = "bad",
  }) do
    local b, n, e =
      decode({ types = { type_("good", "work_time"), bad, type_("last", "work_time") } })
    eq(e, nil, what)
    eq(#n, 1, what .. ": " .. vim.inspect(n))
    has(n[1], vim.trim(what))
    has(n[1], "type 2")
    ok(not n[1]:find("[%z\1-\31]"), "a message holds no control character")
    eq(#b.types, 20, what .. ": the two good ones apply")
    ok(te.is_type("last", b), what)
  end
  -- a label of 60 characters is one of 60 characters, not of 60 bytes
  local umlauts = ("ä"):rep(60)
  book = decode({ types = { type_("t", "work_time", { label = { de = umlauts, en = "x" } }) } })
  eq(book.labels.t.de, umlauts)

  for what, bad in pairs({
    ["counts_as must be"] = category("c", "play"),
    ["counts_as must be "] = { name = "c", label = L },
    ["colour must be"] = category("c", "work", { colour = 0 }),
    ["colour must be "] = category("c", "work", { colour = 1.5 }),
    ["colour must be  "] = category("c", "work", { colour = "red" }),
    ["the name is built in"] = category("away", "none"),
    ["the name is built in "] = category("absence", "none"),
    ["unknown key 'color'"] = category("c", "work", { color = 1 }),
  }) do
    local b, n = decode({ categories = { bad }, types = { type_("t", "c") } })
    has(n[1], vim.trim(what))
    eq(#b.categories, 3, what)
    has(n[2], "category 'c' is not known", "a type of a category left out is left out too")
    eq(#n, 2)
  end

  -- ── the limits ──
  local many = {}
  for i = 1, tt.MAX_TYPES + 30 do
    many[i] = type_("t" .. i, "work_time")
  end
  book, notes = decode({ types = many })
  eq(#book.types, 18 + tt.MAX_TYPES)
  eq(notes, { "more than 50 types: the rest is left out" })

  -- ── hidden: names of types and of categories apart ──
  book, notes = decode({
    hidden = { types = { "travel", "t", "nobody", 5 }, categories = { "absence" } },
    types = { type_("t", "work_time") },
  })
  eq(#notes, 2, vim.inspect(notes))
  has(notes[1], "hidden.types: 'nobody' is not known")
  local hidden = {}
  for _, row in ipairs(te.type_list(nil, book)) do
    if row.hidden then
      hidden[#hidden + 1] = row.name
    end
  end
  eq(
    hidden,
    { "absence", "pto", "vacation", "paid_absence", "unpaid", "travel", "t" },
    "a hidden category hides its types"
  )
  eq(book.categories[3].hidden, true)
  eq(te.CATEGORIES[3].hidden, nil, "the built-in table is not touched")
  book = decode({ hidden = { types = { "break" } } })
  eq({ book.hidden["break"], book.hidden.lunch_break, book.categories[2].hidden }, { true })

  -- a type of a hidden category: hidden, with its effect
  book, notes = decode({
    hidden = { categories = { "c" } },
    categories = { category("c", "work") },
    types = { type_("t", "c") },
  })
  eq(notes, {})
  eq({ book.hidden.t, book.categories[4].hidden }, { true, true })
  eq({ te.is_type("t", book), te.counts_as_work("t", book) }, { true, true })
  eq(te.overlap_group("t", book), "work_time")

  -- ── a byte order mark is no part of the text ──
  book, notes, err = tt.decode("\239\187\191" .. vim.json.encode({ version = 1 }))
  eq({ #book.types, notes, err }, { 18, {} })

  -- ── a key given twice: the decoder would keep the last one and say nothing ──
  local one = '{"name":"%s","category":"work_time","label":{"de":"x","en":"x"}%s}'
  local good_ = one:format("good", "")
  for what, text in pairs({
    ["the key 'types' is given twice"] = ('{"version":1,"types":[%s],"types":[]}'):format(good_),
    ["the key 'version' is given twice"] = '{"version":2,"version":1}',
    ["the key 'types' is given twice "] = '{"version":1,"hidden":{"types":["travel"],"types":[]}}',
    -- the same key written in another way
    ["the key 'types' is given twice  "] = ('{"version":1,"types":[%s],"t\\u0079pes":[]}'):format(
      good_
    ),
  }) do
    local b, _, e = tt.decode(text)
    eq(b, nil, what)
    eq(e, vim.trim(what))
  end
  -- inside an entry only that entry is left out
  for _, more in ipairs({
    ',"counts_as_work":true,"counts_as_work":false',
    ',"label":{"de":"a","de":"b","en":"c"}',
  }) do
    book, notes, err = tt.decode(
      ('{"version":1,"types":[%s,%s,%s]}'):format(
        good_,
        one:format("bad", more),
        one:format("last", "")
      )
    )
    eq(err, nil)
    eq(#notes, 1)
    has(notes[1], "type 2 'bad': the key ")
    has(notes[1], "is given twice")
    eq(book.types[20], "last")
  end
  -- brackets, commas and quotes in a text are no structure, and two entries may have the same keys
  book, notes, err = tt.decode(
    ('{"version":1,"types":[%s,{"name":"b","category":"work_time","label":{"de":"a\\",{[\\\\","en":"],}"}}]}'):format(
      good_
    )
  )
  eq({ notes, err }, { {} })
  eq(book.labels.b, { de = 'a",{[\\', en = "],}" })

  -- ── a text that is no such file at all ──
  for _, text in ipairs({
    "",
    "not json",
    "[1]",
    "null",
    "{}",
    '{"version":2}',
    '{"version":1,"type":[]}',
    '{"version":1,"types":{"a":1}}',
    '{"version":1,"categories":"x"}',
    '{"version":1,"hidden":["travel"]}',
    '{"version":1,"hidden":{"types":"travel"}}',
    ("["):rep(3000),
  }) do
    local b, _, e = tt.decode(text)
    eq(b, nil, text:sub(1, 60))
    ok(type(e) == "string", text:sub(1, 60))
  end

  -- ── the file ──
  local root = F.vault(H)
  local path = root .. "/time-types.json"
  local A, DAY = "lib.nvim", "2026-11-30"
  H.write(
    ("%s/%s/TIME/%s.md"):format(root, A, DAY),
    table.concat({
      "---",
      "date: " .. DAY,
      "---",
      "",
      "- 08:00-10:00 club: Board",
      "- 09:00-09:30 travel {source=demo key=k1 certainty=manual}",
      "- 11:00-12:00 work",
      "",
    }, "\n")
  )
  local function read(method)
    local text = api.call(
      method or "time_stats",
      { params = { since = DAY, ["until"] = DAY } },
      { root = root, today = F.TODAY }
    )
    return vim.json.decode(text)
  end
  local function findings()
    local out = {}
    for _, f in ipairs(assert(check.run({ root = root, today = F.TODAY })).findings) do
      if f.code == "time-types-invalid" or f.code == "time-unknown-type" then
        out[#out + 1] = f.code .. " " .. f.severity
      end
    end
    table.sort(out)
    return out
  end
  local function file(counts_as, more)
    H.write(
      path,
      vim.json.encode({
        version = 1,
        categories = { category("volunteering", counts_as) },
        types = { type_("club", "volunteering"), more },
      })
    )
  end

  local METHODS = { "time_stats", "time_entries", "time_by_path" }
  local seen = { time_stats = {}, time_entries = {}, time_by_path = {} }
  ---Every method that reads the file has a revision it did not have before.
  local function new_revs(what)
    for _, m in ipairs(METHODS) do
      local rev = read(m).rev
      eq(seen[m][rev], nil, ("%s: %s says a new rev"):format(what, m))
      seen[m][rev] = what
    end
  end

  new_revs("no file")
  eq(read().days[1].work, 60)
  eq(read().incomplete, {})
  eq(findings(), { "time-unknown-type warning" })

  file("none")
  new_revs("a file")
  eq(findings(), {})
  local doc = read()
  eq(doc.days[1].work, 60)
  eq(doc.by_category[4], { category = "volunteering", minutes = 120, days = 0, count = 1 })
  -- the entry by hand covers the imported one
  for _, i in ipairs(read("time_entries").items) do
    if i.type == "travel" then
      eq({ i.counted, i.covered }, { 0, true })
    end
  end

  -- a changed effect holds for the days gone by
  file("work")
  new_revs("another effect")
  eq(read().days[1].work, 180)
  eq(read().days[1].first, "08:00")

  -- an absence covers nothing
  file("absence")
  new_revs("an absence")
  for _, i in ipairs(read("time_entries").items) do
    if i.type == "travel" then
      eq(i.counted, 30)
    end
  end

  -- one wrong entry: a warning, the rest applies
  file("work", type_("bad", "nowhere"))
  new_revs("a wrong entry")
  eq(findings(), { "time-types-invalid warn" })
  eq(read().days[1].work, 180)
  eq(read().incomplete, {})

  -- the file breaks: an error, the documents say so, the built-in types go on, and the revision is another one
  H.write(path, "{ broken")
  new_revs("a broken file")
  eq(findings(), { "time-types-invalid error", "time-unknown-type warning" })
  eq(read().days[1].work, 60)
  for _, m in ipairs(METHODS) do
    eq(read(m).incomplete, { "time-types.json: not a JSON object" }, m)
  end

  -- replaced between the look and the read (another file under the name): the new one is read
  file("work")
  local fstat, calls = uv.fs_fstat, 0
  ---@diagnostic disable-next-line: duplicate-set-field
  uv.fs_fstat = function(fd)
    local st = fstat(fd)
    calls = calls + 1
    if calls == 1 and st then
      st.ino = -1
    end
    return st
  end
  local own = tt.load(root)
  uv.fs_fstat = fstat
  eq(own.err, nil)
  ok(calls >= 2, "the first read was refused")
  eq(own.book.own.club, true)

  -- too large: not read
  H.write(path, '{"version":1}' .. (" "):rep(tt.MAX_FILE_BYTES))
  new_revs("a file too large")
  eq(read().incomplete, { "time-types.json: is larger than 65536 bytes" })
  os.remove(path)

  -- a link is not followed (on Windows a junction: it needs no right of its own)
  local outside = H.tmpdir()
  local good = '{"version":1,"types":[]}'
  H.write(outside .. "/real.json", good)
  local windows = vim.fn.has("win32") == 1
  local made = uv.fs_symlink(
    windows and outside or (outside .. "/real.json"),
    path,
    windows and { junction = true, dir = true } or nil
  )
  ok(made, "the link of the fixture")
  new_revs("a link")
  eq(read().incomplete, { "time-types.json: is a link, which is not followed" })
  ok(uv.fs_unlink(path) or uv.fs_rmdir(path))
  eq(H.read(outside .. "/real.json"), good)

  -- a push that changes the file owns every finding
  eq(ci.ownership(root, { "time-types.json" }).why, "time-types.json")
end
