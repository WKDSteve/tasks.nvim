-- TESTS/tasks_checklist_view_spec.lua -- `:Tasks checklist ...` in the editor: the routes, the filter line, the lines
-- of a list buffer, the commands `checklist`, `checklist new`, `checklist add` (by slug, through `:Tasks`) and the
-- buffer-local keys: add, tick and open again, the state and the filter, open as a file, make a task, delete, close,
-- nest under the entry above and take out again.
-- @scans-data: the folders it lists are the fixture vault in the temp folder

---@diagnostic disable: need-check-nil
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local checklist = require("tasks_nvim.checklist")
  local fsio = require("tasks_nvim.fsio")
  local cv = require("tasks_nvim.ui.checklist_view")

  -- ── the routes ──────────────────────────────────────────────────────────────
  local paths = {}
  for _, r in ipairs(require("tasks_nvim.ui.routes").routes({ flat = true })) do
    paths[#paths + 1] = table.concat(r.path, " ")
  end
  for _, want in ipairs({ "checklist", "checklist new", "checklist add" }) do
    ok(vim.tbl_contains(paths, want), want .. " in " .. vim.inspect(paths))
  end
  ok(vim.tbl_contains(paths, "lists"), "`:Tasks lists` stays the named lists of the dashboard")

  -- ── the filter line (pure) ──────────────────────────────────────────────────
  local f, problems = cv.parse_filter(
    "#SAP since:2026-11-01 until:7d state:Open ticket  anlegen since:gestern state:maybe",
    "2026-11-25"
  )
  eq(f.tag, "sap")
  eq(f.since, nil, "a since that cannot be read is dropped, not the one before it kept")
  eq(f["until"], "2026-11-18", "7d is seven days before today")
  eq(f.state, "open")
  eq(f.q, "ticket anlegen")
  eq(problems, { "since:gestern", "state:maybe" })
  f = cv.parse_filter("since:2w until:today", "2026-11-25")
  eq(f.since, "2026-11-11")
  eq(f["until"], "2026-11-25")
  eq(f.state, "all", "no state word: all")
  local back = cv.format_filter({
    tag = "sap",
    since = "2026-11-01",
    ["until"] = "2026-11-18",
    state = "done",
    q = "ticket",
  })
  eq(back, "#sap since:2026-11-01 until:2026-11-18 state:done ticket")
  eq(cv.format_filter({ state = "all" }), "")
  eq(cv.list_id("support"), "_list-support")
  eq(cv.list_id("_list-support"), "_list-support")
  eq(cv.list_id("Support"), "_list-support", "a slug is lower case, as <Tab> offers it")
  eq(cv.list_id("_list-Support"), "_list-support")
  f, problems = cv.parse_filter("#a #b", "2026-11-25")
  eq(f.tag, "a", "the first tag stays")
  eq(problems, { "#b" }, "a second tag is named: the filter takes one")

  -- ── the lines of a list (pure) ──────────────────────────────────────────────
  local list = { id = "_list-x", title = "Support\nFälle", slug = "x" }
  local open_e = {
    id = "_list-x/b",
    title = "Ticket",
    created = "2026-11-25T10:00:00Z",
    tags = { "sap", "hiva" },
  }
  local done_e = {
    id = "_list-x/a",
    title = "Alt",
    created = "2026-11-20T10:00:00Z",
    tags = {},
    done = "2026-11-24",
  }
  local lines, rows, marks = cv.render(
    list,
    { open_e, done_e },
    { open_e, done_e },
    { state = "all" }
  )
  eq(lines[1], "Support Fälle  ·  1 open of 2", "a line break of a title is a blank")
  has(lines[2], "filter: none")
  eq(lines[4], "[ ] 2026-11-25  Ticket  #sap #hiva")
  eq(lines[5], "[x] 2026-11-20  Alt  (done 2026-11-24)")
  eq(rows[4].id, "_list-x/b")
  eq(rows[5].id, "_list-x/a")
  eq(rows[1], nil, "the heading is no entry")
  local dimmed = false
  for _, m in ipairs(marks) do
    if m.line == 4 and m.group == "TasksChecklistDone" then
      dimmed = true
    end
  end
  ok(dimmed, "a ticked entry is dimmed")
  lines = cv.render(list, { open_e, done_e }, {}, { state = "open", tag = "x" })
  has(lines[2], "filter: #x state:open  ·  0 shown")
  has(lines[4], "nothing matches the filter")
  lines = cv.render(list, {}, {}, { state = "all" })
  has(lines[4], "no entries yet")
  has(cv.label({ id = "_list-x", title = "X", open = 2, total = 5 }), "(2 open of 5)  _list-x")

  -- ── commands and keys in a vault ────────────────────────────────────────────
  local root = F.vault(H)
  local env_was = vim.env.TASKS_VAULT
  vim.env.TASKS_VAULT = root
  local input_was, select_was = vim.ui.input, vim.ui.select
  local confirm = require("tasks_nvim.ui.confirm")
  local yesno_was = confirm.yesno
  local answers = {}
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.ui.input = function(opts, cb)
    answers.input_opts = opts
    cb(table.remove(answers, 1))
  end
  local function press(keys)
    vim.api.nvim_feedkeys(vim.keycode(keys), "mx", false)
  end
  local function line(n)
    return vim.api.nvim_buf_get_lines(0, n - 1, n, false)[1]
  end
  local function cursor_entry()
    return cv.entry_at_cursor(vim.api.nvim_get_current_buf())
  end

  cv.cmd_new({ rest = { "Support", "Fälle" } })
  local buf = vim.api.nvim_get_current_buf()
  eq(
    vim.api.nvim_buf_get_name(buf):match("tasks%-checklist://.*$"),
    "tasks-checklist://_list-support-faelle"
  )
  has(line(1), "Support Fälle  ·  0 open of 0")
  has(line(4), "no entries yet")

  -- `:Tasks checklist add <slug> ...`: the type takes the slug, the rest is the line
  require("tasks_nvim.bindings.usrcmds").register()
  vim.cmd("Tasks checklist add support-faelle SAP Ticket #sap")
  eq(line(4):match("^%[ %] %d+%-%d+%-%d+  SAP Ticket  #sap$") ~= nil, true, line(4))

  -- <Tab>: the lists by slug, and `attach` offers the entries once `_` is typed
  eq(
    vim.fn.getcompletion("Tasks checklist add supp", "cmdline"),
    { "_list-support-faelle" },
    "a list completes from its slug"
  )
  local offered_ids = vim.fn.getcompletion("Tasks attach _list-supp", "cmdline")
  eq(#offered_ids, 1, vim.inspect(offered_ids))
  ok(offered_ids[1]:match("^_list%-support%-faelle/%d+%-%d+%-sap%-ticket$"), offered_ids[1])

  -- a adds; the cursor lands on the new entry (the newest: first)
  answers[1] = "Zweiter #hiva"
  press("a")
  has(line(4), "Zweiter  #hiva")
  eq(vim.api.nvim_win_get_cursor(0)[1], 4)
  local second = cursor_entry()
  eq(second.title, "Zweiter")

  -- x ticks, x again opens it again, the cursor stays on the entry
  press("x")
  has(line(4), "[x]")
  has(line(4), "(done ")
  has(fsio.read(second.path), "done: ")
  eq(cursor_entry().id, second.id)
  -- its dimming is drawn over the colours of its day and its tags
  local ns = vim.api.nvim_get_namespaces().tasks_checklist
  local over = {}
  for _, m in ipairs(vim.api.nvim_buf_get_extmarks(0, ns, { 3, 0 }, { 3, -1 }, { details = true })) do
    over[m[4].hl_group] = m[4].priority
  end
  ok(over.TasksChecklistDone > over.TasksChecklistDay, "dimmed over the day: " .. vim.inspect(over))
  ok(
    over.TasksChecklistDone > over.TasksChecklistTag,
    "dimmed over the tags: " .. vim.inspect(over)
  )
  press("x")
  eq(line(4):sub(1, 3), "[ ]")
  ok(not fsio.read(second.path):find("done:", 1, true), "opened again: no done in the file")
  press("x")

  -- s cycles all -> open -> done -> all
  press("s")
  has(line(2), "state:open")
  has(line(4), "SAP Ticket")
  eq(line(5), nil, "only the open one")
  press("s")
  has(line(4), "Zweiter")
  eq(line(5), nil, "only the done one")
  press("s")
  eq(#vim.api.nvim_buf_get_lines(0, 0, -1, false), 5, "all again")

  -- f reads a filter line (shown again as its default), F clears it
  answers[1] = "#sap"
  press("f")
  eq(answers.input_opts.default, "")
  has(line(4), "SAP Ticket")
  eq(line(5), nil)
  answers[1] = "since:2000-01-01 zweit"
  press("f")
  has(line(4), "Zweiter")
  eq(line(5), nil, "words and a period, through checklist.filter")
  press("F")
  has(line(2), "filter: none")

  -- <CR> opens the entry as a file; back in the list, it is drawn again
  vim.api.nvim_win_set_cursor(0, { 5, 0 })
  local sap = cursor_entry()
  press("<CR>")
  eq(vim.fs.normalize(vim.api.nvim_buf_get_name(0)), vim.fs.normalize(sap.path))

  -- `:Tasks attach <entry> <file>`: the entry takes the folder form, its open buffer follows
  local shot = H.tmpdir() .. "/shot.png"
  H.write(shot, "png")
  vim.cmd("Tasks attach " .. sap.id .. " " .. vim.fn.fnameescape(shot))
  local moved = assert(checklist.find(sap.id, root))
  eq(moved.folder, true, "the entry is a folder now")
  ok(fsio.is_file(fsio.dirname(moved.path) .. "/assets/shot.png"), "the file is in its assets/")
  eq(
    vim.fs.normalize(vim.api.nvim_buf_get_name(0)),
    vim.fs.normalize(moved.path),
    "the open buffer follows"
  )
  vim.cmd("buffer " .. buf)
  has(line(5), "SAP Ticket")

  -- T makes a task of an area: the entry is gone, the task is there
  local offered
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.ui.select = function(items, _, cb)
    offered = items
    cb("lib.nvim")
  end
  vim.api.nvim_win_set_cursor(0, { 5, 0 })
  press("T")
  ok(vim.tbl_contains(offered, "lib.nvim"), vim.inspect(offered))
  eq(#checklist.entries(root, "_list-support-faelle"), 1, "the entry is gone")
  ok(
    fsio.is_file(root .. "/lib.nvim/ROADMAP/tasks/sap-ticket/assets/shot.png"),
    "the task is there, with the attachment"
  )
  eq(line(5), nil)

  -- D deletes after the question; a No keeps it
  local asked
  ---@diagnostic disable-next-line: duplicate-set-field
  confirm.yesno = function(msg, _, cb)
    asked = msg
    cb(false)
  end
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  press("D")
  has(asked, '"Zweiter"')
  eq(#checklist.entries(root, "_list-support-faelle"), 1, "No keeps it")
  ---@diagnostic disable-next-line: duplicate-set-field
  confirm.yesno = function(_, _, cb)
    cb(true)
  end
  press("D")
  eq(#checklist.entries(root, "_list-support-faelle"), 0, "Yes deletes it")
  has(line(4), "no entries yet")

  -- the picker names title and counts; picked, the list is shown (the same buffer again)
  vim.cmd("enew")
  local picked
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.ui.select = function(items, opts, cb)
    picked = opts.format_item(items[1])
    cb(items[1])
  end
  vim.cmd("Tasks checklist")
  has(picked, "Support Fälle  (0 open of 0)  _list-support-faelle")
  eq(vim.api.nvim_get_current_buf(), buf, "one buffer per list")

  -- `:bdelete` drops the buffer's keys: the list shown again is a whole buffer, with its keys
  vim.cmd("bdelete " .. buf)
  vim.wait(100, function()
    return not vim.api.nvim_buf_is_valid(buf)
  end)
  vim.cmd("Tasks checklist support-faelle")
  buf = vim.api.nvim_get_current_buf()
  ok(#vim.api.nvim_buf_get_keymap(buf, "n") > 0, "the list shown again has its keys")
  has(line(1), "Support Fälle")

  -- two windows on one list: the key works in the window it was pressed in
  vim.cmd("Tasks checklist add support-faelle Erster")
  vim.cmd("Tasks checklist add support-faelle Zweiter")
  vim.cmd("vsplit")
  -- into the right window: the left one is the first that shows the list (`bufwinid`)
  vim.cmd("wincmd l")
  local other = vim.fn.win_getid(vim.fn.winnr("#"))
  vim.api.nvim_win_set_cursor(other, { 4, 0 })
  vim.api.nvim_win_set_cursor(0, { 5, 0 })
  answers[1] = "Dritter"
  press("a")
  has(
    line(vim.api.nvim_win_get_cursor(0)[1]),
    "Dritter",
    "the cursor of this window is on the new entry"
  )
  eq(vim.api.nvim_win_get_cursor(other)[1], 4, "the other window keeps its line")

  -- an entry changed on disk: the refused tick draws the list again, the change is shown
  -- (entries made in the same second are ordered by their slug: the line is looked up by the title)
  local function row_of(title)
    for n, l in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
      if l:find("  " .. title, 1, true) then
        return n
      end
    end
  end
  vim.api.nvim_win_set_cursor(0, { assert(row_of("Erster")), 0 })
  local first = cursor_entry()
  eq(first.title, "Erster")
  local text = fsio.read(first.path)
  H.write(first.path, (text:gsub("title: Erster", "title: Erster geaendert")))
  press("x")
  local changed = assert(row_of("Erster geaendert"), "drawn again after the refusal")
  eq(line(changed):sub(1, 3), "[ ]", "not ticked: the version had changed")

  -- q in one of two windows: both show another buffer, none is closed
  local wins = #vim.api.nvim_tabpage_list_wins(0)
  press("q")
  ok(not vim.api.nvim_buf_is_valid(buf), "q wipes the list buffer")
  eq(#vim.api.nvim_tabpage_list_wins(0), wins, "the second window stays open")
  vim.cmd("only")

  -- the entry ids of <Tab>: a folder without its file is no entry, a file and a folder of one slug are one id
  local ids_list = assert(checklist.list_new("Ids", { root = root }))
  H.write(root .. "/" .. ids_list.id .. "/a.md", "---\ntitle: A\n---\n")
  H.write(root .. "/" .. ids_list.id .. "/a/a.md", "---\ntitle: A\n---\n")
  vim.fn.mkdir(root .. "/" .. ids_list.id .. "/stray", "p")
  local ids = vim.tbl_filter(function(id)
    return id:find(ids_list.id .. "/", 1, true) == 1
  end, checklist.entry_ids(root))
  eq(ids, { ids_list.id .. "/a" })

  -- >> nests the entry under the one above it at its level, << takes it out again; the first has none above
  cv.cmd_new({ rest = { "Baum" } })
  answers[1] = "Eins"
  press("a")
  answers[1] = "Zwei"
  press("a")
  has(line(4), "Zwei")
  has(line(5), "Eins")
  vim.api.nvim_win_set_cursor(0, { 5, 0 })
  press(">>")
  eq(
    line(5):match("^  %[ %] %d+%-%d+%-%d+  Eins$") ~= nil,
    true,
    "indented below Zwei: " .. line(5)
  )
  local eins = cursor_entry()
  eq(eins.title, "Eins", "the cursor stays on the entry")
  ok(fsio.read(eins.path):find("\nparent: ", 1, true), "the file names its parent")
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  press(">>")
  eq(line(4):sub(1, 3), "[ ]", "the first entry has none above it: it stays at the top")
  vim.api.nvim_win_set_cursor(0, { 5, 0 })
  press("<<")
  eq(line(5):sub(1, 3), "[ ]", "<< takes it out to the top")
  ok(not fsio.read(eins.path):find("parent:", 1, true), "no parent in the file any more")

  -- the count of the open entries below; gJ puts a child into its parent's text, gs makes it an entry again
  vim.api.nvim_win_set_cursor(0, { 5, 0 })
  press(">>")
  has(line(4), "Zwei  (1/1 open)", "the parent counts its open children")
  vim.api.nvim_win_set_cursor(0, { 5, 0 })
  press("gJ")
  eq(#checklist.entries(root, "_list-baum"), 1, "Eins is a point of Zwei now")
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  local zwei = cursor_entry()
  eq(zwei.body, "- Eins")
  ok(not line(4):find("open)", 1, true), "no children: no count")
  press("gs")
  eq(#checklist.entries(root, "_list-baum"), 2, "gs makes the point an entry again")
  has(line(5), "Eins")
  eq(line(5):sub(1, 2), "  ", "nested below Zwei")
  eq(assert(checklist.find(zwei.id, root)).body, "", "the point left the text")

  -- T on an entry with children asks what becomes of them: taken, they are points of the task
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  local prompts = {}
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.ui.select = function(items, opts, cb)
    prompts[#prompts + 1] = opts.prompt
    cb(items[1])
  end
  press("T")
  vim.wait(500, function()
    return #prompts >= 2
  end)
  vim.wait(500, function()
    return #checklist.entries(root, "_list-baum") == 0
  end)
  eq(prompts[2], "1 entry below it", "the second question names the children")
  eq(#checklist.entries(root, "_list-baum"), 0, "the entry and its child left the list")
  press("q")

  vim.ui.input, vim.ui.select, confirm.yesno = input_was, select_was, yesno_was
  vim.env.TASKS_VAULT = env_was
end
