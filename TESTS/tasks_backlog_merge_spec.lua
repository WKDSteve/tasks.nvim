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

  -- ── what is no doubled section stays ──────────────────────────────────
  ---@param ... string
  local function doc(...)
    return table.concat({ ... }, "\n") .. "\n"
  end
  ---@param text string
  ---@param message string
  local function untouched_by_fold(text, message)
    local got, did = mutate.readme_normalize(text)
    eq(did, false, message)
    eq(got, text, message)
  end
  local th, ts = "| Datei | Inhalt |", "|---|---|"

  untouched_by_fold(
    doc("## TASKS (1)", "", "| File | Content |", "| --- | --- |", row("a")),
    "the English head is no row"
  )
  untouched_by_fold(
    doc("## TASKS (1)", "", th, "|:---|---:|", row("a")),
    "an aligned separator is no row"
  )
  untouched_by_fold(
    doc("## TASKS (1)", "", th, ts, row("a"), "", "```md", "## TASKS (0)", th, ts, "```"),
    "a heading in a code block is none"
  )
  untouched_by_fold(
    doc("## TASKS (1)", "", th, ts, row("a"), "", "| Kurz | Lang |", ts, "| x | y |"),
    "another table is not part of the index"
  )
  untouched_by_fold(
    doc("## TASKS (1)", "", th, ts, row("a"), "", "## TASKS (by hand)", "", "A note."),
    "a heading with more words is its own section"
  )
  untouched_by_fold(
    doc("## TASKS (2)", "", th, ts, row("a"), "", "### Older", "", th, ts, row("b")),
    "two tables somebody put text between"
  )

  -- the text of a folded section keeps its blank lines, its code blocks and its side of the table
  local intro = { "```", "a", "", "a", "```", "", "See below." }
  local function with_text(name)
    local lines = vim.list_extend({ "## TASKS (1)", "" }, intro)
    return vim.list_extend(lines, { "", th, ts, row(name), "", "After.", "" })
  end
  local both = vim.list_extend(with_text("a"), with_text("b"))
  local want = vim.list_extend({ "## TASKS (2)", "" }, intro)
  vim.list_extend(want, { "", th, ts, row("a"), row("b"), "", "After." })
  local got = mutate.readme_normalize(doc(unpack(both)))
  eq(got, doc(unpack(want)), "text of a folded section")
  untouched_by_fold(got, "folding twice changes nothing")

  local english = doc("## TASKS (1)", "", "| File | Content |", "| --- | --- |", row("a"))
    .. doc("## TASKS (1)", "", th, ts, row("b"))
  eq(
    mutate.readme_normalize(english),
    doc("## TASKS (2)", "", "| File | Content |", "| --- | --- |", row("a"), row("b")),
    "one head for both, and no head among the rows"
  )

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

  local code, said = run(root, { "push", "--sync" })
  eq(code, 0, "push: " .. said)
  local remote = git(bare, { "show", "main:lib.nvim/Backlog/README.md" })
  local _, headings_there = remote:gsub("## TASKS %(", "")
  eq(headings_there, 1, "the heading is there once: " .. remote)
  ok(remote:find("## TASKS (3)", 1, true), "with the right count: " .. remote)
  for _, name in ipairs({ "a", "b", "c" }) do
    ok(remote:find(row(name), 1, true), "row " .. name)
  end
  eq(git(root, { "log", "--format=%s", "origin/main..HEAD" }), "", "no commit is left behind")
  eq(vim.trim(H.read(root .. readme)), remote, "the checkout has what the remote has")

  -- a push that did not sync leaves the original; the next one must not replay it onto the folded index either
  ---@param dir string
  ---@param name string
  local function finish(dir, name)
    H.write(dir .. readme, mutate.readme_add_row(H.read(dir .. readme), "TASKS", name, row(name)))
    H.write(dir .. "/lib.nvim/note-" .. name .. ".md", name .. "\n")
    git(dir, { "add", "--", "lib.nvim/note-" .. name .. ".md" })
    commit(dir, "finish " .. name)
  end
  eq(select(2, git(other, { "pull", "-q", "--rebase" })), 0, "the other session catches up again")
  finish(other, "d.md")
  eq(select(2, git(other, { "push", "-q", "origin", "main" })), 0, "the other session pushes again")
  finish(root, "e.md")
  code, said = run(root, { "push" })
  eq(code, 0, "push without sync: " .. said)

  H.write(root .. "/lib.nvim/theirs.txt", "not mine\n")
  git(root, { "add", "--", "lib.nvim/theirs.txt" })
  local _, committed = git(root, {
    "commit",
    "-q",
    "--author=x <x@example.org>",
    "-m",
    "of another author",
  })
  eq(committed, 0, "a commit of another author")
  finish(root, "f.md")
  -- a row another session has not committed yet
  H.write(root .. readme, mutate.readme_add_row(H.read(root .. readme), "TASKS", "g.md", row("g")))

  code, said = run(root, { "push", "--sync" })
  eq(code, 0, "second push: " .. said)
  eq(
    git(root, { "log", "--format=%s", "origin/main..HEAD" }),
    "of another author",
    "only the commit that did not go out is left"
  )
  local tree = H.read(root .. readme)
  ok(tree:find(row("g"), 1, true), "the uncommitted row stays: " .. tree)
end
