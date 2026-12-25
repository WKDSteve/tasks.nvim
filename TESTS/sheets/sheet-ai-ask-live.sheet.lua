-- TESTS/sheets/sheet-ai-ask-live.sheet.lua -- a live sheet (testing.nvim, docs/SHEETS.md "Live sheets"): `:Tasks sheet-ai
-- ask` against a real model through ai.nvim. A hand-over goes out only after the person said yes, the answer stands
-- below the marker line, `accept` hands exactly the answered sheet on, and `bug` makes the answered bug task.
-- The hand-over documents are short ones of the sheet's own (they ask for one fixed answer), and testing.nvim's command
-- line, which builds them and writes the sheet, is a stand-in: what is live here is the model. A fixture vault in a temp
-- folder.
-- Runs only with:  testing sheets run --live --sheet tasks.sheet-ai-ask-live
-- (ANTHROPIC_API_KEY set; never on CI, a skip without --live or without the key; ai.nvim beside this checkout)
return {
  id = "tasks.sheet-ai-ask-live",
  title = "Live: :Tasks sheet-ai ask asks first, puts the answer of a real model below the marker, accept and bug take it",
  task = "tasks.nvim/sheet-ai-ask-einmal-gegen-ein-echtes-modell-laufen-lassen",
  engine = "rpc",
  sizes = { { rows = 40, cols = 140 } },
  live = {
    env = { "ANTHROPIC_API_KEY" },
    hosts = { "api.anthropic.com" },
    cost = "two short requests on claude-haiku-4-5: less than a cent",
  },
  requires = {
    {
      lua = [[(function()
        local places = { vim.fn.getcwd() .. "/.deps", vim.fs.dirname(vim.fn.getcwd()), vim.env.REPOS_DIR }
        for _, place in pairs(places) do
          local dir = vim.fs.normalize(place) .. "/ai.nvim"
          if vim.uv.fs_stat(dir .. "/lua/ai") then
            vim.opt.runtimepath:append(dir)
            break
          end
        end
        return (pcall(require, "ai"))
      end)()]],
      reason = "needs ai.nvim (.deps/ai.nvim or $REPOS_DIR/ai.nvim)",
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
      F.task(H, _G.root, "lib.nvim", "live", F.meta("Live", "open"), "\nA live check.\n")
      require("tasks_nvim").setup({
        vault = _G.root,
        -- never started, the stand-in below answers for it; it only has to be there
        sheet_run = { testing_cli = vim.fn.getcwd() .. "/scripts/tasks.lua" },
      })
      require("ai").setup({
        provider = "claude",
        model = "claude-haiku-4-5",
        keymaps = { enable = false },
        completion = { enable = false },
      })]],
      note = "a fixture vault with the live check lib.nvim/live, ai.nvim with claude",
    },
    {
      lua = [==[local head = "This checks a text format. Answer with exactly the following block, unchanged, and nothing else:\n\n"
      _G.sheet = 'return { id = "demo.ping", title = "Ping", steps = { { expect = "1 == 1" } } }'
      local docs = {
        draft = head .. "```lua\n" .. _G.sheet .. "\n```\n",
        explain = head .. "```task\ntitle: Ping answers twice\nsummary: One request gives two answers.\n```\n",
      }
      local real = vim.system
      vim.system = function(argv, opts, on_exit)
        if not vim.tbl_contains(argv, "sheets") then
          return real(argv, opts, on_exit)
        end
        local out = ""
        for step, doc in pairs(docs) do
          if vim.tbl_contains(argv, step) then out = doc end
        end
        for i, arg in ipairs(argv) do
          if arg == "--from" then
            _G.accepted = table.concat(vim.fn.readfile(argv[i + 1]), "\n")
            out = "written: TESTS/sheets/demo.ping.sheet.lua\n"
          end
        end
        local res = { code = 0, signal = 0, stdout = out, stderr = "" }
        vim.schedule(function() if on_exit then on_exit(res) end end)
        return { wait = function() return res end, kill = function() end }
      end
      _G.below = function()
        local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
        for i, line in ipairs(lines) do
          if line:find("^<!%-%- Paste the AI's answer below this line") then
            return vim.trim(table.concat(vim.list_slice(lines, i + 1), "\n"))
          end
        end
        error("no marker line", 0)
      end
      _G.handed = function(step) return vim.api.nvim_buf_get_name(0):find("tasks://sheet-ai/" .. step, 1, true) ~= nil end
      _G.said = function(text) return vim.fn.execute("messages"):find(text, 1, true) ~= nil end
      _G.asks = function(text)
        for _, win in ipairs(vim.api.nvim_list_wins()) do
          if vim.api.nvim_win_get_config(win).relative ~= "" then
            local lines = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false)
            if table.concat(lines, "\n"):find(text, 1, true) then return true end
          end
        end
        return false
      end
      _G.bugs = function() return vim.fn.glob(_G.root .. "/lib.nvim/ROADMAP/tasks/ping-answers-twice*.md", false, true) end
      -- the answer, or what went wrong instead: an error of the model ends the wait with its own words
      _G.answered = function()
        if _G.said("answered, read it") then return true end
        local failed = vim.fn.execute("messages"):match("sheet%-ai ask: [^\n]*")
        for line in vim.fn.execute("messages"):gmatch("sheet%-ai ask: [^\n]*") do failed = line end
        if failed and not failed:find("waiting for the answer", 1, true) then error(failed, 0) end
        return false
      end]==],
      note = "a stand-in for testing.nvim's command line; every other program starts as it is",
    },

    -- draft, ask, accept
    { keys = ":Tasks sheet-ai draft lib.nvim/live<CR>", note = "the hand-over for a sheet" },
    { wait = [[_G.handed("draft")]], timeout = 10000, note = "its buffer is open" },
    { keys = ":Tasks sheet-ai ask<CR>" },
    { wait = [[_G.asks("to the AI?")]], timeout = 10000, note = "it asks before anything is sent" },
    { keys = "n", note = "no" },
    {
      expect = [[_G.below() == "" and not _G.said("waiting for the answer")]],
      note = "nothing was sent, nothing written",
    },
    { keys = ":Tasks sheet-ai ask<CR>" },
    { wait = [[_G.asks("to the AI?")]], timeout = 10000, note = "it asks again" },
    { keys = "y", note = "yes" },
    { wait = [[_G.answered()]], timeout = 120000, note = "the model answered" },
    {
      expect = [[_G.below():find(_G.sheet, 1, true) ~= nil or error("the answer: " .. _G.below(), 0)]],
      note = "the answer stands below the marker line",
    },
    { keys = ":Tasks sheet-ai accept<CR>" },
    {
      wait = [[_G.asks("demo.ping")]],
      timeout = 10000,
      note = "the whole sheet is shown before it is written",
    },
    { expect = [[_G.accepted == nil]], note = "not handed on yet" },
    { keys = "y", note = "yes" },
    {
      wait = [[_G.accepted ~= nil and _G.accepted:find(_G.sheet, 1, true) ~= nil]],
      timeout = 10000,
      note = "exactly this sheet goes to `testing sheets accept`",
    },

    -- explain, ask, bug
    { lua = [[vim.cmd("messages clear")]] },
    { keys = ":Tasks sheet-ai explain lib.nvim/live<CR>", note = "the hand-over for a red sheet" },
    { wait = [[_G.handed("explain")]], timeout = 10000, note = "its buffer is open" },
    { keys = ":Tasks sheet-ai ask<CR>" },
    { wait = [[_G.asks("to the AI?")]], timeout = 10000 },
    { keys = "y", note = "yes" },
    { wait = [[_G.answered()]], timeout = 120000, note = "the model answered" },
    { keys = ":Tasks sheet-ai bug<CR>" },
    {
      wait = [[_G.asks("Ping answers twice")]],
      timeout = 10000,
      note = "it asks before the task is made",
    },
    { expect = [[#_G.bugs() == 0]], note = "no task yet" },
    { keys = "y", note = "yes" },
    { wait = [[#_G.bugs() == 1]], timeout = 10000, note = "the bug task is there" },
    {
      expect = [[(function()
        local text = table.concat(vim.fn.readfile(_G.bugs()[1]), "\n")
        return text:find("kind: bug", 1, true) ~= nil and text:find("One request gives two answers.", 1, true) ~= nil
          and text:find("lib.nvim/live", 1, true) ~= nil
      end)()]],
      note = "a bug, with the summary, naming the live check it came from",
    },
  },
}
