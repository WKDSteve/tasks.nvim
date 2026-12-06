-- TESTS/tasks_claim_shown_spec.lua -- a claim lives only in `.claims/` (`claim` writes no task file), and the commands
-- that show tasks read it: `list` shows a claimed task as `doing` with who holds it until when (and `--status=doing`
-- finds it), `next` ranks the caller's claimed task first and names the claim, `show` prints it, `check` reports a
-- claimed task whose blocker is still open. A `status: doing` set by hand is shown as before.
-- @scans-data: the folders it lists are the fixture vault in the temp folder

---@diagnostic disable: need-check-nil

return function(H)
  local eq, ok, has, lacks = H.eq, H.ok, H.has, H.lacks
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local claims = require("tasks_nvim.claims")
  local cli = require("tasks_nvim.cli")
  local scan = require("tasks_nvim.scan")

  local root = F.vault(H)
  local TODAY = "2026-11-07"
  local function task(slug, status, extra)
    local meta = F.meta("Task " .. slug, status or "open", {
      { "created", "2026-09-01" },
      { "updated", "2026-11-06" },
    })
    vim.list_extend(meta, extra or {})
    F.task(H, root, "lib.nvim", slug, meta, "\nBody of " .. slug .. ".\n")
    return "lib.nvim/" .. slug
  end
  local function run(argv)
    local out, err = {}, {}
    local code =
      cli.run(vim.list_extend(vim.deepcopy(argv), { "--vault=" .. root, "--today=" .. TODAY }), {
        out = function(t)
          out[#out + 1] = t
        end,
        err = function(t)
          err[#err + 1] = t
        end,
      })
    return { code = code, out = table.concat(out, "\n"), err = table.concat(err, "\n") }
  end
  ---The tsv line of `list` for an id.
  local function line_of(out, id)
    for line in out:gmatch("[^\n]+") do
      if line:sub(1, #id + 1) == id .. "\t" then
        return line
      end
    end
  end

  local claimed = task("claimed", "open", { { "prio", "2" } })
  local by_hand = task("by-hand", "doing", { { "prio", "2" } })
  local plain = task("plain", "open", { { "prio", "1" } })
  local blocker = task("blocker", "open", { { "prio", "3" } })
  local waiting = task("waiting", "open", { { "blocked_by", "[" .. blocker .. "]" } })
  local asked = task("asked", "decision")

  -- ── claim writes only `.claims/` ───────────────────────────────────────────
  local path = scan.find(claimed, { root = root }).path
  local before = H.read(path)
  local c = run({ "claim", claimed, "--by=chat-1", "--for=2h" })
  eq(c.code, 0, c.err)
  eq(H.read(path), before, "the task file is as it was")
  ok(not H.exists(root .. "/lib.nvim/ROADMAP/TASKS.md"), "no index was written")
  ok(H.exists(root .. "/.claims/lib.nvim/claimed.json"), "the claim is in .claims/")
  assert(claims.acquire(waiting, { root = root, by = "chat-2", for_ = "2h" }))
  assert(claims.acquire(asked, { root = root, by = "chat-2", for_ = "2h" }))

  -- ── list ───────────────────────────────────────────────────────────────────
  local l = run({ "list", "lib.nvim" })
  eq(l.code, 0, l.err)
  local cl = line_of(l.out, claimed)
  ok(cl, l.out)
  eq(vim.split(cl, "\t")[2], "doing", "a claimed task shows as doing")
  ok(
    cl:find("\tclaim: chat%-1 until %d%d%d%d%-%d%d%-%d%dT"),
    "with who holds it until when: " .. cl
  )
  local hl = line_of(l.out, by_hand)
  eq(vim.split(hl, "\t")[2], "doing", "doing by hand is still doing")
  lacks(hl, "claim:", "and names no claim")
  eq(vim.split(line_of(l.out, plain), "\t")[2], "open")
  lacks(line_of(l.out, plain), "claim:")
  eq(vim.split(line_of(l.out, asked), "\t")[2], "decision", "a decision stays a decision")
  has(line_of(l.out, asked), "\tclaim: chat-2 until ")

  local d = run({ "list", "lib.nvim", "--status=doing", "--format=ids" })
  eq(d.code, 0, d.err)
  local ids = vim.split(vim.trim(d.out), "%s+")
  table.sort(ids)
  eq(ids, { by_hand, claimed, waiting }, "--status=doing: the claimed tasks and doing by hand")
  local o = run({ "list", "lib.nvim", "--status=open", "--format=ids" })
  lacks(o.out, claimed, "a claimed task is not listed as open")
  has(o.out, plain)

  -- an expired claim shows nothing
  local gone = task("gone", "open")
  assert(claims.acquire(gone, { root = root, by = "chat-9", now = "2020-01-01T10:00:00Z" }))
  local g = line_of(run({ "list", "lib.nvim" }).out, gone)
  eq(vim.split(g, "\t")[2], "open", "an expired claim is none")
  lacks(g, "claim:")

  -- ── next ───────────────────────────────────────────────────────────────────
  local n = run({ "next", "lib.nvim", "--by=chat-1", "--n=3" })
  eq(n.code, 0, n.err)
  local first = n.out:match("next: ([^\t\n]+)")
  -- `plain` has the better prio, but the caller's own claim ranks as doing, before it
  ok(first == claimed or first == by_hand, "a task in work comes first: " .. n.out)
  has(n.out, claimed .. "\tTask claimed")
  ok(n.out:find(vim.pesc(claimed) .. "\tTask claimed[^\n]*\tclaim: chat%-1 until "), n.out)
  local other = run({ "next", "lib.nvim", "--by=chat-3", "--n=5" })
  lacks(other.out, claimed, "another name is not offered it")

  -- ── an agent's way in (TASKS-05, CI-10): a task of cdx claimed by another name is not offered ────────────────────
  local agent_task =
    task("agent-task", "open", { { "prio", "1" }, { "actor", "cdx" }, { "effort", "S" } })
  local agent_free =
    task("agent-free", "open", { { "prio", "3" }, { "actor", "cdx" }, { "effort", "S" } })
  assert(claims.acquire(agent_task, { root = root, by = "agent-a", for_ = "2h" }))
  local an = run({ "next", "lib.nvim", "--actor=cdx", "--by=agent-b", "--n=5" })
  eq(an.code, 0, an.err)
  lacks(an.out, agent_task, "next --actor=cdx: not offered to another name")
  has(an.out, agent_free)
  has(an.out, "claimed: ")
  local own = run({ "next", "lib.nvim", "--actor=cdx", "--by=agent-a", "--n=5" })
  has(own.out, agent_task, "the owner is offered it")
  local ar = run({
    "list",
    "lib.nvim",
    "--ready",
    "--actor=cdx",
    "--effort=XS,S",
    "--by=agent-b",
    "--format=ids",
  })
  eq(ar.code, 0, ar.err)
  lacks(ar.out, agent_task, "list --ready --actor=cdx: left out for another name")
  has(ar.out, agent_free)
  local al = run({ "list", "lib.nvim", "--actor=cdx" })
  local al_line = line_of(al.out, agent_task)
  eq(vim.split(al_line, "\t")[2], "doing", "list --actor=cdx shows it in work")
  has(al_line, "\tclaim: agent-a until ")

  -- ── show ───────────────────────────────────────────────────────────────────
  local s = run({ "show", claimed })
  has(s.out, "status: open", "the file's status")
  has(s.out, "claim: chat-1 since ")

  -- ── check ──────────────────────────────────────────────────────────────────
  local ch = run({ "check", "lib.nvim" })
  has(ch.out .. ch.err, "doing-while-blocked")
  has(ch.out .. ch.err, "claimed by chat-2 but " .. blocker .. " is still open")
end
