-- TESTS/tasks_time_point_spec.lua -- time on a learning point by its key or position (`point` of `time_add` and
-- `time_set`): a point without a key gets one, the path file and the day file change together or not at all.
-- @scans-data (what it lists is a fixture vault in a temp folder)

---@diagnostic disable: need-check-nil, param-type-mismatch, duplicate-set-field
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local check = require("tasks_nvim.check")
  local cli = require("tasks_nvim.cli")
  local fsio = require("tasks_nvim.fsio")
  local lernbaum = require("tasks_nvim.lernbaum")
  local ops = require("tasks_nvim.ops")
  local promote = require("tasks_nvim.promote")

  local root = F.vault(H)
  local AREA, DAY, P = "lib.nvim", "2026-12-07", "lib.nvim/rust"
  local path_file = root .. "/lib.nvim/ROADMAP/paths/rust.md"
  local day_file = root .. "/lib.nvim/STUDY/" .. DAY .. ".md"
  local original = table.concat({
    "---",
    "title: Rust",
    "status: doing",
    "areas: [lib.nvim]",
    "updated: " .. DAY,
    "---",
    "",
    "## Lernpunkte",
    "",
    "- [ ] Ownership {#own}",
    "  - [ ] [Traits & `impl`](https://doc.rust-lang.org/) {xp=5}",
    "    > a note",
    "- [~] Own – Grund: enough",
    "- [ ] 1984",
    "- [ ] Twice {#two}",
    "- [ ] Again {#two}",
    "- [ ] Bad {#No_Slug}",
    "",
  }, "\n")
  local function reset()
    H.write(path_file, original)
    if vim.uv.fs_stat(day_file) then
      assert(os.remove(day_file))
    end
  end
  local function run(op, dry)
    local res, err = ops.run({ ops = { op }, dry_run = dry }, { root = root, today = DAY })
    ok(res, vim.inspect(err))
    return res.results[1]
  end
  local function add(point, more, dry)
    local op = {
      op = "time_add",
      calendar = "study",
      area = AREA,
      date = DAY,
      entry = { start = "19:00", ["end"] = "20:00", type = "training", path = P },
      point = point,
    }
    return run(vim.tbl_extend("force", op, more or {}), dry)
  end
  local function untouched(why)
    eq(H.read(path_file), original, why)
    eq(vim.uv.fs_stat(day_file), nil, why)
  end

  -- ── the key: the way a promotion gives it, never digits alone ──
  local tree = lernbaum.parse("## Lernpunkte\n\n- [ ] A {#own}\n- [ ] B {#punkt-1984}\n")
  eq(promote.free_key(tree, "Own"), "own-2")
  eq(promote.free_key(tree, "1984"), "punkt-1984-2", "digits would read as a position")

  -- ── a point without a key gets one, in both files ──
  reset()
  local a = add("#2")
  ok(a.ok, vim.inspect(a))
  local key = a.linked.key
  eq(key, "traits-impl")
  eq({ a.linked.id, a.linked.changed, a.linked.line }, { P, true, 5 })
  eq(a.linked.etag_after, fsio.etag(H.read(path_file)))
  eq(a.changed_ids, { AREA .. "/STUDY/" .. DAY, P })
  eq(
    H.read(path_file),
    (original:gsub("{xp=5}", "{xp=5} {#traits-impl}")),
    "one line of the path changed, nothing else"
  )
  has(H.read(day_file), "- 19:00-20:00 training {path=lib.nvim/rust#traits-impl}\n")
  for _, f in ipairs(assert(check.run({ root = root, areas = { AREA }, today = DAY })).findings) do
    ok(f.code ~= "time-path-dangling", f.message)
  end
  -- the way back takes the entry, the key stays; a second link finds it and leaves the path file alone
  ok(run(a.inverse).ok)
  eq(vim.uv.fs_stat(day_file), nil)
  local keyed = H.read(path_file)
  has(keyed, "{#traits-impl}")
  for _, point in ipairs({ "#2", key, "#" .. key }) do
    local again = add(point)
    ok(again.ok, vim.inspect(again))
    eq({ again.linked.key, again.linked.changed }, { key, false }, point)
    eq(#again.changed_ids, 1)
    eq(H.read(path_file), keyed)
    ok(run(again.inverse).ok)
  end

  -- a key that is taken, a closed point with its reason
  reset()
  a = add("#3")
  eq(a.linked.key, "own-2")
  has(H.read(path_file), "- [~] Own – Grund: enough {#own-2}\n")

  -- ── time_set: the path is in the patch, the inverse gives the old one back ──
  reset()
  a = add(nil, { entry = { start = "19:00", ["end"] = "20:00", type = "training" } })
  ok(a.ok, vim.inspect(a))
  eq(a.linked, nil)
  local plain = H.read(day_file)
  local s = run({ op = "time_set", id = a.id, patch = { path = P }, point = "#4" })
  ok(s.ok, vim.inspect(s))
  eq(s.linked.key, "punkt-1984")
  has(H.read(day_file), "{path=lib.nvim/rust#punkt-1984}")
  ok(run(s.inverse).ok)
  eq(H.read(day_file), plain)

  -- ── a dry run says what would be and writes nothing ──
  reset()
  a = add("#2", nil, true)
  ok(a.ok, vim.inspect(a))
  eq({ a.linked.key, a.linked.changed, a.linked.etag_after }, { key, true, nil })
  eq(a.changed_ids, {})
  untouched("a dry run")

  -- ── what is refused leaves both files as they were ──
  local etag = fsio.etag(original)
  for _, c in ipairs({
    { "not_found", "#99" },
    { "not_found", "nope" },
    { "invalid_argument", "" },
    { "invalid_argument", "#5", ok = true },
    { "invalid_argument", "#6" },
    { "invalid_argument", "#7" },
    { "conflict", "#2", { path_if_match = "sha256:0000000000000000" } },
    { "conflict", "#2", { path_if_match = etag, if_match = "sha256:0000000000000000" } },
    { "invalid_argument", nil, { path_if_match = etag } },
    {
      "invalid_argument",
      "#2",
      { entry = { start = "19:00", ["end"] = "20:00", type = "training" } },
    },
    {
      "invalid_argument",
      "#2",
      { entry = { start = "19:00", ["end"] = "20:00", type = "training", path = P .. "#own" } },
    },
    {
      "not_found",
      "#2",
      { entry = { start = "19:00", ["end"] = "20:00", type = "training", path = "lib.nvim/none" } },
    },
    {
      "invalid_argument",
      "#2",
      { entry = { start = "19:00", ["end"] = "18:00", type = "training", path = P } },
    },
  }) do
    local r = add(c[2], c[3])
    if c.ok then
      ok(r.ok, "the first point of a key given twice is the one it names")
      reset()
    else
      eq(r.ok, false, vim.inspect(c))
      eq(r.error.code, c[1], vim.inspect({ c, r.error }))
      untouched(vim.inspect(c))
    end
  end
  a = add("#2", { path_if_match = etag, if_match = "" })
  ok(a.ok, "both on the version read: " .. vim.inspect(a))

  -- ── the second write fails: the first is taken back, and what cannot be taken back is said ──
  local real = fsio.write_atomic
  for _, stuck in ipairs({ false, true }) do
    reset()
    local writes = 0
    fsio.write_atomic = function(p, text)
      if p:find("/STUDY/", 1, true) then
        return nil, "disk full"
      end
      writes = writes + 1
      if stuck and writes == 2 then
        return nil, "disk full"
      end
      return real(p, text)
    end
    local ran, r = pcall(add, "#2")
    fsio.write_atomic = real
    ok(ran, tostring(r))
    eq(r.ok, false)
    has(r.error.message, "disk full")
    eq(writes, 2, "the key was written and taken back")
    eq(H.read(path_file) == original, not stuck)
    eq(r.error.message:find("keeps the change made for it", 1, true) ~= nil, stuck)
    eq(vim.uv.fs_stat(day_file), nil)
  end

  -- ── the commands ──
  reset()
  local function tasks(...)
    local out, err = {}, {}
    local args = vim.list_extend({ "time" }, { ... })
    local code = cli.run(vim.list_extend(args, { "--vault=" .. root, "--today=" .. DAY }), {
      out = function(x)
        out[#out + 1] = x
      end,
      err = function(x)
        err[#err + 1] = x
      end,
    })
    return code, table.concat(out), table.concat(err)
  end
  local new = { "add", AREA, DAY, "19:00-20:00", "training", "--calendar=study", "--path=" .. P }
  local code, _, err =
    tasks(unpack(vim.list_extend(vim.list_slice(new), { "--point=#2", "--dry-run" })))
  eq(code, 0, err)
  has(err, "would get the key: lib.nvim/rust#traits-impl")
  untouched("a dry run of the command")
  code, _, err = tasks(unpack(vim.list_extend(vim.list_slice(new), { "--point=#2" })))
  eq(code, 0, err)
  has(err, "got the key: lib.nvim/rust#traits-impl")
  code, _, err = tasks("set", "lib.nvim/STUDY/" .. DAY .. "#1", "--path=" .. P, "--point=own")
  eq(code, 0, err)
  eq(err, "", "a point that had its key is no news")
  has(H.read(day_file), "{path=lib.nvim/rust#own}")
  code, _, err = tasks("list", "--point=own")
  eq(code, 2)
  has(err, "--point belongs to")
end
