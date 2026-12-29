---@module 'tasks_nvim.check'
-- @scans-data: the folders it lists and the paths it names are task vaults, never the files of this plugin
---@brief The rule checker for the task files (concept section 9).
---@description
--- Reads the open tasks, the finished ones in `Backlog/` and the generated
--- indexes of one area or the whole vault and reports what breaks the rules.
--- Same idea as `md_lint.lua`: a finding is `<path>  <code>  <message>`, and any
--- `error` finding makes the run fail.
---
--- Findings (`code`):
---  - `frontmatter-missing`, `frontmatter-invalid`, `title-missing`,
---    `status-missing`, `field-type`: the file cannot be read as a task
---  - `unknown-status`, `unknown-kind`, `unknown-category`, `unknown-severity`,
---    `bad-prio`, `bad-effort`, `bad-date`, `bad-link` (a `links` entry that is no http(s) address),
---    `bad-cloud-ref` (a `cloud_refs` entry that is no `<service>:<path>`),
---    `bad-code` (a `code` place that breaks a rule of `tasks_nvim.code_places`)
---  - `start-after-due`: the `start` date is later than the `due` date
---  - `bad-time`: `remind_at` is not a time of day (`HH:MM`); `remind-at-without-remind` (warning): `remind_at` and no
---    `remind` day; `bad-email`: a `remind_to` entry is no e-mail address (or more than 10); `remind-to-without-remind`
---    (warning)
---  - `ui-tag-without-ux` (warning): an open task with a tag of `M.UI_TAGS` (`ui`, `webui`, ...) and no category
---    `ux` (vault rule R19: the category is the one source for "touches the surface", a tag only says which part)
---  - `unknown-model`, `bad-model` (hints, severity `info`): `model:` of an open task is a word that is no known family
---    (`model.MODELS`; kept as written), or no word at all (the task counts as one without a recommendation)
---  - `outcome-without-reason`, `outcome-on-open-task` (hints, severity `info`): an outcome `seen` / `not-applicable`
---    without `outcome_reason` (open or finished); an outcome on an open task (allowed: a note made in advance)
---  - `code-place-stale` (a hint, severity `info`): a place of `code:` of an open task that the docmap map of its repo
---    (`<repo>/docs/map/module_map.json`) does not name, the node or, with `#<name>`, the function; fail-open: a repo
---    without a map says nothing (`tasks_nvim.code_places`)
---  - `title-near-duplicate` (a hint, severity `info`): two open tasks of one area whose titles (or slugs) share most
---    of their words (`tasks_nvim.near_dup`: measure, threshold, series); on the newer one, naming the older
---  - `summary-missing` (a hint, severity `info`): an open task whose summary is empty (no `summary:`, no line of real
---    text in the body: an image line, a comment, a heading or a checklist is none), so its index cell stays empty
---  - `ui-word-without-ux` (a hint, `result.hints`, severity `info`): a word of `M.UI_WORDS` in the title of an open task
---    that has neither the category `ux` nor a UI tag. Never an error or a warning, not in the contract document;
---    `opts.ui_words = false` switches it off (`setup({ check = { ui_words_off = { "<vault name>" } } })`)
---  - `effort-without-plan` (warning): an open task (not `parked`) bigger than L and in no plan
---  - `empty-template-body` (warning): an open task still holds a template comment of `tasks new`
---    (`model.TEMPLATE_PLACEHOLDERS`) in a section; `M.count_line` counts them per area
---  - `overdue` (warning): an open task (not `parked`) whose `due` date is before today (`opts.today`)
---  - `severity-without-bug-or-security` (warning): `severity` on a task that is
---    neither `kind: bug` nor in the bug/security category
---  - `invalid-waits-for` (error): `waits_for` is not one key (a lower-case word of a-z, 0-9 and -, at most 40
---    characters); `waits-for-without-parked` (warning): `waits_for` on a task that is not `parked`
---  - `slug`: the filename is not a kebab-case slug, or the file is nested
---    anywhere but as `<slug>/<slug>.md` (a folder task)
---  - `slug-conflict`: the same slug exists as a file and as a folder task
---  - `asset-dangling` (warning): a folder task links `assets/<file>` that is not there
---  - `link-missing` (warning): a relative Markdown link of an open task (not in code, not `http(s):`, `mailto:`,
---    `#anchor`; a folder task's `assets/` links are `asset-dangling`'s) leads to no file, with its line;
---    `plan-link-missing`, `project-link-missing`, `meeting-link-missing` (warnings) the same for those files (their
---    cover and icon asset are `cover-missing` / `icon-missing`)
---  - `link-repo-absent` (hint, severity `info`): links of these files and of learning paths (`path-link-missing`) out
---    of the vault into a folder that is not there at all (the first folder outside the vault: a neighbour repo not
---    checked out here) are no warnings; one hint per such folder counts them ("repo ../X is not checked out: n
---    link(s) in m file(s) unchecked"). A folder that is there, missing only the file, stays a warning
---  - `asset-unused` (warning): a folder task has an image in `assets/` that its text never mentions
---  - `bad-icon`, `bad-cover` (errors): `icon` is no emoji, no image below `assets/` and no word of `model.ICON_WORDS`,
---    `cover` no image below `assets/` (task, plan, project, path); `icon-missing`, `cover-missing` (warnings): the
---    asset is not there
---  - `index-stale`: `ROADMAP/TASKS.md` is missing, outdated, or left over
---  - `bad-blocked-by`, `blocked-by-self`, `blocked-by-dangling`: the blocker is
---    malformed, the task itself, or exists nowhere; `blocked-by-done` (warning):
---    the blocker is already finished
---  - `blocked-by-cycle` (error): the hard edges form a circle, the members are named
---  - `doing-while-blocked`, `blocked-without-blocker`, `blocker-freed`, `blocked-by-parked` (warnings): the status
---    runs behind what the blockers say (`tasks_nvim.plan` is the one definition of "blocked"); `blocked-by-parked`
---    not for a task that is `parked` itself
---  - `blocker-late` (hint): an open `blocked_by` or `after` is due after the task begins (its `start`, else its
---    `due`); both ids are named (`tasks_nvim.late`)
---  - `plan-unknown` (error): `plan:` names no plan file; `bad-plan`, `bad-phase` (errors): a malformed `plan:` /
---    `phase:`; `plan-area`, `plan-phase`, `plan-target-unknown` (warnings): outside the plan's areas, a stage the
---    plan does not list, a target that exists nowhere; a broken plan file is reported with its own codes
---    (`plan-bad-status`, `plan-bad-area`, `plan-bad-target`, `plan-bad-gate`, `plan-bad-milestone`, ...)
---  - `touches-unknown` (error): `touches:` of a task or a plan names no plan of the vault (open or finished);
---    `bad-touches` (error): an entry that is no id, or an id named twice (a path or project with the field);
---    `touches-own-plan` (warning): the task's own plan, or the plan itself (`tasks_nvim.touches`)
---  - `release-due` (hint): a finished plan or project whose release tag is not made yet in the local checkout;
---    `release-missing` (warning): an exact tag still missing 7 days after it was finished; a repository without a
---    checkout is `unchecked` and never a finding (`tasks_nvim.release`)
---  - `release-bad` (error): `release:` of a plan or project holds an entry that is no `<repo>@<major|minor|patch|vX.Y.Z>`,
---    a repository twice, or sits in a learning path; `release-unknown-repo` (warning): a repository `commit-links.json`
---    does not list (`tasks_nvim.release`)
---  - `bad-after`, `bad-order`, `after-self`, `after-dangling` (errors): the soft edge `after` and the sort hint `order`
---  - `plan-project-unknown`, `plan-phase-without-project`, `task-plan-and-project`, `project-unknown` (errors): a plan or a
---    task names a project nobody wrote, a plan has a `phase:` but no project, a task has both `plan:` and `project:`;
---    `plan-project-done`, `plan-project-phase`, `project-done`, `project-phase`, `project-area`, `project-gate-soft`,
---    `project-target-unknown` (warnings); a broken project file is reported with its own codes (`project-bad-status`,
---    `project-bad-area`, `project-bad-kind`, `project-nested`, ...)
---  - `project-kind-missing` (info): learning paths name a project that has no plan, open or finished, and does not say
---    `project_kind: learning`: a view cannot tell it from a project of work
---  - `wikilink-dangling`, `wikilink-ambiguous` (errors): a bare `[[slug]]` in `blocked_by`, `after` or `plan` (or
---    in the `target` of a plan file) names no task or plan, or one in several areas (the candidates are named); a wikilink that resolves is checked as its id
---    with the codes above
---  - `bad-value`, `bad-actor`: `value` is not 1..5, `actor` is not cdx, me or pair
---  - `actor-cdx-waits-on-me` (warning): a task written `actor: cdx` waits on an open task that only the human
---    can do (`model.actor` = `me`): the AI queue holds work that cannot start
---  - `actor-missing` (a hint, severity `info`): an open, blocked or decision task with no `actor`; `M.count_line` counts them per area
---  - `effort-missing`, `value-missing` (hints, severity `info`): an open, blocked or decision task with no `effort` /
---    no `value`; counted per area like `actor-missing` (`M.COUNTED_HINTS`). A missing `prio` is never named
---  - `acceptance-all-ticked` (a hint, severity `info`): a task that is neither done nor `parked` whose acceptance
---    section has points and all of them are ticked (`steps.acceptance`)
---  - `done-in-roadmap`: `status: done` in `ROADMAP/tasks/`
---  - `open-in-backlog`: a task file in `Backlog/` whose status is not `done`
---  - `duplicate-id`: an open task and a finished one share an id
---  - `unreadable`, `index-error`: something could not be read at all
---  - `symlink-task` (error): the task file is a symbolic link or a junction; it is not read (the vault must not point outside itself)
---  - a vault in the folder of a sync service (`tasks_nvim.sync_guard`): `sync-conflict` (error): a conflict copy of a
---    file lies in the vault, it is no task; `file-damaged` (error): a file holds NUL bytes, as a half-written one
---    does; `file-online-only` (error): the service holds the task file only online, it is not read; `sync-git`
---    (warning): the Git folder of the vault lies in the folder of a sync service (whole-vault runs only, area `""`)
---  - `frontmatter-warning` (warning): a frontmatter line was kept but not understood
---  - `title-comment` (warning): the title has a trailing YAML comment (` #...`)
---  - notes (`nachschlagewerke/`, `tasks_nvim.notes`): `note-head`, `note-dead-link` (warnings);
---  - `area-groups-invalid` (error): `<vault>/area-groups.json` or one of its groups cannot be used;
---    `area-groups-config` (warning): a group of `setup({ area_groups })` cannot be used;
---    `area-group-shadowed`, `area-group-empty`, `area-group-unknown-member`, `area-group-nested` (warnings): a group
---    named like an area (the area wins), one that matches no area, names an area that is none, or names a group
---    (whole-vault runs only, area `""`)
---  - `checklist-bad-class` (warning): the `class:` of a `_list-*/list.md` is none of public, internal, private
---    (whole-vault runs only)
---  - `commit-links-invalid` (warning): `<vault>/commit-links.json` or one of its entries cannot be used (a commit of
---    a report then stays text; whole-vault runs only, area `""`)
---  - `time-types-invalid`: `<vault>/time-types.json` cannot be used (error: every type of its own then counts nothing), or one of
---    its entries was left out (warning; whole-vault runs only, area `""`)
---  - meetings (`<area>/MEETINGS/`, `tasks_nvim.meetings`): a broken meeting file is reported with its own codes
---    (`meeting-bad-status`, `meeting-bad-date`, `meeting-bad-time`, `meeting-end-and-duration`,
---    `meeting-end-before-start`, `meeting-end-without-time`, `meeting-bad-duration`, `meeting-bad-tz`,
---    `meeting-bad-online`, `meeting-bad-recording`, `meeting-bad-transcript`,
---    `meeting-bad-overlap`, `meeting-bad-task`, `meeting-bad-notify`, `meeting-bad-notify-to`,
---    `meeting-bad-image`, `meeting-bad-cover`, `meeting-bad-icon`, ...); `meeting-id-taken` (error): an open task, plan or project of the
---    area has the same slug; `meeting-task-dangling`, `meeting-image-missing`, `meeting-icon-missing`,
---    `meeting-done-in-future` (warnings): `tasks:` names a task that exists nowhere, `cover:` (or `image:`) or an icon
---    asset names a file that is not there, a meeting is done before its day; `meeting-image-alias`,
---    `meeting-done-without-result`, `meeting-overlap` (hints): `image:` is the old name of `cover:`, done without
---    `## Ergebnis` (allowed), two planned meetings of the area at the same time; a series (`repeat`):
---    `meeting-bad-repeat`, `meeting-bad-repeat-until`, `meeting-bad-except`, `meeting-bad-series` (errors),
---    `meeting-series-missing` (warning: `series:` names no series of the area), `meeting-series-off-day` (hint: the
---    day of an occurrence file is no day of its series any more); `meeting-participant-ambiguous` (hint: the mail
---    address of a participant is held by several contacts, so the name stays text until it links to one)
---  - contacts (`<area>/CONTACTS/`, `tasks_nvim.contacts`): a broken contact file is reported with its own codes
---    (`contact-name-missing`, `contact-bad-email`, `contact-bad-phone`, `contact-bad-tz`, `contact-too-many`);
---    `contact-id-taken` (error): a task (open or finished), plan, project, path or meeting of the area has the same
---    slug. A contact is checked wherever it lies (no check of the place); no message names a mail address or a
---    phone number.
---  - calendar entries (`<area>/TIME/<YYYY-MM-DD>.md` and the study time in `<area>/STUDY/`,
---    `tasks_nvim.time_entries`), all errors: `time-file-name` (the
---    name is no day), `time-date-mismatch`, `time-bad-tz`, `time-bad-line`, `time-bad-time`, `time-bad-type`,
---    `time-bad-attr`, `time-too-long`, `time-too-many`; each line message names its line. `time-unknown-type` and
---    `time-unknown-attr` (warnings): a type word or attribute the engine does not know, kept when the day is written. A broken day is not
---    written by the engine until it is mended (a line it cannot read would be lost). `time-path-dangling` (warning): the learning
---    path an entry names (`path=`) does not exist, open or finished, or the open path has no point of that key; the entry
---    counts as before. `time-open-past` (warning): an
---    open entry (`HH:MM-`, or `-HH:MM` with an open beginning) on a day before today, which counts nothing until it is
---    given the time it lacks. `time-open-tz`
---    (warning): an open entry of today in a day file with a `tz`: it counts up to now on this machine's clock, the
---    zone of the file is not applied.
---  - learning paths (`<area>/ROADMAP/paths/`, `tasks_nvim.paths`): a broken path file with the codes of a plan file
---    as `path-...` (and `path-no-stages`); its plan and stage (`tasks_nvim.path_plan`): `path-bad-plan`,
---    `path-plan-unknown`, `path-phase-unknown`, `path-phase-without-plan` (errors), `path-plan-done` (a hint: the plan was
---    finished before the path); `path-id-taken` (error); `path-reason-missing`, `path-duplicate-key`,
---    `path-bad-key`, `path-bad-mark`, `path-image-outside`, `path-arrow-dangling`, `path-image-missing`, `path-cycle`,
---    `path-bad-xp`, `path-bad-hours`, `path-bad-for`, `path-stray-line` (warnings, the last also for a task's own tree): the tree of
---    `## Lernpunkte` (`path-stray-line`: a line that is no point, no note and not empty); `path-bad-arrow` (a hint): an arrow before a word that
---    looks like an id but is none, read as text; `path-link-missing`
---    (warning): a relative link of the path that leads to no file (as `link-missing`; into a neighbour repo that
---    is not checked out: `link-repo-absent`); `level-bad-line`,
---    `level-bad-mark`, `level-order`, `level-badge-outside`, `level-badge-missing` (warnings): the levels of
---    `## Level`; `level-badge-same` (a hint): levels whose badges are one picture; `xp-missing` (a hint): points
---    without XP in a path with levels
---    `path-unknown-topic` (warning): a `topics:` word of a path that `<vault>/topics.json` does not list;
---    `path-topics-invalid` (error): that file cannot be used.
---  - what learning paths and projects build on (`requires`, `tasks_nvim.requires`): `requires-unknown`,
---    `requires-cycle` (errors); a broken entry or gate is the file's `path-bad-requires`, `path-bad-requires-gate`
---    (`project-...`), a plan file with either field `plan-requires`
---  - competences (`<area>/ROADMAP/competences/`, `tasks_nvim.competences`): a broken file
---    (`competence-unknown-field`, `competence-bad-level`, `competence-bad-target`, `bad-date`, ...; errors);
---    `competence-unknown` (error): a learning path's `competence` names no competence file; a malformed
---    `competence` or `competence_target` is the path's `path-bad-competence`
---  - milestones (`<area>/ROADMAP/milestones/`, `tasks_nvim.milestones`): a broken file (`milestone-bad-status`,
---    `milestone-bad-close`, `milestone-too-many`, `bad-date`, ...); `milestone-include-unknown`,
---    `milestone-include-foreign`, `milestone-bad-include`, `milestone-nested`, `milestone-id-taken` (errors): a member
---    that exists nowhere, one of another vault, a malformed one, another milestone, the id of another file;
---    `milestone-include-overlap`, `milestone-drift`, `milestone-overdue`, `milestone-empty` (warnings): a member in it
---    twice (through a plan or project it names), a status behind its members, a `due` passed, no members
---  - `bad-xp`: the `xp:` of a task is no whole number from 0 to `lernbaum.MAX_XP`
---  - routines (`repeat`): `bad-repeat` (error), `repeat-without-due` (warning; not while it waits for `repeat_after`),
---    `repeat-from-without-repeat`, `repeat-after-without-repeat`, `repeat-step-without-ladder` (warnings);
---    `repeat-after-unknown` (warning: `repeat_after` names nothing that exists), `repeat-after-missed` (warning: what it
---    waits for is finished, the routine has no `due`)
---  - promoted learning points (`tasks_nvim.promote`, warnings): `promote-point-dangling` (a task's `point:` names no
---    open path or task, or no point there whose arrow names the task), `promote-state-drift` (the mark of the point
---    says something else than the task: closed while it is open, `[!]` against an open task or `[ ]` against a
---    blocked one, or not the state of its outcome when finished),
---    `promote-cycle` (the `point:` of tasks lead back to one of them), `task-arrow-dangling` (an arrow in the
---    `## Lernpunkte` of an open learning task names a task that exists nowhere)
---
--- Not its job: fixing anything (`index.write_area` regenerates an index).

local collect = require("lib.nvim.fs.collect_recursive")

local code_places = require("tasks_nvim.code_places")
local contacts = require("tasks_nvim.contacts")
local exercise = require("tasks_nvim.exercise")
local cut = require("tasks_nvim.cut")
local fsio = require("tasks_nvim.fsio")

---Image extensions (as `mutate.attach` links them with `![]()`).
---@type table<string, boolean>
local IMAGE_EXT =
  { png = true, jpg = true, jpeg = true, gif = true, webp = true, svg = true, bmp = true }
local lernbaum = require("tasks_nvim.lernbaum")
local mdlinks = require("tasks_nvim.mdlinks")
local meetings = require("tasks_nvim.meetings")
local model = require("tasks_nvim.model")
local near_dup = require("tasks_nvim.near_dup")
local plan = require("tasks_nvim.plan")
local plans = require("tasks_nvim.plans")
local projects = require("tasks_nvim.projects")
local index = require("tasks_nvim.index")
local scan = require("tasks_nvim.scan")
local staleness = require("tasks_nvim.staleness")
local steps = require("tasks_nvim.steps")
local sync_guard = require("tasks_nvim.sync_guard")
local vault = require("tasks_nvim.vault")
local wikilinks = require("tasks_nvim.wikilinks")

local M = {}

---@class Tasks.CheckOpts
---@field root? string
---@field area? string      # Check one area (blockers are still resolved vault-wide).
---@field areas? string[]   # Check only these areas (the push gate); unlike `area`, the vault-wide checks of the marker, `area-groups.json` and `commit-links.json` still run.
---@field today? string     # `YYYY-MM-DD`: the day `overdue` is judged against (default: today).
---@field ui_words? boolean # `false`: no `ui-word-without-ux` hints (default: on).
---@field repos_dir? string  # Where the checkouts of the repositories a `release:` names live (default `$REPOS_DIR`).
---@field repo_bases? string[]  # Folders that hold the repos by name, for `code-place-stale` (default: as `--stale=refs`).

---@class Tasks.CheckResult
---@field findings Tasks.Finding[]
---@field errors integer
---@field warnings integer  # Findings that are not errors (the info ones among them).
---@field infos integer     # The findings among `warnings` at severity `info` (not the `hints`).
---@field areas integer     # Areas checked.
---@field tasks integer     # Task files read (open and finished).
---@field ok boolean        # No `error` finding.
---@field hints Tasks.Finding[]  # Hints (severity `info`): never fail a run, never counted as a warning.

---@param list Tasks.Finding[]
---@param severity "error"|"warn"|"info"
---@param code string
---@param task Tasks.Task|{ area: string, path: string, id?: string }
---@param message string
local function add(list, severity, code, task, message)
  -- another word would be counted as a warning and printed without its mark
  assert(severity == "error" or severity == "warn" or severity == "info", severity)
  list[#list + 1] = {
    code = code,
    severity = severity,
    area = task.area,
    path = task.path,
    id = task.id,
    message = message,
  }
end

---`icon-missing` / `cover-missing` (warnings): the `icon` (an asset) or the `cover` of a task, plan, project, path or
---meeting names a file below `assets/` that is not there. Only a folder form has a folder for assets, so a plain file
---that names one always misses it. A meeting's codes say `meeting-icon-missing` / `meeting-image-missing`.
---@param findings Tasks.Finding[]
---@param item { area: string, path: string, id?: string, folder?: boolean, icon?: Tasks.Icon, cover?: string }
---@param prefix? string  # `meeting-` for a meeting
local function picture_findings(findings, item, prefix)
  local function present(rel)
    return item.folder == true and fsio.is_file(fsio.dirname(item.path) .. "/" .. rel)
  end
  if item.icon and item.icon.kind == "asset" and not present(item.icon.value) then
    add(
      findings,
      "warn",
      (prefix or "") .. "icon-missing",
      item,
      "icon " .. item.icon.value .. " is not there"
    )
  end
  if item.cover and not present(item.cover) then
    add(
      findings,
      "warn",
      prefix and (prefix .. "image-missing") or "cover-missing",
      item,
      "cover " .. item.cover .. " is not there"
    )
  end
end

---The files of the saved views that are no view (`<area>/ROADMAP/views/*.md`: a field the engine does not have, no
---frontmatter, a link, a folder that leads out of the vault): a warning each, with the file and the reason. A view is no
---task: a broken one does not fail the run (the document `tasks.views` names it as a problem as well).
---@param findings Tasks.Finding[]
---@param root string
---@param names string[]  # the areas checked
local function view_findings(findings, root, names)
  local checked = {}
  for _, n in ipairs(names) do
    checked[n] = true
  end
  local _, problems = require("tasks_nvim.views").all(root)
  for _, p in ipairs(problems) do
    local area = p.id:match("^([^/]+)/")
    if area and checked[area] then
      add(
        findings,
        "warn",
        "view-invalid",
        { area = area, path = root .. "/" .. p.file },
        "not a view: " .. p.message
      )
    end
  end
end

---The repositories a plan or project names in `release:` that `commit-links.json` does not list: `release-unknown-repo`
---(a warning: the repository may simply not be on GitHub yet). Without a usable file nothing can be said, so nothing is.
---@param findings Tasks.Finding[]
---@param file Tasks.PlanFile
---@param repos table<string, any>|nil  # `commit_links.load`, nil when the file cannot be used
local function release_findings(findings, file, repos)
  if not repos or not file.release then
    return
  end
  for _, e in ipairs(require("tasks_nvim.release").unknown_repos(file.release, repos)) do
    add(
      findings,
      "warn",
      "release-unknown-repo",
      file,
      ("release %s@%s: %s is not listed in commit-links.json"):format(e.repo, e.want, e.repo)
    )
  end
end

---The release a finished plan or project is due for, looked up in the tags of the local checkouts (`release-due`, a
---hint; `release-missing`, a warning for an exact tag still missing 7 days after it was finished). A repository without
---a checkout is `unchecked` and says nothing. Without a plan or project that names a release no git call is made.
---@param findings Tasks.Finding[]
---@param hints Tasks.Finding[]
---@param root string
---@param names string[]
---@param today string
---@param repos_dir? string
local function release_state_findings(findings, hints, root, names, today, repos_dir)
  local release = require("tasks_nvim.release")
  local checked = {}
  for _, n in ipairs(names) do
    checked[n] = true
  end
  local sources = vim.tbl_filter(function(src)
    return src.finished and checked[src.area]
  end, release.sources({ root = root }))
  if #sources == 0 then
    return
  end
  local dir = repos_dir or vim.env.REPOS_DIR
  for _, st in ipairs(release.states(sources, release.tag_reader(release.checkout_of(dir)))) do
    local item = { id = st.id, area = st.area, path = nil }
    for _, src in ipairs(sources) do
      if src.id == st.id then
        item.path = src.path
      end
    end
    if st.state == "due" then
      local what = ("%s %s: %s is finished, the tag %s is not made yet"):format(
        st.kind,
        st.id,
        st.id,
        st.suggest or st.want
      )
      if st.want:sub(1, 1) == "v" and release.overdue(st.since, today) then
        add(findings, "warn", "release-missing", item, what .. " (" .. st.repo .. ")")
      else
        hints[#hints + 1] = {
          code = "release-due",
          severity = "info",
          area = st.area,
          path = item.path,
          id = st.id,
          message = what .. " (" .. st.repo .. ")",
        }
      end
    end
  end
end

---The repositories on GitHub (`<vault>/commit-links.json`): a file that cannot be used, or an entry of it, is a warning
---(a commit of a report then stays text, nothing else changes). Only on a run over the whole vault (area `""`).
---@param findings Tasks.Finding[]
---@param root string
local function commit_link_findings(findings, root)
  local commit_links = require("tasks_nvim.commit_links")
  local _, notes = commit_links.load(root)
  for _, note in ipairs(notes) do
    add(
      findings,
      "warn",
      "commit-links-invalid",
      { area = "", path = commit_links.path(root) },
      note
    )
  end
end

---The types file of the calendar entries (`<vault>/time-types.json`, `tasks_nvim.time_types`): a file that cannot be used
---is an error (every entry of an own type counts nothing then), an entry of it that was left out a warning. Only on a run
---over the whole vault: the file belongs to no area.
---@param findings Tasks.Finding[]
---@param root string
local function time_types_findings(findings, root)
  local time_types = require("tasks_nvim.time_types")
  local own = time_types.load(root)
  local at = { area = "", path = time_types.path(root) }
  if own.err then
    add(findings, "error", "time-types-invalid", at, own.err)
  end
  for _, note in ipairs(own.notes) do
    add(findings, "warn", "time-types-invalid", at, note)
  end
end

---The class of a checklist (`class:` of its `list.md`): a value that is none of `public`, `internal`, `private` is a warning
---(a missing key is `internal` and fine). Only on a run over the whole vault: a list belongs to no area.
---@param findings Tasks.Finding[]
---@param root string
local function checklist_class_findings(findings, root)
  local checklist = require("tasks_nvim.checklist")
  local known = {}
  for _, c in ipairs(checklist.CLASSES) do
    known[c] = true
  end
  for _, l in ipairs(checklist.lists(root)) do
    if l.class_set and not known[l.class] then
      add(
        findings,
        "warn",
        "checklist-bad-class",
        { area = "", path = l.path },
        ("checklist %s: class '%s' is none of %s"):format(
          l.id,
          cut(fsio.clean(l.class), 40),
          table.concat(checklist.CLASSES, ", ")
        )
      )
    end
  end
end

---The area groups (`<vault>/area-groups.json`): a file or definition that cannot be used is an error, a group that
---misses its point (shadowed by an area, empty, naming an area or group that is none) a warning. Only on a run over the
---whole vault: the file belongs to no area (the findings carry the area `""`).
---@param findings Tasks.Finding[]
---@param root string
local function area_group_findings(findings, root)
  -- the word list of the topic map: unreadable, every `topics:` of a path would pass unchecked
  local _, topics_err = require("tasks_nvim.topics").words(root)
  if topics_err then
    add(
      findings,
      "error",
      "path-topics-invalid",
      { area = "", path = root .. "/topics.json" },
      topics_err
    )
  end
  local area_groups = require("tasks_nvim.area_groups")
  local at = { area = "", path = area_groups.path(root) }
  local groups = area_groups.all(root)
  local problems = area_groups.problems(root)
  for _, note in ipairs(problems.file) do
    add(findings, "error", "area-groups-invalid", at, note)
  end
  -- a rejected group of setup(): the file is fine, Neovim's config is not (and the CLI never sees it)
  for _, note in ipairs(problems.config) do
    add(findings, "warn", "area-groups-config", at, note)
  end
  local is_area = {}
  for _, n in ipairs(vault.area_names(root)) do
    is_area[n] = true
  end
  local is_group = {}
  for _, g in ipairs(groups) do
    is_group[g.name] = true
  end
  for _, g in ipairs(groups) do
    if g.shadowed then
      add(
        findings,
        "warn",
        "area-group-shadowed",
        at,
        ("area group '%s' has the name of an area; the area wins"):format(g.name)
      )
    else
      for _, name in ipairs(g.include) do
        if not name:find("[%*%?]") and not is_area[name] then
          if is_group[name] then
            add(
              findings,
              "warn",
              "area-group-nested",
              at,
              ("area group '%s' names the group '%s': groups do not nest"):format(g.name, name)
            )
          else
            add(
              findings,
              "warn",
              "area-group-unknown-member",
              at,
              ("area group '%s' names '%s', which is no area of the vault"):format(g.name, name)
            )
          end
        end
      end
      if #g.members == 0 then
        add(
          findings,
          "warn",
          "area-group-empty",
          at,
          ("area group '%s' matches no area"):format(g.name)
        )
      end
    end
  end
end

---@param a Tasks.Finding
---@param b Tasks.Finding
---@return boolean
local function finding_less(a, b)
  if a.area ~= b.area then
    return a.area < b.area
  end
  if a.path ~= b.path then
    return a.path < b.path
  end
  if a.code ~= b.code then
    return a.code < b.code
  end
  return a.message < b.message
end

---The fields a task that waits for its turn should carry; each one missing is a hint `<key>-missing`.
---@type { key: "actor"|"effort"|"value", message: string }[]
local CLASSIFYING = {
  {
    key = "actor",
    message = "no `actor` (cdx, me or pair): set it so the task reaches the right queue",
  },
  {
    key = "effort",
    message = "no `effort` (XS, S, M, L, XL or days): set it, an estimate will do",
  },
  { key = "value", message = "no `value` (1..5): set it, an estimate will do" },
}

---The hints that can be hundreds: `tasks check`, `tasks ci` and `:Tasks index --check` add one line with the count per
---area for each (`M.count_line`); the latter two show only that line.
M.COUNTED_HINTS = { "actor-missing", "effort-missing", "value-missing" }

---The tags that say "a part of the surface" (rule R19); the category `ux` is what says "touches the surface".
---@type string[]
M.UI_TAGS = { "ui", "ui-kit", "webui", "page", "overlays", "dashboard" }

---Words in a title that hint at the surface. `suffix`: a German noun that also counts at the end of a compound
---(`Hauptfenster`, `Detailansicht`) and with a plural ending; otherwise the word counts alone or with `plural`.
---`window` has no plural on purpose: `Windows` is mostly the system.
---@type { word: string, suffix?: boolean, plural?: string }[]
M.UI_WORDS = {
  { word = "fenster", suffix = true },
  { word = "knopf", suffix = true },
  { word = "button", plural = "buttons" },
  { word = "dialog", suffix = true },
  { word = "ansicht", suffix = true },
  { word = "oberfläche", suffix = true },
  { word = "ui" },
  { word = "view", plural = "views" },
  { word = "window" },
}

---German plural and case endings a `suffix` word may carry.
local SUFFIX_ENDINGS = { "", "e", "en", "n", "s", "es" }

---The first UI word in a title, `nil` when there is none.
---@param title string
---@return string|nil
function M.ui_word(title)
  for token in tostring(title):lower():gmatch("[%w\128-\255]+") do
    for _, w in ipairs(M.UI_WORDS) do
      if token == w.word or (w.plural and token == w.plural) then
        return w.word
      end
      if w.suffix then
        for _, ending in ipairs(SUFFIX_ENDINGS) do
          local whole = w.word .. ending
          if #token >= #whole and token:sub(-#whole) == whole then
            return w.word
          end
        end
      end
    end
  end
  return nil
end

---The hints about `model:` of one open task: never a warning, the field is only a recommendation.
---@param hints Tasks.Finding[]
---@param t Tasks.Task
local function model_findings(hints, t)
  local function hint(code, message)
    hints[#hints + 1] =
      { code = code, severity = "info", area = t.area, path = t.path, id = t.id, message = message }
  end
  if t.model_problem then
    hint("bad-model", t.model_problem)
  elseif t.model and not model.is_known_model(t.model) then
    hint(
      "unknown-model",
      ("model '%s' is none of the known families (%s); it is kept as written"):format(
        t.model,
        table.concat(model.MODELS, ", ")
      )
    )
  end
end

---The outcome hints of one task (open or finished): never a warning, an outcome is a note, not a defect.
---@param hints Tasks.Finding[]
---@param t Tasks.Task
---@param open boolean
local function outcome_findings(hints, t, open)
  if not t.outcome then
    return
  end
  local function hint(code, message)
    hints[#hints + 1] =
      { code = code, severity = "info", area = t.area, path = t.path, id = t.id, message = message }
  end
  local reason = t.outcome_reason and vim.trim(t.outcome_reason) or ""
  if model.OUTCOME_NEEDS_REASON[t.outcome] and reason == "" then
    hint(
      "outcome-without-reason",
      ("outcome %s without outcome_reason: say why it ends without being done"):format(t.outcome)
    )
  end
  if open then
    hint(
      "outcome-on-open-task",
      ("outcome %s on an open task: tasks done writes it when the task is finished"):format(
        t.outcome
      )
    )
  end
end

---Rule R19 on one open task: a UI tag without the category `ux` is a warning, a UI word in the title of a task with
---neither is a hint.
---@param findings Tasks.Finding[]
---@param hints Tasks.Finding[]
---@param t Tasks.Task
---@param words boolean
local function ui_findings(findings, hints, t, words)
  if t.status == "done" or vim.tbl_contains(t.category or {}, "ux") then
    return
  end
  local tags = {}
  for _, tag in ipairs(t.tags or {}) do
    -- a tag written by hand may be `UI`: the rule is about the word, not its case
    if vim.tbl_contains(M.UI_TAGS, tag:lower()) then
      tags[#tags + 1] = tag
    end
  end
  if #tags > 0 then
    add(
      findings,
      "warn",
      "ui-tag-without-ux",
      t,
      ("tag %s without category ux (the category says the task touches the surface)"):format(
        table.concat(tags, ", ")
      )
    )
    return
  end
  local word = words and M.ui_word(t.title or "")
  if word then
    hints[#hints + 1] = {
      code = "ui-word-without-ux",
      severity = "info",
      area = t.area,
      path = t.path,
      id = t.id,
      message = ("the title says '%s': category ux if it touches the surface"):format(word),
    }
  end
end

---Whether the file a link target names exists below `dir`. A target is a URL
---part: `assets/two%20words.png` is the file `two words.png`.
---`M.asset_file` names the file (relative to `dir`, as written or decoded) that is there.
---@param dir string
---@param target string
---@return boolean
local function asset_exists(dir, target)
  return M.asset_file(dir, target) ~= nil
end

---The path below `dir` of the file a link target names (`target` itself, or its percent-decoded form), or `nil`.
---A link that climbs out of the folder (`assets/../../x`, also percent-encoded) names no asset: it is `nil` without
---asking the file system, so a hand-edited body cannot use the check to probe which files exist elsewhere.
---@param dir string
---@param target string
---@return string|nil rel
function M.asset_file(dir, target)
  local decoded = target:gsub("%%(%x%x)", function(hex)
    return string.char(tonumber(hex, 16))
  end)
  if target:find("..", 1, true) or decoded:find("..", 1, true) then
    return nil
  end
  if fsio.is_file(dir .. "/" .. target) then
    return target
  end
  if decoded ~= target and fsio.is_file(dir .. "/" .. decoded) then
    return decoded
  end
  return nil
end

---Relative `assets/...` links of a folder task's body that point at no file.
---@param task Tasks.Task
---@return string[] missing
local function dangling_assets(task)
  local text = fsio.read(task.path)
  if not text then
    return {}
  end
  local dir = fsio.dirname(task.path)
  local missing, seen = {}, {}
  -- `](assets/<name>)`: one linear pass. The gmatch pattern `%]%((assets/[^)%s]+)%)` is quadratic on a body that repeats
  -- `](assets/` without a closing bracket (every start scans to the end of the file and backtracks).
  local pos = 1
  while true do
    local s, e = text:find("](assets/", pos, true)
    if not s then
      break
    end
    local stop = text:find("[)%s]", e + 1)
    if not stop then
      break
    end
    if stop > e + 1 and text:sub(stop, stop) == ")" then
      local target = text:sub(s + 2, stop - 1)
      if not seen[target] then
        seen[target] = true
        if not asset_exists(dir, target) then
          missing[#missing + 1] = target
        end
      end
    end
    pos = math.max(stop, e + 1)
  end
  return missing
end

---The links of one run that lead into a folder outside the vault which is not there at all (a neighbour repo that is
---not checked out on this machine), per folder: `link_findings` counts them, `repo_hints` turns them into one hint
---per folder.
---@class Tasks.AbsentRepos
---@field root string
---@field there table<string, boolean>  # Folder on this machine -> whether it exists (one stat per folder).
---@field by table<string, { links: integer, files: table<string, boolean>, first: { area: string, path: string, id?: string }, line: integer }>

---@param root string  # The vault.
---@return Tasks.AbsentRepos
local function absent_repos(root)
  return { root = root, there = {}, by = {} }
end

---`link-repo-absent` (hint, severity `info`): per folder of `repos`, "repo ../X is not checked out: n link(s) in m
---file(s) unchecked (line N: the first in this file)", on the first file (by path) that links into it. The folder is
---named as seen from the vault, never as a path of this machine.
---@param hints Tasks.Finding[]
---@param repos Tasks.AbsentRepos
local function repo_hints(hints, repos)
  local labels = vim.tbl_keys(repos.by)
  table.sort(labels)
  for _, label in ipairs(labels) do
    local r = repos.by[label]
    hints[#hints + 1] = {
      code = "link-repo-absent",
      severity = "info",
      area = r.first.area,
      path = r.first.path,
      id = r.first.id,
      message = ("repo %s is not checked out: %d link(s) in %d file(s) unchecked (line %d: the first in this file)"):format(
        label,
        r.links,
        vim.tbl_count(r.files),
        r.line
      ),
    }
  end
end

---`link-missing` / `path-link-missing` (warnings): a relative Markdown link of the file (`tasks_nvim.mdlinks`: not in
---code, not `http(s):`, `mailto:` or `#anchor`) whose file is not there, with its line. `skip` leaves out the links
---another finding already covers (`asset-dangling`, `path-image-missing`, `level-badge-missing`). With `repos`, a link
---out of the vault into a folder that is not there at all (the first folder outside the vault it names: a neighbour
---repo that is not checked out) is no warning; it is counted there for one hint per folder (`repo_hints`). A link into
---a folder that is there, to a file that is not, stays a warning.
---@param findings Tasks.Finding[]
---@param item { area: string, path: string, id?: string }
---@param code string
---@param skip? fun(link: Tasks.MdLink): boolean
---@param text? string  # The file's text when it is not on disk yet (a draft); its links are judged from `item.path`.
---@param repos? Tasks.AbsentRepos
local function link_findings(findings, item, code, skip, text, repos)
  text = text or fsio.read(item.path)
  if not text then
    return
  end
  local dir = fsio.dirname(item.path)
  for _, l in ipairs(mdlinks.missing(text, dir, skip)) do
    local folder, label
    if repos then
      local path = mdlinks.resolve(dir, l.target)
      folder, label = mdlinks.outside_folder(repos.root, path or "")
      if folder and repos.there[folder] == nil then
        repos.there[folder] = fsio.stat(folder) ~= nil
      end
    end
    if folder and label and not repos.there[folder] then
      local r = repos.by[label]
      if not r then
        r = { links = 0, files = {}, first = item, line = l.line }
        repos.by[label] = r
      end
      r.links = r.links + 1
      r.files[item.path] = true
      if item.path < r.first.path or (item.path == r.first.path and l.line < r.line) then
        r.first, r.line = item, l.line
      end
    else
      add(
        findings,
        "warn",
        code,
        item,
        ("line %d: the link %s leads to nothing"):format(l.line, l.target)
      )
    end
  end
end

---`plan-link-missing`, `project-link-missing`, `meeting-link-missing` (warnings): a dead relative link of a plan, project
---or meeting file, as `link-missing`; its `cover` and its `icon` asset are `picture_findings`' already.
---@param findings Tasks.Finding[]
---@param item { area: string, path: string, id?: string, icon?: Tasks.Icon, cover?: string }
---@param code string
---@param repos? Tasks.AbsentRepos
---@param skip_targets? table<string, boolean>  # Targets that are no file (the contact a participant's name links to).
local function file_link_findings(findings, item, code, repos, skip_targets)
  local icon = item.icon and item.icon.kind == "asset" and item.icon.value or nil
  link_findings(findings, item, code, function(l)
    return l.target == item.cover or l.target == icon or (skip_targets or {})[l.target] == true
  end, nil, repos)
end

---Images in a folder task's `assets/`, and in the folders of the kinds below it (`assets/images/`,
---`assets/screenshots/`, `assets/videos/`: where `attach` puts an asset with a kind), that the task's text does not
---mention as `assets/<name>` (a percent-encoded link counts). A name below a kind's folder is `<folder>/<name>`.
---@param task Tasks.Task
---@return string[] names
local function unused_assets(task)
  local text = fsio.read(task.path)
  if not text then
    return {}
  end
  local decoded = text:gsub("%%(%x%x)", function(hex)
    return string.char(tonumber(hex, 16))
  end)
  local unused = {}
  local subs = { "" }
  for _, sub in pairs(require("tasks_nvim.mutate").ASSET_KIND_DIRS) do
    subs[#subs + 1] = sub .. "/"
  end
  for _, sub in ipairs(subs) do
    local handle = vim.uv.fs_scandir(fsio.dirname(task.path) .. "/assets/" .. sub)
    while handle do
      local name, kind = vim.uv.fs_scandir_next(handle)
      if not name then
        break
      end
      local ext = name:match("%.([%w]+)$")
      if kind ~= "directory" and ext and IMAGE_EXT[ext:lower()] then
        local needle = "assets/" .. sub .. name
        if not text:find(needle, 1, true) and not decoded:find(needle, 1, true) then
          unused[#unused + 1] = sub .. name
        end
      end
    end
  end
  table.sort(unused)
  return unused
end

---What the blocker graph says (`tasks_nvim.plan`), over every open task of the vault, reported for the checked
---areas: a cycle is an error, a status that runs behind the blockers is a warning (a status may trail the facts for a
---moment, a cycle may not).
---@param findings Tasks.Finding[]
---@param open_ids table<string, Tasks.Task>
---@param names string[]  The areas being checked.
---@param scan_opts { root: string }
---@param is_finished fun(id: string): boolean
local function plan_findings(findings, open_ids, names, scan_opts, is_finished)
  local checked = {}
  for _, n in ipairs(names) do
    checked[n] = true
  end
  local all = {}
  for _, t in pairs(open_ids) do
    all[#all + 1] = t
  end
  local blockers =
    plan.index(all, is_finished, plans.all(scan_opts) or {}, projects.all(scan_opts) or {})
  local built = plan.build(all, blockers)
  local claims = require("tasks_nvim.claims")
  local held = claims.valid(scan_opts.root)

  for _, members in ipairs(built.cycles) do
    -- one finding per cycle, on its first member in a checked area; a task that blocks only itself is
    -- `blocked-by-self` already
    for _, id in ipairs(#members > 1 and members or {}) do
      local t = open_ids[id]
      if t and checked[t.area] then
        add(
          findings,
          "error",
          "blocked-by-cycle",
          t,
          "blocked_by forms a cycle: " .. table.concat(members, " -> ")
        )
        break
      end
    end
  end
  for id, node in pairs(built.nodes) do
    local t = node.task
    if checked[t.area] then
      local waits = {}
      for _, b in ipairs(node.open_blockers) do
        if open_ids[b] then
          waits[#waits + 1] = b
        end
      end
      -- a claim is the sign that somebody works on it (`claim` writes no status): it counts as `doing` here
      local claim = held[id]
      if claims.shown_status(t.status, claim) == "doing" and #waits > 0 then
        add(
          findings,
          "warn",
          "doing-while-blocked",
          t,
          (t.status == "doing" and "status is doing" or ("claimed by %s"):format(claim.by))
            .. " but "
            .. table.concat(waits, ", ")
            .. " is still open"
        )
      elseif t.status == "blocked" and #(t.blocked_by or {}) == 0 and #node.open_blockers == 0 then
        -- no `blocked_by` AND no plan gate holding it (a `gate: hard` stage is a blocker of the engine's own)
        add(
          findings,
          "warn",
          "blocked-without-blocker",
          t,
          "status is blocked but blocked_by names nothing"
        )
      elseif t.status == "blocked" and #node.open_blockers == 0 and not node.in_cycle then
        add(
          findings,
          "warn",
          "blocker-freed",
          t,
          "status is blocked but every blocker is finished (set it to open)"
        )
      end
      for _, w in ipairs(built.warnings) do
        if w.code == "blocked-by-parked" and w.id == id then
          add(findings, "warn", "blocked-by-parked", t, w.msg)
        end
      end
    end
  end
end

---The message of a bare `[[slug]]` reference that names no id or several (a task's or a plan file's).
---@param p Tasks.LinkProblem
---@return string
local function link_problem_message(p)
  if #p.candidates == 0 then
    return ("%s %s names no task or plan"):format(p.field, p.raw)
  end
  return ("%s %s names several tasks, write one of them: %s"):format(
    p.field,
    p.raw,
    table.concat(p.candidates, ", ")
  )
end

---Plan files and the tasks that name them (`plan:`, `phase:`), reported for the checked areas. A task that names a
---plan nobody wrote is an error (a typo); a task outside the plan's `areas`, a stage the plan does not list and a
---target that exists nowhere are warnings.
---@param findings Tasks.Finding[]
---@param open_ids table<string, Tasks.Task>
---@param names string[]
---@param scan_opts { root: string }
---@param is_finished fun(id: string): boolean
---@param repos? Tasks.AbsentRepos
local function plan_file_findings(findings, open_ids, names, scan_opts, is_finished, repos)
  local checked = {}
  for _, n in ipairs(names) do
    checked[n] = true
  end
  local files = plans.all(scan_opts) or {}
  local by_id = {}
  for _, file in ipairs(files) do
    by_id[file.id] = file
    if checked[file.area] then
      for i, msg in ipairs(file.errors) do
        add(findings, "error", file.error_codes[i] or "frontmatter-invalid", file, msg)
      end
      picture_findings(findings, file)
      file_link_findings(findings, file, "plan-link-missing", repos)
      for _, p in ipairs(file.link_problems or {}) do
        add(findings, "error", p.code, file, link_problem_message(p))
      end
      if file.target and not open_ids[file.target] and not is_finished(file.target) then
        add(
          findings,
          "warn",
          "plan-target-unknown",
          file,
          "target " .. file.target .. " does not exist"
        )
      end
    end
  end
  -- a finished plan only: a finished task, project or path shares the Backlog but is no plan
  local finished_plan = require("tasks_nvim.touches").finished_plan_lookup(scan_opts.root)
  for _, t in pairs(open_ids) do
    if checked[t.area] and t.plan then
      local file = by_id[t.plan]
      if not file then
        if not finished_plan(t.plan) then
          add(
            findings,
            "error",
            "plan-unknown",
            t,
            "plan " .. t.plan .. " is no plan file (ROADMAP/plans/<slug>.md)"
          )
        end
      else
        if #file.areas > 0 and not vim.tbl_contains(file.areas, t.area) then
          add(
            findings,
            "warn",
            "plan-area",
            t,
            ("the plan %s does not list the area %s"):format(t.plan, t.area)
          )
        end
        if
          t.phase
          and #file.phase_order > 0
          and not vim.tbl_contains(file.phase_order, t.phase)
        then
          add(
            findings,
            "warn",
            "plan-phase",
            t,
            ("phase '%s' is not in the phase_order of %s"):format(t.phase, t.plan)
          )
        end
      end
    end
  end
  -- the plans a task or a plan plays into (`touches`): a plan of the vault, open or finished, not the own one, each once
  local touches = require("tasks_nvim.touches")
  local function is_plan(id)
    return by_id[id] ~= nil or finished_plan(id)
  end
  local function touches_of(item, own, self)
    for _, p in ipairs(touches.problems(item.touches, own, is_plan, self)) do
      add(findings, p.level, p.code, item, p.message)
    end
  end
  for _, t in pairs(open_ids) do
    if checked[t.area] and t.touches then
      touches_of(t, t.plan)
    end
  end
  local link_repos, _, links_ok = require("tasks_nvim.commit_links").load(scan_opts.root)
  for _, file in ipairs(files) do
    if checked[file.area] and file.touches then
      touches_of(file, file.id, true)
    end
    if checked[file.area] then
      release_findings(findings, file, links_ok and link_repos or nil)
    end
  end
  -- a plan that is being worked on (`doing`) with no open task left does not finish by itself (its last task was
  -- moved away, or finished before the plan named it): say how to finish it. A plan in `planning` may be new, a parked
  -- one waits on purpose.
  local has_open = {}
  for _, t in pairs(open_ids) do
    if t.plan then
      has_open[t.plan] = true
    end
  end
  for _, file in ipairs(files) do
    if checked[file.area] and file.status == "doing" and not has_open[file.id] then
      add(
        findings,
        "warn",
        "plan-no-open-task",
        file,
        ("no open task left in the plan: finish it by hand (plan-close %s), or give it tasks"):format(
          file.id
        )
      )
    end
  end
end

---The findings of the meeting files of the areas checked: a broken file with its own codes, an id another file of the
---area has, a task that exists nowhere, an image that is not there, a meeting done before its day (warnings), and as
---hints a meeting done without a result (allowed: decision F4) and two planned meetings of the area at the same time.
---@param findings Tasks.Finding[]
---@param hints Tasks.Finding[]
---@param open_ids table<string, Tasks.Task>
---@param names string[]
---@param scan_opts table
---@param is_finished fun(id: string): boolean
---@param today string
---@param repos? Tasks.AbsentRepos
local function meeting_findings(
  findings,
  hints,
  open_ids,
  names,
  scan_opts,
  is_finished,
  today,
  repos
)
  local function hint(code, m, message)
    hints[#hints + 1] =
      { code = code, severity = "info", area = m.area, path = m.path, id = m.id, message = message }
  end
  ---@type Tasks.ContactIndex|nil
  local contact_idx
  for _, name in ipairs(names) do
    local list, errs = meetings.area(name, scan_opts)
    for _, e in ipairs(type(errs) == "table" and errs or {}) do
      add(
        findings,
        "error",
        "unreadable",
        { area = name, path = vault.meetings_dir(scan_opts.root, name) },
        e
      )
    end
    local timed = {}
    local by_id = {}
    for _, m in ipairs(list or {}) do
      by_id[m.id] = m
    end
    contact_idx = contact_idx or contacts.index((contacts.all(scan_opts)) or {})
    for _, m in ipairs(list or {}) do
      for i, msg in ipairs(m.errors) do
        add(findings, "error", m.error_codes[i] or "frontmatter-invalid", m, msg)
      end
      -- an occurrence with a file: its series is there and still a series, and its day is still one of the series
      if m.series and m.occurrence then
        local series = by_id[m.series]
        if not series or not series.repeat_every then
          add(
            findings,
            "warn",
            "meeting-series-missing",
            m,
            "series: " .. m.series .. " is no series of the area (no meeting with repeat)"
          )
        elseif series.valid and not meetings.is_occurrence_day(series, m.occurrence) then
          hint(
            "meeting-series-off-day",
            m,
            ("%s is no day of the series %s any more (repeat, repeat_until or except changed)"):format(
              m.occurrence,
              m.series
            )
          )
        end
      end
      -- ids are global: a finished task of the same id counts as much as an open one
      if
        open_ids[m.id]
        or is_finished(m.id)
        or (plans.find(m.id, scan_opts))
        or (projects.find(m.id, scan_opts))
      then
        add(
          findings,
          "error",
          "meeting-id-taken",
          m,
          "a task (open or finished), plan or project of the area has the same id: " .. m.id
        )
      end
      for _, id in ipairs(m.tasks) do
        if not open_ids[id] and not is_finished(id) then
          add(findings, "warn", "meeting-task-dangling", m, "tasks: " .. id .. " does not exist")
        end
      end
      picture_findings(findings, m, "meeting-")
      -- a participant's name that links to a contact is a contact id, not a file; and an address several contacts hold
      -- names no one (the participant stays text)
      local contact_links = {}
      for _, p in ipairs(m.participants) do
        if p.link and contact_idx.by_id[p.link] then
          contact_links[p.link] = true
        end
        local _, candidates = contacts.resolve(p, contact_idx)
        if candidates then
          hint(
            "meeting-participant-ambiguous",
            m,
            ("participant %d: more than one contact has the address (%s); link the name to one"):format(
              p.n,
              table.concat(candidates, ", ")
            )
          )
        end
      end
      file_link_findings(findings, m, "meeting-link-missing", repos, contact_links)
      if m.image_alias then
        hint(
          "meeting-image-alias",
          m,
          "image: is the old name of cover: (both are read; write cover:)"
        )
      end
      if m.status == "done" and m.date and m.date > today then
        add(
          findings,
          "warn",
          "meeting-done-in-future",
          m,
          ("done, but the meeting is on %s, after today (%s)"):format(m.date, today)
        )
      end
      if m.status == "done" and not m.has_result then
        hint("meeting-done-without-result", m, "done without a result (## Ergebnis is empty)")
      end
      -- a series is the template of its occurrences, not a meeting at its first day
      if m.status == "planned" and m.time and m.start and m.ends and not m.repeat_every then
        timed[#timed + 1] = m
      end
    end
    table.sort(timed, meetings.less)
    for i, a in ipairs(timed) do
      for j = i + 1, #timed do
        local b = timed[j]
        if b.start >= a.ends then
          break
        end
        -- `overlap: ok` lets a meeting share its time; two zones are no comparison here (the engine reckons no
        -- zones, decision F5: the clients do)
        if not (a.overlap_ok or b.overlap_ok) and (a.tz or "") == (b.tz or "") then
          hint("meeting-overlap", b, ("at the same time as %s (%s)"):format(a.id, a.start))
        end
      end
    end
  end
end

---The findings of the contact files of the areas checked: a broken file with its own codes and an id another file of the
---area has. No message names a mail address or a phone number (`contacts.scrub`).
---@param findings Tasks.Finding[]
---@param open_ids table<string, Tasks.Task>
---@param names string[]
---@param scan_opts table
---@param is_finished fun(id: string): boolean
local function contact_findings(findings, open_ids, names, scan_opts, is_finished)
  local root = scan_opts.root
  for _, name in ipairs(names) do
    local list, errs = contacts.area(name, scan_opts)
    for _, e in ipairs(type(errs) == "table" and errs or {}) do
      add(
        findings,
        "error",
        "unreadable",
        { area = name, path = vault.contacts_dir(root, name) },
        contacts.scrub(e)
      )
    end
    for _, c in ipairs(list or {}) do
      for i, msg in ipairs(c.errors) do
        add(findings, "error", c.error_codes[i] or "frontmatter-invalid", c, msg)
      end
      -- ids are global: a finished task of the same id counts as much as an open one
      local clash = open_ids[c.id] ~= nil or is_finished(c.id)
      for _, kind in ipairs({ "plan", "project", "path" }) do
        clash = clash or vault.resolve_plan(root, kind, c.area, c.slug) ~= nil
      end
      clash = clash or vault.resolve_meeting(root, c.area, c.slug) ~= nil
      if clash then
        add(
          findings,
          "error",
          "contact-id-taken",
          c,
          "a task (open or finished), plan, project, path or meeting of the area has the same id: "
            .. c.id
        )
      end
    end
  end
end

---Tells why the learning path (`<area>/<slug>`) or point (`<area>/<slug>#<key>`) a calendar entry names is none, or nil.
---Each path is read once. A finished path is no fault, and its points are not looked up: its tree lies in the Backlog.
---An open path whose tree cannot be read has findings of its own, not one per entry.
---@param scan_opts table
---@param is_finished fun(id: string): boolean
---@return fun(ref: string): string|nil
local function path_fault_of(scan_opts, is_finished)
  local paths_mod = require("tasks_nvim.paths")
  local trees = {}
  return function(ref)
    local id, key = ref:match("^([^#]+)#?(.*)$")
    if trees[id] == nil then
      local p = paths_mod.find(id, scan_opts)
      trees[id] = p and { by_key = p.tree and p.tree.by_key } or false
    end
    local tree = trees[id]
    if not tree then
      return not is_finished(id) and "no learning path of that id" or nil
    end
    if key ~= "" and tree.by_key and not tree.by_key[key] then
      return "the learning path has no point {#" .. key .. "}"
    end
    return nil
  end
end

---The findings of the day files of one calendar (`<area>/TIME/`, of study time `<area>/STUDY/`): a broken file with its own codes, every day of
---the areas checked (a window does not apply); an open entry of a day before `today` (`time-open-past`).
---@param findings Tasks.Finding[]
---@param names string[]
---@param scan_opts table
---@param today string
---@param calendar string
---@param path_fault fun(ref: string): string|nil  # Why the learning path or point an entry names is none.
local function time_findings(findings, names, scan_opts, today, calendar, path_fault)
  local te = require("tasks_nvim.time_entries")
  local root = scan_opts.root
  local book = require("tasks_nvim.time_types").load(root).book
  for _, name in ipairs(names) do
    local list, errs = te.area(name, { root = root, calendar = calendar })
    for _, e in ipairs(type(errs) == "table" and errs or {}) do
      add(findings, "error", "unreadable", { area = name, path = te.dir(root, name, calendar) }, e)
    end
    for _, day in ipairs(list or {}) do
      for i, msg in ipairs(day.errors) do
        add(findings, "error", day.error_codes[i] or "frontmatter-invalid", day, msg)
      end
      for _, e in ipairs(day.entries) do
        if not te.is_type(e.type, book) then
          add(
            findings,
            "warn",
            "time-unknown-type",
            day,
            ("line %d: the type '%s' is not known: the entry is kept and counts nothing"):format(
              e.line,
              e.type
            )
          )
        end
        local fault = e.path and path_fault(e.path)
        if fault then
          add(
            findings,
            "warn",
            "time-path-dangling",
            day,
            ("line %d: path %s: %s"):format(e.line, e.path, fault)
          )
        end
        for _, pair in ipairs(e.extra or {}) do
          add(
            findings,
            "warn",
            "time-unknown-attr",
            day,
            (
              pair:match("^path=")
                and "line %d: the attribute '%s' names no learning path (<area>/<slug> or <area>/<slug>#<key>, once): it is kept"
              or "line %d: the attribute '%s' is not known: it is kept"
            ):format(e.line, fsio.clean(pair:match("^[^=]*")))
          )
        end
      end
      if model.is_date(day.date) and day.date < today then
        for _, e in ipairs(day.entries) do
          if e.open then
            add(
              findings,
              "warn",
              "time-open-past",
              day,
              ("line %d: the entry begun at %s is still open on a day gone by: it counts nothing until it has its end"):format(
                e.line,
                e.start
              )
            )
          elseif e.open_start then
            add(
              findings,
              "warn",
              "time-open-past",
              day,
              ("line %d: the entry ended at %s still has no beginning on a day gone by: it counts nothing until it has its beginning"):format(
                e.line,
                e["end"]
              )
            )
          end
        end
      elseif day.date == today and day.tz then
        for _, e in ipairs(day.entries) do
          if e.open then
            add(
              findings,
              "warn",
              "time-open-tz",
              day,
              ("line %d: the open entry begun at %s counts up to now on this machine's clock, not in the zone %s of the file"):format(
                e.line,
                e.start,
                day.tz
              )
            )
          end
        end
      end
    end
  end
end

---The milestones of the areas `names` (`tasks_nvim.milestones`): a broken file with its own codes, the members it
---names (unknown, of another vault, malformed, another milestone: errors; one already in through a plan or project it
---names: a warning), its id taken by another file of the area, its status behind its members (`milestone-drift`), a
---`due` passed (`milestone-overdue`), no members (`milestone-empty`).
---@param findings Tasks.Finding[]
---@param open_ids table<string, Tasks.Task>
---@param names string[]
---@param scan_opts table
---@param is_finished fun(id: string): boolean
---@param today string
local function milestone_findings(findings, open_ids, names, scan_opts, is_finished, today)
  local mod = require("tasks_nvim.milestones")
  local root = scan_opts.root
  local cache
  for _, name in ipairs(names) do
    local list, errs = mod.area(name, { root = root })
    for _, e in ipairs(type(errs) == "table" and errs or {}) do
      add(
        findings,
        "error",
        "unreadable",
        { area = name, path = vault.milestones_dir(root, name) },
        e
      )
    end
    for _, m in ipairs(list or {}) do
      cache = cache or mod.cache(root)
      for i, msg in ipairs(m.errors) do
        add(findings, "error", m.error_codes[i] or "frontmatter-invalid", m, msg)
      end
      -- one id namespace: a task (open or finished), plan, project, path or meeting of the same id
      local area, slug = m.area, m.slug
      local clash = open_ids[m.id] ~= nil or is_finished(m.id)
      for _, kind in ipairs({ "plan", "project", "path" }) do
        clash = clash or vault.resolve_plan(root, kind, area, slug) ~= nil
      end
      clash = clash or vault.resolve_meeting(root, area, slug) ~= nil
      if clash then
        add(
          findings,
          "error",
          "milestone-id-taken",
          m,
          "a task (open or finished), plan, project, path or meeting of the area has the same id: "
            .. m.id
        )
      end
      local CODES = {
        unknown = {
          "milestone-include-unknown",
          "exists nowhere (no task, plan, project, path or meeting)",
        },
        foreign = {
          "milestone-include-foreign",
          "is an id of another vault: a milestone names ids of its own vault",
        },
        bad = { "milestone-bad-include", "is no <area>/<slug>" },
        milestone = {
          "milestone-nested",
          "is a milestone: a milestone does not include another one",
        },
      }
      for _, id in ipairs(m.includes) do
        local member = mod.member(id, cache)
        local code = CODES[member.kind]
        if code then
          add(findings, "error", code[1], m, ("includes %s: %s"):format(id, code[2]))
        end
      end
      for _, o in ipairs(mod.overlaps(m, cache)) do
        add(
          findings,
          "warn",
          "milestone-include-overlap",
          m,
          ("includes %s, which is already in it through %s (it counts twice)"):format(o.id, o.via)
        )
      end
      if m.valid and #m.includes == 0 then
        add(
          findings,
          "warn",
          "milestone-empty",
          m,
          "includes names no members: it is never reached"
        )
      end
      if m.valid and m.status ~= "parked" and #m.includes > 0 then
        local complete, open_id = mod.complete(m, cache)
        if m.status == "done" and open_id then
          add(
            findings,
            "warn",
            "milestone-drift",
            m,
            ("status is done but %s is open (the next closing write sets it to doing)"):format(
              open_id
            )
          )
        elseif m.status ~= "done" and complete and m.close == "auto" then
          add(
            findings,
            "warn",
            "milestone-drift",
            m,
            "every member is done but it is not reached (the next closing write reaches it)"
          )
        end
      end
      if m.valid and m.due and m.status ~= "done" and m.status ~= "parked" and m.due < today then
        add(
          findings,
          "warn",
          "milestone-overdue",
          m,
          ("due %s is before today (%s) and it is not reached"):format(m.due, today)
        )
      end
    end
  end
end

---The ids the arrows of a task's `## Lernpunkte` name (its file read once, only when an arrow leads to it).
---@param task_path string
---@return string[]
local function task_arrows(task_path)
  local text = fsio.read(task_path)
  if not text then
    return {}
  end
  local parsed = require("lib.nvim.markdown.frontmatter").parse(text)
  local body = parsed and parsed.body or text
  return lernbaum.promoted_ids(lernbaum.parse(body))
end

---The longest part of a stray line a message quotes.
local STRAY_QUOTE = 60

---Whether a text has a heading `## Lernpunkte` (any of `lernbaum.HEADINGS`): only then is its tree worth reading.
---@param text string
---@return boolean
local function has_tree_heading(text)
  local lower = ("\n" .. text):lower()
  for _, h in ipairs(lernbaum.HEADINGS) do
    if lower:find("\n##%s+" .. vim.pesc(h:lower())) then
      return true
    end
  end
  return false
end

---`path-stray-line` (warnings): a line of `## Lernpunkte` that is no point, no note below one and not empty, lost to
---the tree (a link label broken across two lines, say); the marks on it are named, they count for nothing there.
---@param findings Tasks.Finding[]
---@param item { area: string, path: string, id?: string }
---@param tree Tasks.LernTree
---@param off integer  # The lines before the body.
local function stray_findings(findings, item, tree, off)
  for _, s in ipairs(tree.stray or {}) do
    local text = vim.trim(s.text)
    if vim.fn.strchars(text) > STRAY_QUOTE then
      text = vim.fn.strcharpart(text, 0, STRAY_QUOTE) .. "…"
    end
    local msg = ("line %d: not a point, a note or empty, so the tree skips it: %s"):format(
      s.line + off,
      text
    )
    if #s.marks > 0 then
      msg = msg .. (" (%s count for nothing here)"):format(table.concat(s.marks, " "))
    end
    add(findings, "warn", "path-stray-line", item, msg)
  end
end

---A message of the tree or the levels names other lines of the body ("already on line 4"): the file's lines instead.
---@param message string
---@param off integer
---@return string
local function shift_lines(message, off)
  return (message:gsub("line (%d+)", function(n)
    return "line " .. (tonumber(n) + off)
  end))
end

---@class Tasks.PathCheckCtx
---@field open_ids table<string, Tasks.Task>
---@field is_finished fun(id: string): boolean
---@field scan_opts table
---@field text? string  # The path's text when it is not on disk yet (a draft, `tasks_nvim.path_draft`).
---@field assets_dir? string  # A draft's own folder: an image or badge (`assets/...`) found there is not missing
---(`path_draft` copies it along).
---@field repos? Tasks.AbsentRepos  # The run's count of links into absent neighbour repos; without it the path gives its own `link-repo-absent` hints.

---A picture as it is compared: an SVG without what is not drawn (title, description, comments, `aria-label`) and without
---the blanks between its elements; any other file byte for byte.
---@param file string
---@param text string
---@return string
local function drawn(file, text)
  if not file:lower():match("%.svg$") then
    return text
  end
  text = text:gsub("<!%-%-.-%-%->", "")
  for _, tag in ipairs({ "title", "desc" }) do
    text = text
      :gsub("<" .. tag .. "[%s>].-</" .. tag .. ">", "")
      :gsub("<" .. tag .. ">.-</" .. tag .. ">", "")
  end
  text = text:gsub('%s+aria%-label="[^"]*"', ""):gsub("%s+aria%-label='[^']*'", "")
  return vim.trim((text:gsub("%s+", " "):gsub("> <", "><")))
end

---The levels of a path that show the same picture, as groups of two or more in the order of `## Level`. A badge that is
---not there or lies outside `assets/badges/` has its own finding and takes no part.
---@param p Tasks.PlanFile
---@param c Tasks.PathCheckCtx
---@param lv Tasks.Levels
---@param dir string
---@return table[][]
local function same_badges(p, c, lv, dir)
  local by_picture, order = {}, {}
  for _, l in ipairs(vim.list_extend(vim.list_slice(lv.levels, 1), { lv.final })) do
    if l.badge and l.badge:match("^assets/badges/") and not l.badge:find("..", 1, true) then
      local text = p.folder and fsio.read(dir .. "/" .. l.badge) or nil
      if not text and c.assets_dir then
        local rel = M.asset_file(c.assets_dir, l.badge)
        text = rel and fsio.read(c.assets_dir .. "/" .. rel) or nil
      end
      if text then
        local key = drawn(l.badge, text)
        if not by_picture[key] then
          by_picture[key] = {}
          order[#order + 1] = key
        end
        table.insert(by_picture[key], l)
      end
    end
  end
  local out = {}
  for _, key in ipairs(order) do
    if #by_picture[key] > 1 then
      out[#out + 1] = by_picture[key]
    end
  end
  return out
end

---The findings of ONE learning path (`Tasks.PlanFile` of kind `path`), as `check` reports them for an area: a broken
---file with its codes (errors), an id another file of the area has (error), and as warnings the problems of the tree
---(`path-reason-missing`, `path-duplicate-key`, `path-bad-key`, `path-bad-mark`, `path-image-outside`), as a hint an
---arrow before a word that looks like an id but is none (`path-bad-arrow`: the arrow is text), an arrow to a task that
---exists nowhere (`path-arrow-dangling`), an image that is not there (`path-image-missing`), a relative link that leads to nothing (`path-link-missing`) and a cycle of promotions over
---paths and the `## Lernpunkte` of tasks (`path-cycle`). The levels of `## Level` (`tasks_nvim.lernlevel`): their
---problems (`level-bad-line`, `level-bad-mark`, `level-order`, `level-badge-outside`) and a badge that is not there
---(`level-badge-missing`) as warnings, an `{xp=…}` that is no XP (`path-bad-xp`, a problem of the tree), and as a hint
---(`level-badge-same`) the levels that show one and the same picture and (`xp-missing`) the points without XP of a path
---with levels. Every `line N` is a line of the file (the body's line
---plus `body_offset`). `c.text` checks a draft whose file does not exist yet (its links and images are judged from the
---folder it would have).
---@param findings Tasks.Finding[]
---@param hints Tasks.Finding[]
---@param p Tasks.PlanFile
---@param c Tasks.PathCheckCtx
function M.path_file_findings(findings, hints, p, c)
  local open_ids, is_finished, scan_opts = c.open_ids, c.is_finished, c.scan_opts
  local off = p.body_offset or 0
  for i, msg in ipairs(p.errors) do
    add(findings, "error", p.error_codes[i] or "frontmatter-invalid", p, msg)
  end
  picture_findings(findings, p)
  if
    open_ids[p.id]
    or is_finished(p.id)
    or (plans.find(p.id, scan_opts))
    or (projects.find(p.id, scan_opts))
    or (meetings.find(p.id, scan_opts))
  then
    add(
      findings,
      "error",
      "path-id-taken",
      p,
      "a task (open or finished), plan, project or meeting of the area has the same id: " .. p.id
    )
  end
  if p.plan or p.phase then
    local path_plan = require("tasks_nvim.path_plan")
    local problem = path_plan.problem(p, path_plan.lookup(scan_opts.root))
    if problem and problem.code == "path-plan-done" then
      hints[#hints + 1] = {
        code = problem.code,
        severity = "info",
        area = p.area,
        path = p.path,
        id = p.id,
        message = problem.message,
      }
    elseif problem then
      add(findings, "error", problem.code, p, problem.message)
    end
  end
  -- the words are a fixed list of the vault; without one there is nothing to hold them against
  local words = require("tasks_nvim.topics").words(scan_opts.root)
  if words and #words > 0 then
    for _, t in ipairs(p.topics or {}) do
      if not vim.tbl_contains(words, t) then
        add(
          findings,
          "warn",
          "path-unknown-topic",
          p,
          "topics: '" .. t .. "' is not in topics.json"
        )
      end
    end
  end
  local tree = p.tree or lernbaum.parse("")
  stray_findings(findings, p, tree, off)
  for _, pr in ipairs(tree.problems) do
    add(
      findings,
      "warn",
      pr.code,
      p,
      ("line %d: %s"):format(pr.line + off, shift_lines(pr.message, off))
    )
  end
  for _, h in ipairs(tree.hints or {}) do
    hints[#hints + 1] = {
      code = h.code,
      severity = "info",
      area = p.area,
      path = p.path,
      id = p.id,
      message = ("line %d: %s"):format(h.line + off, shift_lines(h.message, off)),
    }
  end
  local dir = fsio.dirname(p.path)
  local lv = p.levels
  if lv and lv.has_section then
    local level_problems = vim.list_extend(
      vim.list_slice(lv.problems, 1),
      p.level_state and p.level_state.problems or {}
    )
    for _, pr in ipairs(level_problems) do
      add(
        findings,
        "warn",
        pr.code,
        p,
        ("line %d: %s"):format(pr.line + off, shift_lines(pr.message, off))
      )
    end
    for _, l in ipairs(vim.list_extend(vim.list_slice(lv.levels, 1), { lv.final })) do
      if
        l.badge
        and l.badge:match("^assets/badges/")
        and not l.badge:find("..", 1, true)
        and not (p.folder and fsio.is_file(dir .. "/" .. l.badge))
        and not (c.assets_dir and asset_exists(c.assets_dir, l.badge))
      then
        add(
          findings,
          "warn",
          "level-badge-missing",
          p,
          ("line %d: the badge %s is not there"):format(l.line + off, l.badge)
        )
      end
    end
    for _, same in ipairs(same_badges(p, c, lv, dir)) do
      hints[#hints + 1] = {
        code = "level-badge-same",
        severity = "info",
        area = p.area,
        path = p.path,
        id = p.id,
        message = ("line %s: the badges of these levels are the same picture (%s): a level should show its rank"):format(
          table.concat(
            vim.tbl_map(function(l)
              return tostring(l.line + off)
            end, same),
            ", "
          ),
          table.concat(
            vim.tbl_map(function(l)
              return (l.badge:gsub("^assets/badges/", ""))
            end, same),
            ", "
          )
        ),
      }
    end
    -- a path with levels counts XP: a point without any is worth a word, never a warning
    if #lv.levels > 0 and tree.xp.missing > 0 then
      local lines = {}
      for _, node in ipairs(tree.nodes) do
        if #node.children == 0 and node.state ~= "dropped" and not node.xp then
          lines[#lines + 1] = tostring(node.line + off)
        end
      end
      hints[#hints + 1] = {
        code = "xp-missing",
        severity = "info",
        area = p.area,
        path = p.path,
        id = p.id,
        message = ("%d learning point(s) without XP (line %s): they count nothing towards the levels"):format(
          #lines,
          table.concat(lines, ", ", 1, math.min(#lines, 8)) .. (#lines > 8 and ", …" or "")
        ),
      }
    end
  end
  -- a Quellen table without the column `Geprüft`: an unopened source would look checked (LP-07); a hint, since paths
  -- written before the rule have none
  local source_text = c.text or fsio.read(p.path)
  local head = source_text and require("tasks_nvim.sources").checked_column_missing(source_text)
  if head then
    hints[#hints + 1] = {
      code = "sources-checked-column-missing",
      severity = "info",
      area = p.area,
      path = p.path,
      id = p.id,
      message = ('line %d: the Quellen table has no column Geprüft: add it, with the date of the check or "ungeprüft" (LP-07)'):format(
        head
      ),
    }
  end
  -- an exercise point (`Üben: …`) with no task text is only a title: nothing to do, nothing to prove (a hint, since
  -- paths converted from the old plans have many; one line per path, not one per point)
  local vague = {}
  for _, node in ipairs(tree.nodes) do
    if
      #node.children == 0
      and node.state ~= "dropped"
      and exercise.is_vague(node.label, node.note)
    then
      vague[#vague + 1] = tostring(node.line + off)
    end
  end
  if #vague > 0 then
    hints[#hints + 1] = {
      code = "path-exercise-vague",
      severity = "info",
      area = p.area,
      path = p.path,
      id = p.id,
      message = ("%d exercise point(s) without a task text (line %s): give each a note with **Aufgabe:**, **Fertig, wenn:** and **Nachweis:**"):format(
        #vague,
        table.concat(vague, ", ", 1, math.min(#vague, 8)) .. (#vague > 8 and ", …" or "")
      ),
    }
  end
  for _, node in ipairs(tree.nodes) do
    if node.promoted and not open_ids[node.promoted] and not is_finished(node.promoted) then
      add(
        findings,
        "warn",
        "path-arrow-dangling",
        p,
        ("line %d: the arrow names %s, which does not exist"):format(node.line + off, node.promoted)
      )
    end
    if
      node.image
      and node.image:match("^assets/")
      and not node.image:find("..", 1, true)
      and not (p.folder and asset_exists(dir, node.image))
      and not (c.assets_dir and asset_exists(c.assets_dir, node.image))
    then
      add(
        findings,
        "warn",
        "path-image-missing",
        p,
        ("line %d: the image %s is not there"):format(node.line + off, node.image)
      )
    end
  end
  -- the images of the tree and the badges of the levels have their own findings; both sides by the file they name
  -- (`./assets/x`, `assets/x%20y` and `assets/x y` are one file)
  local covered = {}
  local function cover(target)
    local key = mdlinks.key(target)
    if key then
      covered[key] = true
    end
  end
  for _, node in ipairs(tree.nodes) do
    if node.image then
      cover(node.image)
    end
  end
  for _, l in ipairs(lv and vim.list_extend(vim.list_slice(lv.levels, 1), { lv.final }) or {}) do
    if l.badge then
      cover(l.badge)
    end
  end
  -- a run counts the links into absent neighbour repos over all files; a path alone (a draft) gives its own hints
  local repos = c.repos or absent_repos(scan_opts.root)
  link_findings(findings, p, "path-link-missing", function(l)
    local key = mdlinks.key(l.target)
    -- a draft's own `assets/` file that is copied along when the path is written is not missing
    if
      c.assets_dir
      and mdlinks.is_asset(l.target)
      and asset_exists(c.assets_dir, (l.target:gsub("[#?].*$", "")))
    then
      return true
    end
    return key ~= nil and covered[key] == true
  end, c.text, repos)
  if not c.repos then
    repo_hints(hints, repos)
  end
  -- a cycle of promotions: the path, the tasks its arrows name, the tasks theirs name, back to one seen on the way
  local state, stack, reported = {}, {}, false
  local function visit(id, arrows)
    state[id] = "on"
    stack[#stack + 1] = id
    for _, next_id in ipairs(arrows) do
      if reported then
        break
      end
      if state[next_id] == "on" then
        local from
        for i, s in ipairs(stack) do
          if s == next_id then
            from = i
            break
          end
        end
        local ring = vim.list_slice(stack, from)
        ring[#ring + 1] = next_id
        add(
          findings,
          "warn",
          "path-cycle",
          p,
          "the promotions run in a circle: " .. table.concat(ring, " -> ")
        )
        reported = true
      elseif state[next_id] == nil then
        local t = open_ids[next_id]
        local done = not t and scan.find_done(next_id, scan_opts) or nil
        local file = (t and t.path) or (done and done.path)
        visit(next_id, file and task_arrows(file) or {})
      end
    end
    table.remove(stack)
    state[id] = "done"
  end
  visit(p.id, lernbaum.promoted_ids(tree))
end

---The findings of the learning paths of the areas checked (`<area>/ROADMAP/paths/`, `tasks_nvim.paths`): an area
---folder that cannot be read (error) and, per path, `M.path_file_findings`. None of them refuses a write (R3).
---@param findings Tasks.Finding[]
---@param open_ids table<string, Tasks.Task>
---@param names string[]
---@param scan_opts table
---@param is_finished fun(id: string): boolean
---@param hints Tasks.Finding[]
local function path_findings(findings, open_ids, names, scan_opts, is_finished, hints, repos)
  local paths_mod = require("tasks_nvim.paths")
  local c = { open_ids = open_ids, is_finished = is_finished, scan_opts = scan_opts, repos = repos }
  for _, name in ipairs(names) do
    local list, errs = paths_mod.area(name, scan_opts)
    for _, e in ipairs(type(errs) == "table" and errs or {}) do
      add(
        findings,
        "error",
        "unreadable",
        { area = name, path = vault.paths_dir(scan_opts.root, name) },
        e
      )
    end
    for _, p in ipairs(list or {}) do
      M.path_file_findings(findings, hints, p, c)
    end
  end
end

---The competences of the checked areas (`<area>/ROADMAP/competences/`, `tasks_nvim.competences`): a broken file with
---its own codes (`competence-unknown-field`, `competence-bad-level`, `competence-bad-target`, `bad-date`, ...), and a
---learning path whose `competence` names no competence file of the vault (`competence-unknown`, error).
---@param findings Tasks.Finding[]
---@param names string[]
---@param scan_opts table
local function competence_findings(findings, names, scan_opts)
  local comp = require("tasks_nvim.competences")
  local root = scan_opts.root
  for _, name in ipairs(names) do
    local list, errs = comp.area(name, { root = root })
    for _, e in ipairs(type(errs) == "table" and errs or {}) do
      add(findings, "error", "unreadable", { area = name, path = comp.dir(root, name) }, e)
    end
    for _, c in ipairs(list or {}) do
      for i, msg in ipairs(c.errors) do
        add(findings, "error", c.error_codes[i] or "frontmatter-invalid", c, msg)
      end
    end
  end
  local known
  for _, name in ipairs(names) do
    for _, f in ipairs(require("tasks_nvim.paths").area(name, { root = root, shared = true }) or {}) do
      for _, id in ipairs(f.competence or {}) do
        known = known or comp.ids(root)
        if not known[id] then
          add(
            findings,
            "error",
            "competence-unknown",
            f,
            "competence "
              .. id
              .. ": no competence of that id (<area>/ROADMAP/competences/<slug>.md)"
          )
        end
      end
    end
  end
end

---What the learning paths and projects of the checked areas build on (`requires`, `tasks_nvim.requires`):
---`requires-unknown` (error) an id that is no learning path or project of the vault, open or finished, `requires-cycle`
---(error) a circle of requirements among open ones (named once, on its first member of a checked area), and for a path
---a bare `[[slug]]` that names none or several (`wikilink-dangling` / `wikilink-ambiguous`; a project's are
---`project_findings`').
---@param findings Tasks.Finding[]
---@param names string[]
---@param scan_opts table
local function requires_findings(findings, names, scan_opts)
  local checked = {}
  for _, n in ipairs(names) do
    checked[n] = true
  end
  local req = require("tasks_nvim.requires")
  -- A check of some areas only (the push gate): the index needs every finished item of the vault (its whole Backlog),
  -- and only a path or project of the checked areas that requires something, or a path of a project, can have a
  -- finding here. Without one there is nothing to resolve.
  if #names < #vault.areas(scan_opts.root) then
    local relevant = false
    for _, n in ipairs(names) do
      local opts = { root = scan_opts.root, link_resolver = scan_opts.link_resolver, shared = true }
      for _, list in ipairs({
        require("tasks_nvim.paths").area(n, opts) or {},
        require("tasks_nvim.projects").area(n, opts) or {},
      }) do
        for _, f in ipairs(list) do
          if #(f.requires or {}) > 0 or #(f.requires_entries or {}) > 0 or f.project then
            relevant = true
          end
        end
      end
    end
    if not relevant then
      return
    end
  end
  local idx =
    req.index({ root = scan_opts.root, paths = require("tasks_nvim.paths").all(scan_opts) or {} })
  local ids = vim.tbl_keys(idx.items)
  table.sort(ids)
  local any = false
  for _, id in ipairs(ids) do
    local f = idx.items[id].file
    if f and checked[f.area] then
      if f.kind == "path" then
        for _, p in ipairs(f.link_problems or {}) do
          if p.field == "requires" then
            add(findings, "error", p.code, f, link_problem_message(p))
          end
        end
      end
      local st = req.state(f, idx)
      if st then
        any = true
        for _, u in ipairs(st.unknown) do
          add(
            findings,
            "error",
            "requires-unknown",
            f,
            u == f.id and ("requires names " .. u .. " itself")
              or ("requires " .. u .. ": no learning path or project of that id (open or finished)")
          )
        end
      end
    end
  end
  if not any then
    return
  end
  for _, cyc in ipairs(req.cycles(idx)) do
    for _, id in ipairs(cyc) do
      local f = idx.items[id].file
      if f and checked[f.area] then
        add(
          findings,
          "error",
          "requires-cycle",
          f,
          "requires closes a circle: " .. req.cycle_text(cyc)
        )
        break
      end
    end
  end
end

---The findings of promoted learning points, for the tasks (open and finished) of the checked areas that name one with
---`point:`, and the arrows of the `## Lernpunkte` of open learning tasks. Warnings only (R3).
---@param findings Tasks.Finding[]
---@param open_ids table<string, Tasks.Task>
---@param names string[]
---@param scan_opts table
---@param is_finished fun(id: string): boolean
---@param finished_by_area table<string, Tasks.Task[]>  # The finished tasks `check` read already, per area.
local function promote_findings(findings, open_ids, names, scan_opts, is_finished, finished_by_area)
  local paths_mod = require("tasks_nvim.paths")
  local fm = require("lib.nvim.markdown.frontmatter")
  -- the tree of a container, read once
  local trees = {}
  local function tree_of(cid)
    if trees[cid] == nil then
      local p = paths_mod.find(cid, scan_opts)
      if p and p.tree then
        trees[cid] = p.tree
      elseif open_ids[cid] then
        local text = fsio.read(open_ids[cid].path)
        local parsed = text and fm.parse(text) or nil
        trees[cid] = lernbaum.parse(parsed and parsed.body or "")
      else
        trees[cid] = false
      end
    end
    return trees[cid] or nil
  end
  local function check_task(t, finished)
    local cid, key = model.parse_point(t.point)
    if not cid then
      return
    end
    local tree = tree_of(cid)
    local node = tree and tree.by_key[key] or nil
    if not node or node.promoted ~= t.id then
      -- a container that was finished meanwhile keeps its tree in the Backlog: no finding
      if not tree and is_finished(cid) then
        return
      end
      add(
        findings,
        "warn",
        "promote-point-dangling",
        t,
        ("point %s: %s"):format(
          t.point,
          tree and ("no point {#" .. key .. "} there whose arrow names " .. t.id)
            or "no open learning path or task of that id"
        )
      )
      return
    end
    local want = lernbaum.state_of_task(finished and { status = "done", outcome = t.outcome } or t)
    local have = node.state or "open"
    -- finished or open, the mark is the state of the task: `set` and `reopen` keep `[!]` and `[ ]` in step with
    -- `blocked` as `done` does with the outcome
    local drift = have ~= want
    if drift then
      add(
        findings,
        "warn",
        "promote-state-drift",
        t,
        ("the point %s is marked %s, the task says %s (tasks done, set and reopen write it; fix the mark by hand)"):format(
          t.point,
          have,
          want
        )
      )
    end
  end
  local cycle_seen = {}
  local open_by_area = {}
  for _, t in pairs(open_ids) do
    open_by_area[t.area] = open_by_area[t.area] or {}
    table.insert(open_by_area[t.area], t)
  end
  for _, name in ipairs(names) do
    local finished = finished_by_area[name] or {}
    for _, t in ipairs(finished) do
      if t.point then
        check_task(t, true)
      end
    end
    for _, t in ipairs(open_by_area[name] or {}) do
      do
        if t.point then
          check_task(t, false)
          -- the chain of `point:` back to the root: a task met twice is a circle
          if not cycle_seen[t.id] then
            local chain, at, on = { t.id }, t, { [t.id] = true }
            while at and at.point do
              local cid = model.parse_point(at.point)
              if not cid then
                break
              end
              if on[cid] then
                chain[#chain + 1] = cid
                add(
                  findings,
                  "warn",
                  "promote-cycle",
                  t,
                  "the promotions run in a circle: " .. table.concat(chain, " -> ")
                )
                break
              end
              on[cid] = true
              chain[#chain + 1] = cid
              at = open_ids[cid]
            end
            for id in pairs(on) do
              cycle_seen[id] = true
            end
          end
        end
        if vim.tbl_contains(t.category or {}, "learning") then
          local tree = tree_of(t.id)
          for _, node in ipairs(tree and tree.nodes or {}) do
            if node.promoted and not open_ids[node.promoted] and not is_finished(node.promoted) then
              add(
                findings,
                "warn",
                "task-arrow-dangling",
                t,
                ("## Lernpunkte: the arrow names %s, which does not exist"):format(node.promoted)
              )
            end
          end
        end
      end
    end
  end
end

---Project files, the plans that name one (`project:`, `phase:`) and the tasks that name one themselves, reported for
---the checked areas. A project nobody wrote is an error (a typo); a project that is finished already, a stage the
---project does not list, an area the project does not list and a gate that is not enforced across plans are warnings.
---A task has `plan:` or `project:`, never both; a project is not part of another project.
---@param findings Tasks.Finding[]
---@param open_ids table<string, Tasks.Task>
---@param names string[]
---@param scan_opts { root: string }
---@param is_finished fun(id: string): boolean
---@param repos? Tasks.AbsentRepos
local function project_findings(findings, open_ids, names, scan_opts, is_finished, repos)
  local checked = {}
  for _, n in ipairs(names) do
    checked[n] = true
  end
  local project_files = projects.all(scan_opts) or {}
  local plan_files = plans.all(scan_opts) or {}
  local release_repos, _, release_links_ok = require("tasks_nvim.commit_links").load(scan_opts.root)
  release_repos = release_links_ok and release_repos or nil
  -- what keeps a project busy: an open plan or learning path that names it, an open task of its own
  local busy = {}
  for _, p in ipairs(plan_files) do
    if p.project and p.status ~= "parked" then
      busy[p.project] = true
    end
  end
  local with_paths = {}
  for _, p in ipairs(require("tasks_nvim.paths").all(scan_opts) or {}) do
    if p.project then
      with_paths[p.project] = true
      if p.status ~= "parked" then
        busy[p.project] = true
      end
    end
  end
  for _, t in pairs(open_ids) do
    if t.project then
      busy[t.project] = true
    end
  end
  -- what an overview project includes: projects of the vault, no circle; an open one keeps the overview busy
  local includes = require("tasks_nvim.includes")
  if includes.any(project_files) then
    local idx = includes.index({ root = scan_opts.root, projects = project_files })
    for _, file in ipairs(project_files) do
      for _, id in ipairs(file.includes or {}) do
        local it = idx[id]
        if it and id ~= file.id and not it.done and it.status ~= "parked" then
          busy[file.id] = true
        elseif not it and checked[file.area] then
          add(
            findings,
            "error",
            "project-includes-unknown",
            file,
            "includes " .. id .. ": no project of that id (open or finished)"
          )
        end
      end
    end
    for _, way in ipairs(includes.cycles(idx)) do
      for _, id in ipairs(way) do
        local file = idx[id].file
        if file and checked[file.area] then
          add(
            findings,
            "error",
            "project-includes-cycle",
            file,
            "includes closes a circle: " .. includes.cycle_text(way)
          )
          break
        end
      end
    end
  end
  -- a finished project only: a finished task, plan or path shares the Backlog but is no project
  local finished_project = projects.finished_lookup(scan_opts.root, "project")
  -- the projects with a plan, open or finished; the Backlogs are read only when a project asks for it
  local with_plans
  local function has_plans(id)
    if not with_plans then
      with_plans = {}
      for _, p in ipairs(plan_files) do
        if p.project then
          with_plans[p.project] = true
        end
      end
      for _, item in ipairs(projects.finished_items(scan_opts)) do
        if item.project and projects.finished_kind(item) == "plan" then
          with_plans[item.project] = true
        end
      end
    end
    return with_plans[id] == true
  end
  local by_id = {}
  for _, file in ipairs(project_files) do
    by_id[file.id] = file
    if checked[file.area] then
      for i, msg in ipairs(file.errors) do
        add(findings, "error", file.error_codes[i] or "frontmatter-invalid", file, msg)
      end
      picture_findings(findings, file)
      release_findings(findings, file, release_repos)
      file_link_findings(findings, file, "project-link-missing", repos)
      for _, p in ipairs(file.link_problems or {}) do
        add(findings, "error", p.code, file, link_problem_message(p))
      end
      if file.target and not open_ids[file.target] and not is_finished(file.target) then
        add(
          findings,
          "warn",
          "project-target-unknown",
          file,
          "target " .. file.target .. " does not exist"
        )
      end
      -- learning paths hang in the project, but its file has no `## Lernpfade` to hold their generated table
      -- (a project made without `--template=learning`): `projects --of --write` has no block to refresh
      if with_paths[file.id] then
        local text = file.path and fsio.read(file.path) or ""
        if not (text .. "\n"):find("\n## Lernpfade[ \t]*\r?\n") then
          add(
            findings,
            "info",
            "project-no-paths-section",
            file,
            "learning paths name this project, but the file has no section '## Lernpfade' for their table (projects --of=<id> --write=<file>)"
          )
        end
      end
      -- learning paths and no plan: a curriculum that does not say so (`project_kind`); a broken value has its own error
      if
        with_paths[file.id]
        and not file.project_kind
        and not vim.tbl_contains(file.error_codes, "project-bad-kind")
        and not has_plans(file.id)
      then
        add(
          findings,
          "info",
          "project-kind-missing",
          file,
          ("learning paths and no plan: if it is a learning project, say so (set %s project_kind=learning)"):format(
            file.id
          )
        )
      end
      -- a project being worked on with no open plan and no own open task does not finish by itself either
      if file.status == "doing" and not busy[file.id] then
        add(
          findings,
          "warn",
          "project-no-open-work",
          file,
          ("no open plan, learning path or task of its own left: finish it by hand (project-close %s)"):format(
            file.id
          )
        )
      end
      if file.gate == "hard" then
        add(
          findings,
          "warn",
          "project-gate-soft",
          file,
          "gate: hard does not hold across the plans of a project yet: the stages only order them"
        )
      end
    end
  end
  for _, file in ipairs(plan_files) do
    if checked[file.area] then
      if file.phase and not file.project then
        add(
          findings,
          "error",
          "plan-phase-without-project",
          file,
          "phase " .. file.phase .. " names a stage of a project, but the plan has no project:"
        )
      end
      local project = file.project and by_id[file.project]
      if file.project and not project then
        if finished_project(file.project) then
          add(
            findings,
            "warn",
            "plan-project-done",
            file,
            "project " .. file.project .. " is finished, the plan is still open"
          )
        else
          add(
            findings,
            "error",
            "plan-project-unknown",
            file,
            "project " .. file.project .. " is no project file (ROADMAP/projects/<slug>.md)"
          )
        end
      elseif
        project
        and file.phase
        and #project.phase_order > 0
        and not vim.tbl_contains(project.phase_order, file.phase)
      then
        add(
          findings,
          "warn",
          "plan-project-phase",
          file,
          ("phase '%s' is not in the phase_order of %s"):format(file.phase, file.project)
        )
      end
    end
  end
  for _, t in pairs(open_ids) do
    if checked[t.area] and t.project then
      if t.plan then
        add(
          findings,
          "error",
          "task-plan-and-project",
          t,
          "a task has plan: or project:, not both (a task of a plan belongs to its project through it)"
        )
      end
      local project = by_id[t.project]
      if not project then
        if finished_project(t.project) then
          add(
            findings,
            "warn",
            "project-done",
            t,
            "project " .. t.project .. " is finished, the task is still open"
          )
        else
          add(
            findings,
            "error",
            "project-unknown",
            t,
            "project " .. t.project .. " is no project file (ROADMAP/projects/<slug>.md)"
          )
        end
      else
        if #project.areas > 0 and not vim.tbl_contains(project.areas, t.area) then
          add(
            findings,
            "warn",
            "project-area",
            t,
            ("the project %s does not list the area %s"):format(t.project, t.area)
          )
        end
        if
          t.phase
          and #project.phase_order > 0
          and not vim.tbl_contains(project.phase_order, t.phase)
        then
          add(
            findings,
            "warn",
            "project-phase",
            t,
            ("phase '%s' is not in the phase_order of %s"):format(t.phase, t.project)
          )
        end
      end
    end
  end
end

---The marker file `tasks-vault.json`: a vault without one is told once (a warning, the vault works), one with an older
---layout version too. A refused file never gets here: `vault.root()` refuses the vault first.
---@param findings Tasks.Finding[]
---@param root string
local function marker_findings(findings, root)
  local vault_marker = require("tasks_nvim.vault_marker")
  local at = { area = "", path = vault_marker.path(root) }
  local marker = vault_marker.read(root)
  if not marker then
    add(
      findings,
      "warn",
      "vault-marker-missing",
      at,
      "the vault has no tasks-vault.json (layout version, extra areas, defaults); it works without, `:TasksVault create` writes one for a new vault"
    )
  elseif marker.layout_version < vault_marker.LAYOUT_VERSION then
    add(
      findings,
      "warn",
      "vault-marker-outdated",
      at,
      ("tasks-vault.json names layout version %d, this engine writes %d"):format(
        marker.layout_version,
        vault_marker.LAYOUT_VERSION
      )
    )
  end
end

---A `doing` task nobody has claimed for this long (days since `updated`) is told: a forgotten `doing` looks like work
---of a moment ago.
M.DOING_UNCLAIMED_DAYS = 7

---A `refs:` entry that names an id of the vault (`staleness.is_vault_id`: `<area>/<name>` of a known area, no file
---extension) and that names nothing there (no task, open or finished, plan, project, path, milestone, meeting or
---report): `ref-unknown` (warning), a typo or a deleted task. A real path of that shape (`docs/x.md`, `lua/x`) is no
---id: its area is unknown or it has an extension.
---@param findings Tasks.Finding[]
---@param root string
---@param t Tasks.Task
---@param areas table<string, boolean>
---@param cache Tasks.MilestoneCache
local function ref_findings(findings, root, t, areas, cache)
  for _, ref in ipairs(t.refs or {}) do
    local kind, id = staleness.classify(ref, areas)
    if
      kind == "id"
      and id
      and require("tasks_nvim.milestones").member(id, cache).kind == "unknown"
      and not require("tasks_nvim.reports").find(root, id)
    then
      add(
        findings,
        "warn",
        "ref-unknown",
        t,
        ("refs names %s, which is nothing in this vault (no task, plan, project, path, milestone, meeting or report): a typo or a deleted task?"):format(
          id
        )
      )
    end
  end
end

---The claims (`tasks_nvim.claims`): one that ran out (`claim-expired`), one for a task that is not open any more
---(`claim-orphan`: the file lives outside the vault's data, so nothing else would notice) and a `doing` task that
---nobody claimed for days (`doing-unclaimed`). All warnings.
---@param findings Tasks.Finding[]
---@param root string
---@param open_ids table<string, Tasks.Task>
---@param names string[]  # the areas checked
---@param today string
local function claim_findings(findings, root, open_ids, names, today)
  local claims = require("tasks_nvim.claims")
  local checked = {}
  for _, n in ipairs(names) do
    checked[n] = true
  end
  local now = claims.now()
  local all = claims.list(root)
  local mirror = require("tasks_nvim.claim_refs").mirror_dir(root) .. "/"
  for id, claim in pairs(all) do
    local area = vault.parse_id(id)
    if area and checked[area] then
      -- where the file lies: the shared folder or the checkout an older tasks.nvim kept it in
      local path = select(3, claims.read(root, id)) or claims.path(root, id) or id
      -- a claim of another machine: its task may not be pulled yet, and a finished one goes with `sweep_orphans`
      local elsewhere = path:sub(1, #mirror) == mirror
      if not open_ids[id] and not elsewhere then
        add(
          findings,
          "warn",
          "claim-orphan",
          { area = area, path = path, id = id },
          ("claim of %s for a task that is not open (a finished or moved task keeps no claim): `unclaim %s` removes %s (a task this checkout does not know may be open in another worktree: past a valid claim of somebody else that takes --force --note=<why>)"):format(
            claim.by,
            id,
            path
          )
        )
      elseif open_ids[id] and claim.until_ <= now then
        add(
          findings,
          "warn",
          "claim-expired",
          open_ids[id],
          ("the claim of %s ran out at %s: it counts as free, `claim` takes it over, `unclaim %s` clears it"):format(
            claim.by,
            claim.until_,
            id
          )
        )
      end
    end
  end
  local function days_between(from, to)
    local function at(d)
      local y, m, dd = d:match("^(%d%d%d%d)-(%d%d)-(%d%d)$")
      return os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(dd), hour = 12 })
    end
    return math.floor((at(to) - at(from)) / 86400 + 0.5)
  end
  for id, t in pairs(open_ids) do
    if
      checked[t.area]
      and t.status == "doing"
      and not all[id]
      and model.is_date(t.updated)
      and days_between(t.updated, today) >= M.DOING_UNCLAIMED_DAYS
    then
      add(
        findings,
        "warn",
        "doing-unclaimed",
        t,
        ("status is doing since %s and nobody claimed it: `claim` it, or set the status back"):format(
          t.updated
        )
      )
    end
  end
end

---Whether `check` gives the `ui-word-without-ux` hints for the vault at `root`: on, unless `setup({ check = {
---ui_words_off = { ... } } })` names the vault (its configured name or its folder).
---@param root string
---@return boolean
function M.ui_words_on(root)
  local off = (require("tasks_nvim.config").get().check or {}).ui_words_off or {}
  local name, folder = vault.name_of(root), fsio.norm(root)
  for _, v in ipairs(off) do
    if v == name or fsio.norm(vim.fs.normalize(v)) == folder then
      return false
    end
  end
  return true
end

---`repeat-after-unknown`, `repeat-after-missed` (warnings): a routine that waits for something to be finished
---(`repeat_after`, no `due` yet) names nothing that exists, or waits for something finished already, so it was not
---started (finished by hand, outside the engine); the message names the due date it would have.
---@param findings Tasks.Finding[]
---@param root string
---@param t Tasks.Task
---@param today string
local function repeat_after_findings(findings, root, t, today)
  if
    not model.is_repeat_after(t.repeat_after)
    or not model.is_repeat_steps(t.repeat_every)
    or model.is_date(t.due)
  then
    return
  end
  local r = require("tasks_nvim.routine_after").resolve(t.repeat_after, root, today)
  if r.state == "unknown" then
    add(
      findings,
      "warn",
      "repeat-after-unknown",
      t,
      ("repeat_after %s: %s, so the routine never starts"):format(t.repeat_after, tostring(r.why))
    )
  elseif r.state == "finished" then
    add(
      findings,
      "warn",
      "repeat-after-missed",
      t,
      ("%s was finished on %s, but the routine did not start (set due=%s)"):format(
        t.repeat_after,
        tostring(r.date),
        tostring(model.first_round_due(t, r.date))
      )
    )
  end
end

---What a sync service left in the areas: the conflict copies of any Markdown file, and files with NUL bytes. A copy is
---only named: which text is the right one is for a person to say.
---@param findings Tasks.Finding[]
---@param root string
---@param names string[]
---@param by_area table<string, { tasks: Tasks.Task[] }>
---@param finished_by_area table<string, Tasks.Task[]>
local function sync_findings(findings, root, names, by_area, finished_by_area)
  for _, name in ipairs(names) do
    local tasks = {}
    for _, list in ipairs({ (by_area[name] or {}).tasks or {}, finished_by_area[name] or {} }) do
      for _, t in ipairs(list) do
        tasks[fsio.norm(t.path)] = t
      end
    end
    local paths = {}
    for _, p in ipairs((collect.files(root .. "/" .. name))) do
      if p:sub(-3) == ".md" then
        paths[#paths + 1] = fsio.norm(p)
      end
    end
    table.sort(paths)
    local kept, copies, suspects = sync_guard.split(paths)
    for _, c in ipairs(suspects) do
      add(
        findings,
        "warn",
        "sync-conflict",
        { area = name, path = c.path },
        ("%s may be the conflict copy of a sync service of %s (both open alike): compare the two"):format(
          vim.fs.basename(c.path),
          vim.fs.basename(c.original)
        )
      )
    end
    for _, c in ipairs(copies) do
      local file, original = vim.fs.basename(c.path), vim.fs.basename(c.original)
      local a = fsio.read(c.path)
      local message
      if a and original == "TASKS.md" and index.is_generated(a) then
        message = ("%s is the conflict copy of a sync service of the generated %s: nothing is lost with it, delete the copy"):format(
          file,
          original
        )
      elseif not c.original_there then
        message = ("%s is the conflict copy of a sync service, and %s is not there any more: rename the copy to it, or delete the copy"):format(
          file,
          original
        )
      else
        local b = fsio.read(c.original)
        if a and b and fsio.lf(a) == fsio.lf(b) then
          message = ("%s is the conflict copy of a sync service of %s, with the same text: delete the copy"):format(
            file,
            original
          )
        else
          message = ("%s is the conflict copy of a sync service: it holds a change %s does not have; compare the two, take over what is missing, then delete the copy"):format(
            file,
            original
          )
        end
      end
      local owner = tasks[c.original]
      add(
        findings,
        "error",
        "sync-conflict",
        { area = name, path = c.path, id = owner and owner.id },
        message
      )
    end
    for _, p in ipairs(kept) do
      local t = tasks[p]
      -- a task was read already, its text with it; anything else is read here
      local damaged, text = t and t.damaged, nil
      if not t then
        text = fsio.read(p)
        -- a file that begins with a UTF-16 byte order mark (an attachment) has NUL bytes by its encoding
        damaged = text
          and fsio.is_damaged(text)
          and not (text:match("^\255\254") or text:match("^\254\255"))
      end
      if damaged then
        add(
          findings,
          "error",
          "file-damaged",
          t or { area = name, path = p },
          text
              and p == fsio.norm(vault.index_path(root, name))
              and index.is_generated(text)
              and "TASKS.md holds NUL bytes, as a half-written file does: it is generated, `index` writes it anew"
            or fsio.damaged_message(vim.fs.basename(p))
        )
      end
    end
  end
end

---A Git folder that a sync service copies along breaks sooner or later (two devices write its index and its refs).
---@param findings Tasks.Finding[]
---@param root string
local function sync_git_findings(findings, root)
  local git, service = sync_guard.synced_git(root)
  if git then
    add(
      findings,
      "warn",
      "sync-git",
      { area = "", path = git },
      ("the Git folder of the vault lies in the folder of a sync service (%s), which can break it: let Git or the service carry the vault, not both"):format(
        service
      )
    )
  end
end

---Run the checks (the body of `M.run`, outside the read scope).
---@param opts? Tasks.CheckOpts
---@return Tasks.CheckResult|nil result
---@return string|nil err
local function run_checks(opts)
  opts = opts or {}
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  -- one index of the vault's slugs for every bare `[[slug]]` wikilink of this run, not one per area. `shared`: the
  -- check changes no learning path and asks for them several times (their findings, competences, projects): the tree
  -- of one body is parsed once (`plans.parse`)
  local scan_opts = { root = root, link_resolver = wikilinks.resolver(root), shared = true }
  -- links into neighbour repos that are not checked out: one hint per repo at the end, not a warning per link
  local repos = absent_repos(root)
  -- every finished-id question of this run: one listing per area's Backlog, not a walk per id
  local is_finished = scan.finished_lookup(scan_opts)

  local names = {}
  if opts.area then
    if not vault.has_area(root, opts.area) then
      return nil, "unknown area: " .. tostring(opts.area)
    end
    names[1] = opts.area
  elseif opts.areas then
    for _, name in ipairs(opts.areas) do
      if not vault.has_area(root, name) then
        return nil, "unknown area: " .. tostring(name)
      end
      names[#names + 1] = name
    end
    table.sort(names)
  else
    for _, a in ipairs(vault.areas(root)) do
      names[#names + 1] = a.name
    end
  end

  -- Blockers are resolved against every open task, whichever area is checked. Every area is scanned ONCE here
  -- and the result is reused below (the per-area checks and the index check); scanning it again for each of
  -- those parsed every open task three times (466 tasks: 410 ms instead of ~170 ms).
  ---@type table<string, Tasks.Task>
  local open_ids = {}
  ---@type table<string, { tasks: Tasks.Task[], errors: string[]|string|nil }>
  local by_area = {}
  for _, a in ipairs(vault.areas(root)) do
    local tasks, errs = scan.area(a.name, scan_opts)
    by_area[a.name] = { tasks = tasks or {}, errors = errs }
    for _, t in ipairs(tasks or {}) do
      open_ids[t.id] = t
    end
  end

  local findings = {}
  local task_count = 0
  ---@type table<string, Tasks.Task[]>
  local finished_by_area = {}
  ---@type Tasks.Finding[]
  local hints = {}

  for _, name in ipairs(names) do
    local scanned = by_area[name] or { tasks = {} }
    local open, walk_errors = scanned.tasks, scanned.errors
    for _, e in ipairs(type(walk_errors) == "table" and walk_errors or {}) do
      add(findings, "error", "unreadable", { area = name, path = vault.tasks_dir(root, name) }, e)
    end
    -- through the cache the later checks read too (`requires`, `projects`): the Backlog is the bulk of the vault (6000
    -- of 7000 files), read once instead of twice. Its tasks are shared: read only.
    local finished, backlog_errors = require("tasks_nvim.backlog_cache").tasks(root, name)
    finished = finished or {}
    finished_by_area[name] = finished
    -- A Backlog that could not be read is reported: without it `duplicate-id` stays silent and a blocker that
    -- was finished looks dangling.
    for _, e in ipairs(type(backlog_errors) == "table" and backlog_errors or {}) do
      add(
        findings,
        "error",
        "unreadable",
        { area = name, path = vault.backlog_dir(root, name, "TASKS") },
        e
      )
    end
    local finished_ids = {}
    for _, t in ipairs(finished) do
      finished_ids[t.id] = t
      outcome_findings(hints, t, false)
    end
    for _, t in ipairs(open) do
      outcome_findings(hints, t, true)
      model_findings(hints, t)
    end
    task_count = task_count + #open + #finished

    local seen_slug = {}
    for _, t in ipairs(open) do
      if seen_slug[t.id] then
        add(
          findings,
          "error",
          "slug-conflict",
          t,
          "the same slug exists as a file and as a folder task: " .. seen_slug[t.id]
        )
      end
      seen_slug[t.id] = t.path
      -- a folder task's own `assets/` links are `asset-dangling`'s
      local text = fsio.read(t.path)
      -- an open task whose sections still hold the comments of the template: nobody wrote what it is about there
      local empty = text and model.template_placeholders_in(text) or {}
      if #empty > 0 then
        add(
          findings,
          "warn",
          "empty-template-body",
          t,
          ("the template comment is still in section(s) %s: write the section or delete the comment"):format(
            table.concat(empty, ", ")
          )
        )
      end
      -- every point of the acceptance is ticked and the task is still open: finished and never closed, or a point is
      -- missing (a parked task waits on purpose)
      if text and t.valid and t.status ~= "done" and t.status ~= "parked" then
        local acceptance = steps.acceptance(text)
        if acceptance.total > 0 and acceptance.ticked == acceptance.total then
          hints[#hints + 1] = {
            code = "acceptance-all-ticked",
            severity = "info",
            area = t.area,
            path = t.path,
            id = t.id,
            message = ("all %d acceptance point(s) are ticked and the task is %s: finish it (`tasks done`) or add what is left"):format(
              acceptance.total,
              t.status
            ),
          }
        end
      end
      link_findings(findings, t, "link-missing", function(l)
        return t.folder == true and mdlinks.is_asset(l.target)
      end, text, repos)
      -- a task's own `## Lernpunkte` (category learning or a tree promoted into it)
      if text and has_tree_heading(text) then
        local parsed = require("lib.nvim.markdown.frontmatter").parse(text)
        local body = parsed and parsed.body or text
        local off = select(2, text:sub(1, #text - #body):gsub("\n", ""))
        stray_findings(findings, t, lernbaum.parse(body), off)
      end
      if t.folder then
        for _, target in ipairs(dangling_assets(t)) do
          add(findings, "warn", "asset-dangling", t, "linked asset is missing: " .. target)
        end
        for _, asset in ipairs(unused_assets(t)) do
          add(
            findings,
            "warn",
            "asset-unused",
            t,
            "assets/" .. asset .. " is not linked from the task"
          )
        end
      end
      for i, msg in ipairs(t.errors) do
        add(findings, "error", t.error_codes[i] or "frontmatter-invalid", t, msg)
      end
      picture_findings(findings, t)
      for _, w in ipairs(t.warnings) do
        add(findings, "warn", "frontmatter-warning", t, "line kept but not understood: " .. w)
      end
      for _, h in ipairs(t.hints or {}) do
        add(findings, "warn", h.code, t, h.msg)
      end
      for _, p in ipairs(t.link_problems or {}) do
        add(findings, "error", p.code, t, link_problem_message(p))
      end
      if t.status == "done" then
        add(
          findings,
          "error",
          "done-in-roadmap",
          t,
          "status is done but the file is still in ROADMAP/tasks/ (tasks done moves it)"
        )
      end
      if finished_ids[t.id] then
        add(
          findings,
          "error",
          "duplicate-id",
          t,
          "a finished task with this id exists: " .. finished_ids[t.id].path
        )
      end
      for _, ref in ipairs(t.blocked_by) do
        local _, ref_slug = vault.parse_id(ref)
        if ref_slug then
          if ref == t.id then
            add(findings, "error", "blocked-by-self", t, "blocked_by names the task itself")
          elseif open_ids[ref] then
            if t.actor == "cdx" and model.actor(open_ids[ref]) == "me" then
              add(
                findings,
                "warn",
                "actor-cdx-waits-on-me",
                t,
                ("actor is cdx but it waits on %s, which only you can do"):format(ref)
              )
            end
          else
            if is_finished(ref) then
              add(
                findings,
                "warn",
                "blocked-by-done",
                t,
                "blocked_by " .. ref .. " is already finished"
              )
            else
              add(
                findings,
                "error",
                "blocked-by-dangling",
                t,
                "blocked_by " .. ref .. " does not exist"
              )
            end
          end
        end
      end
    end

    for _, t in ipairs(open) do
      -- `after` is a soft edge: it never blocks and a finished target is fine, but a name that exists nowhere is
      -- a typo and the task naming itself is a mistake.
      for _, ref in ipairs(t.after or {}) do
        local _, ref_slug = vault.parse_id(ref)
        if ref_slug then
          if ref == t.id then
            add(findings, "error", "after-self", t, "after names the task itself")
          elseif not open_ids[ref] and not is_finished(ref) then
            add(findings, "error", "after-dangling", t, "after " .. ref .. " does not exist")
          end
        end
      end
    end

    for _, t in ipairs(finished) do
      if t.status ~= "done" then
        add(
          findings,
          "error",
          "open-in-backlog",
          t,
          ("status is '%s' but the file is in Backlog/ (only done belongs there)"):format(
            tostring(t.status)
          )
        )
      end
    end

    local res, ierr = index.write_area(name, { root = root, check = true, scanned = scanned })
    local index_target = { area = name, path = vault.index_path(root, name) }
    if not res then
      add(findings, "error", "index-error", index_target, tostring(ierr))
    elseif res.action == "stale" then
      local why = {
        missing = "ROADMAP/TASKS.md is missing although tasks are open",
        outdated = "ROADMAP/TASKS.md is out of date",
        orphan = "ROADMAP/TASKS.md exists although no task is open",
      }
      add(
        findings,
        "error",
        "index-stale",
        index_target,
        (why[res.reason] or "ROADMAP/TASKS.md is stale") .. " (tasks index regenerates it)"
      )
    end
  end

  plan_findings(findings, open_ids, names, scan_opts, is_finished)
  -- an open task past its due date: a warning, never an error (a parked task waits on purpose)
  local today = opts.today or model.today()
  -- `ref-unknown`: the areas of the vault say what an id is, one cache resolves each id once
  local ref_areas = {}
  for _, a in ipairs(vault.areas(root)) do
    ref_areas[a.name] = true
  end
  local ref_cache = require("tasks_nvim.milestones").cache(root)
  local words = opts.ui_words
  if words == nil then
    words = M.ui_words_on(root)
  end
  -- a place in code a docmap map does not know (moved, renamed, gone): a hint, fail-open (no map: nothing to say)
  local with_code = {}
  for _, name in ipairs(names) do
    for _, t in ipairs(by_area[name] and by_area[name].tasks or {}) do
      if t.status ~= "done" and #(t.code or {}) > 0 then
        with_code[#with_code + 1] = t
      end
    end
  end
  if #with_code > 0 then
    local bases = opts.repo_bases or staleness.repo_bases({ root = root })
    for _, s in ipairs(code_places.stale(with_code, bases)) do
      hints[#hints + 1] = {
        code = "code-place-stale",
        severity = "info",
        area = s.task.area,
        path = s.task.path,
        id = s.task.id,
        message = code_places.stale_message(s),
      }
    end
  end
  for _, name in ipairs(names) do
    -- two open tasks of the area with nearly one title: a hint on the newer one (a suspicion, never a warning)
    for _, pair in ipairs(near_dup.pairs(by_area[name] and by_area[name].tasks or {})) do
      hints[#hints + 1] = {
        code = "title-near-duplicate",
        severity = "info",
        area = pair.b.area,
        path = pair.b.path,
        id = pair.b.id,
        message = near_dup.message(pair.a),
      }
    end
    for _, t in ipairs(by_area[name] and by_area[name].tasks or {}) do
      ui_findings(findings, hints, t, words)
      -- an open task whose index cell would stay empty: nothing of real text in the file (a body that starts with a
      -- pasted screenshot, or none at all)
      -- (a file that could not be read as a task has its error already: no hint on top)
      if t.valid and t.status ~= "done" and (t.summary or "") == "" then
        hints[#hints + 1] = {
          code = "summary-missing",
          severity = "info",
          area = t.area,
          path = t.path,
          id = t.id,
          message = "no one-line summary: set `summary:` or start the body with a sentence (the index cell stays empty)",
        }
      end
      -- an open task nobody classified: writing no `actor` stays allowed (TASKS-09), the hint only asks for the
      -- follow-up (`tasks list --actor=none`); a parked task waits on purpose
      -- (the same for `effort` and `value`; `prio` is never asked for: TASKS-09 leaves it out unless it is known)
      if t.valid and (t.status == "open" or t.status == "blocked" or t.status == "decision") then
        for _, field in ipairs(CLASSIFYING) do
          if t[field.key] == nil then
            hints[#hints + 1] = {
              code = field.key .. "-missing",
              severity = "info",
              area = t.area,
              path = t.path,
              id = t.id,
              message = field.message,
            }
          end
        end
      end
      -- a blocker due after this task begins: a hint (the plan may still work out; capability `late_blockers`)
      for _, late in ipairs(require("tasks_nvim.late").blockers(t, open_ids)) do
        hints[#hints + 1] = {
          code = "blocker-late",
          severity = "info",
          area = t.area,
          path = t.path,
          id = t.id,
          message = require("tasks_nvim.late").message(t, late),
        }
      end
      repeat_after_findings(findings, root, t, today)
      if t.status ~= "done" then
        ref_findings(findings, root, t, ref_areas, ref_cache)
      end
      if t.status ~= "parked" and model.is_date(t.due) and t.due < today then
        add(findings, "warn", "overdue", t, ("due %s is before today (%s)"):format(t.due, today))
      end
      local days = model.effort_days(t.effort)
      if t.status ~= "parked" and days and days > model.effort_days("L") and not t.plan then
        add(
          findings,
          "warn",
          "effort-without-plan",
          t,
          ("effort %s is over L: this belongs in a plan (`plan:`)"):format(t.effort)
        )
      end
    end
  end
  plan_file_findings(findings, open_ids, names, scan_opts, is_finished, repos)
  project_findings(findings, open_ids, names, scan_opts, is_finished, repos)
  meeting_findings(findings, hints, open_ids, names, scan_opts, is_finished, today, repos)
  contact_findings(findings, open_ids, names, scan_opts, is_finished)
  local path_fault = path_fault_of(scan_opts, is_finished)
  for _, calendar in ipairs(require("tasks_nvim.time_entries").CALENDARS) do
    time_findings(findings, names, scan_opts, today, calendar, path_fault)
  end
  path_findings(findings, open_ids, names, scan_opts, is_finished, hints, repos)
  requires_findings(findings, names, scan_opts)
  competence_findings(findings, names, scan_opts)
  milestone_findings(findings, open_ids, names, scan_opts, is_finished, today)
  promote_findings(findings, open_ids, names, scan_opts, is_finished, finished_by_area)
  sync_findings(findings, root, names, by_area, finished_by_area)
  view_findings(findings, root, names)
  if not opts.area then
    sync_git_findings(findings, root)
    area_group_findings(findings, root)
    local notes = require("tasks_nvim.notes")
    for _, doc in ipairs((require("tasks_nvim.reports").all(root))) do
      if doc.kind == "reference" then
        for _, pr in ipairs(notes.problems(doc, require("tasks_nvim.fsio").read(doc.path) or "")) do
          add(
            findings,
            "warn",
            pr.code,
            { area = doc.area, path = doc.path, id = doc.id },
            pr.message
          )
        end
      end
    end
    checklist_class_findings(findings, root)
    commit_link_findings(findings, root)
    time_types_findings(findings, root)
    marker_findings(findings, root)
  end
  claim_findings(findings, root, open_ids, names, opts.today or model.today())
  release_state_findings(findings, hints, root, names, today, opts.repos_dir)
  repo_hints(hints, repos)

  table.sort(findings, finding_less)
  table.sort(hints, finding_less)
  -- `warnings` counts every finding that is not an error (the gates and the JSON contract read it so); `infos` is
  -- the part of it at severity info, so the summary line can name them apart from the real warnings
  local errors, warnings, infos = 0, 0, 0
  for _, f in ipairs(findings) do
    if f.severity == "error" then
      errors = errors + 1
    else
      warnings = warnings + 1
      if f.severity == "info" then
        infos = infos + 1
      end
    end
  end
  return {
    findings = findings,
    errors = errors,
    warnings = warnings,
    infos = infos,
    areas = #names,
    tasks = task_count,
    ok = errors == 0,
    hints = hints,
  },
    nil
end

---One line that counts the findings of `code` per area (`<code>: N task(s) in M area(s): a 3, b 1`, most first,
---then by name), or `nil` when there are none. For a warning many old files share, so the log says where they are.
---@param findings Tasks.Finding[]
---@param code string
---@return string|nil line
function M.count_line(findings, code)
  local per, total = {}, 0
  for _, f in ipairs(findings) do
    if f.code == code then
      local area = f.area or "?"
      per[area] = (per[area] or 0) + 1
      total = total + 1
    end
  end
  if total == 0 then
    return nil
  end
  local names = vim.tbl_keys(per)
  table.sort(names, function(a, b)
    if per[a] ~= per[b] then
      return per[a] > per[b]
    end
    return a < b
  end)
  local parts = {}
  for _, name in ipairs(names) do
    parts[#parts + 1] = ("%s %d"):format(name, per[name])
  end
  return fsio.clean(
    ("%s: %d task(s) in %d area(s): %s"):format(code, total, #names, table.concat(parts, ", "))
  )
end

---`<path relative to the vault>  <code>  <message>`, forward slashes.
---@param finding Tasks.Finding
---@param root string
---@return string
function M.format(finding, root)
  local rel = fsio.norm(finding.path)
  if rel:sub(1, #root + 1) == root .. "/" then
    rel = rel:sub(#root + 2)
  end
  local tag = (finding.severity == "warn" and "warn ")
    or (finding.severity == "info" and "info ")
    or ""
  -- The message and the path carry text from the files (a status, a ref, a file
  -- name): a control character in them must not reach the terminal.
  return fsio.clean(("%s  %s%s  %s"):format(rel, tag, finding.code, finding.message))
end

---Run the checks. They only read, so they run in one read scope (`fsio.read_scope`): the many questions to the same
---folder, the marker file and the vault root are answered once (the vault gate read `tasks-vault.json` 4000 times
---and listed the vault root 2000 times without it).
---@param opts? Tasks.CheckOpts
---@return Tasks.CheckResult|nil result
---@return string|nil err
function M.run(opts)
  return fsio.read_scope(function()
    return run_checks(opts)
  end)
end

return M
