---@module 'tasks_nvim.machine_rights'
---@brief What each of the user's machines may be given: one file of the user, and whether a task suits a machine.
---@description
--- `tasks next --machine=<id>` asks here. The file lies outside the vault and outside the app folders that a sandboxed
--- app redirects: `$TASKS_MACHINES_FILE`, else `$XDG_CONFIG_HOME/tasks/machines.json`, else
--- `~/.config/tasks/machines.json` (`%USERPROFILE%` on Windows). Its format is
--- `schemas/tasks-machines/1/tasks-machines.schema.json`; `contract/check.mjs` holds the same rules against it.
---
---  - **An id is that of `testing machines`** (lower-case letters, digits, `-`, `_`); `names` are the host names of the
---    same machine, as claims and `worked_on` write them. Never an address: one is refused, and not repeated.
---  - **Fail closed.** `testing machines` skips a bad entry, this file is refused as a whole: a misspelt `not_areas` that
---    is skipped would allow what it was written to forbid.
---  - **Private is what is not said to be public.** `public_areas` names the public ones, `private_areas` takes areas out
---    of a pattern again and always wins (whatever its case). An area nobody has thought of is private.
---
--- `judge` gives one reason, the first of `REASONS` that holds; nil means "offer it". The rights come before the state of
--- the task: what a machine may never have is not explained by "blocked".
---
--- Not its job: the order of the tasks (`next_pick`), the list to send (`next_list`), whether a machine is awake or busy
--- (testing.nvim).

local fsio = require("tasks_nvim.fsio")
local machines = require("tasks_nvim.machines")
local matcher = require("lib.nvim.fs.find_upward_dir.matcher")
local model = require("tasks_nvim.model")

local uv = vim.uv or vim.loop

local M = {}

---What a message calls the file: its path would name the account.
M.NAME = "tasks/machines.json"

---The version of the format.
M.VERSION = 1

---A larger file is refused unread.
M.MAX_BYTES = 64 * 1024

---The most machines, and the most entries of one list.
M.MAX_MACHINES = 50
M.MAX_LIST = 200

M.ROLES = { "workstation", "private" }
M.SYSTEMS = { "windows", "linux", "macos" }

---The word that stands for the machine the command runs on; no machine can be called so.
M.HERE = "here"

---Why a task is not offered, in the order they are asked. `private_text` is asked for the list to send only
---(`next_list`), `excluded` is what the caller left out (`--not-category`, `--no-tag`, `--model`).
M.REASONS = {
  "private_area",
  "private_text",
  "area",
  "workstation_only",
  "not_on_workstation",
  "system",
  "actor",
  "parked",
  "blocked",
  "decision",
  "claimed",
  "doing",
  "later",
  "effort",
  "effort_unknown",
  "model",
  "excluded",
}

---@class Tasks.MachineRights
---@field id string
---@field label string
---@field names string[]
---@field role "workstation"|"private"
---@field systems table<string, boolean>
---@field vault boolean
---@field private boolean
---@field max_effort? string
---@field allows fun(area: string): boolean   # `areas` without `not_areas`.
---@field models? table<string, boolean>      # nil: every model.
---@field patterns { areas: string[], not_areas: string[] }

---@class Tasks.MachineFile
---@field machines Tasks.MachineRights[]
---@field is_public fun(area: string): boolean
---@field patterns { public_areas: string[], private_areas: string[] }

---@param v any
---@return string
local function shown(v)
  local s = fsio.clean(tostring(v))
  return #s > 40 and (s:sub(1, 40) .. "...") or s
end

---@param v any
---@param known string[]
---@param where string
---@return string|nil err
local function unknown_key(v, known, where)
  for key in pairs(v) do
    if type(key) ~= "string" or not vim.tbl_contains(known, key) then
      return ("%sunknown key '%s' (known: %s)"):format(where, shown(key), table.concat(known, ", "))
    end
  end
  return nil
end

