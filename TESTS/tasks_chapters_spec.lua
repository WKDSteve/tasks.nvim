-- TESTS/tasks_chapters_spec.lua -- the chapters of a recording (`tasks_nvim.chapters`, capability `chapters`): the WebVTT
-- reader (what it takes, what it names as a problem), the writer, `tasks.chapters` for every kind of file with a folder,
-- and the operation `chapters_set` (made, replaced on the version read, taken away, undone, refused).
-- @scans-data: the folders it lists are the fixture vault in the temp folder

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local chapters = require("tasks_nvim.chapters")
  local contract = require("tasks_nvim.contract")
  local ops_mod = require("tasks_nvim.ops")

  ---@param lines string[]
  ---@param nl? string
  ---@return string
  local function vtt(lines, nl)
    return table.concat(lines, nl or "\n") .. (nl or "\n")
  end
  ---@param parsed Tasks.ChapterFile
  ---@return string[]
  local function codes(parsed)
    return vim.tbl_map(function(p)
      return p.code .. ":" .. p.line
    end, parsed.problems)
  end

  -- ── the reader ──
  local full = {
    "WEBVTT - a title",
    "Kind: chapters",
    "",
    "NOTE made by hand",
    "",
    "intro",
    "00:00.000 --> 01:01.500 align:start",
    "<v Anna>Start</v> &amp; Ziel",
    "in two lines",
    "",
    "",
    "00:01:01.500 --> 99:59:59.999",
    "Ende &lt;b&gt;",
  }
  local want = {
    { start_ms = 0, end_ms = 61500, title = "Start & Ziel in two lines" },
    { start_ms = 61500, title = "Ende <b>" },
  }
  for _, nl in ipairs({ "\n", "\r\n", "\r" }) do
    local parsed = chapters.parse(vtt(full, nl))
    eq(parsed.chapters, want)
    eq(parsed.problems, {})
    eq(parsed.notes, { "NOTE made by hand" })
  end
  eq(chapters.parse("\239\187\191" .. vtt(full)).chapters, want, "a byte order mark is skipped")
  eq(chapters.parse("WEBVTT").chapters, {})
  eq(chapters.parse("WEBVTT").problems, {})
  eq(codes(chapters.parse("")), { "bad-header:1" })
  eq(codes(chapters.parse("WEBVTTX\n\n00:00.000 --> 00:01.000\na\n")), { "bad-header:1" })
  local odd = chapters.parse(vtt({
    "WEBVTT",
    "",
    "00:20.000 --> 00:30.000",
    "late",
    "",
    "00:10.000 --> 00:25.000",
    "early",
    "",
    "00:50.000 --> 00:40.000",
    "backwards",
    "",
    "00:61.000 --> 00:70.000",
    "no such second",
    "",
    "01:00.000 --> 02:00.000",
    "",
    "just words",
  }))
  eq(
    vim.tbl_map(function(c)
      return c.title
    end, odd.chapters),
    { "early", "late" }
  )
  eq(codes(odd), { "overlap:3", "order:6", "bad-cue:9", "bad-cue:12", "bad-cue:15", "bad-cue:17" })
  local many = { "WEBVTT" }
  for n = 0, chapters.MAX_CHAPTERS do
    many[#many + 1] = ("\n%02d:%02d.000 --> %02d:%02d.500\nc"):format(
      n / 60,
      n % 60,
      n / 60,
      n % 60
    )
  end
  local cut = chapters.parse(vtt(many))
  eq(#cut.chapters, chapters.MAX_CHAPTERS)
  eq(cut.problems[1].code, "too-many")

  -- ── the writer says what the reader reads ──
  local list = assert(chapters.check({
    { start_ms = 0, title = " A --> B &amp; <c> " },
    { start_ms = 3600001, end_ms = 3600002, title = "Größe" },
    { start_ms = 359999998, title = "last" },
  }))
  local back = chapters.parse(chapters.render(list, { "NOTE x" }))
  eq(back.problems, {})
  eq(back.notes, { "NOTE x" })
  eq(back.chapters, {
    { start_ms = 0, end_ms = 3600001, title = "A --> B &amp; <c>" },
    { start_ms = 3600001, end_ms = 3600002, title = "Größe" },
    { start_ms = 359999998, title = "last" },
  })

  -- ── the vault ──
  local root = F.vault(H)
  local tasks = root .. "/lib.nvim/ROADMAP/tasks"
  F.task(H, root, "lib.nvim", "plain", F.meta("Plain", "open"))
  local text = "---\ntitle: Lesson\nstatus: open\ncreated: 2026-10-01\n---\n\nText.\n"
  H.write(tasks .. "/lesson/lesson.md", text)
  local videos = tasks .. "/lesson/assets/videos"
  H.write(videos .. "/a.b.webm", "video")
  H.write(tasks .. "/lesson/assets/talk.MP3", "sound")
  H.write(tasks .. "/lesson/assets/plan.png", "png")
  require("tasks_nvim.index").write_area("lib.nvim", { root = root })
  local id, asset = "lib.nvim/lesson", "assets/videos/a.b.webm"
  local file = videos .. "/a.b.chapters.vtt"

  ---@param op table
  ---@param dry? boolean
  ---@return table
  local function one(op, dry)
    local doc, err = ops_mod.run(
      { client_op_id = "c-1", ops = { op }, dry_run = dry },
      { root = root, today = F.TODAY }
    )
    ok(doc, vim.inspect(err))
    return doc.results[1]
  end
  ---@param list_ any
  ---@param more? table
  ---@return table
  local function write(list_, more)
    return one(
      vim.tbl_extend(
        "force",
        { op = "chapters_set", id = id, asset = asset, chapters = { list = list_ } },
        more or {}
      ),
      more and more.dry
    )
  end
  local function read(of)
    local found, err = contract.chapters(of or id, { root = root })
    ok(found, vim.inspect(err))
    return found
  end

  local doc = read()
  eq(
    vim.tbl_map(function(r)
      return r.asset .. " " .. r.file .. " " .. tostring(r.etag)
    end, doc.recordings),
    {
      "assets/talk.MP3 assets/talk.chapters.vtt nil",
      "assets/videos/a.b.webm assets/videos/a.b.chapters.vtt nil",
    }
  )
  eq(#read("lib.nvim/plain").recordings, 0)
  local _, missing = contract.chapters("lib.nvim/nowhere", { root = root })
  eq(missing.code, "not_found")

  -- made: a dry run writes nothing, no lock is left behind
  local two = { { start_ms = 0, title = "Intro" }, { start_ms = 5000, title = "Q & A" } }
  local request = { op = "chapters_set", id = id, asset = asset, chapters = { list = two } }
  eq(one(request, true).outcome, "would_create")
  eq(vim.fn.readdir(videos), { "a.b.webm" })
  local made = write(two)
  eq(made.outcome, "created", vim.inspect(made))
  eq(made.changed_ids, { id })
  eq(vim.fn.readdir(videos), { "a.b.chapters.vtt", "a.b.webm" })
  eq(
    H.read(file),
    "WEBVTT\n\n00:00:00.000 --> 00:00:05.000\nIntro\n\n00:00:05.000 --> 99:59:59.999\nQ &amp; A\n"
  )
  eq(H.read(tasks .. "/lesson/lesson.md"), text, "the task's own text stays as it is")
  local held = read().recordings[2]
  eq(held.etag, made.etag)
  eq(held.chapters[2].title, "Q & A")
  ok(read().rev ~= doc.rev, "a change of the chapters is a new rev")

  -- replaced only on the version read
  local stale = write({ { start_ms = 0, title = "Other" } })
  eq({ stale.error.code, stale.error.details.actual }, { "conflict", made.etag })
  eq(write(two, { if_match = made.etag }).outcome, "unchanged")
  local changed = write({ { start_ms = 0, title = "Other" } }, { if_match = made.etag })
  eq(changed.outcome, "changed")
  local undone = one(changed.inverse)
  eq(undone.etag, made.etag, "the inverse gives the very file back")

  -- taken away, and made again by the inverse
  local gone = write({}, { if_match = made.etag })
  eq({ gone.outcome, gone.etag }, { "changed", nil })
  ok(not H.exists(file))
  eq(one(gone.inverse).etag, made.etag)
  local first = one(
    one({ op = "chapters_set", id = id, asset = "assets/talk.MP3", chapters = { list = two } }).inverse
  )
  eq(first.ok, true)
  ok(
    not H.exists(tasks .. "/lesson/assets/talk.chapters.vtt"),
    "undoing the first write leaves no file"
  )

  -- a note stays, a file the reader could not take whole has no inverse
  H.write(file, "WEBVTT\n\nNOTE keep\n\n00:00.000 --> 00:01.000\nx\n\nodd\n")
  local part = read().recordings[2]
  eq(#part.problems, 1)
  local over = write(two, { if_match = part.etag })
  eq({ over.ok, over.inverse }, { true, nil })
  ok(H.read(file):find("NOTE keep", 1, true))
  eq(write({}, { if_match = over.etag }).ok, true)
  eq(H.read(file), "WEBVTT\n\nNOTE keep\n", "the notes keep the file")

  -- text that is no UTF-8 does not bring the document down
  H.write(file, "WEBVTT\n\n00:00.000 --> 00:01.000\nGr\246\223e\n")
  local bytes, _, code = require("tasks_nvim.api").call(
    "chapters",
    { params = { id = id } },
    { root = root }
  )
  eq(code, nil, bytes)

  -- refused
  local etag = read().recordings[2].etag
  for _, bad in ipairs({
    { { start_ms = 0.5, title = "x" } },
    { { start_ms = -1, title = "x" } },
    { { start_ms = 359999999, title = "x" } },
    { { start_ms = 0, title = " " } },
    { { start_ms = 0, title = "a\nb" } },
    { { start_ms = 0, title = ("x"):rep(301) } },
    { { start_ms = 0, title = "x", note = "y" } },
    { { start_ms = 5, end_ms = 5, title = "x" } },
    { { start_ms = 5, title = "x" }, { start_ms = 5, title = "y" } },
    { { start_ms = 5, end_ms = 9, title = "x" }, { start_ms = 8, title = "y" } },
    { a = 1 },
    { "x" },
  }) do
    eq(write(bad, { if_match = etag }).error.code, "invalid_argument", vim.inspect(bad))
  end
  for _, name in ipairs({
    "lesson.md",
    "assets/plan.png",
    "assets/../assets/talk.MP3",
    "assets//talk.MP3",
    "assets\\talk.MP3",
    "../plain.mp4",
  }) do
    eq(
      one({ op = "chapters_set", id = id, asset = name, chapters = { list = two } }).error.code,
      "invalid_argument",
      name
    )
  end
  for _, case in ipairs({
    { id, "assets/none.mp4" },
    { "lib.nvim/plain", asset },
    { "lib.nvim/none", asset },
  }) do
    local r = one({ op = "chapters_set", id = case[1], asset = case[2], chapters = { list = two } })
    eq(r.error.code, "not_found", case[1])
  end

  for _, shape in ipairs({ {}, { list = two, more = 1 } }) do
    local r =
      one({ op = "chapters_set", id = id, asset = asset, chapters = shape, if_match = etag })
    eq(r.error.code, "invalid_argument")
  end

  -- a meeting has them too, and a folder that leads out of the vault is neither read nor written through
  H.write(
    root .. "/lib.nvim/MEETINGS/sync/sync.md",
    "---\ntitle: Sync\nstatus: planned\ndate: 2026-10-05\n---\n"
  )
  H.write(root .. "/lib.nvim/MEETINGS/sync/assets/videos/call.webm", "video")
  local sync = {
    op = "chapters_set",
    id = "lib.nvim/sync",
    asset = "assets/videos/call.webm",
    chapters = { list = two },
  }
  eq(one(sync).outcome, "created")
  eq(#read("lib.nvim/sync").recordings[1].chapters, 2)
  local outside = H.tmpdir() .. "/outside"
  H.write(outside .. "/far.webm", "video")
  H.write(outside .. "/far.chapters.vtt", "WEBVTT\n\n00:00.000 --> 00:01.000\nsecret\n")
  if
    vim.uv.fs_symlink(outside, tasks .. "/lesson/assets/audio", { dir = true, junction = true })
  then
    local far =
      { op = "chapters_set", id = id, asset = "assets/audio/far.webm", chapters = { list = two } }
    eq(one(far).error.code, "forbidden")
    ok(not vim.inspect(read()):find("far", 1, true))
    H.write(tasks .. "/away/away.md", (text:gsub("Lesson", "Away")))
    assert(vim.uv.fs_symlink(outside, tasks .. "/away/assets", { dir = true, junction = true }))
    eq(read("lib.nvim/away").recordings, {}, "assets that is itself a link out of the vault")
  else
    print("n/a  no symbolic link or junction can be made here")
  end

  -- a vault in a folder that is really called `$NAME`, with NAME set: its own recordings, not those of the folder the
  -- variable points at
  local NAME = "TASKS_NVIM_CHAPTERS_SPEC"
  local base = H.tmpdir()
  local literal = base .. "/$" .. NAME
  vim.fn.mkdir(literal, "p")
  assert(vim.uv.fs_rename(F.vault(H), literal .. "/vault"))
  for folder, name in pairs({ ["$" .. NAME] = "own", val = "foreign" }) do
    local at = base .. "/" .. folder .. "/vault/lib.nvim/ROADMAP/tasks/lesson/"
    H.write(at .. "lesson.md", text)
    H.write(at .. "assets/" .. name .. ".mp4", "video")
  end
  vim.env[NAME] = "val"
  local called, there = pcall(contract.chapters, id, { root = literal .. "/vault" })
  vim.env[NAME] = nil
  ok(called and there, vim.inspect(there))
  eq(#there.recordings, 1)
  eq(there.recordings[1].asset, "assets/own.mp4")

  -- ── a title longer than the document carries is not cut on the way back ──
  do
    local long = string.rep("a", 400)
    H.write(file, vtt({ "WEBVTT", "", "00:00:00.000 --> 00:00:05.000", long }))
    local kept = read().recordings[2]
    local shown = kept.chapters[1].title
    ok(
      shown ~= long and vim.fn.strchars(shown) == chapters.MAX_TITLE,
      "the document carries it cut"
    )
    local sent = write({
      { start_ms = 1000, title = shown },
      { start_ms = 9000, title = "New" },
    }, { if_match = kept.etag })
    eq(sent.outcome, "changed", vim.inspect(sent))
    ok(H.read(file):find(long, 1, true), "sent back unchanged: the whole title stays")
    local renamed = write({ { start_ms = 0, title = "Short" } }, { if_match = sent.etag })
    eq(renamed.outcome, "changed")
    ok(not H.read(file):find(long, 1, true), "another title replaces it")
    local restored = write(
      renamed.inverse.chapters.list,
      { if_match = renamed.etag, restore = renamed.inverse.restore }
    )
    eq(restored.outcome, "changed", vim.inspect(restored))
    ok(H.read(file):find(long, 1, true), "the undo puts the whole title back")
    eq(
      write({ { start_ms = 0, title = long } }, { if_match = restored.etag }).error.code,
      "invalid_argument",
      "a caller still may not set one"
    )
    local most = chapters.MAX_RESTORED_TITLE
    for length, outcome in pairs({ [most] = true, [most + 1] = false }) do
      local found = chapters.check({ { start_ms = 0, title = string.rep("b", length) } }, true)
      eq(found ~= nil, outcome, "restore has a bound: " .. length)
    end
    H.write(file, vtt({ "WEBVTT", "", "00:00:00.000 --> 00:00:05.000", string.rep("c", most + 1) }))
    local huge = write(
      { { start_ms = 0, title = "Short" } },
      { if_match = read().recordings[2].etag }
    )
    eq({ huge.outcome, huge.inverse }, { "changed" }, "no undo that would be refused")
  end
end
