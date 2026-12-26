---@module 'tasks_nvim.merge'
-- lua/tasks_nvim/merge.lua -- `tasks merge`: fold several acceptance tasks into one collection round.
--
-- The rules are those of `TOOLS/abnahme-merge` of the tasks-vault (`lib.mjs`, tested by `lib.test.mjs`), applied to the
-- ids the caller names (`tasks merge <target>|--new=<area> "<title>" <id> <id> ...`):
--
--   * the `## Akzeptanz` of every member goes under `### <title>` with `Herkunft: \`<id>\`` into the target, word for
--     word (a member without boxes gets one box from its summary);
--   * `after` / `blocked_by` of other open tasks that name a member name the target instead;
--   * the members are finished with `done_in` and never close a plan with them (`keep_plan`);
--   * every touched plan gets one note.
--
-- Two phases: `plan` reads the vault and judges EVERYTHING (nothing is written, so a refusal leaves the vault as it
-- was), `apply` then writes in an order that keeps one rule at every moment: a member is only finished after its
-- acceptance stands in the target. A run that stops half way is continued by calling the same command again: members
-- already in the target are not added twice, members already finished into it are skipped (their plans still get the
-- note), a target made by the first call is found again by its title and its `Herkunft` lines. A member whose acceptance
-- is no longer the one in the target is refused: finishing it would lose the change.
-- @scans-data: reads the task files of the vault it is given

local M = {}

local claims = require("tasks_nvim.claims")
local fm = require("lib.nvim.markdown.frontmatter")
local fsio = require("tasks_nvim.fsio")
local model = require("tasks_nvim.model")
local ops = require("tasks_nvim.ops")
local scan = require("tasks_nvim.scan")
local sections = require("tasks_nvim.sections")
local vault = require("tasks_nvim.vault")

---Where a task may run: `on-workstation`, `not-on-workstation` or neither (MASCHINE-05).
---@param t Tasks.Task
---@return string place  # "on", "not" or "any"
function M.place(t)
  local on, off = false, false
  for _, tag in ipairs(t.tags or {}) do
    on = on or tag == "on-workstation"
    off = off or tag == "not-on-workstation"
  end
  if on and off then
    return "both"
  end
  return on and "on" or (off and "not" or "any")
end

---The words that mark the finished members; `done_in` of a member names the target after them.
M.DONE_IN = "aufgegangen in %s (Sammel-Abnahme)"

---The tag every collection carries, and the tags of the members that are dropped on the way.
M.TAG = "needs-live-test"
local DROP_TAGS = { ["est-auto"] = true, checklist = true }

local EFFORT_DAYS = { XS = 0.25, S = 0.5, M = 1, L = 3, XL = 5 }

---@param days number
---@return string
local function bucket(days)
  if days <= 0.25 then
    return "XS"
  elseif days <= 0.5 then
    return "S"
  elseif days <= 1.5 then
    return "M"
  elseif days <= 4 then
    return "L"
  end
  return "XL"
end

---The mark of a line that is a box (`- [ ]`, also with `*`, `+`, `1.` or `1)`), with the text on both sides of it.
---@param line string
---@return string|nil mark  # " ", "x", "X" or "-"
---@return string|nil before
---@return string|nil after
local function box_of(line)
  local before, mark, after = line:match("^(%s*[-*+]%s+%[)([ xX%-])(%].*)$")
  if not before then
    before, mark, after = line:match("^(%s*%d+[.)]%s+%[)([ xX%-])(%].*)$")
  end
  return mark, before, after
end

---The acceptance of a member as written: its `## Akzeptanz` when that holds a box, else one box made of its summary.
---@param t Tasks.Task
---@param text string
---@return string
local function acceptance_of(t, text)
  local a = sections.get(text, "## Akzeptanz") or ""
  for line in (a .. "\n"):gmatch("([^\n]*)\n") do
    if box_of(line) then
      return a
    end
  end
  return "- [ ] " .. (t.summary ~= "" and t.summary or t.title)
end

