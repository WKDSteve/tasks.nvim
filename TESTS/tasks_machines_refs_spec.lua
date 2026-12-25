-- TESTS/tasks_machines_refs_spec.lua -- `worked_on` with shared claims: two clones of one origin. A claim of another
-- machine that ran out reserves nothing, but it still says where the task was worked on.

---@diagnostic disable: need-check-nil, param-type-mismatch, duplicate-set-field

return function(H)
  local eq, ok, has, lacks = H.eq, H.ok, H.has, H.lacks
  local X =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/claim_refs_fixture.lua")(H)
  local claims, refs = require("tasks_nvim.claims"), require("tasks_nvim.claim_refs")
  local scan = require("tasks_nvim.scan")
  local a, b = X.a, X.b
  local real_now, real_host = claims.now, claims.hostname
  local real_session = vim.env.CLAUDE_CODE_SESSION_ID
  vim.env.CLAUDE_CODE_SESSION_ID = nil

  local function at(host)
    claims.hostname = function()
      return host
    end
  end
  local function run(dir, argv)
    local code, said = X.run(dir, argv)
    eq(code, 0, table.concat(argv, " ") .. ": " .. said)
  end
  ---STEVESPC claims `id` on `a`; five hours later that claim has run out, and this is OHANA on `b`.
  local function handed_over(id)
    claims.now = real_now
    at("STEVESPC")
    run(a, { "claim", id, "--by=one" })
    claims.now = function()
      return claims.add_seconds(real_now(), 5 * 3600)
    end
    at("OHANA")
    assert(refs.refresh(b))
    eq(claims.read(b, id), nil, "it reserves nothing any more")
  end
  local function done_text(id)
    return H.read(assert(scan.find_done(id, { root = b })).path)
  end

  local passed, err = pcall(function()
    -- taken over and finished
    handed_over(X.ONE)
    run(b, { "claim", X.ONE, "--by=two" })
    run(b, { "claim", X.ONE, "--by=two", "--renew" })
    run(b, { "done", X.ONE, "--by=two", "--no-next" })
    has(done_text(X.ONE), "worked_on: [STEVESPC, OHANA]\nfinished_on: OHANA\n")

    -- only finished here: nobody worked here
    handed_over(X.TWO)
    run(b, { "done", X.TWO, "--by=two", "--no-next" })
    has(done_text(X.TWO), "worked_on: [STEVESPC]\nfinished_on: OHANA\n")

    -- only given back here
    handed_over(X.THREE)
    run(b, { "unclaim", X.THREE, "--by=two", "--worked" })
    local open = H.read(assert(scan.find(X.THREE, { root = b })).path)
    has(open, "worked_on: [STEVESPC]\n")
    lacks(open, "OHANA")
  end)
  claims.now, claims.hostname = real_now, real_host
  vim.env.CLAUDE_CODE_SESSION_ID = real_session
  ok(passed, tostring(err))
end
