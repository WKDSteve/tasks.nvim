-- `<C-e>` in the form of `:Tasks new` with the real emojis.nvim: its insert picker writes the chosen emoji into the `Icon:`
-- line, over an old value, and `<C-s>` writes it into the task, where `tasks show` names it. An icon that is none and a cover outside `assets/` are
-- refused at the top of the form, and nothing is made.
-- The picker runs on Neovim's own list (`picker.engine = "select"`): which finder draws the list is a matter of emojis.nvim.
-- form-icon-missing.sheet.lua is the same key without the plugin.
return {
  id = "tasks.form-icon",
  feature = "tasks.form-icon",
  task = "tasks.nvim/handabnahmen-als-testblaetter-anlegen-analyse-2026-12-12",
  title = "tasks.nvim: <C-e> in the task form takes the icon from the picker of emojis.nvim",
  engine = "rpc",
  prompts = "real",
  sizes = { { rows = 40, cols = 120 } },
  requires = {
    {
      -- not a dependency of the specs: only this sheet puts it on the runtimepath (CI: .deps/, a checkout: next to it;
      -- `$REPOS_DIR` of the machine does not reach a spec, TESTS/isolate.lua)
      lua = [[(function()
        local places = { vim.fn.getcwd() .. "/.deps", vim.fs.dirname(vim.fn.getcwd()), vim.env.REPOS_DIR }
        for _, place in pairs(places) do
          local dir = vim.fs.normalize(place) .. "/emojis.nvim"
          if vim.uv.fs_stat(dir .. "/lua/emojis") then
            vim.opt.runtimepath:append(dir)
            break
          end
        end
        return (pcall(require, "emojis"))
      end)()]],
      reason = "needs emojis.nvim (.deps/emojis.nvim or $REPOS_DIR/emojis.nvim)",
    },
  },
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
    {
      lua = [[require("emojis").setup({ picker = { engine = "select" } })
      _G.fill("Area", "lib.nvim")
      _G.fill("Title", "With an icon")
      _G.fill("Icon", "idea")
      local picks = require("emojis.picker").entries(require("emojis.config").get().picks, vim.api.nvim_get_current_buf())
      _G.want, _G.first = picks[2][1], picks[1][1]
      assert(_G.want ~= _G.first)]],
      note = "area, title and an old icon; the second entry of the picker is the one to take",
    },
    { input = "<C-e>", note = "the picker of emojis.nvim asks" },
    { input = "2<CR>", note = "the second entry" },
    {
      wait = [[_G.line_of("Icon") == "Icon: " .. _G.want]],
      timeout = 10000,
      note = "the emoji is in the line, the old value is gone",
    },
    {
      expect = [[_G.in_form() and vim.fn.line(".") == select(2, _G.line_of("Icon"))]],
      note = "the cursor is in the form, on that line",
    },

    -- refused: nothing is made
    {
      lua = [[_G.picked = _G.line_of("Icon"); _G.fill("Icon", "rocket")]],
      note = "a word that is no icon",
    },
    { keys = "<C-s>" },
    {
      wait = [[vim.fn.getline(1):find("^!") ~= nil and table.concat(vim.fn.getline(1, 5), " "):find("unknown icon 'rocket'", 1, true) ~= nil]],
      timeout = 10000,
      note = "the first line of the form names it",
    },
    { expect = [[#_G.tasks() == 0]], note = "no task" },
    {
      lua = [[_G.fill("Icon", (_G.picked:gsub("^Icon: ", ""))); _G.fill("Cover", "x.png")]],
      note = "a cover outside assets/",
    },
    { keys = "<C-s>" },
    {
      wait = [[(function()
        local top = table.concat(vim.fn.getline(1, 5), " ")
        return top:find("^!") ~= nil and top:lower():find("cover", 1, true) ~= nil and not top:find("rocket", 1, true)
      end)()]],
      timeout = 10000,
      note = "the report is about the cover now",
    },
    { expect = [[#_G.tasks() == 0]], note = "still no task" },

    { lua = [[_G.fill("Cover", "")]] },
    { keys = "<C-s>" },
    {
      wait = [[(function()
        for _, win in ipairs(vim.api.nvim_list_wins()) do
          local text = table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false), " ")
          if text:find("Attach assets", 1, true) then return true end
        end
      end)()]],
      timeout = 10000,
      note = "the form is taken; it asks for attachments",
    },
    { keys = "<CR>", note = "no attachments (the answer in front)" },
    { wait = [[#_G.tasks() == 1]], timeout = 10000, note = "the task is made" },
    {
      expect = [[(function()
        for _, line in ipairs(vim.fn.readfile(_G.tasks()[1])) do
          local value = line:match("^icon:%s*(.-)%s*$")
          if value then return (value:gsub("%p", "")) == _G.want end
        end
      end)()]],
      note = "with the emoji as its icon",
    },
    {
      -- the entry of the shell command (`scripts/tasks.lua` hands its arguments to it)
      lua = [[local out = {}
      local io = { out = function(s) out[#out + 1] = s end, err = function(s) out[#out + 1] = s end }
      local id = "lib.nvim/" .. vim.fn.fnamemodify(_G.tasks()[1], ":t:r")
      _G.code = require("tasks_nvim.cli").run({ "show", id, "--vault=" .. _G.root }, io)
      _G.shown = vim.split(table.concat(out), "\n")]],
      note = "tasks show <id>",
    },
    {
      expect = [[_G.code == 0 and vim.tbl_contains(_G.shown, "icon: " .. _G.want .. " (emoji)")]],
      note = "it names the icon and what kind it is",
    },
  },
  judge = {},
  manual = {},
}
