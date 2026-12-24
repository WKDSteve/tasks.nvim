---@module 'tasks_nvim.vault_hook'
---@brief The vault's hooks: a commit whose staged `ROADMAP/TASKS.md` is stale is refused (pre-commit), and so is a
---rebase in the shared checkout (pre-rebase), and a pull or merge there is followed by a loud warning (post-merge).
---@description
--- In a shared vault a stale generated index that reaches `origin` blocks the pre-push gate of every session
--- (`index-stale`). The pre-push gate finds it only after the commit; this hook finds it at the commit, where the
--- session that made it can still fix it. It runs `tasks index --staged --check`, which reads only the areas with a
--- staged change below `ROADMAP/` (fast enough for every commit), against the staging area the commit writes
--- (`$GIT_INDEX_FILE`, so `git commit -- <paths>` is checked as it really is).
---
--- Key responsibilities:
---  - `script`: the hook's text, with the vault's place in its repository and this checkout as fallback
---  - `install`: write it to `<git-common-dir>/hooks/pre-commit` (shared by every linked worktree); a pre-commit hook
---    that is not this one is never overwritten
---  - beside another pre-commit hook: git runs one file per hook, so where something runs the files of
---    `<git-common-dir>/hooks/pre-commit.d` too (the global hooks folder of `setup-claude-code`, or another pre-commit
---    hook that starts with a call of it), the check goes there (`EXTRA`) and `pre-commit` stays free for another tool,
---    whichever comes first. Where nothing does, another hook makes the state `foreign`; the other hooks and
---    `pull.rebase` do not depend on it and are installed all the same
---  - `status`: `installed`, `outdated`, `absent` or `foreign`
---  - the pre-rebase hook (`rebase_script`, installed and reported beside it): in the main checkout
---    (`--git-dir` = `--git-common-dir`) `git rebase` and a `git pull --rebase` that has to rebase end with exit 1 and
---    point to `tasks push` and a worktree of one's own (GIT-05: other sessions' uncommitted files live there); in a
---    linked worktree they run as before, and so does `tasks push --sync` (`TASKS_PUSH_SYNC`). `install` sets
---    `pull.rebase=true` when it is not set to a rebase, so a plain `git pull` takes that way too.
---    Its limit: a pull that can fast-forward does not rebase (git merges `--ff-only`, with `--autostash` too), so no
---    pre-rebase hook runs for it.
---  - the post-merge hook (`merge_script`): what the pre-rebase hook cannot stop, a pull that fast-forwards or merges in
---    the main checkout, it reports afterwards on stderr (staged files, stash entries, the way to do it instead);
---    it never fails (git ignores its exit code), a linked worktree hears nothing
---
--- Not its job: the check itself (`index.stage_area` with `check`), or `core.hooksPath` (a global hooks folder must
--- hand over to `.git/hooks`, as the one of `setup-claude-code` does).

local git_cmd = require("tasks_nvim.git_cmd")
local fsio = require("tasks_nvim.fsio")
local proc = require("tasks_nvim.proc")
local vault = require("tasks_nvim.vault")

local M = {}

---The second line of every hook this module writes: what tells it apart from somebody else's hook.
M.MARK = "# tasks.nvim pre-commit hook (tasks hook install)"

---The folder whose files run beside the pre-commit hook, where something runs them.
local EXTRA_DIR = "pre-commit.d"

---The check beside another pre-commit hook, below the hooks folder.
M.EXTRA = EXTRA_DIR .. "/tasks-nvim"

---What another pre-commit hook needs as its first command to run the check.
M.CALL = '"$(git rev-parse --git-common-dir)/hooks/' .. M.EXTRA .. '" || exit 1'

---The second line of the pre-rebase hook this module writes.
M.REBASE_MARK = "# tasks.nvim pre-rebase hook (tasks hook install)"

---The second line of the post-merge hook this module writes.
M.MERGE_MARK = "# tasks.nvim post-merge hook (tasks hook install)"

---Set by `tasks push` for its own rebase of the shared checkout (the sync after the push, `--sync`): the pre-rebase hook lets it
---through.
M.SYNC_ENV = "TASKS_PUSH_SYNC"

---The values of `pull.rebase` that make a pull rebase.
local REBASING = { ["true"] = true, merges = true, interactive = true, i = true, m = true }

---@param dir string
---@param args string[]
---@return string|nil stdout
---@return string|nil err
local function git(dir, args)
  local res = vim.system(git_cmd.cmd(vim.list_extend({ "-C", dir }, args)), { text = true }):wait()
  if proc.code(res) ~= 0 then
    return nil, ("git %s: %s"):format(args[1], vim.trim(res.stderr or ""))
  end
  return vim.trim(res.stdout or "")
end

