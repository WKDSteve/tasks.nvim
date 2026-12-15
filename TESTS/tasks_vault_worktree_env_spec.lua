-- TESTS/tasks_vault_worktree_env_spec.lua -- `$TASKS_VAULT` names the shared main checkout; the CLI called without `--vault` from a linked worktree of the same clone reads and writes that worktree, never the main checkout behind it.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local cli = require("tasks_nvim.cli")
  local vault = require("tasks_nvim.vault")

  local function git(dir, args)
    local res = vim.system(vim.list_extend({ "git", "-C", dir }, args), { text = true }):wait()
    return vim.trim(res.stdout or ""), res.code
  end
  ---@param args string[]
  ---@return integer code
  ---@return string said
  local function run(args)
    local said = {}
    local function put(s)
      said[#said + 1] = s
    end
    local code = cli.run(vim.deepcopy(args), { out = put, err = put })
    return code, table.concat(said, "\n")
  end

  local root = F.vault(H)
  F.task(H, root, "lib.nvim", "keep", F.meta("Keep", "open"))
  eq(select(2, git(root, { "init", "-q", "-b", "main" })), 0, "git init")
  git(root, { "config", "user.email", "t@example.org" })
  git(root, { "config", "user.name", "t" })
  git(root, { "config", "commit.gpgsign", "false" })
  git(root, { "config", "core.autocrlf", "false" })
  git(root, { "add", "." })
  git(root, { "commit", "-q", "-m", "seed" })
  local wt = H.tmpdir() .. "/elsewhere/wt"
  eq(select(2, git(root, { "worktree", "add", "-q", "--detach", wt, "HEAD" })), 0, "worktree")
  vim.fn.mkdir(wt .. "/lib.nvim/ROADMAP/deep", "p")

  local main_file = root .. "/lib.nvim/ROADMAP/tasks/keep.md"
  local wt_file = wt .. "/lib.nvim/ROADMAP/tasks/keep.md"
  local main_before = H.read(main_file)
  local saved_env, saved_cwd = vim.env.TASKS_VAULT, vim.uv.cwd()
  vim.env.TASKS_VAULT = root
  local okrun, err = pcall(function()
    -- from a subfolder of the worktree: the worktree's vault
    vim.uv.chdir(wt .. "/lib.nvim/ROADMAP/deep")
    eq(
      vim.fs.normalize(assert(vault.root())):lower(),
      vim.fs.normalize(wt):lower(),
      "root() is the worktree"
    )
    local code, said = run({ "set", "lib.nvim/keep", "prio=1" })
    eq(code, 0, "set: " .. said)
    ok(H.read(wt_file):find("prio: 1", 1, true), "the worktree's task changed")
    eq(H.read(main_file), main_before, "the main checkout is as it was")
    -- reading sees the same state
    code, said = run({ "show", "lib.nvim/keep" })
    eq(code, 0, said)
    ok(said:find("prio", 1, true) and said:find("1", 1, true), "show reads the worktree: " .. said)

    -- from the main checkout: the main checkout
    vim.uv.chdir(root)
    eq(
      vim.fs.normalize(assert(vault.root())):lower(),
      vim.fs.normalize(root):lower(),
      "in the main checkout, $TASKS_VAULT"
    )
    -- from a folder of no repository: $TASKS_VAULT
    vim.uv.chdir(H.tmpdir())
    eq(
      vim.fs.normalize(assert(vault.root())):lower(),
      vim.fs.normalize(root):lower(),
      "outside, $TASKS_VAULT"
    )
    -- --vault wins over everything
    vim.uv.chdir(wt)
    eq(
      vim.fs.normalize(assert(vault.root({ root = root }))):lower(),
      vim.fs.normalize(root):lower(),
      "an explicit root"
    )
  end)
  vim.uv.chdir(saved_cwd)
  vim.env.TASKS_VAULT = saved_env
  git(root, { "worktree", "remove", "--force", wt })
  ok(okrun, tostring(err))
end
