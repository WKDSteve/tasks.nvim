-- TESTS/tasks_meeting_call_files_spec.lua -- the files of a call (capability `meeting_call_files`): `recording` and
-- `transcript` are an http(s) address or a file of the meeting folder (`assets/videos/`, `assets/audio/`,
-- `assets/transcripts/`, endings of `CALL_FILES`); anything else is a problem of the file and a write that would make
-- it is refused. The recap is the section `## Zusammenfassung` / `## Recap`, read as text without comments and
-- written with `set_section`; a transcript is attached with the kind `transcript`.
-- @scans-data: the folders it lists are the fixture vault in the temp folder

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local api = require("tasks_nvim.api")
  local meetings = require("tasks_nvim.meetings")
  local ops_mod = require("tasks_nvim.ops")

  ---@param lines string[]
  ---@return Tasks.Meeting
  local function parse(lines)
    return meetings.parse(
      table.concat(lines, "\n"),
      { path = "/v/lib.nvim/MEETINGS/m/m.md", area = "lib.nvim", slug = "m", folder = true }
    )
  end
  ---@param extra string[]
  ---@param body? string[]
  ---@return string[]
  local function file(extra, body)
    local lines = { "---", "title: Call", "status: planned", "date: 2026-01-14" }
    vim.list_extend(lines, extra)
    lines[#lines + 1] = "---"
    lines[#lines + 1] = ""
    vim.list_extend(lines, body or {})
    return lines
  end

  -- ── the fields: an address, or a file of its folder ──
  local m = parse(file({
    "recording: assets/videos/call.mp4",
    "transcript: assets/transcripts/call.vtt",
  }))
  eq(m.valid, true, vim.inspect(m.errors))
  eq(m.recording, "assets/videos/call.mp4")
  eq(m.transcript, "assets/transcripts/call.vtt")
  m = parse(file({ "recording: assets/audio/call.M4A", "transcript: https://example.org/t" }))
  eq(m.valid, true, vim.inspect(m.errors))
  eq(m.recording, "assets/audio/call.M4A", "an ending in upper case")
  eq(m.transcript, "https://example.org/t")

  local refused = {
    { "recording", "assets/call.mp4" }, -- not below its folders
    { "recording", "assets/transcripts/call.mp4" }, -- the folder of the other field
    { "recording", "assets/videos/call.exe" }, -- an ending it does not take
    { "recording", "C:/calls/call.mp4" }, -- a path of a machine
    { "transcript", "assets/transcripts/../call.vtt" }, -- out of its folder
    { "transcript", "assets/transcripts/sub/call.vtt" }, -- a folder below
    { "transcript", "assets/transcripts/a\\b.vtt" }, -- a backslash
    { "transcript", "assets/transcripts/.vtt" }, -- no name
    { "transcript", "notes.txt" },
  }
  for _, case in ipairs(refused) do
    local bad = parse(file({ case[1] .. ": " .. case[2] }))
    eq(bad.valid, false, case[2])
    eq(bad[case[1]], nil, case[2])
    ok(vim.tbl_contains(bad.error_codes, "meeting-bad-" .. case[1]), vim.inspect(bad.error_codes))
  end

  -- ── the recap: the text of its section, without comments; none when empty ──
  m = parse(
    file(
      {},
      { "## Zusammenfassung", "<!-- pasted -->", "Alpha ships.", "", "## Protokoll", "- 10:00 x" }
    )
  )
  eq(m.recap, "Alpha ships.")
  m = parse(file({}, { "## Recap", "Shipped.", "" }))
  eq(m.recap, "Shipped.", "the English heading")
  m = parse(file({}, { "## Zusammenfassung", "<!-- nothing yet -->", "" }))
  eq(m.recap, nil, "a section with only a comment is no recap")

  -- ── written through the door ──
  local root = F.vault(H)
  local uploads = H.tmpdir() .. "/uploads"
  vim.fn.mkdir(uploads, "p")
  local fh = assert(io.open(uploads .. "/call.vtt", "wb"))
  fh:write("WEBVTT\n\n00:00.000 --> 00:02.000\nHello\n")
  fh:close()
  meetings.reset_cache()
  local function run(op)
    local doc, err = ops_mod.run(
      { ops = { op } },
      { root = root, today = F.TODAY, attach = { upload_dir = uploads } }
    )
    assert(doc, tostring(err))
    return doc.results[1]
  end
  local made = run({
    op = "meeting_new",
    area = "lib.nvim",
    title = "Call",
    fields = { date = "2026-10-20", online = "https://zoom.us/j/1" },
  })
  eq(made.outcome, "created", vim.inspect(made))
  local id = made.id

  -- a transcript is attached below `assets/transcripts/` and named in `transcript`
  local a = run({
    op = "attach",
    id = id,
    from = "upload",
    upload = "call.vtt",
    name = "call.vtt",
    kind = "transcript",
  })
  eq(a.asset, "assets/transcripts/call.vtt", vim.inspect(a))
  local set = run({ op = "meeting_set", id = id, patch = { transcript = a.asset } })
  eq(set.outcome, "changed", vim.inspect(set))
  -- a value the file would refuse is not written
  local wrong = run({ op = "meeting_set", id = id, patch = { recording = "assets/call.mp4" } })
  eq(wrong.error and wrong.error.code, "invalid_argument", vim.inspect(wrong))
  -- the recap by `set_section`
  local recap = run({
    op = "set_section",
    id = id,
    heading = "## Zusammenfassung",
    text = "Alpha ships in March.",
  })
  eq(recap.outcome, "changed", vim.inspect(recap))

  meetings.reset_cache()
  local text, code =
    api.call("meeting", vim.json.encode({ params = { id = id } }), { root = root, today = F.TODAY })
  eq(code, nil, text)
  local doc = vim.json.decode(text)
  eq(doc.meeting.transcript, "assets/transcripts/call.vtt")
  eq(doc.meeting.recording, nil)
  eq(doc.meeting.has_recap, true)
  eq(doc.recap, "Alpha ships in March.")
end
