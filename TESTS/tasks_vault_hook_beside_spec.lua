-- TESTS/tasks_vault_hook_beside_spec.lua -- `tasks hook install` in a repository where another tool's pre-commit hook
-- lies: the other hook stays as it is, pre-rebase, post-merge and pull.rebase come all the same, and the check of the
-- staged index runs beside it from `hooks/pre-commit.d` (through the core.hooksPath folder, or a call in that hook).
-- Whichever of the two is installed first: either one refuses the commit.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local index = require("tasks_nvim.index")
  local cli = require("tasks_nvim.cli")
  local vault_hook = require("tasks_nvim.vault_hook")

  ---@param path string
  ---@param lines string[]
  ---@return string text
  local function hook(path, lines)
    local text = table.concat(lines, "\n") .. "\n"
    H.write(path, text)
    vim.uv.fs_chmod(path, 493)
    return text
  end

  -- What another tool's hook looks like: one line that hands over by `exec`, so nothing after it runs.
  local other_script = H.tmpdir() .. "/other.sh"
  hook(other_script, {
    "#!/bin/sh",
    'if git diff --cached | grep -q FORBIDDEN; then echo "other: FORBIDDEN is staged" >&2; exit 1; fi',
  })
  local OTHER = { "#!/bin/sh", "# another tool", ("exec sh '%s' \"$@\""):format(other_script) }

  -- A core.hooksPath folder that hands over to the repository, once with and once without `pre-commit.d`.
  local OWN = 'hook="$(git rev-parse --git-common-dir)/hooks/pre-commit"'
  local with_extras, without_extras = H.tmpdir() .. "/with", H.tmpdir() .. "/without"
  hook(with_extras .. "/pre-commit", {
    "#!/bin/sh",
    OWN,
    'if [ -x "$hook" ]; then "$hook" "$@" || exit $?; fi',
    'for extra in "${hook%/*}"/pre-commit.d/*; do',
    '  if [ -f "$extra" ] && [ -x "$extra" ]; then "$extra" "$@" || exit $?; fi',
    "done",
    "exit 0",
  })
  hook(without_extras .. "/pre-commit", {
    "#!/bin/sh",
    "# nothing here runs pre-commit.d",
    OWN,
    '[ -x "$hook" ] && exec "$hook" "$@"',
    "exit 0",
  })

  ---A vault in a repository of its own.
  ---@param hooks_path string|nil  nil: the repository's own hooks folder (a global one must not decide)
  local function new_vault(hooks_path)
    local V = { root = F.vault(H), n = 0 }
    ---@param args string[]
    ---@return string stdout
    ---@return integer code
    ---@return string stderr
    function V.git(args)
      local res = vim.system(vim.list_extend({ "git", "-C", V.root }, args), { text = true }):wait()
      return vim.trim(res.stdout or ""), res.code, res.stderr or ""
    end
    ---@param sub string
    ---@return integer code
    ---@return string said
    function V.hook(sub)
      local said = {}
      local function put(s)
        said[#said + 1] = s
      end
      local code = cli.run({ "hook", sub, "--vault=" .. V.root }, { out = put, err = put })
      return code, table.concat(said, "\n")
    end
    ---Commit a new task; `stale`: without its index.
    ---@param body string|nil
    ---@param stale boolean|nil
    ---@return boolean committed
    ---@return string stderr
    function V.commit(body, stale)
      V.n = V.n + 1
      local slug = "t" .. V.n
      F.task(H, V.root, "lib.nvim", slug, F.meta(slug, "open"), body)
      V.git({ "add", "--", "lib.nvim/ROADMAP/tasks/" .. slug .. ".md" })
      if not stale then
        ok(index.stage_area("lib.nvim", { root = V.root }), "stage the index")
      end
      local _, code, err = V.git({ "commit", "-q", "-m", slug })
      V.git({ "reset", "-q", "--hard" })
      return code == 0, err
    end
    ---Either check refuses, a commit both agree with goes in.
    ---@param when string
    function V.both_run(when)
      local went, err = V.commit("FORBIDDEN\n")
      ok(not went and err:find("other: FORBIDDEN", 1, true), when .. ": the other refuses: " .. err)
      went, err = V.commit(nil, true)
      ok(
        not went and err:find("tasks index lib.nvim --staged", 1, true),
        when .. ": the stale index is refused: " .. err
      )
      went, err = V.commit()
      ok(went, when .. ": a good commit goes in: " .. err)
    end

    eq(select(2, V.git({ "init", "-q" })), 0, "git init")
    for key, value in pairs({
      ["core.autocrlf"] = "false",
      ["user.name"] = "t",
      ["user.email"] = "t@example.org",
      ["commit.gpgsign"] = "false",
      ["pull.rebase"] = "false",
    }) do
      V.git({ "config", key, value })
    end
    V.hooks = V.git({ "rev-parse", "--path-format=absolute", "--git-common-dir" }) .. "/hooks"
    V.git({ "config", "core.hooksPath", hooks_path or V.hooks })
    V.own, V.extra = V.hooks .. "/pre-commit", V.hooks .. "/" .. vault_hook.EXTRA
    F.task(H, V.root, "lib.nvim", "one", F.meta("One", "open"))
    ok(index.write_area("lib.nvim", { root = V.root }), "seed index")
    V.git({ "add", "." })
    eq(select(2, V.git({ "commit", "-q", "-m", "seed", "--no-verify" })), 0, "seed commit")
    return V
  end

  -- 1. Nothing runs pre-commit.d: the other hook stays and is reported, the rest is installed.
  for name, folder in pairs({ own = false, global = without_extras }) do
    local V = new_vault(folder or nil)
    local text = hook(V.own, OTHER)
    local code, said = V.hook("install")
    eq(code, 1, name .. ": install exits 1: " .. said)
    ok(said:find("^foreign\t"), name .. ": names it foreign: " .. said)
    eq(H.read(V.own), text, name .. ": the other hook is as it was")
    ok(said:find("pre-rebase\tinstalled\t", 1, true), name .. ": pre-rebase is installed: " .. said)
    ok(said:find("post-merge\tinstalled\t", 1, true), name .. ": post-merge is installed: " .. said)
    eq(V.git({ "config", "pull.rebase" }), "true", name .. ": pull.rebase is set")
    local st = vault_hook.status({ root = V.root })
    eq(st.rebase.state, "installed", name .. ": the pre-rebase hook is there")
    eq(st.merge.state, "installed", name .. ": the post-merge hook is there")
    code, said = V.hook("status")
    eq(code, 1, name .. ": status exits 1: " .. said)

    -- the way the message names works: its line as the first command of the other hook
    ok(said:find(vault_hook.CALL, 1, true), name .. ": the message names the line: " .. said)
    hook(V.own, { OTHER[1], OTHER[2], OTHER[3], vault_hook.CALL })
    eq(
      vault_hook.status({ root = V.root }).state,
      "foreign",
      name .. ": after the exec it never runs"
    )
    text = hook(V.own, { OTHER[1], OTHER[2], vault_hook.CALL, OTHER[3] })
    code, said = V.hook("status")
    eq(code, 0, name .. ": with the line in place status is fine: " .. said)
    code, said = V.hook("install")
    ok(code == 0 and said:find("^unchanged\t"), name .. ": install changes nothing: " .. said)
    eq(H.read(V.own), text, name .. ": nor the other hook")
    V.both_run(name .. ", by the line")
  end

  -- 2. The core.hooksPath folder runs pre-commit.d: both run, nobody edits a file, whichever came first.
  do
    local V = new_vault(with_extras)
    local text = hook(V.own, OTHER)
    local code, said = V.hook("install")
    eq(code, 0, "beside the other hook: " .. said)
    ok(said:find("^installed\t[^\n]*pre%-commit%.d/tasks%-nvim"), "in pre-commit.d: " .. said)
    ok(said:find("runs beside this one", 1, true), "and the other one is named: " .. said)
    V.both_run("the other first")
    local check = H.read(V.extra)
    code, said = V.hook("install")
    ok(code == 0 and said:find("^unchanged\t"), "a second install changes nothing: " .. said)
    eq(H.read(V.extra), check, "not the check")
    eq(H.read(V.own), text, "nor the other hook")
    eq(V.hook("status"), 0, "status is fine")
  end
  do
    -- an install from before the folder knew pre-commit.d: the check moves there and leaves the slot to other tools
    local V = new_vault(without_extras)
    local code, said = V.hook("install")
    ok(code == 0 and said:find("^installed\t"), "the plain install: " .. said)
    ok(vim.uv.fs_stat(V.own) and not vim.uv.fs_stat(V.extra), "it lies in pre-commit")
    V.git({ "config", "core.hooksPath", with_extras })
    eq(vault_hook.status({ root = V.root }).state, "outdated", "its place is outdated")
    code, said = V.hook("install")
    ok(code == 0 and said:find("^updated\t"), "moved: " .. said)
    eq(vim.uv.fs_stat(V.own), nil, "pre-commit is free")
    hook(V.own, OTHER)
    V.both_run("ours first")
  end

  -- 3. A file of somebody else in the place of the check: left alone and reported.
  do
    local V = new_vault(with_extras)
    local text = hook(V.extra, { "#!/bin/sh", "exit 0" })
    local code, said = V.hook("install")
    eq(code, 1, "somebody's pre-commit.d/tasks-nvim: " .. said)
    ok(said:find("move it away", 1, true), "says what to do: " .. said)
    eq(H.read(V.extra), text, "it is as it was")
    ok(said:find("pre-rebase\tinstalled\t", 1, true), "the rest is installed: " .. said)
  end
end
