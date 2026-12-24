-- TESTS/tasks_vault_cmd_spec.lua -- `:TasksVault`: the paths and writes of tasks_nvim.vault_ops, the handlers of
-- @scans-data (what it lists is a fixture vault in a temp folder; a changed helper of TESTS/ selects it anyway)
-- tasks_nvim.ui.vault_cmd (clipboard, paste, link, open, find, grep, new, create, the one "no vault" notice) and the
-- registration with its completion.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has

  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local vault = require("tasks_nvim.vault")
  local ops = require("tasks_nvim.vault_ops")
  local cmd = require("tasks_nvim.ui.vault_cmd")
  local routes = require("tasks_nvim.ui.vault_routes")

  local root = F.vault(H)
  vault.set_root(root)
  local env_was = vim.env.TASKS_VAULT
  vim.env.TASKS_VAULT = nil

  -- ── paths ───────────────────────────────────────────────────────────────────
  eq(ops.part_dir(root, "lib.nvim"), root .. "/lib.nvim/Backlog", "the default part is the Backlog")
  eq(ops.part_dir(root, "lib.nvim", "features"), root .. "/lib.nvim/Backlog/FEATURES")
  eq(ops.part_dir(root, "lib.nvim", "tasks"), root .. "/lib.nvim/Backlog/TASKS")
  eq(ops.part_dir(root, "lib.nvim", "roadmap"), root .. "/lib.nvim/ROADMAP")
  eq(ops.part_dir(root, "lib.nvim", "all"), root .. "/lib.nvim")
  local dir, err = ops.part_dir(root, "lib.nvim", "nope")
  ok(dir == nil and err:find("unknown part", 1, true), "an unknown part is an error")

  eq(
    ops.part_entry(root, "lib.nvim", "backlog"),
    root .. "/lib.nvim/Backlog/README.md",
    "the index of the Backlog is its README"
  )
  eq(ops.part_entry(root, "lib.nvim", "all"), nil, "a part without an index file has none")
  eq(
    ops.part_entry(root, "lib.nvim", "features"),
    nil,
    "features is a folder: the README lists both buckets, it is not the index of one"
  )
  eq(ops.part_entry(root, "lib.nvim", "tasks"), nil, "tasks is a folder too")
  eq(ops.part_entry(root, "lib.nvim", "roadmap"), nil, "no ROADMAP.md and no TASKS.md: none")
  H.write(root .. "/lib.nvim/ROADMAP/TASKS.md", "# tasks\n")
  eq(ops.part_entry(root, "lib.nvim", "roadmap"), root .. "/lib.nvim/ROADMAP/TASKS.md")
  H.write(root .. "/lib.nvim/ROADMAP/ROADMAP.md", "# roadmap\n")
  eq(
    ops.part_entry(root, "lib.nvim", "roadmap"),
    root .. "/lib.nvim/ROADMAP/ROADMAP.md",
    "ROADMAP.md wins over the generated index"
  )

  -- ── which area ──────────────────────────────────────────────────────────────
  local names = vault.area_names(root)
  eq(ops.match_area(names, "lib.nvim"), "lib.nvim", "exact")
  eq(ops.match_area(names, "lib"), "lib.nvim", "lib for lib.nvim")
  eq(ops.match_area(names, "CASCADE"), "cascade.nvim", "any case")
  eq(ops.match_area(names, "nvim"), "nvim-config", "a unique prefix is enough")
  local none, many = ops.match_area({ "lib.nvim", "libx.nvim" }, "li")
  ok(none == nil and #many == 2, "an ambiguous prefix is reported with its candidates")
  eq(ops.match_area(names, "zzz"), nil)
  eq(
    ops.area_of_path(root, root .. "/lib.nvim/ROADMAP/tasks/x.md"),
    "lib.nvim",
    "a file inside an area of the vault"
  )
  eq(ops.area_of_path(root, root .. "/not-an-area/x.md"), nil)
  eq(ops.area_of_path(root, ""), nil)

  -- ── relative paths and links ────────────────────────────────────────────────
  eq(ops.relative_to(root .. "/a/b/c.md", root .. "/a/x/y.md"), "../x/y.md")
  eq(ops.relative_to(root .. "/a/c.md", root .. "/a/dir"), "dir")
  -- a folder reached through a link is the same folder (macOS: /var is /private/var): the link stays relative
  do
    local real_dir = H.tmpdir() .. "/real-vault"
    vim.fn.mkdir(real_dir .. "/lib.nvim/Backlog", "p")
    local linked = H.tmpdir() .. "/linked-vault"
    local made = vim.uv.fs_symlink(real_dir, linked, { dir = true, junction = true })
    if made then
      eq(
        ops.relative_to(linked .. "/notes.md", real_dir .. "/lib.nvim/Backlog"),
        "lib.nvim/Backlog",
        "the file through the link, the target resolved"
      )
      eq(
        ops.relative_to(real_dir .. "/notes.md", linked .. "/lib.nvim/Backlog"),
        "lib.nvim/Backlog",
        "the other way round"
      )
    end
  end
  eq(ops.markdown_link("lib backlog", "../x.md"), "[lib backlog](../x.md)")
  eq(
    ops.markdown_link("t", "my dir/x.md"),
    "[t](<my dir/x.md>)",
    "a target with a space is wrapped"
  )

  -- ── a note ──────────────────────────────────────────────────────────────────
  local note, nerr =
    ops.new_note(root, "lib.nvim", "feature", "Backlog Command", { date = "2026-10-14" })
  ok(note, "note created: " .. tostring(nerr))
  eq(note.file, "2026-10-14_backlog-command.md")
  eq(note.bucket, "FEATURES")
  ok(H.exists(note.path), "the note exists")
  has(H.read(note.path), "# Backlog Command", "with its title")
  local readme = H.read(root .. "/lib.nvim/Backlog/README.md")
  has(readme, "(./FEATURES/2026-10-14_backlog-command.md)", "its row is in the README")
  has(readme, "## FEATURES (1)", "and the count follows")
  local again, aerr =
    ops.new_note(root, "lib.nvim", "feature", "Backlog Command", { date = "2026-10-14" })
  ok(again == nil and aerr:find("exists already", 1, true), "an existing note is never overwritten")
  local bad = ops.new_note(root, "lib.nvim", "idea", "x")
  eq(bad, nil, "an unknown kind is refused")
  local blank = ops.new_note(root, "lib.nvim", "task", "   ")
  eq(blank, nil, "a blank title is refused")
  local t = assert(ops.new_note(root, "cascade.nvim", "task", "Sweep", { date = "2026-10-14" }))
  eq(t.bucket, "TASKS")

  -- ── a vault ─────────────────────────────────────────────────────────────────
  local newdir = H.tmpdir() .. "/fresh/vault"
  local made, merr = ops.create_vault(newdir, { "alpha.nvim", "beta" })
  ok(made, "vault created: " .. tostring(merr))
  eq(made.existed, false)
  ok(H.exists(newdir .. "/alpha.nvim/Backlog/FEATURES"), "areas get their Backlog")
  ok(H.exists(newdir .. "/alpha.nvim/ROADMAP/tasks"), "and their task folder")
  ok(H.exists(newdir .. "/README.md"), "the vault has a README")
  ok(H.exists(newdir .. "/tasks-vault.json"), "and the marker file")
  eq(made.created[2], "tasks-vault.json", "which is named in what was made")
  -- a marker file that is there stays byte for byte (a person edits it), also a refused one
  local own = H.tmpdir() .. "/own/vault"
  vim.fn.mkdir(own, "p")
  H.write(own .. "/tasks-vault.json", '{"anything": true}')
  local kept = assert(ops.create_vault(own, { "alpha.nvim" }))
  ok(not vim.tbl_contains(kept.created, "tasks-vault.json"), "an existing marker is not made again")
  eq(H.read(own .. "/tasks-vault.json"), '{"anything": true}')
  eq(vault.area_names(newdir), { "alpha.nvim", "beta" }, "the areas are the areas of the vault")
  local second = assert(ops.create_vault(newdir, { "alpha.nvim" }))
  eq(second.existed, true)
  eq(second.created, {}, "creating again changes nothing")
  eq((ops.create_vault(newdir, { "../x" })), nil, "an invalid area is refused")
  eq((ops.create_vault(newdir, { "TOOLS" })), nil, "a reserved folder is no area")
  local dev_root, dev_err = ops.check_vault_target(newdir, { "NUL" })
  ok(
    dev_root == nil and dev_err:find("invalid area name", 1, true),
    "a Windows device name is refused before anything is made (it stores nothing there)"
  )
  eq((ops.create_vault("", {})), nil)
  -- a folder that cannot be made is told, not reported as a vault with the area missing
  local blocked = H.tmpdir() .. "/blocked/vault"
  assert(ops.create_vault(blocked, {}))
  local blocker = assert(io.open(blocked .. "/blocker.nvim", "w"))
  blocker:write("a file where the area folder should go")
  blocker:close()
  local blocked_res, blocked_err = ops.create_vault(blocked, { "blocker.nvim" })
  eq(blocked_res, nil, "an area whose folder cannot be made fails the create")
  has(blocked_err, "cannot create", "and says why")
  -- what was made before the area that failed is told, it stays on disk
  local partial = H.tmpdir() .. "/partial/vault"
  assert(ops.create_vault(partial, {}))
  local stopper = assert(io.open(partial .. "/blocker.nvim", "w"))
  stopper:write("a file where the area folder should go")
  stopper:close()
  local partial_res, partial_err = ops.create_vault(partial, { "good.nvim", "blocker.nvim" })
  eq(partial_res, nil)
  has(partial_err, "already made", "the folders made before the failure are named")
  has(partial_err, "good.nvim", "with their area")
  ok(H.exists(partial .. "/good.nvim/Backlog"), "and they are there")

  -- ── the handlers ────────────────────────────────────────────────────────────
  local orig = { notify = vim.notify, select = vim.ui.select, input = vim.ui.input }
  local notes = {}
  vim.notify = function(msg, level)
    notes[#notes + 1] = { msg = msg, level = level }
  end
  local copied
  cmd.copy = function(text)
    copied = text
    return true
  end
  ---@param f fun()
  local function quiet(f)
    notes, copied = {}, nil
    f()
  end
  ---@param args? table
  ---@param flags? table
  ---@param rest? string[]
  local function ctx(args, flags, rest)
    return { args = args or {}, flags = flags or {}, kv = {}, rest = rest or {} }
  end

  quiet(function()
    cmd.clipboard(ctx({ target = "lib" }))
  end)
  eq(copied, root .. "/lib.nvim/Backlog", "clipboard: the folder, absolute")

  quiet(function()
    cmd.clipboard(ctx({ target = "lib", part = "all" }, { file = true }))
  end)
  eq(copied, nil, "--file with no index file for a part says so")
  has(notes[1].msg, "no index file", "and does not copy")

  quiet(function()
    cmd.clipboard(ctx({ target = "lib" }, { file = true }))
  end)
  eq(copied, root .. "/lib.nvim/Backlog/README.md", "--file: the index file")

  quiet(function()
    cmd.clipboard(ctx({ target = "lib", part = "features" }, { file = true }))
  end)
  eq(copied, nil, "--file for features: a folder has no index file")

  -- a word that is a part AND the name of an area (`all` / `ALL`) means the area
  quiet(function()
    cmd.clipboard(ctx({ target = "all" }))
  end)
  eq(copied, root .. "/ALL/Backlog", "all names the area ALL, not the part")
  quiet(function()
    cmd.clipboard(ctx({ target = "ALL", part = "all" }))
  end)
  eq(copied, root .. "/ALL", "and the part is still there as the second word")

  -- `tasks` is a part although an area such as tasks-extra starts with it: no prefix match for part words
  local with_tasks_area = root .. "/tasks-extra"
  vim.fn.mkdir(with_tasks_area .. "/Backlog/TASKS", "p")
  local picked_from
  cmd.select = function(items, _, cb)
    picked_from = items
    cb(nil)
  end
  quiet(function()
    cmd.clipboard(ctx({ target = "tasks" }))
  end)
  eq(copied, nil, "a part word alone is no prefix of an area: no area is taken from it")
  ok(picked_from ~= nil, "the buffer has no area either, so the picker is asked")
  cmd.select = nil
  vim.fn.delete(with_tasks_area, "rf")

  -- open: a folder part opens the folder, an index part its file
  local explorer_dir
  local explorer_was = require("tasks_nvim.ui.cmd").open_explorer
  require("tasks_nvim.ui.cmd").open_explorer = function(d)
    explorer_dir = d
  end
  quiet(function()
    cmd.open(ctx({ target = "lib", part = "features" }))
  end)
  eq(
    explorer_dir,
    root .. "/lib.nvim/Backlog/FEATURES",
    "open features: the folder, not the README"
  )
  require("tasks_nvim.ui.cmd").open_explorer = explorer_was
  vim.cmd("enew!")
  quiet(function()
    cmd.open(ctx({ target = "lib" }))
  end)
  eq(
    vim.fs.normalize(vim.api.nvim_buf_get_name(0)),
    root .. "/lib.nvim/Backlog/README.md",
    "open: the index of the Backlog in a buffer"
  )
  vim.cmd("enew!")

  -- no buffer in an area: the picker is asked, and nothing is copied when it is dismissed
  local dismissed = false
  cmd.select = function(_, _, cb)
    dismissed = true
    cb(nil)
  end
  quiet(function()
    cmd.clipboard(ctx({ target = "features" }))
  end)
  ok(dismissed, "a part word alone needs an area: the buffer has none, so the picker is asked")
  eq(copied, nil, "and nothing is copied when it is dismissed")
  cmd.select = nil

  quiet(function()
    cmd.clipboard(ctx({ target = "zzz" }))
  end)
  has(notes[1].msg, "is not an area of the vault", "an unknown area is reported")
  eq(copied, nil)

  -- the area of the buffer
  vim.cmd("edit " .. vim.fn.fnameescape(root .. "/cascade.nvim/Backlog/README.md"))
  quiet(function()
    cmd.clipboard(ctx({ target = "tasks" }))
  end)
  eq(copied, root .. "/cascade.nvim/Backlog/TASKS", "a part word alone: the area of this buffer")
  quiet(function()
    cmd.clipboard(ctx({}))
  end)
  eq(copied, root .. "/cascade.nvim/Backlog", "no words: the Backlog of the area of this buffer")

  quiet(function()
    cmd.clipboard(ctx({ target = "lib" }, { rel = true }))
  end)
  eq(
    copied,
    "../../lib.nvim/Backlog",
    "--rel is relative to the folder of the current file (the Backlog of cascade.nvim)"
  )

  -- paste goes into the buffer at the cursor
  vim.cmd("enew")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "see: " })
  vim.api.nvim_win_set_cursor(0, { 1, 4 })
  quiet(function()
    cmd.paste(ctx({ target = "lib" }))
  end)
  eq(
    vim.api.nvim_buf_get_lines(0, 0, -1, false)[1],
    "see: " .. root .. "/lib.nvim/Backlog",
    "paste at the cursor"
  )

  vim.cmd("enew")
  vim.bo.modifiable = false
  quiet(function()
    cmd.paste(ctx({ target = "lib" }))
  end)
  eq(copied, root .. "/lib.nvim/Backlog", "a buffer that cannot take text gets the clipboard")
  has(notes[1].msg, "instead")
  vim.bo.modifiable = true

  -- link: relative to the current file
  vim.cmd("edit " .. vim.fn.fnameescape(root .. "/cascade.nvim/notes.md"))
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "" })
  quiet(function()
    cmd.link(ctx({ target = "lib" }))
  end)
  eq(
    vim.api.nvim_buf_get_lines(0, 0, -1, false)[1],
    "[lib.nvim backlog](../lib.nvim/Backlog/README.md)",
    "link: Markdown, relative, to the index file"
  )
  vim.cmd("enew!")

  -- The area picker stays open while another window is visited: what is written, and what a path is relative to, is
  -- the place the verb was typed in.
  do
    local answer
    cmd.select = function(_, _, cb)
      answer = cb
    end
    local elsewhere = H.tmpdir()
    vim.fn.mkdir(elsewhere .. "/deep/er", "p")
    ---The verb typed on line 2 of a file outside the vault, then a window with another file entered.
    local function ask_and_leave(verb, flags, lines)
      vim.cmd("silent! only")
      local asked_buf = vim.fn.bufadd(elsewhere .. "/deep/er/asked.md")
      vim.fn.bufload(asked_buf)
      vim.api.nvim_buf_set_lines(asked_buf, 0, -1, false, lines or { "one", "see: ", "three" })
      vim.api.nvim_win_set_buf(0, asked_buf)
      vim.api.nvim_win_set_cursor(0, { 2, lines and 0 or 4 })
      local asked_win = vim.api.nvim_get_current_win()
      answer = nil
      quiet(function()
        cmd[verb](ctx({}, flags))
      end)
      ok(answer ~= nil, verb .. ": the picker is asked")
      vim.cmd("split")
      local other_buf = vim.fn.bufadd(elsewhere .. "/other.md")
      vim.fn.bufload(other_buf)
      vim.api.nvim_buf_set_lines(other_buf, 0, -1, false, { "a", "b", "c" })
      vim.api.nvim_win_set_buf(0, other_buf)
      vim.api.nvim_win_set_cursor(0, { 3, 0 })
      local other_win = vim.api.nvim_get_current_win()
      return asked_buf,
        asked_win,
        function(what)
          eq(vim.api.nvim_get_current_win(), other_win, what .. ": the focus stays")
          eq(
            table.concat(vim.api.nvim_win_get_cursor(other_win), ","),
            "3,0",
            what .. ": its cursor"
          )
          eq(
            table.concat(vim.api.nvim_buf_get_lines(other_buf, 0, -1, false), "|"),
            "a|b|c",
            what .. ": the visited buffer is untouched"
          )
        end
    end
    local function text_of(buf)
      return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "|")
    end
    local function choose_lib()
      quiet(function()
        answer("lib.nvim")
      end)
    end
    local real_root = vim.fs.normalize(vim.uv.fs_realpath(root))
    local from_asked =
      ops.relative_to(elsewhere .. "/deep/er/asked.md", real_root .. "/lib.nvim/Backlog")
    local wanted = {
      paste = { flags = { rel = true }, text = from_asked },
      link = { flags = {}, text = ("[lib.nvim backlog](%s/README.md)"):format(from_asked) },
    }
    for _, verb in ipairs({ "paste", "link" }) do
      local want = wanted[verb]
      local buf, win, undisturbed = ask_and_leave(verb, want.flags)
      choose_lib()
      eq(
        text_of(buf),
        "one|see: " .. want.text .. "|three",
        verb .. " lands where it was asked for"
      )
      eq(vim.api.nvim_win_get_cursor(win)[1], 2, verb .. ": the cursor there is behind the text")
      undisturbed(verb)

      buf, _, undisturbed = ask_and_leave(verb, want.flags)
      vim.api.nvim_buf_set_lines(buf, 0, 0, false, { "zero" })
      choose_lib()
      eq(text_of(buf), "zero|one|see: " .. want.text .. "|three", verb .. " follows a moved line")
      undisturbed(verb .. ", moved")

      buf, win, undisturbed = ask_and_leave(verb, want.flags)
      vim.api.nvim_win_close(win, true)
      choose_lib()
      eq(
        text_of(buf),
        "one|see: " .. want.text .. "|three",
        verb .. " reaches a buffer without a window"
      )
      undisturbed(verb .. ", window closed")

      buf, _, undisturbed = ask_and_leave(verb, want.flags)
      vim.api.nvim_buf_set_lines(buf, 1, 2, false, { "rewritten" })
      choose_lib()
      eq(text_of(buf), "one|rewritten|three", verb .. " leaves a changed line alone")
      eq(copied, want.text, verb .. ": the text is in the register instead")
      has(notes[1].msg, "has changed or is gone")
      undisturbed(verb .. ", line changed")

      -- the file was changed on disk and read again: line 2 is another one, with the same text
      buf, win, undisturbed = ask_and_leave(verb, want.flags)
      local file = vim.api.nvim_buf_get_name(buf)
      vim.fn.writefile({ "zero", "see: ", "one", "see: ", "three" }, file)
      vim.api.nvim_win_call(win, function()
        vim.cmd("silent edit!")
      end)
      choose_lib()
      eq(
        text_of(buf),
        "zero|see: |one|see: |three",
        verb .. " writes nothing into a buffer read again"
      )
      eq(copied, want.text, verb .. ": read again, the text is in the register")
      undisturbed(verb .. ", read again")
      vim.api.nvim_buf_delete(buf, { force = true })
      vim.fn.delete(file)

      -- one empty line replaced by the next
      buf, _, undisturbed = ask_and_leave(verb, want.flags, { "one", "", "", "three" })
      vim.api.nvim_buf_set_lines(buf, 1, 2, false, {})
      choose_lib()
      eq(text_of(buf), "one||three", verb .. " does not take the next empty line for a deleted one")
      undisturbed(verb .. ", empty line deleted")

      buf, _, undisturbed = ask_and_leave(verb, want.flags)
      vim.api.nvim_buf_set_text(buf, 1, 0, 1, 0, { "please " })
      choose_lib()
      eq(
        text_of(buf),
        "one|please see: " .. want.text .. "|three",
        verb .. " follows typing in the line"
      )
      undisturbed(verb .. ", typed in")

      buf, _, undisturbed = ask_and_leave(verb, want.flags)
      vim.api.nvim_buf_delete(buf, { force = true })
      choose_lib()
      eq(copied, want.text, verb .. ": the buffer is gone, the text is in the register")
      has(notes[1].msg, "has changed or is gone")
      undisturbed(verb .. ", buffer gone")
    end
    -- the paths that are only copied are relative to the same file
    for _, verb in ipairs({ "clipboard", "cdx" }) do
      local _, _, undisturbed = ask_and_leave(verb, { rel = true })
      choose_lib()
      has(copied, from_asked, verb .. " --rel is relative to the file it was typed in")
      undisturbed(verb)
    end
    cmd.select = nil
    vim.cmd("silent! only")
    vim.cmd("enew!")
  end

  -- stray words are refused, not dropped
  quiet(function()
    cmd.clipboard(ctx({ target = "lib" }, {}, { "oops" }))
  end)
  eq(copied, nil)
  has(notes[1].msg, "unexpected argument")

  -- cdx
  quiet(function()
    cmd.cdx(ctx({ target = "lib", part = "features" }))
  end)
  has(copied, root .. "/lib.nvim/Backlog/FEATURES", "the prompt names the folder")
  has(copied, "lib.nvim")

  -- new
  quiet(function()
    cmd.new(ctx({ kind = "task" }, { area = "lib" }, { "Sweep", "the", "docs" }))
  end)
  ok(H.exists(root .. "/lib.nvim/Backlog/TASKS/" .. os.date("%Y-%m-%d") .. "_sweep-the-docs.md"))
  vim.cmd("enew!")
  quiet(function()
    cmd.new(ctx({ kind = "task" }, { area = "lib" }, {}))
  end)
  has(notes[1].msg, "needs a title")

  -- the area picker, when the buffer has none
  vim.cmd("enew!")
  local asked
  cmd.select = function(items, _, cb)
    asked = items
    cb("lib.nvim")
  end
  quiet(function()
    cmd.clipboard(ctx({}))
  end)
  eq(copied, root .. "/lib.nvim/Backlog", "the picker's answer is used")
  ok(vim.tbl_contains(asked, "cascade.nvim"), "it offers the areas of the vault")
  cmd.select = nil

  -- status
  quiet(function()
    cmd.status(ctx())
  end)
  has(notes[1].msg, root, "status names the vault")

  -- ── a vault without an area names the command that makes one, with its own folder ──
  local empty = H.tmpdir() .. "/empty-vault"
  vim.fn.mkdir(empty, "p")
  vault.set_root(empty)
  quiet(function()
    cmd.open(ctx({}))
  end)
  has(notes[1].msg, "no area yet", "an empty vault says so")
  has(
    notes[1].msg,
    ":TasksVault create " .. empty,
    "and names the command with the folder to give it"
  )
  vault.set_root(root)

  -- ── no vault: one message, no side effect ───────────────────────────────────
  vault.set_root(nil)
  vault.configure({ vault = "" })
  local verbs = { "open", "clipboard", "paste", "link", "find", "grep", "tree", "cdx", "status" }
  local first
  for _, verb in ipairs(verbs) do
    quiet(function()
      cmd[verb](ctx({ target = "lib" }))
    end)
    eq(#notes, 1, verb .. ": exactly one notice")
    eq(copied, nil, verb .. ": nothing copied")
    first = first or notes[1].msg
    eq(notes[1].msg, first, verb .. ": the same notice every time")
  end
  has(first, ":TasksVault create", "the notice names the way out")
  quiet(function()
    cmd.new(ctx({ kind = "task" }, {}, { "x" }))
  end)
  eq(notes[1].msg, first, "new says it too")
  quiet(function()
    cmd.clipboard(ctx({ target = "lib" }, {}, { "oops" }))
  end)
  eq(#notes, 1, "a stray word does not add a second message")
  eq(notes[1].msg, first, "the missing vault is what is reported first")

  -- create: from nothing, with a prompt for the folder and a plan that is confirmed first
  local confirm = require("tasks_nvim.ui.confirm")
  local confirm_was = confirm.yesno
  local plan_shown
  local answer = true
  confirm.yesno = function(msg, _, cb)
    plan_shown = msg
    cb(answer)
  end
  local target = H.tmpdir() .. "/via-command"
  vim.ui.input = function(opts, cb)
    ok(opts.prompt:find("Vault folder", 1, true), "asks for the folder")
    cb(target)
  end
  answer = false
  quiet(function()
    cmd.create(ctx({}, {}, { "one.nvim" }))
  end)
  ok(not H.exists(target), "a declined plan makes nothing")
  eq(vault.root(), nil, "and uses nothing")
  has(plan_shown, target, "the plan names the folder")
  has(plan_shown, "one.nvim", "and the areas")
  has(plan_shown, "REQUIRED", "and marks the step that is left to the user")
  has(plan_shown, 'vault = "' .. target .. '"', "with the line to write")
  has(plan_shown, "will NOT find", "and what happens without it")

  -- without areas the plan points at the command that makes one (`:Tasks new` refuses an unknown area)
  plan_shown = nil
  quiet(function()
    cmd.create(ctx({ dir = target }, {}))
  end)
  has(
    plan_shown,
    ":TasksVault create <dir> <area>",
    "the plan names the command that makes an area"
  )
  ok(not plan_shown:find(":Tasks new", 1, true), "and not the one that cannot")

  -- a folder or area that is refused is not first offered in a plan
  plan_shown = nil
  quiet(function()
    cmd.create(ctx({}, {}, { "../x" }))
  end)
  eq(plan_shown, nil, "an invalid area is refused before the question")
  has(notes[1].msg, "invalid area name", "and said")
  ok(not H.exists(target), "nothing is made")

  answer = true
  quiet(function()
    cmd.create(ctx({}, {}, { "one.nvim" }))
  end)
  ok(H.exists(target .. "/one.nvim/Backlog"), "create made the vault and its area")
  eq(vault.root(), target, "and the vault is in use for the session")
  has(notes[1].msg, "ONE STEP IS LEFT", "the result names the open step again")
  has(notes[1].msg, 'vault = "' .. target .. '"', "with the line to write")
  eq(copied, 'vault = "' .. target .. '",', "the line is in the clipboard")
  eq(notes[1].level, vim.log.levels.WARN, "at the level of a warning, not of information")

  quiet(function()
    cmd.create(ctx({ dir = H.tmpdir() .. "/other" }))
  end)
  has(notes[1].msg, "in use already", "a second create without --force is refused")
  ok(not H.exists(H.tmpdir() .. "/other"))

  -- at the editor the same create asks instead (the plan question names the vault in use); No switches nothing
  local uis_was = vim.api.nvim_list_uis
  vim.api.nvim_list_uis = function()
    return { {} }
  end
  plan_shown, answer = nil, false
  quiet(function()
    cmd.create(ctx({ dir = H.tmpdir() .. "/other" }))
  end)
  has(plan_shown, "A vault is in use already", "asked in the plan, not refused")
  has(plan_shown, target, "the question names the vault in use")
  has(plan_shown, "REQUIRED", "and still carries the plan")
  ok(not H.exists(H.tmpdir() .. "/other"), "No makes nothing")
  eq(vault.root(), target, "and switches nothing")
  -- --yes has no question to answer, so it still needs --force
  plan_shown = nil
  quiet(function()
    cmd.create(ctx({ dir = H.tmpdir() .. "/other" }, { yes = true }))
  end)
  has(notes[1].msg, "in use already", "--yes without --force is refused")
  has(notes[1].msg, "--force")
  eq(plan_shown, nil, "and asks nothing")
  ok(not H.exists(H.tmpdir() .. "/other"))
  vim.api.nvim_list_uis = uis_was
  answer = true

  -- naming the vault in use again adds an area to it: no --force, nothing switched
  quiet(function()
    cmd.create(ctx({ dir = target }, { yes = true }, { "added.nvim" }))
  end)
  ok(
    H.exists(target .. "/added.nvim/Backlog"),
    "the folder in use can get another area without --force"
  )
  eq(vault.root(), target, "and stays the vault in use")
  plan_shown = nil
  quiet(function()
    cmd.create(ctx({ dir = target .. "-2" }, { force = true, yes = true }))
  end)
  eq(plan_shown, nil, "--yes skips the question")
  eq(vault.root(), target .. "-2", "--force switches the vault")

  -- Yes to the question switches, the same way --force does
  vim.api.nvim_list_uis = function()
    return { {} }
  end
  plan_shown, answer = nil, true
  quiet(function()
    cmd.create(ctx({ dir = target .. "-4" }))
  end)
  has(plan_shown, "A vault is in use already", "the question was asked")
  ok(H.exists(target .. "-4"), "Yes makes the vault")
  eq(vault.root(), target .. "-4", "and uses it")
  vim.api.nvim_list_uis = uis_was

  -- a clipboard that cannot be written is not reported as written
  cmd.copy = function()
    return false
  end
  quiet(function()
    cmd.create(ctx({ dir = target .. "-3" }, { force = true, yes = true }))
  end)
  has(notes[1].msg, "could not be written", "a failed copy is told")
  ok(not notes[1].msg:find("The line is in the + register", 1, true), "and not claimed")
  confirm.yesno = confirm_was

  -- ── registration and completion ─────────────────────────────────────────────
  vault.configure({ vault = "" })
  vault.set_root(root)
  vim.notify, vim.ui.select, vim.ui.input = orig.notify, orig.select, orig.input
  cmd.copy = nil
  local reg = require("tasks_nvim.bindings.usrcmds.vault")
  ok(reg.register(), ":TasksVault registers")
  ok(reg.register(), "and a second time")
  eq(vim.fn.exists(":TasksVault"), 2, ":TasksVault exists")

  -- the bare command is the status
  local bare_notes = {}
  local bare_notify_was = vim.notify
  vim.notify = function(msg)
    bare_notes[#bare_notes + 1] = msg
  end
  vim.cmd("TasksVault")
  vim.notify = bare_notify_was
  ok(bare_notes[1] and bare_notes[1]:find(root, 1, true), "bare :TasksVault names the vault")

  -- the two commands are registered independently by plugin/tasks_nvim.lua
  local plugin_dir = vim.fs.dirname(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)))
  local lib_dir = vim.env.LIB_NVIM_DIR
  ok(lib_dir and lib_dir ~= "", "the child needs lib.nvim")
  ---@param globals string  `--cmd` settings
  ---@return string
  local function exists_in_child(globals)
    local res = vim
      .system({
        vim.v.progpath,
        "-n",
        "-i",
        "NONE",
        "--headless",
        "-u",
        "NONE",
        "--cmd",
        "set rtp+=" .. vim.fn.fnameescape(plugin_dir),
        "--cmd",
        "set rtp+=" .. vim.fn.fnameescape(lib_dir),
        "--cmd",
        globals,
        "-c",
        "runtime plugin/tasks_nvim.lua",
        "-c",
        "lua io.stdout:write((vim.fn.exists(':Tasks') == 2 and 'T' or '-') .. (vim.fn.exists(':TasksVault') == 2 and 'V' or '-'))",
        "-c",
        "qa!",
      }, { text = true })
      :wait(20000)
    return vim.trim((res.stdout or "") .. "")
  end
  eq(exists_in_child("let g:x = 1"), "TV", "both commands by default")
  eq(
    exists_in_child("let g:tasks_nvim_no_command = 1"),
    "-V",
    "no_command leaves :TasksVault there (it has its own switch)"
  )
  eq(
    exists_in_child("let g:tasks_nvim_no_vault_command = 1"),
    "T-",
    "no_vault_command keeps it out"
  )

  ---@param line string
  ---@return string[]
  local function complete(line)
    return vim.fn.getcompletion(line, "cmdline")
  end
  local verbs_found = complete("TasksVault ")
  for _, verb in ipairs({
    "open",
    "clipboard",
    "paste",
    "link",
    "find",
    "grep",
    "tree",
    "cdx",
    "new",
    "create",
    "status",
    "switch",
  }) do
    ok(vim.tbl_contains(verbs_found, verb), "the verb " .. verb .. " completes")
  end
  -- `switch` completes the names of setup({ vaults }), by prefix
  vault.configure({ vaults = { main = root, other = root }, vault = "main" })
  eq(complete("TasksVault switch "), { "main", "other" }, "vault names complete")
  eq(complete("TasksVault switch o"), { "other" }, "by prefix")
  vault.configure({ vaults = {}, vault = root })
  local areas = complete("TasksVault clipboard ")
  ok(vim.tbl_contains(areas, "lib.nvim"), "areas complete")
  ok(vim.tbl_contains(areas, "features"), "and parts")
  eq(complete("TasksVault clipboard lib.nvim fe"), { "features" }, "the part after the area")

  local paths = {}
  for _, r in ipairs(routes.routes()) do
    paths[#paths + 1] = table.concat(r.path, " ")
  end
  table.sort(paths)
  eq(paths, {
    "cdx",
    "clipboard",
    "create",
    "find",
    "grep",
    "link",
    "new",
    "open",
    "paste",
    "status",
    "switch",
    "tree",
  }, "the routes of :TasksVault, no two sharing a path")

  vault.set_root(nil)
  vim.env.TASKS_VAULT = env_was
end
