-- TESTS/tasks_form_touches_spec.lua -- the `Touches:` line of the `:Tasks new` form and `touches=` of `:Tasks new
-- <area> <title>`: the plans a new task plays into, judged by the engine (`edges.touches_problems`) before anything is
-- written. A plan that is none, the task's own plan or a plan named twice keeps the form open and writes no file.

---@diagnostic disable: duplicate-set-field, param-type-mismatch, need-check-nil
-- Why: specs replace module functions with test doubles on purpose; a nil fails at the assert() that binds it.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")

  local cmd = require("tasks_nvim.ui.cmd")
  local confirm = require("tasks_nvim.ui.confirm")
  local edges = require("tasks_nvim.edges")
  local plans = require("tasks_nvim.plans")
  local scan = require("tasks_nvim.scan")
  local vault = require("tasks_nvim.vault")

  local root = F.vault(H)
  vault.set_root(root)
  local ship = assert(plans.new("lib.nvim", { root = root, today = F.TODAY, title = "Ship" }))
  local wide = assert(plans.new("lib.nvim", { root = root, today = F.TODAY, title = "Wide" }))
  -- a finished task shares the Backlog with closed plans but is no plan
  H.write(
    root .. "/lib.nvim/Backlog/TASKS/2026-11-01_old-bug.md",
    "---\ntitle: Old bug\nstatus: done\nkind: bug\n---\n\nFixed.\n"
  )

  local orig = { notify = vim.notify, choose = confirm.choose }
  ---@type string[]
  local notes = {}
  vim.notify = function(msg)
    notes[#notes + 1] = tostring(msg)
  end
  local function said()
    return table.concat(notes, "\n")
  end

  local function codes(problems)
    local out = {}
    for _, p in ipairs(problems) do
      out[#out + 1] = p.code
    end
    table.sort(out)
    return out
  end

  local ok_run, run_err = pcall(function()
    -- ── the engine's judgement, as the front ends ask it ──
    eq(assert(edges.touches_problems(ship.id, nil, { root = root })), {}, "an open plan")
    eq(
      assert(edges.touches_problems("[[wide]], " .. ship.id, nil, { root = root })),
      {},
      "a wikilink to a plan, beside an id"
    )
    eq(
      codes(assert(edges.touches_problems("lib.nvim/ghost-plan", nil, { root = root }))),
      { "touches-unknown" },
      "a plan that is none"
    )
    eq(
      codes(assert(edges.touches_problems("lib.nvim/old-bug", nil, { root = root }))),
      { "touches-unknown" },
      "a finished task is no plan"
    )
    eq(
      codes(assert(edges.touches_problems(ship.id, ship.id, { root = root }))),
      { "touches-own-plan" },
      "the task's own plan"
    )
    eq(
      codes(assert(edges.touches_problems(ship.id .. ", " .. ship.id, nil, { root = root }))),
      { "bad-touches" },
      "a plan named twice"
    )
    eq(
      assert(edges.touches_problems(ship.id, "lib.nvim/ghost-plan", { root = root })),
      {},
      "a fault of the plan itself is not one of touches"
    )
    eq(
      { edges.touches_problems(ship.id, "not a plan id!", { root = root }) },
      { {} },
      "nor is a plan that cannot be read at all: that one is said where the plan is written"
    )

    -- ── the form: the command line fills the line, the submit judges it ──
    local captured
    cmd.form_open = function(spec)
      captured = spec
    end
    cmd.task_new_form({ touches = wide.id })
    cmd.form_open = nil
    eq(captured.touches, wide.id, "touches= of the command line fills the Touches: line")
    confirm.choose = function(_, _, cb)
      cb(1) -- "No": no assets
    end

    local function submit(title, opts)
      notes = {}
      captured.on_submit(
        { area = "lib.nvim", opts = vim.tbl_extend("force", { title = title }, opts) },
        nil
      )
    end

    submit("Ghost touches", { touches = "lib.nvim/ghost-plan" })
    eq(scan.find("lib.nvim/ghost-touches", { root = root }), nil, "nothing is written")
    has(said(), "touches-unknown", "the engine's code is named")
    has(said(), "lib.nvim/ghost-plan", "with the plan")

    submit("Own touches", { plan = ship.id, touches = ship.id })
    eq(scan.find("lib.nvim/own-touches", { root = root }), nil, "nothing is written")
    has(said(), "touches-own-plan")

    submit("Twice touches", { touches = wide.id .. ", " .. wide.id })
    eq(scan.find("lib.nvim/twice-touches", { root = root }), nil, "nothing is written")
    has(said(), "bad-touches")

    submit("Good touches", { plan = ship.id, touches = "[[wide]]" })
    local made = assert(scan.find("lib.nvim/good-touches", { root = root }), "written: " .. said())
    eq(made.touches, { wide.id }, "the plan it plays into")
    has(H.read(made.path), "[[wide]]", "written the way it was typed")

    -- ── `:Tasks new <area> <title> touches=...`: the same judgement, nothing written on a fault ──
    notes = {}
    cmd.task_new({
      args = { area = "lib.nvim" },
      rest = { "Line", "ghost" },
      kv = { touches = "lib.nvim/ghost-plan" },
      flags = {},
    })
    eq(scan.find("lib.nvim/line-ghost", { root = root }), nil, "nothing is written")
    has(said(), "touches-unknown")
    notes = {}
    cmd.task_new({
      args = { area = "lib.nvim" },
      rest = { "Line", "good" },
      kv = { touches = wide.id },
      flags = {},
    })
    local line = assert(scan.find("lib.nvim/line-good", { root = root }), "written: " .. said())
    eq(line.touches, { wide.id })
    ok(true)
  end)

  vim.notify, confirm.choose = orig.notify, orig.choose
  cmd.form_open = nil
  if not ok_run then
    error(run_err, 0)
  end
end
