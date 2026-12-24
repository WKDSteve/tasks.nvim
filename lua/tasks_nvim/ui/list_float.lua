---@module 'tasks_nvim.ui.list_float'
---@brief A centred float over lines that are read again while it is open (`:Tasks activity`, `:Tasks order`).
---@description
--- `q`, `<Esc>` and leaving the window close it; the caller maps the rest. The buffer is gone with the window.

local M = {}

---Where the float lies for `lines`: centred, never larger than the editor.
---@param lines string[]
---@param title string
---@return table
local function layout(lines, title)
  local width = vim.fn.strdisplaywidth(title)
  for _, l in ipairs(lines) do
    width = math.max(width, vim.fn.strdisplaywidth(l))
  end
  width = math.min(width, math.max(10, vim.o.columns - 6))
  local height = math.min(#lines, math.max(3, vim.o.lines - 6))
  return {
    relative = "editor",
    row = math.max(0, math.floor((vim.o.lines - height) / 2) - 1),
    col = math.max(0, math.floor((vim.o.columns - width - 2) / 2)),
    width = width,
    height = height,
    border = "rounded",
    title = title,
    title_pos = "center",
  }
end

---@class Tasks.ListFloat
---@field buf integer
---@field win integer
---@field show fun(lines: string[], title: string, row?: integer)  # Other lines in the same window; the cursor on `row` (1).
---@field map fun(lhs: string, fn: function, desc: string)
---@field close fun()

---@param lines string[]
---@param title string
---@param filetype string
---@return Tasks.ListFloat
function M.open(lines, title, filetype)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = filetype
  local function fill(text)
    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, text)
    vim.bo[buf].modifiable = false
  end
  fill(lines)
  local place = layout(lines, title)
  place.style = "minimal"
  local win = vim.api.nvim_open_win(buf, true, place)
  vim.wo[win].wrap = false

  ---@type Tasks.ListFloat
  local float = {
    buf = buf,
    win = win,
    show = function(text, heading, row)
      fill(text)
      vim.api.nvim_win_set_config(win, layout(text, heading))
      vim.api.nvim_win_set_cursor(win, { math.min(row or 1, #text), 0 })
    end,
    map = function(lhs, fn, desc)
      vim.keymap.set("n", lhs, fn, { buffer = buf, nowait = true, silent = true, desc = desc })
    end,
    close = function()
      if vim.api.nvim_win_is_valid(win) then
        pcall(vim.api.nvim_win_close, win, true)
      end
    end,
  }
  float.map("q", float.close, "tasks: close")
  float.map("<Esc>", float.close, "tasks: close")
  vim.api.nvim_create_autocmd({ "WinLeave", "BufLeave" }, {
    buffer = buf,
    once = true,
    callback = function()
      -- scheduled: a window cannot be closed from inside the event that is leaving it
      vim.schedule(float.close)
    end,
  })
  return float
end

return M
