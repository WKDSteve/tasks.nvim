-- Live check of the letter keys of the dashboard (`:Tasks list`) in the real Snacks list: `s` `p` `P` `v` `J` `K` `D`
-- `gl` `o` `e` `r` `gb` `gr`, against a fixture vault in a temp folder (never a real one). The spec
-- tasks_dash_picker_spec feeds the keys in-process; here they are typed. Choice lists and prompts are answered from a
-- queue; the question of `D` is the real dialog.
-- snacks.nvim is looked up as in dashboard-follows-vault-switch.sheet.lua; without it the sheet is a reported skip.
local FIND = [[(function()
  local cwd = vim.fn.getcwd()
  for _, d in ipairs({
    vim.env.SNACKS_DIR or "",
    cwd .. "/.deps/snacks.nvim",
    vim.fs.dirname(cwd) .. "/snacks.nvim",
    vim.env.LOCALAPPDATA and (vim.env.LOCALAPPDATA .. "/nvim-data/lazy/snacks.nvim") or "",
    vim.env.HOME and (vim.env.HOME .. "/.local/share/nvim/lazy/snacks.nvim") or "",
  }) do
    if d ~= "" and vim.fn.isdirectory(d .. "/lua/snacks/picker") == 1 then return d end
  end
end)()]]

