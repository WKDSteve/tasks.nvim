-- TESTS/tasks_claim_refs_spec.lua -- a claim of machine A is seen on B (`tasks_nvim.claim_refs`):
-- `list`, `show`, `next` and `busy --fetch` name it, B's own `claim` and its writes are refused, a renewal and `unclaim`
-- (from either side) reach the other one.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local X =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/claim_refs_fixture.lua")(H)
  local claims, refs = require("tasks_nvim.claims"), require("tasks_nvim.claim_refs")
  local a, b = X.a, X.b
  local git, on_origin = X.git, X.on_origin
  local ONE = X.ONE

  -- ── seen on the other machine ──────────────────────────────────────────────
  do
    X.reset()
    local code, said = X.run(a, { "claim", ONE, "--by=chat-a" })
    eq(code, 0, said)
    eq(said:find("not shared", 1, true), nil, said)
    eq(on_origin(), "refs/claims/lib.nvim/one", "one ref on origin")

    eq(claims.read(b, ONE), nil, "nothing on B before it asked")
    code, said = X.run(b, { "list", "lib.nvim" })
    eq(code, 0, said)
    ok(said:find("claim: chat-a until", 1, true), "list on B names the claim: " .. said)
    code, said = X.run(b, { "show", ONE })
    eq(code, 0, said)
    ok(said:find("claim: chat-a since", 1, true), "show on B names it: " .. said)
    code, said = X.run(b, { "claim", ONE, "--by=chat-b" })
    eq(code, 1, "B's claim is refused: " .. said)
    ok(said:find("claimed by chat-a", 1, true), said)
    ok(not H.exists(claims.path(b, ONE)), "and leaves no claim file on B")
    local free, gerr = claims.guard(b, ONE, { by = "chat-b" })
    eq(free, nil, "a write on B is refused too")
    ok(tostring(gerr):find("claimed by chat-a", 1, true), tostring(gerr))
    code, said = X.run(b, { "next", "lib.nvim", "--by=chat-b", "--n=9" })
    eq(code, 0, said)
    eq(said:find(ONE, 1, true), nil, "next on B leaves it out: " .. said)

    -- a renewal is a fast-forward (the hook refuses anything else) and is seen on B
    local before = claims.read(a, ONE).until_
    ok(claims.acquire(ONE, { root = a, by = "chat-a", for_ = "9h" }), "renew")
    eq(refs.take_problem(), nil, "the renewal went out")
    ok(refs.refresh(b), "B asks")
    ok(claims.read(b, ONE).until_ > before, "B sees the new end")

    -- given back on A: gone on origin and on B
    code, said = X.run(a, { "unclaim", ONE, "--by=chat-a" })
    eq(code, 0, said)
    eq(on_origin(), "", "no ref left")
    ok(refs.refresh(b), "B asks")
    eq(claims.read(b, ONE), nil, "gone on B")
    eq(claims.list(b)[ONE], nil, "and from its list")

    -- given back on B by the same name: gone on A, whose own claim file goes with it
    ok(claims.acquire(ONE, { root = a, by = "chat-a" }), "claim again")
    code, said = X.run(b, { "unclaim", ONE, "--by=chat-a" })
    eq(code, 0, said)
    eq(on_origin(), "", "no ref left")
    ok(H.exists(claims.path(a, ONE)), "A does not know yet")
    ok(refs.refresh(a), "A asks")
    ok(not H.exists(claims.path(a, ONE)), "A's claim file is gone")
    eq(claims.read(a, ONE), nil, "A holds nothing")
  end

  -- ── busy --fetch ───────────────────────────────────────────────────────────
  do
    X.reset()
    ok(claims.acquire(ONE, { root = a, by = "chat-a" }), "claim on A")
    local repos = H.tmpdir() .. "/repos"
    local repo = repos .. "/lib.nvim"
    vim.fn.mkdir(repo, "p")
    git(repo, { "init", "-q", "-b", "main" })
    local busy = require("tasks_nvim.busy")
    local quiet = busy.collect({ repo = "lib.nvim", repos_dir = repos, root = b })
    eq(#quiet.tasks, 0, "without --fetch only what B knows")
    local asked = busy.collect({ repo = "lib.nvim", repos_dir = repos, root = b, fetch = true })
    eq((asked.tasks[1] or {}).by, "chat-a", "with it the claim of A: " .. vim.inspect(asked.tasks))
  end
end
