---@module 'tasks_nvim.backlog_cache'
-- @scans-data: the folders it watches are task vaults, never the files of this plugin
---@brief The finished tasks of one area, kept between calls of a long-running engine (the hub).
---@description
--- `scan.backlog` lists the Backlog folders and asks the parse cache for every file: a hit is still an `lstat` per
--- file, about half a second for 4000 files on Windows, on every call. This cache keeps the finished tasks of an area
--- with the modification time of every folder below its `Backlog/FEATURES` and `Backlog/TASKS` (the buckets and the
--- folders of folder tasks) and with each task's `done` day. A call that finds every folder as it was returns the
--- kept list (a stat per folder, not per file); a folder that changed scans the area again through `scan.backlog`
--- (whose parse cache reads only the files that changed).
---
--- Why the folders: every write of the engine goes through a temp sibling and a rename, and git and most editors
--- write a new file as well, so a new, changed, moved or deleted task file touches its folder. A file changed in
--- place by hand does not: every `SWEEP_SECONDS` a call scans the area anyway (each file stat'ed), so such a change
--- shows up after that at the latest. A folder whose time is younger than `RACY_SECONDS` is not trusted (the same rule
--- as the parse cache): the next call scans again.
---
--- The kept tasks are shared between calls: read them, never change them. Not its job: filtering or the figures
--- (`contract.finished`).

local model = require("tasks_nvim.model")
local scan = require("tasks_nvim.scan")
local sync_guard = require("tasks_nvim.sync_guard")
local vault = require("tasks_nvim.vault")

local uv = vim.uv or vim.loop

local M = {}

---Seconds after which a call scans the area again even when no folder changed (catches a file edited in place).
M.SWEEP_SECONDS = 60

---A folder this young may still change within the timestamp's resolution: it is never trusted.
local RACY_SECONDS = 2

---The clock (seconds); a spec replaces it to step over `SWEEP_SECONDS`.
---@type fun(): number
M.clock = os.time

---@class Tasks.BacklogEntry
---@field task Tasks.Task      # The finished task as `scan.backlog` reads it (shared: read only).
---@field done string|nil      # The day in its file name (`model.done_date`), nil for a file without one.

---@class Tasks.BacklogCacheEntry
---@field dirs table<string, string|false>  # Folder -> its mtime stamp (`false`: it did not exist).
---@field entries Tasks.BacklogEntry[]      # Newest `done` first, the same day by id; undated ones last.
---@field tasks Tasks.Task[]                # The same tasks in the order `scan.backlog` gives (path order).
---@field errors string[]
---@field copies Tasks.SyncCopy[]           # The conflict copies the scan came across (they are no tasks).
---@field swept number                     # `M.clock()` of the scan.
---@field trusted boolean                  # False when a folder was too young to be trusted.

---@type table<string, Tasks.BacklogCacheEntry>
local cache = {}

---What a call did, for the specs and a measurement: `hits` (served from the cache) and `scans`.
M.counts = { hits = 0, scans = 0 }

---Forget everything (a spec that rewrites folders within the racy window needs no call: such folders are not trusted).
function M.reset()
  cache = {}
  M.counts = { hits = 0, scans = 0 }
end

---@param path string
---@return string|false stamp
---@return number|nil sec
local function stamp(path)
  local st = uv.fs_stat(path)
  if not st or st.type ~= "directory" then
    return false, nil
  end
  return ("%d.%d"):format(st.mtime.sec, st.mtime.nsec), st.mtime.sec
end

---@param path string
---@return string
local function parent(path)
  return (path:gsub("[/\\][^/\\]*$", ""))
end

---@param root string
---@param area string
---@return Tasks.BacklogCacheEntry|nil entry
---@return string|nil err
local function build(root, area)
  M.counts.scans = M.counts.scans + 1
  local buckets = {
    vault.backlog_dir(root, area, "FEATURES"),
    vault.backlog_dir(root, area, "TASKS"),
  }
  -- the folders are stamped BEFORE the files are read: a write in between leaves an older stamp, so the next call
  -- sees a change and scans again (never a new list kept under the old stamp of a folder it missed)
  local dirs, young = {}, false
  local limit = M.clock() - RACY_SECONDS
  local function note(dir)
    if dirs[dir] == nil then
      local s, sec = stamp(dir)
      dirs[dir] = s
      young = young or (sec ~= nil and sec >= limit)
    end
  end
  for _, b in ipairs(buckets) do
    note(b)
  end
  local copies, tasks, errors = sync_guard.collecting(function()
    return scan.backlog(area, { root = root })
  end)
  if not tasks then
    return nil, type(errors) == "string" and errors or "cannot read the Backlog of " .. area
  end
  local entries = {}
  for _, t in ipairs(tasks) do
    -- the folder of a folder task (`<bucket>/<slug>/<slug>.md`); a plain file's folder is its bucket
    note(parent(t.path))
    entries[#entries + 1] = { task = t, done = model.done_date(t.path) }
  end
  table.sort(entries, function(a, b)
    local da, db = a.done or "", b.done or ""
    if da ~= db then
      return da > db
    end
    return a.task.id < b.task.id
  end)
  return {
    dirs = dirs,
    entries = entries,
    tasks = tasks,
    errors = type(errors) == "table" and errors or {},
    copies = copies,
    swept = M.clock(),
    trusted = not young,
  }
end

---@param entry Tasks.BacklogCacheEntry
---@return boolean
local function still_valid(entry)
  if not entry.trusted or M.clock() - entry.swept >= M.SWEEP_SECONDS then
    return false
  end
  for dir, was in pairs(entry.dirs) do
    if stamp(dir) ~= was then
      return false
    end
  end
  return true
end

---@param root string
---@param area string
---@return Tasks.BacklogCacheEntry|nil entry
---@return string|nil err
local function lookup(root, area)
  local key = root .. "\0" .. area
  local entry = cache[key]
  if entry and still_valid(entry) then
    M.counts.hits = M.counts.hits + 1
    sync_guard.report(entry.copies)
    return entry, nil
  end
  local fresh, err = build(root, area)
  cache[key] = fresh
  if fresh then
    sync_guard.report(fresh.copies)
  end
  return fresh, err
end

---The finished tasks of `area` in the vault `root`, newest `done` first (undated last), with the scan's errors.
---@param root string
---@param area string
---@return Tasks.BacklogEntry[]|nil entries  # shared between calls: read only
---@return string[]|string errors            # the scan's errors, or the failure when `entries` is nil
function M.entries(root, area)
  local entry, err = lookup(root, area)
  if not entry then
    return nil, err or "cannot read the Backlog"
  end
  return entry.entries, entry.errors
end

---The finished tasks of `area` as `scan.backlog` gives them (path order), with the scan's errors.
---@param root string
---@param area string
---@return Tasks.Task[]|nil tasks  # shared between calls: read only
---@return string[]|string errors  # the scan's errors, or the failure when `tasks` is nil
function M.tasks(root, area)
  local entry, err = lookup(root, area)
  if not entry then
    return nil, err or "cannot read the Backlog"
  end
  return entry.tasks, entry.errors
end

return M
