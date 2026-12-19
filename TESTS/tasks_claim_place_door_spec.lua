-- TESTS/tasks_claim_place_door_spec.lua -- the claim of the editor (`:Tasks claim`) and of the ops door (`claim` of
-- `tasks-ops/1`) says on which machine, in which role and where it was made (`host`, `role`, `where`, `session` of
-- `claims.context()`), like `tasks claim` does, and never the address (`ip`). A renewal keeps the fields it does not name.

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local claims = require("tasks_nvim.claims")
  local cmd = require("tasks_nvim.ui.cmd")
  local ops = require("tasks_nvim.ops")

  local root = F.vault(H)
  F.task(H, root, "lib.nvim", "by-editor", F.meta("By editor", "open"))
  F.task(H, root, "lib.nvim", "by-door", F.meta("By door", "open"))
  require("tasks_nvim.vault").set_root(root)

  local saved = { vim.env.CLAUDE_CODE_SESSION_ID, vim.env.NVIM_MACHINE_ROLE }
  vim.env.CLAUDE_CODE_SESSION_ID = "door-session-1234"
  vim.env.NVIM_MACHINE_ROLE = "workstation"
  local real_notify = vim.notify
  vim.notify = function() end
  local function restore()
    vim.notify = real_notify
    vim.env.CLAUDE_CODE_SESSION_ID = saved[1]
    vim.env.NVIM_MACHINE_ROLE = saved[2]
  end
  local fine, why = pcall(function()
    -- the editor
    cmd.task_claim({
      rest = {},
      args = { id = "lib.nvim/by-editor" },
      kv = { by = "me@here" },
      flags = {},
    })
    local c = assert(claims.read(root, "lib.nvim/by-editor"))
    eq(c.host, claims.hostname(), "the editor names the machine")
    eq(c.role, "workstation", "and its role")
    ok(c.where, "and the place of the work")
    eq(c.session and c.session.id, "door-session-1234", "and the chat")
    eq(c.ip, nil, "never the address")

    -- the ops door
    local doc, err = ops.run(
      { ops = { { op = "claim", id = "lib.nvim/by-door", by = "app@here" } } },
      { root = root, today = F.TODAY }
    )
    eq(doc and doc.kind, "tasks.result", vim.inspect(err))
    local d = assert(claims.read(root, "lib.nvim/by-door"))
    eq(d.host, claims.hostname(), "the door names the machine")
    eq(d.role, "workstation", "and its role")
    ok(d.where, "and the place of the work")
    eq(d.ip, nil, "never the address")
  end)
  restore()
  assert(fine, why)
end
