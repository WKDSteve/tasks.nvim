---@module 'tasks_nvim.ops'
---@brief The write door of the machine contract, `tasks-ops/1`: a list of operations, answered with one `tasks.result`.
---@description
--- A front end that is not the editor (an app, an agent) changes the vault only through here. A request is
---
---   { "schema": 1, "client_op_id": "c-81f2", "dry_run": false, "ops": [ { "op": "set", ... }, ... ] }
---
--- and the answer is a `tasks.result` with one entry per operation: what happened (`changed`, `unchanged`, `created`,
--- `done`, or `failed` with an error that says why), the version of the file before and after (`etag_before`,
--- `etag_after`), and for an undo the `inverse` operation. Operations:
---
---  - `set` { id, patch, if_match?, expect? }: change frontmatter keys; `null` in the patch removes a key.
---    `if_match` (the task's `etag`) and `expect` ({ key, value }) are checked UNDER the file lock, so two writers
---    cannot both win; a change of the relations (`blocked_by`, `after`, `plan`, `phase`) is judged first
---    (`tasks_nvim.edges`)
---  - `new` { area, title, fields?, body? }: create a task; `body` (text, at most 20000 characters) replaces the template
---    sections of the file; `fields` are the keys (kind, prio, effort, tags, category, severity, value, actor, model, due, start, repeat, repeat_from, repeat_after, summary,
---    refs, links, code, status, slug, after, plan, phase); `after`, `plan` and `phase` are judged as `set` judges them
---    (`tasks_nvim.edges`: a target that exists nowhere, a plan that is no plan file, a phase not in its `phase_order`)
---  - `reorder` { id, after?, before?, group?, basis?, area?, if_match? }: move a task inside its group (`batch.reorder`);
---    `basis = "work_order"` numbers the tasks the move has to number as `tasks.work_order` lists them
---  - `done` { id, confirm, done_in?, commits?, remind?, keep_plan? }: finish a task (`commits`: `repo@sha` entries added to the task's own; `keep_plan` true: do not finish the plan or project it was the last open member of, `plans_kept` names the plan). `confirm` is the token of `done_preview` for the version of the
---    file that was shown; a task that changed since is a `conflict`
---  - `tick_step` { id, n, done?, if_match? }: tick (`done` true, the default) or untick step `n` of the `## Plan` section of an
---    open task; a dropped step is refused; the answer has an `inverse`
---  - `add_steps` { id, steps, if_match? }: append open steps (one line of text each, at most 100) to the `## Plan`
---    section of an open task, numbered on from its last step; a task without the section gets one before its notes.
---    Existing steps stay as they were; the answer has an `inverse` (a `set_body` with the old text)
---  - `append_note` { id, text, if_match? }: add one dated line to the notes of an open task (`## Notizen` / `## Notes`,
---    made when missing); no `inverse`
---  - `set_section` { id, heading, text, if_match? }: set the section `heading` (`## ...`) of the body of an open task, or
---    of a finished one in `Backlog/`, to `text` (replacing a section of that heading, else added at the end; at most
---    32768 characters, no '## ' heading inside); the answer has an `inverse` when a section was replaced
---  - `set_body` { id, body, if_match? }: replace the text below the frontmatter of an open task (at most 100000 characters, no
---    control character but the line break and the tab; an empty text is allowed and leaves one blank line); the answer has an
---    `inverse` (the old text) when the old text is within the same limit
---  - `reopen` { id, status?, if_match? }: bring a finished task back to `ROADMAP/tasks` (status `open`, or the one
---    given), take its row out of the Backlog README; an open task is `unchanged`; a folder task is refused; no `inverse`
---  - `move_area` { id, to_area, if_match? }: a dry run answers the report of `moves.preview` (new id, conflicts, what names
---    the old id); without it the open task moves to the other area under the same slug and every `blocked_by`, `after`,
---    `refs` and plan `target` that named the old id names the new one, all or nothing (`moves.move`); the answer has an
---    `inverse` (`move_area` back, with the version of the moved file)
---  - `plan_new` { area, title, areas?, target?, phases?, gate?, status?, summary?, slug?, project?, phase? }: make a plan file
---    (`project` and `phase` put it into a project and a stage of it); a dry run names the id it would get and whether the
---    slug had to be changed (`plans.new`)
---  - `project_new` { area, title, areas?, target?, phases?, gate?, status?, summary?, slug?, template? }: make a project
---    file under `ROADMAP/projects/` (the same as `plan_new`, without `project` and `phase`; `template: "learning"`
---    writes a curriculum of learning paths with the generated block of its paths)
---  - `plan_set` / `project_set` { id, patch, if_match? }: change the frontmatter of an open plan or project file (`title`,
---    `status`, `areas`, `target`, `phase_order`, `gate`; a plan also `project`, `phase`; a project also `project_kind`); `null` or an empty value removes a
---    key; the change is judged as the file would read afterwards, a fault it brings refuses it with `problems`; the answer
---    has an `inverse`. A plan is finished with `plan_close`, not by `status: done`
---  - `path_set` { id, patch, if_match? }: the same for a learning path (`title`, `status`, `areas`, `target`, `project`,
---    `plan`, `phase`, `links`, `icon`, `cover`, `tags`)
---  - `path_xp` { id, points?, rewards?, if_match? }: the XP of several points and the rewards of the levels of a path in one
---    write, all or nothing (`points`: key or `#index` to XP, `rewards`: level number or `done` to text; `""` takes away)
---  - `path_from_draft` { area, text, slug? }: a whole learning path from the text of a draft (`tasks_nvim.path_draft`, what
---    `tasks path-new --from` does): checked as `check` checks a path, written only when nothing is wrong (at most 100000
---    characters; `slug` as `path_new` judges it). A draft with findings is an answer, not a failure of the request:
---    `ok` true, `outcome` `blocked`, nothing written, `draft.findings` name line, code, severity and message; a
---    dry run (the request's `dry_run`) answers the same and writes nothing. Points marked `{promote ...}` become tasks
---    (`draft.tasks`). Images and badges beside the draft cannot go along: one the vault does not hold is a finding.
---  - `plan_close` / `project_close` { id }: finish a plan or project by hand: refused (`invalid_argument`, the holders are in
---    `details.holding`) while a task of the plan, or a task of its own or a plan or learning path other than a parked
---    one of the project, is open; `plan_close` goes on to the project when the plan was its last; no `inverse`
---
---  - `view_save` { id | area (slug?), view, if_match? }: make or replace a saved view of the tasks (`tasks_nvim.views`: a small
---    file at `<area>/ROADMAP/views/<slug>.md`). `view` is `{ title, display, group_by, group_by2?, collapsed?, select? }`; with
---    `area` alone a new view is made under a name taken from the title, with `id` (`<area>/<slug>`, or `area` and `slug`) the
---    view of that name is replaced, and only on the version the caller read (`if_match`: a view that exists and no tag is a
---    `conflict`; a name that is free is made); the answer has an `inverse`
---  - `view_delete` { id, if_match }: delete a saved view, on the version read (a view is shared by every machine of the
---    vault: a delete without it could take away a change made elsewhere); the answer has an `inverse` (the view made again)
---  - `decision_add` { area, title, question, options, effects?, chosen, why, task?, refs?, weight?, reversible?, by? }:
---    record a decision a session made (`tasks_nvim.decisions`, one file under `<area>/ROADMAP/decisions/`)
---  - `decision_answer` { id, choice, follow?, if_match }: the person's word on it; `choice` is `{ ok = true }`,
---    `{ option, text? }` or `{ other }`. An answer that differs leaves a follow-up (`follow` in the entry), and nothing
---    is undone; no `inverse` (the answer is given again to change it). It grants no permission, deletion or release
---  - `attach` { id, from, name? }: the clipboard image (`from` `clipboard`) or the newest screenshot of the configured folders
---    (`latest`) becomes an asset of the task (a plain task becomes a folder task); the answer has `asset`, `link` and no
---    `inverse`. A request names no path of this machine; a dry run reads neither the clipboard nor a folder.
---    `from` `upload` takes the file `upload` (a plain name) from the folder the caller of the engine named with
---    `upload_dir`, and the asset is called `name` (a taken name gets a counter); with `exact` it is called `name` or
---    nothing is attached: a name the task has already is `exists`, in a dry run too (a file sent again after its
---    answer was lost arrives once)
---
---  - `milestone_new` { area, title, due?, includes?, close?, status?, summary?, slug? }: make a milestone under
---    `ROADMAP/milestones/` (`tasks_nvim.milestones`); `includes` must name tasks, plans, projects, paths or meetings of
---    this vault (`details.problems` names the others)
---  - `milestone_set` { id, patch, if_match? }: change `title`, `status`, `due`, `includes`, `close`, `summary`; `status`
---    `done` reaches it by hand (refused while a member is not done, `details.holding`); the answer has an `inverse`
---  - every operation that can finish or open a member of a milestone (`done`, `reopen`, `plan_close`, `project_close`,
---    `path_close`, `meeting_close`, `meeting_set`, `milestone_new`, `milestone_set`) brings the milestones in line
---    afterwards (`milestones.settle`): `milestones_reached` and `milestones_reopened` in its entry name what changed
---
---  - `contacts_import` { area, text, as, delimiter?, lang? }: make contacts of the text of a vCard or CSV file
---    (`contacts_io.import_text`); the entry carries its `report`, a duplicate mail is reported and never overwrites, a
---    dry run is the preview; no `inverse`
---
---  - `time_add` { area, date, entry, calendar?, tz?, if_match? }, `time_set` { id, patch, if_match? }, `time_remove` { id,
---    if_match? }: a calendar entry that is no meeting (`tasks_nvim.time_entries`, one file per day under `<area>/TIME/`;
---    an entry id is `<area>/<date>#<n>`, `if_match` the version of the day file); each answer has an `inverse`.
---    `calendar = "study"` adds to the private study time (`<area>/STUDY/`, ids `<area>/STUDY/<date>#<n>`; capability
---    `time_study`), which counts nowhere as work time; `time_set` and `time_remove` read it from the id. `path` of an
---    entry is the learning path, or the point of it, the time was spent on (capability `time_path`). With `point` (its
---    key or `#<position>`, beside a `path` without a key) the engine names the point, and gives it a key when it has
---    none; `path_if_match` is the version of the path file (capability `time_point`).
---    `time_import` { area, doc }: the entries of a `time-blocks/1` document, by day and key; an entry changed by hand
---    stays (`report.conflicts`); a dry run is the preview; no `inverse`. The text of an iCalendar file (`ics`) is
---    refused (`details.problem` `ics_overlay_only`): another program's calendar is an overlay, never vault data
---    `time_type_set` { id, patch, if_match }, `time_type_remove` { id, if_match }, `time_category_set`,
---    `time_category_remove`: the types and categories of the vault itself (`time-types.json`, `time_types_write`);
---    `id` is the name, `if_match` (required) the version of the file, `""` when there is none; `affected` in the
---    answer says which entries count otherwise; each answer has an `inverse` (capability `time_types_edit`)
---
---  - `meeting_new`, `meeting_set`, `meeting_close`, `meeting_capture`, `meeting_attend`, `meeting_followups`,
---    `board_save`: the meetings (`tasks_nvim.meeting_write`, docs/CONTRACT.md); `tick_step`, `add_steps`
---    (`section`), `append_note`, `set_section`, `set_body` and `attach` take a meeting id as well; `append_note`,
---    `set_section` and `set_body` take a contact id too (`contact_write.edit_text`; a failure is scrubbed of mail
---    addresses and numbers)
---
--- Rules the door keeps:
---  - **the shape is checked first**, for the whole request: an unknown operation or field, a wrong type, too many
---    operations is `invalid_argument` and nothing runs. After that every operation runs on its own: one that fails
---    does not stop the others (this is NOT all-or-nothing, and the answer never says "ok" for a part);
---  - **`dry_run`** checks everything - the patch, the version, the relations, the slug - and writes nothing; the
---    tasks, plans and projects earlier operations of the request would create count as the real run has them;
---  - **limits are kept on writing** (title 300, summary 1000, lists of 100, 300 characters an entry), and a `refs`
---    entry that is new must be a plain relative path (no `..`, no drive or network prefix, no colon but a line
---    suffix); entries the task already has stay as they are;
---  - **no path of this machine in an error**, ids only;
---  - the index of an area is written once at the end, however many tasks of it changed.
---
--- Not its job: parsing the request line (`api`), the documents of the read side (`contract`).

local batch = require("tasks_nvim.batch")
local claims = require("tasks_nvim.claims")
local contract = require("tasks_nvim.contract")
local done_flow = require("tasks_nvim.done_flow")
local edges = require("tasks_nvim.edges")
local errors = require("lib.nvim.contract.errors")
local contract_ops = require("lib.nvim.contract.ops")
local fm = require("lib.nvim.markdown.frontmatter")
local cut = require("tasks_nvim.cut")
local fsio = require("tasks_nvim.fsio")
local gitbusy = require("tasks_nvim.gitbusy")
local history = require("tasks_nvim.history")
local index = require("tasks_nvim.index")
local json = require("lib.nvim.json.canonical")
local model = require("tasks_nvim.model")
local moves = require("tasks_nvim.moves")
local mutate = require("tasks_nvim.mutate")
local scan = require("tasks_nvim.scan")
local sections = require("tasks_nvim.sections")
local questions = require("tasks_nvim.questions")
local steps = require("tasks_nvim.steps")
local vault = require("tasks_nvim.vault")
local wikilinks = require("tasks_nvim.wikilinks")

local M = {}

---The write door (`lib.nvim.contract.ops`), made at the bottom of this file.
---The handlers are inputs of `contract_ops.make`, so they reach the door only through the two helpers below.
---@type Lib.Contract.Ops
local door

---The entry of an operation that failed: `door.failure` with the root of this request (hidden in the message).
---@param ctx Tasks.OpsCtx
---@param err any
---@param info? table
---@return table
local function fail(ctx, err, info)
  return door.failure(ctx.root, err, info)
end

---The entry of an operation refused with a code of its own (`door.refuse`).
---@param code string
---@param message string
---@param details? table
---@return table
local function refuse(code, message, details)
  return door.refuse(code, message, details)
end

---The operations, in the order the documentation names them.
M.OPS = {
  "set",
  "new",
  "reorder",
  "done",
  "move_area",
  "plan_new",
  "plan_set",
  "plan_close",
  "project_new",
  "project_set",
  "project_close",
  "tick_step",
  "add_steps",
  "answer",
  "append_note",
  "reopen",
  "set_body",
  "set_section",
  "view_save",
  "view_delete",
  "attach",
  "decision_add",
  "decision_answer",
  "claim",
  "release",
  "history_record",
  "meeting_new",
  "meeting_set",
  "meeting_close",
  "meeting_capture",
  "meeting_attend",
  "meeting_followups",
  "board_save",
  "chapters_set",
  "path_new",
  "path_set",
  "path_close",
  "node_set",
  "promote",
  "unpromote",
  "path_reward",
  "path_levels",
  "path_questions",
  "question_answer",
  "path_xp",
  "path_from_draft",
  "milestone_new",
  "milestone_set",
  "contact_new",
  "contact_set",
  "contact_delete",
  "contacts_import",
  "time_add",
  "time_set",
  "time_remove",
  "time_attach",
  "time_detach",
  "time_log",
  "time_import",
  "time_type_set",
  "time_type_remove",
  "time_category_set",
  "time_category_remove",
  "checklist_new",
  "checklist_set",
  "checklist_delete",
  "entry_add",
  "entry_set",
  "entry_delete",
  "entry_move",
  "entry_relist",
  "entry_promote",
  "entry_from_item",
  "entry_to_item",
  "task_delete",
}

---The operations after which the milestones are brought in line (`milestones.settle`); `done` does it in its flow.
---@type table<string, boolean>
local SETTLES = {
  reopen = true,
  plan_close = true,
  project_close = true,
  path_close = true,
  meeting_close = true,
  meeting_set = true,
  milestone_new = true,
  milestone_set = true,
}

---Longest `client_op_id`.
M.MAX_CLIENT_OP_ID = 64

---Longest `body` of `new`, in characters.
M.MAX_BODY = 20000

---Longest `body` of `set_body`, in characters (the text a task file may grow to is not bounded by `new`).
M.MAX_SET_BODY = 100000
-- A section of `set_section` (a review, a proposal): at most this many characters, its heading at most 200.
M.MAX_SECTION = 32768

---Longest `text` of `path_from_draft`, in characters (a whole learning path file; the limit of `set_body`).
M.MAX_DRAFT = 100000

---Longest entry of a list value (a tag, a ref, an id).
M.MAX_ENTRY = 300

---Longest `text` of `contacts_import`, in bytes (the request itself is at most 256 KiB).
M.MAX_IMPORT_TEXT = 240000

---Who acts and whether a claim of somebody else may be passed: carried by every operation that changes an open task
---(`tasks_nvim.claims`; the answer to a claimed task is `conflict` with the owner's name in the message).
local CLAIM_FIELDS = { by = "string", force = "boolean", note = "string" }

---What each operation may carry, and of what type. A field that is not listed is refused.
---@type table<string, table<string, string>>
local FIELDS = {
  set = { id = "string", patch = "object", if_match = "string", expect = "object" },
  new = { area = "string", title = "string", fields = "object", body = "string" },
  reorder = {
    id = "string",
    after = "string",
    before = "string",
    group = "string",
    basis = "string",
    area = "string",
    if_match = "string",
  },
  done = {
    id = "string",
    confirm = "string",
    done_in = "strings",
    commits = "strings",
    remind = "string",
    outcome = "string",
    outcome_reason = "string",
    ci = "string",
    worked_on = "strings",
    finished_on = "string",
    ack = "boolean",
    keep_plan = "boolean",
  },
  move_area = { id = "string", to_area = "string", if_match = "string" },
  tick_step = {
    id = "string",
    n = "integer",
    done = "boolean",
    section = "string",
    if_match = "string",
  },
  add_steps = { id = "string", steps = "strings", section = "string", if_match = "string" },
  answer = {
    id = "string",
    question = "string",
    option = "integer",
    clear = "boolean",
    if_match = "string",
  },
  append_note = { id = "string", text = "string", if_match = "string" },
  reopen = { id = "string", status = "string", if_match = "string" },
  set_body = { id = "string", body = "string", if_match = "string" },
  set_section = { id = "string", heading = "string", text = "string", if_match = "string" },
  view_save = {
    id = "string",
    area = "string",
    slug = "string",
    view = "object",
    if_match = "string",
  },
  view_delete = { id = "string", if_match = "string" },
  decision_add = {
    area = "string",
    title = "string",
    question = "string",
    options = "strings",
    effects = "strings",
    chosen = "integer",
    why = "string",
    task = "string",
    refs = "strings",
    weight = "string",
    reversible = "boolean",
    by = "string",
  },
  decision_answer = { id = "string", choice = "object", follow = "string", if_match = "string" },
  attach = {
    id = "string",
    from = "string",
    name = "string",
    upload = "string",
    exact = "boolean",
    kind = "string",
  },
  claim = {
    id = "string",
    by = "string",
    ["for"] = "string",
    renew = "boolean",
    force = "boolean",
    note = "string",
  },
  release = { id = "string", by = "string", force = "boolean", note = "string", status = "string" },
  plan_new = {
    area = "string",
    title = "string",
    areas = "strings",
    target = "string",
    phases = "strings",
    gate = "string",
    status = "string",
    summary = "string",
    slug = "string",
    project = "string",
    phase = "string",
    links = "strings",
    icon = "string",
    cover = "string",
    template = "string",
    release = "strings",
  },
  project_new = {
    area = "string",
    title = "string",
    areas = "strings",
    target = "string",
    phases = "strings",
    gate = "string",
    status = "string",
    summary = "string",
    slug = "string",
    links = "strings",
    icon = "string",
    cover = "string",
    template = "string",
    requires = "strings",
    requires_gate = "string",
    release = "strings",
  },
  plan_set = { id = "string", patch = "object", if_match = "string" },
  project_set = { id = "string", patch = "object", if_match = "string" },
  plan_close = { id = "string" },
  project_close = { id = "string" },
  path_new = {
    area = "string",
    title = "string",
    areas = "strings",
    target = "string",
    status = "string",
    summary = "string",
    slug = "string",
    project = "string",
    plan = "string",
    phase = "string",
    links = "strings",
    icon = "string",
    cover = "string",
    template = "string",
    requires = "strings",
    requires_gate = "string",
  },
  path_set = { id = "string", patch = "object", if_match = "string" },
  path_close = { id = "string" },
  node_set = {
    id = "string",
    point = "string",
    state = "string",
    reason = "string",
    note = "string",
    result = "string",
    xp = "integer",
    xp_clear = "boolean",
    h = "string",
    done_h = "string",
    ack = "boolean",
    if_match = "string",
  },
  path_reward = { id = "string", level = "string", given = "boolean", if_match = "string" },
  path_levels = { id = "string", levels = "object", if_match = "string" },
  path_questions = { id = "string", add = "strings", remove = "strings", if_match = "string" },
  question_answer = { id = "string", key = "string", known = "boolean" },
  path_xp = { id = "string", points = "object", rewards = "object", if_match = "string" },
  path_from_draft = { area = "string", text = "string", slug = "string" },
  milestone_new = {
    area = "string",
    title = "string",
    due = "string",
    includes = "strings",
    close = "string",
    status = "string",
    summary = "string",
    slug = "string",
  },
  milestone_set = { id = "string", patch = "object", if_match = "string" },
  contact_new = {
    id = "string",
    area = "string",
    name = "string",
    fields = "object",
    body = "string",
    slug = "string",
    lang = "string",
  },
  contact_set = { id = "string", patch = "object", if_match = "string" },
  contact_delete = { id = "string", if_match = "string" },
  contacts_import = {
    area = "string",
    text = "string",
    as = "string",
    delimiter = "string",
    lang = "string",
  },
  time_add = {
    id = "string",
    area = "string",
    date = "string",
    entry = "object",
    calendar = "string",
    tz = "string",
    if_match = "string",
    point = "string",
    path_if_match = "string",
  },
  time_set = {
    id = "string",
    patch = "object",
    if_match = "string",
    point = "string",
    path_if_match = "string",
  },
  time_remove = { id = "string", if_match = "string", previous = "object" },
  time_attach = {
    id = "string",
    from = "string",
    upload = "string",
    name = "string",
    kind = "string",
    exact = "boolean",
    if_match = "string",
    aid = "string",
  },
  time_detach = {
    id = "string",
    name = "string",
    kind = "string",
    if_match = "string",
  },
  time_log = {
    area = "string",
    date = "string",
    text = "string",
    at = "string",
    ["end"] = "string",
    type = "string",
    title = "string",
    tags = "strings",
    calendar = "string",
    tz = "string",
    if_match = "string",
  },
  time_type_set = { id = "string", patch = "object", if_match = "string" },
  time_type_remove = { id = "string", if_match = "string" },
  time_category_set = { id = "string", patch = "object", if_match = "string" },
  time_category_remove = { id = "string", if_match = "string" },
  time_import = {
    area = "string",
    doc = "object",
    ics = "string",
    tz = "string",
    type = "string",
    reason = "string",
    source = "string",
  },
  checklist_new = { id = "string", title = "string", fields = "object" },
  checklist_set = { id = "string", title = "string", if_match = "string" },
  checklist_delete = { id = "string" },
  entry_add = {
    list = "string",
    id = "string",
    title = "string",
    tags = "strings",
    body = "string",
    fields = "object",
  },
  entry_set = {
    id = "string",
    title = "string",
    done = "boolean",
    done_on = "string",
    tags = "strings",
    body = "string",
    favorite = "boolean",
    parent = "string",
    if_match = "string",
  },
  entry_delete = { id = "string", if_match = "string" },
  task_delete = { id = "string", if_match = "string" },
  entry_move = { id = "string", before = "string", after = "string", if_match = "string" },
  entry_relist = { id = "string", list = "string", fields = "object", if_match = "string" },
  entry_promote = {
    id = "string",
    area = "string",
    if_match = "string",
    lang = "string",
    children = "string",
  },
  entry_from_item = { id = "string", item = "integer", created = "string", if_match = "string" },
  entry_to_item = { id = "string", at = "integer", if_match = "string" },
  promote = {
    container = "string",
    point = "string",
    area = "string",
    title = "string",
    actor = "string",
    if_match = "string",
  },
  -- `id` (the promoted task) is what the inverse of `promote` names for the reader; the point decides
  unpromote = { id = "string", container = "string", point = "string", if_match = "string" },
  history_record = {},
  meeting_new = {
    area = "string",
    title = "string",
    fields = "object",
    body = "string",
    slug = "string",
    lang = "string",
    prep = "boolean",
    prep_title = "string",
  },
  meeting_set = { id = "string", patch = "object", if_match = "string" },
  meeting_close = { id = "string", result = "string", if_match = "string" },
  meeting_capture = { id = "string", entry = "object", if_match = "string" },
  meeting_attend = {
    id = "string",
    n = "integer",
    name = "string",
    present = "boolean",
    if_match = "string",
  },
  meeting_followups = { id = "string", n = "integer", area = "string", fields = "object" },
  board_save = {
    id = "string",
    name = "string",
    format = "string",
    upload = "string",
    preview = "string",
    if_match = "string",
  },
  chapters_set = {
    id = "string",
    asset = "string",
    chapters = "object",
    if_match = "string",
    restore = "boolean",
  },
}

for _, name in ipairs({
  "set",
  "reorder",
  "done",
  "move_area",
  "tick_step",
  "add_steps",
  "answer",
  "append_note",
  "reopen",
  "set_body",
  "set_section",
  "attach",
  "task_delete",
}) do
  FIELDS[name] = vim.tbl_extend("error", FIELDS[name], CLAIM_FIELDS)
end

---@param names table<string, any>
---@return string
local function sorted_names(names)
  local out = vim.tbl_keys(names)
  table.sort(out)
  return table.concat(out, ", ")
end

---The plain keys `new` takes in `fields`.
---@type table<string, boolean>
local NEW_FIELDS = {
  kind = true,
  prio = true,
  effort = true,
  tags = true,
  category = true,
  scope = true,
  severity = true,
  waits_for = true,
  value = true,
  xp = true,
  actor = true,
  model = true,
  summary = true,
  refs = true,
  links = true,
  cloud_refs = true,
  code = true,
  icon = true,
  cover = true,
  status = true,
  slug = true,
  after = true,
  plan = true,
  project = true,
  phase = true,
  touches = true,
  due = true,
  start = true,
  ["repeat"] = true,
  repeat_from = true,
  repeat_after = true,
}
M.NEW_FIELDS = NEW_FIELDS

---The keys of `NEW_FIELDS` that are relations: judged by `edges.validate` before the file is made.
local NEW_RELATIONS = { "after", "plan", "project", "phase", "touches" }

-- ── what a front end may write ───────────────────────────────────────────────

-- `has_control` and `too_long` are the contract's own (lib.nvim.contract.ops): a NUL byte, a raw C1 byte and invalid
-- UTF-8 are refused there, and the echo of a refused value is printable. One rule for every front end, not a copy.
local too_long = contract_ops.too_long

---A value over the limits the contract keeps, as a message; nil when it is fine.
---@param key string
---@param value any
---@return string|nil
local function over_limit(key, value)
  local limits = contract.LIMITS
  if key == "title" and too_long(value, limits.title) then
    return ("title is longer than %d characters"):format(limits.title)
  elseif key == "summary" and too_long(value, limits.summary) then
    return ("summary is longer than %d characters"):format(limits.summary)
  elseif type(value) == "table" and value ~= vim.NIL then
    if #value > limits.list_items then
      return ("%s has more than %d entries"):format(key, limits.list_items)
    end
    for _, entry in ipairs(value) do
      if too_long(entry, M.MAX_ENTRY) then
        return ("an entry of %s is longer than %d characters"):format(key, M.MAX_ENTRY)
      end
    end
  elseif too_long(value, M.MAX_ENTRY) and key ~= "title" and key ~= "summary" then
    return ("%s is longer than %d characters"):format(key, M.MAX_ENTRY)
  end
  return nil
end

local has_control = contract_ops.has_control

---The namespaces a ref `<ns>:<key>` may name through the door: what other tools put into `refs:` to find their task again
---(`testing-finding:<fp>` of testing.nvim, `rules-target:<folder>` of rules.nvim; `find` looks them up). A namespace that
---is not listed here is refused like any other colon.
---@type table<string, boolean>
M.REF_NAMESPACES = { ["rules-target"] = true, ["testing-finding"] = true }

---Longest key of a namespaced ref.
M.MAX_NAMESPACE_KEY = 200

---Why a `refs` entry may not be written by a front end that is not the author, or nil: a plain relative path (with an
---optional line or range suffix), a `repo@commit`, an id, or a ref of a registered namespace (`<ns>:<key>`, a key of
---letters, digits and `. _ / -` with no `..` segment). No `..`, no drive or network prefix, no absolute path,
---no control character, no colon but the position suffix.
---@param ref string
---@return string|nil reason
local function bad_ref(ref)
  if ref:find("%c") then
    return "a control character"
  end
  local ns, key = ref:match("^([%a][%w-]*):(.+)$")
  if ns and M.REF_NAMESPACES[ns] then
    if #key > M.MAX_NAMESPACE_KEY or not key:match("^[%w._/-]+$") then
      return "a key of this namespace that is not letters, digits and . _ / -"
    end
    for seg in key:gmatch("[^/]+") do
      if seg == ".." then
        return "a '..' segment"
      end
    end
    if key:match("^/") then
      return "an absolute path"
    end
    return nil
  end
  if ref:match("^%a:") then
    return "a drive prefix"
  end
  if ref:match("^[/\\]") then
    return "an absolute or network path"
  end
  for seg in (ref:gsub("\\", "/")):gmatch("[^/]+") do
    if seg == ".." then
      return "a '..' segment"
    end
  end
  if ref:find(":", 1, true) then
    local path = ref:match("^(.-):%d+:%d+$")
      or ref:match("^(.-):%d+%-%d+$")
      or ref:match("^(.-):%d+$")
    if not path or path:find(":", 1, true) then
      return "a colon that is not a line suffix"
    end
  end
  return nil
end

---@param s string
---@return string
local function clip(s)
  return vim.fn.strchars(s) > 40 and (vim.fn.strcharpart(s, 0, 39) .. "\226\128\166") or s
end

-- ── one operation ────────────────────────────────────────────────────────────

---@class Tasks.OpsCtx
---@field root string
---@field today string
---@field dry boolean
---@field touched table<string, boolean>   # Areas whose index must be written.
---@field written table<string, Tasks.OwnWrites>   # What this request wrote to the files of tasks it was not about, by id.
---@field claimed table<string, string>   # A dry run: the new id an earlier `move_area` of the request takes -> its old id.
---@field created table<string, Tasks.PendingTask>   # A dry run: the tasks earlier `new` operations would create.
---@field drafts table<string, Tasks.DraftTask>   # A dry run: the files of those tasks, for later operations on them.
---@field files table<string, Tasks.PendingFile>   # A dry run: the plans and projects earlier `plan_new`/`project_new` would create.
---@field defer_stale_refs? boolean   # The editor: marker blocks recorded with `--stale=refs` stay as they are (no `git log`).
---@field attach? Tasks.AttachSourceOpts   # Specs: a fake clipboard; the folders of `attach_dirs` (`api`), never of an operation.

---The writes of this request to the file of a task it was not about, as one unbroken row: each began at the version the
---one before left. A write that began at another version found a change of somebody else, and the row starts anew.
---@class Tasks.OwnWrites
---@field from table<string, true>  # The versions the row began at or went through.
---@field first string
---@field last string

---@param ctx Tasks.OpsCtx
---@param id string
---@param before string
---@param after string
local function own_write(ctx, id, before, after)
  local row = ctx.written[id]
  if not row or row.last ~= before then
    row = { from = {}, first = before, last = after }
    ctx.written[id] = row
  end
  row.from[before] = true
  row.last = after
end

---Follow writes to the files of other tasks, and name them for the answer: one entry per task, from the version before
---the first write to the one after the last.
---@param ctx Tasks.OpsCtx
---@param writes { id: string, before: string, after: string }[]
---@return table[]|nil versions  # `{ id, etag_before, etag_after }`; nil when there were none
local function follow_writes(ctx, writes)
  local versions, listed = {}, {}
  for _, w in ipairs(writes) do
    own_write(ctx, w.id, w.before, w.after)
    local seen = listed[w.id]
    if seen and seen.etag_after == w.before then
      seen.etag_after = w.after
    elseif seen then
      seen.etag_before, seen.etag_after = w.before, w.after
    else
      listed[w.id] = { id = w.id, etag_before = w.before, etag_after = w.after }
      versions[#versions + 1] = listed[w.id]
    end
  end
  return #versions > 0 and versions or nil
end

---The same for the links `relink.follow` mended.
---@param ctx Tasks.OpsCtx
---@param relinked? Tasks.RelinkResult
---@return table[]|nil versions
local function follow_relinked(ctx, relinked)
  local writes = {}
  for _, v in ipairs(relinked and relinked.versions or {}) do
    local id = moves.task_of(ctx.root, v.path)
    if id and v.before ~= v.after then
      writes[#writes + 1] = { id = id, before = v.before, after = v.after }
    end
  end
  return follow_writes(ctx, writes)
end

---The version a caller's `if_match` stands for now: the caller saw the file before this request wrote to it, and
---nobody else changed it since. Any other version stays as it is, so the check against the file still refuses it.
---@param ctx Tasks.OpsCtx
---@param id any
---@param if_match any
---@return any
local function current_version(ctx, id, if_match)
  local row = if_match ~= nil and ctx.written[id] or nil
  return row and row.from[if_match] and row.last or if_match
end

---A failure from `mutate` whose reason has no code: its validation messages are all about the request.
---@param ctx Tasks.OpsCtx
---@param err any
---@param info? table
---@return table
local function mutate_failure(ctx, err, info)
  local entry = fail(ctx, err, info)
  if entry.error.code == "internal" then
    entry.error.code = "invalid_argument"
  end
  if type(info) == "table" and type(info.details) == "table" then
    -- what a front end shows besides the message (a refused phase: `vault.slug_error`)
    local details = vim.tbl_extend("force", entry.error.details or {}, info.details)
    entry.error.details = json.object(details)
  end
  return entry
end

---@param ctx Tasks.OpsCtx
---@param path string
---@return string
local function rel(ctx, path)
  return contract.relative(ctx.root, path) or vim.fs.basename(path)
end

---@param path string
---@return string|nil
local function etag_of_file(path)
  local text = fsio.read(path)
  return text and fsio.etag(text) or nil
end

---The ids earlier operations of a dry run would take (tasks of `new`, plans, projects and paths of `plan_new`,
---`project_new`, `path_new`): one namespace per area, so a later operation does not pick the same slug; nil in a real
---run (the files are on disk by then).
---@param ctx Tasks.OpsCtx
---@return table<string, true>|nil
local function reserved_ids(ctx)
  if not ctx.dry then
    return nil
  end
  local ids = {}
  for _, pending in ipairs({ ctx.created, ctx.files }) do
    for id in pairs(pending) do
      ids[id] = true
    end
  end
  return ids
end

---The resolver of bare `[[slug]]` wikilinks for an operation: in a dry run it also knows the tasks, plans and projects
---earlier operations of the request would create (the real run has made them by then); nil otherwise (the vault's own).
---@param ctx Tasks.OpsCtx
---@return Tasks.LinkResolver|nil
local function link_resolver(ctx)
  if not ctx.dry or (next(ctx.created) == nil and next(ctx.files) == nil) then
    return nil
  end
  local disk = wikilinks.resolver(ctx.root)
  return {
    root = disk.root,
    candidates = function(slug)
      local ids = vim.list_extend({}, disk.candidates(slug))
      for _, pending in ipairs({ ctx.created, ctx.files }) do
        for id, node in pairs(pending) do
          if node.slug == slug and not vim.tbl_contains(ids, id) then
            ids[#ids + 1] = id
          end
        end
      end
      table.sort(ids)
      return ids
    end,
    path = function(id)
      local node = ctx.created[id] or ctx.files[id]
      return node and node.path or disk.path(id)
    end,
  }
end

---The tasks earlier `new` operations of a dry run would create, as files later operations work on; nil in a real run
---(the files are on disk by then).
---@param ctx Tasks.OpsCtx
---@return table<string, Tasks.DraftTask>|nil
local function drafts_of(ctx)
  return ctx.dry and ctx.drafts or nil
end

---Whether `id` names a meeting (`<area>/MEETINGS/<slug>.md`, either form): an id is one file of the area, so a task a
---dry run would create under it is no meeting.
---@param ctx Tasks.OpsCtx
---@param id any
---@return boolean
local function is_meeting(ctx, id)
  if type(id) ~= "string" or (ctx.dry and ctx.drafts[id]) then
    return false
  end
  local area, slug = vault.parse_id(id)
  if not area or not slug or not vault.valid_area(area) or not vault.has_area(ctx.root, area) then
    return false
  end
  -- an occurrence of a series without a file yet is a meeting too: the first change gives it its file
  return vault.resolve_meeting(ctx.root, area, slug) ~= nil
    or require("tasks_nvim.meetings").occurrence(ctx.root, area, slug) ~= nil
end

---The answer of a contact operation that failed. A contact holds personal data of third parties: the message is
---scrubbed of mail addresses and phone numbers whatever its source (`contacts.scrub`), also in a conflict.
---@param ctx Tasks.OpsCtx
---@param err any
---@param info table|nil
---@return table
local function contact_failure(ctx, err, info)
  local contacts = require("tasks_nvim.contacts")
  local message = contacts.scrub(contract.redact(ctx.root, tostring(err)))
  if info and info.code == "conflict" then
    return refuse("conflict", message, { actual = info.actual, expected = info.expected })
  end
  if info and info.code then
    -- the details name what was refused (the word a slug was refused for): scrubbed like the message; a value that held
    -- an address or a number takes its suggestion along (`rick-example-org` is the address in the form of a slug)
    local details = info.details
    if type(details) == "table" then
      local clean, personal = {}, false
      for k, v in pairs(details) do
        if type(v) == "string" then
          local s = contacts.scrub(contract.redact(ctx.root, v))
          personal = personal or s ~= v
          clean[k] = s
        else
          clean[k] = v
        end
      end
      if personal and clean.suggestion ~= nil then
        message = message:gsub("; try '[^']*'", "")
        clean.suggestion = nil
      end
      details = clean
    end
    return refuse(info.code, message, details)
  end
  return refuse("io", message)
end

---Whether `id` names a contact (`<area>/CONTACTS/<slug>.md`, either form); a task a dry run would create under it is
---none.
---@param ctx Tasks.OpsCtx
---@param id any
---@return boolean
local function is_contact(ctx, id)
  if type(id) ~= "string" or (ctx.dry and ctx.drafts[id]) then
    return false
  end
  local area, slug = vault.parse_id(id)
  if not area or not slug or not vault.valid_area(area) or not vault.has_area(ctx.root, area) then
    return false
  end
  return vault.resolve_contact(ctx.root, area, slug) ~= nil
end

---Change the text of a task (`mutate.edit_text`), of a meeting (`meeting_write.edit`, `meeting_transform` when
---given: a meeting has other sections than a task) or of a contact (`contact_write.edit_text`, with `transform`: its
---notes are the section a task's are; only when `opts.contact` lets it, so a contact gets no steps). The result has the same shape; a meeting's says `location = "meeting"`, a
---contact's `location = "contact"`, and the `info` of a contact's failure `contact = true` (`text_failure`).
---@param id string
---@param ctx Tasks.OpsCtx
---@param transform fun(text: string): string|nil, string|nil, any
---@param opts table  # The options of `mutate.edit_text`, and `contact` (a contact may be the file).
---@param meeting_transform? fun(text: string, meeting: Tasks.Meeting): string|nil, string|nil, any
---@return table|nil
---@return any
---@return table|nil
local function edit_text_of(id, ctx, transform, opts, meeting_transform)
  if is_meeting(ctx, id) then
    local r, err, info =
      require("tasks_nvim.meeting_write").edit(id, meeting_transform or transform, {
        root = ctx.root,
        today = ctx.today,
        if_match = opts.if_match,
        dry_run = ctx.dry,
      })
    if r then
      r.location = "meeting"
    end
    return r, err, info
  end
  if opts.contact and is_contact(ctx, id) then
    local r, err, info = require("tasks_nvim.contact_write").edit_text(id, transform, {
      root = ctx.root,
      today = ctx.today,
      if_match = opts.if_match,
      dry_run = ctx.dry,
    })
    if not r then
      info = type(info) == "table" and info or {}
      info.contact = true
      return nil, err, info
    end
    r.location = "contact"
    return r, err, info
  end
  return mutate.edit_text(id, transform, opts)
end

---The answer of a text operation that failed: a contact's message is scrubbed (`contact_failure`), any other is
---`mutate_failure`'s.
---@param ctx Tasks.OpsCtx
---@param err any
---@param info table|nil
---@return table
local function text_failure(ctx, err, info)
  if type(info) == "table" and info.contact then
    return contact_failure(ctx, err, info)
  end
  return mutate_failure(ctx, err, info)
end

---The relations a patch sets, in the shape `edges.validate` takes.
---@param pairs_ table[]
---@return Tasks.EdgeProposal
local function proposal_of(pairs_)
  ---@type Tasks.EdgeProposal
  local proposal = {}
  for _, kv in ipairs(pairs_) do
    local key, value = kv[1], kv[2]
    if key == "blocked_by" or key == "after" or key == "touches" then
      proposal[key] = value == vim.NIL and {} or (type(value) == "table" and value or { value })
    elseif key == "plan" or key == "project" or key == "phase" then
      -- `false` removes the relation (`x and false or y` would yield `y`, so spell it out)
      if value == vim.NIL then
        proposal[key] = false
      else
        proposal[key] = value
      end
    end
  end
  return proposal
end

---The routines a write started (`repeat_after`, `routine_after.settle`): their ids join `changed`, their areas are
---indexed with the others. Nil when none started, so a result without one reads as before.
---@param ctx Tasks.OpsCtx
---@param started? { id: string, due: string, after: string }[]
---@param changed string[]
---@return table[]|nil
local function routines_written(ctx, started, changed)
  if type(started) ~= "table" or #started == 0 then
    return nil
  end
  local out = {}
  for _, r in ipairs(started) do
    changed[#changed + 1] = r.id
    local area = r.id:match("^([^/]+)/")
    if area then
      ctx.touched[area] = true
    end
    out[#out + 1] = json.object({ id = r.id, due = r.due, after = r.after })
  end
  return out
end

---A write that took the learning point of its task along (`set` to or from `blocked`, `reopen`): the container is
---one more changed document, and its area's overview may list it.
---@param ctx Tasks.OpsCtx
---@param point { container: string, changed: boolean }|nil
---@param changed string[]
local function point_written(ctx, point, changed)
  if not (point and point.changed) then
    return
  end
  local carea = point.container:match("^([^/]+)/")
  if carea then
    ctx.touched[carea] = true
  end
  changed[#changed + 1] = point.container
end

---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_set(op, ctx)
  local id = op.id
  if id == nil or op.patch == nil then
    return refuse("invalid_argument", "set needs id and patch")
  end
  local resolver = link_resolver(ctx)
  local pairs_, perr, pdetails =
    mutate.check_patch(op.patch, { root = ctx.root, link_resolver = resolver })
  if not pairs_ then
    return refuse("invalid_argument", tostring(perr), pdetails)
  end
  local task, ferr = mutate.find_open(id, ctx.root, drafts_of(ctx))
  if not task then
    -- A reminder, the CI state and the commits may be set and taken away on a finished task (bookkeeping,
    -- `mutate.BOOKKEEPING`); nothing else of it may change.
    local finished, finished_err = mutate.find_finished_for(id, op.patch, ctx.root, ferr)
    if not finished then
      return fail(ctx, finished_err)
    end
    task = finished
  end
  for _, kv in ipairs(pairs_) do
    -- first the characters, then the length: `strchars` cannot take a NUL byte
    if has_control(kv[2]) then
      return refuse("invalid_argument", kv[1] .. " contains a control character")
    end
    local over = over_limit(kv[1], kv[2])
    if over then
      return refuse("payload_too_large", over)
    end
    if kv[1] == "refs" and kv[2] ~= vim.NIL then
      local known = {}
      for _, r in ipairs(task.refs or {}) do
        known[r] = true
      end
      for _, ref in ipairs(kv[2]) do
        local why = not known[ref] and bad_ref(ref)
        if why then
          return refuse("invalid_argument", ("refs: '%s' has %s"):format(clip(ref), why))
        end
      end
    end
  end
  local expect
  if op.expect ~= nil then
    local key = op.expect.key
    if type(key) ~= "string" or not vim.tbl_contains(mutate.SETTABLE, key) then
      return refuse("invalid_argument", "expect.key must be one of the keys set can change")
    end
    local value = op.expect.value
    expect = { key = key, value = value ~= vim.NIL and value or nil }
  end
  local proposal = proposal_of(pairs_)
  if next(proposal) ~= nil then
    local problems, eerr = edges.validate(
      task.id,
      proposal,
      { root = ctx.root, pending = ctx.created, pending_files = ctx.files }
    )
    if not problems then
      return fail(ctx, eerr)
    end
    if #problems > 0 then
      return refuse("invalid_argument", problems[1].message, { problems = problems })
    end
  end
  local r, err, info = mutate.set(id, op.patch, {
    root = ctx.root,
    today = ctx.today,
    index = false,
    if_match = op.if_match,
    expect = expect,
    dry_run = ctx.dry,
    link_resolver = resolver,
    drafts = drafts_of(ctx),
  })
  if not r then
    return mutate_failure(ctx, err, info)
  end
  local entry = {
    ok = true,
    id = r.id,
    outcome = r.changed and (ctx.dry and "would_change" or "changed") or "unchanged",
    etag_before = r.etag_before,
    etag_after = (not ctx.dry) and r.etag_after or nil,
    changed_ids = (r.changed and not ctx.dry) and { r.id } or {},
  }
  if r.changed and not ctx.dry then
    -- the overview of an area lists the open tasks: a finished one is not in it
    if task.location ~= "backlog" then
      ctx.touched[task.area] = true
    end
    entry.inverse = json.object({
      op = "set",
      id = r.id,
      patch = r.before,
      if_match = r.etag_after,
    })
    point_written(ctx, r.point, entry.changed_ids)
  end
  return entry
end

---The answer of an operation that changed the text of one task (`tick_step`, `append_note`).
---@param ctx Tasks.OpsCtx
---@param r table  # What `mutate.edit_text` gave.
---@return table entry
local function text_entry(ctx, r)
  local entry = {
    ok = true,
    id = r.id,
    outcome = r.changed and (ctx.dry and "would_change" or "changed") or "unchanged",
    etag_before = r.etag_before,
    etag_after = (not ctx.dry) and r.etag_after or nil,
    changed_ids = (r.changed and not ctx.dry) and { r.id } or {},
  }
  -- a meeting and a contact are in no index of their area
  if r.changed and not ctx.dry and r.location ~= "meeting" and r.location ~= "contact" then
    ctx.touched[r.area] = true
  end
  return entry
end

---The checkbox section of a meeting `tick_step` and `add_steps` work on (`section`: `agenda`, the default, or
---`followups`); a task takes no `section`.
---@param op table
---@param ctx Tasks.OpsCtx
---@return string|nil key
---@return table|nil refusal
local function item_section(op, ctx)
  if not is_meeting(ctx, op.id) then
    if op.section ~= nil then
      return nil, refuse("invalid_argument", op.op .. ": section belongs to a meeting")
    end
    return nil, nil
  end
  local key = op.section or "agenda"
  if not require("tasks_nvim.meeting_write").ITEM_SECTIONS[key] then
    return nil, refuse("invalid_argument", op.op .. ": section must be agenda or followups")
  end
  return key, nil
end

---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_tick_step(op, ctx)
  if op.id == nil or op.n == nil then
    return refuse("invalid_argument", "tick_step needs id and n")
  end
  local key, refusal = item_section(op, ctx)
  if refusal then
    return refusal
  end
  local done = op.done ~= false
  local mw = require("tasks_nvim.meeting_write")
  local r, err, info = edit_text_of(
    op.id,
    ctx,
    function(text)
      local new_text, step, serr = steps.set_step(text, op.n, done)
      if not new_text then
        return nil, serr
      end
      return new_text, nil, { was = step and step.done or false }
    end,
    {
      root = ctx.root,
      today = ctx.today,
      index = false,
      if_match = op.if_match,
      dry_run = ctx.dry,
      drafts = drafts_of(ctx),
    },
    mw.on_body(function(body)
      local new_body, was = mw.tick_item(body, key or "agenda", op.n, done)
      if not new_body then
        return nil, tostring(was)
      end
      return new_body, nil, { was = was }
    end)
  )
  if not r then
    return mutate_failure(ctx, err, info)
  end
  local entry = text_entry(ctx, r)
  if r.changed and not ctx.dry then
    entry.inverse = json.object({
      op = "tick_step",
      id = r.id,
      n = op.n,
      done = r.extra and r.extra.was or false,
      section = op.section,
      if_match = r.etag_after,
    })
  end
  return entry
end

---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_answer(op, ctx)
  local clear = op.clear == true
  if op.id == nil or op.question == nil or (op.option == nil and not clear) then
    return refuse("invalid_argument", "answer needs id, question and option (or clear)")
  end
  if clear and op.option ~= nil then
    return refuse("invalid_argument", "answer takes an option or clear, not both")
  end
  local r, err, info = mutate.edit_text(op.id, function(text)
    local new_text, was, qerr = questions.answer(text, op.question, clear and 0 or op.option)
    if not new_text then
      return nil, qerr
    end
    return new_text, nil, { was = was and was.was or 0, key = was and was.key or op.question }
  end, {
    root = ctx.root,
    today = ctx.today,
    index = false,
    if_match = op.if_match,
    dry_run = ctx.dry,
    drafts = drafts_of(ctx),
  })
  if not r then
    return mutate_failure(ctx, err, info)
  end
  local entry = text_entry(ctx, r)
  if r.changed and not ctx.dry then
    -- Taking the answer back: the option that was ticked, or `clear` when none was; the key is the one the question
    -- has now.
    local was = r.extra and r.extra.was or 0
    entry.inverse = json.object({
      op = "answer",
      id = r.id,
      question = r.extra and r.extra.key or op.question,
      option = was > 0 and was or nil,
      clear = was == 0 or nil,
      if_match = r.etag_after,
    })
  end
  return entry
end

---How many links the write mended in other files (`relink.follow`): `{ links, files }`, only when there were some.
---@param relinked? { links: integer, files: string[] }
---@return table|nil
local function relinked_entry(relinked)
  if relinked and relinked.links > 0 then
    return json.object({ links = relinked.links, files = #relinked.files })
  end
  return nil
end

---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_reopen(op, ctx)
  if op.id == nil then
    return refuse("invalid_argument", "reopen needs id")
  end
  local r, err, info = mutate.reopen(op.id, {
    root = ctx.root,
    today = ctx.today,
    index = false,
    status = op.status,
    if_match = op.if_match,
    dry_run = ctx.dry,
    drafts = drafts_of(ctx),
  })
  if not r then
    return mutate_failure(ctx, err, info)
  end
  local entry = {
    ok = true,
    id = r.id,
    outcome = r.changed and (ctx.dry and "would_change" or "changed") or "unchanged",
    etag_before = r.etag_before,
    etag_after = (not ctx.dry) and r.etag_after or nil,
    changed_ids = (r.changed and not ctx.dry) and { r.id } or {},
    relinked = relinked_entry(r.relinked),
    versions = follow_relinked(ctx, r.relinked),
  }
  if r.path and r.changed then
    entry.file = rel(ctx, r.path)
  end
  if #r.notes > 0 then
    entry.notes = r.notes
  end
  if r.changed and not ctx.dry then
    ctx.touched[r.area] = true
    point_written(ctx, r.point, entry.changed_ids)
  end
  return entry
end

---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_append_note(op, ctx)
  if op.id == nil or op.text == nil then
    return refuse("invalid_argument", "append_note needs id and text")
  end
  -- the steps module refuses what is not one line; the rest of what a front end may not write is judged here, as for
  -- every other text (the 8-bit controls and the Unicode line separators end a line in other tools)
  if has_control(op.text) then
    return refuse("invalid_argument", "text contains a control character")
  end
  local mw = require("tasks_nvim.meeting_write")
  local r, err, info = edit_text_of(
    op.id,
    ctx,
    function(text)
      return steps.add_note(text, op.text, ctx.today)
    end,
    {
      root = ctx.root,
      today = ctx.today,
      index = false,
      if_match = op.if_match,
      dry_run = ctx.dry,
      drafts = drafts_of(ctx),
      contact = true,
    },
    mw.on_body(function(body)
      -- a meeting's notes are its minutes: one line with the time, as a capture of text writes it
      if op.text:find("[\r\n]") or vim.trim(op.text) == "" then
        return nil, "a note is one line of text"
      end
      return mw.capture_body(
        body,
        { kind = "text", text = op.text, at = tostring(os.date("%H:%M")) }
      )
    end)
  )
  if not r then
    return text_failure(ctx, err, info)
  end
  return text_entry(ctx, r)
end

---The answer of an operation that changed the text below the frontmatter (`set_body`, `add_steps`): the way back is
---a `set_body` with the old text (`r.extra.old`); none when it could not be sent again (too long, a control character).
---@param ctx Tasks.OpsCtx
---@param r table  # What `mutate.edit_text` gave.
---@return table entry
local function body_entry(ctx, r)
  local entry = text_entry(ctx, r)
  local old = r.extra and r.extra.old
  if
    r.changed
    and not ctx.dry
    and type(old) == "string"
    and not has_control(old)
    and not too_long(old, M.MAX_SET_BODY)
  then
    entry.inverse = json.object({
      op = "set_body",
      id = r.id,
      body = old,
      if_match = r.etag_after,
    })
  end
  return entry
end

---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_set_body(op, ctx)
  if op.id == nil or op.body == nil then
    return refuse("invalid_argument", "set_body needs id and body")
  end
  if has_control(op.body) then
    return refuse("invalid_argument", "body contains a control character")
  end
  if too_long(op.body, M.MAX_SET_BODY) then
    return refuse("payload_too_large", ("body is longer than %d characters"):format(M.MAX_SET_BODY))
  end
  local r, err, info = edit_text_of(op.id, ctx, function(text)
    local parsed = fm.parse(text)
    if not parsed or not parsed.has_block or parsed.unterminated then
      return nil, "the file has no frontmatter block to write below"
    end
    local old = fsio.lf(parsed.body)
    local trimmed = vim.trim(fsio.lf(op.body))
    local new_body = "\n" .. (trimmed ~= "" and (trimmed .. "\n") or "")
    if parsed.eol == "\r\n" then
      new_body = new_body:gsub("\n", "\r\n")
    end
    parsed.body = new_body
    return fm.serialize(parsed), nil, { old = old }
  end, {
    root = ctx.root,
    today = ctx.today,
    index = false,
    if_match = op.if_match,
    dry_run = ctx.dry,
    drafts = drafts_of(ctx),
    contact = true,
  })
  if not r then
    return text_failure(ctx, err, info)
  end
  return body_entry(ctx, r)
end

---`set_section`: set the section `heading` (`## ...`) of a task's body to `text`, replacing a section of that heading
---(up to the next `## ` heading) or adding it at the end; on an open task or a finished one in `Backlog/` (a review of
---a finished task, `:Tasks agent kind=review-done`). The frontmatter stays but for `updated`; the file keeps its line
---ending. The inverse sets the old text again when there was a section of that heading.
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_set_section(op, ctx)
  if op.id == nil or op.heading == nil or op.text == nil then
    return refuse("invalid_argument", "set_section needs id, heading and text")
  end
  local heading = op.heading
  -- has_control lets the line break and the tab through (a body has them); a heading is one line.
  if
    not heading:match("^## %S")
    or #heading > 200
    or heading:find("[\r\n\t]")
    or has_control(heading)
  then
    return refuse(
      "invalid_argument",
      "heading is one line of at most 200 characters that starts with '## ' and a word"
    )
  end
  if has_control(op.text) then
    return refuse("invalid_argument", "text contains a control character")
  end
  if too_long(op.text, M.MAX_SECTION) then
    return refuse("payload_too_large", ("text is longer than %d characters"):format(M.MAX_SECTION))
  end
  local text = vim.trim(fsio.lf(op.text))
  if text == "" then
    return refuse("invalid_argument", "text is empty")
  end
  -- A second section of the task's level would take the place of the task's own (and stay behind the next time).
  if ("\n" .. text):find("\n## ") then
    return refuse(
      "invalid_argument",
      "text holds a '## ' heading; only deeper headings (###) belong to a section"
    )
  end
  local r, err, info = edit_text_of(op.id, ctx, function(file_text)
    local parsed = fm.parse(file_text)
    if not parsed or not parsed.has_block or parsed.unterminated then
      return nil, "the file has no frontmatter block to write below"
    end
    local body = fsio.lf(parsed.body)
    local old = sections.get(body, heading)
    -- One blank line below the frontmatter; only blank lines go, the first line of the text keeps its indent.
    -- (`sections.set` ends with one line break.)
    local new_body = "\n" .. sections.set(body, heading .. "\n\n" .. text):gsub("^%s*\n", "")
    if parsed.eol == "\r\n" then
      new_body = new_body:gsub("\n", "\r\n")
    end
    parsed.body = new_body
    return fm.serialize(parsed), nil, { old = old }
  end, {
    root = ctx.root,
    today = ctx.today,
    index = false,
    if_match = op.if_match,
    dry_run = ctx.dry,
    drafts = drafts_of(ctx),
    contact = true,
    allow_done = true,
  })
  if not r then
    return text_failure(ctx, err, info)
  end
  local entry = text_entry(ctx, r)
  if r.location == "backlog" then
    -- a finished task is in no index: nothing for the door to write
    ctx.touched[r.area] = nil
  end
  local old = r.extra and r.extra.old
  if
    r.changed
    and not ctx.dry
    and old
    and old ~= ""
    and not too_long(old, M.MAX_SECTION)
    and not has_control(old)
  then
    entry.inverse = json.object({
      op = "set_section",
      id = r.id,
      heading = heading,
      text = old,
      if_match = r.etag_after,
    })
  end
  return entry
end

---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_add_steps(op, ctx)
  if op.id == nil or op.steps == nil then
    return refuse("invalid_argument", "add_steps needs id and steps")
  end
  local items = type(op.steps) == "string" and { op.steps } or op.steps
  if #items > contract.LIMITS.list_items then
    return refuse(
      "invalid_argument",
      ("steps has more than %d entries"):format(contract.LIMITS.list_items)
    )
  end
  -- the steps module refuses what is not one line; the 8-bit controls, the Unicode line separators and broken UTF-8
  -- are judged here, as for every other text
  if has_control(items) then
    return refuse("invalid_argument", "steps contains a control character")
  end
  local key, refusal = item_section(op, ctx)
  if refusal then
    return refusal
  end
  local mw = require("tasks_nvim.meeting_write")
  local r, err, info = edit_text_of(
    op.id,
    ctx,
    function(text)
      local new_text, serr = steps.add_steps(text, items)
      if not new_text then
        return nil, serr
      end
      local parsed = fm.parse(text)
      return new_text, nil, { old = parsed and parsed.has_block and fsio.lf(parsed.body) or nil }
    end,
    {
      root = ctx.root,
      today = ctx.today,
      index = false,
      if_match = op.if_match,
      dry_run = ctx.dry,
      drafts = drafts_of(ctx),
    },
    mw.on_body(function(body)
      local new_body, aerr = mw.add_items(body, key or "agenda", items)
      if not new_body then
        return nil, aerr
      end
      return new_body, nil, { old = fsio.lf(body) }
    end)
  )
  if not r then
    return mutate_failure(ctx, err, info)
  end
  return body_entry(ctx, r)
end

---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_new(op, ctx)
  if op.area == nil or op.title == nil then
    return refuse("invalid_argument", "new needs area and title")
  end
  local fields = {}
  for key, value in pairs(op.fields or {}) do
    if not NEW_FIELDS[key] then
      return refuse(
        "invalid_argument",
        ("fields: unknown field '%s' (fields: %s)"):format(tostring(key), sorted_names(NEW_FIELDS))
      )
    end
    if value ~= vim.NIL then
      fields[key] = value
    end
  end
  -- first the characters, then the length: `strchars` cannot take a NUL byte
  if has_control(op.area) then
    return refuse("invalid_argument", "area contains a control character")
  end
  if has_control(op.title) then
    return refuse("invalid_argument", "title contains a control character")
  end
  for key, value in pairs(fields) do
    if has_control(value) then
      return refuse("invalid_argument", key .. " contains a control character")
    end
  end
  if op.body ~= nil and has_control(op.body) then
    return refuse("invalid_argument", "body contains a control character")
  end
  local over = over_limit("title", op.title)
  if too_long(op.body, M.MAX_BODY) then
    over = ("body is longer than %d characters"):format(M.MAX_BODY)
  end
  for key, value in pairs(fields) do
    over = over or over_limit(key, value)
  end
  if over then
    return refuse("payload_too_large", over)
  end
  if type(fields.refs) == "table" then
    for _, ref in ipairs(fields.refs) do
      local why = type(ref) == "string" and bad_ref(ref)
      if why then
        return refuse("invalid_argument", ("refs: '%s' has %s"):format(clip(ref), why))
      end
    end
  end
  -- `links` of the request is the frontmatter field; in `mutate.new` that name is the wikilink mode
  local new_opts = vim.tbl_extend("force", fields, {
    root = ctx.root,
    today = ctx.today,
    index = false,
    title = op.title,
    body = op.body,
    dry_run = ctx.dry,
    -- a dry run: the ids and slugs earlier `new` ops of the request take, as the real run has them on disk by then
    reserved = reserved_ids(ctx),
    link_resolver = link_resolver(ctx),
    relations_judged = true,
  })
  new_opts.web_links, new_opts.links = fields.links, nil
  -- `repeat` is a word of Lua: `mutate.new` calls the field `repeat_every`
  new_opts.repeat_every, new_opts["repeat"] = fields["repeat"], nil
  -- the relations, as `set` judges them: on the ids the values name (wikilinks resolved), before anything is written
  local relation = {}
  for _, key in ipairs(NEW_RELATIONS) do
    relation[key] = fields[key]
  end
  local proposal = {}
  if next(relation) ~= nil then
    local pairs_, perr, pdetails =
      mutate.check_patch(relation, { root = ctx.root, link_resolver = new_opts.link_resolver })
    if not pairs_ then
      return refuse("invalid_argument", tostring(perr), pdetails)
    end
    proposal = proposal_of(pairs_)
    -- the id the task will get: an open task may wait on it already, and a stage gate can close a circle through it
    local would, werr, winfo =
      mutate.new(op.area, vim.tbl_extend("force", new_opts, { dry_run = true }))
    if not would then
      return mutate_failure(ctx, werr, winfo)
    end
    local problems, eerr = edges.validate(would.id, proposal, {
      root = ctx.root,
      new = true,
      pending = ctx.created,
      pending_files = ctx.files,
    })
    if not problems then
      return fail(ctx, eerr)
    end
    if #problems > 0 then
      return refuse("invalid_argument", problems[1].message, { problems = problems })
    end
  end
  local r, err, info = mutate.new(op.area, new_opts)
  if not r then
    return mutate_failure(ctx, err, info)
  end
  local entry = {
    ok = true,
    id = r.id,
    outcome = ctx.dry and "would_create" or "created",
    file = rel(ctx, r.path),
    changed_ids = ctx.dry and {} or { r.id },
  }
  if ctx.dry then
    -- the real run creates it before the next operation runs: a later relation to it is not dangling, its slug is
    -- taken, and its own relations are edges of the graph a later circle check walks
    ctx.drafts[r.id] = { path = r.path, text = r.text, folder = r.folder }
    ctx.created[r.id] = {
      id = r.id,
      slug = r.slug,
      path = r.area .. "/ROADMAP/tasks/" .. (r.folder and (r.slug .. "/") or "") .. r.slug,
      status = type(fields.status) == "string" and fields.status or "open",
      blocked_by = {},
      after = proposal.after,
      plan = proposal.plan or nil,
      project = proposal.project or nil,
      phase = proposal.phase or nil,
    }
  else
    ctx.touched[r.area] = true
    entry.etag_after = etag_of_file(r.path)
  end
  return entry
end

---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_reorder(op, ctx)
  if op.id == nil then
    return refuse("invalid_argument", "reorder needs id")
  end
  -- Which list the caller dragged in: the plan's, or the working order of an area. The working order is one per area, so
  -- it is named: a move over the whole vault would write tasks of areas the caller did not see.
  local in_order = op.basis == "work_order"
  if in_order then
    if op.area == nil then
      return refuse(
        "invalid_argument",
        "reorder: basis work_order needs the area whose working order the task is moved in"
      )
    elseif not vault.area_scope(ctx.root, op.area) then
      return refuse("not_found", "unknown area: " .. op.area)
    end
  elseif op.area ~= nil then
    return refuse("invalid_argument", "reorder: area goes with the basis work_order only")
  elseif op.basis ~= nil and op.basis ~= "plan" then
    return refuse(
      "invalid_argument",
      ("reorder: basis is `plan` or `work_order`, not %s"):format(tostring(op.basis))
    )
  end
  local r, err, info = (in_order and batch.reorder_in_order or batch.reorder)(op.id, {
    after = op.after,
    before = op.before,
    group = op.group,
    if_match = op.if_match,
  }, {
    root = ctx.root,
    today = ctx.today,
    index = false,
    dry_run = ctx.dry,
    drafts = drafts_of(ctx),
    area = op.area,
  })
  if not r then
    return fail(ctx, err, info)
  end
  local entry = {
    ok = true,
    id = r.id,
    outcome = r.changed and (ctx.dry and "would_change" or "changed") or "unchanged",
    group = r.group,
    renumbered = r.renumbered,
    writes = #r.writes,
    etag_before = r.etag_before,
    etag_after = (not ctx.dry) and r.etag_after or nil,
    changed_ids = ctx.dry and {} or r.changed_ids,
  }
  if r.changed and not ctx.dry then
    for _, area in ipairs(r.areas) do
      ctx.touched[area] = true
    end
    entry.inverse = json.object({
      op = "reorder",
      id = r.id,
      after = r.inverse and r.inverse.after,
      before = r.inverse and r.inverse.before,
      -- the neighbours are those of the list the move was made in: the way back is judged in the same list
      basis = in_order and op.basis or nil,
      area = op.area,
      if_match = r.etag_after,
    })
    -- The way back that puts the moved task behind its old neighbour restores the place, not the numbers: a task
    -- that had no `order` keeps one, and the neighbours the move numbered stay numbered. `restore` gives every file
    -- the move wrote its old `order` back (also a single one).
    if #r.restore > 0 then
      local restore = {}
      for _, w in ipairs(r.restore) do
        restore[#restore + 1] = json.object({
          op = "set",
          id = w.id,
          patch = json.object({ order = w.was ~= nil and batch.order_text(w.was) or vim.NIL }),
          if_match = w.etag_after,
        })
      end
      entry.restore = json.array(restore)
    end
  end
  return entry
end

---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_done(op, ctx)
  if op.id == nil then
    return refuse("invalid_argument", "done needs id")
  end
  if op.outcome ~= nil and not model.is_outcome(op.outcome) then
    return refuse(
      "invalid_argument",
      ("unknown outcome '%s' (expected %s)"):format(
        tostring(op.outcome),
        table.concat(model.OUTCOMES, ", ")
      )
    )
  end
  if has_control(op.outcome_reason) then
    return refuse("invalid_argument", "outcome_reason contains a control character")
  end
  if op.ci ~= nil and not model.is_ci(op.ci) then
    return refuse(
      "invalid_argument",
      ("unknown ci '%s' (expected %s)"):format(tostring(op.ci), table.concat(model.CI_STATES, ", "))
    )
  end
  local machines = require("tasks_nvim.machines")
  for _, value in ipairs({ op.worked_on or {}, op.finished_on and { op.finished_on } or {} }) do
    local _, merr = machines.parse(value)
    if merr then
      return refuse("invalid_argument", merr)
    end
  end
  if ctx.dry then
    local pv, err, info = done_flow.preview(op.id, {
      root = ctx.root,
      today = ctx.today,
      drafts = ctx.drafts,
      outcome = op.outcome,
      outcome_reason = op.outcome_reason,
    })
    if not pv then
      return fail(ctx, err, info)
    end
    return {
      ok = true,
      id = pv.id,
      outcome = pv.already and "unchanged" or "would_done",
      to = rel(ctx, pv.to),
      etag_before = pv.etag,
      changed_ids = {},
    }
  end
  if op.confirm == nil then
    return refuse(
      "invalid_argument",
      "done needs the confirm token of done_preview for the version of the task that was shown"
    )
  end
  local etag = mutate.confirm_etag(op.id, op.confirm)
  if not etag then
    return refuse("invalid_argument", "the confirm token is not one for " .. op.id)
  end
  -- an earlier operation of this request may have mended a link in the file since it was shown
  etag = current_version(ctx, op.id, etag)
  if has_control(op.done_in) then
    return refuse("invalid_argument", "done_in contains a control character")
  end
  if has_control(op.commits) then
    return refuse("invalid_argument", "commits contains a control character")
  end
  if op.remind ~= nil then
    local _, rerr = model.resolve_remind(op.remind, ctx.today)
    if rerr then
      return refuse("invalid_argument", rerr)
    end
  end
  local flow, err, info = done_flow.run(op.id, {
    root = ctx.root,
    today = ctx.today,
    index = false,
    if_match = etag,
    done_in = op.done_in,
    commits = op.commits,
    remind = op.remind,
    outcome = op.outcome,
    outcome_reason = op.outcome_reason,
    ci = op.ci,
    worked_on = op.worked_on,
    finished_on = op.finished_on,
    ack = op.ack == true,
    keep_plan = op.keep_plan == true,
    pick_next = false,
  })
  if not flow then
    return fail(ctx, err, info)
  end
  local done = flow.done
  if flow.point and flow.point.changed then
    -- the container of the learning point was written too
    local cid = flow.point.container
    local carea = cid:match("^([^/]+)/")
    if carea then
      ctx.touched[carea] = true
    end
  end
  local area = done.area
  if area and not done.already then
    ctx.touched[area] = true
  end
  local changed = { done.id }
  for _, plan_id in ipairs(flow.plans_closed) do
    changed[#changed + 1] = plan_id
  end
  for _, project_id in ipairs(flow.projects_closed) do
    changed[#changed + 1] = project_id
  end
  if flow.point and flow.point.changed then
    changed[#changed + 1] = flow.point.container
  end
  vim.list_extend(changed, flow.milestones_reached)
  vim.list_extend(changed, flow.milestones_reopened)
  local routines = routines_written(ctx, flow.routines_started, changed)
  local notes = {}
  for _, note in ipairs(flow.notes) do
    notes[#notes + 1] = contract.redact(ctx.root, note)
  end
  return {
    ok = true,
    id = done.id,
    outcome = done.already and "unchanged" or "done",
    to = done.to and rel(ctx, done.to) or nil,
    etag_before = etag,
    steps_ticked = flow.steps_ticked,
    plans_closed = flow.plans_closed,
    -- `keep_plan`: the plans this finish would have closed and left open (only then)
    plans_kept = #flow.plans_kept > 0 and flow.plans_kept or nil,
    projects_closed = flow.projects_closed,
    -- capability `path_plan`: the learning paths the closed plans leave open (only when there are some)
    paths_open = done_flow.paths_left(flow.plan_summaries),
    -- the links of other files that followed the task into the Backlog (only when there were some)
    relinked = relinked_entry(done.relinked),
    versions = follow_relinked(ctx, done.relinked),
    -- capability `milestones`: only when the finish reached or opened one
    milestones_reached = #flow.milestones_reached > 0 and flow.milestones_reached or nil,
    milestones_reopened = #flow.milestones_reopened > 0 and flow.milestones_reopened or nil,
    -- capability `repeat_steps`: the routines that waited for this task (`repeat_after`) and start now
    routines_started = routines,
    -- the learning point the task was promoted from, set to the finish's state (capability `outcome`)
    point = flow.point and {
      container = flow.point.container,
      key = flow.point.key,
      state = flow.point.state,
      changed = flow.point.changed,
      held = flow.point.held or nil,
    } or nil,
    notes = notes,
    changed_ids = done.already and {} or changed,
  }
end

---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_move_area(op, ctx)
  if op.id == nil or op.to_area == nil then
    return refuse("invalid_argument", "move_area needs id and to_area")
  end
  if not ctx.dry then
    local r, err, info = moves.move(op.id, op.to_area, {
      root = ctx.root,
      today = ctx.today,
      index = false,
      if_match = op.if_match,
      defer_stale_refs = ctx.defer_stale_refs,
    })
    if not r then
      return mutate_failure(ctx, err, info)
    end
    ctx.touched[r.from_area] = true
    ctx.touched[r.area] = true
    local changed = { r.id, r.new_id }
    local rewritten = {}
    for _, w in ipairs(r.rewritten) do
      changed[#changed + 1] = w.id
      rewritten[#rewritten + 1] = { kind = w.kind, id = w.id }
    end
    local entry = {
      ok = true,
      id = r.id,
      outcome = "moved",
      new_id = r.new_id,
      etag_after = r.etag_after,
      etag_before = r.etag_before,
      file = rel(ctx, r.to),
      rewritten = rewritten,
      relinked = relinked_entry(r.relinked),
      versions = follow_writes(ctx, r.versions),
      changed_ids = changed,
      inverse = json.object({
        op = "move_area",
        id = r.new_id,
        to_area = r.from_area,
        if_match = r.etag_after,
      }),
    }
    if #r.notes > 0 then
      entry.notes = r.notes
    end
    return entry
  end
  local report, err, info =
    moves.preview(op.id, op.to_area, { root = ctx.root, drafts = drafts_of(ctx) })
  if not report then
    return fail(ctx, err, info)
  end
  -- a dry run sees the disk, not the earlier moves of the request: the real run makes them one after the other, so a
  -- target that an earlier move of this request takes is taken (the second move would be refused as "open task already")
  if report.ok then
    local first = ctx.claimed[report.new_id]
    if first then
      report.ok = false
      report.conflicts[#report.conflicts + 1] = {
        code = "slug-taken",
        message = ("%s is the target of another move of this request (%s)"):format(
          report.new_id,
          first
        ),
      }
    else
      ctx.claimed[report.new_id] = op.id
    end
  end
  local conflicts = {}
  for _, c in ipairs(report.conflicts) do
    conflicts[#conflicts + 1] = { code = c.code, message = c.message }
  end
  local references = {}
  for _, ref in ipairs(report.references) do
    references[#references + 1] = {
      kind = ref.kind,
      id = ref.id,
      path = ref.path and rel(ctx, ref.path) or nil,
    }
  end
  return {
    ok = report.ok,
    id = report.id,
    outcome = report.ok and "would_move" or "blocked",
    move = json.object({
      new_id = report.new_id,
      to_area = report.to_area,
      from = rel(ctx, report.from),
      to = rel(ctx, report.to),
      folder = report.folder,
      conflicts = conflicts,
      references = references,
      notes = report.notes,
    }),
    changed_ids = {},
  }
end

---Make a plan file or a project file (`kind`).
---@param op table
---@param ctx Tasks.OpsCtx
---@param kind "plan"|"project"
---@return table entry
local function new_file(op, ctx, kind)
  local name = kind .. "_new"
  if op.area == nil or op.title == nil then
    return refuse("invalid_argument", name .. " needs area and title")
  end
  for _, key in ipairs({
    "area",
    "title",
    "summary",
    "slug",
    "target",
    "gate",
    "status",
    "areas",
    "phases",
    "project",
    "plan",
    "phase",
    "icon",
    "cover",
    "template",
    "requires",
    "requires_gate",
    "release",
  }) do
    if has_control(op[key]) then
      return refuse("invalid_argument", key .. " contains a control character")
    end
  end
  local over = over_limit("title", op.title)
    or over_limit("area", op.area)
    or (op.slug and over_limit("slug", op.slug))
    or (op.target and over_limit("target", op.target))
    or (op.summary and over_limit("summary", op.summary))
    or (op.areas and over_limit("areas", op.areas))
    or (op.phases and over_limit("phases", op.phases))
    or (op.requires and over_limit("requires", op.requires))
  if over then
    return refuse("payload_too_large", over)
  end
  if type(op.summary) == "string" and op.summary:find("[\r\n]") then
    return refuse("invalid_argument", "summary must be one line")
  end
  local r, err, info = require("tasks_nvim.plans").new(op.area, {
    root = ctx.root,
    today = ctx.today,
    kind = kind,
    title = op.title,
    areas = op.areas,
    target = op.target,
    phases = op.phases,
    gate = op.gate,
    status = op.status,
    summary = op.summary,
    slug = op.slug,
    project = op.project,
    plan = op.plan,
    phase = op.phase,
    web_links = op.links,
    icon = op.icon,
    cover = op.cover,
    template = op.template,
    requires = op.requires,
    requires_gate = op.requires_gate,
    release = op.release,
    dry_run = ctx.dry,
    pending_files = ctx.dry and ctx.files or nil,
    -- the ids earlier operations of the request take: a second plan of the same title gets `-2`, as in the real run
    reserved = reserved_ids(ctx),
    link_resolver = link_resolver(ctx),
  })
  if not r then
    if info and info.code == "invalid_argument" then
      return refuse(
        "invalid_argument",
        tostring(err),
        info.problems and { problems = info.problems } or info.details
      )
    end
    return mutate_failure(ctx, err, info)
  end
  if ctx.dry then
    -- the real run has the file on disk before the next operation: a later `plan`, `project` or `phase` may name it
    local folder = kind == "project" and "projects" or (kind == "path" and "paths" or "plans")
    ctx.files[r.id] = {
      id = r.id,
      kind = kind,
      slug = r.slug,
      path = op.area .. "/ROADMAP/" .. folder .. "/" .. r.slug,
      phase_order = r.phase_order or {},
    }
  end
  return {
    ok = true,
    id = r.id,
    outcome = ctx.dry and "would_create" or "created",
    file = rel(ctx, r.path),
    slug = r.slug,
    renamed = r.renamed,
    changed_ids = ctx.dry and {} or { r.id },
  }
end

---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_plan_new(op, ctx)
  return new_file(op, ctx, "plan")
end

---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_project_new(op, ctx)
  return new_file(op, ctx, "project")
end

---Change the frontmatter of a plan file, a project file or a learning path (`kind`).
---@param op table
---@param ctx Tasks.OpsCtx
---@param kind "plan"|"project"|"path"
---@return table entry
local function set_file(op, ctx, kind)
  local name = kind .. "_set"
  if op.id == nil or op.patch == nil then
    return refuse("invalid_argument", name .. " needs id and patch")
  end
  for key, value in pairs(op.patch) do
    if has_control(key) or has_control(value) then
      return refuse("invalid_argument", "the patch contains a control character")
    end
    local over = over_limit(key, value)
    if over then
      return refuse("payload_too_large", over)
    end
  end
  local r, err, info = require("tasks_nvim.plans").set(op.id, op.patch, {
    root = ctx.root,
    today = ctx.today,
    kind = kind,
    if_match = op.if_match,
    dry_run = ctx.dry,
    link_resolver = link_resolver(ctx),
  })
  if not r then
    -- a message of `plans.set` may name the file by its path on this machine (`cannot change <path>: ...`)
    if info and info.code == "invalid_argument" then
      return refuse(
        "invalid_argument",
        contract.redact(ctx.root, tostring(err)),
        info.problems and { problems = info.problems } or info.details
      )
    end
    if info and info.code == "not_found" then
      return refuse("not_found", contract.redact(ctx.root, tostring(err)))
    end
    return mutate_failure(ctx, err, info)
  end
  local entry = {
    ok = true,
    id = r.id,
    outcome = r.changed and (ctx.dry and "would_change" or "changed") or "unchanged",
    file = rel(ctx, r.path),
    etag_before = r.etag_before,
    etag_after = (not ctx.dry) and r.etag_after or nil,
    changed_ids = (r.changed and not ctx.dry) and { r.id } or {},
  }
  if r.changed and not ctx.dry then
    -- a file with no `status:` (a fault of the file, `plan-bad-status`) cannot be taken back to "none": `status` cannot
    -- be removed, so the inverse would be refused by this very op. The write that gave it a status has no way back for
    -- that key; the other keys of the patch keep theirs, and a patch with nothing left has no inverse.
    local before = r.before
    if before.status == vim.NIL then
      before = vim.tbl_extend("force", {}, before)
      before.status = nil
    end
    if next(before) ~= nil then
      entry.inverse = json.object({
        op = name,
        id = r.id,
        patch = json.object(before),
        if_match = r.etag_after,
      })
    end
  end
  return entry
end

---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_plan_set(op, ctx)
  return set_file(op, ctx, "plan")
end

---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_project_set(op, ctx)
  return set_file(op, ctx, "project")
end

---Finish a plan (`plan_close`, then the project it belonged to when it was the last) or a project by hand.
---@param op table
---@param ctx Tasks.OpsCtx
---@param kind "plan"|"project"
---@return table entry
local function close_file(op, ctx, kind)
  local name = kind .. "_close"
  if op.id == nil then
    return refuse("invalid_argument", name .. " needs id")
  end
  local opts = { root = ctx.root, today = ctx.today, date = ctx.today, dry_run = ctx.dry }
  local plans_closed, projects_closed, notes = {}, {}, {}
  local paths_open
  if kind == "plan" then
    local file, ferr = require("tasks_nvim.plans").find(op.id, { root = ctx.root })
    if not file then
      local held = scan.find_done(op.id, { root = ctx.root })
      if held and require("tasks_nvim.projects").finished_kind(held) == "plan" then
        return { ok = true, id = op.id, outcome = "unchanged", changed_ids = {} }
      end
      return refuse("not_found", tostring(ferr))
    end
    local res = done_flow.close_plans({ op.id }, opts)
    if #res.closed == 0 then
      local holding = res.refused[op.id]
      if holding then
        return refuse(
          "invalid_argument",
          ("%s still has %d open task%s"):format(op.id, #holding, #holding == 1 and "" or "s"),
          { holding = holding }
        )
      end
      return refuse("internal", tostring(res.notes[1] or (op.id .. " was not closed")))
    end
    plans_closed = res.closed
    paths_open = done_flow.paths_left(res.summaries)
    vim.list_extend(notes, res.notes)
    if not ctx.dry then
      local project_ids = {}
      for _, plan_id in ipairs(res.closed) do
        project_ids[#project_ids + 1] = res.projects[plan_id]
      end
      local pres = done_flow.close_projects(project_ids, opts)
      projects_closed = pres.closed
      vim.list_extend(notes, pres.notes)
      done_flow.refresh_marker_docs({
        root = ctx.root,
        closed = res.summaries,
        defer_stale_refs = ctx.defer_stale_refs,
      })
    end
  else
    local file, ferr = require("tasks_nvim.projects").find(op.id, { root = ctx.root })
    if not file then
      local held = scan.find_done(op.id, { root = ctx.root })
      if held and require("tasks_nvim.projects").finished_kind(held) == "project" then
        return { ok = true, id = op.id, outcome = "unchanged", changed_ids = {} }
      end
      return refuse("not_found", tostring(ferr))
    end
    local res = done_flow.close_projects({ op.id }, opts)
    if #res.closed == 0 then
      local holding = res.refused[op.id]
      local waiting = res.waiting and res.waiting[op.id]
      if waiting then
        return refuse(
          "invalid_argument",
          ("%s waits for %s (requires_gate: hard): finish that first"):format(
            op.id,
            table.concat(waiting, ", ")
          ),
          {
            holding = waiting,
            waiting_on = vim.tbl_map(function(id)
              return json.object({ id = id })
            end, waiting),
          }
        )
      end
      if holding then
        return refuse(
          "invalid_argument",
          ("%s still has %d open task%s, plan%s, learning path%s or sub-project%s"):format(
            op.id,
            #holding,
            #holding == 1 and "" or "s",
            #holding == 1 and "" or "s",
            #holding == 1 and "" or "s",
            #holding == 1 and "" or "s"
          ),
          { holding = holding }
        )
      end
      return refuse("internal", tostring(res.notes[1] or (op.id .. " was not closed")))
    end
    projects_closed = res.closed
    vim.list_extend(notes, res.notes)
  end
  local changed = {}
  if not ctx.dry then
    vim.list_extend(changed, plans_closed)
    vim.list_extend(changed, projects_closed)
  end
  local redacted = {}
  for _, note in ipairs(notes) do
    redacted[#redacted + 1] = contract.redact(ctx.root, note)
  end
  return {
    ok = true,
    id = op.id,
    outcome = ctx.dry and "would_close" or "closed",
    plans_closed = plans_closed,
    projects_closed = projects_closed,
    paths_open = paths_open,
    notes = redacted,
    changed_ids = changed,
  }
end

---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_plan_close(op, ctx)
  return close_file(op, ctx, "plan")
end

---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_project_close(op, ctx)
  return close_file(op, ctx, "project")
end

-- ── learning paths ───────────────────────────────────────────────────────────

---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_path_new(op, ctx)
  -- a path has no stages of its own: `phases` and `gate` are no fields of `path_new` (the request is refused)
  return new_file(op, ctx, "path")
end

---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_path_set(op, ctx)
  return set_file(op, ctx, "path")
end

---Finish a learning path by hand (moved to `Backlog/FEATURES/` with `closed_kind: path`). A path finished already is
---`unchanged`; a dry run only says that it would be.
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_path_close(op, ctx)
  if op.id == nil then
    return refuse("invalid_argument", "path_close needs id")
  end
  local paths = require("tasks_nvim.paths")
  local file, ferr = paths.find(op.id, { root = ctx.root })
  if not file then
    local held = scan.find_done(op.id, { root = ctx.root })
    if held and require("tasks_nvim.projects").finished_kind(held) == "path" then
      return { ok = true, id = op.id, outcome = "unchanged", changed_ids = {} }
    end
    return refuse("not_found", tostring(ferr))
  end
  -- what the path builds on (`requires`): a hard gate refuses, in a dry run too
  local gerr, ginfo = paths.close_gate(file, ctx.root)
  if gerr then
    return refuse("invalid_argument", contract.redact(ctx.root, gerr), {
      holding = ginfo and ginfo.waiting_on or {},
      waiting_on = vim.tbl_map(function(w)
        return json.object({ id = w.id, via = w.via })
      end, ginfo and ginfo.waiting or {}),
    })
  end
  if ctx.dry then
    return { ok = true, id = op.id, outcome = "would_close", changed_ids = {} }
  end
  local r, err =
    paths.close(op.id, { root = ctx.root, today = ctx.today, date = ctx.today, index = false })
  if not r then
    return mutate_failure(ctx, err, nil)
  end
  ctx.touched[file.area] = true
  local changed = { op.id }
  -- a soft requirement not finished yet, a routine that could not start: said, never refused
  local notes = {}
  for _, note in ipairs(r.notes or {}) do
    notes[#notes + 1] = contract.redact(ctx.root, tostring(note))
  end
  -- the project of the path, when this was the last open work it held (as after `plan_close`)
  local projects_closed
  if file.project then
    local pres = done_flow.close_projects({ file.project }, {
      root = ctx.root,
      today = ctx.today,
      date = ctx.today,
      defer_stale_refs = ctx.defer_stale_refs,
    })
    if #pres.closed > 0 then
      projects_closed = pres.closed
      vim.list_extend(changed, pres.closed)
      local project_area = file.project:match("^([^/]+)/")
      if project_area then
        ctx.touched[project_area] = true
      end
    end
    for _, note in ipairs(pres.notes) do
      notes[#notes + 1] = contract.redact(ctx.root, tostring(note))
    end
  end
  return {
    ok = true,
    id = op.id,
    outcome = "closed",
    projects_closed = projects_closed,
    to = rel(ctx, r.to),
    routines_started = routines_written(ctx, r.routines_started, changed),
    notes = #notes > 0 and notes or nil,
    changed_ids = changed,
  }
end

---`path_from_draft` { area, text, slug? }: a learning path from the text of a draft (`path_draft.run`). Findings (an error
---or a warning of `check`, a mark that cannot be judged) refuse the draft: `ok` true, `outcome` `blocked`, nothing written, in a
---dry run or not; the findings are in `draft` (the line of the draft, the code, the message), also the hints that do
---not refuse. A dry run (`ctx.dry`) answers what the real run would do and writes nothing. No `inverse`.
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_path_from_draft(op, ctx)
  if op.area == nil or op.text == nil then
    return refuse("invalid_argument", "path_from_draft needs area and text")
  end
  if has_control(op.text) or has_control(op.area) or has_control(op.slug) then
    return refuse("invalid_argument", "the request contains a control character")
  end
  if too_long(op.text, M.MAX_DRAFT) then
    return refuse("payload_too_large", ("text is longer than %d characters"):format(M.MAX_DRAFT))
  end
  local over = over_limit("area", op.area) or (op.slug and over_limit("slug", op.slug))
  if over then
    return refuse("payload_too_large", over)
  end
  if not vault.valid_area(op.area) or not vault.has_area(ctx.root, op.area) then
    return refuse("not_found", "unknown area: " .. cut(fsio.clean(tostring(op.area)), 80))
  end
  local res, err, info = require("tasks_nvim.path_draft").run(op.area, op.text, {
    root = ctx.root,
    today = ctx.today,
    slug = op.slug,
    dry_run = ctx.dry,
  })
  if not res then
    if info and info.code == "invalid_argument" then
      return refuse(
        "invalid_argument",
        contract.redact(ctx.root, tostring(err)),
        info.problems and { problems = info.problems } or info.details
      )
    end
    return mutate_failure(ctx, contract.redact(ctx.root, tostring(err)), info)
  end
  ---@param list Tasks.PathDraftFinding[]
  local function findings_of(list)
    local out = {}
    for _, f in ipairs(list) do
      out[#out + 1] = json.object({
        line = f.line,
        code = f.code,
        severity = f.severity,
        message = contract.redact(ctx.root, f.message),
      })
    end
    return out
  end
  local tasks = {}
  for _, t in ipairs(res.tasks) do
    tasks[#tasks + 1] = json.object({ id = t.id, area = t.area, line = t.line })
  end
  local blocked = #res.findings > 0
  local changed = {}
  if res.written then
    changed[1] = res.id
    for _, t in ipairs(res.tasks) do
      changed[#changed + 1] = t.id
    end
  end
  local entry = {
    ok = true,
    id = res.id,
    outcome = blocked and "blocked" or (ctx.dry and "would_create" or "created"),
    draft = json.object({
      findings = findings_of(res.findings),
      hints = findings_of(res.hints),
      tasks = tasks,
    }),
    changed_ids = changed,
  }
  if res.path then
    entry.file = rel(ctx, res.path)
    entry.slug = res.slug
    entry.renamed = res.renamed
  end
  if res.index_error then
    entry.notes = { contract.redact(ctx.root, res.index_error) }
  end
  return entry
end

---The reference of a learning point in an operation: its key (`syntax`, `#syntax`) or its position `#3`.
---@param point any
---@return string|integer|nil
local function point_ref(point)
  if type(point) ~= "string" or point == "" then
    return nil
  end
  local n = point:match("^#(%d+)$")
  return n and tonumber(n) or point:gsub("^#", "")
end

---Change one learning point of an open path: its state and reason, its XP (`xp`, or `xp_clear` to remove them) and/or
---its note or the `Ergebnis` of its exercise block (`result`, `paths.point`; the point must have an exercise block, and
---`note` and `result` are not given together); the answer carries the progress after it and an `inverse` (what the op touched, as it was
---before; a note the point did not have is "", XP it did not have are `xp_clear`).
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_node_set(op, ctx)
  local ref = point_ref(op.point)
  local touches_xp = op.xp ~= nil or op.xp_clear == true
  local touches_hours = op.h ~= nil or op.done_h ~= nil
  if
    op.id == nil
    or ref == nil
    or (
      op.state == nil
      and op.note == nil
      and op.result == nil
      and not touches_xp
      and not touches_hours
    )
  then
    return refuse(
      "invalid_argument",
      "node_set needs id, point and a state, a note, a result, xp or hours"
    )
  end
  if op.note ~= nil and op.result ~= nil then
    return refuse("invalid_argument", "node_set takes note or result, not both")
  end
  if op.xp ~= nil and op.xp_clear == true then
    return refuse("invalid_argument", "node_set takes xp or xp_clear, not both")
  end
  if has_control(op.reason) then
    return refuse("invalid_argument", "reason contains a control character")
  end
  if has_control(op.note) then
    return refuse("invalid_argument", "note contains a control character")
  end
  -- the `Ergebnis` is one line: a second one could add a label (`**Nachweis:**`) to the exercise block
  if require("tasks_nvim.exercise").breaks_line(op.result) then
    return refuse("invalid_argument", "node_set: result must be one line")
  end
  if has_control(op.result) then
    return refuse("invalid_argument", "result contains a control character")
  end
  local paths = require("tasks_nvim.paths")
  local before_tree = paths.tree_of(op.id, { root = ctx.root })
  local old
  if before_tree then
    local n = require("tasks_nvim.lernbaum").node(before_tree, ref)
    old = n
        and {
          state = n.state,
          reason = n.reason,
          note = n.note,
          xp = n.xp_own,
          h = n.h_raw or "",
          done_h = n.done_h_raw or "",
        }
      or nil
    if old then
      old.safety = n.safety_eff ~= nil
    end
  end
  local xp
  if op.xp ~= nil then
    xp = op.xp
  elseif op.xp_clear == true then
    xp = ""
  end
  local r, err, info = paths.point(op.id, ref, op.state, op.reason, {
    root = ctx.root,
    today = ctx.today,
    index = false,
    if_match = op.if_match,
    dry_run = ctx.dry,
    note = op.note,
    result = op.result,
    xp = xp,
    h = op.h,
    done_h = op.done_h,
    ack = op.ack == true,
  })
  if not r then
    if info and (info.code == "invalid_argument" or info.code == "not_found") then
      return refuse(info.code, contract.redact(ctx.root, tostring(err)))
    end
    return mutate_failure(ctx, err, info)
  end
  local entry = {
    ok = true,
    id = r.id,
    outcome = r.changed and (ctx.dry and "would_change" or "changed") or "unchanged",
    file = rel(ctx, r.path),
    etag_before = r.etag_before,
    etag_after = (not ctx.dry) and r.etag_after or nil,
    node = json.object({
      line = r.node.line,
      key = r.node.key,
      state = r.node.state,
      xp = touches_xp and r.node.xp or nil,
    }),
    progress = json.object(r.progress),
    changed_ids = (r.changed and not ctx.dry) and { r.id } or {},
  }
  entry.routines_started = routines_written(ctx, r.routines_started, entry.changed_ids)
  -- the inverse gives back what the op touched: the state and reason the point had, its note ("" when it had none)
  if r.changed and not ctx.dry and old and (op.state == nil or old.state) then
    entry.inverse = json.object({
      op = "node_set",
      id = r.id,
      point = r.node.key or ("#" .. tostring(ref)),
      state = op.state ~= nil and old.state or nil,
      reason = op.state ~= nil and old.reason or nil,
      -- a result changes the note of the point: the inverse gives the note back as it was
      note = (op.note ~= nil or op.result ~= nil) and (old.note or "") or nil,
      xp = touches_xp and old.xp or nil,
      xp_clear = (touches_xp and old.xp == nil) or nil,
      h = op.h ~= nil and old.h or nil,
      done_h = op.done_h ~= nil and old.done_h or nil,
      -- the point was closed under `{safety}` before: giving that back was read once already
      ack = (op.state ~= nil and old.safety and (old.state == "learned" or old.state == "seen"))
        or nil,
      if_match = r.etag_after,
    })
  end
  return entry
end

---Mark the reward of a level of a path granted or not (`paths.set_reward`): `level` is the number of the level (`"1"`)
---or `"done"` for the whole path. The inverse gives the mark back.
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_path_reward(op, ctx)
  if op.id == nil or op.level == nil or op.given == nil then
    return refuse("invalid_argument", "path_reward needs id, level and given")
  end
  if has_control(op.level) then
    return refuse("invalid_argument", "level contains a control character")
  end
  local r, err, info = require("tasks_nvim.paths").set_reward(op.id, op.level, op.given, {
    root = ctx.root,
    today = ctx.today,
    if_match = op.if_match,
    dry_run = ctx.dry,
  })
  if not r then
    if info and (info.code == "invalid_argument" or info.code == "not_found") then
      return refuse(info.code, contract.redact(ctx.root, tostring(err)))
    end
    return mutate_failure(ctx, err, info)
  end
  local entry = {
    ok = true,
    id = r.id,
    outcome = r.changed and (ctx.dry and "would_change" or "changed") or "unchanged",
    file = rel(ctx, r.path),
    etag_before = r.etag_before,
    etag_after = (not ctx.dry) and r.etag_after or nil,
    level = json.object({ ref = r.level.ref, line = r.level.line, given = r.level.given }),
    changed_ids = (r.changed and not ctx.dry) and { r.id } or {},
  }
  if r.changed and not ctx.dry then
    entry.inverse = json.object({
      op = "path_reward",
      id = r.id,
      level = r.level.ref,
      given = r.level.before,
      if_match = r.etag_after,
    })
  end
  return entry
end

---Write the levels of a path, its `## Level` section (`paths.set_levels`): `levels` is `{ list, done? }`. The inverse
---carries the levels the section had (none when it held lines a spec cannot carry).
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_path_levels(op, ctx)
  if op.id == nil or op.levels == nil then
    return refuse("invalid_argument", "path_levels needs id and levels")
  end
  -- the door looks into the lists of an operation, not into its objects: the texts of the levels are checked here as
  -- every other text is (C1, a line separator, broken UTF-8; `lernlevel.render` sees only C0 and DEL)
  if type(op.levels) == "table" then
    local texts = {}
    for _, l in ipairs(type(op.levels.list) == "table" and op.levels.list or {}) do
      if type(l) == "table" then
        for _, key in ipairs({ "name", "badge", "reward" }) do
          texts[#texts + 1] = l[key]
        end
      end
    end
    if type(op.levels.done) == "table" then
      texts[#texts + 1] = op.levels.done.reward
    end
    for _, text in pairs(texts) do
      if has_control(text) then
        return refuse("invalid_argument", "levels contain a control character")
      end
    end
  end
  local r, err, info = require("tasks_nvim.paths").set_levels(op.id, op.levels, {
    root = ctx.root,
    today = ctx.today,
    if_match = op.if_match,
    dry_run = ctx.dry,
  })
  if not r then
    if info and (info.code == "invalid_argument" or info.code == "not_found") then
      return refuse(info.code, contract.redact(ctx.root, tostring(err)))
    end
    return mutate_failure(ctx, err, info)
  end
  local entry = {
    ok = true,
    id = r.id,
    outcome = r.changed and (ctx.dry and "would_change" or "changed") or "unchanged",
    file = rel(ctx, r.path),
    etag_before = r.etag_before,
    etag_after = (not ctx.dry) and r.etag_after or nil,
    changed_ids = (r.changed and not ctx.dry) and { r.id } or {},
  }
  if r.changed and not ctx.dry and r.before then
    local list = {}
    for _, l in ipairs(r.before.list) do
      list[#list + 1] = json.object(l)
    end
    entry.inverse = json.object({
      op = "path_levels",
      id = r.id,
      levels = json.object({
        list = json.array(list),
        done = r.before.done and json.object(r.before.done) or nil,
      }),
      if_match = r.etag_after,
    })
  end
  return entry
end

---Add questions to `## Selbstcheck` of a path, or take some out (`paths.set_questions`): one of `add` and `remove`. What
---is added is made one line that opens nothing (`selfcheck.clean`); `questions` says what was written. The inverse of
---one is the other: a question taken out comes back at the end of the list.
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_path_questions(op, ctx)
  if op.id == nil or (op.add == nil) == (op.remove == nil) then
    return refuse("invalid_argument", "path_questions needs id and one of add and remove")
  end
  local key = op.add ~= nil and "add" or "remove"
  local texts = type(op[key]) == "string" and { op[key] } or op[key]
  for _, text in ipairs(texts) do
    if has_control(text) then
      return refuse("invalid_argument", key .. " contains a control character")
    end
  end
  local r, err, info = require("tasks_nvim.paths").set_questions(op.id, { [key] = texts }, {
    root = ctx.root,
    today = ctx.today,
    if_match = op.if_match,
    dry_run = ctx.dry,
  })
  if not r then
    if info and (info.code == "invalid_argument" or info.code == "not_found") then
      return refuse(info.code, contract.redact(ctx.root, tostring(err)))
    end
    return mutate_failure(ctx, err, info)
  end
  local entry = {
    ok = true,
    id = r.id,
    outcome = r.changed and (ctx.dry and "would_change" or "changed") or "unchanged",
    file = rel(ctx, r.path),
    etag_before = r.etag_before,
    etag_after = (not ctx.dry) and r.etag_after or nil,
    questions = json.array(r.questions),
    changed_ids = (r.changed and not ctx.dry) and { r.id } or {},
  }
  if r.changed and not ctx.dry then
    entry.inverse = json.object({
      op = "path_questions",
      id = r.id,
      [key == "add" and "remove" or "add"] = json.array(r.questions),
      if_match = r.etag_after,
    })
  end
  return entry
end

---`question_answer` { id, key, known }: whether the question `key` of `## Selbstcheck` was known
---(`question_answers.answer`), of an open or a finished path. It writes the series of the answers, never the path, so
---no `if_match` and no `changed_ids`. No `inverse`: the same question answered again on the same day replaces the answer.
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_question_answer(op, ctx)
  if op.id == nil or op.key == nil or op.known == nil then
    return refuse("invalid_argument", "question_answer needs id, key and known")
  end
  local r, err, info = require("tasks_nvim.question_answers").answer(op.id, op.key, op.known, {
    root = ctx.root,
    today = ctx.today,
    dry_run = ctx.dry,
  })
  if not r then
    if info and (info.code == "invalid_argument" or info.code == "not_found") then
      return refuse(info.code, contract.redact(ctx.root, tostring(err)))
    end
    return mutate_failure(ctx, err, info)
  end
  return {
    ok = true,
    id = r.id,
    outcome = r.changed and (ctx.dry and "would_change" or "changed") or "unchanged",
    file = r.file,
    question = json.object({
      key = r.key,
      text = r.question,
      state = r.state.state,
      answered = r.state.answered,
      known = r.state.known,
      streak = r.state.streak,
      due = r.state.due,
    }),
    changed_ids = {},
  }
end

---The XP of several points and the rewards of the levels of a path in one write (`paths.set_xp`), its own inverse: the
---same two maps with what stood there, `""` where there was nothing.
---@param op table
---@param ctx table
---@return table entry
local function do_path_xp(op, ctx)
  local points, rewards = op.points or {}, op.rewards or {}
  if op.id == nil or (next(points) == nil and next(rewards) == nil) then
    return refuse("invalid_argument", "path_xp needs id and points or rewards")
  end
  for name, xp in pairs(points) do
    if type(name) ~= "string" or (type(xp) ~= "number" and xp ~= "") then
      return refuse(
        "invalid_argument",
        'path_xp: points maps the key or #index of a point to its XP, "" removes them'
      )
    end
  end
  for ref, reward in pairs(rewards) do
    if type(ref) ~= "string" or type(reward) ~= "string" then
      return refuse(
        "invalid_argument",
        'path_xp: rewards maps the number of a level or done to a text, "" removes it'
      )
    end
    if has_control(reward) then
      return refuse("invalid_argument", "rewards contain a control character")
    end
  end
  local r, err, info = require("tasks_nvim.paths").set_xp(
    op.id,
    { points = points, rewards = rewards },
    {
      root = ctx.root,
      today = ctx.today,
      if_match = op.if_match,
      dry_run = ctx.dry,
    }
  )
  if not r then
    if info and (info.code == "invalid_argument" or info.code == "not_found") then
      return refuse(info.code, contract.redact(ctx.root, tostring(err)))
    end
    return mutate_failure(ctx, err, info)
  end
  local entry = {
    ok = true,
    id = r.id,
    outcome = r.changed and (ctx.dry and "would_change" or "changed") or "unchanged",
    file = rel(ctx, r.path),
    etag_before = r.etag_before,
    etag_after = (not ctx.dry) and r.etag_after or nil,
    changed_ids = (r.changed and not ctx.dry) and { r.id } or {},
  }
  if r.changed and not ctx.dry then
    local before = r.before
    entry.inverse = json.object({
      op = "path_xp",
      id = r.id,
      points = next(before.points) and json.object(before.points) or nil,
      rewards = next(before.rewards) and json.object(before.rewards) or nil,
      if_match = r.etag_after,
    })
  end
  return entry
end

---Promote a learning point (of a path or of a task's `## Lernpunkte`) to a task (`tasks_nvim.promote`).
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_promote(op, ctx)
  local ref = point_ref(op.point)
  if op.container == nil or ref == nil then
    return refuse("invalid_argument", "promote needs container and point")
  end
  for _, key in ipairs({ "container", "point", "area", "title", "actor" }) do
    if has_control(op[key]) then
      return refuse("invalid_argument", key .. " contains a control character")
    end
  end
  if op.title ~= nil and over_limit("title", op.title) then
    return refuse("payload_too_large", over_limit("title", op.title))
  end
  local r, err, info = require("tasks_nvim.promote").promote(op.container, ref, {
    root = ctx.root,
    today = ctx.today,
    area = op.area,
    title = op.title,
    actor = op.actor,
    if_match = op.if_match,
    dry_run = ctx.dry,
    index = false,
  })
  if not r then
    if info and (info.code == "invalid_argument" or info.code == "not_found") then
      return refuse(info.code, contract.redact(ctx.root, tostring(err)))
    end
    return mutate_failure(ctx, err, info)
  end
  local changed = {}
  if not ctx.dry then
    changed = { r.id, r.container }
    vim.list_extend(changed, r.repointed or {})
    ctx.touched[r.id:match("^([^/]+)/")] = true
    ctx.touched[r.container:match("^([^/]+)/")] = true
  end
  return {
    ok = true,
    id = r.id,
    outcome = ctx.dry and "would_create" or "created",
    promoted_from = r.point,
    moved = r.moved,
    repointed = r.repointed,
    file = r.path and rel(ctx, r.path) or nil,
    changed_ids = changed,
    inverse = (not ctx.dry) and json.object({
      op = "unpromote",
      id = r.id,
      container = r.container,
      point = r.key,
    }) or nil,
  }
end

---Take a promotion back while the task holds no work of its own (`promote.unpromote`).
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_unpromote(op, ctx)
  local ref = point_ref(op.point)
  if op.container == nil or ref == nil then
    return refuse("invalid_argument", "unpromote needs container and point")
  end
  local r, err, info = require("tasks_nvim.promote").unpromote(op.container, ref, {
    root = ctx.root,
    today = ctx.today,
    if_match = op.if_match,
    dry_run = ctx.dry,
    index = false,
  })
  if not r then
    if info and (info.code == "invalid_argument" or info.code == "not_found") then
      return refuse(info.code, contract.redact(ctx.root, tostring(err)))
    end
    return mutate_failure(ctx, err, info)
  end
  local changed = {}
  if not ctx.dry then
    changed = { r.container, r.id }
    vim.list_extend(changed, r.repointed or {})
    ctx.touched[r.container:match("^([^/]+)/")] = true
    ctx.touched[r.id:match("^([^/]+)/")] = true
  end
  return {
    ok = true,
    id = r.id,
    outcome = ctx.dry and "would_remove" or "removed",
    container = r.container,
    repointed = r.repointed,
    changed_ids = changed,
  }
end

---The answer of a view operation that failed: the engine's words and the code that says why.
---@param ctx Tasks.OpsCtx
---@param err string|nil
---@param info table|nil
---@return table
local function view_failure(ctx, err, info)
  if info and info.code == "invalid_argument" then
    return refuse("invalid_argument", tostring(err), info.details)
  end
  if info and info.code == "not_found" then
    return refuse("not_found", tostring(err))
  end
  return mutate_failure(ctx, err, info)
end

---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_view_save(op, ctx)
  if op.view == nil then
    return refuse("invalid_argument", "view_save needs view")
  end
  local area, slug = op.area, op.slug
  if op.id ~= nil then
    if area ~= nil or slug ~= nil then
      return refuse("invalid_argument", "view_save takes id or area, not both")
    end
    area, slug = tostring(op.id):match("^([^/]+)/([^/]+)$")
    if not area then
      return refuse("invalid_argument", "expected <area>/<slug>")
    end
  elseif area == nil then
    return refuse("invalid_argument", "view_save needs id or area")
  end
  local views = require("tasks_nvim.views")
  local r, err, info = views.save(ctx.root, area, op.view, {
    slug = slug,
    if_match = op.if_match,
    today = ctx.today,
    dry_run = ctx.dry,
  })
  if not r then
    return view_failure(ctx, err, info)
  end
  local outcome = r.created and "created" or (r.changed and "changed" or "unchanged")
  local entry = {
    ok = true,
    id = r.id,
    outcome = ctx.dry and ("would_" .. (r.created and "create" or "change")) or outcome,
    file = rel(ctx, r.path),
    etag_before = r.etag_before,
    etag_after = (not ctx.dry) and r.etag_after or nil,
    changed_ids = {},
  }
  if ctx.dry or not r.changed then
    return entry
  end
  if r.created then
    entry.inverse = json.object({ op = "view_delete", id = r.id, if_match = r.etag_after })
  elseif r.before then
    entry.inverse = json.object({
      op = "view_save",
      id = r.id,
      view = json.object(r.before),
      if_match = r.etag_after,
    })
  end
  return entry
end

---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_view_delete(op, ctx)
  if op.id == nil then
    return refuse("invalid_argument", "view_delete needs id")
  end
  if op.if_match == nil then
    return refuse(
      "invalid_argument",
      "view_delete needs if_match (the version of the view that was read)"
    )
  end
  local views = require("tasks_nvim.views")
  local r, err, info = views.delete(ctx.root, op.id, { if_match = op.if_match, dry_run = ctx.dry })
  if not r then
    return view_failure(ctx, err, info)
  end
  local entry = {
    ok = true,
    id = r.id,
    outcome = ctx.dry and "would_delete" or "deleted",
    file = rel(ctx, r.path),
    etag_before = r.etag_before,
    changed_ids = {},
  }
  if not ctx.dry and r.before then
    entry.inverse = json.object({ op = "view_save", id = r.id, view = json.object(r.before) })
  end
  return entry
end

---`attach` { id, from, name? }: the clipboard image or the newest screenshot becomes an asset of the task.
---The folders are those the caller named with `attach_dirs` (the hub, from its settings), else those of the
---configuration (`attach.screenshot_dirs`); an operation names no path of this machine.
---A dry run checks the request and the task and reads neither the clipboard nor a folder.
---The entry of `claim` and `release`: the task file changes (`doing` and back) and its version tag with it.
---@param ctx Tasks.OpsCtx
---@param id string
---@param before string|nil  # version tag before
---@param changed boolean
---@return table entry
local function claim_entry(ctx, id, before, changed)
  local task = scan.find(id, { root = ctx.root })
  local entry = {
    ok = true,
    id = id,
    outcome = changed and "changed" or "unchanged",
    etag_before = before,
    etag_after = task and task.etag or before,
    changed_ids = changed and { id } or {},
  }
  local area = vault.parse_id(id)
  if area then
    ctx.touched[area] = true
  end
  return entry
end

---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_claim(op, ctx)
  if op.id == nil then
    return refuse("invalid_argument", "claim needs id")
  end
  local task = scan.find(op.id, { root = ctx.root })
  if not task then
    return refuse("not_found", "no such open task: " .. tostring(op.id))
  end
  -- the machine, role, chat and place of the engine process, as `tasks claim` writes them (never `ip`)
  local here = claims.context()
  local opts = {
    root = ctx.root,
    today = ctx.today,
    by = op.by,
    for_ = op["for"],
    renew = op.renew,
    force = op.force,
    note = op.note,
    host = here.host,
    role = here.role,
    where = here.where,
    session = here.session,
  }
  if ctx.dry then
    local ok, gerr, ginfo = claims.guard(ctx.root, op.id, opts)
    if not ok then
      return mutate_failure(ctx, gerr, ginfo)
    end
    return {
      ok = true,
      id = op.id,
      outcome = "would_change",
      etag_before = task.etag,
      changed_ids = {},
    }
  end
  local r, err, info = claims.acquire(op.id, opts)
  if not r then
    return mutate_failure(ctx, err, info)
  end
  return claim_entry(ctx, op.id, task.etag, true)
end

---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_release(op, ctx)
  if op.id == nil then
    return refuse("invalid_argument", "release needs id")
  end
  local task = scan.find(op.id, { root = ctx.root })
  local opts = {
    root = ctx.root,
    today = ctx.today,
    by = op.by,
    force = op.force,
    note = op.note,
    status = op.status,
  }
  if ctx.dry then
    local ok, gerr, ginfo = claims.guard(ctx.root, op.id, opts)
    if not ok then
      return mutate_failure(ctx, gerr, ginfo)
    end
    return {
      ok = true,
      id = op.id,
      outcome = "would_change",
      etag_before = task and task.etag,
      changed_ids = {},
    }
  end
  local r, err, info = claims.release(op.id, opts)
  if not r then
    return mutate_failure(ctx, err, info)
  end
  return claim_entry(ctx, op.id, task and task.etag, r.released or r.status ~= nil)
end

---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_attach(op, ctx)
  if op.id == nil then
    return refuse("invalid_argument", "attach needs id")
  end
  if op.from ~= "clipboard" and op.from ~= "latest" and op.from ~= "upload" then
    return refuse("invalid_argument", "attach needs from: 'clipboard', 'latest' or 'upload'")
  end
  -- A file the caller of the engine put into its folder; no other way there. The answer names no path.
  if op.from == "upload" then
    if not (ctx.attach and ctx.attach.upload_dir) then
      return refuse("invalid_argument", "attach: no upload folder was given")
    end
    if not require("tasks_nvim.attach_source").plain_upload_name(op.upload) then
      return refuse("invalid_argument", "attach: upload must be a plain file name")
    end
    if type(op.name) ~= "string" or op.name == "" then
      return refuse("invalid_argument", "attach: an upload needs a name")
    end
  elseif op.upload ~= nil then
    return refuse("invalid_argument", "attach: upload belongs to from: 'upload'")
  elseif op.exact ~= nil then
    return refuse("invalid_argument", "attach: exact belongs to from: 'upload'")
  end
  -- The folder of the asset below `assets/`: the one of its kind. The clipboard and the screenshot folders hold
  -- screenshots (the kind they get without one named); an upload without a kind lies in `assets/` itself.
  local kind = op.kind
  if kind == nil and op.from ~= "upload" then
    kind = "screenshot"
  end
  local asset_dir = mutate.asset_dir(kind)
  if not asset_dir then
    return refuse("invalid_argument", "attach: kind must be " .. mutate.ASSET_KINDS_TEXT)
  end
  -- A badge is a picture a level names: only a file the caller hands over, and only one a level may name.
  if kind == "badge" then
    if op.from ~= "upload" then
      return refuse("invalid_argument", "attach: a badge is an upload (from: 'upload')")
    end
    if not mutate.is_badge_name(op.name) then
      return refuse("invalid_argument", "attach: a badge is a png, jpg, jpeg, webp or svg file")
    end
  end
  -- The caller named the folders, and none: only the clipboard (the folders of the system are not looked into).
  if
    op.from == "latest"
    and ctx.attach
    and ctx.attach.dirs_given
    and #(ctx.attach.dirs or {}) == 0
  then
    return refuse(
      "invalid_argument",
      "attach: no screenshot folders were given, only the clipboard is read"
    )
  end
  local drafts = drafts_of(ctx)
  -- an occurrence of a series gets its file before anything is attached (a dry run: the file it would get)
  local task, ferr
  if ctx.dry then
    task = require("tasks_nvim.meeting_write").occurrence_target(op.id, ctx.root)
  elseif is_meeting(ctx, op.id) then
    local made, merr, minfo =
      require("tasks_nvim.meeting_write").materialize(op.id, { root = ctx.root, today = ctx.today })
    if made == nil then
      return mutate_failure(ctx, merr, minfo)
    end
  end
  -- an open task, else an open plan or project file
  if not task then
    task, ferr = mutate.attach_target(op.id, ctx.root, drafts)
  end
  if not task then
    return mutate_failure(ctx, ferr)
  end
  -- `exact`: an asset of this name is there already (the same file, sent again): nothing is attached twice.
  local taken = "attach: the task has an asset of this name already"
  if op.exact and task.folder then
    local name = mutate.asset_name(op.name)
    if name and fsio.is_file(fsio.dirname(task.path) .. "/" .. asset_dir .. "/" .. name) then
      return refuse("exists", taken)
    end
  end
  local entry = {
    ok = true,
    id = task.id,
    outcome = ctx.dry and "would_change" or "changed",
    -- A task an earlier `new` of a dry run would create has no file yet: its version is the one of the draft text.
    etag_before = (drafts and drafts[task.id]) and task.etag or etag_of_file(task.path),
    changed_ids = {},
  }
  if ctx.dry then
    return entry
  end
  local r, err = require("tasks_nvim.attach_source").attach(
    task.id,
    op.from,
    vim.tbl_extend(
      "force",
      { root = ctx.root, today = ctx.today, index = false },
      ctx.attach or {},
      {
        name = op.name,
        kind = kind,
        upload = op.upload,
        exact = op.exact == true or nil,
      }
    )
  )
  if not r then
    -- For folders the caller named (a page's request through the hub) the answer names no folder and no file of this
    -- machine: the page did not name them, and the person's user name is in their paths.
    if op.from == "latest" and ctx.attach and ctx.attach.dirs_given then
      return refuse("invalid_argument", "attach: no new image in the screenshot folders of the hub")
    end
    if op.from == "upload" and tostring(err):find("the upload is not there", 1, true) then
      return refuse("invalid_argument", "attach: the upload is not there")
    end
    -- Taken between the look above and the copy (the message of `mutate.attach` names a path: not passed on).
    if op.exact and tostring(err):find("^asset exists:") then
      return refuse("exists", taken)
    end
    return mutate_failure(ctx, err)
  end
  entry.etag_after = etag_of_file(r.path)
  entry.changed_ids = { r.id }
  entry.file = rel(ctx, r.path)
  entry.asset = r.rel
  entry.link = r.link
  entry.relinked = relinked_entry(r.relinked)
  entry.versions = follow_relinked(ctx, r.relinked)
  if r.updated_err then
    entry.notes = { "updated was not set: " .. contract.redact(ctx.root, r.updated_err) }
  end
  if task.file_kind ~= "checklist" then
    ctx.touched[task.area] = true
  end
  return entry
end

---`history_record` {}: write down the figures of today in the series of the vault (`tasks_nvim.history`): a row for
---every area whose figures changed since its last row; the folder is made on the first run. `rows` says how many
---(a dry run: how many it would be), `file` the month file; `learn_rows` and `learn_file` the same for the series of the
---learning paths (`tasks_nvim.learn_history`). No task changes, so no `id` and no `inverse`.
---@param _ table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_history_record(_, ctx)
  local view, verr = contract.view({ root = ctx.root })
  if not view then
    return fail(ctx, verr)
  end
  local r, err = history.record(view, { today = ctx.today, dry_run = ctx.dry })
  if not r then
    return fail(ctx, err)
  end
  local outcome = "unchanged"
  if r.rows > 0 or r.learn_rows > 0 then
    outcome = ctx.dry and "would_change" or "changed"
  end
  return {
    ok = true,
    outcome = outcome,
    changed_ids = {},
    rows = r.rows,
    file = r.file,
    -- capability `learn_history`: the series of the learning paths, written by the same operation
    learn_rows = r.learn_rows,
    learn_file = r.learn_file,
  }
end

-- ── meetings ─────────────────────────────────────────────────────────────────

---The answer of a meeting operation that failed: a conflict keeps what the caller needs to try again (the version on
---disk, a free name for a board).
---@param ctx Tasks.OpsCtx
---@param err any
---@param info table|nil
---@return table
local function meeting_failure(ctx, err, info)
  if info and info.code == "conflict" then
    return refuse("conflict", contract.redact(ctx.root, tostring(err)), {
      actual = info.actual,
      expected = info.expected,
      suggestion = info.suggestion,
    })
  end
  if info and info.code then
    return refuse(info.code, contract.redact(ctx.root, tostring(err)), info.details)
  end
  return mutate_failure(ctx, err, info)
end

---The entry of a meeting edit (`meeting_write.edit`): changed or not, the versions, the meeting's area touched.
---@param ctx Tasks.OpsCtx
---@param r Tasks.MeetingEdit
---@return table
local function meeting_entry(ctx, r)
  return {
    ok = true,
    id = r.id,
    outcome = r.changed and (ctx.dry and "would_change" or "changed") or "unchanged",
    file = rel(ctx, r.path),
    etag_before = r.etag_before,
    etag_after = (not ctx.dry) and r.etag_after or nil,
    changed_ids = (r.changed and not ctx.dry) and { r.id } or {},
    -- the first entry into an occurrence of a series made (would make) its file
    created = r.created or nil,
  }
end

---Whether any value of a table (deep) has a control character.
---@param t any
---@return boolean
local function any_control(t)
  if type(t) ~= "table" then
    return has_control(t)
  end
  for k, v in pairs(t) do
    if has_control(k) or any_control(v) then
      return true
    end
  end
  return false
end

---The language of the preparation task of a meeting: `op.lang`, else the one the vault's marker file names (as
---`new` takes it for the body), else German.
---@param op table
---@param ctx Tasks.OpsCtx
---@return "de"|"en"
local function prep_lang_of(op, ctx)
  if op.lang == "de" or op.lang == "en" then
    return op.lang
  end
  local marker = require("tasks_nvim.vault_marker").read(ctx.root)
  return marker and marker.lang == "en" and "en" or "de"
end

---The title of the preparation task of a meeting (`meeting_new` with `prep`): `prep_title`, else "Vorbereitung: "
---("Prepare: ") and the meeting's title, cut with an ellipsis to the limit of a title (a meeting title near the limit
---would make the prefixed one too long).
---@param op table
---@param lang "de"|"en"
---@return string
local function prep_title_of(op, lang)
  if type(op.prep_title) == "string" and vim.trim(op.prep_title) ~= "" then
    return vim.trim(op.prep_title)
  end
  local title = (lang == "en" and "Prepare: " or "Vorbereitung: ") .. vim.trim(op.title)
  local max = contract.LIMITS.title
  if vim.fn.strchars(title) > max then
    title = vim.fn.strcharpart(title, 0, max - 1) .. "\226\128\166"
  end
  return title
end

local do_new_meeting_file

---`meeting_new` { area, title, fields?, body?, slug?, lang?, prep?, prep_title? }: make a meeting file
---(`meeting_write.new`); a dry run names the id it would get. With `prep` (capability `meeting_prep`, concept 4.4) a
---task of the same area comes first: `prep_title` or "Vorbereitung: <title>" ("Prepare: " in English), `due` the day
---before the meeting; the meeting names it in `tasks:`. The meeting is judged (a dry run) before the task is made, and
---the task is taken back when the meeting cannot be written after all. The answer names the task (`prep`).
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_meeting_new(op, ctx)
  if not op.prep then
    return do_new_meeting_file(op, ctx)
  end
  local date = type(op.fields) == "table" and op.fields.date or nil
  if type(date) ~= "string" or not model.is_date(date) then
    return refuse(
      "invalid_argument",
      "prep needs the date of the meeting (fields.date, YYYY-MM-DD)"
    )
  end
  if has_control(op.prep_title) then
    return refuse("invalid_argument", "prep_title contains a control character")
  end
  local over = op.prep_title and over_limit("title", op.prep_title)
  if over then
    return refuse("payload_too_large", over)
  end
  -- the meeting as it would be, before anything is written
  local probe = do_new_meeting_file(op, vim.tbl_extend("force", ctx, { dry = true }))
  if not probe.ok then
    return probe
  end
  local lang = prep_lang_of(op, ctx)
  local task = do_new({
    area = op.area,
    title = prep_title_of(op, lang),
    fields = { due = model.add_days(date, -1) },
  }, ctx)
  if not task.ok then
    return task
  end
  local with_prep = vim.deepcopy(op)
  with_prep.fields = vim.deepcopy(op.fields)
  local tasks = type(with_prep.fields.tasks) == "table" and with_prep.fields.tasks
    or (type(with_prep.fields.tasks) == "string" and vim.split(
      with_prep.fields.tasks,
      ",",
      { plain = true }
    ))
    or {}
  -- a dry run made no task file: the meeting cannot name it yet (its `tasks:` is judged against the disk)
  if not ctx.dry then
    tasks[#tasks + 1] = task.id
  end
  with_prep.fields.tasks = tasks
  -- a Lua error while the meeting is written takes the task back too, then goes on as the error it was
  local called, entry = pcall(do_new_meeting_file, with_prep, ctx)
  if not called or not entry.ok then
    if not ctx.dry and task.file then
      os.remove(ctx.root .. "/" .. task.file)
    end
    if not called then
      error(entry, 0)
    end
    return entry
  end
  entry.prep = json.object({ id = task.id, file = task.file })
  if not ctx.dry then
    entry.changed_ids = { entry.id, task.id }
  end
  return entry
end

---A meeting file, as `meeting_new` without `prep` makes it.
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
do_new_meeting_file = function(op, ctx)
  if op.area == nil or op.title == nil then
    return refuse("invalid_argument", "meeting_new needs area and title")
  end
  if
    any_control(op.fields)
    or has_control(op.title)
    or has_control(op.slug)
    or has_control(op.body)
  then
    return refuse("invalid_argument", "the meeting contains a control character")
  end
  if op.body and too_long(op.body, M.MAX_BODY) then
    return refuse("payload_too_large", ("body is longer than %d characters"):format(M.MAX_BODY))
  end
  local over = over_limit("title", op.title)
  for key, value in pairs(op.fields or {}) do
    over = over or over_limit(key, value)
  end
  if over then
    return refuse("payload_too_large", over)
  end
  if op.lang ~= nil and op.lang ~= "de" and op.lang ~= "en" then
    return refuse("invalid_argument", "lang must be de or en")
  end
  local r, err, info = require("tasks_nvim.meeting_write").new(op.area, {
    root = ctx.root,
    today = ctx.today,
    title = op.title,
    fields = op.fields,
    body = op.body,
    slug = op.slug,
    lang = op.lang,
    dry_run = ctx.dry,
  })
  if not r then
    return meeting_failure(ctx, err, info)
  end
  return {
    ok = true,
    id = r.id,
    outcome = ctx.dry and "would_create" or "created",
    file = rel(ctx, r.path),
    slug = r.slug,
    renamed = r.renamed,
    etag_after = (not ctx.dry) and etag_of_file(r.path) or nil,
    changed_ids = ctx.dry and {} or { r.id },
  }
end

---`meeting_set` { id, patch, if_match? }: change the frontmatter of a meeting; the answer has an `inverse`.
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_meeting_set(op, ctx)
  if op.id == nil or op.patch == nil then
    return refuse("invalid_argument", "meeting_set needs id and patch")
  end
  if any_control(op.patch) then
    return refuse("invalid_argument", "the patch contains a control character")
  end
  for key, value in pairs(op.patch) do
    local over = over_limit(key, value)
    if over then
      return refuse("payload_too_large", over)
    end
  end
  local r, err, info = require("tasks_nvim.meeting_write").set(op.id, op.patch, {
    root = ctx.root,
    today = ctx.today,
    if_match = op.if_match,
    dry_run = ctx.dry,
  })
  if not r then
    return meeting_failure(ctx, err, info)
  end
  local entry = meeting_entry(ctx, r)
  if r.changed and not ctx.dry then
    entry.inverse = json.object({
      op = "meeting_set",
      id = r.id,
      patch = json.object(r.before),
      if_match = r.etag_after,
    })
  end
  return entry
end

---`meeting_close` { id, result?, if_match? }: finish a meeting at any time; `result` writes `## Ergebnis` in the same
---step; `without_result` says it has none. The inverse opens it again (`meeting_set` status planned).
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_meeting_close(op, ctx)
  if op.id == nil then
    return refuse("invalid_argument", "meeting_close needs id")
  end
  if op.result ~= nil and (has_control(op.result) or too_long(op.result, M.MAX_SECTION)) then
    return refuse("invalid_argument", "result is too long or contains a control character")
  end
  local r, err, info = require("tasks_nvim.meeting_write").close(op.id, {
    root = ctx.root,
    today = ctx.today,
    if_match = op.if_match,
    dry_run = ctx.dry,
    result = op.result,
  })
  if not r then
    return meeting_failure(ctx, err, info)
  end
  local entry = meeting_entry(ctx, r)
  entry.without_result = r.without_result
  if
    r.changed
    and not ctx.dry
    and r.status_before
    and r.status_before ~= "done"
    and op.result == nil
  then
    entry.inverse = json.object({
      op = "meeting_set",
      id = r.id,
      patch = json.object({ status = r.status_before }),
      if_match = r.etag_after,
    })
  end
  return entry
end

---`meeting_capture` { id, entry, if_match? }: one line of the minutes (`meeting_write.capture`); the inverse sets the
---body as it was (`set_body`).
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_meeting_capture(op, ctx)
  if op.id == nil or op.entry == nil then
    return refuse("invalid_argument", "meeting_capture needs id and entry")
  end
  local allowed = { kind = true, text = true, asset = true, at = true }
  for key, value in pairs(op.entry) do
    if not allowed[key] then
      return refuse(
        "invalid_argument",
        "entry: unknown field " .. tostring(key) .. " (kind, text, asset, at)"
      )
    end
    if type(value) ~= "string" then
      return refuse("invalid_argument", "entry." .. tostring(key) .. " must be text")
    end
  end
  if any_control(op.entry) then
    return refuse("invalid_argument", "entry contains a control character")
  end
  local r, err, info = require("tasks_nvim.meeting_write").capture(op.id, op.entry, {
    root = ctx.root,
    today = ctx.today,
    if_match = op.if_match,
    dry_run = ctx.dry,
  })
  if not r then
    return meeting_failure(ctx, err, info)
  end
  local entry = meeting_entry(ctx, r)
  if r.changed and not ctx.dry and not too_long(r.body_before, M.MAX_SET_BODY) then
    entry.inverse =
      json.object({ op = "set_body", id = r.id, body = r.body_before, if_match = r.etag_after })
  end
  return entry
end

---`meeting_attend` { id, n | name, present?, if_match? }: tick (present, the default) or untick a participant.
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_meeting_attend(op, ctx)
  if op.id == nil or (op.n == nil) == (op.name == nil) then
    return refuse("invalid_argument", "meeting_attend needs id and one of n and name")
  end
  if has_control(op.name) then
    return refuse("invalid_argument", "name contains a control character")
  end
  local present = op.present ~= false
  local r, err, info = require("tasks_nvim.meeting_write").attend(
    op.id,
    { n = op.n, name = op.name },
    present,
    {
      root = ctx.root,
      today = ctx.today,
      if_match = op.if_match,
      dry_run = ctx.dry,
    }
  )
  if not r then
    return meeting_failure(ctx, err, info)
  end
  local entry = meeting_entry(ctx, r)
  if r.changed and not ctx.dry then
    entry.inverse = json.object({
      op = "meeting_attend",
      id = r.id,
      n = op.n,
      name = op.name,
      present = r.was_present == true,
      if_match = r.etag_after,
    })
  end
  return entry
end

---`meeting_followups` { id, n?, area?, fields? }: make tasks of the follow-ups (line `n`, else every line without a
---task), each with `refs: [<meeting>]`; `items` tells each line (`ok`, `id` or `error`). No `inverse`.
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_meeting_followups(op, ctx)
  if op.id == nil then
    return refuse("invalid_argument", "meeting_followups needs id")
  end
  if any_control(op.fields) or has_control(op.area) then
    return refuse("invalid_argument", "the request contains a control character")
  end
  local r, err, info = require("tasks_nvim.meeting_write").followups(op.id, {
    root = ctx.root,
    today = ctx.today,
    items = op.n and { op.n } or nil,
    area = op.area,
    fields = op.fields,
    dry_run = ctx.dry,
  })
  if not r then
    return meeting_failure(ctx, err, info)
  end
  local items, made = {}, {}
  for _, item in ipairs(r.items) do
    items[#items + 1] = json.object({
      n = item.n,
      ok = item.ok,
      id = item.id,
      error = item.error and contract.redact(ctx.root, item.error) or nil,
      note = item.note and contract.redact(ctx.root, item.note) or nil,
    })
    if item.ok and item.id and item.code ~= "unchanged" and not ctx.dry then
      made[#made + 1] = item.id
    end
  end
  if #made > 0 then
    ctx.touched[r.area] = true
  end
  local changed = vim.list_extend({}, made)
  if r.changed and not ctx.dry then
    table.insert(changed, 1, r.id)
  end
  return {
    ok = true,
    id = r.id,
    outcome = (#made > 0 or r.changed) and (ctx.dry and "would_change" or "changed")
      or (ctx.dry and #r.items > 0 and "would_change" or "unchanged"),
    file = rel(ctx, r.path),
    etag_before = r.etag_before,
    etag_after = (not ctx.dry) and r.etag_after or nil,
    items = items,
    notes = r.error and { contract.redact(ctx.root, tostring(r.error)) } or nil,
    changed_ids = changed,
  }
end

---`board_save` { id, name, format, upload, preview?, if_match? }: save a whiteboard into `assets/boards/` of a meeting,
---task, plan or project; a board that is there is replaced only on the version read. The answer has `asset`,
---`preview`, `etag` and `created`.
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_board_save(op, ctx)
  if op.id == nil or op.name == nil or op.format == nil or op.upload == nil then
    return refuse("invalid_argument", "board_save needs id, name, format and upload")
  end
  if not (ctx.attach and ctx.attach.upload_dir) then
    return refuse("invalid_argument", "board_save: no upload folder was given")
  end
  if has_control(op.name) then
    return refuse("invalid_argument", "name contains a control character")
  end
  local r, err, info = require("tasks_nvim.meeting_write").board_save(op.id, {
    root = ctx.root,
    today = ctx.today,
    name = op.name,
    format = op.format,
    upload = op.upload,
    preview = op.preview,
    if_match = op.if_match,
    upload_dir = ctx.attach.upload_dir,
    dry_run = ctx.dry,
  })
  if not r then
    return meeting_failure(ctx, err, info)
  end
  local area = r.id:match("^([^/]+)/")
  if not ctx.dry and not require("tasks_nvim.checklist").is_entry_id(r.id) then
    ctx.touched[area] = true
  end
  return {
    ok = true,
    id = r.id,
    outcome = ctx.dry and (r.created and "would_create" or "would_change")
      or (r.created and "created" or "changed"),
    file = rel(ctx, r.path),
    asset = r.asset,
    preview = r.preview,
    etag = r.etag,
    created = r.created,
    changed_ids = ctx.dry and {} or { r.id },
  }
end

---`chapters_set` { id, asset, chapters: { list }, if_match?, restore? }: write the chapters of a recording (`tasks_nvim.chapters`) into
---`<name>.chapters.vtt` beside it; an empty list takes the file away. A file that is there is replaced only on the
---version read. The text of the task or meeting stays as it is, so its version does too.
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_chapters_set(op, ctx)
  if op.id == nil or op.asset == nil or op.chapters == nil then
    return refuse("invalid_argument", "chapters_set needs id, asset and chapters")
  end
  for key in pairs(op.chapters) do
    if key ~= "list" then
      return refuse("invalid_argument", "chapters must be { list }")
    end
  end
  local r, err, info = require("tasks_nvim.chapters").set(op.id, {
    root = ctx.root,
    asset = op.asset,
    chapters = op.chapters.list,
    restore = op.restore,
    if_match = op.if_match,
    dry_run = ctx.dry,
  })
  if not r then
    return meeting_failure(ctx, err, info)
  end
  local outcome = "unchanged"
  if r.changed then
    outcome = r.created and (ctx.dry and "would_create" or "created")
      or (ctx.dry and "would_change" or "changed")
  end
  local entry = {
    ok = true,
    id = r.id,
    outcome = outcome,
    file = rel(ctx, r.path),
    asset = r.asset,
    etag_before = r.etag_before,
    etag = r.etag,
    changed_ids = (r.changed and not ctx.dry) and { r.id } or {},
  }
  if r.changed and not ctx.dry and r.before then
    entry.inverse = json.object({
      op = "chapters_set",
      id = r.id,
      asset = r.asset,
      chapters = json.object({ list = vim.tbl_map(json.object, r.before) }),
      if_match = r.etag,
    })
    -- a title from another program may be longer than a caller may set: the undo says that it puts it back
    local limits = require("tasks_nvim.chapters")
    local longest = 0
    for _, c in ipairs(r.before) do
      longest = math.max(longest, vim.fn.strchars(c.title))
    end
    if longest > limits.MAX_RESTORED_TITLE then
      entry.inverse = nil -- an undo that would be refused is not offered
    elseif longest > limits.MAX_TITLE then
      entry.inverse.restore = true
    end
  end
  return entry
end

-- ── checklists ───────────────────────────────────────────────────────────────

---`created` of `fields` (the inverse of a delete carries it), or nil and why it is not one.
---@param fields any
---@param allowed table<string, boolean>
---@return table|nil
---@return string|nil err
local function created_fields(fields, allowed)
  fields = fields or {}
  for key, value in pairs(fields) do
    if not allowed[key] or type(value) ~= "string" then
      local names = vim.tbl_keys(allowed)
      table.sort(names)
      return nil, "fields takes " .. table.concat(names, " and ") .. ", as text"
    end
  end
  return fields, nil
end

---`checklist_new` { title, id?, fields? }: make a checklist (`_list-<slug>/list.md`, `checklist.list_new`). The inverse
---is `checklist_delete`. `id` and `fields.created` carry a list made again (the inverse of `checklist_delete`).
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_checklist_new(op, ctx)
  if op.title == nil then
    return refuse("invalid_argument", "checklist_new needs title")
  end
  if has_control(op.title) or any_control(op.fields) then
    return refuse("invalid_argument", "the list contains a control character")
  end
  if over_limit("title", op.title) then
    return refuse("payload_too_large", "title is too long")
  end
  local fields, ferr = created_fields(op.fields, { created = true })
  if not fields then
    return refuse("invalid_argument", "checklist_new: " .. ferr)
  end
  local r, err, info = require("tasks_nvim.checklist").list_new(op.title, {
    root = ctx.root,
    today = ctx.today,
    id = op.id,
    created = fields.created,
    dry_run = ctx.dry,
  })
  if not r then
    return meeting_failure(ctx, err, info)
  end
  local entry = {
    ok = true,
    id = r.id,
    outcome = ctx.dry and "would_create" or "created",
    file = rel(ctx, r.path),
    changed_ids = ctx.dry and {} or { r.id },
  }
  if not ctx.dry then
    entry.etag_after = etag_of_file(r.path)
    entry.inverse = json.object({ op = "checklist_delete", id = r.id })
  end
  return entry
end

---`checklist_set` { id, title, if_match? }: rename a checklist; the answer has an `inverse`.
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_checklist_set(op, ctx)
  if op.id == nil or op.title == nil then
    return refuse("invalid_argument", "checklist_set needs id and title")
  end
  if has_control(op.title) then
    return refuse("invalid_argument", "the title contains a control character")
  end
  if over_limit("title", op.title) then
    return refuse("payload_too_large", "title is too long")
  end
  local r, err, info = require("tasks_nvim.checklist").list_set(
    op.id,
    op.title,
    { root = ctx.root, today = ctx.today, if_match = op.if_match, dry_run = ctx.dry }
  )
  if not r then
    return meeting_failure(ctx, err, info)
  end
  local entry = {
    ok = true,
    id = r.id,
    outcome = r.changed and (ctx.dry and "would_change" or "changed") or "unchanged",
    file = rel(ctx, r.path),
    etag_before = r.etag_before,
    etag_after = r.etag_after,
    changed_ids = (r.changed and not ctx.dry) and { r.id } or {},
  }
  if r.changed and not ctx.dry then
    entry.inverse =
      json.object({ op = "checklist_set", id = r.id, title = r.before, if_match = r.etag_after })
  end
  return entry
end

---`checklist_delete` { id }: delete a checklist that holds no entries. The inverse makes it again.
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_checklist_delete(op, ctx)
  if op.id == nil then
    return refuse("invalid_argument", "checklist_delete needs id")
  end
  local r, err, info = require("tasks_nvim.checklist").list_delete(op.id, {
    root = ctx.root,
    dry_run = ctx.dry,
  })
  if not r then
    return meeting_failure(ctx, err, info)
  end
  local entry = {
    ok = true,
    id = r.id,
    outcome = ctx.dry and "would_delete" or "deleted",
    file = rel(ctx, r.path),
    changed_ids = ctx.dry and {} or { r.id },
  }
  if not ctx.dry then
    local back = { op = "checklist_new", id = r.id, title = r.title }
    if r.created ~= "" then
      back.fields = json.object({ created = r.created })
    end
    entry.inverse = json.object(back)
  end
  return entry
end

---`entry_add` { list, title, tags?, body?, id?, fields? }: make an entry of a checklist (`checklist.add`); `#words` of
---the title become tags. The inverse is `entry_delete` on the version just written. `id` (`_list-<list>/<slug>`, in
---place of `list`) and `fields` (`created`, `done`; `rank`, a number) carry an entry made again: the inverse of
---`entry_delete`.
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_entry_add(op, ctx)
  if op.title == nil or (op.list == nil and op.id == nil) then
    return refuse("invalid_argument", "entry_add needs list (or id) and title")
  end
  if
    has_control(op.title)
    or has_control(op.body)
    or any_control(op.fields)
    or any_control(op.tags)
  then
    return refuse("invalid_argument", "the entry contains a control character")
  end
  if op.body and too_long(op.body, M.MAX_BODY) then
    return refuse("payload_too_large", ("body is longer than %d characters"):format(M.MAX_BODY))
  end
  if over_limit("title", op.title) then
    return refuse("payload_too_large", "title is too long")
  end
  local checklist = require("tasks_nvim.checklist")
  local list, slug = op.list, nil
  if op.id ~= nil then
    local id_list, id_slug = checklist.split_id(op.id)
    if not id_list then
      return refuse("invalid_argument", id_slug)
    end
    if list ~= nil and list ~= id_list then
      return refuse("invalid_argument", "entry_add: id names another list than list")
    end
    list, slug = id_list, id_slug
  end
  -- `rank` is the one number of `fields`: the place of an entry made again in the list's own order; `favorite` the
  -- one boolean: an entry made again that was pinned on top
  local rank = type(op.fields) == "table" and op.fields.rank or nil
  if rank ~= nil and type(rank) ~= "number" then
    return refuse("invalid_argument", "entry_add: fields.rank must be a number")
  end
  local favorite = type(op.fields) == "table" and op.fields.favorite or nil
  if favorite ~= nil and type(favorite) ~= "boolean" then
    return refuse("invalid_argument", "entry_add: fields.favorite must be true or false")
  end
  -- `parent` the one slug: an entry made again that stood nested under another of the list
  local parent = type(op.fields) == "table" and op.fields.parent or nil
  if parent ~= nil and type(parent) ~= "string" then
    return refuse("invalid_argument", "entry_add: fields.parent must be the slug of an entry")
  end
  local text_fields = op.fields
  if rank ~= nil or favorite ~= nil or parent ~= nil then
    text_fields = vim.deepcopy(op.fields)
    text_fields.rank = nil
    text_fields.favorite = nil
    text_fields.parent = nil
  end
  local fields, ferr = created_fields(text_fields, { created = true, done = true })
  if not fields then
    return refuse(
      "invalid_argument",
      "entry_add: " .. ferr .. " (rank as a number, favorite as true or false, parent as a slug)"
    )
  end
  local r, err, info = checklist.add(list, op.title, {
    root = ctx.root,
    today = ctx.today,
    slug = slug,
    created = fields.created,
    done = fields.done,
    rank = rank,
    favorite = favorite,
    parent = parent,
    tags = op.tags,
    body = op.body,
    dry_run = ctx.dry,
  })
  if not r then
    return meeting_failure(ctx, err, info)
  end
  local etag = (not ctx.dry) and etag_of_file(r.path) or nil
  local entry = {
    ok = true,
    id = r.id,
    outcome = ctx.dry and "would_create" or "created",
    file = rel(ctx, r.path),
    slug = r.slug,
    etag_after = etag,
    changed_ids = ctx.dry and {} or { r.id },
  }
  if etag then
    entry.inverse = json.object({ op = "entry_delete", id = r.id, if_match = etag })
  end
  return entry
end

---`entry_set` { id, title?, done?, tags?, body?, favorite?, parent?, if_match? }: change an entry of a checklist: its title,
---tick it (`done: true`) or open it again (`done: false`), its tags (the whole list), its text, or pin it on top of its
---list (`favorite: true`) and take it back (`false`), or nest it under another entry of its list (`parent`: its id;
---"" puts it on top again; `checklist.set` refuses a loop and more than `checklist.MAX_DEPTH` levels); the answer has
---an `inverse`.
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_entry_set(op, ctx)
  if
    op.id == nil
    or (
      op.title == nil
      and op.done == nil
      and op.done_on == nil
      and op.tags == nil
      and op.body == nil
      and op.favorite == nil
      and op.parent == nil
    )
  then
    return refuse(
      "invalid_argument",
      "entry_set needs id and title, done, tags, body, favorite or parent"
    )
  end
  if has_control(op.title) or has_control(op.body) or any_control(op.tags) then
    return refuse("invalid_argument", "the change contains a control character")
  end
  if op.title ~= nil and over_limit("title", op.title) then
    return refuse("payload_too_large", "title is too long")
  end
  if op.body and too_long(op.body, M.MAX_BODY) then
    return refuse("payload_too_large", ("body is longer than %d characters"):format(M.MAX_BODY))
  end
  local r, err, info = require("tasks_nvim.checklist").set(op.id, {
    title = op.title,
    done = op.done,
    done_on = op.done_on,
    tags = op.tags,
    body = op.body,
    favorite = op.favorite,
    parent = op.parent,
  }, { root = ctx.root, today = ctx.today, if_match = op.if_match, dry_run = ctx.dry })
  if not r then
    return meeting_failure(ctx, err, info)
  end
  local entry = {
    ok = true,
    id = r.id,
    outcome = r.changed and (ctx.dry and "would_change" or "changed") or "unchanged",
    file = rel(ctx, r.path),
    etag_before = r.etag_before,
    etag_after = r.etag_after,
    changed_ids = (r.changed and not ctx.dry) and { r.id } or {},
  }
  if r.changed and not ctx.dry then
    local back = { op = "entry_set", id = r.id, if_match = r.etag_after }
    back.title = r.before.title
    -- the way back of a tick opens it (`done: false`); that of an opening ticks it on its day again (`done_on`)
    if type(r.before.done) == "string" then
      back.done_on = r.before.done
    else
      back.done = r.before.done
    end
    back.tags = r.before.tags
    back.body = r.before.body
    back.favorite = r.before.favorite
    back.parent = r.before.parent
    entry.inverse = json.object(back)
  end
  return entry
end

---`entry_delete` { id, if_match? }: delete an entry of a checklist with its attachments. An entry without attachments
---can be made again: its inverse is `entry_add` with its id, title, tags, text, time, state, rank and favorite; one with attachments has
---no inverse (the files are gone; the vault's history has them).
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_entry_delete(op, ctx)
  if op.id == nil then
    return refuse("invalid_argument", "entry_delete needs id")
  end
  local r, err, info = require("tasks_nvim.checklist").delete(op.id, {
    root = ctx.root,
    if_match = op.if_match,
    dry_run = ctx.dry,
  })
  if not r then
    return meeting_failure(ctx, err, info)
  end
  local entry = {
    ok = true,
    id = r.id,
    outcome = ctx.dry and "would_delete" or "deleted",
    file = rel(ctx, r.path),
    etag_before = r.etag_before,
    changed_ids = ctx.dry and {} or { r.id },
  }
  local e = r.entry
  -- made again only from what `entry_add` takes: a time stamp of `created` (a file written by hand may hold another)
  -- and a text it would not refuse
  if
    not ctx.dry
    and not r.had_assets
    and e.created:match("^%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%dZ$")
    and not too_long(e.body, M.MAX_BODY)
  then
    local back = {
      op = "entry_add",
      id = e.id,
      title = e.title,
      fields = json.object({
        created = e.created,
        done = e.done,
        rank = e.rank,
        favorite = e.favorite,
        parent = e.parent,
      }),
    }
    if #e.tags > 0 then
      back.tags = e.tags
    end
    if e.body ~= "" then
      back.body = e.body
    end
    entry.inverse = json.object(back)
  end
  return entry
end

---`entry_move` { id, before? | after?, if_match? }: move an entry of a checklist right before or right after another
---entry of the same list in the list's own order (`checklist.move`: the `rank` of the moved entry and of the entries
---below it that need one). Its inverse is an `entry_move` back to where it stood (the order comes back; the ranks of
---the others may differ).
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_entry_move(op, ctx)
  if op.id == nil or (op.before == nil) == (op.after == nil) then
    return refuse("invalid_argument", "entry_move needs id and exactly one of before and after")
  end
  local r, err, info = require("tasks_nvim.checklist").move(
    op.id,
    { before = op.before, after = op.after },
    { root = ctx.root, if_match = op.if_match, dry_run = ctx.dry }
  )
  if not r then
    local failed = meeting_failure(ctx, err, info)
    -- a write that failed half way: the entries written already, so that a client reads them again
    if type(info) == "table" and type(info.written) == "table" and #info.written > 0 then
      failed.changed_ids = vim.list_slice(info.written, 1)
    end
    return failed
  end
  local entry = {
    ok = true,
    id = r.id,
    outcome = r.changed and (ctx.dry and "would_change" or "changed") or "unchanged",
    file = rel(ctx, r.path),
    etag_before = r.etag_before,
    etag_after = r.etag_after,
    changed_ids = (r.changed and not ctx.dry) and r.written or {},
  }
  if r.changed and not ctx.dry then
    entry.inverse = json.object({
      op = "entry_move",
      id = r.id,
      before = r.back.before,
      after = r.back.after,
      if_match = r.etag_after,
    })
  end
  return entry
end

---`entry_relist` { id, list, fields?, if_match? }: move an entry of a checklist with its attachments into another list
---of the vault (`checklist.relist`): it keeps its slug, state, tags, text and `favorite`, and has no rank there
---(`fields.rank`, a number, gives it one). `id` of the answer is the entry in its new list, `from` where it was. Its inverse is an
---`entry_relist` back, with the rank it had.
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_entry_relist(op, ctx)
  if op.id == nil or op.list == nil then
    return refuse("invalid_argument", "entry_relist needs id and list")
  end
  local rank = type(op.fields) == "table" and op.fields.rank or nil
  if rank ~= nil and type(rank) ~= "number" then
    return refuse("invalid_argument", "entry_relist: fields.rank must be a number")
  end
  if
    type(op.fields) == "table"
    and next(op.fields, nil) ~= nil
    and (next(op.fields, nil) ~= "rank" or next(op.fields, "rank") ~= nil)
  then
    return refuse("invalid_argument", "entry_relist: fields takes rank only")
  end
  local r, err, info = require("tasks_nvim.checklist").relist(op.id, op.list, {
    root = ctx.root,
    rank = rank,
    if_match = op.if_match,
    dry_run = ctx.dry,
  })
  if not r then
    return meeting_failure(ctx, err, info)
  end
  local entry = {
    ok = true,
    id = r.id,
    from = r.from,
    outcome = ctx.dry and "would_move" or "moved",
    file = rel(ctx, r.path),
    etag_before = r.etag_before,
    etag_after = (not ctx.dry) and r.etag_after or nil,
    changed_ids = ctx.dry and {} or { r.from, r.id },
  }
  if not ctx.dry then
    local from_list = require("tasks_nvim.checklist").split_id(r.from)
    entry.inverse = json.object({
      op = "entry_relist",
      id = r.id,
      list = from_list,
      fields = r.rank_before ~= nil and json.object({ rank = r.rank_before }) or nil,
      if_match = r.etag_after,
    })
  end
  return entry
end

---`entry_promote` { id, area, if_match?, lang?, children? }: make an entry of a checklist a task of `area`
---(`checklist.promote`): the task gets its title, text, tags and attachments, the entry is gone. An entry with entries
---below it needs `children`: `take` puts them into the task as points and deletes them, `keep` leaves them in the list
---one level up (capability `entry_children`). `id` of the answer is the new task; `from` the entry; `left` the entries
---below it that could not be deleted or moved up. No inverse.
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_entry_promote(op, ctx)
  if op.id == nil or op.area == nil then
    return refuse("invalid_argument", "entry_promote needs id and area")
  end
  if op.lang ~= nil and op.lang ~= "de" and op.lang ~= "en" then
    return refuse("invalid_argument", "lang must be de or en")
  end
  if op.children ~= nil and op.children ~= "take" and op.children ~= "keep" then
    return refuse("invalid_argument", "children must be take or keep")
  end
  local r, err, info = require("tasks_nvim.checklist").promote(op.id, op.area, {
    root = ctx.root,
    today = ctx.today,
    if_match = op.if_match,
    lang = op.lang,
    dry_run = ctx.dry,
    children = op.children,
  })
  if not r then
    return meeting_failure(ctx, err, info)
  end
  if not ctx.dry then
    ctx.touched[r.area] = true
  end
  local entry = {
    ok = true,
    id = r.id,
    from = r.from,
    outcome = ctx.dry and "would_create" or "created",
    file = rel(ctx, r.path),
    etag_after = (not ctx.dry) and etag_of_file(r.path) or nil,
    changed_ids = ctx.dry and {} or { r.id, r.from },
  }
  if r.left and #r.left > 0 then
    entry.left = r.left
  end
  return entry
end

---`entry_from_item` { id, item, created?, if_match? }: make point `item` (1-based) of the text of entry `id` an entry of
---its own nested under it (`checklist.from_item`; `created`, `YYYY-MM-DDTHH:MM:SSZ`, the time it is made at). `id` of the answer is the new entry, `from` the entry whose text it left.
---Its inverse is `entry_to_item` of the new entry back to the same place. Capability `entry_children`.
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_entry_from_item(op, ctx)
  if op.id == nil or op.item == nil then
    return refuse("invalid_argument", "entry_from_item needs id and item")
  end
  local r, err, info = require("tasks_nvim.checklist").from_item(op.id, op.item, {
    root = ctx.root,
    today = ctx.today,
    created = op.created,
    if_match = op.if_match,
    dry_run = ctx.dry,
  })
  if not r then
    return meeting_failure(ctx, err, info)
  end
  local entry = {
    ok = true,
    id = r.id,
    from = r.from,
    outcome = ctx.dry and "would_create" or "created",
    file = rel(ctx, r.path),
    etag_before = r.etag_before,
    etag_after = r.etag_after,
    changed_ids = ctx.dry and {} or { r.id, r.from },
  }
  if not ctx.dry then
    entry.inverse =
      json.object({ op = "entry_to_item", id = r.id, at = r.item, if_match = r.child_etag })
  end
  return entry
end

---`entry_to_item` { id, at?, if_match? }: put entry `id` back into the text of the entry it stands under as a point
---(`checklist.to_item`; `at`: its place among the points, default the last) and delete it. `id` of the answer is the
---entry whose text took it, `from` the entry that is gone. Its inverse is `entry_from_item` of that point. Capability
---`entry_children`.
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_entry_to_item(op, ctx)
  if op.id == nil then
    return refuse("invalid_argument", "entry_to_item needs id")
  end
  local r, err, info = require("tasks_nvim.checklist").to_item(op.id, {
    root = ctx.root,
    today = ctx.today,
    at = op.at,
    if_match = op.if_match,
    dry_run = ctx.dry,
  })
  if not r then
    return meeting_failure(ctx, err, info)
  end
  local entry = {
    ok = true,
    id = r.id,
    from = r.from,
    outcome = ctx.dry and "would_change" or "changed",
    file = rel(ctx, r.path),
    etag_before = r.etag_before,
    etag_after = r.etag_after,
    changed_ids = ctx.dry and {} or { r.id, r.from },
  }
  if not ctx.dry then
    entry.inverse =
      json.object({ op = "entry_from_item", id = r.id, item = r.item, if_match = r.etag_after })
  end
  return entry
end

-- ── milestones ───────────────────────────────────────────────────────────────

---`milestone_new`: make a milestone file.
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_milestone_new(op, ctx)
  if op.area == nil or op.title == nil then
    return refuse("invalid_argument", "milestone_new needs area and title")
  end
  for _, key in ipairs({ "area", "title", "due", "close", "status", "summary", "slug", "includes" }) do
    if has_control(op[key]) then
      return refuse("invalid_argument", key .. " contains a control character")
    end
  end
  local over = over_limit("title", op.title)
    or over_limit("area", op.area)
    or (op.slug and over_limit("slug", op.slug))
    or (op.summary and over_limit("summary", op.summary))
    or (op.includes and over_limit("includes", op.includes))
  if over then
    return refuse("payload_too_large", over)
  end
  local r, err, info = require("tasks_nvim.milestones").new(op.area, {
    root = ctx.root,
    today = ctx.today,
    title = op.title,
    due = op.due,
    includes = op.includes,
    close = op.close,
    status = op.status,
    summary = op.summary,
    slug = op.slug,
    dry_run = ctx.dry,
  })
  if not r then
    if info and info.code == "invalid_argument" then
      return refuse("invalid_argument", tostring(err), info.details)
    end
    return mutate_failure(ctx, err, info)
  end
  return {
    ok = true,
    id = r.id,
    outcome = ctx.dry and "would_create" or "created",
    file = rel(ctx, r.path),
    slug = r.slug,
    renamed = r.renamed,
    changed_ids = ctx.dry and {} or { r.id },
  }
end

---`milestone_set`: change the frontmatter of a milestone; the answer has an `inverse`.
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_milestone_set(op, ctx)
  if op.id == nil or op.patch == nil then
    return refuse("invalid_argument", "milestone_set needs id and patch")
  end
  for key, value in pairs(op.patch) do
    if has_control(key) or has_control(value) then
      return refuse("invalid_argument", "the patch contains a control character")
    end
    local over = over_limit(key, value)
    if over then
      return refuse("payload_too_large", over)
    end
  end
  local r, err, info = require("tasks_nvim.milestones").set(op.id, op.patch, {
    root = ctx.root,
    today = ctx.today,
    if_match = op.if_match,
    dry_run = ctx.dry,
  })
  if not r then
    if info and info.code == "invalid_argument" then
      return refuse("invalid_argument", tostring(err), info.details)
    end
    if info and info.code == "not_found" then
      return refuse("not_found", tostring(err))
    end
    return mutate_failure(ctx, err, info)
  end
  local entry = {
    ok = true,
    id = r.id,
    outcome = r.changed and (ctx.dry and "would_change" or "changed") or "unchanged",
    file = rel(ctx, r.path),
    etag_before = r.etag_before,
    etag_after = (not ctx.dry) and r.etag_after or nil,
    changed_ids = (r.changed and not ctx.dry) and { r.id } or {},
  }
  if r.changed and not ctx.dry then
    entry.inverse = json.object({
      op = "milestone_set",
      id = r.id,
      patch = json.object(r.before),
      if_match = r.etag_after,
    })
  end
  return entry
end

---Bring the milestones in line after an operation of `SETTLES` that wrote something: what it reached or opened again
---goes into its entry (and into `changed_ids`). A failure is a note; the operation stands.
---@param name string
---@param entry table
---@param ctx Tasks.OpsCtx
---@return table entry
local function settle_after(name, entry, ctx)
  if ctx.dry or not SETTLES[name] or type(entry) ~= "table" or not entry.ok then
    return entry
  end
  if #(entry.changed_ids or {}) == 0 then
    return entry
  end
  local ran, res =
    pcall(require("tasks_nvim.milestones").settle, { root = ctx.root, today = ctx.today })
  if not ran then
    entry.notes = entry.notes or {}
    entry.notes[#entry.notes + 1] =
      contract.redact(ctx.root, "reaching milestones: " .. tostring(res))
    return entry
  end
  if #res.reached > 0 then
    entry.milestones_reached = res.reached
  end
  if #res.reopened > 0 then
    entry.milestones_reopened = res.reopened
  end
  for _, id in ipairs(vim.list_extend(vim.list_slice(res.reached, 1), res.reopened)) do
    if not vim.tbl_contains(entry.changed_ids, id) then
      entry.changed_ids[#entry.changed_ids + 1] = id
    end
  end
  for _, note in ipairs(res.notes) do
    entry.notes = entry.notes or {}
    entry.notes[#entry.notes + 1] = contract.redact(ctx.root, note)
  end
  return entry
end

-- ── contacts ─────────────────────────────────────────────────────────────────

---The entry of a contact edit: changed or not, the versions.
---@param ctx Tasks.OpsCtx
---@param r Tasks.ContactEdit
---@return table
local function contact_entry(ctx, r)
  return {
    ok = true,
    id = r.id,
    outcome = r.changed and (ctx.dry and "would_change" or "changed") or "unchanged",
    file = rel(ctx, r.path),
    etag_before = r.etag_before,
    etag_after = (not ctx.dry) and r.etag_after or nil,
    changed_ids = (r.changed and not ctx.dry) and { r.id } or {},
  }
end

---`contact_new` { area | id, name, fields?, body?, slug?, lang? }: make a contact file (`contact_write.new`); a dry run
---names the id it would get. The inverse is `contact_delete` on the version just written.
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_contact_new(op, ctx)
  -- `id` is `area` and `slug` in one word (the inverse of `contact_delete` names the contact it makes again by it)
  local area, slug = op.area, op.slug
  if op.id ~= nil then
    local id_area, id_slug = vault.parse_id(tostring(op.id))
    if not id_area or not id_slug then
      return refuse("invalid_argument", "id: expected <area>/<slug>")
    end
    if (area ~= nil and area ~= id_area) or (slug ~= nil and slug ~= id_slug) then
      return refuse(
        "invalid_argument",
        "contact_new: id names another area or slug than area and slug"
      )
    end
    area, slug = id_area, id_slug
  end
  if area == nil or op.name == nil then
    return refuse("invalid_argument", "contact_new needs area (or id) and name")
  end
  if
    any_control(op.fields)
    or has_control(op.name)
    or has_control(slug)
    or has_control(area)
    or has_control(op.body)
  then
    return refuse("invalid_argument", "the contact contains a control character")
  end
  if op.body and too_long(op.body, M.MAX_BODY) then
    return refuse("payload_too_large", ("body is longer than %d characters"):format(M.MAX_BODY))
  end
  local over = over_limit("title", op.name)
  for key, value in pairs(op.fields or {}) do
    over = over or over_limit(key, value)
  end
  if over then
    return refuse("payload_too_large", "a field is too long")
  end
  if op.lang ~= nil and op.lang ~= "de" and op.lang ~= "en" then
    return refuse("invalid_argument", "lang must be de or en")
  end
  local r, err, info = require("tasks_nvim.contact_write").new(area, {
    root = ctx.root,
    today = ctx.today,
    name = op.name,
    fields = op.fields,
    body = op.body,
    slug = slug,
    lang = op.lang,
    dry_run = ctx.dry,
  })
  if not r then
    return contact_failure(ctx, err, info)
  end
  local etag = (not ctx.dry) and etag_of_file(r.path) or nil
  local entry = {
    ok = true,
    id = r.id,
    outcome = ctx.dry and "would_create" or "created",
    file = rel(ctx, r.path),
    slug = r.slug,
    renamed = r.renamed,
    etag_after = etag,
    changed_ids = ctx.dry and {} or { r.id },
  }
  if etag then
    entry.inverse = json.object({ op = "contact_delete", id = r.id, if_match = etag })
  end
  return entry
end

---`contact_set` { id, patch, if_match? }: change the frontmatter of a contact; the answer has an `inverse`.
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_contact_set(op, ctx)
  if op.id == nil or op.patch == nil then
    return refuse("invalid_argument", "contact_set needs id and patch")
  end
  if any_control(op.patch) then
    return refuse("invalid_argument", "the patch contains a control character")
  end
  for key, value in pairs(op.patch) do
    if over_limit(key, value) then
      return refuse("payload_too_large", "a field is too long")
    end
  end
  local r, err, info = require("tasks_nvim.contact_write").set(op.id, op.patch, {
    root = ctx.root,
    today = ctx.today,
    if_match = op.if_match,
    dry_run = ctx.dry,
  })
  if not r then
    return contact_failure(ctx, err, info)
  end
  local entry = contact_entry(ctx, r)
  if r.changed and not ctx.dry then
    entry.inverse = json.object({
      op = "contact_set",
      id = r.id,
      patch = json.object(r.before),
      if_match = r.etag_after,
    })
  end
  return entry
end

---`contact_delete` { id, if_match? }: delete a contact file. The inverse makes it again (`contact_new` with its slug,
---fields and text).
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_contact_delete(op, ctx)
  if op.id == nil then
    return refuse("invalid_argument", "contact_delete needs id")
  end
  local r, err, info = require("tasks_nvim.contact_write").delete(op.id, {
    root = ctx.root,
    if_match = op.if_match,
    dry_run = ctx.dry,
  })
  if not r then
    return contact_failure(ctx, err, info)
  end
  local entry = {
    ok = true,
    id = r.id,
    outcome = ctx.dry and "would_delete" or "deleted",
    file = rel(ctx, r.path),
    etag_before = r.etag_before,
    changed_ids = ctx.dry and {} or { r.id },
  }
  if not ctx.dry then
    local c = r.contact
    local fields = {}
    for _, key in ipairs(require("tasks_nvim.contacts").KEYS) do
      local value = c[key]
      if key ~= "name" and value ~= nil and not (type(value) == "table" and #value == 0) then
        fields[key] = value
      end
    end
    entry.inverse = json.object({
      op = "contact_new",
      id = r.id,
      name = c.name,
      fields = json.object(fields),
      -- the body as the file holds it may end its lines with CRLF; contact_new takes LF only (a CR is a control
      -- character to it), so the undo of a delete of a file written on Windows was refused
      body = vim.trim(require("tasks_nvim.fsio").lf(c.body)),
    })
  end
  return entry
end

---`contacts_import` { area, text, as, delimiter?, lang? }: make contacts of the text of a vCard (`as` `vcf`) or CSV
---(`csv`) file (`contacts_io.import_text`). A record whose mail a contact of the vault (or an earlier record) holds is a
---duplicate: named with the id of the holder, never imported, never overwritten. The answer carries the `report`
---(`created`, `duplicates`, `refused`, `problems`, `messages`); a dry run names the ids the contacts would get. No line
---of it names a mail address or a number. No `inverse`: undo is `contact_delete` of each id made.
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_contacts_import(op, ctx)
  if op.area == nil or op.text == nil or op.as == nil then
    return refuse("invalid_argument", "contacts_import needs area, text and as")
  end
  if op.as ~= "vcf" and op.as ~= "csv" then
    return refuse("invalid_argument", "as must be vcf or csv")
  end
  if op.lang ~= nil and op.lang ~= "de" and op.lang ~= "en" then
    return refuse("invalid_argument", "lang must be de or en")
  end
  if #op.text > M.MAX_IMPORT_TEXT then
    return refuse("payload_too_large", ("text is longer than %d bytes"):format(M.MAX_IMPORT_TEXT))
  end
  if not vault.valid_area(op.area) or not vault.has_area(ctx.root, op.area) then
    return refuse("not_found", "unknown area: " .. cut(fsio.clean(tostring(op.area)), 80))
  end
  local contacts = require("tasks_nvim.contacts")
  local rep, err = require("tasks_nvim.contacts_io").import_text(op.text, op.area, {
    root = ctx.root,
    today = ctx.today,
    dry_run = ctx.dry,
    lang = op.lang,
    format = op.as,
    delimiter = op.delimiter,
  })
  if not rep then
    return refuse("invalid_argument", contacts.scrub(contract.redact(ctx.root, tostring(err))))
  end
  local made = {}
  if not ctx.dry then
    for _, c in ipairs(rep.created) do
      made[#made + 1] = c.id
    end
  end
  local created = #rep.created > 0
  return {
    ok = true,
    outcome = created and (ctx.dry and "would_create" or "created") or "unchanged",
    report = json.object({
      created = rep.created,
      duplicates = rep.duplicates,
      refused = rep.refused,
      problems = rep.problems,
      messages = rep.messages,
    }),
    changed_ids = made,
  }
end

-- ── calendar entries that are no meetings ───────────────────────────────────

---The answer of a calendar entry operation that failed.
---@param ctx Tasks.OpsCtx
---@param err any
---@param info table|nil
---@return table
local function time_failure(ctx, err, info)
  local message = contract.redact(ctx.root, tostring(err))
  if info and info.code == "conflict" then
    return refuse("conflict", message, { actual = info.actual, expected = info.expected })
  end
  if info and info.code then
    return refuse(info.code, message)
  end
  return refuse("io", message)
end

---The entry of a change of a day file.
---@param ctx Tasks.OpsCtx
---@param r Tasks.TimeEdit
---@param id string  # What the operation acted on (the entry id, or the day).
---@return table
local function time_entry(ctx, r, id)
  local outcome
  if not r.changed then
    outcome = "unchanged"
  elseif r.created then
    outcome = ctx.dry and "would_create" or "created"
  else
    outcome = ctx.dry and "would_change" or "changed"
  end
  return {
    ok = true,
    id = id,
    outcome = outcome,
    file = rel(ctx, r.path),
    etag_before = r.etag_before,
    etag_after = (not ctx.dry and not r.removed) and r.etag_after or nil,
    changed_ids = (r.changed and not ctx.dry) and { r.id } or {},
  }
end

---Write a calendar entry whose `path` names a learning path, and `op.point` the point of it: the point gets a key when it
---has none, and the entry names it (`paths.link_point`: both files or neither). Without `op.point` just the write.
---@param op table
---@param ctx Tasks.OpsCtx
---@param fields table  # The entry or the patch of the request; it stays as it is.
---@param write fun(fields: table, dry_run: boolean): Tasks.TimeEdit|nil, string|nil, table|nil
---@return table|nil r
---@return string|nil err
---@return table|nil info
---@return table|nil linked  # `linked` of the answer.
local function with_point(op, ctx, fields, write)
  if op.point == nil then
    if op.path_if_match ~= nil then
      return nil, "path_if_match goes with point", { code = "invalid_argument" }
    end
    return write(fields, ctx.dry)
  end
  local ref = point_ref(op.point)
  if not ref or has_control(op.point) then
    return nil, "point: expected a key or #<position>", { code = "invalid_argument" }
  end
  local path = fields.path
  if not require("tasks_nvim.time_entries").is_path_ref(path) or path:find("#", 1, true) then
    return nil,
      "point needs path, the learning path as <area>/<slug> without a key",
      { code = "invalid_argument" }
  end
  local r
  local link, err, info = require("tasks_nvim.paths").link_point(path, ref, {
    root = ctx.root,
    today = ctx.today,
    if_match = op.path_if_match,
    dry_run = ctx.dry,
  }, function(path_ref, dry_run)
    local werr, winfo
    r, werr, winfo = write(vim.tbl_extend("force", fields, { path = path_ref }), dry_run)
    return r ~= nil, werr, winfo
  end)
  if not link then
    return nil, err, info
  end
  return r,
    nil,
    nil,
    json.object({
      id = link.id,
      key = link.key,
      line = link.line,
      changed = link.changed,
      etag_after = not ctx.dry and link.etag_after or nil,
    })
end

---Put what `with_point` did to the path file into the answer.
---@param ctx Tasks.OpsCtx
---@param entry table
---@param linked table|nil
local function add_linked(ctx, entry, linked)
  entry.linked = linked
  if linked and linked.changed and not ctx.dry then
    entry.changed_ids[#entry.changed_ids + 1] = linked.id
  end
end

---`time_add` { area, date | id, entry, calendar?, tz?, if_match?, point?, path_if_match? }: add a calendar entry to a day (`time_write.add`) of
---the work time, or of the study time (`calendar = "study"`, or an id that says so); `id` is the
---day (`<area>/<date>`, as the inverse of `time_remove` names it); `if_match` is the version of the day file (`""`: the
---day has no file yet). The answer names the entry (`<area>/<date>#<n>`); the inverse is `time_remove` on the version
---just written. With `point` see `with_point`; the inverse leaves the key in the path (another entry may name it by then).
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_time_add(op, ctx)
  local area, date, calendar = op.area, op.date, op.calendar
  if op.id ~= nil then
    local id_area, id_date, n, id_calendar = require("tasks_nvim.time_entries").parse_id(op.id)
    if not id_area or n ~= nil then
      return refuse("invalid_argument", "id: expected the day, <area>/<YYYY-MM-DD>")
    end
    if (area ~= nil and area ~= id_area) or (date ~= nil and date ~= id_date) then
      return refuse("invalid_argument", "time_add: id names another area or day than area and date")
    end
    if calendar ~= nil and calendar ~= id_calendar then
      return refuse(
        "invalid_argument",
        "time_add: id is a day of another calendar than calendar says"
      )
    end
    area, date, calendar = id_area, id_date, id_calendar
  end
  if area == nil or date == nil or op.entry == nil then
    return refuse("invalid_argument", "time_add needs area and date (or id) and entry")
  end
  local r, err, info, linked = with_point(op, ctx, op.entry, function(fields, dry_run)
    return require("tasks_nvim.time_write").add(area, date, fields, {
      root = ctx.root,
      today = ctx.today,
      if_match = op.if_match,
      dry_run = dry_run,
      tz = op.tz,
      calendar = calendar,
      -- the day as `id` is how the inverse of `time_remove` names it: that entry is put back as it was
      stamp = op.id == nil,
      restore = op.id ~= nil,
    })
  end)
  if not r then
    return time_failure(ctx, err, info)
  end
  local id = r.id .. "#" .. tostring(r.n)
  local entry = time_entry(ctx, r, id)
  add_linked(ctx, entry, linked)
  entry.created = true
  if r.changed and not ctx.dry and r.etag_after then
    entry.inverse = json.object({ op = "time_remove", id = id, if_match = r.etag_after })
  end
  return entry
end

---The fields of an entry that a change sets: what a request gives, without where it came from.
local TIME_PATCH_KEYS = {
  "all_day",
  "start",
  "end",
  "open",
  "open_start",
  "type",
  "reason",
  "title",
  "tags",
  "note",
  "path",
  "project",
  "case_kind",
  "case_flow",
}

---`time_set` { id, patch, if_match?, point?, path_if_match? }: change a calendar entry (`time_write.set`); an imported
---entry changed this way counts as changed by hand. With `point` see `with_point`. The answer has an `inverse`.
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_time_set(op, ctx)
  if op.id == nil or op.patch == nil then
    return refuse("invalid_argument", "time_set needs id and patch")
  end
  local r, err, info, linked = with_point(op, ctx, op.patch, function(fields, dry_run)
    return require("tasks_nvim.time_write").set(op.id, fields, {
      root = ctx.root,
      today = ctx.today,
      if_match = op.if_match,
      dry_run = dry_run,
    })
  end)
  if not r then
    return time_failure(ctx, err, info)
  end
  local entry = time_entry(ctx, r, op.id)
  add_linked(ctx, entry, linked)
  if r.changed and not ctx.dry and r.etag_after then
    -- the keys the patch named; the time as a whole when it named a part of it, and the reason with the type
    local wanted = {}
    for k in pairs(op.patch) do
      wanted[k] = true
    end
    local time_keys = { "all_day", "start", "end", "open", "open_start" }
    for _, k in ipairs(time_keys) do
      if op.patch[k] ~= nil then
        for _, t in ipairs(time_keys) do
          wanted[t] = true
        end
        break
      end
    end
    if wanted.type then
      wanted.reason = true
    end
    local back = {}
    for _, k in ipairs(TIME_PATCH_KEYS) do
      if wanted[k] then
        local v = r.before[k]
        if v == nil then
          v = vim.NIL
        end
        back[k] = v
      end
    end
    if wanted.type then
      back.unknown_type = r.before.unknown_type
    end
    -- a timed entry has no `all_day` to take back: its start and end make it timed again
    if back.all_day == vim.NIL then
      back.all_day = nil
    end
    if back.all_day == true then
      back.start, back["end"], back.open, back.open_start = nil, nil, nil, nil
    end
    -- an entry that was closed is closed again by its end; one that was open opens again
    if back.open == vim.NIL then
      back.open = nil
    end
    if back.open_start == vim.NIL then
      back.open_start = nil
    end
    entry.inverse = json.object({
      op = "time_set",
      -- the place the entry has now: another beginning can put it before or after its neighbours
      id = r.id .. "#" .. tostring(r.n),
      patch = json.object(back),
      if_match = r.etag_after,
    })
  end
  return entry
end

---`time_remove` { id, if_match? }: remove a calendar entry (`time_write.remove`); a day without entries and prose
---loses its file. The inverse adds the entry again, with where it came from and what the engine does not know of it.
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_time_remove(op, ctx)
  if op.id == nil then
    return refuse("invalid_argument", "time_remove needs id")
  end
  local r, err, info = require("tasks_nvim.time_write").remove(op.id, {
    root = ctx.root,
    today = ctx.today,
    if_match = op.if_match,
    dry_run = ctx.dry,
    previous = op.previous,
  })
  if not r then
    return time_failure(ctx, err, info)
  end
  local entry = time_entry(ctx, r, op.id)
  -- an undo of `time_log` has no undo of its own: adding the entry again would not end the other one
  if r.changed and not ctx.dry and op.previous == nil then
    -- a day whose file went with its last entry has no version to name
    entry.inverse = json.object({
      op = "time_add",
      id = r.id,
      entry = json.object(r.removed_entry),
      if_match = r.etag_after,
    })
  end
  return entry
end

---`time_log` { area, date, text? | at, end?, type?, title?, tags?, calendar?, tz?, if_match? }: begin an entry at a time of the
---day and end the running one there (`time_write.log`). `text` is the short form (`time_entries.parse_log`); a field of
---the operation goes before what the line says. Without a type it is `work`. The inverse removes the new entry and gives
---the ended one its end back. `logged` says what was begun and what ended there, in a dry run too: the preview.
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_time_log(op, ctx)
  if op.area == nil or op.date == nil then
    return refuse("invalid_argument", "time_log needs area and date")
  end
  local read = {}
  if op.text ~= nil then
    local parsed, perr = require("tasks_nvim.time_entries").parse_log(op.text)
    if not parsed then
      return refuse("invalid_argument", "time_log: " .. perr)
    end
    read = parsed
  end
  local at = op.at or read.at
  if at == nil then
    return refuse("invalid_argument", "time_log needs at, or a text that begins with HH:MM")
  end
  local tags = op.tags or read.tags
  local r, err, info = require("tasks_nvim.time_write").log(op.area, op.date, {
    at = at,
    ["end"] = op["end"],
    type = op.type or read.type or "work",
    title = op.title or read.title,
    tags = tags and #tags > 0 and tags or nil,
  }, {
    root = ctx.root,
    today = ctx.today,
    if_match = op.if_match,
    dry_run = ctx.dry,
    tz = op.tz,
    calendar = op.calendar,
  })
  if not r then
    return time_failure(ctx, err, info)
  end
  local id = r.id .. "#" .. tostring(r.n)
  local entry = time_entry(ctx, r, id)
  entry.created = true
  entry.logged = json.object(vim.tbl_extend("force", r.logged, {
    tags = json.array(r.logged.tags),
    ended = r.logged.ended and json.object(r.logged.ended) or nil,
  }))
  if r.changed and not ctx.dry and r.etag_after then
    entry.inverse = json.object({
      op = "time_remove",
      id = id,
      previous = r.ended and json.object({ n = r.ended.n, patch = json.object(r.ended.patch) })
        or nil,
      if_match = r.etag_after,
    })
  end
  return entry
end

---`time_import` { area, doc }: import a `time-blocks/1` document (`time_write.import`). Per day, the entries of the
---document's source are replaced by key, added, or removed when the document has none for their key; an entry changed
---by hand stays and is named in `conflicts`; an entry of another source, or of none, is never touched. A day that
---fails is named in `report.days` and the others go on. A dry run is the preview. No `inverse`.
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_time_import(op, ctx)
  -- A calendar of another program is laid over the views at run time and never written to the vault (decision
  -- tasks-desktop/entscheidung-fremde-kalender-nur-als-ueberlagerung-oder-auch, 2026-12-07): `ics` and the fields
  -- that went with it are known, so the caller hears why, not that a field is unknown.
  if op.ics ~= nil or op.tz ~= nil or op.type ~= nil or op.reason ~= nil or op.source ~= nil then
    return refuse(
      "invalid_argument",
      "time_import takes no iCalendar text: a calendar of another program is shown as an overlay and never written"
        .. " to the vault (tasks_nvim.ics_io.to_blocks reads it)",
      { problem = "ics_overlay_only" }
    )
  end
  if op.area == nil or op.doc == nil then
    return refuse("invalid_argument", "time_import needs area and doc")
  end
  local rep, err, info = require("tasks_nvim.time_write").import(op.area, op.doc, {
    root = ctx.root,
    today = ctx.today,
    dry_run = ctx.dry,
  })
  if not rep then
    return time_failure(ctx, err, info)
  end
  local changed = false
  local days = {}
  for _, d in ipairs(rep.days) do
    changed = changed or d.outcome == "changed" or d.outcome == "would_change"
    days[#days + 1] = json.object({
      id = d.id,
      date = d.date,
      outcome = d.outcome,
      added = d.added,
      replaced = d.replaced,
      removed = d.removed,
      unchanged = d.unchanged,
      kept = d.kept,
      etag_after = d.etag_after,
      error = d.error and contract.redact(ctx.root, d.error) or nil,
      code = d.code,
    })
  end
  return {
    ok = true,
    id = op.area,
    outcome = changed and (ctx.dry and "would_change" or "changed") or "unchanged",
    report = json.object({
      source = rep.source,
      added = rep.added,
      replaced = rep.replaced,
      removed = rep.removed,
      unchanged = rep.unchanged,
      kept = rep.kept,
      failed = rep.failed,
      conflicts = vim.tbl_map(json.object, rep.conflicts),
      days = days,
    }),
    changed_ids = rep.changed_ids,
  }
end

---`time_attach` { id, from, upload, name?, kind?, exact?, if_match? }: attach a file to a calendar entry (`time_assets`).
---The entry gets a stable key (`aid`) the first time, written to the day file on `if_match` under its lock; then the
---file the caller put ready (`from: "upload"`, the file `upload` of the upload folder) is copied into the entry's asset
---folder (`<area>/<TIME|STUDY>/assets/<aid>/<kind>/<name>`; `kind` default `screenshot`). The answer has `aid`, `asset`
---({ name, kind, link }, the link vault-relative, never a path of this machine) and `changed_ids`; the inverse detaches.
---A dry run checks the request and the entry and reads no file. `from` `clipboard`/`latest` is not here yet: a page
---hands the file over as `upload` (the editor's clipboard/screenshot sources are a follow-up).
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_time_attach(op, ctx)
  if op.id == nil then
    return refuse("invalid_argument", "time_attach needs id")
  end
  if op.from ~= "upload" then
    return refuse(
      "invalid_argument",
      "time_attach needs from: 'upload' (a file handed over; clipboard and screenshot sources are not here yet)"
    )
  end
  if not require("tasks_nvim.attach_source").plain_upload_name(op.upload) then
    return refuse("invalid_argument", "time_attach: upload must be a plain file name")
  end
  if not (ctx.attach and ctx.attach.upload_dir) then
    return refuse("invalid_argument", "time_attach: no upload folder was given")
  end
  local name = op.name
  if name == nil or name == "" then
    name = op.upload
  end
  local kind = op.kind or "screenshot"
  local assets = require("tasks_nvim.time_assets")
  if not assets.is_name(name) then
    return refuse(
      "invalid_argument",
      "time_attach: name must be a plain file name with an extension"
    )
  end
  -- give the entry its stable key (writes the day file when it has none), then copy the file into its folder
  local r, err, info = require("tasks_nvim.time_write").ensure_aid(op.id, {
    root = ctx.root,
    today = ctx.today,
    if_match = op.if_match,
    dry_run = ctx.dry,
    aid = op.aid,
  })
  if not r then
    return time_failure(ctx, err, info)
  end
  local entry = {
    ok = true,
    id = op.id,
    aid = r.aid,
    outcome = ctx.dry and "would_change" or "changed",
    etag_after = r.etag_after,
    changed_ids = (not ctx.dry) and { r.id } or {},
  }
  if ctx.dry then
    return entry
  end
  local src = ctx.attach.upload_dir .. "/" .. op.upload
  local placed, perr, code =
    assets.place(ctx.root, r.area, r.calendar, r.aid, kind, src, name, op.exact == true)
  if not placed then
    if code == "exists" then
      return refuse("exists", "time_attach: the entry has an asset of this name already")
    end
    if code == "io" and tostring(perr):find("ENOENT") then
      return refuse("invalid_argument", "time_attach: the upload is not there")
    end
    return refuse(
      code or "invalid_argument",
      "time_attach: " .. contract.redact(ctx.root, tostring(perr))
    )
  end
  entry.asset = json.object(placed)
  entry.inverse = json.object({
    op = "time_detach",
    id = op.id,
    name = placed.name,
    kind = placed.kind,
  })
  return entry
end

---`time_detach` { id, name, kind?, if_match? }: remove an attachment of a calendar entry (`time_assets.remove`). The
---entry is found by `id`, its asset folder by its stable key (`aid`); an entry without a key or asset is `not_found`.
---The day file is not changed (the key stays). No inverse (the file is gone; the vault's history has it).
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_time_detach(op, ctx)
  if op.id == nil or op.name == nil then
    return refuse("invalid_argument", "time_detach needs id and name")
  end
  local kind = op.kind or "screenshot"
  local assets = require("tasks_nvim.time_assets")
  if not assets.is_name(op.name) then
    return refuse(
      "invalid_argument",
      "time_detach: name must be a plain file name with an extension"
    )
  end
  local te = require("tasks_nvim.time_entries")
  local area, date, n, calendar = te.parse_id(op.id)
  if not area or not n then
    return refuse("invalid_argument", "time_detach: id must be <area>/<YYYY-MM-DD>#<n>")
  end
  ---@cast area string
  ---@cast date string
  local day = te.from_file(
    te.day_path(ctx.root, area, date, calendar),
    { area = area, date = date, calendar = calendar }
  )
  local old = day.entries and day.entries[n]
  if not old then
    return refuse("not_found", "time_detach: no such entry")
  end
  if not old.aid then
    return refuse("not_found", "time_detach: the entry has no attachments")
  end
  if ctx.dry then
    local dir = select(1, assets.entry_dir(ctx.root, area, calendar, old.aid, kind))
    local there = dir and require("tasks_nvim.fsio").is_file(dir .. "/" .. op.name)
    if not there then
      return refuse("not_found", "time_detach: no such asset")
    end
    return { ok = true, id = op.id, outcome = "would_change", changed_ids = {} }
  end
  local ok, derr, code =
    require("tasks_nvim.time_assets").remove(ctx.root, area, calendar, old.aid, kind, op.name)
  if not ok then
    return refuse(
      code or "invalid_argument",
      "time_detach: " .. contract.redact(ctx.root, tostring(derr))
    )
  end
  return { ok = true, id = op.id, outcome = "changed", changed_ids = { area .. "/" .. date } }
end

---`task_delete` { id, if_match }: delete the open task `id` (its file, or its folder form whole with the attachments) on
---the version `if_match` (`mutate.delete`). Made to take back a task just made when a later step of the caller failed;
---no inverse (the files are gone; the vault's history has them).
---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_task_delete(op, ctx)
  if op.id == nil or op.if_match == nil then
    return refuse("invalid_argument", "task_delete needs id and if_match")
  end
  local r, err, info = mutate.delete(op.id, {
    root = ctx.root,
    if_match = op.if_match,
    dry_run = ctx.dry,
    drafts = drafts_of(ctx),
    index = false,
  })
  if not r then
    return mutate_failure(ctx, err, info)
  end
  if ctx.dry then
    -- a later operation of the request no longer finds it (a task an earlier `new` of the dry run would make)
    if ctx.drafts then
      ctx.drafts[r.id] = nil
    end
    ctx.created[r.id] = nil
  else
    ctx.touched[r.area] = true
  end
  return {
    ok = true,
    id = r.id,
    outcome = ctx.dry and "would_delete" or "deleted",
    file = rel(ctx, r.path),
    etag_before = r.etag_before,
    changed_ids = ctx.dry and {} or { r.id },
  }
end

---`time_type_set`, `time_type_remove`, `time_category_set`, `time_category_remove`: one type or category of the vault's
---own file (`time_types_write.change`).
---@param kind Tasks.TimeTypeKind
---@param remove boolean
---@return fun(op: table, ctx: Tasks.OpsCtx): table
local function time_types_op(kind, remove)
  local set_op, remove_op = ("time_%s_set"):format(kind), ("time_%s_remove"):format(kind)
  return function(op, ctx)
    local name = remove and remove_op or set_op
    if op.id == nil or (not remove and op.patch == nil) then
      return refuse(
        "invalid_argument",
        ("%s needs id (the name)%s"):format(name, remove and "" or " and patch")
      )
    end
    local r, err, info = require("tasks_nvim.time_types_write").change(
      ctx.root,
      kind,
      op.id,
      not remove and op.patch or nil,
      { if_match = op.if_match, dry_run = ctx.dry }
    )
    if not r then
      if info and info.details then
        return refuse(info.code, contract.redact(ctx.root, tostring(err)), info.details)
      end
      return time_failure(ctx, err, info)
    end
    local outcome = not r.changed and "unchanged"
      or r.created and (ctx.dry and "would_create" or "created")
      or r.removed and (ctx.dry and "would_remove" or "removed")
      or (ctx.dry and "would_change" or "changed")
    local entry = {
      ok = true,
      id = op.id,
      outcome = outcome,
      file = rel(ctx, r.path),
      etag_before = r.etag_before,
      etag_after = not ctx.dry and r.etag_after or nil,
      affected = r.affected and json.object(r.affected) or nil,
      changed_ids = {},
    }
    if r.changed and not ctx.dry then
      entry.inverse = json.object({
        op = r.created and remove_op or set_op,
        id = op.id,
        patch = not r.created and json.object(r.before) or nil,
        if_match = r.etag_after,
      })
    end
    return entry
  end
end

-- ── decisions (`tasks_nvim.decisions`) ───────────────────────────────────────

---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_decision_add(op, ctx)
  if op.area == nil or op.title == nil then
    return refuse("invalid_argument", "decision_add needs area and title")
  end
  local r, err, info = require("tasks_nvim.decisions").add(op.area, {
    title = op.title,
    question = op.question,
    options = op.options,
    effects = op.effects,
    chosen = op.chosen,
    why = op.why,
    task = op.task,
    refs = op.refs,
    weight = op.weight,
    reversible = op.reversible,
    by = op.by,
  }, { root = ctx.root, dry_run = ctx.dry })
  if not r then
    return fail(ctx, err, info)
  end
  return {
    ok = true,
    id = r.id,
    outcome = ctx.dry and "would_create" or "created",
    file = rel(ctx, r.path),
    etag_after = (not ctx.dry) and r.etag or nil,
    changed_ids = {},
  }
end

---@param op table
---@param ctx Tasks.OpsCtx
---@return table entry
local function do_decision_answer(op, ctx)
  local choice = op.choice
  if op.id == nil or choice == nil then
    return refuse("invalid_argument", "decision_answer needs id and choice")
  end
  if op.if_match == nil then
    return refuse(
      "invalid_argument",
      "decision_answer needs if_match (the version of the decision that was read)"
    )
  end
  local known = { ok = "boolean", option = "number", text = "string", other = "string" }
  for key, value in pairs(choice) do
    if type(value) ~= known[key] then
      return refuse("invalid_argument", "choice is { ok }, { option, text? } or { other }")
    end
  end
  local r, err, info = require("tasks_nvim.decisions").answer(op.id, {
    ok = choice.ok,
    option = choice.option,
    text = choice.text,
    other = choice.other,
    follow = op.follow,
  }, { root = ctx.root, dry_run = ctx.dry, if_match = op.if_match })
  if not r then
    return fail(ctx, err, info)
  end
  local entry = {
    ok = true,
    id = r.id,
    outcome = ctx.dry and "would_change" or "changed",
    file = rel(ctx, r.path),
    etag_before = info.etag_before,
    etag_after = (not ctx.dry) and r.etag or nil,
    changed_ids = {},
  }
  entry.follow = r.follow
  local area = info.followed and info.followed:match("^([^/]+)/")
  if area then
    -- the task was written to: its area gets its index, like after every other write of a task
    ctx.touched[area] = true
    entry.changed_ids = { info.followed }
  end
  if info.follow_error then
    entry.notes = { "the follow-up: " .. contract.redact(ctx.root, info.follow_error) }
  end
  return entry
end

---@type table<string, fun(op: table, ctx: Tasks.OpsCtx): table>
local HANDLERS = {
  task_delete = do_task_delete,
  time_add = do_time_add,
  time_log = do_time_log,
  time_set = do_time_set,
  time_remove = do_time_remove,
  time_attach = do_time_attach,
  time_detach = do_time_detach,
  time_import = do_time_import,
  time_type_set = time_types_op("type", false),
  time_type_remove = time_types_op("type", true),
  time_category_set = time_types_op("category", false),
  time_category_remove = time_types_op("category", true),
  milestone_new = do_milestone_new,
  milestone_set = do_milestone_set,
  contact_new = do_contact_new,
  contact_set = do_contact_set,
  contact_delete = do_contact_delete,
  contacts_import = do_contacts_import,
  checklist_new = do_checklist_new,
  checklist_set = do_checklist_set,
  checklist_delete = do_checklist_delete,
  entry_add = do_entry_add,
  entry_set = do_entry_set,
  entry_delete = do_entry_delete,
  entry_move = do_entry_move,
  entry_relist = do_entry_relist,
  entry_promote = do_entry_promote,
  entry_from_item = do_entry_from_item,
  entry_to_item = do_entry_to_item,
  meeting_new = do_meeting_new,
  meeting_set = do_meeting_set,
  meeting_close = do_meeting_close,
  meeting_capture = do_meeting_capture,
  meeting_attend = do_meeting_attend,
  meeting_followups = do_meeting_followups,
  board_save = do_board_save,
  chapters_set = do_chapters_set,
  set = do_set,
  new = do_new,
  reorder = do_reorder,
  done = do_done,
  move_area = do_move_area,
  plan_new = do_plan_new,
  plan_set = do_plan_set,
  path_new = do_path_new,
  path_set = do_path_set,
  path_close = do_path_close,
  node_set = do_node_set,
  path_reward = do_path_reward,
  path_levels = do_path_levels,
  path_questions = do_path_questions,
  question_answer = do_question_answer,
  path_xp = do_path_xp,
  path_from_draft = do_path_from_draft,
  promote = do_promote,
  unpromote = do_unpromote,
  plan_close = do_plan_close,
  project_new = do_project_new,
  project_set = do_project_set,
  project_close = do_project_close,
  tick_step = do_tick_step,
  add_steps = do_add_steps,
  answer = do_answer,
  append_note = do_append_note,
  reopen = do_reopen,
  set_body = do_set_body,
  set_section = do_set_section,
  view_save = do_view_save,
  view_delete = do_view_delete,
  decision_add = do_decision_add,
  decision_answer = do_decision_answer,
  attach = do_attach,
  claim = do_claim,
  release = do_release,
  history_record = do_history_record,
}

-- ── the request ──────────────────────────────────────────────────────────────

---The door: shape check, the loop over the operations, the `tasks.result` document and the entries a document
---cannot hold are `lib.nvim.contract.ops`'s; what an operation DOES is a handler above.
local ops = {}
for _, name in ipairs(M.OPS) do
  local handler = HANDLERS[name]
  -- the acting name of the operation is what `claims.guard` judges the write by
  ops[name] = {
    fields = FIELDS[name],
    run = function(op, ctx)
      -- While git rewrites the tree (a pull with an autostash of another session) a file holds HEAD's text and the
      -- change this write makes is lost or collides when the autostash comes back: wait for git, or write nothing.
      -- One place for every operation; a dry run writes nothing and does not wait. `done` waits again itself (it
      -- also looks after the finish), which costs one look at the git directory.
      if not ctx.dry then
        local what, where =
          gitbusy.wait(ctx.root, ctx.git_wait_ms and { git_wait_ms = ctx.git_wait_ms } or nil)
        if what then
          ---@cast where string
          return fail(ctx, gitbusy.message(what, where), { code = "locked", retryable = true })
        end
      end
      -- a change an earlier operation of this request made is not a change behind the caller's back
      local seen = current_version(ctx, op.id, op.if_match)
      if seen ~= op.if_match then
        op = vim.tbl_extend("force", op, { if_match = seen })
      end
      return settle_after(
        name,
        claims.with_identity({ by = op.by, force = op.force, note = op.note }, handler, op, ctx),
        ctx
      )
    end,
  }
end

door = contract_ops.make({
  doc = contract.doc,
  order = M.OPS,
  ops = ops,
  limits = { batch_ops = contract.LIMITS.batch_ops, client_op_id = M.MAX_CLIENT_OP_ID },
  patterns = contract.ERROR_PATTERNS,
  ---@param params table
  ---@param opts { root?: string, today?: string, attach?: Tasks.AttachSourceOpts }
  ---@return Tasks.OpsCtx|nil ctx
  ---@return Tasks.ContractError|string|nil err
  context = function(params, opts)
    local root, rerr = vault.root(opts)
    if not root then
      return nil, rerr
    end
    local today = opts.today or model.today()
    if not model.is_date(today) then
      return nil, errors.fail("invalid_argument", "today is not a date (YYYY-MM-DD)")
    end
    return {
      root = root,
      today = today,
      dry = params.dry_run == true,
      touched = {},
      written = {},
      claimed = {},
      created = {},
      drafts = {},
      files = {},
      attach = opts.attach,
      git_wait_ms = opts.git_wait_ms,
      defer_stale_refs = opts.defer_stale_refs,
    }
  end,
  ---The index of every area that changed, once.
  ---@param ctx Tasks.OpsCtx
  ---@param results table[]
  finish = function(ctx, results)
    if ctx.dry then
      return
    end
    -- a later move may have written to a task an earlier one moved: its inverse names the version the request left
    for _, entry in ipairs(results) do
      if entry.ok and entry.op == "move_area" and entry.inverse then
        entry.inverse.if_match = current_version(ctx, entry.inverse.id, entry.inverse.if_match)
      end
    end
    local areas = vim.tbl_keys(ctx.touched)
    table.sort(areas)
    local by_area = {}
    for _, area in ipairs(areas) do
      -- a raise is told like any other failure of the write: the hook of the door must not raise (the door would put a
      -- `finish_error` into the document, a field tasks-ops/1 does not have)
      local called, res, ierr = pcall(index.write_area, area, { root = ctx.root })
      if not called then
        res, ierr = nil, res
      end
      by_area[area] = res and { action = res.action }
        or { action = "error", error = contract.redact(ctx.root, tostring(ierr)) }
    end
    for _, entry in ipairs(results) do
      local area = entry.id and entry.id:match("^([^/]+)/")
      if entry.ok and by_area[area] and #entry.changed_ids > 0 then
        entry.index = json.object(by_area[area])
      end
    end
  end,
})

---Run a request and answer it with a `tasks.result` document.
---@param params { client_op_id?: string, dry_run?: boolean, ops?: table[] }  # The request without its `schema`.
---@param opts? { root?: string, today?: string, attach?: Tasks.AttachSourceOpts, defer_stale_refs?: boolean }
---@return table|nil doc
---@return Lib.Contract.Error|Tasks.ContractError|string|nil err
function M.run(params, opts)
  return door.run(params, opts)
end

return M
