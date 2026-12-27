# Configuration

Every option of `require("tasks_nvim").setup({ ... })`, grouped by topic. Every key is optional.
The defaults live in [`config/DEFAULTS.lua`](../lua/tasks_nvim/config/DEFAULTS.lua).

- [How options are applied](#how-options-are-applied)
- [Vault](#vault)
- [Dashboard](#dashboard)
- [After finishing and in task buffers](#after-finishing-and-in-task-buffers)
- [New tasks](#new-tasks)
- [Filters, lists and groups](#filters-lists-and-groups)
- [Staleness, check and the CI gate](#staleness-check-and-the-ci-gate)
- [Attachments, reports, sheets and other apps](#attachments-reports-sheets-and-other-apps)
- [Learning tree](#learning-tree)
- [Integrations and AI](#integrations-and-ai)
- [Keys](#keys)

## How options are applied

- Every `setup()` call starts from the defaults. `dashboard`, `keys.form` and the other sections
  merge key by key, so `setup({ dashboard = { watch = false } })` keeps the other dashboard
  values. A list replaces the default list.
- An unknown key or a value of the wrong type is reported, listed in `:checkhealth tasks_nvim`,
  and the default stays. In a list or in `vaults`, one bad entry rejects the whole option.
- The options hold inside the Neovim that called `setup()`. The headless CLI (`tasks ...`) does
  not call it: it uses the defaults, the flags of the command and the environment variables named
  below.

```lua
require("tasks_nvim").setup({
  vault = "~/vault",
  dashboard = { backend = "kit" },
  keys = { form = { cancel = false } },
})
```

## Vault

| Option | Type | Default | Effect |
| --- | --- | --- | --- |
| `vault` | string (a folder, or a name of `vaults`) | `nil` | The vault to work on; `~` and variables are expanded. Unset: the first name of `vaults`, else `$TASKS_VAULT`, else "vault not found". A value set here wins over `$TASKS_VAULT`. |
| `vaults` | table name = folder | `{}` | Named vaults. Names are plain words (letters, digits, `_ . -`). `:TasksVault switch <name>` changes the active one for the session. |
| `vault_rules` | list of `{ match = <folder>, vault = <name> }` | `{}` | Read once at `setup()`: the first rule whose folder is the working directory or above it selects that vault, and wins over `vault`. A rule for a name that `vaults` does not have is skipped. |
| `extra_areas` | string list | `{}` | Folders that are areas although they hold neither `ROADMAP/` nor `Backlog/`. Added to those of `$TASKS_EXTRA_AREAS` (comma separated) and of the vault's `tasks-vault.json`. |
| `links` | `"plain"` or `"wikilink"` | `"plain"` | How a task or plan reference is written (`blocked_by`, `after`, `plan`): `<area>/<slug>` or an Obsidian wikilink. Both forms are always read, a value already in a file keeps its form. While `setup()` sets no `links`, `$TASKS_LINKS=wikilink` switches it. |

## Dashboard

The picker behind `:Tasks list`.

| Option | Type | Default | Effect |
| --- | --- | --- | --- |
| `dashboard.watch` | boolean | `true` | Rescan while the dashboard is open when task or Backlog files change. Not with the `select` list. |
| `dashboard.debounce_ms` | positive integer | `250` | Quiet time in milliseconds after a file change before the rescan. |
| `dashboard.backend` | `"auto"`, `"snacks"`, `"kit"`, `"select"` | `"auto"` | `snacks`: snacks.nvim (if it is missing, a plain list with a note). `kit`: the picker of lib.nvim; only the input window keys (`keys.dashboard_input`) and `<Tab>` work. `select`: a plain `vim.ui.select` list without marks, keys or live refresh. `auto`: snacks if installed, else kit. |

## After finishing and in task buffers

| Option | Type | Default | Effect |
| --- | --- | --- | --- |
| `next.popup` | boolean | `true` | Offer the next task in a dialog (after finishing one, and for `:Tasks next`). `false`, or no UI: a message only. |
| `next.cdx_hint` | boolean | `true` | That dialog or message also names the ready tasks with actor `cdx` ("An AI session could take: ..."). |
| `steps.ask_finish` | boolean | `false` | In a task file of the vault: ticking the last open step of `## Plan` asks whether to finish the task. `true` adds an autocommand group (`TasksStepsWatch`). |
| `reminders.on_start` | boolean | `false` | A few seconds after `setup()`: one line when reminders (`remind:`) are due. Once per session, only with a UI. |
| `chain.marker_docs` | string list | `{}` | Documents whose `<!-- GENERATED:plan ... -->` blocks are refreshed after a task is finished; only these files are touched. `~` and variables are expanded. The documents of `$TASKS_MARKER_DOCS` (comma separated) are added; while `$TASKS_VAULT` names another vault than the one worked on, those are left alone. |

## New tasks

| Option | Type | Default | Effect |
| --- | --- | --- | --- |
| `form.mode` | `"float"`, `"split"`, `"vsplit"`, `"current"` | `"float"` | Window of the `:Tasks new` form; `:Tasks new mode=...` overrides it for one call. |
| `completion.finished` | boolean or positive integer | `true` | Which finished tasks `<Tab>` offers where a command takes one (`open`, `preview`): all, none, or those finished in the last N days. A full id can still be typed. |
| `new.open_after` | `"ask"`, `"always"`, `"never"` | `"ask"` | After a task was created from a range (`:'<,'>Tasks new`): show it in tasks-desktop (running) or tasks-web (`open.web_dir`). With neither, nothing happens. |
| `new.private_areas` | string list (area names) | `{}` | Areas whose code excerpt (the `code-ref` block of a task made from a range) is written only after a yes. A no keeps the reference without the excerpt. |
| `new.private_vaults` | string list (vault folder names) | `{ "tricentis-vault" }` | Vaults all of whose areas count as private. Also used by `vault_rules`: a rule that matches only through a link never takes the directory away from a private vault named by a later rule. |

## Filters, lists and groups

| Option | Type | Default | Effect |
| --- | --- | --- | --- |
| `lists` | table name = definition | `{}` | Named lists: a filter plus a sort order, for example `{ ["small"] = { effort = "<=S", sort = "roi" } }`. Run with `:Tasks list --list=<name>`. One of these replaces a saved or built-in list of the same name. A bad definition is skipped and named. See [COMMANDS.md](COMMANDS.md#tasks-lists). |
| `area_groups` | table name = `{ include, exclude?, desc? }` | `{}` | Area groups on top of `<vault>/area-groups.json`; one here replaces a group of the file with the same name. `include` and `exclude` are area names or `*` / `?` globs. |
| `quick_wins.min_value` | integer 1..5 | `4` | A quick win has at least this value (and an effort within `quick_wins.max_effort`); both have to be written on the task. |
| `quick_wins.max_effort` | effort (`XS`..`XL` or days like `0.5d`) | `"S"` | The largest effort of a quick win. |

## Staleness, check and the CI gate

| Option | Type | Default | Effect |
| --- | --- | --- | --- |
| `staleness.git_timeout_ms` | positive integer | `20000` | One `git log` call of the `--stale=refs` check is given up after this time. |
| `staleness.budget_ms` | positive integer | `30000` | Time all git calls of one `--stale=refs` run may take together; the remaining files are dated by their modification time. |
| `staleness.repo_bases` | string list (full paths) | `{}` | Folders that hold the repositories by name (`<base>/<area>`); used to look up refs and code places. The entries are taken as written (`~` is not expanded). Empty: derived from the location of the vault and `$REPOS_DIR`. |
| `check.ui_words_off` | string list | `{}` | Vaults (a name of `vaults`, or a folder) for which `check` gives no `ui-word-without-ux` hint. |
| `ci.lint_timeout_ms` | positive integer | `120000` | Time after which the vault's `md_lint.lua` is killed in the CI gate. |
| `ci.trust_vault_lint` | boolean | `false` | Let the CI gate run `<vault>/TOOLS/scripts/md_lint.lua`, which is code from the vault. |

The `ci` options are read by the gate module (`require("tasks_nvim").ci`). No `:Tasks` verb runs
the gate, and the headless `tasks ci` does not call `setup()`: there the timeout is the default,
and trust is given with `--trust-vault-lint` or `TASKS_TRUST_VAULT_LINT=1`.

## Attachments, reports, sheets and other apps

| Option | Type | Default | Effect |
| --- | --- | --- | --- |
| `attach.screenshot_dirs` | string list | `{}` | Folders `attach from=latest` looks into; `~` and variables are expanded. Empty: the usual screenshot folders of the system. |
| `attach.max_age_s` | positive integer | `300` | `attach from=latest` takes only a file changed within this many seconds. |
| `reports` | table | `{}` | Section of the report options. |
| `reports.rules_vault` | string | not set | Folder of a rules vault (holding `rulesets/`) whose rule ids a report links. Unset: `$RULES_VAULT`; with neither, a rule id stays text. |
| `sheet_run.testing_cli` | string | not set | Path of testing.nvim's `scripts/testing.lua` for `:Tasks sheet-run` and `sheet-ai`. Unset: looked for in `$TESTING_NVIM_DIR`, `$REPOS_DIR`, next to the vault, and in the lazy.nvim folder. |
| `open` | table | `{}` | Section of the options for showing a task elsewhere. |
| `open.web_dir` | string | not set | A tasks-web checkout (the folder with `tasks.html`) for `:Tasks open --web`. `:Tasks web` falls back to `$REPOS_DIR/tasks-web`; `open` does not. |

## Learning tree

The view of `:Tasks learn`.

| Option | Type | Default | Effect |
| --- | --- | --- | --- |
| `learning.auto` | boolean | `false` | Attach the view by itself when a learning path or a task with `## Lernpunkte` is shown (group `TasksLearnAuto`). |
| `gamification` | boolean | `true` | Show XP, level and open rewards in the view, with a one-line message on a new level. `false` hides them; the tree and its progress stay. |

## Integrations and AI

| Option | Type | Default | Effect |
| --- | --- | --- | --- |
| `tree` | boolean or `{ keys = { done?, claim? } }` | `true` | Register the vault at `lib.nvim.tree.registry` (the tree view of filetree.nvim): a count of open tasks on area folders, a view `tasks`, and the actions "finish" and "claim". `false` registers nothing. |
| `tree.keys.done` | string, list of strings or `false` | not set | Key for "finish" in the tree buffer; unset or `false`: only in the tree's menu. |
| `tree.keys.claim` | string, list of strings or `false` | not set | The same for "claim". |
| `integrations.ui_menu` | boolean | `true` | Entries of tasks.nvim in the context menu of ui.nvim. Read when the menu opens. |
| `ai` | `true`, `false` or `"auto"` | `"auto"` | `false`: `:Tasks agent` is refused and not completed, no agent keys or menu entries, and `:Tasks sheet-ai ask` is refused. `true`: offered. `"auto"`: offered where ai.nvim can be loaded or ai-desktop is installed or running. `:checkhealth tasks_nvim` shows what is found. |

## Keys

All entries are buffer-local. A value is a key (string); `false` switches that action's key off.
An action you do not name keeps its default, an unknown action name is reported. See also
[BINDINGS.md](BINDINGS.md).

### Dashboard

`keys.dashboard` holds the keys of the list window, `keys.dashboard_input` those of the input
window (normal and insert mode). The `agent` actions get a key only while the AI functions are on.

| List window option (string or `false`) | Default | Input window option (string or `false`) | Default | Action |
| --- | --- | --- | --- | --- |
| `keys.dashboard.status` | `"s"` | `keys.dashboard_input.status` | `"<M-s>"` | advance the status |
| `keys.dashboard.prio` | `"p"` | `keys.dashboard_input.prio` | `"<M-p>"` | advance the prio |
| `keys.dashboard.done` | `"D"` | `keys.dashboard_input.done` | `"<M-d>"` | finish (asks first) |
| `keys.dashboard.filter` | `"f"` | `keys.dashboard_input.filter` | `"<M-f>"` | set a filter |
| `keys.dashboard.lists` | `"gl"` | `keys.dashboard_input.lists` | `"<M-l>"` | named lists |
| `keys.dashboard.sort` | `"o"` | `keys.dashboard_input.sort` | `"<M-o>"` | cycle the sort |
| `keys.dashboard.export` | `"e"` | `keys.dashboard_input.export` | `"<M-e>"` | export tasks |
| `keys.dashboard.rescan` | `"r"` | `keys.dashboard_input.rescan` | `"<M-r>"` | rescan the vault |
| `keys.dashboard.attach` | `"ga"` | `keys.dashboard_input.attach` | `"<M-i>"` | attach a screenshot |
| `keys.dashboard.agent` | `"gh"` | `keys.dashboard_input.agent` | `"<M-h>"` | hand the task to an agent |
| `keys.dashboard.agent_run` | `"gH"` | `keys.dashboard_input.agent_run` | `"<M-H>"` | hand it to an agent and run |
| `keys.dashboard.backlog` | `"gb"` | `keys.dashboard_input.backlog` | `"<M-b>"` | Backlog of the area |
| `keys.dashboard.roadmap` | `"gr"` | `keys.dashboard_input.roadmap` | `"<M-m>"` | ROADMAP of the area |
| `keys.dashboard.preview` | `"gp"` | `keys.dashboard_input.preview` | `"<M-v>"` | preview in the browser |
| `keys.dashboard.help` | `"g?"` | `keys.dashboard_input.help` | `"<M-?>"` | help |
| `keys.dashboard.view` | `"v"` | `keys.dashboard_input.view` | `"<M-g>"` | list or stage view |
| `keys.dashboard.assign` | `"P"` | `keys.dashboard_input.assign` | `"<M-a>"` | give a plan and stage |
| `keys.dashboard.move_down` | `"J"` | `keys.dashboard_input.move_down` | `"<M-j>"` | move down in its stage |
| `keys.dashboard.move_up` | `"K"` | `keys.dashboard_input.move_up` | `"<M-k>"` | move up in its stage |

### New task form

| Option | Type | Default | Action |
| --- | --- | --- | --- |
| `keys.form.tick_space` | string or `false` | `"<Space>"` | tick or untick the line (elsewhere the key keeps its meaning) |
| `keys.form.tick_enter` | string or `false` | `"<CR>"` | the same |
| `keys.form.submit` | string or `false` | `"<C-s>"` | submit (normal and insert) |
| `keys.form.cancel` | string or `false` | `"q"` | cancel (normal) |
| `keys.form.cancel_ctrl` | string or `false` | `"<C-q>"` | cancel (normal and insert) |
| `keys.form.help` | string or `false` | `"g?"` | help |
| `keys.form.icon` | string or `false` | `"<C-e>"` | pick the icon with emojis.nvim |

### Plan view

| Option | Type | Default | Action |
| --- | --- | --- | --- |
| `keys.plan.follow` | string or `false` | `"<CR>"` | open the plan or task named under the cursor |

### Learning tree

No key is bound by default.

| Option | Type | Default | Action |
| --- | --- | --- | --- |
| `keys.learning.cycle` | string or `false` | `false` | next mark of the point under the cursor |
| `keys.learning.promote` | string or `false` | `false` | make a task of the point |
| `keys.learning.unpromote` | string or `false` | `false` | take the promotion back |
| `keys.learning.image` | string or `false` | `false` | show the point's image |
| `keys.learning.follow` | string or `false` | `false` | open the promoted task |
| `keys.learning.xp` | string or `false` | `false` | set the XP of the point |

### Checklist buffer

| Option | Type | Default | Action |
| --- | --- | --- | --- |
| `keys.checklist.add` | string or `false` | `"a"` | add an entry |
| `keys.checklist.toggle` | string or `false` | `"x"` | tick or open again |
| `keys.checklist.open` | string or `false` | `"<CR>"` | open the entry as a file |
| `keys.checklist.delete` | string or `false` | `"D"` | delete the entry |
| `keys.checklist.promote` | string or `false` | `"T"` | make the entry a task |
| `keys.checklist.indent` | string or `false` | `">>"` | nest under the entry above |
| `keys.checklist.outdent` | string or `false` | `"<<"` | one level out |
| `keys.checklist.split` | string or `false` | `"gs"` | make a point of the text an entry |
| `keys.checklist.join` | string or `false` | `"gJ"` | put it back into the parent's text |
| `keys.checklist.filter` | string or `false` | `"f"` | filter |
| `keys.checklist.clear` | string or `false` | `"F"` | clear the filter |
| `keys.checklist.state` | string or `false` | `"s"` | show all, open or done |
| `keys.checklist.refresh` | string or `false` | `"r"` | read the files again |
| `keys.checklist.lists` | string or `false` | `"gl"` | pick another list |
| `keys.checklist.close` | string or `false` | `"q"` | close the buffer |
| `keys.checklist.help` | string or `false` | `"g?"` | help |
