-- TESTS/tasks_question_answers_spec.lua -- the questions of `## Selbstcheck` one by one (`tasks_nvim.question_answers`,
-- `tasks.learn_questions`, the operation `question_answer`, `tasks learn questions|answer`): a missed question comes
-- again sooner than a known one, an answer outlives a new order of the list, finished paths belong to it, a path
-- without answers is never due, two machines merge, a rename takes the answers along.
-- @scans-data: the spec lists its fixture vault in the temp folder only

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local answers = require("tasks_nvim.question_answers")
  local contract_learn = require("tasks_nvim.contract_learn")
  local history = require("tasks_nvim.history")
  local ops_mod = require("tasks_nvim.ops")
  local selfcheck = require("tasks_nvim.selfcheck")

  local root = F.vault(H)
  local A = "lib.nvim"
  local P = A .. "/dex"
  local file = root .. "/" .. A .. "/ROADMAP/paths/dex.md"
  local series = root .. "/_Telemetry/history/answers-2026-12.jsonl"
  local function head(title)
    return "---\ntitle: "
      .. title
      .. "\nstatus: doing\ncreated: 2026-12-01\nupdated: 2026-12-01\n---\n\n## Selbstcheck\n\n"
  end
  H.write(file, head("DEX") .. "1. Was ist ein Agent?\n2. Was ist `move`?\n3. Wozu ein Lock?\n")
  local AGENT = selfcheck.key("Was ist ein Agent?")
  local MOVE = selfcheck.key("Was ist `move`?")

  ---@param today string
  ---@param params? table
  local function read(today, params)
    return assert(contract_learn.questions(params, { root = root, today = today }))
  end
  local function due(today)
    return vim.tbl_map(function(q)
      return q.path .. ":" .. q.text
    end, read(today).items)
  end
  local function answer(today, key, known, more)
    local op = vim.tbl_extend(
      "force",
      { op = "question_answer", id = P, key = key, known = known },
      more or {}
    )
    local doc, err = ops_mod.run({ ops = { op } }, { root = root, today = today })
    assert(doc, vim.inspect(err))
    return doc.results[1]
  end

  -- a path nobody answered: nothing is due, `all` shows its questions as new
  eq(due("2026-12-01"), {})
  local all = read("2026-12-01", { all = true })
  eq(
    vim.tbl_map(function(q)
      return q.state
    end, all.items),
    { "new", "new", "new" }
  )
  eq(all.items[1].due, nil)
  eq(#all.paths, 1)
  eq({ all.paths[1].total, all.paths[1].due, all.paths[1].new }, { 3, 0, 3 })

  -- missed: again the next day; known: a week later
  local r = answer("2026-12-01", AGENT, false)
  eq(r.outcome, "changed", vim.inspect(r))
  eq(r.changed_ids, {})
  eq({ r.question.state, r.question.due, r.question.streak }, { "later", "2026-12-02", 0 })
  eq(answer("2026-12-01", MOVE, true).question.due, "2026-12-08")
  eq(answer("2026-12-01", MOVE, true).outcome, "unchanged", "the same answer again")
  eq(due("2026-12-01"), {})
  eq(due("2026-12-02"), { P .. ":Was ist ein Agent?" })
  eq(read("2026-12-01").paths[1].next_due, "2026-12-02")
  ok(read("2026-12-01").rev ~= read("2026-12-02").rev, "another day, another document")

  -- the list sorted anew, renumbered, in other blanks and case: the answers stay with their questions
  H.write(
    file,
    head("DEX") .. "- Wozu ein Lock?\n- was ist  `move`?\n- Was ist ein Agent?\n- Neu dazu?\n"
  )
  eq(
    due("2026-12-08"),
    { P .. ":Was ist ein Agent?", P .. ":was ist `move`?" },
    "longest due first"
  )
  eq(read("2026-12-08", { all = true }).paths[1].new, 2)
  -- another text is another question
  eq(selfcheck.key("Was ist ein Agent") == AGENT, false)

  -- known again and again: 1, 4, then every 12 weeks; missed once, it starts over
  eq(answer("2026-12-08", MOVE, true).question.due, "2027-01-05")
  eq(answer("2027-01-05", MOVE, true).question.due, "2027-03-30")
  eq(answer("2027-03-30", MOVE, true).question.due, "2027-06-22")
  eq(answer("2027-06-22", MOVE, false).question.due, "2027-06-23")
  eq(answer("2027-06-23", MOVE, true).question.due, "2027-06-30")

  -- practised before its day: known keeps the day, missed brings it back at once
  eq(answer("2027-06-25", MOVE, true).question.due, "2027-06-30")
  eq(answer("2027-06-26", MOVE, true).question.streak, 1)
  eq(answer("2027-06-27", MOVE, false).question.due, "2027-06-28")

  -- the wrong button: the last answer of a day counts, one line is left of it
  answer("2026-12-09", AGENT, true)
  eq(answer("2026-12-09", AGENT, false).question.due, "2026-12-10")
  local _, lines = H.read(series):gsub('"day":"2026%-12%-09"', "")
  eq(lines, 1)

  -- a dry run writes nothing; what is refused
  local before = H.read(series)
  local doc = assert(
    ops_mod.run(
      { dry_run = true, ops = { { op = "question_answer", id = P, key = AGENT, known = true } } },
      { root = root, today = "2026-12-20" }
    )
  )
  eq(doc.results[1].outcome, "would_change", vim.inspect(doc))
  eq(H.read(series), before)
  eq(answer("2026-12-20", "0123456789abcdef", true).error.code, "not_found")
  eq(answer("2026-12-20", AGENT, true, { id = A .. "/nirgends" }).error.code, "not_found")
  eq(H.read(series), before)

  -- the answers alone do not start the series of the figures
  eq(history.exists(root), false)
  H.write(root .. "/_Telemetry/history/2026-12.jsonl", "")
  eq(history.exists(root), true)

  -- merged by union: the same day from two machines (the later one counts), a broken line named and skipped
  local function row(at, known)
    return answers.encode_row({ day = "2026-12-20", at = at, path = P, q = AGENT, known = known })
      .. "\n"
  end
  H.write(
    series,
    before
      .. row("2026-12-20T12:00:00Z", true)
      .. "<<<<<<< kaputt\n"
      .. row("2026-12-20T09:00:00Z", false)
  )
  local merged = read("2026-12-21", { all = true })
  eq(#merged.incomplete, 1)
  has(merged.incomplete[1], "answers-2026-12.jsonl")
  for _, q in ipairs(merged.items) do
    if q.key == AGENT then
      eq({ q.answered, q.known, q.due }, { "2026-12-20", true, "2026-12-27" })
    end
  end
  -- in the same second the answer that brings it back sooner
  H.write(series, row("2026-12-20T12:00:00Z", false) .. row("2026-12-20T12:00:00Z", true))
  eq(due("2026-12-21")[1], P .. ":Was ist ein Agent?")

  -- the answer the author wrote below a question, never a part of its text
  local texts = selfcheck.of_file(
    head("X")
      .. "1. Was ist A,\n   genau?\n\n   Ein A.\n   Noch eine Zeile.\n\n       code\n2. Und B?\n   - ein Punkt\n     weiter\n3. C?\n3. c?\n"
  )
  eq(#texts, 3, "a text that stands there twice is one question")
  eq(texts[1].text, "Was ist A, genau?")
  eq(texts[1].answer, "Ein A.\nNoch eine Zeile.\n\n    code")
  eq(texts[2].text, "Und B?")
  eq(texts[2].answer, "- ein Punkt\n  weiter")
  eq(texts[3].answer, nil)

  -- a rename takes the answers along
  assert(
    require("tasks_nvim.path_rename").rename(P, "dex-neu", { root = root, today = "2026-12-21" })
  )
  eq(due("2026-12-21")[1], A .. "/dex-neu:Was ist ein Agent?")

  -- a finished path: its questions come again, and can be answered
  local done = root .. "/" .. A .. "/ROADMAP/paths/dex-neu.md"
  H.write(
    done,
    (H.read(done):gsub("## Selbstcheck", "## Lernpunkte\n\n- [x] Eins {#eins}\n\n## Selbstcheck"))
  )
  local closed = assert(
    ops_mod.run(
      { ops = { { op = "path_close", id = A .. "/dex-neu" } } },
      { root = root, today = "2026-12-21" }
    )
  )
  eq(closed.results[1].ok, true, vim.inspect(closed))
  local after = read("2026-12-21")
  eq(after.items[1].path, A .. "/dex-neu")
  eq(after.items[1].path_done, true)
  eq(answer("2026-12-21", AGENT, true, { id = A .. "/dex-neu" }).question.due, "2026-12-28")

  -- the command line
  local function run(argv)
    local out, err = {}, {}
    vim.list_extend(argv, { "--vault=" .. root, "--today=2026-12-28" })
    local code = require("tasks_nvim.cli").run(argv, {
      out = function(t)
        out[#out + 1] = t
      end,
      err = function(t)
        err[#err + 1] = t
      end,
    })
    return code, table.concat(out, "\n"), table.concat(err, "\n")
  end
  local code, out, err = run({ "learn", "questions" })
  eq(code, 0, err)
  has(out, AGENT .. "\tdue\t2026-12-28\tknown\tWas ist ein Agent?")
  code, out, err = run({ "learn", "answer", A .. "/dex-neu", AGENT, "--missed" })
  eq(code, 0, err)
  has(out, "answered\t" .. A .. "/dex-neu\t" .. AGENT .. "\tmissed\tagain 2026-12-29")
  eq((run({ "learn", "answer", A .. "/dex-neu", AGENT })), 2, "neither known nor missed")
  eq((run({ "learn", "answer", A .. "/dex-neu", AGENT, "--known", "--missed" })), 2)
  eq((run({ "learn", "answer", A .. "/dex-neu", "ffffffffffffffff", "--known" })), 1)
end
