---@module 'tasks_nvim.question_answers'
---@brief The answers to the questions of `## Selbstcheck`, one by one: whether each was known, and the day it comes again.
---@description
--- Where: `<vault>/_Telemetry/history/answers-YYYY-MM.jsonl`, beside the series of the learning figures
--- (`tasks_nvim.learn_history`) and merged as that one is (`merge=union`): a path file carries no date per question, and
--- an answer given on two machines is no conflict. One line per answer:
---   `{ v, day, at, path, q, known }`
--- `q` names the question by its TEXT (`selfcheck.key`), not by its number: the list may be sorted anew. A question whose
--- text changes is another question and starts without an answer; the old lines stay and say nothing.
---
--- One answer counts per question and day, the one with the later `at`: who pressed the wrong button answers again.
---
--- When a question comes again: one day after it was missed; known, after 1, 4 and then every 12 weeks, for as many
--- answers in a row (the steps of the usual `repeat: 1w,4w,12w`). Known before its day it keeps its day. A question without an answer is `new`, never due: a path
--- nobody answers behaves as before.
---
--- Not its job: the document (`contract_learn.questions`), the questions themselves (`selfcheck`).
-- @scans-data

local fsio = require("tasks_nvim.fsio")
local json = require("lib.nvim.json.canonical")
local learn_history = require("tasks_nvim.learn_history")
local model = require("tasks_nvim.model")

local uv = vim.uv or vim.loop

local M = {}

---The prefix of the month files, in the folder of `learn_history`.
M.PREFIX = "answers-"

---The version of a row.
M.ROW_VERSION = 1

---The days until a question comes again: missed, and known once, twice, three times and more in a row.
M.MISSED_DAYS = 1
M.KNOWN_DAYS = { 7, 28, 84 }

---Longest line the reader takes for a row, and the most problems one reading names.
M.MAX_LINE = 1024
M.MAX_PROBLEMS = 20

local FILE = "^answers%-(%d%d%d%d%-%d%d)%.jsonl$"

---@class Tasks.AnswerRow
---@field day string
---@field at string      # UTC, `YYYY-MM-DDTHH:MM:SSZ`.
---@field path string
---@field q string       # `selfcheck.key` of the question.
---@field known boolean

---Whether a file of the folder belongs to this series.
---@param name string
---@return boolean
function M.is_file_name(name)
  return name:match(FILE) ~= nil
end

---Read one line; nil and why for a line that is no valid row.
---@param line string
---@return Tasks.AnswerRow|nil row
---@return string|nil err
function M.parse_row(line)
  if #line > M.MAX_LINE then
    return nil, "line too long"
  end
  local ok, raw = pcall(vim.json.decode, line)
  if not ok or type(raw) ~= "table" then
    return nil, "no JSON object"
  end
  if raw.v ~= M.ROW_VERSION then
    return nil, "unknown row version"
  end
  if not model.is_date(raw.day) then
    return nil, "day is not a date"
  end
  if type(raw.at) ~= "string" or not raw.at:match("^%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%dZ$") then
    return nil, "at is no UTC time"
  end
  if type(raw.path) ~= "string" or not raw.path:match("^[^/%s]+/[^/%s]+$") then
    return nil, "path is no <area>/<slug>"
  end
  if type(raw.q) ~= "string" or not raw.q:match("^%x+$") or #raw.q ~= 16 then
    return nil, "q names no question"
  end
  if type(raw.known) ~= "boolean" then
    return nil, "known is neither true nor false"
  end
  return { day = raw.day, at = raw.at, path = raw.path, q = raw.q, known = raw.known }
end

---@param row Tasks.AnswerRow
---@return string
function M.encode_row(row)
  return (
    json.encode(json.object({
      v = M.ROW_VERSION,
      day = row.day,
      at = row.at,
      path = row.path,
      q = row.q,
      known = row.known,
    }))
  )
end

---@param row Tasks.AnswerRow
---@return string
local function row_key(row)
  return row.day .. "\0" .. row.path .. "\0" .. row.q
end

---@param text string
---@return string[]
local function lines_of(text)
  return vim.tbl_filter(function(line)
    return line:match("%S") ~= nil
  end, vim.split(fsio.lf(text), "\n", { plain = true }))
