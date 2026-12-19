---@module 'tasks_nvim.host'
---@brief The persistent engine process: the machine contract over a line protocol on stdin and stdout.
---@description
--- `nvim --headless -u NONE -l scripts/tasks-host.lua` does what `tasks call <method>` does, many times in one
--- process: the modules are loaded once and a scan of a vault that did not change is answered from the parse cache
--- (`model`, keyed by size and modification time, with the racy-file rule), so a question costs milliseconds and not
--- a process start. Nothing else changes: the answers are the documents of `tasks_nvim.api`, byte for byte.
---
--- The parse cache also outlives the process (`keep_parses`, called by `scripts/tasks-host.lua`): a new host takes
--- the parses the last one kept on disk (`tasks_nvim.parse_store`), so it does not open every task file again. The
--- first open of a file is the expensive part of a fresh engine on Windows (6 to 9 ms a file under the virus scanner,
--- 0.1 ms after; 40 to 60 s for the 6000 finished tasks of a large vault, measured 2026-12-19). The host writes the
--- table back after a question that parsed files anew: at once the first time (the cold scan), then when many files
--- were parsed or some time has passed, and when its input ends. A write happens after the answer is computed and
--- before it is sent; it costs about half a second for 8000 files.
---
--- The protocol (`ready\t1`, then `<id>\t<method>\t<params>` in and `<id>\t<document>` out, one line each) and its
--- framing are `lib.nvim.contract.host`'s; the vault and lib.nvim are found by `scripts/tasks-host.lua`.
---
--- Not its job: finding the vault or lib.nvim (`scripts/tasks-host.lua`), the document (`api`, `contract`), the format
--- of the kept parses (`parse_store`).

local api = require("tasks_nvim.api")
local model = require("tasks_nvim.model")
local parse_store = require("tasks_nvim.parse_store")
local vault = require("tasks_nvim.vault")

---Files parsed anew after which the table is written at once.
local SAVE_AFTER_PUTS = 200
---Seconds after which a question that parsed any file anew writes the table.
local SAVE_EVERY_SECONDS = 300

---While the parses are kept: the vault, `model.parse_cache_puts()` at the last write (or the load) and when that
---write was (nil: none yet in this process).
---@type { root: string, saved_puts: integer, saved_at: integer|nil }|nil
local kept = nil

---Write the parse table when the rule above says so (`force`: whenever anything is new).
---@param force boolean
local function maybe_save(force)
  if not kept then
    return
  end
  local puts = model.parse_cache_puts()
  local new = puts - kept.saved_puts
  if new <= 0 then
    return
  end
  local now = os.time()
  if
    force
    or kept.saved_at == nil
    or new >= SAVE_AFTER_PUTS
    or now - kept.saved_at >= SAVE_EVERY_SECONDS
  then
    -- a cache: a failure to write is no failure of the question
    pcall(parse_store.save, kept.root)
    kept.saved_puts, kept.saved_at = puts, now
  end
end

-- The api the host answers with: the same, and after each call the parses are written when due.
local served = setmetatable({
  call = function(method, request, opts)
    local doc, a, b = api.call(method, request, opts)
    maybe_save(false)
    return doc, a, b
  end,
}, { __index = api })

local host = require("lib.nvim.contract.host").make({ api = served })

---Keep the parses of the vault on disk for this process: take what the last host kept, and write the table back after
---questions that parse files anew (`save_parses` at the end). Off with `$TASKS_PARSE_CACHE=0`; nothing without a vault.
---@param root? string  # the vault; default the one `$TASKS_VAULT` names, as for the questions
---@return integer loaded  # parses taken from disk
function host.keep_parses(root)
  root = root or vault.root({})
  if not root or not parse_store.enabled() then
    return 0
  end
  local n = parse_store.load(root)
  kept = { root = root, saved_puts = model.parse_cache_puts(), saved_at = nil }
  return n
end

---Write what was parsed anew since the last write (the end of the host).
function host.save_parses()
  maybe_save(true)
end

return host
