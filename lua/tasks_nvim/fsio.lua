---@module 'tasks_nvim.fsio'
---@brief Small byte-exact file primitives the task engine builds on.
---@description
--- Thin layer over `lib.nvim.fs.*` / `lib.nvim.cross.fs.mutate` for the few
--- things the engine needs that no single lib.nvim function does:
---
---  - `write_atomic`: temp sibling + rename, no newline appended (the lib's
---    `fs.write.to_file` appends one, which would change a file that was
---    deliberately written without it);
---  - `create_exclusive`: `O_CREAT|O_EXCL`, so two writers can never both
---    believe they created the same task file (ERR-31);
---  - line-ending helpers, because a vault checked out with CRLF must keep
---    reading and comparing as if it were LF.
---
--- Key responsibilities:
---  - forward-slash paths everywhere the engine hands one out
---  - I/O failures are answers (`value|nil, err` or `ok, err`), never raised; the path helpers expect strings
---    (`norm(nil)` raises: the callers validate their input first)
---
--- Not its job: deciding what to write or where (that is `mutate`/`index`).

local read_file = require("lib.nvim.fs.read")
local mkdirp = require("lib.nvim.fs.mkdirp")
local mutate = require("lib.nvim.cross.fs.mutate")
local unify_slashes = require("lib.nvim.cross.fs.separators.unify_slashes")

local uv = vim.uv or vim.loop

local M = {}

---@class Tasks.FsioScope
---@field owner thread|nil  # The coroutine that opened it (nil: the main one); anyone else gets the disk.
---@field stat table<string, table|false>
---@field lstat table<string, table|false>
---@field real table<string, string>
---@field memo table<string, any>

---The answers of the disk while a read scope is open (see `M.read_scope`); nil outside one.
---@type Tasks.FsioScope|nil
local scope = nil

---The open scope, when the code that asks is the code that opened it. A scope left open over a yield never serves
---another coroutine: it would answer from a state of the disk that is long gone.
---@return Tasks.FsioScope|nil
local function active()
  if scope and scope.owner == coroutine.running() then
    return scope
  end
  return nil
end

---Forget what the open scope knows: a write changes the disk under it.
local function drop_cache()
  local s = active()
  if s then
    s.stat, s.lstat, s.real, s.memo = {}, {}, {}, {}
  end
end

---Run `fn` with the answers of `stat`, `lstat` and `realpath` remembered: one build of the read view asks the same
---folder (an area, `ROADMAP`, the base of a ref) many times, and the vault does not change while it is read. The scope
---ends with `fn` (also when it raises), so the next request sees the disk again. A scope inside a scope shares the
---outer one. Meant for reads; a write of this module empties what the scope remembers, so a question after it is
---answered from the disk again.
---@param fn fun(): any, any?
---@return any
---@return any?
function M.read_scope(fn)
  if scope then
    -- inside (shared) or in a foreign coroutine (the disk answers there, see `active`)
    return fn()
  end
  scope = { owner = coroutine.running(), stat = {}, lstat = {}, real = {}, memo = {} }
  local ok, a, b = pcall(fn)
  scope = nil
  if not ok then
    error(a, 0)
  end
  return a, b
end

---A named value that lives as long as the open read scope (`compute` runs once per scope); without a scope it just
---runs `compute`.
---@generic T
---@param key string
---@param compute fun(): T
---@return T
function M.scope_memo(key, compute)
  local s = active()
  if not s then
    return compute()
  end
  local hit = s.memo[key]
  if hit == nil then
    hit = compute()
    s.memo[key] = hit
  end
  return hit
end

---Whether a read scope is open for the code that asks (its answers are remembered).
---@return boolean
function M.in_scope()
  return active() ~= nil
end

---Whether the error code of a failed `stat` is a final answer ("it is not there"), and not a hiccup (a busy file, no
---handles left, a denied folder) that the next question may not have.
---@param code string|nil
---@return boolean
local function is_absent(code)
  return code == "ENOENT" or code == "ENOTDIR"
end

