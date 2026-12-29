---@module 'tasks_nvim.start_argv'
---@brief The argv of a process start, with the program resolved.
---@description
--- Windows looks for a bare program name in the working folder of the start before $PATH, and so does `vim.system`:
--- a git.exe lying in a cloned project would be started in place of the installed one. A start takes its argv from
--- here (`lib.nvim.cross.executable.argv`). With an older lib.nvim the argv is unchanged.

---@param argv string[]
---@param env? table<string, string>  the environment the call gets
---@return string[]
return function(argv, env)
  local ok, executable = pcall(require, "lib.nvim.cross.executable")
  if ok and type(executable.argv) == "function" then
    return executable.argv(argv, env and { env = env } or nil)
  end
  return argv
end
