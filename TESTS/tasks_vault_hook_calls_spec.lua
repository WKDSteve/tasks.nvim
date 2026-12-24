-- TESTS/tasks_vault_hook_calls_spec.lua -- what `tasks hook status` asks git: few processes (each one is slow on
-- Windows), and the settings as `git config <key>` reads them.

---@diagnostic disable: need-check-nil

return function(H)
  local eq = H.eq
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local vault_hook = require("tasks_nvim.vault_hook")

  local top = H.tmpdir() .. "/repo"
  vim.fn.mkdir(top, "p")
  local function git(...)
    return vim.system({ "git", "-C", top, ... }, { text = true }):wait().code
  end
  eq(git("init", "-q"), 0, "git init")

  local system = vim.system
  ---@param root string
  ---@return Tasks.HookStatus st
  ---@return integer calls  the git processes it took
  local function status(root)
    local calls = 0
    vim.system = function(...) ---@diagnostic disable-line: duplicate-set-field
      calls = calls + 1
      return system(...)
    end
    local done, st, err = pcall(vault_hook.status, { root = root })
    vim.system = system
    assert(done, st)
    return assert(st, err), calls
  end

  -- the vault as a folder of its repository: the prefix goes into the hook, the hooks folder is the repository's
  local root = F.vault(H)
  local inner = top .. "/notes/vault"
  vim.fn.mkdir(vim.fs.dirname(inner), "p")
  assert(vim.uv.fs_rename(root, inner))
  local st, calls = status(inner)
  eq(calls, 2, "two processes without core.hooksPath")
  eq(st.hooks_path, nil, "no hooks folder set")
  local own = system({ "git", "-C", top, "config", "pull.rebase" }, { text = true }):wait().stdout
  own = vim.trim(own or "")
  -- not nil everywhere: Git for Windows sets it in its system config
  eq(st.pull_rebase or "", own, "pull.rebase as git reads it")
  eq(
    vim.fs.normalize(st.rebase.path),
    vim.fs.normalize(vim.uv.fs_realpath(top .. "/.git")) .. "/hooks/pre-rebase"
  )
  assert(vault_hook.install({ root = inner }))
  local text = H.read(st.path)
  H.ok(text:find("notes/vault", 1, true), "the hook knows the vault's folder: " .. text)
  eq(status(inner).state, "installed", "and status reads it back")

  -- the last of several values counts; an empty one is none
  git("config", "pull.rebase", "false")
  git("config", "--add", "pull.rebase", "merges")
  git("config", "core.hooksPath", top .. "/shared hooks")
  st, calls = status(inner)
  eq(calls, 3, "one more to find the folder git takes hooks from")
  eq(st.pull_rebase, "merges", "the last value")
  eq(st.hooks_path, top .. "/shared hooks", "a path with a blank")
  git("config", "core.hooksPath", "")
  eq(status(inner).hooks_path, nil, "an empty value is none")
end
