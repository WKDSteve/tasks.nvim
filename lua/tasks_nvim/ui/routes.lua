---@module 'tasks_nvim.ui.routes'
---@brief The composer routes and argument types of `:Tasks` (and, nested as `tasks` / `task <verb>` / `open`, for a host that mounts them under its own verb).
---@description
--- Declares the grammar of the task commands for
--- `lib.nvim.bindings.usercmd.composer` -- one route tree, from which
--- dispatch, `<Tab>` completion and the generated usage text all come. The
--- handlers live in `tasks_cmd`; the engine they call is the plugin `tasks.nvim` (`tasks_nvim.*`).
---
--- Grammar (verb-first, concept section 5.1):
---  - `tasks [<area>|all] [--status= --prio= --kind= --tag= --stale= --blocked] [--to= --format=]`
---  - `tasks index [<area>|--all] [--check]`
---  - `task new [<area> [title...]] [kind= prio= effort= tags= status=]` (no area: the form)
---  - `task set <id> key=value ...`, `task done <id> [done_in= date= --yes]`
---  - `task template [--to=]`, `task open <id>`, `task preview <id>` (mdview)
---  - `open <area> [tasks|roadmap|backlog|handover|notes|all] [--action= --list --to=]`
---
--- Argument types registered here (both read the vault on every call, so a
--- new area or task shows up at once, and both fail soft: no vault means no
--- candidates, never an error in the middle of typing):
---  - `TASK_AREA`: an area of the vault (the `extra_areas` of `setup()` included); with
---    `allow_all = true` the keyword `all` (every area) and the area groups (`tasks_nvim.area_groups`) too: those
---    routes filter, a write target (`new`, `folder`, `index`) takes one area only
---  - `TASK_ID`: `<area>/<slug>` of an open task; `allow_done = true` also
---    accepts a finished one (and completes it, unless `complete_done = false`: `task set` takes a finished task
---    for `remind=` and `remind_at=` only, so its candidates stay the open ones)
---
--- Not its job: running anything (`tasks_cmd`), rendering (`tasks_view`).

local composer = require("lib.nvim.bindings.usercmd.composer")

local model = require("tasks_nvim.model")
local mutate = require("tasks_nvim.mutate")
local scan = require("tasks_nvim.scan")
local vault = require("tasks_nvim.vault")

local M = {}

---Seconds the task-id completion may reuse its directory walk (typing `<Tab>`
---repeatedly must not rescan 40 folders each time).
local COMPLETE_TTL = 3

---What the completions read, kept for `COMPLETE_TTL` seconds per vault: the open tasks (parsing 466 files is
---96 ms, too slow for every `<Tab>`), their sorted ids and tags, and the ids of the finished ones.
---@type { at: integer, root: string|nil, open: Tasks.Task[]|nil, ids: string[]|nil, tags: string[]|nil, plan_ids: string[]|nil, plans_root: string|nil, plans_at: integer|nil }
local list_cache = { at = 0 }
---@type { at: integer, root: string|nil, ids: string[]|nil, setting: boolean|integer|nil }
local done_cache = { at = 0 }
---Set by `reset_complete_cache`: the next read walks the folders again instead of taking the walk of the last seconds.
local refresh_next = false

---@return table
local function cmd()
  return require("tasks_nvim.ui.cmd")
end

---@return table
local function learn()
  return require("tasks_nvim.ui.learn")
end

