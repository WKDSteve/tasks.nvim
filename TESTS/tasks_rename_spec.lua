-- TESTS/tasks_rename_spec.lua -- `tasks rename <id> <new-slug>` (`tasks_nvim.moves` with `new_slug`): the file or folder
-- gets the new name and every reference to the id follows; `--dry-run` writes nothing; a taken slug is refused; a
-- failing step puts the vault back.
-- @scans-data (what it lists is a fixture vault in a temp folder)

---@diagnostic disable: need-check-nil
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has, lacks = H.eq, H.ok, H.has, H.lacks
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local cli = require("tasks_nvim.cli")
  local fsio = require("tasks_nvim.fsio")
  local moves = require("tasks_nvim.moves")
  local plans = require("tasks_nvim.plans")

  local root = F.vault(H)
  local A = "lib.nvim"
  local ARROW = "\226\134\146"
  local tasks_dir = root .. "/" .. A .. "/ROADMAP/tasks"

  local function run(argv)
    local out, err = {}, {}
    vim.list_extend(argv, { "--vault=" .. root, "--today=2026-11-21" })
    local code = cli.run(argv, {
      out = function(t)
        out[#out + 1] = t
      end,
      err = function(t)
        err[#err + 1] = t
      end,
    })
    return code, table.concat(out, "\n"), table.concat(err, "\n")
  end

  local function everything()
    local out = {}
    for _, path in ipairs(vim.fn.globpath(root, "**/*", true, true)) do
      if vim.fn.isdirectory(path) == 0 then
        out[path:gsub("\\", "/")] = H.read(path)
      end
    end
    return out
  end

  local made = assert(plans.new(A, {
    root = root,
    today = F.TODAY,
    title = "Ship",
    areas = A,
    target = A .. "/old-name",
  }))
  F.task(
    H,
    root,
    A,
    "old-name",
    F.meta("Old name", "open"),
    "\n## Lernpunkte\n\n- [ ] Part " .. ARROW .. " " .. A .. "/child {#part}\n"
  )
  F.task(H, root, A, "child", F.meta("Child", "open", { { "point", A .. "/old-name#part" } }))
  F.task(H, root, A, "waits", F.meta("Waits", "open", { { "blocked_by", A .. "/old-name" } }))
  F.task(H, root, A, "later", F.meta("Later", "open", { { "after", A .. "/old-name" } }))
  F.task(
    H,
    root,
    "cascade.nvim",
    "mentions",
    F.meta(
      "Mentions",
      "open",
      { { "refs", "[" .. A .. "/old-name, " .. A .. "/ROADMAP/tasks/old-name.md]" } }
    ),
    "\n[the task](../../../lib.nvim/ROADMAP/tasks/old-name.md)\n"
  )
  F.task(
    H,
    root,
    A,
    "points-back",
    F.meta("Points back", "open"),
    "\n## Lernpunkte\n\n- [ ] Again " .. ARROW .. " " .. A .. "/old-name {#again}\n"
  )
  H.write(
    root .. "/" .. A .. "/ROADMAP/paths/lern.md",
    "---\ntitle: Lern\nstatus: planning\ncreated: 2026-11-01\n---\n\n## Lernpunkte\n\n- [ ] Do it "
      .. ARROW
      .. " "
      .. A
      .. "/old-name {#do}\n"
  )
  F.task(H, root, A, "taken", F.meta("Taken", "open"))

  -- ── --dry-run lists what would change and writes nothing ──
  local before = everything()
  local _
  local code, out, err = run({ "rename", A .. "/old-name", "new-name", "--dry-run" })
  eq(code, 0, err)
  has(out, "would-rename\t" .. A .. "/old-name\t" .. A .. "/new-name")
  for _, line in ipairs({
    "after\t" .. A .. "/later",
    "blocked_by\t" .. A .. "/waits",
    "plan_target\t" .. made.id,
    "refs\tcascade.nvim/mentions",
    "point\t" .. A .. "/child",
    "arrow\t" .. A .. "/points-back",
    "arrow\t" .. A .. "/lern",
  }) do
    has(out, "would-change\t" .. line)
  end
  eq(everything(), before, "a dry run writes nothing")

  -- ── refusals ──
  code, _, err = run({ "rename", A .. "/old-name", "taken" })
  eq(code, 1)
  has(err, "open task already")
  code, _, err = run({ "rename", A .. "/old-name", "lern" })
  eq(code, 1)
  has(err, "is taken by")
  code, _, err = run({ "rename", A .. "/old-name", "Bad Slug" })
  eq(code, 1)
  has(err, "slug")
  code, _, err = run({ "rename", A .. "/old-name", "old-name" })
  eq(code, 1)
  has(err, "that slug already")
  code, _, err = run({ "rename", A .. "/old-name" })
  eq(code, 2)
  has(err, "usage: rename")
  eq(everything(), before)

  -- ── a failing step puts the vault back ──
  local write = fsio.write_atomic
  fsio.write_atomic = function(path, text)
    if path:find("paths/lern.md", 1, true) then
      return false, "no"
    end
    return write(path, text)
  end
  local res, merr = moves.move(A .. "/old-name", A, { root = root, new_slug = "new-name" })
  fsio.write_atomic = write
  eq(res, nil)
  has(merr, "cannot rewrite")
  lacks(merr, "rollback incomplete")
  local after_fail = everything()
  for path, text in pairs(before) do
    eq(after_fail[path], text, path)
  end
  eq(vim.fn.filereadable(tasks_dir .. "/new-name.md"), 0)

  -- ── the rename ──
  code, out, err = run({ "rename", A .. "/old-name", "new-name" })
  eq(code, 0, err)
  has(out, "renamed\t" .. A .. "/old-name\t" .. A .. "/new-name")
  eq(vim.fn.filereadable(tasks_dir .. "/old-name.md"), 0)
  ok(H.read(tasks_dir .. "/new-name.md"), "the file has the new name")
  has(H.read(tasks_dir .. "/waits.md"), A .. "/new-name")
  has(H.read(tasks_dir .. "/later.md"), A .. "/new-name")
  has(H.read(tasks_dir .. "/child.md"), "point: " .. A .. "/new-name#part")
  has(H.read(tasks_dir .. "/points-back.md"), ARROW .. " " .. A .. "/new-name {#again}")
  has(H.read(root .. "/" .. A .. "/ROADMAP/paths/lern.md"), ARROW .. " " .. A .. "/new-name {#do}")
  local mentions = H.read(root .. "/cascade.nvim/ROADMAP/tasks/mentions.md")
  has(mentions, A .. "/new-name, " .. A .. "/ROADMAP/tasks/new-name.md")
  has(mentions, "tasks/new-name.md)", "the relative link follows")
  has(H.read(made.path), "target: " .. A .. "/new-name")
  has(H.read(root .. "/" .. A .. "/ROADMAP/TASKS.md"), "new-name")

  -- ── a folder task: folder and file take the name, its asset links stay ──
  local folder = tasks_dir .. "/fold"
  vim.fn.mkdir(folder .. "/assets", "p")
  H.write(folder .. "/assets/a.txt", "a")
  H.write(
    folder .. "/fold.md",
    F.text(F.meta("Fold", "open"), "\n[a](assets/a.txt) [self](fold.md)\n")
  )
  code, _, err = run({ "rename", A .. "/fold", "crease" })
  eq(code, 0, err)
  eq(vim.fn.isdirectory(folder), 0)
  local renamed = assert(H.read(tasks_dir .. "/crease/crease.md"))
  has(renamed, "(assets/a.txt)")
  has(renamed, "(crease.md)")
  eq(H.read(tasks_dir .. "/crease/assets/a.txt"), "a")
end
