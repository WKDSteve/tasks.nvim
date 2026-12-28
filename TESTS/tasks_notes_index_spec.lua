-- TESTS/tasks_notes_index_spec.lua -- the generated table of the notes (`notes-index`) and `:Tasks notes`.
-- @scans-data: the spec lists its fixture vault in the temp folder only

return function(H)
  local eq, has, lacks = H.eq, H.has, H.lacks
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local cli = require("tasks_nvim.cli")
  local notes_cmd = require("tasks_nvim.ui.notes_cmd")
  local vault = require("tasks_nvim.vault")

  local root = F.vault(H)
  vault.set_root(root)
  local function run(argv)
    local out, err = {}, {}
    vim.list_extend(argv, { "--vault=" .. root, "--today=" .. F.TODAY })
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

  local dir = root .. "/lib.nvim/ROADMAP/nachschlagewerke"
  local index = dir .. "/README.md"

  eq((run({ "notes-index" })), 0, "a vault without notes")
  eq(vim.uv.fs_stat(index), nil, "no table without notes")

  eq((run({ "note-new", "lib.nvim", "--title=Zweite [x] | y" })), 0)
  H.write(dir .. "/a b(1).md", "# Erste\n\nStand 2026-01-02.\n\n## Änderungslog\n")
  local code, out = run({ "notes-index", "lib.nvim", "--dry-run" })
  eq(code, 0)
  has(out, "written")
  lacks(H.read(index), "Erste", "a dry run writes nothing")

  eq((run({ "notes-index" })), 0)
  local text = H.read(index)
  has(text, "<!-- GENERATED ")
  has(text, "| [Erste](a%20b%281%29.md) | 2026-01-02 |  |")
  has(text, "Zweite \\[x\\] \\| y")
  eq(text:find("Erste", 1, true) < text:find("Zweite", 1, true), true, "by title")
  eq(select(2, text:gsub("README", "")), 0, "the table does not list itself")
  eq(select(2, run({ "notes-index", "lib.nvim" })), "", "nothing changed, nothing said")

  -- the editor lists the same notes
  local view = assert(notes_cmd.read(root, { area = "lib.nvim", search = "erste" }))
  has(view.lines[1], "lib.nvim  Erste  (2026-01-02)")
  eq(view.path[1], dir .. "/a b(1).md")
  eq(view.path[2], nil)
  eq(assert(notes_cmd.read(root, { tag = "nirgends" })).lines[1], "no notes")
  eq((notes_cmd.read(root, { area = "nirgends" })), nil)

  -- somebody's own README stays
  H.write(index, "# Mine\n")
  local failed, _, err = run({ "notes-index", "lib.nvim" })
  eq(failed, 1)
  has(err, "was not generated")
  eq(H.read(index), "# Mine\n")
  local made, _, warned = run({ "note-new", "lib.nvim", "--title=Dritte" })
  eq(made, 0, "the note is made all the same")
  has(warned, "was not generated")

  -- a README that is there and cannot be read is no missing one
  local fsio = require("tasks_nvim.fsio")
  local max = fsio.MAX_READ_BYTES
  local mine = "# Mine\n" .. string.rep("own line\n", 1000)
  H.write(index, mine)
  fsio.MAX_READ_BYTES = 4000
  local big, _, why = run({ "notes-index", "lib.nvim" })
  fsio.MAX_READ_BYTES = max
  eq(big, 1)
  has(why, "cannot read")
  eq(H.read(index), mine, "what cannot be read is not replaced")

  -- the last note gone, the table goes too
  eq(os.remove(index), true)
  eq((run({ "notes-index", "lib.nvim" })), 0)
  for name in vim.fs.dir(dir) do
    if name ~= "README.md" then
      eq(os.remove(dir .. "/" .. name), true)
    end
  end
  local _, gone = run({ "notes-index", "lib.nvim" })
  has(gone, "removed")
  eq(vim.uv.fs_stat(index), nil)

  H.write(index, mine)
  fsio.MAX_READ_BYTES = 4000
  local kept = run({ "notes-index", "lib.nvim" })
  fsio.MAX_READ_BYTES = max
  eq(kept, 1, "without notes, too")
  eq(H.read(index), mine)

  eq((run({ "notes-index", "nirgends" })), 1)
end
