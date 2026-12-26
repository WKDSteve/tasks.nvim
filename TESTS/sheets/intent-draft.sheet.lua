-- `:Tasks intent <file>` with a `wkd-intent/1` in mode `ai-draft`: the editor asks before the finding goes to a model,
-- and the form of `:Tasks new` opens with the words of the draft and the facts of the finding. A no opens the form with
-- the finding as it is and asks no model. The AI side is a stand-in in this editor (`package.loaded.ai`, and no
-- ai-desktop is looked for): nothing leaves the machine. A fixture vault in a temp folder.
return {
  id = "tasks.intent-draft",
  task = "tasks.nvim/absicht-editor-vorbefuellung",
  title = "tasks.nvim: an intent in mode ai-draft asks, has the task worded and opens the filled form",
  engine = "rpc",
  sizes = { { rows = 40, cols = 140 } },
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
      _G.prompts = 0
      package.loaded.ai = {
        setup = function() end,
        ask = function(_, done)
          _G.prompts = _G.prompts + 1
          done(true, { text = "<!-- draft:begin -->\n" .. vim.json.encode({
            schema = "tasks-draft/1",
            title = "The parser stops at an empty line",
            area = "testing.nvim",
            effort = "S",
            summary = "An empty line ends the list too early.",
            acceptance = { "A list with an empty line keeps its items" },
          }) .. "\n<!-- draft:end -->" })
        end,
      }
      require("tasks_nvim.ai").ai_desktop = function() return { installed = false, running = false } end
      require("tasks_nvim").setup({ vault = _G.root, ai = true, new = { open_after = "never" } })
      local doc = vim.json.decode(table.concat(vim.fn.readfile("TESTS/intent/tasks.new.json"), "\n"))
      doc.mode = "ai-draft"
      doc.finding.area = "lib.nvim"
      _G.title = doc.finding.title
      _G.file = vim.fs.dirname(_G.root) .. "/finding.json"
      H.write(_G.file, vim.json.encode(doc))
      _G.asks = function()
        for _, win in ipairs(vim.api.nvim_list_wins()) do
          if vim.api.nvim_win_get_config(win).relative ~= "" then
            local text = table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false), " ")
            if text:find("Send the text", 1, true) then return true end
          end
        end
        return false
      end
      _G.shows = function(text)
        return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n"):find(text, 1, true) ~= nil
      end
      _G.made = function() return #vim.fn.glob(_G.root .. "/lib.nvim/ROADMAP/tasks/*parser*", false, true) end
      vim.keymap.set("n", "<F5>", function() vim.cmd("Tasks intent " .. vim.fn.fnameescape(_G.file)) end)]],
      note = "a fixture vault, an intent file in mode ai-draft, a stand-in for ai.nvim",
    },
    { keys = "<F5>", note = ":Tasks intent <file>" },
    { wait = [[_G.asks()]], note = "the editor asks before the finding goes to a model" },
    { expect = [[_G.prompts == 0]], note = "nothing was sent yet" },
    { keys = "n", note = "no" },
    {
      wait = [[not _G.asks() and _G.shows(_G.title)]],
      note = "the form opens with the finding as it is",
    },
    { expect = [[_G.prompts == 0]], note = "no model was asked" },
    { lua = [[vim.cmd("stopinsert"); vim.cmd("bwipeout!")]], note = "drop the form" },
    { keys = "<F5>", note = "the same intent again" },
    { wait = [[_G.asks()]], note = "the question" },
    { keys = "y", note = "yes" },
    {
      wait = [[not _G.asks() and _G.shows("The parser stops at an empty line")]],
      note = "the form opens with the drafted title",
    },
    { expect = [[_G.prompts == 1]], note = "one request" },
    {
      expect = [[_G.shows("A list with an empty line keeps its items")]],
      note = "with the drafted acceptance",
    },
    {
      expect = [[_G.shows("testing-finding:0123456789abcdef")]],
      note = "and the ref of the finding",
    },
    {
      expect = [[_G.shows("lib.nvim") and _G.made() == 0]],
      note = "in the finding's area; nothing is written",
    },
  },
}
