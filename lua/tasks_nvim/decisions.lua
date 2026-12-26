---@module 'tasks_nvim.decisions'
-- @scans-data: lists the decision folders of the vault
---The decisions an AI session made in somebody's place, kept to be gone through later: one file per decision at
---`<area>/ROADMAP/decisions/<YYYY-MM-DD>_<slug>.md`, no index beside them. The id is `<area>/dec/<file name>`.
---
---   ---
---   title: Which format
---   decided: 2026-12-26T18:00:00+01:00
---   by: orch-w16-engine
---   chosen: 1                  # what the session did (1-based option)
---   weight: normal             # important | normal
---   reversible: true
---   status: open               # open | ok | other
---   ---
---
---   ## Kontext
---   Why.
---
---   ## Offene Fragen           (the question format of a task, `tasks_nvim.questions`)
---   ### The question? [q1]
---   - [ ] One option
---         What it means for the person.
---   - [ ] Another one
---
---   ## Antwort                 (free text of the person)
---
---The tick is the person's answer alone; what the session chose stands in `chosen`. An answer never undoes anything:
---one that differs from `chosen` leaves a follow-up (a dated note on the open task named in `task`, else a new task).
---A decision never grants a permission, a deletion or a release: it records what was done, and what is said about it.
---
---Every text is foreign input: no control character, limited length, no line that would read as a heading, a checkbox or
---a fence.

local fm = require("lib.nvim.markdown.frontmatter")
local fsio = require("tasks_nvim.fsio")
local questions = require("tasks_nvim.questions")
local vault = require("tasks_nvim.vault")

local M = {}

M.FOLDER = "decisions"
M.LIMITS = {
  title = 120,
  question = 300,
  option = 200,
  effect = 200,
  why = 2000,
  answer = 2000,
  options = 6,
}
M.WEIGHTS = { "important", "normal" }
M.STATUSES = { "open", "ok", "other" }

---@class Tasks.DecisionOption
---@field n integer
---@field text string
---@field effect string|nil
---@field ai boolean      the one the session chose
---@field chosen boolean  the one the person ticked

---@class Tasks.Decision
---@field id string
---@field area string
---@field name string
---@field path string
---@field title string
---@field decided string
---@field by string
---@field host string|nil
---@field task string|nil
---@field refs string[]
---@field chosen integer
---@field weight "important"|"normal"
---@field reversible boolean
---@field status "open"|"ok"|"other"
---@field why string
---@field question string
---@field options Tasks.DecisionOption[]
---@field answer string
---@field answered string|nil
---@field follow string|nil
---@field etag string

---@param msg string
---@return nil, string, { code: string }
local function invalid(msg)
  return nil, msg, { code = "invalid_argument" }
end

---@param s string
---@return integer
local function chars(s)
  return select(2, s:gsub("[^\128-\191]", ""))
end

---One text of a caller, trimmed, or why it is refused. `multi` allows line breaks.
---@param value any
---@param name string
---@param max integer
---@param multi? boolean
---@return string|nil text
---@return string|nil err
local function text_of(value, name, max, multi)
  if type(value) ~= "string" then
    return nil, name .. " is text"
  end
  local s = fsio.trim(multi and fsio.lf(value) or value)
  local bare = multi and s:gsub("[\n\t]", " ") or s
  -- C0 and DEL, C1, and the separators U+2028 / U+2029 that end a line elsewhere
  if bare:find("%c") or bare:find("\194[\128-\159]") or bare:find("\226\128[\168\169]") then
    return nil, name .. " contains a control character"
  end
  if s == "" then
    return nil, name .. " is empty"
  end
  if chars(s) > max then
    return nil, ("%s is longer than %d characters"):format(name, max)
  end
  for line in (s .. "\n"):gmatch("([^\n]*)\n") do
    local l = vim.trim(line)
    if
      l:find("^#")
      or l:find("^[-*+]%s*%[.?%]")
      or l:find("^```")
      or l:find("^~~~")
      or l == "---"
    then
      return nil, name .. " has a line that reads as a heading, a checkbox or a fence"
    end
  end
  return s
