-- TESTS/tasks_intent_characters_spec.lua -- the characters every target of `wkd-intent/1` refuses and takes:
-- TESTS/intent/characters.json is a copy of appkit/schemas/wkd-intent/1/characters.json (the Python reference reads
-- the original). Both sides pin the same hash of the list: a change in appkit turns its test red and names this copy.

return function(H)
  local eq, ok = H.eq, H.ok
  local here = vim.fs.dirname(debug.getinfo(1, "S").source:sub(2))
  local intent = require("tasks_nvim.intent")
  local copy = H.read(here .. "/intent/characters.json")
  local cases = vim.json.decode(copy)
  local golden = H.read(here .. "/intent/tasks.new.json")

  ---A character as JSON writes it (`string.char(92)`: no escape of this file is involved, and U+0000 works too).
  ---@param point integer
  ---@return string
  local function escaped(point)
    local u = string.char(92) .. "u%04X"
    if point < 0x10000 then
      return u:format(point)
    end
    local rest = point - 0x10000
    return u:format(0xD800 + math.floor(rest / 0x400)) .. u:format(0xDC00 + rest % 0x400)
  end

  ---The character in a text, in a nested field a later version may add, and in a key.
  ---@param point integer
  ---@return table<string, string>
  local function documents(point)
    local out = {}
    for place, put in pairs({
      excerpt = function(doc)
        doc.finding.excerpt = "aHEREb"
      end,
      later = function(doc)
        doc.later = { x = { "aHEREb" } }
      end,
      key = function(doc)
        doc.later = { aHEREb = 1 }
      end,
    }) do
      local doc = vim.json.decode(golden)
      put(doc)
      local text, count = vim.json.encode(doc):gsub("HERE", function()
        return escaped(point)
      end)
      eq(count, 1, place)
      out[place] = text
    end
    return out
  end

  ok(#cases.refused > 0 and #cases.allowed > 0, "the list has both sides")
  for _, name in ipairs(cases.refused) do
    for place, text in pairs(documents(tonumber(name:sub(3), 16))) do
      local found = table.concat((intent.check(text)), "; ")
      ok(found:find("character", 1, true), ("%s in %s: %q"):format(name, place, found))
    end
  end
  for _, name in ipairs(cases.allowed) do
    for place, text in pairs(documents(tonumber(name:sub(3), 16))) do
      eq((intent.check(text)), {}, name .. " in " .. place)
    end
  end

  eq(
    vim.fn.sha256(table.concat(cases.refused, ",") .. "|" .. table.concat(cases.allowed, ",")),
    "9ade4c58cceb40136a4d850eb01dc81f4d9c812556fc8c18787bef3556ecc6b6",
    "the copy is not the list appkit pins (tools/test_check_wkd_intent.py)"
  )
end
