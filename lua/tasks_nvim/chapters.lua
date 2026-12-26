---@module 'tasks_nvim.chapters'
---@brief The chapters of a recording: a WebVTT file `<name>.chapters.vtt` beside the video or sound it belongs to.
---@description
--- The chapters belong to the recording, not to a text: a text only names a moment with a link (`#t=312`). The file is
--- what a browser reads as `<track kind="chapters">`:
---
---   WEBVTT
---
---   00:00:00.000 --> 00:05:12.000
---   Introduction
---
--- `parse` reads such a file and says what it could not take, `render` writes one, `of` lists the recordings of a task,
--- plan, project, path, meeting, contact or checklist entry with their chapters, `set` writes them on the version read.
--- Times are whole milliseconds. Two recordings that differ only in their ending share one file.
-- @scans-data

local fsio = require("tasks_nvim.fsio")
local vault = require("tasks_nvim.vault")

local M = {}

---The ending of a chapters file, behind the name of the recording without its own ending.
M.SUFFIX = ".chapters.vtt"

---The most chapters of one recording.
M.MAX_CHAPTERS = 500

---Longest title of a chapter, in characters.
M.MAX_TITLE = 300
---Longest title `restore` takes: any caller may set it, so it has a bound of its own.
M.MAX_RESTORED_TITLE = 4000

---The end of a last chapter that names none (WebVTT needs one): 99:59:59.999, also the latest moment there is.
M.OPEN_END = 359999999

---The endings of a recording.
---@type table<string, true>
M.ENDINGS = {
  mp4 = true,
  webm = true,
  mov = true,
  mkv = true,
  m4v = true,
  ogv = true,
  m4a = true,
  mp3 = true,
  wav = true,
  ogg = true,
  opus = true,
  flac = true,
}

---@class Tasks.Chapter
---@field start_ms integer
---@field end_ms? integer  # Absent: up to the end of the recording.
---@field title string

---@class Tasks.ChapterProblem
---@field code "bad-header"|"bad-cue"|"order"|"overlap"|"too-many"
---@field line integer

---@class Tasks.ChapterFile
---@field chapters Tasks.Chapter[]
---@field problems Tasks.ChapterProblem[]
---@field notes string[]  # The `NOTE`, `STYLE` and `REGION` blocks, kept by a write.

---@param name string
---@return boolean
function M.is_recording(name)
  local ext = name:match("%.(%w+)$")
  return ext ~= nil and M.ENDINGS[ext:lower()] == true
end

---The chapters file of a recording: the same folder, the name without its ending.
---@param asset string
---@return string
function M.file_of(asset)
  return (asset:gsub("%.%w+$", "")) .. M.SUFFIX
end

-- ── the file ─────────────────────────────────────────────────────────────────

---A WebVTT time (`mm:ss.ttt` or `hh:mm:ss.ttt`) in milliseconds, or nil.
---@param s string
---@return integer|nil
local function to_ms(s)
  local h, m, sec, ms = s:match("^(%d%d+):(%d%d):(%d%d)%.(%d%d%d)$")
  if not h then
    h = "0"
    m, sec, ms = s:match("^(%d%d):(%d%d)%.(%d%d%d)$")
  end
  if not m or #h > 3 or tonumber(m) > 59 or tonumber(sec) > 59 then
    return nil
  end
  local total = ((tonumber(h) * 60 + tonumber(m)) * 60 + tonumber(sec)) * 1000 + tonumber(ms)
  return total <= M.OPEN_END and total or nil
end

---@param ms integer
---@return string
local function to_time(ms)
  local s = math.floor(ms / 1000)
  return ("%02d:%02d:%02d.%03d"):format(
    math.floor(s / 3600),
    math.floor(s / 60) % 60,
    s % 60,
    ms % 1000
  )
end

local ENTITIES = {
  amp = "&",
  lt = "<",
  gt = ">",
  nbsp = " ",
  lrm = "",
  rlm = "",
}

---The words of a cue: its lines as one, without tags, entities resolved.
---@param lines string[]
---@return string
local function plain(lines)
  local text = table.concat(lines, " "):gsub("<[^>]*>", "")
  text = text:gsub("&(%a+);", ENTITIES)
  return vim.trim((text:gsub("%c", " "):gsub("%s+", " ")))
