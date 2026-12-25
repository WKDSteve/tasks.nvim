---@module 'tasks_nvim.link_index'
---@brief Which files each file of a vault links to, kept on disk, so that a move need not read every file.
---@description
--- After a move `relink.follow` has to find the files that link to the moved one. Reading them all is quick while the
--- system has them in its cache and takes many seconds when it has not (the first `done` after a start). This index keeps
--- the relative links of each file, resolved to what they name; a file is asked for its stamp and read only when that
--- changed. What the index names is read again before anything is written: it only says which files are worth a look.
---
--- Never stale: the stamp is size, modification time, change time and file number. The change time moves with every
--- write, rename and copy, also with one that sets the modification time back. A file touched within `RACY_SECONDS`
--- before it was read is not kept (a second write could carry the same time). The whole index is dropped when the code
--- that finds links changed. A damaged file, or one that cannot be written, only costs the time to read the vault.
---
--- It lies in the git folder of the checkout (`<git dir>/tasks-nvim/links-<id>.mpack`): it belongs to these files,
--- needs no ignore rule and goes with a worktree that is removed. A vault without git has none.

local fsio = require("tasks_nvim.fsio")
local gitbusy = require("tasks_nvim.gitbusy")
local mdlinks = require("tasks_nvim.mdlinks")

local uv = vim.uv or vim.loop

local M = {}

---The version of the file layout.
M.FORMAT = 1

---A file this young may change again without a new time.
M.RACY_SECONDS = 2

---The clock (seconds); a seam for specs.
---@type fun(): number
M.clock = os.time

---What the last index did, for the specs and a measurement.
M.counts = { hits = 0, reads = 0 }

local is_windows = require("lib.nvim.cross.platform.is_windows")()

---@param p string
---@return string
local function fold(p)
  p = fsio.norm(p)
  return is_windows and p:lower() or p
end

---@param st table
---@return string
local function stamp(st)
  return ("%.0f:%d.%d:%d.%d:%.0f"):format(
    st.size,
    st.mtime.sec,
    st.mtime.nsec,
    st.ctime.sec,
    st.ctime.nsec,
    st.ino or 0
  )
end

---A string that changes with the code that finds and resolves links.
---@return string
local function code_stamp()
  local parts = { tostring(M.FORMAT) }
  for _, fn in ipairs({ mdlinks.scan, stamp }) do
    parts[#parts + 1] = fsio.read(debug.getinfo(fn, "S").source:sub(2)) or ""
  end
  return vim.fn.sha256(table.concat(parts, "\n"))
end

---Where the index of the vault `root` lies, `nil` for a vault without git and for a host that cannot keep one (no
---`vim.mpack`: the web variant, which also writes nothing into a git folder).
---@param root string
---@return string|nil
function M.path(root)
  if not vim.mpack then
    return nil
  end
  local dir = gitbusy.git_dir(root)
  return dir and ("%s/tasks-nvim/links-%s.mpack"):format(dir, vim.fn.sha256(fold(root)):sub(1, 16))
end

---@class Tasks.LinkIndex
---@field private file string
---@field private root string                               # Folded, without a trailing slash.
---@field private code string
---@field private entries table<string, { [1]: string, [2]: string[] }>  # Folded path -> stamp, targets.
---@field private seen table<string, boolean>
---@field private dirty boolean
local Index = {}
Index.__index = Index

---The index of the vault `root` as it was left, empty when there is none to use; `nil` for a vault without git.
---@param root string
---@return Tasks.LinkIndex|nil
function M.open(root)
  local file = M.path(root)
  if not file then
    return nil
  end
  M.counts = { hits = 0, reads = 0 }
  local self = setmetatable({
    file = file,
    root = (fold(root):gsub("/+$", "")),
    code = code_stamp(),
    entries = {},
    seen = {},
    dirty = false,
  }, Index)
  local bytes = fsio.read(file)
  local ok, doc = pcall(vim.mpack.decode, bytes or "")
  if ok and type(doc) == "table" and doc.code == self.code and type(doc.entries) == "table" then
    self.entries = doc.entries
  end
  return self
end

---@param path string
---@return string  # Without the root when it lies below it (`/a/ROADMAP/x.md`), folded.
function Index:name(path)
  local p = fold(path)
  if p:sub(1, #self.root + 1) == self.root .. "/" then
    return p:sub(#self.root + 1)
  end
  return p
end

---What the relative links of the file `path` name, as `name` writes it; `nil` when the file cannot be read.
---@param path string
---@return string[]|nil
function Index:targets(path)
  local name = self:name(path)
  self.seen[name] = true
  -- the stamp is taken before the text: a write in between leaves an older stamp, and the next call reads again
  local st = uv.fs_stat(path)
  if not st then
    return nil
  end
  local now = stamp(st)
  local kept = self.entries[name]
  if type(kept) == "table" and kept[1] == now and type(kept[2]) == "table" then
    M.counts.hits = M.counts.hits + 1
    return kept[2]
  end
  M.counts.reads = M.counts.reads + 1
  local text = fsio.read(path, st)
  if not text then
    return nil
  end
  local dir, out, had = fsio.dirname(path), {}, {}
  for _, l in ipairs(mdlinks.scan(text)) do
    local abs = mdlinks.is_relative(l.target) and mdlinks.resolve(dir, l.target)
    local target = abs and self:name(abs)
    if target and not had[target] then
      had[target] = true
      out[#out + 1] = target
    end
  end
  if math.max(st.mtime.sec, st.ctime.sec) < M.clock() - M.RACY_SECONDS then
    self.entries[name] = { now, out }
    self.dirty = true
  elseif kept ~= nil then
    self.entries[name] = nil
    self.dirty = true
  end
  return out
end

---Whether the file `path` links to one of `names` (from `name`) or to something below it. A file that cannot be read
---counts as one that does: the caller looks itself.
---@param path string
---@param names string[]
---@return boolean
function Index:links_to(path, names)
  local targets = self:targets(path)
  if not targets then
    return true
  end
  for _, t in ipairs(targets) do
    for _, n in ipairs(names) do
      if t == n or t:sub(1, #n + 1) == n .. "/" then
        return true
      end
    end
  end
  return false
end

---Write the index when something changed. Files that `targets` was not asked for are dropped. A failure is silent.
function Index:save()
  local entries = {}
  for name, entry in pairs(self.entries) do
    if self.seen[name] then
      entries[name] = entry
    else
      self.dirty = true
    end
  end
  if not self.dirty then
    return
  end
  local ok, bytes = pcall(vim.mpack.encode, { code = self.code, entries = entries })
  if ok then
    pcall(fsio.write_atomic, self.file, bytes)
  end
  self.dirty = false
end

return M
