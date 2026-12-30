---@module 'tasks_nvim.time_assets'
-- @scans-data: the folders it lists and the paths it names are task vaults, never the files of this plugin
---@brief Attachments of a calendar entry. An entry is bound to an attachment by its stable key (`aid`, `time_entries`),
--- not its place `#n`, so the binding survives a move or an import. The files lie in a folder of their own per entry,
--- `<area>/<TIME|STUDY>/assets/<aid>/<kind>/<name>` (the kind is the subfolder, as a task's assets are laid out), so
--- an import that rewrites a day line never touches them. The files stay in the vault; a link the engine hands out is
--- a vault-relative path (`<area>/...`), never a path of this machine.

local fsio = require("tasks_nvim.fsio")
local te = require("tasks_nvim.time_entries")
local mutate = require("tasks_nvim.mutate")

local M = {}

local uv = vim.uv or vim.loop

---A plain asset file name: one path segment, a dot-extension, letters/digits/`_ . -` and a blank, at most 120 bytes.
---@param name any
---@return boolean
function M.is_name(name)
  return type(name) == "string"
    and #name >= 1
    and #name <= 120
    and not name:find("[/\\%z\1-\31\127]")
    and name ~= "."
    and name ~= ".."
    and name:match("^.+%.[%w]+$") ~= nil
end

---The folder that holds the assets of one entry (of one kind, or the entry's assets root without `kind`).
---@param root string
---@param area string
---@param calendar? string
---@param aid string
---@param kind? string
---@return string|nil dir       # absolute path
---@return string|nil rel       # vault-relative path (for a link; no path of this machine)
---@return string|nil err
function M.entry_dir(root, area, calendar, aid, kind)
  if not te.is_aid(aid) then
    return nil, nil, "aid holds 6 to 32 lowercase letters and digits"
  end
  local sub
  if kind ~= nil then
    sub = mutate.ASSET_KIND_DIRS[kind]
    if not sub then
      return nil, nil, "asset kind must be " .. mutate.ASSET_KINDS_TEXT
    end
  end
  local cal = (calendar == "study") and "STUDY" or "TIME"
  local rel = area .. "/" .. cal .. "/" .. mutate.ASSETS_DIR .. "/" .. aid
  if sub then
    rel = rel .. "/" .. sub
  end
  return root .. "/" .. rel, rel, nil
end

---Add a name a counter so it does not clash: `shot.png` -> `shot-2.png`.
---@param name string
---@param n integer
---@return string
local function with_counter(name, n)
  local stem, ext = name:match("^(.*)(%.[%w]+)$")
  return ("%s-%d%s"):format(stem or name, n, ext or "")
end

---Place `src` as an asset of the entry `aid`, under `kind`, with `name` (a counter is added until a name is free when
---`exact` is not set). The file is copied whole (`fsio.copy_whole`), so the target is whole or not there.
---@param root string
---@param area string
---@param calendar string|nil
---@param aid string
---@param kind string
---@param src string                 # a file the caller of the engine put ready; its bytes are copied
---@param name string                # a plain file name (`M.is_name`)
---@param exact? boolean             # a name that is taken is `exists`, never a counter
---@return table|nil res             # { name, kind, link } on success (link: vault-relative)
---@return string|nil err
---@return string|nil code           # "exists" when `exact` and the name is taken
function M.place(root, area, calendar, aid, kind, src, name, exact)
  local dir, rel, derr = M.entry_dir(root, area, calendar, aid, kind)
  if not dir then
    return nil, derr, "invalid_argument"
  end
  if not M.is_name(name) then
    return nil, "an asset name is one plain file name with an extension", "invalid_argument"
  end
  local tries = exact and 1 or 50
  for n = 1, tries do
    local try = n == 1 and name or with_counter(name, n)
    local ok, cerr = fsio.copy_whole(src, dir .. "/" .. try)
    if ok then
      return { name = try, kind = kind, link = rel .. "/" .. try }, nil, nil
    end
    if not fsio.is_copy_exists(cerr) then
      return nil, tostring(cerr), "io"
    end
    if exact then
      return nil, "an asset of this name is there already", "exists"
    end
  end
  return nil, "too many assets of this name", "invalid_argument"
end

---The assets of one entry, by kind then name. A missing folder is no error (no assets yet).
---@param root string
---@param area string
---@param calendar? string
---@param aid string
---@return { name: string, kind: string, link: string }[]
function M.list(root, area, calendar, aid)
  local out = {}
  if not te.is_aid(aid) then
    return out
  end
  -- the known kinds in a stable order, each its own subfolder
  local kinds = {}
  for kind in pairs(mutate.ASSET_KIND_DIRS) do
    kinds[#kinds + 1] = kind
  end
  table.sort(kinds)
  for _, kind in ipairs(kinds) do
    local dir, rel = M.entry_dir(root, area, calendar, aid, kind)
    if dir and fsio.is_dir(dir) then
      local names = {}
      local scan = uv.fs_scandir(dir)
      if scan then
        while true do
          local nm, ty = uv.fs_scandir_next(scan)
          if not nm then
            break
          end
          if ty == "file" and M.is_name(nm) then
            names[#names + 1] = nm
          end
        end
      end
      table.sort(names)
      for _, nm in ipairs(names) do
        out[#out + 1] = { name = nm, kind = kind, link = rel .. "/" .. nm }
      end
    end
  end
  return out
end

---Remove one asset of an entry. A missing file is `not_found`. The then empty folders are taken away (only empty ones).
---@param root string
---@param area string
---@param calendar? string
---@param aid string
---@param kind string
---@param name string
---@return boolean ok
---@return string|nil err
---@return string|nil code
function M.remove(root, area, calendar, aid, kind, name)
  local dir, _, derr = M.entry_dir(root, area, calendar, aid, kind)
  if not dir then
    return false, derr, "invalid_argument"
  end
  if not M.is_name(name) then
    return false, "an asset name is one plain file name with an extension", "invalid_argument"
  end
  local path = dir .. "/" .. name
  if not fsio.is_file(path) then
    return false, "no such asset", "not_found"
  end
  local ok, rerr = fsio.remove(path)
  if not ok then
    return false, tostring(rerr), "io"
  end
  -- take the kind folder and the entry folder away when they are empty; rmdir only removes empty ones
  pcall(uv.fs_rmdir, dir)
  local base = M.entry_dir(root, area, calendar, aid)
  if base then
    pcall(uv.fs_rmdir, base)
  end
  return true, nil, nil
end

return M
