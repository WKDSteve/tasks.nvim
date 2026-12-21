---@module 'tasks_nvim.path_draft'
-- @scans-data: the folders it lists (through `scan` and `check`) are task vaults, never the files of this plugin
---@brief A learning path from a whole draft: checked as `check` checks a path, written only when nothing is wrong.
---@description
--- `path-new <area> --from=<draft.md> [--dry-run]`: the draft is the whole file of the path (frontmatter, sections,
--- the tree of `## Lernpunkte`, `## Level`). It gets the slug `path-new` would give its title (or `--slug`), the
--- keys a new path always has when the draft leaves them out (`status: planning`, `created`, `updated`), and then
--- the findings of `check.path_file_findings` as if the file were already in place: keys, marks, XP, arrows,
--- relative links, levels, images. Any error or warning refuses the draft before anything is written; a hint
--- (`xp-missing`) does not. Every finding names the line of the draft and its code.
--- A point marked `{promote …}` (`{promote effort=S tags=a,b after=<id> actor=cdx area=<area> xp=5}`, every part
--- optional) becomes a task while the path is written (through `tasks_nvim.promote`, so arrow, `point:` and summary are
--- the same as by hand). Every mark is judged before anything is written; the area indexes are written once each.
--- The hint `table-ragged` is the draft's own: a row of a table in `## Notiz im Detail` (the old wording of a note) with
--- more cells than its header, usually a pipe in code that Markdown split (`ls -l | less`).
---
--- Not its job (yet): the operation of `tasks-ops/1`.

local check = require("tasks_nvim.check")
local fm = require("lib.nvim.markdown.frontmatter")
local fsio = require("tasks_nvim.fsio")
local index = require("tasks_nvim.index")
local mdlinks = require("tasks_nvim.mdlinks")
local model = require("tasks_nvim.model")
local mutate = require("tasks_nvim.mutate")
local paths = require("tasks_nvim.paths")
local plans = require("tasks_nvim.plans")
local promote = require("tasks_nvim.promote")
local scan = require("tasks_nvim.scan")
local vault = require("tasks_nvim.vault")
local wikilinks = require("tasks_nvim.wikilinks")

local M = {}

---@class Tasks.PathDraftFinding
---@field code string
---@field severity "error"|"warn"|"info"
---@field line integer   # The line of the draft (1 for a fault of the frontmatter that names no key).
---@field message string

---@class Tasks.PathDraftResult
---@field id? string       # The id the path gets (absent when the draft has no title to make it of).
---@field path? string
---@field slug? string
---@field renamed? boolean # The slug asked for (or made of the title) was taken: `-2`, `-3`, … as `path-new`.
---@field findings Tasks.PathDraftFinding[]  # Errors and warnings: any of them refuses the draft.
---@field hints Tasks.PathDraftFinding[]
---@field written boolean
---@field dry_run boolean
---@field assets string[]  # The images and badges (`assets/...`) copied from beside the draft (or, dry, that would be).
---@field folder boolean   # Written as a folder (`paths/<slug>/<slug>.md`): it carries `assets`.
---@field tasks Tasks.PathDraftTask[]  # The points marked `{promote …}`, in the order of the draft (dry: that would be).
---@field index_error? string  # The tasks are written, an index could not be regenerated.
---@field index string[]   # The areas whose index the tasks rewrite (empty without a `{promote …}`).

---@class Tasks.PathDraftTask
---@field id string
---@field area string
---@field line integer     # The line of the draft.

