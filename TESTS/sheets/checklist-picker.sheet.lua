-- The real picker of `:Tasks checklist` (snacks.nvim's `vim.ui.select`) and what a list's buffer looks like: the ticked
-- entries dimmed, tags and days in colours of their own; the prompts of `a` and `f` in the command line, the dialog of
-- `D` with No in front, the picker of the areas after `T`.
-- checklist-commands.sheet.lua has the commands and keys themselves, with a recorded picker.
-- A fixture vault in a temp folder (never a real vault), with lists and entries of fixed days.
-- snacks.nvim comes from $SNACKS_DIR, .deps/ (CI pins it) or a sibling checkout; without it the sheet is n/a.
local FIND = [[(function()
  local cwd = vim.fn.getcwd()
  for _, d in ipairs({ vim.env.SNACKS_DIR or "", cwd .. "/.deps/snacks.nvim", vim.fs.dirname(cwd) .. "/snacks.nvim" }) do
    if d ~= "" and vim.fn.isdirectory(d .. "/lua/snacks/picker") == 1 then return d end
  end
end)()]]

return {
  id = "tasks.checklist-picker",
  title = "tasks.nvim: the picker of :Tasks checklist, the colours of a list and the prompts of its keys",
  feature = "tasks.checklist",
  task = "tasks.nvim/checklisten-in-neovim-befehl-zum-anzeigen-eintragen-und",
  engine = "rpc",
  -- `vim.ui.input` (the built-in `input()`) asks for real
  prompts = "real",
  sizes = { { rows = 30, cols = 120 } },
  requires = {
    { lua = FIND .. " ~= nil", reason = "snacks.nvim is not installed here (set $SNACKS_DIR)" },
  },
  steps = {
    {
      lua = [[vim.opt.shortmess:append("I"); vim.o.ruler = false; vim.o.showcmd = false
      vim.o.termguicolors = true
      vim.api.nvim_set_hl(0, "Comment", { fg = "#808080" })
      vim.api.nvim_set_hl(0, "Special", { fg = "#00aa00" })
      vim.api.nvim_set_hl(0, "Number", { fg = "#0000ff" })
      if vim.fn.exists("+messagesopt") == 1 then vim.o.messagesopt = "wait:0,history:500" end
      vim.opt.rtp:append(]]
        .. FIND
        .. [[)
      require("snacks").setup({ picker = { enabled = true, ui_select = true } })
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
      H.write(_G.root .. "/_list-shopping/list.md", "---\ntitle: Shopping\n---\n")
      H.write(_G.root .. "/_list-garden/list.md", "---\ntitle: Garden work\n---\n")
      local function entry(slug, meta)
        H.write(_G.root .. "/_list-shopping/" .. slug .. ".md", "---\n" .. table.concat(meta, "\n") .. "\n---\n")
      end
      entry("bread", { "title: Bread", "created: 2026-10-03T08:00:00Z", "tags: [bakery]" })
      entry("milk", { "title: Milk", "created: 2026-10-02T08:00:00Z", "tags: [dairy]", "done: 2026-10-03" })
      entry("salt", { "title: Salt", "created: 2026-10-01T08:00:00Z" })
      require("tasks_nvim.model").today = function() return F.TODAY end
      require("tasks_nvim").setup({ vault = _G.root })
      -- the lines of the open picker, top to bottom
      _G.rows = function()
        for _, win in ipairs(vim.api.nvim_list_wins()) do
          local buf = vim.api.nvim_win_get_buf(win)
          if vim.bo[buf].filetype == "snacks_picker_list" then
            local out = {}
            for _, l in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
              if vim.trim(l) ~= "" then out[#out + 1] = vim.trim(l) end
            end
            return out
          end
        end
        return {}
      end
      _G.lines = function() return vim.api.nvim_buf_get_lines(0, 0, -1, false) end
      _G.entries = function() return require("tasks_nvim.checklist").entries(_G.root, "_list-shopping") end
      _G.floats = function()
        local out = {}
        for _, win in ipairs(vim.api.nvim_list_wins()) do
          if vim.api.nvim_win_get_config(win).relative ~= "" then
            out[#out + 1] = table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false), "\n")
          end
        end
        return out
      end]],
      note = "a fixture vault: one list with an open, a ticked and another open entry, one empty list",
    },
    { keys = ":Tasks checklist<CR>", note = "the checklists" },
    { wait = [[#_G.rows() == 2]], timeout = 10000, note = "the picker shows a line per list" },
    {
      expect = [[vim.deep_equal(_G.rows(), {
        "1. Garden work  (0 open of 0)  _list-garden",
        "2. Shopping  (2 open of 3)  _list-shopping",
      })]],
      note = "title, open of all and id",
    },
    { input = "Shopping", note = "type to find a list" },
    { wait = [[#_G.rows() == 1]], timeout = 10000, note = "only that one is left" },
    { input = "<CR>" },
    {
      wait = [[vim.api.nvim_buf_get_name(0):find("tasks-checklist://_list-shopping", 1, true) ~= nil]],
      timeout = 10000,
      note = "the list picked is shown",
    },
    {
      wait = [[vim.fn.mode() == "n" and #_G.rows() == 0]],
      timeout = 10000,
      note = "the picker is gone",
    },
    {
      expect = [[vim.deep_equal(vim.list_slice(_G.lines(), 4), {
        "[ ] 2026-10-03  Bread  #bakery",
        "[x] 2026-10-02  Milk  #dairy  (done 2026-10-03)",
        "[ ] 2026-10-01  Salt",
      })]],
      note = "its entries, the newest first",
    },
    {
      hl = { text = "#bakery", group = "TasksChecklistTag", fg = "#00aa00" },
      note = "a tag has a colour of its own",
    },
    {
      hl = { text = "2026-10-01", group = "TasksChecklistDay", fg = "#0000ff" },
      note = "a day too",
    },
    {
      hl = {
        text = "[x] 2026-10-02  Milk  #dairy  (done 2026-10-03)",
        group = "TasksChecklistDone",
        fg = "#808080",
      },
      note = "a ticked entry is dimmed from end to end, its day and tag too",
    },

    -- a and f ask in the command line
    { input = "a" },
    {
      wait = [[vim.fn.mode() == "c" and vim.fn.getcmdprompt() == "New entry (#word = tag): "]],
      timeout = 5000,
      note = "a asks for the entry in the command line",
    },
    {
      hl = { text = "New entry (#word = tag):", bold = false },
      note = "the question is on the screen",
    },
    { input = "Pepper #spice<CR>" },
    {
      wait = [[#_G.entries() == 4 and vim.api.nvim_get_current_line():find("Pepper  #spice", 1, true) ~= nil]],
      timeout = 5000,
      note = "the entry is made, with its tag, and the cursor is on it",
    },
    { input = "f" },
    {
      wait = [[vim.fn.mode() == "c" and vim.fn.getcmdprompt() == "Filter (#tag since: until: state: words): "]],
      timeout = 5000,
      note = "f asks for the filter",
    },
    {
      hl = { text = "Filter (#tag since: until: state: words):", bold = false },
      note = "on the screen too",
    },
    { input = "salt<CR>" },
    {
      wait = [[#_G.lines() == 4 and _G.lines()[4] == "[ ] 2026-10-01  Salt"]],
      timeout = 5000,
      note = "only the entry with the word is left",
    },

    -- D asks in a dialog, No first
    { keys = "D" },
    {
      wait = [[#_G.floats() == 1]],
      timeout = 5000,
      note = "D asks in a dialog",
    },
    {
      expect = [[(function()
        local text = _G.floats()[1]
        local no, yes = text:find("No", 1, true), text:find("Yes, delete", 1, true)
        return text:find('Delete "Salt"?', 1, true) ~= nil and no ~= nil and yes ~= nil and no < yes
      end)()]],
      note = "it names the entry, No is the first button",
    },
    { keys = "<CR>", note = "the button the dialog starts on" },
    { wait = [[#_G.floats() == 0]], timeout = 5000, note = "the dialog is closed" },
    { expect = [[#_G.entries() == 4]], note = "it was No: nothing is deleted" },
    { keys = "D" },
    { wait = [[#_G.floats() == 1]], timeout = 5000, note = "asked again" },
    { keys = "y", note = "the key of Yes" },
    { wait = [[#_G.entries() == 3]], timeout = 5000, note = "now the entry is gone" },
    {
      expect = [[vim.fn.filereadable(_G.root .. "/_list-shopping/salt.md") == 0]],
      note = "its file too",
    },

    -- T picks an area
    { keys = "F" },
    { keys = ":call search('Bread')<CR>", note = "the cursor on another entry" },
    { keys = "T" },
    { wait = [[#_G.rows() > 1]], timeout = 10000, note = "T shows a picker" },
    {
      expect = [[(function()
        local names = {}
        for _, a in ipairs(require("tasks_nvim.vault").areas(_G.root)) do names[#names + 1] = a.name end
        local shown = {}
        for i, row in ipairs(_G.rows()) do shown[i] = row:gsub("^%d+%.%s*", "") end
        return vim.tbl_contains(shown, "lib.nvim") and vim.deep_equal(shown, names)
      end)()]],
      note = "of the areas of the vault",
    },
    {
      hl = { text = "Make it a task of", reverse = false },
      note = "and says what the area is for",
    },
    { input = "lib.nvim" },
    { wait = [[#_G.rows() == 1]], timeout = 10000, note = "only that area is left" },
    { input = "<CR>" },
    {
      wait = [[vim.fn.filereadable(_G.root .. "/lib.nvim/ROADMAP/tasks/bread.md") == 1]],
      timeout = 10000,
      note = "the entry is a task of the area picked",
    },
    {
      wait = [[#_G.entries() == 2 and not table.concat(_G.lines(), "\n"):find("Bread", 1, true)]],
      timeout = 5000,
      note = "and no longer in the list",
    },
    {
      expect = [[vim.fn.execute("messages"):find("is now the task lib.nvim/bread", 1, true) ~= nil]],
      note = "the message names the task",
    },
  },
  judge = {},
  manual = {},
}
