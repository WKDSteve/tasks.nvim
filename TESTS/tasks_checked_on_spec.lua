-- TESTS/tasks_checked_on_spec.lua -- `checked_on`: the machines the commits of a task were checked on come from the run
-- history of testing.nvim (a file of the spec here), under the names claims write; only a run that judged the commit
-- counts, and without a line the field is absent.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok, has, lacks = H.eq, H.ok, H.has, H.lacks
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local api = require("tasks_nvim.api")
  local checked = require("tasks_nvim.checked")
  local cli = require("tasks_nvim.cli")
  local mutate = require("tasks_nvim.mutate")

  local TODAY = "2026-12-26"
  local root = F.vault(H)
  local o = { root = root, today = TODAY, checkpoint_dir = H.tmpdir() .. "/cp" }
  local dir = H.tmpdir()
  local saved = vim.env.TESTING_METRICS_FILE
  vim.env.TESTING_METRICS_FILE = dir .. "/metrics.jsonl"

  local A = ("a"):rep(40)
  local B = ("b"):rep(40)
  local C = ("c"):rep(40)
  local function line(e)
    return vim.json.encode(
      vim.tbl_extend(
        "force",
        { v = 1, kind = "ci-commit", repo = "lib.nvim", verdict = "clean" },
        e
      )
    )
  end
  local function write(name, lines)
    vim.fn.writefile(lines, dir .. "/" .. name)
  end

  local id = assert(mutate.new("lib.nvim", vim.tbl_extend("force", o, { title = "checked" }))).id
  assert(mutate.set(id, { commits = "[lib.nvim@" .. A:sub(1, 9) .. ",lib.nvim@" .. B .. "]" }, o))

  local function doc(name, params)
    local request = vim.json.encode({ params = params })
    return (api.call(name, request, { root = root, today = TODAY }))
  end
  local function entry()
    local answer = vim.json.decode(doc("task", { id = id }))
    ok(answer.task ~= nil, vim.inspect(answer):sub(1, 400))
    return answer.task
  end

  eq(entry().checked_on, nil, "without a history nothing is said")

  local function rev()
    return vim.json.decode(doc("snapshot", vim.empty_dict())).rev
  end
  local before = rev()

  write("metrics.1.jsonl", { line({ sha = A, host = "alpha-pc" }) })
  write("metrics.jsonl", {
    "not json ci-commit",
    line({ sha = A, host = "ALPHA-PC" }),
    line({ sha = B, host = "alpha-pc", machine = "pool-pi", verdict = "regression" }),
    line({ sha = B, host = "quick-pc", kind = "ci-commit-quick", verdict = "flaky" }),
    line({ sha = B, host = "infra-pc", verdict = "infra" }),
    line({ sha = B, host = "docs-pc", verdict = "docs-only" }),
    line({ sha = B, host = "suite-pc", kind = "suite" }),
    line({ sha = B, host = "other-repo-pc", repo = "ui.nvim" }),
    line({ sha = C, host = "other-sha-pc" }),
    line({ sha = B, host = "192.168.1.5" }),
  })
  eq(entry().checked_on, nil, "the files are looked at once a second at most")
  checked.reset()
  eq(entry().checked_on, { "alpha-pc", "pool-pi", "quick-pc" })
  ok(rev() ~= before, "a new check is a new revision, though the vault is the same")
  eq(checked.of({ "lib.nvim@" .. C:sub(1, 6) }), nil, "six digits name no commit")

  local out = {}
  cli.run({ "show", id, "--vault=" .. root, "--today=" .. TODAY }, {
    out = function(t)
      out[#out + 1] = t
    end,
    err = function() end,
  })
  has(table.concat(out), "checked_on: alpha-pc, pool-pi, quick-pc")
  lacks(table.concat(out), "infra-pc")

  assert(mutate.done(id, vim.tbl_extend("force", o, { by = "chat" })))
  local text = doc("finished", vim.empty_dict())
  ok(text:find('"checked_on":["alpha-pc","pool-pi","quick-pc"]', 1, true) ~= nil, text:sub(1, 600))

  vim.env.TESTING_METRICS_FILE = saved
end
