-- TESTS/tasks_time_custom_callers_spec.lua -- every way to the calendar entries knows the types of the vault
-- (`time-types.json`). A function that asks about a type without the book of the vault answers from the built-in list, and
-- that is silent: here the built-in list raises when it is asked, so a caller that forgets the book fails whichever it is.
-- @scans-data (what it lists is a fixture vault in a temp folder)

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local api = require("tasks_nvim.api")
  local check = require("tasks_nvim.check")
  local ops = require("tasks_nvim.ops")
  local te = require("tasks_nvim.time_entries")
  local time_types = require("tasks_nvim.time_types")

  local root = F.vault(H)
  local A, DAY = "lib.nvim", "2026-11-30"
  H.write(
    root .. "/time-types.json",
    vim.json.encode({
      version = 1,
      hidden = { types = { "travel" } },
      categories = {
        {
          name = "volunteering",
          label = { de = "Ehrenamt", en = "Volunteering" },
          counts_as = "work",
        },
      },
      types = {
        { name = "club", category = "volunteering", label = { de = "Verein", en = "Club" } },
      },
    })
  )
  local function write_day(folder)
    H.write(
      ("%s/%s/%s/%s.md"):format(root, A, folder, DAY),
      table.concat({
        "---",
        "date: " .. DAY,
        "---",
        "",
        "- 08:00-10:00 club: Board {path=lib.nvim/gone}",
        "- 09:00-10:00 work {source=demo key=k1 certainty=manual path=lib.nvim/gone}",
        "",
      }, "\n")
    )
  end
  write_day("TIME")
  write_day("STUDY")

  local ICS = table.concat({
    "BEGIN:VCALENDAR",
    "VERSION:2.0",
    "BEGIN:VEVENT",
    "UID:a",
    "DTSTART:20261130T080000Z",
    "DTEND:20261130T090000Z",
    "SUMMARY:Board",
    "CATEGORIES:club,sport",
    "END:VEVENT",
    "END:VCALENDAR",
    "",
  }, "\r\n")
  local window = { since = DAY, ["until"] = DAY }
  -- every read method about time; a new one is added here with what it must say of the own type
  local READS = {
    time_entries = {
      params = vim.tbl_extend("force", { type = "club" }, window),
      see = function(doc)
        eq(#doc.items, 1)
        eq(doc.items[1].counted, 120)
        eq(doc.types[#doc.types], "club")
        eq(doc.time_types[#doc.time_types].custom, true)
        eq(doc.time_types[#doc.time_types].counts_as_work, true)
        eq(doc.time_categories[#doc.time_categories].name, "volunteering")
      end,
    },
    time_stats = {
      params = window,
      see = function(doc)
        eq(doc.days[1].work, 120, "the hour both hold counts once")
        eq(doc.by_category[4].minutes, 120)
        eq(doc.weekdays[1].work, 120)
        eq({ doc.days[1].first, doc.days[1].last }, { "08:00", "10:00" })
        eq(doc.types[#doc.types], "club")
        eq(doc.time_types[#doc.time_types].name, "club")
      end,
    },
    time_by_path = {
      params = window,
      see = function(doc)
        eq(doc.totals.work.minutes, 120)
        eq(doc.totals.study.minutes, 120)
      end,
    },
    time_type_list = {
      params = {},
      see = function(doc)
        eq(doc.time_types[#doc.time_types].name, "club")
        eq(doc.time_types[#doc.time_types].custom, true)
        eq(doc.own.types[1].name, "club")
      end,
    },
    time_read_ics = {
      params = { text = ICS, tz = "UTC" },
      see = function(doc)
        eq(doc.blocks.entries[1].type, "club", "a category that is an own type gives the type")
        eq(doc.blocks.entries[1].tags, { "sport" })
      end,
    },
    time_export_ics = {
      params = { from = DAY, to = DAY, titles = "full", tz = "UTC" },
      see = function(doc)
        has(vim.json.encode(doc), "Board")
      end,
    },
  }

  -- the vault's book is made before the trap (it begins with the built-in list)
  local loaded = time_types.load(root)
  eq(loaded.err, nil)
  eq(loaded.notes, {})
  local load_was, book_was = time_types.load, te.BOOK
  time_types.load = function(r)
    eq(r, root)
    return loaded
  end
  te.BOOK = setmetatable({}, {
    __index = function(_, k)
      error("asked the built-in types (" .. tostring(k) .. ") without the book of the vault", 2)
    end,
  })
  local done, failed = pcall(function()
    -- the trap works
    eq(pcall(te.counts_as_work, "work"), false)

    for name in pairs(api.METHODS) do
      if name:match("^time_") then
        ok(READS[name], name .. " is about time: say here what it does with an own type")
      end
    end
    for name, case in pairs(READS) do
      local text = api.call(
        name,
        { params = case.params },
        { root = root, today = F.TODAY, time = "12:00" }
      )
      local doc = vim.json.decode(text)
      ok(doc.kind ~= "tasks.error", name .. ": " .. text)
      -- (the head names the commit of the engine, `unknown` when git does not answer in time)
      doc.engine = nil
      local said = vim.json.encode(doc)
      ok(not said:lower():find("unknown", 1, true), name .. " calls something unknown: " .. said)
      case.see(doc)
    end
    local text = api.call("time_read_ics", {
      params = { text = ICS, tz = "UTC", type = "club" },
    }, { root = root, today = F.TODAY })
    eq(vim.json.decode(text).blocks.entries[1].type, "club")
    text = api.call(
      "time_entries",
      { params = vim.tbl_extend("force", { type = "nobody" }, window) },
      { root = root, today = F.TODAY }
    )
    has(text, "type must be one of work, ")
    has(text, "note, club")

    for _, f in ipairs(assert(check.run({ root = root, today = F.TODAY })).findings) do
      ok(f.code ~= "time-unknown-type" and f.code ~= "time-types-invalid", vim.inspect(f))
    end

    -- ── the writes, and back ──
    local function run(op)
      local sent = vim.json.decode(vim.json.encode(op), { luanil = { object = false } })
      local res, err = ops.run({ ops = { sent } }, { root = root, today = DAY })
      ok(res, vim.inspect(err))
      local r = res.results[1]
      ok(r.ok, vim.inspect(r))
      ok(not vim.json.encode(r):find("unknown", 1, true), vim.inspect(r))
      return r
    end
    local file = ("%s/%s/TIME/%s.md"):format(root, A, DAY)
    local function same_after_undo(r, before)
      run(r.inverse)
      -- the day says when it was written; the lines are what they were
      eq((H.read(file):gsub("updated: [^\n]*\n", "")), before)
    end
    local before = H.read(file)
    local function entry(more)
      return vim.tbl_extend(
        "force",
        { start = "13:00", ["end"] = "14:00", type = "club" },
        more or {}
      )
    end
    same_after_undo(run({ op = "time_add", area = A, date = DAY, entry = entry() }), before)
    -- a hidden type is not offered, and still taken
    same_after_undo(
      run({ op = "time_add", area = A, date = DAY, entry = entry({ type = "travel" }) }),
      before
    )
    same_after_undo(
      run({ op = "time_set", id = A .. "/" .. DAY .. "#1", patch = { title = "Chair" } }),
      before
    )
    same_after_undo(
      run({ op = "time_set", id = A .. "/" .. DAY .. "#1", patch = { type = "work" } }),
      before
    )
    same_after_undo(run({ op = "time_remove", id = A .. "/" .. DAY .. "#1" }), before)
    run({
      op = "time_import",
      area = A,
      doc = {
        schema = "time-blocks/1",
        source = "other",
        entries = { entry({ date = DAY, key = "x1" }) },
      },
    })
    has(H.read(file), "- 13:00-14:00 club {source=other key=x1")

    -- ── the editor ──
    local env_was, select_was, notify_was = vim.env.TASKS_VAULT, vim.ui.select, vim.notify
    vim.env.TASKS_VAULT = root
    local offered
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.ui.select = function(items, _, on_choice)
      offered = vim.tbl_map(function(t)
        return t.name
      end, items)
      on_choice(nil)
    end
    vim.notify = function() end
    local shown, why = pcall(function()
      require("tasks_nvim.bindings.usrcmds").register()
      vim.cmd(("Tasks time add %s 15:00-16:00 A title --date=%s"):format(A, DAY))
      ok(vim.tbl_contains(offered, "club"), "an own type is offered")
      ok(not vim.tbl_contains(offered, "travel"), "a hidden one is not")
      vim.cmd(("Tasks time add %s 15:00-16:00 club Named --date=%s"):format(A, DAY))
      has(H.read(file), "- 15:00-16:00 club: Named")
      vim.cmd(("Tasks time add %s 16:00-17:00 travel Home --date=%s"):format(A, DAY))
      has(H.read(file), "- 16:00-17:00 travel: Home", "a hidden type written out is a type")
      offered = nil
      vim.cmd(("Tasks time --since=%s --until=%s --type=club"):format(DAY, DAY))
      ok(offered, "the list takes an own type as its filter")
    end)
    vim.env.TASKS_VAULT, vim.ui.select, vim.notify = env_was, select_was, notify_was
    if not shown then
      error(why, 0)
    end
  end)
  time_types.load, te.BOOK = load_was, book_was
  if not done then
    error(failed, 0)
  end
end
