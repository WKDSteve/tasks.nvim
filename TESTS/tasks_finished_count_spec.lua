-- TESTS/tasks_finished_count_spec.lua -- `tasks.finished_count`: the number of a window from the file names alone.
-- Both ways of counting are held against each other on one vault, with folder tasks, files without a day in their name
-- and the files a name alone says nothing about; and the fast way opens no task file.
-- @scans-data (what it lists is a fixture vault in a temp folder)

---@diagnostic disable: need-check-nil
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok = H.eq, H.ok
  local api = require("tasks_nvim.api")
  local contract = require("tasks_nvim.contract")
  local fsio = require("tasks_nvim.fsio")
  local model = require("tasks_nvim.model")
  local backlog_cache = require("tasks_nvim.backlog_cache")

  local root = H.tmpdir()
  local done = "---\ntitle: T\nstatus: done\n---\n"
  local prose = "# A document\n\nNo frontmatter.\n"
  ---@param rel string
  ---@param text? string
  local function put(rel, text)
    H.write(root .. "/" .. rel, text or done)
  end

  put("a.nvim/ROADMAP/tasks/open.md", "---\ntitle: Open\nstatus: open\n---\n")
  -- plain files of both buckets
  put("a.nvim/Backlog/TASKS/2026-03-01_one.md")
  put("a.nvim/Backlog/FEATURES/2026-03-02_two.md")
  put("a.nvim/Backlog/TASKS/2026-03-09_later.md")
  -- a folder task with its assets: one task, whatever lies beside it
  put("a.nvim/Backlog/TASKS/2026-03-02_folder/2026-03-02_folder.md")
  put("a.nvim/Backlog/TASKS/2026-03-02_folder/assets/2026-03-02_concept.md")
  put("a.nvim/Backlog/TASKS/2026-03-02_folder/notes.md")
  -- no day in the name: in no window, a task (`undated`) or a document
  put("a.nvim/Backlog/TASKS/undated-task.md")
  put("a.nvim/Backlog/FEATURES/OLD-NOTES.md", prose)
  put("a.nvim/Backlog/TASKS/2026-13-01_no-such-day.md")
  -- nested below a folder without a task file of its name: only the file itself says what it is
  put("a.nvim/Backlog/TASKS/bucket/2026-03-03_nested-task.md")
  put("a.nvim/Backlog/TASKS/bucket/2026-03-03_nested-note.md", prose)
  put("b.nvim/Backlog/TASKS/2026-03-02_other.md")

  ---@param params table
  ---@param method string
  ---@return table doc
  local function call(method, params)
    local text = api.call(method, vim.json.encode({ params = params }), { root = root })
    return vim.json.decode(text)
  end

  ok(vim.tbl_contains(contract.CAPABILITIES, "finished_count"), "capability finished_count")

  local windows = {
    { since = "2026-03-02", ["until"] = "2026-03-02" },
    { since = "2026-03-01", ["until"] = "2026-03-03" },
    { since = "2026-03-02" },
    { ["until"] = "2026-03-02" },
    { since = "2000-01-01", ["until"] = "2099-12-31" },
    { since = "2026-04-01" },
    { since = "2026-03-02", area = "a.nvim" },
    { since = "2026-03-02", area = "b.nvim" },
  }
  for _, w in ipairs(windows) do
    local label = vim.inspect(w, { newline = " ", indent = "" })
    local fast, full = call("finished_count", w), call("finished", w)
    eq(fast.kind, "tasks.finished_count", label)
    eq(fast.total, full.total, "both ways give the same number for " .. label)
  end
  -- the numbers themselves, so that two ways that are wrong together are seen
  eq(call("finished_count", windows[1]).total, 3, "two, the folder task and the other area")
  eq(call("finished_count", windows[2]).total, 5)
  eq(call("finished_count", windows[5]).total, 6, "no file without a day is in a window")
  local one = call("finished_count", { since = "2026-03-02", ["until"] = "2026-03-02" })
  eq({ one.since, one["until"], one.incomplete }, { "2026-03-02", "2026-03-02", {} })
  ok(one.digest ~= nil, "sealed like every document")

  -- ── no task file is opened ────────────────────────────────────────────────
  -- both doors are watched: a parse (also one the parse cache answers) and a read
  local opened = {} ---@type table<string, true>
  local real_from_file, real_read = model.from_file, fsio.read
  model.from_file = function(path, ...)
    opened[vim.fs.basename(path)] = true
    return real_from_file(path, ...)
  end
  fsio.read = function(path, ...)
    if path:find("/Backlog/", 1, true) then
      opened[vim.fs.basename(path)] = true
    end
    return real_read(path, ...)
  end
  backlog_cache.reset()
  local passed, err = pcall(function()
    -- a window without a nested file in it: nothing is read
    call("finished_count", { since = "2026-03-09", ["until"] = "2026-03-09" })
    eq(opened, {}, "not one file of the Backlogs is read")
    -- a window with nested files in it: those two, and no other
    call("finished_count", { since = "2026-03-01", ["until"] = "2026-03-03" })
    local names = vim.tbl_keys(opened)
    table.sort(names)
    eq(names, { "2026-03-03_nested-note.md", "2026-03-03_nested-task.md" })
    eq(backlog_cache.counts.scans, 0, "no area is scanned")
  end)
  model.from_file, fsio.read = real_from_file, real_read
  assert(passed, err)

  -- ── the one difference, as documented ─────────────────────────────────────
  put("b.nvim/Backlog/TASKS/2026-03-20_HANDOVER.md", prose)
  local day = { since = "2026-03-20", ["until"] = "2026-03-20" }
  eq(
    { call("finished_count", day).total, call("finished", day).total },
    { 1, 0 },
    "a dated document without status is counted by its name"
  )

  -- ── what is refused ───────────────────────────────────────────────────────
  local function refused(params, code, msg)
    local doc = call("finished_count", params)
    eq({ doc.kind, doc.code }, { "tasks.error", code }, msg)
  end
  refused({}, "invalid_argument", "a count of everything would have to open the undated files")
  refused({ area = "a.nvim" }, "invalid_argument", "an area is no window")
  refused({ since = "2026-13-01" }, "invalid_argument", "not a real day")
  refused(
    { since = "2026-03-02", ["until"] = "2026-03-01" },
    "invalid_argument",
    "the wrong way round"
  )
  refused({ since = "2026-03-01", area = "nope.nvim" }, "not_found", "an unknown area")
  refused(
    { since = "2026-03-01", plan = "a.nvim/p" },
    "invalid_argument",
    "plan is not a parameter"
  )
end
