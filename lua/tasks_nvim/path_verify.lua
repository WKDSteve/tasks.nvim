---@module 'tasks_nvim.path_verify'
---@brief `path <id> --verify`: run the commands that prove the `{check}` points of a learning path.
---@description
--- The command of a point is the first code span of the note line that starts with `Prüfung:` (or `Check:`). It runs
--- in bash (Git Bash on Windows), and only an exit status of 0 counts. Nothing is ticked without `--write`.
---
--- The command comes from a file of the vault and runs with the rights of the caller, so: without `--yes` or
--- `--point` nothing runs and the commands are only printed, a `{safety}` point is never run, a point with a machine mark
--- that cannot be read is never run, and on the workstation (or a machine whose role is unclear) nothing runs without
--- `--on-workstation`, and then only what the workstation may run.

local lernbaum = require("tasks_nvim.lernbaum")

local M = {}

---Longest one command may run.
M.TIMEOUT_MS = 30000

---The command of a note, nil without a `Prüfung:`/`Check:` line that holds a code span.
---@param note? string
---@return string|nil
function M.command_of(note)
  for line in ((note or "") .. "\n"):gmatch("(.-)\n") do
    local rest = line:match("^%s*%*?%*?Prüfung%*?%*?:%*?%*?(.*)$")
      or line:match("^%s*%*?%*?Check%*?%*?:%*?%*?(.*)$")
    if rest then
      -- a span of two backticks may hold one
      local cmd = rest:match("``%s*(.-)%s*``") or rest:match("`([^`]+)`")
      if cmd and cmd:match("%S") then
        return cmd
      end
    end
  end
  return nil
end

