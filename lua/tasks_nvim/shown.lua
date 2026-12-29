---@module 'tasks_nvim.shown'
---@brief A value from a file as it may appear in a message.

local cut = require("tasks_nvim.cut")
local fsio = require("tasks_nvim.fsio")

---The most bytes of a value a message shows.
local MAX = 40

---Control characters gone, 40 bytes at most, and never half a character at the cut (`tasks_nvim.cut`).
---@param v any
---@return string
return function(v)
  local s = fsio.clean(tostring(v))
  return #s > MAX and cut(s, MAX) .. "..." or s
end
