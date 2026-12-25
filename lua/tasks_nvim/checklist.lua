---@module 'tasks_nvim.checklist'
-- @scans-data: the folders it lists and the paths it names are task vaults, never the files of this plugin
---@brief Checklists: lists of short entries without the weight of a task, several of them, with tags and attachments.
---@description
--- Every list is a folder of the vault root, `_list-<slug>/` (no area: its name starts with `_`); its name stands in
--- `_list-<slug>/list.md` (`title`, `created`). Every entry is a file of its own:
---
---     _list-support/list.md                                    the list
---     _list-support/20261125-204107-sap-ticket.md              a plain entry
---     _list-support/20261125-204107-sap-ticket/<same>.md       an entry with attachments (`assets/<kind>/...`)
---
--- An entry has the frontmatter `title`, `created` (`YYYY-MM-DDTHH:MM:SSZ`), `rank` (a number: its place in the list's
--- own order, set by `move`; absent on a new entry), `done` (the day it was ticked; absent while open), `tags` and
--- `updated`, `favorite: true` on an entry pinned on top, and `parent` (the slug of an entry of the same list it is
--- nested under, `set`); its text is Markdown below. The order of a list
--- (`in_order`): the favorites first, then the others; in each part the entries without a rank first, newest first, so
--- a new entry comes on top; then those with a rank, the lowest first. Shown as a tree (`tree`), an entry with a
--- `parent` stands right below its parent, among its siblings in that same order; one whose parent is not in the
--- list (deleted, moved away) stands at the top again. An entry moves to another list with `relist`. Its id is
--- `_list-<list>/<slug>`. It gets attachments the way a task does (`mutate.attach`, `board_save`: the plain file becomes
--- the folder form), and it can become a task of an area (`promote`): the task gets its title, text, tags and
--- attachments, and the entry is gone.
---
--- One file per entry, not one file per list: two devices adding at the same time never touch one file.
---
--- Not its job: the shape of a request (`ops`), the documents (`contract.checklists`, `contract.checklist`), copying an
--- attachment (`mutate.attach`).

local fm = require("lib.nvim.markdown.frontmatter")
local fsio = require("tasks_nvim.fsio")
local model = require("tasks_nvim.model")
local vault = require("tasks_nvim.vault")

local uv = vim.uv or vim.loop

local M = {}

---The beginning of the folder name of a list; the folder name is the list's id.
M.PREFIX = "_list-"

---The file of a list's own data (its name) in its folder; no entry has this name.
M.LIST_FILE = "list.md"

---Longest title of a list or an entry, in bytes (the title limit of the documents).
M.MAX_TITLE = 300

---Longest part of a slug taken from a title.
M.MAX_SLUG_WORDS = 40

---Most entries one list may hold before `add` refuses (a runaway client, not a person).
M.MAX_ENTRIES = 2000

---Most lists of a vault.
M.MAX_LISTS = 200

---Largest rank (either sign) an entry's `rank` may hold; a larger one in a file is read as none.
M.MAX_RANK = 1e15

---The gap `move` leaves between the ranks it gives.
M.RANK_STEP = 1000

---Deepest nesting of an entry under others (`parent`): an entry at the top has depth 0.
M.MAX_DEPTH = 5

---Most tags of one entry, and the longest tag.
M.MAX_TAGS = 20
M.MAX_TAG = 40

---@class Tasks.Checklist
---@field id string            # `_list-<slug>`
---@field slug string
---@field title string
---@field created string
---@field class string         # `class:` of `list.md` as written (also empty or unknown); `internal` when the key is missing
---@field class_set boolean     # the key is in the file
---@field path string          # its `list.md`
---@field dir string
---@field etag string

---@class Tasks.ChecklistEntry
---@field id string            # `_list-<list>/<slug>`
---@field list string          # the id of its list
---@field slug string
---@field title string
---@field created string       # `YYYY-MM-DDTHH:MM:SSZ` (or what the file says when it says something else)
---@field rank? number         # its place in the list's own order (`move`); nil: among the new ones on top
---@field done? string         # `YYYY-MM-DD`: ticked on that day
---@field favorite? true       # pinned on top of its list
---@field parent? string       # the slug of the entry of the same list it is nested under (`tree`)
---@field tags string[]
---@field body string          # the text after the frontmatter, trimmed
---@field path string
---@field folder boolean
---@field etag string

-- ── names and ids ────────────────────────────────────────────────────────────

