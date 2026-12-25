-- The entries of tasks.nvim in the right-click menu, drawn by the real ui.nvim and driven with the mouse: a click on a line, on
-- a task id and inside a Visual selection. `register()` runs from `setup` alone, so the sheet also shows that the entries get
-- there without a line in the config of ui.nvim. tasks_menu_spec.lua holds what the entries are, without a menu.
return {
  id = "tasks.ui-menu",
  feature = "tasks.ui-menu",
  task = "tasks.nvim/handabnahmen-als-testblaetter-anlegen-analyse-2026-12-12",
  title = "tasks.nvim: the right-click menu of ui.nvim makes a task from the line or the selection and opens the task under the pointer",
  engine = "rpc",
  sizes = { { rows = 40, cols = 120 } },
  requires = {
    {
      -- not a dependency of the specs: only this sheet puts it on the runtimepath (CI: .deps/, a checkout: next to it)
      lua = [[(function()
        for _, place in ipairs({ vim.fn.getcwd() .. "/.deps", vim.fs.dirname(vim.fn.getcwd()) }) do
          local dir = vim.fs.normalize(place) .. "/ui.nvim"
          if vim.uv.fs_stat(dir .. "/lua/ui/menu") then
            vim.opt.runtimepath:append(dir)
            break
          end
        end
        return (pcall(require, "ui.menu"))
      end)()]],
      reason = "needs ui.nvim (.deps/ui.nvim or a checkout beside this one)",
    },
  },
  steps = {
    {
      lua = [[vim.opt.shortmess:append("I"); vim.o.ruler = false; vim.o.showcmd = false; vim.o.mouse = "a"
      if vim.fn.exists("+messagesopt") == 1 then vim.o.messagesopt = "wait:0,history:500" end
      local H = {
        tmpdir = function()
          local d = vim.fs.normalize(vim.fn.tempname())
          vim.fn.mkdir(d, "p")
          return d
        end,
        write = function(path, text)
          vim.fn.mkdir(vim.fs.dirname(path), "p")
          local f = assert(io.open(path, "wb"))
          f:write(text)
          f:close()
        end,
      }
      local F = dofile(vim.fn.getcwd() .. "/TESTS/fixture.lua")
      _G.root = vim.fs.normalize(F.vault(H))
      H.write(_G.root .. "/lib.nvim/ROADMAP/tasks/known-task.md",
        "---\ntitle: Known task\nstatus: open\n---\n\n## Kontext\n\nHere.\n")
      require("ui.menu").setup({ prewarm = false })
      require("tasks_nvim").setup({ vault = _G.root })
      vim.schedule(function() _G.registered = true end) -- setup registers the entries in the next tick
      vim.cmd.edit(vim.fn.fnameescape(H.tmpdir() .. "/notes.txt"))
      vim.api.nvim_buf_set_lines(0, 0, -1, false,
        { "First thing to do", "see lib.nvim/known-task for it", "keep and/or drop it", "last line" })
      vim.cmd("silent write")
      _G.notes = vim.api.nvim_get_current_buf()
      -- where `text` stands on the screen while a menu is open (0-based cell, as a click wants it)
      _G.at = function(text)
        if _G.floats() == 0 then return nil end
        vim.cmd.redraw()
        for row = 1, vim.o.lines do
          local cells = {}
          for col = 1, vim.o.columns do cells[col] = vim.fn.screenstring(row, col) end
          local from = table.concat(cells):find(text, 1, true)
          if from then
            local bytes = 0
            for col, cell in ipairs(cells) do
              bytes = bytes + #cell
              if bytes >= from then return { row = row - 1, col = col - 1 } end
            end
          end
        end
      end
      _G.click = function(text)
        local pos = assert(_G.at(text), "not in the menu: " .. text)
        vim.api.nvim_input_mouse("left", "press", "", 0, pos.row, pos.col)
        vim.api.nvim_input_mouse("left", "release", "", 0, pos.row, pos.col)
      end
      _G.floats = function()
        return #vim.tbl_filter(function(win)
          return vim.api.nvim_win_get_config(win).relative ~= ""
        end, vim.api.nvim_list_wins())
      end
      _G.title = function()
        if vim.b.tasks_form_mode == nil then return nil end
        for _, line in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
          local value = line:match("^Title:%s*(.-)%s*$")
          if value then return value end
        end
      end
      _G.form_text = function() return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n") end]],
      note = "a fixture vault, a buffer with notes, and ui.nvim's menu on the right button (nothing about tasks in its setup)",
    },
    { wait = [[_G.registered]], timeout = 10000 },

    -- a line
    { input = "<RightMouse><2,0><RightRelease><2,0>", note = "right click on the first line" },
    { wait = [[_G.at("Tasks") ~= nil]], timeout = 10000, note = "the menu has the entry Tasks" },
    { lua = [[_G.click("Tasks")]], note = "open it" },
    {
      wait = [[_G.at("Task from this line") ~= nil]],
      timeout = 10000,
      note = "a task from this line",
    },
    { expect = [[_G.at("Open task") == nil]], note = "no id here: nothing to open" },
    { lua = [[_G.click("Task from this line")]] },
    {
      wait = [[_G.title() == "First thing to do"]],
      timeout = 10000,
      note = "the form is open, the line is the title",
    },
    { keys = "<Esc>:bwipeout!<CR>", note = "away with it" },
    { wait = [[vim.api.nvim_get_current_buf() == _G.notes and _G.floats() == 0]], timeout = 10000 },

    -- a word that only looks like an id
    { input = "<RightMouse><6,2><RightRelease><6,2>", note = "right click on and/or" },
    { wait = [[_G.at("Tasks") ~= nil]], timeout = 10000 },
    { lua = [[_G.click("Tasks")]] },
    { wait = [[_G.at("Task from this line") ~= nil]], timeout = 10000 },
    { expect = [[_G.at("Open task") == nil]], note = "and/or is no task" },
    { lua = [[_G.click("Task from this line")]] },
    {
      wait = [[_G.title() == "keep and/or drop it"]],
      timeout = 10000,
      note = "the line clicked, not the one before",
    },
    { keys = "<Esc>:bwipeout!<CR>" },
    { wait = [[vim.api.nvim_get_current_buf() == _G.notes and _G.floats() == 0]], timeout = 10000 },

    -- a selection
    { keys = "ggVj", note = "two lines selected" },
    { input = "<RightMouse><2,1><RightRelease><2,1>", note = "right click inside the selection" },
    { wait = [[_G.at("Tasks") ~= nil]], timeout = 10000 },
    { lua = [[_G.click("Tasks")]] },
    {
      wait = [[_G.at("Task from the selection") ~= nil]],
      timeout = 10000,
      note = "now it names the selection",
    },
    { lua = [[_G.click("Task from the selection")]] },
    {
      wait = [[_G.title() == "First thing to do"]],
      timeout = 10000,
      note = "the form has the first line as title",
    },
    {
      expect = [[_G.form_text():find("L1-L2", 1, true) ~= nil or _G.form_text():find("1-2", 1, true) ~= nil]],
      note = "and both lines as its source",
    },
    { keys = "<Esc>:bwipeout!<CR>" },
    { wait = [[vim.api.nvim_get_current_buf() == _G.notes and _G.floats() == 0]], timeout = 10000 },

    -- a task id
    { input = "<RightMouse><10,1><RightRelease><10,1>", note = "right click on the task id" },
    { wait = [[_G.at("Tasks") ~= nil]], timeout = 10000 },
    { lua = [[_G.click("Tasks")]] },
    {
      wait = [[_G.at("Open task lib.nvim/known-task") ~= nil]],
      timeout = 10000,
      note = "the task under the pointer can be opened",
    },
    { lua = [[_G.click("Open task lib.nvim/known-task")]] },
    {
      wait = [[vim.fs.normalize(vim.api.nvim_buf_get_name(0)):find("lib.nvim/ROADMAP/tasks/known-task.md", 1, true) ~= nil]],
      timeout = 10000,
      note = "its file is open",
    },
    { expect = [[_G.floats() == 0]], note = "the menu is gone" },

    -- switched off
    {
      lua = [[require("tasks_nvim").setup({ vault = _G.root, integrations = { ui_menu = false } })
      vim.api.nvim_set_current_buf(_G.notes)]],
      note = "integrations.ui_menu = false",
    },
    { input = "<RightMouse><10,1><RightRelease><10,1>" },
    { wait = [[_G.at("Save") ~= nil]], timeout = 10000, note = "the menu opens" },
    { expect = [[_G.at("Tasks") == nil]], note = "without the entry" },
    { expect = [[vim.v.errmsg == ""]], note = "no error" },
  },
  judge = {},
  manual = {},
}
