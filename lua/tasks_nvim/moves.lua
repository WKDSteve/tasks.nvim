---@module 'tasks_nvim.moves'
---@brief Moving a task to another area, or giving it another slug: what would break (`preview`) and the change (`move`).
---@description
--- A task id is `<area>/<slug>`, so moving a task changes its id, and every place that names the old id would point
--- nowhere afterwards: the `blocked_by` and `after` of other tasks, the `target` of a plan file, a `refs:` entry that
--- is the id, the `includes:` of a milestone, a generated block in a document. `preview` answers the question a front end has to ask first: can it
--- be done at all (the area exists, the slug is free there) and what would dangle (nothing is written).
---
--- `move` (stage 2) moves the file, or the folder of a folder task, rewrites the `blocked_by`, `after` and `refs` of
--- the tasks, the `target` of the plans and the `includes:` of the milestones that name the old id, regenerates the index of both areas and puts every
--- file back when a step fails (`rollback incomplete: <path>` names what could not be). A document that names the id
--- is not rewritten: its generated blocks are refreshed, a hand-written mention is told in `notes`.
---
--- Both kinds of change also follow what an id change can leave behind: the `point:` of tasks promoted out of this one,
--- the `-> <id>` arrows of the learning points of tasks and paths, and a `refs:` entry that is the file's path.
--- Finished tasks keep theirs.
---
--- A rename (`opts.new_slug`, `tasks rename`) is the same change within one area under another slug.
---
--- Not its job: `check` (which finds dangling ids after the fact), renaming a learning path.

local checkpoint = require("lib.nvim.checkpoint")
local fm = require("lib.nvim.markdown.frontmatter")

local done_flow = require("tasks_nvim.done_flow")
local fsio = require("tasks_nvim.fsio")
local index = require("tasks_nvim.index")
local lernbaum = require("tasks_nvim.lernbaum")
local model = require("tasks_nvim.model")
local mutate = require("tasks_nvim.mutate")
local paths = require("tasks_nvim.paths")
local plans = require("tasks_nvim.plans")
local relink = require("tasks_nvim.relink")
local scan = require("tasks_nvim.scan")
local vault = require("tasks_nvim.vault")
local wikilinks = require("tasks_nvim.wikilinks")

local M = {}

---@class Tasks.MoveReference
---@field kind "blocked_by"|"after"|"plan_target"|"refs"|"document"|"meeting"|"milestone"|"point"|"arrow"
---@field id? string        # The task, plan or meeting that names the old id.
---@field path? string      # For a document: the file.

---@class Tasks.MovePreview
---@field id string
---@field to_area string
---@field new_id string
---@field from string            # The task file now.
---@field to string              # Where it would be.
---@field folder boolean
---@field ok boolean             # No conflict: the move could be made.
---@field conflicts { code: string, message: string }[]
---@field references Tasks.MoveReference[]   # Places that name the old id and would dangle.
---@field notes string[]

