-- `<C-e>` in the form of `:Tasks new` without emojis.nvim: the cursor goes to the `Icon:` line, a note says what to type, and
-- the line keeps its value. With the plugin: form-icon.sheet.lua.
return {
  id = "tasks.form-icon-missing",
  task = "tasks.nvim/handabnahmen-als-testblaetter-anlegen-analyse-2026-12-12",
  title = "tasks.nvim: <C-e> in the task form without emojis.nvim goes to the Icon line and says so",
  engine = "rpc",
  sizes = { { rows = 40, cols = 120 } },
  steps = {
    {
      lua = [[vim.opt.shortmess:append("I"); vim.o.ruler = false; vim.o.showcmd = false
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
      require("tasks_nvim").setup({ vault = _G.root, new = { open_after = "never" } })
      -- the line of the form that starts with `<name>:`, and its number
      _G.line_of = function(name)
        for i, line in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
          if vim.startswith(line, name .. ":") then return line, i end
        end
      end
      _G.fill = function(name, value)
        local _, i = _G.line_of(name)
        vim.api.nvim_buf_set_lines(0, i - 1, i, false, { name .. ": " .. value })
      end
      _G.in_form = function() return vim.b.tasks_form_mode ~= nil end
      _G.tasks = function() return vim.fn.glob(_G.root .. "/lib.nvim/ROADMAP/tasks/*.md", false, true) end]],
      note = "a fixture vault",
    },
    { keys = ":Tasks new<CR>", note = "the form of a new task" },
    { wait = [[_G.in_form()]], timeout = 10000, note = "the form is open" },
    { expect = [[not pcall(require, "emojis")]], note = "emojis.nvim is not there" },
    {
      lua = [[_G.fill("Icon", "idea"); vim.api.nvim_win_set_cursor(0, { 1, 0 })]],
      note = "an old icon, the cursor elsewhere",
    },
    { keys = "<C-e>" },
    {
      wait = [[vim.fn.line(".") == select(2, _G.line_of("Icon"))]],
      note = "the cursor is on the Icon line",
    },
    {
      wait = [[vim.fn.execute("messages"):find("emojis.nvim is not installed", 1, true) ~= nil]],
      note = "the note says why",
    },
    {
      expect = [[_G.in_form() and _G.line_of("Icon") == "Icon: idea"]],
      note = "the form is as it was",
    },
  },
  judge = {},
  manual = {},
}
