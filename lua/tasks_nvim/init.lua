---@module 'tasks_nvim'
---@brief tasks.nvim: the task engine (pure Lua) and its front ends (`ui/`, `bindings/`).
---@description
--- Open tasks live in the vault as one Markdown file each
--- (`<area>/ROADMAP/tasks/<slug>.md`); this namespace reads, ranks, indexes,
--- creates, changes, finishes and checks them. The engine modules listed
--- below are UI-free (no notifications, no windows); the editor commands
--- (`ui/`, `bindings/`) and the headless CLI (`scripts/tasks.lua`) sit on top.
---
--- Submodules are loaded on first access:
---  - `vault`  root, areas, paths, id/slug validation
---  - `model`  the task record, enums, ranking, filters
---  - `scan`   collect task files
---  - `index`  render and write `ROADMAP/TASKS.md`, the global export text
---  - `mutate` template, new, set, done
---  - `check`  the rule checker
---  - `staleness`  `--stale=refs`: tasks whose referenced files changed since `updated`
---  - `frecency`  the visit score behind `--sort=frecency` (pure scoring, small state file)
---  - `ci`     the vault gate for pipelines (check + index --check + md_lint)
---  - `batch`  several `set` / `done` in one go, the index regenerated once per area
---  - `cli`    the command-line front end
---  - `resolve`  a task id in any text (`token_at`), resolved to where the task is (`resolve`, `resolve_at`); for
---    other plugins such as gopath.nvim and hover.nvim
---
--- Not its job: prompts, pickers, notifications, key bindings.

local M = {}

---Options of `setup` (every key optional).
---@class Tasks.SetupOpts
---@field vault? string          # The vault folder (one folder per area), or a name of `vaults`; without it `$TASKS_VAULT` is read.
---@field vaults? table<string, string>  # Named vaults, `{ main = "<dir>", other = "<dir>" }`; `:TasksVault switch <name>` changes the active one.
---@field vault_rules? Tasks.VaultRule[]  # Pick the vault by the working directory at setup: `{ { match = "~/work", vault = "work" } }`.
---@field extra_areas? string[]  # Folders that are areas although they hold neither `ROADMAP/` nor `Backlog/`.
---@field dashboard? { watch?: boolean, debounce_ms?: integer }
---@field staleness? { git_timeout_ms?: integer, budget_ms?: integer, repo_bases?: string[] }
---@field ci? { lint_timeout_ms?: integer }
---@field tree? boolean|Tasks.Tree.Opts  # The vault in a tree view (`tasks_nvim.integrations.tree`); `false` registers nothing.
-- Defaults and validation: `tasks_nvim.config`.

---Tell the engine where the vault is. Safe to call twice; every call starts from the defaults.
---@param opts? Tasks.SetupOpts
---@return nil
function M.setup(opts)
  local config = require("tasks_nvim.config")
  require("tasks_nvim.vault").configure(config.merge(opts))
  -- The entry point is where the user is told what was ignored (the config layer only collects it).
  local messages = config.take_unannounced()
  if #messages > 0 then
    vim.schedule(function()
      local notify = require("lib.nvim.notify").create("[tasks]")
      for _, msg in ipairs(messages) do
        notify.warn(msg)
      end
    end)
  end
  -- `User TasksChanged` after an index was written: only an editor calls `setup`, so the CLI and the engine of the
  -- hub stay silent.
  require("tasks_nvim.events").enable()
  -- The one autocommand of the plugin is opt-in: in a task buffer, ticking the last step asks to finish the task.
  if config.get().steps.ask_finish then
    vim.schedule(function()
      require("tasks_nvim.ui.steps_watch").enable()
    end)
  else
    -- every call starts from the defaults: a reload that switches the option off removes what an earlier call registered (the
    -- augroup survives a `package.loaded` reset, so it is removed by name when the module is not loaded)
    vim.schedule(function()
      if package.loaded["tasks_nvim.ui.steps_watch"] then
        require("tasks_nvim.ui.steps_watch").disable()
      else
        pcall(vim.api.nvim_del_augroup_by_name, "TasksStepsWatch")
      end
    end)
  end
  -- The learning tree view by itself on paths and learning tasks is opt-in too (`learning = { auto = true }`); a
  -- reload that switches it off removes the group by name (the view module need not be loaded for that).
  local learn_auto = config.get().learning.auto
  vim.schedule(function()
    if learn_auto then
      require("tasks_nvim.ui.learn").enable_auto(true)
    else
      pcall(vim.api.nvim_del_augroup_by_name, "TasksLearnAuto")
    end
  end)
  -- A line at startup when reminders are due (deferred; on by default, `reminders = { on_start = false }` turns it off).
  if config.get().reminders.on_start then
    vim.schedule(function()
      require("tasks_nvim.ui.reminder_hint").schedule()
    end)
  end
  -- The vault in a tree view: entries at lib.nvim's registry, read by filetree.nvim's own tree when there is one.
  -- Registering loads no front end and reads no file; `tree = false` takes the entries out again.
  local tree = config.get().tree
  pcall(function()
    local integration = require("tasks_nvim.integrations.tree")
    if tree == false then
      integration.unregister()
    else
      integration.register(type(tree) == "table" and tree or nil)
    end
  end)
  -- The entries in ui.nvim's context menu (`tasks_nvim.integrations.menu`): registered once per session when ui.nvim is
  -- there; `integrations = { ui_menu = false }` is read when the menu opens, so a reload that switches it off needs no
  -- unregister.
  vim.schedule(function()
    pcall(function()
      require("tasks_nvim.integrations.menu").register()
    end)
  end)
  -- `:Tasks` is registered by `plugin/tasks_nvim.lua` (which a plugin manager sources when it loads the
  -- plugin); the engine facade does not reach into the front end.
end

---For other plugins: the form of `:Tasks new`, filled in from something they found (`tasks_nvim.ui.autocreate`).
---Nothing is written before the person submits the form. Needs an editor with a UI.
---@param ctx Tasks.AutocreateCtx
---@return boolean ok
---@return string|nil err
function M.autocreate(ctx)
  return require("tasks_nvim.ui.autocreate").run(ctx)
end

-- Loaded on first access. Each name is a literal `require`, so the module graph (docmap.nvim,
-- `testing run --changed`) has an edge to it; a computed `"tasks_nvim." .. key` would make the graph
-- assume this module loads anything under `tasks_nvim.`.
local SUBMODULES = {
  vault = function()
    return require("tasks_nvim.vault")
  end,
  model = function()
    return require("tasks_nvim.model")
  end,
  filter_opts = function()
    return require("tasks_nvim.filter_opts")
  end,
  scan = function()
    return require("tasks_nvim.scan")
  end,
  index = function()
    return require("tasks_nvim.index")
  end,
  mutate = function()
    return require("tasks_nvim.mutate")
  end,
  check = function()
    return require("tasks_nvim.check")
  end,
  staleness = function()
    return require("tasks_nvim.staleness")
  end,
  frecency = function()
    return require("tasks_nvim.frecency")
  end,
  ci = function()
    return require("tasks_nvim.ci")
  end,
  cli = function()
    return require("tasks_nvim.cli")
  end,
  batch = function()
    return require("tasks_nvim.batch")
  end,
  resolve = function()
    return require("tasks_nvim.resolve")
  end,
}

return setmetatable(M, {
  __index = function(t, key)
    if SUBMODULES[key] then
      local mod = SUBMODULES[key]()
      rawset(t, key, mod)
      return mod
    end
    return nil
  end,
})