---The checkout of tasks.nvim this module belongs to (forward slashes).
---@return string
local function plugin_root()
  local here = fsio.norm(debug.getinfo(1, "S").source:sub(2))
  return vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(here)))
end

---A value for a single-quoted shell word.
local sh_quote = require("lib.nvim.cross.shell_quote.single")

---The text of the hook.
---@param prefix string  the vault's folder in its repository (`""` or `sub/dir/`)
---@param fallback string  a tasks.nvim checkout to use when none is found next to the vault
---@return string
function M.script(prefix, fallback)
  local vault_dir = prefix == "" and '"$root"' or ('"$root"/' .. sh_quote(prefix:gsub("/$", "")))
  return table.concat({
    "#!/bin/sh",
    M.MARK,
    "# Refuses a commit whose staged <area>/ROADMAP/TASKS.md is not the one its staged task files render to",
    "# (`tasks index --staged --check`). Skip it once: git commit --no-verify.",
    'root="$(git rev-parse --show-toplevel)" || exit 1',
    'driver=""',
    'for dir in "${TASKS_NVIM_DIR:-}" "$root/.deps/tasks.nvim" "$root/../tasks.nvim" ' .. sh_quote(
      fallback
    ) .. "; do",
    '  if [ -n "$dir" ] && [ -f "$dir/scripts/tasks.lua" ]; then driver="$dir/scripts/tasks.lua"; break; fi',
    "done",
    'if [ -z "$driver" ]; then',
    '  echo "pre-commit: tasks.nvim not found (\\$TASKS_NVIM_DIR, ../tasks.nvim): the staged index is not checked" >&2',
    "  exit 0",
    "fi",
    "# The staging area this commit writes (`git commit -- <paths>` makes its own); git may name it relative to the",
    "# top level, where hooks run.",
    'case "${GIT_INDEX_FILE:-}" in',
    '"" | /* | [A-Za-z]:*) ;;',
    '*) GIT_INDEX_FILE="$root/$GIT_INDEX_FILE" && export GIT_INDEX_FILE ;;',
    "esac",
    'out="$(nvim -n -i NONE --headless -u NONE -l "$driver" --vault='
      .. vault_dir
      .. ' index --staged --check 2>&1)"',
    "rc=$?",
    '[ "$rc" -eq 0 ] && exit 0',
    'printf "%s\\n" "$out" >&2',
    "# 2 is a usage error: a tasks.nvim from before `index --staged --check` (an old checkout found first). That is",
    "# no verdict on the commit; refusing every commit of the vault for it would block all sessions.",
    'if [ "$rc" -eq 2 ]; then',
    '  echo "pre-commit: $driver does not know index --staged --check (update it): the staged index is not checked" >&2',
    "  exit 0",
    "fi",
    'echo "pre-commit: commit refused (exit $rc)" >&2',
    "exit 1",
    "",
  }, "\n")
end

---The text of the pre-rebase hook.
---@return string
function M.rebase_script()
  return table.concat({
    "#!/bin/sh",
    M.REBASE_MARK,
    "# Refuses `git rebase` and `git pull --rebase` in the shared checkout of the vault (GIT-05): its tree holds other",
    "# sessions' uncommitted files, a rebase with --autostash stages or stashes them. A linked worktree is free.",
    '[ -n "${' .. M.SYNC_ENV .. ':-}" ] && exit 0',
    'gd="$(git rev-parse --path-format=absolute --git-dir)" || exit 0',
    'common="$(git rev-parse --path-format=absolute --git-common-dir)" || exit 0',
    '[ "$gd" = "$common" ] || exit 0',
    'echo "pre-rebase: refused: this is the shared checkout of the vault, other sessions keep files here (GIT-05)." >&2',
    'echo "pre-rebase: push your commits with: tasks push; pull and rebase in a worktree of your own:" >&2',
    'echo "pre-rebase:   git worktree add --detach <path> origin/main" >&2',
    "exit 1",
    "",
  }, "\n")
end

