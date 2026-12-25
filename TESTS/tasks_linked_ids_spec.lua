-- TESTS/tasks_linked_ids_spec.lua -- the vault behind a symbolic link: the task and the area a path stands for, when the
-- path has its links resolved (a buffer's name, the working directory, a node of a tree) and the vault has not.
-- @scans-data: it lists its fixture vault in the temp folder only

---@diagnostic disable: need-check-nil
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq = H.eq
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local fsio = require("tasks_nvim.fsio")
  local ops = require("tasks_nvim.vault_ops")
  local tree = require("tasks_nvim.integrations.tree")
  local vault = require("tasks_nvim.vault")
  local watch = require("tasks_nvim.ui.steps_watch")

  local real = F.vault(H)
  local link = H.tmpdir() .. "/linked"
  if not vim.uv.fs_symlink(real, link, { dir = true, junction = true }) then
    print("n/a  no symbolic link or junction can be made here")
    return
  end
  local TASK = "/lib.nvim/ROADMAP/tasks/alpha.md"
  F.task(H, real, "lib.nvim", "alpha", F.meta("Alpha", "open"))
  local cwd = vim.fn.getcwd()

  local fine, why = pcall(function()
    vault.set_root(link)

    -- ── the question about the last step: the task of a buffer ─────────────────
    vim.cmd("silent edit " .. vim.fn.fnameescape(link .. TASK))
    local buf = vim.api.nvim_get_current_buf()
    if vim.fn.has("win32") == 0 then -- Windows keeps the name of the link
      eq(fsio.norm(vim.api.nvim_buf_get_name(buf)), real .. TASK, "Neovim resolves the folder")
    end
    eq(watch.task_id(buf), "lib.nvim/alpha", "steps_watch: the task of the buffer")

    -- ── a node of a tree ───────────────────────────────────────────────────────
    eq(tree.task_id({ path = real .. TASK }), "lib.nvim/alpha", "tree: the resolved spelling")
    eq(tree.task_id({ path = link .. TASK }), "lib.nvim/alpha", "tree: the spelling of the vault")
    eq(tree.task_id({ path = real .. "/lib.nvim/ROADMAP/tasks/alpha/x.md" }), nil, "no task file")

    -- ── the area ───────────────────────────────────────────────────────────────
    eq(ops.area_of_buffer(link), "lib.nvim", "the area of the current buffer")
    eq(ops.area_of_path(link, link .. TASK), "lib.nvim")
    eq(ops.area_of_path(link, real .. "/not-an-area/x.md"), nil)
    eq(ops.area_of_path(link, real), nil, "the vault itself is no area")
    vim.cmd("silent enew")
    vim.cmd.cd(vim.fn.fnameescape(link .. "/cascade.nvim/ROADMAP"))
    eq(ops.area_of_buffer(link), "cascade.nvim", "without a file: the working directory")
    vim.cmd.cd(vim.fn.fnameescape(cwd))

    -- ── the other way round: the vault as it is, the path over a link ──────────
    vault.set_root(real)
    eq(tree.task_id({ path = link .. TASK }), "lib.nvim/alpha", "tree: the path over a link")
    eq(ops.area_of_path(real, link .. TASK), "lib.nvim", "area: the path over a link")
    -- a folder elsewhere that is a link into an area belongs to that area (what is private there stays private)
    local side = H.tmpdir() .. "/side"
    assert(vim.uv.fs_symlink(real .. "/cascade.nvim", side, { dir = true, junction = true }))
    eq(ops.area_of_path(real, side .. "/ROADMAP/x.md"), "cascade.nvim")

    -- ── what is not of the vault stays outside ─────────────────────────────────
    local other = F.vault(H)
    F.task(H, other, "lib.nvim", "alpha", F.meta("Alpha", "open"))
    vim.cmd("silent edit " .. vim.fn.fnameescape(other .. TASK))
    vault.set_root(link)
    eq(watch.task_id(vim.api.nvim_get_current_buf()), nil, "a task of another vault")
    eq(tree.task_id({ path = other .. TASK }), nil, "tree: a task of another vault")
    eq(ops.area_of_path(link, other .. TASK), nil, "area: a file of another vault")

    -- ── the relative path itself ───────────────────────────────────────────────
    eq(fsio.rel_below(link, real .. "/a/gone/x.md"), "a/gone/x.md", "a folder that is not there")
    eq(fsio.rel_below(link, real), nil, "the root has no path below itself")
    eq(fsio.rel_below("/", "/a/b"), "a/b", "below the root of the file system")
    -- the entry is not followed: a link in the vault stays an entry of the vault
    if vim.uv.fs_symlink(other .. TASK, real .. "/lib.nvim/away.md") then
      eq(fsio.rel_below(link, real .. "/lib.nvim/away.md"), "lib.nvim/away.md", "a linked entry")
    end
  end)
  pcall(vim.cmd.cd, vim.fn.fnameescape(cwd))
  vault.set_root(nil)
  vim.cmd("silent! %bwipeout!")
  if not fine then
    error(why, 0)
  end
end
