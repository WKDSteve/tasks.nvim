-- .testing.lua -- configuration of testing.nvim for this project.
-- Written by `testing migrate`; edit freely (it is never overwritten). Every key is optional; the
-- keys are documented in testing.nvim's docs/CONFIG.md. Loading this file executes it (same trust
-- as running the specs).
return {
  -- Lua module root of the project.
  plugin = "tasks_nvim",
  -- How the spec files are run: "auto" = sniffed per file, "h" = on the project's own TESTS/harness.lua,
  -- "script" = a self-running script in its own process.
  -- TESTS/sheets_spec.lua is busted style: one case per test sheet (`sheet:<id>`, testing sheets report).
  -- TESTS/tasks_tree_drive_spec.lua drives the own tree of filetree.nvim on that plugin's bench, which sets up and
  -- quits the editor itself: a script in its own process (it passes with a note where filetree.nvim is not found).
  dialect = {
    ["TESTS/sheets_spec.lua"] = "busted",
    ["TESTS/tasks_tree_drive_spec.lua"] = "script",
    ["*"] = "h",
  },
  -- The specs of `tasks push` / the merge driver run dozens to hundreds of git processes each against a bare remote;
  -- on Windows one takes 0.5 to 2 s next to other heavy runs. The limit only has to end a spec that hangs.
  timeouts = { file_ms = 240000 },
  -- Dependencies (directory names) put on the runtimepath: $<NAME>_DIR, .deps/<name>, ../<name>,
  -- stdpath('data')/lazy/<name>.
  deps = { "lib.nvim" },
  -- Used when it is installed (never required): --changed then selects by the module graph of docmap.nvim.
  deps_optional = { "docmap.nvim" },
  -- "none" = all specs in one nvim, "file" = one nvim per spec file
  -- (nothing leaks from one file into the next).
  -- "file": the specs register user commands, highlight groups and snacks globals and leave buffers behind;
  -- one editor per file keeps that from piling up (and keeps the state guard quiet) at the same total run time.
  isolated = "file",
  -- Environment variables the specs read; a child editor inherits an allowlist only (never secrets).
  -- SNACKS_DIR: the dashboard specs find snacks.nvim there (the runner isolates stdpath('data'), so scripts/test.sh
  -- looks snacks.nvim up and sets it).
  -- FILETREE_NVIM_DIR, UI_NVIM_DIR: where the tree drive spec finds filetree.nvim and what it needs.
  env_allow = {
    "REPOS_DIR",
    "SNACKS_DIR",
    "TASKS_REQUIRE_SNACKS",
    "FILETREE_NVIM_DIR",
    "UI_NVIM_DIR",
  },
  -- The guards (docs/GUARDS.md of testing.nvim). The suite is clean on all of them, so they all fail the run.
  guards = {
    fs = "error",
    state = "error",
    scheduled_error = "error",
    prompt = "error",
    deprecation = "error",
    process_net = "error",
  },
  -- What the specs start on purpose; everything else is blocked.
  guard_allow = {
    spawn = {
      -- the CLI specs run scripts/tasks.lua and scripts/tasks-ci.lua in a child Neovim, like a user does
      "nvim",
      -- the staleness spec builds throwaway git repos in a temp folder and reads their history
      "git",
      -- the test-script spec runs scripts/test.sh in a throwaway project with a stand-in nvim
      "bash",
      -- the launcher spec runs bin/tasks (sh) and bin/tasks.cmd (cmd) like a user does
      "sh",
      "cmd",
      -- the sources spec asks a local test server for its links (`check --sources`, curl)
      "curl",
      -- the old-git commit spec installs a commit-msg and a pre-commit hook and `tasks commit` runs the file itself
      "commit-msg",
      "pre-commit",
      -- the verify spec times a command out: the runner of lib.nvim ends the tree with taskkill on Windows
      "taskkill",
    },
    -- the agent spec plays ai-desktop on a port of the loopback address and hands a task to it; nothing leaves the
    -- machine
    network = { "127.0.0.1" },
  },
  -- gated: a failed conformance check makes `scripts/test.sh conformance` exit 1 (docs/CONFORMANCE.md of testing.nvim)
  conformance = {
    gate = true,
    waivers = {
      {
        check = "K6",
        level = "warn",
        text = "vault not found",
        reason = "the plugin needs a task vault (setup vault, $TASKS_VAULT or --vault); the minimal conformance editor has none, and the health message is correct",
        expires = "2027-04-14",
      },
    },
  },
  -- The pipeline `scripts/ci.sh` (a shim for `testing ci`) and the workflow run; `--fast` is the pre-push profile.
  ci = {
    default = "full",
    profiles = {
      -- workflow-in-sync: .github/workflows/ci.yml is the one `workflow` below gives (testing init --workflow=public)
      fast = { "stylua", "luacheck", "workflow-in-sync" },
      full = { "fast", "suite", "conformance", "contract" },
    },
    -- The GitHub workflow, generated: `testing init --workflow=public --force` writes it (testing.nvim
    -- docs/WORKFLOW-CI.md). Only what differs from the other public repositories is written here.
    workflow = {
      name = "tasks.nvim",
      -- the steps that depend on the platform: the hosted windows and macOS legs run only these
      platform = { "suite", "conformance" },
      node = { version = "22", used_by = "the Node contract check" },
      checkouts = {
        {
          repo = "folke/snacks.nvim",
          ref = "882c996cf28183f4d63640de0b4c02ec886d01f2",
          why = "The dashboard specs drive the real Snacks picker; without it they would pass with no assertion.",
        },
        {
          repo = "WKDSteve/emojis.nvim",
          ref = "1ce198dd26a6351084e5d4cab369e7edc48512ba",
          why = "The sheet form-icon picks the icon of a task with the real picker; only that sheet loads it.",
        },
        {
          repo = "WKDSteve/ui.nvim",
          ref = "456f3b7e485916c323acfc6073d44350e775cba7",
          why = "The sheet ui-menu clicks through the real right-click menu; only that sheet loads it.",
        },
      },
      env = { TASKS_REQUIRE_SNACKS = "1" },
      -- `testing ci land`: a check branch ci/** runs the hosted legs, main moves only once it is green there (CI-05)
      land = { mac_later = true },
      -- every night the suite once with the temp folder behind a link (.github/workflows/linked-tmp.yml)
      linked_tmp = true,
    },
    steps = {
      luacheck = { preset = "luacheck", args = { "lua", "TESTS", "scripts" } },
      -- tasks-export/1 from outside (schema, golden files, refused documents, TypeScript types); installs the dev
      -- dependencies of contract/ on first use.
      contract = { run = { "scripts/contract.sh" }, needs = { "node", "npm" } },
    },
  },
}
