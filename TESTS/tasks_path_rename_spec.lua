-- TESTS/tasks_path_rename_spec.lua -- `tasks rename` of a learning path: what names it follows.
-- @scans-data

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local cli = require("tasks_nvim.cli")
  local te = require("tasks_nvim.time_entries")

  local root = F.vault(H)
  local AREA = "lib.nvim"
  local base = root .. "/" .. AREA
  local function doc(lines, body)
    return "---\n" .. table.concat(lines, "\n") .. "\n---\n\n" .. (body or "Text.\n")
  end
  local path_text = doc(
    { "title: Old", "status: doing", "created: 2026-01-01", "updated: 2026-01-01" },
    "## Lernpunkte\n\n- [ ] first {#one}\n"
  )
  H.write(base .. "/ROADMAP/paths/old.md", path_text)
  H.write(
    base .. "/ROADMAP/paths/next.md",
    doc({
      "title: Next",
      "status: planning",
      'requires: [lib.nvim/old, "work:ops/setup", "[[no-such-thing]]", "[[lib.nvim/old|Basics]]"]',
      "created: 2026-01-01",
      "updated: 2026-01-01",
    })
  )
  H.write(
    base .. "/ROADMAP/tasks/learn.md",
    doc({
      "title: Learn",
      "status: open",
      "created: 2026-01-01",
      "updated: 2026-01-01",
      "point: lib.nvim/old#one",
      "repeat: weekly",
      "repeat_after: lib.nvim/old#one",
      "refs: [lib.nvim/old]",
    })
  )
  local entry = { all_day = false, start = "09:00", ["end"] = "10:00", type = "training" }
  entry.title, entry.tags, entry.note, entry.path = "Read", {}, "", "lib.nvim/old#one"
  local sum = te.sum_of(entry)
  local day = base .. "/TIME/2026-01-05.md"
  H.write(
    day,
    ("---\ndate: 2026-01-05\nupdated: 2026-01-05\n---\n\n- 09:00-10:00 training: Read {source=demo key=k sum=%s path=lib.nvim/old#one}\n- 10:00-11:00 work: other {path=lib.nvim/oldest}\n"):format(
      sum
    )
  )

  local history = root .. "/_Telemetry/history/learn-2026-01.jsonl"
  H.write(
    history,
    '{"day":"2026-01-02","path":"lib.nvim/old"}\n{"day":"2026-01-02","path":"lib.nvim/oldest"}\n'
  )

  local said, warned = {}, {}
  local function run(args)
    said, warned = {}, {}
    args[#args + 1] = "--vault=" .. root
    return cli.run(args, {
      out = function(line)
        said[#said + 1] = line
      end,
      err = function(line)
        warned[#warned + 1] = line
      end,
    })
  end

  -- a dry run writes nothing
  eq(run({ "rename", "lib.nvim/old", "new", "--dry-run" }), 0, table.concat(warned, "\n"))
  has(table.concat(said, "\n"), "would-change\tpoint\tlib.nvim/learn")
  eq(H.read(base .. "/ROADMAP/paths/old.md"), path_text)

  -- a taken slug is refused
  eq(run({ "rename", "lib.nvim/old", "next" }), 1)
  eq(H.read(base .. "/ROADMAP/paths/old.md"), path_text)

  -- a write that fails late puts every file back, in the file and in the folder form
  vim.fn.delete(base .. "/ROADMAP/paths/old.md")
  local fsio = require("tasks_nvim.fsio")
  local real = fsio.write_atomic
  for _, form in ipairs({ "file", "folder" }) do
    local dir = base .. "/ROADMAP/paths/"
    local from = form == "file" and (dir .. "old.md") or (dir .. "old/old.md")
    H.write(from, path_text)
    local files = {
      from,
      dir .. "next.md",
      base .. "/ROADMAP/tasks/learn.md",
      day,
      history,
    }
    local before = {}
    for i, f in ipairs(files) do
      before[i] = H.read(f)
    end
    local failed = false
    fsio.write_atomic = function(path, text)
      if fsio.norm(path) == fsio.norm(history) then
        failed = true
        return false, "disk full"
      end
      return real(path, text)
    end
    local code = run({ "rename", "lib.nvim/old", "gone" })
    fsio.write_atomic = real
    ok(failed, "the write was reached")
    eq(code, 1, form)
    for i, f in ipairs(files) do
      eq(H.read(f), before[i], form .. ": " .. f)
    end
    eq(vim.uv.fs_stat(dir .. "gone.md"), nil, form)
    eq(vim.uv.fs_stat(dir .. "gone"), nil, form)
    vim.fn.delete(from)
    if form == "folder" then
      vim.fn.delete(dir .. "old", "d")
    end
  end

  H.write(base .. "/ROADMAP/paths/old.md", path_text)
  eq(run({ "rename", "lib.nvim/old", "new" }), 0, table.concat(warned, "\n"))
  eq(vim.uv.fs_stat(base .. "/ROADMAP/paths/old.md"), nil)
  has(H.read(base .. "/ROADMAP/paths/new.md"), "- [ ] first {#one}")
  -- what the engine could not resolve stays, and the alias with its link
  local next_text = H.read(base .. "/ROADMAP/paths/next.md")
  for _, part in ipairs({
    "lib.nvim/new",
    "work:ops/setup",
    "[[no-such-thing]]",
    "[[lib.nvim/new|Basics]]",
  }) do
    has(next_text, part)
  end
  local task = H.read(base .. "/ROADMAP/tasks/learn.md")
  has(task, "point: lib.nvim/new#one")
  has(task, "refs: [lib.nvim/new]")
  has(task, "repeat_after: lib.nvim/new#one")
  has(H.read(history), '"path":"lib.nvim/new"')
  has(H.read(history), '"path":"lib.nvim/oldest"')
  local written = H.read(day)
  has(written, "path=lib.nvim/new#one")
  has(written, "path=lib.nvim/oldest")
  -- the imported entry counts as unchanged under the new name too
  local read = te.parse(written, { path = day, area = AREA, date = "2026-01-05" })
  ok(not read.entries[1].edited, vim.inspect(read.entries[1]))

  -- the folder form: the folder and the file take the name, the assets come along
  H.write(base .. "/ROADMAP/paths/big/big.md", path_text)
  H.write(base .. "/ROADMAP/paths/big/note.txt", "asset")
  eq(run({ "rename", "lib.nvim/big", "huge" }), 0, table.concat(warned, "\n"))
  ok(H.read(base .. "/ROADMAP/paths/huge/huge.md"):find("first", 1, true) ~= nil)
  eq(H.read(base .. "/ROADMAP/paths/huge/note.txt"), "asset")
  eq(vim.uv.fs_stat(base .. "/ROADMAP/paths/big"), nil)
end
