-- TESTS/tasks_check_classify_hints_spec.lua -- `check` hints `effort-missing` / `value-missing` (counted per area like
-- `actor-missing`) and `acceptance-all-ticked`: hints only, so no gate fails on them, `--strict` included.

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has, lacks = H.eq, H.ok, H.has, H.lacks
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local check = require("tasks_nvim.check")
  local ci = require("tasks_nvim.ci")
  local cli = require("tasks_nvim.cli")
  local index = require("tasks_nvim.index")
  local steps = require("tasks_nvim.steps")

  -- ── the acceptance section ─────────────────────────────────────────────────
  local function acceptance(...)
    return steps.acceptance(table.concat({ ... }, "\n"))
  end
  local none = { points = 0, total = 0, ticked = 0 }
  eq(acceptance("## Kontext", "- [x] a"), none, "no section")
  eq(acceptance("## Akzeptanz", "", "Prose.", "- plain"), none, "no checkbox")
  eq(
    acceptance(
      "## Akzeptanz\r",
      "- [x] a\r",
      "  - [X] nested\r",
      "### Teil\r",
      "* [ ] b\r",
      "## Notizen\r",
      "- [ ] c"
    ),
    { points = 3, total = 3, ticked = 2 },
    "nested points and subsections count, the next section does not"
  )
  eq(
    acceptance("## Acceptance", "- [x] a", "- [ ] b (dropped)", "- [x] c (entfällt)"),
    { points = 3, total = 1, ticked = 1 },
    "a dropped point does not count"
  )
  eq(
    acceptance("## Akzeptanz", "- [x] a", "- [~] b", "- [y](https://example.org) a link"),
    { points = 1, total = 2, ticked = 1 },
    "a box with another mark is open, a link is no box"
  )
  eq(
    acceptance("## Akzeptanz", "- [x] a", "  ```", "  - [ ] example", "  ```", "- [x] b"),
    { points = 2, total = 2, ticked = 2 },
    "an example in a fence is no point"
  )

  -- ── the hints ──────────────────────────────────────────────────────────────
  local root = F.vault(H)
  local opts = { root = root, today = F.TODAY }
  local function body(...)
    return "\n## Context\n\nWhy.\n\n## Akzeptanz\n\n" .. table.concat({ ... }, "\n") .. "\n"
  end
  local open, half, ticked = body("- [ ] a"), body("- [x] a", "- [ ] b"), body("- [x] a", "- [x] b")
  local function fields(...)
    local out = { { "actor", "cdx" } }
    for _, f in ipairs({ ... }) do
      out[#out + 1] = f
    end
    return out
  end
  local E, V = { "effort", "S" }, { "value", "3" }
  local function put(area, slug, status, extra, text)
    F.task(H, root, area, slug, F.meta(slug, status, extra), text)
  end
  -- no `prio` anywhere: nothing asks for it
  put("lib.nvim", "complete", "open", fields(E, V), half)
  put("lib.nvim", "no-effort", "open", fields(V), open)
  put("lib.nvim", "no-value", "decision", fields(E), open)
  put("lib.nvim", "neither", "open", fields(), open)
  put("lib.nvim", "ticked", "open", fields(E, V), ticked)
  put("cascade.nvim", "ticked-doing", "doing", fields(E, V), ticked)
  put("cascade.nvim", "other", "open", fields(V), open)
  put("cascade.nvim", "shelved", "parked", fields(), ticked)
  for _, a in ipairs({ "lib.nvim", "cascade.nvim" }) do
    assert(index.write_area(a, opts))
  end

  local NEW = { "effort-missing", "value-missing", "acceptance-all-ticked" }
  local res = assert(check.run(opts))
  local got = {}
  for _, code in ipairs(NEW) do
    got[code] = {}
  end
  for _, h in ipairs(res.hints) do
    if got[h.code] then
      eq(h.severity, "info", "a hint, never a warning")
      table.insert(got[h.code], h.id)
    end
    lacks(h.code, "prio")
  end
  for _, ids in pairs(got) do
    table.sort(ids)
  end
  eq(got, {
    ["effort-missing"] = { "cascade.nvim/other", "lib.nvim/neither", "lib.nvim/no-effort" },
    ["value-missing"] = { "lib.nvim/neither", "lib.nvim/no-value" },
    ["acceptance-all-ticked"] = { "cascade.nvim/ticked-doing", "lib.nvim/ticked" },
  })
  for _, f in ipairs(res.findings) do
    ok(not vim.tbl_contains(NEW, f.code), "not a finding: " .. f.code)
  end

  -- ── no gate fails on them ──────────────────────────────────────────────────
  -- a vault whose only news are the hints (the `doing` task above has its own warnings)
  vim.fn.delete(root .. "/cascade.nvim/ROADMAP/tasks/ticked-doing.md")
  assert(index.write_all(opts))
  local EFFORT = "effort-missing: 3 task(s) in 2 area(s): lib.nvim 2, cascade.nvim 1"
  local VALUE = "value-missing: 2 task(s) in 1 area(s): lib.nvim 2"
  local said = {}
  local function say(s)
    said[#said + 1] = s
  end
  local code = cli.run({ "check", "--strict", "--vault=" .. root }, { out = say, err = say })
  local text = table.concat(said, "\n")
  eq(code, 0, text)
  has(text, EFFORT)
  has(text, VALUE)
  has(
    text,
    "lib.nvim/ROADMAP/tasks/ticked.md  info acceptance-all-ticked  all 2 acceptance point(s)"
  )

  local gate = ci.run({ root = root, today = F.TODAY, strict = true, lint = false })
  text = table.concat(gate.lines, "\n")
  eq(gate.code, 0, text)
  has(text, "tasks-ci: " .. EFFORT)
  has(text, "tasks-ci: " .. VALUE)
  lacks(text, "info effort-missing", "the gate shows the count, not one line per task")
  has(text, "info acceptance-all-ticked")
end
