-- TESTS/tasks_rule_refs_spec.lua -- rule ids in reports (`tasks_nvim.reports`, documents `tasks.report` and `tasks.rule`,
-- CLI `tasks rule`): an id found once in the rules-vault (`<rules-vault>/rulesets/<ruleset>/_rules/<FAMILY>/<ID>.md`)
-- is a reference with its ruleset; a typo, an id two rulesets have, a part of a longer word and an id in another
-- spelling are text; the setting `reports.rules_vault` comes before `$RULES_VAULT`, and with neither there are no rule
-- references and `tasks.rule` is `not_found`, never an error of the report.
-- @scans-data: the folders it lists are the fixture vault and a rules-vault in the temp folder

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local api = require("tasks_nvim.api")
  local cli = require("tasks_nvim.cli")
  local config = require("tasks_nvim.config")
  local reports = require("tasks_nvim.reports")

  local root = F.vault(H)
  F.task(H, root, "lib.nvim", "alpha", F.meta("Alpha", "open"))

  -- a rules-vault beside the vault: two rulesets, one id in both, one rule with frontmatter and a heading with its id
  local rules = vim.fs.dirname(root) .. "/rules-vault"
  H.write(
    rules .. "/rulesets/work/_rules/ABC/ABC-12.md",
    "---\nid: ABC-12\nseverity: critical\nfamily: ABC\n---\n\n#### `ABC-12` — Shared checkouts stay untouched\n\nThe text of the rule.\n"
  )
  H.write(
    rules .. "/rulesets/work/_rules/XYZ/XYZ-07.md",
    "## XYZ-07: Plain heading\n\nNo frontmatter.\n"
  )
  H.write(rules .. "/rulesets/work/_rules/DUP/DUP-01.md", "# `DUP-01` - In work\n")
  H.write(rules .. "/rulesets/web/_rules/DUP/DUP-01.md", "# `DUP-01` - In web\n")
  H.write(rules .. "/rulesets/web/_rules/LOW/low-03.md", "# `low-03` - lower case file\n")
  -- a hidden ruleset is no ruleset
  H.write(rules .. "/rulesets/.old/_rules/OLD/OLD-01.md", "# OLD-01\n")

  local dir = root .. "/lib.nvim/ROADMAP/reports"
  H.write(
    dir .. "/2026-02-01_rules.md",
    table.concat({
      "# Rules",
      "",
      "Kept by `ABC-12` and XYZ-07. A typo ABC-13, an id of two rulesets DUP-01, OLD-01 of a hidden ruleset.",
      "Not a rule: x-ABC-12, ABC-12-3, ABC-12x, UTF-8, LOW-03 (the file is low-03.md), lib.nvim/alpha.",
      "",
    }, "\n")
  )

  local env_before = vim.env.RULES_VAULT
  local body_ok, body_err = pcall(function()
    local function call(method, params)
      return vim.json.decode(
        (api.call(method, vim.json.encode({ schema = 1, params = params }), { root = root }))
      )
    end
    local function kinds(doc)
      local out = {}
      for _, ref in ipairs(doc.refs) do
        out[#out + 1] = ref.kind .. ":" .. ref.raw .. (ref.ruleset and ("@" .. ref.ruleset) or "")
      end
      return table.concat(out, " ")
    end

    -- ── without a rules-vault: no rule references, and `rule` is not_found ──
    vim.env.RULES_VAULT = nil
    config.merge({})
    local plain = call("report", { id = "lib.nvim/2026-02-01_rules" })
    eq(plain.kind, "tasks.report")
    eq(kinds(plain), "task:lib.nvim/alpha", "without a rules-vault only the task is a reference")
    local missing = call("rule", { id = "ABC-12" })
    eq(missing.kind, "tasks.error")
    eq(missing.code, "not_found")
    -- a folder that is no rules-vault (no rulesets/) counts as none
    vim.env.RULES_VAULT = root
    eq(kinds(call("report", { id = "lib.nvim/2026-02-01_rules" })), "task:lib.nvim/alpha")

    -- ── with $RULES_VAULT: the ids found once are references with their ruleset ──
    vim.env.RULES_VAULT = rules
    local doc = call("report", { id = "lib.nvim/2026-02-01_rules" })
    eq(kinds(doc), "task:lib.nvim/alpha rule:ABC-12@work rule:XYZ-07@work")
    local abc = vim.tbl_filter(function(r)
      return r.raw == "ABC-12"
    end, doc.refs)[1]
    eq(abc.target, "ABC-12")
    ok(doc.rev ~= plain.rev, "the rule references are part of the revision")

    -- the rule itself
    local rule = call("rule", { id = "ABC-12" })
    eq(rule.kind, "tasks.rule")
    eq(rule.rule, {
      id = "ABC-12",
      ruleset = "work",
      family = "ABC",
      title = "Shared checkouts stay untouched",
      severity = "critical",
    })
    has(rule.text, "The text of the rule.")
    eq(rule.text_truncated, false)
    eq(call("rule", { id = "XYZ-07" }).rule.title, "Plain heading")
    eq(call("rule", { id = "DUP-01" }).code, "not_found", "an id of two rulesets leads nowhere")
    eq(call("rule", { id = "ABC-13" }).code, "not_found")
    eq(call("rule", { id = "OLD-01" }).code, "not_found", "a hidden ruleset is none")
    eq(call("rule", { id = "LOW-03" }).code, "not_found", "the exact spelling of the file")
    eq(call("rule", { id = "abc-12" }).code, "invalid_argument")
    eq(call("rule", { id = "../ABC-12" }).code, "invalid_argument")
    eq(reports.locate_rule(rules, "ABC-12/../XYZ-07"), nil)

    -- ── the setting comes before the variable ──
    local other = vim.fs.dirname(root) .. "/other-rules"
    H.write(other .. "/rulesets/own/_rules/ABC/ABC-12.md", "# `ABC-12` — From the setting\n")
    config.merge({ reports = { rules_vault = other } })
    local set = call("report", { id = "lib.nvim/2026-02-01_rules" })
    eq(kinds(set), "task:lib.nvim/alpha rule:ABC-12@own")
    eq(call("rule", { id = "ABC-12" }).rule.title, "From the setting")
    config.merge({})

    -- ── the command line ──
    local function run(argv)
      local out, err = {}, {}
      local args = vim.list_extend(vim.deepcopy(argv), { "--vault=" .. root })
      local code = cli.run(args, {
        out = function(t)
          out[#out + 1] = t
        end,
        err = function(t)
          err[#err + 1] = t
        end,
      })
      return { code = code, out = table.concat(out), err = table.concat(err) }
    end
    local shown = run({ "rule", "ABC-12" })
    eq(shown.code, 0, shown.err)
    has(shown.out, "ABC-12\twork\tShared checkouts stay untouched")
    has(shown.out, "The text of the rule.")
    eq(vim.json.decode(run({ "rule", "ABC-12", "--format=json" }).out).kind, "tasks.rule")
    local report = run({ "report", "lib.nvim/2026-02-01_rules" })
    has(report.out, "ref\trule\tABC-12")
    eq(run({ "rule" }).code, 2)
    eq(run({ "rule", "nope" }).code, 2)
    eq(run({ "rule", "ABC-13" }).code, 1)

    -- ── emphasis with underscores is Markdown, not part of a word: `_ABC-12_` and `__XYZ-07__` are references ──
    H.write(dir .. "/2026-02-02_marks.md", "# Marks\n\nIn italics _ABC-12_, in bold __XYZ-07__.\n")
    eq(
      kinds(call("report", { id = "lib.nvim/2026-02-02_marks" })),
      "rule:ABC-12@work rule:XYZ-07@work"
    )
    -- ...while an underscore inside a word still keeps it from being one
    H.write(
      dir .. "/2026-02-03_words.md",
      "# Words\n\nsnake_ABC-12 and ABC-12_snake are no rules.\n"
    )
    eq(kinds(call("report", { id = "lib.nvim/2026-02-03_words" })), "")

    -- ── a rule that moved to another ruleset is a new revision of the report that names it ──
    local before_move = call("report", { id = "lib.nvim/2026-02-01_rules" })
    H.write(
      rules .. "/rulesets/web/_rules/XYZ/XYZ-07.md",
      "## XYZ-07: Plain heading\n\nNo frontmatter.\n"
    )
    vim.fn.delete(rules .. "/rulesets/work/_rules/XYZ/XYZ-07.md")
    local after_move = call("report", { id = "lib.nvim/2026-02-01_rules" })
    eq(kinds(after_move), "task:lib.nvim/alpha rule:ABC-12@work rule:XYZ-07@web")
    ok(before_move.rev ~= after_move.rev, "the ruleset of a rule reference is part of the revision")

    -- ── a long run of capital letters is read in linear time (a pattern that starts inside the run would not be) ──
    H.write(
      dir .. "/2026-02-04_caps.md",
      "# Caps\n\n" .. string.rep("A", 100000) .. " and then ABC-12.\n"
    )
    local started = vim.uv.hrtime()
    local caps = call("report", { id = "lib.nvim/2026-02-04_caps" })
    local ms = (vim.uv.hrtime() - started) / 1e6
    eq(kinds(caps), "rule:ABC-12@work")
    ok(ms < 3000, ("a run of 100000 capitals took %d ms"):format(ms))
  end)
  vim.env.RULES_VAULT = env_before
  config.merge({})
  if not body_ok then
    error(body_err, 0)
  end
end
