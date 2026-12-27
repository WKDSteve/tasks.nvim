---@module 'tasks_nvim.reports'
-- @scans-data: lists the report folders of the vault and the rulesets of the rules-vault
---Reports and reference works of the vault: `<area>/ROADMAP/reports/<YYYY-MM-DD>_<topic>.md` (a report of an occasion)
---and `<area>/ROADMAP/nachschlagewerke/<topic>.md` (a reference kept up to date). `all` lists them, `read` gives the text
---of one with a table of the references in it that lead somewhere: a task (open or finished), another report, a file
---of the vault, a commit (`repo@sha`, not looked up; with its address when `commit-links.json` names the repository), a rule of the rules-vault (`ABC-12`, found once).
---The table maps the raw string as it stands in the
---text to its target; it holds no offsets, a front end finds the raw strings in the Markdown it parses itself. What does
---not exist (a typo, a file that is gone, a path that leaves the vault) is not in the table and stays text.
local fm = require("lib.nvim.markdown.frontmatter")
local fsio = require("tasks_nvim.fsio")
local scan = require("tasks_nvim.scan")
local sync_guard = require("tasks_nvim.sync_guard")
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
---@field tags string[]    `tags:` of its frontmatter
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

---Whether a file is the `README.md` of its folder (any case): it describes the folder and is no document of it.
---@param name string  the file name
---@return boolean
local function is_readme(name)
  return name:lower() == "readme.md"
end

