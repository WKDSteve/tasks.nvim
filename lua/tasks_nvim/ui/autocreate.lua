---@module 'tasks_nvim.ui.autocreate'
---@brief A task out of something another plugin found: `require("tasks_nvim").autocreate(ctx)`.
---@description
--- Another plugin (a failed test, a finding, a diagnostic) hands over what it has: its name, a text, a place in a file.
--- The form of `:Tasks new` opens with it filled in; the person creates the task with `<C-s>`. No plugin writes a task
--- file itself, and nothing is written before `<C-s>`.
---
--- With the AI functions on, the person is asked first whether a model may draft the fields from the text
--- (`tasks_nvim.draft`, the way of `:Tasks new --draft`). A no, an error or no AI at all opens the form with the text
--- as it came. What the caller knows (area, kind, place) goes before what a model proposes.
---
--- Open tasks with the same ref or nearly the same title are named in a warning before the form opens.

local notify = require("lib.nvim.notify").create("[tasks]")

local M = {}

---How much of the text the form quotes (bytes); a model gets all of it.
M.QUOTE_BYTES = 4096

local MAX_TITLE_CHARS = 80

---@class Tasks.AutocreateCtx
---@field plugin string      The plugin the text comes from (`testing.nvim`); also the area when the vault has one so named.
---@field text string        What was found: a failed test, a finding, a message. At most 64 KiB.
---@field title? string      A title; without it the first line of the text.
---@field file? string       The file it is about (absolute, or relative to the working directory).
---@field line? integer      The line in `file` (1-based).
---@field line_end? integer  The last line, for a range.
---@field area? string       The area, when the caller knows it. Must be one of the vault.
---@field kind? string       The kind of task (`bug`).
---@field ai? boolean        `false`: never offer a draft by a model.

---A text of another program made fit for a buffer: no colour codes, no control characters, `\n` line ends.
---@param text string
---@return string
function M.clean(text)
  text = text:gsub("\27%[[%d;:?]*[ -/]*[@-~]", ""):gsub("\27%][^\7\27]*\7?", "")
  text = text:gsub("\r\n?", "\n"):gsub("[%z\1-\8\11\12\14-\31\127]", "")
  -- the end by one match from the start: `%s+$` tries again at every blank, seconds for a long run of them
  return text:gsub("^%s*\n", ""):match("^(.*%S)") or ""
end

---@param v any
---@return boolean
local function whole(v)
  return type(v) == "number" and v >= 1 and v == math.floor(v)
end

---What is wrong with a context, or nil.
---@param ctx any
---@return string|nil
function M.problem(ctx)
  if type(ctx) ~= "table" then
    return "the context must be a table"
  end
  -- the size first: nothing below walks over a text of any length
  if type(ctx.text) == "string" and #ctx.text > require("tasks_nvim.draft").MAX_TEXT then
    return "'text' is larger than 64 KiB"
  end
  for _, key in ipairs({ "plugin", "text" }) do
    if type(ctx[key]) ~= "string" or not ctx[key]:find("%S") then
      return ("'%s' must be a non-empty string"):format(key)
    end
  end
  for _, key in ipairs({ "title", "file", "area", "kind" }) do
    if ctx[key] ~= nil and type(ctx[key]) ~= "string" then
      return ("'%s' must be a string"):format(key)
    end
  end
  for _, key in ipairs({ "line", "line_end" }) do
    if ctx[key] ~= nil and not whole(ctx[key]) then
      return ("'%s' must be a line number (1 or more)"):format(key)
    end
  end
  if M.clean(ctx.text) == "" then
    return "'text' holds nothing but control characters"
  end
  -- A file name may hold a line break outside Windows: its next line would be a line of the form.
  if ctx.file and vim.fn.fnamemodify(ctx.file, ":p"):find("[%z\1-\31\127]") then
    return "'file' holds a control character"
  end
  if ctx.kind and not vim.tbl_contains(require("tasks_nvim.model").KINDS, ctx.kind) then
    return ("'kind' is none of tasks.nvim: %s"):format(ctx.kind)
  end
  return nil
