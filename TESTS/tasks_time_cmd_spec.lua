-- TESTS/tasks_time_cmd_spec.lua -- `:Tasks time` in the editor: the entries of a window with the sums per type, an entry
-- added with a type of the engine (named or picked), the open entry ended.
-- @scans-data: the folders it lists are the fixture vault in the temp folder

---@diagnostic disable: need-check-nil
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local contract = require("tasks_nvim.contract")
  local model = require("tasks_nvim.model")
  local te = require("tasks_nvim.time_entries")

  -- ── days as a person types them ──
  eq(model.day_word("2026-03-01", "2026-03-10"), "2026-03-01")
  eq(model.day_word("today", "2026-03-10"), "2026-03-10")
  eq(model.day_word("3d", "2026-03-10"), "2026-03-07")
  eq(model.day_word("2w", "2026-03-10"), "2026-02-24")
  eq(model.day_word("soon", "2026-03-10"), nil)

  local root = F.vault(H)
  local AREA, today = "lib.nvim", model.today()
  local yesterday = model.add_days(today, -1)
  local env_was, select_was, notify_was = vim.env.TASKS_VAULT, vim.ui.select, vim.notify
  vim.env.TASKS_VAULT = root

  local said, asked, answer = {}, nil, nil
  vim.notify = function(msg)
    said[#said + 1] = tostring(msg)
  end
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.ui.select = function(items, opts, on_choice)
    asked = { prompt = opts.prompt, lines = vim.tbl_map(opts.format_item, items) }
    local pick = answer
    answer = nil
    on_choice(pick and pick(items) or nil)
  end
  local function heard()
    local text = table.concat(said, "\n")
    said = {}
    return text
  end
  ---The entries of a day as `time type title`, in the order of the file.
  local function day(date, calendar)
    local file = te.from_file(
      te.day_path(root, AREA, date, calendar),
      { area = AREA, date = date, calendar = calendar }
    )
    return vim.tbl_map(function(e)
      return vim.trim(("%s-%s %s %s"):format(e.start or "", e["end"] or "", e.type, e.title or ""))
    end, file and file.entries or {})
  end

  local done, err = pcall(function()
    require("tasks_nvim.bindings.usrcmds").register()

    vim.cmd("Tasks time")
    has(heard(), "no entries, " .. today)

    -- ── add: the type named, or picked from the engine's list ──
    vim.cmd(
      ("Tasks time add %s 09:00-10:30 work Write the report --date=1d --tags=a,b"):format(AREA)
    )
    has(heard(), "09:00-10:30 work added on " .. yesterday)
    eq(asked, nil, "a named type is not asked for")
    answer = function(items)
      return vim.iter(items):find(function(t)
        return t.name == "lunch_break"
      end)
    end
    vim.cmd(("Tasks time add %s 12:00-12:45 Soup and bread --date=1d"):format(AREA))
    eq(#asked.lines, #te.TYPES, "every type of the engine is offered")
    has(table.concat(asked.lines, "\n"), "lunch_break  (Mittagspause / Lunch break)")
    eq(day(yesterday), {
      "09:00-10:30 work Write the report",
      "12:00-12:45 lunch_break Soup and bread",
    })
    vim.cmd(("Tasks time add %s all-day absence/sick --date=2w"):format(AREA))
    local sick = te.from_file(
      te.day_path(root, AREA, model.add_days(today, -14)),
      { area = AREA, date = model.add_days(today, -14) }
    )
    eq({ sick.entries[1].type, sick.entries[1].reason }, { "absence", "sick" })
    heard()
    -- no answer, no entry; a time and a day nobody can read are named
    vim.cmd(("Tasks time add %s 13:00-14:00 Nothing --date=1d"):format(AREA))
    eq(#day(yesterday), 2)
    vim.cmd(("Tasks time add %s noon work"):format(AREA))
    has(heard(), "not noon")
    vim.cmd(("Tasks time add %s 08:00-09:00 work --date=someday"):format(AREA))
    has(heard(), "--date takes")

    -- ── the window: entries, then the sums; a sum narrows to its type, an entry opens its line ──
    answer = function(items)
      return vim.iter(items):find(function(row)
        return row.type == "work"
      end)
    end
    vim.cmd("Tasks time --since=1d")
    eq(asked.prompt, ("Time %s to %s"):format(yesterday, today))
    eq(asked.lines, {
      yesterday .. "  09:00-10:30   1:30  work  Write the report  #a #b  (lib.nvim)",
      "sum  Work  1:30",
    }, "the picker of the chosen sum")
    answer = function(items)
      return items[2]
    end
    vim.cmd(("Tasks time %s --since=1d"):format(AREA))
    eq(#asked.lines, 4)
    has(asked.lines[4], "sum  Work  1:30")
    eq(
      vim.fs.normalize(vim.api.nvim_buf_get_name(0)),
      vim.fs.normalize(te.day_path(root, AREA, yesterday))
    )
    has(vim.api.nvim_get_current_line(), "Soup and bread")
    vim.cmd("bwipeout!")

    -- ── end: nothing open; one of an earlier day needs its time; several are asked for ──
    heard()
    vim.cmd("Tasks time end")
    has(heard(), "no open entry")
    vim.cmd(("Tasks time add %s 15:00- work Late --date=1d"):format(AREA))
    heard()
    vim.cmd("Tasks time end")
    has(heard(), "--time=HH:MM")
    eq(day(yesterday)[3], "15:00- work Late", "still open")
    vim.cmd(("Tasks time add %s 16:00- training Book --date=1d --calendar=study"):format(AREA))
    answer = function(items)
      return items[2]
    end
    vim.cmd("Tasks time end --time=17:00")
    eq(#asked.lines, 2)
    eq(day(yesterday, "study"), { "16:00-17:00 training Book" })
    eq(day(yesterday)[3], "15:00- work Late")
    vim.cmd(("Tasks time end %s --time=16:30"):format(AREA))
    eq(day(yesterday)[3], "15:00-16:30 work Late")

    -- ── now ──
    vim.cmd(("Tasks time add %s now work Running"):format(AREA))
    local open =
      assert(contract.time_entries({ since = today, ["until"] = today }, { root = root }))
    if #open.items == 1 then -- midnight in between leaves it on the day before
      eq(open.items[1].open, true)
      eq(open.items[1].title, "Running")
      ok(open.items[1].start:match("^%d%d:%d%d$"), open.items[1].start)
    end
  end)
  vim.env.TASKS_VAULT, vim.ui.select, vim.notify = env_was, select_was, notify_was
  if not done then
    error(err, 0)
  end
end
