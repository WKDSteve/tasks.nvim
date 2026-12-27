---@module 'tasks_nvim.notes'
---@brief Notes of the knowledge store: reference works (`<area>/ROADMAP/nachschlagewerke/<topic>.md`) with tags.
---@description
--- A note is a reference work (`tasks_nvim.reports`), not a kind of its own: a heading, a `Stand <day>` line near the
--- top, a log `## Änderungslog` and optionally `tags:` in the frontmatter. This module makes one, filters and searches
--- them, and holds them against that form (`check`). What spans areas goes to the area `ALL`.

local fsio = require("tasks_nvim.fsio")
local vault = require("tasks_nvim.vault")

local M = {}

local function has_control(s)
  return s:find("%c") ~= nil
end

---Make a note. It never overwrites.
---@param area string
---@param opts { title: string, tags?: string[], slug?: string, root?: string, today?: string, dry_run?: boolean }
---@return { id: string, path: string }|nil result
---@return string|nil err
function M.new(area, opts)
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  if not vault.has_area(root, area) then
    return nil, "unknown area: " .. fsio.clean(tostring(area))
  end
  local title = vim.trim(tostring(opts.title or ""))
  if title == "" or has_control(title) or title:find('["\\]') then
    return nil, "a note needs a one-line title without quotation marks and backslashes"
  end
  local tags = {}
  for _, t in ipairs(opts.tags or {}) do
    t = vim.trim(t)
    if t ~= "" then
      if has_control(t) or t:find('[%[%],"\\:#{}]') then
        return nil, "a tag is a plain word: " .. fsio.clean(t)
      end
      tags[#tags + 1] = t
    end
  end
  local slug = opts.slug or require("tasks_nvim.mutate").slugify(title)
  if not vault.valid_slug(slug) then
    return nil, "not a kebab-case ASCII slug: " .. fsio.clean(slug)
  end
  local dir = root .. "/" .. area .. "/ROADMAP/nachschlagewerke"
  local path = dir .. "/" .. slug .. ".md"
  local escape = fsio.is_dir(dir) and vault.leaves(root, dir)
  if escape then
    return nil, escape
  end
  local today = opts.today or require("tasks_nvim.model").today()
  local lines = { "---", 'title: "' .. title .. '"' }
  if #tags > 0 then
    lines[#lines + 1] = "tags: [" .. table.concat(tags, ", ") .. "]"
  end
  vim.list_extend(lines, {
    "---",
    "",
    "# " .. title,
    "",
    "Stand " .. today .. ".",
    "",
    "## Änderungslog",
    "",
    "- " .. today .. ": angelegt.",
    "",
  })
  local result = { id = require("tasks_nvim.reports").id_of(area, "reference", slug), path = path }
  if not opts.dry_run then
    vim.fn.mkdir(dir, "p")
  end
  local ok, werr = fsio.with_lock(path, function()
    if vim.uv.fs_stat(path) then
      return nil, "the note exists already: " .. result.id
    end
    if opts.dry_run then
      return true
    end
    local wrote, err = fsio.write_atomic(path, table.concat(lines, "\n"))
    if not wrote then
      return nil, "cannot write " .. path .. ": " .. tostring(err)
    end
    return true
  end)
  if not ok then
    return nil, werr
  end
  return result, nil
end

---Whether a document has the tag (any case) and holds every word of the search (any case) in its title, tags or text.
---@param doc { title: string, tags?: string[], path: string }
---@param filter { tag?: string, search?: string }
---@return boolean
function M.matches(doc, filter)
  if filter.tag then
    local want = vim.fn.tolower(filter.tag)
    local found = false
    for _, t in ipairs(doc.tags or {}) do
      found = found or vim.fn.tolower(t) == want
    end
    if not found then
      return false
    end
  end
  if filter.search then
    local hay = vim.fn.tolower(
      doc.title .. "\n" .. table.concat(doc.tags or {}, " ") .. "\n" .. (fsio.read(doc.path) or "")
    )
    for word in vim.fn.tolower(filter.search):gmatch("%S+") do
      if not hay:find(word, 1, true) then
        return false
      end
    end
  end
  return true
end

---What a note lacks of its form: codes and messages.
---@param doc { path: string, date?: string, dir: string }
---@param text string  the text of the file
---@return { code: string, message: string }[]
function M.problems(doc, text)
  local out = {}
  local function add(code, message)
    out[#out + 1] = { code = code, message = message }
  end
  text = fsio.lf(text)
  if not doc.date then
    add("note-head", "no `Stand <YYYY-MM-DD>` line in the first 12 lines")
  end
  if not ("\n" .. text):find("\n## Änderungslog", 1, true) then
    add("note-head", "no `## Änderungslog` section")
  end
  -- links in code are examples, not links
  local prose = text:gsub("\n```.-\n```", "\n"):gsub("`[^`\n]*`", "")
  for group in prose:gmatch("%]%s*(%b())") do
    -- `(<a b.md>)`, else the part before a title; parentheses of the name are part of it
    local inner = vim.trim(group:sub(2, -2))
    local target = inner:match("^<([^>]*)>") or inner:match("^%S+") or ""
    local file = target:gsub("#.*$", ""):gsub("%%(%x%x)", function(hex)
      return string.char(tonumber(hex, 16))
    end)
    if file ~= "" and not file:match("^%a[%w+.-]+:") and not file:match("^/") then
      if not vim.uv.fs_stat(doc.dir .. "/" .. file) then
        add("note-dead-link", "the link leads nowhere: " .. fsio.clean(target))
      end
    end
  end
  return out
end

return M
