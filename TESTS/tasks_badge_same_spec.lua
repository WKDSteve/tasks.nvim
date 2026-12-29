-- TESTS/tasks_badge_same_spec.lua -- the hint `level-badge-same` of `check`: levels of a learning path that show one and
-- the same picture, also when two SVG files differ only in what is not drawn; never for different pictures, never a
-- warning, and a badge that is missing takes no part.
-- @scans-data: the spec lists its fixture vault in the temp folder only

---@diagnostic disable: need-check-nil
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, has = H.eq, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local badges = require("tasks_nvim.badges")
  local check = require("tasks_nvim.check")

  local root = F.vault(H)
  local A = "lib.nvim"
  local dir = root .. "/" .. A .. "/ROADMAP/paths/lua"
  local function put(name, text)
    H.write(dir .. "/assets/badges/" .. name, text)
  end
  H.write(
    dir .. "/lua.md",
    table.concat({
      "---",
      "title: Lua lernen",
      "status: doing",
      "created: 2026-12-01",
      "updated: 2026-12-01",
      "---",
      "",
      "## Lernpunkte",
      "",
      "- [ ] Typen {xp=5} {#typen}",
      "",
      "## Level",
      "",
      "- [ ] 25 % · Eins · Badge assets/badges/eins.svg",
      "- [ ] 50 % · Zwei · Badge assets/badges/zwei.svg",
      "- [ ] 75 % · Drei · Badge assets/badges/drei.png",
      "- [ ] Pfad fertig · Badge assets/badges/ende.svg",
      "",
    }, "\n")
  )
  local function level_codes()
    local res = assert(check.run({ root = root, area = A, today = "2026-12-25" }))
    local found, message = {}, nil
    for _, list in ipairs({ res.findings, res.hints }) do
      for _, f in ipairs(list) do
        if f.code:match("^level%-") then
          found[#found + 1] = f.severity .. ":" .. f.code
          message = f.message
        end
      end
    end
    table.sort(found)
    return found, message
  end
  local function cloud(title, blank)
    return ('<svg viewBox="0 0 9 9" role="img" aria-label="%s">%s<!-- %s --><title id="t">%s</title><desc>%s</desc><rect width="9"/></svg>\n'):format(
      title,
      blank or "",
      title,
      title,
      title
    )
  end

  -- different pictures: nothing
  put("eins.svg", badges.svg("bronze"))
  put("zwei.svg", badges.svg("silber"))
  put("drei.png", "PNG 1")
  put("ende.svg", badges.svg("siegel"))
  eq(level_codes(), {})

  -- the same drawing under other titles and with other blanks: one hint that names the levels
  put("eins.svg", cloud("eins"))
  put("zwei.svg", cloud("zwei", "\n  "))
  put("ende.svg", cloud("ende"))
  local codes, message = level_codes()
  eq(codes, { "info:level-badge-same" })
  has(message, "line 14, 15, 17:")
  has(message, "(eins.svg, zwei.svg, ende.svg)")

  -- one attribute that is drawn makes another picture
  put("zwei.svg", (cloud("zwei"):gsub('width="9"', 'width="8"')))
  put("ende.svg", badges.svg("siegel"))
  eq(level_codes(), {})

  -- a missing badge has its own finding, two of them are no pair
  vim.fn.delete(dir .. "/assets/badges/eins.svg")
  vim.fn.delete(dir .. "/assets/badges/ende.svg")
  eq(level_codes(), { "warn:level-badge-missing", "warn:level-badge-missing" })

  -- two levels that name one file show one picture as well
  local text = H.read(dir .. "/lua.md")
  H.write(dir .. "/lua.md", (text:gsub("eins%.svg", "zwei.svg"):gsub("ende%.svg", "drei.png")))
  codes = level_codes()
  eq(codes, { "info:level-badge-same", "info:level-badge-same" })
end
