---@module 'tasks_nvim.sync_guard'
-- @scans-data
---@brief What a vault inside the folder of a sync service (OneDrive, Dropbox, Syncthing, ...) needs to lose nothing.
---@description
--- A sync service puts files into the vault that no one wrote as a task: the CONFLICT COPY of a file two devices
--- changed. It is recognised by its name, is no task (nor plan, meeting, ...) and is told by `check`
--- (`sync-conflict`); nothing here deletes or merges one.
---
--- Two kinds of names:
---  - clear ones, which nobody gives a task: `x (Ann's conflicted copy 2026-12-25).md`, `x.sync-conflict-….md`,
---    `x_conf(1).md`, `x (In Konflikt stehende Kopie …).md`. They count alone, also when the original is gone.
---  - ambiguous ones: `x (1).md` and `x-<COMPUTER>.md`. They count only when `x.md` lies beside them AND both files name
---    the same `title` and the same `created`; the generated `ROADMAP/TASKS.md` has no frontmatter and counts by its
---    heading. Two files that only open alike (one title and no `created`, or without frontmatter the same first line)
---    are only a suspicion. Whatever is not sure (another title, no title, a file that cannot be read) stays the file
---    it was.
---
--- What cannot be read safely (`fsio.online_only`) or was cut in half by a sync (`fsio.is_damaged`) is `fsio`'s part.

local fsio = require("tasks_nvim.fsio")

local M = {}

---@class Tasks.SyncCopy
---@field path string
---@field original string        # The path the file is a copy of; it need not be there (see `original_there`).
---@field original_there boolean

---Words a service writes in brackets behind the name, in lower case.
local BRACKET_WORDS = { "conflicted copy", "in konflikt stehende kopie", "konfliktkopie" }

---The name (without `.md`) a clear conflict name is a copy of.
---@param stem string
---@return string|nil original
local function clear_original(stem)
  local before = stem:match("^(.+)%.sync%-conflict%-%d+%-%d+[%w%-]*$")
    or stem:match("^(.+)_conf%(%d+%)$")
  if before then
    return before
  end
  -- `x (Ann's conflicted copy 2026-12-25 (1))`: the bracket that says it, up to the end of the name
  local from = 1
  while true do
    local at = stem:find(" (", from, true)
    if not at then
      return nil
    end
    local words = stem:match("^[^()]*", at + 2):lower()
    if at > 1 and stem:sub(-1) == ")" then
      for _, w in ipairs(BRACKET_WORDS) do
        if words:find(w, 1, true) then
          return stem:sub(1, at - 1)
        end
      end
    end
    from = at + 1
  end
end