---`uv.fs_stat`, answered once per read scope (a failure other than "not there" is not remembered).
---@param path string
---@return table|nil
function M.stat(path)
  local s = active()
  if not s then
    return uv.fs_stat(path)
  end
  local hit = s.stat[path]
  if hit == nil then
    local st, _, code = uv.fs_stat(path)
    if st then
      hit = st
    elseif is_absent(code) then
      hit = false
    else
      return nil
    end
    s.stat[path] = hit
  end
  return hit or nil
end

---`uv.fs_lstat`, answered once per read scope. Only what is there is remembered: a link guard that asked "is this a
---link?" must see a link that appears a moment later.
---@param path string
---@return table|nil
function M.lstat(path)
  local s = active()
  if not s then
    return uv.fs_lstat(path)
  end
  local hit = s.lstat[path]
  if hit == nil then
    hit = uv.fs_lstat(path)
    if hit then
      s.lstat[path] = hit
    end
  end
  return hit
end

---`uv.fs_realpath`, answered once per read scope. Only an answer is remembered, not a miss (the same reason as
---`lstat`; what repeats is the real path of the vault root).
---@param path string
---@return string|nil
function M.realpath(path)
  local s = active()
  if not s then
    return uv.fs_realpath(path)
  end
  local hit = s.real[path]
  if hit == nil then
    hit = uv.fs_realpath(path)
    if hit then
      s.real[path] = hit
    end
  end
  return hit
end

---Forward slashes, no trailing slash (a bare drive root `C:/` or `/` is kept).
---@param path string
---@return string
function M.norm(path)
  local p = unify_slashes(path)
  if #p > 1 and p:sub(-1) == "/" and not p:match("^%a:/$") then
    p = p:sub(1, -2)
  end
  return p
end

---@param path string
---@return string
function M.dirname(path)
  return (M.norm(path):match("^(.*)/[^/]*$")) or "."
end

