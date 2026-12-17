-- TESTS/tasks_set_finished_spec.lua -- `set` and `show` on a finished task in Backlog/: a fix commit that a review adds
-- after `done` goes into `commits` (also `refs`, `tags`) without `reopen` and `done`; the file stays where it is, its
-- `updated` stays, and what is not bookkeeping (`status` above all) is refused with the way out.

---@diagnostic disable: need-check-nil
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has, lacks = H.eq, H.ok, H.has, H.lacks
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local cli = require("tasks_nvim.cli")
  local mutate = require("tasks_nvim.mutate")
  local scan = require("tasks_nvim.scan")

  local TODAY = F.TODAY or "2026-11-19"
  local root = F.vault(H)
  local o = { root = root, today = TODAY, checkpoint_dir = H.tmpdir() .. "/cp" }

  ---@param argv string[]
  ---@return { code: integer, out: string, err: string }
  local function run(argv)
    local out, err = {}, {}
    local args = vim.deepcopy(argv)
    vim.list_extend(args, { "--vault=" .. root, "--today=" .. TODAY })
    local code = cli.run(args, {
      out = function(t)
        out[#out + 1] = t
      end,
      err = function(t)
        err[#err + 1] = t
      end,
    })
    return { code = code, out = table.concat(out), err = table.concat(err) }
  end
  local function done_path(id)
    return assert(scan.find_done(id, { root = root })).path
  end

  local t = assert(mutate.new("lib.nvim", vim.tbl_extend("force", o, { title = "Reviewed later" })))
  local r = run({ "done", t.id, "--commits=lib.nvim@abc1234" })
  eq(r.code, 0, r.err)
  local path = done_path(t.id)
  local before = H.read(path)
  has(before, "commits: [lib.nvim@abc1234]\n")

  -- the fix commit of a later review goes in with `set`, in place: same file, same `updated`, only `commits` differs
  r = run({ "set", t.id, "commits=[lib.nvim@abc1234,lib.nvim@def5678]", "--today=2027-01-05" })
  eq(r.code, 0, r.err)
  eq(done_path(t.id), path, "the file stays where it is")
  local after = H.read(path)
  has(after, "commits: [lib.nvim@abc1234, lib.nvim@def5678]\n", "the fix commit is in")
  eq(
    after:gsub("commits: [^\n]*\n", ""),
    before:gsub("commits: [^\n]*\n", ""),
    "nothing else of the finished file changes (not `updated`, not the day it was closed)"
  )

  -- tags and refs are bookkeeping too
  r = run({ "set", t.id, "tags=[found-late]" })
  eq(r.code, 0, r.err)
  has(H.read(path), "tags: [found-late]\n")
  eq(done_path(t.id), path)

  -- anything else is refused, and the message names the way out
  for _, patch in ipairs({ "status=open", "title=Renamed", "prio=1" }) do
    local frozen = H.read(path)
    r = run({ "set", t.id, patch })
    eq(r.code, 1, patch .. " is no bookkeeping")
    has(r.err, "is finished", patch .. ": says why")
    has(r.err, "tasks reopen " .. t.id, patch .. ": names the way out")
    eq(H.read(path), frozen, patch .. ": the file is untouched")
  end
  -- bookkeeping next to another key is refused as a whole
  local frozen = H.read(path)
  r = run({ "set", t.id, "commits=[lib.nvim@zzz9999]", "status=open" })
  eq(r.code, 1, "a patch with one key that is not bookkeeping changes nothing")
  eq(H.read(path), frozen)
  eq(mutate.BOOKKEEPING.commits, true)
  eq(mutate.BOOKKEEPING.status, nil, "status stays with `reopen`")

  -- an id that exists nowhere keeps the plain miss
  r = run({ "set", "lib.nvim/no-such-task", "commits=[lib.nvim@abc1234]" })
  eq(r.code, 1)
  has(r.err, "no such open task", "an unknown id is still unknown")
  lacks(r.err, "is finished")

  -- show finds the finished task
  r = run({ "show", t.id })
  eq(r.code, 0, r.err)
  has(r.out, "status: done", "show reads a finished task")
  has(r.out, "lib.nvim@def5678", "and its commits")
  r = run({ "show", t.id, "--format=json" })
  eq(r.code, 0, r.err)
  has(r.out, '"finished":true', "the json says it is finished")
  r = run({ "show", "lib.nvim/no-such-task" })
  eq(r.code, 1, "a miss is still a miss")
  has(r.err, "no such task")

  -- the open task of the same lookup is unchanged: set still changes any key there
  local open = assert(mutate.new("lib.nvim", vim.tbl_extend("force", o, { title = "Still open" })))
  r = run({ "set", open.id, "title=Renamed open", "commits=[lib.nvim@1111111]" })
  ok(r.code == 0, "an open task takes any key: " .. r.err)
end