---The text of the post-merge hook: after a pull or merge in the shared checkout, a warning with what to look at.
---@return string
function M.merge_script()
  return table.concat({
    "#!/bin/sh",
    M.MERGE_MARK,
    "# Warns after a pull or merge in the shared checkout of the vault (GIT-05): a pull that fast-forwards rebases",
    "# nothing, so the pre-rebase hook cannot stop it. A linked worktree is free.",
    '[ -n "${' .. M.SYNC_ENV .. ':-}" ] && exit 0',
    'gd="$(git rev-parse --path-format=absolute --git-dir)" || exit 0',
    'common="$(git rev-parse --path-format=absolute --git-common-dir)" || exit 0',
    '[ "$gd" = "$common" ] || exit 0',
    "{",
    '  echo "post-merge: WARNING: a pull or merge ran in the shared checkout of the vault (GIT-05)."',
    '  echo "post-merge: other sessions keep uncommitted files here: check that nothing of theirs got staged or stashed."',
    '  staged="$(git diff --cached --name-only)"',
    '  [ -n "$staged" ] && { echo "post-merge: staged now:"; printf "%s\\n" "$staged" | sed "s/^/post-merge:   /"; }',
    "  # --autostash: git applies the stash after this hook, so what it held is not staged yet",
    "  if git rev-parse -q --verify MERGE_AUTOSTASH >/dev/null 2>&1; then",
    '    echo "post-merge: an autostash comes back after this: run git status and git stash list then (its staged files stay staged)."',
    "  fi",
    '  stashes="$(git stash list)"',
    '  [ -n "$stashes" ] && { echo "post-merge: stash entries (an autostash that did not apply stays here):"; printf "%s\\n" "$stashes" | sed "s/^/post-merge:   /"; }',
    '  echo "post-merge: next time: push with: tasks push; pull and rebase in a worktree of your own:"',
    '  echo "post-merge:   git worktree add --detach <path> origin/main"',
    "} >&2",
    "exit 0",
    "",
  }, "\n")
end

---The state of the hook file `path` against the text it should have.
---@param path string
---@param mark string
---@param want string
---@return "installed"|"outdated"|"absent"|"foreign"
local function file_state(path, mark, want)
  if not fsio.is_file(path) then
    return "absent"
  end
  local text = fsio.read(path) or ""
  if not text:find(mark, 1, true) then
    return "foreign"
  end
  return fsio.lf(text) == want and "installed" or "outdated"
end

---Whether the hook file `path` runs the files of `pre-commit.d` (a comment does not count).
---@param path string
---@param first boolean  only as its first command: what follows an `exec` or `exit` never runs
---@return boolean
local function runs_extras(path, first)
  if not fsio.is_file(path) then
    return false
  end
  for line in vim.gsplit(fsio.lf(fsio.read(path) or ""), "\n", { plain = true }) do
    if line:find("%S") and not line:find("^%s*#") then
      if line:find(EXTRA_DIR, 1, true) then
        return true
      elseif first then
        return false
      end
    end
  end
  return false
end

---`core.hooksPath` and `pull.rebase` of the repository, in one call (nil: not set, or set to nothing).
---@param root string
---@return string|nil hooks_path
---@return string|nil pull_rebase
local function settings(root)
  local args = { "config", "-z", "--get-regexp", "^(core\\.hookspath|pull\\.rebase)$" }
  local found = {}
  -- `key LF value NUL`, the keys in lower case; of several values the last one counts, as for `git config <key>`
  for entry in (git(root, args) or ""):gmatch("[^%z]+") do
    local key, value = entry:match("^([^\n]*)\n(.*)$")
    found[key or entry] = value ~= "" and value or nil
  end
  return found["core.hookspath"], found["pull.rebase"]
end

---Where the hook of the vault `root` goes, and the vault's folder in its repository.
---@param root string
---@return { path: string, extra_path: string, extras_run: boolean, rebase_path: string, merge_path: string, prefix: string, hooks_path: string|nil, pull_rebase: string|nil }|nil
---@return string|nil err
local function locate(root)
  -- one call for all three (a process is slow on Windows); the prefix last: it is empty at the top level
  local args = {
    "rev-parse",
    "--path-format=absolute",
    "--git-common-dir",
    "--show-toplevel",
    "--show-prefix",
  }
  local said, cerr = git(root, args)
  if not said then
    return nil, cerr
  end
  local lines = vim.split(fsio.lf(said), "\n", { plain = true })
  local common, top, prefix = lines[1], lines[2] or root, lines[3] or ""
  local hooks_path, pull_rebase = settings(root)
  local own = fsio.norm(common) .. "/hooks/pre-commit"
  local extras_run = runs_extras(own, true)
  if not extras_run and hooks_path then
    -- the folder git takes hooks from (`~` expanded; a relative one counts from the top level)
    local active = git(top, { "rev-parse", "--path-format=absolute", "--git-path", "hooks" })
    local global = active and fsio.norm(active) .. "/pre-commit"
    if global and vim.uv.fs_realpath(global) ~= vim.uv.fs_realpath(own) then
      extras_run = runs_extras(global, false)
    end
  end
  return {
    path = own,
    extra_path = fsio.norm(common) .. "/hooks/" .. M.EXTRA,
    extras_run = extras_run,
    rebase_path = fsio.norm(common) .. "/hooks/pre-rebase",
    merge_path = fsio.norm(common) .. "/hooks/post-merge",
    prefix = prefix,
    hooks_path = hooks_path,
    pull_rebase = pull_rebase,
  }
