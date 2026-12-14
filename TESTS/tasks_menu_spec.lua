-- TESTS/tasks_menu_spec.lua -- the entries of tasks.nvim in ui.nvim's context menu (`tasks_nvim.integrations.menu`):
-- the id under the cursor, the two entries and what they run, the switch `integrations.ui_menu`, and that `register`
-- hands the module to `ui.menu` once. That ui.nvim draws a contributor's submenu is ui.nvim's own spec.

---@diagnostic disable: need-check-nil, duplicate-set-field
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok = H.eq, H.ok
  local menu = require("tasks_nvim.integrations.menu")
  local config = require("tasks_nvim.config")

  -- ── a task id in a word ────────────────────────────────────────────────────
  eq(menu.task_id("ALL/lib-nvim-adoption-sweep"), "ALL/lib-nvim-adoption-sweep")
  eq(
    menu.task_id("`lib.nvim/registry-order`,"),
    "lib.nvim/registry-order",
    "backticks and a comma around it"
  )
  eq(menu.task_id("(tasks.nvim/check-x)."), "tasks.nvim/check-x", "brackets and a full stop")
  eq(
    menu.task_id("[x](../../ALL/ROADMAP/tasks/kontextmenue-beitraege.md)"),
    "ALL/kontextmenue-beitraege",
    "a Markdown link to the task file"
  )
  eq(menu.task_id("lua/tasks_nvim/menu.lua"), nil, "a path is no id")
  eq(menu.task_id("and/Or"), nil, "a slug is lower case")
  eq(menu.task_id("../x"), nil)
  eq(menu.task_id(""), nil)
  eq(menu.task_id(nil), nil)

  -- ── the entries for the cursor ─────────────────────────────────────────────
  -- a vault with the one area ALL: an id of another area (`and/or` in prose) gets no entry
  local vault = require("tasks_nvim.vault")
  local root = vim.fn.tempname()
  vim.fn.mkdir(root .. "/ALL/ROADMAP/tasks", "p")
  vault.set_root(root)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_current_buf(buf)
  vim.api.nvim_buf_set_lines(
    buf,
    0,
    -1,
    false,
    { "see `ALL/some-task` for it", "plain words here", "keep and/or drop it" }
  )
  vim.api.nvim_win_set_cursor(0, { 1, 6 })
  local sub = menu.submenu()
  ok(sub, "a submenu")
  eq(sub.name, "Tasks")
  eq(#sub.items, 2, "a task from the line, and the task under the cursor")
  eq(sub.items[1].name, "Task from this line")
  eq(sub.items[2].name, "Open task ALL/some-task")
  eq(menu.submenu("  Aufgaben").name, "  Aufgaben", "ui.nvim may give the label")

  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  eq(#menu.submenu().items, 1, "no id under the cursor: no open entry")
  vim.api.nvim_win_set_cursor(0, { 3, 6 })
  eq(#menu.submenu().items, 1, "and/or has the shape of an id, but the vault has no area `and`")
  vault.set_root(nil)
  vim.api.nvim_win_set_cursor(0, { 1, 6 })
  local saved_env = vim.env.TASKS_VAULT
  vim.env.TASKS_VAULT = nil
  if not vault.root() then -- a vault another spec configured would still count
    eq(#menu.submenu().items, 1, "no vault: nothing to open")
  end
  vim.env.TASKS_VAULT = saved_env
  vault.set_root(root)

  -- ── what an entry runs ─────────────────────────────────────────────────────
  local ran = {}
  local real_cmd = vim.cmd
  vim.cmd = setmetatable({}, {
    __call = function(_, c)
      ran[#ran + 1] = c
    end,
  })
  local items_line = menu.items()
  vim.api.nvim_win_set_cursor(0, { 1, 6 })
  local items_id = menu.items()
  items_line[1].cmd()
  items_id[2].cmd()
  vim.cmd = real_cmd
  eq(ran[1], ".Tasks new", "outside visual mode: the line of the cursor")
  eq(ran[2].cmd, "Tasks")
  eq(ran[2].args[1], "open")
  eq(ran[2].args[2], "ALL/some-task")

  -- in visual mode the entry takes the selection (the menu is opened from it; `:normal` cannot hold visual mode
  -- open, so the mode is the seam here)
  local real_mode = vim.fn.mode
  vim.fn.mode = function()
    return "V"
  end
  local visual_items = menu.items()
  vim.fn.mode = real_mode
  eq(visual_items[1].name, "Task from the selection")
  eq(visual_items[1].rtxt, ":'<,'>Tasks new")

  -- ── the switch ─────────────────────────────────────────────────────────────
  local real_get = config.get
  config.get = function()
    local c = vim.deepcopy(real_get())
    c.integrations = { ui_menu = false }
    return c
  end
  eq(menu.enabled(), false)
  eq(menu.submenu(), nil, "switched off: nothing to compose")
  config.get = real_get
  eq(menu.enabled(), true, "on by default")

  -- ── register: once, and only with ui.nvim ──────────────────────────────────
  local specs = {}
  package.loaded["ui.menu"] = {
    register_contributor = function(spec)
      specs[#specs + 1] = spec
    end,
  }
  eq(menu.register(), true)
  eq(menu.register(), false, "a second setup registers nothing more")
  eq(#specs, 1)
  eq(specs[1].name, "tasks")
  eq(specs[1].module, "tasks_nvim.integrations.menu")
  package.loaded["ui.menu"] = nil

  vim.api.nvim_buf_delete(buf, { force = true })
  vault.set_root(nil)
  vim.fn.delete(root, "rf")
end
