---@module 'tasks_nvim.selfcheck'
---@brief The questions of `## Selbstcheck` of a learning path: read them, add some, take some out again.
---@description
--- Pure text in, text out, on the body below the frontmatter (`paths.add_questions` holds the lock and writes). A
--- question is a top level list item of the section, numbered (`3. ...`) or a bullet, with the lines that belong to it.
--- The first list item after the heading starts the list; text, comments and code blocks around it are no questions.
---
--- What is added may come from a model: it is foreign text. `clean` makes one line of it that opens nothing (no heading,
--- no list, no quote, no code block, no comment), so a question can never start a section of the path or hide what
--- follows. Every other byte of the body stays as it is, a carriage return at a line's end included.

local M = {}

---How many questions a path should have (LP-13: 8 to 12).
M.MIN = 8
M.MAX = 12
---The most questions one call adds, and the most characters of one.
M.MAX_ADD = 20
M.MAX_LENGTH = 300

---Why a question stays: taking it out could not be undone.
local NOT_BACK = "a question written by hand would not come back as it is: take it out in the file"

local HEADING = { de = "## Selbstcheck", en = "## Self check" }

---@param line string
---@return boolean
local function is_heading(line)
  local text = line:gsub("%s+$", "")
  return text == HEADING.de or text == HEADING.en
end

---The parts of a list item at the left edge: its marker with the blanks behind it, its number, its text.
---@param line string
---@return { marker: string, num?: integer, sep?: string, text: string }|nil
local function item_of(line)
  local num, sep, blanks, text = line:match("^(%d+)([.)])(%s+)(%S.*)$")
  if num and #num <= 6 then
    return { marker = num .. sep .. blanks, num = tonumber(num), sep = sep, text = text }
  end
  local marker, rest = line:match("^([-*+]%s+)(%S.*)$")
  if not marker then
    return nil
  end
  local box, after = rest:match("^(%[.%]%s+)(%S.*)$")
  return { marker = marker .. (box and "[ ] " or ""), text = after or rest }
end

---One line with single blanks.
---@param text string
---@return string
local function squeeze(text)
  return vim.trim((text:gsub("%s+", " ")))
end

---@class Tasks.SelfcheckQuestion
---@field text string    # One line, as written.
---@field text_last integer  # The last line of the text; what stands below it, indented, is its answer.
---@field first integer  # Its first line in the body.
---@field last integer   # Its last line (the lines that belong to it included).
---@field marker string
---@field num? integer
---@field sep? string

---@class Tasks.Selfcheck
---@field lines string[]     # The body, split at the line breaks (a carriage return stays on its line).
---@field heading? integer   # The line of `## Selbstcheck`, absent without the section.
---@field last? integer      # The last line of the section.
---@field questions Tasks.SelfcheckQuestion[]

