# Glossary

The words this repository uses, explained as far as they matter here. It is not
a manual: each entry says what the term means in tasks.nvim and where to read
more. How it is used, scenario by scenario, is in [WORKFLOWS.md](WORKFLOWS.md).

- [Vault and tasks](#vault-and-tasks)
- [Fields and order](#fields-and-order)
- [Plans and larger units](#plans-and-larger-units)
- [Working and finishing](#working-and-finishing)
- [For programs](#for-programs)
- [Family libraries](#family-libraries)

## Vault and tasks

| Term | Meaning here | More |
| --- | --- | --- |
| **vault** | The folder that holds the areas, set with `setup({ vault = ... })` or `$TASKS_VAULT`. | [WORKFLOWS.md](WORKFLOWS.md#vocabulary) |
| **area** | One unit of work inside the vault (a repository, an app): a folder with `ROADMAP/` for open tasks and `Backlog/` for finished ones. | [WORKFLOWS.md](WORKFLOWS.md#vocabulary) |
| **task id** | `<area>/<slug>`, the same in commands, `blocked_by` and exports. | [WORKFLOWS.md](WORKFLOWS.md#vocabulary) |
| **folder task** | A task in a folder of its own, which can hold `assets/` such as screenshots and logs. | [ENGINE.md](ENGINE.md#folder-tasks) |
| **index** | `<area>/ROADMAP/TASKS.md`, the overview generated from the task files; never edited by hand. | [COMMANDS.md](COMMANDS.md#tasks-index-area---all---check) |
| **area group** | One name for several areas wherever a filter takes one; a filter, never a place for tasks. | [COMMANDS.md](COMMANDS.md) |

## Fields and order

| Term | Meaning here | More |
| --- | --- | --- |
| **status** | `open`, `doing`, `decision` (waits for you), `blocked` or `parked`; `done` only in `Backlog/`. | [WORKFLOWS.md](WORKFLOWS.md#vocabulary) |
| **actor** | Who can do the task: `cdx` (an AI session alone), `me` (only you), `pair` (the AI drafts, you decide). | [ENGINE.md](ENGINE.md#value-return-on-effort-and-actor) |
| **effort** | A size (`XS` to `XL`) or a number of days (`3d`). | [WORKFLOWS.md](WORKFLOWS.md#vocabulary) |
| **value / prio** | `value` (1 to 5) is the expected benefit, `prio` the order decision a human makes. | [ENGINE.md](ENGINE.md#value-return-on-effort-and-actor) |
| **quick win** | A task with a high written value and a small written effort (the limits are set by `quick_wins`). | [ENGINE.md](ENGINE.md#value-return-on-effort-and-actor) |
| **blocked_by** | A hard edge: the task cannot start before the named ones are finished. | [WORKFLOWS.md](WORKFLOWS.md#4-one-task-must-not-start-before-another--works-today) |
| **after** | A soft edge, "should come after": it never blocks. | [ENGINE.md](ENGINE.md#soft-edges-order-plans-and-the--plan-section) |
| **waits_for** | What a parked task waits for from outside, one key of your own words; `:Tasks release <key>` brings the group back. | [ENGINE.md](ENGINE.md#parked-with-a-reason-waits_for) |
| **routine** | A task with `repeat=`: finishing a round starts the next one. | [ENGINE.md](ENGINE.md#routines-repeat) |

## Plans and larger units

| Term | Meaning here | More |
| --- | --- | --- |
| **plan** | An optional file for an undertaking: goal, boundaries, stage names. Tasks join with `plan:` and `phase:`. | [ENGINE.md](ENGINE.md#soft-edges-order-plans-and-the--plan-section) |
| **project** | The level above plans; plans name it, and it may own tasks itself. | [COMMANDS.md](COMMANDS.md) |
| **learning path** | A tree of learning points with progress and XP, under `ROADMAP/paths/`. | [ENGINE.md](ENGINE.md#learning-paths-roadmappaths) |
| **milestone** | A fixed set of things to finish by a day. | [ENGINE.md](ENGINE.md#milestones-roadmapmilestones) |

## Working and finishing

| Term | Meaning here | More |
| --- | --- | --- |
| **claim** | A reservation of an open task for a limited time (4 hours by default), kept outside the task file; `list` shows it as `doing`. | [ENGINE.md](ENGINE.md#claims) |
| **next** | The best task to start now, with the reason, or an honest empty answer (`:Tasks next`). | [COMMANDS.md](COMMANDS.md#tasks-next-areaall---n3---actorcdxmepairnone) |
| **done** | Finishing a task: the file moves to `Backlog/`, its README gets a row and the index is regenerated; `reopen` brings it back. | [ENGINE.md](ENGINE.md#done-rule-r6) |
| **check** | The findings about the vault: broken fields, dead references, outdated indexes. | [ENGINE.md](ENGINE.md#findings-of-check) |
| **dashboard** | The interactive list with filter chips, marks and bulk actions (needs snacks.nvim; a plain list without it). | [COMMANDS.md](COMMANDS.md#the-dashboard-tasks-list-areaall-without---to----format) |

## For programs

| Term | Meaning here | More |
| --- | --- | --- |
| **headless CLI** | The same verbs without an editor (`bin/tasks`, `scripts/tasks.lua`), for scripts, CI and AI sessions. | [ENGINE.md](ENGINE.md#headless-cli----scriptstaskslua) |
| **tasks-export** | The versioned JSON documents about a vault that other programs read (`tasks call ...`). | [CONTRACT.md](CONTRACT.md) |
| **ops** | The one door for programs to change a vault: a list of operations, carried out by the engine (`tasks call ops`). | [CONTRACT.md](CONTRACT.md#writing-tasks-ops1) |

## Family libraries

| Term | Meaning here | More |
| --- | --- | --- |
| **lib.nvim** | Shared base of the plugins of this family: command layer, notifications, file writes, progress. | [lib.nvim](https://github.com/WKDSteve/lib.nvim) |
| **ui.nvim** | Optional here: it draws the themed dialogs and the prompt for missing fields, and its right-click menu gets this plugin's entries. | [ui.nvim](https://github.com/WKDSteve/ui.nvim) |
| **testing.nvim** | Test runner of this family; runs the specs headless. | [testing.nvim](https://github.com/WKDSteve/testing.nvim) |
