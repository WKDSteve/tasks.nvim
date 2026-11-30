-- TESTS/tasks_near_dup_spec.lua -- `title-near-duplicate`: two open tasks of one area with nearly one title
-- (tasks_nvim.near_dup), the hint of `check` and the warning of `tasks new`.

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has, lacks = H.eq, H.ok, H.has, H.lacks
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local near_dup = require("tasks_nvim.near_dup")
  local check = require("tasks_nvim.check")
  local cli = require("tasks_nvim.cli")

  -- The real pair of the tasks-vault (21.11. and 24.11.2026, both written from feedback catalogues; no session saw
  -- the other one). Titles as in the Backlog.
  local OLD_ID = "pre-push-prueft-arbeitsbaum-im-geteilten-vault"
  local OLD_TITLE =
    "pre-push im geteilten Vault prüft den Arbeitsbaum: fremde Änderungen machen den Push rot"
  local NEW_ID = "pre-push-gate-des-tasks-vault-prueft-den-arbeitsbaum-statt"
  local NEW_TITLE =
    "pre-push-Gate des tasks-vault prüft den Arbeitsbaum statt des gepushten Stands"
  -- one theme, another task: the same gate, a different fault
  local OTHER_ID = "pre-push-gate-des-tasks-vault-laeuft-bei-grossen-vaults-zu"
  local OTHER_TITLE = "pre-push-Gate des tasks-vault läuft bei großen Vaults zu langsam"

  ---@param id string
  ---@param title string
  local function sig(id, title)
    return near_dup.signature(title, id)
  end

  -- ── the measure ─────────────────────────────────────────────────────────
  local s = near_dup.score(sig(OLD_ID, OLD_TITLE), sig(NEW_ID, NEW_TITLE))
  ok(
    s and s >= near_dup.THRESHOLD,
    "the real pair is a near duplicate (via the slugs): " .. tostring(s)
  )
  eq(
    near_dup.score(sig(NEW_ID, NEW_TITLE), sig(OTHER_ID, OTHER_TITLE)),
    nil,
    "two tasks of one theme with another fault are none"
  )
  eq(
    near_dup.score(sig(OLD_ID, OLD_TITLE), sig(OTHER_ID, OTHER_TITLE)),
    nil,
    "nor with the older one"
  )
  -- umlauts fold like a slug: `prüft` in the title is `prueft` in the slug
  ok(near_dup.words("prüft Größe").set.prueft, "ü folds to ue")
  ok(near_dup.words("prüft Größe").set.groesse, "ö and ß fold to oe and ss")
  eq(
    near_dup.words("Review Phase 2: a b").seq,
    { "review", "phase", "2" },
    "a lone digit stays, a letter goes"
  )

  -- a series is written alike on purpose: one or two words apart
  local function series_pair(a_id, a_title, b_id, b_title, what)
    eq(near_dup.score(sig(a_id, a_title), sig(b_id, b_title)), nil, what)
  end
  series_pair(
    "nightly-kanal-fuer-pult-einschalten-oder-bewusst-weglassen",
    "nightly-Kanal für pult einschalten oder bewusst weglassen",
    "stable-kanal-fuer-pult-einschalten-oder-bewusst-weglassen",
    "stable-Kanal für pult einschalten oder bewusst weglassen",
    "one word swapped: a series"
  )
  series_pair(
    "review-phase-2",
    "Review Phase 2: docs/reviews/phase-2.md und Gate 2",
    "review-phase-3",
    "Review Phase 3: docs/reviews/phase-3.md und Gate 3",
    "numbered parts: a series"
  )
  -- a word put in or appended is how a duplicate grows: never a series
  ok(
    near_dup.score(
      sig("pre-push-gate-prueft-arbeitsbaum", "pre-push Gate prüft Arbeitsbaum"),
      sig(
        "pre-push-gate-prueft-arbeitsbaum-geteilter-vault",
        "pre-push Gate prüft Arbeitsbaum geteilter Vault"
      )
    ),
    "two words appended: a near duplicate"
  )
  ok(
    near_dup.score(
      sig("tosca-cloud-selbstcheck-wiederholen", "Lernpfad Tosca Cloud: Selbstcheck wiederholen"),
      sig(
        "tosca-cloud-agents-selbstcheck-wiederholen",
        "Lernpfad Tosca Cloud Agents: Selbstcheck wiederholen"
      )
    ),
    "one word put in: a near duplicate"
  )
  ok(
    near_dup.score(
      sig("hub-zeigt-falsche-zahl", "Hub zeigt die falsche Zahl"),
      sig("hub-zeigt-eine-falsche-zahl", "Hub zeigt eine falsche Zahl")
    ),
    "titles that differ only in filler words are no series: always a near duplicate"
  )
  eq(
    near_dup.score(sig("ab-cd", "ab cd"), sig("ab-cd-x", "ab cd")),
    nil,
    "two shared words are too few"
  )

  -- ── check: a hint on the newer task, never a finding ────────────────────
  local root = F.vault(H)
  F.task(H, root, "lib.nvim", OLD_ID, F.meta(OLD_TITLE, "open", { { "created", "2026-11-21" } }))
  F.task(H, root, "lib.nvim", NEW_ID, F.meta(NEW_TITLE, "open", { { "created", "2026-11-24" } }))
  F.task(
    H,
    root,
    "lib.nvim",
    OTHER_ID,
    F.meta(OTHER_TITLE, "open", { { "created", "2026-11-25" } })
  )
  -- the older task alone in another area: no hint across areas (`new` below adds its twin there)
  F.task(
    H,
    root,
    "cascade.nvim",
    OLD_ID,
    F.meta(OLD_TITLE, "open", { { "created", "2026-11-21" } })
  )
  -- a finished task like the open ones: a new task may resemble a finished one
  H.write(
    root .. "/lib.nvim/Backlog/TASKS/2026-11-20_pre-push-prueft-den-arbeitsbaum.md",
    F.text(F.meta(OLD_TITLE, "done", { { "created", "2026-11-01" } }))
  )

  local res, err = check.run({ root = root })
  ok(res, "check.run failed: " .. tostring(err))
  local got = {}
  for _, h in ipairs(res.hints) do
    if h.code == "title-near-duplicate" then
      eq(h.severity, "info", "a hint")
      got[#got + 1] = h.id
      has(h.message, "lib.nvim/" .. OLD_ID, "the hint names the older task")
    end
  end
  eq(got, { "lib.nvim/" .. NEW_ID }, "one hint, on the newer task of the pair, in its area only")
  for _, f in ipairs(res.findings) do
    ok(f.code ~= "title-near-duplicate", "never an error or a warning")
  end

  -- ── tasks new: the same test, as a warning; the task is written all the same ──
  ---@param argv string[]
  local function run(argv)
    local out, errs = {}, {}
    local code = cli.run(argv, {
      out = function(t)
        out[#out + 1] = t
      end,
      err = function(t)
        errs[#errs + 1] = t
      end,
    })
    return { code = code, out = table.concat(out), err = table.concat(errs) }
  end
  -- as it happened: the older task is there, the newer one is written with its own title (its slug is the one `new`
  -- makes from it)
  local r = run({ "new", "cascade.nvim", NEW_TITLE, "--vault=" .. root })
  eq(r.code, 0, "new still writes the task: " .. r.err)
  has(r.out, "created\tcascade.nvim/" .. NEW_ID)
  has(r.err, "warn: title-near-duplicate: ", "new warns")
  has(r.err, "cascade.nvim/" .. OLD_ID, "and names the open task it resembles")
  lacks(r.err, "lib.nvim/", "only tasks of its own area")

  r = run({
    "new",
    "cascade.nvim",
    "Farbschema der Statusleiste vereinheitlichen",
    "--vault=" .. root,
  })
  eq(r.code, 0, r.err)
  lacks(r.err, "title-near-duplicate", "an unlike title gets no warning")
end
