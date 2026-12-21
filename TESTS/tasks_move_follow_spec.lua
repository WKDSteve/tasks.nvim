-- TESTS/tasks_move_follow_spec.lua -- `tasks move` into another area follows what a rename follows: the `point:` of
-- tasks promoted out of the moved one, the `-> <id>` arrows of learning points in tasks and paths, and a `refs:`
-- entry that is the file's path. Finished tasks keep theirs.
-- @scans-data (what it lists is a fixture vault in a temp folder)

---@diagnostic disable: need-check-nil
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has, lacks = H.eq, H.ok, H.has, H.lacks
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local moves = require("tasks_nvim.moves")

  local root = F.vault(H)
  local A, B = "lib.nvim", "cascade.nvim"
  local ARROW = "\226\134\146"
  local old, new = A .. "/mover", B .. "/mover"

  F.task(H, root, A, "mover", F.meta("Mover", "open"))
  F.task(H, root, A, "child", F.meta("Child", "open", { { "point", old .. "#part" } }))
  F.task(
    H,
    root,
    A,
    "holder",
    F.meta("Holder", "open", { { "refs", "[" .. A .. "/ROADMAP/tasks/mover.md]" } }),
    "\n## Lernpunkte\n\n- [ ] Part " .. ARROW .. " " .. old .. " {#part}\n"
  )
  H.write(
    root .. "/" .. A .. "/ROADMAP/paths/way.md",
    "---\ntitle: Way\n---\n\n## Lernpunkte\n\n- [ ] Step " .. ARROW .. " " .. old .. " {#step}\n"
  )

  local report = assert(moves.preview(old, B, { root = root }))
  local seen = {}
  for _, r in ipairs(report.references) do
    seen[r.kind .. " " .. tostring(r.id)] = true
  end
  ok(seen["point " .. A .. "/child"], "preview names the point")
  ok(seen["arrow " .. A .. "/holder"], "preview names the arrow of a task")
  ok(seen["arrow " .. A .. "/way"], "preview names the arrow of a path")
  ok(seen["refs " .. A .. "/holder"], "preview names the path in refs")

  local result, err = moves.move(old, B, { root = root, today = F.TODAY })
  ok(result, tostring(err))
  eq(#result.notes, 0, "nothing is left over")

  local child = H.read(root .. "/" .. A .. "/ROADMAP/tasks/child.md")
  has(child, new .. "#part", "point follows")
  local holder = H.read(root .. "/" .. A .. "/ROADMAP/tasks/holder.md")
  has(holder, ARROW .. " " .. new, "arrow of a task follows")
  has(holder, B .. "/ROADMAP/tasks/mover.md", "refs path follows")
  lacks(holder, A .. "/ROADMAP/tasks/mover.md", "no old path left")
  local way = H.read(root .. "/" .. A .. "/ROADMAP/paths/way.md")
  has(way, ARROW .. " " .. new, "arrow of a path follows")
end
