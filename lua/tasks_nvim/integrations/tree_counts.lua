---@module 'tasks_nvim.integrations.tree_counts'
-- @scans-data: the folders it lists and the paths it names are task vaults, never the files of this plugin
---@brief How many open tasks each area has, read from the generated index files and kept for a tree to look up.
---@description
--- A tree view asks for a badge while it draws a line, so the answer has to be a table lookup. This
--- module keeps that table. It never scans task files: per area it reads the head of
--- `<area>/ROADMAP/TASKS.md`, whose second line carries the count (`# <area> — offene Tasks (12)`),
--- which is one small read per area and stays that small in a vault with thousands of tasks.
---
--- The table changes in three ways:
---  - `refresh()`: every area, when a reader starts listening and when the vault changed
---  - `index.on_write`: this Neovim wrote or removed an index file (a task created, finished, moved)
---  - a file watcher per `<area>/ROADMAP` while somebody listens: another Neovim, the headless CLI or
---    a `git pull` wrote it. Non-recursive handles, one per area, at most `MAX_HANDLES`
---
--- Nothing is watched and nothing is read while nobody listens (`on_change`); the last listener that
--- leaves closes every handle.
---
--- An area that gets its `ROADMAP/` folder while a reader listens is watched from the first index this
--- Neovim writes there; one that somebody else creates is seen at the next `refresh()`. An index that
--- is out of date shows an out-of-date count; `:Tasks check` reports such an index.
---
--- Seam for specs: `M.start_watch` (the handle factory).

local fsio = require("tasks_nvim.fsio")
local index = require("tasks_nvim.index")
local soft = require("tasks_nvim.soft")
local vault = require("tasks_nvim.vault")

local uv = vim.uv or vim.loop

local M = {}

---At most this many folders are watched at once (one `fs_event` handle each); see
---`tasks_nvim.ui.dash_watch` for why there is a limit at all.
M.MAX_HANDLES = 400

---How much of an index file is read: the marker line and the heading are far shorter.
local HEAD_BYTES = 2048

---What a listener is told.
---@class Tasks.TreeCounts.Event
---@field areas? string[]   # The areas whose index changed; nil: all of them (another vault, the first read).
---@field counts boolean    # Whether a count changed (false: the same number of tasks, other rows).
---@field paths? string[]   # The badge keys that changed; nil: all of them.

---`real` is where the vault really is when `root` goes over a link (else nil): resolved once per `refresh()`.
---`others` are the names of the vault a tree has asked by and that lead to it over another link; `asked` is what each
---folder that was looked at for that leads to.
---@type { root: string|nil, real: string|nil, others: string[], asked: table<string, string>, counts: table<string, integer>, badges: table<string, table> }
local state = { root = nil, others = {}, asked = {}, counts = {}, badges = {} }

---@type table<integer, fun(event: Tasks.TreeCounts.Event)>
local listeners = {}
local next_listener = 0

---@type table<string, table>  area -> its watch handle
local handles = {}
local handle_count = 0
---@type fun()|nil
local unhook = nil

---One spelling for a path, the one a tree view uses for its keys: `/`-separated, the drive letter in
---upper case, no trailing slash.
M.norm = require("lib.nvim.fs.norm")

---The open tasks an index text announces in its heading, or nil when it is no generated index.
---@param head string  the first lines of the file
---@return integer|nil
function M.parse_count(head)
  if not index.is_generated(head) then
    return nil
  end
  local heading = fsio.lf(head):match("^[^\n]*\n(#[^\n]*)")
  local count = heading and heading:match("%((%d+)%)%s*$")
  return count and tonumber(count) or nil
end

-- What `read_count` found, by path, with the state of the file it was read from: a watcher asks again for every change
-- next to an index, and a `stat` costs a fraction of opening the file (a virus scanner looks at every open).
---@type table<string, { key: string, count: integer }>
local read = {}
-- A file written this recently is not remembered: a second write of the same length within one tick of the file
-- system's clock (some 15 ms under Windows) would leave every part of the key as it was.
local RACY_SECONDS = 2