end

---@class Tasks.HookStatus
---@field state "installed"|"outdated"|"absent"|"foreign"
---@field path string               # the hook file (below `pre-commit.d` where its files run)
---@field other? string             # another tool's pre-commit hook, left alone
---@field extra { state: "installed"|"outdated"|"absent"|"foreign", path: string }  # the check in `pre-commit.d`
---@field extras_run boolean        # the files of `pre-commit.d` run at a commit
---@field replaced? string          # this module's own `pre-commit`, which `install` moves to `pre-commit.d`
---@field hooks_path? string        # `core.hooksPath` when set: that folder must hand over to `path`
---@field rebase { state: "installed"|"outdated"|"absent"|"foreign", path: string }  # the pre-rebase hook
---@field merge { state: "installed"|"outdated"|"absent"|"foreign", path: string }  # the post-merge hook
---@field pull_rebase? string       # `pull.rebase` of the repository (nil: not set)
---@field pull_rebase_ok boolean    # it makes a pull rebase
---@field pull_rebase_set? boolean  # `install` set `pull.rebase=true` just now

---@param opts? { root?: string }
---@return Tasks.HookStatus|nil
---@return string|nil err
---@return table|nil where  # what `locate` found (for `install`)
function M.status(opts)
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  local where, lerr = locate(root)
  if not where then
    return nil, lerr
  end
  local want = M.script(where.prefix, plugin_root())
  local path, state = where.path, file_state(where.path, M.MARK, want)
  local extra = { path = where.extra_path, state = file_state(where.extra_path, M.MARK, want) }
  local other = state == "foreign" and where.path or nil
  local replaced
  if where.extras_run then
    if state == "installed" or state == "outdated" then
      -- the check runs from the old place; the slot is for other tools
      replaced = where.path
      state = extra.state == "foreign" and "foreign" or "outdated"
    else
      state = extra.state
    end
    path = where.extra_path
  end
  return {
    path = path,
    other = other,
    extra = extra,
    extras_run = where.extras_run,
    replaced = replaced,
    hooks_path = where.hooks_path,
    state = state,
    rebase = {
      path = where.rebase_path,
      state = file_state(where.rebase_path, M.REBASE_MARK, M.rebase_script()),
    },
    merge = {
      path = where.merge_path,
      state = file_state(where.merge_path, M.MERGE_MARK, M.merge_script()),
    },
    pull_rebase = where.pull_rebase,
    pull_rebase_ok = REBASING[where.pull_rebase or ""] == true,
  },
    nil,
    where
end

---@param path string
---@param text string
---@return boolean|nil ok
---@return string|nil err
local function write_hook(path, text)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local ok, werr = fsio.write_atomic(path, text)
  if not ok then
    return nil, "cannot write " .. path .. ": " .. tostring(werr)
  end
  -- 0755: git runs only an executable hook (on Windows the shebang is what counts).
  vim.uv.fs_chmod(path, 493)
  return true
end

---Write the hooks (or bring older ones of this module up to date) and set `pull.rebase=true` when a pull would not
---rebase. Another hook is left alone (its state says `foreign`) and keeps none of the others from being installed. The
---check is written to `pre-commit.d` beside another pre-commit hook also when nothing runs it yet: `M.CALL` needs it.
---@param opts? { root?: string }
---@return Tasks.HookStatus|nil status  the states are what they were before; `pull_rebase_set` when it was set now
---@return string|nil err
function M.install(opts)
  local status, err, where = M.status(opts)
  if not status or not where then
    return nil, err
  end
  local root = vault.root(opts) --[[@as string]]
  local target = where.path
  local current = status.state
  if status.extras_run or status.other then
    target, current = where.extra_path, status.extra.state
  end
  if current == "absent" or current == "outdated" then
    local ok, werr = write_hook(target, M.script(where.prefix, plugin_root()))
    if not ok then
      return nil, werr
    end
  end
  if status.replaced and current ~= "foreign" then
    local ok, uerr = vim.uv.fs_unlink(status.replaced)
    if not ok then
      return nil, "cannot remove " .. status.replaced .. ": " .. tostring(uerr)
    end
  end
  if status.rebase.state == "absent" or status.rebase.state == "outdated" then
    local ok, werr = write_hook(where.rebase_path, M.rebase_script())
    if not ok then
      return nil, werr
    end
  end
  if status.merge.state == "absent" or status.merge.state == "outdated" then
    local ok, werr = write_hook(where.merge_path, M.merge_script())
    if not ok then
      return nil, werr
    end
  end
  if not status.pull_rebase_ok then
    local _, cerr = git(root, { "config", "pull.rebase", "true" })
    if cerr then
      return nil, cerr
    end
    status.pull_rebase_set = true
  end
  return status
end

return M
