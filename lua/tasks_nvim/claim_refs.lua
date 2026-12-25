---@module 'tasks_nvim.claim_refs'
-- @scans-data: the folders it lists and the paths it names are task vaults, never the files of this plugin
---@brief Claims on every machine: each claim of a vault as a git ref `refs/claims/<area>/<slug>` on `origin`.
---@description
--- A claim (`tasks_nvim.claims`) is a file in the git folder of one clone, so another machine does not see it. A vault
--- that says so (`claims.json` in its root: `{ "schema": 1, "share": "origin" }`) shares its claims through `origin`:
---
---  - `refs/claims/<area>/<slug>` points at a commit that holds one file, `claim.json` (the text of the claim file). A
---    renewal is a commit on top of the one before, so every update is a fast-forward and no push ever needs a force; no
---    branch moves, so no workflow runs.
---  - Every push names what it expects on `origin` (`--force-with-lease=<ref>:<sha>`, empty for "there is none"): of two
---    machines that claim one task at once, one is refused, and takes its own claim back.
---  - `<claims.dir>/.origin/<area>/<slug>.json` is what `origin` held when it was last asked (the mirror). `claims.read`
---    and `claims.list` read it like a claim file, so reading a vault never starts git.
---
--- Without `claims.json` nothing here runs: no fetch, no push. The file is the switch because a vault that must not be
--- pushed has none; a file that cannot be read as one is no switch either.
---
---  - `enabled(root)`       does the vault share its claims
---  - `refresh(root, o)`    ask `origin` and bring the mirror up to date (never pushes)
---  - `known(root)`         how old the mirror is, whether `origin` answered last, and a digest of what it holds
---  - `flush(root, o)`      also push what this clone has to say: new and renewed claims, given back ones, and the
---                          claims that ran out long ago, whoever made them
---  - `forget(root, id)`    note that a claim was given back here, for the next `flush`
---
--- Without a network a claim still holds on this machine; it goes out with the next command that writes a claim.
---
--- Not its job: the rules of a claim (`claims`), and any other ref of the repository.

local git_cmd = require("tasks_nvim.git_cmd")
local fsio = require("tasks_nvim.fsio")
local proc = require("tasks_nvim.proc")
local vault = require("tasks_nvim.vault")

local M = {}

---The switch, in the root of the vault.
M.FILE = "claims.json"

M.PREFIX = "refs/claims/"

---The folder of the mirror, below the folder of the claims (its dot keeps it from being read as an area).
M.MIRROR = ".origin"

---The folder of the claims given back here that `origin` may still hold, below the mirror.
local GONE = ".gone"

---How long after its end a claim is taken off `origin` by whoever pushes next, in seconds: the clocks of two machines
---may differ.
M.GRACE = 3600

---How old the mirror may be for a command that only reads, in seconds.
M.MAX_AGE = 60

---How long git may take for one call over the network, in milliseconds: `READ_MS` when a command only reads (it goes on
---with what is known), the other two when it writes a claim.
M.READ_MS = 10000
M.FETCH_MS = 30000
M.PUSH_MS = 30000

---The same for a call that stays on this machine.
M.LOCAL_MS = 120000

---The largest claim taken from `origin`, in bytes.
M.MAX_BYTES = 16 * 1024

---@type string|nil
local problem

---What went wrong with the sharing since the last call, once (the command itself went through).
---@return string|nil
function M.take_problem()
  local p = problem
  problem = nil
  return p
end

---@param root string
---@param args string[]
---@param o? { stdin?: string, timeout?: integer }
---@return string|nil out
---@return string|nil err
---@return string raw  # stdout, also of a call that failed
local function git(root, args, o)
  o = o or {}
  local cmd = git_cmd.cmd(vim.list_extend({ "-C", root }, args))
  local res ---@type vim.SystemCompleted|nil
  local ok, job = pcall(vim.system, cmd, {
    stdin = o.stdin,
    env = { GIT_TERMINAL_PROMPT = "0", GCM_INTERACTIVE = "never" },
  }, function(done)
    res = done
  end)
  if not ok then
    return nil, tostring(job), ""
  end
  -- not `timeout` and `job:wait()`: on Windows only git itself is ended, its helper of the network keeps the pipes open,
  -- and `wait` answers nil after twice the time
  local ms = o.timeout or M.LOCAL_MS
  vim.wait(ms, function()
    return res ~= nil
  end, 10, true)
  if not res then
    pcall(job.kill, job, "sigkill")
    return nil, ("git %s: no answer within %g s"):format(args[1], ms / 1000), ""
  end
  local out = res.stdout or ""
  if proc.code(res) ~= 0 then
    local err = vim.trim(res.stderr or "")
    return nil, ("git %s: %s"):format(args[1], err ~= "" and err or "failed"), out
  end
  return out, nil, out
