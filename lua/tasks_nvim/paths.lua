---@module 'tasks_nvim.paths'
-- @scans-data: the folders it lists and the paths it names are task vaults, never the files of this plugin
---@brief Learning paths: one Markdown file per path under `<area>/ROADMAP/paths/`, a tree of learning points.
---@description
--- A learning path organises knowledge, where a plan organises work: it has no stages of its own and no member tasks, but a tree
--- of learning points in `## Lernpunkte` (`tasks_nvim.lernbaum`) and a progress over its leaves. Its file is
--- `<area>/ROADMAP/paths/<slug>.md`, or `paths/<slug>/<slug>.md` once something was attached to it (R14); the id
--- `<area>/<slug>` shares the namespace of the area with tasks, plans, projects and meetings.
---
--- Frontmatter (flat): `title`, `status` (`planning`, `doing`, `parked`, `done`), `areas`, `target`, `links`,
--- `project` (a path may hang in a project), `plan` and `phase` (it may be part of a plan, at one of its stages:
--- `tasks_nvim.path_plan`), `created`, `updated`. `phase_order` and `gate` are a fault (`path-no-stages`). The file is read and written by `tasks_nvim.plans` (`kind = "path"`); a path is finished
--- by hand with `close` like a plan (moved to `Backlog/FEATURES/` with `closed_kind: path`).
---
--- Not its job: promoting a point to a task, the contract documents, the views.

local fm = require("lib.nvim.markdown.frontmatter")
local fsio = require("tasks_nvim.fsio")
local lernbaum = require("tasks_nvim.lernbaum")
local lernlevel = require("tasks_nvim.lernlevel")
local model = require("tasks_nvim.model")
local plans = require("tasks_nvim.plans")
local vault = require("tasks_nvim.vault")
local wikilinks = require("tasks_nvim.wikilinks")

local M = {}

---@type string[]
M.STATUSES = plans.STATUSES

---The `xp:` of the tasks the arrows of a tree name (open, else finished; `false` for one without XP or not found).
---@param tree Tasks.LernTree
---@param root string
---@return table<string, integer|false>
function M.task_xp(tree, root)
  local scan = require("tasks_nvim.scan")
  local out = {}
  for _, id in ipairs(lernbaum.promoted_ids(tree)) do
    local t = scan.find(id, { root = root }) or scan.find_done(id, { root = root })
    out[id] = (t and t.xp) or false
  end
  return out
end

---The tree of the section `## Lernpunkte` of a task file (a point promoted from a path brings its subtree there), with
---the XP of the tasks its arrows name, as a path's tree has them.
---@param text string  The whole file.
---@param root string
---@return Tasks.LernTree
function M.task_file_tree(text, root)
  local parsed = fm.parse(text)
  local tree = lernbaum.parse(parsed and parsed.body or "")
  lernbaum.set_task_xp(tree, M.task_xp(tree, root))
  return tree
end

---Give a path file the XP of its promoted tasks and evaluate its levels (`level_state`). Without a root (a file read
---on its own) only the points' own XP count.
---@param f Tasks.PlanFile
---@param root? string
---@return Tasks.PlanFile
function M.with_xp(f, root)
  if f.tree and root then
    lernbaum.set_task_xp(f.tree, M.task_xp(f.tree, root))
  end
  if f.tree and f.levels then
    f.level_state = lernlevel.evaluate(f.levels, f.tree)
  end
  return f
end

---Read one path file from disk (always returns a file; a broken one carries `errors`; the tree is in `tree`, the
---levels in `levels` and `level_state`). `ctx.root` gives the promoted points the XP of their tasks.
---@param path string
---@param ctx { area: string, slug?: string, location?: "roadmap"|"backlog", folder?: boolean, link_resolver?: Tasks.LinkResolver, root?: string }
---@return Tasks.PlanFile
function M.from_file(path, ctx)
  local root = ctx.root
  local c = vim.tbl_extend("force", { kind = "path" }, ctx)
  c.root = nil
  return M.with_xp(plans.from_file(path, c), root)
end

---The open paths of an area (`ROADMAP/paths/<slug>.md` and `ROADMAP/paths/<slug>/<slug>.md`), by slug.
---@param area string
---@param opts? { root?: string, link_resolver?: Tasks.LinkResolver, shared?: boolean }  # `shared`: only to be read (`plans.parse`).
---@return Tasks.PlanFile[]|nil paths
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
  local dir = vault.paths_dir(root, area)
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
    out[#out + 1] = M.from_file(e.path, {
      area = area,
      slug = e.slug,
      folder = e.folder,
      link_resolver = resolver,
      root = root,
      shared = opts.shared,
    })
  end
  return out, {}
