-- TESTS/tasks_start_argv_spec.lua -- every program tasks.nvim starts goes through lib.nvim's resolved argv: a bare
-- `git` or `curl` would be taken from the working folder first on Windows.

return function(H)
  local eq = H.eq
  local git_cmd = require("tasks_nvim.git_cmd")

  local name = "lib.nvim.cross.executable"
  local saved = package.loaded[name]
  package.loaded[name] = {
    argv = function(argv)
      local out = vim.list_slice(argv)
      out[1] = "/resolved/" .. out[1]
      return out
    end,
  }
  local resolved = git_cmd.cmd({ "status" })
  package.loaded[name] = {}
  local plain = git_cmd.cmd({ "status" })
  package.loaded[name] = saved
  eq(resolved[1], "/resolved/git")
  eq(resolved[#resolved], "status")
  eq(plain[1], "git", "an older lib.nvim leaves the argv as it is")

  -- No start in the code with a literal program name.
  local root = vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/.."
  local bad = {}
  for _, file in ipairs(vim.fn.globpath(root .. "/lua", "**/*.lua", true, true)) do
    for n, line in ipairs(vim.fn.readfile(file)) do
      if line:find('vim%.system%(%s*{%s*"%a') or line:find("pcall%(vim%.system,%s*curl_args") then
        bad[#bad + 1] = file .. ":" .. n
      end
    end
  end
  eq(bad, {})
end
