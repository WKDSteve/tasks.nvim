---@module 'tasks_nvim.cut'
---@brief The beginning of a text, within a number of bytes and never with half a character at its end.

---At most `max` bytes of `s`, cut in front of a character. Half of one shows as U+FFFD in a document (`contract.encode`
---replaces what is no UTF-8) and goes out as it is where a text is printed. The text may come out up to three bytes
---shorter than `max`, never longer.
---@param s string
---@param max integer  # bytes
---@return string
return function(s, max)
  if #s <= max then
    return s
  end
  local cut = max
  -- back over continuation bytes (0x80 to 0xBF), so that the cut is in front of a character
  while cut > 0 do
    local b = s:byte(cut + 1)
    if b < 0x80 or b > 0xBF then
      break
    end
    cut = cut - 1
  end
  return s:sub(1, cut)
end
