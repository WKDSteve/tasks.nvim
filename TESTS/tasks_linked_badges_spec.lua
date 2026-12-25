-- TESTS/tasks_linked_badges_spec.lua -- the counts in a tree view, the vault behind a symbolic link: a tree opened in
-- the folder has its links resolved, one opened by the typed path has not. Both show the counts.
-- @scans-data: it lists its fixture vault in the temp folder only

---@diagnostic disable: need-check-nil, duplicate-set-field
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line; specs replace
-- module functions with test doubles on purpose.

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local registry = require("lib.nvim.tree.registry")
  local counts = require("tasks_nvim.integrations.tree_counts")
  local index = require("tasks_nvim.index")
  local tree = require("tasks_nvim.integrations.tree")
  local vault = require("tasks_nvim.vault")

  local real, second = F.vault(H), F.vault(H)
  local link = H.tmpdir() .. "/linked"
  local as_link = { dir = true, junction = true }
  if not vim.uv.fs_symlink(real, link, as_link) then
    print("n/a  no symbolic link or junction can be made here")
    return
  end
  for _, root in ipairs({ real, second }) do
    F.task(H, root, "lib.nvim", "alpha", F.meta("Alpha", "open"))
    eq(select(2, index.write_all({ root = root })), {})
  end

  local cwd, start_watch, realpath = vim.fn.getcwd(), counts.start_watch, vim.uv.fs_realpath
  local unsubscribe
  local fine, why = pcall(function()
    counts.start_watch = function()
      return { stop = function() end }
    end
    vault.set_root(link)
    ok(tree.register(), "registered")
    local decorator = registry.get("decorator", tree.DECORATOR)
    local emitted = {}
    unsubscribe = decorator.subscribe(function(keys)
      emitted[#emitted + 1] = keys or "all"
    end)
    ok(
      vim.wait(1000, function()
        return #emitted > 0
      end, 5),
      "the first read"
    )

    -- the folder as a tree gets it: the working directory after a `:cd` over the link
    vim.cmd.cd(vim.fn.fnameescape(link))
    local opened = counts.norm(real)
    if vim.fn.has("win32") == 0 then -- Windows keeps the name of the link
      eq(counts.norm(vim.fn.getcwd()), opened, "Neovim resolves the working directory")
    end

    local function badges(root)
      return vim.tbl_map(function(sub)
        local badge = decorator.get(counts.norm(root) .. "/lib.nvim" .. sub)
        return badge and badge.text or "none"
      end, { "", "/ROADMAP", "/ROADMAP/tasks" })
    end
    eq(badges(link), { "1", "1", "1" }, "a tree in the typed spelling")
    eq(badges(opened), { "1", "1", "1" }, "a tree in the resolved spelling")

    -- a change reaches both, and the link is resolved with the read of the vault, not per node or per area
    local asked = 0
    vim.uv.fs_realpath = function(...)
      asked = asked + 1
      return realpath(...)
    end
    emitted = {}
    H.write(
      real .. "/lib.nvim/ROADMAP/TASKS.md",
      index.GENERATED_MARK .. "\n# lib.nvim — offene Tasks (7)\n"
    )
    ok(counts.refresh_area("lib.nvim"), "the count is another")
    eq(badges(link), { "7", "7", "7" }, "typed, after a change")
    eq(badges(opened), { "7", "7", "7" }, "resolved, after a change")
    vim.uv.fs_realpath = realpath
    eq(asked, 0, "no node and no area resolves the link again")
    eq(#emitted, 1)
    for _, root in ipairs({ link, opened }) do
      ok(
        vim.tbl_contains(emitted[1], counts.norm(root) .. "/lib.nvim/ROADMAP/tasks"),
        "the tree is told the key it draws: " .. root
      )
    end

    -- the last task goes: no badge stays behind in either spelling
    H.write(
      real .. "/lib.nvim/ROADMAP/TASKS.md",
      index.GENERATED_MARK .. "\n# lib.nvim — offene Tasks (0)\n"
    )
    counts.refresh_area("lib.nvim")
    eq(decorator.all(), {}, "no badge is left")

    -- the link points elsewhere now, with the same counts: the next read follows it
    H.write(
      real .. "/lib.nvim/ROADMAP/TASKS.md",
      index.GENERATED_MARK .. "\n# lib.nvim — offene Tasks (1)\n"
    )
    counts.refresh()
    vim.cmd.cd(vim.fn.fnameescape(cwd))
    if vim.uv.fs_unlink(link) and vim.uv.fs_symlink(second, link, as_link) then
      ok(counts.refresh(), "another folder is a change")
      eq(badges(second), { "1", "1", "1" }, "the new folder")
      eq(badges(real), { "none", "none", "none" }, "not the old one")
    end

    -- a vault that is no link keeps one spelling
    vault.set_root(second)
    counts.refresh()
    eq(vim.tbl_count(decorator.all()), 3, "three paths for the area")

    -- a tree opened through a link of its own (Windows keeps it in the working directory): the vault has no such name
    local own = H.tmpdir() .. "/own"
    assert(vim.uv.fs_symlink(second, own, as_link))
    vim.uv.fs_realpath = function(...)
      asked = asked + 1
      return realpath(...)
    end
    asked = 0
    eq(badges(own), { "1", "1", "1" }, "a tree through a link nobody gave")
    eq(asked, 1, "the folder is looked up once, not per node")
    eq(badges(real), { "none", "none", "none" }, "another folder with an area of that name")
    eq(badges(real), { "none", "none", "none" }, "... asked again")
    eq(asked, 2, "it is looked up once, too")
    eq(decorator.get("//tasks-spec.invalid/share/lib.nvim"), nil, "a share has none")
    eq(decorator.get(counts.norm(real) .. "/src"), nil, "nor has a folder no area is named after")
    eq(asked, 2, "neither is looked at")
    emitted = {}
    H.write(
      second .. "/lib.nvim/ROADMAP/TASKS.md",
      index.GENERATED_MARK .. "\n# lib.nvim — offene Tasks (4)\n"
    )
    ok(counts.refresh_area("lib.nvim"), "another count")
    eq(badges(own), { "4", "4", "4" }, "a change reaches that tree")
    ok(
      vim.tbl_contains(emitted[1], counts.norm(own) .. "/lib.nvim/ROADMAP"),
      "... and it is told the key it draws"
    )
    eq(asked, 2, "without another look")
    vim.uv.fs_realpath = realpath
    vim.uv.fs_unlink(own)
  end)
  vim.uv.fs_realpath = realpath
  pcall(vim.cmd.cd, vim.fn.fnameescape(cwd))
  if unsubscribe then
    unsubscribe()
  end
  tree.unregister()
  counts.start_watch = start_watch
  vault.set_root(nil)
  counts.refresh(true)
  if not fine then
    error(why, 0)
  end
end