end

---@param title string
---@return string
local function escaped(title)
  return (title:gsub("[&<>]", { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;" }))
end

---Read a chapters file. What cannot be taken is named in `problems` and left out; the rest is there, by start.
---@param text string
---@return Tasks.ChapterFile
function M.parse(text)
  local out = { chapters = {}, problems = {}, notes = {} }
  local function problem(code, line)
    out.problems[#out.problems + 1] = { code = code, line = line }
  end
  text = text:gsub("^\239\187\191", ""):gsub("\r\n?", "\n")
  local lines = vim.split(text, "\n", { plain = true })
  if not (lines[1] == "WEBVTT" or lines[1]:match("^WEBVTT[ \t]")) then
    problem("bad-header", 1)
    return out
  end
  local i = 2
  -- the rest of the header block
  while lines[i] and lines[i] ~= "" do
    i = i + 1
  end
  local found = {}
  while i <= #lines do
    while lines[i] == "" do
      i = i + 1
    end
    local first, block = i, {}
    while lines[i] and lines[i] ~= "" do
      block[#block + 1] = lines[i]
      i = i + 1
    end
    if #block > 0 then
      local at = block[1]:find("-->", 1, true) and 1
        or (block[2] and block[2]:find("-->", 1, true) and 2)
      if at then
        local from, to = block[at]:match("^%s*([%d:.]+)%s*%-%->%s*([%d:.]+)")
        local start_ms, end_ms = to_ms(from or ""), to_ms(to or "")
        local title = plain(vim.list_slice(block, at + 1))
        if start_ms and end_ms and end_ms > start_ms and title ~= "" then
          found[#found + 1] =
            { start_ms = start_ms, end_ms = end_ms, title = title, line = first + at - 1 }
        else
          problem("bad-cue", first + at - 1)
        end
      elseif
        block[1]:match("^NOTE%f[%s%z]")
        or block[1]:match("^STYLE%s*$")
        or block[1]:match("^REGION%s*$")
      then
        out.notes[#out.notes + 1] = table.concat(block, "\n")
      else
        problem("bad-cue", first)
      end
    end
  end
  for n = 2, #found do
    if found[n].start_ms < found[n - 1].start_ms then
      problem("order", found[n].line)
    end
  end
  table.sort(found, function(a, b)
    if a.start_ms ~= b.start_ms then
      return a.start_ms < b.start_ms
    end
    return a.line < b.line
  end)
  for n, c in ipairs(found) do
    if n > M.MAX_CHAPTERS then
      problem("too-many", c.line)
      break
    end
    local previous = found[n - 1]
    if previous and c.start_ms < previous.end_ms then
      problem("overlap", c.line)
    end
    out.chapters[n] = {
      start_ms = c.start_ms,
      end_ms = c.end_ms < M.OPEN_END and c.end_ms or nil,
      title = c.title,
    }
  end
  table.sort(out.problems, function(a, b)
    if a.line ~= b.line then
      return a.line < b.line
    end
    return a.code < b.code
  end)
  return out
end

---The text of a chapters file. `chapters` went through `check`.
---@param chapters Tasks.Chapter[]
---@param notes? string[]
---@return string
function M.render(chapters, notes)
  local blocks = { "WEBVTT" }
  vim.list_extend(blocks, notes or {})
  for n, c in ipairs(chapters) do
    local following = chapters[n + 1]
    local end_ms = c.end_ms or (following and following.start_ms) or M.OPEN_END
    blocks[#blocks + 1] = ("%s --> %s\n%s"):format(
      to_time(c.start_ms),
      to_time(end_ms),
      escaped(c.title)
    )
  end
  return table.concat(blocks, "\n\n") .. "\n"
end

---@param v any
---@return boolean
local function is_ms(v)
  return type(v) == "number" and v >= 0 and v <= M.OPEN_END and v % 1 == 0
end

---Check chapters a caller sent: by start, no two overlap, every one with a title of one line.
---@param list any
---@param restore? boolean  # The list puts back what a file held (the `inverse` of a change): titles up to
---`MAX_RESTORED_TITLE`.
---@return Tasks.Chapter[]|nil
---@return string|nil err
function M.check(list, restore)
  if type(list) ~= "table" or not vim.islist(list) then
    return nil, "chapters must be a list"
  end
  if #list > M.MAX_CHAPTERS then
    return nil, ("at most %d chapters"):format(M.MAX_CHAPTERS)
  end
  local out = {}
  for n, c in ipairs(list) do
    local where = ("chapter %d: "):format(n)
    if type(c) ~= "table" then
      return nil, where .. "must be { start_ms, title, end_ms? }"
    end
    for key in pairs(c) do
      if key ~= "start_ms" and key ~= "end_ms" and key ~= "title" then
        return nil, where .. "unknown field (start_ms, end_ms, title)"
      end
    end
    if not is_ms(c.start_ms) or c.start_ms >= M.OPEN_END then
      return nil, where .. "start_ms must be whole milliseconds below 100 hours"
    end
    if c.end_ms ~= nil and (not is_ms(c.end_ms) or c.end_ms <= c.start_ms) then
      return nil, where .. "end_ms must be whole milliseconds after start_ms"
    end
    if type(c.title) ~= "string" or c.title:find("%c") or vim.trim(c.title) == "" then
      return nil, where .. "title must be one line of text"
    end
    local limit = restore and M.MAX_RESTORED_TITLE or M.MAX_TITLE
    if vim.fn.strchars(c.title) > limit then
      return nil, where .. ("title is longer than %d characters"):format(limit)
    end
    local previous = out[n - 1]
    if previous and c.start_ms <= previous.start_ms then
      return nil, where .. "must start after the one before it"
    end
    if previous and previous.end_ms and previous.end_ms > c.start_ms then
      return nil, where .. "starts before the one before it ends"
    end
    -- as a reader gets it back
    out[n] = { start_ms = c.start_ms, end_ms = c.end_ms, title = plain({ escaped(c.title) }) }
  end
  return out, nil
end

-- ── the vault ────────────────────────────────────────────────────────────────

---@class Tasks.RecordingChapters
---@field asset string  # The recording, relative to the folder of its file.
---@field file string  # The chapters file, relative to the same folder; it may not be there yet.
---@field etag? string  # The version of the chapters file; absent when there is none.
---@field chapters Tasks.Chapter[]
---@field problems Tasks.ChapterProblem[]

---Whether a file below the folder `dir` may be read or written: no link on the way that leads out of the vault, and
---the file is no link itself.
---@param root string
---@param path string
---@return boolean
local function within(root, path)
  return not fsio.is_link(path) and vault.leaves(root, fsio.dirname(path)) == nil
end

---The recordings below the folder of a file (at most `limit`), each with its chapters.
---@param root string
---@param file { path: string, folder?: boolean }
---@param limit integer
---@return Tasks.RecordingChapters[]
---@return boolean truncated
function M.of(root, file, limit)
  local out = {}
  if not file.folder or fsio.is_link(file.path) then
    return out, false
  end
  local dir = fsio.dirname(file.path)
  -- `assets` as a link out of the vault: what lies there is not the vault's (links below it are not walked)
  if vault.leaves(root, dir .. "/assets") then
    return out, false
  end
  local names = {}
  for name, kind in fsio.dir(dir .. "/assets", { depth = 3 }) do
    if kind == "file" and M.is_recording(name) then
      names[#names + 1] = "assets/" .. name:gsub("\\", "/")
    end
  end
  table.sort(names)
  for _, asset in ipairs(names) do
    if #out == limit then
      return out, true
    end
    local entry = { asset = asset, file = M.file_of(asset), chapters = {}, problems = {} }
    local path = dir .. "/" .. entry.file
    if within(root, path) then
      local text = fsio.is_file(path) and fsio.read(path) or nil
      if text then
        local parsed = M.parse(text)
        entry.etag, entry.chapters, entry.problems =
          fsio.etag(text), parsed.chapters, parsed.problems
      end
    end
    out[#out + 1] = entry
  end
  return out, false
end

---@class Tasks.ChaptersWritten
---@field id string
---@field asset string
---@field file string
---@field path string
---@field etag_before? string
---@field etag? string  # Absent when no file is left.
---@field changed boolean
---@field created boolean
---@field before? Tasks.Chapter[]  # The chapters there were; nil when the file held something these do not say.

---Write the chapters of a recording that is there; an empty list takes the file away (one with notes keeps them). A
---chapters file that is there is replaced only on the version read (`if_match`).
---A title longer than `MAX_TITLE` (a file written by another program) reaches a caller cut (`tasks.chapters`, the same
---cut as here). Sent back unchanged, the cut stands for the whole title: nobody asked to lose the rest of it.
---@param list Tasks.Chapter[] The checked chapters of the caller; changed in place.
---@param before Tasks.Chapter[] What the file holds.
local function keep_long_titles(list, before)
  local at, any = {}, {}
  for _, c in ipairs(before) do
    if vim.fn.strchars(c.title) > M.MAX_TITLE then
      local cut = vim.fn.strcharpart(c.title, 0, M.MAX_TITLE - 1) .. "\226\128\166"
      at[c.start_ms .. " " .. cut] = c.title
      any[cut] = c.title
    end
  end
  for _, c in ipairs(list) do
    c.title = at[c.start_ms .. " " .. c.title] or any[c.title] or c.title
  end
end

---@param id string
---@param opts { root?: string, asset: string, chapters: any, if_match?: string, dry_run?: boolean, restore?: boolean }
---@return Tasks.ChaptersWritten|nil
---@return string|nil err
---@return table|nil info
function M.set(id, opts)
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  local bad = { code = "invalid_argument" }
  local chapters, cerr = M.check(opts.chapters, opts.restore)
  if not chapters then
    return nil, cerr, bad
  end
  local asset = opts.asset
  if
    not asset:match("^assets/[^/]")
    or asset:find("[\\:%c]")
    or ("/" .. asset .. "/"):find("/%.%.?/")
    or asset:find("//", 1, true)
    or not M.is_recording(asset)
  then
    return nil, "asset must be a video or sound file below assets/", bad
  end
  local target, terr = require("tasks_nvim.mutate").attach_target(id, root)
  if not target then
    return nil, terr, { code = "not_found" }
  end
  local dir = fsio.dirname(target.path)
  if not target.folder or not fsio.is_file(dir .. "/" .. asset) then
    return nil, ("%s has no such recording"):format(target.id), { code = "not_found" }
  end
  local file = M.file_of(asset)
  local path = dir .. "/" .. file
  if not within(root, path) then
    return nil,
      ("%s: the chapters file is or lies behind a link: it is not written through"):format(
        target.id
      ),
      { code = "forbidden" }
  end
  local result = { id = target.id, asset = asset, file = file, path = path }
  local function write()
    local there = fsio.is_file(path)
    local old
    if there then
      local read_err
      old, read_err = fsio.read(path)
      if not old then
        return nil, "cannot read the chapters of " .. target.id .. ": " .. tostring(read_err)
      end
    end
    local actual = old and fsio.etag(old) or nil
    if opts.if_match ~= actual then
      return nil,
        ("the chapters of %s are not the version the change was made on"):format(target.id),
        { code = "conflict", actual = actual, expected = opts.if_match }
    end
    local parsed = old and M.parse(old) or { chapters = {}, problems = {}, notes = {} }
    keep_long_titles(chapters, parsed.chapters)
    result.etag_before = actual
    result.created = old == nil and #chapters > 0
    result.before = #parsed.problems == 0 and parsed.chapters or nil
    local text
    if #chapters > 0 or #parsed.notes > 0 then
      text = M.render(chapters, parsed.notes)
    end
    result.etag = text and fsio.etag(text) or nil
    result.changed = text ~= old
    if not result.changed or opts.dry_run then
      return true
    end
    local wrote, werr
    if not text then
      wrote, werr = fsio.remove(path)
    elseif old then
      wrote, werr = fsio.write_atomic(path, text)
    else
      wrote, werr = fsio.create_exclusive(path, text)
      if not wrote and fsio.is_exists(werr) then
        return nil,
          ("the chapters of %s are not the version the change was made on"):format(target.id),
          { code = "conflict" }
      end
    end
    if not wrote then
      return nil, "cannot write the chapters of " .. target.id .. ": " .. tostring(werr)
    end
    return true
  end
  local ok, err, info
  if opts.dry_run then
    ok, err, info = write()
  else
    ok, err, info = fsio.with_lock(path, write)
  end
  if not ok then
    return nil, err, info
  end
  return result, nil
end

return M
