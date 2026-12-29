---@module 'tasks_nvim.shown'
---@brief A value from a file as it may appear in a message.

local fsio = require("tasks_nvim.fsio")

---The most bytes of a value a message shows.
local MAX = 40

---Control characters gone, 40 bytes at most, and never half a character at the cut: the message goes into JSON
---documents (`tasks.hello`), and a strict reader refuses a whole document over one byte that is not UTF-8.
---@param v any
---@return string
return function(v)
  local s = fsio.clean(tostring(v))
  if #s <= MAX then
    return s
  end
  local cut = MAX
  -- back over continuation bytes (0x80 to 0xBF), so that the cut is in front of a character
  while cut > 0 do
    local b = s:byte(cut + 1)
    if b < 0x80 or b > 0xBF then
      break
    end
    cut = cut - 1
  end
  return s:sub(1, cut) .. "..."
end
