---@module 'tasks_nvim.cli_contract'
---@brief The command-line side of the machine contract: `call`, `areas`, `show`, `plans`, `list --done` and the JSON
---forms of `list` and `next`.
---@description
--- A thin layer over `tasks_nvim.api`: the documents and their errors are the contract's, this module only maps
--- command-line words to a request and the answer to an exit code. `cli.lua` registers it (`register`); the helpers it
--- needs from `cli.lua` (area argument, filter parsing) come in as `helpers`, so the two files need not require each
--- other.
---
---  - `call <method> [--params=<json>|-] [--pretty]`: any method of the dispatcher (`-`: the JSON comes on stdin; for `ops`
---    it is the whole request, for the others the `params`), the document on stdout. Exit 0 for an
---    answer, 2 for `invalid_argument`, 1 for any other error; an error is a `tasks.error` document, also on stdout.
---  - `--capabilities`: the `tasks.hello` document (`call hello`)
---  - `list --format=json [--limit=N] [--offset=N]`: the `tasks.list` document of the same filters as the text form; the
---    order is the plan's, `--sort` has no meaning there and is refused
---  - `next --format=json`, `areas --format=json|tsv`, `waits --format=json`, `show <id> [--format=json|text]`, `plans [area]`
---  - `list --done`: the finished tasks of the Backlogs (tab-separated, like the open ones)
---  - `history [<area>]`: the series of the overview figures (`tasks.history`) as lines or as the document;
---    `history record` writes down the figures of today, `history backfill` fills past days from git
---  - `activity [<area>]`: made, finished, balance, effort and lead time per day or week (`tasks.activity`)
---
--- Reads, except `call ops` (the write door; exit 1 when an operation failed). Not its job: the documents (`contract`),
--- the request check (`api`).

local json = require("lib.nvim.json.canonical")
local api = require("tasks_nvim.api")
local contract = require("tasks_nvim.contract")
local backfill = require("tasks_nvim.history_backfill")
local fsio = require("tasks_nvim.fsio")
local history = require("tasks_nvim.history")
local model = require("tasks_nvim.model")
local plans = require("tasks_nvim.plans")
local projects = require("tasks_nvim.projects")
local scan = require("tasks_nvim.scan")
local vault = require("tasks_nvim.vault")

local M = {}

---@class Tasks.CliContractHelpers
---@field area_arg fun(ctx: Tasks.CliCtx, name: string): string|nil, boolean
---@field filter_from fun(opt: table): Tasks.Filter|nil, string|nil
---@field to_int fun(text: string, flag: string): integer|nil, string|nil
---@field cellv fun(s: any): string

---The exit code of an answer: 0, or 2 for a bad request and 1 for everything else.
---@param code string|nil
---@return integer
local function exit_code(code)
  if code == nil then
    return 0
  end
  return code == "invalid_argument" and 2 or 1
end

---Print a document (or the error document) and return the exit code.
---@param ctx Tasks.CliCtx
---@param doc table|nil
---@param err Tasks.ContractError|string|nil
---@param opts? { pretty?: boolean }
---@return integer
local function emit(ctx, doc, err, opts)
  local indent = opts and opts.pretty and 2 or nil
  if doc then
    local text, eerr = contract.encode(doc, { indent = indent })
    if text then
      ctx.out(text .. "\n")
      return 0
    end
    err = eerr
  end
  local e = type(err) == "table" and err
    or { code = "internal", message = tostring(err), retryable = false }
  local root = vault.root({ root = ctx.eo.root })
  local text = contract.encode(contract.error_doc(e, root), { indent = indent })
  ctx.out((text or "{}") .. "\n")
  return exit_code(e.code)
end

---`--format=json` for an answer that failed before a document existed: the error document, not a text line.
---@param ctx Tasks.CliCtx
---@param code string
---@param message string
---@return integer
local function usage_error(ctx, code, message)
  return emit(ctx, nil, { code = code, message = message, retryable = false })
end

-- ── call ─────────────────────────────────────────────────────────────────────

