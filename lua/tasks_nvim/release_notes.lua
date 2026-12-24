---@module 'tasks_nvim.release_notes'
---@brief What is in a release: the tasks whose `commits=` lie between the previous tag and this one, and the plans and
---projects that name this tag in `release:`. The range comes from the local checkout of the repository.
-- @scans-data

local backlog_cache = require("tasks_nvim.backlog_cache")
local fsio = require("tasks_nvim.fsio")
local git_cmd = require("tasks_nvim.git_cmd")
local release = require("tasks_nvim.release")
local scan = require("tasks_nvim.scan")
local vault = require("tasks_nvim.vault")

local M = {}

M.SCHEMA = "tasks-release-notes/1"

---@class Tasks.ReleaseNotesTask
---@field id string
---@field title string
---@field area string
---@field done boolean
---@field commits string[]  # the entries of `commits=` that lie in the range

---@class Tasks.ReleaseNotes
---@field schema string
---@field repo string
---@field tag string
---@field previous? string        # absent: no earlier release tag, the range is the whole history of the tag
---@field tasks Tasks.ReleaseNotesTask[]
---@field targets { id: string, kind: "plan"|"project", title: string, finished: boolean }[]
---@field incomplete string[]     # what could not be read: the lists may be short

---@param dir string
---@param args string[]
---@return string|nil out
---@return string|nil err
local function git(dir, args)
  local cmd = git_cmd.cmd(vim.list_extend({ "-C", dir }, args))
  local ok, proc = pcall(vim.system, cmd, { text = true })
  if not ok then
    return nil, "git cannot be run"
  end
  local res = proc:wait(60000)
  if res.code ~= 0 then
    local first = vim.trim(res.stderr or ""):match("^[^\r\n]*")
    return nil, "git failed: " .. fsio.clean(first or "")
  end
  return res.stdout or ""
end

---@param a integer[]
---@param b integer[]
---@return boolean  # `a` is an earlier version than `b`
local function before(a, b)
  for i = 1, 3 do
    if a[i] ~= b[i] then
      return a[i] < b[i]
    end
  end
  return false
end

---The range of a tag in a checkout: the previous release tag reachable from it and the commits between the two.
---@param dir string
---@param tag string  # `vX.Y.Z`
---@return { previous?: string, commits: table<string, string[]> }|nil  # `commits`: the full hashes by their first 7 digits
---@return string|nil err
function M.range(dir, tag)
  local want = release.semver(tag)
  if not want then
    return nil, "the tag must be a release tag vX.Y.Z"
  end
  if not git(dir, { "rev-parse", "--verify", "--quiet", "refs/tags/" .. tag .. "^{commit}" }) then
    return nil, "there is no tag " .. tag .. " in the checkout"
  end
  local merged, merr = git(
    dir,
    { "for-each-ref", "--merged=refs/tags/" .. tag, "--format=%(refname:short)", "refs/tags" }
  )
  if not merged then
    return nil, merr
  end
  local earlier = {}
  for name in merged:gmatch("[^\r\n]+") do
    local v = release.semver(name)
    if v and before(v, want) then
      earlier[#earlier + 1] = { name = name }
    end
  end
  local previous = release.latest(earlier)
  local spec = "refs/tags/" .. tag
  local args = { "rev-list", spec }
  if previous then
    args[#args + 1] = "^refs/tags/" .. previous
  end
  local out, err = git(dir, args)
  if not out then
    return nil, err
  end
  local commits = {}
  for sha in out:gmatch("%x+") do
    local key = sha:sub(1, 7)
    commits[key] = commits[key] or {}
    table.insert(commits[key], sha)
  end
  return { previous = previous, commits = commits }
end

---The entries of `commits=` of a task that name `repo` and lie in the range.
---@param list string[]|nil
---@param repo string
---@param commits table<string, string[]>
---@return string[]
local function inside(list, repo, commits)
  local out = {}
  for _, entry in ipairs(list or {}) do
    local name, sha = tostring(entry):match("^([^@]+)@(%x+)$")
    if name and name:lower() == repo:lower() and #sha >= 7 then
      sha = sha:lower()
      for _, full in ipairs(commits[sha:sub(1, 7)] or {}) do
        if full:sub(1, #sha) == sha then
          out[#out + 1] = entry
          break
        end
      end
    end
  end
  return out
end

---What is in `<repo>@<tag>`.
---@param spec string
---@param opts { root?: string, repos_dir?: string }
---@return Tasks.ReleaseNotes|nil
---@return string|nil err
function M.collect(spec, opts)
  local entry, perr = release.parse_entry(spec)
  if not entry then
    return nil, perr
  end
  local repo, tag = entry.repo, entry.want
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  local dir = release.checkout_of(opts.repos_dir or vim.env.REPOS_DIR)(repo)
  if not dir then
    return nil, "no checkout of " .. repo .. " (set REPOS_DIR or give --repos-dir)"
  end
  local range, gerr = M.range(dir, tag)
  if not range then
    return nil, gerr
  end
  local incomplete = {}
  local tasks = {}
  local function add(task, done)
    local hit = inside(task.commits, repo, range.commits)
    if #hit > 0 then
      tasks[#tasks + 1] =
        { id = task.id, title = task.title, area = task.area, done = done, commits = hit }
    end
  end
  for _, a in ipairs(vault.areas(root)) do
    local open, oerr = scan.area(a.name, { root = root })
    for _, e in ipairs(type(oerr) == "table" and oerr or {}) do
      incomplete[#incomplete + 1] = fsio.clean(tostring(e))
    end
    for _, t in ipairs(open or {}) do
      add(t, false)
    end
    local finished, ferr = backlog_cache.entries(root, a.name)
    if finished == nil then
      ferr = { tostring(ferr) }
    end
    for _, e in ipairs(type(ferr) == "table" and ferr or {}) do
      incomplete[#incomplete + 1] = fsio.clean(tostring(e))
    end
    for _, e in ipairs(finished or {}) do
      add(e.task, true)
    end
  end
  table.sort(tasks, function(a, b)
    return a.id < b.id
  end)
  local targets, seen = {}, {}
  local want = release.semver(tag)
  for _, s in ipairs(release.sources({ root = root })) do
    for _, e in ipairs(s.entries) do
      local v = release.semver(e.want)
      if e.repo:lower() == repo:lower() and v and vim.deep_equal(v, want) and not seen[s.id] then
        seen[s.id] = true
        targets[#targets + 1] = { id = s.id, kind = s.kind, title = s.title, finished = s.finished }
      end
    end
  end
  return {
    schema = M.SCHEMA,
    repo = repo,
    tag = tag,
    previous = range.previous,
    tasks = tasks,
    targets = targets,
    incomplete = incomplete,
  }
end

return M
