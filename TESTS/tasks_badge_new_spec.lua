-- TESTS/tasks_badge_new_spec.lua -- `tasks badge-new <path>` (`tasks_nvim.badges`): the four standard badges go into
-- `assets/badges/` of a learning path, the printed rows make a `## Level` that `check` accepts, a badge that is there
-- is kept, and only a learning path takes them.
-- @scans-data: the spec lists its fixture vault in the temp folder only

---@diagnostic disable: need-check-nil
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has, lacks = H.eq, H.ok, H.has, H.lacks
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local badges = require("tasks_nvim.badges")
  local check = require("tasks_nvim.check")
  local cli = require("tasks_nvim.cli")

  local TODAY = "2026-12-25"
  local root = F.vault(H)
  local A = "lib.nvim"
  local NAMES = { "bronze", "silber", "gold", "siegel" }

  ---@param argv string[]
  ---@return integer code
  ---@return string out
  ---@return string err
  local function run(argv)
    local out, err = {}, {}
    vim.list_extend(argv, { "--vault=" .. root, "--today=" .. TODAY })
    local code = cli.run(argv, {
      out = function(t)
        out[#out + 1] = t
      end,
      err = function(t)
        err[#err + 1] = t
      end,
    })
    return code, table.concat(out, "\n"), table.concat(err, "\n")
  end

  local paths_dir = root .. "/" .. A .. "/ROADMAP/paths"
  local plain, folder = paths_dir .. "/lua.md", paths_dir .. "/lua"
  local text = table.concat({
    "---",
    "title: Lua lernen",
    "status: doing",
    "created: 2026-12-01",
    "updated: 2026-12-01",
    "---",
    "",
    "Lua lesen können, siehe [die Aufgabe](../tasks/lesen.md).",
    "",
    "## Lernpunkte",
    "",
    "- [ ] Typen {xp=5} {#typen}",
    "",
  }, "\n")
  F.task(H, root, A, "lesen", F.meta("Lesen", "open"))
  H.write(plain, text)

  -- a plain path becomes a folder with the four files; its links follow
  local code, out, err = run({ "badge-new", A .. "/lua" })
  eq(code, 0, err)
  for _, name in ipairs(NAMES) do
    has(out, ("added\t%s/lua\tassets/badges/%s.svg"):format(A, name))
    eq(H.read(folder .. "/assets/badges/" .. name .. ".svg"), badges.svg(name), name)
  end
  has(out, "folderized\t" .. A .. "/lua\t")
  eq(vim.fn.filereadable(plain), 0, "no plain file beside the folder")
  local written = assert(H.read(folder .. "/lua.md"))
  has(written, "(../../tasks/lesen.md)")
  has(written, "updated: " .. TODAY)
  lacks(written, "## Level")

  -- the printed rows, copied into the file: levels with badges `check` finds nothing about
  local rows = {}
  for row in out:gmatch("level\t([^\n]+)") do
    rows[#rows + 1] = row
  end
  eq(#rows, #NAMES)
  H.write(folder .. "/lua.md", written .. "\n## Level\n\n" .. table.concat(rows, "\n") .. "\n")
  local function level_findings()
    local found = {}
    for _, f in ipairs(assert(check.run({ root = root, area = A, today = TODAY })).findings) do
      if f.code:match("^level%-") then
        found[#found + 1] = f.code
      end
    end
    return found
  end
  eq(level_findings(), {})
  local gold = folder .. "/assets/badges/gold.svg"
  vim.fn.delete(gold)
  eq(level_findings(), { "level-badge-missing" }, "the check does look at the badges")

  -- again: the missing one comes, one of the author's own stays
  local own = folder .. "/assets/badges/bronze.svg"
  H.write(own, "<svg/>")
  code, out, err = run({ "badge-new", A .. "/lua" })
  eq(code, 0, err)
  has(out, "added\t" .. A .. "/lua\tassets/badges/gold.svg")
  has(out, "kept\t" .. A .. "/lua\tassets/badges/bronze.svg")
  lacks(out, "folderized")
  eq(H.read(own), "<svg/>")
  eq(H.read(gold), badges.svg("gold"))

  -- all there: nothing is written
  local before = H.read(folder .. "/lua.md")
  code, out = run({ "badge-new", A .. "/lua" })
  eq(code, 0)
  lacks(out, "added")
  eq(H.read(folder .. "/lua.md"), before)

  -- only a learning path has levels
  local none, _, why = run({ "badge-new", A .. "/lesen" })
  eq(none, 1)
  has(why, "is no learning path")
  eq(vim.fn.isdirectory(root .. "/" .. A .. "/ROADMAP/tasks/lesen"), 0)
  eq((run({ "badge-new", A .. "/gibt-es-nicht" })), 1)
  eq((run({ "badge-new" })), 2)

  -- a picture needs no colour to tell its rank, loads nothing and runs nothing
  for i, name in ipairs(NAMES) do
    local svg = badges.svg(name)
    local _, stars = svg:gsub("translate%(", "")
    eq(stars, i < 4 and i or 0, name)
    has(svg, "<title>")
    for _, bad in ipairs({ "<script", "href", "<style", " on" }) do
      ok(not svg:find(bad, 1, true), name .. ": " .. bad)
    end
  end
end
