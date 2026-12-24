-- TESTS/tasks_project_includes_spec.lua -- an overview project (`includes: [<area>/<project>, ...]`): `tasks projects`
-- adds the learning paths of what it includes and shows the nesting, `projects --of=` has a table of its sub-projects
-- that renews itself, `check` finds a missing or circular one, and it is not finished before its parts.
-- @scans-data: the spec lists its fixture vault in the temp folder only

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok, has, lacks = H.eq, H.ok, H.has, H.lacks
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local cli = require("tasks_nvim.cli")
  local includes = require("tasks_nvim.includes")
  local paths = require("tasks_nvim.paths")
  local plans = require("tasks_nvim.plans")

  local TODAY = "2026-12-24"
  local root = F.vault(H)
  local A = "lib.nvim"
  local o = { root = root, today = TODAY }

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
    return code, table.concat(out), table.concat(err)
  end
  ---@param title string
  ---@return string id
  local function project(title)
    local made = assert(plans.new(
      A,
      vim.tbl_extend("force", o, {
        kind = "project",
        title = title,
        template = "learning",
      })
    ))
    return made.id
  end
  ---@param title string
  ---@param of string
  ---@param tree string
  ---@return string id
  local function path(title, of, tree)
    local made = assert(paths.new(A, vim.tbl_extend("force", o, { title = title, project = of })))
    local head = H.read(made.path):match("^(%-%-%-\n.-\n%-%-%-\n)")
    H.write(made.path, head .. "\n## Lernpunkte\n\n" .. tree .. "\n")
    return made.id
  end
  local function text_of(id)
    return H.read(root .. "/" .. A .. "/ROADMAP/projects/" .. id:match("[^/]+$") .. ".md")
  end
  ---@param id string
  ---@return string
  local function line_of(id)
    local code, out, err = run({ "projects" })
    eq(code, 0, err)
    for line in out:gmatch("[^\n]+") do
      if line:sub(1, #id + 1) == id .. "\t" then
        return line
      end
    end
    error("no line of " .. id .. " in " .. out)
  end

  local top, hana, basis = project("Overview"), project("Hana"), project("Basis")
  path("Gui", top, "- [x] a\n- [ ] b")
  local h1 = path("Hana one", hana, "- [x] a")
  path("Hana two", hana, "- [ ] a\n- [ ] b")
  path("Base one", basis, "- [ ] a")

  -- without includes nothing changes
  has(line_of(top), "paths 0/1 50 %")
  lacks(line_of(top), "includes")

  -- set: known projects only, no circle; the block of the overview is renewed at once
  local code, _, err = run({ "set", top, "includes=[" .. A .. "/nobody]" })
  eq(code, 2, "an unknown project is refused")
  has(err, "no project of that id")
  eq((run({ "set", top, "includes=[" .. h1 .. "]" })), 2, "a learning path is no project")
  code, _, err = run({ "set", top, "includes=[" .. hana .. "," .. basis .. "]" })
  eq(code, 0, err)
  has(text_of(top), "includes: [" .. hana .. ", " .. basis .. "]")
  has(text_of(top), "| `" .. hana .. "` Hana | planning | 0/2 | 50 % |")
  has(text_of(top), "Mit den Teilprojekten: Lernpfade 0/4 fertig, 37 %.")
  lacks(text_of(hana), "Teilprojekt", "the included project stays as it is")
  code, _, err = run({ "set", hana, "includes=" .. top })
  eq(code, 2, "a circle is refused")
  has(err, "closes a circle: " .. hana .. " -> " .. top .. " -> " .. hana)
  eq((run({ "set", hana, "includes=" .. hana })), 2, "itself is a circle too")

  -- a path counts once, also when its project is reached twice
  code, _, err = run({ "set", hana, "includes=" .. basis })
  eq(code, 0, err)
  has(line_of(top), "paths 0/4 37 %\tincludes " .. hana .. ", " .. basis)
  has(line_of(hana), "paths 0/3 33 %\tincludes " .. basis .. "\tpart of " .. top)
  has(line_of(basis), "paths 0/1 0 %\tpart of " .. hana .. ", " .. top)
  has(text_of(top), "| `" .. hana .. "` Hana | planning | 0/3 | 33 % |", "a change below arrives")

  -- a path of a sub-project ends: the overview above follows by itself
  assert(paths.close(h1, o))
  has(text_of(top), "| `" .. hana .. "` Hana | planning | 1/3 | 33 % |")
  code, _, err = run({ "set", hana, "status=doing" })
  eq(code, 0, err)
  has(text_of(top), "| `" .. hana .. "` Hana | doing |", "so does its status")

  -- `projects --of=` in English, and an overview with nothing of its own has no empty tables
  local bare = project("Umbrella")
  eq((run({ "set", bare, "includes=" .. basis })), 0)
  local shown = require("tasks_nvim.projects").overview(
    assert(require("tasks_nvim.projects").find(bare, o)),
    { root = root, plans = {}, open = {}, paths = paths.all(o), lang = "en" }
  )
  has(shown, "| Sub-project | Status | Learning paths | Progress |")
  has(shown, "With the sub-projects: learning paths 0/1 finished, 0 %.")
  lacks(shown, "No plans and no learning paths yet.")
  lacks(shown, "| Stage |")

  -- it is not finished before its parts; a finished part keeps its row
  code, _, err = run({ "project-close", bare })
  eq(code, 1, "an open sub-project holds it")
  has(err, basis)
  for _, f in ipairs(paths.all(o)) do
    if f.project == basis then
      assert(paths.close(f.id, o))
    end
  end
  -- (the last path may have finished the project with it)
  if require("tasks_nvim.projects").find(basis, o) then
    code, _, err = run({ "project-close", basis })
    eq(code, 0, err)
  end
  has(text_of(bare), "| `" .. basis .. "` Basis | done | 1/1 | 100 % |")
  code, _, err = run({ "project-close", bare })
  eq(code, 0, err)

  -- check: a hand-written list with a missing project and a circle; a plan or path has no includes
  local function codes()
    local found = {}
    for _, f in
      ipairs(assert(require("tasks_nvim.check").run({ root = root, today = TODAY })).findings)
    do
      found[f.code] = (found[f.code] or 0) + 1
    end
    return found
  end
  local before = codes()
  eq(before["project-includes-unknown"], nil, "a finished sub-project is known")
  eq(before["project-includes-cycle"], nil)
  local file = root .. "/" .. A .. "/ROADMAP/projects/hana.md"
  H.write(
    file,
    (H.read(file):gsub("includes: [^\n]*", "includes: [" .. A .. "/gone, " .. top .. "]", 1))
  )
  local after = codes()
  eq(after["project-includes-unknown"], 1, "the missing one")
  eq(after["project-includes-cycle"], 1, "one finding per circle")
  local wrong = path("Wrong", top, "- [ ] a")
  local wrong_file = root .. "/" .. A .. "/ROADMAP/paths/" .. wrong:match("[^/]+$") .. ".md"
  H.write(wrong_file, (H.read(wrong_file):gsub("^%-%-%-\n", "---\nincludes: [" .. hana .. "]\n")))
  eq(codes()["path-includes"], 1, "a learning path includes no project")

  -- a circle ends where it closes
  local idx = {
    ["a/x"] = { id = "a/x", includes = { "a/y" } },
    ["a/y"] = { id = "a/y", includes = { "a/x", "a/z", "a/none" } },
    ["a/z"] = { id = "a/z", includes = {} },
  }
  eq(includes.below(idx, "a/x"), { "a/y", "a/z" })
  eq(includes.above(idx, { ["a/z"] = true }), { "a/x", "a/y" })
  eq(includes.cycles(idx), { { "a/x", "a/y" } })
  ok(not includes.any({ { includes = {} }, {} }))
end
