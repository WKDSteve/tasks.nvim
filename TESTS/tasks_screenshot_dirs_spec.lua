-- TESTS/tasks_screenshot_dirs_spec.lua -- the folders of `attach.screenshot_dirs` and of `--latest=<folder>`: `~` and
-- variables in them are expanded here, once, because `fs.latest_file` of lib.nvim takes a folder as it is named (an older
-- one expanded it too). Both are played here, and the installed one runs as it is.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local cli = require("tasks_nvim.cli")
  local config = require("tasks_nvim.config")
  local latest_file = require("lib.nvim.fs.latest_file")
  local mutate = require("tasks_nvim.mutate")
  local source = require("tasks_nvim.attach_source")

  local NAME, INNER = "TASKS_NVIM_SHOTS_SPEC", "TASKS_NVIM_SHOTS_SPEC_INNER"
  local root = F.vault(H)
  local base = H.tmpdir()
  H.write(base .. "/shots/new.png", "\137PNG\r\n\26\nimage")
  local home = vim.fs.normalize(vim.uv.os_homedir())

  local saved_find, saved_health = latest_file.find, vim.health
  local saved_get, configured = config.get, {}
  local real_config = saved_get()

  ---`latest_file.find` whose folders are resolved by `resolve` before the installed one sees them.
  local function finder(resolve)
    return function(dirs, opts)
      for _, dir in ipairs(dirs) do
        if not vim.uv.fs_stat(resolve(dir)) then
          return nil, "no matching file in " .. dir
        end
      end
      return saved_find(vim.tbl_map(resolve, dirs), opts)
    end
  end
  local finders = {
    installed = saved_find,
    as_named = finder(function(dir)
      return vim.fs.normalize(dir, { expand_env = false })
    end),
    expands = finder(vim.fs.normalize),
  }

  local ran, failure = pcall(function()
    config.get = function()
      local attach = { screenshot_dirs = configured, max_age_s = 300 }
      return vim.tbl_extend("force", real_config, { attach = attach })
    end
    vim.env[NAME] = base
    configured = { "$" .. NAME .. "/shots" }
    for which, find in pairs(finders) do
      latest_file.find = find
      local task = assert(mutate.new("lib.nvim", { root = root, today = F.TODAY, title = which }))
      local res, err = source.attach(task.id, "latest", { root = root, today = F.TODAY })
      ok(res, which .. ": the configured folder is looked into: " .. tostring(err))
      eq(res.source, base .. "/shots/new.png")

      local said = {}
      local function say(line)
        said[#said + 1] = line
      end
      local code = cli.run(
        { "attach", task.id, "--latest=$" .. NAME .. "/shots", "--vault=" .. root },
        { out = say, err = say }
      )
      eq(code, 0, which .. ": the typed folder as well: " .. table.concat(said, "\n"))
    end
    latest_file.find = saved_find

    -- exactly once: the value of the variable is a folder whose own name holds the name of another one
    vim.env[NAME], vim.env[INNER] = base .. "/$" .. INNER, "val"
    eq(source.screenshot_dirs(), { base .. "/$" .. INNER .. "/shots" })
    -- health looks at the same folder
    vim.fn.mkdir(base .. "/$" .. INNER .. "/shots", "p")
    local lines = {}
    local function note(line)
      lines[#lines + 1] = line
    end
    vim.health = { start = note, ok = note, info = note, warn = note, error = note }
    require("tasks_nvim.health").check()
    vim.health = saved_health
    has(
      table.concat(lines, "\n"),
      "screenshot folders for `attach --latest`: " .. base .. "/$" .. INNER .. "/shots"
    )
    eq(source.screenshot_dirs({ dir = "$" .. NAME }), { base .. "/$" .. INNER })
    eq(source.screenshot_dirs({ dirs = { base .. "/$" .. INNER } }), { base .. "/$" .. INNER })
    configured = { "~/shots" }
    eq(vim.fs.normalize(source.screenshot_dirs()[1]), home .. "/shots")
    eq(configured, { "~/shots" }, "the setting stays as it was written")
  end)
  latest_file.find, vim.health = saved_find, saved_health
  config.get = saved_get
  vim.env[NAME], vim.env[INNER] = nil, nil
  assert(ran, failure)
end