---The lines before the body of `text` (its frontmatter block), or 0.
---@param text string
---@return integer
local function body_offset(text)
  local parsed = fm.parse(text)
  if not parsed or not parsed.has_block then
    return 0
  end
  local head = text:sub(1, #text - #(parsed.body or ""))
  return select(2, head:gsub("\n", ""))
end

---The line of the frontmatter key a fault of the file names ("status ...", "phase_order ..."), else 1.
---@param text string
---@param message string
---@return integer
local function key_line(text, message)
  local n = 0
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do
    n = n + 1
    if n > 1 and line:match("^%-%-%-%s*$") then
      break
    end
    local key = n > 1 and line:match("^([%w_]+):")
    if key and message:find(key, 1, true) then
      return n
    end
  end
  return 1
end

---A finding of `check` as a finding of the draft: its line, and the lines its message names, moved from the filled text
---back to the draft (the keys added at the end of the frontmatter push the body down by `shift`).
---@param f Tasks.Finding
---@param draft string
---@param fm_end integer   # The last line of the draft's frontmatter block.
---@param shift integer
---@return Tasks.PathDraftFinding
local function draft_finding(f, draft, fm_end, shift)
  local function back(n)
    return n > fm_end + shift and n - shift or n
  end
  local message = f.message:gsub("line (%d+)", function(n)
    return "line " .. back(tonumber(n) --[[@as integer]])
  end)
  -- `line N: …`, or the first of the lines a hint lists (`… (line 8, 12): …`)
  local line = tonumber(message:match("^line (%d+):") or message:match("%(line (%d+)"))
  return {
    code = f.code,
    severity = f.severity,
    line = line or key_line(draft, f.message),
    message = message,
  }
end

---The number of cells of a table row: the pipes that are no escaped `\|`, without the outer ones.
---@param line string
---@return integer
local function cell_count(line)
  local body = vim.trim(line):gsub("^|", "")
  local n, i, bs = 1, 1, string.char(92)
  if body:sub(-1) == "|" and body:sub(-2, -2) ~= bs then
    body = body:sub(1, -2)
  end
  while i <= #body do
    local c = body:sub(i, i)
    if c == bs then
      i = i + 2
    else
      if c == "|" then
        n = n + 1
      end
      i = i + 1
    end
  end
  return n
end

---The rows of the tables of the section `## Notiz im Detail` (the old wording of a note) that have more cells than
---their header: a pipe in code (`ls -l | less`) splits a cell in Markdown unless it is written `\|`, so the row would
---land in the path as rubbish. A table is a row followed by a delimiter row (`| --- | --- |`); code fences are skipped.
---@param text string
---@return Tasks.PathDraftFinding[]
function M.ragged_rows(text)
  local out = {}
  local lines = vim.split((text:gsub("\r\n", "\n")), "\n", { plain = true })
  -- `pending`: a table row that may be a header (the delimiter row has to follow); `width`: the cells of the header of
  -- the table the lines are in (nil outside a table)
  local in_section, fence, pending, width = false, false, nil, nil
  for lnum, line in ipairs(lines) do
    if line:match("^%s*```") or line:match("^%s*~~~") then
      fence = not fence
    elseif not fence then
      local heading = line:match("^##%s+(.-)%s*$")
      if heading then
        in_section = heading:lower():find("^notiz im detail") ~= nil
        pending, width = nil, nil
      elseif in_section then
        if not line:match("^%s*|") then
          pending, width = nil, nil
        elseif line:match("^%s*|[%s:|-]+$") then
          width = pending and cell_count(pending) or width
          pending = nil
        elseif width then
          local n = cell_count(line)
          if n > width then
            out[#out + 1] = {
              code = "table-ragged",
              severity = "info",
              line = lnum,
              message = ("table row has %d cells, its header %d (a pipe inside code splits a cell: write it \\|)"):format(
                n,
                width
              ),
            }
          end
        else
          pending = line
        end
      end
    end
  end
  return out
end

---@param code string
---@param message string
---@return Tasks.PathDraftResult
local function refused(code, message)
  return {
    findings = { { code = code, severity = "error", line = 1, message = message } },
    hints = {},
    written = false,
    dry_run = false,
    assets = {},
    folder = false,
    tasks = {},
    index = {},
  }
end

local PROMOTE_FIELDS =
  { area = true, tags = true, after = true, effort = true, actor = true, xp = true }

---The fields of a `{promote …}` mark: `k=v` words.
---@param raw string
---@return table<string, string>|nil fields
---@return string|nil err
local function promote_fields(raw)
  local out = {}
  for word in raw:gmatch("%S+") do
    local k, v = word:match("^([%w_]+)=(.+)$")
    if not k then
      return nil, ("'%s' is no field=value"):format(word)
    end
    if not PROMOTE_FIELDS[k] then
      return nil, ("unknown field '%s' (area, tags, after, effort, actor, xp)"):format(k)
    end
    if out[k] then
      return nil, ("field '%s' twice"):format(k)
    end
    out[k] = v
  end
  return out
end

---What the marked points of the draft become, judged by the same rules as `promote` and `new`; nothing is written.
---The order is the one the promotion runs in: the last point first, so a marked child goes before its marked parent.
---@param file Tasks.PlanFile
---@param ctx { root: string, area: string, today: string, id: string, fm_end: integer }
---@return table[] jobs
---@return Tasks.PathDraftFinding[] findings
local function promote_jobs(file, ctx)
  local jobs, findings, taken = {}, {}, { [ctx.id] = true }
  local nodes = file.tree and file.tree.nodes or {}
  for i = #nodes, 1, -1 do
    local node = nodes[i]
    if node.promote_raw then
      local line = node.line + ctx.fm_end
      local function fault(code, message)
        findings[#findings + 1] = {
          code = code,
          severity = "error",
          line = line,
          message = ("line %d: %s"):format(line, message),
        }
      end
      local f, ferr = promote_fields(node.promote_raw)
      local title = promote.plain_label(node.label)
      if not f then
        fault("promote-bad-field", ferr --[[@as string]])
      elseif node.promoted then
        fault("promote-refused", "the point names a task already (" .. node.promoted .. ")")
      elseif #node.children == 0 and node.closed then
        fault("promote-refused", "a closed point is not promoted")
      elseif title == "" then
        fault("promote-refused", "the point has no text to name the task by")
      elseif f.xp and (node.xp_own or node.xp_raw) then
        fault("promote-bad-field", "xp is given twice ({xp=…} and in {promote …})")
      else
        local area = f.area or ctx.area
        local tags = promote.task_tags(file.tags, f.tags)
        local probe_opts = {
          root = ctx.root,
          title = title,
          summary = title,
          today = ctx.today,
          tags = #tags > 0 and tags or nil,
          after = f.after,
          effort = f.effort,
          actor = f.actor,
          xp = f.xp,
          dry_run = true,
        }
        local probe, perr = mutate.new(area, probe_opts)
        -- an earlier point of this draft may have taken the slug: the next free number, as `new` picks it then
        if probe and taken[probe.id] then
          local base = probe.slug
          probe = nil
          for n = 2, 99 do
            probe_opts.slug = base .. "-" .. n
            local numbered, nerr = mutate.new(area, probe_opts)
            if numbered and not taken[numbered.id] then
              probe = numbered
              break
            end
            perr = nerr or perr
          end
        end
        if not probe then
          fault("promote-refused", tostring(perr))
        else
          taken[probe.id] = true
          jobs[#jobs + 1] = {
            ref = "#" .. i,
            line = line,
            area = area,
            id = probe.id,
            fields = f,
          }
        end
      end
    end
  end
  return jobs, findings
end

---The images of the tree and the badges of the levels (`assets/...`) of `file` that lie beside the draft, in `dir`:
---the path below `dir` of each, once, in the order of the file. A link (symlink or junction) is never taken.
---A plain link of the draft into `assets/` (a PDF, say) that lies beside it is taken along too.
---@param file Tasks.PlanFile
---@param dir string
---@param draft string
---@return string[] rels
local function assets_beside(file, dir, draft)
  local targets = {}
  for _, l in ipairs(mdlinks.scan(draft)) do
    if mdlinks.is_relative(l.target) then
      -- `assets/x.pdf#page=2` names the file `assets/x.pdf`
      targets[#targets + 1] = (l.target:gsub("[#?].*$", ""))
    end
  end
  for _, node in ipairs(file.tree and file.tree.nodes or {}) do
    targets[#targets + 1] = node.image
  end
  local lv = file.levels
  if lv and lv.has_section then
    for _, l in ipairs(vim.list_extend(vim.list_slice(lv.levels, 1), { lv.final })) do
      targets[#targets + 1] = l.badge
    end
  end
  local out, seen = {}, {}
  for _, target in ipairs(targets) do
    local rel = target and target:match("^assets/") and check.asset_file(dir, target)
    if rel and not seen[rel] and not fsio.is_link(dir .. "/" .. rel) then
      seen[rel] = true
      out[#out + 1] = rel
    end
  end
  return out
end

---Check a draft of a learning path and write it to `<area>/ROADMAP/paths/<slug>.md` when nothing is wrong.
---@param area string
---@param draft string  # The whole file: frontmatter and body.
---With `assets_dir` (the draft's own folder) an image or badge found there is not missing: the path is written as a
---folder and the files are copied into it (`result.assets`); one that is not there either is refused as before.
---@param opts { root?: string, today?: string, slug?: string, dry_run?: boolean, assets_dir?: string }
---@return Tasks.PathDraftResult|nil result  # `findings` not empty: refused, nothing written.
---@return string|nil err                    # The call itself cannot run (no vault, no such area, a bad `slug`).
---@return table|nil info
function M.run(area, draft, opts)
  opts = opts or {}
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  if not vault.has_area(root, area) then
    return nil, "unknown area: " .. tostring(area)
  end
  local today = opts.today or model.today()
  local parsed = fm.parse(draft)
  if not parsed or not parsed.has_block then
    return refused("frontmatter-missing", "the draft has no frontmatter block (--- … ---)")
  end
  local title = parsed.meta.title
  if type(title) ~= "string" or vim.trim(title) == "" then
    return refused("title-missing", "the draft has no title: (title: … in the frontmatter)")
  end
  -- the slug `path-new` would give it; `plans.new` judges the title and `--slug` and writes nothing in a dry run
  local slot, serr, sinfo = paths.new(area, {
    root = root,
    today = today,
    title = title,
    slug = opts.slug,
    dry_run = true,
  })
  if not slot then
    return nil, serr, sinfo
  end
  local patch = {}
  for _, kv in ipairs({ { "status", "planning" }, { "created", today }, { "updated", today } }) do
    if parsed.meta[kv[1]] == nil then
      patch[#patch + 1] = kv
    end
  end
  local text = draft
  if #patch > 0 then
    local filled, ferr = fm.update_text(draft, patch)
    if not filled then
      return refused("frontmatter-invalid", "cannot complete the frontmatter: " .. tostring(ferr))
    end
    text = filled
  end
  local resolver = wikilinks.resolver(root)
  local scan_opts = { root = root, link_resolver = resolver }
  local file = paths.with_xp(
    plans.parse(text, {
      path = slot.path,
      area = area,
      slug = slot.slug,
      kind = "path",
      link_resolver = resolver,
    }),
    root
  )
  local open_ids = {}
  for _, a in ipairs(vault.areas(root)) do
    for _, t in ipairs(scan.area(a.name, scan_opts) or {}) do
      open_ids[t.id] = t
    end
  end
  local assets = opts.assets_dir and assets_beside(file, opts.assets_dir, draft) or {}
  -- a draft that lies beside an `assets/` folder is a path in folder form, whether or not it uses a file of it
  local folder = #assets > 0
    or (
      opts.assets_dir ~= nil
      and fsio.is_dir(opts.assets_dir .. "/assets")
      and not fsio.is_link(opts.assets_dir .. "/assets")
    )
  -- files to copy: the path is a folder, `paths/<slug>/<slug>.md`, with its `assets/`
  local target = folder and vault.plan_folder_path(root, "path", area, slot.slug) or slot.path
  if target ~= slot.path then
    -- judged from where it will lie: a relative link of the draft is one folder deeper than in the plain file
    file = paths.with_xp(
      plans.parse(text, {
        path = target,
        area = area,
        slug = slot.slug,
        kind = "path",
        folder = true,
        link_resolver = resolver,
      }),
      root
    )
  end
  local raw, raw_hints = {}, {}
  check.path_file_findings(raw, raw_hints, file, {
    open_ids = open_ids,
    is_finished = scan.finished_lookup(scan_opts),
    scan_opts = scan_opts,
    text = text,
    assets_dir = folder and opts.assets_dir or nil,
  })
  local fm_end = body_offset(draft)
  local shift = body_offset(text) - fm_end
  local result = {
    id = slot.id,
    path = target,
    slug = slot.slug,
    renamed = slot.renamed,
    findings = {},
    hints = {},
    written = false,
    dry_run = opts.dry_run == true,
    assets = assets,
    folder = folder,
    tasks = {},
    index = {},
  }
  local jobs, job_findings = promote_jobs(file, {
    root = root,
    area = area,
    today = today,
    id = slot.id,
    fm_end = fm_end,
  })
  vim.list_extend(result.findings, job_findings)
  local areas = {}
  for i = #jobs, 1, -1 do
    result.tasks[#result.tasks + 1] = { id = jobs[i].id, area = jobs[i].area, line = jobs[i].line }
    areas[jobs[i].area] = true
  end
  if #jobs > 0 then
    areas[area] = true
    result.index = vim.tbl_keys(areas)
    table.sort(result.index)
  end
  for _, f in ipairs(raw) do
    result.findings[#result.findings + 1] = draft_finding(f, draft, fm_end, shift)
  end
  for _, f in ipairs(raw_hints) do
    result.hints[#result.hints + 1] = draft_finding(f, draft, fm_end, shift)
  end
  -- the hints of the draft itself, not of `check` (lines are those of the draft)
  vim.list_extend(result.hints, M.ragged_rows(draft))
  table.sort(result.findings, function(a, b)
    if a.line ~= b.line then
      return a.line < b.line
    end
    return a.code < b.code
  end)
  if #result.findings > 0 or opts.dry_run then
    return result
  end
  local dir = fsio.dirname(target)
  if result.folder and (fsio.is_file(slot.path) or fsio.stat(dir)) then
    -- the slot was free as a file; a folder of the same name (or a file of the slug) is somebody else's
    return nil,
      ("cannot create %s: %s exists"):format(target, fsio.is_file(slot.path) and slot.path or dir)
  end
  local mk_ok, mk_err = fsio.mkdirp(dir)
  if not mk_ok then
    return nil, "cannot create " .. dir .. ": " .. tostring(mk_err)
  end
  local ok, werr = fsio.create_exclusive(target, text)
  if not ok then
    return nil, "cannot create " .. target .. ": " .. tostring(werr)
  end
  local copied = {}
  for _, rel in ipairs(assets) do
    local cp_ok, cerr = fsio.copy_whole(opts.assets_dir .. "/" .. rel, dir .. "/" .. rel)
    if not cp_ok then
      -- a half-made folder is worse than none: take back what this run wrote
      for i = #copied, 1, -1 do
        vim.uv.fs_unlink(dir .. "/" .. copied[i])
      end
      vim.uv.fs_unlink(target)
      vim.fn.delete(dir, "rf")
      return nil, ("cannot copy %s: %s (nothing written)"):format(rel, tostring(cerr))
    end
    copied[#copied + 1] = rel
  end

  -- the marked points, the last one first (`#n` of an earlier point stays as it is)
  local made = {}
  for _, job in ipairs(jobs) do
    local f = job.fields
    local done, perr = promote.promote(slot.id, job.ref, {
      root = root,
      today = today,
      area = job.area,
      tags = f.tags,
      after = f.after,
      effort = f.effort,
      actor = f.actor,
      xp = f.xp,
      index = false,
    })
    if not done then
      -- a half-made draft is worse than none: take back what this run wrote
      for _, file_path in ipairs(made) do
        vim.uv.fs_unlink(file_path)
      end
      vim.uv.fs_unlink(target)
      if result.folder then
        vim.fn.delete(dir, "rf")
      end
      return nil,
        ("line %d: cannot make the task %s: %s (nothing written)"):format(
          job.line,
          job.id,
          tostring(perr)
        )
    end
    made[#made + 1] = done.path
    -- what was written, not what was predicted
    for _, t in ipairs(result.tasks) do
      if t.line == job.line then
        t.id = done.id
      end
    end
  end
  for _, a in ipairs(result.index) do
    local res, ierr = index.write_area(a, { root = root })
    if not res then
      result.index_error = ("cannot regenerate the index of %s: %s"):format(a, tostring(ierr))
    end
  end
  result.written = true
  return result
end

return M
