-- TESTS/isolate.lua -- a spec never reads or writes the data of the machine it runs on.
--
-- The variables of a machine name its real vault, the documents a finish rewrites (`$TASKS_MARKER_DOCS`), its repos
-- and the state of its apps. testing.nvim gives a spec's child editor an allowlist only, but `REPOS_DIR` is on it
-- (.testing.lua), and a run without testing.nvim inherits everything. `dofile` this from whatever starts a spec or a
-- script under TESTS/ (TESTS/harness.lua, TESTS/minimal_init.lua, ...) before it runs any code of the plugin:
--   * what names data, or changes what the engine does with it, is unset (there is no built-in vault: unset, the
--     engine refuses);
--   * what has a real default behind it (unset, the code would look for the real one) points into a throwaway folder.
-- A spec that needs one of these sets it itself, to a folder of its own. Loading it again applies it again.
--
-- Returns the throwaway folder.

local UNSET = {
  "TASKS_VAULT",
  "TASKS_MARKER_DOCS",
  "TASKS_EXTRA_AREAS",
  "TASKS_LINKS",
  "TASKS_CI_OWN_SINCE",
  "TASKS_TRUST_VAULT_LINT",
  "TASKS_FRECENCY_FILE",
  "TASKS_LISTS_FILE",
  "TASKS_MACHINES_FILE",
  "TASKS_PARSE_CACHE",
  "TASKS_PARSE_CACHE_DIR",
  "TASKS_PUSH_SYNC",
  -- what testing.nvim carries on for a child that runs on the user's config
  "TESTING_OUTER_TASKS_VAULT",
  "TESTING_OUTER_RULES_VAULT",
  "TESTING_OUTER_REPOS_DIR",
  "TESTING_OUTER_NVIM_CONFIG_DIR",
}

-- variable -> folder inside the throwaway folder
local REDIRECTED = {
  REPOS_DIR = "repos",
  RULES_VAULT = "rules-vault",
  NVIM_CONFIG_DIR = "nvim-config",
  TASKS_DESKTOP_CONFIG_DIR = "tasks-desktop",
  AI_DESKTOP_CONFIG_DIR = "ai-desktop",
  APPKIT_FAMILY_DIR = "appkit-family",
}

-- `stdpath()` follows these: the saved lists, the frecency file, the parse store and the salts. A child editor of
-- testing.nvim has folders of its own already (`own_folders`), and they stay: its file guard knows its sandbox by them.
local STATE = {
  XDG_STATE_HOME = "state",
  XDG_CACHE_HOME = "cache",
}

local this = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p")
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.normalize(this)))

-- one folder per process (below Neovim's temp folder, which goes when it ends)
local sandbox = package.loaded["tasks_nvim_test_sandbox"]
if type(sandbox) ~= "string" then
  sandbox = vim.fs.normalize(vim.fn.tempname()) .. "-sandbox"
  package.loaded["tasks_nvim_test_sandbox"] = sandbox
end

---@param name string
---@param folder string
local function redirect(name, folder)
  local dir = sandbox .. "/" .. folder
  vim.fn.mkdir(dir, "p")
  vim.env[name] = dir
end

--- Whether this editor lives in a sandbox: state and cache lie beside its temp folder (`<base>/tmp`, `<base>/state`,
--- `<base>/cache`), as testing.nvim lays them out. Seen by the folders, not by a variable a spec could inherit.
---@return boolean
local function own_folders()
  local base = vim.fs.normalize(vim.uv.os_tmpdir() or ""):match("^(.+)/tmp$")
  if not base then
    return false
  end
  for name, folder in pairs(STATE) do
    if vim.fs.normalize(vim.env[name] or "") ~= base .. "/" .. folder then
      return false
    end
  end
  return true
end

local repos = vim.env.REPOS_DIR

for _, name in ipairs(UNSET) do
  vim.env[name] = nil
end
for name, folder in pairs(REDIRECTED) do
  redirect(name, folder)
end
if not own_folders() then
  for name, folder in pairs(STATE) do
    redirect(name, folder)
  end
end

-- The headless entry points a spec starts find lib.nvim through `$REPOS_DIR` too: where that was the only way to it,
-- name the checkout itself. (`dofile`, not `require`: the runtimepath stays as the runner set it.)
if repos and repos ~= "" and not dofile(root .. "/lua/tasks_nvim/boot.lua").find_lib(root) then
  local lib = repos .. "/lib.nvim"
  if vim.fn.isdirectory(lib .. "/lua/lib/nvim") == 1 then
    vim.env.LIB_NVIM_DIR = lib
  end
end

return sandbox
