---@module 'tasks_nvim.release'
---@brief The release a plan or project is due for: `release: [<repo>@<target>, ...]`.
---@description
--- A plan or a project names the release that falls due once it is finished, per repository: a stage (`major`,
--- `minor`, `patch`: the next release of that size) or an exact tag (`vX.Y.Z`). Decision
--- `ALL/entscheidung-release-ziel-exakter-tag-oder-stufe` (2026-12-08, option A). Like `touches` it only links: it
--- never changes when a plan or project is done, and nothing here looks a tag up (a follow-up task does).
---
---     release: [tasks.nvim@minor, appkit@v0.4.0]
---
--- This module reads the field (`read`, for `plans.parse`), takes a value a write names (`entries_of`, for `plan_new`
--- and `plan_set`) and judges the repositories against `commit-links.json` for `check` (`unknown_repos`).
---
--- Not its job: the documents, writing the field, looking up tags.

local git_cmd = require("tasks_nvim.git_cmd")
local fsio = require("tasks_nvim.fsio")
local proc = require("tasks_nvim.proc")

local M = {}

---The stage words of a target.
---@type string[]
M.STAGES = { "major", "minor", "patch" }

---The most entries one file names.
M.MAX_ENTRIES = 20

---@class Tasks.ReleaseEntry
---@field repo string
---@field want string   # `major`, `minor`, `patch` or `vX.Y.Z`

---Whether a word is a target: a stage or an exact tag `vX.Y.Z`.
---@param want any
---@return boolean
function M.is_want(want)
  if type(want) ~= "string" then
    return false
  end
  for _, stage in ipairs(M.STAGES) do
    if want == stage then
      return true
    end
  end
  return want:match("^v%d+%.%d+%.%d+$") ~= nil
end

---One entry `<repo>@<target>` as a pair, or the reason it is none.
---@param text string
---@return Tasks.ReleaseEntry|nil entry
---@return string|nil err
function M.parse_entry(text)
  local repo, want = text:match("^([^@%s]+)@([^@%s]+)$")
  if not repo then
    return nil, "expected <repo>@<major|minor|patch|vX.Y.Z>, got " .. fsio.clean(text)
  end
  if not require("tasks_nvim.commit_links").valid_repo(repo) then
    return nil, "'" .. fsio.clean(repo) .. "' is no repository name"
  end
  if not M.is_want(want) then
    return nil,
      ("target '%s' of %s is neither major, minor, patch nor a tag vX.Y.Z"):format(
        fsio.clean(want),
        repo
      )
  end
  return { repo = repo, want = want }, nil
end

---@class Tasks.ReleaseRead
---@field entries Tasks.ReleaseEntry[]
---@field raw string[]    # the entries as the file writes them

