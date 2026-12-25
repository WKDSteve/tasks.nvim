-- TESTS/tasks_intent_modes_spec.lua -- the modes `ai-draft` and `agent` of an intent `wkd-intent/1` in the editor
-- (`:Tasks intent`): who takes them, what a draft may change, when the plain form opens, and when an agent gets the task.
-- The AI side is a stand-in throughout; no model and no ai-desktop is asked.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok, has, lacks = H.eq, H.ok, H.has, H.lacks
  local here = vim.fs.dirname(debug.getinfo(1, "S").source:sub(2))
  local F = dofile(here .. "/fixture.lua")
  local intent = require("tasks_nvim.intent")
  local find = require("tasks_nvim.find")
  local cmd = require("tasks_nvim.ui.cmd")
  local confirm = require("tasks_nvim.ui.confirm")
  local app = require("tasks_nvim.open_app")
  local vault = require("tasks_nvim.vault")

  ---@param mode string
  ---@param change? fun(doc: table)
  ---@return table
  local function doc_of(mode, change)
    local doc = vim.json.decode(H.read(here .. "/intent/tasks.new.json"))
    doc.mode = mode
    doc.finding.area = "lib.nvim"
    if change then
      change(doc)
    end
    return doc
  end

  -- ── who takes which mode ───────────────────────────────────────────────────
  for _, mode in ipairs({ "ai-draft", "agent" }) do
    local text = vim.json.encode(doc_of(mode))
    eq(#(intent.check(text)), 1, "the engine alone refuses " .. mode)
    eq((intent.check(text, intent.MODES)), {}, "the editor takes " .. mode)
    local show = vim.json.decode(H.read(here .. "/intent/tasks.show.json"))
    show.mode = mode
    has(
      table.concat((intent.check(vim.json.encode(show), intent.MODES)), "; "),
      "tasks.show only knows mode form"
    )
  end
  eq(intent.handshake().modes, { "form" }, "the handshake speaks for the engine")

  -- ── characters nobody sees are refused, as in the answer of a model ────────
  for name, bytes in pairs({
    ["U+200C"] = "\226\128\140", -- zero width non-joiner, the neighbour of the joiner
    ["U+200B"] = "\226\128\139", -- zero width space
    ["U+202E"] = "\226\128\174", -- right-to-left override
    ["U+2066"] = "\226\129\166", -- left-to-right isolate
    ["U+FEFF"] = "\239\187\191", -- byte order mark
  }) do
    local hidden = doc_of("form", function(d)
      d.finding.excerpt = "a" .. bytes .. "b"
    end)
    eq((intent.check(vim.json.encode(hidden))), {
      "a field holds the invisible character " .. name,
    })
  end
  local umlaut = doc_of("form", function(d)
    d.finding.excerpt = "gr\195\188n \226\156\147\n\tzweite Zeile"
  end)
  eq((intent.check(vim.json.encode(umlaut))), {}, "other characters stay")
  -- U+200D passes wherever it stands, as in the reference of appkit: as text (command line, hub, editor) and decoded (API)
  local joiner = "\226\128\141"
  for _, words in ipairs({
    "\240\159\145\169" .. joiner .. "\240\159\146\187 fails",
    "a" .. joiner .. "b",
  }) do
    local joined = doc_of("form", function(d)
      d.finding.title = words
      d.finding.excerpt = words
    end)
    eq((intent.check(vim.json.encode(joined))), {}, "U+200D in a text")
    eq((intent.check(joined)), {}, "U+200D in a decoded document")
  end
  local draft = require("tasks_nvim.draft")
  has(
    draft.text_error("a" .. joiner .. "b", true),
    "U+200D",
    "the answer of a model is held as before"
  )

  -- ── the text for the model ─────────────────────────────────────────────────
  local text = intent.draft_text(doc_of("ai-draft").finding)
  has(text, "parse_spec: an empty line ends the list")
  has(text, "expected 2 items, got 1")
  has(text, "Place: TESTS/parse_spec.lua:12")
  has(text, "Reproduce: scripts/test.sh --file parse_spec")
  local bare = intent.draft_text({ title = " ", excerpt = "", where = vim.NIL, repro = vim.NIL })
  ok(bare:find("%S") ~= nil, "never empty")
  lacks(bare, "Place:")
  lacks(bare, "Reproduce:")

  local root = F.vault(H)
  local saved = {
    open = cmd.form_open,
    choose = confirm.choose,
    after_new = app.after_new,
    notify = vim.notify,
  }
  local told, opened, asked, handed = {}, {}, {}, {}
  local answer = true
  vault.set_root(root)
  vim.notify = function(msg)
    told[#told + 1] = msg
  end
  cmd.form_open = function(o)
    opened[#opened + 1] = o
  end
  confirm.choose = function(_, _, cb)
    cb(1)
  end
  app.after_new = function() end

  local file = H.tmpdir() .. "/intent.json"
  ---@param doc table
  ---@param extra? table
  local function take(doc, extra)
    told, opened, asked, handed = {}, {}, {}, {}
    H.write(file, vim.json.encode(doc))
    cmd.intent(
      { args = { file = file }, rest = {}, kv = {}, flags = {} },
      vim.tbl_extend("force", {
        state = { on = true, setting = "auto" },
        ai_desktop = { installed = true, running = true },
        ai_nvim = false,
        record = { port = 1, pid = 1, instance = "" },
        choices = {
          areas = { "lib.nvim", "cascade.nvim" },
          kinds = { "bug", "feature" },
          tags = { "ui" },
          categories = { "ux" },
          plans = { "ALL/plan" },
        },
        confirm = function(msg, _, cb)
          asked[#asked + 1] = msg
          cb(answer)
        end,
        hand_over = function(payload, cb)
          handed[#handed + 1] = payload
          local status = payload.mode == "prefill" and "prefilled" or "running"
          cb(nil, { job_id = "0123456789abcdef", status = status, private = true })
        end,
        watch = function(_, _, on_end)
          on_end(nil, {
            status = "done",
            draft = {
              title = "Drafted",
              area = "cascade.nvim",
              kind = "feature",
              prio = 1,
              effort = "S",
              value = 4,
              tags = { "ui" },
              category = { "ux" },
              plan = "ALL/plan",
              summary = "Why",
              acceptance = { "It passes" },
              dropped = {},
            },
          })
        end,
      }, extra or {})
    )
  end

  local ran, failed = pcall(function()
    local draft_doc = doc_of("ai-draft")
    local plain_title = draft_doc.finding.title

    -- ── ai-draft: the words from the draft, the rest from the finding ────────
    take(draft_doc)
    eq(#asked, 1, "asked once")
    has(asked[1], "text of testing")
    has(handed[1].markdown, "Place: TESTS/parse_spec.lua:12")
    eq(#opened, 1)
    local o = opened[1]
    eq(o.title, "Drafted")
    eq(o.summary, "Why")
    eq(o.sections.acceptance, "- [ ] It passes")
    eq(o.ticks.effort, "S")
    eq(o.ticks.value, "4")
    eq(o.area, "lib.nvim", "the area of the finding stays")
    eq(o.ticks.kind, "bug", "a finding is a bug")
    eq(o.tags, "testing")
    has(o.refs, "testing-finding:" .. draft_doc.finding.fp)
    has(o.sections.context, "expected 2 items, got 1")
    eq(o.ticks.prio, nil, "a priority is not the model's to choose")
    eq(o.ticks.category, nil)
    eq(o.plan, nil)

    -- ── no draft: the plain form, once, never a dead end ─────────────────────
    answer = false
    take(draft_doc)
    eq(handed, {}, "a no sends nothing")
    eq(#opened, 1)
    eq(opened[1].title, plain_title)
    answer = true
    for name, extra in pairs({
      refused = {
        hand_over = function(_, cb)
          cb("no answer")
        end,
      },
      broken = {
        watch = function(_, _, on_end)
          on_end(nil, { status = "done", draft_error = "no block" })
        end,
      },
      failed = {
        watch = function(_, _, on_end)
          on_end(nil, { status = "failed", error = "x" })
        end,
      },
      off = { state = { on = false, setting = false } },
      nobody = { ai_desktop = { installed = true, running = false } },
    }) do
      take(draft_doc, extra)
      eq(#opened, 1, name)
      eq(opened[1].title, plain_title, name)
      ok(#told > 0, name .. ": it is said")
    end

    -- ── the vault is switched while the model drafts: the task goes where the finding was taken ─
    local other = F.vault(H)
    local switched = doc_of("ai-draft", function(d)
      d.finding.fp = "cccccccccccccccc"
    end)
    local answer_later
    take(switched, {
      watch = function(_, _, on_end)
        answer_later = on_end
      end,
    })
    eq(opened, {})
    vault.set_root(other)
    answer_later(nil, { status = "done", draft = { title = "Drafted late", dropped = {} } })
    eq(#opened, 1)
    opened[1].on_submit(
      { area = "lib.nvim", opts = { title = "Drafted late", refs = opened[1].refs } },
      nil
    )
    local late = { "testing-finding:cccccccccccccccc" }
    eq(#find.by_refs(late, { root = root }), 1, "in the vault of the finding")
    eq(#find.by_refs(late, { root = other }), 0, "not in the other one")
    vault.set_root(root)

    -- ── agent: the task first, then prepared, never run ──────────────────────
    local agent_doc = doc_of("agent", function(d)
      d.finding.fp = "aaaaaaaaaaaaaaaa"
    end)
    take(agent_doc, { state = { on = false, setting = false } })
    eq(#opened, 1)
    has(table.concat(told, "\n"), "no agent gets this task")

    take(agent_doc)
    eq(#opened, 1)
    eq(opened[1].title, plain_title)
    eq(asked, {}, "no model reads anything, so nothing is asked")
    eq(handed, {}, "nothing goes out before the task exists")
    opened[1].on_submit(
      { area = "lib.nvim", opts = { title = "For an agent", refs = opened[1].refs } },
      nil
    )
    local made = find.by_refs({ "testing-finding:aaaaaaaaaaaaaaaa" }, { root = root })
    eq(#made, 1, "the task is there")
    eq(#handed, 1)
    eq(handed[1].task_id, made[1].id)
    eq(handed[1].mode, "prefill", "prepared, not started")
    eq(handed[1].private, nil, "a public finding")

    take(doc_of("agent", function(d)
      d.finding.fp = "dddddddddddddddd"
      d.finding.class = "internal"
    end))
    opened[1].on_submit(
      { area = "lib.nvim", opts = { title = "An internal one", refs = opened[1].refs } },
      nil
    )
    eq(handed[1].private, true, "an internal finding is private for ai-desktop")

    -- the vault was switched while the form was open: the task is made, no agent gets a wrong one
    take(doc_of("agent", function(d)
      d.finding.fp = "eeeeeeeeeeeeeeee"
    end))
    vault.set_root(other)
    opened[1].on_submit(
      { area = "lib.nvim", opts = { title = "Switched away", refs = opened[1].refs } },
      nil
    )
    vault.set_root(root)
    eq(#find.by_refs({ "testing-finding:eeeeeeeeeeeeeeee" }, { root = root }), 1)
    eq(handed, {})
    has(table.concat(told, "\n"), "the vault was switched")

    -- ── a finding that has a task: that task, before any model ───────────────
    for _, mode in ipairs({ "form", "ai-draft", "agent" }) do
      agent_doc.mode = mode
      vim.cmd("enew!")
      take(agent_doc)
      eq(opened, {}, mode)
      eq(asked, {}, mode)
      eq(handed, {}, mode)
      has(vim.api.nvim_buf_get_name(0), "for-an-agent", mode)
    end

    -- mode form hands nothing to an agent
    take(doc_of("form", function(d)
      d.finding.fp = "bbbbbbbbbbbbbbbb"
    end))
    opened[1].on_submit(
      { area = "lib.nvim", opts = { title = "Only a form", refs = opened[1].refs } },
      nil
    )
    eq(#find.by_refs({ "testing-finding:bbbbbbbbbbbbbbbb" }, { root = root }), 1)
    eq(handed, {})
  end)
  cmd.form_open, confirm.choose = saved.open, saved.choose
  app.after_new, vim.notify = saved.after_new, saved.notify
  vault.set_root(nil)
  vim.cmd("enew!")
  if not ran then
    error(failed, 0)
  end
end
