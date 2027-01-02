---@module 'tasks_nvim.vault_push'
---@brief `tasks push`: push your own commits of a shared vault from a throwaway worktree, with retries.
---@description
--- In a vault many sessions share, `origin/main` moves every few seconds, the pre-push hook checks the working
--- tree of the shared checkout (every session's uncommitted files), and `git pull --rebase --autostash` ends in a
--- conflict in a generated `ROADMAP/TASKS.md`. More than a dozen pushes failed that way on 2026-11-21/22.
---
--- This puts the commits on a worktree of its own that sits on `origin/main`, so the hook (and `git push`) sees
--- only what goes out, never the files of another session:
---  1. `git worktree add --detach <next to the clone's main checkout> origin/main` (a folder the pre-push gate
---     trusts: it refuses one in the temp folder; also when the caller is a linked worktree in a scratch folder)
---  2. cherry-pick the commits; a conflict in a generated file is solved, never merged by hand: `TASKS.md` is
---     rendered anew (`tasks index`), `Backlog/README.md` (brought in order in step 3) and the `_Telemetry/history/*.jsonl` series keep the
---     lines of both sides; a task file (Markdown with a frontmatter) whose sides changed different fields is merged
---     field by field (`merge_task`: `updated` takes the later date); any other conflict ends the push and names the
---     file (and, for a task file, the fields both sides changed)
---  3. render the index of every area the commits touch; a changed `TASKS.md` is committed (`tasks: refresh index`)
---  4. `git push origin HEAD:main`; when the remote moved (rejected, or a pre-push hook says the remote's commit is
---     not an ancestor), fetch and start again, up to `ATTEMPTS` times; any other refusal (the hook) ends it with
---     git's words. A fetch that finds the ref locked by another session is tried again as well
---  5. bring the checkout to `origin/main` (`git rebase --autostash`): the pushed commits are dropped, not replayed
---     (their changes are there), uncommitted files stay; a generated file that conflicts with the stash is rendered
---     anew and the stash is dropped once everything else in it is in the tree. The command does so in a linked
---     worktree; in the main checkout, which holds the uncommitted files of other sessions, only with `--sync`
---  6. remove the worktree with `git worktree remove` (tried a few times: on Windows a file another program holds
---     open is often free a moment later); when that fails the path is reported, never `rm -rf`; then take away
---     what earlier pushes left behind, as far as it is safe (`M.sweep`)
---
--- Which commits: the ones named (`tasks push <sha>...`), which go out together or not at all; without a name every
--- local commit by the repository's `user.email` that the remote does not have by patch (`own_commits`), and one that
--- cannot be picked (a conflict in a file that is not generated, a commit that cannot be made) is skipped and named
--- instead of holding up the others; when none can be picked the push fails with the reasons. A pick the pre-commit
--- hook refuses for a stale `TASKS.md` gets its index rendered anew and staged, as `tasks index --staged` would.
---
--- Never `--no-verify`. Commits are signed when `commit.gpgsign` is set (the cherry-pick signs them).
---
--- Not its job: committing (`tasks_nvim.vault_commit`), or the merge driver (`tasks_nvim.vault_merge`).

local git_cmd = require("tasks_nvim.git_cmd")
local fsio = require("tasks_nvim.fsio")
local index = require("tasks_nvim.index")
local vault = require("tasks_nvim.vault")
local proc = require("tasks_nvim.proc")

local M = {}

---How often the push starts again after the remote moved.
M.ATTEMPTS = 5

---Milliseconds between two attempts.
M.PAUSE_MS = 700

---@class Tasks.PushResult
---@field pushed string[]  full SHAs as they are on the remote (the commits as cherry-picked, then the refresh)
---@field picked string[]  the local commits that went out
---@field attempt integer  the attempt that pushed
---@field head string|nil  the commit the remote has now
---@field notes string[]
---@field leftover string|nil  the worktree that could not be removed
---@field swept string[]|nil  throwaway worktrees of earlier pushes taken away (`M.sweep`)
---@field sync string  `synced`, `skipped (...)` or `failed: <why>`
---@field left_out { sha: string, why: string }[]  without a sha: local commits not taken (another author, landed)
---@field skipped { sha: string, why: string }[]   without a sha: commits that could not be picked and stay local

---@param dir string
---@param args string[]
---@param env? table<string, string>  set on top of the ones every call gets
---@return string out
---@return string err
---@return integer code
local function run(dir, args, env)
  -- Only for a call that names files: git hands the switch on to its hooks, and the check before a push asks with
  -- patterns.
  local cmd = { "-C", dir, "-c", "core.quotePath=false" }
  if vim.tbl_contains(args, "--") then
    cmd[#cmd + 1] = "--literal-pathspecs"
  end
  local res = vim
    .system(
      -- A name is a name: no pattern on the way in (`x[ab]` is not `xa`), not quoted and escaped on the way out (an
      -- umlaut made a task file one that `solve_conflicts` did not know).
      git_cmd.cmd(vim.list_extend(cmd, args)),
      -- TASKS_PUSH_SYNC: the vault's pre-rebase hook lets this rebase of the shared checkout through
      -- (`tasks_nvim.vault_hook`); every other rebase there it refuses
      {
        text = true,
        env = vim.tbl_extend(
          "force",
          { GIT_EDITOR = "true", GIT_TERMINAL_PROMPT = "0", TASKS_PUSH_SYNC = "1" },
          env or {}
        ),
      }
    )
    :wait()
  return vim.trim(res.stdout or ""), vim.trim(res.stderr or ""), proc.code(res)
end

---@param dir string
---@param args string[]
---@return string|nil out
---@return string|nil err
local function git(dir, args)
  local out, err, code = run(dir, args)
  if code ~= 0 then
    return nil, ("git %s: %s"):format(args[1], err ~= "" and err or out)
  end
  return out
end

---What a generated file of the vault is, from its path relative to the vault.
---@param rel string
---@return "index"|"union"|nil
local function generated_kind(rel)
  if rel:match("^[^/]+/ROADMAP/TASKS%.md$") then
    return "index"
  end
  if rel:match("^[^/]+/Backlog/README%.md$") or rel:match("^_Telemetry/history/[^/]+%.jsonl$") then
    return "union"
  end
  return nil
end
M.generated_kind = generated_kind

---@param s string
---@return string[]
local function lines_of(s)
  local list = {}
  for l in s:gmatch("[^\r\n]+") do
    list[#list + 1] = l
  end
  return list
end

---A path of the repository relative to the vault.
---@param prefix string
---@param f string
---@return string
local function rel_of(prefix, f)
  if prefix ~= "" and f:sub(1, #prefix) == prefix then
    return f:sub(#prefix + 1)
  end
  return f
end

---The vault's folder inside a checkout of its repository.
---@param top string
---@param prefix string
---@return string
local function vault_in(top, prefix)
  if prefix == "" then
    return top
  end
  return top .. "/" .. prefix:gsub("/$", "")
end

---A task file split into its frontmatter fields (in order; a line that starts with a blank or `- ` belongs to the
---field above it) and its body. `nil` when it has no frontmatter, or a line in it that belongs to no field.
---@param s string
---@return { keys: string[], val: table<string, string> }|nil fm
---@return string|nil body
local function split_task(s)
  local fm, body = s:match("^%-%-%-\n(.-\n)%-%-%-\n(.*)$")
  if not fm then
    return nil
  end
  local keys, val, cur = {}, {}, nil
  for line in fm:gmatch("([^\n]*)\n") do
    local key = line:match("^([%w_%-]+):")
    if key and val[key] == nil then
      cur = key
      keys[#keys + 1] = key
      val[key] = line
    elseif cur and not key and (line:match("^%s") or line:match("^%- ")) then
      val[cur] = val[cur] .. "\n" .. line
    else
      return nil
    end
  end
  return { keys = keys, val = val }, body
end

---A three-way merge of the body texts with `git merge-file` (no union): `nil` when both sides changed the same lines.
---@param base string
---@param ours string
---@param theirs string
---@return string|nil
local function merge_body(base, ours, theirs)
  if ours == theirs or base == theirs then
    return ours
  end
  if base == ours then
    return theirs
  end
  local b, o, t = vim.fn.tempname(), vim.fn.tempname(), vim.fn.tempname()
  local merged
  if fsio.write_atomic(b, base) and fsio.write_atomic(o, ours) and fsio.write_atomic(t, theirs) then
    local res = vim.system(git_cmd.cmd({ "merge-file", "-p", o, b, t }), { text = true }):wait()
    merged = proc.code(res) == 0 and res.stdout or nil
  end
  os.remove(b)
  os.remove(o)
  os.remove(t)
  return merged
end

---Merge the three sides of a task file (any Markdown file with a frontmatter) field by field: a field only one side
---changed (or added, or removed) takes that side; `updated`, changed on both sides, takes the later date; the body is
---merged by lines. Two sides that changed another field differently, or the same lines of the body, stay a conflict:
---`nil` and the names of what both changed (`body` for the text).
---@param base string
---@param ours string
---@param theirs string
---@return string|nil merged
---@return string[] both  what both sides changed differently
function M.merge_task(base, ours, theirs)
  local fb, bb = split_task(base)
  local fo, bo = split_task(ours)
  local ft, bt = split_task(theirs)
  if not (fb and fo and ft) then
    return nil, {}
  end
  ---@cast bb string
  ---@cast bo string
  ---@cast bt string
  local order, seen = {}, {}
  for _, fm in ipairs({ fo, ft }) do
    for _, k in ipairs(fm.keys) do
      if not seen[k] then
        seen[k] = true
        order[#order + 1] = k
      end
    end
  end
  local lines, both = {}, {}
  for _, k in ipairs(order) do
    local b, o, t = fb.val[k], fo.val[k], ft.val[k]
    local v
    if o == t or b == t then
      v = o
    elseif b == o then
      v = t
    elseif k == "updated" and o and t and not o:find("\n") and not t:find("\n") then
      v = o >= t and o or t
    else
      both[#both + 1] = k
    end
    if v then
      lines[#lines + 1] = v
    end
  end
  local body = merge_body(bb, bo, bt)
  if not body then
    both[#both + 1] = "body"
  end
  if #both > 0 then
    return nil, both
  end
  return "---\n" .. table.concat(lines, "\n") .. "\n---\n" .. body, both
end

---The raw content of stage `n` of `f` in the index of `wt` (`nil` when that side has no such file).
---@param wt string
---@param n integer
---@param f string
---@return string|nil
local function stage_text(wt, n, f)
  local res =
    vim.system(git_cmd.cmd({ "-C", wt, "show", (":%d:%s"):format(n, f) }), { text = true }):wait()
  return proc.code(res) == 0 and res.stdout or nil
end

---Solve an unmerged task file (`merge_task`) and stage it.
---@param wt string
---@param f string
---@return boolean solved
---@return string|nil detail  what both sides changed (for the message of a conflict that stays)
local function solve_task_file(wt, f)
  if not f:match("%.md$") then
    return false
  end
  local b, o, t = stage_text(wt, 1, f), stage_text(wt, 2, f), stage_text(wt, 3, f)
  if not (b and o and t) then
    return false
  end
  local merged, both = M.merge_task(b, o, t)
  if not merged then
    return false, #both > 0 and ("both sides changed " .. table.concat(both, ", ")) or nil
  end
  if not fsio.write_atomic(wt .. "/" .. f, merged) then
    return false
  end
  local _, _, code = run(wt, { "add", "--", f })
  return code == 0
end

---Solve the unmerged generated files of a pick in `wt`.
---@param wt string
---@param prefix string
---@param areas table<string, boolean>  filled with the areas whose index must be rendered
---@param side "ours"|"theirs"  whose rendered index stays until it is rendered anew: the commit's (`theirs`, a
---  cherry-pick) or the branch's it is replayed on (`ours`, a rebase: the replayed commit may end up empty)
---@return string|nil bad  the first file that is no generated file or could not be solved
---@return string|nil detail  for a task file: what both sides changed
local function solve_conflicts(wt, prefix, areas, side)
  local out = git(wt, { "diff", "--name-only", "--diff-filter=U" }) or ""
  for _, f in ipairs(lines_of(out)) do
    local rel = rel_of(prefix, f)
    local kind = generated_kind(rel)
    if not kind then
      -- a task file whose two sides changed different fields (`updated` on both) is no conflict
      local solved, detail = solve_task_file(wt, f)
      if not solved then
        return f, detail
      end
    elseif kind == "index" then
      areas[rel:match("^([^/]+)/")] = true
      local _, _, code = run(wt, { "checkout", "--" .. side, "--", f })
      if code ~= 0 then
        -- deleted on one side: nothing of it to keep, the index of the area is rendered anew
        local _, _, rm = run(wt, { "rm", "-q", "--", f })
        if rm ~= 0 then
          return f
        end
      else
        run(wt, { "add", "--", f })
      end
    else
      local base, ours, theirs = vim.fn.tempname(), vim.fn.tempname(), vim.fn.tempname()
      local function stage(n)
        local s = run(wt, { "show", (":%d:%s"):format(n, f) })
        return s ~= "" and (s .. "\n") or ""
      end
      local ok = fsio.write_atomic(base, stage(1))
        and fsio.write_atomic(ours, stage(2))
        and fsio.write_atomic(theirs, stage(3))
      local merged
      if ok then
        local res = vim
          .system(git_cmd.cmd({ "merge-file", "-p", "--union", ours, base, theirs }), { text = true })
          :wait()
        merged = res.code >= 0 and proc.code(res) < 127 and res.stdout or nil
      end
      os.remove(base)
      os.remove(ours)
      os.remove(theirs)
      if not merged or not fsio.write_atomic(wt .. "/" .. f, merged) then
        return f
      end
      run(wt, { "add", "--", f })
    end
  end
  return nil
end

---Render the index of every area a stopped pick stages, from the pick's own tree, and stage it: what
---`tasks index <area> --staged` does by hand when the vault's pre-commit hook refuses a commit whose `TASKS.md` is
---stale (a commit of an older engine, a hand-made one). The tree of the throwaway worktree is the staged state.
---@param wt string
---@param prefix string
---@param areas table<string, boolean>  filled with the areas rendered
---@return string[] rendered  the areas whose index changed
local function restage_indexes(wt, prefix, areas)
  local root = vault_in(wt, prefix)
  local rendered, seen = {}, {}
  local staged = git(wt, { "diff", "--cached", "--name-only", "--no-renames" }) or ""
  for _, f in ipairs(lines_of(staged)) do
    local area = rel_of(prefix, f):match("^([^/]+)/ROADMAP/")
    if area and not seen[area] and vault.has_area(root, area) then
      seen[area], areas[area] = true, true
      local r = index.write_area(area, { root = root })
      if r and (r.action == "written" or r.action == "removed") then
        run(wt, { "add", "-A", "--", prefix .. area .. "/ROADMAP/TASKS.md" })
        rendered[#rendered + 1] = area
      end
    end
  end
  table.sort(rendered)
  return rendered
end

---A pick without conflicts that still has to be committed (or that `--continue` just failed to commit). Only a
---pick that leaves nothing staged is skipped (the remote has the change already). A refusal for a stale generated
---index is solved by rendering it anew (never `--no-verify`); any other failure (signing, a hook, a lock) is an
---error, never a silent skip.
---@param wt string
---@param prefix string
---@param sha string
---@param areas table<string, boolean>
---@param notes string[]
---@param continued boolean|nil  `--continue` was already tried
---@return boolean ok
---@return string|nil err
local function finish_pick(wt, prefix, sha, areas, notes, continued)
  local err, code
  if not continued then
    local _, e, c = run(wt, { "cherry-pick", "--continue" })
    err, code = e, c
    if code == 0 then
      return true
    end
  end
  local _, _, staged = run(wt, { "diff", "--cached", "--quiet" })
  if staged == 0 then
    run(wt, { "cherry-pick", "--skip" })
    return true
  end
  local rendered = restage_indexes(wt, prefix, areas)
  if #rendered > 0 then
    local _, e, c = run(wt, { "cherry-pick", "--continue" })
    if c == 0 then
      notes[#notes + 1] = ("%s carried a stale index: rendered %s anew"):format(
        sha:sub(1, 9),
        table.concat(rendered, ", ")
      )
      return true
    end
    err = e
  end
  local text = err
  if not text or text == "" then
    local _, e2 = git(wt, { "cherry-pick", "--continue" })
    text = e2 or "git cherry-pick --continue failed"
  end
  run(wt, { "cherry-pick", "--abort" })
  return false, ("cherry-pick of %s could not be committed: %s"):format(sha:sub(1, 9), text)
end

---Cherry-pick `sha` onto the worktree's HEAD.
---@param wt string
---@param prefix string
---@param sha string
---@param areas table<string, boolean>
---@param notes string[]
---@return boolean ok
---@return string|nil err
local function pick(wt, prefix, sha, areas, notes)
  local _, _, code = run(wt, { "cherry-pick", sha })
  if code == 0 then
    return true
  end
  for _ = 1, 8 do
    local unmerged = git(wt, { "diff", "--name-only", "--diff-filter=U" }) or ""
    if unmerged == "" then
      return finish_pick(wt, prefix, sha, areas, notes)
    end
    local bad, detail = solve_conflicts(wt, prefix, areas, "theirs")
    if bad then
      run(wt, { "cherry-pick", "--abort" })
      return false,
        ("conflict in %s (%snot a generated file; solve it and push again)"):format(
          bad,
          detail and (detail .. "; ") or ""
        )
    end
    local _, _, c = run(wt, { "cherry-pick", "--continue" })
    if c == 0 then
      return true
    end
    if (git(wt, { "diff", "--name-only", "--diff-filter=U" }) or "") == "" then
      return finish_pick(wt, prefix, sha, areas, notes, true)
    end
  end
  run(wt, { "cherry-pick", "--abort" })
  return false, "cherry-pick of " .. sha:sub(1, 9) .. " did not settle"
end

---Render the index of the areas the commits touch and bring their `Backlog/README.md` in order; commit what changed.
---@param wt string
---@param prefix string
---@param base string  the remote branch the commits sit on
---@param areas table<string, boolean>
---@return string|nil err
local function refresh_index(wt, prefix, base, areas)
  local root = vault_in(wt, prefix)
  local names = git(wt, { "diff", "--name-only", base, "HEAD" }) or ""
  for _, f in ipairs(lines_of(names)) do
    local area = rel_of(prefix, f):match("^([^/]+)/")
    if area and vault.has_area(root, area) then
      areas[area] = true
    end
  end
  local paths = {}
  for area in pairs(areas) do
    if vault.has_area(root, area) then
      local ok, err = index.write_area(area, { root = root })
      if not ok then
        return ("index of %s: %s"):format(area, tostring(err))
      end
      paths[#paths + 1] = prefix .. area .. "/ROADMAP/TASKS.md"
      -- git's `union` keeps the lines of both sides, so also both headings of a section, and says nothing
      local readme = vault.backlog_readme(root, area)
      local text = fsio.is_file(readme) and fsio.read(readme)
      local tidy = text and require("tasks_nvim.mutate").readme_tidy(text)
      if tidy and tidy ~= text then
        local wrote, werr = fsio.write_atomic(readme, tidy)
        if not wrote then
          return ("Backlog/README.md of %s: %s"):format(area, tostring(werr))
        end
        paths[#paths + 1] = prefix .. area .. "/Backlog/README.md"
      end
    end
  end
  table.sort(paths)
  local changed = {}
  for _, p in ipairs(paths) do
    if run(wt, { "status", "--porcelain", "--", p }) ~= "" then
      changed[#changed + 1] = p
    end
  end
  if #changed == 0 then
    return nil
  end
  local _, aerr = git(wt, vim.list_extend({ "add", "--" }, changed))
  if aerr then
    return aerr
  end
  local _, cerr =
    git(wt, vim.list_extend({ "commit", "-q", "-m", "tasks: refresh index", "--" }, changed))
  return cerr
end

local RETRY = {
  "rejected",
  "non%-fast%-forward",
  "fetch first",
  "failed to update ref",
  "cannot lock ref",
  "stale info",
  -- a pre-push hook that guards against a dropped commit sees the moved remote before git does and says so in its own
  -- words ("refs/heads/main on the remote (<sha>) is not an ancestor of HEAD")
  "on the remote %(%x+%) is not an ancestor of",
}

---@param err string
---@return boolean
local function retryable(err)
  local low = err:lower()
  for _, p in ipairs(RETRY) do
    if low:find(p) then
      return true
    end
  end
  return false
end

---What `git fetch` says when another session writes the ref at that moment; the wording depends on git's version.
local LOCKED = {
  "cannot lock ref",
  "fetching ref %S+ failed",
  "%.lock': file exists",
}

---Fetch `branch`. The remote-tracking ref belongs to the whole clone: a fetch or push of another session may hold its
---lock, or have moved it in between. That is over a moment later, so it is tried again.
---@param dir string
---@param remote string
---@param branch string
---@param o { attempts?: integer, pause_ms?: integer }
---@return string|nil err
local function fetch(dir, remote, branch, o)
  local tries = o.attempts or M.ATTEMPTS
  for t = 1, tries do
    local _, err = git(dir, { "fetch", "-q", remote, branch })
    if not err then
      return nil
    end
    local low, locked = err:lower(), false
    for _, p in ipairs(LOCKED) do
      locked = locked or low:find(p) ~= nil
    end
    if t >= tries or not locked then
      return err
    end
    vim.uv.sleep(o.pause_ms or M.PAUSE_MS)
  end
end

---Rebase `top` onto `remote_ref` without the commits in `gone`, whose changes are there already. Replaying one is no
---no-op when the push changed what it brought: `merge=union` then adds the lines of the Backlog index a second time,
---without a conflict, and leaves a local commit that the next push would send again.
---@param top string
---@param remote_ref string
---@param gone string[]  full SHAs
---@return string out
---@return string err
---@return integer code
local function rebase_without(top, remote_ref, gone)
  if #gone == 0 then
    return run(top, { "rebase", "--autostash", remote_ref })
  end
  -- git hands the todo list to this through its shell: each of these commits is marked `drop`
  local edit = { "sed -i.bak" }
  for _, sha in ipairs(gone) do
    local short = sha:sub(1, 12)
    edit[#edit + 1] = ("-e 's/^pick %s/drop %s/'"):format(short, short)
  end
  return run(top, {
    "-c",
    "core.abbrev=12",
    "-c",
    "rebase.abbreviateCommands=false",
    "rebase",
    "-i",
    "--no-autosquash",
    "--empty=drop",
    "--autostash",
    remote_ref,
  }, { GIT_SEQUENCE_EDITOR = table.concat(edit, " ") })
end

---After the push: the shared checkout onto `remote_ref`, the files of other sessions left as they are.
---@param top string
---@param prefix string
---@param remote_ref string
---@param notes string[]
---@param gone string[]  local commits the remote has: they are not replayed
---@return string sync
local function sync_checkout(top, prefix, remote_ref, notes, gone)
  if run(top, { "symbolic-ref", "-q", "--short", "HEAD" }) == "" then
    return "skipped (detached HEAD)"
  end
  local stash_before = run(top, { "rev-parse", "-q", "--verify", "refs/stash" })
  local _, err, code = rebase_without(top, remote_ref, gone)
  -- A commit that stayed local (another author's, a skipped one) can conflict in a generated file when it is
  -- replayed: solved as in the push, the commit that ends up empty is skipped.
  for _ = 1, 30 do
    if code == 0 or run(top, { "rev-parse", "-q", "--verify", "REBASE_HEAD" }) == "" then
      break
    end
    if solve_conflicts(top, prefix, {}, "ours") then
      break
    end
    _, err, code = run(top, { "rebase", "--continue" })
    if code ~= 0 and (git(top, { "diff", "--name-only", "--diff-filter=U" }) or "") == "" then
      _, err, code = run(top, { "rebase", "--skip" })
    end
  end
  local stash_after = run(top, { "rev-parse", "-q", "--verify", "refs/stash" })
  local root = vault_in(top, prefix)
  local unmerged = lines_of(run(top, { "diff", "--name-only", "--diff-filter=U" }))
  if #unmerged > 0 then
    local rest = {}
    for _, f in ipairs(unmerged) do
      local rel = rel_of(prefix, f)
      if
        generated_kind(rel) == "index" and index.write_area(rel:match("^([^/]+)/"), { root = root })
      then
        -- the tree keeps the rendered file as an uncommitted change, as it had before
        run(top, { "add", "--", f })
        run(top, { "reset", "-q", "--", f })
      else
        rest[#rest + 1] = f
      end
    end
    if #rest > 0 then
      if run(top, { "rev-parse", "-q", "--verify", "REBASE_HEAD" }) ~= "" then
        run(top, { "rebase", "--abort" })
      end
      return "failed: conflict in " .. table.concat(rest, ", ")
    end
  elseif code ~= 0 then
    run(top, { "rebase", "--abort" })
    return "failed: " .. (err ~= "" and err or "rebase")
  end
  if stash_after ~= "" and stash_after ~= stash_before then
    -- git left the autostash behind (it could not apply it cleanly): drop it only when its files are in the tree
    local plain = {}
    local files, _, listed = run(top, { "stash", "show", "--name-only", "stash@{0}" })
    for _, f in ipairs(lines_of(files)) do
      if not generated_kind(rel_of(prefix, f)) then
        plain[#plain + 1] = f
      end
    end
    local same = listed == 0
    if same and #plain > 0 then
      local _, _, dc = run(top, vim.list_extend({ "diff", "--quiet", "stash@{0}", "--" }, plain))
      same = dc == 0
    end
    if same then
      run(top, { "stash", "drop", "-q" })
    else
      notes[#notes + 1] =
        "the autostash differs from the tree and stays: git stash show -p stash@{0}"
    end
  end
  return "synced"
end

---The patch id of each commit without the generated files of the vault (`git diff-tree -p | git patch-id`). A commit
---that changes nothing else has none, nor has a merge or one with a binary file (its patch does not say what changed).
---@param top string
---@param prefix string
---@param shas string[]
---@return table<string, string> ids  sha -> patch id
local function content_ids(top, prefix, shas)
  local ids = {}
  if #shas == 0 then
    return ids
  end
  ---@param args string[]
  ---@param stdin string
  ---@return string
  local function pipe(args, stdin)
    local res = vim
      .system(git_cmd.cmd(vim.list_extend({ "-C", top }, args)), { text = true, stdin = stdin })
      :wait()
    return proc.code(res) == 0 and res.stdout or ""
  end
  local own = {
    "--",
    ".",
    (":(top,exclude,glob)%s*/ROADMAP/TASKS.md"):format(prefix),
    (":(top,exclude,glob)%s*/Backlog/README.md"):format(prefix),
    (":(top,exclude,glob)%s_Telemetry/history/*.jsonl"):format(prefix),
  }
  local stdin = table.concat(shas, "\n") .. "\n"
  local binary, cur = {}, nil
  local stat =
    pipe(vim.list_extend({ "diff-tree", "--stdin", "-r", "--no-renames", "--numstat" }, own), stdin)
  for _, line in ipairs(lines_of(stat)) do
    if line:match("^%x+$") then
      cur = line
    elseif cur and line:match("^%-\t%-\t") then
      binary[cur] = true
    end
  end
  local patches =
    pipe(vim.list_extend({ "diff-tree", "--stdin", "-r", "--no-renames", "-p" }, own), stdin)
  for _, line in ipairs(lines_of(pipe({ "patch-id", "--stable" }, patches))) do
    local id, sha = line:match("^(%x+) (%x+)$")
    if id and not binary[sha] then
      ids[sha] = id
    end
  end
  return ids
end

---Which of the local commits `shas` `remote_ref` has already apart from the generated files. `git cherry` compares the
---whole patch, but a push renders `TASKS.md` anew, so the commit on the remote often differs from its local original
---in that file only.
---@param top string
---@param prefix string
---@param remote_ref string
---@param shas string[]
---@return table<string, boolean> landed
local function landed_content(top, prefix, remote_ref, shas)
  local landed = {}
  local ids = content_ids(top, prefix, shas)
  if next(ids) == nil then
    return landed
  end
  local args = { "rev-list", "--no-merges", remote_ref }
  for _, s in ipairs(shas) do
    args[#args + 1] = "^" .. s
  end
  local there = {}
  for _, id in pairs(content_ids(top, prefix, lines_of(run(top, args)))) do
    there[id] = true
  end
  for sha, id in pairs(ids) do
    landed[sha] = there[id]
  end
  return landed
end

---The commits `tasks push` without a sha takes: every local commit (no merges) not on `remote_ref` whose author is
---the repository's `user.email`, oldest first, minus those whose patch the remote already has (the local original of
---a commit an earlier push cherry-picked: `git cherry`, or the same apart from the generated files). The others are
---named in `left_out`.
---@param top string
---@param remote_ref string
---@param prefix? string  the vault's folder in the repository (`rev-parse --show-prefix`)
---@return string[] shas
---@return { sha: string, why: string }[] left_out
function M.own_commits(top, remote_ref, prefix)
  local me = (run(top, { "config", "user.email" })):lower()
  local landed = {}
  for line in (run(top, { "cherry", remote_ref, "HEAD" }) .. "\n"):gmatch("([^\n]*)\n") do
    local sha = line:match("^%- (%x+)")
    if sha then
      landed[sha] = true
    end
  end
  local shas, left_out = {}, {}
  local log =
    run(top, { "log", "--reverse", "--no-merges", "--format=%H%x09%ae", remote_ref .. "..HEAD" })
  for _, line in ipairs(lines_of(log)) do
    local sha, author = line:match("^(%x+)\t(.*)$")
    if sha and landed[sha] then
      left_out[#left_out + 1] = { sha = sha, why = "its patch is on " .. remote_ref .. " already" }
    elseif sha and me ~= "" and author:lower() ~= me then
      left_out[#left_out + 1] = { sha = sha, why = "another author (push it by its sha)" }
    elseif sha then
      shas[#shas + 1] = sha
    end
  end
  local there = landed_content(top, prefix or "", remote_ref, shas)
  shas = vim.tbl_filter(function(sha)
    if there[sha] then
      left_out[#left_out + 1] = { sha = sha, why = "its patch is on " .. remote_ref .. " already" }
    end
    return not there[sha]
  end, shas)
  return shas, left_out
end

---The commits a push of the named `shas` takes, oldest first: the named ones in the order of history, plus, with
---`with_parents`, every commit they build on that `remote_ref` has neither as an ancestor nor by patch (`git
---cherry`: the local original of a commit an earlier push cherry-picked; also when only the generated files differ,
---because that push rendered them anew). Without `with_parents` such a predecessor
---is an error that names it: a pick of the named commit alone would miss its changes (a conflict, or worse, a push
---without them), and taking it along unasked could send another session's commit.
---@param top string
---@param remote_ref string
---@param shas string[]  full SHAs
---@param with_parents boolean
---@param prefix? string  the vault's folder in the repository (`rev-parse --show-prefix`)
---@return string[]|nil list
---@return string|nil err
---@return string[]|nil taken  the predecessors taken along (`<sha> <author>: <subject>`)
function M.chain(top, remote_ref, shas, with_parents, prefix)
  local named, landed = {}, {}
  for _, s in ipairs(shas) do
    named[s] = true
    for line in (run(top, { "cherry", remote_ref, s }) .. "\n"):gmatch("([^\n]*)\n") do
      local sha = line:match("^%- (%x+)")
      if sha then
        landed[sha] = true
      end
    end
  end
  local args = { "rev-list", "--reverse", "--topo-order", "^" .. remote_ref }
  vim.list_extend(args, shas)
  local out, err = git(top, args)
  if not out then
    return nil, err
  end
  local ahead = lines_of(out)
  local open = vim.tbl_filter(function(sha)
    return not named[sha] and not landed[sha]
  end, ahead)
  for sha in pairs(landed_content(top, prefix or "", remote_ref, open)) do
    landed[sha] = true
  end
  local list, missing, all = {}, {}, {}
  for _, sha in ipairs(ahead) do
    if named[sha] or not landed[sha] then
      all[#all + 1] = sha:sub(1, 9)
    end
    if named[sha] then
      list[#list + 1] = sha
    elseif not landed[sha] then
      missing[#missing + 1] = sha
      if with_parents then
        list[#list + 1] = sha
      end
    end
  end
  local lines = {}
  for _, sha in ipairs(missing) do
    lines[#lines + 1] = run(top, { "log", "-1", "--format=%h %an: %s", sha })
  end
  if #missing == 0 or with_parents then
    -- a named commit that is on the remote already is not in rev-list: it stays out (nothing to push)
    return list, nil, lines
  end
  for i, l in ipairs(lines) do
    lines[i] = "  " .. l
  end
  return nil,
    ("the named commit(s) build on %d commit(s) that %s does not have:\n%s\npush them together (oldest first): tasks push %s\nor take them along: --with-parents"):format(
      #missing,
      remote_ref,
      table.concat(lines, "\n"),
      table.concat(all, " ")
    )
end

---The main checkout of the clone `top` belongs to: the folder that holds the common git directory (`.git`), also
---when `top` is a linked worktree somewhere else (a scratch folder the pre-push gate does not trust). A clone whose
---git directory is not called `.git` (bare, `--separate-git-dir`) keeps `top`.
---@param top string
---@return string
function M.main_checkout(top)
  local common = git(top, { "rev-parse", "--path-format=absolute", "--git-common-dir" })
  if common and vim.fs.basename(common) == ".git" then
    return fsio.norm(vim.fs.dirname(fsio.norm(common)))
  end
  return top
end

---How often removing the throwaway worktree is tried (a file another program holds open on Windows is often free
---again a moment later).
M.REMOVE_TRIES = 4

---Milliseconds between two tries.
M.REMOVE_PAUSE_MS = 400

---Seconds a throwaway worktree of an earlier push must have been left alone before `sweep` takes it away: a push
---that is still running resets its worktree on every attempt, so an older one belongs to no running push.
M.SWEEP_MIN_AGE_S = 1800

---One try at removing a worktree (kept apart so a spec can make it fail).
---@param top string
---@param wt string
---@param force boolean
---@return boolean ok
function M._remove_once(top, wt, force)
  local args = { "worktree", "remove" }
  if force then
    args[#args + 1] = "--force"
  end
  args[#args + 1] = wt
  local _, _, rc = run(top, args)
  return rc == 0
end

---Remove a worktree, trying again a few times.
---@param top string
---@param wt string
---@param force boolean
---@param tries? integer
---@param pause_ms? integer
---@return boolean ok
local function remove_worktree(top, wt, force, tries, pause_ms)
  for t = 1, tries or M.REMOVE_TRIES do
    if M._remove_once(top, wt, force) then
      return true
    end
    if not vim.uv.fs_stat(wt) then
      return true
    end
    if t < (tries or M.REMOVE_TRIES) then
      vim.uv.sleep(pause_ms or M.REMOVE_PAUSE_MS)
    end
  end
  return false
end

---The newest modification time (seconds) of the paths that exist.
---@param paths string[]
---@return integer
local function newest_mtime(paths)
  local t = 0
  for _, p in ipairs(paths) do
    local st = vim.uv.fs_stat(p)
    if st and st.mtime.sec > t then
      t = st.mtime.sec
    end
  end
  return t
end

---Take away throwaway worktrees an earlier push left behind next to the main checkout `home`
---(`.tasks-push-<name of home>-<hex>`), but only those that are safe to lose: no changes in the tree, no lock (also
---no `git worktree lock`), no cherry-pick or rebase going on, left alone for `min_age_s` seconds, and every commit on them already on
---`remote_ref` (by patch, `git cherry`). Each removal is a plain `git worktree remove`, never `--force`.
---@param top string
---@param home string
---@param remote_ref string
---@param o? { min_age_s?: integer, keep?: string, now?: integer, tries?: integer, pause_ms?: integer }
---@return string[] removed
---@return { path: string, why: string }[] kept
function M.sweep(top, home, remote_ref, o)
  o = o or {}
  local removed, kept = {}, {}
  local listing = git(top, { "worktree", "list", "--porcelain" })
  if not listing then
    return removed, kept
  end
  local parent = vim.fs.dirname(home):lower()
  local want = ".tasks-push-" .. vim.fs.basename(home):lower() .. "-"
  local keep = o.keep and fsio.norm(o.keep):lower()
  local now = o.now or os.time()
  local min_age = o.min_age_s or M.SWEEP_MIN_AGE_S
  for line in (listing .. "\n"):gmatch("([^\n]*)\n") do
    local path = line:match("^worktree (.+)$")
    if path then
      path = fsio.norm(path)
      local low = path:lower()
      local base = vim.fs.basename(low)
      local why
      if
        vim.fs.dirname(low) == parent
        and base:sub(1, #want) == want
        and base:sub(#want + 1):match("^%x+$")
        and low ~= keep
      then
        if not vim.uv.fs_stat(path) then
          why = nil -- gone already: `worktree prune` drops its entry
        else
          local gd = git(path, { "rev-parse", "--path-format=absolute", "--git-dir" })
          gd = gd and fsio.norm(gd)
          -- the age is read before `git status`, which may write the index anew
          local touched = gd and newest_mtime({ path, gd, gd .. "/HEAD", gd .. "/index" }) or now
          if not gd then
            why = "no git directory"
          elseif now - touched < min_age then
            why = "too young (a push may still be running)"
          elseif
            vim.uv.fs_stat(gd .. "/index.lock")
            or vim.uv.fs_stat(gd .. "/locked")
            or vim.uv.fs_stat(gd .. "/CHERRY_PICK_HEAD")
            or vim.uv.fs_stat(gd .. "/rebase-merge")
            or vim.uv.fs_stat(gd .. "/rebase-apply")
          then
            why = "a lock, cherry-pick or rebase is going on"
          elseif git(path, { "status", "--porcelain" }) ~= "" then
            why = "has changes"
          else
            local cherry = git(path, { "cherry", remote_ref, "HEAD" })
            if cherry == nil then
              why = "cannot compare with " .. remote_ref
            elseif cherry:find("^%+") or cherry:find("\n%+") then
              why = "has commits that are not on " .. remote_ref
            elseif remove_worktree(top, path, false, o.tries, o.pause_ms) then
              removed[#removed + 1] = path
            else
              why = "could not be removed"
            end
          end
        end
        if why then
          kept[#kept + 1] = { path = path, why = why }
        end
      end
    end
  end
  run(top, { "worktree", "prune" })
  return removed, kept
end

---Whether `top` is a linked worktree of its clone. Its main checkout is the one other sessions work in.
---@param top string
---@return boolean
local function is_linked(top)
  local dir = git(top, { "rev-parse", "--path-format=absolute", "--git-dir" })
  local common = git(top, { "rev-parse", "--path-format=absolute", "--git-common-dir" })
  return dir ~= nil and common ~= nil and fsio.norm(dir):lower() ~= fsio.norm(common):lower()
end

---Push local commits of the vault's repository to `origin/main` from a throwaway worktree.
---`sync`: `false` leaves the checkout as it is, `"linked"` brings it to the remote only when it is a linked worktree
---(the main checkout holds the uncommitted files of other sessions), else it is always brought there.
---@param o? { root?: string, shas?: string[], attempts?: integer, remote?: string, branch?: string, sync?: boolean|"linked", pause_ms?: integer, dry_run?: boolean, with_parents?: boolean }
---@return Tasks.PushResult|nil
---@return string|nil err
function M.push(o)
  o = o or {}
  local root, rerr = vault.root(o)
  if not root then
    return nil, rerr
  end
  local top, terr = git(root, { "rev-parse", "--show-toplevel" })
  if not top then
    return nil, terr
  end
  top = fsio.norm(top)
  local prefix = git(root, { "rev-parse", "--show-prefix" }) or ""
  local remote, branch = o.remote or "origin", o.branch or "main"
  local remote_ref = remote .. "/" .. branch
  local ferr = fetch(top, remote, branch, o)
  if ferr then
    return nil, ferr
  end
  local list, left_out, along = {}, {}, {}
  local named = o.shas ~= nil and #o.shas > 0
  if named then
    for _, s in ipairs(o.shas) do
      local full, e = git(top, { "rev-parse", "--verify", s .. "^{commit}" })
      if not full then
        return nil, e
      end
      list[#list + 1] = full
    end
    local chain, cerr, taken = M.chain(top, remote_ref, list, o.with_parents == true, prefix)
    if not chain then
      return nil, cerr
    end
    list = chain
    for _, t in ipairs(taken or {}) do
      along[#along + 1] = "took along (--with-parents): " .. t
    end
  else
    list, left_out = M.own_commits(top, remote_ref, prefix)
  end
  local todo = {}
  for _, s in ipairs(list) do
    local _, _, c = run(top, { "merge-base", "--is-ancestor", s, remote_ref })
    if c ~= 0 then
      todo[#todo + 1] = s
    end
  end
  ---@type Tasks.PushResult
  local res = {
    pushed = {},
    picked = todo,
    attempt = 0,
    notes = vim.deepcopy(along),
    sync = "skipped",
    left_out = left_out,
    skipped = {},
  }
  if #todo == 0 or o.dry_run then
    return res
  end

  -- next to the repository, not in the temp folder: the pre-push gate runs the project's own specs and only does
  -- that in a folder it trusts (`TESTING_TRUST_ROOTS` lists the folder that holds the checkouts)
  -- (next to the clone's main checkout, not next to a linked worktree that may sit in a scratch folder)
  local home = M.main_checkout(top)
  local wt = ("%s/.tasks-push-%s-%x"):format(
    vim.fs.dirname(home),
    vim.fs.basename(home),
    vim.uv.hrtime() % 0xffffff
  )
  local _, werr = git(top, { "worktree", "add", "-q", "--detach", wt, remote_ref })
  if werr then
    return nil, werr
  end
  local fail
  for attempt = 1, o.attempts or M.ATTEMPTS do
    res.attempt = attempt
    fail = nil
    local e = fetch(wt, remote, branch, o)
    if e then
      fail = e
      break
    end
    run(wt, { "cherry-pick", "--abort" })
    git(wt, { "reset", "-q", "--hard", remote_ref })
    local areas, bad, notes = {}, nil, {}
    res.skipped = {}
    for _, s in ipairs(todo) do
      local ok, perr = pick(wt, prefix, s, areas, notes)
      if not ok and named then
        -- the commits you named go out together or not at all
        bad = perr
        break
      elseif not ok then
        -- without names, one commit that cannot be picked (another session's, a conflict) does not hold up the rest
        res.skipped[#res.skipped + 1] = { sha = s, why = tostring(perr) }
      end
    end
    if bad then
      fail = bad
      break
    end
    if #res.skipped == #todo then
      local whys = {}
      for _, sk in ipairs(res.skipped) do
        whys[#whys + 1] = sk.why
      end
      fail = "no commit could be picked: " .. table.concat(whys, "; ")
      break
    end
    res.notes = vim.list_extend(vim.deepcopy(along), notes)
    local ierr = refresh_index(wt, prefix, remote_ref, areas)
    if ierr then
      fail = ierr
      break
    end
    -- the list before the push: the push itself moves `remote_ref`
    local going = lines_of(run(wt, { "rev-list", "--reverse", remote_ref .. "..HEAD" }))
    if #going == 0 then
      -- every pick was skipped: the remote has all of it already
      res.head = run(wt, { "rev-parse", "HEAD" })
      res.notes[#res.notes + 1] = "nothing new landed: "
        .. res.head:sub(1, 9)
        .. " is already on "
        .. remote_ref
      break
    end
    local pout, perr, pcode = run(wt, { "push", remote, "HEAD:" .. branch })
    if pcode == 0 then
      res.head = run(wt, { "rev-parse", "HEAD" })
      fetch(wt, remote, branch, o)
      local _, _, anc = run(wt, { "merge-base", "--is-ancestor", res.head, remote_ref })
      if anc ~= 0 then
        fail = "git push said ok, but " .. res.head:sub(1, 9) .. " is not on " .. remote_ref
        break
      end
      res.pushed = going
      break
    end
    if not retryable(perr) then
      -- what the hook said on stdout is part of the reason (git hands it to its own stdout, not stderr, on some builds)
      fail = (pout ~= "" and perr ~= "") and (pout .. "\n" .. perr) or (pout ~= "" and pout or perr)
      break
    end
    fail = ("the remote kept moving: %d attempt(s) rejected"):format(attempt)
    vim.uv.sleep(o.pause_ms or M.PAUSE_MS)
  end

  if not remove_worktree(top, wt, true) then
    res.leftover = wt
  end
  run(top, { "worktree", "prune" })
  -- what earlier pushes could not remove is taken away now, as far as it is safe (`M.sweep`)
  local swept, kept = M.sweep(top, home, remote_ref, { keep = wt })
  res.swept = swept
  for _, k in ipairs(kept) do
    -- a young one belongs to a push that is running right now: nothing to say about it
    if not k.why:find("^too young") then
      res.notes[#res.notes + 1] = ("left in place: %s (%s)"):format(k.path, k.why)
    end
  end
  if fail then
    return nil, fail .. (res.leftover and (" (worktree left at " .. wt .. ")") or "")
  end
  if o.sync == "linked" and not is_linked(top) then
    res.sync = "skipped (the main checkout is shared and stays as it is)"
  elseif o.sync ~= false then
    fetch(top, remote, branch, o)
    -- what this push carried, and the local originals of earlier pushes: the remote has their changes
    local skipped, gone = {}, {}
    for _, sk in ipairs(res.skipped) do
      skipped[sk.sha] = true
    end
    for _, sha in ipairs(todo) do
      if not skipped[sha] then
        gone[#gone + 1] = sha
      end
    end
    for _, l in ipairs(left_out) do
      if l.why:find("^its patch is on ") then
        gone[#gone + 1] = l.sha
      end
    end
    res.sync = sync_checkout(top, prefix, remote_ref, res.notes, gone)
    if #res.skipped > 0 and res.sync:find("^failed: conflict in ") then
      -- the commit that could not be picked cannot be rebased either: the push did its job, the checkout stays as it
      -- was (the rebase was aborted) and keeps the skipped commit for a rebase by hand
      res.sync = ("skipped (the skipped commit conflicts with %s in %s: rebase it by hand)"):format(
        remote_ref,
        res.sync:sub(#"failed: conflict in " + 1)
      )
    end
  end
  return res
end

return M
