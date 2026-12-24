-- TESTS/tasks_time_unknown_spec.lua -- a type word or attribute the engine does not know (a newer engine wrote it) is
-- read, written back as it is and warned about; it counts nothing and cannot be set.
-- @scans-data (what it lists is a fixture vault in a temp folder)

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local check = require("tasks_nvim.check")
  local te = require("tasks_nvim.time_entries")
  local tw = require("tasks_nvim.time_write")

  local root = F.vault(H)
  local A = "lib.nvim"
  local path = root .. "/" .. A .. "/TIME/2026-11-30.md"
  H.write(
    path,
    table.concat({
      "---",
      "date: 2026-11-30",
      "---",
      "",
      "- 08:00-09:00 study_time: Read #x {source=demo key=k1 certainty=manual way=lib.nvim/way#a}",
      "  a note",
      "- 09:00-10:00 work {colour=red}",
      "- 10:00-11:00 work {source=demo key=k2}",
      "",
    }, "\n")
  )

  local day = assert(te.from_file(path, { area = A, date = "2026-11-30" }))
  ok(day.valid, vim.inspect(day.errors))
  eq(#day.entries, 3)
  eq(day.entries[1].type, "study_time")
  eq(day.entries[1].extra, { "way=lib.nvim/way#a" })

  -- counts nothing: no work time, no target, covers no import
  eq(te.counts_as_work("study_time"), false)
  eq(te.TARGET_TYPES["study_time"], nil)
  eq(te.COVER_TYPES["study_time"], nil)
  local stats =
    require("tasks_nvim.time_stats").build({ day }, "2026-11-30", "2026-11-30", te.TYPES)
  eq(stats.days[1].work, 120, "only the two work lines")

  -- a write of another entry keeps both
  local r, err = tw.set(
    A .. "/2026-11-30#3",
    { title = "Changed" },
    { root = root, today = F.TODAY }
  )
  ok(r, tostring(err))
  local text = H.read(path)
  has(
    text,
    "- 08:00-09:00 study_time: Read #x {source=demo key=k1 certainty=manual way=lib.nvim/way#a}"
  )
  has(text, "  a note")
  has(text, "- 09:00-10:00 work {colour=red}")

  -- a change of an entry with an unknown attribute keeps it
  r, err = tw.set(A .. "/2026-11-30#2", { title = "Named" }, { root = root, today = F.TODAY })
  ok(r, tostring(err))
  has(H.read(path), "- 09:00-10:00 work: Named {colour=red}")

  -- neither add nor set takes the word
  local _, verr = tw.add(
    A,
    "2026-11-30",
    { start = "12:00", ["end"] = "13:00", type = "study_time" },
    { root = root }
  )
  has(tostring(verr), "type must be one of")
  _, verr = tw.set(A .. "/2026-11-30#1", { title = "x" }, { root = root, today = F.TODAY })
  has(tostring(verr), "type must be one of")

  -- an import that replaces an entry keeps its attribute
  local merged = te.merge(
    { { n = 1, source = "demo", key = "k9", type = "work", sum = "aa", extra = { "way=a/b" } } },
    { { source = "demo", key = "k9", type = "work", sum = "bb" } },
    "demo"
  )
  eq(merged.entries[1].extra, { "way=a/b" })

  -- check warns, without an error
  local findings = assert(check.run({ root = root, areas = { A }, today = F.TODAY }))
  local seen = {}
  for _, f in ipairs(findings.findings or findings) do
    if f.code:match("^time%-") then
      seen[f.code] = f.severity or f.level
    end
  end
  eq(seen["time-unknown-type"], "warn")
  eq(seen["time-unknown-attr"], "warn")
  -- the document calls them what they are: a warning, no error
  local doc =
    assert(require("tasks_nvim.contract").check({ area = A }, { root = root, today = F.TODAY }))
  local said = {}
  for _, f in ipairs(doc.findings) do
    said[f.code] = f.severity
  end
  eq(said["time-unknown-type"], "warn")
  eq(said["time-unknown-attr"], "warn")
  eq(seen["time-bad-type"], nil)
end
