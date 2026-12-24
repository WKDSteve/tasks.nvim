---@module 'tasks_nvim.ui.learn_links'
---@brief The links of a learning point as their labels: the targets are hidden, the text of the file stays as it is.
---@description
--- A reading point can hold a dozen links with long relative paths (`[3.1 Prozess](../../../../Literatur/x.pdf#page=132)`).
--- The learning tree view (`tasks_nvim.ui.learn`) shows such a line as its text with the labels:
---
---  - a line that needs no more rows with its targets than without them: brackets and target concealed (`conceal`);
---  - a line that does: Neovim wraps a line by its whole text, concealed or not, so the row count would stay (25 rows
---    for a point with 14 links). The line is hidden as a whole (`conceal_lines`) and its text with the labels, wrapped
---    here, stands below the last visible row above it (virtual lines of a hidden row are hidden with it).
---
--- The line of the cursor always shows its real text, so a target is there to be read, changed and followed (`gx`).
---
--- Not its job: what a point is (`tasks_nvim.lernbaum`), what a link is (`tasks_nvim.mdlinks`), when to draw
--- (`tasks_nvim.ui.learn`).

local mdlinks = require("tasks_nvim.mdlinks")

local M = {}

---The namespace of the labels (apart from the progress and the images: it is drawn anew when the cursor changes line).
M.ns = vim.api.nvim_create_namespace("tasks_learn_links")

---The highlight group of a label.
M.HL = "Underlined"

---@class Tasks.LearnRow
---@field row integer                 # 1-based buffer row of the point.
---@field text string                 # The line as it is in the buffer.
---@field links Tasks.MdInline[]
---@field level integer               # Fold level of the row.
---@field eol? string                 # Virtual text behind the line (progress, XP): shown behind the labels as well.
---@field below? string               # A placeholder line below it (an image).
---@field fit? { width: integer, lines: table[]|false }  # `labels_for` of the last width (the cursor moves often).

