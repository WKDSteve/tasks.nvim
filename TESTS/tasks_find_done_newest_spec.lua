-- TESTS/tasks_find_done_newest_spec.lua -- an id with more than one finished file (made by hand, or finished on two
-- machines): `reopen` and a `set` on the finished task take the one finished last, not the first by folder and name.

---@diagnostic disable: need-check-nil

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local mutate = require("tasks_nvim.mutate")
  local scan = require("tasks_nvim.scan")

  local root = vim.fs.normalize(F.vault(H))
  local o = { root = root, today = F.TODAY }

  ---@param bucket string
  ---@param name string
  ---@param title string
  ---@return string path
  local function finished(bucket, name, title)
    local path = ("%s/lib.nvim/Backlog/%s/%s"):format(root, bucket, name)
    H.write(path, F.text({ { "title", title }, { "status", "done" } }))
    return path
  end

  local old = finished("FEATURES", "2025-01-01_chore.md", "first round")
  local middle = finished("TASKS", "2025-06-01_chore.md", "second round")
  local new = finished("TASKS", "2026-05-01_chore.md", "third round")

  eq(scan.find_done("lib.nvim/chore", { root = root }).title, "third round")

  ok(mutate.set("lib.nvim/chore", { ci = "green" }, o))
  ok(H.read(new):find("ci: green", 1, true), "the last finish is the one written")
  ok(not H.read(old):find("ci: green", 1, true))

  ok(mutate.reopen("lib.nvim/chore", o))
  local open = root .. "/lib.nvim/ROADMAP/tasks/chore.md"
  ok(H.read(open):find("third round", 1, true), "the last finish comes back")
  ok(not H.exists(new))
  ok(H.exists(old) and H.exists(middle), "the earlier ones stay")
end