---The names (without `.md`) an ambiguous name may be a copy of, the longest first. The name of a computer needs a
---capital letter to count: `alpha-laptop` is a slug like any other.
---@param stem string
---@return string[]
local function possible_originals(stem)
  local numbered = stem:match("^(.+) %(%d+%)$")
  if numbered then
    return { numbered }
  end
  local out = {}
  for i = #stem - 1, 2, -1 do
    if stem:sub(i, i) == "-" then
      local suffix = stem:sub(i + 1)
      if not suffix:match("^[%w%-]+$") then
        break
      end
      if suffix:find("%u") then
        out[#out + 1] = stem:sub(1, i - 1)
      end
    end
  end
  return out
end

---@param path string
---@return string|nil  its text, LF only and without a BOM
local function read_text(path)
  local text = fsio.read(path)
  return text and (fsio.lf(text):gsub("^\239\187\191", ""))
end

---@param text string
---@return string|nil  the frontmatter block, a newline in front
local function frontmatter(text)
  local block = text:match("^%-%-%-\n(.-\n)%-%-%-")
  return block and "\n" .. block
end

---The first content line (blank lines and comment lines aside), of a heading without the count of the generated
---index: `# Area (12)` and `# Area (13)` are one heading.
---@param text string
---@return string|nil
local function first_line(text)
  for line in text:gmatch("[^\n]+") do
    if line:find("%S") and not line:match("^%s*<!%-%-.*%-%->%s*$") then
      if line:match("^# ") then
        line = line:gsub("%(%d+%)%s*$", "")
      end
      return fsio.trim(line)
    end
  end
  return nil
end

---What a file says it is: the `title` and `created` lines of its frontmatter as they stand in it; for the generated
---index, which has none, its heading. nil when that is missing.
---@param path string
---@param original string  # the file `path` may be a copy of, or `path` itself
---@return string|nil
local function identity(path, original)
  local text = read_text(path)
  if not text then
    return nil
  end
  local block = frontmatter(text)
  if not block then
    local generated = original:match("/ROADMAP/TASKS%.md$")
      and require("tasks_nvim.index").is_generated(text)
    return generated and first_line(text) or nil
  end
  local title = fsio.trim(block:match("\ntitle:([^\n]*)"))
  local created = fsio.trim(block:match("\ncreated:([^\n]*)"))
  if title == "" or created == "" then
    return nil
  end
  return title .. "\n" .. created
end

---How a file without a `created` opens: the `title` of its frontmatter, or without one its first line. nil for a file
---with a `created`, which `identity` judges.
---@param path string
---@return string|nil
local function opening(path)
  local text = read_text(path)
  if not text then
    return nil
  end
  local block = frontmatter(text)
  if not block then
    return first_line(text)
  end
  if fsio.trim(block:match("\ncreated:([^\n]*)")) ~= "" then
    return nil
  end
  local title = fsio.trim(block:match("\ntitle:([^\n]*)"))
  return title ~= "" and title or nil
end

---The conflict copy the file `path` is, or nil. `there(name)` says whether a file of that name lies in the same folder.
---@param path string
---@param there fun(name: string): boolean
---@return Tasks.SyncCopy|nil
local function judge(path, there)
  local dir, stem = path:match("^(.*)/([^/]+)%.md$")
  if not stem then
    return nil
  end
  local clear = clear_original(stem)
  if clear then
    return {
      path = path,
      original = dir .. "/" .. clear .. ".md",
      original_there = there(clear .. ".md"),
    }
  end
  for _, name in ipairs(possible_originals(stem)) do
    if there(name .. ".md") then
      local original = dir .. "/" .. name .. ".md"
      local own = identity(path, original)
      if own and own == identity(original, original) then
        return { path = path, original = original, original_there = true }
      end
      -- without a `created` there is less to go by: two machines may well each write a report, a `README-DE.md` is a
      -- translation. So it is only a suspicion, and nothing advises to delete it
      local line = opening(path)
      if line and line == opening(original) then
        return nil, { path = path, original = original, original_there = true }
      end
      return nil
    end
  end
  return nil
end

---The conflict copy the file `path` is, or nil; its folder is asked for the original.
---@param path string
---@return Tasks.SyncCopy|nil
function M.copy_at(path)
  path = fsio.norm(path)
  local copy = judge(path, function(name)
    return fsio.is_file(fsio.dirname(path) .. "/" .. name)
  end)
  return copy
end

---What `M.split` finds while `M.collecting` runs: a reader that lists files anyway learns of the copies from that pass.
---@type Tasks.SyncCopy[]|nil
local collector = nil

---Tell the copies to whoever is collecting. A list kept between calls (`backlog_cache`) tells its copies again with it.
---@param copies Tasks.SyncCopy[]
function M.report(copies)
  if collector then
    vim.list_extend(collector, copies)
  end
end

---Run `fn` and keep the conflict copies the listings inside it came across. A nested call keeps its own.
---@param fn fun(): any, any
---@return Tasks.SyncCopy[] copies  as found: a folder listed twice names its copies twice
---@return any first
---@return any second
function M.collecting(fn)
  local outer, found = collector, {}
  collector = found
  local ran, first, second = pcall(fn)
  collector = outer
  if not ran then
    error(first, 0)
  end
  return found, first, second
end

---Take the conflict copies out of a list of files.
---@param paths string[]  normalised; every file of the folders they lie in (the original is looked up among them)
---@return string[] kept  in the same order; the list itself when there is no copy
---@return Tasks.SyncCopy[] copies
---@return Tasks.SyncCopy[] suspects  reports that may be one (they stay in `kept`)
function M.split(paths)
  local copies, suspects, is_copy, set = {}, {}, {}, nil
  for _, path in ipairs(paths) do
    -- a slug has neither a capital nor a bracket: nearly every name is settled here
    local stem = path:match("([^/]+)%.md$")
    if stem and stem:find("[%u(.]") then
      if not set then
        set = {}
        for _, p in ipairs(paths) do
          set[p] = true
        end
      end
      local dir = fsio.dirname(path)
      local copy, suspect = judge(path, function(name)
        return set[dir .. "/" .. name] == true
      end)
      suspects[#suspects + 1] = suspect
      if copy then
        copies[#copies + 1] = copy
        is_copy[path] = true
      end
    end
  end
  if #copies == 0 then
    return paths, copies, suspects
  end
  M.report(copies)
  local kept = {}
  for _, path in ipairs(paths) do
    if not is_copy[path] then
      kept[#kept + 1] = path
    end
  end
  return kept, copies, suspects
end

---The conflict copies that lie beside the file `path`.
---@param path string
---@return Tasks.SyncCopy[]
function M.copies_of(path)
  path = fsio.norm(path)
  local dir = fsio.dirname(path)
  local paths = {}
  for name, kind in fsio.dir(dir) do
    if kind == "file" and name:find("%.md$") then
      paths[#paths + 1] = dir .. "/" .. name
    end
  end
  table.sort(paths)
  local _, copies = M.split(paths)
  local out = {}
  for _, c in ipairs(copies) do
    if fsio.same_path(c.original, path) then
      out[#out + 1] = c
    end
  end
  return out
end

---The names of some copies, for a message.
---@param copies Tasks.SyncCopy[]
---@return string
function M.names(copies)
  local names = {}
  for _, c in ipairs(copies) do
    names[#names + 1] = fsio.clean(vim.fs.basename(c.path))
  end
  return table.concat(names, ", ")
end

---Folders a sync service keeps, by the name of one of the folders of a path (lower case, plain prefix).
local SERVICE_FOLDERS = {
  { "onedrive", "OneDrive" },
  { "dropbox", "Dropbox" },
  { "google drive", "Google Drive" },
  { "googledrive", "Google Drive" },
  { "iclouddrive", "iCloud Drive" },
  { "com~apple~clouddocs", "iCloud Drive" },
  { "nextcloud", "Nextcloud" },
  { "owncloud", "ownCloud" },
}

---The folder of a sync service `path` lies in, or nil: by the names the services give their folders and by the marker
---Syncthing puts into each of its own. A folder of another name is not recognised.
---@param path string
---@return string|nil dir
---@return string|nil service
function M.service_folder(path)
  local dir = fsio.norm(path)
  while true do
    local name = vim.fs.basename(dir):lower()
    for _, s in ipairs(SERVICE_FOLDERS) do
      if name:sub(1, #s[1]) == s[1] then
        return dir, s[2]
      end
    end
    if fsio.is_dir(dir .. "/.stfolder") then
      return dir, "Syncthing"
    end
    local up = vim.fs.dirname(dir)
    if not up or up == dir then
      return nil
    end
    dir = up
  end
end

---The Git folder of the vault when it lies in the folder of a sync service. A worktree has only a file there: its Git
---folder is elsewhere.
---@param root string
---@return string|nil git
---@return string|nil service
function M.synced_git(root)
  local top, service = M.service_folder(root)
  if not top then
    return nil
  end
  local dir = fsio.norm(root)
  while true do
    if fsio.is_dir(dir .. "/.git") then
      return dir .. "/.git", service
    end
    if dir == top then
      return nil
    end
    dir = vim.fs.dirname(dir)
  end
end

---Whether the file `path` may be finished, moved, renamed or deleted: not while a conflict copy lies beside it (the copy
---would stay behind alone, with what the other device wrote), and not when it is damaged or not on this device.
---@param path string
---@param what string  the file as the message names it (an id)
---@return boolean ok
---@return string|nil err
---@return table|nil info  `{ code = "forbidden" }`
function M.may_move(path, what)
  local copies = M.copies_of(path)
  if #copies > 0 then
    return false,
      ("%s has a conflict copy of a sync service beside it (%s): take over what is missing, delete the copy, then try again"):format(
        what,
        M.names(copies)
      ),
      { code = "forbidden" }
  end
  local text, err, reason = fsio.read(path)
  if not text and reason == fsio.ONLINE_ONLY then
    return false, tostring(err), { code = "forbidden" }
  end
  if text and fsio.is_damaged(text) then
    return false, fsio.damaged_message(path), { code = "forbidden" }
  end
  return true
end

return M