---The entries of a folder, `name, kind` each, as `vim.fs.dir` gives them: with `opts.depth` also the ones of the folders
---below (`sub/name`), links not followed. `vim.fs.dir` itself reads a variable in the path: for a folder that is really
---called `$NAME` it lists the folder the variable points at, and what is written or deleted after that is wrong.
---@param path string
---@param opts? { depth?: integer }
---@return fun(): string|nil, string|nil
function M.dir(path, opts)
  local max = opts and opts.depth or 1
  local queue = { { rel = "", level = 1 } }
  local current, handle
  return function()
    while true do
      if not handle then
        current = table.remove(queue, 1)
        if not current then
          return nil
        end
        handle = uv.fs_scandir(current.rel == "" and path or (path .. "/" .. current.rel))
      end
      local name, kind
      if handle then
        name, kind = uv.fs_scandir_next(handle)
      end
      if name then
        local rel = current.rel == "" and name or (current.rel .. "/" .. name)
        if kind == "directory" and current.level < max then
          queue[#queue + 1] = { rel = rel, level = current.level + 1 }
        end
        return rel, kind
      end
      handle = nil
    end
  end
end

---The folder of `path` (`path` itself when it is one) or the nearest one above it that holds an entry `name`. Like
---`M.dir` it takes the path as it is.
---@param path string  absolute
---@param name string
---@return string|nil
function M.holder_above(path, name)
  local dir = M.norm(path)
  while true do
    if uv.fs_stat((dir:gsub("/$", "")) .. "/" .. name) then
      return dir
    end
    local parent = M.norm(vim.fs.dirname(dir))
    if parent == dir or parent == "." or parent == "" then
      return nil
    end
    dir = parent
  end
end

---@param path string
---@return boolean
function M.is_dir(path)
  local st = M.stat(path)
  return st ~= nil and st.type == "directory"
end

---Whether two paths name the same file: normalised, and case-insensitive where the file system is (Windows).
---@param a string
---@param b string
---@return boolean
function M.same_path(a, b)
  a, b = M.norm(a), M.norm(b)
  if require("lib.nvim.cross.platform.is_windows")() then
    return a:lower() == b:lower()
  end
  return a == b
end

---`path` with its folder where it really is: links on the way are resolved, the last name is taken as it stands (an
---entry that is a link stays that entry). A folder that is gone counts by the nearest one above it that is there. This is
---how Neovim names a buffer. A path that is not absolute, and any path on a host without `fs_realpath`, comes back
---normalised only.
---@param path string
---@return string
function M.real_folder(path)
  local p = M.norm(path)
  local dir, name = p:match("^(.+)/([^/]+)$")
  if not dir or not (dir:match("^/") or dir:match("^%a:")) or not (uv and uv.fs_realpath) then
    return p
  end
  if dir:match("^%a:$") then
    dir = dir .. "/"
  end
  local real = M.norm(require("lib.nvim.fs.normkey")(dir))
  return (real:gsub("/$", "")) .. "/" .. name
end

---The folder `dir` where it really is, itself resolved too (for a folder that is asked as a place, not as an entry). One
---that is not there, and any on a host without `fs_realpath`, comes back normalised only.
---@param dir string
---@return string
function M.real_dir(dir)
  local real = uv and uv.fs_realpath and M.realpath(dir)
  return M.norm(real or dir)
end

---Whether two paths name the same entry, also when one of them goes over a linked folder: a buffer's name has its folder
---resolved, a path of the engine is spelled as the vault was given. The disk is asked only when the last names agree and
---the texts do not.
---@param a string
---@param b string
---@return boolean
function M.same_file(a, b)
  if M.same_path(a, b) then
    return true
  end
  local name_a, name_b = M.norm(a):match("[^/]+$"), M.norm(b):match("[^/]+$")
  if not (name_a and name_b and M.same_path(name_a, name_b)) then
    return false
  end
  return M.same_path(M.real_folder(a), M.real_folder(b))
end

---Whether `path` is itself a symbolic link or a junction (not what it points to).
---@param path string
---@return boolean
function M.is_link(path)
  local st = M.lstat(path)
  return st ~= nil and st.type == "link"
end

---Whether `child` is `parent` or lies below it (a text test on normalised paths, case-insensitive on Windows): it does
---not look at the disk, so resolve links first (`uv.fs_realpath`) when the question is where a file really is.
---@param parent string
---@param child string
---@return boolean
function M.is_inside(parent, child)
  parent, child = M.norm(parent), M.norm(child)
  if require("lib.nvim.cross.platform.is_windows")() then
    parent, child = parent:lower(), child:lower()
  end
  if child == parent then
    return true
  end
  local prefix = parent:sub(-1) == "/" and parent or (parent .. "/")
  return child:sub(1, #prefix) == prefix
end

---`path` relative to the folder `root` when it lies below it, as spelled on its own side (the casing on disk stays);
---`nil` when it does not, and for `root` itself. By the text first; when that says no, both are compared where they
---really are (`root` resolved, `path` with its folder resolved), so a linked root and a buffer's name fit together.
---@param root string
---@param path string
---@return string|nil
function M.rel_below(root, path)
  local function cut(parent, child)
    if not M.is_inside(parent, child) then
      return nil
    end
    local rel = child:sub(#parent + (parent:sub(-1) == "/" and 1 or 2))
    return rel ~= "" and rel or nil
  end
  root, path = M.norm(root), M.norm(path)
  local rel = cut(root, path)
  if rel or root == path or not (uv and uv.fs_realpath) then
    return rel
  end
  local real_root = M.realpath(root)
  return real_root and cut(M.norm(real_root), M.real_folder(path)) or nil
end

---@param path string
---@return boolean
function M.is_file(path)
  local st = M.stat(path)
  return st ~= nil and st.type == "file"
end

---Largest file `read` will load. A task file, an index or a Backlog README is a few KB (the biggest real
---one in the author's vault is ~120 KB); anything past this is not what it claims to be, and reading it
---whole would stall the editor on every scan (a data dump saved as `x.md`) or never return (a FIFO or a
---`/dev/zero` symlink named `x.md` on POSIX).
M.MAX_READ_BYTES = 2 * 1024 * 1024

---The third answer of `read` for a file a sync service keeps only online.
M.ONLINE_ONLY = "online-only"

---The attributes of a file as Windows has them, or nil (another system, a path it cannot ask for). A field, so that a
---spec can stand in for a sync service.
---@type fun(path: string): integer|nil
M.attributes = require("tasks_nvim.file_attributes")

---Whether a sync service holds the content of a file only online: opening it would download it (and block until that is
---done, or fail without a network). Windows says it in the attributes (`OFFLINE`, `RECALL_ON_OPEN`,
---`RECALL_ON_DATA_ACCESS`), macOS in the flags of the file (`SF_DATALESS`). A service that mounts a drive of its own and
---sets neither is not recognised, nor is one on Linux.
---@param path string
---@param st? table  # its stat, when the caller has it
---@return boolean
function M.online_only(path, st)
  -- With every byte on the disk there is nothing to fetch. The question to Windows costs as much as reading a small
  -- file, so it is asked only when less is there than the file is long.
  if st and st.blocks and st.size and st.blocks * 512 >= st.size then
    return false
  end
  local bits = M.attributes(path)
  if bits then
    -- 0x1000 + 0x40000 + 0x400000, bit by bit: the attributes are a plain number
    return math.floor(bits / 0x1000) % 2 == 1
      or math.floor(bits / 0x40000) % 2 == 1
      or math.floor(bits / 0x400000) % 2 == 1
  end
  local flags = st and st.flags or 0
  return math.floor(flags / 0x40000000) % 2 == 1 and vim.fn.has("mac") == 1
end

---Whether a text holds a NUL byte: no Markdown file has one, a file a sync or a crash left half written does (its end
---is there as zeros).
---@param text string
---@return boolean
function M.is_damaged(text)
  return text:find("\0", 1, true) ~= nil
end

---@param path string
---@return string
function M.damaged_message(path)
  return ("%s holds NUL bytes, as a half-written file does: it is not changed; restore it (version history of the sync service, git) first"):format(
    path
  )
end

---@param path string
---@return string
function M.online_message(path)
  return ("the sync service holds it only online, it is not downloaded unasked: %s"):format(path)
end

---Read a regular file of at most `MAX_READ_BYTES`; anything else is `nil, err`. A file that is only online is not
---read (nobody asked for the download).
---@param path string
---@param known? table  # a stat of `path` the caller just made (`model.from_file`): saves the second one
---@return string|nil content
---@return string|nil err
---@return string|nil reason  `ONLINE_ONLY`
function M.read(path, known)
  local st = known or uv.fs_stat(path)
  if st and st.type ~= "file" then
    return nil, ("not a regular file (%s): %s"):format(st.type, path)
  end
  if st and st.size > M.MAX_READ_BYTES then
    return nil, ("file is larger than %d bytes (%d): %s"):format(M.MAX_READ_BYTES, st.size, path)
  end
  if st and M.online_only(path, st) then
    return nil, M.online_message(path), M.ONLINE_ONLY
  end
  return read_file(path)
end

---`\r\n` -> `\n`, so a CRLF checkout compares equal to the generated LF text.
---@param s string
---@return string
function M.lf(s)
  return (s:gsub("\r\n", "\n"))
end

---The line ending a text uses: CRLF when it contains one, else LF.
---@param s string
---@return string
function M.eol_of(s)
  return s:find("\r\n", 1, true) and "\r\n" or "\n"
end

---Text that is safe to print: every control character (C0, DEL, and the C1
---range in its UTF-8 form, which xterm-like terminals also act on) becomes a
---space. A title, a ref or a file name is data from a file; an ESC in it would
---otherwise reach the terminal (`list`, `check`) or the generated index as an
---escape sequence (window title, OSC 52 clipboard write, cursor games).
---@param s string
---@return string
function M.clean(s)
  return (s:gsub("%c", " "):gsub("\194[\128-\159]", " "))
end

---`s` without leading and trailing whitespace, in linear time (the lib.nvim implementation; the usual
---`s:match("^%s*(.-)%s*$")` backtracks over a whitespace run and cost seconds on a 40 000-space line, SEC-32).
---Non-string input trims to `""`.
---@type fun(s: any): string
M.trim = require("lib.lua.strings.core").trim

---Double every run of backslashes that sits directly in front of a character matching `set` (a Lua
---pattern anchored by the caller, e.g. `"^[|]"`), and, with `at_end`, a run at the very end of `s`.
---Used before escaping that character with one more backslash: the escape would otherwise merge with
---the run (`\|` is an escaped pipe, `\\|` an escaped backslash and a live pipe in GFM).
---
---Linear in the length of `s`. The one-liner `s:gsub("(\\*)|", ...)` retries a long backslash run from
---every start position, so a title of 20 000 backslashes cost seconds on every index render (SEC-32).
---@param s string
---@param set string
---@param at_end? boolean
---@return string
function M.double_runs(s, set, at_end)
  local out, i, len = {}, 1, #s
  while i <= len do
    local j = s:find("\\", i, true)
    if not j then
      out[#out + 1] = s:sub(i)
      break
    end
    out[#out + 1] = s:sub(i, j - 1)
    local k = j
    while s:byte(k + 1) == 92 do
      k = k + 1
    end
    local run = s:sub(j, k)
    local nxt = s:sub(k + 1, k + 1)
    if (nxt ~= "" and nxt:find(set)) or (at_end and k == len) then
      out[#out + 1] = run .. run
    else
      out[#out + 1] = run
    end
    i = k + 1
  end
  return table.concat(out)
end

---One Markdown table cell: line breaks become spaces, terminal control characters go, and every `|` is
---escaped so it cannot split the cell (a backslash run in front of it is doubled first).
---@param s string
---@return string
function M.md_cell(s)
  local flat = M.clean((s:gsub("[\r\n]+", " ")))
  return (M.double_runs(flat, "^|"):gsub("|", "\\|"))
end

---@param path string
---@param err? string
---@return boolean ok
---@return string|nil err
local function ensure_parent(path, err)
  local ok, merr = mkdirp(M.dirname(path))
  if not ok then
    return false, err or merr
  end
  return true, nil
end

---Write `content` to `path` through a temp sibling and a rename, creating the parent directory. Bytes are
---written as given (no newline is appended). The work is `lib.nvim.fs.write.atomic`: flushed before the rename
---(a crash leaves the old or the new content, never an empty file) and taking over the mode of the file it replaces.
---
---A symlink at `path` is REPLACED by the new regular file (the safe default for files the vault owns: a link planted in
---a vault must not redirect a write outside it). `opts.follow_symlinks` writes through the link instead: for a document
---the USER named (`--write=<file>`, `chain.marker_docs`), which may well be a symlink to the original.
---
---No file that is only online is written over: what is in it is not known here. A Markdown file is not written when
---the old or the new text is damaged (`is_damaged`): what a sync service has not finished must not be sealed as the
---new version. With `opts.expect` (the text the
---change was made from) the file is read once more right before the write and must still say that; a sync service holds
---no lock of ours. `opts.generated` is for a file the caller has recognised as generated: a damaged one is replaced, its
---text comes from other files.
---@param path string
---@param content string
---@param opts? { follow_symlinks?: boolean, expect?: string, generated?: boolean }
---@return boolean ok
---@return string|nil err
---@return table|nil info  `{ code = "forbidden"|"conflict" }` for those refusals
function M.write_atomic(path, content, opts)
  drop_cache()
  local target = path
  if opts and opts.follow_symlinks then
    target = (vim.uv or vim.loop).fs_realpath(path) or path
  end
  local st = uv.fs_lstat(target)
  if st and st.type == "file" and M.online_only(target, st) then
    return false, M.online_message(path), { code = "forbidden" }
  end
  if target:match("%.md$") then
    if M.is_damaged(content) then
      return false, M.damaged_message(path), { code = "forbidden" }
    end
    local old
    if st and st.type == "file" then
      old = M.read(target, st)
      if old and M.is_damaged(old) and not (opts and opts.generated) then
        return false, M.damaged_message(path), { code = "forbidden" }
      end
    end
    if opts and opts.expect ~= nil and old ~= opts.expect then
      return false,
        ("%s changed while it was being written; nothing was changed, try again"):format(path),
        { code = "conflict" }
    end
  end
  return require("lib.nvim.fs.write.atomic")(target, content, { mkdirp = true, tag = "tasks-tmp" })
end

---Patch the frontmatter of a file: the `update` of `lib.nvim.markdown.frontmatter`, read and written through this module
---(so nothing damaged, only online or changed meanwhile is overwritten).
---@param path string
---@param patch table[]
---@return boolean ok
---@return string|nil err
---@return table|nil info  as `write_atomic`
function M.update_frontmatter(path, patch)
  local text, rerr = M.read(path)
  if not text then
    return false, rerr
  end
  local new_text, err = require("lib.nvim.markdown.frontmatter").update_text(text, patch)
  if not new_text then
    return false, err
  end
  if new_text == text then
    return true
  end
  return M.write_atomic(path, new_text, { expect = text })
end

---A path the user typed (`--write=`, an entry of `chain.marker_docs`) as an absolute, forward-slash path: `~`, `$VAR`
---and `%VAR%` are expanded (`lib.nvim.cross.fs.expand_path`), nothing else. `vim.fn.expand` would read `[1]` in
---`plan[1].md` as a wildcard and select another file, run a backtick span through the shell, and join several matches.
---@param path string
---@return string
function M.doc_path(path)
  local expanded = require("lib.nvim.cross.fs.expand_path")(path)
  return M.norm(vim.fn.fnamemodify(expanded, ":p"))
end

---The error `create_exclusive` answers when the target was already there. Compare through `is_exists`, not against
---the word: it is `lib.nvim.fs.create_exclusive`'s token. `copy` has its own (`COPY_EXISTS`).
M.EXISTS = require("lib.nvim.fs.create_exclusive").EXISTS

---@type fun(err: any): boolean
M.is_exists = require("lib.nvim.fs.create_exclusive").is_exists

---Create `path` with `content`, failing with `"exists"` when the file is
---already there. The existence test and the creation are one syscall.
---@param path string
---@param content string
---@return boolean ok
---@return string|nil err  `"exists"` when the file was already present
function M.create_exclusive(path, content)
  drop_cache()
  if path:match("%.md$") and M.is_damaged(content) then
    return false, M.damaged_message(path)
  end
  return require("lib.nvim.fs.create_exclusive")(path, content)
end

---Run `fn` while holding an advisory lock on `path` (`lib.nvim.fs.with_lock`): a hidden `.<name>.lock` file next to
---it. Every tasks.nvim process that read-modify-writes the same file (the Backlog README, a task's frontmatter) goes
---through it, so two of them (an agent's CLI and the dashboard) never start from the same text and drop each other's
---change. What the open read scope knows is dropped once the lock is held: another writer may have changed the disk
---while this one waited.
---
---`info.code` says why a lock failed: `locked` (another process holds it right now; `retryable`), `lock_stuck` (a
---lock nobody will release; remove it by hand) or `io`. What `fn` answers (up to three values) is handed back.
---@generic R
---@param path string
---@param fn fun(): R, string|nil, table|nil
---@param opts? { wait_ms?: integer, stale_s?: integer }
---@return R|nil result
---@return string|nil err
---@return table|nil info
function M.with_lock(path, fn, opts)
  -- The lock of a folder that is gone (a folder task moved by `done` while this one waited for it) makes the folder
  -- again for its lock file: what was made that way and stays empty is taken away afterwards.
  local made = {} ---@type string[]  deepest first
  local function create(lock, token)
    local missing = {}
    local dir = lock:match("^(.*)/[^/]*$")
    while dir and dir ~= "" and not uv.fs_stat(dir) do
      missing[#missing + 1] = dir
      dir = dir:match("^(.*)/[^/]*$")
    end
    local ok, err = require("lib.nvim.fs.create_exclusive")(lock, token)
    vim.list_extend(made, missing)
    return ok, err
  end
  local ran, res, res2, res3 = pcall(require("lib.nvim.fs.with_lock"), path, function()
    drop_cache()
    return fn()
  end, vim.tbl_extend("keep", opts or {}, { create_exclusive = create }))
  for _, dir in ipairs(made) do
    pcall(uv.fs_rmdir, dir) -- only an empty one goes
  end
  if not ran then
    error(res, 0)
  end
  return res, res2, res3
end

---The SHA-256 of some bytes, 64 hex digits (`lib.nvim.fs.etag`: a text with a NUL byte is hashed with the NUL
---replaced, still a function of the bytes).
---@type fun(text: string): string
M.sha256 = require("lib.nvim.fs.etag").sha256

---The version tag of some bytes: `sha256:` and the first 16 hex digits of their SHA-256.
---@type fun(text: string): string
M.etag = require("lib.nvim.fs.etag").of

---The lock file of `with_lock(<folder>/<name>)` moves with the folder when the folder is renamed while the lock is held;
---the release then finds nothing at the old place. Take the moved one away: `dir` is where the folder is now.
---@param dir string
---@param name string  # the file name the lock was taken for
---@return nil
function M.drop_moved_lock(dir, name)
  pcall(uv.fs_unlink, ("%s/.%s.lock"):format(dir, name))
end

---Rename a file or folder (one filesystem, so atomic). The target must not exist.
---Goes through `lib.nvim.cross.fs.mutate`, which retries a Windows sharing violation (an
---indexer or virus scanner holding a handle on a freshly written asset for a moment) instead
---of failing a whole `done` over it.
---@param from string
---@param to string
---@return boolean ok
---@return string|nil err
function M.rename(from, to)
  drop_cache()
  if uv.fs_stat(to) then
    return false, "target exists: " .. to
  end
  local ok, err = mutate.rename_file(from, to)
  if not ok then
    return false, tostring(err)
  end
  return true, nil
end

---The error `copy` answers when the target was already there. This module's own word, not `create_exclusive`'s
---token (`EXISTS`): the two operations come from different places and may differ one day. Compare through
---`is_copy_exists`.
M.COPY_EXISTS = "exists"

---@param err any
---@return boolean
function M.is_copy_exists(err)
  return err == M.COPY_EXISTS
end

---Copy a file, failing when the target exists. Creates the parent folder.
---@param from string
---@param to string
---@return boolean ok
---@return string|nil err  `COPY_EXISTS` when the target was already there
function M.copy(from, to)
  drop_cache()
  local ok, perr = ensure_parent(to)
  if not ok then
    return false, perr
  end
  local copied, err = uv.fs_copyfile(from, to, { excl = true })
  if not copied then
    if tostring(err):match("^EEXIST") then
      return false, M.COPY_EXISTS
    end
    return false, tostring(err)
  end
  return true, nil
end

---Copy a file so that the target is whole or not there: first to a `.part` beside it, then into place. The `.part` has
---the process and a time in its name, so two sessions that attach to one target never remove or fill each other's.
---A process killed during a large copy leaves its `.part`, never a target of the full size that holds only a part (a
---copy reserves the size first). Fails when the target exists, as `copy`.
---@param from string
---@param to string
---@return boolean ok
---@return string|nil err  `COPY_EXISTS` when the target was already there
function M.copy_whole(from, to)
  drop_cache()
  local ok, perr = ensure_parent(to)
  if not ok then
    return false, perr
  end
  if uv.fs_lstat(to) then
    return false, M.COPY_EXISTS
  end
  local part = ("%s.%d-%x.part"):format(to, uv.os_getpid(), uv.hrtime())
  local copied, err = uv.fs_copyfile(from, part, { excl = true })
  if not copied then
    uv.fs_unlink(part)
    return false, tostring(err)
  end
  -- A hard link does not replace what came meanwhile; a file system without links gets the look above and a rename.
  local linked, lerr = uv.fs_link(part, to)
  if linked then
    uv.fs_unlink(part)
    return true, nil
  end
  if tostring(lerr):match("^EEXIST") then
    uv.fs_unlink(part)
    return false, M.COPY_EXISTS
  end
  local renamed, rerr = uv.fs_rename(part, to)
  if not renamed then
    uv.fs_unlink(part)
    return false, tostring(rerr)
  end
  return true, nil
end

---Create a folder and its parents.
---@param path string
---@return boolean ok
---@return string|nil err
function M.mkdirp(path)
  drop_cache()
  local ok, err = mkdirp(path)
  if not ok then
    return false, tostring(err)
  end
  return true, nil
end

---@param path string
---@return boolean ok
---@return string|nil err
function M.remove(path)
  drop_cache()
  local ok, err = mutate.delete_file(path)
  if not ok then
    return false, tostring(err)
  end
  return true, nil
end

return M
