-- TESTS/tasks_open_literal_spec.lua -- every place that opens a file of the vault opens that file, whatever the folders
-- on the way are called: a blank, a `$NAME` with that variable set, a line break, a leading `+`, `%`, `#`, `|`.
-- @scans-data: the folders it lists are fixture vaults in the temp folder

---@diagnostic disable: duplicate-set-field, need-check-nil, param-type-mismatch
-- Why: specs replace module functions with test doubles on purpose; a nil fails at the assert() that binds it.

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local checklist_view = require("tasks_nvim.ui.checklist_view")
  local cmd = require("tasks_nvim.ui.cmd")
  local dash = require("tasks_nvim.ui.dash")
  local meeting_cmd = require("tasks_nvim.ui.meeting_cmd")
  local plan_jump = require("tasks_nvim.ui.plan_jump")
  local preview = require("tasks_nvim.ui.preview")
  local te = require("tasks_nvim.time_entries")
  local time_cmd = require("tasks_nvim.ui.time_cmd")
  local vault = require("tasks_nvim.vault")
  local vault_cmd = require("tasks_nvim.ui.vault_cmd")

  local NAME, AREA, ID = "TASKS_NVIM_OPEN_SPEC", "lib.nvim", "lib.nvim/alpha"
  local MARK = "let g:tasks_open_spec = 1"
  local names = { "a b", "$" .. NAME, "+" .. MARK, "50%", "a#b", "a'b" }
  if vim.fn.has("win32") == 0 then
    -- the last one: `:edit` reads "`=" in its argument as the start of an expression, escaped or not
    vim.list_extend(names, { "a\n" .. MARK, "a|" .. MARK, "`=(`" })
  end

  ---A vault at `dir` with one file for each place.
  local function build(dir)
    vim.fn.mkdir(dir, "p")
    local root = dir .. "/vault"
    assert(vim.uv.fs_rename(F.vault(H), root))
    F.task(H, root, AREA, "alpha", F.meta("Alpha", "open"))
    H.write(root .. "/" .. AREA .. "/ROADMAP/ROADMAP.md", "# Roadmap\n")
    H.write(root .. "/m.md", "# Meeting\n")
    H.write(te.day_path(root, AREA, "2026-10-01"), "# Day\n")
    return root
  end

  ---Answer the selects in order, each by the id or the label of an entry.
  local function answer(wanted)
    vim.ui.select = function(items, _, cb)
      local want = table.remove(wanted, 1)
      for _, item in ipairs(items) do
        if want and (item.id == want or item.label == want) then
          return cb(item)
        end
      end
      error("no entry " .. tostring(want), 0)
    end
  end
  local function dashboard(root, backend)
    assert(
      dash.open({ tasks = {}, filter = {}, root = root }, { backend = backend, watch = false })
    )
  end

  ---Each place: opens its file below `root` and returns the path of it.
  ---@type table<string, fun(root: string): string>
  local places = {
    ["cmd.open_file"] = function(root)
      local path = root .. "/m.md"
      cmd.open_file(path)
      return path
    end,
    ["cmd.open_explorer"] = function(root)
      cmd.open_explorer(root .. "/" .. AREA)
      return root .. "/" .. AREA
    end,
    ["cmd.retarget_buffers"] = function(root)
      local from, to = root .. "/from.md", root .. "/to.md"
      H.write(from, "x\n")
      vim.api.nvim_set_current_buf(vim.fn.bufadd(from))
      H.write(to, "x\n")
      vim.uv.fs_unlink(from)
      cmd.retarget_buffers(from, to)
      eq(vim.fn.bufexists(from), 0, "the old buffer is gone")
      return to
    end,
    ["checklist_view"] = function(root)
      checklist_view.cmd_new({ rest = { "Shop" } })
      checklist_view.cmd_add({ args = { list = "_list-shop" }, rest = { "Milk" } })
      vim.api.nvim_win_set_cursor(0, { checklist_view.HEAD + 1, 0 })
      local entry = assert(checklist_view.entry_at_cursor(vim.api.nvim_get_current_buf()))
      vim.api.nvim_feedkeys(vim.keycode("<CR>"), "mx", false)
      return entry.path
    end,
    ["dash, the ROADMAP.md"] = function(root)
      answer({ ID, "ROADMAP.md of the area" })
      dashboard(root, "select")
      return root .. "/" .. AREA .. "/ROADMAP/ROADMAP.md"
    end,
    ["dash, the menu"] = function(root)
      answer({ ID, "open the file" })
      dashboard(root, "select")
      return root .. "/" .. AREA .. "/ROADMAP/tasks/alpha.md"
    end,
    ["dash, the picker"] = function(root)
      local kit = require("lib.nvim.ui.kit")
      local was, spec = kit.picker, nil
      kit.picker = function(o)
        spec = o
        return { close = o.on_close }
      end
      local opened, err = pcall(dashboard, root, "kit")
      kit.picker = was
      assert(opened, err)
      for _, item in ipairs(spec.items) do
        if item.task then
          spec.on_submit(nil, nil, item)
        end
      end
      return root .. "/" .. AREA .. "/ROADMAP/tasks/alpha.md"
    end,
    ["meeting_cmd"] = function(root)
      meeting_cmd.open({ id = "m", path = root .. "/m.md" })
      return root .. "/m.md"
    end,
    ["plan_jump"] = function(root)
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { "see " .. ID })
      vim.bo.modified = false
      plan_jump.follow(root)
      eq(#vim.api.nvim_list_wins(), 2, "in a split")
      return root .. "/" .. AREA .. "/ROADMAP/tasks/alpha.md"
    end,
    ["preview"] = function(root)
      local done, err = preview.open_file(root .. "/m.md")
      eq(done, true, err)
      eq(vim.g.tasks_open_spec_mdview, root .. "/m.md", "what :MDView was handed")
      return root .. "/m.md"
    end,
    ["time_cmd"] = function(root)
      time_cmd.open(AREA .. "/2026-10-01#1")
      return te.day_path(root, AREA, "2026-10-01")
    end,
    ["vault_cmd"] = function()
      vault_cmd.open({ args = { target = AREA, part = "roadmap" }, flags = {} })
      return vault.root() .. "/" .. AREA .. "/ROADMAP/ROADMAP.md"
    end,
  }

  local base = H.tmpdir()
  local env_was = { TASKS_VAULT = vim.env.TASKS_VAULT }
  local was = { notify = vim.notify, select = vim.ui.select, probe = preview.probe }
  local said = {}
  vim.notify = function(msg)
    said[#said + 1] = tostring(msg)
  end
  preview.probe = function()
    return true
  end
  vim.api.nvim_create_user_command("MDView", function(o)
    vim.g.tasks_open_spec_mdview = o.fargs[2]
  end, { nargs = "*" })
  vim.env[NAME] = "val"
  vim.env.TASKS_VAULT = nil

  local bad = {}
  local ran, failure = pcall(function()
    build(base .. "/val") -- the one `$NAME` points at: nothing of it is ever opened
    for _, name in ipairs(names) do
      local root = build(base .. "/" .. name)
      vault.set_root(root)
      for place, open in vim.spairs(places) do
        vim.cmd("silent! %bwipeout!")
        vim.cmd("silent! only!")
        said = {}
        local fine, path = pcall(open, root)
        local shown = (vim.api.nvim_buf_get_name(0):gsub("/$", ""))
        if not fine or shown ~= path or vim.g.tasks_open_spec then
          bad[#bad + 1] = ("%s in %s: %s, shown %s, said %s"):format(
            place,
            vim.inspect(name),
            fine and "opened" or tostring(path),
            shown,
            table.concat(said, " / ")
          )
        end
        vim.g.tasks_open_spec = nil
      end
    end
  end)

  vim.cmd("silent! %bwipeout!")
  vim.cmd("silent! only!")
  vim.api.nvim_del_user_command("MDView")
  vim.g.tasks_open_spec, vim.g.tasks_open_spec_mdview = nil, nil
  vim.env[NAME] = nil
  vim.env.TASKS_VAULT = env_was.TASKS_VAULT
  vim.notify, vim.ui.select, preview.probe = was.notify, was.select, was.probe
  vault.set_root(nil)
  H.cleanup()
  ok(ran, tostring(failure))
  eq(table.concat(bad, "\n"), "", "every place opened its own file")
end
