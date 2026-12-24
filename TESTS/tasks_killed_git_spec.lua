-- TESTS/tasks_killed_git_spec.lua -- a git or a hook ended by a signal (the OOM killer) has failed, although
-- `vim.system` reports it as `code = 0, signal = 9` with the output up to that point: the merge driver does not pass
-- "ours" off as the merge, `tasks push` does not drop the autostash, a killed hook does not let a commit through, half
-- a list of tags or of changed paths is none. The stand-in is a real `git` on PATH that kills itself.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  if vim.fn.has("win32") == 1 then
    print("n/a  no signals on Windows: a process that is ended has an exit code")
    return
  end
  local eq, ok = H.eq, H.ok
  local R =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/vault_remote_fixture.lua")(H)
  local F, git, run = R.F, R.git, R.run

  ---Run `fn` while every git whose arguments hold `words` prints `lines` lines of its answer and dies.
  ---@param words string
  ---@param lines integer
  ---@param fn fun()
  local function with_dying_git(words, lines, fn)
    local bin = H.tmpdir() .. "/bin"
    H.write(
      bin .. "/git",
      ([[#!/bin/sh
case " $* " in
  *" %s "*)
    '%s' "$@" 2>/dev/null | head -n %d
    kill -9 $$
    ;;
esac
exec '%s' "$@"
]]):format(words, vim.fn.exepath("git"), lines, vim.fn.exepath("git"))
    )
    vim.uv.fs_chmod(bin .. "/git", 493)
    local path = vim.env.PATH
    vim.env.PATH = bin .. ":" .. path
    local ran, err = pcall(fn)
    vim.env.PATH = path
    if not ran then
      error(err, 0)
    end
  end

  -- the merge driver: "merged" would tell git that theirs is in the file
  do
    local dir = H.tmpdir()
    local base, ours, theirs = dir .. "/base", dir .. "/ours", dir .. "/theirs"
    H.write(base, "a\nb\nc\nd\ne\n")
    H.write(ours, "a\nB\nc\nd\ne\n")
    H.write(theirs, "a\nb\nc\nd\nE\n")
    local driver = require("tasks_nvim.vault_merge").driver
    with_dying_git("merge-file", 0, function()
      eq(driver(base, ours, theirs), "kept-ours", "a killed merge-file is no merge")
    end)
    eq(driver(base, ours, theirs), "merged", "control: the same files merge")
  end

  -- `tasks push --sync`: the autostash that could not be applied cleanly stays when git cannot say what is in it
  do
    local root, other = R.setup_remote()
    local file = "cascade.nvim/ROADMAP/tasks/other.md"
    local body = "one\ntwo\nthree\nfour\nfive\nsix\nseven\n"
    H.write(root .. "/" .. file, F.text(F.meta("Other", "open"), body))
    git(root, { "add", "." })
    git(root, { "commit", "-q", "-m", "body" })
    git(root, { "push", "-q", "origin", "main" })
    git(other, { "pull", "-q" })
    -- the other session changes the end of the task and the index; the tree has the start of the task and an index
    -- of its own uncommitted
    H.write(other .. "/" .. file, F.text(F.meta("Other", "open"), (body:gsub("seven", "SEVEN"))))
    git(other, { "add", "." })
    R.add_task(other, "lib.nvim", "theirs")
    git(other, { "push", "-q", "origin", "main" })
    R.add_task(root, "cascade.nvim", "mine")
    H.write(root .. "/" .. file, F.text(F.meta("Other", "open"), (body:gsub("one", "ONE"))))
    F.task(H, root, "lib.nvim", "zebra", F.meta("Zebra", "open"))
    ok(require("tasks_nvim.index").write_area("lib.nvim", { root = root }), "the tree's own index")
    local code, said
    with_dying_git("stash show", 0, function()
      code, said = run(root, { "push", "--sync" })
    end)
    ok(git(root, { "stash", "list" }) ~= "", ("the autostash is kept (%s): %s"):format(code, said))
    ok(said:find("autostash", 1, true), "and named: " .. said)
  end

  -- a killed hook has not agreed (the hook file runs itself with a git before 2.36, `git hook run` otherwise)
  do
    local root = R.setup_remote()
    local vault_commit = require("tasks_nvim.vault_commit")
    local real = vault_commit.system
    vault_commit.system = function(cmd, opts)
      if cmd[4] == "hook" then
        return real({ "sh", "-c", "kill -9 $$" }, opts)
      end
      return real(cmd, opts)
    end
    F.task(H, root, "lib.nvim", "one", F.meta("One", "open"))
    local before = git(root, { "rev-parse", "HEAD" })
    local ran, code =
      pcall(run, root, { "commit", "lib.nvim/ROADMAP/tasks/one.md", "--message=add one" })
    vault_commit.system = real
    ok(ran, tostring(code))
    eq(code, 1, "a killed hook refuses the commit")
    eq(git(root, { "rev-parse", "HEAD" }), before, "no commit")
  end

  -- half an answer is none
  do
    local root = R.setup_remote()
    git(root, { "tag", "v1" })
    git(root, { "tag", "v2" })
    R.add_task(root, "lib.nvim", "one")
    local ci, release = require("tasks_nvim.ci"), require("tasks_nvim.release")
    local function dir_of()
      return root
    end
    eq(#ci.changed_paths(root, "HEAD~1"), 2, "control: the changed paths")
    eq(#release.tag_reader(dir_of)("r"), 2, "control: the tags")
    with_dying_git("diff", 1, function()
      eq(ci.changed_paths(root, "HEAD~1"), nil, "a killed git diff is no list of paths")
    end)
    with_dying_git("for-each-ref", 1, function()
      eq(release.tag_reader(dir_of)("r"), nil, "a killed for-each-ref is no list of tags")
    end)
  end
end
