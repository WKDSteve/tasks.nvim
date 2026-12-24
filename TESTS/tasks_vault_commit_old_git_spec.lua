-- TESTS/tasks_vault_commit_old_git_spec.lua -- `tasks commit` with a git that has no `git hook` (before 2.36, as on
-- Ubuntu 22.04): the process starter is replaced by one that answers `git hook ...` like such a git does. An installed
-- hook still runs (`core.hooksPath` and `.git/hooks`) and can refuse the commit; none installed is skipped; a hook that
-- cannot be started is a refusal with the reason, never skipped without a word.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local index = require("tasks_nvim.index")
  local cli = require("tasks_nvim.cli")
  local vault_commit = require("tasks_nvim.vault_commit")

  local root = F.vault(H)
  local is_windows = vim.fn.has("win32") == 1

  ---@param args string[]
  ---@return string stdout
  ---@return integer code
  local function git(args)
    local res = vim.system(vim.list_extend({ "git", "-C", root }, args), { text = true }):wait()
    return res.stdout or "", res.code
  end
  ---@param args string[]
  ---@return integer code
  ---@return string said
  local function run(args)
    local said = {}
    local function put(s)
      said[#said + 1] = s
    end
    local code =
      cli.run(vim.list_extend(vim.deepcopy(args), { "--vault=" .. root }), { out = put, err = put })
    return code, table.concat(said, "\n")
  end

  eq(select(2, git({ "init", "-q" })), 0, "git init")
  git({ "config", "core.autocrlf", "false" })
  git({ "config", "user.name", "t" })
  git({ "config", "user.email", "t@example.org" })
  git({ "config", "commit.gpgsign", "false" })
  local hooks = H.tmpdir() .. "/hooks"
  vim.fn.mkdir(hooks, "p")
  git({ "config", "core.hooksPath", hooks })
  F.task(H, root, "lib.nvim", "keep", F.meta("Keep", "open"))
  ok(index.write_all({ root = root }), "seed indexes")
  git({ "add", "." })
  eq(select(2, git({ "commit", "-q", "-m", "seed" })), 0, "seed commit")

  -- a git before 2.36: `git <opts> hook ...` fails, in the language of the machine (the words are no sign), and
  -- `git --version` says how old it is (a form that is none the plain `2.34.1` too)
  local real = vault_commit.system
  local asked = 0
  local version = "git version 2.34.1.windows.1"
  local cut ---@type string|nil the question whose git a signal ends, after it has printed the answer
  local message = "git: 'hook' is not a git command. See 'git --help'."
  local function answer(out, err, code)
    return {
      wait = function()
        return { code = code, stdout = out, stderr = err }
      end,
    }
  end
  vault_commit.system = function(cmd, opts)
    if cut and vim.tbl_contains(cmd, cut) then
      local out = cut == "--version" and version or hooks
      return {
        wait = function()
          return { code = 0, signal = 9, stdout = out .. "\n", stderr = "" }
        end,
      }
    end
    if cmd[1] == "git" and cmd[2] == "--version" then
      return answer(version .. "\n", "", 0)
    end
    if cmd[1] == "git" and cmd[4] == "hook" then
      asked = asked + 1
      return answer("", message, 1)
    end
    return real(cmd, opts)
  end

  local ran, err = pcall(function()
    local function install(name, body)
      local path = hooks .. "/" .. name
      H.write(path, "#!/bin/sh\n" .. body .. "\n")
      vim.uv.fs_chmod(path, 493)
    end

    -- no hook installed: the commit goes through
    F.task(H, root, "lib.nvim", "one", F.meta("One", "open"))
    local code, said = run({ "commit", "lib.nvim/ROADMAP/tasks/one.md", "--message=add one" })
    eq(code, 0, "no hook installed: " .. said)
    ok(asked > 0, "the stand-in git was asked")

    -- an installed commit-msg hook runs: it edits the message, and it can refuse
    install(
      "commit-msg",
      'if grep -q "^WIP" "$1"; then echo "commit-msg: no WIP" >&2; exit 1; fi\necho "Hooked: yes" >> "$1"'
    )
    F.task(H, root, "lib.nvim", "two", F.meta("Two", "open"))
    code, said = run({ "commit", "lib.nvim/ROADMAP/tasks/two.md", "--message=add two" })
    eq(code, 0, "the hook agrees: " .. said)
    eq(vim.trim(git({ "log", "-1", "--format=%B" })), "add two\nHooked: yes", "the hook ran")
    F.task(H, root, "lib.nvim", "three", F.meta("Three", "open"))
    local before = vim.trim(git({ "rev-parse", "HEAD" }))
    code, said = run({ "commit", "lib.nvim/ROADMAP/tasks/three.md", "--message=WIP three" })
    eq(code, 1, "the hook refuses: " .. said)
    ok(said:find("commit-msg: no WIP", 1, true), "its words are shown: " .. said)
    eq(vim.trim(git({ "rev-parse", "HEAD" })), before, "no commit")

    -- pre-commit sees the commit's own staging area (GIT_INDEX_FILE), as with `git hook run`
    install(
      "pre-commit",
      'if git diff --cached | grep -q FORBIDDEN; then echo "pre-commit: FORBIDDEN" >&2; exit 1; fi'
    )
    F.task(H, root, "lib.nvim", "four", F.meta("Four", "open"), "FORBIDDEN\n")
    code, said = run({ "commit", "lib.nvim/ROADMAP/tasks/four.md", "--message=add four" })
    eq(code, 1, "pre-commit refuses: " .. said)
    ok(said:find("pre-commit: FORBIDDEN", 1, true), "its words are shown: " .. said)
    eq(vim.trim(git({ "rev-parse", "HEAD" })), before, "no commit")

    -- a git that says it in German, with a version in another form: the hook still runs (and refuses)
    message = "git: 'hook' ist kein Git-Befehl. Siehe 'git --help'."
    version = "git version 2.39.0 (Apple Git-146)" -- new enough: the stand-in must NOT be used for the hook file
    asked = 0
    F.task(H, root, "lib.nvim", "german", F.meta("German", "open"))
    code, said = run({ "commit", "lib.nvim/ROADMAP/tasks/german.md", "--message=WIP german" })
    eq(
      code,
      1,
      "a new git that fails `hook run`: the failure is the hook's, no second run: " .. said
    )
    version = "git version 2.34.1"
    code, said = run({ "commit", "lib.nvim/ROADMAP/tasks/german.md", "--message=WIP german" })
    eq(code, 1, "an old git with a German message: the hook file runs and refuses: " .. said)
    ok(said:find("commit-msg: no WIP", 1, true), "its words are shown: " .. said)

    -- a git that is killed while it is asked for its version or for the hooks folder has not answered: nothing is
    -- decided by the words it got out, and the commit is refused
    vim.uv.fs_unlink(hooks .. "/pre-commit")
    vim.uv.fs_unlink(hooks .. "/commit-msg")
    for word, reason in pairs({
      ["--version"] = message,
      ["--git-path"] = "cannot find the hooks folder",
    }) do
      cut = word
      code, said = run({ "commit", "lib.nvim/ROADMAP/tasks/german.md", "--message=add german" })
      eq(code, 1, "git " .. word .. " was killed: " .. said)
      ok(said:find(reason, 1, true), "and the reason is told: " .. said)
    end
    cut = nil
    eq(vim.trim(git({ "rev-parse", "HEAD" })), before, "no commit")

    -- .git/hooks counts too, without core.hooksPath
    if not is_windows then
      git({ "config", "--unset", "core.hooksPath" })
      local gh = root .. "/.git/hooks/pre-commit"
      H.write(gh, '#!/bin/sh\necho "git-dir hook" >&2\nexit 1\n')
      vim.uv.fs_chmod(gh, 493)
      F.task(H, root, "lib.nvim", "five", F.meta("Five", "open"))
      code, said = run({ "commit", "lib.nvim/ROADMAP/tasks/five.md", "--message=add five" })
      eq(code, 1, ".git/hooks pre-commit refuses: " .. said)
      ok(said:find("git-dir hook", 1, true), "its words are shown: " .. said)
    end
  end)
  vault_commit.system = real
  if not ran then
    error(err, 0)
  end

  -- a new git runs a hook once: its output may say anything, also what an old git says of `hook`
  vim.uv.fs_unlink(hooks .. "/pre-commit")
  local counter = H.tmpdir() .. "/runs"
  H.write(counter, "")
  H.write(
    hooks .. "/commit-msg",
    "#!/bin/sh\necho x >> '"
      .. counter
      .. "'\necho \"git: 'hook' is not a git command\" >&2\nexit 1\n"
  )
  vim.uv.fs_chmod(hooks .. "/commit-msg", 493)
  git({ "config", "core.hooksPath", hooks })
  F.task(H, root, "lib.nvim", "once", F.meta("Once", "open"))
  local code, said = run({ "commit", "lib.nvim/ROADMAP/tasks/once.md", "--message=add once" })
  eq(code, 1, "the hook refuses: " .. said)
  eq(#vim.split(vim.trim(H.read(counter)), "\n", { plain = true }), 1, "the hook ran exactly once")
end
