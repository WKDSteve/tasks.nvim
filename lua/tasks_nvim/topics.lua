---@module 'tasks_nvim.topics'
---@brief The topic map of the learning paths: which path teaches a topic, and which topic has none.
---@description
--- A path names its topics in the frontmatter (`topics: [caching, resilienz]`). The words of a vault stand in
--- `<vault>/topics.json`, a JSON list of strings (or `{"topics": [...]}`); their order is the order of the map. A topic of
--- the list that no path names is a gap. `write` renders the map between two marker lines of a project file.

local fsio = require("tasks_nvim.fsio")
local vault = require("tasks_nvim.vault")

local M = {}

M.FILE = "topics.json"
M.START = "<!-- GENERATED:topics start -->"
M.END = "<!-- GENERATED:topics end -->"

---The words of `<vault>/topics.json`; empty without the file.
---@param root string
---@return string[]|nil words
---@return string|nil err
function M.words(root)
  local path = fsio.norm(root) .. "/" .. M.FILE
  if vim.uv.fs_stat(path) == nil then
    return {}, nil
  end
  local text, rerr = fsio.read(path)
  if not text then
    return nil, "cannot read " .. M.FILE .. ": " .. tostring(rerr)
  end
  local ok, doc = pcall(vim.json.decode, (text:gsub("^\239\187\191", "")))
  if not ok or type(doc) ~= "table" then
    return nil, M.FILE .. " is no JSON"
  end
  local list = doc.topics or doc
  if not vim.islist(list) then
    return nil, M.FILE .. " holds no list of topics"
  end
  local out, seen = {}, {}
  for _, w in ipairs(list) do
    if type(w) ~= "string" or w == "" or w:find("[%c|,]") then
      return nil, M.FILE .. ": a topic is a word without comma, bar or control character"
    end
    if not seen[w] then
      seen[w] = true
      out[#out + 1] = w
    end
  end
  return out, nil
end

---The finished paths of the vault (Backlogs): a topic taught by one is no gap.
---@param root string
---@return Tasks.PlanFile[]
function M.finished(root)
  local projects = require("tasks_nvim.projects")
  local out = {}
  for _, item in ipairs(projects.finished_items({ root = root })) do
    local area, slug = vault.parse_id(item.id)
    if area and slug and projects.finished_kind(item) == "path" then
      local f = require("tasks_nvim.paths").from_file(
        item.path,
        { area = area, slug = slug, location = "backlog", root = root }
      )
      f.finished = true
      out[#out + 1] = f
    end
  end
  return out
end

---@class Tasks.TopicRow
---@field topic string
---@field listed boolean     # It is in `topics.json`.
---@field paths string[]     # The paths that name it, open and finished, by id.
---@field points integer     # Their leaves.
---@field open integer       # The open ones.
---@field percent integer    # Closed leaves of all, rounded down; 0 without points.

---The map: every word of the list in its order, then the words paths name that are not in it.
---@param opts? { root?: string, paths?: Tasks.PlanFile[] }
---@return Tasks.TopicRow[]|nil rows
---@return string|nil err
function M.map(opts)
  opts = opts or {}
  local root, err = vault.root(opts)
  if not root then
    return nil, err
  end
  local words, werr = M.words(root)
  if not words then
    return nil, werr
  end
  local files = opts.paths
  if not files then
    local open, perr = require("tasks_nvim.paths").all({ root = root })
    if not open then
      return nil, perr
    end
    files = vim.list_extend(vim.list_extend({}, open), M.finished(root))
  end
  -- one file per id: the open one stands before a finished one of the same name
  local ids, unique = {}, {}
  for _, f in ipairs(files) do
    if not ids[f.id] then
      ids[f.id] = true
      unique[#unique + 1] = f
    end
  end
  files = unique
  local rows, by = {}, {}
  local function row(topic, listed)
    local r = { topic = topic, listed = listed, paths = {}, points = 0, open = 0, percent = 0 }
    rows[#rows + 1], by[topic] = r, r
    return r
  end
  for _, w in ipairs(words) do
    row(w, true)
  end
  local extra = {}
  for _, f in ipairs(files) do
    for _, t in ipairs(f.topics or {}) do
      if not by[t] and not vim.tbl_contains(extra, t) then
        extra[#extra + 1] = t
      end
    end
  end
  table.sort(extra)
  for _, t in ipairs(extra) do
    row(t, false)
  end
  for _, f in ipairs(files) do
    local seen = {}
    for _, t in ipairs(f.topics or {}) do
      local r = by[t]
      if r and not seen[t] then
        seen[t] = true
        r.paths[#r.paths + 1] = f.id
        if f.tree then
          r.points = r.points + f.tree.progress.total
          -- a finished path counts as done, whatever its file still shows open
          r.open = r.open + (f.finished and 0 or f.tree.progress.open)
        end
      end
    end
  end
  for _, r in ipairs(rows) do
    table.sort(r.paths)
    if r.points > 0 then
      r.percent = math.floor((r.points - r.open) * 100 / r.points)
    end
  end
  return rows, nil
end

---The map as a Markdown table.
---@param rows Tasks.TopicRow[]
---@return string[]
function M.table_lines(rows)
  local out = { "| Thema | Lernpfade | Fortschritt |", "| --- | --- | --- |" }
  for _, r in ipairs(rows) do
    local ids = {}
    for _, id in ipairs(r.paths) do
      ids[#ids + 1] = "`" .. id .. "`"
    end
    out[#out + 1] = ("| %s | %s | %s |"):format(
      (r.topic:gsub("|", "\\|")),
      #ids > 0 and table.concat(ids, ", ") or "— (Lücke)",
      #ids > 0 and (r.percent .. " %") or "—"
    )
  end
  return out
end

---Write the map between the two marker lines of an open project; every other byte stays.
---@param project_id string
---@param opts? { root?: string, dry_run?: boolean }
---@return { id: string, path: string, rows: integer, changed: boolean }|nil result
---@return string|nil err
function M.write(project_id, opts)
  opts = opts or {}
  local root, err = vault.root(opts)
  if not root then
    return nil, err
  end
  local file = require("tasks_nvim.projects").find(project_id, { root = root })
  if not file then
    return nil, "no such open project: " .. tostring(project_id)
  end
  local rows, rerr = M.map({ root = root })
  if not rows then
    return nil, rerr
  end
  local result = { id = file.id, path = file.path, rows = #rows, changed = false }
  local ok, werr = fsio.with_lock(file.path, function()
    local cur, cerr = fsio.read(file.path)
    if not cur then
      return nil, "cannot read " .. file.path .. ": " .. tostring(cerr)
    end
    local nl = cur:find("\r\n", 1, true) and "\r\n" or "\n"
    local lines = vim.split(cur, "\n", { plain = true })
    local first, last
    for i, line in ipairs(lines) do
      local bare = vim.trim(line)
      if bare == M.START and not first then
        first = i
      elseif bare == M.END and first then
        last = i
        break
      end
    end
    if not (first and last) then
      return nil, ("%s has no marker lines %s and %s"):format(file.id, M.START, M.END)
    end
    local cr = nl == "\r\n" and "\r" or ""
    local out = vim.list_slice(lines, 1, first)
    for _, l in ipairs(M.table_lines(rows)) do
      out[#out + 1] = l .. cr
    end
    vim.list_extend(out, vim.list_slice(lines, last))
    local text = table.concat(out, "\n")
    result.changed = text ~= cur
    if result.changed and not opts.dry_run then
      local wrote, wr_err = fsio.write_atomic(file.path, text)
      if not wrote then
        return nil, "cannot write " .. file.path .. ": " .. tostring(wr_err)
      end
    end
    return true
  end)
  if not ok then
    return nil, werr
  end
  return result, nil
end

return M
