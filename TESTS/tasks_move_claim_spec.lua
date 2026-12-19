-- TESTS/tasks_move_claim_spec.lua -- `move_area` carries the claim of the task to its new id (same holder and time) and
-- leaves none behind: a claim under the old id would be a `claim-orphan` and the moved task unguarded.

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local claims = require("tasks_nvim.claims")
  local check = require("tasks_nvim.check")
  local index = require("tasks_nvim.index")
  local moves = require("tasks_nvim.moves")

  local root = F.vault(H)
  F.task(H, root, "lib.nvim", "mover", F.meta("Mover", "open"))
  F.task(H, root, "lib.nvim", "plain", F.meta("Plain", "open"))
  assert(index.write_all({ root = root }))
  local opts = { root = root, today = F.TODAY, by = "me1" }

  local res, err = claims.acquire("lib.nvim/mover", { root = root, by = "me1" })
  assert(res, err)
  local before = assert(claims.read(root, "lib.nvim/mover"))

  local moved, merr = moves.move("lib.nvim/mover", "cascade.nvim", opts)
  assert(moved, merr)
  eq(claims.read(root, "lib.nvim/mover"), nil, "no claim left under the old id")
  local after = claims.read(root, "cascade.nvim/mover")
  ok(after, "the claim is under the new id")
  eq(after.by, "me1")
  eq(after.since, before.since)
  eq(after.until_, before.until_)
  local c = assert(check.run({ root = root, today = F.TODAY }))
  for _, f in ipairs(c.findings) do
    ok(f.code ~= "claim-orphan", "no orphan after the move: " .. check.format(f, root))
  end

  -- the way back keeps it as well
  moved, merr = moves.move("cascade.nvim/mover", "lib.nvim", opts)
  assert(moved, merr)
  eq(claims.read(root, "cascade.nvim/mover"), nil)
  eq(assert(claims.read(root, "lib.nvim/mover")).by, "me1")

  -- an unclaimed task gets no claim from a move
  moved, merr = moves.move("lib.nvim/plain", "cascade.nvim", opts)
  assert(moved, merr)
  eq(claims.read(root, "cascade.nvim/plain"), nil)
  eq(claims.read(root, "lib.nvim/plain"), nil)
end
