-- TESTS/tasks_project_overview_refresh_spec.lua -- the generated `overview=<id>` block in a project file is renewed by
-- itself when a learning path of the project comes (`path-new --project=`), changes (`set <path> project=`) or ends
-- (`path_close`), the old and the new project alike, without `chain.marker_docs`; a project without the block is left
-- alone, and a path of no project writes nothing.
-- @scans-data: the spec lists its fixture vault in the temp folder only

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, has, lacks = H.eq, H.has, H.lacks
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local cli = require("tasks_nvim.cli")
  local ops_mod = require("tasks_nvim.ops")

  local TODAY = "2026-12-20"
  local root = F.vault(H)
  local A = "lib.nvim"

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
  local function project_text(slug)
    return H.read(root .. "/" .. A .. "/ROADMAP/projects/" .. slug .. ".md")
  end

  for _, name in ipairs({ "Rust-Stack", "Go-Stack" }) do
    local code, _, err = run({ "project-new", A, name, "--template=learning", "--areas=lib.nvim" })
    eq(code, 0, err)
  end
  lacks(project_text("rust-stack"), "Ownership Kurs")

  -- a path comes: the block of its project lists it
  local code, _, err = run({ "path-new", A, "Ownership Kurs", "--project=" .. A .. "/rust-stack" })
  eq(code, 0, err)
  has(project_text("rust-stack"), "Ownership Kurs", "path-new refreshes the block")
  lacks(project_text("go-stack"), "Ownership Kurs")

  -- it moves to another project: the old block loses it, the new one gets it
  code, _, err = run({ "set", A .. "/ownership-kurs", "project=" .. A .. "/go-stack" })
  eq(code, 0, err)
  lacks(project_text("rust-stack"), "Ownership Kurs", "the old project forgets the path")
  has(project_text("go-stack"), "Ownership Kurs", "the new project lists it")

  -- the write door does the same for `path_set` and `path_close`
  local res = ops_mod.run({
    ops = {
      { op = "path_set", id = A .. "/ownership-kurs", patch = { project = A .. "/rust-stack" } },
    },
  }, { root = root, today = TODAY })
  eq(res.results[1].ok, true, vim.inspect(res))
  has(project_text("rust-stack"), "Ownership Kurs")
  lacks(project_text("go-stack"), "Ownership Kurs")
  res = ops_mod.run({
    ops = { { op = "path_close", id = A .. "/ownership-kurs" } },
  }, { root = root, today = TODAY })
  eq(res.results[1].ok, true, vim.inspect(res))
  local after = project_text("rust-stack")
  lacks(after, "\n| Ownership Kurs", "a finished path leaves the open table")

  -- a path of no project writes no project file
  local before = project_text("go-stack")
  code, _, err = run({ "path-new", A, "Solo Pfad" })
  eq(code, 0, err)
  eq(project_text("go-stack"), before)
end
