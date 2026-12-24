-- TESTS/tasks_backlog_merge_spec.lua -- a `Backlog/README.md` that `merge=union` left with a section twice or with a
-- stale count: `readme_normalize`, the row writers, and `tasks push` of two sessions that finished tasks.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local mutate = require("tasks_nvim.mutate")

  ---@param name string
  local function row(name)
    return ("| [`%s.md`](./TASKS/%s.md) | %s |"):format(name, name, name)
  end

  ---@param count integer
  ---@param ... string
  local function section(count, ...)
    return table.concat(
      { ("## TASKS (%d)"):format(count), "", "| Datei | Inhalt |", "|---|---|", ... },
      "\n"
    )
  end

  local head = "# lib.nvim -- Backlog\n\nFinished work.\n\n"
  local tail = "\n\n## FEATURES (0)\n\n_noch leer_\n"
  local sound = head .. section(3, row("c"), row("b"), row("a")) .. tail

  -- the section twice, one row on both sides
  local twice = head
    .. section(2, row("c"), row("a"))
    .. "\n"
    .. section(2, row("b"), row("a"))
    .. tail
  local fixed, changed = mutate.readme_normalize(twice)
  eq(changed, true, "a doubled section is folded")
  eq(fixed, head .. section(3, row("c"), row("a"), row("b")) .. tail)

  -- two headings above one table
  local headings = head .. "## TASKS (2)\n" .. section(3, row("c"), row("b"), row("a")) .. tail
  eq(mutate.readme_normalize(headings), sound, "two headings above one table")

  -- one heading, the count of one side
  local stale = head .. section(2, row("c"), row("b"), row("a")) .. tail
  eq(mutate.readme_normalize(stale), sound, "a stale count")

  local same, untouched = mutate.readme_normalize(sound)
  eq(untouched, false, "sound text is left alone")
  eq(same, sound)

  local crlf = H.crlf(twice)
  eq(
    mutate.readme_normalize(crlf),
    H.crlf(head .. section(3, row("c"), row("a"), row("b")) .. tail),
    "CRLF is kept"
  )

  -- the writers work on the folded text
  local added = mutate.readme_add_row(twice, "TASKS", "d.md", row("d"))
  eq(added, head .. section(4, row("d"), row("c"), row("a"), row("b")) .. tail)
  local again, folded = mutate.readme_add_row(twice, "TASKS", "a.md", row("a"))
  eq(folded, true, "a row that is there already still folds the sections")
  eq(again, fixed)
  local removed = mutate.readme_remove_row(twice, "TASKS", "b.md")
  eq(removed, head .. section(2, row("c"), row("a")) .. tail, "a row of the second section")

  -- ── tasks push ────────────────────────────────────────────────────────
  local R =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/vault_remote_fixture.lua")(H)
  local git, run, setup_remote = R.git, R.run, R.setup_remote
  local root, other, bare = setup_remote()
  local readme = "/lib.nvim/Backlog/README.md"

  ---@param dir string
  ---@param message string
  local function commit(dir, message)
    git(dir, { "add", "--", ".gitattributes", "lib.nvim/Backlog/README.md" })
    eq(select(2, git(dir, { "commit", "-q", "-m", message })), 0, message)
  end

  H.write(root .. "/.gitattributes", "*/Backlog/README.md merge=union\n")
  H.write(root .. readme, head .. section(1, row("a")) .. tail)
  commit(root, "seed backlog")
  eq(select(2, git(root, { "push", "-q", "origin", "main" })), 0, "seed push")
  eq(select(2, git(other, { "pull", "-q", "--rebase" })), 0, "the other session catches up")

  H.write(
    other .. readme,
    mutate.readme_add_row(H.read(other .. readme), "TASKS", "b.md", row("b"))
  )
  commit(other, "finish b")
  eq(select(2, git(other, { "push", "-q", "origin", "main" })), 0, "the other session pushes")
  H.write(root .. readme, mutate.readme_add_row(H.read(root .. readme), "TASKS", "c.md", row("c")))
  commit(root, "finish c")

  local code, said = run(root, { "push" })
  eq(code, 0, "push: " .. said)
  local remote = git(bare, { "show", "main:lib.nvim/Backlog/README.md" })
  local _, headings_there = remote:gsub("## TASKS %(", "")
  eq(headings_there, 1, "the heading is there once: " .. remote)
  ok(remote:find("## TASKS (3)", 1, true), "with the right count: " .. remote)
  for _, name in ipairs({ "a", "b", "c" }) do
    ok(remote:find(row(name), 1, true), "row " .. name)
  end
end
