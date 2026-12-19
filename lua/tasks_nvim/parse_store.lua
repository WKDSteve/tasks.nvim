---@module 'tasks_nvim.parse_store'
---@brief The parsed task files kept on disk between processes (the vault gate runs in a fresh process every time).
---@description
--- `model.from_file` keeps every parsed file in memory, keyed by its path, mtime, size and read context; a fresh
--- process starts with nothing, and reading and parsing about 7500 task files is the floor of the gate. This module
--- writes that table to one file per vault under `stdpath("state")/tasks/parse` when a run ends and loads it when the
--- next starts, so a file that did not change is not read and parsed again. `state`, not `cache`: on Windows
--- `stdpath("cache")` lies below `%LOCALAPPDATA%`, which the Claude desktop app redirects for the programs it starts,
--- so the hub's engine and a command from such a session would each keep a file the other never sees;
--- `stdpath("state")` follows `$XDG_STATE_HOME` (set outside AppData on the maintainer's machines).
---
--- Never stale: a loaded entry is used exactly as an in-process one (the file's mtime, size and read context must
--- match, and a file younger than the racy window is never stored). On top of that the whole file is dropped when
--- the code that parses changed: its stamp is the name, mtime and size of every Lua file of this plugin and of
--- lib.nvim, so a new parser (or a new lib) never serves what an old one produced. A file that is damaged, from
--- another format version or unreadable is ignored (the run parses everything, as before).
---
--- Opt-in: only a process that asks loads and saves (`tasks ci`, the persistent engine of the hub through
--- `tasks_nvim.host.keep_parses`), never a library call or a spec.
--- `$TASKS_PARSE_CACHE=0` turns it off; `$TASKS_PARSE_CACHE_DIR` moves the folder.

local fsio = require("tasks_nvim.fsio")
local model = require("tasks_nvim.model")

local uv = vim.uv or vim.loop

local M = {}

---The version of the file layout; a change here drops every cache file.
M.FORMAT = 1

---Counts of the last `load`: entries read and entries dropped, for the specs and the measurement.
M.last = { loaded = 0 }

---`model.parse_cache_puts()` when `load` ran: a `save` after a run that parsed nothing new keeps the file as it is.
---@type integer|nil
local baseline = nil

---@return boolean
function M.enabled()
  return vim.env.TASKS_PARSE_CACHE ~= "0"
end

---@param root string
---@return string
function M.path(root)
  local dir = vim.env.TASKS_PARSE_CACHE_DIR
  if not dir or dir == "" then
    dir = vim.fn.stdpath("state") .. "/tasks/parse"
  end
  return fsio.norm(dir) .. "/parse-" .. vim.fn.sha256(fsio.norm(root)):sub(1, 16) .. ".mpack"
end

---@param dir string
---@param out string[]
local function stamp_dir(dir, out)
  for name, kind in vim.fs.dir(dir, { depth = 8 }) do
    if kind == "file" and name:sub(-4) == ".lua" then
      local st = uv.fs_stat(dir .. "/" .. name)
      out[#out + 1] = ("%s:%d.%d:%d"):format(
        name,
        st and st.mtime.sec or 0,
        st and st.mtime.nsec or 0,
        st and st.size or 0
      )
    end
  end
end

---The folder that holds the module `name` as `lua/<...>`: the first `lua/<top>` directory that `require` finds it in.
---@param name string
---@return string|nil
local function module_dir(name)
  local file = package.searchpath(name, package.path)
  if not file then
    local found = vim.api.nvim_get_runtime_file("lua/" .. name:gsub("%.", "/") .. ".lua", false)[1]
    file = found
  end
  if not file then
    return nil
  end
  return fsio.norm(file):match("^(.*)/[^/]+$")
end

---A string that changes whenever the code that parses a task file changes.
---@return string
function M.code_stamp()
  local parts = {}
  for _, mod in ipairs({ "tasks_nvim.model", "lib.nvim.fs.write.atomic" }) do
    local dir = module_dir(mod)
    if dir then
      -- the root of the module tree: `<...>/lua/tasks_nvim` and `<...>/lua/lib`
      local top = dir:match("^(.*/lua/[^/]+)") or dir
      parts[#parts + 1] = top
      local list = {}
      stamp_dir(top, list)
      table.sort(list)
      parts[#parts + 1] = table.concat(list, "|")
    end
  end
  return vim.fn.sha256(table.concat(parts, "\n"))
end

---Load the kept parses of the vault `root` into the parse table of `model`.
---@param root string
---@return integer loaded  # entries taken (0 when there is no usable file)
function M.load(root)
  M.last = { loaded = 0 }
  baseline = nil
  if not M.enabled() then
    return 0
  end
  local f = io.open(M.path(root), "rb")
  if not f then
    return 0
  end
  local bytes = f:read("*a")
  f:close()
  local okd, doc = pcall(vim.mpack.decode, bytes)
  if not okd or type(doc) ~= "table" or doc.format ~= M.FORMAT or doc.stamp ~= M.code_stamp() then
    return 0
  end
  if type(doc.entries) ~= "table" then
    return 0
  end
  local n = model.parse_cache_import(doc.entries)
  M.last.loaded = n
  baseline = model.parse_cache_puts()
  return n
end

---Write the parse table of `model` (the entries below `root`) to the cache file; a failure is silent (a cache).
---Nothing is written when `load` took the file and this run parsed no file anew. Entries of files that are gone are
---dropped.
---@param root string
---@return boolean ok  # false: nothing written
function M.save(root)
  if not M.enabled() or (baseline ~= nil and model.parse_cache_puts() == baseline) then
    return false
  end
  local entries = model.parse_cache_export(fsio.norm(root) .. "/")
  for path in pairs(entries) do
    if not uv.fs_lstat(path) then
      entries[path] = nil
    end
  end
  local okp, bytes =
    pcall(vim.mpack.encode, { format = M.FORMAT, stamp = M.code_stamp(), entries = entries })
  if not okp then
    return false
  end
  local ok = fsio.write_atomic(M.path(root), bytes)
  return ok == true
end

return M
