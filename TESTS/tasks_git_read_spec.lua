-- TESTS/tasks_git_read_spec.lua -- a git call that only reads starts no program the repository's own configuration
-- names (`tasks_nvim.git_cmd`, the switches of `lib.nvim.git.safe`). Throwaway repositories; each program only leaves a
-- file named after itself in a temporary folder.

return function(H)
  local eq, ok = H.eq, H.ok
  if not pcall(require, "lib.nvim.git.safe") then
    print("n/a  this lib.nvim has no lib.nvim.git.safe: the commands stay as they were")
    return
  end
  if vim.fn.has("win32") == 1 then
    print("n/a  the programs of the fixture are shell scripts")
    return
  end
  local R =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/vault_remote_fixture.lua")(H)
  local git = R.git
  local root = R.setup_remote()
  local box = H.tmpdir()
  local marks = box .. "/marks"
  vim.fn.mkdir(marks, "p")
  ---@param name string
  ---@return string path
  local function program(name)
    local path = box .. "/" .. name
    vim.fn.writefile({ "#!/bin/sh", ('echo x > "%s/%s"'):format(marks, name), "exit 1" }, path)
    vim.uv.fs_chmod(path, 493) -- 0755
    return path
  end
  ---The programs that ran since the last call.
  ---@return string
  local function ran()
    local names = {}
    for name in vim.fs.dir(marks) do
      names[#names + 1] = name
    end
    for _, name in ipairs(names) do
      vim.uv.fs_unlink(marks .. "/" .. name)
    end
    table.sort(names)
    return table.concat(names, " ")
  end

  local task = "lib.nvim/ROADMAP/tasks/keep.md"
  ---@param line string
  local function change(line)
    H.write(root .. "/" .. task, H.read(root .. "/" .. task) .. "\n" .. line .. "\n")
  end
  change("one more")
  git(root, { "add", "--", task })
  -- HEAD is a signed commit, so that `log.showSignature` has something to check
  local signed = vim
    .system({ "git", "-C", root, "hash-object", "-t", "commit", "-w", "--stdin" }, {
      text = true,
      stdin = table.concat({
        "tree " .. git(root, { "write-tree" }),
        "parent " .. git(root, { "rev-parse", "HEAD" }),
        ("author t <t@example.org> %d +0000"):format(os.time()),
        ("committer t <t@example.org> %d +0000"):format(os.time()),
        "gpgsig -----BEGIN PGP SIGNATURE-----",
        " ",
        " none",
        " -----END PGP SIGNATURE-----",
        "",
        "signed",
        "",
      }, "\n"),
    })
    :wait()
  eq(signed.code, 0, "a signed commit: " .. tostring(signed.stderr))
  git(root, { "update-ref", "HEAD", vim.trim(signed.stdout) })

  change("not committed")
  for key, value in pairs({
    ["core.fsmonitor"] = program("fsmonitor"),
    ["diff.external"] = program("external-diff"),
    ["gpg.program"] = program("gpg"),
    ["log.showSignature"] = "true",
  }) do
    eq(select(2, git(root, { "config", key, value })), 0, "config " .. key)
  end
  vim.uv.fs_symlink(program("post-index-change"), root .. "/.git/hooks/post-index-change")
  git(root, { "log", "-1" })
  git(root, { "status" })
  eq(ran(), "fsmonitor gpg post-index-change", "control: plain git runs them")

  local staleness = require("tasks_nvim.staleness")
  staleness.reset_cache()
  local places = {
    ["staleness"] = function()
      return staleness.git_dates(root, { task })
    end,
    ["busy: worktree"] = function()
      return require("tasks_nvim.busy").collect({ repo = root, root = root })
    end,
    ["busy: commits"] = function()
      return require("tasks_nvim.busy").commits(root, "HEAD", 0)
    end,
    ["activity"] = function()
      return require("tasks_nvim.activity_sessions").read(
        root,
        os.date("%Y-%m-%d") --[[@as string]]
      )
    end,
    ["code reference"] = function()
      local buf = vim.fn.bufadd(root .. "/" .. task)
      vim.fn.bufload(buf)
      local doc, why = require("tasks_nvim.code_ref").capture(buf, 1, 1)
      vim.api.nvim_buf_delete(buf, { force = true })
      return doc and doc.dirty, why
    end,
    ["staged areas"] = function()
      return require("tasks_nvim.index").staged_areas({ root = root })
    end,
    ["backfill"] = function()
      return require("tasks_nvim.history_backfill").days(root)
    end,
    ["vault snapshot"] = function()
      return require("tasks_nvim.vault_commit").snapshot({ root = root })
    end,
  }
  for name, place in vim.spairs(places) do
    vim.uv.fs_utime(root .. "/" .. task, 1600000000, 1600000000)
    local answer, why = place()
    ok(answer, name .. ": answers: " .. tostring(why))
    eq(ran(), "", name .. ": no program of the repository ran")
  end

  -- what changes something keeps them
  local git_cmd = require("tasks_nvim.git_cmd")
  for _, args in ipairs({ { "commit", "-m", "x" }, { "add", "." }, { "push" }, { "rebase", "x" } }) do
    local plain = vim.list_extend({ "git", "-C", root }, args)
    eq(git_cmd.cmd(vim.list_extend({ "-C", root }, args)), plain, args[1] .. ": as it was")
  end
end
