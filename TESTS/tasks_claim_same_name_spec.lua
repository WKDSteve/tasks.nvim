-- TESTS/tasks_claim_same_name_spec.lua -- two chats of one name on two machines hold two claims
-- (`claims.same_holder`): the second is refused like anybody else, a chat started again on its machine keeps its claim,
-- and where the machine or the chat is not known the name decides as before.

---@diagnostic disable: need-check-nil, param-type-mismatch, duplicate-set-field

return function(H)
  local eq, ok = H.eq, H.ok
  local X =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/claim_refs_fixture.lua")(H)
  local claims, refs = require("tasks_nvim.claims"), require("tasks_nvim.claim_refs")
  local a, b = X.a, X.b
  local ONE, TWO = X.ONE, X.TWO
  local saved_host, saved_session = claims.hostname, vim.env.CLAUDE_CODE_SESSION_ID

  ---From here on this process is a chat on `host`.
  local function at(host, session)
    claims.hostname = function()
      return host
    end
    vim.env.CLAUDE_CODE_SESSION_ID = session
  end

  local passed, err = pcall(function()
    -- ── the rule ─────────────────────────────────────────────────────────────
    do
      local function who(by, host, session)
        return { by = by, host = host, session = session and { id = session } or nil }
      end
      local base = who("chat", "ONE", "s-1")
      for _, case in ipairs({
        { who("chat", "TWO", "s-2"), false, "another machine and another chat" },
        { who("chat", "ONE", "s-2"), true, "the chat was started again" },
        { who("chat", "one", "s-2"), true, "the case of a machine's name says nothing" },
        { who("chat", "TWO", "s-1"), true, "the chat goes on elsewhere" },
        { who("chat", nil, "s-2"), true, "no machine known" },
        { who("chat", "TWO", nil), true, "no chat known (a person)" },
        { who("chat"), true, "an older claim" },
        { who("other", "ONE", "s-1"), false, "another name" },
      }) do
        eq(claims.same_holder(base, case[1]), case[2], case[3])
        eq(claims.same_holder(case[1], base), case[2], case[3] .. ", the other way round")
      end
    end

    -- ── two machines ─────────────────────────────────────────────────────────
    do
      X.reset()
      at("MACHINE-A", "session-a")
      local code, said = X.run(a, { "claim", ONE, "--by=chat" })
      eq(code, 0, said)
      local text = H.read(claims.path(a, ONE))

      at("MACHINE-B", "session-b")
      code, said = X.run(b, { "claim", ONE, "--by=chat" })
      eq(code, 1, "the same name on B is refused: " .. said)
      ok(said:find("MACHINE-A", 1, true), "it names the machine: " .. said)
      ok(said:find(claims.read(a, ONE).until_, 1, true), "and the end: " .. said)
      eq(said:find("--by=", 1, true), nil, "and does not advise the name just given: " .. said)
      ok(not H.exists(claims.path(b, ONE)), "no claim file on B")
      code, said = X.run(b, { "claim", ONE, "--by=chat", "--renew" })
      eq(code, 1, said)
      ok(said:find("MACHINE-A", 1, true), "--renew says the same: " .. said)
      code, said = X.run(b, { "unclaim", ONE, "--by=chat" })
      eq(code, 1, "nor does B give it back: " .. said)
      eq(claims.guard(b, ONE, { by = "chat" }), nil, "nor write the task")
      eq(claims.classes(b, { by = "chat" })[ONE], { class = "foreign", by = "chat" })
      code, said = X.run(b, { "next", "lib.nvim", "--by=chat", "--n=9" })
      eq(code, 0, said)
      eq(said:find(ONE, 1, true), nil, "next on B leaves it out: " .. said)
      ok(refs.refresh(a), "A asks")
      eq(H.read(claims.path(a, ONE)), text, "A's claim is as it was")

      -- on purpose, with a reason; the note tells the two apart
      code, said = X.run(b, { "set", ONE, "value=3", "--by=chat", "--force", "--note=A is off" })
      eq(code, 0, said)
      local task = H.read(b .. "/lib.nvim/ROADMAP/tasks/one.md")
      ok(task:find("claim of chat (another machine) overridden by chat: A is off", 1, true), task)
    end

    -- ── both at once ─────────────────────────────────────────────────────────
    do
      X.reset()
      at("MACHINE-B", "session-b")
      ok(refs.refresh(b), "B looked before A claimed")
      at("MACHINE-A", "session-a")
      local here = claims.context()
      ok(claims.acquire(TWO, { root = a, by = "chat", host = here.host, session = here.session }))
      at("MACHINE-B", "session-b")
      here = claims.context()
      local refresh = refs.refresh
      refs.refresh = function()
        return true
      end
      local took, terr =
        claims.acquire(TWO, { root = b, by = "chat", host = here.host, session = here.session })
      refs.refresh = refresh
      eq(took, nil, "B loses the race")
      ok(tostring(terr):find("MACHINE-A", 1, true), tostring(terr))
      ok(not H.exists(claims.path(b, TWO)), "and its claim file is gone")
    end

    -- ── the same chat, started again ─────────────────────────────────────────
    do
      X.reset()
      at("MACHINE-A", "session-a")
      eq((X.run(a, { "claim", ONE, "--by=chat", "--for=1h" })), 0)
      local since, before = claims.read(a, ONE).since, claims.read(a, ONE).until_
      at("MACHINE-A", "session-new")
      local code, said = X.run(a, { "claim", ONE, "--by=chat", "--renew", "--for=9h" })
      eq(code, 0, "a new session id on the same machine renews: " .. said)
      local claim = claims.read(a, ONE)
      eq(claim.since, since, "the start stays")
      ok(claim.until_ > before, "the end moved")
      eq(claim.session.id, "session-new", "the claim names the new session")
      ok(refs.refresh(b), "B asks")
      eq(claims.read(b, ONE).session.id, "session-new", "and so does origin")
      code, said = X.run(a, { "unclaim", ONE, "--by=chat" })
      eq(code, 0, said)
      eq(X.on_origin(), "", "given back")
    end

    -- ── a person's claim: no chat, the name decides ──────────────────────────
    do
      X.reset()
      at("MACHINE-A", nil)
      eq((X.run(a, { "claim", ONE, "--by=me" })), 0)
      at("MACHINE-B", nil)
      local code, said = X.run(b, { "claim", ONE, "--by=me" })
      eq(code, 0, "renewed from the other machine as before: " .. said)
    end
  end)
  claims.hostname, vim.env.CLAUDE_CODE_SESSION_ID = saved_host, saved_session
  if not passed then
    error(err, 0)
  end
end