---@param ctx Tasks.CliCtx
---@return integer
local function run_call(ctx)
  local args = ctx.args
  local method = args.pos[1]
  if not method or #args.pos > 1 then
    ctx.warn(
      "error: usage: call <method> [--params=<json>|-] [--pretty]   (methods: "
        .. table.concat(api.methods(), ", ")
        .. ")"
    )
    return 2
  end
  local request = nil
  local params = args.opt.params
  if params == "-" then
    -- the JSON on stdin: no limit of the command line, the shell never sees it. One byte more than the limit is read,
    -- so a request that is too big is told so instead of being cut off and misread.
    params = io.stdin:read(api.MAX_REQUEST_BYTES + 1) or ""
  end
  if params ~= nil then
    local def = api.METHODS[method]
    -- `ops` carries its fields at the top of the request; the read methods carry theirs under `params`
    request = (def and def.flat) and tostring(params) or ('{"params":' .. tostring(params) .. "}")
  end
  local text, code = api.call(method, request, {
    root = ctx.eo.root,
    today = ctx.eo.today,
    indent = args.opt.pretty and 2 or nil,
  })
  ctx.out(text .. "\n")
  -- a request of `ops` that was answered but not carried out in full (`ok: false`) is a failure for the shell too
  if code == nil and method == "ops" then
    local decoded = select(2, pcall(vim.json.decode, text))
    if type(decoded) == "table" and decoded.ok == false then
      return 1
    end
  end
  return exit_code(code)
end

---`--capabilities` without a command: the handshake.
---@param ctx Tasks.CliCtx
---@return integer
function M.capabilities(ctx)
  local text, code =
    api.call("hello", nil, { root = ctx.eo.root, indent = ctx.args.opt.pretty and 2 or nil })
  ctx.out(text .. "\n")
  return exit_code(code)
end

-- ── areas, show, plans ───────────────────────────────────────────────────────