---The slug of a list id (`_list-<slug>`), or nil and why not.
---@param id any
---@return string|nil slug
---@return string|nil err
function M.list_slug(id)
  if type(id) ~= "string" or id:sub(1, #M.PREFIX) ~= M.PREFIX then
    return nil, "not a list: " .. fsio.clean(tostring(id))
  end
  local slug = id:sub(#M.PREFIX + 1)
  if not vault.valid_slug(slug) then
    return nil, "invalid list: " .. fsio.clean(id)
  end
  return slug, nil
end

---Whether `id` names an entry of a list (`_list-<list>/<slug>`; checked for its form only).
---@param id any
---@return boolean
function M.is_entry_id(id)
  return type(id) == "string" and id:sub(1, #M.PREFIX) == M.PREFIX and id:find("/", 1, true) ~= nil
end

---The list id and the slug of an entry id, or nil and why not.
---@param id any
---@return string|nil list
---@return string|nil slug_or_err
function M.split_id(id)
  if type(id) ~= "string" then
    return nil, "not an entry of a list: " .. fsio.clean(tostring(id))
  end
  local list, slug = id:match("^([^/]+)/([^/]+)$")
  if not list or not M.list_slug(list) then
    return nil, "not an entry of a list: " .. fsio.clean(id)
  end
  if not vault.valid_slug(slug) or slug .. ".md" == M.LIST_FILE then
    return nil, "invalid entry: " .. fsio.clean(id)
  end
  return list, slug
end

---The folder of list `list` (an id) in the vault at `root`.
---@param root string
---@param list string
---@return string
function M.dir(root, list)
  return root .. "/" .. list
end

-- ── lists ────────────────────────────────────────────────────────────────────

---A title as a list or an entry takes it: one line, not empty, not too long.
---@param title any
---@return string|nil title
---@return string|nil err
local function clean_title(title)
  if type(title) ~= "string" or title:find("[\r\n]") then
    return nil, "title must be one non-empty line"
  end
  local t = vim.trim(fsio.clean(title))
  if t == "" then
    return nil, "title must be one non-empty line"
  end
  if #t > M.MAX_TITLE then
    return nil, ("title is longer than %d bytes"):format(M.MAX_TITLE)
  end
  return t, nil
end

---The time stamp of `now` (seconds) as `created` holds it.
---@param now integer
---@return string
local function stamp(now)
  return tostring(os.date("!%Y-%m-%dT%H:%M:%SZ", now))
end

---@param s any
---@return boolean
local function is_stamp(s)
  return type(s) == "string" and s:match("^%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%dZ$") ~= nil
end

---The classes of a list (`class:` of its `list.md`): who may see what is in it. The engine only reads the key and
---never writes it; a value outside this list is a warning of `check`, not a refusal.
M.CLASSES = { "public", "internal", "private" }

---The class of a list as its `list.md` says it: the raw text of the key (also empty or unknown), `internal` only when
---`list.md` is missing or was read cleanly and the key is really not in it. A file that cannot be read, a frontmatter
---without its end, and a line that looks like the key but is not read as one (`Class: private`, ` class: private`)
---are never "missing": a client that gates on the class must not take such a list for an open one, so they read as an
---empty class (the key is there, its value is not usable) and `check` warns. Nothing is made prettier.
---@param text string
---@param parsed table|nil  # `fm.parse(text)`
---@param unreadable boolean|nil  # the file is there but could not be read
---@return string class
---@return boolean set  # the key is in the file (or must be taken as being there)
local function class_of(text, parsed, unreadable)
  if unreadable then
    return "", true
  end
  if parsed == nil or parsed.unterminated then
    return "", true
  end
  local meta = parsed.has_block and parsed.meta or {}
  local v = meta.class
  if v ~= nil and v ~= vim.NIL then
    if type(v) == "table" then
      return "", true
    end
    return type(v) == "string" and v or tostring(v), true
  end
  if text == "" or not parsed.has_block then
    return "internal", false
  end
  -- the head of the file: any line that names a class but did not become `meta.class` is a broken key
  for n, line in
    ipairs(vim.split((fsio.lf(text):gsub("^\239\187\191", "")), "\n", { plain = true }))
  do
    if n > 1 then
      if line:match("^%-%-%-%s*$") then
        break
      end
      if line:match("^%s*[Cc][Ll][Aa][Ss][Ss]%s*:") or line:match("^%s*class%s*$") then
        return "", true
      end
    end
  end
  return "internal", false
end

---Read a list from the text of its `list.md`.
---@param root string
---@param slug string
---@param text string
---@param unreadable? boolean  # the file is there but could not be read (`class` is then empty, not `internal`)
---@return Tasks.Checklist
local function parse_list(root, slug, text, unreadable)
  local parsed = fm.parse(text)
  local meta = parsed and parsed.has_block and parsed.meta or {}
  local title = type(meta.title) == "string" and vim.trim(meta.title) or ""
  local id = M.PREFIX .. slug
  local class, class_set = class_of(text, parsed, unreadable)
  return {
    id = id,
    slug = slug,
    title = title ~= "" and title or slug,
    created = type(meta.created) == "string" and meta.created or "",
    class = class,
    class_set = class_set,
    path = fsio.norm(M.dir(root, id) .. "/" .. M.LIST_FILE),
    dir = fsio.norm(M.dir(root, id)),
    etag = fsio.etag(text),
  }
end

---One list by id; a folder `_list-<slug>/` without its `list.md` is a list named by its slug.
---@param root string
---@param id string
---@return Tasks.Checklist|nil
---@return string|nil err
---@return table|nil info
function M.list(root, id)
  local slug, serr = M.list_slug(id)
  if not slug then
    return nil, serr, { code = "invalid_argument" }
  end
  local dir = M.dir(root, id)
  if not fsio.is_dir(dir) or fsio.is_link(dir) then
    return nil, "no list " .. id, { code = "not_found" }
  end
  local file = dir .. "/" .. M.LIST_FILE
  local text = ""
  local unreadable = false
  if fsio.is_file(file) then
    local read = fsio.read(file)
    unreadable = read == nil
    text = read or ""
  end
  return parse_list(root, slug, text, unreadable), nil
end

---Every list of the vault, by title (case folded), then id.
---@param root string
---@return Tasks.Checklist[]
function M.lists(root)
  local out = {}
  if not fsio.is_dir(root) then
    return out
  end
  for name, kind in fsio.dir(root) do
    if kind == "directory" and name:sub(1, #M.PREFIX) == M.PREFIX then
      local l = M.list(root, name)
      if l then
        out[#out + 1] = l
      end
    end
  end
  table.sort(out, function(a, b)
    local at, bt = a.title:lower(), b.title:lower()
    if at ~= bt then
      return at < bt
    end
    return a.id < b.id
  end)
  return out
end

---Make a list: the folder `_list-<slug>/` and its `list.md`. The slug comes from the title (a taken one gets `-2`, ...);
---`opts.id` names it (then a taken id is an error: the inverse of `list_delete`).
---@param title string
---@param opts { root?: string, today?: string, now?: integer, id?: string, created?: string, dry_run?: boolean }
---@return { id: string, path: string }|nil
---@return string|nil err
---@return table|nil info
function M.list_new(title, opts)
  opts = opts or {}
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  local t, terr = clean_title(title)
  if not t then
    return nil, terr, { code = "invalid_argument" }
  end
  local base
  if opts.id ~= nil then
    local s, serr = M.list_slug(opts.id)
    if not s then
      return nil, serr, { code = "invalid_argument" }
    end
    base = s
  else
    base = require("tasks_nvim.mutate").slugify(t, M.MAX_SLUG_WORDS)
  end
  local created = opts.created or stamp(opts.now or os.time())
  if not is_stamp(created) then
    return nil, "created must be YYYY-MM-DDTHH:MM:SSZ", { code = "invalid_argument" }
  end
  if #M.lists(root) >= M.MAX_LISTS then
    return nil,
      ("the vault holds %d lists already"):format(M.MAX_LISTS),
      { code = "payload_too_large" }
  end
  local text, ferr = fm.update_text(
    "\n",
    { { "title", t }, { "created", created }, { "updated", opts.today or model.today() } },
    { create = true }
  )
  if not text then
    return nil, "cannot build the list: " .. tostring(ferr)
  end
  for n = 1, 99 do
    local slug = n == 1 and base or (base .. "-" .. n)
    local id = M.PREFIX .. slug
    local dir = M.dir(root, id)
    local held = fsio.is_dir(dir) or fsio.is_file(dir)
    if held and opts.id then
      return nil, ("the list %s is there already"):format(id), { code = "exists" }
    end
    if not held then
      local path = fsio.norm(dir .. "/" .. M.LIST_FILE)
      if opts.dry_run then
        return { id = id, path = path }, nil
      end
      local made, merr = fsio.mkdirp(dir)
      if not made then
        return nil, ("cannot create %s: %s"):format(id, tostring(merr))
      end
      local ok, cerr = fsio.create_exclusive(path, text)
      if ok then
        return { id = id, path = path }, nil
      end
      if not fsio.is_exists(cerr) then
        return nil, ("cannot create %s: %s"):format(id, tostring(cerr))
      end
    end
  end
  return nil, "no free name for the list " .. base
end

---Rename a list (its `list.md`; made when the folder had none). The answer has the title before.
---What every writer of a list locks: the list's folder, so the lock file (`lib.nvim.fs.with_lock`:
---`._list-<slug>.lock`) lies beside the folder in the vault root, not in it. A folder that holds its own lock file
---cannot be removed under that lock, and an `add` waiting for it could then still fill the folder `list_delete` has
---just reported gone.
---@param l { dir: string }
---@return string
local function lock_target(l)
  return l.dir
end

---@param id string
---@param title string
---@param opts { root?: string, today?: string, if_match?: string, dry_run?: boolean }
---@return { id: string, path: string, changed: boolean, before: string, etag_before: string, etag_after: string }|nil
---@return string|nil err
---@return table|nil info
function M.list_set(id, title, opts)
  opts = opts or {}
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  local t, terr = clean_title(title)
  if not t then
    return nil, terr, { code = "invalid_argument" }
  end
  local l, lerr, linfo = M.list(root, id)
  if not l then
    return nil, lerr, linfo
  end
  if fsio.is_link(l.path) then
    return nil,
      id .. " is a symbolic link or junction: it is not written through",
      { code = "forbidden" }
  end
  local result
  local ok, err, info = fsio.with_lock(lock_target(l), function()
    if not fsio.is_dir(l.dir) then
      return nil, "no list " .. id, { code = "not_found" }
    end
    local cur = fsio.is_file(l.path) and fsio.read(l.path) or ""
    local etag = fsio.etag(cur or "")
    if opts.if_match ~= nil and opts.if_match ~= etag then
      return nil,
        ("%s is not the version the change was made on"):format(id),
        { code = "conflict", id = id, expected = opts.if_match, actual = etag }
    end
    local before = parse_list(root, l.slug, cur or "")
    local text = cur
    if before.title ~= t then
      text = fm.update_text(
        cur ~= "" and cur or "\n",
        { { "title", t }, { "updated", opts.today or model.today() } },
        { create = true }
      )
      if not text then
        return nil, "cannot change " .. id
      end
    end
    result = {
      id = id,
      path = l.path,
      changed = text ~= cur,
      before = before.title,
      etag_before = etag,
      etag_after = fsio.etag(text),
    }
    if opts.dry_run or text == cur then
      return true
    end
    local wrote, werr = fsio.write_atomic(l.path, text)
    if not wrote then
      return nil, ("cannot write %s: %s"):format(id, tostring(werr))
    end
    return true
  end)
  if not ok then
    return nil, err, info
  end
  return result, nil
end

---Whether `name` is a file a system leaves in a folder (a hidden file, `desktop.ini`, `Thumbs.db`): no entry.
---@param name string
---@return boolean
local function system_file(name)
  local lower = name:lower()
  return name:sub(1, 1) == "." or lower == "desktop.ini" or lower == "thumbs.db"
end

---Whether `name` is a lock file of the list file (`lib.nvim.fs.with_lock`: `.list.md.lock`, `.list.md.lock.takeover`):
---where tasks.nvim before 2026-11-28 locked a list, inside its folder. One that a writer of that version holds belongs
---to its lock and is no entry.
---@param name string
---@return boolean
local function list_lock(name)
  return name == "." .. M.LIST_FILE .. ".lock" or name == "." .. M.LIST_FILE .. ".lock.takeover"
end

---Age in seconds after which an old lock file inside a list folder counts as left behind by a writer that died (the
---`stale_s` of `lib.nvim.fs.with_lock`, which took such a file over before the lock moved beside the folder).
M.OLD_LOCK_STALE_S = 10

---Whether the old lock file `name` in `dir` is held by a writer of the old version: a young one is; one older than
---`OLD_LOCK_STALE_S` is the rest of a crash and is removed (the caller holds the list's lock), so it never blocks the
---list for good.
---@param dir string
---@param name string
---@return boolean held
local function old_lock_held(dir, name)
  local path = dir .. "/" .. name
  local stat = uv.fs_stat(path)
  if not stat then
    return false
  end
  if os.time() - stat.mtime.sec < M.OLD_LOCK_STALE_S then
    return true
  end
  fsio.remove(path)
  return false
end

---Delete a list that holds no entries (an entry is never lost by deleting its list: delete the entries first).
---Check and removal, the folder included, run under the list's lock (`lock_target`, beside the folder), the one `add`
---takes before it creates an entry: an entry added at the same moment either comes first (the list holds it:
---`conflict`) or finds the list gone (`not_found`), never a folder with the entry, with or without its `list.md`.
---@param id string
---@param opts { root?: string, dry_run?: boolean, wait_ms?: integer }
---@return { id: string, path: string, title: string, created: string }|nil
---@return string|nil err
---@return table|nil info
function M.list_delete(id, opts)
  opts = opts or {}
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  local l, lerr, linfo = M.list(root, id)
  if not l then
    return nil, lerr, linfo
  end
  local result
  local ok, err, info = fsio.with_lock(lock_target(l), function()
    if not fsio.is_dir(l.dir) then
      return nil, "no list " .. id, { code = "not_found" }
    end
    local leftovers = {}
    for name, kind in fsio.dir(l.dir) do
      if list_lock(name) and old_lock_held(l.dir, name) then
        return nil, id .. " is locked by another writer", { code = "locked", retryable = true }
      end
      if name ~= M.LIST_FILE and not list_lock(name) then
        if kind == "file" and system_file(name) then
          leftovers[#leftovers + 1] = l.dir .. "/" .. name
        else
          return nil, id .. " holds entries: delete them first", { code = "conflict", id = id }
        end
      end
    end
    if M._seam_delete_checked then
      -- the seam of the specs: another writer between the check and the removal
      M._seam_delete_checked(l)
    end
    result = { id = id, path = l.path, title = l.title, created = l.created }
    if opts.dry_run then
      return true
    end
    for _, path in ipairs(leftovers) do
      fsio.remove(path)
    end
    if fsio.is_file(l.path) then
      local removed, derr = fsio.remove(l.path)
      if not removed then
        return nil, ("cannot delete %s: %s"):format(id, tostring(derr))
      end
    end
    -- still under the lock (its file lies beside the folder): an `add` waiting for it finds the list gone
    local gone, gerr = uv.fs_rmdir(l.dir)
    if not gone then
      return nil, ("cannot delete %s: %s"):format(id, tostring(gerr))
    end
    return true
  end, { wait_ms = opts.wait_ms })
  if M._seam_delete_unlocked then
    -- the seam of the specs: another writer right after the lock was released
    M._seam_delete_unlocked(l)
  end
  if not ok then
    return nil, err, info
  end
  return result, nil
end

-- ── entries ──────────────────────────────────────────────────────────────────

---The file of entry `slug` of list `list`: the plain file or the folder form. Nil and why when it is not there (or both
---are).
---@param root string
---@param list string
---@param slug string
---@return string|nil path
---@return boolean|string folder  # the folder form; the error when there is no file
function M.resolve(root, list, slug)
  local dir = M.dir(root, list)
  local plain = dir .. "/" .. slug .. ".md"
  local folder_file = dir .. "/" .. slug .. "/" .. slug .. ".md"
  local has_plain, has_folder = fsio.is_file(plain), fsio.is_file(folder_file)
  if has_plain and has_folder then
    return nil, ("%s/%s exists as file and as folder"):format(list, slug)
  end
  if has_plain then
    return fsio.norm(plain), false
  end
  if has_folder then
    return fsio.norm(folder_file), true
  end
  return nil, ("no entry %s/%s"):format(list, slug)
end

---What `mutate.attach_target` answers for an entry: the file an attachment goes to and its folder form.
---@param id string
---@param root string
---@return table|nil target  # `{ id, area, slug, path, folder, file_kind = "checklist", folder_path }`
---@return string|nil err
function M.target(id, root)
  local list, slug = M.split_id(id)
  if not list then
    return nil, slug
  end
  ---@cast slug string
  local dir = M.dir(root, list)
  if fsio.is_link(dir) then
    return nil, list .. " is a symbolic link or junction: it is not written through"
  end
  local path, folder = M.resolve(root, list, slug)
  if not path then
    return nil, folder --[[@as string]]
  end
  return {
    id = list .. "/" .. slug,
    area = list,
    slug = slug,
    path = path,
    folder = folder == true,
    file_kind = "checklist",
    folder_path = fsio.norm(dir .. "/" .. slug .. "/" .. slug .. ".md"),
  },
    nil
end

---The tags of a frontmatter value: a list of words, lower case, each once.
---@param value any
---@return string[]
local function tags_of(value)
  local out, seen = {}, {}
  local items = type(value) == "table" and value or (type(value) == "string" and { value } or {})
  for _, item in ipairs(items) do
    if type(item) == "string" then
      local t = vim.trim(item):lower()
      if t ~= "" and not seen[t] then
        seen[t] = true
        out[#out + 1] = t
      end
    end
  end
  return out
end

---The rank of a frontmatter value: a finite number in decimal notation (`1000`, `-500`, `2.5`, `1e+14`, as the
---frontmatter writes a large one) within `MAX_RANK`, else nil (a rank written badly by hand, a word or a hex number,
---reads as none: the entry stands among the new ones).
---@param value any
---@return number|nil
local function rank_of(value)
  local n
  if type(value) == "number" then
    n = value
  elseif type(value) == "string" then
    local v = vim.trim(value)
    if v:match("%d") and not v:find("[^%d%.eE%+%-]") then
      n = tonumber(v)
    end
  end
  if n and n == n and math.abs(n) <= M.MAX_RANK then
    return n
  end
  return nil
end

---Whether entry `a` stands before entry `b` in the order of a list: the favorites before the others; in each part
---those without a rank first, newest first (`created`, then the slug, both descending); then those with a rank, the
---lowest first (an equal rank: newest first).
---@param a Tasks.ChecklistEntry
---@param b Tasks.ChecklistEntry
---@return boolean
function M.in_order(a, b)
  if (a.favorite == true) ~= (b.favorite == true) then
    return a.favorite == true
  end
  if (a.rank == nil) ~= (b.rank == nil) then
    return a.rank == nil
  end
  if a.rank ~= nil and a.rank ~= b.rank then
    return a.rank < b.rank
  end
  if a.created ~= b.created then
    return a.created > b.created
  end
  return a.slug > b.slug
end

---The entries of a list (in the list's order, `in_order`) as a tree: each entry right below its parent, siblings in the
---order they came in. An entry whose parent is not among `entries` (deleted, moved away, filtered out) stands at the
---top; so does one in a loop of parents written by hand (the first of the loop to come, the rest below it).
---@param entries Tasks.ChecklistEntry[]
---@return Tasks.ChecklistEntry[] ordered
---@return table<string, integer> depth   # id -> 0 at the top, 1 below one parent, ...
---@return table<string, string> parent   # id -> the id of the parent it stands under (none at the top)
function M.tree(entries)
  -- an entry built by a caller may lack its slug: its id stands in
  local function key(e)
    return e.slug or e.id
  end
  local by_slug, children = {}, {}
  for _, e in ipairs(entries) do
    by_slug[key(e)] = e
  end
  local roots = {}
  for _, e in ipairs(entries) do
    local p = e.parent and by_slug[e.parent]
    if p then
      children[key(p)] = children[key(p)] or {}
      table.insert(children[key(p)], e)
    else
      roots[#roots + 1] = e
    end
  end
  local ordered, depth, parent_of, seen = {}, {}, {}, {}
  local function walk(e, d, up)
    if seen[key(e)] then
      return
    end
    seen[key(e)] = true
    ordered[#ordered + 1] = e
    depth[e.id] = d
    parent_of[e.id] = up
    for _, c in ipairs(children[key(e)] or {}) do
      walk(c, d + 1, e.id)
    end
  end
  for _, e in ipairs(roots) do
    walk(e, 0, nil)
  end
  -- what is left stands in a loop of parents: it comes up at the top, in the list's order
  for _, e in ipairs(entries) do
    walk(e, 0, nil)
  end
  return ordered, depth, parent_of
end

---The slugs of entry `slug` and of every entry below it (its children, theirs, ...) among `entries`, and how many
---levels lie below it (0: no child).
---@param entries Tasks.ChecklistEntry[]
---@param slug string
---@return table<string, true> below
---@return integer height
local function subtree(entries, slug)
  local children = {}
  for _, e in ipairs(entries) do
    if e.parent then
      children[e.parent] = children[e.parent] or {}
      table.insert(children[e.parent], e.slug)
    end
  end
  local below, height = { [slug] = true }, 0
  local level = { slug }
  while #level > 0 do
    local next_level = {}
    for _, s in ipairs(level) do
      for _, c in ipairs(children[s] or {}) do
        if not below[c] then
          below[c] = true
          next_level[#next_level + 1] = c
        end
      end
    end
    if #next_level > 0 then
      height = height + 1
    end
    level = next_level
  end
  return below, height
end

---How deep entry `slug` stands among `entries` (0: at the top), following `parent` while it names an entry there.
---@param entries Tasks.ChecklistEntry[]
---@param slug string
---@return integer
local function depth_of(entries, slug)
  local by_slug = {}
  for _, e in ipairs(entries) do
    by_slug[e.slug] = e
  end
  local d, cur, seen = 0, by_slug[slug], {}
  while cur and cur.parent and by_slug[cur.parent] and not seen[cur.slug] do
    seen[cur.slug] = true
    d = d + 1
    cur = by_slug[cur.parent]
  end
  return d
end

---Read an entry from its text.
---@param text string
---@param ctx { list: string, slug: string, path: string, folder: boolean }
---@return Tasks.ChecklistEntry
function M.parse(text, ctx)
  local parsed = fm.parse(text)
  local meta = parsed and parsed.has_block and parsed.meta or {}
  local body = parsed and parsed.has_block and parsed.body or text
  local title = type(meta.title) == "string" and vim.trim(meta.title) or ""
  body = vim.trim(fsio.lf(body or ""))
  if title == "" then
    -- an entry written by hand without a title: its first line (a heading without its marks), else its slug
    title = vim.trim((body:match("^[^\n]*") or ""):gsub("^#+%s*", ""))
    if title == "" then
      title = ctx.slug
    end
  end
  local done = meta.done
  local parent = meta.parent
  return {
    id = ctx.list .. "/" .. ctx.slug,
    list = ctx.list,
    slug = ctx.slug,
    title = title,
    created = type(meta.created) == "string" and meta.created or "",
    rank = rank_of(meta.rank),
    done = (type(done) == "string" and model.is_date(done)) and done or nil,
    favorite = (meta.favorite == true or meta.favorite == "true") or nil,
    parent = (type(parent) == "string" and parent ~= ctx.slug and vault.valid_slug(parent))
        and parent
      or nil,
    tags = tags_of(meta.tags),
    body = body,
    path = ctx.path,
    folder = ctx.folder,
    etag = fsio.etag(text),
  }
end

---Parsed entries by list folder and slug, with the stat they were read at: a scan re-reads only the files whose stat
---changed (a view calls `entries` on every `BufEnter` and key, the picker once per list). A folder keeps only what its
---last scan saw, so the cache never outgrows the lists.
---@type table<string, table<string, { stamp: string, entry: Tasks.ChecklistEntry }>>
local entry_cache = {}

---What identifies the content of a file between two scans.
---@param st table  # a `uv.fs_stat`
---@return string
local function stamp_of(st)
  local m, b = st.mtime or {}, st.birthtime or {}
  return table.concat(
    { st.size, st.ino or 0, m.sec or 0, m.nsec or 0, b.sec or 0, b.nsec or 0 },
    ":"
  )
end

---Forget what `entries` kept (a test that wants a cold scan; the cache is otherwise always right by the stat).
function M.clear_cache()
  entry_cache = {}
end

---A copy of a cached entry (a caller may change what it gets).
---@param e Tasks.ChecklistEntry
---@return Tasks.ChecklistEntry
local function copy_entry(e)
  local c = {}
  for k, v in pairs(e) do
    c[k] = v
  end
  c.tags = vim.list_extend({}, e.tags)
  return c
end

---Every entry of list `list`, in the order of the list (`in_order`). A file that cannot be read is named in the second
---answer and left out; the third answer holds the same messages by the slug of the entry they are about.
---@param root string
---@param list string
---@return Tasks.ChecklistEntry[] entries
---@return string[] errors
---@return table<string, string> failed  # slug -> message, for every entry in `errors`
function M.entries(root, list)
  local dir = M.dir(root, list)
  local out, errors, failed = {}, {}, {}
  if not fsio.is_dir(dir) or fsio.is_link(dir) then
    return out, errors, failed
  end
  local seen = {}
  local before = entry_cache[dir] or {}
  local now = {}
  local listed = {}
  for name, kind in fsio.dir(dir) do
    listed[name] = kind
  end
  for name, kind in pairs(listed) do
    local slug
    if kind == "file" and name:sub(-3) == ".md" and name ~= M.LIST_FILE then
      slug = name:sub(1, -4)
    elseif kind == "directory" then
      slug = name
    end
    if slug and vault.valid_slug(slug) and not seen[slug] then
      -- the common case needs no lookup of the other form: the plain file with no folder of its name, the folder with
      -- no plain file of its name; everything else (a link, both forms, a folder without its file) goes to `resolve`
      local path, f, st
      if kind == "file" and listed[slug] == nil then
        path, f = fsio.norm(dir .. "/" .. slug .. ".md"), false
      elseif kind == "directory" and listed[slug .. ".md"] == nil then
        path, f = fsio.norm(dir .. "/" .. slug .. "/" .. slug .. ".md"), true
      end
      st = path and uv.fs_stat(path)
      if not (st and st.type == "file") then
        st = nil
        path, f = M.resolve(root, list, slug)
      end
      if path then
        seen[slug] = true
        st = st or uv.fs_stat(path)
        local sig = st and stamp_of(st)
        local hit = sig and before[slug]
        if
          hit
          and hit.stamp == sig
          and hit.entry.path == path
          and hit.entry.folder == (f == true)
        then
          now[slug] = hit
          out[#out + 1] = copy_entry(hit.entry)
          goto continue
        end
        local text, rerr = fsio.read(path, st)
        if text then
          local entry = M.parse(text, { list = list, slug = slug, path = path, folder = f == true })
          if sig then
            now[slug] = { stamp = sig, entry = entry }
            entry = copy_entry(entry)
          end
          out[#out + 1] = entry
        else
          errors[#errors + 1] = ("cannot read %s/%s: %s"):format(list, slug, tostring(rerr))
          failed[slug] = errors[#errors]
        end
      elseif kind == "file" or fsio.is_file(dir .. "/" .. slug .. "/" .. slug .. ".md") then
        seen[slug] = true
        errors[#errors + 1] = tostring(f)
        failed[slug] = errors[#errors]
      end
    end
    ::continue::
  end
  entry_cache[dir] = now
  table.sort(out, M.in_order)
  return out, errors, failed
end

---The ids of the entries of every list (`_list-<list>/<slug>`), sorted, each once, from the names in the list folders
---(a folder only when it holds `<slug>/<slug>.md`): no entry is read, only the `list.md` of each list (for a
---completion; `entries` reads them).
---@param root string
---@return string[]
function M.entry_ids(root)
  local ids, seen = {}, {}
  for _, l in ipairs(M.lists(root)) do
    for name, kind in fsio.dir(l.dir) do
      local slug
      if kind == "file" and name:sub(-3) == ".md" and name ~= M.LIST_FILE then
        slug = name:sub(1, -4)
      elseif kind == "directory" and fsio.is_file(l.dir .. "/" .. name .. "/" .. name .. ".md") then
        slug = name
      end
      local id = slug and l.id .. "/" .. slug
      if id and vault.valid_slug(slug) and not seen[id] then
        seen[id] = true
        ids[#ids + 1] = id
      end
    end
  end
  table.sort(ids)
  return ids
end

---@class Tasks.ChecklistFilter
---@field since? string   # `YYYY-MM-DD`: made on that day or later
---@field until? string   # `YYYY-MM-DD`: made on that day or earlier
---@field tag? string     # carries this tag (case folded)
---@field q? string       # every word is in the title, the text or a tag (case folded)
---@field state? "open"|"done"|"all"

---The entries `f` lets through, in their order. The day of an entry is the date of its `created`; an entry without one
---(written by hand) is left out by `since` and `until`.
---@param entries Tasks.ChecklistEntry[]
---@param f Tasks.ChecklistFilter
---@return Tasks.ChecklistEntry[]
function M.filter(entries, f)
  local words = {}
  for w in ((f.q or ""):lower()):gmatch("%S+") do
    words[#words + 1] = w
  end
  local tag = f.tag and f.tag:lower() or nil
  local out = {}
  for _, e in ipairs(entries) do
    local day = e.created:match("^(%d%d%d%d%-%d%d%-%d%d)")
    local keep = true
    if f.state == "open" and e.done then
      keep = false
    elseif f.state == "done" and not e.done then
      keep = false
    end
    if keep and (f.since or f["until"]) then
      keep = day ~= nil
        and (f.since == nil or day >= f.since)
        and (f["until"] == nil or day <= f["until"])
    end
    if keep and tag then
      keep = vim.tbl_contains(e.tags, tag)
    end
    if keep and #words > 0 then
      local hay = (e.title .. "\n" .. e.body .. "\n" .. table.concat(e.tags, " ")):lower()
      for _, w in ipairs(words) do
        if not hay:find(w, 1, true) then
          keep = false
          break
        end
      end
    end
    if keep then
      out[#out + 1] = e
    end
  end
  return out
end

---One entry by id.
---@param id string
---@param root string
---@return Tasks.ChecklistEntry|nil
---@return string|nil err
---@return table|nil info
function M.find(id, root)
  local list, slug = M.split_id(id)
  if not list then
    return nil, slug, { code = "invalid_argument" }
  end
  ---@cast slug string
  local path, folder = M.resolve(root, list, slug)
  if not path then
    return nil, tostring(folder), { code = "not_found" }
  end
  local text, rerr = fsio.read(path)
  if not text then
    return nil, ("cannot read %s: %s"):format(id, tostring(rerr))
  end
  return M.parse(text, { list = list, slug = slug, path = path, folder = folder == true }), nil
end

---Check a list of tags: words of letters, digits, `_ . -` (no comma, bracket, quote or `#`), each at most `MAX_TAG`
---bytes, at most `MAX_TAGS`; lower case, each once.
---@param tags any
---@return string[]|nil
---@return string|nil err
function M.clean_tags(tags)
  if type(tags) ~= "table" then
    return nil, "tags must be a list of words"
  end
  local out, seen = {}, {}
  for _, t in ipairs(tags) do
    if type(t) ~= "string" then
      return nil, "tags must be a list of words"
    end
    local w = vim.trim(t):gsub("^#", ""):lower()
    if w ~= "" then
      if #w > M.MAX_TAG or not w:match("^[%w\128-\255][%w\128-\255_.%-]*$") then
        return nil, "a tag is a word of letters, digits, _ . - (at most " .. M.MAX_TAG .. " bytes)"
      end
      if not seen[w] then
        seen[w] = true
        out[#out + 1] = w
      end
    end
  end
  if #out > M.MAX_TAGS then
    return nil, ("an entry takes %d tags at most"):format(M.MAX_TAGS)
  end
  return out, nil
end

---The `#words` of a quickly typed line become tags: the line without them and the tags (`Ticket #sap #hiva` ->
---`Ticket`, `{ "sap", "hiva" }`). A `#` inside a word (`C#`, `issue#4`) stays text.
---@param line string
---@return string title
---@return string[] tags
function M.split_tags(line)
  local tags = {}
  local rest = (" " .. line .. " "):gsub("%s#([%w\128-\255][%w\128-\255_.%-]*)", function(word)
    tags[#tags + 1] = word
    return " "
  end)
  rest = vim.trim(rest:gsub("%s+", " "))
  return rest, tags
end

---Make an entry of list `list`. `#words` in the title become tags (`split_tags`), with `opts.tags`. Its slug is the time
---and the title (`20261125-204107-sap-ticket`), a taken one gets `-2`, ...; `opts.slug` names it (then a taken slug is
---an error). `opts.created`, `opts.done`, `opts.rank`, `opts.favorite` and `opts.parent` (a slug) carry an entry that
---is made again (the inverse of `delete`).
---@param list string
---@param title string
---@param opts { root?: string, today?: string, now?: integer, slug?: string, created?: string, done?: string, rank?: number, favorite?: boolean, parent?: string, tags?: string[], body?: string, dry_run?: boolean, wait_ms?: integer }
---@return { id: string, slug: string, path: string, tags: string[] }|nil
---@return string|nil err
---@return table|nil info
function M.add(list, title, opts)
  opts = opts or {}
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  local l, lerr, linfo = M.list(root, list)
  if not l then
    return nil, lerr, linfo
  end
  if type(title) ~= "string" then
    return nil, "title must be one non-empty line", { code = "invalid_argument" }
  end
  -- an entry made again (the inverse of `delete`, named by its slug) keeps its title: its tags come in `opts.tags`
  local line, from_line = title, {}
  if opts.slug == nil then
    line, from_line = M.split_tags(title)
  end
  local t, terr = clean_title(line)
  if not t then
    return nil, terr, { code = "invalid_argument" }
  end
  local all = vim.list_extend(vim.deepcopy(from_line), opts.tags or {})
  local tags, tgerr = M.clean_tags(all)
  if not tags then
    return nil, tgerr, { code = "invalid_argument" }
  end
  local today = opts.today or model.today()
  local created = opts.created or stamp(opts.now or os.time())
  if not is_stamp(created) then
    return nil, "created must be YYYY-MM-DDTHH:MM:SSZ", { code = "invalid_argument" }
  end
  if opts.done ~= nil and not model.is_date(opts.done) then
    return nil, "done must be a date (YYYY-MM-DD)", { code = "invalid_argument" }
  end
  if opts.rank ~= nil and rank_of(opts.rank) == nil then
    return nil,
      ("rank must be a number within %d"):format(M.MAX_RANK),
      { code = "invalid_argument" }
  end
  local pairs_list = { { "title", t }, { "created", created } }
  if opts.rank ~= nil then
    pairs_list[#pairs_list + 1] = { "rank", opts.rank }
  end
  if opts.done then
    pairs_list[#pairs_list + 1] = { "done", opts.done }
  end
  if opts.favorite == true then
    pairs_list[#pairs_list + 1] = { "favorite", true }
  end
  if opts.parent ~= nil then
    if type(opts.parent) ~= "string" or not vault.valid_slug(opts.parent) then
      return nil, "parent must be the slug of an entry of the list", { code = "invalid_argument" }
    end
    pairs_list[#pairs_list + 1] = { "parent", opts.parent }
  end
  if #tags > 0 then
    pairs_list[#pairs_list + 1] = { "tags", tags }
  end
  pairs_list[#pairs_list + 1] = { "updated", today }
  local body = "\n"
  if type(opts.body) == "string" and vim.trim(opts.body) ~= "" then
    body = "\n" .. vim.trim(fsio.lf(opts.body)) .. "\n"
  end
  local text, ferr = fm.update_text(body, pairs_list, { create = true })
  if not text then
    return nil, "cannot build the entry: " .. tostring(ferr)
  end
  local base = opts.slug
  if base == nil then
    local words = require("tasks_nvim.mutate").slugify(t, M.MAX_SLUG_WORDS)
    base = created:gsub("[-:Z]", ""):gsub("T", "-"):lower() .. "-" .. words
  end
  local slug_err, details = vault.slug_error("slug", base)
  if slug_err then
    return nil, slug_err, { code = "invalid_argument", details = details }
  end
  if base .. ".md" == M.LIST_FILE then
    return nil, "slug 'list' is the list's own file", { code = "invalid_argument" }
  end
  if fsio.is_link(l.dir) then
    return nil,
      list .. " is a symbolic link or junction: it is not written through",
      { code = "forbidden" }
  end
  -- the list file existed when the list was read: gone under the lock means `list_delete` came first
  local had_file = fsio.is_file(l.path)
  local made
  local ok, err, info = fsio.with_lock(lock_target(l), function()
    -- `list_delete` removes the folder under this lock: gone now means it came first
    if not fsio.is_dir(l.dir) or (had_file and not fsio.is_file(l.path)) then
      return nil, "no list " .. list, { code = "not_found" }
    end
    local count = 0
    for name in fsio.dir(l.dir) do
      if list_lock(name) then
        if old_lock_held(l.dir, name) then
          return nil, list .. " is locked by another writer", { code = "locked", retryable = true }
        end
      else
        count = count + 1
      end
    end
    if count > M.MAX_ENTRIES then
      return nil,
        ("the list holds %d entries already"):format(M.MAX_ENTRIES),
        { code = "payload_too_large" }
    end
    for n = 1, 99 do
      local slug = n == 1 and base or (base .. "-" .. n)
      local path = l.dir .. "/" .. slug .. ".md"
      local held = fsio.is_file(path) or fsio.is_dir(l.dir .. "/" .. slug)
      if held and opts.slug then
        return nil, ("the id %s/%s is taken"):format(list, slug), { code = "exists" }
      end
      if not held then
        local result =
          { id = list .. "/" .. slug, slug = slug, path = fsio.norm(path), tags = tags }
        if opts.dry_run then
          made = result
          return true
        end
        local created_ok, cerr = fsio.create_exclusive(path, text)
        if created_ok then
          made = result
          return true
        end
        if not fsio.is_exists(cerr) then
          return nil, ("cannot create %s/%s: %s"):format(list, slug, tostring(cerr))
        end
      end
    end
    return nil, "no free file name for the entry " .. base
  end, { wait_ms = opts.wait_ms })
  if not ok then
    return nil, err, info
  end
  return made, nil
end

---Run `fn(entry, text)` under the lock of the entry's file, on the version `if_match` names.
---@param id string
---@param root string
---@param if_match? string
---@param fn fun(entry: Tasks.ChecklistEntry, text: string): any, string|nil, table|nil
---@return any
---@return string|nil err
---@return table|nil info
local function locked(id, root, if_match, fn)
  local found, ferr, finfo = M.find(id, root)
  if not found then
    return nil, ferr, finfo
  end
  if
    fsio.is_link(found.path)
    or fsio.is_link(M.dir(root, found.list))
    or (found.folder and fsio.is_link(fsio.dirname(found.path)))
  then
    return nil,
      id .. " is a symbolic link or junction: it is not written through",
      { code = "forbidden" }
  end
  return fsio.with_lock(found.path, function()
    local cur, rd_err = fsio.read(found.path)
    if not cur then
      return nil, ("cannot read %s: %s"):format(id, tostring(rd_err))
    end
    local etag = fsio.etag(cur)
    if if_match ~= nil and if_match ~= etag then
      return nil,
        ("%s is not the version the change was made on (it is %s, the change was made on %s)"):format(
          found.id,
          etag,
          tostring(if_match)
        ),
        { code = "conflict", id = found.id, expected = if_match, actual = etag }
    end
    return fn(
      M.parse(
        cur,
        { list = found.list, slug = found.slug, path = found.path, folder = found.folder }
      ),
      cur
    )
  end)
end

---Change an entry: `patch.title` (one line), `patch.done` (true ticks it today, false opens it again), `patch.tags`
---(the whole list), `patch.body` (its text) and `patch.favorite` (true pins it on top of its list, false takes it back
---among the others). The answer has the values before (`before`) for an undo.
---@param id string
---@param patch { title?: string, done?: boolean, done_on?: string, tags?: string[], body?: string, favorite?: boolean, parent?: string }
---@param opts { root?: string, today?: string, if_match?: string, dry_run?: boolean }
---@return { id: string, path: string, changed: boolean, etag_before: string, etag_after: string, before: table }|nil
---@return string|nil err
---@return table|nil info
function M.set(id, patch, opts)
  opts = opts or {}
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  if type(patch) ~= "table" or next(patch) == nil then
    return nil, "the patch is empty", { code = "invalid_argument" }
  end
  for key in pairs(patch) do
    if
      key ~= "title"
      and key ~= "done"
      and key ~= "done_on"
      and key ~= "tags"
      and key ~= "body"
      and key ~= "favorite"
      and key ~= "parent"
    then
      return nil,
        ("unknown field '%s' (an entry takes: title, done, tags, body, favorite, parent)"):format(
          fsio.clean(tostring(key))
        ),
        { code = "invalid_argument" }
    end
  end
  if patch.done ~= nil and type(patch.done) ~= "boolean" then
    return nil, "done must be true or false", { code = "invalid_argument" }
  end
  if patch.done_on ~= nil and (not model.is_date(patch.done_on) or patch.done == false) then
    return nil,
      "done_on must be a date (YYYY-MM-DD), not with done false",
      { code = "invalid_argument" }
  end
  if patch.body ~= nil and type(patch.body) ~= "string" then
    return nil, "body must be a text", { code = "invalid_argument" }
  end
  if patch.favorite ~= nil and type(patch.favorite) ~= "boolean" then
    return nil, "favorite must be true or false", { code = "invalid_argument" }
  end
  -- `parent`: the id (or the slug) of an entry of the same list, "" for the top
  local parent
  if patch.parent ~= nil then
    if type(patch.parent) ~= "string" then
      return nil,
        "parent must be the id of an entry of the list, or empty",
        { code = "invalid_argument" }
    end
    parent = patch.parent
    if parent:find("/", 1, true) then
      local plist, pslug = M.split_id(parent)
      local own_list = M.split_id(id)
      if not plist then
        return nil, pslug, { code = "invalid_argument" }
      end
      if plist ~= own_list then
        return nil,
          ("%s is an entry of another list than %s"):format(
            fsio.clean(parent),
            fsio.clean(tostring(id))
          ),
          { code = "invalid_argument" }
      end
      parent = pslug
    elseif parent ~= "" and not vault.valid_slug(parent) then
      return nil, "invalid parent: " .. fsio.clean(parent), { code = "invalid_argument" }
    end
  end
  local title, tags
  if patch.title ~= nil then
    local terr
    title, terr = clean_title(patch.title)
    if not title then
      return nil, terr, { code = "invalid_argument" }
    end
  end
  if patch.tags ~= nil then
    local terr
    tags, terr = M.clean_tags(patch.tags)
    if not tags then
      return nil, terr, { code = "invalid_argument" }
    end
  end
  local today = opts.today or model.today()
  local result
  local ok, err, info = locked(id, root, opts.if_match, function(entry, cur)
    local list, before = {}, {}
    if title ~= nil and title ~= entry.title then
      list[#list + 1] = { "title", title }
      before.title = entry.title
    end
    -- `done_on` ticks it on that day; `done: true` ticks an open entry today and leaves a ticked one as it is
    local day = patch.done_on or (patch.done == true and entry.done == nil and today) or nil
    if day and entry.done ~= day then
      list[#list + 1] = { "done", day }
      before.done = entry.done or false
    elseif patch.done == false and entry.done ~= nil then
      list[#list + 1] = { "done", fm.REMOVE }
      -- the day it was ticked on, so that the way back ticks it on that day again
      before.done = entry.done
    end
    -- compared as text: the web variant runs this in a VM whose shim of `vim` has no `deep_equal`
    if tags ~= nil and table.concat(tags, " ") ~= table.concat(entry.tags, " ") then
      list[#list + 1] = { "tags", #tags > 0 and tags or fm.REMOVE }
      before.tags = entry.tags
    end
    if patch.favorite ~= nil and patch.favorite ~= (entry.favorite == true) then
      list[#list + 1] = { "favorite", patch.favorite and true or fm.REMOVE }
      before.favorite = entry.favorite == true
    end
    if parent ~= nil and parent ~= (entry.parent or "") then
      local siblings = M.entries(root, entry.list)
      local by_slug = {}
      for _, e in ipairs(siblings) do
        by_slug[e.slug] = e
      end
      if parent ~= "" then
        if parent == entry.slug then
          return nil, "an entry is not nested under itself", { code = "invalid_argument" }
        end
        local found = by_slug[parent]
        if not found then
          return nil, ("no entry %s/%s"):format(entry.list, parent), { code = "not_found" }
        end
        local below, height = subtree(siblings, entry.slug)
        if below[parent] then
          return nil,
            ("%s stands below %s: an entry is not nested under its own child"):format(
              found.id,
              entry.id
            ),
            { code = "invalid_argument" }
        end
        if depth_of(siblings, parent) + 1 + height > M.MAX_DEPTH then
          return nil,
            ("nested under %s, %s would stand deeper than %d levels"):format(
              found.id,
              entry.id,
              M.MAX_DEPTH
            ),
            { code = "invalid_argument" }
        end
      end
      list[#list + 1] = { "parent", parent ~= "" and parent or fm.REMOVE }
      -- the way back: a parent no longer in the list (it stood at the top) is the top
      before.parent = (entry.parent and by_slug[entry.parent])
          and (entry.list .. "/" .. entry.parent)
        or ""
    end
    local text = cur
    if #list > 0 then
      list[#list + 1] = { "updated", today }
      local new_text, uerr = fm.update_text(cur, list, { create = true })
      if not new_text then
        return nil, ("cannot change %s: %s"):format(id, tostring(uerr))
      end
      text = new_text
    end
    if patch.body ~= nil then
      local new_body = vim.trim(fsio.lf(patch.body))
      if new_body ~= entry.body then
        local parsed = fm.parse(text)
        local head = (parsed and parsed.has_block) and text:sub(1, #text - #parsed.body) or ""
        text = head .. "\n" .. (new_body ~= "" and (new_body .. "\n") or "")
        if #list == 0 then
          text = fm.update_text(text, { { "updated", today } }, { create = true }) or text
        end
        before.body = entry.body
      end
    end
    result = {
      id = entry.id,
      path = entry.path,
      changed = text ~= cur,
      etag_before = entry.etag,
      etag_after = fsio.etag(text),
      before = before,
    }
    if opts.dry_run or text == cur then
      return true
    end
    local wrote, werr = fsio.write_atomic(entry.path, text)
    if not wrote then
      return nil, ("cannot write %s: %s"):format(id, tostring(werr))
    end
    return true
  end)
  if not ok then
    return nil, err, info
  end
  return result, nil
end

-- ── the list's own order ─────────────────────────────────────────────────────

---`count` ranks, ascending, strictly between `lower` and `upper` (nil: no bound on that side): whole numbers
---`RANK_STEP` apart, closer where the gap is smaller; nil when the gap holds fewer whole numbers than `count` or a rank
---would pass `MAX_RANK`.
---@param lower number|nil
---@param upper number|nil
---@param count integer
---@return number[]|nil
local function ranks_between(lower, upper, count)
  local step, lo = M.RANK_STEP, 0
  if lower ~= nil and upper ~= nil then
    lo = math.floor(lower)
    local hi = math.ceil(upper)
    if hi - lo - 1 < count then
      return nil
    end
    step = math.min(step, math.floor((hi - lo) / (count + 1)))
  elseif lower ~= nil then
    lo = math.floor(lower)
  elseif upper ~= nil then
    lo = math.ceil(upper) - step * (count + 1)
  end
  local out = {}
  for i = 1, count do
    local r = lo + step * i
    if math.abs(r) > M.MAX_RANK then
      return nil
    end
    out[i] = r
  end
  return out
end

---@class Tasks.ChecklistMovePlan
---@field changed boolean                         # false: the entry stands there already
---@field order string[]                          # the ids of the list in the new order
---@field ranks { id: string, rank?: number }[]  # every entry whose rank changes, in the new order (nil: removed)
---@field back { before?: string, after?: string } # where the entry stood: the way back
---@field renumbered? boolean                      # the ranked part was numbered anew (ranks at the edge of `MAX_RANK`)

---Where entry `id` of `entries` (a list in its order, `entries`) goes when it is moved right before `where.before` or
---right after `where.after`, and the ranks that put it there. When it goes exactly where it would stand without a rank
---(among the new ones on top, by its age), it only loses its rank. Else it gets a rank in the gap between its new
---neighbours; the entries below it without a rank (the new ones on top, when it goes among them) get one too, as they
---must stand below a ranked entry; when the gap holds too few whole numbers, the ranked entries below join the run one
---by one until there is room. Entries above it keep what they have, an entry without a rank stays without.
---@param entries Tasks.ChecklistEntry[]
---@param id string
---@param where { before?: string, after?: string }
---@return Tasks.ChecklistMovePlan|nil
---@return string|nil err
---@return table|nil info
function M.move_plan(entries, id, where)
  local target = where.before or where.after
  local from
  local rest = {}
  for i, e in ipairs(entries) do
    if e.id == id then
      from = i
    else
      rest[#rest + 1] = e
    end
  end
  if not from then
    return nil, "no entry " .. id, { code = "not_found" }
  end
  local t
  for i, e in ipairs(rest) do
    if e.id == target then
      t = i
      break
    end
  end
  if not t then
    return nil, ("no entry %s in the list"):format(tostring(target)), { code = "not_found" }
  end
  local moved = entries[from]
  local back = entries[from + 1] and { before = entries[from + 1].id }
    or { after = entries[from - 1].id }
  local p = where.before and t or t + 1
  local order = {}
  for i, e in ipairs(rest) do
    if i == p then
      order[#order + 1] = id
    end
    order[#order + 1] = e.id
  end
  if p > #rest then
    order[#order + 1] = id
  end
  if p == from then
    return { changed = false, order = order, ranks = {}, back = back }, nil
  end
  -- its place without a rank: below the unranked entries above it, above the next one (unranked and younger, or ranked)
  local bare = { slug = moved.slug, created = moved.created }
  if
    (p == 1 or (rest[p - 1].rank == nil and M.in_order(rest[p - 1], bare)))
    and (rest[p] == nil or M.in_order(bare, rest[p]))
  then
    return { changed = true, order = order, ranks = { { id = id } }, back = back }, nil
  end
  -- above the place: an entry without a rank means every one above it has none either
  local lower = rest[p - 1] and rest[p - 1].rank or nil
  local run, j = { moved }, p
  while rest[j] and rest[j].rank == nil do
    run[#run + 1] = rest[j]
    j = j + 1
  end
  local ranks
  while true do
    local upper = rest[j] and rest[j].rank or nil
    ranks = ranks_between(lower, upper, #run)
    if ranks or rest[j] == nil then
      break
    end
    run[#run + 1] = rest[j]
    j = j + 1
  end
  local renumbered = false
  if not ranks then
    renumbered = true
    -- ranks written by hand at the edge of `MAX_RANK`: the ranked part is numbered anew from the first ranked entry
    local q = p
    while q > 1 and rest[q - 1].rank ~= nil do
      q = q - 1
    end
    local again = {}
    for i = q, p - 1 do
      again[#again + 1] = rest[i]
    end
    run = vim.list_extend(again, run)
    ranks = ranks_between(nil, nil, #run) or {}
  end
  local changes = {}
  for i, e in ipairs(run) do
    if e.rank ~= ranks[i] then
      changes[#changes + 1] = { id = e.id, rank = ranks[i] }
    end
  end
  return { changed = true, order = order, ranks = changes, back = back, renumbered = renumbered },
    nil
end

---Write `rank` into entry `e` (nil: remove it) under the lock of its file, on the version `if_match` names (nil: on
---the current one).
---@param e Tasks.ChecklistEntry
---@param rank number|nil
---@param if_match? string
---@return string|nil etag_after
---@return string|nil err
---@return table|nil info
local function write_rank(e, rank, if_match)
  if fsio.is_link(e.path) or (e.folder and fsio.is_link(fsio.dirname(e.path))) then
    return nil,
      e.id .. " is a symbolic link or junction: it is not written through",
      { code = "forbidden" }
  end
  local etag_after
  local ok, err, info = fsio.with_lock(e.path, function()
    local cur, rd_err = fsio.read(e.path)
    if not cur then
      return nil, ("cannot read %s: %s"):format(e.id, tostring(rd_err))
    end
    local etag = fsio.etag(cur)
    if if_match ~= nil and if_match ~= etag then
      return nil,
        ("%s is not the version the change was made on (it is %s, the change was made on %s)"):format(
          e.id,
          etag,
          tostring(if_match)
        ),
        { code = "conflict", id = e.id, expected = if_match, actual = etag }
    end
    local text, uerr = fm.update_text(
      cur,
      { { "rank", rank == nil and fm.REMOVE or rank } },
      { create = true }
    )
    if not text then
      return nil, ("cannot change %s: %s"):format(e.id, tostring(uerr))
    end
    local wrote, werr = fsio.write_atomic(e.path, text)
    if not wrote then
      return nil, ("cannot write %s: %s"):format(e.id, tostring(werr))
    end
    etag_after = fsio.etag(text)
    return true
  end)
  if not ok then
    return nil, err, info
  end
  return etag_after, nil
end

---Move entry `id` right before `where.before` or right after `where.after` (exactly one, an entry of the same list) in
---the list's own order (`move_plan`), under the lock of the list. Only the `rank` of the entries is written (the
---moved one last, on the version `opts.if_match` names); `updated` stays, the order is the list's, not the entry's.
---A favorite moves among the favorites, another entry among the others (`invalid_argument` across).
---The answer has where it stood (`back`: the way back is a move there) and every entry written (`written`).
---@param id string
---@param where { before?: string, after?: string }
---@param opts { root?: string, if_match?: string, dry_run?: boolean }
---@return { id: string, path: string, changed: boolean, etag_before: string, etag_after?: string, back: table, order: string[], written: string[] }|nil
---@return string|nil err
---@return table|nil info
function M.move(id, where, opts)
  opts = opts or {}
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  if type(where) ~= "table" or (where.before == nil) == (where.after == nil) then
    return nil, "name exactly one of before and after", { code = "invalid_argument" }
  end
  local target = where.before or where.after
  local list, slug = M.split_id(id)
  if not list then
    return nil, slug, { code = "invalid_argument" }
  end
  local target_list, target_slug = M.split_id(target)
  if not target_list then
    return nil, target_slug, { code = "invalid_argument" }
  end
  if target_list ~= list then
    return nil,
      ("%s is an entry of another list than %s"):format(tostring(target), id),
      { code = "invalid_argument" }
  end
  if target == id then
    return nil, "an entry is not moved before or after itself", { code = "invalid_argument" }
  end
  local l, lerr, linfo = M.list(root, list)
  if not l then
    return nil, lerr, linfo
  end
  if fsio.is_link(l.dir) then
    return nil,
      list .. " is a symbolic link or junction: it is not written through",
      { code = "forbidden" }
  end
  local result
  local ok, err, info = fsio.with_lock(lock_target(l), function()
    local entries, _, unreadable = M.entries(root, list)
    local moved, has_target
    for _, e in ipairs(entries) do
      if e.id == id then
        moved = e
      elseif e.id == target then
        has_target = e
      end
    end
    -- an entry that is there but cannot be read (`failed` of `entries`, by slug) is named so, not as missing
    for _, want in ipairs({ { id, moved }, { target, has_target } }) do
      if not want[2] then
        local _, wslug = M.split_id(want[1])
        local msg = wslug and unreadable[wslug]
        if msg then
          return nil, ("%s cannot be read, nothing is moved: %s"):format(want[1], msg)
        end
      end
    end
    if not moved then
      return nil, "no entry " .. id, { code = "not_found" }
    end
    if opts.if_match ~= nil and opts.if_match ~= moved.etag then
      return nil,
        ("%s is not the version the change was made on (it is %s, the change was made on %s)"):format(
          id,
          moved.etag,
          tostring(opts.if_match)
        ),
        { code = "conflict", id = id, expected = opts.if_match, actual = moved.etag }
    end
    -- the favorites stand above the others whatever their ranks: an entry moves among the entries of its own part
    local favorite = moved.favorite == true
    if has_target and (has_target.favorite == true) ~= favorite then
      return nil,
        favorite and ("%s is a favorite and moves only among the favorites"):format(id)
          or ("%s is not a favorite and moves only below the favorites"):format(id),
        { code = "invalid_argument" }
    end
    local group, others_part = {}, {}
    for _, e in ipairs(entries) do
      if (e.favorite == true) == favorite then
        group[#group + 1] = e
      else
        others_part[#others_part + 1] = e.id
      end
    end
    local plan, perr, pinfo = M.move_plan(group, id, where)
    if not plan then
      return nil, perr, pinfo
    end
    plan.order = favorite and vim.list_extend(plan.order, others_part)
      or vim.list_extend(others_part, plan.order)
    result = {
      id = id,
      path = moved.path,
      changed = plan.changed,
      etag_before = moved.etag,
      etag_after = moved.etag,
      back = plan.back,
      order = plan.order,
      written = {},
    }
    if not plan.changed or opts.dry_run then
      for _, r in ipairs(plan.ranks) do
        result.written[#result.written + 1] = r.id
      end
      if opts.dry_run then
        result.etag_after = nil
      end
      return true
    end
    local by_id = {}
    for _, e in ipairs(entries) do
      by_id[e.id] = e
    end
    -- A write that fails names what was written already (`info.written`: a client reads the list again).
    local function failed(werr, winfo)
      winfo = winfo or {}
      winfo.written = result.written
      if #result.written > 0 then
        werr = ("%s (written already: %s)"):format(
          tostring(werr),
          table.concat(result.written, ", ")
        )
      end
      return nil, werr, winfo
    end
    -- The others from the bottom up, the moved entry last: each new rank is above the old ranks of the entries above
    -- it in the run (`move_plan` adds a ranked entry only where the gap is too small), so every state between two
    -- writes keeps the order of the others, and a write that fails leaves the moved entry where it stood. The ranks of
    -- a run numbered anew from 1000 are below the old ones: from the top down then.
    local others, own = {}, nil
    for _, r in ipairs(plan.ranks) do
      if r.id == id then
        own = r
      else
        others[#others + 1] = r
      end
    end
    local n = #others
    for k = 1, n do
      local r = plan.renumbered and others[k] or others[n + 1 - k]
      local _, werr, winfo = write_rank(by_id[r.id], r.rank)
      if werr then
        return failed(werr, winfo)
      end
      result.written[#result.written + 1] = r.id
    end
    if own then
      local etag, werr, winfo = write_rank(moved, own.rank, opts.if_match)
      if not etag then
        return failed(werr, winfo)
      end
      result.etag_after = etag
      table.insert(result.written, 1, id)
    end
    return true
  end)
  if not ok then
    return nil, err, info
  end
  return result, nil
end

---Whether `name` is a lock file of the entry file `own` (`lib.nvim.fs.with_lock`: `.<own>.lock`, `.<own>.lock.takeover`):
---held while the entry is written, it belongs to the lock and never to the entry's attachments.
---@param name string
---@param own string  # the file name of the entry
---@return boolean
local function own_lock(name, own)
  return name == "." .. own .. ".lock" or name == "." .. own .. ".lock.takeover"
end

---Everything below `dir`, deepest first, but the lock files of `own` beside it; nil and why when something there is a
---link (it is not followed).
---@param dir string
---@param own string  # the file name of the entry
---@return { path: string, dir: boolean }[]|nil
---@return string|nil err
local function tree_of(dir, own)
  local out = {}
  local function walk(d)
    for name in fsio.dir(d) do
      local p = d .. "/" .. name
      if d == dir and own_lock(name, own) then
        goto continue
      end
      local st = uv.fs_lstat(p)
      if not st or st.type == "link" or fsio.is_link(p) then
        return false
      end
      if st.type == "directory" then
        if not walk(p) then
          return false
        end
        out[#out + 1] = { path = p, dir = true }
      else
        out[#out + 1] = { path = p, dir = false }
      end
      ::continue::
    end
    return true
  end
  if not walk(dir) then
    return nil, "the folder of the entry holds a link: it is not deleted"
  end
  return out, nil
end

---`tree_of` for the folder form of a task (`mutate.delete`): the same walk, the same refusal of a link.
M.tree_of = tree_of

---Delete an entry with its attachments. The answer has what the entry held (`entry`, `had_assets`); an entry without
---attachments can be made again from it (`add` with its slug, `created`, `done`, tags and text).
---@param id string
---@param opts { root?: string, if_match?: string, dry_run?: boolean }
---@return { id: string, path: string, etag_before: string, entry: Tasks.ChecklistEntry, had_assets: boolean }|nil
---@return string|nil err
---@return table|nil info
function M.delete(id, opts)
  opts = opts or {}
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  local result
  local ok, err, info = locked(id, root, opts.if_match, function(entry)
    local may, may_err, may_info = require("tasks_nvim.sync_guard").may_move(entry.path, entry.id)
    if not may then
      return nil, may_err, may_info
    end
    local tree = {}
    if entry.folder then
      local t, terr = tree_of(fsio.dirname(entry.path), vim.fs.basename(entry.path))
      if not t then
        return nil, terr, { code = "forbidden" }
      end
      tree = t
    end
    local own = fsio.norm(entry.path)
    local had_assets = false
    for _, item in ipairs(tree) do
      if not item.dir and fsio.norm(item.path) ~= own then
        had_assets = true
      end
    end
    result = {
      id = entry.id,
      path = entry.path,
      etag_before = entry.etag,
      entry = entry,
      had_assets = had_assets,
    }
    if opts.dry_run then
      return true
    end
    -- the text last: a delete that stops half way leaves an entry (with fewer files), never files without one
    for _, item in ipairs(tree) do
      if fsio.norm(item.path) ~= own then
        local done, derr
        if item.dir then
          done, derr = uv.fs_rmdir(item.path)
        else
          done, derr = fsio.remove(item.path)
        end
        if not done then
          return nil, ("cannot delete a file of %s: %s"):format(id, tostring(derr))
        end
      end
    end
    local removed, derr = fsio.remove(entry.path)
    if not removed then
      return nil, ("cannot delete %s: %s"):format(id, tostring(derr))
    end
    return true
  end)
  if not ok then
    return nil, err, info
  end
  if result.entry.folder and not opts.dry_run then
    uv.fs_rmdir(fsio.dirname(result.entry.path))
  end
  return result, nil
end

-- ── children: how many are open, a point of the text and back ───────────────

---How many entries stand below each entry of `entries` (every level) and how many of them are open, by the id of the
---entry above; an entry without children is absent. Over the tree of `checklist.tree`, so an entry in a loop of
---parents written by hand counts once.
---@param entries Tasks.ChecklistEntry[]
---@return table<string, { total: integer, open: integer }>
function M.child_counts(entries)
  local ordered, _, parent_of = M.tree(entries)
  local counts = {}
  for _, e in ipairs(ordered) do
    local up = parent_of[e.id]
    while up do
      local c = counts[up] or { total = 0, open = 0 }
      counts[up] = c
      c.total = c.total + 1
      if not e.done then
        c.open = c.open + 1
      end
      up = parent_of[up]
    end
  end
  return counts
end

---@class Tasks.ChecklistItem
---@field first integer   # its first line in the text (1-based)
---@field last integer    # its last line (the lines indented below it belong to it)
---@field title string
---@field done boolean    # `- [x]`
---@field checkbox boolean # written `- [ ]` or `- [x]`, not a plain `- `
---@field body string     # the lines below it, one indent out, trimmed

---The points of a text: every line that starts with `- `, `* ` or `+ ` at its left edge (outside a code fence), with
---the lines indented below it (a blank line belongs to it when an indented one follows). A point with nothing after
---its mark is left out.
---@param text string
---@return Tasks.ChecklistItem[] items
---@return string[] lines  # the lines of `text`
function M.items(text)
  local lines = vim.split(fsio.lf(text or ""), "\n", { plain = true })
  local items, i, fence = {}, 1, false
  local function indented(l)
    return l ~= nil and (l:match("^  ") ~= nil or l:match("^\t") ~= nil)
  end
  while i <= #lines do
    local l = lines[i]
    local rest = not fence and l:match("^[-*+] +(.*)$")
    if l:match("^%s*```") or l:match("^%s*~~~") then
      fence = not fence
    end
    if rest then
      local box, text_after = rest:match("^%[([ xX])%]%s+(.*)$")
      if not box and rest:match("^%[([ xX])%]%s*$") then
        box, text_after = rest:match("^%[([ xX])%]"), ""
      end
      local j, sub = i + 1, {}
      while j <= #lines do
        if indented(lines[j]) then
          sub[#sub + 1] = lines[j]
          j = j + 1
        elseif not lines[j]:match("%S") then
          local k = j
          while k <= #lines and not lines[k]:match("%S") do
            k = k + 1
          end
          if not indented(lines[k]) then
            break
          end
          for m = j, k - 1 do
            sub[#sub + 1] = lines[m]
          end
          j = k
        else
          break
        end
      end
      local min
      for _, x in ipairs(sub) do
        if x:match("%S") then
          local ind = #x:match("^%s*")
          if not min or ind < min then
            min = ind
          end
        end
      end
      local out = {}
      for _, x in ipairs(sub) do
        out[#out + 1] = x:sub((min or 0) + 1)
      end
      local title = vim.trim(box and text_after or rest)
      if title ~= "" then
        items[#items + 1] = {
          first = i,
          last = j - 1,
          title = title,
          done = box == "x" or box == "X",
          checkbox = box ~= nil,
          body = vim.trim(table.concat(out, "\n")),
        }
      end
      i = j
    else
      i = i + 1
    end
  end
  return items, lines
end

---The lines of a point: `- [x] title` when done, `- [ ] title` when `checkbox`, else `- title`; its text two spaces in
---below it, each line one level deeper per `level`.
---@param title string
---@param done boolean
---@param body string
---@param checkbox boolean
---@param level? integer
---@return string[]
function M.item_lines(title, done, body, checkbox, level)
  local pad = string.rep("  ", level or 0)
  local head = done and "- [x] " or (checkbox and "- [ ] " or "- ")
  local out = { pad .. head .. title }
  if body ~= "" then
    for _, x in ipairs(vim.split(body, "\n", { plain = true })) do
      out[#out + 1] = x == "" and "" or (pad .. "  " .. x)
    end
  end
  return out
end

---The title of an entry as one point: its title with its tags as `#tag` (`add` makes them tags again).
---@param e Tasks.ChecklistEntry
---@return string
local function point_title(e)
  local t = e.title
  if #e.tags > 0 then
    t = t .. " #" .. table.concat(e.tags, " #")
  end
  return t
end

---Make point `n` (1-based, `items`) of the text of entry `id` an entry of its own, nested right under it: the point's
---words are its title (`#words` become tags), the lines indented below it its text, `- [x]` ticks it (today). The
---point leaves the text. The text is written first, the new entry second; if that fails, the text comes back.
---@param id string
---@param n integer
---@param opts { root?: string, today?: string, now?: integer, created?: string, if_match?: string, dry_run?: boolean }
---@return { id: string, from: string, item: integer, path: string, etag_before: string, etag_after: string, child_etag?: string }|nil
---@return string|nil err
---@return table|nil info
function M.from_item(id, n, opts)
  opts = opts or {}
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  if type(n) ~= "number" or n < 1 or n % 1 ~= 0 then
    return nil, "item must be a whole number from 1", { code = "invalid_argument" }
  end
  local found, ferr, finfo = M.find(id, root)
  if not found then
    return nil, ferr, finfo
  end
  local entry
  for _, e in ipairs((M.entries(root, found.list))) do
    if e.slug == found.slug then
      entry = e
    end
  end
  if not entry then
    return nil, "no entry " .. fsio.clean(id), { code = "not_found" }
  end
  if opts.if_match ~= nil and opts.if_match ~= entry.etag then
    return nil,
      ("%s is not the version the change was made on (it is %s, the change was made on %s)"):format(
        entry.id,
        entry.etag,
        tostring(opts.if_match)
      ),
      { code = "conflict", id = entry.id, expected = opts.if_match, actual = entry.etag }
  end
  if depth_of(M.entries(root, found.list), found.slug) + 1 > M.MAX_DEPTH then
    return nil,
      ("a point of %s would stand deeper than %d levels"):format(entry.id, M.MAX_DEPTH),
      { code = "invalid_argument" }
  end
  local items, lines = M.items(entry.body)
  local item = items[n]
  if not item then
    return nil,
      ("%s has %d point(s) in its text, not %d"):format(entry.id, #items, n),
      { code = "not_found" }
  end
  local kept = {}
  for i, l in ipairs(lines) do
    if i < item.first or i > item.last then
      kept[#kept + 1] = l
    end
  end
  local body = vim.trim((table.concat(kept, "\n"):gsub("\n\n\n+", "\n\n")))
  local result = { from = entry.id, item = n, path = entry.path, etag_before = entry.etag }
  if opts.dry_run then
    result.id = entry.list .. "/?"
    result.etag_after = entry.etag
    return result, nil
  end
  local set, serr, sinfo = M.set(
    entry.id,
    { body = body },
    { root = root, if_match = entry.etag, today = opts.today }
  )
  if not set then
    return nil, serr, sinfo
  end
  local made, aerr, ainfo = M.add(entry.list, item.title, {
    root = root,
    today = opts.today,
    now = opts.now,
    created = opts.created,
    parent = entry.slug,
    done = item.done and (opts.today or model.today()) or nil,
    body = item.body ~= "" and item.body or nil,
  })
  if not made then
    M.set(entry.id, { body = entry.body }, { root = root, if_match = set.etag_after })
    return nil, aerr, ainfo
  end
  result.id = made.id
  result.etag_after = set.etag_after
  local cur = fsio.read(made.path)
  result.child_etag = cur and fsio.etag(cur) or nil
  return result, nil
end

---Put entry `id` back into the text of the entry it stands under, as a point (`item_lines`: `- [x]` when done, `- [ ]`
---when the text has checkbox points already, else `- `; its tags as `#tag`, its text indented below it), and delete
---it. `opts.at` is the place it gets among the points (1-based; default: after the last). Not for an entry at the top,
---one with children or one with attachments. The text is written first; if the delete fails, it comes back.
---@param id string
---@param opts { root?: string, today?: string, at?: integer, if_match?: string, dry_run?: boolean }
---@return { id: string, from: string, item: integer, path: string, etag_before: string, etag_after: string }|nil
---@return string|nil err
---@return table|nil info
function M.to_item(id, opts)
  opts = opts or {}
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  if opts.at ~= nil and (type(opts.at) ~= "number" or opts.at < 1 or opts.at % 1 ~= 0) then
    return nil, "at must be a whole number from 1", { code = "invalid_argument" }
  end
  local found, ferr, finfo = M.find(id, root)
  if not found then
    return nil, ferr, finfo
  end
  local entries = M.entries(root, found.list)
  local by_slug = {}
  for _, e in ipairs(entries) do
    by_slug[e.slug] = e
  end
  local child = by_slug[found.slug]
  if not child then
    return nil, "no entry " .. fsio.clean(id), { code = "not_found" }
  end
  if opts.if_match ~= nil and opts.if_match ~= child.etag then
    return nil,
      ("%s is not the version the change was made on (it is %s, the change was made on %s)"):format(
        child.id,
        child.etag,
        tostring(opts.if_match)
      ),
      { code = "conflict", id = child.id, expected = opts.if_match, actual = child.etag }
  end
  local parent = child.parent and by_slug[child.parent]
  if not parent then
    return nil,
      child.id .. " stands at the top: there is no entry to put it into",
      { code = "invalid_argument" }
  end
  local _, height = subtree(entries, child.slug)
  if height > 0 then
    return nil,
      child.id .. " has entries below it: take them out first",
      { code = "invalid_argument" }
  end
  if child.folder then
    return nil,
      child.id .. " has attachments: they cannot go into a point",
      { code = "invalid_argument" }
  end
  local items, lines = M.items(parent.body)
  local checkbox = child.done ~= nil
  for _, it in ipairs(items) do
    checkbox = checkbox or it.checkbox
  end
  local point = M.item_lines(point_title(child), child.done ~= nil, child.body, checkbox)
  local at = math.min(opts.at or (#items + 1), #items + 1)
  local out = {}
  if #items == 0 then
    out = parent.body == "" and {} or vim.list_extend(vim.deepcopy(lines), { "" })
    vim.list_extend(out, point)
  else
    local before = at <= #items and items[at].first or (items[#items].last + 1)
    for i = 1, before - 1 do
      out[#out + 1] = lines[i]
    end
    vim.list_extend(out, point)
    for i = before, #lines do
      out[#out + 1] = lines[i]
    end
  end
  local body = vim.trim(table.concat(out, "\n"))
  local result =
    { id = parent.id, from = child.id, item = at, path = parent.path, etag_before = parent.etag }
  if opts.dry_run then
    result.etag_after = parent.etag
    return result, nil
  end
  local set, serr, sinfo = M.set(
    parent.id,
    { body = body },
    { root = root, if_match = parent.etag, today = opts.today }
  )
  if not set then
    return nil, serr, sinfo
  end
  local gone, derr, dinfo = M.delete(child.id, { root = root, if_match = child.etag })
  if not gone then
    M.set(
      parent.id,
      { body = parent.body },
      { root = root, if_match = set.etag_after, today = opts.today }
    )
    return nil, derr, dinfo
  end
  result.etag_after = set.etag_after
  return result, nil
end

---Make entry `id` a task of `area`: the task (`mutate.new`, a folder task when the entry has attachments) gets the
---entry's title, text and tags, the attachments move into the task's folder, then the entry is gone. A failure on the
---way takes the task back and leaves the entry as it was. An entry with entries below it needs `opts.children`:
---`"take"` puts them into the task's text as points (`- [ ]`/`- [x]`, nested as they stood, each with its text and tags;
---not when one has attachments) and deletes them from the list afterwards; `"keep"` leaves them in the list, its
---children one level up (under the entry's own parent, or at the top). `left` names those that could not be deleted
---or moved up afterwards (the task is made; they stand in the list).
---@param id string
---@param area string
---@param opts { root?: string, today?: string, if_match?: string, lang?: "de"|"en", dry_run?: boolean, children?: "take"|"keep" }
---@return { id: string, from: string, path: string, moved: integer, area: string, children: integer, left: string[] }|nil
---@return string|nil err
---@return table|nil info
function M.promote(id, area, opts)
  opts = opts or {}
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  if type(area) ~= "string" or not vault.has_area(root, area) then
    return nil, "unknown area: " .. fsio.clean(tostring(area)), { code = "invalid_argument" }
  end
  if opts.children ~= nil and opts.children ~= "take" and opts.children ~= "keep" then
    return nil, "children must be take or keep", { code = "invalid_argument" }
  end
  -- the entries below it, in the order of the tree, each with its level below the entry (1: a child)
  local below, direct = {}, {}
  local found = M.find(id, root)
  if found then
    local entries = M.entries(root, found.list)
    local ordered, depth, parent_of = M.tree(entries)
    local own = found.list .. "/" .. found.slug
    local inside, base = false, nil
    for _, e in ipairs(ordered) do
      if e.id == own then
        inside, base = true, depth[e.id]
      elseif inside then
        if depth[e.id] <= base then
          break
        end
        below[#below + 1] = { entry = e, level = depth[e.id] - base }
        if parent_of[e.id] == own then
          direct[#direct + 1] = e
        end
      end
    end
  end
  if #below > 0 and opts.children == nil then
    return nil,
      ("%s has %d entr%s below it: children=take puts them into the task, children=keep leaves them in the list"):format(
        id,
        #below,
        #below == 1 and "y" or "ies"
      ),
      { code = "invalid_argument", children = #below }
  end
  if opts.children == "take" then
    for _, b in ipairs(below) do
      if b.entry.folder then
        return nil,
          b.entry.id
            .. " has attachments: it cannot go into the task as a point (children=keep leaves it)",
          { code = "invalid_argument" }
      end
    end
  end
  local mutate = require("tasks_nvim.mutate")
  local result
  local folder_of_entry
  local parent_slug
  local ok, err, info = locked(id, root, opts.if_match, function(entry)
    local may, may_err, may_info = require("tasks_nvim.sync_guard").may_move(entry.path, entry.id)
    if not may then
      return nil, may_err, may_info
    end
    parent_slug = entry.parent
    local body = entry.body
    if opts.children == "take" and #below > 0 then
      local points = {}
      for _, b in ipairs(below) do
        vim.list_extend(
          points,
          M.item_lines(point_title(b.entry), b.entry.done ~= nil, b.entry.body, true, b.level - 1)
        )
      end
      body = vim.trim(body .. "\n\n" .. table.concat(points, "\n"))
    end
    local made, merr, minfo = mutate.new(area, {
      root = root,
      title = entry.title,
      today = opts.today,
      folder = entry.folder or nil,
      tags = #entry.tags > 0 and entry.tags or nil,
      body = body ~= "" and body or nil,
      lang = opts.lang,
      dry_run = opts.dry_run,
      index = false,
    })
    if not made then
      return nil, merr, minfo
    end
    result = {
      id = made.id,
      from = entry.id,
      path = made.path,
      moved = 0,
      area = area,
      children = #below,
      left = {},
    }
    if opts.dry_run then
      return true
    end
    -- the attachments: everything of the entry's folder but its text, into the folder of the task
    local moved = {}
    local function undo(why)
      for i = #moved, 1, -1 do
        fsio.rename(moved[i].to, moved[i].from)
      end
      fsio.remove(made.path)
      if entry.folder then
        uv.fs_rmdir(fsio.dirname(made.path))
      end
      return nil, why
    end
    if entry.folder then
      folder_of_entry = fsio.dirname(entry.path)
      local to_dir = fsio.dirname(made.path)
      local own = vim.fs.basename(entry.path)
      for name in fsio.dir(folder_of_entry) do
        if name ~= own and not own_lock(name, own) then
          local from, to = folder_of_entry .. "/" .. name, to_dir .. "/" .. name
          if fsio.is_link(from) then
            return undo(("%s holds a link: it is not moved"):format(id))
          end
          local mv, mverr = fsio.rename(from, to)
          if not mv then
            return undo(("cannot move the attachments of %s: %s"):format(id, tostring(mverr)))
          end
          moved[#moved + 1] = { from = from, to = to }
        end
      end
    end
    local removed, derr = fsio.remove(entry.path)
    if not removed then
      return undo(("cannot delete %s: %s"):format(id, tostring(derr)))
    end
    result.moved = #moved
    return true
  end)
  if not ok then
    return nil, err, info
  end
  if folder_of_entry then
    uv.fs_rmdir(folder_of_entry)
  end
  if not opts.dry_run and #below > 0 then
    if opts.children == "take" then
      -- the deepest first: an entry never loses its parent while it is still there
      for i = #below, 1, -1 do
        local e = below[i].entry
        if not M.delete(e.id, { root = root, if_match = e.etag }) then
          table.insert(result.left, 1, e.id)
        end
      end
    else
      for _, e in ipairs(direct) do
        if not M.set(e.id, { parent = parent_slug or "" }, { root = root, if_match = e.etag }) then
          result.left[#result.left + 1] = e.id
        end
      end
    end
  end
  return result, nil
end

---Move entry `id` into list `to` of the same vault, with its attachments; it keeps its slug (`_list-<to>/<slug>`), its
---title, text, tags, state and `favorite`. In the new list it has no `rank` (it stands among the entries without one,
---by its age); `opts.rank` gives it one instead (the way back of a move: where it stood). Under the lock of the list
---`to` (the one `add` takes) and of the entry: the text is written into the new list first, the attachments follow,
---the old text goes last; a failure on the way takes the new text and the attachments back.
---@param id string
---@param to string  # the id of the list, `_list-<slug>`
---@param opts { root?: string, if_match?: string, rank?: number, dry_run?: boolean }
---@return { id: string, from: string, path: string, etag_before: string, etag_after: string, rank_before?: number, moved: integer }|nil
---@return string|nil err
---@return table|nil info
function M.relist(id, to, opts)
  opts = opts or {}
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  local from_list, slug = M.split_id(id)
  if not from_list then
    return nil, slug, { code = "invalid_argument" }
  end
  if type(to) ~= "string" or M.list_slug(to) == nil then
    return nil, "to must be the id of a list (_list-<slug>)", { code = "invalid_argument" }
  end
  if to == from_list then
    return nil, ("%s is in %s already"):format(id, to), { code = "invalid_argument" }
  end
  if opts.rank ~= nil and rank_of(opts.rank) == nil then
    return nil,
      ("rank must be a number within %d"):format(M.MAX_RANK),
      { code = "invalid_argument" }
  end
  local l, lerr, linfo = M.list(root, to)
  if not l then
    return nil, lerr, linfo
  end
  if fsio.is_link(l.dir) then
    return nil,
      to .. " is a symbolic link or junction: it is not written through",
      { code = "forbidden" }
  end
  local had_file = fsio.is_file(l.path)
  local result
  local folder_of_entry
  local ok, err, info = fsio.with_lock(lock_target(l), function()
    -- `list_delete` removes the folder under this lock: gone now means it came first
    if not fsio.is_dir(l.dir) or (had_file and not fsio.is_file(l.path)) then
      return nil, "no list " .. to, { code = "not_found" }
    end
    local count = 0
    for name in fsio.dir(l.dir) do
      if not list_lock(name) then
        count = count + 1
      end
    end
    if count > M.MAX_ENTRIES then
      return nil,
        ("the list holds %d entries already"):format(M.MAX_ENTRIES),
        { code = "payload_too_large" }
    end
    return locked(id, root, opts.if_match, function(entry, cur)
      local may, may_err, may_info = require("tasks_nvim.sync_guard").may_move(entry.path, entry.id)
      if not may then
        return nil, may_err, may_info
      end
      local dest_dir = l.dir .. "/" .. slug
      local dest_file = l.dir .. "/" .. slug .. ".md"
      if fsio.is_file(dest_file) or fsio.is_dir(dest_dir) then
        return nil, ("the id %s/%s is taken"):format(to, slug), { code = "exists" }
      end
      local text = cur
      local changes = {}
      if opts.rank ~= entry.rank then
        changes[#changes + 1] = { "rank", opts.rank == nil and fm.REMOVE or opts.rank }
      end
      -- its parent is an entry of the list it leaves: there it stands at the top
      if entry.parent ~= nil then
        changes[#changes + 1] = { "parent", fm.REMOVE }
      end
      if #changes > 0 then
        local new_text, uerr = fm.update_text(cur, changes, { create = true })
        if not new_text then
          return nil, ("cannot change %s: %s"):format(id, tostring(uerr))
        end
        text = new_text
      end
      local new_path = entry.folder and (dest_dir .. "/" .. slug .. ".md") or dest_file
      result = {
        id = to .. "/" .. slug,
        from = entry.id,
        path = fsio.norm(new_path),
        etag_before = entry.etag,
        etag_after = fsio.etag(text),
        rank_before = entry.rank,
        moved = 0,
      }
      if opts.dry_run then
        return true
      end
      local made_dir = false
      if entry.folder then
        local mk, mkerr = fsio.mkdirp(dest_dir)
        if not mk then
          return nil, ("cannot make the folder of %s in %s: %s"):format(id, to, tostring(mkerr))
        end
        made_dir = true
      end
      local created, cerr = fsio.create_exclusive(new_path, text)
      if not created then
        if made_dir then
          uv.fs_rmdir(dest_dir)
        end
        return nil, ("cannot write %s into %s: %s"):format(id, to, tostring(cerr))
      end
      local moved = {}
      local function undo(why)
        for i = #moved, 1, -1 do
          fsio.rename(moved[i].to, moved[i].from)
        end
        fsio.remove(new_path)
        if made_dir then
          uv.fs_rmdir(dest_dir)
        end
        return nil, why
      end
      if entry.folder then
        folder_of_entry = fsio.dirname(entry.path)
        local own = vim.fs.basename(entry.path)
        for name in fsio.dir(folder_of_entry) do
          if name ~= own and not own_lock(name, own) then
            local from, dest = folder_of_entry .. "/" .. name, dest_dir .. "/" .. name
            if fsio.is_link(from) then
              return undo(("%s holds a link: it is not moved"):format(id))
            end
            local mv, mverr = fsio.rename(from, dest)
            if not mv then
              return undo(("cannot move the attachments of %s: %s"):format(id, tostring(mverr)))
            end
            moved[#moved + 1] = { from = from, to = dest }
          end
        end
      end
      local removed, derr = fsio.remove(entry.path)
      if not removed then
        return undo(("cannot delete %s from %s: %s"):format(id, from_list, tostring(derr)))
      end
      result.moved = #moved
      return true
    end)
  end)
  if not ok then
    return nil, err, info
  end
  if folder_of_entry then
    uv.fs_rmdir(folder_of_entry)
  end
  return result, nil
end

return M