end

---Every open path of the vault, areas in name order.
---@param opts? { root?: string, link_resolver?: Tasks.LinkResolver, shared?: boolean }  # `shared`: only to be read (`plans.parse`).
---@return Tasks.PlanFile[]|nil paths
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
    for _, p in
      ipairs(M.area(a.name, { root = root, link_resolver = resolver, shared = opts.shared }) or {})
    do
      out[#out + 1] = p
    end
  end
  return out, nil
end

---An open path by id.
---@param id string
---@param opts? { root?: string, link_resolver?: Tasks.LinkResolver, shared?: boolean }  # `shared`: only to be read (`plans.parse`).
---@return Tasks.PlanFile|nil path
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
  -- not an area, or one spelled in another case: the same refusal as `plans.find`
  if not vault.has_area(root, area) then
    return nil, "no such open path: " .. id
  end
  local escape = vault.leaves(root, vault.paths_dir(root, area))
  if escape then
    return nil, "no such open path: " .. id
  end
  local path, folder = vault.resolve_plan(root, "path", area, slug)
  if not path then
    return nil, folder --[[@as string]]
  end
  return M.from_file(path, {
    area = area,
    slug = slug,
    folder = folder == true,
    link_resolver = opts.link_resolver or wikilinks.resolver(root),
    shared = opts.shared,
    root = root,
  }),
    nil
end

---Make a path file (`plans.new` with `kind = "path"`): `opts` as there, without `phases` and `gate`, with `plan`
---(`tasks_nvim.path_plan`).
---@param area string
---@param opts Tasks.NewPlanOpts
---@return { id: string, path: string, slug: string, renamed: boolean }|nil result
---@return string|nil err
---@return table|nil info
function M.new(area, opts)
  return plans.new(area, vim.tbl_extend("force", opts or {}, { kind = "path" }))
end

---Change the frontmatter of an open path (`plans.set` with `kind = "path"`; keys: `plans.SET_KEYS.path`).
---@param id string
---@param patch table<string, any>
---@param opts? table
---@return table|nil result
---@return string|nil err
---@return table|nil info
function M.set(id, patch, opts)
  return plans.set(id, patch, vim.tbl_extend("force", opts or {}, { kind = "path" }))
end

---Finish a path by hand: moved to `Backlog/FEATURES/<date>_<slug>.md` (`closed_kind: path`), a row in the README.
---Starts the routines that waited for the path (`routine_after.settle`: `routines_started`, `notes`). A path that waits
---for what it `requires` (`tasks_nvim.requires`) is refused under `requires_gate: hard` (`invalid_argument` with
---`waiting_on`); under the soft gate it is finished with a note first in `notes`.
---@param id string
---@param opts? table
---@return { id: string, from: string, to: string, readme: string, routines_started?: table[], notes?: string[] }|nil result
---@return string|nil err
---@return table|nil info
---Whether an open path may be finished now, by what it builds on (`requires`, `tasks_nvim.requires`, its own and the
---hard ones of its project): under `requires_gate: hard` a requirement not finished yet refuses it (an error and `{ code = "invalid_argument",
---waiting_on }`); under the soft gate it may, with a note. Nothing to say: all nil.
---@param file Tasks.PlanFile
---@param root? string
---@return string|nil err
---@return table|nil info
---@return string|nil note
function M.close_gate(file, root)
  -- its own requirements, or those of its project (a `requires` of a project holds for its paths)
  if not ((file.requires and #file.requires > 0) or file.project) then
    return nil
  end
  local req = require("tasks_nvim.requires")
  local st = req.state(file, req.index({ root = root }))
  if st and st.held then
    return ("%s %s (requires_gate: hard): finish that first"):format(file.id, req.waiting_text(st)),
      { code = "invalid_argument", waiting_on = st.waiting_on, waiting = st.waiting }
  elseif st and #st.open_soft > 0 then
    return nil,
      nil,
      ("%s is finished before %s it builds on"):format(file.id, table.concat(st.open_soft, ", "))
  end
  return nil
end

function M.close(id, opts)
  opts = opts or {}
  -- what the path builds on: a hard gate keeps it open, a soft one says so
  local wait_note
  local open_file = M.find(id, { root = opts.root })
  if open_file then
    local gerr, ginfo, note = M.close_gate(open_file, opts.root)
    if gerr then
      return nil, gerr, ginfo
    end
    wait_note = note
  end
  local res, err, info = plans.close(id, vim.tbl_extend("force", opts, { kind = "path" }))
  -- the routines that waited for the path (`repeat_after`), now that it is in the Backlog
  if res and not opts.dry_run and res.from ~= res.to then
    local ran, started, notes = pcall(
      require("tasks_nvim.routine_after").settle,
      { root = opts.root, today = opts.today, index = opts.index, ids = { id } }
    )
    if ran then
      res.routines_started, res.notes = started, notes
    end
  end
  if res and wait_note then
    res.notes = res.notes or {}
    table.insert(res.notes, 1, wait_note)
  end
  return res, err, info
end

---The learning tree of an open path, or else of the section `## Lernpunkte` of an open task (what a point promoted from
---a path brings along); nil when neither exists.
---@param id string
---@param opts? { root?: string }
---@return Tasks.LernTree|nil
function M.tree_of(id, opts)
  local root = vault.root(opts)
  if not root then
    return nil
  end
  local file = M.find(id, { root = root })
  if file then
    return file.tree
  end
  local task = require("tasks_nvim.mutate").find_open(id, root)
  local text = task and fsio.read(task.path)
  return text and M.task_file_tree(text, root) or nil
end

---Change the body of an open path under the lock of its file, every byte before the body (the frontmatter) as it was
---and `updated` set when the text changed. `change(body)` gives the new body, or nil with an error and its info.
---@param id string
---With `opts.task_ok` an open task is edited the same way when no path has the id: the section `## Lernpunkte` of a
---task is a tree like a path's (a promoted point brings its subtree there).
---@param opts { root?: string, today?: string, if_match?: string, dry_run?: boolean, task_ok?: boolean }
---@param change fun(body: string, result: table): string|nil, string|nil, table|nil
---@param after? fun(result: table): boolean|nil, string|nil, table|nil  # A second write that belongs to this one: called under the lock once the text is on disk (also when it did not change), never in a dry run. When it fails the old text comes back.
---@return table|nil result  # `id`, `path`, `etag_before`, `etag_after`, `changed` and what `change` put in it.
---@return string|nil err
---@return table|nil info
local function edit_body(id, opts, change, after)
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  local file, ferr = M.find(id, { root = root })
  if not file and opts.task_ok == true then
    local task = require("tasks_nvim.mutate").find_open(id, root)
    if task then
      file = { id = task.id, path = task.path }
    else
      ferr = "no open learning path or task: " .. tostring(id)
    end
  end
  if not file then
    return nil, ferr, { code = "not_found" }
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
    if not (parsed and parsed.has_block) then
      return nil, file.path .. " has no readable frontmatter", { code = "invalid_argument" }
    end
    -- the body is the end of the text: what lies before it (the frontmatter) stays byte for byte
    local body = parsed.body or ""
    -- (`sub(-0)` would be the whole text: an empty body is placed at the end)
    if #body > 0 and cur:sub(-#body) ~= body then
      return nil, "cannot place the body of " .. file.path, { code = "invalid_argument" }
    end
    local head = cur:sub(1, #cur - #body)
    local new_body, cerr, cinfo = change(body, result)
    if not new_body then
      return nil, cerr, cinfo
    end
    local text = head .. new_body
    if text ~= cur then
      text = fm.update_text(text, { { "updated", today } }) or text
    end
    result.etag_after = fsio.etag(text)
    result.changed = text ~= cur
    if opts.dry_run then
      return true
    end
    if result.changed then
      local wrote, wr_err = fsio.write_atomic(file.path, text)
      if not wrote then
        return nil, "cannot write " .. file.path .. ": " .. tostring(wr_err)
      end
    end
    if after then
      -- a raise must not leave the first write alone either
      local ran, done, aerr, ainfo = pcall(after, result)
      if not ran then
        done, aerr, ainfo = nil, tostring(done), nil
      end
      if not done then
        if result.changed then
          local back, back_err = fsio.write_atomic(file.path, cur)
          if not back then
            aerr = ("%s; and %s keeps the change made for it (cannot write it back: %s)"):format(
              tostring(aerr),
              file.id,
              tostring(back_err)
            )
          end
        end
        return nil, aerr, ainfo
      end
    end
    return true
  end)
  if not ok then
    return nil, werr, winfo
  end
  return result, nil
end

---Name a learning point of an open path by its key for something that is written elsewhere (a calendar entry), and give
---the point one first when it has none (`promote.free_key`, from its text). `write(path_ref, dry_run)` makes the other
---write with `<area>/<slug>#<key>`. All of it happens under the lock of the path file, in this order: the point is looked
---up, `write` is asked as a dry run, the key is written, `write` writes. So nothing changes when either of the two would be
---refused, and a `write` that fails after all takes the key back.
---@param id string
---@param ref string|integer  # A key, or the position of the point.
---@param opts { root?: string, today?: string, if_match?: string, dry_run?: boolean }
---@param write fun(path_ref: string, dry_run: boolean): boolean|nil, string|nil, table|nil
---@return { id: string, path: string, key: string, line: integer, etag_before: string, etag_after: string, changed: boolean }|nil result
---@return string|nil err
---@return table|nil info
function M.link_point(id, ref, opts, write)
  local path_ref
  return edit_body(id, opts, function(body, result)
    local function bad(msg)
      return nil, msg, { code = "invalid_argument" }
    end
    local tree = lernbaum.parse(body)
    local node = lernbaum.node(tree, ref)
    if not node then
      local shown = type(ref) == "number" and ("#" .. ref) or tostring(ref)
      return nil, ("no learning point %s in %s"):format(shown, id), { code = "not_found" }
    end
    local new_body = body
    if node.key then
      if tree.by_key[node.key] ~= node then
        return bad(
          ("the key {#%s} on line %d of the body of %s names no point alone: mend it first"):format(
            node.key,
            node.line,
            id
          )
        )
      end
    else
      local promote = require("tasks_nvim.promote")
      node.key = promote.free_key(tree, promote.plain_label(node.label))
      node.dirty = true
      new_body = lernbaum.render(tree)
      local written = lernbaum.parse(new_body).by_key[node.key]
      if not written or written.line ~= node.line then
        return bad(("the line of the learning point cannot take a key: %s"):format(node.label))
      end
    end
    result.key, result.line = node.key, node.line
    path_ref = result.id .. "#" .. node.key
    local fine, err, info = write(path_ref, true)
    if not fine then
      return nil, err, info
    end
    return new_body
  end, function()
    return write(path_ref, false)
  end)
end

---Write the schedule of an open path (`## Zeitplan`, `tasks_nvim.path_schedule`) from its tree: the points with
---`{h=…}`, under the lock of the file, every other byte as it was. Refused for a path without hours or without the
---section (`invalid_argument`).
---@param id string
---@param opts? { root?: string, today?: string, if_match?: string, dry_run?: boolean }
---@return { id: string, path: string, etag_before: string, etag_after: string, changed: boolean, rows: integer }|nil result
---@return string|nil err
---@return table|nil info
function M.write_schedule(id, opts)
  local sched = require("tasks_nvim.path_schedule")
  return edit_body(id, opts or {}, function(body, result)
    local rows = sched.rows(lernbaum.parse(body))
    local lines = sched.render(rows)
    if not lines then
      return nil,
        "no point carries {h=…}: nothing to put in ## Zeitplan",
        { code = "invalid_argument" }
    end
    result.rows = #rows
    local new, perr = sched.place(body, lines)
    if not new then
      return nil, perr, { code = "invalid_argument" }
    end
    return new
  end)
end

---Change one learning point of an open path: its state and reason (`lernbaum.set_state`), its XP (`opts.xp`,
---`lernbaum.set_xp`; `""` removes it) and/or its note (`opts.note`, `lernbaum.set_note`; an empty text removes it),
---under the lock of the file, every other byte as it was. `ref` is a key (`syntax`, `#syntax`) or a position (`#3`).
---`state` may be nil when a note or XP is given. `opts.if_match` is the version tag the caller read.
---@param id string
---@param ref string|integer
---@param state? string
---@param reason? string
---@param opts? { root?: string, today?: string, if_match?: string, dry_run?: boolean, note?: string, result?: string, xp?: integer|string, h?: string, done_h?: string, ack?: boolean }
---`opts.result` writes the `**Ergebnis:**` of an exercise block before the state is set (`lernbaum.set_result`).
---A changed state starts the routines that waited for a point of the path (`routines_started`, `notes`).
---@return { id: string, path: string, etag_before: string, etag_after: string, changed: boolean, node: { line: integer, key?: string, state: string, xp?: integer }, progress: Tasks.LernProgress, routines_started?: table[], notes?: string[] }|nil result
---@return string|nil err
---@return table|nil info  # `{ code = "not_found"|"invalid_argument"|"conflict" }`
function M.point(id, ref, state, reason, opts)
  opts = opts or {}
  -- a point of an open task's own `## Lernpunkte` is written like one of a path
  local edit_opts = vim.tbl_extend("force", opts, { task_ok = true })
  local res, err, info = edit_body(id, edit_opts, function(body, result)
    local tree = lernbaum.parse(body)
    if
      state == nil
      and opts.note == nil
      and opts.xp == nil
      and opts.result == nil
      and opts.h == nil
      and opts.done_h == nil
    then
      return nil,
        "nothing to change: give a state, a note, a result, xp or hours",
        { code = "invalid_argument" }
    end
    -- a point on or under `{safety}` is closed only by someone who says they read the warning
    local danger = (state == "learned" or state == "seen") and lernbaum.node(tree, ref)
    danger = danger and danger.safety_eff
    if danger and opts.ack ~= true then
      return nil, lernbaum.safety_message(danger), { code = "invalid_argument" }
    end
    local node, serr
    -- the result goes in first: one call may write it and tick the point off
    if opts.result ~= nil then
      node, serr = lernbaum.set_result(tree, ref, opts.result)
      if not node then
        return nil, serr, { code = "invalid_argument" }
      end
    end
    if state ~= nil then
      node, serr = lernbaum.set_state(tree, ref, state, reason)
      if not node then
        return nil, serr, { code = "invalid_argument" }
      end
    end
    if opts.xp ~= nil then
      node, serr = lernbaum.set_xp(tree, ref, opts.xp)
      if not node then
        return nil, serr, { code = "invalid_argument" }
      end
    end
    if opts.h ~= nil or opts.done_h ~= nil then
      node, serr = lernbaum.set_hours(tree, ref, opts.h, opts.done_h)
      if not node then
        return nil, serr, { code = "invalid_argument" }
      end
    end
    if opts.note ~= nil then
      node, serr = lernbaum.set_note(tree, ref, opts.note)
      if not node then
        return nil, serr, { code = "invalid_argument" }
      end
    end
    result.node = { line = node.line, key = node.key, state = node.state, xp = node.xp_own }
    result.progress = tree.progress
    -- a generated `## Zeitplan` follows the point it was made from
    return require("tasks_nvim.path_schedule").refresh(lernbaum.render(tree))
  end)
  -- a point (or the stage above it) may be what a routine waits for (`repeat_after: <path>#<key>`)
  if res and res.changed and state ~= nil and not opts.dry_run then
    local ran, started, notes = pcall(
      require("tasks_nvim.routine_after").settle,
      { root = opts.root, today = opts.today, index = opts.index, ids = { res.id } }
    )
    if ran then
      res.routines_started, res.notes = started, notes
    end
  end
  return res, err, info
end

---Mark the reward of a level granted (`given = true`, `[x]` in `## Level`) or not, under the lock of the file, every
---other byte as it was. `ref` is the level number (`1`, `"2"`) or `"done"` for the line of the whole path; a level
---without a reward is refused.
---@param id string
---@param ref string|integer
---@param given boolean
---@param opts? { root?: string, today?: string, if_match?: string, dry_run?: boolean }
---@return { id: string, path: string, etag_before: string, etag_after: string, changed: boolean, level: { ref: string, line: integer, given: boolean, before: boolean } }|nil result
---@return string|nil err
---@return table|nil info  # `{ code = "not_found"|"invalid_argument"|"conflict" }`
function M.set_reward(id, ref, given, opts)
  opts = opts or {}
  if type(given) ~= "boolean" then
    return nil, "given must be true or false", { code = "invalid_argument" }
  end
  return edit_body(id, opts, function(body, result)
    local lv = lernlevel.parse(body)
    local before
    for _, l in ipairs(vim.list_extend(vim.list_slice(lv.levels, 1), { lv.final })) do
      if l.ref == tostring(ref) then
        before = l.given
      end
    end
    local out, err = lernlevel.set_reward(lv, ref, given)
    if not out then
      return nil, err, { code = "invalid_argument" }
    end
    local line
    for _, l in ipairs(vim.list_extend(vim.list_slice(lv.levels, 1), { lv.final })) do
      if l.ref == tostring(ref) then
        line = l.line
      end
    end
    result.level = { ref = tostring(ref), line = line, given = given, before = before == true }
    return out
  end)
end

---Write the `## Level` section of an open path from a spec (`lernlevel.write`): its levels with threshold, name, badge
---and reward, and the line for the whole path; an empty spec removes them. `result.before` is the spec the section
---had (`lernlevel.spec_of`; nil when it held lines a spec cannot carry).
---@param id string
---@param spec Tasks.LevelsSpec
---@param opts? { root?: string, today?: string, if_match?: string, dry_run?: boolean }
---@return table|nil result
---@return string|nil err
---@return table|nil info
function M.set_levels(id, spec, opts)
  return edit_body(id, opts or {}, function(body, result)
    result.before = lernlevel.spec_of(lernlevel.parse(body))
    -- the words of the lines: the section's own, else the language the vault's marker file names
    local root = (opts or {}).root or require("tasks_nvim.vault").root(opts or {})
    local marker = root and require("tasks_nvim.vault_marker").read(root)
    local out, err = lernlevel.write(body, spec, { lang = marker and marker.lang or nil })
    if not out then
      return nil, err, { code = "invalid_argument" }
    end
    return out
  end)
end

---Write the XP of several points of an open path and the rewards of its levels in one go: all or nothing, under the lock
---of the file. `change.points` maps a point (its key, or `#<index>`) to its XP, `change.rewards` a level (`"1"`, `"done"`)
---to its reward; `""` takes either away. `result.before` is the same shape with what stood there (the way back). A level
---is not made here, and a reward granted already (`[x]`) is not replaced.
---@param id string
---@param change { points?: table<string, integer|string>, rewards?: table<string, string> }
---@param opts? { root?: string, today?: string, if_match?: string, dry_run?: boolean }
---@return table|nil result
---@return string|nil err
---@return table|nil info
function M.set_xp(id, change, opts)
  local bad = { code = "invalid_argument" }
  return edit_body(id, opts or {}, function(body, result)
    result.before = { points = {}, rewards = {} }
    if next(change.points or {}) then
      local tree = lernbaum.parse(body)
      local seen = {}
      for name, xp in pairs(change.points) do
        local node = lernbaum.node(tree, name)
        if not node then
          return nil, "no such learning point: " .. tostring(name), bad
        end
        if seen[node.index] then
          return nil,
            ("a learning point is named twice: %s, %s"):format(seen[node.index], name),
            bad
        end
        seen[node.index] = name
        result.before.points[name] = node.xp_own or ""
        local set, err = lernbaum.set_xp(tree, name, xp)
        if not set then
          return nil, ("%s: %s"):format(name, err), bad
        end
      end
      body = lernbaum.render(tree)
    end
    if next(change.rewards or {}) then
      local lv = lernlevel.parse(body)
      local spec = lernlevel.spec_of(lv)
      if not spec then
        return nil, "the levels of the path have problems: correct ## Level first", bad
      end
      for ref, reward in pairs(change.rewards) do
        local level = ref == "done" and spec.done
          or (ref:match("^%d+$") and spec.list[tonumber(ref)])
          or nil
        if not level then
          return nil, "no such level: " .. ref, bad
        end
        if level.given then
          return nil, ("the reward of level %s is granted already"):format(ref), bad
        end
        result.before.rewards[ref] = level.reward or ""
        level.reward = reward
      end
      local out, err = lernlevel.write(body, spec)
      if not out then
        return nil, err, bad
      end
      body = out
    end
    return body
  end)
end

---Add questions to `## Selbstcheck` of an open path (`selfcheck.add`), or take some out again (`selfcheck.remove`, the
---way back). `result.questions` is what was written or taken out, as it stands in the file.
---@param id string
---@param change { add?: string[], remove?: string[] }  # One of the two.
---@param opts? { root?: string, today?: string, if_match?: string, dry_run?: boolean }
---@return table|nil result
---@return string|nil err
---@return table|nil info
function M.set_questions(id, change, opts)
  local selfcheck = require("tasks_nvim.selfcheck")
  return edit_body(id, opts or {}, function(body, result)
    local out, more
    if change.add then
      -- a new section is headed in the language the vault's marker file names
      local root = (opts or {}).root or require("tasks_nvim.vault").root(opts or {})
      local marker = root and require("tasks_nvim.vault_marker").read(root)
      out, more = selfcheck.add(body, change.add, { lang = marker and marker.lang or nil })
      result.questions = out and more or nil
    else
      out, more = selfcheck.remove(body, change.remove or {})
      result.questions = change.remove
    end
    if not out then
      return nil, tostring(more), { code = "invalid_argument" }
    end
    return out
  end)
end

return M
