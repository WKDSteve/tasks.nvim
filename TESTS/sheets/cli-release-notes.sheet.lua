-- `tasks release-notes <repo>@<tag>`: the user types the words in a shell (`nvim -l scripts/tasks.lua`); the sheet calls
-- the same entry, `tasks_nvim.cli.run(argv, io)`, in the editor it drives. A vault and a repository with two release tags
-- of its own, both in a temp folder.
return {
  id = "tasks.cli-release-notes",
  feature = "tasks.cli-release-notes",
  task = "tasks.nvim/abfrage-tasks-und-plaene-in-einem-tag",
  title = "tasks.nvim: release-notes names the tasks and the plan of a tag, and says why it cannot",
  engine = "rpc",
  perf = "cli", -- a headless way: its waiting is meant (testing.nvim docs/PERF.md)
  sizes = { { rows = 24, cols = 100 } },
  steps = {
    {
      lua = [[local function tmp()
        local d = vim.fs.normalize(vim.fn.tempname())
        vim.fn.mkdir(d, "p")
        return d
      end
      local function write(path, lines)
        vim.fn.mkdir(vim.fs.dirname(path), "p")
        vim.fn.writefile(lines, path)
      end
      _G.root, _G.repos = tmp(), tmp()
      local repo = _G.repos .. "/app"
      vim.fn.mkdir(repo, "p")
      local function git(...)
        local res = vim.system({ "git", "-C", repo, "-c", "user.name=t", "-c", "user.email=t@example.invalid", "-c",
          "commit.gpgsign=false", "-c", "tag.gpgsign=false", "-c", "core.hooksPath=none", ... }, { text = true }):wait()
        assert(res.code == 0, res.stderr)
        return vim.trim(res.stdout)
      end
      local function commit(msg)
        git("commit", "-q", "--allow-empty", "-m", msg)
        return git("rev-parse", "--short=9", "HEAD")
      end
      git("init", "-q")
      local shas = { early = commit("one") }
      git("tag", "v0.1.0")
      shas.inside = commit("two")
      git("tag", "v0.2.0")
      shas.late = commit("three")
      for slug, sha in pairs(shas) do
        write(_G.root .. "/app/ROADMAP/tasks/" .. slug .. ".md", { "---", "title: The " .. slug .. " one", "status: open",
          "created: 2026-01-01", "updated: 2026-01-01", "commits: [app@" .. sha .. "]", "---", "", "Text." })
      end
      write(_G.root .. "/app/ROADMAP/plans/ship.md", { "---", "title: Ship", "status: doing", 'release: ["app@v0.2.0"]',
        "created: 2026-01-01", "updated: 2026-01-01", "---", "", "Text." })
      _G.cli = function(...)
        local out = {}
        local io = { out = function(s) out[#out + 1] = s end, err = function(s) out[#out + 1] = s end }
        local argv = { "release-notes", ..., "--vault=" .. _G.root, "--repos-dir=" .. _G.repos }
        return require("tasks_nvim.cli").run(argv, io), table.concat(out)
      end]],
      timeout = 30000,
      note = "a repository with the tags v0.1.0 and v0.2.0, a task before, between and after them",
    },
    {
      lua = [[_G.code, _G.out = _G.cli("app@v0.2.0")]],
      timeout = 30000,
      note = "tasks release-notes app@v0.2.0",
    },
    {
      expect = [[_G.code == 0 and _G.out == "app@v0.2.0\tsince v0.1.0\ntask\tapp/inside\topen\tThe inside one\nplan\tapp/ship\topen\tShip\n"]],
      note = "only the task between the tags, and the plan that aims at this one",
    },
    {
      lua = [[_G.code, _G.out = _G.cli("app@v0.3.0")]],
      timeout = 30000,
      note = "tasks release-notes app@v0.3.0",
    },
    {
      expect = [[_G.code == 2 and _G.out:find("there is no tag v0.3.0", 1, true) ~= nil]],
      note = "a tag that does not exist is an error, not an empty list",
    },
  },
  judge = {},
  manual = {},
}
