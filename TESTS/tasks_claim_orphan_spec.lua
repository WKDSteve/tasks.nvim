-- TESTS/tasks_claim_orphan_spec.lua -- the claim of a task that is not open (`claim-orphan`): `check` names `unclaim <id>` (never `release`, the verb of `waits_for`), and `unclaim` clears the claim of a finished task whoever holds it; a claim of a task this checkout does not know keeps its guard.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local check = require("tasks_nvim.check")
  local cli = require("tasks_nvim.cli")

  local root = F.vault(H)
  local VALID = '{"by":"%s","since":"2026-01-07T10:00:00Z","until":"2099-01-01T00:00:00Z"}\n'
  -- a finished task whose claim another session never gave back
  H.write(
    root .. "/lib.nvim/Backlog/TASKS/2026-01-07_finished.md",
    F.text(F.meta("Finished", "done", { { "created", "2026-01-01" } }))
  )
  H.write(root .. "/.claims/lib.nvim/finished.json", VALID:format("chat-gone"))
  -- a claim of a task this checkout does not have (another worktree may have it open)
  H.write(root .. "/.claims/lib.nvim/elsewhere.json", VALID:format("chat-busy"))

  ---@param args string[]
  ---@return integer code
  ---@return string said
  local function run(args)
    local said = {}
    local function put(s)
      said[#said + 1] = s
    end
    local code = cli.run(
      vim.list_extend(vim.deepcopy(args), { "--vault=" .. root, "--by=me-here" }),
      { out = put, err = put }
    )
    return code, table.concat(said, "\n")
  end

  local msgs = {}
  for _, f in ipairs(assert(check.run({ root = root, today = "2026-01-08" })).findings) do
    if f.code == "claim-orphan" then
      msgs[f.id] = f.message
    end
  end
  local m = msgs["lib.nvim/finished"]
  ok(m, "the claim of the finished task is an orphan")
  ok(m:find("`unclaim lib.nvim/finished`", 1, true), "the hint names unclaim: " .. m)
  ok(not m:find("release", 1, true), "never release (that verb wakes waits_for tasks): " .. m)
  ok(msgs["lib.nvim/elsewhere"], "the unknown one too")

  -- the finished task: anybody clears its claim, no task file is written
  local before = H.read(root .. "/lib.nvim/Backlog/TASKS/2026-01-07_finished.md")
  local code, said = run({ "unclaim", "lib.nvim/finished" })
  eq(code, 0, "unclaim of a finished task's claim: " .. said)
  ok(not vim.uv.fs_stat(root .. "/.claims/lib.nvim/finished.json"), "the claim is gone")
  eq(H.read(root .. "/lib.nvim/Backlog/TASKS/2026-01-07_finished.md"), before, "the file stays")

  -- a task this checkout does not know: the guard holds, --force --note clears it
  code, said = run({ "unclaim", "lib.nvim/elsewhere" })
  eq(code, 1, "refused: " .. said)
  ok(vim.uv.fs_stat(root .. "/.claims/lib.nvim/elsewhere.json"), "the claim stays")
  code, said = run({ "unclaim", "lib.nvim/elsewhere", "--force", "--note=the session ended" })
  eq(code, 0, "--force --note: " .. said)
  ok(not vim.uv.fs_stat(root .. "/.claims/lib.nvim/elsewhere.json"), "then it goes")

  -- a slug reused: finished long ago here, a new task of that name claimed later (open in another worktree)
  H.write(
    root .. "/lib.nvim/Backlog/TASKS/2025-06-01_reused.md",
    F.text(F.meta("Reused", "done", { { "created", "2025-05-01" } }))
  )
  H.write(root .. "/.claims/lib.nvim/reused.json", VALID:format("chat-busy"))
  code, said = run({ "unclaim", "lib.nvim/reused" })
  eq(code, 1, "a claim taken after the task was finished keeps its guard: " .. said)
  ok(vim.uv.fs_stat(root .. "/.claims/lib.nvim/reused.json"), "the claim stays")
  code, said = run({ "unclaim", "lib.nvim/reused", "--force", "--note=checked, it ended" })
  eq(code, 0, "--force --note: " .. said)

  local left = {}
  for _, f in ipairs(assert(check.run({ root = root, today = "2026-01-08" })).findings) do
    if f.code == "claim-orphan" then
      left[#left + 1] = f.id
    end
  end
  eq(left, {}, "check has no claim-orphan left")
end
