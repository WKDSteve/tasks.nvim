---@module 'tasks_nvim.vault_commit'
---@brief `tasks commit`: commit only your own paths of a shared vault, with the generated files that go with them.
---@description
--- In a shared checkout the staging area belongs to every session at once. A plain `git commit` takes what another
--- session staged a moment ago; `git commit -- <paths>` takes the tree's version of the paths, and the tree's
--- `ROADMAP/TASKS.md` is built from every session's tasks. Both happened in the tasks-vault (2026-11-21).
---
--- This commits from a staging area of its own (`GIT_INDEX_FILE`): `HEAD`, plus the paths as they are in the tree
--- (`git add -A`, so deletions and the moves of `done` count), plus what is generated from them, then moves `HEAD`
--- with a compare-and-swap. The shared staging area keeps everything else; only the committed paths are set to the
--- new `HEAD` there.
---
--- Key responsibilities:
---  - the `ROADMAP/TASKS.md` of every area the paths touch below `ROADMAP/`, rendered from the commit's own staging
---    area (`index.stage_area`); a `ROADMAP/TASKS.md` named as a path is rendered too, also when the tree's copy is
---    the one in `HEAD` (a stale index that landed is mended this way)
---  - the `Backlog/README.md` of those areas: `HEAD`'s, plus the rows of the backlog files the commit adds (taken from
---    the tree's README, where `done` wrote them), minus those it removes; rows of another session's `done` stay out
---  - the changed series files `_Telemetry/history/*.jsonl` (generated, merged by `union`, never another's work)
---  - a signed commit when `commit.gpgsign` is set (`commit-tree` does not read it by itself)
---
--- Hooks: `commit-tree` runs none, so this runs the repository's `pre-commit` (against the staging area of its own, so
--- `git diff --cached` sees what is committed) and `commit-msg` (on the message) itself through `git hook run`
--- (git 2.36; an older git runs the hook file of `core.hooksPath` or `.git/hooks` itself, and a hook that cannot be
--- started is a refusal with the reason); a refusal stops the commit, a hook that is not installed is skipped. A dry run runs none.
---
--- Not its job: pushing (`tasks_nvim.vault_push`; `tasks commit --push` runs both).

local git_cmd = require("tasks_nvim.git_cmd")
local start_argv = require("tasks_nvim.start_argv")
local fsio = require("tasks_nvim.fsio")
local index = require("tasks_nvim.index")
local model = require("tasks_nvim.model")
local mutate = require("tasks_nvim.mutate")
local vault = require("tasks_nvim.vault")
local proc = require("tasks_nvim.proc")

local M = {}

---How often a commit is built again when `HEAD` moved in the meantime (another session committed).
M.ATTEMPTS = 3

---@param dir string
---@param args string[]
---@param o? { env?: table<string, string>, stdin?: string }
---@return string|nil stdout
---@return string|nil err
local function git(dir, args, o)
  o = o or {}
  local res = vim
    .system(
      git_cmd.cmd(vim.list_extend({ "-C", dir }, args), o.env),
      { text = true, env = o.env, stdin = o.stdin }
    )
    :wait()
  if proc.code(res) ~= 0 then
    return nil, ("git %s: %s"):format(args[1], vim.trim(res.stderr or ""))
  end
  return res.stdout or ""
end

---Seam for starting a process (`vim.system` with the program resolved); a spec replaces it to stand in for a git that
---has no `git hook`.
---@type fun(cmd: string[], opts: table): vim.SystemObj
M.system = function(cmd, opts)
  return vim.system(start_argv(cmd, opts.env), opts)
end

---The version of git as numbers (`git version 2.34.1`, `2.34.1.windows.1`, `2.39.3 (Apple Git-146)`): read in the C
---locale for this question only (never for a hook), so the words around the numbers do not matter.
---@return integer|nil major
---@return integer|nil minor
local function git_version()
  local started, res = pcall(function()
    return M.system({ "git", "--version" }, { text = true, env = { LC_ALL = "C", LANGUAGE = "C" } })
      :wait()
  end)
  if not started or not res or proc.code(res) ~= 0 then
    return nil, nil
  end
  local major, minor = (res.stdout or ""):match("(%d+)%.(%d+)")
  return tonumber(major), tonumber(minor)
