-- TESTS/tasks_claim_refs_end_spec.lua -- a shared claim leaves origin and the other machine with `done`, a
-- finish that came in with a pull, a new id and its own end; one that ran out is free on both.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local X =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/claim_refs_fixture.lua")(H)
  local claims, refs = require("tasks_nvim.claims"), require("tasks_nvim.claim_refs")
  local uv = vim.uv or vim.loop
  local a, b = X.a, X.b
  local on_origin, claim_file = X.on_origin, X.claim_file
  local ONE, TWO, THREE = X.ONE, X.TWO, X.THREE

  -- ── done, move, the end ────────────────────────────────────────────────────
  do
    X.reset()
    ok(claims.acquire(ONE, { root = a, by = "chat-a" }), "claim one")
    local code, said = X.run(a, { "done", ONE, "--by=chat-a" })
    eq(code, 0, said)
    eq(on_origin(), "", "done takes the ref away")

    -- finished on B (pulled), while A's claim is still on origin: B's `index` clears it, A follows
    ok(claims.acquire(TWO, { root = a, by = "chat-a" }), "claim two")
    ok(refs.refresh(b), "B asks")
    local from, day = b .. "/lib.nvim/ROADMAP/tasks/two.md", os.date("%Y-%m-%d")
    vim.fn.mkdir(b .. "/lib.nvim/Backlog/TASKS", "p")
    ok(uv.fs_rename(from, b .. "/lib.nvim/Backlog/TASKS/" .. day .. "_two.md"), "finished on B")
    eq(claims.sweep_orphans(b), { TWO }, "the claim of a finished task goes")
    eq(on_origin(), "", "on origin too")
    ok(refs.refresh(a), "A asks")
    eq(claims.read(a, TWO), nil, "and on A")

    -- a new id: the claim moves on origin
    ok(claims.acquire(THREE, { root = a, by = "chat-a" }), "claim three")
    ok(claims.rename(a, THREE, "lib.nvim/moved"), "rename")
    eq(on_origin(), "refs/claims/lib.nvim/moved", "the ref has the new id")
    ok(claims.remove(a, "lib.nvim/moved"), "remove")
    eq(on_origin(), "", "gone")

    -- a claim that ran out long ago is taken off origin by whoever pushes next, here B
    claim_file(a, THREE, "chat-a", 9000, 600)
    ok(refs.flush(a), "an old claim goes out")
    eq(on_origin(), "refs/claims/lib.nvim/three", "it is there")
    ok(refs.refresh(b), "B asks")
    local soon = claims.add_seconds(claims.now(), 600 + refs.GRACE - 60)
    ok(refs.flush(b, { now = soon }), "within the grace")
    eq(on_origin(), "refs/claims/lib.nvim/three", "it stays: the clocks may differ")
    ok(refs.flush(b, { now = claims.add_seconds(soon, 120) }), "after it")
    eq(on_origin(), "", "it goes")
    ok(refs.refresh(a), "A asks")
    ok(not H.exists(claims.path(a, THREE)), "nothing is left on A")
  end

  -- a claim of A that ran out is free for B and hides nothing
  do
    X.reset()
    claim_file(a, ONE, "chat-a", 7200, 1)
    ok(refs.flush(a), "out")
    ok(
      vim.wait(5000, function()
        return claims.read(a, ONE).until_ <= claims.now()
      end, 50),
      "it ran out"
    )
    ok(refs.refresh(b), "B asks")
    eq(claims.read(b, ONE), nil, "no claim on B")
    local took, terr = claims.acquire(ONE, { root = b, by = "chat-b" })
    ok(took, "B takes it: " .. tostring(terr))
    eq(refs.take_problem(), nil, "and says so on origin")
    eq(on_origin(), "refs/claims/lib.nvim/one", "one ref")
    ok(refs.refresh(a), "A asks")
    eq(claims.read(a, ONE).by, "chat-b", "A sees B's")
  end
end
