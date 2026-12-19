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

local fsio = require("tasks_nvim.fsio")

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

return M
