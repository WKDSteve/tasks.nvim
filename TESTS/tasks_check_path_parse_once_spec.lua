-- TESTS/tasks_check_path_parse_once_spec.lua -- the check asks for the learning paths several times (its own findings,
-- competences, projects): the tree of one body is parsed once, and a changed body is parsed again.

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local check = require("tasks_nvim.check")
  local lernbaum = require("tasks_nvim.lernbaum")

  local root = F.vault(H)
  local dir = root .. "/lib.nvim/ROADMAP/paths"
  vim.fn.mkdir(dir, "p")
  -- a body no other spec has: what is shared is shared by content
  local function body(extra)
    return table.concat({
      "---",
      "title: Parsed once",
      "status: open",
      "---",
      "",
      "## Lernpunkte",
      "",
      "- [ ] Parsed once by the check {#once}",
      extra or "",
      "",
    }, "\n")
  end
  H.write(dir .. "/once.md", body())

  local parse = lernbaum.parse
  local seen = 0
  lernbaum.parse = function(text)
    if (text or ""):find("Parsed once by the check", 1, true) then
      seen = seen + 1
    end
    return parse(text)
  end

  local function stray()
    local res = assert(check.run({ root = root }))
    local n = 0
    for _, f in ipairs(res.findings) do
      if f.code == "path-stray-line" then
        n = n + 1
      end
    end
    return n
  end

  local done, err = pcall(function()
    eq(stray(), 0)
    eq(seen, 1, "one body, one parse, however often the check asks for the paths")

    -- the file changes: the next check sees it (the tree is kept by the content, never by the path alone)
    H.write(dir .. "/once.md", body("a line that is no point"))
    eq(stray(), 1, "the changed body is read")
    eq(seen, 2)

    H.write(dir .. "/once.md", body())
    eq(stray(), 0, "and changed back, the finding is gone")
    ok(seen <= 3)
  end)
  lernbaum.parse = parse
  if not done then
    error(err, 0)
  end
end
