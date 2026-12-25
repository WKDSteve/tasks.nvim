---@module 'tasks_nvim.ui.order_cmd'
---@brief `:Tasks order <area>`: the open tasks in the order to work through them, in a float to open and move them from.
---@description
--- A thin layer over `tasks_nvim.impl_order` (what `tasks order` prints); a move is `batch.reorder_in_order`, the drag of the apps.
--- After every move the order is reckoned again, so the float shows where the task really stands.

local batch = require("tasks_nvim.batch")
local fsio = require("tasks_nvim.fsio")
local impl = require("tasks_nvim.impl_order")
local list_float = require("tasks_nvim.ui.list_float")
local notify = require("lib.nvim.notify").create("[tasks]")
local plan_scope = require("tasks_nvim.plan_scope")
local vault = require("tasks_nvim.vault")

local M = {}

---@class Tasks.OrderAsk
---@field area? string        # nil: every area.
---@field variant string
---@field first_plan? string
---@field actor? string

---@class Tasks.OrderView
---@field lines string[]
---@field at table<integer, string>     # The task of a line.
---@field path table<string, string>    # The file of a task.
---@field ids string[]                  # The ordered tasks; the first one is on line 1.

---@param root string
---@param ask Tasks.OrderAsk
---@param today? string
---@return Tasks.OrderView|nil view
---@return string|nil err
local function read(root, ask, today)
  if ask.area and not vault.area_scope(root, ask.area) then
    return nil, "unknown area: " .. fsio.clean(ask.area)
  end
  local scope, serr = plan_scope.load({ root = root, area = ask.area })
  if not scope then
    return nil, tostring(serr)
  end
  local order, oerr = impl.of_scope(scope, root, {
    variant = ask.variant,
    first_plan = ask.first_plan,
    actor = ask.actor,
    today = today,
  })
  if not order then
    return nil, tostring(oerr)
  end
  ---@type Tasks.OrderView
  local view = { lines = {}, at = {}, path = {}, ids = {} }
  local function put(number, entry)
    local task = scope.plan.nodes[entry.id].task
    view.lines[#view.lines + 1] = ("%s  %s  (%s)"):format(
      number,
      fsio.clean(task.title or entry.id),
      fsio.clean(entry.why)
    )
    view.at[#view.lines] = entry.id
    view.path[entry.id] = task.path
  end
  local width = #tostring(#order.entries)
  for i, e in ipairs(order.entries) do
    put(("%" .. width .. "d"):format(i), e)
    view.ids[i] = e.id
  end
  if #order.entries == 0 then
    view.lines[1] = "nothing to start"
  end
  if #order.held > 0 then
    vim.list_extend(view.lines, { "", "Not ordered:" })
    for _, e in ipairs(order.held) do
      put((" "):rep(width), e)
    end
  end
  for _, e in ipairs(scope.errors) do
    view.lines[#view.lines + 1] = "skipped " .. fsio.clean(tostring(e))
  end
  vim.list_extend(view.lines, { "", "<CR> open   J/K move   v variant   r read again   q close" })
  return view, nil
end

---The order as lines, or nil and a message; what the disk says is asked once per reading.
---@param root string
---@param ask Tasks.OrderAsk
---@param today? string
---@return Tasks.OrderView|nil view
---@return string|nil err
function M.read(root, ask, today)
  return fsio.read_scope(function()
    return read(root, ask, today)
  end)
end

---@param ask Tasks.OrderAsk
---@return string
local function title_of(ask)
  local parts = { ask.area or "all areas", ask.variant }
  if ask.first_plan then
    parts[#parts + 1] = "first " .. ask.first_plan
  end
  if ask.actor then
    parts[#parts + 1] = "for " .. ask.actor
  end
  return (" Order: %s "):format(fsio.clean(table.concat(parts, ", ")))
end

---Open the float: `<CR>` opens the task, `J` / `K` move it behind the next or in front of the one before, `v` takes the
---other variant, `r` reads the files again.
---@param root string
---@param ask Tasks.OrderAsk
---@return integer|nil win
function M.open(root, ask)
  local view, err = M.read(root, ask)
  if not view then
    notify.error(tostring(err))
    return nil
  end
  local float = list_float.open(view.lines, title_of(ask), "tasks-order")

  local function here()
    return view.at[vim.api.nvim_win_get_cursor(float.win)[1]]
  end
  ---Read again; the cursor stays on `id`.
  ---@return boolean
  local function again(id)
    local fresh, ferr = M.read(root, ask)
    if not fresh then
      notify.error(tostring(ferr))
      return false
    end
    view = fresh
    local row = 1
    for line, other in pairs(view.at) do
      if other == id then
        row = line
      end
    end
    float.show(view.lines, title_of(ask), row)
    return true
  end

  ---@param dir -1|1
  local function move(dir)
    local id = here()
    local at
    for i, other in ipairs(view.ids) do
      at = other == id and i or at
    end
    if not id or not at then
      notify.info("only a task of the order can be moved")
      return
    end
    if ask.variant ~= "default" then
      notify.info("the place set by hand counts in the default order only (v)")
      return
    end
    local beside = view.ids[at + dir]
    if not beside then
      return
    end
    local done, rerr, info =
      batch.reorder_in_order(id, dir > 0 and { after = beside } or { before = beside }, {
        root = root,
        area = ask.area,
      })
    if not done then
      -- another priority, what it waits for, a claim of somebody else, a file that changed: the engine says which
      notify.warn("not moved: " .. fsio.clean(tostring(rerr)))
      if info and info.written and #info.written > 0 then
        again(id) -- it stopped on the way: some neighbours have a number now
      end
      return
    end
    for _, e in ipairs(done.index_errors) do
      notify.warn("moved, but the index was not written: " .. fsio.clean(tostring(e)))
    end
    if again(id) and view.ids[at] == id then
      notify.info("it keeps its place: what it waits for comes before what is set by hand")
    end
  end

  float.map("<CR>", function()
    local id = here()
    if id then
      local path = view.path[id]
      float.close()
      require("tasks_nvim.ui.cmd").open_file(path)
    end
  end, "tasks: open the task")
  float.map("J", function()
    move(1)
  end, "tasks: move the task down")
  float.map("K", function()
    move(-1)
  end, "tasks: move the task up")
  float.map("v", function()
    ask.variant = ask.variant == "quick" and "default" or "quick"
    again(here())
  end, "tasks: the other variant")
  float.map("r", function()
    again(here())
  end, "tasks: read again")
  return float.win
end

---`:Tasks order <area>|all [--variant=] [--first-plan=] [--actor=]`
---@param ctx table
function M.run(ctx)
  local args, flags = ctx.args or {}, ctx.flags or {}
  ---@type Tasks.OrderAsk
  local ask = {
    area = args.area ~= "all" and args.area or nil,
    variant = flags.variant or "default",
    first_plan = flags["first-plan"],
    actor = flags.actor,
  }
  local bad = impl.check(ask)
  if bad then
    notify.error("--" .. bad)
    return
  end
  local root, err = vault.root()
  if not root then
    notify.error(tostring(err))
    return
  end
  M.open(root, ask)
end

return M
