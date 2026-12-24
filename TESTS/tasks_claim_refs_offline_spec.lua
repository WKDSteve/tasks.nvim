-- TESTS/tasks_claim_refs_offline_spec.lua -- shared claims without a network: a claim holds on its machine
-- and says so, one given back does not come back, and the next claim takes along what waited; how often origin is asked.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local X =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/claim_refs_fixture.lua")(H)
  local claims, refs = require("tasks_nvim.claims"), require("tasks_nvim.claim_refs")
  local a, b, bare = X.a, X.b, X.bare
  local git, on_origin = X.git, X.on_origin
  local ONE, TWO, THREE = X.ONE, X.TWO, X.THREE

  -- ── without a network ──────────────────────────────────────────────────────
  do
    X.reset()
    ok(claims.acquire(TWO, { root = a, by = "chat-a" }), "claim two while there is one")
    git(a, { "remote", "set-url", "origin", bare .. "-away" })
    local code, said = X.run(a, { "claim", ONE, "--by=chat-a" })
    eq(code, 0, "the claim holds here: " .. said)
    ok(said:find("note: ", 1, true), "and it says that others do not see it: " .. said)
    code, said = X.run(a, { "unclaim", TWO, "--by=chat-a" })
    eq(code, 0, said)
    eq(claims.read(a, TWO), nil, "given back here")
    git(a, { "remote", "set-url", "origin", bare })
    ok(refs.refresh(a), "back again")
    eq(claims.read(a, TWO), nil, "the claim given back does not come back")
    ok(claims.acquire(THREE, { root = a, by = "chat-a" }), "the next claim")
    eq(
      on_origin(),
      "refs/claims/lib.nvim/one\nrefs/claims/lib.nvim/three",
      "takes along what waited"
    )
    ok(refs.refresh(b), "B asks")
    eq(claims.read(b, ONE).by, "chat-a", "B sees the claim made without a network")
  end

  -- an origin that does not answer in time: git is ended, what it started still holds its pipes (the hook here, the
  -- helper of https in the wild), and nobody waits for that
  do
    X.reset()
    local hook = a .. "/.git/hooks/pre-push"
    local kept = H.read(hook)
    H.write(hook, "#!/bin/sh\nsleep 6\nexit 1\n")
    local push_ms = refs.PUSH_MS
    refs.PUSH_MS = 300
    local code, said = X.run(a, { "claim", ONE, "--by=chat-a" })
    refs.PUSH_MS = push_ms
    H.write(hook, kept)
    eq(code, 0, "the claim holds here: " .. said)
    ok(
      said:find("no answer within 0.3 s", 1, true),
      "and it says why others do not see it: " .. said
    )
    eq(claims.read(a, ONE).by, "chat-a")
    eq(on_origin(), "", "nothing on origin yet")
    ok(claims.acquire(ONE, { root = a, by = "chat-a", for_ = "9h" }), "the next one")
    eq(on_origin(), "refs/claims/lib.nvim/one", "takes it along")
  end

  -- a refresh with an age asks once
  do
    X.reset()
    ok(refs.refresh(b, { max_age = 60 }), "asked")
    ok(claims.acquire(ONE, { root = a, by = "chat-a" }), "claim on A")
    ok(refs.refresh(b, { max_age = 60 }), "not again")
    eq(claims.read(b, ONE), nil, "within the minute B goes by what it knows")
    ok(refs.refresh(b), "asked again")
    eq(claims.read(b, ONE).by, "chat-a", "then it sees it")
  end
end
