---@module 'tasks_nvim.model'
---@brief The task record: read one file, validate it, rank and filter lists of them.
---@description
--- A task is one Markdown file with flat-YAML frontmatter (concept section 3).
--- `parse_text` / `from_file` turn it into a `Tasks.Task` -- always, even for a
--- broken file: the problems go into `errors` and `valid` is false, so one bad
--- file can never hide the rest. The frontmatter itself is read by
--- `lib.nvim.markdown.frontmatter`; this module only interprets the fields.
---
--- Key responsibilities:
---  - the enums (status, kind, prio, effort) and the date check
---  - `summary`: frontmatter `summary`, else the first body paragraph
---  - `compare` / `sort`: status rank, then prio, then area, then slug; the orders
---    `prio-effort` (small first within a prio), `severity` (critical first) and
---    `frecency` (what the dashboard touches most, from `tasks.frecency`)
---  - `filter`: status, prio, effort, kind, tag, category, severity, area, blocked, stale, waits_for
---
--- Not its job: finding files (`scan`), rendering (`index`), writing (`mutate`).

local fm = require("lib.nvim.markdown.frontmatter")
local fsio = require("tasks_nvim.fsio")
local lernbaum = require("tasks_nvim.lernbaum")
local questions = require("tasks_nvim.questions")
local sheets = require("tasks_nvim.sheets")
local soft = require("tasks_nvim.soft")
local steps = require("tasks_nvim.steps")
local vault = require("tasks_nvim.vault")
local wikilinks = require("tasks_nvim.wikilinks")
local code_places = require("tasks_nvim.code_places")

local M = {}

---Status words in rank order: the order tasks are listed in.
---@type Tasks.Status[]
M.STATUSES = { "doing", "decision", "blocked", "open", "parked", "done" }

---The statuses an open task may have (everything but `done`).
---@type Tasks.Status[]
M.OPEN_STATUSES = { "doing", "decision", "blocked", "open", "parked" }

---@type Tasks.Kind[]
M.KINDS = { "feature", "task", "bug", "idea", "research" }

---Concerns a task can serve (concept section 12.1). Independent of `kind`:
---`kind: bug` implies `bug`, a tag of the same name counts as well. The one list the form, `new --category`,
---`set category=`, `check` and the `hello` enums read. New words go at the end: the order is the output order of
---`model.categories`. `ux` = what the user sees or does (a new user-facing feature), `bindings` = keymaps,
---commands, shortcuts; `refactor`, `tests`, `ci` = internal work on the code, the test suite, the pipeline; `learning` = work done to learn
---and get better (a protocol, a terminal), not out of need, also the learning in learning paths (its scaffold lines:
---sources, result, self-check, open questions; `plans.new` has the template `learning`).
---@type string[]
M.CATEGORIES = {
  "bug",
  "security",
  "performance",
  "docs",
  "ruleset",
  "ux",
  "bindings",
  "refactor",
  "tests",
  "ci",
  "learning",
}

---What a task touches (the `scope` list): the surfaces of a plugin or an app, several allowed. Independent of
---`category` (the concern) and `kind`. The one list the form, `new --scope`, `set scope=`, `check` and the
---`hello` enums read. New words go at the end.
---@type string[]
M.SCOPES = {
  "usercmd",
  "keymap",
  "config",
  "ui",
  "api",
  "docs",
  "tests",
  "health",
  "migration",
  "multi-repo",
}

---The acceptance scaffold: fixed lines the form offers for the `## Akzeptanz` section of a new task, by `kind`,
---`category` and `scope` (no AI, no vault setting). A row is `{ id, de, en }`; the text follows the language of the
---task's headings. The rows of everything that applies are joined, each `id` once, in the order kind, category
---(`CATEGORIES` order), scope (`SCOPES` order). The form pre-ticks them and lets a row be unticked; nothing is forced.
---@alias Tasks.ScaffoldRow { id: string, de: string, en: string }
---@type { kind: table<string, Tasks.ScaffoldRow[]>, category: table<string, Tasks.ScaffoldRow[]>, scope: table<string, Tasks.ScaffoldRow[]> }
M.SCAFFOLD = {
  kind = {
    bug = {
      { id = "repro", de = "Reproduktion beschrieben", en = "Steps to reproduce described" },
      {
        id = "regression-test",
        de = "Regressionstest, der ohne den Fix rot ist",
        en = "Regression test that fails without the fix",
      },
      { id = "version", de = "Betroffene Version genannt", en = "Affected version named" },
    },
    idea = {
      { id = "question", de = "Die Frage ist formuliert", en = "The question is stated" },
      {
        id = "result-format",
        de = "Gewünschtes Ergebnisformat benannt",
        en = "Wanted format of the result named",
      },
    },
    research = {
      { id = "question", de = "Die Frage ist formuliert", en = "The question is stated" },
      {
        id = "result-format",
        de = "Gewünschtes Ergebnisformat benannt",
        en = "Wanted format of the result named",
      },
    },
  },
  category = {
    bug = {
      { id = "repro", de = "Reproduktion beschrieben", en = "Steps to reproduce described" },
      {
        id = "regression-test",
        de = "Regressionstest, der ohne den Fix rot ist",
        en = "Regression test that fails without the fix",
      },
      { id = "version", de = "Betroffene Version genannt", en = "Affected version named" },
    },
    security = {
      { id = "proof-test", de = "Ein Test belegt die Lücke", en = "A test proves the gap" },
      { id = "rule-id", de = "Auf Regel oder ID verwiesen", en = "Rule or ID referenced" },
      { id = "no-details", de = "Keine Details im Titel", en = "No details in the title" },
    },
    ruleset = {
      { id = "ruleset-id", de = "Rule-ID vergeben", en = "Rule ID assigned" },
      {
        id = "ruleset-class",
        de = "Klasse (Data Class) gewählt",
        en = "Class (data class) chosen",
      },
      { id = "ruleset-evidence", de = "Beleg verlinkt", en = "Evidence linked" },
      { id = "ruleset-gate", de = "Gate benannt", en = "Gate named" },
    },
    refactor = {
      {
        id = "caller-impact",
        de = "Auswirkung für Aufrufer (API, Typen) notiert",
        en = "Effect on callers (API, types) noted",
      },
    },
    tests = {
      {
        id = "caller-impact",
        de = "Auswirkung für Aufrufer (API, Typen) notiert",
        en = "Effect on callers (API, types) noted",
      },
    },
    ci = {
      {
        id = "caller-impact",
        de = "Auswirkung für Aufrufer (API, Typen) notiert",
        en = "Effect on callers (API, types) noted",
      },
    },
    learning = {
      {
        id = "learn-sources",
        de = "Quellen durchgearbeitet, je Quelle ein Satz festgehalten",
        en = "Sources worked through, one sentence noted per source",
      },
      {
        id = "learn-result",
        de = "Ergebnis geschrieben und verlinkt (refs)",
        en = "Result written and linked (refs)",
      },
      {
        id = "learn-selfcheck",
        de = "Selbstcheck ohne Notizen beantwortet",
        en = "Self-check answered without notes",
      },
      {
        id = "learn-questions",
        de = "Offene Fragen notiert (an wen, bis wann)",
        en = "Open questions noted (to whom, by when)",
      },
    },
  },
  scope = {
    usercmd = {
      {
        id = "usercmd",
        de = "Usercmd mit Completion und Help-Tag",
        en = "User command with completion and help tag",
      },
    },
    keymap = {
      {
        id = "keymap",
        de = "Mapping nur per Config, kein Default",
        en = "Mapping only through the config, no default",
      },
    },
    config = {
      {
        id = "config",
        de = "Option mit Default und Validierung",
        en = "Option with a default and validation",
      },
    },
    ui = {
      {
        id = "ui-states",
        de = "Leer- und Fehlerzustand geprüft",
        en = "Empty and error state checked",
      },
    },
    api = {
      { id = "api-types", de = "LuaLS-Typen ergänzt", en = "LuaLS types added" },
      { id = "api-docs", de = "Doku geschrieben", en = "Documented" },
      { id = "api-example", de = "Beispiel vorhanden", en = "Example given" },
      {
        id = "api-compat",
        de = "Abwärtskompatibilität geprüft",
        en = "Backward compatibility checked",
      },
    },
    docs = { { id = "docs", de = "README und Docs aktualisiert", en = "README and docs updated" } },
    tests = { { id = "spec", de = "Spec ergänzt", en = "Spec added" } },
    health = { { id = "health", de = ":checkhealth prüft es", en = ":checkhealth covers it" } },
    migration = {
      {
        id = "migration",
        de = "Migrationspfad für alte Daten oder Config",
        en = "Migration path for old data or config",
      },
    },
    ["multi-repo"] = {
      {
        id = "repos-order",
        de = "Betroffene Repos und Reihenfolge benannt",
        en = "Affected repos and their order named",
      },
      { id = "engine-lock", de = "engine.lock angehoben", en = "engine.lock raised" },
    },
  },
}

---Scopes whose rows a task gets besides its own: a user-facing feature with bindings (scenario 1) also needs the
---lines of these scopes, without the scopes being set. `kind` and one of `category` have to match.
---@type { kind: string, category: string[], scope: string[] }[]
M.SCAFFOLD_IMPLIED = {
  {
    kind = "feature",
    category = { "ux", "bindings" },
    scope = { "keymap", "usercmd", "config", "docs", "tests" },
  },
}

