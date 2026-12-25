-- The real picker of `:Tasks meeting list` (snacks.nvim's `vim.ui.select`): the lines it shows, their order, and where
-- the meeting picked opens; and `<Tab>` after `:Tasks meeting ` and `--section=`, pressed in the real command line.
-- meeting-commands.sheet.lua has the commands themselves, with a recorded picker.
-- A fixture vault in a temp folder (never a real vault); "today" is the fixture's day, so what is to come and what is
-- over does not depend on the day the sheet runs.
-- snacks.nvim comes from $SNACKS_DIR, .deps/ (CI pins it) or a sibling checkout; without it the sheet is n/a.
local FIND = [[(function()
  local cwd = vim.fn.getcwd()
  for _, d in ipairs({ vim.env.SNACKS_DIR or "", cwd .. "/.deps/snacks.nvim", vim.fs.dirname(cwd) .. "/snacks.nvim" }) do
    if d ~= "" and vim.fn.isdirectory(d .. "/lua/snacks/picker") == 1 then return d end
  end
end)()]]

local sheet = {
  id = "tasks.meeting-picker",
  title = "tasks.nvim: the picker of :Tasks meeting list, and <Tab> after :Tasks meeting",
  feature = "tasks.meetings",
  task = "tasks.nvim/meetings-ops",
  engine = "rpc",
  sizes = { { rows = 30, cols = 140 } },
  requires = {
    { lua = FIND .. " ~= nil", reason = "snacks.nvim is not installed here (set $SNACKS_DIR)" },
  },
  steps = {
    {
      lua = [[vim.opt.shortmess:append("I"); vim.o.ruler = false; vim.o.showcmd = false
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
      local function meeting(slug, meta)
        H.write(_G.root .. "/lib.nvim/MEETINGS/" .. slug .. ".md",
          "---\n" .. table.concat(meta, "\n") .. "\n---\n\n## Agenda\n\n- one point\n\n## Protokoll\n\nNothing yet.\n")
      end
      meeting("review", { "title: Review", "status: planned", "date: 2026-11-20", 'time: "09:30"',
        "online: https://teams.microsoft.com/l/meetup-join/x" })
      meeting("done", { "title: Kickoff", "status: done", "date: 2026-01-10", 'time: "10:00"', "location: Hall" })
      meeting("missed", { "title: Missed", "status: planned", "date: 2026-09-01", 'time: "08:00"' })
      meeting("sync", { "title: Sync", "status: planned", "date: 2026-10-05", 'time: "14:00"', "location: Room 1" })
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
      _G.cmdline = function() return vim.fn.mode() == "c" and vim.fn.getcmdline() or nil end]],
      note = "a fixture vault: two meetings to come, one planned day that has passed, one done",
    },
    { keys = ":Tasks meeting list --section=protokoll<CR>", note = "the list of the meetings" },
    { wait = [[#_G.rows() == 4]], timeout = 10000, note = "the picker shows a line per meeting" },
    {
      expect = [[vim.deep_equal(_G.rows(), {
        "1. 2026-10-05 14:00  planned   Sync  @Room 1  (lib.nvim/sync)",
        "2. 2026-11-20 09:30  planned   Review  @teams  (lib.nvim/review)",
        "3. 2026-09-01 08:00  planned   Missed  (lib.nvim/missed)",
        "4. 2026-01-10 10:00  done      Kickoff  @Hall  (lib.nvim/done)",
      })]],
      note = "day, time, status, title, place or service and id; those to come first, the next one on top, then the past",
    },
    { input = "<CR>", note = "take the first" },
    {
      wait = [[vim.fs.normalize(vim.api.nvim_buf_get_name(0)):find("lib.nvim/MEETINGS/sync.md", 1, true) ~= nil]],
      timeout = 10000,
      note = "the meeting picked is open",
    },
    { expect = [[#_G.rows() == 0]], note = "the picker is gone" },
    {
      expect = [[vim.api.nvim_get_current_line() == "## Protokoll" and vim.fn.line(".") > 1]],
      note = "the cursor is on its minutes",
    },
  },
  judge = {},
  manual = {},
}

-- `<Tab>` pressed again and again after `typed`: each word in its turn, then what was typed again (so there is no other)
local function complete(typed, words, what)
  local steps = sheet.steps
  steps[#steps + 1] = { input = ":" .. typed, note = "typed in the command line, not run" }
  for i = 1, #words do
    steps[#steps + 1] = { input = "<Tab>" }
    steps[#steps + 1] = {
      wait = ('_G.cmdline() == "%s%s"'):format(typed, words[i]),
      timeout = 5000,
      note = ("<Tab> offers %s %s"):format(what, words[i]),
    }
  end
  steps[#steps + 1] = { input = "<Tab>" }
  steps[#steps + 1] = {
    wait = ('_G.cmdline() == "%s"'):format(typed),
    timeout = 5000,
    note = "and no other " .. what,
  }
  steps[#steps + 1] = { input = "<C-c>" }
  steps[#steps + 1] =
    { wait = "_G.cmdline() == nil", timeout = 5000, note = "left without running it" }
end

complete("Tasks meeting ", { "close", "list", "new", "open" }, "command")
local SECTIONS =
  { "agenda", "teilnehmer", "unterlagen", "protokoll", "beschluesse", "folgeaufgaben", "ergebnis" }
complete("Tasks meeting list --section=", SECTIONS, "section")
complete("Tasks meeting open lib.nvim/sync --section=", SECTIONS, "section")

return sheet