---Read the section. Never raises; without the section `heading` is absent and `questions` empty.
---@param body string
---@return Tasks.Selfcheck
function M.parse(body)
  local lines = vim.split(body, "\n", { plain = true })
  local out = { lines = lines, questions = {} }
  local fence, comment = nil, false
  local current, blank = nil, false
  for i, raw in ipairs(lines) do
    local line = raw:gsub("\r$", "")
    local plain = false
    if fence then
      if line:match("^%s*" .. fence) then
        fence = nil
      end
    elseif comment then
      comment = not line:find("-->", 1, true)
    elseif line:match("^%s*```") or line:match("^%s*~~~") then
      fence = line:match("^%s*(```)") or "~~~"
    elseif line:match("^%s*<!%-%-") then
      comment = not line:find("-->", 1, true)
    else
      plain = true
    end
    if plain and line:match("^##?%s") then
      if out.heading then
        out.last = i - 1
        break
      end
      if is_heading(line) then
        out.heading = i
      end
    elseif out.heading then
      local item = plain and item_of(line) or nil
      if item then
        current = {
          text = item.text,
          text_last = i,
          first = i,
          last = i,
          marker = item.marker,
          num = item.num,
          sep = item.sep,
        }
        out.questions[#out.questions + 1] = current
      elseif line:match("^%s*$") then
        blank = true
      elseif current and line:match("^%s") then
        -- an indented line belongs to the question, also after a blank line; only the lines right below are its text
        if
          plain
          and not blank
          and current.text_last == i - 1
          and not line:match("^%s+[-*+]%s")
          and not line:match("^%s+%d+[.)]%s")
        then
          current.text = current.text .. " " .. line
          current.text_last = i
        end
        current.last = i
      elseif current and plain and not blank and not line:match("^#") then
        -- a line that goes on without an indent is still the question
        if current.text_last == i - 1 then
          current.text = current.text .. " " .. line
          current.text_last = i
        end
        current.last = i
      else
        current = nil
      end
      if not line:match("^%s*$") then
        blank = false
      end
    end
  end
  if out.heading and not out.last then
    out.last = #lines
  end
  for _, q in ipairs(out.questions) do
    q.text = squeeze(q.text)
  end
  return out
end

---The questions as texts, in the order of the file.
---@param body string
---@return string[]
function M.texts(body)
  return vim.tbl_map(function(q)
    return q.text
  end, M.parse(body).questions)
end

---A question as it may stand behind a list marker: one line, without the signs that would open a block there.
---@param text any
---@return string|nil text
---@return string|nil err
function M.clean(text)
  if type(text) ~= "string" then
    return nil, "a question must be a text"
  end
  local out = squeeze(text)
  local before
  repeat
    before = out
    out = out
      :gsub("^#+%s+", "")
      :gsub("^>%s*", "")
      :gsub("^[-*+]%s+", "")
      :gsub("^%d+[.)]%s+", "")
      :gsub("^%[.%]%s+", "")
      :gsub("^```+%s*", "")
      :gsub("^~~~+%s*", "")
  until out == before
  -- a comment would hide what follows, a tag at the start opens a block of HTML
  out = out:gsub("<!%-%-", "<\\!--"):gsub("^<([%a/?])", "\\<%1")
  if not out:find("[%w\128-\255]") then
    return nil, "a question is empty"
  end
  if vim.fn.strchars(out) > M.MAX_LENGTH then
    return nil, ("a question is longer than %d characters"):format(M.MAX_LENGTH)
  end
  return out
end

---@param text string
---@return string
local function same_key(text)
  return vim.fn.tolower(squeeze(text))
end

---What names a question outside its file: 16 hex digits of its text, whatever its number, its blanks and its case.
---@param text string
---@return string
function M.key(text)
  return vim.fn.sha256(same_key(text)):sub(1, 16)
end

---The most bytes of an answer a reader is given.
M.MAX_ANSWER = 4096

---The questions of a path file, each text once: with its `key` and, when lines stand below it, indented, the `answer`
---the author wrote there (their common indent taken away).
---@param text string  # The whole file.
---@return { key: string, text: string, answer?: string }[]
function M.of_file(text)
  local parsed = require("lib.nvim.markdown.frontmatter").parse(text)
  local sec = M.parse(parsed and parsed.body or "")
  local out, seen = {}, {}
  for _, q in ipairs(sec.questions) do
    local key = M.key(q.text)
    if not seen[key] then
      seen[key] = true
      local lines, indent = {}, nil
      for l = q.text_last + 1, q.last do
        local line = sec.lines[l]:gsub("%s+$", "")
        lines[#lines + 1] = line
        if line ~= "" then
          local own = #line:match("^%s*")
          indent = math.min(indent or own, own)
        end
      end
      local answer = vim.trim(table.concat(
        vim.tbl_map(function(line)
          return line:sub((indent or 0) + 1)
        end, lines),
        "\n"
      ))
      out[#out + 1] = {
        key = key,
        text = q.text,
        answer = answer ~= "" and require("tasks_nvim.cut")(answer, M.MAX_ANSWER) or nil,
      }
    end
  end
  return out
end

---The body with `texts` added below the last question, numbered on (or with the bullet of the list); a question the
---section has already, or one given twice, is left out. Without the section it is added at the end of the body.
---@param body string
---@param texts string[]
---@param opts? { lang?: string }
---@return string|nil body
---@return string[]|string added_or_err  # The questions as written, or why there is no new body.
function M.add(body, texts, opts)
  if #texts == 0 then
    return nil, "give at least one question"
  elseif #texts > M.MAX_ADD then
    return nil, ("more than %d questions at once"):format(M.MAX_ADD)
  end
  local sec = M.parse(body)
  local known, added = {}, {}
  for _, q in ipairs(sec.questions) do
    known[same_key(q.text)] = true
  end
  for _, text in ipairs(texts) do
    local q, err = M.clean(text)
    if not q then
      return nil, err or "a question cannot be written"
    end
    if not known[same_key(q)] then
      known[same_key(q)] = true
      added[#added + 1] = q
    end
  end
  if #added == 0 then
    return body, added
  end
  local lines = sec.lines
  local final = sec.questions[#sec.questions]
  local at, new = final and final.last or sec.last or #lines, {}
  if not final then
    while at > (sec.heading or 0) and lines[at]:match("^%s*$") do
      at = at - 1
    end
    if not sec.heading then
      if at > 0 then
        new[1] = ""
      end
      new[#new + 1] = HEADING[(opts or {}).lang] or HEADING.de
    end
    new[#new + 1] = ""
  end
  for i, q in ipairs(added) do
    local marker = final and final.marker or (i .. ". ")
    if final and final.num then
      marker = (final.num + i) .. final.sep .. " "
    end
    new[#new + 1] = marker .. q
  end
  local after = vim.list_slice(lines, at + 1)
  if #after == 0 then
    after = { "" }
  elseif after[1]:match("^%S") then
    new[#new + 1] = ""
  end
  local cr = (lines[math.max(at, 1)] or ""):match("\r$") or ""
  if cr ~= "" then
    for i, line in ipairs(new) do
      new[i] = line .. cr
    end
  end
  local out = vim.list_slice(lines, 1, at)
  vim.list_extend(out, new)
  vim.list_extend(out, after)
  return table.concat(out, "\n"), added
end

---The body without the questions `texts` (the way back of `add`): each is looked for from the end, as written. A
---section with nothing left in it goes with its heading. A question `add` would not write again as it stands is refused
---and nothing goes: one written by hand may be longer, ticked, run over several lines, start with a sign `clean` takes
---away, or stand there twice. So whatever is taken out can come back.
---@param body string
---@param texts string[]
---@return string|nil body
---@return string|nil err
function M.remove(body, texts)
  if #texts == 0 then
    return nil, "give at least one question"
  end
  local sec = M.parse(body)
  local lines, gone = sec.lines, {}
  for _, text in ipairs(texts) do
    local hit
    for i = #sec.questions, 1, -1 do
      if not gone[i] and sec.questions[i].text == squeeze(tostring(text)) then
        hit = i
        break
      end
    end
    if not hit then
      return nil, "a question to remove is not in the section"
    end
    local q = sec.questions[hit]
    if q.first ~= q.last or lines[q.first]:gsub("%s+$", "") ~= q.marker .. q.text then
      return nil, NOT_BACK
    end
    gone[hit] = true
  end
  local drop = {}
  for i in pairs(gone) do
    for l = sec.questions[i].first, sec.questions[i].last do
      drop[l] = true
    end
  end
  local left = false
  for l = (sec.heading or 0) + 1, sec.last or 0 do
    left = left or not (drop[l] or lines[l]:match("^%s*$"))
  end
  if not left and sec.heading then
    -- the heading goes with its blank lines, the ones before the next section stay
    local last = sec.last
    while last > sec.heading and not drop[last] do
      last = last - 1
    end
    for l = sec.heading, last do
      drop[l] = true
    end
  end
  local out = {}
  for l, line in ipairs(lines) do
    local empty = line:match("^%s*$") ~= nil
    -- where lines went, the blank ones before and after them are one
    local double = empty and drop[l - 1] and (out[#out] or ""):match("^%s*$")
    if not drop[l] and not double then
      out[#out + 1] = line
    end
  end
  local rest = table.concat(out, "\n")
  local again, back = M.add(rest, texts)
  if not again or not vim.deep_equal(back, vim.tbl_map(squeeze, texts)) then
    return nil, NOT_BACK
  end
  return rest
end

return M