end

---The area a context belongs to: the one named, else the repository of the file, else the plugin; nil when the vault
---has none of them (the form asks then).
---@param ctx Tasks.AutocreateCtx
---@param areas string[]
---@return string|nil
function M.area(ctx, areas)
  if ctx.area then
    return ctx.area
  end
  if ctx.file and ctx.file ~= "" then
    local code_ref = require("tasks_nvim.code_ref")
    local _, root = code_ref.relative(ctx.file)
    local repo = root and code_ref.repo_name(root)
    if repo and vim.tbl_contains(areas, repo) then
      return repo
    end
  end
  return vim.tbl_contains(areas, ctx.plugin) and ctx.plugin or nil
end

---The values of the form for a context, without a model.
---@param ctx Tasks.AutocreateCtx
---@param areas string[]
---@return table given
function M.given(ctx, areas)
  local text = M.clean(ctx.text)
  local plugin = vim.trim((M.clean(ctx.plugin):gsub("%s+", " ")))
  local first = ctx.title and M.clean(ctx.title) or ""
  if first == "" then
    first = text:match("[^\n]+") or ""
  end
  local given = {
    title = vim.fn.strcharpart(vim.trim((first:gsub("%s+", " "))), 0, MAX_TITLE_CHARS),
    area = M.area(ctx, areas),
    kind = ctx.kind,
  }
  local origin = plugin .. ":"
  if ctx.file and ctx.file ~= "" then
    local ref
    if ctx.line then
      ref = require("tasks_nvim.ui.cmd").range_ref(
        ctx.file,
        ctx.line,
        math.max(ctx.line, ctx.line_end or ctx.line)
      )
    else
      ref = (require("tasks_nvim.code_ref").relative(ctx.file))
    end
    given.refs, given.ref_list = ref, { ref }
    origin = ("%s, `%s`:"):format(plugin, ref)
  end
  local quote = text
  if #quote > M.QUOTE_BYTES then
    quote = require("tasks_nvim.code_ref").cut(quote, M.QUOTE_BYTES) .. "\n[...]"
  end
  -- Indented, not fenced: the form reads a line `## Notes` or `<!--` of the text as its own, wherever it stands.
  local lines = { origin, "" }
  for _, line in ipairs(vim.split(quote, "\n", { plain = true })) do
    lines[#lines + 1] = line == "" and "" or ("    " .. line)
  end
  given.context = table.concat(lines, "\n")
  return given
end

---The open tasks that may be the same: one with the same ref, or with nearly the same title (`tasks_nvim.near_dup`).
---@param given table
---@param tasks Tasks.Task[]
---@return string[] lines  # one per task
function M.duplicates(given, tasks)
  local out, seen = {}, {}
  if given.refs then
    for _, t in ipairs(tasks) do
      if t.valid ~= false and t.status ~= "done" and vim.tbl_contains(t.refs or {}, given.refs) then
        seen[t.id] = true
        out[#out + 1] = ('%s has the same ref ("%s")'):format(t.id, t.title)
      end
    end
  end
  for _, m in ipairs(require("tasks_nvim.near_dup").matches(given.title or "", nil, tasks)) do
    if not seen[m.task.id] then
      out[#out + 1] = ('%s has nearly the same title ("%s")'):format(m.task.id, m.task.title)
    end
  end
  return out
end

---@class Tasks.DraftOffer
---@field from string  Who found it, for the question.
---@field text string  What the model reads.
---@field root string  The vault.
---@field plain fun()  No draft came (a no, an error, no answer): the caller's own form.
---@field drafted fun(proposed: table)  A draft came: its values for the form.

---Offers a draft of the fields by a model (`ui.cmd.task_new_draft`), always after a question. Exactly one of `plain` and
---`drafted` is called, now or when the answer is there, unless there is no model to ask (then none is, and the answer says
---why) or the person closes a question without an answer.
---@param offer Tasks.DraftOffer
---@param deps table  Stand-ins for the specs (see `run`).
---@return boolean offered
---@return string|nil why  # why nothing was offered
function M.offer_draft(offer, deps)
  local ai = require("tasks_nvim.ai")
  local state = deps.state or ai.state()
  if not state.on then
    return false, "the AI functions are off or not installed"
  end
  local desktop = deps.ai_desktop or ai.ai_desktop()
  local ai_nvim = deps.ai_nvim
  if ai_nvim == nil then
    ai_nvim = ai.ai_nvim()
  end
  if not desktop.running and not ai_nvim then
    return false, "neither a running ai-desktop nor ai.nvim is there to draft"
  end
  local text = M.clean(offer.text)
  local function draft()
    require("tasks_nvim.ui.cmd").task_new_draft(
      {},
      vim.tbl_extend("force", deps, {
        root = offer.root,
        ai_desktop = desktop,
        text = text,
        none = offer.plain,
        form = offer.drafted,
      })
    )
  end
  if not desktop.running then
    -- the way through ai.nvim asks by itself, and says where the text may go
    draft()
    return true
  end
  local confirm = deps.confirm
    or function(msg, label, cb)
      require("tasks_nvim.ui.confirm").yesno(msg, label, cb)
    end
  confirm(
    ("Let ai-desktop draft the new task from the text of %s (%d characters)?\n\nNo opens the form with the text as it is."):format(
      offer.from,
      vim.fn.strchars(text)
    ),
    "draft it",
    function(yes)
      if yes then
        draft()
      else
        offer.plain()
      end
    end
  )
  return true
end

---Opens the form of `:Tasks new` for something another plugin found. Nothing is written before `<C-s>`.
---@param ctx Tasks.AutocreateCtx
---@param deps? table  Stand-ins for the specs: those of `ui.cmd.task_new_draft`, and `tasks` (the open tasks).
---@return boolean ok
---@return string|nil err  # what is wrong with `ctx`, or that there is no vault
function M.run(ctx, deps)
  deps = deps or {}
  local bad = M.problem(ctx)
  if bad then
    return false, "autocreate: " .. bad
  end
  local vault = require("tasks_nvim.vault")
  local root = deps.root or vault.root()
  if not root then
    return false, "autocreate: there is no vault"
  end
  local areas = {}
  for _, a in ipairs(vault.areas(root)) do
    areas[#areas + 1] = a.name
  end
  if ctx.area and not vim.tbl_contains(areas, ctx.area) then
    return false, "autocreate: " .. vault.not_an_area_message(ctx.area, areas)
  end

  local cmd = require("tasks_nvim.ui.cmd")
  local base = M.given(ctx, areas)
  base.root = root
  local open = deps.form or cmd.task_new_form
  ---@param given table
  local function form(given)
    local tasks = deps.tasks
    if not tasks then
      local scan = require("tasks_nvim.scan")
      -- without an area the whole vault is asked: the person has not said yet where it goes
      tasks = given.area and scan.area(given.area, { root = root })
        or scan.open_tasks({ root = root })
    end
    local same = M.duplicates(given, tasks or {})
    if #same > 0 then
      notify.warn("a duplicate? " .. table.concat(same, "; "))
    end
    open(given)
  end
  local function plain()
    form(base)
  end

  local offered = ctx.ai ~= false
    and M.offer_draft({
      from = ctx.plugin,
      text = ctx.text,
      root = root,
      plain = plain,
      drafted = function(proposed)
        -- the caller's own words last: a model does not move the task to another area or kind
        form(vim.tbl_extend("force", proposed, {
          area = base.area,
          kind = base.kind,
          refs = base.refs,
          ref_list = base.ref_list,
          context = base.context,
        }))
      end,
    }, deps)
  if not offered then
    plain()
  end
  return true
end

return M
