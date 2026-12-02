-- TESTS/tasks_path_set_inverse_spec.lua -- the `inverse` of `path_set` on a file that has no `status:` (a fault of the
-- file): `status` cannot be removed, so an inverse that sets it to `null` would be refused by this very op. The write
-- that gives the file its first status has no way back for that key; the other keys keep theirs.
-- @scans-data: the spec lists its fixture vault in the temp folder only

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local ops_mod = require("tasks_nvim.ops")

  local root = F.vault(H)
  local A = "lib.nvim"
  local BODY = "\n## Lernpunkte\n\n- [ ] Eins {#eins}\n"
  local function put(slug, head)
    H.write(
      root .. "/" .. A .. "/ROADMAP/paths/" .. slug .. ".md",
      "---\n" .. head .. "---\n" .. BODY
    )
  end
  put("ohne-status", "title: Ohne Status\n")
  put("ohne-status-2", "title: Ohne Status\n")
  put("mit-status", "title: Mit Status\nstatus: doing\n")

  local function run(slug, patch)
    local doc, err = ops_mod.run(
      { ops = { { op = "path_set", id = A .. "/" .. slug, patch = patch } } },
      { root = root, today = F.TODAY }
    )
    assert(doc, vim.inspect(err))
    return doc.results[1]
  end

  -- the first status of a file without one: nothing to go back to, so no inverse that would be refused
  local res = run("ohne-status", { status = "parked" })
  eq(res.outcome, "changed", vim.inspect(res))
  eq(res.inverse, nil, "no inverse of a status that had none")

  -- with a second key in the patch the inverse keeps that key, and it applies
  res = run("ohne-status-2", { status = "parked", title = "Anders" })
  eq(res.outcome, "changed", vim.inspect(res))
  ok(res.inverse ~= nil, "an inverse for the title")
  eq(res.inverse.patch, { title = "Ohne Status" }, "the inverse names no status")
  local back = run("ohne-status-2", res.inverse.patch)
  eq(back.outcome, "changed", vim.inspect(back))

  -- a file that had a status keeps the usual inverse
  res = run("mit-status", { status = "parked" })
  eq(res.inverse.patch, { status = "doing" }, "the status it had")
  eq(run("mit-status", res.inverse.patch).outcome, "changed", "and it applies")
end