---The bash to run a command with: the one of Git on Windows (the `bash` on PATH there is often WSL's).
---@return string|nil
function M.bash()
  if vim.fn.has("win32") ~= 1 then
    local found = vim.fn.exepath("bash")
    return found ~= "" and found or nil
  end
  local git = vim.fn.exepath("git")
  if git == "" then
    return nil
  end
  local dir = vim.fs.dirname(vim.fs.normalize(git))
  for _ = 1, 3 do
    local found = dir .. "/bin/bash.exe"
    if vim.uv.fs_stat(found) then
      return found
    end
    dir = vim.fs.dirname(dir)
  end
  return nil
end

---The machine role to check against, or nil and why it cannot be told.
---@param env? fun(name: string): string|nil
---@return string|nil role
---@return string|nil why
function M.role(env)
  env = env or os.getenv
  local raw = env("NVIM_MACHINE_ROLE") or ""
  local role = lernbaum.machine_of_role(raw)
  if not role then
    return nil, ("NVIM_MACHINE_ROLE '%s' is no machine"):format(raw)
  end
  -- an unset role on a managed work machine says nothing (`MASCHINE-01`)
  if
    raw == ""
    and (env("USERDOMAIN") == "AzureAD" or (env("COMPUTERNAME") or ""):upper():match("^TRI%-"))
  then
    return nil, "NVIM_MACHINE_ROLE is not set on what looks like the workstation"
  end
  return role
end

---Run one command; true for exit status 0, else false and why.
---@param bash string
---@param cmd string
---@param cwd string
---@return boolean ok
---@return string|nil why
function M.run(bash, cmd, cwd)
  -- the command goes in over stdin: an argument is rewritten on its way into MSYS. The runner of lib.nvim ends the
  -- whole process tree at the time limit
  local res = require("lib.nvim.cross.run_argv").run_blocking_result(
    { bash, "--noprofile", "--norc", "-s" },
    cmd .. "\n",
    { cwd = cwd, timeout_ms = M.TIMEOUT_MS, max_output_bytes = 4 * 1024 * 1024 }
  )
  if res.ok then
    return true
  end
  if res.timed_out then
    return false, ("no end after %g s"):format(M.TIMEOUT_MS / 1000)
  end
  return false, "exit " .. res.code
end

---Why a point must not be run by itself, nil when nothing speaks against it. A mark that was not read (another
---spelling, one in the reason) stays in the label or reason and counts as if it were there.
---@param node Tasks.LernNode
---@return string|nil
function M.blocked(node)
  local n = node
  while n do
    local text = (n.label .. " " .. (n.reason or "")):lower()
    if n.safety or text:find("{%s*safety") then
      return "{safety}: do it by hand"
    end
    if (n.machine_raw and not n.machine) or text:find("{%s*machine%s*=") then
      return "a {machine=} mark cannot be read"
    end
    n = n.parent
  end
  return nil
end

local function one_line(s)
  return (s:gsub("%c", " "))
end

---The `{check}` points to run: the open ones, or only `ref`.
---@param tree Tasks.LernTree
---@param ref? string
---@return { ref: string, node: Tasks.LernNode, cmd: string|nil }[]|nil
---@return string|nil err
function M.points(tree, ref)
  local only = nil
  if ref then
    only = lernbaum.node(tree, ref)
    if not only then
      return nil, "no such learning point: " .. ref
    end
    if not only.check then
      return nil, "the point carries no {check} mark"
    end
  end
  local out = {}
  for i, node in ipairs(tree.nodes) do
    if node.check and (only == node or (not only and node.state == "open")) then
      out[#out + 1] = { ref = node.key or ("#" .. i), node = node, cmd = M.command_of(node.note) }
    end
  end
  return out
end

---`path <id> --verify [--yes|--point=<key>] [--cwd=<dir>] [--write] [--dry-run] [--on-workstation]`. Exit 0 when every
---command that ran succeeded and none is missing, 1 otherwise (also when only printed for want of `--yes`), 2 for a
---wrong call.
---@param ctx table
---@return integer
function M.command(ctx)
  local args, eo = ctx.args, ctx.eo
  local opt = args.opt
  local id = args.pos[1]
  if not id or #args.pos > 1 or opt.schedule or opt.format or opt.machine then
    ctx.warn(
      "error: usage: path <area>/<slug> --verify [--yes] [--point=<key>] [--cwd=<dir>] [--write] [--dry-run] [--on-workstation]"
    )
    return 2
  end
  local role, why = M.role()
  -- running is a deliberate step: all of it with --yes, one point by naming it
  local dry = opt["dry-run"] == true or not (opt.yes or opt.point)
  if (role == nil or role == "workstation") and not (opt["on-workstation"] or dry) then
    ctx.warn(
      ("error: %s: nothing is run without --on-workstation"):format(
        why or "this is the workstation"
      )
    )
    return 2
  end
  local cwd = opt.cwd and vim.fs.normalize(tostring(opt.cwd)) or vim.uv.cwd()
  if vim.fn.isdirectory(cwd) ~= 1 then
    ctx.warn("error: --cwd is no directory: " .. tostring(cwd))
    return 2
  end
  local paths = require("tasks_nvim.paths")
  local tree = paths.tree_of(id, { root = eo.root })
  if not tree then
    ctx.warn("error: no open path or task with learning points: " .. id)
    return 1
  end
  local points, perr = M.points(tree, opt.point and tostring(opt.point) or nil)
  if not points then
    ctx.warn("error: " .. tostring(perr))
    return 1
  end
  if #points == 0 then
    ctx.say("verify\tno open point carries {check}")
    return 0
  end
  local bash = M.bash() or ""
  if bash == "" and not dry then
    ctx.warn("error: no bash found (Git Bash on Windows)")
    return 1
  end
  local failed = 0
  for _, p in ipairs(points) do
    local function say(state, extra)
      ctx.say(("%s\t%s#%s\t%s"):format(state, id, (p.ref:gsub("^#", "")), extra or ""))
    end
    local blocked = M.blocked(p.node)
    if blocked then
      say("skipped", blocked)
    elseif not lernbaum.on_machine(p.node, role or "workstation") then
      say("skipped", "for " .. table.concat(p.node.machine_eff, ","))
    elseif not p.cmd then
      failed = failed + 1
      say("missing", "no `Prüfung:` line with a command in the note")
    elseif dry then
      say("would-run", one_line(p.cmd))
    else
      say("run", one_line(p.cmd))
      local ok, rwhy = M.run(bash, p.cmd, cwd)
      if not ok then
        failed = failed + 1
        say("open", rwhy)
      else
        say("passed")
        if opt.write and p.node.state == "open" then
          local point = { ref = p.ref, node = p.node, cmd = p.cmd }
          local werr = M.tick(id, point, eo)
          if werr then
            failed = failed + 1
            say("not-written", werr)
          else
            say("ticked")
          end
        end
      end
    end
  end
  if dry and not opt["dry-run"] then
    ctx.say(
      "verify\tnothing was run: read the commands, then add --yes (or name one with --point=<key>)"
    )
    return 1
  end
  return failed == 0 and 0 or 1
end

---Tick the point off and keep the proof in its note: date and command as the result of an exercise, else a line.
---@param id string
---@param p { ref: string, node: Tasks.LernNode, cmd: string }
---@param eo { root?: string, today?: string }
---@return string|nil err
function M.tick(id, p, eo)
  local paths = require("tasks_nvim.paths")
  -- the file may have changed while the command ran: the same point must still ask for the same command
  local tree = paths.tree_of(id, { root = eo.root })
  local node = tree and lernbaum.node(tree, p.ref)
  if not node or node.label ~= p.node.label or M.command_of(node.note) ~= p.cmd then
    return "the point changed while the command ran"
  end
  local today = eo.today or os.date("%Y-%m-%d")
  local span = p.cmd:find("`", 1, true) and ("`` " .. p.cmd .. " ``") or ("`" .. p.cmd .. "`")
  local proof = ("%s: %s Exit 0"):format(today, span)
  local exercise = require("tasks_nvim.exercise")
  local opts = { root = eo.root, today = eo.today }
  if exercise.has_block(node.note) then
    opts.result = proof
  else
    opts.note = (node.note or "") .. "\nNachweis " .. proof
  end
  local res, err = paths.point(id, p.ref, "learned", nil, opts)
  if not res then
    return tostring(err)
  end
  return nil
end

return M
