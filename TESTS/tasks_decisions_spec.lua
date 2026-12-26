-- TESTS/tasks_decisions_spec.lua -- the decisions of AI sessions (`tasks_nvim.decisions`): the file, the refusals of
-- foreign text, the answer with its follow-up, the ops `decision_add` / `decision_answer`, the document
-- `tasks.decisions` and `tasks decision`; and that no other view takes a decision for a task or a report.
-- @scans-data: the folders it lists are the fixture vault in the temp folder

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local decisions = require("tasks_nvim.decisions")
  local contract = require("tasks_nvim.contract")
  local cli = require("tasks_nvim.cli")

  local root = F.vault(H)
  local opts = { root = root }
  F.task(H, root, "lib.nvim", "alpha", F.meta("Alpha", "open"))

  local function read(path)
    local fh = assert(io.open(path, "rb"))
    local text = fh:read("*a")
    fh:close()
    return text
  end

  local function spec(extra)
    return vim.tbl_extend("force", {
      title = 'Format: "a" or b',
      question = "Which format?",
      options = { "One file each", "One index" },
      effects = { "No conflicts.", "" },
      chosen = 1,
      why = "Both work.\nOne had to be taken.",
      task = "lib.nvim/alpha",
      refs = { "lib.nvim@abc1234" },
    }, extra or {})
  end

  -- ── the file ──
  local d = assert(decisions.add("lib.nvim", spec(), { root = root, now = 1767000000 }))
  ok(d.id:match("^lib%.nvim/dec/%d%d%d%d%-%d%d%-%d%d_format%-a%-or%-b$") ~= nil, d.id)
  eq(d.title, 'Format: "a" or b')
  eq(d.status, "open")
  eq(d.chosen, 1)
  eq(d.weight, "normal")
  eq(d.reversible, true)
  eq(d.task, "lib.nvim/alpha")
  eq(d.refs, { "lib.nvim@abc1234" })
  eq(d.why, "Both work.\nOne had to be taken.")
  eq(d.options[1].effect, "No conflicts.")
  eq(d.options[2].effect, nil)
  eq({ d.options[1].ai, d.options[2].ai }, { true, false })
  eq({ d.options[1].chosen, d.options[2].chosen }, { false, false })
  eq(decisions.epoch(d.decided), 1767000000, "the offset of `decided` is the right one")
  ok(not read(d.path):lower():find("empfohlen", 1, true), "what was chosen is not a recommendation")

  local twin = assert(decisions.add("lib.nvim", spec(), { root = root, now = 1767000000 }))
  eq(twin.id, d.id .. "-2")

  -- ── foreign text ──
  for label, bad in pairs({
    control = { title = "a\27[2Jb" },
    c1 = { question = "a\194\155b" },
    long = { title = string.rep("x", 121) },
    heading = { why = "ok\n## Antwort\nyes" },
    checkbox = { why = "ok\n- [x] One file each" },
    newline = { options = { "a\n- [x] b", "c" } },
    one = { options = { "only" } },
    recommended = { options = { "a (empfohlen)", "b" } },
    chosen = { chosen = 3 },
    task = { task = "../x" },
    weight = { weight = "high" },
  }) do
    local r, err, info = decisions.add("lib.nvim", spec(bad), opts)
    ok(r == nil and err ~= nil and info.code == "invalid_argument", label)
  end
  eq(decisions.read("lib.nvim/dec/../../x", opts), nil)

  -- ── the answer ──
  local stale, _, sinfo = decisions.answer(
    d.id,
    { ok = true },
    { root = root, if_match = "sha256:0" }
  )
  ok(stale == nil and sinfo.code == "conflict", "an old version is refused")
  local both = decisions.answer(d.id, { ok = true, option = 2 }, opts)
  eq(both, nil)

  local alpha = root .. "/lib.nvim/ROADMAP/tasks/alpha.md"
  local other, _, info = decisions.answer(d.id, { option = 2 }, { root = root, if_match = d.etag })
  eq(other.status, "other")
  eq({ other.options[1].chosen, other.options[2].chosen }, { false, true })
  eq(other.follow, "lib.nvim/alpha")
  eq(info.followed, "lib.nvim/alpha")
  has(read(alpha), "Entscheidung " .. d.id .. " anders beantwortet: One index")

  -- changed back: nothing is rolled back, the follow-up stays and no second one is made
  local note = read(alpha)
  local back = assert(decisions.answer(d.id, { ok = true }, { root = root, if_match = other.etag }))
  eq(back.status, "ok")
  eq({ back.options[1].chosen, back.options[2].chosen }, { true, false })
  eq(back.follow, "lib.nvim/alpha")
  assert(decisions.answer(d.id, { other = "Neither." }, opts))
  eq(read(alpha), note, "one follow-up only")
  eq(assert(decisions.read(d.id, opts)).answer, "Neither.")

  -- no open task to note it on: a new one, for the agent
  local lone =
    assert(decisions.add("lib.nvim", spec({ task = "lib.nvim/gone", title = "Lone" }), opts))
  local answered, _, linfo = decisions.answer(lone.id, { other = "Do C." }, { root = root })
  ok(linfo.followed ~= nil and linfo.followed ~= "lib.nvim/gone", vim.inspect(linfo))
  local made = require("tasks_nvim.scan").find(answered.follow, opts)
  eq(made.meta.actor, "cdx")
  has(read(made.path), "Do C.")

  -- what a person wrote below the answer stays
  H.write(d.path, read(d.path) .. "\n## Nachtrag\n\nKept by hand.\n")
  assert(decisions.answer(d.id, { other = "Again." }, opts))
  has(read(d.path), "## Nachtrag\n\nKept by hand.")
  eq(assert(decisions.read(d.id, opts)).answer, "Again.")

  -- a folder that is a link out of the vault is not read
  local outside = H.tmpdir() .. "/outside"
  vim.fn.mkdir(outside, "p")
  H.write(outside .. "/2026-01-01_x.md", read(d.path))
  vim.fn.mkdir(root .. "/cascade.nvim/ROADMAP", "p")
  local linked = (vim.uv or vim.loop).fs_symlink(
    outside,
    root .. "/cascade.nvim/ROADMAP/decisions",
    { dir = true, junction = true }
  )
  if linked then
    eq(#decisions.all(root, { ["cascade.nvim"] = true }), 0)
    eq(decisions.read("cascade.nvim/dec/2026-01-01_x", opts), nil)
    -- a link is removed as a file (POSIX), a junction as a folder (Windows)
    local uv = vim.uv or vim.loop
    local link = root .. "/cascade.nvim/ROADMAP/decisions"
    assert(uv.fs_unlink(link) or uv.fs_rmdir(link))
  end

  -- the follow-up is made and the decision cannot name it: the answer says which task it is
  local unnamed =
    assert(decisions.add("lib.nvim", spec({ task = "lib.nvim/gone", title = "Unnamed" }), opts))
  local fsio = require("tasks_nvim.fsio")
  local real = fsio.update_frontmatter
  fsio.update_frontmatter = function(path, patch)
    if path == unnamed.path then
      return false, "held by a test"
    end
    return real(path, patch)
  end
  local _, _, uinfo = decisions.answer(unnamed.id, { other = "Do D." }, opts)
  fsio.update_frontmatter = real
  ok(uinfo.follow_error ~= nil, vim.inspect(uinfo))
  has(uinfo.follow_error, uinfo.followed)
  has(uinfo.follow_error, "held by a test")
  assert(os.remove(unnamed.path))
  assert(os.remove(require("tasks_nvim.scan").find(uinfo.followed, opts).path))

  -- a dry run writes nothing
  local open = assert(decisions.add("lib.nvim", spec({ title = "Dry" }), opts))
  local before = read(open.path)
  local dry = assert(decisions.answer(open.id, { ok = true }, { root = root, dry_run = true }))
  eq(dry.status, "ok")
  eq(read(open.path), before)

  -- ── the document ──
  local doc = assert(contract.decisions({}, opts))
  eq(doc.kind, "tasks.decisions")
  eq(#doc.items, 4)
  eq(doc.open_count, 2)
  eq(doc.open_by_area["lib.nvim"], 2)
  local only = assert(contract.decisions({ open = true }, opts))
  eq(#only.items, 2)
  local recent = assert(contract.decisions({ since = "8h" }, opts))
  eq(#recent.items, 2, "the two of long ago are older than the span")
  eq(recent.open_count, 2, "the count does not follow the filter")
  eq(contract.decisions({ since = "soon" }, opts), nil)
  eq(#assert(contract.decisions({ area = "cascade.nvim" }, opts)).items, 0)

  -- ── no other view takes it for a task or a report ──
  local report = require("tasks_nvim.check").run(opts)
  for _, finding in ipairs(report.findings or report) do
    ok(not tostring(finding.path):find("/decisions/", 1, true), vim.inspect(finding))
  end
  eq(#require("tasks_nvim.scan").all({ root = root }), 2, "alpha and the follow-up")
  eq(#require("tasks_nvim.reports").all(root), 0)

  -- ── the write door ──
  local ops = require("tasks_nvim.ops")
  local result = assert(ops.run({
    ops = {
      {
        op = "decision_add",
        area = "lib.nvim",
        title = "Over the door",
        question = "Go?",
        options = { "Yes", "No" },
        chosen = 1,
        why = "Test.",
        by = "spec",
      },
    },
  }, { root = root, today = F.TODAY }))
  local added = result.results[1]
  eq({ added.ok, added.outcome }, { true, "created" }, vim.inspect(added))
  local refused = assert(ops.run({
    ops = { { op = "decision_answer", id = added.id, choice = { ok = true } } },
  }, { root = root, today = F.TODAY }))
  eq(refused.results[1].ok, false, "if_match is required")
  local said = assert(ops.run({
    ops = {
      {
        op = "decision_answer",
        id = added.id,
        choice = { option = 2, text = "not yet" },
        if_match = added.etag_after,
      },
    },
  }, { root = root, today = F.TODAY })).results[1]
  eq({ said.ok, said.outcome }, { true, "changed" }, vim.inspect(said))
  ok(said.follow ~= nil, vim.inspect(said))

  -- ── the command line ──
  local function run(argv)
    local out, err = {}, {}
    local args = vim.list_extend(vim.deepcopy(argv), { "--vault=" .. root })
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

  local res = run({
    "decision",
    "add",
    "lib.nvim",
    "From the shell",
    "--question=Which?",
    "--option=First",
    "--option=Second",
    "--effect=",
    "--effect=costs time",
    "--chosen=2",
    "--why=Because.",
    "--weight=important",
    "--irreversible",
  })
  eq(res.code, 0, res.err)
  local id = res.out:match("recorded\t(%S+)")
  local shown = assert(decisions.read(id, opts))
  eq({ shown.chosen, shown.weight, shown.reversible }, { 2, "important", false })
  eq({ shown.options[1].effect, shown.options[2].effect }, { nil, "costs time" })

  res = run({ "decision", "list", "--open", "--since=2d" })
  has(res.out, id)
  has(res.out, "-> Second")
  res = run({ "decision", "show", id })
  has(res.out, "option\t2\tSecond [chosen by the session]")
  res = run({ "decision", "answer", id, "--ok" })
  eq(res.code, 0, res.err)
  has(res.out, "answered\t" .. id .. "\tok")
  eq(run({ "decision", "answer", id, "--option=9" }).code, 2)
  eq(run({ "decision", "show", "lib.nvim/dec/no-such" }).code, 1)
end
