---@module 'tasks_nvim.plans'
-- @scans-data: the folders it lists and the paths it names are task vaults, never the files of this plugin
---@brief Plan files: one Markdown file per undertaking under `<area>/ROADMAP/plans/`, that tasks point at with `plan:`.
---@description
--- A plan file holds what a human has to justify -- the goal, the boundaries, the definition of done, the names of the
--- stages -- and NO task list: the tasks carry the reference (`plan: <area>/<slug>`, `phase: <word>`), the plan is
--- drawn from them. Two tasks on two machines never collide on a list in the plan file.
---
--- Frontmatter (flat): `title`, `status` (`planning`, `doing`, `parked`, `done`), `areas` (the areas whose tasks may
--- belong), `target` (a task: "done when this is"), `phase_order` (stage names, in order), `gate` (`hard`: a stage
--- may not begin before the earlier ones are finished; absent: the order is only a soft hint), `created`, `updated`,
--- and, for a plan that belongs to a project (`tasks_nvim.projects`), `project` (the project's id or a wikilink) and
--- `phase` (a stage of that project's `phase_order`).
---
--- A project file has the same shape (`parse` with `kind = "project"`); it has no `project:` or `phase:` itself: the
--- levels are fixed (project, plan, task), a project in a project is a mistake (`project-nested`). A project of learning
--- paths (a curriculum) says so with `project_kind: learning`; without the key it is a project of work. The key is not
--- `kind`: a finished project lies in the Backlog and is read there like a task, whose `kind` has its own words.
---
--- A plan is finished like a task (rule R6, moved to `Backlog/FEATURES/` with a row in the Backlog README) when its
--- last member task is done: `close` does it. Plans are optional: without a plan file and without `plan:` the world
--- is as before.
---
--- Not its job: drawing the plan from the members (`plan`), the engine's done chain (`done_flow` calls `close`).

local checkpoint = require("lib.nvim.checkpoint")
local fm = require("lib.nvim.markdown.frontmatter")
local fsio = require("tasks_nvim.fsio")
local model = require("tasks_nvim.model")
local scan = require("tasks_nvim.scan")
local vault = require("tasks_nvim.vault")
local wikilinks = require("tasks_nvim.wikilinks")

local M = {}

---@type string[]
M.STATUSES = { "planning", "doing", "parked", "done" }

---The words of `project_kind` (a project file only); a project without the key is a project of work.
---@type string[]
M.PROJECT_KINDS = { "learning" }

---@class Tasks.PlanFile
---@field id string                   # `<area>/<slug>`.
---@field area string
---@field slug string
---@field path string
---@field location "roadmap"|"backlog"
---@field title string
---@field status? string
---@field areas string[]
---@field target? string             # The task id; a wikilink in the file (`[[<slug>]]`, `[[<area>/<slug>]]`, a vault path) is read as its id.
---@field target_raw? string         # `target` as the file writes it (an id or a wikilink).
---@field link_problems? Tasks.LinkProblem[]  # A bare `[[slug]]` target that names no id or several (`check`: `wikilink-dangling`, `wikilink-ambiguous`); `target` is nil then.
---@field kind "plan"|"project"|"path"  # Which kind of file this is (a project file and a learning path are read by the same parser).
---@field tree? Tasks.LernTree        # A learning path only: the tree of `## Lernpunkte` (`tasks_nvim.lernbaum`).
---@field levels? Tasks.Levels        # A learning path only: the section `## Level` (`tasks_nvim.lernlevel`).
---@field body_offset? integer        # The lines before the body (the frontmatter block): a line of `tree` or `levels` plus this is the line of the file.
---@field level_state? Tasks.LevelState  # A learning path only: the levels against the tree (`paths` sets it).
---@field project? string             # A plan or a path: the project it belongs to (an id; a wikilink in the file is read as its id).
---@field project_raw? string         # `project` as the file writes it (an id or a wikilink).
---@field plan? string                # A path only: the plan it belongs to (an id; `tasks_nvim.path_plan`).
---@field plan_raw? string            # `plan` as the file writes it (an id or a wikilink).
---@field phase? string               # A plan: its stage in the project's `phase_order`. A path: its stage in the plan's, or without a plan in the project's.
---@field project_kind? "learning"    # A project only: a curriculum of learning paths (absent: a project of work).
---@field phase_order string[]
---@field links string[]              # Web addresses (`links:`, http/https); an entry that is none is `bad-link`.
---@field tags string[]               # `tags:`; a path's `on-workstation` / `not-on-workstation` goes to the tasks `promote` makes of it.
---@field folder boolean              # The folder form `<slug>/<slug>.md`: the other files in that folder are its assets.
---@field gate? string                # `hard` or nil.
---@field milestone? "none"           # A plan only: no milestone of its own when it is finished (`milestones.for_plan`).
---@field requires? string[]          # A path or project: the paths and projects it builds on (ids; `tasks_nvim.requires`).
---@field requires_raw? string[]      # `requires` as the file writes them (ids or wikilinks).
---@field requires_entries? { id: string, kind?: "foreign"|"bad"|"unknown" }[]  # `requires` in the file's order, entries that are no id of this vault kept (`requires.read`).
---@field requires_gate? "soft"|"hard"  # What an unmet requirement does (absent: `soft`).
---@field includes? string[]          # A project: the projects it is the overview of (ids; `tasks_nvim.includes`).
---@field touches? string[]           # A plan only: the other plans it plays into (ids; `tasks_nvim.touches`).
---@field touches_raw? string[]       # `touches` as the file writes them (ids or wikilinks).
---@field release? Tasks.ReleaseEntry[]  # A plan or project: the release due once it is finished (`tasks_nvim.release`).
---@field release_raw? string[]       # `release` as the file writes it (`<repo>@<target>`).
---@field competence? string[]       # A path: the competences it serves (`tasks_nvim.competences`).
---@field competence_target? Tasks.CompetenceTarget  # A path: the stages it aims at.
---@field due? string                 # A path only: the day it is aimed at (`YYYY-MM-DD`; `tasks_nvim.path_due`).
---@field created? string
---@field updated? string
---@field summary string
---@field icon? Tasks.Icon             # `icon:` (`model.icon_of`).
---@field cover? string               # `cover:`, a picture below `assets/` of the folder.
---@field errors string[]
---@field error_codes string[]
---@field valid boolean

---@param s any
---@return boolean
function M.is_status(s)
  return vim.tbl_contains(M.STATUSES, s)
end

---Why a value is no `project_kind`.
---@param value any
---@return string
local function project_kind_error(value)
  return ("unknown project_kind '%s' (expected %s, or no such key for a project of work)"):format(
    fsio.clean(tostring(value)),
    table.concat(M.PROJECT_KINDS, ", ")
  )
end

---The learning tree and the levels of path files read with `ctx.shared`, by path, with the body they were read from.
---@type table<string, { body: string, tree: Tasks.LernTree, levels: Tasks.Levels }>
local parsed_bodies = {}
local parsed_count = 0

---Files remembered at most; one more starts over (a deleted path leaves its entry behind).
local PARSED_MAX = 1000

---The tree and the levels of a body, read once as long as the body is the same: the reading is most of the cost of a
---path file, and the hub builds the snapshot anew after every write anywhere in the vault.
---@param path string
---@param body string
---@return Tasks.LernTree tree
---@return Tasks.Levels levels
local function shared_body(path, body)
  local hit = parsed_bodies[path]
  if not hit or hit.body ~= body then
    if not hit then
      if parsed_count >= PARSED_MAX then
        parsed_bodies, parsed_count = {}, 0
      end
      parsed_count = parsed_count + 1
    end
    hit = {
      body = body,
      tree = require("tasks_nvim.lernbaum").parse(body),
      levels = require("tasks_nvim.lernlevel").parse(body),
    }
    parsed_bodies[path] = hit
  end
  return hit.tree, hit.levels
end

---Read one plan file's text. Always returns a plan; a broken file carries `errors` (`valid = false`). A bare
---`[[slug]]` target is settled by `ctx.link_resolver` (without one it names nothing: `wikilink-dangling`). With
---`ctx.shared` the tree and the levels of a learning path are shared with every other such reading of the same body:
---for a reader that changes neither.
---@param text string
---@param ctx { path: string, area: string, slug?: string, location?: "roadmap"|"backlog", kind?: "plan"|"project", folder?: boolean, link_resolver?: Tasks.LinkResolver, shared?: boolean }
---@return Tasks.PlanFile
function M.parse(text, ctx)
  local slug = ctx.slug or model.slug_of(ctx.path, ctx.location or "roadmap")
  local file_kind = ctx.kind or "plan"
  local errors, codes = {}, {}
  ---@param code string
  ---@param msg string
  local function bad(code, msg)
    -- the codes of a project file say `project-...` (a learning path's `path-...`) where a plan's say `plan-...`
    if file_kind ~= "plan" and code:sub(1, 5) == "plan-" then
      code = file_kind .. "-" .. code:sub(6)
    end
    errors[#errors + 1] = msg
    codes[#codes + 1] = code
  end
  ---@type Tasks.PlanFile
  local plan = {
    id = ctx.area .. "/" .. slug,
    kind = file_kind,
    area = ctx.area,
    slug = slug,
    path = fsio.norm(ctx.path),
    location = ctx.location or "roadmap",
    title = slug,
    areas = {},
    phase_order = {},
    links = {},
    tags = {},
    topics = {},
    folder = ctx.folder == true,
    summary = "",
    errors = errors,
    error_codes = codes,
    valid = false,
  }
  if not vault.valid_slug(slug) then
    bad("slug", "filename is not a kebab-case ASCII slug: " .. fsio.clean(slug))
  end
  local parsed, perr = fm.parse(text)
  if not parsed then
    bad("frontmatter-missing", "frontmatter unreadable: " .. tostring(perr))
  elseif not parsed.has_block then
    bad("frontmatter-missing", "no frontmatter block")
  else
    local meta = parsed.meta
    -- the tree and the levels count the lines of the body; the file's line is that plus the frontmatter block
    local head = text:sub(1, #text - #(parsed.body or ""))
    plan.body_offset = select(2, head:gsub("\n", ""))
    plan.title = model.field_text(meta.title, "title", bad) or slug
    if meta.title == nil then
      bad("title-missing", "title is missing")
    end
    local status = model.field_text(meta.status, "status", bad)
    if status then
      plan.status = status
      if not M.is_status(status) then
        bad(
          "plan-bad-status",
          ("unknown plan status '%s' (expected %s)"):format(status, table.concat(M.STATUSES, ", "))
        )
      end
    else
      bad("plan-bad-status", "status is missing")
    end
    plan.areas = model.field_list(meta.areas, "areas", bad)
    for _, a in ipairs(plan.areas) do
      if not vault.valid_area(a) then
        bad("plan-bad-area", "areas: invalid area name " .. fsio.clean(a))
      end
    end
    plan.tags = model.field_list(meta.tags, "tags", bad)
    plan.topics = model.field_list(meta.topics, "topics", bad)
    plan.links = model.field_list(meta.links, "links", bad)
    for _, link in ipairs(plan.links) do
      if not model.is_web_link(link) then
        bad(
          "bad-link",
          ("links entry '%s' is not an http:// or https:// address"):format(fsio.clean(link))
        )
      end
    end
    local target = model.field_text(meta.target, "target", bad)
    if target then
      plan.target_raw = vim.trim(target)
      -- an id or an Obsidian wikilink (`tasks_nvim.wikilinks`), read like `blocked_by` / `after` / `plan` of a task
      local kind, value = wikilinks.read(vim.trim(target))
      if kind == "bad" then
        bad("plan-bad-target", "target: " .. value)
      elseif kind == "slug" then
        local ids = ctx.link_resolver and ctx.link_resolver.candidates(value) or {}
        if #ids == 1 then
          plan.target = ids[1]
        else
          plan.link_problems = {
            {
              code = #ids == 0 and "wikilink-dangling" or "wikilink-ambiguous",
              field = "target",
              raw = vim.trim(target),
              candidates = vim.list_slice(ids, 1),
            },
          }
        end
      else
        local _, tslug, terr = vault.parse_id(value)
        if terr or not tslug then
          bad("plan-bad-target", "target: " .. (terr or ("expected <area>/<slug>, got " .. value)))
        else
          plan.target = value
        end
      end
    end
    plan.phase_order = model.field_list(meta.phase_order, "phase_order", bad)
    for _, p in ipairs(plan.phase_order) do
      local phase_err = vault.slug_error("phase_order", p)
      if phase_err then
        bad("bad-phase", phase_err)
      end
    end
    local gate = model.field_text(meta.gate, "gate", bad)
    if gate then
      if gate == "hard" then
        plan.gate = "hard"
      else
        bad("plan-bad-gate", "gate must be `hard` or absent, got '" .. fsio.clean(gate) .. "'")
      end
    end
    local milestone = file_kind == "plan" and model.field_text(meta.milestone, "milestone", bad)
      or nil
    if milestone then
      if milestone == "none" then
        plan.milestone = "none"
      else
        bad(
          "plan-bad-milestone",
          "milestone must be `none` or absent, got '" .. fsio.clean(milestone) .. "'"
        )
      end
    end
    if file_kind == "path" and (meta.phase_order ~= nil or meta.gate ~= nil) then
      -- a path organises knowledge, not work: its order is the tree, not stages (it may name one of its plan's)
      bad(
        "path-no-stages",
        "a learning path has no phase_order or gate of its own: its order is the tree"
      )
    end
    local project = model.field_text(meta.project, "project", bad)
    if file_kind == "project" then
      if meta.project ~= nil or meta.phase ~= nil then
        bad(
          "project-nested",
          "a project names no project it is part of: no project: or phase: (an overview project lists its parts with includes:)"
        )
      end
      local project_kind = model.field_text(meta.project_kind, "project_kind", bad)
      if project_kind then
        if vim.tbl_contains(M.PROJECT_KINDS, project_kind) then
          plan.project_kind = project_kind
        else
          bad("project-bad-kind", project_kind_error(project_kind))
        end
      end
    else
      if project then
        plan.project_raw = vim.trim(project)
        -- an id or an Obsidian wikilink, read like `target`
        local pkind, value = wikilinks.read(vim.trim(project))
        if pkind == "bad" then
          bad("plan-bad-project", "project: " .. value)
        elseif pkind == "slug" then
          local ids = ctx.link_resolver and ctx.link_resolver.candidates(value) or {}
          if #ids == 1 then
            plan.project = ids[1]
          else
            plan.link_problems = plan.link_problems or {}
            table.insert(plan.link_problems, {
              code = #ids == 0 and "wikilink-dangling" or "wikilink-ambiguous",
              field = "project",
              raw = vim.trim(project),
              candidates = vim.list_slice(ids, 1),
            })
          end
        else
          local _, pslug, pid_err = vault.parse_id(value)
          if pid_err or not pslug then
            bad(
              "plan-bad-project",
              "project: " .. (pid_err or ("expected <area>/<slug>, got " .. value))
            )
          else
            plan.project = value
          end
        end
      end
      local phase = file_kind == "plan" and model.field_text(meta.phase, "phase", bad) or nil
      if phase then
        local phase_err = vault.slug_error("phase", phase)
        if phase_err then
          bad("bad-phase", phase_err)
        else
          plan.phase = phase
        end
      end
      if file_kind == "path" then
        require("tasks_nvim.path_plan").read(meta, plan, bad, ctx.link_resolver)
      end
    end
    -- what a path or project builds on (`tasks_nvim.requires`); a plan has neither field
    require("tasks_nvim.requires").read(meta, plan, bad, ctx.link_resolver)
    -- the projects an overview project includes (`tasks_nvim.includes`)
    require("tasks_nvim.includes").read(meta, plan, bad, ctx.link_resolver)
    -- the other plans a plan plays into (`tasks_nvim.touches`); a path or project has no such field
    if meta.touches ~= nil then
      if file_kind ~= "plan" then
        bad("bad-touches", "touches: only a task or a plan names the plans it plays into")
      else
        local read =
          require("tasks_nvim.touches").read(model.field_list(meta.touches, "touches", bad), bad)
        local drop = {}
        for _, p in ipairs(read.pending) do
          local ids = ctx.link_resolver and ctx.link_resolver.candidates(p.slug) or {}
          if #ids == 1 then
            read.ids[p.index] = ids[1]
          else
            drop[p.index] = true
            plan.link_problems = plan.link_problems or {}
            table.insert(plan.link_problems, {
              code = #ids == 0 and "wikilink-dangling" or "wikilink-ambiguous",
              field = "touches",
              raw = p.raw,
              candidates = vim.list_slice(ids, 1),
            })
          end
        end
        plan.touches, plan.touches_raw = {}, read.raw
        for i, id in ipairs(read.ids) do
          if not drop[i] then
            plan.touches[#plan.touches + 1] = id
          end
        end
      end
    end
    -- the release due once a plan or project is finished (`tasks_nvim.release`); a path has no such field
    if meta.release ~= nil then
      if file_kind == "path" then
        bad("release-bad", "release: only a plan or a project names the release it is due for")
      else
        local read =
          require("tasks_nvim.release").read(model.field_list(meta.release, "release", bad), bad)
        if #read.entries > 0 then
          plan.release, plan.release_raw = read.entries, read.raw
        end
      end
    end
    for _, field in ipairs({ "created", "updated" }) do
      local date = model.field_text(meta[field], field, bad)
      if date then
        plan[field] = date
        if not model.is_date(date) then
          bad("bad-date", ("%s '%s' is not a date (YYYY-MM-DD)"):format(field, date))
        end
      end
    end
    if file_kind == "path" then
      -- a day that is none is a fault of the file and no day of the path: nothing counts from it
      local due = model.field_text(meta.due, "due", bad)
      if due and model.is_date(due) then
        plan.due = due
      elseif due then
        bad("bad-date", ("due '%s' is not a date (YYYY-MM-DD)"):format(due))
      end
    end
    plan.summary = model.field_text(meta.summary, "summary", bad)
      or model.first_paragraph(parsed.body)
    local icon_text = model.field_text(meta.icon, "icon", bad)
    if icon_text then
      local icon, icon_err = model.icon_of(icon_text)
      if icon then
        plan.icon = icon
      else
        bad("bad-icon", icon_err)
      end
    end
    local cover = model.field_text(meta.cover, "cover", bad)
    if cover then
      local cover_err = model.asset_error(cover, "cover")
      if cover_err then
        bad("bad-cover", cover_err)
      else
        plan.cover = cover
      end
    end
    if file_kind == "path" then
      -- the field of knowledge it serves (`tasks_nvim.competences`)
      require("tasks_nvim.competences").read_path(parsed, plan, bad)
      -- the problems of the tree are `check`'s findings, never a fault of the file (R3: nothing refuses a write)
      if ctx.shared then
        plan.tree, plan.levels = shared_body(plan.path, parsed.body or "")
      else
        plan.tree = require("tasks_nvim.lernbaum").parse(parsed.body or "")
        plan.levels = require("tasks_nvim.lernlevel").parse(parsed.body or "")
      end
    end
  end
  if file_kind == "path" and not plan.tree then
    plan.tree = require("tasks_nvim.lernbaum").parse("")
  end
  if file_kind == "path" and not plan.levels then
    plan.levels = require("tasks_nvim.lernlevel").parse("")
  end
  plan.valid = #errors == 0
  return plan
end

---Read a plan file from disk.
---@param path string
---@param ctx { area: string, slug?: string, location?: "roadmap"|"backlog", kind?: "plan"|"project", folder?: boolean, link_resolver?: Tasks.LinkResolver }
---@return Tasks.PlanFile
function M.from_file(path, ctx)
  local text, err = fsio.read(path)
  if not text then
    local plan = M.parse("", vim.tbl_extend("force", { path = path }, ctx))
    plan.errors = { "cannot read file: " .. tostring(err) }
    plan.error_codes = { "unreadable" }
    plan.valid = false
    return plan
  end
  return M.parse(text, vim.tbl_extend("force", { path = path }, ctx))
end

---The open plans of an area (`ROADMAP/plans/<slug>.md` and `ROADMAP/plans/<slug>/<slug>.md`), by slug. A bare `[[slug]]` target is settled over the vault
---(`opts.link_resolver`, else one made here; its index is built only when a target needs it).
---@param area string
---@param opts? { root?: string, link_resolver?: Tasks.LinkResolver }
---@return Tasks.PlanFile[]|nil plans
---@return string[]|string|nil errors
function M.area(area, opts)
  opts = opts or {}
  local root, err = vault.root(opts)
  if not root then
    return nil, err
  end
  if not vault.valid_area(area) then
    return nil, "invalid area name: " .. tostring(area)
  end
  local dir = vault.plans_dir(root, area)
  local out = {}
  if not fsio.is_dir(dir) then
    return out, {}
  end
  local escape = vault.leaves(root, dir)
  if escape then
    return out, { escape }
  end
  local resolver = opts.link_resolver or wikilinks.resolver(root)
  for _, e in ipairs(vault.plan_files(dir)) do
    out[#out + 1] = M.from_file(
      e.path,
      { area = area, slug = e.slug, folder = e.folder, link_resolver = resolver }
    )
  end
  return out, {}
end

---Every open plan of the vault.
---@param opts? { root?: string, link_resolver?: Tasks.LinkResolver }
---@return Tasks.PlanFile[]|nil plans
---@return string|nil err
function M.all(opts)
  opts = opts or {}
  local root, err = vault.root(opts)
  if not root then
    return nil, err
  end
  local out = {}
  local resolver = opts.link_resolver or wikilinks.resolver(root)
  for _, a in ipairs(vault.areas(root)) do
    local plans = M.area(a.name, { root = root, link_resolver = resolver })
    for _, plan in ipairs(plans or {}) do
      out[#out + 1] = plan
    end
  end
  return out, nil
end

---An open plan by id.
---@param id string
---@param opts? { root?: string, link_resolver?: Tasks.LinkResolver }
---@return Tasks.PlanFile|nil plan
---@return string|nil err
function M.find(id, opts)
  opts = opts or {}
  local root, err = vault.root(opts)
  if not root then
    return nil, err
  end
  local area, slug, id_err = vault.parse_id(id)
  if not area or not slug then
    return nil, id_err or ("expected <area>/<slug>, got " .. tostring(id))
  end
  -- Not an area, or one spelled in another case (`LIB.NVIM/x` would find `lib.nvim/x` on a case-insensitive disk,
  -- under a second id; `plans.members` compares ids as strings and would close the plan with members still open).
  if not vault.has_area(root, area) then
    return nil, "no such open plan: " .. id
  end
  local path, folder = vault.resolve_plan(root, "plan", area, slug)
  if not path then
    return nil, folder --[[@as string]]
  end
  return M.from_file(path, {
    area = area,
    slug = slug,
    folder = folder == true,
    link_resolver = opts.link_resolver or wikilinks.resolver(root),
  }),
    nil
end

---The assets of a plan, project or task file in its folder form (`<slug>/<slug>.md`): every other file below that folder,
---as a path relative to it (`assets/shot.png`), sorted; at most `limit` (default 100), `truncated` beyond. A plain file
---has none.
---@param file { folder?: boolean, path: string }
---@param limit? integer
---@return string[] assets
---@return boolean truncated
function M.assets(file, limit)
  limit = limit or 100
  if not file.folder then
    return {}, false
  end
  local dir = fsio.dirname(file.path)
  local own = vim.fs.basename(file.path)
  local out = {}
  for name, kind in fsio.dir(dir, { depth = 4 }) do
    if kind == "file" and name ~= own then
      out[#out + 1] = (name:gsub("\\", "/"))
    end
  end
  table.sort(out)
  if #out > limit then
    return vim.list_slice(out, 1, limit), true
  end
  return out, false
end

---The open tasks that belong to a plan (`plan: <id>`).
---@param plan_id string
---@param tasks Tasks.Task[]
---@return Tasks.Task[]
function M.members(plan_id, tasks)
  local out = {}
  for _, t in ipairs(tasks) do
    if t.plan == plan_id then
      out[#out + 1] = t
    end
  end
  return out
end

---@class Tasks.PlanSummary
---@field title? string
---@field tasks integer
---@field days number
---@field n_without_effort integer
---@field days_taken? integer
---@field paths_open? string[]  # The learning paths of the plan that stay open (`tasks_nvim.path_plan`).

---What a finished plan amounted to, for the message: its finished member tasks (across the areas it lists, else every
---area), their effort on the scale and the days from `created` to `date`.
---@param file Tasks.PlanFile
---@param opts? { root?: string, date?: string }
---@return Tasks.PlanSummary
function M.summary(file, opts)
  opts = opts or {}
  local root = vault.root(opts)
  local areas = {}
  if #file.areas > 0 then
    areas = vim.list_extend({ file.area }, file.areas)
  elseif root then
    for _, a in ipairs(vault.areas(root)) do
      areas[#areas + 1] = a.name
    end
  end
  local projects = require("tasks_nvim.projects")
  local seen, out = {}, { tasks = 0, days = 0, n_without_effort = 0 }
  for _, area in ipairs(areas) do
    if not seen[area] then
      seen[area] = true
      for _, t in ipairs(scan.backlog(area, { root = root }) or {}) do
        -- a finished learning path of the plan is no finished task of it
        if t.plan == file.id and projects.finished_kind(t) == "task" then
          out.tasks = out.tasks + 1
          local days = model.effort_days(t.effort)
          if days then
            out.days = out.days + days
          else
            out.n_without_effort = out.n_without_effort + 1
          end
        end
      end
    end
  end
  local from = file.created and model.days_between(file.created, opts.date or model.today())
  out.days_taken = from
  return out
end

---The longest slug of a plan (the file name has room for `-NN` and `.md`).
M.MAX_SLUG = 200

---The line of a template that stands for the generated overview of a project (`overview_block`): replaced when the
---file is written, never written itself.
M.OVERVIEW_SLOT = "<!-- tasks-nvim:overview-slot -->"

---The stages a learning plan proposes (`template = "learning"`); free to change.
---@type string[]
M.LEARNING_PHASES = { "orientieren", "grundlagen", "vertiefen", "anwenden", "festigen" }

---The bodies of `template`, per kind of file (Lernplan-Konzept §5): a plan keeps it short, a path carries the sections a
---learner works through, with the tree in `## Lernpunkte`.
---@type table<string, table<string, string[]>>
M.TEMPLATES = {
  learning = {
    plan = {
      "## Ziel und Kompetenzstufe",
      "",
      "<!-- Ziel in einem Satz; Kompetenzziel (T/P-Stufe); Ergebnis-Artefakt. -->",
      "",
      "## Definition of done",
      "",
      "<!-- Selbstcheck bestanden, Ergebnis geschrieben und verlinkt, offene Fragen gestellt. -->",
      "",
      "## Entscheidungen",
      "",
      "<!-- Verweise auf decision-Tasks, nicht kopieren. -->",
      "",
      "## Notizen",
      "",
    },
    path = {
      "## Ziel und Kompetenzstufe",
      "",
      "<!-- Ziel in einem Satz; Status und Datum; Ergebnis-Artefakt. -->",
      '<!-- Kompetenzziel im Kopf, nicht im Text: tasks set <pfad> "competence=[<area>/<gebiet>]" und "competence_target={t: 3, p: 2}"; die Gebiete zeigt tasks competences. -->',
      "",
      "## Zugang",
      "",
      "<!-- Welcher Zugang fehlt, was ersatzweise geht (Demo, Logs, Screenshots). -->",
      "",
      "## Zeitplan",
      "",
      "<!-- Fester Takt (Wochen, Sitzungen): {h=8} oder {h=8-10} an den Sitzungen im Baum (eine Ebene unter den Stufen), {done_h=…} die gebrauchte Zeit; tasks path <id> --schedule --write erzeugt diese Tabelle aus dem Baum. -->",
      "",
      "| Sitzung | Dauer | Ergebnis |",
      "| --- | --- | --- |",
      "",
      "## Quellen",
      "",
      "<!-- Typ: Doku, Academy, KB, Fall, Buch, Video; Zugang: frei, Login, intern, lokal; Geprüft: Datum der Prüfung oder „ungeprüft“ (LP-07). Je Quelle ein Punkt im Baum, der sie verlinkt. -->",
      "",
      "| Quelle | Typ | Worauf achten | Zugang | Geprüft |",
      "| --- | --- | --- | --- | --- |",
      "",
      "## Lernpunkte",
      "",
      "<!-- Stufen als oberste Punkte, in dieser Reihenfolge (LP-06): Stufe 0 · Orientieren {#orientieren}, Stufe 1 · Grundlagen {#grundlagen}, Stufe 2 · Vertiefen {#vertiefen}, Stufe 3 · Anwenden {#anwenden}, Stufe 4 · Festigen {#festigen}; weglassen ja, umbenennen nein. -->",
      "<!-- Literatur als letzte Gruppe (LP-11): - [ ] Hintergrund aus der Literatur (je Buch nur das Kapitel zur Frage) {optional} {#literatur}, darunter je Buch ein Punkt mit Link und der Frage, die es beantwortet ({optional}: zählt nicht für Fortschritt, Prozent-Level und „Pfad fertig“, die XP gelesener Bücher schon); danach eine Zeile „Fehlt im Bestand: …“ für die Beschaffungsliste. -->",
      '<!-- - [ ] Punkt {#schluessel}: [x] gelernt, [~] angeschaut, [-] entfaellt (mit "– Grund: ..."), [!] blockiert -->',
      "",
      "## Level",
      "",
      "<!-- Freiwillig (LP-18): ohne diesen Abschnitt ist der Pfad vollständig. Je Zeile eine Schwelle, etwa: -->",
      "<!-- - [ ] 50 XP · Erster Schritt · Badge assets/badges/erster-schritt.svg · Belohnung: … -->",
      "<!-- - [ ] 50 % · Halbzeit · Belohnung: … -->",
      "<!-- - [ ] Pfad fertig · T 2 / P 2 · Belohnung: … -->",
      "",
      "## Selbstcheck",
      "",
      "<!-- 8 bis 12 Fragen, schriftlich, ohne Notizen. -->",
      "",
      "## Offene Fragen",
      "",
      "<!-- An wen, bis wann; spaeter mit Antwort. -->",
      "",
      "## Wiederholung",
      "",
      "<!-- Termine und welche Fragen wieder. -->",
      "",
      "## Ergebnis schreiben",
      "",
      "<!-- Was der Pfad ergibt, fließt in die Sammelnotizen zurück (LP-15): Terminologie, DocLinks, Portfolio-Notiz, Support-Scope; je Ziel eine Zeile. -->",
      "",
      "## Notizen",
      "",
    },
    -- a curriculum of several learning paths (LP-01): the paths hang in it with `project:`, their table is generated
    project = {
      "## Ziel und Abgrenzung",
      "",
      "<!-- Was das Lernvorhaben als Ganzes erreichen soll, in einem Satz; was nicht dazugehört. -->",
      "<!-- Abschlussprojekt oder Ergebnis-Artefakt. Das Kompetenzziel steht an den Lernpfaden (competence: und competence_target: im Kopf; tasks competences zeigt Gebiete und Stufen). -->",
      "",
      "## Lernpfade",
      "",
      '<!-- Ein Pfad hängt mit project: am Projekt (tasks path-new <area> "<Titel>" --project=<id> --template=learning, oder tasks set <pfad> project=<id>). Die Tabelle erzeugt tasks projects --of=<id> --write=<diese Datei> neu; tasks paths --project=<id> zeigt sie in der Shell. -->',
      M.OVERVIEW_SLOT,
      "",
      "## Takt",
      "",
      "<!-- Stunden pro Woche; je Woche Lesen (Primärquelle), Code lesen, Selbst bauen, Nachweis; Mindestweg und voller Weg. -->",
      "",
      "## Definition of done",
      "",
      "<!-- - [ ] Alle Pfade mit Selbstcheck bestanden (LP-13), Wiederholungen eingeplant (LP-14) -->",
      "<!-- - [ ] Abschlussprojekt fertig und gegen die Regeln geprüft -->",
      "<!-- - [ ] Gebiete der Pfade mit Nachweisen neu eingestuft (<area>/ROADMAP/competences/<gebiet>.md) -->",
      "",
      "## Entscheidungen",
      "",
      "<!-- Verweise auf decision-Tasks, nicht kopieren. -->",
      "",
      "## Notizen",
      "",
    },
  },
}

---The hint for the line `Cloud:` in `## Ziel und Abgrenzung` of a new plan: whether the undertaking touches access to
---the data through a server, and what is decided about it now. A learning plan and a project do not get it.
M.CLOUD_HINT =
  "<!-- Eine Zeile zum Serverzugriff (Regel APP-16): „Cloud: nicht berührt.“ oder „Cloud: <Nummern der Fragen>, <was festgelegt wird>; später teuer: <was>.“ -->"

---Make the generated overview block of a new project (the slot of the learning template): the marker pair with the
---project's id (`overview=<id>`, scope its slug, the name `projects --of` takes by default) around the overview of an
---empty project, so the first `projects --of=<id> --write=<file>` finds the block. Pure.
---@param id string
---@param slug string
---@param project { title: string, status: string, phase_order: string[], target?: string }
---@return string
local function overview_block(id, slug, project)
  local plan_view = require("tasks_nvim.plan_view")
  local start, finish = plan_view.block_markers(slug, { overview = id })
  local body = require("tasks_nvim.projects").overview(
    vim.tbl_extend("force", project, { id = id }),
    { plans = {}, open = {}, finished = {}, paths = {}, lang = "de" } -- the template is German
  )
  return start .. "\n" .. body .. finish
end

---@class Tasks.NewPlanOpts
---@field root? string
---@field reserved? table<string, true>   # A dry run of `tasks-ops/1`: ids earlier operations of the request take.
---@field pending_files? table<string, Tasks.PendingFile> # A dry run: plans and projects earlier operations would create.
---@field title string
---@field areas? string[]|string
---@field target? string          # A task id or a wikilink to it (`[[<slug>]]`, `[[<area>/<slug>]]`, a vault path).
---@field links? "plain"|"wikilink" # How an id `target` is written (default: `setup({ links })`, `$TASKS_LINKS`).
---@field link_resolver? Tasks.LinkResolver
---@field phases? string[]|string
---@field gate? string
---@field requires? string[]|string  # A path or project: the paths and projects it builds on (ids or wikilinks; a text is split at commas).
---@field requires_gate? string      # `soft` or `hard` (only with `requires`).
---@field release? string[]|string   # A plan or project: `<repo>@<major|minor|patch|vX.Y.Z>` entries (a text is split at commas).
---@field status? string
---@field summary? string
---@field slug? string
---@field web_links? string[]|string  # Web addresses for `links:` (http/https; a text is split at commas).
---@field tags? string[]|string     # `tags:` (a text is split at commas).
---@field icon? string            # `icon:`: an emoji, a file below `assets/` or a word (`model.icon_of`).
---@field cover? string           # `cover:`: a picture below `assets/`.
---@field today? string
---@field dry_run? boolean  # Name the plan the call would make and write nothing.
---@field project? string        # A plan or a path: the project it belongs to (an id or a wikilink).
---@field plan? string           # A path only: the plan it is part of (`tasks_nvim.path_plan`).
---@field phase? string          # A plan: its stage in the project. A path: its stage in its plan, or without one in its project.
---@field template? "learning"  # The body (and, for a plan without `phases`, the stages) of a learning plan or path.

---Create `<area>/ROADMAP/plans/<slug>.md` (never overwrites; a taken slug gets `-2`, `-3`, ...). Plans, open tasks and
---Backlog files share ONE id namespace per area: a finished plan lands in `Backlog/FEATURES` and would read as a
---finished task of that id, so a slug held by a task (file or folder), a finished item or another plan is taken.
---@param area string
---@param opts Tasks.NewPlanOpts
---@return { id: string, path: string, slug: string, renamed: boolean, ambiguous?: Tasks.NewAmbiguity }|nil result  # `renamed`: the slug asked for (or made of the title) was taken; `ambiguous`: the bare `[[slug]]` links the new plan made ambiguous (`wikilinks.new_ambiguity`)
---@return string|nil err
---@return table|nil info  # `{ code = "invalid_argument" }` for a project or stage that is wrong
local function new_impl(area, opts)
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  if not vault.has_area(root, area) then
    return nil, "unknown area: " .. tostring(area)
  end
  local title = type(opts.title) == "string" and vim.trim(fsio.clean(opts.title)) or ""
  if title == "" or title:find("[\r\n]") then
    return nil, "title must be one non-empty line"
  end
  local status = opts.status or "planning"
  if not M.is_status(status) or status == "done" then
    return nil,
      ("unknown plan status '%s' (expected planning, doing or parked)"):format(tostring(status))
  end
  local function list(value, what)
    if value == nil then
      return {}, nil
    end
    local out = {}
    local items = type(value) == "table" and value
      or vim.split(tostring(value), ",", { plain = true })
    for _, item in ipairs(items) do
      local t = vim.trim(tostring(item))
      if t ~= "" then
        if t:find("[,%[%]\"'#]") then
          return nil, what .. " item '" .. t .. "' must not contain , [ ] quotes or #"
        end
        out[#out + 1] = t
      end
    end
    return out, nil
  end
  local tags, tags_err = list(opts.tags, "tags")
  if not tags then
    return nil, tags_err, { code = "invalid_argument" }
  end
  local areas, aerr = list(opts.areas, "areas")
  if not areas then
    return nil, aerr
  end
  for _, a in ipairs(areas) do
    if not vault.valid_area(a) then
      return nil, "areas: invalid area name " .. a
    end
  end
  if opts.template ~= nil and not M.TEMPLATES[opts.template] then
    return nil,
      ("unknown template '%s' (expected learning)"):format(tostring(opts.template)),
      { code = "invalid_argument" }
  end
  local phases, perr = list(opts.phases, "phases")
  if not phases then
    return nil, perr
  end
  -- a learning plan proposes its stages; a path has none, and phases given win
  if
    opts.template == "learning"
    and #phases == 0
    and opts.kind ~= "path"
    and opts.kind ~= "project"
  then
    phases = vim.list_slice(M.LEARNING_PHASES, 1)
  end
  for _, p in ipairs(phases) do
    local serr, details = vault.slug_error("phase", p)
    if serr then
      return nil, serr, { code = "invalid_argument", details = details }
    end
  end
  -- the target as an id (a wikilink resolved), written as typed when it was a wikilink, else in the form `links`
  -- asks for (`tasks_nvim.wikilinks.render`), like `plan` / `after` of `new`
  local target_text
  -- One link index for the target and for the ambiguity of the new slug (it leaves the new id out either way).
  local link_resolver = opts.link_resolver
  if opts.target ~= nil then
    local raw = vim.trim(tostring(opts.target))
    link_resolver = link_resolver or wikilinks.resolver(root)
    local resolver = link_resolver
    local tid, terr = wikilinks.typed_id(raw, "target", resolver)
    if not tid then
      return nil, terr
    end
    target_text = wikilinks.is_wikilink(raw) and raw
      or wikilinks.render(tid, wikilinks.mode(opts), resolver)
  end
  if opts.gate ~= nil and opts.gate ~= "hard" then
    return nil, "gate must be `hard` or absent"
  end
  -- a project file is made the same way (`opts.kind = "project"`), a learning path too (`"path"`); a plan may name
  -- its project and its stage there, a path its project, its plan and a stage
  local file_kind = (opts.kind == "project" or opts.kind == "path") and opts.kind or "plan"
  if file_kind == "path" and (#phases > 0 or opts.gate ~= nil) then
    return nil,
      "a learning path has no stages of its own: no phases or gate (its order is the tree)",
      { code = "invalid_argument" }
  end
  if file_kind ~= "path" and opts.plan ~= nil then
    return nil, "only a learning path names the plan it is part of", { code = "invalid_argument" }
  end
  local project_text, phase_text, plan_text
  if file_kind == "path" and (opts.plan ~= nil or opts.phase ~= nil) then
    -- the plan a path prepares and the stage there, or the stage in its project (`tasks_nvim.path_plan`)
    link_resolver = link_resolver or wikilinks.resolver(root)
    local rel = {}
    for _, key in ipairs({ "plan", "project" }) do
      if opts[key] ~= nil then
        local raw = vim.trim(tostring(opts[key]))
        if raw:find("[\r\n]") then
          return nil, key .. " must be one line", { code = "invalid_argument" }
        end
        local id, id_err = wikilinks.typed_id(raw, key, link_resolver)
        if not id then
          return nil, id_err, { code = "invalid_argument" }
        end
        rel[key] = id
        if key == "plan" then
          plan_text = wikilinks.is_wikilink(raw) and raw
            or wikilinks.render(id, wikilinks.mode(opts), link_resolver)
        end
      end
    end
    if opts.phase ~= nil then
      local phase = vim.trim(tostring(opts.phase))
      local serr, details = vault.slug_error("phase", phase)
      if serr then
        return nil, serr, { code = "invalid_argument", details = details }
      end
      rel.phase, phase_text = phase, phase
    end
    local path_plan = require("tasks_nvim.path_plan")
    local look = path_plan.lookup(root)
    -- a dry run: a plan or project an earlier operation of the same request would create
    local function or_pending(kind)
      local on_disk = look[kind]
      look[kind] = function(id)
        local pending = opts.pending_files and opts.pending_files[id]
        return on_disk(id) or (pending and pending.kind == kind and pending or nil)
      end
    end
    or_pending("plan")
    or_pending("project")
    local problem = path_plan.problem(rel, look)
    if problem then
      return nil, problem.message, { code = "invalid_argument", problems = { problem } }
    end
  end
  if opts.project ~= nil or (opts.phase ~= nil and file_kind ~= "path") then
    if file_kind == "project" then
      return nil,
        "a project is not part of another project: no project or phase",
        { code = "invalid_argument" }
    end
    if opts.project == nil then
      return nil,
        "phase names a stage of a project: give the project, too",
        { code = "invalid_argument" }
    end
    local raw = vim.trim(tostring(opts.project))
    if raw:find("[\r\n]") then
      return nil, "project must be one line", { code = "invalid_argument" }
    end
    link_resolver = link_resolver or wikilinks.resolver(root)
    local pid, perr2 = wikilinks.typed_id(raw, "project", link_resolver)
    if not pid then
      return nil, perr2, { code = "invalid_argument" }
    end
    local project_file = require("tasks_nvim.projects").find(pid, { root = root })
    -- a dry run: a project an earlier `project_new` of the same request would create
    local pending = opts.pending_files and opts.pending_files[pid]
    if not project_file and pending and pending.kind == "project" then
      project_file = pending
    end
    if not project_file then
      return nil, "no such open project: " .. pid, { code = "invalid_argument" }
    end
    if opts.phase ~= nil and file_kind ~= "path" then
      local phase = vim.trim(tostring(opts.phase))
      local serr, details = vault.slug_error("phase", phase)
      if serr then
        return nil, serr, { code = "invalid_argument", details = details }
      end
      if
        #project_file.phase_order > 0 and not vim.tbl_contains(project_file.phase_order, phase)
      then
        return nil,
          ("phase '%s' is not in the phase_order of %s (%s)"):format(
            phase,
            pid,
            table.concat(project_file.phase_order, ", ")
          ),
          { code = "invalid_argument" }
      end
      phase_text = phase
    end
    project_text = wikilinks.is_wikilink(raw) and raw
      or wikilinks.render(pid, wikilinks.mode(opts), link_resolver)
  end
  -- what a path or project builds on (`tasks_nvim.requires`): known paths and projects only
  local requires_ids, requires_gate
  if opts.requires ~= nil or opts.requires_gate ~= nil then
    if file_kind == "plan" then
      return nil,
        "a plan has no requires or requires_gate: its order is its stages and the blocked_by of its tasks",
        { code = "invalid_argument" }
    end
    local req = require("tasks_nvim.requires")
    link_resolver = link_resolver or wikilinks.resolver(root)
    local ids, ierr = req.ids_of(opts.requires or {}, link_resolver)
    if not ids then
      return nil, ierr, { code = "invalid_argument" }
    end
    if opts.requires_gate ~= nil then
      local gerr
      requires_gate, gerr = req.gate_of(opts.requires_gate)
      if not requires_gate then
        return nil, gerr, { code = "invalid_argument" }
      end
    end
    if #ids > 0 then
      local idx = req.index({ root = root })
      local problems = {}
      for _, id in ipairs(ids) do
        -- a dry run: a path or project an earlier operation of the same request would create
        local pending = opts.pending_files and opts.pending_files[id]
        local known = idx.items[id]
          or (pending and (pending.kind == "path" or pending.kind == "project"))
        if not known then
          problems[#problems + 1] = {
            code = "requires-unknown",
            key = "requires",
            target = id,
            message = "requires " .. id .. ": no learning path or project of that id",
          }
        end
      end
      if #problems > 0 then
        return nil, problems[1].message, { code = "invalid_argument", problems = problems }
      end
      requires_ids = ids
    end
  end
  local release_list
  if opts.release ~= nil then
    if file_kind == "path" then
      return nil,
        "a learning path has no release: only a plan or a project names the release it is due for",
        { code = "invalid_argument" }
    end
    local entries, release_err = require("tasks_nvim.release").entries_of(opts.release)
    if not entries then
      return nil, release_err, { code = "invalid_argument" }
    end
    release_list = #entries > 0 and entries or nil
  end
  local dir_of = vault.file_kind_dir(file_kind)
  local function path_of(r, a, s)
    return vault.file_kind_path(file_kind, r, a, s)
  end
  local today = opts.today or model.today()
  if not model.is_date(today) then
    return nil, "today is not a date (YYYY-MM-DD): " .. tostring(today)
  end
  local base = opts.slug or require("tasks_nvim.mutate").slugify(title)
  local slug_err, slug_details = vault.slug_error("slug", base)
  if slug_err then
    return nil, slug_err, { code = "invalid_argument", details = slug_details }
  end
  if vault.is_reserved_name(base) then
    return nil, ("slug '%s' is a reserved Windows device name"):format(base)
  end
  if #base > M.MAX_SLUG then
    return nil, ("slug is longer than %d characters"):format(M.MAX_SLUG)
  end
  local web_links = {}
  if opts.web_links ~= nil then
    local given, lerr = require("tasks_nvim.mutate").link_list(opts.web_links)
    if not given then
      return nil, lerr, { code = "invalid_argument" }
    end
    web_links = given
  end
  local mutate = require("tasks_nvim.mutate")
  local icon, cover
  if opts.icon ~= nil then
    local ierr
    icon, ierr = mutate.icon_field(opts.icon)
    if icon == nil then
      return nil, ierr, { code = "invalid_argument" }
    end
  end
  if opts.cover ~= nil then
    local cerr
    cover, cerr = mutate.cover_field(opts.cover)
    if cover == nil then
      return nil, cerr, { code = "invalid_argument" }
    end
  end

  local pairs_ = { { "title", title }, { "status", status } }
  if file_kind == "project" and opts.template == "learning" then
    pairs_[#pairs_ + 1] = { "project_kind", "learning" }
  end
  if #areas > 0 then
    pairs_[#pairs_ + 1] = { "areas", areas }
  end
  if #tags > 0 then
    pairs_[#pairs_ + 1] = { "tags", tags }
  end
  if target_text then
    pairs_[#pairs_ + 1] = { "target", target_text }
  end
  if #phases > 0 then
    pairs_[#pairs_ + 1] = { "phase_order", phases }
  end
  if opts.gate then
    pairs_[#pairs_ + 1] = { "gate", opts.gate }
  end
  if project_text then
    pairs_[#pairs_ + 1] = { "project", project_text }
  end
  if plan_text then
    pairs_[#pairs_ + 1] = { "plan", plan_text }
  end
  if phase_text then
    pairs_[#pairs_ + 1] = { "phase", phase_text }
  end
  if requires_ids then
    pairs_[#pairs_ + 1] = { "requires", requires_ids }
  end
  if requires_gate then
    pairs_[#pairs_ + 1] = { "requires_gate", requires_gate }
  end
  if release_list then
    pairs_[#pairs_ + 1] = { "release", release_list }
  end
  if #web_links > 0 then
    pairs_[#pairs_ + 1] = { "links", web_links }
  end
  if icon then
    pairs_[#pairs_ + 1] = { "icon", icon }
  end
  if cover then
    pairs_[#pairs_ + 1] = { "cover", cover }
  end
  pairs_[#pairs_ + 1] = { "created", today }
  pairs_[#pairs_ + 1] = { "updated", today }
  local lead = opts.summary and (vim.trim(opts.summary) .. "\n\n") or ""
  local sections = opts.template == "learning" and M.TEMPLATES.learning[file_kind]
    or file_kind == "path" and {
      "## Warum",
      "",
      "<!-- Wozu dieser Lernpfad dient, und woran man merkt, dass man es kann. -->",
      "",
      "## Lernpunkte",
      "",
      '<!-- - [ ] Punkt {#schluessel}: [x] gelernt, [~] angeschaut, [-] entfaellt (mit "– Grund: ..."), [!] blockiert -->',
      "",
      "## Notizen",
      "",
    }
    or nil
  if not sections then
    sections = {
      "## Ziel und Abgrenzung",
      "",
      "<!-- Was dieses Vorhaben erreichen soll, und was nicht dazugehoert. -->",
      "",
      "## Definition of done",
      "",
      "<!-- Wann ist es fertig? -->",
      "",
      "## Entscheidungen",
      "",
      "<!-- Verweise auf decision-Tasks, nicht kopieren. -->",
      "",
      "## Notizen",
      "",
    }
    if file_kind == "plan" then
      table.insert(sections, 4, M.CLOUD_HINT)
    end
  end
  local body = "\n" .. lead .. table.concat(sections, "\n")
  local text, ferr = fm.update_text(body, pairs_, { create = true })
  if not text then
    return nil, "cannot build the plan file: " .. tostring(ferr)
  end

  if not opts.dry_run then
    local mkdir_ok, mkerr = fsio.mkdirp(dir_of(root, area))
    if not mkdir_ok then
      return nil, "cannot create " .. dir_of(root, area) .. ": " .. tostring(mkerr)
    end
  end
  local backlog_taken, berr = scan.backlog_slugs(area, { root = root })
  if not backlog_taken then
    return nil, berr
  end
  local n = 1
  while n < 1000 do
    local slug = n == 1 and base or (base .. "-" .. n)
    local path = path_of(root, area, slug)
    -- the learning template of a project carries its own overview block: it names the id this slug gives
    local file_text = text
    local slot = file_text:find(M.OVERVIEW_SLOT, 1, true)
    if slot then
      file_text = file_text:sub(1, slot - 1)
        .. overview_block(area .. "/" .. slug, slug, {
          title = title,
          status = status,
          phase_order = phases,
          target = target_text,
        })
        .. file_text:sub(slot + #M.OVERVIEW_SLOT)
    end
    -- plans, projects and tasks share one id namespace
    local held = backlog_taken[slug] ~= nil
      or fsio.is_file(vault.task_path(root, area, slug))
      or fsio.is_dir(vault.task_dir(root, area, slug))
      or vault.has_plan_or_project(root, area, slug)
      -- a folder of that name (the folder form of a plan or project, or a leftover) would hold a second file
      or fsio.is_dir(dir_of(root, area) .. "/" .. slug)
      or (opts.dry_run and (fsio.is_file(path) or fsio.is_dir(path)))
      -- a dry run: the ids earlier operations of the same request take (`tasks-ops/1`), as the real run has them
      or (opts.reserved ~= nil and opts.reserved[area .. "/" .. slug] ~= nil)
    if not held and opts.dry_run then
      return {
        id = area .. "/" .. slug,
        path = path,
        slug = slug,
        renamed = n > 1,
        phase_order = phases,
      },
        nil
    end
    if not held then
      local ok, err = fsio.create_exclusive(path, file_text)
      if ok then
        local id = area .. "/" .. slug
        -- The link index holds the plan files too: a slug another area has makes its `[[slug]]` links ambiguous.
        local resolver = link_resolver or wikilinks.resolver(root)
        return {
          id = id,
          path = path,
          slug = slug,
          renamed = n > 1,
          ambiguous = wikilinks.new_ambiguity(root, resolver, id, slug),
        },
          nil
      end
      if not fsio.is_exists(err) then
        return nil, "cannot create " .. path .. ": " .. tostring(err)
      end
    end
    n = n + 1
  end
  return nil, "no free file name for plan " .. base
end

---The keys `set` may change in a plan file or a project file.
---@type table<string, string[]>
M.SET_KEYS = {
  plan = {
    "title",
    "status",
    "areas",
    "target",
    "phase_order",
    "gate",
    "project",
    "phase",
    "links",
    "icon",
    "cover",
    "touches",
    "release",
    "milestone",
  },
  project = {
    "title",
    "status",
    "project_kind",
    "areas",
    "target",
    "phase_order",
    "gate",
    "links",
    "icon",
    "cover",
    "requires",
    "requires_gate",
    "includes",
    "release",
  },
  path = {
    "title",
    "status",
    "areas",
    "target",
    "project",
    "plan",
    "phase",
    "links",
    "icon",
    "cover",
    "tags",
    "requires",
    "requires_gate",
    "competence",
    "competence_target",
    "due",
  },
}

---The competences a `path_set` names (`competence`): a list or a text (`a/b,c/d`, also in brackets), each the id of
---a competence file of the vault (`tasks_nvim.competences`); nil and why for anything else.
---@param value any
---@param root string
---@return string[]|nil ids
---@return string|nil err
local function competence_list(value, root)
  local items = value
  if type(value) == "string" then
    items = vim.split((value:gsub("^%s*%[", ""):gsub("%]%s*$", "")), ",", { plain = true })
  end
  if type(items) ~= "table" then
    return nil, "competence must be a list of ids"
  end
  local known = require("tasks_nvim.competences").ids(root)
  local out = {}
  for _, item in ipairs(items) do
    local text = vim.trim(tostring(item))
    if text ~= "" then
      local a, sl, e = vault.parse_id(text)
      if not a or not sl or e then
        return nil, "competence: expected <area>/<slug>, got '" .. text .. "'"
      end
      if not known[text] then
        return nil,
          "competence "
            .. text
            .. ": no competence of that id (<area>/ROADMAP/competences/<slug>.md)"
      end
      if not vim.tbl_contains(out, text) then
        out[#out + 1] = text
      end
    end
  end
  return out, nil
end

---The finder of a kind of file: plans here, projects and paths in their own modules (required where used: they
---require this module).
---@param file_kind "plan"|"project"|"path"
---@return fun(id: string, opts?: table): Tasks.PlanFile|nil, string|nil
local function finder_of(file_kind)
  if file_kind == "project" then
    return require("tasks_nvim.projects").find
  elseif file_kind == "path" then
    return require("tasks_nvim.paths").find
  end
  return M.find
end

---Change the frontmatter of an open plan file or project file (`opts.kind = "project"`). `patch` maps a key of
---`SET_KEYS` to its new value; `nil`, `vim.NIL`, an empty text or an empty list removes the key (not `title` and
---`status`). A plan finishes with `close`, not by `status: done`. The file is judged as it would read afterwards: a
---fault the change brings (a bad status, a gate that is not `hard`, a phase without a project, a project that is none,
---a stage the project does not list) refuses it and nothing is written; a fault the file had already is not the
---change's. `opts.if_match` is the version tag the caller read.
---@param id string
---@param patch table<string, any>
---@param opts? { root?: string, today?: string, kind?: "plan"|"project", if_match?: string, dry_run?: boolean, link_resolver?: Tasks.LinkResolver }
---@return { id: string, path: string, etag_before: string, etag_after: string, changed: boolean, before: table<string, any> }|nil result
---@return string|nil err
---@return table|nil info  # `{ code = "not_found"|"invalid_argument"|"conflict", problems? }`
local function set_impl(id, patch, opts)
  opts = opts or {}
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  local file_kind = (opts.kind == "project" or opts.kind == "path") and opts.kind or "plan"
  local file, ferr = finder_of(file_kind)(id, { root = root, link_resolver = opts.link_resolver })
  if not file then
    return nil, ferr, { code = "not_found" }
  end
  local mutate = require("tasks_nvim.mutate")
  local allowed = {}
  for _, key in ipairs(M.SET_KEYS[file_kind]) do
    allowed[key] = true
  end
  local keys = vim.tbl_keys(patch)
  table.sort(keys)
  if #keys == 0 then
    return nil, "the patch is empty", { code = "invalid_argument" }
  end
  local resolver = opts.link_resolver or wikilinks.resolver(root)
  local pairs_ = {}
  for _, key in ipairs(keys) do
    if not allowed[key] then
      return nil,
        ("unknown field '%s' (settable: %s)"):format(
          tostring(key),
          table.concat(M.SET_KEYS[file_kind], ", ")
        ),
        { code = "invalid_argument" }
    end
    local value = patch[key]
    local remove = value == nil
      or value == vim.NIL
      or value == ""
      or (type(value) == "table" and next(value) == nil)
    if remove then
      if key == "title" or key == "status" then
        return nil, key .. " cannot be removed", { code = "invalid_argument" }
      end
      pairs_[#pairs_ + 1] = { key, mutate.REMOVE }
    elseif key == "areas" or key == "phase_order" or key == "tags" then
      local items = type(value) == "table" and value
        or vim.split(tostring(value), ",", { plain = true })
      local list = {}
      for _, item in ipairs(items) do
        local text = vim.trim(tostring(item))
        if text ~= "" then
          if text:find("[,%[%]\"'#\r\n]") then
            return nil,
              key .. " item '" .. text .. "' must not contain , [ ] quotes # or a line break",
              { code = "invalid_argument" }
          end
          if key == "phase_order" then
            local serr, details = vault.slug_error("phase", text)
            if serr then
              return nil, serr, { code = "invalid_argument", details = details }
            end
          end
          list[#list + 1] = text
        end
      end
      pairs_[#pairs_ + 1] = { key, list }
    elseif key == "links" then
      local list, lerr = mutate.link_list(value)
      if not list then
        return nil, lerr, { code = "invalid_argument" }
      end
      pairs_[#pairs_ + 1] = { key, list }
    elseif key == "touches" then
      local list, terr = require("tasks_nvim.touches").ids_of(value, resolver)
      if not list then
        return nil, terr, { code = "invalid_argument" }
      end
      pairs_[#pairs_ + 1] = { key, #list > 0 and list or mutate.REMOVE }
    elseif key == "release" then
      local list, release_err = require("tasks_nvim.release").entries_of(value)
      if not list then
        return nil, release_err, { code = "invalid_argument" }
      end
      pairs_[#pairs_ + 1] = { key, #list > 0 and list or mutate.REMOVE }
    elseif key == "requires" or key == "includes" then
      local list, lerr = require("tasks_nvim.requires").ids_of(value, resolver, key)
      if not list then
        return nil, lerr, { code = "invalid_argument" }
      end
      pairs_[#pairs_ + 1] = { key, #list > 0 and list or mutate.REMOVE }
    elseif key == "competence" then
      local list, cerr = competence_list(value, root)
      if not list then
        return nil, cerr, { code = "invalid_argument" }
      end
      pairs_[#pairs_ + 1] = { key, #list > 0 and list or mutate.REMOVE }
    elseif key == "competence_target" then
      if value == vim.NIL or value == mutate.REMOVE then
        pairs_[#pairs_ + 1] = { key, mutate.REMOVE }
      else
        local comp = require("tasks_nvim.competences")
        local target, terr
        if type(value) == "table" then
          local t, p = value.t, value.p
          for k in pairs(value) do
            if k ~= "t" and k ~= "p" then
              return nil, "competence_target takes t and p only", { code = "invalid_argument" }
            end
          end
          target, terr = comp.target_of(comp.render_target({ t = t, p = p }))
          if target and ((t ~= nil and target.t ~= t) or (p ~= nil and target.p ~= p)) then
            target, terr = nil, "competence_target: a stage is 0..8 in halves"
          end
        else
          target, terr = comp.target_of(value)
        end
        if not target then
          return nil, "competence_target: " .. tostring(terr), { code = "invalid_argument" }
        end
        pairs_[#pairs_ + 1] = { key, comp.render_target(target) }
      end
    elseif key == "requires_gate" then
      local gate, gerr = require("tasks_nvim.requires").gate_of(value)
      if not gate then
        return nil, gerr, { code = "invalid_argument" }
      end
      pairs_[#pairs_ + 1] = { key, gate }
    elseif key == "project_kind" then
      if not vim.tbl_contains(M.PROJECT_KINDS, value) then
        return nil, project_kind_error(value), { code = "invalid_argument" }
      end
      pairs_[#pairs_ + 1] = { key, value }
    elseif key == "icon" or key == "cover" then
      local stored, ierr = (key == "icon" and mutate.icon_field or mutate.cover_field)(value)
      if stored == nil then
        return nil, ierr, { code = "invalid_argument" }
      end
      pairs_[#pairs_ + 1] = { key, stored }
    else
      if type(value) ~= "string" then
        return nil, key .. " must be a text", { code = "invalid_argument" }
      end
      local text = vim.trim(value)
      if text:find("[\r\n]") then
        return nil, key .. " must be one line", { code = "invalid_argument" }
      end
      if key == "status" and text == "done" then
        return nil,
          "a plan or project is finished with close, not with status done",
          { code = "invalid_argument" }
      end
      if key == "project" or key == "plan" then
        local pid, perr = wikilinks.typed_id(text, key, resolver)
        if not pid then
          return nil, perr, { code = "invalid_argument" }
        end
        pairs_[#pairs_ + 1] = { key, wikilinks.is_wikilink(text) and text or pid }
      elseif key == "due" and not model.is_date(text) then
        return nil, "due must be a day, YYYY-MM-DD", { code = "invalid_argument" }
      elseif key == "phase" then
        local serr, details = vault.slug_error("phase", text)
        if serr then
          return nil, serr, { code = "invalid_argument", details = details }
        end
        pairs_[#pairs_ + 1] = { key, text }
      else
        pairs_[#pairs_ + 1] = { key, text }
      end
    end
  end

  -- the plan of a path and its stage there (or in its project), as they would be afterwards
  if file_kind == "path" and (patch.plan ~= nil or patch.phase ~= nil or patch.project ~= nil) then
    local rel = {
      plan = file.plan,
      plan_raw = file.plan_raw,
      project = file.project,
      project_raw = file.project_raw,
      phase = file.phase,
    }
    for _, kv in ipairs(pairs_) do
      local key, gone = kv[1], kv[2] == mutate.REMOVE
      if key == "phase" then
        rel.phase = not gone and kv[2] or nil
      elseif key == "plan" or key == "project" then
        rel[key] = not gone and wikilinks.typed_id(kv[2], key, resolver) or nil
        rel[key .. "_raw"] = not gone and kv[2] or nil
      end
    end
    local path_plan = require("tasks_nvim.path_plan")
    local look = path_plan.lookup(root)
    local problem = path_plan.problem(rel, look)
    -- a fault the file had already (its plan was finished before it, or is gone) is not the change's
    local old = problem and path_plan.problem(file, look)
    if problem and not (old and old.code == problem.code and old.target == problem.target) then
      return nil, problem.message, { code = "invalid_argument", problems = { problem } }
    end
  end

  -- the relation of a plan (or a path) to its project, as it would be afterwards
  if
    (file_kind == "plan" and (patch.project ~= nil or patch.phase ~= nil))
    or (file_kind == "path" and patch.project ~= nil)
  then
    local project_id, phase = file.project, file_kind == "plan" and file.phase or nil
    for _, kv in ipairs(pairs_) do
      if kv[1] == "project" then
        project_id = kv[2] ~= mutate.REMOVE and wikilinks.typed_id(kv[2], "project", resolver)
          or nil
      elseif kv[1] == "phase" and file_kind == "plan" then
        phase = kv[2] ~= mutate.REMOVE and kv[2] or nil
      end
    end
    local problem
    if phase and not project_id then
      problem = {
        code = "plan-phase-without-project",
        key = "phase",
        target = phase,
        message = "phase " .. phase .. " names a stage of a project, but the plan has no project",
      }
    elseif project_id then
      local project_file = require("tasks_nvim.projects").find(project_id, { root = root })
      if not project_file then
        problem = {
          code = "plan-project-unknown",
          key = "project",
          target = project_id,
          message = "no such open project: " .. project_id,
        }
      elseif
        phase
        and #project_file.phase_order > 0
        and not vim.tbl_contains(project_file.phase_order, phase)
      then
        problem = {
          code = "plan-project-phase",
          key = "phase",
          target = phase,
          message = ("phase '%s' is not in the phase_order of %s (%s)"):format(
            phase,
            project_id,
            table.concat(project_file.phase_order, ", ")
          ),
        }
      end
    end
    if problem then
      return nil, problem.message, { code = "invalid_argument", problems = { problem } }
    end
  end

  -- what a path or project builds on, as it would be afterwards: known ids, no circle through the file
  -- (a gate made hard may close a circle through the paths of a project, which inherit it)
  if patch.requires ~= nil or patch.requires_gate ~= nil then
    local after = vim.tbl_extend("force", {}, file)
    for _, kv in ipairs(pairs_) do
      if kv[1] == "requires" or kv[1] == "requires_gate" then
        after[kv[1]] = kv[2] ~= mutate.REMOVE and kv[2] or nil
      end
    end
    if after.requires and #after.requires > 0 then
      local req = require("tasks_nvim.requires")
      local problems = req.problems(after, req.index({ root = root }))
      if #problems > 0 then
        return nil, problems[1].message, { code = "invalid_argument", problems = problems }
      end
    end
  end

  -- the projects it is the overview of: projects of the vault, no circle
  for _, kv in ipairs(pairs_) do
    if kv[1] == "includes" and kv[2] ~= mutate.REMOVE then
      local includes = require("tasks_nvim.includes")
      local problems =
        includes.problems(file.id, kv[2] --[[@as string[] ]], includes.index({ root = root }))
      if #problems > 0 then
        return nil, problems[1].message, { code = "invalid_argument", problems = problems }
      end
    end
  end

  -- the other plans it plays into (`tasks_nvim.touches`): plans of the vault, open or finished, not itself, each once
  for _, kv in ipairs(pairs_) do
    if kv[1] == "touches" and kv[2] ~= mutate.REMOVE then
      -- a finished plan only: a finished task, project or path shares the Backlog but is no plan
      local finished = require("tasks_nvim.touches").finished_plan_lookup(root)
      local function is_plan(pid)
        return M.find(pid, { root = root }) ~= nil or finished(pid)
      end
      local problems = vim.tbl_map(function(p)
        return { code = p.code, key = "touches", target = p.target, message = p.message }
      end, require("tasks_nvim.touches").problems(kv[2], file.id, is_plan, true))
      if #problems > 0 then
        return nil, problems[1].message, { code = "invalid_argument", problems = problems }
      end
    end
  end

  local today = opts.today or model.today()
  local result = { id = file.id, path = file.path }
  local ok, werr, winfo = fsio.with_lock(file.path, function()
    local cur, rd_err = fsio.read(file.path)
    if not cur then
      return nil, "cannot read " .. file.path .. ": " .. tostring(rd_err)
    end
    local etag = fsio.etag(cur)
    result.etag_before = etag
    if opts.if_match ~= nil and opts.if_match ~= etag then
      return nil,
        ("%s is not the version the change was made on (it is %s, the change was made on %s)"):format(
          file.id,
          etag,
          tostring(opts.if_match)
        ),
        { code = "conflict", id = file.id, expected = opts.if_match, actual = etag }
    end
    local parsed = fm.parse(cur)
    local before = {}
    for _, kv in ipairs(pairs_) do
      local old = parsed and parsed.has_block and fm.get(parsed, kv[1]) or nil
      if old == nil and kv[1] == "competence_target" and parsed and parsed.has_block then
        -- a map the reader keeps as its line only (`{t: 4, p: 4}`)
        old = require("tasks_nvim.competences").raw_value(parsed, kv[1])
      end
      before[kv[1]] = old == nil and vim.NIL or old
    end
    result.before = before
    -- a key the reader keeps as its line only (a map, `competence_target: {t: 4, p: 4}`) is not rewritten by the
    -- frontmatter writer: its line goes first, the new value is written as a key of its own
    local base = cur
    for _, kv in ipairs(pairs_) do
      if kv[1] == "competence_target" and parsed and parsed.has_block then
        base = require("tasks_nvim.competences").drop_opaque(base, parsed, kv[1])
      end
    end
    local text, uerr = fm.update_text(base, pairs_)
    if not text then
      return nil,
        "cannot change " .. file.path .. ": " .. tostring(uerr),
        { code = "invalid_argument" }
    end
    if text ~= cur then
      text = fm.update_text(text, { { "updated", today } }) or text
      -- judged as it would read: only the faults the change brings are its own
      local after = M.parse(text, {
        path = file.path,
        area = file.area,
        slug = file.slug,
        kind = file_kind,
        folder = file.folder,
        link_resolver = resolver,
      })
      local known = {}
      for _, code in ipairs(file.error_codes) do
        known[code] = true
      end
      for i, code in ipairs(after.error_codes) do
        if not known[code] then
          return nil, after.errors[i], { code = "invalid_argument" }
        end
      end
    end
    result.etag_after = fsio.etag(text)
    result.changed = text ~= cur
    if opts.dry_run or not result.changed then
      return true
    end
    local wrote, wr_err = fsio.write_atomic(file.path, text)
    if not wrote then
      return nil, "cannot write " .. file.path .. ": " .. tostring(wr_err)
    end
    return true
  end)
  if not ok then
    return nil, werr, winfo
  end
  return result, nil
end

---Finish a plan or project in its folder form: the folder moves to `Backlog/FEATURES/<date>_<slug>/` with its assets,
---the file in it becomes `<date>_<slug>.md` with the finished text, then the README gets its row. A failing step puts
---the folder back as it was (old file name, old text).
---@param plan Tasks.PlanFile
---@param c { id: string, old_text: string, new_text: string, target: string, rel: string, readme_path: string, readme_old?: string, readme_new?: string, readme_row: string, readme_state: string }
---@return { id: string, from: string, to: string, readme: string }|nil result
---@return string|nil err
local function close_folder(plan, c)
  local mutate = require("tasks_nvim.mutate")
  local src_dir, target_dir = fsio.dirname(plan.path), fsio.dirname(c.target)
  local old_name = target_dir .. "/" .. plan.slug .. ".md"
  local changed_msg = plan.path
    .. " changed while it was being finished; nothing was changed, run it again"
  if fsio.read(plan.path) ~= c.old_text then
    return nil, changed_msg
  end
  local made, merr = fsio.mkdirp(fsio.dirname(target_dir))
  if not made then
    return nil, "cannot create " .. fsio.dirname(target_dir) .. ": " .. tostring(merr)
  end
  local moved, mverr = fsio.rename(src_dir, target_dir)
  if not moved then
    return nil, "cannot move " .. src_dir .. ": " .. tostring(mverr)
  end
  local created = false
  ---@param msg string
  local function back(msg)
    local stuck = {}
    if created then
      local gone, gerr = fsio.remove(c.target)
      if not gone then
        stuck[#stuck + 1] = c.target .. " (" .. tostring(gerr) .. ")"
      end
    end
    if not fsio.is_file(old_name) then
      local put, perr = fsio.create_exclusive(old_name, c.old_text)
      if not put then
        stuck[#stuck + 1] = old_name .. " (" .. tostring(perr) .. ")"
      end
    end
    local returned, rerr = fsio.rename(target_dir, src_dir)
    if not returned then
      stuck[#stuck + 1] = target_dir .. " (" .. tostring(rerr) .. ")"
    end
    if #stuck > 0 then
      msg = msg .. " (rollback incomplete: " .. table.concat(stuck, ", ") .. ")"
    end
    return nil, msg
  end
  if fsio.is_file(c.target) then
    return back("target exists: " .. c.target)
  end
  local wrote, werr = fsio.create_exclusive(c.target, c.new_text)
  if not wrote then
    return back("cannot create " .. c.target .. ": " .. tostring(werr))
  end
  created = true
  -- looked at once more right before the original goes: an edit made meanwhile would be dropped with it
  if fsio.read(old_name) ~= c.old_text then
    return back(changed_msg)
  end
  local removed, rm_err = fsio.remove(old_name)
  if not removed then
    return back("cannot remove " .. old_name .. ": " .. tostring(rm_err))
  end
  local readme_state = c.readme_state
  if c.readme_old and c.readme_new ~= c.readme_old then
    local ok, rwerr = mutate.readme_update(c.readme_path, "FEATURES", c.rel, c.readme_row)
    if not ok then
      return back("cannot write " .. c.readme_path .. ": " .. tostring(rwerr))
    end
  elseif not c.readme_old then
    local ok, rwerr =
      mutate.readme_create(c.readme_path, plan.area, "FEATURES", c.rel, c.readme_row)
    if not ok then
      return back("cannot write " .. c.readme_path .. ": " .. tostring(rwerr))
    end
    readme_state = "updated"
  end
  return { id = c.id, from = plan.path, to = c.target, readme = readme_state }, nil
end

---Finish a plan: `status: done`, moved to `Backlog/FEATURES/YYYY-MM-DD_<slug>.md`, a row in the Backlog README. The
---finished copy is created first and the plan file is not removed before it is written; a failing step puts back what
---THIS run changed (never a finished copy another run created: two closes of one plan may overlap, and the later
---one must not delete the earlier one's result). A finished copy a killed run left behind (same text) is resumed.
---A plan whose id is already held by an open task or a finished item is refused (one id namespace).
---`opts.kind = "project"` finishes a project file (`ROADMAP/projects/`) the same way.
---@param id string
---@param opts? { root?: string, date?: string, today?: string, checkpoint_dir?: string, kind?: "plan"|"project" }
---@return { id: string, from: string, to: string, readme: string }|nil result
---@return string|nil err
local function close_impl(id, opts)
  opts = opts or {}
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  -- a project file is finished the same way (`opts.kind = "project"`, see `tasks_nvim.projects.close`), a learning
  -- path too (`"path"`, `tasks_nvim.paths.close`)
  local file_kind = (opts.kind == "project" or opts.kind == "path") and opts.kind or "plan"
  local plan, ferr = finder_of(file_kind)(id, { root = root })
  if not plan then
    local finished = scan.find_done(id, { root = root })
    if finished then
      return { id = id, from = finished.path, to = finished.path, readme = "unchanged" }, nil
    end
    return nil, ferr
  end
  local today = opts.today or model.today()
  local date = opts.date or today
  if not (model.is_date(today) and model.is_date(date)) then
    return nil, "date must be YYYY-MM-DD"
  end
  local may, may_err, may_info = require("tasks_nvim.sync_guard").may_move(plan.path, id)
  if not may then
    return nil, may_err, may_info
  end
  local old_text, rd_err = fsio.read(plan.path)
  if not old_text then
    return nil, "cannot read " .. plan.path .. ": " .. tostring(rd_err)
  end
  -- `closed_kind` says what the finished file is: in the Backlog a plan or a project reads like a task otherwise
  local new_text, uerr = fm.update_text(old_text, {
    { "status", "done" },
    { "updated", today },
    { "closed_kind", file_kind },
  })
  if not new_text then
    return nil, "cannot update " .. plan.path .. ": " .. tostring(uerr)
  end
  local mutate = require("tasks_nvim.mutate")
  local stem = date .. "_" .. plan.slug
  -- the folder form goes as a folder, with its assets: `Backlog/FEATURES/<date>_<slug>/<date>_<slug>.md`
  local rel = plan.folder and (stem .. "/" .. stem .. ".md") or (stem .. ".md")
  local target = vault.backlog_dir(root, plan.area, "FEATURES") .. "/" .. rel
  -- The finished copy of an earlier, killed close (same text) is picked up; anything else at the target is not ours.
  local resume = false
  if plan.folder then
    local target_dir = fsio.dirname(target)
    if fsio.is_dir(target_dir) or fsio.is_file(target_dir) then
      return nil, "target folder exists: " .. target_dir
    end
  elseif fsio.is_file(target) and fsio.read(target) == new_text then
    resume = true
  elseif fsio.is_file(target) or fsio.is_dir(target) then
    return nil, "target exists: " .. target
  end
  -- One id namespace: the finished plan would read as a finished task of this id.
  local open_task = scan.find(id, { root = root })
  if open_task then
    return nil,
      ("an open task has the id %s (%s): rename it or the plan before finishing the plan"):format(
        id,
        open_task.path
      )
  end
  local held = scan.find_done(id, { root = root })
  if held and fsio.norm(held.path) ~= fsio.norm(target) then
    return nil,
      ("a finished item with the id %s already exists (%s): finishing the plan would make two"):format(
        id,
        held.path
      )
  end
  local readme_path = vault.backlog_readme(root, plan.area)
  local readme_old
  if fsio.is_file(readme_path) then
    local text, r_err = fsio.read(readme_path)
    if not text then
      return nil, "cannot read " .. readme_path .. ": " .. tostring(r_err)
    end
    readme_old = text
  end
  local readme_row = mutate.readme_row("FEATURES", rel, plan, date)
  local readme_new, readme_state = readme_old, "missing"
  if readme_old then
    local changed
    readme_new, changed = mutate.readme_add_row(readme_old, "FEATURES", rel, readme_row)
    readme_state = changed and "updated" or "unchanged"
  end
  if plan.folder then
    -- under the lock of the plan file (as `set` writes it); the lock file moves with the folder
    local res, ferr2, finfo = fsio.with_lock(plan.path, function()
      return close_folder(plan, {
        id = id,
        old_text = old_text,
        new_text = new_text,
        target = target,
        rel = rel,
        readme_path = readme_path,
        readme_old = readme_old,
        readme_new = readme_new,
        readme_row = readme_row,
        readme_state = readme_state,
      })
    end)
    if res then
      fsio.drop_moved_lock(fsio.dirname(target), vim.fs.basename(plan.path))
    end
    return res, ferr2, finfo
  end

  -- Only the finished copy is snapshotted: the README is written LAST and atomically, so a failing step never has a
  -- README of this run to put back (a restore would put the old README over the row another run added).
  local cp, cerr = checkpoint.create({ target }, { dir = opts.checkpoint_dir })
  if not cp then
    return nil, "cannot snapshot before moving: " .. tostring(cerr)
  end
  local created = false
  ---@param msg string
  ---@param extra? string  # More that could not be undone.
  local function fail(msg, extra)
    -- The snapshot noted `target` as "did not exist": a restore would delete a finished copy this run never created.
    -- Nor may it delete the ONLY holder of the plan text: another run that resumed on this run's copy has removed the
    -- plan file, and the copy is all that is left of the plan.
    if not created or (not fsio.is_file(plan.path) and fsio.read(target) == new_text) then
      checkpoint.forget(cp, target)
    end
    local _, restore_errors = checkpoint.restore(cp)
    checkpoint.discard(cp)
    local stuck = { extra }
    for _, e in ipairs(restore_errors) do
      stuck[#stuck + 1] = e.path
    end
    if #stuck > 0 then
      msg = msg .. " (rollback incomplete: " .. table.concat(stuck, ", ") .. ")"
    end
    return nil, msg
  end
  local made, merr = fsio.mkdirp(fsio.dirname(target))
  if not made then
    return fail("cannot create " .. fsio.dirname(target) .. ": " .. tostring(merr))
  end
  if not resume then
    local ok, werr = fsio.create_exclusive(target, new_text)
    if not ok then
      return fail("cannot create " .. target .. ": " .. tostring(werr))
    end
    created = true
  end
  -- The look and the removal under the lock of the plan file, as `set` writes it: without it a writer that has passed
  -- its own last look would rename its new text back after the original is gone (both report success).
  local took, terr, tinfo = fsio.with_lock(plan.path, function()
    if fsio.read(plan.path) ~= old_text then
      return nil,
        plan.path .. " changed while it was being finished; nothing was changed, run it again"
    end
    local removed, rm_err = fsio.remove(plan.path)
    if not removed and not fsio.is_file(plan.path) and fsio.read(target) == new_text then
      -- an overlapping close removed the plan file first and finished on this copy: carry on to the README
      removed = true
    end
    if not removed then
      return nil, "cannot remove " .. plan.path .. ": " .. tostring(rm_err)
    end
    return true
  end)
  if not took then
    local none, msg = fail(terr --[[@as string]])
    return none, msg, tinfo
  end
  if readme_old and readme_new ~= readme_old then
    -- under the lock and onto the README as it is NOW (another run may have added its row since it was read)
    local wrote, rwerr = mutate.readme_update(readme_path, "FEATURES", rel, readme_row)
    if not wrote then
      -- the plan file is gone and the finished copy is there: put the plan file back before the restore drops it
      local back, b_err = fsio.create_exclusive(plan.path, old_text)
      if not back and not fsio.is_file(plan.path) then
        -- the finished copy is now the only holder of the text: the restore must not delete it
        checkpoint.forget(cp, target)
        return fail(
          "cannot write " .. readme_path .. ": " .. tostring(rwerr),
          ("%s (cannot restore it: %s; the finished copy %s holds the text)"):format(
            plan.path,
            tostring(b_err),
            target
          )
        )
      end
      return fail("cannot write " .. readme_path .. ": " .. tostring(rwerr))
    end
  end
  if not readme_old then
    -- a new area has no Backlog index yet: this finish makes it, with the row
    local wrote, rwerr = mutate.readme_create(readme_path, plan.area, "FEATURES", rel, readme_row)
    if not wrote then
      -- as above: the plan file goes back before the restore drops the finished copy
      local back, b_err = fsio.create_exclusive(plan.path, old_text)
      if not back and not fsio.is_file(plan.path) then
        checkpoint.forget(cp, target)
        return fail(
          "cannot write " .. readme_path .. ": " .. tostring(rwerr),
          ("%s (cannot restore it: %s; the finished copy %s holds the text)"):format(
            plan.path,
            tostring(b_err),
            target
          )
        )
      end
      return fail("cannot write " .. readme_path .. ": " .. tostring(rwerr))
    end
    readme_state = "updated"
  end
  checkpoint.discard(cp)
  return { id = id, from = plan.path, to = target, readme = readme_state }, nil
end

-- ── the overview block of a project, after one of its paths or a project it includes changed ──

---Rewrite the generated blocks of the project files `ids` (`<!-- GENERATED:plan scope=... overview=<id> -->`): a path
---that came, changed or ended makes the table of its project old. Independent of `chain.marker_docs`: the file of the
---project is the one document that owns the block. A project that cannot be found (finished, or not named) is left
---out; a block that cannot be refreshed is a note, never an error: the change that caused it stays.
---@param ids table<string, boolean>
---@param root string
---@return string[] notes
local function refresh_overviews(ids, root)
  local notes = {}
  local list = vim.tbl_keys(ids)
  table.sort(list)
  for _, id in ipairs(list) do
    local file = require("tasks_nvim.projects").find(id, { root = root })
    if file and file.path then
      local res, err = require("tasks_nvim.plan_scope").refresh_document(file.path, root)
      if not res then
        notes[#notes + 1] = "the overview of " .. id .. " was not refreshed: " .. tostring(err)
      else
        for _, skipped in ipairs(res.skipped) do
          notes[#notes + 1] = ("the overview of %s: %s"):format(id, skipped.reason)
        end
      end
    end
  end
  return notes
end

---The project a path names, or nil (the path is not found: it was made, or finished, a moment ago).
---@param id string
---@param root string
---@return string|nil
local function project_of_path(id, root)
  local file = require("tasks_nvim.paths").find(id, { root = root })
  return file and file.project or nil
end

---@param res table|nil
---@param ids table<string, boolean>
---@param root string
---@param dry boolean|nil
---@param skip? string  # A project whose own block stays: only the overviews above it are renewed.
local function settle_overviews(res, ids, root, dry, skip)
  if not res or dry then
    return
  end
  -- the overview projects above them show the same figures
  local files = require("tasks_nvim.projects").all({ root = root }) or {}
  local includes = require("tasks_nvim.includes")
  if includes.any(files) then
    for _, id in ipairs(includes.above(includes.index({ root = root, projects = files }), ids)) do
      ids[id] = true
    end
  end
  ids[skip or ""] = nil
  local notes = refresh_overviews(ids, root)
  if #notes > 0 then
    res.notes = res.notes or {}
    vim.list_extend(res.notes, notes)
  end
end

---@param area string
---@param opts Tasks.NewPlanOpts
---@return table|nil result  # as `new_impl`; for a path of a project also `notes`: the overview block of the project could not be refreshed
---@return string|nil err
---@return table|nil info
function M.new(area, opts)
  local res, err, info = new_impl(area, opts)
  if res and opts and opts.kind == "path" and not opts.dry_run then
    local root = vault.root(opts)
    local project = root and project_of_path(res.id, root)
    if root and project then
      settle_overviews(res, { [project] = true }, root)
    end
  end
  return res, err, info
end

---@param id string
---@param patch table<string, any>
---@param opts? table
---@return table|nil result  # as `set_impl`; for a path also `notes` (see `new`)
---@return string|nil err
---@return table|nil info
function M.set(id, patch, opts)
  if opts and opts.kind == "project" and not opts.dry_run then
    local res, err, info = set_impl(id, patch, opts)
    local at = res and res.changed and vault.root(opts)
    if res and at then
      -- the row of the project in the overviews above it; its own table when what it includes changed
      local own = patch.includes ~= nil
      settle_overviews(res, { [id] = true }, at, false, not own and id or nil)
      if own then
        local text = fsio.read(res.path)
        res.etag_after = text and fsio.etag(text) or res.etag_after
      end
    end
    return res, err, info
  end
  local root = opts and opts.kind == "path" and not opts.dry_run and vault.root(opts) or nil
  local ids = {}
  if root then
    ids[project_of_path(id, root) or ""] = true
  end
  local res, err, info = set_impl(id, patch, opts)
  if root and res and res.changed then
    ids[project_of_path(id, root) or ""] = true
    ids[""] = nil
    settle_overviews(res, ids, root)
  end
  return res, err, info
end

---@param id string
---@param opts? table
---@return table|nil result  # as `close_impl`; for a path also `notes` (see `new`)
---@return string|nil err
---@return table|nil info
function M.close(id, opts)
  local root = opts and opts.kind == "path" and not opts.dry_run and vault.root(opts) or nil
  local project = root and project_of_path(id, root)
  local res, err, info = close_impl(id, opts)
  if res and opts and opts.kind == "project" and not opts.dry_run then
    local at = vault.root(opts)
    if at then
      settle_overviews(res, { [id] = true }, at)
    end
  end
  if root and res and project then
    settle_overviews(res, { [project] = true }, root)
  end
  return res, err, info
end

return M
