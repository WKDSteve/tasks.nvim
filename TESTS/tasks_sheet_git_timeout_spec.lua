-- TESTS/tasks_sheet_git_timeout_spec.lua -- every `lua` step of the sheets of tasks.nvim that starts git (a fixture
-- repository made with `git init`/`add`/`commit`, or a CLI command that asks git while it runs: `index --staged`,
-- `history backfill`) carries a `timeout` of its own, at least 30 s. The default RPC limit of a step is 10 s; on a busy
-- machine one git call takes up to 2.4 s, so a step with several of them timed out there (2026-11-30, STEVESPC:
-- `TIMEOUT ... sheet:tasks.cli-index-staged`) without anything being wrong (testing.nvim docs/SHEETS.md, step `lua`).

return function(H)
  local eq, ok = H.eq, H.ok
  local dir = vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/sheets"

  ---Whether the Lua code of a step starts git, directly or through a CLI command that does.
  ---@param code string
  ---@return boolean
  local function starts_git(code)
    return code:find('"git"', 1, true) ~= nil
      or code:find("git%(") ~= nil
      or code:find('"--staged"', 1, true) ~= nil
      or code:find('"backfill"', 1, true) ~= nil
  end

  local seen, missing = 0, {}
  for name, kind in vim.fs.dir(dir) do
    if kind == "file" and name:match("%.sheet%.lua$") then
      local sheet = dofile(dir .. "/" .. name)
      for i, step in ipairs(sheet.steps or {}) do
        if type(step.lua) == "string" and starts_git(step.lua) then
          seen = seen + 1
          if type(step.timeout) ~= "number" or step.timeout < 30000 then
            missing[#missing + 1] = ("%s step %d (timeout %s)"):format(
              name,
              i,
              tostring(step.timeout)
            )
          end
        end
      end
    end
  end
  table.sort(missing)
  -- the detector finds the steps it is about (FALLEN-04): the two of cli-index-staged at least
  ok(seen >= 2, "git steps found: " .. seen)
  eq(missing, {}, "git-heavy lua steps without a timeout of 30 s")
end