---The scaffold lines for a choice of `kind`, `category` and `scope`.
---@param sel { kind?: string, category?: string[], scope?: string[] }
---@param lang? "de"|"en"  default `de`
---@return { id: string, text: string }[]
function M.scaffold(sel, lang)
  lang = lang == "en" and "en" or "de"
  local want_cat, want_scope = {}, {}
  for _, c in ipairs(sel.category or {}) do
    want_cat[c] = true
  end
  for _, c in ipairs(sel.scope or {}) do
    want_scope[c] = true
  end
  for _, rule in ipairs(M.SCAFFOLD_IMPLIED) do
    local hit = false
    for _, c in ipairs(rule.category) do
      hit = hit or want_cat[c] == true
    end
    if sel.kind == rule.kind and hit then
      for _, c in ipairs(rule.scope) do
        want_scope[c] = true
      end
    end
  end
  local out, seen = {}, {}
  ---@param rows Tasks.ScaffoldRow[]|nil
  local function add(rows)
    for _, row in ipairs(rows or {}) do
      if not seen[row.id] then
        seen[row.id] = true
        out[#out + 1] = { id = row.id, text = row[lang] }
      end
    end
  end
  add(sel.kind and M.SCAFFOLD.kind[sel.kind])
  for _, c in ipairs(M.CATEGORIES) do
    if want_cat[c] then
      add(M.SCAFFOLD.category[c])
    end
  end
  for _, c in ipairs(M.SCOPES) do
    if want_scope[c] then
      add(M.SCAFFOLD.scope[c])
    end
  end
  return out
end

---Does `severity` fit the choice? Only a bug or security task (kind bug, or the category bug / security).
---@param sel { kind?: string, category?: string[] }
---@return boolean
function M.severity_applies(sel)
  if sel.kind == "bug" then
    return true
  end
  for _, c in ipairs(sel.category or {}) do
    if c == "bug" or c == "security" then
      return true
    end
  end
  return false
end

---Severity of a bug or security task, worst last. Optional, see `model.categories`.
---@type string[]
M.SEVERITIES = { "low", "medium", "high", "critical" }

---How a finished task ended, beside `status: done` (which stays the only "finished"): `learned` (done as meant),
---`seen` (looked at, not done, with a reason) and `not-applicable` (does not apply, with a reason). No `outcome` reads
---as "done as meant".
---@type string[]
M.OUTCOMES = { "learned", "seen", "not-applicable" }

---The invisible placeholders (HTML comments) `tasks new` writes into an empty section, per language and section.
---`check` warns `empty-template-body` for an open task that still holds one on a line of its own.
---@type table<"de"|"en", { context: string, acceptance: string, notes: string }>
M.TEMPLATE_PLACEHOLDERS = {
  de = {
    context = "<!-- Warum, woher kam das. -->",
    acceptance = "<!-- was am Ende wahr sein muss, als Checkliste -->",
    notes = "<!-- Entscheidungen, Sackgassen, Verweise. -->",
  },
  en = {
    context = "<!-- Why, where this came from. -->",
    acceptance = "<!-- what must be true at the end, as a checklist -->",
    notes = "<!-- Decisions, dead ends, references. -->",
  },
}

---The sections of `body` that still hold a template placeholder (`context`, `acceptance`, `notes`, body order, each
---once), from a line that is nothing but the placeholder. Text in a fenced code block does not count.
---@param body string
---@return string[] keys
function M.template_placeholders_in(body)
  local by_text = {}
  for _, set in pairs(M.TEMPLATE_PLACEHOLDERS) do
    for key, text in pairs(set) do
      by_text[text] = key
    end
  end
  local found, seen, fence = {}, {}, false
  for line in (fsio.lf(body) .. "\n"):gmatch("([^\n]*)\n") do
    local trimmed = vim.trim(line)
    if trimmed:match("^```") or trimmed:match("^~~~") then
      fence = not fence
    elseif not fence then
      local key = by_text[trimmed]
      if key and not seen[key] then
        seen[key] = true
        found[#found + 1] = key
      end
    end
  end
  local order = { context = 1, acceptance = 2, notes = 3 }
  table.sort(found, function(a, b)
    return order[a] < order[b]
  end)
  return found
end

---The outcomes that need an `outcome_reason`.
---@type table<string, boolean>
M.OUTCOME_NEEDS_REASON = { seen = true, ["not-applicable"] = true }

---@param s any
---@return boolean
function M.is_outcome(s)
  return type(s) == "string" and vim.tbl_contains(M.OUTCOMES, s)
end

---The CI state of a task's commits, beside `commits`: `pending` (pushed, no verdict yet), `green` (the CI of every
---system passed), `red` (it failed). No `ci` reads as "not known".
---@type string[]
M.CI_STATES = { "pending", "green", "red" }

---@param s any
---@return boolean
function M.is_ci(s)
  return type(s) == "string" and vim.tbl_contains(M.CI_STATES, s)
end

---The model families a task may recommend (`model:`), strongest of each vendor first. A family, never a version. Any
---other word is kept too (`check` gives a hint), so a new family needs no new engine.
---@type string[]
M.MODELS = { "fable", "opus", "sonnet", "haiku", "gpt", "gemini", "local" }

---The longest word `model:` takes.
M.MAX_MODEL_WORD = 64

---The word of a `model:` value as it is stored (trimmed, lower case; a full model name as its family), or nil when `s` is not one word of letters,
---digits, `.`, `_`, `:` and `-`, or is `none` (which the filters mean "no recommendation").
---@param s any
---@return string|nil word
function M.model_word(s)
  if type(s) ~= "string" then
    return nil
  end
  local word = fsio.trim(s):lower()
  if word == "none" or #word > M.MAX_MODEL_WORD or not word:match("^[a-z0-9._:%-]+$") then
    return nil
  end
  -- a full name (`claude-opus-5-6`, `claude-code:sonnet`) is its family; an unknown one stays as it is
  local names = soft.check({ "family" }, pcall(require, "lib.lua.model_rule"))
  return names and names.family(word) or word
end

---A word of a `model` filter: a model word, or `none` (the tasks without a recommendation).
---@param s any
---@return string|nil word
function M.model_filter_word(s)
  if type(s) == "string" and fsio.trim(s):lower() == "none" then
    return "none"
  end
  return M.model_word(s)
end

---@param s any
---@return boolean
function M.is_known_model(s)
  return type(s) == "string" and vim.tbl_contains(M.MODELS, s)
end

---Why `model_word` refused a value.
---@param value any
---@return string
function M.model_error(value)
  return ("model '%s' is not one word of letters, digits, . _ : - (at most %d; 'none' is reserved for the filter), like %s"):format(
    tostring(value),
    M.MAX_MODEL_WORD,
    table.concat(M.MODELS, ", ")
  )
end

---A `point` reference: `<area>/<slug>#<key>`, the learning point (of a path, or of a task's `## Lernpunkte`) a task
---was promoted from. Answers the container id and the key, or nil.
---@param s any
---@return string|nil container
---@return string|nil key
function M.parse_point(s)
  if type(s) ~= "string" then
    return nil
  end
  local container, key = s:match("^([^/%s#]+/[a-z0-9][a-z0-9%-]*)#([a-z0-9][a-z0-9%-]*)$")
  if not container or #key > 64 then
    return nil
  end
  return container, key
end

---The listing orders `sort` knows. `default` is what the index uses.
---@type string[]
M.SORTS = {
  "default",
  "prio-effort",
  "severity",
  "frecency",
  "roi",
  "due",
  "created-desc",
  "created-asc",
  "updated-desc",
  "updated-asc",
  "remind",
  "title",
}

---@type integer[]
M.PRIOS = { 1, 2, 3 }

---Expected benefit of a task, 5 = the most. Not `prio` (the order decision, set by the human): the benefit does not
---depend on the time, so a high value may sit in a low prio for now.
---@type integer[]
M.VALUES = { 1, 2, 3, 4, 5 }

---Who can do a task: `cdx` an AI session alone, `me` only the human, `pair` the AI drafts and the human decides the
---rest. A task without the field is "unclear" (see `model.actor` for what is derived).
---@type string[]
M.ACTORS = { "cdx", "me", "pair" }

---@type string[]
M.EFFORTS = { "XS", "S", "M", "L", "XL" }

---@type table<string, boolean>
local SCOPE_SET = {}
for _, c in ipairs(M.SCOPES) do
  SCOPE_SET[c] = true
end

---@type table<string, integer>
local STATUS_RANK = {}
for i, s in ipairs(M.STATUSES) do
  STATUS_RANK[s] = i
end

---@type table<string, boolean>
local KIND_SET = {}
for _, k in ipairs(M.KINDS) do
  KIND_SET[k] = true
end

---@type table<string, boolean>
local CATEGORY_SET = {}
for _, c in ipairs(M.CATEGORIES) do
  CATEGORY_SET[c] = true
end

---@type table<string, integer>
local SEVERITY_RANK = {}
for i, v in ipairs(M.SEVERITIES) do
  SEVERITY_RANK[v] = i
end

---Day equivalents of the size words; only used to put sizes and day values
---(`3d`) on one scale for ordering and `<=` filters, not a promise.
---@type table<string, number>
local EFFORT_DAYS = { XS = 0.25, S = 0.5, M = 1, L = 3, XL = 5 }

---@type table<string, boolean>
local EFFORT_SET = {}
for _, e in ipairs(M.EFFORTS) do
  EFFORT_SET[e] = true
end

---Sorts after prio 3: a task without a (valid) prio is the least urgent.
local NO_PRIO_RANK = 4

---@param s any
---@return boolean
function M.is_status(s)
  return type(s) == "string" and STATUS_RANK[s] ~= nil
end

---@param s any
---@return boolean
function M.is_open_status(s)
  return type(s) == "string" and STATUS_RANK[s] ~= nil and s ~= "done"
end

---@param s any
---@return boolean
function M.is_kind(s)
  return type(s) == "string" and KIND_SET[s] == true
end

---@param s any
---@return boolean
function M.is_category(s)
  return type(s) == "string" and CATEGORY_SET[s] == true
end

---@param s any
---@return boolean
function M.is_scope(s)
  return type(s) == "string" and SCOPE_SET[s] == true
end

---The categories a task counts for: its `category` list, `bug` when `kind` is
---`bug`, and every tag that is spelled like a category. In `CATEGORIES` order.
---@param task { category?: string[], kind?: string, tags?: string[] }
---@return string[]
function M.categories(task)
  local have = {}
  for _, c in ipairs(task.category or {}) do
    have[c] = true
  end
  if task.kind == "bug" then
    have.bug = true
  end
  for _, tag in ipairs(task.tags or {}) do
    if CATEGORY_SET[tag] then
      have[tag] = true
    end
  end
  local out = {}
  for _, c in ipairs(M.CATEGORIES) do
    if have[c] then
      out[#out + 1] = c
    end
  end
  return out
end

---@param s any
---@return boolean
function M.is_severity(s)
  return type(s) == "string" and SEVERITY_RANK[s] ~= nil
end

---The longest `waits_for` key, in characters.
M.WAITS_FOR_MAX = 40

---What `--waits-for` calls a parked task that names no reason.
M.WAITS_FOR_NONE = "none"

---A `waits_for` key: what a parked task waits for from outside (`mac`, `budget-2027`). One lower-case slug of at most
---`WAITS_FOR_MAX` characters; the words are the vault's own, there is no fixed list. `none` is no key: it is what the
---filter calls a parked task without one.
---@param s any
---@return boolean
function M.is_waits_for(s)
  return type(s) == "string"
    and #s <= M.WAITS_FOR_MAX
    and s ~= M.WAITS_FOR_NONE
    and s:match("^[a-z0-9][a-z0-9-]*$") ~= nil
end

---The message for a `waits_for` value that is no key.
---@param value any
---@return string
function M.waits_for_error(value)
  return ("invalid waits_for '%s' (one lower-case word of a-z, 0-9 and -, at most %d characters, not `%s`)"):format(
    tostring(value),
    M.WAITS_FOR_MAX,
    M.WAITS_FOR_NONE
  )
end

---The units of a `repeat` interval: days, weeks, months, years.
M.REPEAT_UNITS = { d = "day", w = "week", m = "month", y = "year" }

---The largest number of an interval (`999d`, `120m`).
M.REPEAT_MAX = 999

---The words of `repeat_from`: where the next round counts from.
---`done` = the day the round was finished (robust when late), `due` = the due date of the finished round (a fixed rhythm).
---@type string[]
M.REPEAT_FROMS = { "done", "due" }

---Split a `repeat` value (`8w`) into its number and unit.
---@param s any
---@return integer|nil n
---@return string|nil unit  one of `d w m y`
function M.parse_repeat(s)
  if type(s) ~= "string" then
    return nil, nil
  end
  local digits, unit = s:match("^(%d+)([dwmy])$")
  local n = digits and tonumber(digits)
  if not n or n < 1 or n > M.REPEAT_MAX or digits:sub(1, 1) == "0" then
    return nil, nil
  end
  return n, unit
end

---@param s any
---@return boolean
function M.is_repeat(s)
  return M.parse_repeat(s) ~= nil
end

---The message for a `repeat` value that is no interval.
---@param value any
---@return string
function M.repeat_error(value)
  return ("repeat '%s' is no interval (a whole number of 1 to %d and d, w, m or y: 8w = every eight weeks)"):format(
    tostring(value),
    M.REPEAT_MAX
  )
end

---The most intervals of a ladder (`1w,4w,12w`).
M.REPEAT_STEPS_MAX = 12

---Split the `repeat` of a routine into its intervals: one (`8w`, every eight weeks for good) or a ladder of 2 to
---`REPEAT_STEPS_MAX`, comma separated without spaces (`1w,4w,12w`: each round takes the next interval, after the last
---the routine ends). A meeting's series takes one interval only (`parse_repeat`).
---@param s any
---@return { n: integer, unit: string }[]|nil steps
function M.parse_repeat_steps(s)
  if type(s) ~= "string" or s == "" or #s > M.REPEAT_STEPS_MAX * 5 then
    return nil
  end
  local out = {}
  for part in (s .. ","):gmatch("([^,]*),") do
    local n, unit = M.parse_repeat(part)
    if not n or #out >= M.REPEAT_STEPS_MAX then
      return nil
    end
    out[#out + 1] = { n = n, unit = unit }
  end
  return out
end

---Whether a value is the `repeat` of a routine: one interval or a ladder (`parse_repeat_steps`).
---@param s any
---@return boolean
function M.is_repeat_steps(s)
  return M.parse_repeat_steps(s) ~= nil
end

---The message for a routine's `repeat` that is neither an interval nor a ladder.
---@param value any
---@return string
function M.repeat_steps_error(value)
  return M.repeat_error(value)
    .. (", or a ladder of up to %d of them, comma separated: 1w,4w,12w"):format(M.REPEAT_STEPS_MAX)
end

---The `repeat_step` of a ladder: the 1-based round the open task is (absent: 1). A whole number of 1 to
---`REPEAT_STEPS_MAX`, as a number or its digits.
---@param v any
---@return integer|nil
function M.to_repeat_step(v)
  local n = type(v) == "number" and v
    or (type(v) == "string" and v:match("^[1-9]%d?$") and tonumber(v))
  if type(n) ~= "number" or n ~= math.floor(n) or n < 1 or n > M.REPEAT_STEPS_MAX then
    return nil
  end
  return n
end

---Whether a value names what a routine starts after (`repeat_after`): a task or learning path id (`<area>/<slug>`) or
---a point of a path (`<area>/<slug>#<key>`).
---@param v any
---@return boolean
function M.is_repeat_after(v)
  if type(v) ~= "string" or #v > 300 then
    return false
  end
  local id, key = v:match("^([^#]+)#(.+)$")
  id = id or v
  if not id:match("^[%w._-]+/[%w._-]+$") or id:find("..", 1, true) then
    return false
  end
  return key == nil or key:match("^[%w_-]+$") ~= nil
end

---Whether the open round of a routine is the last of its ladder: finishing it ends the routine.
---@param task { repeat_every?: string, repeat_step?: integer }
---@return boolean
function M.is_last_round(task)
  local ladder = M.parse_repeat_steps(task.repeat_every)
  return ladder ~= nil and #ladder > 1 and (task.repeat_step or 1) >= #ladder
end

---The due date of a routine's first round when it starts after something (`repeat_after`): the day that was finished
---plus the first interval.
---@param task { repeat_every?: string }
---@param date string  YYYY-MM-DD
---@return string|nil due
function M.first_round_due(task, date)
  local ladder = M.parse_repeat_steps(task.repeat_every)
  if not ladder then
    return nil
  end
  return M.add_interval(date, ladder[1].n, ladder[1].unit)
end

---@param value any
---@return boolean
function M.is_repeat_from(value)
  return value == "done" or value == "due"
end

---`date` plus an interval. Days and weeks are calendar days; months and years keep the day of the month and stop
---at the end of a shorter month (31 January + 1m is 28 or 29 February).
---@param date string  YYYY-MM-DD
---@param n integer
---@param unit string  `d w m y`
---@return string|nil next
function M.add_interval(date, n, unit)
  local ys, ms, ds = tostring(date):match("^(%d%d%d%d)-(%d%d)-(%d%d)$")
  if not ys or not M.is_date(date) or not M.REPEAT_UNITS[unit] then
    return nil
  end
  local y, m, d = tonumber(ys), tonumber(ms), tonumber(ds)
  if unit == "d" or unit == "w" then
    -- noon: a change of the clock never moves the day
    local t = os.time({ year = y, month = m, day = d + n * (unit == "w" and 7 or 1), hour = 12 })
    return os.date("%Y-%m-%d", t) --[[@as string]]
  end
  local months = (y * 12 + (m - 1)) + n * (unit == "y" and 12 or 1)
  local ny, nm = math.floor(months / 12), months % 12 + 1
  -- the day after the last of the month, minus one: the length of month `nm`
  local last = tonumber(os.date("%d", os.time({ year = ny, month = nm + 1, day = 0, hour = 12 })))
  return ("%04d-%02d-%02d"):format(ny, nm, math.min(d, last))
end

---Whether the earliest day to begin (`start`) of a task is still to come on `today`.
---@param task { start?: string }
---@param today string  YYYY-MM-DD
---@return boolean
function M.not_started(task, today)
  return M.is_date(task.start) and M.is_date(today) and task.start > today
end

---The due date of the round after a finished one.
---With `repeat_from` `done` (the default) it counts from `done_date`; with `due` from the finished round's due date and
---goes on by whole intervals until the date is after `today` (a rhythm that fell behind skips the missed rounds). A
---round with no due date counts from `done_date` either way.
---
---A ladder (`1w,4w,12w`) takes the interval after the one of the finished round (`repeat_step`, absent: 1) and answers
---that step as the second value; after its last round there is none (nil). Counted from the due date it goes on by
---that interval once: a ladder skips no round.
---@param task { due?: string, repeat_every?: string, repeat_from?: string, repeat_step?: integer }
---@param done_date string
---@param today string
---@return string|nil due
---@return integer|nil step  # The round the next one is on the ladder; nil for a routine of one interval.
function M.next_round_due(task, done_date, today)
  local ladder = M.parse_repeat_steps(task.repeat_every)
  if not ladder then
    return nil
  end
  if #ladder > 1 then
    local step = (task.repeat_step or 1) + 1
    local s = ladder[step]
    if not s then
      return nil
    end
    local from = (task.repeat_from == "due" and M.is_date(task.due)) and task.due or done_date
    return M.add_interval(from, s.n, s.unit), step
  end
  local n, unit = ladder[1].n, ladder[1].unit
  if task.repeat_from == "due" and M.is_date(task.due) then
    local due = task.due
    for _ = 1, 100000 do
      due = M.add_interval(due, n, unit)
      if not due or due > today then
        return due
      end
    end
    return nil
  end
  return M.add_interval(done_date, n, unit)
end

---The most days an effort may name (ten years). A larger number is no effort: a sum of such numbers could not be
---written down (2^53 and more, or beyond a double), and one task file would take every document of the vault with it.
M.MAX_EFFORT_DAYS = 3650

---A commit reference as `commits` holds it: `<repo>@<sha>`, the sha 7-40 hex digits (`lib.nvim@46af3b5`). The repo
---is the name of the checkout, so a commit is found again on any machine.
---@param s any
---@return boolean
function M.is_commit_ref(s)
  if type(s) ~= "string" then
    return false
  end
  local repo, sha = s:match("^([%w][%w%._%-]*)@(%x+)$")
  return repo ~= nil and #sha >= 7 and #sha <= 40
end

---`XS`..`XL`, or days: `3d`, `0.5d` (up to `MAX_EFFORT_DAYS`).
---@param s any
---@return boolean
function M.is_effort(s)
  if type(s) ~= "string" then
    return false
  end
  if EFFORT_SET[s] == true then
    return true
  end
  if s:match("^%d+d$") == nil and s:match("^%d*%.%d+d$") == nil then
    return false
  end
  local days = tonumber(s:sub(1, -2))
  return days ~= nil and days <= M.MAX_EFFORT_DAYS
end

---Where an effort value sits on the common scale (see `EFFORT_DAYS`).
---@param effort any
---@return number|nil days  nil when `effort` is missing or not a valid effort
function M.effort_days(effort)
  if not M.is_effort(effort) then
    return nil
  end
  if EFFORT_DAYS[effort] then
    return EFFORT_DAYS[effort]
  end
  return tonumber((effort:gsub("d$", "")))
end

---@param s any
---@return integer|nil prio  1..3, or nil when `s` is no valid prio
function M.to_prio(s)
  if type(s) == "number" then
    s = tostring(s)
  end
  if type(s) == "string" and s:match("^[123]$") then
    return tonumber(s)
  end
  return nil
end

---@param s any
---@return integer|nil value  1..5, or nil when `s` is no valid value
function M.to_value(s)
  if type(s) == "number" then
    s = tostring(s)
  end
  if type(s) == "string" and s:match("^[1-5]$") then
    return tonumber(s)
  end
  return nil
end

---@param s any
---@return boolean
function M.is_actor(s)
  for _, a in ipairs(M.ACTORS) do
    if a == s then
      return true
    end
  end
  return false
end

---Who does the task: the written `actor`; else `me` for a task that waits for a decision (`status: decision`) or
---carries the tag `needs-user`; else `nil` ("unclear"). Like `categories`, this makes the existing vault filterable
---without touching a file.
---@param task Tasks.Task
---@return string|nil actor
function M.actor(task)
  if task.actor and M.is_actor(task.actor) then
    return task.actor
  end
  if task.status == "decision" then
    return "me"
  end
  for _, tag in ipairs(task.tags or {}) do
    if tag == "needs-user" then
      return "me"
    end
  end
  return nil
end

---Smallest effort a return-on-effort figure divides by (a task is never "free").
local ROI_MIN_DAYS = 0.25

---`value / max(effort_days, 0.25)`; `nil` when the task has no value or no (valid) effort. Derived, never stored; a
---task without an estimate has NO figure (not 0), so it cannot look worse or better than it is.
---@param task Tasks.Task
---@return number|nil roi
function M.roi(task)
  local days = M.effort_days(task.effort)
  if not task.value or not days then
    return nil
  end
  return task.value / math.max(days, ROI_MIN_DAYS)
end

---@param y integer
---@param m integer
---@return integer
local function days_in_month(y, m)
  if m == 2 then
    local leap = (y % 4 == 0 and y % 100 ~= 0) or y % 400 == 0
    return leap and 29 or 28
  end
  return (m == 4 or m == 6 or m == 9 or m == 11) and 30 or 31
end
M.days_in_month = days_in_month

---`YYYY-MM-DD` that is a real calendar date.
---@param s any
---@return boolean
---A time of day, `HH:MM` (00:00 to 23:59): the hour a reminder of its day is sent (`remind_at`).
---@param s any
---@return boolean
function M.is_time(s)
  return type(s) == "string"
    and (s:match("^[01]%d:[0-5]%d$") ~= nil or s:match("^2[0-3]:[0-5]%d$") ~= nil)
end

function M.is_date(s)
  if type(s) ~= "string" then
    return false
  end
  local ys, ms, ds = s:match("^(%d%d%d%d)-(%d%d)-(%d%d)$")
  if not ys then
    return false
  end
  local y = tonumber(ys) --[[@as integer]]
  local m = tonumber(ms) --[[@as integer]]
  local d = tonumber(ds) --[[@as integer]]
  return m >= 1 and m <= 12 and d >= 1 and d <= days_in_month(y, m)
end

---Days since 1970-01-01 of a valid `YYYY-MM-DD` (proleptic Gregorian).
---@param s string
---@return integer
local function day_number(s)
  local y, m, d = s:match("^(%d+)-(%d+)-(%d+)$")
  y, m, d = tonumber(y), tonumber(m), tonumber(d)
  if m <= 2 then
    y = y - 1
  end
  local era = math.floor(y / 400)
  local yoe = y - era * 400
  local mp = (m + 9) % 12
  local doy = math.floor((153 * mp + 2) / 5) + d - 1
  local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
  return era * 146097 + doe - 719468
end
M.day_number = day_number

---A day as a person types it: `YYYY-MM-DD`, `today`, or `<n>d` / `<n>w` (that many days / weeks ago).
---@param value string
---@param today string
---@return string|nil day
function M.day_word(value, today)
  if M.is_date(value) then
    return value
  end
  if value == "today" then
    return today
  end
  local n, unit = value:match("^(%d+)([dw])$")
  if n then
    return M.add_days(today, -tonumber(n) * (unit == "w" and 7 or 1))
  end
  return nil
end

---The date `n` days after (before, for a negative `n`) a valid `YYYY-MM-DD`.
---@param date string
---@param n integer
---@return string|nil date  nil when `date` is not a date
function M.add_days(date, n)
  if not M.is_date(date) or type(n) ~= "number" or n ~= math.floor(n) then
    return nil
  end
  local z = day_number(date) + n + 719468
  local era = math.floor(z / 146097)
  local doe = z - era * 146097
  local yoe = math.floor(
    (doe - math.floor(doe / 1460) + math.floor(doe / 36524) - math.floor(doe / 146096)) / 365
  )
  local y = yoe + era * 400
  local doy = doe - (365 * yoe + math.floor(yoe / 4) - math.floor(yoe / 100))
  local mp = math.floor((5 * doy + 2) / 153)
  local d = doy - math.floor((153 * mp + 2) / 5) + 1
  local m = mp < 10 and mp + 3 or mp - 9
  if m <= 2 then
    y = y + 1
  end
  return ("%04d-%02d-%02d"):format(y, m, d)
end

---What a person writes for a reminder: a date, or a number of days or weeks from `today` (`+3d`, `+2w`,
---at most a year), as the date it stands for.
---@param value any
---@param today string  `YYYY-MM-DD`
---@return string|nil date
---@return string|nil err
function M.resolve_remind(value, today)
  if type(value) ~= "string" then
    return nil, "remind must be a date (YYYY-MM-DD) or +<n>d / +<n>w, got " .. tostring(value)
  end
  if M.is_date(value) then
    return value, nil
  end
  local n, unit = value:match("^%+(%d+)([dw])$")
  if n then
    local days = tonumber(n) * (unit == "w" and 7 or 1)
    if days >= 0 and days <= 366 then
      local date = M.add_days(today, days)
      if date then
        return date, nil
      end
    end
    return nil, "remind is at most a year ahead: " .. value
  end
  return nil, ("remind '%s' is neither a date (YYYY-MM-DD) nor +<n>d / +<n>w"):format(value)
end

---Whole days from date `a` to date `b` (positive when `b` is later).
---@param a string
---@param b string
---@return integer|nil days  nil when either is not a valid date
function M.days_between(a, b)
  if not (M.is_date(a) and M.is_date(b)) then
    return nil
  end
  return day_number(b) - day_number(a)
end

---Today as `YYYY-MM-DD` (local time).
---@return string
function M.today()
  return os.date("%Y-%m-%d") --[[@as string]]
end

local trim = fsio.trim

---@type table<string, true>|nil  # the headings of the data sections, lower case (built at the first use)
local data_sections

---The first paragraph of a body: consecutive text lines, skipping blank lines,
---headings, single-line HTML comments and fenced code. Whitespace is collapsed.
---The sections `## Lernpunkte` and `## Level` (any heading of `tasks_nvim.lernbaum` and `tasks_nvim.lernlevel`, as
---they read them: a level-2 heading, up to the next heading of level 1 or 2) are data, not prose: they are skipped, so
---a path or a task that starts with its learning points has no summary made of checkbox lines. Checkbox items
---anywhere (`- [ ] …`, `1. [x] …`, with the indented lines below them) are skipped too: a checklist is no summary.
---@param body string
---@return string
function M.first_paragraph(body)
  if not data_sections then
    data_sections = {}
    for _, h in ipairs(require("tasks_nvim.lernbaum").HEADINGS) do
      data_sections[h:lower()] = true
    end
    for _, h in ipairs(require("tasks_nvim.lernlevel").HEADINGS) do
      data_sections[h:lower()] = true
    end
  end
  local para = {}
  local in_fence = false
  local skipping = false -- inside a data section
  local in_box = false -- below a checkbox item
  for line in (body .. "\n"):gmatch("([^\n]*)\n") do
    local t = trim(line)
    local hashes, name = t:match("^(#+)%s+(.-)%s*$")
    if hashes and not in_fence and #hashes <= 2 then
      skipping = #hashes == 2 and data_sections[name:lower()] == true
      if skipping and #para > 0 then
        break
      end
    end
    if skipping then
      -- inside a data section: skipped, its fences only counted (a `#` line in one is no heading)
      if t:match("^```") or t:match("^~~~") then
        in_fence = not in_fence
      end
    elseif t:match("^```") or t:match("^~~~") then
      in_fence = not in_fence
      if #para > 0 then
        break
      end
    elseif in_fence then
      if #para > 0 then
        break
      end
    elseif
      t == ""
      or t:match("^#+%s")
      or t:match("^<!%-%-.*%-%->$")
      -- a line of nothing but images (a pasted screenshot) is no text: its link is relative to the task's folder and
      -- would point nowhere from the index
      or (t:match("^!%[") and ((t:gsub("!%[[^%]]*%]%b()", ""))):match("^%s*$"))
    then
      in_box = false
      if #para > 0 then
        break
      end
    elseif
      t:match("^[-*+]%s+%[.%]")
      or t:match("^%d+[.)]%s+%[.%]")
      or (in_box and line:match("^%s"))
    then
      -- a checkbox item (and the indented lines below it) is a list to work through, not prose
      in_box = true
      if #para > 0 then
        break
      end
    else
      in_box = false
      para[#para + 1] = t
    end
  end
  return (fsio.clean(table.concat(para, " ")):gsub("%s+", " "))
end

---@param value any
---@param field string
---@param bad fun(code: string, msg: string)
---@return string|nil
local function as_text(value, field, bad)
  if value == nil then
    return nil
  end
  if type(value) ~= "string" then
    bad("field-type", field .. " must be text")
    return nil
  end
  local t = trim(fsio.clean(value))
  return t ~= "" and t or nil
end

---A scalar counts as a one-element list.
---@param value any
---@param field string
---@param bad fun(code: string, msg: string)
---@return string[]
local function as_list(value, field, bad)
  if value == nil then
    return {}
  end
  if type(value) == "string" then
    local t = trim(fsio.clean(value))
    return t ~= "" and { t } or {}
  end
  if type(value) == "table" then
    local out = {}
    for _, item in ipairs(value) do
      local t = type(item) == "string" and trim(fsio.clean(item)) or ""
      if t ~= "" then
        out[#out + 1] = t
      end
    end
    return out
  end
  bad("field-type", field .. " must be a list")
  return {}
end

---Whether `s` is a web address a `links` entry may hold: `http://` or `https://`, a host, no blank or control
---character. Nothing else (`javascript:`, `file:`, a relative path) is a link: a front end draws it clickable.
---@param s any
---@return boolean
---The most addresses a reminder is sent to (`remind_to`).
M.MAX_REMIND_TO = 10

---An e-mail address as `remind_to` takes it: `local@domain.tld`, at most 254 characters, no blank, no control, none of
---`<>,;"()[]\` (a list or a display name is no address), and a dot in the domain.
---@param s any
---@return boolean
function M.is_email(s)
  if type(s) ~= "string" or #s > 254 or s:find('[%s%c<>,;"()%[%]\\]') then
    return false
  end
  local localpart, domain = s:match("^([^@]+)@([^@]+)$")
  return localpart ~= nil
    and #localpart <= 64
    and domain:match("^[%w][%w%-%.]*%.[%a][%w%-]*$") ~= nil
    and not domain:find("..", 1, true)
end

function M.is_web_link(s)
  if type(s) ~= "string" or s:find("[%s%c]") then
    return false
  end
  local rest = s:match("^[Hh][Tt][Tt][Pp][Ss]?://(.+)$")
  return rest ~= nil and rest:match("^[^/?#]+") ~= nil
end

---Longest `cloud_refs` entry, in bytes.
M.MAX_CLOUD_REF = 500

---Device names Windows keeps for itself, whatever the extension behind them.
local RESERVED_NAMES = { con = true, prn = true, aux = true, nul = true }
for i = 0, 9 do
  RESERVED_NAMES["com" .. i] = true
  RESERVED_NAMES["lpt" .. i] = true
end

---Why `s` is no `cloud_refs` entry, or nil. An entry is `<service>:<path>`: the word of a service (`dropbox`,
---`onedrive`, a name of one's own), and a path below that service's folder with `/` between its names. Each device
---resolves it against its own folder, so nothing that could leave the folder or mean something else on another system
---is one: no absolute, drive or network path, no `..` or `.`, no backslash, colon or control character, no name
---Windows cannot hold.
---@param s any
---@return string|nil reason
function M.cloud_ref_problem(s)
  if type(s) ~= "string" then
    return "is not text"
  end
  if #s > M.MAX_CLOUD_REF then
    return ("is longer than %d bytes"):format(M.MAX_CLOUD_REF)
  end
  if s:find("%c") then
    return "holds a control character"
  end
  local service, path = s:match("^([%l][%l%d%-]*):(.*)$")
  if not service or #service < 2 or #service > 32 then
    return "does not start with the word of a service and a colon (dropbox:, onedrive:)"
  end
  if path == "" then
    return "names no path"
  end
  if path:find("\\", 1, true) then
    return "holds a backslash (the names are divided by /)"
  end
  if path:find('[:<>"|?*]') then
    return 'holds one of : < > " | ? *'
  end
  for seg in (path .. "/"):gmatch("([^/]*)/") do
    if seg == "" then
      return "has an empty name (a / at the start, at the end or twice)"
    end
    if seg == "." or seg == ".." then
      return "has a . or .. name"
    end
    if seg:find("[%. ]$") then
      return "has a name that ends in a dot or a blank"
    end
    if RESERVED_NAMES[(seg:match("^[^%.]*") or seg):lower()] then
      return "has a name Windows keeps for a device"
    end
  end
  return nil
end

---The words `icon:` may name (a front end draws its own sign for each); first the icons of the meetings.
---@type string[]
M.ICON_WORDS = {
  "call",
  "coffee",
  "handshake",
  "idea",
  "meeting",
  "people",
  "phone",
  "planning",
  "presentation",
  "review",
  "video",
  "workshop",
}

---The file types an `icon:` or `cover:` asset may have (lower case; the file name may write them in any case).
---@type string[]
M.IMAGE_EXTENSIONS = { "png", "jpg", "jpeg", "webp", "svg" }

---The longest `icon:` or `cover:` value, in bytes (an emoji sequence is far shorter, an asset path too).
M.MAX_ICON_BYTES = 200

---The code points of a UTF-8 text; nil when it is not valid UTF-8 (a stray or overlong byte, a surrogate).
---@param s string
---@return integer[]|nil
local function code_points(s)
  local out, i, n = {}, 1, #s
  while i <= n do
    local c = s:byte(i)
    local len, cp, min
    if c < 0x80 then
      len, cp, min = 1, c, 0
    elseif c >= 0xC2 and c <= 0xDF then
      len, cp, min = 2, c - 0xC0, 0x80
    elseif c >= 0xE0 and c <= 0xEF then
      len, cp, min = 3, c - 0xE0, 0x800
    elseif c >= 0xF0 and c <= 0xF4 then
      len, cp, min = 4, c - 0xF0, 0x10000
    else
      return nil
    end
    if i + len - 1 > n then
      return nil
    end
    for k = 1, len - 1 do
      local b = s:byte(i + k)
      if b < 0x80 or b > 0xBF then
        return nil
      end
      cp = cp * 64 + (b - 0x80)
    end
    if cp < min or cp > 0x10FFFF or (cp >= 0xD800 and cp <= 0xDFFF) then
      return nil
    end
    out[#out + 1] = cp
    i = i + len
  end
  return out
end

---Whether a code point starts an emoji: the pictographic blocks of Unicode (symbols, pictographs, dingbats,
---arrows, the few marks of Latin-1 and the CJK blocks that are emoji). Letters, digits and punctuation are not.
---@param cp integer
---@return boolean
local function is_pictograph(cp)
  return (cp >= 0x1F000 and cp <= 0x1FAFF and not (cp >= 0x1F1E6 and cp <= 0x1F1FF))
    or (cp >= 0x2600 and cp <= 0x27BF)
    or (cp >= 0x2300 and cp <= 0x23FF)
    or (cp >= 0x2190 and cp <= 0x21FF)
    or (cp >= 0x25A0 and cp <= 0x25FF)
    or (cp >= 0x2B00 and cp <= 0x2BFF)
    or (cp >= 0x2934 and cp <= 0x2935)
    or cp == 0x00A9
    or cp == 0x00AE
    or cp == 0x203C
    or cp == 0x2049
    or cp == 0x2122
    or cp == 0x2139
    or cp == 0x24C2
    or cp == 0x3030
    or cp == 0x303D
    or cp == 0x3297
    or cp == 0x3299
end

---Whether `s` is exactly one emoji: one grapheme cluster of an emoji sequence. That is a pictograph with an optional
---presentation selector (U+FE0F/FE0E), skin tone (U+1F3FB..1F3FF) and tag sequence (subdivision flags), several of
---those joined by U+200D (ZWJ: a family, a profession), a flag of two regional indicators, or a keycap (`1️⃣`).
---Two emoji side by side, a letter or an emoji with text after it are not.
---@param s any
---@return boolean
function M.is_emoji(s)
  if type(s) ~= "string" or s == "" or #s > M.MAX_ICON_BYTES then
    return false
  end
  local cps = code_points(s)
  if not cps then
    return false
  end
  local n = #cps
  local function is_ri(cp)
    return cp ~= nil and cp >= 0x1F1E6 and cp <= 0x1F1FF
  end
  -- a flag: exactly two regional indicators
  if is_ri(cps[1]) then
    return n == 2 and is_ri(cps[2])
  end
  -- a keycap: 0-9 # * with an optional U+FE0F and U+20E3
  local first = cps[1]
  if (first >= 0x30 and first <= 0x39) or first == 0x23 or first == 0x2A then
    return (n == 2 and cps[2] == 0x20E3) or (n == 3 and cps[2] == 0xFE0F and cps[3] == 0x20E3)
  end
  local i = 1
  while true do
    if not (cps[i] and is_pictograph(cps[i])) then
      return false
    end
    i = i + 1
    if cps[i] == 0xFE0F or cps[i] == 0xFE0E then
      i = i + 1
    end
    if cps[i] and cps[i] >= 0x1F3FB and cps[i] <= 0x1F3FF then
      i = i + 1
    end
    if cps[i] and cps[i] >= 0xE0020 and cps[i] <= 0xE007E then
      while cps[i] and cps[i] >= 0xE0020 and cps[i] <= 0xE007E do
        i = i + 1
      end
      if cps[i] ~= 0xE007F then
        return false
      end
      i = i + 1
    end
    if i > n then
      return true
    end
    if cps[i] ~= 0x200D then
      return false
    end
    i = i + 1
  end
end

---Why `s` is no asset of an `icon:` or `cover:` (nil when it is one): a file below `assets/` of the own folder (R14:
---no `..`, no backslash, no blank or control character) of an image type (`IMAGE_EXTENSIONS`).
---@param s string
---@param field string
---@return string|nil err
function M.asset_error(s, field)
  if #s > M.MAX_ICON_BYTES then
    return ("%s is longer than %d bytes"):format(field, M.MAX_ICON_BYTES)
  end
  if s:find("..", 1, true) or not s:match("^assets/[^%s%c\\]+$") or s:find("//", 1, true) then
    return ("%s must be a file below assets/ of its own folder, got '%s'"):format(field, s)
  end
  local ext = s:match("%.([%w]+)$")
  if not (ext and vim.tbl_contains(M.IMAGE_EXTENSIONS, ext:lower())) then
    return ("%s '%s' is no image (expected %s)"):format(
      field,
      s,
      table.concat(M.IMAGE_EXTENSIONS, ", ")
    )
  end
  return nil
end

---@class Tasks.Icon
---@field kind "emoji"|"asset"|"word"
---@field value string

---Read an `icon:` value: an emoji (one grapheme cluster, `is_emoji`), an image below `assets/` (`asset_error`) or a
---word of `ICON_WORDS`. The one reader of tasks, plans, projects, paths and meetings.
---@param value any  # The trimmed text of the field.
---@return Tasks.Icon|nil icon
---@return string|nil err  # Why the value is none of the three.
function M.icon_of(value)
  if type(value) ~= "string" or value == "" then
    return nil, "icon must be a text"
  end
  if value:match("^assets/") then
    local err = M.asset_error(value, "icon")
    if err then
      return nil, err
    end
    return { kind = "asset", value = value }, nil
  end
  if value:match("^[%w%-_]+$") and not value:match("^[%d#*]$") then
    if vim.tbl_contains(M.ICON_WORDS, value) then
      return { kind = "word", value = value }, nil
    end
    return nil,
      ("unknown icon '%s' (an emoji, a file below assets/ or one of %s)"):format(
        value,
        table.concat(M.ICON_WORDS, ", ")
      )
  end
  if M.is_emoji(value) then
    return { kind = "emoji", value = value }, nil
  end
  return nil,
    ("icon '%s' is neither one emoji, nor a file below assets/, nor one of %s"):format(
      value,
      table.concat(M.ICON_WORDS, ", ")
    )
end

---The slug of a task file: the filename without `.md`, and without the
---`YYYY-MM-DD_` prefix `done` gives files in `Backlog/`.
---@param path string
---@param location Tasks.Location
---@return string
function M.slug_of(path, location)
  local name = fsio.norm(path):match("([^/]*)$") or path
  name = name:gsub("%.md$", "")
  if location == "backlog" then
    name = name:gsub("^%d%d%d%d%-%d%d%-%d%d_", "")
  end
  return name
end

---The day a task was finished: the `YYYY-MM-DD_` prefix `done` gives the file in `Backlog/` (the folder's name for a
---folder task). nil for a file without a prefix, or one that is not a real calendar day.
---@param path string
---@return string|nil date
function M.done_date(path)
  local name = fsio.norm(path):match("([^/]*)$") or path
  local date = name:match("^(%d%d%d%d%-%d%d%-%d%d)_")
  if date and M.is_date(date) then
    return date
  end
  return nil
end

---Interpret the text of a task file.
---
---`ctx.path` and `ctx.area` are required; `ctx.location` defaults to
---`"roadmap"`; `ctx.slug` defaults to the one derived from the filename.
---Never raises on bad content.
---@param text string
---@param ctx { path: string, area: string, location?: Tasks.Location, slug?: string, nested?: boolean, folder?: boolean }
---@return Tasks.Task
function M.parse_text(text, ctx)
  local location = ctx.location or "roadmap"
  local slug = ctx.slug or M.slug_of(ctx.path, location)
  local errors, codes, warnings, hints = {}, {}, {}, {}

  ---@param code string
  ---@param msg string
  local function bad(code, msg)
    errors[#errors + 1] = msg
    codes[#codes + 1] = code
  end

  ---@type Tasks.Task
  local task = {
    id = ctx.area .. "/" .. slug,
    area = ctx.area,
    slug = slug,
    path = fsio.norm(ctx.path),
    location = location,
    folder = ctx.folder == true,
    title = slug,
    tags = {},
    category = {},
    scope = {},
    blocked_by = {},
    after = {},
    refs = {},
    links = {},
    code = {},
    summary = "",
    meta = {},
    errors = errors,
    error_codes = codes,
    warnings = warnings,
    hints = hints,
    valid = false,
  }

  if not vault.valid_slug(slug) then
    bad("slug", "filename is not a kebab-case ASCII slug: " .. fsio.clean(slug))
  end
  if ctx.nested then
    bad(
      "slug",
      "task file must lie directly in tasks/ or be <slug>/<slug>.md, not in another subfolder"
    )
  end

  local parsed, perr = fm.parse(text)
  if not parsed then
    bad("frontmatter-missing", "frontmatter unreadable: " .. tostring(perr))
  elseif not parsed.has_block then
    if parsed.unterminated then
      bad("frontmatter-missing", "frontmatter block is never closed (no closing ---)")
    elseif (text:match("^[^\n]*") or ""):find("!%[[^%]]*%]%(") then
      -- the paste of a screenshot replaced the opening `---` (it ran while the cursor stood in line 1)
      bad(
        "frontmatter-missing",
        "line 1 holds a pasted image link instead of the opening ---: delete that link and put the --- line back"
      )
    else
      bad("frontmatter-missing", "no frontmatter block")
    end
  else
    local meta = parsed.meta
    task.meta = meta
    for _, w in ipairs(parsed.warnings) do
      -- A key with an unsupported value is already an error below; its warning would only say the
      -- same thing twice. The key is read out of the warning (`... key 'k' ...`) and looked up: a loop
      -- over all opaque keys per warning is quadratic, 10 000 of them froze the editor for 7 s (SEC-32).
      local named = w:match("key '([^']*)'")
      local repeated = named ~= nil and parsed.opaque[named] ~= nil
      if not repeated then
        warnings[#warnings + 1] = w
      end
    end
    for key, reason in pairs(parsed.opaque) do
      bad("frontmatter-invalid", ("%s: unsupported value (%s)"):format(key, reason))
    end

    local title = as_text(meta.title, "title", bad)
    if title then
      task.title = title
      local tentry = parsed.by_key.title
      -- A quoted title ends at its closing quote, so a comment after it is a real comment.
      local quoted = tentry and tentry.raw:match("^[^:]*:%s*[\"']") ~= nil
      if tentry and tentry.comment and not quoted then
        -- `title: Fix bug #12` reads "Fix bug": a ` #` starts a YAML comment.
        hints[#hints + 1] = {
          code = "title-comment",
          msg = ("title ends at ' #' (the rest is a YAML comment: '%s'); quote the title if the # belongs to it"):format(
            vim.trim(tentry.comment)
          ),
        }
      end
    elseif meta.title == nil then
      bad("title-missing", "title is missing")
    else
      bad("title-missing", "title is empty")
    end

    local status = as_text(meta.status, "status", bad)
    if status then
      task.status = status
      if not M.is_status(status) then
        bad(
          "unknown-status",
          ("unknown status '%s' (expected %s)"):format(status, table.concat(M.STATUSES, ", "))
        )
      end
    elseif meta.status == nil then
      bad("status-missing", "status is missing")
    end

    local kind = as_text(meta.kind, "kind", bad)
    if kind then
      task.kind = kind
      if not M.is_kind(kind) then
        bad(
          "unknown-kind",
          ("unknown kind '%s' (expected %s)"):format(kind, table.concat(M.KINDS, ", "))
        )
      end
    end

    if meta.prio ~= nil then
      local prio = M.to_prio(meta.prio)
      if prio then
        task.prio = prio
      else
        bad("bad-prio", "prio must be 1, 2 or 3, got " .. vim.inspect(meta.prio))
      end
    end

    if meta.value ~= nil then
      local value = M.to_value(meta.value)
      if value then
        task.value = value
      else
        bad("bad-value", "value must be 1, 2, 3, 4 or 5, got " .. vim.inspect(meta.value))
      end
    end

    -- the XP of a learning task (`tasks_nvim.lernbaum`): its learning point counts it after the outcome
    if meta.xp ~= nil then
      local xp = lernbaum.to_xp(meta.xp)
      if xp then
        task.xp = xp
      else
        bad(
          "bad-xp",
          ("xp must be a whole number from 0 to %d, got %s"):format(
            lernbaum.MAX_XP,
            vim.inspect(meta.xp)
          )
        )
      end
    end

    local actor = as_text(meta.actor, "actor", bad)
    if actor then
      task.actor = actor
      if not M.is_actor(actor) then
        bad(
          "bad-actor",
          ("unknown actor '%s' (expected %s)"):format(actor, table.concat(M.ACTORS, ", "))
        )
      end
    end

    -- which model suits the work: only a recommendation, so a value that is no word leaves the task readable (no
    -- error): `check` says it as a hint (`bad-model`) and the task counts as one without a recommendation
    if meta.model ~= nil then
      task.model = M.model_word(meta.model)
      if not task.model then
        task.model_problem = M.model_error(
          type(meta.model) == "table" and vim.inspect(meta.model, { newline = " ", indent = "" })
            or meta.model
        )
      end
    end

    local effort = as_text(meta.effort, "effort", bad)
    if effort then
      task.effort = effort
      if not M.is_effort(effort) then
        bad("bad-effort", ("effort '%s' is neither XS..XL nor days like 0.5d"):format(effort))
      end
    end

    task.tags = as_list(meta.tags, "tags", bad)
    task.refs = as_list(meta.refs, "refs", bad)
    task.links = as_list(meta.links, "links", bad)
    for _, link in ipairs(task.links) do
      if not M.is_web_link(link) then
        bad("bad-link", ("links entry '%s' is not an http:// or https:// address"):format(link))
      end
    end
    task.cloud_refs = as_list(meta.cloud_refs, "cloud_refs", bad)
    for _, ref in ipairs(task.cloud_refs) do
      local why = M.cloud_ref_problem(ref)
      if why then
        bad("bad-cloud-ref", ("cloud_refs entry '%s' %s"):format(ref, why))
      end
    end
    task.code = as_list(meta.code, "code", bad)
    for _, place in ipairs(task.code) do
      local why = code_places.problem(place)
      if why then
        bad("bad-code", why)
      end
    end
    if #task.code > code_places.MAX then
      bad("bad-code", ("code holds %d places; at most %d"):format(#task.code, code_places.MAX))
    end
    task.category = as_list(meta.category, "category", bad)
    for _, c in ipairs(task.category) do
      if not M.is_category(c) then
        bad(
          "unknown-category",
          ("unknown category '%s' (expected %s)"):format(c, table.concat(M.CATEGORIES, ", "))
        )
      end
    end

    task.scope = as_list(meta.scope, "scope", bad)
    for _, c in ipairs(task.scope) do
      if not M.is_scope(c) then
        bad(
          "unknown-scope",
          ("unknown scope '%s' (expected %s)"):format(c, table.concat(M.SCOPES, ", "))
        )
      end
    end

    local severity = as_text(meta.severity, "severity", bad)
    if severity then
      task.severity = severity
      if not M.is_severity(severity) then
        bad(
          "unknown-severity",
          ("unknown severity '%s' (expected %s)"):format(severity, table.concat(M.SEVERITIES, ", "))
        )
      else
        local cats = {}
        for _, c in ipairs(M.categories(task)) do
          cats[c] = true
        end
        if not (cats.bug or cats.security) then
          hints[#hints + 1] = {
            code = "severity-without-bug-or-security",
            msg = "severity is meant for bug or security tasks (kind: bug, or category bug/security)",
          }
        end
      end
    end

    -- the learning point the task was promoted from (`tasks_nvim.promote`): `<container id>#<key>`
    local point = as_text(meta.point, "point", bad)
    if point then
      if M.parse_point(point) then
        task.point = point
      else
        bad("bad-point", ("point '%s' is not <area>/<slug>#<key>"):format(point))
      end
    end

    -- how a finished task ended; `check` gives the hints (an outcome on an open task is a note made in advance)
    local outcome = as_text(meta.outcome, "outcome", bad)
    if outcome then
      if M.is_outcome(outcome) then
        task.outcome = outcome
      else
        bad(
          "unknown-outcome",
          ("unknown outcome '%s' (expected %s)"):format(outcome, table.concat(M.OUTCOMES, ", "))
        )
      end
    end
    task.outcome_reason = as_text(meta.outcome_reason, "outcome_reason", bad)

    -- where it was worked on and where it was finished; what is no name of a machine stays as written, counts for
    -- none and is a hint, so one typo does not make the whole task unreadable
    if meta.worked_on ~= nil then
      task.worked_on = as_list(meta.worked_on, "worked_on", bad)
    end
    task.finished_on = as_text(meta.finished_on, "finished_on", bad)
    for _, name in ipairs(vim.list_extend({ task.finished_on }, task.worked_on or {})) do
      if not require("tasks_nvim.machines").name(name) then
        hints[#hints + 1] = {
          code = "bad-machine",
          msg = ("'%s' is no name of a machine (letters, digits, - and _; never an address)"):format(
            name
          ),
        }
      end
    end

    -- the CI state of the task's commits
    local ci = as_text(meta.ci, "ci", bad)
    if ci then
      if M.is_ci(ci) then
        task.ci = ci
      else
        bad(
          "unknown-ci",
          ("unknown ci '%s' (expected %s)"):format(ci, table.concat(M.CI_STATES, ", "))
        )
      end
    end

    -- what a parked task waits for from outside; only `parked` gives the key a meaning
    local waits_for = as_text(meta.waits_for, "waits_for", bad)
    if waits_for then
      task.waits_for = waits_for
      if not M.is_waits_for(waits_for) then
        bad("invalid-waits-for", M.waits_for_error(waits_for))
      elseif M.is_status(task.status) and task.status ~= "parked" then
        hints[#hints + 1] = {
          code = "waits-for-without-parked",
          msg = ("waits_for '%s' on a task that is %s: only a parked task waits (set status=parked or remove the key)"):format(
            waits_for,
            task.status
          ),
        }
      end
    end

    for _, field in ipairs({ "created", "updated", "remind", "due", "start", "started" }) do
      local date = as_text(meta[field], field, bad)
      if date then
        task[field] = date
        if not M.is_date(date) then
          bad("bad-date", ("%s '%s' is not a date (YYYY-MM-DD)"):format(field, date))
        end
      end
    end
    -- the addresses a reminder is sent to by e-mail; they belong to `remind`
    local remind_to = as_list(meta.remind_to, "remind_to", bad)
    if #remind_to > 0 then
      task.remind_to = remind_to
      for _, address in ipairs(remind_to) do
        if not M.is_email(address) then
          bad("bad-email", ("remind_to entry '%s' is not an e-mail address"):format(address))
        end
      end
      if #remind_to > M.MAX_REMIND_TO then
        bad(
          "bad-email",
          ("remind_to names %d addresses, at most %d"):format(#remind_to, M.MAX_REMIND_TO)
        )
      end
      if not M.is_date(meta.remind) then
        hints[#hints + 1] = {
          code = "remind-to-without-remind",
          msg = "remind_to without a remind day: nobody is reminded until remind is set (or remove the key)",
        }
      end
    end
    -- the hour a reminder is sent on its day; it belongs to `remind`
    local remind_at = as_text(meta.remind_at, "remind_at", bad)
    if remind_at then
      task.remind_at = remind_at
      if not M.is_time(remind_at) then
        bad("bad-time", ("remind_at '%s' is not a time of day (HH:MM)"):format(remind_at))
      elseif not M.is_date(task.remind) then
        hints[#hints + 1] = {
          code = "remind-at-without-remind",
          msg = ("remind_at %s without a remind day: it says nothing until remind is set (or remove the key)"):format(
            remind_at
          ),
        }
      end
    end
    if M.is_date(task.start) and M.is_date(task.due) and task.start > task.due then
      bad("start-after-due", ("start %s is after due %s"):format(task.start, task.due))
    end

    -- a routine: `repeat: 8w` makes `done` start the next round; `repeat_from` says where it counts from
    local every = as_text(meta["repeat"], "repeat", bad)
    -- `repeat_after`: the routine starts when that task, path or point is finished (its first `due` is written then)
    local after = as_text(meta.repeat_after, "repeat_after", bad)
    if after then
      task.repeat_after = after
      if not M.is_repeat_after(after) then
        bad(
          "bad-repeat",
          ("repeat_after '%s' is no id (<area>/<slug>) and no point of a path (<area>/<slug>#<key>)"):format(
            after
          )
        )
      elseif not every then
        hints[#hints + 1] = {
          code = "repeat-after-without-repeat",
          msg = "repeat_after without repeat does nothing",
        }
      end
    end
    -- `repeat_step`: the round of a ladder (`1w,4w,12w`) the open task is; written by `done`
    if meta.repeat_step ~= nil then
      local step = M.to_repeat_step(meta.repeat_step)
      local ladder = M.parse_repeat_steps(every)
      if not step then
        bad(
          "bad-repeat",
          ("repeat_step '%s' is no round (a whole number of 1 to %d)"):format(
            tostring(meta.repeat_step),
            M.REPEAT_STEPS_MAX
          )
        )
      elseif not ladder or #ladder < 2 then
        hints[#hints + 1] = {
          code = "repeat-step-without-ladder",
          msg = "repeat_step without a ladder in repeat (1w,4w,12w) does nothing",
        }
      elseif step > #ladder then
        bad(
          "bad-repeat",
          ("repeat_step %d is past the last round of repeat %s"):format(step, tostring(every))
        )
      else
        task.repeat_step = step
      end
    end
    if every then
      task.repeat_every = every
      if not M.is_repeat_steps(every) then
        bad("bad-repeat", M.repeat_steps_error(every))
      elseif not M.is_date(task.due) and not (after and M.is_repeat_after(after)) then
        hints[#hints + 1] = {
          code = "repeat-without-due",
          msg = ("repeat '%s' on a task with no due date: the first round has no deadline (set due=YYYY-MM-DD)"):format(
            every
          ),
        }
      end
    end
    local from = as_text(meta.repeat_from, "repeat_from", bad)
    if from then
      task.repeat_from = from
      if not M.is_repeat_from(from) then
        bad("bad-repeat", ("repeat_from '%s' is neither done nor due"):format(from))
      elseif not every then
        hints[#hints + 1] = {
          code = "repeat-from-without-repeat",
          msg = "repeat_from without repeat does nothing",
        }
      end
    end

    -- A reference is an id or an Obsidian wikilink (`tasks_nvim.wikilinks`): `[[<area>/<slug>]]` is the id here, a
    -- bare `[[<slug>]]` needs the vault and is left for `scan` to settle (`task.wikilinks`).
    ---@type { field: string, index?: integer, slug: string, raw: string }[]
    local pending = {}
    ---@param field "blocked_by"|"after"
    ---@param code string
    ---@return string[]
    local function references(field, code)
      local list = as_list(meta[field], field, bad)
      for i, ref in ipairs(list) do
        local form, value = wikilinks.read(ref)
        if form == "id" then
          list[i] = value
        elseif form == "slug" then
          pending[#pending + 1] = { field = field, index = i, slug = value, raw = ref }
        elseif form == "bad" then
          bad(code, field .. ": " .. value)
        else
          local _, ref_slug, id_err = vault.parse_id(ref)
          if id_err or not ref_slug then
            bad(code, field .. ": " .. (id_err or ("expected <area>/<slug>, got " .. ref)))
          end
        end
      end
      return list
    end
    task.blocked_by = references("blocked_by", "bad-blocked-by")
    task.after = references("after", "bad-after")
    if meta.order ~= nil then
      local n = tonumber(meta.order)
      if n and n == n and n > -math.huge and n < math.huge then
        task.order = n
      else
        bad(
          "bad-order",
          "order must be a number (2.5 slots a task between 2 and 3), got "
            .. vim.inspect(meta.order)
        )
      end
    end

    local plan_ref = as_text(meta.plan, "plan", bad)
    if plan_ref then
      local form, value = wikilinks.read(plan_ref)
      if form == "id" then
        task.plan = value
      elseif form == "slug" then
        pending[#pending + 1] = { field = "plan", slug = value, raw = plan_ref }
      elseif form == "bad" then
        bad("bad-plan", "plan: " .. value)
      else
        local _, plan_slug, plan_err = vault.parse_id(plan_ref)
        if plan_err or not plan_slug then
          bad("bad-plan", "plan: " .. (plan_err or ("expected <area>/<slug>, got " .. plan_ref)))
        else
          task.plan = plan_ref
        end
      end
    end
    -- `project:` is the other way to belong somewhere: a task of the project itself, in no plan of it
    local project_ref = as_text(meta.project, "project", bad)
    if project_ref then
      local form, value = wikilinks.read(project_ref)
      if form == "id" then
        task.project = value
      elseif form == "slug" then
        pending[#pending + 1] = { field = "project", slug = value, raw = project_ref }
      elseif form == "bad" then
        bad("bad-project", "project: " .. value)
      else
        local _, project_slug, project_err = vault.parse_id(project_ref)
        if project_err or not project_slug then
          bad(
            "bad-project",
            "project: " .. (project_err or ("expected <area>/<slug>, got " .. project_ref))
          )
        else
          task.project = project_ref
        end
      end
    end
    -- the plans the task plays into (`tasks_nvim.touches`): never a membership, never a blocker
    if meta.touches ~= nil then
      local read = require("tasks_nvim.touches").read(as_list(meta.touches, "touches", bad), bad)
      task.touches, task.touches_raw = read.ids, read.raw
      for _, p in ipairs(read.pending) do
        pending[#pending + 1] = { field = "touches", index = p.index, slug = p.slug, raw = p.raw }
      end
    end
    task.wikilinks = #pending > 0 and pending or nil
    local phase = as_text(meta.phase, "phase", bad)
    if phase then
      local phase_err = vault.slug_error("phase", phase)
      if phase_err then
        bad("bad-phase", phase_err)
      else
        task.phase = phase
      end
    end

    if type(meta.done_in) == "table" then
      task.done_in = table.concat(as_list(meta.done_in, "done_in", bad), ", ")
    else
      task.done_in = as_text(meta.done_in, "done_in", bad)
    end

    -- Every commit made for the task, `repo@sha` each. A malformed entry stays in the list (the reader sees what was
    -- written) and is reported as a hint, so one typo does not make the whole task unreadable.
    task.commits = as_list(meta.commits, "commits", bad)
    for _, c in ipairs(task.commits) do
      if not M.is_commit_ref(c) then
        hints[#hints + 1] = {
          code = "bad-commit",
          msg = ("commit '%s' is not <repo>@<sha> (7-40 hex digits)"):format(c),
        }
      end
    end

    task.summary = as_text(meta.summary, "summary", bad) or M.first_paragraph(parsed.body)

    -- What the task stands for: an icon (emoji, asset or word) and a large picture (`cover`)
    local icon_text = as_text(meta.icon, "icon", bad)
    if icon_text then
      local icon, icon_err = M.icon_of(icon_text)
      if icon then
        task.icon = icon
      else
        bad("bad-icon", icon_err)
      end
    end
    local cover = as_text(meta.cover, "cover", bad)
    if cover then
      local cover_err = M.asset_error(cover, "cover")
      if cover_err then
        bad("bad-cover", cover_err)
      else
        task.cover = cover
      end
    end

    -- The optional `## Plan` section: progress only. A task without it is complete, nothing is said about it.
    task.plan_steps = steps.parse(parsed.body)
    if task.plan_steps then
      local uncovered = steps.uncovered_acceptance(parsed.body)
      if #uncovered > 0 then
        hints[#hints + 1] = {
          code = "plan-acceptance-uncovered",
          msg = ("acceptance point(s) %s are covered by no step of the plan (-- Acceptance n)"):format(
            table.concat(uncovered, ", ")
          ),
        }
      end
    end

    -- The optional `## Offene Fragen` section: what a person still has to decide. Said once per problem, as a hint.
    task.questions = questions.parse(parsed.body)
    -- The optional test-sheet block of testing.nvim: what the last report said about the sheets of the task.
    task.sheets = sheets.parse(parsed.body)
    if task.questions then
      for _, msg in ipairs(task.questions.problems) do
        hints[#hints + 1] = { code = "question-problem", msg = msg }
      end
    end
  end

  task.valid = #errors == 0
  return task
end

---Read a frontmatter value as one trimmed line of text (`nil` when absent or empty; a wrong type is reported
---through `bad`). Shared with the plan files (`tasks_nvim.plans`).
---@param value any
---@param field string
---@param bad fun(code: string, msg: string)
---@return string|nil
function M.field_text(value, field, bad)
  return as_text(value, field, bad)
end

---Read a frontmatter value as a list of trimmed strings (a single string is a list of one). Shared with the plan
---files.
---@param value any
---@param field string
---@param bad fun(code: string, msg: string)
---@return string[]
function M.field_list(value, field, bad)
  return as_list(value, field, bad)
end

---Parsed files by path: `{ sec, nsec, size, ctx, task }`. A file is parsed again when its mtime, size or the way
---it is read (`ctx`) changed.
---@type table<string, { sec: integer, nsec: integer, size: integer, ctx: string, task: Tasks.Task }>
local parsed = {}
local parsed_count = 0
---How many entries were put into `parsed` (a run that put none has nothing new to keep on disk).
local parsed_puts = 0

---Entries kept at most (about 4 KB each). A full table takes no new file but keeps what it has: clearing it on
---overflow emptied it on every scan of a vault with more files than this, so nothing was ever served from it.
M.PARSE_CACHE_MAX = 20000

---A full table drops the entries of files that are gone (`done` moves every finished file, so a long-running engine
---gathers dead paths) at most this often (seconds): the look is a stat per entry.
M.PARSE_CACHE_PRUNE_SECONDS = 300
local pruned_at = nil

---Drop the entries whose file is gone, when the last such look is long enough ago.
local function prune_parsed()
  local now = os.time()
  if pruned_at and now - pruned_at < M.PARSE_CACHE_PRUNE_SECONDS then
    return
  end
  pruned_at = now
  local uv = vim.uv or vim.loop
  for path in pairs(parsed) do
    if not uv.fs_lstat(path) then
      parsed[path] = nil
      parsed_count = parsed_count - 1
    end
  end
end

---A file this young may still change within the timestamp's resolution (FAT: 2 s) without its mtime moving, so
---it is never trusted from the cache (the same rule git applies to "racily clean" files).
local RACY_SECONDS = 2

---Forget every parsed file (specs that rewrite a file within the racy window need no call: such files are not cached).
function M.reset_parse_cache()
  parsed, parsed_count, pruned_at = {}, 0, nil
end

---How many entries `from_file` has put into the parse table so far (imports do not count).
---@return integer
function M.parse_cache_puts()
  return parsed_puts
end

---The parse table as plain data (`tasks_nvim.parse_store` writes it to disk): the entries of the files below `prefix`.
---@param prefix string  # a folder path ending in `/`
---@return table<string, table>
function M.parse_cache_export(prefix)
  local out = {}
  for path, hit in pairs(parsed) do
    if path:sub(1, #prefix) == prefix then
      out[path] = hit
    end
  end
  return out
end

---Take entries from `parse_cache_export` (read back from disk) into the parse table. An entry is used only as an
---in-process one is: the file's mtime, size and read context must match when it is asked for. A malformed entry is
---skipped, a path already known keeps its own entry (it was parsed in this process, so it is the newer one).
---@param entries table<string, table>
---@return integer taken
function M.parse_cache_import(entries)
  local taken = 0
  for path, hit in pairs(entries) do
    if
      type(path) == "string"
      and type(hit) == "table"
      and type(hit.sec) == "number"
      and type(hit.nsec) == "number"
      and type(hit.size) == "number"
      and type(hit.ctx) == "string"
      and type(hit.task) == "table"
      and parsed[path] == nil
      and parsed_count < M.PARSE_CACHE_MAX
    then
      parsed[path] = hit
      parsed_count = parsed_count + 1
      taken = taken + 1
    end
  end
  return taken
end

---@param ctx table
---@return string
local function ctx_key(ctx)
  return table.concat({
    ctx.area or "",
    ctx.location or "",
    ctx.slug or "",
    ctx.nested and "n" or "-",
    ctx.folder and "f" or "-",
  }, "\0")
end

---Read and interpret one task file. An unreadable file yields an invalid task
---carrying the read error, never a raise. A file whose mtime and size did not change since the last call is not read
---and parsed again: the previous result is returned as a fresh copy (a scan of the vault is mostly unchanged files).
---@param path string
---@param ctx { area: string, location?: Tasks.Location, slug?: string, nested?: boolean, folder?: boolean }
---@return Tasks.Task
function M.from_file(path, ctx)
  local uv = vim.uv or vim.loop
  local key = ctx_key(ctx)
  -- `lstat`, not `stat`: one call tells a link from a file and gives the mtime and size of a file.
  local st = uv.fs_lstat(path)
  -- A link in the vault is a way out of it (a task that is really some other file, read and written through the
  -- vault): it is not followed. `check` reports it as `symlink-task`.
  if st and st.type == "link" then
    local task = M.parse_text("", vim.tbl_extend("force", { path = path }, ctx))
    task.errors = {
      "the task file is a symbolic link or junction; it is not read (the vault must not point outside itself)",
    }
    task.error_codes = { "symlink-task" }
    task.valid = false
    return task
  end
  local mtime = st and st.mtime
  if st and mtime and st.type == "file" then
    local hit = parsed[path]
    if
      hit
      and hit.sec == mtime.sec
      and hit.nsec == mtime.nsec
      and hit.size == st.size
      and hit.ctx == key
    then
      return vim.deepcopy(hit.task)
    end
  end
  local full = vim.tbl_extend("force", { path = path }, ctx)
  -- the `lstat` above already tells a regular file (a link returned before): no second stat for the read
  local text, err, reason = fsio.read(path, st and st.type == "file" and st or nil)
  if not text then
    local task = M.parse_text("", full)
    task.errors = { "cannot read file: " .. tostring(err) }
    task.error_codes = { reason == fsio.ONLINE_ONLY and "file-online-only" or "unreadable" }
    task.valid = false
    return task
  end
  local task = M.parse_text(text, full)
  -- the version of exactly the bytes that were parsed (a later write compares against it; no second read, no race)
  task.etag = fsio.etag(text)
  task.damaged = fsio.is_damaged(text) or nil
  if st and mtime and st.type == "file" and mtime.sec < os.time() - RACY_SECONDS then
    local known = parsed[path] ~= nil
    if not known and parsed_count >= M.PARSE_CACHE_MAX then
      prune_parsed()
    end
    if known or parsed_count < M.PARSE_CACHE_MAX then
      if not known then
        parsed_count = parsed_count + 1
      end
      parsed[path] =
        { sec = mtime.sec, nsec = mtime.nsec, size = st.size, ctx = key, task = vim.deepcopy(task) }
      parsed_puts = parsed_puts + 1
    end
  end
  return task
end

---@param task Tasks.Task
---@return integer
local function status_rank(task)
  return STATUS_RANK[task.status or ""] or (#M.STATUSES + 1)
end

---The tie-breaks every order ends with: area, slug, path. Total, so a sort is
---deterministic whatever order the files were found in.
---@param a Tasks.Task
---@param b Tasks.Task
---@return boolean
local function by_name(a, b)
  if a.area ~= b.area then
    return a.area < b.area
  end
  if a.slug ~= b.slug then
    return a.slug < b.slug
  end
  return a.path < b.path
end

---Default ordering: status rank, prio, area, slug, path.
---@param a Tasks.Task
---@param b Tasks.Task
---@return boolean
function M.compare(a, b)
  local ra, rb = status_rank(a), status_rank(b)
  if ra ~= rb then
    return ra < rb
  end
  local pa, pb = a.prio or NO_PRIO_RANK, b.prio or NO_PRIO_RANK
  if pa ~= pb then
    return pa < pb
  end
  return by_name(a, b)
end

---Sorts after every real effort: a task without a (valid) effort is the last of its prio.
local NO_EFFORT_DAYS = math.huge

---Status rank, prio, effort ascending, area, slug, path: important and small
---first. A task without a (valid) effort comes last within its prio.
---@param a Tasks.Task
---@param b Tasks.Task
---@return boolean
function M.compare_prio_effort(a, b)
  local ra, rb = status_rank(a), status_rank(b)
  if ra ~= rb then
    return ra < rb
  end
  local pa, pb = a.prio or NO_PRIO_RANK, b.prio or NO_PRIO_RANK
  if pa ~= pb then
    return pa < pb
  end
  local ea = M.effort_days(a.effort) or NO_EFFORT_DAYS
  local eb = M.effort_days(b.effort) or NO_EFFORT_DAYS
  if ea ~= eb then
    return ea < eb
  end
  return by_name(a, b)
end

---Severity first (critical, high, medium, low, none), then the default order.
---@param a Tasks.Task
---@param b Tasks.Task
---@return boolean
function M.compare_severity(a, b)
  -- A missing or unknown severity ranks 0 and so comes after every real one.
  local sa = a.severity and SEVERITY_RANK[a.severity] or 0
  local sb = b.severity and SEVERITY_RANK[b.severity] or 0
  if sa ~= sb then
    return sa > sb
  end
  return M.compare(a, b)
end

---Return on effort first (highest `value / effort`), tasks without a figure after the ones with one, then the
---default order.
---@param a Tasks.Task
---@param b Tasks.Task
---@return boolean
function M.compare_roi(a, b)
  local ra, rb = M.roi(a), M.roi(b)
  if ra and rb then
    if ra ~= rb then
      return ra > rb
    end
  elseif ra or rb then
    return ra ~= nil
  end
  return M.compare(a, b)
end

---Earliest due date first; a task without one follows, in the default order (so does a tie).
---@param a Tasks.Task
---@param b Tasks.Task
---@return boolean
local function compare_due(a, b)
  local da, db = M.is_date(a.due) and a.due or nil, M.is_date(b.due) and b.due or nil
  if da and db and da ~= db then
    return da < db
  end
  if (da ~= nil) ~= (db ~= nil) then
    return da ~= nil
  end
  return M.compare(a, b)
end

---By a date field in either direction. A task without the date comes last in both; a tie is the default order.
---@param field string
---@param newest_first boolean
---@return fun(a: Tasks.Task, b: Tasks.Task): boolean
local function by_date(field, newest_first)
  return function(a, b)
    local da = M.is_date(a[field]) and a[field] or nil
    local db = M.is_date(b[field]) and b[field] or nil
    if da and db and da ~= db then
      if newest_first then
        return da > db
      end
      return da < db
    end
    if (da ~= nil) ~= (db ~= nil) then
      return da ~= nil
    end
    return M.compare(a, b)
  end
end

---Alphabetical regardless of case; a tie is the default order.
---@param a Tasks.Task
---@param b Tasks.Task
---@return boolean
local function compare_title(a, b)
  local ta, tb = tostring(a.title or ""):lower(), tostring(b.title or ""):lower()
  if ta ~= tb then
    return ta < tb
  end
  return M.compare(a, b)
end

---`frecency` here is only the fallback (no scores known: the default order);
---`M.sort` builds the real comparator from the scores it is given.
---@type table<string, fun(a: Tasks.Task, b: Tasks.Task): boolean>
local COMPARATORS = {
  default = M.compare,
  ["prio-effort"] = M.compare_prio_effort,
  severity = M.compare_severity,
  roi = M.compare_roi,
  frecency = M.compare,
  due = compare_due,
  ["created-desc"] = by_date("created", true),
  ["created-asc"] = by_date("created", false),
  ["updated-desc"] = by_date("updated", true),
  ["updated-asc"] = by_date("updated", false),
  remind = by_date("remind", false),
  title = compare_title,
}

---Highest frecency score first; equal (or no) scores fall back to the default order.
---@param scores table<string, number>
---@return fun(a: Tasks.Task, b: Tasks.Task): boolean
local function compare_frecency(scores)
  return function(a, b)
    local sa, sb = scores[a.id] or 0, scores[b.id] or 0
    if sa ~= sb then
      return sa > sb
    end
    return M.compare(a, b)
  end
end

---Check a `--sort` word; `nil` and `""` mean the default.
---@param name any
---@return string|nil order
---@return string|nil err
function M.parse_sort(name)
  if name == nil or name == "" then
    return "default", nil
  end
  if type(name) == "string" and COMPARATORS[name] then
    return name, nil
  end
  return nil,
    ("unknown --sort '%s' (expected %s)"):format(tostring(name), table.concat(M.SORTS, ", "))
end

---Sort in place and return the list. `order` is one of `M.SORTS` (default:
---`default`); an unknown word sorts like the default.
---
---`frecency` ranks by `opts.scores` (task id -> score, highest first; unscored
---tasks follow in the default order). Without `opts.scores` the scores come from
---the frecency file (`tasks.frecency.load_scores`), so `list --sort=frecency`
---and `:Tasks list --sort=frecency` need no extra wiring; a missing or
---broken file just means no scores, i.e. the default order.
---@param tasks Tasks.Task[]
---@param order? string
---@param opts? { scores?: table<string, number> }
---@return Tasks.Task[]
function M.sort(tasks, order, opts)
  if order == "frecency" then
    local scores = opts and opts.scores
    if scores == nil then
      local ok, loaded = pcall(function()
        return require("tasks_nvim.frecency").load_scores()
      end)
      scores = ok and loaded or {}
    end
    table.sort(tasks, compare_frecency(scores))
    return tasks
  end
  table.sort(tasks, COMPARATORS[order or "default"] or M.compare)
  return tasks
end

---@param value any
---@return table<any, boolean>|nil set
local function to_set(value)
  if value == nil then
    return nil
  end
  local set = {}
  if type(value) == "table" then
    for _, v in ipairs(value) do
      set[v] = true
    end
  else
    set[value] = true
  end
  return set
end

---@param task Tasks.Task
---@param today string
---@param days integer
---@return boolean
local function is_stale(task, today, days)
  local last = task.updated or task.created
  if not last then
    return true
  end
  local age = M.days_between(last, today)
  return age == nil or age >= days
end

---The next open status after `cur`, wrapping around; an unknown or missing status starts at the first.
---@param cur string|nil
---@return string
function M.cycle_status(cur)
  for i, s in ipairs(M.OPEN_STATUSES) do
    if s == cur then
      return M.OPEN_STATUSES[i % #M.OPEN_STATUSES + 1]
    end
  end
  return M.OPEN_STATUSES[1]
end

---The next prio after `cur`: none -> 1 -> 2 -> 3 -> none (`nil` = remove the key).
---@param cur integer|nil
---@return integer|nil
function M.cycle_prio(cur)
  if cur == nil then
    return M.PRIOS[1]
  end
  for i, p in ipairs(M.PRIOS) do
    if p == cur then
      return M.PRIOS[i + 1]
    end
  end
  return M.PRIOS[1]
end

---Keep the tasks matching every given criterion. Does not reorder.
---@param tasks Tasks.Task[]
---@param f? Tasks.Filter
---@return Tasks.Task[]
---@return Tasks.StalenessReport|nil stale_report  # Only when `f.stale_refs` asked for the check.
function M.filter(tasks, f)
  f = f or {}
  local status, kind, area = to_set(f.status), to_set(f.kind), to_set(f.area)
  local prio, tag = to_set(f.prio), to_set(f.tag)
  local not_tag = to_set(f.not_tag)
  local category = to_set(f.category)
  local effort, severity = to_set(f.effort), to_set(f.severity)
  local outcome = to_set(f.outcome)
  local models = to_set(f.model)
  local ci = to_set(f.ci)
  local value, actor = to_set(f.value), to_set(f.actor)
  local waits_for = to_set(f.waits_for)
  local plan_set, phase_set = to_set(f.plan), to_set(f.phase)
  local project_set = to_set(f.project)
  local plan_projects = f.plan_projects
  if project_set and not plan_projects then
    -- a task is in the project of its plan: the plan files tell. Read at each call and not kept on the filter: a
    -- filter outlives the files (the dashboard holds one), a plan may change its project meanwhile
    local files = require("tasks_nvim.plans").all({ root = f.ref_opts and f.ref_opts.root }) or {}
    plan_projects = require("tasks_nvim.projects").plan_projects(files)
  end
  local sheet_set = to_set(f.sheet)
  local claimed_set = to_set(f.claimed)
  local claim_classes = f.claim_classes
  if claimed_set and not claim_classes then
    -- the claims live beside the task files (`.claims/`): read at each call, as the plan files above
    local vroot = require("tasks_nvim.vault").root({ root = f.ref_opts and f.ref_opts.root })
    claim_classes = vroot and require("tasks_nvim.claims").classes(vroot) or {}
  end
  local effort_max = f.effort_max and M.effort_days(f.effort_max) or nil
  local effort_min = f.effort_min and M.effort_days(f.effort_min) or nil
  local missing = to_set(f.missing)
  local today = f.today or M.today()
  -- `--stale=refs`: the caller may hand in a ready map (`f.ref_stale`); else the
  -- files the tasks reference are looked at once, below, after every other
  -- criterion has narrowed the list (each ref costs stats, each repo a git call).
  local ref_stale = f.ref_stale

  local out = {}
  local held = f.held
  local shown_status = held and require("tasks_nvim.claims").shown_status
  for _, t in ipairs(tasks) do
    local keep = true
    local st = t.status
    if shown_status then
      st = shown_status(st, held[t.id])
    end
    if status and not (st and status[st]) then
      keep = false
    elseif kind and not (t.kind and kind[t.kind]) then
      keep = false
    elseif area and not area[t.area] then
      keep = false
    elseif prio and not (t.prio and prio[t.prio]) then
      keep = false
    elseif f.prio_max and not (t.prio and t.prio <= f.prio_max) then
      keep = false
    elseif tag then
      keep = false
      for _, name in ipairs(t.tags) do
        if tag[name] then
          keep = true
          break
        end
      end
    end
    if keep and not_tag then
      for _, name in ipairs(t.tags) do
        if not_tag[name] then
          keep = false
          break
        end
      end
    end
    if keep and category then
      keep = false
      for _, c in ipairs(M.categories(t)) do
        if category[c] then
          keep = true
          break
        end
      end
    end
    if keep and effort and not (t.effort and effort[t.effort]) then
      keep = false
    end
    if keep and effort_max then
      local days = M.effort_days(t.effort)
      keep = days ~= nil and days <= effort_max
    end
    if keep and effort_min then
      local days = M.effort_days(t.effort)
      keep = days ~= nil and days >= effort_min
    end
    -- what is not written: any of the named keys (an effort that is no size or days counts as missing, as for
    -- `unestimated`)
    if keep and missing then
      keep = (missing.prio and t.prio == nil)
        or (missing.effort and M.effort_days(t.effort) == nil)
        or (missing.value and t.value == nil)
        or false
    end
    if keep and severity and not (t.severity and severity[t.severity]) then
      keep = false
    end
    if keep and outcome and not outcome[t.outcome or "none"] then
      keep = false
    end
    if keep and ci and not ci[t.ci or "none"] then
      keep = false
    end
    if keep and models and not models[t.model or "none"] then
      keep = false
    end
    if keep and value and not (t.value and value[t.value]) then
      keep = false
    end
    if keep and f.value_min and not (t.value and t.value >= f.value_min) then
      keep = false
    end
    if keep and actor then
      -- `none` matches the tasks nobody classified (not even by derivation).
      local who = M.actor(t) or "none"
      keep = actor[who] == true
    end
    if keep and waits_for then
      -- only a parked task waits; `none` matches the parked ones that name no reason
      keep = t.status == "parked" and waits_for[t.waits_for or M.WAITS_FOR_NONE] == true
    end
    if keep and plan_set and not (t.plan and plan_set[t.plan]) then
      keep = false
    end
    if keep and phase_set and not (t.phase and phase_set[t.phase]) then
      keep = false
    end
    if keep and project_set then
      local project = t.project or (t.plan and plan_projects[t.plan])
      if not (project and project_set[project]) then
        keep = false
      end
    end
    -- the test-sheet block: its state, `any` for a task that has one, `none` for a task without it
    if
      keep
      and sheet_set
      and not (
        (t.sheets and (sheet_set.any or sheet_set[t.sheets.state]))
        or (t.sheets == nil and sheet_set.none)
      )
    then
      keep = false
    end
    -- the claim: own, foreign, or none (free or expired)
    if keep and claimed_set then
      local claim = claim_classes[t.id]
      if not claimed_set[claim and claim.class or "none"] then
        keep = false
      end
    end
    if keep and f.unestimated and t.value ~= nil and M.effort_days(t.effort) ~= nil then
      keep = false
    end
    if keep and f.blocked and not (t.status == "blocked" or #t.blocked_by > 0) then
      keep = false
    end
    -- the dates: overdue (due before today), due before a day, a start after a day; a task without the date never matches
    if keep and f.overdue and not (M.is_date(t.due) and t.due < today) then
      keep = false
    end
    if keep and f.due_before and not (M.is_date(t.due) and t.due < f.due_before) then
      keep = false
    end
    if keep and f.starts_after and not (M.is_date(t.start) and t.start > f.starts_after) then
      keep = false
    end
    -- a reminder that is due: its date is today or earlier
    if keep and f.reminders and not (M.is_date(t.remind) and t.remind <= today) then
      keep = false
    end
    if keep and f.stale and not is_stale(t, today, f.stale) then
      keep = false
    end
    if keep and f.stale_refs and ref_stale and not ref_stale[t.id] then
      keep = false
    end
    if keep then
      out[#out + 1] = t
    end
  end

  ---@type Tasks.StalenessReport|nil
  local stale_report
  if f.stale_refs and not ref_stale then
    local staleness = require("tasks_nvim.staleness")
    local ok, report = pcall(staleness.compute, out, f.ref_opts)
    if not ok then
      -- Fail open: an optional signal that cannot be read must not look like "nothing is stale". Every task
      -- with refs stays in the list, marked as unverified.
      report = staleness.unverified_report(out, report)
    end
    ---@cast report Tasks.StalenessReport
    stale_report = report
    local dated = {}
    for _, t in ipairs(out) do
      if report.stale[t.id] then
        dated[#dated + 1] = t
      end
    end
    out = dated
  end
  return out, stale_report
end

return M
