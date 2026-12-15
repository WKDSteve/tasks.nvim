-- TESTS/tasks_ci_claim_orphan_spec.lua -- `tasks ci --own-since=<rev> --strict`: a claim of another session for a task
-- that is not open any more (`claim-orphan`) holds up only a push that changes that task (its open file or folder, or
-- its file in `Backlog/`); a push that leaves it alone sees the line as `not counted`. The claim file lies in the
-- clone's git folder, never in a commit, so no push can bring it or settle it. Without --own-since it counts as before.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local ci = require("tasks_nvim.ci")
  local index = require("tasks_nvim.index")

  -- valid for long: the claim is orphaned, not expired
  local CLAIM = '{"by":"chat-gone","since":"2026-01-01T06:00:00Z","until":"2999-01-01T10:00:00Z"}\n'

  local root = F.vault(H)
  F.task(H, root, "lib.nvim", "other", F.meta("Other", "open"), "\nMine.\n")
  -- finished in another worktree of the clone; its claim stayed behind
  H.write(
    root .. "/lib.nvim/Backlog/TASKS/2026-01-02_finished.md",
    F.text(F.meta("Finished", "done"), "\nDone.\n")
  )
  assert(index.write_all({ root = root }))
  H.write(root .. "/.claims/lib.nvim/finished.json", CLAIM)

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

  -- a push of another task of the same area: the orphaned claim is shown, not counted
  local res, text = gate({ "lib.nvim/ROADMAP/tasks/other.md", "lib.nvim/ROADMAP/TASKS.md" })
  eq(res.code, 0, text)
  has(text, "not counted (the push does not change the claimed task)")
  has(text, "claim-orphan")
  has(text, "check: 0 error(s), 0 warning(s)")

  -- a push that finishes the task itself (its open file goes, its Backlog file comes): the warning counts
  res, text = gate({
    "lib.nvim/ROADMAP/tasks/finished.md",
    "lib.nvim/Backlog/TASKS/2026-01-02_finished.md",
  })
  eq(res.code, 1, text)
  ok(vim.tbl_contains(res.failed, "check"), text)
  has(text, "(strict: warnings count)")
  has(text, "check: 0 error(s), 1 warning(s)")

  -- without --own-since (the full gate) the orphaned claim counts, as before
  res = ci.run({ root = root, lint = false, strict = true })
  eq(res.code, 1)
  ok(vim.tbl_contains(res.failed, "check"))

  -- the helper on its own
  local function pushed(...)
    local set = {}
    for _, p in ipairs({ ... }) do
      set[p] = true
    end
    return set
  end
  local id = "lib.nvim/finished"
  ok(ci.orphan_is_pushed(id, pushed("lib.nvim/ROADMAP/tasks/finished.md")), "open file")
  ok(ci.orphan_is_pushed(id, pushed("lib.nvim/ROADMAP/tasks/finished/note.txt")), "folder task")
  ok(
    ci.orphan_is_pushed(id, pushed("lib.nvim/Backlog/TASKS/2026-01-02_finished.md")),
    "finished file"
  )
  ok(
    ci.orphan_is_pushed(id, pushed("lib.nvim/Backlog/FEATURES/2026-01-02_finished/a.png")),
    "finished folder"
  )
  ok(not ci.orphan_is_pushed(id, pushed("lib.nvim/ROADMAP/tasks/finished-two.md")), "a longer slug")
  ok(
    not ci.orphan_is_pushed(id, pushed("lib.nvim/Backlog/TASKS/2026-01-02_finished-two.md")),
    "a longer done slug"
  )
  ok(not ci.orphan_is_pushed(id, pushed("other.nvim/ROADMAP/tasks/finished.md")), "another area")
  ok(ci.orphan_is_pushed(nil, pushed()), "no id: counts")
end
