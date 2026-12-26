---@module 'tasks_nvim.checked'
---@brief On which machines the commits of a task were checked (`checked_on`), read from the run history of testing.nvim.
---@description
--- The history is `metrics.jsonl` of testing.nvim (and the `metrics.1.jsonl` it was cut to), found by the same rule
--- testing.nvim writes it with: `$TESTING_METRICS_FILE`, else `testing/metrics.jsonl` under the user's data folder. A
--- line of `testing ci commit` names the repository, the full commit and the machine: the pool id of a run with `--on`
--- (`machine`), else the host name, the one claims write too.
---
--- Checked means a run came to a judgement about the commit: clean, known-red, flaky or regression, a quick run as much
--- as a full one. A run that could not say (infra, unclassified) or did not run (docs-only, superseded) does not count.
--- A commit that was rebased after its check has another id and is not found: nothing is guessed, the field stays away.

local machines = require("tasks_nvim.machines")

local M = {}

M.FILE_ENV = "TESTING_METRICS_FILE"

local KINDS = { ["ci-commit"] = true, ["ci-commit-quick"] = true }
local VERDICTS = { clean = true, ["known-red"] = true, flaky = true, regression = true }

---How long a read history is taken as current without looking at its files: a document asks for every task.
local FRESH_MS = 1000

---`index[repo][first seven digits]` are the checked commits that begin so.
---@alias Tasks.CheckedIndex table<string, table<string, { sha: string, name: string }[]>>

---@type { stamp: string, looked: number, index: Tasks.CheckedIndex }|nil
local cache

---@param getenv fun(name: string): string|nil
---@return string|nil
local function history_file(getenv)
  local file = getenv(M.FILE_ENV)
  if file and file ~= "" then
    return vim.fs.normalize(file, { expand_env = true })
  end
  for _, var in ipairs({ "LOCALAPPDATA", "XDG_DATA_HOME" }) do
    local dir = getenv(var)
    if dir and dir ~= "" then
      return vim.fs.normalize(dir .. "/testing/metrics.jsonl")
    end
  end
  local home = getenv("HOME") or getenv("USERPROFILE")
  if home and home ~= "" then
    return vim.fs.normalize(home .. "/.local/share/testing/metrics.jsonl")
  end
  return nil
end

---@param index Tasks.CheckedIndex
---@param path string
local function read(index, path)
  local fh = io.open(path, "rb")
  if not fh then
    return
  end
  for line in fh:lines() do
    if line:find('"ci-commit', 1, true) then
      local ok, e = pcall(vim.json.decode, line)
      if
        ok
        and type(e) == "table"
        and KINDS[e.kind]
        and VERDICTS[e.verdict]
        and type(e.repo) == "string"
        and type(e.sha) == "string"
      then
        local name = machines.name(e.machine) or machines.name(e.host)
        if name then
          local repo, sha = e.repo:lower(), e.sha:lower()
          local by_start = index[repo] or {}
          index[repo] = by_start
          local start = sha:sub(1, 7)
          by_start[start] = by_start[start] or {}
          table.insert(by_start[start], { sha = sha, name = name })
        end
      end
    end
  end
  fh:close()
end

---Forget what was read: the next call looks at the files again.
function M.reset()
  cache = nil
end

---The checked commits, read again only when a file changed; the files are looked at once a second at most.
---@param getenv? fun(name: string): string|nil
---@return Tasks.CheckedIndex
function M.history(getenv)
  local now = (vim.uv or vim.loop).hrtime() / 1e6
  if cache and not getenv and now - cache.looked < FRESH_MS then
    return cache.index
  end
  local file = history_file(getenv or os.getenv)
  if not file then
    return {}
  end
  local paths = { (file:gsub("%.jsonl$", ".1.jsonl")), file }
  local stamp = {}
  for i, path in ipairs(paths) do
    local st = (vim.uv or vim.loop).fs_stat(path)
    stamp[i] = st and ("%s:%d:%d.%d"):format(path, st.size, st.mtime.sec, st.mtime.nsec) or "-"
  end
  local key = table.concat(stamp, "|")
  if not cache or cache.stamp ~= key then
    local index = {}
    read(index, paths[1])
    if paths[2] ~= paths[1] then
      read(index, paths[2])
    end
    cache = { stamp = key, looked = now, index = index }
  end
  cache.looked = now
  return cache.index
end

---The machines the commits of `commits` (`repo@sha`) were checked on, each once, in the order of the history; nil
---without any.
---@param commits string[]|nil
---@return string[]|nil
function M.of(commits)
  if not commits or #commits == 0 then
    return nil
  end
  local history = M.history()
  local names = {}
  for _, entry in ipairs(commits) do
    local repo, sha = tostring(entry):match("^([^@]+)@(%x+)$")
    if repo and #sha >= 7 then
      sha = sha:lower()
      local by_start = history[repo:lower()] or {}
      for _, run in ipairs(by_start[sha:sub(1, 7)] or {}) do
        if run.sha:sub(1, #sha) == sha then
          names[#names + 1] = run.name
        end
      end
    end
  end
  local merged = machines.merge(names)
  return #merged > 0 and merged or nil
end

return M
