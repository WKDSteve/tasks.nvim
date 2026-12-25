-- TESTS/isolation_probe.lua -- the child editor of TESTS/tasks_isolation_spec.lua. Its variables all point into a decoy
-- folder, as the variables of a machine point at its real data.
--
--   nvim -n -i NONE --headless -u NONE -l TESTS/isolation_probe.lua <harness|minit> <decoy> <result file>
--
-- It loads what starts a spec, then works as specs do, and writes down: the variables that still name the decoy, every
-- path below the decoy the editor looked at, and the exit codes of the commands.

local entry, decoy, result = arg[1], arg[2], arg[3]
local tests =
  vim.fs.dirname(vim.fs.normalize(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p")))
local needle = vim.fs.normalize(decoy):lower()

---@param value any
---@return boolean
local function in_decoy(value)
  return type(value) == "string" and value:gsub("\\", "/"):lower():find(needle, 1, true) ~= nil
end

local touched = {}

---Note every call of `lib[name]` whose first argument is a path below the decoy.
---@param lib table
---@param names string[]
local function watch(lib, names)
  for _, name in ipairs(names) do
    local real = lib[name]
    lib[name] = function(path, ...)
      if in_decoy(path) then
        touched[#touched + 1] = name .. " " .. path
      end
      return real(path, ...)
    end
  end
end

-- before anything of the plugin is loaded: a module may keep one of these in a local
watch(vim.uv, {
  "fs_open",
  "fs_stat",
  "fs_lstat",
  "fs_scandir",
  "fs_opendir",
  "fs_mkdir",
  "fs_unlink",
  "fs_rename",
})
watch(vim.fn, { "readfile", "writefile", "mkdir", "isdirectory", "filereadable", "readdir" })
watch(io, { "open", "lines" })

vim.opt.rtp:prepend(vim.fs.dirname(tests))
vim.opt.rtp:append(vim.env.LIB_NVIM_DIR)

---@return string[]
local function leaked()
  local names = {}
  for name, value in pairs(vim.fn.environ()) do
    if in_decoy(value) then
      names[#names + 1] = name
    end
  end
  table.sort(names)
  return names
end

local out = {}
local H
if entry == "minit" then
  dofile(tests .. "/minimal_init.lua")
  out.leaked = leaked()
  H = dofile(tests .. "/harness.lua")
else
  H = dofile(tests .. "/harness.lua")
  out.leaked = leaked()
end

local F = dofile(tests .. "/fixture.lua")
local vault = F.vault(H)
F.task(H, vault, "lib.nvim", "one", F.meta("One", "open"))

local cli = require("tasks_nvim.cli")
local quiet = { out = function() end, err = function() end }

-- a command that names no vault finds none
out.list = cli.run({ "list" }, quiet)
out.new = cli.run({ "new", "lib.nvim", "Probe" }, quiet)

-- specs about the lookup of the vault unset it; the documents of the machine must not apply then either
vim.env.TASKS_VAULT = nil
out.done = cli.run({ "done", "lib.nvim/one", "--vault=" .. vault }, quiet)

-- where the engine keeps its own files, and which rules it would read
require("tasks_nvim.frecency").record({ "lib.nvim/one" })
local lists = require("tasks_nvim.lists").path()
local frecency = require("tasks_nvim.frecency").path()
out.state_in_decoy = in_decoy(lists) or in_decoy(frecency)
out.rules = require("tasks_nvim.reports").rules_root() or ""

H.cleanup()
out.touched = touched
local file = assert(io.open(result, "wb"))
file:write(vim.json.encode(out))
file:close()
os.exit(0)