end

---Does the vault share its claims? A second result says why a `claims.json` that is there does not count.
---@param root string
---@return boolean
---@return string|nil why
function M.enabled(root)
  local path = root .. "/" .. M.FILE
  local st = fsio.lstat(path)
  if not st then
    return false, nil
  end
  if st.type ~= "file" or (st.size or 0) > 4096 then
    return false, M.FILE .. ": not a small regular file"
  end
  local ok, doc = pcall(vim.json.decode, fsio.read(path) or "")
  if not ok or type(doc) ~= "table" or doc.schema ~= 1 or doc.share ~= "origin" then
    return false, M.FILE .. ': not { "schema": 1, "share": "origin" }'
  end
  if type(vim.system) ~= "function" or not require("tasks_nvim.claims").common_git_dir(root) then
    return false, nil
  end
  return true, nil
end

-- ── the mirror ───────────────────────────────────────────────────────────────

---@param root string
---@return string
local function mirror_dir(root)
  return require("tasks_nvim.claims").dir(root) .. "/" .. M.MIRROR
end
M.mirror_dir = mirror_dir

---@param base string
---@param id string
---@return string
local function file_of(base, id)
  return base .. "/" .. id .. ".json"
end

---@param path string
---@param text string|nil  # nil: the file goes
local function put(path, text)
  if text then
    fsio.mkdirp(fsio.dirname(path))
    fsio.write_atomic(path, text)
  elseif fsio.lstat(path) then
    fsio.remove(path)
  end
end

---@param path string
---@return string|nil
local function text_of(path)
  return fsio.is_file(path) and fsio.read(path) or nil
end

---Run `fn` alone among the processes that bring this clone's mirror up to date.
---@param root string
---@param fn fun(): any, string|nil
---@param wait_ms? integer  # How long to wait for the others (default `PUSH_MS`).
---@return any
---@return string|nil err
local function alone(root, fn, wait_ms)
  local dir = mirror_dir(root)
  if not (require("tasks_nvim.claims").ensure_dir(root) and fsio.mkdirp(dir)) then
    return nil, "cannot make " .. dir
  end
  return fsio.with_lock(dir .. "/sync", fn, { wait_ms = wait_ms or M.PUSH_MS })
end

-- ── what origin holds ────────────────────────────────────────────────────────

---@class Tasks.ClaimRef
---@field sha string            # The commit the ref points at.
---@field text? string          # The claim file in it (nil: none that can be used).
---@field claim? Tasks.Claim

---@param root string
---@param ms? integer  # How long it may take (default `FETCH_MS`).
---@return boolean|nil ok
---@return string|nil err
local function fetch(root, ms)
  local out, err = git(root, {
    "fetch",
    "--quiet",
    "--prune",
    "--no-tags",
    "--no-auto-gc",
    "--no-write-fetch-head",
    "origin",
    "+" .. M.PREFIX .. "*:" .. M.PREFIX .. "*",
  }, { timeout = ms or M.FETCH_MS })
  return out ~= nil or nil, err
end

