-- TESTS/tasks_ci_claim_expired_spec.lua -- `tasks ci --own-since=<rev> --strict`: an expired claim of another session
-- (`claim-expired`) holds up only a push that changes the claimed task (its file, or the folder of a folder task); a
-- push that leaves it alone sees the line as `not counted`. Without --own-since it counts as before.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local ci = require("tasks_nvim.ci")
  local index = require("tasks_nvim.index")

  local EXPIRED =
    '{"by":"chat-gone","since":"2026-01-01T06:00:00Z","until":"2026-01-01T10:00:00Z"}\n'

  local root = F.vault(H)
  F.task(H, root, "lib.nvim", "claimed", F.meta("Claimed", "open"), "\nTheirs.\n")
  F.task(H, root, "lib.nvim", "other", F.meta("Other", "open"), "\nMine.\n")
  -- a folder task with an attachment
  H.write(root .. "/lib.nvim/ROADMAP/tasks/box/box.md", F.text(F.meta("Box", "open"), "\nBox.\n"))
  H.write(root .. "/lib.nvim/ROADMAP/tasks/box/note.txt", "x\n")
  assert(index.write_all({ root = root }))
  H.write(root .. "/.claims/lib.nvim/claimed.json", EXPIRED)
  H.write(root .. "/.claims/lib.nvim/box.json", EXPIRED)

  ---@param paths string[]
  local function gate(paths)
    local res = ci.run({
      root = root,
      lint = false,
      strict = true,
      own_since = "origin/main",
      changed_paths = function()
        return paths
      end,
    })
    return res, table.concat(res.lines, "\n")
  end

  -- a push of another task of the same area: the expired claims are shown, not counted
  local res, text = gate({ "lib.nvim/ROADMAP/tasks/other.md", "lib.nvim/ROADMAP/TASKS.md" })
  eq(res.code, 0, text)
  has(text, "not counted (the push does not change the claimed task)")
  has(text, "claim-expired")
  has(text, "check: 0 error(s), 0 warning(s)")

  -- a push of the claimed task itself: the warning counts under strict
  res, text = gate({ "lib.nvim/ROADMAP/tasks/claimed.md" })
  eq(res.code, 1, text)
  ok(vim.tbl_contains(res.failed, "check"), text)
  has(text, "(strict: warnings count)")

  -- a push of an attachment of the folder task: its claim counts, the other one does not
  res, text = gate({ "lib.nvim/ROADMAP/tasks/box/note.txt" })
  eq(res.code, 1, text)
  has(text, "check: 0 error(s), 1 warning(s)")

  -- without --own-since (the full gate) every expired claim counts, as before
  res = ci.run({ root = root, lint = false, strict = true })
  eq(res.code, 1)
  ok(vim.tbl_contains(res.failed, "check"))

  -- the helper on its own
  local pushed = { ["lib.nvim/ROADMAP/tasks/box/note.txt"] = true }
  ok(ci.claim_is_pushed(root, root .. "/lib.nvim/ROADMAP/tasks/box/box.md", pushed), "folder task")
  ok(
    not ci.claim_is_pushed(root, root .. "/lib.nvim/ROADMAP/tasks/claimed.md", pushed),
    "plain task"
  )
end
