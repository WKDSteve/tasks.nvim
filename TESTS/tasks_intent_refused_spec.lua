-- TESTS/tasks_intent_refused_spec.lua -- the documents every target of `wkd-intent/1` refuses: TESTS/intent/refused/
-- holds copies of appkit/schemas/wkd-intent/1/refused/ (the Python reference reads the originals), so both sides are
-- checked against the same files.

return function(H)
  local eq, ok = H.eq, H.ok
  local here = vim.fs.dirname(debug.getinfo(1, "S").source:sub(2))
  local intent = require("tasks_nvim.intent")
  local seen = 0
  for name in vim.fs.dir(here .. "/intent/refused") do
    local field = name:match("^(.+)%-line%-break%.json$")
    ok(field, "an unexpected file: " .. name)
    seen = seen + 1
    local found = table.concat((intent.check(H.read(here .. "/intent/refused/" .. name))), "; ")
    ok(found:find("finding." .. field .. " has a line break", 1, true), name .. ": " .. found)
  end
  eq(seen, 4)
end
