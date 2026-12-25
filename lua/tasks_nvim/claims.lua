---@module 'tasks_nvim.claims'
-- @scans-data: the folders it lists and the paths it names are task vaults, never the files of this plugin
---@brief Reservation of a task for the time somebody works on it (a claim), so two agents do not take the same task.
---@description
--- A claim says WHO works on an open task, SINCE when and UNTIL when (it expires: a chat that died blocks nothing for
--- longer than its duration). It is kept in a small file outside the task files, `.claims/<area>/<slug>.json` in the git
--- folder every worktree of the clone shares (`dir`; without git `<vault>/.claims/`), `{ by, since, until, note? }`, UTC,
--- seconds, next to a `.gitignore` of `*`: a claim holds in every worktree of the clone, lives on this machine, makes no
--- commit noise and is no part of the vault's data. The claim itself is the visible sign: `claim` writes no task file
--- (a shared checkout of the vault stays clean), and `list`, `next`, `show` and `check` read the claim
--- (`shown_status`: a claimed task shows as `doing`). A `status: doing` from earlier claims or set by hand is still read.
--- A vault can share its claims with the other machines through `origin` (`claim_refs`): then they are read here too.
---
---  - `acquire` / `release`   the two verbs (CLI `claim`, `release`); both run under the task file's lock, the very lock
---                            `set`, `done` and the text edits hold, so reserving and changing a task never interleave
---  - `guard`                 the one check every write path calls: a valid claim of somebody else refuses the write
---                            (`--force` with a note overrides it)
---  - `state`                 `free | own | foreign | expired`
---  - `list` / `read`         the claims of a vault / of one task; reading creates no folder
---
--- Time comes from outside (`opts.now`, default `claims.now()`), so expiry is tested without waiting. The store is read
--- and written only here: another backend (a frontmatter field, say) would replace the functions of the "store" part.
---
--- Not its job: the task's own fields (`mutate`), the choice of the next task (`next_pick` reads `list`), messages.

local fsio = require("tasks_nvim.fsio")
local vault = require("tasks_nvim.vault")

local M = {}

---The folder of the claims, in the vault root.
M.DIR = ".claims"

---How long a claim lasts when nothing is said (4 hours), and the longest it may last (24 hours), in seconds.
M.DEFAULT_SECONDS = 4 * 3600
M.MAX_SECONDS = 24 * 3600

---@class Tasks.ClaimWhere
---@field repo? string      # The repository (the folder's name when there is no git).
---@field worktree? string  # The linked worktree's folder name, when the work is in one.
---@field branch? string
---@field text? string      # Said by hand (`--where=`), instead of the three above.

---@class Tasks.ClaimSession
---@field id string         # `$CLAUDE_CODE_SESSION_ID`
---@field title? string

---@class Tasks.Claim
---@field by string      # Who: free text, 1 to 64 characters of letters, digits and `. _ : - @`.
---@field since string   # `YYYY-MM-DDTHH:MM:SSZ`
---@field until_ string  # `YYYY-MM-DDTHH:MM:SSZ` (in the file: `until`)
---@field note? string
---@field host? string               # The machine the claim was made on.
---@field role? "workstation"|"private"  # Of that machine (`$NVIM_MACHINE_ROLE`).
---@field where? Tasks.ClaimWhere    # Where the work happens: repository, worktree, branch (names, never paths).
---@field session? Tasks.ClaimSession  # The Claude chat that works on it (none: a person).
---@field on? string                 # The machine that runs the work, when it is not `host` (a pool machine).
---@field ip? string                 # The address of `host`: only when it was asked for (`--ip`), never by itself.
---@field worked? string[]           # The machines earlier claims of the task named, when it went on to another one.

---The optional fields of a claim, in the order the file writes them (with `by`, `note`, `since`, `until`).
M.EXTRA_FIELDS = { "host", "ip", "on", "role", "session", "where", "worked" }

-- ── time ─────────────────────────────────────────────────────────────────────

---Days since 1970-01-01 of a civil date (proleptic Gregorian).
---@param y integer
---@param m integer
---@param d integer
---@return integer
local function days_from_civil(y, m, d)
  y = m <= 2 and y - 1 or y
  local era = math.floor(y / 400)
  local yoe = y - era * 400
  local doy = math.floor((153 * (m + (m > 2 and -3 or 9)) + 2) / 5) + d - 1
  local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
  return era * 146097 + doe - 719468
end

---`2026-11-07T12:00:00Z` to seconds since the epoch.
---@param iso any
---@return integer|nil
function M.parse_time(iso)
  if type(iso) ~= "string" then
    return nil
  end
  local y, mo, d, h, mi, s = iso:match("^(%d%d%d%d)-(%d%d)-(%d%d)T(%d%d):(%d%d):(%d%d)Z$")
  if not y then
    return nil
  end
  local year, month, day = tonumber(y), tonumber(mo), tonumber(d)
  local hour, min, sec = tonumber(h), tonumber(mi), tonumber(s)
  if month < 1 or month > 12 or day < 1 or day > 31 or hour > 23 or min > 59 or sec > 60 then
    return nil
  end
  return days_from_civil(year, month, day) * 86400 + hour * 3600 + min * 60 + sec
end

---@param epoch integer
---@return string
local function format_time(epoch)
  return os.date("!%Y-%m-%dT%H:%M:%SZ", epoch) --[[@as string]]
end

---Now, UTC, to the second.
---@return string
function M.now()
  return format_time(os.time())
end

---`iso` plus some seconds.
---@param iso string
---@param seconds integer
---@return string|nil
function M.add_seconds(iso, seconds)
  local t = M.parse_time(iso)
  return t and format_time(t + seconds) or nil
end

---A duration (`90s`, `30m`, `2h`, `1d`, a bare number of seconds) in seconds.
---@param text any
---@return integer|nil seconds
---@return string|nil err
function M.parse_duration(text)
  local n, unit = tostring(text):match("^(%d+)([smhd]?)$")
  if not n then
    return nil, ("duration '%s' is not like 90m, 2h or 1d"):format(tostring(text))
  end
  local seconds = tonumber(n) * ({ [""] = 1, s = 1, m = 60, h = 3600, d = 86400 })[unit]
  if seconds < 1 then
    return nil, "duration must be longer than zero"
  end
  if seconds > M.MAX_SECONDS then
    return nil, ("a claim lasts at most %d hours"):format(M.MAX_SECONDS / 3600)
  end
  return seconds, nil
end

-- ── names ────────────────────────────────────────────────────────────────────

