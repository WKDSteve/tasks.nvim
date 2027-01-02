# Changelog

All notable changes to tasks.nvim. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/);
the version is not tagged yet (the repository is not published).

## [Unreleased]

### Fixed

- Three more calls of git start the installed program and never a `git.exe` of the working folder: the merge driver, the
  merge of two task files while pushing, and the version, hooks folder and hooks of `tasks commit`. Spec
  `tasks_start_argv_spec`.
- A long value in `tasks-vault.json` or `tasks/machines.json` is cut between two characters when a message names it. An
  `ä` at the limit showed as `�` in `tasks.hello`. Spec `tasks_shown_spec`.
- The text of a task, meeting, contact, report, rule, learning path or milestone over `body_bytes` (256 KiB) is cut
  between two characters in its document, and so in `bodies` and `meeting_bodies`. The limit is never passed. Spec
  `tasks_contract_cut_spec`. The text of a competence (16 KiB in `competences`) as well.
- A foreign word in a message is cut between two characters too: an unknown area of `path_from_draft` and
  `contacts_import`, a column of a CSV, the version of a vCard, a time zone of a calendar, the class of a checklist, an
  error of ai-desktop, a failed command of `scripts/tasks-html.lua`. Half a character went out in the text of
  `tasks check`. Specs `tasks_message_cut_spec`, `tasks_html_spec`.
- `tasks-export/1`: the schema and the TypeScript types declare `tags` of a report (`tasks.reports`, `tasks.report`);
  the engine already gave them, so a document with a tagged note broke its own schema.

### Added

- Attachments on a calendar entry. Each entry can carry files (screenshots and others), bound to a **stable key**
  `aid` the engine assigns the first time one is attached — not the running place `#n`, so the binding survives a move
  or an import that rewrites the line (`time_entries.merge` keeps the `aid` of the entry it replaces, so an import
  never unbinds an attachment; only `time_detach` removes one). The files lie in a folder of their own per entry,
  `<area>/<TIME|STUDY>/assets/<aid>/<kind>/<name>`, and stay in the vault. Ops `time_attach` (`from: upload`, a file
  the caller hands over; `name`, `kind` default `screenshot`, `exact`, `if_match`) and `time_detach` (`id`, `name`,
  `kind`). `tasks.time_entries` carries `aid`? and `assets`? (`{ name, kind, link }`, the link vault-relative) per
  item, both additive. Capabilities `time_assets`, `time_attach`, `time_detach`. Schema `TimeAsset`; golden
  `time-entries`; contract mutations.
- Worklog fields on a calendar entry: `project` (a claim/slug, e.g. `xdu-migration`), `case_kind` (`sap` | `cs`) and
  `case_flow` (`handover` | `fts`). They ride in the braces of the day line (`{project=… case_kind=… case_flow=…}`),
  are optional and need no migration, and are written and read by `time_add`/`time_set` (`--project`, `--case-kind`,
  `--case-flow`; an empty value clears one). `project` and the case fields count in an entry's check sum only when it
  names them, so the sum of every entry without them is unchanged. `tasks.time_entries` carries the three fields per
  item; `tasks.time_stats` gains `projects` (the hours per project, most minutes first, with the minutes per type) and
  `cases` (the hours per case kind and flow). `tasks time summary [--month=YYYY-MM] [--by=project|case]` sums the hours
  per project or case for a window (and `time stats` lists the projects and cases too). Capabilities `time_projects`
  and `time_cases`. Specs `tasks_time_worklog_spec`, golden `time-entries`/`time-stats`.
- How a plan grew, day by day: `tasks.plan_history` gives its tasks and the finished ones for every day on which a figure
  changed, for an open or a finished plan (capability and method `plan_history`). The day a task joined on comes from the
  history of the vault, without one from `created`; `basis` says which. Spec `tasks_plan_stats_spec`.
- `tasks plan-stats` answers a large plan in about 2 s instead of 15 s (325 tasks, a vault of 12 400 commits). The figures
  are the same. Spec `tasks_plan_stats_spec`.
- A finding of the kind `usage` (testing.nvim: a function that is used often and that no spec names) becomes a `task`, not a
  `bug`. Its acceptance asks for a spec or a reason why none is needed, its text names function, place and numbers. Spec
  `tasks_intent_usage_spec`.
- A new plan asks for a line `Cloud:`: a hint in `## Ziel und Abgrenzung` names its two forms, whether the undertaking
  touches access through a server (rule APP-16) and what is decided about it now. Not in a plan of the learning template and not in a
  project. Spec `tasks_plans_spec`.
- The self check of a learning path, question by question: `tasks learn questions` lists what is due today over all paths,
  `tasks learn answer <path> <key> --known|--missed` writes the answer down (capability `learn_questions`,
  `tasks.learn_questions`, the operation `question_answer`). A missed question comes again the next day, a known one after
  1, 4 and then every 12 weeks. Indented lines below a question are its answer. Spec `tasks_question_answers_spec`.
- A learning path can have a day it is aimed at: `due: 2027-01-05` in its head, set with `tasks set <path> due=` or
  `path_set` (capability `path_due`). `tasks.paths` and `tasks.path` say the days left and the hours a week the open
  planned hours take until then (`due_plan`), `tasks.learn_history` whether the pace of the last weeks is enough
  (`due_outlook`: `in_time`, `tight`, `late`). A path without hours or a forecast gets no figure. Spec
  `tasks_path_due_spec`.
- `check` hints at levels of a learning path whose badges are the same picture (`level-badge-same`), also when two SVG
  files differ only in what is not drawn (title, `aria-label`). Spec `tasks_badge_same_spec`.
- `tasks notes-index [area]` writes a generated table of an area's notes (`ROADMAP/nachschlagewerke/README.md`), `note-new`
  keeps it up to date, and `:Tasks notes [area] [words] [--tag=]` lists the notes in the editor. Spec
  `tasks_notes_index_spec`.
- A plan that is finished gets a milestone of its own, `<area>/plan-<slug>`, reached on that day, so its end stands on the
  timeline (capability `plan_milestone`). None when a milestone names the plan already, or with `milestone: none` in the
  plan (`tasks set <plan> milestone=none`). Spec `tasks_plan_milestone_spec`.
- A task can name files in the folder of a sync service: `cloud_refs: [dropbox:Projects/plan.pdf]`, the word of the
  service and a path below its folder (capability `cloud_refs`). `new` and `set` take it, the contract hands on the
  entries that are one, `check` reports the others as `bad-cloud-ref`. Nothing that could leave the folder is one.
  The engine neither looks for the folder nor reads a file. Spec `tasks_cloud_refs_spec`.
- The snapshot names the conflict copies of a sync service among the files it lists, in `sync_conflicts` (`file`,
  `original`, `original_there`; capability `snapshot_sync_conflicts`). The field is left out when there is none; it
  comes from the listings the snapshot makes anyway. Spec `tasks_sync_guard_spec`.
- `tasks.report_named_by` takes `finished` (capability `report_named_by_finished`, `tasks report-named-by --finished`):
  the finished tasks that name the document too, behind the open ones, each with `status: done`.
- `tasks.activity` with `by: session` takes `commit_times` (capability `activity_extra_commits`): commit times of the
  caller, of the code repositories say, count in the sessions beside the commits of the vault; made and finished stay
  what the vault says. Spec `tasks_activity_sessions_spec`.
- `tasks.learn_evidence` also gives what a path delivers as a whole, the bullet `**Ergebnis-Artefakt:**` of its
  `## Ziel und Kompetenzstufe`, as an item with `head: true` (no `index`, no stage).
- A task of the contract names the machines its commits were checked on (`checked_on`, capability `checked_on`), read from the
  run history of testing.nvim; `show` prints it. Spec `tasks_checked_on_spec`.
- Decisions of AI sessions, to be gone through later: `tasks decision add|list|show|answer`, one file per decision under
  `<area>/ROADMAP/decisions/`, the document `tasks.decisions` and the operations `decision_add` / `decision_answer`
  (capability `decisions`). An answer that differs from what was done leaves a follow-up and undoes nothing; a decision
  never grants a permission, a deletion or a release. Spec `tasks_decisions_spec`.
- `:Tasks intent` takes the modes `ai-draft` and `agent` of `wkd-intent/1`. `ai-draft`: a model drafts title, summary, acceptance
  and estimates after a question, area, kind, tags, refs and context stay the finding's; without a draft the plain form opens.
  `agent`: the task, once created in the form, goes to `:Tasks agent` with `mode=prefill`. The command line, the API and the
  handshake stay at `form`. Spec `tasks_intent_modes_spec`.
- `tasks next --machine=<id>|here` lists the ready tasks that suit one of your machines, by a file of your own outside the vault
  (`$TASKS_MACHINES_FILE`, else `<config>/tasks/machines.json`, schema `tasks-machines/1`): area, `on-workstation` /
  `not-on-workstation`, the new tags `needs-windows`, `needs-linux`, `needs-macos`, size and model. `--why` gives the reason for
  every other open task, `--json` is short for `--format=json`, `--format=list` prints a list to send to a machine without the
  vault, never with anything of an area that is not public. Contract capability `next_machine` (`machine` and `why` of `next`).
  Spec `tasks_next_machine_spec`.
- `tasks models` shows the rule about AI models of this machine ("prefer Opus, no Fable") and what it comes to, `models set "<text>"`
  and `models clear` change it, `--format=json` is for programs. `agent-brief` quotes the rule. A full model name in `model:` or
  `--model=` (`claude-opus-5-6`) counts as its family. Needs `lib.nvim.model_rule`. Spec `tasks_models_spec`.
- `report_named_by` (capability of the same name, CLI `tasks report-named-by <area>/<name>`): the documents and open tasks whose text
  names a report or a reference work, by its id or by a link to its file. A call of its own; finished tasks are not read. Spec
  `tasks_report_named_by_spec`.
- Optional field `model` on a task: the recommended model family (`fable`, `opus`, `sonnet`, `haiku`, `gpt`, `gemini`, `local`;
  another single word is kept and `check` hints `unknown-model`). `new --model=`, `set <id> model=`, `show`, the write door.
  `list --model=a,none` matches exactly, `next --model=m` offers the tasks recommended for `m` or without a recommendation.
  Contract capability `task_model` (`model` of the task entries and finished items, parameter `model` of `list` and `next`).
  Only a hint: nothing else depends on it. Spec `tasks_model_field_spec`.
- `done` writes on which machine a task was worked on (`worked_on`, a list, from its claims: `on`, else `host`; nothing without a claim) and on which it was
  finished (`finished_on`); `--worked-on=`, `--finished-on=` and `set` say it by hand, also on a finished task, `unclaim --worked`
  writes it when a task goes on elsewhere. A machine is a name (`$TASKS_MACHINE`, else the host name), never an address.
  `list --done --machine=`, `activity --machine=`, `tasks machines` and the contract (capability `machines`: the method
  `machines`, the parameter `machine` of `finished` and `activity`) count by one rule. Spec `tasks_machines_spec`.
- A vault in the folder of a sync service (OneDrive, Dropbox, Syncthing, ...): the conflict copy of a file is no task any more
  (it was one of its own, also in `next`), `check` names it (`sync-conflict`). `alpha (1).md` and `alpha-<COMPUTER>.md` count as
  copies only beside the original and with the same title and `created`. While a copy lies beside a task, `set` and notes work
  with a warning; `done`, moving, renaming, reopening, deleting and attaching the first file are refused. A task file that is
  only online is not read, not downloaded and not written (`file-online-only`), and `list` gives that reason. `check` warns about
  a Git folder in such a folder (`sync-git`). Limits: `docs/ENGINE.md`, "A vault in the folder of a sync service". Spec
  `tasks_sync_guard_spec`.

### Changed

- `tasks.milestones` takes about half the time in a large vault, with the same answer: the Backlog is listed once instead
  of twice, and all tasks are read only when a milestone names a plan or a project. Spec
  `tasks_milestones_settle_cost_spec`.
- The tree badges open an index file only when it changed since the last read, and listing the areas of a vault no
  longer asks twice about what the directory listing already named.
- `check` (and so the vault gate) parses the tree of a learning path once per body instead of once for every time it asks
  for the paths. Spec `tasks_check_path_parse_once_spec`.

### Fixed

- `--commit` (of `new`, `done`, `reopen`, `rename`, `path-new`, `plan-close`, `project-close`) no longer reports success
  without a commit when git ignores a file the command wrote, and no longer commits the removal of a task whose
  finished file is ignored: nothing is committed, exit 1, the files are named and kept. `commit` names the ignored
  `.md` files below a named folder. Spec `tasks_write_commit_ignored_spec`.
- A writer that waited for the lock of a folder task while `done` or a move took the folder away (`set` and the like)
  no longer leaves the folder behind, empty. Spec `tasks_lock_leftover_spec`.
- `plan-close`, `project-close` and `path-close` take the file away under its lock too. Spec `tasks_write_race_spec`.
- With more than one finished file of an id, `reopen`, `set` and `show` take the one finished last, not the oldest.
  Spec `tasks_find_done_newest_spec`.
- `commit` (and `done --commit`) no longer fails on a path that was `git add`ed and is gone before its first commit; the
  leftover entry is taken out of the staging area with the commit. Spec `tasks_vault_commit_gone_spec`.
- `reopen` takes the finished file away under its lock and only as it was read: a `set` of its CI state or a line of
  the editor written meanwhile is no longer dropped. Spec `tasks_write_race_spec`.
- A move of a task looks at and takes away its file under the file's lock too, so a `set` at the same moment is not
  lost or doubled. Spec `tasks_write_race_spec`.
- `done` takes the lock of the task file, as `set` does: a `set` between its last look and its write put the file
  back into `ROADMAP/` beside the finished one, and both answered success. Spec `tasks_write_race_spec`.
- `:Tasks new` from a draft or a form and the answers of `:Tasks agent` write into the vault they were asked in, also when
  another vault is current by then; a private vault asks before the excerpt of marked code goes in.
- `chapters_set` keeps a chapter title longer than 300 characters when its cut form of `tasks.chapters` comes back
  unchanged; before, the rest of the title was lost.
- Undoing `chapters_set` also works when a chapter title before was longer than 300 characters (the `inverse` carries
  `restore`); and the buffers of a task are reloaded after an answer of `:Tasks agent` also when another vault is current.
- `next --format=list` asks about `effort` and `model` as it asks about a title.
- A draft of a model may not hold the Arabic letter mark, the Mongolian vowel separator or tag characters.
- A Markdown file with NUL bytes (half written by a crash or a sync) was changed and finished like any other, which sealed the
  loss. `check` names it (`file-damaged`) and nothing writes over it.
- `merge-driver install` took a `.gitattributes` it could not read (only online) for empty and wrote over the lines of the
  vault; no file that is only online is written over now. `merge` refuses a member with a conflict copy beside it before it
  writes anything, instead of stopping half way. The copy of the generated `TASKS-<COMPUTER>.md` is
  seen, `check` warns about other files that may be one (a report, a `README`), and `check` no longer calls a UTF-16 attachment damaged.
- A file that changes between the reading and the writing of `set` or a text edit (a sync service holds no lock of ours) is no
  longer overwritten: the write is refused as a conflict.
- `list` gave a task file that could not be read (in use by another program, too large) the reason "missing or unknown status".
- A move in the working order (`:Tasks order`, `reorder` with `basis: "work_order"`) no longer writes tasks of other areas, and as
  a rule it writes the moved task alone. It was judged in the group of the plan, over the whole vault: moving one task numbered
  up to 50 others, or was refused because the neighbour had another status or stage. The operation takes the `area` (capability
  `reorder_area`) and refuses that basis without it; `basis: "plan"` is as before. A task without an `order` has a place reckoned
  from due date, value per effort, effort and name, so a number fits between two of them. A claim of somebody else is in the way
  only on a task that would be written. Spec `tasks_reorder_area_spec`.
- Two chats of the same name on two machines no longer renew, give back and pass each other's claims: a claim whose machine and
  chat both differ from the caller's is somebody else's, and the refusal names its machine and its end. A chat started again on
  its machine keeps its claim. Spec `tasks_claim_same_name_spec`.
- A tree view shows the counts of open tasks in a vault behind a symbolic link however it was opened: in the working directory (which
  comes with its links resolved) they were missing. Spec `tasks_linked_badges_spec`.
- A vault or an area that is a symbolic link to a private one (`new.private_vaults`, `new.private_areas`) is private too: the code
  excerpt of `:'<,'>Tasks new` was written there without the question.
- `vault_rules` with a folder that is a symbolic link apply in it (the working directory comes resolved, the rule as it was written);
  a rule that only matches through a link does not take a folder from a private vault (`new.private_vaults`). Spec
  `tasks_linked_rules_spec`.
- With `$TASKS_VAULT` or `setup({ vault })` on a symbolic link the question after the last ticked step, the actions of a tree view and
  the area of the current buffer or working directory (`:TasksVault`) know the task and the area again. Spec `tasks_linked_ids_spec`.
- In a vault reached over a symbolic link (or a junction) a window follows its task when the file moves, an open buffer is read
  again after a change, `sheet-run`, `touches` and `agent` take the task or the plan of the current buffer, an attachment's link
  goes to the cursor and not to the clipboard, and a preview file is deleted with its buffer. Spec `tasks_linked_buffers_spec`.
