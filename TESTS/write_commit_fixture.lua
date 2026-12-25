-- TESTS/write_commit_fixture.lua -- a vault in a repository of its own in which another session left files changed,
-- staged and new, for the specs of `--commit` (tasks_write_commit_spec.lua, tasks_write_commit_reopen_spec.lua).

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local W = {}
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local index = require("tasks_nvim.index")
  local cli = require("tasks_nvim.cli")

  local root = F.vault(H)
  local area = "lib.nvim"

  ---@param args string[]
  ---@return string stdout
  ---@return integer code
  local function git(args)
    local res = vim.system(vim.list_extend({ "git", "-C", root }, args), { text = true }):wait()
    return res.stdout or "", res.code
  end
  ---@param args string[]
  ---@return integer code
  ---@return string said
  local function run(args)
    local said = {}
    local function put(s)
      said[#said + 1] = s
    end
    local code = cli.run(
      vim.list_extend(vim.deepcopy(args), { "--vault=" .. root, "--today=" .. F.TODAY }),
      { out = put, err = put }
    )
    return code, table.concat(said, "\n")
  end
  ---@return string
  local function head()
    return vim.trim(git({ "rev-parse", "HEAD" }))
  end
  ---@return string[]
  local function head_files()
    local files =
      vim.split(vim.trim(git({ "show", "--name-only", "--no-renames", "--format=", "HEAD" })), "\n")
    table.sort(files)
    return files
  end
  ---@param said string
  ---@return string[]
  local function listed(said)
    local line = said:match("commit%-paths\t([^\n]*)")
    ok(line, "a commit-paths line: " .. said)
    local paths = vim.split(line, " ", { plain = true })
    table.sort(paths)
    return paths
  end
  ---@param list string[]
  ---@param needle string
  ---@return boolean
  local function any(list, needle)
    for _, p in ipairs(list) do
      if p:find(needle, 1, true) then
        return true
      end
    end
    return false
  end
  ---@param list string[]
  ---@param what string
  local function no_foreign(list, what)
    for _, p in ipairs(list) do
      ok(not p:find("foreign", 1, true), what .. ": no foreign file: " .. table.concat(list, ","))
      ok(not p:find("keep.md", 1, true), what .. ": not their edit: " .. table.concat(list, ","))
    end
  end
  ---@param kind "plans"|"projects"
  ---@param slug string
  ---@param extra? string
  local function container(kind, slug, extra)
    H.write(
      ("%s/%s/ROADMAP/%s/%s.md"):format(root, area, kind, slug),
      "---\ntitle: "
        .. slug
        .. "\nstatus: doing\nareas: [lib.nvim]\nphase_order: []\n"
        .. (extra or "")
        .. "created: 2026-01-01\nupdated: 2026-01-01\n---\n\nx\n"
    )
  end

  eq(select(2, git({ "init", "-q" })), 0, "git init")
  -- written into the file: one git process less for each of the four settings
  local config = root .. "/.git/config"
  H.write(
    config,
    H.read(config)
      .. "[core]\n\tautocrlf = false\n[user]\n\tname = t\n\temail = t@example.org\n[commit]\n\tgpgsign = false\n"
  )

  F.task(H, root, area, "keep", F.meta("Keep", "open"))
  F.task(H, root, area, "back-one", F.meta("Back one", "open"))
  F.task(H, root, area, "back-two", F.meta("Back two", "open"))
  F.task(H, root, "cascade.nvim", "other", F.meta("Other", "open"))
  container("plans", "lone")
  container("projects", "bare")
  ok(index.write_all({ root = root }), "seed indexes")
  git({ "add", "." })
  eq(select(2, git({ "commit", "-q", "-m", "seed" })), 0, "seed commit")

  -- Another session: a staged new task, a changed task (tree only) and an untracked one.
  F.task(H, root, "cascade.nvim", "foreign-staged", F.meta("Foreign staged", "open"))
  git({ "add", "--", "cascade.nvim/ROADMAP/tasks/foreign-staged.md" })
  F.task(H, root, area, "foreign-new", F.meta("Foreign new", "open"))
  local keep_file = root .. "/lib.nvim/ROADMAP/tasks/keep.md"
  H.write(keep_file, H.read(keep_file) .. "\nTheir edit.\n")

  W.root, W.area = root, area
  W.git, W.run, W.head, W.head_files = git, run, head, head_files
  W.listed, W.any, W.no_foreign = listed, any, no_foreign

  ---The foreign work is untouched: staged stays staged, tree changes stay in the tree.
  ---@return string status
  function W.foreign_untouched()
    eq(
      vim.trim(git({ "diff", "--cached", "--name-only" })),
      "cascade.nvim/ROADMAP/tasks/foreign-staged.md",
      "their staged file stays staged"
    )
    local status = git({ "status", "--porcelain", "-uall" })
    ok(status:find("lib.nvim/ROADMAP/tasks/keep.md", 1, true), "their edit is still uncommitted")
    ok(status:find("lib.nvim/ROADMAP/tasks/foreign-new.md", 1, true), "their new file too")
    return status
  end

  return W
end
