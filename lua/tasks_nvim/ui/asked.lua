---@module 'tasks_nvim.ui.asked'
---@brief Where a command was asked for, for an answer that comes later (a picker, a form, a job).
---@description
--- A picker stays open while another window is visited, and a job of ai-desktop or testing.nvim answers minutes later.
--- What opens then belongs to the window the command was typed in, not to the one that is current by chance:
---
---  - a picked file opens in that window as long as it shows the same buffer, and in no other one (`back`);
---  - a scratch buffer opens beside it, and takes the focus only from a person who is still there (`scratch`).

local notify = require("lib.nvim.notify").create("[tasks]")

local api = vim.api
local M = {}

---@class Tasks.Asked
---@field win integer
---@field buf integer  # What `win` showed then.
---@field below? Tasks.Asked  # `win` is a float (the dashboard): the window below it, for when the float is closed.

---@param win integer
---@return boolean
local function floats(win)
  return api.nvim_win_get_config(win).relative ~= ""
end

---@return Tasks.Asked
function M.here()
  local win = api.nvim_get_current_win()
  local asked = { win = win, buf = api.nvim_win_get_buf(win) }
  if floats(win) then
    local below = vim.fn.win_getid(vim.fn.winnr("#"))
    if below == 0 or floats(below) then
      below = vim.iter(api.nvim_tabpage_list_wins(0)):find(function(w)
        return not floats(w)
      end)
    end
    asked.below = { win = below, buf = api.nvim_win_get_buf(below) }
  end
  return asked
end

---The place of `asked` as it is now: a float that was closed gives way to the window below it.
---@param asked Tasks.Asked
---@return Tasks.Asked
local function place(asked)
  return asked.below and not api.nvim_win_is_valid(asked.win) and asked.below or asked
end

---Whether the window is there and shows the same buffer.
---@param asked Tasks.Asked
---@return boolean
local function unchanged(asked)
  return api.nvim_win_is_valid(asked.win) and api.nvim_win_get_buf(asked.win) == asked.buf
end

---Go to the window of `asked`, to open `what` in it. When it is closed or shows another buffer nothing changes and a
---message says that `what` was not opened.
---@param asked Tasks.Asked
---@param what string
---@return boolean there
function M.back(asked, what)
  asked = place(asked)
  if not unchanged(asked) then
    notify.warn(
      "not opened, the window it was asked in is closed or shows another buffer: " .. what
    )
    return false
  end
  api.nvim_set_current_win(asked.win)
  return true
end

---Whether the person is still where it was asked, and not typing or selecting. A scratch buffer of an earlier answer
---(`tasks://...`) took the focus itself: being in one, beside that window, is no moving on.
---@param asked Tasks.Asked
---@return boolean
function M.still(asked)
  asked = place(asked)
  if not unchanged(asked) or api.nvim_get_mode().mode:sub(1, 1) ~= "n" then
    return false
  end
  if api.nvim_get_current_win() == asked.win then
    return true
  end
  return api.nvim_win_get_tabpage(asked.win) == api.nvim_get_current_tabpage()
    and vim.startswith(api.nvim_buf_get_name(0), "tasks://")
end

---Show `buf` in a split below the window of `asked` (at the bottom of the current tab page when that one is gone or
---shows another buffer), without the focus.
---@param buf integer
---@param asked Tasks.Asked
local function beside(buf, asked)
  asked = place(asked)
  -- Splitting raises when the window is too low for it.
  local opened = unchanged(asked)
    and pcall(api.nvim_open_win, buf, false, { split = "below", win = asked.win })
  if not opened then
    api.nvim_open_win(buf, false, { split = "below", win = -1 })
  end
end

---The scratch buffer `name`, shown in a window; a second call for the same name takes the same buffer (a name is
---unique). Hidden, not wiped, when its window goes: what was pasted into it survives.
---@param name string
---@param asked Tasks.Asked
---@return integer buf
function M.scratch(name, asked)
  local buf, new
  for _, b in ipairs(api.nvim_list_bufs()) do
    if api.nvim_buf_get_name(b) == name then
      buf = b
    end
  end
  if not buf then
    new = true
    buf = api.nvim_create_buf(true, false)
    vim.bo[buf].buftype = "nofile"
    vim.bo[buf].bufhidden = "hide"
    vim.bo[buf].swapfile = false
    api.nvim_buf_set_name(buf, name)
  end
  local win = vim.fn.bufwinid(buf)
  if M.still(asked) then
    if win ~= -1 then
      api.nvim_set_current_win(win)
    else
      vim.cmd("botright sbuffer " .. buf)
    end
  elseif win == -1 then
    beside(buf, asked)
  end
  if new then
    -- In its window by now, which the options of a filetype plugin are for.
    vim.bo[buf].filetype = "markdown"
  end
  return buf
end

return M