- A move or `done` in a clone no longer fails on a host without `vim.mpack` (the web variant of tasks-desktop, "attempt to
  index a nil value (field 'mpack')"): such a host keeps no index of link targets, the links follow as in a vault without git,
  and nothing is written into the git folder.
- A ticked entry of `:Tasks checklist` is dimmed from end to end: its day and its tags kept their own colours.
- Finishing several tasks that link to each other in one request no longer refuses the later ones as "changed since it was
  read": the links an earlier operation mended are followed as for `move_area`. The entries of `done`, `reopen` and `attach`
  name those writes as `versions` too.
- Moving several tasks that link to or name each other in one request no longer refuses the later ones as "changed since it was
  read": what an earlier move of the request wrote is followed, a change of somebody else is still a conflict. The entry of a
  move names those writes as `versions` (capability `move_versions`), and its `inverse` holds the version the request left.
- `<C-e>` in the task form puts the emoji behind `Icon: ` and not between the colon and the blank. The sheets
  `tasks.form-icon` and `tasks.form-icon-missing` drive the key with the real emojis.nvim and without it.
- `claim`, `unclaim` and `list` in a vault that shares its claims no longer fail when `origin` does not answer in time (on Windows git's
  network helper kept the pipes open, and the wait gave nil): the claim holds on this machine and the note says why. A command that
  writes a claim waits 30 s for `origin`, one that reads 10 s.
- Reading a repository or a vault with git starts no program its own configuration names (with a lib.nvim that has
  `lib.nvim.git.safe`); `commit`, `add` and `push` keep the hooks and filters. `tasks_nvim.git_cmd`, spec `tasks_git_read_spec`.
- A vault in a folder that is really called `$NAME` (with that variable set) is listed as itself: moving, promoting or deleting a
  checklist entry takes its attachments along, `rename` follows a name through the calendar, and a contact with attachments is not deleted.
- `--vault=.` and the vault of a linked worktree are the working directory, also when a folder on the way is called `$NAME`.
- On Neovim 0.11 a file with a NUL byte in the tree (a picture) no longer ends a command with `--commit` in `E976`, nor does a
  calendar file with one in a UID.
- A code reference, `:Tasks sheet-run` and the jobs for the agent name the repository and the vault they are about, also when a
  folder on the way is called `$NAME`.
- `--to=file:<path>` asks before it replaces a file also when the value of a variable in the path holds another `$NAME`, and when
  the path cannot be resolved.
- `Backlog/README.md` keeps one heading per section: git's `union` left `## TASKS (n)` several times, each with a part of the
  rows and a wrong count. `done`, `reopen`, `tasks commit` and `tasks push` put the rows of a section under one heading, each once,
  the newest first. `reopen` finds a row below a second heading. `mutate.readme_tidy`, spec `tasks_readme_tidy_spec`.
- That tidying touches the index sections only: code blocks, other tables, text and headings with more words stay as they are,
  and a table with an aligned separator counts as one. Spec `tasks_backlog_merge_spec`.
- `tasks push` no longer replays the commits it carried when it brings the checkout to the remote: the replay could leave a local
  commit that doubled a section of the Backlog index again, which the next push sent once more. A commit that could not be picked
  is not dropped.
- `tasks push` fetches and tries again also when a pre-push hook notices the moved remote before git does ("is not an ancestor of
  HEAD"), and when a fetch finds `origin/main` locked or moved by another session; both within `--attempts`. Spec
  `tasks_vault_push_overtaken_spec`.
- A link or an image in an inline code span of a learning point (`` `![](…)` ``) is text: it is no picture or link of the point, and
  `check` no longer says `path-image-outside`.
- `attach.screenshot_dirs` and `--latest=<folder>` expand `~` and variables themselves, once, also with a lib.nvim that takes a folder
  as it is named; `:checkhealth` names the same folders.
- `done_preview` takes `by`: a task the caller claimed itself can be previewed, and so finished.

### Added

- `tasks badge-new <area>/<slug>` puts four standard badges (bronze, silber, gold, siegel; SVG) into `assets/badges/` of a
  learning path and prints the rows for `## Level`; a badge that is there already is kept. Spec `tasks_badge_new_spec`.
- `tasks-export/1`: method `claims_refresh` (capability `claims_refresh`) asks `origin` for the claims of other machines, so an app
  that stays open sees them. It only fetches, at most once a minute for all processes of a clone, and answers with the age of what is
  known when `origin` cannot be reached. Spec `tasks_claims_refresh_spec`.
- A learning path can be part of a plan: `plan:` and `phase:` in its frontmatter (`path-new --plan= --phase=`, `set <path> plan=…`,
  `path_new` / `path_set`; additive, capability `path_plan`). `plan:` and `project:` may stand together. The plan shows its
  learning paths with their progress apart from its tasks (`plan --plan=<id>`, `plans[].learning_paths` of the snapshot); an open
  path of an earlier stage is a hint. A plan closes with open paths and names them (`paths_open`). `check` finds an unknown plan,
  a stage the plan or project does not list and a stage without either. `phase:` in a path is no `path-no-stages` any more.
- `reorder` of `tasks-ops/1` takes `basis` (additive, capability `reorder_basis`): with `work_order` the tasks a move has
  to number get their numbers in the order `tasks.work_order` lists them, as `:Tasks order` does it, so a first drag in
  that list moves one task and leaves the others where they were shown; the `inverse` of the move carries it. Without it
  nothing changes.
- `tasks.activity` by session names the tasks a session made and finished (`created_ids`, `finished_ids`, at most 200 each,
  capability `activity_session_ids`). With `commits: true` (`tasks activity --commits`) the rows and the sum have the commits of
  the vault, counted by the day of each commit; the sum by session has them without asking (capability `activity_commits`).
- `:Tasks order <area>|all` shows the open tasks in the order to work through them in a float (what `tasks order` prints):
  `<CR>` opens a task, `J` / `K` move it (the field `order`), `v` takes the other variant.
- Contract method `work_order` (`tasks.work_order`, capability `work_order`): what `tasks order` prints, as a document; a held task
  carries its reason as a code (also in `tasks order --format=json`).
- A project can be the overview of others: `includes: [<area>/<project>, ...]` in its file (`tasks set <id> "includes=[...]"`).
  `tasks projects` counts the learning paths below it, each once, and shows the nesting; its generated table lists the sub-projects
  and renews itself; `project-close` waits for them; `check` finds a missing or circular one. `tasks_nvim.includes`, spec
  `tasks_project_includes_spec`.
- Contract: `snapshot.projects[]` carries `includes`, `with_included` and `included_by`, and `project_set` takes `includes`
  (capability `project_includes`).
- `tasks learn export --to=<folder> [--area=] [--paths=] [--remove=] [--dry-run]` takes the study time, the learning paths
  with their files and the competences out of a vault, as a vault of its own. Cases are removed, links out of the export become their label, a promoted point
  gets the tree of its task back; everything left out is named. `tasks_nvim.learn_export`, spec `tasks_learn_export_spec`.
- `tasks order` keeps a place set by hand (`order`, a drag in the apps) among tasks of the same priority, names who a task is
  for and who has claimed it, takes `--actor=`, and lists a task whose `start` has not come apart. An unknown `--first-plan` is
  an error, and an `after` to a parked task or a decision no longer holds a task back.
- `require("tasks_nvim").autocreate(ctx)`: another plugin hands over what it found (a failed test, a finding) and the form of
  `:Tasks new` opens filled in, on request drafted by a model; open tasks with the same ref or nearly the same title are named.
  Nothing is written before `<C-s>`. `ui/autocreate.lua`, spec `tasks_autocreate_spec`.
- `:Tasks activity [week|month|<from> [<to>]] [--gap=] [--area=]`: the figures of `tasks activity` and the sessions of a period in a
  float; `p` and `n` turn to the period before and after. `ui/activity_cmd.lua`, spec `tasks_activity_cmd_spec`.
- `done` and every write that can finish a member of a milestone list a Backlog folder once instead of once per member
  (`milestones.settle` runs in one read scope). Spec `tasks_milestones_settle_cost_spec`.
- `done`, `reopen`, `move`, `rename` and `folderize` no longer read every file of the vault to find the links to the moved one: an
  index of the link targets lies in the git folder of the checkout, and a file is read only when its times, size or file number
  changed. `tasks_nvim.link_index`, spec `tasks_link_index_spec`. Task
  `tasks.nvim/relink-follow-kosten-beim-verschieben-kalt-messen-und-bei`.
- Claims on every machine: a vault with `claims.json` (`{ "schema": 1, "share": "origin" }`) keeps each claim as a git ref
  `refs/claims/<area>/<slug>` on `origin` too. `list`, `show`, `next` and `busy --fetch` show the claims of other machines, `claim`
  and the writes refuse them like local ones, `unclaim`, `done` and the end of a claim take them away everywhere. Without the
  file nothing changes. `tasks_nvim.claim_refs`, specs `tasks_claim_refs*_spec`. Task
  `tasks.nvim/claims-ueber-rechner-hinweg-sichtbar-umsetzung-der`.
- `tasks-export/1` (additive, capability `history_events`): `tasks.history` carries `events`, the days a plan or project was
  finished and a stage of a plan was emptied. `tasks_nvim.history_events`, spec `tasks_history_events_spec`. Task
  `tasks.nvim/zeitreise-meilenstein-ereignisse-je-tag-plan-erledigt-phase`.
- `tasks-export/1` (additive, capability `activity_sessions`): `tasks.activity` with `by: session` and `gap` names the working
  sessions from the commits of the vault (`tasks activity --by=session --gap=`). `tasks_nvim.activity_sessions`, spec
  `tasks_activity_sessions_spec`. Task `tasks.nvim/activity-sessions-aus-dem-git-verlauf-des-vaults`.
- `tasks-export/1` and `tasks-ops/1` (additive, capability `chapters`): `tasks.chapters` names the recordings of a task,
  plan, project, path, meeting, contact or checklist entry with their chapters from `<name>.chapters.vtt` (WebVTT), and the
  operation `chapters_set` writes them. `tasks_nvim.chapters`, spec `tasks_chapters_spec`.
- `tasks-ops/1` (capability `board_external`): `board_save` with `format: external` takes the endings `.drawio`, `.kra`, `.one`,
  `.png`, `.rnote`, `.svg` and `.xopp` (before: any ending but a page's, and no `.svg`), and no new board writes over a preview
  or a picture board of the same name. Task `tasks.nvim/board-format-external-board-save-nimmt-die-datei-einer`.
- `tasks-ops/1` (additive, capability `time_log`): the operation `time_log` begins a calendar entry from the log short
  form (`10:30 Fall XY beginnen #sap-1`, `Pause`) and ends the running one there; its inverse is `time_remove` with
  `previous`. In the CLI `tasks time log`. Spec `tasks_time_log_spec`.
- `tasks-ops/1` (additive, capability `time_log_entry`): the answer of `time_log` has `logged`, the entry as it is written (rounded
  `start`, `end` or `open`, `type`, `title`, `tags`) and in `ended` the running one it ended; a dry run says the same, so a page can
  show what a line would do. `time_log` takes `end` too. Spec `tasks_time_log_spec`.
- `tasks rename` renames a learning path too: `point:`, `refs`, learning point arrows, `requires`/`touches`,
  `includes:`, the `path=` of calendar entries and the relative links follow. Spec `tasks_path_rename_spec`.
- `:Tasks learn` shows the links of a learning point as their labels. A line that wraps because of its targets is hidden
  and its text with the labels stands in its place, wrapped to the window; the line of the cursor shows the text as
  written, so a target can be followed with `gx`. The buffer and the file stay as they are. New `mdlinks.inline`,
  module `ui.learn_links`, spec `tasks_learn_links_spec`. Task
  `tasks.nvim/lernbaum-in-neovim-links-eines-punkts-als-labels-zeigen`.
- `:Tasks intent [file]` takes a `wkd-intent/1` in the editor (file or clipboard): the filled form of `:Tasks new`,
  or the task it names.
- A generated `## Zeitplan` is made anew when a point changes (`node_set`, `done` of a promoted task); `node_set`
  takes `h` and `done_h` (with inverse, `tasks point --h= --done-h=`); the nodes of `tasks.path` carry `h` and
  `done_h` (capability `path_hours`).
- `tasks order <area>`: the open tasks in working order (edges, then priority or value per effort), with the reason.
- `tasks-ops/1` (additive, capability `path_xp`): the operation `path_xp` writes the XP of several points and the rewards of the
  levels of a learning path in one go, all or nothing, with an inverse of its own; a reward granted already is not
  replaced. `paths.set_xp`. Spec `tasks_path_xp_spec`. Task `tasks-desktop/ki-vorschlaege-xp-und-belohnungen`.
- `tasks release-notes <repo>@<vX.Y.Z>`: the tasks whose `commits=` lie between the previous release tag and this one
  (from the local checkout), and the plans and projects whose `release:` names the tag. `--format=json` follows
  `schemas/tasks-release-notes/1`. Without a checkout or the tag it ends with exit 2. Spec `tasks_release_notes_spec`.
- `tasks-ops/1` and `tasks-export/1` (additive, capability `path_questions`): the operation `path_questions` adds questions to
  `## Selbstcheck` of a learning path or takes some out (each the inverse of the other), and `tasks.path` names the questions
  there are and how many there should be (`self_check`). A question may come from a model: it is written as one line that
  opens no section, list, code block or comment; one written by hand that would not come back as it is is not taken out.
  `tasks_nvim.selfcheck`, `paths.set_questions`. Spec
  `tasks_selfcheck_spec`. Task `tasks-desktop/ki-vorschlaege-selbstcheck-fragen`.
- A contact takes attachments: `attach`, `folderize` and `board_save` accept a contact id, `CONTACTS/<slug>.md` becomes
  `CONTACTS/<slug>/<slug>.md` with `assets/` beside it. No document changes (`assets` was in the entry already). The
  conversion to the folder form (tasks, plans and meetings too) now holds the lock of the file, so a change made at the
  same moment is not lost, and a failed `attach` no longer puts an old text over a newer one; `contact_delete` looks for
  attachments under the lock; links in and to contact files follow a file that moves. Spec
  `tasks_contact_attach_spec`. Task `tasks.nvim/kontakte-anhaenge-attach-folderize-und-ordnerform-in-den`.
- `tasks-export/1` (additive, capabilities `time_type_list`, `time_types_edit`): the types and categories of `time-types.json` can be written.
  `tasks.time_type_list` reads them with the version of the file; `time_type_set`, `time_type_remove`, `time_category_set` and
  `time_category_remove` make, change, hide and remove one, only on that version and all or nothing. A file with a fault
  is not written, what is used is not removed, `details.field` names the field refused, and `affected` says which entries count otherwise afterwards. In the CLI
  `tasks time types`, `tasks time type|category add|set|remove`, in Neovim `:Tasks time types`. Specs
  `tasks_time_types_write_spec`, `tasks_time_types_cmd_spec`. Task
  `tasks.nvim/eigene-zeit-kategorien-und-zeit-typen-anlegen-und-aendern`.
- `tasks-export/1` (additive, capability `time_custom_types`): a vault can have calendar entry types and categories of its
  own and hide built-in ones, in `<vault>/time-types.json` (`tasks_nvim.time_types`). A category gives the effect (`counts_as`: work,
  break, absence, none), a type may differ. Figures, categories, overlap, cover, the iCalendar reader, `time_add`, `time_set`,
  the import and `:Tasks time` know them; `time_types` and `time_categories` list them (`custom`, `mark`, `counts_as`,
  `colour`, `hidden`), and `TimeKnownType` is a word pattern now instead of a closed list. Without the file every document is what it was. A wrong entry
  is left out (`check`: `time-types-invalid`), the file is read up to 64 KiB, no link followed. Specs
  `tasks_time_custom_types_spec`, `tasks_time_custom_callers_spec`. Task
  `tasks.nvim/eigene-zeit-kategorien-und-zeit-typen-aus-time-types-json`.
- `tasks merge <target-id>|--new=<area> "<title>" <id>...` folds acceptance tasks into one collection round (rules of
  `TOOLS/abnahme-merge`; members and target must share their machine tag, the points go into `## Akzeptanz`, cycles are
  refused, a `search-repos` line per member names the test sheets to look for): acceptance word for word with its origin, waiting tasks repointed, members finished with
  `done_in` and no plan closed, a note in every touched plan; everything judged before the first write, `--force` only
  with `--note=`, the same call continues one that stopped (with the plan notes the first one owed; a member whose
  acceptance changed since is refused instead of finished). Boxes count with every list marker (`*`, `+`, `1.`). Spec `tasks_merge_spec`. Task
  `tasks.nvim/tasks-merge-abnahmen-in-eine-sammel-runde-als-eingebauter`.
- `tasks-export/1` (additive, capability `check_etag`): a `tasks.check` finding about an open task carries its `etag`, the
  version the `snapshot` of the same `rev` lists, so a client can tell whether the finding still holds without having
  read the list. A finding without a task, or about a finished one, has none. Spec `tasks_contract_spec`.
- `tasks-export/1` (additive, capability `checklist_class`): `tasks.checklists` items and `tasks.checklist` `list` always carry
  `class`, the `class:` of the list's `list.md` as written (`internal` when the key is missing, an empty or unknown value
  passed on unchanged; an unreadable or broken `list.md` reads as `""`, never as `internal`). No operation writes it; `check` warns `checklist-bad-class` outside public/internal/private.
  Spec `tasks_checklist_class_spec`.
- `tasks-export/1` (additive, capability `history_dimensions`): a row of the series `_Telemetry/history` and a point of
  `tasks.history` also count the open tasks by `by_kind`, `by_prio`, `by_actor`, `by_effort` (`XS`..`XL`, `days`),
  `by_value` and `by_severity`, `none` for a task without the field, so a front end can follow every field of "Aufteilen
  nach". Older rows stay readable: a point has the figures only when every row it sums has them (never made-up zeros),
  and the first record after the update writes a new row per area. An engine older than this reads such a row as a
  broken line. Spec `tasks_history_spec`. Task
  `tasks.nvim/verlaufsreihe-zaehlt-auch-je-art-prioritaet-wer-aufwand-groe`; the app side is a task of tasks-desktop.
- `tasks-ops/1` (additive, capability `path_from_draft`): the operation `path_from_draft` { area, text, slug? } makes a
  learning path from the text of a draft, what `tasks path-new --from` does, so tasks-desktop and the web variant can offer
  it. A draft with findings is an answer (`outcome` `blocked`, `draft.findings` with line, code, severity, message), never
  written, also without `dry_run`; marked points become tasks (`draft.tasks`). An engine older than this refuses the
  operation. Spec `tasks_path_from_draft_op_spec`. Task `tasks.nvim/path-new-from-ueber-den-vertrag-tasks-ops-1`.
- `:Tasks web` opens `tasks.html` of the tasks-web checkout (`open.web_dir`, else `$REPOS_DIR/tasks-web`) in the system
  browser; a missing checkout or file is told. Spec `tasks_open_app_spec`. Task
  `tasks.nvim/tasks-web-tasks-html-der-web-variante-aus-neovim-im-browser`.
- `tasks-export/1` (additive, capability `time_types`): one more calendar entry type, `administrative`
  (Administratives), of the category `work_time`, counting as work time without lowering the target, summed apart in
  `by_type`. An engine older than this reads such a line as a broken one and rejects a `time-blocks/1` document or an
  operation naming the word. Task `tasks-desktop/neuer-arbeitszeittyp-administratives`.
- `meeting_bodies` (`tasks.meeting_bodies`), additive to `tasks-export/1`: the text of the meeting files, a page at a
  time, with title, day and the place of the transcript, for a reader that searches it. Capability `meeting_bodies`.
- `:Tasks time [<area>]`, `:Tasks time add` and `:Tasks time end`: the calendar entries that are no meetings in the
  editor. A window with the sums per type, an entry added (`now` begins an open one; the type is named or picked from the
  engine's `time_types`), the open entry ended. Spec `tasks_time_cmd_spec`.
- `tasks plan-stats <area>/<slug>`: how a plan grew. Its tasks at the start, those that came later, and how many are
  done, begun and open, per stage, from the git history of the vault; as text or `--format=json`, also for a finished
  plan. Without a history (no repository, a shallow clone) the figures of today. Spec `tasks_plan_stats_spec`.

### Changed

- The template of a new learning path (`--template=learning`) asks for its aim as `competence` and `competence_target` in the head,
  with the `tasks set` calls that write them, and that of a learning project points to its paths, instead of a sentence about a matrix.
- A repeated snapshot costs about 40 % less time in a large vault (1100 open and 6800 finished tasks, 48 learning paths,
  20 projects: 800 ms to 450 ms): the tree of a learning path whose text is the same is not read again, a path is read
  once per snapshot instead of twice, and a project looks closer only at the finished tasks that are its own. The
  document is byte for byte the same. Spec `tasks_snapshot_reuse_spec`.

### Fixed

- "Attach a screenshot" of the dashboard (`ga`, the entry of the plain list) and of the new-task form no longer freezes the
  editor while the clipboard tool runs: the image, else the newest screenshot, is attached when the tool has answered. The
  live refresh stays on meanwhile and is muted only for the writing, so the list is read again once. A newer attach to the
  same task, or closing the dashboard (a message says so), drops one still waiting before anything is written. Specs
  `tasks_attach_ui_spec`, `tasks_dash_refresh_spec`, sheet `tasks.attach-screenshot`. Task
  `tasks.nvim/attach-screenshot-dashboard-ga-formular-wartet-synchron-auf`.
- `tasks merge <target-id>` failed on a checkout with CRLF endings ("body contains a control character"): nothing could be
  added to an existing round there. Spec `tasks_merge_spec`.
- `tasks merge` wrote a second `## Notizen` section with LF endings into a plan file with CRLF endings. Spec
  `tasks_merge_spec`.
- `tasks merge` added its note to a plan file without the lock every writer of a plan takes, so a change made at the same
  time could be lost. Spec `tasks_merge_spec`.
- Writing a calendar day dropped every frontmatter key of the file but `date`, `tz` and `updated` (tags, comments, keys
  of another editor), and removed a file that had only those left. They are kept now. Spec `tasks_time_set_spec`.
- Writing a calendar day turned a day file with CRLF endings into LF, also when the change said nothing new (the file
  and its etag changed). Spec `tasks_time_set_spec`.
- `tasks unclaim` removed whatever claim stood there at its end: one that somebody else took while the release was
  under way (after an expired claim) was lost. While somebody writes the claim the release now fails and says so. Spec
  `tasks_claim_spec`.
- `tasks merge` judged no claim on the tasks that wait on a member, although it rewrites their lists: a claimed one stopped
  the merge half way. It is refused before anything is written. Spec `tasks_merge_spec`.
- `tasks merge` wrote the waiting lists it had read at its start: an entry added to `after` or `blocked_by` while it ran
  was lost. Spec `tasks_merge_spec`.
- `tasks done --unblock` (and the same question in Neovim) takes the finished tasks out of `blocked_by` of the tasks it
  opens: `check` reported them (`blocked-by-done`), and the strict gate refused the push.
- `tasks.check` called warnings about calendar entries (`time-unknown-type`, `time-unknown-attr`, `time-path-dangling`,
  `time-open-past`, `time-open-tz`) and findings of severity info errors; they are `warn` there and carry their mark in
  the text output.
- A git or a hook ended by a signal (the OOM killer) counts as failed: `vim.system` reports it as `code = 0`, so a killed
  `git merge-file` passed ours off as the merge (what the other session had written was gone), a killed `git stash show`
  let `tasks push --sync` drop an autostash that is not in the tree, and a killed hook let the commit through. Half a
  list of tags or changed paths is none, and the readers of the history (`tasks stale`, `tasks busy`, the figures of a
  plan, the working sessions, `tasks hook status`) report it instead of counting with half of it. Specs
  `tasks_killed_git_spec`, `tasks_killed_readers_spec`.
- `tasks commit` works with a git before 2.36 (Ubuntu 22.04 has 2.34): without `git hook run` the hook file of
  `core.hooksPath` or `.git/hooks` runs itself, an installed hook can still refuse the commit, one that cannot be
  started is a refusal with the reason, and none installed is skipped. It used to fail every commit with "'hook' is not
  a git command", blaming the hook. Spec `tasks_vault_commit_old_git_spec`. Task
  `tasks.nvim/tasks-commit-scheitert-mit-git-vor-2-36`.

- The undo of a removed calendar entry also brings back a line written by hand that a new entry may not say (a note over
  2000 bytes, a tag over 60 characters, a `key` without a `source`, braces in the title); it was refused. A new entry is
  checked as before. `path: null` on an entry with two `path` leaves none (the second became its learning path), and a
  note with two blank lines in a row, or an indented line after a blank one, stays one note when the day is written (the
  rest went to the free text). Spec `tasks_time_restore_spec`.
- The undo of a removed or changed calendar entry brings back what the engine does not know of it (`tasks-ops/1`,
  additive, capability `time_restore`): the `inverse` of `time_remove` names unknown attributes in `entry.extra` and marks
  an unknown type word with `unknown_type`, the one of `time_set` marks the word in its `patch`. The attributes were
  lost, and with an unknown type the undo was refused. A new entry with such a type is refused as before. Spec
  `tasks_time_restore_spec`, golden `result-time-restore`.
- `tasks hook install` in a repository with another tool's pre-commit hook stopped before the pre-rebase and post-merge
  hooks and `pull.rebase`: they are installed now, the other hook is still never overwritten. The check of the staged
  index runs beside it from `<git-common-dir>/hooks/pre-commit.d/tasks-nvim` where the `core.hooksPath` folder runs the
  files of `pre-commit.d` (an own `pre-commit` of an earlier install moves there, so the slot stays free for the other
  tool); elsewhere `install` exits 1 as before and names the line that runs it as the first command of that hook (the
  old hint did not work behind an `exec`). Spec `tasks_vault_hook_beside_spec`.
- A calendar entry with tags and no title (`tasks time add <area> <day> 09:00-10:00 work --tags=a`) was written as
  `work #a`, a line the engine could not read again, so the day could no longer be changed. It is written as `work: #a`,
  and a line of the old form is read.
- `tasks ci`: a hung `md_lint` that ran into the timeout is named as timed out, and ends the step, also when the child
  caught the signal and left on its own (Neovim 0.13 on Linux); it passed for an ordinary lint failure.
- `tasks push` recognizes a local commit an earlier push landed also when the two differ in generated files only
  (the push rendered `TASKS.md` anew); it was refused as a missing predecessor of the next commit, or taken again.
- `tasks commit <area>/ROADMAP/TASKS.md` renders an index that is stale in `HEAD` instead of saying
  `nothing to commit`.
- The `inverse` of a `time_set` that moved an entry past another one of its day names the place the entry has now; it
  named the old place, so an undo changed the neighbour.
- `move` into another area follows what `rename` follows: the `point:` of promoted tasks, the learning point arrows of
  tasks and paths and a `refs:` entry that is the file's path; `preview` names them.
- A calendar file whose `VTIMEZONE` holds thousands of sections no longer holds the reader up for seconds: the changes of
  a zone are sorted once and looked up. A zone with more than 200 yearly rules is not computed and said so.

### Changed

- `tasks push` no longer rebases the main checkout of a shared vault, which holds the uncommitted files of other
  sessions: it prints `sync<TAB>skipped`, and `--sync` asks for the rebase. A linked worktree is synced as before.
- A day file with a type word or an attribute the engine does not know is read and written back as it is instead of being
  refused: the entry counts nothing, `check` warns (`time-unknown-type`, `time-unknown-attr`), `time_add` and `time_set`
  still refuse the word. `tasks-export/1`: `TimeType` is now a word pattern (the known list is `TimeKnownType`, used by
  `time-blocks/1`).
- A `parked` task with an open blocker (parked, unknown or in a cycle) has the plan state `parked`, no longer `stuck`:
  `readiness.state`, the plan's `summary` and the history count it as parked (`tasks-export/1`, same schema, another
  value). `list --waiting` still lists it; the dashboard no longer counts it as blocked. A task meant to move that waits
  for a parked one stays `stuck`.

### Added

- `User TasksChanged` after this Neovim wrote or removed the index of an area, with the vault, the areas and per area
  the slugs whose row changed: a statusline or a tree reads again instead of polling. One event for everything written
  in one tick, after the write, only after `setup()` (never headless). Spec `tasks_changed_event_spec`.
- Time on a learning point that has no key (`tasks-export/1` and `tasks-ops/1`, additive, capability `time_point`):
  `time_add` and `time_set` take `point` (a key or `#<position>`) beside `path`, `tasks time add|set` `--point=`; a
  point without `{#key}` gets one, the way a promotion gives it, and the entry names it. Path file and day file change
  together or not at all; `path_if_match` is the version of the path file, `linked` in the answer the point. A key made
  of a text of digits alone is `punkt-<digits>` now, also for a promotion: `#1984` is a position. Spec
  `tasks_time_point_spec`, golden `result-time-point`.
- A project of learning paths says so: `project_kind: learning` in its file, written by `project-new --template=learning`
  and `project_new`, changed with `set <project> project_kind=`. `tasks-export/1` (additive, capability `project_kind`)
  carries it in `snapshot.projects[]`; `check` says `project-bad-kind` (error) for another value and hints
  `project-kind-missing` (info) at a project with learning paths, no plan and no mark. Task
  `tasks.nvim/lernprojekt-im-frontmatter-kennzeichnen-kind-learning`.
- Calendars beside the work time as iCalendar files (`tasks-export/1`, additive, capability `time_export_calendars`):
  `time_export_ics` and `tasks time export` take `calendar`: `study` (the private study time), `meetings` or `tasks` (the
  open tasks with a date: `due` as a whole day, `remind` with `remind_at` as a short event). Each is a calendar of its
  own with a name, a `PRODID` and UIDs of its own; times and titles only. Without `calendar`, or with `work`, the text is
  the work time byte for byte as before, and study time is never in it. Specs `tasks_ics_calendars_spec`, goldens
  `time-export-ics-meetings`, `time-export-ics-tasks`.
- The recorded time per learning path (`tasks-export/1`, additive, capability `time_by_path`): the read method
  `time_by_path` { since, until, area? } gives `tasks.time_by_path`, per path and per point the time from the work time
  (`work`), from the private study time (`study`) and the sum (`total`). `total` is always `work` plus `study`; minutes
  recorded in both calendars at once are named in `overlap`. Time at a path without a point, at a point or at a path that
  does not exist keeps a row of its own. `time_stats` and the hours noted by hand (`done_h`) are untouched.
  `tasks time paths` prints it. Spec `tasks_time_by_path_spec`, golden `time-by-path`.
- A calendar entry can name the learning path it was spent on, or a point of it (`tasks-export/1` and `tasks-ops/1`,
  additive, capability `time_path`): `{path=<area>/<slug>#<key>}` in the day file of either calendar, `path` in
  `time_entries`, `time_add` and `time_set`, `--path=` of `tasks time add|set`. `check` warns `time-path-dangling` when
  the path or the point does not exist. Day files and check sums without a path stay as they were. An engine before
  the unknown attributes (see Changed) refuses a day file with one. Spec `tasks_time_path_spec`.
- Private study time (`tasks-export/1` and `tasks-ops/1`, additive, capability `time_study`): a calendar of its own in
  `<area>/STUDY/<YYYY-MM-DD>.md`, in the line format of the calendar entries. `time_entries` and `time_add` take
  `calendar: "study"`, `tasks time list` and `tasks time add` `--calendar=study`; its ids are `<area>/STUDY/<date>#<n>`,
  which `time_set`, `time_remove` and `tasks time set|remove` take. It is never work time: no sum, target, gap, calendar
  export or import coverage of `TIME/` sees it. `check` reads it like `TIME/`. Spec `tasks_time_study_spec`, golden
  `time-study`.
- `tasks check` hints `effort-missing` and `value-missing` (an open, blocked or decision task without the field, counted
  per area like `actor-missing`) and `acceptance-all-ticked` (a task still open whose acceptance is ticked off
  completely). Hints only: no gate fails on them; parked tasks get none and `prio` is not asked for.
  `:Tasks index --check` shows the counted hints as one line each, as `tasks ci` does. Spec
  `tasks_check_classify_hints_spec`.
- Calendar entries with an open beginning (`tasks-export/1`, additive, capability `time_open_start`): a line
  `- -HH:MM type: title` is an entry of which only the end is known. The item says `open_start` and has no `start`; it
  counts no minute, and every sum, period row and document that holds one says `open_start`. It is ordered by its end,
  which `first`/`last` of its day take too; `check` names one of a day gone by (`time-open-past`). `time_add` takes
  `{ end, open_start: true }`, `time_set` closes it with a `start` (the inverse opens it again); `tasks time add` takes
  `-HH:MM`, `tasks time set` has `--start=HH:MM`. An import never brings one. A reader that took `start` as always there
  for a timed entry must look at `open_start` now. Spec `tasks_time_open_start_spec`, goldens `time-open-start`,
  `time-open-start-stats`.
- `tasks commit <path>... --message=<text> --push [--attempts=n]` pushes the commit as `tasks push <sha>` does. The
  main checkout is never rebased or stashed for it; when the push fails the commit stands and the message names the
  command to try again.
- The gaps of a day come from the engine: `gaps` of `tasks.time_entries` (`tasks-export/1`, additive, capability
  `time_gaps`) and `tasks time gaps [area]`, the stretches between two entries that no entry covers.
- `tasks time set <area>/<YYYY-MM-DD>#<n>` changes a calendar entry (`--time`, `--end`, `--type`, `--title`, `--tags`,
  `--note`, `--dry-run`); `--end=HH:MM` closes an open one.
- `tasks rename <area>/<slug> <new-slug> [--dry-run] [--no-index]`: an open task (file or folder) under another slug of
  its area; `blocked_by`, `after`, `refs`, `point:`, the learning point arrows of tasks and paths, plan targets,
  milestones, meetings, relative links and the claim follow, with a rollback. Learning paths are not renamed yet.
- `tasks-export/1` (additive, capability `time_types`): two more calendar entry types, `training` (further training)
  and `online_training`, both of the category `work_time` and counting as work time, summed apart in `by_type`. An
  engine older than this reads such a line as a broken one (the day is not written until it is mended or the engine is
  newer), and rejects a `time-blocks/1` document or an operation naming the word. A calendar event whose category is
  `Training` or `Online_Training` now imports as that type. Task
  `tasks.nvim/zwei-zeit-typen-weiterbildung-und-online-weiterbildung`.
- `tasks-export/1` and `tasks-ops/1` (additive, capability `meeting_source`): `meeting_new` takes `fields.source`, the
  key of an outside appointment (`<uid>:<YYYY-MM-DD>`, as the calendar reader names it), writes it into the meeting and
  the meeting entry carries it. A second `meeting_new` with the same `source` makes nothing and is `exists` with
  `details { id, source }`; `meeting_set` can remove it, not set it; an occurrence of a series does not carry it.
- `path-new --from=<draft.md>`: a point marked `{promote …}` (`area`, `tags`, `after`, `effort`, `actor`, `xp`) becomes
  a task while the path is written, the arrow in the mark's place; `--dry-run` names the tasks and the indexes. A bad
  mark refuses the whole draft. The mark is no part of a point's text.
- `:Tasks meeting new` takes `--prep`, `--prep-title=` and `--overlap=ok`, like the headless `meeting new`.
- The plan view (`:Tasks plan`) opens the plan or task an entry names with `<CR>` (`keys.plan.follow`); `tasks show`
  prints `touches`; `:Tasks touches [<id>]` ticks the plans an existing task plays into in a list.
- `tasks-export/1` (additive, capability `time_types`): six more calendar entry types, `lunch_break` (the lunch break:
  no work time), `pto`, `vacation`, `paid_absence` (these three lower the target of their day) and `unpaid` (does not);
  `break` stays the short break and now counts as work time. Categories `break` (`break`, `lunch_break`) and `absence`
  (`absence`, `pto`, `vacation`, `paid_absence`, `unpaid`) next to `work_time`. `time_types[]` carries `counts_as_work`
  and `reduces_target` per type (a flag per type, because `break` and `lunch_break` share a category);
  `tasks.time_stats` carries `by_category` (totals and every period row) and `work` counts every type that counts as
  work time. The older `absence` with a `reason` keeps its meaning (see `docs/ENGINE.md`, "Übergang"). Task
  `tasks.nvim/zeit-typen-mittagspause-pto-urlaub-bezahlte-und-unbezahlte-2`.
- `tasks-export/1` (additive, capability `time_types`): four calendar entry types, `meeting`, `customer_call`,
  `internal_call` and `online_meeting`, that count as work time like `work`: the category `work_time`
  (`time_entries.CATEGORY_OF`, `category(type)`) drives `work`, `first`/`last`, the balance and the patterns of
  `tasks.time_stats`; `by_type` keeps each type apart; minutes of one category count once. `tasks.time_entries` and
  `tasks.time_stats` carry `time_types` (`{ name, category?, label }`) and `time_categories`. The iCalendar reader takes
  the new words from a category of the event. Task `tasks.nvim/zeit-typen-meeting-customer-call-internal-call`.
- `tasks-export/1` (additive, capability `project_paths`): `projects[].rollup` carries `paths_total`, `paths_done` and
  `paths_percent` for a project that has learning paths (the numbers `tasks projects` shows); the learning paths of
  projects enter `rev`. Task `tasks.nvim/vertrag-snapshot-projects-zaehlt-die-lernpfade-eines`.
- The generated `overview=<id>` block of a project file renews itself after `path-new --project=`, `set`/`path_set` and
  `path_close` of one of its learning paths (old and new project), without `chain.marker_docs`; a failure is a `note:`,
  never an abort. Task `tasks.nvim/uebersichtsblock-eines-projekts-nach-path-new-set-und`.
- `:Tasks plan --plan=<id>` shows the cross-cut of `touches`: `Plays into:`, `Touched by:` (with the open contributions)
  and the contributions as a list of their own; `touches.touched_by` is the one reading behind it and the contract's
  `plans[].touched_by`. Task `tasks.nvim/tasks-plan-und-task-formular-zeigen-touches-und-touched-by`.
- The `:Tasks new` form has the lines `Remind:` (a day or `+3d` / `+2w`) and `Remind at:` (`HH:MM`, only with a day); `new`
  (`mutate.new`) takes `remind` and `remind_at` and writes them. Task
  `tasks.nvim/formular-von-tasks-new-bietet-erinnerung-mit-tag-und-uhrzeit`.
- `tasks check`: `time-open-tz` (warning) for an open calendar entry of today in a day file with its own `tz`: it counts up to now on
  the machine's clock, the zone of the file is not applied. `today` and `now` of an open entry come from one reading of the clock
  (no more old day with a new time at midnight). Task `tasks.nvim/offene-zeit-eintraege-jetzt-ist-die-wanduhr-der-maschine`.
- `tasks-export/1` (additive, capability `task_finished`): the document of `task` with `finished: true` names the day the
  task was finished as `task.done` (the date of its file below `Backlog/`), so a reader no longer takes it from the file
  name. Task `tasks.nvim/task-mit-finished-nennt-den-tag-der-erledigung-done-im`.
- `:Tasks claim` and the `claim` of the ops door write `host`, `role`, `where` and `session` into the claim like `tasks claim`
  (never `ip`). Task `tasks.nvim/editor-claim-und-ops-methode-claim-schreiben-rechner-rolle`.
- `tasks check` and `tasks index` clear the claim of a task another clone finished (`released orphaned claim: <id>`): no open
  file here, a Backlog file, claim taken on or before the finishing day. Task
  `tasks.nvim/claims-von-tasks-die-ein-anderer-klon-abschloss-bleiben`.
- `tasks check [<area>] --strict`: a warning fails the run (exit 1) like the pre-push gate of a vault, so one shows before the
  push. Task `tasks.nvim/tasks-check-strict-prueft-so-streng-wie-der-pre-push-hook` (`--only-new` is not done: `tasks ci
  --own-since=<rev> --strict` already counts only the areas a push changes).
- `relinked { links, files }` in the entries of `done`, `reopen`, `move_area` and `attach` of `tasks-ops/1` (additive,
  capability `relinked`) and a CLI line `relinked<TAB><n> link(s) in <m> file(s)` after `done`, `reopen` and `folderize`, when
  links of other files were mended. Task `tasks.nvim/nachgezogene-links-in-tasks-ops-1-und-in-der-cli-ausgabe`.
- `path_close` finishes the project of the path too when the path was the last open work it held (as `plan_close` does):
  the entry names it in `projects_closed` (`tasks-ops/1`, additive); a parked plan or path does not hold a project open, a dry
  run does not name it. Task `tasks.nvim/path-close-schliesst-das-projekt-mit-wenn-es-seine-letzte`.
- Where a release stands: `tasks.release_state` (method `release_state`, capability `release_state`, `tasks-export/1`
  additive) and `tasks releases [<area>] [--repos-dir=]` give every target of a plan's or project's `release:` a state
  (`open`, `tagged`, `due`, `unchecked`) and the tag to make (`suggest`), read from the tags of the local checkout
  `$REPOS_DIR/<repo>` once per repository. `check` reports `release-due` (hint) and `release-missing` (warning: an exact
  tag missing 7 days after the plan was finished); no checkout is `unchecked`, never a finding. The `set` help names
  `release`. Task `tasks.nvim/release-ziel-tags-nachschlagen-und-release-due-missing-melden`.
- A named list can leave out tasks by tag: the key `not_tag` (`--no-tag`, a comma list) in `setup({ lists })`, `tasks lists`
  and a list saved from the dashboard (which now keeps the `no-tag` chip). `tasks.lists` carries it in `options`
  (`tasks-export/1`, additive and optional, capability `list_not_tag`). Task
  `tasks.nvim/benannte-listen-schluessel-not-tag-damit-eine-gespeicherte`.
- `release: [<repo>@<target>]` on a plan or project file: the release due once it is finished, a stage (`major`, `minor`,
  `patch`) or an exact tag `vX.Y.Z` per repository (`tasks_nvim.release`). `plan-new`/`project-new --release=`, `plan_set` /
  `project_set` write it; `check` reports `release-bad` and `release-unknown-repo` (a repository `commit-links.json` does
  not list); `tasks.snapshot` carries `release` on the plan and project entries (`tasks-export/1`, additive, capability
  `release`). Tags are not looked up yet. Task `tasks.nvim/feld-release-an-plan-und-projekt-lesen-pruefen-exportieren`.
- The `:Tasks new` form has a line `Code:` (after `Links:`) for the places in code of a task, judged as `code_places`
  judges them; `:Tasks new code=...` pre-fills it. The capture dialog of tasks-desktop still lacks the field (its list in
  `captureFields.test.ts` follows `TESTS/tasks_form_spec.lua`).
- `check --sources`: a host that answers 2xx for an invented page of its own (a single-page app that is not in
  `sources.SPA_HOSTS`) is found by one probe per host; its links are `unverified` and the line names the host.
  `--no-spa-probe` leaves the probe out.
- Calendar entries: a hand-made entry (no `source`, or an imported one changed by hand) has priority. An imported entry
  counts in `time_stats` and in the sums of `time_entries` only where no hand-made entry of `work`, `break`, `away` or
  `travel` is; no minute of a type counts twice, also between two sources. `time_entries` items carry `counted` and
  `covered`. The files are never changed by it.

### Changed

- The persistent host (`scripts/tasks-host.lua`, the engine of the hub) keeps its parsed task files on disk as well
  (`tasks_nvim.host.keep_parses`): a new host takes what the last one kept and does not open every task file again,
  and it writes the table back after questions that parsed files anew. A fresh engine on a large vault waited 40 to
  60 s for the first open of 6000 finished task files; with the kept parses the first `finished` of a new process took
  0.5 s instead of 2.2 to 2.5 s and the first `snapshot` 0.5 s instead of 7.5 s (2026-12-19, real vault, under load).
  Task `tasks.nvim/engine-host-nutzt-den-parse-cache-auf-der-platte-parse-store`.
- The kept parses lie below `stdpath("state")/tasks/parse`, no longer `stdpath("cache")/tasks.nvim`: on Windows the
  cache folder is below `%LOCALAPPDATA%`, which the Claude desktop app redirects for the programs it starts, so the
  hub's engine and a command from such a session would each have kept a file the other never sees. The old files are
  not read any more and can be deleted.
- `tasks ci` (the vault gate) keeps the parsed task files on disk between runs (`tasks_nvim.parse_store`, one file per
  vault under `stdpath("state")/tasks/parse`): a file whose mtime, size and read context are unchanged is not read and
  parsed again, and the whole cache is dropped when a Lua file of tasks.nvim or lib.nvim changed or the cache file is
  damaged. `$TASKS_PARSE_CACHE=0` turns it off, `$TASKS_PARSE_CACHE_DIR` moves it.

### Fixed

- The iCalendar reader: the `BYMONTHDAY` list of a zone rule holds days of a month (-31 to 31), each once; a rule
  with another value is not computed. A list of 100000 values in a `VTIMEZONE` kept the engine busy for many seconds.
- `time_add` with a `source` and a `key` and no `sum` gives the entry the sum of an import: without it a change by hand
  never showed (`edited`), and the entry stayed behind the ones made by hand. The way back of `time_remove` puts an
  entry back as it was. Task `tasks-desktop/ics-termin-im-arbeitszeitkalender-als-zeit-eintrag`.
- The iCalendar reader (`tasks.time_ics`) against a calendar made to hurt: a zone rule with a sign and no number
  (`BYDAY=+SU`) no longer ends the read with an error; `messages` holds 200 lines at most and then says how many more
  there are (3000 day-long events of one UID gave 87 MB); the link and the key of an event are read once, not once per
  day of its series, and a link with a long run of closing marks is cut in one pass (both took seconds to minutes).
- `tasks push`: what a refusing pre-push hook wrote to stdout is part of the error (only stderr was kept). Task
  `tasks.nvim/tasks-push-stdout-des-pre-push-hooks-ankommen-lassen-oder`.
- `move_area` carries the claim of the task to its new id (it stayed under the old one as `claim-orphan`, the task unguarded).
  Task `tasks.nvim/move-area-laesst-den-claim-unter-der-alten-id-liegen`.
- Checklists: `checklist.entries` reads an entry file only when its stat changed (cache per list folder), and finds the
  files with one stat each. A list of 2000 entries is scanned in about 75 ms instead of 400-700 ms on `BufEnter`, after a
  key and for the open count of the picker; a file changed on the disk is still seen.
- Reading an iCalendar text (`time_read_ics`): a repeating rule with long or repeated `BY` lists, an `UNTIL` before the
  window or a large `COUNT` no longer keeps the engine busy; one series has a budget of its own and is named when it is
  cut. A UID no longer appears in a `key` (it is hashed). A fold inside a UTF-8 character, `BYMONTHDAY` of a yearly
  rule without `BYMONTH`, `EXDATE`/`RDATE` without a zone, a skipped or doubled wall time and more than 5000 entries
  (cut and named) are read right. `tasks time list` and `stats` refuse the options of the other subcommands.
- Writing one (`time_export_ics`): an entry in the hour the clock skips keeps a length, the UID is mixed with a secret
  of the clone (a busy export tells nothing about an entry) and stays the same for equal entries, `CATEGORIES` are no
  longer written (only times and titles), C1 control characters and broken UTF-8 are taken out of titles, the answer
  names `local_zone` and `truncated`, and `rev` is over the text too. `--out` with `--format=json` is refused.

### Added

- The link to join an event (`tasks-export/1`, additive, optional `link` of an entry of `time_read_ics`): the `URL` of
  the event, else its Teams property, else a Teams or Zoom link from its place or description (https only). It is shown
  and never stored: `time_import` ignores it.
- Calendar entries out as an iCalendar file (`tasks-export/1`, additive, capability `time_export_ics`): the method
  `time_export_ics` and `tasks time export [area] --from= --to=` write the entries of a window as one `VCALENDAR` for
  another program to subscribe to: UTC times, stable UIDs, CRLF and folding at 75 octets, titles only (or `Beschäftigt`
  with `titles = "busy"`), open entries left out and counted. Spec `tasks_ics_write_spec`, golden `time-export-ics`.
- Reading another program's calendar for an overlay (`tasks-export/1`, additive, capability `time_read_ics`): the
  method `time_read_ics` and `tasks time read <file.ics>` give the events of an iCalendar text as `time-blocks/1`
  entries with the report of what was left out (`tasks.time_ics`), and write nothing. With `from` and `to` a window of
  days is read and a repeating event is unfolded in it (`RRULE`, `RDATE`, `EXDATE`, `RECURRENCE-ID`). Spec
  `tasks_ics_io_spec`, golden `time-ics`.
- Open calendar entries (`tasks-export/1`, additive, capability `time_open_entries`): a line `- HH:MM- type: title` is
  an entry begun and not ended. On its own day it counts up to now in `tasks.time_entries` and `tasks.time_stats`
  (`open` on the item, and on the sums, period rows and the figures that hold one of today; their `rev` moves with the
  minute), on any other day nothing; `check` names one of a day gone by (`time-open-past`). `time_add` takes
  `{ start, open: true }`, `time_set` closes it with an `end` (the inverse opens it again) and opens a closed one with
  `open: true`; `tasks time add` takes `HH:MM-`. An import never brings one. A reader that took `end` as always there
  for a timed entry must look at `open` now. Spec `tasks_time_open_spec`, goldens `time-open-entries`,
  `time-open-stats`.
- The files of a call of a meeting (`tasks-export/1`, additive, capability `meeting_call_files`): `recording` takes a
  file of the meeting folder below `assets/videos/` or `assets/audio/` besides an http(s) address, the new field
  `transcript` an address or a file below `assets/transcripts/` (`vtt`, `srt`, `txt`, `docx`, `md`); the meeting entry
  has `transcript` and `has_recap`, `tasks.meeting` the text of the section `## Zusammenfassung` / `## Recap` as `recap`
  (without comments). `attach` takes the kind `transcript`. A reader of `recording` that took it for an address must
  look at its form now. Spec `tasks_meeting_call_files_spec`, golden `meeting-call-files`.
- The document of a task names the files of its folder (`tasks-export/1`, additive, capability `task_assets`): a task
  in its folder form has `assets` (the other files of the folder, relative to it, sorted, at most 100;
  `assets_truncated` beyond), as plan and project entries have; a client lists the boards of a task from them
  instead of guessing paths. Spec `tasks_task_assets_spec`, golden `task-folder-assets`.
- A claim says where, on which machine and from which chat a task is worked on (`tasks-export/1`, additive,
  capability `claim_place`): `tasks claim` writes `host`, `role` (from `$NVIM_MACHINE_ROLE`), `where` (repository,
  worktree and branch of the working folder, names only; `--where=<text>` by hand) and `session`
  (`$CLAUDE_CODE_SESSION_ID`, `--session-title=<text>`) by itself, `--on=<host>` the machine that runs the work and
  `--ip` the address of this machine (never without it). `show` prints them as `claim_at:`, the `list` cell ends with
  `(<host>, <repo>)`, a refusal names them, the `claim` of a task entry carries them, the revision covers them. Old
  claim files read as before (`claims.context`, `place`, `summary`, `local_ip`). Golden `claim-place`; spec
  `tasks_claim_place_spec`. Task `tasks.nvim/claim-nennt-maschine-rolle-arbeitsort-chat-und-ausfuehrende`.
- `tasks check` warns `ref-unknown` for a `refs:` entry that names an id of the vault (`<area>/<name>` of a known area,
  no file extension) that is nothing there (no task, open or finished, plan, project, path, milestone, meeting or
  report): a typo or a deleted task. `--stale=refs` no longer looks for such an id as a file and counted it as
  unresolved (`staleness.classify(ref, areas)`, `staleness.is_vault_id`). Spec `tasks_refs_vault_id_spec`. Task
  `tasks.nvim/refs-die-eine-vault-id-nennen-pruefen-statt-als-dateipfad-zu`.
- What an entry of a checklist does with the entries below it (`tasks-export/1`, additive, capability
  `entry_children`): `tasks.checklist` counts them on each item (`children`, `children_open`, every level, over the
  whole list); `entry_promote` of an entry with children needs `children` (`take`: they go into the task's text as
  points and leave the list; `keep`: they stay, one level up; `left` names what could not follow); `entry_from_item`
  makes a point of an entry's text (`- ...`, with the lines indented below it) an entry nested under it and
  `entry_to_item` puts one back, each the other's inverse (`checklist.items`, `item_lines`, `from_item`, `to_item`,
  `child_counts`). The checklist buffer shows `(2/3 open)`, asks on `T` what becomes of the children and has `gs` /
  `gJ` (`keys.checklist.split`, `join`). Golden `result-entry-children`; spec `tasks_checklist_children_spec`. Task
  `tasks.nvim/checklisten-unter-eintraege-child-je-eintrag`.
- Entries of a checklist nest under others (`tasks-export/1`, additive, capability `entry_nest`): `entry_set` takes
  `parent` (the id or slug of an entry of the same list, `""` for the top) and writes `parent: <slug>`; a loop, another
  list and more than `checklist.MAX_DEPTH` (5) levels are refused. `tasks.checklist` gives its page as a tree
  (`checklist.tree`) with `parent` and `depth` on each item; a child whose parent is gone or filtered out stands at the
  top. The inverse of `entry_delete` keeps `fields.parent`, `entry_relist` leaves the parent behind. The checklist
  buffer shows the tree and nests with `>>` / `<<` (`keys.checklist.indent`, `outdent`). Goldens `checklist-nest`,
  `result-entry-nest`; specs `tasks_checklist_nest_spec`, `tasks_checklist_view_spec`. Task
  `tasks.nvim/checklisten-unter-eintraege-child-je-eintrag`.
- Entries in ui.nvim's context menu (`tasks_nvim.integrations.menu`, registered from `setup` when ui.nvim is there):
  "Task from the selection" (`:'<,'>Tasks new`, outside visual mode the line of the cursor) and "Open task <id>" when
  the word under the cursor is a task id (also a link to the task file). `integrations = { ui_menu = false }` leaves
  them out. Spec `tasks_menu_spec`. Task `tasks.nvim/kontextmenue-beitraege-tasks-und-testing`.

- The tree of a path says which point needs a result (`tasks-export/1`, additive, capability `path_needs_result`): a
  leaf of `tasks.path` and `tasks.task_tree` carries `needs_result: true` when it is an exercise whose note names a
  `Nachweis` and has no `Ergebnis` yet, the same rule (`exercise.needs_result`) as the learn points of `learn_next` -
  a reader of the tree (the phone's path page) no longer decides it from the note. Golden `path-exercises`, spec
  `tasks_learn_next_spec`. Task `tasks-desktop/handy-seite-pfad-ob-ein-uebungspunkt-ein-ergebnis-braucht`.
- `learn_next` says which point needs a result (`tasks-export/1`, additive, capability `learn_next_needs_result`): a
  learn point carries `needs_result: true` when it is an exercise whose note names a `Nachweis` and has no `Ergebnis`
  yet (`exercise.needs_result`, the rule `node_set` refuses a plain `learned` by) - a reader leads to where the result
  is written instead of offering a tick. Golden `learn-next`, spec `tasks_learn_next_spec`. Task
  `tasks.nvim/learn-next-meldet-ob-ein-punkt-einen-nachweis-braucht`.
- `done_preview` names the routines the finish starts (`tasks-export/1`, additive, capability
  `done_preview_routines`): `starts_routines` lists `{ id, after }` of every routine whose `repeat_after` waits for the
  task (or a point of it, or the learning point it was promoted from) and that has no round yet - what `done` reports
  afterwards as `routines_started`, and what an inverse cannot take back. New `routine_after.waiting`; spec
  `tasks_done_preview_routines_spec`. Task `tasks.nvim/donepreview-nennt-die-routinen-die-der-abschluss-startet`.
- A saved view can leave out tasks by tag (`tasks-export/1`, additive, capability `view_no_tags`): `ViewSelect.no_tags`
  (`sel_no_tags` in the view file) - a task that carries one of these tags is not in the view, also when it carries a
  tag of `tags` (the exclusion wins; a tag in both lists is allowed). `view_save` reads and writes it; a view without it
  keeps its bytes. Task `tasks.nvim/gespeicherte-ansicht-select-no-tags-schliesst-tasks-mit`.
- The figures of the calendar entries over a window (`tasks-export/1`, additive, capability `time_stats`): the read
  method `time_stats` { since, until, area? } gives `tasks.time_stats` with every day, ISO week, month and year of the
  window (also empty ones) and their minutes by type (an absence per reason; a day-long entry counts as a day and is
  named on its day), the sums per tag (the untagged entries in one row), the weekdays and the 96 quarter hours of the
  day; wall times as written, `24:00` closes the day, a broken day file counts with what it could read and is named.
  `tasks time stats [area] [--since=] [--until=] [--by=day|week|month|year] [--format=json]`. New module
  `tasks_nvim.time_stats`; schema, types, golden `time-stats`, spec `tasks_time_stats_spec`; task
  `tasks.nvim/worktime-auswertungen-der-kalendereintraege-summen-je`.
- Favorites of a checklist (capability `entry_favorite`): `entry_set` takes `favorite` (true pins the entry on top of
  its list with `favorite: true` in its frontmatter, false takes it back; the inverse gives back what it was), and
  `tasks.checklist` names it on the item. The favorites stand before the other entries, each part in the list's own
  order; `entry_move` moves an entry only inside its part. `entry_add` takes `fields.favorite` and the inverse of
  `entry_delete` carries it. Additive: a list without favorites is ordered as before.
- `entry_relist` { id, list, fields?, if_match? } (capability `entry_relist`): moves an entry of a checklist with its
  attachments into another list of the vault; it keeps its slug, state, tags, text and favorite and has no rank there.
  The inverse moves it back with the rank it had. Spec `tasks_checklist_favorite_spec`, goldens `checklist-favorite`
  and `result-entry-favorite`.
- `tasks done <id> --no-plan-close`: finish a task without finishing the plan or project it was the last open member of
  (a task merged into another); the line `plan-kept` names the plan that stays open. The operation `done` of
  `tasks-ops/1` takes the same as `keep_plan` (boolean, additive: a request without it is unchanged) and names the plan
  in `plans_kept` of its entry (schema, `docs/CONTRACT.md`); task
  `tasks.nvim/ops-done-option-keep-plan-no-plan-close-auch-in-der`.
- `learn_next` takes `areas` like `learn_history`, `learn_notes` and `learn_evidence` (several areas or groups; an empty
  list names no path, `area` and `areas` add up). Additive, the document is unchanged. Specs hold that `learn_history`
  with `areas: []` returns no path and no streak (`tasks_learn_history_spec`, `tasks_learn_next_spec`); task
  `tasks.nvim/learn-history-und-learn-next-spec-fuer-eine-leere`.
- `projects --of=<id>` without `--write` prints the overview table (the block body) and changes nothing; before it
  stopped with "go together". `check` hints `project-no-paths-section` (info) for a project that learning paths name
  but whose file has no `## Lernpfade` section. Specs in `tasks_project_paths_spec`; task
  `tasks.nvim/projects-of-ohne-write-ausgeben`.
- `--no-tag=a,b`: `tasks list` and `tasks next` (also `--format=json`), and `plan`, `estimate`, `quickwins` with the
  other filters of `list` (a `plan --write` block records it), leave out the tasks carrying one of these tags,
  e.g. `--no-tag=needs-live-test` hides the acceptance lists; with `--tag` both apply, nothing is left out by default.
  The same in Neovim: `:Tasks list --no-tag=` and the entry `no-tag` of the dashboard's `f` menu (chip
  `[without tag: …]`, kept between sessions). `next` prints `left_out: N ready task(s) with an excluded tag (--no-tag)`.
  No contract change: the json form passes it as an option of the call, `left_out` of `tasks.next` still counts only
  `not_category`. Spec `tasks_no_tag_spec`; task `tasks.nvim/tasks-list-und-next-no-tag-schliesst-tasks-mit-einem-tag-aus`.
- `task_delete` { id, if_match } (`tasks-ops/1`, capability `task_delete`): deletes an open task, its file or its folder
  form whole, on the version `if_match` (required), under the lock of the task file and the claim guard of `set`; a link
  in it is `forbidden`, a finished task `not_found`, no `inverse`. For a caller that takes back a task it just made when a
  later step failed (`promote_across` of tasks-desktop: a list entry made a task of another vault). Golden
  `result-task-delete`, spec `tasks_task_delete_spec`; task `tasks.nvim/task-delete-eine-eben-angelegte-task-ueber-die-engine`.

### Removed

- **Removed capability `time_import_ics`** (`tasks-export/1` `hello`, `tasks-ops/1` `time_import`): a client that
  checked for it no longer finds it, `time_import` refuses an `ics` text with `invalid_argument`
  (`details.problem` `ics_overlay_only`) and its result no longer carries `report.ics`. No known client used it
  (tasks-desktop, tasks-mobile, tasks-web send only a `time-blocks/1` document). See the `time_import` entry under
  Changed.

### Changed

- **The `progress` of a node of a learning tree leaves its optional points out** (`tasks-export/1`, capability
  `optional_node_progress`, in `tasks.path` and `tasks.task_tree`): a parent with points that are not optional counts
  those, as its `derived` and `closed` and the progress of the path already did, and carries the optional ones below it
  apart as `optional_progress` (only when there are some). Before, "Kapitel 3" with two learned points and an open
  `{optional}` one was `learned` with a progress that said "1 open". A leaf, an optional point and a group of optional
  points only count every leaf below them, as before. `:Tasks learn` shows the same beside a parent. A reader that
  summed `progress` of the nodes itself (none known: tasks-desktop and tasks-mobile show it) must add
  `optional_progress` for the old figure. Internally `node.progress` keeps the whole subtree; the new `node.counted`
  is what the state is made of. Spec `tasks_lernbaum_optional_spec`, golden `path-xp`. The XP stay as they were:
  `xp_progress` of a node still counts its whole subtree, optional XP too.
- **What else is made of a point's state goes by the same count** (no new field): the rows of `## Zeitplan` and
  `schedule[]` of `tasks.path` (`state`, `closed`, `total`), the start of a routine after a point (`repeat_after`) and
  the planned hours of a point dropped in full leave the optional points below it out. Before, a session `{h=2}` with
  two open points and a learned optional one read "teilweise 1/3", one with both points learned and an open optional
  one "erledigt" with 2/3; a stage whose required points were all dropped started its routine once an optional point
  below was learned, and kept its planned hours while one was open. Specs `tasks_path_schedule_spec`,
  `tasks_repeat_ladder_spec`, `tasks_path_hours_spec`.
- The vault gate (`tasks ci`) is faster: with `--own-since` (the pre-push hook of a shared vault) it checks and indexes
  only the areas the push changes, instead of reading the whole vault and then not counting the rest (another area's
  findings are no longer printed as `foreign:`; the full gate without the option still sees them); `check.run` takes
  `areas` for that, and skips the vault-wide `requires` index when no path or project of those areas needs it.
  `check.run` and `ci.run` read in one `fsio.read_scope` (the marker file was read 4000 times, the vault root listed
  2000 times per gate), `check` reads the Backlog once through `backlog_cache`, `scan.find_done` indexes a Backlog
  bucket once per scope, `model.from_file` reads without a second stat, and `lernbaum.split` skips its mark patterns
  for an entry without `}`. A gate prints `tasks-ci: time: check … s, index … s, md_lint … s`. In the author's vault
  (7150 task files, a fully loaded machine): the full gate 30 s / 21 s CPU -> 15 s / 10 s, the push gate 25-30 s ->
  2.5 s. Spec `tasks_read_scope_gate_spec`. Task `vault-tools/vault-gate-ci-fast-tasks-vault-median-19-s-statt-unter-3-s`.
- `time_import` no longer takes an iCalendar text (`tasks-ops/1`): another program's calendar is laid over the views at
  run time and never written to the vault (decision of 2026-12-07, `tasks-desktop/entscheidung-fremde-kalender-nur-als-ueberlagerung-oder-auch`).
  `ics` (and `tz`, `type`, `reason`, `source`) is `invalid_argument` with `details.problem` `ics_overlay_only`;
  `tasks time import <file.ics>` (or a file that begins with `BEGIN:VCALENDAR`) exits 2 and writes nothing, its
  `--type`, `--reason`, `--source`, `--tz` are gone. The capability `time_import_ics` and `report.ics` are no longer
  given. `tasks_nvim.ics_io.to_blocks` stays as the pure reader for the overlay. Golden `result-time-import-ics` (the
  refusal), spec `tasks_ics_io_spec`.
- `claim` writes only `.claims/`: no `status: doing`, no `ROADMAP/TASKS.md`, so a claim leaves a shared checkout of the
  vault clean (decision of 2026-11-29, option 1 of `tasks.nvim/claim-schreibt-status-doing-in-den-geteilten-vault-nur`).
  The claim is the sign instead: `list` shows a claimed task as `doing` with a last cell `claim: <by> until <end>` and
  `--status=doing` finds it, `next` ranks the caller's claimed task like `doing` and names the claim on its line, `show`
  prints it as before, `check` reports a claimed task with an open blocker (`doing-while-blocked`); `list --ready`,
  `next` and their `--actor` filters still leave a task claimed by another name out. Release: `unclaim` (and the ops
  door's `release`) writes the task file only for a `doing` of an earlier claim (back to `open`) or a `--status` asked
  for. `started`: `done` writes it from the day the claim began when the task has none (a claim no longer makes the
  first change to `doing`, so a claim without `done` leaves no day). The ops door's `claim` (`tasks-ops/1`) no longer
  makes the task `doing`; the documents keep the file's `status`, and their task entries carry `claim` as before. Until
  the apps read the claim for it, they show a freshly claimed task as `open` (`tasks-desktop` follows). Specs `tasks_claim_shown_spec`, `tasks_claim_spec`, `tasks_started_spec`.

### Added

- `Touches:` in the form of `:Tasks new` (plan ids or wikilinks, comma separated; `:Tasks new touches=...` fills it, and
  `:Tasks new <area> <title> touches=...` takes it too): a plan that is none, the task's own plan or a plan named twice
  (`touches-unknown`, `touches-own-plan`, `bad-touches`) is named in the form and nothing is written. The CLI's
  `tasks new` takes `--touches=<id,...>` and, like `--plan`, writes the task and warns of a plan that does not exist.
  Both ask `edges.touches_problems`, which reads the values as `set` does. Specs `tasks_form_touches_spec`,
  `tasks_form_spec`, `tasks_cli_spec`.
- `touches` in saved views and in `new` (additive, under the capability `touches`): `GroupField` (schema) and
  `views.GROUP_FIELDS` know `touches`, so a view saves `group_by` / `group_by2` `touches` (`tasks-export/1`
  `tasks.views`, `tasks-ops/1` `view_save`); `new` takes `touches` in `fields` and writes it like `after`, judged by
  `edges.validate` as `set` judges it (`touches-unknown`, `touches-own-plan`, `bad-touches`; a plan an earlier
  `plan_new` of the same request makes counts). Specs `tasks_views_spec`, `tasks_touches_spec`; golden `result-views`.
- `touches` in the contract (`tasks-export/1` and `tasks-ops/1`, additive, capability `touches`): task entries carry
  `touches` and the plans of the snapshot `touches` and `touched_by` (`plans`, `tasks`, `open`: who plays into the plan,
  derived), each only when there is some; `tasks.groupings` has the field `touches` (`mode: set`, `multi: true`); `set`
  takes `touches` in the patch of a task and `plan_set` in the patch of a plan, judged like `check` before the write
  (`touches-unknown`, `touches-own-plan`, `bad-touches` in `details.problems`). Goldens `snapshot-touches`,
  `groupings-touches`, `result-touches`; spec `tasks_touches_spec`.
- `touches: [<plan ids>]` on a task and a plan file: the other plans it plays into (decision of 2026-12-06,
  `tasks.nvim/entscheidung-querschnitt-ueber-mehrere-plaene-touches`), ids or wikilinks, read into `Tasks.Task` and
  `Tasks.PlanFile` as `touches` (ids) and `touches_raw` (`tasks_nvim.touches`). It never blocks, never keeps a plan open
  and is never counted: `plan:` stays the one membership, `closes_plan`, `plans.members`, the stages and the critical
  path do not read it. `check`: `touches-unknown` (no plan of that id, open or finished), `bad-touches` (no id, an id
  twice, the field on a learning path or a project) (errors), `touches-own-plan` (warning); a `[[slug]]` that names no
  plan or several is a link problem. Circles and a finished plan are allowed. `docs/WORKFLOWS.md` sets it apart from
  `plan`, `project`, `blocked_by`, `after`, `target`. Spec `tasks_touches_spec`.
- `tasks hook install` also installs a pre-rebase hook for the shared checkout of a vault: there `git rebase` and a
  `git pull --rebase` that has to rebase (also with `--autostash`) are refused with a pointer to `tasks push` and a
  worktree of one's own (GIT-05; decision of 2026-11-30, option A of `ALL/entscheidung-hook-gegen-pull-und-rebase-im-geteilten`).
  A linked worktree rebases as before, and so does the sync of `tasks push` (`TASKS_PUSH_SYNC`). `install` sets
  `pull.rebase=true` when a pull would merge; `hook status` prints `pre-rebase<TAB><state><TAB><file>` and exits 1
  unless all hooks are installed and a pull rebases. Limit: a pull that can fast-forward does not rebase, so no
  pre-rebase hook runs for it (also with `--autostash`); a post-merge hook therefore warns after a pull or merge in
  the shared checkout, naming what is staged, the stash entries and a pending autostash (Stefan's choice
  "A + warning", 2026-12-06). Spec `tasks_vault_rebase_hook_spec`.
- `new`, `path-new`, `plan-close`, `project-close` and `reopen` take `--commit [--commit-message=text]` as `done` does:
  without it a line `commit-paths` lists the files the command wrote in the vault, with it they are committed at once
  from a staging area of their own (`tasks commit`), so another session's files stay out (TASKS-08). The logic is one
  wrapper in `cli.lua` (`committing`), which `done` uses too. Spec `tasks_write_commit_spec`.
- `tasks busy <repo> [--since=2h] [--format=tsv|json] [--fetch] [--base=<ref>]`: who writes in a repository now,
  read only. It names the tasks of the area of the same name with a valid claim or `status: doing`, every worktree with
  uncommitted changes or commits not on `origin/main` (path, branch, age; testing.nvim's run snapshots never count) and
  the commits on `origin/main` within the window; last line `busy` (exit 1) or `free` (exit 0). A brief can check a
  repository before a child starts there. Module `tasks_nvim.busy`, spec `tasks_busy_spec`.
- `tasks.contacts_export` (`tasks-export/1`, additive, capability `contacts_export_skipped`): `skipped` has the ids of
  the contacts in scope that the export leaves out because they are not valid (a broken mail, number or zone), and
  `tasks contacts export` names them in a `warn:` line on stderr, so a backup no longer misses a contact without a word.
  `contacts_io.select` returns them as its second value. Spec `tasks_contacts_io_spec`, golden `contacts-export`.
- `tasks.finished` (`tasks-export/1`, additive, capability `finished_window_dates`): `window` also takes `start`, `due`,
  `updated`, `remind` and `started`, so `since` and `until` look at that day of the frontmatter. A task without the
  field (or with a word that is no day) is in no window and counted under `undated`; the page stays newest finished
  first. A calendar reads the finished tasks of a month by due day in one page instead of every finished task. Golden
  `finished-remind-window`, spec `tasks_finished_fields_spec`.

- The day a task was begun (`tasks-export/1`, additive, capability `started`): the first change of a task to `doing` (`set
  status=doing`; a claim no longer makes one, see Changed) writes `started: <today>` into the frontmatter and nothing
  writes it again (a release, a second claim, `done`, `reopen` leave it; `done` writes the day a claim began only when
  the task has none); a task made as `doing` is begun the day it is made; a day
  given with the change, or by hand (`set <id> started=YYYY-MM-DD`), wins. Old tasks get no made-up day. The task entry
  and the `FinishedItem` carry `started`. Decision: option A of `vertrag-tag-begonnen-je-task-erster-wechsel-auf-doing-bzw`
  (ENGINE.md, Claims). Spec `tasks_started_spec`.
- `tasks.finished` (`tasks-export/1`, additive): every entry carries `start`, `due`, `updated`, `remind`, `actor`,
  `category` and `severity` where the file has them, as an open task's entry does (capability `finished_dates`), so a
  calendar or a filter treats finished tasks like open ones. The parameter `window` (`done`, the default, or
  `created`; capability `finished_window`) lets `since` and `until` look at the day a task was made: `total` is then
  the number of finished tasks made in the window, whenever they were finished. Golden `finished-created-window`, spec
  `tasks_finished_fields_spec`.
- An iCalendar file as calendar entries (`tasks-export/1`, additive, capability `time_import_ics`): `tasks_nvim.ics_io`
  reads the `VEVENT`s of a `.ics` (Outlook, Google, the absences casedesk writes) into a `time-blocks/1` document:
  title, tags from `CATEGORIES`, the type from `--type` or a category that is a type, day-long events one entry per
  day, an event over midnight split, times converted from UTC or a `TZID` (the file's `VTIMEZONE` or the EU/US zones the
  engine knows) into the zone of the document; the key is the UID and the day, so a second import changes nothing.
  Participants, place and text are never taken; a repeat is read once and named, a cancelled event is left out.
  `time_import` takes `ics` (with `tz`, `type`, `reason`, `source`) in place of `doc`, its report carries `ics`
  (`events`, `entries`, `skipped`, `messages`); the CLI `tasks time import <file.ics> --area=… [--type=] [--reason=]
  [--source=] [--tz=]`. Golden `result-time-import-ics`, spec `tasks_ics_io_spec`.
- `list` answers the evaluations of the vault without a throwaway script (`tasks-export/1`, additive, capability
  `list_query`). An area argument may be a comma list of areas and groups (`list streamtap,takt,pult`; `plan`,
  `estimate`, `:Tasks list` and the contract `list` take it too: `area_groups.resolve`). `--effort=>=XL` / `>=5d` bounds
  the effort downwards on the scale of days (`model.effort_days`) as `<=M` does upwards. `--missing=prio,effort,value`
  finds a task that lacks any of them (prio stays optional, `check` says nothing). `--group-by=area` prints a line
  `# <area>  <n> tasks  <days> d from <n>` before the tasks of each area (`estimate.by_area`); `:Tasks list` orders by
  area and says the sums. The contract `list` takes `effort`, `missing` and `group_by`, and with `group_by` `area` its
  document carries `groups` (the sums of every matching task, not only the page); a named list holds `missing` and
  `group_by`. Golden `list-groups`, spec `tasks_list_query_spec`.
- The text and the notes of an existing contact change by operation (capability `contact_text`, additive): `set_body`,
  `set_section` and `append_note` take a contact id. They write under the lock of the contact file
  (`contact_write.edit_text`), on the version `if_match` names, set `updated` and answer the same `inverse` as for a task
  (`set_body` / `set_section` with the old text; `append_note` none). A failure is scrubbed of mail addresses and phone
  numbers (`contacts.scrub`) like every other message about a contact. `tick_step` and `add_steps` still refuse a contact.
  Spec `tasks_contact_text_spec`.
- A checklist has an order of its own (`tasks-export/1`, additive, capability `entry_order`): an entry may carry `rank`
  (a number in its frontmatter). The order of a list (`checklist.in_order`) is the entries without a rank first, newest
  first as before, so a new entry still comes on top, then the ranked ones, the lowest rank first. `tasks.checklist`
  gives its items and every page of a filter in this order and names each entry's `rank`; `:Tasks checklist` shows the
  same order. The operation `entry_move { id, before? | after?, if_match? }` (`checklist.move`) puts an entry right
  before or after another of the same list: it gets a whole number in the gap between its new neighbours (steps of
  1000), the unranked entries below its new place get ranks too, and when there is no gap the ranked entries below are
  numbered anew one by one until there is room; entries above keep what they have, and one moved exactly to where its
  age puts it among the unranked only loses its rank (ranks written by hand near 1e15 make the ranked part numbered anew).
  Only `rank` is written, under the lock of the list, the others from the bottom up and the moved entry last: a write
  that fails half way keeps the order of the others and names the entries written in the failure's `changed_ids`.
  A rank is read in decimal or exponent notation (`1e+14`, as the frontmatter writes a large one), never as a word or hex. Its `inverse`
  moves it back (the order comes back); `changed_ids` names every entry written. Another list, the entry itself, both
  or neither of `before`/`after` are `invalid_argument`, an unknown id `not_found`, a stale `if_match` a `conflict`.
  `entry_add` takes `fields.rank` (a number) and the inverse of `entry_delete` carries it, so an undone delete comes back
  at its place. Goldens `checklist-order` and `result-entry-move`, spec `tasks_checklist_order_spec`.
- `tasks-export/1` (additive, capability `path_tags`): the path entry of `tasks.paths` and `tasks.path` carries `tags`, the
  `tags:` of the file in its order, only when it has some. A client can show the tags of a path and change them with
  `path_set` (`tags`, `null` removes) without overwriting what it did not see.
- `tasks-export/1` (additive, capability `task_tree`): the method `task_tree { id }` gives `tasks.task_tree`, the learning
  tree of an open task (the section `## Lernpunkte` of its file, where a point promoted from a path brings its
  subtree): the same points as `tasks.path`, the version of the file (`etag`, the `if_match` of `node_set`, `promote`
  and `unpromote` with the task as container), the progress and the problems of the tree. A task without the section
  has `has_tree: false` and no points. Before, only a path's tree could be read through the contract. Golden
  `task-tree` and `task-tree-none`, spec `tasks_contract_task_tree_spec`. `node_set` writes a point of such a tree too
  (`id` is the task; before, only a path was found: `no such open path`), with the same `inverse` and `if_match`.
- `tasks-export/1` (additive, capability `code_places`): the method `code_places { id }` gives `tasks.code_places`,
  the places of an open task's `code:` resolved for a front end: each with its repo (the area's when the place names
  none), `docmap` (`found`, `stale` or `no_map`: whether `<repo>/docs/map/module_map.json` below the repo folders
  names the node and the function) and its address on GitHub (`github`, `github_file` as `<github>/blob/HEAD/<path>`):
  the repository from `<vault>/commit-links.json`, else from `meta.repo_url` of the map (only
  `https://github.com/<owner>/<repo>`). No path of the machine is in the document.
- Calendar entries that are no meetings (capabilities `time_entries` and `time_ops` of `tasks-export/1`, additive): one
  file per day, `<area>/TIME/<YYYY-MM-DD>.md`, one list line per entry (`- 09:00-10:15 work: Case 1 #sap-1`), types
  `work`, `break`, `away`, `absence` (with `vacation`, `sick`, `holiday`, `comp_time`), `travel`, `note`
  (`tasks_nvim.time_entries`, `tasks_nvim.time_write`). Read with `time_entries` (`tasks.time_entries`, with the minutes
  per day and type); written with `time_add`, `time_set`, `time_remove` (each with an `inverse`) and `time_import`, which
  takes a `time-blocks/1` document of another program (casedesk's work log) by key: a second run changes nothing, an
  imported entry changed by hand stays and is named as a conflict, an entry of another source is never touched.
  Headless `tasks time [list] | add | remove | import`; `check` reports `time-*` for a day file it cannot read. Spec
  `tasks_time_spec`, golden `time-entries` and `result-time-import`.

- `tasks-export/1` (additive, capability `reports`): a commit `repo@sha` of a report carries `url`, its address on
  GitHub (`https://github.com/<owner>/<repo>/commit/<sha>`), when the new vault file `commit-links.json`
  (`{ "version": 1, "github": { "<owner>": ["<repo>", ...] } }`) names its repository; any other commit stays without
  one. The address is built by the engine, never taken from the file; names match without regard to case, a
  repository under two owners gets none. `check` warns `commit-links-invalid` for a file or entry it cannot use, and a
  push that changes the file owns every finding of the gate (`tasks_nvim.commit_links`).

- The frontmatter field `code:` (capability `code_places` of `tasks-export/1`, additive): the places in code a task
  is about, each `[<repo>:]<repo-relative path>[#<name>]` in the notation of docmap (node id, declared function name, no
  line number; without `<repo>` the repo of the area). At most 50 places of 300 bytes; absolute paths, drive letters,
  `..`, control characters and a `<repo>` outside `[A-Za-z0-9._-]` are refused (`tasks_nvim.code_places`). Written by
  `tasks new --code=`, `tasks set <id> code=...`, `:Tasks set`, and `new` / `set` of `tasks-ops/1`; task entries carry
  `code`. `check` reports `bad-code` and the hint `code-place-stale` (a place the docmap map of its repo does not
  name; fail-open). `call find { code = ["<repo>:<path>[#<name>]"] }` finds the tasks about a node, the nodes below it
  and its functions (the way back from docmap; matches carry `place`). Spec `tasks_code_places_spec`.
- `check` hints `title-near-duplicate` (severity `info`, in `result.hints`) on the newer of two open tasks of one area
  whose titles or slugs share most of their words (Jaccard index 0.6, at least 3 words; a series, one or two words
  swapped in place, is none; a word put in never makes one), and `tasks new` warns `warn: title-near-duplicate: ...` with the same test (`tasks_nvim.near_dup`).
  Over the whole tasks-vault (1418 open tasks) the test adds about 70 ms. Spec `tasks_near_dup_spec`.
- `check` hints `sources-checked-column-missing` for a learning path whose `## Quellen` table has no column `Geprüft`
  (`LP-07`). Spec `tasks_sources_column_spec`.
- `tasks-export/1` (additive, capability `rule`): rule ids in reports (`ABC-12`) are references (`kind: rule`, with
  the `ruleset`) when the rules-vault has the id once, and `tasks.rule` reads one rule by its id (title, severity,
  text). The rules-vault is the new setting `reports.rules_vault`, else `$RULES_VAULT`; without one rule ids stay
  text. The command line: `tasks rule <ID> [--format=json]`.
- `tasks-export/1` (additive, capability `reports`): the methods `tasks.reports` (the reports and reference works of
  the vault or an area, by area and newest first, with title, day and the files of the folders that belong to them; a
  file without the form is listed all the same) and `tasks.report` (the text of one and the table of its references that
  lead somewhere; a reference work has the id `<area>/ref/<name>`, so a report and a reference work of one name are two
  documents: tasks open or finished, other reports, files of the vault, commits as `repo@sha`; the raw string and
  its target, no offsets). The command line: `tasks reports [area] [--kind=] [--format=json]` and `tasks report <id>`.
  Module `tasks_nvim.reports`, spec `tasks_reports_spec`, goldens `reports`, `report`.
- `tasks-export/1` (additive, capability `activity`): the method `tasks.activity` counts per day or week (`by`, a
  week from Monday) the tasks made (open or finished, by `created`) and finished (the day in the Backlog file name),
  the balance and the ratio (none when nothing was made), the effort of both (tasks without one counted beside) and
  the lead time (median and 90th percentile in days; tasks without a usable `created` counted as `missing`, never
  estimated), and the sum of the window. Fetched once, a window plays back without asking again. The command line
  reads it with `tasks activity [area] --since= --until= --by=day|week --format=tsv|json`. `tasks.history` shares the
  window check and the reading of the files with it (`tasks_nvim.activity`). Spec `tasks_activity_spec`, goldens
  `activity*`.
- `tasks-export/1` (additive, capability `finished_created`): every entry of `tasks.finished` carries `created` (the
  day the task was made, when the file has one), and `stats.created_in_window` counts the tasks of the window that were
  made in it too, without reading the pages. An overview counts "made in the window" as the open tasks of the snapshot
  made in it plus this figure; before, tasks made and finished on the same day were missing. Spec
  `tasks_finished_created_spec`, goldens `finished*`.
- `path-new --from` takes the images and badges (`assets/...`) that lie beside the draft: `check` counts them as there
  (`Tasks.PathCheckCtx.assets_dir`, `check.asset_file`), the path is written as a folder and the files are copied
  (`copied` / `would-copy` lines, `Tasks.PathDraftResult.assets`, `folder`). Before, every badge was refused as
  `level-badge-missing`. Spec in `tasks_path_draft_spec`.
- `check` warns `empty-template-body`: an open task in `ROADMAP/tasks/` that still holds a template comment of
  `tasks new` (`model.TEMPLATE_PLACEHOLDERS`, `model.template_placeholders_in`); `Backlog/` is left out. `tasks check`
  and `tasks ci` say the count per area in one line (`check.count_line`). A warning: the vault gate stays green unless
  it runs `--strict`. `tasks new --context= --acceptance= --notes=` writes the sections; beside any text an empty
  section keeps no comment (`mutate.body_sections`). Spec `tasks_empty_template_body_spec`.
- `tasks ci --own-since=<rev>` (`ci.run{ own_since }`, `ci.changed_paths`, `ci.ownership`): only findings in the areas
  that `<rev>...HEAD` changes fail the gate; findings of other areas are printed as `foreign:` and not counted (their
  indexes are not linted). Everything counts when the push changes `tasks-vault.json`, `area-groups.json` or
  `TOOLS/scripts/md_lint.lua`, or when the diff cannot be read. For the pre-push hook of a shared vault, where another
  session's stale index used to block every push. Spec `tasks_ci_own_spec`.
- The generated `ROADMAP/TASKS.md` carries its render version in the marker line (`index.RENDER_VERSION`,
  `index.render_version_of`, `index.skeleton`). An index written with another version is not out of date while it
  lists the same tasks in the same state, only its summaries may differ (`Tasks.IndexResult.other_render`, an `info`
  line of the gate): indexes no longer flip between sessions with different tasks.nvim. Spec
  `tasks_index_render_version_spec` (also a guard: a change of the rendering must bump the version).

- `:Tasks checklist [<list>]`, `:Tasks checklist new <title>`, `:Tasks checklist add <list> <line>` (new module `tasks_nvim.ui.checklist_view`, `docs/COMMANDS.md`): the checklists in the editor. A picker over the lists (title, open entries) or a list named by id or slug (type `TASK_CHECKLIST`, `<Tab>` completes it) opens in a buffer of its own, newest entry first, a ticked one dimmed; its keys (`keys.checklist`, `g?`) add an entry (`#word` = tag), tick and open again, open the entry as a file, delete it (asks), make it a task of an area, filter by tag, period (`since:`/`until:`, `7d`, `2w`, `today`), words and state through `checklist.filter`. Every write goes through the write door on the version read. (`:Tasks lists` stays the named lists of the dashboard.) `:Tasks attach` takes the id of a checklist entry (`_list-<list>/<slug>`, `<Tab>` offers them once `_` is typed), and a buffer of the entry follows it into the folder form. Spec `tasks_checklist_view_spec`.

- Contacts import and export through the contract (`tasks-export/1` and `tasks-ops/1`, additive, capabilities `contacts_export`, `contacts_import`), so a front end that cannot start the CLI (tasks-desktop, the web variant) has the same way: the read method `contacts_export` answers `tasks.contacts_export`, the file text of `tasks contacts export` (vcf or csv, the filters, the formula guard and `raw`), and the operation `contacts_import` takes the text of a picked file and answers its `report` (made, duplicates with the id of the holder, refused, problems, messages); a dry run is the preview, a duplicate never overwrites, no text names a mail address or a number. `contacts_io.import_text` (the file import reads and calls it) and `contacts_io.select` (the selection the CLI and the method share). Spec `tasks_contacts_io_spec`, goldens `contacts-export`, `result-contacts-import`.
- Meeting extras (concept 4.4, 4.7): `tasks-export/1` and `tasks-ops/1` (additive, capabilities `meeting_agenda_proposals`, `meeting_prep`, `meeting_overlap_ok`). `tasks.meeting` carries `agenda_proposals`, what the agenda could take from the open tasks of the meeting and their open questions (the revision now covers those task files); `meeting_new` takes `prep` and `prep_title`, a preparation task due the day before that the meeting names in `tasks:` (taken back when the meeting cannot be written; `prep { id, file }` in the entry); a meeting takes `overlap: ok` (entry field `overlap`, `meeting new/set --overlap=ok`): it may share its time, `check` gives it no `meeting-overlap`, a wrong value is `meeting-bad-overlap`. `meeting-overlap` compares only meetings of the same zone `tz` (the engine reckons no zones; two meetings at 10:00 Vienna and 10:15 New York were a false hint). Spec `tasks_meeting_extras_spec`, cases in `tasks_meetings_check_spec`.

- Checklists (`tasks_nvim.checklist`, `docs/ENGINE.md` "Checklists"): several lists of short entries per vault, each a folder `_list-<slug>/` (no area; `list.md` holds its name), one file per entry (`title`, `created`, `done`, `tags`, Markdown text; the folder form with `assets/` for attachments). `tasks-export/1` (additive, capability `checklists`): the documents `tasks.checklists` and `tasks.checklist` (methods `checklists`, `checklist`; the filter `since`, `until`, `tag`, `q`, `state` and the tags of the list with their counts), the write operations `checklist_new`, `checklist_set`, `checklist_delete` (only an empty list), `entry_add` (a `#word` of the line is a tag), `entry_set`, `entry_delete` (with the attachments) and `entry_promote` (a task of an area with the entry's title, text, tags and attachments; `from` in the result). `attach` and `board_save` take an entry's id (`mutate.attach_target`); no index is written for a list. `entry_set` takes `done_on` (the way back of an opening ticks the entry on its day again); a list folder that is a link is written through by no operation; a list that holds only what a system leaves (hidden files, `desktop.ini`, `Thumbs.db`) is deleted. Spec `tasks_checklist_spec`.
- Contacts import and export, offline (`tasks_nvim.contacts_io`, CLI only, no contract change): `tasks contacts import <file> --area=<area> [--as=vcf|csv] [--delimiter=] [--dry-run] [--format=json]` reads vCard 3.0/4.0 (`FN`, `N` as a fallback, `ORG`, `TITLE`, `EMAIL`, `TEL`, `TZ`, `NOTE`, `CATEGORIES`) and CSV (UTF-8, delimiter detected and named, header aliases) and makes contact files; a mail already held (in the vault or earlier in the file, case ignored) is reported as a duplicate and never overwrites; a property or column without a field is named, an invalid mail, number or zone is dropped with a message, and no message names a mail address or a number. `tasks contacts export --format=vcf|csv [<area>] [--tag=] [--org=] [--version=3|4] [--delimiter=] [--bom] [--out=<file>]` writes them again (CRLF and 75-octet folding in the file)
- Index summaries no longer start from an image line: `model.first_paragraph` skips a line of nothing but images (a pasted screenshot), a relative link or image in a summary is rebased to the task's folder as seen from `ROADMAP/TASKS.md` (`tasks/<slug>/...`, URLs, anchors and absolute paths stay), `check` gives the hint `summary-missing` (severity `info`, in `result.hints`) for an open task whose summary stays empty, and a task whose first line is a pasted image link says so (`frontmatter-missing`: "line 1 holds a pasted image link instead of the opening ---"). Specs in `tasks_model_spec`, `tasks_index_spec`, `tasks_check_spec`.
- Participants of a meeting resolve to contacts (`tasks-export/1`, additive, capability `participant_contacts`; `contacts.index`/`resolve`/`history`): a name that links to a contact (`[Rick](<area>/rick) (Lead)`, new `link` of `Tasks.MeetingParticipant`) or a mail address exactly one contact holds (case folded) gives the participant `contact` in `tasks.meeting`; an address several contacts hold is never guessed (`contact_candidates`, `check` hint `meeting-participant-ambiguous`); `tasks.contact` carries `history` (its meetings, derived, latest first). Nothing is written into the files; a link to an existing contact is no dead link for `check`. `tasks meeting show` and `tasks contact show` print the contact and the meetings. Spec `tasks_participant_contacts_spec`.
- Contacts (`tasks_nvim.contacts`, `tasks_nvim.contact_write`, `docs/ENGINE.md` "Contacts"): one file per person, `<area>/CONTACTS/<slug>.md`, in the id namespace of the area (`vault.has_plan_or_project`, `move_area` and `check` know them: `contact-id-taken`). `tasks-export/1` (additive, capability `contacts`): the documents `tasks.contacts` and `tasks.contact` (the methods `contacts` and `contact`), the write operations `contact_new`, `contact_set` (`inverse`, `if_match`) and `contact_delete` (the `inverse` makes the contact again); `check` codes `contact-name-missing`, `contact-bad-email`, `contact-bad-phone`, `contact-bad-tz`, `contact-too-many`; the CLI `tasks contact new|set|delete|show` and `tasks contacts`. No mail address and no phone number is named in a finding, a `problems` entry, an error or a note (`contacts.scrub`); a contact lives in any area, no place is checked
- `tasks-ops/1` (additive, capability `node_result`): `node_set` takes `result`, the `**Ergebnis:**` line of the point's exercise block, written before the state so one call writes the proof and closes the point; the inverse gives the whole note back. `tasks point <id> <key> --result=<text>` does the same (`--state` becomes optional when a result is given).
- Exercise blocks under a learning point (`tasks_nvim.exercise`, `docs/ENGINE.md` "Exercise blocks"): the note of a `Üben:`/`Mini-Projekt` point carries `**Aufgabe:**`, `**Fertig, wenn:**`, `**Nachweis:**` and `**Ergebnis:**`; a point with a `Nachweis` is learned only with a result (`lernbaum.set_state` refuses, `lernbaum.set_result` and `paths.point` `result` write it), and `check` hints `path-exercise-vague` for exercise points with no task text.
- `:Tasks agent <id> kind=handoff mode=run` watches the job and offers the summary ai-desktop returns (`handoff-summary/1`): checked first (`review.handoff_summary`: schema, job, date, 4096 bytes, control characters, the four headings in order), shown as text in `tasks://summary/<id>`, and written only after a yes as the section `## Agent-Verlauf (Job <id>, <date>)` with the headings one level down, through `set_section`. A failed or cancelled run reports no summary, `summary_error` is named. Spec `tasks_handoff_summary_spec`.
- `:'<,'>Tasks new` (with an area, and the form without one) writes a `code-ref/1` block under `## Kontext` of the new task (contract `appkit/schemas/code-ref/1`): repository name, HEAD `sha` (`dirty` for unsaved or uncommitted changes), repo-relative `file`, the whole `lines` range, `lang`, the `symbol` where tree-sitter has it and an `excerpt` of at most 4 KiB cut on a whole character (`truncated`). The block is checked with a Lua port of the reference check (`tasks_nvim.code_ref.problems`, specs against the goldens copied from appkit `94a97ff` into `TESTS/golden/code-ref/`); an invalid document is never written. In a private area (`new.private_areas`, or any area of a vault folder named in `new.private_vaults`, default `tricentis-vault`) the excerpt is written only after a yes. The block stands in the file before `new.open_after` asks; `refs:` is unchanged. Spec `tasks_code_ref_spec`.
- `:Tasks open [<id>] --desktop | --web` shows a task alone in tasks-desktop (`http://127.0.0.1:<port>/#task=<id>`, port from its `hub.json`) or in tasks-web (`open.web_dir`, `tasks.html#task=<id>`); no id means the task of the buffer, else the one created last; on the workstation only `--web`. After `:'<,'>Tasks new <area>` the option `new.open_after` (`ask` default, `always`, `never`) decides whether the task opens there (new module `tasks_nvim.open_app`, `tasks_nvim.ai.hub_record_of`). Spec `tasks_open_app_spec`.
- The items of `tasks.learn_next` and `tasks.learn_notes` carry `etag`, the version of their path file (as `PathEntry.etag`), so a page writes a point with `node_set` on the version it read (`if_match`; a change in between is a `conflict`) instead of blindly.
- `snapshot.projects[]` carry `stage` (capability `requires`), the words of a path's stage: `done`, `parked`, `waiting` (an open hard requirement), `doing` (`status: doing`, or a plan or task of it finished), else `idle` (`requires.project_stage`), so a map of paths and projects needs no rule of its own.
- `requires` (capability `requires`): an id whose area only another configured vault has (`setup({ vaults })`, as a milestone's `includes` reads it, now `vault.area_of_other_vault`) is `kind: "foreign"` instead of `unknown` (no `requires-unknown` then), and a `[[slug]]` that names no or several ids is in the list as `kind: "unknown"` with its text as written (it was missing; `check` keeps saying the link problem), so the map draws a box for every entry.
- `requires` (capability `requires`): an id of another vault (`<vault>:<area>/<slug>`, `<vault>/<area>/<slug>`) and a broken entry stay in the list of the documents as `kind: "foreign"` and `kind: "bad"` (`id` as written, `met: false`, never in `waiting_on`, no gate held), so a map draws them as a box; they stay the file's fault `path-bad-requires` / `project-bad-requires` for `check`. `tasks path` prints them as `foreign` / `bad`.
- `tasks done <id> --commit [--commit-message=<text>]` commits the files the finish wrote in the vault at once (`tasks_nvim.vault_commit.snapshot`/`changed_since`: what differs afterwards from before, without the generated index files), from the staging area of `tasks commit`, so other sessions' files stay out. Without `--commit`, `done` prints a line `commit-paths` for `tasks commit`.
- `tasks learn next` filters its text output by `NVIM_MACHINE_ROLE` when `--machine` is not given, as `tasks path` does (`private` takes `wsl` points too); a first line `machine` says so, `--machine=all` shows every point, an unknown role filters nothing (`note` line), `--format=json` and the contract stay whole.
- `tasks push [<sha>...] [--attempts=n] [--dry-run] [--no-sync]` pushes your own commits of a shared vault from a throwaway worktree on `origin/main` (new module `tasks_nvim.vault_push`): conflicts in generated files are solved by rendering the index (`TASKS.md`) or keeping both sides' lines (`Backlog/README.md`, `_Telemetry/history/*.jsonl`), any other conflict names the file, a rejected push starts again (5 attempts), the pre-push hook sees only the worktree, the shared checkout is rebased afterwards with the files of other sessions kept (an autostash that conflicts in a generated file is rendered anew and dropped), and the worktree is removed with `git worktree remove`. Replaces the script `TOOLS/scripts/push-vault.sh` of the tasks-vault.
- `tasks merge-driver install|status` sets up git's merge driver `tasks-index` for the generated `ROADMAP/TASKS.md` (new module `tasks_nvim.vault_merge`; the lines for `.gitattributes` also give `Backlog/README.md` and the history series the built-in `union`). A rebase, cherry-pick, `pull --rebase --autostash` or `stash apply` no longer ends in a conflict in a generated index; the next render makes the file right, the pre-push gate (`index-stale`) stays the control.

### Fixed

- The `link` and `image` of a learning point keep a target with parentheses balanced one level deep, as CommonMark
  allows it (`[Prozess](https://de.wikipedia.org/wiki/Prozess_(Informatik))`): they ended at the first `)` and named
  the wrong page. A target without its closing `)`, or nested deeper, is no link; a linked image gives both. A link
  needs a text (`[](x)` is none, an image may have an empty one), and after the target only a title in `"…"` or `'…'`
  may stand: before, anything up to the next `)` was taken. The same rule as the links inside a label in
  tasks-desktop. Spec `tasks_lernbaum_spec`.
- The `Ergebnis` of an exercise block is one line: `node_set` with a `result` that breaks a line (CR, LF, VT, FF,
  U+0085, U+2028, U+2029) is `invalid_argument` "node_set: result must be one line", and `tasks point --result=`
  refuses it too (`exercise.breaks_line`). A second line `**Nachweis:** …` in a result added a second mark to the block.
  Spec `tasks_path_result_spec`, `tasks_exercise_spec`.
- `tasks ci --own-since=<rev>` under `ci.strict`: a claim of a task that is not open any more (`claim-orphan`) failed
  every push of its area, though the claim file lies in the clone's git folder and no push could settle it (on
  2026-12-15, 70 of them held up every vault push of one machine). It now counts only for a push that changes that task
  (its open file or folder, or its file in `Backlog/`) and is printed as `not counted` otherwise
  (`ci.orphan_is_pushed`). Spec `tasks_ci_claim_orphan_spec`. Task
  `tasks.nvim/pre-push-gate-verwaiste-claims-anderer-sitzungen-sperren`.
- `tasks ci --own-since=<rev>` under `ci.strict`: another session's claim that ran out (`claim-expired`) failed every
  push of its area, though only that session could settle it. It now counts only for a push that changes the claimed
  task (its file, or the folder of a folder task) and is printed as `not counted` otherwise (`ci.claim_is_pushed`).
  Spec `tasks_ci_claim_expired_spec`. Task `tasks.nvim/tasks-ci-unter-ci-strict-ein-abgelaufener-claim-einer`.
- The CLI without `--vault`, run from a linked worktree of the vault's clone while `$TASKS_VAULT` names the main
  checkout, read and wrote the main checkout: a session working in a vault worktree of its own changed files other
  sessions keep uncommitted there. `$TASKS_VAULT` now gives way to the same folder of that worktree
  (`vault.worktree_vault`); in the main checkout, another repository or outside any it stays as it was. Spec
  `tasks_vault_worktree_env_spec`. Task `tasks.nvim/tasks-ohne-vault-in-einem-vault-worktree-schreibt-in-den`.
- `move_area` rewrites the `includes:` of the milestones that name the moved task (`tasks-export/1`, additive: the
  kind `milestone` in `references` of the dry run and in `rewritten`); before, `check` warned
  `milestone-include-unknown` and the milestone stayed open until the id was fixed by hand. Spec
  `tasks_moves_milestone_spec`. Task `tasks.nvim/move-area-zieht-includes-der-meilensteine-mit`.
- `tasks check`: `claim-orphan` and `claim-expired` told you to run `release <id>`, the verb that wakes the tasks
  parked with `waits_for`; they now name `unclaim <id>`. `unclaim` clears the claim of a finished task with no open
  file left whoever holds it (it reserves nothing); the claim of a task this checkout does not know (open in another
  worktree) keeps its guard (`--force --note=`). Spec `tasks_claim_orphan_spec`. Task
  `tasks.nvim/check-claim-orphan-empfiehlt-release-statt-unclaim`.
- `tasks push`: a conflict that lies only in the frontmatter of a task file (`done` moved the task and set `updated`
  while another session set `updated` and added fields) ended the push with `not a generated file`. A task file is now
  merged field by field (`vault_push.merge_task`): one side's change wins, `updated` changed on both takes the later
  date, the body is merged by lines; two different values of another field (or the same lines of the body) stay a
  conflict whose message names them (`both sides changed status`). Specs `tasks_vault_push_frontmatter_spec`,
  `tasks_vault_push_frontmatter_conflict_spec`. Task
  `tasks.nvim/tasks-push-konflikt-nur-in-updated-zeile-bei-done-und-fremder-aenderung`.
- `entry_to_item` (`tasks-export/1`) wrote the real date into `updated:` of the entry that took the point:
  `do_entry_to_item` did not hand `today` to `checklist.to_item`, so the golden `result-entry-children` failed on any
  other day than the one it was written. Task `tasks.nvim/golden-result-entry-children-haengt-am-echten-datum`.
- `tasks push <sha>` of a commit that builds on local commits `origin/main` does not have (`tasks push HEAD` after two
  commits) picked the named one alone: a conflict that sent you to solve a file (`not a generated file`), or worse,
  without overlap a push of the head without its predecessor, reported as `pushed`. It now refuses with the missing
  commits and the `tasks push <a> <b>` line; `--with-parents` takes them along (a note names each). A predecessor an
  earlier push landed by patch is none; named commits go out in the order of history (`vault_push.chain`). Spec
  `tasks_vault_push_chain_spec`. Task `tasks.nvim/tasks-push-head-mit-mehreren-eigenen-commits-meldet-einen`.
- `tasks push` from a linked worktree in a scratch folder put its throwaway worktree next to the caller, outside the
  trusted roots, and the vault's pre-push gate refused it (exit 2); it now sits next to the clone's main checkout
  (`vault_push.main_checkout`). Spec `tasks_vault_push_place_spec`. Task
  `tasks.nvim/tasks-push-hilfs-worktree-ausserhalb-von-testing-trust-roots`.
- `tasks check` and the check of `:Tasks index`: the summary line names the findings at severity info apart
  (`(0 error, 4 warning, 3 info, 102 hint)`); they were counted as warnings, so the count did not match the `warn`
  lines above it (`project-no-paths-section` on 2026-12-13). `res.warnings` and the gates are unchanged; the new
  `res.infos` is the info part of it. Task `tasks.nvim/check-textausgabe-zeigt-project-no-paths-section-nicht`.

- `check --sources --fix` held a move to a BROADER page but still wrote a topic page replaced by an area page of the same
  depth (ETSI `/technologies/multi-access-edge-computing` -> `/technologies/ict-infrastructure-operations`). It is now
  `kept` (`--allow-broader` takes it) when the parent is the same, the old last segment has two words or more and the
  new one shares no word with it; the `redirected` line says `another page of the section: check by hand`. Spec
  `tasks_sources_spec`; task `tasks.nvim/check-sources-fix-seitwaerts-umleitung-auf-eine`.
- `tasks reopen` (and the operation `reopen`) on a finished plan, project or learning path (`closed_kind`) put it into
  `ROADMAP/tasks/` as a task; it now goes back to `ROADMAP/plans|projects|paths/` (a folder one as a folder with its
  assets), as `planning` (or `doing`/`parked`), without `closed_kind`. Spec `tasks_reopen_plan_spec`; task
  `tasks.nvim/reopen-holt-einen-geschlossenen-plan-als-task-zurueck-done`.
- `task_delete` removes the claim of the task it deleted (not in a dry run, not when refused): a task made again with
  the same id is no longer held by the old claim. Spec `tasks_task_delete_spec`.
- A finished project or plan named in `new --project=`/`--plan=`/`--touches=` (and in `check`) is known again when the
  vault comes from `setup` or `$TASKS_VAULT` instead of `--vault`; `project:` warned since the change below. Spec
  `tasks_edges_spec`.
- `attach` copies the file and bumps `updated` under the lock of the task file, the lock `task_delete` takes: a delete
  during an attach no longer leaves an attachment and its folder without a task, and an attach to a task deleted
  meanwhile fails ("was deleted meanwhile") instead of answering success. Spec `tasks_task_delete_spec`.
- The move of an old claim (`<checkout>/.claims` into the shared git folder, on a write) keeps an old claim file that
  cannot be read (a lock of another program) where it lies, still read, to move on a later write; before it removed
  the file without having moved the claim. A file that reads but is no claim still goes. Spec
  `tasks_claims_worktrees_spec`.
- `project:` takes only a project as a finished project, like `plan:`: `check` (`project-unknown` for a task,
  `plan-project-unknown` for a plan file, instead of the warnings `project-done` / `plan-project-done`), `set` and `new`
  (refused with `details.problems` `project-unknown`) no longer take the id of a finished task, plan or learning path
  as a project. `plan_new`/`plan_set` already asked for an open project. `projects.finished_lookup(root, kind)` is the
  one lookup for both. Specs `tasks_edges_spec`, `tasks_projects_spec`.
- `plan:` takes only a plan as a finished plan, like `touches`: `check` (`plan-unknown`), `set` and `new` (refused
  with `details.problems` `plan-unknown`) no longer take the id of a finished task, project or learning path as the
  plan of a task. Specs `tasks_edges_spec`, `tasks_plans_spec`.
- `touches` takes only a plan as a finished plan: `check` (`touches-unknown`), `set` and `plan_set` (refused
  with `details.problems` `touches-unknown`) no longer take the id of a finished task, project or learning path, which
  share the Backlog with closed plans. A finished plan is told by `closed_kind: plan` (or, closed before the mark, the
  keys only a plan has), as in `projects.finished_kind`. Spec `tasks_touches_spec`.
- `entry_move`: an entry whose file cannot be read (rights, a lock of another program) is named so with the code
  `io` (`tasks-ops/1`), no longer as `no entry` / `not_found`; only an entry in a file and a folder at once was told so
  before. `checklist.entries` gives its errors by slug as a third answer. Spec `tasks_checklist_order_spec`.
- `:Tasks list` in the editor shows a claimed task as `doing`, as `tasks list` does since `claim` writes only
  `.claims/`: `--status=doing` finds it (also in the built-in dashboard, read anew on every load, and in the counts of
  the named lists), and the outputs of `--to=` (buffer, file, csv, quickfix, mdview) and the dashboard's export name its
  status `doing`. Spec `tasks_list_claimed_editor_spec`.
- An expired claim in the shared claims folder no longer hides a valid claim an older tasks.nvim left in a checkout's
  `.claims/`: `read`, `list` (and so `claim`, `next`, `list`) take the claim that runs longer, the shared one on a tie;
  the move into the shared folder keeps that one instead of always dropping the old file; `check` names an orphaned old
  claim at the file where it lies. Spec `tasks_claims_worktrees_spec`.
- Claims live in the git folder every worktree of a vault's clone shares (`git rev-parse --git-common-dir`, usually
  `.git/.claims/`), no longer in each checkout's `.claims/`: a claim made in one worktree now holds in every other one
  (`next` and `list` no longer offer the task there, `busy` sees it, `done` writes `started` from it). Decision D1 of the
  review of wave 1 (2026-12-07, "Gemeinsamer Git-Ordner"). A vault without git, or one below the top of its repository,
  keeps `<vault>/.claims/`. A claim an older version left in a checkout is still read there and moves into the shared
  folder on the next claim; the shared one wins. `claim` also takes a lock on the claim file, so two worktrees claiming
  at once have one winner. `claims.dir(root)` and `claims.path(root, id)` name the place; `check`'s `claim-orphan` names
  the file. Spec `tasks_claims_worktrees_spec`.
- `tasks.contact`: the revision follows another holder of the same address also when the address has a capital beyond
  ASCII (`JÖRG@x.de` beside `jörg@x.de`): the lookup asked with `string.lower`, the index keys by `contacts.mail_key`
  (since 12e7c6b). Spec `tasks_contacts_review_spec`.
- The view `tasks` of a tree (the own tree of filetree.nvim) shows a claimed task as `doing`, as `list` does: since
  `claim` writes only `.claims/`, its state column read the file's `open`. The drive through the real tree
  (`TESTS/tasks_tree_drive_spec.lua`) checks the claim file instead of a `status: doing` in the task file. `claim`
  and `unclaim` (from the tree or typed) ask the view to read again, as a claim writes no index a watcher would see.
- Contacts, smaller faults: a dry run of an import names the ids the real run makes (it did not see a slug taken on
  disk after the first); `contact_set` refuses a second bad mail address or number in a file that has one already (the
  faults are counted per kind); a mail address is a duplicate in any case beyond ASCII too (`JÖRG@x.de` is
  `jörg@x.de`, `contacts.mail_key`); an id in another case than the file (`anna` for `Anna.md`) finds no contact on
  Windows either; a lone CR in a note no longer breaks a vCard line; an unknown area of `tasks.contacts` and a broken
  id of `tasks.contact` are said back without a mail address or a number. Spec `tasks_contacts_review_spec`.
- `tasks contacts export` without `--out` writes the same bytes to stdout as with it: the lines of vCard and CSV end in
  CRLF. Before, the cleaning of the output took the CR away (and on Windows the text mode of stdout made CR CR LF of a
  CRLF); the other control characters are still cleaned, as in every output of the CLI. Spec `tasks_contacts_io_spec`
  (also through a real stdout).
- `tasks contacts --area=<area>` lists the contacts of an area; an area named `import` or `export` could not be listed
  before, its name went to the subcommand. `tasks contacts import` and `export` are unchanged. Spec
  `tasks_contacts_io_spec`.
- Contacts: `contact_set` and `contact_delete` no longer write through a contact folder (the folder form) that is a
  symbolic link or junction out of the vault, and `contact_new` and `contacts_import` no longer write into a `CONTACTS`
  folder that is one; they answer `forbidden` and name no path. Spec `tasks_contacts_spec`.
- `plan_set`/`project_set`/`path_set`: the first write of `status` on a file that has none (a fault of the file) no longer answers with an `inverse` that sets `status` to `null`, which this very op refuses (`status` cannot be removed). The inverse leaves `status` out; a patch with nothing else has no inverse.
- Reports: the id of a reference work in the text of a report (`lib.nvim/ref/status`) is a reference; before only a
  link to its file was. `<area>/ref/<name>` names a reference work or nothing, never the report or task `ref`
  (`<area>/ref` alone still names that one).
- Reports: the `README.md` of a folder `reports/` or `nachschlagewerke/` (any case) describes the folder and is no
  document: `tasks.reports` does not list it, `tasks.report` does not find it, a link to it is a file.
- Reports: the table of references takes a link to a task file (`ROADMAP/tasks/x.md`, a folder task, a finished task
  in `Backlog/`) as the task, not as a file; gives a link in another case (on a disk that ignores case) the target in
  the spelling of the disk, so its report id is one `tasks.report` finds; takes a report folder of a folder that is no
  area as files only; reads a link address with balanced or escaped parentheses (`x_(1).md`) whole; and finds a report
  id with a dot in its name (`ALL/2026-11-30_v1.2`).
- Contacts: `contacts.scrub` let a number through whose last digits look like a day (`+49 30 1234-56-78`), and an
  address with letters beyond ASCII (`jörg@müller.de`) or a `/` in its local part only in part. An import refuses a
  record whose name is an address or a number (Outlook writes the address as `FN` without a name) instead of making a
  contact whose id names it, and cleans the notes of control characters (ESC, C1, U+2028/2029; a lone CR ends a line).
  The undo of `contact_delete` takes a file with CRLF line ends (it was refused as a control character), and an error
  of a contact op scrubs its `details` too, without a slug suggestion made of an address. Specs
  `tasks_contacts_spec`, `tasks_contacts_io_spec`.
- The parse cache of the meeting files (`meetings.from_file`) was emptied whenever it overflowed (2000 entries), as
  the one of the task files was: with more meetings than that it never served a file. It now keeps what it has once
  full (`meetings.PARSE_CACHE_MAX`) and drops the entries of files that are gone (at most every 5 minutes). Spec
  `tasks_meetings_parse_cache_spec`.
- The parse cache of `model.from_file` was emptied whenever it overflowed (5000 entries): on a vault with more task
  files than that every snapshot parsed every file again. It now holds up to `model.PARSE_CACHE_MAX` (20000, about
  4 KB each); once full, it drops the entries of files that are gone (`done` moves every file; at most every
  5 minutes) and keeps the rest. A repeated snapshot of a vault with 6000 files: 5.9 s -> 1.8 s. Spec
  `tasks_backlog_cache_spec`.
- `check --sources --fix` no longer replaces a page by a broader overview of its section without a word: a permanent redirect to a path with fewer segments in the same section (`/a/b/c` to `/a/b`) is `kept` (`broader page: check by hand`), `--allow-broader` takes it; without `--fix` the `redirected` line says the same (`sources.broader`). A sideways move (`/a/b/c` to `/a/b/d`) is fixed as before. Spec `tasks_sources_spec`.
- `check --sources --fix` no longer pins an evergreen link to today's version: a permanent redirect that only changes the query (`?view=aspnetcore-11.0`) or lands on a path with a version or date segment the link did not have (`/docs/2026-07-28/...`, `latest` turned into a number) is `kept` with the reason; `--allow-version-pin` takes such moves (`sources.pins_version`). Spec `tasks_sources_spec`.
- `check --sources` no longer counts a link to a single-page app as alive: a 2xx from a host that answers 200 for any path (`sources.SPA_HOSTS`, starting with `help.sap.com`; `--spa-host=<h,...>` adds hosts) is `unverified` ("SPA: check in the browser", cell `Single-Page-App, Inhalt im Browser prüfen <date>`), counted on its own and no reason for exit 1. Spec `tasks_sources_spec`.
- `unclaim` (`claims.release`, `:Tasks unclaim`) of a task already finished in another checkout of the vault (its file in `Backlog/`) writes no file: only the claim goes, the CLI says `unclaimed <id> done` and names the finished file and an open copy a failed autostash left over. Before, it set that copy back to `open`, so a finished task appeared open again. Spec `tasks_claim_spec`.
- `meeting_new` with `prep`: a Lua error while the meeting is written takes the preparation task back too (it is raised again afterwards); a meeting title near the limit gets a preparation title cut to the limit with an ellipsis instead of `payload_too_large`; without `lang` the words ("Vorbereitung:"/"Prepare:") follow the vault's marker file (`lang`), not always German. Spec `tasks_meeting_extras_spec`.
- `checklist_delete` (`checklist.list_delete`) checks and removes a list under the lock of its `list.md`, and `entry_add` (`checklist.add`) takes the same lock before it creates an entry: an entry added at the same moment either comes first (`conflict`) or finds the list gone (`not_found`, or `locked` while the delete runs), never a folder with the entry and without its `list.md`. A lock file beside `list.md` is no system file the delete sweeps away. Spec `tasks_checklist_spec`.
- The link of an attachment never lands inside the frontmatter: a task just opened (`:Tasks new` with "Yes, attach a screenshot") has its cursor in line 1, and the link replaced the opening `---`. With the cursor in the frontmatter the link goes in as a line of its own after the summary, before the first `## ` heading. Spec `tasks_attach_ui_spec`.
- `bin/tasks` hands nvim the script path in Windows form (`pwd -W`) in Git Bash (MINGW/MSYS): with `MSYS_NO_PATHCONV=1` the `/e/...` path reached the native nvim unconverted and every command failed. Spec `tasks_launcher_spec`.
- Ticking off an exercise point in the editor (learn mode, `ui.learn.set_point_asking`) asks for the result when the point's `Nachweis` has no `Ergebnis` yet: the question names the `Nachweis`, the answer is written as the `**Ergebnis:**` line together with the state (a saved buffer through `paths.point`, an unsaved one in the buffer, where the lines below the note move), a cancelled question changes nothing and an empty answer is refused. Before, the engine's refusal "learned needs a result" was all the reader got, and the line had to be filled in by hand first; under `{safety}` the reader is asked whether the text was read before the result. Spec `tasks_learn_result_ask_spec`.
- `tasks contacts export --format=csv` no longer writes a cell that starts like a spreadsheet formula (`=`, `+`, `-`, `@` after blanks, a tab or a CR) unchanged: a name `=HYPERLINK(...)` or a phone `+49 30 1234` is written with a leading `'`, so it is text when the file is opened. The import takes the `'` away again (also for a file a spreadsheet saved), a `'` that was part of the value is doubled, so export and import round-trip exactly; `--raw` writes the cells as they are. Spec `tasks_contacts_io_spec`.
- `:'<,'>Tasks new` writes the `refs:` entry of a selection relative to the git root of the file and with the whole range (`lua/a.lua:5-12`); it was relative to the working directory of the editor (a wrong path from any other folder) and named only the first line.
- `tasks push` no longer reports `pushed` for a pick that could not be committed (signing, a hook, a lock): only a pick that leaves nothing staged is skipped, any other failure is an error with git's words; the pushed list is taken before the push, and a push counts only when the head is on the remote afterwards (`nothing new landed` as a note otherwise).

- `plan_set`, `project_set` and `path_set` no longer name the file by its path on this machine when the frontmatter cannot be written (`cannot change C:/…/x.md: …`, e.g. a line holding a map the writer does not rewrite): the message is redacted like every other one of the contract.
- `:Tasks done`, `:Tasks plan-close`, `:Tasks project-close` and a finish from the dashboard (`batch.done_many` through `dash_core.apply_done`) in the editor no longer date refs with git while the editor waits: a generated block of a `chain.marker_docs` document that was written with `--stale=refs` is left as it is, and the message names it (`plan_scope.refresh_document(..., { defer_stale_refs = true })`, `done_flow` option `defer_stale_refs`). The CLI's `tasks done` renews such a block as before.
- `:Tasks attach <id> from=clipboard` no longer freezes the editor while the clipboard tool runs (`powershell.exe -STA` on Windows, 80-450 ms): the image is read through `lib.nvim.clipboard_image.save_async` and attached when it is there (`attach_source.attach_async`). A newer `from=clipboard` to the same task drops an older one still waiting, before anything of it is written (an attach to another task meanwhile drops nothing); the vault is the one of the call. With an older lib.nvim (no `save_async`) the editor waits as before. The CLI and `tasks-ops/1` still wait.
- A checklist is no summary: a task, plan, milestone or meeting without `summary:` whose text starts with checkbox items (`## Akzeptanz` with `- [x] it ships`, an agenda `- [ ] Blockers`) no longer shows those lines, marks and all, as its summary. `model.first_paragraph` skips checkbox items (`-`, `*`, `+`, `1.` with `[.]`) and the indented lines below them, and a checkbox item ends a paragraph of text before it; a list without boxes is still text.
- The generated overview of a project (`projects --of=<id> --write=<file>`, the block of `project-new --template=learning`, the refresh after a finish) is written in the language of its document (German or English words outside the generated blocks), else the language of the vault's marker file (`tasks-vault.json`, `lang`), else German: `Lernpfad | Status | Punkte | Offen | Fortschritt`, `Noch keine Pläne und keine Lernpfade.`, `Eigene Tasks des Projekts: n offen.` (`projects.WORDS`, `projects.lang_of`, `projects.lang_for`). An English block in a German document is stale once (`--check`) and is rewritten by the next `--write`.
- A learning path (or a task, plan, milestone or meeting) without a `summary:` whose text starts with `## Lernpunkte` no longer gets its checkbox lines as summary (`- [ ] Root {#root} - [x] First {xp=60} …` under the title in `tasks.paths`/`tasks.path` and the app): `model.first_paragraph` skips the sections `## Lernpunkte`/`## Learning points` and `## Level`/`## Levels`/`## Stufen` as the learning tree and the levels read them (a level-2 heading, up to the next heading of level 1 or 2). Such a path has an empty summary; text before or after those sections is taken as before.
- A vault given relative to the working directory (`--vault=.`, `--vault=../vault`) is made absolute once, in `vault.root`. With `.` the `link-repo-absent` hint did not apply (the folder above `.` was unknown, so the links stayed warnings), and the contract's documents named the file by its base name only, redacted every `.` of a message (`lib<vault>nvim`) and gave the vault the id `.`.
- `check` no longer warns once per link when the links of a learning path, task, plan, project or meeting lead into a neighbour repo that is not checked out on this machine (the first folder outside the vault the link names is not there at all, e.g. `../../../../Literatur/...`): one hint `link-repo-absent` per repo counts them, "repo ../Literatur is not checked out: n link(s) in m file(s) unchecked (line N: the first in this file)". A file missing in a repo that is there stays `path-link-missing` / `link-missing`. `tasks ci` gates as before, only without those warnings; `path-new --from=` no longer refuses a draft for such links (they are a hint). New `mdlinks.outside_folder`.
- `check` no longer warns `blocked-by-parked` for a task that is `parked` itself: a chain shelved on purpose (the same `waits_for`, one parked task behind the other) is no fault. An open task behind a parked one is still warned about. The plan state of such a task stays `stuck`; `next` offers neither.
- `:Tasks plan`, `:Tasks estimate` and `:Tasks quickwins` with `--stale=refs` no longer make the editor wait for git: as `:Tasks list` does, every other criterion first, the refs of what is left in the background (`staleness.compute_async`), then the scope again with the dated refs. A newer command of the same name cancels the delivery of the older one; `ui.cmd.pending_ref_checks()` counts these checks too. The CLI stays synchronous.
- A write through the door in the editor (`:Tasks meeting new|close`, `:Tasks reopen`, adding an agent's review or proposal) no longer waits for git: right before `ops.run` the editor asks git for the commit of the engine (`engine.git` in the head of every document) in the background (`contract.prewarm`); a document made while git runs says `unknown`. `setup()` starts no process. The CLI and `tasks-host` do not prewarm.
- `path_levels` writes the words of the level lines in the language they use already (`Path done`, `Reward:` stay English), else in the language of the vault's marker file (`tasks-vault.json`, `lang`), else German (`lernlevel.lang_of`, `lernlevel.WORDS`).
- A dry run of `tasks-ops/1` reserves the ids earlier operations of the request take, for `new`, `plan_new`, `project_new` and `path_new` alike: a second plan of the same title (or a task and a plan of one slug) gets `-2` in the dry run as in the real run.
- `path-link-missing` compares a link with the images and badges it leaves to their own findings by the file it names: `./assets/x.svg` or `assets/x%20y.svg` next to an image `assets/x.svg` (or `assets/x y.svg`) is no second warning. `path-image-missing` finds a percent-escaped image (`assets/x%20y.svg` names `x y.svg`).
- `tasks path` shows a level in percent as whole XP (or points), rounded up: 25 % of 505 XP is 127 XP, the point at which it is reached, not 126.25.
- A refused write on a claimed task names `--by=<owner>` first (for your own claim), `--force --note=` after it; `--help` names `--by` (and `--force --note=`) for `set`, `done`, `attach` and `folderize`.
- A link to a machine's path (`$REPOS_DIR/x.md`, `~/x.md`) is no relative link: `link-missing` and `path-link-missing` no longer call it dead, and `folderize` no longer puts a `../` before it.
- An open learning path of a project (`project:` in the path file, status other than `parked`) is open work of it: `check` no longer calls a curriculum of open paths `project-no-open-work`, and `project-close` / `project_close` refuse while such a path is open (it is named in the message and in `details.holding`), as for an open plan. A finish by `done` does not close such a project either.
- `path-link-missing` / `link-missing` fold `..` of a relative link by the text, the same on every system: on Linux a link out of a folder that is not there yet (`../tasks/x.md` of a draft whose `ROADMAP/paths/` is not made) counted as dead, on Windows it did not.
- `check` names the line of the file for the findings of a learning path's tree and levels (`path-duplicate-key`, `path-bad-mark`, `path-arrow-dangling`, `path-image-missing`, `level-*`, the lines of `xp-missing`), also the line a message points at ("already on line 10"). It named the line of the body, the frontmatter block not counted. The findings of one path are `check.path_file_findings` now.
- `folderize` and `attach` no longer break the relative links of a task, plan, project, learning path or meeting they turn into its folder form: every relative Markdown link and image (not `http(s):`/`mailto:`/`#anchor`, not `assets/`, not inside code) gains a `../`, so `../../Literatur/buch.md` still names the book one folder deeper; a failed `attach` puts the file back with its text as it was. New module `tasks_nvim.mdlinks`.
- A dry run of `tasks-ops/1` sees the plans and projects an earlier `plan_new`/`project_new` of the same request would create: `[plan_new, new{fields.plan, phase}]` (and `project_new` with `fields.project`, `set` with `plan`/`project`/`phase`, `plan_new` with `project`) answers as the real run does instead of "is no plan file". A stage the new plan does not have is still refused.

### Changed

- `tasks.finished` keeps the finished tasks of each area between calls (new module `tasks_nvim.backlog_cache`): a call
  that finds every Backlog folder as it was stats the folders, not the 4000+ files, and answers in 30-60 ms instead of
  0.7-1.5 s on a vault of 4400 finished tasks; a file edited in place is seen after at most `SWEEP_SECONDS` (60).
  `vault.areas` reads the marker file once per listing, not once per folder (35 ms -> 15 ms). Spec
  `tasks_backlog_cache_spec`.
- The snapshot reads the finished tasks through `tasks_nvim.backlog_cache` too: the reminders of finished tasks (no
  longer a stat per Backlog file) and `projects.finished_items` (every caller of it: projects, milestones, requires,
  learning paths). A repeated snapshot of a vault with 6000 task files: 1.3-1.45 s -> 0.6-0.7 s, the first one
  4.4 s -> 3.0 s. `backlog_cache.tasks` gives them in path order. Spec `tasks_backlog_cache_spec`.
- `tasks.history` reads the finished tasks through `tasks_nvim.backlog_cache` too: a repeated call over all areas
  takes 0.2-0.3 s instead of 0.9-1.2 s (the rest is the open tasks). Spec `tasks_backlog_cache_spec`.
- `tasks ci` shows the hints of `check` (severity `info`, e.g. `link-repo-absent`) as `info` lines in its log; they never count, the exit code stays the same, `--strict` included.
- `tasks index <area> --staged` checks out only the vault's top files and the area's `ROADMAP/` from the staging area instead of the whole vault (`checkout-index --all` of about 8000 files): about 1.5 s instead of 15 s in the real vault. The rows name blockers by id, so no other area is read.
- `tasks set <id> key=value` takes the id of an open learning path, plan or project as well (when no open task has it) and changes the frontmatter of that file, as `path_set` / `plan_set` / `project_set` do: `tasks set <path> project=<id> status=doing` no longer ends with "no such open task". `tasks-ops/1` (additive): `path_set` takes `tags` (a list; `on-workstation` / `not-on-workstation` go to the promoted tasks).
- An arrow in the text of a learning point is text unless an id `<area>/<slug>` follows it and nothing but `{xp=…}`, `{#…}` or the reason after that: `Test rot → grün` or `Klick → Route → Engine` is no longer `path-bad-arrow`. A `→` before a word that has the form of an id but is none (`area/Slug`) stays text and is a hint of `check` (`path-bad-arrow`, severity `info`), never a warning; the tree carries such hints in `hints` (not in the contract's `tree_problems`).
- The learning template of a path (`path-new --template=learning`) follows the rules of learning paths: the sources table has the column `Geprüft` (date or `ungeprüft`), the hints under `## Lernpunkte` name the stages `orientieren` … `festigen` and the literature group, and the sections `## Level` (a commented example) and `## Ergebnis schreiben` are new. The hints stand above the syntax line, so a tree written below them never takes a hint into a subtree.
- A slug made of a title (`new`, `plan-new`, `project-new`, `path-new`, meetings, the key of a promoted point) is cut at a word boundary of the title: whole words as long as they fit, a hyphenated word like `Web-Variante` counts as one. Before, it was cut after 60 characters, inside a word (`…-und-webvari`).
- `tasks index <area> --staged` says when the working tree keeps an index file that is not the staged one (`tree_differs` on the result): `check` reads the tree and calls it `index-stale` although the commit holds the right one, which read as "`--staged` did nothing" in a linked worktree of the vault. Covered in a linked worktree; its staging area is the one written, the main checkout's stays untouched.
- `reminders.on_start` is opt-in now: the one line at startup about due reminders no longer shows unless `setup({ reminders = { on_start = true } })` asks for it.

### Added

- `tasks check --sources --fix` takes a target on another host only with `--allow-host-change` (hosts compared without `www.`, port, user info and case); otherwise the link is `kept` with the reason `other host, check by hand`. A domain that changed hands can redirect anywhere, so a person reads the `fixed old -> new` lines first. Same host with another path, `http` to `https` and a `www.` change stay automatic.
- `tasks path-new --from=<draft> [--dry-run]` reports the hint `table-ragged` (with the draft's line) for a row of a table in `## Notiz im Detail` that has more cells than its header: a pipe in code (`ls -l | less`) splits a cell in Markdown unless it is written `\|`. A hint, so it never refuses the draft; tables in code fences and in other sections are left alone.
- `tasks check --sources --fix`: a link of the `## Quellen` table that moved for good (301 or 308, a chain to its end) is rewritten to its target (`fixed` lines); a temporary redirect, a front page, a step back to http and a target that would break a Markdown link stay (`kept` lines with the reason). Only the address changes in the row; with `--write` the same write fills `Geprüft`. Never without the flag.
- `tasks path <id>` filters the text output by `NVIM_MACHINE_ROLE` when `--machine` is not given (`private` also shows `wsl` points); `--machine=all` shows every point, `--format=json` and `--schedule` stay whole, and an unknown role filters nothing and prints a `note` line. The `machine` line says `from NVIM_MACHINE_ROLE`.
- `tasks paths --format=json`, the path entry of `tasks.paths` / `tasks.path` and the rows of a project say how many leaves are `{safety}` (`safety`) and how many are for each machine (`machines`, by the effective `{machine=…}`), only when there are some (capability `path_marks`); the TSV of `tasks paths` keeps its columns. Schema, types, golden and `docs/CONTRACT.md` follow.
- `tasks.paths` with `levels: true` (capability `paths_levels`): every level of every path in one request, as `tasks.path` has them, plus the XP or percent missing to a level not reached and, from the series of the learning figures, the day each level was reached and each reward granted. For the badges, rewards and overview of the desktop app.
- A series of the learning figures: one row per day and learning path in `_Telemetry/history/learn-YYYY-MM.jsonl` (learned, seen, dropped, open, total, XP, hours done, level, levels reached and rewards granted), written by `history record`, `index` and the operation `history_record` (`learn_rows`, `learn_file`) when a path changed (`tasks_nvim.learn_history`). `tasks.learn_history` (capability `learn_history`) and `tasks learn history [<area>] [--since] [--until] [--step=day|week|month]`: per step what was learned, the learning days and the streak, per path the day each level was reached and each reward granted, the pace of the last four weeks and the weeks left at that pace; no step before the first day of the series. `tasks.learn_next` orders the paths by their last active day from it. For the overview, the statistics, the badges and the time view of the desktop app.
- `tasks.learn_evidence` (capability `learn_evidence`) and `tasks learn evidence [<area>] [--competence=<id>] [--done]`: the evidence of all learning paths (points whose label starts with `Nachweis:`, `Aufgabe:` or `Ergebnis:`) with state, link, path and its competences; `{for=t4}` / `{for=p3.5}` on a point names the stage it proves (`lernbaum`, written back as it was; a bad one is `path-bad-for`). For the view "Nachweise" of the desktop app.
- Competences in the vault: one file per field of knowledge in `<area>/ROADMAP/competences/<slug>.md` (`title`, `group`, `t`/`p` stage in theory and practice 0..8 in halves or `?`, `target_12`/`target_24` a stage or `{t: N, p: N}`, `assessed`), a learning path names its field with `competence:` and its aim with `competence_target:` (`tasks_nvim.competences`). `tasks.competences` (capability `competences`) and `tasks competences [<area>]` list them with the paths that name them and the scale (0 Unbekannt … 8 Mastermind) in the language of the vault; path entries carry `competence` and `competence_target`, `path_set` writes both; `check` reports broken competence files and `competence-unknown`.
- `tasks.learn_notes` (capability `learn_notes`) and `tasks learn notes [<text>] [--kind=note|link|image] [--area=…] [--paths=…] [--done] [--limit=N]`: the notes, links and images of the learning points of all paths in one request, with path, stage and state, searched without case over label, note and link; `include_done` adds the finished paths. For the view "Notizen & Quellen" of the desktop app.
- The hours of a learning path in the contract (capability `path_hours`): `hours { planned_min, planned_max, done, open_min, open_max }` on a path entry of `tasks.paths` and `tasks.path` when a point carries `{h=…}` or `{done_h=…}`, and `schedule` in `tasks.path`, the sessions of `## Zeitplan` each with its hours, result and state (`learn.hours`). For the view "Lernzeit" of the desktop app.
- `tasks.learn_next` (capability `learn_next`) and `tasks learn next [<area>] [--machine=…] [--n=N] [--paths=…]`: for every running learning path (stage `doing`, or `idle` with its project begun) the first points that may be learned now, in document order: open, not blocked, not optional, on the machine; each with its stage, link, planned hours, XP, `safety` and machines (`tasks_nvim.learn`, `tasks_nvim.contract_learn`). For the view "Nächster Lernschritt" of the desktop app.
- `tasks check --sources [<file|dir>] [--write] [--timeout=<s>]` asks the web links of the `## Quellen` table of a learning path (HEAD with a time limit, GET as fallback) and tells dead (404/410), blocked (401/403/429: not checkable, no error), moved and unanswered links apart; exit 1 on a dead link. `--write` puts date and answer into the column `Geprüft`. It makes requests only on this flag, never in `check`, `ci` or the vault hook (`tasks_nvim.sources`).
- Learning paths and projects build on each other: `requires: [id, ...]` and `requires_gate: soft|hard` in the file of a path or project (`tasks_nvim.requires`). A requirement is met once that path or project is finished. The soft gate (the default) only says so (the item keeps its stage; a note when it is finished anyway); the hard gate keeps the path from being finished (`path_close`) and its line of the whole path in `## Level` open, and a project from being finished (`project-close`, `project_close`, the close a finish takes with it); a hard requirement of a project holds for its paths too. Work may begin at any time. `path-new` and `project-new` take `--requires=<id,id>` and `--requires-gate=soft|hard`, `tasks set <id> "requires=[a/b,c/d]"` changes it (known ids only, no circle). `check` reports `requires-unknown` and `requires-cycle`, a broken entry `path-bad-requires` / `project-bad-requires` (and `...-bad-requires-gate`), a plan with the field `plan-requires`. `tasks path` shows each requirement and the gate, `tasks paths`, `tasks projects` and the generated overview of a project say `waits for <id>`. Contract (additive, capability `requires`): `tasks.paths`, `tasks.path` and the projects of the snapshot carry `requires` (`{ id, gate, kind, met }`), `requires_gate` and `waiting_on` (`{ id, via? }`, the open hard ones); path entries carry `stage`; `tasks.paths` takes `include_done` (the finished paths too, and `done_projects`) and answers `requires_cycles`; `path_new`/`project_new` take `requires` and `requires_gate`, `path_set`/`project_set` take them in the patch; a waiting `path_close` / `project_close` is refused with `details.waiting_on`, a soft one answers a note.

- `:Tasks milestones [<area>]` shows the milestones in a float (status, due, members done of all, overdue), and `:Tasks done` names a milestone the finish reached (`milestone reached: <id>`) or set back to `doing`.
- `tasks commit <path>... --message=<text> [--dry-run]` commits only the paths you name in a shared vault, from a staging area of its own (new module `tasks_nvim.vault_commit`): another session's staged files stay staged and out, and the `TASKS.md` and Backlog README of the touched areas are generated from the commit itself, not from every session's tree. `HEAD` moves by compare-and-swap, so a commit of another session in the meantime is kept (the commit is built again on top). Signed when `commit.gpgsign` is set.
- `tasks index [<area>] --staged --check`: whether the staged `ROADMAP/TASKS.md` is the one the staged tasks render to, without writing anything; exit 1 with a `stale` line and the fix. Without an area it checks every area with a staged change below `ROADMAP/` (`index.staged_areas`, renames split so a `done` move counts). `tasks hook install|status` puts it into the vault's pre-commit hook (new module `tasks_nvim.vault_hook`), so a stale index is refused at the commit of the session that made it instead of blocking every session's pre-push. The hook reads the staging area the commit writes (`$GIT_INDEX_FILE`), so `git commit -- <paths>` with the tree's old `TASKS.md` is refused as well.
- The schedule of a learning path made from its tree instead of kept twice: `{h=8}` or `{h=8-10}` (planned hours) and `{done_h=9}` (the hours it took, `LP-10`) on a point, beside `{xp=…}`; a value that is no number is `path-bad-hours`. `tasks path <id> --schedule` prints the table of `## Zeitplan` (each point with hours one level below a stage: hours planned and taken, the result from its child `Nachweis:`/`Aufgabe:`/`Ergebnis:`, its state, a row with the sums), `--write` puts it between `<!-- GENERATED:schedule start/end -->`, the first time in place of the hand-kept table (new module `tasks_nvim.path_schedule`, `paths.write_schedule`). A path without hours has no schedule; `check` says nothing about it.
- Closing a learning point under `{safety}` needs the reader's ack on every way that writes it: new command `tasks point <id> <key> --state=… [--reason=] [--ack]` (the operation `node_set`); the editor (`:Tasks learn`) shows the text and asks first; `done --ack` (operation `done`: `ack`) for the point a promoted task came from, which otherwise stays as it was (`point.held`); the `inverse` of reopening such a point carries `ack`. One check in `paths.point`.
- Marks on a learning point (the private machine also takes the `wsl` points): `{machine=private|workstation|wsl}` (several with a comma; a parent's mark holds for its subtree) and `{safety}` (holds for the subtree). `tasks path <id>` prints the `{safety}` points first and takes `--machine=<role|env>` to list only what may be practised on that machine (`todo`, `hidden`); `check` warns `path-bad-machine` and hints `path-safety-unmarked` (the text starts with `Sicherheit:`, no mark). `tasks-ops/1`: capability `path_marks` (nodes of `tasks.path` carry `machine` and `safety`); `node_set` refuses to close a point under `{safety}` without `ack: true`.
- Optional subtrees of a learning path: `{optional}` on a node of `## Lernpunkte` (beside `{xp=N}` and `{#key}`; mostly the group of books) leaves it and its subtree out of the progress, the levels in percent and the path being finished; their XP still count for a level in XP once earned. `tasks path` shows them apart (a line `optional`, a stage optional as a whole marked so), the learning template puts it on the literature group. `tasks-export/1` (additive, capability `optional_points`): `optional { progress, xp? }` on a path entry, `optional: true` on the nodes of `tasks.path`.
- Relative links follow a file that moves (new module `tasks_nvim.relink`): `done`, `reopen`, `tasks move` (`move_area`), `folderize` and an `attach` that makes the folder form rewrite the links in the files below `ROADMAP/` and `MEETINGS/` of every area that named the moved file (or an asset in its folder), and the moved file's own links, which broke before (`[y](y.md)` in a task finished into `Backlog/TASKS/` named nothing). A link is rewritten only when it would name another file after the move, so `reopen` after `done` and `move_area` back give every text as it was. `relink = false` in the options leaves them alone; a file that cannot be written is named in the notes.
- `tasks relink [<area>] [--dry-run]` mends the dead links once: a dead link to a `.md` file whose slug names one file (a task finished into a Backlog, a folder task, another area; the area the link named wins) is rewritten to it, a dead link of a finished file is read from the folder it was open in; ambiguous and unresolved links are listed.
- `check` warns `plan-link-missing`, `project-link-missing` and `meeting-link-missing` for a relative link of a plan, project or meeting file that leads to nothing, with its line, as `link-missing` does for a task (the cover and icon the file names stay `cover-missing` / `icon-missing`). Before, only tasks and learning paths were checked.
- `check` warns `path-stray-line` for a line of `## Lernpunkte` (of a learning path or a task) that is no point, no `> ` note below one and not empty: the tree skipped it without a word, so a point whose link label broke across two lines lost its second half, `{xp=…}` and `{#key}` included (only `xp-missing` hinted at it). The message names the file's line and the marks on it. HTML comments, headings `###` and deeper, fenced code and the paragraph `Fehlt im Bestand: …` are text on purpose. `path-new --from` refuses a draft with such a line, as it refuses any warning.
- `tasks-ops/1` (additive, capability `path_levels`): the operation `path_levels` (`id`, `levels { list, done? }`, `if_match`) writes the `## Level` section of a learning path as a whole, for a form that sets the levels, badges and rewards when a path is made or edited: each level `{ threshold, unit (xp|percent), name?, badge?, reward?, given? }`, the line for the whole path `{ reward?, given? }`; the level lines are replaced where they stood, other text of the section stays, an empty spec removes them. Refused with the reason: falling thresholds, a name or reward with ` · ` / ` | ` or a control character, a badge outside `assets/badges/` or no picture. The inverse carries the levels the section had (`lernlevel.render`, `write`, `spec_of`; `paths.set_levels`).
- `tasks path-new <area> --from=<draft.md> [--slug=s] [--dry-run]`: a whole learning path from one draft file, checked as `check` checks a path before anything is written (new module `tasks_nvim.path_draft`). Any error or warning refuses it with the draft's line and the code of each finding (exit 1); `--dry-run` names the path it would make. Promoting points of the draft and the operation of `tasks-ops/1` follow.
- `tasks path-new <area> --from=<draft.md> [--slug=s] [--dry-run]`: a whole learning path from one draft file, checked as `check` checks a path before anything is written (new module `tasks_nvim.path_draft`). Any error or warning refuses it with the draft's line and the code of each finding (exit 1); `--dry-run` names the path it would make (also without `--from`: `would-create`, nothing written). Promoting points of the draft and the operation of `tasks-ops/1` follow.
- `project-new --template=learning` (and `project_new` with `template`, additive to `tasks-ops/1`) writes a curriculum of learning paths: `## Ziel und Abgrenzung` with the competence target, `## Lernpfade` with the generated overview block of the project (`<!-- GENERATED:plan scope=<slug> overview=<id> start -->`, so `tasks projects --of=<id> --write=<file>` fills it with the table of its paths), `## Takt`, `## Definition of done`, `## Entscheidungen`. The overview of a project with neither plans nor paths says so in one line.

- `tasks paths [<area>] [--project=<id>] [--format=tsv|json]`: the learning paths with status, points, open points and progress in percent (`lernlevel.percent`, the figure the levels read); `--project` adds the finished paths of the project at 100 %. `tasks projects` counts the paths of each project (`paths 1/4 40 %`, finished/all and the mean progress), and the generated overview of a project (`projects --of= --write=`) has a table of its learning paths (a project with paths only shows no table of plans).
- A blocker due after the task waiting on it begins (its `start`, else its `due`): `tasks check` names it as the hint `blocker-late` with both ids (hard `blocked_by` and soft `after`; a parked task is left out), and `tasks-export/1` (additive, capability `late_blockers`) gives a task entry `late_blockers` (`id`, `kind`, `due`, `against`). One rule for every surface (`tasks_nvim.late`); tasks-desktop's timeline read it from the bars. Golden `task-late-blocker`.
- `tasks promote` writes the point's text as the summary line of the new task, carries the container's `on-workstation` / `not-on-workstation` over to it and takes `--tags=`, `--after=` and `--effort=` (judged as `new` judges them, also in a dry run); `--no-index` is named in its usage and `--help`. A learning path takes `tags:` (`path-new --tags=`, read as `tags` of the path file) for the machine tags its tasks inherit.
- `tasks project-new <area> "<title>"` makes a project file from the command line (the options of `plan-new`); `plan-new`, `project-new` and `path-new` name `--slug=` in their usage and `--help` (it was taken already but not shown), and `path-new` accepts `--no-index` like the other writing commands (a new path is in no index).
- `check` warns about dead relative links: `path-link-missing` for a learning path, `link-missing` for an open task, each with the line. Links in code, `http(s):`, `mailto:` (any scheme) and `#anchor` are not checked; a folder task's `assets/` links stay with `asset-dangling`, a path's images and badges with `path-image-missing` / `level-badge-missing`.
- Routines as a ladder and routines that start after something (`LP-14`): `repeat: 1w,4w,12w` takes the next interval each round (`repeat_step` counts it) and ends after the last round as `--last` does (`routine-ended`); `repeat_after: <id>` or `<path id>#<key>` lets a routine wait without a due date (no `repeat-without-due`) until that task, path or point is finished, then `done`, `paths.point` / `node_set` and `path_close` write due = that day + the first interval (`routine-started`). `new --repeat-after=`, `set repeat_after= repeat_step=`. `check`: `repeat-after-without-repeat`, `repeat-step-without-ladder`, `repeat-after-unknown`, `repeat-after-missed` (warnings). Meetings keep one interval.
- `tasks-export/1` and `tasks-ops/1` (additive, capability `repeat_steps`): task entries carry `repeat` as a ladder, `repeat_step` and `repeat_after`; `donepreview` carries `ends_routine`; the entries of `done`, `node_set` and `path_close` carry `routines_started` (their ids in `changed_ids`). Goldens `task-ladder`, `donepreview-ladder-last`, `result-routine-started`.
- `tasks path <area>/<slug> [--format=text|json]`: the XP overview of a learning path while it is planned (`path_stats`): points in all, open and without XP, XP in all and per stage (a root of `## Lernpunkte`), and for each line of `## Level` the point at which it is reached when the points are learned in order. A promoted point counts the `xp:` of its task.
- `tasks reopen <id> [--status=]` and `:Tasks reopen <id> [status=] [--yes]`: a finished task back to `ROADMAP/tasks` through the operation `reopen` of `tasks-ops/1` (the Backlog README row goes, the index is written, a reached milestone goes back to `doing`). The CLI takes the id or the name of the finished file; `already-open` (exit 0) for an open task. The editor asks first and completes over the finished tasks only.
- `tasks-export/1` (additive, capability `finished_ci`): `finished` takes `ci`, a list of `pending`, `green`, `red` and `none`, and keeps the finished tasks whose CI state is one of them; `total` of `["pending", "red"]` is what an overview shows as "finished, CI open or red". Golden `finished-ci`.
- `milestone_set` refuses `status` `planning` or `doing` on a milestone whose members are all done while it keeps `close: auto` (decision 2026-11-21): the next closing write would reach it again at once. The error carries `details.hint` (`set close: manual to keep it open`; the schema names `hint`); `close: manual` in the same patch keeps it open.
- Milestones as a level of their own (decision 2026-11-21), `<area>/ROADMAP/milestones/<slug>.md`: `title`, `status`, `due`, `includes` (ids of tasks, plans, projects, learning paths and meetings of the same vault), `close` (`auto` or `manual`), `reached` (written by the engine), `## Verlauf`. Every write that can finish a member (`tasks done`, `plan-close`, `project-close`, `batch.done_many` and the closing operations of `tasks-ops/1`) reaches a milestone whose members are all done (`milestones.settle`); a reopened member sets a reached one back to `doing`, `reached` stays. `tasks milestone-new` and `tasks milestones`; `tasks done` says `milestone-reached <id>`. `check`: `milestone-include-unknown`, `-foreign`, `-bad-include`, `milestone-nested`, `milestone-id-taken`, `milestone-bad-status`, `milestone-bad-close` (errors), `milestone-include-overlap`, `milestone-drift`, `milestone-overdue`, `milestone-empty` (warnings). A new task, plan, path or meeting no longer takes the slug of a milestone.
- `tasks-export/1` and `tasks-ops/1` (additive, capabilities `milestones`, `milestone`, `milestone_new`, `milestone_set`): the methods `milestones` (`area`) and `milestone` (`id`) answer `tasks.milestones` and `tasks.milestone` (progress, `complete`, `overdue`, members with kind and state, history, overlaps); the operations `milestone_new` and `milestone_set` (with `inverse`; `status: done` by hand refused with `details.holding` while a member is open); a result entry carries `milestones_reached` and `milestones_reopened`. MCP: the read tools `tasks_milestones` and `tasks_milestone`.
- The field `ci` (`pending`, `green`, `red`) beside `commits`: the CI state of a task's commits. `tasks done --ci=` writes it with the finish (without it the task's own stays), `tasks set <id> ci=green` the verdict later, on the finished task in `Backlog/` too (bookkeeping like `remind`, `updated` stays; `mutate.BOOKKEEPING`), `list --done --ci=pending,red|none` finds them and shows `done ci=red`, `show` prints it, a routine's next round starts without it; `check`: `unknown-ci` (error). `agent-brief` (step 5) finishes with `--ci=pending`.
- `tasks-export/1` and `tasks-ops/1` (additive, capability `ci`): task entries and the items of `tasks.finished` carry `ci`; the operation `done` takes `ci`, `set` takes it in its patch on a finished task too (as `remind`; the write door took only `remind` there). Goldens `task-finished`, `finished-plan`.
- `agent-brief --repo=<dir>` (`brief_version` 2): the section "Checking" says how that repository is checked before commit and push, from its `.testing.lua` (`ci commit <sha> --quick` after every commit, the final `ci commit HEAD --base=origin/main [--wsl]` before `git push origin HEAD:main`, or `ci land` instead of both when `ci.workflow.land = true`), else from the section "Vor jedem Commit" of its `CLAUDE.md`, else nothing; `--format=json` carries the exact commands as `checks` (`source`, `land`, `per_commit`, `before_push`, `commands`, `sync`, `review`, `push`) for a caller that allows its agent to run them. The `.testing.lua` is loaded in an empty environment with an instruction budget (a file that needs more is read as text). Every brief names the staging rule: only own files by path, never `git add -A`.
- `next --not-category=a,b` (and `not_category` of the contract's `next`, capability `next_not_category`): leave the ready tasks of those categories out, e.g. `learning`, so a client that hides learning tasks gets the next task that is not one; `tasks.next` says how many it left out (`left_out`).

- Series of meetings (decision F10): `repeat` (`weekly`, `2w`, `monthly`, ...), `repeat_until` and `except` on a meeting make it a series, the template of its occurrences. `meetings.occurrence_days` / `expand` compute them (months keep the day of the month), `find_any` reads an occurrence without a file. The first entry into an occurrence (a capture, a result, a cancellation, an attachment, a whiteboard) makes it the file `<slug of the series>-<day>.md` with `series:`; until then nothing is written. `check`: `meeting-bad-repeat`, `meeting-bad-repeat-until`, `meeting-bad-except`, `meeting-bad-series` (errors), `meeting-series-missing` (warning), `meeting-series-off-day` (hint); a series takes no part in `meeting-overlap`.
- `tasks-export/1` and `tasks-ops/1` (additive, capability `meeting_series`): meeting entries carry `repeat`, `repeat_until`, `except` (a series) and `series`, `occurrence`, `virtual` (an occurrence); `meetings` lists a series as its occurrences in the window, `meeting` answers the id of an occurrence without a file; every meeting operation takes such an id and answers `created: true` when it made the file. Goldens `meetings-series`, `meeting-occurrence`, `result-meeting-series`.
- A learning path is made from the command line and the editor: `tasks path-new <area> "<title>"` (`--areas`, `--target`, `--project`, `--status`, `--summary`, `--slug`, `--links`, `--icon`, `--cover`, `--template=learning`) through `paths.new`, and `:Tasks path-new <area> <title...>` with the same options, which opens the new file.
- XP, level and rewards in the learning tree view (`tasks_nvim.ui.learn`): each leaf with XP shows `25 XP` at its line end (a promoted one the `xp:` of its task), the heading `… · 120 / 300 XP · Level 2 (Name) · Belohnung offen: …`; a level reached while the view is on says so once in one quiet line (no popup). `:Tasks xp [<n>|clear]` sets the XP of the point under the cursor (without a value a question, filled in with its own or the engine's suggestion; a path through `paths.point` on disk, a task in the buffer), `:Tasks reward <n|done> [--undo]` marks a reward granted (`paths.set_reward`). `keys.learning` knows the action `xp`. `setup({ gamification = false })` hides XP, level and rewards; `:checkhealth` names the state.
- `tasks-export/1` (additive, capability `meetings`): a meeting entry carries `notify_set: true` when the file names `notify`, so `notify: []` (no notice) is told apart from a meeting without `notify` (the default of the reader, e.g. the hub's scheduler). Goldens `meeting`, `meetings`.
- XP, levels and rewards of learning paths (optional; `docs/ENGINE.md`, "XP, levels and rewards"): a leaf carries `{xp=N}` beside `{#key}`, a learning task `xp:` (`tasks new --xp=`, `set xp=`, taken along by `promote`; `bad-xp`), and learned counts in full, seen half, dropped leaves sum and maximum; a parent sums its children (`lernbaum.set_xp`, `set_task_xp`, `suggest_xp`). The section `## Level` (`tasks_nvim.lernlevel`): thresholds in XP or percent, a badge below `assets/badges/`, a reward, `[x]` = granted, a line for the finished path; `paths.set_reward` ticks a reward, `paths.point` takes `xp`. `check`: `path-bad-xp`, `level-bad-line`, `level-bad-mark`, `level-order`, `level-badge-outside`, `level-badge-missing` (warnings), the hint `xp-missing`.
- `tasks-export/1` and `tasks-ops/1` (additive, capabilities `xp`, `path_reward`): task entries and the items of `tasks.finished` carry `xp`; `tasks.paths` / `tasks.path` carry `xp` (earned, possible, open, points, missing) and `level` (reached, next with the XP missing, open rewards), `tasks.path` the XP of each point (`xp`, `xp_from`, `xp_suggest`, `xp_progress`), `levels` and `level_problems`; their `rev` covers the `xp:` of the promoted tasks. `node_set` takes `xp` / `xp_clear`, the new operation `path_reward` marks a reward granted, each with its inverse. Goldens `path-xp`, `result-path-xp`.
- `tasks-export/1` (additive, capability `meeting_parse`): the method `meeting_parse` (`text`) answers `tasks.meetingparse`, one line of the quick capture read into a proposal of a meeting (`title`, `fields` as `meeting_new` takes them, `online_service`, `all_day`, `assumed`, `problems`) with the parser of `tasks meeting parse`; nothing is written. Goldens `meeting-parse`, `meeting-parse-assumed`.
- `tasks-ops/1` (additive, capability `node_note`): `node_set` takes `note`, the `> ` lines below a learning point (an empty text removes them; its inverse carries the note it had, `""` for none), and `state` may be left out when a note is given. In Lua: `lernbaum.set_note(tree, ref, text)` and `paths.point(id, ref, state, reason, { note = ... })`.
- The learning tree in the editor (`tasks_nvim.ui.learn`): `:Tasks learn [toggle|on|off|image|follow]` shows the progress of each parent (and of the tree on its heading) as virtual text, folds per parent and a placeholder line per image (images.nvim shows it in the terminal, else mdview.nvim in the browser); `:Tasks point [next|open|learned|seen|dropped|blocked] [reason]` changes the mark under the cursor (`[ ]` -> `[x]` -> `[~]` -> `[-]`, asking for the reason of `[~]` and `[-]`; a path through `paths.point` on disk, a task in the buffer); `:Tasks promote` / `unpromote` (the point under the cursor or `<id>#<key>`, the same options as the CLI) open the new task. `setup({ learning = { auto = true } })` puts the view on by itself, `keys.learning` (`cycle promote unpromote image follow`) binds keys, none by default. `:checkhealth` names images.nvim and emojis.nvim as optional.
- MCP server: the read tools `tasks_paths` and `tasks_path`; the operations of the learning paths stay out like every write.
- `tasks-ops/1` (additive, capabilities `path_new`, `path_set`, `path_close`, `node_set`, `promote`): the operations `path_new` (with `template`; `plan_new` takes `template` too), `path_set`, `path_close`, `node_set` (a learning point's state and reason, with its inverse and `if_match`), `promote` and `unpromote` (the inverse of each other). The result entry carries `node`, `progress`, `promoted_from`, `moved`, `repointed` and `container`; the outcomes `removed` and `would_remove` are new.
- `tasks-export/1` (additive, capabilities `paths`, `path`): the methods `paths` (`area`) and `path` (`id`) answer `tasks.paths`, the open learning paths with their head and progress, and `tasks.path`, one path with its body, its progress, the problems of its tree and the tree as a flat list in document order (index, parent, depth, own and derived state, progress per point, key, reason, arrow, link, image, note). Goldens `paths`, `path`.
- `tasks-export/1` and `tasks-ops/1` (additive, capability `outcome`): task entries and the items of `tasks.finished` carry `outcome`, `outcome_reason` and `point` when the file has them; `done_preview` takes `outcome` / `outcome_reason` and answers them; the operation `done` takes them (refusing `seen` / `not-applicable` without a reason and an unknown word) and answers the learning point it wrote back (`point`); `groupings` knows `outcome`. A refused outcome of `done` / `done_preview` is `invalid_argument` now, not `internal`.
- The category `learning` has its scaffold lines (sources worked through, result written and linked, self-check answered without notes, open questions noted; `de`/`en`, in `hello.enums.scaffold`), and `plans.new` / `paths.new` / `tasks plan-new --template=learning` write the sections of a learning plan or path (concept §5); a plan gets the proposed stages `orientieren, grundlagen, vertiefen, anwenden, festigen` unless `--phases` names its own.
- Promoting a learning point to a task, `tasks_nvim.promote` and `tasks promote <area>/<slug>#<key>` (`--area`, `--title`, `--actor`, `--dry-run`): the point of a path or of a task's `## Lernpunkte` becomes a task (`category: [learning]`, `point: <container>#<key>`) that takes the point's subtree along, the point gets `→ <id>`; recursion over tasks. `done` writes the point's state after the task's outcome (`flow.point`) and notes open learning points of the finished task; `tasks unpromote` takes a promotion back while the task holds no work. `check`: `promote-point-dangling`, `promote-state-drift`, `promote-cycle`, `task-arrow-dangling` (warnings), `bad-point` (error). `lernbaum.promote`, `lernbaum.unpromote`, `lernbaum.subtree_range`, `lernbaum.state_of_task`, `model.parse_point`. `docs/ENGINE.md`, "Promoting a learning point". Not yet an operation of the contract.
- How a finished task ended, `outcome` beside `status: done`: `learned`, `seen` or `not-applicable`, the last two with a required `outcome_reason`. `tasks done <id> --outcome=seen --reason="..."` (`mutate.done` / `done_flow` options `outcome`, `outcome_reason`; refused without a reason unless the task has one), `set outcome=` and `new --outcome= --reason=` note it in advance. The Backlog row names it after the date, `list --done` shows `done:<outcome>` and filters with `--outcome=` (`none` for no outcome), `done_preview` and the result of `done` carry it, the next round of a routine starts without it. `check`: `unknown-outcome` (error), the hints `outcome-without-reason` and `outcome-on-open-task`. A finish without an outcome is byte for byte what it was. Not yet in the contract. `docs/ENGINE.md`, "How it ended".
- `icon` and `cover` for tasks, plans, projects, learning paths and meetings. `icon` is one emoji (a grapheme cluster), an image below `assets/` (png, jpg, jpeg, webp, svg) or a word of `model.ICON_WORDS` (the old meeting icons), read by `model.icon_of` as `{ kind, value }`; `cover` is an image below `assets/`. `new`, `set`, `plans.new`/`set` (all three kinds), the write door and the CLI (`--icon`, `--cover`) take them, an empty value removes them; a task without them is written as before. `check` reports `bad-icon`, `bad-cover` and the warnings `icon-missing`, `cover-missing`; a meeting's `image:` is read as the old name of `cover:` (hint `meeting-image-alias`). Contract: capability `icon`, the fields in task entries, the plans and projects of the snapshot and meeting entries, `hello.enums.icon_word`. A meeting entry's `icon` is `{ kind, value }` now instead of a word as text.
- Learning paths, `<area>/ROADMAP/paths/<slug>.md` (or the folder form): the frontmatter of a plan file without stages, and a tree of learning points in `## Lernpunkte` read by `tasks_nvim.lernbaum` (`[ ]` open, `[x]` learned, `[~]` seen and `[-]` dropped with a reason, `[!]` blocked; `{#key}`, `→ <id>`, `> ` notes, images below `assets/`; a parent derives its state from its leaves, progress counted apart; written back byte for byte). `tasks_nvim.paths`: `area`, `all`, `find`, `new`, `set`, `close` (to `Backlog/FEATURES/`, `closed_kind: path`) and `point` (one point changed on disk); `attach` brings a path into its folder form, and a path shares the id namespace of its area. `check` reports `path-...` faults, `path-id-taken`, and as warnings the tree's problems, `path-arrow-dangling`, `path-image-missing` and `path-cycle`. A finished path of a project is no finished task of it (`projects.rollup`). `docs/ENGINE.md`, "Learning paths". Not yet in the contract, the CLI or the editor.
- Writing meetings, `tasks-ops/1` (additive, capability `meeting_ops`): `meeting_new` (a dry run names the id; the slug is title and date), `meeting_set` (with `inverse`), `meeting_close` (at any time, `result` writes `## Ergebnis`, `without_result` says it has none), `meeting_capture` (one line of the minutes with its time, a task, decision or question also in its section; board, photo and audio embed an asset), `meeting_attend` (tick a participant), `meeting_followups` (tasks with `refs: [<meeting>]`, the id behind the line, a failure per line) and `board_save` (a whiteboard in `assets/boards/`, `ink`, `excalidraw` or the file of an external app, replaced only on the version read, else `conflict` with a free name). `tick_step`, `add_steps` (`section: agenda|followups`), `append_note`, `set_section`, `set_body` and `attach` take a meeting id; `attach` has the kinds `audio` and `board`. `move_area` rewrites `tasks:` and follow-up arrows of the meetings (kind `meeting`), `done` of a follow-up ticks its line, `find` names the meetings of a task and every match carries `kind`. `tasks_nvim.meeting_quick` reads one line into a proposal of a meeting. CLI `tasks meeting new|set|close|followups|attend|show|parse` and `tasks meetings`; `:Tasks meeting list|open|new|close` in the editor (a picker of the coming meetings, a jump to a section).
- Meetings as files of their own, `<area>/MEETINGS/<slug>.md` (or the folder form `<slug>/<slug>.md`), read by `tasks_nvim.meetings`: frontmatter `title`, `status` (`planned`, `done`, `cancelled`), `date`, `time`, `end` or `duration`, `tz`, `location`, `online` (the service told from the host: teams, zoom, meet, webex, jitsi, link), `tasks`, `notify` (`-15m`, `-1d@18:00`), `notify_to`, `image`, `icon`, `tags`, `recording`; body sections for the agenda, the participants (`Name <mail> (role)`, ticked = present), documents, minutes, decisions, follow-ups (`-> <id>` names the task made of a line) and the result. A meeting is no task (no prio, effort or readiness, never next, it stays where it is when done) and shares the id namespace of its area. It names its tasks; the meetings of a task are derived. `check` reports a broken meeting with its own codes (`meeting-bad-*`), `meeting-id-taken`, `meeting-task-dangling`, `meeting-image-missing`, `meeting-done-in-future`, and the hints `meeting-done-without-result` and `meeting-overlap`. `docs/ENGINE.md`, "Meetings".
- `tasks-export/1` (additive, capabilities `meetings`, `meeting`): the method `meetings` (`since`, `until`, `area`, `status`, `task`, `limit`, `offset`; default window 30 days back and 90 ahead) answers `tasks.meetings`, the meetings whose days touch the window with `starts_at`, `ends_at`, `online_service`, `notify`, the counts of their sections and `undated`; the method `meeting` (`id`) answers `tasks.meeting` with the body, the agenda, the participants, the documents and the follow-ups. A task entry carries `meetings` (the ids that name it, earliest first, at most 20, `meetings_truncated` beyond; only when there are some), the meeting files are part of the snapshot's `rev`, and `hello.enums` names `meeting_status`, `meeting_icon` and `online_service`.
- MCP server `scripts/mcp.lua` (`tasks_nvim.mcp`, on `lib.nvim.mcp.server`): the read methods `hello`, `list`, `task`, `next`, `areas`, `check`, `find`, `waits`, `finished` of `tasks-export/1` as tools `tasks_<method>` for Claude Code and other MCP clients. No write tool: `ops`, `intent`, `agent_answer` and `done_preview` are left out on purpose. Needs lib.nvim with `lib.nvim.mcp.server`.
- `tasks-export/1` (additive, capability and method `history`): `tasks.history`, the figures of the overview over time (open, by status, by readiness, with effort and value, their sums, and per day the tasks finished and created), one point per day or week of a window, for a curve behind a tile of tasks-desktop and -web. The engine writes the figures down when they change: one row per day and area in `<vault>/_Telemetry/history/YYYY-MM.jsonl` (`tasks_nvim.history`; in the vault so that a second machine and the web variant read the same series; two machines merge by `merge=union`, the later row of a day wins; a line that is no row is named and skipped by the reader). Written by `tasks history record`, by `tasks index` over the whole vault once a series exists (`--no-history` leaves it out) and by the new operation `history_record` of `tasks-ops/1` (what a hub sends; the entry carries `rows` and `file`). `tasks history [<area>]` prints the series, `tasks history backfill` fills past days from the history of the vault's repository (rows marked `src: git`, the repository untouched; `tasks_nvim.history_backfill`). Where the series lives and why: `docs/ENGINE.md`, "The series of the figures".
- `:Tasks new --draft`: a no to "Send the text there anyway?" puts the waiting job of ai-desktop away (`agent.drop_job`, `DELETE /jobs/<id>` with the control secret; a job that is gone already counts as put away) instead of leaving it in the dashboard with the free text. When ai-desktop cannot be reached any more, the message says that the job still waits there.
- `tasks-export/1` (additive, capability `agent_answer`): the call `agent_answer` { `kind`, `output`, `id` } takes the answer of an agent's job (`review-done`, `prepare-decision`) apart by the rules `:Tasks agent` uses (`tasks_nvim.review`): the checked `sections` to write with `set_section`, a review's `follow_up`, a decision's `questions_added`. tasks-desktop shows and writes a review or a prepared decision without its own copy of these rules.
- `tasks-export/1` (additive, capability `task_finished`): the call `task` takes `finished: true` and then answers with the finished task of that id from its area's `Backlog/` (`commits`, `done_in`, the body; `finished: true` in the document, no readiness, no rounds). A reader such as tasks-desktop can send a finished task to a review (`kind=review-done`) without reading the Backlog itself.
- Dashboard: `gh` / `gH` (input window `<M-h>` / `<M-H>`, `keys.dashboard.agent` / `agent_run`) hand the task under the cursor to an agent the way `:Tasks agent <id> mode=prefill` / `mode=run` does (`dash.hand_to_agent`, through `cmd.task_agent`); the plain fallback's single-task menu has both. Only while the AI functions are on: otherwise no key, no help line, no menu entry.
- `:Tasks new --draft <text>` (or `:'<,'>Tasks new --draft` over a selection) fills the new-task form from a free text: title, area, kind, prio, effort, value, tags, category, plan, summary and acceptance, proposed by ai-desktop's job `draft-task` (with the vault's areas, kinds, categories, open tags and plan ids as its `choices`) or, without a running ai-desktop, by one answer of ai.nvim. Nothing is created before `<C-s>`. The area is not chosen yet, so the text counts as private: a jobs model of ai-desktop that does not run on this machine runs only after a yes here (`agent.confirm_run`, `POST /jobs/<id>/run` with `confirm_private`), and ai.nvim is asked only after a yes. `tasks_nvim.draft` checks the answer (schema `tasks-draft/1`, the rules of ai-desktop: a value of no vault list is left out and named, a wrong shape or a control character fills in nothing). The form takes `area` and a section text (`form.template({ sections = { acceptance = ... } })`).
- `tasks-ops/1` (additive, capability `set_section`): the operation `set_section` { `id`, `heading`, `text`, `if_match`? } sets one `## ` section of the body of a task, open or finished (`Backlog/`): replacing the section of that heading up to the next `## ` heading, else adding it at the end; the rest of the text and the line ending stay, `updated` is stamped; at most 32768 characters, no `## ` line inside, the heading one line; an `inverse` when a section was replaced. `mutate.edit_text` takes `allow_done` (a finished task when no open one has the id); `tasks_nvim.sections` holds the section logic. The review (`## Prüfung`) and the prepared decision (`## Vorschlag`, `## Offene Fragen`) of `:Tasks agent` are written through it now (`review.write`), the way tasks-desktop will write them; `review.adopt` takes the task id instead of a path.
- `:Tasks agent <plan-id> kind=split-plan` splits a plan into task drafts: the id is a plan's (`TASK_ID` takes `allow_plan`; completed too; a buffer of a plan file names it), another kind refuses a plan. The plan file goes to ai-desktop with the list of its open and finished tasks; the drafts of the answer (`review.parse_split`: one JSON object, at most 30 drafts, a draft of the wrong form kept but marked and never created) come to `tasks://split/<plan>` (an `acwrite` buffer) to tick. `:w` there creates the ticked drafts after a yes, in order, through the engine (`mutate.new` with plan, phase, summary and a body with the acceptance; `#N` in `after`/`blocked_by` becomes the id of draft N; `blocked_by` through `mutate.set`), a phase the plan does not have only after its own yes (`plans.set` of `phase_order`); a draft the engine refuses is refused alone with the reason, and the buffer marks each ticked line `[+]` or `[!]`.
- `:Tasks agent <id> kind=prepare-decision` prepares a task that waits for a decision (`status: decision`, any other is refused): the job runs unless a mode is named, the answer of ai-desktop comes back to `tasks://decision/<id>`, and after a yes the engine (`mutate.edit_text`) writes its `## Vorschlag` (options, consequences, recommendation, open assumptions; replacing an earlier one) and its `## Offene Fragen` (only when the task has no questions of its own), which `answer` answers. `review.check_decision` takes the block apart: the proposal first, then only the questions, which must read as questions of `tasks_nvim.questions` (two options or more, none answered, at most one recommended, no problem); no control character, at most 32 KiB. The status stays `decision`.
- `:Tasks agent <id> kind=review-done` reviews a finished task against its acceptance: the id may be a task in `Backlog/` (`scan.find_done`; any other kind refuses a finished task), the mode is `run` unless said, and the editor watches the job of ai-desktop (`agent.watch`, `GET /jobs/<id>` every 3 s, at most an hour). When it is done, the review block of the answer (`<!-- review:begin -->` ... `<!-- review:end -->`, `tasks_nvim.review`) is shown in `tasks://review/<id>`; after a yes it is written into the task file as its section `## Prüfung` (`review.adopt`: a section of the same heading is replaced, `updated` stamped, under the file lock, also for a finished file), and the follow-up task it proposes is created after a second yes. A review needs ai-desktop (no ai.nvim fallback). While the AI functions are on, `:Tasks done` names the review in one line.
- `:Tasks agent [<id>] [mode=prefill|run] [kind=handoff|review-done|draft-task|prepare-decision|split-plan]`: hands the task (the named one, else the buffer's) to ai-desktop's job intake, as tasks-desktop's button does: `hub.json` of a running ai-desktop (files only), `GET /health` must answer as that ai-desktop (`app`, `instance`), then `POST /jobs` with `{ source, task_id, title, markdown, vault, area, mode, kind }` and its `control.secret` in the `Authorization` header (read for each call, never logged, never on a command line: the request goes over `vim.uv` TCP to 127.0.0.1, no curl). On Windows nvim first calls `AllowSetForegroundWindow(<pid>)` (LuaJIT FFI), so ai-desktop may bring its dashboard to the front where nvim holds that right. `prefill` (the default) leaves a job that waits, `run` starts it; ai-desktop's own `private_areas` decide whether it asks first (the vault has no class of its areas, so none is sent). Without a running ai-desktop, ai.nvim (`pcall(require, "ai")`) answers once: the prompt in `tasks://agent/<id>`, sent after a question with `mode=run`; without either a message says what is missing. The command is out of `<Tab>` while `setup({ ai = ... })` turns the AI functions off and refuses then. `tasks_nvim.agent`, `tasks_nvim.ai.hub_record()`.
- `setup({ ai = false | true | "auto" })`: whether tasks.nvim offers AI functions of the ai family (`:Tasks agent`, above). `"auto"`, the default, offers them only where ai.nvim can be loaded (`require("ai")` with `setup`) or ai-desktop is installed (the manifest `appkit-family/installed/ai-desktop.json` whose program is there) or running (its `hub.json` names a live process); only files are read, nothing is started. `tasks_nvim.ai.enabled()` is what every AI function asks; `:checkhealth tasks_nvim` has a section "AI functions" with the option and what is found.
- A `slug` that is no kebab-case word (`new`, `plan_new`/`project_new`, `view_save`, `tasks new --slug=`) is refused with the same message and `error.details` as a phase (`field: "slug"`, `value`, `char`, `suggestion`), not `invalid slug: <word>`. The dashboard watches the folder of a plan in its folder form (`plans/<slug>/<slug>.md`), so an edit there refreshes it.
- Plan and project files take web links and assets, as tasks do: `links: [..]` (http/https, checked as for a task; a hand-written entry that is none is `bad-link`), written by `plan-new --links=`, `plan_new`/`project_new` (`links`) and `plan_set`/`project_set` (`links`). `attach` and `folderize` take a plan or project id: the file becomes its folder form `ROADMAP/plans/<slug>/<slug>.md` (or `projects/`), the asset lies below it as for a task. The engine finds and lists that form everywhere (`plans`, `projects`, wikilinks, one id namespace), `check` and the index take it as it is, and finishing the plan or project moves the folder with its assets to `Backlog/FEATURES/<date>_<slug>/`. `tasks-export/1` (additive, capabilities `plan_links`, `plan_assets`): the plan and project entries of the snapshot carry `links`, `folder` and `assets` (the files of the folder, at most 100, `assets_truncated` beyond); `plan_new`/`project_new` take `links`. For the link and attachment fields of the plan form of tasks-desktop.
- A phase that is no kebab-case word is refused with the word, the first character at fault, the rule and a word that would do, the same at every door (`plan-new --phases`, `plan_new`, `project_new`, `plan_set`/`project_set`, `new --phase`, `set phase=`, `check` `bad-phase`): `phase 'einführung': 'ü' is not allowed (only a-z, 0-9 and single hyphens); try 'einfuehrung'`. `vault.slug_error` makes it (`vault.kebab` folds umlauts and `ß` as `slugify` does). `plan_set`/`project_set` now check `phase` and `phase_order` before writing (before, only `check` found them). `tasks-ops/1` (additive): the `error.details` of such a refusal carry `field`, `value`, `char` and `suggestion`; the schema describes them. For the phase chips of the plan form of tasks-desktop.
- `check` holds rule R19 of the vault (the category `ux` is the one source for "touches the surface"): the warning `ui-tag-without-ux` for an open task with a UI tag (`ui`, `ui-kit`, `webui`, `page`, `overlays`, `dashboard`) and no category `ux`, and the hint `ui-word-without-ux` for a surface word in the title (Fenster, Knopf, Button, Dialog, Ansicht, Oberfläche, UI, view, window; the list is `check.UI_WORDS`). A hint is never an error or a warning: it is in `result.hints`, printed as `info` by `:Tasks index --check` and the CLI `check`, and not in the document `tasks.check`; `setup({ check = { ui_words_off = { "<vault>" } } })` switches it off for a vault. `tasks-export/1`: `tasks.check` may carry the new warning code (codes are open strings).
- The vault in a tree view (`setup({ tree = true | { keys = { done = "<key>", claim = "<key>" } } | false })`, on by default): `tasks_nvim.integrations.tree` registers at `lib.nvim.tree.registry` a decorator `tasks` (the number of open tasks next to an area folder, its `ROADMAP` and `ROADMAP/tasks`), a source `tasks` (the areas with open tasks, below each its tasks in the order of the index; a task node is its file) and the actions `tasks.done` and `tasks.claim` on every node that is a task. The own tree of filetree.nvim reads them; without such a tree nothing changes. The number is read from the heading of `<area>/ROADMAP/TASKS.md` (`integrations.tree_counts`), never by a scan while the tree draws, and follows a written index: `index.on_write(fn)` is new, and one watcher per `<area>/ROADMAP` runs while a tree listens.
- `attach` puts an asset into the folder of its kind: `kind` (`video`, `image`, `screenshot`) of the op in `tasks-ops/1`, `--kind=` on the command line and `kind=` of `:Tasks attach` copy the file to `assets/videos/`, `assets/images/` or `assets/screenshots/` of the task, and the link names that folder. The image on the clipboard and the newest screenshot (`from: clipboard|latest`, `--clipboard`, `--latest`, `ga`) are screenshots and go to `assets/screenshots/` unless another kind is named; a file without a kind lies in `assets/` as before, and assets attached before stay where they are. `exact` and the counter of a taken name work inside the folder of the kind; a word that is no kind is `invalid_argument`. `check` finds an unlinked image in these folders too (`asset-unused`). For the video and picture buttons of tasks-desktop.
- `tasks-export/1` (additive): a row of `tasks.plan_compare` carries `value` (sum and average of the open tasks' `value`, and how many have none), `prio` (the best prio among them), `areas` (the plan's own area, then the others it names), `target`, and for a target that is open and has a `due`: `target_due`, `due_in_days` and `forecast_late` (the slow end of the forecast lies after that day). For the columns Value and Prio, the selection by area and the late notice of the comparison view of tasks-desktop.
- A reminder may name the e-mail addresses it goes to: `remind_to: [a@example.org, b@example.org]` beside `remind` (`tasks set <id> remind_to=a@example.org,b@example.org`, on a finished task too; at most 10, each checked, once each). Taking the day away takes them with it, addresses without a day are refused, reopening drops them. `check`: `bad-email` and the warning `remind-to-without-remind`. `tasks-export/1` (additive): task entries and `reminders` carry `remind_to`. For the hub of tasks-desktop, which sends the reminder by e-mail over an SMTP account (only for areas of the class public or internal).
- A reminder may name the hour it is sent: `remind_at: HH:MM` beside `remind` (`tasks set <id> remind_at=14:30`, on a finished task too, like `remind`). Taking the day away (`remind=`) takes the time with it, a time without a day is refused; reopening a task drops both. `check`: `bad-time`, and the warning `remind-at-without-remind` for a file edited by hand. `tasks-export/1` (additive): task entries and `reminders` carry `remind_at`. For the hub of tasks-desktop, which sends a reminder with a time on its own at that hour and the others in the notice of the day.
- `tasks-export/1` (additive): `tasks.hello` carries `time`, the local time of day (`HH:MM`) beside `today`: the hub of tasks-desktop sends the reminders of a day as one notice from an hour the person sets (08:00 by default), not at midnight.
- `tasks-export/1` (additive): `tasks.hello` carries `today`, the local day of the engine's machine. A caller without a time zone of its own (the hub of tasks-desktop, which sends a notice when a `remind:` day comes) asks it here instead of reckoning in UTC.
- `tasks-ops/1` (additive): `attach` with `from: upload` takes `exact: true`: the asset is called `name` or nothing is attached, and a name the task has already is `exists` instead of a counter, in a dry run too. A file a phone sends again after its answer was lost then arrives once (tasks-mobile through the hub's upload route).
- `:Tasks plan-close <id>` and `:Tasks project-close <id>` (`--yes`): finish a plan or a project by hand in the editor, after a dry run of the engine and a question; the CLI's `plan-close` / `project-close` and the editor share `done_flow.close_by_hand`. `check` warns `plan-no-open-task` (a plan in `doing` without an open task does not finish by itself) and `project-no-open-work` (a project in `doing` with no open, unparked plan and no own open task).
- `list --claimed=own,foreign,none` (and `:Tasks list --claimed=`, saved lists): the tasks by who holds them now (`claims.classes`: a valid claim of this name, of somebody else, or none - free or expired). The dashboard marks a claimed line `[claim: mine]` or `[claim: <who>]` and shows the filter as a chip; a claim taken or given back refreshes the line (it is part of the signature). `tasks-export/1` (additive): `NamedList.options.claimed`.
- `tasks-export/1` (additive, capability and method `plan_compare`): `tasks.plan_compare`, the open plans side by side (tasks open and finished, by state, progress, effort open and finished with the share without an effort, the rest of each plan's own critical path, the first open stage, the members finished per week of the last four and a range of weeks the rest would take at that pace). `tasks_nvim.plan_compare` reckons the rows; for the comparison view of tasks-desktop.
- `list --sheet=none`: the tasks without a test-sheet block (`tasks list --tag=needs-live-test --sheet=none` is the live checks done by hand). Named lists take the field `sheet`, the dashboard shows it as the chip `[sheet: ...]`, and three built-in lists are the groups of the acceptance: `abnahme-inbox` (`--sheet=inbox`), `abnahme-manual` (`--sheet=manual`) and `abnahme-by-hand` (`--tag=needs-live-test --sheet=none`, open, doing or decision). The lists menu of the dashboard (`gl`) shows how many open tasks each list selects. `tasks-export/1` (additive): `NamedList.options.sheet`.
- `tasks-export/1` (additive, capability `rounds`): `tasks.task` of a routine (`repeat`) carries `rounds`, its finished rounds newest first (`id`, `done`, `due`, `status`, `done_in`, `commits`; at most 100, `rounds_truncated` beyond): the history of a routine for a client.
- `:Tasks claim <id> [for=4h] [by=<name>] [note=<why>] [--renew] [--force]` and `:Tasks unclaim <id> [by=] [note=] [status=open|parked|decision] [--force]`: the claim verbs of the CLI in the editor (same engine, `tasks_nvim.claims`); the open task buffers are refreshed, the editor is `cdx:<session>` in a Claude Code session, else `<user>@<host>`.
- The short command `tasks` (`bin/tasks` for POSIX shells, `bin/tasks.cmd` for Windows): runs `scripts/tasks.lua`, hands the exit code through, and says so when `nvim` is missing or the launcher is away from its checkout.
- `tasks new --created=YYYY-MM-DD` for a task written down later, not after today (the title may start with `--`: `--title=...` or after a `--`).
- `tasks new` warns on stderr when its `--plan`, `--project` or `--phase` names nothing (the task is still made; `check` reports it later).
- `tasks-export/1` (additive): `tasks.groupings` has a read-only field `project` (after `phase`: a task stands in the project of its plan, or in its own), `GroupField` knows it, and a saved view may group by it and select `select.projects` (`sel_projects` in its file). `plan --project=` draws a `Plan` column in the stage tables, and the overview block of a project has a head (title, status, stages, goal).
- `:Tasks new` form: a `Project:` line (and `project=` pre-fill) for a task that belongs to a project itself.

- The steps of a task (`## Plan`) show as `3/5` on the dashboard line and behind the title in the stage tables of `plan`.

- `tasks-export/1` (additive): the snapshot's `plans[]` and `projects[]` carry the `etag` of their file, so a reader sends `plan_set` / `project_set` with `if_match` from the start, not only its undo (the `inverse`). The `rev` reads each file once with it.
- `projects --of=<id> --write=<file>`: a generated marker block (`overview=<id>`) with the plans of a project as a table, refreshed after a finish like the other blocks.

- Projects on the command line: `tasks projects [<area>]` (id, status, location, title, plans finished/all, tasks finished/all, days open), `tasks plans [<area>] --tree` (the plans under their project, indented, with their stage), and the filter `--project=<id>` for `list`, `plan`, `estimate` and `quickwins` (the tasks of a project: in one of its plans or its own; `Tasks.Filter.project`, read from the plan files when the filter is applied) and `new --project=<id>`; a marker block of `plan --write` records the filter. The editor commands (`:Tasks list|plan|estimate|quickwins`) take `--project=` too, the dashboard shows it as `[project: <id>]` and keeps it in its stored filter, and `plan` / `estimate` of ONE project draw its head (title, status, goal, stages) over the tasks (`plan_scope.load` takes `project_id`; a block written with `--write` records the filter only).
- Projects, the level above plans (fixed levels: project, plan, task; the steps of a task are its subtasks). A project is a file `<area>/ROADMAP/projects/<slug>.md` in the shape of a plan file (`tasks_nvim.projects`, read by `plans.parse` with `kind = "project"`); a plan names it with `project:` and optionally a stage with `phase:`, a task of the project itself with `project:` instead of `plan:` (`set <id> project=<id>`, a wikilink works like for `plan:`). The project's `phase_order` orders its plans and own tasks softly (`plan.index` takes the project files as fourth argument). `projects.rollup` adds a project up (plans open, finished and parked, tasks open, finished and its own, days open). `check`: `plan-project-unknown`, `plan-phase-without-project`, `task-plan-and-project`, `project-unknown` (errors); `plan-project-done`, `plan-project-phase`, `project-done`, `project-phase`, `project-area`, `project-gate-soft`, `project-target-unknown` (warnings); a broken project file has its own codes (`project-bad-status`, `project-nested`, ...). A project shares the id namespace of plans and tasks. Contract: see the entry below.
- Finishing projects: `done` (and a batch) finishes the project of the plan it just closed, or the one a task belongs to itself, when no task of its own and no plan other than a parked one is left (`done_flow.close_projects`; `projects_closed`, `project_summaries` next to `plans_closed`; the preview has `closes_project`; the CLI prints `project-closed`). A parked plan does not hold a project open. New headless `plan-close <id>` and `project-close <id>` (refused while something holds them open, the message names it; closing a finished one again is `already`). A closed plan or project file carries `closed_kind: plan|project`, so the rollup can tell a finished plan from a finished task. The contract does not carry `closes_project` / `projects_closed` yet.
- `tasks-export/1` (additive), capability `projects`: `snapshot.projects` (the project files with `plans` and a `rollup`), `plans[].project` and `plans[].phase`, `project` in the task entry, `closes_project` in `tasks.donepreview`, `projects_closed` in the result of `done`; the `rev` covers the project files when there are some. Writing, in the next entry.
- `tasks-ops/1` (additive), capabilities `project_new`, `plan_set`, `project_set`, `plan_close`, `project_close`: the operations of the same names (see `docs/CONTRACT.md`), `plan_new` takes `project` and `phase`, `new` takes `project` in `fields`, and a relation of a task is judged before it is written (`project-unknown`, `task-plan-and-project`, `project-phase`); `list` and `order` take `project` (the open tasks of those projects: in one of their plans or their own); `plan_set` and `project_set` give an `inverse`, so the schema's `Inverse` knows them; the outcomes `closed` and `would_close`. `plans.set` and `plans.new` take `kind = "project"`; `done_flow.close_plans` and `close_projects` take `dry_run`. Not yet: grouping and saved views by project.
- `new` takes the body from the vault's `TEMPLATES/task.md` (or `TEMPLATES/task-<kind>.md` first) when the vault has the marker file `tasks-vault.json`: frontmatter dropped, `{title}` and `{date}` replaced. Claims also guard `reorder`, a finish that goes past a claim (`--force --note`) is noted in the finished task, `list --ready` (and every ready filter) leaves out what another name has claimed (`list --by=<name>`), and `intent --yes` runs under a lock of the vault, so two processes make one task of one finding.
- `start` (the earliest day to begin) now counts: `next` and `list --ready` (also the dashboard's ready filter and the contract's `readiness`) leave out a task whose `start` day has not come; `next` says `later: N task(s) not before their start day` and `tasks.next` carries `later` (additive). The next round of a routine gets `start` = its due day, so it is not offered before it. `doing-unclaimed` of `check` fires after seven days.
- Taking an intent `wkd-intent/1`: `tasks intent <file|-> [--yes]` and the API method `intent` check the intent as untrusted input (64 KiB before parsing, offered action and mode, class, no path that leaves the repository, lengths, control characters, run url: a port of the reference of appkit) and answer `would_create`, `exists`, `shown`, `not_found` or, with `yes`, `created`. `tasks.new` makes a `bug` task tagged `testing` with the refs `testing-finding:<fp>`, `<file>:<line>` and `<repo>@<sha>`; a finding that has a task (open or finished) is `exists`, never a second one. The ops door accepts refs of the namespaces `rules-target` and `testing-finding` (`ops.REF_NAMESPACES`). New method `find { refs }` (document `tasks.find`). `tasks-export/1` (additive): `hello.intents`, the documents `tasks.find` and `tasks.intent`, the capabilities `find` and `intent`.

- Claims: `claim <id> --by=<name> [--for=4h]` reserves an open task while somebody works on it (status `doing`, a claim file `.claims/<area>/<slug>.json` beside the vault, never in git; 4 hours by default, 24 at most, an expired claim counts as free), `unclaim <id>` gives it back, `done` releases by itself. A valid claim of another name refuses `set`, the text edits, `done`, `attach`, `folderize` and `move_area` (`conflict`, the message names the owner); `--force --note=<why>` passes it and writes the override into the notes. `next` leaves out the tasks of other names (`claimed: N`), `--by` names the caller (default `cdx:<session>` or `user@host`). `check` warns `claim-expired`, `claim-orphan` and `doing-unclaimed`. `tasks-export/1` (additive): `claim` in the task entry, `claimed` in `tasks.next`, the claims in the revision, the capability `claims`; `tasks-ops/1`: the operations `claim` and `release`, and `by`, `force`, `note` on every operation that changes an open task.

- Routines: `repeat: 8w` (a whole number and `d`, `w`, `m` or `y`) and `repeat_from: done|due` on a task. Finishing it (`done`, the dashboard's `D`, a batch, the CLI) writes the round to `Backlog/` as always and starts the next one: a new open task of the same title, fields and body with every box open again, `due` and `remind` set to the next date, and the slug `<base>-<due>` (an open and a finished task may not share an id, so each round has its own). `done --last` ends a routine. `new --repeat=8w [--repeat-from=due]`, `set <id> repeat=2w` (empty removes it); `check` reports `bad-repeat` (error), `repeat-without-due` and `repeat-from-without-repeat` (warnings). `tasks-export/1` (additive): `repeat` and `repeat_from` in the task entry, `next_round.due` in `donepreview`, the capability `repeat`; `tasks-ops/1`: `new` takes `repeat` and `repeat_from` in `fields`. The CLI prints `next-round<TAB><id><TAB><due>`.
- The optional marker file `tasks-vault.json` in the vault root: `schema`, `plugin`, `kind`, `layout_version` and optional `extra_areas`, `lang` and `ci.strict` (`schemas/tasks-vault/1`, `tasks_nvim.vault_marker`). Without it nothing changes; with it its `extra_areas` join those of `setup()` and `$TASKS_EXTRA_AREAS`, `lang` is the default body language of `new`, and `ci.strict` makes `ci` fail on warnings (`trust_vault_lint` is never read from it). It is read fail closed: an unknown key, a newer version, a foreign `plugin`, a link or text that is not JSON refuses the vault with `tasks-vault.json: <reason>`. `check` warns `vault-marker-missing` / `vault-marker-outdated` (vault-wide, `area: ""`), `:checkhealth` shows the state, `:TasksVault create` and `init-vault` write the file for a new vault (never over one that is there). `tasks-export/1` (additive): `hello.marker` (`present`, `layout_version`, `problem`), capability `vault_marker`; a refused file fails every other call with `invalid_argument` and its message, `hello` still answers.
- `learning` is a `category` word (appended to `model.CATEGORIES`): work done to learn and get better (a protocol, a terminal), not out of need. `new --category=learning`, `set category=learning`, `list --category=learning`, the dashboard category chips and `check` take it like the others; `tasks-export/1` (additive) lists it in the enum of `category`.
- `setup({ vault_rules = { { match = "~/work", vault = "work" } } })` picks the named vault by the working directory when `setup()` runs: the first rule whose folder is the cwd or lies above it wins over `vault`; a rule for a name `vaults` does not have is skipped. `vault.for_cwd(cwd, rules)`.
- Parked with a reason: the optional field `waits_for: <key>` says what a `parked` task waits for from outside (a machine, a licence; one word of the vault's own: lower-case letters, digits and `-`, at most 40 characters, `none` reserved). `set <id> waits_for=<key>` parks the task in the same write and `new --waits-for=<key>` (`waits_for=` in `:Tasks new <area>`) creates it parked; every write that takes a task out of `parked` (`set`, the dashboard's status cycle, a batch, the `set` of `tasks-ops/1`, `done`, `reopen`) drops the key, and the `inverse` of an operation names both keys. `check` reports `invalid-waits-for` (error) and `waits-for-without-parked` (warning, a file edited by hand). `--waits-for=a,b|none` filters `list`, `plan`, `estimate`, `quickwins`, the dashboard (`f` menu) and saved lists; it matches parked tasks only and leaves the default status of `quickwins` out. New verbs `waits [<area>] [--format=tsv|json]` (per key the tasks and their areas, the parked ones without a reason, the total) and `release <key> [--dry-run]` (every parked task of the key back to `open`, through the batch; `:Tasks release` asks first, `--yes` skips the question), also as `:Tasks waits` / `:Tasks release`. `next` and the plan header say "30 parked (25 waiting for mac)"; the dashboard marks a task `[waits: mac]`, the `list` TSV gets a trailing cell `waits: mac`, the CSV a column `Waits for`, `ROADMAP/TASKS.md` the note ``(wartet auf `mac`)`` in the summary cell. The index, the `list` line and a generated plan block of tasks **without** the field are byte for byte what they were. `tasks-export/1` (additive): task entries carry `waits_for` (optional), `list` and `order` take the parameter `waits_for`, `tasks.next` has `empty.waits_for` when parked tasks name a reason, the new method `waits` answers `tasks.waits`, and `hello.capabilities` lists `waits` and `waits_for`. Module `tasks_nvim.waits`, `batch.release`.
- `list --sort=`: `created-desc`, `created-asc`, `updated-desc`, `updated-asc`, `remind` and `title`, also in `lists save`, and the contract's `list` and `order`. A missing date comes last in both directions.
- `check` warns `effort-without-plan`: an open task bigger than L that is in no plan.

- Spec for ticking in the `:Tasks new` form: the checkbox toggle of cascade.nvim when it is there (also when it throws or does nothing), the form's own toggle otherwise, on the choice lists and on the scaffold lines. The help (`g?`) names both.
- Acceptance scaffold: fixed lines by `kind`, `category` and `scope` (`model.SCAFFOLD`, joined by `model.scaffold`, each id once, in the order kind, category, scope; German or English after the headings' language). The `:Tasks new` form has a `## scaffold` block with the lines that go with the ticks, pre-ticked; it follows every tick of kind, category or scope, a line you unticked stays unticked, and the ticked ones open the `## Akzeptanz` section of the new task. A feature with `bindings` or `ux` gets the lines of `usercmd`, `keymap`, `config`, `docs` and `tests` (scenario 1). `severity` fits `bug` / `security` only: the form says so in its heading and a severity on another task is told, never refused. `hello.enums.scaffold` carries the table (additive) so the app reads the same lines.
- Optional multi-value field `scope` (what a task touches: `usercmd keymap config ui api docs tests health migration multi-repo`, one list in `model.SCOPES`), apart from `category` (the concern). `new --scope=a,b`, `set <id> scope=a,b` (empty removes it), `check` reports `unknown-scope`, `hello.enums.scope`, and the entry of `tasks-export/1` carries `scope` (optional, only when the task names one: additive). The `:Tasks new` form has a `## scope` tick list and an `Other:` line under it: a word there that is a scope joins the ticks, any other word goes to the tags and the form says so. `:Tasks new scope=ui,api` pre-ticks.
- The `:Tasks new` form has the lines `After:`, `Plan:`, `Phase:`, `Due:` and `Start:` (they were command-line options carried past the form, or missing). Typed on the command line they pre-fill the form; clearing one in the form clears it; a date that is none or a start after the due date is reported before anything is written, a relation the engine cannot take (`after-dangling`, `plan-unknown`, `plan-phase`) when the form is submitted.
- Optional dates `due` (the deadline) and `start` (the earliest day to begin), `YYYY-MM-DD`, apart from `remind` (which brings a task back to look at it; `due` is when it must be done). `new --due= --start=` (the `new` operation takes both in `fields`), `set <id> due=... start=...` (a removal is judged on the result of the patch together), `check` reports `bad-date` and `start-after-due` (a patch that touches neither date is not refused for a file that is wrong already). Both are in the entry of `tasks-export/1` (`due`, `start`, optional, additive: a reader of an old document is not affected). `check` warns `overdue` for an open task (not `parked`) past its `due` date, and `next` lets the earlier `due` date break a tie of the same priority (never above it). `list --overdue`, `--due-before=<day>`, `--starts-after=<day>` and `--sort=due` (undated tasks last). `overdue` is a flag of `:Tasks list`, a chip of the dashboard filter menu and a key of saved lists; `due` is a step of the dashboard's sort cycle (`o`); `--due-before` and `--starts-after` stay headless `list` options.
- `tasks-ops/1`: the operation `add_steps` { id, steps, if_match? } (capability of the same name) appends open steps to the `## Plan` section of an open task, numbered on from its last step and placed after that step's wrapped text and sub-items (a nested checkbox is not a step), or makes the section before the notes; existing steps stay as they were. The entry has an `inverse` (a `set_body` with the old text). Module function `steps.add_steps`. The write path for AI plan drafts.
- `:Tasks sheet-ai draft|explain|accept|bug [<id>]` and `sheet-ai`: stage 0 of the AI link for a live-check task. `draft` / `explain` put a hand-over document (testing.nvim's `testing sheets prompt`: the task and the sheet format, or the red run of its sheets) into a scratch buffer and onto the clipboard for the AI of your choice; `accept` writes the sheet of the answer (testing.nvim's `testing sheets accept`, only when it loads) and `bug` creates the `kind: bug` task it proposes, each only after a confirmation (`--yes` on the command line). No model is called here; a `tricentis` vault is refused.
- `tasks-ops/1`: the operation `new` takes `after`, `plan` and `phase` in `fields` and writes them into the frontmatter; they are judged as `set` judges them (`after-dangling`, `plan-unknown`, `plan-phase` in `details.problems`, nothing written), and a hard stage gate that closes a circle with an open task already waiting on the id the new task gets is `blocked-by-cycle`. The ground for new-task forms in the app and the editor; `blocked_by` stays a `set`.
- `:Tasks sheet-run [<id>] [--dry-run]` and `sheet-run <id> [--testing-cli=<path>] [--dry-run]`: run the test sheets of a live-check task now through testing.nvim's `testing sheets run` (a process; the plugins meet only on its command line and the block), which writes their state into the task. Without an id the editor takes the task of the current buffer; the result is one notification. testing.nvim is found by `setup({ sheet_run = { testing_cli } })`, `$TESTING_NVIM_DIR`, `$REPOS_DIR/testing.nvim`, `<vault>/../testing.nvim` or lazy; trust and the workstation are testing.nvim's decision.
- `:Tasks list --sheet=<states>` in the editor too (completion of the states; the dashboard heading names the filter), not only the headless `list`.
- Test sheets: the block `testing sheets report --tasks` (testing.nvim) writes into a live-check task is read from its states line (`<!-- testing:sheets:states <id>=<state> ... -->`, module `tasks_nvim.sheets`): `show` prints `sheets: inbox (2 sheets: 1 inbox, 1 green)`, the dashboard line carries `[sheet: <state>]` (and the picker finds `sheet:<state>`), `list --sheet=red,stale,never,inbox,manual,green,unknown|any` filters by the worst sheet. `tasks-export/1`: `sheets` in the task entry (`state`, `total`, `counts`; only when the task has the block). Nothing runs testing.nvim; a task without the block reads as before.
- Area groups: a name that stands for several areas wherever a filter takes one (`list`, `next`, `plan`, `plans`, `estimate`, `quickwins`, `list --done`, the dashboard, the `TASK_AREA` filter routes, the contract methods `list`, `order`, `next`, `finished`). Defined in `<vault>/area-groups.json` (`include` names or `*`/`?` globs, `exclude`, `desc`), shared by the headless CLI, Neovim and tasks-desktop; `setup({ area_groups })` adds or replaces groups inside Neovim. An area of the same name wins; `new <group>` is refused with the members named. `areas --format=tsv` lists the groups after the areas (`<name> <open> group <members>`), the documents `tasks.areas` and `tasks.snapshot` carry `area_groups` (left out when there are none). The name `all` is reserved; a plan block reaches a group by `area=` (a bare block name stays an area or a plan slug). `check` reports `area-groups-invalid`, `area-groups-config` (a broken `setup()` group, warning), `area-group-shadowed`, `area-group-empty`, `area-group-unknown-member` and `area-group-nested`.
- `init-vault <dir> [--area=<name>] [--lang=de|en] [--force] [--apply]` makes a new vault: README, a first area and an example task; a dry run unless `--apply`, nothing overwritten; a folder with other files and no vault in it needs `--force`.
- `examples/vault`: a small finished vault (two areas, a plan, open, blocked, decision and finished tasks) to try the verbs on; a spec keeps it valid.
- `tasks_nvim.resolve` resolves group symbols: `[[group/<name>]]` leads to `ALL/groups/<name>.md` (`kind = "group"`), and `resolve.groups()` lists a vault's groups. A vault with an area named `group` loses `[[group/<slug>]]` as a task link (the bare `group/<slug>` still resolves).

### Fixed

- `done` no longer finishes the old text of a task while git rewrites the vault (another session's pull with `--rebase --autostash`, a merge, a command holding `index.lock`; also in a worktree): it waits up to 3 s for git and otherwise refuses with `git is rewriting the vault (...)`, `locked` and retryable in the contract (a left-over `index.lock` is named as one). When git starts during the finish and the open file comes back, the result carries `came_back` and the finish says so in its notes instead of leaving one task in two places without a word (`tasks check` shows it as `duplicate-id`). New module `tasks_nvim.gitbusy`.
- A promoted task that goes to `blocked` or back, or is reopened, takes its learning point along as `done` does: `set status=blocked` writes `[!]`, a `set` out of `blocked` and `reopen` write `[ ]` (the reason dropped). The `set` and `reopen` operations of `tasks-ops/1` name the container in `changed_ids`. `promote-state-drift` now also reports `[!]` against an open task and `[ ]` against a blocked one.
- Every writing operation of `tasks-ops/1` (`set`, `reopen`, `promote`, `node_set`, `path_*`, `meeting_*`, `claim`, ...) waits for git like `done` does: while a rebase, an autostash, a merge or `index.lock` rewrites the vault it waits up to 3 s and otherwise answers `locked` (retryable) and writes nothing, so a change no longer collides with the autostash coming back. One check at the door of the operations; a dry run and the reads do not wait.
- `index <area> --staged` names the files of the area it counted besides `HEAD` (`staged<TAB><path>`, with a note how to unstage one): a `git pull --rebase --autostash` whose stash hits a conflict leaves the rest of the tree staged, another session's claim among it, and the index then listed that task as `doing` without a word. A staging area with a conflict in a task file is refused now (`checkout-index` skipped such a file, so the task dropped out of the index); a conflict in the generated index alone is resolved by the run.
- `:Tasks done <id> remind=+7d` keeps the reminder: the editor handed only `done_in`, `commits` and `date` to the finish and dropped `remind=` (and would have dropped the new `outcome=` / `reason=`).
- `:Tasks new --draft` and `:Tasks agent`: `agent.confirm_run` and `agent.drop_job` prove the ai-desktop of the hand-over again (`GET /health` with its instance) before the control secret goes out, as `agent.hand_over` does; they take the proved peer of the hand-over (`result.peer`) instead of a port from a `hub.json` read again after it. Before, a restart of ai-desktop during the open question sent the secret to whatever listened on the old port, and its `404` counted as "nothing sent". `drop_job` now asks where the job is first: one confirmed in ai-desktop's dashboard meanwhile is left running (a `DELETE` would cancel it), and the message says that the text went to the model from there instead of "nothing sent".
- `tasks history backfill` no longer lets a count filled in from the repository reach past a day that has rows: such a day said "unchanged" for every area it has no row of, so it gets a row that puts the area back (review of 94d02b0). A row written on its day wins over a row from the repository whatever their times; a month file that is a link is refused by the writer (it used to be written through); a day git cannot lay out is skipped, not the end of the run; `tasks.history` answers `invalid_argument` for a window before the year 0 (it raised), and `recorded` of a point counts the rows of the areas asked for.
- `:Tasks sheet-ai ask` refuses while `setup({ ai = false })` turns the AI functions off; it still sent the hand-over to ai.nvim (after a yes), though `false` promises none at all.
- `:Tasks agent` (`review-done`, `prepare-decision`, `split-plan`) and `:Tasks new --draft` read a watched job of ai-desktop whole: `GET /jobs/<id>` carries the task file (up to 256 KiB) and the output (up to 512 KiB), and the 64 KiB bound of the small routes made such a job end as "ai-desktop does not answer any more". A job may now be up to 8 MiB (`agent.MAX_JOB_RESPONSE`).
- `tasks-export/1`: the `inverse` of `set_section` (`op`, `heading`, `text`) is in the schema's `Inverse`; it was written but not allowed there, so a typed reader (tasks-desktop) could not take it back. Golden `result-set-section`.
- `tasks_nvim.ai` no longer takes a `hub.json` left behind by an ended ai-desktop for a running one when Windows gave its process id to another process: on Windows the process must not have started more than 2 s after the file was written (`GetProcessTimes` through LuaJIT's ffi, the rule of `appkit_core::family`); where the start cannot be told, alive is enough as before.
- `$TASKS_MARKER_DOCS` is left alone while `$TASKS_VAULT` names a vault and the work is in another one (`--vault`, a second vault switched to, a throwaway vault of a test): a `done` there refreshed the plan blocks of the real documents from the other vault's tasks, or reported "no such open project" for them. Without `$TASKS_VAULT` the variable applies as before, and the documents of `setup({ chain = { marker_docs } })` apply in any vault. `done_flow.marker_docs` takes `{ root }`.
- The tree badges watch an area that gets its first task while a tree is open (`integrations.tree_counts`): its `ROADMAP/` is watched from the first index written there, not only after the tree was opened again.
- `check`: the finding `asset-unused` named the area instead of the image (`assets/lib.nvim is not linked`); it names the asset now.
- `done` and a plan's close make `<area>/Backlog/README.md` when a new area has none (they only warned and added no row; a rollback removes a README the run made).
- `tasks.lists`: the schema took no `overdue` in the options of a stored list, so a list saved with `--overdue` made the document invalid.
- `tasks-ops/1` dry run: an `after` (or `blocked_by` of a `set`) on a task an earlier `new` of the same request would create was refused as `after-dangling`, though the real run accepts it; the dry run now counts those tasks as existing, so both judge the request alike: also for a bare `[[slug]]` to one of them, for a repeated title (the dry run reports the `-2` id the real run takes) and for a circle that runs through one of them (a hard stage gate). Operations on such a task (`set`, `done`, `tick_step`, `answer`, `append_note`, `add_steps`, `set_body`, `reopen`, `attach`) see the file `new` would write and answer as the real run does (`would_change`, `would_done` with the version `new` writes, so its confirm token holds as long as no earlier operation of the request changes that task); `reorder` and `move_area` of it are still `not_found` in a dry run.
- The `## Plan` section is found when its heading has more than one space or a tab after `##` (`##  Plan`): progress, `tick_all` and `add_steps` missed its steps before.
- The `:Tasks estimate --walk` value buttons "1".."5" are picked by their own digit key (the kit binds digits by position, `5` used to pick the fifth button, "3"); this needs a lib.nvim with the digit-label fix.
- The "all steps ticked" question raised by the file watcher waits behind an open dialog and ignores keys typed ahead (`dialog.ask`); a dialog that raises falls back to `vim.ui.select`; N and Y are keys of the Yes/No dialog; `confirm.shorten` cuts by display width and survives a NUL byte.

### Changed
- Every `require` under `lua/` names its module as a literal (`TESTS/tasks_static_requires_spec.lua` keeps it so): the lazy submodules of `tasks_nvim` load through a table of loaders, the health check probes through loader functions, and `tasks_nvim.soft` became `soft.check(fields, pcall(require, "<name>"))` (the caller requires). The module graph of docmap.nvim then answers `complete`, and the six vault scanners (`check`, `cli`, `scan`, `claims`, `vault_ops`, `wikilinks`) declare `-- @scans-data` (testing.nvim: the folders they list are vaults, not this plugin). `testing run --changed` after a commit in `lua/tasks_nvim/api.lua` selects 72 of 110 spec files instead of all of them (measured 2026-11-12; `TESTS/tasks_affected_selection_spec.lua` keeps the heuristic of testing.nvim at three quarters at most). The 18 specs that list only their fixture vault in a temp folder declare `-- @scans-data` too: 60 of 111 (the spec now holds it below 56 %).

- `--stale=refs` in the editor no longer blocks Neovim for up to `staleness.budget_ms` (30 s): `staleness.compute_async` dates the files through `vim.system` callbacks (the same chunks, halving and deadline as `git_dates`, now also `git_dates_async`). The dashboard shows the list first (`(checking refs ...)` in the title) and redraws it when the answer comes; `:Tasks list --stale=refs --to=...` delivers once it is there. The headless CLI and the contract stay synchronous.
- Confirmations and choices (`ui/confirm.lua`) ask through `lib.nvim.ui.dialog`, the dialog every plugin shares: ui.nvim's
  kit, else lib.nvim's copy of it, else `vim.ui.select`. The question wraps instead of being cut, "No" starts focused, and a
  lib.nvim without the module keeps the `vim.ui.select` path.

### Added

- `new <a>,<b> "title"` on the command line (and `mutate.new_many`): one task with the same text in each area; every area is
  tried as a dry run first, so an unknown one makes none.
- `:Tasks new`: a `Links:` line in the form and `links=` on the command line (web addresses, `http://` or `https://`; a
  bad entry is reported in the form). The form is `Area`, `Title`, `Summary`, choices, `Tags`, `Refs`, `Links`, sections.
- Task field `links`: web addresses (`http://` or `https://`, nothing else) apart from `refs`, which stays for paths, commits and ids.
  `new --links=` / `opts.links` / `fields.links`, `set links=[...]` (an empty value removes it), `check` finding `bad-link`, `show`;
  contract `tasks-export/1`: `links` in the task entry (only when the task lists any), contract `tasks-ops/1`: `new` takes
  `fields.links`. `model.is_web_link` is the one test.
- `:Tasks new` form: a `Summary:` line and the free-text sections Kontext / Akzeptanz / Notizen (the body of the new
  task), several areas in `Area:` (`a, b`: one task each, all areas checked first), the window as a float by default
  (`mode=float|split|vsplit|current`, `setup({ form = { mode } })`), and a help (`g?`) that stays until `q` / `<Esc>` or
  until you leave it instead of a notification that timed out. `mutate.body_sections` builds the sections.
- Command line `import <area> --from-rules=<file|->` and `bootstrap <area> [--from-rules=...]`: a work list of
  rules.nvim (`rules-work-list/1`) becomes one task per rule that fails or nobody judged (`rules:`, `category: [ruleset]`,
  prio from the severity, the findings in `refs`), a dry run unless `--apply`; a second run adds nothing (key: the rule id
  plus `rules-target:<project>` in `refs`), a finished task is not opened again, a waived rule gets none. `bootstrap`
  makes the area's folders, READMEs and index first, never overwriting. Module `tasks_nvim.rules_import`; `new` takes
  `rules` (`mutate.new`). rules.nvim is never required.
- Questions with options in a task: the optional section `## Offene Fragen` / `## Open questions` (a `###` heading with a key `[qN]`,
  checkbox options below it, one of them marked `(empfohlen)` / `(recommended)`), so that a front end can offer the options and write the answer.
  `tasks_nvim.questions` reads and writes it byte-exactly; `check` reports a key used twice, two ticked options, a second recommendation and a question
  without options (hint `question-problem`). Contract `tasks-ops/1`: the operation `answer` (`id`, `question`, `option` or `clear`, `if_match`), capability of the same name, with an inverse. Contract
  `tasks-export/1`: `open_questions` in the task entry (only when a question is open) and `questions` in `tasks.task`. Command line `answer <id> <q1|#n> <n|clear>`, editor
  `:Tasks task answer <id> [question= option=]` (asks the open questions, marks the recommendation). Schema, goldens, types and spec.
- Contract `tasks-ops/1`: `attach_dirs` in a request, the folders `attach` with `from: latest` takes the newest image
  from, given by the caller that runs the engine for a page (the hub, from its settings); given and empty, `latest` is
  refused and only the clipboard is read, never the folders of the system (the hub runs the engine without the person's
  configuration, so it had looked into `~/Pictures` and, on macOS, the Desktop). At most 8 absolute paths.
- Editor: "attach a screenshot" in the new-task form (a third answer to "Attach assets?": the folder task is made, the
  clipboard image or else the newest screenshot is attached to it and its link lands in the opened task) and in the
  dashboard (`ga` / `<M-i>`, and an entry of the plain fallback's menu). Both end in `ui.cmd.attach_screenshot`, which uses
  `attach_source` like `:Tasks attach <id> from=...`; without an image anywhere one message names both sources and nothing
  is attached. Seam for specs: `ui.cmd.attach_opts`.
- Contract `tasks-export/1`: `views_rev` in `tasks.snapshot`, what the saved views looked like (the `rev` of `tasks.views`,
  from every file of a view): a view changed outside (a pull) changes it and the digest, not `rev`, so that a reader that
  shows the views learns of it and asks no other document again (the desktop hub's watcher reports the folder).
- `check` reports `view-invalid` (warning) for a file of a saved view that is no view (`<area>/ROADMAP/views/*.md`: a
  field the engine does not have, no frontmatter, a link, a folder that leads out of the vault), with the file and the
  reason.
- Contract `tasks-export/1`: the grouping `cross` in `tasks.groupings` (after `state`, derived, read only, values `several` and
  `one`): whether a task connects areas, `several` for a task `tasks.links` names among the tasks that touch two or more
  areas. A saved view may group by it (`group_by: cross`). Schema, golden and types; spec of the field and of a view
  grouped by it.
- `attach` without a file: `attach <id> --clipboard` stores the image on the clipboard, `attach <id> --latest[=<folder>]`
  the newest image of the screenshot folders (config `attach.screenshot_dirs`, `attach.max_age_s`, default 300 s; older: asked
  about, not guessed). `:Tasks attach <id> from=clipboard|latest [dir=]` does the same and puts the link at the cursor of the
  open task (else in the `+` register). The copy is named `<slug>-<date>-<HHMM>.<ext>`, a taken name gets a counter. Platform
  access is `lib.nvim.clipboard_image` and `lib.nvim.fs.latest_file`. `check` reports `asset-unused` (warning) for an image
  in `assets/` the task never mentions. The write door has it too (`attach` { id, from, name? }, entry `asset` and `link`;
  see `docs/CONTRACT.md`) and `:checkhealth tasks_nvim` names the clipboard tool and the screenshot folders. Not yet: the entries in the new-task form,
  the dashboard and the desktop app.
- Frontmatter key `commits`: every commit made for a task, `repo@sha` each (7-40 hex digits), so a finished task
  can be traced back to its code. `done` takes `--commits=repo@sha,...` (`commits=` in `:Tasks done`, `commits` in the
  `done` operation) and adds them to the task's own list; `set <id> commits=[...]` replaces the list; `check` reports a
  malformed entry as `bad-commit`. `tasks-export/1` carries `commits` (only when the task lists any) on the task
  entry and on the items of `tasks.finished`. `done_in` stays as free text.
- Contract `tasks-export/1`: saved views in the vault. The method `views` (capability `views`, document `tasks.views`) lists the views kept
  in `<area>/ROADMAP/views/<slug>.md` - a selection, a grouping and how it is drawn (`columns`, `list`, `matrix`) - with the version tag of
  each file, and names a file that is no view as a problem. The operations `view_save` and `view_delete` (capabilities of the same names)
  make, replace and delete them through the write door: a view that exists is replaced only on the version the caller read, a dry run
  writes nothing, every change has an `inverse`. For `tasks-desktop` and `rules-desktop`, whose views are the same on every machine because
  they live in the vault.
- Contract `tasks-export/1`: the method `groupings` (capability `groupings`, document `tasks.groupings`): the fields the open tasks can be
  grouped by, with the values of each and how it is written (`set`, `tags`, `move_area`, or not at all for a derived field), under
  the `rev` of the snapshot of the same state. For `tasks-desktop` and `rules-desktop`, whose views draw groups (columns, a grouped
  list, a matrix) and write the field of a task dragged from one group to another without knowing a field themselves.
- Contract `tasks-export/1`: the method `lists` (capability `lists`, document `tasks.lists`): the named lists of the engine - built-in,
  saved with the editor, from the configuration - read only, with the option words of each and `notes` for what was left out
  (a rejected definition, a shadowed list, a state file that cannot be read, told without its path). For `tasks-desktop`,
  which shows them next to its own lists.
- Contract `tasks-export/1`: the method `order` (capability `order`, document `tasks.order`): the ids of the open tasks in the order of
  `sort`, in one document, for a reader that lays the tasks it holds along an order (`tasks-desktop` read one page of 100 per
  read of the vault: 7 pages, about 3.5 s, for 617 tasks).
- Contract `tasks-export/1`: `tasks.list` takes `sort` (`default` = the plan's order, `prio-effort`, `severity`, `frecency`, `roi`;
  an unknown word is `invalid_argument`) and `tasks list --format=json` takes `--sort` instead of refusing it. The
  document is unchanged (no new field). For `tasks-desktop`, which offers the sorts of the engine in its list.
- Plan files: `target` takes Obsidian wikilinks like `blocked_by` / `after` / `plan` of a task (`"[[<slug>]]"`,
  `"[[<area>/<slug>|Alias]]"`, the vault path): read as its id (`plans.parse` with `ctx.link_resolver`; `area`, `all`,
  `find` pass one over the vault), a bare slug of no or several ids is `wikilink-dangling` / `wikilink-ambiguous` in
  `check` (`plan.link_problems`). `plan-new --target=` resolves a wikilink and writes it as typed, an id in the form
  `links` asks for; a move rewrites a target that named the old id through `wikilinks.forms` (a bare `[[<slug>]]`
  that still fits is kept); `new` names plans whose `[[<slug>]]` target the new slug makes ambiguous. Spec:
  `tasks_wikilinks_spec`.

- `new` warns when the new slug makes existing bare `[[slug]]` wikilinks ambiguous: the slug named exactly one task of
  another area before, and the tasks whose `blocked_by` / `after` / `plan` name it as `[[slug]]` are named at once -
  the new task too, when its own link to the twin was written as `[[slug]]` (CLI: a `warn:` line on stderr; `:Tasks new` and the form: a warning). `mutate.new` returns them as `ambiguous`
  (`wikilinks.slug_referrers`, `wikilinks.ambiguity_message`). Spec: `tasks_wikilinks_spec`.

- Obsidian wikilinks in `blocked_by`, `after` and `plan` (`tasks_nvim.wikilinks`): `"[[<area>/<slug>]]"` (also with `|alias` or `#heading`), the vault path of the file (`[[<area>/ROADMAP/tasks/<slug>]]`, a folder task, a plan, a finished `Backlog/<bucket>/YYYY-MM-DD_<slug>`) and a bare `"[[<slug>]]"` are read as the id they name, in the file, in `:Tasks set` / `new` and the CLI (`blocked_by=[[a]],b/c`; a comma inside `[[...]]` does not split) and in `ops set`. A bare slug must name one task or plan of the whole vault: `check` reports `wikilink-ambiguous` (with the candidates) and `wikilink-dangling`, a write refuses them; a resolved link is checked as its id with the codes there were. `plan`, `next`, `estimate`, the lists and the generated index are byte for byte what plain ids give. New option `setup({ links = "plain" | "wikilink" })` (headless: `$TASKS_LINKS`): how `set`, `new`, the dashboard's assign and a move write a new reference - plain ids (default) or `"[[<slug>]]"`, the vault path with the id as alias when the slug is in several areas; a reference a file already holds keeps its form, a value typed as a wikilink is written as typed, `done --unblock` rewrites none. The slugs are indexed from the folder listings only when a task has a bare link, once per scan. Spec `tasks_wikilinks_spec` (each of 18 spots taken out makes it red); docs in COMMANDS, ENGINE, OBSIDIAN and `:help tasks_nvim-wikilinks`. The README names the spec count (71).
- `docs/OBSIDIAN.md`: how to open the vault in Obsidian, what it sees (properties, the index links, the Backlog), a Bases view and a Dataview query of the open tasks, and the rules for editing there (fields yes; finishing, moving and renaming only through `:Tasks`; `updated`, the lock, the Tasks and Kanban plugins). Linked from the README and `:help tasks_nvim`.

### Changed

- Contract `tasks-ops/1`: `view_delete` needs `if_match`, the version of the view that was read (`invalid_argument`
  without it), as `view_save` does to replace one: a view is shared by every machine of the vault, and a delete without
  it could take away a change made elsewhere. The schema asks it of an inverse `view_delete`.
- A `--to=file:` target that exists already is a question, not an error (UI-05): `:Tasks list`, `plan`, `quickwins`,
  `template` and `folder --list` ask "... already exists. Overwrite it?" (`ui.kit.confirm`, `vim.ui.select` without
  ui.nvim) instead of "pass --force to overwrite it"; a no keeps the file, `--force` skips the question, as the
  dashboard's export already did. Spec `tasks_overwrite_confirm_spec` (each of the five routes taken back makes it
  red). The README names the spec count (72).
- `fsio.EXISTS` and `fsio.is_exists` are the token of `lib.nvim.fs.create_exclusive`; `fsio.copy` answers its own `fsio.COPY_EXISTS` (checked with `fsio.is_copy_exists`), so a change of the library's token cannot change what `attach` tells about an asset that is already there. `tasks_export_encoder_spec.lua` pins the encoder rules a client of `tasks-export/1` relies on (an empty object stays `{}` and an empty list `[]`, NaN, inf and a whole number of 2^53 or more are errors, `<`, U+2028 and U+2029 are escaped, a bad byte becomes U+FFFD); the spec of the copied encoder is gone since the encoder lives in lib.nvim. The README names the spec count (70).
- The copies of the shared contract mechanics are gone: tasks_nvim.json and `tasks_nvim.errors` are `lib.nvim.json.canonical` and `lib.nvim.contract.errors`, the head, seal and canonical bytes of `tasks_nvim.contract` are a `lib.nvim.contract.doc` instance, `tasks_nvim.api` and `tasks_nvim.host` are `lib.nvim.contract.api` and `.host` over the engine's own table of methods, `tasks_nvim.ops` runs on `lib.nvim.contract.ops` (its handlers stay), and `tasks_nvim.fsio` takes `sha256`, `etag`, `with_lock` and `create_exclusive` from `lib.nvim.fs.*`. No byte of a document changes: the golden files, the schemas, `digest` and all specs are unchanged. Two messages are now the shared ones: an `integer` field of an operation names its range (`a whole number from 1 to 999999`), and `ops` refuses a request that is not an object or whose `ops` is not a list by name.
- The request checks of the shared dispatcher run in a fixed order: the schema first (a request of a newer schema is `unsupported_schema` whatever else it carries; a schema with a fraction is `invalid_argument`), then the request's fields, the parameter types, the unknown parameters, the required ones; of several faults the first in byte order is the one told. A write whose index cannot be written reports `index.action = "error"` on the entry, as before, and never a new field.

### Fixed

- `plan-new` (CLI, `plans.new`, `:Tasks planfile`) warns like `new` when the slug of the new plan is one a task of another
  area has: every bare `[[slug]]` that named that task is `wikilink-ambiguous` now, and the result names them
  (`ambiguous`, `Tasks.NewAmbiguity`; CLI `warn:`). The check is one function, `wikilinks.new_ambiguity`, for both.

- `ops` dry run of `move_area`: two moves of one request that meet in one target (`x/foo` and `y/foo` to `z`) were both
  reported `would_move`, while the real run refuses the second as "an open task already". The dry run now claims the new
  id of every move it reports `ok` and names a second move to the same id as a `slug-taken` conflict (`blocked`).
  Spec: `tasks_ops_spec`.

- Review of the Obsidian wikilinks: `set` writes a bare `[[slug]]` that the task's file already holds unresolved
  (`wikilink-dangling` / `wikilink-ambiguous`) back as it is instead of refusing the list, so a move to another area
  no longer fails on a task whose `blocked_by` / `after` holds such a link next to the moved id, and the list the scan
  gave can be written back (a new unresolved link is still refused); `wikilinks.split` drops the list brackets of
  `[[[x]], y]`; a `links` given to `setup()` (also `"plain"`) wins over `$TASKS_LINKS` (`config.given`); the
  `wikilink` form of a finished task is its file name (`[[YYYY-MM-DD_<slug>]]`), which Obsidian resolves; the docs say
  that an unresolved `plan` link leaves the task without a plan (as the code does, like a plan file's `target`).
  Spec: `tasks_wikilinks_spec`.
- Review of `:Tasks open` by a part of a name and of `:TasksVault`: a title is matched in any case also when it is not ASCII (`über` finds `Über uns`), `area/part` prefers the exact spelling of the area, the completion lists an id once, a missing vault is told instead of "no task matches"; the hint for a vault without an area names the command with the vault's own folder, and naming the folder in use again adds an area to it without `--force`; a `create` that fails at a later area names the folders made before it.
- Review of `:TasksVault create`: an area folder that cannot be made (a file in the way) fails the create with the reason instead of reporting a vault with the area missing; a clipboard that cannot be written is told and not claimed to hold the setup line; the hints for an empty vault name `:TasksVault create <dir> <area>` and not `:Tasks new` (which refuses an unknown area); the lazy.nvim example and the health hint load the plugin on `:TasksVault` as well; the help file names `--yes` and the README the part `all`.
- The editor commands `:Tasks list`, `plan` and `estimate` take `--phase=` (and `list` also `--plan=`), as the CLI does; the code passed both to the filter already, only the flags were missing from the routes. The drift guard (`tasks_verbs_drift_spec.lua`) shows the smaller difference.
- An effort of more than 3650 days (`3651d`, a digit string beyond a double) is no effort: `model.is_effort` refuses it, so a task file that holds one is a `bad-effort` finding and the number is not exported, `ops set` and `new` refuse it, and `estimate` names it - before, one such file or write made `snapshot` and `estimate` fail as `internal` for the whole vault. The notes of `check` are matched at their start and told once.
- Review of `estimate`, `plan_for` and `check`: an assumed effort of more than 3650 days (or a longer digit string) is refused by name instead of failing as `internal`; an `assume` entry needs an effort or a value; `estimate` lists its tasks in the order of the snapshot; `plan_for` names a repeated `blocked_by` entry once, builds the dependents only for `unlocks`, and names a cycle only when it lies whole among the nodes; `check` counts the stale-refs warnings in `warnings`, tells no folder of this machine in its notes or messages, sorts errors first with a total order, and takes `ref_opts` for the specs.

### Added

- Five more categories: `ux` (something the user sees or does, such as a new user-facing feature), `bindings` (keymaps, commands, shortcuts), `refactor`, `tests` and `ci`, after the five there were. Before, a task about a new feature for the user or a keymap had nothing to tick in the `:Tasks new` form. `model.CATEGORIES` stays the one list: the form, `new --category`, `set category=`, `check` (`unknown-category`), `--help` and the description of `:Tasks list` (both now built from the list) and the `category` enum of `hello` and of the `tasks-export/1` schema all name the ten words. A tag spelled like one of the new words now counts as that category, as tags always did. Additive for clients: an enum word they do not know is "unknown" (CONTRACT.md, reader rules). Spec `tasks_folder_spec` (taking the new words out makes it red).
- `links` in `tasks-export/1` (capability `links`, document `tasks.links`): where the areas hang together - the links between the open tasks of different areas by pair (a `blocked_by` or `after`, a ref that names another area as `area@sha` or `area:anchor`, a plan whose open tasks lie in several areas) with the edges and their kinds, and for every task that touches two or more areas the areas it touches. A client that shows the connections between repos or marks the tasks that cross never works them out itself. A plan is one edge per pair of its areas, not one per member. New `tasks_nvim.links`, `contract.links`; golden `links`.
- `completion = { finished = true }`: which finished tasks `<Tab>` offers for `:Tasks open` and `preview` - `true` all of them (as before), `false` none, a number only those finished in the last N days (the day is in the file name, no file is read). A finished task of any age can still be typed in full. Spec `tasks_review2_spec` (taking the number out of the completion makes it red).
- Review of `finished`: a file name with a day the platform clock cannot represent (`1900-01-01_`, `9999-12-31_`) no longer fails the whole document (the week is plain day arithmetic now; before, `os.time` returned nil on Windows).
- `finished` in `tasks-export/1` (capability `finished`, document `tasks.finished`): the finished tasks of the Backlogs newest first, one page (`id`, `area`, `title`, `done` - the day in the file name - `kind`, `prio`, `effort`, `value`, `tags`, `done_in`), narrowed by `area`, `since` and `until`, and what ALL that match add up to (`stats`: the sum of the efforts, and counts by area, kind, priority, month and week - the Monday - each with its days), so a client that shows how much was done and when never counts it itself. An undated file is counted in `undated`. New `contract.finished`, `model.done_date`; `plan` narrows to the tasks of one plan and each task carries its `plan` and `phase`; goldens `finished` and `finished-window`, mutations in `contract/check.mjs`.
- A task file whose lists are YAML block lists (`tags:` + `  - a`, as Obsidian's Properties editor writes them) is a valid task: `check` has no `frontmatter-invalid`, and `set` keeps the style of the list it changes (a one-id `blocked_by`/`after` stays a list there) and the bytes of the lists it does not touch (`lib.nvim/frontmatter-block-lists`; spec `tasks_block_lists_spec`).
- The dashboard watcher reacts to a handle that fails while running (`lib.nvim.fs.watch` `on_error`): the handle is released, everything is rescanned and the folder watched again (`lib.nvim/fs-watch-meldet-fehler`; counted in `stats.watch_errors`).

- `:Tasks open` finds a task by a part of its name: the slug (equal, start, inside), then the title of an open task, case does not matter, `area/part` narrows it to one area. One hit (or the one slug that is exactly the text) opens, several are offered in a list, none is told with the closest slugs; `<Tab>` completes a slug without its area where it is unique. The matching is `tasks_nvim.match` (engine), the full id works as before. Spec `tasks_open_match_spec` (taking the exact-slug rule, the list or the completion type out makes it red).

- `:TasksVault`: a second editor command for the vault itself. `open`, `clipboard`, `paste`, `link`, `find`, `grep`, `tree` and `cdx` act on the Backlog (or `features|tasks|roadmap|all`) of an area, the area taken from the argument (a unique prefix is enough), the current buffer or a picker; `new feature|task <title>` writes a dated note with its README row; `create [<dir>] [<area>...]` first lists what happens (folder, areas, in use for the session, and the step that is left to you: the `vault` option of `setup()` or `$TASKS_VAULT`, without which nvim does not find the vault again), then makes the folder, uses it for the session, puts the setup line in the `+` register and names the open step again (`--yes` skips the question). Without a vault every verb but `create` gives the same single notice (the vault is reported before a stray word). New `vault_ops` (paths, area of a path, relative links, notes, vault creation), `ui/vault_cmd`, `ui/vault_routes`, `bindings/usrcmds/vault`; `vim.g.tasks_nvim_no_vault_command` keeps it out and is independent of `vim.g.tasks_nvim_no_command` (which leaves `:TasksVault` there). `features` and `tasks` are folders (no index file); a word that is a part and an area name (`all` / `ALL`) means the area.
- `move_area` in `tasks-ops/1` is a write (capability `move_area`, `if_match`?): the open task moves to the other area under the same slug (a folder task as a whole), `updated` is set, and the `blocked_by`, `after` and `refs` of other tasks and the `target` of plans that named the old id name the new one - all or nothing, with the snapshot restored byte-exact when a step fails (`moves.move`). The entry has `outcome` `moved`, `new_id`, `rewritten` and an `inverse` (a `move_area` back); the `Inverse` of the schema may be a `move_area` (`to_area`). A document that names the id is not rewritten (told in `notes`). The dry run is unchanged.
- `set_body` in `tasks-ops/1` (capability `set_body`): replaces the text below the frontmatter of an open task (`id`, `body`, `if_match`?; at most 100000 characters, no control character but the line break and the tab, trimmed at both ends, the file keeps its line ending). Sets `updated`, a compare-and-set, a dry run writes nothing; the entry has an `inverse` that is a `set_body` with the old text (none when that is too long to be sent again). The `Inverse` of the schema may now be a `set_body` (`body`). Core: `mutate.edit_text`.
- `check` in `tasks-export/1` (capability `check`, document `tasks.check`): the rule check of the vault as a document - findings with a stable `code`, a severity, the area, the task id when there is one and the file relative to the vault; with `stale: refs` also the open tasks that name a file which changed after the task was updated. At most 1000 findings. New `contract.check`.
- `plan_for` in `tasks-export/1` (capability `plan_for`, document `tasks.planfor`): the tasks one task needs before it can start (`needs`, transitively, across areas, over `blocked_by` and the gate of a plan) or the tasks that wait for it (`unlocks`), with the hard edges between them, their distance from the task, the part of the critical path they lie on and the cycles they touch. The same tasks as `plan --for`; at most 500 nodes. New `contract.plan_for`.
- `estimate` in `tasks-export/1` (capability `estimate`, document `tasks.estimate`): the figures of an estimate (sum, range of the sizes, value, return, how many tasks have an effort and a value) for the tasks named, also as they would be with other efforts and values (`assume`; nothing is written). The same figures as the snapshot, so a client that shows the sum of a draft never reckons it itself. New `contract.estimate`.
- Capability `eff_prio`: `readiness.eff_prio` is the priority a task is grouped by (its own or the best of the tasks that depend on it; missing when there is none), always equal to the part after the bar of `group` (a spec over the fixture, cycles included). A client reads the number and never takes the key apart.
- `reopen` in `tasks-ops/1` (capability `reopen`): a finished task comes back to `ROADMAP/tasks` with status `open` (or the one given), `done_in` and `remind` dropped, and its row leaves the Backlog README (the count is recomputed, the placeholder comes back when it was the last). An open task is `unchanged`; a folder task, a bad status and a name that an open task or a plan has are refused; `if_match` is the version of the finished file; a README row that cannot be taken out is told in `notes`. New `mutate.reopen` and `mutate.readme_remove_row`.
- `new` in `tasks-ops/1` takes a `body` (text, at most 20000 characters, no control character but the line break and the tab): the file gets that text below the frontmatter instead of the sections of the template, the first paragraph is the summary of the index. Empty, too long or with a control character it is refused; a dry run writes nothing.
- `tick_step` and `append_note` in `tasks-ops/1` (capabilities of the same names): tick or untick one step of the `## Plan`
  section of an open task (`n` is the number the `steps` of the `task` document carry; a dropped step is refused; the entry
  has an `inverse`), and add one dated line below the notes (`## Notizen` / `## Notes`, made when missing; no `inverse`).
  Both are a compare-and-set on `if_match`, set `updated`, keep the line endings and every other byte, and answer a dry run
  without writing. The core is `mutate.edit_text` (the text of a task changed under the lock like `set` does for the keys)
  and `steps.set_step` / `steps.add_note`. The `Inverse` of the schema may now be a `tick_step` (`n`, `done`).
- `plan_new` in `tasks-ops/1` (capability `plan_new`): makes a plan file like `plan-new`. The entry carries `file`, `slug` and
  `renamed` (the slug was taken, `-2`, `-3` ... was chosen); a dry run names the id and writes nothing, not even the folder,
  so a form can show the name and the collision while the person types.
- Reminders in Neovim: one line at startup says how many are due (`reminders = { on_start = true }`, deferred, once per
  session, only with a UI; `false` turns it off, also after the timer was set; the scan runs in steps, one area per turn
  of the loop, so the editor is not held; it names up to three finished tasks that carry one and how to open them), the
  dashboard's `f` menu has the filter `reminders` ("reminder due"), `:Tasks list --reminders` and `:Tasks tasks --reminders`
  filter the same way, a named list can hold it (`reminders = true`, `lists save <name> --reminders`), and the headless
  `next` lists the due ones (`remind: <id> <title> <date>`, and a line with the number of finished tasks that carry one,
  which `list --done --reminders` lists).

- A reminder, `remind: YYYY-MM-DD`: when to look at a task again. `set <id> remind=+7d` (a date, `+<n>d` or `+<n>w`, at
  most a year; the file always holds the date), `remind=` takes it away, `done --remind=7d` and the `done` operation's
  `remind` set it on the finished task, `list --reminders` lists those that are due. The entry of the contract carries
  the date (`remind`), not whether it is due, so that a digest does not change with the day. Capability `reminders`.
  A reminder is most often set when a task is finished, and a finished task is not in `tasks`: the snapshot carries
  `reminders` (the finished tasks with a reminder, oldest date first, at most 100), and `set` / the `set` operation may
  set and take away `remind` on a finished task (nothing else of it).
- The persistent engine `scripts/tasks-host.lua` (`tasks_nvim.host`): `nvim -l scripts/tasks-host.lua` answers the
  machine contract over stdin and stdout, one line per question, until its input ends; the documents are those of
  `api.call`, byte for byte, and a question costs milliseconds instead of a process start. Line protocol in
  [docs/CONTRACT.md](docs/CONTRACT.md). `tasks_nvim.boot` finds lib.nvim for both scripts.
- `json`: strings with nothing to escape skip the four substitutions (a snapshot of 630 tasks encodes about 15 % faster).

- `bodies` (`tasks.bodies`), additive to `tasks-export/1`: the text of the open tasks, a page at a time or by `ids`, with
  the `etag` of each and the `rev` of the snapshot of the same state, for a reader that builds a full-text index.
  Capability `bodies`.
- The machine contract `tasks-export/1` ([docs/CONTRACT.md](docs/CONTRACT.md)), read only: the documents `hello`,
  `snapshot`, `list`, `task`, `next`, `areas` and `error`, each with `rev` / `digest` and a version tag (`etag`) per
  task; one door `tasks_nvim.api.call` that never throws; `tasks call <method> --params=<json>`, `--capabilities`,
  `list --format=json|--limit|--offset|--done`, `next --format=json`, `areas --format=names|tsv|json`, `show`, `plans`;
  a canonical JSON encoder (tasks_nvim.json: sorted keys, `{}` stays `{}`, deterministic numbers, escaped `<` and
  control bytes); JSON Schemas (draft 2020-12), generated TypeScript types, golden files of a synthetic fixture vault
  and the CI job `contract` (Ajv, strict).
- `check`: `symlink-task`.
- The write door of the machine contract, `tasks-ops/1` (`tasks_nvim.ops`, `tasks call ops`): `set`, `new`, `reorder`, `done`
  and `move_area` (as a dry run) answered with a `tasks.result` that has one entry per operation (`outcome`, `etag_before`,
  `etag_after`, `inverse`, `error`); the shape of a request is checked as a whole, then each operation runs on its own;
  `if_match` / `expect` conflicts name what was found; relations are judged first (`edges`); limits and a strict `refs`
  check for new entries; `done` needs the `confirm` token of the new read method `done_preview` (`tasks.donepreview`);
  `dry_run` for everything; `--params=-` reads a request from stdin; new error codes `conflict`, `exists`, `forbidden`,
  `lock_stuck`, `rollback_incomplete` (`tasks_nvim.errors`); hello capabilities `ops`, `if_match`, `done_preview`,
  `reorder`, `move_area_preview`; schema, golden files and checks for `tasks.result` and `tasks.donepreview`.
  A front end cannot write a control character (ESC, NUL, C1, U+2028) into a value; an internal error names the file in the
  plugin (`tasks_nvim/x.lua:12`), never where it is installed; `--today` reaches `call ops`.
- `moves.preview`: moving a task to another area, stage 1: whether it can be done (the slug must be free in the target area) and which `blocked_by`, `after`, `refs`, plan targets and documents would dangle; nothing is written.
- `done_flow.preview` / `mutate.done_preview`: what finishing a task would do (target, README row, steps, the plan it closes, the tasks it frees), nothing written, with a `confirm` token that binds the version of the file; `done` takes `if_match`.
- `batch.reorder`: move a task inside its group by giving it an `order` between its neighbours' (numbering the tasks before the spot only when they have none, renumbering when two values get too close), with the `inverse` for an undo; `plan.group_key`.
- `reorder` answers with `restore`: one `set` of `order` for every file the move wrote, so an undo gives each file its old value back (the `inverse` only restores the place); schema and types carry it.
- `tasks_nvim.edges`: `validate` judges a change of `blocked_by` / `after` / `plan` / `phase` before it is written, with
  the codes of `check` (self, dangling, cycle, unknown plan, a phase the plan does not list).
- `mutate.set`: `if_match` / `expect` are checked under the lock (compare-and-set), a conflict is structured
  (`code`, `id`, `key`, `expected`, `actual`), the answer has `etag_before`, `etag_after` and the old values for an
  undo; `fsio.with_lock` tells `locked` from `lock_stuck`; a task file that is a link is not written through.
- Named lists: `setup({ lists = {...} })`, saved lists (a state file, written from the dashboard menu `gl` or by
  `tasks lists save`), three built-in lists, `:Tasks lists`, `--list=<name>` / `tasks list @<name>` (also for `plan`,
  `estimate`, `quickwins`), `:checkhealth` reports skipped lists.
- Quick wins: `setup({ quick_wins = { min_value, max_effort } })` (default value 4, effort S), the filter `--quick-win` for
  `list`, `plan` and `estimate`, and `:Tasks quickwins` / `tasks quickwins` (best return first, the small tasks that miss a
  value named apart, `--by-actor`, `--paths`, `--report=<file>`).
- `scripts/tasks-html.lua`: a one-file HTML overview of the vault (Today card, filter chips with counts, search,
  grouping by status, stage or area), built from `list`, `plan --format=tsv` and `next`; `--exclude=` leaves areas out,
  the file holds no path of your machine and carries a Content-Security-Policy.
- The task engine (`lua/tasks_nvim/`), extracted from the author's Neovim config: one Markdown file per task, a
  generated overview per area, `done` that moves a task to `Backlog/` with snapshot and rollback.
- `:Tasks` (`list`, `new`, `set`, `done`, `attach`, `folderize`, `index`, `template`, `open`, `preview`, `folder`),
  a snacks.nvim dashboard with marks, filter chips, sorts and live refresh, a Markdown form for `new`, and a
  headless CLI (`scripts/tasks.lua`, `scripts/tasks-ci.lua`).
- `setup()` with a validated config (`vault`, `extra_areas`, `dashboard`, `staleness`, `ci`, `keys`); every key of
  the dashboard and the form is rebindable or can be switched off.
- `:'<,'>Tasks new`: a task about the selected lines (a `refs:` entry for them, the first line as the title).
- Undertakings: plan files under `ROADMAP/plans/` (`:Tasks planfile`, `plan-new`), the task fields `plan:` / `phase:`,
  stage order with `gate: hard`, `--plan=<id>` scope, generated blocks in documents (`plan --write` / `--check`,
  `chain.marker_docs`), a plan finishes with its last member. Soft edges `after`, the sort hint `order`, `same-file`
  marks. The optional `## Plan` section of a task (progress, `--with-steps`, `template --with-plan`, an acceptance
  hint), ticked by `done`; opt-in `steps.ask_finish`. `check`: `after-self`, `after-dangling`, `bad-after`,
  `bad-order`, `bad-plan`, `bad-phase`, `plan-unknown`, `plan-area`, `plan-phase`, `plan-target-unknown`, plan file
  codes.
- `:Tasks plan`, `:Tasks next`, `:Tasks estimate [--walk]` and the headless `plan`, `next`, `estimate`: one definition of
  "ready" (`tasks_nvim.plan`), `list --ready|--waiting|--unestimated`, stages / leverage / critical path / effective
  prio / cycles from `blocked_by` alone, sums that name what is missing, the best next task with the reason and honest
  empty answers.
- After `done`: the tasks it freed and the next task, as a small dialog (`next.popup`), as `freed:` / `next:` lines in
  the CLI (`--no-next`), once for a whole stack in the dashboard; a task that waited only on the finished one and still
  says `blocked` is offered to be set to open (`done --unblock` in the CLI).
- `check`: `blocked-by-cycle` (error), `doing-while-blocked`, `blocked-without-blocker`, `blocker-freed`,
  `blocked-by-parked` (warnings).
- Dashboard: counts by the open blockers, the number of ready tasks, the sum of the shown tasks, a hint that names
  open blockers only, an `unestimated` filter.
- Fields `value` (1-5, expected benefit) and `actor` (`cdx` / `me` / `pair`): `new`/`set`, `--value=` and `--actor=`
  filters (`--actor=me` also finds decisions and `needs-user` tasks without migrating), `--sort=roi`, dashboard row,
  chips and filter menu, CSV columns `Value`, `ROI`, `Actor` (appended), `check` codes `bad-value`, `bad-actor`,
  `actor-cdx-waits-on-me`, the CLI guard rail on `status=doing` for a task that is for the human, and
  `migrate-actor [--write]`.
- `tasks_nvim.done_flow`: one entry for finishing a task (`:Tasks done`, the dashboard and the CLI call only it); the
  follow-up chain lands behind it.
- `tasks_nvim.batch` (`set_many`, `done_many`): several changes with one index write per area; the dashboard uses it.
- `tasks_nvim.filter_opts`: the option-to-filter parsing, shared by the CLI, the commands and the dashboard.
- Help texts of the dashboard and the form are generated from the keys in force.
- Every flag and `key=` of `:Tasks` (and of the nested routes a host mounts, e.g. `:MyPlugins tasks ...`) has a one-line
  `desc` for lib.nvim's option float, and `enum_desc` for the values that need a word (`--sort=`, `--format=`,
  `--action=`, `actor=`, `status=`); `TESTS/tasks_usrcmds_help_spec.lua` fails for an option without one. The same
  goes for the positional arguments (`<area>`, `<id>`, `<file>`, `<folder>`): each route words its own `desc`, and
  the types `TASK_AREA` and `TASK_ID` carry a text of their own for any argument that has none.
- Specs: 26 files, including a seeded fuzz/property spec; `scripts/gen_map.lua` (module map with the engine/UI layer
  rule); docs: README, `doc/tasks_nvim.txt`, `docs/{ENGINE,COMMANDS,BINDINGS,WORKFLOWS}.md`.

### Changed

- The specs run on testing.nvim (`.testing.lua`, `scripts/test.sh`, CI); `TESTS/run.lua` is gone, the specs and `TESTS/harness.lua` are unchanged. All testing.nvim guards (fs, state, scheduled errors, prompts, deprecations, processes) fail the run; only `nvim`, `git` and (for the `scripts/test.sh` spec) `bash` may be started.
- `done` is split into plan, execute and rollback (same behaviour and messages); `staleness.compute` into resolve,
  date and compare.
- A task with neither `updated` nor `created` counts as stale for `--stale=refs` (as it already did for
  `--stale=<days>`); a failing refs check keeps the tasks that carry refs and marks them `unverified`.
- `fsio.read` refuses anything but a regular file of at most 2 MiB.
- The vault's `md_lint.lua` is run by `tasks ci` only when trusted (`--trust-vault-lint`, `$TASKS_TRUST_VAULT_LINT`,
  `ci.trust_vault_lint`), or when you name a script yourself (`--md-lint=<file>`).
- Exports never overwrite a file without `--force` (the dashboard asks).
- Parsed task files are cached by mtime and size (racy-young files never): a repeated scan of a 500-task vault takes
  ~45 ms instead of ~165 ms.

### Fixed

- Reminders: the finished tasks with a due reminder are named in the startup line, and `:Tasks set <id> remind=` works on a
  finished task (nothing else of it), so a reminder that is only on a finished task can be found and cleared in the
  editor; the headless `next` points at `list --done --reminders` (it pointed at a command that lists the open tasks
  only). `next` rejects a `--today` that is no date (it silently counted every reminder as due), and only the text of
  `next` computes the reminders at all (`done`, `next --format=json` and the dialog after `done` no longer sweep every
  finished file for a result they do not use). `plan`, `estimate` and `quickwins` do not take `--reminders` in the editor
  either (the filter was lost when a plan block was refreshed); a named list that sets it is refused by `plan` and
  `estimate`. A `Backlog/<bucket>` folder that leads out of the vault is not read for reminders (the snapshot names it
  in `incomplete`).
- `engine.git`: a retry after a lookup that timed out waits 0.5 s, not 2 s (a loaded machine held a request for 6 s in
  all, now 3 s); the code 124 of the wait alone counts as "no answer".
- `engine.git` (the commit in `hello` and every document): a lookup of git that did not finish in 2 s (a loaded
  machine) was kept as "unknown" for the life of the process, so a long-lived host stayed "unknown". An answer that
  did not come in time is asked again later (three tries); a definite answer is still kept.
- `:Tasks new`: a vault without areas (the wrong folder, or one that moved while Neovim still held the old path) was
  reported as "'<name>' is not an area of the vault" for every name. The form now says "The vault has no areas: <folder>"
  and why that happens (the vault is read at startup), as a warning when the form opens and again in its report.
- `:Tasks new`: dismissing the "Attach assets?" question (`<Esc>`, `q`) created the task anyway, as if "No" had been
  answered. Now it creates nothing and the form stays open with what was typed; only "No" makes the plain task, and
  the question no longer shares the dialog seam of `estimate --walk` (`ui.cmd.chooser`).
- `:Tasks new`: an area that is not the folder's name (`hover` for `hover.nvim`) now says which areas come close (up to three,
  the ones that start with the typed name first).
- CLI: a global option typed before the command (`--vault=x new area -- "--title"`) was moved behind a bare `--`, where it became part of the text; it now goes right behind the command name, so a title that starts with `--` can be given.
- `scripts/test.sh` finds snacks.nvim (`$SNACKS_DIR`, `.deps/`, beside the repository, the plugin manager's data folder)
  and hands it to the specs: the runner gives every spec a sandboxed data folder, so the picker part of the dashboard
  specs no longer stops running on a local machine. Without snacks.nvim the script says so first and
  `tasks_dash_picker_spec` / `tasks_dash_refresh_spec` report a `skip` (the skip line comes before their first
  assertion, otherwise testing.nvim would keep a green PASS); the dashboard's plain `vim.ui.select` fallback moved into
  its own spec, `tasks_dash_fallback_spec`, which always runs. `tasks_test_script_spec` skips the same way when no POSIX
  bash is usable (WSL's `bash.exe` is not). The paths of a "not found" message are computed only when it is shown (a
  run starts fewer processes).
- `tasks_usrcmds_help_spec` (the option-float texts) no longer ends in a silent green PASS on a lib.nvim without
  `composer.help.undocumented`: the guard comes before the first assertion, so the runner reports a SKIP, and it also
  covers a lib.nvim that has no `composer.help` at all (that used to raise "attempt to index nil"). The shape checks
  (one line, no closing full stop, 12 to 80 characters, `enum_desc` keys, the text of `TASK_AREA` / `TASK_ID`) moved into
  `tasks_usrcmds_help_style_spec`, which needs no `undocumented` and always runs.
- Second review round (the fix and feature commits of the first one, ultracode, 27 confirmed findings): `with_lock` keeps
  its deadline for a stale lock that cannot be deleted and waits out EPERM; the dashboard watcher counts `.<name>.lock`
  events; an overlapping `plans.close` no longer deletes the only copy of a plan; a `done` rollback leaves a README that
  merged another run's row; plans with an unreadable member and unreadable folders are never "closed" / "all done";
  `set plan=<new> status=doing` starts the new plan; recorded `plan=` / `for=` / `area=` marker targets that are gone
  are history or a skip, never an empty rewrite; a closed plan's text never overwrites an area block; same-file marks
  look a file up only for names two tasks write; `migrate-actor --no-index`; the stage view moves tasks that have no
  `order` yet (the group is numbered first), keeps `after` targets out of "Unsorted", knows stage changes in its refresh
  signature and builds its plan only while it is shown; headings are no rows to open in either picker; the kit picker
  flushes its debounced filter before it is read, marks in place and reports a failing preview.

- `dashboard.backend = "kit"`: the dashboard on lib.nvim's own picker (marks, highlights, preview, stage view, assign and move), no snacks.nvim needed; `auto` (default) uses snacks when installed and the kit picker otherwise.

- Dashboard stage view (`v`), assigning tasks to a plan and stage (`P`), moving them with `order` (`J` / `K`).

- The first member of a plan that goes to `doing` (`set`, dashboard `s`) moves the plan file from `planning` to `doing`; the dashboard filters by `plan` and `phase`.

- Review round over the plan / chain / marker-block code (ultracode review, every finding probed before it was fixed):
  - `plans.close` no longer deletes a finished copy another run created, puts the README row of another run back over
    nothing, names a failed put-back, resumes a killed close and refuses a plan whose id an open task or a finished item
    already has; `plans.new` / `new` skip a slug of the other kind (one id namespace); `plans.find` checks the spelling
    of the area. The done chain counts every task of the plan that is not `done` (a mistyped status keeps it open), does
    not close on a partial scan and checks each plan once per batch.
  - Generated blocks: the start marker records the target, view and filters, repeated and fenced blocks, per-line line
    endings, a quoted plan summary, ambiguous names are skipped, one vault scan and a re-read before the write per
    document, `plan --write` refuses a scope with unreadable folders, a document that is a symlink is written through,
    `--write=<path>` and `chain.marker_docs` are literal paths, `$TASKS_MARKER_DOCS` for the headless CLI.
  - Concurrency: README rows and task frontmatter are written under a lock (no lost update); `done`'s rollback leaves
    the README and index of another run alone.
  - Quadratic patterns (SEC-32 class) in the `## Plan` checkbox line and the folder-task asset scan; a huge title can
    no longer push a generated file past the read limit; an unreadable task no longer deletes an index.
  - CLI: a typed count is one cycle, `migrate-actor` checks its area, `done --unblock` advises after the unblock,
    unknown statuses are not "everything is done", ids are cleaned in `next` / `list` output.
  - Dashboard: `list --ready|--waiting` is kept (a `readiness` filter dimension), one scan per load (the live refresh
    and `s` / `p` no longer scan twice), the done chain's notes are reported, a dismissed `estimate --walk` dialog ends
    the walk, `:Tasks new` carries `after=` / `order=` / `plan=` / `phase=` through the form, the watcher also watches
    `plans/` and mutes the echo of its own writes after a slow rescan, the help float is as tall as its wrapped text.
  - Staleness: positions after a Windows drive letter, invalid dates, one probe instead of a spawn per path when git
    cannot be used; same-file marks follow the file a ref resolves to.
- Table cells are escaped in one linear pass (a long run of backslashes in front of `|` no longer freezes the editor
  or splits the cell); no pattern of the parser backtracks on whitespace (SEC-32).
- `done` never deletes a finished copy it did not create, and re-reads the task right before it removes the
  original.
- A foreign `TASKS.md` is never overwritten; an unreadable index is an error, not "missing".
- `slugify` no longer raises on a NUL byte.

### Security

- The read side stays inside the vault: a task file that is a symbolic link or a junction is not read (`symlink-task`);
  a `ROADMAP`, `tasks`, `Backlog` or `plans` folder whose real path leaves the vault is not scanned and is reported; a
  folder of the vault root that is a link is no area.
- `--stale=refs`: a `refs:` entry that is a network or device path (`\\server\share`, `//server/share`, `\\?\C:`) is skipped instead of being
  stat'ed (on Windows that connects to a host the task's author chose), and an absolute ref is looked up only inside the
  places the engine was told to look in.
