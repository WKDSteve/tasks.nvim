---@module 'tasks_nvim.ui.plan_jump'
---@brief Jump from the plan view (`:Tasks plan`) to the plan or task an entry names.
---@description
--- The plan view is generated text in a scratch buffer; a line such as "Plays into: `area/slug`" or "Touched by: ..."
--- names plans and tasks by id. This module finds the id under the cursor, resolves it to its file (a plan first, then
--- an open or finished task) and opens it in a split, so the view stays where it is (it is wiped when hidden).
---
--- Not its job: rendering the text (`plan_view`), the `:Tasks plan` command (`ui.cmd`).

local plans = require("tasks_nvim.plans")
local scan = require("tasks_nvim.scan")
local notify = require("lib.nvim.notify").create("tasks")

local M = {}

---The ids (`<area>/<slug>`) a line names, each with its byte columns (1-based, inclusive). A longer path such as
---`a/b/c` or a file name such as `lua/x.lua` in a text is not an id of the vault and is left to `resolve`.
---@param line string
---@return { id: string, from: integer, to: integer }[]
function M.ids(line)
  local out = {}
  local init = 1
  while true do
    local from, to = line:find("[%w%._%-]+/[%w%._%-/]+", init)
    if not from then
      return out
    end
    local id = line:sub(from, to):gsub("%.+$", "")
    if select(2, id:gsub("/", "")) == 1 then
      out[#out + 1] = { id = id, from = from, to = from + #id - 1 }
    end
    init = to + 1
  end
end

---The file of an id: an open plan, else a task (open, then finished). Nil when nothing of the vault has it.
---@param id string
---@param root? string
---@return string|nil path
function M.resolve(id, root)
  local plan = plans.find(id, { root = root })
  if plan and plan.path then
    return plan.path
  end
  local task = scan.find(id, { root = root }) or scan.find_done(id, { root = root })
  return task and task.path or nil
end

---The entries of a line that name something of the vault.
---@param line string
---@param root? string
---@return { id: string, from: integer, to: integer, path: string }[]
function M.entries(line, root)
  local out = {}
  for _, e in ipairs(M.ids(line)) do
    local path = M.resolve(e.id, root)
    if path then
      out[#out + 1] = { id = e.id, from = e.from, to = e.to, path = path }
    end
  end
  return out
end

---@param path string
local function open(path)
  local ok, err = pcall(require("lib.nvim.buffer.open_literal"), path, { cmd = "split" })
  if not ok then
    notify.error(tostring(err))
  end
end

---Open what the cursor is on: the entry under it, the only entry of the line, else a choice between them.
---@param root? string
function M.follow(root)
  local col = vim.api.nvim_win_get_cursor(0)[2] + 1
  local entries = M.entries(vim.api.nvim_get_current_line(), root)
  if #entries == 0 then
    notify.info("no plan or task id on this line")
    return
  end
  for _, e in ipairs(entries) do
    if col >= e.from and col <= e.to then
      return open(e.path)
    end
  end
  if #entries == 1 then
    return open(entries[1].path)
  end
  vim.ui.select(entries, {
    prompt = "Open",
    format_item = function(e)
      return e.id
    end,
  }, function(e)
    if e then
      open(e.path)
    end
  end)
end

---Map the follow key (`keys.plan.follow`, `false` maps none) on a plan view buffer.
---@param buf integer
---@param root? string
function M.attach(buf, root)
  local key = (require("tasks_nvim.config").get().keys.plan or {}).follow
  if type(key) ~= "string" or key == "" then
    return
  end
  vim.keymap.set(
    "n",
    key,
    function()
      M.follow(root)
    end,
    { buffer = buf, nowait = true, silent = true, desc = "tasks: open the entry under the cursor" }
  )
end

return M