---The Markdown files (no `README.md`) and the folders directly in a folder, each sorted (a link is neither).
---@param dir string
---@return string[] markdown
---@return string[] folders
local function listing(dir)
  local md, folders = {}, {}
  if not fsio.is_dir(dir) or fsio.is_link(dir) then
    return md, folders
  end
  for name, kind in fsio.dir(dir) do
    if
      kind == "file"
      and name:match("%.md$")
      and not is_readme(name)
      and not sync_guard.copy_at(dir .. "/" .. name)
    then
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
      for rel, kind in fsio.dir(own, { depth = 4 }) do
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
  local tags = {}
  local parsed = fm.parse(text)
  local raw = parsed and parsed.meta and parsed.meta.tags
  for _, t in ipairs(type(raw) == "table" and raw or { raw }) do
    if type(t) == "string" and fsio.trim(t) ~= "" then
      tags[#tags + 1] = fsio.clean(fsio.trim(t))
    end
  end
  local files, cut = files_beside(root, dir, name, md, folders)
  return {
    id = M.id_of(area, folder.kind, name),
    area = area,
    name = name,
    kind = folder.kind,
    path = path,
    dir = dir,
    title = title,
    tags = tags,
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
    if x.name ~= y.name then
      return x.name < y.name
    end
    return x.id < y.id
  end)
  return out, errors
end

---The part between the area and the name in the id of a reference work: a report and a reference work of one name are
---two documents.
M.REFERENCE_PREFIX = "ref/"

---The id of a document: `<area>/<name>` for a report, `<area>/ref/<name>` for a reference work (no file name holds a
---`/`, so the two never meet; the id has only signs a query of a hub takes as plain text).
---@param area string
---@param kind string
---@param name string
---@return string
function M.id_of(area, kind, name)
  return area .. "/" .. (kind == "reference" and M.REFERENCE_PREFIX or "") .. name
end

---The report `<area>/<name>` or reference work `<area>/ref/<name>`, with its text (LF).
---@param root string
---@param id string
---@return Tasks.Report|nil report
---@return string|nil text_or_err
function M.find(root, id)
  local area, name = tostring(id):match("^([^/]+)/(.+)$")
  if not area or not vault.has_area(root, area) then
    return nil, "no such report: " .. fsio.clean(tostring(id))
  end
  local wanted = "report"
  if name:sub(1, #M.REFERENCE_PREFIX) == M.REFERENCE_PREFIX then
    wanted, name = "reference", name:sub(#M.REFERENCE_PREFIX + 1)
  end
  if name:find("/", 1, true) then
    return nil, "no such report: " .. fsio.clean(tostring(id))
  end
  -- a name is one file name of the folder: no separator, no way up, no hidden file
  if name == "" or name:find("[\\:]") or name:match("^%.") or name:find("%.%.") then
    return nil, "no such report: " .. fsio.clean(tostring(id))
  end
  for _, folder in ipairs(M.FOLDERS) do
    local dir = root .. "/" .. area .. "/ROADMAP/" .. folder.dir
    local path = dir .. "/" .. name .. ".md"
    if
      folder.kind == wanted
      and fsio.is_file(path)
      and not fsio.is_link(path)
      and not vault.leaves(root, dir)
    then
      -- the exact spelling (a case-insensitive disk would find `X.md` for `x`)
      local md, folders = listing(dir)
      if vim.tbl_contains(md, name .. ".md") then
        return from_file(root, area, folder, name .. ".md", md, folders)
      end
    end
  end
  return nil, "no such report: " .. fsio.clean(tostring(id))
end

-- ── rules ──
-- A report names rules by their id (`ABC-12`). The rules live in a rules-vault beside the tasks vault, one file each:
-- `<rules-vault>/rulesets/<ruleset>/_rules/<FAMILY>/<ID>.md`. Which rules-vault: `setup({ reports = { rules_vault } })`,
-- else `$RULES_VAULT`; with neither (the web variant, a machine without one) a rule id is plain text, never an error.
-- An id that two rulesets both have leads nowhere: the reader would not know which one is meant.

---The form of a rule id: a family of capital letters, a dash, a number.
M.RULE_ID = "^(%u+)%-(%d+)$"
---At most this many different rule ids of one report are looked up (each look is a few file stats).
M.MAX_RULE_LOOKS = 500

---The rules-vault the setting or `$RULES_VAULT` names, when it is a folder with `rulesets/`.
---@return string|nil
function M.rules_root()
  local cfg = require("tasks_nvim.config").get()
  local dir = cfg.reports and cfg.reports.rules_vault or nil
  if dir == nil or dir == "" then
    dir = vim.env.RULES_VAULT
  end
  if type(dir) ~= "string" or dir == "" then
    return nil
  end
  dir = fsio.norm(dir)
  if not fsio.is_dir(dir .. "/rulesets") then
    return nil
  end
  return dir
end

---The rulesets of a rules-vault: the folders of `rulesets/` (no link, nothing hidden), sorted.
---@param rules string
---@return string[]
local function rulesets(rules)
  local _, sets = listing(rules .. "/rulesets")
  return sets
end

---Where the rule `id` is: its file and its ruleset; `nil` when the id has not the form, no ruleset has it, or two do.
---@param rules string  the rules-vault (`rules_root`)
---@param id string
---@param sets? string[]  the rulesets, when the caller has them already
---@return { file: string, ruleset: string, family: string }|nil
function M.locate_rule(rules, id, sets)
  local family = type(id) == "string" and id:match(M.RULE_ID)
  if not family or #id > 100 then
    return nil
  end
  local found
  for _, set in ipairs(sets or rulesets(rules)) do
    local dir = rules .. "/rulesets/" .. set .. "/_rules/" .. family
    local path = dir .. "/" .. id .. ".md"
    -- the exact spelling (a case-insensitive disk would find `abc-12.md` for `ABC-12`), no link
    if
      fsio.is_file(path)
      and not fsio.is_link(path)
      and vim.tbl_contains((listing(dir)), id .. ".md")
    then
      if found then
        return nil
      end
      found = { file = path, ruleset = set, family = family }
    end
  end
  return found
end

---The heading of a rule says its id and then its title (`` #### `ABC-12` — Title ``): the title alone.
---@param heading string
---@param id string
---@return string
local function rule_title(heading, id)
  local h = heading
  for _, lead in ipairs({ "`" .. id .. "`", id }) do
    if h:sub(1, #lead) == lead then
      h = h:sub(#lead + 1)
      break
    end
  end
  -- what stands between the id and the title: blanks and a dash (an em dash, an en dash or a hyphen) or a colon
  h = h:gsub("^%s*", "")
  for _, sep in ipairs({ "\226\128\148", "\226\128\147", "-", ":" }) do
    if h:sub(1, #sep) == sep then
      h = h:sub(#sep + 1)
      break
    end
  end
  h = fsio.trim(h)
  return h ~= "" and h or heading
end

---@class Tasks.Rule
---@field id string
---@field ruleset string
---@field family string
---@field title string
---@field severity? string
---@field text string   the Markdown below the frontmatter (LF)
---@field etag string   the version of the file

---The rule `id` of the rules-vault `rules`: its title (from its first heading, without the id), its severity
---(frontmatter) and its text.
---@param rules string
---@param id string
---@return Tasks.Rule|nil rule
---@return string|nil err
function M.rule(rules, id)
  local at = M.locate_rule(rules, id)
  if not at then
    return nil, "no such rule: " .. fsio.clean(tostring(id))
  end
  local text = fsio.read(at.file)
  if not text then
    return nil, "no such rule: " .. fsio.clean(tostring(id))
  end
  text = fsio.lf(text)
  local parsed = fm.parse(text)
  local body, severity = text, nil
  if parsed and parsed.has_block then
    body = parsed.body or ""
    local s = parsed.meta and parsed.meta.severity
    if type(s) == "string" and fsio.trim(s) ~= "" then
      severity = fsio.trim(fsio.clean(s))
    end
  end
  local title = id
  for line in (body .. "\n"):gmatch("([^\n]*)\n") do
    local h = line:match("^#+%s+(.-)%s*$")
    if h and h ~= "" then
      title = rule_title(fsio.clean(h), id)
      break
    end
  end
  return {
    id = id,
    ruleset = at.ruleset,
    family = at.family,
    title = title,
    severity = severity,
    text = body,
    etag = fsio.etag(text),
  },
    nil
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

---The matches of `()([%w][%w%._%-]*)` .. `sep` .. `(tail)()` in `text`, the ones `gmatch` gives, in linear time: a
---word starts at the first letter or digit of a run of `[%w._-]`, and the run is read once. `gmatch` would start again
---at every letter of a run that no `sep` follows and read the rest of it each time: the square of its length (a long
---hash or a data URI in a report held the engine for minutes).
---@param text string
---@param sep string  one character
---@param tail string  the pattern after `sep`
---@return function iterator  each match: its position, the word, the tail, the position after the tail
local function word_then(text, sep, tail)
  local pos = 1
  local after_sep = "^" .. tail
  return function()
    while true do
      local s, e = text:find("[%w%._%-]+", pos)
      if not s then
        return nil
      end
      pos = e + 1
      if text:sub(e + 1, e + 1) == sep then
        local first = text:sub(s, e):find("%w")
        local t = first and text:match(after_sep, e + 2)
        if t then
          local at = s + first - 1
          pos = e + 2 + #t
          return at, text:sub(at, e), t, pos
        end
      end
    end
  end
end

---The path `rel` below the folder `base` in the spelling of the disk. A disk that ignores case (Windows) finds
---`TOOLS/TOOL.md` for `TOOLS/tool.md`: the target of a link would then be a second name for one file, and an id made of
---it one `find` (exact spelling) refuses. Each part takes the one entry of its folder that equals it ignoring case; it
---stays as written when there is none or more than one.
---@param base string
---@param rel string
---@param cache table<string, { set: table<string, boolean>, list: string[] }>  the entries of each folder, read once
---@return string
local function spelled(base, rel, cache)
  local uv = vim.uv or vim.loop
  local parts = {}
  for seg in rel:gmatch("[^/]+") do
    local entries = cache[base]
    if entries == nil then
      entries = { set = {}, list = {} }
      local handle = uv.fs_scandir(base)
      while handle do
        local name = uv.fs_scandir_next(handle)
        if not name then
          break
        end
        entries.set[name] = true
        entries.list[#entries.list + 1] = name
      end
      cache[base] = entries
    end
    local pick = seg
    if not entries.set[seg] then
      local low, found, n = seg:lower(), seg, 0
      for _, name in ipairs(entries.list) do
        if name:lower() == low then
          found, n = name, n + 1
        end
      end
      if n == 1 then
        pick = found
      end
    end
    parts[#parts + 1] = pick
    base = base .. "/" .. pick
  end
  return table.concat(parts, "/")
end

---The link destinations of a Markdown text, in order: `[text](<with blank>)`, or a run without blanks in which
---parentheses are balanced or escaped (`x_(1).md`, `y\(2\).md`) and that a `)` closes, its escapes resolved. Each
---destination is read once, and a `](` inside one starts no other (the text is read in linear time: the closing `)` is
---looked for once and then known up to where it stands, and an unclosed `<` ends where its line does).
---@param text string
---@return string[]
local function destinations(text)
  local out, pos = {}, 1
  -- the first `)` at or after `close_from`; `false` when there is none
  local close_at, close_from = nil, 0
  local function closes(j)
    if close_at == nil or (close_at and close_at < j) or (close_at == false and j < close_from) then
      close_at, close_from = text:find(")", j, true) or false, j
    end
    return close_at ~= false
  end
  while true do
    local s = text:find("](", pos, true)
    if not s then
      return out
    end
    local i = select(2, text:find("^%s*", s + 2)) + 1
    if text:sub(i, i) == "<" then
      local stop = text:find("[>\n]", i + 1) or #text + 1
      if text:sub(stop, stop) == ">" and stop > i + 1 then
        out[#out + 1] = text:sub(i + 1, stop - 1)
      end
      pos = stop
    else
      local buf, depth, j = {}, 0, i
      while true do
        local c = text:sub(j, j)
        if c == "" or c:match("[%s%c<>]") then
          break
        elseif c == "\\" and text:sub(j + 1, j + 1):match("%p") then
          buf[#buf + 1] = text:sub(j + 1, j + 1)
          j = j + 2
        elseif c == ")" and depth == 0 then
          break
        else
          depth = depth + (c == "(" and 1 or c == ")" and -1 or 0)
          buf[#buf + 1] = c
          j = j + 1
        end
      end
      pos = j
      if #buf > 0 and depth == 0 and closes(j) then
        out[#out + 1] = table.concat(buf)
      end
    end
  end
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
---@param look? Tasks.ReportLook  only what may lead to one document (`M.naming`): no commit, no rule
---@return table[] refs
---@return boolean truncated
function M.refs(root, report, text, look)
  local out, seen, cut = {}, {}, false
  local finished = look and look.finished or scan.finished_lookup({ root = root })
  local areas = {}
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
  -- a document of the vault, by its path: a report or reference work, a task (open or finished), or a file; the path
  -- in the spelling of the disk (`spelled`), and only a folder that is an area holds documents with an id
  local nroot, dirs = fsio.norm(root), {}
  local function by_path(raw, abs)
    if not abs or not fsio.is_inside(nroot, fsio.norm(abs)) then
      return
    end
    if look and fsio.norm(abs):match("[^/]*$"):lower() ~= look.file then
      return
    end
    if not fsio.is_file(abs) or vault.leaves(root, fsio.dirname(abs)) or fsio.is_link(abs) then
      return
    end
    local rel = spelled(nroot, fsio.norm(abs):sub(#nroot + 2), dirs)
    -- nothing hidden of the vault (`.git/config`, `.claude/`): a dot at the start of any part of the path
    if ("/" .. rel):find("/%.") then
      return
    end
    local area, rest = rel:match("^([^/]+)/(.+)$")
    if area and is_area(area) then
      local folder, name = rest:match("^ROADMAP/([^/]+)/([^/]+)%.md$")
      if (folder == "reports" or folder == "nachschlagewerke") and not is_readme(name .. ".md") then
        local kind = folder == "reports" and "report" or "reference"
        add({ raw = raw, kind = "report", target = M.id_of(area, kind, name) })
        return
      end
      -- an open task: `ROADMAP/tasks/<slug>.md` or `ROADMAP/tasks/<slug>/<slug>.md`, the file the task is read from
      local slug = folder == "tasks" and name or nil
      local outer, inner = rest:match("^ROADMAP/tasks/([^/]+)/([^/]+)%.md$")
      if outer and outer == inner then
        slug = outer
      end
      if slug and vault.valid_slug(slug) then
        local path = vault.resolve_task(root, area, slug)
        if path and fsio.norm(path):sub(#nroot + 2) == rel then
          add({ raw = raw, kind = "task", target = area .. "/" .. slug })
          return
        end
      end
      -- a finished task: `Backlog/TASKS/<day>_<slug>.md` (or `FEATURES`)
      local done = rest:match("^Backlog/TASKS/%d%d%d%d%-%d%d%-%d%d_([^/]+)%.md$")
        or rest:match("^Backlog/FEATURES/%d%d%d%d%-%d%d%-%d%d_([^/]+)%.md$")
      if done and vault.valid_slug(done) and finished(area .. "/" .. done) then
        add({ raw = raw, kind = "task", target = area .. "/" .. done, done = true })
        return
      end
    end
    add({ raw = raw, kind = "file", target = rel })
  end

  -- relative link addresses: `[text](../x.md)`, `![](x.png)`, `<a b.md>` (a blank only inside angle brackets); a web
  -- address and `#…` are not ours. `raw` is the address as a person reads it, percent escapes decoded (`with%20blank`
  -- and `<with blank>` are one `with blank`): what a Markdown reader asks for (markdown-it's `normalizeLinkText`)
  local function link(addr)
    if not addr:match("^%a[%w+.-]*:") and not addr:match("^#") and not addr:match("^//") then
      local path = unescape((addr:gsub("[#?].*$", "")))
      if path ~= "" then
        by_path(unescape(addr), join(fsio.norm(report.dir), path))
      end
    end
  end
  for _, addr in ipairs(destinations(text)) do
    link(addr)
  end

  -- ids: `<area>/<slug>` of a task (open or finished) or of a report (`ALL/2026-11-27_topic`, `ALL/2026-11-27_v1.2`);
  -- every id is looked up once, found or not (a typo a thousand times is one look)
  local looked = {}
  local function id_ref(area, name)
    local id = area .. "/" .. name
    if looked[id] == nil then
      local ref = false ---@type table|false
      if vault.valid_slug(name) and vault.resolve_task(root, area, name) then
        ref = { raw = id, kind = "task", target = id }
      elseif vault.valid_slug(name) and finished(id) then
        ref = { raw = id, kind = "task", target = id, done = true }
      elseif M.find(root, id) ~= nil then
        ref = { raw = id, kind = "report", target = id }
      end
      looked[id] = ref
    end
    return looked[id]
  end
  -- the name with its dots (a report `v1.2`) but not the one that ends a sentence; else the part before the first dot
  -- (`lib.nvim/alpha.md` names the task `alpha`)
  local function named(area, prefix, word)
    if look and (area .. "/" .. prefix .. word):sub(1, #look.id) ~= look.id then
      return nil
    end
    local name = word:gsub("%.+$", "")
    local ref = id_ref(area, prefix .. name)
    local short = name:match("^([^%.]+)%.")
    if not ref and short then
      ref = id_ref(area, prefix .. short)
    end
    return ref
  end
  local ref_word = M.REFERENCE_PREFIX:sub(1, -2)
  for _, area, word, after in word_then(text, "/", "[%w][%w_%.%-]*") do
    if is_area(area) then
      -- `<area>/ref/<name>` is a reference work or nothing, never the report or task `ref` (the name is read once more
      -- by the scan, as the start of a run: twice, not the square)
      local rest = word == ref_word and text:match("^/([%w][%w_%.%-]*)", after)
      local ref
      if rest then
        ref = named(area, M.REFERENCE_PREFIX, rest)
      else
        ref = named(area, "", word)
      end
      if ref then
        add(ref)
      end
    end
  end

  if look then
    return out, cut
  end

  -- commits: `repo@sha`, seven to forty hex digits, with the address of the commit when the vault names its repository
  -- on GitHub (`commit-links.json`, read once per report)
  local links
  local function commit_url(repo, sha)
    links = links or require("tasks_nvim.commit_links").load(root)
    return require("tasks_nvim.commit_links").url(links, repo, sha)
  end
  -- commits: `repo@sha`, seven to forty hex digits, not followed by more of a word (a dot that ends a sentence is
  -- fine, `x@deadbeef.com` is a mail address)
  for at, repo, sha, after in word_then(text, "@", "%x+") do
    local next_char = text:sub(after, after)
    local after_dot = text:sub(after + 1, after + 1)
    local prev_char = at > 1 and text:sub(at - 1, at - 1) or ""
    if
      #sha >= 7
      and #sha <= 40
      and not next_char:match("[%w@]")
      and not (next_char == "." and after_dot:match("[%w]"))
      and not prev_char:match("[%w%.%-_@]")
      and not repo:match("%.$")
    then
      add({
        raw = repo .. "@" .. sha,
        kind = "commit",
        repo = repo,
        sha = sha,
        url = commit_url(repo, sha),
      })
    end
  end

  -- rules: `ABC-12`, a whole word (not the end of `x-ABC-12` nor the start of `ABC-12-3`), found in the rules-vault
  -- (`rules_root`); without one, or for an id two rulesets have, nothing. An underscore beside it is Markdown emphasis
  -- (`_ABC-12_`, `__ABC-12__`) unless a letter or digit stands beyond it (`snake_ABC-12`). A match starts only where a
  -- run of capitals starts (`%f[%u]`): one inside a long run would try the whole rest of it again, at every letter.
  local rules = M.rules_root()
  if rules then
    local sets, rule_looked, looks = rulesets(rules), {}, 0
    for at, id, after in text:gmatch("()%f[%u](%u+%-%d+)()") do
      local prev_char = at > 1 and text:sub(at - 1, at - 1) or ""
      local beyond_prev = prev_char
      if prev_char == "_" then
        local k = at - 1
        while k > 1 and text:sub(k - 1, k - 1) == "_" do
          k = k - 1
        end
        beyond_prev = k > 1 and text:sub(k - 1, k - 1) or ""
      end
      local next_char = text:sub(after, after)
      local beyond_next = next_char
      if next_char == "_" then
        local k = after
        while text:sub(k + 1, k + 1) == "_" do
          k = k + 1
        end
        beyond_next = text:sub(k + 1, k + 1)
      end
      local next_two = text:sub(after, after + 1)
      if
        not rule_looked[id]
        and not prev_char:match("[%w%-/@%.]")
        and not (prev_char == "_" and beyond_prev:match("[%w%-/@%.]"))
        and not next_char:match("%w")
        and not (next_char == "_" and beyond_next:match("%w"))
        and not next_two:match("^%-%w")
        and looks < M.MAX_RULE_LOOKS
      then
        rule_looked[id] = true
        looks = looks + 1
        local found = M.locate_rule(rules, id, sets)
        if found then
          add({ raw = id, kind = "rule", target = id, ruleset = found.ruleset })
        end
      end
    end
  end
  return out, cut
end

-- ── who names a document ──

---@class Tasks.ReportLook
---@field id string    the document looked for
---@field file string  its file name in small letters
---@field finished fun(id: string): boolean  one lookup of the finished tasks for all texts

---Whether a text may name `low` (small letters): as it stands, or with the escapes of a link address taken away. It
---only sorts out the texts not worth a look; `M.refs` decides.
---@param text string
---@param low string
---@return boolean
local function may_name(text, low)
  text = text:lower()
  if text:find(low, 1, true) then
    return true
  end
  local plain = text
  if plain:find("\\", 1, true) then
    plain = plain:gsub("\\(%p)", "%1")
  end
  if plain:find("%%%x%x") then
    plain = unescape(plain):lower()
  end
  return plain ~= text and plain:find(low, 1, true) ~= nil
end

---A file this young may change again without a new time: its text is not kept.
local RACY_SECONDS = 2
---The clock (seconds); a seam for specs.
---@type fun(): number
M.clock = os.time
---The texts `naming` read, by path, with the stamp of the file: opening a file costs many times what its stamp does,
---and a page asks for one document after the other. Only the texts of the last call stay.
---@type table<string, { stamp: string, text: string }>
local texts = {}
---How many files `naming` opened, for the specs.
M.counts = { reads = 0 }

---The text (LF) of a file through `texts`; `kept` takes what the next call may use.
---@param path string
---@param kept table<string, { stamp: string, text: string }>
---@return string|nil
local function text_of(path, kept)
  local st = (vim.uv or vim.loop).fs_stat(path)
  if not st then
    return nil
  end
  local stamp = ("%d:%d.%d:%d.%d"):format(
    st.size,
    st.mtime.sec,
    st.mtime.nsec,
    st.ctime.sec,
    st.ctime.nsec
  )
  local had = texts[path]
  if had and had.stamp == stamp then
    kept[path] = had
    return had.text
  end
  local text = fsio.read(path, st)
  M.counts.reads = M.counts.reads + 1
  if not text then
    return nil
  end
  text = fsio.lf(text)
  if M.clock() - math.max(st.mtime.sec, st.ctime.sec) > RACY_SECONDS then
    kept[path] = { stamp = stamp, text = text }
  end
  return text
end

---What a finished task's text may name, by path, with the version (`etag`) of the bytes: a finished task hardly ever
---changes and there are thousands, so the next question reads none of them. Not the text: only what `names` can find in
---it (`candidates`). Only the files of the last question stay, for one vault and its areas.
---@type table<string, { etag: string, text: string }>
local done_seen = {}
---The vault and areas `done_seen` was made for.
local done_for = ""

---How many finished tasks are remembered, and the bytes kept for them (for specs and measurements).
---@return integer files
---@return integer bytes
function M.remembered()
  local files, bytes = 0, 0
  for _, had in pairs(done_seen) do
    files, bytes = files + 1, bytes + #had.text
  end
  return files, bytes
end

---A text cut down to what `M.refs` can turn into a document for one `look`: every `<area>/<name>` (`<area>/ref/<name>`)
---of an area of the vault, and every relative link to a `.md` file. Scanned with the same functions as the full text,
---so both give the same answer. The `/` of a link is written `%2F` (`refs` decodes it): a link must not turn into an
---id that the full text does not hold.
---@param text string
---@param is_area fun(name: string): boolean
---@return string
local function candidates(text, is_area)
  local out, seen = {}, {}
  local function add(s)
    if not seen[s] then
      seen[s] = true
      out[#out + 1] = s
    end
  end
  local ref_word = M.REFERENCE_PREFIX:sub(1, -2)
  for _, area, word, after in word_then(text, "/", "[%w][%w_%.%-]*") do
    if is_area(area) then
      local rest = word == ref_word and text:match("^/([%w][%w_%.%-]*)", after)
      add(area .. "/" .. (rest and (M.REFERENCE_PREFIX .. rest) or word))
    end
  end
  for _, addr in ipairs(destinations(text)) do
    if
      not addr:match("^%a[%w+.-]*:")
      and not addr:match("^#")
      and not addr:match("^//")
      and unescape((addr:gsub("[#?].*$", ""))):lower():find(".md", 1, true)
    then
      add("](<" .. addr:gsub("/", "%%2F") .. ">)")
    end
  end
  return table.concat(out, "\n")
end

---The text to look through for a finished task: the whole file when it is read, its candidates from memory.
---@param t Tasks.Task  # a finished task of `backlog_cache`: its `etag` follows the file, so no stat of its own
---@param kept table<string, { etag: string, text: string }>
---@param is_area fun(name: string): boolean
---@return string|nil
local function finished_text(t, kept, is_area)
  local had = done_seen[t.path]
  if had and had.etag == t.etag then
    kept[t.path] = had
    return had.text
  end
  local text = fsio.read(t.path)
  M.counts.reads = M.counts.reads + 1
  if not text then
    return nil
  end
  text = fsio.lf(text)
  if t.etag then
    kept[t.path] = { etag = t.etag, text = candidates(text, is_area) }
  end
  return text
end

---The documents and the open tasks whose text names the document `target`, by its id or by a link to its file: the other
---direction of `refs`, by the same rules. The document itself is none of them. The finished tasks are only read with
---`with_finished`: they are many times as many files as everything else together.
---@param root string
---@param target Tasks.Report
---@param with_finished? boolean
---@return Tasks.Report[] documents  newest first, then by id (one without a day last)
---@return Tasks.Task[] tasks        by id
---@return string[] errors           folders that could not be read
---@return Tasks.BacklogEntry[] finished  the finished tasks that name it, newest `done` first; empty unless asked for
function M.naming(root, target, with_finished)
  local low = target.name:lower()
  local look =
    { id = target.id, file = low .. ".md", finished = scan.finished_lookup({ root = root }) }
  local function names(dir, text)
    if not may_name(text, low) then
      return false
    end
    for _, ref in ipairs((M.refs(root, { dir = dir }, text, look))) do
      if ref.kind == "report" and ref.target == target.id then
        return true
      end
    end
    return false
  end

  local documents, tasks, errors, kept = {}, {}, {}, {}
  for _, a in ipairs(vault.areas(root)) do
    for _, folder in ipairs(M.FOLDERS) do
      local dir = root .. "/" .. a.name .. "/ROADMAP/" .. folder.dir
      local escape = fsio.is_dir(dir) and vault.leaves(root, dir)
      if escape then
        errors[#errors + 1] = escape
      else
        for _, file in ipairs((listing(dir))) do
          local text = text_of(dir .. "/" .. file, kept)
          if
            text
            and M.id_of(a.name, folder.kind, file:sub(1, -4)) ~= target.id
            and names(dir, text)
          then
            documents[#documents + 1] = from_file(root, a.name, folder, file, {}, {})
          end
        end
      end
    end
  end
  table.sort(documents, function(x, y)
    if (x.date or "") ~= (y.date or "") then
      return (x.date or "") > (y.date or "")
    end
    return x.id < y.id
  end)

  local open, _, failed = scan.open_tasks({ root = root })
  for _, e in ipairs(failed or {}) do
    errors[#errors + 1] = e
  end
  for _, t in ipairs(open or {}) do
    local text = text_of(t.path, kept)
    if text and names(fsio.dirname(t.path), text) then
      tasks[#tasks + 1] = t
    end
  end
  texts = kept
  table.sort(tasks, function(x, y)
    return x.id < y.id
  end)

  local finished = {}
  if with_finished then
    local backlog_cache = require("tasks_nvim.backlog_cache")
    local finished_kind = require("tasks_nvim.projects").finished_kind
    local areas, list = {}, vault.areas(root)
    for _, a in ipairs(list) do
      areas[a.name] = true
    end
    local names_of = vim.tbl_keys(areas)
    table.sort(names_of)
    local key = root .. "\0" .. table.concat(names_of, "\0")
    if key ~= done_for then
      done_seen, done_for = {}, key
    end
    local function is_area(name)
      return areas[name] == true
    end
    local remember = {}
    for _, a in ipairs(list) do
      local entries, problems = backlog_cache.entries(root, a.name)
      if type(problems) ~= "table" then
        problems = { problems }
      end
      vim.list_extend(errors, problems)
      for _, entry in ipairs(entries or {}) do
        local t = entry.task
        if finished_kind(t) == "task" then
          local text = finished_text(t, remember, is_area)
          if text and names(fsio.dirname(t.path), text) then
            finished[#finished + 1] = entry
          end
        end
      end
    end
    done_seen = remember -- a file that is gone is forgotten
    table.sort(finished, function(x, y)
      if (x.done or "") ~= (y.done or "") then
        return (x.done or "") > (y.done or "")
      end
      return x.task.id < y.task.id
    end)
  end
  return documents, tasks, errors, finished
end

return M
