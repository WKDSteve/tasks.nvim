---@module 'tasks_nvim.learn_export'
-- @scans-data: the folders it lists are task vaults, never the files of this plugin
---@brief Take the private learning out of a vault: study time and learning paths with their files into a vault of its own.
---@description
--- `plan` reads the vault and answers what an export would hold, `write` puts it into an empty folder. Nothing in the
--- vault is changed. The export holds
---
---  - the study time (`<area>/STUDY/<day>.md`), without `source`, `key` and `sum` (the marks of an importer);
---  - the learning paths, open and finished, with the files of their folder. A point that was promoted to a task gets the
---    tree of that task back, and its XP when it has none of its own; the task itself stays behind;
---  - the competences (`<area>/ROADMAP/competences/`), all of them, or with `paths` those the paths name;
---  - the series of the learning figures of these paths, and the time types the study time uses.
---
--- What leads out of the export goes, and `notes` names it: a link to a file that is not part of it becomes its label,
--- `project`, `target`, `requires`, `includes` and `competence` lose an id that is not part of it, an entry of the study time its `path=`.
---
--- Cases never go along. A case is `sap-<digits>` and `cs-<digits>`, `CS<digits>` and `INC<digits>`, and a bare number of 6
--- to 10 digits that is no date, no public SAP note and no part of a web address or a picture. Each becomes `(removed)`; a path, an
--- area or a file that carries one in its name, and a text file that holds one, stay behind. `remove` takes more words
--- (a customer, the prefix of a ticket: `SWAT` also removes `SWAT-5797`). What only looks like a ticket (`AZ-900`,
--- `SWAT-5797`) stays and is counted in `mentions`: no rule tells a certificate from a ticket.
---
--- Not its job: knowing a customer by name, or reading a picture. Whoever passes the export on reads it before.

local fm = require("lib.nvim.markdown.frontmatter")
local fsio = require("tasks_nvim.fsio")
local learn_history = require("tasks_nvim.learn_history")
local lernbaum = require("tasks_nvim.lernbaum")
local mdlinks = require("tasks_nvim.mdlinks")
local model = require("tasks_nvim.model")
local te = require("tasks_nvim.time_entries")
local vault = require("tasks_nvim.vault")

local M = {}

---What stands where a case was.
M.REMOVED = "(removed)"

---A larger text file is not read for cases: it stays behind.
M.MAX_TEXT = 4 * 1024 * 1024

---How deep the folder of a path is read.
local DEPTH = 12

---@class Tasks.LearnExportNote
---@field file string    # Below the vault.
---@field kind "case"|"link"|"task"|"reference"|"file"|"unreadable"
---@field what string
---@field count integer

---@class Tasks.LearnExportFile
---@field rel string     # Below the vault, and below the export.
---@field text? string   # What to write; else the file is copied.

---@class Tasks.LearnExportPlan
---@field root string
---@field files Tasks.LearnExportFile[]
---@field paths string[]       # The ids of the learning paths.
---@field competences integer
---@field days integer         # Days of study time.
---@field rows table[]         # The rows of the learning figures.
---@field notes Tasks.LearnExportNote[]
---@field mentions table<string, integer>  # Prefix of a word like a ticket (`SWAT`): how often it stays.
---@field unread string[]      # Files that are no text (pictures): nobody looked into them.
---@field lang? string

---@class Tasks.LearnExportOpts
---@field areas? string[]
---@field paths? string[]
---@field remove? string[]
---@field today? string

-- ── cases ───────────────────────────────────────────────────────────────────

