-- @scans-data: lists the report folders of the vault
---Reports and reference works of the vault: `<area>/ROADMAP/reports/<YYYY-MM-DD>_<topic>.md` (a report of an occasion)
---and `<area>/ROADMAP/nachschlagewerke/<topic>.md` (a reference kept up to date). `all` lists them, `read` gives the text
---of one with a table of the references in it that lead somewhere: a task (open or finished), another report, a file
---of the vault, a commit (`repo@sha`, recognized, not looked up). The table maps the raw string as it stands in the
---text to its target; it holds no offsets, a front end finds the raw strings in the Markdown it parses itself. What does
---not exist (a typo, a file that is gone, a path that leaves the vault) is not in the table and stays text.
local fm = require("lib.nvim.markdown.frontmatter")
local fsio = require("tasks_nvim.fsio")
local scan = require("tasks_nvim.scan")
local vault = require("tasks_nvim.vault")

local M = {}

---The folders below `<area>/ROADMAP/` and the kind of document they hold.
M.FOLDERS =
  { { dir = "reports", kind = "report" }, { dir = "nachschlagewerke", kind = "reference" } }
---At most this many files of the folder beside a report are listed.
M.MAX_FILES = 100
---At most this many references of one report are given.
M.MAX_REFS = 2000

---@class Tasks.Report
---@field id string        `<area>/<file name without .md>`
---@field area string
---@field name string      the file name without `.md`
---@field kind "report"|"reference"
---@field path string      the file on disk
---@field dir string       its folder
---@field title string
---@field date? string     `YYYY-MM-DD`
---@field files string[]   the files of the folder of the same name, relative to `dir`
---@field files_truncated boolean
---@field etag string      the version of its text (LF)

---The title of a report: `title:` of its frontmatter, else its first `# ` line, else its file name.
---@param text string
---@param name string
---@return string title
---@return string body   the text after the frontmatter
local function title_of(text, name)
  local parsed = fm.parse(text)
  local body = text
  if parsed and parsed.has_block then
    body = parsed.body or ""
    local t = parsed.meta and parsed.meta.title
    if type(t) == "string" and fsio.trim(t) ~= "" then
      return fsio.trim(fsio.clean(t)), body
    end
  end
  for line in (body .. "\n"):gmatch("([^\n]*)\n") do
    local h = line:match("^#%s+(.-)%s*$")
    if h and h ~= "" then
      return fsio.clean(h), body
    end
  end
  return name, body
end

---The day of a report (its name starts with it) or of a reference work (a line `Stand <day>` near its top).
---@param kind string
---@param name string
---@param text string
---@return string|nil
local function date_of(kind, name, text)
  local day = name:match("^(%d%d%d%d%-%d%d%-%d%d)_")
  if day or kind == "report" then
    return day
  end
  local n = 0
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do
    n = n + 1
    if n > 12 then
      break
    end
    local stand = line:match("Stand%s+(%d%d%d%d%-%d%d%-%d%d)")
    if stand then
      return stand
    end
  end
  return nil
end

