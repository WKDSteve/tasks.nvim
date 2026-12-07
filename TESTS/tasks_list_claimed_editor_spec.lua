-- TESTS/tasks_list_claimed_editor_spec.lua -- `:Tasks list` in the editor shows a claimed task as `doing`, as the CLI
-- does (`claim` writes only `.claims/`, the task file keeps `open`): `--status=doing` finds it (the dashboard hook, the
-- built-in dashboard's load and the counts of the named lists), and the outputs of `--to=` (file as csv and Markdown,
-- quickfix) name its status `doing`. An expired claim is none.
-- @scans-data: the folders it lists are the fixture vault in the temp folder

---@diagnostic disable: need-check-nil

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local claims = require("tasks_nvim.claims")
  local cmd = require("tasks_nvim.ui.cmd")
  local dash_core = require("tasks_nvim.ui.dash_core")
  local vault = require("tasks_nvim.vault")
  local view = require("tasks_nvim.ui.view")

  local root = F.vault(H)
  F.task(H, root, "lib.nvim", "held", F.meta("Held", "open"))
  F.task(H, root, "lib.nvim", "free", F.meta("Free", "open"))
  F.task(H, root, "lib.nvim", "ranout", F.meta("Ran out", "open"))
  require("tasks_nvim.index").write_area("lib.nvim", { root = root })
  ok(claims.acquire("lib.nvim/held", { root = root, by = "someone" }), "a claim")
  ok(
    claims.acquire(
      "lib.nvim/ranout",
      { root = root, by = "someone", now = "2026-01-01T00:00:00Z", for_ = "1h" }
    ),
    "a claim that ran out long ago"
  )
  eq(
    H.read(root .. "/lib.nvim/ROADMAP/tasks/held.md"):match("\nstatus: (%a+)"),
    "open",
    "the task file keeps open"
  )

  vault.set_root(root)
  local opened, said = nil, {}
  local orig_dash, orig_notify = cmd.dashboard, vim.notify
  cmd.dashboard = function(v)
    opened = v
  end
  vim.notify = function(msg)
    said[#said + 1] = tostring(msg)
  end
  local ok_run, run_err = pcall(function()
    -- --status=doing finds the claimed task (and not the one whose claim ran out)
    cmd.list({ flags = { status = "doing" }, args = { area = "lib.nvim" } })
    ok(opened, "the dashboard opens: " .. table.concat(said, "\n"))
    eq(#opened.tasks, 1, "one task is doing: " .. table.concat(said, "\n"))
    eq(opened.tasks[1].id, "lib.nvim/held")
    opened = nil
    cmd.list({ flags = { status = "open" }, args = { area = "lib.nvim" } })
    local open_ids = {}
    for _, t in ipairs(opened.tasks) do
      open_ids[#open_ids + 1] = t.id
    end
    table.sort(open_ids)
    eq(
      open_ids,
      { "lib.nvim/free", "lib.nvim/ranout" },
      "--status=open leaves the claimed task out"
    )

    -- the outputs of --to= name it doing
    local csv = H.tmpdir() .. "/claimed.csv"
    cmd.list({ flags = { to = "file:" .. csv, format = "csv" }, args = { area = "lib.nvim" } })
    local text = H.read(csv)
    ok(text, "the csv is written: " .. table.concat(said, "\n"))
    has(text, "lib.nvim/held,doing,")
    has(text, "lib.nvim/free,open,")
    has(text, "lib.nvim/ranout,open,")
    local md = H.tmpdir() .. "/claimed.md"
    cmd.list({ flags = { to = "file:" .. md }, args = { area = "lib.nvim" } })
    local table_text = H.read(md) or ""
    ok(
      table_text:match("| lib%.nvim/held +| doing +|"),
      "the Markdown table says doing: " .. table_text
    )
    vim.fn.setqflist({}, "r")
    cmd.list({ flags = { to = "qf" }, args = { area = "lib.nvim" } })
    local lines = {}
    for _, item in ipairs(vim.fn.getqflist()) do
      lines[#lines + 1] = item.text
    end
    has(table.concat(lines, "\n"), "doing  P-  lib.nvim/held")
    has(table.concat(lines, "\n"), "open  P-  lib.nvim/free")
  end)
  cmd.dashboard, vim.notify = orig_dash, orig_notify
  vault.set_root(nil)
  ok(ok_run, tostring(run_err))

  -- the built-in dashboard reads the claims on every load
  local loaded =
    assert(dash_core.load({ root = root, area = "lib.nvim", filter = { status = { "doing" } } }))
  eq(#loaded.tasks, 1, "the dashboard's load finds the claimed task")
  eq(loaded.tasks[1].id, "lib.nvim/held")
  ok(claims.release("lib.nvim/held", { root = root, by = "someone" }), "released")
  loaded =
    assert(dash_core.load({ root = root, area = "lib.nvim", filter = { status = { "doing" } } }))
  eq(#loaded.tasks, 0, "and lets it go once released")

  -- the renderer without claims shows the file's status
  ok(
    view.render({ { id = "a/b", status = "open", title = "T" } }):match("| a/b +| open +|"),
    "no claims: the file's status"
  )
end
