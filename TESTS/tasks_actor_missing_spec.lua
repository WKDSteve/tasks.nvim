-- TESTS/tasks_actor_missing_spec.lua -- `check` hints `actor-missing` on an open, blocked or decision task without an
-- `actor` (never a warning: writing no actor stays allowed); a parked one and one with an actor get none.

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local check = require("tasks_nvim.check")
  local cli = require("tasks_nvim.cli")
  local index = require("tasks_nvim.index")

  local root = F.vault(H)
  local opts = { root = root, today = F.TODAY }
  local body = "\n## Context\n\nWhy.\n"

  F.task(H, root, "lib.nvim", "with-actor", F.meta("With", "open", { { "actor", "cdx" } }), body)
  F.task(H, root, "lib.nvim", "no-actor", F.meta("Without", "open"), body)
  F.task(H, root, "lib.nvim", "decide", F.meta("Decide", "decision"), body)
  F.task(H, root, "cascade.nvim", "shelved", F.meta("Shelved", "parked"), body)
  F.task(H, root, "cascade.nvim", "other-no-actor", F.meta("Other", "open"), body)
  for _, a in ipairs({ "lib.nvim", "cascade.nvim" }) do
    assert(index.write_area(a, opts))
  end

  local res = assert(check.run(opts))
  local got = {}
  for _, h in ipairs(res.hints) do
    if h.code == "actor-missing" then
      eq(h.severity, "info", "a hint, never a warning")
      got[#got + 1] = h.id
    end
  end
  table.sort(got)
  eq(got, { "cascade.nvim/other-no-actor", "lib.nvim/decide", "lib.nvim/no-actor" })
  for _, f in ipairs(res.findings) do
    ok(f.code ~= "actor-missing", "not a finding: the gates stay green")
  end
  eq(
    check.count_line(res.hints, "actor-missing"),
    "actor-missing: 3 task(s) in 2 area(s): lib.nvim 2, cascade.nvim 1"
  )

  local said = {}
  local function put(s)
    said[#said + 1] = s
  end
  local code = cli.run({ "check", "--vault=" .. root }, { out = put, err = put })
  local text = table.concat(said, "\n")
  eq(code, 0, text)
  ok(text:find("actor-missing: 3 task(s) in 2 area(s): lib.nvim 2, cascade.nvim 1", 1, true), text)
end
