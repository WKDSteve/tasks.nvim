-- TESTS/tasks_claim_refs_race_spec.lua -- shared claims when two machines claim at once, when one passes the
-- other on purpose, for a task the other does not have yet, and without (or with a broken) switch.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local X =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/claim_refs_fixture.lua")(H)
  local claims, refs = require("tasks_nvim.claims"), require("tasks_nvim.claim_refs")
  local uv = vim.uv or vim.loop
  local a, b = X.a, X.b
  local git, on_origin = X.git, X.on_origin
  local ONE, TWO = X.ONE, X.TWO

  -- ── a race, and passing a claim on purpose ─────────────────────────────────
  do
    X.reset()
    -- both looked before either claimed: B looks, then A claims, then B claims
    local refresh = refs.refresh
    ---@diagnostic disable-next-line: duplicate-set-field
    refs.refresh = function(root, o)
      local r, e = refresh(root, o)
      if root == b then
        refs.refresh = refresh
        ok(claims.acquire(ONE, { root = a, by = "chat-a" }), "A is faster")
      end
      return r, e
    end
    local took, terr, info = claims.acquire(ONE, { root = b, by = "chat-b" })
    refs.refresh = refresh
    eq(took, nil, "B loses the race")
    ok(tostring(terr):find("claimed by chat-a", 1, true), tostring(terr))
    eq((info or {}).code, "conflict")
    ok(not H.exists(claims.path(b, ONE)), "B's claim file is gone")
    eq(claims.read(b, ONE).by, "chat-a", "B sees A's claim")

    -- the same when another process of B brings the clone up to date in between and takes B's claim back itself
    ok(claims.acquire(TWO, { root = a, by = "chat-a" }), "A claims two")
    local flush = refs.flush
    refs.refresh = function()
      return true
    end
    ---@diagnostic disable-next-line: duplicate-set-field
    refs.flush = function(root, o)
      refs.flush, refs.refresh = flush, refresh
      flush(root)
      return flush(root, o)
    end
    took, terr = claims.acquire(TWO, { root = b, by = "chat-b" })
    refs.flush, refs.refresh = flush, refresh
    eq(took, nil, "B lost that one as well")
    ok(tostring(terr):find("claimed by chat-a", 1, true), tostring(terr))

    -- with a reason B passes it, also with a shorter claim; A learns it
    took, terr =
      claims.acquire(ONE, { root = b, by = "chat-b", for_ = "1h", force = true, note = "A is off" })
    ok(took, "forced: " .. tostring(terr))
    eq(refs.take_problem(), nil, "and shared")
    eq(claims.read(b, ONE).by, "chat-b", "B's claim holds")
    ok(refs.refresh(a), "A asks")
    eq(claims.read(a, ONE).by, "chat-b", "A lost it")
    eq(claims.guard(a, ONE, { by = "chat-a" }), nil, "A may not write any more")
  end

  -- ── a task B does not have yet ─────────────────────────────────────────────
  do
    X.reset()
    X.add_task(a, "lib.nvim", "fresh")
    ok(claims.acquire("lib.nvim/fresh", { root = a, by = "chat-a" }), "claim a task only A has")
    ok(refs.refresh(b), "B asks")
    local code, said = X.run(b, { "check", "lib.nvim" })
    eq(
      said:find("claim-orphan", 1, true),
      nil,
      ("no warning on B (exit %d): %s"):format(code, said)
    )
  end

  -- ── the switch ─────────────────────────────────────────────────────────────
  do
    X.reset()
    uv.fs_unlink(a .. "/claims.json")
    ok(claims.acquire(ONE, { root = a, by = "chat-a" }), "claim")
    ok(refs.flush(a), "flush")
    eq(on_origin(), "", "without claims.json nothing is pushed")
    ok(not uv.fs_stat(refs.mirror_dir(a)), "nor kept")
    eq(refs.take_problem(), nil, "and nothing is said")
    ok(claims.release(ONE, { root = a, by = "chat-a" }), "release")
    for _, text in ipairs({ "{", "[]", '{ "schema": 2, "share": "origin" }', '{ "schema": 1 }' }) do
      H.write(a .. "/claims.json", text)
      local on, why = refs.enabled(a)
      eq(on, false, text .. " is no switch")
      ok(tostring(why):find("claims.json", 1, true), tostring(why))
    end
    local code, said = X.run(a, { "claim", ONE, "--by=chat-a" })
    eq(code, 0, said)
    eq(on_origin(), "", "a broken file shares nothing")
    ok(said:find("note: claims.json", 1, true), "but is named: " .. said)
    local warned = {}
    local notify = vim.notify
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.notify = function(m)
      warned[#warned + 1] = tostring(m)
    end
    require("tasks_nvim.vault").set_root(a)
    require("tasks_nvim.ui.cmd").task_claim({
      args = { id = ONE },
      kv = { by = "chat-a" },
      flags = {},
      rest = {},
      extra = {},
    })
    vim.wait(100)
    require("tasks_nvim.vault").set_root(nil)
    vim.notify = notify
    local heard = table.concat(warned, "\n")
    ok(heard:find("claims.json", 1, true), "the editor names it too: " .. heard)
  end

  -- what somebody else put there is read as a claim file is: damaged or huge is none
  do
    X.reset()
    git(a, { "push", "-q", "origin", "HEAD:refs/claims/lib.nvim/two" })
    local big = '{ "by": "x", "since": "2026-01-01T00:00:00Z", "until": "2099-01-01T00:00:00Z", "note": "'
      .. ("n"):rep(refs.MAX_BYTES)
      .. '" }'
    H.write(a .. "/claim.json", big)
    git(a, { "add", "claim.json" })
    git(a, { "commit", "-q", "-m", "big" })
    git(a, { "push", "-q", "origin", "HEAD:refs/claims/lib.nvim/three" })
    ok(on_origin():find("three", 1, true), "both are there")
    ok(refs.refresh(b), "B asks")
    eq(claims.list(b), {}, "no claim")
    local took, terr = claims.acquire(TWO, { root = b, by = "chat-b" })
    ok(took, "and it blocks nobody: " .. tostring(terr))
    eq(refs.take_problem(), nil, "the claim replaces it")
  end
end
