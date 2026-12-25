-- TESTS/tasks_late_window_spec.lua -- an answer that comes after the person went on: a picked file opens in the window
-- the command was typed in (and in no other one), a scratch buffer opens beside it without the focus
-- (`tasks_nvim.ui.asked`, and the commands of `:Tasks` and `:TasksVault` that use it).
-- @scans-data: the spec lists its fixture vault in the temp folder only

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local api = vim.api
  local cmd = require("tasks_nvim.ui.cmd")
  local vault_cmd = require("tasks_nvim.ui.vault_cmd")
  local next_popup = require("tasks_nvim.ui.next_popup")
  local sheet_run = require("tasks_nvim.sheet_run")
  local sink = require("lib.nvim.harvest").sink

  local JOB = "0123456789abcdef"
  local root = F.vault(H)
  require("tasks_nvim.vault").set_root(root)
  for _, slug in ipairs({ "alpha-one", "alpha-two" }) do
    F.task(H, root, "lib.nvim", slug, F.meta(slug, "open", {}), "\n## Akzeptanz\n\n- [ ] it\n")
  end

  local saved = {
    notify = vim.notify,
    get_mode = api.nvim_get_mode,
    select_task = cmd.select_task,
    ask_new_fields = cmd.ask_new_fields,
    sink_select = sink.select,
    vault_select = vault_cmd.select,
    chooser = next_popup.chooser,
    ai = sheet_run.ai,
    pickers = package.loaded["pickers.command"],
    pickers_preload = package.preload["pickers.command"],
  }
  local told = {}
  vim.notify = function(msg)
    told[#told + 1] = tostring(msg)
  end

  ---The answer of the picker, form or job, given when the case says so.
  local answer

  ---@return string
  local function here()
    return vim.fs.basename(api.nvim_buf_get_name(0))
  end

  ---One window with an empty buffer.
  local function clean()
    vim.cmd("silent! tabonly!")
    vim.cmd("silent! only!")
    vim.cmd("enew!")
    answer, told = nil, {}
  end

  ---@param word string
  ---@return boolean
  local function said(word)
    return table.concat(told, "\n"):find(word, 1, true) ~= nil
  end

  local ran, rerr = pcall(function()
    -- ── a picked file ─────────────────────────────────────────────────────────
    cmd.select_task = function(items, _, cb)
      answer = function()
        cb(items[1])
      end
    end
    -- without pickers.nvim, also where it lies beside this checkout
    package.loaded["pickers.command"] = nil
    package.preload["pickers.command"] = function()
      error("no pickers.nvim here")
    end
    sink.select = function(files, _, cb)
      answer = function()
        cb(files[1])
      end
    end
    vault_cmd.select = function(_, _, cb)
      answer = function()
        cb("lib.nvim")
      end
    end
    next_popup.chooser = function(_, _, cb)
      answer = function()
        cb(2)
      end
    end
    -- What makes a file makes another one each time.
    local count = 0
    local function title(text)
      count = count + 1
      return ("%s %d"):format(text, count)
    end
    cmd.ask_new_fields = function(_, cb)
      answer = function()
        cb({ title = title("From the form") })
      end
    end
    local popup_task = assert(require("tasks_nvim.scan").find("lib.nvim/alpha-one"))

    -- What is asked, and the end of the name of the file that opens.
    local asks = {
      ["open, several hits"] = {
        function()
          cmd.task_open({ args = { id = "alpha" }, flags = {}, kv = {}, rest = {} })
        end,
        "alpha-one.md",
      },
      ["folder without pickers.nvim"] = {
        function()
          cmd.open_area({
            args = { area = "lib.nvim", folder = "backlog" },
            flags = {},
            kv = {},
            rest = {},
          })
        end,
        ".md",
      },
      ["new, after the fields"] = {
        function()
          cmd.task_new({ args = { area = "lib.nvim" }, flags = {}, kv = {}, rest = {} })
        end,
        ".md",
      },
      ["the next task after a finish"] = {
        function()
          next_popup.show({
            task = popup_task,
            alternatives = {},
            cdx = {},
            freed = {},
            freed_blocked = {},
            ready = { area = 1, vault = 1 },
            open = { area = 1, vault = 1 },
          })
        end,
        "alpha-one.md",
      },
      ["TasksVault open"] = {
        function()
          vault_cmd.open({ args = {}, flags = {}, rest = {} })
        end,
        "README.md",
      },
      ["TasksVault new"] = {
        function()
          vault_cmd.new({ args = { kind = "task" }, flags = {}, rest = { title("Late note") } })
        end,
        ".md",
      },
    }
    for name, case in pairs(asks) do
      local ask, tail = case[1], case[2]

      clean()
      local asked = api.nvim_get_current_win()
      ask()
      ok(answer, name .. ": it asks")
      vim.cmd("new")
      local other, other_buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
      answer()
      eq(api.nvim_get_current_win(), asked, name .. ": opens in the window it was asked in")
      ok(vim.endswith(here(), tail), name .. ": " .. here())
      eq(api.nvim_win_get_buf(other), other_buf, name .. ": the other window keeps its buffer")

      clean()
      asked = api.nvim_get_current_win()
      ask()
      vim.cmd("new")
      other, other_buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
      api.nvim_win_close(asked, true)
      answer()
      eq(api.nvim_get_current_win(), other)
      eq(api.nvim_get_current_buf(), other_buf, name .. ": its window is closed: nothing opens")
      ok(said("not opened, the window it was asked in"), name .. ": and that is said")

      clean()
      ask()
      local moved_to = api.nvim_create_buf(true, false)
      api.nvim_win_set_buf(0, moved_to)
      answer()
      eq(api.nvim_get_current_buf(), moved_to, name .. ": another buffer there: it stays")
      ok(said("not opened, the window it was asked in"), name .. ": and that is said")
    end

    -- Asked from a float that closes with the question (the dashboard): the window below it.
    clean()
    local normal = api.nvim_get_current_win()
    local float = api.nvim_open_win(
      api.nvim_create_buf(false, true),
      true,
      { relative = "editor", row = 1, col = 1, width = 20, height = 3 }
    )
    asks["open, several hits"][1]()
    api.nvim_win_close(float, true)
    vim.cmd("new")
    answer()
    eq(api.nvim_get_current_win(), normal, "the window below the float")
    eq(here(), "alpha-one.md")

    -- ── a scratch buffer ──────────────────────────────────────────────────────
    sheet_run.ai = function(_, _, _, cb)
      answer = function()
        cb({ code = 0, stdout = "# the document\n", lines = {}, summary = "" })
      end
    end
    local questions = 0
    ---The answer to the question of the summary; nil: it stays open.
    local yes
    local SUMMARY = "tasks://summary/lib.nvim/alpha-one"
    local task_file = assert(require("tasks_nvim.scan").find("lib.nvim/alpha-one")).path
    local section = "## Agent-Verlauf (Job " .. JOB
    local scratch = {
      ["tasks://sheet-ai/draft/lib.nvim/alpha-one"] = function()
        cmd.task_sheet_ai({
          args = { step = "draft", id = "lib.nvim/alpha-one" },
          flags = {},
          rest = {},
        })
      end,
      [SUMMARY] = function()
        cmd.task_agent({
          args = { id = "lib.nvim/alpha-one" },
          kv = { kind = "handoff", mode = "run" },
          flags = {},
          rest = {},
        }, {
          state = { on = true, setting = "auto" },
          ai_desktop = { installed = true, running = true },
          record = { port = 1, pid = 1, instance = "i" },
          hand_over = function(_, cb)
            cb(nil, { job_id = JOB, status = "running", private = false })
          end,
          watch = function(_, _, on_end)
            answer = function()
              on_end(nil, {
                id = JOB,
                status = "done",
                summary = {
                  schema = "handoff-summary/1",
                  job_id = JOB,
                  date = "2026-11-23",
                  markdown = "## Getan\n- it\n\n## Commits\ntasks.nvim@abc1234\n\n"
                    .. "## Prüfungen\nci commit CLEAN\n\n## Offen\nnichts",
                },
              })
            end
          end,
          confirm = function(_, _, cb)
            questions = questions + 1
            if yes ~= nil then
              cb(yes)
            end
          end,
        })
      end,
    }
    -- Ways of not being there any more; `beside`: the window still shows its buffer.
    local moves = {
      ["another window"] = {
        beside = true,
        go = function()
          vim.cmd("new")
        end,
      },
      ["another tab page"] = {
        beside = true,
        go = function()
          vim.cmd("tabnew")
        end,
      },
      ["typing"] = {
        beside = true,
        go = function()
          api.nvim_get_mode = function()
            return { mode = "i", blocking = false }
          end
        end,
      },
      ["another buffer"] = {
        go = function()
          api.nvim_win_set_buf(0, api.nvim_create_buf(true, false))
        end,
      },
      ["its window is closed"] = {
        go = function(asked)
          vim.cmd("new")
          api.nvim_win_close(asked, true)
        end,
      },
    }
    ---@param buf_name string
    ---@return integer|nil buf
    local function named(buf_name)
      for _, b in ipairs(api.nvim_list_bufs()) do
        if api.nvim_buf_get_name(b) == buf_name then
          return b
        end
      end
    end

    for buf_name, ask in pairs(scratch) do
      for move_name, move in pairs(moves) do
        local what = ("%s, %s: "):format(buf_name, move_name)
        clean()
        local old = named(buf_name)
        if old then
          api.nvim_buf_delete(old, { force = true })
        end
        local asked = api.nvim_get_current_win()
        ask()
        ok(answer, what .. "it was asked")
        move.go(asked)
        local win, buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
        answer()
        api.nvim_get_mode = saved.get_mode
        eq(api.nvim_get_current_win(), win, what .. "the focus stays")
        eq(api.nvim_get_current_buf(), buf, what .. "so does the buffer")
        local there = assert(named(buf_name), what .. "the buffer is there")
        local shown = vim.fn.win_findbuf(there)
        eq(#shown, 1, what .. "shown once")
        eq(vim.bo[api.nvim_win_get_buf(shown[1])].filetype, "markdown")
        if move.beside then
          local below = api.nvim_win_call(asked, function()
            return vim.fn.win_getid(vim.fn.winnr("j"))
          end)
          eq(shown[1], below, what .. "right below the window it was asked in")
        end
        eq(questions, 0, what .. "no question over what the person does now")
        if buf_name == SUMMARY then
          ok(said("in the buffer " .. SUMMARY .. "; :w there adds it"), what .. "how to add it")
        end
      end

      clean()
      ask()
      answer()
      eq(api.nvim_buf_get_name(0), buf_name, "nothing changed: it opens with the focus")
      eq(questions, buf_name == SUMMARY and 1 or 0, "and the summary is offered at once")
      -- The buffer of the first answer has the focus: no moving on.
      vim.cmd("wincmd p")
      ask()
      vim.cmd("wincmd p")
      answer()
      eq(
        api.nvim_buf_get_name(0),
        buf_name,
        "being in the buffer of an earlier answer is no moving on"
      )
      questions = 0
    end

    -- An answer that came while the person was elsewhere is added later, with `:w` in its buffer.
    clean()
    scratch[SUMMARY]()
    vim.cmd("new")
    answer()
    eq(questions, 0)
    api.nvim_set_current_win(vim.fn.bufwinid(assert(named(SUMMARY))))
    yes = false
    vim.cmd("write")
    eq(questions, 1, ":w asks")
    ok(not H.read(task_file):find(section, 1, true), "a no writes nothing")
    ok(not vim.bo.modified)
    yes = true
    api.nvim_buf_set_lines(0, -1, -1, false, { "typed below the summary" })
    vim.cmd("write")
    eq(questions, 2, ":w asks again after a no")
    ok(said("changes in this buffer are not taken"))
    ok(H.read(task_file):find(section, 1, true), "a yes adds the summary")
    ok(not H.read(task_file):find("typed below the summary", 1, true), "as it was checked")
  end)

  vim.notify, api.nvim_get_mode = saved.notify, saved.get_mode
  cmd.select_task = saved.select_task
  cmd.ask_new_fields = saved.ask_new_fields
  sink.select, vault_cmd.select = saved.sink_select, saved.vault_select
  next_popup.chooser = saved.chooser
  sheet_run.ai = saved.ai
  package.loaded["pickers.command"] = saved.pickers
  package.preload["pickers.command"] = saved.pickers_preload
  pcall(vim.cmd, "silent! tabonly!")
  pcall(vim.cmd, "silent! %bwipeout!")
  assert(ran, rerr)
end
