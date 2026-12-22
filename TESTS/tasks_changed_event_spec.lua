-- TESTS/tasks_changed_event_spec.lua -- `User TasksChanged`: what it says, one per tick, never without `setup()`,
-- and an autocommand that raises does not fail the write.

---@diagnostic disable: need-check-nil
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local events = require("tasks_nvim.events")
  local index = require("tasks_nvim.index")
  local vault = require("tasks_nvim.vault")

  local root = F.vault(H)
  local group = vim.api.nvim_create_augroup("TasksChangedEventSpec", { clear = true })
  local got = {}
  local on_disk = {}
  local raise = false
  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "TasksChanged",
    callback = function(ev)
      got[#got + 1] = ev.data
      for _, area in ipairs(ev.data.areas) do
        on_disk[area] = vim.fn.filereadable(vault.index_path(ev.data.vault, area)) == 1
      end
      if raise then
        error("a foreign autocommand")
      end
    end,
  })

  ---Run the main loop until something queued after the event ran.
  local function settle()
    local done = false
    vim.schedule(function()
      done = true
    end)
    vim.wait(2000, function()
      return done
    end, 5)
  end
  local function write(area)
    return assert(index.write_area(area, { root = root }))
  end

  local good, failure = pcall(function()
    -- the fixture's own tasks are indexed first, unheard
    events.disable()
    write("lib.nvim")
    write("cascade.nvim")
    F.task(H, root, "lib.nvim", "evt-off", F.meta("Off", "open"))
    eq(write("lib.nvim").action, "written")
    settle()
    eq(#got, 0, "silent until setup() enables it (the CLI never does)")

    events.enable()
    F.task(H, root, "lib.nvim", "evt-one", F.meta("A [tricky](tasks/x.md) title", "open"))
    F.task(H, root, "lib.nvim", "evt-two", F.meta("Two", "open"))
    write("lib.nvim")
    eq(#got, 0, "not from inside the write")
    settle()
    eq(#got, 1)
    eq(got[1].vault, root)
    eq(got[1].areas, { "lib.nvim" })
    eq(got[1].slugs, { ["lib.nvim"] = { "evt-one", "evt-two" } })
    ok(on_disk["lib.nvim"], "the index is on disk when the event comes")

    eq(write("lib.nvim").action, "unchanged")
    index.write_area("lib.nvim", { root = root, check = true })
    settle()
    eq(#got, 1, "nothing written, nothing said")

    -- many writes in one tick: one event with all of them
    F.task(H, root, "lib.nvim", "evt-one", F.meta("One", "blocked"))
    write("lib.nvim")
    vim.fn.delete(root .. "/lib.nvim/ROADMAP/tasks/evt-two.md")
    write("lib.nvim")
    F.task(H, root, "cascade.nvim", "evt-three", F.meta("Three", "open"))
    write("cascade.nvim")
    settle()
    eq(#got, 2)
    eq(got[2].areas, { "cascade.nvim", "lib.nvim" })
    eq(
      got[2].slugs,
      { ["cascade.nvim"] = { "evt-three" }, ["lib.nvim"] = { "evt-one", "evt-two" } }
    )

    raise = true
    F.task(H, root, "lib.nvim", "evt-four", F.meta("Four", "open"))
    eq(write("lib.nvim").action, "written")
    settle()
    eq(#got, 3, "the raising autocommand was called")
    -- Neovim shows its error to the user; the deliberate one goes out of `:messages` before the guard reads them
    ok(vim.fn.execute("messages"):find("a foreign autocommand", 1, true), "the error is not hidden")
    vim.cmd("messages clear")
    raise = false
    F.task(H, root, "lib.nvim", "evt-five", F.meta("Five", "open"))
    write("lib.nvim")
    settle()
    eq(#got, 4, "and the next event still comes")
    eq(got[4].slugs, { ["lib.nvim"] = { "evt-five" } })

    -- a title that ends in a backslash: the renderer doubles it, so one stands in front of the closing bracket
    F.task(H, root, "lib.nvim", "evt-slash", F.meta("Path C:\\", "open"))
    write("lib.nvim")
    settle()
    eq(got[5].slugs, { ["lib.nvim"] = { "evt-slash" } })

    -- a folder task, an escaped slug, CRLF, no index before or after
    local row = "| open | 1 | S | [T](tasks/%s.md) | x |"
    eq(
      events.changed_slugs(nil, row:format("a/a") .. "\r\n" .. row:format("b%20c")),
      { "a", "b c" }
    )
    eq(events.changed_slugs(row:format("a") .. "\r\n", row:format("a") .. "\n"), {})
    eq(events.changed_slugs(row:format("a"), nil), { "a" })
  end)

  events.disable()
  vim.api.nvim_del_augroup_by_id(group)

  -- setup() is what enables it
  local enabled = false
  local orig = events.enable
  events.enable = function()
    enabled = true
  end
  local set_ok, set_err = pcall(function()
    require("tasks_nvim").setup({ vault = root, tree = false, reminders = { on_start = false } })
  end)
  events.enable = orig
  require("tasks_nvim.config").merge({})
  vault.set_root(nil)

  if not good then
    error(failure, 0)
  end
  ok(set_ok, tostring(set_err))
  ok(enabled, "setup() enables the event")
end
