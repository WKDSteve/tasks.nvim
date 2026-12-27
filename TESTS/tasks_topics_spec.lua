-- TESTS/tasks_topics_spec.lua -- the topic map: `topics:` of a path, `topics.json`, `paths --topic`, `tasks topics`
-- and the generated table in a project.
-- @scans-data: the spec lists its fixture vault in the temp folder only

return function(H)
  local eq, ok, has, lacks = H.eq, H.ok, H.has, H.lacks
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local cli = require("tasks_nvim.cli")
  local check = require("tasks_nvim.check")
  local vault = require("tasks_nvim.vault")

  local root = F.vault(H)
  vault.set_root(root)
  local function run(argv)
    local out, err = {}, {}
    vim.list_extend(argv, { "--vault=" .. root, "--today=" .. F.TODAY })
    local code = cli.run(argv, {
      out = function(t)
        out[#out + 1] = t
      end,
      err = function(t)
        err[#err + 1] = t
      end,
    })
    return code, table.concat(out, "\n"), table.concat(err, "\n")
  end
  local function path(slug, topics, body)
    H.write(
      root .. "/lib.nvim/ROADMAP/paths/" .. slug .. ".md",
      table.concat({
        "---",
        "title: " .. slug,
        "status: doing",
        "topics: [" .. topics .. "]",
        "---",
        "",
        "## Lernpunkte",
        "",
        body,
      }, "\n")
    )
  end
  H.write(root .. "/topics.json", '["caching", "resilienz", "edge", "leer"]')
  path("cache", "caching", "- [x] A\n- [ ] B\n")
  path("retry", "resilienz, caching, tippfehler", "- [ ] C\n")

  -- a finished path still teaches its topic
  H.write(
    root .. "/lib.nvim/Backlog/FEATURES/2026-12-01_cdn.md",
    "---\ntitle: cdn\nstatus: done\nclosed_kind: path\ntopics: [edge]\n---\n\n## Lernpunkte\n\n- [x] D\n"
  )

  -- an id both open and finished counts once, and the finished file does not hide the open one
  H.write(
    root .. "/lib.nvim/Backlog/FEATURES/2026-12-02_retry.md",
    "---\ntitle: retry\nstatus: done\nclosed_kind: path\ntopics: [resilienz]\n---\n"
  )
  H.write(
    root .. "/lib.nvim/Backlog/FEATURES/2026-12-02_cache.md",
    "---\ntitle: cache\nstatus: done\nclosed_kind: path\n---\n"
  )
  local pcode, pout = run({ "paths", "--topic=caching" })
  eq(pcode, 0)
  has(pout, "lib.nvim/cache")
  local tcode, tout = run({ "topics" })
  eq(tcode, 0)
  has(tout, "resilienz\t1 paths")

  local code, out = run({ "topics" })
  eq(code, 0)
  has(out, "caching\t2 paths\t33 %")
  has(out, "edge\t1 paths\t100 %\tlib.nvim/cdn")
  has(out, "tippfehler\t1 paths")
  has(out, "leer\t0 paths\tgap")

  code, out = run({ "paths", "--topic=resilienz" })
  eq(code, 0)
  has(out, "lib.nvim/retry")
  lacks(out, "lib.nvim/cache")

  local findings = vim.inspect(check.run({ root = root, today = F.TODAY }))
  has(findings, "path-unknown-topic")
  has(findings, "tippfehler")

  local proj = root .. "/lib.nvim/ROADMAP/projects/karte.md"
  H.write(
    proj,
    table.concat({
      "---",
      "title: Karte",
      "status: doing",
      "---",
      "",
      "Vorher",
      "<!-- GENERATED:topics start -->",
      "alt",
      "<!-- GENERATED:topics end -->",
      "Nachher",
      "",
    }, "\n")
  )
  code, out = run({ "topics", "--write=lib.nvim/karte" })
  eq(code, 0)
  has(out, "written")
  local text = H.read(proj)
  has(text, "| caching | `lib.nvim/cache`, `lib.nvim/retry` | 33 % |")
  has(text, "| edge | `lib.nvim/cdn` | 100 % |")
  has(text, "Vorher\n")
  has(text, "<!-- GENERATED:topics end -->\nNachher\n")
  lacks(text, "\nalt\n")

  H.write(proj, "---\ntitle: Karte\nstatus: doing\n---\nohne Marke\n")
  local before = H.read(proj)
  code = run({ "topics", "--write=lib.nvim/karte" })
  eq(code, 1)
  eq(H.read(proj), before, "without markers nothing is written")

  H.write(root .. "/topics.json", "{ broken")
  local bcode, _, err = run({ "topics" })
  eq(bcode, 1)
  has(err, "topics.json")
  has(vim.inspect(check.run({ root = root, today = F.TODAY })), "path-topics-invalid")
  ok(true)
end
