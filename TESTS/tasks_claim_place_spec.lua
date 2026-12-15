-- TESTS/tasks_claim_place_spec.lua -- a claim says where, on which machine and from which chat a task is worked on
-- (`host`, `role`, `where`, `session`, `on`, `ip` of `tasks_nvim.claims`): the claim file, an old file without them,
-- a field that is not well formed, renewal and take-over, the place read from `.git`, the context of a claim, the CLI
-- (`claim`, `show`, `list`), the address only on request, and the `claim` of a task entry (capability `claim_place`).

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local claims = require("tasks_nvim.claims")

  local root = F.vault(H)
  local TODAY = "2026-11-07"
  local function task(slug)
    local meta = F.meta("Task " .. slug, "open", {
      { "created", "2026-09-01" },
      { "updated", "2026-09-02" },
    })
    F.task(H, root, "lib.nvim", slug, meta, "\nBody of " .. slug .. ".\n\n## Notizen\n\n")
    return "lib.nvim/" .. slug
  end
  local T0 = "2026-01-07T10:00:00Z"
  local T2 = "2026-01-07T15:00:00Z"
  local o = { root = root, today = TODAY, index = false }
  local function with(extra)
    return vim.tbl_extend("force", o, extra)
  end
  local function write(path, text)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local fh = assert(io.open(path, "wb"))
    fh:write(text)
    fh:close()
  end

  -- ── an old claim file (only by, since, until, note) reads as before ────────
  local old = task("old")
  assert(claims.ensure_dir(root))
  write(
    claims.path(root, old),
    '{\n  "by": "chat-0",\n  "note": "n",\n  "since": "2026-01-07T09:00:00Z",\n  "until": "2099-01-01T00:00:00Z"\n}\n'
  )
  local oc = claims.read(root, old)
  eq(
    oc,
    { by = "chat-0", since = "2026-01-07T09:00:00Z", until_ = "2099-01-01T00:00:00Z", note = "n" },
    "an old file has none of the new fields"
  )
  eq(claims.summary(oc), nil, "it says nothing of a place")
  eq(claims.cell(oc), "claim: chat-0 until 2099-01-01T00:00:00Z", "the list cell is the old one")

  -- ── acquire writes the fields, each only with a value, keys in order ───────
  local id = task("alpha")
  local res = assert(claims.acquire(id, {
    root = root,
    by = "chat-1",
    now = T0,
    host = "STEVESPC",
    role = "private",
    where = { repo = "tasks.nvim", worktree = "wt-1", branch = "claude/x" },
    session = { id = "1a2b3c4d-9", title = "Claim fields" },
  }))
  eq(res.claim.host, "STEVESPC")
  local text = H.read(claims.path(root, id))
  eq(
    text,
    table.concat({
      "{",
      '  "by": "chat-1",',
      '  "host": "STEVESPC",',
      '  "role": "private",',
      '  "session": { "id": "1a2b3c4d-9", "title": "Claim fields" },',
      '  "since": "2026-01-07T10:00:00Z",',
      '  "until": "2026-01-07T14:00:00Z",',
      '  "where": { "branch": "claude/x", "repo": "tasks.nvim", "worktree": "wt-1" }',
      "}",
      "",
    }, "\n"),
    "the claim file: one key a line, no ip, no on, no note"
  )
  ok(not text:find('"ip"', 1, true), "no address without asking")
  local back = claims.read(root, id)
  eq(back.where, { repo = "tasks.nvim", worktree = "wt-1", branch = "claude/x" })
  eq(back.session, { id = "1a2b3c4d-9", title = "Claim fields" })
  eq(
    claims.summary(back),
    'STEVESPC (private) · tasks.nvim, worktree wt-1, branch claude/x · session 1a2b3c4d "Claim fields"'
  )
  eq(claims.cell(back), "claim: chat-1 until 2026-01-07T14:00:00Z (STEVESPC, tasks.nvim)")

  -- a refusal names where the owner works
  local _, rerr = claims.acquire(id, with({ by = "chat-2", now = T0 }))
  has(rerr, "is claimed by chat-1 (STEVESPC (private) · tasks.nvim")

  -- a renewal keeps what it does not say again; it may add on and ip
  local renewed =
    assert(claims.acquire(id, with({ by = "chat-1", now = T0, on = "OHANA", ip = "100.64.0.7" })))
  eq(renewed.renewed, true)
  eq(renewed.claim.session, { id = "1a2b3c4d-9", title = "Claim fields" }, "the title stays")
  eq(renewed.claim.on, "OHANA")
  local again = assert(claims.acquire(id, with({ by = "chat-1", now = T0, host = "STEVESPC" })))
  eq(again.claim.ip, "100.64.0.7", "an address once asked for stays with the renewal")
  eq(again.claim.on, "OHANA")
  has(claims.summary(again.claim), "· on OHANA · ip 100.64.0.7")
  -- a claim taken over keeps nothing of the one before
  local taken = assert(claims.acquire(id, with({ by = "chat-2", now = T2 })))
  eq(taken.taken_over.by, "chat-1")
  local tc = claims.read(root, id)
  eq(
    { tc.host, tc.session, tc.where, tc.on, tc.ip },
    {},
    "the new owner's claim says only what it said"
  )

  -- a field that is not well formed is an error of the call, nothing is written
  local bad = task("bad")
  for _, case in ipairs({
    { host = "two words" },
    { on = "a/b" },
    { role = "server" },
    { ip = "not-an-ip" },
    { session = { title = "no id" } },
    { where = {} },
    { where = { repo = "x\ny" } },
    { where = { text = "E:/repos/tasks.nvim" } },
    { where = { text = "/home/x/repo" } },
    { where = { text = "\\\\server\\share" } },
  }) do
    local r, err =
      claims.acquire(bad, with(vim.tbl_extend("force", { by = "chat-3", now = T0 }, case)))
    eq(r, nil, vim.inspect(case))
    has(err, "is not well formed")
  end
  eq(claims.read(root, bad), nil, "a refused claim writes nothing")

  -- a file a hand or another program wrote with a field that is not well formed: that field goes, the claim stays
  local hand = task("hand")
  write(
    claims.path(root, hand),
    '{ "by": "chat-4", "since": "2026-01-07T09:00:00Z", "until": "2099-01-01T00:00:00Z",'
      .. ' "host": "bad host", "role": "server", "ip": 7, "session": "x", "where": { "repo": 1, "branch": "b" },'
      .. ' "on": "OHANA" }'
  )
  local hc = claims.read(root, hand)
  eq(hc.by, "chat-4", "the claim stays")
  eq({ hc.host, hc.role, hc.ip, hc.session }, {}, "the fields that are not well formed are dropped")
  eq(hc.where, { branch = "b" }, "of a place the part that is well formed stays")
  eq(hc.on, "OHANA")

  -- ── the role of the machine (MASCHINE-01) ──────────────────────────────────
  eq(claims.role_of("workstation"), "workstation")
  eq(claims.role_of("Workstation "), "workstation", "case and blanks do not matter")
  eq(claims.role_of(""), "private")
  eq(claims.role_of(nil), "private")
  eq(claims.role_of("DEFAULT"), "private")
  eq(claims.role_of("workstaton"), nil, "another value says nothing")

  -- ── the place, read from .git (names, never a path) ────────────────────────
  local base = H.tmpdir()
  local repo = base .. "/myrepo"
  write(repo .. "/.git/HEAD", "ref: refs/heads/main\n")
  vim.fn.mkdir(repo .. "/lua/sub", "p")
  eq(claims.place(repo), { repo = "myrepo", branch = "main" })
  eq(
    claims.place(repo .. "/lua/sub"),
    { repo = "myrepo", branch = "main" },
    "a sub-folder finds the top"
  )
  -- a linked worktree: `.git` is a file, the repository is the folder of the common git folder
  local wt = base .. "/wt-folder"
  local gitdir = repo .. "/.git/worktrees/wt-folder"
  write(wt .. "/.git", "gitdir: " .. gitdir .. "\n")
  write(gitdir .. "/commondir", "../..\n")
  write(gitdir .. "/HEAD", "ref: refs/heads/claude/feature-x\n")
  eq(claims.place(wt), { repo = "myrepo", worktree = "wt-folder", branch = "claude/feature-x" })
  -- a detached head names no branch
  write(gitdir .. "/HEAD", "0123456789abcdef0123456789abcdef01234567\n")
  eq(claims.place(wt), { repo = "myrepo", worktree = "wt-folder" })
  -- no git: the folder's own name
  local plain = base .. "/plain-folder"
  vim.fn.mkdir(plain, "p")
  -- (a `.git` above the temp folder, a home folder under git, is not looked at past the ceiling)
  eq(claims.place(plain, base), { repo = "plain-folder" })
  for _, v in pairs(claims.place(wt)) do
    ok(not v:find("[/\\]"), "a place names no path: " .. v)
  end

  -- ── the context of a claim: machine, role, chat, place; never ip ──────────
  local saved_host = claims.hostname
  claims.hostname = function()
    return "STEVESPC"
  end
  local ctx = claims.context({
    cwd = wt,
    env = { CLAUDE_CODE_SESSION_ID = "abcdef12-3456", NVIM_MACHINE_ROLE = "workstation" },
  })
  eq(ctx, {
    host = "STEVESPC",
    role = "workstation",
    session = { id = "abcdef12-3456" },
    where = { repo = "myrepo", worktree = "wt-folder" },
  })
  eq(claims.context({ cwd = plain, env = {} }).session, nil, "outside a chat: a person")

  -- ── the CLI ────────────────────────────────────────────────────────────────
  local cli = require("tasks_nvim.cli")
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
  local saved_env = { vim.env.CLAUDE_CODE_SESSION_ID, vim.env.NVIM_MACHINE_ROLE }
  local saved_place, saved_ip = claims.place, claims.local_ip
  claims.place = function()
    return { repo = "tasks.nvim", worktree = "wt-cli", branch = "claude/cli" }
  end
  claims.local_ip = function()
    return "100.64.0.9"
  end
  vim.env.CLAUDE_CODE_SESSION_ID = "feedbeef-0001"
  vim.env.NVIM_MACHINE_ROLE = nil
  local ran, perr = pcall(function()
    local cid = task("by-cli")
    local c1 = run({ "claim", cid, "--by=agent-a", "--session-title=Claim fields" })
    eq(c1.code, 0, c1.err)
    local cc = claims.read(root, cid)
    eq(cc.host, "STEVESPC")
    eq(cc.role, "private", "an empty NVIM_MACHINE_ROLE is the private machine")
    eq(cc.where, { repo = "tasks.nvim", worktree = "wt-cli", branch = "claude/cli" })
    eq(cc.session, { id = "feedbeef-0001", title = "Claim fields" })
    eq(cc.ip, nil, "no --ip, no address")
    ok(not H.read(claims.path(root, cid)):find('"ip"', 1, true), "the file names no address")

    local shown = run({ "show", cid })
    has(
      shown.out,
      'claim_at: STEVESPC (private) · tasks.nvim, worktree wt-cli, branch claude/cli · session feedbeef "Claim fields"'
    )
    local listed = run({ "list", "lib.nvim" })
    has(listed.out, "claim: agent-a until " .. cc.until_ .. " (STEVESPC, tasks.nvim)")

    -- --ip asks for the address, --on names the machine that runs the work, --where says the place by hand
    local c2 = run({ "claim", cid, "--by=agent-a", "--ip", "--on=OHANA", "--where=the pool run" })
    eq(c2.code, 0, c2.err)
    local c2c = claims.read(root, cid)
    eq(c2c.ip, "100.64.0.9")
    eq(c2c.on, "OHANA")
    eq(c2c.where, { text = "the pool run" })
    eq(c2c.session.title, "Claim fields", "the renewal keeps the title")
    has(
      run({ "show", cid }).out,
      'the pool run · session feedbeef "Claim fields" · on OHANA · ip 100.64.0.9'
    )

    -- the task entry of the contract carries them
    local entry = require("tasks_nvim.contract").claim_entry(root, cid)
    eq(entry.host, "STEVESPC")
    eq(entry.on, "OHANA")
    eq(entry.ip, "100.64.0.9")
    eq(entry.where.text, "the pool run")
    eq(entry.session.id, "feedbeef-0001")

    -- wrong use
    local c3 = run({ "claim", task("bad-on"), "--by=agent-b", "--on=two words" })
    eq(c3.code, 1)
    has(c3.err, "on '")
    vim.env.CLAUDE_CODE_SESSION_ID = nil
    local c4 = run({ "claim", task("no-chat"), "--by=agent-b", "--session-title=x" })
    eq(c4.code, 2)
    has(c4.err, "--session-title needs a chat")
    local c5 = run({ "claim", "lib.nvim/no-chat", "--by=agent-b" })
    eq(c5.code, 0, c5.err)
    eq(claims.read(root, "lib.nvim/no-chat").session, nil, "a person's claim names no chat")
    claims.local_ip = function()
      return nil
    end
    local c6 = run({ "claim", "lib.nvim/no-chat", "--by=agent-b", "--ip" })
    eq(c6.code, 1)
    has(c6.err, "no address")
    eq(claims.read(root, "lib.nvim/no-chat").ip, nil)

    -- the help names the options
    local help = run({ "--help" }).out
    for _, opt in ipairs({ "--where=<text>", "--session-title=<text>", "--on=<host>", "--ip" }) do
      has(help, opt)
    end
  end)
  claims.place, claims.local_ip, claims.hostname = saved_place, saved_ip, saved_host
  vim.env.CLAUDE_CODE_SESSION_ID, vim.env.NVIM_MACHINE_ROLE = saved_env[1], saved_env[2]
  assert(ran, perr)

  -- the address of this machine, when there is one, is well formed
  local real = claims.local_ip()
  ok(real == nil or claims.valid_ip(real), "local_ip: " .. tostring(real))
end
