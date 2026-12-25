-- TESTS/tasks_claims_refresh_spec.lua -- `claims_refresh` of the contract: an app that stays open asks origin for the
-- claims of other machines. It only fetches, once a minute for a clone, and without a network it says how old what is
-- known is.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local X =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/claim_refs_fixture.lua")(H)
  local claims, refs = require("tasks_nvim.claims"), require("tasks_nvim.claim_refs")
  local api = require("tasks_nvim.api")
  local uv = vim.uv or vim.loop
  local a, b, bare = X.a, X.b, X.bare
  local ONE, TWO, THREE = X.ONE, X.TWO, X.THREE

  ---@return table doc
  ---@return string text
  local function ask(root)
    local text = api.call("claims_refresh", "{}", { root = root })
    local doc = vim.json.decode(text)
    eq(doc.kind, "tasks.claims_refresh", text)
    return doc, text
  end
  ---The last asking of `root` is `ago` seconds back, and went well.
  local function asked(root, ago)
    H.write(refs.mirror_dir(root) .. "/asked", ("%d ok\n"):format(os.time() - ago))
  end

  -- ── seen, once a minute, never pushed ──────────────────────────────────────
  do
    X.reset()
    local first = ask(b)
    eq({ first.shared, first.reached }, { true, true })
    ok(first.age <= 60, "just asked: " .. tostring(first.age))
    ok(claims.acquire(ONE, { root = a, by = "chat-a" }), "A claims")
    -- a claim of B that is not shared yet: whoever writes next pushes it, a reader does not
    X.claim_file(b, THREE, "chat-b", 10, 3600)

    local again = ask(b)
    eq(claims.read(b, ONE), nil, "within the minute nobody asks, whichever process it is")
    eq(again.claims_rev, first.claims_rev, "nothing new")

    asked(b, 61)
    local later = ask(b)
    eq(later.reached, true)
    ok(later.age < 60, "asked again: " .. tostring(later.age))
    eq(claims.read(b, ONE).by, "chat-a", "B sees the claim of A")
    ok(later.claims_rev ~= first.claims_rev, "and the digest says that something changed")
    eq(X.on_origin(), "refs/claims/lib.nvim/one", "nothing of B went out")

    -- another process of the clone asked: the digest tells this reader too
    ok(claims.acquire(TWO, { root = a, by = "chat-a" }), "A claims two")
    ok(refs.refresh(b), "somebody else asks")
    ok(ask(b).claims_rev ~= later.claims_rev, "seen without asking")
  end

  -- ── without a network ──────────────────────────────────────────────────────
  do
    X.git(b, { "remote", "set-url", "origin", bare .. "-away" })
    asked(b, 300)
    local doc, text = ask(b)
    eq(doc.reached, false, "origin does not answer")
    ok(doc.age >= 300 and doc.age < 400, "the age of what is known: " .. tostring(doc.age))
    eq(#doc.as_of, 20, doc.as_of)
    eq(claims.read(b, ONE).by, "chat-a", "which still counts")
    eq(text:find("away", 1, true), nil, "no address in the document: " .. text)
    eq(refs.take_problem(), nil, "and none left for the next caller")
    X.git(b, { "remote", "set-url", "origin", bare })
    eq(ask(b).reached, false, "a failure is not tried again within the minute either")
    ok(ask(b).age >= 300, "and keeps the age")

    -- it never answered
    H.write(refs.mirror_dir(b) .. "/asked", ("%d failed\n"):format(os.time()))
    doc = ask(b)
    eq({ doc.reached, doc.as_of, doc.age }, { false, nil, nil })
  end

  -- ── another process holds the lock: not waited for as long as a push may take ─────────
  do
    local wait_ms, read_ms = nil, refs.READ_MS
    local fsio = require("tasks_nvim.fsio")
    local with_lock = fsio.with_lock
    ---@diagnostic disable-next-line: duplicate-set-field
    fsio.with_lock = function(_, _, o)
      wait_ms = o and o.wait_ms
      return nil, "locked"
    end
    asked(b, 61)
    local passed, doc = pcall(ask, b)
    fsio.with_lock = with_lock
    ok(passed, tostring(doc))
    eq(wait_ms, read_ms)
    ok(doc.age >= 61, "the answer is what is known")
  end

  -- ── no switch ──────────────────────────────────────────────────────────────
  do
    X.reset()
    H.write(b .. "/claims.json", "{")
    local doc = ask(b)
    eq(doc.shared, false)
    ok(doc.problem:find("claims.json", 1, true), doc.problem)
    uv.fs_unlink(b .. "/claims.json")
    doc = ask(b)
    eq({ doc.shared, doc.problem, doc.reached, doc.claims_rev }, { false, nil, nil, nil })
    ok(not uv.fs_stat(refs.mirror_dir(b)), "nothing was asked or kept")
  end
end