---The Markdown files and the folders directly in a folder, each sorted (a link is neither).
---@param dir string
---@return string[] markdown
---@return string[] folders
local function listing(dir)
  local md, folders = {}, {}
  if not fsio.is_dir(dir) or fsio.is_link(dir) then
    return md, folders
  end
  for name, kind in vim.fs.dir(dir) do
    if kind == "file" and name:match("%.md$") then
      md[#md + 1] = name
    elseif kind == "directory" and not name:match("^%.") then
      folders[#folders + 1] = name
    end
  end
  table.sort(md)
  table.sort(folders)
  return md, folders
end

---Whether `folder` belongs to the report `name`: it is named like it, or like it with more after a `-` or `_`
---(`2026-11-17_spike-zero-copy-rohdaten/` beside `2026-11-17_spike-zero-copy.md`), and no other report of the folder
---has a longer name it starts with.
---@param folder string
---@param name string
---@param names string[]  the names (without `.md`) of every report of the folder
---@return boolean
local function owns(folder, name, names)
  local function fits(n)
    return folder == n
      or (folder:sub(1, #n) == n and folder:sub(#n + 1, #n + 1):match("[-_]") ~= nil)
  end
  if not fits(name) then
    return false
  end
  for _, other in ipairs(names) do
    if #other > #name and fits(other) then
      return false
    end
  end
  return true
end

---The files in the folders that belong to a report (`owns`), relative to the folder of the report, sorted. A folder that
---is a link or leaves the vault is none.
---@param root string
---@param dir string
---@param name string
---@param md string[]
---@param folders string[]
---@return string[] files
---@return boolean truncated
local function files_beside(root, dir, name, md, folders)
  local names = vim.tbl_map(function(f)
    return f:sub(1, -4)
  end, md)
  local out = {}
  for _, folder in ipairs(folders) do
    local own = dir .. "/" .. folder
    if owns(folder, name, names) and not fsio.is_link(own) and not vault.leaves(root, own) then
      for rel, kind in vim.fs.dir(own, { depth = 4 }) do
        if kind == "file" then
          out[#out + 1] = folder .. "/" .. rel:gsub("\\", "/")
        end
      end
    end
  end
  table.sort(out)
  if #out > M.MAX_FILES then
    return vim.list_slice(out, 1, M.MAX_FILES), true
  end
  return out, false
end

---One report from its file (`nil` when it cannot be read).
---@param root string
---@param area string
---@param folder { dir: string, kind: string }
---@param file string  the file name with `.md`
---@param md string[]  the Markdown files of the folder (`listing`)
---@param folders string[]  its folders
---@return Tasks.Report|nil report
---@return string|nil text
local function from_file(root, area, folder, file, md, folders)
  local dir = root .. "/" .. area .. "/ROADMAP/" .. folder.dir
  local path = dir .. "/" .. file
  local text = fsio.read(path)
  if not text then
    return nil
  end
  text = fsio.lf(text)
  local name = file:sub(1, -4)
  local title, body = title_of(text, name)
  local files, cut = files_beside(root, dir, name, md, folders)
  return {
    id = area .. "/" .. name,
    area = area,
    name = name,
    kind = folder.kind,
    path = path,
    dir = dir,
    title = title,
    date = date_of(folder.kind, name, body),
    files = files,
    files_truncated = cut,
    etag = fsio.etag(text),
  },
    text
end

---Every report and reference work of the vault (or of the areas in `areas`), by area, then newest first, then by name.
---A file that does not follow the form (no day, frontmatter, no heading) is listed all the same.
---@param root string
---@param areas? table<string, boolean>
---@return Tasks.Report[] list
---@return string[] errors  folders that lead out of the vault
function M.all(root, areas)
  local out, errors = {}, {}
  for _, a in ipairs(vault.areas(root)) do
    if areas == nil or areas[a.name] then
      for _, folder in ipairs(M.FOLDERS) do
        local dir = root .. "/" .. a.name .. "/ROADMAP/" .. folder.dir
        local escape = fsio.is_dir(dir) and vault.leaves(root, dir)
        if escape then
          errors[#errors + 1] = escape
        else
          local md, folders = listing(dir)
          for _, file in ipairs(md) do
            local r = from_file(root, a.name, folder, file, md, folders)
            if r then
              out[#out + 1] = r
            end
          end
        end
      end
    end
  end
  table.sort(out, function(x, y)
    if x.area ~= y.area then
      return x.area < y.area
    end
    if (x.date or "") ~= (y.date or "") then
      return (x.date or "") > (y.date or "")
    end
    return x.name < y.name
  end)
  return out, errors
end

---The report or reference work `<area>/<name>`, with its text (LF).
---@param root string
---@param id string
---@return Tasks.Report|nil report
---@return string|nil text_or_err
function M.find(root, id)
  local area, name = tostring(id):match("^([^/]+)/([^/]+)$")
  if not area or not vault.has_area(root, area) then
    return nil, "no such report: " .. fsio.clean(tostring(id))
  end
  -- a name is one file name of the folder: no separator, no way up, no hidden file
  if name:find("[\\:]") or name:match("^%.") or name:find("%.%.") then
    return nil, "no such report: " .. fsio.clean(tostring(id))
  end
  for _, folder in ipairs(M.FOLDERS) do
    local dir = root .. "/" .. area .. "/ROADMAP/" .. folder.dir
    local path = dir .. "/" .. name .. ".md"
    if fsio.is_file(path) and not fsio.is_link(path) and not vault.leaves(root, dir) then
      -- the exact spelling (a case-insensitive disk would find `X.md` for `x`)
      local md, folders = listing(dir)
      if vim.tbl_contains(md, name .. ".md") then
        return from_file(root, area, folder, name .. ".md", md, folders)
      end
    end
  end
  return nil, "no such report: " .. fsio.clean(tostring(id))
end

---A path relative to a folder, resolved without the disk: `..` walks up, `.` stays; `nil` when it climbs above `base`'s
---root or is absolute.
---@param base string  a folder, `/`-separated
---@param rel string
---@return string|nil
local function join(base, rel)
  if rel:match("^/") or rel:match("^%a:") or rel:find("\\", 1, true) then
    return nil
  end
  local parts = {}
  for seg in base:gmatch("[^/]+") do
    parts[#parts + 1] = seg
  end
  local lead = base:match("^/") and "/" or ""
  for seg in rel:gmatch("[^/]+") do
    if seg == ".." then
      if #parts == 0 then
        return nil
      end
      parts[#parts] = nil
    elseif seg ~= "." then
      parts[#parts + 1] = seg
    end
  end
  return lead .. table.concat(parts, "/")
end

---Percent escapes of a link address (`%20`), as Markdown writes a blank in a path.
---@param s string
---@return string
local function unescape(s)
  return (s:gsub("%%(%x%x)", function(h)
    return string.char(tonumber(h, 16))
  end))
end

---The references of a report that lead somewhere, each once, in the order they first appear.
---@param root string
---@param report Tasks.Report
---@param text string
---@return table[] refs
---@return boolean truncated
function M.refs(root, report, text)
  local out, seen, cut = {}, {}, false
  local finished = scan.finished_lookup({ root = root })
  local areas, reports_by_id = {}, nil
  local function is_area(name)
    if areas[name] == nil then
      areas[name] = vault.valid_area(name) and vault.has_area(root, name) or false
    end
    return areas[name]
  end
  local function add(ref)
    if seen[ref.raw] then
      return
    end
    seen[ref.raw] = true
    if #out >= M.MAX_REFS then
      cut = true
      return
    end
    out[#out + 1] = ref
  end
  -- a document of the vault, by its path: a report or reference work, or a file
  local function by_path(raw, abs)
    if not abs or not fsio.is_inside(fsio.norm(root), fsio.norm(abs)) then
      return
    end
    if not fsio.is_file(abs) or vault.leaves(root, fsio.dirname(abs)) or fsio.is_link(abs) then
      return
    end
    local rel = fsio.norm(abs):sub(#fsio.norm(root) + 2)
    local area, folder, name = rel:match("^([^/]+)/ROADMAP/([^/]+)/([^/]+)%.md$")
    if area and (folder == "reports" or folder == "nachschlagewerke") then
      add({ raw = raw, kind = "report", target = area .. "/" .. name })
      return
    end
    add({ raw = raw, kind = "file", target = rel })
  end

  -- relative link addresses: `[text](../x.md)`, `![](x.png)`, `<…>` around them; a web address and `#…` are not ours
  for addr in text:gmatch("%]%(%s*<?([^%)%s>]+)>?[^%)]*%)") do
    if not addr:match("^%a[%w+.-]*:") and not addr:match("^#") and not addr:match("^//") then
      local path = unescape((addr:gsub("[#?].*$", "")))
      if path ~= "" then
        by_path(addr, join(fsio.norm(report.dir), path))
      end
    end
  end

  -- ids: `<area>/<slug>` of a task (open or finished) or of a report (`ALL/2026-11-27_topic`)
  for area, name in text:gmatch("([%w][%w%._%-]*)/([%w][%w_%-]*)") do
    if is_area(area) then
      local id = area .. "/" .. name
      if not seen[id] then
        if vault.valid_slug(name) and vault.resolve_task(root, area, name) then
          add({ raw = id, kind = "task", target = id })
        elseif vault.valid_slug(name) and finished(id) then
          add({ raw = id, kind = "task", target = id, done = true })
        else
          if reports_by_id == nil then
            reports_by_id = {}
          end
          if reports_by_id[id] == nil then
            reports_by_id[id] = M.find(root, id) ~= nil
          end
          if reports_by_id[id] then
            add({ raw = id, kind = "report", target = id })
          end
        end
      end
    end
  end

  -- commits: `repo@sha`, seven to forty hex digits, not followed by more of a word or a dot (a mail address is none)
  for at, repo, sha, after in text:gmatch("()([%w][%w%._%-]*)@(%x+)()") do
    local next_char = text:sub(after, after)
    local prev_char = at > 1 and text:sub(at - 1, at - 1) or ""
    if
      #sha >= 7
      and #sha <= 40
      and not next_char:match("[%w%.@]")
      and not prev_char:match("[%w%.%-_@]")
      and not repo:match("%.$")
    then
      add({ raw = repo .. "@" .. sha, kind = "commit", repo = repo, sha = sha })
    end
  end
  return out, cut
end

return M
