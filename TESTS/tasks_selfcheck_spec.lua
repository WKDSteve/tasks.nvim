-- TESTS/tasks_selfcheck_spec.lua -- the questions of `## Selbstcheck` (`tasks_nvim.selfcheck`): which lines are
-- questions, adding some and taking them out again (byte for byte, CRLF kept), a foreign text that wants to open a
-- section, a list, a code block or a comment; and the operation `path_questions` of tasks-ops/1 with the field
-- `self_check` of `tasks.path`.
-- @scans-data: the spec lists its fixture vault in the temp folder only

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local sc = require("tasks_nvim.selfcheck")

  local BODY = table.concat({
    "",
    "## Lernpunkte",
    "",
    "- [ ] a {#a}",
    "1. not a question: another section",
    "",
    "## Selbstcheck",
    "",
    "Ohne Notizen beantworten:",
    "",
    "<!-- 8 bis 12 Fragen",
    "1. in a comment -->",
    "1. Was ist ein Commit?",
    "2. Wann `merge`,",
    "   wann `rebase`?",
    "",
    "   - ein Unterpunkt",
    "",
    "Danach gegenprüfen.",
    "",
    "## Offene Fragen",
    "",
    "1. An wen?",
    "",
  }, "\n")

  -- ── read ──
  eq(sc.texts(BODY), { "Was ist ein Commit?", "Wann `merge`, wann `rebase`?" })
  eq(sc.texts("## Lernpunkte\n\n1. x\n"), {}, "without the section")
  eq(sc.texts("```\n## Selbstcheck\n1. x\n```\n"), {}, "a heading in a code block is none")
  eq(sc.texts("## Selbstcheck\n\n- [ ] a?\n* b?\n"), { "a?", "b?" }, "bullets count too")
  eq(sc.texts("## Self check\n\n1) a?\n"), { "a?" })

  -- ── add: below the last question with what belongs to it, numbered on, every other byte as it was ──
  local out, added = sc.add(BODY, { "Was zeigt der Index?", "Was ist HEAD?" })
  eq(added, { "Was zeigt der Index?", "Was ist HEAD?" })
  eq(
    out,
    (
      BODY:gsub(
        "   %- ein Unterpunkt\n",
        "   - ein Unterpunkt\n3. Was zeigt der Index?\n4. Was ist HEAD?\n"
      )
    )
  )
  eq(sc.remove(out, added), BODY, "and back")
  -- one the section has already, or given twice, is left out
  local same, none = sc.add(BODY, { " was ist  ein commit? " })
  eq({ same, none }, { BODY, {} })
  eq(select(2, sc.add(BODY, { "Neu?", "neu?" })), { "Neu?" })
  -- the list of the section stays the list it is
  eq((sc.add("## Selbstcheck\n\n- [x] a?\n", { "b?" })), "## Selbstcheck\n\n- [x] a?\n- [ ] b?\n")
  eq((sc.add("## Selbstcheck\n\n3) a?\n", { "b?" })), "## Selbstcheck\n\n3) a?\n4) b?\n")

  -- ── a section with only its comment, one with nothing, none at all; and the way back of each ──
  local EMPTY = "## Selbstcheck\n\n<!-- 8 bis 12 Fragen. -->\n\n## Offene Fragen\n"
  local filled, got = sc.add(EMPTY, { "a?", "b?" })
  eq(filled, "## Selbstcheck\n\n<!-- 8 bis 12 Fragen. -->\n\n1. a?\n2. b?\n\n## Offene Fragen\n")
  eq(sc.remove(filled, got), EMPTY)
  eq((sc.add("## Selbstcheck\n## Next\n", { "a?" })), "## Selbstcheck\n\n1. a?\n\n## Next\n")
  local PLAIN = "\n## Lernpunkte\n\n- [ ] a\n"
  local made, m = sc.add(PLAIN, { "a?" })
  eq(made, PLAIN .. "\n## Selbstcheck\n\n1. a?\n")
  eq(sc.remove(made, m), PLAIN, "a section made for the questions goes with them")
  eq((sc.add(PLAIN, { "a?" }, { lang = "en" })), PLAIN .. "\n## Self check\n\n1. a?\n")
  eq((sc.add("", { "a?" })), "## Selbstcheck\n\n1. a?\n")
  eq((sc.add("## Selbstcheck\n\n1. a?", { "b?" })), "## Selbstcheck\n\n1. a?\n2. b?\n")

  -- ── CRLF stays CRLF ──
  local CRLF = (BODY:gsub("\n", "\r\n"))
  local win, w = sc.add(CRLF, { "Was ist HEAD?" })
  ok(not win:gsub("\r\n", ""):find("[\r\n]"), "every line break is CRLF")
  has(win, "3. Was ist HEAD?\r\n")
  eq(sc.remove(win, w), CRLF)

  -- ── foreign text: whatever a model answers, one line that opens nothing ──
  for given, want in pairs({
    ["## Offene Fragen"] = "Offene Fragen",
    ["Was?\n\n## Level\n\n- [ ] 1 XP"] = "Was? ## Level - [ ] 1 XP",
    ["Was?\r\n# Titel"] = "Was? # Titel",
    ["- Was?"] = "Was?",
    ["* [x] Was?"] = "Was?",
    ["9. Was?"] = "Was?",
    ["1) ### > - Was?"] = "Was?",
    ["``` Was?"] = "Was?",
    ["~~~ Was?"] = "Was?",
    ["<!-- Was?"] = "<\\!-- Was?",
    ["Was <!-- ist das?"] = "Was <\\!-- ist das?",
    ["<details> Was?"] = "\\<details> Was?",
    ["#include: was tut es?"] = "#include: was tut es?",
    ["-p bei `mkdir`?"] = "-p bei `mkdir`?",
    ["Ist a < b?"] = "Ist a < b?",
  }) do
    eq(sc.clean(given), want, vim.inspect(given))
    local body = assert(sc.add(BODY, { given }))
    local heads = {}
    for line in body:gmatch("[^\n]+") do
      heads[#heads + 1] = line:match("^#+ .*")
    end
    eq(heads, { "## Lernpunkte", "## Selbstcheck", "## Offene Fragen" }, vim.inspect(given))
    eq(#sc.texts(body), 3, "one question more, nothing hidden: " .. vim.inspect(given))
  end
  for _, bad in ipairs({ "", "  \n ", "---", "## ", "```", ("ä"):rep(sc.MAX_LENGTH + 1), 5 }) do
    local none_, err = sc.add(BODY, { bad })
    eq(none_, nil, vim.inspect(bad))
    ok(type(err) == "string" and err:find("question", 1, true), vim.inspect(err))
  end
  ok(sc.add(BODY, { ("ä"):rep(sc.MAX_LENGTH) }), "characters are counted, not bytes")
  local many = {}
  for i = 1, sc.MAX_ADD + 1 do
    many[i] = "q" .. i
  end
  eq((sc.add(BODY, many)), nil)
  eq((sc.add(BODY, {})), nil)
  eq((sc.remove(BODY, { "nicht da?" })), nil)

  -- ── only what `add` writes again as it stands is taken out: the way back loses nothing ──
  local function hand(item)
    return "## Selbstcheck\n\n1. Bleibt?\n" .. item .. "\n"
  end
  for item, text in pairs({
    ["2. " .. ("ä"):rep(sc.MAX_LENGTH + 1)] = ("ä"):rep(sc.MAX_LENGTH + 1),
    ["2. # Was heißt das?"] = "# Was heißt das?",
    ["2. > Was heißt das?"] = "> Was heißt das?",
    ["2. <b>Was</b> heißt das?"] = "<b>Was</b> heißt das?",
    ["2. Was macht <!-- hier?"] = "Was macht <!-- hier?",
    ["2. Wann `merge`,\n   wann `rebase`?"] = "Wann `merge`, wann `rebase`?",
    ["2. Mit Unterpunkt?\n   - so"] = "Mit Unterpunkt?",
    ["2. Zwei  Leerzeichen?"] = "Zwei Leerzeichen?",
    ["- [x] Abgehakt?"] = "Abgehakt?",
    ["2. BLEIBT?"] = "BLEIBT?",
  }) do
    local body = hand(item)
    eq(sc.texts(body)[2], text, "it is a question: " .. item)
    local gone, why = sc.remove(body, { text })
    eq(gone, nil, item)
    has(why, "would not come back", item)
  end
  for item, text in pairs({
    ["2. Was ist HEAD?"] = "Was ist HEAD?",
    ["2. " .. ("ä"):rep(sc.MAX_LENGTH)] = ("ä"):rep(sc.MAX_LENGTH),
    ["2. Am Ende ein Leerzeichen? "] = "Am Ende ein Leerzeichen?",
    ["2. Was heißt <\\!-- hier?"] = "Was heißt <\\!-- hier?",
  }) do
    local rest = assert(sc.remove(hand(item), { text }))
    eq(rest, "## Selbstcheck\n\n1. Bleibt?\n")
    eq(sc.texts((assert(sc.add(rest, { text }))))[2], text, "and it comes back")
  end

  -- ── the operation `path_questions` ──
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local ops = require("tasks_nvim.ops")
  local contract = require("tasks_nvim.contract")
  local fsio = require("tasks_nvim.fsio")
  local TODAY = "2026-11-21"
  local root = F.vault(H)
  local file = root .. "/lib.nvim/ROADMAP/paths/sc.md"
  local ID = "lib.nvim/sc"
  local TEXT = "---\ntitle: Sc\nstatus: doing\nupdated: 2026-11-01\n---\n" .. BODY
  H.write(file, TEXT)
  local function one(op, dry)
    op.op, op.id = "path_questions", op.id or ID
    local doc, err = ops.run({ ops = { op }, dry_run = dry }, { root = root, today = TODAY })
    eq(doc and doc.kind, "tasks.result", vim.inspect(err))
    return doc.results[1]
  end
  local function check_of()
    return assert(contract.path(ID, { root = root })).self_check
  end
  eq(check_of().questions, { "Was ist ein Commit?", "Wann `merge`, wann `rebase`?" })
  eq({ check_of().min, check_of().max }, { 8, 12 })

  local d = one({ add = { "Was ist HEAD?" } }, true)
  eq({ d.ok, d.outcome, d.inverse }, { true, "would_change", nil })
  eq(H.read(file), TEXT, "a dry run writes nothing")
  local r = one({ add = { "## Was ist HEAD?" }, if_match = fsio.etag(TEXT) })
  eq({ r.ok, r.outcome, r.changed_ids }, { true, "changed", { ID } })
  eq(r.questions, { "Was ist HEAD?" }, "what was written, not what was sent")
  has(H.read(file), "\n3. Was ist HEAD?\n")
  has(H.read(file), "updated: " .. TODAY)
  eq(#check_of().questions, 3)
  eq(one({ add = "Was ist HEAD?" }).outcome, "unchanged", "a single text is a list of one")
  -- the inverse takes it out again, and its inverse brings it back
  eq(r.inverse.remove, { "Was ist HEAD?" })
  eq(r.inverse.if_match, fsio.etag(H.read(file)))
  local back = one(r.inverse)
  eq(back.outcome, "changed")
  eq((H.read(file):gsub("updated: [%d-]+", "")), (TEXT:gsub("updated: [%d-]+", "")))
  eq(one(back.inverse).outcome, "changed")
  has(H.read(file), "\n3. Was ist HEAD?\n")

  -- one written by hand that would not come back stays, and says why; nothing is written
  local before_hand = H.read(file)
  local kept = one({ remove = { "Was ist HEAD?", "Wann `merge`, wann `rebase`?" } })
  eq({ kept.ok, kept.error.code, kept.inverse }, { false, "invalid_argument", nil })
  has(kept.error.message, "would not come back")
  eq(H.read(file), before_hand)

  -- refusals
  eq(one({ add = { "a?" }, if_match = "old" }).error.code, "conflict")
  eq(one({ id = "lib.nvim/nope", add = { "a?" } }).error.code, "not_found")
  for _, op in ipairs({
    {},
    { add = { "a?" }, remove = { "b?" } },
    { add = {} },
    { add = { "---" } },
    { add = { "a\27[31m?" } },
    { add = { "a\226\128\168b" } },
    { remove = { "nicht da?" } },
  }) do
    local bad = one(op)
    eq({ bad.ok, bad.error and bad.error.code }, { false, "invalid_argument" }, vim.inspect(op))
  end
end
