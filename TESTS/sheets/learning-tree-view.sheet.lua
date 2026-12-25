-- What `:Tasks learn` puts on the screen, read from the screen: the line of an image that is there and of one that is
-- missing, the links of a point as their labels (the line of the cursor as written), folds with zc and zo, the reason asked
-- in the command line, and the window as it was after `:Tasks learn off`. learning-tree.sheet.lua holds the marks in the
-- file, promote and unpromote.
return {
  id = "tasks.learning-tree-view",
  feature = "tasks.learning-tree",
  task = "tasks.nvim/handabnahmen-als-testblaetter-anlegen-analyse-2026-12-12",
  title = "tasks.nvim: the learning tree on the screen (image lines, link labels, folds, the reason asked, off again) and what :checkhealth names",
  engine = "rpc",
  prompts = "real",
  sizes = { { rows = 40, cols = 100 } },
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
      local folder = _G.root .. "/lib.nvim/ROADMAP/paths"
      _G.path_file = folder .. "/lua-lernen.md"
      local book = "../../../../Literatur/Betriebssysteme/moderne-betriebssysteme.pdf#page="
      H.write(folder .. "/assets/images/there.svg", "<svg xmlns='http://www.w3.org/2000/svg'/>")
      H.write(_G.path_file, table.concat({
        "---", "title: Lua lernen", "status: doing", "---", "",
        "## Lernpunkte", "",
        "- [ ] Grundlagen {#basics}",
        "  - [ ] Werte und Typen ![Da](assets/images/there.svg)",
        "  - [ ] ![Weg](assets/images/gone.svg)",
        "- [ ] Lesen {#read}",
        "  - [ ] Kapitel [3.1 Prozess](" .. book .. "132) und [3.2 Thread](" .. book .. "147) {#chapter}",
        "- [ ] Ende {#end}",
        "", "## Notizen", "",
      }, "\n"))
      require("tasks_nvim").setup({ vault = _G.root, keys = { learning = { cycle = "<F5>" } } })
      _G.screen = function()
        vim.cmd.redraw()
        local out = {}
        for row = 1, vim.o.lines do
          local cells = {}
          for col = 1, vim.o.columns do cells[col] = vim.fn.screenstring(row, col) end
          out[row] = (table.concat(cells):gsub("%s+$", ""))
        end
        return table.concat(out, "\n")
      end
      _G.shows = function(text) return _G.screen():find(text, 1, true) ~= nil end
      _G.file_has = function(text)
        return table.concat(vim.fn.readfile(_G.path_file), "\n"):find(text, 1, true) ~= nil
      end
      _G.asked = function() return vim.fn.getcmdtype() == "@" end
      _G.options = function()
        return ("%s %s %d %d"):format(vim.wo.foldmethod, vim.wo.foldexpr, vim.wo.foldlevel, vim.wo.conceallevel)
      end
      vim.cmd.edit(vim.fn.fnameescape(_G.path_file))
      vim.wo.foldmethod, vim.wo.foldlevel, vim.wo.conceallevel = "manual", 3, 0
      _G.before = _G.options()]],
      note = "a learning path with an image that is there, one that is missing, and a point with two long links",
    },
    {
      expect = [[_G.shows("moderne-betriebssysteme.pdf")]],
      note = "without the view the targets are on the screen",
    },

    { keys = ":Tasks learn<CR>" },
    { keys = "gg" },
    {
      wait = [[_G.shows("[image] assets/images/gone.svg (missing)")]],
      timeout = 5000,
      note = "the missing image is named",
    },
    {
      expect = [[_G.shows("[image] assets/images/there.svg") and not _G.shows("there.svg (missing)")]],
      note = "the one that is there too, without (missing)",
    },
    {
      expect = [[_G.shows("Kapitel 3.1 Prozess und 3.2 Thread") and not _G.shows("moderne-betriebssysteme.pdf")]],
      note = "the links are their labels, the targets are gone",
    },
    { keys = ":12<CR>", note = "the cursor on that point" },
    {
      expect = [[_G.shows("[3.1 Prozess](../../../../Literatur")]],
      note = "its line stands as written",
    },

    -- folds
    { expect = [[_G.shows("Werte und Typen")]] },
    { keys = ":8<CR>zc", note = "zc on a parent" },
    {
      expect = [[vim.fn.foldclosed(8) == 8 and vim.fn.foldclosedend(8) == 10 and vim.fn.foldclosed(11) == -1]],
      note = "it and its children are folded, the next parent is not",
    },
    { expect = [[not _G.shows("Werte und Typen")]], note = "the children are off the screen" },
    { keys = "zo" },
    {
      expect = [[vim.fn.foldclosed(8) == -1 and _G.shows("Werte und Typen")]],
      note = "zo shows them again",
    },

    -- the reason
    { keys = ":13<CR>" },
    { keys = "<F5>" },
    { expect = [[_G.file_has("- [x] Ende {#end}")]], note = "learned: nothing is asked" },
    { input = "<F5>" },
    {
      wait = [[_G.asked() and _G.shows("Grund (angeschaut):")]],
      timeout = 5000,
      note = "seen asks for the reason",
    },
    { input = "<Esc>" },
    { wait = [[not _G.asked()]], timeout = 5000 },
    { expect = [[_G.file_has("- [x] Ende {#end}")]], note = "Esc leaves the point as it was" },
    { input = "<F5>" },
    { wait = [[_G.asked()]], timeout = 5000 },
    { input = "nur kurz<CR>" },
    {
      wait = [[_G.file_has("- [~] Ende – Grund: nur kurz {#end}")]],
      timeout = 5000,
      note = "with a reason it is written",
    },
    { input = "<F5>" },
    {
      wait = [[_G.asked() and _G.shows("Grund (entfällt): nur kurz")]],
      timeout = 5000,
      note = "dropped asks too, the old reason in front",
    },
    { input = "<C-u>doppelt<CR>" },
    { wait = [[_G.file_has("- [-] Ende – Grund: doppelt {#end}")]], timeout = 5000 },

    -- off again
    { keys = ":Tasks learn off<CR>" },
    {
      expect = [[_G.options() == _G.before]],
      note = "folds and conceal of the window are as before",
    },
    {
      expect = [[not _G.shows("[image]") and _G.shows("moderne-betriebssysteme.pdf")]],
      note = "and the text is as written",
    },
    {
      expect = [[vim.v.errmsg == "" and not vim.fn.execute("messages"):find("rror", 1, true)]],
      note = "no error in v:errmsg or :messages",
    },

    { keys = ":checkhealth tasks_nvim<CR>" },
    {
      wait = [[(function()
        local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
        return vim.bo.filetype == "checkhealth" and text:find("images.nvim", 1, true) ~= nil and text:find("emojis.nvim", 1, true) ~= nil
      end)()]],
      timeout = 30000,
      note = "the report names images.nvim and emojis.nvim",
    },
  },
  judge = {},
  manual = {},
}
