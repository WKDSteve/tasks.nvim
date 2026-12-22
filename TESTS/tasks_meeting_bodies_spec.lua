-- TESTS/tasks_meeting_bodies_spec.lua -- the text of the meeting files for a reader that searches it (capability
-- `meeting_bodies`): every file by id and in pages, the place of a transcript but not its text, no computed occurrence
-- of a series, and a revision that follows the files.
return function(H)
  local eq, ok = H.eq, H.ok
  local contract = require("tasks_nvim.contract")
  local root = vim.fn.tempname()

  local function write(rel, text)
    local path = root .. "/" .. rel
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local fh = assert(io.open(path, "wb"))
    fh:write(text)
    fh:close()
  end

  local function meeting(title, day, more, body)
    return ("---\ntitle: %s\nstatus: planned\ndate: %s\n%s---\n%s"):format(title, day, more, body)
  end

  vim.fn.mkdir(root .. "/a.nvim/ROADMAP/tasks", "p")
  vim.fn.mkdir(root .. "/b.nvim/ROADMAP/tasks", "p")
  write(
    "b.nvim/MEETINGS/plain.md",
    meeting("Plain", "2026-01-05", "", "\n## Protokoll\n\nplainword\n")
  )
  write(
    "a.nvim/MEETINGS/call/call.md",
    meeting(
      "Call",
      "2026-01-06",
      "transcript: assets/transcripts/call.vtt\n",
      "\n## Ergebnis\n\ncallword\n"
    )
  )
  write("a.nvim/MEETINGS/call/assets/transcripts/call.vtt", "WEBVTT\n\nspokenword\n")
  write(
    "a.nvim/MEETINGS/weekly.md",
    meeting("Weekly", "2026-01-07", "repeat: 1w\n", "\nseriesword\n")
  )

  local function read(params)
    local doc, err = contract.meeting_bodies(params, { root = root })
    ok(doc, "meeting_bodies: " .. vim.inspect(err))
    return doc
  end
  local function ids(doc)
    return vim.tbl_map(function(i)
      return i.id
    end, doc.items)
  end

  ok(vim.tbl_contains(contract.CAPABILITIES, "meeting_bodies"))
  local doc = read()
  eq(doc.kind, "tasks.meeting_bodies")
  eq(doc.total, 3)
  eq(ids(doc), { "a.nvim/call", "a.nvim/weekly", "b.nvim/plain" }, "every file once, no occurrence")
  eq(doc.next_offset, nil)

  local call = doc.items[1]
  eq({ call.title, call.date, call.folder }, { "Call", "2026-01-06", true })
  eq(call.file, "a.nvim/MEETINGS/call/call.md")
  eq(call.transcript, "assets/transcripts/call.vtt")
  ok(call.body:find("callword", 1, true), "the text after the frontmatter")
  ok(not call.body:find("title:", 1, true), "not the frontmatter")
  ok(not vim.inspect(doc.items):find("spokenword", 1, true), "the engine reads no transcript")
  eq({ doc.items[3].folder, doc.items[3].transcript }, {})

  -- pages
  local first = read({ limit = 2 })
  eq({ #first.items, first.next_offset, first.total }, { 2, 2, 3 })
  local second = read({ limit = 2, offset = first.next_offset })
  eq(ids(second), { "b.nvim/plain" })
  eq(second.rev, first.rev, "the pages of one state have one revision")
  local held = contract.BODIES_PAGE_BYTES
  contract.BODIES_PAGE_BYTES = 10
  local early = read()
  contract.BODIES_PAGE_BYTES = held
  eq({ #early.items, early.next_offset }, { 1, 1 }, "a page ends at its bytes, never empty")

  -- arguments
  for _, bad in ipairs({
    { limit = 0 },
    { limit = contract.BODIES_MAX_ITEMS + 1 },
    { limit = 1.5 },
    { offset = -1 },
  }) do
    local got, err = contract.meeting_bodies(bad, { root = root })
    eq(got, nil)
    eq(type(err) == "table" and err.code, "invalid_argument")
  end

  -- a changed file changes the revision
  write(
    "b.nvim/MEETINGS/plain.md",
    meeting("Plain", "2026-01-05", "", "\n## Protokoll\n\nanotherword here\n")
  )
  local after = read()
  ok(after.rev ~= doc.rev, "the revision follows the files")
  ok(after.items[3].body:find("anotherword", 1, true))

  vim.fn.delete(root, "rf")
end