---The refs as the last fetch or push left them in this clone, by task id.
---@param root string
---@return table<string, Tasks.ClaimRef>|nil
---@return string|nil err
local function refs(root)
  local out, err = git(root, { "for-each-ref", "--format=%(objectname) %(refname)", M.PREFIX })
  if not out then
    return nil, err
  end
  local found, order, ask = {}, {}, {}
  for sha, name in out:gmatch("(%x+) (%S+)") do
    local id = name:sub(#M.PREFIX + 1)
    local area, slug = vault.parse_id(id)
    if area and slug then
      found[id] = { sha = sha }
      order[#order + 1] = id
      ask[#ask + 1] = sha .. ":claim.json\n"
    end
  end
  if #order == 0 then
    return found, nil
  end
  local blobs, berr = git(root, { "cat-file", "--batch" }, { stdin = table.concat(ask) })
  if not blobs then
    return nil, berr
  end
  local claims = require("tasks_nvim.claims")
  local pos = 1
  for _, id in ipairs(order) do
    local eol = blobs:find("\n", pos, true)
    if not eol then
      break
    end
    local kind, size = blobs:sub(pos, eol - 1):match("^%x+ (%a+) (%d+)$")
    pos = eol + 1
    if kind then
      local len = tonumber(size) --[[@as integer]]
      local text = blobs:sub(pos, pos + len - 1)
      pos = pos + len + 1
      local claim = kind == "blob" and len <= M.MAX_BYTES and claims.decode(text) or nil
      if claim then
        found[id].text, found[id].claim = text, claim
      end
    end
  end
  return found, nil
end

---The claim file of this clone goes when it still is `text`: somebody changed the claim on `origin`.
---@param root string
---@param id string
---@param text string
local function drop_local(root, id, text)
  local path = require("tasks_nvim.claims").path(root, id)
  if not path or text_of(path) ~= text then
    return
  end
  fsio.with_lock(path, function()
    if text_of(path) == text then
      fsio.remove(path)
    end
    return true
  end)
end

---Bring the mirror to what `origin` holds. A claim of this clone that `origin` had and has no more (given back or
---finished on another machine), or has under another text (taken over there), goes here too.
---@param root string
---@param remote table<string, Tasks.ClaimRef>
local function reconcile(root, remote)
  local dir = mirror_dir(root)
  local ids = {}
  require("tasks_nvim.claims").files_in(dir, ids)
  for id in pairs(remote) do
    ids[id] = true
  end
  for id in pairs(ids) do
    local old = text_of(file_of(dir, id))
    local new = remote[id] and remote[id].text
    if old and old ~= new then
      drop_local(root, id, old)
    end
    -- given back here, not yet there: it is no claim any more
    if new and text_of(file_of(dir .. "/" .. GONE, id)) == new then
      new = nil
    end
    if new ~= old then
      put(file_of(dir, id), new)
    end
  end
end

---When `origin` was last asked, whether it answered, and when it last did (seconds since 1970).
---@param root string
---@return integer|nil asked
---@return boolean ok
---@return integer|nil answered
local function stamped(root)
  local text = text_of(mirror_dir(root) .. "/asked") or ""
  local at, word, last = text:match("^(%d+) (%a+) ?(%d*)")
  local asked = tonumber(at) --[[@as integer|nil]]
  if word == "ok" then
    return asked, true, asked
  end
  return asked, false, tonumber(last) --[[@as integer|nil]]
end

---Note that `origin` was asked: `<when> ok`, or `<when> failed <when it last answered>`.
---@param root string
---@param err string|nil
local function stamp(root, err)
  local line = ("%d ok"):format(os.time())
  if err then
    local _, _, answered = stamped(root)
    line = ("%d failed %s"):format(os.time(), answered or "")
  end
  put(mirror_dir(root) .. "/asked", vim.trim(line) .. "\n")
end

---Ask `origin` for the claims and bring the mirror up to date. Never pushes. `max_age`: do nothing when that was tried
---within so many seconds (an `origin` that does not answer is not waited for at every command).
---`wait_ms`: how long to wait for another process that is at it. `now`: the time `max_age` counts from.
---@param root string
---@param o? { max_age?: integer, wait_ms?: integer, now?: integer }
---@return boolean|nil ok  # nil: `origin` was not reached, the mirror is as it was
---@return string|nil err
function M.refresh(root, o)
  local on, why = M.enabled(root)
  if not on then
    problem = why or problem
    return true, nil
  end
  local max_age = o and o.max_age or 0
  local function fresh()
    if max_age <= 0 then
      return false
    end
    local at = stamped(root)
    return at ~= nil and math.abs((o and o.now or os.time()) - at) < max_age
  end
  if fresh() then
    return true, nil
  end
  local ok, err = alone(root, function()
    if fresh() then
      return true
    end
    local got, ferr = fetch(root, max_age > 0 and M.READ_MS or nil)
    local remote
    if got then
      remote, ferr = refs(root)
    end
    if not remote then
      stamp(root, ferr or "failed")
      return nil, ferr
    end
    reconcile(root, remote)
    -- last: the mirror is as old as this says
    stamp(root, nil)
    return true
  end, o and o.wait_ms)
  if not ok then
    problem = "the claims of other machines were not asked for: " .. tostring(err)
    return nil, err
  end
  return true, nil
end

---@class Tasks.ClaimsKnown
---@field reached boolean     # `origin` answered when it was last asked.
---@field answered? integer   # When it last answered, in seconds since 1970 (nil: never).
---@field rev string          # A digest of the claims it held then: another one when a claim there changed.

---What this clone knows of the claims on `origin`. Reads files only.
---@param root string
---@return Tasks.ClaimsKnown
function M.known(root)
  local _, reached, answered = stamped(root)
  local files, parts = {}, {}
  require("tasks_nvim.claims").files_in(mirror_dir(root), files)
  local ids = vim.tbl_keys(files)
  table.sort(ids)
  for _, id in ipairs(ids) do
    parts[#parts + 1] = id .. "\n" .. (text_of(files[id]) or "")
  end
  return {
    reached = reached,
    answered = answered,
    rev = "sha256:" .. vim.fn.sha256(table.concat(parts, "\n")):sub(1, 16),
  }
end

---The commit `origin` held for a task when it was last asked.
---@param root string
---@param id string
---@return string|nil
function M.sha(root, id)
  local out = git(root, { "rev-parse", "--verify", "--quiet", M.PREFIX .. id })
  return out and vim.trim(out) or nil
end

---Note that the claim of a task was given back here: the mirror forgets it at once, `origin` with the next `flush`.
---@param root string
---@param id string
---@return boolean known  # `origin` had one
function M.forget(root, id)
  local dir = mirror_dir(root)
  local path = file_of(dir, id)
  local text = text_of(path)
  if not text then
    return false
  end
  put(file_of(dir .. "/" .. GONE, id), text)
  put(path, nil)
  return true
end

-- ── pushing ──────────────────────────────────────────────────────────────────

---@class Tasks.ClaimPush
---@field id string
---@field old? string   # The commit the ref has to have (nil: there must be none).
---@field text? string  # The claim (nil: the ref goes).
---@field new? string   # The commit made for it.

---The commit of a claim, on top of the one before.
---@param root string
---@param item Tasks.ClaimPush
---@param sign boolean
---@return string|nil sha
---@return string|nil err
local function commit(root, item, sign)
  local blob, err = git(root, { "hash-object", "-w", "--stdin" }, { stdin = item.text })
  if not blob then
    return nil, err
  end
  local tree
  tree, err = git(root, { "mktree" }, {
    stdin = ("100644 blob %s\tclaim.json\n"):format(vim.trim(blob)),
  })
  if not tree then
    return nil, err
  end
  local args = { "commit-tree", vim.trim(tree) }
  if item.old then
    vim.list_extend(args, { "-p", item.old })
  end
  if sign then
    args[#args + 1] = "-S"
  end
  local sha
  sha, err = git(root, args, { stdin = "claim: " .. item.id .. "\n" })
  return sha and vim.trim(sha) or nil, err
end

---@param root string
---@param items Tasks.ClaimPush[]
---@return table<string, boolean>|nil done  # by id: true, or false when `origin` had something else
---@return string|nil err
---@return table<string, string>|nil reasons  # by id, git's words for a refusal
local function push(root, items)
  local sign = vim.trim(
    git(root, { "config", "--type=bool", "--default=false", "--get", "commit.gpgsign" }) or ""
  ) == "true"
  local args, specs = { "push", "--porcelain" }, {}
  for _, item in ipairs(items) do
    if item.text then
      local sha, err = commit(root, item, sign)
      if not sha then
        return nil, err
      end
      item.new = sha
    end
    local ref = M.PREFIX .. item.id
    args[#args + 1] = ("--force-with-lease=%s:%s"):format(ref, item.old or "")
    specs[#specs + 1] = (item.new or "") .. ":" .. ref
  end
  args[#args + 1] = "origin"
  vim.list_extend(args, specs)
  local _, err, raw = git(root, args, { timeout = M.PUSH_MS })
  local done, reasons, any = {}, {}, false
  for flag, to, words in
    raw:gmatch("([^\n])\t[^\t\n]*:(" .. vim.pesc(M.PREFIX) .. "[^\t\n]+)\t([^\n]*)")
  do
    local id = to:sub(#M.PREFIX + 1)
    done[id] = flag ~= "!"
    reasons[id] = flag == "!" and words or nil
    any = true
  end
  if err and not any then
    -- the network, or a hook that refused
    return nil, err
  end
  return done, nil, reasons
end

---What this clone has to tell `origin`.
---@param root string
---@param remote table<string, Tasks.ClaimRef>
---@param over table<string, string>
---@param now string
---@param lost table<string, Tasks.Claim>
---@return Tasks.ClaimPush[]
local function plan(root, remote, over, now, lost)
  local claims = require("tasks_nvim.claims")
  local dir = mirror_dir(root)
  local items, taken = {}, {}
  local mine = {}
  claims.files_in(claims.dir(root), mine)
  for id, path in pairs(mine) do
    local text = text_of(path)
    local claim = text and claims.decode(text)
    local there = remote[id]
    if claim and claim.until_ > now and not (there and there.text == text) then
      local held = there and there.claim
      if
        held
        and held.until_ > now
        and not claims.same_holder(held, claim)
        and over[id] ~= there.sha
      then
        -- somebody else has it on origin, and nobody here said to pass that claim
        lost[id] = held
        drop_local(root, id, text --[[@as string]])
      elseif not (held and claims.same_holder(held, claim) and claims.newer(held, claim)) then
        items[#items + 1] = { id = id, old = there and there.sha, text = text }
        taken[id] = true
      end
    end
  end
  local gone = {}
  claims.files_in(dir .. "/" .. GONE, gone)
  for id, path in pairs(gone) do
    if not taken[id] and remote[id] and remote[id].text == text_of(path) then
      items[#items + 1] = { id = id, old = remote[id].sha }
      taken[id] = true
    else
      put(path, nil)
    end
  end
  local limit = claims.add_seconds(now, -M.GRACE)
  for id, there in pairs(remote) do
    if not taken[id] and there.claim and limit and there.claim.until_ <= limit then
      items[#items + 1] = { id = id, old = there.sha }
    end
  end
  table.sort(items, function(a, b)
    return a.id < b.id
  end)
  return items
end

---Tell `origin` what changed here: claims made or renewed, claims given back (`forget`), and claims of anybody that ran
---out more than `GRACE` ago. A claim made here while somebody else holds the task on `origin` is taken back (`lost`),
---except where the caller passed that very claim on purpose (`over`: the commit it saw, by task id).
---@param root string
---@param o? { over?: table<string, string>, now?: string }
---@return { lost: table<string, Tasks.Claim> }|nil result  # nil: `origin` does not know yet
---@return string|nil err
function M.flush(root, o)
  o = o or {}
  local lost = {}
  if not M.enabled(root) then
    return { lost = lost }, nil
  end
  local now = o.now or require("tasks_nvim.claims").now()
  local dir = mirror_dir(root)
  local ok, err = alone(root, function()
    local said
    for try = 1, 3 do
      -- the first try goes by what is known: a push that expects the wrong commit is refused, and then it is asked
      if try > 1 then
        local got, ferr = fetch(root)
        stamp(root, ferr)
        if not got then
          return nil, ferr
        end
      end
      local remote, rerr = refs(root)
      if not remote then
        return nil, rerr
      end
      reconcile(root, remote)
      local items = plan(root, remote, o.over or {}, now, lost)
      if #items == 0 then
        return true
      end
      local done, perr, reasons = push(root, items)
      if not done then
        return nil, perr
      end
      ---@cast reasons -nil
      local again, moved = false, {}
      for _, item in ipairs(items) do
        if done[item.id] then
          local ref = M.PREFIX .. item.id
          moved[#moved + 1] = item.new and ("update %s %s\n"):format(ref, item.new)
            or ("delete %s\n"):format(ref)
          put(file_of(dir, item.id), item.text)
          put(file_of(dir .. "/" .. GONE, item.id), nil)
          if not item.text and remote[item.id].text then
            drop_local(root, item.id, remote[item.id].text)
          end
        else
          again, said = true, reasons[item.id] or said
        end
      end
      git(root, { "update-ref", "--stdin" }, { stdin = table.concat(moved) })
      if not again then
        return true
      end
    end
    return nil, "origin refused: " .. (said or "no reason given")
  end)
  if not ok then
    problem = "the claims were not shared with origin (they hold on this machine, the next claim or unclaim tries again): "
      .. tostring(err)
    return nil, err
  end
  return { lost = lost }, nil
end

return M
