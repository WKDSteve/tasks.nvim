![tasks-nvim](assets/icons/tasks-nvim/png/tasks-nvim-128.png)

> **Alpha, not released yet.** The engine, the `:Tasks` command, the dashboard, the form and the headless CLI are
> built and covered by specs. Developed and tested on Windows; the CI runs the pipeline on Windows and macOS
> (pushes to main) and on Linux, Windows and macOS (pull requests).
> Pin a commit if you depend on this.

# tasks.nvim

```
  _            _                         _
 | |_ __ _ ___| | _____   _ ____   _(_)_ __ ___
 | __/ _` / __| |/ / __| | '_ \ \ / / | '_ ` _ \
 | || (_| \__ \   <\__ \_| | | \ V /| | | | | | |
  \__\__,_|___/_|\_\___(_)_| |_|\_/ |_|_| |_| |_|
```

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![Neovim](https://img.shields.io/badge/Neovim-0.11%2B-57A143?logo=neovim&logoColor=white)](https://neovim.io)
[![Lua](https://img.shields.io/badge/Lua-5.1%2FLuaJIT-2C2D72?logo=lua&logoColor=white)](https://www.lua.org)
![Status](https://img.shields.io/badge/status-alpha-red)
[![wkd](https://img.shields.io/badge/wkd-family-c6ff3d)](https://wkdsteve.github.io/wkd/p/tasks/)

> Part of the [wkd](https://wkdsteve.github.io/wkd/) family of plugins ([page of this plugin](https://wkdsteve.github.io/wkd/p/tasks/)). It pairs with
> [rules.nvim](https://github.com/WKDSteve/rules.nvim) (the work list of a rule check becomes tasks: `import --from-rules`, see
> [COMMANDS.md](docs/COMMANDS.md#headless-import---from-rules-and-bootstrap-rulesnvim)) and
> builds on [lib.nvim](https://github.com/WKDSteve/lib.nvim).

Open work as **one Markdown file per task**, with a few lines of flat YAML frontmatter, and a generated overview
per project. The engine reads, ranks, indexes, creates, changes, finishes and checks those files; on top sit the
`:Tasks` command with a dashboard, a form and a browser preview, and a headless CLI for scripts, CI and AI
sessions that run without an editor. Nothing is stored anywhere but in the files.

## Table of contents

- [What it does](#what-it-does)
- [Requirements](#requirements)
- [Installation](#installation)
- [Quickstart](#quickstart)
- [Configuration](#configuration)
- [Headless](#headless)
- [In a tree view](#in-a-tree-view)
- [For other plugins: the event `TasksChanged`](#for-other-plugins-the-event-taskschanged)
- [For other plugins: task ids in any text](#for-other-plugins-task-ids-in-any-text)
- [Documentation](#documentation)
- [Tests](#tests)
- [License](#license)

## What it does

- **Capture in one call**: `:Tasks new my-area "Title"`, or a Markdown form. No required field, no question.
- **A vault of areas**: `<area>/ROADMAP/tasks/<slug>.md` for open tasks, `<area>/Backlog/` for finished ones,
  `<area>/ROADMAP/TASKS.md` generated (never edited, never overwritten when it is your own file). In a vault kept in
  git, `tasks hook install` adds a pre-commit hook that refuses a commit whose staged `TASKS.md` does not match its
  staged tasks (`tasks index --staged --check`) and a pre-rebase hook that refuses `git rebase` and a rebasing
  `git pull` in the shared checkout (a linked worktree is free; a fast-forward pull does not rebase: a post-merge hook warns after it), and `tasks commit <path>... --message=<text>` (with `--push` it pushes that commit too, from a throwaway worktree) commits only your
  own paths with the generated files that go with them, whatever else is staged in a checkout shared by several
  sessions. `tasks push` sends them to `origin/main` from a throwaway worktree (retrying when the remote moves,
  solving conflicts in generated files, never `--no-verify`): the commits you name, or without a name every local
  commit by your `user.email` that the remote does not have by patch; one that cannot be picked is skipped and named
  instead of stopping the others. `tasks merge-driver install` makes a conflict in a generated `TASKS.md` no conflict
  at all, and `tasks ci --own-since=origin/main` (the vault's pre-push gate) is not blocked by another area's findings.
- **Plan and next**: stages, what is ready, which decision unlocks most, the critical path (`:Tasks plan`); the best
  next task with the reason and an honest empty answer (`:Tasks next`, and a dialog after `done`); sums that say what
  is missing (`:Tasks estimate`)
- **Undertakings**: an optional plan file per undertaking (goal, boundaries, stage names; no task list: tasks join with
  `plan:` / `phase:`), soft edges (`after`), a sort hint (`order`), a `## Plan` section with checkbox steps per task;
  finishing a task ticks its steps, finishes a plan with its last member and refreshes generated blocks in the
  documents you name (`<!-- GENERATED:plan scope=... -->`); above the plans an optional **project**
  (`ROADMAP/projects/<slug>.md`, plans name it with `project:` / `phase:`, own tasks with `project:`)
- **Learning paths and curricula**: a learning path (`ROADMAP/paths/<slug>.md`) is a tree of learning points with
  progress, XP and levels; several paths make a curriculum, a project they name with `project:`. Headless:
  `project-new <area> "<title>" --template=learning` (goal, the generated table of its paths, rhythm, definition of
  done), `path-new … --project=<id>`, `paths [--project=<id>]` (progress per path), `badge-new <path>` (a standard set
  of badges for its levels), `set <path> key=value` and
  `projects` (with `paths 1/4 40 %`) ([docs/COMMANDS.md](docs/COMMANDS.md)).
- **Rank and filter**: status, priority, effort, value (and a derived return on effort), who can do it (`cdx` / `me` / `pair`), kind, category, severity, tags, blockers, staleness
  (`--stale=60`, or `--stale=refs`: files a task names that changed since it was last updated).
- **Set aside with a reason**: `waits_for=mac` parks a task and says what it waits for; `:Tasks waits` counts the
  reasons ("30 parked, 25 waiting for mac"), `--waits-for=` lists a group, `:Tasks release mac` brings it back.
- **Reserve while you work**: `:Tasks claim <id> [for=4h]` marks an open task as taken (a claim file outside the task,
  expiring; the task file is not written, `list` shows it as `doing`) so two chats or an agent and you do not take the same one; `:Tasks unclaim <id>` gives it back
  (the same verbs headless, [docs/COMMANDS.md](docs/COMMANDS.md)). The dashboard marks a claimed line `[claim: mine]` or
  `[claim: <who>]`, and `--claimed=own|foreign|none` lists the tasks by their claim.
- **How a plan grew**: `tasks plan-stats <id>` counts its tasks at the start, those that came later and the finished
  ones, per stage, from the git history of the vault ([details](docs/COMMANDS.md)).
- **Finish a plan by hand**: a plan whose last task went elsewhere does not finish by itself; `:Tasks plan-close <id>`
  (and `:Tasks project-close <id>`) finishes it after a question, and `check` names such plans (`plan-no-open-task`).
- **Finish safely**: `:Tasks done` moves the file to `Backlog/`, adds a row to its README, regenerates the index,
  and restores everything byte for byte if a step fails. `:Tasks reopen` (headless `tasks reopen`) brings a
  finished task back, README row and index included. Relative Markdown links to a task follow it when it is
  finished, reopened, moved or turned into a folder task; `tasks relink [<area>] [--dry-run]` mends the dead ones
  once.
- **Dashboard** (needs [snacks.nvim](https://github.com/folke/snacks.nvim); a plain list without it): filter chips,
  marks, bulk status/priority/finish, export, live refresh when files change.
- **Folder tasks** with an `assets/` folder for screenshots and logs.
- **The vault itself**: `:TasksVault open|clipboard|paste|link|find|grep|tree|cdx <area> [backlog|features|tasks|roadmap|all]`,
  `new` for a dated note in the Backlog, `create` for a new vault folder and `switch <name>` between named vaults ([docs/COMMANDS.md](docs/COMMANDS.md#tasksvault-the-vault-itself)).
- **Export** to a buffer, the clipboard, the quickfix list, a file (CSV or Markdown) or a browser preview.
- **Headless CLI** with the same rules and a CI gate (`check`, `index --check`, `md_lint`).
- **A machine contract** for apps, agents and pipelines: `tasks call snapshot` and friends answer with versioned JSON
  documents (JSON Schema, TypeScript types, golden files), and `tasks call ops` changes the vault through the engine:
  compare-and-set with `if_match`, a preview before `done`, dry runs, an undo for every change
  ([docs/CONTRACT.md](docs/CONTRACT.md)).

How it is meant to be used, scenario by scenario: [docs/WORKFLOWS.md](docs/WORKFLOWS.md).

## Requirements

| | |
| --- | --- |
| Neovim | 0.11+ |
| [lib.nvim](https://github.com/WKDSteve/lib.nvim) | required (files, frontmatter, checkpoints, the command composer, the shared contract modules `lib.nvim.contract.*`); commit `603f564` or newer (`lib.nvim.ui.dialog`, the dialogs of the command line) |
| [snacks.nvim](https://github.com/folke/snacks.nvim) | optional: the interactive dashboard |
| [mdview.nvim](https://github.com/WKDSteve/mdview.nvim) | optional: browser preview |
| [ui.nvim](https://github.com/WKDSteve/ui.nvim) | optional: themed confirmation dialogs (lib.nvim ships a copy of the kit) |
| [pickers.nvim](https://github.com/WKDSteve/pickers.nvim) | optional: `:Tasks folder` |
| [cascade.nvim](https://github.com/WKDSteve/cascade.nvim) | optional: cycle values in the form |
| `git` | optional: dates for `--stale=refs` (file times otherwise) |

`:checkhealth tasks_nvim` shows what is present.

## Installation

lazy.nvim:

```lua
{
  "WKDSteve/tasks.nvim",
  dependencies = { "WKDSteve/lib.nvim" },
  cmd = { "Tasks", "TasksVault" },
  opts = {
    vault = "~/vault", -- one folder per area; or set $TASKS_VAULT
  },
}
```

Without `cmd` or `event` the plugin registers `:Tasks` at startup; set `vim.g.tasks_nvim_no_command = true` to
register your own verb from `tasks_nvim.ui.routes` instead. There is no built-in vault path.

## Quickstart

```vim
:Tasks new my-area "Fix the thing"          " capture
:Tasks list my-area                          " the dashboard
:Tasks set my-area/fix-the-thing status=doing prio=2
:Tasks done my-area/fix-the-thing done_in=my-repo@abc1234
```

A routine, say every eight weeks, is a task with an interval: `:Tasks new my-area "Compare open cases" due=2026-12-01 repeat=8w`. Finishing a round starts the next one (`compare-open-cases-2027-01-05`, boxes open again, `due` and `remind` moved on); `tasks done <id> --last` ends it ([docs/ENGINE.md](docs/ENGINE.md#routines-repeat)). A ladder `repeat=1w,4w,12w` repeats after one, four and twelve weeks and then ends; with `repeat_after=<id>` (or `<path>#<key>`) it waits without a due date and starts when that is finished.

No vault yet? `nvim --headless -u NONE -l scripts/tasks.lua init-vault <dir> --apply` makes one with a first area and
an example task; `examples/vault` is a small finished vault to try every verb on (`--vault=examples/vault`).

An area is any folder in the vault that holds `ROADMAP/` or `Backlog/`; create the folders once (or name the area
in `extra_areas`, or in the optional marker file `tasks-vault.json` of the vault root: [docs/ENGINE.md](docs/ENGINE.md#the-marker-file-tasks-vaultjson)). Every verb, flag and filter: [docs/COMMANDS.md](docs/COMMANDS.md).

## Configuration

Every key is optional. Type, default and effect of each one: [docs/configuration.md](docs/configuration.md).

```lua
require("tasks_nvim").setup({
  vault = "~/vault",         -- one folder per area, or a name from `vaults`; $TASKS_VAULT when unset
  vaults = {},               -- named vaults, e.g. { main = "~/vault", work = "~/work-vault" }; :TasksVault switch <name>
  vault_rules = {},          -- vault by cwd at setup, e.g. { { match = "~/work", vault = "work" } }
  extra_areas = { "ALL" },   -- folders that are areas although they hold neither ROADMAP/ nor Backlog/
  links = "plain",           -- how references are written: "plain" or "wikilink" (Obsidian)
  dashboard = { watch = true, debounce_ms = 250, backend = "auto" },            -- live refresh; backend: auto | snacks | kit | select
  staleness = { git_timeout_ms = 20000, budget_ms = 30000, repo_bases = {} },   -- --stale=refs
  ci = { lint_timeout_ms = 120000, trust_vault_lint = false },                  -- md_lint in the CI gate (run only when trusted)
  check = { ui_words_off = {} },                                                -- vaults without the UI-word hint of `check`
  next = { popup = true, cdx_hint = true },                                     -- the dialog after done
  chain = { marker_docs = {} },                                                 -- documents with generated plan blocks
  steps = { ask_finish = false },                                               -- ask to finish when the last step is ticked
  reminders = { on_start = false },                                              -- opt-in: one line at startup when a reminder is due
  completion = { finished = true },                                             -- <Tab> offers finished tasks: true (all), false (none) or N (finished in the last N days)
  lists = {},                                                                   -- named lists, see below
  area_groups = {},                                                             -- area groups on top of <vault>/area-groups.json, see below
  quick_wins = { min_value = 4, max_effort = "S" },                              -- what counts as a quick win (both written on the task)
  tree = true,                                                                  -- the vault in a tree view: true, false or { keys = { done = "<key>", claim = "<key>" } }
  integrations = { ui_menu = true },                                            -- ui.nvim's context menu: "task from the selection", "open task <id>" (false: left out)
  sheet_run = { testing_cli = nil },                                            -- testing.nvim's scripts/testing.lua for :Tasks sheet-run
  attach = { screenshot_dirs = {}, max_age_s = 300 },                           -- attach from=latest: folders searched, newest file age
  form = { mode = "float" },                                                    -- the new-task form: float, split, vsplit or current
  new = { open_after = "ask", private_areas = {}, private_vaults = { "tricentis-vault" } }, -- after :'<,'>Tasks new: ask / always / never "open in tasks-desktop?"; the task gets a code-ref/1 block, in a private area its excerpt only after a yes
  open = { web_dir = nil },                                                     -- a tasks-web checkout (the folder with tasks.html) for :Tasks open --web
  reports = { rules_vault = nil },                                              -- the rules-vault whose rule ids a report links (else $RULES_VAULT)
  ai = "auto",                                                                  -- AI functions: false (none), true, or "auto" (only where ai.nvim or ai-desktop is found)
  learning = { auto = false },                                                  -- the learning tree view (:Tasks learn) by itself on paths and learning tasks
  gamification = true,                                                          -- XP, level and rewards in the learning tree view; false hides them
})
```

**AI functions.** AI does not push itself forward: `ai = false` turns every AI function of tasks.nvim off (no command,
no key, no menu entry), `true` always offers them, and `"auto"` (the default) only where ai.nvim can be loaded or
ai-desktop is installed or running on this machine (its manifest in the `appkit-family` folder or its `hub.json`; only
files are read, nothing is started). `:checkhealth tasks_nvim` says what the option is and what is found. `:Tasks agent`
hands a task to an agent ([docs/COMMANDS.md](docs/COMMANDS.md)).

**Named lists.** A list is a filter combination plus a sort order under a name, so you do not type
`--effort=<=S --value=>=4 --sort=roi` twice. Write them in the spec, save them from the dashboard (`gl`) or with
`tasks lists save`, and run them with `:Tasks list --list=<name>` / `tasks list @<name>`:

```lua
lists = {
  ["small-and-good"] = { effort = "<=S", value = ">=4", sort = "roi", desc = "worth doing in an hour" },
  ["my-bugs"] = { kind = "bug", actor = "me", status = "open,doing" },
}
```

Six are built in (`quick-wins`, `small-and-important`, `unestimated`, and the three groups of the acceptance:
`abnahme-inbox`, `abnahme-manual`, `abnahme-by-hand` = `--tag=needs-live-test --sheet=none`); the dashboard's lists menu
shows how many open tasks each selects. The other way round, `--no-tag=needs-live-test` (`tasks list`, `tasks next`,
`:Tasks list`, the `no-tag` entry of the dashboard's `f` menu) hides the acceptance lists; by default they are shown. A saved list of the same name replaces a built-in one, a list of `setup()` replaces a saved one ([docs/COMMANDS.md](docs/COMMANDS.md#tasks-lists)). The headless CLI
has no `setup()`: it knows the built-in and the saved lists.

`chain.marker_docs` of `setup()` applies in any vault. The documents of `$TASKS_MARKER_DOCS` belong to the vault of
`$TASKS_VAULT`: while that variable names a vault and the work is in another one (`--vault`, a second vault switched
to, a throwaway vault of a test), they are left alone.

**Area groups.** A group is a name that stands for several areas wherever a filter takes one: `tasks list nvim`,
`tasks next nvim`, `tasks plans nvim`, `:Tasks list nvim`, the dashboard and tasks-desktop show the tasks of every
member area. Several names at once are a comma list of areas and groups (`tasks list streamtap,takt,pult`,
`tasks estimate nvim,tasks-desktop`), the union of what each stands for. `tasks list --group-by=area` prints a line
`# <area>  <n> tasks  <days> d from <n>` before the tasks of each area; `--effort=>=XL` (or `>=5d`) finds the large
ones on the same scale of days as `<=M`, and `--missing=prio` the tasks without a prio (prio stays optional, `check`
says nothing about it; `effort` and `value` work the same). Members are the areas whose name matches `include` (exact names or `*`/`?` globs) and none of
`exclude`, so a new `foo.nvim` area joins `nvim` by itself. Write them once in the vault, where the headless CLI and
tasks-desktop read them too, as `<vault>/area-groups.json`:

```json
{ "version": 1, "groups": {
  "nvim":   { "include": ["*.nvim"], "desc": "the Neovim plugins" },
  "native": { "include": ["*-desktop", "takt"], "exclude": ["docmap-desktop"] }
} }
```

`setup({ area_groups = { nvim = { include = { "*.nvim" } } } })` adds groups (or replaces one by name) inside Neovim
only. A group is a filter, never a place: `tasks new nvim ...` is refused with the members named. An area may be in
several groups, a group is never a member of another one, an area of the same name wins over a group, and `all` is reserved.
`tasks areas --format=tsv|json` lists the groups after the areas; `tasks check` reports a broken file, a shadowed or
empty group and a member that is no area.

**Commits in reports.** A report names commits as `repo@sha`. Which repositories are on GitHub, and under which
owner, the vault says in `<vault>/commit-links.json` (read by the headless CLI, Neovim, tasks-desktop and its web
variant alike):

```json
{ "version": 1, "github": { "octo-org": ["tasks.nvim", "appkit"] } }
```

A commit of a listed repository gets its address (`https://github.com/<owner>/<repo>/commit/<sha>`) in the table of
references of `tasks report`; any other stays text. Names match without regard to case; a repository listed under two
owners gets no address. `tasks check` reports a file or entry it cannot use (`commit-links-invalid`).

A wrong key or value is reported (and listed in `:checkhealth`) and the default stays. Every key of the
dashboard and the form can be moved or switched off with `keys = { dashboard = {...}, dashboard_input = {...},
form = {...}, learning = {...}, checklist = {...}, plan = {...} }`, for example `keys = { form = { cancel = false } }`; the learning tree view binds no
key unless `keys.learning` names one ([docs/BINDINGS.md](docs/BINDINGS.md)).

## Headless

With `bin/` of this checkout on the PATH (`bin/tasks`, `bin/tasks.cmd` on Windows) the short form `tasks <command> ...` does the same as the long call below.

Without it (a PowerShell where `tasks` is not found, or a name like `z` that answers instead), the long form works in
any shell and from any folder; put the path of the checkout in place of `<checkout>`:

```powershell
nvim -n -i NONE --headless -u NONE -l <checkout>/scripts/tasks.lua list --status=doing
```

Copy a command without the prompt in front of it (`>`, `PS>`, `$`): the shell runs that character as part of the line.

```sh
export TASKS_VAULT=~/vault
nvim --headless -u NONE -l scripts/tasks.lua list --status=doing
nvim --headless -u NONE -l scripts/tasks.lua new my-project "Fix the thing" --kind=bug --prio=2
nvim --headless -u NONE -l scripts/tasks.lua done my-project/fix-the-thing
nvim --headless -u NONE -l scripts/tasks.lua call snapshot    # the vault as one JSON document (docs/CONTRACT.md)
nvim --headless -u NONE -l scripts/tasks.lua agent-brief   # the brief for an AI agent (claim, done, values, commands)
nvim --headless -u NONE -l scripts/tasks-ci.lua    # check + index --check + md_lint, exit 0/1
nvim --headless -u NONE -l scripts/tasks-html.lua --out=tasks.html   # one-file HTML overview, open it in a browser
```

The CI gate can *run* `<vault>/TOOLS/scripts/md_lint.lua`, code that lives in the vault, so it refuses to until
you pass `--trust-vault-lint` (or `--md-lint=<your own copy>`, or `--no-lint`; [docs/ENGINE.md](docs/ENGINE.md)). A finished task needs `<area>/Backlog/README.md` to get its row; without
the file `done` says so and moves the task anyway.

### MCP server (Claude Code and other agents)

`scripts/mcp.lua` serves the read methods of `tasks-export/1` as MCP tools over stdio (`lib.nvim.mcp.server`):
`tasks_hello`, `tasks_list`, `tasks_task`, `tasks_next`, `tasks_areas`, `tasks_check`, `tasks_find`, `tasks_waits`,
`tasks_finished`, for the learning paths `tasks_paths` and `tasks_path`, and for the milestones `tasks_milestones` and `tasks_milestone`. Each answers the contract's JSON document; an error document is an error result. There is no write
tool: claiming, changing and finishing a task stay with the command line and the editor.

```sh
claude mcp add tasks -- nvim --headless -u NONE -l /path/to/tasks.nvim/scripts/mcp.lua --vault=/path/to/vault
```

Without `--vault` the server reads `$TASKS_VAULT`; lib.nvim is found as for `scripts/tasks.lua`.

## In a tree view

A tree that reads `lib.nvim.tree.registry` shows the vault without another line of configuration. Today that is
the own tree of [filetree.nvim](https://github.com/WKDSteve/filetree.nvim) (`adapter = "native"`); `setup()` only
leaves four entries at the registry, and without such a tree nobody reads them.

| | |
| --- | --- |
| Badge | Next to an area folder of the vault, its `ROADMAP` and its `ROADMAP/tasks`: how many tasks are open. |
| View `tasks` | The areas that have open tasks, below each its tasks in the order of the index, with the status at the right (`:Filetree source tasks`, or the view bar). A task is its file: `<CR>` opens it, the preview and the path actions work on it. Without a vault the view says why it is empty. |
| Actions | "Finish this task" (`tasks.done`) and "Claim this task" (`tasks.claim`), in the tree's menu on every task: a node of the view, or the task file in the file view. They run `:Tasks done` (which asks first) and `:Tasks claim`. With several tasks marked, all are claimed and the first is finished. |

```lua
require("tasks_nvim").setup({
  tree = { keys = { done = "gD", claim = "gC" } }, -- the actions on keys of the tree buffer as well
  -- tree = false,                                 -- register nothing
})
```

The badge is never the result of a scan while the tree draws: it is the number in the heading of
`<area>/ROADMAP/TASKS.md`, read once per area when the tree starts to show badges. It follows when this Neovim
writes an index (a task created, finished, moved) and, through one file watcher per `<area>/ROADMAP` while a tree
is open, when the CLI, another Neovim or a `git pull` does. An index that is out of date shows an out-of-date
number (`:Tasks check` reports it, `:Tasks index` writes it). The task files of an area are read when its node in
the view is opened.

## For other plugins: the event `TasksChanged`

After this Neovim wrote or removed the index of an area (`<area>/ROADMAP/TASKS.md`: a task created, changed, finished,
moved), tasks.nvim fires `User TasksChanged`. A statusline or a tree reads again when it hears it instead of polling.

```lua
vim.api.nvim_create_autocmd("User", {
  pattern = "TasksChanged",
  callback = function(ev)
    -- ev.data = { vault = "E:/vault", areas = { "lib.nvim" }, slugs = { ["lib.nvim"] = { "alpha" } } }
  end,
})
```

| `data` | |
| --- | --- |
| `vault` | The vault folder. |
| `areas` | The areas whose index changed, sorted. |
| `slugs` | Per area the slugs whose row in the index came, went or changed, sorted; empty when only the text around the rows did. |

The event comes after the file is on disk, on the main loop, once for everything written in one go: read again once per
event, not once per slug. An autocommand that raises does not fail the write. It is sent after `setup()` was called, so
never by the headless CLI, and only for writes of this Neovim: what the CLI, another Neovim or a `git pull` writes is
not announced. A change that no index row shows (the body of a task) is none either.

## For other plugins: a task from something you found

A plugin that found something (a failed test, a finding, a diagnostic) hands it over; the form of `:Tasks new` opens with
it filled in, and the person creates the task with `<C-s>`. No plugin writes a task file itself.

```lua
local has_tasks, tasks = pcall(require, "tasks_nvim")
if has_tasks and tasks.autocreate then
  local ok, err = tasks.autocreate({
    plugin = "testing.nvim",       -- where it comes from
    text = failure_message,        -- what was found, at most 64 KiB; colour codes are taken out
    title = "alpha_spec fails",    -- optional, else the first line of the text
    file = "/repo/TESTS/alpha_spec.lua", line = 12, -- optional, becomes the ref; `line_end` for a range
    kind = "bug",                  -- optional
    -- area = "lib.nvim",          -- optional, an area of the vault
    -- ai = false,                 -- optional: never offer a draft by a model
  })
end
```

- **Call it on a key or a command of the person**, never by itself: it opens a form.
- **The area** is the one named, else the repository of the file, else the plugin, each only when the vault has an area
  of that name. Otherwise the form asks.
- **The text** is quoted (up to 4 KiB) under the context section, below the plugin and the place.
- **A draft by a model** is offered only while the AI functions are on (`setup({ ai = ... })`), and only a yes sends the
  text (the way of `:Tasks new --draft`). A no, an error or no AI opens the form with the text as it came. Area, kind
  and place of the caller stay as they are.
- **A possible duplicate** (an open task with the same ref or nearly the same title) is named in a warning.
- It returns `true`, or `false` and a message when the context is wrong or there is no vault.

## For other plugins: task ids in any text

A task id (`<area>/<slug>`) written outside the vault, in a to-do list, a commit message or a code comment, can be
resolved to the task file. `require("tasks_nvim.resolve")` is UI-free and opens nothing; gopath.nvim uses it to jump
to the task under the cursor.

```lua
local resolve = require("tasks_nvim.resolve")

resolve.token_at("todo: lib.nvim/alpha, then more", 10)  --> "lib.nvim/alpha", 7, 20
resolve.resolve("lib.nvim/alpha")                         --> { { kind = "task", id, path, line = 1, title, root } }
resolve.resolve_at(0, row, col)                           --> targets, token  (row 1-based, col 0-based)
resolve.resolve("lib.nvim/alpha", { roots = { vault_a, vault_b } })  -- several vaults, in order
```

- **Only an id the vault knows is one.** The token is the whole run of path characters around the column (trailing
  `.` and `_`, and leading `_`, taken off: the end of a sentence, Markdown emphasis), so `lua/gopath/init.lua` is a
  path, not the id `lua/gopath`; and a candidate only resolves when its area exists in the
  vault (spelled exactly) and the task is there. Anything else is an empty list, never an error.
- **Every target.** An open task (`kind = "task"`) and a finished one of the same slug (`kind = "done"`, in
  `Backlog/`) are both returned, open first, and so is the same id in several vaults (`opts.roots`). Without
  `roots` (or with an empty list, or a value that is no list) the configured vault is asked (`setup({ vault = ... })`, `$TASKS_VAULT`); with it,
  only the vaults named there, an entry that is no directory skipped.
- A wikilink (`[[lib.nvim/alpha|Alpha]]`) resolves like the id inside it, and backticks around an id are no part of
  it.
- **Group symbols** are wikilinks, `[[group/<name>]]` (also `[[group/<name>|Text]]`), and resolve to the file that
  explains the group, `ALL/groups/<name>.md` in the vault (`kind = "group"`, `line` = its first `#` heading, `title` =
  the frontmatter `title` or that heading). Only the wikilink counts; `group/perf` without brackets is read as a task
  id. A group is made by creating its file; `resolve.groups(opts)` lists them (`name`, `path`, `title`, `line`,
  `root`), for completion or a picker. The name is spelled exactly; the cursor must be on the name (not on the
  brackets or the alias), as for a task wikilink.

## Documentation

| | |
| --- | --- |
| [docs/GLOSSARY.md](docs/GLOSSARY.md) | what the terms of this repository mean |
| [docs/WORKFLOWS.md](docs/WORKFLOWS.md) | scenarios: what to do when, what works today, what is planned |
| [docs/COMMANDS.md](docs/COMMANDS.md) | every `:Tasks` verb, flag and the dashboard |
| [docs/configuration.md](docs/configuration.md) | every `setup()` option: type, default, effect |
| [docs/BINDINGS.md](docs/BINDINGS.md) | commands, dashboard and form keys, autocommands |
| [docs/ENGINE.md](docs/ENGINE.md) | file format, rules, checks, the CLI, limits |
| [docs/CONTRACT.md](docs/CONTRACT.md) | the machine contract `tasks-export/1`: documents, rules, errors, how to write a reader |
| [docs/OBSIDIAN.md](docs/OBSIDIAN.md) | the vault in Obsidian: what it sees, a Bases view and a Dataview query, rules for editing there, wikilinks between tasks |
| `:help tasks_nvim` | the same in short |

## Tests

```sh
scripts/test.sh                     # all specs
scripts/test.sh --file tasks_mutate # spec files whose name contains the argument
scripts/test.sh --json ir.json      # also write the machine-readable result
```

The specs run on [testing.nvim](https://github.com/WKDSteve/testing.nvim) (configured in `.testing.lua`) against a
temporary fixture vault, never a real one. testing.nvim and lib.nvim are looked up in `$TESTING_NVIM_DIR` / `$LIB_NVIM_DIR`,
`.deps/<name>`, next to this repository and in lazy.nvim's data folder. The dashboard specs also drive snacks.nvim's
picker: `scripts/test.sh` looks for it in the same places (override `$SNACKS_DIR`) and passes the folder on, because the
runner gives every spec its own sandboxed data folder. Without snacks.nvim the script says so and the two picker specs
(`tasks_dash_picker_spec`, `tasks_dash_refresh_spec`) report a skip (CI requires it); the dashboard's plain
`vim.ui.select` fallback has its own spec that always runs. The option-float texts are different: a lib.nvim that
cannot list the undescribed options (`composer.help.undocumented`) is too old, and `tasks_usrcmds_help_spec` fails with
a message that says so (update lib.nvim); `tasks_usrcmds_help_style_spec` (shape of the texts) runs on any lib.nvim.

`tasks_tree_drive_spec` presses the tree actions in the real own tree of filetree.nvim. That plugin is no dependency,
so the run needs `FILETREE_NVIM_DIR=<checkout>` and passes with a note without it (the suite and the CI leave it out):
`FILETREE_NVIM_DIR=../filetree.nvim nvim --clean --headless -u NONE -l TESTS/tasks_tree_drive_spec.lua`.

## License

[MIT](LICENSE)

<!-- connections:begin (written by the app-icons tool of the workshop; change integrations.json there, not this block) -->
## Connections

![tasks.nvim: what it uses and what uses it](assets/graphs/tasks.nvim.png)

**Uses**

- [ai.nvim](https://github.com/WKDSteve/ai.nvim): `:Tasks sheet-ai ask` sends the hand-over to ai.nvim (`ai.ask`) and puts the answer back into the buffer. ([picture](assets/graphs/pair/tasks.nvim--ai.nvim.png))
- [appkit](https://github.com/WKDSteve/appkit): `tasks intent` takes a `wkd-intent/1` (its schema lives in appkit) and checks it as untrusted input before it creates or shows a task. The schema `code-ref/1` (`schemas/code-ref/1`) is the shared pointer to a range of code, which a task holds in a fenced `code-ref` block. ([picture](assets/graphs/pair/tasks.nvim--appkit.png))
- [cascade.nvim](https://github.com/WKDSteve/cascade.nvim): The task form of tasks.nvim cycles values with cascade.nvim when it is installed. ([picture](assets/graphs/pair/tasks.nvim--cascade.nvim.png))
- [emojis.nvim](https://github.com/WKDSteve/emojis.nvim): The icon field of the task form inserts an emoji with the picker of emojis.nvim (`emojis.insert`) when it is installed, else it says so. ([picture](assets/graphs/pair/tasks.nvim--emojis.nvim.png))
- [images.nvim](https://github.com/WKDSteve/images.nvim): The image of a learning point (`image` in the learning tree) is shown through images.nvim (`images.show`) when it is installed, else in mdview.nvim's browser preview or as text. ([picture](assets/graphs/pair/tasks.nvim--images.nvim.png))
- [mdview.nvim](https://github.com/WKDSteve/mdview.nvim): tasks.nvim offers `:Tasks preview` and `--to=mdview` when mdview.nvim is installed. ([picture](assets/graphs/pair/tasks.nvim--mdview.nvim.png))
- [pickers.nvim](https://github.com/WKDSteve/pickers.nvim): `:Tasks folder` of tasks.nvim uses pickers.nvim (`pickers.command`). ([picture](assets/graphs/pair/tasks.nvim--pickers.nvim.png))
- [rules.nvim](https://github.com/WKDSteve/rules.nvim): `import --from-rules` of tasks.nvim turns a work list of rules.nvim (`rules-work-list/1`) into tasks of an area. ([picture](assets/graphs/pair/tasks.nvim--rules.nvim.png))
- [ui.nvim](https://github.com/WKDSteve/ui.nvim): The task form of tasks.nvim is built on the kit of ui.nvim (`ui.kit`) when it is installed. ([picture](assets/graphs/pair/tasks.nvim--ui.nvim.png))
- [lib.nvim](https://github.com/WKDSteve/lib.nvim): the shared base of the plugins.

**Used by**

- [gopath.nvim](https://github.com/WKDSteve/gopath.nvim): gopath.nvim turns a task id under the cursor into its task file with the resolver of tasks.nvim (`tasks_nvim.resolve`). ([picture](assets/graphs/pair/gopath.nvim--tasks.nvim.png))
- [mdview.nvim](https://github.com/WKDSteve/mdview.nvim): `:MDView view tasks` renders the open tasks of tasks.nvim by area (`tasks_nvim.scan`); the view is offered only when tasks.nvim can be loaded. ([picture](assets/graphs/pair/mdview.nvim--tasks.nvim.png))
- [tasks-desktop](https://github.com/WKDSteve/tasks-desktop): tasks-desktop runs tasks.nvim as its engine, pinned in `engine.lock`: the engine is the only writer, the app shows and sends operations. ([picture](assets/graphs/pair/tasks-desktop--tasks.nvim.png))
- [testing.nvim](https://github.com/WKDSteve/testing.nvim): A test sheet of testing.nvim names the task of the vault it belongs to (`task = "<area>/<id>"`). ([picture](assets/graphs/pair/testing.nvim--tasks.nvim.png))
<!-- connections:end -->