---The spans of the web addresses of a text.
---@param s string
---@return integer[][]
local function url_spans(s)
  local out, at = {}, 1
  while true do
    local from, to = s:find("https?://[^%s)>|\"'`%]]+", at)
    if not from then
      return out
    end
    out[#out + 1] = { from, to }
    at = to + 1
  end
end

---Whether the 8 digits are a day (`20261224`).
---@param d string
---@return boolean
local function is_day(d)
  return #d == 8 and model.is_date(d:sub(1, 4) .. "-" .. d:sub(5, 6) .. "-" .. d:sub(7, 8))
end

---Whether the number at `from` is a public SAP note: `SAP-Hinweis 1234567`, also further ones of a list.
---@param s string
---@param from integer
---@return boolean
local function is_sap_note(s, from)
  local before = s:sub(math.max(1, from - 80), from - 1):lower():match("[^\n]*$")
  before = before:gsub(" und ", " , "):gsub(" and ", " , "):gsub("[%d%s,/;&#:]+$", "")
  return before:match("%f[%w]notes?$") ~= nil or before:match("hinweise?n?$") ~= nil
end

---`s` without its cases and without the words of `words`, and what was taken out.
---@param s string
---@param words? string[]
---@param drawn? boolean  # The text of a picture or a style sheet: a bare number there is a colour or a place, no case.
---@return string clean
---@return string[] found
function M.clean(s, words, drawn)
  local spans = {} ---@type integer[][]
  local low = s:lower()
  local function add(from, to)
    spans[#spans + 1] = { from, to }
  end
  local function each(pattern)
    local at = 1
    while true do
      local from, to = low:find(pattern, at)
      if not from then
        return
      end
      add(from, to)
      at = to + 1
    end
  end
  each("%f[%w]sap%-%d+")
  each("%f[%w]cs%-%d+")
  each("%f[%w]cs%d%d%d%d%d%d+")
  each("%f[%w]inc%d%d%d%d%d%d+")
  for _, w in ipairs(words or {}) do
    local needle, at = w:lower(), 1
    while needle ~= "" do
      local from, to = low:find(needle, at, true)
      if not from then
        break
      end
      -- a word, not a part of one (`TOSCA` is no part of `toscana`); a letter beyond ASCII is a part of a word too
      local prev, nxt = low:sub(from - 1, from - 1), low:sub(to + 1, to + 1)
      if from == 1 then
        prev = ""
      end
      if not prev:match("[%w\128-\255]") and not nxt:match("[%w\128-\255]") then
        local _, digits = low:find("^%-%d+", to + 1)
        add(from, digits or to)
      end
      at = to + 1
    end
  end
  local urls = url_spans(s)
  local at, u = 1, 1
  while not drawn do
    local from, to = s:find("%d+", at)
    if not from then
      break
    end
    local d = s:sub(from, to)
    while urls[u] and urls[u][2] < from do
      u = u + 1
    end
    local in_url = urls[u] ~= nil and from >= urls[u][1]
    local prev, nxt = from > 1 and s:sub(from - 1, from - 1) or "", s:sub(to + 1, to + 2)
    if
      #d >= 6
      and #d <= 10
      and not in_url
      and not prev:match("[%w_./=%-]")
      and not nxt:match("^[%w_]")
      and not nxt:match("^[.,]%d")
      and not is_day(d)
      and not is_sap_note(s, from)
    then
      add(from, to)
    end
    at = to + 1
  end
  if #spans == 0 then
    return s, {}
  end
  table.sort(spans, function(a, b)
    if a[1] ~= b[1] then
      return a[1] < b[1]
    end
    return a[2] > b[2]
  end)
  local out, found, pos = {}, {}, 1
  for _, span in ipairs(spans) do
    if span[1] >= pos then
      out[#out + 1] = s:sub(pos, span[1] - 1)
      out[#out + 1] = M.REMOVED
      found[#found + 1] = s:sub(span[1], span[2])
      pos = span[2] + 1
    end
  end
  out[#out + 1] = s:sub(pos)
  return table.concat(out), found
end

-- ── one text ────────────────────────────────────────────────────────────────

---@class Tasks.LearnExportCtx
---@field root string
---@field words string[]
---@field kept table<string, boolean>    # Files of the export, by their path (`key_of`).
---@field ids table<string, boolean>     # Learning paths of the export.
---@field note fun(file: string, kind: string, what: string)
---@field mention fun(text: string)

---@param path string
---@return string
local function key_of(path)
  path = fsio.norm(path)
  return require("lib.nvim.cross.platform.is_windows")() and path:lower() or path
end

---@param ctx Tasks.LearnExportCtx
---@param rel string
---@param s string
---@return string
local function without_cases(ctx, rel, s)
  local clean, found = M.clean(s, ctx.words)
  for _, what in ipairs(found) do
    ctx.note(rel, "case", what)
  end
  return clean
end

---Whether a link target may stay: a heading, a web address or a mail without a case, or a file of the export.
---@param ctx Tasks.LearnExportCtx
---@param dir string|nil  # The folder of the text; nil: no file beside it can be meant.
---@param target string
---@return boolean
local function target_stays(ctx, dir, target)
  if #select(2, M.clean(target, ctx.words)) > 0 then
    return false
  end
  if target:match("^#") or target:match("^https?://") or target:match("^mailto:") then
    return true
  end
  if not dir or not mdlinks.is_relative(target) then
    return false
  end
  local path = mdlinks.resolve(dir, target)
  return path ~= nil and ctx.kept[key_of(path)] == true
end

---A text without the links and wikilinks that lead out of the export: the label stays. Code is left as it is.
---@param ctx Tasks.LearnExportCtx
---@param rel string
---@param dir string|nil
---@param text string
---@return string
local function without_links(ctx, rel, dir, text)
  local lines = vim.split(text, "\n", { plain = true })
  local fence ---@type string|nil
  for i, line in ipairs(lines) do
    local run = line:match("^[%s>]*(```+)") or line:match("^[%s>]*(~~~+)")
    if fence then
      if run and run:sub(1, 1) == fence:sub(1, 1) and #run >= #fence then
        fence = nil
      end
    elseif run then
      fence = run
    else
      -- an image can be the label of a link: one round per level
      for _ = 1, 3 do
        local spans, changed = mdlinks.inline(line), false
        for s = #spans, 1, -1 do
          local l = spans[s]
          if not target_stays(ctx, dir, l.target) then
            ctx.note(rel, "link", l.target)
            line = line:sub(1, l.from - 1) .. l.label .. line:sub(l.to + 1)
            changed = true
          end
        end
        if not changed then
          break
        end
      end
      local head, target = line:match("^(%s*%[[^%]]+%]:%s*)<?([^%s>]+)")
      if head and not target_stays(ctx, dir, target) then
        ctx.note(rel, "link", target)
        line = ""
      end
      line = line:gsub("()!?%[%[([^%[%]]+)%]%]", function(from, inner)
        -- `[[ -f x ]]` in a code span is a test of the shell
        if select(2, line:sub(1, from - 1):gsub("`", "")) % 2 == 1 then
          return nil
        end
        ctx.note(rel, "link", "[[" .. inner .. "]]")
        return inner:match("|(.+)$") or inner
      end)
      lines[i] = line
    end
  end
  return table.concat(lines, "\n")
end

---The tree a task took along, fit to come back into `tree`: a key the tree has is dropped, and a tree whose keys are all
---there already is a copy that was never taken out, so nothing comes back.
---@param tree Tasks.LernTree
---@param sub string
---@return string
local function fit(tree, sub)
  local has = {}
  for _, n in ipairs(tree.nodes) do
    has[n.key or ""] = true
  end
  local back = lernbaum.parse("## Lernpunkte\n\n" .. sub)
  local keys, twice = 0, {}
  for _, n in ipairs(back.nodes) do
    if n.key then
      keys = keys + 1
      if has[n.key] then
        twice[#twice + 1] = n
      end
    end
  end
  if #twice == 0 then
    return sub
  end
  if #twice == keys then
    return ""
  end
  for _, n in ipairs(twice) do
    n.key, n.dirty = nil, true
  end
  return (lernbaum.render(back):gsub("^## Lernpunkte\n\n", ""))
end

---The tree of a learning path without an arrow: the points a task took along come back.
---@param ctx Tasks.LearnExportCtx
---@param rel string
---@param id string  # The learning path.
---@param body string
---@return string
local function without_arrows(ctx, rel, id, body)
  local scan = require("tasks_nvim.scan")
  local promote = require("tasks_nvim.promote")
  local seen = {}
  while true do
    local tree = lernbaum.parse(body)
    local node
    for _, n in ipairs(tree.nodes) do
      if n.promoted then
        node = n
        break
      end
    end
    if not node then
      return body
    end
    local task_id, sub = node.promoted, ""
    -- a task that names itself somewhere below its own tree: its tree comes back once
    if not seen[task_id] then
      seen[task_id] = true
      local task = scan.find(task_id, { root = ctx.root })
        or scan.find_done(task_id, { root = ctx.root })
      local text = task and task.path and not fsio.is_link(task.path) and fsio.read(task.path)
      local parsed = text and fm.parse(fsio.lf(text))
      -- an arrow can also only name a task that belongs to another point: its tree is no part of this one
      local mine = task and (not task.point or task.point == id .. "#" .. (node.key or ""))
      if parsed and mine then
        -- its links are relative to the folder of the task, which stays behind
        sub = fit(tree, without_links(ctx, rel, nil, promote.section_text(parsed.body or "")))
      end
      if sub ~= "" and node.xp_own then
        -- a point with children sums theirs
        node.xp_own = nil
      end
      if task and task.xp and sub == "" and #node.children == 0 and not node.xp_own then
        node.xp_own, node.xp_raw = task.xp, nil
      end
    end
    ctx.note(rel, "task", task_id)
    local back = lernbaum.unpromote(tree, node.index, sub)
    if not back then
      return body
    end
    body = back
  end
end

---The frontmatter keys of a path that name something of the vault.
local REFERENCES =
  { "project", "target", "requires", "includes", "competence", "blocked_by", "after", "plan" }

---The frontmatter without the ids, links and tags that lead out of the export.
---@param ctx Tasks.LearnExportCtx
---@param rel string
---@param dir string
---@param parsed Lib.Markdown.Frontmatter.Parsed
---@return string|nil err
local function clean_front(ctx, rel, dir, parsed)
  local patch = {}
  ---@param key string
  ---@param keep fun(v: string): boolean
  ---@param kind string
  local function filter(key, keep, kind)
    local v = parsed.meta[key]
    if v == nil then
      return
    end
    local list, out = type(v) == "table" and v or { v }, {}
    for _, item in ipairs(list) do
      if keep(tostring(item)) then
        out[#out + 1] = item
      else
        ctx.note(rel, kind, key .. ": " .. tostring(item))
      end
    end
    if #out < #list then
      patch[#patch + 1] = { key, #out > 0 and out or fm.REMOVE }
    end
  end
  for _, key in ipairs(REFERENCES) do
    filter(key, function(v)
      return not v:find("/", 1, true) and not v:match("^%[%[") or ctx.ids[v] == true
    end, "reference")
  end
  -- a stage belongs to the plan (or project) named beside it: alone it would be a fault of the exported path
  local kept = {}
  for _, p in ipairs(patch) do
    kept[p[1]] = p[2] ~= fm.REMOVE
  end
  local function stays(key)
    return parsed.meta[key] ~= nil and kept[key] ~= false
  end
  if
    parsed.meta.phase ~= nil
    and (
      (parsed.meta.plan ~= nil and not stays("plan"))
      or (parsed.meta.plan == nil and not stays("project"))
    )
  then
    patch[#patch + 1] = { "phase", fm.REMOVE }
  end
  filter("links", function(v)
    return target_stays(ctx, dir, v)
  end, "link")
  filter("tags", function(v)
    return #select(2, M.clean(v, ctx.words)) == 0
  end, "case")
  if #patch > 0 then
    local ok, err = fm.patch(parsed, patch)
    if not ok then
      return tostring(err)
    end
  end
  return nil
end

---A Markdown file as the export holds it; nil and why when it cannot be made safe.
---@param ctx Tasks.LearnExportCtx
---@param rel string
---@param text string
---@param id string|nil  # The learning path whose file it is: it has a tree.
---@return string|nil text
---@return string|nil err
local function clean_markdown(ctx, rel, text, id)
  local dir = fsio.dirname(ctx.root .. "/" .. rel)
  text = fsio.lf(text)
  local parsed = fm.parse(text)
  if not parsed then
    return nil, "its frontmatter cannot be read"
  end
  local err = clean_front(ctx, rel, dir, parsed)
  if err then
    return nil, err
  end
  local body = parsed.body or ""
  if id then
    body = without_arrows(ctx, rel, id, body)
  end
  body = without_links(ctx, rel, dir, body)
  -- the key of a point that is a case would no longer be a key
  body = body:gsub("%s*{#([^{}%s]+)}", function(key)
    if #select(2, M.clean(key, ctx.words)) > 0 then
      ctx.note(rel, "case", "{#" .. key .. "}")
      return ""
    end
  end)
  parsed.body = body
  local out = without_cases(ctx, rel, fm.serialize(parsed))
  ctx.mention(out)
  return out
end

-- ── the plan ────────────────────────────────────────────────────────────────

---@param root string
---@param path string
---@return string
local function rel_of(root, path)
  return fsio.norm(path):sub(#fsio.norm(root) + 2)
end

---The files of a learning path: its own file, and with a folder all that lies in it.
---@param f Tasks.PlanFile
---@param skip fun(path: string, why: string)
---@return string[]
local function files_of(f, skip)
  local dir = fsio.dirname(f.path)
  local own = vim.fs.basename(f.path):gsub("%.md$", "")
  local name = vim.fs.basename(dir)
  -- `paths/paths.md` lies in the folder of all paths, `paths/paths/paths.md` in its own
  local shared = f.path:match("/ROADMAP/paths/[^/]+$") or f.path:match("/Backlog/%u+/[^/]+$")
  if shared or (name ~= own and name ~= f.slug) then
    return { f.path }
  end
  local out = {}
  for entry, kind in fsio.dir(dir, { depth = DEPTH }) do
    if kind == "link" then
      skip(dir .. "/" .. entry, "a link")
    elseif kind == "file" then
      out[#out + 1] = dir .. "/" .. entry
    elseif kind == "directory" and select(2, entry:gsub("/", "")) >= DEPTH - 1 then
      skip(dir .. "/" .. entry, "too deep")
    end
  end
  table.sort(out)
  return out
end

---The study time of one day as the export holds it.
---@param ctx Tasks.LearnExportCtx
---@param rel string
---@param day Tasks.TimeDay
---@param today string
---@return string
local function clean_day(ctx, rel, day, today)
  local function clean(s)
    return without_cases(ctx, rel, without_links(ctx, rel, nil, s))
  end
  local entries = {}
  for i, e in ipairs(day.entries) do
    local c = vim.tbl_extend("force", {}, e)
    c.source, c.key, c.sum = nil, nil, nil
    c.title = e.title and clean(e.title) or nil
    c.note = e.note and clean(e.note) or nil
    c.tags = vim.tbl_filter(function(tag)
      if #select(2, M.clean(tag, ctx.words)) == 0 then
        return true
      end
      ctx.note(rel, "case", "#" .. tag)
      return false
    end, e.tags or {})
    c.extra = vim.tbl_map(clean, e.extra or {})
    if e.path and not ctx.ids[(e.path:gsub("#.*$", ""))] then
      ctx.note(rel, "reference", "path=" .. e.path)
      c.path = nil
    end
    entries[i] = c
  end
  local out = te.render({
    date = day.date,
    tz = day.tz,
    meta = vim.tbl_map(clean, day.meta or {}),
    prose = vim.split(clean(table.concat(day.prose or {}, "\n")), "\n", { plain = true }),
    entries = entries,
  }, day.updated or today)
  ctx.mention(out)
  return out
end

---`time-types.json` with the types the study time uses and their categories; nil when it uses none of the vault's own.
---@param root string
---@param used table<string, boolean>
---@return string|nil
local function own_types(root, used)
  local data = require("tasks_nvim.time_types").load(root).data
  local types, wanted, categories = {}, {}, {}
  for _, t in ipairs(data and data.types or {}) do
    if type(t) == "table" and used[t.name] then
      types[#types + 1] = t
      wanted[t.category or ""] = true
    end
  end
  if not data or #types == 0 then
    return nil
  end
  for _, c in ipairs(data.categories or {}) do
    if type(c) == "table" and wanted[c.name] then
      categories[#categories + 1] = c
    end
  end
  local doc = { version = data.version, types = types }
  doc.categories = #categories > 0 and categories or nil
  return vim.json.encode(doc) .. "\n"
end

---@param list string[]|nil
---@return table<string, boolean>|nil
local function set_of(list)
  if not list then
    return nil
  end
  local out = {}
  for _, v in ipairs(list) do
    out[v] = true
  end
  return out
end

---What the export of a vault holds. Reads only.
---@param root string
---@param opts? Tasks.LearnExportOpts
---@return Tasks.LearnExportPlan|nil plan
---@return string|nil err
local function make_plan(root, opts)
  opts = opts or {}
  local today = opts.today or model.today()
  local areas, wanted = set_of(opts.areas), set_of(opts.paths)
  for _, area in ipairs(opts.areas or {}) do
    if not vault.has_area(root, area) then
      return nil, "unknown area: " .. area
    end
  end

  local notes, by_key = {}, {}
  local function note(file, kind, what)
    local key = file .. "\0" .. kind .. "\0" .. what
    if by_key[key] then
      by_key[key].count = by_key[key].count + 1
    else
      by_key[key] = { file = file, kind = kind, what = what, count = 1 }
      notes[#notes + 1] = by_key[key]
    end
  end
  local mentions = {}
  local plan = {
    root = root,
    files = {},
    paths = {},
    competences = 0,
    days = 0,
    rows = {},
    notes = notes,
    mentions = mentions,
    unread = {},
    lang = (require("tasks_nvim.vault_marker").read(root) or {}).lang,
  }
  local ctx = {
    root = root,
    words = opts.remove or {},
    kept = {},
    ids = {},
    note = note,
    mention = function(text)
      for prefix in text:gmatch("%f[%w](%u%u+)%-%d+") do
        mentions[prefix] = (mentions[prefix] or 0) + 1
      end
    end,
  }

  -- the paths first: a link or `path=` may stay only when what it names is part of the export
  local found, texts = {}, {}
  for _, f in ipairs(learn_history.path_files(root)) do
    local id = f.area .. "/" .. f.slug
    if (not areas or areas[f.area]) and (not wanted or wanted[id]) then
      if wanted then
        wanted[id] = nil
      end
      local rel = rel_of(root, f.path)
      if #select(2, M.clean(rel, ctx.words)) > 0 then
        note(rel, "file", "a case in its name")
      elseif fsio.is_link(f.path) or fsio.is_link(fsio.dirname(f.path)) then
        note(rel, "file", "a link")
      else
        ctx.ids[id] = true
        plan.paths[#plan.paths + 1] = id
        found[#found + 1] = f
      end
    end
  end
  local named = {}
  for _, f in ipairs(found) do
    for _, id in ipairs(f.competence or {}) do
      named[id] = true
    end
  end
  local competences = {}
  for _, c in ipairs(require("tasks_nvim.competences").all({ root = root }) or {}) do
    if named[c.id] or (not wanted and (not areas or areas[c.area])) then
      local rel = rel_of(root, c.path)
      if #select(2, M.clean(rel, ctx.words)) > 0 then
        note(rel, "file", "a case in its name")
      elseif fsio.is_link(c.path) then
        note(rel, "file", "a link")
      else
        ctx.ids[c.id] = true
        competences[#competences + 1] = c
      end
    end
  end
  local missing = vim.tbl_keys(wanted or {})
  if #missing > 0 then
    table.sort(missing)
    return nil, "no such learning path: " .. table.concat(missing, ", ")
  end
  table.sort(plan.paths)

  local order = {}
  for _, f in ipairs(found) do
    local files = files_of(f, function(path, why)
      note(rel_of(root, path), "file", why)
    end)
    for _, path in ipairs(files) do
      local rel = rel_of(root, path)
      local st = fsio.stat(path)
      local why
      if #select(2, M.clean(rel, ctx.words)) > 0 then
        why = "a case in its name"
      elseif st and st.size > M.MAX_TEXT then
        -- a picture or a film of this size is copied; whether it is one, its first bytes say
        local fd = io.open(path, "rb")
        local head = fd and fd:read(4096) or ""
        if fd then
          fd:close()
        end
        why = not head:find("\0", 1, true) and "a text too large to be read for cases" or nil
        texts[rel] = false
      else
        local text = fsio.read(path)
        if not text then
          why = "cannot be read"
        elseif text:find("\0", 1, true) then
          texts[rel] = false
        else
          texts[rel] = text
          local low = rel:lower()
          local drawn = low:match("%.svg$") ~= nil or low:match("%.css$") ~= nil
          if not low:match("%.md$") and #select(2, M.clean(text, ctx.words, drawn)) > 0 then
            why = "a case in it"
          end
        end
      end
      if why then
        note(rel, why == "cannot be read" and "unreadable" or "file", why)
      else
        ctx.kept[key_of(path)] = true
        order[#order + 1] = { rel = rel, id = path == f.path and (f.area .. "/" .. f.slug) or nil }
      end
    end
  end

  for _, c in ipairs(competences) do
    local rel, text = rel_of(root, c.path), fsio.read(c.path)
    if not text then
      return nil, rel .. ": cannot be read"
    end
    texts[rel] = text
    ctx.kept[key_of(c.path)] = true
    order[#order + 1] = { rel = rel }
  end
  plan.competences = #competences

  for _, item in ipairs(order) do
    local text = texts[item.rel]
    local file = { rel = item.rel }
    if not text then
      plan.unread[#plan.unread + 1] = item.rel
    elseif item.rel:lower():match("%.md$") then
      local clean, err = clean_markdown(ctx, item.rel, text, item.id)
      if not clean then
        -- leaving a path out here would break the links that were let through for it
        return nil, item.rel .. ": " .. tostring(err)
      end
      file.text = clean
    end
    plan.files[#plan.files + 1] = file
  end

  -- the study time
  local days, errors = te.all({ root = root, calendar = "study", areas = areas })
  if not days then
    return nil, tostring(errors)
  end
  local used = {}
  for _, day in ipairs(days) do
    local rel = rel_of(root, day.path)
    if #(day.errors or {}) > 0 then
      note(rel, "unreadable", tostring(day.errors[1]))
    else
      for _, e in ipairs(day.entries) do
        used[e.type] = true
      end
      plan.files[#plan.files + 1] = { rel = rel, text = clean_day(ctx, rel, day, today) }
      plan.days = plan.days + 1
    end
  end
  local types = own_types(root, used)
  if types then
    local file = require("tasks_nvim.time_types").FILE
    if #select(2, M.clean(types, ctx.words)) > 0 then
      note(file, "file", "a case in it")
    else
      plan.files[#plan.files + 1] = { rel = file, text = types }
    end
  end

  for _, row in ipairs(learn_history.read(root).rows) do
    if ctx.ids[row.path] then
      plan.rows[#plan.rows + 1] = row
    end
  end
  return plan, nil
end

---What the export of a vault holds. Reads only.
---@param root string
---@param opts? Tasks.LearnExportOpts
---@return Tasks.LearnExportPlan|nil plan
---@return string|nil err
function M.plan(root, opts)
  return fsio.read_scope(function()
    return make_plan(root, opts)
  end)
end

-- ── writing ─────────────────────────────────────────────────────────────────

local README = [[
# Learning

Study time and learning paths, taken out of a task vault on %s: %d learning paths, %d days of study time.

- `<area>/STUDY/<day>.md` -- the study time of a day
- `<area>/ROADMAP/paths/` -- the learning paths; a folder holds the pictures of its path
- `<area>/ROADMAP/competences/` -- the competences, with their stage and their targets
- `<area>/Backlog/FEATURES/` -- the finished learning paths

Everything is Markdown and can be read as it is. The folder is also a vault of tasks.nvim: `tasks paths --vault=<folder>`.
Where a case or another word was taken out, the text says `(removed)`. A link that led out of here is only its label.
]]

---The folder an export may be written to, as an absolute path: absent or empty, and apart from the vault.
---@param root string
---@param to any
---@return string|nil dir
---@return string|nil err
function M.target(root, to)
  local dir, err = require("tasks_nvim.vault_ops").check_vault_target(to, {})
  if not dir then
    return nil, err
  end
  local real, real_root = fsio.realpath(dir) or dir, fsio.realpath(root) or root
  if
    fsio.is_inside(root, dir)
    or fsio.is_inside(dir, root)
    or fsio.is_inside(real_root, real)
    or fsio.is_inside(real, real_root)
  then
    return nil, "the export needs a folder apart from the vault: " .. dir
  end
  if fsio.is_dir(dir) and fsio.dir(dir)() then
    return nil, "the folder is not empty: " .. dir
  end
  return dir, nil
end

---Write an export into an empty folder. What was written before an error stays there, and the error says so.
---@param plan Tasks.LearnExportPlan
---@param to string
---@param opts? { today?: string }
---@return string|nil dir
---@return string|nil err
function M.write(plan, to, opts)
  local dir, terr = M.target(plan.root, to)
  if not dir then
    return nil, terr
  end
  local function fail(what, err)
    return nil, ("the export in %s is not complete: %s: %s"):format(dir, what, tostring(err))
  end
  local areas, seen = {}, {}
  for _, f in ipairs(plan.files) do
    local area = f.rel:match("^(.-)/STUDY/")
      or f.rel:match("^(.-)/ROADMAP/")
      or f.rel:match("^(.-)/Backlog/")
    if area and not seen[area] then
      seen[area] = true
      areas[#areas + 1] = area
    end
  end
  table.sort(areas)
  local today = opts and opts.today or model.today()
  local ok, err = fsio.mkdirp(dir)
  if ok then
    ok, err = fsio.write_atomic(dir .. "/README.md", README:format(today, #plan.paths, plan.days))
  end
  if not ok then
    return fail("README.md", err)
  end
  local made, merr = require("tasks_nvim.vault_ops").create_vault(dir, areas, { lang = plan.lang })
  if not made then
    return fail("the vault", merr)
  end
  for _, f in ipairs(plan.files) do
    local path = dir .. "/" .. f.rel
    if f.text then
      ok, err = fsio.mkdirp(fsio.dirname(path))
      if ok then
        ok, err = fsio.write_atomic(path, f.text)
      end
    else
      ok, err = fsio.copy(plan.root .. "/" .. f.rel, path)
    end
    if not ok then
      return fail(f.rel, err)
    end
  end
  if #plan.rows > 0 then
    ok, err = fsio.mkdirp(learn_history.dir(dir))
    if ok then
      ok, err = learn_history.write_rows(dir, plan.rows)
    end
    if not ok then
      return fail(learn_history.DIR, err)
    end
  end
  return dir, nil
end

return M
