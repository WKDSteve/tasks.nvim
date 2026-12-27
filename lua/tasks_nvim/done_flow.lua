---@module 'tasks_nvim.done_flow'
---@brief The one entry for "finish a task": `mutate.done` plus whatever follows from it.
---@description
--- Every front end that finishes a task (the `:Tasks done` command, the dashboard's `D`, the headless CLI) calls
--- `run` and nothing else. The flow is `mutate.done` and then the chain:
---  a. the open steps of the task's own `## Plan` are ticked (written WITH the finish, so its rollback covers them;
---     a step marked `(dropped)` stays open);
---  b. a plan file whose last member task this was is finished (moved to `Backlog/FEATURES/`);
---  c. the marker blocks (`<!-- GENERATED:plan scope=... -->`) of the documents named in `setup({ chain = {
---     marker_docs = {...} } })` are refreshed -- only those files, nothing is scanned;
---  d. the tasks the finish freed, and e. the next task to start (`next_pick`).
---
--- Before the chain, a routine (`repeat: 8w`) starts its next round: a new open task, the same fields and body (steps
--- and acceptance boxes ticked off again), `due` and `remind` set to the next date, and the slug `<base>-<due>`
--- (`sweep` becomes `sweep-2027-01-05`: an open task and a finished one may not share an id, `check` says
--- `duplicate-id`, so each round has an id of its own)
--- (`model.next_round_due`); `opts.last` finishes a routine without one. A ladder (`repeat: 1w,4w,12w`) counts its round in
--- `repeat_step`: each round takes the next interval, and the last one ends the routine as `opts.last` does
--- (`routine_ended`). After the finish the routines that wait for this task, or for the learning point it was promoted
--- from, start (`repeat_after`, `tasks_nvim.routine_after`; reported in `routines_started`). It is written after the finish and reported in
--- `next_round`; if it cannot be written the finish stands and a note says so (a routine must not be lost silently).
---
--- Rules the chain keeps (so they can be relied on now):
---  - the truth changes first: `mutate.done` runs, and only a successful, non-`already` finish starts the chain;
---  - a failure AFTER the finish never undoes it: it goes to `notes` (the task is done, one follow-up step did not
---    work -- an explicit report, not a half rollback);
---  - an already finished task changes nothing and runs no chain.
---
--- Not its job: the finish itself (`mutate.done`), batches (`batch.done_many` calls `run` per task), messages.

local fm = require("lib.nvim.markdown.frontmatter")

local fsio = require("tasks_nvim.fsio")
local index = require("tasks_nvim.index")
local milestones = require("tasks_nvim.milestones")
local model = require("tasks_nvim.model")
local mutate = require("tasks_nvim.mutate")
local next_pick = require("tasks_nvim.next_pick")
local plan_scope = require("tasks_nvim.plan_scope")
local plans = require("tasks_nvim.plans")
local projects = require("tasks_nvim.projects")
local scan = require("tasks_nvim.scan")
local vault = require("tasks_nvim.vault")

local M = {}

---@class Tasks.DoneFlowOpts : Tasks.DoneOpts
---@field chain? boolean       # Run the follow-up steps (default true).
---@field pick_next? boolean   # Name the freed tasks and pick the next one (default true; a batch picks once at its end).
---@field refresh_docs? boolean  # Refresh the generated blocks of the configured documents (default true; a batch does it once).
---@field defer_stale_refs? boolean  # The editor: blocks recorded with `--stale=refs` stay as they are (no `git log`).
---@field last? boolean        # Finish a routine (`repeat`) for good: no next round.
---@field keep_plan? boolean   # Do not finish the plan or project this task was the last open member of (the task was merged into another, not carried out): `flow.plans_kept` names the plan.
---@field defer_plan_close? boolean  # Leave step b to the caller (`close_plans`): a batch checks each plan once, not per task.
---@field defer_routines? boolean  # Leave the routines that wait for this (`repeat_after`) to the caller: `routine_refs` names what to settle; a batch scans once.

---What a finish did. `done` is what `mutate.done` returned (`done.already` for a task that was finished before).
---@class Tasks.DoneFlow
---@field done table                 # The result of `mutate.done`.
---@field point? { container: string, key: string, state: string, changed: boolean }  # The learning point the task was promoted from, set to the finish's state.
---@field steps_ticked integer       # Plan steps of the task ticked off.
---@field plan_summaries table<string, Tasks.PlanSummary>  # What each closed plan amounted to.
---@field freed string[]             # Ids of tasks whose last open blocker this was (set with `next`).
---@field plans_closed string[]      # Ids of plan files closed because their last member is done.
---@field plans_kept string[]        # Plans this finish would have closed but `keep_plan` left open.
---@field projects_closed string[]   # Ids of project files closed because their last plan and own task is done (a parked plan does not hold a project open).
---@field project_summaries table<string, Tasks.ProjectSummary>  # What each closed project amounted to.
---@field milestones_reached string[]   # Milestones this finish reached (`milestones.settle`).
---@field milestones_reopened string[]  # Reached milestones set back to `doing` (a member open again).
---@field docs_refreshed string[]    # Generated plan blocks that were refreshed.
---@field next_round? { id: string, due: string, path: string }  # The next round of a routine that was started.
---@field routine_ended? boolean    # The task was the last round of a ladder (`repeat: 1w,4w,12w`): no next round.
---@field routines_started { id: string, due: string, after: string }[]  # Routines that waited for this (`repeat_after`).
---@field routine_refs string[]     # What a routine may wait for after this finish: the task and the path of its point.
---@field meetings_ticked? string[]  # Meetings whose follow-up line of this task was ticked.
---@field notes string[]             # Follow-up steps that did not work; the finish itself stands.
---@field next? Tasks.NextPick       # What to start next (`next_pick`); absent when not asked for or not computable.

