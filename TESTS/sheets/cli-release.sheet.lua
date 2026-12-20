-- `tasks plan-new --release=` and `tasks check` on the field `release:` of a plan: the user types the words in a shell
-- (`nvim -l scripts/tasks.lua`); the sheet calls the same entry, `tasks_nvim.cli.run(argv, io)`, in the editor it
-- drives. A fixture vault in a temp folder (never a real vault), with a `commit-links.json` that lists `appkit` only.
return {
  id = "tasks.cli-release",
  feature = "tasks.cli-release",
  task = "tasks.nvim/feld-release-an-plan-und-projekt-lesen-pruefen-exportieren",
  title = "tasks.nvim: plan-new --release= writes the field and check judges its form and its repositories",
  engine = "rpc",
  perf = "cli", -- a headless way: its waiting is meant (testing.nvim docs/PERF.md)
  sizes = { { rows = 24, cols = 100 } },
  steps = {
    {
      lua = [[local H = {
        tmpdir = function()
          local d = vim.fs.normalize(vim.fn.tempname())
          vim.fn.mkdir(d, "p")
          return d
        end,
        write = function(path, text)
          vim.fn.mkdir(vim.fs.dirname(path), "p")
          local f = assert(io.open(path, "wb"))
          f:write(text)
          f:close()
        end,
      }
      local F = dofile(vim.fn.getcwd() .. "/TESTS/fixture.lua")
      _G.root = vim.fs.normalize(F.vault(H))
      H.write(_G.root .. "/commit-links.json", '{ "version": 1, "github": { "owner": ["appkit"] } }')
      _G.cli = function(argv)
        local out = {}
        local io = { out = function(s) out[#out + 1] = s end, err = function(s) out[#out + 1] = s end }
        return require("tasks_nvim.cli").run(argv, io), table.concat(out)
      end]],
      note = "a fixture vault whose commit-links.json lists appkit",
    },
    {
      lua = [[_G.code, _G.out = _G.cli({ "--vault=" .. _G.root, "plan-new", "lib.nvim", "Ship", "--release=appkit@minor,tasks.nvim@v0.2.0" })]],
      timeout = 30000,
      note = "tasks plan-new lib.nvim Ship --release=appkit@minor,tasks.nvim@v0.2.0",
    },
    {
      expect = [[_G.code == 0 and _G.out:find("created\tlib.nvim/ship", 1, true) ~= nil]],
      note = "the plan was made",
    },
    {
      lua = [[_G.code, _G.out = _G.cli({ "--vault=" .. _G.root, "check", "lib.nvim" })]],
      timeout = 30000,
      note = "tasks check lib.nvim",
    },
    {
      expect = [[_G.out:find("release-unknown-repo", 1, true) ~= nil and _G.out:find("release-bad", 1, true) == nil]],
      note = "tasks.nvim is not in commit-links.json (a warning), the form is fine",
    },
    {
      lua = [[_G.code, _G.out = _G.cli({ "--vault=" .. _G.root, "plan-new", "lib.nvim", "Bad", "--release=appkit@sometime" })]],
      timeout = 30000,
      note = "tasks plan-new lib.nvim Bad --release=appkit@sometime",
    },
    {
      expect = [[_G.code ~= 0 and _G.out:find("neither major, minor, patch", 1, true) ~= nil]],
      note = "a target that is no stage and no tag is refused",
    },
  },
  judge = {},
  manual = {},
}
