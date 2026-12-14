---@module 'tasks_nvim.integrations.menu'
---@brief The entries of tasks.nvim in the context menu of ui.nvim (soft, opt-in integration).
---@description
--- The contract of `ui.menu` (ui.nvim's `lua/ui/menu/README.md`): `enabled()` and `submenu(label)`, the items plain
--- tables (`name`, `cmd`, `items`), so tasks.nvim needs no ui.nvim to load this module. Two entries:
---
---  - "Task from the selection": `:'<,'>Tasks new` over the selected lines (outside visual mode: the line of the
---    cursor), the form asks for the area and takes the first line as the title (`ui.cmd.range_source`);
---  - "Open task <id>": `:Tasks open <id>` when the word under the cursor is a task id (`<area>/<slug>`) of an area the
---    vault has, shown only then.
---
--- `register()` (called from `tasks_nvim.setup`) hands the module to `ui.menu` once per session; without ui.nvim it
--- does nothing. `integrations = { ui_menu = false }` keeps the entries out (`enabled()`).

local M = {}

---Whether the user lets tasks.nvim take part in the menu.
---@return boolean
function M.enabled()
  local ok, config = pcall(require, "tasks_nvim.config")
  if not ok then
    return true
  end
  local integrations = config.get().integrations
  return not (type(integrations) == "table" and integrations.ui_menu == false)
end

---A task id in `word`: `<area>/<slug>` with the punctuation of prose and Markdown around it taken off
---(`` `ALL/x` ``, `(ALL/x)`, `ALL/x,`). An area may hold dots (`lib.nvim`); a slug is lower case, digits and `-`.
---@param word string|nil
---@return string|nil id
function M.task_id(word)
  if type(word) ~= "string" or word == "" then
    return nil
  end
  local core = word:gsub("^[%s`'\"%(%[<*_]+", ""):gsub("[%s`'\",;:.!?%)%]>*_]+$", "")
  -- a Markdown link to a task file names the id by its path: `../../ALL/ROADMAP/tasks/x.md`
  local area, slug = core:match("([%w][%w._-]*)/ROADMAP/tasks/([%w-]+)%.md$")
  if area then
    return area .. "/" .. slug
  end
  area, slug = core:match("^([%w][%w._-]*)/([a-z0-9][a-z0-9-]*)$")
  if area and not area:match("^%.") then
    return area .. "/" .. slug
  end
  return nil
end

---Whether `id` names an area of the vault: `and/or` or `client/server` in prose has the shape of an id too. Without a
---vault there is nothing `:Tasks open` could open.
---@param id string
---@return boolean
local function in_vault(id)
  local okv, vault = pcall(require, "tasks_nvim.vault")
  if not okv then
    return false
  end
  local okr, root = pcall(vault.root)
  if not okr or type(root) ~= "string" then
    return false
  end
  local area = id:match("^(.-)/")
  return vim.fn.isdirectory(root .. "/" .. area .. "/ROADMAP") == 1
end

---Whether the editor is in a charwise, linewise or blockwise visual mode right now (the menu is opened from it).
---@return boolean
local function in_visual()
  local m = vim.fn.mode()
  return m == "v" or m == "V" or m == "\22"
end

---The entries for the current buffer and cursor.
---@return table[] items
function M.items()
  local items = {}
  local visual = in_visual()
  -- the menu closes before `cmd` runs; leaving visual mode sets the marks `'<` and `'>` the range reads
  items[#items + 1] = {
    name = visual and "Task from the selection" or "Task from this line",
    rtxt = visual and ":'<,'>Tasks new" or ":.Tasks new",
    cmd = function()
      vim.cmd(visual and "'<,'>Tasks new" or ".Tasks new")
    end,
  }
  local id = M.task_id(vim.fn.expand("<cWORD>"))
  if id and in_vault(id) then
    items[#items + 1] = {
      name = "Open task " .. id,
      rtxt = ":Tasks open",
      cmd = function()
        vim.cmd({ cmd = "Tasks", args = { "open", id } })
      end,
    }
  end
  return items
end

---The submenu ui.nvim composes (nil: nothing to show).
---@param label? string
---@return table|nil
function M.submenu(label)
  if not M.enabled() then
    return nil
  end
  local items = M.items()
  if #items == 0 then
    return nil
  end
  return { name = label or "Tasks", items = items }
end

local registered = false

---Hand the module to ui.nvim's menu, once per session (a second `setup` must not add the submenu twice). Without
---ui.nvim, or with an older one that cannot register, nothing happens.
---@return boolean registered  # whether this call registered it
function M.register()
  if registered then
    return false
  end
  local ok, menu = pcall(require, "ui.menu")
  if not ok or type(menu) ~= "table" or type(menu.register_contributor) ~= "function" then
    return false
  end
  registered =
    pcall(menu.register_contributor, { name = "tasks", module = "tasks_nvim.integrations.menu" })
  return registered
end

return M
