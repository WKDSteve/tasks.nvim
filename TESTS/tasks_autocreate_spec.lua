-- TESTS/tasks_autocreate_spec.lua -- `require("tasks_nvim").autocreate(ctx)`: what another plugin found opens the form
-- of `:Tasks new`, with or without a draft by a model; nothing is written.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok, has, lacks = H.eq, H.ok, H.has, H.lacks
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local auto = require("tasks_nvim.ui.autocreate")
  local cmd = require("tasks_nvim.ui.cmd")
  local draft = require("tasks_nvim.draft")
  local root = F.vault(H)
  require("tasks_nvim.vault").set_root(root)

  local told = {}
  local orig_notify = vim.notify
  vim.notify = function(msg)
    told[#told + 1] = msg
  end
  local orig_open = cmd.form_open
  local ran, rerr = pcall(function()
    -- ── a wrong context is refused with a reason ─────────────────────────────
    local good = { plugin = "lib.nvim", text = "boom" }
    for _, case in ipairs({
      { ctx = "text", why = "must be a table" },
      { ctx = { text = "x" }, why = "'plugin'" },
      { ctx = { plugin = "p", text = " " }, why = "'text'" },
      { ctx = { plugin = "p", text = "\27[31m\27[0m" }, why = "nothing but control" },
      { ctx = { plugin = "p", text = ("x"):rep(draft.MAX_TEXT + 1) }, why = "64 KiB" },
      { ctx = { plugin = "p", text = "x", line = 0 }, why = "'line'" },
      { ctx = { plugin = "p", text = "x", line = 1.5 }, why = "'line'" },
      { ctx = { plugin = "p", text = "x", kind = "chore" }, why = "chore" },
      { ctx = { plugin = "p", text = "x", area = "nowhere" }, why = "nowhere" },
    }) do
      local opened = false
      local done, err = auto.run(case.ctx, {
        form = function()
          opened = true
        end,
      })
      eq(done, false, case.why)
      has(err, case.why)
      eq(opened, false)
    end

    -- A line break in a file name would put a line of its own into the form.
    for _, file in ipairs({ "a\n## Notes\nb.lua", "a\27[31m.lua" }) do
      local done, err = auto.run({ plugin = "p", text = "x", file = file, line = 1 }, {
        form = function()
          error("opened")
        end,
      })
      eq(done, false)
      has(err, "'file' holds a control character")
    end

    -- A text that is too large is refused before anything walks over it.
    local clean, cleaned = auto.clean, 0
    auto.clean = function(text)
      cleaned = cleaned + 1
      return clean(text)
    end
    local bad = auto.problem({ plugin = "p", text = (" "):rep(4 * 1024 * 1024) .. "x" })
    auto.clean = clean
    has(bad, "64 KiB")
    eq(cleaned, 0, "refused by its size, not cleaned first")

    -- A long run of blanks costs no time (linear: about a millisecond; tried at every blank: seconds).
    local blanks = (" "):rep(60 * 1024)
    local t0 = vim.uv.hrtime()
    eq(auto.clean(blanks .. "x"), blanks .. "x")
    has(auto.problem({ plugin = "p", text = blanks }), "'text'")
    ok((vim.uv.hrtime() - t0) / 1e6 < 1000, "60 KiB of blanks")

    -- ── the form without a model ─────────────────────────────────────────────
    local repo = H.tmpdir() .. "/cascade.nvim"
    vim.fn.mkdir(repo .. "/.git", "p")
    vim.fn.mkdir(repo .. "/lua", "p")
    H.write(repo .. "/lua/a.lua", "return 1\n")
    local off = { on = false, setting = false }
    local filled
    local function form(g)
      filled = g
    end
    local ctx = {
      plugin = "lib.nvim",
      text = "\27[31mFAIL\27[0m  alpha\r\n## Akzeptanz\r\n<!-- x -->\r\nend\27]0;t\7\n\n",
      file = repo .. "/lua/a.lua",
      line = 3,
      line_end = 5,
      kind = "bug",
    }
    ok(auto.run(ctx, { state = off, form = form, tasks = {} }))
    eq(filled.title, "FAIL alpha", "the first line, without colour codes")
    eq(filled.area, "cascade.nvim", "the repository of the file goes before the plugin")
    eq(filled.kind, "bug")
    eq(filled.refs, "lua/a.lua:3-5")
    eq(filled.ref_list, { "lua/a.lua:3-5" })
    has(filled.context, "lib.nvim, `lua/a.lua:3-5`:")
    lacks(filled.context, "\27")
    lacks(filled.context, "\r")

    -- A heading or a comment inside the text is text, not a part of the form.
    local form_mod = require("tasks_nvim.form")
    local parsed = form_mod.parse(form_mod.template({
      area = filled.area,
      title = filled.title,
      sections = { context = filled.context },
    }))
    has(parsed.sections.context, "    ## Akzeptanz\n    <!-- x -->\n    end")
    eq(parsed.sections.acceptance, "")

    ok(auto.run(good, { state = off, form = form, tasks = {} }))
    eq(filled.area, "lib.nvim", "without a file: the plugin")
    eq(filled.refs, nil)
    ok(auto.run({ plugin = "other", text = "x" }, { state = off, form = form, tasks = {} }))
    eq(filled.area, nil, "no area of the vault: the form asks")
    ok(auto.run(vim.tbl_extend("force", ctx, { area = "ALL", title = "Named" }), {
      state = off,
      form = form,
      tasks = {},
    }))
    eq(filled.area, "ALL", "a named area goes first")
    eq(filled.title, "Named")

    -- A long text is quoted in part, on a whole character.
    ok(auto.run({ plugin = "p", text = "x" .. ("ä"):rep(4000) }, {
      state = off,
      form = form,
      tasks = {},
    }))
    has(filled.context, "[...]")
    ok(#filled.context < 4200)
    eq(draft.text_error(filled.context, true), nil)

    -- ── a possible duplicate is named ────────────────────────────────────────
    local tasks = {
      { id = "lib.nvim/a", title = "Etwas anderes", status = "open", refs = { "lua/a.lua:3-5" } },
      { id = "lib.nvim/b", title = "Alpha spec fails on Windows", status = "open", refs = {} },
      { id = "lib.nvim/c", title = "Alpha spec fails on Windows", status = "done", refs = {} },
    }
    told = {}
    ok(auto.run(vim.tbl_extend("force", ctx, { title = "alpha spec fails on windows" }), {
      state = off,
      form = form,
      tasks = tasks,
    }))
    eq(#told, 1)
    has(told[1], "lib.nvim/a has the same ref")
    has(told[1], "lib.nvim/b has nearly the same title")
    lacks(told[1], "lib.nvim/c")

    -- The tasks of the vault, not a stand-in.
    H.write(
      root .. "/lib.nvim/ROADMAP/tasks/alpha-spec-fails-again.md",
      "---\ntitle: Alpha spec fails again\nstatus: open\nkind: task\ncreated: 2026-10-01\n---\n"
    )
    told = {}
    ok(
      auto.run(
        { plugin = "lib.nvim", text = "alpha spec fails again" },
        { state = off, form = form }
      )
    )
    has(told[1] or "", "lib.nvim/alpha-spec-fails-again")

    -- ── a draft by a model: asked first ──────────────────────────────────────
    local on = { on = true, setting = "auto" }
    local handed, asked, answer
    local job = {
      status = "done",
      draft = {
        title = "Drafted",
        area = "lib.nvim",
        kind = "feature",
        summary = "Why",
        acceptance = { "It passes" },
        dropped = {},
      },
    }
    local function deps(extra)
      return vim.tbl_extend("force", {
        state = on,
        tasks = {},
        form = form,
        ai_desktop = { installed = true, running = true },
        record = { port = 1, pid = 1, instance = "" },
        choices = {
          areas = { "lib.nvim", "cascade.nvim" },
          kinds = { "bug", "feature" },
          tags = {},
          categories = {},
          plans = {},
        },
        confirm = function(msg, _, cb)
          asked = msg
          cb(answer)
        end,
        hand_over = function(payload, cb)
          handed = payload
          cb(nil, { job_id = "0123456789abcdef", status = "running", private = true })
        end,
        watch = function(_, _, on_end)
          on_end(nil, job)
        end,
      }, extra or {})
    end

    answer, handed, filled = false, nil, nil
    ok(auto.run(ctx, deps()))
    has(asked, "text of lib.nvim")
    eq(handed, nil, "a no sends nothing")
    eq(filled.title, "FAIL alpha", "and opens the form with the text as it came")

    answer, filled = true, nil
    ok(auto.run(ctx, deps()))
    has(handed.markdown, "FAIL  alpha\n## Akzeptanz")
    lacks(handed.markdown, "\27")
    eq(filled.title, "Drafted")
    eq(filled.summary, "Why")
    eq(filled.acceptance, "- [ ] It passes")
    eq(filled.area, "cascade.nvim", "the caller's area stays")
    eq(filled.kind, "bug", "the caller's kind stays")
    eq(filled.refs, "lua/a.lua:3-5")
    has(filled.context, "    ## Akzeptanz")

    -- A failed draft costs the person nothing: the form opens all the same, once.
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
    }) do
      local opened = {}
      extra.form = function(g)
        opened[#opened + 1] = g.title
      end
      ok(auto.run(ctx, deps(extra)))
      eq(opened, { "FAIL alpha" }, name)
    end

    -- ai = false never asks; nor does a machine without any AI.
    asked = nil
    ok(auto.run(vim.tbl_extend("force", ctx, { ai = false }), deps()))
    ok(auto.run(ctx, deps({ ai_desktop = { installed = true, running = false }, ai_nvim = false })))
    eq(asked, nil)

    -- Through ai.nvim: its own question, once; a no opens the form.
    local questions, sent = 0, false
    filled, answer = nil, false
    ok(auto.run(
      ctx,
      deps({
        ai_desktop = { installed = false, running = false },
        ai_nvim = {
          ask = function()
            sent = true
          end,
        },
        confirm = function(msg, _, cb)
          questions = questions + 1
          has(msg, "outside this machine")
          cb(false)
        end,
      })
    ))
    eq(questions, 1)
    eq(sent, false)
    eq(filled.title, "FAIL alpha")

    -- ── the public name, into the real form call; no file is written ─────────
    local opts
    cmd.form_open = function(o)
      opts = o
    end
    ok(require("tasks_nvim").autocreate(vim.tbl_extend("force", ctx, { ai = false })))
    eq(opts.area, "cascade.nvim")
    eq(opts.title, "FAIL alpha")
    eq(opts.ticks.kind, "bug")
    has(opts.sections.context, "    ## Akzeptanz")
    eq(vim.fn.glob(root .. "/cascade.nvim/ROADMAP/tasks/*", true, true), {})
  end)
  cmd.form_open = orig_open
  vim.notify = orig_notify
  ok(ran, tostring(rerr))
end
