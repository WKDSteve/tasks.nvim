-- TESTS/tasks_views_bytes_spec.lua -- the bytes of a saved view in the vault: the text a view is written as, and what a
-- change of it leaves. The texts below are what the files had before the shape of a view moved to
-- `lib.nvim.view_file`; they must not change, the files are the user's.

return function(H)
  local eq = H.eq
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local views = require("tasks_nvim.views")

  local root = F.vault(H)

  local FULL = "---\ntitle: Everything\ndisplay: matrix\ngroup_by: status\ngroup_by2: prio\n"
    .. "collapsed: [open, done]\nsel_areas: [lib.nvim, cascade.nvim]\nsel_statuses: [open]\nsel_actors: [cdx]\n"
    .. "sel_kinds: [bug]\nsel_tags: [x, y]\nsel_plans: [lib.nvim/p]\nsel_projects: [proj]\nsel_query: pin it\n"
    .. "created: 2026-01-01\nupdated: 2026-01-01\n---\n\n"
  local PATCHED =
    "---\ntitle: Everything\ndisplay: list\ngroup_by: status\ncreated: 2026-01-01\nupdated: 2026-02-02\n---\n\n"
  local MINIMAL =
    "---\ntitle: Plain\ndisplay: columns\ngroup_by: actor\ncreated: 2026-03-03\nupdated: 2026-03-03\n---\n\n"

  local full = {
    title = "Everything",
    display = "matrix",
    group_by = "status",
    group_by2 = "prio",
    collapsed = { "open", "done" },
    select = {
      areas = { "lib.nvim", "cascade.nvim" },
      statuses = { "open" },
      actors = { "cdx" },
      kinds = { "bug" },
      tags = { "x", "y" },
      plans = { "lib.nvim/p" },
      projects = { "proj" },
      query = "pin it",
    },
  }
  local made = assert(views.save(root, "lib.nvim", full, { today = "2026-01-01" }))
  eq(made.id, "lib.nvim/everything")
  eq(H.read(made.path), FULL, "tasks views: a new view file")

  local listed = views.all(root)
  eq(listed[1].select.tags[2], "y", "tasks views: the file reads back")

  local mini = { title = "Everything", display = "list", group_by = "status" }
  assert(
    views.save(
      root,
      "lib.nvim",
      mini,
      { slug = made.slug, if_match = made.etag_after, today = "2026-02-02" }
    )
  )
  eq(H.read(made.path), PATCHED, "tasks views: a changed view file loses what is no longer set")

  local plain = assert(
    views.save(
      root,
      "lib.nvim",
      { title = "Plain", display = "columns", group_by = "actor" },
      { today = "2026-03-03" }
    )
  )
  eq(H.read(plain.path), MINIMAL, "tasks views: a minimal view file")

  -- `no_tags` (capability `view_no_tags`): written as `sel_no_tags` right after `sel_tags`, read back, and gone again
  -- when a change leaves it out; a view file without it keeps its bytes on a save of the same view
  local HIDING = "---\ntitle: Hide live tests\ndisplay: list\ngroup_by: status\nsel_tags: [ui, x]\n"
    .. "sel_no_tags: [needs-live-test, x]\ncreated: 2026-04-04\nupdated: 2026-04-04\n---\n\n"
  local hiding_def = {
    title = "Hide live tests",
    display = "list",
    group_by = "status",
    select = { tags = { "ui", "x" }, no_tags = { "needs-live-test", "x" } },
  }
  local hiding = assert(views.save(root, "lib.nvim", hiding_def, { today = "2026-04-04" }))
  eq(
    H.read(hiding.path),
    HIDING,
    "tasks views: sel_no_tags follows sel_tags, a tag in both lists is kept"
  )
  local hidden
  for _, v in ipairs(views.all(root)) do
    if v.id == hiding.id then
      hidden = v
    end
  end
  eq(
    hidden and hidden.select.no_tags,
    { "needs-live-test", "x" },
    "tasks views: no_tags reads back"
  )
  eq(
    views.def_of(hidden).select.no_tags,
    { "needs-live-test", "x" },
    "tasks views: the inverse carries no_tags"
  )
  local tags_only = vim.deepcopy(hiding_def)
  tags_only.select.no_tags = nil
  assert(
    views.save(
      root,
      "lib.nvim",
      tags_only,
      { slug = hiding.slug, if_match = hiding.etag_after, today = "2026-04-04" }
    )
  )
  eq(
    H.read(hiding.path),
    "---\ntitle: Hide live tests\ndisplay: list\ngroup_by: status\nsel_tags: [ui, x]\n"
      .. "created: 2026-04-04\nupdated: 2026-04-04\n---\n\n",
    "tasks views: a change without no_tags takes the key away"
  )
  local plain_text = H.read(plain.path)
  local plain_etag = require("tasks_nvim.fsio").etag(plain_text)
  assert(
    views.save(
      root,
      "lib.nvim",
      { title = "Plain", display = "columns", group_by = "actor" },
      { slug = plain.slug, if_match = plain_etag, today = "2026-03-03" }
    )
  )
  eq(H.read(plain.path), plain_text, "tasks views: a view without no_tags keeps its bytes")
  local bad = views.normalize({
    title = "Bad",
    display = "list",
    group_by = "status",
    select = { no_tags = { "" } },
  })
  eq(bad, nil, "tasks views: no_tags holds words like every list of the selection")
end