---`areas --format=tsv|json` (the plain list of names is `cli.lua`'s).
---@param ctx Tasks.CliCtx
---@param format "tsv"|"json"
---@return integer
function M.areas(ctx, format)
  if #ctx.args.pos > 0 then
    ctx.warn("error: areas takes no argument")
    return 2
  end
  if format == "json" then
    local doc, err = contract.areas({ root = ctx.eo.root })
    return emit(ctx, doc, err)
  end
  local root, rerr = vault.root({ root = ctx.eo.root })
  if not root then
    ctx.warn("error: " .. tostring(rerr))
    return 1
  end
  local doc, err = contract.areas({ root = root })
  if not doc then
    ctx.warn("error: " .. tostring(type(err) == "table" and err.message or err))
    return 1
  end
  for _, a in ipairs(doc.areas) do
    ctx.say(("%s\t%d"):format(fsio.clean(a.name), a.open))
  end
  -- area groups after the areas, marked by a third column (an area line has two)
  for _, g in ipairs(doc.area_groups or {}) do
    ctx.say(
      ("%s\t%d\tgroup\t%s"):format(
        fsio.clean(g.name),
        g.open,
        fsio.clean(table.concat(g.members, ","))
      )
    )
  end
  return 0
end

---@param ctx Tasks.CliCtx
---@return integer
local function run_show(ctx)
  local id = ctx.args.pos[1]
  local format = ctx.args.opt.format or "text"
  if not id or #ctx.args.pos > 1 then
    ctx.warn("error: usage: show <area>/<slug> [--format=text|json]")
    return 2
  end
  if format ~= "text" and format ~= "json" then
    ctx.warn("error: --format must be text or json")
    return 2
  end
  local doc, err = contract.task(id, { root = ctx.eo.root })
  if not doc and type(err) == "table" and err.code == "not_found" then
    -- a finished task of `Backlog/` is shown too (its entry carries `finished = true`); the miss of the open lookup
    -- stays the answer when there is none either
    local finished = contract.task(id, { root = ctx.eo.root, finished = true })
    if finished then
      doc, err = finished, nil
    end
  end
  if format == "json" then
    return emit(ctx, doc, err)
  end
  if not doc then
    ctx.warn("error: " .. tostring(type(err) == "table" and err.message or err))
    return type(err) == "table" and exit_code(err.code) or 1
  end
  local t = doc.task
  ---@param key string
  ---@param value any
  local function field(key, value)
    if value ~= nil and value ~= "" and not (type(value) == "table" and #value == 0) then
      ctx.say(
        ("%s: %s"):format(
          key,
          type(value) == "table" and table.concat(value, ", ") or tostring(value)
        )
      )
    end
  end
  field("id", t.id)
  field("title", t.title)
  field("status", t.status)
  field("waits_for", t.waits_for)
  if t.claim then
    field(
      "claim",
      ("%s since %s until %s%s"):format(
        t.claim.by,
        t.claim.since,
        t.claim["until"],
        t.claim.expired and " (expired)" or ""
      )
    )
    -- where, on which machine, from which chat (a claim of an older tasks.nvim says none of it)
    field("claim_at", require("tasks_nvim.claims").summary(t.claim))
  end
  field("kind", t.kind)
  field("prio", t.prio)
  field("effort", t.effort)
  field("value", t.value)
  field("xp", t.xp)
  field("actor", t.actor)
  field("model", t.model)
  field("plan", t.plan)
  field("phase", t.phase)
  field("touches", t.touches)
  field("tags", t.tags)
  field("blocked_by", t.blocked_by)
  field("after", t.after)
  field("refs", t.refs)
  field("links", t.links)
  field("code", t.code)
  field("icon", t.icon and ("%s (%s)"):format(t.icon.value, t.icon.kind) or nil)
  field("cover", t.cover)
  field("commits", t.commits)
  field("ci", t.ci)
  field("worked_on", t.worked_on)
  field("finished_on", t.finished_on)
  field("checked_on", t.checked_on)
  field("open_questions", t.open_questions)
  if t.sheets then
    field("sheets", require("tasks_nvim.sheets").describe(t.sheets))
  end
  field("file", t.file)
  if t.readiness then
    field(
      "readiness",
      ("%s (stage %s, rank %s)"):format(
        t.readiness.state,
        tostring(t.readiness.stage or "-"),
        tostring(t.readiness.rank)
      )
    )
  end
  for _, p in ipairs(t.problems) do
    ctx.say(("problem: %s: %s"):format(p.code, p.msg))
  end
  ctx.say("")
  ctx.out(doc.body)
  if doc.body ~= "" and doc.body:sub(-1) ~= "\n" then
    ctx.say("")
  end
  return t.valid and 0 or 1
end

---The areas a command's `[<area>]` argument stands for, as a set (nil: every area).
---@param ctx Tasks.CliCtx
---@param area string|nil
---@return table<string, boolean>|nil
local function area_set_of(ctx, area)
  if not area then
    return nil
  end
  local scope = vault.area_scope(vault.root({ root = ctx.eo.root }) or "", area)
  return scope and scope.set or { [area] = true }
end

---The TSV line of a plan or project file: id, status, location, title.
---@param f Tasks.PlanFile
---@return string
local function file_line(f)
  return table.concat({ fsio.clean(f.id), f.status or "-", f.location, fsio.clean(f.title) }, "\t")
end

---`done/total` of a rollup figure.
---@param done integer
---@param total integer
---@return string
local function ratio(done, total)
  return ("%d/%d"):format(done, total)
end

---The TSV line of a project: the file's cells, then what it adds up to (plans finished/all, tasks finished/all, days
---still open, learning paths finished/all with their mean progress), how it is nested (`includes <ids>`, `part of
---<ids>`; an overview's paths are those of everything below it too), and last what it waits for (`requires`).
---@param f Tasks.PlanFile
---@param r Tasks.ProjectRollup
---@param wait? string  # `requires.waiting_text`.
---@param nested? string[]
---@return string
local function project_line(f, r, wait, nested)
  local cells = {
    file_line(f),
    "plans " .. ratio(r.plans_done, r.plans_total),
    "tasks " .. ratio(r.tasks_done, r.tasks_done + r.tasks_open),
    ("%s d open"):format(require("tasks_nvim.estimate").fmt_days(r.days_open)),
    ("paths %s %d %%"):format(ratio(r.paths_done or 0, r.paths_total or 0), r.paths_percent or 0),
  }
  for _, text in ipairs(nested or {}) do
    cells[#cells + 1] = fsio.clean(text)
  end
  if wait then
    cells[#cells + 1] = fsio.clean(wait)
  end
  return table.concat(cells, "\t")
end

---Every project of the areas asked for, with its rollup, how it is nested and what it waits for:
---`{ file, rollup, wait?, nested? }`.
---@param ctx Tasks.CliCtx
---@param set table<string, boolean>|nil
---@param plan_files Tasks.PlanFile[]
---@return { file: Tasks.PlanFile, rollup: Tasks.ProjectRollup, wait?: string, nested?: string[] }[]|nil rows
---@return string|nil err
local function project_rows(ctx, set, plan_files)
  local files, err = projects.all({ root = ctx.eo.root })
  if not files then
    return nil, err
  end
  local open, oerr = scan.open_tasks({ root = ctx.eo.root })
  if not open then
    return nil, tostring(oerr)
  end
  local finished
  local rows = {}
  local path_files = require("tasks_nvim.paths").all({ root = ctx.eo.root }) or {}
  local req, req_index = require("tasks_nvim.requires"), nil
  local includes, inc_index = require("tasks_nvim.includes"), nil
  local any_includes = includes.any(files)
  for _, f in ipairs(files) do
    local own_area = set == nil or set[f.area] == true
    local has_plan_here = false
    for _, p in ipairs(projects.plans_of(f.id, plan_files)) do
      if set == nil or set[p.area] then
        has_plan_here = true
      end
    end
    if own_area or has_plan_here then
      finished = finished or projects.finished_items({ root = ctx.eo.root })
      rows[#rows + 1] = {
        file = f,
        rollup = projects.rollup(
          f,
          { plans = plan_files, open = open, finished = finished, paths = path_files }
        ),
      }
      if any_includes then
        inc_index = inc_index
          or includes.index({ root = ctx.eo.root, projects = files, finished = finished })
        local row, nested = rows[#rows], {}
        if f.includes and #f.includes > 0 then
          local sum = includes.sum_of(inc_index, f.id, path_files, finished)
          row.rollup.paths_done, row.rollup.paths_total = sum.done, sum.total
          row.rollup.paths_percent = sum.percent
          nested[#nested + 1] = "includes " .. table.concat(f.includes, ", ")
        end
        local parents = includes.parents(inc_index, f.id)
        if #parents > 0 then
          nested[#nested + 1] = "part of " .. table.concat(parents, ", ")
        end
        row.nested = nested
      end
      if req.names(f) then
        req_index = req_index
          or req.index({
            root = ctx.eo.root,
            paths = path_files,
            projects = files,
            finished = finished,
          })
        rows[#rows].wait = req.waiting_text(req.state(f, req_index))
      end
    end
  end
  return rows, nil
end

---@param ctx Tasks.CliCtx
---@param helpers Tasks.CliContractHelpers
---@return integer
local function run_plans(ctx, helpers)
  local area, ok = helpers.area_arg(ctx, "plans")
  if not ok then
    return 2
  end
  local files, err
  local scope = area and vault.area_scope(vault.root({ root = ctx.eo.root }) or "", area) or nil
  if scope and scope.group then
    -- an area group: the plans of every member area, in area order
    files = {}
    for _, name in ipairs(scope.areas) do
      local found, ferr = plans.area(name, { root = ctx.eo.root })
      if not found then
        files, err = nil, ferr
        break
      end
      vim.list_extend(files, found)
    end
  elseif area then
    files, err = plans.area(area, { root = ctx.eo.root })
  else
    files, err = plans.all({ root = ctx.eo.root })
  end
  if not files then
    ctx.warn("error: " .. tostring(err))
    return 1
  end
  if not ctx.args.opt.tree then
    for _, f in ipairs(files) do
      ctx.say(file_line(f))
    end
    return 0
  end
  -- `--tree`: the plans of a project under it, indented, then the plans of no project
  local all_plans = plans.all({ root = ctx.eo.root }) or {}
  local rows, rerr = project_rows(ctx, area_set_of(ctx, area), all_plans)
  if not rows then
    ctx.warn("error: " .. tostring(rerr))
    return 1
  end
  local shown = {}
  for _, f in ipairs(files) do
    shown[f.id] = f
  end
  local placed = {}
  for _, row in ipairs(rows) do
    ctx.say(project_line(row.file, row.rollup))
    for _, p in ipairs(projects.plans_of(row.file.id, all_plans)) do
      if shown[p.id] then
        placed[p.id] = true
        ctx.say("  " .. file_line(p) .. (p.phase and ("\tstage " .. fsio.clean(p.phase)) or ""))
      end
    end
  end
  for _, f in ipairs(files) do
    if not placed[f.id] then
      ctx.say(file_line(f))
    end
  end
  return 0
end

---`projects --of=<id> --write=<file> [--scope=<name>] [--check]`: the marker block that lists the plans of one project
---in a hand-written document. The marker records `overview=<id>`, so the refresh after a finish builds the same block.
---@param ctx Tasks.CliCtx
---@return integer
local function write_overview(ctx)
  local opt = ctx.args.opt
  local id, write_to = opt.of, opt.write
  if type(id) ~= "string" or (type(write_to) ~= "string" and (opt.scope or opt.check)) then
    ctx.warn("error: --scope=<name> and --check need --of=<project> and --write=<file>")
    return 2
  end
  local plan_scope = require("tasks_nvim.plan_scope")
  local root = vault.root({ root = ctx.eo.root })
  if not root then
    ctx.warn("error: no vault found")
    return 1
  end
  local shared, serr = plan_scope.shared(root)
  if not shared then
    ctx.warn("error: " .. tostring(serr))
    return 1
  end
  -- without --write: print the block as it would be written, change nothing
  local doc = type(write_to) == "string" and fsio.doc_path(write_to) or nil
  local lang = require("tasks_nvim.projects").lang_for(doc and fsio.read(doc) or nil, root)
  local made = plan_scope.overview_body(id, root, shared, lang)
  if not made.body then
    ctx.warn("error: " .. tostring(made.skip))
    return 1
  end
  if not doc then
    ctx.say(made.body)
    return 0
  end
  local key = type(opt.scope) == "string" and opt.scope or (id:match("([^/]+)$") or id)
  local attrs = { overview = id }
  if id:find("%s") or id:find("--", 1, true) then
    ctx.warn("error: the project id cannot be recorded in a marker line")
    return 2
  end
  local res, err = plan_scope.write_text_block(doc, made.body, {
    key = key,
    attrs = attrs,
    check = opt.check == true,
  })
  if not res then
    ctx.warn("error: " .. tostring(err))
    return 1
  end
  ctx.say(("%s\t%s"):format(res.state, write_to))
  return res.state == "stale" and 1 or 0
end

---`projects [<area>]`: the project files with what each adds up to.
---@param ctx Tasks.CliCtx
---@param helpers Tasks.CliContractHelpers
---@return integer
local function run_projects(ctx, helpers)
  local opt = ctx.args.opt
  if opt.write or opt.of or opt.check or opt.scope then
    return write_overview(ctx)
  end
  local area, ok = helpers.area_arg(ctx, "projects")
  if not ok then
    return 2
  end
  local plan_files = plans.all({ root = ctx.eo.root }) or {}
  local rows, err = project_rows(ctx, area_set_of(ctx, area), plan_files)
  if not rows then
    ctx.warn("error: " .. tostring(err))
    return 1
  end
  for _, row in ipairs(rows) do
    ctx.say(project_line(row.file, row.rollup, row.wait, row.nested))
  end
  return 0
end

-- ── list: the JSON form and the finished tasks ───────────────────────────────

---`list --format=json`: the same filters as the text form, in the contract's document.
---@param ctx Tasks.CliCtx
---@param filter Tasks.Filter
---@param area string|nil
---@param helpers Tasks.CliContractHelpers
---@return integer
function M.list_json(ctx, filter, area, helpers)
  local opt = ctx.args.opt
  if opt.ready and opt.waiting then
    return usage_error(ctx, "invalid_argument", "--ready and --waiting exclude each other")
  end
  local params = { area = area, sort = opt.sort, group_by = opt["group-by"] }
  if opt.limit ~= nil then
    local n = helpers.to_int(opt.limit --[[@as string]], "--limit")
    params.limit = n or -1
  end
  if opt.offset ~= nil then
    local n = helpers.to_int(opt.offset --[[@as string]], "--offset")
    params.offset = n or -1
  end
  filter.ref_opts = { root = ctx.eo.root }
  local doc, err = contract.list(params, {
    root = ctx.eo.root,
    filter = filter,
    readiness = (opt.ready and "ready") or (opt.waiting and "waiting") or nil,
  })
  return emit(ctx, doc, err)
end

---`next --format=json`.
---@param ctx Tasks.CliCtx
---@param area string|nil
---@param count integer
---@param actor string|nil
---@param not_category string[]|nil
---@param not_tag string[]|nil  # `--no-tag`: not a parameter of the contract, an option of the call
---@param want_model string|nil
---@param machine string|nil
---@param why boolean|nil
---@return integer
function M.next_json(ctx, area, count, actor, not_category, not_tag, want_model, machine, why)
  local doc, err = contract.next({
    area = area,
    actor = actor,
    n = count - 1,
    not_category = not_category,
    model = want_model,
    machine = machine,
    why = why,
  }, { root = ctx.eo.root, not_tag = not_tag })
  return emit(ctx, doc, err)
end

---`waits --format=json`: the `tasks.waits` document.
---@param ctx Tasks.CliCtx
---@param area string|nil
---@return integer
function M.waits_json(ctx, area)
  local doc, err = contract.waits({ area = area }, { root = ctx.eo.root })
  return emit(ctx, doc, err)
end

---`releases --format=json`: the `tasks.release_state` document.
---@param ctx Tasks.CliCtx
---@param area string|nil
---@param repos_dir string|nil
---@return integer
function M.release_state_json(ctx, area, repos_dir)
  local doc, err = contract.release_state(
    { area = area },
    { root = ctx.eo.root, repos_dir = repos_dir }
  )
  return emit(ctx, doc, err)
end

---`list --done`: finished tasks, newest first, one line each.
---@param ctx Tasks.CliCtx
---@param filter Tasks.Filter
---@param area string|nil
---@param format string
---@param helpers Tasks.CliContractHelpers
---@return integer
function M.list_done(ctx, filter, area, format, helpers)
  local root, rerr = vault.root({ root = ctx.eo.root })
  if not root then
    ctx.warn("error: " .. tostring(rerr))
    return 1
  end
  -- an area group stands for its member areas
  local scope = area and vault.area_scope(root, area) or nil
  local areas = area and (scope and scope.areas or { area })
    or vim.tbl_map(function(a)
      return a.name
    end, vault.areas(root))
  local done = {}
  for _, name in ipairs(areas) do
    local tasks = scan.backlog(name, { root = root })
    for _, t in ipairs(tasks or {}) do
      done[#done + 1] = t
    end
  end
  if next(filter) ~= nil then
    done = (model.filter(done, filter))
  end
  if ctx.args.opt.machine ~= nil then
    local machines = require("tasks_nvim.machines")
    local set, merr =
      machines.filter(vim.split(tostring(ctx.args.opt.machine), ",", { plain = true }))
    if not set then
      ctx.warn("error: --" .. tostring(merr))
      return 2
    end
    done = vim.tbl_filter(function(t)
      return machines.matches(t, set)
    end, done)
  end
  table.sort(done, function(a, b)
    local fa, fb = vim.fs.basename(a.path), vim.fs.basename(b.path)
    if fa ~= fb then
      return fa > fb
    end
    return a.id < b.id
  end)
  for _, t in ipairs(done) do
    if format == "ids" then
      ctx.say(fsio.clean(t.id))
    else
      ctx.say(table.concat({
        fsio.clean(t.id),
        -- how it ended rides on the status (`done:seen`), and so does the CI state of its commits (`done ci=red`): a
        -- task without either reads as it always did
        helpers.cellv(
          (t.outcome or t.ci)
              and ((t.outcome and (tostring(t.status) .. ":" .. t.outcome) or tostring(t.status)) .. (t.ci and (" ci=" .. t.ci) or ""))
            or t.status
        ),
        helpers.cellv(t.prio),
        helpers.cellv(t.effort),
        helpers.cellv(t.kind),
        helpers.cellv(t.updated or t.created),
        helpers.cellv(t.title),
      }, "\t"))
    end
  end
  return 0
end

-- ── registration ─────────────────────────────────────────────────────────────

---Add the commands of this module to the tables of `cli.lua`.
---The columns of `history` in its tab-separated form, after the day and the mark of a recorded day.
local HISTORY_COLUMNS = {
  "open",
  "ready",
  "waiting",
  "stuck",
  "decision",
  "parked",
  "with_value",
  "with_effort",
  "effort_days",
  "value",
  "done",
  "created",
}

---`history record`: write down the figures of today.
---@param ctx Tasks.CliCtx
---@return integer
local function history_record(ctx)
  if #ctx.args.pos > 1 then
    ctx.warn("error: history record takes no argument")
    return 2
  end
  local dry = ctx.args.opt["dry-run"] == true
  local view, verr = contract.view({ root = ctx.eo.root })
  if not view then
    ctx.warn("error: " .. tostring(verr))
    return 1
  end
  local res, err = history.record(view, { today = ctx.eo.today, dry_run = dry })
  if not res then
    ctx.warn("error: " .. contract.redact(view.root, tostring(err)))
    return 1
  end
  for _, p in ipairs(res.problems) do
    ctx.warn("warn: skipped " .. p)
  end
  ctx.say(("history\t%d row(s)%s\t%s"):format(res.rows, dry and " (dry run)" or "", res.file))
  ctx.say(
    ("learn\t%d row(s)%s\t%s"):format(res.learn_rows, dry and " (dry run)" or "", res.learn_file)
  )
  return 0
end

---`history backfill`: fill the past days from the repository of the vault.
---@param ctx Tasks.CliCtx
---@return integer
local function history_backfill(ctx)
  if #ctx.args.pos > 1 then
    ctx.warn("error: history backfill takes no argument")
    return 2
  end
  local opt = ctx.args.opt
  local dry = opt["dry-run"] == true
  local res, err = backfill.run({
    root = ctx.eo.root,
    today = ctx.eo.today,
    since = opt.since --[[@as string|nil]],
    ["until"] = opt["until"] --[[@as string|nil]],
    dry_run = dry,
    progress = function(day, n, of)
      ctx.warn(("backfill\t%d/%d\t%s"):format(n, of, day))
    end,
  })
  if not res then
    local root = vault.root({ root = ctx.eo.root })
    ctx.warn("error: " .. (root and contract.redact(root, tostring(err)) or tostring(err)))
    return 1
  end
  for _, s in ipairs(res.skipped) do
    ctx.say(("skipped\t%s\t%s"):format(s.day, fsio.clean(s.why)))
  end
  ctx.say(
    ("backfill\t%d day(s)\t%d row(s)%s\t%s\t%d day(s) with rows left alone"):format(
      res.days,
      res.rows,
      dry and " (dry run)" or "",
      res.first and (res.first .. ".." .. res.last) or "-",
      res.kept
    )
  )
  return 0
end

---`history [<area>]`: the series as lines, or the `tasks.history` document.
---@param ctx Tasks.CliCtx
---@return integer
local function run_history(ctx)
  local sub = ctx.args.pos[1]
  if sub == "record" then
    return history_record(ctx)
  elseif sub == "backfill" then
    return history_backfill(ctx)
  end
  local opt = ctx.args.opt
  local format = opt.format or "tsv"
  if format ~= "tsv" and format ~= "json" then
    ctx.warn("error: --format must be tsv or json")
    return 2
  end
  if #ctx.args.pos > 1 or opt["dry-run"] then
    ctx.warn("error: history takes at most one area (--dry-run belongs to record and backfill)")
    return 2
  end
  local doc, err = contract.history({
    area = sub,
    since = opt.since,
    ["until"] = opt["until"],
    resolution = opt.resolution,
  }, { root = ctx.eo.root, today = ctx.eo.today })
  if format == "json" then
    return emit(ctx, doc, err)
  end
  if not doc then
    local e = type(err) == "table" and err or { message = tostring(err) }
    ctx.warn("error: " .. tostring(e.message))
    return exit_code(e.code)
  end
  ctx.say("# day\trecorded\t" .. table.concat(HISTORY_COLUMNS, "\t"))
  for _, p in ipairs(doc.points) do
    local cells = { p.day, p.recorded and "*" or "-" }
    for _, name in ipairs(HISTORY_COLUMNS) do
      local v = p[name]
      if v == nil and p.by_state then
        v = p.by_state[name]
      end
      cells[#cells + 1] = v == nil and "-" or tostring(v)
    end
    ctx.say(table.concat(cells, "\t"))
  end
  for _, e in ipairs(doc.incomplete) do
    ctx.warn("warn: skipped " .. fsio.clean(e))
  end
  return 0
end

---The columns of `activity` in its tab-separated form, after the first and the last day of the row.
local ACTIVITY_COLUMNS = {
  "created",
  "finished",
  "balance",
  "ratio",
  "effort_days_new",
  "new_without_effort",
  "effort_days_done",
  "done_without_effort",
}

---`machines [<area>]`: what each machine did and does as lines (`none` last), or the `tasks.machines` document.
---@param ctx Tasks.CliCtx
---@return integer
local function run_machines(ctx)
  local opt = ctx.args.opt
  local format = opt.format or "tsv"
  if format ~= "tsv" and format ~= "json" then
    ctx.warn("error: --format must be tsv or json")
    return 2
  end
  if #ctx.args.pos > 1 then
    ctx.warn("error: machines takes at most one area")
    return 2
  end
  local doc, err = contract.machines({
    area = ctx.args.pos[1],
    since = opt.since,
    ["until"] = opt["until"],
  }, { root = ctx.eo.root, today = ctx.eo.today })
  if format == "json" then
    return emit(ctx, doc, err)
  end
  if not doc then
    local e = type(err) == "table" and err or { message = tostring(err) }
    ctx.warn("error: " .. tostring(e.message))
    return exit_code(e.code)
  end
  ctx.say("# machine\tfinished\tby_finish\tclosed\tclaims\tlast\tlast_id")
  local function line(m, name)
    ctx.say(table.concat({
      fsio.clean(name),
      m.finished,
      m.by_finish,
      m.closed,
      #m.claims,
      m.last and m.last.done or "-",
      m.last and fsio.clean(m.last.id) or "-",
    }, "\t"))
  end
  for _, m in ipairs(doc.machines) do
    line(m, m.name)
  end
  line(doc.unknown, "none")
  for _, e in ipairs(doc.incomplete) do
    ctx.warn("warn: skipped " .. fsio.clean(e))
  end
  return 0
end

---`activity [<area>]`: what happened per day or week as lines (the sum last, `total`), or the `tasks.activity`
---document.
---@param ctx Tasks.CliCtx
---@return integer
local function run_activity(ctx)
  local opt = ctx.args.opt
  local format = opt.format or "tsv"
  if format ~= "tsv" and format ~= "json" then
    ctx.warn("error: --format must be tsv or json")
    return 2
  end
  if #ctx.args.pos > 1 then
    ctx.warn("error: activity takes at most one area")
    return 2
  end
  local gap = opt.gap and tonumber(opt.gap)
  if opt.gap and not gap then
    ctx.warn("error: --gap must be a number of minutes")
    return 2
  end
  local doc, err = contract.activity({
    gap = gap,
    area = ctx.args.pos[1],
    since = opt.since,
    ["until"] = opt["until"],
    by = opt.by,
    commits = opt.commits,
    machine = opt.machine and vim.split(tostring(opt.machine), ",", { plain = true }) or nil,
  }, { root = ctx.eo.root, today = ctx.eo.today })
  if format == "json" then
    return emit(ctx, doc, err)
  end
  if not doc then
    local e = type(err) == "table" and err or { message = tostring(err) }
    ctx.warn("error: " .. tostring(e.message))
    return exit_code(e.code)
  end
  if doc.by == "session" then
    if doc.unavailable then
      ctx.warn("warn: no sessions: " .. doc.unavailable)
    end
    ctx.say("# start\tend\tcommits\tcreated\tfinished")
    for _, s in ipairs(doc.sessions) do
      ctx.say(table.concat({ s.start, s["end"], s.commits, s.created, s.finished }, "\t"))
    end
    if doc.truncated then
      ctx.warn("warn: only the newest commits were read")
    end
    return 0
  end
  ctx.say(
    "# start	end	"
      .. table.concat(ACTIVITY_COLUMNS, "	")
      .. "	lead_median	lead_p90	lead_count	lead_missing"
      .. (opt.commits and "	commits" or "")
  )
  local function line(r, label)
    local cells = { label or r.start, r["end"] }
    for _, name in ipairs(ACTIVITY_COLUMNS) do
      local v = r[name]
      cells[#cells + 1] = v == nil and "-" or tostring(v)
    end
    local lead = r.lead_days
    cells[#cells + 1] = lead.median == nil and "-" or tostring(lead.median)
    cells[#cells + 1] = lead.p90 == nil and "-" or tostring(lead.p90)
    cells[#cells + 1] = tostring(lead.count)
    cells[#cells + 1] = tostring(lead.missing)
    if opt.commits then
      cells[#cells + 1] = r.commits == nil and "-" or tostring(r.commits)
    end
    ctx.say(table.concat(cells, "	"))
  end
  for _, r in ipairs(doc.rows) do
    line(r)
  end
  line(doc.total, "total")
  if doc.unavailable then
    ctx.warn("warn: no commits: " .. doc.unavailable)
  elseif doc.truncated then
    ctx.warn("warn: only the newest commits were read")
  end
  if doc.undated > 0 then
    ctx.warn(
      ("warn: %d finished task(s) without a day in the file name, in no row"):format(doc.undated)
    )
  end
  for _, e in ipairs(doc.incomplete) do
    ctx.warn("warn: skipped " .. fsio.clean(e))
  end
  return 0
end

---`tasks plan-stats <area>/<slug> [--format=tsv|json]`: how many tasks a plan began with, how many came later and how
---many are finished, per stage (`tasks_nvim.plan_history`).
---@param ctx Tasks.CliCtx
---@return integer code
local function run_plan_stats(ctx)
  local id, format = ctx.args.pos[1], ctx.args.opt.format or "tsv"
  if not id or #ctx.args.pos > 1 or (format ~= "tsv" and format ~= "json") then
    ctx.warn("error: usage: plan-stats <area>/<slug> [--format=tsv|json]")
    return 2
  end
  local res, err =
    require("tasks_nvim.plan_history").of(id, { root = ctx.eo.root, today = ctx.eo.today })
  if not res then
    ctx.warn("error: " .. tostring(err))
    return 1
  end
  if format == "json" then
    ctx.out(json.encode(json.object(res)) .. "\n")
    return 0
  end
  ctx.say(("%s\t%s\t%s"):format(res.id, res.finished and "finished" or "open", res.title))
  if res.history then
    ctx.say(("start\t%s"):format(res.start))
  else
    ctx.say(("no history\t%s"):format(res.why))
  end
  ctx.say(table.concat({ "stage", "at start", "added", "total", "done", "doing", "open" }, "\t"))
  local function row(name, f)
    ctx.say(table.concat({
      name,
      f.at_start or "-",
      f.added or "-",
      f.total,
      f.done,
      f.doing,
      f.open,
    }, "\t"))
  end
  for _, s in ipairs(res.stages) do
    row(s.phase ~= "" and s.phase or "(none)", s)
  end
  row("all", res.figures)
  return 0
end

---@param commands table<string, fun(ctx: Tasks.CliCtx): integer>
---@param specs table<string, Tasks.CliSpec>
---@param helpers Tasks.CliContractHelpers
function M.register(commands, specs, helpers)
  specs.call = { value = { "params" }, flag = { "pretty" } }
  commands.call = run_call
  specs.history = { value = { "since", "until", "resolution", "format" }, flag = { "dry-run" } }
  commands.history = run_history
  specs.activity =
    { value = { "since", "until", "by", "gap", "machine", "format" }, flag = { "commits" } }
  commands.activity = run_activity
  specs.machines = { value = { "since", "until", "format" }, flag = {} }
  commands.machines = run_machines
  specs.show = { value = { "format" }, flag = {} }
  commands.show = run_show
  specs.plans = { value = {}, flag = { "tree" } }
  commands.plans = function(ctx)
    return run_plans(ctx, helpers)
  end
  specs["plan-stats"] = { value = { "format" }, flag = {} }
  commands["plan-stats"] = run_plan_stats
  specs.projects = { value = { "of", "write", "scope" }, flag = { "check" } }
  commands.projects = function(ctx)
    return run_projects(ctx, helpers)
  end
end

return M
