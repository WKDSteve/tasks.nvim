-- TESTS/tasks_vault_push_frontmatter_conflict_spec.lua -- `tasks push`: two sides that set the same field of a task file differently (status) stay a conflict, and the message names the field.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local R =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/vault_remote_fixture.lua")(H)
  local git, run, setup_remote = R.git, R.run, R.setup_remote

  local BODY = table.concat({
    "",
    "A summary line.",
    "",
    "## Kontext",
    "",
    "Some context that both sides keep as it is.",
    "More lines so that git sees the moved file as the same file.",
    "And one more line of context.",
    "",
    "## Akzeptanz",
    "",
    "- [ ] something",
    "",
  }, "\n")

  ---@param fields string[]
  ---@param body? string
  local function doc(fields, body)
    return "---\n" .. table.concat(fields, "\n") .. "\n---\n" .. (body or BODY)
  end

  -- 3. Both sides set status differently: still a conflict, and the message names the field --------------------------
  do
    local root, other, bare = setup_remote()
    local keep = "lib.nvim/ROADMAP/tasks/keep.md"
    H.write(other .. "/" .. keep, doc({ "title: Keep", "status: parked", "updated: 2026-12-15" }))
    git(other, { "commit", "-q", "-am", "park keep" })
    git(other, { "push", "-q", "origin", "main" })
    local theirs = git(bare, { "rev-parse", "main" })
    H.write(root .. "/" .. keep, doc({ "title: Keep", "status: blocked", "updated: 2026-12-15" }))
    git(root, { "commit", "-q", "-am", "block keep" })
    local code, said = run(root, { "push", "--no-sync" })
    eq(code, 1, "refused: " .. said)
    ok(said:find(keep, 1, true), "names the file: " .. said)
    ok(said:find("both sides changed status", 1, true), "and the field: " .. said)
    eq(git(bare, { "rev-parse", "main" }), theirs, "nothing went out")
  end
end