---Read the entries of `release:`. A malformed entry, a repository named twice and entries beyond `MAX_ENTRIES` are
---`bad("release-bad", ...)` and left out.
---@param list string[]   # the entries, already a list of strings (`model.field_list`)
---@param bad fun(code: string, msg: string)
---@return Tasks.ReleaseRead
function M.read(list, bad)
  local out = { entries = {}, raw = {} }
  local seen = {}
  for _, entry in ipairs(list) do
    local text = vim.trim(entry)
    local parsed, err = M.parse_entry(text)
    if not parsed then
      bad("release-bad", "release: " .. err)
    elseif seen[parsed.repo:lower()] then
      bad("release-bad", "release names " .. parsed.repo .. " twice")
    elseif #out.entries >= M.MAX_ENTRIES then
      bad("release-bad", ("release: at most %d entries"):format(M.MAX_ENTRIES))
    else
      seen[parsed.repo:lower()] = true
      out.entries[#out.entries + 1] = parsed
      out.raw[#out.raw + 1] = text
    end
  end
  return out
end

---The entries a value of `release` names, as a write takes it (`plan_new`, `plan_set`): a list or a text split at
---commas (also in brackets). Returns the entries as `<repo>@<target>` strings in the order given.
---@param value string[]|string
---@return string[]|nil list
---@return string|nil err
function M.entries_of(value)
  local items = value
  if type(value) ~= "table" then
    local text = vim.trim(tostring(value))
    if text:sub(1, 1) == "[" and text:sub(-1) == "]" then
      text = text:sub(2, -2)
    end
    items = vim.split(text, ",", { plain = true })
  end
  local out, seen = {}, {}
  for _, item in ipairs(items) do
    local text = vim.trim(tostring(item))
    if text ~= "" then
      local parsed, err = M.parse_entry(text)
      if not parsed then
        return nil, "release: " .. err
      end
      if seen[parsed.repo:lower()] then
        return nil, "release names " .. parsed.repo .. " twice"
      end
      seen[parsed.repo:lower()] = true
      out[#out + 1] = text
    end
  end
  if #out > M.MAX_ENTRIES then
    return nil, ("release: at most %d entries"):format(M.MAX_ENTRIES)
  end
  return out, nil
end

---The entries whose repository `commit-links.json` does not list (matched without regard to case).
---@param entries Tasks.ReleaseEntry[]|nil
---@param repos table<string, any>   # `commit_links.load`: lower-case repository name -> where it lives
---@return Tasks.ReleaseEntry[]
function M.unknown_repos(entries, repos)
  local out = {}
  for _, e in ipairs(entries or {}) do
    if repos[e.repo:lower()] == nil then
      out[#out + 1] = e
    end
  end
  return out
end

---Days after finishing a plan or project until a missing exact tag is a warning (`release-missing`).
M.MISSING_AFTER_DAYS = 7

---One tag of a repository: its name and the day it was made (`YYYY-MM-DD`, the tagger's or the commit's day).
---@class Tasks.ReleaseTag
---@field name string
---@field date? string

---The numbers of a release tag `vX.Y.Z` (or `X.Y.Z`); nil for any other tag (`v1.2`, `v1.2.3-rc1`, `nightly`).
---@param tag string
---@return integer[]|nil version  # `{ major, minor, patch }`
function M.semver(tag)
  local a, b, c = tostring(tag):match("^v?(%d+)%.(%d+)%.(%d+)$")
  if not a then
    return nil
  end
  return { tonumber(a), tonumber(b), tonumber(c) }
end

---@param x integer[]
---@param y integer[]
---@return boolean
local function newer(x, y)
  for i = 1, 3 do
    if x[i] ~= y[i] then
      return x[i] > y[i]
    end
  end
  return false
end

---The newest release tag (by version, not by date).
---@param tags Tasks.ReleaseTag[]
---@return string|nil name
function M.latest(tags)
  local best, best_v
  for _, t in ipairs(tags) do
    local v = M.semver(t.name)
    if v and (not best_v or newer(v, best_v)) then
      best, best_v = t.name, v
    end
  end
  return best
end

---The tag a stage makes of the newest one: `minor` of `v0.3.2` is `v0.4.0`.
---@param latest string
---@param stage string  # major, minor or patch
---@return string|nil tag
function M.bump(latest, stage)
  local v = M.semver(latest)
  if not v then
    return nil
  end
  if stage == "major" then
    return ("v%d.0.0"):format(v[1] + 1)
  elseif stage == "minor" then
    return ("v%d.%d.0"):format(v[1], v[2] + 1)
  elseif stage == "patch" then
    return ("v%d.%d.%d"):format(v[1], v[2], v[3] + 1)
  end
  return nil
end

---@class Tasks.ReleaseState
---@field state "tagged"|"due"|"open"|"unchecked"
---@field tag? string      # `tagged`: the tag that fulfils the target
---@field suggest? string  # `open` or `due`: the tag to make (a stage on the newest tag, or the exact tag)

---Where one target stands. `finished`: the plan or project is done (on `since`, a day); `tags`: the repository's tags, nil when
---they cannot be read. An open plan is `open` whatever the tags say. A finished one is `tagged` when its exact tag exists,
---or, for a stage, when a release tag was made on or after the day it was finished; else `due`; without readable tags
---`unchecked`.
---@param entry Tasks.ReleaseEntry
---@param finished boolean
---@param since? string
---@param tags Tasks.ReleaseTag[]|nil
---@return Tasks.ReleaseState
function M.judge(entry, finished, since, tags)
  local function suggest()
    if entry.want:sub(1, 1) == "v" then
      return entry.want
    end
    local latest = tags and M.latest(tags)
    return latest and M.bump(latest, entry.want) or nil
  end
  if not finished then
    return { state = "open", suggest = suggest() }
  end
  if not tags then
    return { state = "unchecked" }
  end
  if entry.want:sub(1, 1) == "v" then
    local want_v = M.semver(entry.want)
    for _, t in ipairs(tags) do
      -- `0.4.0` and `v0.4.0` are the same release
      local v = M.semver(t.name)
      if
        t.name == entry.want or (v and want_v and not newer(v, want_v) and not newer(want_v, v))
      then
        return { state = "tagged", tag = t.name }
      end
    end
    return { state = "due", suggest = entry.want }
  end
  local found, found_v
  for _, t in ipairs(tags) do
    local v = M.semver(t.name)
    if v and t.date and (not since or t.date >= since) and (not found_v or newer(found_v, v)) then
      found, found_v = t.name, v
    end
  end
  if found then
    return { state = "tagged", tag = found }
  end
  return { state = "due", suggest = suggest() }
end

---Whether a missing exact tag is old enough to be a warning: the plan was finished `MISSING_AFTER_DAYS` days ago or more.
---@param since string|nil  # the day it was finished
---@param today string
---@return boolean
function M.overdue(since, today)
  local y, m, d = tostring(since):match("^(%d%d%d%d)-(%d%d)-(%d%d)$")
  local ty, tm, td = tostring(today):match("^(%d%d%d%d)-(%d%d)-(%d%d)$")
  if not y or not ty then
    return false
  end
  local a = os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 })
  local b = os.time({ year = tonumber(ty), month = tonumber(tm), day = tonumber(td), hour = 12 })
  return (b - a) / 86400 >= M.MISSING_AFTER_DAYS
end

---The tags of the local checkouts, each repository read at most once per reader and none before it is asked for.
---`dir_of(repo)` names the checkout (nil: none). Not in a checkout or git failing is nil (`unchecked`), never an error.
---@param dir_of fun(repo: string): string|nil
---@return fun(repo: string): Tasks.ReleaseTag[]|nil
function M.tag_reader(dir_of)
  local cache = {}
  return function(repo)
    local key = repo:lower()
    if cache[key] == nil then
      cache[key] = false
      local dir = dir_of(repo)
      if dir then
        local ok, job = pcall(
          vim.system,
          git_cmd.cmd({
            "-C",
            dir,
            "for-each-ref",
            "--format=%(refname:short)\t%(creatordate:short)",
            "refs/tags",
          }),
          { text = true }
        )
        local res = ok and job:wait(30000) or nil
        if res and proc.code(res) == 0 then
          local tags = {}
          for line in (res.stdout or ""):gmatch("[^\r\n]+") do
            local name, date = line:match("^(.-)\t(%d%d%d%d%-%d%d%-%d%d)$")
            tags[#tags + 1] = { name = name or line, date = date }
          end
          cache[key] = tags
        end
      end
    end
    return cache[key] or nil
  end
end

---The checkout of a repository under `repos_dir` (`$REPOS_DIR`): a directory with a `.git`, found without regard to case.
---@param repos_dir string|nil
---@return fun(repo: string): string|nil
function M.checkout_of(repos_dir)
  return function(repo)
    if type(repos_dir) ~= "string" or repos_dir == "" then
      return nil
    end
    local dir = repos_dir:gsub("\\", "/"):gsub("/+$", "") .. "/" .. repo
    local uv = vim.uv or vim.loop
    if uv.fs_stat(dir .. "/.git") then
      return dir
    end
    return nil
  end
end

---@class Tasks.ReleaseSource
---@field id string
---@field kind "plan"|"project"
---@field area string
---@field title string
---@field finished boolean
---@field since? string   # a finished one: the day it was finished
---@field path string
---@field entries Tasks.ReleaseEntry[]

---Every plan and project of the vault that names a `release:`, open or finished (a finished file keeps its field).
---Nothing is run for a vault without any.
---@param opts { root?: string }
---@return Tasks.ReleaseSource[]
function M.sources(opts)
  local out = {}
  local function add(file, kind)
    if file.release and #file.release > 0 then
      out[#out + 1] = {
        id = file.id,
        kind = kind,
        area = file.area,
        title = file.title,
        finished = false,
        path = file.path,
        entries = file.release,
      }
    end
  end
  for _, f in ipairs(require("tasks_nvim.plans").all(opts) or {}) do
    add(f, "plan")
  end
  for _, f in ipairs(require("tasks_nvim.projects").all(opts) or {}) do
    add(f, "project")
  end
  local projects = require("tasks_nvim.projects")
  local model = require("tasks_nvim.model")
  for _, item in ipairs(projects.finished_items(opts)) do
    local kind = projects.finished_kind(item)
    local meta = item.meta or {}
    if (kind == "plan" or kind == "project") and meta.release ~= nil then
      local read = M.read(model.field_list(meta.release, "release", function() end), function() end)
      if #read.entries > 0 then
        out[#out + 1] = {
          id = item.id,
          kind = kind,
          area = item.area,
          title = item.title,
          finished = true,
          since = model.done_date(item.path),
          path = item.path,
          entries = read.entries,
        }
      end
    end
  end
  table.sort(out, function(a, b)
    return a.id < b.id
  end)
  return out
end

---The state of every target of every source: `{ id, kind, area, title, finished, since?, repo, want, state, tag?, suggest? }`.
---@param sources Tasks.ReleaseSource[]
---@param read_tags fun(repo: string): Tasks.ReleaseTag[]|nil
---@return table[]
function M.states(sources, read_tags)
  local out = {}
  for _, s in ipairs(sources) do
    for _, e in ipairs(s.entries) do
      -- an open plan is `open` whatever the tags say: no checkout is read for it unless a stage needs the newest tag
      local tags = (s.finished or e.want:sub(1, 1) ~= "v") and read_tags(e.repo) or nil
      local j = M.judge(e, s.finished, s.since, tags)
      if not s.finished and not tags then
        j.suggest = e.want:sub(1, 1) == "v" and e.want or nil
      end
      out[#out + 1] = {
        id = s.id,
        kind = s.kind,
        area = s.area,
        title = s.title,
        finished = s.finished,
        since = s.since,
        repo = e.repo,
        want = e.want,
        state = j.state,
        tag = j.tag,
        suggest = j.suggest,
      }
    end
  end
  return out
end

return M
