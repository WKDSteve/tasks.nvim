-- Live check of the safety question of `:Tasks point learned` (task
-- tasks.nvim/sheet-safety-ack-nachfrage-in-tasks-learn-als-dauerhafter): a point under `{safety}` shows the text and asks
-- "Gelesen" or "Abbrechen" before it is closed; "Abbrechen" leaves it open, "Gelesen" closes it, a point without the
-- mark closes without a question. Typed in a real editor, so the command line, the route, the question and the write are
-- checked together. The spec checks the module alone (tasks_learn_view_spec). A fixture vault in a temp folder (never a
-- real vault); the question (`vim.ui.select`) is answered by a stub that records what it was asked.
return {
  id = "tasks.learning-safety",
  title = "tasks.nvim: :Tasks point learned under {safety} asks Gelesen/Abbrechen (cancel keeps the point open), a plain point closes without a question",
  feature = "tasks.learning-tree",
  task = "tasks.nvim/sheet-safety-ack-nachfrage-in-tasks-learn-als-dauerhafter",
  engine = "rpc",
  sizes = { { rows = 30, cols = 120 } },
  steps = {
    {
      lua = [[vim.opt.shortmess:append("I"); vim.o.ruler = false; vim.o.showcmd = false
      if vim.fn.exists("+messagesopt") == 1 then vim.o.messagesopt = "wait:0,history:500" end
      -- Neovim 0.13 reloads a changed file at once (a watcher behind 'autoread'); no step here is about a reload
      vim.o.autoread = false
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
      _G.path_file = _G.root .. "/lib.nvim/ROADMAP/paths/strom.md"
      H.write(_G.path_file, table.concat({
        "---", "title: Strom", "status: doing", "---", "",
        "## Lernpunkte", "",
        "- [ ] Schaltschrank {safety} {#cabinet}",
        "  - [ ] Spannung pruefen {#volt}",
        "- [ ] Begriffe {#terms}",
        "", "## Notizen", "",
      }, "\n"))
      require("tasks_nvim").setup({ vault = _G.root })
      -- the question: what it showed, and what the stub answers
      _G.asked, _G.answer = {}, "Abbrechen"
      vim.ui.select = function(items, opts, cb)
        _G.asked[#_G.asked + 1] = { items = items, prompt = opts and opts.prompt or "" }
        cb(_G.answer)
      end
      _G.file_has = function(text)
        local f = io.open(_G.path_file, "rb")
        local s = f and f:read("*a") or ""
        if f then f:close() end
        return s:find(text, 1, true) ~= nil
      end
      vim.cmd("edit " .. vim.fn.fnameescape(_G.path_file))]],
      note = "a fixture vault with a path: a safety point with a child, and a plain point; the question answered by a stub",
    },

    { keys = ":9<CR>" },
    { keys = ":Tasks point learned<CR>" },
    {
      expect = [[#_G.asked == 1 and table.concat(_G.asked[1].items, "/") == "Gelesen/Abbrechen" and _G.asked[1].prompt:find("Sicherheit", 1, true) ~= nil and _G.asked[1].prompt:find("Schaltschrank", 1, true) ~= nil]],
      note = "closing the child under {safety} shows the text of the mark and offers Gelesen and Abbrechen",
    },
    {
      expect = [[_G.file_has("  - [ ] Spannung pruefen {#volt}") and not _G.file_has("[x]")]],
      note = "Abbrechen leaves the point open, on disk",
    },

    { lua = [[_G.answer = "Gelesen"]], note = "the reader now says they read it" },
    { keys = ":Tasks point learned<CR>" },
    {
      expect = [[#_G.asked == 2 and _G.file_has("  - [x] Spannung pruefen {#volt}")]],
      note = "Gelesen asks again and closes the point",
    },

    {
      lua = [[_G.answer = "Abbrechen"]],
      note = "a plain point must not ask, whatever the answer would be",
    },
    {
      lua = [[vim.api.nvim_win_set_cursor(0, { vim.fn.search("Begriffe", "nw"), 0 })]],
      note = "the cursor on the plain point",
    },
    { keys = ":Tasks point learned<CR>" },
    {
      expect = [[#_G.asked == 2 and _G.file_has("- [x] Begriffe {#terms}")]],
      note = "a point without the mark closes without a question",
    },

    {
      expect = [[vim.v.errmsg == "" and not vim.fn.execute("messages"):find("rror", 1, true)]],
      note = "no error in v:errmsg or :messages",
    },
  },
  judge = {},
  manual = {
    "the question of a safety point (the text of the mark, Gelesen / Abbrechen) is readable in the real picker of the editor (snacks, dressing)",
  },
}
