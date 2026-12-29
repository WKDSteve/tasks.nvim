---@module 'tasks_nvim.path_rename'
---@brief `tasks rename` of a learning path: the file (or folder) takes the new slug within its area, and what names the
---path follows: `point:` and `refs` of open tasks, the arrows of learning points, `requires`/`touches` of paths,
---projects and plans, `includes:` of milestones, `path=` of the calendar entries, and the relative links. A failure
---puts every file back. What is written by hand elsewhere is named, not changed.
-- @scans-data

local checkpoint = require("lib.nvim.checkpoint")
local fm = require("lib.nvim.markdown.frontmatter")
local done_flow = require("tasks_nvim.done_flow")
local fsio = require("tasks_nvim.fsio")
local index = require("tasks_nvim.index")
local learn_history = require("tasks_nvim.learn_history")
local question_answers = require("tasks_nvim.question_answers")
local milestones = require("tasks_nvim.milestones")
local model = require("tasks_nvim.model")
local moves = require("tasks_nvim.moves")
local paths = require("tasks_nvim.paths")
local plans = require("tasks_nvim.plans")
local projects = require("tasks_nvim.projects")
local relink = require("tasks_nvim.relink")
local scan = require("tasks_nvim.scan")
local te = require("tasks_nvim.time_entries")
local time_write = require("tasks_nvim.time_write")
local vault = require("tasks_nvim.vault")
local wikilinks = require("tasks_nvim.wikilinks")

local M = {}

---@class Tasks.PathRenameReport
---@field id string
---@field new_id string
---@field from string
---@field to string
---@field folder boolean
---@field ok boolean
---@field conflicts { code: string, message: string }[]
---@field references { kind: string, id?: string, path?: string }[]
---@field notes string[]

---`id`, or the point of it, in `text`: not the beginning of a longer id.
---@param text string
---@param id string
---@return boolean
local function mentions(text, id)
  local from = 1
  while true do
    local a, b = text:find(id, from, true)
    if not a then
      return false
    end
    if not text:sub(b + 1, b + 1):match("^[%w_%-]") then
      return true
    end
    from = b + 1
  end
end