---@param by any
---@return boolean
function M.valid_name(by)
  return type(by) == "string" and #by >= 1 and #by <= 64 and by:match("^[%w._:@-]+$") ~= nil
end

---The name when nobody gives one: `cdx:<8 characters of $CLAUDE_CODE_SESSION_ID>` inside a Claude Code session, else
---`<user>@<host>`. An agent should still pass `--by` (a sub-agent may share the session's id).
---@return string
function M.default_name()
  local session = vim.env.CLAUDE_CODE_SESSION_ID
  if type(session) == "string" then
    local short = session:gsub("[^%w]", ""):sub(1, 8)
    if short ~= "" then
      return "cdx:" .. short
    end
  end
  local uv = vim.uv or vim.loop
  local pw = uv.os_get_passwd and uv.os_get_passwd()
  local user = pw and pw.username or "user"
  local host = uv.os_gethostname and uv.os_gethostname() or "host"
  local name = (user .. "@" .. host):gsub("[^%w._:@-]", "-")
  return name:sub(1, 64)
end

-- ── where, on which machine, from which chat ─────────────────────────────────

---@param path string
---@return boolean
local function is_absolute(path)
  return path:match("^/") ~= nil or path:match("^%a:[/\\]") ~= nil
end

---A machine's name (`STEVESPC`, `ohana.tail1234.ts.net`): 1 to 253 of letters, digits and `. _ -`.
---@param v any
---@return boolean
function M.valid_host(v)
  return type(v) == "string" and #v >= 1 and #v <= 253 and v:match("^[%w._-]+$") ~= nil
end

---A short text of a claim (a title, a place): 1 to 200 characters, no control characters.
---@param v any
---@return boolean
local function valid_text(v)
  return type(v) == "string" and #v >= 1 and #v <= 200 and not v:find("%c")
end

---An address: IPv4 or IPv6 (digits, hex, `.` and `:`).
---@param v any
---@return boolean
function M.valid_ip(v)
  return type(v) == "string"
    and #v >= 2
    and #v <= 45
    and v:match("^[%x:.]+$") ~= nil
    and v:find("[.:]") ~= nil
end

---The value of one optional field when it is well formed, else `nil` (a field that is not is dropped, the claim
---stays).
---@param key string
---@param v any
---@return any
local function clean_field(key, v)
  if key == "host" or key == "on" then
    return M.valid_host(v) and v or nil
  elseif key == "role" then
    return (v == "workstation" or v == "private") and v or nil
  elseif key == "ip" then
    return M.valid_ip(v) and v or nil
  elseif key == "worked" then
    local names = require("tasks_nvim.machines").merge(type(v) == "table" and v or nil)
    return #names > 0 and names or nil
  elseif key == "session" then
    if type(v) ~= "table" or type(v.id) ~= "string" then
      return nil
    end
    if not (#v.id >= 1 and #v.id <= 128 and v.id:match("^[%w._:-]+$")) then
      return nil
    end
    return { id = v.id, title = valid_text(v.title) and v.title or nil }
  elseif key == "where" then
    if type(v) ~= "table" then
      return nil
    end
    local out, any = {}, false
    for _, k in ipairs({ "repo", "worktree", "branch", "text" }) do
      -- names, never a path of this machine (a document carries the place): an absolute path is refused
      if valid_text(v[k]) and not is_absolute(v[k]) and not v[k]:find("^[/\\]") then
        out[k] = v[k]
        any = true
      end
    end
    return any and out or nil
  end
  return nil
end

---The role of this machine from `$NVIM_MACHINE_ROLE` (`MASCHINE-01`): `workstation`, or `private` when it is empty or
---`default`; any other value says nothing (`nil`).
---@param value any
---@return "workstation"|"private"|nil
function M.role_of(value)
  local v = type(value) == "string" and vim.trim(value):lower() or ""
  if v == "workstation" then
    return "workstation"
  elseif v == "" or v == "default" then
    return "private"
  end
  return nil
end

---This machine's name (a seam for the specs): `$TASKS_MACHINE` when it holds one (an address or `none` is no name), else
---the host name.
---@return string|nil
function M.hostname()
  local uv = vim.uv or vim.loop
  local chosen = vim.trim(vim.env.TASKS_MACHINE or "")
  if M.valid_host(chosen) and require("tasks_nvim.machines").name(chosen) then
    return chosen
  end
  local name = uv.os_gethostname and uv.os_gethostname()
  return M.valid_host(name) and name or nil
end

---What is wrong with `$TASKS_MACHINE`: it is set and names no machine, so the host name counts.
---@return string|nil
function M.machine_problem()
  local chosen = vim.trim(vim.env.TASKS_MACHINE or "")
  if chosen == "" or M.valid_host(chosen) and require("tasks_nvim.machines").name(chosen) then
    return nil
  end
  return "TASKS_MACHINE is no name of a machine (letters, digits, - and _; not `none`, no address): the host name counts"
end

---An address of this machine for `--ip`: one of the tailnet (100.64.0.0/10) first, then another IPv4 that is not the
---loopback, then a global IPv6. `nil` when there is none.
---@return string|nil
function M.local_ip()
  local uv = vim.uv or vim.loop
  local ok, ifaces = pcall(uv.interface_addresses)
  if not ok or type(ifaces) ~= "table" then
    return nil
  end
  local names = vim.tbl_keys(ifaces)
  table.sort(names)
  local tail, v4, v6
  for _, name in ipairs(names) do
    for _, a in ipairs(ifaces[name]) do
      local ip = a.ip
      if not a.internal and M.valid_ip(ip) then
        if a.family == "inet" or a.family == "inet4" then
          local first, second = ip:match("^(%d+)%.(%d+)%.")
          if tonumber(first) == 100 and tonumber(second) >= 64 and tonumber(second) <= 127 then
            tail = tail or ip
          elseif not ip:match("^169%.254%.") then
            v4 = v4 or ip
          end
        elseif not ip:lower():match("^fe80") then
          v6 = v6 or ip
        end
      end
    end
  end
  return tail or v4 or v6
end

---Where in a folder the work is: the repository, the linked worktree and the branch, read from `.git` without starting
---git; names only, never a path of this machine. A folder outside git gives its own name as `repo`. `ceiling`: a
---folder above which no `.git` is looked for (as `GIT_CEILING_DIRECTORIES`).
---@param dir string|nil
---@param ceiling? string
---@return Tasks.ClaimWhere|nil
function M.place(dir, ceiling)
  if type(dir) ~= "string" or dir == "" then
    return nil
  end
  dir = fsio.norm(dir)
  ceiling = ceiling and fsio.norm(ceiling) or nil
  local top = dir
  for _ = 1, 64 do
    if fsio.stat(top .. "/.git") then
      break
    end
    local up = fsio.dirname(top)
    if not up or up == top or top == ceiling then
      top = nil
      break
    end
    top = up
  end
  if not top or not fsio.stat(top .. "/.git") then
    local name = vim.fs.basename(dir)
    return valid_text(name) and { repo = name } or nil
  end
  local where = {}
  local dotgit = top .. "/.git"
  local gitdir
  if fsio.stat(dotgit).type == "directory" then
    gitdir = dotgit
    where.repo = vim.fs.basename(top)
  else
    local text = fsio.read(dotgit)
    gitdir = text and text:match("^gitdir:%s*(.-)%s*$")
    if gitdir and not is_absolute(gitdir) then
      gitdir = top .. "/" .. gitdir
    end
    local common = gitdir and fsio.read(gitdir .. "/commondir")
    if common then
      common = vim.trim(common)
      if not is_absolute(common) then
        common = gitdir .. "/" .. common
      end
      common = fsio.norm(fsio.realpath(common) or common)
      -- `<repo>/.git` of a normal clone, `<repo>.git` of a bare one
      local base = vim.fs.basename(common)
      where.repo = base == ".git" and vim.fs.basename(fsio.dirname(common))
        or (base:gsub("%.git$", ""))
      where.worktree = vim.fs.basename(top)
    else
      where.repo = vim.fs.basename(top)
    end
  end
  local head = gitdir and fsio.read(gitdir .. "/HEAD")
  where.branch = head and head:match("^ref:%s*refs/heads/(.-)%s*$") or nil
  return clean_field("where", where)
end

---What a claim made here and now can say by itself: the machine (`host`, `role`), the chat (`session`, from
---`$CLAUDE_CODE_SESSION_ID`) and the place of the work (`where`, from `opts.cwd`, default the working folder). Never
---`ip` (only on request) nor `on`.
---@param opts? { cwd?: string, env?: table }
---@return { host?: string, role?: string, session?: Tasks.ClaimSession, where?: Tasks.ClaimWhere }
function M.context(opts)
  opts = opts or {}
  local env = opts.env or vim.env
  local uv = vim.uv or vim.loop
  local session = env.CLAUDE_CODE_SESSION_ID
  return {
    host = M.hostname(),
    role = M.role_of(env.NVIM_MACHINE_ROLE),
    session = clean_field("session", { id = session }),
    where = M.place(opts.cwd or uv.cwd()),
  }
end

-- ── the store: one JSON file per claim ───────────────────────────────────────

---The git folder all checkouts of the repository share (`git rev-parse --git-common-dir`), when `root` is the top of a
---checkout (its `.git` is there): read from `.git` and `commondir` without starting git, as `list` runs on every read.
---`nil` for a vault without git, or one that is a sub-folder of a repository.
---@param root string
---@return string|nil
local function common_git_dir(root)
  local dotgit = root .. "/.git"
  local st = fsio.stat(dotgit)
  if not st then
    return nil
  end
  if st.type == "directory" then
    return fsio.norm(dotgit)
  end
  -- a linked worktree: `.git` is a file `gitdir: <its folder in the main .git/worktrees>`, beside it `commondir`
  local text = fsio.read(dotgit)
  local gitdir = text and text:match("^gitdir:%s*(.-)%s*$")
  if not gitdir or gitdir == "" then
    return nil
  end
  if not is_absolute(gitdir) then
    gitdir = root .. "/" .. gitdir
  end
  local common = fsio.read(gitdir .. "/commondir")
  if not common then
    -- a submodule's own git folder: nobody else shares it
    return fsio.norm(gitdir)
  end
  common = vim.trim(common)
  if not is_absolute(common) then
    common = gitdir .. "/" .. common
  end
  return fsio.norm(fsio.realpath(common) or common)
end

M.common_git_dir = common_git_dir

---The folder of the claims of a vault: `.claims` in the git folder all worktrees of the clone share, so a claim made in
---one checkout holds in every other one; without git (or for a vault below the top of its repository) `<root>/.claims`.
---@param root string
---@return string
function M.dir(root)
  local common = common_git_dir(root)
  return common and (common .. "/" .. M.DIR) or (root .. "/" .. M.DIR)
end

---The claims of other machines (it asks this module back, so it is loaded late).
---@return table
local function refs()
  return require("tasks_nvim.claim_refs")
end

---The folder an older tasks.nvim kept the claims of this checkout in (`<root>/.claims`), when it is not `dir`: still read,
---and moved into `dir` on the next write.
---@param root string
---@return string|nil
local function legacy_dir(root)
  local old = root .. "/" .. M.DIR
  if fsio.norm(old) == fsio.norm(M.dir(root)) then
    return nil
  end
  return old
end

---@param base string
---@param id string
---@return string|nil path
local function path_in(base, id)
  local area, slug = vault.parse_id(id)
  if not area or not slug then
    return nil
  end
  return ("%s/%s/%s.json"):format(base, area, slug)
end

---@param root string
---@param id string
---@return string|nil path
local function claim_path(root, id)
  return path_in(M.dir(root), id)
end

---Where the claim of a task is kept (the file need not exist).
M.path = claim_path

---@param text string
---@return Tasks.Claim|nil
local function decode(text)
  local ok, doc = pcall(vim.json.decode, text)
  if not ok or type(doc) ~= "table" then
    return nil
  end
  if not (M.valid_name(doc.by) and M.parse_time(doc.since) and M.parse_time(doc["until"])) then
    return nil
  end
  local claim = {
    by = doc.by,
    since = doc.since,
    until_ = doc["until"],
    note = type(doc.note) == "string" and doc.note or nil,
  }
  -- the optional fields of a newer tasks.nvim: one that is not well formed is dropped, the claim stays
  for _, key in ipairs(M.EXTRA_FIELDS) do
    claim[key] = clean_field(key, doc[key])
  end
  return claim
end
M.decode = decode

---Of two claims of one task (the shared folder's first, then one an older tasks.nvim left in the checkout), the one that
---counts: the later `until`, the first on a tie. An expired claim never hides a valid one.
---@param a table|nil
---@param b table|nil
---@return table|nil
local function counting(a, b)
  if not a or not b then
    return a or b
  end
  return b.claim.until_ > a.claim.until_ and b or a
end

---The claim in one file, with its etag and path (`nil` when there is no claim there).
---@param path string|false|nil
---@return { claim: Tasks.Claim, etag: string, path: string, text: string }|nil
local function load(path)
  if not path or not fsio.is_file(path) then
    return nil
  end
  local text = fsio.read(path)
  local claim = text and decode(text)
  return claim and { claim = claim, etag = fsio.etag(text), path = path, text = text } or nil
end

---Was claim `a` made (or, begun at the same time, renewed) after `b`?
---@param a Tasks.Claim
---@param b Tasks.Claim
---@return boolean
function M.newer(a, b)
  if a.since ~= b.since then
    return a.since > b.since
  end
  return a.until_ > b.until_
end

---Of the claim this clone wrote and the one `origin` last held (`claim_refs`), the one that counts: the newer one, as
---taking a task over makes a newer claim. One from `origin` that ran out is none, and one that ran out here hides none.
---@param own table|nil
---@param there table|nil
---@return table|nil
local function with_origin(own, there)
  local now = M.now()
  if not there or there.claim.until_ <= now then
    return own
  end
  if not own or own.claim.until_ <= now or M.newer(there.claim, own.claim) then
    return there
  end
  return own
end

---The claim of a task. A file that is no claim is none (a damaged file blocks nobody). A claim an older tasks.nvim left
---in the checkout counts when it runs longer than the one in the shared folder (an expired one never hides a valid one);
---one of another machine (`claim_refs`) counts as this machine last saw it.
---@param root string
---@param id string
---@return Tasks.Claim|nil claim
---@return string|nil etag  # of the claim file
---@return string|nil path  # of the claim file
function M.read(root, id)
  local old = legacy_dir(root)
  local found = counting(load(claim_path(root, id)), load(old and path_in(old, id)))
  found = with_origin(found, load(path_in(refs().mirror_dir(root), id)))
  if not found then
    return nil, nil, nil
  end
  return found.claim, found.etag, found.path
end

---The machines the claims of a task speak of, oldest first. Where the work ran stays true when a claim runs out, so an
---expired one counts here, also one of another machine (`claim_refs`), which `read` takes for none.
---@param root string
---@param id string
---@return string[]
function M.machines(root, id)
  local machines = require("tasks_nvim.machines")
  local old = legacy_dir(root)
  local own = counting(load(claim_path(root, id)), load(old and path_in(old, id)))
  local there = load(path_in(refs().mirror_dir(root), id))
  if own and there and M.newer(own.claim, there.claim) then
    own, there = there, own
  end
  return machines.merge(
    machines.of_claim(own and own.claim),
    machines.of_claim(there and there.claim)
  )
end

---The claim files below one folder of claims, by task id.
---@param base string
---@param out table<string, string>
local function files_in(base, out)
  local uv = vim.uv or vim.loop
  local areas = uv.fs_scandir(base)
  if not areas then
    return
  end
  while true do
    local area, kind = uv.fs_scandir_next(areas)
    if not area then
      break
    end
    -- a file system that does not say the type (`nil`) is asked by listing the entry
    if (kind == "directory" or kind == nil) and vault.valid_area(area) then
      local files = uv.fs_scandir(base .. "/" .. area)
      while files do
        local name = uv.fs_scandir_next(files)
        if not name then
          break
        end
        local slug = name:match("^(.+)%.json$")
        local id = slug and vault.valid_slug(slug) and (area .. "/" .. slug)
        if id and not out[id] then
          out[id] = base .. "/" .. area .. "/" .. name
        end
      end
    end
  end
end

M.files_in = files_in

---Every claim of the vault, by task id (of a claim in the shared folder and one an older tasks.nvim left in the checkout,
---the one that counts, as in `read`). Reads only: no folder is made.
---@param root string
---@return table<string, Tasks.Claim>
function M.list(root)
  local found = {}
  local old = legacy_dir(root)
  for _, base in ipairs({ M.dir(root), old or false }) do
    if base then
      local paths = {}
      files_in(base, paths)
      for id, path in pairs(paths) do
        found[id] = counting(found[id], load(path))
      end
    end
  end
  local there = {}
  files_in(refs().mirror_dir(root), there)
  for id, path in pairs(there) do
    found[id] = with_origin(found[id], load(path))
  end
  local out = {}
  for id, f in pairs(found) do
    out[id] = f.claim
  end
  return out
end

---Move the claims an older tasks.nvim kept in this checkout (`<root>/.claims`) into the shared folder; of a claim there
---and the old one, the one that counts (`read`) stays. The old folder keeps its `.gitignore` (and the lock of `intent`).
---@param root string
local function migrate(root)
  local old = legacy_dir(root)
  if not old then
    return
  end
  local paths = {}
  files_in(old, paths)
  local uv = vim.uv or vim.loop
  for id, path in pairs(paths) do
    local target = claim_path(root, id)
    -- an old file that cannot be read (a lock of another program) is a claim not known: it is kept, never removed; one
    -- that reads but is no claim (damaged) blocks nobody and goes
    local text = fsio.read(path)
    local claim = text and decode(text)
    local mine = claim and { claim = claim, text = text } or nil
    local moved = text ~= nil
    if moved and target and mine and counting(load(target), mine) == mine then
      -- the text read once: a second read that fails must not write an empty file and drop the claim
      moved = fsio.write_atomic(target, mine.text) == true
    end
    -- an old claim that could not be moved stays where it is (still read), to move on the next write
    if moved then
      fsio.remove(path)
      uv.fs_rmdir(fsio.dirname(path))
    end
  end
end

---Make the folder of the claims and its `.gitignore` of `*` (what the claim files and the lock of `intent` live in).
---@param root string
---@return boolean|nil ok
---@return string|nil err
function M.ensure_dir(root)
  -- inside the git folder git never looks; the `.gitignore` is for the folder in the vault root (no git)
  local ignore = M.dir(root) .. "/.gitignore"
  if not fsio.is_file(ignore) then
    local ok, err = fsio.write_atomic(ignore, "*\n")
    if not ok then
      return nil, "cannot write " .. ignore .. ": " .. tostring(err)
    end
  end
  return true, nil
end

---A value as JSON with its keys in order (`vim.json.encode` keeps no order: a claim file reads the same every time).
---@param v any
---@return string
local function json_sorted(v)
  if type(v) ~= "table" then
    return vim.json.encode(v)
  end
  if vim.islist(v) and #v > 0 then
    return "[" .. table.concat(vim.tbl_map(json_sorted, v), ", ") .. "]"
  end
  local keys = vim.tbl_keys(v)
  table.sort(keys)
  local parts = {}
  for _, k in ipairs(keys) do
    parts[#parts + 1] = vim.json.encode(k) .. ": " .. json_sorted(v[k])
  end
  return "{ " .. table.concat(parts, ", ") .. " }"
end

---The text of a claim file: one key a line, in order; a field without a value is not written.
---@param claim Tasks.Claim
---@return string
local function encode(claim)
  local fields = {
    by = claim.by,
    note = claim.note,
    since = claim.since,
    ["until"] = claim.until_,
  }
  for _, key in ipairs(M.EXTRA_FIELDS) do
    fields[key] = claim[key]
  end
  local keys = vim.tbl_keys(fields)
  table.sort(keys)
  local lines = {}
  for _, k in ipairs(keys) do
    lines[#lines + 1] = "  " .. vim.json.encode(k) .. ": " .. json_sorted(fields[k])
  end
  return "{\n" .. table.concat(lines, ",\n") .. "\n}\n"
end

---Write the claim of a task (the folder and its `.gitignore` are made on the first claim; the claims an older
---tasks.nvim left in the checkout move into the shared folder first).
---@param root string
---@param id string
---@param claim Tasks.Claim
---@return boolean|nil ok
---@return string|nil err
local function write(root, id, claim)
  local path = claim_path(root, id)
  if not path then
    return nil, "invalid task id: " .. tostring(id)
  end
  local made, merr = M.ensure_dir(root)
  if not made then
    return nil, merr
  end
  migrate(root)
  local doc = encode(claim)
  local ok, err = fsio.write_atomic(path, doc)
  if not ok then
    return nil, "cannot write " .. path .. ": " .. tostring(err)
  end
  return true, nil
end

---Take the claim of a task away (a claim that is not there is no error), also on `origin` when it is shared there.
---@param root string
---@param id string
---@param opts? { flush?: boolean }  # `flush = false`: the caller tells `origin` (`claim_refs.flush`) itself.
---@return boolean ok
function M.remove(root, id, opts)
  local old = legacy_dir(root)
  local gone = true
  for _, path in ipairs({ claim_path(root, id), old and path_in(old, id) or false }) do
    if path and fsio.lstat(path) then
      gone = fsio.remove(path) == true and gone
    end
  end
  if refs().forget(root, id) and not (opts and opts.flush == false) then
    refs().flush(root)
  end
  return gone
end

---Take away the claim a caller has looked at, under its lock: one taken meanwhile (a claim is not written under the
---lock of the task file alone) stays.
---@param root string
---@param id string
---@param seen Tasks.Claim|nil  # The claim as it was read, nil when there was none.
---@return boolean|nil ok
---@return string|nil err  # The lock of the claim could not be taken: the claim stays.
---@return table|nil info
local function remove_seen(root, id, seen)
  local path = claim_path(root, id)
  if not path then
    return true
  end
  local ok, err, info = fsio.with_lock(path, function()
    local cur = M.read(root, id)
    if
      not cur
      or (seen and cur.by == seen.by and cur.since == seen.since and cur.until_ == seen.until_)
    then
      M.remove(root, id, { flush = false })
    end
    return true
  end)
  if ok then
    -- outside the lock: the network may take its time
    refs().flush(root)
  end
  return ok, err, info
end

---Carry the claim of a task over to its new id (`move_area`): the file is copied unchanged (same `by`, `since`, `until`,
---place), then the old one goes. No claim under `from` is no error and makes none under `to`.
---@param root string
---@param from string
---@param to string
---@return boolean ok  # false when the claim could not be carried over (the old file stays then)
function M.rename(root, from, to)
  local claim, _, path = M.read(root, from)
  if not claim or not path then
    return true
  end
  local text = fsio.read(path)
  local target = claim_path(root, to)
  if not text or not target then
    return false
  end
  local made = M.ensure_dir(root)
  local wrote = made and fsio.mkdirp(fsio.dirname(target)) and fsio.write_atomic(target, text)
  if not wrote then
    return false
  end
  return M.remove(root, from)
end

---Clear the claims of tasks that were finished in another clone and came in with a pull: a claim lies only in the git
---folder of its clone, so nothing else removes it (`claim-orphan`). Only a claim of a task with no open file here whose
---finished file is in the Backlog, taken on or before the day it was finished (the rule `release` applies); a claim of a
---task this checkout does not know (open in another worktree) or taken after that day (a new task of the same slug) stays.
---@param root string
---@return string[] released  # ids, sorted
function M.sweep_orphans(root)
  local scan = require("tasks_nvim.scan")
  local released = {}
  for id, claim in pairs(M.list(root)) do
    if not scan.find(id, { root = root }) then
      local finished = scan.find_done_all(id, { root = root })[1]
      local done_day = finished
        and vim.fs.basename(finished.path or ""):match("^(%d%d%d%d%-%d%d%-%d%d)_")
      if
        done_day
        and claim.since:sub(1, 10) <= done_day
        and M.remove(root, id, { flush = false })
      then
        released[#released + 1] = id
      end
    end
  end
  if #released > 0 then
    refs().flush(root)
  end
  table.sort(released)
  return released
end

-- ── the rules ────────────────────────────────────────────────────────────────

---@class Tasks.ClaimHolder  # Who holds a claim or asks for one, as far as it is known.
---@field by string
---@field host? string
---@field session? Tasks.ClaimSession

---Is it the same holder? The same name, unless both say on which machine and from which chat they work and both differ:
---two chats of one name on two machines are two. One of them alone is no sign: a chat gets a new session id when it is
---started again, and a chat that goes on elsewhere keeps its id. What is not known (an older claim, a person's) counts
---as the same.
---@param a Tasks.ClaimHolder
---@param b Tasks.ClaimHolder
---@return boolean
function M.same_holder(a, b)
  if a.by ~= b.by then
    return false
  end
  if not (a.host and b.host and a.session and b.session) then
    return true
  end
  return a.host:lower() == b.host:lower() or a.session.id == b.session.id
end

---This process as the holder `by`: its machine and, inside a chat, the session.
---@param by string
---@return Tasks.ClaimHolder
local function caller(by)
  return {
    by = by,
    host = M.hostname(),
    session = clean_field("session", { id = vim.env.CLAUDE_CODE_SESSION_ID }),
  }
end

---`free` (no claim), `own` (the caller's, valid), `foreign` (somebody else's, valid; also of the same name from another
---machine and chat, see `same_holder`), `expired` (nobody's any more).
---@param claim Tasks.Claim|nil
---@param by string
---@param now string
---@return "free"|"own"|"foreign"|"expired"
function M.state(claim, by, now)
  if not claim then
    return "free"
  end
  if claim.until_ <= now then
    return "expired"
  end
  if claim.by ~= by then
    return "foreign"
  end
  return M.same_holder(claim, caller(by)) and "own" or "foreign"
end

---@param id string
---@param claim Tasks.Claim
---@param by string  # Who asked.
---@return string
local function held_message(id, claim, by)
  if claim.by == by then
    -- the same name from another machine: `--by` would not help
    return ("%s is claimed by another chat named %s (%s) since %s until %s: wait for the claim to run out, or --force --note=<why>"):format(
      id,
      claim.by,
      M.summary(claim) or "?",
      claim.since,
      claim.until_
    )
  end
  -- the own claim first: a missing --by is the common case, --force there would record a wrong override
  local at = M.summary(claim)
  return ("%s is claimed by %s%s since %s until %s: your own claim? pass --by=%s; else ask them, wait for the claim to run out, or --force --note=<why>"):format(
    id,
    claim.by,
    at and (" (" .. at .. ")") or "",
    claim.since,
    claim.until_,
    claim.by
  )
end

---The one check of the write paths: may `opts.by` change the task? A valid claim of somebody else says no, naming the
---owner; `opts.force` with a `opts.note` says yes (the caller then records the override). Everything else is yes.
---@param root string
---@param id string
---@param opts? { by?: string, force?: boolean, note?: string, now?: string, claims_guard?: boolean }
---@return boolean|nil ok
---@return string|nil err
---@return table|nil info  `{ code = "conflict", id }`
function M.guard(root, id, opts)
  opts = opts or {}
  if opts.claims_guard == false then
    return true, nil
  end
  local claim = M.read(root, id)
  if not claim then
    return true, nil
  end
  -- what the call does not say itself, the request around it does
  local who = M.identity or {}
  opts = {
    by = opts.by or who.by,
    force = opts.force or who.force,
    note = opts.note or who.note,
    now = opts.now,
  }
  local by = opts.by or M.default_name()
  local state = M.state(claim, by, opts.now or M.now())
  if state ~= "foreign" then
    return true, nil
  end
  if opts.force then
    if type(opts.note) ~= "string" or vim.trim(opts.note) == "" then
      return nil,
        held_message(id, claim, by) .. " (--force needs --note=<why>)",
        { code = "conflict", id = id }
    end
    return true, nil
  end
  return nil, held_message(id, claim, by), { code = "conflict", id = id }
end

---Who is acting, for the write paths that are not handed `by`, `force` and `note` one by one (the ops door sets it around
---each operation of a request). `guard` falls back to it.
---@type { by?: string, force?: boolean, note?: string }|nil
M.identity = nil

---@param saved table|nil
---@param ok boolean
---@return any ...
local function restore_identity(saved, ok, ...)
  M.identity = saved
  if not ok then
    error((...), 0)
  end
  return ...
end

---Run `fn(...)` with `identity` as the acting name (restored afterwards, also when `fn` throws).
---@generic R
---@param identity { by?: string, force?: boolean, note?: string }
---@param fn fun(...): R
---@return R
function M.with_identity(identity, fn, ...)
  local saved = M.identity
  M.identity = identity
  return restore_identity(saved, pcall(fn, ...))
end

---@class Tasks.ClaimOpts
---@field root? string
---@field by? string
---@field for_? string|integer  # Duration: `2h`, `90m`, seconds.
---@field renew? boolean
---@field force? boolean
---@field note? string
---@field now? string
---@field status? string        # `release`: the status a `doing` task gets back (default `open`).
---@field host? string          # `acquire`: the optional fields of the claim (`Tasks.Claim`); `context` gives the
---@field role? string          # ones a claim can say by itself. A value that is not well formed is an error.
---@field where? Tasks.ClaimWhere
---@field session? Tasks.ClaimSession
---@field on? string
---@field ip? string

---Reserve a task. Only the claim file is written, never the task file: the claim is what shows the task as being
---worked on (`shown_status`). The same name again renews; an expired claim is taken over; a valid claim of somebody
---else is refused (`force` with a `note` takes it over).
---@param id string
---@param opts? Tasks.ClaimOpts
---@return { id: string, claim: Tasks.Claim, taken_over?: Tasks.Claim, renewed?: boolean }|nil result
---@return string|nil err
---@return table|nil info
function M.acquire(id, opts)
  opts = opts or {}
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  local scan = require("tasks_nvim.scan")
  local task, ferr = scan.find(id, { root = root })
  if not task then
    return nil, ferr or ("no such open task: " .. tostring(id))
  end
  local by = opts.by or M.default_name()
  if not M.valid_name(by) then
    return nil,
      ("by '%s' is not a name (1 to 64 of letters, digits and . _ : - @)"):format(tostring(by))
  end
  local extra = {}
  for _, key in ipairs(M.EXTRA_FIELDS) do
    if opts[key] ~= nil then
      extra[key] = clean_field(key, opts[key])
      if extra[key] == nil then
        return nil, ("%s '%s' is not well formed"):format(key, vim.inspect(opts[key]))
      end
    end
  end
  local seconds = M.DEFAULT_SECONDS
  if opts.for_ ~= nil then
    local parsed, perr = M.parse_duration(opts.for_)
    if not parsed then
      return nil, perr
    end
    seconds = parsed
  end
  local now = opts.now or M.now()
  local reached = refs().refresh(root) and refs().enabled(root)
  local over
  local result
  local function take()
    local existing = M.read(root, id)
    local state = M.state(existing, by, now)
    if opts.renew and state == "foreign" and existing and existing.by == by then
      return nil, held_message(id, existing, by), { code = "conflict", id = id }
    end
    if opts.renew and state ~= "own" then
      return nil, ("%s has no claim of yours to renew"):format(id)
    end
    if state == "foreign" then
      local ok, gerr, ginfo =
        M.guard(root, id, { by = by, force = opts.force, note = opts.note, now = now })
      if not ok then
        return nil, gerr, ginfo
      end
      over = reached and refs().sha(root, id) or nil
    end
    local since = (state == "own" and existing) and existing.since or now
    local claim = { by = by, since = since, until_ = M.add_seconds(now, seconds), note = opts.note }
    for _, key in ipairs(M.EXTRA_FIELDS) do
      -- a renewal keeps what it does not say again (the title, `on`, an `ip` once asked for); a claim taken over
      -- keeps nothing of the one before
      if extra[key] ~= nil then
        claim[key] = extra[key]
      elseif state == "own" and existing then
        claim[key] = existing[key]
      end
    end
    -- the machines the task was worked on before this one: `done` writes them into the task (`machines`)
    local machines = require("tasks_nvim.machines")
    local now_on = machines.name(claim.on or claim.host)
    claim.worked = clean_field(
      "worked",
      vim.tbl_filter(function(name)
        return not now_on or machines.key(name) ~= machines.key(now_on)
      end, M.machines(root, id))
    )
    -- the same chat renewing without a title keeps the title it gave
    local had = state == "own" and existing and existing.session
    if claim.session and not claim.session.title and had and had.id == claim.session.id then
      claim.session = { id = claim.session.id, title = had.title }
    end
    if not claim.until_ then
      return nil, "the clock gave no time"
    end
    local ok, serr = write(root, id, claim)
    if not ok then
      return nil, serr
    end
    result = { id = id, claim = claim }
    if state == "own" then
      result.renewed = true
    elseif state == "foreign" or state == "expired" then
      result.taken_over = existing
    end
    return true, nil
  end
  local made, merr = M.ensure_dir(root)
  if not made then
    return nil, merr
  end
  local locked, lerr, linfo = fsio.with_lock(task.path, function()
    -- the task file is this checkout's, the claim every worktree's: its own lock keeps two checkouts apart
    return fsio.with_lock(claim_path(root, id) --[[@as string]], take)
  end)
  if not locked then
    return nil, lerr, linfo
  end
  ---@cast result -nil
  if reached then
    local told = refs().flush(root, { over = { [id] = over } })
    local lost = told and told.lost[id]
    if told and not lost then
      -- another process of this clone may have found out first, and taken the claim back
      local holds = M.read(root, id)
      lost = M.state(holds, by, now) == "foreign" and holds or nil
    end
    if lost then
      -- another machine was faster: its claim is on origin, the one made here is gone
      return nil, held_message(id, lost, by), { code = "conflict", id = id }
    end
  end
  return result, nil
end

---Give a task back. Only the owner may (or `force` with a `note`), except for the claim of a task that is finished and
---has no open file left: that reserves nothing, anybody clears it; a task that is `doing` (from an older claim, or by
---hand) goes to `open`, as nothing says "somebody works on it" any more; `opts.status` is written whatever the status
---was. Else the task file is not written. A task already finished (its file in `Backlog/`,
---done in another checkout of the vault) is never written: only the claim goes, `already_done` names the finished
---file and `leftover` an open file still lying beside it (to remove by hand). `opts.worked` writes the machines of the
---claim (without one: this machine) into the task (`worked_on`), for a task that goes on elsewhere; without an open file
---to write it into nothing is given back.
---@param id string
---@param opts? Tasks.ClaimOpts
---@return { id: string, released: boolean, status?: string, worked_on?: string[], already_done?: string, leftover?: string }|nil result
---@return string|nil err
---@return table|nil info
function M.release(id, opts)
  opts = opts or {}
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  refs().refresh(root)
  local scan = require("tasks_nvim.scan")
  local task = scan.find(id, { root = root })
  local claim = M.read(root, id)
  if not task and not claim then
    return nil, "no such open task: " .. tostring(id)
  end
  local by = opts.by or M.default_name()
  local now = opts.now or M.now()
  -- finished in another checkout of the vault (a worktree) and pulled in: an open file left beside it (a failed
  -- autostash keeps the `doing` copy) is no task to give back; only the claim goes, no file is written
  -- the SAME task only (its `created`): a new task may reuse the slug of one finished long ago
  local finished
  for _, f in ipairs(scan.find_done_all(id, { root = root })) do
    if not task or (f.meta or {}).created == (task.meta or {}).created then
      finished = f
      break
    end
  end
  -- a claim of a finished task with no open file left reserves nothing: anybody may clear it (`check` names it as
  -- `claim-orphan`); a claim of a task this checkout does not know (open in another worktree) keeps the guard, and so
  -- does a claim taken after the day the task was finished: a new task reusing the slug, open in another worktree
  local orphan = finished and not task
  if orphan then
    local done_day = vim.fs.basename(finished.path or ""):match("^(%d%d%d%d%-%d%d%-%d%d)_")
    local since_day = claim and claim.since:sub(1, 10)
    orphan = done_day ~= nil and since_day ~= nil and since_day <= done_day
  end
  if claim and not orphan then
    local ok, gerr, ginfo =
      M.guard(root, id, { by = by, force = opts.force, note = opts.note, now = now })
    if not ok then
      return nil, gerr, ginfo
    end
  end
  -- the claim is all that knows the machine: it does not go while there is no file to write it into
  if opts.worked and (finished or not task) then
    return nil,
      finished
          and ("%s is finished: say the machine with `set %s worked_on=<name>` and give it back without --worked"):format(
            id,
            id
          )
        or ("%s is not in this checkout: nothing to write the machine into (pull, or give it back without --worked)"):format(
          id
        )
  end
  if finished then
    local removed, lerr, linfo = remove_seen(root, id, claim)
    if not removed then
      return nil, lerr, linfo
    end
    local base = fsio.norm(root) .. "/"
    local function rel(path)
      local p = fsio.norm(path)
      return p:sub(1, #base) == base and p:sub(#base + 1) or p
    end
    return {
      id = id,
      released = claim ~= nil,
      already_done = rel(finished.path),
      leftover = task and rel(task.path) or nil,
    },
      nil
  end
  -- a `doing` from an older claim (or by hand) goes back to `open`; a status asked for is written; else the task file
  -- stays as it is (the claim wrote nothing into it)
  local back, worked
  if
    task
    and (task.status == "doing" or opts.status)
    and (opts.status or "open") ~= task.status
  then
    back = opts.status or "open"
  end
  if task and opts.worked then
    local machines = require("tasks_nvim.machines")
    local from = M.machines(root, id)
    worked = machines.merge(task.worked_on, #from > 0 and from or { machines.here() })
    if #worked == 0 then
      return nil, "this machine has no name to write (set TASKS_MACHINE)"
    end
  end
  if back or worked then
    local patch = { status = back, worked_on = worked }
    local set, serr, sinfo = require("tasks_nvim.mutate").set(id, patch, {
      root = root,
      by = by,
      force = opts.force,
      note = opts.note,
      now = now,
      today = opts.today,
    })
    if not set then
      return nil, serr, sinfo
    end
  end
  local had = claim ~= nil
  local removed, lerr, linfo = remove_seen(root, id, claim)
  if not removed then
    return nil, lerr, linfo
  end
  return { id = id, released = had, status = back, worked_on = worked }, nil
end

---The claim an override would pass: the claim of somebody else that is valid now, when the caller (or the request around
---it) said `force` with a `note`. `nil` when nothing is overridden.
---@param root string
---@param id string
---@param opts? { by?: string, force?: boolean, note?: string, now?: string }
---@return Tasks.Claim|nil claim
function M.overridden(root, id, opts)
  opts = opts or {}
  local who = M.identity or {}
  local force, note = opts.force or who.force, opts.note or who.note
  if not (force and type(note) == "string" and vim.trim(note) ~= "") then
    return nil
  end
  local claim = M.read(root, id)
  local by = opts.by or who.by or M.default_name()
  if claim and M.state(claim, by, opts.now or M.now()) == "foreign" then
    return claim
  end
  return nil
end

---What the notes say about a claim that was passed (the same name on another machine is told apart).
---@param before Tasks.Claim
---@param by string
---@param note string
---@return string
local function override_text(before, by, note)
  local whose = before.by == by and before.by .. " (another machine)" or before.by
  return ("claim of %s overridden by %s: %s"):format(whose, by, vim.trim(note))
end

---After a finish that went past somebody's claim: the note goes into the finished file (`path`, in the Backlog), which
---`record_override` cannot reach (it edits open tasks).
---@param path string
---@param before Tasks.Claim
---@param opts { by?: string, note?: string, today?: string }
---@return boolean noted
function M.record_override_in_file(path, before, opts)
  local who = M.identity or {}
  local by = opts.by or who.by or M.default_name()
  local note = opts.note or who.note or ""
  local text = fsio.read(path)
  if not text then
    return false
  end
  local line = override_text(before, by, note)
  local new_text = require("tasks_nvim.steps").add_note(
    text,
    line,
    opts.today or require("tasks_nvim.model").today()
  )
  if not new_text then
    return false
  end
  return fsio.write_atomic(path, new_text) == true
end

---After a write that went past somebody's claim (`force`): say so in the notes of the task, in the words of the one who
---did it. `before` is the claim as it was; a task that is no longer open (a finish) uses `record_override_in_file`.
---@param id string
---@param before Tasks.Claim|nil
---@param opts { by?: string, force?: boolean, note?: string, root?: string, today?: string, now?: string }
---@return boolean noted
function M.record_override(id, before, opts)
  if not (opts.force and before and type(opts.note) == "string") then
    return false
  end
  local by = opts.by or M.default_name()
  if M.state(before, by, opts.now or M.now()) ~= "foreign" then
    return false
  end
  local mutate = require("tasks_nvim.mutate")
  local text = override_text(before, by, opts.note)
  local res = mutate.edit_text(id, function(current)
    return require("tasks_nvim.steps").add_note(
      current,
      text,
      opts.today or require("tasks_nvim.model").today()
    )
  end, { root = opts.root, today = opts.today, by = by, force = true, note = opts.note })
  return res ~= nil
end

---The tasks of the vault that are claimed now, by id: `own` (a valid claim of `opts.by`, default `default_name()`) or
---`foreign` (a valid claim of somebody else), with who holds it. An expired claim is none. Reads only.
---@param root string
---@param opts? { by?: string, now?: string }
---@return table<string, { class: "own"|"foreign", by: string }>
function M.classes(root, opts)
  opts = opts or {}
  local by = opts.by or M.default_name()
  local now = opts.now or M.now()
  local out = {}
  for id, claim in pairs(M.list(root)) do
    local state = M.state(claim, by, now)
    if state == "own" or state == "foreign" then
      out[id] = { class = state, by = claim.by }
    end
  end
  return out
end

---The claims of the vault that hold now, by id (an expired claim is none). Reads only.
---@param root string
---@param now? string
---@return table<string, Tasks.Claim>
function M.valid(root, now)
  now = now or M.now()
  local out = {}
  for id, claim in pairs(M.list(root)) do
    if claim.until_ > now then
      out[id] = claim
    end
  end
  return out
end

---The status a task shows: `doing` while a valid claim holds it (the claim is the sign, the file keeps its own
---status), else its own. A `decision` stays one: it waits for an answer, whoever holds it (as `claim` left it before).
---@param status string|nil
---@param claim Tasks.Claim|nil  # A valid claim (`valid`), or nil.
---@return string|nil
function M.shown_status(status, claim)
  if claim and status ~= "decision" then
    return "doing"
  end
  return status
end

---The place of a claim in one line: `tasks.nvim, worktree x, branch y` (or the text said by hand).
---@param where Tasks.ClaimWhere|nil
---@return string|nil
function M.where_text(where)
  if not where then
    return nil
  end
  if where.text then
    return where.text
  end
  local parts = { where.repo }
  if where.worktree then
    parts[#parts + 1] = "worktree " .. where.worktree
  end
  if where.branch then
    parts[#parts + 1] = "branch " .. where.branch
  end
  return #parts > 0 and table.concat(parts, ", ") or nil
end

---Where, on which machine and from which chat a claim works, in one line (`nil` for a claim that says none of it):
---`STEVESPC (private) · tasks.nvim, worktree x, branch y · session 1a2b3c4d "Title" · on OHANA · ip 100.64.0.7`.
---@param claim Tasks.Claim
---@return string|nil
function M.summary(claim)
  local parts = {}
  if claim.host then
    parts[#parts + 1] = claim.role and ("%s (%s)"):format(claim.host, claim.role) or claim.host
  elseif claim.role then
    parts[#parts + 1] = claim.role
  end
  parts[#parts + 1] = M.where_text(claim.where)
  if claim.session then
    local s = "session " .. claim.session.id:sub(1, 8)
    parts[#parts + 1] = claim.session.title and ('%s "%s"'):format(s, claim.session.title) or s
  end
  if claim.on then
    parts[#parts + 1] = "on " .. claim.on
  end
  if claim.ip then
    parts[#parts + 1] = "ip " .. claim.ip
  end
  return #parts > 0 and table.concat(parts, " · ") or nil
end

---The cell a line of `list` or `next` carries for a claimed task: `claim: <by> until <end>`, then the machine and the
---repository when the claim names them (`(STEVESPC, tasks.nvim)`; `on` when the work runs elsewhere).
---@param claim Tasks.Claim
---@return string
function M.cell(claim)
  local cell = ("claim: %s until %s"):format(claim.by, claim.until_)
  local at = {}
  if claim.host then
    at[#at + 1] = claim.host
  end
  if claim.where then
    at[#at + 1] = claim.where.repo or claim.where.text
  end
  if claim.on then
    at[#at + 1] = "on " .. claim.on
  end
  return #at > 0 and ("%s (%s)"):format(cell, table.concat(at, ", ")) or cell
end

---The values of the filter `claimed` (`own`, `foreign`, `none`: free or expired).
M.FILTER_VALUES = { "own", "foreign", "none" }

---How a claim reads in one line.
---@param claim Tasks.Claim
---@return string
function M.describe(claim)
  return ("%s since %s until %s"):format(claim.by, claim.since, claim.until_)
end

return M
