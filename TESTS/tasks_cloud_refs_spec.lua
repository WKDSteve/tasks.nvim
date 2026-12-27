-- TESTS/tasks_cloud_refs_spec.lua -- the `cloud_refs` field: files in the folder of a sync service, as
-- `<service>:<path>`. Model check, `new`, `set`, the write door, `check` and the contract entry. No service and no
-- folder of one is looked at.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local model = require("tasks_nvim.model")
  local mutate = require("tasks_nvim.mutate")
  local ops = require("tasks_nvim.ops")
  local scan = require("tasks_nvim.scan")
  local check = require("tasks_nvim.check")

  local root = F.vault(H)
  local o = { root = root, today = F.TODAY }

  -- ── what is an entry ───────────────────────────────────────────────────────
  for _, good in ipairs({
    "dropbox:plan.pdf",
    "onedrive:Projekte/Rechnung, Mai (2).pdf",
    "gdrive:Meine Ablage/Ordner",
    "my-nas:a/b/c",
  }) do
    eq(model.cloud_ref_problem(good), nil, good)
  end
  for _, bad in ipairs({
    "plan.pdf",
    "C:/x",
    "c:x",
    "Dropbox:x",
    "dropbox:",
    "dropbox:/etc/passwd",
    "dropbox://host/share",
    "dropbox:\\\\host\\share",
    "dropbox:a\\b",
    "dropbox:../x",
    "dropbox:a/../x",
    "dropbox:./x",
    "dropbox:a//b",
    "dropbox:a/",
    "dropbox:C:/x",
    "dropbox:file.txt:stream",
    "dropbox:a/b.",
    "dropbox:a /b",
    "dropbox:a?b",
    "dropbox:sub/NUL",
    "dropbox:com1.txt",
    "dropbox:a\tb",
    "dropbox:" .. ("x"):rep(model.MAX_CLOUD_REF),
    5,
  }) do
    ok(model.cloud_ref_problem(bad) ~= nil, "refused: " .. tostring(bad))
  end

  -- ── new and set write the list, once each; a name with a comma survives ────
  local comma = "onedrive:Projekte/Rechnung, Mai.pdf"
  local made = assert(
    mutate.new(
      "lib.nvim",
      vim.tbl_extend(
        "force",
        o,
        { title = "Has files", cloud_refs = { comma, "dropbox:a", comma } }
      )
    )
  )
  local task = assert(scan.find(made.id, { root = root }))
  eq(task.cloud_refs, { comma, "dropbox:a" })

  local bad, berr = mutate.new(
    "lib.nvim",
    vim.tbl_extend("force", o, { title = "Bad file", cloud_refs = { "dropbox:../x" } })
  )
  eq(bad, nil)
  has(berr, "cloud_refs item")
  ok(not H.exists(root .. "/lib.nvim/ROADMAP/tasks/bad-file.md"), "nothing written")

  assert(mutate.set(made.id, { cloud_refs = { "gdrive:b/c" } }, o))
  eq(assert(scan.find(made.id, { root = root })).cloud_refs, { "gdrive:b/c" })
  local before = assert(H.read(made.path))
  local _, serr = mutate.set(made.id, { cloud_refs = { "dropbox:C:/x" } }, o)
  has(serr, "cloud_refs item")
  eq(H.read(made.path), before, "a refused patch changes nothing")
  assert(mutate.set(made.id, { cloud_refs = "" }, o))
  ok(not assert(H.read(made.path)):find("cloud_refs", 1, true), "an empty value removes the key")

  -- ── the write door ─────────────────────────────────────────────────────────
  local doc = assert(ops.run({
    ops = {
      {
        op = "new",
        area = "lib.nvim",
        title = "Door",
        fields = { cloud_refs = { "dropbox:d" } },
      },
    },
  }, o))
  ok(doc.results[1].ok, vim.inspect(doc.results[1]))
  local refused = assert(ops.run({
    ops = { { op = "set", id = doc.results[1].id, patch = { cloud_refs = { "dropbox:/d" } } } },
  }, o))
  ok(not refused.results[1].ok, "the door refuses a path out of the folder")

  -- ── a hand-written bad entry: a finding, and never handed on ───────────────
  F.task(
    H,
    root,
    "lib.nvim",
    "hand-files",
    F.meta("Hand", "open", { { "cloud_refs", "[dropbox:ok, dropbox:../secret]" } })
  )
  local res = assert(check.run({ root = root }))
  local found = false
  for _, f in ipairs(res.findings or {}) do
    if f.code == "bad-cloud-ref" and f.path:find("hand-files", 1, true) then
      found = true
    end
  end
  ok(found, "bad-cloud-ref is reported")

  local api = require("tasks_nvim.api")
  local function entry_of(id)
    local reply = api.call("task", vim.json.encode({ params = { id = id } }), { root = root })
    return vim.json.decode(reply).task
  end
  eq(entry_of("lib.nvim/hand-files").cloud_refs, { "dropbox:ok" })
  eq(entry_of(doc.results[1].id).cloud_refs, { "dropbox:d" })
  eq(entry_of(made.id).cloud_refs, nil, "no key without an entry")
end
