-- TESTS/tasks_overwrite_guard_spec.lua -- an export never replaces a file unasked, whichever way the installed lib.nvim
-- resolves the typed path: its file sink expands it once, an older one expanded the result a second time. Both are
-- played here, and the installed one runs as it is.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local view = require("tasks_nvim.ui.view")
  local sink = require("lib.nvim.harvest.sink")
  local expand = require("lib.nvim.cross.fs.expand_path")

  local NAME, OUTER = "TASKS_NVIM_GUARD_SPEC", "TASKS_NVIM_GUARD_SPEC_OUTER"
  local base = H.tmpdir()
  local literal, other = base .. "/$" .. NAME, base .. "/val"
  vim.fn.mkdir(literal, "p")
  vim.fn.mkdir(other, "p")

  local real, saved_cwd = sink.file, vim.uv.cwd()
  local function writer(resolve)
    return function(text, path)
      H.write(resolve(expand(path)), text)
      return true
    end
  end
  local sinks = {
    installed = real,
    once = writer(function(path)
      return vim.fs.normalize(path, { expand_env = false })
    end),
    twice = writer(vim.fs.normalize),
  }

  local ran, failure = pcall(function()
    -- the value of the typed variable holds the name of another one
    vim.env[OUTER], vim.env[NAME] = literal, "val"
    local function deliver(name, force)
      local target = { kind = "file", path = "$" .. OUTER .. "/" .. name }
      return view.deliver_text("NEW\n", target, { force = force })
    end

    for which, file in pairs(sinks) do
      sink.file = file
      for _, dir in ipairs({ literal, other }) do
        local name = which .. (dir == literal and "-a.md" or "-b.md")
        H.write(dir .. "/" .. name, "PRECIOUS")
        local done, why = deliver(name)
        eq(done, false, which .. ": refused")
        has(why, dir .. "/" .. name .. " already exists", "the file is named")
        eq(H.read(dir .. "/" .. name), "PRECIOUS", which .. ": and stays as it was")
      end

      local both = which .. "-both.md"
      H.write(literal .. "/" .. both, "PRECIOUS")
      H.write(other .. "/" .. both, "PRECIOUS")
      local _, why = deliver(both)
      has(why, literal .. "/" .. both)
      has(why, other .. "/" .. both, "either may be the one that is written")
      ok(deliver(both, true), "with force it writes")

      ok(deliver(which .. "-new.md"), which .. ": a new file is no question")
    end
    sink.file = real

    -- a name that begins with a tilde is looked for in the working directory
    vim.uv.chdir(base)
    vim.env[OUTER] = "~draft.md"
    H.write(base .. "/~draft.md", "PRECIOUS")
    has(view.overwrite_guard({ kind = "file", path = "$" .. OUTER }), "~draft.md already exists")

    -- what cannot be looked up is not taken for free
    local module = "lib.nvim.cross.fs.expand_path"
    package.loaded[module] = function()
      error("no answer", 0)
    end
    local blocked = view.overwrite_guard({ kind = "file", path = "x.md" })
    local forced = view.overwrite_guard({ kind = "file", path = "x.md" }, true)
    package.loaded[module] = expand
    has(blocked, "cannot tell whether x.md already exists (no answer)")
    eq(forced, nil, "--force lifts it")
  end)
  sink.file = real
  package.loaded["lib.nvim.cross.fs.expand_path"] = expand
  vim.uv.chdir(saved_cwd)
  vim.env[NAME], vim.env[OUTER] = nil, nil
  assert(ran, failure)
end
