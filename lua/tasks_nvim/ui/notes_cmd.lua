---@module 'tasks_nvim.ui.notes_cmd'
---@brief `:Tasks notes [area] [words]`: the notes (reference works) in a float, `<CR>` opens one.
---@description
--- A thin layer over `tasks_nvim.reports` and the filter of `tasks_nvim.notes` (what `tasks reports --kind=reference`
--- prints).

local fsio = require("tasks_nvim.fsio")
local list_float = require("tasks_nvim.ui.list_float")
local notes = require("tasks_nvim.notes")
local notify = require("lib.nvim.notify").create("[tasks]")
local reports = require("tasks_nvim.reports")
local vault = require("tasks_nvim.vault")

local M = {}

---@class Tasks.NotesAsk
---@field area? string    # An area or group; nil: every area.
---@field tag? string
---@field search? string  # Every word, in title, tags and text.

---@param root string
---@param ask Tasks.NotesAsk
---@return { lines: string[], path: table<integer, string> }|nil view
---@return string|nil err
function M.read(root, ask)
  local set
  if ask.area then
    local scope = vault.area_scope(root, ask.area)
    if not scope then
      return nil, "unknown area: " .. fsio.clean(ask.area)
    end
    set = scope.set
  end
  return fsio.read_scope(function()
    local list, errors = reports.all(root, set)
    local view = { lines = {}, path = {} }
    for _, r in ipairs(list) do
      if r.kind == "reference" and notes.matches(r, ask) then
        local tags = #r.tags > 0 and ("  [%s]"):format(table.concat(r.tags, ", ")) or ""
        view.lines[#view.lines + 1] = ("%s  %s  (%s)%s"):format(
          r.area,
          fsio.clean(r.title),
          r.date or "no day",
          fsio.clean(tags)
        )
        view.path[#view.lines] = r.path
      end
    end
    if #view.lines == 0 then
      view.lines[1] = "no notes"
    end
    for _, e in ipairs(errors) do
      view.lines[#view.lines + 1] = "skipped " .. fsio.clean(tostring(e))
    end
    vim.list_extend(view.lines, { "", "<CR> open   q close" })
    return view
  end)
end

---@param root string
---@param ask Tasks.NotesAsk
---@return integer|nil win
function M.open(root, ask)
  local view, err = M.read(root, ask)
  if not view then
    notify.error(tostring(err))
    return nil
  end
  local parts = { ask.area or "all areas" }
  if ask.tag then
    parts[#parts + 1] = "tag " .. ask.tag
  end
  if ask.search then
    parts[#parts + 1] = ask.search
  end
  local title = (" Notes: %s "):format(fsio.clean(table.concat(parts, ", ")))
  local float = list_float.open(view.lines, title, "tasks-notes")
  float.map("<CR>", function()
    local path = view.path[vim.api.nvim_win_get_cursor(float.win)[1]]
    if not path then
      return
    end
    float.close()
    vim.cmd.edit(vim.fn.fnameescape(path))
  end, "tasks: open the note")
  return float.win
end

---@param ctx table  the context of the composer route
function M.run(ctx)
  local root, err = vault.root()
  if not root then
    notify.error(tostring(err))
    return
  end
  local area = ctx.args.area
  if area == "all" then
    area = nil
  end
  M.open(root, { area = area, tag = ctx.flags.tag, search = ctx.args.search })
end

return M
