-- TESTS/tasks_task_assets_spec.lua -- the document of a task names the files of its folder (capability `task_assets`):
-- a task in its folder form (`tasks/<slug>/<slug>.md`) lists the other files of that folder, relative to it and sorted,
-- at most 100 (`assets_truncated` beyond); a plain task file lists none, and the key is absent.

---@diagnostic disable: need-check-nil
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local api = require("tasks_nvim.api")
  local contract = require("tasks_nvim.contract")

  local root = F.vault(H)
  local tasks_dir = root .. "/lib.nvim/ROADMAP/tasks"

  ---@param path string
  ---@param text string
  local function write(path, text)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local fh = assert(io.open(path, "wb"))
    fh:write(text)
    fh:close()
  end

  ---@param slug string
  ---@return string
  local function head(slug)
    return ("---\ntitle: %s\nstatus: open\ncreated: 2026-01-01\nupdated: 2026-01-01\n---\n\nText.\n"):format(
      slug
    )
  end

  ---@param id string
  ---@return table
  local function task(id)
    local text, code =
      api.call("task", vim.json.encode({ params = { id = id } }), { root = root, today = F.TODAY })
    eq(code, nil, text)
    return vim.json.decode(text)
  end

  ok(vim.tbl_contains(contract.CAPABILITIES, "task_assets"), "the capability is named")

  -- a plain file: no key at all
  write(tasks_dir .. "/plain-assets.md", head("plain-assets"))
  local plain = task("lib.nvim/plain-assets")
  eq(plain.assets, nil, "a plain task file has no assets")
  eq(plain.assets_truncated, nil)

  -- the folder form: the other files of the folder, relative to it, sorted; the task file is none of them
  local dir = tasks_dir .. "/boarded-assets"
  write(dir .. "/boarded-assets.md", head("boarded-assets"))
  write(dir .. "/assets/screenshots/shot.png", "png")
  write(dir .. "/assets/boards/sketch.svg", "<svg/>")
  write(dir .. "/assets/boards/sketch.ink.json", "{}")
  local boarded = task("lib.nvim/boarded-assets")
  eq(boarded.task.folder, true)
  eq(boarded.assets, {
    "assets/boards/sketch.ink.json",
    "assets/boards/sketch.svg",
    "assets/screenshots/shot.png",
  })
  eq(boarded.assets_truncated, nil)

  -- more than 100: the first 100 in order, and `assets_truncated`
  local many = tasks_dir .. "/many-assets"
  write(many .. "/many-assets.md", head("many-assets"))
  for n = 1, 101 do
    write(("%s/assets/f%03d.txt"):format(many, n), "x")
  end
  local crowded = task("lib.nvim/many-assets")
  eq(#crowded.assets, 100)
  eq(crowded.assets[1], "assets/f001.txt")
  eq(crowded.assets[100], "assets/f100.txt")
  eq(crowded.assets_truncated, true)
end
