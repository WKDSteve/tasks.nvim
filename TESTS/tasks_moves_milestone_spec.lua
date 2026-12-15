-- TESTS/tasks_moves_milestone_spec.lua -- move_area and milestones: the preview names a milestone whose `includes:` has the old id, the move writes the new one there (rewritten kind `milestone`) and `check` finds no unknown member.
-- @scans-data (what it lists is a fixture vault in a temp folder)

---@diagnostic disable: need-check-nil

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local moves = require("tasks_nvim.moves")
  local milestones = require("tasks_nvim.milestones")

  local root = F.vault(H)
  local o = { root = root, today = F.TODAY }
  F.task(H, root, "lib.nvim", "member", F.meta("Member", "open"))
  F.task(H, root, "lib.nvim", "stays", F.meta("Stays", "open"))
  local ms = assert(milestones.new("cascade.nvim", {
    root = root,
    today = F.TODAY,
    title = "R1",
    includes = { "lib.nvim/stays", "lib.nvim/member" },
  }))
  local other = assert(milestones.new("lib.nvim", {
    root = root,
    today = F.TODAY,
    title = "Unrelated",
    includes = { "lib.nvim/stays" },
  }))

  local pv = assert(moves.preview("lib.nvim/member", "cascade.nvim", o))
  local named = {}
  for _, r in ipairs(pv.references) do
    named[#named + 1] = r.kind .. ":" .. tostring(r.id)
  end
  eq(named, { "milestone:" .. ms.id }, "the preview names the milestone that includes it")

  local res = assert(moves.move("lib.nvim/member", "cascade.nvim", o))
  local kinds = {}
  for _, r in ipairs(res.rewritten or {}) do
    kinds[#kinds + 1] = r.kind .. ":" .. r.id
  end
  eq(kinds, { "milestone:" .. ms.id }, "rewritten names it")
  eq(
    assert(milestones.find(ms.id, { root = root })).includes,
    { "lib.nvim/stays", "cascade.nvim/member" },
    "includes names the new id, in its place"
  )
  eq(
    assert(milestones.find(other.id, { root = root })).includes,
    { "lib.nvim/stays" },
    "the other milestone is as it was"
  )
  local found = {}
  for _, f in ipairs(assert(require("tasks_nvim.check").run(o)).findings) do
    found[f.code] = true
  end
  ok(not found["milestone-include-unknown"], "check finds no unknown member")
end