end

---The local time with its offset, `YYYY-MM-DDTHH:MM:SS+01:00`.
---@param at? integer  seconds since 1970
---@return string
function M.stamp(at)
  at = at or os.time()
  local utc = os.date("!*t", at) --[[@as osdateparam]]
  local here = os.date("*t", at) --[[@as osdateparam]]
  utc.isdst = here.isdst
  local offset = math.floor(os.difftime(os.time(here), os.time(utc)) / 60)
  local sign = offset < 0 and "-" or "+"
  offset = math.abs(offset)
  return ("%s%s%02d:%02d"):format(
    os.date("%Y-%m-%dT%H:%M:%S", at),
    sign,
    math.floor(offset / 60),
    offset % 60
  )
end

---Seconds since 1970 of a `decided` value, nil when it is none.
---@param s string
---@return integer|nil
function M.epoch(s)
  local y, mo, d, h, mi, se, sign, oh, om =
    s:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)T(%d%d):(%d%d):(%d%d)([+-])(%d%d):(%d%d)$")
  if not y then
    return nil
  end
  -- days since 1970 of a date of the Gregorian calendar, without the time zone of this machine
  local year, month = tonumber(y), tonumber(mo)
  if month <= 2 then
    year, month = year - 1, month + 12
  end
  local days = 365 * year
    + math.floor(year / 4)
    - math.floor(year / 100)
    + math.floor(year / 400)
    + math.floor((153 * (month - 3) + 2) / 5)
    + tonumber(d)
    - 719469
  local offset = (tonumber(oh) * 60 + tonumber(om)) * (sign == "-" and -1 or 1)
  return days * 86400 + tonumber(h) * 3600 + (tonumber(mi) - offset) * 60 + tonumber(se)
end

---`8h`, `2d`, `30m` in seconds.
---@param s any
---@return integer|nil
function M.span(s)
  local n, unit = tostring(s):match("^(%d+)([mhd])$")
  n = tonumber(n)
  if not n or n > 100000 then
    return nil
  end
  return n * ({ m = 60, h = 3600, d = 86400 })[unit]
end

---@param root string
---@param area string
---@return string
local function folder_of(root, area)
  return root .. "/" .. area .. "/ROADMAP/" .. M.FOLDER
end

---@param id any
---@return string|nil area
---@return string|nil name
function M.parse_id(id)
  if type(id) ~= "string" then
    return nil
  end
  local area, name = id:match("^([^/]+)/dec/([%w._-]+)$")
  if not area or name:find("..", 1, true) then
    return nil
  end
  return area, name
end

