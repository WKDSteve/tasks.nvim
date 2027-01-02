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
  local commit = require("tasks_nvim.vault_commit")
  local started
  local system = vim.system
  vim.system = function(argv) ---@diagnostic disable-line: duplicate-set-field
    started = argv
  end
  commit.system({ "git", "--version" }, { text = true })
  vim.system = system
  package.loaded[name] = {}
  local plain = git_cmd.cmd({ "status" })
  package.loaded[name] = saved
  eq(resolved[1], "/resolved/git")
  eq(resolved[#resolved], "status")
  eq(started, { "/resolved/git", "--version" }, "the hooks of a vault commit as well")
  eq(plain[1], "git", "an older lib.nvim leaves the argv as it is")

  -- No start in the code with a literal program name.
  local root = vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/.."
  local bad = {}
  for _, file in ipairs(vim.fn.globpath(root .. "/lua", "**/*.lua", true, true)) do
    -- the whole text: stylua breaks `vim.system(...)` over several lines
    local text = table.concat(vim.fn.readfile(file), "\n")
    for _, pattern in ipairs({ 'vim%s*%.system%(%s*{%s*"%a', "pcall%(vim%.system,%s*curl_args" }) do
      for at in text:gmatch("()" .. pattern) do
        bad[#bad + 1] = file .. ":" .. select(2, text:sub(1, at):gsub("\n", "")) + 1
      end
    end
  end
  eq(bad, {})
end
