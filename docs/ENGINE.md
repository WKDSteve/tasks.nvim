# `tasks_nvim` -- the task engine

Open work in a task vault is one Markdown file per task
(`<area>/ROADMAP/tasks/<slug>.md`, flat-YAML frontmatter; or a *folder task*
`<slug>/<slug>.md` that can hold assets), with a generated
overview per area (`<area>/ROADMAP/TASKS.md`). This namespace reads, ranks,
indexes, creates, changes, finishes and checks those files.

It is **pure Lua with no UI and no notifications**: functions return data or
`nil, err`, and the callers decide how loud to be. The editor commands and the
headless CLI are front ends over it.

**Why `lua/tasks_nvim/`.** `tasks` is a generic word, so a plugin shipping
`lua/tasks/` could shadow (or be shadowed by) another one; the `_nvim` suffix is the
fleet's convention for exactly that case.

**Setup.** There is no built-in vault path. Call `require("tasks_nvim").setup({ vault = "<dir>",
extra_areas = { ... } })` or set `$TASKS_VAULT` (and, for the headless CLI, `$TASKS_EXTRA_AREAS`,
comma separated). `extra_areas` names folders that are areas although they hold neither
`ROADMAP/` nor `Backlog/`.

```
lua/tasks_nvim/
├── init.lua      lazy aggregator (tasks_nvim.vault, ...) and `setup`
├── fsio.lua      byte-exact file primitives (atomic write, O_EXCL create, CRLF helpers)
├── cut.lua       the beginning of a text within a number of bytes, cut between two characters
├── shown.lua     a value from a file as a message shows it: one line, cut between two characters
├── vault.lua     vault root, areas, paths, id/slug validation
├── vault_marker.lua  the optional marker file `tasks-vault.json` (read strictly, written once)
├── model.lua     task record, enums, ranking, filters (parsed files cached by mtime + size)
├── filter_opts.lua  `--status=a,b` style options -> `Tasks.Filter` (shared by CLI, commands, dashboard)
├── scan.lua      collect task files (open and Backlog)
├── index.lua     render/write ROADMAP/TASKS.md, global export text
├── mutate.lua    template, new, set, done (plan / execute / rollback), folderize, attach
├── done_flow.lua the one entry for finishing a task (`mutate.done` + the follow-up chain, empty so far)
├── steps.lua     the optional `## Plan` section of a task: progress, tick_all, acceptance hint (pure)
├── questions.lua the optional `## Offene Fragen` section: questions, options, the recommendation, `answer` (pure)
├── plans.lua     plan files under ROADMAP/plans (parse, scan, new, close)
├── plan.lua      readiness, scopes, stages, leverage, effective prio, critical path, cycles (pure)
├── plan_scope.lua  reads the vault for the plan (open tasks, finished ids, the scope asked for)
├── plan_view.lua   a plan as Markdown / tsv / ids, the next-task texts
├── estimate.lua  sums of effort and value that name what is missing (pure)
├── next_pick.lua the best ready task, the reason, the honest empty answers (pure)
├── machine_rights.lua what each of the user's machines may be given (their own file)
├── next_list.lua the list to send to a machine without the vault, nothing private in it
├── batch.lua     several `set` / `done` steps with one index write per area; `release` of a `waits_for` key
├── waits.lua     what the parked tasks wait for: counts per `waits_for` key, the texts, the release steps (pure)
├── soft.lua      the one probe for soft dependencies (mdview, snacks, cascade, ...)
├── form.lua      the Markdown form of `task new` (template, parse, validate, tick rules)
├── check.lua     rule checker
├── frecency.lua  visit score behind `--sort=frecency` (pure scoring + a small state file)
├── staleness.lua `--stale=refs`: referenced files changed since `updated`
├── ci.lua        CI gate: check + index --check + md_lint
├── cli.lua       command-line front end
└── @types/       LuaLS types
scripts/tasks.lua   headless entry (nvim --headless -u NONE -l)
scripts/tasks-ci.lua  same as `tasks.lua ci`, the one entry point for a pipeline
scripts/tasks-html.lua  one-file HTML overview: a consumer of `list`, `plan --format=tsv` and `next`
TESTS/              specs (run with scripts/test.sh, i.e. testing.nvim)
```

## Modules

| Module | What it does | Key functions |
|---|---|---|
| `tasks_nvim.vault` | Resolves the vault root (`opts.root`, `set_root`, `configure`/`setup`, then `$TASKS_VAULT`; no default path). Run from inside a linked worktree of the clone `$TASKS_VAULT` lies in, the same folder of that worktree takes its place (`worktree_vault`, read from the `.git` file): a session in a vault worktree of its own writes there, not into the shared main checkout. An *area* is a folder holding `ROADMAP/` or `Backlog/`, plus the configured `extra_areas`; `_`-prefixed folders, `TEMPLATES` and `TOOLS` are skipped. Builds every path; whitelists area names (no trailing dot: Windows drops it), slugs and ids before they become path segments; `is_reserved_name` knows the Windows device names. An area must be spelled exactly like its folder (`has_area`, `dir_listed`; `scan.find` too): on Windows `LIB.NVIM` or `lib.nvim.` would otherwise reach the folder `lib.nvim` under a different id. | `root`, `worktree_vault`, `areas`, `has_area`, `dir_listed`, `tasks_dir`, `index_path`, `backlog_dir`, `parse_id`, `valid_slug`, `is_reserved_name` |
| `tasks_nvim.vault_marker` | The optional marker file `tasks-vault.json` in the vault root (see [The marker file](#the-marker-file-tasks-vaultjson)): `read(root)` (one read per read scope), `validate(text)` (pure), `status(root)`, `render`, `write` (never over a file that is there). | `read`, `validate`, `status`, `render`, `write`, `FILE`, `KEYS`, `LAYOUT_VERSION` |
| `tasks_nvim.area_groups` | Area groups: a filter name that stands for several areas. Read from `<vault>/area-groups.json` (`{ "version": 1, "groups": { "<name>": { "include": [...], "exclude": [...], "desc": "..." } } }`; `include` / `exclude` hold exact area names or `*`/`?` globs, matched by lib.nvim's glob matcher) plus `setup({ area_groups })` (wins by name, Neovim only). A group's members are the vault's areas that match `include` and no `exclude`, so a new area joins by its name. An area of the same name wins (`shadowed`); groups do not nest; an area may be in several; `all` is reserved (the keyword for every area). A bare marker key (`<!-- tasks:plan nvim -->`) stays an area or a plan slug: a block reaches a group by `area=`, which `plan <group> --write` records. `vault.area_scope(root, name)` is the one question every filter asks (`scan.open_tasks`, `plan_scope.load`, `next_pick`, the contract's `list` / `order` / `next` / `finished`, `list --done`, `plans`, the dashboard); writes keep `has_area`, and `mutate.new` refuses a group with its members named. A broken file is no groups plus a note (`check`: `area-groups-invalid`). | `load`, `decode`, `normalize`, `all`, `get`, `names`, `members`, `resolve`, `not_a_target_message` |
| `tasks_nvim.model` | `parse_text` / `from_file` turn a file into a `Tasks.Task`. `categories(task)` is the effective category set (below). A broken file is still returned, with `errors` / `error_codes` and `valid = false`: one bad file never hides the rest. `summary` is the frontmatter `summary`, else the first body paragraph. Sorting is status rank (`doing`, `decision`, `blocked`, `open`, `parked`), then prio, then area, then slug; `sort(tasks, order)` also knows `prio-effort` and `severity` (below). | `parse_text`, `from_file`, `sort`, `compare`, `parse_sort`, `effort_days`, `filter`, `is_date`, `days_between`, `reset_parse_cache` |
| `tasks_nvim.wikilinks` | Obsidian wikilinks in `blocked_by`, `after`, `plan` and `touches`. `read` says what one value names: `plain` (an id, checked by the caller), `id` (`[[<area>/<slug>]]` with or without `\|alias` / `#heading`, or the vault path of a task, folder task, plan or finished file, `.md` optional), `slug` (a bare `[[<slug>]]`, date prefix dropped) or `bad`. `parse_text` turns the id forms into ids at once and leaves the bare slugs in `task.wikilinks`; `scan` settles them with `resolve` against `build_index` (every task and plan id by slug, from the folder listings alone, once per call or read scope and only when a task has such a link): one id replaces the link, none or several leave it as written in `blocked_by` / `after` (an unresolved `plan` leaves the task without a plan) and name it in `task.link_problems` (`check`: `wikilink-dangling`, `wikilink-ambiguous` with the candidates; the task waits like on a dangling id). The writer: `mode` (`opts.links`, a `links` that `setup()` set (`config.given`), `$TASKS_LINKS`), `render` (`plain`: the id; `wikilink`: the file name when the slug is unique (`[[<slug>]]`, a finished task `[[YYYY-MM-DD_<slug>]]`), else `[[<vault path>\|<id>]]`), `forms` (an id the file already names keeps its form there, one typed as a wikilink keeps that, the rest is rendered). `split` cuts a typed list (`[[a]], b/c`, the file's `["[[a]]", ...]`) with `[[...]]` and quotes as atoms. `slug_referrers` names the tasks whose raw fields hold a bare `[[slug]]`; `mutate.new` uses it to warn when a new slug makes those links ambiguous (`ambiguity_message`). | `read`, `split`, `build_index`, `resolver`, `resolve`, `typed_id`, `mode`, `render`, `forms`, `slug_referrers`, `ambiguity_message` |
| `tasks_nvim.release` | The release a plan or project is due for (`release:`): `read` (a malformed entry or a repository twice is `release-bad`), `entries_of` (a write's value), `unknown_repos` (against `commit-links.json`) |
| `tasks_nvim.touches` | The plans a task or a plan plays into (`touches:`): `read` (ids or wikilinks; a bare `[[slug]]` left for the caller to resolve, an entry that is no id `bad-touches`), `problems` (`check`'s `bad-touches`, `touches-own-plan`, `touches-unknown`), `finished_plan_lookup` (a closed plan of a Backlog, never a finished task, project or path). Never a membership: `closes_plan`, `plans.members`, stages and critical path do not read it. | `read`, `problems`, `finished_plan_lookup` |
| `tasks_nvim.mdlinks` | The relative Markdown links of a file (`[]()`, `![]()`, `[id]: target`), outside the frontmatter, fenced code blocks and inline code; `http(s):`, `mailto:`, any other scheme, `#anchor`, absolute paths and a machine's paths (`$REPOS_DIR/...`, `~/...`) are not relative. `shift` gives every relative link outside `assets/` one `../` more (what `folderize` and `attach` write when a file moves into its folder form), `missing` lists the links whose file is not there (`check`). | `scan`, `is_relative`, `is_asset`, `shift`, `resolve`, `missing` |
| `tasks_nvim.link_index` | What each file of the vault links to, kept in the git folder of the checkout (`<git dir>/tasks-nvim/links-*.mpack`), so that `relink.follow` reads only files that changed or link to a moved one. A file counts as unchanged by size, modification time, change time and file number; a file younger than 2 s is not kept; safe to delete. | `open`, `path` |
| `tasks_nvim.relink` | Relative links that follow a moved file: `rewrite(text, old_dir, new_dir, moves)` rewrites a link only when it would name another file after the moves (the shortest way, `#anchor` and a leading `./` kept), `follow(root, moves)` does it for the files below `ROADMAP/`, `MEETINGS/` and `CONTACTS/` of every area and the moved files (`done`, `reopen`, `moves.move`, `folderize`, `attach`), `repair(root, areas, { dry_run })` mends dead links by slug (`tasks relink`). | `rewrite`, `follow`, `repair`, `relpath`, `files` |
| `tasks_nvim.filter_opts` | Turns the textual options of a front end (`status=a,b`, `prio=<=2`, `effort=S,M`, `stale=refs`, ...) into a `Tasks.Filter`. Unknown words and empty values are errors, never silently ignored. | `parse`, `split_commas` |
| `tasks_nvim.plan` | The plan of a set of open tasks, pure: `blocked_by` (hard), `after` (soft), the stage order of plan files. `classify` / `ready` are THE definition of "can be started" (open / doing / decision with no open blocker; a finished blocker is met; an unknown blocker is not; a parked blocker or a cycle is `stuck`, a task parked itself is `parked` whatever it waits for): `list --ready`, the dashboard, `next` and the plan all ask it. `scope_for` is a task plus everything before it across areas. `build` returns stages (earliest possible, Kahn; soft edges and plan stages move a task later, never make it wait; a soft edge that would close a cycle is dropped with a warning), the order inside a stage (status, effective prio, `order`, leverage, effort, id), `same-file` marks (tasks of one stage naming the same file in `refs`), leverage, the effective prio with the inversion, the critical path (unknown effort counts as one day and is counted), cycles (iterative Tarjan: a long chain cannot overflow the stack; members named, left out of the stages) and warnings. | `index`, `classify`, `ready`, `scope_for`, `build` |
| `tasks_nvim.edges` | What a change of `blocked_by`, `after`, `plan` or `phase` would break, asked BEFORE the write (`validate(id, proposal, { root })` -> a list of problems, empty when the change is clean). The rules and codes are `check`'s: `blocked-by-self` / `after-self`, `blocked-by-dangling` / `after-dangling` (a finished blocker is met and allowed), `blocked-by-cycle` (judged on the whole graph with the change applied, stage gates of the plan files included; a soft `after` that closes a circle is not an error), `plan-unknown`, `plan-phase` (the plan lists stages and the phase is not one of them; `check` warns, a change that has not happened yet is refused). Pure over one pass of the vault; nothing is written. | `validate` |
| `tasks_nvim.moves` | Moving a task to another area, stage 1: `preview(id, to_area, { root })` answers whether the move could be made (the area exists, the slug is free there among open tasks, finished tasks and plans: otherwise `conflicts` with `slug-taken`) and what would dangle (`references`: the `blocked_by`, `after` and `refs` of other tasks, the `target` of a plan file, a configured document that names the id, the `point:` of tasks promoted out of this one, the arrows of learning points in tasks and paths, a `refs:` entry that is the file's path), with notes such as a plan that does not list the new area. `move` makes it with a rollback. With `opts.new_slug` both are a rename within the area (`tasks rename`). A finished task keeps its `point:`, a generated document is only reported. A learning path itself is not renamed. | `preview`, `move`, `rename_arrows` |
| `tasks_nvim.steps` | The optional `## Plan` section of a task (`- [ ] 1. step -- Acceptance 1`): `parse` reads progress ("2/4") and the step texts, `tick_all` ticks the open steps byte-exactly (line endings kept; a step marked `(dropped)` / `(entfaellt)` is struck from the count and never ticked; code fences and other sections are not the plan), `uncovered_acceptance` names acceptance points no step refers to (a hint in `check`, never an error). A task without the section is complete: nothing is said about it. | `parse`, `tick_all`, `uncovered_acceptance`, `template_section` |
| `tasks_nvim.plans` | Plan files, `<area>/ROADMAP/plans/<slug>.md` (or the folder form `<slug>/<slug>.md`, whose other files are assets: `assets` lists them): frontmatter `title`, `status` (planning / doing / parked / done), `areas`, `target`, `phase_order`, `gate` (`hard`), `links` (http/https), dates; no task list. `parse` / `from_file` always return a plan (a broken one carries errors), `area` / `all` / `find` read them, `members` picks the tasks that name one, `new` creates one (never overwrites), `close` finishes one like a task (moved to `Backlog/FEATURES/`, a README row, snapshot and rollback), `summary` says what a finished plan amounted to. | `parse`, `area`, `all`, `find`, `members`, `new`, `close`, `summary` |
| `tasks_nvim.contacts_io` | Contacts as vCard (3.0, 4.0) and CSV: `parse_vcf`, `parse_csv`, `write_vcf`, `write_csv`, `import_file`, `export`; offline, see [Contacts](#contacts-contacts) |
| `tasks_nvim.chapters` | The chapters of a recording, `<name>.chapters.vtt` (WebVTT) beside the video or sound: `parse` (with `problems`), `render`, `check` (what a caller sent), `of` (the recordings below a folder with their chapters), `set` (under the lock of the chapters file, on the version read). Moving a folder takes them along; no operation moves, copies or deletes a single attachment |
| `tasks_nvim.contacts` / `tasks_nvim.contact_write` | Contact files, `<area>/CONTACTS/<slug>.md` (or the folder form `<slug>/<slug>.md`), see [Contacts](#contacts-contacts): `parse` (`name`, `org`, `role`, `emails`, `phones`, `tz`, `tags`, the text and the notes section), `area`/`all`/`find`, `is_email`, `is_phone`, `scrub` (takes a mail address and a phone number out of a text); `contact_write.new`/`set`/`delete`/`edit_text` under the lock of the file, on the version the caller read |
| `tasks_nvim.time_types` | The types and categories of the calendar entries of a vault: the built-in ones plus `<vault>/time-types.json` ([Own types](#own-types-of-a-vault-time-typesjson)). `load(root)` gives the book every function that asks about a type takes, with what was left out (`notes`) and why the file cannot be used (`err`) |
| `tasks_nvim.time_types_write` | Writing `<vault>/time-types.json`: `change(root, kind, name, patch, { if_match, dry_run })` makes, changes, hides or (without `patch`) removes one type or category under the lock of the file, and says which entries count otherwise |
| `tasks_nvim.time_entries` / `tasks_nvim.time_write` | Calendar entries that are no meetings, one file per day `<area>/TIME/<YYYY-MM-DD>.md` (private study time: `<area>/STUDY/`, `opts.calendar = "study"`), see [Calendar entries](#calendar-entries-time): `parse_line`, `parse`, `render`, `entry_line`, `sum_of`, `validate`, `read_doc` (`time-blocks/1`), `merge` (an import by key: an entry changed by hand stays), `area`/`all`; `time_write.add`/`set`/`remove`/`import` under the lock of the day file, on the version the caller read; `tasks_nvim.time_stats.build` counts a window ([Figures over a window](#figures-over-a-window-time_stats)), `tasks_nvim.time_by_path.build` the time of both calendars per learning path ([Time per learning path](#time-per-learning-path-time_by_path)) |
| `tasks_nvim.ics_io` | An iCalendar file (`VEVENT`) as a `time-blocks/1` document, see [Calendar entries](#calendar-entries-time): `to_blocks(text, opts)` (pure; `opts.tz`, `type`, `reason`, `source`), the zones of the file or the ones it knows (`ZONES`), `duration` |
| `tasks_nvim.checklist` | Checklists, see [Checklists](#checklists-_list-): lists as folders `_list-<slug>/` (`list.md`: the name), an entry per file (`title`, `created`, `done`, `tags`, Markdown text; the folder form with `assets/`); `lists`/`list`/`list_new`/`list_set`/`list_delete`, `entries`/`entry_ids`/`find`/`filter`, `split_tags` (the `#words` of a typed line), `add`/`set`/`delete`/`promote` under the lock of the file, on the version the caller read |
| `tasks_nvim.meetings` | Meeting files, `<area>/MEETINGS/<slug>.md` (or the folder form `<slug>/<slug>.md`), see [Meetings](#meetings-meetings): a meeting is no task and names its tasks (`tasks:`); `by_task` derives the meetings of a task. `parse` / `from_file` always return a meeting (a broken one carries errors; a parse cache by mtime and size), `area` / `all` / `find` read them, `online_service` tells the service of an address, `parse_duration`, `parse_notify`, `is_tz` read the fields; a series (`repeat`) is computed into its occurrences (`occurrence_days`, `expand`), `find_any` also reads an occurrence without a file. | `parse`, `from_file`, `area`, `all`, `find`, `find_any`, `by_task`, `less`, `online_service`, `occurrence_days`, `occurrence`, `expand` |
| `tasks_nvim.meeting_write` | Writing meetings under the file lock, on the version read: `new`, `set`, `close`, `capture` (one line of the minutes), `attend`, `followups` (tasks of the follow-ups), `board_save` (a whiteboard, replaced only on the version read); `renames_for_move` and `tick_done` for `move_area` and `done`; pure body helpers (`capture_body`, `attend_body`, `tick_item`, `add_items`, `append_to_section`, `set_section`). | `new`, `set`, `close`, `capture`, `attend`, `followups`, `board_save`, `edit` |
| `tasks_nvim.meeting_quick` | The quick capture of a meeting: one line (day, time, duration, all-day, address, `@place`, `#task`, `!notify`, the rest the title) read into a proposal of the fields of `meeting_new`, with what it assumed and the words it could not read. Pure. | `parse` |
| `tasks_nvim.lernbaum` | The learning tree of `## Lernpunkte`, see [Learning paths](#learning-paths-roadmappaths): nodes with marks, keys, reasons, arrows, notes and images; the parent rule, progress counted apart, the problems of one file; `render` gives the text back byte for byte. Pure. | `parse`, `render`, `set_state`, `set_xp`, `set_task_xp`, `suggest_xp`, `to_xp`, `node`, `progress_text`, `promoted_ids` |
| `tasks_nvim.lernlevel` | The levels of a learning path (`## Level`), see [XP, levels and rewards](#xp-levels-and-rewards-optional): thresholds in XP or percent, badges, rewards; the level reached, the next, the rewards not granted; `set_reward` writes back byte for byte. Pure. | `parse`, `evaluate`, `set_reward` |
| `tasks_nvim.paths` | Learning paths, `<area>/ROADMAP/paths/<slug>.md` (read by `plans` with `kind = "path"`): list, make, change, finish, change one learning point on disk, give the promoted points the XP of their tasks and mark a reward granted. | `from_file`, `area`, `all`, `find`, `new`, `set`, `close`, `point`, `set_reward`, `task_xp`, `with_xp` |
| `tasks_nvim.milestones` | Milestones, `<area>/ROADMAP/milestones/<slug>.md` (or the folder form), see [Milestones](#milestones-roadmapmilestones): a dated bundle of ids (`includes`) of tasks, plans, projects, paths and meetings. `parse` / `from_file` always return a milestone (a broken one carries errors), `area` / `all` / `find` read them, `member` resolves an id (kind, done or open), `progress` / `units` count, `overlaps` names a member that is in it twice, `settle` reaches and opens them again after a write, `new` / `set` write them under the file lock. | `parse`, `from_file`, `area`, `all`, `find`, `member`, `complete`, `progress`, `overlaps`, `settle`, `new`, `set` |
| `tasks_nvim.plan_scope` | The impure edge of the plan: one scan of the open tasks, finished ids looked up in the Backlogs when a blocker is not open, the scope cut like the commands do (area, `--for`, filters); `filter_readiness` serves `list --ready|--waiting`. `shared` is ONE pass over the vault (open tasks, finished ids, plan files, which file a ref means) that `load`, `filter_readiness` and the dashboard reuse. The marker blocks of documents: `refresh_document` (every block of a file, after a finish), `write_block` (`plan --write`), `marker_attrs`, `resolve_block`. | `shared`, `load`, `index`, `filter_readiness`, `refresh_document`, `write_block`, `marker_attrs`, `resolve_block` |
| `tasks_nvim.plan_view` | A plan as Markdown (ready now, decisions by leverage, stages, critical path, warnings, the estimate line), `tsv` or `ids`; the `next` lines and the dialog text; the marker blocks of a document (`parse_blocks`, `replace_blocks`: fence-aware, per-line endings kept, the start marker carries attributes; `start_line`, `parse_start`). | `markdown`, `tsv`, `ids`, `next_lines`, `next_message`, `empty_text`, `parse_blocks`, `replace_blocks`, `replace_block`, `start_line`, `parse_start` |
| `tasks_nvim.estimate` | Sums over tasks: effort days with how many tasks they are made of, a range (every size at its low and its high end), value, roi over the tasks with both numbers, quick wins, the split by actor, progress from finished tasks. A task without an estimate is missing, never 0. | `rollup`, `describe`, `fmt_days` |
| `tasks_nvim.lists` | Named lists: `normalize(name, def)` checks a definition with `filter_opts.parse` / `model.parse_sort` and names the list in every complaint; `resolve` gives the `Tasks.Filter`, the sort order and the area; `all` / `get` merge the sources (built in, saved, `setup({ lists })`, the later one wins by name, shadowing and rejected lists come back as notes); `save` / `delete` / `rename` change only the saved file (`stdpath("state")/tasks/lists.json`, atomic, never written over an unreadable or corrupt file); `from_filter` turns the dashboard's live filter into a definition (the quick-win bounds become `quick_win = true`); `words` prints a list as option words. | `normalize`, `resolve`, `all`, `get`, `save`, `delete`, `rename`, `from_filter`, `words`, `path` |
| `tasks_nvim.quick_wins` | The quick-win report, pure: `build` groups the quick wins (best roi first), the small tasks without a value and the valuable tasks without an effort; `tsv`, `ids` and `markdown` (every cell through `fsio.md_cell`, an optional file column, `by_actor`) render it; `write` is the only function that touches the disk (a file this command did not generate is never replaced). The rule itself is `estimate.is_quick_win`. | `build`, `tsv`, `ids`, `markdown`, `write` |
| `tasks_nvim.next_pick` | What to start next, pure: candidates are what `plan` calls ready; freed by the finished task, then area, then vault; status, effective prio, roi, effort, id. Tasks written `cdx` are listed apart unless that queue is asked for. An empty answer says which kind (`all_done` only when nothing is open at all, `nothing_startable` with counts, `only_cdx`). | `pick`, `pick_from_vault` |
| `tasks_nvim.machine_rights` | The user's file about their machines (`load`, `validate`, `find`) and whether a task suits one: `forbids` (its rights), `misfit` (size, model); the reasons in `REASONS`. See [The next tasks for a machine](#next-machine). |
| `tasks_nvim.next_list` | The list of next tasks to send to a machine without the vault, with nothing private in it: `private_text` (does a text name a private area or a machine), `lines`. |
| `tasks_nvim.done_flow` | The one entry for finishing a task: `run(id, opts)` calls `mutate.done` and returns `{ done, steps_ticked, freed, plans_closed, docs_refreshed, notes, next }`. The `:Tasks done` command, the dashboard (through `batch.done_many`) and the CLI call only this. `preview(id, opts)` is the same finish worked out and not written (`mutate.done_preview`: target path, README row, the steps it would tick, the plan it would close, the tasks it would free), with the `etag` of the file it read and a `confirm` token for that version (`mutate.confirm_token` / `confirm_etag`: `done-`, 16 hex digits of the etag, six digits binding the id; stateless, a host adds its own authorisation). `run` takes `if_match`: a task file that is not that version is a `conflict` and nothing moves. The chain names the tasks it freed and picks the next task (`next_pick`); plan steps, plan files and generated blocks land behind the same seam. A failure after the finish never undoes it and goes to `notes`; an already finished task runs no chain; `batch.done_many` picks once for a whole stack and checks each plan once (`close_plans`). `marker_docs` is the list of documents a finish refreshes (config plus `$TASKS_MARKER_DOCS`). | `run`, `preview`, `close_plans`, `marker_docs`, `refresh_marker_docs` |
| `tasks_nvim.batch` | `set_many` applies steps `{ id, patch, expect = { key, value } }` (a step whose task changed since it was read is refused) and `done_many` finishes several tasks; both write each area index once. `plan_cycle` plans advancing `status` / `prio` of a selection (each task from its own value; the steps carry `expect`), `model.cycle_status` / `cycle_prio` are the cycles: the dashboard only presses the keys. `reorder(id, { after, before, group, if_match }, opts)` moves a task inside its group (same stage, same `status|effective prio`, `plan.group_key`): it gets an `order` between its neighbours', tasks without an `order` are numbered only where the spot needs it (those before it), two values closer than `MIN_ORDER_GAP` renumber the numbered tasks 1, 2, 3, ...; a neighbour of another group, a group the caller did not see or neighbours that are no longer adjacent is a `conflict`, a move that would write more than `MAX_REORDER_WRITES` files is refused, every write is a `set` with `expect` on `order` (not all-or-nothing: what was written stays and the answer says how far it got), the answer carries the `inverse` that puts it back in its place and `restore` (a `set` of `order` for every file written) that gives every file its old value back. `plan_reorder` is the pure placement. | `set_many`, `done_many`, `plan_cycle`, `reorder`, `plan_reorder` |
| `tasks_nvim.scan` | `lib.nvim.fs.collect_recursive` (or the TTL cache `scan_cached` with `ttl_seconds`) over `ROADMAP/tasks/` and `Backlog/`. A folder task's `<slug>/<slug>.md` is a task (`task.folder`), the other files in its folder are assets and ignored; any other nested file is returned, flagged. Backlog files count as tasks only with frontmatter and a `status`. A folder whose real path is outside the vault (a `ROADMAP` or `tasks` that is a link or a junction) is not read and is reported as a walk error (`vault.leaves`). Every function settles the bare `[[slug]]` wikilinks of what it returns (`wikilinks.resolve`; `opts.link_resolver` shares one index over several calls, `all` and `check` do). | `area`, `all`, `backlog`, `find`, `find_done`, `backlog_slugs` |
| `tasks_nvim.history` | The series of the overview figures (see [The series of the figures](#the-series-of-the-figures-_telemetryhistory)): `figures` counts a view by area (open, by status, by readiness, with effort and value, their sums), `record` writes the rows of today for the areas that changed (`changes` decides, `write_rows` replaces a row of the same day and area and keeps every other line), `read` returns one row per day and area (the later `at` wins) and names the lines it skipped, `levels` sums the last row of every area per day of a window. `parse_row` is the one judge of a line. | `figures`, `record`, `read`, `levels`, `changes`, `write_rows`, `parse_row`, `exists` |
| `tasks_nvim.history_backfill` | Fills the series for past days from the repository of the vault: `days` lists the days of `HEAD` that have a commit with their last commit, `run` lays the tree of each day without a row into a temporary folder (own index file, the repository untouched), counts it and writes rows marked `src: git`. Needs git; the web variant never calls it. | `days`, `run` |
| `tasks_nvim.index` | `render` is pure and deterministic: the same tasks give the same bytes, whatever order they are found in. `write_area` writes only when the content differs (a CRLF checkout counts as equal and keeps its line endings), removes the file when no task is open, and with `check = true` only reports `stale` (`missing` / `outdated` / `orphan`). `render_global` returns the all-areas overview as text; nothing writes `ALL/TASKS.md` (decision E2: it is never committed). | `render`, `write_area`, `write_all`, `render_global` |
| `tasks_nvim.mutate` | `new` creates the file with `O_CREAT\|O_EXCL` (a taken slug gets `-2`, `-3`, ...; a slug used in `Backlog/` or as a folder counts as taken; `folder = true` makes a folder task). `set` validates the patch, changes only the named keys through `lib.nvim.markdown.frontmatter` and bumps `updated` only when something changed. `blocked_by`, `after` and `plan` take ids and wikilinks (resolved to ids, a bare slug against the vault); they are written through `wikilinks.forms`: what the file holds keeps its form, a typed wikilink stays as typed, a new id follows `links` (`opts.links`, `setup`, `$TASKS_LINKS`). `new` writes `after` and `plan` the same way. `done` is rule R6 (below). `folderize` and `attach` turn a task into a folder task and copy assets into it. All regenerate the area index. | `template`, `new`, `set`, `done`, `folderize`, `attach`, `slugify`, `readme_add_row`, `SETTABLE` |
| `tasks_nvim.form` | The form behind `task new` without arguments, with no UI: `template` builds the Markdown text (`Area:` / `Title:` / `Summary:` / `Tags:` / `Refs:` lines, the free-text sections Kontext / Akzeptanz / Notizen and one `- [ ]` / `- [x]` bullet list per choice field, the value sets read from `tasks.model`), `parse` reads what the user left in it, `validate` checks it (area known, title present, one tick on a single-choice list) and returns `tasks.mutate.new` options, `toggle` flips one bullet and keeps a single-choice list at one tick (`category` takes several). It creates nothing: the editor layer passes the values to `mutate.new`, the same write path as the CLI. | `fields`, `template`, `parse`, `validate`, `toggle`, `normalize`, `error_lines`, `strip_errors` |
| `tasks_nvim.check` | Collects findings over one area or the vault (table below). | `run`, `format` |
| `tasks_nvim.code_places` | The `code:` field: what a place is (`[<repo>:]<path>[#<name>]`, docmap notation), the list `set` and `new` take, which places a docmap map does not know (`code-place-stale`) and which place covers which (`find` by place). | `parse`, `problem`, `list`, `covers`, `stale`, `stale_message` |
| `tasks_nvim.staleness` | `--stale=refs`: which open tasks carry a `refs:` path that changed after their `updated` (below). `compute(tasks, opts)` returns the report, `model.filter` calls it for `Tasks.Filter.stale_refs`, `classify` reads one ref; `compute_async(tasks, opts, cb)` is the same check without blocking (the editor's path). | `compute`, `compute_async`, `classify`, `describe`, `git_dates`, `git_dates_async` |
| `tasks_nvim.frecency` | The score behind `--sort=frecency` (below): `bump` / `decayed` / `scores` / `prune` are pure and take the time as an argument; `load` / `save` / `record` / `load_scores` touch `stdpath("state")/tasks/frecency.json` (or `$TASKS_FRECENCY_FILE`, `set_path`). Half-life 14 days, at most 500 entries, a corrupt file starts empty. | `record`, `load_scores`, `bump`, `scores` |
| `tasks_nvim.ci` | The vault gate for pipelines: `check` (errors fail; `strict` fails on warnings too; hints are printed as `info` lines and never fail), `index --check`, and the vault's `md_lint.lua` over every generated `ROADMAP/TASKS.md`. Returns exit code, step names and printed lines. | `run` |
| `tasks_nvim.cli` | Parses a command line, calls the engine, prints tab-separated lines, returns an exit code, never raises. | `run` |
| `tasks_nvim.contract` | The read side of the machine contract `tasks-export/1` ([CONTRACT.md](CONTRACT.md)): one Lua table per document (`hello`, `snapshot`, `list`, `task`, `next`, `areas`, `error_doc`) built from one scan and one plan (`view`), no path of this machine in it, a task without an estimate has no number. `seal` adds `rev` and `digest`; `encode` writes the canonical bytes and turns a document over 8 MiB into `payload_too_large`. Only reads. | `view`, `hello`, `snapshot`, `list`, `task`, `next`, `areas`, `error_doc`, `encode`, `seal` |
| `tasks_nvim.api` | The one door for everything outside the engine: `call(method, request, opts)` answers with the text of one document (or a `tasks.error`) and **never throws**. Checks the request strictly (an unknown field or parameter is `invalid_argument`, a higher `schema` is `unsupported_schema`, at most 256 KiB) and maps the engine's error strings to the stable codes. | `call`, `methods`, `METHODS` |
| `tasks_nvim.ops` | The write door of the machine contract, `tasks-ops/1` ([CONTRACT.md](CONTRACT.md#writing-tasks-ops1)): `run(params, opts)` answers a request `{ client_op_id?, dry_run?, ops }` with one `tasks.result`. The shape of the whole request is checked first (an unknown operation or field, a wrong type, more than 100 operations: nothing runs); then each operation runs on its own (`set`, `new`, `reorder`, `done`, `move_area`) and a failure does not stop the next. `set` is a compare-and-set (`if_match`, `expect`, under the lock), relations are judged by `edges` first, limits and a strict `refs` check for new entries are kept on writing, errors carry ids and never a path, the index of an area is written once at the end, every change brings its `inverse`. `done` needs the `confirm` token of `done_preview`. | `run`, `OPS` |
| `lib.nvim.contract.*`, `lib.nvim.json.canonical` | The mechanics the contracts of tasks.nvim and rules.nvim share, moved to lib.nvim (tasks.nvim@6bc8d99) and used from there: `contract.doc` (head, seal, canonical bytes, 8 MiB limit, no path of this machine; `tasks_nvim.contract.doc` is the instance), `contract.api` (the dispatcher behind `tasks_nvim.api`), `contract.ops` (shape check, loop and `tasks.result` behind `tasks_nvim.ops`), `contract.host` (the line protocol behind `tasks_nvim.host`), `contract.errors` (`classify`, `fail`, `scrub`; the engine's own message patterns are `contract.ERROR_PATTERNS`), `json.canonical` (`encode`, `object`, `array`, `memo`), and `fs.etag`, `fs.with_lock`, `fs.create_exclusive` behind `tasks_nvim.fsio`. | |
| `tasks_nvim.cli_contract` | The command-line side of the contract: `call`, `show`, `plans`, `areas`, the JSON forms of `list` and `next`, `list --done`, `--capabilities`. Maps words to a request and the answer to an exit code. | `register`, `areas`, `list_json`, `next_json`, `list_done`, `capabilities` |

## Front ends

- **Editor:** at the moment the editor commands (`tasks`, `task`, `open`, the dashboard, the form, the
  browser preview through the soft dependency mdview.nvim) still live in the author's Neovim config; they move
  into this plugin as `:Tasks <verb>` in the next stage. They add only what an editor needs on top of the
  engine: composer routes and completion, the `--to=` delivery, a form for a missing title, a confirmation
  before `done`, opening files and re-pointing buffers, a picker over one area folder. The filter words
  (`--status=`, `--prio=<=2`, ...) are parsed by `filter_opts.parse`, shared with the CLI, and
  the keys `task set` accepts are `mutate.SETTABLE`.
- **Headless:** `scripts/tasks.lua` (below).

### Categories

`category: [security, docs]` (optional, flat list) names the concern a task serves:
`bug`, `security`, `performance`, `docs`, `ruleset`, `ux`, `bindings`, `refactor`, `tests`, `ci`, `learning`
(`model.CATEGORIES`, the one list the `:Tasks new` form, `new --category`, `set category=`,
`check`, `--help` and the `hello` enums read; `ruleset` = the task
brings code in line with a rule set (for example the ones `rules.nvim` loads), optional free
field `rules: [LLS-45]` names the rule ids; `ux` = something the user sees or does, such as a
new user-facing feature; `bindings` = keymaps, commands, shortcuts; `refactor`, `tests`, `ci` =
internal work on the code, the test suite, the build pipeline; `learning` = work done to learn and get better,
not out of need, such as a protocol or a terminal, and the learning in learning paths; its scaffold lines: sources
worked through, result written and linked, self-check answered without notes, open questions noted). An unknown value is `unknown-category`. The
*effective* categories (`model.categories`, what `--category=` filters on) are the written
list, plus `bug` for every `kind: bug`, plus every tag spelled like a category -- so tasks
written before the field existed are filterable without touching them. Categories narrow a
list, they do not reorder it (the sort stays status, prio, area, slug).

### Effort filter and sort orders

`effort` is `XS S M L XL` or days (`0.5d`, `3d`). `--effort=S,M` keeps the tasks whose written
effort is one of the words (size words are case-insensitive on the command line);
`--effort=<=M` keeps "this or smaller": sizes and days sit on one scale (`XS` 0.25d, `S` 0.5d,
`M` 1d, `L` 3d, `XL` 5d -- only used for ordering and `<=`, not a promise), and a task
without effort never matches. `list --sort=<order>` (`model.parse_sort`, `model.sort(tasks,
order)`) picks the order:

| `--sort=` | Order |
|---|---|
| `default` (no flag) | status rank, prio, area, slug -- what the index uses; unchanged |
| `prio-effort` | status rank, prio, **effort ascending**, area, slug: important and small first; a task without (valid) effort comes last of its prio |
| `severity` | **severity** (`critical`, `high`, `medium`, `low`, none last), then the default order |
| `roi` | **value per effort**, highest first (`model.roi`); tasks without a figure after the ones with one, then the default order |
| `created-desc`, `created-asc`, `updated-desc`, `updated-asc` | that date, either way; a task without a valid one comes last in **both** directions, a tie is the default order |
| `remind` | the next reminder first, a task without one last, a tie is the default order |
| `title` | alphabetical regardless of case, a tie is the default order |
| `frecency` | tasks the dashboard opened or changed, **highest score first** (see below), then the default order; ignores the status rank on purpose |

`prio-effort` and `severity` keep the status rank in front on purpose, so `doing` / `decision`
tasks do not sink below parked ones. The index (`ROADMAP/TASKS.md`) always uses the default order.

#### Frecency (`frecency.lua`)

`model.sort(tasks, "frecency", { scores = <id -> number> })` ranks by a score; without `scores`
it reads the frecency file, so `list --sort=frecency` and the dashboard's `--sort=frecency`
need no wiring (a missing or corrupt file means the default order). The dashboard records a
visit when a task is opened (`<CR>`) or changed (`s` / `p`). The scoring is pure and takes the
clock as an argument (`bump`, `decayed`, `scores`, `prune`; `opts.now` in the file functions):
an entry is `{ score, last }`, a visit adds 1 after the old score decayed to now, and the
score halves every 14 days (`HALF_LIFE_DAYS`). Entries below `MIN_SCORE` (0.05, about two
months of silence after one visit) are dropped and at most `MAX_ENTRIES` (500) are kept.
The file is `stdpath("state")/tasks/frecency.json` (`$TASKS_FRECENCY_FILE` or
`frecency.set_path` override it; the specs use a temp file), written atomically, keyed by
task id. A corrupt file (also one over `MAX_FILE_BYTES`, 1 MiB; a real one is ~120 KiB at most) starts empty (the old bytes stay as `frecency.json.corrupt`, `.corrupt.2`, ...; no copy, no overwrite); a file
that cannot be read is never overwritten. Why not `lib.nvim.frecency`: its fixed recency
buckets use `os.time()` directly (nothing to inject), and it has neither a half-life nor
an entry cap.

### Soft edges, order, plans and the `## Plan` section

`after: [id]` ("should come after X") is a soft edge: it never blocks, never counts as leverage or critical path, never
is an error; a soft edge that would close a cycle is dropped with a warning. `order: 2.5` is a tie-breaker inside a
stage (behind status and effective prio). `plan: <area>/<slug>` and `phase: <word>` attach a task to a plan file (above,
`tasks_nvim.plans`); a plan with a `phase_order` puts its tasks in stages -- soft by default, real blockers with
`gate: hard` (then `ready`, `next`, `list --ready` and the plan all see them: one definition). None of these fields
appears in the generated index. `check`: `bad-after`, `bad-order`, `bad-plan`, `bad-phase` (errors), `after-self`,
`after-dangling` (errors), `plan-unknown` (error), `plan-area`, `plan-phase`, `plan-target-unknown`, `plan-no-open-task` (a plan
in `doing` with no open task left: `plan-close` it, or give it tasks), `project-no-open-work` (the same for a project) (warnings),
`project-bad-kind` (error: `project_kind` of a project file is not `learning`), `project-kind-missing` (info: learning paths
name a project that has no plan and does not say `project_kind: learning`), `project-includes-unknown` and
`project-includes-cycle` (errors: `includes` of an overview project, `tasks_nvim.includes`), `plan-includes` / `path-includes`
(error: only a project includes others), `project-bad-includes` (error: an entry is no id, or named twice),
`plan-acceptance-uncovered` (a hint for a task with steps), and a broken plan file reports its own codes.
`touches: [<plan ids>]` on a task or a plan file names the other plans it plays into (`tasks_nvim.touches`): never a
membership, never a blocker, never counted (`closes_plan`, `plans.members`, the stages and the critical path do not read
it); `check`: `touches-unknown`, `bad-touches` (errors), `touches-own-plan` (warning).
`release: [<repo>@<target>]` on a plan or project file (`tasks_nvim.release`) names the release due once it is finished
(`major`, `minor`, `patch` or a tag `vX.Y.Z`, a repository once); it only links, never changes when the file is done, and no
tag is looked up there. `check`: `release-bad` (error), `release-unknown-repo` (warning: not in `commit-links.json`).
Where it stands (`release.sources`, `release.states`, `tasks.release_state`, `tasks releases`): the tags of the local checkout
`$REPOS_DIR/<repo>` (`git for-each-ref refs/tags`, once per repository per run via `release.tag_reader`, never for a vault
without a `release:`) give each target of a plan or project, open or finished (a finished file keeps its field), a state:
`open`, `tagged`, `due` (finished, tag missing; `suggest` is the stage applied to the newest release tag, or the exact
tag) or `unchecked` (no checkout: never a finding). `check`: `release-due` (hint), `release-missing` (warning: an exact
tag missing 7 days after the finish day).

`blocked_by`, `after` and `plan` may hold Obsidian wikilinks instead of ids (`"[[<slug>]]"`, `"[[<area>/<slug>|Alias]]"`,
the vault path of the file; `tasks_nvim.wikilinks`). Everything behind the scan sees the id: `plan`, `next`, `estimate`,
the index and the contract are the same as with plain ids. A bare slug that names no single id stays as written
in `blocked_by` / `after` (`wikilink-dangling` / `wikilink-ambiguous`) and holds the task like an unknown blocker;
such a `plan` leaves the task without a plan (like the `target` of a plan file), only `check` names it. `set` writes
an unresolved link the file already holds back as it is (a `move` rewriting another id of the list), a new one is
refused.

The chain of `done` (`done_flow`): own steps ticked with the finish, the plan closed with its last member, generated
blocks refreshed (`chain.marker_docs`), freed tasks, next task. See COMMANDS.md.

### Value, return on effort and actor

`value: 4` (optional, 1-5, `model.VALUES`) is the **expected benefit**, 5 the most. It is not `prio`: `prio` is the
order decision a human makes (urgency), `value` does not depend on time, so a task may have a high value and a low
prio for now. `roi = value / max(effort_days, 0.25)` (`model.roi`) is derived and never stored; a task without a
value or without a valid effort has **no** figure (not 0), stays visible in every view and sorts after the ones with
one. `--value=4,5` / `--value=>=4` filter, `--sort=roi` orders, the dashboard shows `v4`, the CSV gets the columns
`Value` and `ROI`. A value outside 1-5 is the error `bad-value`.

**Quick win** (`estimate.thresholds()`: the `quick_wins` config section, built-in `QUICK_WIN_VALUE` = 4 and
`QUICK_WIN_DAYS` = 0.5): `value >= min_value` and `effort <= max_effort`, both written. A task missing either number is unestimated and never counts (`estimate.rollup` lists them in `unestimated`).
`rollup().quick_wins` is the single source; front ends must not re-derive the rule.

`actor: cdx | me | pair` (optional) says who can do the task: `cdx` an AI session alone, `me` only the human
(decisions, live tests, accounts, publishing), `pair` the AI drafts and the human decides the rest. A task without
the field is "unclear", not wrong. `model.actor(task)` is the written value, else `me` for `status: decision` or the
tag `needs-user`, else `nil` (the tag `agent` is **not** read as `cdx`: it sometimes only means an agent hint). So
`--actor=me` works on an unmigrated vault; `--actor=none` lists what nobody classified. `check` warns
`actor-cdx-waits-on-me` when a task written `cdx` waits on an open task that only you can do, and `bad-actor` is the
error for an unknown word. The CLI `set <id> status=doing` on a task that is for you prints a warning (a guard rail,
never a refusal). `migrate-actor [area] [--write]` proposes `me` for the derivable tasks and leaves every other task
empty on purpose (the share of empty ones is the meaningful number); it is a dry run unless `--write`, and writes through
`set` (so `updated` and the index follow). Neither field appears in the generated index (the same reason as for
severity: an extra column would make every index stale); the list TSV is unchanged, the CSV export appends columns.

### Severity

`severity: high` (optional) rates a **bug or security** task: `low`, `medium`, `high`,
`critical` (`model.SEVERITIES`). "Bug or security" means `kind: bug` or the effective category
`bug` / `security` (see Categories). An unknown word is the error `unknown-severity`; a
severity on any other task is the warning `severity-without-bug-or-security`. `--severity=`
filters (a task without one never matches), `new --severity=` / `set severity=` write it, `set
severity=` removes it. The generated index (`ROADMAP/TASKS.md`) does **not** show it: its
format stays as it is (an extra column would make every index stale at once, and `check`
reports that as an error); the dashboard, the CSV export and `--sort=severity` use it. The
`list` TSV columns are unchanged as well.

### Parked with a reason (`waits_for`)

`waits_for: mac` (optional) says what a **parked** task waits for from outside: a machine, a licence, a decision of
somebody else. Exactly one key, a word of the vault's own -- lower-case letters, digits and `-`, at most 40 characters
(`model.is_waits_for`; `none` is reserved, it is what the filter calls a parked task without a reason). `parked` without
the key stays valid: set aside by choice.

| | |
|---|---|
| a value that is no key | the error `invalid-waits-for` |
| the key on a task that is not `parked` (written by hand) | the warning `waits-for-without-parked` |
| `set waits_for=<key>` on a task that is not parked | the task is parked in the same write (`new --waits-for=<key>` creates it parked) |
| the status leaves `parked` (`set`, the dashboard's cycle, `batch.set_many`, the `set` of `tasks-ops/1`, `done`, `reopen`) | the key is removed in the same write; the `inverse` of the operation names both keys, so an undo brings the reason back |
| `status=<not parked>` and `waits_for=<key>` in one patch | refused: it contradicts itself |

`--waits-for=a,b` filters (`model.filter`: only parked tasks match, `none` = parked without the key); `tasks_nvim.waits`
counts (`summary`: per key the tasks and their areas, the parked ones without a reason, those with an invalid key) and
words the numbers (`parked_text`: "30 parked (25 waiting for mac)", used by `next` and the plan header);
`batch.release(key)` sets every parked task of a key to `open` through `set_many`, each step guarded by the key it was
planned from.

Where it shows: `[waits: mac]` in a dashboard line, a trailing cell `waits: mac` in the `list` TSV (a line of a task
without a reason is unchanged), the column `Waits for` appended to the CSV, `waits: mac` in the note column of the plan
and "N parked (...)" in its header -- both only when a parked task names a reason, so a generated plan block without one
does not change -- and ``(wartet auf `mac`)`` in the summary cell of `ROADMAP/TASKS.md`. **The index of a task without
`waits_for` is byte for byte what it was** (no new column, nothing reordered): introducing the field makes no index
stale. The template (`tasks template`) and the `:Tasks new` form do not carry the key.

### Taking an intent (`wkd-intent/1`)

An intent is what another app (testing.nvim, the hub) hands to tasks: "make a task of this finding", "show this task"
(`appkit/schemas/wkd-intent/1`: document, schema, one golden per action; `TESTS/intent/` holds copies). tasks takes two
actions, `tasks.new` and `tasks.show`, in mode `form`, and says so in the handshake (`hello.intents`); a sender offers only
that. The engine never writes by itself: the headless answer is what it WOULD do, `--yes` does it. The editor takes the
modes `ai-draft` and `agent` too (below).

`tasks intent <file|-> [--yes] [--lang=de|en]` (and the API method `intent` with `{ intent, yes? }`):

- the intent is **untrusted input**, checked on tasks' side whatever way it came (`tasks_nvim.intent.check`, a port of
  `tools/check-wkd-intent.py`): at most 64 KiB measured before parsing, one JSON object of the schema, an offered action and
  mode, `class` `public` or `internal`, no absolute path or way out of the repository in `where.file`, `repro` and `target.id`
  (also not behind a quote or `=`), the lengths (title 120, excerpt 4096, repro 1000, file and id 300, in characters), no control,
  zero-width or bidirectional character (U+200D, the joiner inside emoji, passes), a run url on `https://github.com/`. Every problem is named (`intent refused: a; b`), nothing is written.
- `tasks.new`: the finding's `area` has to be an area of the vault. The key is the ref `testing-finding:<fp>`: a task (open or
  finished) that holds it makes the answer `exists` (with `matches`), never a second task. Else `would_create`, or with `yes`
  `created`: a `bug` task tagged `testing`, refs `testing-finding:<fp>`, `<file>:<line>` and `<repo>@<sha>`, the excerpt, the
  repro command and the run url in the body, the acceptance "the finding is gone". A finding of the kind `usage` (a function
  that is used often and that no spec names) is no bug: a `task` whose text also has the title and the place, with the
  acceptance "a spec checks the function, or the notes say why none is needed".
- `tasks.show`: `shown` (id, area, status, `open` or `done`) or `not_found`; the engine has no form to open, the editor
  does that from the answer.
- the CLI prints `would_create<TAB>area<TAB>title`, `created<TAB>id`, `exists|shown<TAB>id<TAB>status<TAB>location`.

**Refs of registered namespaces** (`rules-target:<folder>`, `testing-finding:<fp>`) may be written through the `ops` door
(`ops.REF_NAMESPACES`); any other `<ns>:` stays refused as a colon that is no line suffix. `find { refs }` (document
`tasks.find`) asks the other way: which tasks, open and finished, name these refs (id, area, status, location, never a path;
at most 50 refs).

In the editor `:Tasks intent [file]` (without a file: the clipboard) opens the form of `:Tasks new` filled from a
`tasks.new`, and the task itself for `tasks.show` or a finding that has one; the command writes nothing by itself.

The mode of a `tasks.new` says what comes with that form. The modes need a person in front of them, so only the editor
takes all three (`intent.run` with `modes = intent.MODES`); the command line, the API and the handshake stay at `form`.

| Mode | What the editor does |
|---|---|
| `form` | opens the form filled from the finding |
| `ai-draft` | asks whether a model may read title, excerpt, place and repro command (the way of `:Tasks new --draft`). Title, summary, acceptance, `effort` and `value` of the form come from the draft; area, kind, tags, refs and context stay the finding's, and a proposed priority, category or plan is not taken. Without a draft (AI off, no model there, a no, an error) the form opens as in mode `form`. |
| `agent` | opens the form as in mode `form`; once the person created the task it goes to `:Tasks agent <id> mode=prefill`: prepared in ai-desktop (or as a prompt buffer for ai.nvim), nothing runs. Cancelled, or with the AI functions off, no agent gets anything. |

A finding that has a task opens that task in every mode, before any model is asked.

Not built: the other actions (rules, ai), `rules_import.existing` through `find` (it matches rule ids, not refs).

### Claims

A claim reserves an open task for the time somebody works on it, so two agents (two Claude chats, an agent and the editor)
do not take the same task. `claim <id> --by=<name> [--for=4h]` writes who, since when and until when (and where,
on which machine and from which chat, see below) into
`.claims/<area>/<slug>.json` in the git folder every worktree of the clone shares (`git rev-parse --git-common-dir`,
usually `<vault>/.git/.claims/`), so a claim made in one checkout holds in every worktree of the same clone; a vault
without git (or one below the top of its repository) keeps them in `<vault>/.claims/` (UTC, seconds; a `.gitignore` of
`*` is made beside it). Either way a claim makes no commit noise and is no data of the vault; it lives on this
machine, unless the vault shares its claims (below)
(decision D1 of 2026-12-07: before, each checkout had its own `.claims/`, and `next`, `list` and `busy` of another
worktree did not see a claim). Claims an older tasks.nvim left in `<checkout>/.claims/` are still read and move into the
shared folder on the next claim; a claim in the shared folder wins over one left in a checkout. The claim is the visible sign: `claim` writes no task file and no
`ROADMAP/TASKS.md`, so a shared checkout of the vault stays clean (decision of 2026-11-29, option 1 of
`tasks.nvim/claim-schreibt-status-doing-in-den-geteilten-vault-nur`). `list` shows a claimed task as `doing` with a last
cell `claim: <by> until <end>` and `--status=doing` finds it, `next` ranks the caller's claimed task like `doing` and names
the claim, `show` prints `claim:`, `check` reports a claimed task with an open blocker (`doing-while-blocked`); a
`decision` stays one. A `status: doing` written by an earlier claim or by hand is read as before. The documents of
`tasks-export/1` keep the file's `status`; their task entries carry `claim`. The default is 4 hours, the
longest 24; `--for=90m|2h|1d`. `unclaim <id>` gives it back (a `doing` task from an earlier claim goes to `open`,
`--status=parked|decision` writes that status; else the task file is not written; the CLI verb is `unclaim` because `release <key>` is the verb of the parked tasks, the ops door calls it
`release`); `done` releases by itself and a task in `Backlog/` has no claim.

**The day a task was begun (`started`).** The first change of a task to `doing` (`set status=doing`) writes
`started: <today>` into its frontmatter, and nothing writes it again: a release, a later `doing`, `done` and `reopen`
leave it; a task made as `doing` is begun the day it is made. A claim writes no task file, so `done` writes the day the
claim began (its `since`, as a day of this machine) when the task names no `started` yet; a claim given back without a
finish leaves no day. Decided on 2026-12-05 (option
A of `tasks.nvim/vertrag-tag-begonnen-je-task-erster-wechsel-auf-doing-bzw`): one field in the file, cheap, readable in
the web variant (files only) and correctable by hand (`set <id> started=YYYY-MM-DD`; a day given with the change wins).
It is not written back for old tasks: a task that was `doing` before the engine knew the field gets no made-up day, a
reader falls back to `created`. Not the git history of the file (costly, not in a browser, wrong after a squash) and
not a series per task under `_Telemetry/` (a second truth beside the file). The open entry and the finished entry of
`tasks-export/1` carry it (capability `started`).

- **Names.** `--by` is free text (1 to 64 of letters, digits and `. _ : - @`). Without it the engine takes
  `cdx:<8 characters of $CLAUDE_CODE_SESSION_ID>` inside a Claude Code session, else `<user>@<host>`; an agent should name
  itself. The same name claiming again renews (the start stays); `--renew` insists on that and refuses a name that holds no
  claim.
  Two chats of one name on two machines are two holders: when a claim and the one who asks both say their machine and
  their chat, and both differ, the claim is somebody else's, and the refusal names its machine and its end. One of the
  two alone is no sign (a chat started again has a new session id, a chat that goes on elsewhere keeps its id), and where
  one is not known (an older claim, a person's) the name decides alone.
- **Where, on which machine, from which chat.** A claim made with the CLI also says, each only when there is a value
  (since 2026-12-15, `tasks.nvim/claim-nennt-maschine-rolle-arbeitsort-chat-und-ausfuehrende`): `host` (the name of
  this machine), `role` (`workstation`, or `private` when `$NVIM_MACHINE_ROLE` is empty or `default`; another value
  says nothing), `where` (the repository, the linked worktree and the branch of the working folder, read from `.git`:
  names, never a path; outside git the folder's name; `--where=<text>` says it by hand) and `session` (the Claude chat:
  `$CLAUDE_CODE_SESSION_ID`, with `--session-title=<text>` its title; none: a person). `--on=<host>` names the machine
  that runs the work when it is not this one (a pool machine); `--ip` adds the address of this machine (the tailnet's
  first, else another IPv4, else IPv6). The address is never written without `--ip`. A renewal keeps what it does not
  say again (a title, `on`, an `ip`); a claim taken over keeps nothing of the one before. `show` prints them in a line
  `claim_at:` (`STEVESPC (private) · tasks.nvim, worktree x, branch y · session 1a2b3c4d "Title" · on OHANA`), the
  `list` cell ends with `(STEVESPC, tasks.nvim)`, a refusal names them after the owner, and the entries of
  `tasks-export/1` carry them in `claim` (capability `claim_place`). A claim file of an older tasks.nvim (`by`, `since`,
  `until`, `note`) reads as before; a field that is not well formed is dropped, the claim stays. `:Tasks claim` and the
  `claim` of the ops door write `host`, `role`, `where` and `session` the same way (the editor's, the engine process's);
  never `ip`, and the door takes no `where` or `on` parameter yet.
- **On every machine (`claims.json`, `tasks_nvim.claim_refs`).** A vault with the file `claims.json` in its root,
  `{ "schema": 1, "share": "origin" }`, shares its claims through its remote `origin`, one git ref a claim:
  `refs/claims/<area>/<slug>` points at a commit with one file, `claim.json` (decision of 2026-12-20,
  `tasks.nvim/entscheidung-claims-ueber-rechner-hinweg-sichtbar-machen`, option 1). No branch moves, so no workflow
  runs. Commit the file once and every clone that has it takes part; without it (or with one that is not exactly this,
  which is named in a `note:`) nothing is fetched or pushed, so a vault that must not be pushed simply has none. The
  file is not a key of `tasks-vault.json`, as an older engine refuses a vault whose marker has a key it does not know.
  `claim`, `unclaim`, `done` and every other command that ends or moves a claim tell `origin` at once; `list`, `show`
  and `next` ask it when that was not done for a minute, `claim`, `unclaim` and `busy --fetch` always; an app asks with
  `claims_refresh` ([CONTRACT.md](CONTRACT.md)), at most once a minute for all processes of the clone. The answer is kept in
  `.claims/.origin/`, so reading a vault starts no git, and `set` or `done` go by what this machine last saw. A claim of
  another machine then counts like one of another worktree: it is shown, and it refuses a claim and a write. Of two
  machines that claim at once one is refused: a push names the commit it expects on `origin`. Passing a claim
  (`--force --note=`) replaces it there too, and the other machine drops its own when it next asks. A renewal is a commit
  on top of the one before, so no push is ever a forced one. Pushes run the repository's `pre-push` hooks. A claim that
  ran out counts for nobody at once and is taken off `origin` an hour later by whoever pushes a claim next. Without a
  network a claim holds on its machine, a `note:` says that the others do not see it, and the next command that writes a
  claim takes it along. Everything in the claim goes to `origin`: the names of machine, worktree, branch and chat, the
  note, and the address when `--ip` was given.
- **Expiry.** A claim whose `until` has passed counts as free: `claim` takes it over (and says whose it was), every write
  is allowed, `check` warns `claim-expired`. A chat that died blocks nothing for longer than its duration. Time is UTC
  and always passed in (`opts.now`), so the specs need no waiting.
- **The guard.** A valid claim of **another** name refuses `set`, the text edits (`tick_step`, `add_steps`, `answer`,
  `append_note`, `set_body`), `done` and its preview, `attach`, `folderize`, `reorder` and `move_area` (the reference
  rewrites of a move do not ask). The answer is `conflict` and the message names the owner and the time
  (`... is claimed by chat-1 since ... until ...`). `--force --note=<why>` passes it (without a note it is refused) and, on `set`,
  `attach`, `folderize` and `done`, writes `claim of X overridden by Y: <why>` into the notes (also of a finished task). Reading (`show`, `list`, the documents) is free.
  The guard runs under the task file's lock, the one `set` and `done` hold, so reserving and changing never interleave;
  two processes that claim at once have exactly one winner.
- **`next`** and **`list --ready`** (also the ready filter of the dashboard and the contract) leave out the ready tasks of other names and says how many (`claimed: 2 task(s) left out ...`); the owner
  sees his own (`--by`), and `doing` of an unclaimed task ranks as before.
- **`check`**: `claim-expired`, `claim-orphan` (a claim file of a task that is not open: `unclaim <id>` removes it; the claim of a finished task with no open file left anybody may clear, one of a task this checkout does not know keeps its guard) and `doing-unclaimed`
  (`doing` for seven days or more since `updated`, nobody claimed it), all warnings.
- **Orphans.** `move_area` carries the claim to the new id (same holder, `since` and `until`; `claims.rename`), so a moved
  task stays guarded and leaves no `claim-orphan`. A task finished in another clone and pulled in leaves its claim in this
  clone's git folder: `tasks check` and `tasks index` clear it (`claims.sweep_orphans`, line `released orphaned claim: <id>`)
  when the task has no open file here, its Backlog file exists and the claim was taken on or before the finishing day;
  a claim of an unknown task (open in another worktree) or one taken later stays.
- **Not built / limits.** The store is a file per claim on one machine: a vault synced by something that is no git
  (OneDrive, Obsidian Sync) does not carry `.claims/` between machines on purpose, and two clones of the vault on one
  machine are two stores (only the worktrees of one clone share theirs), unless the vault shares its claims through
  `origin`. The hub of tasks-desktop asks `origin` only while a page is open (`claims_refresh`); otherwise it shows
  what a command of this machine last fetched. Not claimed: plans, areas. The module is `tasks_nvim.claims`; its store
  functions (`read`, `list`, `write`, `remove`) are the one place to replace for another backend (a frontmatter field).

### Routines (`repeat`)

`repeat: 8w` on a task makes it a routine: a whole number of 1 to 999 and `d` (days), `w` (weeks), `m` (months) or `y`
(years). `repeat_from: done|due` says where the next round counts from (`done`, the default: the day the round was
finished, so a late round does not pile up; `due`: the due date of the finished round, a fixed rhythm that skips rounds
that were missed). `new --repeat=8w [--repeat-from=due]`, `set <id> repeat=2w` (empty removes it and ends the routine).

`done` (the `done_flow`, so the editor, the dashboard's `D`, a batch and the CLI alike) writes the finished round to
`Backlog/` as always and then starts the next one:

- a new open task with the same title, fields and body; `status` is `open`, `created` and `updated` are today, `due`,
  `remind` and `start` are the next date (the reminder shows it on its day, and the round is **not ready before it**: `next`
  and `list --ready` leave a task out whose `start` day has not come, `next` says `later: N task(s) ...`), and `commits`,
  `done_in`, `waits_for` and `blocked_by` are gone (they belong to the finished round);
- every ticked box in the body (`- [x]`, also the steps of `## Plan`) is open again; the finished round keeps its ticks;
- the slug is `<base>-<due>` (`sweep` becomes `sweep-2027-01-05`, the round after it `sweep-2027-03-02`): an open task and
  a finished one may not share an id (`duplicate-id`), so every round has its own. Anything that names the routine by id
  (`blocked_by`, a typed id) names a finished round afterwards; `plan:` is carried over, so the plan stays open;
- `done_preview` names it (`next_round.due`), `done` reports it (`next_round`), the CLI prints `next-round`;
- `--last` (`done_flow` option `last`) ends a routine: no next round. A failure to write the next round never undoes the
  finish: a note says so (`the next round of ... was not started`), and the routine continues with `new`.

The next round of a folder task is a plain task file: its assets stay with the finished round.

**A ladder** (`repeat: 1w,4w,12w`, 2 to 12 intervals, comma separated without spaces) is a routine with an end: each
round takes the next interval, counted in `repeat_step` (the open round; absent: 1, written by `done` into the next
round). The first round is due when you say (`due`, or `repeat_after` below); finishing it starts the second round due
the finish plus the second interval, and so on. Finishing the last round ends the routine as `--last` does: no next
round, `done_preview` says `ends_routine`, the CLI prints `routine-ended`. Counted from `due` (`repeat_from: due`) a
ladder goes on by the next interval once, it skips no round. Learning paths repeat this way (`LP-14`: after one week,
one month, three months: `repeat: 1w,4w,12w`).

**A start after something** (`repeat_after: <area>/<slug>` for a task or a learning path, `<area>/<slug>#<key>` for a
point of a path) lets a routine wait without a due date: no `repeat-without-due` while it waits. When that is finished
(the task by `done`, a point by `paths.point` or the write door's `node_set`, or the task it was promoted to by `done`,
the path by `path_close`), the engine writes `due`, `start` and `remind` = that day plus the first interval
(`tasks_nvim.routine_after`; the finish reports it as `routines_started`, the CLI as `routine-started`). A point counts
as finished when it is closed and something of it was learned or seen (a stage: all its leaves); a point dropped in
full starts nothing. `repeat_after` stays in the first round and is not carried into the next. A routine with a `due`
is never touched again. `new --repeat=1w,4w,12w --repeat-after=<ref>`, `set <id> repeat_after=<ref>`.

`check`: `bad-repeat` (error, also a `repeat_from` that is neither word, a `repeat_step` past the ladder and a
`repeat_after` that is no reference), `repeat-without-due` (warning: the first round has no deadline; not while it waits
for `repeat_after`), `repeat-from-without-repeat`, `repeat-after-without-repeat`, `repeat-step-without-ladder`
(warnings), `repeat-after-unknown` (warning: `repeat_after` names nothing that exists, the routine never starts) and
`repeat-after-missed` (warning: what it waits for is finished, but it has no `due`, e.g. after a hand edit; the message
names the due date to set). Not built: deleting with a warning, a history of the rounds beyond
the Backlog files. `start` counts for every task, not only for rounds: a task whose earliest day to begin is ahead is not offered by `next`
and not listed by `list --ready` (a clock-dependent answer, `--today` fixes the day).

### The series of the figures (`_Telemetry/history`)

The engine knows the vault as it is now. How many tasks were ready three weeks ago cannot be worked out afterwards:
readiness hangs on the blockers of that day. So the figures of the overview are written down when they change
(`tasks_nvim.history`) and read back as a series (`tasks.history` of the contract, `tasks history` on the command line).

**Where, and why there** (decided 2026-11-18): in the vault, `<vault>/_Telemetry/history/YYYY-MM.jsonl`, one JSON
object per line. In the vault because every reader has it then: a second machine after `git pull`, and the web variant,
which runs the engine in the browser and has neither a hub nor git. A file beside the hub or per machine would give
every machine its own series with its own gaps; reading the history of the repository on demand needs git and minutes.
`_Telemetry` is no area (it has neither `ROADMAP` nor `Backlog`, and a name with a leading `_` never is one).

**A row** holds the figures of one area on one day, absolute, never a difference:

```json
{"area":"lib.nvim","at":"2026-11-18T10:35:25Z","day":"2026-11-18","days":12.5,"open":20,"state":{"ready":9,"waiting":7,"stuck":1,"decision":1,"parked":2},"status":{"open":12,"doing":2,"blocked":3,"decision":1,"parked":2},"v":1,"value":40,"with_effort":15,"with_value":14}
```

`status` counts by `status:`, `state` by readiness (the figures of the plan head), zero counts are left out; `days`
and `value` are the sums of the written efforts and values, `with_effort` and `with_value` how many tasks carry one.
A row also holds `by_kind`, `by_prio`, `by_actor`, `by_effort` (`XS`..`XL`, `days`), `by_value` and `by_severity`: the open
tasks counted by that field, `none` for a task without it, zero counts left out; a row has all six or none (a row of an
older engine has none, and the first record after the update writes a row with them for every area, as the figures
changed). A summed level has them only when every row it sums has them.
`at` is when the row was written (UTC), `src: "git"` marks a row filled in from the repository. No path of this
machine is in a row.

**When a row is written**: only for an area whose figures differ from its last row (an area that had figures and is
gone gets a row of zeros), and the writer keeps at most one row per day and area: a second run on the same day
replaces the row of that day. Nothing runs by itself; three things write:

| What | When |
|---|---|
| `tasks history record` | by hand or from a script; makes the folder on the first run |
| `tasks index` (no area, or `--all`) | it read every task anyway; only in a vault that keeps a series (the folder is there), `--no-history` leaves it out, and a failure is a warning, never the reason for the index to fail |
| the operation `history_record` of `tasks-ops/1` | what a hub sends (its engine is warm, so the count costs little) |

A full count reads the whole vault (seconds on a big one), which is why `new`, `set` and `done` do not write a row.

**Two machines**: both may write the same day before they see each other's commit. The vault's `.gitattributes`
merges the files by union (`_Telemetry/history/*.jsonl merge=union`): both lines stay, no conflict, and the reader
takes the row with the later `at` (the same second: the same line on every machine); a row written on its day always
wins over one filled in from the repository. The next row written for that
day leaves one line. Commit the files with the rest of the vault; a row that is committed late or never costs a step
in the curve and nothing else, because rows are absolute.

**Reading** (`history.read`) is the one place that judges a line: a line that is no row (not JSON, an unknown
version, a count below zero or beyond 1e9, an unknown status or state word, a day of another month than its file, a
line longer than 2048 bytes, the markers of a merge without union) is named as `<file>:<line>: <why>` and skipped,
at most 20 by name and the rest counted. The writer leaves such a line where it is: it may be a row of a newer engine.
A `_Telemetry`, a `history` or a month file that is a link is not read and not written.

**Levels** (`history.levels`): the level of a day is the sum over the areas of the last row each has up to that day.
A day before the first row has no level; a day without a row carries the level over and says so (`recorded: false`
in the document). What the files themselves say about a day (finished on it, created on it) needs no row and is
counted live for every day.

**The past** (`tasks history backfill`, `tasks_nvim.history_backfill`): for every day before today that has a commit
and no row, the tree of the last commit of that day is laid out in a temporary folder (through an index file of its
own: no worktree, no branch, the repository and its working tree stay untouched), counted with the engine of today
and written as rows with `src: "git"` and the commit time as `at`. A day that has a row is never counted again (a row
written on its day is what the vault was; an area it has no row of gets one that ends a count filled in before it), a day without a commit gets none, a tree the engine cannot read is skipped
and named. The day of a commit is the day of its committer time on this machine. Needs `git`; a few seconds for the
first tree, then about a second per day.

### Meetings (`MEETINGS/`)

A meeting is a file of its own, not a task: it has no priority, effort or readiness, it is never "next", and it does
not move to the Backlog when it is done (a meeting is an event with a date, and links to it must hold). The file is
`<area>/MEETINGS/<slug>.md`, or `<area>/MEETINGS/<slug>/<slug>.md` once something was attached to it. The id is
`<area>/<slug>` and shares the namespace of the area with tasks, plans and projects (`vault.has_plan_or_project` asks
for meetings too; `check` says `meeting-id-taken` when a file of another kind has the id).

The meeting holds the list of its tasks (`tasks:`); which meetings a task has is derived (`meetings.by_task`, the task
entry's `meetings` in the contract), as a project does not list its plans: creating a meeting for five tasks changes
one file, and two machines never collide on a list in a task file.

```markdown
---
title: "Sync with Rick"
status: planned            # planned | done | cancelled (done at any time, with or without a result)
date: 2026-11-24
time: "14:00"              # the beginning; none: all day
end: "15:00"               # or: duration: 45m | 2h | 1h30m (at most 7 days); one of the two
tz: Europe/Vienna          # optional; only its form is checked, the clients convert
location: "Room 3"
online: https://teams.microsoft.com/l/meetup-join/...   # http(s); the service is told from the host
tasks: [lib.nvim/install, lib.nvim/licence]
notify: [-15m, -1d@18:00]  # before the beginning, or a day before at a time; at most 5
notify_to: [me@example.org]
image: assets/images/cover.png   # a file below the meeting folder; or icon: handshake
tags: [sync]
recording: https://...    # or a file of the folder: assets/videos/call.mp4 (also assets/audio/)
transcript: assets/transcripts/call.vtt   # or https://...; vtt, srt, txt, docx, md
overlap: ok                # optional: this meeting may share its time with another one (no meeting-overlap)
---

Sync on the install.

## Agenda
- [x] State of team 1

## Teilnehmer
- [x] Rick <rick@example.org> (Organisator)
- [ ] Stefan (Ich)

## Unterlagen
- [Slides](assets/slides.pdf)

## Protokoll
## Beschlüsse
## Folgeaufgaben
- [ ] Clarify the licence -> lib.nvim/licence

## Ergebnis

## Zusammenfassung
The recap of the call, pasted or taken from a file (optional section).
```

The sections the engine reads (German or English headings: `Participants`, `Documents`, `Minutes`, `Decisions`,
`Follow-ups`, `Result`): the agenda and the follow-ups are checkboxes (`-> <area>/<slug>` at the end of a follow-up names
the task made of it); a participant is `Name <mail> (role)`, mail and role optional, ticked = present; a document is a
list line with a link, an address or a path (a path of a machine is never handed on). `has_result`, `has_decisions` and
`has_protocol` say whether those sections hold text (an HTML comment of a template does not count). `## Zusammenfassung`
/ `## Recap` holds the summary of the call (Teams calls it recap): `tasks.meeting` hands it on as `recap`, its text
without comments, and the entry says `has_recap`; a new meeting gets no such section, `set_section` writes it.

`recording` and `transcript` are an http(s) address or a file of the meeting folder: `recording` below `assets/videos/`
or `assets/audio/` (`mp4`, `webm`, `mov`, `mkv`, `m4a`, `mp3`, `wav`, `ogg`), `transcript` below `assets/transcripts/`
(`vtt`, `srt`, `txt`, `docx`, `md`); the file lies directly in that folder, with no `..` and no backslash. `attach`
with kind `transcript` puts a file below `assets/transcripts/`.

`starts_at` and `ends_at` (`YYYY-MM-DDTHH:MM`, or the day of an all-day meeting) are derived, in the wall time of the
file. Nothing about a meeting changes with the day: whether one is past, which notification is due, is for the reader
to say. The services of `online`: `teams` (`teams.microsoft.com`, `teams.live.com`), `zoom` (`zoom.us` and below),
`meet` (`meet.google.com`), `webex` (`webex.com` and below), `jitsi` (`meet.jit.si`), `link` for any other host.

The codes of `check`: a broken file with its own codes (`meeting-bad-status`, `meeting-bad-date`, `meeting-bad-time`,
`meeting-end-and-duration`, `meeting-end-before-start`, `meeting-end-without-time`, `meeting-bad-duration`,
`meeting-bad-tz`, `meeting-bad-online`, `meeting-bad-recording`, `meeting-bad-transcript`, `meeting-bad-overlap`, `meeting-bad-task`,
`meeting-bad-notify`, `meeting-bad-notify-to`, `meeting-bad-image`, `meeting-bad-icon`), `meeting-id-taken` (error),
`meeting-task-dangling`, `meeting-image-missing`, `meeting-done-in-future` (warnings), and the hints
`meeting-done-without-result` (allowed) and `meeting-overlap` (two planned meetings of an area at the same time; not
when one of them says `overlap: ok`, and only for two meetings in the same zone `tz`: the engine reckons no zones, the
clients compare meetings of two zones).

The agenda of a meeting can be filled from its tasks: `tasks.meeting` carries `agenda_proposals`, each open task the
meeting names (its title) and each open question of that task (`<question> (<task title>)`); the front end lets the
person choose and writes the chosen lines with `add_steps` (section `agenda`). `meeting_new` with `prep` makes a
preparation task of the same area first ("Vorbereitung: <title>", "Prepare: <title>" in English, or `prep_title`), due
the day before the meeting, and the meeting names it in `tasks:`.

Writing meetings is `tasks_nvim.meeting_write`, through the write door (`meeting_new`, `meeting_set`, `meeting_close`,
`meeting_capture`, `meeting_attend`, `meeting_followups`, `board_save`; [CONTRACT.md](CONTRACT.md#writing-tasks-ops1)):
every change under the lock of the file, on the version read, `updated` stamped, refused when it would bring a fault
`check` names. The minutes are a stream of captures: each one line, with its time, in `## Protokoll`, and a task, a
decision or a question also in the section of its kind, so two devices writing at once lose at most a line. Whiteboards
lie in `assets/boards/` (`<name>.ink.json`, `<name>.excalidraw` or the file of an external app, and `<name>.svg` as its
preview) and are the one asset that is replaced, only on the version read. A follow-up becomes a task with
`refs: [<meeting>]` and its id behind the line (`-> <id>`); the `done` of that task ticks the line, a `move_area`
rewrites it and `tasks:`. `tasks_nvim.meeting_quick` reads one line ("Mo 14:00-15:00 Sync @teams https://... #a/b
!-15m") into a proposal of the fields, for the app, the CLI (`tasks meeting new --quick=`) and `:Tasks meeting new`.

**Series.** A meeting with `repeat` is a series: `repeat` is an interval as the routines write it (`1w`, `2w`, `10d`,
`1m`, `1y`) or a word (`daily`, `weekly`, `monthly`, `yearly`, read as `1d`, `1w`, `1m`, `1y`), `repeat_until` its last
possible day, `except` the days without an occurrence (`except: [2026-12-24]`, at most 200). Its `date` is the first
occurrence; weeks and days count calendar days, months and years keep the day of the month of the first day and stop
at the end of a shorter month (a series of the 31st is on 28 February and on 31 March again). The series is the
template: its occurrences are computed (`meetings.occurrence_days`, `meetings.expand`), and `meetings` lists them in
place of the series (at most 500 of one series per window, the rest named in `incomplete`).

An occurrence has the id `<area>/<slug of the series>-<day>` and no file until the first entry: a capture, a result, an
attachment, a whiteboard, a cancellation (decision F10). Then it becomes the file `<slug of the series>-<day>.md` with
`series: <id of the series>`, the frontmatter and body of the series (the agenda as a template), `date` the day and
without `repeat`, `repeat_until` and `except`; the series stays as it was. Every write of the door takes the id of an
occurrence without a file (`meeting_write.edit` makes the file in the same write as the change, `meeting_write
.materialize` before an attachment); a change that changes nothing makes no file. `if_match` of such an occurrence is
the version of the series file. An occurrence file keeps its place in the series by the day in its slug, so its `date`
may move (a 1:1 a day later) without a computed one standing in for it. A series that is `cancelled` cancels the
occurrences without a file. `check`: `meeting-bad-repeat`, `meeting-bad-repeat-until`, `meeting-bad-except`,
`meeting-bad-series` (errors: `series:` beside `repeat`, or a file that is not `<slug of the series>-<day>` of the same
area), `meeting-series-missing` (warning: the series is gone or no series any more), `meeting-series-off-day` (hint:
the day of an occurrence file is no day of its series any more); a series takes no part in `meeting-overlap`.

### Checklists (`_list-*/`)

Lists of short entries without the weight of a task, several per vault (a list of support tasks, a list of things
learned, a scratch list), shown in their own tab of tasks-desktop and tasks-web. Every list is a folder of the vault
root whose name starts with `_list-` (so it is no area), with its name in `list.md`:

```
_list-support/list.md                                  the list: frontmatter title, created
_list-support/20261125-204107-sap-ticket.md            an entry
_list-support/20261125-204107-sap-ticket/<same>.md     an entry with attachments (assets/images/..., assets/boards/...)
```

The list may carry `class:` in `list.md` (`public`, `internal` or `private`; capability `checklist_class`). It is read as written, a missing key reads as `internal` only when `list.md` is missing or was read cleanly (a file that cannot be read, a head without its closing `---`, and a line like `Class: private` or ` class: private` read as an empty class, never as `internal`), and no operation writes it (`checklist_new` leaves it out; `checklist_set` and `entry_*` keep it). `check` warns `checklist-bad-class` about any other value.

An entry is one file: frontmatter `title`, `created` (`YYYY-MM-DDTHH:MM:SSZ`), `rank` (a number, its place in the
list's own order; absent on a new entry), `done` (the day it was ticked), `tags`, `updated`; below it free Markdown (text, code, tables, images). One file per
entry, so two devices adding at the same time never touch one file. A file written by hand without frontmatter is an
entry too (its first line is the title). A `#word` in a typed line becomes a tag. An entry gets attachments like a task
(`attach`, `board_save`) and can become a task of an area (`entry_promote`), which takes its title, text, tags and
attachments along. The documents `tasks.checklists` and `tasks.checklist` (with the filter `since`, `until`, `tag`,
`q`, `state`) and the operations are in [CONTRACT.md](CONTRACT.md).

The order of a list (`checklist.in_order`): the favorites first (`favorite: true`, set with `entry_set`), then the
others; in each part the entries without a `rank` first, newest first (`created`, then the slug, both descending), so
a new entry comes on top; then the ranked ones, the lowest rank first (an equal rank: newest first). `entry_move` moves
an entry only inside its part, and `entry_relist` (`checklist.relist`) moves it with its attachments into another list,
where it has no rank. Every filter shows its hits in this order. `entry_move` (`checklist.move`) puts an entry right before
or after another: it gets a whole number in the gap between its new neighbours (steps of 1000 where there is room,
`1500` between `1000` and `2000`); the unranked entries below its new place get ranks too, as an unranked entry always
stands above the ranked ones, and when the gap holds too few whole numbers the ranked entries below join one by one
until there is room. Entries above it keep what they have (an unranked one stays unranked), but for one case: when
ranks written by hand near the limit (`MAX_RANK`, 1e15) leave no room below, the whole ranked part is numbered anew from
1000. An entry moved exactly to where its age puts it among the unranked ones only loses its rank. Only `rank` is
written (`updated` stays and the rest of the file is unchanged), under the lock of the list; the others from the bottom
up and the moved entry last, so a write that fails half way keeps the order of the others and the error names the
entries written already (`changed_ids` of the failed operation). A known limit: a move far up in a long list without
ranks gives every unranked entry below its new place a rank, so it writes many files under the lock of the list, and
the versions (`etag`) of all of them change.

### Contacts (`CONTACTS/`)

A contact is a person, in a file of its own: `<area>/CONTACTS/<slug>.md`, or `<area>/CONTACTS/<slug>/<slug>.md` once
something was attached to it. The id is `<area>/<slug>` and shares the namespace of the area with tasks, plans,
projects, paths, meetings and milestones (`vault.has_plan_or_project` asks for contacts too; `check` says
`contact-id-taken` when a file of another kind has the id, and `move_area` refuses a task whose slug a contact of the
target area has: a contact itself never moves and names no task, so nothing else follows a `move_area`). A contact
lives in any area: the engine does not ask whether the vault may hold personal data of others, and says nothing about
it (decision D3 of the Office concept).

```markdown
---
name: "Rick Beispiel"      # needed
org: "Beispiel GmbH"
role: "Support, T2"
emails: [rick@example.org]
phones: ["+43 1 2345678"]
tz: Europe/Vienna          # optional; only its form is checked
tags: [t2, kunde]
created: 2026-11-24
updated: 2026-11-24
---

Free text; its first paragraph is the `summary`.

## Notizen
What the person likes, what was agreed (the `notes` of the document; `## Notes` in English).
```

**No mail address and no phone number in a message.** Mail and phone are personal data of a third party; the contract
names them only where they are the data (the `emails` and `phones` of an entry, the fields of an inverse that puts
them back). Every text the engine writes about a contact (a `check` finding, the `problems` and `incomplete` of a
document, the error of an operation, a note) goes through `contacts.scrub`, and the messages of the engine say which
field is wrong, never its value (`emails[2] is no mail address`). `scrub` also takes out a value that got into a
message from elsewhere (a file named after a number, a mail address in the field `tz`); a version tag (`sha256:...`)
and a calendar day are no numbers and stay. The ids and the `file` of a document are names, not messages: a file named
after a number has that number in its id.

`check`: `contact-name-missing`, `contact-bad-email`, `contact-bad-phone`, `contact-bad-tz`, `contact-too-many` (more
than 20 mails or numbers) and the codes every file has (`slug`, `frontmatter-missing`), all errors, and
`contact-id-taken` (error). Writing: `contact_new` (an id from the name, `-2`, `-3` when taken), `contact_set` (the old
values in the `inverse`), `contact_delete` (the inverse makes the file again from what it held; a contact folder that
holds more than its file is not deleted). All three take the lock of the file and refuse a symbolic link. The text
and the notes of an existing contact change with `set_body`, `set_section` and `append_note` (capability
`contact_text`; `contact_write.edit_text`): the same lock, `if_match` and `inverse` as for a task, `updated` is set,
and the error of such an operation is scrubbed like every other text about a contact. `tick_step` and `add_steps` take
no contact (a contact has no steps).

**Attachments.** `attach`, `folderize` and `board_save` take a contact id (a business card, a photo, a sketch): the file
becomes `CONTACTS/<slug>/<slug>.md` and the files lie in `assets/` beside it (the `assets` of the entry). The move
happens under the lock of the contact and changes only the depth of its relative links and `updated`; a step that fails
puts the file back as it was. A folder of that name that is there already is refused and left alone, and so is a
symbolic link or junction.

**Import and export** (`tasks_nvim.contacts_io`, the CLI `tasks contacts import|export`, no contract method): `parse_vcf` and
`parse_csv` read a text into records, `write_vcf` and `write_csv` write contacts, `import_file` and `import_records` make
the contact files through `contact_write.new` (a dry run writes nothing), `export` gives the text. The rules: unknown
vCard properties and CSV columns are named in the report (the name only, never a value), a value the contact file would
refuse (mail, number, zone, tag) is dropped with a message that does not quote it, a duplicate (the same mail,
case-insensitive, in the vault or earlier in the file) is reported with the id of the holder and not imported, text that
is no UTF-8 is refused, at most 5000 records per file. Details: [COMMANDS](COMMANDS.md#headless-contact-and-contacts).

**Participants resolve to contacts** (capability `participant_contacts`; `contacts.index`, `contacts.resolve`,
`contacts.history`). A participant line of a meeting stays text (`Name <mail> (role)`); when the meeting or the contact
is read, the line is matched against the contacts, and nothing is written into any file. The name may link to the
contact (`[Rick](<area>/rick) (Lead)`: the link text is the name, the target the contact id) and that wins as long as
the contact exists; otherwise the mail address matches when exactly one contact holds it (case does not matter). An
address that several contacts hold is **never guessed**: the participant stays unresolved, `contact_candidates` of the
document names the contacts (sorted), and `check` says `meeting-participant-ambiguous` (hint); linking the name to one
of them settles it. A link to a contact that does not exist resolves to nothing (and is a dead link for `check`:
`meeting-link-missing`; a link to a contact that does exist is none). `tasks.meeting` carries `contact` and
`contact_candidates` on its participants; `tasks.contact` carries `history`, the meetings whose participants resolve to
the contact (the latest first, at most one list page, `history_truncated` beyond), each with the `participant` line it
is, its `role` and `present`; the `rev` follows the history and the contacts that share an address. `tasks.contacts`
(the list) carries no history, so listing stays one read of the contacts.

### Calendar entries (`TIME/`)

A calendar entry records what was or is: work on a case, a break, an absence. It is **not an appointment**: no
participants, no notices, no status. The appointment is a meeting (`MEETINGS/`). The entries of a day live in one file,
`<area>/TIME/<YYYY-MM-DD>.md` (`tasks_nvim.time_entries`), one list line each, readable and editable by hand:

```markdown
---
date: 2026-12-01
tz: Europe/Vienna          # optional; only its form is checked, the clients convert
updated: 2026-12-01
---

Free text stays above the list.

- all-day absence/vacation: Holiday
- 08:00-08:30 travel: Train
  a note: the lines indented under an entry
- 09:00-10:15 work: Case 100001 #sap-100001 {source=demo key=pc1:2026-12-01:1 certainty=likely sum=6f1d1f0c0c11}
- 12:00-12:30 break
- 13:00- work: Review, still running
- -18:00 work: Call, begun at some time before
```

A line is `- <time> <type>[/<reason>][: <title>] [#tag ...] [{key=value ...}]`:

- **the time**: `HH:MM-HH:MM` (the end after the beginning; `24:00` as an end), `HH:MM-` (an **open** entry: begun,
  not ended yet), `-HH:MM` (an entry with an **open beginning**: only its end is known) or `all-day`.
- **the type**: `work` (proof of work time), `meeting`, `customer_call` (remote customer call), `internal_call`,
  `online_meeting`, `training` (further training), `online_training` and `administrative` (administrative work; these seven count as work time like `work`), `break` (a short break, counts as work time),
  `lunch_break` (does not), `away` (away from the work at hand), `absence`, `pto`, `vacation`, `paid_absence`,
  `unpaid`, `travel`, `note`. The words are English like every value of the engine; a client shows them in its language. Only an
  `absence` has a reason: `vacation`, `sick`, `holiday`, `comp_time`. A new built-in type is one more word in
  `time_entries.TYPES`; a vault can have [types of its own](#own-types-of-a-vault-time-typesjson). A type may belong to a **category** (`time_entries.CATEGORY_OF`,
  `time_entries.category(type)`): `work_time` (Arbeitszeit) holds `work`, `meeting`, `customer_call`, `internal_call`,
  `online_meeting`, `training`, `online_training` and `administrative`; `break` (category `break`) holds `break` and `lunch_break`; `absence` holds `absence`, `pto`,
  `vacation`, `paid_absence` and `unpaid`; `away`, `travel` and `note` have none. Whether a type counts as work time
  and whether it lowers the target are flags **per type** (`time_entries.WORK_TYPES`, `TARGET_TYPES`; `counts_as_work`
  and `reduces_target` in `time_types`), not per category, because the short `break` counts as work time and the
  `lunch_break`, in the same category, does not. Work time (`work` of a period row, `first`/`last`, the patterns) is the
  minutes of the types with `counts_as_work`: the category `work_time` and `break`. `pto`, `vacation` and
  `paid_absence` lower the target of the day (they are not worked, and `unpaid` does not lower it and is shown apart);
  the engine computes no target, a reader (hub, calendar) applies `reduces_target` to the days and minutes
  `by_type` gives (a day-long entry is a day in `days`). `by_type` keeps each type apart, `by_category` (totals and
  every period row) sums the categories. The documents carry the list as `time_types` (`{ name, category?,
  counts_as_work, reduces_target, label { de, en } }`) and `time_categories` (capability `time_types`): a client shows
  these names and copies nothing. Overlap: the minutes of work time count once (a `break` or call inside a `work`
  line adds nothing: the entry that begins earlier, hand-made first, keeps them), and the types of one other category
  share their minutes the same way.
  **Übergang**: the older `absence` with a `reason` keeps its meaning and is not turned into the new types; it stays
  in the category `absence`, does not lower the target and does not count as work. `vacation` (type) is the new
  form of `absence/vacation`; a reader that wants every vacation day sums both. A `break` that lay in a `work` entry
  was work time before too; now it also counts when it stands alone, and it cuts overlapping work minutes of a
  longer entry (counted once).
- **the tags**: the `#words` at the end of the title (a `#` inside the title, `C#`, is text).
- **the braces**: where an imported entry came from (`source`, `key`, `certainty`: `measured`, `likely`, `manual`)
  and `sum`, the check sum of what it said when it came. An entry whose text no longer has that sum was **changed by
  hand**: an import leaves it as it is. The braces also hold the worklog fields: `path` (the learning path or point),
  `project` (a claim/slug, e.g. `project=xdu-migration`), `case_kind` (`sap` or `cs`) and `case_flow` (`handover` or
  `fts`). They are optional and need no migration; `project` and the case fields count in `sum_of` only when an entry
  names them, so the sum of every entry without them is what it was before. The project's known values are the
  autocomplete source; the case fields are free-form engine fields that sit beside the tags `sap-<nr>`/`cs-<nr>`, and
  `tasks.time_stats` sums the hours per `project` and per case kind and flow (`projects`, `cases`).
- **the stable key and the attachments**: `aid` is the entry's stable key (`time_assets`), 6..32 lowercase letters and
  digits. The engine assigns it the first time a file is attached (`time_attach`) and never changes it, so the binding
  survives a move (the place `#n` changes) or an import that rewrites the line (`time_entries.merge` keeps the `aid` of
  the entry it replaces, so an import **never unbinds an attachment**). It is not part of `sum_of`: it is engine
  metadata, not imported content. The files lie in a folder of their own per entry,
  `<area>/<TIME|STUDY>/assets/<aid>/<kind>/<name>` (the kind is the subfolder, as a task's assets are laid out). They
  stay in the vault; `tasks.time_entries` lists them as `assets` with a vault-relative `link`, never a path of a
  machine. Only `time_detach` removes one; an import leaves the files untouched.

The id of a day is `<area>/<date>`, of an entry `<area>/<date>#<n>`, `n` its place in the file. The engine writes the
file in order (day-long first, then by beginning), so `n` moves when an entry is added before it: every change is made
on the version of the day file the caller read (`if_match`), and a place that moved is a `conflict`, never the wrong
entry. A day file with a line the engine cannot read is not written by the engine (the line would be lost) until it
is mended; `check` names the line (`time-bad-line`, `time-bad-time`, `time-bad-type`, `time-bad-attr`,
`time-date-mismatch`, `time-bad-tz`, `time-file-name`, `time-too-long`, `time-too-many`). A day whose last entry goes
loses its file when no free text is left in it.

**A type or attribute the engine does not know** (a newer engine or a vault of its own wrote it) does not make the day
unreadable: a type that is a word (`^[a-z][a-z0-9_]{0,39}$`) is listed under that word, counts neither as work time nor
against the target and covers no imported time; an unknown `key=value` attribute is ignored. Both are written back when
the day is, and `check` warns (`time-unknown-type`, `time-unknown-attr`). `time_add` and `time_set` refuse such a type;
an entry of one is changed only by giving it a known type.

#### Own types of a vault: `time-types.json`

`<vault>/time-types.json` adds types and categories to the built-in ones and hides some (`tasks_nvim.time_types`,
capability `time_custom_types`). Write it by hand, or let the engine do it (below):

```json
{
  "version": 1,
  "hidden": { "types": ["travel"], "categories": [] },
  "categories": [
    { "name": "volunteering", "label": { "de": "Ehrenamt", "en": "Volunteering" }, "counts_as": "none", "colour": 1 }
  ],
  "types": [
    { "name": "club", "category": "volunteering", "mark": "V", "label": { "de": "Verein", "en": "Club" } }
  ]
}
```

- A **type** has a `name`, a `category` (a built-in one or one of the file) and a `label`; a `mark` (a short sign, at most
  4 characters), `counts_as_work` and `reduces_target` if it differs from its category.
- A **category** has a `name`, a `label` and `counts_as`, the effect it gives its types; a `colour` is a place (1 to 12),
  the reader has the colours. The built-in `work_time`, `break` and `absence` count as `work`, `break` and `absence`.

| `counts_as` | work time | lowers the target | shares its minutes with | covers imported time |
|---|---|---|---|---|
| `work` | yes | no | the work time | yes |
| `break` | no | no | its category | yes |
| `absence` | no | no | its category | no |
| `none` | no | no | its category | yes |

  A type that counts as work time shares the minutes of the work time and covers, whatever its category: else a minute
  would count twice.
- `hidden` says "do not offer it any more" (a hidden category hides its types): `:Tasks time add` leaves it out of its
  list. Nothing else changes: old entries keep name and effect, and a write, an import and an undo still take the word.
- Names are lower-case letters, digits and `_` (at most 40), and none of a built-in type or category. **Do not rename or
  remove a type that has entries**, hide it: an entry of a type that is gone is of an unknown type and counts nothing.
- A changed effect holds for the days gone by too: the figures are computed from the day files each time. The content of
  the file is therefore part of the `rev` of `time_entries`, `time_stats` and `time_by_path`.
- Limits: 64 KiB, 20 categories, 50 types, labels of 60 characters. The file is not followed when it is a link. A label
  or mark with a control, invisible or text re-ordering character is refused.
- An entry that is wrong (also one with a key the engine does not know or one given twice) is left out, the others apply, and `check` warns
  (`time-types-invalid`). A file that cannot be used at all is an error of `check` and is named in `incomplete` of the
  documents; the built-in types always work.
- Every machine that reads the vault needs an engine with this capability before the first own word is used: an older one
  lists it as unknown and counts nothing.

**Changing it** (capability `time_types_edit`, `tasks_nvim.time_types_write`): `tasks time type|category add|set|remove`,
`:Tasks time types` and the operations `time_type_set`, `time_type_remove`, `time_category_set`, `time_category_remove`:

- only on the version that was read (`etag` of `tasks.time_type_list`), one type or category at a time, all or nothing. What
  would be written is read by the same strict reader first;
- a file with a fault, also one with an entry that is left out, is not written: that part would be lost. Mend it first;
- a type an entry uses and a category a type uses is not removed, hide it. There is no renaming;
- a change of what a type counts as says how many entries that changes and from when to when (`affected`), before it is
  made with a dry run;
- the file is written in one shape, a line per type and category, so a change is a small one in git. One written by hand
  gets that shape with the first change.

**Undo brings them back** (capability `time_restore`): the `inverse` of a `time_remove` names the unknown attributes in
`entry.extra` (`["colour=red"]`) and marks a type word that is none of the known ones with `unknown_type: true`; the
`inverse` of a `time_set` that changed such a type carries the same mark in its `patch`. Send an inverse back as it is and
the line is the one it was. A new entry says neither: `time_add` takes `extra` and `unknown_type` only with the day as
`id`, the form of an undo, and `time_set` never takes `extra` (the unknown attributes of an entry stay with it whatever is
changed). A client that builds the undo itself from the fields it knows loses what it left out, as before.
In the form of an undo `time_add` also takes what the reader takes of a line written by hand and a new entry may not say:
a note over 2000 bytes, a tag over 60 characters, a `key` without a `source`, braces in the title. An entry that would
not read back as it was given is refused. `path: null` takes every `path=` of the entry that names a learning path; its
undo brings back the first.

**An open entry** (`- 13:00- work: Review`, capability `time_open_entries`) is the work that is running now. On its own
day it counts from its beginning up to now (the wall time of the machine, or the `time` a caller gives) in
`tasks.time_entries` and `tasks.time_stats`, as `minutes` and in the quarter hours; a sum, a period row and the
document that hold one of today say `open`, and their `rev` takes in the minute of now, so the figures grow with the
clock. On any other day it counts nothing: a day gone by that still holds one is named by `check`
(`time-open-past`: it needs its end; `time-open-tz`: an open entry of today in a file with a `tz` counts to this machine's clock). `time_add` makes one with `{ start, open: true }` and no `end` (a missing end
alone is refused: open is asked for); `time_set` with an `end` closes it (its inverse opens it again), with
`open: true` opens a closed one (its end goes), and `end` with `open: true` at once is `invalid_argument`. An import
never brings one (`time-blocks/1` and iCalendar entries have their end), and a day-long entry is never open.

**An open beginning** (`- -10:00 work: Review`, capability `time_open_start`) is the other side: the end is known, the
beginning is not. The item says `open_start` and has an `end` and no `start`. Its length is not known, so it counts no
minute on any day, also not today, and covers neither an imported entry nor a gap; the clock changes nothing about it.
Every sum, period row and document that holds one says `open_start`, of any day: minutes are missing there. It stands at
its end, in the file, in the lists and in `first`/`last` of its day; `quarters` counts no beginning of it, and a day with
nothing but such an end at `24:00` has a `last` and no `first`. `time_add` makes one with `{ end, open_start: true }` (a
missing start alone is refused); `time_set` with a `start` closes it (its inverse opens it again), with
`open_start: true` opens the beginning of a closed one, and `start` with `open_start: true` at once is
`invalid_argument`, as is an entry open at both sides. A new `end` alone moves it and leaves the beginning open. `check`
names one of a day gone by (`time-open-past`); an import never brings one, and leaves one made by hand as it is.

**The exchange document `time-blocks/1`.** Another program (casedesk's work log, a calendar export) hands entries
over as one JSON document, `time_import` takes it and `tasks time import <file>` reads it from a file:

```json
{
  "schema": "time-blocks/1",
  "source": "casedesk",
  "tz": "Europe/Vienna",
  "days": ["2026-12-01"],
  "entries": [
    { "date": "2026-12-01", "start": "09:00", "end": "10:15", "type": "work", "title": "Case 100001",
      "tags": ["sap-100001"], "key": "pc1:2026-12-01:1", "certainty": "likely", "note": "optional" },
    { "date": "2026-12-02", "all_day": true, "type": "absence", "reason": "vacation", "key": "pto:2026-12-02" }
  ]
}
```

`source` names the program, `key` the entry at its source (needed: an import replaces by it). `days` are the days the
document speaks for (optional; else the days of its entries): a day in `days` with no entry of the source any more
loses the source's entries there. Per day, an import

- **adds** an entry whose key the day does not have,
- **replaces** an entry of the source by the entry of its key, or leaves it when nothing changed (a second run of the
  same document changes nothing),
- **removes** an entry of the source the document has no key for,
- **keeps** an entry of the source that was changed by hand, and names it in `conflicts` (`edited`, or `edited_gone`
  when the document has no new version of it),
- **never touches** an entry of another source or of none (made here).

A day kept in another zone than the document's is refused for that day; the others go on.

**Hand-made entries have priority** (decision of 2026-12-11: the tasks calendar is the truth about working time). An
entry without `source` (made here) and an imported entry changed by hand (`edited`) are hand-made. In the sums
(`time_stats`, the `sums`/`totals` of `time_entries`) an imported entry counts only in the part that no hand-made entry
of the types `work`, `meeting`, `customer_call`, `internal_call`, `online_meeting`, `training`, `online_training`, `administrative`, `break`, `lunch_break`, `away` or `travel` covers, whatever the type of the hand-made entry (a break made by hand
cuts measured work); a `note`, an `absence` and a day-long entry stay as they are. No minute of a type, nor of a category (`work_time`), counts twice,
also between two sources or two hand-made entries; of overlapping entries the one that begins earlier (hand-made first)
keeps the minutes. The days of one date are taken together, whatever their area. Nothing is cut from a file and an
import stays idempotent: `time_entries` gives each timed entry `counted` (the minutes that count) and `covered` (true
when none do), next to its `minutes` (its length). `time_entries.apply_priority` does it.

**The gaps of a day** (`gaps` of `tasks.time_entries`, capability `time_gaps`; `tasks time gaps`) are the stretches of a
minute or more between two timed entries that no entry covers. The days of one date are taken together, whatever their
area, and every type covers its time, also a `note` and an unknown word. Nothing before the first entry or after the last
is a gap, nothing after the beginning of an open entry, and nothing before the end of an entry with an open beginning.
`time_entries.gaps` does it. The length of a lunch break is
no setting of the engine: `time_add` takes its times.

**An iCalendar file (`.ics`) is read, never imported.** Another program's calendar is laid over the views at run time
and nothing of it goes into the vault (decision of 2026-12-07): `tasks time import <file.ics>` and `time_import` with
`ics` are refused (exit 2; `invalid_argument`, `details.problem` `ics_overlay_only`). `tasks_nvim.ics_io.to_blocks(text,
opts)` is the pure reader for the overlay: it makes a `time-blocks/1` document of the events (`opts.tz`, `type`,
`reason`, `source`, `from`, `to`) and writes nothing. From outside it is the method `time_read_ics` and
`tasks time read <file.ics> [--from=] [--to=] [--tz=] [--format=json]`.

- `SUMMARY` is the title (one line, braces made round; a title that ends in a `#word` gets it in parentheses, so it does
  not read back as a tag); `CATEGORIES` are the tags (a blank becomes `-`; one with other signs is left out and counted).
- `link` of an entry is the link to join the event: `URL`, else the Teams property, else a `teams.microsoft.com` or
  `zoom.us` link in the place or description (https only, at most 2000 bytes; nothing else of those texts is read). It
  is shown, never stored: `time_import` ignores it.
- `DTSTART`/`DTEND` or `DURATION` give day, start and end in the zone of the document; an event over midnight is one
  entry per day (`24:00`, `00:00` at the seam), a day-long event (`VALUE=DATE`, the end not included) one `all-day`
  entry per day.
- The key is `h-<hash of the UID>:<day>` (a UID may carry an address, so it is never written), so a second read of the
  same file gives the same keys; `source` is `ics` unless `opts.source` names another.
- The type is `opts.type`, else a category that is a type word (`work`, `absence`, ...; with `absence` a reason word gives
  the reason, so the absences casedesk writes come back as such), else `note`.
- Times with `Z` are UTC, with `TZID` in that zone (the file's `VTIMEZONE`, else the current rules of the EU, the US
  and some zones without summer time the engine knows, under their IANA and their Windows names), without either they
  are the reader's wall time as they are. A `VTIMEZONE` with more than 200 sections that repeat every year
  (`ics_io.MAX_ZONE_RULES`) is not computed and said so (a known name takes the engine's rules instead). A wall time the clock skips is read forward, one that happens twice is the
  first. The zone of the document is `opts.tz`, else `X-WR-TIMEZONE`, else the zone of
  the first event that has one; a file of day-long or floating events has none.
- Never taken: participants (`ATTENDEE`, `ORGANIZER`), the place, the text, alarms: a calendar entry is no meeting.
- A window (`from` to `to`, both or neither, at most 400 days) keeps the days of the window and reads a repeating
  event in it: `RRULE` with `DAILY`, `WEEKLY`, `MONTHLY` or `YEARLY` (`INTERVAL`, `COUNT`, `UNTIL`, `BYDAY`,
  `BYMONTHDAY`, `BYMONTH`, `BYSETPOS`, `WKST`), `RDATE`, `EXDATE` and the events that stand in for one occurrence
  (`RECURRENCE-ID`; a cancelled one takes it away). The time of day is that of the zone of the event, so a series keeps
  its wall time over a change of summer time. A rule of another kind is read once and named. Without a window a repeat
  is read once, its first occurrence, and named. `EXDATE` and `RDATE` without a zone are in the zone of the start.
- One series has a budget of work of its own, and all of them together one too; a series that would need more is read
  as far as it got and named. More than 5000 entries are cut and named.
- A `CANCELLED` event, one without a start or an end, one in a zone that is not known is left out and named by its
  number (never its title).

#### Out as an iCalendar file (`time_export_ics`)

`tasks time export [area] --from= --to= [--calendar=work|study|meetings|tasks] [--titles=full|busy] [--tz=]
[--out=<file>]` and the method `time_export_ics` write one calendar of a window as one `VCALENDAR`
(`tasks_nvim.ics_io.from_entries`, the counterpart of `to_blocks`), for a program such as Outlook to subscribe to.
Nothing is written into the vault; `--out` replaces the file atomically.

`calendar` (capability `time_export_calendars`) says which one, so each can be shown and hidden on its own there; a file
never holds two of them:

| `calendar` | What is in it | Name (`X-WR-CALNAME`) | `PRODID` |
| --- | --- | --- | --- |
| `work` (default) | the calendar entries of `TIME/` | none | `-//tasks.nvim//time entries//EN` |
| `study` | the private [study time](#study-time-study) (`STUDY/`) | `tasks: Lernzeit` | `-//tasks.nvim//study time//EN` |
| `meetings` | the [meetings](#meetings-meetings), a series as its occurrences | `tasks: Meetings` | `-//tasks.nvim//meetings//EN` |
| `tasks` | the open tasks with a date | `tasks: Aufgaben` | `-//tasks.nvim//tasks//EN` |

The work time is byte for byte what it was before there were others, so it has no name in the file: a program lists it by
its file, its address or the name the person gives it.

**Meetings.** Beginning and end, over midnight and over several days as one event, an all-day one as `VALUE=DATE`. The
zone is that of the meeting (`tz`), else `--tz`, else this machine's. One without an end is 30 minutes long, as
tasks-desktop draws it: a calendar has no use for an event without a length. A `cancelled` meeting or occurrence is not
written, so it disappears from a subscribed calendar; a `done` one stays, it took place. A broken file is left out and
named in `problems` (the broken part may be the status). The invitation of a single meeting, with place, address and
people, is another thing and made by the hub of tasks-desktop (`meeting/ics`).

**Tasks.** Two dates of an open task (also a parked or blocked one) go out, each as an event with the title of the task:

- `due` as a whole day: a deadline has no hour;
- `remind` with `remind_at` as an event of 15 minutes at that time (an event of no length is refused by some programs and
  invisible in others). A reminder without an hour is left out: it means "some time that day" and would fill the row of
  the day-long events beside the deadlines.

Not written: `start`, which says from when on a task can be begun and is no appointment (as a bar up to `due` it would
cover weeks). Both kinds are marked as free (`TRANSP:TRANSPARENT`, for Outlook `X-MICROSOFT-CDO-BUSYSTATUS:FREE`), since a
deadline blocks no time for others, and none carries an alarm: the reminder itself comes from the hub. A finished task
leaves the calendar with both dates, also when a reminder was set on it as it was finished. Of a routine only the
open round is there; the next one is written when this one is done, on a day nobody knows yet. An overdue task stays on
its day. A date that cannot be read is named in `problems`.

What holds for all of them:

- One `VEVENT` per entry: `DTSTART`, `DTEND` in UTC (from the zone of the day file, else `--tz`, else this machine's
  wall time, counted in `local_zone`; a zone the engine cannot compute gives a time without one), a day-long entry as
  `VALUE=DATE`. An entry over midnight is two entries in the vault and two events here. An open entry (no end, or no
  beginning) is left out and named by count. A time the clock skips is read forward (the entry keeps its length), one that happens twice is
  the first. At most 5000 events, the rest is cut (`truncated`); a year of that many can be longer than what
  `time_read_ics` reads.
- `SUMMARY` is the title (the type word for an entry without one): times and titles only, no category, reason, tag or
  note, so the reader gives the entry back as a `note`. `--titles=busy` writes `Beschäftigt` as every title.
- The UID comes from area, day, the key of the entry (else its beginning and type) and source, never its title, mixed
  with a secret kept in the git folder of the clone (without git: in the state folder), so a renamed entry stays the
  same event and a UID tells nothing about the entry. That of a meeting or a task comes from its id, so it is the same
  event also after it was moved; an entry of `TIME/` or `STUDY/` without a key has no id, and a new beginning makes a new
  event. The calendar is part of the UID (but for the work time): none is in two calendars. No clock is read: the same
  files give the same text.
- `--titles=busy` hides the titles, not which calendar it is: the name and the `PRODID` say so.

#### Study time (`STUDY/`)

Private study time has a calendar of its own: `<area>/STUDY/<YYYY-MM-DD>.md`, the same day files with the same lines,
types and limits. It is **never work time**. Only the [time per learning path](#time-per-learning-path-time_by_path) reads both
calendars, and keeps them apart; every other reader and writer is
about the work time (`TIME/`) unless it is told `calendar = "study"` (capability `time_study`):

- `time_stats`, `time_import` and `gaps` have no such choice. So study time is in no sum of work time, lowers no target,
  covers no imported entry and closes no gap, whatever its type.
- `time_export_ics` writes it only as a [calendar of its own](#out-as-an-icalendar-file-time_export_ics), when exactly
  that one is asked for (`calendar = "study"`). It is never in the calendar of the work time, nor in any other.
- `time_entries` with `calendar = "study"` lists it with its own sums; there no type counts as work time or lowers the
  target (`time_types`).
- The id of a day is `<area>/STUDY/<date>`, of an entry `<area>/STUDY/<date>#<n>`. `time_set` and `time_remove` read the
  calendar from it, so an id of one calendar never reaches an entry of the other. An older engine refuses such an id.
- `check` reads both with the same findings.

Further training that is work belongs in `TIME/` (`training`, `online_training`). Everything private lies in the one
folder `STUDY/` of an area; `tasks learn export` takes it out of a vault together with the learning paths
(`docs/COMMANDS.md`).

#### Time and learning paths

An entry of either calendar can name the learning path it was spent on, or one point of it by its key (capability
`time_path`), as the attribute `path` in the braces:

```markdown
- 19:00-20:30 training: Rust book {path=Learning/rust-basics#ownership}
```

- `time_add` and `time_set` take it as `path` (`null` removes it), `tasks time add|set` as `--path=`; `time_entries`
  lists it. Only its form is checked there.
- **A point without a key gets one** (capability `time_point`): `time_add` and `time_set` take `point`, the key or the
  position (`#3`, counted over all points from 1) of a learning point, beside a `path` without a key; `tasks time
  add|set` take `--point=`. A point that has a key keeps it, one without gets a free one made of its text, the same way a
  promotion gives it, and the entry names it. The path must be open (`not_found` else). `path_if_match` is the version
  of the path file the position was read from: a caller that shows the tree sends it, because another change can move the
  points.
- Then two files change, the path and the day. Both are judged before either is written; the path is written first,
  and when the day cannot be written after all, the path gets its old text back (when even that fails, the error says so).
  So an entry never names a key that is not there. Both changes are made on the files as they are at that moment;
  `if_match` and `path_if_match` refuse a file that changed since the caller read it (`conflict`).
- **Undo**: the `inverse` takes the entry back (`time_remove`, or `time_set` with the old `path`) and leaves the key in the
  learning path. It changes nothing about the point, another entry may name it by then, and a second link finds it.
- `check` warns `time-path-dangling` when no open or finished path has the id, or the open path has no point of that key.
  The day file stays readable and the entry counts as before. A `path=` of another form is kept as an unknown attribute
  (`time-unknown-attr`).
- The check sum of an entry (`sum`) takes the path in only when there is one, so the sums of all older entries hold. An
  imported entry given a path counts as changed by hand: the next import leaves it, and the path with it.
- The iCalendar export never names it. The hours noted at a point (`{done_h=N}`) are not touched.

#### Time per learning path (`time_by_path`)

`tasks_nvim.time_by_path` (pure) and the read method `time_by_path` (`tasks.time_by_path`, capability `time_by_path`;
`tasks time paths`) count the entries that name a learning path, per path and per point, over a window of days (as
`time_stats`: at most 400, `area` that of the day files):

- `work` is the time from `TIME/`, `study` the time from `STUDY/`, whatever the type of the entry: a `work` entry in
  `STUDY/` stays study time. `total` is the sum of the two. `time_stats` is as it was and knows no study time.
- Inside each calendar the entries count as in `time_stats`: hand-made before imported and no minute of a type or
  category twice (an entry without a path takes its minutes too), a day-long entry is a day and no minutes, an open entry
  counts up to now on its day and nothing on another (`open`), an open beginning counts nothing (`open_start`), an entry
  never leaves its day and only the days of the window count.
- **An entry in each calendar at the same time counts in both, so twice in `total`**, and `overlap` says how many minutes
  those are. The same minute cannot be work and private, so one of the two entries is wrong, and the engine cannot know
  which; cutting one would let study time change a figure of the work time or the other way round, and `total` would no
  longer be the sum of the two figures beside it. `total` minus `overlap` counts those minutes once.
- Nothing is lost: the time of an entry that names no point is in the last point row, which has no `key`; a point the
  open path does not have (any more) and a path that does not exist keep their rows and say so (`missing`). The points
  of a finished path are not looked up.
- The hours noted by hand (`{done_h=N}`) are another figure, shown beside this one, never mixed with it.

#### Figures over a window (`time_stats`)

`tasks_nvim.time_stats` (pure) and the read method `time_stats` (`tasks.time_stats`, capability `time_stats`;
`tasks time stats`) count the entries of a window of days (`since` .. `until`, at most 400 days, `area` an area or a
group) for a worktime view and its statistics; the page draws the numbers, it computes none:

- **Every period of the window is a row**, also without entries: `days`, `weeks` (ISO, Monday to Sunday, `YYYY-Www` of
  the year of its Thursday), `months` (`YYYY-MM`), `years` (`YYYY`), each cut to the window (`from`, `to`, `dates`;
  `partial` when the period reaches beyond it). A row has `work` (the minutes of `work`) and `by_type` (minutes, days,
  count per type in the order of `time_entries.TYPES`; an `absence` per reason). The weeks are the series of a trend,
  the days the cells of a heatmap; a period row is where a target and a balance (Soll/Ist) will go.
- **A day-long entry is a day, never minutes**: it counts in `days` of its type and is named on its day row
  (`all_day`: `id`, `area`, `type`, `reason`, `title`).
- **Wall times as written**: an entry counts from its start to its end as the day file writes them; the day's `tz` is
  not converted (`zones` names the zones of the window). `24:00` closes the day; an entry never spills into the next
  (an entry over midnight is written as two). A day also has `first` and `last`: the beginning of its first and the
  end of its last `work` entry.
- `tags`: one row per tag, most minutes first (an entry with two tags counts in both), at most 500 (`tags_truncated`);
  the entries without a tag in the last row, which has no `tag`.
- `weekdays`: seven rows (1 Monday .. 7 Sunday) with how many such days the window has (`dates`), on how many there
  was `work` (`worked`), and their sums. `quarters`: 96 rows, one per quarter hour of the day, with the minutes the
  entries cover in it (an entry 08:50-09:10 gives 10 minutes to 08:45 and 10 to 09:00) and how many days begin
  (`first`) or end (`last`) their work in it.
- A day file with a line the engine cannot read counts with the entries it could read and is named in `problems`; a
  file whose name is no day is named and not counted.
- **No minute of a type or category counts twice**, as in `time_entries` (hand-made entries have priority, see
  above): `09:00-10:00 work` and `09:30-10:30 work` give `work` 90, the first 60 and the second the 30 it adds, and
  each quarter hour from 09:00 to 10:15 has 15 minutes of work. With `internal_call` as the second entry `work` of the
  day is 90 too, in `by_type` 60 `work` and 30 `internal_call`. `count` stays the number of entries (2), and the tags
  get the minutes that count. Two areas with the same day are taken together the same way: the same 90, `first` 09:00
  and `last` 10:30. Hand-made entries of different categories each keep their minutes (with `lunch_break` as the
  second entry: 60 and 60, so 09:30 and 09:45 hold 15 minutes of both), and so do two overlapping `note`s
  or absences (two notes at these times: 120).

A year of day files (365 files, 3650 entries) is read and counted in one call in about 0.1 s warm and 1.2 s cold
(loading the engine included) on the author's machine; the document is about 90 KB.

### Reports (`ROADMAP/reports/` and `ROADMAP/nachschlagewerke/`)

A report tells of an occasion (`<area>/ROADMAP/reports/YYYY-MM-DD_<topic>.md`, never revised), a reference work is kept
up to date (`<area>/ROADMAP/nachschlagewerke/<topic>.md`, a line `Stand YYYY-MM-DD` near its top). `tasks_nvim.reports`
lists both (`tasks.reports`) and reads one (`tasks.report`). The id is `<area>/<file name without .md>` of a report and `<area>/ref/<file name without .md>` of a reference work (one name in both folders is two documents); the title comes
from `title:` of a frontmatter, else the first `# ` line, else the file name, so a file that does not follow the form is
listed all the same. Files that belong to a report lie in a folder beside it named like it, or like it with more after
`-` or `_` (`2026-11-17_spike-zero-copy-rohdaten/` beside `2026-11-17_spike-zero-copy.md`); a folder fits the report
with the longest such name. A folder that is a link is not read.

The references of a report are a table from the raw string to its target, without offsets: an id `<area>/<slug>` of a
task (open, or finished in the Backlog) or of another report, a relative link address to a report or a file of the vault
(resolved relative to the report; percent escapes like `%20` read), and `repo@sha` (7 to 40 hex digits, not followed by
more of a word or by a dot and more of a word: a mail address is none, a commit at the end of a sentence is one). A link address in angle brackets may hold blanks (`[x](<a b.md>)`); nothing hidden of the vault (a part of the path that starts with a dot) is a reference. Only what exists is listed; a typo, a file that is gone, a path that
leaves the vault (also through a link) and a web address stay text.

A rule id (`ABC-12`: capital letters, a dash, a number, as a whole word) is a reference when the rules-vault has it
once: `<rules-vault>/rulesets/<ruleset>/_rules/<FAMILY>/<ID>.md`, the file in exactly that spelling, no link and no
hidden ruleset. The rules-vault is the setting `reports.rules_vault`, else `$RULES_VAULT`; without either a rule id
stays text and nothing fails (the web variant has none). An id two rulesets have leads nowhere: the reader could not
know which is meant. `tasks.rule` reads one rule (title, severity, text); the engine does not start the `rules` CLI.

### Learning paths (`ROADMAP/paths/`)

A learning path organises knowledge where a plan organises work: `<area>/ROADMAP/paths/<slug>.md` (the folder form
`paths/<slug>/<slug>.md` once something was attached) with the frontmatter of a plan file without stages (`title`,
`status`, `areas`, `target`, `links`, `project`, `plan`, `phase`; `phase_order` and `gate` are `path-no-stages`) and a tree of
learning points in `## Lernpunkte` (or `## Learning points`). `tasks_nvim.plans` reads and writes it (`kind = "path"`),
`tasks_nvim.paths` lists, makes, changes and finishes them; the id shares the namespace of the area.

A path may be part of a plan (`tasks_nvim.path_plan`): `plan: <area>/<plan>` names it, `phase:` the stage there (without a
plan: the stage in its project). `plan:` and `project:` may stand together. The path is no task of the plan: `plan --plan=<id>`
shows it on a line of its own ("Learning: 2 paths, 40 %"), names an open path of an earlier stage than the work as a hint,
and closing the plan names the paths that stay open. Nothing waits for them. `check`: `path-plan-unknown`,
`path-phase-unknown`, `path-phase-without-plan` (errors), `path-plan-done` (a hint).

```markdown
## Lernpunkte

- [ ] Lua lernen {#lua}
  - [x] [Reference Manual](https://www.lua.org/manual/5.4/)
    > Note: the precedence of `..` and `^`.
  - [~] [Programming in Lua](https://www.lua.org/pil/) – Grund: only chapter 1 was needed
  - [ ] C-Compiler erlernen → learning/c-compiler {#cc}
  - [-] Lua-JIT internals – Grund: not needed for the goal
```

`[ ]` open, `[x]` learned, `[~]` seen and `[-]` dropped (both with a reason, `– Grund:` or `Reason:`), `[!]` blocked.
A node with children has no mark of its own: it is closed when all its leaves are, and shown as learned (all
learned), open (none closed) or partial. Progress is counted apart: learned, seen, dropped, open (blocked ones among
the open and once more as blocked). `{#key}` names a node, `→ <id>` the task it was promoted to (an arrow is a
reference only when an id `<area>/<slug>` follows it and nothing but `{xp=…}`, `{#…}` or the reason after that; any
other arrow, `Test rot → grün`, is text), a `> ` line below it
is its note, `![](assets/...)` an image (only below the path's `assets/`). `tasks_nvim.lernbaum` reads the tree and
writes it back byte for byte (only a node changed by `set_state` is written anew); `paths.point` changes one point
on disk under the file's lock. A path is finished by hand with `paths.close`, like a plan: moved to
`Backlog/FEATURES/` with `closed_kind: path`.

`check` reports the file's faults as errors (`path-...`, `path-id-taken`) and the tree's as warnings, never refusing a
write: `path-reason-missing`, `path-duplicate-key`, `path-bad-key`, `path-bad-mark`,
`path-image-outside`, `path-arrow-dangling` (an arrow to no task), `path-image-missing`, `path-cycle` (promotions
that run in a circle over the `## Lernpunkte` of the tasks they name) and `path-link-missing` (a relative link, to a
book or file next to the vault say, that leads to nothing; the same exceptions as `link-missing`, and the images and
badges the two findings above already cover; a link into a neighbour repo that is not checked out here is the hint
`link-repo-absent`, one per repo, not a warning per link). An arrow before a word that has the form of an id but is none
(`→ tasks/Großschreibung`) is a hint, `path-bad-arrow`: the arrow is read as text. `path-stray-line` (a warning, also
for the `## Lernpunkte` of a task) names a line of the section that is no point, no `> ` note below one and not empty,
with the `{xp=…}` / `{#…}` on it: the tree skips it, so a point whose link label broke across two lines loses its
second half without it. Not stray: HTML comments, headings `###` and deeper, fenced code, and the paragraph
`Fehlt im Bestand: …` (LP-11) up to its blank line.

#### Exercise blocks

A point that is an exercise (`Üben: …`, `Übung: …`, `Aufgabe: …`, `Mini-Projekt …`, `Projekt: …`) is a title; the task
behind it is its note, four labelled parts of the `> ` lines (`tasks_nvim.exercise`; the format is
`ALL/Lernpunkt-Aufgabenblock-Format-2026-11-23.md` of the tasks-vault):

```markdown
  - [ ] Üben: Verzeichnis anzeigen {xp=10} {#u1}
    > **Aufgabe:** What exactly to do: place, commands, inputs.
    > **Fertig, wenn:** How you can tell it worked.
    > **Nachweis:** What to enter when ticking it off.
    > **Ergebnis:** The learner's proof.
```

A part runs over several `> ` lines up to the next label. A point whose block names a `Nachweis` is learned only with
a non-empty `Ergebnis` (`LP-04`): `lernbaum.set_state(…, "learned")` refuses it, `lernbaum.set_result` writes the line
(the other parts stay byte for byte; the result is one line, a text that breaks a line is refused, so it can never add
a label of its own such as a second `Nachweis`), and `paths.point(id, ref, "learned", nil, { result = "…" })` writes the result and
ticks the point in one call. `seen`, `dropped`, `blocked` and a point without a block behave as before. `check` hints
`path-exercise-vague` (one line per path) for exercise points without a task text; it is a hint because paths converted
from old plans have hundreds. It hints `sources-checked-column-missing` (with the line) when the first table under
`## Quellen` has no column `Geprüft` (`LP-07`: a source nobody opened says "ungeprüft"); the learning template has it.

#### XP, levels and rewards (optional)

A little play for a path, never a duty: a path without XP and without `## Level` works in full. A leaf carries XP as
`{xp=N}` beside its key (a whole number from 0 to 100000, either order with `{#key}`); a promoted task carries its own
as `xp:` in the frontmatter (`tasks new --xp=`, `set xp=`; `promote` takes the point's XP along) and they win over
the point's. Learned counts in full, seen half (rounded down), dropped leaves the sum and the maximum (100 % stays
reachable), open and blocked give 0; a parent sums its children (an `{xp=…}` on a parent is the warning
`path-bad-xp`). `lernbaum.suggest_xp` proposes XP for a form from the effort (XS 10, S 25, M 50, L 100, XL 200, days
×50) or the depth of a point; nothing of it is stored.

```markdown
## Level

- [x] 50 XP · Badge assets/badges/stern.png · Belohnung: großes Eis kaufen
- [ ] 50 % · Fortgeschritten · Badge assets/badges/mond.svg · Belohnung: Kino
- [ ] Pfad fertig · Belohnung: ein Wochenende am See
```

One line per level, the parts apart by ` · ` (or ` | `): the threshold in XP or percent of the possible XP (a tree
without XP counts its points: learned 1, seen one half), then in any order `Badge <file>` (a picture below
`assets/badges/`, drawn as an image only), `Belohnung: <text>` (`Reward:`) and a name. `[x]` says the reward was
granted (`paths.set_reward(id, level, given)`, the op `path_reward`; only the mark changes). The whole section is written from a spec by `paths.set_levels(id, spec)` (`lernlevel.write`, the op `path_levels`, made for a form): the level lines are replaced in place, other text of the section stays, an empty spec removes them. `Pfad fertig` (`Path
done`) is the line for the whole path, reached when every point is closed. `tasks_nvim.lernlevel` reads the section
and evaluates it: the level is the run of levels reached from level 1 on, `next` names the first one not reached with
the XP (or percent) missing, `open_rewards` the rewards reached but not granted. `check` reports `level-bad-line`,
`level-bad-mark`, `level-order` (thresholds that do not rise), `level-badge-outside`, `level-badge-missing`
(warnings), the hint `level-badge-same` (two or more levels show the same picture, also when SVG files differ in their
title or `aria-label` only) and, for a path with levels, the hint `xp-missing` (points without XP count nothing towards
them).

Many XP and rewards at once are written by `paths.set_xp(id, { points = { [key] = xp }, rewards = { ["1"] = text, done = text } })`
(the op `path_xp`): one write under the lock, all or nothing, `""` takes a value away. It makes no level and does not touch
a reward that is granted.

#### The questions of the self check

`## Selbstcheck` holds 8 to 12 questions: the numbered items or bullets at the left edge, each with the lines that belong
to it; what stands in a comment or a code block is none. `tasks_nvim.selfcheck` reads them, adds some below the last one
and takes some out again; `paths.set_questions(id, { add = … })` or `{ remove = … }` writes under the lock of the file (the
op `path_questions`). A question to add may be foreign text, an answer of a model: `selfcheck.clean` makes one line of it
that opens no section, list, code block or comment. A question that would not come back as it stands (longer, ticked, over
several lines, written by hand with a sign `clean` takes away) is not taken out: the call is refused and says so.

#### Hours and the schedule

A path with a fixed rhythm (weeks, sessions) keeps its sessions as points of the tree and its schedule made from them,
not twice. `{h=N}` or `{h=N-M}` on a point (beside `{xp=…}`, any order; whole hours or one decimal, up to 1000) are
the hours it is planned for, `{done_h=N}` the hours it took (`LP-10`); any node may carry them, nothing sums them up
the tree, a value that is no such number is `path-bad-hours`. A point whose label starts with `Nachweis:`, `Aufgabe:` or `Ergebnis:` (`Evidence:`, `Result:`) is evidence
(`tasks.learn_evidence`); `{for=t4}` or `{for=p3.5}` on it names the stage of the competence scale it proves (`t`
theory, `p` practice, 0 to 8 in halves), anything else there is `path-bad-for`. `tasks_nvim.path_schedule` makes the table of
`## Zeitplan` from the points with hours one level below a stage (or a stage itself): `Sitzung`, `Dauer` (planned,
and taken), `Ergebnis` (the first child `Nachweis:`, `Aufgabe:` or `Ergebnis:`), `Stand` (`offen`, `teilweise n/m`,
`erledigt`), and a row that sums the hours. `tasks path <id> --schedule --write` (`paths.write_schedule`) writes it
between `<!-- GENERATED:schedule start -->` and `<!-- GENERATED:schedule end -->`; the first time it takes the place
of the hand-kept table of the section. A path without hours has no schedule and no finding about it.

`due: 2027-01-05` in the head is the day the path is aimed at (`tasks_nvim.path_due`, capability `path_due`): the documents
say the days left and, from the open planned hours, the hours a week until then (`due_plan`), and whether the pace of the
last four weeks is enough (`due_outlook` of `tasks.learn_history`). A day that is none is `bad-date`.

#### The questions of the self check, one by one

`tasks_nvim.question_answers` writes down per question of `## Selbstcheck` whether it was known, one line per answer in
`_Telemetry/history/answers-YYYY-MM.jsonl` (`merge=union`, so two machines never collide; the later answer of a day
counts). The path file stays as it is. `selfcheck.key` names a question by its text, not its number; indented lines below
a question are its answer (`selfcheck.of_file`). Missed: again the next day. Known: after 1, 4 and then every 12 weeks. The
document is `tasks.learn_questions`, the operation `question_answer`; `path-rename` takes the answers along, `learn export`
does not. The folder made by an answer alone does not start the series of the figures (`history.exists`). A task with
`repeat: 1w,4w,12w` for the whole self check stays possible.

#### Optional subtrees

`{optional}` on a node (beside `{xp=N}` and `{#key}`, in any order; mostly the group of books, `LP-11`) makes it and
its subtree optional: those points count for nothing that says how far the path is: not for the progress, not for a
level in percent, not for `Pfad fertig`. Their XP still count for a level in XP once earned, so reading a book is
worth something without being a duty; nobody has to drop an unread book with a reason. `tree.progress` and
`tree.xp` hold the other points, `tree.optional` the optional ones. A node keeps the progress of its whole subtree
(`progress`) and, apart, what its state is made of (`counted`): a parent with points that are not optional is closed
(and learned) when those are, and `counted` leaves the optional ones out; a leaf, an optional node and a group of
optional points only count all they hold. The figures beside a parent are `counted`, in `:Tasks learn` and in the
documents (`progress` of a node, the optional part apart as `optional_progress`, capability `optional_node_progress`),
so "Kapitel 3" with two learned points and an open optional one reads learned, 2 of 2, not "1 offen". The rows
of `## Zeitplan`, the start of a routine after a point (`repeat_after`) and the planned hours of a point dropped in full
go by `counted` too. Not so the XP: `xp_progress` of a node still holds its whole subtree, optional XP too (the path's
`xp` and `optional.xp` keep them apart). `tasks path` prints them in a line `optional`
and marks a stage that is optional as a whole; `:Tasks learn` adds `optional n/m gelernt` to the heading.

```markdown
- [ ] Hintergrund aus der Literatur {optional} {#literatur}
  - [ ] [Ein Buch](../../Literatur/buch.pdf): das Kapitel zur Frage {xp=5} {#lit-buch}
```

#### Machine and safety marks

`{machine=private}`, `{machine=workstation}` and `{machine=wsl}` (several with a comma, `{machine=private,wsl}`) say on
which machine a point may be practised (`MASCHINE-01`: `workstation` is the Tricentis workstation, `private` the
other computer, `wsl` a shell in it); a point without the mark goes everywhere. The mark of a parent holds for its
subtree unless a child names its own. The private machine has WSL: a `wsl` point is for `private` too, a
`workstation` has no WSL, and `--machine=wsl` stays strict (only points that name `wsl`). An unknown word is the warning `path-bad-machine`. `{safety}` marks a point
where a mistake is dangerous (mains voltage, soldering, chemistry); it holds for the subtree. `check` gives the hint
(`path-safety-unmarked`, never a warning) when a point's text starts with `Sicherheit:` and neither it nor a parent carries `{safety}`;
the word elsewhere in a text (IT security) is left alone.

`tasks path <id>` prints every `{safety}` point first (`safety` lines, before `points`). `--machine=<private|workstation|wsl|env>`
(`env` reads `NVIM_MACHINE_ROLE`: empty or `default` is `private`) adds a line `machine <role> hidden N open here M`
and one `todo` line per open point that may be practised there (a point under `{safety}` carries `safety` and the text
of the parent, `under: ...`); points of other machines leave the `without-xp` lines. Progress, levels and `Pfad
fertig` stay as they are: a point that does not go here is closed with `[~]` and its reason (`LP-04`).

Without `--machine` the **text** output filters by the role in `NVIM_MACHINE_ROLE` as well (the `machine` line then ends with `from NVIM_MACHINE_ROLE; --machine=all shows every point`), so a reader never sees a point that does not go on this machine; `--machine=all` shows everything. A role that is no machine word filters nothing and says so in a `note` line. `--format=json` and `--schedule` stay whole unless `--machine` is given.

Closing (`learned`, `seen`) a point on or under `{safety}` needs the reader's ack on every way that writes it: the
operation `node_set` (`ack: true`; its inverse carries it), the command `tasks point <id> <key> --state=… --ack`, the
editor (`:Tasks learn` shows the text of the mark and asks "Gelesen" or "Abbrechen"), and `done` of a task promoted
from such a point (`--ack` / `ack: true`; without it the task is finished, the point stays as it was and the notes
say so). One check sits in `paths.point`, so no door skips it.

#### Promoting a learning point (`tasks_nvim.promote`)

`tasks promote <area>/<slug>#<key|n>` (Lua: `promote.promote(container, ref, opts)`) makes a task of a learning point
of a path or of a task's own `## Lernpunkte`:

- the task (`kind: task`, `category: [learning]`, `point: <container>#<key>`) is made in the container's area or
  `--area`, titled after the point's text without its Markdown (`--title`); its body names where it came from, copies
  the point's link and note, and holds the point's **subtree** in its own `## Lernpunkte`, dedented to the root;
- the point's text (its label without Markdown) is the task's summary line, the first line of the body;
- the tags of the container that hold for everything in it, `on-workstation` and `not-on-workstation`, go to the task
  (a path takes `tags:` with `path-new --tags=`); `--tags=a,b` adds more, `--after=id,id` and `--effort=` are taken as
  `new` takes them and judged before anything is written (also in a `--dry-run`); `--no-index` leaves the indexes;
- the point's line gets `→ <task id>`, the mark `[ ]` and a key when it had none; its note stays.

From then on the **task owns the point's state**. `done` writes it into the container: `learned` for no outcome or
`learned`, `[~]` for `seen` and `[-]` for `not-applicable` (the task's `outcome_reason` as the reason; the result names
it as `flow.point`). The rule of the parents is the tree's: a parent is closed when every leaf is, a promoted point
counts as one leaf. A task can promote its own points again (Lua lernen -> C-Compiler -> Sprache C). Finishing a task
whose `## Lernpunkte` still has open points is allowed (R3) and gives the note `finished with N open learning
point(s)`; `tick_all` ticks `## Plan` only, never the learning points. The way to `blocked` and back keeps the point in
step too: `set status=blocked` marks it `[!]`, a `set` out of `blocked` gives it `[ ]` again, and `reopen` of a finished
task gives it `[ ]` (its reason dropped; `[!]` for a reopen as `blocked`). A status change that keeps the point's
state (`open` -> `doing`) reads no container. In `tasks-ops/1` the container is one more id in `changed_ids`.

`--dry-run` names the task and the lines that would move; the result carries its `inverse`. `tasks unpromote
<area>/<slug>#<key>` takes it back while the task holds no work of its own (status `open`, no commits, no assets): the
task's tree as it is now goes back below the point, the arrow goes, the task file is removed. A task that was worked
on is taken back by hand. The removal happens under the task file's lock, and a file that was
written to while it was being taken back (an editor, which takes no lock) stays, with a `conflict`.

`check` (warnings): `promote-point-dangling` (`point:` names no open path or task, or no point there whose arrow names
the task), `promote-state-drift` (the mark of the point disagrees with the task: closed while the task is open, `[!]`
while it is not blocked or `[ ]` while it is, or not the state of its outcome when finished), `promote-cycle` (the `point:` of tasks lead back to one of them),
`task-arrow-dangling` (an arrow in the `## Lernpunkte` of an open learning task names a task that exists nowhere); a
`point:` that is not `<area>/<slug>#<key>` is the error `bad-point`. In the editor: `:Tasks promote` / `unpromote`
(the point under the cursor, or `<id>#<key>`) and the tree view `:Tasks learn` ([COMMANDS.md](COMMANDS.md)).

### Milestones (`ROADMAP/milestones/`)

A milestone is a fixed set of things to finish by a day: its own level beside plans and projects (decision
2026-11-21), not a project with a date. The file is `<area>/ROADMAP/milestones/<slug>.md` (or `<slug>/<slug>.md`);
the id `<area>/<slug>` shares the namespace of the area with tasks, plans, projects, paths and meetings. It never moves
to the Backlog: a reached milestone is an event with a date.

```markdown
---
title: "Release 1.0 der Handy-App"
status: doing            # planning, doing, parked, done
due: 2026-12-15          # the day aimed at
includes: [tasks-desktop/meetings-mobile, tasks-desktop/abnahme, Learning/livecompare]
close: auto              # auto (default): the engine reaches it; manual: milestone_set status=done
reached: 2026-12-12      # written by the engine
---

## Verlauf

- 2026-12-12 reached
```

- **Members** are ids of the same vault: tasks, plans, projects, learning paths, meetings. A member is done when it is
  finished (a task, plan, project or path in the Backlog; a meeting `done` or `cancelled`). No tags or filters: the
  scope is fixed, so the milestone is something to measure against.
- **Progress**: members done of all, and the units below them: a plan or project counts its tasks (open and finished;
  one without any counts as one), a task, a meeting and a path one each.
- **Reached**: every write that can finish a member (`tasks done`, `plan-close`, `project-close`, the operations of
  `tasks-ops/1`) runs `milestones.settle`: a milestone of `close: auto` whose members are all done gets
  `status: done`, `reached` and a line in `## Verlauf`. `close: manual` waits for `milestone_set` with `status: done`
  (refused while a member is open). A milestone without members is never reached; a parked one is left alone.
  A complete milestone of `close: auto` cannot be set back to `planning` or `doing` by hand (decision 2026-11-21:
  refused with `details.hint`); `close: manual` in the same patch keeps it open.
- **The end of a plan**: every plan that is finished (`tasks done` on its last task, `plan-close`, `plan_close`) gets a
  milestone of its own, `<area>/plan-<slug>` with the title of the plan and the plan as its only member. The same write
  reaches it, so the end of the plan stands on the timeline with its day (`milestone-reached <area>/plan-<slug>`). None
  is made when a milestone of the vault names the plan already, or when the plan says `milestone: none` (`tasks set
  <plan> milestone=none`). A plan that is opened again sets its milestone back to `doing`; the next close reaches the
  same file. Plans finished before this exist without one.
- **Opened again**: a member of a reached milestone that is open again (`reopen`) sets it back to `doing`; `reached`
  stays as its history and `## Verlauf` says which member. A member that exists nowhere holds a milestone open but
  never opens a reached one (that is a `check` error, not a silent change).
- **One vault**: an id of another vault is refused when written and an error in `check`; nothing is read there.
- `check`: `milestone-include-unknown`, `milestone-include-foreign`, `milestone-bad-include`, `milestone-nested`,
  `milestone-id-taken`, `milestone-bad-status`, `milestone-bad-close` (errors); `milestone-include-overlap` (a member
  already in it through a plan or project it names), `milestone-drift` (its status behind its members, e.g. after a
  hand edit), `milestone-overdue`, `milestone-empty` (warnings).
- Headless: `tasks milestone-new <area> "<title>" [--due= --includes=a/b,c/d --close=manual]`, `tasks milestones
  [<area>]`; `tasks done` says `milestone-reached <id>`.

### Folder tasks

A task is a file `tasks/<slug>.md` **or** a folder `tasks/<slug>/<slug>.md` (same name) that
may hold assets, by convention under `assets/`. Both forms live side by side; the id is
`<area>/<slug>` either way. Only `<slug>/<slug>.md` is the task; every other file in the
folder is an asset, never read as a task. `attach <id> <file>` copies a file to
`<slug>/assets/` (turning a plain task into a folder task first) and prints the Markdown link
(`![]()` for images); `folderize <id>` converts without an attachment. The file lies one
folder deeper then, so every relative link of its text (not `assets/`, not in code, see
`tasks_nvim.mdlinks`) gains a `../` and still names the same file; a failed `attach` puts the
file back with its text as it was. The same holds for plans, projects, paths, meetings and contacts. `done` moves the
whole folder to `Backlog/<bucket>/<date>_<slug>/<date>_<slug>.md` and puts it back when a
later step fails. `index` links `tasks/<slug>/<slug>.md`. Reasoning: concept section 12.

Relative links follow a file that moves (`tasks_nvim.relink`). `done`, `reopen`, `move_area` (`tasks move`),
`folderize` and an `attach` that makes the folder form rewrite the relative links of the files below `ROADMAP/`,
`MEETINGS/` and `CONTACTS/` of every area that named the moved file (or a file in its moved folder, an asset say), and the links of
the moved file itself, which sits in another folder now. A link is rewritten only when it would name another file
after the move; it is then written the shortest way, with its `#anchor` and a leading `./` kept. So `reopen` after
`done`, or `move_area` back, gives every text as it was: each is the other's inverse. The history below `Backlog/` is
not read on every move (it is most of a vault): `tasks relink [<area>] [--dry-run]` mends the dead links there and
anywhere else once. It rewrites a dead link to a `.md` file whose slug names exactly one file (`<slug>.md`, its
folder form, or `<date>_<slug>` in a Backlog; one in the area the link named wins over others), and a dead link of a
finished file that named a file from the folder it was open in (`../reports/x.md` written in `ROADMAP/tasks/`);
ambiguous and unresolved links are listed, never guessed. `relink = false` in the options of `done`, `reopen`,
`moves.move` and `folderize` leaves the links alone.

Which files link to the moved one says an index in the git folder of the checkout (`tasks_nvim.link_index`): each file is asked
for its times and read only when they changed. The first move in a checkout builds it and reads every file once; a vault without
git has no index and is read every time.

An asset name (`--name=`, else the file's own name; spaces become `-`) may use letters,
digits, `_`, `.`, `-` and non-ASCII; no separators, no `..`, no trailing dot, and no name
Windows treats as a device (`nul`, `con`, `aux`, `prn`, `com1`-`com9`, `lpt1`-`lpt9`, with or
without an extension): writing to `nul` "succeeds" and stores nothing. The same names are
never generated as a slug (`new "Nul"` gives `nul-task`) and are refused as `--slug=`. An
existing asset is never replaced. A failed `attach` leaves the task as it was: the folder
conversion it started is undone (and said so in the error when that fails too). The editor
command gets the file argument already resolved by the composer (`~`, `$VAR`, `%VAR%`) and
never expands it a second time: `report[1].pdf` is that file, not `report1.pdf`, and a backtick
in a name never reaches a shell.

### `done` (rule R6)

`status: done`, `done_in`, `commits` (when given: every commit made for the task, `repo@sha` each, added to the
task's own list), `updated`; the file moves to `Backlog/FEATURES/`
(`feature`, `idea`, `research`) or `Backlog/TASKS/` (`task`, `bug`, and tasks
without a kind) as `YYYY-MM-DD_<slug>.md`; the row goes on top of that
section of `Backlog/README.md` (count recomputed, `_noch leer_` replaced by a
table, line endings kept); the area index is regenerated.

Failure safety: the finished copy, the README and the index are snapshotted with
`lib.nvim.checkpoint` first and restored byte-exact when any step fails. The task file
itself is deliberately not part of the snapshot (a restore would overwrite whatever was
written to it since): it is checked once more right before it is removed or moved -- when
it changed since `done` read it (the editor saved, another run), `done` stops with
`changed while it was being finished` and changes nothing -- and put back by hand only if
`done` already removed it. A folder task moves with a plain rename and is moved back by
hand-written steps (original file name and text first, the finished copy dropped only after
that); what cannot be undone is named in the error as `rollback incomplete: <path> (...)`,
never left silent.
Re-running a finished task answers `already` and changes nothing; if an earlier
run died after creating the Backlog file but before deleting the old one, the
next run completes it. A target that exists with different content, or a
finished task with the same id under another date, is refused.

#### How it ended (`outcome`)

`done` stays the only finished status. Beside it, `outcome` says how the task ended:

| `outcome` | Meaning | `outcome_reason` |
| --- | --- | --- |
| (none) | done as meant: every task finished before outcomes existed | -- |
| `learned` | done as meant, said out loud (a learning task that was learned) | optional |
| `seen` | looked at, not done ("I looked at it, but X keeps me from it") | required |
| `not-applicable` | does not apply | required |

`tasks done <id> --outcome=seen --reason="..."` (Lua: `mutate.done(id, { outcome, outcome_reason })`) writes both
keys into the finished copy. `seen` and `not-applicable` without a reason are refused, unless the task carries an
`outcome_reason` already; a blank reason is no reason. `--reason` alone completes the outcome the task names. A
finish that names neither writes neither, byte for byte as before. The outcome may be noted on an open task in
advance (`set outcome=seen`, `new --outcome=`); `check` then gives the hint `outcome-on-open-task`.

The Backlog row names it after the date (`(2026-11-19, seen: no Mac)`), `list --done` shows it on the status
(`done:seen`) and filters with `--outcome=learned,seen,not-applicable|none` (`none`: no outcome written).
`done_preview` and the result of `done` carry `outcome` and `outcome_reason`. The next round of a routine starts
without them. The contract (`tasks.finished`, `donepreview`) does not carry the fields yet.

<a id="model"></a>

#### Which model suits (`model`)

`model: sonnet` (optional) recommends a model **family** for the work, never a version: `fable`, `opus`, `sonnet`, `haiku`,
`gpt`, `gemini` or `local`. It is stored lower case. Any other single word (letters, digits, `.`, `_`, `:`, `-`; at most 64)
is accepted and kept, and `check` names it as a hint (`unknown-model`), so a new family needs no new engine. `new --model=`,
`set <id> model=` (an empty value removes it) and the write door refuse what is no word (spaces, a list) and the word
`none`, which the filters use. In a file such a value is only the hint `bad-model`: the task stays readable and counts as
one without a recommendation.

It is a hint only: no claim, `done`, finding of severity warning or order depends on it, a task without the field shows
nothing and no document gets the key, and the engine never guesses one.

The two filters differ on purpose:

| Call | Keeps |
| --- | --- |
| `list --model=opus,none` (contract `list`, `model`: a list) | exactly the named families; `none`: the tasks without the field |
| `next --model=sonnet` (contract `next`, `model`: one word) | the tasks recommended for that family **or** without a recommendation; `none`: only those without |

`list` answers "which tasks are meant for opus", `next` answers "what may I, a sonnet, start now".

<a id="machines"></a>

#### On which machine (`worked_on`, `finished_on`)

`done` writes two facts, as one machine may finish what another one worked on:

| Key | Meaning | Where it comes from |
| --- | --- | --- |
| `worked_on` | the machines the work ran on, oldest first | the claim: its `on`, else its `host`, and the machines of the claims it went on from, also of one that has run out; without a claim nothing: nobody knows it |
| `finished_on` | the machine `done` ran on | this machine |

`--worked-on=a,b` and `--finished-on=name` say it by hand, `set <id> worked_on=[a,b] finished_on=name` later, also on a
finished task. A task that goes on elsewhere keeps its machines while the claim is renewed or taken over;
`unclaim --worked` writes them into the task when it is given back, and gives nothing back when there is no open file to write
into. A claim of another machine is known as this one last saw it; an older tasks.nvim that renews a claim drops the machines
it went on from. `reopen` takes `finished_on` away and leaves
`worked_on`, also when `done` wrote it from the claim: the work ran there. The next round of a routine starts with neither.

A machine is a name: `$TASKS_MACHINE` when it holds one, else the host name (a value that is no
name, like `none`, is said by `claim`, `done`, `unclaim` and `machines`). It is never an address: an IP address is refused, and of
`ohana.example.ts.net` only `ohana` is kept. Upper and lower case make no other machine. The host of a page without a host name
(the web variant) writes only what the claim says.

A finished task counts for every machine of its `worked_on`; without any, for its `finished_on`; without both, it belongs to an
unknown machine (`none`). `list --done --machine=a,none`, `activity --machine=a` and `tasks machines` follow this rule, as do
`finished`, `activity` and `machines` of the contract. A task made belongs to no machine: the balance of `activity` stays that
of all.

`checked_on` says on which machines the commits of a task (`commits`) were checked. It is never written into a task: the
contract reads the run history of testing.nvim (`$TESTING_METRICS_FILE`, else `testing/metrics.jsonl` under the user's data
folder, and the `metrics.1.jsonl` it was cut to) on the machine of the engine. A `testing ci commit` run, quick or full,
counts when it came to a judgement (clean, known-red, flaky, regression); the name is the pool id of a run with `--on`,
else the host name. A commit rebased after its check has another id and is not found, and what testing.nvim has cut away
is gone: without a matching line the field is absent. The history is looked at once a second at most. A new machine is part
of the revision (`rev`) of the next document that is built; a reader that only watches the vault for changes shows it after
the next change there.

<a id="next-machine"></a>

#### The next tasks for a machine (`next --machine`)

`tasks next --machine=<id>` lists the ready tasks one of your machines may have and that suit it (eight, `--n=` for another
number; the queue `cdx`, unless `--actor=` says another), in the order of `next`. What each machine may have you write
into a file of your own, outside the vault: `$TASKS_MACHINES_FILE`, else `$XDG_CONFIG_HOME/tasks/machines.json`, else
`~/.config/tasks/machines.json` (`%USERPROFILE%` on Windows). Without `--machine` the file is not read and `next` answers as ever.

```json
{
  "version": 1,
  "public_areas": ["*.nvim", "app-one"],
  "private_areas": ["diary.nvim"],
  "machines": [
    { "id": "box1", "label": "Old Linux box", "names": ["old-box"], "role": "private", "systems": ["linux"],
      "not_areas": ["big.nvim"], "max_effort": "M", "models": ["opus", "sonnet"] }
  ]
}
```

| Key | Meaning | Without it |
| --- | --- | --- |
| `id` | the id of the machine in `testing machines` | refused |
| `label`, `names` | the name shown; the host names, as claims and `worked_on` write them (never an address) | the id; none |
| `role` | `workstation` or `private`: decides about the tags `on-workstation` and `not-on-workstation` | refused |
| `systems` | `windows`, `linux`, `macos`; Windows with WSL has two | refused |
| `private` | it may have tasks of private areas | `false` |
| `vault` | it has the vault and takes its tasks itself (a note for you, nothing depends on it) | `false` |
| `areas`, `not_areas` | the areas it may have and may never have, with `*` and `?` | all; none |
| `max_effort` | the biggest task; one without an effort is not offered then | no limit |
| `models` | the model families that run there; a task without a `model` suits all | all |

- **An area is private unless `public_areas` names it**, also a new one and `ALL`. `private_areas` takes areas out of a pattern again.
- **The file is refused as a whole** when anything in it is wrong (an unknown key, a name that is there twice): a misspelt
  `not_areas` must not allow what it was written to forbid. A pattern that forbids something and matches no area is a warning.
- `--machine=here` is this machine, found by its `names`; a host name works like the id.
- A task says what it needs with the tags `needs-windows`, `needs-linux`, `needs-macos` (several: all of them). The tags
  `windows`, `linux`, `macos` say what a task is about and count for nothing here. The answer says once how many of the
  offered tasks name no system (`no-system: ...`).
- Claimed tasks are left out, your own too, and so is what is `doing`. Two machines may be offered the same task: claim what
  you hand out (`tasks claim <id> --on=<machine>`).
- `--why` names every open task that is not offered with one reason, the first that holds: `private_area`, `area`,
  `workstation_only`, `not_on_workstation`, `system`, `actor`, `parked`, `blocked`, `decision`, `claimed`, `doing`, `later`,
  `effort`, `effort_unknown`, `model`, `excluded` (by `--not-category`, `--no-tag` or `--model`). Without it: how many per reason.

**A list to send: `--format=list`.** Markdown for a machine without the vault: id, title, effort, model and summary of each
task, no body, no link. Nothing private is in it, whatever the machine may have: no task of a private area, none whose title
or slug names a private area, a machine by its host name, an IPv4 address or a local path (a drive letter,
a UNC share, `/home/`, `/Users/`; `private_text`), no summary that does. Such
names are looked for in any case and spelling, so an area called like a common word costs harmless tasks until it is public.
What was left out is said on stderr only, and `--why` is refused here.

The file has a schema, `schemas/tasks-machines/1`, with an `example.json`.

#### The CI state of the commits (`ci`)

`commits` names what was pushed for a task, not whether the CI of those commits passed. The optional key `ci` says it:
`pending` (pushed, no verdict yet: the hosted CI still runs or waits for a runner), `green` (the CI passed on every
system) or `red` (it failed). No `ci` reads as "not known", as for every task finished before the key existed.

`tasks done <id> --commits=... --ci=pending` writes it with the finish (an agent finishes so as long as the CI has not
answered); without `--ci` the task's own `ci` stays as it is. The verdict follows later with `tasks set <id> ci=green`
(or `red`, or `ci=` to take it away): `ci` is bookkeeping like `remind`, so `set` changes it on the finished task in
`Backlog/` too, without touching `updated` (`mutate.BOOKKEEPING`). `list --done` shows it on the status (`done ci=red`,
`done:seen ci=green`) and filters with `--ci=pending,green,red|none`: `tasks list --done --ci=pending,red` lists what
still waits for a verdict or is red. `show` prints `ci:`. The next round of a routine starts without it. `check` refuses
another word (`unknown-ci`). The contract carries it on task entries and on `tasks.finished` (capability `ci`); the
write door's `done` takes `ci`, its `set` takes `ci` in the patch.

### The marker file `tasks-vault.json`

An optional file in the vault root marks a folder as a tasks vault. Without it every folder works as before; with it the
vault carries its layout version and a few defaults, and travels with the clone (it is data of the vault, not of a machine):

```json
{
  "ci": { "strict": false },
  "extra_areas": ["ALL"],
  "kind": "tasks.vault",
  "lang": "de",
  "layout_version": 1,
  "plugin": "tasks.nvim",
  "schema": 1
}
```

`schema`, `plugin`, `kind` and `layout_version` are required, the rest is optional (`schemas/tasks-vault/1`, with
`example.json`; `contract/check.mjs` holds the same rules against it). What the engine takes from it:

- `extra_areas` are areas like those of `setup({ extra_areas })` and `$TASKS_EXTRA_AREAS`; the three are **merged**, a name once.
- `lang` is the language of the body of a new task when the caller names none (`new --lang`, `lang =` win).
- `ci.strict` makes `tasks ci` fail on warnings as `--strict` does (the flag cannot switch it off). `trust_vault_lint` is **no key**: code from a
  synced vault runs only with an explicit trust (`setup({ ci })`, `--trust-vault-lint`, `$TASKS_TRUST_VAULT_LINT`).

The file is foreign data in a synced folder, so it is read **fail closed**: an unknown key (at any level), a `schema` or
`layout_version` newer than the engine knows, a foreign `plugin`, a bad area name, a file over 64 KiB, a link (symbolic
link, junction) or text that is not JSON (a merge conflict) makes the whole vault unusable. Every call answers
`tasks-vault.json: <reason>` (`vault.root` returns it; in the contract it is `invalid_argument` with that message), and the
message names the key or the version, never a path. `hello` is the one call that still answers: its `marker` says
`present` and `layout_version` or the `problem`. A vault that has **no** file is told once by `check`
(`vault-marker-missing`, a warning), one with an older layout version too (`vault-marker-outdated`); `:checkhealth` shows the state.

The engine writes the file once: `:TasksVault create` and `init-vault` make it for a new vault (`--lang` is its `lang`), never over a
file that is there (also not a refused one). Nobody else writes it: a person edits it like a task file.

- `TEMPLATES/task.md` of the vault is the body of a new task (`new` without `--body`), `TEMPLATES/task-<kind>.md` for
  that kind first; only with the marker file; the frontmatter of the template is dropped, `{title}` and `{date}` are replaced,
  an empty, linked or over 20000 characters template is not used.

### Findings of `check`

| Code | Meaning |
|---|---|
| `frontmatter-missing`, `frontmatter-invalid`, `title-missing`, `status-missing`, `field-type`, `unreadable` | the file cannot be read as a task |
| `symlink-task` (error) | the task file is a symbolic link or a junction: it is not read (the vault must not point outside itself); the task is invalid and has no `etag` |
| `sync-conflict` (error) | the file is the conflict copy a sync service made of another one: it is no task (nor plan, meeting, report, ...). The finding names the original, and says whether the text is the same or the original is gone. Nothing merges or deletes a copy |
| `file-damaged` (error) | a Markdown file of the area holds NUL bytes, as a half-written one does: it stays listed but is not changed until it is restored (a generated `TASKS.md` is written anew by the next `index` or `set`) |
| `file-online-only` (error) | a sync service holds the task file only online: it is not read (that would download it) nor written, and the index of the area is not rewritten without it |
| `sync-git` (warning) | the Git folder of the vault lies in the folder of a sync service (whole-vault runs only) |
| `unknown-status`, `unknown-kind`, `unknown-category`, `unknown-severity`, `bad-prio`, `bad-effort`, `bad-value`, `bad-actor`, `bad-date`, `bad-link`, `bad-code` | a field has a value outside its enum / format (`bad-link`: a `links` entry that is no `http://` / `https://` address; `bad-code`: a `code` place that breaks a rule of `tasks_nvim.code_places`, or more than 50) |
| `start-after-due` | the `start` date is later than the `due` date |
| `bad-time` | `remind_at` is not a time of day (`HH:MM`, 00:00 to 23:59) |
| `bad-email` | a `remind_to` entry is not an e-mail address, or the list names more than 10 |
| `remind-to-without-remind` (warning) | `remind_to` on a task without a `remind` day: nobody is reminded until a day is set |
| `remind-at-without-remind` (warning) | `remind_at` on a task without a `remind` day: it says nothing until a day is set (`set remind=` takes the time away with the day) |
| `ref-unknown` (warning) | a `refs:` entry of an open task that names an id of the vault (`<area>/<name>` of a known area, the name without a file extension) and names nothing there: no task (open or finished), plan, project, path, milestone, meeting or report. A path of the same shape (`docs/x.md`, `lua/x`, `<area>/README.md`) is no id and stays a path; `--stale=refs` does not look for an id as a file (`staleness.is_vault_id`) |
| `effort-without-plan` (warning) | an open task that is not `parked` is bigger than L (`XL`, or more than `3d`) and has no `plan:`; it belongs in a plan, nothing is converted |
| `empty-template-body` (warning) | an open task in `ROADMAP/tasks/` still holds one of the template comments `tasks new` writes into an empty section (`model.TEMPLATE_PLACEHOLDERS`, on a line of its own, outside a code block): write the section or delete the comment. `Backlog/` is left out. `tasks check` and `tasks ci` add one line with the count per area (`check.count_line`) |
| `overdue` (warning) | an open task that is not `parked` has a `due` date before today (`tasks.check` takes the day from the request, so a golden stays the same all year). It changes with the calendar, not with a commit: under `tasks ci --strict` (warnings fail) a task turns the run red on the day after its `due` |
| `blocked-by-cycle` (error) | the hard edges form a circle; one finding per cycle, the members named (a task that blocks only itself is `blocked-by-self`) |
| `doing-while-blocked`, `blocked-without-blocker`, `blocker-freed`, `blocked-by-parked` (warnings) | the status runs behind what the blockers say; each is a warning because a status may trail the facts for a moment, a cycle may not. `blocked-by-parked` leaves out a task that is `parked` itself (a chain shelved on purpose, e.g. with the same `waits_for`) |
| `actor-cdx-waits-on-me` (warning) | a task written `actor: cdx` waits on an open task that only you can do (`model.actor` = `me`) |
| `ui-tag-without-ux` (warning) | an open task has a UI tag (`ui`, `ui-kit`, `webui`, `page`, `overlays`, `dashboard`; `check.UI_TAGS`) but not the category `ux`: the category is the one source for "touches the surface", a tag only says which part |
| `ui-word-without-ux` (hint) | a word of `check.UI_WORDS` (Fenster, Knopf, Button, Dialog, Ansicht, Oberfläche, UI, view, window; German nouns also at the end of a compound) is in the title of an open task with neither the category `ux` nor a UI tag. A hint is never an error or a warning: it is in `result.hints`, shown by `:Tasks index --check` and the CLI `check` as `info`, and not in the document `tasks.check`. `setup({ check = { ui_words_off = { "<vault name or folder>" } } })` switches it off for a vault |
| `severity-without-bug-or-security` (warning) | `severity` on a task that is neither `kind: bug` nor in the bug / security category |
| `unknown-ci` (error) | `ci` is none of `pending`, `green`, `red` |
| `invalid-waits-for` (error) | `waits_for` is not one key: a lower-case word of a-z, 0-9 and `-`, at most 40 characters, not `none` |
| `waits-for-without-parked` (warning) | `waits_for` on a task that is not `parked`: only a parked task waits (the engine drops the key when the status leaves `parked`; this is a file edited by hand) |
| `unknown-outcome` (error) | `outcome` is none of `learned`, `seen`, `not-applicable` |
| `actor-missing` (hint) | an open, blocked or decision task with no `actor` (a parked one waits on purpose). Writing no `actor` stays allowed (`TASKS-09`), so it is a hint in `result.hints`, never a warning; `tasks check` and `tasks ci` add one line with the count per area (`check.count_line(res.hints, "actor-missing")`), and `tasks ci` and `:Tasks index --check` show only that line, not one line per task. `tasks list --actor=none` lists them |
| `effort-missing`, `value-missing` (hints) | an open, blocked or decision task with no `effort` or no `value`; one hint per field, shown and counted per area like `actor-missing` (`check.COUNTED_HINTS`). A missing `prio` is never named (`TASKS-09`) |
| `acceptance-all-ticked` (hint) | a task that is neither done nor `parked` whose section `## Akzeptanz` / `## Acceptance` has points and all of them are ticked: it was finished and never closed, or a point is missing. A point marked `(dropped)`, `(entfällt)` or `(n/a)` does not count, a box with another mark (`[~]`) is open (`steps.acceptance`). Hint like `ui-word-without-ux`: in `result.hints`, never a warning |
| `summary-missing` (hint) | an open task whose summary stays empty: no `summary:` and no line of real text in the body (an image line, a comment, a heading or a checklist is none), so its index cell is an en dash. Hint like `ui-word-without-ux`: in `result.hints`, never a warning |
| `title-near-duplicate` (hint) | two open tasks of one area whose titles say nearly the same thing (`tasks_nvim.near_dup`): the words of the title, folded like a slug and without filler words, or the words of the slug have a Jaccard index of at least 0.6 with at least 3 shared words; the slug counts because it holds the head of a title. A series is none: word lists of one length with one or two words swapped in place (`nightly-kanal-…` / `stable-kanal-…`, `review-phase-2` / `-3`); a word put in or taken out never makes a series. The hint sits on the newer task (by `created`) and names the older; finished tasks and other areas are left out. `tasks new` warns with the same test. Hint like `ui-word-without-ux` |
| `code-place-stale` (hint) | a place of `code:` of an open task that the docmap map of its repo does not name: the map `<base>/<repo>/docs/map/module_map.json` lies there (the first folder holding the repos, as `--stale=refs` finds them) and names neither the node (`nodes[].id`) nor, with `#<name>`, the function (`nodes[].functions[].name`). Fail-open: a repo without a map, a map that cannot be read and the root of a repo say nothing. Each map is read once per run. Hint like `ui-word-without-ux` |
| `outcome-without-reason`, `outcome-on-open-task` (hints) | an open or finished task with `outcome: seen` / `not-applicable` and no `outcome_reason`; an outcome on an open task (allowed: a note made in advance, `done` writes it for real). Hints like `ui-word-without-ux`: in `result.hints`, never a warning |
| `slug` | filename is not a kebab-case ASCII slug, or the file lies in a subfolder of `tasks/` other than `<slug>/<slug>.md` |
| `slug-conflict` | the same slug exists as a file and as a folder task |
| `asset-dangling` (warning) | a folder task links `assets/<file>` that is not there |
| `link-missing` (warning) | a relative Markdown link or image of an open task leads to no file (with its line); not checked: links in code, `http(s):`, `mailto:` and other schemes, `#anchor`, and a folder task's `assets/` links (`asset-dangling`) |
| `link-repo-absent` (hint) | links of the files above and of learning paths (`path-link-missing`) lead out of the vault into a folder that is not there at all: the first folder outside the vault they name, a neighbour repo (`../Literatur`) not checked out on this machine. They are no warnings; one hint per folder counts them, "repo ../Literatur is not checked out: n link(s) in m file(s) unchecked (line N: the first in this file)", on the first file (by path). The folder is named from the vault, never as a path of the machine. When the folder is there and only the file is missing, it stays `link-missing` / `path-link-missing`. A hint never fails `tasks ci`, not even with `--strict` |
| `plan-link-missing`, `project-link-missing`, `meeting-link-missing` (warnings) | the same for a plan, project or meeting file, with its line; the `cover` and `icon` asset it names are left to `cover-missing` / `icon-missing` (`meeting-image-missing`, `meeting-icon-missing`). A block indented by four spaces counts as text, not code: in the vault such lines are the continuation of a list item and hold real links |
| `asset-unused` (warning) | a folder task has an image in `assets/` that its text never mentions |
| `view-invalid` (warning) | a file of a saved view (`<area>/ROADMAP/views/*.md`) is no view: a field or value the engine does not have, no frontmatter, a symbolic link, or a folder of views that leads out of the vault (the reason is in the message; `tasks.views` lists it under `problems`) |
| `index-stale`, `index-error` | `ROADMAP/TASKS.md` is missing, outdated or left over / could not be checked |
| `bad-blocked-by`, `blocked-by-self`, `blocked-by-dangling` | the blocker is malformed, the task itself, or exists nowhere |
| `blocked-by-done` (warning) | the blocker is already finished |
| `wikilink-dangling`, `wikilink-ambiguous` | a bare `[[slug]]` in `blocked_by`, `after` or `plan` (or a plan file's `target`) names no task or plan, or one in several areas (the candidates are named); a wikilink that names one id is checked as that id with the codes of the field |
| `done-in-roadmap` | `status: done` in `ROADMAP/tasks/` |
| `open-in-backlog` | a task file in `Backlog/` whose status is not `done` |
| `duplicate-id` | an open and a finished task share an id |
| `frontmatter-warning` (warning) | a frontmatter line was kept but not understood |
| `area-groups-invalid` (error) | `<vault>/area-groups.json` cannot be read or parsed, or one of its groups (or one of `setup({ area_groups })`) is malformed; whole-vault runs only, area `""` |
| `claim-expired`, `claim-orphan`, `doing-unclaimed` (warnings) | a claim that ran out, a claim file of a task that is not open, a `doing` task nobody claimed for seven days. See [Claims](#claims) |
| `bad-repeat` (error), `repeat-without-due`, `repeat-from-without-repeat`, `repeat-after-without-repeat`, `repeat-step-without-ladder`, `repeat-after-unknown`, `repeat-after-missed` (warnings) | `repeat` is neither an interval nor a ladder (or `repeat_from` is neither `done` nor `due`, `repeat_step` is past the ladder, `repeat_after` is no reference); a routine with no `due` date that waits for nothing; `repeat_from` / `repeat_after` on a task that is no routine, `repeat_step` without a ladder; `repeat_after` names nothing, or names something finished while the routine has no `due`. See [Routines](#routines-repeat) |
| `vault-marker-missing`, `vault-marker-outdated` (warnings) | the vault has no `tasks-vault.json`, or it names an older layout version than this engine writes; vault-wide, so the finding has `area: ""` and `file: tasks-vault.json` and a check of one area leaves it out |
| `area-groups-config` (warning) | a group of `setup({ area_groups })` is malformed (the file is fine; a `setup()` group that replaces one of the file by name is no finding) |
| `area-group-shadowed`, `area-group-empty`, `area-group-unknown-member`, `area-group-nested` (warnings) | an area group has the name of an area (the area wins), matches no area, names an exact area that does not exist, or names another group (groups do not nest); whole-vault runs only |
| `title-comment` (warning) | the title has a trailing YAML comment: ` #` starts a comment, so `title: Fix bug #12` reads `Fix bug`; quote the title (`title: "Fix bug #12"`) when the `#` belongs to it. `new` and `set` quote automatically; only hand-written files are affected |

Only `error` findings make a run fail.

### `--stale=refs` -- tasks whose referenced files changed

`--stale=<days>` looks only at `updated`. `--stale=refs` (or `--stale-refs`) asks the
other question: a task with `refs: [lua/ai/config/init.lua, docs/a.md]` is stale when one of
those files changed on a **later day** than the task's `updated` (else `created`), so the task
needs a fresh read. The two combine (both must hold). The output names which file changed:
`list` appends `changed: lua/a.lua (2026-10-01, git)`, the editor listing puts the files under
the heading, and the dashboard shows the chip `[stale: refs]` (toggle it with `f` > `stale-refs`).

How a ref is read:

| Ref | Handling |
|---|---|
| `lua/a.lua`, `docs/x.md`, `lua\a.lua`, `dir/` | a path: backslashes become `/`, a trailing `:42` or `#anchor` is dropped |
| `lib.nvim@803de65`, `https://...`, `filetree.nvim:cheatsheet-paged` | skipped (a commit, a URL, an anchor: nothing on disk to date) |
| `\\server\share\x`, `//server/share/x`, `\\?\C:\x`, `\\.\pipe\x` | skipped: a network or device path. A stat on it makes Windows connect to a host the task's author chose (SMB, NTLM credentials, a long wait) |
| `/etc/hosts`, `C:/Users/x/.ssh/id_rsa` | an absolute path is looked up only inside the places below the engine was told to look in (the folders that hold the repos, the nvim config, the vault, `extra_bases`), after its `..` are resolved; anywhere else it is "found nowhere" |
| a task id like `ui.nvim/some-slug` | found as no path, so it is only counted as "found nowhere" |

A path is looked for, in order, in: the repo named like the task's area (`<repos>/<area>`, where
`<repos>` is the folder above the vault's checkout, `$REPOS_DIR` and `$REPOS_DIR/repos`), the nvim
config (`$NVIM_CONFIG_DIR`, optional), the vault, and the folder above the vault. The first place where it
exists wins. A file is dated by the commit date of the last commit touching it (a directory: the
newest file in it); a file git does not know (untracked, or a base that is no repository) uses its
mtime. Uncommitted edits are not seen.

Cost: one `git log` per repo and 100 paths, never one per task; a file is looked up once however
many tasks name it; at most `staleness.MAX_REFS` (1000) distinct files are checked per run (the
rest is reported). All git calls of a run share a time budget (`staleness.budget_ms` of `setup()`, 30 s):
once it is used up the remaining files are dated by their mtime. In the editor (`:Tasks list`, the dashboard, `plan`, `estimate`, `quickwins`) the
check never makes Neovim wait: it runs in the background (`staleness.compute_async`, every git call a `vim.system`
callback), the dashboard first shows the list the last answer kept (before the first: every task the other filters
keep, `(checking refs ...)` in the title) and redraws when the answer comes; `--to=`/`--format=` deliver once it is
there. `:Tasks plan`, `:Tasks estimate` and `:Tasks quickwins` take the same way: every other criterion first, the
refs of what is left in the background, then the scope again with the dated refs; a newer command of the same name
cancels the delivery of the older one. The headless commands stay synchronous. A missing repo, file or git only
produces a note on stderr / a notification, never an error. Two semantics worth knowing: a task with neither
`updated` nor `created` has no date to compare with, so any dated change counts (the same way `--stale=<days>`
counts an undated task as stale); and when the check itself fails, `model.filter` keeps the tasks that carry refs
and marks them `unverified` (fail-open: an unreadable signal never hides work); a path git refuses costs only its own
date (the call is halved until that path stands alone). A ref with `..` that leaves its repo
(`../lib.nvim/lua/x.lua`) is dated from the folder the file really lives in. `model.filter` looks
up only the tasks the other criteria kept, so `--status=doing --stale=refs` checks far fewer refs
than `--stale=refs` alone. Against the real vault: about 600 files in ~3.5 s.

## CI gate -- `tasks ci` / `scripts/tasks-ci.lua`

```sh
nvim --headless -u NONE -l scripts/tasks-ci.lua --vault=<vault>
```

Three steps, exit `0` only when all pass (`1` otherwise), a short summary at the end:

1. `check` -- every `error` finding fails (`--strict`: warnings too)
2. `index --check` -- no `ROADMAP/TASKS.md` missing, outdated or left over
3. `md_lint` -- `<vault>/TOOLS/scripts/md_lint.lua` over every generated `TASKS.md` (relative
   links, anchors, table columns; `$VAR/...` links when lsp.nvim is on `$REPOS_DIR` or in lazy's
   data folder). `--no-lint` skips it; a missing script fails the run, it is never skipped silently.
   `--md-lint=<file>` points at another copy. A linter that runs longer than 120 s
   (`opts.timeout_ms`, else `ci.lint_timeout_ms` of `setup()`) is killed and the step fails with
   `timed out`; one killed by a signal fails as well (a signal reads as exit code 0 on POSIX).

`tasks check --strict` exits 1 on a warning too (the gate's strictness, without `index --check` and `md_lint`); for only the
areas a push changes use `tasks ci --strict --own-since=<rev>`.

**Another engine's index.** The marker line of a generated index names its render version
(`<!-- GENERATED by tasks.nvim (:Tasks index, render 1) ... -->`, `index.RENDER_VERSION`; an index without the number
is version 0). An index written with another version is not out of date as long as it lists the same tasks in the
same order and state (status, prio, effort, title, file): only its summaries may differ, and the gate prints it as an
`info` line. So a session with an older or newer tasks.nvim no longer turns the indexes of the others stale. A change
of the rendering bumps `RENDER_VERSION` (`TESTS/tasks_index_render_version_spec.lua` turns red otherwise).

**A shared vault: `--own-since=<rev>`.** The pre-push hook of a vault that several sessions push to runs the gate on a
snapshot of the pushed commit with `--own-since=origin/main`: only findings in the areas `<rev>...HEAD` changes count.
A stale index or a broken task in an area the push does not touch is another session's; it is printed as
`foreign: ...` and does not fail the run (its index is not linted either). Findings outside the areas count always,
and everything counts when the push changes `tasks-vault.json`, `area-groups.json` or `TOOLS/scripts/md_lint.lua`, or
when the diff cannot be read. Without the option (the pipeline on the runner) every finding counts as before. A pipeline step
sets it as `TASKS_CI_OWN_SINCE=origin/main` in its environment rather than as an option: an older tasks.nvim refuses an
unknown option (every push of the vault would fail) but ignores the variable and runs the whole gate. The line is
drawn by area, not by cause: a finding the push brings into an area it does not touch (a link there to a task it
deletes) is not counted by the hook; the full gate of the pipeline finds it after the push.
An expired claim (`claim-expired`) counts only for a push that changes the claimed task (its file, or anything in
the folder of a folder task): time ran out on another session's claim, and a push that leaves the task alone cannot
settle it. It is printed as `not counted (the push does not change the claimed task): ...`; `--strict` does not
count it either. Without `--own-since` it counts as before. The same goes for a claim of a task that is not open
(`claim-orphan`): it counts only for a push that changes that task (its open file or folder, or its file or folder in
`Backlog/`); the claim file lies in the clone's git folder, so no push brings it or settles it.

A pipeline for a vault repo runs `scripts/tasks-ci.lua` with `TASKS_VAULT` set (checkout this plugin and `lib.nvim` next to it).

**Trust.** Step 3 *runs* `md_lint.lua` as Lua (`nvim --headless -u NONE -l <script> <files>`) with the rights of
whoever runs the pipeline. With the default path that script comes out of the vault itself, so a pipeline that
checks out a vault from a pull request or a fork would run the contributor's code. That is why `ci` **refuses**
to run the vault's script until you say you trust it: `--trust-vault-lint` (or `$TASKS_TRUST_VAULT_LINT=1`, or
`ci = { trust_vault_lint = true }` in `setup()`). `setup()` reaches the gate only where it is run from Lua in that
Neovim (`require("tasks_nvim").ci.run`): `tasks ci` on the command line starts a Neovim of its own that never calls
`setup()`, so there the option and `ci.lint_timeout_ms` have no effect; use the flag or the variable. A script you name yourself with `--md-lint=<file>` is trusted by
being named (keep it outside the vault); `--no-lint` skips the step.

## Headless CLI -- `scripts/tasks.lua`

For sessions without a running Neovim (rule R12) and for CI. One
implementation: the script only sets `runtimepath` (this plugin and
lib.nvim) and calls `tasks_nvim.cli`.

```sh
nvim --headless -u NONE -l scripts/tasks.lua list --status=doing,decision
nvim --headless -u NONE -l scripts/tasks.lua new lib.nvim "Notify: unify channels" --kind=feature --prio=2 --tags=ui
nvim --headless -u NONE -l scripts/tasks.lua set lib.nvim/notify-unify-channels status=doing
nvim --headless -u NONE -l scripts/tasks.lua done lib.nvim/notify-unify-channels --done-in=lib.nvim@abc1234
nvim --headless -u NONE -l scripts/tasks.lua index --check
nvim --headless -u NONE -l scripts/tasks.lua check
```

| Command | Effect |
|---|---|
| `list [area] [--status=a,b] [--prio=1,2\|<=2] [--effort=S,M\|<=M] [--kind=k] [--category=c,d] [--severity=high,critical] [--value=4,5\|>=4] [--actor=cdx,me,pair,none] [--model=opus,none] [--tag=t] [--no-tag=a,b] [--stale=N|refs] [--stale-refs] [--blocked] [--reminders] [--sort=default\|prio-effort\|severity\|frecency\|roi] [--format=tsv\|ids\|json] [--limit=N --offset=N] [--done]` | open tasks, sorted; `id status prio effort kind updated title`, tab-separated. `--format=json` is the `tasks.list` document of the contract (plan order unless `--sort` names another, pages of at most 100), `list all` / `--done` the finished tasks of the Backlogs |
| `lists [save <name>\|delete <name>\|rename <old> <new>\|show <name>] [filters] [--sort --area --desc]` | the named lists (name, source, summary); `list`, `plan` and `estimate` take `@<name>` as their first word and run the list, options typed on top win |
| `quickwins [area] [filters] [--min-value --max-effort] [--format=tsv\|md\|ids] [--by-actor] [--paths] [--report=<file>]` | the quick wins, best roi first, plus the small tasks that miss a value; default status `open,doing,decision` |
| `index [area] [--check]` | write / verify `ROADMAP/TASKS.md` (all areas without argument) |
| `index <area> --staged` | build that index from the git staging area and stage it, the working tree stays as it is: in a shared checkout another session's uncommitted tasks stay out of the commit (headless only). It lists the staged files of the area it counted (`staged<TAB><path>`): after an autostash that hit a conflict, the rest of the tree is staged too, so unstage what is not yours (`git restore --staged <path>`) and run it again. A conflict in a task file is refused; one in the generated index alone is resolved. When the tree's index file is not the staged one it says so: `check` reads the tree and calls it stale until the tree catches up (in a checkout of your own: `git checkout -- <path>` after the commit) |
| `index [<area>] --staged --check` | whether the staged `ROADMAP/TASKS.md` of the area (without one: of every area with a staged change below `ROADMAP/`, a `done` move included) is the one its staged task files render to. Writes and stages nothing; one line `stale<TAB><area><TAB><n> open<TAB><path> (<reason>)` per area that is not (reason `missing`, `outdated`, `orphan`, `conflict`), the command to fix it, and exit 1. It checks out only the vault's top files and the area's `ROADMAP/` (about 1.5 s in the real vault, where `--staged` used to take 15 s for the whole checkout), so the vault's pre-commit hook runs it on every commit. Inside a commit it reads `$GIT_INDEX_FILE`: a `git commit -- <paths>` is checked as it really is |
| `commit <path>... --message=<text> [--push] [--attempts=n] [--dry-run]` | commit only these paths of a shared vault (files or folders, relative to the vault; deletions and the moves of `done` included) from a staging area of its own (`GIT_INDEX_FILE`), so another session's staged files stay staged and out of the commit (`tasks_nvim.vault_commit`). It adds the `ROADMAP/TASKS.md` of every area the paths touch below `ROADMAP/`, rendered from that commit; the `Backlog/README.md` of those areas as `HEAD` has it plus the rows of the backlog files the commit adds (from the tree's README, where `done` wrote them) and minus those it removes, so another session's row stays out; the changed `_Telemetry/history/*.jsonl`. `HEAD` moves by compare-and-swap (`commit-tree`, `update-ref HEAD <new> <old>`): when another session committed meanwhile the commit is built again on top. Signed when `commit.gpgsign` is set. A `ROADMAP/TASKS.md` named as a path is rendered anew, also when it is stale in `HEAD` already. `--push` then pushes that one commit the way `push <sha>` does (generated conflicts rendered, `--attempts` tries), but never rebases or stashes in the main checkout, which other sessions work in (`sync<TAB>skipped`): its local `main` keeps the commit until somebody brings it to the remote; a linked worktree on a branch is brought there. When the push fails, the commit stands, exit 1, and the message names the `tasks push <sha> --no-sync` to try again. Without `--push` it does not push. A `.md` file below a named folder that git ignores is not in the commit and is named (`warn:`, or in the `nothing to commit` error); an ignored file named by itself is refused. Runs the repository's hooks itself, as `git commit` would (`commit-tree` runs none): `pre-commit` against the staging area of its own (`git diff --cached` and `$GIT_INDEX_FILE` see what is committed) and `commit-msg` on the message (which ends in one newline, as with `git commit`, and may be rewritten by the hook); a refusal ends the command with exit 1, no commit and the hook's words, a hook that is not installed is skipped, `--dry-run` runs none (git 2.36 or newer, `git hook run`). Afterwards the committed paths match `HEAD` in the shared staging area. Prints `committed`, `path` per changed file, `index` per area, and a note for generated files whose copy in the tree is not the committed one |
| `push [<sha>...] [--attempts=n] [--dry-run] [--sync\|--no-sync] [--with-parents]` | push your own commits of a shared vault (the given ones, else every local commit not yet on `origin/main`) from a throwaway worktree on `origin/main` next to the clone's main checkout (also when called from a linked worktree in a scratch folder: the pre-push gate trusts only folders below `TESTING_TRUST_ROOTS`; `tasks_nvim.vault_push`), so the pre-push hook and `git push` see only what goes out, never the uncommitted files of another session. A cherry-pick conflict in a generated file is solved, never merged by hand: `ROADMAP/TASKS.md` is rendered anew (`index`), `Backlog/README.md` and `_Telemetry/history/*.jsonl` keep the lines of both sides. A task file (Markdown with a frontmatter) is merged field by field: a field only one side changed, added or removed takes that side, `updated` changed on both takes the later date, the body is merged by lines (`git merge-file`); a `done` that moves the task while another session edited it is no conflict. Any other conflict (another field both changed, the same lines of the body, a file that is no task) ends the push (exit 1) and names the file and, for a task file, what both sides changed (`both sides changed status, body`). The index of every area the commits touch is rendered and, when it changed, committed (`tasks: refresh index`). A rejected push (the remote moved; also when a pre-push hook notices it first and says that the remote's commit "is not an ancestor of" yours) fetches and starts again, up to `--attempts` (default 5); a fetch that cannot lock the ref, as another session writes it, is tried again as often; another refusal (the hook) ends it with git's words. Then a linked worktree is rebased onto `origin/main` (`--no-sync` leaves it); the main checkout, which other sessions work in, stays as it is (`sync<TAB>skipped`) unless `--sync` asks for it: pushed commits are dropped, not replayed (one that could not be picked stays local), uncommitted files stay, a generated file that conflicts with the autostash is rendered anew and the stash is dropped once its other files are in the tree. The worktree goes with `git worktree remove`, tried a few times (on Windows a file another program holds open is often free a moment later; a failure names the path, never `rm -rf`). Then what earlier pushes left behind next to the main checkout (`.tasks-push-<vault>-<hex>`) is taken away, but only a worktree that is clean, has no lock, cherry-pick or rebase going on, was left alone for 30 minutes and whose commits are all on `origin/main` by patch (`git cherry`), never with `--force`; each one prints `swept<TAB><path>`, any other is named in a note. Named commits go out in the order of history; one that builds on a local commit `origin/main` has neither as an ancestor nor by patch (an earlier push's original) (the generated files do not count: a push renders them anew, so what landed often differs from its local original there) is refused (exit 1) with the missing commits (sha, author, subject) and the `tasks push <all of them>` line, as a pick of it alone would miss their changes (a conflict, or a push without them); `--with-parents` takes them along and names each in a note. Prints `pushed<TAB><sha><TAB>try n` per commit, then `synced`. Never `--no-verify`; commits are signed when `commit.gpgsign` is set |
| `merge-driver install\|status` | git's merge driver for the generated `ROADMAP/TASKS.md` (`tasks_nvim.vault_merge`): `install` writes `merge.tasks-index.driver` into the repository's git configuration (per machine, not part of the repository) and adds the missing lines to the vault's `.gitattributes` (`*/ROADMAP/TASKS.md merge=tasks-index`, `*/Backlog/README.md merge=union`, `_Telemetry/history/*.jsonl merge=union`; commit that file once, it travels with the vault). `status` prints `installed`, `outdated` or `absent` and whether the lines are there (exit 1 unless both). With it a rebase, cherry-pick, `pull --rebase --autostash` or `stash apply` that changes the index of one area from two sides is no conflict: the driver merges by lines and keeps "our" file when that conflicts, and the next render (`index`, `commit`, `push`) makes it right; git merges before it writes the tree, so the driver cannot render from the task files itself, and the pre-push gate (`index-stale`) stays the control. `merge-driver %O %A %B %P` is what git runs |
| `hook install\|status` | the vault's pre-commit hook in `<git-common-dir>/hooks/pre-commit` (shared by linked worktrees): it runs `index --staged --check` and refuses a commit with a stale staged index. It finds tasks.nvim through `$TASKS_NVIM_DIR`, `.deps/tasks.nvim`, `../tasks.nvim`, then the checkout that installed it; without one, or with one too old to know the check (exit 2), it lets the commit pass with a note. `install` never overwrites another pre-commit hook and brings an older one of its own up to date; `status` prints `installed`, `outdated`, `absent` or `foreign` (exit 1 unless installed). Beside another tool's pre-commit hook: where the `pre-commit` of the `core.hooksPath` folder runs the files of `<git-common-dir>/hooks/pre-commit.d` after `<git-common-dir>/hooks/pre-commit`, the check is installed as `pre-commit.d/tasks-nvim` (an own `pre-commit` of an earlier install moves there: `outdated`, then `updated`), so the one slot stays free for another tool, whichever is installed first; both run and either refuses the commit. Where nothing runs `pre-commit.d`, another hook is reported as `foreign` (exit 1) with the line that runs the check as its first command, `"$(git rev-parse --git-common-dir)/hooks/pre-commit.d/tasks-nvim" \|\| exit 1`; with that line in place the state is `installed`. The hooks below and `pull.rebase` are installed in every case. With `core.hooksPath` set it notes that the global folder must hand over to `.git/hooks`. Beside it the pre-rebase hook (`<git-common-dir>/hooks/pre-rebase`): in the main checkout (`--git-dir` = `--git-common-dir`, the checkout several sessions share) `git rebase` and a `git pull --rebase` that has to rebase (also with `--autostash`) end with exit 1 and a pointer to `tasks push` and a worktree of one's own; in a linked worktree they run, and so does `tasks push --sync` (it sets `TASKS_PUSH_SYNC`). A pull that can fast-forward does not rebase (git merges `--ff-only`, with `--autostash` too): no pre-rebase hook runs for it. The post-merge hook (`<git-common-dir>/hooks/post-merge`) warns after it instead: in the main checkout a pull or merge prints a warning on stderr with the staged files, the stash entries and a pending autostash (which git applies after the hook), and the way to do it in a worktree; it cannot stop it, and a linked worktree hears nothing. `install` sets `pull.rebase=true` unless the repository already rebases (`true`, `merges`, `interactive`), leaves another pre-rebase hook alone with a warning and prints `pre-rebase<TAB><state><TAB><file>`, `post-merge<TAB><state><TAB><file>` and `pull.rebase<TAB>set true`; `status` exits 1 unless all three hooks are installed and a pull rebases |
| `new <area>[,<area>...] <title> [--kind --prio --effort --tags=a,b --category=c,d --severity=s --value=1..5 --actor=cdx\|me\|pair --model=m --refs=a,b --links=https://...,... --code=[repo:]path[#name],... --lang=de\|en --summary --slug --status] [--folder] [--no-index]` | create a task file (`a,b` makes one task with the same text in each area, every area is checked first and a bad one writes nothing; `--lang` picks the language of the body headings, default `de`; `--folder` a folder task) |
| `plan [area] [--for=id] [filters] [--ready] [--format=md\|tsv\|ids]` | the plan: ready now, decisions by leverage, stages, critical path |
| `next [area] [--n=3] [--actor=cdx\|me\|pair\|none] [--format=json]` | `next: <id> <title> <reason>`, `then: ...`, `freed:`, `cdx:`, `empty:` and `remind:` lines; `remind: <id>\t<title>\t<date>` lists the open tasks whose reminder is due (oldest first, judged by `--today`, which must be a date), a last `remind: N finished task(s) with a reminder due (`list --done --reminders`)` counts the finished ones; `--format=json` is the `tasks.next` document (no `remind:` there) |
| `estimate [area] [--for=id] [filters]` | the estimate line, `quick wins:`, `unestimated:` |
| `path-new <area> <title> [--slug --areas --target --project --plan --phase --requires --requires-gate --tags --status --summary --links --icon --cover --template=learning] [--no-index]` | create a learning path under `ROADMAP/paths/` through `paths.new` (no stages of its own: `--phases` is no option); the editor's `:Tasks path-new` makes it and opens it. `--no-index` is accepted for scripts and changes nothing: a new path is in no index |
| `path-new <area> --from=<draft.md> [--slug=s] [--dry-run]` | a whole learning path from one draft file (`tasks_nvim.path_draft`); a point marked `{promote …}` (`area`, `tags`, `after`, `effort`, `actor`, `xp`) is made a task through `tasks_nvim.promote` (`created-task`/`would-create-task` and `indexed`/`would-index` lines; a bad mark is `promote-bad-field` or `promote-refused` and refuses the draft; the tasks are made last point first, so of two points with one title the later takes the plain slug): the slug as `path-new` gives the draft's title, `status`/`created`/`updated` added when missing, then `check.path_file_findings` on the text as if it were in place. Any error or warning refuses it before anything is written: one stderr line per finding with the draft's line and the code, `refused`, exit 1; a hint does not refuse. `--dry-run` prints `would-create` and writes nothing. Images and badges (`assets/...`) beside the draft count as there: the path is written as a folder and they are copied (`assets_dir`, `result.assets`; `copied` / `would-copy` lines); an `assets/` folder beside the draft makes the folder form even with no image, and a plain link into `assets/` (a PDF) is copied along, other links are not recalculated |
| `badge-new <area>/<slug>` | the standard badges bronze, silber, gold and siegel (`tasks_nvim.badges`) as SVG in `assets/badges/` of a learning path, written through `mutate.attach` (folder form, nothing replaced: `added`, `kept`), and the lines of `## Level` that name them (`level`) |
| `path <area>/<slug> [--format=text\|json]` | the XP overview of an open learning path (`path_stats`): points (all, open, learned, seen, dropped, without XP), XP (in all, earned, open), the optional points apart, one line per stage (a root of `## Lernpunkte`), one per level with the point at which it is reached when the points are learned in order, and the points without XP |
| `path <area>/<slug> --schedule [--write]` | the table of `## Zeitplan` made from the points with `{h=…}` (`path_schedule`); `--write` puts it between `<!-- GENERATED:schedule start/end -->` |
| `milestone-new <area> <title> [--due --includes --close --status --summary --slug]` | create a milestone under `ROADMAP/milestones/` (`milestones.new`); the members must exist in this vault |
| `milestones [<area>] [--format=tsv\|json]` | the milestones: id, status, due, members done/all (and `overdue`), title |
| `plan-new <area> <title> [--slug --areas --target --phases --gate --summary --template=learning]` | create a plan file under `ROADMAP/plans/`; `--template=learning` writes the sections of a learning plan and proposes the stages `orientieren, grundlagen, vertiefen, anwenden, festigen` (stages given win). `paths.new` takes the same template: goal and competence level, access, schedule, sources (with the column `Geprüft`: the date a source was opened, or `ungeprüft`), `## Lernpunkte` (its hints name the stages `orientieren` … `festigen` as top points and the literature group with its line `Fehlt im Bestand`), `## Level` (a commented example; optional), self-check, open questions, repetition, `## Ergebnis schreiben` |
| `project-new <area> <title> [options as plan-new]` | create a project file under `ROADMAP/projects/` (`plans.new` with `kind = "project"`, the operation `project_new` of `tasks-ops/1`); plans join it with `project=<id>`. For `plan-new`, `project-new` and `path-new` the slug is `--slug` or the title, cut at a word boundary: whole words of the title as long as they fit (a hyphenated word like `Web-Variante` is one), never inside a word |
| `migrate-actor [area] [--write]` | propose `actor=me` for tasks that wait for you (status decision, tag needs-user), leave the rest empty; dry run unless `--write` |
| `attach <area>/<slug> <file> [--name=n] [--no-index]` | copy a file to `<slug>/assets/` (a plain task becomes a folder task), print the Markdown link |
| `attach <area>/<slug> --clipboard\|--latest[=<folder>] [--name=n] [--no-index]` | the same for the image on the clipboard (PNG) or the newest image of the screenshot folder(s) (`attach.screenshot_dirs`) modified within `attach.max_age_s` (300 s); named `<slug>-<date>-<HHMM>.<ext>`, a taken name gets `-2`; older: an error that names the file, nothing guessed |
| `folderize <area>/<slug> [--no-index]` | turn a plain task file into a folder task |
| `set <area>/<slug> key=value ... [--no-index]` | change frontmatter; an empty value removes the key. `waits_for=<key>` parks the task with that reason, a status other than `parked` drops it. On a finished task in `Backlog/` (no open task has the id) `set` changes only the bookkeeping keys `commits` (a fix commit a review adds after `done`, `TASKS-07`), `refs`, `tags`, `ci` and `remind*`, in place and without touching `updated`; any other key (`status` above all) is refused with the way out, `tasks reopen <id>` |
| `waits [area] [--format=tsv\|json]` | what the parked tasks wait for: `<key>\t<count>\t<areas>` per `waits_for` key (most tasks first), then `parked without a reason: N` and `parked: N`; `json`: the `tasks.waits` document |
| `release <key> [--dry-run] [--no-index]` | every parked task with `waits_for: <key>` gets `status: open` and loses the key (`released\t<id>` each, `would-release\t<id>` in a dry run); exit 1 when no task waits for the key or one could not be written |
| `done <area>/<slug> [--commits=repo@sha,...] [--done-in=text] [--date=YYYY-MM-DD] [--no-index]` | finish and move to `Backlog/` |
| `check [area]` | rule check |
| `check --sources [file/dir] [--write] [--fix] [--allow-host-change] [--allow-version-pin] [--allow-broader] [--spa-host=<h,...>] [--no-spa-probe] [--timeout=<s>]` | ask the web links of the `## Quellen` table of a learning path (all open paths without an argument): HEAD with a time limit (default 8 s), GET when the server refuses HEAD. Told apart: `dead` (404, 410), `blocked` (401, 403, 429: the server shuts out programs, so neither dead nor checkable), `redirected`, `error` (other 4xx/5xx), `unreachable` (no answer), `unverified` (a 2xx from a host that answers 200 for ANY path, a single-page app that shows "not found" only in the browser: the list `sources.SPA_HOSTS` starts with `help.sap.com`; `--spa-host=docs.example.com,...` adds hosts for one run, a host that always behaves so belongs into the list; a host that is in neither list is found by one probe: for each host with a 2xx answer the check asks an invented page of the same host (`/tasks-nvim-probe-<hex>`, one request more per host, not per link, same time limit), and when that answers 2xx too, the links of the host are `unverified` and the line names the host; `--no-spa-probe` leaves the probe out; none of them offers a machine-readable check of a page, so the row says `Single-Page-App, Inhalt im Browser prüfen <date>`). Exit 1 only for a dead link (`unverified` is not dead). `--write` puts date and answer into the column `Geprüft` of each row it asked about (`erreichbar 2026-11-22`, `abweisend, nicht prüfbar (403) ...`, `tot (404) ...`, `keine Antwort (Zeitlimit) ...`). `--fix` writes the target of a PERMANENT redirect (301, 308, followed hop by hop, a chain to its end) into the link of the table (`fixed` lines; the row keeps its bytes, only the address changes; with `--write` the same write also fills `Geprüft`). A target on ANOTHER HOST (compared without `www.`, port, user info and case; a domain that changed hands may redirect anywhere) is `kept` with the reason `other host, check by hand`, unless `--allow-host-change` is given: read the `fixed old -> new` lines first. A redirect that would pin an evergreen link to the server's current default is `kept` too, unless `--allow-version-pin` is given: a target that differs from the link only in its query (`only a query was added`, e.g. `/aspnet/core/` to `/aspnet/core/?view=aspnetcore-11.0`; any query change counts, no list of selector names) and a target path with a version or date segment the link did not have (`target path carries a version or date`: `2026-07-28`, `v2`, `v2.1`, `1.2.3`, also `latest` turned into a number). A move to a BROADER page of the same host (the new path has fewer segments in the same section, a parent such as `/a/b/c` to `/a/b` among them) is `kept` with `broader page: check by hand`, unless `--allow-broader` is given: the overview of a whole area no longer points at the topic the link was written for; a sideways move (`/a/b/c` to `/a/b/d`) is fixed, unless it replaces a topic page by an area page: the same depth and parent, an old last segment of two words or more and a new one that shares no word of 3 letters or more with it (`/technologies/multi-access-edge-computing` to `/technologies/ict-infrastructure-operations`) is `kept` with `another page of the section, no word in common` too (`--allow-broader` takes it; a rename that keeps a word, `install-guide` to `install`, is fixed). The address decides, no page is fetched. Without `--fix` the `redirected` line already says `(broader page: check by hand)`, so it is seen before anything is written. A temporary redirect (302, 303, 307), a target that is the front page of a site the link went deeper into, a step back from https to http and a target with characters that would break a Markdown link or cell stay as they are (`kept` lines with the reason). Needs the network and `curl`, so it runs only on this flag: never in `check`, `ci` or the hook. Local links stay with `path-link-missing` |
| `relink [area] [--dry-run]` | mend the dead relative links to `.md` files once (`tasks_nvim.relink.repair`): one line per link (`relinked` / `would-relink`, `ambiguous` with the candidates, `unresolved`), then a summary; exit 1 when a file could not be written |
| `ci [--strict] [--no-lint] [--md-lint=<file>]` | the CI gate: check + `index --check` + md_lint of the generated indexes (see above) |
| `template [--title --kind --prio --effort --tags --lang=de\|en]` | print the task template |
| `areas [--format=names\|tsv\|json]` | the vault's areas (names, name and open count, or the `tasks.areas` document) |
| `call <method> [--params=<json>|-] [--pretty]` | the machine contract ([CONTRACT.md](CONTRACT.md)): `hello`, `snapshot`, `list`, `task`, `next`, `areas`, `done_preview`, and `ops`, the write door (the JSON is the whole request; `-` reads it from stdin; exit `1` when any operation failed); the document on stdout, exit `0` for an answer, `2` for `invalid_argument`, `1` for any other error (the error is a `tasks.error` document on stdout too) |
| `show <id> [--format=json\|text]` / `plans [area]` | one task (a finished one of `Backlog/` too, `finished: true` in json) with its body and steps (`tasks.task`), the plan files of the vault |
| `--capabilities` | the `tasks.hello` document (`call hello`) |
| `export [--top=N] [--no-links]` | all-areas overview as Markdown on stdout (never written to a file) |

Global options (before or after the command): `--vault=<dir>`,
`--today=YYYY-MM-DD`; both need a value (an empty `--vault=`, say from an unset shell
variable, is a usage error, not "the default vault"). Exit codes: `0` success, `1` a finding
/ stale index in `--check` / a failed operation, `2` a usage error. Errors go to stderr.
Terminal control characters in what is printed (ESC, other C0 controls, DEL, a lone CR, the
8-bit C1 range) come out as `?`: a task title is read from a file anyone may have edited.
Tab and newline are the output format and stay.

The vault is `--vault=<dir>`, else `$TASKS_VAULT` (no built-in default path); `$TASKS_EXTRA_AREAS` names
extra areas. Area groups come from `<vault>/area-groups.json` (no environment variable: the file is shared). lib.nvim is looked up in `$LIB_NVIM_DIR`, `$LIB_NVIM_PATH`, `$REPOS_DIR/lib.nvim`,
`.deps/lib.nvim`, a sibling checkout, then lazy.nvim's data folder.

## A vault in the folder of a sync service

OneDrive, Dropbox, Syncthing and the like may carry the vault between devices. No service runs in the specs: the rules
below are proven with made-up folders (`tasks_sync_guard_spec`), and with a service the last word is its own version
history.

**Conflict copies.** When two devices change one file, the service keeps both and gives one another name.

| Name | Counts as a copy |
|---|---|
| `x (Ann's conflicted copy 2026-12-25).md`, `x (In Konflikt stehende Kopie ...).md`, `x.sync-conflict-20261225-101500-ABCDEF1.md`, `x_conf(1).md` | always |
| `x (1).md`, `x-STEVESPC.md` (the part behind the `-` has a capital letter) | only beside `x.md`, and only when both files name the same `title` and the same `created` (the generated `ROADMAP/TASKS.md`: the same heading). Two files that only open alike (one title and no `created`, or without frontmatter the same first line) are only a suspicion: `check` warns, both stay |

Whatever is not certain stays the task it was. A copy is in no list, no `next`, no index and no count; `check` names it. As
long as it lies beside `x.md`, `set`, notes and steps still work on `x` (the CLI prints a warning), while `done`, moving, renaming,
reopening, deleting and attaching the first file (which moves the task into a folder) are refused, and `merge` refuses such
a member before it writes anything: the copy would stay
behind alone with what the other device wrote. The way out: compare the two, take over what is missing, delete the copy.

**Files only online.** A placeholder is recognised by its attributes: `OFFLINE`, `RECALL_ON_OPEN` or `RECALL_ON_DATA_ACCESS`
on Windows, `SF_DATALESS` on macOS (asked only when less of the file is on the disk than it is long). It is neither read nor written, so nothing is downloaded unasked; `list` says how many
are missing. Mark the vault as "always keep on this device".

**Writing.** A change of a task through `mutate` (`set`, notes, steps) and a frontmatter patch read the file again right
before replacing it; when it says something else than what the change was made from, the change is refused as a conflict.
Not every writer does this yet: checklists, meetings, contacts, plan files, saved views and time entries replace the file
with what they made from their own reading, so a change from elsewhere in between is overwritten there.

What this does not catch:

- a file cut off without NUL bytes: it looks like a shorter text (one cut inside the frontmatter is invalid);
- a change that arrives in the moment between that last reading and the replacing (a few milliseconds);
- the same task changed on two devices before they have met: that is what makes a conflict copy;
- a placeholder on Linux, or on a drive a service mounts itself without setting one of the attributes above;
- conflict copies of attachments and of anything else that is not Markdown;
- for `sync-git`: a sync folder with a name of its own (known are the names the services give and Syncthing's `.stfolder`).

Claims are not carried by a sync service (see the claims above). Let Git or the service carry the vault, not both.

## Limits and what is refused

A vault is data that other people and tools write, so the engine is strict about what it will load:

- `fsio.read` loads a regular file of at most `fsio.MAX_READ_BYTES` (2 MiB); a directory, a FIFO, a
  `/dev/zero` symlink or a bigger file is `nil, err`. A task file like that is an invalid task (`unreadable`),
  not a stall. A Backlog README that cannot be read stops `done` instead of being treated as missing.
- A link is not followed: a task file that is a symbolic link or a junction is not read (`symlink-task`), a folder
  of the vault whose real path leaves the vault (`vault.leaves`) is not scanned and is reported, and a folder of the
  vault root that is a link is no area. A vault that itself lies below a link is fine. A task file that points
  elsewhere would otherwise be read, and written, as if it lived in the vault. See [CONTRACT.md](CONTRACT.md).
- A Markdown file with NUL bytes is not written over, nor is one with NUL bytes written (`fsio.write_atomic`,
  `fsio.create_exclusive`). A file of any kind that is only online is not written over, and `merge-driver install` stops
  at a `.gitattributes` it cannot read.
- A frontmatter line, a title or a summary is never matched with a pattern that backtracks on whitespace or
  backslashes; table cells are escaped in one linear pass (`fsio.md_cell`). The checkbox line of `## Plan`, the asset
  links of a folder task and the marker lines of a document are read with linear scans too.
- A title is clipped in the generated index and the Backlog README row (200 characters), the blockers of a task in an
  index cell are counted after five: a generated file stays far below the read limit.
- Filter options with no value (`--status=`) and a `--today` that is no date are usage errors, not filters
  that match nothing.
- The text the engine generates is German, the language of the vault it was written for: the `TASKS.md` table
  headings always, the headings of a new task's body unless `--lang=en` / `lang = "en"` is given. It is a data
  format (the committed indexes are compared byte for byte), so the index text is not translated per session.
  Messages, commands and docs are English.
- `done` never removes a finished copy it did not create, and re-reads the task right before removing the
  original; the dashboard re-reads a task before advancing `s` / `p`. `plans.close` follows the same rule: a failing
  step puts back what THIS run changed (never a finished copy another run created, never the README over another
  run's row), a half state left by a killed close is resumed, and a failed put-back of the plan file is named
  (`rollback incomplete: ...`).
- Writers that read-modify-write a shared file go through `fsio.with_lock` (a hidden `.<name>.lock` next to it,
  created exclusively, taken over after 10 s): the Backlog README row of `done` and `plans.close` is added to the text
  on disk NOW (`mutate.readme_update`), and `mutate.set` rewrites the frontmatter under the lock, so two processes
  (an agent's CLI and the dashboard) do not drop each other's change. It serialises tasks.nvim writers; an editor with
  the file open is not one of them. A lock that fails says why in a third value: `locked` (another process holds it
  right now, asking again can help), `lock_stuck` (older than the takeover age and not deletable, or a folder or link
  where the lock file should be: it names the lock to remove by hand) or `io`.
- `mutate.set` can be a compare-and-set: `if_match` (the `etag` of the task file the caller read) and `expect`
  (`{ key, value }`, one key must still have this value) are checked against the text read UNDER the lock. A
  difference is `nil, message, { code = "conflict", id, key?, expected, actual }` and nothing is written; a change of
  another key made meanwhile is kept. The answer carries `etag_before`, `etag_after` and `before` (the old values of
  the patched keys, `REMOVE` for a key the file did not have: the inverse patch of an undo). `batch.set_many` uses the
  same check for its `expect`, so the window between looking and writing is closed. A task file that is a link is not
  written through (`code = "forbidden"`).
- A document the user names (`--write=<file>`, `chain.marker_docs`) is a literal path (`fsio.doc_path`: `~` and
  `$VAR` expanded, `[1]` no wildcard) and a symlink there is written through (`write_atomic(..., { follow_symlinks })`);
  files the vault owns are replaced, never followed.
- Ids of plans, open tasks and Backlog files are ONE namespace per area (a finished plan lands in `Backlog/FEATURES`
  and would read as a finished task of that id). `scan.finished_lookup` answers "is this id finished" from one listing
  per area; `find_done` stays for the single lookup.

## Tests

Specs live in `TESTS/` and run against a temporary fixture vault, never
against the real one:

```sh
scripts/test.sh                       # all
scripts/test.sh --file tasks_mutate   # one
```

One spec per module (`tasks_<module>_spec.lua`) plus the CLI and CI end-to-end specs; the shared helper is
`TESTS/harness.lua`, the fixture vault `TESTS/fixture.lua`.

### Working order (`tasks order <area>`)

The open tasks of an area in the order to work through them, computed on each call and stored nowhere. Edges first:
a task never comes before one it waits for (`blocked_by`, a hard gate) or should come after (`after`, the stage before
of a plan). Among what can be next, `default` orders by priority (the best of its own and of what depends on it), the
due date, value per effort, effort, unless a place is set by hand; `--variant=quick` by value per effort, effort, priority.
`--first-plan=<id>` puts the tasks of that plan and what they wait for first (exit 2 when no open task of the area has it).

- **A move by hand stays.** It is the field `order` of the task, written by the operation `reorder` (a drag in the apps) or
  `tasks set <id> order=<n>`; `default` reads it on every call, among tasks of the same priority. `quick` leaves it out.
  A task without the field has a place on the same scale, a number above 100 million reckoned from due date, value per
  effort, effort and name. So a move writes one number between its two neighbours, usually in one file, and only in the
  area whose order is shown; a small number (1, 2, 3) goes to the front.
- **The plan reads the same field.** A number given here also moves the task in the order of the plan (`tasks plan`,
  the stage view, `tasks.order`), over the whole vault: among tasks of the same stage, status and priority those with an `order` go before
  those without. The other way round a number set in the stage view (1, 2, 3) puts the task in front of its priority here.
  In the editor `:Tasks order <area>` shows the order in a float where `J` and `K` move a task ([COMMANDS.md](COMMANDS.md)).
- **Apart, with the reason:** parked tasks, decisions, a `start` day still to come, blockers outside the area, cycles, and
  whatever is blocked by one of those. An `after` (or a stage without a gate) to such a task holds nothing back.
- **The reason** of a line names the figures, `for me` / `for pair`, and who has claimed the task.
- `--actor=cdx|me|pair|none` shows the ordered lines of that actor only (what is listed apart stays whole); the order is
  reckoned over all of them.
- `--format=json` prints `{ variant, entries: [{ id, why, actor?, claimed_by?, prio?, prio_behind?, placed?, effort?, value?, due?, in_work? }], held: [{ id, code, why, waits_for?, start? }] }`. The machine contract
  has the same as `tasks.work_order` ([CONTRACT.md](CONTRACT.md)).
