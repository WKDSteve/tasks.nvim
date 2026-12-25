-- TESTS/tasks_linked_buffers_spec.lua -- the vault behind a symbolic link: Neovim names a buffer by the resolved folder,
-- the engine hands out paths as `$TASKS_VAULT` / `setup()` spell the vault. What looks for "the buffer of this file"
-- must find it all the same (move a window along, reload, insert a link, the id of the current buffer, the preview).
-- @scans-data: it lists its fixture vault in the temp folder only

---@diagnostic disable: need-check-nil, duplicate-set-field
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line; specs replace
-- module functions with test doubles on purpose.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local cmd = require("tasks_nvim.ui.cmd")
  local fsio = require("tasks_nvim.fsio")
  local learn = require("tasks_nvim.ui.learn")
  local mutate = require("tasks_nvim.mutate")
  local preview = require("tasks_nvim.ui.preview")
  local vault = require("tasks_nvim.vault")

  local real = F.vault(H)
  local link = H.tmpdir() .. "/linked"
  if not vim.uv.fs_symlink(real, link, { dir = true, junction = true }) then
    print("n/a  no symbolic link or junction can be made here")
    return
  end
  vault.set_root(link)
  -- where a buffer opened through the link says it is: Windows keeps the name of the link
  local named = vim.fn.has("win32") == 1 and link or real

  local told = {}
  local orig_notify = vim.notify
  vim.notify = function(msg)
    told[#told + 1] = tostring(msg)
  end
  local function said()
    return table.concat(told, "\n")
  end
  local function edit(path)
    vim.cmd("silent edit " .. vim.fn.fnameescape(path))
    return vim.api.nvim_get_current_buf()
  end
  local function shown()
    return fsio.norm(vim.api.nvim_buf_get_name(0))
  end
  local function new(title)
    return assert(mutate.new("lib.nvim", { root = link, today = F.TODAY, title = title }))
  end

  -- every part is looked at, so that one broken place does not hide the next
  local broken = {}
  local function part(name, fn)
    told = {}
    local fine, why = pcall(fn)
    if not fine then
      broken[#broken + 1] = name .. ": " .. tostring(why)
    end
    vim.cmd("silent! %bwipeout!")
  end

  part("the premise", function()
    local t = new("Premise")
    edit(t.path)
    ok(t.path:find(link, 1, true) == 1, "the engine spells the vault as it was given")
    ok(shown():find(named, 1, true) == 1, "the name of the buffer: " .. shown())
  end)

  part("retarget_buffers", function()
    local t = new("Moves along")
    local old = edit(t.path)
    local res = assert(mutate.folderize(t.id, { root = link, today = F.TODAY }))
    cmd.retarget_buffers(t.path, res.path)
    eq(shown(), named .. fsio.norm(res.path):sub(#link + 1), "the window shows the moved file")
    ok(not vim.api.nvim_buf_is_loaded(old), "the buffer of the old path is gone")
  end)

  part("retarget_buffers, the folder is gone too", function()
    local dir = "/lib.nvim/ROADMAP/tasks/whole-folder"
    H.write(real .. dir .. "/whole-folder.md", "x")
    edit(link .. dir .. "/whole-folder.md")
    H.write(real .. "/lib.nvim/Backlog/TASKS/whole-folder.md", "x")
    vim.fn.delete(real .. dir, "rf")
    cmd.retarget_buffers(
      link .. dir .. "/whole-folder.md",
      link .. "/lib.nvim/Backlog/TASKS/whole-folder.md"
    )
    eq(shown(), named .. "/lib.nvim/Backlog/TASKS/whole-folder.md")
  end)

  part("refresh_buffers", function()
    local t = new("Reloaded")
    local buf = edit(t.path)
    H.write(t.path, "changed on disk, and longer than it was before: " .. ("x"):rep(400) .. "\n")
    cmd.refresh_buffers(t.path)
    has(vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1], "changed on disk")
  end)

  part("the task of the current buffer", function()
    local t = new("Current task")
    edit(t.path)
    cmd.task_touches({ args = {}, flags = {}, rest = {}, kv = {} })
    has(said(), t.id .. ": there is no open plan")
  end)

  part("the task of a file beside a folder task", function()
    local t = new("Folder task")
    assert(mutate.folderize(t.id, { root = link, today = F.TODAY }))
    H.write(link .. "/lib.nvim/ROADMAP/tasks/folder-task/notes.md", "# Notes\n")
    edit(link .. "/lib.nvim/ROADMAP/tasks/folder-task/notes.md")
    cmd.task_touches({ args = {}, flags = {}, rest = {}, kv = {} })
    has(said(), t.id .. ": there is no open plan")
  end)

  part("the plan of the current buffer", function()
    local path = link .. "/lib.nvim/ROADMAP/plans/big.md"
    H.write(path, "---\ntitle: Big\nstatus: doing\n---\n\nA plan.\n")
    edit(path)
    local handed
    cmd.task_agent({ args = {}, kv = { kind = "split-plan" }, flags = {}, rest = {} }, {
      state = { on = true, setting = "auto" },
      ai_desktop = { installed = true, running = true },
      record = { port = 1, pid = 1, instance = "i" },
      confirm = function(_, _, cb)
        cb(true)
      end,
      hand_over = function(payload)
        handed = payload
      end,
    })
    eq(handed and handed.kind, "split-plan", "the buffer names the plan: " .. said())
  end)

  part("the link of an attachment goes to the cursor", function()
    local t = new("Takes a file")
    assert(mutate.folderize(t.id, { root = link, today = F.TODAY }))
    local file = H.tmpdir() .. "/shot.png"
    H.write(file, "png")
    local folder = link .. "/lib.nvim/ROADMAP/tasks/takes-a-file/takes-a-file.md"
    local buf = edit(folder)
    vim.api.nvim_win_set_cursor(0, { vim.api.nvim_buf_line_count(buf), 0 })
    -- the other way out is the `+` register: a stand-in, never the clipboard of the machine
    local setreg, copied = vim.fn.setreg, nil
    vim.fn.setreg = function(_, text)
      copied = text
    end
    local fine, why = pcall(cmd.task_attach, {
      rest = {},
      args = { id = t.id, file = file },
      kv = { from = "", name = "", dir = "", kind = "" },
    })
    vim.fn.setreg = setreg
    ok(fine, tostring(why))
    eq(copied, nil, "nothing goes to the clipboard")
    has(said(), "link inserted at the cursor")
    has(table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n"), "shot.png")
  end)

  part("a promoted point reloads its path", function()
    local path = link .. "/lib.nvim/ROADMAP/paths/lua.md"
    H.write(
      path,
      "---\ntitle: Lua\nstatus: doing\n---\n\n## Lernpunkte\n\n- [ ] Tables {#tables}\n"
    )
    local buf = edit(path)
    ok(learn.promote_ref("lib.nvim/lua", "tables", { open = false }), said())
    has(
      table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n"),
      "lib.nvim/tables",
      "the buffer shows the new arrow"
    )
  end)

  part("the preview file goes with its buffer", function()
    local dir, dir_link = H.tmpdir(), H.tmpdir() .. "/tmp-link"
    assert(vim.uv.fs_symlink(dir, dir_link, { dir = true, junction = true }))
    preview.temp_root = function()
      return dir_link
    end
    preview.probe = function()
      return true
    end
    preview.opener = function(path)
      edit(path)
      return true
    end
    local fine, why, path = preview.open_text("# x\n", "linked")
    preview.temp_root, preview.probe, preview.opener = nil, nil, nil
    ok(fine, tostring(why))
    ok(vim.uv.fs_stat(path), "it is there while it is shown")
    vim.cmd("silent bwipeout!")
    vim.wait(1000, function()
      return vim.uv.fs_stat(path) == nil
    end, 5)
    eq(vim.uv.fs_stat(path), nil, "and deleted with the buffer")
  end)

  part("another file of the same name is not taken for it", function()
    local a = link .. "/lib.nvim/ROADMAP/tasks/twin.md"
    local b = link .. "/cascade.nvim/ROADMAP/tasks/twin.md"
    H.write(a, "a")
    H.write(b, "b")
    edit(b)
    cmd.retarget_buffers(a, link .. "/lib.nvim/ROADMAP/tasks/else.md")
    eq(shown(), named .. "/cascade.nvim/ROADMAP/tasks/twin.md", "the window stays")
    -- a link to a file is a file of its own: only the folder is resolved, never the entry
    local entry = link .. "/lib.nvim/ROADMAP/tasks/alias.md"
    if vim.uv.fs_symlink(a, entry) then
      ok(not fsio.same_file(entry, a), "a linked entry is not what it points at")
    end
  end)

  vim.notify = orig_notify
  vault.set_root(nil)
  eq(table.concat(broken, "\n"), "", "every place finds the buffer behind the link")
end