---The lines of an acceptance that say something, without the white space at their end.
---@param text string
---@return string[]
local function said_lines(text)
  local out = {}
  for line in (fsio.lf(text) .. "\n"):gmatch("([^\n]*)\n") do
    line = line:gsub("%s+$", "")
    if line ~= "" then
      out[#out + 1] = line
    end
  end
  return out
end

---What stands in `text` under the `Herkunft` line of the member `id`: its lines up to the block of the next member or
---the next section. nil when it has no such line.
---@param text string
---@param id string
---@return string[]|nil
local function block_of(text, id)
  local origin = ("Herkunft: `%s`"):format(id)
  local out
  for _, line in ipairs(said_lines(text)) do
    if out then
      if line:match("^## ") then
        return out
      elseif line:match("^Herkunft: `") then
        -- the heading above it belongs to that member
        if (out[#out] or ""):match("^### ") then
          out[#out] = nil
        end
        return out
      end
      out[#out + 1] = line
    elseif vim.startswith(line, origin) then
      out = {}
    end
  end
  return out
end

---Whether the block of a member in the target still says what the member says. A box the target has ticked or dropped
---is work on the round, no change of the member; a box the member has ticked is one.
---@param own string  # the acceptance of the member
---@param block string[]
---@return boolean
local function same_acceptance(own, block)
  local lines = said_lines(own)
  if #lines ~= #block then
    return false
  end
  for i, line in ipairs(lines) do
    if line ~= block[i] then
      local mark, before, after = box_of(line)
      local _, their_before, their_after = box_of(block[i])
      if mark ~= " " or before ~= their_before or after ~= their_after then
        return false
      end
    end
  end
  return true
end

---Count the boxes of an acceptance text.
---@param text string
---@return integer open
---@return integer done
local function boxes(text)
  local a = sections.get(text, "## Akzeptanz") or ""
  local open, done = 0, 0
  for line in (a .. "\n"):gmatch("([^\n]*)\n") do
    local mark = box_of(line)
    if mark == " " then
      open = open + 1
    elseif mark == "x" or mark == "X" then
      done = done + 1
    end
  end
  return open, done
end

---Fields of a new collection derived from its members: smallest `prio`, largest `value`, the sum of the efforts as one
---size, the union of tags and categories, `after` of the members that is no member. Nothing is guessed: a field no
---member has stays out. The size never goes past `L`, as in the Node tool.
---@param members Tasks.Task[]
---@return table fields
---@return boolean machine_conflict
function M.fields(members)
  local ids, tags, category, after = {}, {}, {}, {}
  for _, m in ipairs(members) do
    ids[m.id] = true
  end
  local tag_set, cat_set, after_set = {}, {}, {}
  local prio, value, days = nil, nil, 0
  for _, m in ipairs(members) do
    for _, tag in ipairs(m.tags or {}) do
      if not DROP_TAGS[tag] and not tag_set[tag] then
        tag_set[tag] = true
        tags[#tags + 1] = tag
      end
    end
    for _, c in ipairs(m.category or {}) do
      if not cat_set[c] then
        cat_set[c] = true
        category[#category + 1] = c
      end
    end
    for _, a in ipairs(m.after or {}) do
      if not ids[a] and not after_set[a] then
        after_set[a] = true
        after[#after + 1] = a
      end
    end
    if m.prio and (not prio or m.prio < prio) then
      prio = m.prio
    end
    if m.value and (not value or m.value > value) then
      value = m.value
    end
    days = days + (model.effort_days(m.effort) or EFFORT_DAYS[m.effort or ""] or 0.25)
  end
  if not tag_set[M.TAG] then
    tags[#tags + 1] = M.TAG
  end
  table.sort(tags)
  table.sort(category)
  local effort = bucket(days)
  return {
    prio = prio,
    value = value,
    effort = effort == "XL" and "L" or effort,
    tags = tags,
    category = category,
    after = after,
  },
    tag_set["on-workstation"] == true and tag_set["not-on-workstation"] == true
end

---The id list with every member replaced by the target (each once, never the task itself); nil when nothing changes.
---@param list string[]
---@param map table<string, string>
---@param self string
---@return string[]|nil
function M.repoint(list, map, self)
  local hit = false
  for _, x in ipairs(list) do
    if map[x] then
      hit = true
    end
  end
  if not hit then
    return nil
  end
  local out, seen = {}, {}
  for _, x in ipairs(list) do
    local y = map[x] or x
    if y ~= self and not seen[y] then
      seen[y] = true
      out[#out + 1] = y
    end
  end
  return out
end

---The section blocks a member adds: `### <title>`, `Herkunft: \`<id>\``, its boxes.
---@param m { task: Tasks.Task, text: string }
---@param day? string  # set when the member joins a round that exists (`dazugekommen am`)
---@return string
local function member_block(m, day)
  local origin = ("Herkunft: `%s`"):format(m.task.id)
  if day then
    origin = ("%s (dazugekommen am %s)"):format(origin, day)
  end
  return ("### %s\n\n%s\n\n%s"):format(m.task.title, origin, acceptance_of(m.task, m.text))
end

---The body of a new collection (German, like the task files it replaces).
---@param area string
---@param members { task: Tasks.Task, text: string }[]
---@param fields table
---@param day string
---@param overrides string[]  # one line each: a claim that was passed
---@param target_plan? string  # the plan the collection itself belongs to (its members' plan notes are left out)
---@return string
function M.body(area, members, fields, day, overrides, target_plan)
  local acc, plans, order = {}, {}, {}
  for _, m in ipairs(members) do
    acc[#acc + 1] = member_block(m)
    local plan = m.task.plan
    if plan and plan ~= target_plan then
      local key = plan .. "#" .. (m.task.phase or "-")
      if not plans[key] then
        plans[key] = {}
        order[#order + 1] = key
      end
      table.insert(plans[key], m.task.id)
    end
  end
  local after = ""
  if #fields.after > 0 then
    local names = {}
    for _, a in ipairs(fields.after) do
      names[#names + 1] = ("`%s`"):format(a)
    end
    after = ("\n\nVoraussetzungen der Einzel-Tasks (weich, stehen auch in `after`): %s."):format(
      table.concat(names, ", ")
    )
  end
  local context = ("Sammel-Abnahme, angelegt am %s: statt vieler einzelner Abnahme-Listen eine Runde. Darin aufgegangen sind %d Einzel-Tasks; sie sind mit `tasks done --done-in` geschlossen und im Backlog von %s nachzulesen (Kontext, Verlauf, Anhänge). Jede Unterüberschrift unten nennt ihre Herkunft, die Checkboxen sind wörtlich übernommen.%s"):format(
    day,
    #members,
    area,
    after
  )
  local notes = {
    "- Befunde der Runde werden eigene Bug-Tasks (`--kind=bug`); hier nur abhaken und die ID dazuschreiben.",
    "- Ein Punkt, der sich nicht abnehmen lässt (Gerät fehlt, Feature noch nicht gebaut), bekommt `[-]` mit Grund.",
  }
  if #order > 0 then
    local lines = {}
    for _, key in ipairs(order) do
      local plan, phase = key:match("^(.*)#(.*)$")
      local ids = {}
      for _, id in ipairs(plans[key]) do
        ids[#ids + 1] = ("`%s`"):format(id)
      end
      lines[#lines + 1] = ("- Plan `%s` (Phase `%s`): %s"):format(
        plan,
        phase,
        table.concat(ids, ", ")
      )
    end
    notes[#notes + 1] = "- Die Einzel-Tasks gehörten auch zu diesen Plänen; deren Abnahme gilt erst mit dieser Runde als erledigt:\n"
      .. table.concat(lines, "\n")
  end
  for _, line in ipairs(overrides) do
    notes[#notes + 1] = "- " .. line
  end
  return ("## Kontext\n\n%s\n\n## Akzeptanz\n\n%s\n\n## Notizen\n\n%s\n"):format(
    context,
    table.concat(acc, "\n\n"),
    table.concat(notes, "\n")
  )
end

---The text of an existing round with the blocks of `members` added before its `## Notizen` (else at the end).
---@param text string  # the body of the round
---@param members { task: Tasks.Task, text: string }[]
---@param day string
---@return string
function M.append(text, members, day)
  local blocks = {}
  for _, m in ipairs(members) do
    blocks[#blocks + 1] = member_block(m, day)
  end
  local add = table.concat(blocks, "\n\n")
  local function join(head, tail)
    head = head:gsub("%s+$", "")
    tail = tail:gsub("^%s+", "")
    return (head ~= "" and (head .. "\n\n") or "")
      .. add
      .. (tail ~= "" and ("\n\n" .. tail) or "")
      .. "\n"
  end
  -- the points belong at the end of `## Akzeptanz`, whatever sections stand after it
  local at = text:find("\n## Akzeptanz[ \t]*\n") or (text:find("^## Akzeptanz[ \t]*\n") and 0)
  if at then
    local from = at == 0 and 1 or at + 1
    local nxt = text:find("\n## ", from + 3, true)
    if nxt then
      return join(text:sub(1, nxt - 1), text:sub(nxt + 1))
    end
    return join(text, "")
  end
  -- no `## Akzeptanz` yet: made before `## Notizen` (else at the end)
  local heading = "## Akzeptanz\n\n"
  local n = text:find("\n## Notizen[ \t]*\n") or (text:find("^## Notizen[ \t]*\n") and 0)
  if not n then
    return (text:gsub("%s+$", "")) .. "\n\n" .. heading .. add .. "\n"
  end
  local head = n == 0 and "" or text:sub(1, n - 1):gsub("%s+$", "")
  local rest = n == 0 and text or text:sub(n + 1)
  return (head ~= "" and (head .. "\n\n") or "") .. heading .. add .. "\n\n" .. rest
end

---The note a plan gets: which collection took over which of its tasks.
---@param day string
---@param targets table<string, string[]>
---@param order string[]
---@return string
function M.plan_note(day, targets, order)
  local lines = {}
  for _, target in ipairs(order) do
    local ids = {}
    for _, id in ipairs(targets[target]) do
      ids[#ids + 1] = ("`%s`"):format(id)
    end
    lines[#lines + 1] = ("  - `%s` übernimmt %s"):format(target, table.concat(ids, ", "))
  end
  return ("- %s: Abnahme-Tasks dieses Plans sind in Sammel-Abnahmen aufgegangen und mit `done --done-in` geschlossen; ihre Abnahme gilt erst mit der jeweiligen Runde als erledigt:\n%s\n"):format(
    day,
    table.concat(lines, "\n")
  )
end

---Add `note` at the end of the `## Notizen` section of a plan text (the section is made when missing).
---@param text string
---@param note string
---@return string
function M.insert_note(text, note)
  if fsio.eol_of(text) == "\r\n" then
    -- the headings are matched on LF; the file keeps its own line ending
    return (M.insert_note(fsio.lf(text), note):gsub("\n", "\r\n"))
  end
  local at = text:find("\n## Notizen[ \t]*\n")
  if not at then
    return (text:gsub("%s+$", "")) .. "\n\n## Notizen\n\n" .. note
  end
  local head = text:sub(1, at - 1)
  local rest = text:sub(at):gsub("^\n## Notizen[ \t]*\n%s*", "")
  local nxt = rest:find("\n## ") or (rest:find("^## ") and 0)
  local own = nxt == nil and rest or rest:sub(1, math.max(nxt - 1, 0))
  local tail = nxt == nil and "" or (nxt == 0 and rest or rest:sub(nxt + 1))
  own = own:gsub("%s+$", "")
  return head
    .. "\n## Notizen\n\n"
    .. (own ~= "" and (own .. "\n") or "")
    .. note
    .. (tail ~= "" and ("\n" .. tail) or "")
end

---The finished task `id` when it went into `target`.
---@param root string
---@param id string
---@param target string
---@return Tasks.Task|nil
local function merged_into(root, id, target)
  local want = M.DONE_IN:format(target)
  for _, t in ipairs(scan.find_done_all(id, { root = root })) do
    if (t.done_in or ""):find(want, 1, true) then
      return t
    end
  end
  return nil
end

---Those of `ids` no note of the plan names as taken over by `target` yet.
---@param text string  # the plan
---@param target string|nil  # nil: a collection that is still to be made
---@param ids string[]
---@return string[]
local function not_noted(text, target, ids)
  local taken = ""
  if target then
    local marker = ("`%s` übernimmt "):format(target)
    for line in (text .. "\n"):gmatch("([^\n]*)\n") do
      local _, stop = line:find(marker, 1, true)
      if stop then
        taken = taken .. line:sub(stop + 1) .. "\n"
      end
    end
  end
  return vim.tbl_filter(function(id)
    return not taken:find(("`%s`"):format(id), 1, true)
  end, ids)
end

---The operation that makes a new collection (its fields come from the members, its body holds their acceptance).
---@param plan table
---@return table op
local function new_op(plan)
  local f = plan.fields
  local fields = {
    kind = "task",
    effort = f.effort,
    actor = plan.actor,
    tags = f.tags,
    summary = ("%d Handabnahmen in einer Runde, statt einzeln."):format(#plan.members),
  }
  if f.prio then
    fields.prio = f.prio
  end
  if f.value then
    fields.value = f.value
  end
  if #f.category > 0 then
    fields.category = f.category
  end
  if #f.after > 0 then
    fields.after = f.after
  end
  if plan.plan_id then
    fields.plan = plan.plan_id
    fields.phase = plan.phase
  end
  local body = M.body(plan.new.area, plan.members, f, plan.today, plan.overrides, plan.plan_id)
  return { op = "new", area = plan.new.area, title = plan.new.title, fields = fields, body = body }
end

---@class Tasks.MergeOpts
---@field root string
---@field today string
---@field ids string[]            # the members
---@field target? string          # an open task that takes them
---@field new? { area: string, title: string }  # or a collection to make
---@field by? string
---@field force? boolean
---@field note? string

---Judge a merge without writing anything.
---@param opts Tasks.MergeOpts
---@return table|nil plan
---@return string|nil err      # the arguments are wrong (usage)
function M.plan(opts)
  local root = opts.root
  if (opts.target == nil) == (opts.new == nil) then
    return nil, "name either an existing target or --new=<area> <title>"
  end
  local seen, ids = {}, {}
  for _, id in ipairs(opts.ids or {}) do
    if not id:match("^[^/%s]+/[^/%s]+$") then
      return nil, ("not a task id (<area>/<slug>): %s"):format(id)
    end
    if seen[id] then
      return nil, ("the task is named twice: %s"):format(id)
    end
    seen[id] = true
    ids[#ids + 1] = id
  end
  if #ids == 0 or (opts.new and #ids < 2) then
    return nil,
      opts.new and "a new collection needs at least two tasks" or "name the tasks to merge"
  end
  if opts.target and seen[opts.target] then
    return nil, "the target is one of the tasks to merge"
  end
  local by = opts.by or claims.default_name()
  local force = opts.force == true
  local note = opts.note
  if force and (type(note) ~= "string" or vim.trim(note) == "") then
    return nil, "--force needs --note=<why>"
  end

  local tasks = assert(scan.all({ root = root }))
  local by_id = {}
  for _, t in ipairs(tasks) do
    by_id[t.id] = t
  end
  local plan = {
    root = root,
    today = opts.today,
    by = by,
    force = force,
    note = note,
    members = {},
    skipped = {},
    refusals = {},
    repoints = {},
    plan_notes = {},
    overrides = {},
    warnings = {},
  }
  local function refuse(id, why)
    plan.refusals[#plan.refusals + 1] = { id = id, why = why }
  end

  -- the target
  local target_task
  if opts.new then
    if not vault.has_area(root, opts.new.area) then
      return nil, "unknown area: " .. opts.new.area
    end
    if vim.trim(opts.new.title or "") == "" then
      return nil, "a new collection needs a title"
    end
    plan.new = opts.new
    -- a call that stopped half way made the collection already: found again by its title and its members
    local slug = (opts.new.title:lower():gsub("[^%w]+", "-"):gsub("^%-+", ""):gsub("%-+$", ""))
    for _, t in ipairs(tasks) do
      if t.area == opts.new.area and t.title == opts.new.title and t.status == "open" then
        local text = fsio.read(t.path) or ""
        for _, id in ipairs(ids) do
          if text:find(("Herkunft: `%s`"):format(id), 1, true) then
            target_task = t
            break
          end
        end
      end
      if target_task then
        break
      end
    end
    plan.slug = slug
  else
    target_task = by_id[opts.target]
    if not target_task then
      return nil, "no open task " .. opts.target
    end
  end
  plan.resume = opts.new ~= nil and target_task ~= nil
  local target_text
  if target_task then
    target_text = fsio.read(target_task.path) or ""
    if target_task.status ~= "open" and target_task.status ~= "doing" then
      refuse(target_task.id, "the target is " .. tostring(target_task.status) .. ", not open")
    end
    if target_task.sheets then
      refuse(target_task.id, "the target holds a test sheet block")
    end
    local ok, gerr = claims.guard(root, target_task.id, { by = by, force = force, note = note })
    if not ok then
      refuse(target_task.id, tostring(gerr))
    elseif force then
      local before =
        claims.overridden(root, target_task.id, { by = by, force = force, note = note })
      if before then
        plan.overrides[#plan.overrides + 1] = ("Fremder Claim von %s auf %s übergangen: %s"):format(
          before.by,
          target_task.id,
          vim.trim(note)
        )
      end
    end
    plan.target = target_task.id
  end

  -- every other open task: who waits on whom
  local hard_blockers = {}
  for _, t in ipairs(tasks) do
    if not seen[t.id] and t.id ~= (target_task and target_task.id) then
      for _, b in ipairs(t.blocked_by or {}) do
        hard_blockers[b] = hard_blockers[b] or t.id
      end
    end
  end
  local plan_open = {}
  for _, t in ipairs(tasks) do
    if t.plan then
      plan_open[t.plan] = (plan_open[t.plan] or 0) + 1
    end
  end

  -- the members
  local members = {}
  local finished = {} ---@type table<string, Tasks.Task>  # those an earlier call finished into the target
  for _, id in ipairs(ids) do
    local t = by_id[id]
    if not t then
      finished[id] = target_task and merged_into(root, id, target_task.id) or nil
      if finished[id] then
        plan.skipped[#plan.skipped + 1] = id
      else
        refuse(id, "no open task")
      end
    else
      local text = fsio.read(t.path) or ""
      local open_boxes, done_boxes = boxes(text)
      local why
      if t.status ~= "open" then
        why = "status is " .. tostring(t.status) .. ", only an open task can be merged"
      elseif t.kind and t.kind ~= "task" then
        why = "kind is " .. t.kind .. ", only a task is an acceptance"
      elseif model.actor(t) == "cdx" or model.actor(t) == "pair" then
        why = "actor is " .. model.actor(t) .. ", an agent's work is no hand acceptance"
      elseif t.sheets then
        why = "it holds a test sheet block: the sheet hangs on its file"
      elseif t.folder then
        why = "it is a folder task: its attachments hang on its folder"
      elseif #(t.blocked_by or {}) > 0 then
        why = "it waits on " .. table.concat(t.blocked_by, ", ") .. " (blocked_by)"
      elseif open_boxes == 0 and done_boxes > 0 then
        why = "every box is ticked: it is finished, not an acceptance to carry over"
      elseif t.slug:match("^abnahme%-runde%-") then
        why = "it is a collection already"
      end
      if not why then
        -- what `done` would refuse half way through the merge: judged before anything is written
        local may, may_err = require("tasks_nvim.sync_guard").may_move(t.path, id)
        if not may then
          why = tostring(may_err)
        end
      end
      if why then
        refuse(id, why)
      else
        local ok, gerr = claims.guard(root, id, { by = by, force = force, note = note })
        if not ok then
          refuse(id, tostring(gerr))
        elseif force then
          local before = claims.overridden(root, id, { by = by, force = force, note = note })
          if before then
            plan.overrides[#plan.overrides + 1] = ("Fremder Claim von %s auf %s übergangen: %s"):format(
              before.by,
              id,
              vim.trim(note)
            )
          end
        end
        if hard_blockers[id] and not force then
          refuse(
            id,
            ("it blocks %s (blocked_by): that task would wait for the whole collection (--force --note=)"):format(
              hard_blockers[id]
            )
          )
        elseif hard_blockers[id] then
          plan.overrides[#plan.overrides + 1] = ("%s blockiert %s und wartet jetzt auf die Runde: %s"):format(
            id,
            hard_blockers[id],
            vim.trim(note)
          )
        end
        -- its acceptance stands in the target already: finished now, a later change of it would be lost
        local block = target_text and block_of(target_text, id)
        if block and not same_acceptance(acceptance_of(t, text), block) then
          if not force then
            refuse(
              id,
              ("its acceptance is not the one that stands in %s (changed since): make both the same, or delete its block there and it is added again (--force --note= keeps the one there)"):format(
                target_task.id
              )
            )
          else
            plan.overrides[#plan.overrides + 1] = ("Akzeptanz von %s weicht vom Stand hier ab, der Stand hier gilt: %s"):format(
              id,
              vim.trim(note)
            )
          end
        end
        members[#members + 1] = { task = t, text = text }
      end
    end
  end

  -- a plan must keep an open task: the collection (when it belongs to the plan) or one that is not merged
  local target_plan = target_task and target_task.plan or nil
  local common_plan, common_phase
  -- (a round an earlier call made has its plan already: the members left over do not decide it)
  if opts.new and not target_task and #members > 0 then
    common_plan, common_phase = members[1].task.plan, members[1].task.phase
    for _, m in ipairs(members) do
      if m.task.plan ~= common_plan then
        common_plan, common_phase = nil, nil
        break
      end
      if m.task.phase ~= common_phase then
        common_phase = nil
      end
    end
    target_plan = common_plan
  end
  local per_plan, plan_order = {}, {}
  for _, m in ipairs(members) do
    local p = m.task.plan
    if p and p ~= target_plan then
      if not per_plan[p] then
        per_plan[p] = {}
        plan_order[#plan_order + 1] = p
      end
      table.insert(per_plan[p], m)
    end
  end
  for _, p in ipairs(plan_order) do
    if (plan_open[p] or 0) <= #per_plan[p] then
      local last = per_plan[p][#per_plan[p]]
      refuse(
        last.task.id,
        ("it is the last open task of plan %s: the plan would be left without one"):format(p)
      )
      table.remove(per_plan[p])
    end
  end

  -- members and target run in the same place, or the round would send a task to a machine it must not run on
  do
    local places, order = {}, {}
    local function see(t, what)
      local pl = M.place(t)
      if not places[pl] then
        places[pl] = {}
        order[#order + 1] = pl
      end
      table.insert(places[pl], what)
    end
    for _, m in ipairs(members) do
      see(m.task, m.task.id)
    end
    if target_task then
      see(target_task, target_task.id .. " (the target)")
    end
    if #order > 1 then
      local parts = {}
      for _, pl in ipairs(order) do
        local label = ({
          on = "on-workstation",
          ["not"] = "not-on-workstation",
          any = "no machine tag",
          both = "both machine tags",
        })[pl]
        parts[#parts + 1] = ("%s: %s"):format(label, table.concat(places[pl], ", "))
      end
      refuse(
        target_task and target_task.id or ("%s/%s"):format(opts.new.area, plan.slug),
        "the tasks run in different places, merge them apart (" .. table.concat(parts, "; ") .. ")"
      )
    end
  end

  -- 3: what the target would wait on must not wait on the target (or a member) in turn
  do
    local by_task = by_id
    local member_set = {}
    for _, m in ipairs(members) do
      member_set[m.task.id] = true
    end
    local targets = vim.deepcopy(member_set)
    if target_task then
      targets[target_task.id] = true
    end
    local start = {}
    for _, m in ipairs(members) do
      for _, a in ipairs(m.task.after or {}) do
        if not targets[a] then
          start[a] = m.task.id
        end
      end
    end
    if target_task then
      for _, key in ipairs({ "after", "blocked_by" }) do
        for _, a in ipairs(target_task[key] or {}) do
          if not targets[a] then
            start[a] = target_task.id
          end
        end
      end
    end
    local function reaches(x, seen_x)
      if targets[x] then
        return true
      end
      if seen_x[x] then
        return false
      end
      seen_x[x] = true
      local t = by_task[x]
      if not t then
        return false
      end
      for _, key in ipairs({ "after", "blocked_by" }) do
        for _, y in ipairs(t[key] or {}) do
          if reaches(y, seen_x) then
            return true
          end
        end
      end
      return false
    end
    local names = {}
    for x in pairs(start) do
      names[#names + 1] = x
    end
    table.sort(names)
    for _, x in ipairs(names) do
      local t = by_task[x]
      if t then
        local hit = false
        for _, key in ipairs({ "after", "blocked_by" }) do
          for _, y in ipairs(t[key] or {}) do
            hit = hit or reaches(y, { [x] = true })
          end
        end
        if hit then
          refuse(
            start[x],
            ("the collection would wait on %s, which waits on the collection or on a task folded into it (a cycle)"):format(
              x
            )
          )
        end
      end
    end
  end

  plan.members = members
  if #plan.refusals > 0 then
    return plan, nil
  end

  -- fields of a new collection
  local only = {}
  for _, m in ipairs(members) do
    only[#only + 1] = m.task
  end
  local fields, conflict = M.fields(only)
  if conflict then
    refuse(
      opts.new and ("%s/%s"):format(opts.new.area, plan.slug) or plan.target,
      "the tasks mix on-workstation and not-on-workstation: merge them apart"
    )
    return plan, nil
  end
  plan.fields = fields
  if opts.new then
    local actors, actor = {}, nil
    for _, t in ipairs(only) do
      actors[model.actor(t) or "me"] = true
    end
    for a in pairs(actors) do
      if actor and actor ~= a then
        actor = "me"
        break
      end
      actor = a
    end
    plan.actor = actor or "me"
    plan.plan_id, plan.phase = common_plan, common_phase
    if not target_task then
      -- the door judges the fields (a category nobody defined, a plan that is none) before anything is written
      plan.new_op = new_op(plan)
      local doc, err = ops.run(
        { dry_run = true, ops = { plan.new_op } },
        { root = root, today = opts.today }
      )
      local judged, why = M.entry_ok(doc, err)
      if not judged then
        refuse(
          ("%s/%s"):format(opts.new.area, plan.slug),
          "the collection cannot be made: " .. tostring(why)
        )
        return plan, nil
      end
    end
  end

  -- who waits on a member (the lists are rewritten at the end, when the id of a new collection is known)
  local member_ids = {}
  for _, m in ipairs(members) do
    member_ids[m.task.id] = true
  end
  for _, t in ipairs(tasks) do
    if not seen[t.id] and t.id ~= plan.target then
      for _, key in ipairs({ "after", "blocked_by" }) do
        for _, x in ipairs(t[key] or {}) do
          if member_ids[x] then
            plan.repoints[#plan.repoints + 1] = { id = t.id, key = key, list = t[key] }
            -- this task is written too: a claim on it must not stop the merge half way
            local ok, gerr = claims.guard(root, t.id, { by = by, force = force, note = note })
            if not ok then
              refuse(t.id, tostring(gerr))
            end
            break
          end
        end
      end
    end
  end
  if #plan.refusals > 0 then
    return plan, nil
  end

  -- the notes of the plans: of the members, and of those an earlier call finished before it came to the notes
  local noted_order, ids_by_plan = {}, {}
  for _, id in ipairs(ids) do
    local t = by_id[id] or finished[id]
    local p = t and t.plan
    if p and p ~= target_plan then
      if not ids_by_plan[p] then
        ids_by_plan[p] = {}
        noted_order[#noted_order + 1] = p
      end
      table.insert(ids_by_plan[p], id)
    end
  end
  for _, p in ipairs(noted_order) do
    local found = require("tasks_nvim.plans").find(p, { root = root })
    if found then
      local missing = not_noted(fsio.read(found.path) or "", plan.target, ids_by_plan[p])
      if #missing > 0 then
        plan.plan_notes[#plan.plan_notes + 1] = { plan = p, path = found.path, ids = missing }
      end
    elseif per_plan[p] then
      plan.warnings[#plan.warnings + 1] = ("plan %s not found: its tasks are merged without a note there"):format(
        p
      )
    end
  end
  plan.target_text = target_text
  plan.target_task = target_task
  return plan, nil
end

---@param doc table|nil
---@param err any
---@return boolean ok
---@return string|nil message
function M.entry_ok(doc, err)
  if not doc then
    return false,
      type(err) == "table" and tostring(err.message or vim.inspect(err)) or tostring(err)
  end
  local entry = doc.results and doc.results[1]
  if not entry then
    return false, "no result"
  end
  if entry.ok then
    return true, nil, entry
  end
  local e = entry.error or {}
  return false, ("%s: %s"):format(tostring(e.code), tostring(e.message))
end

---Write what `plan` judged, in the order that never leaves a member finished without its acceptance in the target.
---Stops at the first failure and says what was done; the same call again continues.
---@param plan table  # from `plan` without refusals
---@return { done: string[], failed: string|nil, id: string }
function M.apply(plan)
  local root = plan.root
  local log = { done = {}, id = plan.target }
  local function say(line)
    log.done[#log.done + 1] = line
  end
  local function run(op)
    if op.op ~= "new" then -- only an operation on an open task carries who acts
      op.by, op.force = plan.by, plan.force or nil
      op.note = plan.force and plan.note or nil
    end
    return ops.run({ ops = { op } }, { root = root, today = plan.today })
  end
  local function fail(what, msg)
    log.failed = ("%s: %s"):format(what, msg)
    return log
  end

  local members = plan.members
  local target_id = plan.target
  -- 1. the target holds every acceptance first
  if plan.new and not plan.target_task then
    local doc, err = run(plan.new_op)
    local ok, msg, entry = M.entry_ok(doc, err)
    if not ok then
      return fail("creating " .. plan.new.title, msg or "?")
    end
    target_id = entry.id
    log.id = target_id
    say("created\t" .. target_id)
  else
    local target_task = assert(plan.target_task, "an existing target")
    local text = fsio.read(target_task.path) or ""
    local fresh = {}
    for _, m in ipairs(members) do
      if not text:find(("Herkunft: `%s`"):format(m.task.id), 1, true) then
        fresh[#fresh + 1] = m
      end
    end
    if #fresh > 0 then
      local parsed = fm.parse(text)
      -- `set_body` takes LF only (a CR is a control character there) and keeps the file's own line ending
      local body = fsio.lf(parsed and parsed.body or text)
      local doc, err = run({
        op = "set_body",
        id = target_id,
        body = M.append(body, fresh, plan.today),
        if_match = fsio.etag(text),
      })
      local ok, msg = M.entry_ok(doc, err)
      if not ok then
        return fail("adding to " .. target_id, msg or "?")
      end
      say(("appended\t%s\t%d"):format(target_id, #fresh))
    end
    -- what the members wait for, the target now waits for; a member it waited on itself is gone from its lists
    local member_set = {}
    for _, m in ipairs(members) do
      member_set[m.task.id] = true
    end
    local merged, have = {}, {}
    for _, a in ipairs(target_task.after or {}) do
      if not member_set[a] and not have[a] then
        have[a] = true
        merged[#merged + 1] = a
      end
    end
    for _, a in ipairs(plan.fields and plan.fields.after or {}) do
      if not have[a] and a ~= target_id and not member_set[a] then
        have[a] = true
        merged[#merged + 1] = a
      end
    end
    local patch = {}
    if table.concat(merged, "\0") ~= table.concat(target_task.after or {}, "\0") then
      patch.after = merged
    end
    local blocked = {}
    for _, a in ipairs(target_task.blocked_by or {}) do
      if not member_set[a] then
        blocked[#blocked + 1] = a
      end
    end
    if #blocked ~= #(target_task.blocked_by or {}) then
      patch.blocked_by = blocked
    end
    if next(patch) then
      local doc, err = run({ op = "set", id = target_id, patch = patch })
      local ok, msg = M.entry_ok(doc, err)
      if not ok then
        return fail("waiting lists of " .. target_id, msg or "?")
      end
      say("after\t" .. target_id)
    end
  end
  -- the passed claims are part of the target's record (a new collection has them in its body already)
  if plan.target_task then
    local text = fsio.read(plan.target_task.path) or ""
    for _, line in ipairs(plan.overrides) do
      if not text:find(line, 1, true) then
        local doc, err = run({ op = "append_note", id = target_id, text = line })
        local ok, msg = M.entry_ok(doc, err)
        if not ok then
          return fail("note on " .. target_id, msg or "?")
        end
      end
    end
  end
  local map = {}
  for _, m in ipairs(members) do
    map[m.task.id] = target_id
  end

  -- 2. the others wait on the target before a member is finished (a finished hard blocker would free them)
  for _, r in ipairs(plan.repoints) do
    -- the list as it stands now, written only on that version: an entry added meanwhile is kept
    local seen = scan.find(r.id, { root = root })
    local text = seen and fsio.read(seen.path)
    local now = text and scan.find(r.id, { root = root })
    local list = M.repoint(now and now[r.key] or {}, map, r.id)
    if list then
      local doc, err = run({
        op = "set",
        id = r.id,
        patch = { [r.key] = list },
        if_match = fsio.etag(text),
      })
      local ok, msg = M.entry_ok(doc, err)
      if not ok then
        return fail(("%s of %s"):format(r.key, r.id), msg or "?")
      end
      say(("repointed\t%s\t%s"):format(r.id, r.key))
    end
  end

  -- 3. finish the members (one that is no longer open was finished by an earlier call)
  local still_open = {}
  for _, t in ipairs(assert(scan.all({ root = root }))) do
    still_open[t.id] = true
  end
  for _, m in ipairs(members) do
    if still_open[m.task.id] then
      -- the token for the version of the file as it stands now (the door refuses a finish on another one)
      local text = fsio.read(m.task.path) or ""
      if acceptance_of(m.task, text) ~= acceptance_of(m.task, m.text) then
        return fail("finishing " .. m.task.id, "its acceptance changed while the merge ran")
      end
      local token = require("tasks_nvim.mutate").confirm_token(m.task.id, fsio.etag(text))
      local doc, err = run({
        op = "done",
        id = m.task.id,
        confirm = token,
        done_in = { M.DONE_IN:format(target_id) },
        keep_plan = true,
      })
      local ok, msg = M.entry_ok(doc, err)
      if not ok then
        return fail("finishing " .. m.task.id, msg or "?")
      end
      say("closed\t" .. m.task.id)
    end
  end

  -- 4. one note per touched plan (no task twice: a call that stopped after it finds the note there)
  for _, pn in ipairs(plan.plan_notes) do
    -- under the lock every writer of a plan takes: the note is added to the text as it is now
    local wrote, werr = fsio.with_lock(pn.path, function()
      local text = fsio.read(pn.path)
      local missing = text and not_noted(text, target_id, pn.ids) or {}
      if #missing == 0 then
        return "nothing"
      end
      local note = M.plan_note(plan.today, { [target_id] = missing }, { target_id })
      if not fsio.write_atomic(pn.path, M.insert_note(text, note)) then
        return nil, "cannot write " .. pn.path
      end
      return "noted"
    end)
    if not wrote then
      return fail("note in plan " .. pn.plan, tostring(werr))
    end
    if wrote == "noted" then
      say("noted\t" .. pn.plan)
    end
  end
  return log
end

return M