end

---Whether this git has no `git hook run` (before 2.36), by its version, not by what it says about it.
---@return boolean
local function git_without_hook_command()
  local major, minor = git_version()
  if not major or not minor then
    return false
  end
  return major < 2 or (major == 2 and minor < 36)
end

---The folder the hooks of the repository live in (`core.hooksPath`, `~` too, else the `hooks` of the right git dir: a
---worktree shares its main one), as `git rev-parse --git-path hooks` says it.
---@param top string
---@return string|nil dir
local function hooks_dir(top)
  local res = M.system({ "git", "-C", top, "rev-parse", "--git-path", "hooks" }, { text = true })
    :wait()
  local out = proc.code(res) == 0 and vim.trim(res.stdout or "") or ""
  if out == "" then
    return nil
  end
  if not (out:match("^/") or out:match("^%a:[/\\]")) then
    out = top .. "/" .. out
  end
  return out
end

---What `git hook run` does, for a git that has no such command (before 2.36): the hook file `name` of the hooks folder
---runs itself, in the top of the working tree, with `args` and `env`; one that is not installed (or, on a system with
---execute bits, not executable, as git treats it) is skipped. A hook that is there but cannot be started is a refusal
---with the reason, never skipped without a word.
---@param top string
---@param name string
---@param args string[]
---@param env? table<string, string>
---@return boolean ok
---@return string said
local function run_hook_file(top, name, args, env)
  local dir = hooks_dir(top)
  if not dir then
    return false, "cannot find the hooks folder of the repository (git rev-parse --git-path hooks)"
  end
  local file = dir .. "/" .. name
  if vim.uv.fs_stat(file) == nil then
    return true, ""
  end
  local is_windows = vim.fn.has("win32") == 1
  if not is_windows and not vim.uv.fs_access(file, "X") then
    return true, ""
  end
  local cmd
  if is_windows then
    -- git runs a hook with its own `sh`; a hook file is a shell script there
    local sh = vim.fn.exepath("sh")
    if sh == "" then
      local gitdir = vim.fn.exepath("git")
      local root = gitdir ~= "" and vim.fn.fnamemodify(gitdir, ":h:h") or ""
      for _, rel in ipairs({ "/usr/bin/sh.exe", "/bin/sh.exe" }) do
        if root ~= "" and vim.uv.fs_stat(root .. rel) then
          sh = root .. rel
          break
        end
      end
    end
    if sh == "" then
      return false,
        ("cannot run the %s hook: no sh found (git before 2.36 has no `git hook run`: update git to 2.36 or later)"):format(
          name
        )
    end
    cmd = { sh, file }
  else
    cmd = { file }
  end
  vim.list_extend(cmd, args)
  local started, res = pcall(function()
    return M.system(cmd, { text = true, env = env, cwd = top }):wait()
  end)
  if not started or not res then
    return false, ("cannot run the %s hook: %s"):format(name, tostring(res))
  end
  local said = vim.trim((res.stdout or "") .. (res.stderr or ""))
  return proc.code(res) == 0, said
end