---The documents whose marker blocks a finish refreshes: `setup({ chain = { marker_docs } })` plus `$TASKS_MARKER_DOCS`
---(comma separated; the headless CLI has no `setup`, so this is how it learns them, as `$TASKS_EXTRA_AREAS` is).
---Each file once, however it is spelled.
---
---The documents of the environment belong to the vault of the environment: while `$TASKS_VAULT` names a
---vault and the work is in ANOTHER one (`--vault`, a throwaway vault of a test, a second vault switched to),
---`$TASKS_MARKER_DOCS` is left out. A finish in a test vault would otherwise rewrite the plan blocks of the
---real documents from the test vault's tasks. Without `$TASKS_VAULT` there is nothing to compare with and
---the variable applies; the documents of `setup()` apply in any vault.
---@param opts? { root?: string }
---@return string[]
function M.marker_docs(opts)
  local out, seen = {}, {}
  ---@param doc any
  local function add(doc)
    if type(doc) ~= "string" or fsio.trim(doc) == "" then
      return
    end
    local key = fsio.doc_path(fsio.trim(doc))
    if not seen[key] then
      seen[key] = true
      out[#out + 1] = key
    end
  end
  for _, doc in ipairs(require("tasks_nvim.config").get().chain.marker_docs) do
    add(doc)
  end
  local env = vim.env.TASKS_MARKER_DOCS
  local env_vault = vim.env.TASKS_VAULT
  if env and env ~= "" and env_vault and env_vault ~= "" then
    local root = vault.root(opts)
    if root and not fsio.same_path(fsio.norm(env_vault), root) then
      env = nil
    end
  end
  if env and env ~= "" then
    for doc in env:gmatch("[^,]+") do
      add(doc)
    end
  end
  return out
end

---Refresh the marker blocks of the documents named in `setup({ chain = { marker_docs = ... } })` (and in
---`$TASKS_MARKER_DOCS`, which is how the headless CLI is told). Only those files
---are read or written; a block that cannot be refreshed is a note, never an error.
---`opts.closed` (plan id -> summary) names plans that were finished a moment ago: their block (the one that names the
---plan by `plan=<id>`, by id, or by a slug no open plan shares) is rewritten as the "plan is done" line, its last
---state.
---@param opts? { root?: string, closed?: table<string, table>, defer_stale_refs?: boolean }
---@return string[] refreshed  # The documents that changed.
---@return string[] notes
function M.refresh_marker_docs(opts)
  opts = opts or {}
  local refreshed, notes = {}, {}
  local docs = M.marker_docs(opts)
  if #docs == 0 then
    return refreshed, notes
  end
  local root = vault.root(opts)
  if not root then
    return refreshed, notes
  end
  local closed
  for plan_id, summary in pairs(opts.closed or {}) do
    closed = closed or {}
    closed[plan_id] = require("tasks_nvim.plan_view").plan_closed_text(plan_id, summary)
  end
  for _, doc in ipairs(docs) do
    local path = fsio.doc_path(doc)
    local res, err =
      plan_scope.refresh_document(path, root, closed, { defer_stale_refs = opts.defer_stale_refs })
    if not res then
      notes[#notes + 1] = tostring(err)
    else
      if res.changed then
        refreshed[#refreshed + 1] = path
      end
      for _, skipped in ipairs(res.skipped) do
        notes[#notes + 1] = ("%s: %s"):format(path, skipped.reason)
      end
    end
  end
  return refreshed, notes
end

---The learning paths a finished plan leaves open (`tasks_nvim.path_plan`: they do not hold it); nil without any.
---@param plan_id string
---@param root? string
---@return string[]|nil ids
function M.open_paths(plan_id, root)
  local files = require("tasks_nvim.paths").all({ root = root, shared = true }) or {}
  local ids = vim.tbl_map(function(f)
    return f.id
  end, require("tasks_nvim.path_plan").of_plan(plan_id, files))
  return #ids > 0 and ids or nil
end

---The learning paths the plans of `summaries` leave open, all together; nil without any.
---@param summaries table<string, Tasks.PlanSummary>
---@return string[]|nil ids
function M.paths_left(summaries)
  local ids = {}
  for _, s in pairs(summaries) do
    vim.list_extend(ids, s.paths_open or {})
  end
  table.sort(ids)
  return #ids > 0 and ids or nil
end

---@class Tasks.ClosedPlans
---@field closed string[]                        # Ids of the plan files that were finished.
---@field projects table<string, string>         # Closed plan id -> the project it belonged to (to judge the project next).
---@field refused table<string, string[]>        # Plan id -> the open tasks that hold it open.
---@field summaries table<string, Tasks.PlanSummary>
---@field notes string[]                         # Plans that could not be closed, or whose state could not be judged.
---@field open? Tasks.Task[]                     # The open tasks of the one scan, when it listed every folder.

---Step b: finish every plan of `plan_ids` that has no open member task left. One scan for all of them, and none when
---no such plan file exists (a task may name a plan that was never written). A member is any task with `plan: <id>`
---whose status is not `done`, valid or not: a typo in `status:` must not make the plan look finished. A scan that
---could not list every folder cannot say that no member is open: the plans stay and a note says so.
---@param plan_ids string[]
---`opts.dry_run` names what would be closed and writes nothing.
---@param opts? { root?: string, date?: string, today?: string, checkpoint_dir?: string, dry_run?: boolean }
---@return Tasks.ClosedPlans
function M.close_plans(plan_ids, opts)
  opts = opts or {}
  ---@type Tasks.ClosedPlans
  local out = { closed = {}, projects = {}, refused = {}, summaries = {}, notes = {} }
  local files, seen = {}, {}
  for _, plan_id in ipairs(plan_ids) do
    if not seen[plan_id] then
      seen[plan_id] = true
      local file = plans.find(plan_id, { root = opts.root })
      if file then
        files[#files + 1] = file
      end
    end
  end
  if #files == 0 then
    return out
  end
  local all, errors = scan.all({ root = opts.root })
  if not all then
    out.notes[1] = ("the plans could not be checked: %s"):format(tostring(errors))
    return out
  end
  -- the open tasks after the finish, for a caller that looks at them again (a batch: the waiting routines)
  out.open = (type(errors) ~= "table" or #errors == 0) and all or nil
  if type(errors) == "table" and #errors > 0 then
    for _, file in ipairs(files) do
      out.notes[#out.notes + 1] = ("the plan %s was not closed: the scan was incomplete (%s)"):format(
        file.id,
        tostring(errors[1])
      )
    end
    return out
  end
  -- A member that could not be read has no `plan:` here, so it cannot be attributed: every plan stays.
  for _, t in ipairs(all) do
    if t.error_codes and vim.tbl_contains(t.error_codes, "unreadable") then
      for _, file in ipairs(files) do
        out.notes[#out.notes + 1] = ("the plan %s was not closed: %s could not be read"):format(
          file.id,
          tostring(t.path)
        )
      end
      return out
    end
  end
  for _, file in ipairs(files) do
    local open, holding = 0, {}
    for _, t in ipairs(plans.members(file.id, all)) do
      if t.status ~= "done" then
        open = open + 1
        holding[#holding + 1] = t.id
      end
    end
    if open > 0 then
      table.sort(holding)
      out.refused[file.id] = holding
    end
    if open == 0 then
      local summary = plans.summary(file, { root = opts.root, date = opts.date or opts.today })
      summary.paths_open = M.open_paths(file.id, opts.root)
      local closed, cerr
      if opts.dry_run then
        closed = { id = file.id }
      else
        closed, cerr = plans.close(file.id, {
          root = opts.root,
          date = opts.date,
          today = opts.today,
          checkpoint_dir = opts.checkpoint_dir,
        })
      end
      if not closed then
        out.notes[#out.notes + 1] = ("the plan %s could not be closed: %s"):format(
          file.id,
          tostring(cerr)
        )
      else
        out.closed[#out.closed + 1] = file.id
        out.projects[file.id] = file.project
        summary.title = file.title
        out.summaries[file.id] = summary
        if not opts.dry_run then
          -- its milestone, for the timeline; the caller's `milestones.settle` reaches it. The plan is finished either
          -- way: a failure here is a note.
          local ran, made, merr = pcall(milestones.for_plan, file, {
            root = opts.root,
            today = opts.today,
          })
          if not ran or merr then
            out.notes[#out.notes + 1] = ("the milestone of the plan %s was not made: %s"):format(
              file.id,
              tostring(merr or made)
            )
          end
        end
      end
    end
  end
  return out
end

---@class Tasks.CloseByHand
---@field kind "plan"|"project"
---@field id string
---@field already? string                     # The file of the finished item: it was finished before (no error).
---@field err? string                         # No such open plan or project, or a step that failed.
---@field holding? string[]                   # What holds it open (open tasks; for a project open plans and paths too): refused.
---@field plans_closed string[]               # The plan finished (a plan close), empty otherwise.
---@field plan_summaries table<string, Tasks.PlanSummary>
---@field projects Tasks.ClosedProjects       # The projects finished with it (a plan close: the one the plan was the last of).
---@field notes string[]                      # Steps that said something on the way.
---@field milestones_reached string[]         # Milestones reached by it (`milestones.settle`).
---@field dry_run? boolean                    # Nothing was written: `plans_closed` / `projects` say what would be.

---Finish a plan or a project by hand (the CLI's `plan-close` / `project-close`, `:Tasks plan-close` / `project-close`):
---refused while something holds it open, "already" for one that is finished; a plan close finishes its project with it
---when the plan was what held the project open. `opts.dry_run` writes nothing and says what would happen.
---@param kind "plan"|"project"
---@param id string
---@param opts? { root?: string, today?: string, dry_run?: boolean, defer_stale_refs?: boolean }
---@return Tasks.CloseByHand
function M.close_by_hand(kind, id, opts)
  opts = opts or {}
  ---@type Tasks.CloseByHand
  local out = {
    kind = kind,
    id = id,
    plans_closed = {},
    plan_summaries = {},
    projects = { closed = {}, summaries = {}, refused = {}, notes = {} },
    notes = {},
    milestones_reached = {},
    dry_run = opts.dry_run or nil,
  }
  local finder = kind == "project" and projects.find or plans.find
  local file, ferr = finder(id, { root = opts.root })
  if not file then
    -- finished already: closing again is not an error
    local held = scan.find_done(id, { root = opts.root })
    if held then
      out.already = held.path
    else
      out.err = tostring(ferr)
    end
    return out
  end
  local run = { root = opts.root, today = opts.today, date = opts.today, dry_run = opts.dry_run }
  if kind == "project" then
    local res = M.close_projects({ id }, run)
    -- its notes once, in `notes`: `projects.notes` is for the projects a plan close took with it
    out.projects =
      { closed = res.closed, summaries = res.summaries, refused = res.refused, notes = {} }
    vim.list_extend(out.notes, res.notes)
    if #res.closed == 0 then
      out.holding = res.refused[id]
      out.err = out.holding == nil and (id .. " was not closed") or nil
    elseif not opts.dry_run then
      M.settle_milestones(out, opts)
    end
    return out
  end
  local res = M.close_plans({ id }, run)
  vim.list_extend(out.notes, res.notes)
  if #res.closed == 0 then
    out.holding = res.refused[id]
    out.err = out.holding == nil and (id .. " was not closed") or nil
    return out
  end
  out.plans_closed = res.closed
  out.plan_summaries = res.summaries
  local project_ids = {}
  for _, plan_id in ipairs(res.closed) do
    project_ids[#project_ids + 1] = res.projects[plan_id]
  end
  if opts.dry_run then
    -- a dry run of the plan closes nothing, so no project can be judged by it: what it would take is not said
    return out
  end
  out.projects = M.close_projects(project_ids, run)
  local _, refresh_notes = M.refresh_marker_docs({
    root = opts.root,
    closed = res.summaries,
    defer_stale_refs = opts.defer_stale_refs,
  })
  if opts.defer_stale_refs then
    -- the editor says which block it left (the CLI's output of a close stays as it was)
    vim.list_extend(out.notes, refresh_notes)
  end
  M.settle_milestones(out, opts)
  return out
end

---The milestones after a close by hand: reached ones into `out.milestones_reached`, a failure into `out.notes`.
---@param out { milestones_reached: string[], notes: string[] }
---@param opts { root?: string, today?: string }
function M.settle_milestones(out, opts)
  local ran, res =
    pcall(require("tasks_nvim.milestones").settle, { root = opts.root, today = opts.today })
  if ran then
    out.milestones_reached = res.reached
    vim.list_extend(out.notes, res.notes)
  else
    out.notes[#out.notes + 1] = "reaching milestones: " .. tostring(res)
  end
end

---@class Tasks.ProjectSummary
---@field title? string
---@field plans integer            # Plans of the project, finished ones included.
---@field tasks integer            # Finished tasks of the project (in its plans and its own).
---@field parked_left string[]     # Open plans that were parked: they did not hold the project open and stay as they are.

---@class Tasks.ClosedProjects
---@field closed string[]                        # Ids of the project files that were finished.
---@field summaries table<string, Tasks.ProjectSummary>
---@field refused table<string, string[]>        # Project id -> the open tasks and plans that hold it open.
---@field waiting table<string, string[]>        # Project id -> what it builds on and waits for (`requires_gate: hard`; also in `refused`).
---@field notes string[]                         # Projects that could not be closed, or whose state could not be judged.

---The step after `close_plans`: finish every project of `project_ids` that has no open task of its own, no open plan
---and no open learning path left, and that waits for nothing it builds on under `requires_gate: hard` (`requires`:
---`waiting`; the soft gate finishes it with a note). A parked plan or path does not hold a project open (a parked plan is named in the
---summary); a plan, path or task of any other status does. A project that nothing finished is never asked about: an
---empty project does not close by itself. The scan guards are those of `close_plans`: an incomplete scan closes nothing.
---`opts.dry_run` names what would be closed and writes nothing.
---@param project_ids string[]
---@param opts? { root?: string, date?: string, today?: string, checkpoint_dir?: string, dry_run?: boolean }
---@return Tasks.ClosedProjects
function M.close_projects(project_ids, opts)
  opts = opts or {}
  ---@type Tasks.ClosedProjects
  local out = { closed = {}, summaries = {}, refused = {}, waiting = {}, notes = {} }
  local files, seen = {}, {}
  for _, project_id in ipairs(project_ids) do
    if project_id and not seen[project_id] then
      seen[project_id] = true
      local file = projects.find(project_id, { root = opts.root })
      if file then
        files[#files + 1] = file
      end
    end
  end
  if #files == 0 then
    return out
  end
  local all, errors = scan.all({ root = opts.root })
  if not all then
    out.notes[1] = ("the projects could not be checked: %s"):format(tostring(errors))
    return out
  end
  if type(errors) == "table" and #errors > 0 then
    for _, file in ipairs(files) do
      out.notes[#out.notes + 1] = ("the project %s was not closed: the scan was incomplete (%s)"):format(
        file.id,
        tostring(errors[1])
      )
    end
    return out
  end
  for _, t in ipairs(all) do
    if t.error_codes and vim.tbl_contains(t.error_codes, "unreadable") then
      for _, file in ipairs(files) do
        out.notes[#out.notes + 1] = ("the project %s was not closed: %s could not be read"):format(
          file.id,
          tostring(t.path)
        )
      end
      return out
    end
  end
  local open_plans = plans.all({ root = opts.root }) or {}
  local open_paths = require("tasks_nvim.paths").all({ root = opts.root }) or {}
  local open_tasks = {}
  for _, t in ipairs(all) do
    if model.is_open_status(t.status) then
      open_tasks[#open_tasks + 1] = t
    end
  end
  local finished, req_index
  for _, file in ipairs(files) do
    local holding, parked = {}, {}
    -- a project it includes is open work of an overview project
    for _, id in ipairs(file.includes or {}) do
      local part = id ~= file.id and projects.find(id, { root = opts.root }) or nil
      if part and part.status ~= "parked" and part.status ~= "done" then
        holding[#holding + 1] = id
      end
    end
    for _, t in ipairs(projects.members(file.id, all)) do
      if t.status ~= "done" then
        holding[#holding + 1] = t.id
      end
    end
    for _, f in ipairs(projects.plans_of(file.id, open_plans)) do
      if f.status == "parked" then
        parked[#parked + 1] = f.id
      elseif f.status ~= "done" then
        holding[#holding + 1] = f.id
      end
    end
    -- an open learning path of the project is open work of it, as a plan is
    for _, f in ipairs(projects.paths_of(file.id, open_paths)) do
      if f.status ~= "parked" and f.status ~= "done" then
        holding[#holding + 1] = f.id
      end
    end
    table.sort(holding)
    table.sort(parked)
    -- what the project builds on (`tasks_nvim.requires`): a hard gate holds it open, a soft one says so
    local wait_note
    if #holding == 0 and file.requires and #file.requires > 0 then
      local req = require("tasks_nvim.requires")
      req_index = req_index or req.index({ root = opts.root, paths = open_paths })
      local st = req.state(file, req_index)
      if st and st.held then
        holding = vim.list_slice(st.waiting_on, 1)
        out.waiting[file.id] = holding
      elseif st and #st.open_soft > 0 then
        wait_note = ("the project %s is finished before %s it builds on"):format(
          file.id,
          table.concat(st.open_soft, ", ")
        )
      end
    end
    if #holding > 0 then
      out.refused[file.id] = holding
    else
      finished = finished or projects.finished_items({ root = opts.root })
      local rollup =
        projects.rollup(file, { plans = open_plans, open = open_tasks, finished = finished })
      local closed, cerr
      if opts.dry_run then
        closed = { id = file.id }
      else
        closed, cerr = projects.close(file.id, {
          root = opts.root,
          date = opts.date,
          today = opts.today,
          checkpoint_dir = opts.checkpoint_dir,
        })
      end
      if not closed then
        out.notes[#out.notes + 1] = ("the project %s could not be closed: %s"):format(
          file.id,
          tostring(cerr)
        )
      else
        out.closed[#out.closed + 1] = file.id
        if wait_note then
          out.notes[#out.notes + 1] = wait_note
        end
        out.summaries[file.id] = {
          title = file.title,
          plans = rollup.plans_total,
          tasks = rollup.tasks_done,
          parked_left = parked,
        }
        if #parked > 0 then
          out.notes[#out.notes + 1] = ("the project %s is finished; its parked plan(s) stay: %s"):format(
            file.id,
            table.concat(parked, ", ")
          )
        end
      end
    end
  end
  return out
end

---Reset the ticked boxes (`- [x]`) of a task text to open ones, in the body only (below the frontmatter).
---@param text string
---@return string
local function reopen_boxes(text)
  local lines = vim.split(text, "\n", { plain = true })
  local fences = 0
  for i, line in ipairs(lines) do
    if fences >= 2 then
      lines[i] = line:gsub("^(%s*[-*+]%s+)%[[xX]%]", "%1[ ]")
    elseif line:match("^%-%-%-%s*$") then
      fences = fences + 1
    end
  end
  return table.concat(lines, "\n")
end

---The routine a task is, read before it is finished: the open task and the text of its file. `nil` when it is none.
---@param id string
---@param opts table
---@return { task: Tasks.Task, text: string }|nil
local function read_routine(id, opts)
  local root = vault.root(opts)
  if not root then
    return nil
  end
  local task = mutate.find_open(id, root)
  if not task or not model.is_repeat_steps(task.repeat_every) then
    return nil
  end
  local text = fsio.read(task.path)
  if not text then
    return nil
  end
  return { task = task, text = text }
end

---The stem all rounds of one routine share: the slug without the due date a later round carries (`-YYYY-MM-DD`), cut
---so that a due date still fits below `mutate.MAX_SLUG`. Each round is the file `<stem>-<due>`.
---@param slug string
---@return string stem
function M.round_base(slug)
  local base = slug:gsub("%-%d%d%d%d%-%d%d%-%d%d$", "")
  return (base:sub(1, mutate.MAX_SLUG - #"-YYYY-MM-DD"):gsub("%-+$", ""))
end

---The most earlier rounds `M.rounds` hands back.
M.ROUNDS_MAX = 100

---The finished rounds of a routine, newest first: the task files below `<area>/Backlog/` that are routines (`repeat`)
---and share the routine's stem (`M.round_base`). The day a round was finished is the date in its name. Nil for a task
---that is no routine; at most `ROUNDS_MAX` rounds (`truncated` says that more were finished).
---@param task Tasks.Task
---@param opts? { root?: string }
---@return { task: Tasks.Task, done: string|nil }[]|nil rounds
---@return boolean truncated
function M.rounds(task, opts)
  if not model.is_repeat_steps(task.repeat_every) then
    return nil, false
  end
  local stem = M.round_base(task.slug)
  local out = {}
  for _, t in ipairs(scan.backlog(task.area, opts) or {}) do
    if t.repeat_every ~= nil and t.id ~= task.id and M.round_base(t.slug) == stem then
      out[#out + 1] = {
        task = t,
        done = model.done_date(t.path) or model.done_date(vim.fs.dirname(t.path)),
      }
    end
  end
  -- newest first; a round with no date in its name last; the id breaks a tie, so the order is the same on every run
  table.sort(out, function(a, b)
    if (a.done or "") ~= (b.done or "") then
      return (a.done or "") > (b.done or "")
    end
    return a.task.id > b.task.id
  end)
  local truncated = #out > M.ROUNDS_MAX
  if truncated then
    out = vim.list_slice(out, 1, M.ROUNDS_MAX)
  end
  return out, truncated
end

---Start the next round of a routine whose finish just succeeded.
---@param routine { task: Tasks.Task, text: string }
---@param opts table
---@return { id: string, due: string, path: string }|nil round
---@return string|nil err
local function start_next_round(routine, opts)
  local task = routine.task
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  local today = opts.today or model.today()
  local done_date = opts.date or today
  local due, step = model.next_round_due(task, done_date, today)
  if not due then
    return nil, "the next due date cannot be worked out from repeat " .. tostring(task.repeat_every)
  end
  -- what belongs to the finished round goes; what describes the routine stays (title, tags, fields, body)
  local text, uerr = fm.update_text(routine.text, {
    { "status", "open" },
    { "waits_for", mutate.REMOVE },
    { "commits", mutate.REMOVE },
    { "ci", mutate.REMOVE },
    { "done_in", mutate.REMOVE },
    { "outcome", mutate.REMOVE },
    { "outcome_reason", mutate.REMOVE },
    { "worked_on", mutate.REMOVE },
    { "finished_on", mutate.REMOVE },
    { "blocked_by", mutate.REMOVE },
    -- the round of a ladder; a routine of one interval has none. What it started after belongs to its first round.
    { "repeat_step", step and tostring(step) or mutate.REMOVE },
    { "repeat_after", mutate.REMOVE },
    -- the round is not ready before its due day: `next` and `list --ready` honour `start`
    { "start", due },
    { "remind", due },
    { "due", due },
    { "created", today },
    { "updated", today },
  })
  if not text then
    return nil, tostring(uerr)
  end
  text = reopen_boxes(text)
  local slug = M.round_base(task.slug) .. "-" .. due
  local path = vault.tasks_dir(root, task.area) .. "/" .. slug .. ".md"
  local ok, werr = fsio.create_exclusive(path, text)
  if not ok then
    return nil, ("cannot write %s: %s"):format(path, tostring(werr))
  end
  if opts.index ~= false then
    local res, ierr = index.write_area(task.area, { root = root })
    if not res then
      return nil,
        "the next round is written, the index could not be regenerated: " .. tostring(ierr)
    end
  end
  return { id = task.area .. "/" .. slug, due = due, path = path }, nil
end

---@class Tasks.DoneFlowPreview : Tasks.DonePreview
---@field closes_plan? string   # The plan file this finish closes: the task is its last open member.
---@field paths_open? string[]  # The learning paths of that plan: they stay open (`tasks_nvim.path_plan`).
---@field closes_project? string # The project file this finish closes after that: no other plan (a parked one does not count) and no task of its own is open.
---@field freed string[]        # Open tasks that wait on nothing but this one.
---@field next_round? { due: string }  # The due date of the next round, when the task is a routine.
---@field ends_routine? boolean  # The task is the last round of a ladder: finishing it ends the routine.
---@field starts_routines? { id: string, after: string }[]  # Routines that wait for this task or its learning point (`repeat_after`) without a round yet: finishing it may start them.

---What finishing `id` would do, chain included, with nothing written: `mutate.done_preview` plus the plan it would
---close and the tasks it would free. The `confirm` token in the answer is what `run` is confirmed with.
---@param id string
---@param opts? Tasks.DoneFlowOpts
---@return Tasks.DoneFlowPreview|nil preview
---@return string|nil err
---@return table|nil info
function M.preview(id, opts)
  opts = opts or {}
  local pv, err, info = mutate.done_preview(id, opts)
  if not pv then
    return nil, err, info
  end
  ---@cast pv Tasks.DoneFlowPreview
  pv.freed = {}
  if pv.already then
    return pv, nil
  end
  if not opts.last then
    local routine = read_routine(id, opts)
    if routine and model.is_last_round(routine.task) then
      pv.ends_routine = true
    elseif routine then
      local today = opts.today or model.today()
      local due = model.next_round_due(routine.task, opts.date or today, today)
      pv.next_round = due and { due = due } or nil
    end
  end
  -- the chain: judged on one pass over the vault, as `plan` and `next` judge it
  local all, scan_errors = scan.all({ root = opts.root })
  local shared = all
    and plan_scope.shared(
      opts.root,
      { all = all, errors = type(scan_errors) == "table" and scan_errors or {} }
    )
  if all and shared then
    local built = require("tasks_nvim.plan").build(shared.open, shared.index)
    for _, t in ipairs(shared.open) do
      local node = built.nodes[t.id]
      if node and #node.open_blockers == 1 and node.open_blockers[1] == id then
        pv.freed[#pv.freed + 1] = t.id
      end
    end
    table.sort(pv.freed)
    if pv.plan_id then
      local file = plans.find(pv.plan_id, { root = opts.root })
      if file then
        local others = 0
        for _, m in ipairs(plans.members(file.id, all)) do
          if m.id ~= id and m.status ~= "done" then
            others = others + 1
          end
        end
        if others == 0 then
          pv.closes_plan = file.id
          pv.paths_open = M.open_paths(file.id, opts.root)
        end
      end
    end
    -- the project after it: the one of the plan this finish closes, or the one the task belongs to itself
    local project_id = pv.project_id
    if pv.closes_plan then
      local closing = plans.find(pv.closes_plan, { root = opts.root })
      project_id = closing and closing.project or project_id
    end
    if project_id then
      for _, project in ipairs(shared.projects) do
        if project.id == project_id then
          local holding = false
          for _, t in ipairs(shared.open) do
            if t.id ~= id and t.project == project_id then
              holding = true
            end
          end
          for _, f in ipairs(shared.files) do
            if
              f.project == project_id
              and f.id ~= pv.closes_plan
              and f.status ~= "parked"
              and f.status ~= "done"
            then
              holding = true
            end
          end
          if not holding then
            pv.closes_project = project_id
          end
        end
      end
    end
  end
  -- the routines that wait for this task, or for the learning point it was promoted from (`repeat_after`): `done`
  -- starts them (`routines_started`), and that is not taken back by an inverse, so a reader asks before it finishes
  local root = vault.root(opts)
  local task = root and mutate.find_open(pv.id or id, root) or nil
  pv.starts_routines = root
      and require("tasks_nvim.routine_after").waiting({
        root = root,
        ids = { pv.id or id },
        points = task and type(task.point) == "string" and { task.point } or nil,
        -- the open tasks of the pass above (every open task of the vault, the filter `scan.open_tasks` applies), so
        -- the vault is not read a second time; without that pass `waiting` scans itself
        open = shared and shared.open or nil,
      })
    or {}
  return pv, nil
end

---Finish `id`.
---@param id string
---@param opts? Tasks.DoneFlowOpts
---@return Tasks.DoneFlow|nil flow
---@return string|nil err   # The finish failed (nothing changed, or the rollback says what it could not undo).
---@return table|nil info   # `{ code = "conflict", ... }` when `opts.if_match` is not the version of the file.
function M.run(id, opts)
  opts = opts or {}
  local routine = not opts.last and not opts.drafts and read_routine(id, opts) or nil
  -- the last round of a ladder ends the routine, as `--last` does
  local routine_ended = routine ~= nil and model.is_last_round(routine.task)
  if routine_ended then
    routine = nil
  end
  -- a claim of somebody else that this finish goes past (force and a note): written into the finished task afterwards
  local passed
  do
    local claims = require("tasks_nvim.claims")
    local root = vault.root(opts)
    passed = root and claims.overridden(root, id, opts) or nil
  end
  -- learning points the task still has open: finished anyway (R3), with a warning
  local open_points = 0
  do
    local root = vault.root(opts)
    local open_task = root and not opts.drafts and mutate.find_open(id, root) or nil
    local text = open_task and require("tasks_nvim.fsio").read(open_task.path) or nil
    if type(text) == "string" then
      open_points = require("tasks_nvim.promote").open_points(text)
    end
  end
  -- Step a is part of the finish itself: the ticked text is what `mutate.done` writes as the finished copy.
  local done, err, info =
    mutate.done(id, vim.tbl_extend("force", opts, { tick_steps = opts.chain ~= false }))
  if not done then
    return nil, err, info
  end
  ---@type Tasks.DoneFlow
  local flow = {
    done = done,
    steps_ticked = 0,
    freed = {},
    plans_closed = {},
    plans_kept = {},
    plan_summaries = {},
    projects_closed = {},
    project_summaries = {},
    milestones_reached = {},
    milestones_reopened = {},
    docs_refreshed = {},
    routines_started = {},
    routine_refs = {},
    notes = {},
  }
  flow.steps_ticked = done.steps_ticked or 0
  if done.already then
    return flow, nil
  end
  -- git rewrote the tree while the task was finished (another session's pull with an autostash): the open file is
  -- back and may hold what the finished copy lacks. Said, not mended: only a person knows which text is meant.
  if done.came_back then
    flow.notes[#flow.notes + 1] = (
      "the open task %s came back after the finish%s: it may hold changes the finished copy %s lacks; "
      .. "merge them by hand and remove it (tasks check shows duplicate-id)"
    ):format(
      done.came_back,
      done.git_seen and (" (git: " .. done.git_seen .. ")") or "",
      tostring(done.to)
    )
  elseif done.git_busy then
    flow.notes[#flow.notes + 1] = ("git was still busy when the finish ended (%s): look whether the open task %s comes back"):format(
      done.git_busy,
      tostring(done.from)
    )
  end
  for _, e in ipairs(done.relinked and done.relinked.errors or {}) do
    flow.notes[#flow.notes + 1] = "a link to the task was not moved along: " .. e
  end
  if open_points > 0 then
    flow.notes[#flow.notes + 1] = ("finished with %d open learning point(s) in its ## Lernpunkte"):format(
      open_points
    )
  end
  -- the learning point the task was promoted from takes the state of the finish (its outcome); before the chain
  -- stops, so that a batch and `chain = false` keep the tree true as well
  do
    local text = type(done.to) == "string" and require("tasks_nvim.fsio").read(done.to) or nil
    local parsed = type(text) == "string" and fm.parse(text) or nil
    local meta = parsed and parsed.has_block and parsed.meta or nil
    if meta and type(meta.point) == "string" then
      local ran, res, perr = pcall(require("tasks_nvim.promote").sync_point, {
        id = id,
        point = meta.point,
        status = "done",
        outcome = type(meta.outcome) == "string" and meta.outcome or nil,
        outcome_reason = type(meta.outcome_reason) == "string" and meta.outcome_reason or nil,
      }, opts)
      if not ran or (not res and perr) then
        flow.notes[#flow.notes + 1] = ("the learning point %s was not updated: %s"):format(
          meta.point,
          tostring(ran and perr or res)
        )
      elseif res then
        flow.point = res
        if res.held then
          flow.notes[#flow.notes + 1] = ("the learning point %s stays open: %s"):format(
            meta.point,
            res.held
          )
        end
      end
    end
  end
  if passed and done.to then
    require("tasks_nvim.claims").record_override_in_file(done.to, passed, opts)
  end
  flow.routine_ended = routine_ended or nil
  -- the routines that waited for this task, or for the point it was promoted from (`repeat_after`)
  flow.routine_refs = { done.id, flow.point and flow.point.container or nil }
  if not opts.defer_routines then
    local ran, started, rnotes = pcall(require("tasks_nvim.routine_after").settle, {
      root = opts.root,
      today = opts.today,
      index = opts.index,
      ids = flow.routine_refs,
    })
    if ran then
      flow.routines_started = started
      vim.list_extend(flow.notes, rnotes)
    else
      flow.notes[#flow.notes + 1] = "the routines waiting for "
        .. id
        .. " were not started: "
        .. tostring(started)
    end
  end
  -- the routine first: the plan below must see the open next round, or it would close a plan that goes on
  if routine then
    local ran, round, rerr = pcall(start_next_round, routine, opts)
    if ran and round then
      flow.next_round = round
    else
      flow.notes[#flow.notes + 1] = ("the next round of %s was not started: %s"):format(
        id,
        tostring(ran and rerr or round)
      )
    end
  end
  if opts.chain == false then
    return flow, nil
  end
  -- Each follow-up step runs in its own pcall so that one cannot cost the others; a failure is a note.
  ---@param what string
  ---@param fn fun()
  local function step(what, fn)
    local ran, perr = pcall(fn)
    if not ran then
      flow.notes[#flow.notes + 1] = ("%s: %s"):format(what, tostring(perr))
    end
  end

  -- b. the plan this task belonged to: finished when no member is left open
  local project_ids = { done.project_id }
  if opts.keep_plan then
    -- what would have been finished is only named, nothing is written
    if done.plan_id then
      step("checking the plan " .. done.plan_id, function()
        local res =
          M.close_plans({ done.plan_id }, vim.tbl_extend("force", opts, { dry_run = true }))
        vim.list_extend(flow.plans_kept, res.closed)
      end)
    elseif done.project_id then
      -- a task directly in a project: the project is what would have been finished
      step("checking the project " .. done.project_id, function()
        local res =
          M.close_projects({ done.project_id }, vim.tbl_extend("force", opts, { dry_run = true }))
        vim.list_extend(flow.plans_kept, res.closed)
      end)
    end
  elseif done.plan_id and not opts.defer_plan_close then
    step("closing the plan " .. done.plan_id, function()
      local res = M.close_plans({ done.plan_id }, opts)
      vim.list_extend(flow.plans_closed, res.closed)
      vim.list_extend(flow.notes, res.notes)
      for plan_id, summary in pairs(res.summaries) do
        flow.plan_summaries[plan_id] = summary
      end
      for _, plan_id in ipairs(res.closed) do
        project_ids[#project_ids + 1] = res.projects[plan_id]
      end
    end)
  end

  -- b2. the project: of the plan that was just finished, or the one the task belongs to itself. Finished when no
  -- plan (other than a parked one) and no task of its own is left open. A batch does this once at its end.
  if #project_ids > 0 and not opts.defer_plan_close and not opts.keep_plan then
    step("closing the project", function()
      local res = M.close_projects(project_ids, opts)
      vim.list_extend(flow.projects_closed, res.closed)
      vim.list_extend(flow.notes, res.notes)
      for project_id, summary in pairs(res.summaries) do
        flow.project_summaries[project_id] = summary
      end
    end)
  end

  -- b2b. the milestones: reached when this was the last member (a batch does this once at its end)
  if not opts.defer_plan_close then
    step("reaching milestones", function()
      local res = require("tasks_nvim.milestones").settle({ root = opts.root, today = opts.today })
      flow.milestones_reached = res.reached
      flow.milestones_reopened = res.reopened
      vim.list_extend(flow.notes, res.notes)
    end)
  end

  -- b3. the follow-up line of the meeting the task was made in (`refs: [<meeting>]`, `-> <id>`): ticked
  step("ticking the follow-up in its meeting", function()
    local root = vault.root(opts)
    -- the finished file carries the task's refs
    local text = type(done.to) == "string" and require("tasks_nvim.fsio").read(done.to) or nil
    local parsed = root and type(text) == "string" and fm.parse(text) or nil
    local refs = parsed and parsed.has_block and parsed.meta.refs or nil
    if type(refs) == "string" then
      refs = { refs }
    end
    if root and type(refs) == "table" and #refs > 0 then
      local ticked, notes = require("tasks_nvim.meeting_write").tick_done(
        root,
        done.id,
        refs,
        opts.today or require("tasks_nvim.model").today()
      )
      flow.meetings_ticked = ticked
      vim.list_extend(flow.notes, notes)
    end
  end)

  -- c. the generated blocks of the documents the user named, and only those (a batch does this once at its end)
  if opts.refresh_docs ~= false then
    step("refreshing generated plan blocks", function()
      local refreshed, notes = M.refresh_marker_docs({
        root = opts.root,
        closed = flow.plan_summaries,
        defer_stale_refs = opts.defer_stale_refs,
      })
      vim.list_extend(flow.docs_refreshed, refreshed)
      vim.list_extend(flow.notes, notes)
    end)
  end

  -- d. the freed tasks and e. the next task
  if opts.pick_next ~= false then
    local ran, pick, perr = pcall(next_pick.pick_from_vault, {
      root = opts.root,
      done = { id = done.id, area = done.area },
    })
    if ran and pick then
      flow.next = pick
      flow.freed = pick.freed
    else
      flow.notes[#flow.notes + 1] = "the next task could not be worked out: "
        .. tostring(ran and perr or pick)
    end
  end
  return flow, nil
end

return M
