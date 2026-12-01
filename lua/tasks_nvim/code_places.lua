---@module 'tasks_nvim.code_places'
-- @scans-data: the files it reads are the docmap maps of other repos, never the files of this plugin
---@brief The `code:` field of a task: the places in code it is about, in the notation of docmap.
---@description
--- A place is `[<repo>:]<repo-relative path>[#<name>]`: the id of a docmap node (the repo-relative path of a folder or
--- file) and, behind `#`, the declared name of a function in it (`lua/tasks_nvim/agent.lua#M.drop_job`). No line number:
--- a place means "today". Without `<repo>` it is in the repo of the task's area (the repo named like the area, as
--- `--stale=refs` takes it). `appkit:` alone (an empty path) is the root of a repo.
---
--- This module
---
--- * `parse` / `problem` judge one place (the rules of the model and of every writer);
--- * `list` reads a value as `set` and `new` take it (a list or a comma string, once each, at most `MAX`);
--- * `stale` finds the places a docmap map (`<repos>/<repo>/docs/map/module_map.json`) does not know: the hint
---   `code-place-stale` of `tasks check`, fail-open (no map, an unreadable map: nothing to say);
--- * `covers` decides whether a place asked for (`call find { code = [...] }`) covers a place of a task;
--- * `resolve` gives each place of a task its repo, the state of its map and its address on GitHub (the method
---   `code_places` of the contract, what a front end shows).
---
--- Not its job: opening a place (the hub of tasks-desktop does that), reading a map other than to look up ids and its
--- `meta.repo_url`.

local fsio = require("tasks_nvim.fsio")

local M = {}

---The most places one task holds.
M.MAX = 50

---The longest place, in bytes.
M.MAX_LEN = 300

---@class Tasks.CodePlace
---@field repo? string   # The repo folder name; nil: the repo of the task's area.
---@field path string    # Repo-relative, forward slashes; "" is the root of the repo.
---@field name? string   # The declared name of a function in the node.

---Read one place. A place that breaks a rule is refused with the reason.
---@param s any
---@return Tasks.CodePlace|nil place
---@return string|nil err
function M.parse(s)
  if type(s) ~= "string" then
    return nil, "a code place is text"
  end
  if s == "" then
    return nil, "a code place is empty"
  end
  if #s > M.MAX_LEN then
    return nil, ("code place is longer than %d bytes"):format(M.MAX_LEN)
  end
  if s:find("%c") then
    return nil, ("code place '%s' holds a control character"):format(fsio.clean(s))
  end
  -- what a flow list of the frontmatter cannot hold unquoted, and what no docmap id has
  if s:find("[,%[%]{}\"'\\]") then
    return nil, ("code place '%s' must not contain , [ ] { } quotes or a backslash"):format(s)
  end
  if s ~= vim.trim(s) then
    return nil, ("code place '%s' starts or ends with a blank"):format(s)
  end
  local place = {}
  local rest = s
  -- `<repo>:` comes before the first `/` and `#` (a name may hold a colon: `x.rs#Foo::bar`)
  local repo, after = s:match("^([^:/#]*):(.*)$")
  if repo then
    if not repo:match("^[A-Za-z0-9._-]+$") or repo == "." or repo == ".." then
      return nil,
        ("code place '%s': the repo '%s' is not a folder name of [A-Za-z0-9._-]"):format(s, repo)
    end
    -- `c:x` is a drive-relative path of Windows, not the repo `c`
    if repo:match("^%a$") then
      return nil, ("code place '%s': '%s:' is a drive letter, not a repo"):format(s, repo)
    end
    place.repo, rest = repo, after
  end
  local path, name = rest:match("^([^#]*)#(.*)$")
  if path then
    if name == "" then
      return nil, ("code place '%s': a name follows #"):format(s)
    end
    if vim.trim(name) ~= name or name:find("%s") then
      return nil, ("code place '%s': the name holds a blank"):format(s)
    end
    if path == "" then
      return nil, ("code place '%s': a function needs its file or folder"):format(s)
    end
    place.name = name
  else
    path = rest
  end
  if path == "" and not place.repo then
    return nil, ("code place '%s' names nothing"):format(s)
  end
  if path:find(":", 1, true) then
    return nil, ("code place '%s': a colon in the path (a drive letter?)"):format(s)
  end
  if path:sub(1, 1) == "/" then
    return nil, ("code place '%s' is an absolute path; a place is repo-relative"):format(s)
  end
  if path ~= "" then
    for seg in (path .. "/"):gmatch("([^/]*)/") do
      if seg == ".." then
        return nil, ("code place '%s' must not contain .."):format(s)
      end
      if seg == "" or seg == "." then
        return nil, ("code place '%s' has an empty or '.' segment"):format(s)
      end
    end
  end
  place.path = path
  return place, nil