---Run the repository's hook `name` (`core.hooksPath` and `.git/hooks` count) with `args`; one that is not installed
---is skipped. `git hook run` exists since git 2.36; with an older git the hook file is run directly
---(`run_hook_file`), so an installed hook never goes unseen.
---@param top string
---@param name string
---@param args string[]
---@param env? table<string, string>
---@return boolean ok
---@return string said  what the hook printed (stdout and stderr), or why it could not run
local function run_hook(top, name, args, env)
  local cmd = { "git", "-C", top, "hook", "run", "--ignore-missing", name }
  if #args > 0 then
    cmd[#cmd + 1] = "--"
    vim.list_extend(cmd, args)
  end
  local started, res = pcall(function()
    return M.system(cmd, { text = true, env = env }):wait()
  end)
  if not started or not res then
    return false, ("cannot run git hook %s: %s"):format(name, tostring(res))
  end
  local said = vim.trim((res.stdout or "") .. (res.stderr or ""))
  if res.code ~= 0 and git_without_hook_command() then
    return run_hook_file(top, name, args, env)
  end
  return proc.code(res) == 0, said
end

---Run `fn` with `GIT_INDEX_FILE` set for this process, so every git the engine starts (`index.stage_area`) works on
---that staging area; it is put back whatever happens.
---@generic T
---@param file string
---@param fn fun(): T, string|nil
---@return T|nil
---@return string|nil err
local function with_index(file, fn)
  local before = vim.env.GIT_INDEX_FILE
  vim.env.GIT_INDEX_FILE = file
  local ran, a, b = pcall(fn)
  vim.env.GIT_INDEX_FILE = before
  if not ran then
    return nil, tostring(a)
  end
  return a, b
end

---@param out string
---@return string[]
local function nul_list(out)
  local list = {}
  for p in out:gmatch("[^%z]+") do
    list[#list + 1] = p
  end
  return list
end

local BUCKETS = { TASKS = true, FEATURES = true }

---A backlog entry the README lists: `<area>/Backlog/<bucket>/<file>.md` or a folder task's `<dir>/<dir>.md`.
---@param path string  relative to the vault
---@return { area: string, bucket: string, rel: string }|nil
local function backlog_entry(path)
  local area, bucket, rel = path:match("^([^/]+)/Backlog/([^/]+)/(.+%.md)$")
  if not area or not BUCKETS[bucket] then
    return nil
  end
  local dir, base = rel:match("^([^/]+)/([^/]+)%.md$")
  if not rel:find("/", 1, true) or (dir and dir == base) then
    return { area = area, bucket = bucket, rel = rel }
  end
  return nil
end

---The row the tree's README has for `rel` (written by `done`), or nil.
---@param tree_text string|nil
---@param bucket string
---@param rel string
---@return string|nil
local function tree_row(tree_text, bucket, rel)
  if not tree_text then
    return nil
  end
  local marker = ("(./%s/%s)"):format(bucket, rel)
  for line in fsio.lf(tree_text):gmatch("[^\n]+") do
    if line:sub(1, 1) == "|" and line:find(marker, 1, true) then
      return line
    end
  end
  return nil
end

---Bring the `Backlog/README.md` of each area with added or removed backlog entries in line with the commit, in the
---staging area `ctx.env` names.
---@param ctx { root: string, top: string, prefix: string, env: table<string, string> }
---@param changed string[]  paths relative to the vault that the commit changes
---@return string[]|nil readmes  the READMEs written (relative to the vault)
---@return string|nil err
local function update_readmes(ctx, changed)
  local by_area, order = {}, {}
  for _, path in ipairs(changed) do
    local entry = backlog_entry(path)
    if entry then
      if not by_area[entry.area] then
        by_area[entry.area] = {}
        order[#order + 1] = entry.area
      end
      local list = by_area[entry.area]
      list[#list + 1] = entry
    end
  end
  table.sort(order)
  local written = {}
  for _, area in ipairs(order) do
    local rel_readme = area .. "/Backlog/README.md"
    local repo_rel = ctx.prefix .. rel_readme
    local staged = git(ctx.top, { "show", ":" .. repo_rel }, { env = ctx.env })
    local tree_text = fsio.is_file(ctx.root .. "/" .. rel_readme)
        and fsio.read(ctx.root .. "/" .. rel_readme)
      or nil
    local text = staged or ("# %s -- Backlog\n\nFinished work of this area.\n"):format(area)
    for _, entry in ipairs(by_area[area]) do
      local blob = git(
        ctx.top,
        { "show", ":" .. ctx.prefix .. area .. "/Backlog/" .. entry.bucket .. "/" .. entry.rel },
        { env = ctx.env }
      )
      if blob then
        local row = tree_row(tree_text, entry.bucket, entry.rel)
        if not row then
          local task = model.parse_text(blob, {
            path = ctx.root .. "/" .. area .. "/Backlog/" .. entry.bucket .. "/" .. entry.rel,
            area = area,
            location = "backlog",
          })
          local date = entry.rel:match("(%d%d%d%d%-%d%d%-%d%d)_") or os.date("%Y-%m-%d") --[[@as string]]
          row = mutate.readme_row(entry.bucket, entry.rel, task, date)
        end
        text = mutate.readme_add_row(text, entry.bucket, entry.rel, row)
      else
        text = mutate.readme_remove_row(text, entry.bucket, entry.rel)
      end
    end
    if text ~= staged then
      local hash, herr = git(
        ctx.top,
        { "hash-object", "-w", "--stdin", "--path=" .. repo_rel },
        { env = ctx.env, stdin = text }
      )
      if not hash then
        return nil, herr
      end
      local _, uerr = git(ctx.top, {
        "update-index",
        "--add",
        "--cacheinfo",
        ("100644,%s,%s"):format(vim.trim(hash), repo_rel),
      }, { env = ctx.env })
      if uerr then
        return nil, uerr
      end
      written[#written + 1] = rel_readme
    end
  end
  return written
end

---The `.md` files of `list` (NUL separated, as git prints it) that are no generated file, sorted.
---@param list string
---@return string[]
local function written_md(list)
  local out = {}
  for _, p in ipairs(nul_list(list)) do
    if
      p:match("%.md$")
      and not p:match("/ROADMAP/TASKS%.md$")
      and not p:match("/Backlog/README%.md$")
    then
      out[#out + 1] = p
    end
  end
  table.sort(out)
  return out
end

---@class Tasks.VaultCommitOpts
---@field root? string
---@field message string
---@field dry_run? boolean  # Build the commit's tree and say what it holds; commit nothing.

---@class Tasks.VaultCommitResult
---@field commit? string            # The new commit (nil in a dry run).
---@field paths string[]            # What the commit changes against its parent, relative to the repository.
---@field indexes Tasks.IndexResult[]  # The generated index of each area the paths touch below `ROADMAP/`.
---@field readmes string[]          # The Backlog READMEs it brought in line.
---@field tree_differs string[]     # Generated files whose copy in the tree is not the committed one.
---@field attempts integer
---@field ignored string[]          # `.md` files below the named paths that git ignores, so they are not in the commit.
---@field settle_error? string      # The shared staging area could not be set to the new `HEAD` for these paths.

---Whether `path` is gone and was never committed, but is still in the shared staging area (a new file that was
---`git add`ed and finished or moved before its first commit). `git add` in the commit's own staging area knows nothing
---of it and refuses the whole commit; there is nothing to record, only the leftover entry to take out. A path neither
---side knows stays with `git add`, which names it.
---@param ctx { root: string, top: string, prefix: string }
---@param path string  relative to the vault
---@param head string
---@return boolean
local function staged_only(ctx, path, head)
  if vim.uv.fs_lstat(ctx.root .. "/" .. path) then
    return false
  end
  if git(ctx.top, { "rev-parse", "--verify", "--quiet", head .. ":" .. ctx.prefix .. path }) then
    return false
  end
  local listed = git(ctx.root, { "ls-files", "-z", "--", ":(literal)" .. path })
  return listed ~= nil and listed ~= ""
end

---Build the commit once on top of `head`.
---@param ctx { root: string, top: string, prefix: string, hooks: boolean }
---@param paths string[]
---@param head string
---@return { tree: string, indexes: Tasks.IndexResult[], readmes: string[], dropped: string[], ignored: string[] }|nil
---@return string|nil err
local function build(ctx, paths, head)
  local file = vim.fn.tempname() .. "-index"
  local env = { GIT_INDEX_FILE = file }
  local c = vim.tbl_extend("force", ctx, { env = env })
  local function run()
    local _, rerr = git(ctx.top, { "read-tree", head }, { env = env })
    if rerr then
      return nil, rerr
    end
    local specs = { "add", "-A", "--" }
    local dropped = {}
    for _, p in ipairs(paths) do
      if staged_only(ctx, p, head) then
        dropped[#dropped + 1] = ctx.prefix .. p
      else
        specs[#specs + 1] = ":(literal)" .. p
      end
    end
    -- (`git add -A --` without a path would take everything)
    local ignored = {}
    if #specs > 3 then
      local _, aerr = git(ctx.root, specs, { env = env })
      if aerr then
        return nil, aerr
      end
      -- `git add` refuses an ignored file named by itself, but passes over one below a named folder without a word
      local args = { "ls-files", "-z", "--others", "--ignored", "--exclude-standard", "--" }
      vim.list_extend(args, specs, 4)
      local left, lerr = git(ctx.root, args, { env = env })
      if not left then
        return nil, lerr
      end
      ignored = written_md(left)
    end
    -- The series files are generated, merged by `union`, and nobody's own work: they go along when they changed.
    if fsio.is_dir(ctx.root .. "/_Telemetry/history") then
      git(ctx.root, { "add", "-A", "--", "_Telemetry/history" }, { env = env })
    end
    local diff, derr = git(
      ctx.top,
      { "diff", "--cached", "--name-only", "--no-renames", "-z", head, "--" },
      { env = env }
    )
    if not diff then
      return nil, derr
    end
    local changed = {}
    for _, p in ipairs(nul_list(diff)) do
      if p:sub(1, #ctx.prefix) == ctx.prefix then
        changed[#changed + 1] = p:sub(#ctx.prefix + 1)
      end
    end
    local readmes, merr = update_readmes(c, changed)
    if not readmes then
      return nil, merr
    end
    local indexes, ierr = with_index(file, function()
      local areas, serr = index.staged_areas({ root = ctx.root })
      if not areas then
        return nil, serr
      end
      for _, p in ipairs(paths) do
        local area = p:match("^([^/]+)/ROADMAP/TASKS%.md$")
        if area and vault.has_area(ctx.root, area) and not vim.tbl_contains(areas, area) then
          areas[#areas + 1] = area
        end
      end
      local out = {}
      for _, area in ipairs(areas) do
        local res, err = index.stage_area(area, { root = ctx.root })
        if not res then
          return nil, area .. ": " .. tostring(err)
        end
        out[#out + 1] = res
      end
      return out
    end)
    if not indexes then
      return nil, ierr
    end
    if ctx.hooks then
      -- The staging area is final here (own paths plus what is generated): the hook sees it as `git diff --cached`.
      local passed, said = run_hook(ctx.top, "pre-commit", {}, env)
      if not passed then
        return nil,
          ("the pre-commit hook refused the commit%s"):format(said ~= "" and (":\n" .. said) or "")
      end
    end
    local tree, terr = git(ctx.top, { "write-tree" }, { env = env })
    if not tree then
      return nil, terr
    end
    return {
      tree = vim.trim(tree),
      indexes = indexes,
      readmes = readmes,
      dropped = dropped,
      ignored = ignored,
    }
  end
  local ran, res, err = pcall(run)
  vim.fn.delete(file)
  if not ran then
    return nil, tostring(res)
  end
  return res, err
end

---Set the committed `paths` of the shared staging area to `HEAD`, so they do not read as staged changes; another
---session may hold its lock for a moment.
---@param top string
---@param paths string[]  relative to the repository
---@return string|nil err
local function settle_shared_index(top, paths)
  if #paths == 0 then
    return nil
  end
  local args = { "reset", "-q", "--" }
  for _, p in ipairs(paths) do
    args[#args + 1] = ":(top,literal)" .. p
  end
  local err
  for _ = 1, 5 do
    local _, rerr = git(top, args)
    if not rerr then
      return nil
    end
    err = rerr
    vim.wait(200)
  end
  return err
end

---Commit `paths` (relative to the vault; files or folders, also deleted ones) and what is generated from them.
---@param paths string[]
---@param opts Tasks.VaultCommitOpts
---@return Tasks.VaultCommitResult|nil
---@return string|nil err
function M.commit(paths, opts)
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  if #paths == 0 then
    return nil, "commit needs at least one path"
  end
  if not opts.message or vim.trim(opts.message) == "" then
    return nil, "commit needs a message (--message=<text>)"
  end
  for _, p in ipairs(paths) do
    -- Relative to the vault and inside it: a path that climbs out would commit another repository's files.
    if p:match("^/") or p:match("^%a:") or p:find("\\", 1, true) then
      return nil, "give paths relative to the vault, with forward slashes: " .. p
    end
    for seg in p:gmatch("[^/]+") do
      if seg == ".." then
        return nil, "a path must stay inside the vault: " .. p
      end
    end
  end
  local top, terr = git(root, { "rev-parse", "--show-toplevel" })
  if not top then
    return nil, terr
  end
  local ctx = {
    root = root,
    top = fsio.norm(vim.trim(top)),
    prefix = vim.trim(git(root, { "rev-parse", "--show-prefix" }) or ""),
    hooks = not opts.dry_run,
  }
  local sign = vim.trim(git(ctx.top, { "config", "--bool", "commit.gpgsign" }) or "") == "true"
  -- Like `git commit`: the message ends in one newline, so a hook that appends a trailer starts a line of its own.
  local message = (opts.message:gsub("%s+$", "")) .. "\n"
  if ctx.hooks then
    -- `commit-msg` may refuse the message or rewrite it (it edits the file it is given), as it does for `git commit`.
    local file = vim.fn.tempname() .. "-msg"
    local out = assert(io.open(file, "wb"))
    out:write(message)
    out:close()
    local passed, said = run_hook(ctx.top, "commit-msg", { file })
    local changed
    local inp = passed and io.open(file, "rb")
    if inp then
      changed = inp:read("*a")
      inp:close()
    end
    vim.fn.delete(file)
    if not passed then
      return nil,
        ("the commit-msg hook refused the message%s"):format(said ~= "" and (":\n" .. said) or "")
    end
    if changed and vim.trim(changed) ~= "" then
      message = changed
    end
  end

  for attempt = 1, M.ATTEMPTS do
    local head, herr = git(ctx.top, { "rev-parse", "--verify", "HEAD" })
    if not head then
      return nil, herr
    end
    head = vim.trim(head)
    local built, berr = build(ctx, paths, head)
    if not built then
      return nil, berr
    end
    local head_tree = vim.trim(git(ctx.top, { "rev-parse", head .. "^{tree}" }) or "")
    if built.tree == head_tree then
      if #built.ignored > 0 then
        return nil, "nothing to commit: git ignores " .. table.concat(built.ignored, " ")
      end
      return nil, "nothing to commit: the paths and their generated files are as in HEAD"
    end
    local diff = git(
      ctx.top,
      { "diff-tree", "-r", "--name-only", "--no-renames", "-z", head, built.tree }
    ) or ""
    ---@type Tasks.VaultCommitResult
    local result = {
      paths = nul_list(diff),
      indexes = built.indexes,
      readmes = built.readmes,
      tree_differs = {},
      attempts = attempt,
      ignored = built.ignored,
    }
    -- The generated files are rendered from the commit, the tree's copies from every session's files: say where
    -- they part, so a `check` of the tree that calls one stale is no surprise.
    local generated = vim.deepcopy(built.readmes)
    for _, r in ipairs(built.indexes) do
      generated[#generated + 1] = r.path:sub(#ctx.prefix + 1)
    end
    for _, rel in ipairs(generated) do
      local repo_rel = ctx.prefix .. rel
      local in_tree = fsio.is_file(root .. "/" .. rel)
          and vim.trim(
            git(ctx.top, { "hash-object", "--path=" .. repo_rel, root .. "/" .. rel }) or ""
          )
        or nil
      local committed =
        git(ctx.top, { "rev-parse", "--verify", "--quiet", built.tree .. ":" .. repo_rel })
      committed = committed and vim.trim(committed) or nil
      if in_tree ~= committed then
        result.tree_differs[#result.tree_differs + 1] = rel
      end
    end
    if opts.dry_run then
      return result
    end
    local args = { "commit-tree", built.tree, "-p", head }
    if sign then
      args[#args + 1] = "-S"
    end
    local commit, cerr = git(ctx.top, args, { stdin = message })
    if not commit then
      return nil, cerr
    end
    commit = vim.trim(commit)
    local subject = message:match("^[^\n]*")
    local _, uerr =
      git(ctx.top, { "update-ref", "-m", "tasks commit: " .. subject, "HEAD", commit, head })
    if not uerr then
      result.commit = commit
      local serr =
        settle_shared_index(ctx.top, vim.list_extend(vim.list_slice(result.paths), built.dropped))
      if serr then
        result.settle_error = serr
      end
      return result
    end
    -- `HEAD` moved since it was read (another session committed): build again on top of the new one.
    local now = vim.trim(git(ctx.top, { "rev-parse", "--verify", "HEAD" }) or "")
    if now == head then
      return nil, uerr
    end
  end
  return nil, ("HEAD kept moving: gave up after %d attempts"):format(M.ATTEMPTS)
end

---A file this young may be written again without a new time (as in `link_index`): its contents are compared too.
local RACY_SECONDS = 2

---The clock (seconds); a seam for specs.
---@type fun(): number
M.clock = os.time

---What tells a file from its state a moment ago, without reading it. The change time moves with every write, also with
---one that sets the modification time back; an atomic write gives a new file number as well.
---@param st table
---@return string
local function stamp(st)
  return ("%.0f:%d.%d:%d.%d:%.0f"):format(
    st.size,
    st.mtime.sec,
    st.mtime.nsec,
    st.ctime.sec,
    st.ctime.nsec,
    st.ino or 0
  )
end

---@param file string
---@return string|nil hash
local function contents(file)
  local f = io.open(file, "rb")
  if not f then
    return nil
  end
  local hash = fsio.sha256(f:read("*a") or "")
  f:close()
  return hash
end

---How `file` stands: its stamp, with a hash of its contents where the stamp alone does not settle it; `-` when it is
---gone. `was` is the state the same file had before: equal strings mean "not written in between".
---@param file string
---@param was string|nil
---@return string
local function file_state(file, was)
  local st = vim.uv.fs_stat(file)
  -- a folder is a repository of its own (git names it, not its files): nothing of this vault's
  if not st or st.type ~= "file" then
    return "-"
  end
  local now = stamp(st)
  local was_hash = was and was:match("#(%x+)$")
  if was_hash then
    local hash = contents(file)
    return hash == was_hash and was or now .. "#" .. (hash or "")
  end
  if was then
    return now
  end
  local young = M.clock() - RACY_SECONDS
  if st.mtime.sec >= young or st.ctime.sec >= young then
    return now .. "#" .. (contents(file) or "")
  end
  return now
end

---The changed files of the vault as they are now: path (relative to the vault) -> how the file stands (opaque, only to
---be compared), `-` for a deleted one. Taken before and after a command (`before`: the first of the two), the
---difference is what that command wrote, whatever other sessions left in the tree (`changed_since`). A file is only
---read when it was written within the last two seconds: a vault with thousands of uncommitted files costs a look at
---each, not its contents.
---@param opts? { root?: string, before?: table<string, string> }
---@return table<string, string>|nil snapshot
---@return string|nil err
function M.snapshot(opts)
  local root, rerr = vault.root(opts or {})
  if not root then
    return nil, rerr
  end
  local before = opts and opts.before or {}
  local out, err =
    git(root, { "status", "--porcelain=v1", "-z", "-uall", "--no-renames", "--", "." })
  if not out then
    return nil, err
  end
  local top = git(root, { "rev-parse", "--show-prefix" })
  local prefix = vim.trim(top or "")
  local snap = {}
  for _, entry in ipairs(nul_list(out)) do
    local path = entry:sub(4)
    if path:sub(1, #prefix) == prefix then
      path = path:sub(#prefix + 1)
    end
    snap[path] = file_state(root .. "/" .. path, before[path])
  end
  return snap
end

---The files of the vault that git ignores, as `snapshot` gives the changed ones: a command that wrote such a file is
---not seen by `git status`, so nothing would list or commit it.
---@param opts? { root?: string, before?: table<string, string> }
---@return table<string, string>|nil snapshot
---@return string|nil err
function M.ignored_snapshot(opts)
  local root, rerr = vault.root(opts or {})
  if not root then
    return nil, rerr
  end
  local before = opts and opts.before or {}
  local out, err =
    git(root, { "ls-files", "-z", "--others", "--ignored", "--exclude-standard", "--", "." })
  if not out then
    return nil, err
  end
  local snap = {}
  for _, path in ipairs(nul_list(out)) do
    -- (a trailing slash: a repository of its own inside the vault, nothing of this one)
    if path:sub(-1) ~= "/" then
      snap[path] = file_state(root .. "/" .. path, before[path])
    end
  end
  return snap
end

---The generated files `commit` renders itself; a tree's copy of them counts every session's work.
---@param path string
---@return boolean
local function generated(path)
  return path:match("/ROADMAP/TASKS%.md$") ~= nil
    or path:match("/Backlog/README%.md$") ~= nil
    or path:match("^_Telemetry/history/") ~= nil
end

---Whether two states of a file differ. Of two with the same stamp where only one was young enough to be read, the stamp
---decides (two snapshots with more than `RACY_SECONDS` between them, the later one taken without `before`).
---@param a string|nil
---@param b string|nil
---@return boolean
local function differs(a, b)
  if a == b then
    return false
  end
  if not a or not b then
    return true
  end
  local stamp_a, hash_a = a:match("^([^#]*)#?(.*)$")
  local stamp_b, hash_b = b:match("^([^#]*)#?(.*)$")
  return stamp_a ~= stamp_b or (hash_a ~= "" and hash_b ~= "")
end

---The paths that differ between two snapshots (new, changed or deleted in between), sorted, without the generated
---files `commit` renders itself.
---@param before table<string, string>
---@param after table<string, string>  # Best taken with `before = before`: a young file is then compared by its contents.
---@return string[]
function M.changed_since(before, after)
  local list = {}
  for path, state in pairs(after) do
    if differs(before[path], state) and not generated(path) then
      list[#list + 1] = path
    end
  end
  table.sort(list)
  return list
end

---@class Tasks.IgnoredWrites
---@field lost string[]  # Written, ignored by git, and a commit without them would lose work: commit nothing.
---@field left string[]  # Ignored before the command too and only changed or moved along: say so.

---What a command wrote that git ignores, from the snapshots taken around it (`snapshot` and `ignored_snapshot`,
---both with `before`). A `.md` file counts whenever the command wrote it; it is `left`, not `lost`, only when the
---command wrote something git does take and the file was already an ignored one before (changed in place, or moved
---along under its name). Another file counts only when it came from a place git does not ignore (the move would be
---committed as a deletion); an ignored attachment that stays ignored is not work git ever had.
---@param root string
---@param before { files: table<string, string>, ignored: table<string, string> }
---@param after { files: table<string, string>, ignored: table<string, string> }
---@param paths string[]  # what `changed_since` gave
---@return Tasks.IgnoredWrites
function M.ignored_writes(root, before, after, paths)
  local function gone(path)
    return vim.uv.fs_lstat(root .. "/" .. path) == nil
  end
  local from_ignored, from_taken = {}, {}
  for path in pairs(before.ignored) do
    if gone(path) then
      from_ignored[vim.fs.basename(path)] = true
    end
  end
  for _, map in ipairs({ before.files, after.files }) do
    for path in pairs(map) do
      if gone(path) then
        from_taken[vim.fs.basename(path)] = true
      end
    end
  end
  local result = { lost = {}, left = {} }
  for path, state in pairs(after.ignored) do
    if differs(before.ignored[path], state) and not generated(path) then
      local name = vim.fs.basename(path)
      if path:match("%.md$") then
        local was_ignored = before.ignored[path] ~= nil or from_ignored[name] == true
        local list = (#paths > 0 and was_ignored) and result.left or result.lost
        list[#list + 1] = path
      elseif before.ignored[path] == nil and from_taken[name] then
        result.lost[#result.lost + 1] = path
      end
    end
  end
  table.sort(result.lost)
  table.sort(result.left)
  return result
end

return M
