# Workflows and use cases

How tasks.nvim is meant to be used, one scenario at a time. The reference documents say *what* every command
does ([COMMANDS.md](COMMANDS.md), [ENGINE.md](ENGINE.md), [BINDINGS.md](BINDINGS.md)); this one says *when you
reach for it* and what happens around it.

Creating a learning path has its own step-by-step document with checklists: [LEARNING-PATH-WORKFLOW.md](LEARNING-PATH-WORKFLOW.md).

Every scenario carries a tag:

| Tag | Meaning |
| --- | --- |
| **works today** | built, covered by specs |
| **planned** | designed, not built yet; the text says what to do instead until then |

## Contents

- [The idea in four sentences](#the-idea-in-four-sentences)
- [Vocabulary](#vocabulary)
- [Scenarios that work today](#scenarios-that-work-today)
- [Planned scenarios](#planned-scenarios)
- [Which command for which intention](#which-command-for-which-intention)
- [What goes wrong, and how you notice](#what-goes-wrong-and-how-you-notice)

## The idea in four sentences

1. A task is **one Markdown file** with a few lines of frontmatter; nothing lives in a database.
2. **Capturing is one call with a title**, always: no required field, no question, no plan.
3. The **overview per area (`ROADMAP/TASKS.md`) is generated**, never edited; finished tasks move to `Backlog/`.
4. The same engine answers in the editor (`:Tasks <verb>`, a dashboard) and without an editor
   (`scripts/tasks.lua`, for scripts, CI and AI sessions), so both always agree.

## Vocabulary

| Word | Meaning |
| --- | --- |
| **vault** | the folder that holds the areas (`setup({ vault = ... })` or `$TASKS_VAULT`) |
| **area** | one unit of work inside the vault (a repo, a plugin, an app): `<vault>/<area>/ROADMAP/tasks/*.md` (open) and `.../Backlog/` (done) |
| **id** | `<area>/<slug>`, the same everywhere (commands, `blocked_by`, exports) |
| **status** | `doing`, `decision` (waits for you), `blocked`, `open`, `parked`; `done` only in `Backlog/` |
| **effort** | a size (`XS`..`XL`) or days (`3d`, `0.5d`): both are valid and nothing converts one to the other; ordering and `<=` filters put them on one scale (XS 0.25, S 0.5, M 1, L 3, XL 5 days). Bigger than L belongs in a plan (`check` says `effort-without-plan`) |
| **folder task** | `tasks/<slug>/<slug>.md` that can hold `assets/` (screenshots, logs) |

## Scenarios that work today

### 1. Capture something in two minutes — works today

An idea, a bug, a "this still has to happen". No planning.

```vim
:Tasks new my-area "Reply check reports a doubled greeting"
```

With a few attributes, without an editor:

```sh
nvim --headless -u NONE -l scripts/tasks.lua new my-area "Reply check reports a doubled greeting" --kind=bug --prio=2
```

`:Tasks new` without arguments opens a small Markdown form instead: tick the kind, prio, effort, categories and
status, type area (several: one task each) and title, optionally a summary and the sections context, acceptance and notes, `<C-s>` submits and asks whether the task should get an `assets/` folder. The new file
opens; the area index is regenerated. Nothing else is asked, now or later.

### 2. Capture ten things after a meeting, sort later — works today

Create every point as its own task (title only is fine). Do **not** decide the order while capturing. Later, in one
quiet moment, read the list and add structure where it matters:

```vim
:Tasks list my-area --status=open --sort=prio-effort
:Tasks set my-area/some-slug prio=2 effort=S tags=ui,docs
```

`set` changes only the keys you name, keeps everything else byte for byte, and bumps `updated`. An empty value
(`effort=`) removes the key.

### 3. "What do I do now?" — works today (approximately)

```vim
:Tasks list --status=doing,decision
:Tasks list my-area --status=open --effort=<=M --sort=prio-effort
```

The first command is "what is in flight and what waits for me". The second is "important and small first".
`--sort=prio-effort` knows nothing about dependencies, so it can show a task that waits for another one (see 4);
the dashboard shows the open blocker next to such a task (`←`). What is *ready* is answered by `:Tasks list --ready` and the plan (14a).

### 4. One task must not start before another — works today

```vim
:Tasks set my-area/send-via-gateway blocked_by=[my-area/gateway-config, other-area/policy-decision]
```

Ids may point into other areas. Set `status=blocked` while it applies. `:Tasks list --blocked` shows everything
with an open blocker; `check` reports a blocker that does not exist, points at itself or is already finished.
A decision you owe is a task with `status=decision`: it stays on top of the list until you answer, and anything
that names it in `blocked_by` waits for it.

### 5. Work on a task — works today

```vim
:Tasks set my-area/some-slug status=doing
:Tasks open my-area/some-slug
```

Write what you learn into the task file: a `refs:` list names the files the task is about
(`refs: [lua/foo/init.lua, docs/design.md]`), and the acceptance section says when it is done. Add `rules: [LUA-45]`
and `category: [ruleset]` when the task brings code in line with a rule set.

### 6. Finish a task — works today

```vim
:Tasks done my-area/some-slug commits=my-repo@abc1234,my-repo@def5678
```

Record every commit made for the task in `commits` (`repo@sha`, several repos allowed): that is
what lets you find the code of a finished task later. `done_in` stays for free text.

After a confirmation (`--yes` skips it) the task becomes `status: done`, moves to
`Backlog/TASKS/` or `Backlog/FEATURES/` as `YYYY-MM-DD_<slug>.md` (by `kind`), gets a row in `Backlog/README.md`
and disappears from the index. Everything is snapshotted first; if any step fails the files come back
byte for byte, and what cannot be undone is named in the message. Running it again says "already finished".
If the file changed while `done` ran (you saved in the editor), it stops and changes nothing.

### 7. A task with screenshots and logs — works today

```vim
:Tasks new my-area "Crash on startup" --folder
:Tasks attach my-area/crash-on-startup E:/shots/crash.png
```

The attach command copies the file into `assets/`, turns a plain task into a folder task when needed, and puts the
Markdown link into the `+` register: paste it into the task body. `done` moves the whole folder. A link to a file
that is not there is reported by `check` as `asset-dangling`.

### 8. Keep the list accurate — works today

| Question | Command |
| --- | --- |
| Is any task file malformed, a blocker dangling, an index outdated? | `:Tasks index --check`, headless: `scripts/tasks.lua check` |
| Which tasks have not been touched for a while? | `:Tasks list --stale=60` |
| Which tasks talk about files that changed since the task was last updated? | `:Tasks list --stale=refs` |
| Rewrite the generated overviews | `:Tasks index` (also done by every command that changes a task) |

`--stale=refs` dates every `refs:` path by its last commit (file modification time when git does not know it) and
lists the task with the file that changed: the signal to re-read a task before acting on it.

### 8a. Set tasks aside with a reason — works today

Some tasks cannot be worked on for a long time because something outside is missing: you have no Mac, a licence is
not bought, another team has to decide. `parked` alone does not say why, and thirty parked tasks look like thirty
forgotten ones. Park them **with a reason**, a word of your own:

```vim
:Tasks set lib.nvim/port-the-installer waits_for=mac    " parks the task and says why
:Tasks new lib.nvim "Notarize the build" waits_for=mac  " created parked
:Tasks waits                                             " mac: 25 (...), parked without a reason: 5, parked: 30
:Tasks list --waits-for=mac                              " the group; --waits-for=none: parked by choice
:Tasks release mac                                       " the Mac is there: all of them back to open
```

`next` then says "30 parked (25 waiting for mac)" instead of a bare number, the dashboard marks each of them
`[waits: mac]`, and the generated overview says ``(wartet auf `mac`)``. The reason belongs to `parked`: any other status
drops it, so nothing "waits for mac" while it is being worked on. `release` asks first (`--dry-run` names the tasks);
headless it is `scripts/tasks.lua waits`, `list --waits-for=mac`, `release mac [--dry-run]`.

### 9. A dashboard session — works today

`:Tasks list [area]` without `--to=` opens the dashboard (needs snacks.nvim; without it a plain selection list).

1. Type to search; `f` sets a filter chip (status, prio, effort, kind, category, severity, value, actor, tag,
   blocked, reminders, unestimated, quick-win, stale-refs, readiness, plan, phase); `o` cycles the sort (default, prio-effort, severity, frecency, roi).
2. `<Tab>` marks tasks. `s` advances the status of the marked tasks (or the current one), `p` the prio, `D` finishes
   them after **one** confirmation. A task that someone else changed since the list was drawn is skipped with a
   message instead of being overwritten.
3. `<CR>` opens the file, `gp` previews it in the browser (mdview.nvim), `gb` / `gr` open the area's Backlog and
   ROADMAP, `e` exports the marked tasks.
4. The list refreshes by itself when a task file changes on disk; cursor and marks stay on the same tasks.
5. `v` switches to the **stage view**: the tasks grouped by stage ("Stage 1 · 5 tasks · not parallel" when two of them
   name the same file in `refs`), each row with what it still waits for, and an "Unsorted" block for tasks without a
   plan, an edge or dependants. `P` gives the marked (else current) tasks a plan and one of its stages (`plan:` /
   `phase:` in one batch). `J` / `K` move a task up or down among the tasks of its stage: `order` becomes a fraction
   between the two neighbours, and it only breaks ties behind status and prio. `v` again returns to the list; marks and
   filter stay.

The filter and sort you leave are remembered for the next time; a `--sort=` on the command line wins over it.

### 10. Hand a list to somebody else — works today

```vim
:Tasks list my-area --status=open --to=clipboard
:Tasks list --to=file:~/tasks.csv --format=csv
:Tasks list my-area --to=mdview
:Tasks list --status=decision --to=qf
```

Targets: `buffer` (default), `clipboard`, `qf` (one quickfix entry per task, each jumping to the file),
`file:<path>`, `echo`, `mdview` (a browser preview). An existing file is never overwritten silently: the
command (and the dashboard) asks first, a "No" leaves the file as it is, `--force` skips the question. CSV cells
that start like a formula are defused.

### 11. An AI session or a script without an editor — works today

```sh
export TASKS_VAULT=~/vault
nvim --headless -u NONE -l scripts/tasks.lua list --status=doing,decision
nvim --headless -u NONE -l scripts/tasks.lua set my-area/some-slug status=doing
nvim --headless -u NONE -l scripts/tasks.lua done my-area/some-slug --commits=my-repo@abc1234,my-repo@def5678
nvim --headless -u NONE -l scripts/tasks.lua check
```

Same rules, same files, tab-separated output, exit codes `0` / `1` (finding or failed operation) / `2` (usage
error). A task a session creates is indistinguishable from one you created. Nothing in the format needs the editor
open.

A program that wants the whole picture in one piece asks for JSON instead: `tasks call snapshot` (every open task
with its readiness, the plan head, the sums), `tasks call list --params='{"limit":20}'`, `tasks call task
--params='{"id":"my-area/some-slug"}'`. The documents have a schema, no path of your machine and a version
tag per task. Changing the vault goes through the same door: `tasks call ops --params=-` takes a list of operations (`set`
with `if_match`, `new`, `reorder`, `done` after a `done_preview`), says per operation what happened, and hands back the
operation that undoes it; `dry_run` checks everything and writes nothing. [docs/CONTRACT.md](CONTRACT.md).

### 12. A pipeline guards the vault — works today

```sh
nvim --headless -u NONE -l scripts/tasks-ci.lua --trust-vault-lint
```

Three steps: `check` (errors fail), `index --check` (no outdated or missing overview), and the vault's own
`TOOLS/scripts/md_lint.lua` over the generated overviews. Exit `0` only when all pass. Read the trust note in
[ENGINE.md](ENGINE.md): the lint script is *run*, so the gate refuses it until you pass `--trust-vault-lint`
(your own vault, your own script) or name a script of your own with `--md-lint=<file>`.

In a vault that several sessions push to, the pre-push hook adds `--own-since=origin/main`: a finding in an area the
push does not touch (another session's stale index) is printed as `foreign:` and does not block it.

### 13. Many areas, one view — works today

`:Tasks list` without an area covers every area; `--category=bug,security --sort=severity` answers "what is the
worst open thing, anywhere", `--effort=<=S --prio=<=2` answers "what is small and important". An area is any folder
that holds `ROADMAP/` or `Backlog/`; names listed in `extra_areas` count even when empty.

### 14a. Who is startable, and in what order -- works today

```vim
:Tasks list --ready --sort=prio-effort
:Tasks plan my-area
:Tasks plan --for=my-area/send-via-gateway
```

`blocked_by` is all it reads: nothing new to write. The plan answers "what can I start" (**ready now**), "which
decision is worth deciding first" (**decisions by leverage**: how many tasks depend on it, transitively), "in what
order" (**stages**, every task in the earliest stage it can be in) and "how long is the longest chain" (**critical
path**, weighted by the effort; a task without an effort counts as a day and the plan says how many did). A task that
blocks a better one is ranked by that one's prio. `--for=<id>` is "what do I need so that X works", across areas.
A cycle over `blocked_by` is named, left out of the stages and reported by `check` as an error.

### 14b. What do I do next -- works today

```vim
:Tasks next
:Tasks next my-area --n=5
:Tasks next --actor=cdx
```

The best **ready** task with the reason: freed by the task you just finished, then your area, then the vault. Tasks
written `cdx` are not offered as your next task, they are listed apart; `--actor=cdx` is the queue for an AI session.
The same answer comes in a small dialog after every `:Tasks done` (`Not now` is the first choice, so a stray <CR> opens
nothing), once after a whole stack finished in the dashboard, and as `next:` lines from the headless `done`. When
there is nothing, it says which kind of nothing: "Nothing can be started. Still open: 4 for you, 6 blocked, 3 parked."
-- never "all done" while work is only waiting.

### 14c. How big is this -- works today

```vim
:Tasks estimate my-area
:Tasks estimate --for=my-area/big-thing
:Tasks estimate my-area --walk
```

"22 d from 17 of 20 (range 14-31 d) · value 61 · roi 2.8 · me 8.5 d / cdx 13.5 d / unclear 3 -- estimate from the scale,
not a promise." The sum says how many tasks it is made of, the range puts every T-shirt size at both ends, the roi uses
only tasks with both numbers, and quick wins (value 4+, effort S-) are named. `--walk` asks for the missing efforts and
values one task at a time (`Skip` is the first choice, `Stop` keeps what you gave) and writes them in one batch.

### 14. What is worth the effort — works today

```vim
:Tasks set my-area/some-slug effort=S value=4
:Tasks list my-area --sort=roi
:Tasks list --value=>=4 --effort=<=S --sort=roi
```

`value` (1-5) is the expected benefit, independent of time; `prio` stays your order decision. `--sort=roi` puts the
most value per effort first (`value / effort in days`, never below a quarter day). A task without a value or without
an effort has **no** figure and sorts after the ones that do: it is not "worth 0", it is unestimated. The dashboard
shows `v4` on the row; the CSV export gets `Value` and `ROI` columns. Sums per plan and area, and a helper that walks
the unestimated tasks, are scenario 14c (above).

#### Quick wins — the definition

A task is a **quick win** when it has a `value` of **4 or more** *and* an `effort` of **`S` or less** (`XS`, `S`, or
up to `0.5d`). Both numbers have to be written: a task without a value or without an effort is *unestimated*, never a
quick win. Small but unrated tasks are therefore invisible here until they get a value; `:Tasks estimate --walk`
asks for the missing numbers. The thresholds are the `quick_wins` config section (default value 4, effort `S`) and
live in `tasks_nvim.estimate` (one definition, used by every place that names quick wins).

```vim
:Tasks estimate                                 " the line 'quick wins: ...' (best roi first)
:Tasks list --quick-win --sort=roi              " the same set, as a list (or --value=>=4 --effort=<=S)
:Tasks quickwins --by-actor --paths             " the report: wins, plus small tasks that miss a value
:Tasks quickwins --report=quickwins.md          " the same, written to a file
```

### 14d. A browser overview — works today

```sh
nvim --headless -u NONE -l scripts/tasks-html.lua --vault=<vault> --out=tasks.html
nvim --headless -u NONE -l scripts/tasks-html.lua --area=my-area --out=my-area.html
nvim --headless -u NONE -l scripts/tasks-html.lua --exclude=private-area,another --out=tasks.html
```

One self-contained file (no server, no network): the Today card from `next`, filter chips for status, prio, effort,
kind, readiness and area with live counts, a search over id and title (`/` focuses it), grouping by status, stage or
area, and a click on an id copies it. It only *reads* what `list`, `plan --format=tsv` and `next` print, so it shows
exactly what the CLI shows. Run the script again and press "Neu laden" to refresh. The three CLI calls run side by side
(about a second for 600 tasks) and are killed after two minutes. The file lists task titles and is easy to pass on:
`--exclude=a,b` leaves areas out everywhere (the Today card too), and the file contains no path of your machine. Titles
are untrusted: the page builds its DOM with `textContent`, the inlined data has every `<` escaped, and a
Content-Security-Policy allows only the page's own inline script and style.

### 14e. A list I use again and again — works today

```vim
:Tasks list --effort=<=S --value=>=4 --sort=roi     " tune the dashboard to it, then press gl -> Save the current filter ...
:Tasks lists                                         " pick one of the lists
:Tasks list --list=small-and-good --prio=1           " run one, with an override
```

```sh
tasks lists save small-and-good --effort='<=S' --value='>=4' --sort=roi
tasks list @small-and-good
```

A list is a name for a filter and a sort order. Three are built in (`quick-wins`, `small-and-important`,
`unestimated`); keep your own in `setup({ lists = {...} })` (they live in your dotfiles) or save them from the
dashboard (they live in a state file on that machine). A list of the config shadows a saved one of the same name.

### 15. Who can do this — works today

```vim
:Tasks set my-area/some-slug actor=cdx
:Tasks list --actor=me
:Tasks list --actor=cdx --status=open --sort=prio-effort
```

`cdx` can be done by an AI session alone, `me` only by you (decisions, live tests, accounts, publishing), `pair` is a
draft by the AI and an answer by you. `--actor=me` also finds every `status: decision` task and every task tagged
`needs-user` without anything written, so the existing vault is filterable on day one; `--actor=none` lists what
nobody classified. `check` warns when a task written `cdx` waits on something only you can do
(`actor-cdx-waits-on-me`). A headless session that sets `status=doing` on a task that is for you gets a warning.
To write the derivable answers into the files once:

```sh
nvim --headless -u NONE -l scripts/tasks.lua migrate-actor            # dry run, writes nothing
nvim --headless -u NONE -l scripts/tasks.lua migrate-actor --write
```

Every other task stays empty on purpose: the share of empty ones is the meaningful number.

### 16. An undertaking with stages -- works today

```vim
:Tasks planfile my-area Ship the gateway --phases=clarify,build,ship --areas=my-area,other-area
:Tasks set my-area/gateway-config plan=my-area/ship-the-gateway phase=clarify
:Tasks plan --plan=my-area/ship-the-gateway
```

The plan file holds what only a human can justify: the goal, the boundaries, when it is done, the names of the stages.
It holds **no task list**: every task carries `plan:` and `phase:`, and the plan is drawn from them (two tasks edited
on two machines never collide). Stages follow `phase_order` as a soft hint; `--gate=hard` makes them a rule (a task of
a stage waits until the earlier stage is finished -- `list --ready`, `next` and the plan all see it). `check` catches a
task that names a plan nobody wrote (`plan-unknown`), another area than the plan lists, a stage the plan does not
list.

#### A project over several plans -- files, `check`, finishing and the command line work today; the editor takes `--project` too

Several plans can make one undertaking: "mobile apps for the app families" is one plan per app. The levels are fixed:
**project, plan, task** (the steps of a task are its subtasks). A project is a file `<area>/ROADMAP/projects/<slug>.md`
in the shape of a plan file (goal, definition of done, `areas`, `phase_order`, `status`); it holds **no list** either:

```yaml
# lib.nvim/ROADMAP/plans/lib-mobile.md
project: ALL/mobile        # a plan belongs to at most one project (an id or "[[mobile]]")
phase: apps                # optional: its stage in the project's phase_order
```

A task of the project itself (one that belongs to no single plan: "decide group B") says `project: ALL/mobile` instead of
`plan:`, never both (`check`: `task-plan-and-project`). `:Tasks set <id> project=ALL/mobile` writes it. The stages of the
project order its plans and own tasks softly: what is in a later stage follows what is in the nearest earlier one in
`next` and the plan. A hard gate across plans does not exist yet (`project-gate-soft`).

`check` catches a plan or task that names a project nobody wrote (`plan-project-unknown`, `project-unknown`), a stage the
project does not list (`plan-project-phase`, `project-phase`), a `phase:` without a project (`plan-phase-without-project`),
a project that is finished while the plan is not (`plan-project-done`, `project-done`), a task in an area the project
does not list (`project-area`), and a project that names a `project:` itself (`project-nested`: an overview project lists its parts with `includes:`). `tasks projects` shows each project with what it adds up to, `tasks plans --tree` the plans under it, and `--project=<id>` narrows `list`, `plan` and `estimate` to its tasks (`docs/COMMANDS.md`).

**Finishing.** The last task of the last open plan finishes the plan and then the project, as long as no task of the
project's own is open; a **parked** plan does not hold a project open (the message names it, and `check` then says
`plan-project-done` for it). A task of the project itself that is the last holder finishes the project, too. `done`
shows it in its preview (`closes_project`); by hand there is `plan-close` and `project-close`. A project nothing
finished is never closed by itself: an empty project stays until you close it. `tasks_nvim.projects.rollup` adds a
project up: plans (open, finished, parked), tasks (open, finished, its own) and the days still open.

#### Work that plays into other plans -- `touches`: the files and `check` work today

Some work belongs to one plan and helps others: a keyring in `appkit` is a task of the plan "keyring", and it plays into
the plans "mobile apps" and "cloud hub" as well. `touches:` says so, on a task or on a plan file:

```yaml
# appkit/ROADMAP/tasks/keyring-store.md
plan: appkit/keyring
touches: [ALL/mobile-apps, "[[cloud-hub]]"]   # plan ids or wikilinks, as many as you like
```

`touches` is a remark, never a rule:

| field | says | blocks? | keeps the plan open? | counted in the plan? |
|---|---|---|---|---|
| `plan` | the one plan the task belongs to | through the stages of the plan | yes | yes |
| `project` | the project a task belongs to without a plan | through the stages of the project | yes | yes |
| `blocked_by` | these tasks must be finished first | yes | -- | -- |
| `after` | should come after these tasks | no, a later stage only | -- | -- |
| `target` | the task a plan ends with | no | -- | -- |
| `touches` | plays into these plans as well | no | **no** | **no** |

A plan is finished by its own tasks only (`done` shows `closes_plan` whoever touches it); a plan may touch another plan
that touches it back, and a finished plan may still be named. `check` says `touches-unknown` (no plan of that id, open
or finished), `touches-own-plan` (a warning: the task's own plan, or the plan itself) and `bad-touches` (an entry that
is no id, an id twice, or the field on a learning path or a project); a `[[slug]]` that names no plan or several is a
link problem (`wikilink-dangling`, `wikilink-ambiguous`) like in `blocked_by`.

### 17. "This one should come after that one" -- works today

```vim
:Tasks set my-area/send-it after=[my-area/write-it]
:Tasks set my-area/small-fix order=1.5
```

`after` is soft: the task stays startable, it only moves to a later stage; a soft edge that would close a cycle is
dropped with a warning. `order` is a tie-breaker inside a stage (a fraction slots a task in without renumbering).
Tasks of one stage that name the same file in `refs` are marked `same-file`: they are not parallel work, and the plan
says which to do first.

### 18. Steps inside one task -- works today

```vim
:Tasks template --with-plan
:Tasks plan my-area --with-steps
```

A task may carry `## Plan` with checkbox steps (`- [ ] 2. validators -- Acceptance 2, 3`). The engine only reads the
progress ("2/4") and shows the steps with `--with-steps`; a step marked `(dropped)` is struck from the count.
Finishing the task ticks the open steps (written with the finish, so a failed finish leaves them open). With
`steps = { ask_finish = true }` ticking the last step in the buffer asks whether to finish the task. `check` hints
(never errors) at acceptance points no step refers to.

### 19. A hand-written handover that stays true -- works today

```markdown
<!-- GENERATED:plan scope=ship-the-gateway start -->
...
<!-- GENERATED:plan end -->
```

```vim
:Tasks plan --plan=my-area/ship-the-gateway --write=docs/HANDOVER.md
```

Only the block changes; the rest of the document keeps its bytes and its line endings, line by line. The first
`--write` also records on the start marker how the block was made (`plan=my-area/ship-the-gateway`, a `ready=1` view,
filters), so the refresh builds the same block later; two plans that share a slug are told apart that way, and a block
that cannot be told is skipped with the candidates named. Name the document once in
`setup({ chain = { marker_docs = { "docs/HANDOVER.md" } } })` -- for the headless CLI (an agent finishing tasks) in
`$TASKS_MARKER_DOCS` -- and every `done` refreshes its blocks (a stack finished in the dashboard refreshes them once);
when the plan's last task is done the plan is finished too, and its block becomes "Plan ... is done: 12 tasks, estimate
9.5 d, finished in 14 days". Blocks are not part of `check` or CI (a task change must not turn the pipeline red);
`plan --write=... --check` says whether one is out of date.

## Planned scenarios

These are designed and sized; until they exist, the "instead" column is what to do.

| Scenario | What it will do | Instead, today |
| --- | --- | --- |
| **Triage** | after a brain dump an AI proposes edges and groups, with one sentence of reasoning each; you accept one by one | 2 by hand |

The design lives with the author's notes; the tasks for it are ordinary tasks in the author's vault.

## Which command for which intention

| I want to ... | Command |
| --- | --- |
| capture | `:Tasks new <area> "title"` |
| capture with attributes | `:Tasks new` (form) or `new <area> "title" kind= prio= effort= tags= category= severity=` |
| change attributes | `:Tasks set <id> key=value ...` |
| say "A waits for B" | `:Tasks set <A> blocked_by=[<B>]` |
| set a task aside until something outside is there | `:Tasks set <id> waits_for=<key>` (parks it); `:Tasks waits`, `:Tasks list --waits-for=<key>`, `:Tasks release <key>` |
| see the work | `:Tasks list [area] [filters] [--sort=]` |
| see what is stale | `:Tasks list --stale=60`, `--stale=refs` |
| finish | `:Tasks done <id> [done_in=...]` |
| take a finish back (the task was not done after all) | `:Tasks reopen <id>` (headless `tasks reopen <id>`), never by moving the file |
| see what can be started, in what order | `:Tasks plan [area]`, `:Tasks list --ready` |
| decide what to start next | `:Tasks next [area]` |
| see how big something is | `:Tasks estimate [area]`, `--walk` to fill the gaps |
| attach a file | `:Tasks attach <id> <file>` |
| open or preview | `:Tasks open <id>`, `:Tasks preview <id>` |
| regenerate / verify overviews | `:Tasks index [--check]` |
| browse an area's folders | `:Tasks folder <area> [tasks\|roadmap\|backlog\|handover\|notes\|all]` |
| do all of this without an editor | `scripts/tasks.lua <verb> ...` |

## What goes wrong, and how you notice

| Situation | What you see | What to do |
| --- | --- | --- |
| a task file has broken frontmatter | it is listed as invalid; `check` names the problem | fix the file; one bad file never hides the others |
| two sessions edit the same task | `done` stops with "changed while it was being finished"; dashboard `s`/`p` skips the task | run it again after looking at the file |
| an export would replace a file | a dialog: "... already exists. Overwrite it?" | answer it; "No" keeps the file, `--force` skips the question |
| `TASKS.md` is your own file | "not a generated index": it is never overwritten | move it; the generated one gets the name |
| a `blocked_by` id does not exist | `check`: `blocked-by-dangling` | correct the id (ids are `<area>/<slug>`) |
| two tasks wait on each other | `check`: `blocked-by-cycle` (an error) naming the members; the plan leaves them out of the stages | remove one `blocked_by` |
| a learning path links into a neighbour repo (`../../../../Literatur/...`) that is not cloned on this machine | `check` gives one hint `link-repo-absent` per repo ("repo ../Literatur is not checked out: n link(s) ... unchecked"), no warning per link; `tasks ci --strict` stays green | clone the repo next to the vault to have the links checked; a file missing in a repo that is there is `path-link-missing` again |
| a task waits on a `parked` task | `check` warns `blocked-by-parked`; the plan marks it stuck and `next` never offers it. A task that is `parked` itself has the plan state `parked` and is no warning: a chain shelved on purpose | un-park the blocker or drop the edge |
| `next` says nothing can be started | "Still open: 4 for you, 6 blocked, 3 parked" -- not "all done" | decide what waits for you (`:Tasks list --actor=me`) |
| many tasks are parked and nobody knows why | "30 parked (25 waiting for mac)"; `:Tasks waits` lists the reasons | give the rest a reason (`set <id> waits_for=<key>`) or un-park them; `:Tasks release <key>` when the thing is there |
| no vault configured | "vault not found" | `setup({ vault = ... })` or `$TASKS_VAULT` |
| `--stale=refs` is slow | it runs `git log` per repo, synchronously | narrow with `--status=` first |
