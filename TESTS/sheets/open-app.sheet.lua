-- `:Tasks open --desktop` and `--web` in the command line, and the question after a task made from marked lines, asked by the
-- real dialog: against a hub.json that names this editor as the running tasks-desktop, and a tasks-web folder with a blank
-- and an umlaut in its path. The address that would go to the browser is recorded: no browser and no app is started here.
-- tasks_open_app_spec.lua holds the address and the option word by word, with the question as a stub.
return {
  id = "tasks.open-app",
  feature = "tasks.open-app",
  task = "tasks.nvim/handabnahmen-als-testblaetter-anlegen-analyse-2026-12-12",
  title = "tasks.nvim: :Tasks open --desktop and --web, and the question whether to open a task made from marked lines",
  engine = "rpc",
  prompts = "real",
  sizes = { { rows = 30, cols = 120 } },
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
      H.write(_G.root .. "/lib.nvim/ROADMAP/tasks/known-task.md",
        "---\ntitle: Known task\nstatus: open\n---\n\n## Kontext\n\nHere.\n")
      _G.web = H.tmpdir() .. "/tasks web \195\164"
      H.write(_G.web .. "/tasks.html", "<!doctype html>")
      vim.env.NVIM_MACHINE_ROLE = "" -- the workstation has a rule of its own
      vim.env.TASKS_DESKTOP_CONFIG_DIR = H.tmpdir()
      local hub = vim.env.TASKS_DESKTOP_CONFIG_DIR .. "/hub.json"
      _G.hub_on = function()
        H.write(hub, vim.json.encode({ app = "tasks-desktop", port = 17615, pid = vim.uv.os_getpid(), version = "0", instance = "ab" }))
      end
      _G.hub_off = function() os.remove(hub) end
      _G.setup = function(open_after)
        require("tasks_nvim").setup({ vault = _G.root, open = { web_dir = _G.web }, new = { open_after = open_after } })
      end
      _G.opened = {}
      require("tasks_nvim.open_app").opener = function(url) table.insert(_G.opened, url) return true end
      _G.said = function(text) return vim.fn.execute("messages"):find(text, 1, true) ~= nil end
      _G.fresh = function() _G.opened = {}; vim.cmd("messages clear"); vim.v.errmsg = "" end
      -- the last address opened, when it was the only one
      _G.only = function() return #_G.opened == 1 and _G.opened[1] or nil end
      _G.task = function(slug) return vim.uv.fs_stat(_G.root .. "/lib.nvim/ROADMAP/tasks/" .. slug .. ".md") ~= nil end
      _G.notes = H.tmpdir() .. "/notes.txt"
      H.write(_G.notes, "first line\nsecond line\nthird line\n")
      _G.setup("ask")]],
      note = "a fixture vault, a tasks-web folder, no tasks-desktop yet; the browser is a list",
    },

    -- tasks-desktop is not running
    { input = ":Tasks open lib.nvim/known-task --desktop<CR>" },
    {
      wait = [[_G.said("tasks-desktop is not running") and _G.said("--web")]],
      timeout = 10000,
      note = "it says that tasks-desktop is not running, and names --web",
    },
    { expect = [[#_G.opened == 0]], note = "nothing is opened" },

    -- it runs
    { lua = [[_G.fresh(); _G.hub_on()]], note = "tasks-desktop runs on port 17615" },
    { input = ":Tasks open lib.nvim/known-task --desktop<CR>" },
    {
      wait = [[_G.only() == "http://127.0.0.1:17615/#task=lib.nvim%2Fknown-task"]],
      timeout = 10000,
      note = "the page of that task on its port",
    },

    -- tasks-web
    { lua = [[_G.fresh()]] },
    { input = ":Tasks open lib.nvim/known-task --web<CR>" },
    { wait = [[#_G.opened == 1]], timeout = 10000 },
    {
      expect = [[_G.only():find("^file:///") ~= nil and vim.endswith(_G.only(), "/tasks%20web%20%C3%A4/tasks.html#task=lib.nvim%2Fknown-task")]],
      note = "the page of the folder, the blank and the umlaut escaped",
    },
    {
      expect = [[vim.fn.has("win32") == 0 or _G.only():find("^file:///%a:/") ~= nil]],
      note = "on Windows with the letter of the drive",
    },

    -- without an id
    { lua = [[_G.fresh(); vim.cmd.edit(_G.root .. "/lib.nvim/ROADMAP/tasks/known-task.md")]] },
    { input = ":Tasks open --desktop<CR>" },
    {
      wait = [[_G.only() == "http://127.0.0.1:17615/#task=lib.nvim%2Fknown-task"]],
      timeout = 10000,
      note = "in the buffer of a task it is that task",
    },

    -- the question after a task from marked lines
    { lua = [[_G.fresh(); vim.cmd.edit(_G.notes)]] },
    { input = "ggVj:Tasks new lib.nvim Said no<CR>" },
    { prompt = "confirm", timeout = 15000, note = "it asks" },
    { input = "n" },
    { wait = [[_G.task("said-no") and _G.said("created lib.nvim/said-no")]], timeout = 10000 },
    { expect = [[#_G.opened == 0]], note = "n: the task is there, nothing is opened" },
    { lua = [[_G.fresh(); vim.cmd.edit(_G.notes)]] },
    { input = "ggVj:Tasks new lib.nvim Said yes<CR>" },
    { prompt = "confirm", timeout = 15000 },
    { input = "y" },
    {
      wait = [[_G.task("said-yes") and _G.only() == "http://127.0.0.1:17615/#task=lib.nvim%2Fsaid-yes"]],
      timeout = 10000,
      note = "y: it is opened",
    },

    -- the same through the form (no area given)
    { lua = [[_G.fresh(); vim.cmd.edit(_G.notes)]] },
    { input = "ggVj:Tasks new<CR>" },
    { wait = [[vim.b.tasks_form_mode ~= nil]], timeout = 10000, note = "the form" },
    {
      lua = [[for i, line in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
        local value = ({ Area = "lib.nvim", Title = "From the form" })[line:match("^(%a+):") or ""]
        if value then vim.api.nvim_buf_set_lines(0, i - 1, i, false, { line:match("^%a+:") .. " " .. value }) end
      end
      _G.attach = function()
        for _, win in ipairs(vim.api.nvim_list_wins()) do
          local text = table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false), " ")
          if text:find("Attach assets", 1, true) then return true end
        end
        return false
      end]],
    },
    { input = "<C-s>" },
    { wait = [[_G.attach()]], timeout = 10000 },
    { input = "<CR>", note = "no attachments" },
    { prompt = "confirm", timeout = 15000, note = "the form asks too" },
    { input = "y" },
    {
      wait = [[_G.only() == "http://127.0.0.1:17615/#task=lib.nvim%2Ffrom-the-form"]],
      timeout = 10000,
    },

    -- without tasks-desktop the question names tasks-web
    { lua = [[_G.fresh(); _G.hub_off(); vim.cmd.edit(_G.notes)]] },
    { input = "ggVj:Tasks new lib.nvim On the web<CR>" },
    { prompt = "confirm", timeout = 15000 },
    { input = "y" },
    {
      wait = [[_G.only() ~= nil and vim.endswith(_G.only(), "tasks.html#task=lib.nvim%2Fon-the-web")]],
      timeout = 10000,
      note = "without tasks-desktop it is tasks-web",
    },

    -- always and never
    { lua = [[_G.fresh(); _G.hub_on(); _G.setup("always"); vim.cmd.edit(_G.notes)]] },
    { input = "ggVj:Tasks new lib.nvim Always<CR>" },
    {
      wait = [[_G.only() == "http://127.0.0.1:17615/#task=lib.nvim%2Falways"]],
      timeout = 10000,
      note = "open_after = always: opened without a question",
    },
    { lua = [[_G.fresh(); _G.setup("never"); vim.cmd.edit(_G.notes)]] },
    { input = "ggVj:Tasks new lib.nvim Never<CR>" },
    { wait = [[_G.said("created lib.nvim/never")]], timeout = 10000 },
    { expect = [[_G.task("never") and #_G.opened == 0]], note = "open_after = never: neither" },
    { expect = [[vim.v.errmsg == ""]], note = "no error" },
  },
  judge = {},
  manual = {
    "Once with the real tasks-desktop and tasks-web: the page shows the task alone, without a sign-in",
  },
}