end

---Why the folder of the series is not used, or nil.
---@param root string
---@return string|nil
local function linked(root)
  if fsio.is_link(root .. "/_Telemetry") or fsio.is_link(learn_history.dir(root)) then
    return learn_history.DIR .. " is a link"
  end
end

---@class Tasks.AnswersRead
---@field by_path table<string, table<string, Tasks.AnswerRow[]>>  # Per path and question one row per day, by day.
---@field problems string[]
---@field files string[]               # The month files read, relative to the vault (for a `rev`).
---@field texts table<string, string>  # Their texts, by relative name.

---Read the answers. A broken line and a file that cannot be read are named in `problems` and skipped.
---@param root string
---@return Tasks.AnswersRead
function M.read(root)
  local problems, n = {}, 0
  local function problem(text)
    n = n + 1
    if n <= M.MAX_PROBLEMS then
      problems[#problems + 1] = text
    end
  end
  local names = {}
  local why = linked(root)
  if why then
    problem(why)
  else
    local handle = uv.fs_scandir(learn_history.dir(root))
    while handle do
      local name, kind = uv.fs_scandir_next(handle)
      if not name then
        break
      end
      if M.is_file_name(name) and kind ~= "directory" and kind ~= "link" then
        names[#names + 1] = name
      end
    end
    table.sort(names)
  end
  local best, order, files, texts = {}, {}, {}, {}
  for _, name in ipairs(names) do
    local rel = learn_history.DIR .. "/" .. name
    local text = fsio.read(learn_history.dir(root) .. "/" .. name)
    if not text then
      problem(rel .. ": cannot be read")
    else
      files[#files + 1] = rel
      texts[rel] = text
      for i, line in ipairs(lines_of(text)) do
        local row, err = M.parse_row(line)
        if row and row.day:sub(1, 7) ~= name:match(FILE) then
          row, err = nil, "day is not of this month"
        end
        if not row then
          problem(("%s: row %d: %s"):format(rel, i, err))
        else
          local key = row_key(row)
          local known = best[key]
          if not known then
            order[#order + 1] = key
          end
          -- the same second on two machines: the answer that brings the question back sooner
          if
            not known
            or row.at > known.at
            or (row.at == known.at and known.known and not row.known)
          then
            best[key] = row
          end
        end
      end
    end
  end
  if n > M.MAX_PROBLEMS then
    problems[#problems + 1] = ("... and %d more"):format(n - M.MAX_PROBLEMS)
  end
  local by_path = {}
  for _, key in ipairs(order) do
    local row = best[key]
    local of_path = by_path[row.path] or {}
    by_path[row.path] = of_path
    of_path[row.q] = of_path[row.q] or {}
    table.insert(of_path[row.q], row)
  end
  for _, of_path in pairs(by_path) do
    for _, rows in pairs(of_path) do
      table.sort(rows, function(a, b)
        return a.day < b.day
      end)
    end
  end
  return { by_path = by_path, problems = problems, files = files, texts = texts }
end

---@class Tasks.QuestionState
---@field state "new"|"due"|"later"
---@field answered? string  # The day of the last answer.
---@field known? boolean    # What it was.
---@field streak integer    # Known so many times in a row, each time when it was due.
---@field due? string       # The day the question comes again.

---Where a question stands after its answers (one per day, by day).
---@param rows Tasks.AnswerRow[]|nil
---@param today string
---@return Tasks.QuestionState
function M.state_of(rows, today)
  local last = rows and rows[#rows]
  if not rows or not last then
    return { state = "new", streak = 0 }
  end
  local streak, due = 0, nil ---@type integer, string|nil
  for _, row in ipairs(rows) do
    if not row.known then
      streak, due = 0, model.add_days(row.day, M.MISSED_DAYS)
    elseif not due or row.day >= due then
      -- known before its day says little: practising on three days in a row is not known after twelve weeks
      streak = streak + 1
      due = model.add_days(row.day, M.KNOWN_DAYS[math.min(streak, #M.KNOWN_DAYS)])
    end
  end
  ---@cast due string
  return {
    state = due <= today and "due" or "later",
    answered = last.day,
    known = last.known,
    streak = streak,
    due = due,
  }
end

---Write down an answer: the one of the same question and day is replaced, every other line stays.
---@param root string
---@param row Tasks.AnswerRow
---@return boolean ok
---@return string|nil err
function M.write(root, row)
  local why = linked(root)
  if why then
    return false, why
  end
  local dir = learn_history.dir(root)
  local made, merr = fsio.mkdirp(dir)
  if not made then
    return false, "cannot make " .. learn_history.DIR .. ": " .. tostring(merr)
  end
  local path = ("%s/%s%s.jsonl"):format(dir, M.PREFIX, row.day:sub(1, 7))
  local name = vim.fs.basename(path)
  local ok, err = fsio.with_lock(path, function()
    if fsio.is_link(path) then
      return nil, name .. " is a link"
    end
    local kept = {}
    if fsio.is_file(path) then
      local text, rerr = fsio.read(path)
      if not text then
        return nil, "cannot read " .. name .. ": " .. tostring(rerr)
      end
      for _, line in ipairs(lines_of(text)) do
        local old = M.parse_row(line)
        if not (old and row_key(old) == row_key(row)) then
          kept[#kept + 1] = line
        end
      end
    end
    kept[#kept + 1] = M.encode_row(row)
    local wrote, werr = fsio.write_atomic(path, table.concat(kept, "\n") .. "\n")
    if not wrote then
      return nil, "cannot write " .. name .. ": " .. tostring(werr)
    end
    return true
  end)
  if not ok then
    return false, tostring(err)
  end
  return true
end

---@class Tasks.AnswerResult
---@field id string
---@field key string
---@field question string
---@field file string    # The month file, relative to the vault.
---@field changed boolean
---@field state Tasks.QuestionState

---Answer the question `key` of the path `id` (an open or a finished one).
---@param id string
---@param key string
---@param known boolean
---@param opts { root: string, today?: string, at?: string, dry_run?: boolean }
---@return Tasks.AnswerResult|nil
---@return string|nil err
---@return { code: string }|nil info
function M.answer(id, key, known, opts)
  local root, today = opts.root, opts.today or model.today()
  if not model.is_date(today) then
    return nil, "today is not a date (YYYY-MM-DD)", { code = "invalid_argument" }
  end
  local area, slug, perr = require("tasks_nvim.vault").parse_id(id)
  if not area or not slug or perr then
    return nil, "expected <area>/<slug>, got " .. fsio.clean(id), { code = "invalid_argument" }
  end
  local files = require("tasks_nvim.contract_learn").scope(
    root,
    { area = area, paths = { id }, include_done = true }
  )
  local file = files and files[1]
  if not file then
    return nil, "no learning path " .. fsio.clean(id), { code = "not_found" }
  end
  local text, rerr = fsio.read(file.path)
  if not text then
    return nil, "cannot read " .. id .. ": " .. tostring(rerr), { code = "io" }
  end
  local selfcheck = require("tasks_nvim.selfcheck")
  local question
  for _, q in ipairs(selfcheck.of_file(text)) do
    if q.key == key then
      question = q
      break
    end
  end
  if not question then
    return nil, id .. " has no question " .. fsio.clean(key), { code = "not_found" }
  end
  local rows = vim.list_slice((M.read(root).by_path[id] or {})[key] or {}, 1)
  local last = rows[#rows]
  local changed = not (last and last.day == today and last.known == known)
  local row = {
    day = today,
    at = opts.at or os.date("!%Y-%m-%dT%H:%M:%SZ") --[[@as string]],
    path = id,
    q = key,
    known = known,
  }
  if changed then
    if last and last.day == today then
      -- a clock set back must not make the older answer win
      row.at = row.at > last.at and row.at or last.at
      rows[#rows] = nil
    end
    rows[#rows + 1] = row
    if not opts.dry_run then
      local ok, werr = M.write(root, row)
      if not ok then
        return nil, werr, { code = "io" }
      end
    end
  end
  return {
    id = id,
    key = key,
    question = question.text,
    file = ("%s/%s%s.jsonl"):format(learn_history.DIR, M.PREFIX, today:sub(1, 7)),
    changed = changed,
    state = M.state_of(rows, today),
  }
end

return M
