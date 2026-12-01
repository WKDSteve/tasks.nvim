-- TESTS/tasks_commit_links_spec.lua -- the address of a commit `repo@sha` of a report (`tasks_nvim.commit_links`,
-- `<vault>/commit-links.json`): only GitHub, only listed repositories, built by the engine; a broken file is no
-- addresses and a `check` warning, never an error of a report.
-- @scans-data: the fixture vault in the temp folder

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local api = require("tasks_nvim.api")
  local cli = require("tasks_nvim.cli")
  local links = require("tasks_nvim.commit_links")

  -- ── the file ──
  local map, notes, err = links.decode(vim.json.encode({
    version = 1,
    github = { ["octo-org"] = { "Tasks.Nvim", "appkit", "../x", "a/b", "" }, ["-bad"] = { "x" } },
  }))
  eq(err, nil)
  eq(
    map["tasks.nvim"],
    { owner = "octo-org", repo = "Tasks.Nvim" },
    "kept as written, found in any case"
  )
  eq(map["appkit"], { owner = "octo-org", repo = "appkit" })
  eq(map["../x"], nil, "a name with a slash is none")
  eq(#notes, 4, vim.inspect(notes))
  has(table.concat(notes, "\n"), "owner '-bad' is no GitHub name")

  map, notes =
    links.decode('{"version":1,"github":{"one":["shared"],"two":["Shared"],"three":["only"]}}')
  eq(map["shared"], nil, "a repository under two owners leads nowhere")
  eq(map["only"].owner, "three")
  has(table.concat(notes, "\n"), "listed under two owners")

  map = links.decode('{"version":1,"github":{"same":["r"],"Same":["R"]}}')
  ok(map["r"] ~= nil, "one owner written twice in another case is still one owner")

  for _, text in ipairs({
    "not json",
    "[1]",
    '{"github":{"a":["b"]}}',
    '{"version":2,"github":{"a":["b"]}}',
    '{"version":1,"github":["a"]}',
    '{"version":1}',
  }) do
    local m, _, e = links.decode(text)
    eq(m, nil, text)
    ok(type(e) == "string", text)
  end
  eq(links.decode(""), {}, "an empty file is no addresses")

  for _, owner in ipairs({ "a--b", "a-", ("x"):rep(40), "a.b", "a_b" }) do
    eq(links.valid_owner(owner), false, owner)
  end
  eq(links.valid_owner(("x"):rep(39)), true)
  eq(links.valid_repo(("x"):rep(101)), false)
  eq(links.valid_repo("."), false)
  eq(links.valid_repo(".."), false)
  eq(links.valid_repo("my_repo.nvim-2"), true)

  -- ── the address ──
  map = links.decode('{"version":1,"github":{"octo-org":["tasks.nvim"]}}')
  eq(
    links.url(map, "tasks.nvim", "ABCDEF1"),
    "https://github.com/octo-org/tasks.nvim/commit/abcdef1"
  )
  eq(
    links.url(map, "TASKS.NVIM", "abcdef1"),
    "https://github.com/octo-org/tasks.nvim/commit/abcdef1"
  )
  eq(links.url(map, "tasks.nvim", "abcdef"), nil, "six digits are too few")
  eq(links.url(map, "tasks.nvim", ("a"):rep(41)), nil, "41 are too many")
  eq(links.url(map, "tasks.nvim", "abcdefg"), nil, "only hex")
  eq(links.url(map, "other", "abcdef1"), nil, "a repository the file does not name")

  -- ── in a report ──
  local root = F.vault(H)
  F.task(H, root, "lib.nvim", "alpha", F.meta("Alpha", "open"))
  require("tasks_nvim.index").write_area("lib.nvim", { root = root })
  H.write(
    root .. "/lib.nvim/ROADMAP/reports/2026-01-10_spike.md",
    "# Spike\n\nLanded in lib.nvim@1A2B3C4 and tasks.nvim@deadbeefcafe.\n"
  )
  local function report()
    local text = api.call(
      "report",
      { params = { id = "lib.nvim/2026-01-10_spike" } },
      { root = root, today = F.TODAY }
    )
    local doc = vim.json.decode(text)
    local refs = {}
    for _, r in ipairs(doc.refs or {}) do
      refs[r.raw] = r
    end
    return doc, refs, text
  end

  local doc, refs, text = report()
  eq(doc.kind, "tasks.report", text)
  eq(refs["lib.nvim@1A2B3C4"].url, nil, "without the file no address")
  local rev_without = doc.rev

  H.write(
    root .. "/commit-links.json",
    '{ "version": 1, "github": { "octo-org": ["Lib.nvim"] } }\n'
  )
  doc, refs = report()
  eq(refs["lib.nvim@1A2B3C4"], {
    raw = "lib.nvim@1A2B3C4",
    kind = "commit",
    repo = "lib.nvim",
    sha = "1A2B3C4",
    url = "https://github.com/octo-org/Lib.nvim/commit/1a2b3c4",
  })
  eq(
    refs["tasks.nvim@deadbeefcafe"].url,
    nil,
    "a repository the file does not name stays without one"
  )
  ok(doc.rev ~= rev_without, "an address that comes is a new revision")

  -- the command line names the address after the commit
  local function run(args)
    local out, errs = {}, {}
    local code = cli.run(vim.list_extend(vim.deepcopy(args), { "--vault=" .. root }), {
      out = function(t)
        out[#out + 1] = t
      end,
      err = function(t)
        errs[#errs + 1] = t
      end,
    })
    return { code = code, out = table.concat(out), err = table.concat(errs) }
  end
  local shown = run({ "report", "lib.nvim/2026-01-10_spike" })
  eq(shown.code, 0, shown.err)
  has(
    shown.out,
    "ref\tcommit\tlib.nvim@1A2B3C4\thttps://github.com/octo-org/Lib.nvim/commit/1a2b3c4"
  )

  -- a broken file: no addresses, the report as before, and a warning of `check`
  H.write(root .. "/commit-links.json", "{ broken\n")
  doc, refs, text = report()
  eq(doc.kind, "tasks.report", text)
  eq(refs["lib.nvim@1A2B3C4"].url, nil)
  eq(doc.rev, rev_without, "no address, the revision of no file")
  local result = require("tasks_nvim.check").run({ root = root, today = F.TODAY })
  local found
  for _, f in ipairs(result.findings) do
    if f.code == "commit-links-invalid" then
      found = f
    end
  end
  ok(found ~= nil, vim.inspect(result.findings))
  eq(found.severity, "warn")
  has(found.message, "not valid JSON")
end
