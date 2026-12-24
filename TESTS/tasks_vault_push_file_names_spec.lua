-- TESTS/tasks_vault_push_file_names_spec.lua -- `tasks push` and file names git would quote or read as a pattern: an umlaut, `[12]`.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local R =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/vault_remote_fixture.lua")(H)
  local git, run, setup_remote = R.git, R.run, R.setup_remote

  ---@param fields string[]
  ---@return string
  local function doc(fields)
    return "---\n"
      .. table.concat(fields, "\n")
      .. "\n---\n\nA summary line.\n\nText that both sides keep.\n\n## Akzeptanz\n\n- [ ] something\n"
  end

  -- 1. A task file whose two sides changed different fields is no conflict, with an umlaut in its name either -------
  do
    local root, other, bare = setup_remote()
    local rel = "lib.nvim/ROADMAP/tasks/größe.md"
    H.write(root .. "/" .. rel, doc({ "title: Keep", "status: open", "updated: 2026-12-01" }))
    git(root, { "add", "." })
    git(root, { "commit", "-q", "-m", "add" })
    git(root, { "push", "-q", "origin", "main" })
    git(other, { "pull", "-q" })
    H.write(other .. "/" .. rel, doc({ "title: Keep", "status: parked", "updated: 2026-12-15" }))
    git(other, { "commit", "-q", "-am", "park" })
    git(other, { "push", "-q", "origin", "main" })
    H.write(root .. "/" .. rel, doc({ "title: Kept", "status: open", "updated: 2026-12-16" }))
    git(root, { "commit", "-q", "-am", "rename" })
    local code, said = run(root, { "push", "--no-sync" })
    eq(code, 0, "solved: " .. said)
    local text = git(bare, { "show", "main:" .. rel })
    ok(text:find("title: Kept", 1, true) and text:find("status: parked", 1, true), "both: " .. text)
  end

  -- 2. Two backlogs in conflict: solving `x[ab]` stages it alone, not `xa` with its conflict markers as well ---------
  do
    local root, other, bare = setup_remote()
    local first, second = "x[ab]/Backlog/README.md", "xa/Backlog/README.md"
    local function both(dir, text, msg)
      H.write(dir .. "/" .. first, text .. " first\n")
      H.write(dir .. "/" .. second, text .. " second\n")
      git(dir, { "add", "-A" })
      git(dir, { "commit", "-q", "-m", msg })
    end
    both(root, "old", "add")
    git(root, { "push", "-q", "origin", "main" })
    git(other, { "pull", "-q" })
    both(other, "theirs", "edit")
    git(other, { "push", "-q", "origin", "main" })
    both(root, "mine", "edit as well")
    local code, said = run(root, { "push", "--no-sync" })
    eq(code, 0, "pushed: " .. said)
    eq(git(bare, { "show", "main:" .. first }), "theirs first\nmine first", "the first: " .. said)
    eq(
      git(bare, { "show", "main:" .. second }),
      "theirs second\nmine second",
      "the second: " .. said
    )
  end

  -- 3. The hooks of the vault ask git with patterns of their own: the push hands them no switch that turns these off -
  do
    local root = setup_remote()
    local hooks, seen = root .. "-hooks", root .. "-seen"
    H.write(
      hooks .. "/pre-push",
      ('#!/bin/sh\necho "ran:$GIT_LITERAL_PATHSPECS" > "%s"\n'):format(seen)
    )
    vim.uv.fs_chmod(hooks .. "/pre-push", 493)
    git(root, { "config", "core.hooksPath", hooks })
    H.write(root .. "/lib.nvim/ROADMAP/tasks/hook.md", doc({ "title: Hook", "status: open" }))
    git(root, { "add", "." })
    git(root, { "commit", "-q", "-m", "hook" })
    local code, said = run(root, { "push", "--no-sync" })
    eq(code, 0, "pushed: " .. said)
    eq(vim.fn.readfile(seen), { "ran:" }, "the hook sees git's defaults")
  end
end