---The count in the index file at `path`: 0 when there is none (an area without open tasks has no
---index) or when it is somebody's own `TASKS.md`.
---@param path string
---@return integer
function M.read_count(path)
  local st = uv.fs_stat(path)
  if not st then
    read[path] = nil
    return 0
  end
  -- Any write changes one of these: a new size, a new time, or (an atomic replace) a new file.
  local key = ("%d:%d:%d:%d:%d:%d"):format(
    st.ino,
    st.size,
    st.mtime.sec,
    st.mtime.nsec,
    st.ctime.sec,
    st.ctime.nsec
  )
  local hit = read[path]
  if hit and hit.key == key then
    return hit.count
  end
  local fd = uv.fs_open(path, "r", 292)
  if not fd then
    return 0
  end
  local head = uv.fs_read(fd, HEAD_BYTES, 0)
  uv.fs_close(fd)
  local count = type(head) == "string" and M.parse_count(head) or 0
  local settled = os.time() - st.mtime.sec >= RACY_SECONDS
  read[path] = type(head) == "string" and settled and { key = key, count = count } or nil
  return count
end

---The paths that carry the badge of an area: the area folder, `ROADMAP` and `ROADMAP/tasks`. For the vault of the last
---`refresh()` behind a link each of them twice, as the vault is spelled and where it really is: which of the two a tree
---has for its nodes depends on how it was opened (the working directory comes resolved, except on Windows). And once
---more for every other name a tree has asked by, see `M.badge`.
---@param root string
---@param area string
---@return string[]
function M.badge_paths(root, area)
  local out = {}
  local bases = { M.norm(root) }
  if root == state.root then
    bases[#bases + 1] = state.real
    vim.list_extend(bases, state.others)
  end
  for _, base in ipairs(bases) do
    local dir = base .. "/" .. area
    vim.list_extend(out, { dir, dir .. "/ROADMAP", dir .. "/ROADMAP/tasks" })
  end
  return out
end

---@param root string
---@param area string
---@param count integer
local function set_count(root, area, count)
  state.counts[area] = count > 0 and count or nil
  local badge = count > 0 and { text = tostring(count), hl = "Number", count = count } or nil
  for _, path in ipairs(M.badge_paths(root, area)) do
    state.badges[path] = badge
  end
end

---@param event Tasks.TreeCounts.Event
local function tell(event)
  for _, fn in pairs(listeners) do
    pcall(fn, event)
  end
end

---The vault the counts belong to, as it was at the last `refresh()` (no file access).
---@return string|nil
function M.root()
  return state.root
end

---The badge of a path, or nil. This is what a decorator's `get` calls while a tree draws: a table lookup.
---
---Except for a path that ends like that of an area with open tasks and is not in the table: the tree may have been
---opened through a link of its own (Windows keeps it in the working directory). Where such a folder leads is looked up
---once until the next change of the vault; when it is the vault, the table has that name of it, too, from then on.
---@param path string
---@return table|nil
function M.badge(path)
  local badge = state.badges[path]
  if badge or not state.root or path:sub(1, 2) == "//" then
    return badge
  end
  local base, area = path:gsub("/ROADMAP/tasks$", ""):gsub("/ROADMAP$", ""):match("^(.+)/([^/]+)$")
  if not base or not state.counts[area] then
    return nil
  end
  if not state.asked[base] then
    state.asked[base] = M.norm(fsio.real_dir(base))
    if fsio.same_path(state.asked[base], state.real or M.norm(state.root)) then
      state.others[#state.others + 1] = base
      for name, count in pairs(state.counts) do
        set_count(state.root, name, count)
      end
    end
  end
  return state.badges[path]
end

---Every path that has a badge (the table itself: read it, do not change it).
---@return table<string, table>
function M.badges()
  return state.badges
end

---@param area string
---@return integer
function M.count(area)
  return state.counts[area] or 0
end

---The areas with open tasks, sorted by name.
---@return { name: string, count: integer }[]
function M.areas()
  local out = {}
  for name, count in pairs(state.counts) do
    out[#out + 1] = { name = name, count = count }
  end
  table.sort(out, function(a, b)
    return a.name < b.name
  end)
  return out
end

---Read one area again and tell the listeners. `force` tells them even when the count is the same
---(the rows of the index changed: a status, a title).
---@param area string
---@param force? boolean
---@return boolean changed  whether the count changed
function M.refresh_area(area, force)
  local root = state.root
  if not root then
    return false
  end
  local before = state.counts[area] or 0
  local count = M.read_count(vault.index_path(root, area))
  local changed = count ~= before
  if changed then
    set_count(root, area, count)
  end
  if changed or force then
    tell({
      areas = { area },
      counts = changed,
      paths = changed and M.badge_paths(root, area) or {},
    })
  end
  return changed
end

---Read every area of the vault again. Without a vault the table is emptied. `silent` tells nobody: for
---a caller that is itself answering a tree (a listener that asked the tree to read again from inside
---that answer would re-enter it).
---@param silent? boolean
---@return boolean changed  whether anything differs from before
function M.refresh(silent)
  local root = vault.root()
  local counts, real = {}, nil
  if root then
    real = M.norm(fsio.real_dir(root))
    if real == M.norm(root) then
      real = nil
    end
    for _, area in ipairs(vault.areas(root)) do
      local count = M.read_count(vault.index_path(root, area.name))
      if count > 0 then
        counts[area.name] = count
      end
    end
  end
  local same = root == state.root and real == state.real and vim.deep_equal(counts, state.counts)
  if same then
    return false
  end
  state = { root = root, real = real, others = {}, asked = {}, counts = {}, badges = {} }
  if root then
    for area, count in pairs(counts) do
      set_count(root, area, count)
    end
  end
  if not silent then
    tell({ counts = true })
  end
  return true
end

---The handle factory: `lib.nvim.fs.watch.start`, or nil without it.
---@type (fun(path: string, on_change: fun(), opts: table): table|nil, string|nil)|nil
M.start_watch = nil

local function stop_watching()
  for _, handle in pairs(handles) do
    pcall(handle.stop)
  end
  handles = {}
  handle_count = 0
end

---Watch `<area>/ROADMAP`, when the area has that folder and is not watched yet.
---@param area string
local function watch_area(area)
  local root = state.root
  if not root or handles[area] or handle_count >= M.MAX_HANDLES then
    return
  end
  local start = M.start_watch
  if not start then
    local watch = soft.check({ "start" }, pcall(require, "lib.nvim.fs.watch"))
    start = watch and watch.start
  end
  local dir = root .. "/" .. area .. "/ROADMAP"
  if not start or not fsio.is_dir(dir) then
    return
  end
  -- No filter by file name: an atomic write ends on the name of its temp file as often as on
  -- `TASKS.md`. Reading the head again is cheap, and little else happens in `ROADMAP/` itself.
  local handle = start(dir, function()
    vim.schedule(function()
      if state.root == root then
        M.refresh_area(area, true)
      end
    end)
  end, { debounce_ms = 150 })
  if handle then
    handles[area] = handle
    handle_count = handle_count + 1
  end
end

---Watch `<area>/ROADMAP` of every area that has one.
local function start_watching()
  stop_watching()
  local root = state.root
  if not root then
    return
  end
  for _, area in ipairs(vault.areas(root)) do
    watch_area(area.name)
  end
end

---Listen for changes. The first listener has the vault read and the watchers started (a moment later,
---see below), the last one that leaves stops them.
---@param fn fun(event: Tasks.TreeCounts.Event)
---@return fun() remove
function M.on_change(fn)
  next_listener = next_listener + 1
  local id = next_listener
  local first = next(listeners) == nil
  listeners[id] = fn
  if first then
    unhook = index.on_write(function(root, result)
      if state.root and fsio.same_path(root, state.root) then
        M.refresh_area(result.area, true)
        -- an area that got its first task (and with it `ROADMAP/`) while a tree listens: from now
        -- on what others write there is seen too
        watch_area(result.area)
      end
    end)
    -- Not in this call: a tree subscribes while it opens, and reading the heads of a large vault takes
    -- tens of milliseconds. The tree draws first, the badges arrive with the event.
    vim.schedule(function()
      if next(listeners) ~= nil then
        -- told in any case: a silent read in between (the view was shown first) changed the table
        -- without a word
        if not M.refresh() then
          tell({ counts = true })
        end
        start_watching()
      end
    end)
  end
  return function()
    listeners[id] = nil
    if next(listeners) == nil then
      stop_watching()
      if unhook then
        unhook()
        unhook = nil
      end
    end
  end
end

---Read the vault again and watch what is there now (after `:TasksVault switch`, or by hand).
function M.reload()
  M.refresh()
  if next(listeners) ~= nil then
    start_watching()
  end
end

---How many folders are watched right now (for `:checkhealth` and the specs).
---@return integer
function M.watched()
  return handle_count
end

return M
