-- Live check of the commands that show a list or a file and work from it: `:Tasks order` with `J` `K` `v` `r` `<CR>`,
-- `touches`, `template`, `open`, `activity`, `web` and `:TasksVault open`, typed in a real editor against a fixture
-- vault in a temp folder (never a real one). The browser is recorded, not opened, and the clipboard is not used.
return {
  id = "tasks.view-commands",
  title = "tasks.nvim: :Tasks order (J K v r <CR>), touches, template, open, activity and web",
  feature = "tasks.view-commands",
  engine = "rpc",
  sizes = { { rows = 30, cols = 120 } },
  steps = {
    {
      lua = [[vim.opt.shortmess:append("I"); vim.o.ruler = false; vim.o.showcmd = false; vim.o.swapfile = false
      if vim.fn.exists("+messagesopt") == 1 then vim.o.messagesopt = "wait:0,history:500" end
      -- no Markdown ftplugin: reloading its buffer runs a `silent! nunmap`, which leaves E31 in v:errmsg
      vim.cmd("filetype plugin off")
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
      F.task(H, _G.root, "lib.nvim", "one", F.meta("The one", "open", { { "kind", "task" }, { "prio", "2" }, { "effort", "S" } }))
      F.task(H, _G.root, "lib.nvim", "two", F.meta("The two", "open", { { "kind", "task" }, { "prio", "2" }, { "effort", "S" } }))
      F.task(H, _G.root, "lib.nvim", "last", F.meta("The last", "open", { { "kind", "task" }, { "prio", "3" }, { "effort", "S" } }))
      H.write(_G.root .. "/lib.nvim/ROADMAP/plans/ship.md",
        "---\ntitle: Ship it\nstatus: planning\nphase_order: [build, check]\n---\n\nText.\n")
      require("tasks_nvim").setup({ vault = _G.root, open = { web_dir = H.tmpdir() } })
      _G.said = {}
      vim.notify = function(msg) table.insert(_G.said, tostring(msg)) end
      _G.heard = function(text) return table.concat(_G.said, "\n"):find(text, 1, true) ~= nil end
      _G.text = function(rel)
        local f = io.open(_G.root .. "/" .. rel, "rb")
        if not f then return nil end
        local t = f:read("*a")
        f:close()
        return t
      end
      _G.has = function(rel, text)
        local t = _G.text(rel)
        return t ~= nil and t:find(text, 1, true) ~= nil
      end
      -- the choice lists and prompts, recorded and answered from a queue (part of the entry's text)
      _G.answers, _G.asked = {}, {}
      vim.ui.select = function(items, opts, on_choice)
        local want = table.remove(_G.answers, 1)
        table.insert(_G.asked, opts and opts.prompt or "")
        for _, item in ipairs(items) do
          local label = opts and opts.format_item and opts.format_item(item) or item
          if want and tostring(label):find(want, 1, true) then return on_choice(item, _) end
        end
        on_choice(nil)
      end
      vim.ui.input = function(opts, on_done)
        table.insert(_G.asked, opts and opts.prompt or "")
        on_done(table.remove(_G.answers, 1))
      end
      _G.shown = function()
        local out = {}
        for _, l in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
          out[#out + 1] = l:match("^%s*%d+  The (%S+)")
        end
        return table.concat(out, " ")
      end
      _G.name = function() return vim.fs.normalize(vim.api.nvim_buf_get_name(0)) end
      _G.opened = {}
      vim.ui.open = function(target) table.insert(_G.opened, target) return nil, "recorded" end
      _G.one = "lib.nvim/ROADMAP/tasks/one.md"]],
      note = "a fixture vault with three tasks and a plan; messages, choices and the browser recorded",
    },

    { keys = ":Tasks order lib.nvim<CR>" },
    {
      expect = [[vim.bo.filetype == "tasks-order" and _G.shown() == "one two last"]],
      note = "the float with the order",
    },
    { keys = "J" },
    {
      expect = [[_G.shown() == "two one last" and vim.api.nvim_get_current_line():find("The one", 1, true) ~= nil]],
      note = "J moves the task down, the cursor goes along",
    },
    { expect = [[_G.has(_G.one, "order: ")]], note = "the place is in the file" },
    { keys = "J" },
    {
      expect = [[_G.shown() == "two one last" and _G.heard("not moved")]],
      note = "not past another prio, and it says so",
    },
    { keys = "K" },
    { expect = [[_G.shown() == "one two last"]], note = "K moves it up again" },
    { keys = "v" },
    { keys = "J" },
    {
      expect = [[_G.heard("counts in the default order only")]],
      note = "v: the quick order, where nothing is moved",
    },
    { keys = "vr" },
    { expect = [[_G.shown() == "one two last"]], note = "back, and read again" },
    { keys = "<CR>" },
    { expect = [[_G.name():find("tasks/one.md", 1, true) ~= nil]], note = "<CR> opens the task" },

    { lua = [[_G.answers = { "lib.nvim/ship", "[write]" }]], note = "tick the plan, then write" },
    { keys = ":Tasks touches<CR>" },
    {
      wait = [[_G.has(_G.one, "touches:") and _G.has(_G.one, "ship")]],
      timeout = 5000,
      note = "touches of the task in the buffer is written",
    },
    {
      lua = [[_G.answers = { "lib.nvim/ship" }; _G.before = _G.text(_G.one)]],
      note = "untick it, then cancel",
    },
    { keys = ":Tasks touches<CR>" },
    { wait = [[#_G.asked == 4]], timeout = 5000 },
    { expect = [[_G.text(_G.one) == _G.before]], note = "cancelled: nothing is written" },
    { lua = [[_G.answers = { "[x] lib.nvim/ship", "[write]" }]], note = "untick it, then write" },
    { keys = ":Tasks touches<CR>" },
    {
      wait = [[not _G.has(_G.one, "touches:") and _G.has(_G.one, "A summary line.")]],
      timeout = 5000,
      note = "the plan was shown as ticked; without one the field goes",
    },

    { keys = ":Tasks template --to=buffer --with-plan<CR>" },
    {
      expect = [[table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n"):find("## Plan", 1, true) ~= nil and vim.bo.buftype ~= ""]],
      note = "the template in a scratch buffer",
    },
    { keys = ":Tasks open las<CR>" },
    {
      expect = [[_G.name():find("tasks/last.md", 1, true) ~= nil]],
      note = "open takes a part of the name",
    },

    { keys = ":Tasks activity week<CR>" },
    { expect = [[vim.api.nvim_win_get_config(0).relative ~= ""]], note = "activity opens a float" },
    { keys = "q" },
    { expect = [[vim.api.nvim_win_get_config(0).relative == ""]], note = "q closes it" },

    { keys = ":Tasks list lib.nvim<CR>" },
    {
      wait = [[vim.api.nvim_win_get_config(0).relative ~= ""]],
      timeout = 5000,
      note = "without snacks: the kit list",
    },
    { keys = "<M-s>" },
    {
      wait = [[not _G.has(_G.one, "status: open") and _G.has("lib.nvim/ROADMAP/tasks/two.md", "status: open")]],
      timeout = 5000,
      note = "<M-s> advances the status of the first task only",
    },
    { keys = "<Esc>" },
    { keys = "<Esc>" },
    {
      wait = [[vim.api.nvim_win_get_config(0).relative == "" and vim.api.nvim_get_mode().mode == "n"]],
      timeout = 5000,
    },

    { keys = ":Tasks web<CR>" },
    {
      expect = [[#_G.opened == 0 and _G.heard("tasks.html")]],
      note = "web without the page says what is missing",
    },
    { expect = [[vim.v.errmsg == ""]], note = "no error" },
  },
}
