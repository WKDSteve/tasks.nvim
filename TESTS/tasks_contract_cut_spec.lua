-- TESTS/tasks_contract_cut_spec.lua -- a text over `LIMITS.body_bytes` is cut between two characters in every document
-- that carries one, and never comes out longer than the limit. `contract.encode` would write half a character as U+FFFD.

---@diagnostic disable: need-check-nil
-- Why: a document is bound with ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local contract = require("tasks_nvim.contract")
  local valid_utf8 = require("tasks_nvim.code_ref").valid_utf8
  local cut = require("tasks_nvim.cut")
  local EURO, SMILEY = "\226\130\172", "\240\159\152\128"

  -- ── the function ───────────────────────────────────────────────────────────
  for max = 0, 12 do
    local got = cut(SMILEY:rep(3) .. "a", max)
    eq(#got, max - max % 4, "whole characters of four bytes within " .. max)
  end
  eq(cut("abc", 3), "abc", "what fits stays")
  eq(cut("abcd", 3), "abc", "plain text fills the limit")

  -- ── the documents ──────────────────────────────────────────────────────────
  local root = vim.fs.normalize(vim.fn.tempname())
  local area = root .. "/lib.nvim"
  local function file(rel, meta, body)
    H.write(area .. "/" .. rel, ("---\n%s\n---\n"):format(meta) .. body)
  end
  local text = EURO:rep(40) .. "\n"
  file("ROADMAP/tasks/one.md", "title: One\nstatus: open", text)
  file("Backlog/TASKS/2026-01-09_gone.md", "title: Gone\nstatus: done", text)
  file("MEETINGS/sync.md", "title: Sync\nstatus: planned\ndate: 2026-01-05", text)
  file("CONTACTS/good.md", "name: Good", text)
  file("ROADMAP/reports/2026-01-10_spike.md", "title: Spike", text)
  file("ROADMAP/paths/sc.md", "title: Sc\nstatus: doing", text)
  file("ROADMAP/milestones/first.md", "title: First\nstatus: open", text)
  H.write(root .. "/rules/rulesets/work/_rules/ABC/ABC-12.md", "---\nid: ABC-12\n---\n" .. text)

  file("ROADMAP/competences/os.md", 'title: "OS"', text)

  local opts = { root = root }
  local docs = {
    task = function()
      return contract.task("lib.nvim/one", opts)
    end,
    ["finished task"] = function()
      return contract.task("lib.nvim/gone", { root = root, finished = true })
    end,
    bodies = function()
      return contract.bodies({}, opts)
    end,
    meeting = function()
      return contract.meeting("lib.nvim/sync", opts)
    end,
    ["meeting bodies"] = function()
      return contract.meeting_bodies({}, opts)
    end,
    contact = function()
      return contract.contact("lib.nvim/good", opts)
    end,
    report = function()
      return contract.report("lib.nvim/2026-01-10_spike", opts)
    end,
    rule = function()
      return contract.rule("ABC-12", opts)
    end,
    path = function()
      return contract.path("lib.nvim/sc", opts)
    end,
    milestone = function()
      return contract.milestone("lib.nvim/first", opts)
    end,
  }

  local limit, rules_env = contract.LIMITS.body_bytes, vim.env.RULES_VAULT
  vim.env.RULES_VAULT = root .. "/rules"
  local passed, err = pcall(function()
    for name, read in pairs(docs) do
      -- three limits in a row: whatever stands in front of the text, two of them lie within a character
      for max = 30, 32 do
        contract.LIMITS.body_bytes = max
        local doc, derr = read()
        ok(doc, name .. ": " .. vim.inspect(derr))
        local part = doc.items and doc.items[1] or doc
        local got = part.body or part.text
        local what = ("%s at %d bytes"):format(name, max)
        ok(got and got:find(EURO, 1, true), what .. ": carries the text")
        ok(valid_utf8(got), what .. ": no half character")
        ok(#got <= max and #got > max - 3, what .. ": within the limit, got " .. #got)
        eq(part.body_truncated or part.text_truncated, true, what .. ": says so")
      end
    end

    -- the competences have a limit of their own
    local learn = require("tasks_nvim.contract_learn")
    local learn_limit = learn.MAX_COMPETENCE_BODY
    for max = 30, 32 do
      learn.MAX_COMPETENCE_BODY = max
      local doc, derr = learn.competences({}, opts)
      learn.MAX_COMPETENCE_BODY = learn_limit
      ok(doc, "competences: " .. vim.inspect(derr))
      local got = doc.items[1].body
      ok(valid_utf8(got), ("competences at %d bytes: no half character"):format(max))
      ok(#got <= max and #got > max - 3, "competences: within the limit, got " .. #got)
      eq(doc.items[1].body_truncated, true, "competences: says so")
    end

    -- the limit as it is: 262144 = 3 * 87381 + 1
    contract.LIMITS.body_bytes = limit
    file("ROADMAP/tasks/one.md", "title: One\nstatus: open", EURO:rep(90000))
    local json = contract.encode(assert(docs.task()))
    ok(
      not json:find("\239\191\189", 1, true),
      "the document of a long task has no U+FFFD at the cut"
    )

    -- a word of the request that comes back in the message
    local _, refused = contract.estimate({
      ids = { "lib.nvim/one" },
      assume = { { id = "lib.nvim/one", effort = EURO:rep(20) } },
    }, opts)
    has(refused.message, "is not an effort")
    ok(valid_utf8(refused.message), "the message about an effort is UTF-8")
  end)
  contract.LIMITS.body_bytes, vim.env.RULES_VAULT = limit, rules_env
  vim.fn.delete(root, "rf")
  if not passed then
    error(err, 0)
  end
end
