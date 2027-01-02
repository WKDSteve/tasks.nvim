---@module 'tasks_nvim.contract'
---@brief The read side of the machine contract `tasks-export/1`: the documents an app, an agent or CI reads.
---@description
--- One Lua table per document kind, built from what the engine already knows (`scan`, `plan`, `next_pick`, `model`,
--- `estimate`), never from a second reading of the files; `encode` turns a document into its canonical bytes
--- (`lib.nvim.json.canonical`). The contract is versioned (`schema: 1`), only ever grows inside a version, and is described by
--- the JSON Schemas in `schemas/tasks-export/1/`. The Markdown files stay the single source of truth.
---
--- Documents (`kind`): `tasks.hello`, `tasks.snapshot`, `tasks.list`, `tasks.task`, `tasks.next`, `tasks.areas`, `tasks.finished`, `tasks.history`, `tasks.links`, `tasks.groupings`,
--- `tasks.views`, `tasks.waits`, `tasks.meetings`, `tasks.meeting`, `tasks.meetingparse`, `tasks.contacts`, `tasks.contact`, `tasks.error`. Every one starts with the same head (`schema`, `plugin`, `kind`, `generated_at`, `vault.id`,
--- `engine`); a document that comes from a scan also carries `rev` (what the vault looked like) and `digest` (the hash
--- of the content: without `generated_at` and `engine`, so two runs on an unchanged vault have the same digest).
---
--- Rules the documents keep:
---  - **no path of this machine**: a file is `<area>/ROADMAP/tasks/<slug>.md`, relative to the vault; an absolute
---    `refs:` entry shows as `<external>/<name>`, and the vault root inside a message is `<vault>`;
---  - **missing means unknown, never 0**: a task without an effort has no `effort_days` and no `roi`;
---  - **a broken task is still there** (`valid: false`, `problems`), it does not vanish from the list;
---  - **a document is at most 8 MiB**; a bigger one is the error `payload_too_large`, not a cut-off document;
---  - an empty container is `[]` or `{}` as its kind says (`lib.nvim.json.canonical`), never the other.
---
--- Only reads: nothing here changes a file. Not its job: parsing a request, mapping an error to a code (`api`), the
--- command line (`cli`).

local doc_mod = require("lib.nvim.contract.doc")
local activity = require("tasks_nvim.activity")
local backlog_cache = require("tasks_nvim.backlog_cache")
local check = require("tasks_nvim.check")
local done_flow = require("tasks_nvim.done_flow")
local error_codes = require("lib.nvim.contract.errors")
local estimate = require("tasks_nvim.estimate")
local exercise = require("tasks_nvim.exercise")
local fsio = require("tasks_nvim.fsio")
local history = require("tasks_nvim.history")
local json = require("lib.nvim.json.canonical")
local links = require("tasks_nvim.links")
local code_places = require("tasks_nvim.code_places")
local contacts = require("tasks_nvim.contacts")
local cut_text = require("tasks_nvim.cut")
local machines = require("tasks_nvim.machines")
local checked = require("tasks_nvim.checked")
local meetings = require("tasks_nvim.meetings")
local model = require("tasks_nvim.model")
local next_pick = require("tasks_nvim.next_pick")
local plan = require("tasks_nvim.plan")
local plan_scope = require("tasks_nvim.plan_scope")
local scan = require("tasks_nvim.scan")
local staleness = require("tasks_nvim.staleness")
local sync_guard = require("tasks_nvim.sync_guard")
local vault = require("tasks_nvim.vault")
local waits = require("tasks_nvim.waits")

local M = {}

---The version of the contract (`schema` of every document).
M.SCHEMA = 1

---The most conflict copies a snapshot names.
M.SYNC_CONFLICTS_MAX = 100

M.PLUGIN = "tasks.nvim"

---The engine's own version (not the contract's).
M.ENGINE_VERSION = "0.1.0-dev"

---What this engine can answer; an app shows only what is listed here. Sorted.
---`ops` is the write door (`set`, `new`, `reorder`, `done`, `move_area`, `plan_new`, `plan_set`, `plan_close`, `project_new`, `project_set`, `project_close`, `milestone_new`, `milestone_set`, `tick_step`, `add_steps`, `answer`, `append_note`, `reopen`, `set_body`, `set_section`, `view_save`, `view_delete`, `attach`), `if_match` the compare-and-set on a task's
---`etag`, `done_preview` what `done` needs first, `reorder` a move inside a group, `move_area_preview` the report of a
---move to another area (the move itself is not there yet). `waits_for` says that a task carries what it waits for
---(`set` and `new` take the key, `list` and `order` filter by it), `waits` is the overview of those keys.
---@type string[]
M.CAPABILITIES = {
  "activity",
  "activity_commits",
  "activity_extra_commits",
  "activity_session_ids",
  "activity_sessions",
  "add_steps",
  "agent_answer",
  "answer",
  "append_note",
  "areas",
  "attach",
  "attach_badge",
  "board_external",
  "bodies",
  "chapters",
  "check",
  "check_etag",
  "checked_on",
  "checklist",
  "checklist_class",
  "checklists",
  "ci",
  "claim_place",
  "claims",
  "claims_refresh",
  "cloud_refs",
  "code_places",
  "competences",
  "contact",
  "contact_text",
  "contacts",
  "contacts_export",
  "contacts_export_skipped",
  "contacts_import",
  "decisions",
  "done_preview",
  "done_preview_routines",
  "eff_prio",
  "entry_children",
  "entry_favorite",
  "entry_nest",
  "entry_order",
  "entry_relist",
  "estimate",
  "etag",
  "find",
  "finished",
  "finished_ci",
  "finished_created",
  "finished_dates",
  "finished_window",
  "finished_window_dates",
  "groupings",
  "hello",
  "history",
  "history_dimensions",
  "history_events",
  "icon",
  "if_match",
  "intent",
  "late_blockers",
  "learn_evidence",
  "learn_history",
  "learn_next",
  "learn_next_needs_result",
  "learn_notes",
  "learn_questions",
  "links",
  "list",
  "list_not_tag",
  "list_query",
  "lists",
  "machines",
  "meeting",
  "meeting_agenda_proposals",
  "meeting_bodies",
  "meeting_call_files",
  "meeting_ops",
  "meeting_overlap_ok",
  "meeting_parse",
  "meeting_prep",
  "meeting_series",
  "meeting_source",
  "meetings",
  "milestone",
  "milestone_new",
  "milestone_set",
  "milestones",
  "move_area",
  "move_area_preview",
  "move_versions",
  "next",
  "next_machine",
  "next_not_category",
  "node_note",
  "node_result",
  "node_set",
  "ops",
  "optional_node_progress",
  "optional_points",
  "order",
  "outcome",
  "participant_contacts",
  "path",
  "path_close",
  "path_due",
  "path_from_draft",
  "path_hours",
  "path_levels",
  "path_marks",
  "path_needs_result",
  "path_new",
  "path_plan",
  "path_questions",
  "path_reward",
  "path_set",
  "path_tags",
  "path_xp",
  "paths",
  "paths_levels",
  "plan_assets",
  "plan_close",
  "plan_compare",
  "plan_for",
  "plan_history",
  "plan_links",
  "plan_milestone",
  "plan_new",
  "plan_set",
  "project_close",
  "project_includes",
  "project_kind",
  "project_new",
  "project_paths",
  "project_set",
  "projects",
  "promote",
  "release",
  "release_state",
  "relinked",
  "reminders",
  "reopen",
  "reorder",
  "reorder_area",
  "reorder_basis",
  "repeat",
  "repeat_steps",
  "report",
  "report_named_by",
  "report_named_by_finished",
  "reports",
  -- `tasks.reports` takes `tag` and `search` and its items carry `tags`
  "reports_filter",
  "requires",
  "rounds",
  "rule",
  "set_body",
  "set_section",
  "snapshot",
  "snapshot_sync_conflicts",
  "started",
  "task",
  "task_assets",
  "task_delete",
  "task_finished",
  "task_model",
  "task_tree",
  "tick_step",
  "time_assets",
  "time_attach",
  "time_by_path",
  "time_cases",
  "time_custom_types",
  "time_detach",
  "time_entries",
  "time_export_calendars",
  "time_export_ics",
  "time_gaps",
  "time_log",
  "time_log_entry",
  "time_open_entries",
  "time_open_start",
  "time_ops",
  "time_path",
  "time_point",
  "time_projects",
  "time_read_ics",
  "time_restore",
  "time_stats",
  "time_study",
  "time_type_list",
  "time_types",
  "time_types_edit",
  "touches",
  "vault_marker",
  "view_delete",
  "view_no_tags",
  "view_save",
  "views",
  "waits",
  "waits_for",
  "work_order",
  "work_order_fields",
  "xp",
}

---Sizes the contract promises to keep.
M.LIMITS = { title = 300, summary = 1000, body_bytes = 262144, list_items = 100, batch_ops = 100 }

---The most meeting ids a task entry names (`meetings`); `meetings_truncated` says there are more.
M.MEETINGS_PER_TASK = 20

---The messages of the engine that carry no code of their own, matched before the shared patterns of
---`lib.nvim.contract.errors` (`{ code, find, retryable? }`). The one fragile spot, until every source gives its code.
---@type Lib.Contract.ErrorPattern[]
M.ERROR_PATTERNS = {
  -- a refused marker file (`vault_marker`): the message always starts with the file name and holds no path. The shared
  -- vocabulary of `lib.nvim.contract.errors` has no word of its own for it, so it is `invalid_argument`; a reader that
  -- wants the cause shows the message (it names the key or the version).
  { code = "invalid_argument", find = { "tasks-vault.json:" } },
  -- a task somebody else has claimed (`tasks_nvim.claims`): the message names the owner and the time; the shared
  -- vocabulary has no word of its own for it
  { code = "conflict", find = { " is claimed by " } },
  -- git rewrites the tree of the vault (`tasks_nvim.gitbusy`): nothing was written, the same call works in a moment
  { code = "locked", find = { "git is rewriting the vault" }, retryable = true },
  -- an intent `wkd-intent/1` the engine refused (`tasks_nvim.intent`): nothing was written, the message names every problem
  { code = "invalid_argument", find = { "intent refused: " } },
  { code = "not_found", find = { "vault not found", "unknown area" } },
  {
    code = "invalid_argument",
    find = { "expected <area>/<slug>", "invalid area name", "nothing to set" },
  },
}

local plugin_root =
  vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(fsio.norm(debug.getinfo(1, "S").source:sub(2)))))

-- Head, seal, canonical bytes, the 8 MiB limit and the path rules are `lib.nvim.contract.doc`'s; what a document
-- CONTAINS is this module's.
local builder = doc_mod.new({
  plugin = M.PLUGIN,
  schema = M.SCHEMA,
  scope_key = "vault",
  engine_version = M.ENGINE_VERSION,
  plugin_root = plugin_root,
})

-- Seams for specs and golden files: read at call time, so a spec replaces them on this module.
local base_clock, base_engine_info = builder.clock, builder.engine_info
builder.clock = function()
  return M.clock()
end
builder.engine_info = function()
  return M.engine_info()
end

---The time a document is stamped with (UTC, `YYYY-MM-DDTHH:MM:SSZ`). A seam: golden files and reproducible runs set a
---fixed one; nothing else changes it.
---@return string
function M.clock()
  return base_clock()
end

---What the head says about the engine (same seam, same reason).
---@return { version: string, git: string, nvim: string }
function M.engine_info()
  return base_engine_info()
end

---Ask git for the commit of the engine (`engine.git` in every head) in the background, so that no document waits for
---it: the editor calls it right before each write through the door (`ops.run`), whose head it never reads; a document
---made while the lookup runs says "unknown". Not in `setup` (no process on load or setup, SEC-22). The CLI and
---`tasks-host` never call it: there the wait does not hurt, and a process still running at the end of a CLI run would
---be a leftover. Does nothing when the answer is known or a lookup runs already.
function M.prewarm()
  builder.prewarm()
end

---The head every document starts with.
---@type fun(kind: string, root?: string): table
M.head = builder.head

local relative, safe_path, redact, seal =
  builder.relative, builder.safe_path, builder.redact, builder.seal

-- ── small helpers ────────────────────────────────────────────────────────────

---@param n number
---@return number
local function round2(n)
  return math.floor(n * 100 + 0.5) / 100
end

---@param s string
---@param max integer  # characters
---@return string
local function clip(s, max)
  if vim.fn.strchars(s) <= max then
    return s
  end
  return vim.fn.strcharpart(s, 0, max - 1) .. "\226\128\166"
end

---The version tag of a file's bytes: what a later write compares against.
---@param path string
---@return string|nil
local function etag_of(path)
  if fsio.is_link(path) then
    return nil
  end
  local text = fsio.read(path)
  if not text then
    return nil
  end
  return fsio.etag(text)
end

---The version tag of a plan or project file of `view`, read once per view: the snapshot names it beside the file
---(`etag`, the `if_match` of `plan_set` / `project_set`) and its `rev` covers it.
---@param view Tasks.ContractView
---@param path string
---@return string|nil
local function file_etag(view, path)
  view.file_etags = view.file_etags or {}
  local known = view.file_etags[path]
  if known == nil then
    known = etag_of(path) or false
    view.file_etags[path] = known
  end
  return known or nil
end

---The most reminders of finished tasks a snapshot carries (the oldest dates first).
M.REMINDERS_MAX = 100

