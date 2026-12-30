# Workflow: creating a learning path

Everything you need in one place to create a learning path (and, where it applies, a plan or project around it), with
checklists. The reference documents say *what* each command does ([COMMANDS.md](COMMANDS.md), [ENGINE.md](ENGINE.md));
the rules are `LP-01` to `LP-22` in `$RULES_VAULT/rulesets/arbeit/regeln/LERNPLAENE.md`; this document says *in which order
you do things, what to look up first and how you know you are done*. It is the same for the editor, the CLI, the desktop
app, the web variant and the mobile page: they all read the same file, `<area>/ROADMAP/paths/<slug>.md`.

Worked examples (read one before you start): `tricentis-vault/Learning/ROADMAP/paths/okta-tosca-cloud/`,
`neoload/`, `xtium-daas-poc/` (with exercise notes), `tasks-vault/ALL/ROADMAP/paths/cli-git-werkzeugkasten.md`.

## Contents

- [1. Decide what you are making](#1-decide-what-you-are-making)
- [2. Before you write: checklist](#2-before-you-write-checklist)
- [3. The steps](#3-the-steps)
- [4. Skeleton of a path file](#4-skeleton-of-a-path-file)
- [5. Writing good learning points](#5-writing-good-learning-points)
- [6. Sources and literature](#6-sources-and-literature)
- [7. XP, levels, badges (optional)](#7-xp-levels-badges-optional)
- [What else a path can say](#what-else-a-path-can-say)
- [8. Check, commit, finish: checklist](#8-check-commit-finish-checklist)
- [9. Traps seen so far](#9-traps-seen-so-far)
- [10. Where you see the result](#10-where-you-see-the-result)

## 1. Decide what you are making

| You have | Make | Why |
| --- | --- | --- |
| One topic, one sitting, one result | a **task** with `## Lernpunkte` | no path needed (`LP-01`) |
| One topic with many sources, stages and a result | a **learning path** | progress over many points, no done date |
| Work that orders the learning (phases, effort) | a **plan** (`plan-new --template=learning`) | plans hold work, paths hold knowledge |
| Several paths towards one aim | a **project** (`project-new --template=learning`) | a curriculum; `project_kind: learning` in its file marks it as one |
| A competence you want to raise | a **competence** file, named in the path (`competence:`) | links learning to the matrix |

No path without a goal: a `target` or a competence goal in the first paragraph (`LP-01`). The template also asks for the
competence in the head (`competence` with `competence_target`), where the programs can read it.

## 2. Before you write: checklist

- [ ] **Machine** named (`NVIM_MACHINE_ROLE`; on a workstation nothing is built or installed for learning, `LP-09`).
- [ ] **Area and vault** chosen: tools and apps in `tasks-vault`, Tricentis work in `tricentis-vault` (`Learning`, `Horizon`, …); never invent an area.
- [ ] **Does it exist already?** `tasks paths --vault=…` and `tasks list <area> --tag=learning`; read neighbouring paths so you do not duplicate.
- [ ] **Primary material read** before any point is written: the local notes, the case/ticket (by number only, `LP-12`), the requirement document.
- [ ] **Goal sentence** written: "Be able to … without notes (T n, P n)".
- [ ] **Access list** made: licence, system, login; what is not available gets a substitute (`LP-09`).
- [ ] **Literature checked in the stock** first (`LP-11`, section 6) and gaps noted for the shopping list.
- [ ] **Own tools listed** that take over a step of the path (section 5, `LP-22`): which plugin, web, desktop or mobile variant, and is it allowed on the machine the point is for.
- [ ] **Sources opened**, or marked "unchecked" with the date (`LP-07`).
- [ ] **A task to claim** if one exists (`tasks claim <id> --by=<chat>`).

## 3. The steps

1. **Draft the file in a scratch folder** (not in the vault): frontmatter, goal, access, schedule, sources, tree, levels,
   self-check, open questions, repeat, "write the result back" (section 4).
2. **Dry run:** `tasks path-new <area> --from=<draft.md> --slug=<slug> --dry-run --vault=<vault>`. Every finding names the
   line and a code; warnings refuse as well. Fix until it says `would-create`.
3. **Create:** the same command without `--dry-run`.
4. **Images and badges:** `tasks attach <area>/<slug> <file> --by=<chat>` turns the path into a folder
   (`<slug>/<slug>.md`) and puts the file in `assets/`; a badge goes to `assets/badges/` with `--kind=badge`. Relative links
   in the text need one more `../` after the folder form (traps, section 9).
5. **Link it:** `project:` in the frontmatter (or `path-new … --project=<id>`), `plan:` with `phase:` when it prepares the work of a plan (or `--plan=<id> --phase=<stage>`; both links may stand together), `competence:` if there is a matrix row, `requires:` for paths it builds on.
6. **Create the follow-up task** the text promises, e.g. the repeat task (`LP-14`) and one task per result artefact; mention them by id, never as a list (`TASKS-03`). A repeat that shall start when the path is done is a routine
   without a due date: `tasks new <area> <title> --repeat=1w,4w,12w --repeat-after=<area>/<slug>` (a point works too:
   `<area>/<slug>#<key>`). Finishing it writes the first due date ([ENGINE.md](ENGINE.md), routines).
7. **Check:** `tasks check <area> --vault=…` (own findings to zero), `tasks path <area>/<slug>` (XP per stage, no point without XP unless intended).
8. **Commit** with `tasks commit <paths…> --message=…` (own index, generated files included); pull and push per the repo rules.
9. **Report** in the running catalog (`tasks.nvim/ROADMAP/reports/`): what was awkward, what was missing, what ideas came up.

## 4. Skeleton of a path file

```markdown
---
title: "Topic: what you will be able to do"
status: planning            # planning | doing | parked
project: <area>/<project>   # optional: the curriculum it belongs to
plan: <area>/<plan>         # optional: the plan whose work it prepares; it does not hold the plan open
phase: grundlagen           # optional: its stage in that plan (without plan: in the project)
competence: [<area>/<field>] # the field of knowledge it serves (`tasks competences` lists them)
competence_target: {t: 3, p: 2} # the stage it aims at
due: 2027-01-05                 # optional: the day it is aimed at (hours a week until then, needs {h=N})
links: [https://…]
icon: 🖥️                    # emoji, assets/icon.svg or a word of the list
created: 2026-11-23
updated: 2026-11-23
---

One sentence: the aim and its competence level (T 3, P 2).

## Ziel und Kompetenzstufe       <- goal, level, result artefacts, occasion, what is out of scope
## Zugang                        <- table: what / state / substitute
## Zeitplan                      <- table: session / duration / result (a session without a result does not count)
## Quellen                       <- table: source / type / what to watch / access / **checked** (date)
## Lernpunkte                    <- the tree, see section 5
## Level                         <- optional: thresholds, badges, rewards
## Selbstcheck                   <- 8 to 12 questions, answered in writing without notes (LP-13)
## Offene Fragen                 <- numbered, each with the point that waits for it
## Wiederholung                  <- after 1 week, 1 month, 3 months (LP-14), the repeat task by id
## Ergebnis schreiben            <- where the result flows back (LP-15)
## Notizen
```

Stage names are fixed (`LP-06`): `orientieren`, `grundlagen`, `vertiefen`, `anwenden`, `festigen`; leave out what you do not need.
Section titles stay German (the engine reads them); frontmatter keys and status values stay English.

## 5. Writing good learning points

Tree syntax (`LP-02`): `- [ ] text {#key}`, children indented by two spaces; marks `[ ]` open, `[x]` learned, `[~]` seen (with
reason), `[-]` not applicable (with reason), `[!]` blocked (with the key it waits for). Markers: `{xp=N}`, `{h=N}`,
`{optional}`, `{machine=private|workstation|wsl}`, `{safety}`, `{check}` (with a `Prüfung:` command line in the note), `{for=t4}`. No `→` in a label (it means "promoted task").
Keep every label on **one line**. A marker on a parent point holds for its whole subtree (`LP-19`): put `{machine=private}` on the
lab group, not on each exercise.

Checklist for **every point**:

- [ ] It is one action you can finish in one sitting (read, write, build, compare, answer).
- [ ] It carries a **key** if anything refers to it.
- [ ] It names the **source or the file** it works on, as a link.
- [ ] It has **XP** if the path counts XP (`xp-missing` hint shows the gaps).

Checklist for **every exercise point** (`LP-21`; labels starting with "Üben:", "Übung:", "Aufgabe:", "Projekt:" or
"Mini-Projekt", the prefixes the engine reads in `lua/tasks_nvim/exercise.lua`):

- [ ] The point is a **title; the task is written out** under it as a quote block of four lines, the format decided on 2026-11-23
  (`tasks-vault/ALL/Lernpunkt-Aufgabenblock-Format-2026-11-23.md`, [ENGINE.md](ENGINE.md) "exercise block"): `> **Aufgabe:**` (what
  exactly is done: place, commands, inputs), `> **Fertig, wenn:**` (how you can tell it worked), `> **Nachweis:**` (what to enter
  when ticking), `> **Ergebnis:**` (left empty, the learner fills it). The labels are read literally: another word (`Erwartet:`)
  is not a part of the block.
- [ ] The proof is named (note, table, protocol, screenshot as an asset) because "done" means proof, not "read" (`LP-04`); `[x]`
  needs a non-empty Ergebnis (`tasks point <id> <key> --result=… --state=learned` writes both; the desktop app and the web variant
  open the block in a float with a result field, the mobile page in a sheet with the same field; in the editor the block is
  the note under the point, and ticking the point off in the learn mode asks for the result, naming the `Nachweis`: the
  answer is written as the `**Ergebnis:**` line in the same step as the state, a cancelled question changes nothing, an
  empty answer is refused; under `{safety}` the reader is asked first whether the text was read).
- [ ] If the text is longer than about 10 lines or needs its own sub-points: **promote** it (`promote <path>#<key>`), the task then holds the steps as checkboxes (`LP-05`).
- [ ] Nothing in the point needs another AI prompt to become doable. A point like "Üben: `ls`, `ls -l`" without steps is a
  description, not a task; that mistake was found in 321 points of earlier paths (`tasks.nvim/uebungspunkte-mit-ausformulierter-aufgabe`).
  `tasks check` lists such points per path as the hint `path-exercise-vague`.
- [ ] A new path, or one made by a generator from an old note, gets its blocks right away. An existing path with
  `path-exercise-vague` gets them **when it is started** (status `doing`), not all paths in advance (decided 2026-11-24).

Checklist for **every step one of the own tools takes over** (`LP-22`), only where it really helps, never a list of tools up front:

- [ ] The tool is named **at the step**, with the exact way: command, menu or key, and what is seen then. Not "use casedesk", but
  "open the log in casedesk-web, `]e` jumps to the first error".
- [ ] The **variant fits the machine**: on the workstation the web variant or Neovim, no native desktop app (`MASCHINE-04`).
- [ ] There is **something to try it on**: a practice file under `assets/`, invented but built like a real one, marked as invented,
  without customer data (`LP-12`), linked in the exercise itself.
- [ ] The steps were **run on that file** before they were written down; a weakness found on the way is a trap in the path and a task.

| The step is | Tool that takes it over |
| --- | --- |
| read a log, find the first error, compare two logs | casedesk-web (log viewer) or `:Case log view`, `:Log view <file>` without a case, `:Case log diff` |
| find a message in one case or in all | `:Case grep`, `:Cases livegrep` |
| know what a message means | the catalogue of known messages (`:Case log catalog`, *Katalog* in casedesk-web) |
| tick points, write a result, repeat questions | tasks-web, tasks-desktop, the mobile page, `tasks learn questions` |

Worked example: `tricentis-vault/Learning/ROADMAP/paths/dex-rdp-call-vorbereitung/` (section "Pflichtstoff 3", four practice logs).

Closing a stage: a point `Ergebnis: …` with the artefact. Closing the path: the self-check, then the write-back list.

## 6. Sources and literature

- Primary source first, with its **version** (`LP-08`); marketing statements are marked and checked against documentation or a trial.
- The sources table has a column **Geprüft**: a date, or "ungeprüft (how you saw it)", or "Login" for internal sources. Never leave it blank.
- **No customer data** in the path or its assets; cases appear by number only (`LP-12`).
- **Books from the stock** (`LP-11`): only chapters that answer a question of the plan.
  - Chapters of a book: `python $REPOS_DIR/Literatur/tools/litindex.py toc <path or name part>` (`--depth 2`, `--printed`).
  - Full-text search over all books: query the chapter index `Literatur/tools/.cache/fts.sqlite` (table `ch`, columns `book`, `chapter`, `path`, `page`) with an FTS5 `MATCH`; rebuild it with `litindex.py catalog`.
  - Link as a relative path from the path file to the PDF in `Literatur`, `Literatur-Security`, `Literatur-Web`, … (the stock is split over several repos; the catalog is `Literatur/Literaturliste.md`).
  - Put books in an `{optional}` group, so they do not count towards "path done".
  - If nothing fits, say so in the text and add the gap to the shopping list (`Literatur/Beschaffungsliste.md`); do not invent a chapter.

## 7. XP, levels, badges (optional)

XP are never computed from a scheme; each point states its own (`LP-18`). A path without levels is complete. If you add them:

- [ ] Thresholds in XP or percent, increasing; the last level is "Pfad fertig".
- [ ] A badge for each level as SVG in `assets/badges/`, referenced as `Badge assets/badges/<name>.svg`.
      `tasks badge-new <area>/<slug>` puts a standard set there (bronze, silber, gold, siegel) and prints the rows for
      `## Level`.
- [ ] A reward text after `Belohnung:`; suggestions only, the user changes them.
- [ ] Total XP is higher than the highest XP threshold (`tasks path` shows it).
- [ ] An AI proposes XP and rewards only on request, with reasons; accepting is by hand.

## What else a path can say

- **Topics:** `topics: [caching, resilienz]` in the frontmatter. The words of a vault stand in `<vault>/topics.json`;
  `check` names an unknown one. `tasks topics` shows paths and gaps per topic, `tasks topics --write=<area>/<project>`
  writes that map into a project.
- **Cover and icon:** `cover:` (a file in the path's `assets/`) and `icon:` in the frontmatter, or `--cover` / `--icon`
  of `path-new`.
- **Hours:** `{h=N}` or `{h=N-M}` is the plan, `{done_h=N}` what it took. With `due:` the programs show the hours a week
  the rest takes. For a fixed rhythm put the hours at the stages, e.g. `- [ ] Stufe 1 · Grundlagen {h=8-10}`, and let
  `tasks path <area>/<slug> --schedule --write` make the table of `## Zeitplan`.
- **Points a command can prove:** mark them `{check}`, give the command in a note line `Prüfung: `…``, and run
  `tasks path <area>/<slug> --verify` (prints the commands), then with `--yes` or `--point=<key>`, and `--write` to tick
  them. Read the commands first: they run with your rights ([COMMANDS.md](COMMANDS.md)).
- **Self check, one question at a time:** `tasks learn questions` lists what is due,
  `tasks learn answer <path> <key> --known|--missed` writes the answer down.
- **Taking the study time out of the vault:** `tasks learn export --to=<folder> --dry-run` first, then without it.

## 8. Check, commit, finish: checklist

- [ ] `tasks path-new … --dry-run` gave `would-create`; after creating, `tasks check <area>` shows no finding of your own.
- [ ] `tasks path <area>/<slug>`: points, XP per stage, "without xp" as intended, optional groups marked.
- [ ] Every relative link opens (check reports `path-link-missing`); external links are marked checked or unchecked.
- [ ] Images only as assets of the path folder, with a description (`LP-16`).
- [ ] No control characters from the editor (search the file once).
- [ ] Follow-up tasks exist (repeat, result artefacts) and are named by id.
- [ ] `status` is right (`doing` only if learning has started).
- [ ] Committed with `tasks commit`; pushed unless the repo forbids it (`tricentis-vault`: commit only).
- [ ] The catalog got your findings.

## 9. Traps seen so far

- `path-new --from` takes badges and images: put them beside the draft (`<folder of the draft>/assets/badges/…`, `assets/…`); the path is written as a folder and the files are copied (an `assets/` folder beside the draft is enough to get the folder form; a plain link into `assets/`, a PDF say, is copied too, other links are not recalculated). A badge that is not there is still refused (`level-badge-missing`).
- `attach` puts files in `assets/`; a badge needs `--kind=badge` to lie in `assets/badges/`.
- Folder form (after `attach`) breaks relative links by one level (`tasks.nvim/folderize-bricht-relative-links`): add one `../`.
- `attach` on your own claimed task needs `--by=<name>`.
- A `→` in a label makes it an "arrow to a promoted task" (`path-bad-arrow`).
- A label that spans two lines tears the point apart; `check` only says "without XP".
- Pipes in code break tables (`table-ragged`): write `\|`.
- `projects --of=<id>` needs `--write=<file>`; a project made without `--template=learning` has no `## Lernpfade` section.
- Never type long text through the shell (backslashes get lost): use the editor tool or a file (`FALLEN-01`).
- Do not trust a search hit: open the page before you mark a source as checked.

## 10. Where you see the result

| Surface | Where |
| --- | --- |
| Editor | `:Tasks path <area>/<slug>`, the dashboard; `tasks learn next` for the next points |
| CLI | `tasks path`, `tasks paths`, `tasks learn next|notes|evidence|history`, `tasks competences` |
| Desktop | tab **Learning plans**: Learning paths, Competence map, Competence catalogue, Learning time, Learning statistics, Badges, Rewards, Evidence, Overview, Next learning step, Notes & sources (an entry shows only where the engine can serve it) |
| Web variant | the same views, `#view=paths`, `#view=pathmap` |
| Mobile page | through the hub of the PC: page **Learn** (figures, next steps), the paths as a tree to tick; an exercise point opens its task, "done when" and proof as a sheet with the result field (`tasks-mobile/docs/USAGE.md`, section 9) |

The apps only show the file; if something looks wrong there, fix the file, not the app.
