-- Live check of the commands that write task files: `:Tasks set`, `touches`, `folderize`, `done`, `index` and
-- `time add|end`, typed in a real editor against a fixture vault in a temp folder (never a real one). What it looks at
-- besides the files: a buffer of the task, once unchanged (it follows) and once with unsaved text (nothing of it is
-- lost, and it is said).
return {
  id = "tasks.write-commands",
  title = "tasks.nvim: :Tasks set, touches, folderize, done, index and time write the files, and leave unsaved text alone",
  feature = "tasks.write-commands",
  engine = "rpc",
  sizes = { { rows = 30, cols = 120 } },
  steps = {
    {
      lua = [[vim.opt.shortmess:append("I"); vim.o.ruler = false; vim.o.showcmd = false; vim.o.swapfile = false
      -- no Markdown ftplugin: reloading its buffer runs a `silent! nunmap`, which leaves E31 in v:errmsg
      vim.cmd("filetype plugin off")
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
      F.task(H, _G.root, "lib.nvim", "alpha", F.meta("Alpha feature", "open", { { "kind", "feature" }, { "prio", "3" } }))
      F.task(H, _G.root, "lib.nvim", "beta", F.meta("Beta bug", "open", { { "kind", "bug" }, { "prio", "2" } }))
      require("tasks_nvim").setup({ vault = _G.root, next = { popup = false } })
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
      _G.asks = function(text)
        return vim.api.nvim_win_get_config(0).relative ~= ""
          and table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n"):find(text, 1, true) ~= nil
      end
      _G.today = os.date("%Y-%m-%d")
      _G.alpha = "lib.nvim/ROADMAP/tasks/alpha.md"
      _G.beta = "lib.nvim/ROADMAP/tasks/beta.md"]],
      note = "a fixture vault with two tasks; messages recorded",
    },

    { keys = ":Tasks index lib.nvim<CR>" },
    {
      expect = [[_G.has("lib.nvim/ROADMAP/TASKS.md", "Beta bug")]],
      note = "index writes TASKS.md",
    },

    {
      lua = [[vim.cmd.edit(_G.root .. "/" .. _G.alpha)]],
      note = "the first task is open, unchanged",
    },
    { keys = ":Tasks set lib.nvim/alpha prio=1 status=doing<CR>" },
    {
      expect = [[_G.has(_G.alpha, "prio: 1") and _G.has(_G.alpha, "status: doing") and _G.has(_G.alpha, "A summary line.")]],
      note = "set writes the two fields and keeps the text",
    },
    {
      wait = [[table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n"):find("prio: 1", 1, true) ~= nil]],
      timeout = 5000,
      note = "the open buffer shows it",
    },
    { keys = ":Tasks set lib.nvim/alpha prio=9<CR>" },
    {
      expect = [[_G.has(_G.alpha, "prio: 1") and _G.heard("prio")]],
      note = "a wrong value is refused, the file stays",
    },

    { keys = ":Tasks folderize lib.nvim/alpha<CR>" },
    {
      expect = [[_G.has("lib.nvim/ROADMAP/tasks/alpha/alpha.md", "A summary line.") and _G.text(_G.alpha) == nil]],
      note = "folderize moves the file into a folder of its own",
    },
    {
      expect = [[vim.fs.normalize(vim.api.nvim_buf_get_name(0)):find("tasks/alpha/alpha.md", 1, true) ~= nil]],
      note = "and the window follows it",
    },

    { keys = ":Tasks done lib.nvim/alpha<CR>" },
    { wait = [[_G.asks("Finish task lib.nvim/alpha?")]], timeout = 5000, note = "done asks first" },
    { keys = "<CR>", note = "the focused answer" },
    {
      wait = [[_G.heard("the task stays open")]],
      timeout = 5000,
      note = "is No",
    },
    { expect = [[_G.text("lib.nvim/ROADMAP/tasks/alpha/alpha.md") ~= nil]] },

    { lua = [[vim.cmd.edit(_G.root .. "/" .. _G.beta)]], note = "the second task is open" },
    { keys = "Gomy unsaved note<Esc>", note = "with text that is not saved" },
    { keys = ":Tasks set lib.nvim/beta prio=1<CR>" },
    {
      expect = [[_G.has(_G.beta, "prio: 1") and vim.bo.modified and vim.api.nvim_get_current_line() == "my unsaved note"]],
      note = "set writes the file and leaves the unsaved text in the buffer",
    },
    { keys = ":Tasks done lib.nvim/beta<CR>" },
    { wait = [[_G.asks("Finish task lib.nvim/beta?")]], timeout = 5000 },
    { keys = "y", note = "yes" },
    {
      wait = [[_G.has("lib.nvim/Backlog/TASKS/" .. _G.today .. "_beta.md", "status: done")]],
      timeout = 5000,
      note = "the file is in the Backlog",
    },
    {
      expect = [[_G.text(_G.beta) == nil and _G.has("lib.nvim/Backlog/README.md", "beta")]],
      note = "gone from the open tasks, with its row in the Backlog index",
    },
    {
      expect = [[vim.bo.modified and vim.api.nvim_get_current_line() == "my unsaved note" and _G.heard("has unsaved changes and still points at")]],
      note = "the unsaved text is still there, and that is said",
    },
    { keys = ":enew!<CR>" },

    { keys = ":Tasks time add lib.nvim 09:00-10:30 work Report --date=today<CR>" },
    {
      expect = [[_G.has("lib.nvim/TIME/" .. _G.today .. ".md", "09:00") and _G.has("lib.nvim/TIME/" .. _G.today .. ".md", "Report")]],
      note = "time add writes the entry into the file of the day",
    },
    { keys = ":Tasks time add lib.nvim 00:05- work Open one --date=today<CR>" },
    { keys = ":Tasks time end lib.nvim --time=23:59<CR>" },
    {
      expect = [[_G.has("lib.nvim/TIME/" .. _G.today .. ".md", "00:05-23:59") and _G.has("lib.nvim/TIME/" .. _G.today .. ".md", "09:00-10:30")]],
      note = "time end closes the open one only",
    },
    { expect = [[vim.v.errmsg == ""]], note = "no error" },
  },
}
