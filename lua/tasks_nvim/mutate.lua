---@module 'tasks_nvim.mutate'
---@brief Create, change and finish tasks (the only module of the engine that writes task files).
---@description
--- `new` writes a task file, `set` patches its frontmatter, `done` moves it to
--- `Backlog/` (rule R6). `attach` and `folderize` turn a task into a folder task
--- that can hold assets (concept section 12.2). Each regenerates the area index
--- afterwards.
---
--- Key responsibilities:
---  - `template` / `new`: the file text, a collision-safe kebab slug, `created`
---    and `updated`; the file is created with `O_CREAT|O_EXCL`, never overwritten
---  - `set`: validate the patch, then change only the named keys through
---    `lib.nvim.markdown.frontmatter`; `updated` is bumped only when something
---    actually changed
---  - `done`: `status: done` + `done_in`, move to `Backlog/FEATURES|TASKS` with a
---    `YYYY-MM-DD_` prefix, add the row to that `Backlog/README.md`, regenerate
---    the index. The finished copy, the README and the index are snapshotted
---    with `lib.nvim.checkpoint` and restored byte-exact when any step fails (the
---    task file itself is checked for changes right before it goes, and put back
---    by hand); a second run of an already finished task changes nothing, and a
---    run interrupted half way resumes
---
--- Not its job: prompting for input, opening the file, notifying (all UI).

local checkpoint = require("lib.nvim.checkpoint")
local fm = require("lib.nvim.markdown.frontmatter")

local claims = require("tasks_nvim.claims")
local code_places = require("tasks_nvim.code_places")
local fsio = require("tasks_nvim.fsio")
local gitbusy = require("tasks_nvim.gitbusy")
local index = require("tasks_nvim.index")
local lernbaum = require("tasks_nvim.lernbaum")
local mdlinks = require("tasks_nvim.mdlinks")
local model = require("tasks_nvim.model")
local scan = require("tasks_nvim.scan")
local steps = require("tasks_nvim.steps")
local vault = require("tasks_nvim.vault")
local wikilinks = require("tasks_nvim.wikilinks")
local relink = require("tasks_nvim.relink")

local M = {}

---Patch value that deletes a key (`set`).
M.REMOVE = fm.REMOVE

---Longest slug generated from a title.
M.MAX_SLUG = 60

---Not `s:match("^%s*(.-)%s*$")`: that rescans the whole rest of the string at every space of
---a long inner run (32 000 spaces cost 1.7 s); `vim.trim` is linear.
---@param s string
---@return string
local function trim(s)
  return vim.trim(s)
end

---The file an earlier `new` of a dry-run request would write: not on disk, but the task later operations of the
---request work on (the real run has made it by then).
---@class Tasks.DraftTask
---@field path string     # The absolute path it would get.
---@field text string     # What `new` would write.
---@field folder boolean

---The open task `id`: a draft of `drafts` (only a dry run passes them) or the file on disk.
---@param id string
---@param root string
---@param drafts? table<string, Tasks.DraftTask>
---@return Tasks.Task|nil task
---@return string|nil err
function M.find_open(id, root, drafts)
  local draft = drafts and drafts[id]
  if draft then
    local area, slug = vault.parse_id(id)
    local task = model.parse_text(draft.text, {
      path = draft.path,
      area = area,
      location = "roadmap",
      slug = slug,
      folder = draft.folder,
    })
    task.etag = fsio.etag(draft.text)
    return task, nil
  end
  return scan.find(id, { root = root })
end

---What `attach` and `folderize` put an asset into: an open task, else an open plan or project file, a learning path, a
---meeting or a contact (`file_kind`), in either form. All but a task are `{ id, area, slug, path, folder, file_kind }`.
---@param id string
---@param root string
---@param drafts? table<string, Tasks.DraftTask>
---@return Tasks.Task|{ id: string, area: string, slug: string, path: string, folder: boolean, file_kind: "plan"|"project"|"path"|"meeting"|"contact" }|nil target
---@return string|nil err
function M.attach_target(id, root, drafts)
  -- an entry of a checklist (`_list-<list>/<slug>`): its folder is no area
  local checklist = require("tasks_nvim.checklist")
  if checklist.is_entry_id(id) then
    return checklist.target(id, root)
  end
  local task, ferr = M.find_open(id, root, drafts)
  if task then
    return task, nil
  end
  local area, slug = vault.parse_id(id)
  if area and slug and vault.has_area(root, area) then
    for _, kind in ipairs({ "plan", "project", "path" }) do
      local path, folder = vault.resolve_plan(root, kind, area, slug)
      if path then
        return {
          id = area .. "/" .. slug,
          area = area,
          slug = slug,
          path = fsio.norm(path),
          folder = folder == true,
          file_kind = kind,
        },
          nil
      end
      if tostring(folder):find("as file and as folder", 1, true) then
        return nil, folder --[[@as string]]
      end
    end
    -- a meeting (`<area>/MEETINGS/`): its assets lie in its folder form like those of a plan
    local mpath, mfolder = vault.resolve_meeting(root, area, slug)
    if mpath then
      return {
        id = area .. "/" .. slug,
        area = area,
        slug = slug,
        path = fsio.norm(mpath),
        folder = mfolder == true,
        file_kind = "meeting",
      },
        nil
    end
    if tostring(mfolder):find("as file and as folder", 1, true) then
      return nil, mfolder --[[@as string]]
    end
    -- a contact (`<area>/CONTACTS/`): the same; like every write to a contact it goes through no link
    local cpath, cfolder = vault.resolve_contact(root, area, slug)
    if cpath then
      if fsio.is_link(cpath) or vault.leaves(root, fsio.dirname(cpath)) then
        return nil,
          ("%s/%s is a symbolic link or junction: nothing is attached to it"):format(area, slug)
      end
      return {
        id = area .. "/" .. slug,
        area = area,
        slug = slug,
        path = fsio.norm(cpath),
        folder = cfolder == true,
        file_kind = "contact",
      },
        nil
    end
    if tostring(cfolder):find("as file and as folder", 1, true) then
      return nil, cfolder --[[@as string]]
    end
  end
  return nil, ferr
end