---A list of area names or globs; nil when there is none.
---@param v any
---@param where string
---@return string[]|nil list
---@return string|nil err
local function patterns(v, where)
  if v == nil then
    return nil, nil
  end
  if type(v) ~= "table" or not vim.islist(v) then
    return nil, where .. " has to be a list of area names (* and ? are allowed)"
  end
  if #v > M.MAX_LIST then
    return nil, ("%s holds more than %d entries"):format(where, M.MAX_LIST)
  end
  for _, p in ipairs(v) do
    if type(p) ~= "string" or #p > 100 or not p:match("^[%w_.*?-]+$") then
      return nil, ("%s: '%s' is no name or pattern of an area"):format(where, shown(p))
    end
  end
  return vim.deepcopy(v), nil
end

---A matcher that does not care for the case.
---@param list string[]|nil
---@return fun(name: string): boolean
local function folded(list)
  local match = matcher.build(vim.tbl_map(string.lower, list or {}))
  return function(name)
    return match(name:lower())
  end
end

local MACHINE_KEYS = {
  "id",
  "label",
  "names",
  "role",
  "systems",
  "vault",
  "private",
  "areas",
  "not_areas",
  "max_effort",
  "models",
}

---@param e any
---@param n integer  # Its place in the list, for a message about an entry without a valid id.
---@return Tasks.MachineRights|nil
---@return string|nil err
local function machine(e, n)
  local at = ("machine %d: "):format(n)
  if type(e) ~= "table" or (next(e) ~= nil and vim.islist(e)) then
    return nil, at .. "has to be an object"
  end
  if
    type(e.id) ~= "string"
    or #e.id > 32
    or not e.id:match("^[%l%d][%l%d_-]*$")
    or e.id == M.HERE
    or e.id == machines.NONE
  then
    return nil,
      at
        .. "id has to be the one of `testing machines`: lower-case letters, digits, - and _, up to 32, not here or none"
  end
  at = e.id .. ": "
  local err = unknown_key(e, MACHINE_KEYS, at)
  if err then
    return nil, err
  end
  if e.label ~= nil and (type(e.label) ~= "string" or e.label == "" or #e.label > 80) then
    return nil, at .. "label has to be a short text"
  end
  local names = {}
  if e.names ~= nil then
    if type(e.names) ~= "table" or not vim.islist(e.names) or #e.names > machines.MAX then
      return nil, at .. "names has to be a list of host names"
    end
    for _, name in ipairs(e.names) do
      -- a name with a domain is refused as well: the domain can tell the network. Neither is repeated
      if type(name) ~= "string" or machines.name(name) ~= name then
        return nil,
          at .. "names holds an entry that is no plain host name (never an address, no domain)"
      end
      names[#names + 1] = name
    end
  end
  if not vim.tbl_contains(M.ROLES, e.role) then
    return nil, at .. "role has to be one of " .. table.concat(M.ROLES, ", ")
  end
  if type(e.systems) ~= "table" or not vim.islist(e.systems) or #e.systems == 0 then
    return nil, at .. "systems has to name at least one of " .. table.concat(M.SYSTEMS, ", ")
  end
  local systems = {}
  for _, s in ipairs(e.systems) do
    if not vim.tbl_contains(M.SYSTEMS, s) then
      return nil,
        ("%ssystems: '%s' is none of %s"):format(at, shown(s), table.concat(M.SYSTEMS, ", "))
    end
    systems[s] = true
  end
  for _, key in ipairs({ "vault", "private" }) do
    if e[key] ~= nil and type(e[key]) ~= "boolean" then
      return nil, ("%s%s has to be true or false"):format(at, key)
    end
  end
  local areas, aerr = patterns(e.areas, at .. "areas")
  if aerr then
    return nil, aerr
  end
  local not_areas, nerr = patterns(e.not_areas, at .. "not_areas")
  if nerr then
    return nil, nerr
  end
  if e.max_effort ~= nil and not model.effort_days(e.max_effort) then
    return nil, at .. "max_effort has to be an effort like S, M or 2d"
  end
  local models
  if e.models ~= nil then
    if type(e.models) ~= "table" or not vim.islist(e.models) or #e.models > M.MAX_LIST then
      return nil, at .. "models has to be a list of model words"
    end
    models = {}
    for _, m in ipairs(e.models) do
      local word = model.model_word(m)
      if not word then
        return nil, ("%smodels: '%s' is no model word"):format(at, shown(m))
      end
      models[word] = true
    end
  end
  local allowed, forbidden = areas and matcher.build(areas) or nil, folded(not_areas)
  return {
    id = e.id,
    label = e.label and fsio.clean(e.label) or e.id,
    names = names,
    role = e.role,
    systems = systems,
    vault = e.vault == true,
    private = e.private == true,
    max_effort = e.max_effort,
    models = models,
    patterns = { areas = areas or {}, not_areas = not_areas or {} },
    allows = function(area)
      return (allowed == nil or allowed(area)) and not forbidden(area)
    end,
  },
    nil
end

---Check the text of the file.
---@param text any
---@return Tasks.MachineFile|nil file
---@return string|nil err  # Starts with `tasks/machines.json:`, names no path and no address.
function M.validate(text)
  local function refuse(why)
    return nil, M.NAME .. ": " .. why
  end
  if type(text) ~= "string" then
    return refuse("not text")
  end
  if #text > M.MAX_BYTES then
    return refuse(("larger than %d bytes"):format(M.MAX_BYTES))
  end
  local decoded, doc = pcall(vim.json.decode, text)
  if not decoded or type(doc) ~= "table" or doc[1] ~= nil then
    return refuse("not valid JSON (an object is expected)")
  end
  local err = unknown_key(doc, { "version", "public_areas", "private_areas", "machines" }, "")
  if err then
    return refuse(err)
  end
  if doc.version ~= M.VERSION then
    return refuse(("version has to be %d"):format(M.VERSION))
  end
  local public, perr = patterns(doc.public_areas, "public_areas")
  if perr then
    return refuse(perr)
  end
  local private, verr = patterns(doc.private_areas, "private_areas")
  if verr then
    return refuse(verr)
  end
  if type(doc.machines) ~= "table" or not vim.islist(doc.machines) then
    return refuse("machines has to be a list")
  end
  if #doc.machines > M.MAX_MACHINES then
    return refuse(("machines holds more than %d entries"):format(M.MAX_MACHINES))
  end
  local list, owner = {}, {}
  for n, e in ipairs(doc.machines) do
    local m, merr = machine(e, n)
    if not m then
      return refuse(merr --[[@as string]])
    end
    -- one name, one machine: otherwise a claim or `here` would belong to two
    for _, name in ipairs(vim.list_extend({ m.id }, m.names)) do
      local key = machines.key(name)
      if owner[key] and owner[key] ~= n then
        return refuse(("%s: '%s' is there twice"):format(m.id, shown(name)))
      end
      owner[key] = n
    end
    list[n] = m
  end
  local is_public, is_private = matcher.build(public or {}), folded(private)
  return {
    machines = list,
    patterns = { public_areas = public or {}, private_areas = private or {} },
    is_public = function(area)
      return is_public(area) and not is_private(area)
    end,
  },
    nil
end

---Where the file lies.
---@param getenv? fun(name: string): string|nil
---@return string|nil path
function M.path(getenv)
  getenv = getenv or os.getenv
  local function env(name)
    local v = getenv(name)
    return v and v ~= "" and v or nil
  end
  local file = env("TASKS_MACHINES_FILE")
  if file then
    return vim.fs.normalize(file)
  end
  local xdg = env("XDG_CONFIG_HOME")
  local home = env("HOME") or env("USERPROFILE")
  local base = xdg or (home and home .. "/.config")
  return base and vim.fs.normalize(base .. "/" .. M.NAME) or nil
end

---@class Tasks.MachineError
---@field code "not_found"|"invalid_argument"
---@field message string

---@param path? string  # Default: `M.path()`.
---@return Tasks.MachineFile|nil file
---@return Tasks.MachineError|nil err
function M.load(path)
  path = path or M.path()
  local st = path and uv.fs_stat(path)
  if not path or not st then
    return nil,
      {
        code = "not_found",
        message = "there is no file about your machines: write "
          .. M.NAME
          .. " below your config folder ($XDG_CONFIG_HOME, else ~/.config) or name one in $TASKS_MACHINES_FILE",
      }
  end
  local file, err
  if st.type ~= "file" then
    err = M.NAME .. ": is not a regular file"
  elseif st.size > M.MAX_BYTES then
    err = ("%s: larger than %d bytes"):format(M.NAME, M.MAX_BYTES)
  else
    local text = fsio.read(path)
    if not text then
      err = M.NAME .. ": cannot be read"
    else
      file, err = M.validate(text)
    end
  end
  if not file then
    return nil, {
      code = "invalid_argument",
      message = err --[[@as string]],
    }
  end
  return file, nil
end

---The machine a caller names: an id, a host name of it, or `here`.
---@param file Tasks.MachineFile
---@param word any
---@param here? string  # The name of this machine (default: `machines.here()`).
---@return Tasks.MachineRights|nil
---@return Tasks.MachineError|nil err
function M.find(file, word, here)
  local asked = type(word) == "string" and vim.trim(word) or ""
  local want = asked
  if asked == M.HERE then
    want = here or machines.here() or ""
  end
  if want ~= "" then
    for _, m in ipairs(file.machines) do
      for _, name in ipairs(vim.list_extend({ m.id }, m.names)) do
        if machines.key(name) == machines.key(want) then
          return m, nil
        end
      end
    end
  end
  local ids = vim.tbl_map(function(m)
    return m.id
  end, file.machines)
  local known = #ids > 0 and "known: " .. table.concat(ids, ", ") or "it names none"
  return nil,
    {
      code = "not_found",
      -- a word that is no name may be an address: it is not repeated
      message = asked == M.HERE and ("this machine is not in %s (%s)"):format(M.NAME, known)
        or ("no machine %sin %s (%s)"):format(
          machines.name(asked) and ("'%s' "):format(shown(asked)) or "of that name ",
          M.NAME,
          known
        ),
    }
end

---The systems a task needs: its tags `needs-windows`, `needs-linux`, `needs-macos`. The plain tags (`windows`) say what
---a task is about, not where it runs, and count for nothing here.
---@param task Tasks.Task
---@return string[]
function M.needs(task)
  local out = {}
  for _, s in ipairs(M.SYSTEMS) do
    if vim.tbl_contains(task.tags or {}, "needs-" .. s) then
      out[#out + 1] = s
    end
  end
  return out
end

---Whether the machine may have the task at all, whatever its state.
---@param rights Tasks.MachineRights
---@param file Tasks.MachineFile
---@param task Tasks.Task
---@return string|nil reason
function M.forbids(rights, file, task)
  if not rights.private and not file.is_public(task.area) then
    return "private_area"
  end
  if not rights.allows(task.area) then
    return "area"
  end
  local tags = task.tags or {}
  if rights.role ~= "workstation" and vim.tbl_contains(tags, "on-workstation") then
    return "workstation_only"
  end
  if rights.role == "workstation" and vim.tbl_contains(tags, "not-on-workstation") then
    return "not_on_workstation"
  end
  for _, s in ipairs(M.needs(task)) do
    if not rights.systems[s] then
      return "system"
    end
  end
  return nil
end

---Whether a task that could start suits the machine: its size and the model it recommends.
---@param rights Tasks.MachineRights
---@param task Tasks.Task
---@return string|nil reason
function M.misfit(rights, task)
  if rights.max_effort then
    local days = model.effort_days(task.effort)
    if not days then
      return "effort_unknown"
    end
    if days > model.effort_days(rights.max_effort) then
      return "effort"
    end
  end
  if rights.models and task.model and not rights.models[task.model] then
    return "model"
  end
  return nil
end

---The patterns that forbid something and match no area of the vault: most likely misspelt, so what they were written to
---keep back is not kept back.
---@param file Tasks.MachineFile
---@param rights Tasks.MachineRights
---@param areas string[]
---@return string[] notes
function M.idle_patterns(file, rights, areas)
  local out = {}
  for _, e in ipairs({
    { "private_areas", file.patterns.private_areas },
    { rights.id .. ".not_areas", rights.patterns.not_areas },
  }) do
    for _, p in ipairs(e[2]) do
      local match, found = folded({ p }), false
      for _, area in ipairs(areas) do
        found = found or match(area)
      end
      if not found then
        out[#out + 1] = ("%s: %s '%s' matches no area of the vault"):format(M.NAME, e[1], p)
      end
    end
  end
  return out
end

return M
