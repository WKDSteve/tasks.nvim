---@module 'tasks_nvim.events'
---@brief `User TasksChanged`: tell the rest of the editor that the open tasks of an area changed.
---@description
--- Whoever shows something about tasks (a statusline count, a badge) reads again when it hears this event
--- instead of asking every few seconds. `index.write_area` calls `note` after it wrote or removed an index
--- file; the event follows on the main loop, one for everything written in the same tick.
---
--- Off until `setup()` enables it: the headless CLI, the hub's engine and the MCP server never call `setup()`,
--- so nothing there changes. While it is on, `note` only keeps the two texts; they are compared when the event
--- is sent, after the write returned.
---
--- `data` of the event (a contract, described in the README):
---   vault  string                   the vault folder
---   areas  string[]                 the areas whose index was written or removed, sorted
---   slugs  table<string, string[]>  per area the slugs whose row came, went or changed, sorted
---
--- Not its job: writes of other processes (another Neovim, the CLI, a `git pull`); the file watchers of
--- `tasks_nvim.integrations.tree_counts` see those.

local M = {}

---@class Tasks.ChangedData
---@field vault string
---@field areas string[]
---@field slugs table<string, string[]>

---@class Tasks.PendingWrite
---@field area string
---@field before string|nil
---@field after string|nil

local enabled = false

---What was written since the last event, per vault.
---@type table<string, Tasks.PendingWrite[]>
local pending = {}

---The task rows of an index text by slug.
---@param text string|nil
---@return table<string, string>
local function rows(text)
  local out = {}
  for line in (text or ""):gmatch("[^\r\n]+") do
    -- the first link that ends its cell: a `|` in a title is escaped, so `) |` cannot stand in one
    local target = line:sub(1, 2) == "| " and line:match("^|.-%]%(tasks/([^)]*)%.md%) |")
    if target then
      local slug = target:match("[^/]*$"):gsub("%%(%x%x)", function(hex)
        return string.char(tonumber(hex, 16))
      end)
      out[slug] = line
    end
  end
  return out
end

---The slugs whose row differs between two index texts (nil: no index), sorted.
---@param before string|nil
---@param after string|nil
---@return string[]
function M.changed_slugs(before, after)
  local old, new = rows(before), rows(after)
  local out = {}
  for slug, line in pairs(new) do
    if old[slug] ~= line then
      out[#out + 1] = slug
    end
  end
  for slug in pairs(old) do
    if new[slug] == nil then
      out[#out + 1] = slug
    end
  end
  table.sort(out)
  return out
end

---@param root string
---@param writes Tasks.PendingWrite[]
---@return Tasks.ChangedData
local function data_of(root, writes)
  local sets = {}
  for _, w in ipairs(writes) do
    sets[w.area] = sets[w.area] or {}
    for _, slug in ipairs(M.changed_slugs(w.before, w.after)) do
      sets[w.area][slug] = true
    end
  end
  local areas, slugs = {}, {}
  for area, set in pairs(sets) do
    areas[#areas + 1] = area
    local list = vim.tbl_keys(set)
    table.sort(list)
    slugs[area] = list
  end
  table.sort(areas)
  return { vault = root, areas = areas, slugs = slugs }
end

local function flush()
  local todo = pending
  pending = {}
  for root, writes in pairs(todo) do
    -- Neovim reports an autocommand that raises and goes on; the `pcall` keeps what is left (one that throws through,
    -- another vault's data) from stopping the events of the other vaults.
    pcall(function()
      vim.api.nvim_exec_autocmds("User", {
        pattern = "TasksChanged",
        modeline = false,
        data = data_of(root, writes),
      })
    end)
  end
end

---An index file changed on disk. `before` and `after` are its texts, nil where there was or is none.
---@param root string
---@param area string
---@param before string|nil
---@param after string|nil
function M.note(root, area, before, after)
  if not enabled then
    return
  end
  if next(pending) == nil then
    vim.schedule(flush)
  end
  pending[root] = pending[root] or {}
  table.insert(pending[root], { area = area, before = before, after = after })
end

---Send the event from now on (`setup()` does this).
function M.enable()
  enabled = true
end

---Send nothing any more, and drop what waits. For specs.
function M.disable()
  enabled = false
  pending = {}
end

return M