---The finished tasks that carry a reminder. A task that is done leaves the open list, and a reminder is most often set
---exactly then ("look at the result in a week"): without this the date would be written and never seen again.
---@param root string
---@return table[] reminders  `{ id, area, title, remind, etag, done_in? }`, the oldest date first
---@return string[] errors  folders that were not read (they lead out of the vault), relative to the vault
local function done_reminders(root)
  local out = {}
  -- the finished tasks kept between calls (`tasks_nvim.backlog_cache`): a stat per Backlog folder, not per file
  local found, walk_errors = {}, {}
  for _, a in ipairs(vault.areas(root)) do
    local tasks, errors = backlog_cache.tasks(root, a.name)
    for _, e in ipairs(type(errors) == "table" and errors or { errors }) do
      walk_errors[#walk_errors + 1] = e
    end
    for _, task in ipairs(tasks or {}) do
      if model.is_date(task.remind) then
        found[#found + 1] = task
      end
    end
  end
  for _, task in ipairs(found) do
    out[#out + 1] = json.object({
      id = task.id,
      area = task.area,
      title = task.title,
      remind = task.remind,
      remind_at = model.is_time(task.remind_at) and task.remind_at or nil,
      remind_to = (function()
        local ok = vim.tbl_filter(model.is_email, task.remind_to or {})
        return #ok > 0 and ok or nil
      end)(),
      etag = etag_of(task.path),
      done_in = task.done_in,
    })
  end
  table.sort(out, function(a, b)
    if a.remind ~= b.remind then
      return a.remind < b.remind
    end
    return a.id < b.id
  end)
  while #out > M.REMINDERS_MAX do
    out[#out] = nil
  end
  local errors = {}
  for _, e in ipairs(walk_errors or {}) do
    errors[#errors + 1] = redact(root, tostring(e))
  end
  return out, errors
end

-- ── entries ──────────────────────────────────────────────────────────────────

---The claim of a task as the entry carries it, `nil` when there is none. `expired` is the engine's judgement at the time
---of the document: a reader that keeps the document longer compares `until` with its own clock.
---@param root string
---@param id string
---@return table|nil
function M.claim_entry(root, id)
  local claims = require("tasks_nvim.claims")
  local all = fsio.scope_memo("claims:" .. root, function()
    return claims.list(root)
  end)
  local claim = all[id]
  if not claim then
    return nil
  end
  -- where, on which machine, from which chat (capability `claim_place`): each only when the claim says it; `ip` only
  -- when it was asked for. Names, never a path of this machine.
  return json.object({
    by = claim.by,
    since = claim.since,
    ["until"] = claim.until_,
    expired = claim.until_ <= claims.now(),
    host = claim.host,
    role = claim.role,
    where = claim.where and json.object(vim.deepcopy(claim.where)) or nil,
    session = claim.session and json.object(vim.deepcopy(claim.session)) or nil,
    on = claim.on,
    ip = claim.ip,
  })
end

---The machines a task was worked on, as a document names them: nil without any.
---@param task Tasks.Task
---@return string[]|nil
local function worked_on(task)
  local names = machines.merge(task.worked_on)
  return #names > 0 and names or nil
end

---The `machine` of a request as a set (`machines.filter`): nil when none was asked for.
---@param list any
---@return table<string, boolean>|nil set
---@return Tasks.ContractError|nil err
local function machine_set(list)
  if list == nil then
    return nil, nil
  end
  local set, err = machines.filter(list)
  if not set then
    return nil,
      {
        code = "invalid_argument",
        message = err --[[@as string]],
        retryable = false,
      }
  end
  return set, nil
end

---@param root string
---@param task Tasks.Task
---@param node? Tasks.PlanNode
---@param rank? integer
---@param meeting_ids? string[]  # The meetings that name the task (`meetings.by_task`), the earliest first.
---@param late? Tasks.LateBlocker[]  # Its blockers due after it begins (`tasks_nvim.late`).
---@return table
local function task_entry(root, task, node, rank, meeting_ids, late)
  local days = model.effort_days(task.effort)
  local roi = model.roi(task)
  local entry = {
    id = task.id,
    area = task.area,
    slug = task.slug,
    title = task.title,
    status = model.is_status(task.status) and task.status or nil,
    kind = model.is_kind(task.kind) and task.kind or nil,
    prio = task.prio,
    order = task.order,
    effort = days and task.effort or nil,
    effort_days = days,
    value = task.value,
    roi = roi and round2(roi) or nil,
    actor = model.actor(task),
    actor_written = task.actor ~= nil and model.is_actor(task.actor) or nil,
    -- the recommended model family (capability `task_model`); only when the file names a word
    model = task.model,
    severity = model.is_severity(task.severity) and task.severity or nil,
    -- only a task that names a valid key, so a document without one reads as before (a value that is no key is the
    -- `invalid-waits-for` problem of the task)
    waits_for = model.is_waits_for(task.waits_for) and task.waits_for or nil,
    created = model.is_date(task.created) and task.created or nil,
    updated = model.is_date(task.updated) and task.updated or nil,
    -- the date only; whether it is due is for the reader to say (a digest does not change with the day)
    remind = model.is_date(task.remind) and task.remind or nil,
    -- the hour the reminder of that day is sent (only beside a valid day)
    remind_at = model.is_date(task.remind) and model.is_time(task.remind_at) and task.remind_at
      or nil,
    -- the e-mail addresses the reminder of that day is sent to (only valid ones, only beside a valid day)
    remind_to = (function()
      local ok = model.is_date(task.remind) and vim.tbl_filter(model.is_email, task.remind_to or {})
        or {}
      return #ok > 0 and ok or nil
    end)(),
    due = model.is_date(task.due) and task.due or nil,
    start = model.is_date(task.start) and task.start or nil,
    -- the day it was begun (capability `started`): the first change to `doing`, a claim, wrote it
    started = model.is_date(task.started) and task.started or nil,
    claim = M.claim_entry(root, task.id),
    -- a routine: the interval and where the next round counts from (only well-formed values)
    -- (capability `repeat_steps`: `repeat` may be a ladder `1w,4w,12w`, with `repeat_step` the round of it, and
    -- `repeat_after` what the routine starts after)
    ["repeat"] = model.is_repeat_steps(task.repeat_every) and task.repeat_every or nil,
    repeat_from = model.is_repeat_from(task.repeat_from) and task.repeat_from or nil,
    repeat_step = model.is_repeat_steps(task.repeat_every) and task.repeat_step or nil,
    repeat_after = model.is_repeat_after(task.repeat_after) and task.repeat_after or nil,
    plan = task.plan,
    project = task.project,
    phase = task.phase,
    -- the other plans the task plays into; only when it names some (capability `touches`)
    touches = (task.touches and #task.touches > 0) and vim.list_slice(task.touches, 1) or nil,
    done_in = task.done_in,
    -- only when the task lists commits, so a document without them reads as before
    commits = (task.commits and #task.commits > 0) and vim.list_slice(task.commits, 1) or nil,
    -- the CI state of those commits; only when the file says so (capability `ci`)
    ci = model.is_ci(task.ci) and task.ci or nil,
    tags = vim.list_slice(task.tags or {}, 1),
    category = model.categories(task),
    -- only when the task names a known scope, so a document without one reads as before (an unknown word of a
    -- hand-written file is the `unknown-scope` finding of `check`, not a value the schema's enum would refuse)
    scope = (function()
      local known = vim.tbl_filter(model.is_scope, task.scope or {})
      return #known > 0 and known or nil
    end)(),
    blocked_by = vim.list_slice(task.blocked_by or {}, 1),
    after = vim.list_slice(task.after or {}, 1),
    -- the blockers (hard and soft) due after the task begins; only when there are some (capability `late_blockers`)
    late_blockers = (late and #late > 0) and vim.tbl_map(function(l)
      return { id = l.id, kind = l.kind, due = l.due, against = l.against }
    end, late) or nil,
    refs = vim.tbl_map(function(r)
      return safe_path(root, r)
    end, task.refs or {}),
    -- only when the task lists web links, so a document without them reads as before
    -- a hand-written entry that is no http(s) address is a `bad-link` problem of the task and is not handed on: a
    -- client draws `links` clickable
    links = (function()
      local ok = vim.tbl_filter(model.is_web_link, task.links or {})
      return #ok > 0 and ok or nil
    end)(),
    -- the files in the folder of a sync service (`<service>:<path>`, each device resolves it against its own folder);
    -- only when the task names some (capability `cloud_refs`). One that breaks a rule is a `bad-cloud-ref` problem of the
    -- task and is not handed on
    cloud_refs = (function()
      local ok = vim.tbl_filter(function(r)
        return model.cloud_ref_problem(r) == nil
      end, task.cloud_refs or {})
      return #ok > 0 and ok or nil
    end)(),
    -- the places in code (`[<repo>:]<path>[#<name>]`); only when the task names some (capability `code_places`). A
    -- hand-written place that breaks a rule is a `bad-code` problem of the task and is not handed on: a client opens it
    code = (function()
      local ok = vim.tbl_filter(function(p)
        return code_places.problem(p) == nil
      end, task.code or {})
      -- a hand-written file with more places than allowed is `bad-code`; the entry keeps the schema's limit
      return #ok > 0 and vim.list_slice(ok, 1, code_places.MAX) or nil
    end)(),
    -- what the task stands for; only when the file has it (capability `icon`)
    icon = M.icon_entry(task.icon),
    cover = task.cover,
    -- how the task ended, or a note of it in advance; the learning point it was promoted from (capability `outcome`)
    outcome = model.is_outcome(task.outcome) and task.outcome or nil,
    outcome_reason = task.outcome_reason,
    -- where it was worked on and finished (capability `machines`); only names, only when the file has them
    worked_on = worked_on(task),
    finished_on = machines.name(task.finished_on),
    -- where its commits were checked (capability `checked_on`): from the history of testing.nvim, never written
    checked_on = checked.of(task.commits),
    point = task.point,
    -- the XP of a learning task; only when the file has them (capability `xp`)
    xp = task.xp,
    summary = clip(task.summary or "", M.LIMITS.summary),
    -- the meetings that name the task (`tasks:` of a meeting file), the earliest first; only when there are some, so a
    -- document without meetings reads as before
    meetings = meeting_ids
        and #meeting_ids > 0
        and vim.list_slice(meeting_ids, 1, M.MEETINGS_PER_TASK)
      or nil,
    meetings_truncated = meeting_ids and #meeting_ids > M.MEETINGS_PER_TASK or nil,
    folder = task.folder,
    file = relative(root, task.path) or vim.fs.basename(task.path),
    valid = task.valid,
    problems = {},
  }
  if task.plan_steps then
    entry.steps = json.object({
      total = task.plan_steps.total,
      ticked = task.plan_steps.ticked,
      dropped = task.plan_steps.dropped,
    })
  end
  -- Only a task with the test-sheet block of testing.nvim says so: a document without it reads as before.
  if task.sheets then
    local counts = {}
    for _, s in ipairs(require("tasks_nvim.sheets").STATES) do
      counts[s] = task.sheets.counts[s]
    end
    entry.sheets = json.object({
      state = task.sheets.state,
      total = task.sheets.total,
      counts = json.object(counts),
      reason = task.sheets.reason,
    })
  end
  -- Only a task that waits for an answer says so: a document without open questions reads as before.
  if task.questions and task.questions.open > 0 then
    entry.open_questions = task.questions.open
  end
  for i, msg in ipairs(task.errors or {}) do
    entry.problems[#entry.problems + 1] =
      { code = task.error_codes[i] or "invalid", msg = redact(root, msg) }
  end
  entry.etag = task.etag or etag_of(task.path)
  if node then
    local r = {
      state = node.state,
      stage = node.stage,
      rank = rank,
      eff_prio = node.eff_prio,
      leverage = node.leverage,
      open_blockers = vim.list_slice(node.open_blockers, 1),
    }
    if node.inversion then
      r.inversion = json.object({
        from = node.inversion.from,
        to = node.inversion.to,
        because = node.inversion.because,
      })
    end
    if node.in_cycle then
      r.in_cycle = true
    end
    if #node.same_file > 0 then
      r.same_file = vim.list_slice(node.same_file, 1)
    end
    entry.readiness = json.object(r)
    entry.group = plan.group_key(node)
  end
  return entry
end

---@param t Tasks.Task
---@return table
local function brief(t)
  return { id = t.id, title = t.title, status = t.status, prio = t.prio, effort = t.effort }
end

---@param statuses string[]
---@return table
local function counts_of(statuses)
  local by = json.object({})
  for _, s in ipairs(statuses) do
    by[s] = (by[s] or 0) + 1
  end
  return by
end

-- ── one pass over the vault ──────────────────────────────────────────────────

---@class Tasks.ContractView
---@field root string
---@field open Tasks.Task[]                 # Open tasks, as the plan sees them.
---@field unlisted { id: string, status: string, code: string }[]
---@field plan Tasks.Plan
---@field files Tasks.PlanFile[]
---@field projects Tasks.PlanFile[]         # The open project files.
---@field sync_copies? Tasks.SyncCopy[]     # The conflict copies the listings came across (`sync_guard.collecting`).
---@field rank table<string, integer>       # 1-based position in plan order.
---@field errors string[]                   # Folders that could not be read (relative).
---@field all Tasks.Task[]
---@field shared Tasks.PlanShared           # What `plan_scope` read: the readiness filters ask it again.
---@field file_etags? table<string, string|false> # The version tags of plan and project files read so far (`file_etag`).
---@field late table<string, Tasks.LateBlocker[]> # The blockers due after a task begins, by task id (`tasks_nvim.late`).
---@field paths? Tasks.PlanFile[] # The open learning paths, only to be read (`view_paths`).
---@field requires_index? Tasks.RequiresIndex|false # What the projects build on (`view_requires_index`); false: none does.
---@field finished_items? Tasks.Task[] # The finished items of the Backlogs (`view_finished`).
---@field includes_index? Tasks.IncludesIndex|false # The projects with what they include (`view_includes_index`); false: none does.

---Scan the vault once and compute the plan once.
---@param opts? { root?: string }
---@return Tasks.ContractView|nil view
---@return string|nil err
function M.view(opts)
  return fsio.read_scope(function()
    return M.build_view(opts)
  end)
end

---@param opts? { root?: string }
---@return Tasks.ContractView|nil view
---@return string|nil err
local function read_view(opts)
  local root, rerr = vault.root(opts)
  if not root then
    return nil, tostring(rerr)
  end
  local all, errors = scan.all({ root = root })
  if not all then
    return nil, tostring(errors)
  end
  local shared, serr =
    plan_scope.shared(root, { all = all, errors = type(errors) == "table" and errors or {} })
  if not shared then
    return nil, tostring(serr)
  end
  local built = plan.build(shared.open, shared.index)
  local rank = {}
  for i, id in ipairs(built.ids) do
    rank[id] = i
  end
  local unlisted = {}
  for _, t in ipairs(all) do
    if t.location == "roadmap" and not model.is_open_status(t.status) then
      local code = "no-status"
      if t.status == "done" then
        code = "done-in-roadmap"
      elseif type(t.status) == "string" then
        code = "unknown-status"
      end
      unlisted[#unlisted + 1] =
        { id = t.id, status = type(t.status) == "string" and t.status or "", code = code }
    end
  end
  table.sort(unlisted, function(a, b)
    return a.id < b.id
  end)
  local rel_errors = {}
  for _, e in ipairs(shared.errors) do
    rel_errors[#rel_errors + 1] = redact(root, tostring(e))
  end
  -- the meeting files: what a task entry derives its `meetings` from, and part of the revision when there are some
  local meeting_files, meeting_errors = meetings.all({ root = root })
  for _, e in ipairs(type(meeting_errors) == "table" and meeting_errors or {}) do
    rel_errors[#rel_errors + 1] = redact(root, tostring(e))
  end
  meeting_files = meeting_files or {}
  return {
    root = root,
    open = shared.open,
    unlisted = unlisted,
    plan = built,
    files = shared.files,
    projects = shared.projects,
    rank = rank,
    errors = rel_errors,
    all = all,
    shared = shared,
    meetings = meeting_files,
    meetings_by_task = meetings.by_task(meeting_files),
    late = require("tasks_nvim.late").of_open(shared.open),
  },
    nil
end

---`M.view` without the read scope.
---@param opts? { root?: string }
---@return Tasks.ContractView|nil view
---@return string|nil err
function M.build_view(opts)
  local copies, view, err = sync_guard.collecting(function()
    return read_view(opts)
  end)
  if view then
    view.sync_copies = copies
  end
  return view, err
end

---The conflict copies of the listings, one entry per copy, by file, with paths relative to the vault; nil for none.
---@param root string
---@param ... Tasks.SyncCopy[]|nil
---@return table[]|nil
local function sync_conflicts(root, ...)
  local function in_vault(path)
    return fsio.clean(path:sub(#root + 2))
  end
  local out, seen = {}, {}
  for i = 1, select("#", ...) do
    for _, c in ipairs((select(i, ...)) or {}) do
      if not seen[c.path] then
        seen[c.path] = true
        out[#out + 1] = json.object({
          file = in_vault(c.path),
          original = in_vault(c.original),
          original_there = c.original_there,
        })
      end
    end
  end
  table.sort(out, function(a, b)
    return a.file < b.file
  end)
  while #out > M.SYNC_CONFLICTS_MAX do
    out[#out] = nil
  end
  return #out > 0 and out or nil
end

---@param view Tasks.ContractView
---@return table
local function plan_head(view)
  local p = view.plan
  local by_state = { ready = 0, decision = 0, waiting = 0, stuck = 0, freed = 0, parked = 0 }
  for _, node in pairs(p.nodes) do
    if by_state[node.state] ~= nil then
      by_state[node.state] = by_state[node.state] + 1
    end
  end
  local sizes = {}
  for i, ids in ipairs(p.stages) do
    sizes[i] = #ids
  end
  local conflicts = {}
  for _, c in ipairs(p.conflicts) do
    conflicts[#conflicts + 1] =
      { stage = c.stage, file = safe_path(view.root, c.file), ids = vim.list_slice(c.ids, 1) }
  end
  local warnings = {}
  for _, w in ipairs(p.warnings) do
    warnings[#warnings + 1] = { code = w.code, id = w.id, msg = redact(view.root, w.msg) }
  end
  return {
    summary = json.object({
      tasks = #view.open,
      ready = by_state.ready,
      decision = by_state.decision,
      waiting = by_state.waiting,
      stuck = by_state.stuck,
      freed = by_state.freed,
      parked = by_state.parked,
    }),
    critical_path = json.object({
      days = round2(p.critical.days),
      path = vim.list_slice(p.critical.path, 1),
      unknown_effort = p.critical.unknown,
    }),
    stage_sizes = sizes,
    cycles = vim.tbl_map(function(c)
      return vim.list_slice(c, 1)
    end, p.cycles),
    conflict_groups = conflicts,
    warnings = warnings,
  }
end

---@param view Tasks.ContractView
---@return table
local function areas_of(view)
  local by_area = {}
  for _, t in ipairs(view.open) do
    by_area[t.area] = by_area[t.area] or {}
    table.insert(by_area[t.area], t.status)
  end
  local out = {}
  for _, a in ipairs(vault.areas(view.root)) do
    local statuses = by_area[a.name] or {}
    out[#out + 1] = { name = a.name, open = #statuses, by_status = counts_of(statuses) }
  end
  return out
end

---The area groups in force (`tasks_nvim.area_groups`) with their members and open counts; nil when there are none,
---so a vault without groups keeps its documents as they were. The groups are part of the content, so a changed
---`area-groups.json` changes the digest (not `rev`).
---@param view Tasks.ContractView
---@return table[]|nil
local function area_groups_of(view)
  local groups = require("tasks_nvim.area_groups").all(view.root)
  local by_area = {}
  for _, t in ipairs(view.open) do
    by_area[t.area] = by_area[t.area] or {}
    table.insert(by_area[t.area], t.status)
  end
  local out = {}
  for _, g in ipairs(groups) do
    if not g.shadowed then
      local statuses = {}
      for _, name in ipairs(g.members) do
        vim.list_extend(statuses, by_area[name] or {})
      end
      out[#out + 1] = json.object({
        name = g.name,
        members = g.members,
        open = #statuses,
        by_status = counts_of(statuses),
        desc = g.desc,
      })
    end
  end
  return #out > 0 and out or nil
end

---The release a plan or project is due for (capability `release`): `{ repo, want }` each, only when the file names some.
---@param f Tasks.PlanFile
---@return table[]|nil
local function release_of(f)
  if not f.release or #f.release == 0 then
    return nil
  end
  local out = {}
  for _, e in ipairs(f.release) do
    out[#out + 1] = json.object({ repo = e.repo, want = e.want })
  end
  return out
end

---What a plan or project entry adds when the file has it, so a document without it reads as before: `links` (the
---web addresses; a hand-written entry that is none is the file's `bad-link` problem and is not handed on), `icon` and
---`cover` (capability `icon`), `folder`
---and `assets` (the files in its folder, relative to it, at most 100; `assets_truncated` beyond).
---@param entry table
---@param f Tasks.PlanFile
---@return table entry
local function with_links_and_assets(entry, f)
  local ok = vim.tbl_filter(model.is_web_link, f.links or {})
  entry.links = #ok > 0 and ok or nil
  entry.icon = M.icon_entry(f.icon)
  entry.cover = f.cover
  if f.folder then
    entry.folder = true
    local assets, truncated = require("tasks_nvim.plans").assets(f, M.LIMITS.list_items)
    entry.assets = assets
    entry.assets_truncated = truncated or nil
  end
  return entry
end

---The entry of an `icon:` (`model.icon_of`): `{ kind, value }`, `kind` `emoji`, `asset` (a file below `assets/` of the
---item's folder) or `word` (one of `hello.enums.icon_word`); nil when the item has none.
---@param icon Tasks.Icon|nil
---@return table|nil
function M.icon_entry(icon)
  if not icon then
    return nil
  end
  return json.object({ kind = icon.kind, value = icon.value })
end

---What a path or project builds on, as the documents carry it (capability `requires`): `requires`
---(`{ id, gate, kind, met }` in the file's order: `kind` `path`, `project`, `unknown`, `foreign` (an id of another
---vault) or `bad` (a broken entry, as written), `met` the requirement is finished), `requires_gate` (the file's gate) and `waiting_on` (`{ id, via? }`: the open HARD requirements, its own
---and, for a path, its project's with `via` the project; empty: it may be finished). A file that names nothing and
---inherits nothing gets no field, so such an entry reads as before.
---@param st? Tasks.RequiresState
---@return table
local function requires_fields(st)
  if not st then
    return {}
  end
  return {
    requires = #st.requirements > 0 and json.array(vim.tbl_map(function(r)
      return json.object({ id = r.id, gate = r.gate, kind = r.kind, met = r.met })
    end, st.requirements)) or nil,
    requires_gate = #st.requirements > 0 and st.gate or nil,
    waiting_on = json.array(vim.tbl_map(function(w)
      return json.object({ id = w.id, via = w.via })
    end, st.waiting)),
  }
end

---The lines a `rev` takes for what files build on: `requires:<id>` and what it waits for, so that a requirement
---finished elsewhere gives a new revision. Only files with `requires`.
---@param files Tasks.PlanFile[]
---@param idx? Tasks.RequiresIndex
---@return string[]
local function requires_rev_lines(files, idx)
  local out = {}
  if not idx then
    return out
  end
  local req = require("tasks_nvim.requires")
  for _, f in ipairs(files) do
    local st = req.state(f, idx)
    if st then
      local states = vim.tbl_map(function(r)
        return r.id .. "=" .. r.kind .. (r.met and "+" or "-")
      end, st.requirements)
      for _, w in ipairs(st.waiting) do
        states[#states + 1] = "wait:" .. w.id .. "@" .. (w.via or "")
      end
      out[#out + 1] = "requires:" .. f.id .. "\t" .. table.concat(states, ",")
    end
  end
  return out
end

---The open learning paths of the vault, read once per view and only to be read: their trees are shared between the
---views of a long-running engine (`plans.parse`, `ctx.shared`).
---@param view Tasks.ContractView
---@return Tasks.PlanFile[]
local function view_paths(view)
  if view.paths == nil then
    view.paths = require("tasks_nvim.paths").all({ root = view.root, shared = true }) or {}
  end
  return view.paths
end

---The index of paths and projects (`requires.index`) a view needs, read once per view, and only when one of its
---project files names what it builds on (nil otherwise).
---@param view Tasks.ContractView
---@return Tasks.RequiresIndex|nil
local function view_requires_index(view)
  if view.requires_index == nil then
    if require("tasks_nvim.requires").any(view.projects or {}) then
      view.requires_index = require("tasks_nvim.requires").index({
        root = view.root,
        projects = view.projects,
        paths = view_paths(view),
      })
    else
      view.requires_index = false
    end
  end
  return view.requires_index or nil
end

---The open learning paths that name a project (`project:`), read once per view; empty without any, so a vault with no
---such path reads no path file for the snapshot (capability `project_paths`).
---@param view Tasks.ContractView
---@return Tasks.PlanFile[]
local function view_project_paths(view)
  if view.project_paths == nil then
    view.project_paths = {}
    if #(view.projects or {}) > 0 then
      for _, f in ipairs(view_paths(view)) do
        if f.project then
          view.project_paths[#view.project_paths + 1] = f
        end
      end
    end
  end
  return view.project_paths
end

---The finished items of the Backlogs, read once per view.
---@param view Tasks.ContractView
---@return Tasks.Task[]
local function view_finished(view)
  if view.finished_items == nil then
    view.finished_items = require("tasks_nvim.projects").finished_items({ root = view.root })
  end
  return view.finished_items
end

---Every project with what it includes (`includes.index`), read once per view, and only when an open project includes
---others (nil otherwise).
---@param view Tasks.ContractView
---@return Tasks.IncludesIndex|nil
local function view_includes_index(view)
  if view.includes_index == nil then
    local includes = require("tasks_nvim.includes")
    view.includes_index = includes.any(view.projects or {})
        and includes.index({
          root = view.root,
          projects = view.projects,
          finished = view_finished(view),
        })
      or false
  end
  return view.includes_index or nil
end

---The status of a project another one includes: `done` for a finished one, else what its file says; nil when no
---project has that id or its file has none.
---@param it? Tasks.IncludesItem
---@return string|nil
local function included_status(it)
  if not it then
    return nil
  end
  return it.done and "done" or (it.file and it.file.status) or nil
end

---How a project is nested, as the documents carry it (capability `project_includes`): `includes` (`{ id, kind, title,
---status, paths_total, paths_done, paths_percent }` in the file's order: `kind` `project` or `unknown` (no project of
---that id: only the id), the figures those of the learning paths of it and everything below it, only when there are
---some), `with_included` (the same figures of the project and everything below it, each path once) and `included_by`
---(the ids of the projects whose own `includes` names it). A project that neither includes nor is included gets no
---field, so such an entry reads as before.
---@param view Tasks.ContractView
---@param f Tasks.PlanFile
---@return table
local function includes_fields(view, f)
  local idx = view_includes_index(view)
  if not idx then
    return {}
  end
  local includes = require("tasks_nvim.includes")
  ---@param id string
  ---@return table
  local function figures(id)
    local sum = includes.sum_of(idx, id, view_project_paths(view), view_finished(view))
    if sum.total == 0 then
      return {}
    end
    return { paths_total = sum.total, paths_done = sum.done, paths_percent = sum.percent }
  end
  local out = {}
  local parents = includes.parents(idx, f.id)
  out.included_by = #parents > 0 and json.array(parents) or nil
  if f.includes and #f.includes > 0 then
    out.includes = json.array(vim.tbl_map(function(id)
      local it = idx[id]
      local entry = it and figures(id) or {}
      entry.id = id
      entry.kind = it and "project" or "unknown"
      entry.title = it and it.title or nil
      entry.status = included_status(it)
      return json.object(entry)
    end, f.includes))
    local all = figures(f.id)
    out.with_included = next(all) and json.object(all) or nil
  end
  return out
end

---The lines a `rev` takes for what the projects include: `includes:<id>` and the state of each, so that an included
---project that is no open file (finished, or missing) gives a new revision too.
---@param view Tasks.ContractView
---@return string[]
local function includes_rev_lines(view)
  local out = {}
  local idx = view_includes_index(view)
  for _, f in ipairs(idx and view.projects or {}) do
    if f.includes and #f.includes > 0 then
      local states = vim.tbl_map(function(id)
        return id .. "=" .. (idx[id] and (included_status(idx[id]) or "-") or "unknown")
      end, f.includes)
      out[#out + 1] = "includes:" .. f.id .. "\t" .. table.concat(states, ",")
    end
  end
  return out
end

---`snapshot.projects`: the project files with what each adds up to (`projects.rollup`) and its plans. The finished
---items of the Backlogs are read once, and only when there is a project at all.
---@param view Tasks.ContractView
---@return table[]
local function project_entries(view)
  local out = {}
  local idx = view_requires_index(view)
  for _, f in ipairs(view.projects or {}) do
    local r = require("tasks_nvim.projects").rollup(f, {
      plans = view.files,
      open = view.open,
      finished = view_finished(view),
      paths = view_project_paths(view),
    })
    -- its learning paths (capability `project_paths`): only for a project that has some, so the others read as before
    local path_rollup = r.paths_total
        and r.paths_total > 0
        and {
          paths_total = r.paths_total,
          paths_done = r.paths_done,
          paths_percent = r.paths_percent,
        }
      or {}
    local entry = {
      id = f.id,
      title = f.title,
      status = f.status,
      areas = vim.list_slice(f.areas, 1),
      target = f.target,
      -- capability `project_kind`: only a project of learning paths says so, the others read as before
      project_kind = f.project_kind,
      phase_order = vim.list_slice(f.phase_order, 1),
      gate = f.gate,
      release = release_of(f),
      etag = file_etag(view, f.path),
      valid = f.valid,
      plans = r.plan_ids,
      rollup = json.object({
        plans_total = r.plans_total,
        plans_done = r.plans_done,
        plans_parked = r.plans_parked,
        tasks_open = r.tasks_open,
        tasks_done = r.tasks_done,
        own_open = r.own_open,
        days_open = r.days_open,
        paths_total = path_rollup.paths_total,
        paths_done = path_rollup.paths_done,
        paths_percent = path_rollup.paths_percent,
      }),
    }
    -- capability `requires`: what the project builds on, and its stage for a map of paths and projects
    local req = require("tasks_nvim.requires")
    local rst = idx and req.state(f, idx) or nil
    for k, v in pairs(requires_fields(rst)) do
      entry[k] = v
    end
    entry.stage = req.project_stage(f, rst, r)
    -- capability `project_includes`: the projects it is the overview of, and the overviews it is part of
    for k, v in pairs(includes_fields(view, f)) do
      entry[k] = v
    end
    out[#out + 1] = with_links_and_assets(entry, f)
  end
  return out
end

---`plans[].touched_by` (capability `touches`): per plan the open plans and open tasks whose `touches` name it, and
---`open`, the open tasks that play into it, each once: the ones that name it and the open members of the plans that
---name it. Derived, never written; only for a plan somebody names.
---@param view Tasks.ContractView
---@return table<string, table>
local function touched_by_of(view)
  local out = {}
  for id, e in pairs(require("tasks_nvim.touches").touched_by(view.files, view.open)) do
    out[id] = json.object(e)
  end
  return out
end

---The learning paths a revision of the snapshot covers: those of a project and those of a plan, each once.
---@param view Tasks.ContractView
---@return Tasks.PlanFile[]
local function view_named_paths(view)
  local out = vim.list_slice(view_project_paths(view), 1)
  if #view.files > 0 then
    for _, f in ipairs(view_paths(view)) do
      if f.plan and not (f.project and #(view.projects or {}) > 0) then
        out[#out + 1] = f
      end
    end
  end
  return out
end

---`plans[].learning_paths` (capability `path_plan`): what the learning paths of a plan amount to, apart from its tasks;
---only for a plan some path names, open or finished.
---@param view Tasks.ContractView
---@return table<string, table>
local function learning_paths_of(view)
  local out = {}
  if #view.files == 0 then
    return out
  end
  local ctx = { paths = view_paths(view), finished = view_finished(view), open = view.open }
  for _, f in ipairs(view.files) do
    local r = require("tasks_nvim.path_plan").rollup(f, ctx)
    out[f.id] = r and json.object(r) or nil
  end
  return out
end

---`rev`: what the vault looked like, from every task and plan file by id and version tag.
---@param view Tasks.ContractView
---@param entries table[]
---@param conflicts? table[]  # the conflict copies the document names
---@return string
local function rev_of(view, entries, conflicts)
  local lines = {}
  for _, e in ipairs(entries) do
    lines[#lines + 1] = e.id .. "\t" .. (e.etag or "")
    -- not from the vault: a run of testing.nvim that adds a machine is a new revision too
    if e.checked_on then
      lines[#lines + 1] = "checked:" .. e.id .. "\t" .. table.concat(e.checked_on, ",")
    end
  end
  for _, f in ipairs(view.files) do
    lines[#lines + 1] = "plan:" .. f.id .. "\t" .. (file_etag(view, f.path) or "")
  end
  -- the project files only when there are some: a vault without projects keeps its revision
  for _, f in ipairs(view.projects or {}) do
    lines[#lines + 1] = "project:" .. f.id .. "\t" .. (file_etag(view, f.path) or "")
  end
  -- the learning paths of the projects and plans (capabilities `project_paths`, `path_plan`): a changed one changes the
  -- figures of its project or plan
  for _, f in ipairs(view_named_paths(view)) do
    lines[#lines + 1] = "path:" .. f.id .. "\t" .. (file_etag(view, f.path) or "")
  end
  -- what the projects build on (capability `requires`): only when one names something
  vim.list_extend(lines, requires_rev_lines(view.projects or {}, view_requires_index(view)))
  -- what the projects include (capability `project_includes`): only when one names something
  vim.list_extend(lines, includes_rev_lines(view))
  -- the meeting files only when there are some: a vault without meetings keeps its revision
  for _, m in ipairs(view.meetings or {}) do
    lines[#lines + 1] = "meeting:" .. m.id .. "\t" .. (m.etag or "")
  end
  for _, u in ipairs(view.unlisted) do
    lines[#lines + 1] = "unlisted:" .. u.id .. "\t" .. u.status
  end
  -- a claim changes what a reader may do: a held document must see a new one as a new revision (not the clock: `expired`)
  local claim_map = require("tasks_nvim.claims").list(view.root)
  local claim_ids = vim.tbl_keys(claim_map)
  table.sort(claim_ids)
  for _, id in ipairs(claim_ids) do
    local c = claim_map[id]
    lines[#lines + 1] = ("claim:%s\t%s|%s|%s"):format(id, c.by, c.since, c.until_)
    -- the fields of where and from which chat: a claim that changes only them is a new revision too
    local at = require("tasks_nvim.claims").summary(c)
    if at then
      lines[#lines] = lines[#lines] .. "|" .. at
    end
  end
  -- only when there are some: a vault without conflict copies keeps its revision
  for _, c in ipairs(conflicts or {}) do
    lines[#lines + 1] = "conflict:" .. c.file
  end
  return builder.rev_of(lines)
end

---`views_rev`: what the saved views looked like, from every file of a view by id and version tag (a folder that leads out
---of the vault is one line, not read). The `rev` of `tasks.views`, and in the snapshot: a view changed outside (a pull)
---changes the snapshot's digest without a new `rev`, so that a reader learns of it and asks no other document again.
---@param root string
---@return string
local function views_rev(root)
  local lines = {}
  for _, f in ipairs(require("tasks_nvim.views").files(root)) do
    lines[#lines + 1] = f.id .. "\t" .. (f.path and etag_of(f.path) or "")
  end
  return builder.rev_of(lines)
end

M.redact = redact
M.requires_rev_lines = requires_rev_lines
M.seal = seal
M.relative = relative

-- ── documents ────────────────────────────────────────────────────────────────

---The handshake: what this engine is and can do, and the day it counts as today (the local day of its machine: a
---caller without a time zone of its own, the hub, asks it here when a `remind:` day has come). Reads no task.
---@param opts? { root?: string, today?: string, time?: string }
---@return table doc
function M.hello(opts)
  -- `hello` answers for a vault whose marker file is refused too: it names the problem (`marker.problem`) instead of
  -- leaving the reader with "no engine"
  local root = vault.root(vim.tbl_extend("force", opts or {}, { unchecked = true }))
  local doc = M.head("tasks.hello", root)
  if root then
    local status = require("tasks_nvim.vault_marker").status(root)
    -- the intents tasks takes (`wkd-intent/1`, appkit/schemas/wkd-intent/1): a sender offers only what is named here
    doc.intents = json.object(require("tasks_nvim.intent").handshake())
    doc.marker = json.object({
      present = status.present,
      layout_version = status.layout_version,
      problem = status.problem and clip(redact(root, status.problem), 300) or nil,
    })
  end
  doc.schemas = { M.SCHEMA }
  local today = opts and opts.today or model.today()
  doc.today = model.is_date(today) and today or nil
  -- the local time of day beside it (`HH:MM`): a caller sends a reminder of the day from an hour of the person's choice
  local time = opts and opts.time or os.date("%H:%M")
  doc.time = type(time) == "string" and time:match("^[0-2]%d:[0-5]%d$") and time or nil
  doc.capabilities = vim.list_slice(M.CAPABILITIES, 1)
  doc.limits = json.object(vim.deepcopy(M.LIMITS))
  local efforts = vim.list_slice(model.EFFORTS, 1)
  efforts[#efforts + 1] = "<n>d"
  doc.enums = json.object({
    status = vim.list_slice(model.OPEN_STATUSES, 1),
    kind = vim.list_slice(model.KINDS, 1),
    prio = vim.list_slice(model.PRIOS, 1),
    value = vim.list_slice(model.VALUES, 1),
    effort = efforts,
    actor = vim.list_slice(model.ACTORS, 1),
    category = vim.list_slice(model.CATEGORIES, 1),
    scope = vim.list_slice(model.SCOPES, 1),
    severity = vim.list_slice(model.SEVERITIES, 1),
    meeting_status = vim.list_slice(meetings.STATUSES, 1),
    meeting_icon = vim.list_slice(meetings.ICONS, 1),
    icon_word = vim.list_slice(model.ICON_WORDS, 1),
    online_service = vim.list_slice(meetings.SERVICES, 1),
    -- not a word list: the fixed acceptance lines by kind, category and scope (`model.scaffold` joins them)
    scaffold = json.object({
      kind = json.object(vim.deepcopy(model.SCAFFOLD.kind)),
      category = json.object(vim.deepcopy(model.SCAFFOLD.category)),
      scope = json.object(vim.deepcopy(model.SCAFFOLD.scope)),
      implied = vim.deepcopy(model.SCAFFOLD_IMPLIED),
    }),
  })
  return doc
end

---The primary document: counts, areas, plan head, plans and every open task with its readiness.
---@param opts? { root?: string, view?: Tasks.ContractView }
---@return table|nil doc
---@return string|nil err
function M.snapshot(opts)
  return fsio.read_scope(function()
    return M.build_snapshot(opts)
  end)
end

---`M.snapshot` without the read scope.
---@param opts? { root?: string, view?: Tasks.ContractView }
---@return table|nil doc
---@return string|nil err
function M.build_snapshot(opts)
  local view, err = opts and opts.view or nil, nil
  if not view then
    view, err = M.view(opts)
  end
  if not view then
    return nil, err
  end
  local entries = {}
  local statuses = {}
  -- plan order: the order a person would work in
  local ordered = vim.list_slice(view.open, 1)
  table.sort(ordered, function(a, b)
    return (view.rank[a.id] or math.huge) < (view.rank[b.id] or math.huge)
  end)
  for _, t in ipairs(ordered) do
    entries[#entries + 1] = task_entry(
      view.root,
      t,
      view.plan.nodes[t.id],
      view.rank[t.id],
      view.meetings_by_task[t.id],
      view.late[t.id]
    )
    statuses[#statuses + 1] = t.status
  end
  local doc = M.head("tasks.snapshot", view.root)
  doc.counts = json.object({
    listed = #entries,
    unlisted = #view.unlisted,
    by_status = counts_of(statuses),
  })
  doc.areas = areas_of(view)
  doc.area_groups = area_groups_of(view)
  doc.unlisted = view.unlisted
  local backlog_copies, reminders, reminder_errors = sync_guard.collecting(function()
    return done_reminders(view.root)
  end)
  doc.reminders = reminders
  doc.sync_conflicts = sync_conflicts(view.root, view.sync_copies, backlog_copies)
  doc.plan = json.object(plan_head(view))
  local touched, learning = touched_by_of(view), learning_paths_of(view)
  doc.plans = vim.tbl_map(function(f)
    return with_links_and_assets({
      id = f.id,
      title = f.title,
      status = f.status,
      areas = vim.list_slice(f.areas, 1),
      target = f.target,
      phase_order = vim.list_slice(f.phase_order, 1),
      gate = f.gate,
      project = f.project,
      phase = f.phase,
      -- the other plans it plays into, and who plays into it (capability `touches`); each only when there is some
      touches = (f.touches and #f.touches > 0) and vim.list_slice(f.touches, 1) or nil,
      touched_by = touched[f.id],
      -- capability `path_plan`: only a plan that learning paths name
      learning_paths = learning[f.id],
      release = release_of(f),
      etag = file_etag(view, f.path),
      valid = f.valid,
    }, f)
  end, view.files)
  doc.projects = project_entries(view)
  doc.tasks = json.memo(entries)
  doc.incomplete = vim.list_extend(vim.list_slice(view.errors, 1), reminder_errors)
  local sums = estimate.rollup(view.open)
  doc.estimate = json.object({
    tasks = sums.n,
    days = round2(sums.days),
    n_with_effort = sums.n_with_effort,
    n_without_effort = sums.n_without_effort,
    value = sums.value,
    n_with_value = sums.n_with_value,
    roi = sums.roi and round2(sums.roi) or nil,
    quick_wins = vim.list_slice(sums.quick_wins, 1),
    unestimated = vim.list_slice(sums.unestimated, 1),
  })
  doc.views_rev = views_rev(view.root)
  return seal(doc, rev_of(view, entries, doc.sync_conflicts)), nil
end

---The open tasks a `list` or `order` request names, in the order it names: the view, the tasks and the sort word.
---@param params table
---@param opts? { root?: string, view?: Tasks.ContractView, filter?: Tasks.Filter, readiness?: "ready"|"waiting", scores?: table<string, number> }
---@return Tasks.ContractView|nil view
---@return Tasks.Task[]|Tasks.ContractError|string|nil matching  # the error when `view` is nil
---@return string|nil sort
local function matching_tasks(params, opts)
  -- `sort` is a word of `model.SORTS`; "default" (and none) is the plan's order.
  local sort = "default"
  if params.sort ~= nil then
    local parsed, serr = model.parse_sort(params.sort)
    if not parsed then
      return nil, { code = "invalid_argument", message = serr, retryable = false }
    end
    sort = parsed
  end
  local view, err = opts and opts.view or nil, nil
  if not view then
    view, err = M.view(opts)
  end
  if not view then
    return nil, err
  end
  -- an area group is a filter name like an area: it stands for its member areas
  local area_set = nil
  if params.area ~= nil then
    local scope = vault.area_scope(view.root, params.area)
    if not scope then
      return nil,
        {
          code = "not_found",
          message = "unknown area: " .. tostring(params.area),
          retryable = false,
        }
    end
    area_set = scope.set
  end
  local want = nil
  if params.status then
    want = {}
    for _, s in ipairs(params.status) do
      want[s] = true
    end
  end
  if params.waits_for ~= nil then
    for _, key in ipairs(params.waits_for) do
      if not (model.is_waits_for(key) or key == model.WAITS_FOR_NONE) then
        return nil,
          {
            code = "invalid_argument",
            message = ("waits_for: '%s' is no key (lower-case words of a-z, 0-9 and -, or %s)"):format(
              tostring(key),
              model.WAITS_FOR_NONE
            ),
            retryable = false,
          }
      end
    end
  end
  if params.project ~= nil then
    for _, id in ipairs(params.project) do
      local area, slug = vault.parse_id(tostring(id))
      if not (area and slug) then
        return nil,
          {
            code = "invalid_argument",
            message = ("project: '%s' is no project id (<area>/<slug>)"):format(tostring(id)),
            retryable = false,
          }
      end
    end
  end
  -- the words of the command line (`effort` `>=XL`, `<=M`, `S,M`; `missing` prio, effort, value), read by its parser
  local extra = nil
  if params.effort ~= nil or params.missing ~= nil then
    local missing = params.missing
    if missing ~= nil and #missing == 0 then
      missing = nil
    end
    local f, ferr = require("tasks_nvim.filter_opts").parse({
      effort = params.effort,
      missing = missing and table.concat(missing, ",") or nil,
    })
    if not f then
      return nil,
        { code = "invalid_argument", message = (ferr:gsub("^%-%-", "")), retryable = false }
    end
    extra = f
  end
  local matching = {}
  local ordered = vim.list_slice(view.open, 1)
  table.sort(ordered, function(a, b)
    return (view.rank[a.id] or math.huge) < (view.rank[b.id] or math.huge)
  end)
  for _, t in ipairs(ordered) do
    if (area_set == nil or area_set[t.area]) and (want == nil or want[t.status]) then
      matching[#matching + 1] = t
    end
  end
  if opts and opts.filter and next(opts.filter) ~= nil then
    matching = (model.filter(matching, opts.filter))
  end
  if extra then
    matching = (model.filter(matching, extra))
  end
  if params.model ~= nil and #params.model > 0 then
    -- the tasks that recommend one of the families, `none` the ones without (an empty list narrows nothing)
    local words = {}
    for _, value in ipairs(params.model) do
      local word = model.model_filter_word(value)
      if not word then
        return nil,
          {
            code = "invalid_argument",
            message = ("model: '%s' is no model word"):format(tostring(value)),
            retryable = false,
          }
      end
      words[#words + 1] = word
    end
    matching = (model.filter(matching, { model = words }))
  end
  if params.waits_for ~= nil and #params.waits_for > 0 then
    -- the parked tasks that wait for one of the keys (`none`: parked without a reason)
    matching = (model.filter(matching, { waits_for = params.waits_for }))
  end
  if params.project ~= nil and #params.project > 0 then
    -- the tasks of the projects: in one of their plans, or their own (an empty list narrows nothing)
    matching = require("tasks_nvim.projects").filter(matching, params.project, view.files)
  end
  if opts and opts.readiness then
    local kept, kerr = plan_scope.filter_readiness(matching, opts.readiness, view.root, view.shared)
    if not kept then
      return nil, kerr
    end
    matching = kept
  end
  if sort ~= "default" then
    -- The same orders as the text form; a tie ends by name (`model.compare`), so a page is the same each time.
    matching = model.sort(matching, sort, { scores = opts and opts.scores })
  end
  return view, matching, sort
end

---A page of tasks in plan order, optionally of one area or status. The command line adds what the dispatcher does not
---offer (`opts.filter`: every filter of `list`; `opts.readiness`: `ready` or `waiting`).
---`area` may be a comma list of areas and groups; `effort` and `missing` are the words of `list --effort`/`--missing`;
---`group_by` `area` adds `groups`, the sums by area of every matching task.
---`model` (a list of families and `none`, capability `task_model`) keeps the tasks that recommend one of them exactly.
---@param params? { area?: string, status?: string[], model?: string[], waits_for?: string[], project?: string[], limit?: integer, offset?: integer, effort?: string, missing?: string[], group_by?: string }
---@param opts? { root?: string, view?: Tasks.ContractView, filter?: Tasks.Filter, readiness?: "ready"|"waiting" }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.list(params, opts)
  params = params or {}
  local limit = params.limit or M.LIMITS.list_items
  local offset = params.offset or 0
  if
    type(limit) ~= "number"
    or limit < 1
    or limit > M.LIMITS.list_items
    or limit ~= math.floor(limit)
  then
    return nil,
      {
        code = "invalid_argument",
        message = ("limit must be 1..%d"):format(M.LIMITS.list_items),
        retryable = false,
      }
  end
  if type(offset) ~= "number" or offset < 0 or offset ~= math.floor(offset) then
    return nil,
      {
        code = "invalid_argument",
        message = "offset must be a whole number of 0 or more",
        retryable = false,
      }
  end
  if params.group_by ~= nil and not require("tasks_nvim.lists").GROUP_BY[params.group_by] then
    return nil,
      {
        code = "invalid_argument",
        message = "group_by must be area, got " .. tostring(params.group_by),
        retryable = false,
      }
  end
  local view, matching = matching_tasks(params, opts)
  if not view then
    return nil, matching
  end
  local items = {}
  for i = offset + 1, math.min(offset + limit, #matching) do
    local t = matching[i]
    items[#items + 1] = task_entry(
      view.root,
      t,
      view.plan.nodes[t.id],
      view.rank[t.id],
      view.meetings_by_task[t.id],
      view.late[t.id]
    )
  end
  local doc = M.head("tasks.list", view.root)
  doc.total = #matching
  doc.offset = offset
  doc.limit = limit
  doc.items = json.memo(items)
  if offset + limit < #matching then
    doc.next_offset = offset + limit
  end
  if params.group_by == "area" then
    -- the sums of every matching task by area, not only of this page (capability `list_query`)
    local groups = {}
    for i, g in ipairs((require("tasks_nvim.estimate").by_area(matching))) do
      groups[i] = json.object({
        area = g.area,
        count = g.count,
        days = g.days,
        with_effort = g.with_effort,
      })
    end
    doc.groups = groups
  end
  doc.incomplete = view.errors
  return seal(doc, rev_of(view, items)), nil
end

---The ids of the open tasks in the order of `sort` (one of `model.SORTS`; none or "default" is the plan's order), all in
---one document: a reader that lays tasks it already holds along an order does not page through `list` for it.
---@param params? { area?: string, status?: string[], waits_for?: string[], project?: string[], sort?: string }
---@param opts? { root?: string, view?: Tasks.ContractView, scores?: table<string, number> }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.order(params, opts)
  params = params or {}
  local view, matching, sort = matching_tasks(params, opts)
  if not view then
    return nil, matching
  end
  local ids = {}
  for i, t in ipairs(matching) do
    ids[i] = t.id
  end
  local doc = M.head("tasks.order", view.root)
  doc.sort = sort
  doc.total = #ids
  doc.ids = json.memo(ids)
  doc.incomplete = view.errors
  return seal(doc, nil), nil
end

---`tasks.claims_refresh`: ask `origin` for the claims of other machines (`tasks_nvim.claim_refs`), for a reader that stays
---open. Only fetches, never pushes, and at most once in `claim_refs.MAX_AGE` seconds for all processes of the clone. An
---`origin` that does not answer is no error: the document says how old what is known is. Capability `claims_refresh`.
---@param opts? Tasks.Opts
---@return table|nil doc
---@return string|table|nil err
function M.claims_refresh(opts)
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  local refs = require("tasks_nvim.claim_refs")
  local claims = require("tasks_nvim.claims")
  local doc = M.head("tasks.claims_refresh", root)
  local on, why = refs.enabled(root)
  doc.shared = on
  if not on then
    doc.problem = why
    return seal(doc, nil), nil
  end
  local now = claims.parse_time(M.clock()) --[[@as integer]]
  -- why it failed is git's words (an address, a path of this machine): not for a document
  refs.refresh(root, { max_age = refs.MAX_AGE, wait_ms = refs.READ_MS, now = now })
  refs.take_problem()
  local known = refs.known(root)
  doc.reached = known.reached
  doc.claims_rev = known.rev
  if known.answered then
    -- the clock may have moved on while git was asked
    local at = claims.parse_time(M.clock()) or now
    doc.as_of = claims.add_seconds("1970-01-01T00:00:00Z", known.answered)
    doc.age = math.max(0, at - known.answered)
  end
  return seal(doc, nil), nil
end

---`tasks.work_order`: the open tasks of an area in the order to work through them (`tasks_nvim.impl_order`), and apart
---what cannot be started, with the reason as a code. Computed on each call and stored nowhere; a place set by hand is
---the `order` of a task (`reorder`). Capability `work_order`.
---@param params { area: string, variant?: string, first_plan?: string, actor?: string }
---@param opts? { root?: string, today?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.work_order(params, opts)
  local impl = require("tasks_nvim.impl_order")
  local bad = impl.check(params)
  if bad then
    return nil, { code = "invalid_argument", message = bad, retryable = false }
  end
  return fsio.read_scope(function()
    local root, rerr = vault.root(opts)
    if not root then
      return nil, rerr
    end
    if not vault.area_scope(root, params.area) then
      return nil,
        {
          code = "not_found",
          message = "unknown area: " .. tostring(params.area),
          retryable = false,
        }
    end
    local scope, serr = plan_scope.load({ root = root, area = params.area })
    if not scope then
      return nil, redact(root, tostring(serr))
    end
    local order, oerr = impl.of_scope(scope, root, {
      variant = params.variant,
      first_plan = params.first_plan,
      actor = params.actor,
      today = opts and opts.today,
    })
    if not order then
      return nil, { code = "not_found", message = tostring(oerr), retryable = false }
    end
    local doc = M.head("tasks.work_order", root)
    doc.area = params.area
    doc.variant = params.variant or "default"
    doc.first_plan = params.first_plan
    doc.actor = params.actor
    doc.entries = vim.tbl_map(function(e)
      return json.object({
        id = e.id,
        why = clip(e.why, M.LIMITS.summary),
        actor = e.actor,
        claimed_by = e.claimed_by,
        prio = e.prio,
        prio_behind = e.prio_behind,
        placed = e.placed,
        effort = e.effort,
        value = e.value,
        due = e.due,
        in_work = e.in_work,
      })
    end, order.entries)
    doc.held = vim.tbl_map(function(e)
      return json.object({
        id = e.id,
        code = e.code,
        why = clip(e.why, M.LIMITS.summary),
        waits_for = e.waits_for,
        start = e.start,
      })
    end, order.held)
    doc.incomplete = vim.tbl_map(function(e)
      return redact(root, tostring(e))
    end, scope.errors)
    return seal(doc, nil), nil
  end)
end

---The options of a list that the document carries: the fields of `lists.FIELD_ORDER` but the description and the
---name, as they are written (strings, `true` for a switch).
---@param def table
---@return table
local function list_options(def)
  local lists = require("tasks_nvim.lists")
  local out = {}
  for _, key in ipairs(lists.FIELD_ORDER) do
    if key ~= "desc" and def[key] ~= nil then
      out[key] = def[key]
    end
  end
  return json.object(out)
end

---The named lists of the engine, read only: the built-in ones, the ones saved with the editor and the ones of the
---configuration (the later source wins by name). A list is a filter and an order under a name; running one is the
---reader's job. What the engine had to leave out (a definition it rejects, a list another source shadows, a state file
---it cannot read) comes back as `notes`, in its words and without a path of this machine.
---@param opts? { root?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.lists(opts)
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  local lists = require("tasks_nvim.lists")
  local entries, raw_notes = lists.all()
  local _, status = lists.load()
  local items = {}
  for _, e in ipairs(entries) do
    local item = {
      name = e.name,
      source = e.source,
      summary = clip(lists.summary(e.def), M.LIMITS.title),
      options = list_options(e.def),
    }
    if e.def.desc then
      item.desc = clip(e.def.desc, M.LIMITS.summary)
    end
    items[#items + 1] = json.object(item)
  end
  local notes = {}
  for _, n in ipairs(raw_notes) do
    if n:find("^saved lists not used:") then
      -- (the engine's sentence names the state file of the editor: only the fact is told)
      n = "saved lists not used: the state file is " .. tostring(status)
    end
    notes[#notes + 1] = clip(redact(root, n), 600)
  end
  local doc = M.head("tasks.lists", root)
  doc.lists = json.memo(items)
  doc.notes = notes
  return seal(doc, nil), nil
end

---The kinds of a job whose answer `agent_answer` takes apart, and the marker of its block.
local ANSWER_KINDS = { ["review-done"] = "review", ["prepare-decision"] = "decision" }

---The answer of an agent's job (ai-desktop, `GET /jobs/<id>` `output`) taken apart for the task `id` (capability
---`agent_answer`): the last block of its kind, checked by the rules `:Tasks agent` uses (`tasks_nvim.review`), as the
---sections a caller writes with `set_section` after a yes. A review gives its section (`## Prüfung`) and the follow-up
---task it proposes; a prepared decision its proposal and, only when the task has no questions of its own, its open
---questions (`questions_added`). Nothing is written. An answer without a block of its kind, or one that breaks a rule,
---is `invalid_argument` with the reason. The output is untrusted text.
---@param params { kind: string, output: string, id: string }
---@param opts? { root?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.agent_answer(params, opts)
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  local function refused(message)
    return nil, { code = "invalid_argument", message = message, retryable = false }
  end
  local which = ANSWER_KINDS[params.kind]
  if not which then
    return refused("kind is review-done or prepare-decision")
  end
  local area, slug, perr = vault.parse_id(tostring(params.id))
  if not area or not slug then
    return refused(perr or "expected <area>/<slug>")
  end
  local review = require("tasks_nvim.review")
  local block = review.block(params.output, which)
  if not block then
    return refused(("the answer has no %s block"):format(which))
  end
  local doc = M.head("tasks.agent_answer", root)
  doc.answer_kind = params.kind
  local function section(text)
    local heading = text:match("^[^\n]*")
    return json.object({ heading = heading, text = vim.trim(text:sub(#heading + 1)) })
  end
  if which == "review" then
    local good, why = review.check(block)
    if not good then
      return refused(why or "the review breaks a rule")
    end
    doc.sections = { section(vim.trim(block)) }
    local follow = review.follow_up(block)
    if follow then
      doc.follow_up = json.object({
        title = clip(follow.title, M.LIMITS.title),
        summary = follow.summary and clip(follow.summary, M.LIMITS.summary) or nil,
      })
    end
  else
    local parts, why = review.check_decision(block)
    if not parts then
      return refused(why or "the proposal breaks a rule")
    end
    local task = scan.find(params.id, { root = root })
    if not task or task.status ~= "decision" then
      return nil,
        {
          code = "not_found",
          message = "no open task that waits for a decision: " .. tostring(params.id),
          retryable = false,
        }
    end
    local blocks, added = review.decision_blocks(fsio.read(task.path) or "", parts)
    doc.sections = vim.tbl_map(section, blocks)
    doc.questions_added = added
  end
  return seal(doc, nil), nil
end

---One task with its body and steps. With `opts.finished` (capability `task_finished`) the finished task of that id in
---its area's `Backlog/` (the first of `scan.find_done`, with `commits` and `done_in`), marked `finished = true`; it has
---no readiness and no rounds.
---@param id string
---@param opts? { root?: string, view?: Tasks.ContractView, finished?: boolean }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.task(id, opts)
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  local area, slug, perr = vault.parse_id(tostring(id))
  if not area or not slug then
    return nil,
      { code = "invalid_argument", message = perr or "expected <area>/<slug>", retryable = false }
  end
  local view, verr = opts and opts.view or nil, nil
  if not view then
    view, verr = M.view(opts)
  end
  if not view then
    return nil, verr
  end
  local finished = opts ~= nil and opts.finished == true
  local found
  if finished then
    found = scan.find_done(id, { root = view.root })
  else
    for _, t in ipairs(view.all) do
      if t.id == id and t.location == "roadmap" then
        found = t
        break
      end
    end
  end
  if not found then
    return nil,
      {
        code = "not_found",
        message = (finished and "no such finished task: " or "no such task: ") .. tostring(id),
        retryable = false,
      }
  end
  local text = not fsio.is_link(found.path) and fsio.read(found.path) or nil
  local body = ""
  if text then
    local parsed = require("lib.nvim.markdown.frontmatter").parse(text)
    body = parsed and parsed.body or text
  end
  local truncated = #body > M.LIMITS.body_bytes
  if truncated then
    body = cut_text(body, M.LIMITS.body_bytes)
  end
  local doc = M.head("tasks.task", view.root)
  if finished then
    doc.task = task_entry(view.root, found, nil, nil, view.meetings_by_task[found.id])
    -- the day `done` gave the file (its name below `Backlog/`), as the entries of `finished` carry it
    doc.task.done = model.done_date(found.path)
    doc.finished = true
  else
    doc.task = task_entry(
      view.root,
      found,
      view.plan.nodes[found.id],
      view.rank[found.id],
      view.meetings_by_task[found.id],
      view.late[found.id]
    )
  end
  doc.body = body
  doc.body_truncated = truncated
  -- a task in its folder form: the other files of its folder (capability `task_assets`), as for a plan or project
  if found.folder and not fsio.is_link(found.path) then
    local assets, assets_truncated = require("tasks_nvim.plans").assets(found, M.LIMITS.list_items)
    doc.assets = assets
    doc.assets_truncated = assets_truncated or nil
  end
  doc.steps = vim.tbl_map(function(s)
    return { n = s.n, text = s.text, ticked = s.done == true, dropped = s.dropped == true }
  end, found.plan_steps and found.plan_steps.items or {})
  doc.questions = vim.tbl_map(function(q)
    return json.object({
      n = q.n,
      key = q.key,
      title = q.title,
      text = clip(q.text, M.LIMITS.summary),
      answered = q.answered,
      options = vim.tbl_map(function(o)
        return json.object({
          n = o.n,
          text = o.text,
          recommended = o.recommended,
          chosen = o.chosen,
        })
      end, q.options),
    })
  end, found.questions and found.questions.items or {})
  -- a routine: its finished rounds (capability `rounds`); they lie in the Backlog, outside the revision
  local rounds, rounds_truncated = nil, nil
  if not finished then
    rounds, rounds_truncated = done_flow.rounds(found, { root = view.root })
  end
  if rounds then
    doc.rounds = vim.tbl_map(function(r)
      local t = r.task
      return json.object({
        id = t.id,
        done = r.done,
        due = model.is_date(t.due) and t.due or nil,
        status = model.is_status(t.status) and t.status or nil,
        done_in = t.done_in,
        commits = (t.commits and #t.commits > 0) and vim.list_slice(t.commits, 1) or nil,
      })
    end, rounds)
    doc.rounds_truncated = rounds_truncated or nil
  end
  return seal(doc, rev_of(view, { doc.task })), nil
end

---The most tasks one page of `bodies` names or holds (a page ends earlier at `BODIES_PAGE_BYTES`).
M.BODIES_MAX_ITEMS = 1000

---The most body bytes one page of `bodies` carries (a document stays far below `MAX_DOC_BYTES`, also once escaped).
M.BODIES_PAGE_BYTES = 2 * 1024 * 1024

---The text of many tasks, for a reader that searches it: `{ id, etag, body, body_truncated }` for the open tasks in plan
---order, a page at a time (`offset`, `limit`; the page ends early when it holds `BODIES_PAGE_BYTES`, `next_offset` says
---where to go on), or for the tasks named in `ids` (an id that is not there is left out). The `rev` is that of the
---snapshot of the same vault, so that a reader can tell the two documents come from one state. A body is cut to
---`LIMITS.body_bytes` and says so, as in `tasks.task`; it is untrusted text.
---@param params? { ids?: string[], offset?: integer, limit?: integer }
---@param opts? { root?: string, view?: Tasks.ContractView }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.bodies(params, opts)
  params = params or {}
  local limit = params.limit or M.BODIES_MAX_ITEMS
  local offset = params.offset or 0
  if
    type(limit) ~= "number"
    or limit < 1
    or limit > M.BODIES_MAX_ITEMS
    or limit ~= math.floor(limit)
  then
    return nil,
      {
        code = "invalid_argument",
        message = ("limit must be 1..%d"):format(M.BODIES_MAX_ITEMS),
        retryable = false,
      }
  end
  if type(offset) ~= "number" or offset < 0 or offset ~= math.floor(offset) then
    return nil,
      {
        code = "invalid_argument",
        message = "offset must be a whole number of 0 or more",
        retryable = false,
      }
  end
  if params.ids ~= nil and #params.ids > M.BODIES_MAX_ITEMS then
    return nil,
      {
        code = "invalid_argument",
        message = ("ids holds at most %d ids"):format(M.BODIES_MAX_ITEMS),
        retryable = false,
      }
  end
  local view, err = opts and opts.view or nil, nil
  if not view then
    view, err = M.view(opts)
  end
  if not view then
    return nil, err
  end

  local ordered = vim.list_slice(view.open, 1)
  table.sort(ordered, function(a, b)
    return (view.rank[a.id] or math.huge) < (view.rank[b.id] or math.huge)
  end)
  local chosen = ordered
  if params.ids ~= nil then
    local want = {}
    for _, id in ipairs(params.ids) do
      want[id] = true
    end
    chosen = {}
    for _, t in ipairs(ordered) do
      if want[t.id] then
        chosen[#chosen + 1] = t
      end
    end
  end

  local items, bytes, last = {}, 0, offset
  for i = offset + 1, math.min(offset + limit, #chosen) do
    local t = chosen[i]
    local text = not fsio.is_link(t.path) and fsio.read(t.path) or nil
    local body = ""
    if text then
      local parsed = require("lib.nvim.markdown.frontmatter").parse(text)
      body = parsed and parsed.body or text
    end
    local truncated = #body > M.LIMITS.body_bytes
    if truncated then
      body = cut_text(body, M.LIMITS.body_bytes)
    end
    if #items > 0 and bytes + #body > M.BODIES_PAGE_BYTES then
      break
    end
    bytes = bytes + #body
    last = i
    -- A file that cannot be read has no version tag, and a text of nothing: it
    -- is not an item (the contract wants a tag), and the page goes on.
    local etag = t.etag or etag_of(t.path)
    if etag then
      items[#items + 1] = json.object({
        id = t.id,
        etag = etag,
        body = body,
        body_truncated = truncated,
      })
    end
  end

  local entries = {}
  for _, t in ipairs(view.open) do
    entries[#entries + 1] = { id = t.id, etag = t.etag or etag_of(t.path) }
  end
  local doc = M.head("tasks.bodies", view.root)
  doc.total = #chosen
  doc.offset = offset
  doc.limit = limit
  doc.items = json.memo(items)
  if last < #chosen then
    doc.next_offset = last
  end
  doc.incomplete = view.errors
  return seal(doc, rev_of(view, entries)), nil
end

---The most ids and the most assumptions one `estimate` request holds.
M.ESTIMATE_MAX_ITEMS = 1000

---The figures of `estimate` for some open tasks, optionally as they would be if some efforts and values were
---different (`assume`: nothing is written). The figures are those of `tasks_nvim.estimate`, the same as the snapshot
---gives for the whole vault, so a client that shows a sum of a draft never reckons it itself.
---The tasks come in the order of the snapshot (`view.open`), so the lists of the two documents agree.
---@param params? { ids?: string[], assume?: { id?: string, effort?: string, value?: integer }[] }
---@param opts? { root?: string, view?: Tasks.ContractView }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.estimate(params, opts)
  params = params or {}
  local function bad(message)
    return nil, { code = "invalid_argument", message = message, retryable = false }
  end
  if params.ids ~= nil and #params.ids > M.ESTIMATE_MAX_ITEMS then
    return bad(("ids holds at most %d ids"):format(M.ESTIMATE_MAX_ITEMS))
  end
  if params.assume ~= nil and #params.assume > M.ESTIMATE_MAX_ITEMS then
    return bad(("assume holds at most %d entries"):format(M.ESTIMATE_MAX_ITEMS))
  end
  local view, err = opts and opts.view or nil, nil
  if not view then
    view, err = M.view(opts)
  end
  if not view then
    return nil, err
  end
  local by_id = {}
  for _, t in ipairs(view.open) do
    by_id[t.id] = t
  end
  -- the tasks asked for, in plan order; an id that is no open task is refused by name
  local chosen = {}
  if params.ids ~= nil then
    local want = {}
    for _, id in ipairs(params.ids) do
      if not by_id[id] then
        return bad(("ids: '%s' is no open task"):format(id))
      end
      want[id] = true
    end
    for _, t in ipairs(view.open) do
      if want[t.id] then
        chosen[#chosen + 1] = t
      end
    end
  else
    chosen = vim.list_slice(view.open, 1)
  end
  local in_scope = {}
  for _, t in ipairs(chosen) do
    in_scope[t.id] = true
  end
  -- the assumptions: a task with its effort and value as the entry says; what the engine would not write is refused
  local assumed = {}
  for i, entry in ipairs(params.assume or {}) do
    local where = ("assume[%d]"):format(i)
    if type(entry.id) ~= "string" or not in_scope[entry.id] then
      return bad(("%s: '%s' is not one of the tasks asked for"):format(where, tostring(entry.id)))
    end
    for key in pairs(entry) do
      if key ~= "id" and key ~= "effort" and key ~= "value" then
        return bad(
          ("%s: unknown field '%s' (fields: id, effort, value)"):format(where, tostring(key))
        )
      end
    end
    if entry.effort == nil and entry.value == nil then
      return bad(("%s: needs an effort or a value"):format(where))
    end
    if entry.effort ~= nil and not model.is_effort(entry.effort) then
      return bad(
        ("%s.effort: '%s' is not an effort (XS S M L XL, or <n>d up to %d days)"):format(
          where,
          cut_text(tostring(entry.effort), 40),
          model.MAX_EFFORT_DAYS
        )
      )
    end
    if
      entry.value ~= nil
      and not (
        type(entry.value) == "number"
        and entry.value == math.floor(entry.value)
        and entry.value >= 1
        and entry.value <= 5
      )
    then
      return bad(("%s.value: '%s' is not a value (1..5)"):format(where, tostring(entry.value)))
    end
    assumed[entry.id] = vim.tbl_extend("force", assumed[entry.id] or {}, entry)
  end
  local tasks, n_assumed = {}, 0
  for _, t in ipairs(chosen) do
    local a = assumed[t.id]
    if a then
      n_assumed = n_assumed + 1
      t = vim.tbl_extend("force", t, { effort = a.effort or t.effort, value = a.value or t.value })
    end
    tasks[#tasks + 1] = t
  end
  local sums = estimate.rollup(tasks)
  local entries = {}
  for _, t in ipairs(view.open) do
    entries[#entries + 1] = { id = t.id, etag = t.etag or etag_of(t.path) }
  end
  local doc = M.head("tasks.estimate", view.root)
  doc.tasks = sums.n
  doc.days = round2(sums.days)
  doc.range = json.object({ low = round2(sums.range.low), high = round2(sums.range.high) })
  doc.n_with_effort = sums.n_with_effort
  doc.n_without_effort = sums.n_without_effort
  doc.value = sums.value
  doc.n_with_value = sums.n_with_value
  doc.n_without_value = sums.n_without_value
  doc.roi = sums.roi and round2(sums.roi) or nil
  doc.quick_wins = vim.list_slice(sums.quick_wins, 1)
  doc.unestimated = vim.list_slice(sums.unestimated, 1)
  doc.assumed = n_assumed
  doc.incomplete = view.errors
  return seal(doc, rev_of(view, entries)), nil
end

---The open plans side by side (`tasks_nvim.plan_compare`): per plan its tasks (open, finished, open by state), its
---effort (open with the range of the sizes, finished, open without an effort), the rest of its own critical path, the
---first stage still open, the pace of the last weeks with a range of weeks it would still take, the value and the best
---prio of its open tasks, its areas, and the due day of its target against the slow end of that range. `ids` (plan ids)
---narrows it to those plans, in the order of the vault; an id that is no open plan is refused by name. The finished
---tasks lie outside the revision, as in `tasks.finished`.
---@param params? { ids?: string[] }
---@param opts? { root?: string, today?: string, view?: Tasks.ContractView }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.plan_compare(params, opts)
  params = params or {}
  opts = opts or {}
  local today = opts.today or model.today()
  if not model.is_date(today) then
    return nil,
      { code = "invalid_argument", message = "today must be YYYY-MM-DD", retryable = false }
  end
  local view, err = opts.view, nil
  if not view then
    view, err = M.view(opts)
  end
  if not view then
    return nil, err
  end
  local files = view.files
  if params.ids ~= nil then
    local known = {}
    for _, f in ipairs(view.files) do
      known[f.id] = true
    end
    local want = {}
    for _, id in ipairs(params.ids) do
      if not known[id] then
        return nil,
          {
            code = "invalid_argument",
            message = ("ids: '%s' is no open plan"):format(id),
            retryable = false,
          }
      end
      want[id] = true
    end
    files = vim.tbl_filter(function(f)
      return want[f.id] == true
    end, view.files)
  end
  local projects_mod = require("tasks_nvim.projects")
  local finished = #files > 0 and projects_mod.finished_items({ root = view.root }) or {}
  local rows = require("tasks_nvim.plan_compare").rows(files, {
    open = view.open,
    nodes = view.plan.nodes,
    index = view.shared.index,
    finished = finished,
    today = today,
    is_finished_plan = projects_mod.is_finished_plan,
  })
  local entries = {}
  for _, t in ipairs(view.open) do
    entries[#entries + 1] = { id = t.id, etag = t.etag or etag_of(t.path) }
  end
  local doc = M.head("tasks.plan_compare", view.root)
  doc.today = today
  doc.weeks = require("tasks_nvim.plan_compare").WEEKS
  doc.plans = vim.tbl_map(function(r)
    return {
      id = r.id,
      title = r.title,
      status = r.status,
      project = r.project,
      stages = r.stages,
      phase_now = r.phase_now,
      tasks = json.object(r.tasks),
      progress = r.progress,
      effort = json.object(r.effort),
      path = json.object(r.path),
      last_done = r.last_done,
      weekly_done = r.weekly_done,
      forecast_weeks = r.forecast_weeks and json.object(r.forecast_weeks) or nil,
      areas = vim.list_slice(r.areas, 1),
      value = json.object(r.value),
      prio = r.prio,
      target = r.target,
      target_due = r.target_due,
      due_in_days = r.due_in_days,
      forecast_late = r.forecast_late,
    }
  end, rows)
  doc.incomplete = view.errors
  return seal(doc, rev_of(view, entries)), nil
end

---How a plan grew (`tasks_nvim.plan_history`), open or finished: a point per day on which a task joined it or was
---finished, oldest first. The day a task joined on comes from the history of the vault's repository; without one it is
---the `created` of the file (`basis`, and `unavailable` says why). Lies outside the revision, as `tasks.activity` does.
---@param params? { id?: string }
---@param opts? { root?: string, today?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.plan_history(params, opts)
  params = params or {}
  opts = opts or {}
  local function bad(code, message)
    return nil, { code = code, message = message, retryable = false }
  end
  if type(params.id) ~= "string" or params.id == "" then
    return bad("invalid_argument", "plan_history needs the parameter id")
  end
  if opts.today ~= nil and not model.is_date(opts.today) then
    return bad("invalid_argument", "today must be YYYY-MM-DD")
  end
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  return fsio.read_scope(function()
    local res, err =
      require("tasks_nvim.plan_history").series(params.id, { root = root, today = opts.today })
    if not res then
      return bad("not_found", redact(root, cut_text(tostring(err), 200)))
    end
    local doc = M.head("tasks.plan_history", root)
    doc.id = res.id
    doc.title = res.title
    doc.finished = res.finished
    doc.start = res.start
    doc.closed = res.closed
    doc.basis = res.basis
    doc.unavailable = res.unavailable
    doc.undated = res.undated
    doc.points = json.memo(vim.tbl_map(json.object, res.points))
    doc.incomplete = vim.tbl_map(function(e)
      return redact(root, tostring(e))
    end, res.errors)
    return seal(doc, nil), nil
  end)
end

---The most tasks one `plan_for` document names (the rest is counted in `total` and `truncated` says so).
M.PLAN_FOR_MAX_NODES = 500

---The tasks one task needs before it can start (`needs`: its hard blockers, transitively, across areas), or the tasks
---that wait for it (`unlocks`), with the edges between them, the part of the plan's critical path they lie on and the
---cycles they touch. The tasks are those of `plan --for`; a client that shows the graph never walks it itself.
---@param params? { id?: string, direction?: string }
---@param opts? { root?: string, view?: Tasks.ContractView }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.plan_for(params, opts)
  params = params or {}
  if type(params.id) ~= "string" or params.id == "" then
    return nil,
      { code = "invalid_argument", message = "plan_for needs the parameter id", retryable = false }
  end
  local direction = params.direction or "needs"
  if direction ~= "needs" and direction ~= "unlocks" then
    return nil,
      {
        code = "invalid_argument",
        message = "direction must be needs or unlocks",
        retryable = false,
      }
  end
  local view, err = opts and opts.view or nil, nil
  if not view then
    view, err = M.view(opts)
  end
  if not view then
    return nil, err
  end
  local index = view.shared.index
  local target = index.open[params.id]
  if not target then
    return nil,
      { code = "not_found", message = "no such open task: " .. params.id, retryable = false }
  end
  -- who a task waits on (hard edges only: `blocked_by` and the gate of a plan), and who waits on it
  -- (once for each task, each blocker once: a repeated `blocked_by` entry is one edge)
  local memo = {}
  local function blockers(t)
    local hit = memo[t.id]
    if hit then
      return hit
    end
    local out, seen = {}, {}
    for _, b in ipairs(plan.hard_blockers(t, index)) do
      if index.open[b] and not seen[b] then
        seen[b] = true
        out[#out + 1] = b
      end
    end
    memo[t.id] = out
    return out
  end
  local dependents = {}
  if direction == "unlocks" then
    for _, t in ipairs(view.open) do
      for _, b in ipairs(blockers(t)) do
        dependents[b] = dependents[b] or {}
        dependents[b][#dependents[b] + 1] = t.id
      end
    end
  end
  -- breadth first from the task: the distance is the number of steps, the first way found is the shortest
  local distance, order, queue = { [target.id] = 0 }, { target.id }, { target.id }
  local head = 1
  while head <= #queue do
    local id = queue[head]
    head = head + 1
    local next_ids = direction == "needs" and blockers(index.open[id]) or (dependents[id] or {})
    for _, n in ipairs(next_ids) do
      if distance[n] == nil then
        distance[n] = distance[id] + 1
        order[#order + 1] = n
        queue[#queue + 1] = n
      end
    end
  end
  table.sort(order, function(a, b)
    if distance[a] ~= distance[b] then
      return distance[a] < distance[b]
    end
    return (view.rank[a] or math.huge) < (view.rank[b] or math.huge)
  end)
  local on_path = {}
  for _, id in ipairs(view.plan.critical.path) do
    on_path[id] = true
  end
  local total = #order
  local kept = {}
  for i = 1, math.min(total, M.PLAN_FOR_MAX_NODES) do
    kept[order[i]] = true
  end
  local nodes, edges = {}, {}
  for i = 1, math.min(total, M.PLAN_FOR_MAX_NODES) do
    local t = index.open[order[i]]
    local node = view.plan.nodes[t.id]
    nodes[#nodes + 1] = json.object({
      id = t.id,
      title = clip(t.title or "", M.LIMITS.title),
      status = t.status,
      state = node and node.state or nil,
      stage = node and node.stage or nil,
      distance = distance[t.id],
      on_critical_path = on_path[t.id] and true or nil,
    })
    local hard = {}
    for _, b in ipairs(t.blocked_by or {}) do
      hard[b] = "blocked_by"
    end
    for _, b in ipairs(blockers(t)) do
      if kept[b] then
        edges[#edges + 1] = json.object({ from = b, to = t.id, kind = hard[b] or "gate" })
      end
    end
  end
  table.sort(edges, function(a, b)
    if a.to ~= b.to then
      return a.to < b.to
    end
    return a.from < b.from
  end)
  -- a cycle is named when all its members are in `nodes` (a client can resolve every id of it)
  local cycles = {}
  for _, cycle in ipairs(view.plan.cycles) do
    local whole, touches = true, false
    for _, id in ipairs(cycle) do
      if kept[id] then
        touches = true
      else
        whole = false
      end
    end
    if touches and whole then
      cycles[#cycles + 1] = vim.list_slice(cycle, 1)
    end
  end
  local entries = {}
  for _, t in ipairs(view.open) do
    entries[#entries + 1] = { id = t.id, etag = t.etag or etag_of(t.path) }
  end
  local doc = M.head("tasks.planfor", view.root)
  doc.id = target.id
  doc.direction = direction
  doc.total = total
  doc.truncated = total > M.PLAN_FOR_MAX_NODES
  doc.nodes = json.memo(nodes)
  doc.edges = edges
  doc.cycles = cycles
  doc.incomplete = view.errors
  return seal(doc, rev_of(view, entries)), nil
end

---The most findings one `check` document holds (the rest is counted in `total` and `truncated` says so).
M.CHECK_MAX_FINDINGS = 1000

---The rule check of the vault (`tasks check`) as a document, and with `stale = "refs"` also the open tasks that name a
---file which changed after the task was last updated. It reads every task file and, for the refs, asks git: it takes
---longer than a question, so a client runs it as a job and never waits for it with a screen in its hands. The wording of
---a finding is the engine's.
---@param params? { area?: string, stale?: string }
---@param opts? { root?: string, ref_opts?: table }  # `ref_opts` reaches `staleness.compute` (specs)
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.check(params, opts)
  params = params or {}
  local function bad(message)
    return nil, { code = "invalid_argument", message = message, retryable = false }
  end
  if params.stale ~= nil and params.stale ~= "refs" then
    return bad("stale must be refs")
  end
  return fsio.read_scope(function()
    local view, err = M.build_view(opts)
    if not view then
      return nil, err
    end
    if params.area ~= nil and not vault.has_area(view.root, params.area) then
      return nil,
        { code = "not_found", message = "unknown area: " .. params.area, retryable = false }
    end
    local result, cerr = check.run({ root = view.root, area = params.area, today = opts.today })
    if not result then
      return nil, cerr
    end
    -- the version of every open task: a finding about one of them carries it (capability `check_etag`)
    local etags = {}
    for _, t in ipairs(view.open) do
      etags[t.id] = t.etag or etag_of(t.path)
    end
    ---@type table[]
    local findings = {}
    for _, f in ipairs(result.findings) do
      findings[#findings + 1] = json.object({
        code = f.code,
        -- a hint among the findings (severity info) is no error: the document has the two words
        severity = f.severity == "error" and "error" or "warn",
        area = f.area,
        id = f.id,
        etag = f.id and etags[f.id] or nil,
        file = relative(view.root, f.path) or vim.fs.basename(f.path),
        message = clip(redact(view.root, f.message), 600),
      })
    end
    local notes = {}
    local added_warnings = 0
    if params.stale == "refs" then
      local scoped = {}
      for _, t in ipairs(view.open) do
        if params.area == nil or t.area == params.area then
          scoped[#scoped + 1] = t
        end
      end
      local ok, report = pcall(
        staleness.compute,
        scoped,
        vim.tbl_extend("force", { root = view.root }, opts and opts.ref_opts or {})
      )
      if ok then
        for _, t in ipairs(scoped) do
          local changes = report.stale[t.id]
          if changes and #changes > 0 then
            -- the refs as the snapshot names them (an absolute one is not spelled out)
            local shown = vim.tbl_map(function(c)
              return vim.tbl_extend("force", c, { ref = safe_path(view.root, c.ref) })
            end, changes)
            added_warnings = added_warnings + 1
            findings[#findings + 1] = json.object({
              code = "stale-refs",
              severity = "warn",
              area = t.area,
              id = t.id,
              etag = etags[t.id],
              file = relative(view.root, t.path) or vim.fs.basename(t.path),
              message = clip(
                redact(
                  view.root,
                  "a file named in refs changed after the task was updated: "
                    .. staleness.describe(shown, 5)
                ),
                600
              ),
            })
          end
        end
        -- a note that names a folder of this machine (`<repo>: not a git repository`) is told without it
        -- (the two notes that are the engine's own sentences are told as they are, anchored at their start: a note
        -- that begins with a folder or holds a ref must not pass for one of them; no sentence twice)
        local told = {}
        for _, n in ipairs(report.notes or {}) do
          local text = tostring(n)
          local line
          if
            text:match("^git time budget of %d+ ms used up")
            or text:match("^%d+ distinct file%(s%) beyond the limit of %d+")
          then
            line = clip(text, 300)
          elseif text:match("^vault not found") then
            line = "refs not checked"
          else
            line = "a folder could not be dated by git; file times were used"
          end
          if not told[line] then
            told[line] = true
            notes[#notes + 1] = line
          end
        end
      else
        notes[#notes + 1] = "refs could not be checked"
      end
    end
    -- one total order: errors first, then by file, code, task and wording; a cut at the limit drops the least important
    table.sort(findings, function(a, b)
      if a.severity ~= b.severity then
        return a.severity == "error"
      end
      if a.file ~= b.file then
        return a.file < b.file
      end
      if a.code ~= b.code then
        return a.code < b.code
      end
      if (a.id or "") ~= (b.id or "") then
        return (a.id or "") < (b.id or "")
      end
      return a.message < b.message
    end)
    local total = #findings
    for i = #findings, M.CHECK_MAX_FINDINGS + 1, -1 do
      findings[i] = nil
    end
    local entries = {}
    for _, t in ipairs(view.open) do
      entries[#entries + 1] = { id = t.id, etag = t.etag or etag_of(t.path) }
    end
    local doc = M.head("tasks.check", view.root)
    doc.ok = result.ok
    doc.errors = result.errors
    doc.warnings = result.warnings + added_warnings
    doc.areas = result.areas
    doc.tasks = result.tasks
    doc.stale = params.stale
    doc.total = total
    doc.truncated = total > M.CHECK_MAX_FINDINGS
    doc.findings = json.memo(findings)
    doc.notes = notes
    doc.incomplete = view.errors
    return seal(doc, rev_of(view, entries)), nil
  end)
end

---One match of `find` or `intent` as the documents carry it.
---@param m Tasks.FindMatch
---@return table
local function match_entry(m)
  return json.object({
    ref = m.ref,
    id = m.id,
    area = m.area,
    status = m.status,
    location = m.location,
    kind = m.kind,
    place = m.place,
  })
end

---Which tasks name these refs, open or finished: `tasks.find` (`matches`: ref, id, area, status, location). With
---`code` (capability `code_places`) also the tasks whose `code:` holds a place one of these covers (`find.by_code`;
---`ref` is the place asked for, `place` the task's).
---@param params { refs?: string[], code?: string[] }
---@param opts? { root?: string }
---@return table|nil doc
---@return Tasks.ContractError|nil err
function M.find(params, opts)
  params = params or {}
  local refs = params.refs
  local places = params.code
  local finder = require("tasks_nvim.find")
  if refs ~= nil and type(refs) ~= "table" or places ~= nil and type(places) ~= "table" then
    return nil,
      { code = "invalid_argument", message = "find: refs and code are lists", retryable = false }
  end
  refs, places = refs or {}, places or {}
  if #refs == 0 and #places == 0 then
    return nil,
      {
        code = "invalid_argument",
        message = "find needs refs or code: a list of one or more",
        retryable = false,
      }
  end
  if #refs + #places > finder.MAX_REFS then
    return nil,
      {
        code = "invalid_argument",
        message = ("find: at most %d refs and places"):format(finder.MAX_REFS),
        retryable = false,
      }
  end
  for _, raw in ipairs(places) do
    local place, perr = code_places.parse(raw)
    if place and not place.repo then
      perr = ("code place '%s' names no repo: find asks for <repo>:<path>[#<name>]"):format(raw)
    end
    if perr then
      return nil, { code = "invalid_argument", message = "find: " .. perr, retryable = false }
    end
  end
  for _, ref in ipairs(refs) do
    if type(ref) ~= "string" or ref == "" or #ref > 300 or ref:find("%c") then
      return nil,
        {
          code = "invalid_argument",
          message = "find: a ref is empty, longer than 300 bytes or holds a control character",
          retryable = false,
        }
    end
  end
  local root, err = vault.root(opts)
  if not root then
    return nil, err
  end
  return fsio.read_scope(function()
    local doc = M.head("tasks.find", root)
    local found = #refs > 0 and finder.by_refs(refs, { root = root }) or {}
    if #places > 0 then
      vim.list_extend(found, finder.by_code(places, { root = root }))
    end
    doc.matches = vim.tbl_map(match_entry, found)
    return seal(doc, nil), nil
  end)
end

---Take an intent `wkd-intent/1`: check it, say what tasks would do (`would_create`, `exists`, `shown`, `not_found`), and with
---`yes` do it (`created`). `tasks.intent`. The check is the target's side of the schema; a refused intent is
---`invalid_argument` with every problem in the message and nothing written.
---@param params { intent?: table, yes?: boolean, lang?: string }
---@param opts? { root?: string, today?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.intent(params, opts)
  params = params or {}
  if params.intent == nil then
    return nil, { code = "invalid_argument", message = "intent needs an intent", retryable = false }
  end
  local root, err = vault.root(opts)
  if not root then
    return nil, err
  end
  local result, ierr = require("tasks_nvim.intent").run(params.intent, {
    root = root,
    today = opts and opts.today,
    yes = params.yes == true,
    lang = params.lang,
  })
  if not result then
    return nil, ierr
  end
  local doc = M.head("tasks.intent", root)
  doc.action = result.action
  doc.outcome = result.outcome
  doc.id = result.id
  doc.area = result.area
  doc.title = result.title and clip(redact(root, result.title), 300) or nil
  doc.status = result.status
  doc.location = result.location
  if result.matches then
    doc.matches = vim.tbl_map(match_entry, result.matches)
  end
  return seal(doc, nil), nil
end

---What to start next. `not_category` leaves the ready tasks of those categories out (capability `next_not_category`).
---`opts.not_tag` (no parameter of the contract: the CLI's `next --format=json --no-tag=`) leaves the ready tasks carrying
---one of those tags out; the document does not count them.
---`model` (one family or `none`, capability `task_model`) offers only the tasks recommended for it or without a
---recommendation (`none`: only without), unlike `list`.
---`machine` (an id of the user's file about their machines, a host name or `here`; capability `next_machine`) offers what
---suits that machine; `why` names every other open task with its reason.
---@param params? { n?: integer, actor?: string, area?: string, not_category?: string[], model?: string, machine?: string, why?: boolean }
---@param opts? { root?: string, not_tag?: string[] }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.next(params, opts)
  params = params or {}
  if
    params.n ~= nil
    and (
      type(params.n) ~= "number"
      or params.n < 0
      or params.n > 10
      or params.n ~= math.floor(params.n)
    )
  then
    return nil, { code = "invalid_argument", message = "n must be 0..10", retryable = false }
  end
  if params.actor ~= nil and not (model.is_actor(params.actor) or params.actor == "none") then
    return nil,
      {
        code = "invalid_argument",
        message = "actor must be cdx, me, pair or none",
        retryable = false,
      }
  end
  if params.not_category ~= nil then
    local list = params.not_category
    local bad = type(list) ~= "table" or #list > #model.CATEGORIES
    for _, c in ipairs(type(list) == "table" and list or {}) do
      bad = bad or not model.is_category(c)
    end
    if bad then
      return nil,
        {
          code = "invalid_argument",
          message = "not_category must be a list of categories ("
            .. table.concat(model.CATEGORIES, ", ")
            .. ")",
          retryable = false,
        }
    end
  end
  local want_model = nil
  if params.model ~= nil then
    want_model = model.model_filter_word(params.model)
    if not want_model then
      return nil,
        { code = "invalid_argument", message = "model must be one word or none", retryable = false }
    end
  end
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  if params.area ~= nil and not vault.area_scope(root, params.area) then
    return nil,
      { code = "not_found", message = "unknown area: " .. tostring(params.area), retryable = false }
  end
  if params.why and params.machine == nil then
    return nil, { code = "invalid_argument", message = "why needs a machine", retryable = false }
  end
  local pick, err = next_pick.pick_from_vault({
    root = root,
    area = params.area,
    actor = params.actor,
    not_category = params.not_category,
    model = want_model,
    machine = params.machine,
    not_tag = opts and opts.not_tag,
    n = params.n,
  })
  if not pick then
    if type(err) == "table" then
      return nil, { code = err.code, message = err.message, retryable = false }
    end
    return nil, err
  end
  local doc = M.head("tasks.next", root)
  if pick.task then
    local t = brief(pick.task)
    t.reason = pick.reason
    doc.task = json.object(t)
  end
  doc.alternatives = vim.tbl_map(brief, pick.alternatives)
  doc.cdx = vim.tbl_map(brief, pick.cdx)
  doc.freed = vim.list_slice(pick.freed, 1)
  doc.ready = json.object({ area = pick.ready.area, vault = pick.ready.vault })
  doc.open = json.object({ area = pick.open.area, vault = pick.open.vault })
  -- ready tasks left out because somebody else works on them (capability `claims`)
  doc.claimed = (pick.claimed or 0) > 0 and pick.claimed or nil
  -- ready tasks whose `start` day has not come (not offered)
  doc.later = (pick.later or 0) > 0 and pick.later or nil
  -- ready tasks left out by `not_category` (capability `next_not_category`)
  doc.left_out = (pick.left_out or 0) > 0 and pick.left_out or nil
  -- ready tasks left out by `model` (capability `task_model`): "nothing ready" is another answer than "for other models"
  doc.left_out_model = (pick.left_out_model or 0) > 0 and pick.left_out_model or nil
  -- what suits a machine (capability `next_machine`); a document without a machine reads as before
  if pick.machine then
    doc.machine =
      json.object({ id = pick.machine.rights.id, label = clip(pick.machine.rights.label, 80) })
    doc.omitted =
      vim.tbl_map(json.object, require("tasks_nvim.plan_view").omitted_counts(pick.omitted))
    doc.no_system = pick.no_system or 0
    if params.why then
      doc.omitted_tasks = vim.tbl_map(json.object, pick.omitted)
    end
    if #(pick.file_notes or {}) > 0 then
      doc.machine_notes = pick.file_notes
    end
  end
  if pick.empty then
    doc.empty = json.object({
      kind = pick.empty.kind,
      waiting = pick.empty.waiting,
      for_me = pick.empty.for_me,
      blocked_status = pick.empty.blocked_status,
      parked = pick.empty.parked,
      -- only when a parked task names what it waits for, so a document without one reads as before
      waits_for = (pick.empty.waits_for and next(pick.empty.waits_for) ~= nil) and json.object(
        vim.deepcopy(pick.empty.waits_for)
      ) or nil,
      unlisted = pick.empty.unlisted,
      unreadable = pick.empty.unreadable,
    })
  end
  doc.incomplete = vim.tbl_map(function(e)
    return redact(root, tostring(e))
  end, pick.incomplete or {})
  return seal(doc, nil), nil
end

---The areas with their open counts.
---@param opts? { root?: string, view?: Tasks.ContractView }
---@return table|nil doc
---@return string|nil err
function M.areas(opts)
  local view, err = opts and opts.view or nil, nil
  if not view then
    view, err = M.view(opts)
  end
  if not view then
    return nil, err
  end
  local doc = M.head("tasks.areas", view.root)
  doc.areas = areas_of(view)
  doc.area_groups = area_groups_of(view)
  return seal(doc, nil), nil
end

---Where the releases of the plans and projects stand (capability `release_state`): per target `<repo>@<stage|tag>` of a
---plan or project, open or finished, its state (`tagged`, `due`, `open`, `unchecked`) from the tags of the local
---checkout (`$REPOS_DIR/<repo>`, read once per repository, none for a vault without a `release:`), the tag that fulfils
---it (`tag`) and the tag to make (`suggest`: a stage on the newest release tag, or the exact tag).
---@param params? { area?: string }
---@param opts? { root?: string, repos_dir?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.release_state(params, opts)
  params = params or {}
  opts = opts or {}
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  local release = require("tasks_nvim.release")
  local scope
  if params.area ~= nil then
    scope = vault.area_scope(root, params.area)
    if not scope then
      return nil,
        {
          code = "not_found",
          message = "unknown area: " .. tostring(params.area),
          retryable = false,
        }
    end
  end
  local sources = release.sources({ root = root })
  if scope then
    sources = vim.tbl_filter(function(s)
      return scope.set[s.area]
    end, sources)
  end
  local reader = release.tag_reader(release.checkout_of(opts.repos_dir or vim.env.REPOS_DIR))
  local items, lines = {}, {}
  for _, st in ipairs(release.states(sources, reader)) do
    items[#items + 1] = json.object({
      id = st.id,
      kind = st.kind,
      area = st.area,
      title = st.title,
      finished = st.finished,
      since = st.since,
      repo = st.repo,
      want = st.want,
      state = st.state,
      tag = st.tag,
      suggest = st.suggest,
    })
    lines[#lines + 1] = ("%s\t%s@%s\t%s\t%s"):format(
      st.id,
      st.repo,
      st.want,
      st.state,
      st.tag or ""
    )
  end
  local doc = M.head("tasks.release_state", root)
  doc.items = json.memo(items)
  return seal(doc, builder.rev_of(lines)), nil
end

---What the parked tasks wait for: per `waits_for` key how many tasks and in which areas, the parked ones without a
---reason, those whose `waits_for` is no key, and all parked ones. Of one area (or area group) or of the vault. The same
---`rev` as the snapshot of the same vault.
---@param params? { area?: string }
---@param opts? { root?: string, view?: Tasks.ContractView }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.waits(params, opts)
  params = params or {}
  local view, err = opts and opts.view or nil, nil
  if not view then
    view, err = M.view(opts)
  end
  if not view then
    return nil, err
  end
  local tasks = view.open
  if params.area ~= nil then
    local scope = vault.area_scope(view.root, params.area)
    if not scope then
      return nil,
        {
          code = "not_found",
          message = "unknown area: " .. tostring(params.area),
          retryable = false,
        }
    end
    tasks = vim.tbl_filter(function(t)
      return scope.set[t.area] == true
    end, view.open)
  end
  local sum = waits.summary(tasks)
  local doc = M.head("tasks.waits", view.root)
  doc.parked = sum.parked
  doc.without_reason = sum.without
  doc.invalid = sum.invalid
  doc.keys = json.memo(vim.tbl_map(function(k)
    return json.object({ key = k.key, count = k.count, areas = k.areas })
  end, sum.keys))
  doc.incomplete = view.errors
  local entries = vim.tbl_map(function(t)
    return { id = t.id, etag = t.etag or etag_of(t.path) }
  end, view.open)
  return seal(doc, rev_of(view, entries)), nil
end

---The Monday of the week a day falls in (`YYYY-MM-DD`). Plain day arithmetic (`os.time` has no answer for a year the
---platform cannot represent, and one such file name must not fail the whole document).
---@param date string  # a valid day
---@return string
local function week_start(date)
  -- 1970-01-05 was a Monday
  local since_monday = model.days_between("1970-01-05", date) % 7
  return model.add_days(date, -since_monday) or date
end

---A sum of days, to the hundredth.
---@param n number
---@return number
local function days_sum(n)
  return round2(n)
end

---One row of a count: `{ <key> = value, count, effort_days }`. The key is left out for tasks that do not carry the
---field (missing means unknown, never a value of its own).
---@param key string
---@param bucket { value: any, count: integer, days: number }
---@return table
local function count_row(key, bucket)
  return json.object({
    [key] = bucket.value,
    count = bucket.count,
    effort_days = days_sum(bucket.days),
  })
end

---Count `items` by `of(item)` into rows, the biggest first, then by value (the unknown last).
---@param items Tasks.Task[]
---@param key string
---@param of fun(t: Tasks.Task): any
---@param ascending? boolean  # order by value instead (months, weeks)
---@return table[]
local function count_by(items, key, of, ascending)
  local buckets, order = {}, {}
  for _, t in ipairs(items) do
    local v = of(t)
    local slot = v == nil and "\0unknown" or tostring(v)
    local b = buckets[slot]
    if not b then
      b = { value = v, count = 0, days = 0 }
      buckets[slot] = b
      order[#order + 1] = b
    end
    b.count = b.count + 1
    b.days = b.days + (model.effort_days(t.effort) or 0)
  end
  table.sort(order, function(a, b)
    if (a.value == nil) ~= (b.value == nil) then
      return b.value == nil
    end
    if not ascending and a.count ~= b.count then
      return a.count > b.count
    end
    return tostring(a.value) < tostring(b.value)
  end)
  return vim.tbl_map(function(b)
    return count_row(key, b)
  end, order)
end

---The days `window` of `tasks.finished` may look at: `done` (the file name), `created` (capability `finished_window`)
---and the other days of the frontmatter (capability `finished_window_dates`).
local FINISHED_WINDOW_ORDER = { "done", "created", "start", "due", "updated", "remind", "started" }
local FINISHED_WINDOW = {}
for _, name in ipairs(FINISHED_WINDOW_ORDER) do
  FINISHED_WINDOW[name] = true
end

---The finished tasks of the Backlogs and what they add up to. `since` and `until` (both days, both included) narrow
---it by the day `done` ran (the date in the file name); a task whose file has no such date is counted under
---`undated` and is only in the figures when no window is asked for. Every figure covers all the tasks that match, the
---page (`items`, newest first) only what `limit` and `offset` ask for. The area is the one the file is in now. `plan` (a
---plan id) keeps the tasks that name that plan. `ci` (a list of `pending`, `green`, `red` and `none`, capability
---`finished_ci`) keeps the tasks whose CI state is one of them, `none` for a task without `ci`. Every entry carries the
---day it was made (`created`, when the file has one) and `stats.created_in_window` counts the tasks that were made in
---the same window as well (capability `finished_created`; an open side of the window holds every day). `window`
---`created` (capability `finished_window`) lets `since` and `until` look at the day a task was made instead: `total` is
---then the number of finished tasks made in the window, whenever they were finished, and `undated` counts the files
---without a `created`. `window` `start`, `due`, `updated`, `remind` or `started` (capability `finished_window_dates`)
---looks at that day of the frontmatter in the same way: a task without it (or with a word that is no day) is in no
---window and counted under `undated`. The page stays newest finished first. Every entry also carries `start`, `due`,
---`updated`, `remind`, `actor`, `category` and `severity` where the file has them (capability `finished_dates`).
---`machine` (a list of names and `none`, capability `machines`) keeps the tasks that count for one of those machines
---(`tasks_nvim.machines`), `none` the ones that name no machine.
---@param params? { area?: string, plan?: string, since?: string, until?: string, limit?: integer, offset?: integer, ci?: string[], machine?: string[], window?: "done"|"created"|"start"|"due"|"updated"|"remind"|"started" }
---@param opts? { root?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.finished(params, opts)
  params = params or {}
  local limit = params.limit or M.LIMITS.list_items
  local offset = params.offset or 0
  if
    type(limit) ~= "number"
    or limit < 1
    or limit > M.LIMITS.list_items
    or limit ~= math.floor(limit)
  then
    return nil,
      {
        code = "invalid_argument",
        message = ("limit must be 1..%d"):format(M.LIMITS.list_items),
        retryable = false,
      }
  end
  if type(offset) ~= "number" or offset < 0 or offset ~= math.floor(offset) then
    return nil,
      {
        code = "invalid_argument",
        message = "offset must be a whole number of 0 or more",
        retryable = false,
      }
  end
  for _, name in ipairs({ "since", "until" }) do
    if params[name] ~= nil and not model.is_date(params[name]) then
      return nil,
        {
          code = "invalid_argument",
          message = name .. " must be a day, YYYY-MM-DD",
          retryable = false,
        }
    end
  end
  if params.since and params["until"] and params.since > params["until"] then
    return nil, { code = "invalid_argument", message = "since is after until", retryable = false }
  end
  -- which day `since`/`until` look at: the day it was finished, or the day it was made (capability `finished_window`),
  -- or another day of its frontmatter (capability `finished_window_dates`)
  local window = params.window or "done"
  if not FINISHED_WINDOW[window] then
    return nil,
      {
        code = "invalid_argument",
        message = "window must be one of " .. table.concat(FINISHED_WINDOW_ORDER, ", "),
        retryable = false,
      }
  end
  local on, on_err = machine_set(params.machine)
  if on_err then
    return nil, on_err
  end
  local ci_set = nil
  if params.ci ~= nil then
    local list = params.ci
    local bad = type(list) ~= "table" or #list == 0 or #list > #model.CI_STATES + 1
    ci_set = {}
    for _, c in ipairs(type(list) == "table" and list or {}) do
      bad = bad or not (c == "none" or model.is_ci(c))
      ci_set[c] = true
    end
    if bad then
      return nil,
        {
          code = "invalid_argument",
          message = "ci must be a list of " .. table.concat(model.CI_STATES, ", ") .. " and none",
          retryable = false,
        }
    end
  end
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  local area_set = nil
  if params.area ~= nil then
    local scope = vault.area_scope(root, params.area)
    if not scope then
      return nil,
        {
          code = "not_found",
          message = "unknown area: " .. tostring(params.area),
          retryable = false,
        }
    end
    area_set = scope.set
  end
  local names = {}
  for _, a in ipairs(vault.areas(root)) do
    if area_set == nil or area_set[a.name] then
      names[#names + 1] = a.name
    end
  end
  local windowed = params.since ~= nil or params["until"] ~= nil
  local matching, undated, incomplete = {}, 0, {}
  local dates = {}
  for _, name in ipairs(names) do
    -- kept between calls while no Backlog folder of the area changes (`tasks_nvim.backlog_cache`)
    local entries, errors = backlog_cache.entries(root, name)
    if type(errors) == "table" then
      for _, e in ipairs(errors) do
        incomplete[#incomplete + 1] = redact(root, tostring(e))
      end
    elseif entries == nil then
      incomplete[#incomplete + 1] = redact(root, tostring(errors))
    end
    for _, entry in ipairs(entries or {}) do
      local t, date = entry.task, entry.done
      -- the day the window looks at: done (the file name), or that field of the frontmatter (a word that is no day
      -- is no day: the task is in no window then)
      local day = date
      if window ~= "done" then
        day = model.is_date(t[window]) and t[window] or nil
      end
      if day == nil then
        undated = undated + 1
      end
      -- a finished learning path of the plan is no finished task of it (`path_plan`)
      local inside = (
        params.plan == nil
        or (t.plan == params.plan and require("tasks_nvim.projects").finished_kind(t) ~= "path")
      )
        and (ci_set == nil or ci_set[model.is_ci(t.ci) and t.ci or "none"] == true)
        and (on == nil or machines.matches(t, on))
        and (day ~= nil or not windowed)
        and (params.since == nil or (day ~= nil and day >= params.since))
        and (params["until"] == nil or (day ~= nil and day <= params["until"]))
      if inside then
        matching[#matching + 1] = t
        dates[t] = date
      end
    end
  end
  table.sort(matching, function(a, b)
    local da, db = dates[a] or "", dates[b] or ""
    if da ~= db then
      return da > db
    end
    return a.id < b.id
  end)
  local days, without, created_inside = 0, 0, 0
  for _, t in ipairs(matching) do
    local d = model.effort_days(t.effort)
    if d then
      days = days + d
    else
      without = without + 1
    end
    -- also created in the window (capability `finished_created`): an open side of the window holds every day
    if
      model.is_date(t.created)
      and (params.since == nil or t.created >= params.since)
      and (params["until"] == nil or t.created <= params["until"])
    then
      created_inside = created_inside + 1
    end
  end
  local items = {}
  for i = offset + 1, math.min(offset + limit, #matching) do
    local t = matching[i]
    local d = model.effort_days(t.effort)
    items[#items + 1] = json.object({
      id = t.id,
      area = t.area,
      slug = t.slug,
      title = t.title,
      done = dates[t],
      -- the day it was made (capability `finished_created`); only when the file says so
      created = model.is_date(t.created) and t.created or nil,
      -- the other days of the file and who and what it was for (capability `finished_dates`), as an open task's
      -- entry has them; each only when the file says so
      start = model.is_date(t.start) and t.start or nil,
      -- the day it was begun (capability `started`)
      started = model.is_date(t.started) and t.started or nil,
      due = model.is_date(t.due) and t.due or nil,
      updated = model.is_date(t.updated) and t.updated or nil,
      remind = model.is_date(t.remind) and t.remind or nil,
      actor = model.actor(t),
      category = (function()
        local cats = model.categories(t)
        return #cats > 0 and cats or nil
      end)(),
      severity = model.is_severity(t.severity) and t.severity or nil,
      kind = model.is_kind(t.kind) and t.kind or nil,
      prio = t.prio,
      effort = d and t.effort or nil,
      effort_days = d,
      -- the recommended model family (capability `task_model`); only when the file names a word
      model = t.model,
      value = t.value,
      tags = vim.list_slice(t.tags or {}, 1),
      plan = t.plan,
      phase = t.phase,
      done_in = t.done_in,
      commits = (t.commits and #t.commits > 0) and vim.list_slice(t.commits, 1) or nil,
      -- the CI state of those commits (capability `ci`); only when the file says so
      ci = model.is_ci(t.ci) and t.ci or nil,
      -- how it ended (capability `outcome`); only when the file says so
      outcome = model.is_outcome(t.outcome) and t.outcome or nil,
      outcome_reason = t.outcome_reason,
      worked_on = worked_on(t),
      finished_on = machines.name(t.finished_on),
      checked_on = checked.of(t.commits),
      point = t.point,
      xp = t.xp,
      file = relative(root, t.path) or vim.fs.basename(t.path),
    })
  end
  local doc = M.head("tasks.finished", root)
  doc.total = #matching
  doc.offset = offset
  doc.limit = limit
  doc.items = json.memo(items)
  if offset + limit < #matching then
    doc.next_offset = offset + limit
  end
  doc.undated = undated
  doc.stats = json.object({
    effort_days = days_sum(days),
    without_effort = without,
    created_in_window = created_inside,
    by_area = count_by(matching, "area", function(t)
      return t.area
    end),
    by_kind = count_by(matching, "kind", function(t)
      return model.is_kind(t.kind) and t.kind or nil
    end),
    by_prio = count_by(matching, "prio", function(t)
      return t.prio
    end),
    by_month = count_by(matching, "month", function(t)
      return dates[t] and dates[t]:sub(1, 7) or nil
    end, true),
    by_week = count_by(matching, "week", function(t)
      return dates[t] and week_start(dates[t]) or nil
    end, true),
  })
  doc.incomplete = incomplete
  return seal(doc, nil), nil
end

---The most points one `history` request answers.
M.HISTORY_MAX_POINTS = 800

---The days `history` covers when no `since` is asked for (up to `until`, both included).
M.HISTORY_DEFAULT_DAYS = 90

---The window of a series (`history`, `activity`): `since` and `until` (days, both included), `until` today by default
---and `since` the `HISTORY_DEFAULT_DAYS` up to it; at most `HISTORY_MAX_POINTS` days or weeks.
---@param params table
---@param opts { today?: string }
---@param step "day"|"week"
---@return string|nil since
---@return string|nil until_
---@return Tasks.ContractError|nil err
local function day_window(params, opts, step)
  local function bad(message)
    return nil, nil, { code = "invalid_argument", message = message, retryable = false }
  end
  local today = opts.today or model.today()
  if not model.is_date(today) then
    return bad("today is not a date (YYYY-MM-DD)")
  end
  for _, name in ipairs({ "since", "until" }) do
    if params[name] ~= nil and not model.is_date(params[name]) then
      return bad(name .. " must be a day, YYYY-MM-DD")
    end
  end
  local until_ = params["until"] or today
  local since = params.since or model.add_days(until_, -(M.HISTORY_DEFAULT_DAYS - 1))
  -- a day before the year 0 is no day of the calendar the engine reckons in
  if not since or not model.is_date(since) then
    return bad("until is too early for a window")
  end
  if since > until_ then
    return bad("since is after until")
  end
  local n_points = activity.count(since, until_, step)
  if n_points > M.HISTORY_MAX_POINTS then
    return bad(
      ("the window holds %d points, at most %d: ask for weeks or for fewer days"):format(
        n_points,
        M.HISTORY_MAX_POINTS
      )
    )
  end
  return since, until_, nil
end

---The areas an `area` parameter (an area or an area group) names, or nil for the whole vault.
---@param root string
---@param area string|nil
---@return table<string, boolean>|nil set
---@return Tasks.ContractError|nil err
local function area_set_of(root, area)
  if area == nil then
    return nil, nil
  end
  local scope = vault.area_scope(root, area)
  if not scope then
    return nil,
      { code = "not_found", message = "unknown area: " .. tostring(area), retryable = false }
  end
  return scope.set, nil
end

---What the files of the areas say: the open tasks and the entries of the Backlogs (`{ task, done }`). What could not
---be read is added to `incomplete` (relative to the vault).
---@param root string
---@param area_set table<string, boolean>|nil
---@param incomplete string[]
---@return Tasks.Task[] open
---@return table[] finished
local function window_files(root, area_set, incomplete)
  local function note(errors)
    if type(errors) == "table" then
      for _, e in ipairs(errors) do
        incomplete[#incomplete + 1] = redact(root, tostring(e))
      end
    end
  end
  local open_all, finished_all = {}, {}
  for _, a in ipairs(vault.areas(root)) do
    if area_set == nil or area_set[a.name] then
      local open, oerr = scan.area(a.name, { root = root })
      note(oerr)
      vim.list_extend(open_all, open or {})
      -- kept between calls while no Backlog folder of the area changes (`tasks_nvim.backlog_cache`)
      local finished, ferr = backlog_cache.entries(root, a.name)
      if finished == nil then
        ferr = { tostring(ferr) }
      end
      note(ferr)
      vim.list_extend(finished_all, finished or {})
    end
  end
  return open_all, finished_all
end

---The figures of the overview over time (`tasks_nvim.history`): one point per day or week of the window, oldest
---first. A point carries the level of the day (`open`, `by_status`, `by_state`, `with_effort`, `with_value`,
---`effort_days`, `value`: the sum over the areas of the last row each of them has up to that day; absent before the
---first row, unknown is never 0), `recorded` (a row of the areas asked for was written on that day: a level without
---it is the one carried over) and the two figures the files themselves give for every day: `done` (tasks finished on it, the
---day in the name of the Backlog file) and `created` (tasks whose `created` is that day, open or finished). A week
---is named by its Monday: its level is the one of its last day in the window, `done` and `created` are its sums.
---`area` (an area or an area group) narrows all of it. The series lies outside the revision, as in `tasks.finished`.
---@param params? { area?: string, since?: string, until?: string, resolution?: string }
---@param opts? { root?: string, today?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.history(params, opts)
  params = params or {}
  opts = opts or {}
  local resolution = params.resolution or "day"
  if resolution ~= "day" and resolution ~= "week" then
    return nil,
      { code = "invalid_argument", message = "resolution must be day or week", retryable = false }
  end
  local since, until_, werr = day_window(params, opts, resolution)
  if not since then
    return nil, werr
  end
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  return fsio.read_scope(function()
    local area_set, aerr = area_set_of(root, params.area)
    if aerr then
      return nil, aerr
    end
    local incomplete = {}
    -- what the files say about every day: finished (the date in the name), created (the `created:` line)
    local done, created = {}, {}
    local function count(into, day)
      if model.is_date(day) and day >= since and day <= until_ then
        into[day] = (into[day] or 0) + 1
      end
    end
    local open, finished = window_files(root, area_set, incomplete)
    for _, t in ipairs(open) do
      count(created, t.created)
    end
    for _, entry in ipairs(finished) do
      count(created, entry.task.created)
      count(done, entry.done)
    end
    -- the events need the whole vault (a stage is done only when no area has an open task of it)
    local all_open, all_finished = open, finished
    if area_set ~= nil then
      -- a file of another area that cannot be read can make a stage look done: it is named too
      local unread = {}
      all_open, all_finished = window_files(root, nil, unread)
      for _, e in ipairs(unread) do
        if not vim.list_contains(incomplete, e) then
          incomplete[#incomplete + 1] = e
        end
      end
    end
    local events = require("tasks_nvim.history_events").collect({
      root = root,
      open = all_open,
      finished = all_finished,
      since = since,
      ["until"] = until_,
      areas = area_set,
    })
    for i, event in ipairs(events) do
      events[i] = json.object(event)
    end
    local read = history.read(root)
    local levels = history.levels(read.rows, since, until_, area_set)
    for _, p in ipairs(read.problems) do
      incomplete[#incomplete + 1] = p
    end

    local points, by_key = {}, {}
    ---@type string|nil
    local day = since
    while day and day <= until_ do
      local key = resolution == "week" and week_start(day) or day
      local point = by_key[key]
      if not point then
        point = { day = key, recorded = false, done = 0, created = 0 }
        by_key[key] = point
        points[#points + 1] = point
      end
      point.recorded = point.recorded or levels.days[day] == true
      point.done = point.done + (done[day] or 0)
      point.created = point.created + (created[day] or 0)
      local level = levels.by_day[day]
      if level then
        point.open = level.open
        point.by_status = json.object(vim.deepcopy(level.status))
        point.by_state = json.object(vim.deepcopy(level.state))
        if level.dims then
          for _, d in ipairs(history.DIMENSIONS) do
            point[d.key] = json.object(vim.deepcopy(level.dims[d.key]))
          end
        end
        point.with_effort = level.with_effort
        point.with_value = level.with_value
        point.effort_days = days_sum(level.days)
        point.value = level.value
      end
      day = model.add_days(day, 1)
    end
    for i, point in ipairs(points) do
      points[i] = json.object(point)
    end

    local doc = M.head("tasks.history", root)
    doc.since = since
    doc["until"] = until_
    doc.resolution = resolution
    doc.area = params.area
    doc.first = levels.first
    doc.last = levels.last
    doc.points = json.memo(points)
    doc.events = events
    doc.incomplete = incomplete
    return seal(doc, nil), nil
  end)
end

---A row of `tasks.activity` as the document writes it.
---@param r Tasks.ActivityRow
---@return table
local function activity_row(r)
  return json.object({
    start = r.start,
    ["end"] = r["end"],
    created = r.created,
    finished = r.finished,
    finished_all = r.finished_all,
    balance = r.balance,
    ratio = r.ratio,
    effort_days_done = r.effort_days_done,
    done_without_effort = r.done_without_effort,
    effort_days_new = r.effort_days_new,
    new_without_effort = r.new_without_effort,
    commits = r.commits,
    lead_days = json.object({
      count = r.lead_days.count,
      missing = r.lead_days.missing,
      median = r.lead_days.median,
      p90 = r.lead_days.p90,
    }),
  })
end

---What happened per day or week (capability `activity`, `tasks_nvim.activity`): tasks made (`created`, open or
---finished), tasks finished (the day in the name of the Backlog file), the balance, the effort of both and the lead
---time of the finished ones, one row per day or week of the window, oldest first, and the sum. The window is the one
---of `history` (default: the 90 days up to today; at most 800 rows). A Backlog file without a day in its name is
---counted under `undated` and in no row. Fetched once, the rows can be played back without asking again.
---With `by = "session"` (capability `activity_sessions`, `tasks_nvim.activity_sessions`) `sessions` holds the runs of
---commits of the vault with at most `gap` minutes of pause (30 to 240, default 60) and `rows` is empty; `total` stays
---the sum of the window from the files. Without a readable history `unavailable` names why. A session names the tasks it
---made and finished (`created_ids`, `finished_ids`, capability `activity_session_ids`).
---`commits` (capability `activity_commits`): the commits of the vault per row and in `total`, by the day of each commit.
---With `by = "session"` `total` has them anyway; for days and weeks they are asked for, as they cost a `git log`.
---`commit_times` (capability `activity_extra_commits`, `by = "session"` only): commit times of the caller, epoch
---seconds, of the code repositories say. They count in `sessions` and `total.commits` like commits of the vault, but
---name no task, and `area` does not narrow them: the caller hands in those that belong to what it asks for.
---@param params? { area?: string, since?: string, until?: string, by?: string, gap?: integer, commits?: boolean, commit_times?: integer[] }
---@param opts? { root?: string, today?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.activity(params, opts)
  params = params or {}
  opts = opts or {}
  local by = params.by or "day"
  if by ~= "day" and by ~= "week" and by ~= "session" then
    return nil,
      { code = "invalid_argument", message = "by must be day, week or session", retryable = false }
  end
  local sessions = require("tasks_nvim.activity_sessions")
  local gap = params.gap
  if
    gap ~= nil
    and (
      by ~= "session"
      or type(gap) ~= "number"
      or gap % 1 ~= 0
      or gap < sessions.GAP_MIN
      or gap > sessions.GAP_MAX
    )
  then
    return nil,
      {
        code = "invalid_argument",
        message = ("gap is for by=session: whole minutes, %d to %d"):format(
          sessions.GAP_MIN,
          sessions.GAP_MAX
        ),
        retryable = false,
      }
  end
  local times = params.commit_times
  if times ~= nil then
    local bad = by ~= "session" or type(times) ~= "table" or #times > sessions.MAX_COMMITS
    for _, at in ipairs(bad and {} or times) do
      if type(at) ~= "number" or at % 1 ~= 0 or at < 0 or at > sessions.MAX_TIME then
        bad = true
        break
      end
    end
    if bad then
      return nil,
        {
          code = "invalid_argument",
          message = ("commit_times is for by=session: at most %d times in epoch seconds"):format(
            sessions.MAX_COMMITS
          ),
          retryable = false,
        }
    end
  end
  local on, on_err = machine_set(params.machine)
  if on and by == "session" then
    on_err = {
      code = "invalid_argument",
      message = "machine is not for by=session: a commit of the vault names no machine",
      retryable = false,
    }
  end
  if on_err then
    return nil, on_err
  end
  local since, until_, werr = day_window(params, opts, by == "week" and "week" or "day")
  if not since then
    return nil, werr
  end
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  return fsio.read_scope(function()
    local area_set, aerr = area_set_of(root, params.area)
    if aerr then
      return nil, aerr
    end
    local incomplete = {}
    local open, finished = window_files(root, area_set, incomplete)
    local made, done, undated = {}, {}, 0
    for _, t in ipairs(open) do
      if model.is_date(t.created) then
        made[#made + 1] = { created = t.created, effort = t.effort }
      end
    end
    for _, entry in ipairs(finished) do
      local t = entry.task
      if model.is_date(t.created) then
        made[#made + 1] = { created = t.created, effort = t.effort }
      end
      if entry.done == nil then
        undated = undated + 1
      else
        done[#done + 1] = {
          done = entry.done,
          created = t.created,
          effort = t.effort,
          other = on ~= nil and not machines.matches(t, on),
        }
      end
    end
    local result = activity.rows({
      since = since,
      ["until"] = until_,
      by = by == "week" and "week" or "day",
      made = made,
      finished = done,
      narrowed = on ~= nil,
    })
    local doc = M.head("tasks.activity", root)
    doc.since = since
    doc["until"] = until_
    doc.by = by
    doc.area = params.area
    local rows = by == "session" and {} or result.rows
    if by == "session" or params.commits then
      -- which files a commit touched is needed for the sessions and for an area, not to count
      local commits, info =
        sessions.read(root, since, { times_only = by ~= "session" and area_set == nil })
      doc.truncated = commits ~= nil and info
      local extra = times and sessions.extra(times, since)
      if commits then
        sessions.by_rows(commits, vim.list_extend({ result.total }, rows), area_set, extra)
      else
        doc.unavailable = info
      end
      if by == "session" then
        doc.gap = gap or sessions.GAP_DEFAULT
        local list = commits
            and sessions.group(
              commits,
              { gap = doc.gap, since = since, ["until"] = until_, areas = area_set, extra = extra }
            )
          or {}
        doc.sessions = json.memo(vim.tbl_map(json.object, list))
      end
    end
    doc.rows = json.memo(vim.tbl_map(activity_row, rows))
    doc.total = activity_row(result.total)
    doc.undated = undated
    doc.incomplete = incomplete
    return seal(doc, nil), nil
  end)
end

---What each machine did and does (`tasks_nvim.machines`, capability `machines`): the finished tasks of the window that
---count for it, per day and area, the last one of all days, and the valid claims of open tasks it works on. A machine is
---listed as soon as a task or a claim names it. `claims_shared` says whether claims of other clones can be among them
---at all (`claims.json`); the document asks nobody (`claims_refresh` does). It carries names, never an address.
---@param params? { area?: string, since?: string, until?: string }
---@param opts? { root?: string, today?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.machines(params, opts)
  params = params or {}
  opts = opts or {}
  local since, until_, werr = day_window(params, opts, "day")
  if not since then
    return nil, werr
  end
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  return fsio.read_scope(function()
    local area_set, aerr = area_set_of(root, params.area)
    if aerr then
      return nil, aerr
    end
    local incomplete, undated = {}, 0
    local open, finished = window_files(root, area_set, incomplete)
    for _, entry in ipairs(finished) do
      undated = undated + (entry.done == nil and 1 or 0)
    end
    local held = require("tasks_nvim.claims").valid(root)
    local titles, claims = {}, {}
    for _, t in ipairs(open) do
      titles[t.id] = t.title
      claims[t.id] = held[t.id]
    end
    local sum = machines.summary({
      since = since,
      ["until"] = until_,
      finished = finished,
      claims = claims,
      here = machines.here(),
    })
    local function row(s)
      return json.object({
        name = s.name,
        here = s.here,
        finished = s.finished,
        by_finish = s.by_finish,
        closed = s.closed,
        days = json.memo(vim.tbl_map(json.object, s.days)),
        areas = json.memo(vim.tbl_map(json.object, s.areas)),
        last = s.last and json.object(s.last) or nil,
        claims = json.memo(vim.tbl_map(function(c)
          return json.object({
            id = c.id,
            title = titles[c.id],
            by = c.claim.by,
            since = c.claim.since,
            ["until"] = c.claim.until_,
            session_title = c.claim.session and c.claim.session.title or nil,
          })
        end, s.claims)),
      })
    end
    local doc = M.head("tasks.machines", root)
    doc.since = since
    doc["until"] = until_
    doc.area = params.area
    doc.total = sum.total
    doc.claims_shared = require("tasks_nvim.claim_refs").enabled(root) == true
    doc.machines = json.memo(vim.tbl_map(row, sum.machines))
    doc.unknown = row(sum.unknown)
    doc.undated = undated
    doc.incomplete = incomplete
    return seal(doc, nil), nil
  end)
end

---Where the areas hang together: the links between the open tasks of different areas (`blocked_by`, `after`, a ref that
---names another area, a plan whose open tasks lie in several areas), by pair of areas with the edges, and for every
---task that touches two or more areas the areas it touches. The same `rev` as the snapshot of the same vault.
---@param opts? { root?: string, view?: Tasks.ContractView }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.links(opts)
  local view, err = opts and opts.view or nil, nil
  if not view then
    view, err = M.view(opts)
  end
  if not view then
    return nil, err
  end
  local names = vim.tbl_map(function(a)
    return a.name
  end, vault.areas(view.root))
  local result = links.compute(view.open, names)
  local entries = vim.tbl_map(function(t)
    return { id = t.id, etag = t.etag or etag_of(t.path) }
  end, view.open)
  local doc = M.head("tasks.links", view.root)
  doc.edge_count = result.edge_count
  doc.truncated = result.truncated
  doc.pairs = vim.tbl_map(function(p)
    local kinds = {}
    for kind, n in pairs(p.kinds) do
      kinds[kind] = n
    end
    return json.object({
      a = p.a,
      b = p.b,
      count = p.count,
      kinds = json.object(kinds),
      edges = vim.tbl_map(function(e)
        return json.object({
          from = e.from,
          from_area = e.from_area,
          to_area = e.to_area,
          kind = e.kind,
          to = e.to,
          ref = e.ref and clip(e.ref, M.LIMITS.title) or nil,
        })
      end, p.edges),
    })
  end, result.pairs)
  doc.tasks = vim.tbl_map(function(t)
    return json.object({ id = t.id, areas = t.areas })
  end, result.tasks)
  doc.incomplete = view.errors
  return seal(doc, rev_of(view, entries)), nil
end

---How many values of a field that comes from the vault (tags, plans, phases) a grouping lists.
local GROUPING_VALUES_MAX = 200

---The distinct values a function names over the open tasks, sorted, cut at `LIMITS.grouping_values`.
---@param tasks table[]
---@param pick fun(t: table): string|string[]|nil
---@return string[] values
---@return boolean truncated
local function grouping_values(tasks, pick)
  local seen, values = {}, {}
  for _, t in ipairs(tasks) do
    local got = pick(t)
    if type(got) == "string" then
      got = { got }
    end
    for _, v in ipairs(got or {}) do
      -- A value that is too long is left out, not cut: a cut tag would be another tag, and a reader that writes the value
      -- of a group would write that one. The reader meets the long one on the task and shows a group of its own for it.
      if
        type(v) == "string"
        and v ~= ""
        and not seen[v]
        and vim.fn.strchars(v) <= M.LIMITS.title
      then
        seen[v] = true
        values[#values + 1] = v
      end
    end
  end
  table.sort(values)
  if #values > GROUPING_VALUES_MAX then
    return vim.list_slice(values, 1, GROUPING_VALUES_MAX), true
  end
  return values, false
end

---The fields the open tasks can be grouped by, with the values each can have and how a reader writes it. A reader that
---draws groups (columns, a grouped list, a matrix) and lets a task be dragged from one group to another asks this, so
---that the page names no field and no value itself: `status`, `prio`, `actor`, `kind`, `effort`, `value` come from the
---model, `tags`, `plan` and `phase` from the open tasks, `area` from the vault; `state` and `cross` are derived and cannot be
---written (`cross`: `several` for a task `tasks.links` names among the tasks that touch two or more areas, else `one`).
---`mode` says which operation writes it (`set` for a field of the file, `tags` for the list of tags - leaving one and
---taking another is one `set` of the whole list - and `move_area` for the area); a field without `mode` is read only.
---The same `rev` as the snapshot of the same vault.
---@param opts? { root?: string, view?: Tasks.ContractView }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.groupings(opts)
  local view, err = opts and opts.view or nil, nil
  if not view then
    view, err = M.view(opts)
  end
  if not view then
    return nil, err
  end
  local fields = {}
  ---@param name string
  ---@param values string[]|number[]
  ---@param mode? "set"|"tags"|"move_area"
  ---@param extra? table
  local function add(name, values, mode, extra)
    local item = { field = name, values = {}, truncated = false, writable = mode ~= nil }
    local numeric = type(values[1]) == "number"
    for _, v in ipairs(values) do
      item.values[#item.values + 1] = tostring(v)
    end
    item.value_type = numeric and "number" or "string"
    item.mode = mode
    for k, v in pairs(extra or {}) do
      item[k] = v
    end
    item.values = json.memo(item.values)
    fields[#fields + 1] = json.object(item)
  end
  add("status", model.OPEN_STATUSES, "set")
  add("prio", model.PRIOS, "set")
  add("actor", model.ACTORS, "set")
  add("kind", model.KINDS, "set")
  add("effort", model.EFFORTS, "set")
  add("value", model.VALUES, "set")
  add("outcome", model.OUTCOMES, "set")
  local tags, tags_cut = grouping_values(view.open, function(t)
    return t.tags
  end)
  add("tags", tags, "tags", { truncated = tags_cut, multi = true })
  local plans, plans_cut = grouping_values(view.open, function(t)
    return t.plan
  end)
  add("plan", plans, "set", { truncated = plans_cut })
  local phases, phases_cut = grouping_values(view.open, function(t)
    return t.phase
  end)
  add("phase", phases, "set", { truncated = phases_cut })
  -- the plans the open tasks play into: a task stands in each group, one `set` writes the whole list (capability
  -- `touches`)
  local touched, touched_cut = grouping_values(view.open, function(t)
    return t.touches
  end)
  add("touches", touched, "set", { truncated = touched_cut, multi = true })
  -- derived: a task stands in the project of its plan, or in its own (`projects.project_of`); read only
  local plan_projects = require("tasks_nvim.projects").plan_projects(view.files)
  local project_ids, projects_cut = grouping_values(view.open, function(t)
    return require("tasks_nvim.projects").project_of(t, plan_projects)
  end)
  add("project", project_ids, nil, { truncated = projects_cut })
  local areas = vim.tbl_map(function(a)
    return a.name
  end, vault.areas(view.root))
  table.sort(areas)
  add("area", areas, "move_area")
  add("state", { "ready", "decision", "waiting", "stuck", "freed", "parked", "unknown" }, nil)
  -- Whether a task connects areas: the reader takes it from `tasks.links` (its `tasks`), which says it for this state.
  add("cross", { "several", "one" }, nil)
  local entries = vim.tbl_map(function(t)
    return { id = t.id, etag = t.etag or etag_of(t.path) }
  end, view.open)
  local doc = M.head("tasks.groupings", view.root)
  doc.fields = json.memo(fields)
  return seal(doc, rev_of(view, entries)), nil
end

---The saved views of the tasks, from the vault (`tasks_nvim.views`): each with its selection, its grouping and how it is
---drawn, and the version tag of its file (`etag`, what a change is made on). A file that cannot be read as a view is no
---view but a line in `problems` (its id, its file, the engine's words). The `rev` is that of the views, not of the tasks:
---a view changes when its file does.
---@param opts? { root?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.views(opts)
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  local views = require("tasks_nvim.views")
  local list, problems = views.all(root)
  -- The rev of what was read (the same lines as `views_rev`): a file changed after the read must not stand in it, or a
  -- reader would take this list for the newer state.
  local lines, items = {}, {}
  for _, v in ipairs(list) do
    lines[#lines + 1] = v.id .. "\t" .. v.etag
    local select = {}
    for _, s in ipairs(views.SELECT) do
      select[s.name] = json.memo(vim.deepcopy(v.select[s.name]))
    end
    select.query = v.select.query
    items[#items + 1] = json.object({
      id = v.id,
      area = v.area,
      title = clip(v.title, M.LIMITS.title),
      display = v.display,
      group_by = v.group_by,
      group_by2 = v.group_by2,
      collapsed = json.memo(vim.deepcopy(v.collapsed)),
      select = json.object(select),
      etag = v.etag,
      created = v.created,
      updated = v.updated,
    })
  end
  local notes = {}
  for _, p in ipairs(problems) do
    lines[#lines + 1] = p.id .. "\t" .. (p.etag or "")
    notes[#notes + 1] =
      json.object({ id = p.id, file = p.file, message = clip(redact(root, p.message), 600) })
  end
  local doc = M.head("tasks.views", root)
  doc.views = json.memo(items)
  doc.problems = json.memo(notes)
  return seal(doc, builder.rev_of(lines)), nil
end

---What finishing a task would do, written down: the target, the README row, the steps, the plan it closes, the
---tasks it frees, the `etag` of the file that was read and a `confirm` token for exactly that version. Nothing is
---written; `done` in `tasks-ops/1` needs the token.
---@param id string
---@param opts? { root?: string, today?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.done_preview(id, opts)
  opts = opts or {}
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  local pv, err, info = done_flow.preview(id, {
    root = root,
    today = opts.today,
    outcome = opts.outcome,
    outcome_reason = opts.outcome_reason,
    by = opts.by,
  })
  if not pv then
    return nil, error_codes.classify(err, info, { patterns = M.ERROR_PATTERNS })
  end
  local doc = M.head("tasks.donepreview", root)
  doc.id = pv.id
  if pv.already then
    doc.already = true
    doc.to = relative(root, pv.to) or vim.fs.basename(pv.to)
    return seal(doc, nil), nil
  end
  doc.area = pv.area
  doc.bucket = pv.bucket
  doc.from = relative(root, pv.from) or vim.fs.basename(pv.from)
  doc.to = relative(root, pv.to) or vim.fs.basename(pv.to)
  doc.resumed = pv.resumed == true
  doc.steps_ticked = pv.steps_ticked or 0
  doc.outcome = pv.outcome
  doc.outcome_reason = pv.outcome_reason
  doc.readme = json.object({ state = pv.readme, row = pv.readme_row })
  doc.plan = pv.plan_id
  doc.closes_plan = pv.closes_plan
  doc.closes_project = pv.closes_project
  -- capability `path_plan`: the learning paths that plan leaves open
  doc.paths_open = pv.paths_open
  doc.next_round = pv.next_round and json.object({ due = pv.next_round.due }) or nil
  -- capability `repeat_steps`: the last round of a ladder starts none
  doc.ends_routine = pv.ends_routine == true or nil
  -- capability `done_preview_routines`: the routines that wait for this task (`repeat_after`) and that `done` starts
  local starts = {}
  for _, r in ipairs(pv.starts_routines or {}) do
    starts[#starts + 1] = json.object({ id = r.id, after = r.after })
  end
  doc.starts_routines = json.memo(starts)
  doc.freed = vim.list_slice(pv.freed, 1)
  doc.etag = pv.etag
  doc.confirm = pv.confirm
  return seal(doc, nil), nil
end

-- ── meetings ─────────────────────────────────────────────────────────────────

---@param msg string
---@return Tasks.ContractError
local function bad_argument(msg)
  return { code = "invalid_argument", message = msg, retryable = false }
end

---A meeting as the documents carry it (`tasks.meetings` items, `tasks.meeting`): the fields that are valid, the
---derived ones (`starts_at`, `ends_at`, `online_service`, counts of the sections) and the problems of a broken file.
---Nothing that changes with the day: whether a meeting is past is for the reader to say.
---@param root string
---@param m Tasks.Meeting
---@return table
local function meeting_entry(root, m)
  local present, ticked_followups = 0, 0
  for _, p in ipairs(m.participants) do
    if p.present then
      present = present + 1
    end
  end
  for _, f in ipairs(m.followups) do
    if f.ticked then
      ticked_followups = ticked_followups + 1
    end
  end
  local ticked_agenda = 0
  for _, a in ipairs(m.agenda) do
    if a.ticked then
      ticked_agenda = ticked_agenda + 1
    end
  end
  local entry = {
    id = m.id,
    area = m.area,
    slug = m.slug,
    title = m.title,
    status = m.status,
    date = m.date,
    time = m.time,
    ["end"] = m.end_time,
    duration_min = m.duration_min,
    starts_at = m.start,
    ends_at = m.ends,
    tz = m.tz,
    location = m.location,
    online = m.online,
    online_service = m.online_service,
    tasks = vim.list_slice(m.tasks, 1),
    notify = vim.tbl_map(function(n)
      return json.object({
        spec = n.spec,
        before_min = n.before_min,
        days_before = n.days_before,
        at = n.at,
      })
    end, m.notify),
    -- only when the file names `notify`: then an empty `notify` means no notice (capability `meetings`)
    notify_set = m.notify_set or nil,
    notify_to = #m.notify_to > 0 and vim.list_slice(m.notify_to, 1) or nil,
    -- `image` is the old name of `cover`, kept for the readers of before (capability `icon`)
    image = m.cover,
    cover = m.cover,
    icon = M.icon_entry(m.icon),
    tags = vim.list_slice(m.tags, 1),
    recording = m.recording,
    -- the files of the call: an address or a file of the meeting folder (capability `meeting_call_files`)
    transcript = m.transcript,
    has_recap = m.recap ~= nil,
    -- `overlap: ok` as the file writes it (capability `meeting_overlap_ok`)
    overlap = m.overlap_ok and "ok" or nil,
    -- the outside appointment it was taken over from (capability `meeting_source`)
    source = m.source,
    created = m.created,
    updated = m.updated,
    summary = clip(m.summary or "", M.LIMITS.summary),
    participants = json.object({ total = #m.participants, present = present }),
    agenda = json.object({ total = #m.agenda, ticked = ticked_agenda }),
    followups = json.object({ total = #m.followups, ticked = ticked_followups }),
    -- a series and its occurrences (capability `meeting_series`)
    ["repeat"] = m.repeat_every,
    repeat_until = m.repeat_until,
    except = (m.except and #m.except > 0) and vim.list_slice(m.except, 1) or nil,
    series = m.series,
    occurrence = m.occurrence,
    virtual = m.virtual or nil,
    has_result = m.has_result,
    has_decisions = m.has_decisions,
    has_protocol = m.has_protocol,
    file = relative(root, m.path) or vim.fs.basename(m.path),
    etag = m.etag,
    valid = m.valid,
    problems = {},
  }
  -- only beside a valid date (`a and false or nil` would drop a false)
  if m.date then
    entry.all_day = m.all_day == true
  end
  for i, msg in ipairs(m.errors) do
    entry.problems[#entry.problems + 1] =
      { code = m.error_codes[i] or "invalid", msg = redact(root, msg) }
  end
  if m.folder then
    entry.folder = true
    local assets, truncated = require("tasks_nvim.plans").assets(m, M.LIMITS.list_items)
    entry.assets = assets
    entry.assets_truncated = truncated or nil
  end
  return entry
end

---The default window of `meetings`: the 30 days before `today` and the 90 after.
M.MEETINGS_BEFORE, M.MEETINGS_AFTER = 30, 90

---`tasks.meetings`: the meetings whose days touch the window `since`..`until` (both included; default 30 days back,
---90 ahead of `today`), the earliest first, a page of them. `area` (an area or a group), `status` (list) and `task`
---(the meetings that name it) narrow it. A meeting without a valid date is in no window: it is counted in `undated`
---(it is listed in `check`). The revision is over the meetings listed.
---@param params? table
---@param opts? { root?: string, today?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.meetings(params, opts)
  params = params or {}
  local limit = params.limit or M.LIMITS.list_items
  local offset = params.offset or 0
  if
    type(limit) ~= "number"
    or limit < 1
    or limit > M.LIMITS.list_items
    or limit ~= math.floor(limit)
  then
    return nil, bad_argument(("limit must be 1..%d"):format(M.LIMITS.list_items))
  end
  if type(offset) ~= "number" or offset < 0 or offset ~= math.floor(offset) then
    return nil, bad_argument("offset must be a whole number of 0 or more")
  end
  for _, name in ipairs({ "since", "until" }) do
    if params[name] ~= nil and not model.is_date(params[name]) then
      return nil, bad_argument(name .. " must be a day, YYYY-MM-DD")
    end
  end
  for _, s in ipairs(params.status or {}) do
    if not vim.tbl_contains(meetings.STATUSES, s) then
      return nil,
        bad_argument(
          ("unknown meeting status '%s' (expected %s)"):format(
            tostring(s),
            table.concat(meetings.STATUSES, ", ")
          )
        )
    end
  end
  if params.task ~= nil and not select(2, vault.parse_id(params.task)) then
    return nil, bad_argument("task: expected <area>/<slug>")
  end
  local today = opts and opts.today or model.today()
  local since = params.since or model.add_days(today, -M.MEETINGS_BEFORE)
  local until_ = params["until"] or model.add_days(today, M.MEETINGS_AFTER)
  if since > until_ then
    return nil, bad_argument("since is after until")
  end
  return fsio.read_scope(function()
    local root, rerr = vault.root(opts)
    if not root then
      return nil, rerr
    end
    local area_set
    if params.area ~= nil then
      local scope = vault.area_scope(root, params.area)
      if not scope then
        return nil,
          {
            code = "not_found",
            message = "unknown area: " .. tostring(params.area),
            retryable = false,
          }
      end
      area_set = scope.set
    end
    local statuses
    if params.status and #params.status > 0 then
      statuses = {}
      for _, s in ipairs(params.status) do
        statuses[s] = true
      end
    end
    local all, errors = meetings.all({ root = root })
    -- a series is shown as its occurrences in the window (capability `meeting_series`)
    local expanded, notes = meetings.expand(root, all or {}, since, until_)
    local matching, undated = {}, 0
    for _, m in ipairs(expanded) do
      local wanted = (area_set == nil or area_set[m.area])
        and (statuses == nil or (m.status ~= nil and statuses[m.status]))
        and (params.task == nil or vim.tbl_contains(m.tasks, params.task))
      if wanted then
        if not m.date then
          undated = undated + 1
        else
          -- the days of the meeting touch the window: it begins on or before `until` and ends on or after `since`
          local last_day = (m.ends or m.date):sub(1, 10)
          if m.date <= until_ and last_day >= since then
            matching[#matching + 1] = m
          end
        end
      end
    end
    table.sort(matching, meetings.less)
    local doc = M.head("tasks.meetings", root)
    doc.since, doc["until"] = since, until_
    doc.area = params.area
    doc.task = params.task
    doc.total = #matching
    doc.offset = offset
    doc.limit = limit
    doc.undated = undated
    local items, lines = {}, {}
    for i = offset + 1, math.min(#matching, offset + limit) do
      local m = matching[i]
      items[#items + 1] = meeting_entry(root, m)
      lines[#lines + 1] = m.id .. "\t" .. (m.etag or "")
    end
    doc.items = items
    if offset + limit < #matching then
      doc.next_offset = offset + limit
    end
    local incomplete =
      vim.list_extend(vim.list_slice(type(errors) == "table" and errors or {}, 1), notes)
    doc.incomplete = vim.tbl_map(function(e)
      return redact(root, tostring(e))
    end, incomplete)
    return seal(doc, builder.rev_of(lines)), nil
  end)
end

---`tasks.meeting_bodies` (capability `meeting_bodies`): the text of every meeting file, for a reader that searches it, by
---id and a page at a time like `bodies` (the page ends early when it holds `BODIES_PAGE_BYTES`). An item has what a hit
---shows (`title`, `date`), the text after the frontmatter (cut to `LIMITS.body_bytes`) and where the transcript of the
---call is (`file`, `folder`, `transcript`; capability `meeting_call_files`): the engine reads no transcript. A computed
---occurrence of a series has no file and no text of its own. The revision is over all meetings.
---@param params? { offset?: integer, limit?: integer }
---@param opts? { root?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.meeting_bodies(params, opts)
  params = params or {}
  local limit = params.limit or M.BODIES_MAX_ITEMS
  local offset = params.offset or 0
  if
    type(limit) ~= "number"
    or limit < 1
    or limit > M.BODIES_MAX_ITEMS
    or limit ~= math.floor(limit)
  then
    return nil, bad_argument(("limit must be 1..%d"):format(M.BODIES_MAX_ITEMS))
  end
  if type(offset) ~= "number" or offset < 0 or offset ~= math.floor(offset) then
    return nil, bad_argument("offset must be a whole number of 0 or more")
  end
  return fsio.read_scope(function()
    local root, rerr = vault.root(opts)
    if not root then
      return nil, rerr
    end
    local all, errors = meetings.all({ root = root })
    -- a file that cannot be read has no version tag: it is not an item (the contract wants a tag)
    local list = vim.tbl_filter(function(m)
      return m.etag ~= nil
    end, all or {})
    table.sort(list, function(a, b)
      return a.id < b.id
    end)
    local items, lines, bytes, last = {}, {}, 0, offset
    for _, m in ipairs(list) do
      lines[#lines + 1] = m.id .. "\t" .. m.etag
    end
    for i = offset + 1, math.min(offset + limit, #list) do
      local m = list[i]
      local body = m.body or ""
      local truncated = #body > M.LIMITS.body_bytes
      if truncated then
        body = cut_text(body, M.LIMITS.body_bytes)
      end
      if #items > 0 and bytes + #body > M.BODIES_PAGE_BYTES then
        break
      end
      bytes = bytes + #body
      last = i
      items[#items + 1] = json.object({
        id = m.id,
        etag = m.etag,
        title = m.title,
        date = m.date,
        file = relative(root, m.path) or vim.fs.basename(m.path),
        folder = m.folder and true or nil,
        transcript = m.transcript,
        body = body,
        body_truncated = truncated,
      })
    end
    local doc = M.head("tasks.meeting_bodies", root)
    doc.total = #list
    doc.offset = offset
    doc.limit = limit
    doc.items = json.memo(items)
    if last < #list then
      doc.next_offset = last
    end
    doc.incomplete = vim.tbl_map(function(e)
      return redact(root, tostring(e))
    end, type(errors) == "table" and errors or {})
    return seal(doc, builder.rev_of(lines)), nil
  end)
end

---The most agenda proposals a meeting document carries.
M.AGENDA_PROPOSALS_MAX = 50

---What the agenda of a meeting could take from its tasks (capability `meeting_agenda_proposals`, concept 4.4): each
---open task the meeting names (its title), then each open question of that task (`<question> (<task title>)`), in
---the order of `tasks:`. A finished task proposes nothing; a text the agenda already has (trimmed) is left out. The
---front end lets the person choose and writes the chosen ones with `add_steps` (section `agenda`); nothing is written
---here.
---@param m Tasks.Meeting
---@param open table<string, Tasks.Task> the open tasks of `m.tasks`, by id
---@return table[]
local function agenda_proposals(m, open)
  local have = {}
  for _, a in ipairs(m.agenda or {}) do
    have[vim.trim(a.text)] = true
  end
  local out = {}
  local function add(entry)
    if #out < M.AGENDA_PROPOSALS_MAX and not have[entry.text] then
      have[entry.text] = true
      out[#out + 1] = json.object(entry)
    end
  end
  for _, task_id in ipairs(m.tasks or {}) do
    local t = open[task_id]
    if t and type(t.title) == "string" then
      local title = vim.trim(fsio.clean(t.title))
      add({ text = title, task = t.id, kind = "task" })
      for _, q in ipairs(t.questions and t.questions.items or {}) do
        if not q.answered then
          add({
            text = ("%s (%s)"):format(vim.trim(q.title), title),
            task = t.id,
            kind = "question",
            key = q.key,
          })
        end
      end
    end
  end
  return out
end

---`tasks.meeting`: one meeting with its body (cut at `body_bytes`) and the sections the engine reads: the agenda, the
---participants, the documents and the follow-ups; and what the agenda could take from the open tasks of the meeting
---(`agenda_proposals`).
---@param id string
---@param opts? { root?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.meeting(id, opts)
  local area, slug, perr = vault.parse_id(tostring(id))
  if not area or not slug then
    return nil, bad_argument(perr or "expected <area>/<slug>")
  end
  return fsio.read_scope(function()
    local root, rerr = vault.root(opts)
    if not root then
      return nil, rerr
    end
    -- an occurrence of a series without a file yet is read as it is computed (`virtual`)
    local m, err = meetings.find_any(id, { root = root })
    if not m then
      return nil, { code = "not_found", message = redact(root, tostring(err)), retryable = false }
    end
    local body = m.body or ""
    local truncated = #body > M.LIMITS.body_bytes
    if truncated then
      body = cut_text(body, M.LIMITS.body_bytes)
    end
    local doc = M.head("tasks.meeting", root)
    doc.meeting = meeting_entry(root, m)
    doc.body = body
    doc.body_truncated = truncated
    doc.agenda = vim.tbl_map(function(a)
      return json.object({ n = a.n, text = a.text, ticked = a.ticked })
    end, m.agenda)
    local idx = contacts.index((contacts.all({ root = root })) or {})
    doc.participants = vim.tbl_map(function(p)
      local contact, candidates = contacts.resolve(p, idx)
      return json.object({
        n = p.n,
        name = p.name,
        email = p.email,
        role = p.role,
        present = p.present,
        contact = contact,
        contact_candidates = candidates,
      })
    end, m.participants)
    doc.documents = vim.tbl_map(function(d)
      return json.object({ n = d.n, text = d.text, kind = d.kind, href = d.href })
    end, m.documents)
    doc.followups = vim.tbl_map(function(f)
      return json.object({ n = f.n, text = f.text, ticked = f.ticked, task = f.task })
    end, m.followups)
    -- `## Zusammenfassung` / `## Recap` as text (capability `meeting_call_files`); the body carries it too
    doc.recap = m.recap and clip(m.recap, M.LIMITS.body_bytes) or nil
    -- read from the task files: their etags are part of the revision, an answered question changes the document
    local open, lines = {}, { m.id .. "\t" .. (m.etag or "") }
    for _, task_id in ipairs(m.tasks or {}) do
      local t = scan.find(task_id, { root = root })
      open[task_id] = t
      lines[#lines + 1] = task_id .. "\t" .. (t and t.etag or "")
    end
    doc.agenda_proposals = agenda_proposals(m, open)
    return seal(doc, builder.rev_of(lines)), nil
  end)
end

-- ── contacts ─────────────────────────────────────────────────────────────────

---A message of a contact document: a path of this machine out (`redact`), a mail address and a phone number out
---(`contacts.scrub`): a contact is a third party, and a message is logged and sent on.
---@param root string
---@param msg string
---@return string
local function contact_message(root, msg)
  return contacts.scrub(redact(root, msg))
end

---A contact as the documents carry it (`tasks.contacts` items, `tasks.contact`).
---@param root string
---@param c Tasks.Contact
---@return table
local function contact_entry(root, c)
  local entry = {
    id = c.id,
    area = c.area,
    slug = c.slug,
    name = c.name,
    org = c.org,
    role = c.role,
    emails = vim.list_slice(c.emails, 1),
    phones = vim.list_slice(c.phones, 1),
    tz = c.tz,
    tags = vim.list_slice(c.tags, 1),
    summary = clip(c.summary or "", M.LIMITS.summary),
    created = c.created,
    updated = c.updated,
    file = relative(root, c.path) or vim.fs.basename(c.path),
    etag = c.etag,
    valid = c.valid,
    problems = {},
  }
  for i, msg in ipairs(c.errors) do
    entry.problems[#entry.problems + 1] =
      { code = c.error_codes[i] or "invalid", msg = contact_message(root, msg) }
  end
  if c.folder then
    entry.folder = true
    local assets, truncated = require("tasks_nvim.plans").assets(c, M.LIMITS.list_items)
    entry.assets = assets
    entry.assets_truncated = truncated or nil
  end
  return entry
end

---`tasks.contacts`: the contacts of the vault by name, one page. `area` (an area or a group), `tag` and `org` (the
---organisation, case does not matter) narrow it. The revision is over the contacts listed. Capability `contacts`.
---@param params? table
---@param opts? { root?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.contacts(params, opts)
  params = params or {}
  local limit = params.limit or M.LIMITS.list_items
  local offset = params.offset or 0
  if
    type(limit) ~= "number"
    or limit < 1
    or limit > M.LIMITS.list_items
    or limit ~= math.floor(limit)
  then
    return nil, bad_argument(("limit must be 1..%d"):format(M.LIMITS.list_items))
  end
  if type(offset) ~= "number" or offset < 0 or offset ~= math.floor(offset) then
    return nil, bad_argument("offset must be a whole number of 0 or more")
  end
  return fsio.read_scope(function()
    local root, rerr = vault.root(opts)
    if not root then
      return nil, rerr
    end
    local area_set
    if params.area ~= nil then
      local scope = vault.area_scope(root, params.area)
      if not scope then
        return nil,
          {
            code = "not_found",
            message = "unknown area: " .. contacts.scrub(fsio.clean(tostring(params.area))),
            retryable = false,
          }
      end
      area_set = scope.set
    end
    local org = type(params.org) == "string" and params.org:lower() or nil
    local all, errors = contacts.all({ root = root })
    local matching = {}
    for _, c in ipairs(all or {}) do
      if
        (area_set == nil or area_set[c.area])
        and (params.tag == nil or vim.tbl_contains(c.tags, params.tag))
        and (org == nil or (c.org or ""):lower() == org)
      then
        matching[#matching + 1] = c
      end
    end
    table.sort(matching, function(a, b)
      local an, bn = a.name:lower(), b.name:lower()
      if an ~= bn then
        return an < bn
      end
      return a.id < b.id
    end)
    local doc = M.head("tasks.contacts", root)
    doc.area, doc.tag, doc.org = params.area, params.tag, params.org
    doc.total = #matching
    doc.offset = offset
    doc.limit = limit
    local items, lines = {}, {}
    for i = offset + 1, math.min(#matching, offset + limit) do
      local c = matching[i]
      items[#items + 1] = contact_entry(root, c)
      lines[#lines + 1] = c.id .. "\t" .. (c.etag or "")
    end
    doc.items = items
    if offset + limit < #matching then
      doc.next_offset = offset + limit
    end
    doc.incomplete = vim.tbl_map(function(e)
      return contact_message(root, tostring(e))
    end, type(errors) == "table" and errors or {})
    return seal(doc, builder.rev_of(lines)), nil
  end)
end

---`tasks.contacts_export`: the valid contacts of the vault (or of an area or group, a tag, an organisation) as one vCard
---or CSV text, by id, as `tasks contacts export` writes it (`contacts_io.export`: a CSV cell that starts like a
---spreadsheet formula gets a `'`, unless `raw`). The text holds mail addresses and numbers: it is for the person to
---save, never to log. `skipped` has the ids of the contacts in scope that are left out because they are not valid
---(capability `contacts_export_skipped`). The revision is over the contacts written. Capability `contacts_export`.
---@param params table
---@param opts? { root?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.contacts_export(params, opts)
  local io_ = require("tasks_nvim.contacts_io")
  if params.format ~= "vcf" and params.format ~= "csv" then
    return nil, bad_argument("format must be vcf or csv")
  end
  if params.format ~= "vcf" and params.version ~= nil then
    return nil, bad_argument("version is for vcf")
  end
  if
    params.format ~= "csv" and (params.delimiter ~= nil or params.bom ~= nil or params.raw ~= nil)
  then
    return nil, bad_argument("delimiter, bom and raw are for csv")
  end
  return fsio.read_scope(function()
    local root, rerr = vault.root(opts)
    if not root then
      return nil, rerr
    end
    local area_set
    if params.area ~= nil then
      local scope = vault.area_scope(root, params.area)
      if not scope then
        return nil,
          {
            code = "not_found",
            message = "unknown area: " .. contacts.scrub(fsio.clean(tostring(params.area))),
            retryable = false,
          }
      end
      area_set = scope.set
    end
    local all, errors = contacts.all({ root = root })
    local in_scope = {}
    for _, c in ipairs(all or {}) do
      if area_set == nil or area_set[c.area] then
        in_scope[#in_scope + 1] = c
      end
    end
    local kept, skipped = io_.select(in_scope, { tag = params.tag, org = params.org })
    local text, xerr = io_.export(kept, {
      format = params.format,
      version = params.version,
      delimiter = params.delimiter,
      bom = params.bom == true,
      raw = params.raw == true,
    })
    if not text then
      return nil, bad_argument(tostring(xerr))
    end
    local doc = M.head("tasks.contacts_export", root)
    doc.format = params.format
    doc.area, doc.tag, doc.org = params.area, params.tag, params.org
    doc.count = #kept
    doc.skipped = skipped
    doc.text = text
    local lines = {}
    for _, c in ipairs(kept) do
      lines[#lines + 1] = c.id .. "\t" .. (c.etag or "")
    end
    doc.incomplete = vim.tbl_map(function(e)
      return contact_message(root, tostring(e))
    end, type(errors) == "table" and errors or {})
    return seal(doc, builder.rev_of(lines)), nil
  end)
end

-- ── calendar entries that are no meetings ───────────────────────────────────

---Count the open entries of `days` up to now (`time_entries.resolve_open`): today and now are the caller's
---(`opts.today`, `opts.time`) or this machine's, both from one reading of the clock; the zone of a day file's `tz` is not
---applied (the machine's clock counts, `check` says `time-open-tz`). The line a revision takes in while an open entry of today is in the
---window (its minutes change with the clock, not with a file), else nil.
---@param days Tasks.TimeDay[]
---@param opts? { today?: string, time?: string }
---@return string|nil
local function open_now(days, opts)
  -- one reading of the clock gives both: read apart, `today` could be the old day and `now` already 00:00
  local moment = os.time()
  local today = opts and opts.today or tostring(os.date("%Y-%m-%d", moment))
  local now = opts and opts.time or tostring(os.date("%H:%M", moment))
  require("tasks_nvim.time_entries").resolve_open(days, today, now)
  for _, day in ipairs(days) do
    for _, e in ipairs(day.entries) do
      if e.live then
        return "open\t" .. today .. "T" .. now
      end
    end
  end
  return nil
end

---What the types file of a vault (`time_types.load`) adds to the revision: nothing without one. Its content decides what
---the entries count, so a change of it is a change of the figures of days nobody touched, also one that breaks it.
---@param lines string[]
---@param own Tasks.TimeTypesFile
local function add_time_types_rev(lines, own)
  if own.digest then
    lines[#lines + 1] = "time-types\t" .. own.digest
  end
end

---`tasks.time_type_list`: the types and categories of the calendar entries of this vault, as every document of them lists
---them, and what the vault's own file (`time-types.json`) says itself (`own`), to change it with `time_type_set` and
---`time_category_set` on its version (`etag`, absent without a file). A file the engine cannot use or of which it
---leaves something out (`notes`, `incomplete`) has no `own`: it is not written before it is mended. Capability
---`time_type_list`, the operations `time_types_edit`.
---@param params? table
---@param opts? { root?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.time_type_list(params, opts)
  local _ = params
  return fsio.read_scope(function()
    local root, rerr = vault.root(opts)
    if not root then
      return nil, rerr
    end
    local te = require("tasks_nvim.time_entries")
    local file = require("tasks_nvim.time_types").load(root)
    local lines = {}
    add_time_types_rev(lines, file)
    local doc = M.head("tasks.time_type_list", root)
    doc.etag = file.etag
    doc.time_types = vim.tbl_map(json.object, te.type_list(nil, file.book))
    doc.time_categories = vim.tbl_map(json.object, file.book.categories)
    if not file.err and #file.notes == 0 then
      local data = file.data or {}
      local hidden = data.hidden or {}
      doc.own = json.object({
        types = vim.tbl_map(json.object, data.types or {}),
        categories = vim.tbl_map(json.object, data.categories or {}),
        hidden = json.object({
          types = vim.list_slice(hidden.types or {}, 1),
          categories = vim.list_slice(hidden.categories or {}, 1),
        }),
      })
    end
    doc.notes = vim.list_slice(file.notes, 1)
    doc.incomplete = { file.err }
    return seal(doc, builder.rev_of(lines)), nil
  end)
end

---`tasks.time_entries`: the calendar entries of a window of days (`since` to `until`, both given, at most
---`time_entries.MAX_DAYS` days), by day, then day-long first, then by beginning, then area. `area` (an area or a group),
---`type`, `tag` and `source` narrow it. `sums` has the minutes per day and type of the entries listed (a day-long entry
---counts as a day in `days`, not in `minutes`); `totals` the same per type over the window. A day file with a broken
---line is listed with its `problems` (the entries that could be read stay). The revision is over the day files read
---(and the minute of now while an open entry of today is in it). An open entry (`open`, capability
---`time_open_entries`) has no `end` and counts up to now on its day, nothing on another (`time_entries.resolve_open`);
---a sum that holds one of today (its minutes grow with the clock) says `open`. An entry with an open beginning
---(`open_start`, capability `time_open_start`) has no `start`, counts nothing and stands at its end; a sum that holds
---one, of any day, says `open_start`. `gaps` (capability `time_gaps`) are the
---uncovered stretches between the entries of a day (`time_entries.gaps`): over every entry of the area, whatever
---`type`, `tag` and `source` leave out of the items.
---`calendar = "study"` (capability `time_study`) reads the private study time (`<area>/STUDY/`) instead of the work time:
---the document says `calendar`, its ids name it, no type counts as work time or lowers the target (`time_types`), and it
---has no `gaps` (what lies between two hours of study is nothing left out). One read never holds both.
---Capability `time_entries`.
---@param params table
---@param opts? { root?: string }
---The attachments of a calendar entry, by its stable key `aid` (`time_assets.list`): `{ name, kind, link }` each, the
---link vault-relative. nil when the entry has no key or no file, so an entry without attachments reads as before
---(capability `time_assets`). Read from disk once per entry that has a key.
---@param root string
---@param day Tasks.TimeDay
---@param e Tasks.TimeEntry
---@return table[]|nil
local function time_entry_assets(root, day, e)
  if not e.aid then
    return nil
  end
  local list = require("tasks_nvim.time_assets").list(root, day.area, day.calendar, e.aid)
  if #list == 0 then
    return nil
  end
  local out = {}
  for _, a in ipairs(list) do
    out[#out + 1] = json.object(a)
  end
  return json.array(out)
end

---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.time_entries(params, opts)
  local te = require("tasks_nvim.time_entries")
  params = params or {}
  if not model.is_date(params.since) or not model.is_date(params["until"]) then
    return nil, bad_argument("since and until must be days (YYYY-MM-DD)")
  end
  if params.since > params["until"] then
    return nil, bad_argument("since is after until")
  end
  local span = model.days_between(params.since, params["until"])
  if span and span + 1 > te.MAX_DAYS then
    return nil, bad_argument(("a window holds %d days at most"):format(te.MAX_DAYS))
  end
  if params.calendar ~= nil and not te.is_calendar(params.calendar) then
    return nil, bad_argument("calendar must be one of " .. table.concat(te.CALENDARS, ", "))
  end
  local study = params.calendar == "study"
  return fsio.read_scope(function()
    local root, rerr = vault.root(opts)
    if not root then
      return nil, rerr
    end
    local own = require("tasks_nvim.time_types").load(root)
    if params.type ~= nil and not te.is_type(params.type, own.book) then
      return nil, bad_argument("type must be one of " .. table.concat(own.book.types, ", "))
    end
    local area_set
    if params.area ~= nil then
      local scope = vault.area_scope(root, params.area)
      if not scope then
        return nil,
          {
            code = "not_found",
            message = "unknown area: " .. tostring(params.area),
            retryable = false,
          }
      end
      area_set = scope.set
    end
    local days, errors = te.all({
      root = root,
      since = params.since,
      ["until"] = params["until"],
      areas = area_set,
      calendar = params.calendar,
    })
    local rows, lines, problems = {}, {}, {}
    local dated = {}
    local now_line = open_now(days or {}, opts)
    te.apply_priority(days or {}, own.book)
    if now_line then
      lines[#lines + 1] = now_line
    end
    add_time_types_rev(lines, own)
    for _, day in ipairs(days or {}) do
      lines[#lines + 1] = day.id .. "\t" .. (day.etag or "")
      for i, msg in ipairs(day.errors) do
        problems[#problems + 1] = json.object({
          id = day.id,
          file = relative(root, day.path) or vim.fs.basename(day.path),
          code = day.error_codes[i] or "invalid",
          msg = redact(root, msg),
        })
      end
      if model.is_date(day.date) then
        dated[#dated + 1] = day
        for _, e in ipairs(day.entries) do
          if
            (params.type == nil or e.type == params.type)
            and (params.tag == nil or vim.tbl_contains(e.tags, params.tag))
            and (params.source == nil or e.source == params.source)
          then
            rows[#rows + 1] = { day = day, e = e }
          end
        end
      end
    end
    table.sort(rows, function(a, b)
      if a.day.date ~= b.day.date then
        return a.day.date < b.day.date
      end
      if a.e.all_day ~= b.e.all_day then
        return a.e.all_day
      end
      local at, bt = te.known_time(a.e) or "", te.known_time(b.e) or ""
      if at ~= bt then
        return at < bt
      end
      if a.day.area ~= b.day.area then
        return a.day.area < b.day.area
      end
      return a.e.n < b.e.n
    end)
    local items, sums, totals, sum_at, total_at = {}, {}, {}, {}, {}
    local truncated = false
    for i, row in ipairs(rows) do
      local e, day = row.e, row.day
      -- the items stop at the limit; the sums go on over every entry of the window
      if i > te.MAX_ITEMS then
        truncated = true
      else
        items[#items + 1] = json.object({
          id = day.id .. "#" .. e.n,
          day = day.id,
          area = day.area,
          date = day.date,
          all_day = e.all_day,
          start = e.start,
          ["end"] = e["end"],
          open = e.open or nil,
          open_start = e.open_start or nil,
          minutes = e.minutes,
          counted = (not e.all_day) and e.counted or nil,
          covered = e.covered,
          type = e.type,
          reason = e.reason,
          title = e.title,
          tags = vim.list_slice(e.tags, 1),
          note = e.note ~= "" and e.note or nil,
          source = e.source,
          key = e.key,
          certainty = e.certainty,
          aid = e.aid,
          assets = time_entry_assets(root, day, e),
          path = e.path,
          project = e.project,
          case_kind = e.case_kind,
          case_flow = e.case_flow,
          edited = e.edited,
          tz = day.tz,
          etag = day.etag,
        })
      end
      local k = day.date .. "\t" .. e.type
      if not sum_at[k] then
        sum_at[k] = { date = day.date, type = e.type, minutes = 0, days = 0, count = 0 }
        sums[#sums + 1] = sum_at[k]
      end
      if not total_at[e.type] then
        total_at[e.type] = { type = e.type, minutes = 0, days = 0, count = 0 }
        totals[#totals + 1] = total_at[e.type]
      end
      for _, s in ipairs({ sum_at[k], total_at[e.type] }) do
        s.count = s.count + 1
        if e.live then
          s.open = true
        end
        if e.open_start then
          s.open_start = true
        end
        if e.all_day then
          s.days = s.days + 1
        else
          s.minutes = s.minutes + (e.counted or e.minutes)
        end
      end
    end
    table.sort(totals, function(a, b)
      return a.type < b.type
    end)
    local doc = M.head("tasks.time_entries", root)
    doc.since, doc["until"] = params.since, params["until"]
    doc.area, doc.type, doc.tag, doc.source = params.area, params.type, params.tag, params.source
    doc.calendar = study and "study" or nil
    doc.types = vim.list_slice(own.book.types, 1)
    doc.time_types = vim.tbl_map(json.object, te.type_list(params.calendar, own.book))
    doc.time_categories = vim.tbl_map(json.object, own.book.categories)
    doc.reasons = vim.list_slice(te.REASONS, 1)
    doc.truncated = truncated or nil
    doc.items = items
    doc.sums = vim.tbl_map(json.object, sums)
    doc.totals = vim.tbl_map(json.object, totals)
    doc.gaps = vim.tbl_map(json.object, study and {} or te.gaps(dated))
    doc.problems = problems
    doc.incomplete = vim.tbl_map(function(e)
      return redact(root, tostring(e))
    end, type(errors) == "table" and errors or {})
    doc.incomplete[#doc.incomplete + 1] = own.err
    return seal(doc, builder.rev_of(lines)), nil
  end)
end

---A sum by type of `time_stats` as the document carries it.
---@param s table
---@return table
local function time_sum(s)
  return json.object({
    type = s.type,
    reason = s.reason,
    minutes = s.minutes,
    days = s.days,
    count = s.count,
    open = s.open,
    open_start = s.open_start,
  })
end

---A category sum of `time_stats` as the document carries it.
---@param s table
---@return table
local function time_category_sum(s)
  return json.object({
    category = s.category,
    minutes = s.minutes,
    days = s.days,
    count = s.count,
    open = s.open,
    open_start = s.open_start,
  })
end

---A period row of `time_stats` (day, week, month, year) as the document carries it.
---@param r table
---@return table
local function time_period(r)
  return json.object({
    period = r.period,
    from = r.from,
    to = r.to,
    dates = r.dates,
    partial = r.partial,
    open = r.open,
    open_start = r.open_start,
    work = r.work,
    first = r.first,
    ["last"] = r["last"],
    by_type = vim.tbl_map(time_sum, r.by_type),
    by_category = vim.tbl_map(time_category_sum, r.by_category),
    all_day = r.all_day and vim.tbl_map(json.object, r.all_day) or nil,
  })
end

---`tasks.time_stats`: the figures of the calendar entries of a window of days (`since` to `until`, both given, at most
---`time_entries.MAX_DAYS` days; `area` an area or a group): the sums per day, ISO week, month and year by type (an
---absence by reason; a day-long entry counts as a day, never as minutes, and is named on its day), per tag (the
---entries without a tag in one row without `tag`), and the patterns over the weekdays and the quarter hours of the day.
---Every period of the window is a row, also without entries. A day file with a broken line counts with the entries it
---could read and is named in `problems`. An open entry counts up to now on its day (`time_entries.resolve_open`); the
---document, a period and a sum that hold one of today say `open` (capability `time_open_entries`). One with an open
---beginning counts no minute; what holds one says `open_start` (capability `time_open_start`). The rules:
---`tasks_nvim.time_stats`. Capability `time_stats`.
---@param params table
---@param opts? { root?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.time_stats(params, opts)
  local te = require("tasks_nvim.time_entries")
  local ts = require("tasks_nvim.time_stats")
  params = params or {}
  if not model.is_date(params.since) or not model.is_date(params["until"]) then
    return nil, bad_argument("since and until must be days (YYYY-MM-DD)")
  end
  if params.since > params["until"] then
    return nil, bad_argument("since is after until")
  end
  local span = model.days_between(params.since, params["until"])
  if span and span + 1 > te.MAX_DAYS then
    return nil, bad_argument(("a window holds %d days at most"):format(te.MAX_DAYS))
  end
  return fsio.read_scope(function()
    local root, rerr = vault.root(opts)
    if not root then
      return nil, rerr
    end
    local area_set
    if params.area ~= nil then
      local scope = vault.area_scope(root, params.area)
      if not scope then
        return nil,
          {
            code = "not_found",
            message = "unknown area: " .. tostring(params.area),
            retryable = false,
          }
      end
      area_set = scope.set
    end
    local days, errors =
      te.all({ root = root, since = params.since, ["until"] = params["until"], areas = area_set })
    local lines, problems = {}, {}
    local now_line = open_now(days or {}, opts)
    if now_line then
      lines[#lines + 1] = now_line
    end
    for _, day in ipairs(days or {}) do
      lines[#lines + 1] = day.id .. "\t" .. (day.etag or "")
      for i, msg in ipairs(day.errors) do
        problems[#problems + 1] = json.object({
          id = day.id,
          file = relative(root, day.path) or vim.fs.basename(day.path),
          code = day.error_codes[i] or "invalid",
          msg = redact(root, msg),
        })
      end
    end
    local own = require("tasks_nvim.time_types").load(root)
    add_time_types_rev(lines, own)
    local s = ts.build(days or {}, params.since, params["until"], own.book.types, own.book)
    local doc = M.head("tasks.time_stats", root)
    doc.since, doc["until"], doc.area = params.since, params["until"], params.area
    doc.types = vim.list_slice(own.book.types, 1)
    doc.time_types = vim.tbl_map(json.object, te.type_list(nil, own.book))
    doc.time_categories = vim.tbl_map(json.object, own.book.categories)
    doc.reasons = vim.list_slice(te.REASONS, 1)
    doc.zones = s.zones
    doc.open = s.open
    doc.open_start = s.open_start
    doc.totals = vim.tbl_map(time_sum, s.totals)
    doc.by_category = vim.tbl_map(time_category_sum, s.by_category)
    doc.days = vim.tbl_map(time_period, s.days)
    doc.weeks = vim.tbl_map(time_period, s.weeks)
    doc.months = vim.tbl_map(time_period, s.months)
    doc.years = vim.tbl_map(time_period, s.years)
    doc.tags = vim.tbl_map(function(r)
      return json.object({
        tag = r.tag,
        minutes = r.minutes,
        days = r.days,
        count = r.count,
        by_type = vim.tbl_map(time_sum, r.by_type),
      })
    end, s.tags)
    doc.tags_truncated = s.tags_truncated
    doc.projects = vim.tbl_map(function(r)
      return json.object({
        project = r.project,
        minutes = r.minutes,
        days = r.days,
        count = r.count,
        open = r.open,
        open_start = r.open_start,
        by_type = vim.tbl_map(time_sum, r.by_type),
      })
    end, s.projects)
    doc.cases = vim.tbl_map(function(r)
      return json.object({
        case_kind = r.case_kind,
        case_flow = r.case_flow,
        minutes = r.minutes,
        days = r.days,
        count = r.count,
        open = r.open,
        open_start = r.open_start,
      })
    end, s.cases)
    doc.weekdays = vim.tbl_map(function(r)
      return json.object({
        weekday = r.weekday,
        dates = r.dates,
        worked = r.worked,
        work = r.work,
        by_type = vim.tbl_map(time_sum, r.by_type),
      })
    end, s.weekdays)
    doc.quarters = vim.tbl_map(function(r)
      return json.object({
        slot = r.slot,
        start = r.start,
        first = r.first,
        ["last"] = r["last"],
        by_type = vim.tbl_map(time_sum, r.by_type),
      })
    end, s.quarters)
    doc.problems = problems
    doc.incomplete = vim.tbl_map(function(e)
      return redact(root, tostring(e))
    end, type(errors) == "table" and errors or {})
    doc.incomplete[#doc.incomplete + 1] = own.err
    return seal(doc, builder.rev_of(lines)), nil
  end)
end

---A row of `time_by_path` as the document carries it: the sums of the two calendars and their sum.
---@param r Tasks.TimeByPathRow
---@return table
local function path_time_row(r)
  return {
    work = json.object(r.work),
    study = json.object(r.study),
    total = json.object(r.total),
    overlap = r.overlap,
  }
end

---`tasks.time_by_path`: the recorded time per learning path over a window of days (`since` to `until`, both given, at
---most `time_entries.MAX_DAYS` days; `area` an area or a group, of the day files, not of the paths), and per point:
---from the work time (`work`), from the private study time (`study`) and the sum (`total`). The one read that holds both
---calendars, so it keeps them apart in every row; `time_stats` stays about the work time. The rules:
---`tasks_nvim.time_by_path`. A path says its `state`: `open`, `done` (its points are not looked up: its tree lies in the
---Backlog) or `missing`; a point the open path does not have says `missing`. The hours noted by hand (`{done_h=N}`) are
---not in here: `tasks.path` has them. The revision is over the day files read, the minute of now while an open entry of
---today is in the window, and what is said of the paths. Capability `time_by_path`.
---@param params table
---@param opts? { root?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.time_by_path(params, opts)
  local te = require("tasks_nvim.time_entries")
  params = params or {}
  if not model.is_date(params.since) or not model.is_date(params["until"]) then
    return nil, bad_argument("since and until must be days (YYYY-MM-DD)")
  end
  if params.since > params["until"] then
    return nil, bad_argument("since is after until")
  end
  local span = model.days_between(params.since, params["until"])
  if span and span + 1 > te.MAX_DAYS then
    return nil, bad_argument(("a window holds %d days at most"):format(te.MAX_DAYS))
  end
  return fsio.read_scope(function()
    local root, rerr = vault.root(opts)
    if not root then
      return nil, rerr
    end
    local area_set
    if params.area ~= nil then
      local scope = vault.area_scope(root, params.area)
      if not scope then
        return nil,
          {
            code = "not_found",
            message = "unknown area: " .. tostring(params.area),
            retryable = false,
          }
      end
      area_set = scope.set
    end
    -- one clock for both calendars: read apart, an open entry of each could count to another minute
    local moment = os.time()
    local clock = {
      today = opts and opts.today or tostring(os.date("%Y-%m-%d", moment)),
      time = opts and opts.time or tostring(os.date("%H:%M", moment)),
    }
    local days, lines, problems, incomplete = {}, {}, {}, {}
    for _, calendar in ipairs(te.CALENDARS) do
      local list, errors = te.all({
        root = root,
        since = params.since,
        ["until"] = params["until"],
        areas = area_set,
        calendar = calendar,
      })
      list = list or {}
      days[calendar] = list
      local now_line = open_now(list, clock)
      if now_line then
        lines[#lines + 1] = calendar .. "\t" .. now_line
      end
      for _, day in ipairs(list) do
        lines[#lines + 1] = day.id .. "\t" .. (day.etag or "")
        for i, msg in ipairs(day.errors) do
          problems[#problems + 1] = json.object({
            id = day.id,
            file = relative(root, day.path) or vim.fs.basename(day.path),
            code = day.error_codes[i] or "invalid",
            msg = redact(root, msg),
          })
        end
      end
      for _, e in ipairs(type(errors) == "table" and errors or {}) do
        incomplete[#incomplete + 1] = redact(root, tostring(e))
      end
    end
    local own = require("tasks_nvim.time_types").load(root)
    add_time_types_rev(lines, own)
    incomplete[#incomplete + 1] = own.err
    local s =
      require("tasks_nvim.time_by_path").build(days, params.since, params["until"], own.book)
    local doc = M.head("tasks.time_by_path", root)
    doc.since, doc["until"], doc.area = params.since, params["until"], params.area
    doc.totals = json.object(path_time_row(s.totals))
    local paths_mod = require("tasks_nvim.paths")
    local resolver = require("tasks_nvim.wikilinks").resolver(root)
    doc.paths = vim.tbl_map(function(r)
      local f = paths_mod.find(r.id, { root = root, link_resolver = resolver })
      local finished = not f and scan.find_done(r.id, { root = root }) or nil
      local by_key = f and f.tree and f.tree.by_key
      local row = path_time_row(r)
      row.id = r.id
      row.state = f and "open" or finished and "done" or "missing"
      local title = f and f.title or finished and finished.title
      row.title = title and clip(title, M.LIMITS.title) or nil
      lines[#lines + 1] = ("path\t%s\t%s\t%s"):format(r.id, row.state, row.title or "")
      row.points = vim.tbl_map(function(p)
        local point = path_time_row(p)
        point.key = p.key
        if p.key and by_key then
          local node = by_key[p.key]
          point.label = node and clip(node.label, M.LIMITS.title) or nil
          point.missing = not node or nil
          lines[#lines + 1] = ("point\t%s\t%s"):format(p.key, node and point.label or "\0")
        end
        return json.object(point)
      end, r.points)
      row.points_truncated = r.points_truncated
      return json.object(row)
    end, s.paths)
    doc.truncated = s.truncated
    doc.problems = problems
    doc.incomplete = incomplete
    return seal(doc, builder.rev_of(lines)), nil
  end)
end

---The entry of one item of a checklist (`checklist.parse`).
---@param root string
---@param e Tasks.ChecklistEntry
---@return table
local function checklist_entry(root, e)
  local entry = {
    id = e.id,
    slug = e.slug,
    title = clip(e.title, M.LIMITS.title),
    created = e.created,
    rank = e.rank,
    done = e.done,
    favorite = e.favorite,
    tags = vim.list_slice(e.tags, 1),
    text = clip(e.body, M.LIMITS.body_bytes),
    file = relative(root, e.path) or vim.fs.basename(e.path),
    etag = e.etag,
  }
  if e.folder then
    entry.folder = true
    local assets, truncated = require("tasks_nvim.plans").assets(e, M.LIMITS.list_items)
    entry.assets = assets
    entry.assets_truncated = truncated or nil
  end
  return entry
end

---`tasks.checklists`: the checklists of the vault (`_list-<slug>/`), by title, with how many entries each holds and how
---many of them are open. Capability `checklists`.
---@param _ table|nil
---@param opts? { root?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.checklists(_, opts)
  return fsio.read_scope(function()
    local root, rerr = vault.root(opts)
    if not root then
      return nil, rerr
    end
    local checklist = require("tasks_nvim.checklist")
    local doc = M.head("tasks.checklists", root)
    local items, lines = {}, {}
    for _, l in ipairs(checklist.lists(root)) do
      local entries = checklist.entries(root, l.id)
      local open = 0
      for _, e in ipairs(entries) do
        if not e.done then
          open = open + 1
        end
        lines[#lines + 1] = e.id .. "\t" .. e.etag
      end
      items[#items + 1] = {
        id = l.id,
        title = clip(l.title, M.LIMITS.title),
        created = l.created,
        class = l.class,
        total = #entries,
        open = open,
        etag = l.etag,
      }
      lines[#lines + 1] = l.id .. "\t" .. l.etag
    end
    doc.items = items
    return seal(doc, builder.rev_of(lines)), nil
  end)
end

---`tasks.checklist`: the entries of one checklist in the list's order (`checklist.in_order`: those without a rank
---newest first, then those with a rank, the lowest first), as a tree (`checklist.tree`: a child right below its parent,
---with `parent`, the id it stands under, and `depth`, 0 at the top; `children` and `children_open` count the entries
---below it over the whole list, `points` the titles of the points of its text, capability `entry_children`), that the
---filter lets through (`checklist.filter`:
---`since`, `until`, `tag`, `q`, `state`), one page; `tags` are the tags of the whole list with how often each stands.
---Capability `checklists`.
---@param params { id: string, since?: string, until?: string, tag?: string, q?: string, state?: string, limit?: integer, offset?: integer }
---@param opts? { root?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.checklist(params, opts)
  params = params or {}
  local limit = params.limit or M.LIMITS.list_items
  local offset = params.offset or 0
  if
    type(limit) ~= "number"
    or limit < 1
    or limit > M.LIMITS.list_items
    or limit ~= math.floor(limit)
  then
    return nil, bad_argument(("limit must be 1..%d"):format(M.LIMITS.list_items))
  end
  if type(offset) ~= "number" or offset < 0 or offset ~= math.floor(offset) then
    return nil, bad_argument("offset must be a whole number of 0 or more")
  end
  for _, key in ipairs({ "since", "until" }) do
    if params[key] ~= nil and not model.is_date(params[key]) then
      return nil, bad_argument(key .. " must be a date (YYYY-MM-DD)")
    end
  end
  local state = params.state or "all"
  if state ~= "open" and state ~= "done" and state ~= "all" then
    return nil, bad_argument("state must be open, done or all")
  end
  return fsio.read_scope(function()
    local root, rerr = vault.root(opts)
    if not root then
      return nil, rerr
    end
    local checklist = require("tasks_nvim.checklist")
    local l, lerr, linfo = checklist.list(root, params.id)
    if not l then
      return nil,
        {
          code = (linfo and linfo.code == "not_found") and "not_found" or "invalid_argument",
          message = M.redact(root, tostring(lerr)),
          retryable = false,
        }
    end
    local all, errors = checklist.entries(root, l.id)
    local counts = {}
    for _, e in ipairs(all) do
      for _, t in ipairs(e.tags) do
        counts[t] = (counts[t] or 0) + 1
      end
    end
    local tags = {}
    for name, n in pairs(counts) do
      tags[#tags + 1] = { tag = name, count = n }
    end
    table.sort(tags, function(a, b)
      return a.tag < b.tag
    end)
    local matching = checklist.filter(all, {
      since = params.since,
      ["until"] = params["until"],
      tag = params.tag,
      q = params.q,
      state = state,
    })
    local doc = M.head("tasks.checklist", root)
    doc.list = {
      id = l.id,
      title = clip(l.title, M.LIMITS.title),
      created = l.created,
      class = l.class,
      etag = l.etag,
    }
    doc.since, doc["until"], doc.tag, doc.q = params.since, params["until"], params.tag, params.q
    doc.state = state
    doc.total = #all
    doc.matching = #matching
    doc.offset = offset
    doc.limit = limit
    doc.tags = tags
    -- as a tree (`checklist.tree`) over the entries the filter lets through: a child whose parent is filtered out
    -- stands at the top of the page
    local depth, parent_of
    matching, depth, parent_of = checklist.tree(matching)
    -- how many stand below each entry, over the whole list (a filter does not hide that a child is still open)
    local below = checklist.child_counts(all)
    local items, lines = {}, { l.id .. "\t" .. l.etag }
    for i = offset + 1, math.min(#matching, offset + limit) do
      local e = matching[i]
      local item = checklist_entry(root, e)
      item.parent = parent_of[e.id]
      item.depth = depth[e.id]
      if below[e.id] then
        item.children = below[e.id].total
        item.children_open = below[e.id].open
      end
      -- the points of its text, each of which `entry_from_item` makes an entry (by its place, 1-based)
      local points = checklist.items(e.body)
      if #points > 0 then
        item.points = vim.tbl_map(function(it)
          return clip(it.title, M.LIMITS.title)
        end, points)
      end
      items[#items + 1] = item
      lines[#lines + 1] = e.id .. "\t" .. e.etag
    end
    doc.items = items
    if offset + limit < #matching then
      doc.next_offset = offset + limit
    end
    doc.incomplete = vim.tbl_map(function(e)
      return M.redact(root, tostring(e))
    end, errors)
    return seal(doc, builder.rev_of(lines)), nil
  end)
end

---`tasks.chapters`: the recordings below the folder of a task (also a finished one), plan, project, path, meeting,
---contact or checklist entry, each with its chapters (`tasks_nvim.chapters`). Capability `chapters`.
---@param id string
---@param opts? { root?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.chapters(id, opts)
  return fsio.read_scope(function()
    local root, rerr = vault.root(opts)
    if not root then
      return nil, rerr
    end
    local target, err = require("tasks_nvim.mutate").attach_target(id, root)
    if not target then
      target = scan.find(id, { root = root })
    end
    if not target then
      return nil, { code = "not_found", message = redact(root, tostring(err)), retryable = false }
    end
    local found, truncated = require("tasks_nvim.chapters").of(root, target, M.LIMITS.list_items)
    local doc = M.head("tasks.chapters", root)
    doc.id = target.id
    local lines = { target.id }
    doc.recordings = vim.tbl_map(function(r)
      lines[#lines + 1] = r.asset .. "\t" .. (r.etag or "")
      return json.object({
        asset = r.asset,
        file = r.file,
        etag = r.etag,
        chapters = vim.tbl_map(function(c)
          return json.object({
            start_ms = c.start_ms,
            end_ms = c.end_ms,
            title = clip(c.title, M.LIMITS.title),
          })
        end, r.chapters),
        problems = vim.tbl_map(json.object, r.problems),
      })
    end, found)
    doc.recordings_truncated = truncated or nil
    return seal(doc, builder.rev_of(lines)), nil
  end)
end

---`tasks.contact`: one contact with its text (cut at `body_bytes`) and its notes. Capability `contacts`.
---@param id string
---@param opts? { root?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.contact(id, opts)
  local area, slug, perr = vault.parse_id(tostring(id))
  if not area or not slug then
    -- the id is text of the caller: a mail address or a number in it is not said back
    return nil, bad_argument(contacts.scrub(fsio.clean(perr or "expected <area>/<slug>")))
  end
  return fsio.read_scope(function()
    local root, rerr = vault.root(opts)
    if not root then
      return nil, rerr
    end
    local c, err = contacts.find(id, { root = root })
    if not c then
      return nil,
        { code = "not_found", message = contact_message(root, tostring(err)), retryable = false }
    end
    local body = c.body or ""
    local truncated = #body > M.LIMITS.body_bytes
    if truncated then
      body = cut_text(body, M.LIMITS.body_bytes)
    end
    local doc = M.head("tasks.contact", root)
    doc.contact = contact_entry(root, c)
    doc.body = body
    doc.body_truncated = truncated
    doc.notes = c.notes
    -- the history is derived: the meetings whose participant lines name this contact, never written into a file
    local all_contacts = contacts.all({ root = root })
    local idx = contacts.index(all_contacts or {})
    local all_meetings = meetings.all({ root = root })
    local lines = { c.id .. "\t" .. (c.etag or "") }
    -- another contact with the same address changes who the participants are
    for _, e in ipairs(c.emails) do
      -- the key of the index (`mail_key` folds beyond ASCII too, `JÖRG@` and `jörg@` are one address)
      for _, other in ipairs(idx.by_email[contacts.mail_key(e)] or {}) do
        if other ~= c.id then
          lines[#lines + 1] = other .. "\t" .. (idx.by_id[other].etag or "")
        end
      end
    end
    local verlauf, cut = {}, false
    for _, h in ipairs(contacts.history(c.id, all_meetings or {}, idx)) do
      if #verlauf >= M.LIMITS.list_items then
        cut = true
        break
      end
      local e = meeting_entry(root, h.meeting)
      verlauf[#verlauf + 1] = json.object({
        id = e.id,
        title = e.title,
        status = e.status,
        date = e.date,
        starts_at = e.starts_at,
        participant = h.participant.n,
        role = h.participant.role,
        present = h.participant.present,
      })
      lines[#lines + 1] = h.meeting.id .. "\t" .. (h.meeting.etag or "") .. "\t" .. h.participant.n
    end
    doc.history = verlauf
    doc.history_truncated = cut or nil
    return seal(doc, builder.rev_of(lines)), nil
  end)
end

---The longest line `meeting_parse` reads.
M.MEETING_PARSE_MAX = 1000

---Read one line of the quick capture into a proposal of a meeting (`meeting_quick`), nothing written, no file read:
---`tasks.meetingparse`. The same parser as `tasks meeting parse` and `:Tasks meeting quick`, so a line reads the same in
---every front end. A day the line does not name is `today` (`assumed`). `online_service` is the service of the address
---(`meetings.online_service`), so a form names it before the meeting is made.
---@param params { text?: string }
---@param opts? { root?: string, today?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.meeting_parse(params, opts)
  params = params or {}
  opts = opts or {}
  local text = params.text
  if type(text) ~= "string" or vim.trim(text) == "" then
    return nil, bad_argument("meeting_parse needs text: one line")
  end
  if #text > M.MEETING_PARSE_MAX then
    return nil,
      bad_argument(("meeting_parse: text is at most %d bytes"):format(M.MEETING_PARSE_MAX))
  end
  if text:find("[%z\1-\31\127]") then
    return nil, bad_argument("meeting_parse: text is one line without control characters")
  end
  local today = opts.today or model.today()
  if not model.is_date(today) then
    return nil, bad_argument("today must be YYYY-MM-DD")
  end
  local root, err = vault.root(opts)
  if not root then
    return nil, err
  end
  local p = require("tasks_nvim.meeting_quick").parse(text, { today = today })
  local f = p.fields
  local doc = M.head("tasks.meetingparse", root)
  doc.title = p.title
  doc.fields = json.object({
    date = f.date,
    time = f.time,
    ["end"] = f["end"],
    duration = f.duration,
    location = f.location,
    online = f.online,
    tasks = f.tasks and json.array(f.tasks) or nil,
    notify = f.notify and json.array(f.notify) or nil,
  })
  -- the service of the address, in the words of the meeting entry: a form shows the same sign before it is made
  doc.online_service = f.online and meetings.online_service(f.online) or nil
  doc.all_day = p.all_day
  doc.assumed = json.array(p.assumed)
  doc.problems = json.array(p.problems)
  return seal(doc, nil), nil
end

---The longest iCalendar text `time_read_ics` reads, in bytes (that of `text_ops`, `ops.MAX_IMPORT_TEXT`).
M.MAX_ICS_TEXT = 240000

---`tasks.time_ics`: the events of an iCalendar text read into a `time-blocks/1` document with the report of what was
---left out (`ics_io.to_blocks`, capability `time_read_ics`). For the overlay of another program's calendar: nothing
---is written and no file of the vault is read but its types (`time_types.load`: a category can name one). With `from` and `to` (both or neither, at most `time_entries.MAX_DAYS`
---days) only the days of the window are listed and a repeating event is read in it.
---@param params { text?: string, tz?: string, type?: string, reason?: string, source?: string, from?: string, to?: string }
---@param opts? { root?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.time_read_ics(params, opts)
  params = params or {}
  local text = params.text
  if type(text) ~= "string" or text == "" then
    return nil, bad_argument("time_read_ics needs text: an iCalendar file")
  end
  if #text > M.MAX_ICS_TEXT then
    return nil,
      {
        code = "payload_too_large",
        message = ("the calendar is %d bytes, longer than the limit of %d bytes"):format(
          #text,
          M.MAX_ICS_TEXT
        ),
        retryable = false,
      }
  end
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  local blocks, report = require("tasks_nvim.ics_io").to_blocks(text, {
    tz = params.tz,
    type = params.type,
    reason = params.reason,
    source = params.source,
    from = params.from,
    to = params.to,
    book = require("tasks_nvim.time_types").load(root).book,
  })
  if not blocks then
    return nil, bad_argument(tostring(report))
  end
  local entries = {}
  for i, e in ipairs(blocks.entries) do
    entries[i] = json.object({
      date = e.date,
      start = e.start,
      ["end"] = e["end"],
      all_day = e.all_day,
      type = e.type,
      reason = e.reason,
      title = e.title,
      tags = e.tags and json.array(e.tags) or nil,
      key = e.key,
      link = e.link,
    })
  end
  local doc = M.head("tasks.time_ics", root)
  doc.from = params.from
  doc["until"] = params.to
  doc.blocks = json.object({
    schema = blocks.schema,
    source = blocks.source,
    tz = blocks.tz,
    entries = json.array(entries),
  })
  doc.report = json.object({
    events = report.events,
    entries = report.entries,
    skipped = report.skipped,
    messages = json.array(report.messages),
  })
  return seal(doc, nil), nil
end

---The secret mixed into the UIDs of an export: 32 hex digits, made once. It lies in the git folder of the clone (never
---committed, shared by its worktrees), for a vault without git in the state folder of this device. It leaves the
---machine in no answer.
---@param root string
---@return string|nil salt
---@return string|nil err
local function ics_salt(root)
  local git = require("tasks_nvim.claims").common_git_dir(root)
  local path = git and (git .. "/tasks-ics-salt")
    or (vim.fn.stdpath("state") .. "/tasks.nvim/ics-salt-" .. vim.fn.sha256(root):sub(1, 16))
  local function read()
    local fh = io.open(path, "rb")
    if not fh then
      return nil
    end
    local s = fh:read("*a")
    fh:close()
    return s and #s == 32 and s:match("^%x+$") or nil
  end
  local have = read()
  if have then
    return have
  end
  vim.fn.mkdir(fsio.dirname(path), "p")
  local hex = (vim.uv or vim.loop).random(16):gsub(".", function(c)
    return ("%02x"):format(c:byte())
  end)
  -- under the lock, so that of two calls at once one makes it; an empty or broken file is made anew
  fsio.with_lock(path, function()
    if not read() then
      return fsio.write_atomic(path, hex)
    end
    return true
  end)
  local made = read()
  if made then
    return made
  end
  return nil, "the secret of the calendar export cannot be written"
end

---How long the calendar of the meetings makes one that names no end, in minutes: what tasks-desktop draws it as.
M.ICS_MEETING_MINUTES = 30

---How long a reminder is in the calendar of the tasks, in minutes: an event of no length is refused or drawn as nothing.
M.ICS_REMINDER_MINUTES = 15

---The day and the time `minutes` after `time` on `date`.
---@param date string
---@param time string
---@param minutes integer
---@return string date
---@return string time
local function minutes_after(date, time, minutes)
  local h, m = time:match("^(%d%d):(%d%d)$")
  local total = tonumber(h) * 60 + tonumber(m) + minutes
  return model.add_days(date, math.floor(total / 1440)), --[[@as string]]
    ("%02d:%02d"):format(math.floor(total % 1440 / 60), total % 60)
end

---What one calendar of `time_export_ics` is made of: the items for `ics_io.from_entries`, the lines of the revision,
---the broken files and the folders that were not read.
---@class Tasks.IcsExportSource
---@field items Tasks.IcsWriteItem[]
---@field lines string[]
---@field problems table[]
---@field errors string[]

---The day files of the work time or, with `calendar = "study"`, of the private study time: never both.
---@param root string
---@param params { from: string, to: string }
---@param area_set? table<string, boolean>
---@param calendar "work"|"study"
---@return Tasks.IcsExportSource
local function ics_entries(root, params, area_set, calendar)
  local days, errors = require("tasks_nvim.time_entries").all({
    root = root,
    since = params.from,
    ["until"] = params.to,
    areas = area_set,
    calendar = calendar,
  })
  local items, lines, problems = {}, {}, {}
  for _, day in ipairs(days or {}) do
    lines[#lines + 1] = day.id .. "\t" .. (day.etag or "")
    for i, msg in ipairs(day.errors) do
      problems[#problems + 1] = json.object({
        id = day.id,
        file = relative(root, day.path) or vim.fs.basename(day.path),
        code = day.error_codes[i] or "invalid",
        msg = redact(root, msg),
      })
    end
    if model.is_date(day.date) then
      for n, e in ipairs(day.entries) do
        items[#items + 1] = {
          n = n,
          source = e.source,
          area = day.area,
          date = day.date,
          tz = day.tz,
          start = e.start,
          ["end"] = e["end"],
          all_day = e.all_day,
          type = e.type,
          reason = e.reason,
          title = e.title,
          tags = e.tags,
          key = e.key,
        }
      end
    end
  end
  return {
    items = items,
    lines = lines,
    problems = problems,
    errors = type(errors) == "table" and errors or {},
  }
end

---The meetings whose days touch the window, a series as its occurrences. A cancelled one is not there; one whose file
---is broken is named instead of guessed at (its status may be the broken part).
---@param root string
---@param params { from: string, to: string }
---@param area_set? table<string, boolean>
---@return Tasks.IcsExportSource
local function ics_meetings(root, params, area_set)
  local all, errors = meetings.all({ root = root })
  local wanted = vim.tbl_filter(function(m)
    return area_set == nil or area_set[m.area] == true
  end, all or {})
  local expanded, notes = meetings.expand(root, wanted, params.from, params.to)
  local items, lines, problems = {}, {}, {}
  for _, m in ipairs(expanded) do
    local touches = m.date and m.date <= params.to and (m.ends or m.date):sub(1, 10) >= params.from
    if not m.valid then
      -- a series that cannot be reckoned may have an occurrence in any window
      if touches or not m.date or m.repeat_every then
        for i, msg in ipairs(m.errors) do
          problems[#problems + 1] = json.object({
            id = m.id,
            file = relative(root, m.path) or vim.fs.basename(m.path),
            code = m.error_codes[i] or "invalid",
            msg = redact(root, msg),
          })
        end
      end
    elseif touches and m.status ~= "cancelled" then
      local item = {
        n = 0,
        uid = m.id,
        area = m.area,
        date = m.date,
        tz = m.tz,
        type = "meeting",
        title = m.title,
      }
      if m.all_day then
        item.all_day = true
        item.end_date = m.ends
      else
        item.start = m.time
        if m.duration_min then
          item.end_date, item["end"] = m.ends:sub(1, 10), m.ends:sub(12)
        else
          item.end_date, item["end"] = minutes_after(m.date, m.time, M.ICS_MEETING_MINUTES)
        end
      end
      items[#items + 1] = item
      lines[#lines + 1] = m.id .. "\t" .. (m.etag or "")
    end
  end
  return {
    items = items,
    lines = lines,
    problems = problems,
    errors = vim.list_extend(vim.list_slice(type(errors) == "table" and errors or {}, 1), notes),
  }
end

---The fields of a task the calendar of the tasks reads.
local ICS_TASK_FIELDS = { "due", "remind", "remind_at" }

---The open tasks with a date in the window: `due` as a whole day, a reminder that names its hour (`remind` with
---`remind_at`) as a short event. Neither takes time of the day. Not there: `start` (the day from which on a task can be
---begun is no appointment), a reminder without an hour, a finished task, the rounds of a routine that do not exist yet.
---@param root string
---@param params { from: string, to: string }
---@param area_set? table<string, boolean>
---@return Tasks.IcsExportSource
local function ics_tasks(root, params, area_set)
  local open, _, errors = scan.open_tasks({ root = root, only = area_set })
  local items, lines, problems = {}, {}, {}
  local function within(date)
    return model.is_date(date) and date >= params.from and date <= params.to
  end
  for _, t in ipairs(open or {}) do
    for i, msg in ipairs(t.errors) do
      for _, field in ipairs(ICS_TASK_FIELDS) do
        if msg:sub(1, #field + 1) == field .. " " then
          problems[#problems + 1] = json.object({
            id = t.id,
            file = relative(root, t.path) or vim.fs.basename(t.path),
            code = t.error_codes[i] or "invalid",
            msg = redact(root, msg),
          })
        end
      end
    end
    if within(t.due) then
      items[#items + 1] = {
        n = 0,
        uid = t.id .. "|due",
        area = t.area,
        date = t.due,
        all_day = true,
        type = "task",
        title = t.title,
        free = true,
      }
    end
    if within(t.remind) and model.is_time(t.remind_at) then
      local end_date, end_time = minutes_after(t.remind, t.remind_at, M.ICS_REMINDER_MINUTES)
      items[#items + 1] = {
        n = 0,
        uid = t.id .. "|remind",
        area = t.area,
        date = t.remind,
        start = t.remind_at,
        ["end"] = end_time,
        end_date = end_date,
        type = "task",
        title = t.title,
        free = true,
      }
    end
  end
  return { items = items, lines = lines, problems = problems, errors = errors or {} }
end

---`tasks.time_export_ics`: one calendar of a window of days (`from` to `to`, at most `time_entries.MAX_DAYS` days) as
---one iCalendar text (`ics_io.from_entries`, capability `time_export_ics`), for another program to subscribe to.
---`calendar` (capability `time_export_calendars`) says which: `work` (the default, the calendar entries of the work
---time), `study` (the private study time), `meetings` or `tasks` (the open tasks with a date); an answer never holds two
---of them. Only times and titles leave: no type, no reason, no tag, no note, no person, no place, no link. With
---`titles = "busy"` every title is replaced by `ics_io.BUSY_TITLE`. An open entry (no end, or no beginning) is left out
---and counted (`open`). The same files give the same `text`; the revision is over the files read and the text. `area` is
---an area or a group.
---@param params { from?: string, to?: string, area?: string, titles?: string, tz?: string, calendar?: string }
---@param opts? { root?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.time_export_ics(params, opts)
  local te = require("tasks_nvim.time_entries")
  params = params or {}
  if not model.is_date(params.from) or not model.is_date(params.to) then
    return nil, bad_argument("from and to must be days (YYYY-MM-DD)")
  end
  if params.from > params.to then
    return nil, bad_argument("from is after to")
  end
  local span = model.days_between(params.from, params.to)
  if span and span + 1 > te.MAX_DAYS then
    return nil, bad_argument(("a window holds %d days at most"):format(te.MAX_DAYS))
  end
  local titles = params.titles or "full"
  if titles ~= "full" and titles ~= "busy" then
    return nil, bad_argument("titles must be full or busy")
  end
  if params.tz ~= nil and not meetings.is_tz(params.tz) then
    return nil, bad_argument("tz is no time zone (Area/City or UTC)")
  end
  local ics_io = require("tasks_nvim.ics_io")
  local calendar = params.calendar or "work"
  if not vim.tbl_contains(ics_io.EXPORTS, calendar) then
    return nil, bad_argument("calendar must be one of " .. table.concat(ics_io.EXPORTS, ", "))
  end
  return fsio.read_scope(function()
    local root, rerr = vault.root(opts)
    if not root then
      return nil, rerr
    end
    local area_set
    if params.area ~= nil then
      local scope = vault.area_scope(root, params.area)
      if not scope then
        return nil,
          {
            code = "not_found",
            message = "unknown area: " .. tostring(params.area),
            retryable = false,
          }
      end
      area_set = scope.set
    end
    local read
    if calendar == "meetings" then
      read = ics_meetings(root, params, area_set)
    elseif calendar == "tasks" then
      read = ics_tasks(root, params, area_set)
    else
      read = ics_entries(root, params, area_set, calendar)
    end
    local items, lines, truncated = read.items, read.lines, false
    table.sort(items, function(a, b)
      if a.date ~= b.date then
        return a.date < b.date
      end
      if (a.start or "") ~= (b.start or "") then
        return (a.start or "") < (b.start or "")
      end
      if a.area ~= b.area then
        return a.area < b.area
      end
      -- every further field, so that two calls give the same order and with it the same UIDs
      for _, k in ipairs({ "end", "type", "title", "source", "key", "uid" }) do
        local x, y = a[k] or "", b[k] or ""
        if x ~= y then
          return x < y
        end
      end
      return a.n < b.n
    end)
    while #items > te.MAX_ITEMS do
      items[#items] = nil
      truncated = true
    end
    local salt = opts and opts.ics_salt
    if not salt then
      local serr
      salt, serr = ics_salt(root)
      if not salt then
        return nil, { code = "io_error", message = serr, retryable = false }
      end
    end
    local text, report = ics_io.from_entries(items, {
      calendar = calendar,
      titles = titles,
      tz = params.tz,
      salt = salt,
    })
    local doc = M.head("tasks.time_export_ics", root)
    doc.from = params.from
    doc["until"] = params.to
    doc.area = params.area
    doc.calendar = calendar ~= "work" and calendar or nil
    doc.titles = titles
    doc.count = report.events
    doc.open = report.open
    doc.floating = report.floating
    doc.local_zone = report.local_zone
    doc.truncated = truncated
    doc.text = text
    doc.problems = json.array(read.problems)
    doc.incomplete = json.array(vim.tbl_map(function(e)
      return redact(root, tostring(e))
    end, read.errors))
    -- the revision tells the texts apart, also those of the same days (titles, zone)
    lines[#lines + 1] = vim.fn.sha256(text)
    return seal(doc, builder.rev_of(lines)), nil
  end)
end

-- ── learning paths ───────────────────────────────────────────────────────────

---The progress of a tree or a node (`lernbaum`): learned, seen, dropped, open (blocked ones counted as open and once more
---as blocked), total.
---@param p Tasks.LernProgress
---@return table
local function progress_entry(p)
  return json.object({
    learned = p.learned,
    seen = p.seen,
    dropped = p.dropped,
    open = p.open,
    blocked = p.blocked,
    total = p.total,
  })
end

---The XP of a tree or a node (`lernbaum`): earned, possible, open, the points with XP and those without.
---@param x Tasks.LernXp
---@return table
local function xp_entry(x)
  return json.object({
    earned = x.earned,
    possible = x.possible,
    open = x.open,
    points = x.points,
    missing = x.missing,
  })
end

---The level state of a path (`lernlevel.evaluate`): the level reached, the next one with what is missing, the
---rewards reached but not granted. nil for a path without levels.
---@param st? Tasks.LevelState
---@return table|nil
local function level_state_entry(st)
  if not (st and st.has_levels) then
    return nil
  end
  return json.object({
    level = st.level,
    name = st.level_name,
    badge = st.badge,
    percent = math.max(0, math.min(100, st.percent)),
    finished = st.finished,
    next = st.next and json.object({
      number = st.next.number,
      name = st.next.name,
      missing_xp = st.next.missing_xp and math.max(0, st.next.missing_xp) or nil,
      missing_percent = st.next.missing_percent and math.max(0, st.next.missing_percent) or nil,
    }) or nil,
    open_rewards = vim.tbl_map(function(r)
      return json.object({ ref = r.ref, reward = r.reward })
    end, st.open_rewards),
  })
end

---Hours as the documents carry them (`learn.hours`, `learn.point_hours`); nil stays nil.
---@param h? table
---@return table|nil
local function json_hours(h)
  if not h then
    return nil
  end
  return json.object({
    planned_min = h.planned_min,
    planned_max = h.planned_max,
    done = h.done,
    open_min = h.open_min,
    open_max = h.open_max,
  })
end

---The lines a path's `rev` takes from outside its file: the XP of the tasks its promoted points name (they count in the
---document), so that a task's `xp:` changed gives a new `rev`.
---@param f Tasks.PlanFile
---@return string[]
local function task_xp_lines(f)
  local out = {}
  for _, n in ipairs(f.tree and f.tree.nodes or {}) do
    if n.promoted and n.xp_from == "task" then
      out[#out + 1] = "xp:" .. n.promoted .. "\t" .. tostring(n.xp)
    end
  end
  return out
end

---Every line of `## Level` of a path as `tasks.paths` carries it with `levels: true` (capability `paths_levels`): as
---`tasks.path` has them (`ref`, `number`, `kind`, `threshold`, `name`, `badge`, `reward`, `given`, `reached`, in file
---order, the line of the whole path last), plus for a level not reached what is missing (`missing_xp`, or
---`missing_percent` for a tree without XP and for the line of the whole path), and from the series of the learning
---figures the day it was reached (`reached_on`) and its reward granted (`given_on`). nil for a path without the
---section.
---@param f Tasks.PlanFile
---@param st? Tasks.LevelState  # As held by what the path waits for (`requires.hold_levels`).
---@param dates? { reached_on: table<string, string>, given_on: table<string, string> }
---@return table|nil
local function level_entries(f, st, dates)
  local lv = f.levels
  if not (lv and lv.has_section) then
    return nil
  end
  st = st or {}
  local tree = f.tree or require("tasks_nvim.lernbaum").parse("")
  local x = tree.xp
  local percent = require("tasks_nvim.lernlevel").percent(tree)
  local earned = x.earned + (tree.optional and tree.optional.xp.earned or 0)
  local all = vim.list_slice(lv.levels, 1)
  all[#all + 1] = lv.final
  return json.array(vim.tbl_map(function(l)
    local reached = (st.reached or {})[l.ref] == true
    local entry = {
      ref = l.ref,
      number = l.number,
      line = l.line,
      kind = l.kind,
      threshold = l.threshold,
      name = l.name,
      badge = l.badge,
      reward = l.reward,
      given = l.given,
      reached = reached,
    }
    if not reached then
      if l.kind == "xp" then
        entry.missing_xp = math.max(0, l.threshold - earned)
      elseif l.kind == "percent" and x.points > 0 then
        entry.missing_xp = math.max(0, math.ceil(l.threshold * x.possible / 100) - x.earned)
      elseif l.kind == "percent" then
        entry.missing_percent = math.max(0, l.threshold - percent)
      else
        entry.missing_percent = math.max(0, 100 - percent)
      end
    end
    if dates then
      entry.reached_on = reached and dates.reached_on[l.ref] or nil
      entry.given_on = l.given and dates.given_on[l.ref] or nil
    end
    return json.object(entry)
  end, all))
end

---A learning path as the documents carry it (`tasks.paths` items, `tasks.path`): the head of its file, its progress and
---its version, its XP (when the tree has any) and its level state (when it has levels); no tree (that is `tasks.path`).
---With `idx` (`requires.index`) the entry says what the path builds on (capability `requires`), and a held path keeps
---the line of the whole path open in its level. `stage` (capability `requires`) is its stage for a map of the paths.
---@param root string
---@param f Tasks.PlanFile
---@param text? string  # The file as read (its `etag`).
---@param idx? Tasks.RequiresIndex
---@param finished? boolean  # A finished path, read from its Backlog (`include_done`).
---@param levels? { dates?: { reached_on: table<string, string>, given_on: table<string, string> } }  # `levels: true`
---@param today? string  # The day `due_plan` counts from; none for a finished path.
---@return table
local function path_entry(root, f, text, idx, finished, levels, today)
  local tree = f.tree or require("tasks_nvim.lernbaum").parse("")
  local req = require("tasks_nvim.requires")
  local rst = (idx and not finished) and req.state(f, idx) or nil
  if finished and idx and req.names(f) then
    -- a finished path still names what it built on (the arrows of a map), but waits for nothing
    rst =
      req.state(vim.tbl_extend("force", {}, f, { requires_gate = "soft", project = false }), idx)
  end
  local marks_safety, marks_machines = require("tasks_nvim.path_stats").counts(tree)
  marks_safety = marks_safety > 0 and marks_safety or nil
  marks_machines = next(marks_machines) and json.object(marks_machines) or nil
  local due_plan = not finished and today and require("tasks_nvim.path_due").of(f, today) or nil
  local entry = {
    stage = req.stage(f, rst, finished),
    -- capability `xp`: only when there is something to say, so a path without XP and levels reads as before
    xp = tree.has_xp and xp_entry(tree.xp) or nil,
    level = level_state_entry(req.hold_levels(f.level_state, rst)),
    -- capability `paths_levels` (`levels: true`): every level of `## Level`, what is missing, and when
    levels = levels and level_entries(f, req.hold_levels(f.level_state, rst), levels.dates) or nil,
    -- capability `competences`: the fields of knowledge it serves and the stages it aims at
    competence = f.competence and vim.list_slice(f.competence, 1) or nil,
    competence_target = f.competence_target
      and json.object({ t = f.competence_target.t, p = f.competence_target.p }),
    -- capability `path_hours`: the planned, done and open hours, only when a point carries some
    hours = json_hours(require("tasks_nvim.learn").hours(tree)),
    -- capability `optional_points`: the points of `{optional}` subtrees, apart from `progress` and `xp` (which leave
    -- them out); only when the tree has any
    optional = tree.optional and tree.optional.progress.total > 0 and json.object({
      progress = progress_entry(tree.optional.progress),
      xp = tree.has_xp and xp_entry(tree.optional.xp) or nil,
    }) or nil,
    id = f.id,
    area = f.area,
    slug = f.slug,
    title = f.title,
    -- only a word of the paths (a hand-written `status: open` is a problem of the file, not a value the schema refuses)
    status = vim.tbl_contains(require("tasks_nvim.plans").STATUSES, f.status) and f.status or nil,
    areas = vim.list_slice(f.areas or {}, 1),
    target = f.target,
    -- capability `path_due`: the day it is aimed at, and while it is open what that asks for
    due = f.due,
    due_plan = due_plan and json.object(due_plan) or nil,
    project = f.project,
    -- capability `path_plan`: the plan it is part of and its stage there (or in its project)
    plan = f.plan,
    phase = f.phase,
    -- capability `path_tags`: the `tags:` of the file, only when it has some
    tags = f.tags and #f.tags > 0 and vim.list_slice(f.tags, 1) or nil,
    created = model.is_date(f.created) and f.created or nil,
    updated = model.is_date(f.updated) and f.updated or nil,
    summary = clip(f.summary or "", M.LIMITS.summary),
    has_tree = tree.has_section,
    points = #tree.nodes,
    progress = progress_entry(tree.progress),
    -- capability `path_marks`: the leaves under `{safety}` and the leaves per machine, only when there are some
    safety = marks_safety,
    machines = marks_machines,
    file = relative(root, f.path) or vim.fs.basename(f.path),
    etag = text and fsio.etag(text) or nil,
    valid = f.valid ~= false and #(f.errors or {}) == 0,
    problems = vim.tbl_map(function(e)
      return redact(root, tostring(e))
    end, f.errors or {}),
  }
  -- capability `requires`: what the path builds on
  for k, v in pairs(requires_fields(rst)) do
    entry[k] = v
  end
  return with_links_and_assets(entry, f)
end

---The entry of a report or reference work in a document: no path of this machine, only its place in the vault.
---@param root string
---@param r Tasks.Report
---@return table
local function report_entry(root, r)
  return {
    id = r.id,
    area = r.area,
    kind = r.kind,
    title = clip(r.title, M.LIMITS.title),
    date = r.date,
    tags = #r.tags > 0 and r.tags or nil,
    file = relative(root, r.path) or vim.fs.basename(r.path),
    files = r.files,
    files_truncated = r.files_truncated or nil,
  }
end

---`tasks.decisions`: the decisions AI sessions made (`tasks_nvim.decisions`), of the vault or of one area (a group
---stands for its members), newest first. `open` keeps the ones nobody answered yet, `since` (`8h`, `2d`) the ones made
---in that time; `open_count` and `open_by_area` count the unanswered ones of the areas asked, whatever the filters.
---Capability `decisions`.
---@param params? { area?: string, open?: boolean, since?: string }
---@param opts? { root?: string, now?: integer }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.decisions(params, opts)
  params = params or {}
  local decisions = require("tasks_nvim.decisions")
  local span
  if params.since ~= nil then
    span = decisions.span(params.since)
    if not span then
      return nil, bad_argument("since is a span like 30m, 8h or 2d")
    end
  end
  return fsio.read_scope(function()
    local root, rerr = vault.root(opts)
    if not root then
      return nil, rerr
    end
    local area_set
    if params.area ~= nil then
      local scope = vault.area_scope(root, params.area)
      if not scope then
        return nil,
          {
            code = "not_found",
            message = "unknown area: " .. fsio.clean(tostring(params.area)),
            retryable = false,
          }
      end
      area_set = scope.set
    end
    local list, errors = decisions.all(root, area_set)
    local from = span and ((opts and opts.now or os.time()) - span) or nil
    local doc = M.head("tasks.decisions", root)
    doc.area, doc.since = params.area, params.since
    doc.open_only = params.open and true or nil
    local items, lines, by_area, open = {}, {}, {}, 0
    for _, d in ipairs(list) do
      if d.status == "open" then
        open = open + 1
        by_area[d.area] = (by_area[d.area] or 0) + 1
      end
      if
        (not params.open or d.status == "open")
        and (not from or (decisions.epoch(d.decided) or 0) >= from)
      then
        local options = {}
        for i, o in ipairs(d.options) do
          options[i] = { n = o.n, text = o.text, effect = o.effect, ai = o.ai, chosen = o.chosen }
        end
        items[#items + 1] = {
          id = d.id,
          area = d.area,
          title = d.title,
          decided = d.decided,
          by = d.by,
          host = d.host,
          task = d.task,
          refs = d.refs,
          weight = d.weight,
          reversible = d.reversible,
          status = d.status,
          why = d.why,
          question = d.question,
          options = options,
          answer = d.answer ~= "" and d.answer or nil,
          answered = d.answered,
          follow = d.follow,
          etag = d.etag,
          file = relative(root, d.path),
        }
        lines[#lines + 1] = d.id .. "\t" .. d.etag
      end
    end
    doc.items = items
    doc.open_count = open
    doc.open_by_area = json.object(by_area)
    doc.incomplete = vim.tbl_map(function(e)
      return redact(root, tostring(e))
    end, errors)
    return seal(doc, builder.rev_of(lines)), nil
  end)
end

---`tasks.reports`: the reports (`ROADMAP/reports/`) and reference works (`ROADMAP/nachschlagewerke/`) of the vault or
---of one area (a group stands for its members), by area, newest first. `kind` narrows to `report` or `reference`. A file
---that does not follow the form is listed all the same (its title from the file name). Capability `reports`.
---@param params? { area?: string, kind?: string, tag?: string, search?: string }
---@param opts? { root?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.reports(params, opts)
  params = params or {}
  if params.kind ~= nil and params.kind ~= "report" and params.kind ~= "reference" then
    return nil, bad_argument("kind must be report or reference")
  end
  return fsio.read_scope(function()
    local root, rerr = vault.root(opts)
    if not root then
      return nil, rerr
    end
    local area_set
    if params.area ~= nil then
      local scope = vault.area_scope(root, params.area)
      if not scope then
        return nil,
          {
            code = "not_found",
            message = "unknown area: " .. fsio.clean(tostring(params.area)),
            retryable = false,
          }
      end
      area_set = scope.set
    end
    local list, errors = require("tasks_nvim.reports").all(root, area_set)
    local doc = M.head("tasks.reports", root)
    -- the filter is `report_kind` in the document: `kind` is the kind of the document itself
    doc.area, doc.report_kind = params.area, params.kind
    local items, lines = {}, {}
    for _, r in ipairs(list) do
      if
        (params.kind == nil or r.kind == params.kind)
        and require("tasks_nvim.notes").matches(r, params)
      then
        items[#items + 1] = report_entry(root, r)
        -- over the texts and the files listed, not the times of the files (a copy of the vault has the same revision)
        lines[#lines + 1] = r.id .. "\t" .. r.etag .. "\t" .. table.concat(r.files, "|")
      end
    end
    doc.items = items
    doc.incomplete = vim.tbl_map(function(e)
      return redact(root, tostring(e))
    end, errors)
    return seal(doc, builder.rev_of(lines)), nil
  end)
end

---`tasks.report`: one report or reference work with its text (cut at `body_bytes`) and the table of its references that
---lead somewhere (`refs`: the raw string as it stands in the text, its kind `task`, `report`, `file`, `commit` or `rule`,
---and its target; a rule with its `ruleset`, only with a rules-vault, capability `rule`; a commit with its `url` on
---GitHub when `<vault>/commit-links.json` names its repository). The table has no offsets: a
---front end finds the raw strings in the Markdown it parses itself. Capability `reports`.
---@param id string
---@param opts? { root?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.report(id, opts)
  if type(id) ~= "string" or not id:find("/", 1, true) then
    return nil, bad_argument("expected <area>/<name>")
  end
  return fsio.read_scope(function()
    local root, rerr = vault.root(opts)
    if not root then
      return nil, rerr
    end
    local reports = require("tasks_nvim.reports")
    local r, text = reports.find(root, id)
    if not r then
      return nil, { code = "not_found", message = redact(root, tostring(text)), retryable = false }
    end
    text = text or ""
    local refs, refs_cut = reports.refs(root, r, text)
    local truncated = #text > M.LIMITS.body_bytes
    if truncated then
      text = cut_text(text, M.LIMITS.body_bytes)
    end
    local doc = M.head("tasks.report", root)
    doc.report = report_entry(root, r)
    doc.text = text
    doc.text_truncated = truncated
    doc.refs = refs
    doc.refs_truncated = refs_cut or nil
    -- the text, the files that belong to it and the references: a file added to its folder is a new revision
    local lines = { r.id, r.etag, table.concat(r.files, "|") }
    for _, ref in ipairs(refs) do
      -- a rule that moved to another ruleset is a new revision (only rules carry one: the other lines stay as they were)
      lines[#lines + 1] = ref.raw
        .. "\t"
        .. ref.kind
        .. "\t"
        .. tostring(ref.done or "")
        .. (ref.ruleset and ("\t" .. ref.ruleset) or "")
        .. (ref.url and ("\t" .. ref.url) or "")
    end
    return seal(doc, builder.rev_of(lines)), nil
  end)
end

---At most this many documents and tasks of `tasks.report_named_by`.
local MAX_NAMED_BY = 500

---`tasks.report_named_by`: the reports, reference works and open tasks whose text names one document, by its id or by a
---link to its file (the other direction of `refs` of `tasks.report`): the documents newest first, then the tasks by id.
---A call of its own, so that a text never waits for it. Finished tasks are only in it with `opts.finished`, behind the
---open ones, newest `done` first, with `status: done` and the day they were finished as `date` (capability
---`report_named_by_finished`). Capability `report_named_by`.
---@param id string
---@param opts? { root?: string, finished?: boolean }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.report_named_by(id, opts)
  if type(id) ~= "string" or not id:find("/", 1, true) then
    return nil, bad_argument("expected <area>/<name>")
  end
  return fsio.read_scope(function()
    local root, rerr = vault.root(opts)
    if not root then
      return nil, rerr
    end
    local reports = require("tasks_nvim.reports")
    local target, missing = reports.find(root, id)
    if not target then
      return nil,
        { code = "not_found", message = redact(root, tostring(missing)), retryable = false }
    end
    local documents, tasks, errors, finished = reports.naming(root, target, opts and opts.finished)
    local items, lines = {}, { target.id }
    local function add(item)
      if #items < MAX_NAMED_BY then
        items[#items + 1] = item
      end
      lines[#lines + 1] =
        table.concat({ item.kind, item.id, item.title, item.date or "", item.status or "" }, "\t")
    end
    for _, r in ipairs(documents) do
      add({ kind = r.kind, id = r.id, title = clip(r.title, M.LIMITS.title), date = r.date })
    end
    for _, t in ipairs(tasks) do
      add({ kind = "task", id = t.id, title = clip(t.title, M.LIMITS.title), status = t.status })
    end
    for _, e in ipairs(finished) do
      local t = e.task
      add({
        kind = "task",
        id = t.id,
        title = clip(t.title, M.LIMITS.title),
        status = "done",
        date = e.done,
      })
    end
    local doc = M.head("tasks.report_named_by", root)
    doc.id = target.id
    doc.items = json.array(items)
    doc.total = #documents + #tasks + #finished
    doc.incomplete = json.array(vim.tbl_map(function(e)
      return redact(root, tostring(e))
    end, errors))
    return seal(doc, builder.rev_of(lines)), nil
  end)
end

---`tasks.rule`: one rule of the rules-vault (`setup({ reports = { rules_vault } })`, else `$RULES_VAULT`) by its id: the
---entry (`id`, `ruleset`, `family`, `title`, `severity`?) and its Markdown text (cut at `body_bytes`). An id that is not
---there, that two rulesets have, or no rules-vault at all is `not_found`. Capability `rule`.
---@param id string
---@param opts? { root?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.rule(id, opts)
  if type(id) ~= "string" or not id:match(require("tasks_nvim.reports").RULE_ID) then
    return nil, bad_argument("expected a rule id like ABC-12")
  end
  return fsio.read_scope(function()
    local root, rerr = vault.root(opts)
    if not root then
      return nil, rerr
    end
    local reports = require("tasks_nvim.reports")
    local rules = reports.rules_root()
    if not rules then
      return nil,
        {
          code = "not_found",
          message = "no rules-vault (setting reports.rules_vault or $RULES_VAULT)",
          retryable = false,
        }
    end
    local r, err = reports.rule(rules, id)
    if not r then
      return nil, { code = "not_found", message = fsio.clean(tostring(err)), retryable = false }
    end
    local text = r.text
    local truncated = #text > M.LIMITS.body_bytes
    if truncated then
      text = cut_text(text, M.LIMITS.body_bytes)
    end
    local doc = M.head("tasks.rule", root)
    doc.rule = {
      id = r.id,
      ruleset = r.ruleset,
      family = r.family,
      title = clip(r.title, M.LIMITS.title),
      severity = r.severity,
    }
    doc.text = text
    doc.text_truncated = truncated
    return seal(doc, builder.rev_of({ r.id, r.ruleset, r.etag })), nil
  end)
end

---`tasks.code_places`: the places in code an open task names (`code:`), each with its repo, whether the docmap map of
---that repo (`<repo>/docs/map/module_map.json` below the repo folders, `staleness.repo_bases`) knows it (`found`,
---`stale`, or `no_map` without a map), and its address on GitHub: the repository from `<vault>/commit-links.json`, else
---from `meta.repo_url` of the map (only `https://github.com/<owner>/<repo>`), and the file below it. No path of the
---machine is in the document. Capability `code_places`.
---@param id string
---@param opts? { root?: string, repo_bases?: string[] }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.code_places(id, opts)
  return fsio.read_scope(function()
    local root, rerr = vault.root(opts)
    if not root then
      return nil, rerr
    end
    local area, slug, perr = vault.parse_id(tostring(id))
    if not area or not slug then
      return nil, bad_argument(perr or "expected <area>/<slug>")
    end
    local view, verr = M.view(opts)
    if not view then
      return nil, verr
    end
    local found
    for _, t in ipairs(view.all) do
      if t.id == id and t.location == "roadmap" then
        found = t
        break
      end
    end
    if not found then
      return nil,
        { code = "not_found", message = "no such task: " .. tostring(id), retryable = false }
    end
    local bases = opts and opts.repo_bases or staleness.repo_bases({ root = root })
    local github = require("tasks_nvim.commit_links").load(root)
    local places = code_places.resolve(found, bases, github)
    local doc = M.head("tasks.code_places", root)
    doc.id = found.id
    doc.places = places
    -- what the page shows: a new state of a map or of commit-links.json is a new revision
    local lines = { found.id, found.etag or "" }
    for _, p in ipairs(places) do
      lines[#lines + 1] = table.concat({ p.place, p.repo, p.docmap, p.github or "" }, "\t")
    end
    return seal(doc, builder.rev_of(lines)), nil
  end)
end

---`tasks.paths`: the open learning paths of the vault or of one area (an area group stands for its members), each with
---its progress. The `rev` is that of the path files.
---With `levels: true` (capability `paths_levels`) every entry of a path with `## Level` carries `levels` (`level_entries`).
---@param params? { area?: string, include_done?: boolean, levels?: boolean }
---@param opts? { root?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.paths(params, opts)
  params = params or {}
  local today = opts and opts.today or model.today()
  return fsio.read_scope(function()
    local root, rerr = vault.root(opts)
    if not root then
      return nil, rerr
    end
    local names
    if params.area ~= nil then
      local scope = vault.area_scope(root, params.area)
      if not scope then
        return nil,
          {
            code = "not_found",
            message = "unknown area: " .. tostring(params.area),
            retryable = false,
          }
      end
      names = scope.areas
    else
      names = vim.tbl_map(function(a)
        return a.name
      end, vault.areas(root))
    end
    local paths_mod = require("tasks_nvim.paths")
    local projects_mod = require("tasks_nvim.projects")
    local req = require("tasks_nvim.requires")
    local items, lines, incomplete = {}, {}, {}
    local files = {}
    local in_scope = {}
    for _, name in ipairs(names) do
      in_scope[name] = true
      local list, errs = paths_mod.area(name, { root = root })
      for _, e in ipairs(type(errs) == "table" and errs or {}) do
        incomplete[#incomplete + 1] = redact(root, tostring(e))
      end
      vim.list_extend(files, list or {})
    end
    -- the finished paths of the areas (capability `requires`, `include_done`): read from the Backlogs, at the end
    local finished_files = {}
    local finished_items
    if params.include_done == true then
      finished_items = projects_mod.finished_items({ root = root })
      for _, item in ipairs(finished_items) do
        if in_scope[item.area] and projects_mod.finished_kind(item) == "path" then
          local area, slug = vault.parse_id(item.id)
          if area and slug then
            finished_files[#finished_files + 1] = paths_mod.from_file(
              item.path,
              { area = area, slug = slug, location = "backlog", root = root }
            )
          end
        end
      end
      table.sort(finished_files, function(a, b)
        return a.id < b.id
      end)
    end
    -- what the paths build on (capability `requires`): the index of the vault, only when a path or project names
    -- something (a `requires` of a project holds for its paths)
    local project_files = projects_mod.all({ root = root }) or {}
    local idx = req.any(files, finished_files, project_files)
        and req.index({
          root = root,
          paths = paths_mod.all({ root = root }) or {},
          projects = project_files,
          finished = finished_items,
        })
      or nil
    -- `levels: true` (capability `paths_levels`): the day of each level and reward from the series of the learning
    -- figures, read once
    local lists
    local function levels_of(f)
      if params.levels ~= true then
        return nil
      end
      if not lists then
        local lh = require("tasks_nvim.learn_history")
        local series = lh.read(root)
        lists = lh.by_path(series.rows)
        for _, rel in ipairs(series.files) do
          lines[#lines + 1] = rel .. "\t" .. fsio.etag(series.texts[rel])
        end
      end
      local reached_on, given_on = require("tasks_nvim.learn_history").dates(lists[f.id])
      return { dates = { reached_on = reached_on, given_on = given_on } }
    end
    for _, f in ipairs(files) do
      local text = fsio.read(f.path)
      local entry = path_entry(root, f, text, idx, nil, levels_of(f), today)
      items[#items + 1] = json.object(entry)
      lines[#lines + 1] = f.id .. "\t" .. (entry.etag or "")
      if entry.due_plan then
        lines[#lines + 1] = "due:" .. f.id .. "\t" .. entry.due_plan.in_days
      end
      vim.list_extend(lines, task_xp_lines(f))
    end
    for _, f in ipairs(finished_files) do
      local text = fsio.read(f.path)
      local entry = path_entry(root, f, text, idx, true, levels_of(f))
      items[#items + 1] = json.object(entry)
      lines[#lines + 1] = "done:" .. f.id .. "\t" .. (entry.etag or "")
    end
    vim.list_extend(lines, requires_rev_lines(files, idx))
    local doc = M.head("tasks.paths", root)
    doc.items = items
    doc.incomplete = incomplete
    if idx then
      -- the circles of requirements among the open paths and projects (those `check` reports as `requires-cycle`)
      doc.requires_cycles = json.array(vim.tbl_map(function(c)
        return json.array(c)
      end, req.cycles(idx)))
      if params.include_done == true then
        -- the finished projects a requirement names, so an arrow of a map ends in a box
        local named = {}
        for _, f in ipairs(vim.list_extend(vim.list_extend({}, files), finished_files)) do
          for _, id in ipairs(f.requires or {}) do
            named[id] = true
          end
        end
        for _, p in ipairs(project_files) do
          for _, id in ipairs(p.requires or {}) do
            named[id] = true
          end
        end
        local done_projects = {}
        local ids = vim.tbl_keys(named)
        table.sort(ids)
        for _, id in ipairs(ids) do
          local it = idx.items[id]
          if it and it.done and it.kind == "project" then
            done_projects[#done_projects + 1] =
              json.object({ id = id, area = (vault.parse_id(id)), title = it.title })
            lines[#lines + 1] = "done-project:" .. id
          end
        end
        doc.done_projects = json.array(done_projects)
      end
    end
    return seal(doc, builder.rev_of(lines)), nil
  end)
end

---The points of a learning tree as the documents carry them (`tasks.path`, `tasks.task_tree`): a flat list in document
---order, each point with its position, its own state and the one derived from its leaves, its progress and what is
---written on it.
---@param tree Tasks.LernTree
---@param lernbaum table  `tasks_nvim.lernbaum`
---@return table[]
local function node_entries(tree, lernbaum)
  return vim.tbl_map(function(n)
    local leaf = #n.children == 0
    return json.object({
      -- capability `xp`: a leaf's XP and where they come from, a suggestion for one without; the XP of every node
      -- when the tree has any
      xp = n.xp,
      xp_from = n.xp_from,
      xp_suggest = (leaf and not n.xp) and lernbaum.suggest_xp({ depth = n.depth }) or nil,
      xp_progress = tree.has_xp and xp_entry(n.xp_progress) or nil,
      index = n.index,
      line = n.line,
      depth = n.depth,
      parent = n.parent and n.parent.index or nil,
      children = #n.children,
      mark = n.mark,
      state = n.state,
      derived = n.derived,
      closed = n.closed,
      label = n.label,
      key = n.key,
      reason = n.reason,
      promoted = n.promoted,
      link = n.link,
      image = n.image,
      note = n.note,
      -- capability `optional_node_progress`: what the point's state is made of, its optional points left out (they
      -- stand apart in `optional_progress`, only when there are some below a point that has others too)
      progress = progress_entry(n.counted or n.progress),
      optional_progress = (n.counted and n.counted ~= n.progress) and progress_entry(
        n.opt_progress
      ) or nil,
      -- capability `path_hours`: the planned and taken hours of the point's line
      h = n.h_min and json.object({ min = n.h_min, max = n.h_max }) or nil,
      done_h = n.done_h,
      -- capability `optional_points`: the point is `{optional}`, or below one
      optional = n.in_optional or nil,
      -- capability `path_marks`: the machines the point is for (its own or its parent's), and `{safety}` on it or
      -- above it
      machine = n.machine_eff and vim.list_slice(n.machine_eff, 1) or nil,
      safety = n.safety_eff and true or nil,
      -- capability `path_needs_result`: a leaf that is an exercise with a `Nachweis` and no `Ergebnis` is learned with
      -- a result (the rule `node_set` refuses a plain `learned` by, as `needs_result` of `learn_next`)
      needs_result = (leaf and exercise.needs_result(n.note)) or nil,
    })
  end, tree.nodes)
end

---The problems of a learning tree (`path-...` codes), each with its line and, where it has one, its key.
---@param tree Tasks.LernTree
---@return table[]
local function problem_entries(tree)
  return vim.tbl_map(function(p)
    return json.object({ code = p.code, line = p.line, key = p.key, message = p.message })
  end, tree.problems)
end

---`tasks.path`: one learning path with its body (cut at `body_bytes`) and its tree as a flat list in document order:
---each point with its position (`index`, `parent`, `depth`), its own state and the one derived from its leaves, its
---progress, its key, reason, arrow, link, image and note, and the problems of the tree (`path-...` codes).
---@param id string
---@param opts? { root?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.path(id, opts)
  local area, slug, perr = vault.parse_id(tostring(id))
  if not area or not slug then
    return nil, bad_argument(perr or "expected <area>/<slug>")
  end
  local today = opts and opts.today or model.today()
  return fsio.read_scope(function()
    local root, rerr = vault.root(opts)
    if not root then
      return nil, rerr
    end
    local f, err = require("tasks_nvim.paths").find(id, { root = root })
    if not f then
      return nil, { code = "not_found", message = redact(root, tostring(err)), retryable = false }
    end
    local text = fsio.read(f.path) or ""
    local parsed = require("lib.nvim.markdown.frontmatter").parse(text)
    local body = parsed and parsed.body or ""
    -- capability `path_questions`: read from the whole body, before it is cut
    local selfcheck = require("tasks_nvim.selfcheck")
    local questions = selfcheck.texts(body)
    local truncated = #body > M.LIMITS.body_bytes
    if truncated then
      body = cut_text(body, M.LIMITS.body_bytes)
    end
    local lernbaum = require("tasks_nvim.lernbaum")
    local tree = f.tree or lernbaum.parse("")
    local doc = M.head("tasks.path", root)
    local req = require("tasks_nvim.requires")
    local idx = (req.names(f) or f.project) and req.index({ root = root }) or nil
    doc.path = json.object(path_entry(root, f, text, idx, nil, nil, today))
    doc.body = body
    doc.body_truncated = truncated
    doc.nodes = node_entries(tree, lernbaum)
    doc.progress = progress_entry(tree.progress)
    doc.tree_problems = problem_entries(tree)
    doc.self_check = json.object({
      questions = json.array(questions),
      min = selfcheck.MIN,
      max = selfcheck.MAX,
    })
    doc.xp = tree.has_xp and xp_entry(tree.xp) or nil
    -- capability `path_hours`: the sessions of `## Zeitplan` (the points with planned hours, `path_schedule.rows`),
    -- each with its hours, so a page can open a path's sessions; only when the path has hours
    if doc.path.hours then
      local learn = require("tasks_nvim.learn")
      doc.schedule = json.array(vim.tbl_map(function(r)
        local entry = json_hours(learn.point_hours(r.node))
        entry.index = r.index
        entry.key = r.key
        entry.label = r.label
        entry.result = r.result
        entry.state = r.state
        entry.closed = r.closed
        entry.total = r.total
        return entry
      end, require("tasks_nvim.path_schedule").rows(tree)))
    end
    -- the lines of `## Level` (capability `xp`), only when the file has the section
    local lv = f.levels
    if lv and lv.has_section then
      -- a held path (capability `requires`) keeps the line of the whole path open
      local st = req.hold_levels(f.level_state, idx and req.state(f, idx) or nil) or {}
      local all = vim.list_slice(lv.levels, 1)
      all[#all + 1] = lv.final
      doc.levels = vim.tbl_map(function(l)
        return json.object({
          ref = l.ref,
          number = l.number,
          line = l.line,
          kind = l.kind,
          threshold = l.threshold,
          name = l.name,
          badge = l.badge,
          reward = l.reward,
          given = l.given,
          reached = (st.reached or {})[l.ref] == true,
        })
      end, all)
      local problems = vim.list_extend(vim.list_slice(lv.problems, 1), st.problems or {})
      doc.level_problems = vim.tbl_map(function(p)
        return json.object({ code = p.code, line = p.line, message = p.message })
      end, problems)
    end
    local rev_lines = { f.id .. "\t" .. fsio.etag(text) }
    if doc.path.due_plan then
      rev_lines[#rev_lines + 1] = "due\t" .. doc.path.due_plan.in_days
    end
    vim.list_extend(rev_lines, task_xp_lines(f))
    vim.list_extend(rev_lines, requires_rev_lines({ f }, idx))
    return seal(doc, builder.rev_of(rev_lines)), nil
  end)
end

---`tasks.task_tree`: the learning tree of an open task, the section `## Lernpunkte` of its file (a point promoted from
---a path brings its subtree there, and the task can promote on): the same flat list of points as `tasks.path`, the
---version of the file (`etag`, the `if_match` of `node_set`, `promote` and `unpromote` with this task as the
---container), the progress and the problems of the tree. A task without the section has `has_tree: false` and no
---points.
---@param id string
---@param opts? { root?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.task_tree(id, opts)
  local area, slug, perr = vault.parse_id(tostring(id))
  if not area or not slug then
    return nil, bad_argument(perr or "expected <area>/<slug>")
  end
  return fsio.read_scope(function()
    local root, rerr = vault.root(opts)
    if not root then
      return nil, rerr
    end
    local task, err = require("tasks_nvim.mutate").find_open(id, root)
    if not task then
      return nil, { code = "not_found", message = redact(root, tostring(err)), retryable = false }
    end
    local text = fsio.read(task.path)
    if not text then
      return nil,
        { code = "not_found", message = redact(root, "cannot read " .. task.id), retryable = false }
    end
    local lernbaum = require("tasks_nvim.lernbaum")
    local tree = require("tasks_nvim.paths").task_file_tree(text, root)
    local doc = M.head("tasks.task_tree", root)
    doc.id = task.id
    doc.title = clip(task.title or "", M.LIMITS.title)
    doc.etag = fsio.etag(text)
    doc.has_tree = tree.has_section
    doc.nodes = node_entries(tree, lernbaum)
    doc.progress = progress_entry(tree.progress)
    doc.tree_problems = problem_entries(tree)
    doc.xp = tree.has_xp and xp_entry(tree.xp) or nil
    return seal(doc, builder.rev_of({ task.id .. "\t" .. doc.etag })), nil
  end)
end

-- ── milestones ───────────────────────────────────────────────────────────────

---A milestone as the documents carry it (`tasks.milestones` items, `tasks.milestone`): the head of its file, its
---progress over its members, whether it is overdue (a `due` before today, not reached, not parked), its version.
---@param root string
---@param m Tasks.Milestone
---@param text? string  # The file as read (its `etag`).
---@param p Tasks.MilestoneProgress
---@param today string
---@return table
local function milestone_entry(root, m, text, p, today)
  local statuses = require("tasks_nvim.milestones").STATUSES
  local status = vim.tbl_contains(statuses, m.status) and m.status or nil
  return json.object({
    id = m.id,
    area = m.area,
    slug = m.slug,
    title = clip(m.title, M.LIMITS.title),
    status = status,
    due = m.due,
    reached = m.reached,
    close = m.close,
    includes = vim.list_slice(m.includes, 1),
    progress = json.object({
      members = p.members,
      members_done = p.members_done,
      done = p.done,
      total = p.total,
    }),
    complete = p.complete,
    overdue = m.due ~= nil and status ~= "done" and status ~= "parked" and m.due < today,
    summary = clip(m.summary or "", M.LIMITS.summary),
    created = m.created,
    updated = m.updated,
    folder = m.folder or nil,
    file = relative(root, m.path) or vim.fs.basename(m.path),
    etag = text and fsio.etag(text) or nil,
    valid = m.valid ~= false and #(m.errors or {}) == 0,
    problems = vim.tbl_map(function(e)
      return redact(root, tostring(e))
    end, m.errors or {}),
  })
end

---The lines a milestone's `rev` takes from outside its file: the kind and state of each member and what it counts, so
---that a member finished or reopened elsewhere gives a new `rev`.
---@param m Tasks.Milestone
---@param cache Tasks.MilestoneCache
---@param counts Tasks.MilestoneCounts
---@return string[]
local function milestone_member_lines(m, cache, counts)
  local mod = require("tasks_nvim.milestones")
  local out = {}
  for _, id in ipairs(m.includes) do
    local member = mod.member(id, cache)
    local u = mod.units(member, counts)
    out[#out + 1] = ("member:%s\t%s\t%s\t%d/%d"):format(
      id,
      member.kind,
      member.state or "-",
      u.done,
      u.total
    )
  end
  return out
end

---`tasks.milestones`: the milestones of the vault or of one area (an area group stands for its members), each with its
---progress. The `rev` covers the files and the state of their members.
---@param params? { area?: string }
---@param opts? { root?: string, today?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.milestones(params, opts)
  params = params or {}
  return fsio.read_scope(function()
    local root, rerr = vault.root(opts)
    if not root then
      return nil, rerr
    end
    local names
    if params.area ~= nil then
      local scope = vault.area_scope(root, params.area)
      if not scope then
        return nil,
          {
            code = "not_found",
            message = "unknown area: " .. tostring(params.area),
            retryable = false,
          }
      end
      names = scope.areas
    else
      names = vim.tbl_map(function(a)
        return a.name
      end, vault.areas(root))
    end
    local mod = require("tasks_nvim.milestones")
    local today = (opts and opts.today) or model.today()
    local items, lines, incomplete = {}, {}, {}
    local cache, counts
    for _, name in ipairs(names) do
      local list, errs = mod.area(name, { root = root })
      for _, e in ipairs(type(errs) == "table" and errs or {}) do
        incomplete[#incomplete + 1] = redact(root, tostring(e))
      end
      for _, m in ipairs(list or {}) do
        -- the members are read once per document, and only when there is a milestone at all
        cache = cache or mod.cache(root)
        counts = counts or mod.counts(root)
        local text = fsio.read(m.path)
        local entry = milestone_entry(root, m, text, mod.progress(m, cache, counts), today)
        items[#items + 1] = entry
        lines[#lines + 1] = m.id .. "\t" .. (entry.etag or "")
        vim.list_extend(lines, milestone_member_lines(m, cache, counts))
      end
    end
    local doc = M.head("tasks.milestones", root)
    doc.items = items
    doc.incomplete = incomplete
    return seal(doc, builder.rev_of(lines)), nil
  end)
end

---`tasks.milestone`: one milestone with its body (cut at `body_bytes`), its members (kind, state, title, what each
---counts), its history (the lines of `## Verlauf`) and the members that are in it twice (`overlaps`).
---@param id string
---@param opts? { root?: string, today?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.milestone(id, opts)
  local area, slug, perr = vault.parse_id(tostring(id))
  if not area or not slug then
    return nil, bad_argument(perr or "expected <area>/<slug>")
  end
  return fsio.read_scope(function()
    local root, rerr = vault.root(opts)
    if not root then
      return nil, rerr
    end
    local mod = require("tasks_nvim.milestones")
    local m, err = mod.find(id, { root = root })
    if not m then
      return nil, { code = "not_found", message = redact(root, tostring(err)), retryable = false }
    end
    local text = fsio.read(m.path) or ""
    local parsed = require("lib.nvim.markdown.frontmatter").parse(text)
    local body = parsed and parsed.body or ""
    local truncated = #body > M.LIMITS.body_bytes
    if truncated then
      body = cut_text(body, M.LIMITS.body_bytes)
    end
    local cache, counts = mod.cache(root), mod.counts(root)
    local today = (opts and opts.today) or model.today()
    local doc = M.head("tasks.milestone", root)
    doc.milestone = milestone_entry(root, m, text, mod.progress(m, cache, counts), today)
    doc.body = body
    doc.body_truncated = truncated
    doc.members = vim.tbl_map(function(mid)
      local member = mod.member(mid, cache)
      local u = mod.units(member, counts)
      return json.object({
        id = mid,
        kind = member.kind,
        state = member.state,
        title = member.title and clip(member.title, M.LIMITS.title) or nil,
        done = u.done,
        total = u.total,
      })
    end, m.includes)
    doc.history = vim.tbl_map(function(line)
      return clip(line, M.LIMITS.summary)
    end, m.history)
    doc.overlaps = vim.tbl_map(function(o)
      return json.object({ id = o.id, via = o.via })
    end, mod.overlaps(m, cache))
    local rev_lines = { m.id .. "\t" .. fsio.etag(text) }
    vim.list_extend(rev_lines, milestone_member_lines(m, cache, counts))
    return seal(doc, builder.rev_of(rev_lines)), nil
  end)
end

---An error document.
---@type fun(err: Tasks.ContractError, root?: string): table
M.error_doc = builder.error_doc

---The canonical bytes of a document; one bigger than the limit is an error, never a cut-off document.
---@type fun(doc: table, opts?: { indent?: integer }): string|nil, Tasks.ContractError|nil
M.encode = builder.encode

---The document builder (head, seal, encode, error_doc) of this contract.
M.doc = builder

return M
