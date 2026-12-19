-- TESTS/tasks_parse_store_spec.lua -- the parsed task files kept on disk between processes (`tasks_nvim.parse_store`):
-- a kept parse is used for an unchanged file and for nothing else. A changed, new or deleted file is seen, a parser
-- that changed (the code stamp) or a damaged file drops the whole cache, and a task read back is the task that was
-- parsed.

---@diagnostic disable: need-check-nil
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local store = require("tasks_nvim.parse_store")
  local model = require("tasks_nvim.model")
  local uv = vim.uv or vim.loop

  local root = F.vault(H)
  local dir = root .. "/lib.nvim/ROADMAP/tasks"
  local old = os.time() - 5000
  vim.env.TASKS_PARSE_CACHE_DIR = H.tmpdir() .. "/pcache"
  vim.env.TASKS_PARSE_CACHE = nil

  ---@param name string
  ---@param title string
  ---@return string path
  local function write(name, title)
    local path = dir .. "/" .. name .. ".md"
    H.write(path, F.text(F.meta(title, "open", { { "created", "2026-11-20" } })))
    -- an old file time, so the parse cache keeps the file (a change must be found by the size or the time)
    assert(uv.fs_utime(path, old, old))
    return path
  end
  ---@param path string
  ---@return Tasks.Task
  local function read(path)
    return model.from_file(path, { area = "lib.nvim" })
  end
  ---A fresh process: nothing parsed yet.
  local function new_process()
    model.reset_parse_cache()
  end

  local alpha = write("alpha", "Alpha")
  local beta = write("beta", "Beta")
  local gone = write("gone", "Gone")
  new_process()
  local fresh_alpha = read(alpha)
  read(beta)
  read(gone)
  eq(fresh_alpha.title, "Alpha")

  -- ── what is kept comes back as it was parsed ───────────────────────────────
  ok(store.save(root), "a run that parsed files writes the cache")
  ok(uv.fs_stat(store.path(root)) ~= nil, "the cache file exists")
  new_process()
  eq(store.load(root), 3, "all three parses are taken")
  eq(read(alpha), fresh_alpha, "a task read back from disk equals the one parsed")

  -- ── a kept parse is used for an unchanged file (proof that the cache is hit) ──
  -- same size, same time, other bytes: only a served parse still says "Alpha"
  new_process()
  store.load(root)
  H.write(alpha, (F.text(F.meta("Alpho", "open", { { "created", "2026-11-20" } }))))
  assert(uv.fs_utime(alpha, old, old))
  eq(read(alpha).title, "Alpha", "an unchanged size and time is served from the kept parse")

  -- ── a changed, new or deleted file is seen ─────────────────────────────────
  H.write(alpha, F.text(F.meta("Alpha, longer title", "open", { { "created", "2026-11-20" } })))
  assert(uv.fs_utime(alpha, old, old))
  new_process()
  store.load(root)
  eq(read(alpha).title, "Alpha, longer title", "a changed size is read again")

  H.write(beta, F.text(F.meta("Bexa", "open", { { "created", "2026-11-20" } })))
  assert(uv.fs_utime(beta, old - 7, old - 7))
  new_process()
  store.load(root)
  eq(read(beta).title, "Bexa", "a changed time is read again")

  local fresh = write("fresh", "Fresh")
  eq(read(fresh).title, "Fresh", "a file the cache does not know is read")
  assert(os.remove(gone))
  ok(read(gone).valid == false, "a deleted file is not served from the cache")
  new_process()
  read(alpha)
  read(beta)
  ok(store.save(root))
  new_process()
  eq(store.load(root), 2, "the entries of deleted files are dropped when the cache is written")

  -- a run that parsed nothing new keeps the file as it is
  local before = uv.fs_stat(store.path(root))
  new_process()
  store.load(root)
  read(alpha)
  eq(store.save(root), false, "nothing new: nothing written")
  local after = uv.fs_stat(store.path(root))
  eq(
    { after.mtime.sec, after.mtime.nsec, after.size },
    { before.mtime.sec, before.mtime.nsec, before.size }
  )

  -- ── the code that parses changed: the whole cache is dropped ───────────────
  local real_stamp = store.code_stamp
  new_process()
  store.code_stamp = function()
    return "another parser"
  end
  eq(store.load(root), 0, "a cache written by another parser is not used")
  store.code_stamp = real_stamp
  eq(store.load(root), 2, "the same parser takes it")

  -- a stamp that follows the Lua files: touching one of them changes it
  local stamp = store.code_stamp()
  eq(store.code_stamp(), stamp, "the stamp is stable")

  -- ── damaged files are ignored, never an error ──────────────────────────────
  for _, bytes in ipairs({
    "",
    "not mpack at all \0\1\2",
    vim.mpack.encode({ format = 99 }),
    vim.mpack.encode("x"),
  }) do
    H.write(store.path(root), bytes)
    new_process()
    eq(store.load(root), 0, "a damaged or foreign cache file is ignored")
    eq(read(alpha).title, "Alpha, longer title", "and the file is parsed as without a cache")
  end

  -- ── switched off ───────────────────────────────────────────────────────────
  vim.env.TASKS_PARSE_CACHE = "0"
  os.remove(store.path(root))
  new_process()
  read(alpha)
  eq(store.save(root), false, "off: nothing written")
  ok(uv.fs_stat(store.path(root)) == nil)
  vim.env.TASKS_PARSE_CACHE = nil
  vim.env.TASKS_PARSE_CACHE_DIR = nil

  -- ── where it lies by default: the state folder, which the hub's engine and a command share ────────────────────
  -- (`stdpath("cache")` is below `%LOCALAPPDATA%` on Windows, which the Claude desktop app redirects for its programs)
  local default = store.path(root)
  local state = vim.fs.normalize(vim.fn.stdpath("state"))
  eq(
    default:sub(1, #state + 1),
    state .. "/",
    "the default store is below stdpath('state'): " .. default
  )
  ok(default:find("/tasks/parse/parse-", 1, true) ~= nil, "in the folder tasks/parse: " .. default)
end
