-- TESTS/tasks_model_field_spec.lua -- `model:`, the model family a task recommends: one word, stored lower case; an
-- unknown word is kept and only hinted; `list --model` is exact while `next --model` also offers the tasks without a
-- recommendation; a task without the field has the key nowhere.

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has, lacks = H.eq, H.ok, H.has, H.lacks
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local api = require("tasks_nvim.api")
  local check = require("tasks_nvim.check")
  local cli = require("tasks_nvim.cli")
  local model = require("tasks_nvim.model")
  local mutate = require("tasks_nvim.mutate")
  local scan = require("tasks_nvim.scan")

  local TODAY = "2026-12-25"
  local root = F.vault(H)
  local o = { root = root, today = TODAY, checkpoint_dir = H.tmpdir() .. "/cp" }

  ---@param argv string[]
  local function run(argv)
    local out, err = {}, {}
    local args = vim.list_extend(vim.deepcopy(argv), { "--vault=" .. root, "--today=" .. TODAY })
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
  local function new(title, extra)
    local opts = vim.tbl_extend("force", o, { title = title }, extra or {})
    return assert(mutate.new("lib.nvim", opts)).id
  end
  local function task_of(id)
    return assert(scan.find(id, { root = root }))
  end
  local function text_of(id)
    return H.read(task_of(id).path)
  end
  local function call(method, params)
    local request = vim.json.encode({ params = params or vim.empty_dict() })
    local text = api.call(method, request, { root = root, today = TODAY })
    return vim.json.decode(text)
  end
  ---The ids of a document's `items`, sorted.
  local function ids(entries)
    local out = {}
    for _, e in ipairs(entries or {}) do
      out[#out + 1] = e.id
    end
    table.sort(out)
    return out
  end

  -- ── the word ───────────────────────────────────────────────────────────────
  eq(model.MODELS, { "fable", "opus", "sonnet", "haiku", "gpt", "gemini", "local" })
  eq(model.model_word(" Sonnet "), "sonnet")
  eq(model.model_word("llama3.1:8b_q-4"), "llama3.1:8b_q-4")
  eq(model.model_word(("a"):rep(64)), ("a"):rep(64))
  for _, bad in ipairs({ "", "   ", "two words", "a,b", "a/b", "none", "NONE", ("a"):rep(65), "ä" }) do
    eq(model.model_word(bad), nil, "no word: " .. bad)
  end
  eq(model.model_word({ "opus" }), nil, "a list is not one word")
  eq(model.model_filter_word("NoNe"), "none")
  -- a full model name is its family, in a task and in a filter
  eq(model.model_word("claude-opus-5-6"), "opus")
  eq(model.model_word("claude-code:Sonnet"), "sonnet")
  eq(model.model_filter_word("claude-haiku-5-5"), "haiku")

  -- ── new and set ────────────────────────────────────────────────────────────
  local plain = new("Plain")
  local opus = new("For opus", { model = "OPUS" })
  local sonnet = new("For sonnet")
  lacks(text_of(plain), "model:", "nothing is guessed")
  has(text_of(opus), "\nmodel: opus\n", "stored lower case")
  local set = run({ "set", sonnet, "model=Sonnet" })
  eq(set.code, 0, set.err)
  has(text_of(sonnet), "\nmodel: sonnet\n")

  local made = run({ "new", "lib.nvim", "Cli made", "--model=Haiku" })
  eq(made.code, 0, made.err)
  local cli_made = assert(made.out:match("created\t([^\t]+)\t"))
  has(text_of(cli_made), "\nmodel: haiku\n")

  for _, bad in ipairs({ "two words", "a,b", "none", "   " }) do
    eq(mutate.set(plain, { model = bad }, o), nil, "set refuses: " .. bad)
    eq(mutate.new("lib.nvim", vim.tbl_extend("force", o, { title = "No", model = bad })), nil)
  end
  eq(mutate.set(plain, { model = { "opus", "sonnet" } }, o), nil, "set refuses a list")
  local refused = run({ "new", "lib.nvim", "Never", "--model=none" })
  eq(refused.code, 1)
  has(refused.err, "reserved for the filter")
  eq(run({ "set", plain, "model=none" }).code ~= 0, true)
  lacks(text_of(plain), "model:")

  -- an unknown word is kept, and the empty value removes the key
  assert(mutate.set(plain, { model = "Grok-4:fast" }, o))
  has(text_of(plain), "grok-4:fast")
  eq(task_of(plain).model, "grok-4:fast", "the word reads back")
  eq(run({ "set", plain, "model=" }).code, 0)
  lacks(text_of(plain), "model:", "removed")
  eq(task_of(plain).model, nil)

  -- ── the write door ─────────────────────────────────────────────────────────
  local function apply(list)
    local request = vim.json.encode({ ops = list })
    local doc = vim.json.decode((api.call("ops", request, { root = root, today = TODAY })))
    eq(doc.kind, "tasks.result", "OPS " .. tostring(doc.message))
    return doc.results
  end
  local made_by_door = apply({
    { op = "new", area = "lib.nvim", title = "Door made", fields = { model = "Gemini" } },
    { op = "set", id = plain, patch = { model = "GPT" } },
  })
  ok(made_by_door[1].ok and made_by_door[2].ok, vim.inspect(made_by_door))
  has(text_of(made_by_door[1].id), "\nmodel: gemini\n")
  has(text_of(plain), "\nmodel: gpt\n")
  eq(apply({ { op = "set", id = plain, patch = { model = "two words" } } })[1].ok, false)
  eq(
    apply({ { op = "new", area = "lib.nvim", title = "Door no", fields = { model = "none" } } })[1].ok,
    false
  )
  ok(apply({ { op = "set", id = plain, patch = { model = vim.NIL } } })[1].ok)
  lacks(text_of(plain), "model:")

  -- ── show and the documents ─────────────────────────────────────────────────
  has(run({ "show", opus }).out, "model: opus")
  lacks(run({ "show", plain }).out, "model:")
  eq(call("task", { id = opus }).task.model, "opus")
  eq(call("task", { id = plain }).task.model, nil)
  local listed = vim.json.decode(run({ "list", "lib.nvim", "--format=json" }).out)
  local seen = {}
  for _, e in ipairs(listed.items) do
    seen[e.id] = e
  end
  eq(seen[opus].model, "opus")
  eq(seen[plain].model, nil)
  ok(seen[plain].id ~= nil, "the plain task is listed, only without the key")

  -- ── list is exact ──────────────────────────────────────────────────────────
  local function listed_ids(value)
    local r = run({ "list", "lib.nvim", "--model=" .. value, "--format=ids" })
    eq(r.code, 0, r.err)
    local out = vim.split(vim.trim(r.out), "%s+", { trimempty = true })
    table.sort(out)
    return out
  end
  local function sorted(list)
    table.sort(list)
    return list
  end
  eq(listed_ids("OPUS"), { opus }, "no task without a recommendation, and case makes no difference")
  eq(listed_ids("opus,sonnet"), sorted({ opus, sonnet }))
  local without = listed_ids("none")
  ok(vim.tbl_contains(without, plain), "none: the tasks without the field")
  ok(not vim.tbl_contains(without, opus) and not vim.tbl_contains(without, sonnet))
  local with_none = listed_ids("opus,None")
  ok(vim.tbl_contains(with_none, opus) and vim.tbl_contains(with_none, plain))
  ok(not vim.tbl_contains(with_none, sonnet))
  eq(run({ "list", "--model=two words" }).code, 2)
  eq(run({ "list", "--model=" }).code, 2)
  eq(ids(call("list", { area = "lib.nvim", model = { "Sonnet" } }).items), { sonnet })
  eq(
    ids(call("list", { area = "lib.nvim", model = { "opus", "sonnet" } }).items),
    sorted({ opus, sonnet })
  )
  eq(call("list", { model = { "a,b" } }).code, "invalid_argument")

  -- ── next: the family or no recommendation ──────────────────────────────────
  ---Every task `next` offers (the pick, the runners-up and the AI queue).
  local function offered(params)
    local doc = call("next", vim.tbl_extend("force", { area = "lib.nvim", n = 10 }, params))
    eq(doc.kind, "tasks.next", vim.inspect(doc))
    local set_of = {}
    for _, e in ipairs(vim.list_extend({ doc.task }, doc.alternatives or {})) do
      set_of[e.id] = true
    end
    for _, e in ipairs(doc.cdx or {}) do
      set_of[e.id] = true
    end
    return set_of, doc
  end
  -- few candidates, so that all of them fit in the answer
  for _, t in ipairs(scan.open_tasks({ root = root })) do
    if not vim.tbl_contains({ plain, opus, sonnet }, t.id) then
      assert(mutate.set(t.id, { status = "parked" }, o))
    end
  end
  local all, all_doc = offered({})
  eq(all_doc.left_out_model, nil)
  ok(all[plain] and all[opus] and all[sonnet], "without --model nothing changes")
  local for_sonnet, sonnet_doc = offered({ model = "SONNET" })
  eq(sonnet_doc.left_out_model, 1, "the document says how many are for another model")
  ok(for_sonnet[sonnet], "the family")
  ok(for_sonnet[plain], "and every task without a recommendation")
  ok(not for_sonnet[opus], "not another family")
  local for_none, none_doc = offered({ model = "none" })
  eq(none_doc.left_out_model, 2)
  ok(for_none[plain] and not for_none[opus] and not for_none[sonnet], "none: only without")
  eq(call("next", { model = "two words" }).code, "invalid_argument")
  local text = run({ "next", "lib.nvim", "--model=sonnet" })
  eq(text.code, 0, text.err)
  lacks(text.out, opus)
  has(text.out, "recommended for another model")
  eq(run({ "next", "--model=a,b" }).code, 2)
  local json =
    vim.json.decode(run({ "next", "lib.nvim", "--model=sonnet", "--format=json", "--n=10" }).out)
  lacks(vim.json.encode(json), opus)

  -- ── only a hint ────────────────────────────────────────────────────────────
  local function findings_of(id)
    local result = check.run({ root = root, today = TODAY })
    local out = { findings = {}, hints = {} }
    for _, key in ipairs({ "findings", "hints" }) do
      for _, f in ipairs(result[key] or {}) do
        if f.id == id and f.code:find("model", 1, true) then
          out[key][#out[key] + 1] = f.code
        end
      end
    end
    return out
  end
  eq(findings_of(opus), { findings = {}, hints = {} }, "a known family says nothing")
  eq(findings_of(plain), { findings = {}, hints = {} }, "no field says nothing")
  assert(mutate.set(opus, { model = "grok" }, o))
  eq(findings_of(opus), { findings = {}, hints = { "unknown-model" } }, "a hint, never a finding")

  -- a value in a file that is no word: the task stays readable
  for _, written in ipairs({ "two words", "none", "[opus, sonnet]" }) do
    local path = task_of(sonnet).path
    H.write(path, (H.read(path):gsub("\nmodel: [^\n]*\n", "\nmodel: " .. written .. "\n", 1)))
    local t = task_of(sonnet)
    eq(t.model, nil, written)
    ok(t.valid ~= false and #(t.errors or {}) == 0, "readable: " .. written)
    eq(findings_of(sonnet), { findings = {}, hints = { "bad-model" } }, written)
    eq(call("task", { id = sonnet }).task.model, nil)
    ok(vim.tbl_contains(listed_ids("none"), sonnet), "counts as without: " .. written)
  end

  -- a finished task keeps it, and the list of finished tasks names it
  assert(mutate.done(opus, vim.tbl_extend("force", o, { by = "chat" })))
  local finished = call("finished", { area = "lib.nvim" })
  local by_id = {}
  for _, e in ipairs(finished.items) do
    by_id[e.id] = e
  end
  eq(by_id[opus].model, "grok")
  for id, e in pairs(by_id) do
    if id ~= opus then
      eq(e.model, nil, "no key without the field: " .. id)
    end
  end
  eq(call("task", { id = opus, finished = true }).task.model, "grok")
  eq(vim.trim(run({ "list", "--done", "--model=grok", "--format=ids" }).out), opus)

  -- ── the capability and the brief ───────────────────────────────────────────
  ok(vim.tbl_contains(call("hello").capabilities, "task_model"))
  has(run({ "agent-brief" }).out, "next --model=")
end
