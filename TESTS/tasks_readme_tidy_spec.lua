-- TESTS/tasks_readme_tidy_spec.lua -- `Backlog/README.md` after a union merge (`mutate.readme_tidy`): every heading once
-- with the right count, every row once and none lost; `done`, `reopen` and `tasks push` leave it so.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local mutate = require("tasks_nvim.mutate")
  local R =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/vault_remote_fixture.lua")(H)

  local function row(bucket, name, text)
    return ("| [`%s`](./%s/%s) | %s |"):format(name, bucket, name, text or name)
  end
  local function lines(...)
    return table.concat({ ... }, "\n") .. "\n"
  end
  local HEAD, SEP = "| Datei | Inhalt |", "|---|---|"
  local A, B = row("TASKS", "2026-10-01_a.md"), row("TASKS", "2026-10-02_b.md")
  local C, D = row("TASKS", "2026-10-03_c.md"), row("TASKS", "2026-10-03_d.md")
  local F1 = row("FEATURES", "2026-10-01_f.md")

  -- the shape a union merge leaves: two headings, one of them without a table, a row on both sides
  local merged = lines(
    "# x",
    "",
    "## FEATURES (1)",
    "",
    HEAD,
    SEP,
    F1,
    "",
    "## TASKS (2)",
    "",
    HEAD,
    SEP,
    D,
    A,
    "## TASKS (3)",
    "## TASKS (3)",
    "",
    "| File | Content |",
    "| --- | --- |",
    C,
    "",
    HEAD,
    SEP,
    B,
    A,
    "",
    "A line somebody wrote."
  )
  local want = lines(
    "# x",
    "",
    "## FEATURES (1)",
    "",
    HEAD,
    SEP,
    F1,
    "",
    "## TASKS (4)",
    "",
    HEAD,
    SEP,
    D,
    C,
    B,
    A,
    "",
    "A line somebody wrote."
  )
  eq(mutate.readme_tidy(merged), want, "one section, newest first, each row once, the text kept")
  eq(mutate.readme_tidy(want), want, "a second time changes nothing")
  eq(mutate.readme_tidy(H.crlf(merged)), H.crlf(want), "CRLF stays CRLF")
  eq(
    mutate.readme_tidy(lines("## TASKS (0)", "", "_noch leer_", "## TASKS (0)", "", "_noch leer_")),
    lines("## TASKS (0)", "", "_noch leer_"),
    "two empty ones"
  )

  -- one heading: the order stays, only the double row and the count are mended
  eq(
    mutate.readme_tidy(lines("## TASKS (7)", "", HEAD, SEP, A, C, A, "", "Tail.")),
    lines("## TASKS (2)", "", HEAD, SEP, A, C, "", "Tail."),
    "a single section"
  )
  for _, untouched in ipairs({
    lines("# x", "", "## TASKS (3)", "", "- by hand", ""),
    lines("## Notes", "a", "## Notes", "b"),
    lines("## TASKS (1)", "", HEAD, SEP, A) .. "\n\n",
    "",
  }) do
    eq(mutate.readme_tidy(untouched), untouched, "nothing to do")
  end

  -- a finish and a reopen see the whole list, not its first part
  local E = row("TASKS", "2026-10-05_e.md")
  local added, changed = mutate.readme_add_row(merged, "TASKS", "2026-10-05_e.md", E)
  ok(changed and added:find("## TASKS (5)", 1, true), added)
  local again
  again, changed = mutate.readme_add_row(merged, "TASKS", "2026-10-02_b.md", B)
  eq(again, want, "a row of the second section is not added twice")
  ok(changed, "but the text is mended")
  local less, gone = mutate.readme_remove_row(merged, "TASKS", "2026-10-02_b.md")
  ok(gone and not less:find(B, 1, true), "a row of the second section is found")
  ok(less:find("## TASKS (3)", 1, true), less)

  -- through `tasks push`: two sessions finish one task each
  do
    local root, other, bare = R.setup_remote()
    H.write(root .. "/.gitattributes", "*/Backlog/README.md merge=union\n")
    local base = lines("# lib.nvim", "", "## TASKS (1)", "", HEAD, SEP, A)
    H.write(root .. "/lib.nvim/Backlog/README.md", base)
    R.git(root, { "add", "." })
    R.git(root, { "commit", "-q", "-m", "readme" })
    eq(select(2, R.git(root, { "push", "-q", "origin", "main" })), 0, "seed")
    eq(select(2, R.git(other, { "pull", "-q", "--ff-only" })), 0, "pull")
    local function finish(dir, name, r)
      local path = dir .. "/lib.nvim/Backlog/README.md"
      -- each side counts what it saw: 2 on one, 3 on the other
      H.write(path, (mutate.readme_add_row(H.read(path), "TASKS", name, r)))
      R.git(dir, { "commit", "-q", "-am", "finish " .. name })
    end
    finish(other, "2026-10-02_b.md", B)
    finish(other, "2026-10-03_c.md", C)
    eq(select(2, R.git(other, { "push", "-q", "origin", "main" })), 0, "the other one is first")
    finish(root, "2026-10-03_d.md", D)
    local res, err = require("tasks_nvim.vault_push").push({ root = root, pause_ms = 10 })
    ok(res, "push: " .. tostring(err))
    local landed = R.git(bare, { "show", "main:lib.nvim/Backlog/README.md" })
    local _, heads = landed:gsub("## TASKS", "")
    eq(heads, 1, "one heading: " .. landed)
    ok(landed:find("## TASKS (4)", 1, true), "the right count: " .. landed)
    for _, r in ipairs({ A, B, C, D }) do
      ok(landed:find(r, 1, true), "kept: " .. r)
    end
  end
end
