---@module 'tasks_nvim.commit_links'
---@brief Where a commit `repo@sha` of a report lives: `<vault>/commit-links.json` names the repositories on GitHub.
---@description
--- A report names commits as `repo@sha`. The engine knows no remote of its own (the headless CLI, the desktop hub and
--- the web variant see no checkouts), so the vault says which repositories are on GitHub and under which owner:
---
---     { "version": 1, "github": { "octo-org": ["tasks.nvim", "appkit"], "someone": ["dotfiles"] } }
---
--- A commit of a listed repository gets the address `https://github.com/<owner>/<repo>/commit/<sha>`; any other stays
--- text. A name is matched without regard to case (GitHub's own rule); one listed under two owners leads nowhere (the
--- reader would not know which is meant). Only GitHub, only `https://`: the address is built here, never taken from the
--- file. A broken file is no links plus a note (`tasks check` reports it), never an error of a report.

local fsio = require("tasks_nvim.fsio")

local uv = vim.uv or vim.loop

local M = {}

---The file in the vault root.
M.FILE = "commit-links.json"

---The file format version it accepts.
M.VERSION = 1

---A larger file is refused unread (a list of names).
M.MAX_FILE_BYTES = 256 * 1024

---A GitHub owner: letters, digits and single dashes inside, at most 39 signs.
---@param name any
---@return boolean
function M.valid_owner(name)
  return type(name) == "string"
    and #name <= 39
    and name:match("^%w[%w%-]*$") ~= nil
    and not name:find("--", 1, true)
    and not name:match("%-$")
end

---A GitHub repository name: letters, digits, `.`, `_`, `-`, at most 100 signs, not `.` or `..`.
---@param name any
---@return boolean
function M.valid_repo(name)
  return type(name) == "string"
    and #name <= 100
    and name:match("^[%w%._%-]+$") ~= nil
    and name ~= "."
    and name ~= ".."
end

---Read the text of the file into a table `lower-case repo -> { owner, repo }`, with notes on what was left out.
---@param text string|nil
---@return table<string, { owner: string, repo: string }>|nil map
---@return string[] notes  entries left out
---@return string|nil err  the text is no commit-links file at all
function M.decode(text)
  if type(text) ~= "string" or vim.trim(text) == "" then
    return {}, {}, nil
  end
  local ok, data = pcall(vim.json.decode, text, { luanil = { object = true, array = true } })
  if not ok or type(data) ~= "table" or vim.islist(data) and next(data) ~= nil then
    return nil, {}, "not valid JSON"
  end
  if data.version ~= M.VERSION then
    return nil, {}, ("unknown version %s (expected %d)"):format(tostring(data.version), M.VERSION)
  end
  local github = data.github
  if type(github) ~= "table" or vim.islist(github) and next(github) ~= nil then
    return nil, {}, "no `github` table of owners"
  end
  local map, notes, twice = {}, {}, {}
  local owners = vim.tbl_keys(github)
  table.sort(owners, function(a, b)
    return tostring(a) < tostring(b)
  end)
  for _, owner in ipairs(owners) do
    local repos = github[owner]
    if not M.valid_owner(owner) then
      notes[#notes + 1] = ("owner '%s' is no GitHub name"):format(fsio.clean(tostring(owner)))
    elseif type(repos) ~= "table" or not vim.islist(repos) then
      notes[#notes + 1] = ("owner '%s': expected a list of repository names"):format(owner)
    else
      for _, repo in ipairs(repos) do
        if not M.valid_repo(repo) then
          notes[#notes + 1] = ("owner '%s': '%s' is no repository name"):format(
            owner,
            fsio.clean(tostring(repo))
          )
        else
          local key = repo:lower()
          local had = map[key]
          if had and had.owner:lower() ~= owner:lower() then
            twice[key] = true
            notes[#notes + 1] = ("repository '%s' is listed under two owners"):format(repo)
          elseif not had then
            map[key] = { owner = owner, repo = repo }
          end
        end
      end
    end
  end
  for key in pairs(twice) do
    map[key] = nil
  end
  return map, notes, nil
end

---@param root string
---@return string
function M.path(root)
  return root .. "/" .. M.FILE
end

---The repositories of the vault file. Never raises: no file is no links; a broken one is no links plus a note.
---@param root string
---@return table<string, { owner: string, repo: string }> map  lower-case repository name -> where it lives
---@return string[] notes  why the file or single entries were not used
---@return boolean ok      false when the file exists but could not be used at all
function M.load(root)
  local path = M.path(root)
  local st = uv.fs_stat(path)
  if not st then
    return {}, {}, true
  end
  if st.type ~= "file" then
    return {}, { ("%s is not a regular file"):format(M.FILE) }, false
  end
  if st.size > M.MAX_FILE_BYTES then
    return {}, { ("%s is larger than %d bytes"):format(M.FILE, M.MAX_FILE_BYTES) }, false
  end
  local text, rerr = fsio.read(path)
  if not text then
    return {}, { ("%s: %s"):format(M.FILE, tostring(rerr)) }, false
  end
  local map, notes, err = M.decode(text)
  if not map then
    return {}, { ("%s: %s"):format(M.FILE, err) }, false
  end
  return map, notes, true
end

---The address of a commit: `https://github.com/<owner>/<repo>/commit/<sha>` for a listed repository and a sha of
---seven to forty hex digits, else `nil`.
---@param map table<string, { owner: string, repo: string }>  from `load`
---@param repo string
---@param sha string
---@return string|nil
function M.url(map, repo, sha)
  if
    type(repo) ~= "string"
    or type(sha) ~= "string"
    or #sha < 7
    or #sha > 40
    or not sha:match("^%x+$")
  then
    return nil
  end
  local at = map[repo:lower()]
  if not at then
    return nil
  end
  return ("https://github.com/%s/%s/commit/%s"):format(at.owner, at.repo, sha:lower())
end

---The address of a listed repository on GitHub: `https://github.com/<owner>/<repo>`, else `nil`.
---@param map table<string, { owner: string, repo: string }>  from `load`
---@param repo string
---@return string|nil
function M.repo_url(map, repo)
  if type(repo) ~= "string" then
    return nil
  end
  local at = map[repo:lower()]
  if not at then
    return nil
  end
  return ("https://github.com/%s/%s"):format(at.owner, at.repo)
end

return M
