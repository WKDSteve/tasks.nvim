-- TESTS/tasks_done_preview_by_spec.lua -- `done_preview` of the contract takes `by`: the claimant gets the preview.

return function(H)
  local eq = H.eq
  local here = vim.fs.dirname(debug.getinfo(1, "S").source:sub(2))
  local F = dofile(here .. "/fixture.lua")
  local api = require("tasks_nvim.api")
  local claims = require("tasks_nvim.claims")
  local root = F.vault(H)
  local id = "lib.nvim/mine"
  H.write(
    root .. "/lib.nvim/ROADMAP/tasks/mine.md",
    "---\ntitle: Mine\nstatus: open\ncreated: 2026-01-01\nupdated: 2026-01-01\n---\n\ntext\n"
  )
  assert(claims.acquire(id, { root = root, by = "page", index = false }))

  local function preview(by)
    local out = api.call("done_preview", { params = { id = id, by = by } }, { root = root })
    return type(out) == "string" and vim.json.decode(out) or out
  end
  local doc = preview("page")
  eq(doc.id, id, doc.message)
  eq(preview("someone-else").code, "conflict")
  eq(preview(nil).code, "conflict")
end