---@param candidates string[]
---@param lead string
---@return string[]
local function prefix_ci(candidates, lead)
  local out = {}
  local low = lead:lower()
  for _, c in ipairs(candidates) do
    if c:lower():sub(1, #low) == low then
      out[#out + 1] = c
    end
  end
  return out
end

---@return integer
local function now_ms()
  return (vim.uv or vim.loop).now()
end

---Forget what the completions read in the last `COMPLETE_TTL` seconds: the next `<Tab>` reads the vault again (a
---spec that just wrote a task need not wait the seconds out).
function M.reset_complete_cache()
  list_cache = { at = 0 }
  done_cache = { at = 0 }
  refresh_next = true
end

---@return Tasks.Task[]
local function cached_open()
  local root = vault.root()
  if
    list_cache.open
    and list_cache.root == root
    and now_ms() - list_cache.at < COMPLETE_TTL * 1000
  then
    return list_cache.open
  end
  local ok, open = pcall(scan.open_tasks, { ttl_seconds = COMPLETE_TTL, refresh = refresh_next })
  refresh_next = false
  if not ok or not open then
    return {}
  end
  list_cache = { at = now_ms(), root = root, open = open }
  return open
end

---@return string[]
local function open_ids()
  local open = cached_open()
  if not list_cache.ids or list_cache.open ~= open then
    local ids = {}
    for _, t in ipairs(open) do
      ids[#ids + 1] = t.id
    end
    table.sort(ids)
    list_cache.ids = ids
  end
  return list_cache.ids or {}
end

---@return string[]
local function open_tags()
  local open = cached_open()
  if not list_cache.tags or list_cache.open ~= open then
    local seen, tags = {}, {}
    for _, t in ipairs(open) do
      for _, tag in ipairs(t.tags or {}) do
        if not seen[tag] then
          seen[tag] = true
          tags[#tags + 1] = tag
        end
      end
    end
    table.sort(tags)
    list_cache.tags = tags
  end
  return list_cache.tags or {}
end

---The ids of the open plan files (`plan=` and `--plan=` complete them), read at most every few seconds.
---@return string[]
local function open_plan_ids()
  local root = vault.root()
  if
    list_cache.plan_ids
    and list_cache.plans_root == root
    and now_ms() - (list_cache.plans_at or 0) < COMPLETE_TTL * 1000
  then
    return list_cache.plan_ids
  end
  local ok, plans = pcall(require("tasks_nvim.plans").all, {})
  local ids = {}
  for _, plan in ipairs(ok and plans or {}) do
    ids[#ids + 1] = plan.id
  end
  table.sort(ids)
  list_cache.plan_ids, list_cache.plans_root, list_cache.plans_at = ids, root, now_ms()
  return ids
end

---The ids of the finished tasks (`open` and `preview` take one too).
---@return string[]
local function done_ids()
  local root = vault.root()
  -- `completion.finished`: all (true), none (false) or the last N days
  local setting = require("tasks_nvim.config").get().completion.finished
  if setting == false then
    return {}
  end
  if
    done_cache.ids
    and done_cache.root == root
    and done_cache.setting == setting
    and now_ms() - done_cache.at < COMPLETE_TTL * 1000
  then
    return done_cache.ids
  end
  local ids = {}
  local oldest = type(setting) == "number" and model.add_days(model.today(), -setting) or ""
  if root then
    -- From the file names: `scan.backlog` reads and parses every finished task, which a <Tab> must not do (a thousand
    -- files cost a second each time the cache runs out). `scan.find_done` matches by slug too, so these are the ids
    -- `open`/`done`/`preview` accept; a Backlog document that is no task has no valid slug and is not offered.
    for _, a in ipairs(vault.areas(root)) do
      local ok, slugs = pcall(scan.backlog_slugs, a.name, { root = root })
      for slug, path in pairs(ok and slugs or {}) do
        -- with a number of days only the dated files of that time (the day is in the file name; nothing is read)
        local date = type(setting) == "number" and model.done_date(path) or nil
        if vault.valid_slug(slug) and (type(setting) ~= "number" or (date and date >= oldest)) then
          ids[#ids + 1] = a.name .. "/" .. slug
        end
      end
    end
  end
  table.sort(ids)
  done_cache = { at = now_ms(), root = root, ids = ids, setting = setting }
  return ids
end

---The ids `done_ids` offers (exported for the specs).
M.done_ids = done_ids

---The ids of the entries of every checklist (`checklist.entry_ids`: from the file names, nothing read). Fails soft:
---no vault, no ids.
---@return string[]
local function entry_ids()
  local root = vault.root()
  if not root then
    return {}
  end
  return require("tasks_nvim.checklist").entry_ids(root)
end

---Complete the item under the cursor of a comma list (`ui,do` -> `ui,docs`); what is before it stays, a leading
---`[` of a `blocked_by=[a, b]` value too.
---@param lead string
---@param candidates string[]
---@return string[]
local function complete_list(lead, candidates)
  local head = lead:match("^(.*[,%[])") or ""
  local item = vim.trim(lead:sub(#head + 1))
  local out = {}
  for _, c in ipairs(prefix_ci(candidates, item)) do
    out[#out + 1] = head .. c
  end
  return out
end

---@return string[]
local function area_names()
  local root = vault.root()
  if not root then
    return {}
  end
  local names = {}
  for _, a in ipairs(vault.areas(root)) do
    names[#names + 1] = a.name
  end
  return names
end

---The area groups in force, for the filter routes. Fails soft like `area_names`.
---@return string[]
local function group_names()
  local root = vault.root()
  if not root then
    return {}
  end
  return require("tasks_nvim.area_groups").names(root)
end

---Register `TASK_AREA` and `TASK_ID` with the composer. Safe to call twice.
---@return nil
function M.register_types()
  -- `desc`: the line lib.nvim's option float shows for a positional argument of this type that has no text of its
  -- own. A route whose argument plays another role words its own (`TESTS/tasks_usrcmds_help_spec.lua` and
  -- `TESTS/tasks_usrcmds_help_style_spec.lua` check both).
  composer.register_type("TASK_AREA", {
    desc = "Area of the vault (a folder with ROADMAP/ or Backlog/)",
    validate = function(raw, spec)
      if spec and spec.allow_all and raw == "all" then
        return true, "all", nil
      end
      local root, err = vault.root()
      if not root then
        return false, nil, tostring(err)
      end
      -- Exact spelling, from the listing: a case-insensitive file system
      -- (Windows, macOS) would otherwise take `all` for the folder `ALL`.
      if not vim.tbl_contains(area_names(), raw) then
        if spec and spec.allow_all and vim.tbl_contains(group_names(), raw) then
          return true, raw, nil
        end
        return false, nil, vault.not_an_area_message(raw, area_names())
      end
      return true, raw, nil
    end,
    complete = function(arg_lead, spec)
      local names = area_names()
      if spec and spec.allow_all then
        names[#names + 1] = "all"
        vim.list_extend(names, group_names())
      end
      return prefix_ci(names, arg_lead)
    end,
  })

  -- The first word of `:Tasks new`: an area, or with `--draft` the start of the text. The composer checks a word before
  -- it knows the flags, so this type takes any word and `task_new` checks the area itself (the same message).
  composer.register_type("TASK_NEW_AREA", {
    desc = "Area of the vault; with --draft the first word of the text",
    validate = function(raw)
      return true, raw, nil
    end,
    complete = function(arg_lead)
      return prefix_ci(area_names(), arg_lead)
    end,
  })

  composer.register_type("TASK_ID", {
    desc = "Id of an open task, as area/slug",
    validate = function(raw, spec)
      local root, err = vault.root()
      if not root then
        return false, nil, tostring(err)
      end
      -- an entry of a checklist (`_list-<list>/<slug>`) where the route takes one (`attach`): its folder is no area
      local checklist = require("tasks_nvim.checklist")
      if spec and spec.allow_entry and checklist.is_entry_id(raw) then
        local entry, entry_err = checklist.find(raw, root)
        if entry then
          return true, entry.id, nil
        end
        return false, nil, tostring(entry_err)
      end
      local area, slug, id_err = vault.parse_id(raw)
      if not area or not slug then
        return false, nil, id_err or ("expected <area>/<slug>, got '%s'"):format(raw)
      end
      if not vim.tbl_contains(area_names(), area) then
        return false, nil, vault.not_an_area_message(area, area_names())
      end
      local found, find_err = scan.find(raw, { root = root })
      if found then
        return true, raw, nil
      end
      if spec and spec.allow_done and scan.find_done(raw, { root = root }) then
        return true, raw, nil
      end
      if spec and spec.allow_plan and require("tasks_nvim.plans").find(raw, { root = root }) then
        return true, raw, nil
      end
      -- `find_err` is "no such open task" or the more useful "exists as file and as folder".
      return false, nil, find_err or ("no such open task: " .. raw)
    end,
    complete = function(arg_lead, spec)
      if spec and spec.only_done then
        -- `reopen`: only a finished task can come back
        return prefix_ci(done_ids(), arg_lead)
      end
      if spec and (spec.allow_done or spec.allow_plan) and spec.complete_done ~= false then
        local both = vim.list_extend({}, open_ids())
        if spec.allow_done then
          vim.list_extend(both, done_ids())
        end
        if spec.allow_plan then
          for _, plan in ipairs(require("tasks_nvim.plans").all({ root = vault.root() }) or {}) do
            both[#both + 1] = plan.id
          end
        end
        table.sort(both)
        return prefix_ci(both, arg_lead)
      end
      if spec and spec.allow_entry and arg_lead:sub(1, 1) == "_" then
        -- the entries of the checklists, from the names of their files (nothing is read): only once `_` is typed
        return prefix_ci(entry_ids(), arg_lead)
      end
      return prefix_ci(open_ids(), arg_lead)
    end,
  })

  -- `:Tasks open <part>`: anything is accepted here, `cmd.task_open` resolves it (exact id, else a part of a name).
  composer.register_type("TASK_QUERY", {
    desc = "Id or part of the name of a task, open or finished",
    validate = function(raw)
      return true, raw, nil
    end,
    complete = function(arg_lead)
      local ids, seen = {}, {}
      for _, list in ipairs({ open_ids(), done_ids() }) do
        for _, id in ipairs(list) do
          -- an id in both lists (an open task and a finished copy) is one name
          if not seen[id] then
            seen[id] = true
            ids[#ids + 1] = id
          end
        end
      end
      table.sort(ids)
      local out = prefix_ci(ids, arg_lead)
      -- a slug without its area, where it names one task only
      local count = {}
      for _, id in ipairs(ids) do
        local slug = id:match("/(.+)$")
        count[slug] = (count[slug] or 0) + 1
      end
      local slugs = {}
      for slug, n in pairs(count) do
        if n == 1 then
          slugs[#slugs + 1] = slug
        end
      end
      table.sort(slugs)
      if not arg_lead:find("/", 1, true) then
        vim.list_extend(out, prefix_ci(slugs, arg_lead))
      end
      return out
    end,
  })

  -- `--to=`: the target words, and after `file:` a path completed like a file name (the prefix stays).
  composer.register_type("TASK_TARGET", {
    validate = function(raw)
      -- Whether the target is usable is `view.parse_target`'s answer at run time.
      return true, raw, nil
    end,
    complete = function(arg_lead, spec)
      if arg_lead:sub(1, 5) == "file:" then
        local ok, found = pcall(vim.fn.getcompletion, arg_lead:sub(6), "file")
        local out = {}
        for _, p in ipairs(ok and found or {}) do
          out[#out + 1] = "file:" .. p
        end
        return out
      end
      local words = (spec and spec.values)
        or { "buffer", "clipboard", "qf", "file:", "echo", "mdview" }
      return prefix_ci(words, arg_lead)
    end,
  })

  composer.register_type("TASK_PLAN", {
    validate = function(raw)
      return true, raw, nil
    end,
    complete = function(arg_lead)
      return prefix_ci(open_plan_ids(), arg_lead)
    end,
  })

  composer.register_type("TASK_TAGS", {
    validate = function(raw)
      return true, raw, nil
    end,
    complete = function(arg_lead)
      return complete_list(arg_lead, open_tags())
    end,
  })

  composer.register_type("TASK_LIST", {
    desc = "Name of a list (built in, saved, or from setup({ lists }))",
    validate = function(raw)
      local entry, err = require("tasks_nvim.lists").get(raw)
      if entry then
        return true, raw, nil
      end
      return false, nil, err
    end,
    complete = function(arg_lead)
      local names = {}
      for _, e in ipairs(require("tasks_nvim.lists").all()) do
        names[#names + 1] = e.name
      end
      return prefix_ci(names, arg_lead)
    end,
  })

  -- a checklist of the vault (`_list-<slug>/`), by its id or its slug; the value is always the id
  composer.register_type("TASK_CHECKLIST", {
    desc = "A checklist of the vault: its id (_list-<slug>) or its slug",
    validate = function(raw)
      local root, err = vault.root()
      if not root then
        return false, nil, tostring(err)
      end
      local id = require("tasks_nvim.ui.checklist_view").list_id(raw)
      local l, lerr = require("tasks_nvim.checklist").list(root, id)
      if not l then
        return false, nil, tostring(lerr)
      end
      return true, l.id, nil
    end,
    complete = function(arg_lead)
      local root = vault.root()
      if not root then
        return {}
      end
      local checklist = require("tasks_nvim.checklist")
      local lead = arg_lead:lower()
      local out = {}
      for _, l in ipairs(checklist.lists(root)) do
        if l.id:lower():sub(1, #lead) == lead or l.slug:lower():sub(1, #lead) == lead then
          out[#out + 1] = l.id
        end
      end
      return out
    end,
  })

  composer.register_type("TASK_IDS", {
    validate = function(raw)
      return true, raw, nil
    end,
    complete = function(arg_lead)
      return complete_list(arg_lead, open_ids())
    end,
  })
end

-- Every flag, `key=` and positional argument below carries a one-line `desc` (and, where the values are not
-- self-explanatory, an `enum_desc`; an argument may rely on the `desc` of its type instead): lib.nvim's option float
-- shows them next to the option, and `TESTS/tasks_usrcmds_help_spec.lua` (on a lib.nvim that can list the undescribed
-- options) and `TESTS/tasks_usrcmds_help_style_spec.lua` (on any) fail for one that has none. The same word
-- can mean something else on another route (`to`, `format`, `status`, `area`, ...): each route words its own.

---The `--force` of every route that can write a `--to=file:` target.
local FORCE_DESC = "Overwrite an existing --to=file: target without asking"

---The `<id>` of the routes that also take a finished task (`allow_done`) and only read it.
local ANY_TASK_DESC = "Id of a task, open or finished, as area/slug"

---Who can do a task, with what each value means (`model.ACTORS`; `none` only filters).
---@type table<string, string>
local ACTOR_VALUES = {
  cdx = "an AI session alone",
  me = "only you",
  pair = "the AI drafts, you decide",
}

---What each status of an open task says.
---@type table<string, string>
local STATUS_VALUES = {
  doing = "being worked on now",
  decision = "waits for your decision",
  blocked = "waits on another task",
  open = "not started yet",
  parked = "set aside for now",
}

---`--for=<id>` of `plan` and `estimate`: one task and what has to happen before it.
---@type table
local FOR_FLAG = {
  name = "for",
  type = "TASK_ID",
  desc = "Only this task and everything that must finish before it",
}

---`--plan=<id>` of `plan` and `estimate`: the tasks that name a plan file.
---@type table
local PLAN_FLAG =
  { name = "plan", type = "TASK_PLAN", desc = "Only the tasks of this plan file (area/slug)" }

---@type table[]
local LIST_FLAGS = {
  {
    name = "status",
    type = "STRING",
    values = model.OPEN_STATUSES,
    desc = "Only tasks with one of these statuses",
  },
  {
    name = "prio",
    type = "STRING",
    values = { "1", "2", "3", "<=2" },
    desc = "Only these priorities, or <=N for N and more urgent",
  },
  {
    name = "effort",
    type = "STRING",
    values = { "XS", "S", "M", "L", "XL", "<=S", "<=M", ">=L", ">=XL" },
    desc = "Only these efforts, or <=M for M and smaller, >=XL for XL and larger",
  },
  { name = "kind", type = "STRING", values = model.KINDS, desc = "Only tasks of these kinds" },
  {
    name = "category",
    type = "STRING",
    values = model.CATEGORIES,
    desc = "Only tasks in these categories; kind bug counts as bug",
  },
  {
    name = "severity",
    type = "STRING",
    values = model.SEVERITIES,
    desc = "Only tasks with one of these severities",
  },
  {
    name = "waits-for",
    type = "STRING",
    values = { model.WAITS_FOR_NONE },
    desc = "Only parked tasks that wait for one of these keys; none = without a reason",
  },
  {
    name = "value",
    type = "STRING",
    values = { "1", "2", "3", "4", "5", ">=4" },
    desc = "Only these values (1-5), or >=N for N and above",
  },
  {
    name = "actor",
    type = "STRING",
    values = { "cdx", "me", "pair", "none" },
    desc = "Only tasks for these actors; none = unclassified",
  },
  { name = "tag", type = "TASK_TAGS", desc = "Only tasks carrying one of these tags" },
  {
    name = "no-tag",
    type = "TASK_TAGS",
    desc = "Leave out the tasks carrying one of these tags (e.g. needs-live-test)",
  },
  {
    name = "list",
    type = "TASK_LIST",
    desc = "Start from a named list; the options you give win",
  },
  {
    name = "stale",
    type = "STRING",
    values = { "7", "30", "90", "refs" },
    desc = "Only tasks untouched for N days; refs = a ref file changed",
  },
  {
    name = "blocked",
    bool = true,
    desc = "Only tasks with status blocked or a blocked_by list",
  },
  { name = "ready", bool = true, desc = "Only tasks that can start now (no open blocker)" },
  { name = "waiting", bool = true, desc = "Only tasks that wait on an open blocker" },
  { name = "plan", type = "TASK_PLAN", desc = "Only the tasks of this plan file (area/slug)" },
  {
    name = "project",
    type = "STRING",
    desc = "Only the tasks of this project (area/slug): in one of its plans, or its own",
  },
  { name = "phase", type = "STRING", desc = "Only the tasks in this stage of their plan" },
  { name = "reminders", bool = true, desc = "Only tasks whose reminder (remind:) is due" },
  { name = "overdue", bool = true, desc = "Only tasks whose due date (due:) is before today" },
  { name = "unestimated", bool = true, desc = "Only tasks missing an effort or a value" },
  {
    name = "missing",
    type = "STRING",
    values = { "prio", "effort", "value" },
    desc = "Only tasks that lack one of these (prio, effort, value)",
  },
  {
    name = "quick-win",
    bool = true,
    desc = "Only quick wins (value and effort at the quick_wins thresholds)",
  },
  {
    name = "sheet",
    type = "STRING",
    values = vim.list_extend(
      vim.deepcopy(require("tasks_nvim.sheets").STATES),
      { "unknown", "any", "none" }
    ),
    desc = "Only tasks whose test sheets are in one of these states (any = has sheets)",
  },
  {
    name = "claimed",
    type = "STRING",
    values = vim.deepcopy(require("tasks_nvim.claims").FILTER_VALUES),
    desc = "Only tasks whose claim is own, foreign (somebody else's) or none (free)",
  },
  {
    name = "sort",
    type = "STRING",
    enum = model.SORTS,
    desc = "How to order the list (default: status, prio, area, slug)",
    enum_desc = {
      default = "status, then prio, area, slug",
      ["prio-effort"] = "like default, small effort first within a prio",
      severity = "critical first, then high, medium, low",
      frecency = "most opened or changed in the dashboard first",
      roi = "highest value per effort first",
      due = "earliest due date first, without one last",
      ["created-desc"] = "newest first, without a date last",
      ["created-asc"] = "oldest first, without a date last",
      ["updated-desc"] = "last changed first, without a date last",
      ["updated-asc"] = "longest unchanged first, without a date last",
      remind = "next reminder first, without one last",
      title = "alphabetical, regardless of case",
    },
  },
  {
    name = "to",
    type = "TASK_TARGET",
    values = { "buffer", "clipboard", "qf", "file:", "echo", "mdview" },
    desc = "Deliver the list here instead of the dashboard",
  },
  {
    name = "format",
    type = "STRING",
    enum = { "md", "csv" },
    desc = "Markdown table or CSV with extra columns; skips the dashboard",
    enum_desc = { md = "Markdown table", csv = "one row per task, more columns" },
  },
  { name = "force", bool = true, desc = FORCE_DESC },
}

---The filter flags of `list`, for the commands that take the same filters (`plan`, `estimate`, `quickwins`). Not the
---ones that only make sense for a list of tasks as such: the order, the target, `--ready` / `--waiting` (a command that
---takes them words its own) and `--reminders` and `--overdue` (a plan or an estimate is not about what is due).
---@param extra table[]
---@return table[]
local function filter_flags(extra)
  local skip = {
    sort = true,
    to = true,
    format = true,
    force = true,
    ready = true,
    waiting = true,
    reminders = true,
    overdue = true,
    -- the state of a task's test sheets, and who holds a task now, are about the list of tasks, not a plan or an estimate
    sheet = true,
    claimed = true,
    -- (the commands that take these filters name their own `--plan`, with their own words)
    plan = true,
  }
  local out = {}
  for _, flag in ipairs(LIST_FLAGS) do
    if not skip[flag.name] then
      out[#out + 1] = flag
    end
  end
  vim.list_extend(out, extra)
  return out
end

---The texts of the task fields, for `task set` and (where the field is the same) `task new`. `status` and `title`
---differ between the two and are worded where they are used.
---@type table<string, string>
local FIELD_DESC = {
  kind = "What sort of work it is; picks the Backlog folder on done",
  prio = "Urgency from 1 (most urgent) to 3",
  effort = "Size: XS to XL, or days such as 0.5d",
  tags = "Free labels, comma-separated; filter with --tag",
  links = "Web addresses (http or https), comma-separated; paths go in refs",
  cloud_refs = "Files in the folder of a sync service, <service>:<path> each, comma-separated",
  code = "Places in code, [repo:]path[#name] each (docmap node, function), comma-separated",
  icon = "What it stands for: one emoji, assets/<file> or a word (handshake)",
  cover = "A large picture below assets/ (png, jpg, webp, svg)",
  due = "Deadline as YYYY-MM-DD (optional); the reminder is remind",
  start = "Earliest day to begin as YYYY-MM-DD (optional); never after due",
  ["repeat"] = "A routine: every N d, w, m or y (8w), or a ladder 1w,4w,12w that ends",
  repeat_from = "Where the next round counts from: done (default) or due",
  repeat_after = "Start the routine when this is done: a task, path or <path>#<key>",
  repeat_step = "Round of a ladder (repeat: 1w,4w,12w) the open task is: 1, 2 or 3",
  category = "Concerns the task serves; several allowed, comma list",
  scope = "What the task touches (usercmd, keymap, ui, ...); several allowed, comma list",
  severity = "How serious a bug or security task is",
  outcome = "How it ended: learned, seen or not-applicable (a note in advance)",
  outcome_reason = "Why it ended so; seen and not-applicable need one",
  point = "Learning point it was promoted from (area/slug#key); set by promote",
  waits_for = "What the task waits for from outside (one word, e.g. mac); parks the task",
  value = "Expected benefit from 1 (little) to 5 (a lot)",
  xp = "XP of a learning task (a whole number), counted after its outcome",
  actor = "Who can take the task on: an AI session, you or both",
  model = "Which model family suits the work (only a hint), e.g. opus or sonnet",
  after = "Tasks it should come after, without waiting (ids)",
  order = "Tie-breaker within a stage; 2.5 sorts between 2 and 3",
  plan = "Plan file this task belongs to (area/slug)",
  project = "Project this task belongs to directly, instead of a plan (area/slug)",
  phase = "Stage of that plan (or project) the task belongs to",
  touches = "Other plans it plays into without belonging to them (plan ids)",
  worked_on = "Machines it was worked on, by name, comma list; never an address",
  finished_on = "Machine it was finished on, by name; done writes it by itself",
}

---The values worth a word of their own in the option float, per `key=`.
---@type table<string, table<string, string>>
local FIELD_VALUES = { actor = ACTOR_VALUES, status = STATUS_VALUES }

---The `key=` completions of `task set`: every settable key, with value hints.
---@return table[]
local function set_kv()
  local hints = {
    status = model.OPEN_STATUSES,
    kind = model.KINDS,
    category = model.CATEGORIES,
    scope = model.SCOPES,
    severity = model.SEVERITIES,
    outcome = model.OUTCOMES,
    ci = model.CI_STATES,
    prio = { "1", "2", "3" },
    effort = model.EFFORTS,
    value = { "1", "2", "3", "4", "5" },
    actor = model.ACTORS,
    model = model.MODELS,
  }
  local descs = vim.tbl_extend("force", FIELD_DESC, {
    title = "New title (the file name stays)",
    status = "Move the task to this status (not done: use task done)",
    summary = "One-line summary shown in the index",
    blocked_by = "Tasks that must finish first (ids, comma-separated)",
    refs = "Files the task is about; --stale=refs watches them",
    code = FIELD_DESC.code,
    rules = "Rule ids a ruleset task brings code in line with",
    done_in = "Commit(s) that delivered the task",
    commits = "Every commit made for the task, repo@sha each (replaces the list)",
    ci = "CI state of those commits: pending, green or red (on a finished task too)",
    created = "Creation date, YYYY-MM-DD",
    remind = "Look at the task again on this date (YYYY-MM-DD, or +7d / +2w from today)",
    remind_at = "Hour the reminder of that day is sent (HH:MM, needs remind)",
    remind_to = "E-mail addresses the reminder goes to (comma-separated)",
    due = FIELD_DESC.due,
    start = FIELD_DESC.start,
    started = "Day the task was begun, YYYY-MM-DD (the first claim or doing writes it)",
    ["repeat"] = FIELD_DESC["repeat"],
    repeat_from = FIELD_DESC.repeat_from,
    repeat_after = FIELD_DESC.repeat_after,
    repeat_step = FIELD_DESC.repeat_step,
  })
  local out = {}
  for _, key in ipairs(mutate.SETTABLE) do
    local kind = "STRING"
    if key == "tags" then
      kind = "TASK_TAGS"
    elseif key == "blocked_by" then
      kind = "TASK_IDS"
    end
    out[#out + 1] = {
      key = key,
      type = kind,
      values = hints[key],
      desc = descs[key],
      enum_desc = FIELD_VALUES[key],
    }
  end
  return out
end

---The routes in the nested grammar (a host config can mount them under its own verb) (`tasks`, `tasks index`, `task <verb>`, `open`).
---@return table[] routes
local function nested_routes()
  return {
    {
      path = { "tasks" },
      args = {
        {
          name = "area",
          type = "TASK_AREA",
          allow_all = true,
          optional = true,
          desc = "Area to list, or all (default: all areas)",
        },
      },
      flags = vim.list_extend(vim.deepcopy(LIST_FLAGS), {
        {
          name = "group-by",
          type = "STRING",
          values = { "area" },
          desc = "Group the list by area, each area with its count and days",
        },
      }),
      desc = "List the open tasks of one area, a group or a comma list of them (default: all) as a Markdown table in a scratch buffer; filter with --status= --prio= --effort=S,M|<=M --kind= --category="
        .. table.concat(model.CATEGORIES, "|")
        .. " --severity=low|medium|high|critical --tag= --no-tag= --stale=<days>|refs (refs: a file named in refs: changed since updated) --blocked, order with --sort=default|prio-effort|severity|frecency, deliver with --to=buffer|clipboard|qf|file:<path>|mdview (a browser preview through mdview.nvim, Markdown only) and --format=md|csv",
      run = function(ctx)
        cmd().list(ctx)
      end,
    },

    {
      path = { "tasks", "index" },
      args = {
        {
          name = "area",
          type = "TASK_AREA",
          optional = true,
          desc = "Area to index (default: every area)",
        },
      },
      flags = {
        {
          name = "check",
          bool = true,
          desc = "Only report rule findings and stale indexes, write nothing",
        },
        { name = "all", bool = true, desc = "Index every area (overrides a named area)" },
      },
      desc = "(Re)write ROADMAP/TASKS.md of one area (default: every area); --check writes nothing and reports rule findings and stale indexes",
      run = function(ctx)
        cmd().index(ctx)
      end,
    },

    {
      path = { "task", "new" },
      args = {
        {
          name = "area",
          type = "TASK_NEW_AREA",
          optional = true,
          desc = "Area to create the task in (none: open the form)",
        },
      },
      kv = {
        { key = "kind", type = "STRING", values = model.KINDS, desc = FIELD_DESC.kind },
        { key = "prio", type = "STRING", values = { "1", "2", "3" }, desc = FIELD_DESC.prio },
        { key = "effort", type = "STRING", values = model.EFFORTS, desc = FIELD_DESC.effort },
        { key = "tags", type = "TASK_TAGS", desc = FIELD_DESC.tags },
        { key = "links", type = "STRING", desc = FIELD_DESC.links },
        { key = "code", type = "STRING", desc = FIELD_DESC.code },
        { key = "icon", type = "STRING", desc = FIELD_DESC.icon },
        { key = "cover", type = "STRING", desc = FIELD_DESC.cover },
        {
          key = "category",
          type = "STRING",
          values = model.CATEGORIES,
          desc = FIELD_DESC.category,
        },
        {
          key = "scope",
          type = "STRING",
          values = model.SCOPES,
          desc = FIELD_DESC.scope,
        },
        {
          key = "severity",
          type = "STRING",
          values = model.SEVERITIES,
          desc = FIELD_DESC.severity,
        },
        {
          key = "value",
          type = "STRING",
          values = { "1", "2", "3", "4", "5" },
          desc = FIELD_DESC.value,
        },
        {
          key = "actor",
          type = "STRING",
          values = model.ACTORS,
          desc = FIELD_DESC.actor,
          enum_desc = ACTOR_VALUES,
        },
        { key = "model", type = "STRING", values = model.MODELS, desc = FIELD_DESC.model },
        { key = "after", type = "TASK_IDS", desc = FIELD_DESC.after },
        { key = "order", type = "STRING", desc = FIELD_DESC.order },
        { key = "plan", type = "TASK_PLAN", desc = FIELD_DESC.plan },
        { key = "touches", type = "STRING", desc = FIELD_DESC.touches },
        { key = "phase", type = "STRING", desc = FIELD_DESC.phase },
        { key = "due", type = "STRING", desc = FIELD_DESC.due },
        { key = "start", type = "STRING", desc = FIELD_DESC.start },
        { key = "repeat", type = "STRING", desc = FIELD_DESC["repeat"] },
        { key = "repeat_from", type = "STRING", desc = FIELD_DESC.repeat_from },
        { key = "repeat_after", type = "STRING", desc = FIELD_DESC.repeat_after },
        {
          key = "status",
          type = "STRING",
          values = model.OPEN_STATUSES,
          desc = "Status to start in (default: open)",
          enum_desc = STATUS_VALUES,
        },
        { key = "waits_for", type = "STRING", desc = FIELD_DESC.waits_for },
        {
          key = "mode",
          type = "STRING",
          values = { "float", "split", "vsplit", "current" },
          desc = "Form window: float (default), split, vsplit or current",
        },
      },
      flags = {
        {
          name = "folder",
          bool = true,
          desc = "Create a folder task (<slug>/<slug>.md) that can hold assets",
        },
        {
          name = "draft",
          bool = true,
          desc = "Fill the form from a free text or the selection (ai-desktop or ai.nvim)",
        },
      },
      range = true,
      desc = "Without arguments: a Markdown form (summary, tick kind, prio, effort, category, severity, status; context, acceptance and notes as text; several areas a,b create one task each; <C-s> submits; mode= picks float, split, vsplit or current) and the question whether to attach assets. With an area: create ROADMAP/tasks/<slug>.md in it and open it; the words after the area are the title (asked for when missing); --folder makes a folder task that can hold assets",
      run = function(ctx)
        cmd().task_new(ctx)
      end,
    },

    {
      path = { "task", "set" },
      args = {
        {
          name = "id",
          type = "TASK_ID",
          allow_done = true,
          complete_done = false,
          desc = "Id of the task, as area/slug (a finished task takes bookkeeping keys only)",
        },
      },
      kv = set_kv(),
      desc = "Change frontmatter of an open task (key=value, a value may hold spaces, an empty value removes the key) and regenerate the index; a finished task takes only remind=, remind_at=, remind_to=, ci=, commits=, refs=, tags=, worked_on= and finished_on=",
      run = function(ctx)
        cmd().task_set(ctx)
      end,
    },

    {
      path = { "task", "touches" },
      args = {
        {
          name = "id",
          type = "TASK_ID",
          optional = true,
          desc = "Id of the task, as area/slug (none: the task of the current buffer)",
        },
      },
      desc = "Tick the plans a task plays into (`touches`) in a list and write them: each pick ticks or unticks one plan, [write] writes, <Esc> writes nothing",
      run = function(ctx)
        cmd().task_touches(ctx)
      end,
    },

    {
      path = { "task", "answer" },
      args = {
        {
          name = "id",
          type = "TASK_ID",
          desc = "Id of the task whose question is answered, as area/slug",
        },
      },
      kv = {
        {
          key = "question",
          type = "STRING",
          desc = "The question: its key (q1), or #n for the n-th",
        },
        {
          key = "option",
          type = "STRING",
          desc = "The option to tick (1, 2 ...), or clear to take the answer back",
        },
      },
      desc = "Answer a question of the ## Offene Fragen section of an open task: with question= and option= the answer is written, without them the open questions are asked one after the other (the recommended option is marked)",
      run = function(ctx)
        cmd().task_answer(ctx)
      end,
    },

    {
      path = { "task", "sheet-run" },
      args = {
        {
          name = "id",
          type = "TASK_ID",
          optional = true,
          desc = "Id of the live-check task, as area/slug (default: the current buffer's)",
        },
      },
      flags = {
        {
          name = "dry-run",
          bool = true,
          desc = "Run the sheets, but only say how the task's block would change",
        },
      },
      desc = "Run the test sheets of a live-check task now: testing.nvim's `testing sheets run` runs them headless and writes their state into the task's block (red: the first failure line); trust and the workstation are testing.nvim's decision",
      run = function(ctx)
        cmd().task_sheet_run(ctx)
      end,
    },

    {
      path = { "task", "sheet-ai" },
      args = {
        {
          name = "step",
          type = "STRING",
          values = { "draft", "explain", "ask", "accept", "bug" },
          desc = "draft, explain, ask (through ai.nvim), accept (its sheet), bug (its bug task)",
        },
        {
          name = "id",
          type = "TASK_ID",
          optional = true,
          desc = "Id of the live-check task (default: the hand-over's or the buffer's)",
        },
      },
      desc = "Stage 0 of the AI link for a live-check task: draft / explain put a hand-over document (testing sheets prompt) into a buffer and onto the clipboard for the AI of your choice; accept writes the sheet of the answer pasted below it (only when it loads), bug creates the bug task it proposes; both ask first",
      run = function(ctx)
        cmd().task_sheet_ai(ctx)
      end,
    },

    {
      path = { "task", "agent" },
      args = {
        {
          name = "id",
          type = "TASK_ID",
          optional = true,
          allow_done = true,
          allow_plan = true,
          desc = "Task to hand over (default: the buffer's); a plan for split-plan",
        },
      },
      kv = {
        {
          key = "mode",
          type = "STRING",
          values = { "prefill", "run" },
          desc = "prefill: a job that waits (default); run: at once (default of a review)",
        },
        {
          key = "kind",
          type = "STRING",
          values = { "handoff", "review-done", "draft-task", "prepare-decision", "split-plan" },
          desc = "What the job asks for (default handoff; also review, decision help)",
        },
      },
      -- Out of <Tab> while the AI functions are off (setup({ ai = ... })); never a health error.
      available = function()
        local ok, on = pcall(function()
          return require("tasks_nvim.ai").enabled()
        end)
        return ok and on == true
      end,
      desc = "Hand the task to an agent: ai-desktop's job intake (its dashboard comes to the front; the control secret, local only), or ai.nvim for one answer when ai-desktop does not run",
      run = function(ctx)
        cmd().task_agent(ctx)
      end,
    },

    {
      path = { "task", "done" },
      args = {
        {
          name = "id",
          type = "TASK_ID",
          allow_done = true,
          desc = "Id of the task to finish, as area/slug",
        },
      },
      kv = {
        {
          key = "done_in",
          type = "STRING",
          desc = "Commit(s) that delivered it, recorded in the finished file",
        },
        {
          key = "commits",
          type = "STRING",
          desc = "Commits made for it, repo@sha comma-separated; added to the task's own list",
        },
        {
          key = "date",
          type = "STRING",
          desc = "Date prefix of the Backlog file (YYYY-MM-DD, default today)",
        },
        {
          key = "remind",
          type = "STRING",
          desc = "Look at the finished task again on this date (YYYY-MM-DD, or +7d / +2w)",
        },
        {
          key = "outcome",
          type = "STRING",
          values = model.OUTCOMES,
          desc = "How it ended: learned, seen or not-applicable (default: done as meant)",
        },
        {
          key = "ci",
          type = "STRING",
          values = model.CI_STATES,
          desc = "CI state of its commits: pending (no verdict yet), green or red",
        },
        {
          key = "reason",
          type = "STRING",
          desc = "Why it ended so; required for seen and not-applicable",
        },
      },
      flags = { { name = "yes", bool = true, desc = "Finish without asking for confirmation" } },
      desc = "Finish a task after confirmation: status done, moved to Backlog/FEATURES|TASKS with a date prefix, Backlog README and index updated; --yes skips the question",
      run = function(ctx)
        cmd().task_done(ctx)
      end,
    },

    {
      path = { "task", "reopen" },
      args = {
        {
          name = "id",
          type = "TASK_ID",
          allow_done = true,
          only_done = true,
          desc = "Id of the finished task to bring back, as area/slug",
        },
      },
      kv = {
        {
          key = "status",
          type = "STRING",
          values = model.OPEN_STATUSES,
          desc = "The status it comes back with (default open)",
        },
      },
      flags = {
        { name = "yes", bool = true, desc = "Bring it back without asking for confirmation" },
      },
      desc = "Bring a finished task back after confirmation: its file goes from Backlog/ to ROADMAP/tasks, its row leaves the Backlog README, done_in and remind go, the index is written; a folder task is refused; --yes skips the question",
      run = function(ctx)
        cmd().task_reopen(ctx)
      end,
    },

    {
      path = { "task", "milestones" },
      args = {
        {
          name = "area",
          type = "TASK_AREA",
          optional = true,
          desc = "Area whose milestones to show (default: every area)",
        },
      },
      desc = "Show the milestones in a float: status, due date and progress (members done of all), overdue ones marked; the next key closes it",
      run = function(ctx)
        cmd().task_milestones(ctx)
      end,
    },

    {
      path = { "task", "claim" },
      args = {
        {
          name = "id",
          type = "TASK_ID",
          desc = "Id of the task to reserve, as area/slug",
        },
      },
      kv = {
        { key = "for", type = "STRING", desc = "How long (45m, 2h; default 4h, at most 24h)" },
        {
          key = "by",
          type = "STRING",
          desc = "Who works on it (default: cdx:<session> or user@host)",
        },
        {
          key = "note",
          type = "STRING",
          desc = "Why, with --force (taking a claim of somebody else)",
        },
      },
      flags = {
        { name = "renew", bool = true, desc = "Prolong a claim of your own" },
        { name = "force", bool = true, desc = "Pass a claim of somebody else (needs note=<why>)" },
      },
      desc = "Reserve an open task while you work on it (a claim file outside the task, shown as doing; the task file is not written); an expired claim is taken over, one of somebody else is refused unless --force with note=",
      run = function(ctx)
        cmd().task_claim(ctx)
      end,
    },

    {
      path = { "task", "unclaim" },
      args = {
        {
          name = "id",
          type = "TASK_ID",
          desc = "Id of the task to give back, as area/slug",
        },
      },
      kv = {
        {
          key = "by",
          type = "STRING",
          desc = "Who gives it back (default: cdx:<session> or user@host)",
        },
        { key = "note", type = "STRING", desc = "Why, with --force (a claim of somebody else)" },
        {
          key = "status",
          type = "STRING",
          values = { "open", "parked", "decision" },
          desc = "The status it goes back to (default open)",
        },
      },
      flags = {
        { name = "force", bool = true, desc = "Pass a claim of somebody else (needs note=<why>)" },
      },
      desc = "Give a reserved task back: the claim goes, the status returns to open (or status=parked|decision); a claim of somebody else is refused unless --force with note=",
      run = function(ctx)
        cmd().task_unclaim(ctx)
      end,
    },

    {
      path = { "task", "attach" },
      args = {
        {
          name = "id",
          type = "TASK_ID",
          allow_entry = true,
          desc = "Task (area/slug) or checklist entry (_list-<list>/<slug>) to attach to",
        },
        {
          name = "file",
          type = "FILE",
          optional = true,
          desc = "File to copy into the task's assets/ folder (not with from=)",
        },
      },
      kv = {
        {
          key = "name",
          type = "STRING",
          desc = "Name of the copy (default: the file's name; with from=: slug-date-time)",
        },
        {
          key = "from",
          type = "STRING",
          values = { "clipboard", "latest" },
          desc = "Instead of a file: the clipboard image or the newest screenshot",
        },
        { key = "dir", type = "STRING", desc = "With from=latest: the folder to look into" },
        {
          key = "kind",
          type = "STRING",
          values = { "video", "image", "screenshot" },
          desc = "Folder of the copy below assets/: videos, images or screenshots",
        },
      },
      desc = "Copy a file (screenshot, log), the clipboard image (from=clipboard) or the newest screenshot (from=latest) into the task's assets/ folder (kind=video|image|screenshot: into the folder of its kind below it; the clipboard image and the newest screenshot go to assets/screenshots/), turning a plain task into a folder task, and put the Markdown link at the cursor of the task when it is open, else in the + register; name=<file name> renames the copy",
      run = function(ctx)
        cmd().task_attach(ctx)
      end,
    },

    {
      path = { "task", "folderize" },
      args = { { name = "id", type = "TASK_ID" } },
      desc = "Turn a plain task file into a folder task (<slug>/<slug>.md) so assets can be attached",
      run = function(ctx)
        cmd().task_folderize(ctx)
      end,
    },

    {
      path = { "task", "template" },
      flags = {
        {
          name = "to",
          type = "TASK_TARGET",
          values = { "clipboard", "buffer", "file:" },
          desc = "Where the template goes (default: clipboard)",
        },
        { name = "force", bool = true, desc = FORCE_DESC },
        {
          name = "with-plan",
          bool = true,
          desc = "Add the optional ## Plan section with checkbox steps",
        },
      },
      desc = "Copy the task file template to the + register (--to=buffer|file:<path> for the other targets; --with-plan adds the optional ## Plan section)",
      run = function(ctx)
        cmd().task_template(ctx)
      end,
    },

    {
      path = { "task", "plan" },
      args = {
        {
          name = "area",
          type = "TASK_AREA",
          allow_all = true,
          optional = true,
          desc = "Area to plan, or all (default: all areas)",
        },
      },
      flags = filter_flags({
        FOR_FLAG,
        PLAN_FLAG,
        { name = "ready", bool = true, desc = "Show only the part that can be started now" },
        {
          name = "with-steps",
          bool = true,
          desc = "Show each task's ## Plan steps and their progress",
        },
        {
          name = "write",
          type = "STRING",
          desc = "Replace the generated plan block in this Markdown file",
        },
        {
          name = "scope",
          type = "STRING",
          desc = "Block name for --write (default: derived from the scope)",
        },
        {
          name = "check",
          bool = true,
          desc = "With --write: only say whether the block is out of date",
        },
        {
          name = "format",
          type = "STRING",
          enum = { "md", "tsv", "ids" },
          desc = "How the plan is written: Markdown, tab-separated or ids",
          enum_desc = {
            md = "readable plan with stages",
            tsv = "one tab-separated row per task",
            ids = "task ids only, in plan order",
          },
        },
        {
          name = "to",
          type = "TASK_TARGET",
          values = { "buffer", "clipboard", "file:", "echo", "mdview" },
          desc = "Deliver the plan here (default: a scratch buffer)",
        },
        { name = "force", bool = true, desc = FORCE_DESC },
      }),
      desc = "The plan of the open tasks of an area (default: all) or of one task and everything before it (--for=<id>): what is ready now, decisions by leverage, stages, critical path, an estimate line; filters like list; --ready shows only what can be started",
      run = function(ctx)
        cmd().plan(ctx)
      end,
    },

    {
      path = { "task", "planfile" },
      args = {
        { name = "area", type = "TASK_AREA", desc = "Area to create the plan file in" },
      },
      flags = {
        {
          name = "areas",
          type = "STRING",
          desc = "Areas whose tasks may belong to the plan (comma list)",
        },
        {
          name = "target",
          type = "TASK_ID",
          desc = "The task that means the plan is done (area/slug)",
        },
        { name = "phases", type = "STRING", desc = "Names of the stages in order (comma list)" },
        {
          name = "gate",
          type = "STRING",
          enum = { "hard" },
          desc = "Make the stage order a hard rule instead of a hint",
          enum_desc = { hard = "a stage waits until the earlier ones are finished" },
        },
        {
          name = "status",
          type = "STRING",
          enum = { "planning", "doing", "parked" },
          desc = "Status the new plan starts in (default: planning)",
        },
        { name = "icon", type = "STRING", desc = FIELD_DESC.icon },
        { name = "cover", type = "STRING", desc = FIELD_DESC.cover },
      },
      desc = "Create a plan file ROADMAP/plans/<slug>.md in an area (the words after the area are the title): the undertaking that tasks join with plan=<id> phase=<word>; --areas=a,b lists the areas whose tasks belong, --phases=a,b,c names the stages in order, --gate=hard forbids starting a stage before the earlier ones are finished, --target=<task> is the task that means done",
      run = function(ctx)
        cmd().planfile(ctx)
      end,
    },

    {
      path = { "task", "path-new" },
      args = {
        { name = "area", type = "TASK_AREA", desc = "Area to create the learning path in" },
      },
      flags = {
        { name = "title", type = "STRING", desc = "Title (default: the words after the area)" },
        { name = "areas", type = "STRING", desc = "Areas the path draws on (comma list)" },
        {
          name = "target",
          type = "TASK_ID",
          desc = "The task that means the path is done (area/slug)",
        },
        { name = "project", type = "STRING", desc = "The project the path belongs to (area/slug)" },
        { name = "plan", type = "STRING", desc = "The plan the path prepares (area/slug)" },
        {
          name = "phase",
          type = "STRING",
          desc = "Its stage in the plan, or without a plan in the project",
        },
        {
          name = "requires",
          type = "STRING",
          desc = "The learning paths and projects it builds on (comma list of area/slug)",
        },
        {
          name = "requires-gate",
          type = "STRING",
          enum = { "soft", "hard" },
          desc = "soft (default): a hint; hard: not finished before what it builds on",
        },
        {
          name = "tags",
          type = "STRING",
          desc = "Tags (comma list); on-/not-on-workstation go to the tasks promoted from it",
        },
        {
          name = "status",
          type = "STRING",
          enum = { "planning", "doing", "parked" },
          desc = "Status the new path starts in (default: planning)",
        },
        { name = "summary", type = "STRING", desc = "One line above the sections" },
        {
          name = "slug",
          type = "STRING",
          desc = "File name to use instead of one made of the title",
        },
        { name = "links", type = "STRING", desc = "Web addresses for links: (comma list)" },
        { name = "icon", type = "STRING", desc = FIELD_DESC.icon },
        { name = "cover", type = "STRING", desc = FIELD_DESC.cover },
        {
          name = "template",
          type = "STRING",
          enum = { "learning" },
          desc = "Write the sections of a learning path",
          enum_desc = { learning = "the sections of a learning path (concept 5)" },
        },
      },
      desc = "Create a learning path ROADMAP/paths/<slug>.md in an area (the words after the area are the title) and open it: a tree of learning points in ## Lernpunkte, no stages",
      run = function(ctx)
        cmd().path_new(ctx)
      end,
    },

    {
      path = { "task", "plan-close" },
      args = {
        { name = "id", type = "TASK_PLAN", desc = "Id of the plan to finish, as area/slug" },
      },
      flags = { { name = "yes", bool = true, desc = "Finish without asking for confirmation" } },
      desc = "Finish a plan by hand that does not finish by itself (no open task left): refused while a task holds it open; it moves to Backlog/FEATURES, and its project with it when the plan was the last",
      run = function(ctx)
        cmd().close_by_hand(ctx, "plan")
      end,
    },

    {
      path = { "task", "project-close" },
      args = {
        { name = "id", type = "STRING", desc = "Id of the project to finish, as area/slug" },
      },
      flags = { { name = "yes", bool = true, desc = "Finish without asking for confirmation" } },
      desc = "Finish a project by hand (only parked plans or nothing left): refused while an own task, an open plan or an open learning path holds it; it moves to Backlog/FEATURES",
      run = function(ctx)
        cmd().close_by_hand(ctx, "project")
      end,
    },

    {
      path = { "task", "next" },
      args = {
        {
          name = "area",
          type = "TASK_AREA",
          allow_all = true,
          optional = true,
          desc = "Area to pick from, or all (default: all areas)",
        },
      },
      flags = {
        {
          name = "n",
          type = "STRING",
          values = { "1", "2", "3", "5" },
          desc = "How many ready tasks to show, best first (default 3)",
        },
        {
          name = "actor",
          type = "STRING",
          values = { "cdx", "me", "pair", "none" },
          desc = "Show the queue of this actor instead of yours",
        },
      },
      desc = "What to start next: the best ready task with the reason, and a dialog to jump into it; --actor=cdx asks for the AI queue instead of yours",
      run = function(ctx)
        cmd().next(ctx)
      end,
    },

    {
      path = { "task", "order" },
      args = {
        {
          name = "area",
          type = "TASK_AREA",
          allow_all = true,
          desc = "Area or group to order, or all",
        },
      },
      flags = {
        {
          name = "variant",
          type = "STRING",
          values = { "default", "quick" },
          desc = "default: priority and the place set by hand first; quick: value per effort first",
        },
        {
          name = "first-plan",
          type = "TASK_PLAN",
          desc = "The tasks of this plan and what they wait for before all others",
        },
        {
          name = "actor",
          type = "STRING",
          values = { "cdx", "me", "pair", "none" },
          desc = "Only the lines of this actor",
        },
      },
      desc = "The open tasks in the order to work through them, in a float: <CR> opens one, J and K move it",
      run = function(ctx)
        require("tasks_nvim.ui.order_cmd").run(ctx)
      end,
    },

    {
      path = { "task", "notes" },
      args = {
        {
          name = "area",
          type = "TASK_AREA",
          allow_all = true,
          optional = true,
          desc = "Area or group, or all (default: all)",
        },
        {
          name = "search",
          type = "STRING",
          optional = true,
          desc = "Words that the title, the tags or the text must hold",
        },
      },
      flags = {
        { name = "tag", type = "STRING", desc = "Only the notes with this tag" },
      },
      desc = "The notes (reference works) in a float: <CR> opens one",
      run = function(ctx)
        require("tasks_nvim.ui.notes_cmd").run(ctx)
      end,
    },

    {
      path = { "task", "estimate" },
      args = {
        {
          name = "area",
          type = "TASK_AREA",
          allow_all = true,
          optional = true,
          desc = "Area to total up, or all (default: all areas)",
        },
      },
      flags = filter_flags({
        FOR_FLAG,
        PLAN_FLAG,
        {
          name = "walk",
          bool = true,
          desc = "Ask for each missing effort or value, one task at a time",
        },
      }),
      desc = "Sums of effort and value of an area (default: all) or of one task and everything before it, with what is missing; --walk goes through the tasks without effort or value and asks for them one by one",
      run = function(ctx)
        cmd().estimate(ctx)
      end,
    },

    {
      path = { "task", "lists" },
      args = {},
      flags = {},
      desc = "Pick a named list (built in, saved, or from setup({ lists })) and open it as the task dashboard; save and delete lists with the dashboard key gl or `tasks lists`",
      run = function(ctx)
        cmd().lists(ctx)
      end,
    },

    {
      path = { "task", "quickwins" },
      args = {
        {
          name = "area",
          type = "TASK_AREA",
          allow_all = true,
          optional = true,
          desc = "Area to look at, or all (default: all areas)",
        },
      },
      flags = (function()
        -- `--quick-win`, `--value`, `--effort` and `--list` ARE (or would change) the definition here; `--status` defaults to what can be started.
        local skip = { ["quick-win"] = true, value = true, effort = true, sort = true, list = true }
        local out = {}
        for _, flag in ipairs(filter_flags({ PLAN_FLAG })) do
          if not skip[flag.name] then
            out[#out + 1] = flag
          end
        end
        vim.list_extend(out, {
          {
            name = "to",
            type = "TASK_TARGET",
            values = { "buffer", "clipboard", "qf", "file:", "echo", "mdview" },
            desc = "Deliver the report here (default: a scratch buffer)",
          },
          {
            name = "format",
            type = "STRING",
            values = { "md", "tsv", "ids" },
            desc = "Markdown report (default), tab-separated lines or ids",
          },
          {
            name = "by-actor",
            bool = true,
            desc = "Split the quick wins by who can do them",
          },
          {
            name = "paths",
            bool = true,
            desc = "Add the absolute path of each task file",
          },
          {
            name = "report",
            type = "STRING",
            desc = "Write the Markdown to this file (never replaces a hand-written one)",
          },
          { name = "force", bool = true, desc = "Replace an existing target of --to=file:" },
        })
        return out
      end)(),
      desc = "The quick wins (value 4+ and effort S or less by default, both written on the task), best return first, plus the small tasks that miss a value; --report=<file> writes the Markdown",
      run = function(ctx)
        cmd().quickwins(ctx)
      end,
    },

    {
      path = { "task", "waits" },
      args = {
        {
          name = "area",
          type = "TASK_AREA",
          allow_all = true,
          optional = true,
          desc = "Area to look at, or all (default: all areas)",
        },
      },
      flags = {},
      desc = "What the parked tasks wait for: per waits_for key the number of tasks and their areas, then the parked ones without a reason and the total",
      run = function(ctx)
        cmd().waits(ctx)
      end,
    },

    {
      path = { "task", "release" },
      args = {
        { name = "key", type = "STRING", desc = "The waits_for key to release (see waits)" },
      },
      flags = {
        { name = "dry-run", bool = true, desc = "Only name the tasks, write nothing" },
        { name = "yes", bool = true, desc = "Do not ask before the tasks are changed" },
      },
      desc = "Bring back what waited for a key: every parked task with waits_for=<key> gets status open and loses the key; asks first (--yes skips the question, --dry-run only names the tasks)",
      run = function(ctx)
        cmd().release(ctx)
      end,
    },

    {
      path = { "task", "open" },
      args = {
        {
          name = "id",
          type = "TASK_QUERY",
          optional = true,
          desc = "Task id or part of its name; with --desktop/--web optional (buffer task)",
        },
      },
      flags = {
        {
          name = "desktop",
          bool = true,
          desc = "Show the task in the running tasks-desktop (not on the workstation)",
        },
        {
          name = "web",
          bool = true,
          desc = "Show the task in tasks-web (`open.web_dir` of setup)",
        },
      },
      desc = "Open the file of a task (an open one, else its finished copy in Backlog/); a part of the name is enough when it points at one task, else the candidates are offered. --desktop / --web show the task alone in tasks-desktop (http://127.0.0.1:<port>/#task=<id>, port from its hub.json) or tasks-web (tasks.html#task=<id>) instead of opening the file",
      run = function(ctx)
        cmd().task_open(ctx)
      end,
    },

    {
      path = { "task", "web" },
      desc = "Open tasks.html of the tasks-web checkout (`open.web_dir`, else $REPOS_DIR/tasks-web) in the system browser; the page needs a Chromium browser and asks for the vault folder once. A missing checkout or tasks.html is told",
      run = function(ctx)
        cmd().task_web(ctx)
      end,
    },

    {
      path = { "task", "preview" },
      args = { { name = "id", type = "TASK_ID", allow_done = true, desc = ANY_TASK_DESC } },
      desc = "Show the file of a task (an open one, else its finished copy in Backlog/) rendered in the browser through mdview.nvim; the file is opened as it is, nothing is written to the vault",
      run = function(ctx)
        cmd().task_preview(ctx)
      end,
    },

    {
      path = { "task", "learn" },
      args = {
        {
          name = "action",
          type = "STRING",
          enum = { "toggle", "on", "off", "image", "follow" },
          optional = true,
          desc = "What to do (default: toggle)",
          enum_desc = {
            toggle = "the view on or off",
            on = "progress, image placeholders and folds in this buffer",
            off = "take the view off again",
            image = "show the image of the point under the cursor",
            follow = "open the task the point under the cursor was promoted to",
          },
        },
      },
      desc = "The learning tree of a path or a task's ## Lernpunkte in this buffer: progress per point as virtual text, folds per point, a placeholder line per image (images.nvim or mdview.nvim show it)",
      run = function(ctx)
        learn().cmd_learn(ctx)
      end,
    },

    {
      path = { "task", "point" },
      args = {
        {
          name = "state",
          type = "STRING",
          enum = { "next", "open", "learned", "seen", "dropped", "blocked" },
          optional = true,
          desc = "The new mark (default: next, [ ] -> [x] -> [~] -> [-] -> [ ])",
        },
      },
      desc = "Change the mark of the learning point under the cursor; seen and dropped take the reason as the rest of the line or ask for it",
      run = function(ctx)
        learn().cmd_point(ctx)
      end,
    },

    {
      path = { "task", "xp" },
      args = {
        {
          name = "value",
          type = "STRING",
          optional = true,
          desc = "A whole number from 0 to 100000, or clear (default: ask)",
        },
      },
      desc = "Set the XP of the learning point under the cursor ({xp=N} in its line); a parent sums its children",
      run = function(ctx)
        learn().cmd_xp(ctx)
      end,
    },

    {
      path = { "task", "reward" },
      args = {
        {
          name = "level",
          type = "STRING",
          desc = "The number of the level in ## Level, or done for the line of the whole path",
        },
      },
      flags = {
        { name = "undo", bool = true, desc = "Mark the reward as not granted again" },
      },
      desc = "Mark the reward of a level of the learning path in this buffer as granted (gegönnt): [x] in ## Level",
      run = function(ctx)
        learn().cmd_reward(ctx)
      end,
    },

    {
      path = { "task", "promote" },
      args = {
        {
          name = "point",
          type = "STRING",
          optional = true,
          desc = "<area>/<slug>#<key|n> of a path or task (default: the point under the cursor)",
        },
      },
      flags = {
        {
          name = "area",
          type = "STRING",
          desc = "Area of the new task (default: the container's)",
        },
        {
          name = "title",
          type = "STRING",
          desc = "Title of the new task (default: the point's text)",
        },
        {
          name = "actor",
          type = "STRING",
          enum = { "cdx", "me", "pair" },
          desc = "Who works on the new task",
        },
        {
          name = "tags",
          type = "STRING",
          desc = "More tags (comma list); on-/not-on-workstation of the path come along anyway",
        },
        {
          name = "after",
          type = "STRING",
          desc = "Tasks the new one comes after (comma list of ids)",
        },
        {
          name = "effort",
          type = "STRING",
          desc = "Effort of the new task (XS..XL or days like 0.5d)",
        },
        { name = "dry-run", bool = true, desc = "Say what would happen, write nothing" },
        { name = "no-index", bool = true, desc = "Leave the area indexes as they are" },
      },
      desc = "Make a task of a learning point: its subtree moves into the task, the point's line gets → <id>, the new task opens",
      run = function(ctx)
        learn().cmd_promote(ctx)
      end,
    },

    {
      path = { "task", "unpromote" },
      args = {
        {
          name = "point",
          type = "STRING",
          optional = true,
          desc = "<area>/<slug>#<key|n> (default: the point under the cursor)",
        },
      },
      flags = {
        { name = "dry-run", bool = true, desc = "Say what would happen, write nothing" },
        { name = "no-index", bool = true, desc = "Leave the area indexes as they are" },
      },
      desc = "Take a promotion back while the task holds no work of its own: its tree returns below the point, the task file goes",
      run = function(ctx)
        learn().cmd_unpromote(ctx)
      end,
    },

    {
      path = { "meeting", "list" },
      args = {
        {
          name = "area",
          type = "TASK_AREA",
          optional = true,
          desc = "Area whose meetings to pick from (default: every area)",
        },
      },
      flags = {
        {
          name = "section",
          type = "STRING",
          values = {
            "agenda",
            "teilnehmer",
            "unterlagen",
            "protokoll",
            "beschluesse",
            "folgeaufgaben",
            "ergebnis",
          },
          desc = "Open the picked meeting at this section",
        },
      },
      desc = "Picker over the meetings (the coming ones first) that opens the one picked; section=<word> jumps to a section",
      run = function(ctx)
        require("tasks_nvim.ui.meeting_cmd").list(ctx)
      end,
    },

    {
      path = { "meeting", "open" },
      args = { { name = "id", type = "STRING", desc = "Id of the meeting, as area/slug" } },
      flags = {
        {
          name = "section",
          type = "STRING",
          values = {
            "agenda",
            "teilnehmer",
            "unterlagen",
            "protokoll",
            "beschluesse",
            "folgeaufgaben",
            "ergebnis",
          },
          desc = "Jump to this section",
        },
      },
      desc = "Open a meeting file, at a section when section=<word> is given",
      run = function(ctx)
        require("tasks_nvim.ui.meeting_cmd").open_cmd(ctx)
      end,
    },

    {
      path = { "meeting", "new" },
      args = { { name = "area", type = "TASK_AREA", desc = "Area to make the meeting in" } },
      flags = {
        {
          name = "prep",
          bool = true,
          desc = "Also make a preparation task due the day before and name it in the meeting",
        },
        {
          name = "prep-title",
          type = "STRING",
          desc = "Preparation task title, no blanks (implies --prep)",
        },
        {
          name = "overlap",
          type = "STRING",
          values = { "ok" },
          desc = "ok: the meeting may overlap another one",
        },
      },
      desc = 'Make a meeting from the rest of the line, read by the quick capture ("Mo 14:00-15:00 Sync @teams https://... #area/task !-15m"), and open it',
      run = function(ctx)
        require("tasks_nvim.ui.meeting_cmd").new(ctx)
      end,
    },

    {
      path = { "meeting", "close" },
      -- A result of several words needs "\ " for its blanks; a surplus word would be cut off without a word.
      strict = true,
      args = { { name = "id", type = "STRING", desc = "Id of the meeting, as area/slug" } },
      flags = {
        { name = "result", type = "STRING", desc = "The result, written into ## Ergebnis" },
      },
      desc = "Mark a meeting done (at any time, with or without a result)",
      run = function(ctx)
        require("tasks_nvim.ui.meeting_cmd").close(ctx)
      end,
    },

    {
      path = { "activity" },
      args = {
        {
          name = "from",
          type = "STRING",
          optional = true,
          values = { "week", "month", "today", "7d", "2w" },
          desc = "week (default), month, or the first day: YYYY-MM-DD, today, <n>d or <n>w ago",
        },
        {
          name = "to",
          type = "STRING",
          optional = true,
          values = { "today" },
          desc = "The last day, written like the first (default: today)",
        },
      },
      flags = {
        {
          name = "gap",
          type = "STRING",
          values = { "30", "60", "120", "240" },
          desc = "Minutes without a commit that end a session, 30 to 240 (default: 60)",
        },
        {
          name = "area",
          type = "TASK_AREA",
          desc = "Only this area or group (default: every area)",
        },
      },
      desc = "Tasks made and finished in a week, a month or a window of days, and the sessions, in a float; p and n turn to the period before and after",
      run = function(ctx)
        require("tasks_nvim.ui.activity_cmd").run(ctx)
      end,
    },

    {
      path = { "time" },
      args = {
        {
          name = "area",
          type = "TASK_AREA",
          optional = true,
          desc = "Area whose entries to show (default: every area)",
        },
      },
      flags = {
        {
          name = "since",
          type = "STRING",
          values = { "today", "7d", "2w" },
          desc = "First day: YYYY-MM-DD, today, <n>d or <n>w ago (default: today)",
        },
        {
          name = "until",
          type = "STRING",
          values = { "today" },
          desc = "Last day, written like since (default: today)",
        },
        {
          name = "type",
          type = "STRING",
          values = require("tasks_nvim.time_entries").TYPES,
          desc = "Only the entries of this type",
        },
        {
          name = "calendar",
          type = "STRING",
          values = { "work", "study" },
          desc = "work (default) or study, the private study time",
        },
      },
      desc = "The calendar entries that are no meetings, of today or a window, with the sums per type; the one picked opens in its day file",
      run = function(ctx)
        require("tasks_nvim.ui.time_cmd").list(ctx)
      end,
    },

    {
      path = { "time", "add" },
      args = {
        { name = "area", type = "TASK_AREA", desc = "Area to add the entry to" },
        {
          name = "time",
          type = "STRING",
          values = { "now", "all-day" },
          desc = "now (begins an open entry), HH:MM-HH:MM, HH:MM- (open), -HH:MM or all-day",
        },
      },
      flags = {
        {
          name = "date",
          type = "STRING",
          values = { "today", "1d" },
          desc = "The day: YYYY-MM-DD, today or <n>d ago (default: today)",
        },
        { name = "tags", type = "STRING", desc = "Tags, separated by commas" },
        {
          name = "calendar",
          type = "STRING",
          values = { "work", "study" },
          desc = "work (default) or study, the private study time",
        },
      },
      desc = "Add a calendar entry; the rest of the line is its type and title (`now work Report`), without a type it is picked from a list",
      run = function(ctx)
        require("tasks_nvim.ui.time_cmd").add(ctx)
      end,
    },

    {
      path = { "time", "end" },
      args = {
        {
          name = "area",
          type = "TASK_AREA",
          optional = true,
          desc = "Area whose open entry to end (default: every area)",
        },
      },
      flags = {
        { name = "time", type = "STRING", desc = "When it ended, HH:MM (default: now)" },
      },
      desc = "End the open calendar entry now or at --time=HH:MM; asks which when several are open",
      run = function(ctx)
        require("tasks_nvim.ui.time_cmd").finish(ctx)
      end,
    },

    {
      path = { "time", "types" },
      desc = "The types and categories of the calendar entries: make, change, hide or remove those of the vault",
      run = function()
        require("tasks_nvim.ui.time_types_cmd").list()
      end,
    },

    {
      path = { "checklist" },
      args = {
        {
          name = "list",
          type = "TASK_CHECKLIST",
          optional = true,
          desc = "The list to show (default: pick one)",
        },
      },
      desc = "The checklists of the vault (_list-<slug>/): pick one (title, open entries) or name it, and it opens in a buffer of its own, newest entry first; there a adds, x ticks, <CR> opens the entry as a file, D deletes, T makes a task, f filters (g? lists the keys)",
      run = function(ctx)
        require("tasks_nvim.ui.checklist_view").cmd(ctx)
      end,
    },

    {
      path = { "checklist", "new" },
      args = {},
      desc = "Make a checklist named by the rest of the line and show it",
      run = function(ctx)
        require("tasks_nvim.ui.checklist_view").cmd_new(ctx)
      end,
    },

    {
      path = { "checklist", "add" },
      args = {
        { name = "list", type = "TASK_CHECKLIST", desc = "The list to add the entry to" },
      },
      desc = "Add the rest of the line to a checklist as an entry; a #word becomes a tag (`Ticket #sap` -> Ticket, tag sap)",
      run = function(ctx)
        require("tasks_nvim.ui.checklist_view").cmd_add(ctx)
      end,
    },

    {
      path = { "intent" },
      args = {
        {
          name = "file",
          type = "STRING",
          optional = true,
          desc = "File with a wkd-intent/1 (none: the clipboard)",
        },
      },
      desc = "Take an intent from another app: open the filled form, or the task it names",
      run = function(ctx)
        cmd().intent(ctx)
      end,
    },

    {
      path = { "open" },
      args = {
        { name = "area", type = "TASK_AREA", desc = "Area whose files to pick from" },
        {
          name = "folder",
          type = "STRING",
          enum = { "tasks", "roadmap", "backlog", "handover", "notes", "all" },
          optional = true,
          desc = "Folder of the area to look in (default: all)",
          enum_desc = {
            tasks = "the open task files",
            roadmap = "the whole ROADMAP/ folder",
            backlog = "the finished tasks",
            all = "everything in the area",
          },
        },
      },
      flags = {
        {
          name = "action",
          type = "STRING",
          enum = { "files", "grep", "smart" },
          desc = "What the picker searches: file names, content or both",
          enum_desc = {
            files = "pick a file by name",
            grep = "search the content of the files",
            smart = "names and content in one live picker",
          },
        },
        { name = "list", bool = true, desc = "Print the file list instead of opening a picker" },
        {
          name = "to",
          type = "TASK_TARGET",
          values = { "buffer", "clipboard", "file:", "echo" },
          desc = "Deliver the file list to a target instead of a picker",
        },
        { name = "force", bool = true, desc = FORCE_DESC },
      },
      desc = "Picker over the files of one folder of an area (tasks|roadmap|backlog|handover|notes|all, default all) through pickers.nvim; --action=grep|smart searches content, --list or --to= delivers the file list",
      run = function(ctx)
        cmd().open_area(ctx)
      end,
    },
  }
end

---Where a nested path lands in the flat grammar of `:Tasks <verb>`.
---@param path string[]
---@return string[]
local function flat_path(path)
  local head = path[1]
  if head == "tasks" then
    return path[2] and { path[2] } or { "list" }
  elseif head == "task" then
    return { path[2] }
  elseif head == "open" then
    return { "folder" }
  end
  return path
end

---The route list of a verb.
---  - default (nested): `tasks`, `tasks index`, `task new|set|done|...`, `open` -- the nested grammar for a host verb
---  - `opts.flat = true`: the grammar of `:Tasks`: `list`, `index`, `new`, `set`, `done`, `attach`, `folderize`,
---    `template`, `open <id>`, `preview <id>`, and `folder <area> ...` (the old `open <area>`)
---@param opts? { flat?: boolean }
---@return table[] routes
function M.routes(opts)
  local routes = nested_routes()
  if opts and opts.flat then
    for _, route in ipairs(routes) do
      route.path = flat_path(route.path)
    end
  end
  return routes
end

return M