---The text of the section `heading`, without the blank lines around it.
---@param body string
---@param heading string
---@return string
local function section_of(body, heading)
  local out, inside = {}, false
  for line in (body .. "\n"):gmatch("([^\n]*)\n") do
    if line:find("^##%s") then
      inside = vim.trim(line:sub(3)) == heading
    elseif inside then
      out[#out + 1] = line
    end
  end
  return fsio.trim(table.concat(out, "\n"))
end

---`text` with `answer` as the content of its `## Antwort` section (made at the end when there is none); a section
---below it stays.
---@param text string
---@param answer string
---@return string
local function with_answer(text, answer)
  local block = "## Antwort\n" .. (answer ~= "" and ("\n" .. answer .. "\n") or "")
  local at = text:find("\n## Antwort[ \t]*\n") or text:find("\n## Antwort[ \t]*$")
  if not at then
    return (text:gsub("%s*$", "\n\n")) .. block
  end
  local after = text:find("\n##?%s", at + 2)
  return text:sub(1, at) .. block .. (after and ("\n" .. text:sub(after + 1)) or "")
end

---A decision from its text, or what keeps it from being one.
---@param area string
---@param name string
---@param path string
---@param text string
---@return Tasks.Decision|nil
---@return string|nil err
function M.of_text(area, name, path, text)
  local lf = fsio.lf(text)
  local parsed = fm.parse(lf)
  if not (parsed and parsed.has_block and parsed.meta) then
    return nil, "no frontmatter"
  end
  local meta, body = parsed.meta, parsed.body or ""
  local summary = questions.parse(lf)
  local q = summary and summary.items[1]
  local chosen = tonumber(meta.chosen)
  if not q or not chosen or not q.options[chosen] then
    return nil, "no question with options, or `chosen` names none of them"
  end
  local lines = vim.split(lf, "\n", { plain = true })
  local options = {}
  for i, o in ipairs(q.options) do
    local below = lines[o.line + 1] or ""
    local effect = below:match("^%s+(%S.-)%s*$")
    if effect and effect:find("^[-*+]%s*%[") then
      effect = nil
    end
    options[i] = {
      n = i,
      text = fsio.clean(o.text),
      effect = effect and fsio.clean(effect) or nil,
      ai = i == chosen,
      chosen = o.chosen,
    }
  end
  local function str(v)
    v = v ~= nil and fsio.trim(fsio.clean(tostring(v))) or ""
    return v ~= "" and v or nil
  end
  local refs = {}
  for _, r in ipairs(type(meta.refs) == "table" and meta.refs or { meta.refs }) do
    refs[#refs + 1] = str(r)
  end
  local status = str(meta.status)
  return {
    id = area .. "/dec/" .. name,
    area = area,
    name = name,
    path = path,
    title = str(meta.title) or name,
    decided = str(meta.decided) or "",
    by = str(meta.by) or "",
    host = str(meta.host),
    task = str(meta.task),
    refs = refs,
    chosen = chosen,
    weight = str(meta.weight) == "important" and "important" or "normal",
    reversible = tostring(meta.reversible) ~= "false",
    status = (status == "ok" or status == "other") and status or "open",
    why = section_of(body, "Kontext"),
    question = fsio.clean(q.title),
    options = options,
    answer = section_of(body, "Antwort"),
    answered = str(meta.answered),
    follow = str(meta.follow),
    etag = fsio.etag(lf),
  }
end

---@param id string
---@param opts? { root?: string }
---@return Tasks.Decision|nil
---@return string|nil err
---@return table|nil info
function M.read(id, opts)
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  local area, name = M.parse_id(id)
  if not area or not vault.has_area(root, area) then
    return nil, "no decision " .. fsio.clean(tostring(id)), { code = "not_found" }
  end
  local dir = folder_of(root, area)
  local path = dir .. "/" .. name .. ".md"
  local text = not (fsio.is_link(path) or fsio.is_link(dir) or vault.leaves(root, dir))
      and fsio.read(path)
    or nil
  if not text then
    return nil, "no decision " .. id, { code = "not_found" }
  end
  local decision, err = M.of_text(area, name, path, text)
  if not decision then
    return nil, id .. ": " .. tostring(err), { code = "invalid_argument" }
  end
  return decision
end

---Every decision of the vault or of the areas of `area_set`, newest first.
---@param root string
---@param area_set? table<string, boolean>
---@return Tasks.Decision[] list
---@return string[] errors  `<area>/<file>: <why>` of the files that are none
function M.all(root, area_set)
  local list, errors = {}, {}
  for _, area in ipairs(vault.areas(root)) do
    local name_of_area = type(area) == "table" and area.name or area
    if not area_set or area_set[name_of_area] then
      local dir = folder_of(root, name_of_area)
      if fsio.is_dir(dir) and not fsio.is_link(dir) and not vault.leaves(root, dir) then
        for file, kind in fsio.dir(dir) do
          if kind == "file" and file:match("%.md$") and file:lower() ~= "readme.md" then
            local path = dir .. "/" .. file
            local text = fsio.read(path)
            local decision, err
            if text then
              decision, err = M.of_text(name_of_area, file:sub(1, -4), path, text)
            end
            if decision then
              list[#list + 1] = decision
            else
              errors[#errors + 1] = ("%s/%s: %s"):format(
                name_of_area,
                file,
                err or "cannot be read"
              )
            end
          end
        end
      end
    end
  end
  table.sort(list, function(a, b)
    local x, y = M.epoch(a.decided) or 0, M.epoch(b.decided) or 0
    if x ~= y then
      return x > y
    end
    return a.id < b.id
  end)
  table.sort(errors)
  return list, errors
end

---@class Tasks.DecisionSpec
---@field title string
---@field question string
---@field options string[]
---@field effects? string[]  one per option, `""` for none
---@field chosen integer
---@field why string
---@field task? string
---@field refs? string[]
---@field weight? string
---@field reversible? boolean
---@field by? string

---Record a decision.
---@param area string
---@param spec Tasks.DecisionSpec
---@param opts? { root?: string, dry_run?: boolean, now?: integer }
---@return Tasks.Decision|nil
---@return string|nil err
---@return table|nil info
function M.add(area, spec, opts)
  opts = opts or {}
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  if not vault.has_area(root, area) then
    return nil, "unknown area: " .. fsio.clean(tostring(area)), { code = "not_found" }
  end
  local title, err = text_of(spec.title, "title", M.LIMITS.title)
  if not title then
    return invalid(err)
  end
  local question, qerr = text_of(spec.question, "question", M.LIMITS.question)
  if not question then
    return invalid(qerr)
  end
  local why, werr = text_of(spec.why, "why", M.LIMITS.why, true)
  if not why then
    return invalid(werr)
  end
  local given = type(spec.options) == "table" and spec.options or {}
  if #given < 2 or #given > M.LIMITS.options then
    return invalid(("a decision has 2 to %d options"):format(M.LIMITS.options))
  end
  local effects = spec.effects or {}
  if #effects > #given then
    return invalid("more effects than options")
  end
  local option_lines = {}
  for i, raw in ipairs(given) do
    local option, oerr = text_of(raw, "option " .. i, M.LIMITS.option)
    if not option then
      return invalid(oerr)
    end
    -- the words the question format reads as a recommendation are not the session's to set
    local low = option:lower()
    if low:find("%(empfohlen%)$") or low:find("%(recommended%)$") then
      return invalid("option " .. i .. " ends like a recommendation: what was chosen is `chosen`")
    end
    option_lines[#option_lines + 1] = "- [ ] " .. option
    if effects[i] ~= nil and effects[i] ~= "" then
      local effect, eerr = text_of(effects[i], "effect " .. i, M.LIMITS.effect)
      if not effect then
        return invalid(eerr)
      end
      option_lines[#option_lines + 1] = "      " .. effect
    end
  end
  local chosen = tonumber(spec.chosen)
  if not chosen or chosen % 1 ~= 0 or chosen < 1 or chosen > #given then
    return invalid("chosen is the number of one option")
  end
  local weight = spec.weight or "normal"
  if not vim.tbl_contains(M.WEIGHTS, weight) then
    return invalid("weight is important or normal")
  end
  local task = spec.task
  if task ~= nil and not (type(task) == "string" and select(2, vault.parse_id(task))) then
    return invalid("task is a task id <area>/<slug>")
  end
  local refs = {}
  for _, ref in ipairs(spec.refs or {}) do
    if not (type(ref) == "string" and #ref <= 120 and ref:match("^[%w._/@-]+$")) then
      return invalid("a ref is repo@sha or a task id")
    end
    refs[#refs + 1] = ref
  end
  local by = require("tasks_nvim.claims").default_name()
  if spec.by ~= nil then
    local given_by, berr = text_of(spec.by, "by", 64)
    if not given_by then
      return invalid(berr)
    end
    by = given_by
  end

  local decided = M.stamp(opts.now)
  local body = table.concat({
    "",
    "## Kontext",
    "",
    why,
    "",
    "## Offene Fragen",
    "",
    "### " .. question .. " [q1]",
    table.concat(option_lines, "\n"),
    "",
    "## Antwort",
    "",
  }, "\n")
  local patch = {
    { "title", title },
    { "decided", decided },
    { "by", by },
    { "chosen", tostring(chosen) },
    { "weight", weight },
    { "reversible", spec.reversible ~= false },
    { "status", "open" },
  }
  local host = require("tasks_nvim.claims").hostname()
  if host then
    patch[#patch + 1] = { "host", host }
  end
  if task then
    patch[#patch + 1] = { "task", task }
  end
  if #refs > 0 then
    patch[#patch + 1] = { "refs", refs }
  end
  local content, ferr = fm.update_text("---\n---\n" .. body, patch)
  if not content then
    return nil, "cannot write the frontmatter: " .. tostring(ferr)
  end

  local slug = require("tasks_nvim.mutate").slugify(title, 60)
  if not slug or slug == "" then
    slug = "decision"
  end
  local dir = folder_of(root, area)
  if fsio.is_link(dir) or vault.leaves(root, dir) then
    return nil, "the decisions folder leaves the vault", { code = "forbidden" }
  end
  if not opts.dry_run then
    fsio.mkdirp(dir)
  end
  local stem = decided:sub(1, 10) .. "_" .. slug
  for n = 1, 100 do
    local name = n == 1 and stem or (stem .. "-" .. n)
    local path = dir .. "/" .. name .. ".md"
    if opts.dry_run then
      if not fsio.stat(path) then
        return M.of_text(area, name, path, content)
      end
    else
      local ok, cerr = fsio.create_exclusive(path, content)
      if ok then
        return M.of_text(area, name, path, content)
      end
      if not fsio.is_exists(cerr) then
        return nil, "cannot write " .. area .. "/" .. name .. ": " .. tostring(cerr)
      end
    end
  end
  return nil, "too many decisions of this name today", { code = "conflict" }
end

---The follow-up of an answer that differs: a dated note on the task of the decision while it is open, else a new task.
---@return string|nil id  of the task
---@return string|nil err
local function follow_up(root, decision, said, title, today)
  local mutate = require("tasks_nvim.mutate")
  local line = ("Entscheidung %s anders beantwortet: %s"):format(decision.id, said)
  line = line:gsub("%s+", " ")
  if decision.task then
    local noted = mutate.edit_text(decision.task, function(text)
      return require("tasks_nvim.steps").add_note(text, line, today)
    end, { root = root, today = today, index = false })
    if noted then
      return decision.task
    end
  end
  local created, err = mutate.new(decision.area, {
    root = root,
    today = today,
    title = title or ("Nach Entscheidung anders: " .. decision.title),
    actor = "cdx",
    body = table.concat(
      { "## Kontext", "", line, "", "## Akzeptanz", "", "- [ ] Folge umgesetzt" },
      "\n"
    ),
  })
  if not created then
    return nil, err
  end
  return created.id
end

---@class Tasks.DecisionChoice
---@field ok? boolean     what was chosen is right
---@field option? integer  another (or the same) option
---@field text? string     what to add to it
---@field other? string    none of the options
---@field follow? string   title of the follow-up task, when one is made

---Answer a decision, or change the answer. Nothing is undone: an answer that differs leaves a follow-up, and one that
---is there stays when the answer is changed again.
---@param id string
---@param choice Tasks.DecisionChoice
---@param opts? { root?: string, dry_run?: boolean, if_match?: string, now?: integer }
---@return Tasks.Decision|nil decision
---@return string|nil err
---@return { etag_before: string, changed: boolean, followed?: string, follow_error?: string }|table|nil info
function M.answer(id, choice, opts)
  opts = opts or {}
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  local first, ferr, finfo = M.read(id, { root = root })
  if not first then
    return nil, ferr, finfo
  end
  local ways = (choice.ok and 1 or 0)
    + (choice.option ~= nil and 1 or 0)
    + (choice.other ~= nil and 1 or 0)
  if ways ~= 1 then
    return invalid("answer with exactly one of ok, option or other")
  end
  if choice.text ~= nil and choice.option == nil then
    return invalid("text goes with option")
  end

  local result, said, info
  local function write()
    local text = fsio.read(first.path)
    local decision = text and M.of_text(first.area, first.name, first.path, text)
    if not decision then
      return nil, "cannot read " .. id
    end
    if opts.if_match ~= nil and opts.if_match ~= decision.etag then
      return nil, id .. " changed since it was read", { code = "conflict" }
    end
    local tick, answer = 0, ""
    if choice.ok then
      tick = decision.chosen
    elseif choice.option ~= nil then
      tick = tonumber(choice.option) or 0
      if tick % 1 ~= 0 or not decision.options[tick] then
        return invalid("there is no option " .. fsio.clean(tostring(choice.option)))
      end
      if choice.text ~= nil then
        local t, terr = text_of(choice.text, "text", M.LIMITS.answer, true)
        if not t then
          return invalid(terr)
        end
        answer = t
      end
    else
      local t, terr = text_of(choice.other, "other", M.LIMITS.answer, true)
      if not t then
        return invalid(terr)
      end
      answer = t
    end
    local status = (tick == decision.chosen and answer == "") and "ok" or "other"

    local lf = fsio.lf(text)
    local lines = vim.split(lf, "\n", { plain = true })
    local q = questions.parse(lf).items[1]
    for i, o in ipairs(q.options) do
      lines[o.line] = lines[o.line]:gsub("%[.%]", i == tick and "[x]" or "[ ]", 1)
    end
    local new_text = with_answer(table.concat(lines, "\n"), answer)
    local patched, perr = fm.update_text(new_text, {
      { "status", status },
      { "answered", M.stamp(opts.now) },
    })
    if not patched then
      return nil, "cannot write the frontmatter: " .. tostring(perr)
    end
    said = answer ~= "" and answer or (tick > 0 and decision.options[tick].text or "")
    info = { etag_before = decision.etag, changed = true }
    result = M.of_text(first.area, first.name, first.path, patched)
    if opts.dry_run then
      return true
    end
    local eol = fsio.eol_of(text)
    local ok, werr, winfo = fsio.write_atomic(
      first.path,
      eol == "\n" and patched or (patched:gsub("\n", eol)),
      { expect = text }
    )
    if not ok then
      return nil, werr, winfo
    end
    return true
  end
  local function write_and_follow()
    local ok, werr, winfo = write()
    if not ok or opts.dry_run or result.status ~= "other" or result.follow then
      return ok, werr, winfo
    end
    local title
    if choice.follow ~= nil then
      title = text_of(choice.follow, "follow", M.LIMITS.title)
    end
    local follow, why = follow_up(root, result, said, title, result.answered:sub(1, 10))
    if follow then
      local wrote, why_not = fsio.update_frontmatter(first.path, { { "follow", follow } })
      result = M.read(id, { root = root }) or result
      info.followed = follow
      if not wrote then
        -- the task is made: say which, or the next answer makes another one and nobody knows of this one
        info.follow_error = ("it is in %s, but the decision does not name it: %s"):format(
          follow,
          tostring(why_not)
        )
      end
    else
      info.follow_error = "it was not made: " .. tostring(why)
    end
    return ok
  end
  local done, werr, winfo
  if opts.dry_run then
    done, werr, winfo = write_and_follow()
  else
    done, werr, winfo = fsio.with_lock(first.path, write_and_follow)
  end
  if not done then
    return nil, werr, winfo
  end

  return result, nil, info
end

return M
