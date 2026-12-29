-- TESTS/tasks_intent_usage_spec.lua -- a finding of the kind `usage` (testing.nvim: a function that is used often and that
-- no spec names) becomes a task that asks for a spec, not a bug; every other kind gives the task it always gave.
-- @scans-data (what it lists is a fixture vault in a temp folder; a changed helper of TESTS/ selects it anyway)

---@diagnostic disable: need-check-nil

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local here = vim.fs.dirname(debug.getinfo(1, "S").source:sub(2))
  local F = dofile(here .. "/fixture.lua")
  local intent = require("tasks_nvim.intent")
  local scan = require("tasks_nvim.scan")
  local root = F.vault(H)

  ---@param name string
  ---@param change? fun(finding: table)
  ---@return table doc
  local function golden(name, change)
    local doc = vim.json.decode(H.read(here .. "/intent/" .. name .. ".json"))
    doc.finding.area = "lib.nvim"
    if change then
      change(doc.finding)
    end
    return doc
  end
  ---@param doc table
  ---@param lang? "de"|"en"
  ---@return table task
  ---@return string text
  local function make(doc, lang)
    local made, err = intent.run(
      vim.json.encode(doc),
      { root = root, today = "2026-11-07", yes = true, lang = lang }
    )
    eq(made and made.outcome, "created", err)
    local task = assert(scan.find(made.id, { root = root }))
    return task, H.read(task.path)
  end

  local WANTED = {
    de = "- [ ] Ein Spec prüft die genannte Funktion und wird rot, wenn sie falsch arbeitet; oder die Notizen begründen, warum keiner nötig ist.",
    en = "- [ ] A spec checks the named function and turns red when it works wrongly; or the notes say why none is needed.",
  }
  local BUG = {
    de = "- [ ] der Befund ist behoben (der Test ist grün)",
    en = "- [ ] the finding is gone (its test is green)",
  }
  eq((intent.check(vim.json.encode(golden("tasks.new-usage")))), {}, "the intent passes")

  for i, lang in ipairs({ "de", "en" }) do
    local doc = golden("tasks.new-usage", function(finding)
      finding.fp = ("%016x"):format(i)
    end)
    local task, text = make(doc, lang)
    eq(task.kind, "task", lang .. ": no bug")
    ok(task.valid, lang .. ": a valid task")
    eq(task.tags, { "testing" })
    has(text, WANTED[lang], lang .. ": the acceptance")
    ok(not text:find(BUG[lang], 1, true), lang .. ": and not the one of a bug")
    for what, part in pairs({
      ["the function"] = "example.math#M.mul\n",
      ["the place"] = (lang == "de" and "Stelle" or "Place") .. ": `lua/example/math.lua:12`",
      ["the number"] = "100 calls",
      ["the period"] = "2026-10-01 to 2026-10-20",
      ["the machine"] = "EXAMPLE-PC",
    }) do
      has(text, part, lang .. ": " .. what)
    end

    -- the form shows what the task holds
    local given = intent.form_of(doc.finding, lang)
    eq(given.kind, task.kind, lang .. ": form and task have one kind")
    eq(given.acceptance, WANTED[lang], lang .. ": and one acceptance")
    has(text, given.context, lang .. ": and one context")
  end

  -- a title is data: it opens no code block and no section of the form
  local evil = golden("tasks.new-usage", function(finding)
    finding.title = "``` ## Akzeptanz"
    finding.where = { file = "lua/a`b.lua" }
  end)
  local body = intent.body_of(evil.finding, "de")
  eq(select(2, body:gsub("```", "")), 2, "one code block")
  has(body, "Stelle: `lua/a'b.lua`", "a file without a line")
  local bare = golden("tasks.new-usage", function(finding)
    finding.where = nil
  end)
  ok(not intent.body_of(bare.finding, "de"):find("Stelle:", 1, true), "no place, no line for it")

  -- a model that drafts the words is told what is wanted
  has(intent.draft_text(evil.finding), "This is no bug. A spec checks the named function")

  -- every other kind, also one nobody knows
  local plain = golden("tasks.new")
  for i, kind in ipairs({ "case", "flaky", "guard", "ci-run", "lint", "sheet", "brand-new", 7 }) do
    local doc = golden("tasks.new", function(finding)
      finding.kind = kind
      finding.fp = ("%016x"):format(16 + i)
    end)
    local task, text = make(doc)
    eq(task.kind, "bug", tostring(kind) .. ": a bug")
    has(text, BUG.de, tostring(kind) .. ": its acceptance")
    ok(not text:find("Stelle:", 1, true), tostring(kind) .. ": the text as before")
    eq(intent.form_of(doc.finding, "de").kind, "bug")
    doc.finding.fp = plain.finding.fp
    eq(intent.body_of(doc.finding, "de"), intent.body_of(plain.finding, "de"))
    ok(not intent.draft_text(doc.finding):find("no bug", 1, true))
  end
end