---The line with the labels in place of the links, as chunks `{ text, highlight? }`.
---@param row Tasks.LearnRow
---@return { [1]: string, [2]?: string }[]
function M.chunks(row)
  local out, at = {}, 1
  local function add(text, hl)
    if text ~= "" then
      out[#out + 1] = { text, hl }
    end
  end
  for _, l in ipairs(row.links) do
    add(row.text:sub(at, l.from - 1))
    add(l.label, M.HL)
    at = l.to + 1
  end
  add(row.text:sub(at))
  if row.eol then
    add(row.eol, "Comment")
  end
  return out
end

---Break chunks into lines of at most `width` cells, at blanks where there is one; the lines after the first are
---indented by `indent` blanks. A word longer than a line is cut.
---@param chunks { [1]: string, [2]?: string }[]
---@param width integer
---@param indent integer
---@return { [1]: string, [2]?: string }[][]
function M.wrap(chunks, width, indent)
  width = math.max(width, 1)
  indent = math.min(indent, math.floor(width / 2))
  local lines = { {} }
  local used, fresh = 0, true
  local function put(text, hl)
    local line = lines[#lines]
    local last = line[#line]
    if last and last[2] == hl then
      last[1] = last[1] .. text
    else
      line[#line + 1] = { text, hl }
    end
    used = used + vim.fn.strdisplaywidth(text)
  end
  local function break_line()
    lines[#lines + 1] = {}
    used, fresh = 0, true
    if indent > 0 then
      put((" "):rep(indent), nil)
    end
  end
  for _, chunk in ipairs(chunks) do
    local text = chunk[1]:gsub("\t", "    ")
    for blanks, word in text:gmatch("(%s*)(%S*)") do
      if blanks ~= "" or word ~= "" then
        local w = vim.fn.strdisplaywidth(word)
        if
          used + #blanks + w > width
          and not (fresh and #lines > 1)
          and word ~= ""
          and used > 0
        then
          break_line()
          blanks = ""
        elseif fresh and #lines > 1 then
          blanks = ""
        end
        if blanks ~= "" and used + #blanks <= width then
          put(blanks, chunk[2])
        end
        while word ~= "" do
          local room = width - used
          if vim.fn.strdisplaywidth(word) <= room then
            put(word, chunk[2])
            fresh = false
            break
          end
          -- the characters that fit (at least one, so this ends)
          local n = vim.fn.strchars(word)
          while n > 1 and vim.fn.strdisplaywidth(vim.fn.strcharpart(word, 0, n)) > room do
            n = n - 1
          end
          put(vim.fn.strcharpart(word, 0, n), chunk[2])
          word = vim.fn.strcharpart(word, n)
          if word ~= "" then
            break_line()
          end
        end
      end
    end
  end
  return lines
end

---@param text string
---@param width integer
---@return integer
local function rows_of(text, width)
  return math.max(1, math.ceil(vim.fn.strdisplaywidth(text) / width))
end

---The wrapped lines that stand in for a row at `width` cells; false when they need no fewer rows than the row itself.
---@param r Tasks.LearnRow
---@param width integer
---@return { [1]: string, [2]?: string }[][]|false
local function labels_for(r, width)
  if not (r.fit and r.fit.width == width) then
    local lines = M.wrap(M.chunks(r), width, #(r.text:match("^%s*")) + 6)
    r.fit = { width = width, lines = #lines < rows_of(r.text .. (r.eol or ""), width) and lines }
  end
  return r.fit.lines
end

---Draw the labels of a buffer anew.
---@param buf integer
---@param rows Tasks.LearnRow[]           # The points with links, top down.
---@param levels table<integer, integer>  # Buffer row -> fold level (missing: 0).
---@param win? integer                    # The window whose cursor row keeps its text (nil: only `conceal`).
function M.draw(buf, rows, levels, win)
  vim.api.nvim_buf_clear_namespace(buf, M.ns, 0, -1)
  local width, cursor
  if win and vim.api.nvim_win_is_valid(win) then
    -- virtual lines are the buffer's, not a window's: they must fit the narrowest window that shows it
    for _, w in ipairs(vim.fn.win_findbuf(buf)) do
      if vim.wo[w].wrap then
        local info = vim.fn.getwininfo(w)[1]
        width = math.min(width or math.huge, math.max(1, info.width - info.textoff))
      end
    end
    cursor = vim.api.nvim_win_get_cursor(win)[1]
  end
  ---@type table<integer, boolean>
  local hidden = {}
  ---@type table<integer, table[]>
  local below = {}
  for _, r in ipairs(rows) do
    local lines
    -- a row that starts a fold (a parent) stays: its fold text is made of it
    if width and r.row ~= cursor and (levels[r.row + 1] or 0) <= r.level then
      lines = labels_for(r, width)
    end
    -- the row the labels stand below: the next one above that is not hidden. It must be in the same fold, else closing
    -- the fold above would take the labels of this point with it
    local anchor = r.row - 1
    while hidden[anchor] do
      anchor = anchor - 1
    end
    local usable = lines and anchor >= 1 and (levels[anchor] or 0) <= r.level
    if usable then
      -- the line of a code fence is hidden by the Markdown highlighting itself, and would take the labels with it
      local above = vim.api.nvim_buf_get_lines(buf, anchor - 1, anchor, false)[1] or ""
      usable = not (above:match("^[%s>]*```") or above:match("^[%s>]*~~~"))
    end
    if lines and usable then
      hidden[r.row] = true
      vim.api.nvim_buf_set_extmark(buf, M.ns, r.row - 1, 0, { conceal_lines = "" })
      below[anchor] = below[anchor] or {}
      vim.list_extend(below[anchor], lines)
      if r.below then
        table.insert(below[anchor], { { r.below, "Comment" } })
      end
    else
      for _, l in ipairs(r.links) do
        vim.api.nvim_buf_set_extmark(
          buf,
          M.ns,
          r.row - 1,
          l.from - 1,
          { end_col = l.label_from - 1, conceal = "" }
        )
        vim.api.nvim_buf_set_extmark(
          buf,
          M.ns,
          r.row - 1,
          l.label_from - 1,
          { end_col = l.label_to, hl_group = M.HL }
        )
        vim.api.nvim_buf_set_extmark(
          buf,
          M.ns,
          r.row - 1,
          l.label_to,
          { end_col = l.to, conceal = "" }
        )
      end
    end
  end
  for anchor, lines in pairs(below) do
    vim.api.nvim_buf_set_extmark(buf, M.ns, anchor - 1, 0, { virt_lines = lines })
  end
end

---The links of a point's line that are shown as labels (an image is none).
---@param line string
---@return Tasks.MdInline[]
function M.links_of(line)
  return vim.tbl_filter(function(l)
    return not l.image and l.label:match("%S") ~= nil
  end, mdlinks.inline(line))
end

return M
