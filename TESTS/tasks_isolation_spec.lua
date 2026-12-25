-- TESTS/tasks_isolation_spec.lua -- a spec never reads or writes the data of the machine (TESTS/isolate.lua). A child
-- editor whose variables all point into a decoy folder loads what starts a spec (the harness, the minimal init) and
-- then works as specs do (TESTS/isolation_probe.lua): nothing below the decoy is looked at or changed.
-- @scans-data: it lists its decoy folder in the temp folder only

return function(H)
  local eq, ok = H.eq, H.ok
  local tests =
    vim.fs.dirname(vim.fs.normalize(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p")))

  ---The checkout of a dependency the runner put on the runtimepath, else the one `$<NAME>_DIR` names.
  ---@param marker string
  ---@param env string
  ---@return string|nil
  local function dependency(marker, env)
    local hit = vim.api.nvim_get_runtime_file(marker, false)[1]
    local dir = hit and vim.fs.normalize(hit):sub(1, -(#marker + 2)) or vim.env[env]
    return dir ~= "" and dir or nil
  end
  local lib = dependency("lua/lib/nvim", "LIB_NVIM_DIR")
  ok(lib, "lib.nvim is found")
  local testing = dependency("lua/testing", "TESTING_NVIM_DIR")

  -- the decoy: a vault with one task, a rules-vault, and a document whose generated block names an area every fixture
  -- vault has too (a finish there would rewrite it)
  local decoy = H.tmpdir() .. "/decoy"
  H.write(decoy .. "/vault/tasks-vault.json", require("tasks_nvim.vault_marker").render({}))
  H.write(
    decoy .. "/vault/lib.nvim/ROADMAP/tasks/mine.md",
    "---\ntitle: Mine\nstatus: open\n---\n\nReal.\n"
  )
  H.write(
    decoy .. "/marker.md",
    "# Real\n\n<!-- GENERATED:plan scope=lib.nvim start -->\nas it was\n<!-- GENERATED:plan end -->\n"
  )
  vim.fn.mkdir(decoy .. "/rules/rulesets", "p")

  ---Every file of the decoy with its content (the log Neovim itself writes into its state folder aside).
  ---@return table<string, string>
  local function files()
    local found = {}
    for name, kind in vim.fs.dir(decoy, { depth = 20 }) do
      local base = vim.fs.basename(name)
      if kind == "file" and base ~= "nvim.log" and base ~= "log" then
        found[name] = H.read(decoy .. "/" .. name)
      end
    end
    return found
  end
  local before = files()

  -- every variable of a machine that names data, bent into the decoy
  local env = {
    TASKS_VAULT = decoy .. "/vault",
    TASKS_MARKER_DOCS = decoy .. "/marker.md",
    TASKS_EXTRA_AREAS = decoy .. "/extra",
    TASKS_LINKS = decoy .. "/links",
    TASKS_CI_OWN_SINCE = decoy .. "/since",
    TASKS_TRUST_VAULT_LINT = decoy .. "/lint",
    TASKS_FRECENCY_FILE = decoy .. "/frecency.json",
    TASKS_LISTS_FILE = decoy .. "/lists.json",
    TASKS_PARSE_CACHE = decoy .. "/parse-switch",
    TASKS_PARSE_CACHE_DIR = decoy .. "/parse",
    TASKS_PUSH_SYNC = decoy .. "/sync",
    TASKS_DESKTOP_CONFIG_DIR = decoy .. "/tasks-desktop",
    AI_DESKTOP_CONFIG_DIR = decoy .. "/ai-desktop",
    APPKIT_FAMILY_DIR = decoy .. "/appkit-family",
    REPOS_DIR = decoy .. "/repos",
    NVIM_CONFIG_DIR = decoy .. "/nvim-config",
    RULES_VAULT = decoy .. "/rules",
    XDG_STATE_HOME = decoy .. "/state",
    XDG_CACHE_HOME = decoy .. "/cache",
    TESTING_OUTER_TASKS_VAULT = decoy .. "/vault",
    TESTING_OUTER_REPOS_DIR = decoy .. "/repos",
    TESTING_OUTER_RULES_VAULT = decoy .. "/rules",
    TESTING_OUTER_NVIM_CONFIG_DIR = decoy .. "/nvim-config",
    -- not a child of testing.nvim: nothing has given it folders of its own
    TESTING_CHILD_JOB = "",
    LIB_NVIM_DIR = lib,
    TESTING_NVIM_DIR = testing,
  }

  local entries = { "harness" }
  if testing then
    entries[#entries + 1] = "minit"
  else
    print("n/a  testing.nvim not found: TESTS/minimal_init.lua is not probed")
  end

  for _, entry in ipairs(entries) do
    local result = H.tmpdir() .. "/probe.json"
    -- stylua: ignore
    local argv = {
      vim.v.progpath, "-n", "-i", "NONE", "--headless", "-u", "NONE",
      "-l", tests .. "/isolation_probe.lua", entry, decoy, result,
    }
    local run = vim.system(argv, { env = env, text = true }):wait(60000)
    eq(run.code, 0, entry .. ": the probe ran: " .. (run.stderr or ""))
    local seen = vim.json.decode(H.read(result) or "{}")

    eq(seen.leaked, {}, entry .. ": no variable names the data of the machine any more")
    eq(seen.touched, {}, entry .. ": nothing of it was looked at")
    ok(seen.list ~= 0, entry .. ": `list` without --vault finds no vault")
    ok(seen.new ~= 0, entry .. ": `new` without --vault finds no vault")
    eq(seen.done, 0, entry .. ": a finish in a fixture vault works")
    eq(seen.state_in_decoy, false, entry .. ": lists and frecency are kept elsewhere")
    eq(seen.rules, "", entry .. ": no rules-vault of the machine")
    eq(files(), before, entry .. ": nothing of it changed")
  end

  H.cleanup()
end