---A dry run carries on with the text an operation would write: later operations of the request find the task as the
---real run leaves it (`drafts` is the request's table, the one `find_open` reads first).
---@param drafts? table<string, Tasks.DraftTask>
---@param task Tasks.Task
---@param text string
local function keep_draft(drafts, task, text)
  if drafts then
    drafts[task.id] = { path = task.path, text = text, folder = task.folder == true }
  end
end

---Give the learning point a task was promoted from (`point:`) the state of `status`, as `done` does for the finish:
---`blocked` is `[!]`, every other open status `[ ]` (its reason dropped). Never raises; what went wrong is the second
---value, for the caller's notes. `promote` is loaded here, not at the top: it requires this module.
---@param id string
---@param point string
---@param status string
---@param opts { root: string, today: string }
---@return { container: string, key: string, state: string, changed: boolean }|nil result
---@return string|nil note
local function mirror_point(id, point, status, opts)
  local ran, res, perr = pcall(require("tasks_nvim.promote").sync_point, {
    id = id,
    point = point,
    status = status,
  }, opts)
  if not ran or (not res and perr) then
    return nil,
      ("the learning point %s was not updated: %s"):format(point, tostring(ran and perr or res))
  end
  return res, nil
end

---The text of an open task found by `M.find_open`: the draft's, or the file's.
---@param task Tasks.Task
---@param drafts? table<string, Tasks.DraftTask>
---@return string|nil text
---@return string|nil err
local function read_open(task, drafts)
  local draft = drafts and drafts[task.id]
  if draft then
    return draft.text, nil
  end
  return fsio.read(task.path)
end

-- ── Slugs ────────────────────────────────────────────────────────────────────

---Cut a slug made of `title` to `max` characters at a word boundary of the title: whole words (separated by white
---space; a hyphenated word like `Web-Variante` is one) as long as they fit. A first word longer than `max` is cut at
---its last hyphen that fits, and only a word without one in reach is cut inside.
---@param title string
---@param slug string  # `vault.kebab(title)`, longer than `max`.
---@param max integer
---@return string
local function cut_at_word(title, slug, max)
  local out = ""
  for chunk in title:gmatch("%S+") do
    local word = vault.kebab(chunk)
    if word ~= "" then
      local joined = out == "" and word or (out .. "-" .. word)
      if #joined > max then
        break
      end
      out = joined
    end
  end
  if out ~= "" then
    return out
  end
  local head = slug:sub(1, max + 1)
  local last = head:match("^.*()%-")
  if last and last > 1 then
    return (head:sub(1, last - 1):gsub("%-+$", ""))
  end
  return (slug:sub(1, max):gsub("%-+$", ""))
end

---A kebab-case ASCII slug from free text: umlauts folded (`ü` -> `ue`), other
---characters turned into hyphens, runs of hyphens collapsed, at most
---`MAX_SLUG` characters, cut at a word boundary of the title (never inside a
---word, `cut_at_word`). Text with no usable character gives `"task"`; a
---result that is a Windows device name (`nul`, `con`, ...) gets `-task`
---appended, since a folder task of that name cannot be created there.
---@param title string
---@param max? integer  # Default `MAX_SLUG`.
---@return string
function M.slugify(title, max)
  -- Not a string (nil, a number): the empty slug (`vault.kebab`), so `"task"`.
  local slug = vault.kebab(title)
  max = max or M.MAX_SLUG
  if #slug > max then
    slug = cut_at_word(title, slug, max)
  end
  if slug == "" then
    return "task"
  end
  if vault.is_reserved_name(slug) then
    return slug .. "-task"
  end
  return slug
end

-- ── Template ─────────────────────────────────────────────────────────────────

---Body languages of the template (R11: a task is written in the language of the
---plugin's book). German is the default; the frontmatter is English either way.
---@alias Tasks.Lang "de"|"en"

---Visible placeholders: the text to paste into an editor and fill in.
---@type table<Tasks.Lang, string>
local TEMPLATE_BODY = {
  de = table.concat({
    "",
    "Eine Zeile Zusammenfassung — sie landet im Index.",
    "",
    "## Kontext",
    "",
    "Warum, woher kam das.",
    "",
    "## Akzeptanz",
    "",
    "- [ ] was am Ende wahr sein muss",
    "",
    "## Notizen",
    "",
    "Entscheidungen, Sackgassen, Verweise.",
    "",
  }, "\n"),
  en = table.concat({
    "",
    "One line summary - it ends up in the index.",
    "",
    "## Context",
    "",
    "Why, where this came from.",
    "",
    "## Acceptance",
    "",
    "- [ ] what must be true at the end",
    "",
    "## Notes",
    "",
    "Decisions, dead ends, references.",
    "",
  }, "\n"),
}

---Headings and the invisible placeholder (HTML comment, `model.TEMPLATE_PLACEHOLDERS`) of an empty section, per
---language, in body order. A placeholder, not a sentence: a task created without a summary must not get a placeholder
---sentence as its index summary.
---@type table<Tasks.Lang, { key: string, heading: string, placeholder: string }[]>
local SECTION_DEFS = {
  de = {
    {
      key = "context",
      heading = "## Kontext",
      placeholder = model.TEMPLATE_PLACEHOLDERS.de.context,
    },
    {
      key = "acceptance",
      heading = "## Akzeptanz",
      placeholder = model.TEMPLATE_PLACEHOLDERS.de.acceptance,
    },
    { key = "notes", heading = "## Notizen", placeholder = model.TEMPLATE_PLACEHOLDERS.de.notes },
  },
  en = {
    {
      key = "context",
      heading = "## Context",
      placeholder = model.TEMPLATE_PLACEHOLDERS.en.context,
    },
    {
      key = "acceptance",
      heading = "## Acceptance",
      placeholder = model.TEMPLATE_PLACEHOLDERS.en.acceptance,
    },
    { key = "notes", heading = "## Notes", placeholder = model.TEMPLATE_PLACEHOLDERS.en.notes },
  },
}

---The body of a task created without any text: the three sections, each with its placeholder.
---@type table<Tasks.Lang, string>
local NEW_BODY_SECTIONS = {}
for lang, defs in pairs(SECTION_DEFS) do
  local lines = {}
  for _, def in ipairs(defs) do
    vim.list_extend(lines, { def.heading, "", def.placeholder, "" })
  end
  NEW_BODY_SECTIONS[lang] = table.concat(lines, "\n")
end

---The body sections of a new task from the text the caller wrote per section (`context`, `acceptance`,
---`notes`; missing or blank = the invisible placeholder of the template, but only while no section has text: beside
---text an empty section is just its heading). Every non-blank acceptance line
---becomes a checkbox (`- [ ] text`) unless it is one already (`- [ ]`, `- [x]`, `- `, `* `).
---@param texts { context?: string, acceptance?: string, notes?: string }
---@param lang? Tasks.Lang  default `de`
---@return string body  # Sections only, no summary line; `nil`-free
function M.body_sections(texts, lang)
  local defs = SECTION_DEFS[lang or "de"] or SECTION_DEFS.de
  -- once the caller wrote any section, an empty one stays an empty heading: a placeholder left beside real text is
  -- what `check` warns about (`empty-template-body`)
  local written = false
  for _, def in ipairs(defs) do
    if vim.trim(tostring(texts[def.key] or "")) ~= "" then
      written = true
    end
  end
  local out = {}
  for _, def in ipairs(defs) do
    local text = vim.trim(fsio.lf(tostring(texts[def.key] or "")))
    if text ~= "" and def.key == "acceptance" then
      local lines = {}
      for _, line in ipairs(vim.split(text, "\n", { plain = true })) do
        if vim.trim(line) == "" or line:match("^%s*[-*]%s") then
          lines[#lines + 1] = line
        else
          lines[#lines + 1] = "- [ ] " .. vim.trim(line)
        end
      end
      text = table.concat(lines, "\n")
    end
    out[#out + 1] = def.heading
    out[#out + 1] = ""
    if text ~= "" or not written then
      out[#out + 1] = text ~= "" and text or def.placeholder
      out[#out + 1] = ""
    end
  end
  return table.concat(out, "\n")
end

---@param lang any
---@return Tasks.Lang|nil lang
---@return string|nil err
local function check_lang(lang)
  if lang == nil then
    return "de", nil
  end
  if lang == "de" or lang == "en" then
    return lang, nil
  end
  return nil, ("unknown lang '%s' (expected de or en)"):format(tostring(lang))
end

---Frontmatter keys in the order concept section 3 shows them.
---@param meta { title: string, status: string, kind?: string, prio?: integer|string, effort?: string, value?: integer|string, xp?: integer, actor?: string, model?: string, after?: string[], order?: number|string, plan?: string, project?: string, phase?: string, tags?: string[], category?: string[], scope?: string[], severity?: string, outcome?: string, outcome_reason?: string, point?: string, waits_for?: string, due?: string, start?: string, remind?: string, remind_at?: string, refs?: string[], links?: string[], cloud_refs?: string[], code?: string[], created: string, updated: string }
---@return table[] pairs
local function meta_pairs(meta)
  local pairs_ = {
    { "title", meta.title },
    { "status", meta.status },
  }
  if meta.waits_for then
    -- right below the status it explains
    pairs_[#pairs_ + 1] = { "waits_for", meta.waits_for }
  end
  if meta.kind then
    pairs_[#pairs_ + 1] = { "kind", meta.kind }
  end
  if meta.prio then
    pairs_[#pairs_ + 1] = { "prio", tostring(meta.prio) }
  end
  if meta.effort then
    pairs_[#pairs_ + 1] = { "effort", meta.effort }
  end
  if meta.value then
    pairs_[#pairs_ + 1] = { "value", tostring(meta.value) }
  end
  if meta.xp then
    pairs_[#pairs_ + 1] = { "xp", tostring(meta.xp) }
  end
  if meta.actor then
    pairs_[#pairs_ + 1] = { "actor", meta.actor }
  end
  if meta.model then
    pairs_[#pairs_ + 1] = { "model", meta.model }
  end
  if meta.after then
    pairs_[#pairs_ + 1] = { "after", meta.after }
  end
  if meta.order then
    pairs_[#pairs_ + 1] = { "order", tostring(meta.order) }
  end
  if meta.plan then
    pairs_[#pairs_ + 1] = { "plan", meta.plan }
  end
  if meta.project then
    pairs_[#pairs_ + 1] = { "project", meta.project }
  end
  if meta.phase then
    pairs_[#pairs_ + 1] = { "phase", meta.phase }
  end
  if meta.touches then
    pairs_[#pairs_ + 1] = { "touches", meta.touches }
  end
  if meta.tags then
    pairs_[#pairs_ + 1] = { "tags", meta.tags }
  end
  if meta.category then
    pairs_[#pairs_ + 1] = { "category", meta.category }
  end
  if meta.scope then
    pairs_[#pairs_ + 1] = { "scope", meta.scope }
  end
  if meta.severity then
    pairs_[#pairs_ + 1] = { "severity", meta.severity }
  end
  if meta.outcome then
    pairs_[#pairs_ + 1] = { "outcome", meta.outcome }
  end
  if meta.outcome_reason then
    pairs_[#pairs_ + 1] = { "outcome_reason", meta.outcome_reason }
  end
  if meta.point then
    pairs_[#pairs_ + 1] = { "point", meta.point }
  end
  if meta.due then
    pairs_[#pairs_ + 1] = { "due", meta.due }
  end
  if meta.start then
    pairs_[#pairs_ + 1] = { "start", meta.start }
  end
  if meta.remind then
    pairs_[#pairs_ + 1] = { "remind", meta.remind }
  end
  if meta.remind_at then
    pairs_[#pairs_ + 1] = { "remind_at", meta.remind_at }
  end
  if meta.repeat_every then
    pairs_[#pairs_ + 1] = { "repeat", meta.repeat_every }
  end
  if meta.repeat_from then
    pairs_[#pairs_ + 1] = { "repeat_from", meta.repeat_from }
  end
  if meta.repeat_after then
    pairs_[#pairs_ + 1] = { "repeat_after", meta.repeat_after }
  end
  pairs_[#pairs_ + 1] = { "created", meta.created }
  pairs_[#pairs_ + 1] = { "updated", meta.updated }
  -- a task made as `doing` is begun the day it is made (`started`, as the first change to `doing` writes it)
  if meta.started then
    pairs_[#pairs_ + 1] = { "started", meta.started }
  elseif meta.status == "doing" and meta.created then
    pairs_[#pairs_ + 1] = { "started", meta.created }
  end
  if meta.refs then
    pairs_[#pairs_ + 1] = { "refs", meta.refs }
  end
  if meta.links then
    pairs_[#pairs_ + 1] = { "links", meta.links }
  end
  if meta.cloud_refs then
    pairs_[#pairs_ + 1] = { "cloud_refs", meta.cloud_refs }
  end
  if meta.code then
    pairs_[#pairs_ + 1] = { "code", meta.code }
  end
  if meta.icon then
    pairs_[#pairs_ + 1] = { "icon", meta.icon }
  end
  if meta.cover then
    pairs_[#pairs_ + 1] = { "cover", meta.cover }
  end
  if meta.rules then
    pairs_[#pairs_ + 1] = { "rules", meta.rules }
  end
  return pairs_
end

---The body template of the vault, when the vault has a marker file `tasks-vault.json` and a template in its `TEMPLATES/`
---folder: `task-<kind>.md`, else `task.md`. The frontmatter of the file, if it has one, is dropped; `{title}` and `{date}`
---are replaced. A template that is no regular file, a link, empty or over 20000 characters is not used.
---@param root string
---@param kind string
---@param title string
---@param today string
---@return string|nil body
function M.vault_template(root, kind, title, today)
  if not require("tasks_nvim.vault_marker").read(root) then
    return nil
  end
  for _, name in ipairs({ "task-" .. kind .. ".md", "task.md" }) do
    local path = root .. "/TEMPLATES/" .. name
    if fsio.is_file(path) and not fsio.is_link(path) then
      local text = fsio.read(path)
      if text then
        local parsed = fm.parse(text)
        local body = vim.trim(fsio.lf(parsed and parsed.has_block and parsed.body or text))
        if body ~= "" and #body <= 20000 then
          body = body:gsub("{title}", function()
            return title
          end)
          body = body:gsub("{date}", function()
            return today
          end)
          return body
        end
      end
    end
  end
  return nil
end

---The task template as text, with every field present and visible placeholders.
---An unknown `lang` falls back to German (the CLI validates it before).
---@param opts? { title?: string, kind?: string, prio?: integer, effort?: string, tags?: string[], today?: string, lang?: Tasks.Lang, with_plan?: boolean }
---@return string text
function M.template(opts)
  opts = opts or {}
  local today = opts.today or model.today()
  local body = TEMPLATE_BODY[opts.lang or "de"] or TEMPLATE_BODY.de
  if opts.with_plan then
    -- the section goes before the last one (Notizen / Notes), where the acceptance list is already above it
    local at = body:find("\n## Notizen", 1, true) or body:find("\n## Notes", 1, true)
    if at then
      body = body:sub(1, at) .. require("tasks_nvim.steps").template_section() .. body:sub(at + 1)
    end
  end
  local text = fm.update_text(
    body,
    meta_pairs({
      title = opts.title or "Titel",
      status = "open",
      kind = opts.kind or "task",
      prio = opts.prio or 2,
      effort = opts.effort or "M",
      tags = opts.tags or {},
      created = today,
      updated = today,
    }),
    { create = true }
  )
  return text or ""
end

-- ── Validation ───────────────────────────────────────────────────────────────

---@param value any
---@param what string
---@return string|nil text
---@return string|nil err
local function one_line(value, what)
  if type(value) ~= "string" then
    return nil, what .. " must be text"
  end
  local t = trim(value)
  if t == "" then
    return nil, what .. " must not be empty"
  end
  if t:find("[\r\n]") then
    return nil, what .. " must be a single line"
  end
  return t, nil
end

---An `outcome_reason` as given to `new` or `done`: one line, or nil when none was given or it is blank (a blank
---reason is no reason; `done` then asks for one where the outcome needs it).
---@param value any
---@return string|nil reason
---@return string|nil err
local function outcome_reason_of(value)
  if value == nil or (type(value) == "string" and trim(value) == "") then
    return nil, nil
  end
  return one_line(value, "outcome_reason")
end

---A list of single-line strings. A string is split at commas; one pair of
---brackets around the whole string (`[a, b]`, as the file shows it) is dropped.
---With `strict`, an item must also be safe inside an inline `[a, b]` list
---(tags: no comma, bracket, quote or `#`); refs and commits may contain them.
---@param value any
---@param what string
---@param strict? boolean
---@return string[]|nil list
---@return string|nil err
local function string_list(value, what, strict)
  if type(value) == "string" then
    local out = {}
    local inner = trim(value):match("^%[(.*)%]$")
    for item in (inner or value):gmatch("[^,]+") do
      local t = trim(item)
      if t ~= "" then
        out[#out + 1] = t
      end
    end
    value = out
  end
  if type(value) ~= "table" then
    return nil, what .. " must be a list"
  end
  local out = {}
  for _, item in ipairs(value) do
    local t, err = one_line(item, what .. " item")
    if not t then
      return nil, err
    end
    if strict and t:find("[,%[%]\"'#]") then
      return nil, ("%s item '%s' must not contain , [ ] quotes or #"):format(what, t)
    end
    out[#out + 1] = t
  end
  return out, nil
end

---The web addresses of a `links` value: a list of strings (a string is split at commas), each an `http://` or
---`https://` address (`model.is_web_link`), once each.
---@param value any
---@return string[]|nil list
---@return string|nil err
---The addresses of a `remind_to` value: a list of strings (a string is split at commas), each an e-mail address
---(`model.is_email`), once each (without regard to case), at most `model.MAX_REMIND_TO`.
---@param value any
---@return string[]|nil list
---@return string|nil err
local function email_list(value)
  local list, err = string_list(value, "remind_to")
  if not list then
    return nil, err
  end
  local seen, out = {}, {}
  for _, address in ipairs(list) do
    if not model.is_email(address) then
      return nil, ("remind_to item '%s' is not an e-mail address"):format(address)
    end
    if not seen[address:lower()] then
      seen[address:lower()] = true
      out[#out + 1] = address
    end
  end
  if #out > model.MAX_REMIND_TO then
    return nil, ("remind_to takes at most %d addresses, got %d"):format(model.MAX_REMIND_TO, #out)
  end
  return out, nil
end

local function link_list(value)
  local list, err = string_list(value, "links")
  if not list then
    return nil, err
  end
  local seen, out = {}, {}
  for _, link in ipairs(list) do
    if not model.is_web_link(link) then
      return nil, ("links item '%s' is not an http:// or https:// address"):format(link)
    end
    if not seen[link] then
      seen[link] = true
      out[#out + 1] = link
    end
  end
  return out, nil
end

---The files of a `cloud_refs` value: each `<service>:<path>` (`model.cloud_ref_problem`), once.
---@param value any
---@return string[]|nil list
---@return string? error
local function cloud_ref_list(value)
  local list, err = string_list(value, "cloud_refs")
  if not list then
    return nil, err
  end
  local seen, out = {}, {}
  for _, ref in ipairs(list) do
    local why = model.cloud_ref_problem(ref)
    if why then
      return nil, ("cloud_refs item '%s' %s"):format(ref, why)
    end
    if not seen[ref] then
      seen[ref] = true
      out[#out + 1] = ref
    end
  end
  return out, nil
end

---The web addresses of a `links` value, checked as for a task (plan and project files take the same).
M.link_list = link_list

---The resolver of bare `[[slug]]` wikilinks for a patch: the caller's (`opts.link_resolver`), else one over the vault
---`opts` names (nil without a vault: such a link is then refused with a reason).
---@param opts? table
---@return Tasks.LinkResolver|nil
local function link_resolver(opts)
  if opts and opts.link_resolver then
    return opts.link_resolver
  end
  local root = vault.root(opts)
  return root and wikilinks.resolver(root) or nil
end

---A list of task ids. An item may be an id or an Obsidian wikilink (`tasks_nvim.wikilinks`); a wikilink is read as
---the id it names and remembered in `typed` (id -> the link as given), so it is written the way it was typed.
---A bare `[[slug]]` the task's file already holds unresolved in this field (`kept`, from `task.link_problems`) is
---taken as written, like a dangling plain id: the list the scan gave (`move` rewriting one id of it, `set` writing it
---back) must not be refused for a link nobody changed. A new one that names no single id is refused.
---@param value any
---@param what? string
---@param resolver? Tasks.LinkResolver
---@param kept? table<string, boolean>  # raw unresolved links the file holds in this field
---@return string[]|nil ids
---@return string|table<string, string> err_or_typed  # the message, or `typed` when the list is good
local function id_list(value, what, resolver, kept)
  what = what or "blocked_by"
  if type(value) == "string" and value:find("[[", 1, true) then
    value = wikilinks.split(value)
  end
  local list, err = string_list(value, what)
  if not list then
    return nil, err --[[@as string]]
  end
  local typed = {}
  for i, raw in ipairs(list) do
    local id, id_err = wikilinks.typed_id(raw, what, resolver)
    if not id and kept and kept[raw] then
      -- the unresolved link stays as it is: the item is its raw text, written back as given
      id = raw
    end
    if not id then
      return nil, id_err --[[@as string]]
    end
    if wikilinks.is_wikilink(raw) and typed[id] == nil then
      typed[id] = raw
    end
    list[i] = id
  end
  return list, typed
end

---A `plan:` value (or `project:`, named by `what`): a plan id or a wikilink to one (see `id_list`).
---@param value any
---@param resolver? Tasks.LinkResolver
---@param what? string  # The field, for the message: `plan` (default) or `project`.
---@return string|nil id
---@return string|table<string, string> err_or_typed
local function plan_ref(value, resolver, what)
  local text = vim.trim(tostring(value))
  local q = text:sub(1, 1)
  if (q == '"' or q == "'") and #text >= 2 and text:sub(-1) == q then
    text = vim.trim(text:sub(2, -2))
  end
  local id, err = wikilinks.typed_id(text, what or "plan", resolver)
  if not id then
    return nil, err --[[@as string]]
  end
  return id, wikilinks.is_wikilink(text) and { [id] = text } or {}
end

---A list of categories (`model.CATEGORIES`), each checked.
---@param value any
---@return string[]|nil list
---@return string|nil err
local function category_list(value)
  local list, err = string_list(value, "category", true)
  if not list then
    return nil, err
  end
  for _, c in ipairs(list) do
    if not model.is_category(c) then
      return nil,
        ("unknown category '%s' (expected %s)"):format(c, table.concat(model.CATEGORIES, ", "))
    end
  end
  return list, nil
end

---A list of scopes (`model.SCOPES`), each checked.
---@param value any
---@return string[]|nil list
---@return string|nil err
local function scope_list(value)
  local list, err = string_list(value, "scope", true)
  if not list then
    return nil, err
  end
  for _, c in ipairs(list) do
    if not model.is_scope(c) then
      return nil, ("unknown scope '%s' (expected %s)"):format(c, table.concat(model.SCOPES, ", "))
    end
  end
  return list, nil
end

---Keys `set` accepts, in the order they are written when new. `updated` is
---deliberately absent: the tool sets it. Exported as `M.SETTABLE` for front
---ends that complete or document the keys.
local SETTABLE = {
  "title",
  "status",
  "waits_for",
  "kind",
  "prio",
  "effort",
  "tags",
  "category",
  "scope",
  "severity",
  "value",
  "xp",
  "actor",
  "model",
  "summary",
  "blocked_by",
  "after",
  "order",
  "plan",
  "project",
  "phase",
  "touches",
  "refs",
  "links",
  "cloud_refs",
  "code",
  "icon",
  "cover",
  "rules",
  "done_in",
  "commits",
  "ci",
  "outcome",
  "outcome_reason",
  "worked_on",
  "finished_on",
  "point",
  "created",
  "remind",
  "remind_at",
  "remind_to",
  "due",
  "start",
  "started",
  "repeat",
  "repeat_from",
  "repeat_after",
  "repeat_step",
}

---@type string[]
M.SETTABLE = SETTABLE

---What the normalisers of `FIELD_NORMALIZERS` may need besides the value.
---@class Tasks.NormalizeCtx
---@field typed table<string, table> # the `typed` of the result: references given as wikilinks
---@field resolver fun(): Tasks.LinkResolver|nil # the link resolver of `opts`, made on first use
---@field opts? table # the `opts` of `normalize_patch`

---A value of one of the listed words.
---@param what string
---@param is_valid fun(value: any): boolean
---@param allowed string[]
---@return fun(value: any): any, string?
local function one_of(what, is_valid, allowed)
  return function(value)
    if not is_valid(value) then
      return nil,
        ("unknown %s '%s' (expected %s)"):format(what, tostring(value), table.concat(allowed, ", "))
    end
    return value
  end
end

---A list from `parse`; an empty one removes the key.
---@param parse fun(value: any): table|nil, string?
---@return fun(value: any): any, string?
local function list_or_remove(parse)
  return function(value)
    local list, err = parse(value)
    if not list then
      return nil, err
    end
    return #list > 0 and list or M.REMOVE
  end
end

---A date (YYYY-MM-DD).
---@param value any
---@param key string
---@return any, string?
local function date_field(value, key)
  if not model.is_date(value) then
    return nil, ("%s '%s' is not a date (YYYY-MM-DD)"):format(key, tostring(value))
  end
  return value
end

---`string_list` with an empty list removing the key. Tags and commits are single tokens: a bracket, quote or comma
---in one would break the line it is written on.
---@param value any
---@param key string
---@return any, string?
local function strings_field(value, key)
  local list, err = string_list(value, key, key == "tags" or key == "commits")
  if not list then
    return nil, err
  end
  return #list > 0 and list or M.REMOVE
end

---One name of a machine (`tasks_nvim.machines`).
---@param value any
---@return string|nil name
---@return string|nil err
local function machine_name(value)
  local names, err = require("tasks_nvim.machines").parse({ value })
  if not names or #names ~= 1 then
    return nil, err or "a machine needs a name"
  end
  return names[1], nil
end

---`blocked_by` and `after`: ids, one as a plain scalar.
---@param value any
---@param key string
---@param ctx Tasks.NormalizeCtx
---@return any, string?
local function id_list_field(value, key, ctx)
  local needs = type(value) == "string" and value:find("[[", 1, true)
  if type(value) == "table" then
    for _, item in ipairs(value) do
      needs = needs or (type(item) == "string" and item:find("[[", 1, true))
    end
  end
  local ids, typed = id_list(
    value,
    key,
    needs and ctx.resolver() or nil,
    ctx.opts and ctx.opts.kept_links and ctx.opts.kept_links[key]
  )
  if not ids then
    return nil, typed --[[@as string]]
  end
  ctx.typed[key] = typed
  if #ids == 0 then
    return M.REMOVE
  end
  return #ids == 1 and ids[1] or ids
end

---`icon`: an emoji, a file below `assets/` or a word of `model.ICON_WORDS` (`model.icon_of`), stored as written.
---@param value any
---@return any, string?
local function icon_field(value)
  local text, err = one_line(value, "icon")
  if not text then
    return nil, err
  end
  local icon, ierr = model.icon_of(vim.trim(text))
  if not icon then
    return nil, ierr
  end
  return icon.value
end
M.icon_field = icon_field

---`cover`: a picture below `assets/` (`model.asset_error`).
---@param value any
---@return any, string?
local function cover_field(value)
  local text, err = one_line(value, "cover")
  if not text then
    return nil, err
  end
  text = vim.trim(text)
  local cerr = model.asset_error(text, "cover")
  if cerr then
    return nil, cerr
  end
  return text
end
M.cover_field = cover_field

---Each settable field's check and the form it is stored in: `(value, key, ctx)` to the stored value, or nil and the
---refusal. A field not listed here (`summary`, an allowed unknown one) is a single-line text.
---@type table<string, fun(value: any, key: string, ctx: Tasks.NormalizeCtx): any, string?>
local FIELD_NORMALIZERS = {
  title = function(value)
    return one_line(value, "title")
  end,
  status = function(value)
    if value == "done" then
      return nil, "status 'done' is set by finishing the task (tasks done), which also moves it"
    end
    if not model.is_open_status(value) then
      return nil,
        ("unknown status '%s' (expected %s)"):format(
          tostring(value),
          table.concat(model.OPEN_STATUSES, ", ")
        )
    end
    return value
  end,
  kind = one_of("kind", model.is_kind, model.KINDS),
  prio = function(value)
    local prio = model.to_prio(value)
    if not prio then
      return nil, "prio must be 1, 2 or 3, got " .. tostring(value)
    end
    return tostring(prio)
  end,
  effort = function(value)
    if not model.is_effort(value) then
      return nil, ("effort '%s' is neither XS..XL nor days like 0.5d"):format(tostring(value))
    end
    return value
  end,
  value = function(value)
    local v = model.to_value(value)
    if not v then
      return nil, "value must be 1, 2, 3, 4 or 5, got " .. tostring(value)
    end
    return tostring(v)
  end,
  xp = function(value)
    local v = lernbaum.to_xp(value)
    if not v then
      return nil,
        ("xp must be a whole number from 0 to %d, got %s"):format(lernbaum.MAX_XP, tostring(value))
    end
    return tostring(v)
  end,
  actor = one_of("actor", model.is_actor, model.ACTORS),
  model = function(value)
    local word = model.model_word(value)
    if not word then
      return nil, model.model_error(value)
    end
    return word
  end,
  created = date_field,
  due = date_field,
  start = date_field,
  started = date_field,
  ["repeat"] = function(value)
    if not model.is_repeat_steps(value) then
      return nil, model.repeat_steps_error(value)
    end
    return value
  end,
  repeat_after = function(value)
    if not model.is_repeat_after(value) then
      return nil,
        ("repeat_after '%s' is no id (<area>/<slug>) and no point of a path (<area>/<slug>#<key>)"):format(
          tostring(value)
        )
    end
    return value
  end,
  repeat_step = function(value)
    local step = model.to_repeat_step(value)
    if not step then
      return nil,
        ("repeat_step must be a whole number from 1 to %d, got %s"):format(
          model.REPEAT_STEPS_MAX,
          tostring(value)
        )
    end
    return tostring(step)
  end,
  repeat_from = one_of("repeat_from", model.is_repeat_from, model.REPEAT_FROMS),
  remind = function(value, _, ctx)
    -- a date, or days / weeks from today: the file always holds the date
    return model.resolve_remind(value, (ctx.opts and ctx.opts.today) or model.today())
  end,
  remind_to = list_or_remove(email_list),
  remind_at = function(value)
    if not model.is_time(value) then
      return nil, ("remind_at must be a time of day (HH:MM), got %s"):format(tostring(value))
    end
    return value
  end,
  severity = one_of("severity", model.is_severity, model.SEVERITIES),
  outcome = one_of("outcome", model.is_outcome, model.OUTCOMES),
  ci = one_of("ci", model.is_ci, model.CI_STATES),
  worked_on = list_or_remove(function(value)
    return require("tasks_nvim.machines").parse(value)
  end),
  finished_on = function(value)
    return machine_name(value)
  end,
  point = function(value)
    if not model.parse_point(value) then
      return nil, ("point '%s' is not <area>/<slug>#<key>"):format(tostring(value))
    end
    return value
  end,
  waits_for = function(value)
    if not model.is_waits_for(value) then
      return nil, model.waits_for_error(value)
    end
    return value
  end,
  links = list_or_remove(link_list),
  cloud_refs = list_or_remove(cloud_ref_list),
  code = list_or_remove(code_places.list),
  icon = icon_field,
  cover = cover_field,
  category = list_or_remove(category_list),
  scope = list_or_remove(scope_list),
  tags = strings_field,
  refs = strings_field,
  rules = strings_field,
  commits = strings_field,
  done_in = function(value, key)
    local list, err = strings_field(value, key)
    if list == nil or list == M.REMOVE then
      return list, err
    end
    return table.concat(list, ", ")
  end,
  blocked_by = id_list_field,
  after = id_list_field,
  -- the plans the task plays into (`tasks_nvim.touches`); judged by `edges.validate` like `plan`
  touches = id_list_field,
  plan = function(value, key, ctx)
    local needs = tostring(value):find("[[", 1, true)
    local id, typed = plan_ref(value, needs and ctx.resolver() or nil)
    if not id then
      return nil, typed --[[@as string]]
    end
    ctx.typed[key] = typed
    return id
  end,
  project = function(value, key, ctx)
    local needs = tostring(value):find("[[", 1, true)
    local id, typed = plan_ref(value, needs and ctx.resolver() or nil, "project")
    if not id then
      return nil, typed --[[@as string]]
    end
    ctx.typed[key] = typed
    return id
  end,
  phase = function(value)
    local text = vim.trim(tostring(value))
    local serr, details = vault.slug_error("phase", text)
    if serr then
      return nil, serr, details
    end
    return text
  end,
  order = function(value)
    local n = tonumber(value)
    if not n or n ~= n or n == math.huge or n == -math.huge then
      return nil,
        "order must be a number (2.5 slots a task between 2 and 3), got " .. tostring(value)
    end
    return vim.trim(tostring(value))
  end,
}

---Check and normalise a `set` patch into an ordered list of `{ key, value }`.
---A value of `REMOVE` deletes the key (not for `title` and `status`). `blocked_by`, `after` and `plan` come out as
---ids (a wikilink is resolved, a bare `[[slug]]` against the vault of `opts`); `result.typed[key]` names the ids that
---were given as wikilinks (id -> the link), for the writer. `opts.kept_links[key]` names the unresolved bare links
---the task's file holds in `blocked_by` / `after`; those pass as written (`id_list`).
---@param patch table<string, any>
---@param opts? { allow_unknown?: boolean, root?: string, link_resolver?: Tasks.LinkResolver, kept_links?: table<string, table<string, boolean>> }
---@return table[]|nil pairs
---@return string|nil err
---@return table|nil details  # a refused phase: `vault.slug_error`
local function normalize_patch(patch, opts)
  local result = { typed = {} }
  local resolver_memo
  local function resolver()
    if resolver_memo == nil then
      resolver_memo = link_resolver(opts) or false
    end
    return resolver_memo or nil
  end
  local known = {}
  for _, key in ipairs(SETTABLE) do
    known[key] = true
  end
  local keys = {}
  for key in pairs(patch) do
    keys[#keys + 1] = key
  end
  table.sort(keys, function(a, b)
    local ia, ib = #SETTABLE + 1, #SETTABLE + 1
    for i, k in ipairs(SETTABLE) do
      ia = k == a and i or ia
      ib = k == b and i or ib
    end
    if ia ~= ib then
      return ia < ib
    end
    return a < b
  end)
  if #keys == 0 then
    return nil, "nothing to set"
  end

  local ctx = { typed = result.typed, resolver = resolver, opts = opts }
  for _, key in ipairs(keys) do
    local value = patch[key]
    local removing = value == M.REMOVE
    if key == "updated" then
      return nil, "updated is set by the tool, not by hand"
    elseif not known[key] and not (opts and opts.allow_unknown) then
      return nil, ("unknown field '%s' (settable: %s)"):format(key, table.concat(SETTABLE, ", "))
    elseif not key:match("^[%a_][%w_]*$") then
      return nil, "invalid field name: " .. tostring(key)
    elseif removing and (key == "title" or key == "status") then
      return nil, key .. " cannot be removed"
    elseif removing then
      result[#result + 1] = { key, M.REMOVE }
    else
      local normalize = FIELD_NORMALIZERS[key]
      local stored, err, details
      if normalize then
        stored, err, details = normalize(value, key, ctx)
      else
        stored, err = one_line(value, key)
      end
      if stored == nil then
        return nil, err, details
      end
      result[#result + 1] = { key, stored }
    end
  end
  return result, nil
end

---The `status` and the `waits_for` a normalised patch sets (nil: the patch does not name the key).
---@param pairs_ table[]
---@return any status
---@return any waits
local function status_and_waits(pairs_)
  local status, waits
  for _, kv in ipairs(pairs_) do
    if kv[1] == "status" then
      status = kv[2]
    elseif kv[1] == "waits_for" then
      waits = kv[2]
    end
  end
  return status, waits
end

---What `set` and `new` say to a reason given together with a status other than `parked`.
---@param status any
---@return string
local function waits_for_status_error(status)
  return ("waits_for goes with status parked, not %s (leave the status out: the task is parked with the reason)"):format(
    tostring(status)
  )
end

---`waits_for` says why a task is `parked`, so the two keys move together in one write: a patch that takes the task out
---of `parked` drops the key the file holds, and a patch that gives a reason to a task that is not parked parks it. A
---patch that names both is taken as written (one that contradicts itself was refused before).
---@param text string     # The file as it is now.
---@param pairs_ table[]  # The normalised patch.
---@return table[] pairs  # `pairs_` itself when nothing is added.
local function couple_waits_for(text, pairs_)
  local status, waits = status_and_waits(pairs_)
  local leaves = status ~= nil and status ~= "parked" and waits == nil
  local gives = waits ~= nil and waits ~= M.REMOVE and status == nil
  if not (leaves or gives) then
    return pairs_
  end
  local parsed = fm.parse(text)
  local meta = parsed and parsed.meta or {}
  local extra
  if leaves and meta.waits_for ~= nil then
    extra = { "waits_for", M.REMOVE }
  elseif gives and meta.status ~= "parked" then
    extra = { "status", "parked" }
  end
  if not extra then
    return pairs_
  end
  local out = vim.list_slice(pairs_, 1)
  out.typed = pairs_.typed
  out[#out + 1] = extra
  return out
end

---A one-id `blocked_by`/`after` is written as a plain scalar. Where the file holds the key as a YAML block list
---(Obsidian's Properties editor writes those), the list stays a list: a one-element list keeps the style.
---@param text string
---@param pairs_ table[]
---@return table[]
local function keep_block_lists(text, pairs_)
  local parsed = fm.parse(text)
  if not parsed or not parsed.has_block then
    return pairs_
  end
  local out = {}
  for i, kv in ipairs(pairs_) do
    local e = parsed.by_key[kv[1]]
    -- only the id lists: a scalar field (status, summary, ...) that a file holds as a list is malformed and is
    -- repaired by writing the scalar
    if
      (kv[1] == "blocked_by" or kv[1] == "after" or kv[1] == "touches")
      and type(kv[2]) == "string"
      and e
      and e.block
    then
      out[i] = { kv[1], { kv[2] } }
    else
      out[i] = kv
    end
  end
  return out
end

---The references of `pairs_` (`blocked_by`, `after`, `plan`, as ids) in the form they are written: an id the file
---(`text`) already names keeps its form there, one given as a wikilink (`typed`) keeps that, any other is written in
---`mode` (`tasks_nvim.wikilinks.forms`). A plain-id file in `plain` mode is not touched at all.
---@param text string
---@param pairs_ table[]
---@param typed table<string, table<string, string>>
---@param mode "plain"|"wikilink"
---@param resolver? Tasks.LinkResolver
---@return table[]
local function link_forms(text, pairs_, typed, mode, resolver)
  local parsed = fm.parse(text)
  local meta = parsed and parsed.meta or {}
  local out = {}
  for i, kv in ipairs(pairs_) do
    local key, value = kv[1], kv[2]
    if
      (
        key == "blocked_by"
        or key == "after"
        or key == "plan"
        or key == "project"
        or key == "touches"
      ) and value ~= M.REMOVE
    then
      local form = wikilinks.forms(meta[key], mode, resolver, typed[key])
      if type(value) == "table" then
        local list = {}
        for j, id in ipairs(value) do
          list[j] = form(id)
        end
        out[i] = { key, list }
      else
        out[i] = { key, form(value) }
      end
    else
      out[i] = kv
    end
  end
  return out
end

---Whether `patch` would be accepted by `set`, and in what shape: the validation without a task and without a write.
---A bare `[[slug]]` wikilink is resolved against the vault of `opts` (`root`, else the configured one).
---@param patch table<string, any>
---@param opts? { allow_unknown?: boolean, root?: string, link_resolver?: Tasks.LinkResolver }
---@return table[]|nil pairs  # ordered `{ key, value }`, `REMOVE` for a key to delete
---@return string|nil err
---@return table|nil details  # a refused phase: `vault.slug_error` (`field`, `value`, `char`, `suggestion`)
function M.check_patch(patch, opts)
  if type(patch) ~= "table" then
    return nil, "patch must be a table of key = value"
  end
  return normalize_patch(patch, opts)
end

-- ── new ──────────────────────────────────────────────────────────────────────

---Create a task file under `<area>/ROADMAP/tasks/`.
---
---The slug comes from the title (`opts.slug` overrides it); a taken slug gets
---`-2`, `-3`, ... unless it was given explicitly, which is then an error.
---`status` defaults to `open`, `kind` to `task`; `prio`, `effort`, `tags` and
---`summary` are written only when given. When the slug is one another area already has, the tasks whose bare
---`[[slug]]` named that one are ambiguous now: `ambiguous` names them (`new_ambiguity`).
---@param area string
---@param opts Tasks.NewOpts
---@return { id: string, area: string, slug: string, path: string, folder: boolean, index?: Tasks.IndexResult, index_err?: string, ambiguous?: Tasks.NewAmbiguity }|nil result
---@return string|nil err
---@return table|nil info  # `{ code, details? }` for some refusals (a refused phase: `details` from `vault.slug_error`)
function M.new(area, opts)
  opts = opts or {}
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  if not vault.has_area(root, area) then
    -- an area group is a filter, never a place: a task lives in one area
    local group = type(area) == "string" and require("tasks_nvim.area_groups").get(root, area)
    if group then
      return nil, require("tasks_nvim.area_groups").not_a_target_message(group)
    end
    return nil, "unknown area: " .. tostring(area)
  end

  local title, terr = one_line(opts.title, "title")
  if not title then
    return nil, terr
  end
  -- a task that names what it waits for starts parked
  local status = opts.status or (opts.waits_for ~= nil and "parked" or "open")
  if not model.is_open_status(status) then
    return nil,
      ("unknown status '%s' (expected %s)"):format(
        tostring(status),
        table.concat(model.OPEN_STATUSES, ", ")
      )
  end
  if opts.waits_for ~= nil then
    if not model.is_waits_for(opts.waits_for) then
      return nil, model.waits_for_error(opts.waits_for)
    end
    if status ~= "parked" then
      return nil, waits_for_status_error(status)
    end
  end
  local kind = opts.kind or "task"
  if not model.is_kind(kind) then
    return nil,
      ("unknown kind '%s' (expected %s)"):format(tostring(kind), table.concat(model.KINDS, ", "))
  end
  local prio
  if opts.prio ~= nil then
    prio = model.to_prio(opts.prio)
    if not prio then
      return nil, "prio must be 1, 2 or 3, got " .. tostring(opts.prio)
    end
  end
  if opts.effort ~= nil and not model.is_effort(opts.effort) then
    return nil, ("effort '%s' is neither XS..XL nor days like 0.5d"):format(tostring(opts.effort))
  end
  local value
  if opts.value ~= nil then
    value = model.to_value(opts.value)
    if not value then
      return nil, "value must be 1, 2, 3, 4 or 5, got " .. tostring(opts.value)
    end
  end
  local xp
  if opts.xp ~= nil and opts.xp ~= "" then
    xp = lernbaum.to_xp(opts.xp)
    if not xp then
      return nil,
        ("xp must be a whole number from 0 to %d, got %s"):format(
          lernbaum.MAX_XP,
          tostring(opts.xp)
        )
    end
  end
  if opts.actor ~= nil and not model.is_actor(opts.actor) then
    return nil,
      ("unknown actor '%s' (expected %s)"):format(
        tostring(opts.actor),
        table.concat(model.ACTORS, ", ")
      )
  end
  -- `after` and `plan` as ids (wikilinks resolved), written in the form `links` asks for (see `set`)
  local resolver = opts.link_resolver or wikilinks.resolver(root)
  local mode = wikilinks.mode(opts)
  local after
  if opts.after ~= nil then
    local ids, typed = id_list(opts.after, "after", resolver)
    if not ids then
      return nil, typed --[[@as string]]
    end
    local form = wikilinks.forms(nil, mode, resolver, typed --[[@as table<string, string>]])
    for i, id in ipairs(ids) do
      ids[i] = form(id)
    end
    after = #ids > 0 and ids or nil
  end
  local order
  if opts.order ~= nil then
    order = tonumber(opts.order)
    if not order or order ~= order or order == math.huge or order == -math.huge then
      return nil,
        "order must be a number (2.5 slots a task between 2 and 3), got " .. tostring(opts.order)
    end
  end
  local plan
  if opts.plan ~= nil then
    local id, typed = plan_ref(opts.plan, resolver)
    if not id then
      return nil, typed --[[@as string]]
    end
    plan = wikilinks.forms(nil, mode, resolver, typed --[[@as table<string, string>]])(id)
  end
  local project
  if opts.project ~= nil then
    if opts.plan ~= nil and not opts.relations_judged then
      -- the write door judges the relations itself (`edges.validate`, with the details a front end shows)
      return nil, "a task has plan: or project:, not both"
    end
    local id, typed = plan_ref(opts.project, resolver, "project")
    if not id then
      return nil, typed --[[@as string]]
    end
    project = wikilinks.forms(nil, mode, resolver, typed --[[@as table<string, string>]])(id)
  end
  if opts.phase ~= nil then
    local serr, details = vault.slug_error("phase", tostring(opts.phase))
    if serr then
      return nil, serr, { code = "invalid_argument", details = details }
    end
  end
  -- the other plans the task plays into (`tasks_nvim.touches`), written like `after`
  local touches
  if opts.touches ~= nil then
    local ids, typed = id_list(opts.touches, "touches", resolver)
    if not ids then
      return nil, typed --[[@as string]]
    end
    local form = wikilinks.forms(nil, mode, resolver, typed --[[@as table<string, string>]])
    for i, id in ipairs(ids) do
      ids[i] = form(id)
    end
    touches = #ids > 0 and ids or nil
  end
  local tags
  if opts.tags ~= nil then
    local list, lerr = string_list(opts.tags, "tags", true)
    if not list then
      return nil, lerr
    end
    tags = #list > 0 and list or nil
  end
  local category
  if opts.category ~= nil then
    local list, cerr = category_list(opts.category)
    if not list then
      return nil, cerr
    end
    category = #list > 0 and list or nil
  end
  local scope
  if opts.scope ~= nil then
    local list, serr = scope_list(opts.scope)
    if not list then
      return nil, serr
    end
    scope = #list > 0 and list or nil
  end
  local recommended
  if opts.model ~= nil then
    recommended = model.model_word(opts.model)
    if not recommended then
      return nil, model.model_error(opts.model), { code = "invalid_argument" }
    end
  end
  if opts.severity ~= nil and not model.is_severity(opts.severity) then
    return nil,
      ("unknown severity '%s' (expected %s)"):format(
        tostring(opts.severity),
        table.concat(model.SEVERITIES, ", ")
      )
  end
  if opts.outcome ~= nil and not model.is_outcome(opts.outcome) then
    return nil,
      ("unknown outcome '%s' (expected %s)"):format(
        tostring(opts.outcome),
        table.concat(model.OUTCOMES, ", ")
      )
  end
  local outcome_reason, oerr = outcome_reason_of(opts.outcome_reason)
  if oerr then
    return nil, oerr
  end
  if opts.point ~= nil and not model.parse_point(opts.point) then
    return nil, ("point '%s' is not <area>/<slug>#<key>"):format(tostring(opts.point))
  end
  local refs
  if opts.refs ~= nil then
    local list, rerr2 = string_list(opts.refs, "refs")
    if not list then
      return nil, rerr2
    end
    refs = #list > 0 and list or nil
  end
  local links
  if opts.web_links ~= nil then
    local list, lerr2 = link_list(opts.web_links)
    if not list then
      return nil, lerr2
    end
    links = #list > 0 and list or nil
  end
  local cloud_refs
  if opts.cloud_refs ~= nil then
    local list, cerr = cloud_ref_list(opts.cloud_refs)
    if not list then
      return nil, cerr
    end
    cloud_refs = #list > 0 and list or nil
  end
  local code
  if opts.code ~= nil then
    local list, cerr = code_places.list(opts.code)
    if not list then
      return nil, cerr
    end
    code = #list > 0 and list or nil
  end
  -- what the task stands for: an icon and a large picture (checked as `set` checks them)
  local icon, cover
  if opts.icon ~= nil then
    local v, ierr = icon_field(opts.icon)
    if v == nil then
      return nil, ierr, { code = "invalid_argument" }
    end
    icon = v
  end
  if opts.cover ~= nil then
    local v, cerr = cover_field(opts.cover)
    if v == nil then
      return nil, cerr, { code = "invalid_argument" }
    end
    cover = v
  end
  local rules
  if opts.rules ~= nil then
    -- rule ids are single tokens, as tags are
    local list, rerr3 = string_list(opts.rules, "rules", true)
    if not list then
      return nil, rerr3
    end
    rules = #list > 0 and list or nil
  end
  -- the language of the body: the caller's, else the one the vault's marker file names, else German
  local want_lang = opts.lang
  if want_lang == nil then
    local file = require("tasks_nvim.vault_marker").read(root)
    want_lang = file and file.lang or nil
  end
  local lang, langerr = check_lang(want_lang)
  if not lang then
    return nil, langerr
  end
  for _, key in ipairs({ "due", "start" }) do
    local v = opts[key]
    if v ~= nil and not model.is_date(v) then
      return nil, ("%s '%s' is not a date (YYYY-MM-DD)"):format(key, tostring(v))
    end
  end
  if opts.due ~= nil and opts.start ~= nil and opts.start > opts.due then
    return nil, ("start %s is after due %s"):format(opts.start, opts.due)
  end
  -- a reminder: the day as a date or `+<n>d` / `+<n>w` (the file holds the date), the hour only with a day
  local remind, remind_at
  if opts.remind ~= nil then
    local day, rerr2 = model.resolve_remind(opts.remind, opts.today or model.today())
    if not day then
      return nil, rerr2
    end
    remind = day
  end
  if opts.remind_at ~= nil then
    if not model.is_time(opts.remind_at) then
      return nil,
        ("remind_at must be a time of day (HH:MM), got %s"):format(tostring(opts.remind_at))
    end
    if not remind then
      return nil, "remind_at needs a remind day"
    end
    remind_at = opts.remind_at
  end
  if opts.repeat_every ~= nil and not model.is_repeat_steps(opts.repeat_every) then
    return nil, model.repeat_steps_error(opts.repeat_every)
  end
  if opts.repeat_after ~= nil then
    if not model.is_repeat_after(opts.repeat_after) then
      return nil,
        ("repeat_after '%s' is no id (<area>/<slug>) and no point of a path (<area>/<slug>#<key>)"):format(
          tostring(opts.repeat_after)
        )
    end
    if opts.repeat_every == nil then
      return nil, "repeat_after needs repeat"
    end
  end
  if opts.repeat_from ~= nil then
    if not model.is_repeat_from(opts.repeat_from) then
      return nil, ("repeat_from '%s' is neither done nor due"):format(tostring(opts.repeat_from))
    end
    if opts.repeat_every == nil then
      return nil, "repeat_from needs repeat"
    end
  end
  local summary
  if opts.summary ~= nil then
    local s, serr = one_line(opts.summary, "summary")
    if not s then
      return nil, serr
    end
    summary = s
  end
  local today = opts.today or model.today()
  if not model.is_date(today) then
    return nil, "today is not a date (YYYY-MM-DD): " .. tostring(today)
  end
  -- `created` is today unless the caller puts a task on the record later (history written down afterwards)
  local created = today
  if opts.created ~= nil then
    if not model.is_date(opts.created) then
      return nil, "created is not a date (YYYY-MM-DD): " .. tostring(opts.created)
    end
    if opts.created > today then
      return nil, "created is after today (" .. today .. "): " .. opts.created
    end
    created = opts.created
  end
  if opts.slug ~= nil then
    local serr, details = vault.slug_error("slug", opts.slug)
    if serr then
      return nil, serr, { code = "invalid_argument", details = details }
    end
  end
  if opts.slug ~= nil and vault.is_reserved_name(opts.slug) then
    return nil, ("slug '%s' is a reserved Windows device name"):format(opts.slug)
  end

  local lead = summary and (summary .. "\n\n") or ""
  local body = "\n" .. lead .. NEW_BODY_SECTIONS[lang]
  if opts.body == nil then
    -- the vault's own body (`<vault>/TEMPLATES/task.md`, needs the marker file), in place of the built-in sections
    local own = M.vault_template(root, kind, title, today)
    if own then
      body = "\n" .. lead .. own .. "\n"
    end
  end
  if opts.body ~= nil then
    -- the text the caller wrote replaces the sections of the template (it may carry its own)
    if type(opts.body) ~= "string" then
      return nil, "body must be text"
    end
    local text = vim.trim(fsio.lf(opts.body))
    if text == "" then
      return nil, "body must not be empty"
    end
    body = "\n" .. lead .. text .. "\n"
  end
  local text, ferr = fm.update_text(
    body,
    meta_pairs({
      title = title,
      status = status,
      waits_for = opts.waits_for,
      kind = kind,
      prio = prio,
      effort = opts.effort,
      value = value,
      xp = xp,
      actor = opts.actor,
      model = recommended,
      after = after,
      order = order,
      plan = plan,
      project = project,
      phase = opts.phase,
      touches = touches,
      tags = tags,
      category = category,
      scope = scope,
      severity = opts.severity,
      outcome = opts.outcome,
      outcome_reason = outcome_reason,
      point = opts.point,
      due = opts.due,
      start = opts.start,
      remind = remind,
      remind_at = remind_at,
      repeat_every = opts.repeat_every,
      repeat_from = opts.repeat_from,
      repeat_after = opts.repeat_after,
      refs = refs,
      links = links,
      cloud_refs = cloud_refs,
      code = code,
      icon = icon,
      cover = cover,
      rules = rules,
      created = created,
      updated = today,
    }),
    { create = true }
  )
  if not text then
    return nil, "cannot build the task file: " .. tostring(ferr)
  end

  local taken, berr = scan.backlog_slugs(area, { root = root })
  if not taken then
    return nil, berr
  end

  local base = opts.slug or M.slugify(title)
  local n = 1
  while true do
    local slug = n == 1 and base or (base .. "-" .. n)
    -- A slug is taken by a file or a folder task of that name, in either form, and by an open plan or project: plans,
    -- projects and tasks share one id namespace (a finished plan lands in the Backlog and would read as a finished task of that id).
    local in_use = fsio.is_dir(vault.task_dir(root, area, slug))
      or fsio.is_file(vault.task_path(root, area, slug))
      or vault.has_plan_or_project(root, area, slug)
    -- `reserved`: ids a dry run counts as made already (earlier `new` ops of the request)
    in_use = in_use or (opts.reserved ~= nil and opts.reserved[area .. "/" .. slug] ~= nil)
    if not taken[slug] and not in_use then
      local path = opts.folder and vault.folder_task_path(root, area, slug)
        or vault.task_path(root, area, slug)
      if opts.dry_run then
        -- the slug it would get, nothing created
        return {
          id = area .. "/" .. slug,
          area = area,
          slug = slug,
          path = path,
          folder = opts.folder == true,
          text = text,
        },
          nil
      end
      local ok, err = fsio.create_exclusive(path, text)
      if ok then
        ---@type table
        local result = {
          id = area .. "/" .. slug,
          area = area,
          slug = slug,
          path = path,
          folder = opts.folder == true,
        }
        result.ambiguous = wikilinks.new_ambiguity(root, resolver, result.id, slug)
        if opts.index ~= false then
          result.index, result.index_err = index.write_area(area, { root = root })
        end
        return result, nil
      elseif not fsio.is_exists(err) then
        return nil, "cannot create " .. path .. ": " .. tostring(err)
      end
    end
    if opts.slug then
      return nil, "task already exists: " .. area .. "/" .. opts.slug
    end
    n = n + 1
    if n > 999 then
      return nil, "no free slug for " .. base
    end
  end
end

---Create the same task in several areas: `areas` is one name or a comma list (blanks around a name dropped, a name
---once). Every area is tried as a dry run first; one that fails stops everything with nothing written. A failure
---after the first write (a race, a full disk) names the tasks that exist already.
---@param areas string
---@param opts Tasks.NewOpts
---@return table[]|nil results  # One `new` result per area, in the order named.
---@return string|nil err
function M.new_many(areas, opts)
  local names = {}
  for part in vim.gsplit(tostring(areas), ",", { plain = true }) do
    local name = trim(part)
    if name ~= "" and not vim.tbl_contains(names, name) then
      names[#names + 1] = name
    end
  end
  if #names <= 1 then
    -- one area (or none: `new` says what is wrong with the name)
    local res, err = M.new(names[1] or areas, opts)
    return res and { res } or nil, err
  end
  for _, name in ipairs(names) do
    local _, err = M.new(name, vim.tbl_extend("force", opts, { dry_run = true }))
    if err then
      return nil, ("%s: %s"):format(name, err)
    end
  end
  local out = {}
  for _, name in ipairs(names) do
    local res, err = M.new(name, opts)
    if not res then
      local ids = {}
      for _, made in ipairs(out) do
        ids[#ids + 1] = made.id
      end
      return nil,
        ("%s: %s (created before: %s)"):format(name, tostring(err), table.concat(ids, ", "))
    end
    out[#out + 1] = res
  end
  return out, nil
end

-- ── set ──────────────────────────────────────────────────────────────────────

---The frontmatter values of `keys` as the file carries them, in the shape `set` takes them back: the inverse of a
---patch. `REMOVE` for a key the file does not have. Raw frontmatter, not the derived fields: a `summary` read from the
---body or a `title` taken from the slug is not in the file.
---@param task Tasks.Task
---@param keys string[]
---@return table<string, any>
local function values_of(task, keys)
  local out = {}
  for _, key in ipairs(keys) do
    local v = task.meta[key]
    out[key] = v == nil and M.REMOVE or v
  end
  return out
end

---Whether the text of a task file still is what the caller based its change on: `opts.if_match` (the version tag of
---the whole file) and `opts.expect` (one key must still have this value). Called with the text read UNDER the lock,
---so there is nothing between the check and the write.
---@param task Tasks.Task
---@param text string
---@param opts { if_match?: string, expect?: { key: string, value: any } }
---@return string|nil err
---@return table|nil info  # `{ code = "conflict", id, key?, expected, actual }`
local function precondition(task, text, opts)
  -- a task somebody else has claimed is not changed (`claims.guard`; the override says why in the notes below)
  local root = vault.root(opts)
  if root then
    local free, gerr, ginfo = claims.guard(root, task.id, opts)
    if not free then
      return gerr, ginfo
    end
  end
  if fsio.is_damaged(text) then
    return fsio.damaged_message(task.path), { code = "forbidden" }
  end
  if opts.if_match ~= nil then
    local etag = fsio.etag(text)
    if etag ~= opts.if_match then
      return ("%s changed since it was read (its version is %s, not %s)"):format(
        task.id,
        etag,
        tostring(opts.if_match)
      ),
        { code = "conflict", id = task.id, expected = opts.if_match, actual = etag }
    end
  end
  local ex = opts.expect
  if ex then
    local current = model.parse_text(text, {
      path = task.path,
      area = task.area,
      location = task.location,
      slug = task.slug,
      folder = task.folder,
    })
    if current.wikilinks then
      -- a `plan: "[[slug]]"` is compared as the id the caller was shown, not as the unresolved link
      local resolver = link_resolver(opts)
      if resolver then
        wikilinks.resolve({ current }, resolver)
      end
    end
    local actual = current[ex.key]
    if tostring(actual) ~= tostring(ex.value) then
      return ("%s changed since the list was read (%s is now %s, not %s); press r to rescan"):format(
        task.id,
        ex.key,
        tostring(actual),
        tostring(ex.value)
      ),
        { code = "conflict", id = task.id, key = ex.key, expected = ex.value, actual = actual }
    end
  end
  return nil, nil
end

---The conflict copies beside a file that is about to be written, for the warning of the caller: what the other device
---wrote is only in them. Asked before the write: a new title would take an ambiguous copy (`x-PC.md`) for a task of its
---own. Nil when there is none.
---@param path string
---@return string[]|nil names
local function sync_copies_of(path)
  local copies = require("tasks_nvim.sync_guard").copies_of(path)
  if #copies == 0 then
    return nil
  end
  return vim.tbl_map(function(c)
    return vim.fs.basename(c.path)
  end, copies)
end

---The keys `set` may change on a finished task in `Backlog/` (when no open task has the id): bookkeeping about the
---finished work, not the work itself. `commits` is there for a fix commit that a review adds after `done`
---(`TASKS-07`), `refs` and `tags` for what is found about the finished work later.
---@type table<string, boolean>
M.BOOKKEEPING = {
  remind = true,
  remind_at = true,
  remind_to = true,
  ci = true,
  commits = true,
  refs = true,
  tags = true,
  worked_on = true,
  finished_on = true,
}

---The finished task in `Backlog/` that `patch` may change, found when no open task has the id (`find_err` is that
---miss). Only `M.BOOKKEEPING` keys may change there; any other key (`status` above all) is refused with the way out,
---not with the miss of the open lookup.
---@param id string
---@param patch table<string, any>
---@param root string
---@param find_err string|nil
---@return Tasks.Task|nil finished
---@return string|nil err
function M.find_finished_for(id, patch, root, find_err)
  local finished = scan.find_done(id, { root = root })
  if not finished then
    return nil, find_err
  end
  local other = {}
  for key in pairs(patch) do
    if not M.BOOKKEEPING[key] then
      other[#other + 1] = key
    end
  end
  if next(patch) == nil or #other > 0 then
    table.sort(other)
    local allowed = vim.tbl_keys(M.BOOKKEEPING)
    table.sort(allowed)
    return nil,
      ("%s is finished: set changes only %s there%s (tasks reopen %s for the rest)"):format(
        id,
        table.concat(allowed, ", "),
        #other > 0 and (", not " .. table.concat(other, ", ")) or "",
        id
      )
  end
  return finished
end

---Change frontmatter keys of an open task and set `updated`. The keys of `M.BOOKKEEPING` may also be changed on a
---finished task (its `updated` stays).
---
---`patch` maps key -> value (`REMOVE` deletes). Nothing is written, and
---`updated` stays as it was, when the patch would not change the file.
---
---`opts.if_match` (the `etag` the caller read) and `opts.expect` (`{ key, value }`) make it a compare-and-set: they are
---checked against the text read under the lock, and a difference is `nil, message, { code = "conflict", ... }`. The
---other keys of the file are never touched, so a change of another key made meanwhile is kept.
---@param id string
---@param patch table<string, any>
---
---`blocked_by`, `after` and `plan` take ids and wikilinks (`tasks_nvim.wikilinks`). What is written: an id the file
---already names keeps its form, a value given as a wikilink is written as given, any other id in the form
---`opts.links` / `setup({ links })` / `$TASKS_LINKS` asks for (`plain` ids by default).
---@param opts? { root?: string, today?: string, index?: boolean, allow_unknown?: boolean, if_match?: string, expect?: { key: string, value: any }, dry_run?: boolean, links?: "plain"|"wikilink", link_resolver?: Tasks.LinkResolver, drafts?: table<string, Tasks.DraftTask> }
---@return { id: string, path: string, changed: boolean, etag_before?: string, etag_after?: string, before?: table<string, any>, sync_copies?: string[], index?: Tasks.IndexResult, index_err?: string, point?: { container: string, key: string, state: string, changed: boolean }, point_err?: string }|nil result
---@return string|nil err
---@return table|nil info  # `{ code = "conflict"|"locked"|"lock_stuck"|"forbidden"|"io", ... }` when there is a reason to name
function M.set(id, patch, opts)
  opts = opts or {}
  if type(patch) ~= "table" then
    return nil, "patch must be a table of key = value"
  end
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  local task, ferr = M.find_open(id, root, opts.drafts)
  if not task then
    -- A reminder, the CI state of the commits and a fix commit found by a review are bookkeeping, not a change of what
    -- was finished: they may be set and taken away on a finished task, and nothing else may (`M.BOOKKEEPING`).
    local finished, ferr2 = M.find_finished_for(id, patch, root, ferr)
    if not finished then
      return nil, ferr2
    end
    task = finished
  end
  local today = opts.today or model.today()
  if not model.is_date(today) then
    return nil, "today is not a date (YYYY-MM-DD): " .. tostring(today)
  end
  -- one index of the vault's slugs for the wikilinks of the patch and of the file (built only when one is bare)
  local resolver = opts.link_resolver or wikilinks.resolver(root)
  -- the bare links the scan left unresolved in this file: written back as they are, not refused (`id_list`)
  local kept_links = {}
  for _, p in ipairs(task.link_problems or {}) do
    if p.field == "blocked_by" or p.field == "after" or p.field == "touches" then
      kept_links[p.field] = kept_links[p.field] or {}
      kept_links[p.field][p.raw] = true
    end
  end
  local pairs_, perr = normalize_patch(
    patch,
    vim.tbl_extend("force", opts, { link_resolver = resolver, kept_links = kept_links })
  )
  if not pairs_ then
    return nil, perr
  end
  do
    local status, waits = status_and_waits(pairs_)
    if waits ~= nil and waits ~= M.REMOVE and status ~= nil and status ~= "parked" then
      return nil, waits_for_status_error(status)
    end
  end
  -- A time of day and the addresses belong to a reminder day: taking the day away takes them with it, and neither
  -- goes without a day.
  do
    local remind, day_given = task.remind, false
    local given = {}
    for _, p in ipairs(pairs_) do
      if p[1] == "remind" then
        remind, day_given = p[2] ~= M.REMOVE and p[2] or nil, true
      elseif p[1] == "remind_at" or p[1] == "remind_to" then
        given[p[1]] = p[2]
      end
    end
    for _, key in ipairs({ "remind_at", "remind_to" }) do
      local has = key == "remind_at" and task.remind_at ~= nil
        or key == "remind_to" and task.remind_to ~= nil
      if day_given and remind == nil and given[key] == nil and has then
        pairs_[#pairs_ + 1] = { key, M.REMOVE }
      elseif given[key] ~= nil and given[key] ~= M.REMOVE and not model.is_date(remind) then
        return nil, ("%s needs a remind day: set remind=<date> too"):format(key)
      end
    end
  end
  -- due and start together: a patch that touches one of them must leave a file that does not start after it is due.
  -- A patch that touches neither is not judged on them: a file that is wrong already (written by hand) stays editable.
  do
    local due, start, touched = task.due, task.start, false
    for _, p in ipairs(pairs_) do
      if p[1] == "due" then
        due, touched = p[2] ~= M.REMOVE and p[2] or nil, true
      elseif p[1] == "start" then
        start, touched = p[2] ~= M.REMOVE and p[2] or nil, true
      end
    end
    if touched and model.is_date(due) and model.is_date(start) and start > due then
      return nil, ("start %s is after due %s"):format(start, due)
    end
  end
  local mode = wikilinks.mode(opts)
  -- the day a task was begun (`started`): written by the first change to `doing`, never again (a claim writes no task
  -- file; `done` writes the day of the claim)
  local sets_doing, sets_started = false, false
  for _, p in ipairs(pairs_) do
    if p[1] == "status" and p[2] == "doing" then
      sets_doing = true
    elseif p[1] == "started" then
      sets_started = true
    end
  end
  ---`started: <today>` beside a change to `doing` of a file that is not `doing` yet and names no `started` (judged on
  ---the text it writes, so two writers at once stamp it once); a `started` given in the patch wins.
  ---@param cur string
  ---@param list table[]
  ---@return table[]
  local function stamp_started(cur, list)
    if not sets_doing or sets_started then
      return list
    end
    local parsed = fm.parse(cur)
    if not (parsed and parsed.has_block) or fm.get(parsed, "status") == "doing" then
      return list
    end
    local had = fm.get(parsed, "started")
    if had ~= nil and had ~= "" then
      return list
    end
    local out = vim.list_slice(list, 1)
    out[#out + 1] = { "started", today }
    return out
  end
  ---@param cur string
  ---@return table[]
  local function written(cur)
    return stamp_started(
      cur,
      keep_block_lists(
        cur,
        link_forms(cur, couple_waits_for(cur, pairs_), pairs_.typed, mode, resolver)
      )
    )
  end

  -- A link in the vault is a way out of it: `fm.update` would write through it into a file outside the vault.
  if fsio.is_link(task.path) then
    return nil,
      ("%s is a symbolic link or junction: it is not written through (the vault must not point outside itself)"):format(
        task.id
      ),
      { code = "forbidden" }
  end
  local text, rd_err = read_open(task, opts.drafts)
  if not text then
    return nil, "cannot read " .. task.path .. ": " .. tostring(rd_err)
  end
  -- first against the text just read: a stale caller is answered without taking the lock (and a no-op patch on a file
  -- that has moved on is still a conflict: the caller is looking at old data)
  local cerr, cinfo = precondition(task, text, opts)
  if cerr then
    return nil, cerr, cinfo
  end
  local probe, uerr = fm.update_text(text, written(text))
  if not probe then
    return nil, "cannot update " .. task.path .. ": " .. tostring(uerr)
  end
  local etag_before = fsio.etag(text)
  local result = {
    id = task.id,
    path = task.path,
    changed = probe ~= text,
    etag_before = etag_before,
    etag_after = etag_before,
  }
  if not result.changed then
    return result, nil
  end

  if opts.dry_run then
    -- everything is checked (the patch, the version, the text it would give), nothing is written
    keep_draft(opts.drafts, task, probe)
    return result, nil
  end

  -- the day a finished task was finished is not the day its reminder was set
  if task.location ~= "backlog" then
    pairs_[#pairs_ + 1] = { "updated", today }
  end
  -- Under the lock: the text is read again (nobody else can change it now) and the preconditions are checked against
  -- THAT text; `fm.update` then patches only these keys, so a second process changing OTHER keys of the same task at
  -- the same moment is not undone.
  result.sync_copies = sync_copies_of(task.path)
  local ok, werr, winfo = fsio.with_lock(task.path, function()
    local cur, curerr = fsio.read(task.path)
    if not cur then
      return nil, "cannot read " .. task.path .. ": " .. tostring(curerr)
    end
    local e, info = precondition(task, cur, opts)
    if e then
      return nil, e, info
    end
    result.etag_before = fsio.etag(cur)
    -- every key this write touches, the one `couple_waits_for` adds included: the inverse puts it back
    local keys = {}
    for _, kv in ipairs(couple_waits_for(cur, pairs_)) do
      if kv[1] ~= "updated" then
        keys[#keys + 1] = kv[1]
      end
    end
    result.before = values_of(
      model.parse_text(cur, {
        path = task.path,
        area = task.area,
        location = task.location,
        slug = task.slug,
        folder = task.folder,
      }),
      keys
    )
    local fresh, up_err = fm.update_text(cur, written(cur))
    if not fresh then
      return nil, up_err
    end
    if fresh ~= cur then
      local wrote, wr_err, wr_info = fsio.write_atomic(task.path, fresh, { expect = cur })
      if not wrote then
        return nil, wr_err, wr_info
      end
    end
    local after = fsio.read(task.path)
    result.etag_after = after and fsio.etag(after) or nil
    result.changed = result.etag_after ~= result.etag_before
    return true
  end)
  if not ok then
    if winfo and winfo.code == "conflict" then
      return nil, werr, winfo
    end
    return nil, "cannot write " .. task.path .. ": " .. tostring(werr), winfo
  end
  -- The first member of a plan that goes to `doing` starts the plan: `planning` -> `doing`. Best effort: the task is
  -- already written, a plan file that cannot be updated is not a reason to fail the `set`.
  -- the plan the task belongs to AFTER this patch (`plan=` may change or remove it in the same call)
  local eff_plan, eff_status = task.plan, nil
  for _, kv in ipairs(pairs_) do
    if kv[1] == "plan" then
      eff_plan = kv[2] ~= M.REMOVE and kv[2] or nil
    elseif kv[1] == "status" then
      eff_status = kv[2]
    end
  end
  if eff_plan and eff_status == "doing" then
    local file = require("tasks_nvim.plans").find(eff_plan, { root = root })
    if file and file.status == "planning" then
      fsio.with_lock(file.path, function()
        return fsio.update_frontmatter(file.path, { { "status", "doing" }, { "updated", today } })
      end)
    end
  end
  -- A promoted task that goes to `blocked`, or out of it, takes its learning point along (`[!]` / `[ ]`). Only then:
  -- a task without `point:`, or a status change that keeps the point's state (open -> doing), reads no container.
  local before_status = result.before and result.before.status
  if
    task.point
    and eff_status
    and eff_status ~= before_status
    and (eff_status == "blocked" or before_status == "blocked")
  then
    result.point, result.point_err =
      mirror_point(task.id, task.point, eff_status, { root = root, today = today })
  end
  if opts.index ~= false and task.location ~= "backlog" then
    result.index, result.index_err = index.write_area(task.area, { root = root })
  end
  return result, nil
end

---Change the TEXT of an open task (steps, notes: what is below the frontmatter), as a compare-and-set like `set`.
---With `opts.allow_done` a finished task in `Backlog/` is taken as well when no open one has the id (`set_section`:
---a review written into a finished task); its index is not touched.
---
---`transform(text)` gets the whole file and answers the new whole file, or `nil, message` when the change cannot be made
---(a message without a code is a fault of the request), and may add a third value (`extra`) that is handed back. It runs
---twice, once on the text just read and once on the text read under the lock, so what it works from is what is on disk
---when it writes. `updated` is set to `today` in the same write. Nothing is written when the text does not change
---(`changed = false`, `updated` stays) or for `opts.dry_run`.
---@generic E
---@param id string
---@param transform fun(text: string): string|nil, string|nil, E|nil
---@param opts? { root?: string, today?: string, index?: boolean, if_match?: string, dry_run?: boolean, drafts?: table<string, Tasks.DraftTask>, allow_done?: boolean }
---@return { id: string, area: string, path: string, location: string, changed: boolean, etag_before: string, etag_after: string, extra?: any, sync_copies?: string[] }|nil result
---@return string|nil err
---@return table|nil info  # `{ code = "conflict"|"locked"|"lock_stuck"|"forbidden"|"io", ... }` when there is a reason to name
function M.edit_text(id, transform, opts)
  opts = opts or {}
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  local task, ferr = M.find_open(id, root, opts.drafts)
  if not task and opts.allow_done then
    task = scan.find_done(id, { root = root })
  end
  if not task then
    return nil, ferr
  end
  local today = opts.today or model.today()
  if not model.is_date(today) then
    return nil, "today is not a date (YYYY-MM-DD): " .. tostring(today)
  end
  -- A link in the vault is a way out of it: the write would replace it, but the read follows it.
  if fsio.is_link(task.path) then
    return nil,
      ("%s is a symbolic link or junction: it is not written through (the vault must not point outside itself)"):format(
        task.id
      ),
      { code = "forbidden" }
  end
  local text, rd_err = read_open(task, opts.drafts)
  if not text then
    return nil, "cannot read " .. task.path .. ": " .. tostring(rd_err)
  end
  local cerr, cinfo = precondition(task, text, opts)
  if cerr then
    return nil, cerr, cinfo
  end

  ---The new file for `cur`: the transformed text with `updated` set.
  ---@param cur string
  ---@return string|nil new_text
  ---@return string|nil err
  ---@return any extra
  local function build(cur)
    local new_text, err, extra = transform(cur)
    if not new_text then
      return nil, err or "the change cannot be made", extra
    end
    if new_text == cur then
      return cur, nil, extra
    end
    local stamped, uerr = fm.update_text(new_text, { { "updated", today } })
    if not stamped then
      return nil, "cannot update " .. task.path .. ": " .. tostring(uerr)
    end
    return stamped, nil, extra
  end

  local new_text, berr, extra = build(text)
  if not new_text then
    return nil, berr
  end
  local etag_before = fsio.etag(text)
  local result = {
    id = task.id,
    area = task.area,
    path = task.path,
    location = task.location or "roadmap",
    changed = new_text ~= text,
    etag_before = etag_before,
    etag_after = etag_before,
    extra = extra,
  }
  if not result.changed or opts.dry_run then
    if result.changed then
      keep_draft(opts.drafts, task, new_text)
    end
    return result, nil
  end
  result.sync_copies = sync_copies_of(task.path)
  local ok, werr, winfo = fsio.with_lock(task.path, function()
    local cur, curerr = fsio.read(task.path)
    if not cur then
      return nil, "cannot read " .. task.path .. ": " .. tostring(curerr)
    end
    local e, info = precondition(task, cur, opts)
    if e then
      return nil, e, info
    end
    local fresh, ferr2, fresh_extra = build(cur)
    if not fresh then
      -- the text moved on and the change no longer fits: a fault of the request, not of the disk
      return nil, ferr2, { code = "request" }
    end
    result.etag_before = fsio.etag(cur)
    result.extra = fresh_extra
    result.changed = fresh ~= cur
    if not result.changed then
      result.etag_after = result.etag_before
      return true
    end
    local wrote, wr_err, wr_info = fsio.write_atomic(task.path, fresh, { expect = cur })
    if not wrote then
      return nil, wr_err, wr_info
    end
    result.etag_after = fsio.etag(fresh)
    return true
  end)
  if not ok then
    if winfo and winfo.code == "conflict" then
      return nil, werr, winfo
    end
    if winfo and winfo.code == "request" then
      return nil, werr
    end
    return nil, "cannot write " .. task.path .. ": " .. tostring(werr), winfo
  end
  if opts.index ~= false and task.location ~= "backlog" then
    result.index, result.index_err = index.write_area(task.area, { root = root })
  end
  return result, nil
end

-- ── Backlog README ───────────────────────────────────────────────────────────

---@param s string
---@return string
local function cell(s)
  return fsio.md_cell(s)
end

---The README row of a finished task.
---`rel` is the path below `Backlog/<bucket>/` (`<file>.md`, or `<dir>/<file>.md`
---for a folder task); the link text is always the file name.
---@param bucket Tasks.Bucket
---@param rel string
---@param task { title: string, summary: string, outcome?: string, outcome_reason?: string }  # A task, or a plan file.
---@param date string
---@return string
local function readme_row(bucket, rel, task, date)
  -- The title is capped like the summary: one huge title must not push a README (read back with a size limit) past
  -- what `done` can still read.
  local title = task.title
  if vim.fn.strchars(title) > 200 then
    title = vim.fn.strcharpart(title, 0, 199) .. "…"
  end
  local content = cell(title)
  if task.summary ~= "" and task.summary ~= task.title then
    local summary = task.summary
    if vim.fn.strchars(summary) > 120 then
      summary = vim.fn.strcharpart(summary, 0, 119) .. "…"
    end
    content = content .. " — " .. cell(summary)
  end
  -- How it ended, when the task says so: `(date, seen: reason)`. Without an outcome the row is what it always was.
  local ended = date
  if task.outcome then
    ended = ended .. ", " .. task.outcome
    local reason = task.outcome_reason
    if reason and reason ~= "" then
      if vim.fn.strchars(reason) > 120 then
        reason = vim.fn.strcharpart(reason, 0, 119) .. "…"
      end
      ended = ended .. ": " .. cell(reason)
    end
  end
  -- The names are `YYYY-MM-DD_<slug>` with a validated slug: nothing to escape.
  local filename = rel:match("([^/]*)$")
  return ("| [`%s`](./%s/%s) | %s (%s) |"):format(filename, bucket, rel, content, ended)
end

---@see readme_row
M.readme_row = readme_row

---Add `row` to the README of a Backlog, read and written under a lock: the text the row is added to is the one on disk
---NOW, not the one a `done` read a while ago (two processes finishing different tasks of one area would both start from
---the same text and the later write would drop the other's row).
---@param path string
---@param bucket Tasks.Bucket
---@param rel string
---@param row string
---@return { state: "updated"|"unchanged", text: string }|nil result   # `text`: the README as it stands afterwards.
---@return string|nil err
function M.readme_update(path, bucket, rel, row)
  local res, err = fsio.with_lock(path, function()
    local text, rd_err = fsio.read(path)
    if not text then
      return nil, "cannot read " .. path .. ": " .. tostring(rd_err)
    end
    local fresh, changed = M.readme_add_row(text, bucket, rel, row)
    if not changed then
      return { state = "unchanged", text = text }, nil
    end
    local ok, werr = fsio.write_atomic(path, fresh)
    if not ok then
      return nil, "cannot write " .. path .. ": " .. tostring(werr)
    end
    return { state = "updated", text = fresh }, nil
  end)
  return res, err
end

---The first row into a Backlog index that does not exist yet (a new area): the file is made with a title, then the row is
---added as `readme_add_row` does. Another run that made it first is not overwritten: the row goes into theirs.
---@param path string
---@param area string
---@param bucket Tasks.Bucket
---@param rel string
---@param row string
---@return { state: "updated"|"unchanged", text: string, created: boolean }|nil result
---@return string|nil err
function M.readme_create(path, area, bucket, rel, row)
  local nl = string.char(10)
  local head = ("# %s -- Backlog"):format(area) .. nl .. nl .. "Finished work of this area." .. nl
  local text = M.readme_add_row(head, bucket, rel, row)
  local made = fsio.mkdirp(fsio.dirname(path))
  if not made then
    return nil, "cannot create " .. fsio.dirname(path)
  end
  local ok = fsio.create_exclusive(path, text)
  if ok then
    return { state = "updated", text = text, created = true }, nil
  end
  local res, err = M.readme_update(path, bucket, rel, row)
  if res then
    res.created = false
  end
  return res, err
end

---What a row of a Backlog table links to (`./TASKS/2026-10-03_x.md`), else the row itself.
---@param line string
---@return string
local function row_key(line)
  return line:match("^|%s*%[[^%]]*%]%((%./[^)]+)%)") or line
end

---@param line string
---@return boolean
local function is_separator(line)
  return line:match("^|[|:%- \t]*$") ~= nil and line:match("^|%s*:?%-%-") ~= nil
end

---The head of the index table of a `Backlog/README.md`, in the two languages of the vaults.
---@param line string
---@return boolean
local function is_index_head(line)
  local cells = line:gsub("%s", "")
  return cells == "|Datei|Inhalt|" or cells == "|File|Content|"
end

---Whether a row lists a file of this Backlog (the link in its first cell).
---@param line string
---@return boolean
local function is_index_row(line)
  local key = row_key(line)
  return key:match("^%./TASKS/") ~= nil or key:match("^%./FEATURES/") ~= nil
end

---The bucket of a heading that is nothing but `## TASKS (N)` / `## FEATURES (N)`: a heading with more words is one the
---writer of the file made, and its section is not folded into another.
---@param line string
---@return string|nil
local function index_bucket(line)
  local name, rest = line:match("^##%s+(%u+)(.*)$")
  if name ~= "TASKS" and name ~= "FEATURES" then
    return nil
  end
  rest = trim(rest)
  if rest == "" or rest:match("^%(%d*%)$") then
    return name
  end
  return nil
end

---Which lines belong to a fenced code block, the fences included.
---@param lines string[]
---@return table<integer, boolean>
local function fenced_lines(lines)
  local code, fence = {}, nil
  for i, line in ipairs(lines) do
    local mark, info = line:match("^ ? ? ?(```+)([^`]*)$")
    if not mark then
      mark, info = line:match("^ ? ? ?(~~~+)(.*)$")
    end
    if fence then
      code[i] = true
      if
        mark
        and mark:sub(1, 1) == fence:sub(1, 1)
        and #mark >= #fence
        and trim(info --[[@as string]]) == ""
      then
        fence = nil
      end
    elseif mark then
      fence, code[i] = mark, true
    end
  end
  return code
end

---@class Tasks.IndexSection
---@field heading string
---@field bucket string|nil
---@field lines string[]
---@field code table<integer, boolean>  which of `lines` are code
---@field drop boolean|nil

---@class Tasks.IndexParts
---@field rows string[]  the rows of the index table(s)
---@field at integer[]  where each of `rows` stands in the section's lines
---@field head string[]|nil  the first table head with its separator
---@field heads integer  how many table heads there are
---@field split boolean  text stands between two index tables
---@field placeholder boolean
---@field before string[]  the lines above the first table
---@field after string[]  the other lines that are no part of the index table

---Take a section apart. A table counts as the index table when it has the index head or a row that lists a file of the
---Backlog; any other table is text, as is a code block.
---@param section Tasks.IndexSection
---@return Tasks.IndexParts
local function index_parts(section)
  local lines, code = section.lines, section.code
  ---@type Tasks.IndexParts
  local parts =
    { rows = {}, at = {}, heads = 0, split = false, placeholder = false, before = {}, after = {} }
  local started, text_since = false, false
  local i = 1
  while i <= #lines do
    local last, is_index = i, false
    if not code[i] and lines[i]:sub(1, 1) == "|" then
      while last < #lines and not code[last + 1] and lines[last + 1]:sub(1, 1) == "|" do
        last = last + 1
      end
      for j = i, last do
        is_index = is_index or is_index_row(lines[j]) or is_index_head(lines[j])
      end
    end
    if is_index then
      parts.split = parts.split or text_since
      for j = i, last do
        local line = lines[j]
        if j < last and is_separator(lines[j + 1]) and not is_index_row(line) then
          parts.heads = parts.heads + 1
          parts.head = parts.head or { line, lines[j + 1] }
        elseif not is_separator(line) and not is_index_head(line) then
          parts.rows[#parts.rows + 1] = line
          parts.at[#parts.at + 1] = j
        end
      end
      started = true
    elseif not code[i] and trim(lines[i]) == "_noch leer_" then
      parts.placeholder, started = true, true
    else
      local list = started and parts.after or parts.before
      for j = i, last do
        list[#list + 1] = lines[j]
        text_since = text_since or (started and trim(lines[j]) ~= "")
      end
    end
    i = last + 1
  end
  return parts
end

---Add the lines of `block`, without the blank ones around it, to `list`, unless the same block is there already.
---@param list string[][]
---@param seen table<string, boolean>
---@param block string[]
local function add_block(list, seen, block)
  local from, to = 1, #block
  while from <= to and trim(block[from]) == "" do
    from = from + 1
  end
  while to >= from and trim(block[to]) == "" do
    to = to - 1
  end
  if from > to then
    return
  end
  local kept = vim.list_slice(block, from, to)
  local key = table.concat(kept, "\n")
  if not seen[key] then
    seen[key] = true
    list[#list + 1] = kept
  end
end

---A section that is there once, with one table: only a doubled row goes and the count is made right. A section
---without a table (a list by hand) keeps its count.
---@param section Tasks.IndexSection
---@param parts Tasks.IndexParts
---@return boolean changed
local function mend_section(section, parts)
  local had, gone, count = {}, {}, 0
  for i, row in ipairs(parts.rows) do
    local key = row_key(row)
    if had[key] then
      gone[parts.at[i]] = true
    else
      had[key] = true
      count = count + 1
    end
  end
  local changed = next(gone) ~= nil
  if changed then
    local kept = {}
    for i, line in ipairs(section.lines) do
      if not gone[i] then
        kept[#kept + 1] = line
      end
    end
    section.lines = kept
  end
  local stated = tonumber(section.heading:match("%((%d+)%)"))
  local known = #parts.rows > 0 or parts.heads > 0 or parts.placeholder
  if stated and known and stated ~= count then
    section.heading = ("## %s (%d)"):format(section.bucket, count)
    changed = true
  end
  return changed
end

---Put the rows of all sections of a bucket under its first heading, each file once, the newest first, with the right
---count. The text above and below the tables stays there (a block both sides have, once).
---@param group Tasks.IndexSection[]
---@param parts Tasks.IndexParts[]
local function fold_sections(group, parts)
  local first = group[1]
  local rows, had, head = {}, {}, nil
  local before, after, seen_before, seen_after = {}, {}, {}, {}
  for n, section in ipairs(group) do
    local p = parts[n]
    head = head or p.head
    for _, line in ipairs(p.rows) do
      local key = row_key(line)
      if not had[key] then
        had[key] = true
        rows[#rows + 1] = {
          line = line,
          day = key:match("^%./%u+/(%d%d%d%d%-%d%d%-%d%d)") or "",
          at = #rows,
        }
      end
    end
    add_block(before, seen_before, p.before)
    add_block(after, seen_after, p.after)
    section.drop = section ~= first
  end
  table.sort(rows, function(a, b)
    if a.day ~= b.day then
      return a.day > b.day
    end
    return a.at < b.at
  end)

  local lines = { "" }
  for _, block in ipairs(before) do
    vim.list_extend(lines, block)
    lines[#lines + 1] = ""
  end
  if #rows > 0 then
    vim.list_extend(lines, head or { "| Datei | Inhalt |", "|---|---|" })
    for _, r in ipairs(rows) do
      lines[#lines + 1] = r.line
    end
  else
    lines[#lines + 1] = "_noch leer_"
  end
  for _, block in ipairs(after) do
    lines[#lines + 1] = ""
    vim.list_extend(lines, block)
  end
  lines[#lines + 1] = ""
  first.heading = ("## %s (%d)"):format(first.bucket, #rows)
  first.lines = lines
end

---Bring a `Backlog/README.md` text back to one `## <bucket> (N)` section each. Git merges the file with `union`, which
---keeps the lines of both sides: two sides that each added a row and raised the count leave two headings, each with a
---part of the rows, and the same row twice. The rows of all sections of a bucket go under its first heading, each file
---once, the newest first, with the right count; the other lines of those sections stay above or below the table. Two
---table heads right after each other under one heading are folded the same way. A section that is there once keeps the
---order of its rows, only a doubled row goes and the count is made right. Code blocks, other tables, text and headings
---with more words stay as they are. The line ending and the trailing newline stay.
---@param text string
---@return string text  # the very text when there was nothing to do
---@return boolean changed
function M.readme_tidy(text)
  local eol = fsio.eol_of(text)
  local body = fsio.lf(text)
  local trailing = body:sub(-1) == "\n"
  if trailing then
    body = body:sub(1, -2)
  end

  local all = vim.split(body, "\n", { plain = true })
  local code = fenced_lines(all)
  local preamble, sections, groups, current = {}, {}, {}, nil
  for i, line in ipairs(all) do
    if not code[i] and line:match("^##?%s") then
      current = { heading = line, lines = {}, code = {}, bucket = index_bucket(line) }
      sections[#sections + 1] = current
      if current.bucket then
        groups[current.bucket] = groups[current.bucket] or {}
        table.insert(groups[current.bucket], current)
      end
    elseif current then
      current.lines[#current.lines + 1] = line
      current.code[#current.lines] = code[i]
    else
      preamble[#preamble + 1] = line
    end
  end

  local changed, folded = false, false
  for _, group in pairs(groups) do
    local parts = vim.tbl_map(index_parts, group)
    -- two heads right after each other are two sides of a merge as well; with text between the tables somebody made
    -- it that way
    if #group == 1 and (parts[1].heads <= 1 or parts[1].split) then
      changed = mend_section(group[1], parts[1]) or changed
    else
      fold_sections(group, parts)
      changed, folded = true, true
    end
  end
  if not changed then
    return text, false
  end

  local out = vim.list_extend({}, preamble)
  for _, section in ipairs(sections) do
    if not section.drop then
      out[#out + 1] = section.heading
      vim.list_extend(out, section.lines)
    end
  end
  while folded and out[#out] == "" do
    out[#out] = nil
  end
  local joined = table.concat(out, "\n") .. (trailing and "\n" or "")
  if eol == "\r\n" then
    joined = joined:gsub("\n", "\r\n")
  end
  return joined, true
end

---Add `row` to the `## <bucket> (N)` section of a `Backlog/README.md` text (brought in order first, `readme_tidy`).
---
---A section holding the `_noch leer_` placeholder gets a table instead; a
---missing section is appended. The row goes first (newest on top), the count is
---recomputed from the table, the file's line ending and its trailing newline
---are kept, and a row for the same file that is already there changes nothing.
---@param text string
---@param bucket Tasks.Bucket
---@param filename string
---@param row string
---@return string text
---@return boolean changed
function M.readme_add_row(text, bucket, filename, row)
  local given = text
  text = M.readme_tidy(text)
  local eol = fsio.eol_of(text)
  local body = fsio.lf(text)
  local trailing = body:sub(-1) == "\n"
  if trailing then
    body = body:sub(1, -2)
  end
  local lines = vim.split(body, "\n", { plain = true })
  local marker = ("(./%s/%s)"):format(bucket, filename)
  local table_head = { "| Datei | Inhalt |", "|---|---|" }

  local heading
  for i, line in ipairs(lines) do
    if line:match("^##%s+" .. bucket .. "%f[%W]") then
      heading = i
      break
    end
  end

  if not heading then
    if #lines > 0 and lines[#lines] ~= "" then
      lines[#lines + 1] = ""
    end
    lines[#lines + 1] = ("## %s (1)"):format(bucket)
    lines[#lines + 1] = ""
    lines[#lines + 1] = table_head[1]
    lines[#lines + 1] = table_head[2]
    lines[#lines + 1] = row
  else
    local last = #lines
    for i = heading + 1, #lines do
      if lines[i]:match("^##%s") then
        last = i - 1
        break
      end
    end
    local sep, placeholder
    for i = heading + 1, last do
      if lines[i]:find(marker, 1, true) then
        return text, text ~= given
      end
      if not sep and lines[i]:match("^|%s*%-%-%-") then
        sep = i
      end
      if not placeholder and trim(lines[i]) == "_noch leer_" then
        placeholder = i
      end
    end
    if sep then
      table.insert(lines, sep + 1, row)
    elseif placeholder then
      lines[placeholder] = table_head[1]
      table.insert(lines, placeholder + 1, table_head[2])
      table.insert(lines, placeholder + 2, row)
    else
      -- A section with neither a table nor the placeholder: start the table
      -- after the heading, separated by a blank line.
      table.insert(lines, heading + 1, "")
      table.insert(lines, heading + 2, table_head[1])
      table.insert(lines, heading + 3, table_head[2])
      table.insert(lines, heading + 4, row)
    end
    -- Recount the rows of that section for the heading.
    local count, from, to = 0, heading + 1, #lines
    for i = heading + 1, #lines do
      if lines[i]:match("^##%s") then
        to = i - 1
        break
      end
    end
    local after_sep = false
    for i = from, to do
      if lines[i]:match("^|%s*%-%-%-") then
        after_sep = true
      elseif after_sep and lines[i]:match("^|") then
        count = count + 1
      end
    end
    lines[heading] = ("## %s (%d)"):format(bucket, count)
  end

  local out = table.concat(lines, "\n") .. (trailing and "\n" or "")
  if eol == "\r\n" then
    out = out:gsub("\n", "\r\n")
  end
  return out, true
end

-- ── reopen ───────────────────────────────────────────────────────────────────

---Take the row of `filename` out of the `## <bucket> (N)` section of a `Backlog/README.md` text: the count is
---recomputed, and a section that has no row left goes back to the placeholder `_noch leer_`. The file's line ending and
---its trailing newline are kept; a README that has no such row changes nothing. A doubled section is made one first
---(`readme_tidy`): the row may stand below the second heading.
---@param text string
---@param bucket Tasks.Bucket
---@param filename string
---@return string text
---@return boolean changed
function M.readme_remove_row(text, bucket, filename)
  local eol = fsio.eol_of(text)
  local body = fsio.lf((M.readme_tidy(text)))
  local trailing = body:sub(-1) == "\n"
  if trailing then
    body = body:sub(1, -2)
  end
  local lines = vim.split(body, "\n", { plain = true })
  local marker = ("(./%s/%s)"):format(bucket, filename)
  local heading
  for i, line in ipairs(lines) do
    if line:match("^##%s+" .. bucket .. "%f[%W]") then
      heading = i
      break
    end
  end
  if not heading then
    return text, false
  end
  local last = #lines
  for i = heading + 1, #lines do
    if lines[i]:match("^##%s") then
      last = i - 1
      break
    end
  end
  local at
  for i = heading + 1, last do
    if lines[i]:find(marker, 1, true) and lines[i]:match("^|") then
      at = i
      break
    end
  end
  if not at then
    return text, false
  end
  table.remove(lines, at)
  last = last - 1
  -- the rows that are left
  local rows, sep = 0, nil
  for i = heading + 1, last do
    if lines[i]:match("^|%s*%-%-%-") then
      sep = i
    elseif sep and lines[i]:match("^|") then
      rows = rows + 1
    end
  end
  if rows == 0 and sep then
    -- the table head and its separator go, the placeholder comes back
    local head = sep - 1
    if head > heading and lines[head]:match("^|") then
      table.remove(lines, sep)
      lines[head] = "_noch leer_"
    else
      lines[sep] = "_noch leer_"
    end
  end
  lines[heading] = ("## %s (%d)"):format(bucket, rows)
  local out = table.concat(lines, "\n") .. (trailing and "\n" or "")
  if eol == "\r\n" then
    out = out:gsub("\n", "\r\n")
  end
  return out, true
end

---@class Tasks.ReopenOpts
---@field root? string
---@field today? string          # Sets `updated` (default: today).
---@field status? string         # The status it comes back with (default `open`).
---@field index? boolean         # Regenerate the area index (default true).
---@field relink? boolean        # Let the relative links to the task follow it back (default true; `tasks_nvim.relink`).
---@field if_match? string       # The `etag` of the finished file the caller saw.
---@field dry_run? boolean
---@field drafts? table<string, Tasks.DraftTask>   # A dry run: the tasks earlier `new` ops would create.

---Run `take` (which removes or moves the file at `path`) under the lock of that file, and only while it still holds
---`text`: what `reopen` puts into `ROADMAP/` was made of that text, so a write since then (a `set` of the CI state, the
---editor) would be dropped with the file.
---@param path string
---@param text string
---@param id string
---@param take fun(): boolean|nil, string|nil, table|nil
---@return boolean|nil ok
---@return string|nil err
---@return table|nil info
local function take_unchanged(path, text, id, take)
  return fsio.with_lock(path, function()
    local cur = fsio.read(path)
    -- gone anyway (another process took it away) is what was wanted
    if cur ~= text and (cur ~= nil or fsio.is_file(path)) then
      return nil,
        ("%s changed while it was being taken back; it was kept, try again"):format(path),
        { code = "conflict", id = id }
    end
    return take()
  end)
end

---`reopen` of a finished plan, project or learning path (`closed_kind`): the file (a folder with its assets whole)
---goes back from `Backlog/FEATURES/<date>_<slug>` to `ROADMAP/plans|projects|paths/<slug>`, `closed_kind` is dropped,
---the status is `planning` (or `doing`/`parked` when asked for), its row leaves the README of the Backlog.
---@param finished Tasks.Task
---@param kind "plan"|"project"|"path"
---@param opts Tasks.ReopenOpts
---@param root string
---@param area string
---@param slug string
---@return table|nil result
---@return string|nil err
---@return table|nil info
local function reopen_file(finished, kind, opts, root, area, slug)
  local id = area .. "/" .. slug
  local status = opts.status
  if status == nil or status == "open" then
    status = "planning"
  end
  if status == "done" or not vim.tbl_contains(require("tasks_nvim.plans").STATUSES, status) then
    return nil,
      ("a %s comes back as planning, doing or parked, not '%s'"):format(kind, tostring(status))
  end
  local today = opts.today or model.today()
  if not model.is_date(today) then
    return nil, "today is not a date (YYYY-MM-DD): " .. tostring(today)
  end
  if fsio.is_link(finished.path) then
    return nil,
      ("%s is a symbolic link or junction: it is not moved"):format(id),
      { code = "forbidden" }
  end
  local may, may_err, may_info = require("tasks_nvim.sync_guard").may_move(finished.path, id)
  if not may then
    return nil, may_err, may_info
  end
  local old_text, rd_err = fsio.read(finished.path)
  if not old_text then
    return nil, "cannot read " .. finished.path .. ": " .. tostring(rd_err)
  end
  local etag = fsio.etag(old_text)
  if opts.if_match ~= nil and etag ~= opts.if_match then
    return nil,
      ("%s changed since it was read (its version is %s, not %s)"):format(
        id,
        etag,
        tostring(opts.if_match)
      ),
      { code = "conflict", id = id, expected = opts.if_match, actual = etag }
  end
  local new_text, uerr = fm.update_text(old_text, {
    { "status", status },
    { "closed_kind", M.REMOVE },
    { "updated", today },
  })
  if not new_text then
    return nil, "cannot update " .. finished.path .. ": " .. tostring(uerr)
  end
  local target = finished.folder and vault.plan_folder_path(root, kind, area, slug)
    or vault.file_kind_path(kind, root, area, slug)
  local target_dir = fsio.dirname(target)
  local taken = fsio.is_file(vault.task_path(root, area, slug))
    or fsio.is_dir(vault.task_dir(root, area, slug))
    or fsio.is_file(vault.file_kind_path(kind, root, area, slug))
    or fsio.is_file(vault.plan_folder_path(root, kind, area, slug))
    or (finished.folder and fsio.is_dir(target_dir))
  if taken then
    return nil,
      ("there is an open task or plan of this name already: %s"):format(id),
      { code = "exists" }
  end
  local moves = { { from = finished.path, to = target } }
  if opts.relink ~= false then
    new_text = relink.rewrite(new_text, fsio.dirname(finished.path), target_dir, moves)
  end
  local result = {
    id = id,
    area = area,
    path = target,
    changed = true,
    etag_before = etag,
    etag_after = fsio.etag(new_text),
    notes = {},
  }
  if opts.dry_run then
    return result, nil
  end
  local slashed = finished.path:gsub(string.char(92), "/")
  local rel = slashed:match("/Backlog/%u+/(.+)$")
  local bucket = slashed:match("/Backlog/(%u+)/")
  if finished.folder then
    local src_dir = fsio.dirname(finished.path)
    local made, merr = fsio.mkdirp(fsio.dirname(target_dir))
    if not made then
      return nil, "cannot create " .. fsio.dirname(target_dir) .. ": " .. tostring(merr)
    end
    local moved, mverr, minfo = take_unchanged(finished.path, old_text, id, function()
      local ok, e = fsio.rename(src_dir, target_dir)
      if not ok then
        return nil, "cannot move " .. src_dir .. ": " .. tostring(e)
      end
      return true
    end)
    if not moved then
      return nil, mverr, minfo
    end
    fsio.drop_moved_lock(target_dir, vim.fs.basename(finished.path))
    local moved_file = target_dir .. "/" .. finished.path:match("([^/\\]+)$")
    local created, cerr = fsio.create_exclusive(target, new_text)
    local removed, xerr
    if created then
      removed, xerr = fsio.remove(moved_file)
    end
    if not created or not removed then
      local rolled = fsio.rename(target_dir, src_dir)
      return nil,
        ("cannot bring %s back (%s)%s"):format(
          id,
          tostring(created and xerr or cerr),
          rolled and "" or ": the folder stays at " .. target_dir
        )
    end
  else
    local made, merr = fsio.mkdirp(target_dir)
    if not made then
      return nil, "cannot create " .. target_dir .. ": " .. tostring(merr)
    end
    local created, cerr = fsio.create_exclusive(target, new_text)
    if not created then
      return nil, "cannot write " .. target .. ": " .. tostring(cerr)
    end
    local removed, xerr, xinfo = take_unchanged(finished.path, old_text, id, function()
      local ok, e = fsio.remove(finished.path)
      if not ok and fsio.is_file(finished.path) then
        return nil, ("cannot remove the finished file of %s: %s"):format(id, tostring(e))
      end
      return true
    end)
    if not removed then
      fsio.remove(target)
      return nil, xerr, xinfo
    end
  end
  local readme = vault.backlog_readme(root, area)
  if bucket and rel and fsio.is_file(readme) then
    local res, rd_err2 = fsio.with_lock(readme, function()
      local text, e = fsio.read(readme)
      if not text then
        return nil, "cannot read " .. readme .. ": " .. tostring(e)
      end
      local fresh, changed = M.readme_remove_row(text, bucket, rel)
      if not changed then
        return { changed = false }, nil
      end
      local ok, werr = fsio.write_atomic(readme, fresh)
      if not ok then
        return nil, "cannot write " .. readme .. ": " .. tostring(werr)
      end
      return { changed = true }, nil
    end)
    if not res then
      result.notes[#result.notes + 1] = "the row of the Backlog README stays: " .. tostring(rd_err2)
    end
  end
  if opts.relink ~= false then
    result.relinked = relink.follow(root, moves, { skip = { target } })
    for _, e in ipairs(result.relinked.errors) do
      result.notes[#result.notes + 1] = "a link to the file was not moved back: " .. e
    end
  end
  if opts.index ~= false then
    local _, ierr = index.write_area(area, { root = root })
    if ierr then
      result.notes[#result.notes + 1] = "the overview of the area was not written: "
        .. tostring(ierr)
    end
  end
  return result, nil
end

---Bring a finished task back: its file goes from `Backlog/<bucket>/` to `ROADMAP/tasks/`, `status` is `open` again,
---`done_in` and `remind` are dropped, and its row leaves the README of the Backlog. A task that is open already is
---`changed = false`. A task that is a folder is not moved (its pieces would need the same care as `done` takes).
---
---The order is the safe one: the open file is made first (and only when nothing is there under that name), the finished
---file goes next (the open one is taken away again when that fails), the README last (a row that stays behind is
---reported, the task is open).
---@param id string
---@param opts? Tasks.ReopenOpts
---@return { id: string, area: string, path?: string, changed: boolean, etag_before?: string, etag_after?: string, notes: string[], point?: { container: string, key: string, state: string, changed: boolean } }|nil result
---@return string|nil err
---@return table|nil info  # `{ code = "conflict"|"not_found"|"exists", ... }`
function M.reopen(id, opts)
  opts = opts or {}
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  local area, slug, id_err = vault.parse_id(id)
  if not area or not slug then
    return nil, id_err or ("expected <area>/<slug>, got " .. tostring(id))
  end
  local open = M.find_open(id, root, opts.drafts)
  if open then
    return { id = id, area = area, path = open.path, changed = false, notes = {} }, nil
  end
  local finished = scan.find_done(id, { root = root })
  if not finished then
    return nil, "no such finished task: " .. id, { code = "not_found" }
  end
  -- a closed plan, project or learning path is a file of its own kind, not a task (`closed_kind`)
  local finished_kind = require("tasks_nvim.projects").finished_kind(finished)
  if finished_kind ~= "task" then
    return reopen_file(finished, finished_kind, opts, root, area, slug)
  end
  if finished.folder then
    return nil, ("%s is a folder task: move it back by hand"):format(id)
  end
  if fsio.is_link(finished.path) then
    return nil,
      ("%s is a symbolic link or junction: it is not moved"):format(id),
      { code = "forbidden" }
  end
  local may, may_err, may_info = require("tasks_nvim.sync_guard").may_move(finished.path, id)
  if not may then
    return nil, may_err, may_info
  end
  local status = opts.status or "open"
  if not model.is_open_status(status) then
    return nil,
      ("unknown status '%s' (expected %s)"):format(
        tostring(status),
        table.concat(model.OPEN_STATUSES, ", ")
      )
  end
  local today = opts.today or model.today()
  if not model.is_date(today) then
    return nil, "today is not a date (YYYY-MM-DD): " .. tostring(today)
  end
  local old_text, rd_err = fsio.read(finished.path)
  if not old_text then
    return nil, "cannot read " .. finished.path .. ": " .. tostring(rd_err)
  end
  local etag = fsio.etag(old_text)
  if opts.if_match ~= nil and etag ~= opts.if_match then
    return nil,
      ("%s changed since it was read (its version is %s, not %s)"):format(
        id,
        etag,
        tostring(opts.if_match)
      ),
      { code = "conflict", id = id, expected = opts.if_match, actual = etag }
  end
  local reopened = {
    { "status", status },
    { "done_in", M.REMOVE },
    -- it is finished nowhere now; where it was worked on stays true
    { "finished_on", M.REMOVE },
    { "remind", M.REMOVE },
    { "remind_at", M.REMOVE },
    { "remind_to", M.REMOVE },
    { "updated", today },
  }
  if status ~= "parked" then
    -- a reason to wait belongs to `parked` only
    table.insert(reopened, 2, { "waits_for", M.REMOVE })
  end
  local new_text, uerr = fm.update_text(old_text, reopened)
  if not new_text then
    return nil, "cannot update " .. finished.path .. ": " .. tostring(uerr)
  end
  local target = vault.task_path(root, area, slug)
  if
    fsio.is_file(target)
    or fsio.is_dir(vault.task_dir(root, area, slug))
    or vault.has_plan_or_project(root, area, slug)
  then
    return nil,
      ("there is an open task or plan of this name already: %s"):format(id),
      { code = "exists" }
  end
  -- its own relative links name the same files from `ROADMAP/tasks` again (`tasks_nvim.relink`)
  local moves = { { from = finished.path, to = target } }
  if opts.relink ~= false then
    new_text = relink.rewrite(new_text, fsio.dirname(finished.path), fsio.dirname(target), moves)
  end
  local result = {
    id = id,
    area = area,
    path = target,
    changed = true,
    etag_before = etag,
    etag_after = fsio.etag(new_text),
    notes = {},
  }
  if opts.dry_run then
    return result, nil
  end

  local created, cerr = fsio.create_exclusive(target, new_text)
  if not created then
    if fsio.is_exists(cerr) then
      return nil, ("there is an open task of this name already: %s"):format(id), { code = "exists" }
    end
    return nil, "cannot write " .. target .. ": " .. tostring(cerr)
  end
  local refused_info
  local called, removed, xerr = pcall(function()
    local ok, e, info = take_unchanged(finished.path, old_text, id, function()
      return fsio.remove(finished.path)
    end)
    refused_info = info
    return ok, e
  end)
  -- a finished file that is gone anyway (another process took it away between the read and here) is what was wanted
  if (not called or not removed) and fsio.is_file(finished.path) then
    local why = tostring(called and (xerr or "unknown reason") or removed)
    if refused_info and fsio.remove(target) then
      -- another writer has the file, or wrote it since it was read: its message and code are the answer
      return nil, why, refused_info
    end
    -- two files for one task is the one state that must not stay: the open one is taken away again
    local rolled, back_ok = pcall(fsio.remove, target)
    if rolled and back_ok or not fsio.is_file(target) then
      return nil,
        ("cannot remove the finished file of %s (nothing was changed): %s"):format(id, why)
    end
    -- the open copy could not be taken away either: say so, the task is on disk twice
    return nil,
      ("cannot remove the finished file of %s, and the open copy could not be taken away again: both stay (%s and %s): %s"):format(
        id,
        finished.path,
        target,
        why
      )
  end

  -- the row of the README, under its lock; what goes wrong here leaves the task open and says so
  -- the bucket is the folder the file was in, not what its kind says now (a kind edited by hand after the finish
  -- would name the other one, and the row would stay)
  local bucket = finished.path:gsub("\\", "/"):match("/Backlog/(%u+)/[^/]+$")
  local readme = vault.backlog_readme(root, area)
  local filename = finished.path:match("([^/\\]+)$")
  if bucket and filename and fsio.is_file(readme) then
    local res, rd_err2 = fsio.with_lock(readme, function()
      local text, e = fsio.read(readme)
      if not text then
        return nil, "cannot read " .. readme .. ": " .. tostring(e)
      end
      local fresh, changed = M.readme_remove_row(text, bucket, filename)
      if not changed then
        return { changed = false }, nil
      end
      local ok, werr = fsio.write_atomic(readme, fresh)
      if not ok then
        return nil, "cannot write " .. readme .. ": " .. tostring(werr)
      end
      return { changed = true }, nil
    end)
    if not res then
      result.notes[#result.notes + 1] = "the row of the Backlog README stays: " .. tostring(rd_err2)
    end
  end
  -- the learning point the task was promoted from goes back with it: `[ ]` (or `[!]` for a reopen as blocked)
  local reparsed = fm.parse(new_text)
  local point = reparsed and reparsed.has_block and reparsed.meta.point
  if type(point) == "string" and point ~= "" then
    local res, note = mirror_point(id, point, status, { root = root, today = today })
    result.point = res
    if note then
      result.notes[#result.notes + 1] = note
    end
  end
  -- the links that followed the task into the Backlog (`done`) come back with it, and its own links
  if opts.relink ~= false then
    result.relinked = relink.follow(root, moves, { skip = { target } })
    for _, e in ipairs(result.relinked.errors) do
      result.notes[#result.notes + 1] = "a link to the task was not moved back: " .. e
    end
  end
  if opts.index ~= false then
    local _, ierr = index.write_area(area, { root = root })
    if ierr then
      result.notes[#result.notes + 1] = "the overview of the area was not written: "
        .. tostring(ierr)
    end
  end
  return result, nil
end

-- ── done ─────────────────────────────────────────────────────────────────────

---Call an `fsio` function the way a rollback needs it: never raise, answer
---`ok, err`.
---@param fn fun(...): boolean|nil, string|nil
---@param ... any
---@return boolean ok
---@return string|nil err
local function attempt(fn, ...)
  local called, ok, err = pcall(fn, ...)
  if not called then
    return false, tostring(ok)
  end
  return ok == true, err
end

---What `done` moves, for `tasks_nvim.relink`: the file, and a folder task's folder (its assets go along).
---@param from string
---@param to string
---@param src_dir? string
---@param target_dir? string
---@return Tasks.RelinkMove[]
local function done_moves(from, to, src_dir, target_dir)
  local moves = { { from = from, to = to } }
  if src_dir and target_dir then
    moves[2] = { from = src_dir, to = target_dir }
  end
  return moves
end

---@class Tasks.DoneOpts
---@field root? string
---@field done_in? string|string[]   # Commit(s) that delivered the task.
---@field commits? string|string[]    # `repo@sha` commits made for the task; added to those the task already lists.
---@field remind? string             # A date or `+<n>d` / `+<n>w`: when to look at the finished task again.
---@field outcome? string            # How it ended (`model.OUTCOMES`); nil: as the task says (none: done as meant).
---@field outcome_reason? string     # Why; required for `seen` and `not-applicable` unless the task has one already.
---@field ci? string                 # The CI state of the commits (`model.CI_STATES`); nil: the task's own `ci` stays.
---@field worked_on? string|string[]  # The machines it was worked on, beside those the task names (default: those of its claims).
---@field finished_on? string        # The machine it is finished on (default: this one).
---@field date? string               # `YYYY-MM-DD` filename prefix (default: today).
---@field today? string              # Sets `updated` (default: today).
---@field index? boolean             # Regenerate the area index (default true).
---@field relink? boolean            # Let the relative links to the task follow it (default true; `tasks_nvim.relink`).
---@field checkpoint_dir? string     # Where the safety snapshot goes.
---@field tick_steps? boolean        # Tick the open steps of the task's `## Plan` section in the finished copy (default false).
---@field if_match? string           # The `etag` of the task file the caller saw: a different file is `nil, message, { code = "conflict" }`.
---@field drafts? table<string, Tasks.DraftTask>  # `done_preview` of a dry run: the tasks earlier `new` ops would create (`done` ignores it).

---Everything `done` decides before it touches a file (so the part that writes has nothing left to validate).
---@class Tasks.DonePlan
---@field id string
---@field root string
---@field area string
---@field slug string
---@field task Tasks.Task
---@field bucket Tasks.Bucket
---@field rel string                 # Path below `Backlog/<bucket>/`.
---@field target string              # The finished file.
---@field src_dir? string            # Folder task: where the folder is now.
---@field target_dir? string         # Folder task: where it goes.
---@field resume boolean             # An earlier run died after creating `target`: this run completes it.
---@field old_text string            # The task file as read.
---@field new_text string            # What the finished file holds.
---@field readme_path string
---@field readme_old? string
---@field readme_new? string
---@field readme_row string          # The row this finish adds: `readme_update` adds it to the README as it stands THEN.
---@field readme_state "missing"|"updated"|"unchanged"
---@field steps_ticked integer        # Plan steps ticked in the finished copy.
---@field dead_links string[]         # Relative links of the task that pointed nowhere before the move (left as written).
---@field index boolean              # Regenerate the area index afterwards.
---@field outcome? string            # How the finished task ended (what the finished file says).
---@field outcome_reason? string

---What `done` did so far, for the rollback.
---@class Tasks.DoneProgress
---@field moved boolean              # The folder was renamed.
---@field removed_original boolean   # The plain task file was removed.
---@field created_target boolean     # This run created `target` (as opposed to finding another process's).
---@field readme_written? string     # The README text this run wrote (nil: it did not write the README).
---@field readme_created? boolean    # This run made the README (a new area had none): a rollback removes it again.

---The `outcome` / `outcome_reason` pairs a finish writes: none when `opts` names neither (the finish is what it was
---before outcomes existed). `seen` and `not-applicable` need a reason, from `opts` or from the task (a note made in
---advance); a reason alone completes the outcome the task has.
---@param task Tasks.Task
---@param opts Tasks.DoneOpts
---@return table[]|nil pairs
---@return string|nil err
local function done_outcome(task, opts)
  local pairs_ = {}
  if opts.outcome == nil and opts.outcome_reason == nil then
    return pairs_, nil
  end
  local reason, rerr = outcome_reason_of(opts.outcome_reason)
  if rerr then
    return nil, rerr
  end
  local outcome = opts.outcome
  if outcome == nil then
    outcome = task.outcome
    if outcome == nil then
      return nil,
        ("a reason belongs to an outcome: add --outcome=%s"):format(
          table.concat(model.OUTCOMES, "|")
        )
    end
  elseif not model.is_outcome(outcome) then
    return nil,
      ("unknown outcome '%s' (expected %s)"):format(
        tostring(outcome),
        table.concat(model.OUTCOMES, ", ")
      )
  else
    pairs_[#pairs_ + 1] = { "outcome", outcome }
  end
  local has = reason or (task.outcome_reason ~= nil and vim.trim(task.outcome_reason) ~= "")
  if model.OUTCOME_NEEDS_REASON[outcome] and not has then
    return nil,
      ("outcome %s needs a reason (--reason=...): why it ends without being done"):format(outcome)
  end
  if reason then
    pairs_[#pairs_ + 1] = { "outcome_reason", reason }
  end
  return pairs_, nil
end

---Where the task was worked on and where it is finished (`tasks_nvim.machines`), as fields to write: the finish may run
---on another machine than the work, and the claim that knows it goes with the finish.
---@param task Tasks.Task
---@param claimed string[]  # The machines of its claims (`claims.machines`).
---@param opts Tasks.DoneOpts
---@return table[]|nil pairs
---@return string|nil err
local function done_machines(task, claimed, opts)
  local machines = require("tasks_nvim.machines")
  local here = machines.here()
  local finished = here
  if opts.finished_on ~= nil then
    local name, err = machine_name(opts.finished_on)
    if not name then
      return nil, "finished_on: " .. tostring(err)
    end
    finished = name
  end
  local said
  if opts.worked_on ~= nil then
    local names, err = machines.parse(opts.worked_on)
    if not names then
      return nil, "worked_on: " .. tostring(err)
    end
    said = names
  else
    said = claimed
  end
  local worked = machines.merge(task.worked_on, said)
  -- without a claim nobody knows where the work ran: only the finish is written (`machines.of_task`, `by_finish`)
  local out = {}
  if #worked > 0 then
    out[#out + 1] = { "worked_on", worked }
  end
  if finished then
    out[#out + 1] = { "finished_on", finished }
  end
  return out, nil
end

---Validate and compute: no file is written. `nil, err` when the task cannot be finished;
---`{ already = true }` (a finished task) as the first result when there is nothing to do.
---@param id string
---@param opts Tasks.DoneOpts
---@return Tasks.DonePlan|table|nil plan
---@return string|nil err
---@return table|nil info  # `{ code = "conflict", ... }` when `opts.if_match` is not the file's version
local function plan_done(id, opts)
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  local area, slug, id_err = vault.parse_id(id)
  if not area or not slug then
    return nil, id_err or ("expected <area>/<slug>, got " .. tostring(id))
  end

  local task, find_err = M.find_open(id, root, opts.drafts)
  if not task then
    local finished = scan.find_done(id, { root = root })
    if finished then
      return { id = id, already = true, to = finished.path }, nil
    end
    -- `find_err` is "no such open task" or the more useful "exists as file and as folder".
    return nil, find_err or ("no such open task: " .. id)
  end

  local free, gerr, ginfo = claims.guard(root, id, opts)
  if not free then
    return nil, gerr, ginfo
  end
  -- the claim, read before the finish removes it: a task worked on under a claim was begun on its first day
  local held = claims.read(root, id)

  local kind = task.kind or "task"
  local bucket = vault.BUCKET_OF_KIND[kind]
  if not bucket then
    return nil,
      ("task has unknown kind '%s'; fix it first (tasks set %s kind=...)"):format(kind, id)
  end
  local today = opts.today or model.today()
  local date = opts.date or today
  if not (model.is_date(today) and model.is_date(date)) then
    return nil, "date must be YYYY-MM-DD"
  end

  -- a finished task waits for nothing
  local patch = { { "status", "done" }, { "waits_for", M.REMOVE } }
  if opts.done_in ~= nil then
    local list, lerr = string_list(opts.done_in, "done_in")
    if not list then
      return nil, lerr
    end
    if #list > 0 then
      patch[#patch + 1] = { "done_in", table.concat(list, ", ") }
    end
  end
  if opts.commits ~= nil then
    local list, cerr = string_list(opts.commits, "commits", true)
    if not list then
      return nil, cerr
    end
    -- The task's own list stays first and keeps its order; a commit named twice is listed once.
    local merged, seen = {}, {}
    for _, c in ipairs(vim.list_extend(vim.list_slice(task.commits or {}, 1), list)) do
      if not seen[c] then
        seen[c] = true
        merged[#merged + 1] = c
      end
    end
    if #merged > 0 then
      patch[#patch + 1] = { "commits", merged }
    end
  end
  if opts.ci ~= nil then
    if not model.is_ci(opts.ci) then
      return nil,
        ("unknown ci '%s' (expected %s)"):format(
          tostring(opts.ci),
          table.concat(model.CI_STATES, ", ")
        ),
        { code = "invalid_argument" }
    end
    patch[#patch + 1] = { "ci", opts.ci }
  end
  if opts.remind ~= nil then
    local remind_date, remind_err = model.resolve_remind(opts.remind, today)
    if not remind_date then
      return nil, remind_err
    end
    patch[#patch + 1] = { "remind", remind_date }
  end
  -- `started`: a claim writes no task file, so the day it began (its `since`, as a day of this machine) is written
  -- here, with the finish, when the task names none yet (a `set status=doing` or a hand may have written one)
  if held and not task.started then
    local since = claims.parse_time(held.since)
    local day = since and os.date("%Y-%m-%d", since) --[[@as string]]
    if day and model.is_date(day) and day <= date then
      patch[#patch + 1] = { "started", day }
    end
  end
  local on, merr = done_machines(task, claims.machines(root, id), opts)
  if not on then
    return nil, merr, { code = "invalid_argument" }
  end
  vim.list_extend(patch, on)
  local ended, oerr = done_outcome(task, opts)
  if not ended then
    -- a wrong word or a missing reason is the caller's (the contract answers `invalid_argument`, not `internal`)
    return nil, oerr, { code = "invalid_argument" }
  end
  for _, kv in ipairs(ended) do
    patch[#patch + 1] = kv
  end
  patch[#patch + 1] = { "updated", today }

  if not (opts.drafts and opts.drafts[task.id]) then
    local may, may_err, may_info = require("tasks_nvim.sync_guard").may_move(task.path, id)
    if not may then
      return nil, may_err, may_info
    end
  end
  local old_text, rd_err = read_open(task, opts.drafts)
  if not old_text then
    return nil, "cannot read " .. task.path .. ": " .. tostring(rd_err)
  end
  -- The caller decided on a version of this file (a preview): it is the one that is finished, or nothing is.
  if opts.if_match ~= nil then
    local etag = fsio.etag(old_text)
    if etag ~= opts.if_match then
      return nil,
        ("%s changed since it was read (its version is %s, not %s)"):format(
          id,
          etag,
          tostring(opts.if_match)
        ),
        { code = "conflict", id = id, expected = opts.if_match, actual = etag }
    end
  end
  local new_text, uerr = fm.update_text(old_text, patch)
  if not new_text then
    return nil, "cannot update " .. task.path .. ": " .. tostring(uerr)
  end
  -- The steps of the task's own plan are ticked in the text that is written as the finished copy, so the snapshot
  -- and the rollback cover them like everything else `done` writes (a dropped step stays open).
  local steps_ticked = 0
  if opts.tick_steps then
    new_text, steps_ticked = steps.tick_all(new_text)
  end

  local stem = date .. "_" .. slug
  local filename = stem .. ".md"
  local rel = task.folder and (stem .. "/" .. filename) or filename
  local target = vault.backlog_dir(root, area, bucket) .. "/" .. rel
  local src_dir = task.folder and fsio.dirname(task.path) or nil
  local target_dir = task.folder and fsio.dirname(target) or nil
  -- links that point nowhere already stay as they are (`relink.rewrite` only follows moves); `done` names them
  local dead_links = {}
  for _, l in ipairs(mdlinks.missing(new_text, fsio.dirname(task.path))) do
    dead_links[#dead_links + 1] = l.target
  end
  -- the task's own relative links name the same files from the Backlog (written once, with the rest of the text)
  if opts.relink ~= false then
    new_text = relink.rewrite(
      new_text,
      fsio.dirname(task.path),
      fsio.dirname(target),
      done_moves(task.path, target, src_dir, target_dir)
    )
  end
  local resume = false
  local existing = scan.find_done(id, { root = root })
  if existing and existing.path ~= target then
    return nil, ("a finished task with this id already exists: %s"):format(existing.path)
  end
  if task.folder then
    ---@cast target_dir string
    if fsio.is_dir(target_dir) then
      return nil, "target folder exists: " .. target_dir
    end
  elseif fsio.is_file(target) then
    local present = fsio.read(target)
    if present ~= new_text then
      return nil, "target exists with different content: " .. target
    end
    resume = true
  end

  local readme_path = vault.backlog_readme(root, area)
  -- An existing README that cannot be read is an error, not "missing": the row would silently not be added.
  local readme_old
  if fsio.is_file(readme_path) then
    local text, r_err = fsio.read(readme_path)
    if not text then
      return nil, "cannot read " .. readme_path .. ": " .. tostring(r_err)
    end
    readme_old = text
  end
  -- the row names the outcome this finish writes, not the one the open file had
  local row_task = task
  if #ended > 0 then
    row_task = vim.tbl_extend("force", {}, task)
    for _, kv in ipairs(ended) do
      row_task[kv[1]] = kv[2]
    end
  end
  local row = readme_row(bucket, rel, row_task, date)
  local readme_new, readme_state = readme_old, "missing"
  if readme_old then
    local changed
    readme_new, changed = M.readme_add_row(readme_old, bucket, rel, row)
    readme_state = changed and "updated" or "unchanged"
  end

  ---@type Tasks.DonePlan
  local plan = {
    id = id,
    root = root,
    area = area,
    slug = slug,
    task = task,
    bucket = bucket,
    rel = rel,
    target = target,
    src_dir = src_dir,
    target_dir = target_dir,
    resume = resume,
    old_text = old_text,
    new_text = new_text,
    steps_ticked = steps_ticked,
    dead_links = dead_links,
    outcome = row_task.outcome,
    outcome_reason = row_task.outcome_reason,
    readme_path = readme_path,
    readme_old = readme_old,
    readme_new = readme_new,
    readme_row = row,
    readme_state = readme_state,
    index = opts.index ~= false,
  }
  return plan, nil
end

---The files the snapshot has to hold: the finished copy (plain task), the index and the README. The task file
---itself is not part of it: restoring it from a snapshot would overwrite whatever was written to it since; it is only
---ever put back by hand, and only after `done` removed it.
---@param plan Tasks.DonePlan
---@return string[]
local function snapshot_paths(plan)
  local tracked = { vault.index_path(plan.root, plan.area) }
  if not plan.task.folder then
    tracked = { plan.target, vault.index_path(plan.root, plan.area) }
  end
  if plan.readme_old then
    tracked[#tracked + 1] = plan.readme_path
  end
  return tracked
end

---The writing part: move or create, remove the original, README, index. Every failure is `nil, err`; what was done
---so far is recorded in `progress` for `rollback_done`.
---@param plan Tasks.DonePlan
---@param progress Tasks.DoneProgress
---@return table|true|nil result
---@return string|nil err
local function execute_done(plan, progress)
  local task = plan.task
  -- Someone (the editor, another `tasks` run) may have written the task file since it was read; finishing would then
  -- drop that change. Looked at right before the original goes.
  local function changed_meanwhile()
    return fsio.read(task.path) ~= plan.old_text
  end
  local changed_msg = ("%s changed while it was being finished; nothing was changed, run done again"):format(
    task.path
  )
  if task.folder then
    local src_dir, target_dir = plan.src_dir, plan.target_dir
    ---@cast src_dir string
    ---@cast target_dir string
    if changed_meanwhile() then
      return nil, changed_msg
    end
    local made, merr = fsio.mkdirp(fsio.dirname(target_dir))
    if not made then
      return nil, "cannot create " .. fsio.dirname(target_dir) .. ": " .. tostring(merr)
    end
    local renamed, rerr2 = fsio.rename(src_dir, target_dir)
    if not renamed then
      return nil, "cannot move " .. src_dir .. ": " .. tostring(rerr2)
    end
    progress.moved = true
    local wrote, werr = fsio.write_atomic(plan.target, plan.new_text)
    if not wrote then
      return nil, "cannot write " .. plan.target .. ": " .. tostring(werr)
    end
    local old_name = target_dir .. "/" .. plan.slug .. ".md"
    -- Looked at once more right before the original goes: an edit since the check above (the folder was renamed in
    -- between) would otherwise be dropped with it. The rollback puts the folder back.
    if fsio.read(old_name) ~= plan.old_text then
      return nil, changed_msg
    end
    local removed, rm_err = fsio.remove(old_name)
    if not removed then
      return nil, "cannot remove " .. old_name .. ": " .. tostring(rm_err)
    end
  else
    if not plan.resume then
      local ok, err = fsio.create_exclusive(plan.target, plan.new_text)
      if not ok then
        return nil, "cannot create " .. plan.target .. ": " .. tostring(err)
      end
      progress.created_target = true
    end
    if changed_meanwhile() then
      return nil, changed_msg
    end
    local removed, rm_err = fsio.remove(task.path)
    if not removed then
      return nil, "cannot remove " .. task.path .. ": " .. tostring(rm_err)
    end
    progress.removed_original = true
  end
  if plan.readme_old and plan.readme_new ~= plan.readme_old then
    local res, err = M.readme_update(plan.readme_path, plan.bucket, plan.rel, plan.readme_row)
    if not res then
      return nil, tostring(err)
    end
    progress.readme_written = res.state == "updated" and res.text or nil
  end
  if not plan.readme_old then
    -- a new area has no Backlog index yet: this finish makes it, with the row
    local res, err =
      M.readme_create(plan.readme_path, plan.area, plan.bucket, plan.rel, plan.readme_row)
    if not res then
      return nil, tostring(err)
    end
    progress.readme_written = res.state == "updated" and res.text or nil
    progress.readme_created = res.created
    plan.readme_state = "updated"
  end
  if plan.index then
    local res, ierr = index.write_area(plan.area, { root = plan.root })
    if not res then
      return nil, "cannot regenerate the index: " .. tostring(ierr)
    end
    return res, nil
  end
  return true, nil
end

---Put everything back after a failed `execute_done`. What could not be undone is named in the message
---(`rollback incomplete: <path>`): a silent half state is the worst answer.
---@param plan Tasks.DonePlan
---@param cp table                 # The checkpoint of `snapshot_paths`.
---@param progress Tasks.DoneProgress
---@param err any
---@return nil
---@return string msg
local function rollback_done(plan, cp, progress, err)
  local task = plan.task
  local function forget(path)
    checkpoint.forget(cp, path)
  end

  -- The snapshot noted `target` as "did not exist". When this run never created it (`create_exclusive` answered
  -- `exists`: another process finished the same task first), the restore would delete THEIR finished copy and the
  -- task would be gone from the working tree. Nothing else was written by this run either (the finished copy comes
  -- first), so the README and the index of the snapshot are stale too: put back over THEIR rows they would undo them.
  if not task.folder and not plan.resume and not progress.created_target then
    for i = #cp.entries, 1, -1 do
      forget(cp.entries[i].path)
    end
  end
  -- The README goes back only when it still is exactly what this run wrote: another process may have added its row
  -- since, and a restore of the old snapshot would take it away again.
  -- A README that merged ANOTHER run's row in (what was written is not what this finish planned) is theirs too.
  if
    progress.readme_written == nil
    or progress.readme_written ~= plan.readme_new
    or fsio.read(plan.readme_path) ~= progress.readme_written
  then
    forget(plan.readme_path)
  end
  local stuck = {}
  -- a README this run made goes again, unless someone wrote into it since
  if progress.readme_created and fsio.read(plan.readme_path) == progress.readme_written then
    local gone, g_err = attempt(fsio.remove, plan.readme_path)
    if not gone and fsio.is_file(plan.readme_path) then
      stuck[#stuck + 1] = ("%s (cannot remove it: %s)"):format(plan.readme_path, tostring(g_err))
    end
  end
  if progress.moved then
    local src_dir, target_dir = plan.src_dir, plan.target_dir
    ---@cast src_dir string
    ---@cast target_dir string
    -- Put the folder back exactly as it was: old file name, old text. The finished copy goes only after the original
    -- is back: until then it may be the only holder of the text.
    local old_name = target_dir .. "/" .. plan.slug .. ".md"
    -- Still there (the failure came before it was removed): it holds the original, maybe newer than `old_text` --
    -- never overwrite it. Only a removed one is written back.
    local wrote, w_err = true, nil
    if not fsio.is_file(old_name) then
      wrote, w_err = attempt(fsio.write_atomic, old_name, plan.old_text)
    end
    if wrote then
      local dropped, d_err = attempt(fsio.remove, plan.target)
      if not dropped and fsio.is_file(plan.target) then
        stuck[#stuck + 1] = ("%s (cannot remove the finished copy: %s)"):format(
          plan.target,
          tostring(d_err)
        )
      end
      local back, b_err = attempt(fsio.rename, target_dir, src_dir)
      if not back then
        stuck[#stuck + 1] = ("%s (cannot move it back to %s: %s)"):format(
          target_dir,
          src_dir,
          tostring(b_err)
        )
      end
    else
      stuck[#stuck + 1] = ("%s (cannot restore %s: %s)"):format(
        target_dir,
        old_name,
        tostring(w_err)
      )
    end
  end
  if progress.removed_original then
    -- Back before the finished copy is dropped (the snapshot restore below deletes it). A file that exists again was
    -- written by someone since: theirs stays.
    local back, b_err = attempt(fsio.create_exclusive, task.path, plan.old_text)
    if not back and not fsio.is_file(task.path) then
      stuck[#stuck + 1] = ("%s (cannot restore it: %s; the finished copy %s holds the text)"):format(
        task.path,
        tostring(b_err),
        plan.target
      )
      -- `target` is now the only holder of the text: the restore must not delete it.
      forget(plan.target)
    end
  end
  local _, restore_errors = checkpoint.restore(cp)
  checkpoint.discard(cp)
  for _, e in ipairs(restore_errors) do
    stuck[#stuck + 1] = e.path
  end
  local msg = tostring(err)
  if #stuck > 0 then
    msg = msg .. " (rollback incomplete: " .. table.concat(stuck, ", ") .. ")"
  end
  return nil, msg
end

---Finish an open task (rule R6): set `status: done` and `done_in`, move the
---file to `Backlog/FEATURES` (feature, idea, research) or `Backlog/TASKS` (task,
---bug) as `YYYY-MM-DD_<slug>.md`, add its row to that `Backlog/README.md`, and
---regenerate the area index. A folder task moves as a whole, to
---`YYYY-MM-DD_<slug>/YYYY-MM-DD_<slug>.md`; a failure puts the folder back.
---
---Three steps, each its own function: `plan_done` validates and computes (nothing is written),
---`execute_done` writes, `rollback_done` undoes what a failed write did. The finished copy, the README and the index
---are snapshotted first; if any step fails they are restored byte-exact. The task file is not part of the snapshot (a
---restore would overwrite what was written to it meanwhile): when it changed since it was read, `done` stops before
---removing it; when it was already removed it is written back from the text read at the start. What cannot be undone
---is named in the error as `rollback incomplete: <path>`. A task that is already finished answers `already = true` and
---changes nothing; if an earlier run died between creating the Backlog file and deleting the old one, this run
---completes it.
---@param id string
---@param opts? Tasks.DoneOpts
---@return table|nil result
---@return string|nil err
---@return table|nil info  # `{ code = "conflict", ... }` when `opts.if_match` is not the file's version
function M.done(id, opts)
  -- a draft is not a file: only a preview may look at one
  opts = vim.tbl_extend("force", {}, opts or {})
  opts.drafts = nil
  -- While git rewrites the tree (a pull with an autostash of another session) the task file holds HEAD's text, and
  -- the changes come back after the finish: one task in two places. Wait for git, or finish nothing.
  local vroot = vault.root(opts)
  if vroot then
    local what, where = gitbusy.wait(vroot, opts)
    if what then
      ---@cast where string
      return nil, gitbusy.message(what, where), { code = "locked", retryable = true }
    end
  end
  local plan, perr, pinfo = plan_done(id, opts)
  if not plan then
    return nil, perr, pinfo
  end
  if plan.already then
    return plan, nil
  end
  ---@cast plan Tasks.DonePlan

  local cp, cerr = checkpoint.create(snapshot_paths(plan), { dir = opts.checkpoint_dir })
  if not cp then
    return nil, "cannot snapshot before moving: " .. tostring(cerr)
  end

  ---@type Tasks.DoneProgress
  local progress = { moved = false, removed_original = false, created_target = false }
  -- Under the lock of the task file, as `set` writes it: without it a writer that has passed its own last look at the
  -- file would rename its new text back into `ROADMAP/` after the original is gone (both report success).
  local started = false
  local res, err, linfo = fsio.with_lock(plan.task.path, function()
    started = true
    local ok, r, e = pcall(execute_done, plan, progress)
    if not ok then
      r, e = nil, tostring(r)
    end
    if not r then
      return rollback_done(plan, cp, progress, e)
    end
    return r
  end)
  if not res then
    if not started then
      checkpoint.discard(cp)
    end
    return nil, err, linfo
  end
  if plan.task.folder then
    fsio.drop_moved_lock(plan.target_dir, plan.slug .. ".md")
  end
  checkpoint.discard(cp)
  -- a finished task has no claim (the file is in the Backlog now)
  claims.remove(plan.root, id)
  -- the relative links to the task (and the task's own) follow it into the Backlog; `reopen` takes them back
  local relinked
  if opts.relink ~= false then
    relinked = relink.follow(
      plan.root,
      done_moves(plan.task.path, plan.target, plan.src_dir, plan.target_dir),
      { skip = { plan.target } }
    )
  end

  -- git may have started while the task was finished (after the look above): then the text read may be HEAD's, and
  -- the autostash writes the open file back once git is done. Wait for that, and say so when it happened.
  local git_seen = gitbusy.busy(plan.root)
  local git_still, came_back
  if git_seen then
    git_still = gitbusy.wait(plan.root, opts)
  end
  local open_path = plan.task.folder and plan.src_dir or plan.task.path
  if open_path and fsio.stat(open_path) then
    came_back = open_path
  end

  return {
    id = id,
    area = plan.area,
    from = plan.task.path,
    to = plan.target,
    bucket = plan.bucket,
    resumed = plan.resume,
    steps_ticked = plan.steps_ticked,
    plan_id = plan.task.plan,
    project_id = plan.task.project,
    readme = plan.readme_state,
    outcome = plan.outcome,
    outcome_reason = plan.outcome_reason,
    index = type(res) == "table" and res or nil,
    came_back = came_back,
    git_seen = git_seen,
    git_busy = git_still,
    relinked = relinked,
    dead_links = plan.dead_links,
  },
    nil
end

-- ── done_preview and the confirm token ───────────────────────────────────────

---The token that says "I looked at this version of this task and want it finished": `done-` and the 16 hex digits of
---its `etag`, then six digits that bind it to the id. Nobody keeps a secret here (the engine is stateless between
---calls): the token is what a front end gets from `done_preview` and must hand back to `done`, so finishing is a
---deliberate second step on the version that was shown, never a reflex. A host that needs authorisation adds its own.
---@param id string
---@param etag string  # `sha256:` and 16 hex digits
---@return string
function M.confirm_token(id, etag)
  local hex = etag:match("^sha256:(%x+)$") or etag
  return ("done-%s-%s"):format(hex, fsio.sha256("done\0" .. id .. "\0" .. hex):sub(1, 6))
end

---The `etag` a confirm token was made for, or `nil` when it is not a token for `id`.
---@param id string
---@param token any
---@return string|nil etag  # `sha256:` and 16 hex digits
function M.confirm_etag(id, token)
  if type(token) ~= "string" then
    return nil
  end
  local hex, mac = token:match("^done%-(%x+)%-(%x+)$")
  if not hex or #hex ~= 16 or mac ~= fsio.sha256("done\0" .. id .. "\0" .. hex):sub(1, 6) then
    return nil
  end
  return "sha256:" .. hex
end

---@class Tasks.DonePreview
---@field id string
---@field already? boolean           # The task is finished already: there is nothing to confirm.
---@field area? string
---@field bucket? string
---@field from? string               # The task file now.
---@field to string                  # Where the finished file goes (or is).
---@field resumed? boolean
---@field steps_ticked? integer
---@field dead_links? string[]       # Relative links of the task that pointed nowhere before the move (left as written).
---@field readme? string             # `missing`, `updated` or `unchanged`: what happens to the Backlog README.
---@field readme_row? string
---@field plan_id? string
---@field project_id? string       # The project the task belongs to directly (`project:`), not through a plan.
---@field outcome? string            # How the task ends (`model.OUTCOMES`); nil: done as meant.
---@field outcome_reason? string
---@field etag? string               # The version of the task file this preview is about.
---@field confirm? string            # Hand this to `done` to finish exactly that version.

---What `done` would do, worked out the way it will do it, with nothing written: the target path, the README row, the
---steps it ticks, and a `confirm` token for the version of the file that was read. `nil, err` when the task cannot be
---finished (the same reasons `done` has).
---@param id string
---@param opts? Tasks.DoneOpts
---@return Tasks.DonePreview|nil preview
---@return string|nil err
---@return table|nil info
function M.done_preview(id, opts)
  opts = vim.tbl_extend("force", { tick_steps = true }, opts or {})
  local plan, err, info = plan_done(id, opts)
  if not plan then
    return nil, err, info
  end
  if plan.already then
    return { id = id, already = true, to = plan.to }, nil
  end
  ---@cast plan Tasks.DonePlan
  local etag = fsio.etag(plan.old_text)
  return {
    id = id,
    area = plan.area,
    bucket = plan.bucket,
    from = plan.task.path,
    to = plan.target,
    resumed = plan.resume,
    steps_ticked = plan.steps_ticked,
    readme = plan.readme_state,
    readme_row = plan.readme_row,
    plan_id = plan.task.plan,
    project_id = plan.task.project,
    outcome = plan.outcome,
    outcome_reason = plan.outcome_reason,
    etag = etag,
    confirm = M.confirm_token(id, etag),
  },
    nil
end

-- ── folder tasks: folderize and attach ───────────────────────────────────────

---Image extensions an attached file gets `![]()` for.
---@type table<string, boolean>
local IMAGE_EXT =
  { png = true, jpg = true, jpeg = true, gif = true, webp = true, svg = true, bmp = true }

---Folder inside a folder task that `attach` puts files in.
M.ASSETS_DIR = "assets"

---The folder below `assets/` for each kind of asset: a video, an image, a screenshot. An asset without a kind lies in
---`assets/` itself. A `badge` is the picture of a level of a learning path (`tasks_nvim.lernlevel` reads it from
---`assets/badges/` only).
---@type table<string, string>
M.ASSET_KIND_DIRS = {
  badge = "badges",
  video = "videos",
  image = "images",
  screenshot = "screenshots",
  audio = "audio",
  board = "boards",
  transcript = "transcripts",
}

---What `kind` may be, for a message.
M.ASSET_KINDS_TEXT = "'video', 'image', 'screenshot', 'audio', 'board', 'transcript' or 'badge'"

---The extensions a badge may have: the pictures `tasks_nvim.lernlevel` takes as the badge of a level.
---@type table<string, true>
M.BADGE_EXT = { png = true, jpg = true, jpeg = true, webp = true, svg = true }

---Whether `name` may be the file of a badge: a picture by its extension (`M.BADGE_EXT`, any case).
---@param name any
---@return boolean
function M.is_badge_name(name)
  local ext = type(name) == "string" and name:match("%.(%w+)$") or nil
  return ext ~= nil and M.BADGE_EXT[ext:lower()] == true
end

---The folder of an asset below the task folder: `assets`, or `assets/<folder of the kind>`.
---@param kind any  # nil: no kind
---@return string|nil dir
---@return string|nil err  # `kind` is none of the kinds
function M.asset_dir(kind)
  if kind == nil then
    return M.ASSETS_DIR, nil
  end
  local sub = type(kind) == "string" and M.ASSET_KIND_DIRS[kind] or nil
  if not sub then
    return nil, "asset kind must be " .. M.ASSET_KINDS_TEXT
  end
  return M.ASSETS_DIR .. "/" .. sub, nil
end

---Move a plain task file into its own folder: `tasks/<slug>.md` becomes
---`tasks/<slug>/<slug>.md`. A plan or project file (`file_kind`) the same way below `plans/` or `projects/`, a meeting
---below `MEETINGS/`, a contact below `CONTACTS/`. A folder that is there already is never taken over.
---The file lies one folder deeper afterwards, so every relative link of its text gains a `../` (`mdlinks.shift`) and
---still names the same file. All of it happens under the lock of the plain file: a change another writer makes at the
---same moment is in the text that moves, or that writer finds the file gone.
---@param root string
---@param task Tasks.Task|{ area: string, slug: string, path: string, file_kind?: "plan"|"project"|"path"|"meeting"|"contact"|"checklist" }
---@return string|nil path  the new task file
---@return string|nil err
---@return string|nil original  # the text before its links moved (nil: no link changed), for `undo_folder`
local function to_folder(root, task)
  local dest
  if task.file_kind == "meeting" then
    dest = vault.meetings_dir(root, task.area) .. "/" .. task.slug .. "/" .. task.slug .. ".md"
  elseif task.file_kind == "contact" then
    dest = vault.contacts_dir(root, task.area) .. "/" .. task.slug .. "/" .. task.slug .. ".md"
  elseif task.file_kind == "checklist" then
    dest = task.folder_path
  elseif task.file_kind then
    dest = vault.plan_folder_path(root, task.file_kind, task.area, task.slug)
  else
    dest = vault.folder_task_path(root, task.area, task.slug)
  end
  local dir = fsio.dirname(dest)
  local may, may_err =
    require("tasks_nvim.sync_guard").may_move(task.path, task.area .. "/" .. task.slug)
  if not may then
    return nil, may_err
  end
  return fsio.with_lock(task.path, function()
    if fsio.is_dir(dir) then
      return nil, "folder already exists: " .. dir
    end
    if not fsio.is_file(task.path) then
      -- another writer had the lock first and took the file away
      return nil,
        ("%s/%s was deleted meanwhile: nothing changed"):format(
          tostring(task.area),
          tostring(task.slug)
        )
    end
    local made, merr = fsio.mkdirp(dir)
    if not made then
      return nil, "cannot create " .. dir .. ": " .. tostring(merr)
    end
    local text, read_err = fsio.read(task.path)
    if not text then
      pcall((vim.uv or vim.loop).fs_rmdir, dir)
      return nil, "cannot read " .. task.path .. ": " .. tostring(read_err)
    end
    local shifted, changed = mdlinks.shift(text)
    local moved, rerr = fsio.rename(task.path, dest)
    if not moved then
      pcall((vim.uv or vim.loop).fs_rmdir, dir)
      return nil, "cannot move " .. task.path .. ": " .. tostring(rerr)
    end
    if changed == 0 then
      return dest, nil, nil
    end
    local wrote, werr = fsio.write_atomic(dest, shifted)
    if not wrote then
      -- links one level too high are worse than no folder: put the file back as it was
      if fsio.rename(dest, task.path) then
        pcall((vim.uv or vim.loop).fs_rmdir, dir)
        return nil, "cannot rewrite the links of " .. dest .. ": " .. tostring(werr)
      end
      return nil,
        ("cannot rewrite the links of %s (%s); it stays there with links one folder too high"):format(
          dest,
          tostring(werr)
        )
    end
    return dest, nil, text
  end)
end

---Undo `to_folder` after a failed `attach`: the task file goes back to
---`tasks/<slug>.md` and the folder `to_folder` made a moment ago is removed. The
---half-copied `asset` and the then empty `assets/` go first; `rmdir` only takes
---empty folders, so anything else that has appeared in there is never touched.
---@param plain string        the path the task had before
---@param folder_file string  the path `to_folder` gave it
---@param asset string        the file the failed copy may have left behind
---@param asset_dir string    the folder of the asset below the task folder (`assets`, `assets/videos`)
---@param original? string    the text before `to_folder` moved its links (nil: it changed none)
---@return boolean ok
---@return string|nil err
local function undo_folder(plain, folder_file, asset, asset_dir, original)
  local dir = fsio.dirname(folder_file)
  local uv = vim.uv or vim.loop
  if fsio.is_file(asset) then
    pcall(fsio.remove, asset)
  end
  if asset_dir ~= M.ASSETS_DIR then
    pcall(uv.fs_rmdir, dir .. "/" .. asset_dir)
  end
  pcall(uv.fs_rmdir, dir .. "/" .. M.ASSETS_DIR)
  -- the links go back first: back at its old depth, the shifted text would point one folder too high
  if original then
    -- somebody changed the file since the conversion: `original` would take that change away
    if fsio.read(folder_file) ~= (mdlinks.shift(original)) then
      return false, "the file was changed meanwhile"
    end
    local wrote, werr = fsio.write_atomic(folder_file, original)
    if not wrote then
      return false, werr
    end
  end
  local moved, err = fsio.rename(folder_file, plain)
  if not moved then
    return false, err
  end
  pcall(uv.fs_rmdir, dir)
  return true, nil
end

---Turn an open task into a folder task so assets can be attached. A task that
---already is one is left alone (`changed = false`). An open plan or project file, a learning path, a meeting and a
---contact are turned into their folder form the same way (`plans/<slug>/<slug>.md`, `CONTACTS/<slug>/<slug>.md`).
---@param id string
---@param opts? { root?: string, index?: boolean }
---@return { id: string, path: string, changed: boolean, index?: Tasks.IndexResult, index_err?: string }|nil result
---@return string|nil err
function M.folderize(id, opts)
  opts = opts or {}
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  local task, ferr = M.attach_target(id, root)
  if not task then
    return nil, ferr
  end
  if task.folder then
    return { id = task.id, path = task.path, changed = false }, nil
  end
  -- a claim holds a task; plans and projects are not claimed
  if not task.file_kind then
    local free, gerr, ginfo = claims.guard(root, task.id, opts)
    if not free then
      return nil, gerr, ginfo
    end
  end
  local dest, err = to_folder(root, task)
  if not dest then
    return nil, err
  end
  local result = { id = task.id, path = dest, changed = true }
  -- the file's own links moved with it (`to_folder`); the links of other files to it follow now
  if opts.relink ~= false then
    result.relinked = relink.follow(root, { { from = task.path, to = dest } }, { skip = { dest } })
  end
  if opts.index ~= false and task.file_kind ~= "checklist" then
    result.index, result.index_err = index.write_area(task.area, { root = root })
  end
  return result, nil
end

---A file name that is safe inside `assets/`: spaces become hyphens; letters,
---digits, `_`, `.`, `-` and non-ASCII bytes stay; no separators, no `..`.
---@param name any
---@return string|nil name
---@return string|nil err
local function asset_name(name)
  if type(name) ~= "string" then
    return nil, "asset name must be text"
  end
  local n = trim(name):gsub("%s+", "-")
  if n == "" then
    return nil, "asset name is empty"
  end
  -- Bytes 128-255 pass (non-ASCII letters), but not the C1 controls (`\194\128`..`\194\159`: CSI and OSC for
  -- terminals that act on them): the name goes into the Markdown link and the file system as it is.
  if
    n:find("..", 1, true)
    or n:find("\194[\128-\159]")
    or not n:match("^[%w_\128-\255][%w_.%-\128-\255]*$")
  then
    return nil, "asset name may only use letters, digits, _ . - (got '" .. n .. "'; pass --name=)"
  end
  -- Windows drops a trailing dot, so the link would name a file that is not there.
  if n:sub(-1) == "." then
    return nil, "asset name must not end with a dot (got '" .. n .. "'; pass --name=)"
  end
  -- `nul` and friends are devices there: the "copy" would succeed and store nothing.
  if vault.is_reserved_name(n) then
    return nil, ("asset name '%s' is a reserved Windows device name (pass --name=)"):format(n)
  end
  return n, nil
end

---The name an asset gets for `name` (trimmed, blanks as `-`), or nil and why it is not a name an asset may have.
M.asset_name = asset_name

---Copy a file into a task's `assets/` folder and give back the Markdown to link
---it. A plain task file becomes a folder task first. `id` may name an open plan or project file, a learning path, a
---meeting or a contact, too: it becomes its folder form (`plans/<slug>/<slug>.md`) and the asset lies in `assets/`
---there. `opts.name` renames the
---copy; an asset of that name that already exists is an error, never replaced.
---`opts.kind` (`video`, `image`, `screenshot`) puts the copy into the folder of its kind below `assets/`
---(`assets/videos/`, `assets/images/`, `assets/screenshots/`); without it the copy lies in `assets/` itself.
---@param id string
---@param src string                 # The file to attach.
---@param opts? { root?: string, today?: string, name?: string, kind?: string, index?: boolean }
---@return { id: string, path: string, asset: string, rel: string, link: string, folderized: boolean, relinked?: table, updated_err?: string, index?: Tasks.IndexResult, index_err?: string }|nil result
---@return string|nil err
function M.attach(id, src, opts)
  opts = opts or {}
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  if type(src) ~= "string" or src == "" then
    return nil, "attach needs a file"
  end
  src = fsio.norm(src)
  if not fsio.is_file(src) then
    return nil, "not a file: " .. src
  end
  local name, nerr = asset_name(opts.name or (src:match("([^/]*)$") or src))
  if not name then
    return nil, nerr
  end
  local asset_dir, kerr = M.asset_dir(opts.kind)
  if not asset_dir then
    return nil, kerr
  end
  local today = opts.today or model.today()
  if not model.is_date(today) then
    return nil, "today is not a date (YYYY-MM-DD): " .. tostring(today)
  end
  local task, ferr = M.attach_target(id, root)
  if not task then
    return nil, ferr
  end
  -- a claim holds a task; plans and projects are not claimed
  if not task.file_kind then
    local free, gerr, ginfo = claims.guard(root, task.id, opts)
    if not free then
      return nil, gerr, ginfo
    end
  end

  local path, folderized, original = task.path, false, nil
  if not task.folder then
    local dest, err, before = to_folder(root, task)
    if not dest then
      return nil, err
    end
    path, folderized, original = dest, true, before
  end
  local asset = fsio.dirname(path) .. "/" .. asset_dir .. "/" .. name
  -- The copy and the `updated` bump happen under the lock of the task file, the lock `delete` takes: a delete either
  -- waits for the attach or has taken the task before it, and then nothing is copied (never files without a task).
  local copied, cerr, gone, bumped, bump_err = false, nil, false, false, nil
  local today_patch = { { "updated", today } }
  local locked, lerr = fsio.with_lock(path, function()
    if not fsio.is_file(path) then
      gone = true
      return true
    end
    copied, cerr = fsio.copy_whole(src, asset)
    if copied then
      bumped, bump_err = fsio.update_frontmatter(path, today_patch)
    end
    return true
  end)
  if gone then
    -- the lock made the folder again; it holds nothing now
    pcall((vim.uv or vim.loop).fs_rmdir, fsio.dirname(path))
    return nil, ("%s was deleted meanwhile: nothing attached"):format(task.id)
  end
  if not locked then
    copied, cerr = false, "cannot lock " .. path .. ": " .. tostring(lerr)
  end
  if not copied then
    local why = fsio.is_copy_exists(cerr) and ("asset exists: " .. asset .. " (pass --name=)")
      or ("cannot copy to " .. asset .. ": " .. tostring(cerr))
    if not folderized then
      return nil, why
    end
    -- The conversion was only a means to an end: a failed attach leaves the task as it was.
    local undone, uerr = undo_folder(task.path, path, asset, asset_dir, original)
    if undone then
      return nil, why
    end
    -- It stays a folder task, so keep the index true to what is on disk.
    if opts.index ~= false and task.file_kind ~= "checklist" then
      index.write_area(task.area, { root = root })
    end
    return nil,
      ("%s (the task was turned into a folder task; moving it back failed: %s)"):format(
        why,
        tostring(uerr)
      )
  end

  local rel = asset_dir .. "/" .. name
  local ext = name:match("%.([%w]+)$")
  local is_image = ext ~= nil and IMAGE_EXT[ext:lower()] == true
  local link = (is_image and "![%s](%s)" or "[%s](%s)"):format(name, rel)
  -- The asset is copied and the link is valid; only the `updated` bump can have failed (a locked file, say). It is
  -- reported in the result instead of being dropped.
  if not bumped then
    bump_err = tostring(bump_err)
    if task.file_kind == "contact" then
      -- the parser quotes the line it stumbles on: no mail address and no number of a contact in a message
      bump_err = require("tasks_nvim.contacts").scrub(bump_err)
    end
  end

  local result = {
    id = task.id,
    path = path,
    asset = asset,
    rel = rel,
    link = link,
    folderized = folderized,
    updated_err = (not bumped) and bump_err or nil,
  }
  -- only now that the folder stays: the links of other files to the plain file follow it
  if folderized and opts.relink ~= false then
    result.relinked = relink.follow(root, { { from = task.path, to = path } }, { skip = { path } })
  end
  if opts.index ~= false and task.file_kind ~= "checklist" then
    result.index, result.index_err = index.write_area(task.area, { root = root })
  end
  return result, nil
end

---Delete the open task `id`: its file, or its folder form whole with the attachments. Made to take back a task just
---made (`new`, then `attach`) when a later step of the caller failed, so `opts.if_match` is required: only the version
---the caller knows goes. Checked under the lock of the task file, as `set` checks (`precondition`: the version, a claim
---of somebody else). A link as the file or anywhere in the folder is `forbidden` and nothing is deleted. The task file
---goes last: a delete that stops half way leaves a task with fewer files, never files without a task. What other tasks
---say about it (`blocked_by`, `after`, links) stays; `check` names it.
---@param id string
---@param opts { root?: string, if_match: string, dry_run?: boolean, drafts?: table<string, Tasks.DraftTask>, index?: boolean }
---@return { id: string, area: string, path: string, folder: boolean, etag_before: string, index?: Tasks.IndexResult, index_err?: string }|nil result
---@return string|nil err
---@return table|nil info  # `{ code = "invalid_argument"|"not_found"|"conflict"|"forbidden"|"locked"|"lock_stuck"|"io" }`
function M.delete(id, opts)
  opts = opts or {}
  if type(opts.if_match) ~= "string" or opts.if_match == "" then
    return nil,
      "deleting a task needs if_match: the version that may go",
      { code = "invalid_argument" }
  end
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  local task, ferr = M.find_open(id, root, opts.drafts)
  if not task then
    return nil, ferr or ("no open task " .. tostring(id)), { code = "not_found" }
  end
  local draft = opts.drafts and opts.drafts[task.id]
  if not draft and fsio.is_link(task.path) then
    return nil,
      ("%s is a symbolic link or junction: it is not deleted"):format(task.id),
      { code = "forbidden" }
  end
  local dir = task.folder and fsio.dirname(task.path) or nil
  if dir and not draft and fsio.is_link(dir) then
    return nil,
      ("the folder of %s is a link: it is not deleted"):format(task.id),
      { code = "forbidden" }
  end
  if not draft then
    local may, may_err, may_info = require("tasks_nvim.sync_guard").may_move(task.path, task.id)
    if not may then
      return nil, may_err, may_info
    end
  end
  local text, rd_err = read_open(task, opts.drafts)
  if not text then
    return nil, "cannot read " .. task.path .. ": " .. tostring(rd_err)
  end
  local cerr, cinfo = precondition(task, text, { root = root, if_match = opts.if_match })
  if cerr then
    return nil, cerr, cinfo
  end
  local result = {
    id = task.id,
    area = task.area,
    path = task.path,
    folder = task.folder == true,
    etag_before = fsio.etag(text),
  }
  local own = vim.fs.basename(task.path)
  local checklist = require("tasks_nvim.checklist")
  if opts.dry_run or draft then
    if dir and not draft and not checklist.tree_of(dir, own) then
      return nil,
        ("the folder of %s holds a link: it is not deleted"):format(task.id),
        { code = "forbidden" }
    end
    return result, nil
  end
  local ok, werr, winfo = fsio.with_lock(task.path, function()
    local cur, curerr = fsio.read(task.path)
    if not cur then
      return nil, "cannot read " .. task.path .. ": " .. tostring(curerr)
    end
    local e, info = precondition(task, cur, { root = root, if_match = opts.if_match })
    if e then
      return nil, e, info
    end
    result.etag_before = fsio.etag(cur)
    if dir then
      local tree = checklist.tree_of(dir, own)
      if not tree then
        return nil,
          ("the folder of %s holds a link: it is not deleted"):format(task.id),
          { code = "forbidden" }
      end
      -- the files first (the folders below go once the lock file is gone), the task file last
      for _, item in ipairs(tree) do
        if not item.dir and fsio.norm(item.path) ~= fsio.norm(task.path) then
          local done, derr = fsio.remove(item.path)
          if not done then
            return nil,
              ("cannot delete a file of %s: %s"):format(task.id, tostring(derr)),
              { code = "io" }
          end
        end
      end
    end
    local removed, derr = fsio.remove(task.path)
    if not removed then
      return nil, ("cannot delete %s: %s"):format(task.id, tostring(derr)), { code = "io" }
    end
    return true
  end)
  if not ok then
    if winfo and winfo.code then
      return nil, werr, winfo
    end
    return nil, "cannot delete " .. task.path .. ": " .. tostring(werr), { code = "io" }
  end
  -- a deleted task has no claim: a task made again with the same id is not held by the old one
  claims.remove(root, task.id)
  if dir then
    -- the folders below, deepest first, then the folder of the task (its lock file went with the lock)
    local uv = vim.uv or vim.loop
    for _, item in ipairs(checklist.tree_of(dir, own) or {}) do
      if item.dir then
        uv.fs_rmdir(item.path)
      end
    end
    uv.fs_rmdir(dir)
  end
  if opts.index ~= false then
    result.index, result.index_err = index.write_area(task.area, { root = root })
  end
  return result, nil
end

return M
