-- TESTS/tasks_claims_sweep_orphans_spec.lua -- a claim of a task another clone finished (the pull brought its Backlog file,
-- nothing removed the claim of this clone) is cleared by `tasks check` and `tasks index`; a claim of an open task, of a task
-- this checkout does not know, and one taken after the finishing day (a new task of the same slug) stay.

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local claims = require("tasks_nvim.claims")
  local cli = require("tasks_nvim.cli")
  local check = require("tasks_nvim.check")
  local index = require("tasks_nvim.index")

  local root = F.vault(H)
  F.task(H, root, "lib.nvim", "open-one", F.meta("Open", "open"))
  assert(index.write_all({ root = root }))
  local function claim_file(id, since)
    H.write(
      root .. "/.claims/" .. id .. ".json",
      ('{"by":"other-clone","since":"%sT06:00:00Z","until":"2099-01-01T10:00:00Z"}\n'):format(since)
    )
  end
  local function finished(slug)
    H.write(
      root .. "/lib.nvim/Backlog/TASKS/2026-12-10_" .. slug .. ".md",
      F.text(F.meta("Done " .. slug, "done"), "\nFinished elsewhere.\n")
    )
  end
  finished("gone")
  finished("reused")
  claim_file("lib.nvim/gone", "2026-12-01") -- before the finishing day: an orphan
  claim_file("lib.nvim/reused", "2026-12-15") -- after it: a new task of that slug somewhere else
  claim_file("lib.nvim/open-one", "2026-12-01") -- open here
  claim_file("lib.nvim/unknown", "2026-12-01") -- open in another worktree, unknown here

  local function orphans()
    local out = {}
    for _, f in ipairs(assert(check.run({ root = root, today = F.TODAY })).findings) do
      if f.code == "claim-orphan" then
        out[#out + 1] = f.id
      end
    end
    table.sort(out)
    return out
  end
  eq(orphans(), { "lib.nvim/gone", "lib.nvim/reused", "lib.nvim/unknown" }, "before the sweep")

  local said = {}
  local function put(s)
    said[#said + 1] = s
  end
  local code = cli.run({ "check", "--vault=" .. root }, { out = put, err = put })
  local text = table.concat(said, "\n")
  eq(code, 0, text)
  has(text, "released orphaned claim: lib.nvim/gone")
  ok(not text:find("released orphaned claim: lib.nvim/reused", 1, true), text)
  eq(claims.read(root, "lib.nvim/gone"), nil, "the orphan is gone")
  ok(claims.read(root, "lib.nvim/reused"), "taken after the finishing day: stays")
  ok(claims.read(root, "lib.nvim/open-one"), "open task: stays")
  ok(claims.read(root, "lib.nvim/unknown"), "unknown task: stays")
  eq(orphans(), { "lib.nvim/reused", "lib.nvim/unknown" }, "after the sweep")

  -- `index` sweeps too
  finished("again")
  claim_file("lib.nvim/again", "2026-12-02")
  said = {}
  code = cli.run({ "index", "lib.nvim", "--vault=" .. root }, { out = put, err = put })
  text = table.concat(said, "\n")
  eq(code, 0, text)
  has(text, "released orphaned claim: lib.nvim/again")
  eq(claims.read(root, "lib.nvim/again"), nil)
end
