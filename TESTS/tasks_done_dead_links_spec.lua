-- TESTS/tasks_done_dead_links_spec.lua -- `done` names the relative links of the task that pointed nowhere already:
-- they stay as written (`relink` only follows moves), and `tasks done` warns about them.

---@diagnostic disable: need-check-nil, param-type-mismatch
-- @scans-data: the spec lists only its own fixture vault in the temp folder

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local mutate = require("tasks_nvim.mutate")
  local cli = require("tasks_nvim.cli")

  local root = F.vault(H)
  local o = { root = root, today = F.TODAY }
  local A = "lib.nvim"
  local function new(title, body)
    local made = assert(mutate.new(A, vim.tbl_extend("force", o, { title = title })))
    H.write(made.path, H.read(made.path) .. body)
    return made
  end
  local neighbour = new("Nachbar", "")
  local clean = new("Sauber", ("\n[Nachbar](%s.md)\n"):format(neighbour.slug))
  local dead = new(
    "Tot",
    ("\n[Nachbar](%s.md) [Weg](../nachschlagewerke/gibt-es-nicht.md)\n"):format(neighbour.slug)
  )

  local done_clean = assert(mutate.done(clean.id, o))
  eq(done_clean.dead_links, {}, "a task whose links all resolve names none")

  local done_dead = assert(mutate.done(dead.id, o))
  eq(
    done_dead.dead_links,
    { "../nachschlagewerke/gibt-es-nicht.md" },
    "the link that pointed nowhere before is named"
  )
  ok(
    H.read(done_dead.to):find("gibt-es-nicht.md", 1, true),
    "... and still names the same missing file (not dropped, not mended to another one)"
  )

  -- the CLI warns on stderr, once, with the link
  local again = new("Tot zwei", "\n[Weg](../nachschlagewerke/auch-nicht.md)\n")
  local err = {}
  local code = cli.run({ "done", again.id, "--vault=" .. root }, {
    out = function() end,
    err = function(line)
      err[#err + 1] = line
    end,
  })
  eq(code, 0)
  eq(#err, 1, "one warning line")
  ok(err[1]:find("pointed nowhere", 1, true) and err[1]:find("auch-nicht.md", 1, true), err[1])
end
