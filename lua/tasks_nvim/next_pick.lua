---@module 'tasks_nvim.next_pick'
---@brief What to start next: the best READY task, with the reason, the runners-up and an explicit answer when there is none.
---@description
--- The selection behind the popup after `done`, `:Tasks next`, the CLI `next` line and the dashboard: one pure
--- function over the open tasks, so all of them give the same answer. "Ready" is NOT defined here: the candidates
--- are what `tasks_nvim.plan` calls ready (an open / doing / decision task with no open blocker) -- a second reading
--- would count differently from the dashboard.
---
--- Order (fixed, documented; the first difference decides):
---  1. freed by the task that was just finished
---  2. the same area, then the whole vault   (a `plan:` scope slots in between once plan files exist)
---  3. status: `doing`, then `open`, then `decision`
---  4. effective priority (`plan`: a task that blocks a better one rates as that one)
---  5. the earlier `due` date (a task without one after those with one): a tie-breaker, never above the rank
---  6. return on effort (`model.roi`, highest first; a task without a figure after those with one)
---  7. effort ascending, then the id
---
--- Who it is for: without `opts.actor` the answer is for the human, so tasks written `cdx` are not offered as "your
--- next task" but listed apart (`cdx`, "an AI session could take these"). `opts.actor = "cdx"` (or `me`, `pair`,
--- `none`) asks for that queue instead.
---
--- Empty answers do not cheer: `empty.kind` is `all_done` only when nothing is open at all; `nothing_startable` says
--- what is still waiting (so the popup can say "nothing startable, 4 wait for you, 6 are blocked" and never "all
--- done" when only waiting work is left); `only_cdx` when everything startable is for an AI session.
---
--- Not its job: showing it (`ui.cmd`), finishing a task (`done_flow`).

local model = require("tasks_nvim.model")
local plan = require("tasks_nvim.plan")
local vault = require("tasks_nvim.vault")

local M = {}

---@class Tasks.NextOpts
---@field today? string                       # `YYYY-MM-DD`: a ready task whose `start` is after it is left out, counted in `later`.
---@field foreign? table<string, boolean>     # Ids somebody else has claimed: not offered, counted in `claimed`.
---@field own? table<string, boolean>         # Ids the caller has claimed: they rank as `doing` (the claim is the sign, not the file).
---@field tasks Tasks.Task[]                    # Every open task of the vault.
---@field plans? Tasks.PlanFile[]               # The open plan files (their stage order and gates count).
---@field projects? Tasks.PlanFile[]            # The open project files (the stage order of their plans counts, softly).
---@field is_done? (fun(id: string): boolean)|table<string, boolean>  # Finished ids (default: none known).
---@field done? { id: string, area: string }    # The task that was just finished.
---@field area? string                          # Area that ranks first (default: the finished task's).
---@field area_set? table<string, boolean>      # The areas `area` stands for when it is an area group.
---@field actor? string                         # `cdx`, `me`, `pair` or `none`: that queue instead of the human's.
---@field not_category? string[]                # Ready tasks of one of these categories are left out (`model.categories`).
---@field not_tag? string[]                     # Ready tasks carrying one of these tags are left out (`--no-tag`).
---@field model? string                         # A model family or `none`: offer only the tasks recommended for it or without a recommendation (`none`: only without).
---@field machine? Tasks.NextMachine            # Offer what suits this machine, and say of every other open task why not.
---@field n? integer                            # Runners-up to return (default 2).
---@field cdx? integer                          # Tasks for an AI session to list apart (default 3).
---@field unlisted? integer                     # Tasks of a status nobody knows (see `NextEmpty.unlisted`).
---@field unreadable? integer                   # Folders that could not be read (the answer may be incomplete).

---@class Tasks.NextMachine
---@field rights Tasks.MachineRights
---@field forbids fun(task: Tasks.Task): string|nil  # Why this machine may never have the task.
---@field misfit fun(task: Tasks.Task): string|nil   # Why a task that could start does not suit it.
---@field private_text? fun(...: string|nil): boolean  # For a list to send: whether a text names a private area (`next_list`).

---@class Tasks.NextPick
---@field machine? Tasks.NextMachine            # The machine that was asked for (`pick_from_vault` only).
---@field omitted? { id: string, reason: string }[]  # With `machine`: every open task not offered, by the order of the reasons, then the id.
---@field no_system? integer                    # With `machine`: how many of the offered tasks name no system they need.
---@field file_notes? string[]                  # With `machine`: what looks wrong in the file about the machines.
---@field task? Tasks.Task
---@field reason? "freed"|"area"|"vault"
---@field alternatives Tasks.Task[]
---@field cdx Tasks.Task[]                      # Ready tasks written `cdx`, apart from the human's list.
---@field freed string[]                        # Tasks the finished one was the last open blocker of.
---@field freed_blocked string[]                # ... of those, the ones still written `status: blocked`.
---@field ready { area: integer, vault: integer }   # Ready tasks (for the human's list) in the area / the vault.
---@field open { area: integer, vault: integer }
---@field empty? Tasks.NextEmpty
---@field incomplete? string[]                  # Folders that could not be read: the answer may be incomplete.
---@field left_out? integer                     # Ready tasks left out by `not_category`.
---@field left_out_tag? integer                 # Ready tasks left out by `not_tag`.
---@field left_out_model? integer               # Ready tasks left out because they recommend another model (`model`).
---@field later? integer                      # Ready tasks left out because their `start` day has not come.
---@field claimed? integer                    # Ready tasks left out because somebody else has claimed them (`foreign` of the options).
---@field held? table<string, Tasks.Claim>     # The valid claims of the vault (`pick_from_vault` only): the lines of `next` name them.
---@field reminders? { open: Tasks.Task[], done: integer }  # Reminders that are due: the open tasks (oldest date first) and how many finished tasks carry one (`pick_from_vault` with `reminders = true` only).

---@class Tasks.NextEmpty
---@field kind "all_done"|"nothing_startable"|"only_cdx"
---@field area_empty boolean                    # The finished task's area has no open task left.
---@field waiting integer                       # Open tasks that wait on another open task.
---@field for_me integer                        # Open tasks that are yours (actor me) and not startable.
---@field blocked_status integer                # `status: blocked` with nothing blocking (set them to open).
---@field parked integer
---@field waits_for? table<string, integer>     # Of the parked ones: how many wait for each `waits_for` key.
---@field unlisted integer                      # Tasks whose `status` is none of the known ones: neither open nor done.
---@field unreadable integer                    # Folders that could not be read: "everything is done" cannot be said.

---@type table<string, integer>
local STATUS_RANK = { doing = 1, open = 2, decision = 3 }

---Who a ready task is offered to: the human's list, an AI session's, or the one asked for.
---@param task Tasks.Task
---@param want? string
---@return boolean
local function wanted(task, want)
  local who = model.actor(task) or "none"
  if want then
    return who == want
  end
  return who ~= "cdx"
end

---Why a machine is not offered a task: the first reason that holds (`machine_rights.REASONS`), nil when it may start.
---What is claimed is being worked on, also by the caller; what is `doing` without a claim is somebody's as well.
---@param node Tasks.PlanNode
---@param opts Tasks.NextOpts
---@return string|nil reason
function M.why_not(node, opts)
  local task, machine = node.task, opts.machine --[[@as Tasks.NextMachine]]
  local forbidden = machine.forbids(task)
  if forbidden then
    return forbidden
  end
  if not wanted(task, opts.actor or "cdx") then
    return "actor"
  end
  if task.status == "parked" then
    return "parked"
  end
  if #node.open_blockers > 0 or node.in_cycle or task.status == "blocked" then
    return "blocked"
  end
  if task.status == "decision" then
    return "decision"
  end
  if (opts.foreign and opts.foreign[task.id]) or (opts.own and opts.own[task.id]) then
    return "claimed"
  end
  if task.status == "doing" then
    return "doing"
  end
  if model.not_started(task, opts.today or model.today()) then
    return "later"
  end
  return machine.misfit(task)
end

---@param opts Tasks.NextOpts
---@return Tasks.NextPick
function M.pick(opts)
  local index = plan.index(opts.tasks, opts.is_done, opts.plans, opts.projects)
  local built = plan.build(opts.tasks, index)
  local done = opts.done
  local home = opts.area or (done and done.area) or nil
  -- an area group weighs all its member areas as home
  local home_set = opts.area and opts.area_set or (home and { [home] = true }) or nil

  ---@type Tasks.NextPick
  -- the categories asked to be left out (`not_category`), as a set
  local excluded = {}
  for _, c in ipairs(opts.not_category or {}) do
    excluded[c] = true
  end
  -- the tags asked to be left out (`not_tag`), as a set
  local excluded_tags = {}
  for _, tag in ipairs(opts.not_tag or {}) do
    excluded_tags[tag] = true
  end
  ---@param task Tasks.Task
  ---@return boolean
  local function tag_left_out(task)
    for _, tag in ipairs(task.tags or {}) do
      if excluded_tags[tag] then
        return true
      end
    end
    return false
  end
  ---@param task Tasks.Task
  ---@return boolean
  local function left_out(task)
    for _, c in ipairs(model.categories(task)) do
      if excluded[c] then
        return true
      end
    end
    return false
  end

  -- a recommendation for another model; a task without one suits every model. With `none` every recommendation is
  -- "another" (this differs from the `model` filter of `list`, which is exact)
  ---@param task Tasks.Task
  ---@return boolean
  local function other_model(task)
    return opts.model ~= nil and task.model ~= nil and task.model ~= opts.model
  end

  local result = {
    alternatives = {},
    cdx = {},
    freed = {},
    freed_blocked = {},
    ready = { area = 0, vault = 0 },
    open = { area = 0, vault = 0 },
  }

  -- Freed: every task that names the finished one and has nothing open left behind it.
  local freed = {}
  if done then
    for _, id in ipairs(built.ids) do
      local node = built.nodes[id]
      if #node.open_blockers == 0 and not node.in_cycle then
        for _, b in ipairs(node.task.blocked_by or {}) do
          if b == done.id then
            freed[id] = true
            result.freed[#result.freed + 1] = id
            if node.task.status == "blocked" then
              result.freed_blocked[#result.freed_blocked + 1] = id
            end
            break
          end
        end
      end
    end
    table.sort(result.freed)
    table.sort(result.freed_blocked)
  end

  for _, t in ipairs(opts.tasks) do
    result.open.vault = result.open.vault + 1
    if home_set and home_set[t.area] then
      result.open.area = result.open.area + 1
    end
  end

  ---@param t Tasks.Task
  ---@return integer
  local function scope_rank(t)
    if freed[t.id] then
      return 1
    end
    if home_set and home_set[t.area] then
      return 2
    end
    return 3
  end

  ---@type Tasks.Task[]
  local candidates = {}
  if opts.machine then
    -- for a machine every open task is offered or gets one reason
    result.omitted = {}
    for _, id in ipairs(built.ids) do
      local task = built.nodes[id].task
      local reason = M.why_not(built.nodes[id], opts)
      if not reason and (left_out(task) or tag_left_out(task) or other_model(task)) then
        reason = "excluded"
      end
      if reason then
        result.omitted[#result.omitted + 1] = { id = id, reason = reason }
      else
        candidates[#candidates + 1] = task
        result.ready.vault = result.ready.vault + 1
        if home_set and home_set[task.area] then
          result.ready.area = result.ready.area + 1
        end
      end
    end
    local rank = {}
    for i, reason in ipairs(require("tasks_nvim.machine_rights").REASONS) do
      rank[reason] = i
    end
    table.sort(result.omitted, function(a, b)
      if a.reason ~= b.reason then
        return rank[a.reason] < rank[b.reason]
      end
      return a.id < b.id
    end)
  end
  for _, id in ipairs(opts.machine and {} or built.ready) do
    local node = built.nodes[id]
    if model.not_started(node.task, opts.today or model.today()) then
      -- free of blockers, but "the earliest day to begin" is still ahead: not offered, counted
      result.later = (result.later or 0) + 1
    elseif opts.foreign and opts.foreign[id] then
      -- somebody is working on it: it stays a blocker for others, it is no candidate for this caller
      result.claimed = (result.claimed or 0) + 1
    elseif left_out(node.task) then
      -- of a category the caller does not want now (`not_category`): not offered, not in the AI queue, counted
      result.left_out = (result.left_out or 0) + 1
    elseif tag_left_out(node.task) then
      -- carries a tag the caller does not want now (`not_tag`, e.g. needs-live-test): not offered, counted
      result.left_out_tag = (result.left_out_tag or 0) + 1
    elseif other_model(node.task) then
      result.left_out_model = (result.left_out_model or 0) + 1
    elseif wanted(node.task, opts.actor) then
      candidates[#candidates + 1] = node.task
      result.ready.vault = result.ready.vault + 1
      if home_set and home_set[node.task.area] then
        result.ready.area = result.ready.area + 1
      end
    elseif not opts.actor and model.actor(node.task) == "cdx" then
      result.cdx[#result.cdx + 1] = node.task
    end
  end

  ---@param a Tasks.Task
  ---@param b Tasks.Task
  ---@return boolean
  local function better(a, b)
    local ra, rb = scope_rank(a), scope_rank(b)
    if ra ~= rb then
      return ra < rb
    end
    local own = opts.own or {}
    local function rank(t)
      local status = t.status or ""
      if own[t.id] and status ~= "decision" then
        status = "doing"
      end
      return STATUS_RANK[status] or 9
    end
    local sa, sb = rank(a), rank(b)
    if sa ~= sb then
      return sa < sb
    end
    local pa = built.nodes[a.id].eff_prio or a.prio or 99
    local pb = built.nodes[b.id].eff_prio or b.prio or 99
    if pa ~= pb then
      return pa < pb
    end
    local da = model.is_date(a.due) and a.due or nil
    local db = model.is_date(b.due) and b.due or nil
    if da ~= db then
      if da and db then
        return da < db
      end
      return da ~= nil
    end
    local roa, rob = model.roi(a), model.roi(b)
    if roa ~= rob then
      if roa and rob then
        return roa > rob
      end
      return roa ~= nil
    end
    local ea, eb =
      model.effort_days(a.effort) or math.huge, model.effort_days(b.effort) or math.huge
    if ea ~= eb then
      return ea < eb
    end
    return a.id < b.id
  end
  table.sort(candidates, better)
  table.sort(result.cdx, better)
  local keep_cdx = opts.cdx or 3
  for i = #result.cdx, keep_cdx + 1, -1 do
    result.cdx[i] = nil
  end

  local top = candidates[1]
  if top then
    result.task = top
    result.reason = freed[top.id] and "freed"
      or (home_set and home_set[top.area]) and "area"
      or "vault"
    for i = 2, math.min(#candidates, 1 + (opts.n or 2)) do
      result.alternatives[#result.alternatives + 1] = candidates[i]
    end
    if opts.machine then
      local needs = require("tasks_nvim.machine_rights").needs
      result.no_system = #needs(top) == 0 and 1 or 0
      for _, t in ipairs(result.alternatives) do
        result.no_system = result.no_system + (#needs(t) == 0 and 1 or 0)
      end
    end
    return result
  end

  -- Nothing to offer: say which kind of nothing it is.
  ---@type Tasks.NextEmpty
  local empty = {
    kind = "nothing_startable",
    area_empty = done ~= nil and result.open.area == 0,
    waiting = 0,
    for_me = 0,
    blocked_status = 0,
    parked = 0,
    unlisted = opts.unlisted or 0,
    unreadable = opts.unreadable or 0,
  }
  local parked = {}
  for _, id in ipairs(built.ids) do
    local node = built.nodes[id]
    local state = node.state
    if state == "waiting" or state == "stuck" then
      empty.waiting = empty.waiting + 1
    elseif state == "freed" then
      empty.blocked_status = empty.blocked_status + 1
    elseif state == "parked" then
      empty.parked = empty.parked + 1
      parked[#parked + 1] = node.task
    end
    if model.actor(node.task) == "me" and state ~= "ready" and state ~= "decision" then
      empty.for_me = empty.for_me + 1
    end
  end
  empty.waits_for = require("tasks_nvim.waits").counts(parked)
  if #opts.tasks == 0 and empty.unlisted == 0 and empty.unreadable == 0 then
    empty.kind = "all_done"
  elseif not opts.actor and #result.cdx > 0 then
    empty.kind = "only_cdx"
  end
  result.empty = empty
  return result
end

---The reminders that are due on `today`: the open tasks, the oldest date first, and the number of finished ones.
---@param open Tasks.Task[]
---@param finished Tasks.Task[]|nil  # The finished tasks that carry a reminder.
---@param today? string  # `YYYY-MM-DD` (default: today).
---@return { open: Tasks.Task[], done: integer }
function M.due_reminders(open, finished, today)
  today = today or model.today()
  local function is_due(t)
    return model.is_date(t.remind) and t.remind <= today
  end
  local out = { open = {}, done = 0 }
  for _, t in ipairs(open) do
    if is_due(t) then
      out.open[#out.open + 1] = t
    end
  end
  table.sort(out.open, function(a, b)
    if a.remind ~= b.remind then
      return a.remind < b.remind
    end
    return a.id < b.id
  end)
  for _, t in ipairs(finished or {}) do
    if is_due(t) then
      out.done = out.done + 1
    end
  end
  return out
end

---What `pick` needs to know about the machine a caller names.
---@param opts { root?: string, machine?: string, sending?: boolean }
---@return Tasks.NextMachine|nil
---@return Tasks.MachineError|nil err
---@return string[]|nil notes
function M.for_machine(opts)
  local machine_rights = require("tasks_nvim.machine_rights")
  local file, err = machine_rights.load()
  if not file then
    return nil, err
  end
  local rights
  rights, err = machine_rights.find(file, opts.machine)
  if not rights then
    return nil, err
  end
  local root = vault.root(opts)
  local areas = root and vault.area_names(root) or {}
  local private_text = opts.sending and require("tasks_nvim.next_list").private_text(file, areas)
    or nil
  return {
    rights = rights,
    private_text = private_text,
    forbids = function(task)
      if private_text then
        if not file.is_public(task.area) then
          return "private_area"
        end
        if
          private_text(task.slug, task.title, require("tasks_nvim.next_list").plain(task.title))
        then
          return "private_text"
        end
      end
      return machine_rights.forbids(rights, file, task)
    end,
    misfit = function(task)
      return machine_rights.misfit(rights, task)
    end,
  },
    nil,
    machine_rights.idle_patterns(file, rights, areas)
end

---The same over the vault on disk: every open task, the finished ids looked up in the Backlogs when needed.
---`machine` (an id, a host name or `here`) asks for what suits that machine (`machine_rights`): the ready tasks of the
---queue `actor` (default `cdx`) and the reason for every other one. `sending` is for a list that leaves this machine:
---nothing private in it, whatever the machine may have (`next_list`).
---@param opts { root?: string, by?: string, done?: { id: string, area: string }, area?: string, actor?: string, not_category?: string[], not_tag?: string[], model?: string, machine?: string, sending?: boolean, n?: integer, cdx?: integer, today?: string, reminders?: boolean }
---@return Tasks.NextPick|nil result
---@return Tasks.MachineError|string|nil err  # A table for a machine nobody knows and a file that is refused.
function M.pick_from_vault(opts)
  local scan = require("tasks_nvim.scan")
  local for_machine, notes
  if opts.machine ~= nil then
    local err
    for_machine, err, notes = M.for_machine(opts)
    if not for_machine then
      return nil, err
    end
  end
  local all, errors = scan.all({ root = opts.root })
  if not all then
    return nil, tostring(errors)
  end
  -- A task whose `status:` is a word nobody knows is not open, and not done either: "everything is done" would be a
  -- lie while it sits there (`check` names it). A file with no status at all is no task; a `done` one is finished.
  local open, unlisted = {}, 0
  for _, t in ipairs(all) do
    if model.is_open_status(t.status) then
      open[#open + 1] = t
    elseif type(t.status) == "string" and t.status ~= "done" then
      unlisted = unlisted + 1
    end
  end
  -- the tasks somebody else has claimed (a valid claim of another name) are not offered; the caller's own rank as
  -- `doing` (the claim is the sign: `claim` writes no task file)
  local foreign, own, held
  local root = vault.root(opts)
  if root then
    local claims = require("tasks_nvim.claims")
    local by, now = opts.by or claims.default_name(), claims.now()
    held = claims.valid(root, now)
    for id, claim in pairs(held) do
      if claims.state(claim, by, now) == "foreign" then
        foreign = foreign or {}
        foreign[id] = true
      else
        own = own or {}
        own[id] = true
      end
    end
  end
  local result = M.pick({
    today = opts.today,
    foreign = foreign,
    own = own,
    tasks = open,
    is_done = scan.finished_lookup({ root = opts.root }),
    plans = require("tasks_nvim.plans").all({ root = opts.root }) or {},
    projects = require("tasks_nvim.projects").all({ root = opts.root }) or {},
    unlisted = unlisted,
    unreadable = type(errors) == "table" and #errors or 0,
    done = opts.done,
    area = opts.area,
    area_set = opts.area and scan.area_set(vault.root(opts) or "", opts.area) or nil,
    actor = opts.actor,
    not_category = opts.not_category,
    not_tag = opts.not_tag,
    model = opts.model,
    machine = for_machine,
    n = opts.n,
    cdx = opts.cdx,
  })
  result.machine = for_machine
  result.file_notes = notes
  result.held = held
  -- A folder that could not be read means the answer may be incomplete, in particular an "all done".
  if type(errors) == "table" and #errors > 0 then
    result.incomplete = errors
  end
  -- Only the text front end of `next` lists them, and the finished ones cost a sweep of every Backlog: asked for.
  if opts.reminders then
    result.reminders =
      M.due_reminders(open, scan.backlog_reminders({ root = opts.root }), opts.today)
  end
  return result, nil
end

return M
