-- TESTS/tasks_sources_column_spec.lua -- the learning template carries what LP-07, LP-13 and LP-15 ask (Quellen with
-- the column Geprüft, Selbstcheck, Offene Fragen, Ergebnis schreiben), and `check` hints at a Quellen table without the
-- column Geprüft (`sources-checked-column-missing`).

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local sources = require("tasks_nvim.sources")
  local check = require("tasks_nvim.check")
  local cli = require("tasks_nvim.cli")

  -- ── the reader ──────────────────────────────────────────────────────────
  local missing = sources.checked_column_missing
  eq(
    missing("## Quellen\n\n| Quelle | Typ | Zugang |\n| --- | --- | --- |\n"),
    3,
    "no column Geprüft: the line of the head"
  )
  eq(missing("## Quellen\n\n| Quelle | Typ | Geprüft |\n"), nil, "the column is there")
  eq(missing("## Quellen\n\n| Quelle | Geprueft |\n"), nil, "also folded")
  eq(missing("## Quellen\n\nnoch keine\n"), nil, "no table, nothing to say")
  eq(missing("## Notizen\n\n| Quelle | Typ |\n"), nil, "a table in another section")
  eq(missing("## Quellen\n\n```\n| Quelle | Typ |\n```\n"), nil, "a table in a code fence")

  -- ── the template, then check ─────────────────────────────────────────────
  local root = F.vault(H)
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
  local r = run({
    "path-new",
    "lib.nvim",
    "Vorlage",
    "--template=learning",
    "--vault=" .. root,
    "--no-index",
  })
  eq(r.code, 0, r.err)
  local made = H.read(root .. "/lib.nvim/ROADMAP/paths/vorlage.md")
  has(
    made,
    "| Quelle | Typ | Worauf achten | Zugang | Geprüft |",
    "LP-07: sources with Zugang and Geprüft"
  )
  has(made, "## Selbstcheck", "LP-13")
  has(made, "## Offene Fragen")
  has(made, "## Ergebnis schreiben", "LP-15")

  local old = root .. "/lib.nvim/ROADMAP/paths/alt.md"
  H.write(
    old,
    table.concat({
      "---",
      "title: Alt",
      "status: doing",
      "---",
      "",
      "## Quellen",
      "",
      "| Quelle | Typ | Zugang |",
      "| --- | --- | --- |",
      "",
      "## Lernpunkte",
      "",
      "- [ ] Stufe 1 {#s1}",
      "",
    }, "\n")
  )
  local res = assert(check.run({ root = root, area = "lib.nvim" }))
  local got = {}
  for _, h in ipairs(res.hints) do
    if h.code == "sources-checked-column-missing" then
      got[#got + 1] = h.id
      eq(h.severity, "info")
      has(h.message, "line 8: the Quellen table has no column Geprüft")
    end
  end
  eq(got, { "lib.nvim/alt" }, "only the hand-written path without the column; the template has it")
  for _, f in ipairs(res.findings) do
    ok(f.code ~= "sources-checked-column-missing", "a hint, never a finding")
  end
end
