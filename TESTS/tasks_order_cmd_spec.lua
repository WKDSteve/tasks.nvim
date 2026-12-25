-- TESTS/tasks_order_cmd_spec.lua -- `:Tasks order`: the float shows the order of `tasks order`, opens a task, moves it
-- (the field `order`), and says why when a move is refused or changes nothing.
-- @scans-data: the vault it reads is a fixture in the temp folder

---@diagnostic disable: need-check-nil, duplicate-set-field

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local cli = require("tasks_nvim.cli")
  local cmd = require("tasks_nvim.ui.order_cmd")
  local root = F.vault(H)

  local function file(slug)
    return root .. "/lib.nvim/ROADMAP/tasks/" .. slug .. ".md"
  end
  local function task(slug, extra)
    H.write(
      file(slug),
      ("---\ntitle: The %s\nstatus: open\ncreated: 2026-01-01\nupdated: 2026-01-01\n%s---\n\nText.\n"):format(
        slug,
        extra
      )
    )
  end
  task("one", "prio: 2\neffort: S\nvalue: 5\n")
  task("two", "prio: 2\neffort: S\nvalue: 4\n")
  task("three", "prio: 2\neffort: S\nvalue: 3\nactor: me\n")
  task("last", "prio: 3\neffort: XS\nvalue: 5\n")
  task("idea", "waits_for: mac\n")
  H.write(file("idea"), (H.read(file("idea")):gsub("status: open", "status: parked")))

  local env_was, notify_was = vim.env.TASKS_VAULT, vim.notify
  vim.env.TASKS_VAULT = root
  local said = {}
  vim.notify = function(msg)
    said[#said + 1] = tostring(msg)
  end
  local function last_said()
    local text = table.concat(said, "\n")
    said = {}
    return text
  end
  local function lines()
    return vim.api.nvim_buf_get_lines(0, 0, -1, false)
  end
  ---The tasks of the ordered lines, in the order of the float.
  local function shown()
    local out = {}
    for _, l in ipairs(lines()) do
      out[#out + 1] = l:match("^%s*%d+  The (%S+)")
    end
    return table.concat(out, " ")
  end
  ---The same from the command line.
  local function printed(extra)
    local out = {}
    cli.run(vim.list_extend({ "order", "lib.nvim", "--vault=" .. root }, extra or {}), {
      out = function(l)
        out[#out + 1] = l:match("^%d+  lib%.nvim/(%S+)")
      end,
      err = function() end,
    })
    return table.concat(out, " ")
  end
  local function press(keys)
    vim.api.nvim_feedkeys(vim.keycode(keys), "xt", false)
  end
  local function current()
    return vim.api.nvim_get_current_line():match("The (%S+)")
  end
  local function is_open()
    return vim.bo.filetype == "tasks-order"
  end

  cmd.run({ args = { area = "lib.nvim" }, flags = {} })
  ok(is_open(), "the float is open: " .. last_said())
  eq(shown(), "one two three last")
  eq(shown(), printed(), "the order of the command line")
  has(table.concat(lines(), "\n"), "Not ordered:")
  has(table.concat(lines(), "\n"), "The idea  (parked)")
  has(lines()[3], "for me", "a line says who it is for")

  -- a move writes the field and the cursor goes along
  press("J")
  eq(shown(), "two one three last", "down by one: " .. last_said())
  eq(printed(), "two one three last", "and so for everybody")
  eq(current(), "one", "the cursor is on the moved task")
  press("J")
  eq(shown(), "two three one last")
  press("K")
  press("K")
  eq(shown(), "one two three last", "and back up")
  press("K")
  eq(shown(), "one two three last", "nothing before the first one")
  eq(last_said(), "")

  -- another priority is another group: refused with the words of the engine, nothing written
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  local before = H.read(file("last"))
  press("K")
  has(last_said(), "not moved")
  eq(H.read(file("last")), before)
  eq(shown(), "one two three last")
  -- a line that is no task of the order
  for i, l in ipairs(lines()) do
    if l:find("The idea", 1, true) then
      vim.api.nvim_win_set_cursor(0, { i, 0 })
    end
  end
  press("K")
  has(last_said(), "only a task of the order")

  -- the other variant; it has no place by hand
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  press("v")
  eq(shown(), printed({ "--variant=quick" }))
  eq(shown():sub(1, 4), "last", "value per effort first")
  eq(current(), "one", "the cursor stays on its task")
  press("J")
  has(last_said(), "default order only")
  press("v")
  eq(shown(), "one two three last")

  -- `r` sees what changed outside
  task("four", "prio: 1\neffort: S\n")
  press("r")
  eq(shown(), "four one two three last")

  -- <CR> opens the task and the float is gone
  eq(current(), "one")
  press("<CR>")
  eq(vim.fs.normalize(vim.api.nvim_buf_get_name(0)):match("[^/]+$"), "one.md")
  vim.wait(1000, function()
    return #vim.api.nvim_list_wins() == 1
  end)
  eq(#vim.api.nvim_list_wins(), 1, "the float is closed")
  vim.cmd("enew | silent! bwipeout! #")

  -- a move that is no move: what a task waits for stays before it
  task("five", "prio: 1\neffort: S\nafter: [lib.nvim/four]\n")
  cmd.run({ args = { area = "lib.nvim" }, flags = {} })
  eq(shown(), "four five one two three last")
  press("J")
  has(last_said(), "lib.nvim/five comes after lib.nvim/four, which it waits for")
  eq(shown(), "four five one two three last")
  press("q")
  ok(not is_open(), "q closes")

  -- a move that stops on the way says so and shows what the files hold now
  local batch = require("tasks_nvim.batch")
  local reorder_was = batch.reorder_in_order
  batch.reorder_in_order = function()
    H.write(file("three"), (H.read(file("three")):gsub("prio: 2", "prio: 1")))
    return nil, "disk full", { code = "io", written = { "lib.nvim/three" } }
  end
  cmd.run({ args = { area = "lib.nvim" }, flags = {} })
  vim.api.nvim_win_set_cursor(0, { 3, 0 })
  press("J")
  batch.reorder_in_order = reorder_was
  has(last_said(), "disk full")
  eq(shown(), printed(), "read again")
  ok(shown() ~= "four five one two three last")
  press("q")
  H.write(file("three"), (H.read(file("three")):gsub("prio: 1", "prio: 2")))

  -- for one actor; what is asked wrongly opens nothing
  cmd.run({ args = { area = "all" }, flags = { actor = "me" } })
  eq(shown(), "three", "only the lines of that actor, over all areas")
  press("q")
  for _, bad in ipairs({
    { { variant = "fast" }, "variant" },
    { { actor = "nobody" }, "actor" },
    { { ["first-plan"] = "lib.nvim/none" }, "lib.nvim/none" },
  }) do
    cmd.run({ args = { area = "lib.nvim" }, flags = bad[1] })
    has(last_said(), bad[2])
    ok(not is_open(), "nothing opened")
  end

  cmd.run({ args = { area = "nowhere" }, flags = {} })
  has(last_said(), "unknown area: nowhere")
  ok(not is_open())

  vim.env.TASKS_VAULT, vim.notify = env_was, notify_was
end
