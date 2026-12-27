-- TESTS/tasks_notes_spec.lua -- notes as reference works: `note-new`, `reports --tag/--search`, the form in `check`.
-- @scans-data: the spec lists its fixture vault in the temp folder only

return function(H)
  local eq, has, lacks = H.eq, H.has, H.lacks
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local cli = require("tasks_nvim.cli")
  local check = require("tasks_nvim.check")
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

  local code, out =
    run({ "note-new", "lib.nvim", "--title=Wo finde ich Löten", "--tags=werkstatt,Löten" })
  eq(code, 0)
  has(out, "lib.nvim/ref/wo-finde-ich-loeten")
  local file = root .. "/lib.nvim/ROADMAP/nachschlagewerke/wo-finde-ich-loeten.md"
  local made = H.read(file)
  has(made, "tags: [werkstatt, Löten]")
  has(made, "Stand " .. F.TODAY)
  has(made, "## Änderungslog")

  local _
  local again, err
  again, _, err = run({ "note-new", "lib.nvim", "--title=Wo finde ich Löten" })
  eq(again, 1, "a note is never overwritten")
  has(err, "exists already")
  eq(H.read(file), made)
  eq((run({ "note-new", "lib.nvim", "--title=x", "--slug=../weg" })), 1)
  eq((run({ "note-new", "nirgends", "--title=x" })), 1)

  local refs = root .. "/lib.nvim/ROADMAP/nachschlagewerke/"
  H.write(refs .. "a(1).md", "# A\n\nStand 2026-01-01.\n\n## Änderungslog\n")
  H.write(refs .. "ü x.md", "# U\n\nStand 2026-01-01.\n\n## Änderungslog\n")
  H.write(
    refs .. "links.md",
    '# L\n\nStand 2026-01-01.\n\n[p](a(1).md) [e](%C3%BC%20x.md "Titel") [w](<ü x.md>)\n\n## Änderungslog\n'
  )

  H.write(
    root .. "/lib.nvim/ROADMAP/nachschlagewerke/alt.md",
    "# Alt\n\nText über Kabel.\n[weg](./gibt-es-nicht.md) [web](https://example.org) `[code](nein.md)`\n"
  )

  code, out = run({ "reports", "--tag=LÖTEN" })
  eq(code, 0)
  has(out, "wo-finde-ich-loeten")
  lacks(out, "ref/alt")
  code, out = run({ "reports", "--search=kabel text" })
  eq(code, 0)
  has(out, "ref/alt")
  lacks(out, "wo-finde-ich-loeten")

  local found = vim.inspect(check.run({ root = root, today = F.TODAY }))
  has(found, "note-head")
  has(found, "gibt-es-nicht.md")
  lacks(found, "nein.md")
  lacks(found, "a(1")
  lacks(found, "%C3")
  lacks(found, "<ü")
  lacks(found, "wo-finde-ich-loeten")
end
