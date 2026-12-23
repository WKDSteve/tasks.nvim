-- TESTS/tasks_merge_continue_spec.lua -- `tasks merge`, the call that continues one that stopped half way: the plans of
-- the members that were finished before the stop still get their note, a member that joins a round later is named in the
-- plan too, and a member whose acceptance changed since it was copied is refused instead of finished (a box ticked in
-- the round is no such change). A box counts with every list marker. The command itself: tasks_merge_spec.
-- @scans-data: the spec lists its fixture vault in the temp folder only

---@diagnostic disable: need-check-nil
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has, lacks = H.eq, H.ok, H.has, H.lacks
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local cli = require("tasks_nvim.cli")
  local fsio = require("tasks_nvim.fsio")
  local ops = require("tasks_nvim.ops")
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

  local real_run = ops.run
  local r

  -- ── a call that stopped is continued with everything the first one owed ──
  ---Run `argv` and stop it at the `nth` finish of a member.
  local function stop_at(nth, argv)
    local n = 0
    ops.run = function(params, opts)
      if params.ops[1].op == "done" then
        n = n + 1
        if n == nth then
          return nil, "simulated stop"
        end
      end
      return real_run(params, opts)
    end
    local res = run(argv)
    ops.run = real_run
    eq(res.code, 1, res.err)
    return res
  end
  ---The id of the open task with `title`.
  local function titled(title)
    for _, t in ipairs(scan.all({ root = root })) do
      if t.title == title then
        return t.id
      end
    end
  end
  local function plan_with_keeper(title, slug)
    local p = assert(plans.new(AREA, vim.tbl_extend("force", o, { title = title })))
    F.task(
      H,
      root,
      AREA,
      slug,
      F.meta("Keeper " .. slug, "open", { { "plan", p.id } }),
      "\n## Akzeptanz\n\n- [ ] k\n"
    )
    return p.id, root .. "/" .. AREA .. "/ROADMAP/plans/" .. p.slug .. ".md"
  end

  -- the plan of a member that was finished before the stop gets its note from the second call
  local p1, p1_file = plan_with_keeper("Plan of the first", "p1-keeper")
  local p2, p2_file = plan_with_keeper("Plan of the second", "p2-keeper")
  local n1 = acceptance("n-one", { { "plan", p1 } })
  local n2 = acceptance("n-two", { { "plan", p2 } })
  local n3 = acceptance("n-three", { { "plan", p2 } })
  local call = { "merge", "--new=" .. AREA, "Notes owed", n1, n2, n3 }
  stop_at(2, call)
  local owed = titled("Notes owed")
  ok(not is_open(n1) and is_open(n2), "stopped after the first member")
  lacks(H.read(p1_file), "übernimmt")
  local dry = run(vim.list_extend(vim.deepcopy(call), { "--dry-run" }))
  has(dry.out, "would-note\t" .. p1, "the dry run names the note that is owed")
  has(dry.out, "would-note\t" .. p2)
  r = run(call)
  eq(r.code, 0, r.err)
  has(H.read(p1_file), ("`%s` übernimmt `%s`\n"):format(owed, n1))
  -- (n-two and n-three share a plan the round has not: it is theirs, not the one of the round)
  has(H.read(p2_file), ("`%s` übernimmt `%s`, `%s`\n"):format(owed, n2, n3))
  -- a stop after the last finish: nothing is open any more, the notes are still owed
  local q1 = acceptance("q-one", { { "plan", p1 } })
  local q2 = acceptance("q-two", { { "plan", p2 } })
  call = { "merge", "--new=" .. AREA, "Notes owed late", q1, q2 }
  local real_write = fsio.write_atomic
  fsio.write_atomic = function(path, ...)
    if path == p1_file then
      return nil, "simulated stop"
    end
    return real_write(path, ...)
  end
  r = run(call)
  fsio.write_atomic = real_write
  eq(r.code, 1, r.err)
  ok(not is_open(q1) and not is_open(q2), "every member was finished before the stop")
  r = run(call)
  eq(r.code, 0, r.err)
  local late = titled("Notes owed late")
  has(H.read(p1_file), ("`%s` übernimmt `%s`\n"):format(late, q1))
  has(H.read(p2_file), ("`%s` übernimmt `%s`\n"):format(late, q2))
  local settled = tree()
  r = run(call)
  eq(r.code, 0, r.err)
  lacks(r.out, "noted\t")
  eq(tree(), settled, "the notes are written once")

  -- a later member of a round the plan already has a note about gets its own, and only its own
  local l1 = acceptance("l-one", { { "plan", p1 } })
  local l2 = acceptance("l-two", { { "plan", p1 } })
  -- (its id stands in the plan already, as a mention that is no note)
  H.write(p1_file, H.read(p1_file) .. "\nSee `" .. l2 .. "` too.\n")
  local l_t = acceptance("l-target", nil)
  eq(run({ "merge", l_t, l1 }).code, 0)
  r = run({ "merge", l_t, l1, l2 })
  eq(r.code, 0, r.err)
  local p1_text = H.read(p1_file)
  has(p1_text, ("`%s` übernimmt `%s`\n"):format(l_t, l1))
  has(p1_text, ("`%s` übernimmt `%s`\n"):format(l_t, l2))

  -- ── the acceptance of a member changed between the stop and the second call: it says so instead of losing it ──
  local s1 = acceptance("s-one", nil, "### Part\n\n- [ ] first of two\n  more\n- [ ] second of two")
  local s2 = acceptance("s-two", nil)
  call = { "merge", "--new=" .. AREA, "Changed", s1, s2 }
  stop_at(1, call)
  local round_id = titled("Changed")
  local dry_call = vim.list_extend(vim.deepcopy(call), { "--dry-run" })
  local function put(id, text)
    H.write(root .. "/" .. AREA .. "/ROADMAP/tasks/" .. id:match("/(.+)$") .. ".md", text)
  end
  local function edit(id, from, to)
    local text = read(id)
    local at, stop = text:find(from, 1, true)
    ok(at, "the text to change is there: " .. from)
    put(id, text:sub(1, at - 1) .. to .. text:sub(stop + 1))
  end
  eq(run(dry_call).code, 0, "unchanged: the call would go on")
  local own = read(s1)
  for _, case in ipairs({
    { "- [ ] second of two", "- [ ] second of two, on the phone" }, -- a point reworded
    { "- [ ] second of two", "- [ ] second of two\n- [ ] a third" }, -- one more
    { "\n- [ ] second of two", "" }, -- one less
    { "- [ ] first of two", "- [x] first of two" }, -- one done
    { "  more", "  less" }, -- the text under a point
  }) do
    edit(s1, case[1], case[2])
    r = run(dry_call)
    eq(r.code, 1, case[2])
    has(r.err, "refused\t" .. s1)
    has(r.err, "its acceptance is not the one that stands in " .. round_id)
    lacks(r.err, "refused\t" .. s2)
    put(s1, own)
  end
  -- work in the round between the two calls is no change of the member
  edit(round_id, "- [ ] first of two", "- [x] first of two")
  edit(round_id, "- [ ] second of two", "- [-] second of two")
  eq(run(dry_call).code, 0, "ticked and dropped in the round")
  -- the same change on both sides: the call would go on
  edit(s1, "second of two", "second, on the phone")
  local before = tree()
  r = run(call)
  eq(r.code, 1, r.err)
  eq(tree(), before, "refused: nothing is written, the member stays open")
  edit(round_id, "second of two", "second, on the phone")
  eq(run(dry_call).code, 0, "both say the same again")
  -- or the text of the round is meant: with a reason, and the reason lands in the round
  edit(s1, "on the phone", "on the tablet")
  r = run(vim.list_extend(vim.deepcopy(call), { "--force", "--note=the round is right" }))
  eq(r.code, 0, r.err)
  has(read(round_id), "Akzeptanz von " .. s1 .. " weicht")
  has(read(round_id), "the round is right")
  ok(not is_open(s1) and not is_open(s2), "finished")

  -- changed while the call runs: not finished with a text the round does not have
  local v1 = acceptance("v-one", nil)
  local v2 = acceptance("v-two", nil)
  ops.run = function(params, opts)
    if params.ops[1].op == "done" and params.ops[1].id == v1 then
      local file = root .. "/" .. AREA .. "/ROADMAP/tasks/v-two.md"
      H.write(file, (H.read(file):gsub("and also v%-two", "and also this")))
    end
    return real_run(params, opts)
  end
  r = run({ "merge", "--new=" .. AREA, "Changed on the way", v1, v2 })
  ops.run = real_run
  eq(r.code, 1, r.err)
  has(r.err, v2)
  has(r.err, "changed")
  ok(is_open(v2), "the member with the new text stays open")

  -- ── a box is a box, whatever its list looks like ──
  local lists = {
    "* [ ] star a\n* [ ] star b",
    "+ [ ] plus a",
    "1. [ ] first\n2. [ ] second",
    "1) [ ] first",
    "-   [ ] wide",
  }
  call = { "merge", "--new=" .. AREA, "Boxes" }
  for i, list in ipairs(lists) do
    call[#call + 1] = acceptance("box-" .. i, nil, list)
  end
  call[#call + 1] = acceptance("no-box", nil, "just words")
  r = run(call)
  eq(r.code, 0, r.err)
  local boxes = read(titled("Boxes"))
  for i, list in ipairs(lists) do
    has(boxes, ("Herkunft: `%s/box-%d`\n\n%s\n\n### "):format(AREA, i, list))
  end
  has(boxes, ("Herkunft: `%s/no-box`\n\n- [ ] "):format(AREA))
  local ticked = acceptance("all-ticked", nil, "1. [x] done\n* [X] done too")
  r = run({ "merge", "--new=" .. AREA, "All ticked", ticked, acceptance("not-ticked", nil) })
  eq(r.code, 1, r.err)
  has(r.err, "every box is ticked")
end
