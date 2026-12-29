---@module 'tasks_nvim.git_cmd'
---@brief The command line of a git call.
---@description
--- A repository's own configuration can name programs git starts while it only reads (`core.fsmonitor`, an external
--- diff, a textconv, `gpg.program`). `lib.nvim.git.safe` knows the switches against that and which verbs only read; a
--- verb that changes something (`commit`, `add`, `push`) keeps the hooks and filters of the repository. With a lib.nvim
--- that does not have it yet the command is the plain one.

local start_argv = require("tasks_nvim.start_argv")

local M = {}

local has_safe, safe = pcall(require, "lib.nvim.git.safe")

---`{ "git", ... }` for `args`.
---@param args string[]  what comes after `git`, `-C <dir>` included; not changed
---@param env? table<string, string>  the environment the call gets
---@return string[]
function M.cmd(args, env)
  if has_safe then
    args = safe.args(safe.purpose(args), args, { env = env })
  end
  return start_argv(vim.list_extend({ "git" }, args), env)
end

return M
