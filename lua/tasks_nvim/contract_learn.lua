---@module 'tasks_nvim.contract_learn'
---@brief The documents of the learning views over all paths (`tasks.learn_next`, …): one request instead of a
---`tasks.path` per path.
---@description
--- The rules are `tasks_nvim.learn`'s; this module reads the paths of a scope and builds the documents of the contract
--- (`tasks_nvim.contract`: head, seal, redaction). Read only.

-- @scans-data

local contract = require("tasks_nvim.contract")
local cut = require("tasks_nvim.cut")
local fsio = require("tasks_nvim.fsio")
local json = require("lib.nvim.json.canonical")
local exercise = require("tasks_nvim.exercise")
local learn = require("tasks_nvim.learn")
local lernbaum = require("tasks_nvim.lernbaum")
local vault = require("tasks_nvim.vault")

local M = {}

---@param msg string
---@return Tasks.ContractError
local function bad_argument(msg)
  return { code = "invalid_argument", message = msg, retryable = false }
end

---The paths of a scope: the vault, or the areas of `params.area` / `params.areas` (an area group stands for its
---members), narrowed to the ids of `params.paths` when given (an id that names no path is left out); with
---`params.include_done` the finished paths of those areas too (read from the Backlogs, `location` `backlog`, after
---the open ones, by id).
---@param root string
---@param params { area?: string, areas?: string[], paths?: string[], include_done?: boolean }
---@return Tasks.PlanFile[]|nil files
---@return string[]|Tasks.ContractError incomplete_or_err
function M.scope(root, params)
  local names
  local asked = params.areas and vim.list_slice(params.areas, 1) or {}
  if params.area ~= nil then
    table.insert(asked, 1, params.area)
  end
  if params.area ~= nil or params.areas ~= nil then
    names = {}
    local seen = {}
    for _, a in ipairs(asked) do
      local scope = vault.area_scope(root, a)
      if not scope then
        return nil,
          {
            code = "not_found",
            message = "unknown area: " .. tostring(a),
            retryable = false,
          }
      end
      for _, n in ipairs(scope.areas) do
        if not seen[n] then
          seen[n] = true
          names[#names + 1] = n
        end
      end
    end
  else
    names = vim.tbl_map(function(a)
      return a.name
    end, vault.areas(root))
  end
  local wanted
  if params.paths ~= nil then
    wanted = {}
    for _, id in ipairs(params.paths) do
      wanted[id] = true
    end
  end
  local paths_mod = require("tasks_nvim.paths")
  local files, incomplete = {}, {}
  local in_scope = {}
  for _, name in ipairs(names) do
    in_scope[name] = true
    local list, errs = paths_mod.area(name, { root = root })
    for _, e in ipairs(type(errs) == "table" and errs or {}) do
      incomplete[#incomplete + 1] = contract.redact(root, tostring(e))
    end
    for _, f in ipairs(list or {}) do
      if not wanted or wanted[f.id] then
        files[#files + 1] = f
      end
    end
  end
  if params.include_done == true then
    local projects_mod = require("tasks_nvim.projects")
    local done = {}
    for _, item in ipairs(projects_mod.finished_items({ root = root })) do
      if
        in_scope[item.area]
        and projects_mod.finished_kind(item) == "path"
        and (not wanted or wanted[item.id])
      then
        local area, slug = vault.parse_id(item.id)
        if area and slug then
          done[#done + 1] = paths_mod.from_file(
            item.path,
            { area = area, slug = slug, location = "backlog", root = root }
          )
        end
      end
    end
    table.sort(done, function(a, b)
      return a.id < b.id
    end)
    vim.list_extend(files, done)
  end
  return files, incomplete
end

---The lines a path gives a document's `rev`: its file and the XP of the tasks its promoted points name.
---@param f Tasks.PlanFile
---@param text? string
---@return string[]
function M.rev_lines(f, text)
  local out = { f.id .. "\t" .. (text and fsio.etag(text) or "") }
  for _, n in ipairs(f.tree and f.tree.nodes or {}) do
    if n.promoted and n.xp_from == "task" then
      out[#out + 1] = "xp:" .. n.promoted .. "\t" .. tostring(n.xp)
    end
  end
  return out
end

---A point as the learning documents carry it: where it stands (`index`, `key`), its label, its stage (the root it
---stands below), its link and what its marks say.
---@param node Tasks.LernNode
---@return table
local function point_entry(node)
  local stage = learn.stage_of(node)
  return {
    index = node.index,
    key = node.key,
    label = node.label,
    stage_index = stage.index,
    stage_label = stage.label,
    link = node.link,
    promoted = node.promoted,
    h_min = node.h_min,
    h_max = node.h_max,
    xp = node.xp,
    safety = node.safety_eff and true or nil,
    machine = node.machine_eff and vim.list_slice(node.machine_eff, 1) or nil,
    -- capability `learn_next_needs_result`: an exercise with a `Nachweis` and no `Ergebnis` is learned with a result
    -- (`node_result`), never with a tick (`node_set` refuses it, `LP-04`)
    needs_result = exercise.needs_result(node.note) or nil,
  }
end

---@param v any
---@return boolean
local function is_count(v, max)
  return type(v) == "number" and v == math.floor(v) and v >= 1 and v <= max
end

---`tasks.learn_next`: for every running learning path (stage `doing`, or `idle` with its project begun, i.e. the
---project's `status: doing`) the first `n` points that may be learned now (`learn.next_points`), on the machine when
---one is named. Paths with such a point only; `doing` before `idle`, then the most recently active first (the last day
---the series of the learning figures saw a change, else `updated`), then by id. Each item carries the `etag` of its
---path file, so a client writes a point on the version it read (`node_set` `if_match`).
---@param params? { area?: string, areas?: string[], paths?: string[], machine?: string, n?: integer }
---@param opts? { root?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.next(params, opts)
  params = params or {}
  if params.n ~= nil and not is_count(params.n, learn.MAX_NEXT) then
    return nil, bad_argument(("n must be 1..%d"):format(learn.MAX_NEXT))
  end
  if params.machine ~= nil and not vim.tbl_contains(lernbaum.MACHINES, params.machine) then
    return nil, bad_argument("machine must be one of " .. table.concat(lernbaum.MACHINES, ", "))
  end
  return fsio.read_scope(function()
    local root, rerr = vault.root(opts)
    if not root then
      return nil, rerr
    end
    local files, incomplete = M.scope(root, params)
    if not files then
      return nil, incomplete
    end
    local projects_mod = require("tasks_nvim.projects")
    local req = require("tasks_nvim.requires")
    local project_files = projects_mod.all({ root = root }) or {}
    local begun = {}
    for _, p in ipairs(project_files) do
      begun[p.id] = p.status == "doing"
    end
    local idx = req.any(files, project_files)
        and req.index({
          root = root,
          paths = require("tasks_nvim.paths").all({ root = root }) or {},
          projects = project_files,
        })
      or nil
    local lines = {}
    local chosen = {}
    for _, f in ipairs(files) do
      local text = fsio.read(f.path)
      vim.list_extend(lines, M.rev_lines(f, text))
      local stage = req.stage(f, idx and req.state(f, idx) or nil)
      if f.project then
        lines[#lines + 1] = "project:" .. f.project .. "\t" .. tostring(begun[f.project] == true)
      end
      if stage == "doing" or (stage == "idle" and f.project and begun[f.project]) then
        local points = learn.next_points(f.tree, { machine = params.machine, n = params.n })
        if #points > 0 then
          chosen[#chosen + 1] =
            { f = f, stage = stage, points = points, etag = text and fsio.etag(text) or nil }
        end
      end
    end
    -- what the paths wait for: a requirement finished elsewhere changes whether a path runs
    vim.list_extend(lines, contract.requires_rev_lines(files, idx))
    -- the day a path was last active: from the series of the learning figures, else its `updated`
    local lh = require("tasks_nvim.learn_history")
    local series = lh.read(root)
    local lists = lh.by_path(series.rows)
    local first = series.rows[1] and series.rows[1].day or nil
    for _, rel in ipairs(series.files) do
      lines[#lines + 1] = rel .. "\t" .. fsio.etag(series.texts[rel])
    end
    local function active(f)
      local list = lists[f.id]
      return (list and first and lh.last_active(list, first, "9999-12-31")) or f.updated or ""
    end
    table.sort(chosen, function(a, b)
      if a.stage ~= b.stage then
        return a.stage == "doing"
      end
      local ua, ub = active(a.f), active(b.f)
      if ua ~= ub then
        return ua > ub
      end
      return a.f.id < b.f.id
    end)
    local items = {}
    for _, c in ipairs(chosen) do
      items[#items + 1] = json.object({
        path = c.f.id,
        area = c.f.area,
        title = c.f.title,
        icon = contract.icon_entry(c.f.icon),
        project = c.f.project,
        stage = c.stage,
        -- the version of the path file, for `if_match` of `node_set` (as `PathEntry.etag`)
        etag = c.etag,
        points = json.array(vim.tbl_map(function(n)
          return json.object(point_entry(n))
        end, c.points)),
      })
    end
    local doc = contract.head("tasks.learn_next", root)
    doc.machine = params.machine
    doc.items = json.array(items)
    doc.incomplete = incomplete
    return contract.seal(doc, contract.doc.rev_of(lines)), nil
  end)
end

---The most hits `tasks.learn_notes` hands out, and how many when the caller names no `limit`.
M.MAX_NOTES, M.DEFAULT_NOTES = 500, 200

---The longest search text.
M.MAX_QUERY = 200

---`tasks.learn_notes`: the notes, links and images of the points of all paths (`learn.notes`), with the path, the
---stage and the state of each, narrowed to a `kind` and a search text (`query`, without case over label, note and
---link), in path order (open paths by id, then with `include_done` the finished ones) and document order; at most
---`limit`, `truncated` says there were more and `total` how many. Each item carries the `etag` of its path file.
---@param params? { query?: string, kind?: string, area?: string, areas?: string[], paths?: string[], include_done?: boolean, limit?: integer }
---@param opts? { root?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.notes(params, opts)
  params = params or {}
  if params.kind ~= nil and not vim.tbl_contains(learn.NOTE_KINDS, params.kind) then
    return nil, bad_argument("kind must be one of " .. table.concat(learn.NOTE_KINDS, ", "))
  end
  if params.limit ~= nil and not is_count(params.limit, M.MAX_NOTES) then
    return nil, bad_argument(("limit must be 1..%d"):format(M.MAX_NOTES))
  end
  if params.query ~= nil and #params.query > M.MAX_QUERY then
    return nil, bad_argument(("query: at most %d bytes"):format(M.MAX_QUERY))
  end
  local limit = params.limit or M.DEFAULT_NOTES
  local query = params.query and learn.fold(vim.trim(params.query)) or nil
  return fsio.read_scope(function()
    local root, rerr = vault.root(opts)
    if not root then
      return nil, rerr
    end
    local files, incomplete = M.scope(root, params)
    if not files then
      return nil, incomplete
    end
    local items, lines, total = {}, {}, 0
    for _, f in ipairs(files) do
      local text = fsio.read(f.path)
      local etag = text and fsio.etag(text) or nil
      local done = f.location == "backlog"
      vim.list_extend(lines, M.rev_lines(f, text))
      if done then
        lines[#lines + 1] = "done:" .. f.id
      end
      for _, node in ipairs(learn.notes(f.tree, { kind = params.kind, query = query })) do
        total = total + 1
        if #items < limit then
          local stage = learn.stage_of(node)
          items[#items + 1] = json.object({
            path = f.id,
            area = f.area,
            title = f.title,
            path_done = done or nil,
            -- the version of the path file, for `if_match` of a write to the point (as `PathEntry.etag`)
            etag = etag,
            index = node.index,
            key = node.key,
            label = node.label,
            stage_index = stage.index,
            stage_label = stage.label,
            state = node.derived,
            note = node.note,
            link = node.link,
            image = node.image,
          })
        end
      end
    end
    local doc = contract.head("tasks.learn_notes", root)
    doc.items = json.array(items)
    doc.total = total
    doc.truncated = total > #items
    doc.incomplete = incomplete
    return contract.seal(doc, contract.doc.rev_of(lines)), nil
  end)
end

---The longest body of a competence a document carries.
M.MAX_COMPETENCE_BODY = 16384

---`tasks.competences`: the competences of the vault (or of areas), each with its stages, targets, the date it was
---assessed, its text (untrusted, cut at 16 KiB) and the open learning paths that name it, plus the scale (0..8 with
---the names of the stages) in the language of the vault (`tasks-vault.json`, else German).
---@param params? { area?: string, areas?: string[] }
---@param opts? { root?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.competences(params, opts)
  params = params or {}
  return fsio.read_scope(function()
    local root, rerr = vault.root(opts)
    if not root then
      return nil, rerr
    end
    local comp = require("tasks_nvim.competences")
    local in_scope
    if params.area ~= nil or params.areas ~= nil then
      in_scope = {}
      local asked = params.areas and vim.list_slice(params.areas, 1) or {}
      if params.area ~= nil then
        table.insert(asked, 1, params.area)
      end
      for _, a in ipairs(asked) do
        local scope = vault.area_scope(root, a)
        if not scope then
          return nil,
            { code = "not_found", message = "unknown area: " .. tostring(a), retryable = false }
        end
        for _, n in ipairs(scope.areas) do
          in_scope[n] = true
        end
      end
    end
    local lines, incomplete = {}, {}
    -- the paths that name a competence: every open path of the vault (a path of another area may serve it)
    local by_competence = {}
    for _, f in ipairs(require("tasks_nvim.paths").all({ root = root }) or {}) do
      for _, id in ipairs(f.competence or {}) do
        by_competence[id] = by_competence[id] or {}
        table.insert(by_competence[id], f.id)
        lines[#lines + 1] = "path:" .. f.id .. "\t" .. id
      end
    end
    local items = {}
    for _, a in ipairs(vault.areas(root)) do
      if not in_scope or in_scope[a.name] then
        local list, errs = comp.area(a.name, { root = root })
        for _, e in ipairs(type(errs) == "table" and errs or {}) do
          incomplete[#incomplete + 1] = contract.redact(root, tostring(e))
        end
        for _, c in ipairs(list or {}) do
          local text = fsio.read(c.path)
          lines[#lines + 1] = c.id .. "\t" .. (text and fsio.etag(text) or "")
          local body = vim.trim(c.body or "")
          local truncated = #body > M.MAX_COMPETENCE_BODY
          local function target(t)
            return t and json.object({ t = t.t, p = t.p }) or nil
          end
          local paths = by_competence[c.id] or {}
          table.sort(paths)
          items[#items + 1] = json.object({
            id = c.id,
            area = c.area,
            slug = c.slug,
            title = c.title,
            group = c.group,
            t = c.t,
            p = c.p,
            target_12 = target(c.target_12),
            target_24 = target(c.target_24),
            assessed = c.assessed,
            body = cut(body, M.MAX_COMPETENCE_BODY),
            body_truncated = truncated or nil,
            paths = json.array(paths),
            file = contract.relative(root, c.path) or vim.fs.basename(c.path),
            etag = text and fsio.etag(text) or nil,
            valid = c.valid,
            problems = vim.tbl_map(function(e)
              return contract.redact(root, tostring(e))
            end, c.errors),
          })
        end
      end
    end
    local marker = require("tasks_nvim.vault_marker").read(root)
    local lang = (marker and marker.lang == "en") and "en" or "de"
    lines[#lines + 1] = "lang:" .. lang
    local doc = contract.head("tasks.competences", root)
    doc.lang = lang
    doc.scale = json.array(vim.tbl_map(function(s)
      return json.object(s)
    end, comp.scale(lang)))
    doc.items = json.array(items)
    doc.incomplete = incomplete
    return contract.seal(doc, contract.doc.rev_of(lines)), nil
  end)
end

---`tasks.learn_evidence`: the evidence of all learning paths (`learn.evidence`: points whose label starts with
---`Nachweis:`, `Aufgabe:` or `Ergebnis:`), each with its path, the competences the path serves, its stage, state, link
---and the stage it proves (`{for=t4}`); narrowed to the paths that serve a `competence`, to areas and paths, with
---`include_done` the finished paths too (their evidence is the portfolio). Open paths by id, then the finished ones.
---@param params? { competence?: string, area?: string, areas?: string[], paths?: string[], include_done?: boolean }
---@param opts? { root?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.evidence(params, opts)
  params = params or {}
  if params.competence ~= nil then
    local a, s, e = vault.parse_id(params.competence)
    if not a or not s or e then
      return nil, bad_argument("competence: expected <area>/<slug>")
    end
  end
  return fsio.read_scope(function()
    local root, rerr = vault.root(opts)
    if not root then
      return nil, rerr
    end
    local files, incomplete = M.scope(root, params)
    if not files then
      return nil, incomplete
    end
    local items, lines = {}, {}
    for _, f in ipairs(files) do
      if params.competence == nil or vim.tbl_contains(f.competence or {}, params.competence) then
        local text = fsio.read(f.path)
        local done = f.location == "backlog"
        vim.list_extend(lines, M.rev_lines(f, text))
        if done then
          lines[#lines + 1] = "done:" .. f.id
        end
        -- what the path delivers as a whole, from its head: no point, so no `index` and no stage
        for _, artifact in ipairs(learn.head_artifacts(text or "")) do
          items[#items + 1] = json.object({
            head = true,
            path = f.id,
            area = f.area,
            title = f.title,
            path_done = done or nil,
            competence = f.competence and vim.list_slice(f.competence, 1) or nil,
            label = artifact.label,
            state = done and "learned" or "open",
            link = artifact.link,
            ["for"] = artifact.for_axis
                and json.object({ axis = artifact.for_axis, level = artifact.for_level })
              or nil,
          })
        end
        for _, node in ipairs(learn.evidence(f.tree)) do
          local stage = learn.stage_of(node)
          items[#items + 1] = json.object({
            path = f.id,
            area = f.area,
            title = f.title,
            path_done = done or nil,
            competence = f.competence and vim.list_slice(f.competence, 1) or nil,
            index = node.index,
            key = node.key,
            label = node.label,
            stage_index = stage.index,
            stage_label = stage.label,
            state = node.derived,
            link = node.link,
            ["for"] = node.for_axis
                and json.object({ axis = node.for_axis, level = node.for_level })
              or nil,
          })
        end
      end
    end
    local doc = contract.head("tasks.learn_evidence", root)
    doc.competence = params.competence
    doc.items = json.array(items)
    doc.incomplete = incomplete
    return contract.seal(doc, contract.doc.rev_of(lines)), nil
  end)
end

---The most questions `tasks.learn_questions` hands out.
M.MAX_QUESTIONS = 1000

---`tasks.learn_questions`: the questions of `## Selbstcheck` of the paths one by one, with the answers given so far
---(`question_answers`): those due today, or with `all` every one. The finished paths belong to it: what was learned
---there is what is forgotten. `paths` counts per path that has questions, so a client can offer the ones not begun.
---@param params? { area?: string, areas?: string[], paths?: string[], all?: boolean }
---@param opts? { root?: string, today?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.questions(params, opts)
  params = params or {}
  local model = require("tasks_nvim.model")
  local today = opts and opts.today or model.today()
  if not model.is_date(today) then
    return nil, bad_argument("today must be YYYY-MM-DD")
  end
  return fsio.read_scope(function()
    local root, rerr = vault.root(opts)
    if not root then
      return nil, rerr
    end
    local files, incomplete = M.scope(
      root,
      { area = params.area, areas = params.areas, paths = params.paths, include_done = true }
    )
    if not files then
      return nil, incomplete
    end
    local answers = require("tasks_nvim.question_answers")
    local selfcheck = require("tasks_nvim.selfcheck")
    local read = answers.read(root)
    -- the day decides what is due: another day is another document
    local lines = { "today\t" .. today }
    for _, rel in ipairs(read.files) do
      lines[#lines + 1] = rel .. "\t" .. fsio.etag(read.texts[rel])
    end
    ---@cast incomplete string[]
    for _, p in ipairs(read.problems) do
      incomplete[#incomplete + 1] = contract.redact(root, p)
    end
    local items, paths = {}, {}
    for _, f in ipairs(files) do
      local text = fsio.read(f.path)
      lines[#lines + 1] = f.id .. "\t" .. (text and fsio.etag(text) or "")
      if not text then
        incomplete[#incomplete + 1] = f.id .. ": cannot be read"
      end
      local given = read.by_path[f.id] or {}
      local done = f.location == "backlog" or nil
      local count = { total = 0, due = 0, new = 0 }
      for i, q in ipairs(selfcheck.of_file(text or "")) do
        local st = answers.state_of(given[q.key], today)
        count.total = count.total + 1
        if st.state ~= "later" then
          count[st.state] = count[st.state] + 1
        elseif not count.next_due or st.due < count.next_due then
          count.next_due = st.due
        end
        if params.all == true or st.state == "due" then
          items[#items + 1] = {
            path = f.id,
            area = f.area,
            title = f.title,
            path_done = done,
            index = i,
            key = q.key,
            text = q.text,
            answer = q.answer,
            state = st.state,
            answered = st.answered,
            known = st.known,
            streak = st.streak,
            due = st.due,
          }
        end
      end
      if count.total > 0 then
        paths[#paths + 1] = json.object(vim.tbl_extend("error", count, {
          path = f.id,
          area = f.area,
          title = f.title,
          path_done = done,
        }))
      end
    end
    -- what waits longest first, then what comes later, the ones without an answer last
    table.sort(items, function(a, b)
      local da, db = a.due or "9999-99-99", b.due or "9999-99-99"
      if da ~= db then
        return da < db
      elseif a.path ~= b.path then
        return a.path < b.path
      end
      return a.index < b.index
    end)
    local doc = contract.head("tasks.learn_questions", root)
    doc.today = today
    doc.total = #items
    doc.truncated = #items > M.MAX_QUESTIONS
    doc.items = json.array(vim.tbl_map(json.object, vim.list_slice(items, 1, M.MAX_QUESTIONS)))
    doc.paths = json.array(paths)
    doc.incomplete = json.array(incomplete)
    return contract.seal(doc, contract.doc.rev_of(lines)), nil
  end)
end

---The most points `tasks.learn_history` hands out (steps of the window).
M.MAX_HISTORY_POINTS = 800

---The weeks the pace of `forecast_weeks` is taken over.
M.PACE_WEEKS = 4

---The window when the caller names none: steps, by step.
M.DEFAULT_STEPS = { day = 30, week = 12, month = 12 }

---`tasks.learn_history`: what the series of the learning figures (`learn_history`) says over a window: per step
---(day, week, month) what was learned, seen, dropped, the XP and hours earned, the learning days, and per path; the
---first day of the series, the streak of learning days, and per path the day each level was reached and each reward
---granted, the last active day, the pace of the last weeks and the weeks it would take to finish at that pace. Before
---the first day of the series a step is absent, never 0.
---@param params? { since?: string, until?: string, step?: string, area?: string, areas?: string[], paths?: string[] }
---@param opts? { root?: string, today?: string }
---@return table|nil doc
---@return Tasks.ContractError|string|nil err
function M.history(params, opts)
  params = params or {}
  opts = opts or {}
  local model = require("tasks_nvim.model")
  local lh = require("tasks_nvim.learn_history")
  local today = opts.today or model.today()
  if not model.is_date(today) then
    return nil, bad_argument("today is not a date (YYYY-MM-DD)")
  end
  for _, name in ipairs({ "since", "until" }) do
    if params[name] ~= nil and not model.is_date(params[name]) then
      return nil, bad_argument(name .. " must be a day, YYYY-MM-DD")
    end
  end
  local step = params.step or "day"
  if not M.DEFAULT_STEPS[step] then
    return nil, bad_argument("step must be day, week or month")
  end
  local until_ = params["until"] or today
  local since = params.since
  if not since then
    local start = lh.step_start(until_, step)
    for _ = 2, M.DEFAULT_STEPS[step] do
      local prev = model.add_days(start, -1)
      start = prev and lh.step_start(prev, step) or start
    end
    since = start
  end
  if since > until_ then
    return nil, bad_argument("since is after until")
  end
  local starts = {}
  local s = lh.step_start(since, step)
  while s <= until_ do
    starts[#starts + 1] = s
    if #starts > M.MAX_HISTORY_POINTS then
      return nil,
        bad_argument(
          ("the window holds more than %d steps: ask for weeks or months, or a shorter window"):format(
            M.MAX_HISTORY_POINTS
          )
        )
    end
    s = lh.next_step(s, step)
  end
  return fsio.read_scope(function()
    local root, rerr = vault.root(opts)
    if not root then
      return nil, rerr
    end
    -- the scope: areas (a group stands for its members) and paths
    local area_set
    if params.area ~= nil or params.areas ~= nil then
      area_set = {}
      local asked = params.areas and vim.list_slice(params.areas, 1) or {}
      if params.area ~= nil then
        table.insert(asked, 1, params.area)
      end
      for _, a in ipairs(asked) do
        local scope = vault.area_scope(root, a)
        if not scope then
          return nil,
            { code = "not_found", message = "unknown area: " .. tostring(a), retryable = false }
        end
        for _, n in ipairs(scope.areas) do
          area_set[n] = true
        end
      end
    end
    local wanted
    if params.paths ~= nil then
      wanted = {}
      for _, id in ipairs(params.paths) do
        wanted[id] = true
      end
    end
    local read = lh.read(root)
    local rows = {}
    for _, row in ipairs(read.rows) do
      if (not area_set or area_set[row.area]) and (not wanted or wanted[row.path]) then
        rows[#rows + 1] = row
      end
    end
    local lines = {}
    for _, rel in ipairs(read.files) do
      lines[#lines + 1] = rel .. "\t" .. fsio.etag(read.texts[rel])
    end
    local doc = contract.head("tasks.learn_history", root)
    doc.since, doc["until"], doc.step = since, until_, step
    doc.incomplete = read.problems
    local lists = lh.by_path(rows)
    local ids = vim.tbl_keys(lists)
    table.sort(ids)
    local first = rows[1] and rows[1].day or nil
    -- the paths as they are now: their title, and what is left of them (for the forecast)
    local now = {}
    for _, f in ipairs(lh.path_files(root)) do
      now[f.id] = f
    end
    ---Whether something was learned or seen on a day, over the paths of the scope.
    ---@param day string
    ---@return boolean
    local function learning_day(day)
      local before = model.add_days(day, -1) or day
      for _, id in ipairs(ids) do
        if lh.learns(lh.delta(lists[id], before, day, first)) then
          return true
        end
      end
      return false
    end
    local points = {}
    if first then
      for i, start in ipairs(starts) do
        local lo = start < since and since or start
        local hi = starts[i + 1] and model.add_days(starts[i + 1], -1) or until_
        if hi > until_ then
          hi = until_
        end
        if hi >= first then
          local from = model.add_days(lo, -1) or lo
          local sum = { learned = 0, seen = 0, dropped = 0, xp = 0, done_h = 0 }
          local per = {}
          for _, id in ipairs(ids) do
            local d = lh.delta(lists[id], from, hi, first)
            if
              d
              and (d.learned ~= 0 or d.seen ~= 0 or d.dropped ~= 0 or d.xp ~= 0 or d.done_h ~= 0)
            then
              for _, k in ipairs(lh.DELTAS) do
                sum[k] = sum[k] + d[k]
              end
              local last = lh.at(lists[id], hi)
              per[#per + 1] = json.object({
                id = id,
                learned = d.learned,
                seen = d.seen,
                dropped = d.dropped,
                xp = d.xp,
                done_h = d.done_h,
                level = last and last.level or nil,
              })
            end
          end
          local days = 0
          local day = lo < first and first or lo
          while day and day <= hi do
            if learning_day(day) then
              days = days + 1
            end
            day = model.add_days(day, 1)
          end
          points[#points + 1] = json.object({
            date = start,
            learned = sum.learned,
            seen = sum.seen,
            dropped = sum.dropped,
            xp = sum.xp,
            done_h = math.floor(sum.done_h * 100 + 0.5) / 100,
            days = days,
            paths = json.array(per),
          })
        end
      end
      doc.first = first
      doc.streak = json.object(lh.streak(lists, first, until_))
    end
    doc.points = json.array(points)
    -- per path: levels and rewards by date, the last active day, the pace and the forecast
    local entries = {}
    local pace_from = model.add_days(until_, -(7 * M.PACE_WEEKS)) or until_
    for _, id in ipairs(ids) do
      local list = lists[id]
      local reached_on, given_on = lh.dates(list)
      local function dated(map, key)
        local refs = vim.tbl_keys(map)
        table.sort(refs, function(a, b)
          local na, nb = tonumber(a), tonumber(b)
          if na and nb then
            return na < nb
          end
          return na ~= nil
        end)
        return json.array(vim.tbl_map(function(ref)
          return json.object({ ref = ref, [key] = map[ref] })
        end, refs))
      end
      local last = lh.at(list, until_)
      local entry = {
        id = id,
        area = list[1].area,
        title = now[id] and now[id].title or nil,
        first = list[1].day,
        last_active = lh.last_active(list, first, until_),
        level = last and last.level or nil,
        levels = dated(reached_on, "reached_on"),
        rewards = dated(given_on, "given_on"),
      }
      -- the pace of the last weeks (only once the series reaches that far back)
      if first and first <= pace_from then
        local d = lh.delta(list, pace_from, until_, first)
        if d then
          local closed = d.learned + d.seen + d.dropped
          local pts = math.floor(closed / M.PACE_WEEKS * 100 + 0.5) / 100
          local hrs = math.floor(d.done_h / M.PACE_WEEKS * 100 + 0.5) / 100
          entry.pace = json.object({ points = pts, hours = hrs })
          local f = now[id]
          if f and f.location ~= "backlog" and f.tree then
            local open = f.tree.progress.open
            local fc = {}
            if open == 0 then
              fc.points = 0
            elseif pts > 0 then
              fc.points = math.ceil(open / pts)
            end
            local h = require("tasks_nvim.learn").hours(f.tree)
            if h and hrs > 0 then
              fc.hours_min = math.ceil(h.open_min / hrs)
              fc.hours_max = math.ceil(h.open_max / hrs)
            end
            if next(fc) then
              entry.forecast_weeks = json.object(fc)
              -- capability `path_due`: whether that ends by the day the path is aimed at
              entry.due_outlook = require("tasks_nvim.path_due").outlook(f, until_, fc)
            end
          end
        end
      end
      entries[#entries + 1] = json.object(entry)
      local f = now[id]
      if f then
        lines[#lines + 1] = "path:" .. id .. "\t" .. fsio.etag(fsio.read(f.path) or "")
      end
    end
    doc.paths = json.array(entries)
    return contract.seal(doc, contract.doc.rev_of(lines)), nil
  end)
end

return M