return {
  id = "tasks.dashboard-keys",
  title = "tasks.nvim: the letter keys of the dashboard change, move, finish, list and export the task under the cursor",
  feature = "tasks.dashboard-keys",
  engine = "rpc",
  sizes = { { rows = 30, cols = 120 } },
  requires = {
    { lua = FIND .. " ~= nil", reason = "snacks.nvim is not installed here (set $SNACKS_DIR)" },
  },
  steps = {
    {
      lua = [[vim.opt.shortmess:append("I"); vim.o.ruler = false; vim.o.showcmd = false; vim.o.swapfile = false
      if vim.fn.exists("+messagesopt") == 1 then vim.o.messagesopt = "wait:0,history:500" end
      -- no Markdown ftplugin: reloading its buffer runs a `silent! nunmap`, which leaves E31 in v:errmsg
      vim.cmd("filetype plugin off")
      vim.opt.rtp:append(]]
        .. FIND
        .. [[)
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
      F.task(H, _G.root, "lib.nvim", "one", F.meta("The one", "open", { { "kind", "task" }, { "prio", "1" }, { "effort", "S" } }))
      F.task(H, _G.root, "lib.nvim", "two", F.meta("The two", "open", { { "kind", "task" }, { "prio", "2" }, { "effort", "S" } }))
      H.write(_G.root .. "/lib.nvim/ROADMAP/plans/ship.md",
        "---\ntitle: Ship it\nstatus: planning\nphase_order: [build, check]\n---\n\nText.\n")
      H.write(_G.root .. "/lib.nvim/ROADMAP/ROADMAP.md", "# the roadmap\n")
      require("tasks_nvim").setup({
        vault = _G.root,
        dashboard = { backend = "snacks", watch = false },
        next = { popup = false },
      })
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
      _G.asks = function(text)
        return vim.api.nvim_win_get_config(0).relative ~= ""
          and table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n"):find(text, 1, true) ~= nil
      end
      _G.picker = function()
        for _, p in ipairs(require("snacks").picker.get({ source = "tasks_nvim" })) do
          if not p.closed then return p end
        end
      end
      -- the list is there, at rest, with its focus in the list and the cursor on `slug`
      _G.on = function(slug)
        local p = _G.picker()
        if not p or p.finder.task:running() or p:count() == 0 then return false end
        if vim.api.nvim_get_current_win() ~= p.list.win.win then
          p:focus("list")
          return false
        end
        local item = p:current()
        if item and item.task and item.task.slug == slug then return true end
        for i, it in ipairs(p:items()) do
          if it.task and it.task.slug == slug then p.list:view(i) end
        end
        return false
      end
      _G.shown = function()
        local out, p = {}, _G.picker()
        for _, it in ipairs(p and p:items() or {}) do
          if it.task then out[#out + 1] = it.task.slug end
        end
        return table.concat(out, " ")
      end
      _G.title = function()
        local p = _G.picker()
        return p and tostring(p.title or "") or ""
      end
      _G.name = function() return vim.fs.normalize(vim.api.nvim_buf_get_name(0)) end
      _G.one = "lib.nvim/ROADMAP/tasks/one.md"
      _G.two = "lib.nvim/ROADMAP/tasks/two.md"]],
      note = "a fixture vault with two tasks and a plan, tasks.nvim set up with snacks",
    },

    { keys = ":Tasks list<CR>" },
    { wait = [[_G.on("two")]], timeout = 30000, note = "the list, on the second task" },
    { keys = "s" },
    {
      wait = [[not _G.has(_G.two, "status: open") and _G.has(_G.one, "status: open")]],
      timeout = 5000,
      note = "s advances the status of that task only",
    },
    { wait = [[_G.on("two")]], timeout = 5000 },
    { keys = "p" },
    {
      wait = [[_G.has(_G.two, "prio: 3") and _G.has(_G.one, "prio: 1")]],
      timeout = 5000,
      note = "p its prio",
    },
    { wait = [[_G.on("two")]], timeout = 5000 },
    { keys = "pp" },
    { wait = [[_G.has(_G.two, "prio: 1")]], timeout = 5000, note = "3 -> none -> 1" },
    { keys = ":Tasks set lib.nvim/two status=open<CR>" },

    { lua = [[_G.answers = { "lib.nvim/ship", "build" }]], note = "the plan, then its stage" },
    { wait = [[_G.on("two")]], timeout = 5000 },
    { keys = "P" },
    {
      wait = [[_G.has(_G.two, "phase: build") and _G.has(_G.two, "ship") and not _G.has(_G.one, "phase:")]],
      timeout = 5000,
      note = "P gives the task a plan and a stage",
    },
    { lua = [[_G.answers = { "lib.nvim/ship", "build" }]] },
    { wait = [[_G.on("one")]], timeout = 5000 },
    { keys = "P" },
    { wait = [[_G.has(_G.one, "phase: build")]], timeout = 5000 },

    { wait = [[_G.on("one")]], timeout = 5000 },
    { keys = "v" },
    {
      wait = [[_G.on("one") and _G.shown() == "one two"]],
      timeout = 5000,
      note = "v: the stage view",
    },
    { keys = "J" },
    {
      wait = [[_G.shown() == "two one" and _G.has(_G.one, "order:")]],
      timeout = 5000,
      note = "J moves the task down",
    },
    { wait = [[_G.on("one")]], timeout = 5000 },
    { keys = "K" },
    { wait = [[_G.shown() == "one two"]], timeout = 5000, note = "K up again" },
    { wait = [[_G.on("one")]], timeout = 5000 },
    { keys = "v" },
    { wait = [[_G.on("one")]], timeout = 5000, note = "back to the list" },

    { lua = [[_G.was = _G.title()]] },
    { keys = "o" },
    {
      wait = [[_G.title() ~= _G.was]],
      timeout = 5000,
      note = "o: another sort, named in the title",
    },

    { lua = [[_G.answers = { "Save the current", "mine" }]] },
    { wait = [[_G.on("one")]], timeout = 5000 },
    { keys = "gl" },
    {
      wait = [[_G.heard("saved list 'mine'") and vim.fn.filereadable(require("tasks_nvim.lists").path()) == 1]],
      timeout = 5000,
      note = "gl saves the filter and the sort as a list",
    },

    {
      lua = [[local f = assert(io.open(_G.root .. "/" .. _G.one, "ab")); f:write("\nfrom outside\n"); f:close()
      os.rename(_G.root .. "/" .. _G.two, _G.root .. "/lib.nvim/ROADMAP/tasks/three.md")]],
      note = "changed from outside",
    },
    { wait = [[_G.on("one")]], timeout = 5000 },
    { keys = "r" },
    {
      wait = [[_G.shown():find("three", 1, true) ~= nil and not _G.shown():find("two", 1, true)]],
      timeout = 5000,
      note = "r reads the vault again",
    },

    { wait = [[_G.on("one")]], timeout = 5000 },
    { keys = "D" },
    { wait = [[_G.asks("Finish 1 task?")]], timeout = 5000, note = "D asks first" },
    { keys = "<CR>", note = "the focused answer" },
    {
      wait = [[_G.heard("the tasks stay open") and _G.text(_G.one) ~= nil]],
      timeout = 5000,
      note = "is No",
    },
    { wait = [[_G.on("one")]], timeout = 5000, note = "the list is back" },
    { keys = "D" },
    { wait = [[_G.asks("Finish 1 task?")]], timeout = 5000 },
    { keys = "y" },
    {
      wait = [[_G.text(_G.one) == nil and _G.has("lib.nvim/Backlog/TASKS/" .. os.date("%Y-%m-%d") .. "_one.md", "from outside")]],
      timeout = 5000,
      note = "yes: the task is in the Backlog, with the text it had on disk",
    },
    {
      wait = [[_G.on("three") and _G.shown() == "three"]],
      timeout = 5000,
      note = "the list without it",
    },

    { lua = [[_G.answers = { "uffer" }]], note = "the export into a buffer" },
    { keys = "e" },
    {
      wait = [[_G.picker() == nil and table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n"):find("The two", 1, true) ~= nil]],
      timeout = 5000,
      note = "e writes the tasks shown into a buffer",
    },
    { keys = ":Tasks list<CR>" },
    { wait = [[_G.on("three")]], timeout = 30000 },

    { keys = "gr" },
    {
      wait = [[_G.name():find("ROADMAP/ROADMAP.md", 1, true) ~= nil and _G.picker() == nil]],
      timeout = 5000,
      note = "gr opens the roadmap",
    },
    { expect = [[vim.v.errmsg == ""]], note = "no error" },
  },
}
