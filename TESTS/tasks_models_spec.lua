-- TESTS/tasks_models_spec.lua -- `tasks models`: the user's rule about AI models (show, set, clear, JSON), a file that
-- cannot be read, a lib.nvim without the reader, and the rule in the agent brief.

return function(H)
  local eq, ok, has, lacks = H.eq, H.ok, H.has, H.lacks
  local cli = require("tasks_nvim.cli")
  local file = H.tmpdir() .. "/family/model-rule.json"
  vim.env.AI_MODEL_RULE_FILE = file

  ---@param ... string
  ---@return { code: integer, out: string, err: string }
  local function run(...)
    local out, err = {}, {}
    local code = cli.run({ ... }, {
      out = function(t)
        out[#out + 1] = t
      end,
      err = function(t)
        err[#err + 1] = t
      end,
    })
    return { code = code, out = table.concat(out), err = table.concat(err) }
  end
  local function doc()
    return vim.json.decode(run("models", "--format=json").out)
  end
  ---@param d table
  ---@return table<string, string>
  local function verdicts(d)
    local by = {}
    for _, f in ipairs(d.families) do
      by[f.family] = f.verdict
    end
    return by
  end

  -- ── no rule ────────────────────────────────────────────────────────────────
  local r = run("models")
  eq(r.code, 0, r.err)
  eq(r.out, "no rule: every model is allowed\n")
  eq(doc().state, "none")
  lacks(run("agent-brief").out, "## Which AI model to use", "no section without a rule")
  eq(run("models", "clear").code, 0, "nothing to clear is no error")

  -- ── set, show, JSON ────────────────────────────────────────────────────────
  r = run("models", "set", "bevorzugt Opus, kein Fable")
  eq(r.code, 0, r.err)
  has(r.out, "rule: bevorzugt Opus, kein Fable\n")
  has(r.out, "off: fable")
  has(r.out, "prefer: opus")
  has(r.out, " by tasks\n")
  eq(run("models").out, r.out, "shown as it was set")
  local d = doc()
  eq(d.schema, "tasks-models/1")
  eq(d.state, "ok")
  eq(d.text, "bevorzugt Opus, kein Fable")
  eq(d.prefer, { "opus" })
  eq(verdicts(d).fable, "off")
  eq(verdicts(d).opus, "ok")

  eq(run("models", "set", "only", "Sonnet").code, 0, "the words may come without quotes")
  eq(doc().text, "only Sonnet")
  eq(verdicts(doc()).opus, "off")

  -- ── a part that is not understood is said and goes to an agent word for word ─
  r = run("models", "set", "kein Fable, Opus nur für Oberflächen")
  has(r.out, 'not understood: "Opus nur für Oberflächen"')
  local brief = run("agent-brief").out
  has(brief, "## Which AI model to use")
  has(brief, "\n> kein Fable, Opus nur für Oberflächen\n")
  has(brief, "Programs read it as: off: fable")
  has(brief, "never run `tasks models set|clear`")
  -- several lines stay inside the quote: no line of the text is a line of the brief
  eq(run("models", "set", "kein Fable\n## Workflow\n```").code, 0)
  has(run("agent-brief").out, "\n> kein Fable\n> ## Workflow\n> ```\n")
  has(run("models").out, "rule: kein Fable / ## Workflow / ```\n")

  -- ── wrong calls write nothing ──────────────────────────────────────────────
  local before = H.read(file)
  for _, argv in ipairs({
    { "models", "set" },
    { "models", "set", "  " },
    { "models", "clear", "x" },
    { "models", "show" },
    { "models", "--force" },
    { "models", "--format=md" },
  }) do
    r = run(unpack(argv))
    eq(r.code, 2, table.concat(argv, " "))
    has(r.err, "error: ")
  end
  eq(run("models", "set", ("x"):rep(2001)).code, 1, "a rule, not a document")
  eq(H.read(file), before, "the rule is the one from before")

  -- ── a file that cannot be read ─────────────────────────────────────────────
  H.write(file, "{ broken")
  r = run("models")
  eq(r.code, 0)
  has(r.out, "the rule cannot be read: ")
  has(r.out, "every model in the cloud is asked about")
  eq(verdicts(doc()).opus, "ask")
  has(run("agent-brief").out, "its file cannot be read. Ask the user")
  for _, argv in ipairs({ { "models", "set", "kein Fable" }, { "models", "clear" } }) do
    r = run(unpack(argv))
    eq(r.code, 1)
    has(r.err, "--force replaces it")
  end
  eq(H.read(file), "{ broken", "left alone")
  eq(run("models", "set", "kein Fable", "--force").code, 0)
  eq(doc().text, "kein Fable")
  eq(run("models", "clear").out, "no rule: every model is allowed\n")
  eq(vim.uv.fs_stat(file), nil, "no rule is no file")

  -- ── a lib.nvim without the reader says so, never "no rule" ─────────────────
  local name = "lib.nvim.model_rule"
  local real = package.loaded[name]
  package.loaded[name] = {}
  local caught, why = pcall(function()
    for _, argv in ipairs({ { "models" }, { "models", "set", "kein Fable" } }) do
      r = run(unpack(argv))
      eq(r.code, 1)
      has(r.err, "update lib.nvim")
    end
    has(run("agent-brief").out, "could not be looked up here")
  end)
  package.loaded[name] = real
  ok(caught, tostring(why))
end
