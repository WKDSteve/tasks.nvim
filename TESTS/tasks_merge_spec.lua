-- TESTS/tasks_merge_spec.lua -- `tasks merge`: acceptance tasks folded into one collection round (rules of
-- TOOLS/abnahme-merge of the tasks-vault). The acceptance goes over word for word with its origin, the others wait on the
-- round, the members are finished into it and no plan is closed; every refusal (sheet, folder, other status, own
-- blocker, foreign claim, blocks another task, last task of a plan) is judged before anything is written; `--force`
-- never passes silently; a call that stops half way is continued by the same call, and a member is never finished
-- before its acceptance stands in the round.
-- @scans-data: the spec lists its fixture vault in the temp folder only

---@diagnostic disable: need-check-nil
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has, lacks = H.eq, H.ok, H.has, H.lacks
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local cli = require("tasks_nvim.cli")
  local claims = require("tasks_nvim.claims")
  local merge = require("tasks_nvim.merge")
  local plans = require("tasks_nvim.plans")
  local scan = require("tasks_nvim.scan")

  local TODAY = F.TODAY
  local AREA = "lib.nvim"
  local root = F.vault(H)
  local o = { root = root, today = TODAY, checkpoint_dir = H.tmpdir() .. "/cp" }

  local function run(argv)
    local out, err = {}, {}
    local args = vim.deepcopy(argv)
    vim.list_extend(args, { "--vault=" .. root, "--today=" .. TODAY, "--by=merger" })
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

  ---An acceptance task: its own `## Akzeptanz` with `boxes` and the given fields.
  ---@param slug string
  ---@param extra? table[]
  ---@param boxes? string
  ---@return string id
  local function acceptance(slug, extra, boxes)
    local meta = F.meta("Abnahme " .. slug, "open", extra or {})
    F.task(
      H,
      root,
      AREA,
      slug,
      meta,
      "\n## Kontext\n\nOrigin of "
        .. slug
        .. ".\n\n## Akzeptanz\n\n"
        .. (boxes or ("- [ ] check " .. slug .. "\n- [ ] and also " .. slug))
        .. "\n"
    )
    return AREA .. "/" .. slug
  end
  local function read(id)
    return H.read(
      root .. "/" .. id:match("^([^/]+)") .. "/ROADMAP/tasks/" .. id:match("/(.+)$") .. ".md"
    )
  end
  ---How often `needle` stands in `text` (plain, an id holds pattern characters).
  local function count_of(text, needle)
    local n, at = 0, 1
    while true do
      local from, to = text:find(needle, at, true)
      if not from then
        return n
      end
      n, at = n + 1, to + 1
    end
  end
  local function is_open(id)
    for _, t in ipairs(scan.all({ root = root })) do
      if t.id == id then
        return true
      end
    end
    return false
  end
  local function tree()
    local files = {}
    for _, f in ipairs(vim.fn.glob(root .. "/**/*", false, true)) do
      if vim.fn.isdirectory(f) == 0 then
        files[#files + 1] = f .. "\0" .. H.read(f)
      end
    end
    table.sort(files)
    return table.concat(files, "\1")
  end
  local plan = assert(plans.new(AREA, vim.tbl_extend("force", o, { title = "Other plan" })))
  local plan_file = root .. "/" .. AREA .. "/ROADMAP/plans/" .. plan.slug .. ".md"

  -- ── a new round out of three members ──
  local a = acceptance("one", {
    { "prio", "2" },
    { "value", "3" },
    { "effort", "XS" },
    { "tags", "[needs-live-test, est-auto, ui]" },
    { "plan", plan.id },
  })
  local b = acceptance("two", {
    { "prio", "1" },
    { "value", "5" },
    { "effort", "S" },
    { "tags", "[needs-live-test]" },
    { "category", "[docs]" },
    { "plan", plan.id },
  })
  local c =
    acceptance("three", { { "effort", "M" }, { "after", "[lib.nvim/outside]" } }, "- [ ] third box")
  F.task(H, root, AREA, "outside", F.meta("Outside", "open"), "\n## Akzeptanz\n\n- [ ] x\n")
  local waiter = AREA .. "/waiter"
  F.task(
    H,
    root,
    AREA,
    "waiter",
    F.meta("Waiter", "open", { { "after", "[" .. a .. ", " .. b .. "]" } }),
    "\n## Akzeptanz\n\n- [ ] w\n"
  )
  local keeper = AREA .. "/keeper"
  F.task(
    H,
    root,
    AREA,
    "keeper",
    F.meta("Keeper", "open", { { "plan", plan.id } }),
    "\n## Akzeptanz\n\n- [ ] k\n"
  )

  -- a dry run writes nothing at all
  local before = tree()
  local r = run({ "merge", "--new=" .. AREA, "Round one", a, b, c, "--dry-run" })
  eq(r.code, 0, r.err)
  has(r.out, "would-create\tRound one")
  has(r.out, "would-merge\t" .. a)
  has(r.out, "would-repoint\t" .. waiter)
  has(r.out, "would-note\t" .. plan.id)
  eq(tree(), before, "a dry run changes nothing")

  r = run({ "merge", "--new=" .. AREA, "Round one", a, b, c })
  eq(r.code, 0, r.err)
  local round = r.out:match("created\t(%S+)")
  ok(round, "the round is named: " .. r.out)
  local text = read(round)
  -- the acceptance word for word, with the origin of each
  has(text, "### Abnahme one\n\nHerkunft: `" .. a .. "`\n\n- [ ] check one\n- [ ] and also one")
  has(text, "Herkunft: `" .. b .. "`")
  has(text, "- [ ] third box")
  -- fields: smallest prio, largest value, the sum of the efforts as one size, the tags and categories joined
  has(text, "prio: 1")
  has(text, "value: 5")
  has(text, "effort: L") -- 0.25 + 0.5 + 1 = 1.75 days
  has(text, "needs-live-test")
  has(text, "ui")
  lacks(text, "est-auto")
  has(text, "docs")
  has(text, "lib.nvim/outside") -- what a member waited for, the round waits for
  -- the members are finished into the round, the plan stays open with its other task
  for _, id in ipairs({ a, b, c }) do
    ok(not is_open(id), id .. " is finished")
  end
  ok(is_open(keeper), "the plan keeps its open task")
  ok(plans.find(plan.id, { root = root }), "the plan is not closed")
  has(H.read(plan_file), "`" .. round .. "` übernimmt")
  -- whoever waited on a member waits on the round
  local w = read(waiter)
  has(w, round)
  lacks(w, "lib.nvim/one")

  -- ── the same call again changes nothing and makes no second round ──
  local after_first = tree()
  r = run({ "merge", "--new=" .. AREA, "Round one", a, b, c })
  eq(r.code, 0, r.err)
  eq(tree(), after_first, "a call that is done is done: nothing doubled")

  -- ── refusals: everything judged first, nothing written ──
  local sheet = acceptance("sheet", nil)
  H.write(
    root .. "/" .. AREA .. "/ROADMAP/tasks/sheet.md",
    read(sheet) .. "\n<!-- testing:sheets:begin -->\n<!-- testing:sheets:end -->\n"
  )
  local blocked = acceptance("blocked", { { "blocked_by", "[lib.nvim/outside]" } })
  local doing = acceptance("doing", { { "status", "doing" } })
  local ticked = acceptance("ticked", nil, "- [x] already")
  local blocker = acceptance("blocker", nil)
  F.task(
    H,
    root,
    AREA,
    "dependent",
    F.meta("Dependent", "blocked", { { "blocked_by", "[" .. blocker .. "]" } }),
    "\n## Akzeptanz\n\n- [ ] d\n"
  )
  local claimed = acceptance("claimed", nil)
  assert(claims.acquire(claimed, { root = root, by = "another-chat", for_ = "2h", index = false }))
  local good1 = acceptance("good-one", nil)
  local good2 = acceptance("good-two", nil)
  local folder_slug = "folder"
  H.write(
    root .. "/" .. AREA .. "/ROADMAP/tasks/" .. folder_slug .. "/" .. folder_slug .. ".md",
    F.text(F.meta("Folder", "open"), "\n## Akzeptanz\n\n- [ ] f\n")
  )
  local only_plan =
    assert(plans.new(AREA, vim.tbl_extend("force", o, { title = "Single task plan" })))
  F.task(
    H,
    root,
    AREA,
    "last",
    F.meta("Last", "open", { { "plan", only_plan.id } }),
    "\n## Akzeptanz\n\n- [ ] l\n"
  )

  before = tree()
  local cases = {
    { sheet, "test sheet" },
    { blocked, "blocked_by" },
    { doing, "status is doing" },
    { ticked, "every box is ticked" },
    { blocker, "it blocks" },
    { claimed, "another-chat" },
    { AREA .. "/" .. folder_slug, "folder task" },
    { AREA .. "/last", "last open task of plan" },
    { AREA .. "/missing", "no open task" },
  }
  for _, case in ipairs(cases) do
    r = run({ "merge", "--new=" .. AREA, "Refused", good1, good2, case[1] })
    eq(r.code, 1, case[1] .. ": " .. r.err)
    has(r.err, case[2], case[1] .. " says why")
    eq(tree(), before, case[1] .. " refused: nothing written, not even the good members")
  end
  -- several reasons are all told, in one go
  r = run({ "merge", "--new=" .. AREA, "Refused", sheet, blocked, doing })
  eq(r.code, 1, r.err)
  has(r.err, "test sheet")
  has(r.err, "blocked_by")
  has(r.err, "status is doing")

  -- ── --force never passes silently: it needs a note, and the note lands in the round ──
  r = run({ "merge", "--new=" .. AREA, "Forced", good1, claimed, "--force" })
  eq(r.code, 2, r.err)
  has(r.err, "--force needs --note")
  eq(tree(), before, "force without a note writes nothing")
  r = run({
    "merge",
    "--new=" .. AREA,
    "Forced",
    good1,
    claimed,
    "--force",
    "--note=its chat is gone",
  })
  eq(r.code, 0, r.err)
  local forced = r.out:match("created\t(%S+)")
  has(
    read(forced),
    "Fremder Claim von another-chat auf " .. claimed .. " übergangen: its chat is gone"
  )
  ok(not is_open(claimed), "the claimed task was merged only with the force")
  -- a task that blocks another stays refused without force, and with it the dependent waits on the round
  r = run({ "merge", "--new=" .. AREA, "Forced two", good2, blocker })
  eq(r.code, 1, r.err)
  r = run({
    "merge",
    "--new=" .. AREA,
    "Forced two",
    good2,
    blocker,
    "--force",
    "--note=it may wait for the round",
  })
  eq(r.code, 0, r.err)
  local forced2 = r.out:match("created\t(%S+)")
  has(read(AREA .. "/dependent"), forced2)
  has(read(forced2), "it may wait for the round")

  -- ── an existing target: the blocks are added once, before its notes ──
  local target = acceptance("target", nil)
  local x1 = acceptance("x-one", nil)
  local x2 = acceptance("x-two", nil)
  r = run({ "merge", target, x1 })
  eq(r.code, 0, r.err)
  local t_text = read(target)
  has(t_text, "Herkunft: `" .. x1 .. "` (dazugekommen am " .. TODAY .. ")")
  ok(t_text:find("check one", 1, true) == nil, "only the new block")
  r = run({ "merge", target, x1, x2 })
  eq(r.code, 0, r.err)
  t_text = read(target)
  eq(count_of(t_text, "Herkunft: `" .. x1 .. "`"), 1, "the member is not added twice")
  has(t_text, "Herkunft: `" .. x2 .. "`")
  r = run({ "merge", target, target })
  eq(r.code, 2, r.err)
  has(r.err, "the target is one of the tasks")

  -- ── a call that stops half way: the acceptance stands in the round before a member is finished; the same call continues ──
  local y1 = acceptance("y-one", nil)
  local y2 = acceptance("y-two", nil)
  local y3 = acceptance("y-three", nil)
  local ops = require("tasks_nvim.ops")
  local real_run = ops.run
  local finishes = 0
  ops.run = function(params, opts)
    local op = params.ops[1]
    if op.op == "done" then
      finishes = finishes + 1
      if finishes == 2 then
        return nil, "simulated stop"
      end
    end
    return real_run(params, opts)
  end
  local stopped = run({ "merge", "--new=" .. AREA, "Half way", y1, y2, y3 })
  ops.run = real_run
  eq(stopped.code, 1, stopped.err)
  has(stopped.err, "the same call continues it")
  local half = nil
  for _, t in ipairs(scan.all({ root = root })) do
    if t.title == "Half way" then
      half = t.id
    end
  end
  ok(half, "the round exists after the stop")
  local half_text = read(half)
  for _, id in ipairs({ y1, y2, y3 }) do
    has(half_text, "Herkunft: `" .. id .. "`")
  end
  ok(not is_open(y1), "the first member was finished, its acceptance is in the round")
  ok(is_open(y2) and is_open(y3), "the others wait")
  r = run({ "merge", "--new=" .. AREA, "Half way", y1, y2, y3 })
  eq(r.code, 0, r.err)
  ok(not is_open(y2) and not is_open(y3), "the second call finished the rest")
  local count = 0
  for _, t in ipairs(scan.all({ root = root })) do
    if t.title == "Half way" then
      count = count + 1
    end
  end
  eq(count, 1, "no second round")
  eq(count_of(read(half), "Herkunft:"), 3, "nothing doubled")

  -- ── the machine a task may run on (MASCHINE-05): members and target share it, or nothing is merged ──
  local m_not = acceptance("m-not", { { "tags", "[not-on-workstation]" } })
  local m_any = acceptance("m-any", nil)
  local m_not2 = acceptance("m-not-two", { { "tags", "[not-on-workstation]" } })
  local before_m = tree()
  r = run({ "merge", "--new=" .. AREA, "Mixed places", m_not, m_any })
  eq(r.code, 1, r.err)
  has(r.err, "different places")
  has(r.err, "not-on-workstation: " .. m_not)
  eq(tree(), before_m, "a refused merge writes nothing")
  local t_on = acceptance("m-target-on", { { "tags", "[on-workstation]" } })
  r = run({ "merge", t_on, m_not2 })
  eq(r.code, 1, r.err)
  has(r.err, "different places")
  local t_free = acceptance("m-target-free", nil)
  r = run({ "merge", t_free, m_not2 })
  eq(r.code, 1, r.err)
  has(r.err, "no machine tag: " .. t_free .. " (the target)")
  r = run({ "merge", "--new=" .. AREA, "Same place", m_not, m_not2 })
  eq(r.code, 0, r.err)
  local same_id = r.out:match("created\t(%S+)")
  has(read(same_id), "not-on-workstation")
  ok(read(same_id):find("on-workstation", 1, true) ~= nil, "the round keeps the machine tag")

  -- ── the points land at the end of ## Akzeptanz, whatever stands after it; a missing section is made ──
  local t_plan = AREA .. "/t-with-plan"
  F.task(
    H,
    root,
    AREA,
    "t-with-plan",
    F.meta("Target with a plan section", "open", {}),
    "\n## Kontext\n\nk\n\n## Akzeptanz\n\n- [ ] own point\n\n## Plan\n\n- [ ] step one\n\n## Notizen\n\nnote\n"
  )
  local t_none = AREA .. "/t-no-acceptance"
  F.task(
    H,
    root,
    AREA,
    "t-no-acceptance",
    F.meta("Target without acceptance", "open", {}),
    "\n## Kontext\n\nk\n"
  )
  local ak1 = acceptance("ak-one", nil)
  local ak2 = acceptance("ak-two", nil)
  r = run({ "merge", t_plan, ak1 })
  eq(r.code, 0, r.err)
  local tp = read(t_plan)
  local at_acc, at_y, at_plan =
    tp:find("## Akzeptanz", 1, true),
    tp:find("Herkunft: `" .. ak1 .. "`", 1, true),
    tp:find("## Plan", 1, true)
  ok(
    at_acc and at_y and at_plan and at_acc < at_y and at_y < at_plan,
    "the block stands in Akzeptanz, before Plan"
  )
  r = run({ "merge", t_none, ak2 })
  eq(r.code, 0, r.err)
  local tn = read(t_none)
  ok(tn:find("## Akzeptanz\n\n### ", 1, true) ~= nil, "the section Akzeptanz was made")
  has(tn, "Herkunft: `" .. ak2 .. "`")

  -- ── what the target waits on ──
  local c_x = AREA .. "/c-outside"
  local c_a = acceptance("c-a", { { "after", "[" .. c_x .. "]" } })
  local c_b = acceptance("c-b", nil)
  F.task(
    H,
    root,
    AREA,
    "c-outside",
    F.meta("Outside", "open", { { "after", "[" .. c_b .. "]" } }),
    "\n## Akzeptanz\n\n- [ ] o\n"
  )
  local before_c = tree()
  r = run({ "merge", "--new=" .. AREA, "A cycle", c_a, c_b })
  eq(r.code, 1, r.err)
  has(r.err, "a cycle")
  has(r.err, c_x)
  eq(tree(), before_c, "a cycle writes nothing")
  -- a target that named a member waits on it no longer
  local w_m = acceptance("w-member", nil)
  local w_t =
    acceptance("w-target", { { "after", "[" .. w_m .. "]" }, { "blocked_by", "[" .. w_m .. "]" } })
  r = run({ "merge", w_t, w_m })
  eq(r.code, 0, r.err)
  local meta_t = scan.all({ root = root })
  for _, t in ipairs(meta_t) do
    if t.id == w_t then
      eq(#(t.after or {}), 0, "the target no longer waits on its own member (after)")
      eq(#(t.blocked_by or {}), 0, "the target no longer waits on its own member (blocked_by)")
    end
  end

  -- the target itself is no outside task: a member that waits on it while it waits on the member folds cleanly
  local k_t = AREA .. "/k-target"
  local k_m = AREA .. "/k-member"
  F.task(
    H,
    root,
    AREA,
    "k-target",
    F.meta("K target", "open", { { "after", "[" .. k_m .. "]" } }),
    "\n## Akzeptanz\n\n- [ ] t\n"
  )
  F.task(
    H,
    root,
    AREA,
    "k-member",
    F.meta("K member", "open", { { "after", "[" .. k_t .. "]" } }),
    "\n## Akzeptanz\n\n- [ ] m\n"
  )
  r = run({ "merge", k_t, k_m })
  eq(r.code, 0, r.err)
  ok(not is_open(k_m), "the member is finished")

  -- ── a test sheet in a repo names a task by its id: the engine cannot read it, so it says what to search ──
  local h1 = acceptance("h-one", nil)
  local h2 = acceptance("h-two", nil)
  r = run({ "merge", "--new=" .. AREA, "Hints", h1, h2, "--dry-run" })
  eq(r.code, 0, r.err)
  has(r.out, "search-repos\t" .. h1 .. "\t")
  has(r.out, "git -C")
  has(r.out, h2)
  r = run({ "merge", "--new=" .. AREA, "Hints", h1, h2 })
  eq(r.code, 0, r.err)
  has(r.out, "search-repos\t" .. h2 .. "\t")

  -- ── a checkout with CRLF endings: the round takes the points and keeps its line ending ──
  local function to_crlf(path)
    H.write(path, (H.read(path):gsub("\r\n", "\n"):gsub("\n", "\r\n")))
  end
  local function task_path(id)
    return root .. "/" .. AREA .. "/ROADMAP/tasks/" .. id:match("/(.+)$") .. ".md"
  end
  local crlf_t = acceptance("crlf-target", nil)
  local crlf_m = acceptance("crlf-member", nil)
  to_crlf(task_path(crlf_t))
  to_crlf(task_path(crlf_m))
  r = run({ "merge", crlf_t, crlf_m })
  eq(r.code, 0, r.err)
  local crlf_text = H.read(task_path(crlf_t))
  has(crlf_text, "Herkunft: `" .. crlf_m .. "`")
  ok(not crlf_text:gsub("\r\n", ""):find("[\r\n]"), "the round keeps CRLF, no mixed endings")
  local noted =
    merge.insert_note("# P\r\n\r\n## Notizen\r\n\r\nold\r\n\r\n## Rest\r\n\r\nx\r\n", "- note\n")
  eq(noted, "# P\r\n\r\n## Notizen\r\n\r\nold\r\n- note\r\n\r\n## Rest\r\n\r\nx\r\n")

  -- ── the note of a plan waits for who writes that plan ──
  local lock_plan = assert(plans.new(AREA, vim.tbl_extend("force", o, { title = "Locked plan" })))
  local lock_file = root .. "/" .. AREA .. "/ROADMAP/plans/" .. lock_plan.slug .. ".md"
  local l1 = acceptance("lock-one", { { "plan", lock_plan.id } })
  local l2 = acceptance("lock-two", nil)
  acceptance("lock-stays", { { "plan", lock_plan.id } })
  local plan_before = H.read(lock_file)
  require("tasks_nvim.fsio").with_lock(lock_file, function()
    r = run({ "merge", "--new=" .. AREA, "Locked note", l1, l2 })
    return true
  end)
  eq(r.code, 1, r.out)
  has(r.err, "written by another process")
  eq(H.read(lock_file), plan_before, "nothing is written past the lock")
  r = run({ "merge", "--new=" .. AREA, "Locked note", l1, l2 })
  eq(r.code, 0, r.err)
  has(H.read(lock_file), "`" .. l1 .. "`")

  -- ── who waits on a member is written too: a claim on such a task is judged before the first write ──
  local cw_m = acceptance("cw-member", nil)
  local cw_t = acceptance("cw-target", nil)
  local cw_w = acceptance("cw-waiter", { { "after", "[" .. cw_m .. "]" } })
  ok(claims.acquire(cw_w, { root = root, by = "somebody@else", index = false }))
  local before_cw = tree()
  r = run({ "merge", cw_t, cw_m })
  eq(r.code, 1, r.out)
  has(r.err, "claimed by somebody@else")
  eq(tree(), before_cw, "nothing is written")
  ok(claims.release(cw_w, { root = root, by = "somebody@else" }))

  -- ── a waiting list changed while the merge ran is kept: the current list is repointed, not the one read first ──
  local rp_m = acceptance("rp-member", nil)
  local rp_t = acceptance("rp-target", nil)
  local rp_o = acceptance("rp-other", nil)
  local rp_w = acceptance("rp-waiter", { { "after", "[" .. rp_m .. "]" } })
  ops.run = function(params, opts)
    if params.ops[1].op == "set_body" then
      local set = require("tasks_nvim.mutate").set
      ok(set(rp_w, { after = { rp_m, rp_o } }, { root = root, today = TODAY }))
    end
    return real_run(params, opts)
  end
  r = run({ "merge", rp_t, rp_m })
  ops.run = real_run
  eq(r.code, 0, r.err)
  local waits = assert(scan.find(rp_w, { root = root })).after
  eq(waits, { rp_t, rp_o }, "what was added meanwhile stays")

  -- ── a conflict copy beside a member: refused before anything is written, not half way ──
  do
    local x = acceptance("copyfree", nil)
    local y = acceptance("copied", nil)
    local copy = root .. "/" .. AREA .. "/ROADMAP/tasks/copied_conf(1).md"
    H.write(copy, read(y))
    local whole = tree()
    for _, dry in ipairs({ { "--dry-run" }, {} }) do
      local argv = { "merge", "--new=" .. AREA, "Round copies", x, y }
      vim.list_extend(argv, dry)
      local res = run(argv)
      ok(res.code ~= 0, "refused: " .. res.out)
      has(res.out .. res.err, "conflict copy")
      eq(tree(), whole, "nothing written")
    end
    os.remove(copy)
  end

  -- ── what the command takes ──
  eq(run({ "merge" }).code, 2, "no arguments")
  eq(run({ "merge", "--new=" .. AREA, "Only one", good1 }).code, 2, "a new round needs two")
  eq(run({ "merge", "--new=nope.nvim", "X", good1, good2 }).code, 2, "unknown area")
  eq(run({ "merge", "lib.nvim/nope", good1 }).code, 2, "unknown target")
  eq(run({ "merge", "--new=" .. AREA, "X", good1, good1 }).code, 2, "the same task twice")

  -- the pure helpers
  eq(merge.repoint({ "a/x", "a/y" }, { ["a/x"] = "a/r" }, "a/z"), { "a/r", "a/y" })
  eq(
    merge.repoint({ "a/x", "a/y" }, { ["a/x"] = "a/r", ["a/y"] = "a/r" }, "a/z"),
    { "a/r" },
    "once"
  )
  eq(merge.repoint({ "a/x" }, { ["a/x"] = "a/r" }, "a/r"), {}, "never itself")
  eq(merge.repoint({ "a/q" }, { ["a/x"] = "a/r" }, "a/z"), nil, "nothing changes")
  has(
    merge.insert_note("# P\n\n## Notizen\n\nold\n\n## Rest\n\nx\n", "- note\n"),
    "old\n- note\n\n## Rest"
  )
  has(merge.insert_note("# P\n", "- note\n"), "## Notizen\n\n- note")
end
