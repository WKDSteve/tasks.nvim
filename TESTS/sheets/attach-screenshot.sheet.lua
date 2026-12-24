-- "Attach a screenshot" of the dashboard (`ga`; `<M-i>` in the prompt): the clipboard program of the platform is asked
-- in the background, the editor does not wait for it. The programs are recording stand-ins (`fakes`) without an image,
-- so the sheet sees the longer way: the clipboard has nothing, then the newest screenshot of the folder is attached,
-- the task becomes a folder task and the list stays open on it. The dashboard is the lib.nvim one (`backend = "kit"`),
-- so no snacks.nvim is needed; the snacks one and a clipboard with an image are in tasks_dash_refresh_spec.
-- A fixture vault in a temp folder (never a real vault).
return {
  id = "tasks.attach-screenshot",
  feature = "tasks.attach-screenshot",
  task = "tasks.nvim/attach-screenshot-dashboard-ga-formular-wartet-synchron-auf",
  title = "tasks.nvim: attach a screenshot from the dashboard asks the clipboard program without waiting for it",
  engine = "rpc",
  sizes = { { rows = 24, cols = 120 } },
  fakes = { "powershell", "pngpaste", "wl-paste", "xclip" },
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
      F.task(H, _G.root, "lib.nvim", "show-the-bug", F.meta("Show the bug", "open"))
      _G.shots = H.tmpdir()
      H.write(_G.shots .. "/Screenshot 1.png", "not a real image, only its name counts")
      require("tasks_nvim").setup({
        vault = _G.root,
        dashboard = { backend = "kit" },
        attach = { screenshot_dirs = { _G.shots } },
      })
      -- which attach calls came back before the clipboard program had answered
      _G.returned_first = {}
      local cmd = require("tasks_nvim.ui.cmd")
      local attach = cmd.attach_screenshot
      cmd.attach_screenshot = function(id, opts, on_done)
        local answered = false
        attach(id, opts, function(...)
          answered = true
          on_done(...)
        end)
        table.insert(_G.returned_first, not answered)
      end
      _G.said = function(text) return vim.fn.execute("messages"):find(text, 1, true) ~= nil end
      _G.on_screen = function(text)
        for _, win in ipairs(vim.api.nvim_list_wins()) do
          local lines = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false)
          if vim.api.nvim_win_get_config(win).relative ~= "" and table.concat(lines, "\n"):find(text, 1, true) then
            return true
          end
        end
        return false
      end
      _G.calls = function()
        local fp, out = require("testing.fake_programs"), {}
        for _, p in ipairs({ "powershell", "pngpaste", "wl-paste", "xclip" }) do
          for _, c in ipairs(fp.read(vim.env.TESTING_FAKES, p)) do
            out[#out + 1] = c
          end
        end
        return out
      end]],
      note = "a fixture vault with the task lib.nvim/show-the-bug",
    },
    {
      lua = [[if vim.fn.has("win32") == 1 then
        local path = vim.fn.getcwd() .. "/TESTS/sheets/fixtures/windows_stand_in_argv.lua"
        assert(load(table.concat(vim.fn.readfile(path), "\n"), "=windows stand-in argv"))({ "powershell" })
      end]],
      note = "Windows: powershell.exe reaches the stand-in by its bare name",
    },
    { keys = ":Tasks list<CR>", note = "the dashboard" },
    { wait = [[_G.on_screen("Show the bug")]], timeout = 30000, note = "it shows the task" },
    { input = "<M-i>", note = "attach a screenshot to the task under the cursor" },
    {
      wait = [[#_G.calls() == 1]],
      timeout = 10000,
      note = "one clipboard program was asked",
    },
    {
      wait = [[_G.said("attached lib.nvim/show-the-bug")]],
      timeout = 10000,
      note = "it had no image: the newest screenshot is attached",
    },
    {
      expect = [[#_G.returned_first == 1 and _G.returned_first[1] == true]],
      note = "the key returned before the clipboard program had answered",
    },
    {
      expect = [[vim.fn.isdirectory(_G.root .. "/lib.nvim/ROADMAP/tasks/show-the-bug/assets/screenshots") == 1]],
      note = "the task is a folder task with the screenshot in assets/screenshots/",
    },
    { expect = [[_G.on_screen("Show the bug")]], note = "the dashboard is still open" },
    { expect = [[#_G.calls() == 1]], note = "and the program was asked once" },
  },
  judge = {},
  manual = {
    "Once in the real editor: copy a screenshot, press ga in the dashboard and move the cursor at once: it moves without a pause, then the message names the attached PNG",
  },
}
