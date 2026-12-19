-- TESTS/tasks_check_strict_cli_spec.lua -- `tasks check --strict`: a warning fails the run (exit 1) like the pre-push
-- gate of a vault; without the flag the same warning stays exit 0, and a clean vault passes with it.

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local cli = require("tasks_nvim.cli")
  local index = require("tasks_nvim.index")

  local body = "\n## Context\n\nWhy.\n"

  ---@param root string
  ---@param ... string
  ---@return integer code, string text
  local function run(root, ...)
    local said = {}
    local function put(s)
      said[#said + 1] = s
    end
    local args = { "check", ... }
    args[#args + 1] = "--vault=" .. root
    local code = cli.run(args, { out = put, err = put })
    return code, table.concat(said, "\n")
  end

  -- a clean vault: --strict changes nothing
  local clean = F.vault(H)
  F.task(H, clean, "lib.nvim", "fine", F.meta("Fine", "open", { { "actor", "cdx" } }), body)
  assert(index.write_area("lib.nvim", { root = clean, today = F.TODAY }))
  local code, text = run(clean, "--strict")
  eq(code, 0, text)

  -- an overdue task is a warning
  local root = F.vault(H)
  F.task(
    H,
    root,
    "lib.nvim",
    "late",
    F.meta("Late", "open", { { "actor", "cdx" }, { "due", "2000-01-01" } }),
    body
  )
  assert(index.write_area("lib.nvim", { root = root, today = F.TODAY }))
  code, text = run(root)
  has(text, "overdue")
  eq(code, 0, "a warning alone passes without --strict: " .. text)
  code, text = run(root, "--strict")
  eq(code, 1, text)
  has(text, "--strict: 1 warning(s) count as failures")
  ok(code ~= 0)
end