---`body` of a file and what stands before it (the frontmatter block).
---@param text string
---@return string|nil head
---@return string|nil body
local function split_body(text)
  local parsed = fm.parse(text)
  if not parsed then
    return nil, nil
  end
  local body = parsed.body or ""
  return text:sub(1, #text - #body), body
end

---`text` with every arrow `-> old` of its learning points naming `new`; nil when it has none.
---@param text string
---@param old string
---@param new string
---@return string|nil
function M.rename_arrows(text, old, new)
  if not text:find(old, 1, true) then
    return nil
  end
  local head, body = split_body(text)
  if not head then
    return nil
  end
  local tree = lernbaum.parse(body)
  local hit = false
  for _, node in ipairs(tree.nodes) do
    if node.promoted == old then
      node.promoted, node.dirty, hit = new, true, true
    end
  end
  if not hit then
    return nil
  end
  return head .. lernbaum.render(tree)
end

---The path of a file below the vault.
---@param root string
---@param path string
---@return string
local function vault_relative(root, path)
  local prefix = fsio.norm(root) .. "/"
  local p = fsio.norm(path)
  return p:sub(1, #prefix) == prefix and p:sub(#prefix + 1) or p
end

---What moving `id` to `to_area` would do and break. With `new_slug` the task is renamed within its area.
---@param id string
---@param to_area string
---@param opts { root?: string, new_slug?: string, drafts?: table<string, Tasks.DraftTask> }  # `drafts`: a dry run's tasks that earlier `new` operations would create
---@return Tasks.MovePreview|nil preview
---@return string|nil err
---@return table|nil info   # `{ code = "not_found"|"invalid_argument" }`
function M.preview(id, to_area, opts)
  opts = opts or {}
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr, { code = "not_found" }
  end
  local task, ferr = require("tasks_nvim.mutate").find_open(id, root, opts.drafts)
  if not task then
    return nil, ferr, { code = "not_found" }
  end
  if type(to_area) ~= "string" or not vault.valid_area(to_area) then
    return nil, "invalid area name: " .. tostring(to_area), { code = "invalid_argument" }
  end
  if not vault.has_area(root, to_area) then
    return nil, "unknown area: " .. to_area, { code = "not_found" }
  end
  local slug = opts.new_slug
  if slug ~= nil then
    local serr = vault.slug_error("slug", slug)
    if serr then
      return nil, serr, { code = "invalid_argument" }
    end
    if vault.is_reserved_name(slug) then
      return nil,
        ("slug '%s' is a reserved Windows device name"):format(slug),
        { code = "invalid_argument" }
    end
    if to_area ~= task.area then
      return nil, "a rename stays in its area", { code = "invalid_argument" }
    end
    if slug == task.slug then
      return nil, id .. " has that slug already", { code = "invalid_argument" }
    end
  elseif to_area == task.area then
    return nil, id .. " is in that area already", { code = "invalid_argument" }
  else
    slug = task.slug
  end
  local new_id = to_area .. "/" .. slug
  ---@type Tasks.MovePreview
  local out = {
    id = id,
    to_area = to_area,
    new_id = new_id,
    from = task.path,
    to = task.folder and vault.folder_task_path(root, to_area, slug)
      or vault.task_path(root, to_area, slug),
    folder = task.folder,
    ok = true,
    conflicts = {},
    references = {},
    notes = {},
  }

  -- the slug must be free in the target area: ids of tasks, finished tasks and plans are one namespace there
  ---@param code string
  ---@param message string
  local function conflict(code, message)
    out.conflicts[#out.conflicts + 1] = { code = code, message = message }
  end
  local open_path = vault.resolve_task(root, to_area, slug)
  if open_path then
    conflict("slug-taken", ("%s is an open task already"):format(new_id))
  end
  local slugs, serr = scan.backlog_slugs(to_area, { root = root })
  if not slugs then
    return nil, tostring(serr), { code = "io" }
  end
  if slugs[slug] then
    conflict("slug-taken", ("%s is a finished task already"):format(new_id))
  end
  if plans.find(new_id, { root = root }) then
    conflict("slug-taken", ("%s is a plan already"):format(new_id))
  end
  if vault.resolve_meeting(root, to_area, slug) then
    conflict("slug-taken", ("%s is a meeting already"):format(new_id))
  end
  -- a contact keeps its place (nothing names a task from it): only its id is in the way
  if vault.resolve_contact(root, to_area, slug) then
    conflict("slug-taken", ("%s is a contact already"):format(new_id))
  end

  -- a rename: also a learning path or a milestone of that name
  if opts.new_slug and #out.conflicts == 0 and vault.has_plan_or_project(root, to_area, slug) then
    conflict(
      "slug-taken",
      ("%s is taken by a plan, project, path, milestone, meeting or contact"):format(new_id)
    )
  end

  -- who names the old id
  local all, scan_errors
  if opts.drafts then
    -- a dry run: the tasks earlier `new` operations would create name ids too
    local scanned, scope_err = require("tasks_nvim.plan_scope").scanned_with(root, opts.drafts)
    if scanned then
      all, scan_errors = scanned.all, scanned.errors
    else
      all, scan_errors = nil, scope_err
    end
  else
    all, scan_errors = scan.all({ root = root })
  end
  if not all then
    return nil, tostring(scan_errors), { code = "io" }
  end
  for _, t in ipairs(all) do
    if t.location == "roadmap" and t.id ~= id then
      if vim.tbl_contains(t.blocked_by or {}, id) then
        out.references[#out.references + 1] = { kind = "blocked_by", id = t.id }
      end
      if vim.tbl_contains(t.after or {}, id) then
        out.references[#out.references + 1] = { kind = "after", id = t.id }
      end
      local path_ref = vault_relative(root, task.path)
      if vim.tbl_contains(t.refs or {}, id) or vim.tbl_contains(t.refs or {}, path_ref) then
        out.references[#out.references + 1] = { kind = "refs", id = t.id }
      end
      if type(t.point) == "string" and t.point:sub(1, #id + 1) == id .. "#" then
        out.references[#out.references + 1] = { kind = "point", id = t.id }
      end
    end
  end
  local holders = {}
  for _, t in ipairs(all) do
    if t.location == "roadmap" and t.id ~= id then
      holders[#holders + 1] = { id = t.id, path = t.path }
    end
  end
  for _, p in ipairs(paths.all({ root = root }) or {}) do
    holders[#holders + 1] = { id = p.id, path = p.path }
  end
  for _, h in ipairs(holders) do
    local text = h.path and fsio.read(h.path)
    if text and M.rename_arrows(text, id, new_id) then
      out.references[#out.references + 1] = { kind = "arrow", id = h.id, path = h.path }
    end
  end
  local files = plans.all({ root = root }) or {}
  for _, file in ipairs(files) do
    if file.target == id then
      out.references[#out.references + 1] = { kind = "plan_target", id = file.id }
    end
  end
  -- a meeting names the task in `tasks:` or behind a follow-up (`-> <id>`)
  for _, m in ipairs(require("tasks_nvim.meetings").all({ root = root }) or {}) do
    local names = vim.tbl_contains(m.tasks, id)
    for _, f in ipairs(m.followups) do
      names = names or f.task == id
    end
    if names then
      out.references[#out.references + 1] = { kind = "meeting", id = m.id }
    end
  end
  -- a milestone names its members by id in `includes:`
  for _, ms in ipairs(require("tasks_nvim.milestones").all({ root = root }) or {}) do
    if vim.tbl_contains(ms.includes, id) then
      out.references[#out.references + 1] = { kind = "milestone", id = ms.id }
    end
  end
  for _, doc in ipairs(done_flow.marker_docs({ root = root })) do
    local text = fsio.read(doc)
    if text and text:find(id, 1, true) then
      out.references[#out.references + 1] = { kind = "document", path = doc }
    end
  end
  table.sort(out.references, function(a, b)
    if a.kind ~= b.kind then
      return a.kind < b.kind
    end
    return (a.id or a.path or "") < (b.id or b.path or "")
  end)

  -- what the task itself carries along
  if task.plan then
    for _, file in ipairs(files) do
      if file.id == task.plan and #file.areas > 0 and not vim.tbl_contains(file.areas, to_area) then
        out.notes[#out.notes + 1] = ("the plan %s does not list the area %s (check would warn)"):format(
          task.plan,
          to_area
        )
      end
    end
  end
  for _, t in ipairs(all) do
    if
      t.location ~= "roadmap"
      and type(t.point) == "string"
      and t.point:sub(1, #id + 1) == id .. "#"
    then
      out.notes[#out.notes + 1] = ("the finished task %s keeps its point: %s"):format(t.id, t.point)
    end
  end
  out.ok = #out.conflicts == 0
  return out, nil
end

---Replace `old` by `new` in a list of ids; nil when `old` is not in it.
---@param list string[]|nil
---@param old string
---@param new string
---@return string[]|nil
local function replaced(list, old, new)
  if not list or not vim.tbl_contains(list, old) then
    return nil
  end
  local out = {}
  for _, v in ipairs(list) do
    out[#out + 1] = v == old and new or v
  end
  return out
end

---Call an `fsio` function the way a rollback needs it: never raise.
---@param fn function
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

---The open task whose own file `path` is (`tasks/<slug>.md`, `tasks/<slug>/<slug>.md`), nil for any other file.
---@param root string
---@param path string
---@return string|nil
function M.task_of(root, path)
  local area, rest = tostring(vault_relative(root, path)):match("^([^/]+)/ROADMAP/tasks/(.+)%.md$")
  if not area then
    return nil
  end
  local folder, name = rest:match("^([^/]+)/([^/]+)$")
  if folder and folder ~= name then
    return nil
  end
  local slug = folder or rest
  return not slug:find("/", 1, true) and (area .. "/" .. slug) or nil
end

---@class Tasks.MoveOpts
---@field root? string
---@field today? string
---@field index? boolean           # Regenerate the index of both areas (default true).
---@field relink? boolean           # Let the relative links to the task follow it (default true; `tasks_nvim.relink`).
---@field if_match? string         # The `etag` of the task file the caller saw.
---@field defer_stale_refs? boolean   # The editor: a marker block recorded with `--stale=refs` stays as it is (no `git log`).
---@field checkpoint_dir? string
---@field new_slug? string         # Rename within the area (see the module header).
---@field by? string               # Who does it, for the claim check.
---@field force? boolean
---@field note? string

---Move the open task `id` to `to_area`: the file (or folder) goes to the other area under the same slug, `updated` is
---set, every task that names the old id in `blocked_by`, `after` or `refs` and every plan whose `target` it is names the
---new id. A failure puts every file back (`rollback incomplete: <path>` names what could not be).
---@param id string
---@param to_area string
---@param opts? Tasks.MoveOpts
---@return table|nil result  # `{ id, new_id, area, from_area, from, to, rewritten, notes, etag_before, etag_after,
---versions }`; `versions`: `{ id, before, after }` of each write to the file of another task, in the order they were made
---@return string|nil err
---@return table|nil info    # `{ code = "conflict"|"invalid_argument"|"not_found"|"io", ... }`
function M.move(id, to_area, opts)
  opts = opts or {}
  local report, err, info = M.preview(id, to_area, opts)
  if not report then
    return nil, err, info
  end
  if not report.ok then
    return nil, report.conflicts[1].message, { code = "invalid_argument" }
  end
  local root = vault.root(opts)
  ---@cast root string
  local today = opts.today or model.today()
  local task = scan.find(id, { root = root })
  if not task then
    return nil, "no such open task: " .. id, { code = "not_found" }
  end
  if fsio.is_link(task.path) then
    return nil, id .. " is a symbolic link: it is not moved", { code = "forbidden" }
  end
  local may, may_err, may_info = require("tasks_nvim.sync_guard").may_move(task.path, id)
  if not may then
    return nil, may_err, may_info
  end
  local free, gerr, ginfo = require("tasks_nvim.claims").guard(root, id, opts)
  if not free then
    return nil, gerr, ginfo
  end
  local old_text, rerr = fsio.read(task.path)
  if not old_text then
    return nil, "cannot read " .. task.path .. ": " .. tostring(rerr), { code = "io" }
  end
  local etag = fsio.etag(old_text)
  if opts.if_match ~= nil and opts.if_match ~= etag then
    return nil,
      ("%s changed since it was read (its version is %s, not %s)"):format(
        id,
        etag,
        tostring(opts.if_match)
      ),
      { code = "conflict", id = id, expected = opts.if_match, actual = etag }
  end
  local new_text, uerr = fm.update_text(old_text, { { "updated", today } })
  if not new_text then
    return nil, "cannot update " .. task.path .. ": " .. tostring(uerr), { code = "io" }
  end
  -- what moves, for the relative links (`tasks_nvim.relink`): the file's own name the same files from the other area
  local new_slug = opts.new_slug or task.slug
  local link_moves = task.folder
      and {
        {
          from = vault.task_dir(root, task.area, task.slug),
          to = vault.task_dir(root, to_area, new_slug),
        },
      }
    or { { from = task.path, to = report.to } }
  if task.folder and new_slug ~= task.slug then
    -- the file inside takes the new name too (a file move wins over its folder's)
    link_moves[#link_moves + 1] = { from = task.path, to = report.to }
  end
  if opts.relink ~= false then
    new_text =
      relink.rewrite(new_text, fsio.dirname(task.path), fsio.dirname(report.to), link_moves)
  end

  -- what has to be rewritten: one patch per task, the plans, and the files the snapshot holds
  local patches, order = {}, {}
  local plan_files, milestone_files, arrow_files = {}, {}, {}
  local rewritten = {}
  local tracked = {
    vault.index_path(root, task.area),
    vault.index_path(root, to_area),
  }
  if not task.folder then
    tracked[#tracked + 1] = report.to
  end
  local notes = vim.deepcopy(report.notes)
  -- the meetings that name the task: their new text, computed now and written with the rest
  local meeting_renames =
    require("tasks_nvim.meeting_write").renames_for_move(root, id, report.new_id, today)
  for _, mr in ipairs(meeting_renames) do
    tracked[#tracked + 1] = mr.path
    rewritten[#rewritten + 1] = { kind = "meeting", id = mr.id }
  end
  for _, ref in ipairs(report.references) do
    -- a meeting (`kind = "meeting"`) is written from `meeting_renames`
    if ref.kind == "plan_target" then
      local file = plans.find(ref.id, { root = root })
      if file then
        plan_files[#plan_files + 1] = file
        tracked[#tracked + 1] = file.path
        rewritten[#rewritten + 1] = { kind = ref.kind, id = ref.id }
      end
    elseif ref.kind == "milestone" then
      local ms = require("tasks_nvim.milestones").find(ref.id, { root = root })
      if ms then
        milestone_files[#milestone_files + 1] = ms
        tracked[#tracked + 1] = ms.path
        rewritten[#rewritten + 1] = { kind = ref.kind, id = ref.id }
      end
    elseif ref.kind == "document" then
      notes[#notes + 1] = "a document names "
        .. id
        .. " and is not rewritten: "
        .. tostring(ref.path)
    elseif ref.kind == "arrow" then
      arrow_files[#arrow_files + 1] = ref
      tracked[#tracked + 1] = ref.path
      rewritten[#rewritten + 1] = { kind = ref.kind, id = ref.id }
    elseif ref.kind ~= "meeting" then
      local other = scan.find(ref.id, { root = root })
      if other then
        if not patches[ref.id] then
          patches[ref.id] = { patch = {} }
          order[#order + 1] = ref.id
          tracked[#tracked + 1] = other.path
        end
        if ref.kind == "point" then
          patches[ref.id].patch.point = report.new_id .. other.point:sub(#id + 1)
          rewritten[#rewritten + 1] = { kind = ref.kind, id = ref.id }
        else
          local list = replaced(other[ref.kind], id, report.new_id)
          if ref.kind == "refs" then
            list = replaced(
              list or other.refs,
              vault_relative(root, task.path),
              vault_relative(root, report.to)
            ) or list
          end
          if list then
            patches[ref.id].patch[ref.kind] = list
            rewritten[#rewritten + 1] = { kind = ref.kind, id = ref.id }
          end
        end
      end
    end
  end

  local cp, cerr = checkpoint.create(tracked, { dir = opts.checkpoint_dir })
  if not cp then
    return nil, "cannot snapshot before moving: " .. tostring(cerr), { code = "io" }
  end

  local progress = { renamed = false, created = false, removed = false }
  local src_dir = task.folder and vault.task_dir(root, task.area, task.slug) or nil
  local dst_dir = task.folder and vault.task_dir(root, to_area, new_slug) or nil
  -- the task file as it lies in the moved folder before it takes the new name
  local moved_file = task.folder and (dst_dir .. "/" .. vim.fs.basename(task.path)) or nil

  -- the `etag`s of every write to another task's file: whoever holds the version before it can tell the write of this
  -- move from a change of somebody else
  local versions = {}
  local function wrote_task(other_id, before, after)
    if other_id and before and after and before ~= after then
      versions[#versions + 1] = { id = other_id, before = before, after = after }
    end
  end

  local function execute()
    local changed_msg = id .. " changed while it was being moved; nothing was changed, run it again"
    if task.folder then
      if fsio.is_dir(dst_dir) then
        return nil, dst_dir .. " exists"
      end
      local made, merr = fsio.mkdirp(fsio.dirname(dst_dir))
      if not made then
        return nil, "cannot create " .. fsio.dirname(dst_dir) .. ": " .. tostring(merr)
      end
      -- under the lock of the task file (see the plain task below); the lock file moves with the folder
      local took, terr, tinfo = fsio.with_lock(task.path, function()
        if fsio.read(task.path) ~= old_text then
          return nil, changed_msg
        end
        local ok, rn = fsio.rename(src_dir, dst_dir)
        if not ok then
          return nil, "cannot move " .. src_dir .. ": " .. tostring(rn)
        end
        progress.renamed = true
        return true
      end)
      if progress.renamed then
        fsio.drop_moved_lock(dst_dir, vim.fs.basename(task.path))
      end
      if not took then
        return nil, terr, tinfo
      end
      if new_slug ~= task.slug then
        local inner, ierr2 = fsio.rename(moved_file, report.to)
        if not inner then
          return nil, "cannot rename " .. moved_file .. ": " .. tostring(ierr2)
        end
        progress.inner = true
      end
      local wrote, werr = fsio.write_atomic(report.to, new_text)
      if not wrote then
        return nil, "cannot write " .. report.to .. ": " .. tostring(werr)
      end
    else
      local ok, cerr2 = fsio.create_exclusive(report.to, new_text)
      if not ok then
        return nil, "cannot create " .. report.to .. ": " .. tostring(cerr2)
      end
      progress.created = true
      -- The look and the removal under the lock of the task file, as `set` writes it: without it a writer that has
      -- passed its own last look would rename its new text back to the old place (both report success).
      local took, terr, tinfo = fsio.with_lock(task.path, function()
        if fsio.read(task.path) ~= old_text then
          return nil, changed_msg
        end
        local removed, rm = fsio.remove(task.path)
        if not removed then
          return nil, "cannot remove " .. task.path .. ": " .. tostring(rm)
        end
        return true
      end)
      if not took then
        return nil, terr, tinfo
      end
      progress.removed = true
    end
    for _, other_id in ipairs(order) do
      local entry = patches[other_id]
      if next(entry.patch) ~= nil then
        local r, serr, sinfo = mutate.set(
          other_id,
          entry.patch,
          { root = root, today = today, index = false, claims_guard = false }
        )
        if not r then
          return nil, "cannot rewrite " .. other_id .. ": " .. tostring(serr), sinfo
        end
        wrote_task(other_id, r.etag_before, r.etag_after)
      end
    end
    -- the target in the form it has (a bare `[[slug]]` still names the moved task and stays; an id or an
    -- `[[<area>/<slug>]]` names the old one and is written anew, in the form `links` asks for), like `set` does
    local resolver = wikilinks.resolver(root)
    local mode = wikilinks.mode()
    for _, file in ipairs(plan_files) do
      local wrote, werr = fsio.with_lock(file.path, function()
        local text = fsio.read(file.path)
        local parsed = text and fm.parse(text)
        local current = parsed and parsed.meta and parsed.meta.target
        local value = wikilinks.forms(current, mode, resolver)(report.new_id)
        return fsio.update_frontmatter(file.path, { { "target", value }, { "updated", today } })
      end)
      if not wrote then
        return nil, "cannot rewrite " .. file.path .. ": " .. tostring(werr)
      end
    end
    -- `includes:` of a milestone: the new id in the old one's place (judged like a `set`: the moved task exists)
    for _, ms in ipairs(milestone_files) do
      local list = replaced(ms.includes, id, report.new_id)
      if list then
        local r, serr, sinfo = require("tasks_nvim.milestones").set(
          ms.id,
          { includes = list },
          { root = root, today = today }
        )
        if not r then
          return nil, "cannot rewrite " .. ms.id .. ": " .. tostring(serr), sinfo
        end
      end
    end
    -- after the `set`s above, which rewrite some of these files
    for _, ref in ipairs(arrow_files) do
      local wrote, werr = fsio.with_lock(ref.path, function()
        local text = fsio.read(ref.path)
        local new = text and M.rename_arrows(text, id, report.new_id)
        if not new then
          return true
        end
        local done, derr = fsio.write_atomic(ref.path, new)
        if done then
          wrote_task(M.task_of(root, ref.path), fsio.etag(text), fsio.etag(new))
        end
        return done, derr
      end)
      if not wrote then
        return nil, "cannot rewrite " .. ref.path .. ": " .. tostring(werr)
      end
    end
    for _, mr in ipairs(meeting_renames) do
      local wrote, werr = fsio.with_lock(mr.path, function()
        if fsio.read(mr.path) ~= mr.old then
          return nil,
            mr.id .. " changed while the task was being moved; nothing was changed, run it again"
        end
        return fsio.write_atomic(mr.path, mr.new)
      end)
      if not wrote then
        return nil, "cannot rewrite " .. mr.id .. ": " .. tostring(werr)
      end
    end
    if opts.index ~= false then
      for _, area in ipairs({ task.area, to_area }) do
        local res, ierr = index.write_area(area, { root = root })
        if not res then
          return nil, "cannot regenerate the index of " .. area .. ": " .. tostring(ierr)
        end
      end
    end
    return true
  end

  local called, ok, xerr, xinfo = pcall(execute)
  if not called then
    ok, xerr, xinfo = nil, tostring(ok), nil
  end
  if not ok then
    local stuck = {}
    if progress.inner then
      local back, berr = attempt(fsio.rename, report.to, moved_file)
      if not back then
        stuck[#stuck + 1] = ("%s (cannot rename it back: %s)"):format(report.to, tostring(berr))
      end
    end
    if progress.renamed then
      local back, berr = attempt(fsio.rename, dst_dir, src_dir)
      if not back then
        stuck[#stuck + 1] = ("%s (cannot move it back to %s: %s)"):format(
          dst_dir,
          src_dir,
          tostring(berr)
        )
      else
        -- the moved file got `updated`: the original text again
        local w, werr = attempt(fsio.write_atomic, task.path, old_text)
        if not w then
          stuck[#stuck + 1] = ("%s (cannot restore it: %s)"):format(task.path, tostring(werr))
        end
      end
    end
    if progress.removed then
      local back, berr = attempt(fsio.create_exclusive, task.path, old_text)
      if not back and not fsio.is_file(task.path) then
        stuck[#stuck + 1] = ("%s (cannot restore it: %s; %s holds the text)"):format(
          task.path,
          tostring(berr),
          report.to
        )
        -- `report.to` is now the only holder of the text: the restore must not delete it
        checkpoint.forget(cp, report.to)
      end
    end
    local _, restore_errors = checkpoint.restore(cp)
    checkpoint.discard(cp)
    for _, e in ipairs(restore_errors) do
      stuck[#stuck + 1] = e.path
    end
    local msg = tostring(xerr)
    if #stuck > 0 then
      msg = msg .. " (rollback incomplete: " .. table.concat(stuck, ", ") .. ")"
    end
    -- the reason of the failing step keeps its code (`lock_stuck`, `conflict`, ...): the caller may act on it
    return nil, msg, xinfo or { code = "io" }
  end
  checkpoint.discard(cp)

  -- the claim follows the task (same holder and time), or it would lie under the old id as an orphan
  if not require("tasks_nvim.claims").rename(root, id, report.new_id) then
    notes[#notes + 1] = "the claim of " .. id .. " could not be moved to " .. report.new_id
  end

  -- the links of other files follow the task; `move_area` back (the inverse) takes them back
  local relinked
  if opts.relink ~= false then
    relinked = relink.follow(root, link_moves, { skip = { report.to } })
    for _, v in ipairs(relinked.versions) do
      wrote_task(M.task_of(root, v.path), v.before, v.after)
    end
    for _, e in ipairs(relinked.errors) do
      notes[#notes + 1] = "a link to the task was not moved along: " .. e
    end
  end
  local after = fsio.read(report.to)
  local _, refresh_notes =
    done_flow.refresh_marker_docs({ root = root, defer_stale_refs = opts.defer_stale_refs })
  for _, n in ipairs(refresh_notes or {}) do
    notes[#notes + 1] = n
  end
  return {
    id = id,
    new_id = report.new_id,
    area = to_area,
    from_area = task.area,
    from = task.path,
    to = report.to,
    folder = task.folder,
    rewritten = rewritten,
    relinked = relinked,
    notes = notes,
    etag_before = etag,
    etag_after = after and fsio.etag(after) or nil,
    versions = versions,
  },
    nil
end

return M
