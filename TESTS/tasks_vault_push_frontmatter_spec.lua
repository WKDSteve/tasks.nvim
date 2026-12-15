-- TESTS/tasks_vault_push_frontmatter_spec.lua -- `tasks push`: a conflict that lies only in the frontmatter of a task file (both sides set `updated`, one adds fields) is solved field by field; two different values of another field stay a conflict that names the field.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local vault_push = require("tasks_nvim.vault_push")
  local R =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/vault_remote_fixture.lua")(H)
  local git, run, setup_remote, remote_indexes_fresh =
    R.git, R.run, R.setup_remote, R.remote_indexes_fresh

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

  -- 1. merge_task on its own ------------------------------------------------------------------------------------------
  do
    local base = doc({ "title: T", "status: open", "updated: 2026-12-13", "refs:", "  - a" })
    local ours = doc({
      "title: T",
      "status: open",
      "updated: 2026-12-15",
      "category: [ux]",
      "refs:",
      "  - a",
      "  - b",
    })
    local theirs = doc(
      { "title: T", "status: done", "updated: 2026-12-14", "refs:", "  - a" },
      BODY .. "Done.\n"
    )
    local merged, both = vault_push.merge_task(base, ours, theirs)
    eq(both, {}, "nothing changed twice")
    eq(
      merged,
      doc({
        "title: T",
        "status: done",
        "updated: 2026-12-15",
        "category: [ux]",
        "refs:",
        "  - a",
        "  - b",
      }, BODY .. "Done.\n"),
      "each side's change, the later updated, the body of the side that changed it"
    )
    local _, both2 = vault_push.merge_task(
      base,
      doc({ "title: T", "status: parked", "updated: 2026-12-13", "refs:", "  - a" }, BODY .. "x\n"),
      doc({ "title: T", "status: done", "updated: 2026-12-13", "refs:", "  - a" }, BODY .. "y\n")
    )
    eq(both2, { "status", "body" }, "a field and the body both changed: named")
    eq(
      select(2, vault_push.merge_task("no frontmatter\n", ours, theirs)),
      {},
      "a file without frontmatter is no task file"
    )
  end

  -- 2. done moves the task while the remote edits it: pushed, both changes kept ---------------------------------------
  do
    local root, other, bare = setup_remote()
    local keep = "lib.nvim/ROADMAP/tasks/keep.md"
    local seed = doc({ "title: Keep", "status: open", "updated: 2026-12-14" })
    H.write(root .. "/" .. keep, seed)
    git(root, { "commit", "-q", "-am", "seed keep" })
    eq(select(2, git(root, { "push", "-q", "origin", "main" })), 0, "seed pushed")
    git(other, { "fetch", "-q", "origin" })
    git(other, { "reset", "-q", "--hard", "origin/main" })

    -- the other session (an audit) sets updated and adds fields
    H.write(
      other .. "/" .. keep,
      doc({ "title: Keep", "status: open", "updated: 2026-12-15", "category: [ux]", "actor: cdx" })
    )
    git(other, { "commit", "-q", "-am", "audit keep" })
    eq(select(2, git(other, { "push", "-q", "origin", "main" })), 0, "the audit is on the remote")

    -- this session finishes it: the file moves to the Backlog with status done and a new updated
    local done = "lib.nvim/Backlog/TASKS/2026-12-15_keep.md"
    vim.fn.mkdir(root .. "/lib.nvim/Backlog/TASKS", "p")
    eq(select(2, git(root, { "mv", keep, done })), 0, "git mv into the Backlog")
    H.write(
      root .. "/" .. done,
      doc({ "title: Keep", "status: done", "updated: 2026-12-15", "done: 2026-12-15" })
    )
    git(root, { "add", "--", done })
    git(root, { "commit", "-q", "-m", "done keep" })

    -- positive control: a plain pick of it conflicts
    local probe = H.tmpdir() .. "/probe"
    git(root, { "fetch", "-q" })
    git(root, { "worktree", "add", "-q", "--detach", probe, "origin/main" })
    local _, pick_code = git(probe, { "cherry-pick", (git(root, { "rev-parse", "HEAD" })) })
    ok(pick_code ~= 0, "without the merge the pick conflicts")
    eq(git(probe, { "diff", "--name-only", "--diff-filter=U" }), done, "in the moved task file")
    git(probe, { "cherry-pick", "--abort" })
    git(root, { "worktree", "remove", "--force", probe })

    local code, said = run(root, { "push", "--no-sync" })
    eq(code, 0, "pushed: " .. said)
    local check = remote_indexes_fresh(bare, "frontmatter")
    local text = H.read(check .. "/" .. done)
    ok(text, "the task is in the Backlog on the remote")
    ok(text:find("status: done", 1, true), "with this side's status: " .. text)
    ok(text:find("done: 2026-12-15", 1, true), "and its new field")
    ok(text:find("category: [ux]", 1, true), "and the other side's fields: " .. text)
    ok(text:find("actor: cdx", 1, true), "both of them")
    eq(select(2, text:gsub("updated:", "")), 1, "one updated line")
    ok(not text:find("<<<<<<<", 1, true), "no conflict marker")
    ok(not vim.uv.fs_stat(check .. "/" .. keep), "the open file is gone")
  end
end
