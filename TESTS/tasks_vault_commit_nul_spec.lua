-- TESTS/tasks_vault_commit_nul_spec.lua -- `vault_commit.snapshot` with a file that holds a NUL byte (a picture, a PDF)
-- in the tree: `vim.fn.sha256` of Neovim 0.11 refuses such a text (E976), and the command that asked for `--commit`
-- ended there.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local vault_commit = require("tasks_nvim.vault_commit")
  local root = F.vault(H)
  local made = vim.system({ "git", "-C", root, "init", "-q" }, { text = true }):wait()
  eq(made.code, 0, "git init: " .. tostring(made.stderr))

  local name = "lib.nvim/ROADMAP/tasks/shot.png"
  H.write(root .. "/" .. name, "\137PNG\0one")
  local before, err = vault_commit.snapshot({ root = root })
  ok(before and before[name], "the file is in the snapshot: " .. tostring(err))
  local same = vault_commit.snapshot({ root = root })
  eq(#vault_commit.changed_since(before, same), 0, "the same bytes are no change")
  H.write(root .. "/" .. name, "\137PNG\0two")
  local after = vault_commit.snapshot({ root = root })
  eq(
    table.concat(vault_commit.changed_since(before, after), " "),
    name,
    "other bytes behind the NUL are"
  )
end