---The list with the id (plain or `[[id]]`) replaced; nil when it is not in it.
---@param list string[]|nil
---@param old string
---@param new string
---@return string[]|nil
local function replaced(list, old, new)
  local out, hit = {}, false
  for _, v in ipairs(list or {}) do
    if v == old then
      v, hit = new, true
    elseif v == "[[" .. old .. "]]" then
      v, hit = "[[" .. new .. "]]", true
    end
    out[#out + 1] = v
  end
  return hit and out or nil
end

---The list `key` as the file writes it, with every entry that names `old` naming `new`; nil when none does. It is read
---from the file: the parsed file leaves out what it could not resolve, and that must not be written away.
---@param path string
---@param key string
---@param old string
---@param new string
---@return string[]|nil
local function renamed_list(path, key, old, new)
  local text = fsio.read(path)
  local parsed = text and fm.parse(text)
  local value = parsed and parsed.meta and parsed.meta[key]
  if value == nil then
    return nil
  end
  local out, hit = {}, false
  for _, entry in ipairs(model.field_list(value, key, function() end)) do
    local trimmed = vim.trim(entry)
    local _, named = wikilinks.read(trimmed)
    if named == old then
      hit = true
      local a, b = trimmed:find(old, 1, true)
      -- the alias and the brackets stay; another spelling of the target becomes the plain id
      entry = a and (trimmed:sub(1, a - 1) .. new .. trimmed:sub(b + 1)) or ("[[" .. new .. "]]")
    end
    out[#out + 1] = entry
  end
  return hit and out or nil
end

---The `path=` of a calendar entry under the new id; nil when it names something else.
---@param value string|nil
---@param old string
---@param new string
---@return string|nil
local function time_path(value, old, new)
  if value == old then
    return new
  end
  if value and value:sub(1, #old + 1) == old .. "#" then
    return new .. value:sub(#old + 1)
  end
  return nil
end

---Every day file of the vault with an entry on the path.
---@param root string
---@param id string
---@return { area: string, date: string, calendar?: string, path: string }[]
---@return string[] notes
local function days_of(root, id)
  local out, notes = {}, {}
  for _, a in ipairs(vault.areas(root)) do
    for _, calendar in ipairs({ false, "study" }) do
      local cal = calendar or nil
      local dir = te.dir(root, a.name, cal)
      if fsio.is_dir(dir) and not vault.leaves(root, dir) then
        for name, kind in fsio.dir(dir) do
          local date = name:match("^(%d%d%d%d%-%d%d%-%d%d)%.md$")
          local file = dir .. "/" .. name
          local text = kind == "file" and date and fsio.read(file)
          if text and mentions(text, id) then
            local day = te.parse(text, { path = file, area = a.name, date = date, calendar = cal })
            if not day.valid then
              notes[#notes + 1] = ("%s has a line the engine cannot read and is not rewritten"):format(
                day.id
              )
            else
              for _, e in ipairs(day.entries) do
                if time_path(e.path, id, id) then
                  out[#out + 1] = { area = a.name, date = date, calendar = cal, path = file }
                  break
                end
              end
            end
          end
        end
      end
    end
  end
  return out, notes
end

---What renaming the path `id` to `slug` would do.
---@param id string
---@param slug string
---@param opts? { root?: string }
---@return Tasks.PathRenameReport|nil report
---@return string|nil err
---@return table|nil info
---@return table|nil work  # what `rename` writes
function M.preview(id, slug, opts)
  local root, rerr = vault.root(opts or {})
  if not root then
    return nil, rerr, { code = "not_found" }
  end
  local file, ferr = paths.find(id, { root = root })
  if not file then
    return nil, ferr, { code = "not_found" }
  end
  local serr = vault.slug_error("slug", slug)
  if serr then
    return nil, serr, { code = "invalid_argument" }
  end
  if vault.is_reserved_name(slug) then
    return nil,
      ("slug '%s' is a reserved Windows device name"):format(slug),
      { code = "invalid_argument" }
  end
  if slug == file.slug then
    return nil, "the path has that slug already", { code = "invalid_argument" }
  end
  local area = file.area
  local new_id = area .. "/" .. slug
  local to = file.folder and (vault.paths_dir(root, area) .. "/" .. slug .. "/" .. slug .. ".md")
    or (vault.paths_dir(root, area) .. "/" .. slug .. ".md")
  local out = {
    id = id,
    new_id = new_id,
    from = file.path,
    to = to,
    folder = file.folder == true,
    conflicts = {},
    references = {},
    notes = {},
  }
  if
    vault.has_plan_or_project(root, area, slug)
    or scan.find(new_id, { root = root })
    or fsio.is_dir(vault.paths_dir(root, area) .. "/" .. slug)
    or scan.finished_lookup(root)(new_id)
  then
    out.conflicts[1] = { code = "slug-taken", message = new_id .. " is taken already" }
  end

  local work = { root = root, file = file, tasks = {}, arrows = {}, lists = {}, milestones = {} }
  local function reference(kind, rid, path)
    out.references[#out.references + 1] = { kind = kind, id = rid, path = path }
  end
  local file_rel = fsio.norm(file.path):sub(#fsio.norm(root) + 2)
  local to_rel = fsio.norm(to):sub(#fsio.norm(root) + 2)

  local all, scan_errors = scan.all({ root = root })
  if not all then
    return nil, tostring(scan_errors), { code = "io" }
  end
  for _, t in ipairs(all) do
    local point = type(t.point) == "string" and t.point:sub(1, #id + 1) == id .. "#"
    if t.location == "roadmap" then
      local patch = {}
      if point then
        patch.point = new_id .. t.point:sub(#id + 1)
        reference("point", t.id)
      end
      local after = t.repeat_after
      if after == id or (after and after:sub(1, #id + 1) == id .. "#") then
        patch.repeat_after = new_id .. after:sub(#id + 1)
        reference("repeat_after", t.id)
      end
      local refs = replaced(t.refs, id, new_id)
      refs = replaced(refs or t.refs, file_rel, to_rel) or refs
      if refs then
        patch.refs = refs
        reference("refs", t.id)
      end
      if next(patch) then
        work.tasks[#work.tasks + 1] = { id = t.id, path = t.path, patch = patch }
      end
    elseif point then
      out.notes[#out.notes + 1] = ("the finished task %s keeps its point: %s"):format(t.id, t.point)
    end
  end

  local plan_like = {}
  local own = paths.all({ root = root }) or {}
  vim.list_extend(plan_like, own)
  vim.list_extend(plan_like, plans.all({ root = root }) or {})
  vim.list_extend(plan_like, projects.all({ root = root }) or {})
  for _, p in ipairs(plan_like) do
    local patch = {}
    patch.requires = renamed_list(p.path, "requires", id, new_id)
    patch.touches = renamed_list(p.path, "touches", id, new_id)
    if next(patch) then
      work.lists[#work.lists + 1] = { id = p.id, path = p.path, patch = patch }
      reference("requires", p.id)
    end
  end

  local holders = {}
  for _, t in ipairs(all) do
    if t.location == "roadmap" then
      holders[#holders + 1] = { id = t.id, path = t.path }
    end
  end
  vim.list_extend(holders, own)
  for _, h in ipairs(holders) do
    local text = h.path and fsio.read(h.path)
    if text and moves.rename_arrows(text, id, new_id) then
      work.arrows[#work.arrows + 1] = { id = h.id, path = h.path }
      reference("arrow", h.id)
    end
  end

  for _, ms in ipairs(milestones.all({ root = root }) or {}) do
    if vim.tbl_contains(ms.includes, id) then
      work.milestones[#work.milestones + 1] = ms
      reference("milestone", ms.id)
    end
  end

  -- the figures of the path over time and the answers to its questions are kept by its id: without them
  -- every learned point and every question would be new again
  work.history = {}
  local history_dir = learn_history.dir(root)
  if fsio.is_dir(history_dir) and not vault.leaves(root, history_dir) then
    for name, kind in fsio.dir(history_dir) do
      local file_path = history_dir .. "/" .. name
      local text = kind == "file"
        and (name:match("^learn%-%d%d%d%d%-%d%d%.jsonl$") or question_answers.is_file_name(name))
        and fsio.read(file_path)
      if text and text:find('"path":"' .. id .. '"', 1, true) then
        work.history[#work.history + 1] = { path = file_path }
        reference("history", nil, file_path)
      end
    end
  end

  local day_notes
  work.days, day_notes = days_of(root, id)
  vim.list_extend(out.notes, day_notes)
  for _, d in ipairs(work.days) do
    reference("time", nil, d.path)
  end
  for _, doc in ipairs(done_flow.marker_docs({ root = root })) do
    local text = fsio.read(doc)
    if text and mentions(text, id) then
      out.notes[#out.notes + 1] = ("a document names %s and is not rewritten: %s"):format(id, doc)
    end
  end

  out.ok = #out.conflicts == 0
  return out, nil, nil, work
end

---Rewrite the `path=` of the entries of one day. An imported entry that was unchanged stays unchanged: its sum follows.
---@param root string
---@param day { area: string, date: string, calendar?: string }
---@param old string
---@param new string
---@param today string
---@return boolean|nil ok
---@return string|nil err
local function rewrite_day(root, day, old, new, today)
  local r, err = time_write.edit_day(day.area, day.date, function(cur)
    local list = {}
    for _, e in ipairs(cur.entries) do
      local value = time_path(e.path, old, new)
      if value then
        local copy = vim.tbl_extend("force", {}, e)
        copy.path = value
        if copy.sum and copy.sum == te.sum_of(e) then
          copy.sum = te.sum_of(copy)
        end
        e = copy
      end
      list[#list + 1] = e
    end
    return list
  end, { root = root, today = today, calendar = day.calendar })
  if not r then
    return nil, err
  end
  return true
end

---Rename the learning path `id` to `slug` within its area.
---@param id string
---@param slug string
---@param opts? { root?: string, today?: string, index?: boolean, checkpoint_dir?: string, by?: string, force?: boolean, note?: string }
---@return { id: string, new_id: string, from: string, to: string, rewritten: table[], notes: string[] }|nil result
---@return string|nil err
---@return table|nil info
function M.rename(id, slug, opts)
  opts = opts or {}
  local report, err, info, work = M.preview(id, slug, opts)
  if not report or not work then
    return nil, err, info
  end
  if not report.ok then
    return nil, report.conflicts[1].message, { code = "invalid_argument" }
  end
  local root, file = work.root, work.file
  local today = opts.today or model.today()
  local free, gerr, ginfo = require("tasks_nvim.claims").guard(root, id, opts)
  if not free then
    return nil, gerr, ginfo
  end
  if fsio.is_link(file.path) then
    return nil, id .. " is a symbolic link: it is not renamed", { code = "forbidden" }
  end
  local may, may_err, may_info = require("tasks_nvim.sync_guard").may_move(file.path, id)
  if not may then
    return nil, may_err, may_info
  end
  local old_text = fsio.read(file.path)
  if not old_text then
    return nil, "cannot read " .. file.path, { code = "io" }
  end
  local new_id, to = report.new_id, report.to
  local src_dir = file.folder and fsio.dirname(file.path) or nil
  local dst_dir = file.folder and fsio.dirname(to) or nil
  local link_moves = file.folder
      and { { from = src_dir, to = dst_dir }, { from = file.path, to = to } }
    or { { from = file.path, to = to } }
  local new_text = fm.update_text(old_text, { { "updated", today } }) or old_text
  new_text = moves.rename_arrows(new_text, id, new_id) or new_text
  new_text = relink.rewrite(new_text, fsio.dirname(file.path), fsio.dirname(to), link_moves)

  local tracked = { vault.index_path(root, file.area) }
  for _, list in ipairs({
    work.tasks,
    work.arrows,
    work.lists,
    work.milestones,
    work.days,
    work.history,
  }) do
    for _, item in ipairs(list) do
      if item.path ~= file.path then
        tracked[#tracked + 1] = item.path
      end
    end
  end
  local cp, cerr = checkpoint.create(tracked, { dir = opts.checkpoint_dir })
  if not cp then
    return nil, "cannot snapshot before renaming: " .. tostring(cerr), { code = "io" }
  end

  local moved = false
  local rewritten = {}
  local function execute()
    if fsio.read(file.path) ~= old_text then
      return nil, id .. " changed while it was being renamed; nothing was changed, run it again"
    end
    if file.folder then
      local ok, rn = fsio.rename(src_dir, dst_dir)
      if not ok then
        return nil, "cannot move " .. src_dir .. ": " .. tostring(rn)
      end
      moved = "folder"
      local inner = dst_dir .. "/" .. vim.fs.basename(file.path)
      local ok2, rn2 = fsio.rename(inner, to)
      if not ok2 then
        return nil, "cannot rename " .. inner .. ": " .. tostring(rn2)
      end
      moved = "inner"
    else
      local ok, cr = fsio.create_exclusive(to, new_text)
      if not ok then
        return nil, "cannot create " .. to .. ": " .. tostring(cr)
      end
      moved = "copy"
      local removed, rm = fsio.remove(file.path)
      if not removed then
        return nil, "cannot remove " .. file.path .. ": " .. tostring(rm)
      end
      moved = "file"
    end
    local wrote, werr = fsio.write_atomic(to, new_text)
    if not wrote then
      return nil, "cannot write " .. to .. ": " .. tostring(werr)
    end
    local function note(kind, rid)
      rewritten[#rewritten + 1] = { kind = kind, id = rid }
    end
    -- the plain files first: `mutate.set` judges a `point:` against the path that now exists
    for _, l in ipairs(work.lists) do
      local path = l.path == file.path and to or l.path
      local patch = {}
      for key, value in pairs(l.patch) do
        patch[#patch + 1] = { key, value }
      end
      patch[#patch + 1] = { "updated", today }
      local ok, uerr = fsio.with_lock(path, function()
        return fsio.update_frontmatter(path, patch)
      end)
      if not ok then
        return nil, "cannot rewrite " .. path .. ": " .. tostring(uerr)
      end
      note("requires", l.id)
    end
    for _, t in ipairs(work.tasks) do
      local r, serr = require("tasks_nvim.mutate").set(
        t.id,
        t.patch,
        { root = root, today = today, index = false, claims_guard = false }
      )
      if not r then
        return nil, "cannot rewrite " .. t.id .. ": " .. tostring(serr)
      end
      note("task", t.id)
    end
    for _, a in ipairs(work.arrows) do
      if a.path ~= file.path then
        local ok, uerr = fsio.with_lock(a.path, function()
          local text = fsio.read(a.path)
          local new = text and moves.rename_arrows(text, id, new_id)
          if not new then
            return true
          end
          return fsio.write_atomic(a.path, new)
        end)
        if not ok then
          return nil, "cannot rewrite " .. a.path .. ": " .. tostring(uerr)
        end
        note("arrow", a.id)
      end
    end
    for _, ms in ipairs(work.milestones) do
      local r, serr = milestones.set(
        ms.id,
        { includes = replaced(ms.includes, id, new_id) },
        { root = root, today = today }
      )
      if not r then
        return nil, "cannot rewrite " .. ms.id .. ": " .. tostring(serr)
      end
      note("milestone", ms.id)
    end
    for _, d in ipairs(work.days) do
      local ok, uerr = rewrite_day(root, d, id, new_id, today)
      if not ok then
        return nil, "cannot rewrite " .. d.path .. ": " .. tostring(uerr)
      end
      note("time", d.area .. "/" .. d.date)
    end
    for _, h in ipairs(work.history) do
      local ok, uerr = fsio.with_lock(h.path, function()
        local text = fsio.read(h.path)
        if not text then
          return nil, "cannot read it"
        end
        -- an id holds no `%`: it can be the replacement as it is
        local new = text:gsub(vim.pesc('"path":"' .. id .. '"'), '"path":"' .. new_id .. '"')
        return fsio.write_atomic(h.path, new)
      end)
      if not ok then
        return nil, "cannot rewrite " .. h.path .. ": " .. tostring(uerr)
      end
      note("history", vim.fs.basename(h.path))
    end
    if opts.index ~= false then
      local res, ierr = index.write_area(file.area, { root = root })
      if not res then
        return nil, "cannot regenerate the index of " .. file.area .. ": " .. tostring(ierr)
      end
    end
    return true
  end

  local called, ok, xerr = pcall(execute)
  if not called then
    ok, xerr = nil, tostring(ok)
  end
  if not ok then
    local stuck = {}
    local function back(fn, ...)
      local done, res, berr = pcall(fn, ...)
      if not (done and res) then
        stuck[#stuck + 1] = tostring(berr or res)
      end
    end
    if moved == "inner" then
      back(fsio.rename, to, dst_dir .. "/" .. vim.fs.basename(file.path))
    end
    if moved == "inner" or moved == "folder" then
      back(fsio.rename, dst_dir, src_dir)
      back(fsio.write_atomic, file.path, old_text)
    elseif moved == "file" then
      back(fsio.create_exclusive, file.path, old_text)
      if fsio.is_file(file.path) then
        back(fsio.remove, to)
      end
    elseif moved == "copy" then
      back(fsio.remove, to)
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
    return nil, msg, { code = "io" }
  end
  checkpoint.discard(cp)

  local notes = vim.deepcopy(report.notes)
  if not require("tasks_nvim.claims").rename(root, id, new_id) then
    notes[#notes + 1] = "the claim of " .. id .. " could not be moved to " .. new_id
  end
  local relinked = relink.follow(root, link_moves, { skip = { to } })
  for _, e in ipairs(relinked.errors) do
    notes[#notes + 1] = "a link to the path was not moved along: " .. e
  end
  local _, refresh_notes = done_flow.refresh_marker_docs({ root = root })
  vim.list_extend(notes, refresh_notes or {})
  return {
    id = id,
    new_id = new_id,
    from = file.path,
    to = to,
    rewritten = rewritten,
    notes = notes,
  }
end

return M
