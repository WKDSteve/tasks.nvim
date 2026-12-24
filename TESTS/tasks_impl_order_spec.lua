-- TESTS/tasks_impl_order_spec.lua -- `tasks order <area>`: the working order of the open tasks (`tasks_nvim.impl_order`).

return function(H)
  local eq, ok = H.eq, H.ok
  local here = vim.fs.dirname(debug.getinfo(1, "S").source:sub(2))
  local F = dofile(here .. "/fixture.lua")
  local cli = require("tasks_nvim.cli")
  local root = F.vault(H)

  local function task(slug, fields)
    local lines = { "---", "title: " .. slug, "status: " .. (fields.status or "open") }
    for _, key in ipairs({ "prio", "effort", "value", "blocked_by", "after", "plan", "due" }) do
      if fields[key] then
        lines[#lines + 1] = key .. ": " .. tostring(fields[key])
      end
    end
    vim.list_extend(lines, { "created: 2026-01-01", "updated: 2026-01-01", "---", "", "text", "" })
    H.write(root .. "/lib.nvim/ROADMAP/tasks/" .. slug .. ".md", table.concat(lines, "\n"))
  end

  task("big", { prio = 1, effort = "L", value = 3, blocked_by = "[lib.nvim/base]" })
  task("base", { prio = 3, effort = "M", value = 2 })
  task("quick", { prio = 2, effort = "XS", value = 5 })
  task("later", { prio = 1, effort = "S", value = 3, after = "[lib.nvim/quick]" })
  task("goal", { prio = 3, effort = "S", value = 1, plan = "lib.nvim/p" })
  task("idea", { prio = 1, status = "parked" })
  task("ask", { prio = 1, status = "decision" })
  task("behind", { prio = 1, blocked_by = "[lib.nvim/ask]", status = "blocked" })

  local function run(args)
    local out, err = {}, {}
    local code = cli.run(vim.list_extend(args, { "--vault=" .. root }), {
      out = function(s)
        out[#out + 1] = s
      end,
      err = function(s)
        err[#err + 1] = s
      end,
    })
    return code, table.concat(out, "\n"), table.concat(err, "\n")
  end
  local function order(extra)
    local code, out, err =
      run(vim.list_extend({ "order", "lib.nvim", "--format=json" }, extra or {}))
    eq(code, 0, err)
    local doc = vim.json.decode(out)
    local function slugs(list)
      return table.concat(
        vim.tbl_map(function(e)
          return (e.id:gsub("^lib%.nvim/", ""))
        end, list),
        " "
      )
    end
    return slugs(doc.entries), slugs(doc.held), doc
  end

  -- base carries the prio of what waits for it; later comes after quick although its prio is better
  local entries, held, doc = order()
  eq(entries, "base big quick later goal")
  eq(held, "ask behind idea")
  ok(doc.entries[1].why:find("a task behind it", 1, true), doc.entries[1].why)
  ok(doc.held[2].why:find("lib.nvim/ask", 1, true), doc.held[2].why)

  eq((order({ "--variant=quick" })), "quick later goal base big")
  eq((order({ "--first-plan=lib.nvim/p" })):match("^%S+"), "goal")

  local code, text = run({ "order", "lib.nvim" })
  eq(code, 0)
  ok(text:find("1  lib.nvim/base", 1, true), text)
  ok(text:find("not ordered:", 1, true), text)
  -- a parked task holds what it blocks; what only comes after it goes on
  task("hard", { prio = 1, blocked_by = "[lib.nvim/idea]" })
  task("soft", { prio = 1, after = "[lib.nvim/idea]" })
  local with_parked, waiting, parked_doc = order()
  ok(with_parked:find("soft", 1, true), with_parked)
  ok(not with_parked:find("hard", 1, true), with_parked)
  ok(waiting:find("hard", 1, true), waiting)
  for _, e in ipairs(parked_doc.held) do
    if e.id == "lib.nvim/hard" then
      eq(e.why, "waits for lib.nvim/idea")
    end
  end

  -- an empty list is a list
  local _, json = run({ "order", "cascade.nvim", "--format=json" })
  ok(json:find('"entries":[]', 1, true), json)
  ok(json:find('"held":[]', 1, true), json)

  eq((run({ "order" })), 2)
  eq((run({ "order", "lib.nvim", "--variant=nope" })), 2)
end
