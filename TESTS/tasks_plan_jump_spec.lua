-- TESTS/tasks_plan_jump_spec.lua -- the jump from the plan view to the plan or task an entry names, `touches` in
-- `tasks show`, and `:Tasks touches <id>`: ticking plans in a list sets `touches` of an existing task.
-- @scans-data: the folders it lists are the fixture vault in the temp folder

---@diagnostic disable: duplicate-set-field, param-type-mismatch, need-check-nil
-- Why: specs replace module functions with test doubles on purpose; a nil fails at the assert() that binds it.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")

  local cli = require("tasks_nvim.cli")
  local cmd = require("tasks_nvim.ui.cmd")
  local jump = require("tasks_nvim.ui.plan_jump")
  local plans = require("tasks_nvim.plans")
  local routes = require("tasks_nvim.ui.routes")
  local scan = require("tasks_nvim.scan")
  local vault = require("tasks_nvim.vault")

  local root = F.vault(H)
  vault.set_root(root)
  local ship = assert(plans.new("lib.nvim", { root = root, today = F.TODAY, title = "Ship" }))
  local wide = assert(plans.new("lib.nvim", { root = root, today = F.TODAY, title = "Wide" }))
  F.task(H, root, "lib.nvim", "docs-page", F.meta("Docs page", "open"), "\nA.\n")
  local id = "lib.nvim/docs-page"

  local orig = { notify = vim.notify, select = vim.ui.select }
  ---@type string[]
  local notes = {}
  vim.notify = function(msg)
    notes[#notes + 1] = tostring(msg)
  end
  local function said()
    return table.concat(notes, "\n")
  end

  ---Answer the next selects in order: a plan id ticks it, "write" writes, nil leaves the list.
  ---@param answers (string|false)[]
  ---@return table[] seen  the labels of each select
  local function script(answers)
    local seen = {}
    vim.ui.select = function(items, opts, cb)
      local labels = {}
      for i, it in ipairs(items) do
        labels[i] = opts.format_item(it)
      end
      seen[#seen + 1] = labels
      local answer = table.remove(answers, 1)
      for _, it in ipairs(items) do
        if (answer == "write" and it.done) or (answer and it.id == answer) then
          return cb(it)
        end
      end
      cb(nil)
    end
    return seen
  end

  local function touches()
    return assert(scan.find(id, { root = root })).touches or {}
  end

  local function run_touches(task_id)
    notes = {}
    cmd.task_touches({ args = { id = task_id }, flags = {}, rest = {} })
  end

  local ok_run, run_err = pcall(function()
    -- ── the command: tick, write, untick ──
    local seen = script({ wide.id, ship.id, "write" })
    run_touches(id)
    eq(touches(), { ship.id, wide.id }, "both ticked, written sorted: " .. said())
    has(said(), "changed")
    eq(seen[1][1], "[write]")
    has(seen[1][2], "[ ] " .. ship.id)
    has(seen[2][3], "[x] " .. wide.id)

    script({ "write" })
    run_touches(id)
    has(said(), "unchanged")

    -- leaving the list writes nothing
    script({ ship.id, false })
    run_touches(id)
    eq(touches(), { ship.id, wide.id }, "<Esc> writes nothing")

    script({ ship.id, wide.id, "write" })
    run_touches(id)
    eq(touches(), {}, "unticking all removes the key")

    notes = {}
    run_touches("lib.nvim/no-such-task")
    ok(said() ~= "", "an unknown task says why")

    -- the task's own plan is not offered
    F.task(
      H,
      root,
      "lib.nvim",
      "member",
      F.meta("Member", "open", { { "plan", ship.id } }),
      "\nA.\n"
    )
    seen = script({ false })
    run_touches("lib.nvim/member")
    ok(not table.concat(seen[1], "\n"):find(ship.id, 1, true), "own plan left out")
    has(table.concat(seen[1], "\n"), wide.id)

    -- the composer route exists
    local found = false
    for _, route in ipairs(routes.routes({ flat = true })) do
      found = found or route.path[1] == "touches"
    end
    ok(found, ":Tasks touches is a route")

    -- ── `tasks show` names the field ──
    script({ wide.id, "write" })
    run_touches(id)
    local out = {}
    local code = cli.run({ "--vault=" .. root, "--today=" .. F.TODAY, "show", id }, {
      out = function(t)
        out[#out + 1] = t
      end,
      err = function() end,
    })
    eq(code, 0)
    has(table.concat(out), "touches: " .. wide.id)

    -- ── the ids of a line ──
    local found_ids =
      jump.ids("Touched by: `lib.nvim/docs-page`, `lib.nvim/x` (2 open contributions).")
    eq({ found_ids[1].id, found_ids[2].id }, { "lib.nvim/docs-page", "lib.nvim/x" })
    eq(jump.ids("see docs/a/b.md"), {}, "a longer path is no id")
    eq(jump.resolve(wide.id, root), assert(plans.find(wide.id, { root = root })).path)
    ok(jump.resolve(id, root), "a task resolves too")
    H.write(
      root .. "/lib.nvim/Backlog/FEATURES/2026-11-01_shipped.md",
      "---\ntitle: Shipped\nstatus: done\nclosed_kind: plan\n---\n\nDone.\n"
    )
    ok(jump.resolve("lib.nvim/shipped", root), "a finished plan resolves too")
    eq(jump.resolve("lib.nvim/nothing-here", root), nil)

    -- ── `:Tasks plan` maps the key; following a line opens the file in a split ──
    notes = {}
    cmd.plan({ args = {}, flags = { plan = ship.id }, rest = {}, kv = {} })
    ok(
      vim.wait(2000, function()
        return vim.bo.buftype == "nofile"
      end),
      "the plan buffer opened: " .. said()
    )
    local buf = vim.api.nvim_get_current_buf()
    local map = vim.fn.maparg("<CR>", "n", false, true)
    ok(map and map.buffer == 1, "<CR> is mapped in the plan buffer")

    local line = "Plays into: `" .. wide.id .. "`"
    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, 0, 0, false, { line })
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    jump.follow(root)
    ok(
      vim.api.nvim_buf_get_name(0):gsub("\\", "/"):find(wide.id:match("[^/]+$"), 1, true),
      "the plan file is open"
    )
    ok(vim.api.nvim_buf_is_valid(buf), "the plan view stays")
    vim.cmd("only")

    notes = {}
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "nothing here" })
    jump.follow(root)
    has(said(), "no plan or task id")
    vim.cmd("enew!")
  end)

  vim.notify, vim.ui.select = orig.notify, orig.select
  vault.set_root(nil)
  assert(ok_run, run_err)
end
