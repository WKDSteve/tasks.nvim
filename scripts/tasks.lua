---@brief `scripts/tasks.lua` -- headless entry of the task engine (list, index, new, set, done, check, ...).
---@description
--- A thin wrapper: it puts this plugin and lib.nvim on the runtimepath
--- (`-u NONE` loads neither), then hands `arg` to `tasks_nvim.cli`.
--- Every rule lives in `lua/tasks_nvim/`; there is no second implementation.
---
---     nvim --headless -u NONE -l scripts/tasks.lua list --status=doing
---     nvim --headless -u NONE -l scripts/tasks.lua new lib.nvim "Notify: unify channels" --kind=feature --prio=2
---     nvim --headless -u NONE -l scripts/tasks.lua set lib.nvim/notify-unify-channels status=doing
---     nvim --headless -u NONE -l scripts/tasks.lua done lib.nvim/notify-unify-channels --done-in=lib.nvim@abc1234
---     nvim --headless -u NONE -l scripts/tasks.lua check
---
--- The vault is `--vault=<dir>`, else `$TASKS_VAULT` (there is no built-in default; folders that are
--- areas without `ROADMAP/`/`Backlog/` come from `$TASKS_EXTRA_AREAS`, comma separated). lib.nvim is found
--- through `$LIB_NVIM_DIR`, `$LIB_NVIM_PATH`, `$REPOS_DIR/lib.nvim`, `.deps/lib.nvim`, a sibling checkout,
--- then lazy.nvim's data folder.
---
--- Like every `nvim -l` script it reads its arguments from the global `arg`
--- (`...` is empty on current Neovim), and an empty command is a usage error.

-- The working directory can be a repository nobody trusts, so no module comes from there: the relative entries leave
-- the search paths before the first `require` (testing.module_path; the same lines in every script).
local search = { path = package.path, cpath = package.cpath }
do
  local windows = package.config:sub(1, 1) == "\\"
  local function absolute(entry)
    if windows then
      return entry:find("^%a:[/\\]") ~= nil or entry:find("^[/\\][/\\][^/\\]") ~= nil
    end
    return entry:sub(1, 1) == "/"
  end
  local function filter(text, separator)
    local kept, all = {}, true
    for entry in text:gmatch("[^" .. separator .. "]+") do
      if absolute(entry) then
        kept[#kept + 1] = entry
      else
        all = false
      end
    end
    return table.concat(kept, separator), all
  end
  package.path, package.cpath = filter(search.path, ";"), filter(search.cpath, ";")
  for _, option in ipairs({ "runtimepath", "packpath" }) do
    -- a comma in a directory name is written `\,`
    local text, all = filter(vim.o[option]:gsub("\\,", "\1"), ",")
    if not all then
      vim.o[option] = text:gsub("\1", "\\,")
    end
  end
end

-- Absolute: `nvim -l tasks.lua` from inside scripts/ gives a bare relative name, and a relative
-- plugin root would leave `tasks_nvim.*` to be found in whatever runtimepath Neovim has (another checkout).
local script = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p")
local plugin_root = vim.fs.dirname(vim.fs.dirname(vim.fs.normalize(script)))

vim.opt.rtp:prepend(plugin_root)

local lib = require("tasks_nvim.boot").find_lib(plugin_root)
if not lib then
  io.stderr:write(
    "error: lib.nvim not found (set LIB_NVIM_DIR, or REPOS_DIR with a lib.nvim checkout)\n"
  )
  os.exit(2)
end

vim.opt.rtp:append(lib)

local argv = {}
for i = 1, #(arg or {}) do
  argv[#argv + 1] = arg[i]
end

local code = require("tasks_nvim.cli").run(argv)
io.stdout:flush()
io.stderr:flush()
os.exit(tonumber(code) or 1)