end

---Why `s` is no place (nil: it is one).
---@param s any
---@return string|nil
function M.problem(s)
  local _, err = M.parse(s)
  return err
end

---The places of a `code` value as `set` and `new` take it: a list of strings (a string is split at commas, `[..]`
---around it is dropped), each a place, once each, at most `MAX`.
---@param value any
---@return string[]|nil list
---@return string|nil err
function M.list(value)
  if type(value) == "string" then
    local items = {}
    local inner = vim.trim(value):match("^%[(.*)%]$")
    for item in (inner or value):gmatch("[^,]+") do
      local t = vim.trim(item)
      if t ~= "" then
        items[#items + 1] = t
      end
    end
    value = items
  end
  if type(value) ~= "table" then
    return nil, "code must be a list"
  end
  local seen, out = {}, {}
  for _, item in ipairs(value) do
    local t = type(item) == "string" and vim.trim(item) or item
    local err = M.problem(t)
    if err then
      return nil, err
    end
    if not seen[t] then
      seen[t] = true
      out[#out + 1] = t
    end
  end
  if #out > M.MAX then
    return nil, ("code: at most %d places, got %d"):format(M.MAX, #out)
  end
  return out, nil
end

---The repo a place of a task of `area` is in.
---@param place Tasks.CodePlace
---@param area string
---@return string
function M.repo_of(place, area)
  return place.repo or area
end

---Whether the place asked for (`want`, it names its repo) covers the place `have` of a task of `area`: the same repo,
---and the same node or one below it; a wanted function only the very same function.
---@param want Tasks.CodePlace
---@param have Tasks.CodePlace
---@param area string
---@return boolean
function M.covers(want, have, area)
  if want.repo ~= M.repo_of(have, area) then
    return false
  end
  if want.name then
    return have.name == want.name and have.path == want.path
  end
  if want.path == "" or have.path == want.path then
    return true
  end
  return have.path:sub(1, #want.path + 1) == want.path .. "/"
end

---What a map knows: node id -> the set of its function names. nil when the map is not there or cannot be read.
---@param file string
---@return table<string, table<string, boolean>>|nil
local function read_map(file)
  if not fsio.is_file(file) then
    return nil
  end
  local text = fsio.read(file)
  if not text then
    return nil
  end
  local ok, doc = pcall(vim.json.decode, text, { luanil = { object = true, array = true } })
  if not ok or type(doc) ~= "table" or type(doc.nodes) ~= "table" then
    return nil
  end
  local known = {}
  for _, node in ipairs(doc.nodes) do
    if type(node) == "table" and type(node.id) == "string" then
      local fns = known[node.id] or {}
      for _, fn in ipairs(type(node.functions) == "table" and node.functions or {}) do
        if type(fn) == "table" and type(fn.name) == "string" then
          fns[fn.name] = true
        end
      end
      known[node.id] = fns
    end
  end
  return known, M.github_url(type(doc.meta) == "table" and doc.meta.repo_url or nil)
end

---A repository address on GitHub as a map names it (`meta.repo_url`): `https://github.com/<owner>/<repo>` with plain
---names, a trailing `/` or `.git` dropped; anything else (another host, a path below the repo, a token) is `nil`.
---@param url any
---@return string|nil
function M.github_url(url)
  if type(url) ~= "string" or #url > 200 then
    return nil
  end
  local s = url:gsub("/$", ""):gsub("%.git$", "")
  local owner, repo = s:match("^https://github%.com/([A-Za-z0-9-]+)/([A-Za-z0-9._-]+)$")
  if not owner or #owner > 39 or #repo > 100 or repo == "." or repo == ".." then
    return nil
  end
  return ("https://github.com/%s/%s"):format(owner, repo)
end

---@class Tasks.CodePlaceStale
---@field task Tasks.Task
---@field place string   # As written.
---@field repo string
---@field why "node"|"function"

---The places of `tasks` a docmap map does not know: the map of the place's repo (`<base>/<repo>/docs/map/module_map.json`,
---the first base that has the repo folder) lies there and names neither the node nor, with `#<name>`, the function.
---Fail-open: a repo without a map, a map that cannot be read and a place that is no place say nothing. One read per map.
---@param tasks Tasks.Task[]
---@param repo_bases string[]  # Folders that hold the repos by name.
---@return Tasks.CodePlaceStale[]
function M.stale(tasks, repo_bases)
  local maps = {} ---@type table<string, table|false>
  ---@param repo string
  ---@return table|nil
  local function map_of(repo)
    if maps[repo] == nil then
      maps[repo] = false
      for _, base in ipairs(repo_bases) do
        local dir = fsio.norm(base) .. "/" .. repo
        if fsio.is_dir(dir) then
          maps[repo] = read_map(dir .. "/docs/map/module_map.json") or false
          break
        end
      end
    end
    return maps[repo] or nil
  end
  local out = {}
  for _, t in ipairs(tasks) do
    for _, raw in ipairs(t.code or {}) do
      local place = M.parse(raw)
      if place and place.path ~= "" then
        local repo = M.repo_of(place, t.area)
        local known = repo:match("^[A-Za-z0-9._-]+$") and map_of(repo) or nil
        if known then
          local fns = known[place.path]
          if not fns then
            out[#out + 1] = { task = t, place = raw, repo = repo, why = "node" }
          elseif place.name and not fns[place.name] then
            out[#out + 1] = { task = t, place = raw, repo = repo, why = "function" }
          end
        end
      end
    end
  end
  return out
end

---@class Tasks.CodePlaceResolved
---@field place string   # As written in `code:`.
---@field repo string    # The repo it is in (the area's when the place names none).
---@field path string    # Repo-relative; "" is the root.
---@field name? string   # The function, behind `#`.
---@field docmap "found"|"stale"|"no_map"  # The map of the repo names it, does not, or there is no map.
---@field github? string # The repository on GitHub.
---@field github_file? string # The file or folder on GitHub (`<github>/blob/HEAD/<path>`; the root: the repository).

---A path for an address: every part percent-encoded but letters, digits and `. _ ~ -`, the parts joined by `/`.
---@param path string
---@return string
local function url_path(path)
  local parts = {}
  for part in (path .. "/"):gmatch("(.-)/") do
    parts[#parts + 1] = part:gsub("[^A-Za-z0-9._~-]", function(c)
      return ("%%%02X"):format(c:byte())
    end)
  end
  return table.concat(parts, "/")
end

---The places of the task `task` (its `code:`), each with its repo, whether the docmap map of that repo knows it, and its
---address on GitHub: from `links` (`commit_links.load` of the vault), else from the map's `meta.repo_url`. A place that
---breaks a rule is left out. One read per map; nothing is opened.
---@param task Tasks.Task
---@param repo_bases string[]  # Folders that hold the repos by name.
---@param links table<string, { owner: string, repo: string }>  # `commit_links.load` of the vault.
---@return Tasks.CodePlaceResolved[]
function M.resolve(task, repo_bases, links)
  local commit_links = require("tasks_nvim.commit_links")
  local maps = {} ---@type table<string, { known: table|false, url: string|nil }>
  local function map_of(repo)
    if maps[repo] == nil then
      maps[repo] = { known = false }
      if repo:match("^[A-Za-z0-9._-]+$") then
        for _, base in ipairs(repo_bases) do
          local dir = fsio.norm(base) .. "/" .. repo
          if fsio.is_dir(dir) then
            local known, url = read_map(dir .. "/docs/map/module_map.json")
            maps[repo] = { known = known or false, url = url }
            break
          end
        end
      end
    end
    return maps[repo]
  end
  local out = {}
  -- each place once, at most `MAX` (the field may hold more, or one twice: `check` says so; a front end gets a list it
  -- can key by place)
  local seen = {}
  for _, raw in ipairs(task.code or {}) do
    local place = (#out < M.MAX and not seen[raw]) and M.parse(raw) or nil
    seen[raw] = true
    if place then
      local repo = M.repo_of(place, task.area)
      local map = map_of(repo)
      local docmap = "no_map"
      if map.known then
        local fns = place.path == "" and {} or map.known[place.path]
        docmap = (place.path == "" or (fns and (not place.name or fns[place.name]))) and "found"
          or "stale"
      end
      local github = commit_links.repo_url(links, repo) or map.url
      out[#out + 1] = {
        place = raw,
        repo = repo,
        path = place.path,
        name = place.name,
        docmap = docmap,
        github = github,
        github_file = github
            and (place.path == "" and github or (github .. "/blob/HEAD/" .. url_path(place.path)))
          or nil,
      }
    end
  end
  return out
end

---The message of a `code-place-stale` hint.
---@param s Tasks.CodePlaceStale
---@return string
function M.stale_message(s)
  if s.why == "function" then
    return ("code place '%s': the docmap map of %s has no function of that name there (renamed or gone?)"):format(
      s.place,
      s.repo
    )
  end
  return ("code place '%s': the docmap map of %s has no such file or folder (moved or gone?)"):format(
    s.place,
    s.repo
  )
end

return M
