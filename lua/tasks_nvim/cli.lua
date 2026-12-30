---@module 'tasks_nvim.cli'
-- @scans-data: the folders it lists and the paths it names are task vaults, never the files of this plugin
---@brief Command-line front end of the task engine: `list`, `index`, `new`, `set`, `done`, `attach`, `folderize`, `check`, `template`, `areas`, `export`, `waits`, `release`, `releases`.
---@description
--- `run(argv, io)` parses one command line, calls the engine and prints plain,
--- tab-separated lines; it returns the exit code and never raises. The
--- headless entry `scripts/tasks.lua` is a three-line wrapper around it, so a
--- Claude session without a running Neovim creates and finishes tasks the same
--- way the editor commands will (rule R12).
---
--- Exit codes: 0 success; 1 a finding, a stale index in `--check`, or a failed
--- operation; 2 a usage error.
---
--- Key responsibilities:
---  - argument parsing (`--key=value`, `--flag`, `key=value` for `set`) with
---    unknown options reported instead of ignored
---  - one function per subcommand, each a thin call into `vault`/`scan`/`index`/
---    `mutate`/`check`
---
--- Not its job: any logic of its own about tasks. If something here grows a
--- rule, it belongs in the engine module it calls.

local check = require("tasks_nvim.check")
local contract = require("tasks_nvim.contract")
local history = require("tasks_nvim.history")
local index = require("tasks_nvim.index")
local model = require("tasks_nvim.model")
local model_rule = require("tasks_nvim.model_rule")
local done_flow = require("tasks_nvim.done_flow")
local estimate = require("tasks_nvim.estimate")
local contract_cli = require("tasks_nvim.cli_contract")
---@type Tasks.CliContractHelpers
local contract_helpers = {}
local lists = require("tasks_nvim.lists")
local quick_wins = require("tasks_nvim.quick_wins")
local fsio = require("tasks_nvim.fsio")
local agent_brief = require("tasks_nvim.agent_brief")
local mutate = require("tasks_nvim.mutate")
local questions = require("tasks_nvim.questions")
local next_pick = require("tasks_nvim.next_pick")
local plan_scope = require("tasks_nvim.plan_scope")
local claims = require("tasks_nvim.claims")
local claim_refs = require("tasks_nvim.claim_refs")
local plan_view = require("tasks_nvim.plan_view")
local scan = require("tasks_nvim.scan")
local staleness = require("tasks_nvim.staleness")
local vault = require("tasks_nvim.vault")
local waits = require("tasks_nvim.waits")

local M = {}

---@class Tasks.CliIO
---@field out fun(text: string)   # Written verbatim (callers add the newline).
---@field err fun(text: string)
---@field stdin? file*   # Where `-` reads from (default `io.stdin`).
---@field bytes? fun(text: string)   # Written as these bytes, line ends included (default `out`).

local setmode_declared = false

---Write `text` to stdout as these bytes. Windows writes stdout in text mode, where an LF becomes CRLF and the CRLF of a
---vCard or CSV would become CR CR LF: for this one write the descriptor is binary, then as it was. Without a way to
---switch it, the CR before an LF is left to the text mode.
---@param text string
local function stdout_bytes(text)
  if vim.fn.has("win32") ~= 1 then
    io.stdout:write(text)
    return
  end
  local has_ffi, ffi = pcall(require, "ffi")
  local before
  if has_ffi then
    if not setmode_declared then
      pcall(ffi.cdef, "int _setmode(int fd, int mode);")
      setmode_declared = true
    end
    io.stdout:flush()
    local called, prev = pcall(function()
      return ffi.C._setmode(1, 0x8000) -- _O_BINARY
    end)
    if called and prev ~= -1 then
      before = prev
    end
  end
  if not before then
    io.stdout:write((text:gsub("\r\n", "\n")))
    return
  end
  io.stdout:write(text)
  io.stdout:flush()
  pcall(function()
    return ffi.C._setmode(1, before)
  end)
end

---@type Tasks.CliIO
M.stdio = {
  out = function(text)
    io.stdout:write(text)
  end,
  err = function(text)
    io.stderr:write(text)
  end,
  bytes = stdout_bytes,
}

local USAGE = [[
usage: tasks <command> [args]          (bin/ of the checkout on the PATH: bin/tasks, bin/tasks.cmd)
       nvim -n -i NONE --headless -u NONE -l <checkout>/scripts/tasks.lua <command> [args]
                                        (the same in any shell without bin/ on the PATH)

commands:
  list [<area>|<area>,<area>,...] [--status=a,b] [--prio=1,2|<=2] [--effort=S,M|<=M|>=XL] [--kind=k] [--tag=t] [--no-tag=a,b]
       [--category=c,d] [--severity=high,critical] [--value=4,5|>=4] [--actor=cdx,me,pair,none]
       [--waits-for=key,key|none] [--outcome=learned,seen,not-applicable|none] [--ci=pending,green,red|none]
       [--stale=<days>|refs] [--stale-refs] [--blocked] [--reminders] [--ready|--waiting] [--unestimated] [--quick-win]
       [--missing=prio,effort,value] [--overdue] [--due-before=YYYY-MM-DD] [--starts-after=YYYY-MM-DD]
       [--sheet=red,stale,never,inbox,manual,green,unknown|any|none]
       [--claimed=own,foreign,none] [--model=opus,sonnet,none]
       [--sort=default|prio-effort|severity|frecency|roi|due|created-desc|created-asc|updated-desc|updated-asc|remind|title]
       [--group-by=area] [--format=tsv|ids|json] [--done]   open tasks, sorted; one line each
       (--format=json: the tasks.list document in plan order or that of --sort, with [--limit=1..100] [--offset=N]; --done: the finished tasks,
        with [--machine=a,b|none] those of these machines, see `machines`)
       (<area>: an area, an area group, or a comma list of them (`list streamtap,takt,pult`), as for plan and estimate;
        --effort=>=XL / >=5d: at least that much, sizes and days on one scale (XL is 5d);
        --missing: a task that lacks any of these (prio stays optional; `check` says nothing about it);
        --no-tag=a,b: leave out every task carrying one of these tags (e.g. needs-live-test); with --tag both apply;
        --group-by=area: a line `# <area>  <n> tasks  <days> d from <n>` before the tasks of each area, the order of
        --sort inside it; with json the document carries `groups`)
       (categories: @CATEGORIES@; --category=bug also finds kind=bug;
        --sort=prio-effort: small first within a prio; --sort=severity: critical first;
        --sort=roi: most value per effort first, tasks without value or effort last;
        --sort=created-desc|created-asc|updated-desc|updated-asc: by that date, a task without it last either way;
        --sort=remind: next reminder first, without one last; --sort=title: alphabetical, regardless of case;
        --actor=me also finds status=decision and the tag needs-user; none = nobody classified it;
        --sort=frecency: what the dashboard opened or changed most, from the frecency file;
        --waits-for: the parked tasks that wait for one of these keys (`waits_for:`), none = parked without a reason)
       (--ready: nothing open blocks it; --waiting: an open blocker; --unestimated: no effort or no value;
        --quick-win: value and effort at the quick-win thresholds, see `quickwins`;
        --reminders: a reminder (`remind:`) that is due, its date is today or earlier;
        --overdue / --due-before=<day>: the `due:` date is before today / before that day; --starts-after=<day>: the
        `start:` date is after it; a task without the date never matches; --sort=due: earliest due first, undated last;
        --sheet: the state of the test-sheet block testing.nvim wrote into the task, its worst sheet (inbox:
        green and waiting for your judgement), any: a task with the block, none: a task without it; nothing is run;
        --claimed: own: a valid claim of this name (`claim`), foreign: of somebody else, none: free or expired;
        --model: the tasks that recommend exactly one of these families (`model:`), none = without a recommendation)
  plan-new <area> <title> [--slug=s] [--areas=a,b] [--target=<id>] [--phases=a,b,c] [--gate=hard] [--summary=text] [--links=url,url] [--icon=<emoji|assets/x.svg|word>] [--cover=assets/x.png] [--release=<repo>@<target>,...] [--template=learning]
                                          create ROADMAP/plans/<slug>.md; tasks join it with plan=<id> phase=<word>;
                                          without --slug the slug is the title, cut at a word boundary
  project-new <area> <title> [--slug=s] [options as plan-new] [--requires=id,id] [--requires-gate=soft|hard] [--release=<repo>@<target>,...]
                                          create ROADMAP/projects/<slug>.md; plans join it with project=<id>, learning
                                          paths with path-new --project=<id>; --requires names the learning paths
                                          and projects it builds on (gate soft: a note; hard: not finished before
                                          them; set later with set <id> "requires=[a/b,c/d]"); --template=learning writes a
                                          curriculum: goal and competence target, ## Lernpfade with the generated
                                          table of its paths (refreshed by projects --of=<id> --write=<file>), ## Takt,
                                          definition of done (no stages are proposed)
  path-new <area> <title> [--slug=s] [--areas=a,b] [--target=<id>] [--project=<id>] [--plan=<id>] [--phase=<stage>] [--requires=id,id] [--requires-gate=soft|hard] [--tags=a,b] [--status=planning|doing|parked] [--summary=text] [--links=url,url] [--icon=...] [--cover=assets/x.png] [--template=learning] [--no-index] [--dry-run] [--commit] [--commit-message=text]
                                          create the learning path ROADMAP/paths/<slug>.md (no stages; its tree goes
                                          into ## Lernpunkte); --template=learning writes the sections of a learning path;
                                          --tags=not-on-workstation (or on-workstation) goes to every task promoted
                                          from the path; --requires as project-new; --no-index is accepted (a new
                                          path changes no index); --plan names the plan it prepares, --phase the
                                          stage there (without --plan: the stage in its project)
  path-new <area> --from=<draft.md> [--slug=s] [--dry-run]
       (a point `{promote effort=S tags=a,b after=id}` becomes a task with the path)
                                          the whole path from a draft file: checked as check checks a path (keys,
                                          marks, XP, arrows, links, levels, images), written only when nothing is
                                          wrong; every finding names the draft's line and its code (exit 1, nothing
                                          written); --dry-run says what would be made and writes nothing;
                                          images and badges (assets/...) beside the draft are copied along
                                          (the path becomes a folder)
  badge-new <area>/<slug>                 put the standard badges bronze, silber, gold and siegel (SVG) into
                                          assets/badges/ of a learning path (it becomes a folder); one that is
                                          there already is kept; prints lines to copy into ## Level
  path <area>/<slug> [--machine=private|workstation|wsl|env|all] [--format=text|json]  the XP overview of a learning path: points (all, open, without XP), XP in
                                          all and per stage (a root of ## Lernpunkte), and for each level the point
                                          at which it is reached when the points are learned in their order; the
                                          optional points ({optional} on a node) apart: they count for no level in
                                          percent and not for the path being done, their XP once earned do
                                          {safety} points come first (`safety` lines); --machine lists only the open
                                          points that may be practised on that machine (`todo`) and says how many
                                          are hidden (`hidden`); `env` reads NVIM_MACHINE_ROLE (empty/default: private); without --machine the text output filters by that role (--machine=all shows every point; JSON stays whole)
  point <area>/<slug> <key|#n> [--state=open|learned|seen|dropped|blocked] [--result=text] [--reason=text] [--h=8-10] [--done-h=2] [--ack]
                                          change one learning point of a path (the operation node_set); seen and
                                          dropped need a reason; closing (learned, seen) a point on or under a
                                          {safety} mark needs --ack: you read it; --result=<text> writes the
                                          **Ergebnis:** line of the point's exercise block (an exercise with a
                                          **Nachweis:** is learned only with it; both in one call); --h / --done-h: the planned
                                          and taken hours ({h=}, {done_h=}; "" removes); a generated ## Zeitplan follows
  path <area>/<slug> --verify [--yes] [--point=<key>] [--cwd=<dir>] [--write] [--dry-run] [--on-workstation]
                                          print the `Prüfung:` commands of the {check} points; run them only with --yes
                                          or --point; --write ticks the passed ones
  path <area>/<slug> --schedule [--write]
                                          the table of ## Zeitplan made from the tree: each point with planned hours
                                          ({h=8} or {h=8-10}; {done_h=9} the hours it took), its result (the child
                                          Nachweis:/Aufgabe:/Ergebnis:) and its state; --write puts it into the file
                                          between <!-- GENERATED:schedule start/end --> (a hand-kept table gives way)
  learn next [<area>] [--machine=private|workstation|wsl|env|all] [--n=N] [--paths=id,id] [--format=tsv|json]
                                          the next points of the running learning paths (status doing or a point
                                          learned or seen; an idle one of a project with status doing too): per
                                          path the first N (3) open points in their order that are not blocked, not
                                          optional and, with --machine, may be practised there; a line per point
                                          (path, #key, stage, label, safety)
  learn notes [<text>] [--kind=note|link|image] [--area=a,b] [--paths=id,id] [--done] [--limit=N] [--format=tsv|json]
                                          the notes, links and images of the learning points of all paths, those
                                          whose label, note or link contain <text> (any case); --done adds the
                                          finished paths; a line per point (path, #key, state, label, note or link)
  learn evidence [<area>] [--competence=<id>] [--paths=id,id] [--done] [--format=tsv|json]
                                          the evidence of the learning paths: points whose label starts with
                                          Nachweis:, Aufgabe: or Ergebnis: ({for=t4}: the stage it proves); --done
                                          adds the finished paths; a line per point (path, #key, state, stage, label,
                                          link)
  learn history [<area>] [--since=YYYY-MM-DD] [--until=YYYY-MM-DD] [--step=day|week|month] [--paths=id,id] [--format=tsv|json]
                                          what the series of the learning figures says (written by history record
                                          and index into _Telemetry/history/learn-YYYY-MM.jsonl, from its first day
                                          on): per step points learned, seen, dropped, XP, hours and learning days,
                                          and the streak of learning days; --format=json adds per path the day each
                                          level was reached and each reward granted, the pace and the forecast
  learn questions [<area>] [--all] [--paths=id,id] [--format=tsv|json]
                                          the questions of the self checks (## Selbstcheck) that are due today, over all
                                          paths, finished ones too; --all every question; a line per question (path,
                                          key, state, day it comes again, last answer, text)
  learn answer <path> <key> --known|--missed
                                          write down whether a question was known: missed, it comes again the next day,
                                          known after 1, 4 and then every 12 weeks; the last answer of a day counts
  learn export --to=<folder> [--area=a,b] [--paths=id,id] [--remove=word,word] [--dry-run]
                                          the study time and the learning paths (open and finished) with their files
                                          as a vault of its own in an empty folder; the vault stays as it is. Cases
                                          (sap-/cs-<n>, CS<n>, INC<n>, a bare number of 6 to 10 digits) become
                                          (removed), --remove takes more words (a customer, SWAT for SWAT-5797); a
                                          link out of the export becomes its label. left-out names each, mentioned
                                          counts what only looks like a ticket and stays; read it before you pass it on
  competences [<area>] [--format=tsv|json]
                                          the competences (<area>/ROADMAP/competences/<slug>.md): id, stage in
                                          theory (T) and practice (P), targets in 12 and 24 months, the learning
                                          paths that name it (competence: in the path), title; a broken file warns
  topics [--format=tsv|json] | topics --write=<area>/<project>
                                          the topic map: per word of topics.json its paths and progress, gaps marked;
                                          --write renders it between the GENERATED:topics marker lines of a project
  paths [<area>] [--project=<id>] [--topic=<word>] [--format=tsv|json]
                                          the learning paths: id, status, points, open points, progress in percent
                                          (of the XP, else of the points), title; --project: the paths of a project,
                                          the finished ones too (status done, 100 %)
  milestone-new <area> <title> [--due=YYYY-MM-DD] [--includes=<id>,<id>] [--close=manual] [--status=planning|doing|parked] [--summary=text] [--slug=]
                                          create the milestone ROADMAP/milestones/<slug>.md over tasks, plans,
                                          projects, paths and meetings of this vault; reached when they are all done
  milestones [<area>] [--format=tsv|json]  the milestones: id, status, due, progress (members done/all), title
  meeting new <area> <title> --date=YYYY-MM-DD [--time=HH:MM] [--end=HH:MM|--duration=45m] [--location=]
              [--online=url] [--tasks=a/b,c/d] [--notify=-15m,-1d@18:00] [--tags=] [--overlap=ok]
              [--prep] [--prep-title=] [--quick="<line>"] [--dry-run]
                                          make <area>/MEETINGS/<slug>.md (slug: title and date); --quick reads one
                                          line ("Mo 14:00-15:00 Sync @teams https://... #area/task !-15m"), the
                                          options win over it
  meeting set <id> --<field>=<value>      change a field (an empty value removes it); status planned|cancelled
  meeting close <id> [--result="<text>"]  done, at any time; the result goes into ## Ergebnis
  meeting followups <id> [--n=] [--area=] make tasks of the follow-ups (refs: the meeting; the id behind the line)
  meeting attend <id> <n|name> [--absent] tick (untick) a participant
  meeting show <id> [--format=json]       the meeting with participants and follow-ups (tasks.meeting)
  meeting parse "<line>"                  what the quick capture reads from a line (JSON; nothing written)
  meetings [area] [--since=] [--until=] [--task=<id>] [--format=json]
                                          the meetings of a window (default: 30 days back, 90 ahead)
  contact new <area> <name> [--org=] [--role=] [--emails=a@x,b@y] [--phones=+43...] [--tz=Europe/Vienna]
              [--tags=] [--slug=] [--dry-run]
                                          make <area>/CONTACTS/<slug>.md (slug: the name)
  contact set <id> --<field>=<value>      change a field (an empty value removes it): name, org, role, emails, phones, tz, tags
  contact delete <id> [--dry-run]         delete the contact file (the answer carries the way back)
  contact show <id> [--format=json]       the contact with its text and notes (tasks.contact)
  contacts [area | --area=<area>] [--tag=] [--org=] [--format=json]
                                          the contacts by name (tasks.contacts); no message names a mail or a number;
                                          --area= lists an area named import or export
  contacts import <file> --area=<area> [--as=vcf|csv] [--delimiter=,|;|tab] [--dry-run] [--lang=de|en] [--format=json]
                                          make contacts of a vCard (3.0, 4.0) or CSV file; a mail already held is a
                                          duplicate: reported, never overwritten; what has no field is named
  time [list] [area] [--since=] [--until=] [--type=] [--tag=] [--source=] [--calendar=work|study] [--format=json]
                                          the calendar entries that are no meetings (default: today), then the minutes
                                          per type (tasks.time_entries); --calendar=study: the private study time
  time stats [area] [--since=] [--until=] [--month=YYYY-MM] [--by=day|week|month|year] [--format=json]
                                          the figures of a window (default: this month to today, by week; --month: that
                                          whole month): work and minutes per type per period, then tags, projects, cases (tasks.time_stats)
  time summary [area] [--month=YYYY-MM] [--since=] [--until=] [--by=project|case] [--format=json]
                                          the hours of a window (default: this month) per project (default) or per case
                                          kind and flow (--by=case): name, hours, number of entries (tasks.time_stats)
  time paths [area] [--since=] [--until=] [--format=json]
                                          the time per learning path and point (default: this month to today): from the
                                          work time, from the private study time, and the sum (tasks.time_by_path)
  time gaps [area] [--since=] [--until=] [--format=json]
                                          the stretches between the entries of a day no entry covers (default: today)
  time log <area> "[HH:MM] <title> [beginnen] [#tag]" [--date=<YYYY-MM-DD>] [--type=] [--calendar=work|study] [--dry-run]
  time add <area> <YYYY-MM-DD> <HH:MM-HH:MM|HH:MM-|-HH:MM|all-day> <type>[/<reason>] ["<title>"] [--tags=a,b] [--note=] [--path=<area>/<slug>(#<key>)] [--point=<key|#n>] [--project=<slug>] [--case-kind=sap|cs] [--case-flow=handover|fts] [--calendar=work|study] [--dry-run]
                                          add an entry to <area>/TIME/<day>.md, with --calendar=study to the study time
                                          (<area>/STUDY/<day>.md, id <area>/STUDY/<day>#<n>, never work time); types: work, meeting, customer_call, internal_call, online_meeting, training, online_training, administrative, break, lunch_break, away,
                                          absence (vacation, sick, holiday, comp_time), pto, vacation, paid_absence, unpaid, travel, note,
                                          and those of the vault (time-types.json);
                                          --path: the learning path, or its point, the time was spent on; --point
                                          beside a --path without #<key> names the point by key or position (#3) and
                                          gives it a key when it has none
  time set <area>/<YYYY-MM-DD>#<n> [--time=HH:MM-HH:MM|HH:MM-|-HH:MM|all-day] [--start=HH:MM] [--end=HH:MM] [--type=<type>|absence/<reason>] [--title=] [--tags=a,b] [--note=] [--path=] [--project=<slug>] [--case-kind=sap|cs] [--case-flow=handover|fts] [--point=<key|#n>] [--dry-run]
                                          change an entry; --end closes an open one, --start an open beginning; an empty --title=, --tags=,
                                          --note=, --path=, --project=, --case-kind= or --case-flow= removes it
  time remove <area>/<YYYY-MM-DD>#<n> [--dry-run]
                                          remove an entry (the answer carries the way back)
  time types [--format=json]              the types and categories of the entries, built-in and of the vault (tasks.time_type_list)
  time type add|set|remove <name> [--category=] [--label-de=] [--label-en=] [--mark=] [--counts-as-work=yes|no] [--reduces-target=yes|no] [--hidden=yes|no] [--at=<n>] [--dry-run]
  time category add|set|remove <name> [--counts-as=work|break|absence|none] [--label-de=] [--label-en=] [--colour=1..12] [--hidden=yes|no] [--at=<n>] [--dry-run]
                                          a type or category of the vault (time-types.json); a built-in one takes only
                                          --hidden; what is used is not removed; an empty value takes a field away; a
                                          note says how many entries count otherwise afterwards
  time export [area] --from= --to= [--calendar=work|study|meetings|tasks] [--titles=full|busy] [--tz=] [--out=<file>] [--format=json]
                                          one calendar of the window as an iCalendar file (tasks.time_export_ics):
                                          the work time (default), the private study time, the meetings or the open
                                          tasks with a date (due, a reminder with an hour); titles only, or all of
                                          them as busy; open entries are left out
  time read <file.ics> [--from=] [--to=] [--tz=] [--type=] [--reason=] [--source=] [--format=json]
                                          the entries of an iCalendar file, nothing written (tasks.time_ics); --from
                                          and --to give the days and read a repeating event in them
  time import <file> --area=<area> [--dry-run] [--format=json]
                                          the entries of a time-blocks/1 file, by key: a second run changes nothing, an
                                          entry changed by hand stays (named as a conflict); an iCalendar file (.ics)
                                          is refused: another program's calendar is an overlay, never vault data
  contacts export --format=vcf|csv [<area>] [--tag=] [--org=] [--version=3|4] [--delimiter=] [--bom] [--raw] [--out=<file>]
                                          the contacts as one vCard or CSV text (stdout, or the file); a CSV cell that
                                          starts like a spreadsheet formula gets a leading ' (--raw: written as is)
  decision add <area> "<title>" --question=<q> --option=<a> --option=<b> --chosen=<n> --why=<text>
      [--effect=<what it means> per option, same order] [--task=<area>/<slug>] [--ref=repo@sha ...]
      [--weight=important|normal] [--irreversible] [--by=<name>] [--dry-run]
                                          record what a session decided (2 to 6 options, --chosen is what was done)
  decision list [area] [--open] [--since=8h|2d] [--format=json]
                                          newest first; --open: nobody answered yet (tasks.decisions)
  decision show <area>/dec/<name>         one decision with its options, the effects and the version (etag)
  decision answer <id> --ok | --option=<n> [--text=] | --other=<text> [--follow="<title>"] [--if-match=] [--dry-run]
                                          the word of the person; an answer that differs leaves a follow-up (a note
                                          on the open task, else a new one) and undoes nothing; "later" is no answer
  note-new <area> --title=<text> [--tags=a,b] [--slug=<slug>] [--dry-run]
                                          make a note, a reference work of the area (spanning areas: ALL); never
                                          overwrites
  notes-index [area] [--dry-run]          write the table of an area's notes (ROADMAP/nachschlagewerke/README.md),
                                          of every area without one; a README.md of your own is never overwritten
  reports [area] [--kind=report|reference] [--tag=<tag>] [--search=<words>] [--format=json]
                                          the reports (ROADMAP/reports) and reference works (ROADMAP/nachschlagewerke),
                                          by area, newest first: id, day, kind, title (tasks.reports)
  report <area>/<name> [--format=json]    the text of a report and the references in it that lead somewhere: tasks
                                          (open or finished), reports, files of the vault, commits, rules (tasks.report)
  report-named-by <area>/<name> [--finished] [--format=json]
                                          the documents and open tasks whose text names a report: kind, id, day or
                                          status, title (tasks.report_named_by)
  rule <ID> [--format=json]               a rule of the rules-vault (setting reports.rules_vault or $RULES_VAULT) by
                                          its id: id, ruleset, title, then its text (tasks.rule)
  plan-close <area>/<slug> [--commit] [--commit-message=text]
                                          finish a plan by hand (refused while a member task is open); the project it
                                          belongs to is finished after it when nothing else holds it open
  project-close <area>/<slug> [--commit] [--commit-message=text]
                                          finish a project by hand (refused while an own task, or an open plan or
                                          learning path that is not parked, is left)
                                          new, path-new, plan-close, project-close and reopen take --commit as done
                                          does: without it a line `commit-paths` lists the files they wrote
  plan [<area>] [--for=<id>|--plan=<id>] [--project=<id>] [filters as for list] [--ready] [--with-steps] [--format=md|tsv|ids]
       [--write=<file> [--scope=<name>] [--check] ]   replace only the generated block of a document
                                          stages, ready tasks, decisions by leverage, critical path
                                          (--for: the task and everything that has to be finished before it)
  next [<area>] [--n=3] [--actor=cdx|me|pair|none] [--not-category=a,b] [--no-tag=a,b] [--model=m|none] [--format=text|json]   the best ready tasks, with the reason
                                          (--model: only the tasks recommended for this family OR without a
                                          recommendation; none: only without; unlike `list --model`, which is exact)
                                          (--not-category: leave the ready tasks of these categories out, e.g. learning;
                                          --no-tag: leave the ready tasks carrying one of these tags out, e.g. needs-live-test)
  next [<area>] --machine=<id>|here [--n=8] [--why] [--format=text|json|list]   the ready tasks that suit one of your
                                          machines (--actor: cdx unless you say another), by the file
                                          $TASKS_MACHINES_FILE, else <config>/tasks/machines.json; claimed tasks are left out;
                                          --why: every other open task with the reason; --json: --format=json;
                                          --format=list: a list to send to a machine without the vault, never with anything
                                          of an area that is not public
  call <method> [--params=<json>|-] [--pretty]   the machine contract (tasks-export/1): hello, snapshot, list, task, next,
                                          areas, done_preview and ops (the write door); `-` reads the JSON from stdin; the document
                                          on stdout, a tasks.error on failure (exit 1, 2 for a bad request)
  --capabilities                          the handshake document (call hello)
  show <area>/<slug> [--format=text|json]   one task (also a finished one): fields, readiness, body
  plans [<area>] [--tree]                 the plan files: id, status, location, title (--tree: under their project,
                                          indented, projects first with what they add up to)
  plan-stats <area>/<slug> [--format=tsv|json]
                                          how a plan grew (also a finished one): its tasks at the start (the day its
                                          file was first committed), those that came later, and how many are done,
                                          begun and open, per stage; from the git history of the vault (without one:
                                          the figures of today)
  projects [<area>]                       the project files: id, status, location, title, plans finished/all, tasks
                                          finished/all, days still open, learning paths finished/all and their mean
                                          progress (paths 1/4 40 %); an overview project (set <id>
                                          "includes=[a/b,c/d]") counts the paths of the projects it includes too,
                                          and the line says "includes ..." or "part of ..."
  projects --of=<id>                      print the overview table of one project (add --write=<file> to put it into a block)
  order <area> [--variant=default|quick] [--first-plan=<area>/<plan>] [--actor=cdx|me|pair|none] [--format=json]
                                          the open tasks in working order (edges first, then prio, the place set by hand,
                                          value per effort); what cannot be started is listed apart with the reason
  estimate [<area>] [--for=<id>] [filters as for list]   sums of effort and value, what is missing, quick wins
  list|plan|estimate @<name> [more options]   run a named list (see `lists`); options you give override its own
  lists [save <name>|delete <name>|rename <old> <new>|show <name>] [filters] [--sort=] [--area=] [--desc=]
                                          the named lists (built in, saved, from setup({ lists })); `save` stores the
                                          filters you give under a name, `delete` / `rename` change saved lists only
  quickwins [<area>] [--status=a,b] [--prio=..] [--kind=k] [--tag=t] [--no-tag=a,b] [--category=c,d] [--actor=..] [--stale=..] [--plan=<id>]
       [--min-value=1..5] [--max-effort=XS..XL|0.5d] [--format=tsv|md|ids] [--by-actor] [--paths] [--report=<file>]
                                          the quick wins (value >= 4 and effort <= S, both written; thresholds from
                                          setup({ quick_wins })), best return first, plus the small tasks that miss a
                                          value; default status open,doing,decision. --report writes the Markdown
  index [<area>] [--check]                (re)write ROADMAP/TASKS.md; --check only reports
  index [<area>] --staged --check         whether the staged TASKS.md of the area (none: of every area with a staged
                                          change below ROADMAP/) is the one its staged tasks render to; reads only
                                          those areas, writes nothing; `stale<TAB>...` and exit 1 when not
  index <area> --staged                   build it from the staging area and stage it; the working tree stays as it
                                          is, so another session's uncommitted tasks stay out of the commit;
                                          lists the staged files of the area (`staged<TAB><path>`) and refuses a
                                          staging area with a conflict; notes when the tree keeps another index file (do not `git add` that one)
                                          index without an area also writes down the figures of today when the vault
                                          keeps a series (_Telemetry/history exists); --no-history leaves that out
  commit <path>... --message=<text> [--push] [--attempts=n] [--dry-run]
                                          commit only these paths of the vault (files or folders, deletions and the
                                          moves of done included) with the TASKS.md and Backlog README of the areas
                                          they touch, generated from that commit, from a staging area of its own:
                                          another session's staged files stay staged and out; signed when
                                          commit.gpgsign is set; runs the pre-commit and commit-msg hooks (a refusal
                                          stops it; not with --dry-run); --push then pushes that commit as `push <sha>` does,
                                          but never rebases the main checkout (sync<TAB>skipped); when the push
                                          fails the commit stands and exit 1 names the command to try again
  push [<sha>...] [--attempts=n] [--dry-run] [--sync|--no-sync] [--with-parents]
                                          push your own commits from a throwaway worktree on origin/main: the given
                                          ones (together or not at all; one that builds on a commit origin/main does
                                          not have is refused with the missing ones and the command that names them,
                                          --with-parents takes them along and names them), else every local commit by your user.email
                                          whose patch origin/main does not have (left-out names the rest; a commit
                                          that cannot be picked is skipped and named, the others still go out; a
                                          stale TASKS.md the pre-commit hook refuses is rendered anew), so the pre-push hook
                                          sees only what goes out; a conflict in a generated file (TASKS.md,
                                          Backlog/README.md, history jsonl) is solved by rendering/union, one in a
                                          task file field by field (updated: the later date), any other conflict
                                          names the file and the fields both sides changed; a rejected push starts again (default 5 times);
                                          then a linked worktree is rebased onto origin/main; the main checkout, which other
                                          sessions work in, only with --sync (--no-sync leaves both);
                                          never --no-verify. Prints `pushed <sha>`, `synced` and notes
  merge-driver install|status             git's merge driver for the generated TASKS.md (merge.tasks-index.driver, plus
                                          the lines in the vault's .gitattributes): a conflict in it is none; the
                                          next index render makes it right. `install` writes the git config of this
                                          repository (per machine) and the missing .gitattributes lines (uncommitted)
  merge-driver %O %A %B %P                what git runs: three-way merge by lines, ours kept when that conflicts
  hook install|status                     the vault's pre-commit hook (<git-common-dir>/hooks/pre-commit): refuses a
                                          commit whose staged TASKS.md is stale (index --staged --check); never
                                          overwrites another pre-commit hook: where the files of hooks/pre-commit.d
                                          run too (global hooks folder, or a call in that hook) the check goes there,
                                          else exit 1 with the line to add. Beside it the pre-rebase hook: in the
                                          shared checkout (not a linked worktree) git rebase and a pull that rebases
                                          are refused with a pointer to tasks push (a fast-forward pull does not
                                          rebase and is not caught: a post-merge hook warns after it); install sets
                                          pull.rebase=true. Lines pre-rebase|post-merge<TAB><state><TAB><file> and
                                          pull.rebase<TAB>...; status exits 1 unless all three hooks are installed
                                          and a pull rebases
  activity [<area>] [--since=YYYY-MM-DD] [--until=YYYY-MM-DD] [--by=day|week|session] [--gap=60] [--commits] [--machine=a,b|none] [--format=tsv|json]
                                          tasks made and finished per day or week (a week from Monday), the balance
                                          (finished minus made), the effort of both and the lead time (median, p90,
                                          days; tasks without created counted, not guessed); default: last 90 days;
                                          --commits: also the commits of the vault per row (reads the git history);
                                          --machine: finished, effort and lead time of these machines only, the
                                          balance stays that of all
  history [<area>] [--since=YYYY-MM-DD] [--until=YYYY-MM-DD] [--resolution=day|week] [--format=tsv|json]
                                          the overview figures over time (open, ready, with value, ...; default: the
                                          last 90 days); '-' is a day before the first row, '*' a day with a row
  history record [--dry-run]              write down the figures of today: one row per area whose figures changed
                                          (and one per learning path whose figures changed, learn-YYYY-MM.jsonl)
                                          (<vault>/_Telemetry/history/YYYY-MM.jsonl, made on the first run)
  history backfill [--since=..] [--until=..] [--dry-run]
                                          fill the days before today that have a commit and no row from the history
                                          of the vault's repository (rows marked src: git; the repository is not touched)
  migrate-actor [<area>] [--write]        propose actor=me for tasks that wait for you (status decision, tag
                                          needs-user) and leave every other task EMPTY; dry run unless --write
  new <area>[,<area>...] <title> [--kind=k] [--prio=1..3] [--effort=XS..XL|0.5d] [--value=1..5] [--xp=N] [--actor=cdx|me|pair] [--model=fable|opus|sonnet|haiku|gpt|gemini|local] [--after=id,id] [--order=2.5] [--plan=id|--project=id] [--phase=word] [--touches=plan,plan] [--created=YYYY-MM-DD] [--tags=a,b]
       [--category=c,d] [--scope=a,b] [--severity=low|medium|high|critical] [--due=YYYY-MM-DD] [--start=YYYY-MM-DD] [--repeat=8w|1w,4w,12w] [--repeat-from=done|due] [--repeat-after=<id>|<path id>#<key>] [--refs=path,repo@sha] [--links=https://...,...]
       [--code=[repo:]path[#name],...]
       [--summary=text] [--slug=slug] [--status=s] [--waits-for=key] [--outcome=learned|seen|not-applicable] [--reason=text]
       [--icon=<emoji|assets/x.svg|word>] [--cover=assets/x.png]
       [--context=text] [--acceptance=text] [--notes=text]
       [--lang=de|en] [--folder] [--commit] [--commit-message=text]
                                             create a task file (--lang: body headings;
                                               --context/--acceptance/--notes: the text of the section, one
                                               checkbox per line of --acceptance; beside them an empty section
                                               keeps no template comment;
                                               --folder: a folder task that can hold assets;
                                               --waits-for: created parked, waiting for that key;
                                               scopes: @SCOPES@)
  set <area>/<slug> key=value ... [--by=<name>] [--force --note=<why>]
                                          change frontmatter (empty value removes the key); waits_for=<key> parks
                                          the task with that reason, any other status drops the reason again; on a
                                          finished task (Backlog/) only commits refs tags ci remind* worked_on
                                          finished_on change, in place
                                          (status: tasks reopen); an id
                                          of a learning path, plan or project (no open task of that id) changes its
                                          file: title status areas target project links icon cover tags (a path),
                                          phase_order gate (a plan), phase (a plan, a path), plan (a path), project_kind=learning (a project of
                                          learning paths), release (a plan or project:
                                          <repo>@<major|minor|patch|vX.Y.Z>,..), as path_set / plan_set / project_set
  waits [<area>] [--format=tsv|json]      what the parked tasks wait for: per `waits_for` key the number of tasks
                                          and their areas, then the parked ones without a reason and the total
                                          (json: the tasks.waits document)
  release-notes <repo>@<vX.Y.Z> [--format=tsv|json] [--repos-dir=path]
                                          the tasks whose commits= lie between the previous release tag and this
                                          one, and the plans and projects whose release: names it (exit 2 without
                                          a checkout or the tag)
  releases [<area>] [--format=tsv|json] [--repos-dir=path]
                                          where the `release:` of every plan and project stands: per target the
                                          state (tagged, due, open, unchecked), the tag that fulfils it and the tag to
                                          make, from the tags of the checkout $REPOS_DIR/<repo> (or --repos-dir);
                                          no checkout is `unchecked` (json: the tasks.release_state document)
  merge <target-id>|--new=<area> "<title>" <id> <id> ... [--dry-run] [--by=name] [--force --note=text] [--no-index]
                                          fold acceptance tasks into one collection round (a Sammel-Runde): their
                                          `## Akzeptanz` goes under `### <title>` with its origin, others waiting on
                                          them wait on the round, they are finished into it (`done_in`, the plans
                                          stay open) and each plan gets a note. Everything is judged before anything
                                          is written; a refusal (sheet, folder, blocked, foreign claim, blocks another
                                          task, last task of a plan) says why and writes nothing; --force passes the
                                          claim and the blocker only with --note=. The same call again continues one
                                          that stopped half way
  release <key> [--dry-run]               bring back what waited for <key>: every parked task with waits_for=<key>
                                          gets status open and loses the key; --dry-run only names the tasks
  answer <area>/<slug> <q1|#n> <n|clear>  answer a question of the `## Offene Fragen` section: tick option n (1-based),
                                          or take the answer back (clear)
  promote <area>/<slug>#<key|n> [--area=a] [--title=t] [--actor=cdx|me|pair] [--tags=a,b] [--after=id,id] [--effort=XS..XL] [--dry-run] [--no-index]
                                          make a task of a learning point (of a path or a task's ## Lernpunkte): its
                                          subtree moves into the task, the point gets the arrow; done writes its state.
                                          The point's text is the summary line; on-workstation / not-on-workstation
                                          of the path (or task) come along; --no-index leaves the index as it is
  unpromote <area>/<slug>#<key|n> [--dry-run]
                                          take it back while the task holds no work (open, no commits, no assets)
  done <area>/<slug> [--ack] [--commits=repo@sha,repo@sha] [--done-in=text] [--date=YYYY-MM-DD] [--remind=7d|YYYY-MM-DD]
                                          [--by=<name>] [--force --note=<why>]  (a claimed task: see claim)
                                          [--no-next] [--unblock] [--last]  (--commits adds to the task's own `commits`)
                                          [--no-plan-close]  do not finish the plan (or project) this task was the last
                                          open member of, e.g. a task merged into another: the line `plan-kept` names it
                                          [--outcome=learned|seen|not-applicable] [--reason=text]  how it ended:
                                          seen and not-applicable need a reason (or the task's own outcome_reason)
                                          [--ci=pending|green|red]  the CI state of the commits (later:
                                          set <id> ci=green, on the finished task too)
                                          [--worked-on=a,b]  the machines it was worked on (default: those of its
                                          claims, none without one)  [--finished-on=name]  (default: this one, which is
                                          $TASKS_MACHINE or the host name)
                                          [--commit] [--commit-message=text]  commit what the finish wrote in the vault
                                          (as `tasks commit`, own staging area); without it a line `commit-paths`
                                          lists the paths for `tasks commit`
                                          finish: move to Backlog/; prints the tasks it freed and what to start
                                          next; --unblock sets the freed tasks that still say blocked to open
                                          and takes the finished ones out of their blocked_by;
                                          a routine (`repeat: 8w`) starts its next round (--last: it ends for good)
  rename <area>/<slug> <new-slug> [--dry-run] [--no-index] [--by=<name>] [--force --note=<why>] [--commit]
                                          give an open task another slug of its area: the file (or folder) and every
                                          reference to the id follow (blocked_by, after, refs, point:, plan target,
                                          milestones, meetings, learning point arrows, relative links); --dry-run lists
                                          what would change. A learning path is renamed by the same words: point:,
                                          refs, arrows, requires, milestones and the path= of calendar entries
                                          follow (plans and projects are not renamed)
  reopen <area>/<slug> [--status=open|doing|blocked|parked|decision] [--commit] [--commit-message=text]
                                          bring a finished task back to ROADMAP/tasks (the id, or the name of its file
                                          in Backlog/): its row leaves Backlog/README.md, done_in and remind go, the
                                          index is written; an open task stays as it is; a folder task is refused
  intent <file|-> [--yes] [--lang=de|en]   take an intent `wkd-intent/1` (tasks.new, tasks.show): checked as untrusted input,
                                          prints what it would do (would_create, exists, shown), --yes creates the task
  claim <area>/<slug> [--by=<name>] [--for=4h] [--renew] [--force --note=<why>]
        [--where=<text>] [--session-title=<text>] [--on=<host>] [--ip]
                                          reserve a task while you work on it (only .claims/ is written; list shows
                                          it as doing with the claim); the claim names by itself the machine (host,
                                          role from $NVIM_MACHINE_ROLE), the chat ($CLAUDE_CODE_SESSION_ID) and the
                                          repository, worktree and branch of the working folder (--where= says it
                                          by hand); --on=<host> the machine that runs the work when it is not this
                                          one, --ip the address of this machine (never without it); the same name renews,
                                          an expired claim is taken over, one of somebody else is refused;
                                          set, done, attach and folderize of a claimed task need the claim's name
                                          as --by=<name> (else: refused, as if somebody else held it);
                                          a vault with claims.json ({ "schema": 1, "share": "origin" }) shares its
                                          claims with other machines (refs/claims/* on origin): list, show, next,
                                          claim and busy --fetch ask for them
  unclaim <area>/<slug> [--by=<name>] [--status=open|parked|decision] [--worked] [--force --note=<why>]
                                          give it back (a doing task goes to open, --status is written, --worked
                                          writes the machine of the claim into worked_on; else no task file is
                                          written); `done` releases by itself
  machines [<area>] [--since=YYYY-MM-DD] [--until=YYYY-MM-DD] [--format=tsv|json]
                                          what each machine did and does: tasks finished in the window (default: last
                                          90 days), those of them known only by where they were finished, those it
                                          closed, valid claims, day and id of the last one; `none` names no machine
  models [--format=text|json]             the user's rule about AI models on this machine, in plain words, and what it
                                          comes to; no vault
  models set "<text>" [--force] | models clear [--force]
                                          write it ("prefer Opus, no Fable") or take it away; --force also replaces
                                          a file that cannot be read
  busy <repo> [--since=2h] [--format=tsv|json] [--fetch] [--base=<ref>]
                                          who writes in $REPOS_DIR/<repo> (or a path) now, read only: the tasks of
                                          the area of that name with a claim or status doing, the worktrees with
                                          changes or commits not on the base, the commits on the base since then;
                                          last line `busy` (exit 1) or `free` (exit 0)
  attach <area>/<slug> <file> [--name=n] [--kind=video|image|screenshot|badge] [--by=<name>] [--force --note=<why>]
                                          copy a file to <slug>/assets/ (a plain task becomes a folder task; a plan
                                          or project id too) and print the Markdown link
                                          --kind: into assets/videos/, assets/images/, assets/screenshots/ or
                                          assets/badges/ (the picture of a level of a learning path)
                                          (--clipboard and --latest are screenshots without it)
  attach <area>/<slug> --clipboard [--name=n] [--by=<name>]
                                          the image on the clipboard, saved as a PNG named <slug>-<date>-<HHMM>.png
  attach <area>/<slug> --latest[=<folder>] [--name=n] [--by=<name>]
                                          the newest image of the screenshot folder(s) (config attach.screenshot_dirs),
                                          only when modified within attach.max_age_s (300 s); older: nothing is guessed
  folderize <area>/<slug> [--by=<name>] [--force --note=<why>]
                                          turn a plain task (or plan, project) file into a folder
  sheet-run <area>/<slug> [--testing-cli=<path>] [--dry-run]
                                          run the test sheets of a live-check task now: testing.nvim's
                                          `testing sheets run` runs them headless and writes their state into the
                                          task's block (red: the first failure line); its exit code (0 green, 1 red,
                                          2 refused: trust, workstation, no sheet; 3 testing.nvim or the engine
                                          not reached). testing.nvim: --testing-cli, $TESTING_NVIM_DIR,
                                          $REPOS_DIR/testing.nvim, <vault>/../testing.nvim, lazy
  sheet-ai draft|explain <area>/<slug>    the hand-over document for an AI (testing sheets prompt): a sheet to
                                          draft from the task, or the red run of its sheets to explain
  sheet-ai accept|bug <area>/<slug> --from=<answer file> [--yes]
                                          the sheet (testing sheets accept: only when it loads) or the bug task of
                                          the AI's answer; shown only, written with --yes
  check [<area>] [--strict]               rule check; exit 1 on any error (--strict: on a warning too, like the pre-push gate)
  check --sources [<file|dir>] [--write] [--fix] [--allow-host-change] [--allow-version-pin]
                [--allow-broader] [--spa-host=<h,...>] [--no-spa-probe] [--timeout=<s>]
                                          ask the web links of the `## Quellen` table of a learning path (all open
                                          paths without an argument) with HEAD (GET as fallback): dead (404),
                                          blocked (401/403/429), moved; exit 1 on a dead link. Needs the network, so
                                          only on this flag, never in the hook. --write puts date and answer into
                                          the column Geprüft; --fix writes the target of a PERMANENT redirect
                                          (301, 308) into the link (`fixed` lines; a temporary one, a front page,
                                          a step back to http or ANOTHER HOST stays: `kept`; the host is compared
                                          without www., port and case; --allow-host-change takes a new host too,
                                          look at the `fixed old -> new` lines first). A target that only adds
                                          a query (?view=...) or a version/date segment (/2026-07-28/, /v2.1/)
                                          pins an evergreen link: `kept` unless --allow-version-pin; a move to a
                                          broader page (/a/b/c -> /a/b), or to another page of the section with
                                          no word in common (/t/multi-access-edge-computing -> /t/ict-infrastructure)
                                          is `kept` unless --allow-broader, and its `redirected` line says so. A 2xx from a host that
                                          answers 200 for any path (single-page app: help.sap.com; more with
                                          --spa-host=, or that answers 2xx for an invented page: one probe per host, --no-spa-probe
                                          leaves it out) is `unverified`, check it in the browser; no exit 1
  relink [<area>] [--dry-run]             mend the dead relative links to .md files below ROADMAP/, Backlog/ and
                                          MEETINGS/: a link whose slug names one file (a task finished into the
                                          Backlog, a folder task, another area) is rewritten to it; ambiguous and
                                          unresolved ones are listed. done, reopen, move and folderize keep the
                                          links that name the file they move on it by themselves
  template [--title=t] [--kind=k] [--prio=n] [--effort=e] [--tags=a,b] [--lang=de|en] [--with-plan]
  agent-brief [--format=md|json] [--by=<claim name>] [--repo=<dir>]   the brief for an AI agent: workflow (claim,
                                          set, new, done), allowed values and this command reference, with the
                                          contract version; --by is the claim name in its examples (default
                                          ai-desktop:<job>); --repo adds how that repository is checked before
                                          commit and push (its .testing.lua, else its CLAUDE.md); no vault
  ci [--strict] [--no-lint] [--md-lint=<file>] [--trust-vault-lint]   CI gate: check + index --check + md_lint of the
                                          generated indexes; exit 0/1 (--strict: warnings fail too; hints
                                          are shown as info lines and never fail).
                                          md_lint is a script RUN from the vault (TOOLS/scripts/md_lint.lua): it runs only with
                                          --trust-vault-lint (or TASKS_TRUST_VAULT_LINT=1); else --md-lint=<own copy> or --no-lint
                                          --own-since=<rev> (pre-push of a shared vault): only findings in the areas <rev>...HEAD
                                          changes count; the others are printed as foreign: and never fail
                                          ($TASKS_CI_OWN_SINCE does the same; an older engine ignores it)
  areas [--format=names|tsv|json]        list the vault's areas (tsv: with the open counts, then the area groups as
                                          <name> <open> group <members>; json: the tasks.areas document with area_groups)
                                          (an area group of <vault>/area-groups.json, e.g. nvim = *.nvim, stands for its
                                          member areas wherever list, plan, next, plans, estimate, quickwins take <area>;
                                          new refuses one: a task lives in one area)
  export [--top=N] [--no-links]           all-areas overview as Markdown on stdout (never written)
  import <area> --from-rules=<file|-> [--apply] [--lang=de|en]
                                          a work list of rules.nvim (rules-work-list/1) becomes tasks of the area: one
                                          per rule that fails or nobody judged; a rule with a task (open or finished),
                                          a waived and a passing one get none. A dry run unless --apply
  bootstrap <area> [--from-rules=<file|->] [--apply] [--lang=de|en]
                                          make the area (folders, READMEs, index; nothing overwritten), then import;
                                          a dry run unless --apply
  init-vault <dir> [--area=<name>] [--lang=de|en] [--force] [--apply]
                                          a new vault in <dir>: README, a first area (default Inbox) and an example
                                          task; nothing overwritten; a dry run unless --apply (try examples/vault first)

global options: --vault=<dir> (default: $TASKS_VAULT, or the same folder of a linked
  worktree of its clone when run from inside one; no built-in default path)
                --today=YYYY-MM-DD (for reproducible runs); --no-index on new/set/done
]]
-- The category words come from the model, so --help, `new --category`, `set` and `check` never disagree.
USAGE = USAGE:gsub("@CATEGORIES@", function()
  return table.concat(model.CATEGORIES, " ")
end)

USAGE = USAGE:gsub("@SCOPES@", function()
  return table.concat(model.SCOPES, " ")
end)

---@class Tasks.CliSpec
---@field value string[]   # Options that need `=value`.
---@field flag string[]    # Options without a value.

---@type table<string, Tasks.CliSpec>
local SPECS = {
  list = {
    value = {
      "status",
      "prio",
      "effort",
      "kind",
      "tag",
      "no-tag",
      "category",
      "severity",
      "waits-for",
      "outcome",
      "ci",
      "model",
      "value",
      "actor",
      "stale",
      "plan",
      "project",
      "phase",
      "sort",
      "format",
      "limit",
      "offset",
      "sheet",
      "claimed",
      "machine",
      "due-before",
      "starts-after",
      "by",
      "missing",
      "group-by",
    },
    flag = {
      "blocked",
      "all",
      "done",
      "reminders",
      "overdue",
      "stale-refs",
      "ready",
      "waiting",
      "unestimated",
      "quick-win",
    },
  },
  plan = {
    value = {
      "for",
      "plan",
      "project",
      "write",
      "scope",
      "status",
      "prio",
      "effort",
      "kind",
      "tag",
      "no-tag",
      "category",
      "severity",
      "waits-for",
      "value",
      "actor",
      "stale",
      "phase",
      "format",
      "missing",
    },
    flag = { "blocked", "stale-refs", "ready", "unestimated", "with-steps", "check", "quick-win" },
  },
  order = { value = { "variant", "first-plan", "actor", "format" }, flag = {} },
  estimate = {
    value = {
      "for",
      "plan",
      "project",
      "status",
      "prio",
      "effort",
      "kind",
      "tag",
      "no-tag",
      "category",
      "severity",
      "waits-for",
      "value",
      "actor",
      "stale",
      "phase",
      "missing",
    },
    flag = { "blocked", "stale-refs", "unestimated", "quick-win" },
  },
  lists = {
    value = {
      "status",
      "prio",
      "effort",
      "kind",
      "category",
      "severity",
      "waits-for",
      "value",
      "actor",
      "tag",
      "sheet",
      "claimed",
      "stale",
      "plan",
      "phase",
      "sort",
      "desc",
      "area",
      "missing",
      "group-by",
    },
    flag = { "blocked", "reminders", "stale-refs", "unestimated", "quick-win", "ready", "waiting" },
  },
  quickwins = {
    value = {
      "plan",
      "project",
      "status",
      "prio",
      "kind",
      "tag",
      "no-tag",
      "category",
      "severity",
      "waits-for",
      "actor",
      "stale",
      "min-value",
      "max-effort",
      "format",
      "report",
      "missing",
    },
    flag = { "blocked", "stale-refs", "unestimated", "by-actor", "paths" },
  },
  next = {
    value = { "n", "actor", "format", "by", "not-category", "no-tag", "model", "machine" },
    flag = { "why", "json" },
  },
  ["plan-new"] = {
    value = {
      "areas",
      "target",
      "phases",
      "gate",
      "status",
      "summary",
      "slug",
      "title",
      "links",
      "icon",
      "cover",
      "template",
      "release",
    },
    flag = {},
  },
  ["project-new"] = {
    value = {
      "areas",
      "target",
      "phases",
      "gate",
      "status",
      "summary",
      "slug",
      "title",
      "links",
      "icon",
      "cover",
      "template",
      "requires",
      "requires-gate",
      "release",
    },
    flag = {},
  },
  path = {
    value = { "format", "machine", "point", "cwd" },
    flag = { "schedule", "write", "verify", "yes", "on-workstation", "dry-run" },
  },
  paths = { value = { "project", "format", "topic" }, flag = {} },
  topics = { value = { "format", "write" }, flag = {} },
  ["path-new"] = {
    value = {
      "areas",
      "target",
      "status",
      "summary",
      "slug",
      "title",
      "links",
      "icon",
      "cover",
      "project",
      "plan",
      "phase",
      "template",
      "tags",
      "from",
      "requires",
      "requires-gate",
      "commit-message",
    },
    -- `--no-index` for scripts that pass it to every writing command: a new path changes no index
    flag = { "no-index", "dry-run", "commit" },
  },
  ["plan-close"] = { value = { "commit-message" }, flag = { "commit" } },
  ["milestone-new"] = {
    value = { "due", "includes", "close", "status", "summary", "slug", "title" },
    flag = {},
  },
  milestones = { value = { "format" }, flag = {} },
  ["project-close"] = { value = { "commit-message" }, flag = { "commit" } },
  meeting = {
    value = {
      "date",
      "time",
      "end",
      "duration",
      "tz",
      "location",
      "online",
      "tasks",
      "notify",
      "notify-to",
      "tags",
      "icon",
      "cover",
      "image",
      "recording",
      "transcript",
      "summary",
      "overlap",
      "status",
      "title",
      "slug",
      "lang",
      "quick",
      "result",
      "n",
      "area",
      "format",
      "prep-title",
    },
    flag = { "dry-run", "absent", "prep" },
  },
  meetings = { value = { "since", "until", "task", "format" }, flag = {} },
  contact = {
    value = { "name", "org", "role", "emails", "phones", "tz", "tags", "slug", "lang", "format" },
    flag = { "dry-run" },
  },
  contacts = {
    value = { "tag", "org", "format", "area", "as", "delimiter", "version", "out", "lang" },
    flag = { "dry-run", "bom", "raw" },
  },
  time = {
    value = {
      "time",
      "start",
      "end",
      "title",
      "since",
      "until",
      "area",
      "type",
      "tag",
      "source",
      "format",
      "tags",
      "note",
      "by",
      "tz",
      "from",
      "to",
      "reason",
      "titles",
      "out",
      "calendar",
      "path",
      "point",
      "project",
      "case-kind",
      "case-flow",
      "month",
      "category",
      "label-de",
      "label-en",
      "mark",
      "colour",
      "counts-as",
      "counts-as-work",
      "reduces-target",
      "hidden",
      "at",
      "date",
    },
    flag = { "dry-run" },
  },
  reports = { value = { "kind", "tag", "search", "format" }, flag = {} },
  ["note-new"] = { value = { "title", "tags", "slug" }, flag = { "dry-run" } },
  ["notes-index"] = { value = {}, flag = { "dry-run" } },
  decision = {
    value = {
      "question",
      "option",
      "effect",
      "chosen",
      "why",
      "task",
      "ref",
      "weight",
      "by",
      "since",
      "format",
      "other",
      "text",
      "follow",
      "if-match",
    },
    flag = { "irreversible", "open", "ok", "dry-run" },
    many = { "option", "effect", "ref" },
  },
  report = { value = { "format" }, flag = {} },
  ["report-named-by"] = { value = { "format" }, flag = { "finished" } },
  rule = { value = { "format" }, flag = {} },
  index = { value = {}, flag = { "check", "all", "staged", "no-history" } },
  hook = { value = {}, flag = {} },
  push = { value = { "attempts" }, flag = { "dry-run", "sync", "no-sync", "with-parents" } },
  ["merge-driver"] = { value = {}, flag = {} },
  commit = { value = { "message", "attempts" }, flag = { "dry-run", "push" } },
  new = {
    value = {
      "created",
      "kind",
      "prio",
      "effort",
      "tags",
      "category",
      "scope",
      "severity",
      "value",
      "xp",
      "actor",
      "model",
      "after",
      "order",
      "plan",
      "touches",
      "project",
      "phase",
      "refs",
      "links",
      "code",
      "icon",
      "cover",
      "due",
      "start",
      "repeat",
      "repeat-from",
      "repeat-after",
      "lang",
      "summary",
      "slug",
      "status",
      "title",
      "waits-for",
      "outcome",
      "reason",
      "context",
      "acceptance",
      "notes",
      "commit-message",
    },
    flag = { "no-index", "folder", "commit" },
  },
  set = { value = { "by", "note" }, flag = { "no-index", "force" } },
  claim = {
    value = { "by", "for", "note", "where", "session-title", "on" },
    flag = { "renew", "force", "ip" },
  },
  busy = { value = { "since", "format", "base" }, flag = { "fetch" } },
  unclaim = { value = { "by", "note", "status" }, flag = { "force", "worked" } },
  intent = { value = { "lang" }, flag = { "yes" } },
  waits = { value = { "format" }, flag = {} },
  releases = { value = { "format", "repos-dir" }, flag = {} },
  ["release-notes"] = { value = { "format", "repos-dir" }, flag = {} },
  merge = { value = { "new", "by", "note" }, flag = { "dry-run", "no-index", "force" } },
  release = { value = {}, flag = { "dry-run", "no-index" } },
  answer = { value = {}, flag = { "no-index" } },
  promote = {
    value = { "area", "title", "actor", "tags", "after", "effort" },
    flag = { "dry-run", "no-index" },
  },
  unpromote = { value = {}, flag = { "dry-run", "no-index" } },
  ["migrate-actor"] = { value = {}, flag = { "write", "no-index" } },
  done = {
    value = {
      "done-in",
      "commits",
      "ci",
      "date",
      "remind",
      "by",
      "note",
      "outcome",
      "reason",
      "worked-on",
      "finished-on",
      "commit-message",
    },
    flag = { "no-index", "no-next", "unblock", "last", "force", "ack", "commit", "no-plan-close" },
  },
  reopen = { value = { "status", "commit-message" }, flag = { "commit" } },
  rename = {
    value = { "by", "note", "commit-message" },
    flag = { "dry-run", "no-index", "force", "commit" },
  },
  point = { value = { "state", "reason", "result", "h", "done-h" }, flag = { "ack" } },
  -- `latest` is both: `--latest` (the configured screenshot folders) and `--latest=<folder>`.
  attach = {
    value = { "name", "kind", "latest", "by", "note" },
    flag = { "no-index", "clipboard", "latest", "force" },
  },
  ["badge-new"] = { value = {}, flag = { "no-index" } },
  folderize = { value = { "by", "note" }, flag = { "no-index", "force" } },
  ["sheet-run"] = { value = { "testing-cli" }, flag = { "dry-run" } },
  ["sheet-ai"] = { value = { "testing-cli", "from" }, flag = { "yes" } },
  check = {
    value = { "spa-host", "timeout" },
    flag = {
      "all",
      "allow-broader",
      "allow-host-change",
      "allow-version-pin",
      "fix",
      "no-spa-probe",
      "sources",
      "strict",
      "write",
    },
  },
  relink = { value = {}, flag = { "dry-run" } },
  ci = { value = { "md-lint", "own-since" }, flag = { "strict", "no-lint", "trust-vault-lint" } },
  template = {
    value = { "title", "kind", "prio", "effort", "tags", "lang" },
    flag = { "with-plan" },
  },
  ["agent-brief"] = { value = { "format", "by", "repo" }, flag = {} },
  models = { value = { "format" }, flag = { "force" } },
  areas = { value = { "format" }, flag = {} },
  export = { value = { "top", "link-prefix" }, flag = { "no-links" } },
  import = { value = { "from-rules", "lang" }, flag = { "apply", "dry-run" } },
  bootstrap = { value = { "from-rules", "lang" }, flag = { "apply", "dry-run" } },
  ["init-vault"] = { value = { "area", "lang" }, flag = { "apply", "dry-run", "force" } },
}

local GLOBAL_VALUE = { "vault", "today" }

---@class Tasks.CliArgs
---@field pos string[]
---@field opt table<string, string|boolean>

---@param argv string[]
---@param spec Tasks.CliSpec
---@return Tasks.CliArgs|nil args
---@return string|nil err
local function parse_args(argv, spec)
  local value, flag = {}, { help = true }
  for _, k in ipairs(spec.value) do
    value[k] = true
  end
  for _, k in ipairs(GLOBAL_VALUE) do
    value[k] = true
  end
  for _, k in ipairs(spec.flag) do
    flag[k] = true
  end
  local many = {}
  for _, k in ipairs(spec.many or {}) do
    many[k] = true
  end
  local pos, opt = {}, {}
  local options_done = false
  for _, token in ipairs(argv) do
    if options_done or token:sub(1, 2) ~= "--" then
      pos[#pos + 1] = token
    elseif token == "--" then
      options_done = true
    else
      local name, val = token:match("^%-%-([%w][%w-]*)=(.*)$")
      if name then
        if not value[name] then
          return nil, "unknown or valueless option: --" .. name
        end
        if many[name] then
          -- given more than once: the values in the order they stand
          opt[name] = opt[name] or {}
          table.insert(opt[name], val)
        else
          opt[name] = val
        end
      else
        name = token:sub(3)
        if flag[name] then
          opt[name] = true
        elseif value[name] then
          return nil, ("option needs a value: --%s=<value>"):format(name)
        else
          return nil, "unknown option: " .. token
        end
      end
    end
  end
  -- An empty `--vault=` (a shell variable that was not set) must not quietly mean "the default
  -- vault": a command meant for a scratch copy would write to the real one.
  for _, k in ipairs(GLOBAL_VALUE) do
    if opt[k] == "" then
      return nil, ("option needs a value: --%s=<value>"):format(k)
    end
  end
  return { pos = pos, opt = opt }, nil
end

local filter_opts = require("tasks_nvim.filter_opts")
local split_commas = filter_opts.split_commas

---Make a line safe to print: terminal control characters (ESC and the other C0 controls, DEL,
---a lone CR, the 8-bit C1 controls such as the CSI `U+009B`) become `?`. A task title comes
---from a file anyone may have edited, and it would otherwise reach the terminal verbatim.
---Tab and newline stay: they are the output format.
---@param text string
---@return string
local function clean(text)
  text = text:gsub("\r\n", "\n")
  text = text:gsub("[%z\1-\8\11-\31\127]", "?")
  text = text:gsub("\194[\128-\159]", "?")
  return text
end

---@param value string
---@param what string
---@return integer|nil
---@return string|nil err
local function to_int(value, what)
  if not value:match("^%d+$") then
    return nil, ("%s must be a whole number, got '%s'"):format(what, value)
  end
  return tonumber(value), nil
end

---The filter options as `filter_opts.parse` takes them (also what a marker block records).
---@param opt table<string, string|boolean>
---@return table
local function filter_option_map(opt)
  return {
    status = opt.status --[[@as string|nil]],
    prio = opt.prio --[[@as string|nil]],
    effort = opt.effort --[[@as string|nil]],
    kind = opt.kind --[[@as string|nil]],
    tag = opt.tag --[[@as string|nil]],
    not_tag = opt["no-tag"] --[[@as string|nil]],
    category = opt.category --[[@as string|nil]],
    severity = opt.severity --[[@as string|nil]],
    waits_for = opt["waits-for"] --[[@as string|nil]],
    outcome = opt.outcome --[[@as string|nil]],
    ci = opt.ci --[[@as string|nil]],
    model = opt.model --[[@as string|nil]],
    value = opt.value --[[@as string|nil]],
    actor = opt.actor --[[@as string|nil]],
    stale = opt.stale --[[@as string|nil]],
    stale_refs = opt["stale-refs"] == true,
    plan = opt.plan --[[@as string|nil]],
    project = opt.project --[[@as string|nil]],
    phase = opt.phase --[[@as string|nil]],
    blocked = opt.blocked == true,
    reminders = opt.reminders == true,
    overdue = opt.overdue == true,
    due_before = opt["due-before"] --[[@as string|nil]],
    starts_after = opt["starts-after"] --[[@as string|nil]],
    unestimated = opt.unestimated == true,
    missing = opt.missing --[[@as string|nil]],
    quick_win = opt["quick-win"] == true,
    sheet = opt.sheet --[[@as string|nil]],
    claimed = opt.claimed --[[@as string|nil]],
    today = opt.today --[[@as string|nil]],
  }
end

---Turn the filter options into a `Tasks.Filter` (the parsing itself is shared
---with the editor commands: `filter_opts.parse`).
---@param opt table<string, string|boolean>
---@return Tasks.Filter|nil filter
---@return string|nil err
local function filter_from(opt)
  return filter_opts.parse(filter_option_map(opt))
end

---@param opt table<string, string|boolean>
---@return table opts  engine options shared by every command
local function engine_opts(opt)
  return {
    root = opt.vault --[[@as string|nil]],
    today = opt.today --[[@as string|nil]],
  }
end

---`--by`, `--force`, `--note` of a write: who changes the task, and whether a claim of somebody else may be passed.
---@param opt table<string, string|boolean>
---@return { by?: string, force: boolean, note?: string }
local function claim_opts(opt)
  return {
    by = opt.by --[[@as string|nil]],
    force = opt.force == true,
    note = opt.note --[[@as string|nil]],
  }
end

---@param s any
---@return string
local function cellv(s)
  if s == nil or s == "" then
    return "-"
  end
  return (tostring(s):gsub("[\t\r\n]+", " "))
end

---@class Tasks.CliCtx
---@field io Tasks.CliIO
---@field args Tasks.CliArgs
---@field say fun(line: string)
---@field warn fun(line: string)
---@field out fun(text: string)   # Like `io.out`, with control characters cleaned.
---@field eo table

---@type table<string, fun(ctx: Tasks.CliCtx): integer>
local commands = {}

function commands.list(ctx)
  local args, eo = ctx.args, ctx.eo
  local filter, ferr = filter_from(args.opt)
  if not filter then
    ctx.warn("error: " .. ferr)
    return 2
  end
  filter.ref_opts = { root = eo.root }
  local order, serr = model.parse_sort(args.opt.sort)
  if not order then
    ctx.warn("error: " .. serr)
    return 2
  end
  local format = args.opt.format or "tsv"
  if format ~= "tsv" and format ~= "ids" and format ~= "json" then
    ctx.warn("error: --format must be tsv, ids or json")
    return 2
  end
  if #args.pos > 1 then
    ctx.warn("error: list takes at most one area")
    return 2
  end
  if format ~= "json" and (args.opt.limit ~= nil or args.opt.offset ~= nil) then
    ctx.warn("error: --limit and --offset go with --format=json")
    return 2
  end
  local group_by = args.opt["group-by"]
  if group_by ~= nil and not lists.GROUP_BY[group_by] then
    ctx.warn("error: --group-by must be area, got " .. tostring(group_by))
    return 2
  end
  if group_by ~= nil and args.opt.done then
    ctx.warn("error: --group-by goes with the open tasks")
    return 2
  end
  if
    args.opt.done and (format == "json" or args.opt.ready or args.opt.waiting or args.opt.sort)
  then
    ctx.warn(
      "error: --done lists the finished tasks as tsv or ids; it takes no --sort, --ready, --waiting or json form"
    )
    return 2
  end

  local area
  -- `all` means every area, as it does for plan, next and estimate
  if args.pos[1] == "all" then
    args.pos[1] = nil
  end
  if args.pos[1] and not args.opt.all then
    local root, rerr = vault.root(eo)
    if not root then
      ctx.warn("error: " .. tostring(rerr))
      return 1
    end
    -- an area group (`list nvim`) is a filter name like an area
    if not vault.area_scope(root, args.pos[1]) then
      ctx.warn("error: unknown area: " .. args.pos[1])
      return 1
    end
    area = args.pos[1]
  end
  if args.opt.machine ~= nil and not args.opt.done then
    ctx.warn("error: --machine goes with --done (an open task was finished nowhere)")
    return 2
  end
  if args.opt.done then
    return contract_cli.list_done(ctx, filter, area, format, contract_helpers)
  end
  if format == "json" then
    return contract_cli.list_json(ctx, filter, area, contract_helpers)
  end
  local open, skipped, errors, unread =
    scan.open_tasks(vim.tbl_extend("force", eo, { area = area }))
  if not open then
    ctx.warn("error: " .. tostring(skipped))
    return 1
  end
  -- a claimed task shows as `doing` (the claim is the sign, `claim` writes no task file): in the status cell, in
  -- `--status=doing`, and with a trailing cell that names who holds it until when
  local held = claims.valid(vault.root(eo) or "")
  filter.held = held
  -- `--stale=refs`: the second result of `model.filter` is the report that names the changed files.
  local filtered, report = model.filter(open, filter)
  if args.opt.ready or args.opt.waiting then
    if args.opt.ready and args.opt.waiting then
      ctx.warn("error: --ready and --waiting exclude each other")
      return 2
    end
    -- The same definition of "ready" as the plan, the dashboard and `next`.
    local kept, kerr = plan_scope.filter_readiness(
      filtered,
      args.opt.ready and "ready" or "waiting",
      eo.root,
      nil,
      eo.today,
      args.opt.by --[[@as string|nil]]
    )
    if not kept then
      ctx.warn("error: " .. tostring(kerr))
      return 1
    end
    filtered = kept
  end
  local shown = model.sort(filtered, order)
  ---@type table<Tasks.Task, Tasks.AreaSum>
  local heads = {}
  if group_by == "area" then
    -- one heading line per area before its tasks (`# <area>`, the count, the days and of how many), the order of
    -- --sort inside a group; a line that starts with `#` is no task line to a reader of the tsv
    local groups, members = require("tasks_nvim.estimate").by_area(shown)
    shown = {}
    for _, g in ipairs(groups) do
      for i, t in ipairs(members[g.area]) do
        if i == 1 then
          heads[t] = g
        end
        shown[#shown + 1] = t
      end
    end
  end
  local fmt_days = require("tasks_nvim.estimate").fmt_days
  for _, t in ipairs(shown) do
    local g = heads[t]
    -- ids stay ids: the tasks in the grouped order, no heading line
    if g and format ~= "ids" then
      ctx.say(
        ("# %s\t%d task%s\t%s d from %d"):format(
          fsio.clean(g.area),
          g.count,
          g.count == 1 and "" or "s",
          fmt_days(g.days),
          g.with_effort
        )
      )
    end
    if format == "ids" then
      ctx.say(fsio.clean(t.id))
    else
      local claim = held[t.id]
      local cells = {
        fsio.clean(t.id),
        cellv(claims.shown_status(t.status, claim)),
        cellv(t.prio),
        cellv(t.effort),
        cellv(t.kind),
        cellv(t.updated or t.created),
        cellv(t.title),
      }
      -- a trailing cell, only for a parked task that names a reason: every other line stays what it was
      local mark = waits.mark(t)
      if mark then
        cells[#cells + 1] = mark
      end
      if claim then
        cells[#cells + 1] = cellv(claims.cell(claim))
      end
      if report then
        cells[#cells + 1] = "changed: " .. staleness.describe(report.stale[t.id] or {}, 5)
      end
      ctx.say(table.concat(cells, "\t"))
    end
  end
  if report then
    for _, note in ipairs(report.notes) do
      ctx.warn("note: " .. note)
    end
    ctx.warn(
      ("note: --stale=refs checked %d file(s) of %d task(s); %d ref(s) found nowhere, %d skipped (commits, anchors, undated)"):format(
        report.files,
        report.tasks,
        report.unresolved,
        report.skipped
      )
    )
  end
  unread = unread or { online_only = 0, unreadable = 0 }
  if unread.online_only > 0 then
    ctx.warn(
      ("warn: %d task file(s) not listed: the sync service holds them only online, they are not downloaded unasked"):format(
        unread.online_only
      )
    )
  end
  if unread.unreadable > 0 then
    ctx.warn(
      ("warn: %d task file(s) not listed: they cannot be read now (in use by another program, or too large); run `check`"):format(
        unread.unreadable
      )
    )
  end
  skipped = skipped - unread.online_only - unread.unreadable
  if skipped > 0 then
    ctx.warn(
      ("note: %d task file(s) not listed (missing or unknown status, or done); run `check`"):format(
        skipped
      )
    )
  end
  if type(errors) == "table" and #errors > 0 then
    for _, e in ipairs(errors) do
      ctx.warn("warn: cannot read directory " .. e)
    end
    return 1
  end
  return 0
end

---The area argument shared by `plan`, `next` and `estimate`: an area or an area group.
---@param ctx Tasks.CliCtx
---@param name string  The command, for the message.
---@return string|nil area
---@return boolean ok
local function area_arg(ctx, name)
  local given = ctx.args.pos[1]
  if #ctx.args.pos > 1 then
    ctx.warn("error: " .. name .. " takes at most one area")
    return nil, false
  end
  if not given then
    return nil, true
  end
  local root, rerr = vault.root(ctx.eo)
  if not root then
    ctx.warn("error: " .. tostring(rerr))
    return nil, false
  end
  if not vault.area_scope(root, given) then
    ctx.warn("error: unknown area: " .. given)
    return nil, false
  end
  return given, true
end

---@param ctx Tasks.CliCtx
---@param name string
---@return Tasks.PlanScope|nil scope
---@return integer|nil code  # Set when the command must stop.
local function load_scope(ctx, name)
  local area, ok = area_arg(ctx, name)
  if not ok then
    return nil, 2
  end
  local filter, ferr = filter_from(ctx.args.opt)
  if not filter then
    ctx.warn("error: " .. ferr)
    return nil, 2
  end
  filter.ref_opts = { root = ctx.eo.root }
  local scope, err = plan_scope.load({
    root = ctx.eo.root,
    area = area,
    for_id = ctx.args.opt["for"] --[[@as string|nil]],
    plan_id = ctx.args.opt.plan --[[@as string|nil]],
    -- one project: its head (goal, stages) too. Not for a block written into a document (`--write`): the marker
    -- records the filter only, so the refresh would not build the same block with a head
    project_id = (
      not ctx.args.opt.write
      and type(ctx.args.opt.project) == "string"
      and not ctx.args.opt.project:find(",", 1, true)
    )
        and ctx.args.opt.project --[[@as string]]
      or nil,
    filter = filter,
  })
  if not scope then
    ctx.warn("error: " .. tostring(err))
    return nil, 1
  end
  for _, e in ipairs(scope.errors) do
    ctx.warn("warn: cannot read directory " .. e)
  end
  return scope, nil
end

---`plan --write=<file>`: replace only the marker block of the scope in a hand-written document (`--check`: report
---whether it is out of date and write nothing).
---@param ctx Tasks.CliCtx
---@param scope Tasks.PlanScope
---@param path string
---@return integer code
local function write_plan_block(ctx, scope, path)
  local opt = ctx.args.opt
  local key = opt.scope --[[@as string|nil]]
    or plan_view.default_scope({
      area = ctx.args.pos[1],
      for_id = opt["for"] --[[@as string|nil]],
      plan_id = opt.plan --[[@as string|nil]],
    })
  ---@type string|nil
  local area = ctx.args.pos[1]
  if area == "all" then
    area = nil
  end
  -- The marker records how the block was made (target, view, filters): the refresh after a finish builds the same.
  local attrs, aerr = plan_scope.marker_attrs(
    filter_option_map(opt),
    { ready = opt.ready == true, steps = opt["with-steps"] == true },
    {
      area = area,
      plan_id = opt.plan --[[@as string|nil]],
      for_id = opt["for"] --[[@as string|nil]],
      root = ctx.eo.root,
    },
    key
  )
  if not attrs then
    ctx.warn("error: " .. tostring(aerr))
    return 2
  end
  local res, err =
    plan_scope.write_block(path, scope, { key = key, attrs = attrs, check = opt.check == true })
  if not res then
    ctx.warn("error: " .. tostring(err))
    return 1
  end
  ctx.say(("%s\t%s"):format(res.state, path))
  return res.state == "stale" and 1 or 0
end

function commands.plan(ctx)
  local format = ctx.args.opt.format or "md"
  if format ~= "md" and format ~= "tsv" and format ~= "ids" then
    ctx.warn("error: --format must be md, tsv or ids")
    return 2
  end
  local scope, code = load_scope(ctx, "plan")
  if not scope then
    return code or 1
  end
  local ready_only = ctx.args.opt.ready == true
  local write_to = ctx.args.opt.write --[[@as string|nil]]
  if write_to then
    return write_plan_block(ctx, scope, fsio.doc_path(write_to))
  end
  if ctx.args.opt.check then
    ctx.warn("error: --check goes with --write=<file>")
    return 2
  end
  if format == "ids" then
    for _, id in ipairs(plan_view.ids(scope.plan, { ready_only = ready_only })) do
      ctx.say(fsio.clean(id))
    end
  elseif format == "tsv" then
    for _, line in ipairs(plan_view.tsv(scope.plan, { ready_only = ready_only })) do
      ctx.say(line)
    end
  else
    ctx.out(plan_view.markdown(scope.plan, {
      title = scope.title,
      today = ctx.eo.today or model.today(),
      done = scope.done,
      ready_only = ready_only,
      with_steps = ctx.args.opt["with-steps"] == true,
      plan_file = scope.plan_file,
      touched_by = scope.touched_by,
      learning_paths = scope.learning_paths,
      contributions = scope.contributions,
    }))
  end
  return #scope.errors > 0 and 1 or 0
end

function commands.order(ctx)
  local opt = ctx.args.opt
  local impl = require("tasks_nvim.impl_order")
  if not ctx.args.pos[1] then
    ctx.warn(
      "usage: order <area> [--variant=default|quick] [--first-plan=<area>/<plan>] [--actor=cdx|me|pair|none] [--format=json]"
    )
    return 2
  end
  ---@type { variant: string, actor?: string, first_plan?: string }
  local ask = {
    variant = opt.variant or "default",
    actor = opt.actor --[[@as string|nil]],
    first_plan = opt["first-plan"] --[[@as string|nil]],
  }
  local bad = impl.check(ask)
  if bad then
    ctx.warn("error: --" .. bad)
    return 2
  end
  if opt.format ~= nil and opt.format ~= "text" and opt.format ~= "json" then
    ctx.warn("error: --format must be text or json")
    return 2
  end
  -- who it is for is asked of the finished order, not of the scope: a task for somebody else still blocks
  opt.actor = nil
  local scope, code = load_scope(ctx, "order")
  if not scope then
    return code or 1
  end
  local order, oerr = impl.of_scope(scope, vault.root(ctx.eo) --[[@as string]], ask)
  if not order then
    ctx.warn("error: " .. tostring(oerr))
    return 2
  end
  if opt.format == "json" then
    ctx.say(vim.json.encode({
      variant = ask.variant,
      entries = order.entries,
      held = order.held,
    }))
  else
    for i, e in ipairs(order.entries) do
      ctx.say(("%d  %s  (%s)"):format(i, e.id, e.why))
    end
    if #order.held > 0 then
      ctx.say("not ordered:")
      for _, e in ipairs(order.held) do
        ctx.say(("   %s  (%s)"):format(e.id, e.why))
      end
    end
  end
  return #scope.errors > 0 and 1 or 0
end

---Sums of effort and value of a scope.
function commands.estimate(ctx)
  local scope, code = load_scope(ctx, "estimate")
  if not scope then
    return code or 1
  end
  local sums = estimate.rollup(scope.tasks, { done = scope.done })
  ctx.say(estimate.describe(sums))
  if #sums.quick_wins > 0 then
    ctx.say("quick wins: " .. table.concat(sums.quick_wins, ", "))
  end
  if #sums.unestimated > 0 then
    ctx.say(("unestimated: %d (list them: list --unestimated)"):format(#sums.unestimated))
  end
  return #scope.errors > 0 and 1 or 0
end

---The quick-win thresholds of one run: the config, then `--min-value` / `--max-effort` over it.
---@param opt table<string, string|boolean>
---@return Tasks.QuickWinThresholds|nil th
---@return string|nil err
local function quick_win_thresholds(opt)
  local th = estimate.thresholds()
  if opt["min-value"] ~= nil then
    local v = model.to_value(opt["min-value"])
    if not v then
      return nil, "--min-value must be 1..5, got " .. tostring(opt["min-value"])
    end
    th.value = v
  end
  if opt["max-effort"] ~= nil then
    local raw = tostring(opt["max-effort"])
    local norm = raw:match("^%a+$") and raw:upper() or raw:lower()
    local days = model.effort_days(norm)
    if not days then
      return nil, "--max-effort must be XS..XL or days like 0.5d, got " .. raw
    end
    th.effort, th.days = norm, days
  end
  return th, nil
end

function commands.quickwins(ctx)
  local opt = ctx.args.opt
  local format = opt.format or "tsv"
  if format ~= "md" and format ~= "tsv" and format ~= "ids" then
    ctx.warn("error: --format must be md, tsv or ids")
    return 2
  end
  local th, terr = quick_win_thresholds(opt)
  if not th then
    ctx.warn("error: " .. tostring(terr))
    return 2
  end
  if opt.status == nil and opt["waits-for"] == nil then
    -- A parked or blocked task is not something to start: the default is what can be picked up. `--waits-for` asks
    -- for parked tasks, so it leaves the default out.
    opt.status = "open,doing,decision"
  end
  local scope, code = load_scope(ctx, "quickwins")
  if not scope then
    return code or 1
  end
  local report = quick_wins.build(scope.tasks, th)
  local text_opts =
    { title = scope.title, by_actor = opt["by-actor"] == true, paths = opt.paths == true }
  local rc = #scope.errors > 0 and 1 or 0
  if opt.report then
    local ok, where = quick_wins.write(tostring(opt.report), quick_wins.markdown(report, text_opts))
    if not ok then
      ctx.warn("error: " .. where)
      return 1
    end
    ctx.say("wrote\t" .. where)
    return rc
  end
  if format == "ids" then
    for _, id in ipairs(quick_wins.ids(report)) do
      ctx.say(id)
    end
  elseif format == "md" then
    ctx.out(quick_wins.markdown(report, text_opts))
  else
    for _, line in ipairs(quick_wins.tsv(report)) do
      ctx.say(line)
    end
  end
  return rc
end

---The list a `lists save` stores: the filter words of the command line as a definition.
---@param opt table<string, string|boolean>
---@return Tasks.ListDef
local function def_from_options(opt)
  local def = {}
  for _, key in ipairs({
    "status",
    "prio",
    "effort",
    "kind",
    "category",
    "severity",
    "value",
    "actor",
    "tag",
    "sheet",
    "claimed",
    "stale",
    "plan",
    "phase",
    "sort",
    "desc",
    "area",
    "missing",
  }) do
    if opt[key] ~= nil then
      def[key] = tostring(opt[key])
    end
  end
  if opt["group-by"] ~= nil then
    def.group_by = tostring(opt["group-by"])
  end
  if opt["waits-for"] ~= nil then
    def.waits_for = tostring(opt["waits-for"])
  end
  def.blocked = opt.blocked == true or nil
  def.reminders = opt.reminders == true or nil
  def.unestimated = opt.unestimated == true or nil
  def.stale_refs = opt["stale-refs"] == true or nil
  def.quick_win = opt["quick-win"] == true or nil
  if opt.ready and opt.waiting then
    def.readiness = "both"
  else
    def.readiness = (opt.ready and "ready") or (opt.waiting and "waiting") or nil
  end
  return def
end

---Does the command take this option word (`--effort` is `value`, `--blocked` is `flag`)?
---@param spec Tasks.CliSpec
---@param flag string
---@return boolean
local function takes(spec, flag)
  return vim.tbl_contains(spec.value, flag) or vim.tbl_contains(spec.flag, flag)
end

---`list|plan|estimate @<name>`: the named list's options under the ones given on the command line (a word you
---typed wins), its area when no area was typed. A word of the list the command has no use for is an error, never
---dropped (`estimate @small-and-important` must not quietly leave out "startable"); only `sort` and `group-by` may be
---left over, they are ways to show, not ways to select.
---@param args { pos: string[], opt: table }
---@param name string
---@param command string
---@return string|nil err
local function apply_list(args, name, command)
  local entry, err = lists.get(name)
  if not entry then
    return err
  end
  local resolved, rerr = lists.resolve(entry.def)
  if not resolved then
    return rerr
  end
  local spec = SPECS[command]
  ---@type { flag: string, value: any }[]
  local overlay = {}
  for key, value in pairs(entry.def) do
    if key == "readiness" then
      overlay[#overlay + 1] = { flag = value, value = true }
    elseif key ~= "desc" and key ~= "area" then
      local flag = key:gsub("_", "-")
      if key == "stale_refs" and not takes(spec, flag) then
        -- `--stale=refs` is the same filter where the flag itself does not exist
        overlay[#overlay + 1] = { flag = "stale", value = "refs" }
      else
        overlay[#overlay + 1] = { flag = flag, value = value == true and true or tostring(value) }
      end
    end
  end
  for _, o in ipairs(overlay) do
    if o.flag ~= "sort" and o.flag ~= "group-by" and not takes(spec, o.flag) then
      return ("list '%s' sets --%s, which `%s` does not take"):format(name, o.flag, command)
    end
  end
  table.remove(args.pos, 1)
  for _, o in ipairs(overlay) do
    if o.flag == "ready" or o.flag == "waiting" then
      if args.opt.ready == nil and args.opt.waiting == nil then
        args.opt[o.flag] = true
      end
    elseif args.opt[o.flag] == nil then
      args.opt[o.flag] = o.value
    end
  end
  if entry.def.area and args.pos[1] == nil then
    args.pos[1] = entry.def.area
  end
  return nil
end

---@class Tasks.ListsSub
---@field usage string  Shown on a wrong argument count (exit 2)
---@field names integer  How many names follow the subcommand (exactly)
---@field run fun(ctx: Tasks.CliCtx, a: string, b: string): integer  `b` is only set when `names` is 2

--- Report a failed `lists.*` call the way every subcommand does.
---@param ctx Tasks.CliCtx
---@param err any
---@return integer code
local function lists_fail(ctx, err)
  ctx.warn("error: " .. tostring(err))
  return 1
end

---@type table<string, Tasks.ListsSub>
local LISTS_SUBS = {
  show = {
    usage = "lists show <name>",
    names = 1,
    run = function(ctx, name)
      local entry, err = lists.get(name)
      if not entry then
        return lists_fail(ctx, err)
      end
      ctx.say(("%s\t%s"):format(entry.name, entry.source))
      if entry.def.desc then
        ctx.say("desc: " .. fsio.clean(entry.def.desc))
      end
      ctx.say(
        "tasks list "
          .. (entry.def.area and (entry.def.area .. " ") or "")
          .. table.concat(lists.words(entry.def), " ")
      )
      return 0
    end,
  },
  save = {
    usage = "lists save <name> [filters] [--sort=] [--area=] [--desc=]",
    names = 1,
    run = function(ctx, name)
      local def = def_from_options(ctx.args.opt)
      if def.readiness == "both" then
        ctx.warn("error: --ready and --waiting exclude each other")
        return 2
      end
      local saved, err = lists.save(name, def)
      if not saved then
        return lists_fail(ctx, err)
      end
      ctx.say(("saved\t%s\t%s"):format(name, lists.path()))
      return 0
    end,
  },
  delete = {
    usage = "lists delete <name>",
    names = 1,
    run = function(ctx, name)
      local deleted, err = lists.delete(name)
      if not deleted then
        return lists_fail(ctx, err)
      end
      ctx.say(("deleted\t%s"):format(name))
      return 0
    end,
  },
  rename = {
    usage = "lists rename <old> <new>",
    names = 2,
    run = function(ctx, old, new)
      local renamed, err = lists.rename(old, new)
      if not renamed then
        return lists_fail(ctx, err)
      end
      ctx.say(("renamed\t%s\t%s"):format(old, new))
      return 0
    end,
  },
}

---@param ctx Tasks.CliCtx
---@return integer code
function commands.lists(ctx)
  local args = ctx.args
  local sub = args.pos[1]
  if sub == nil or sub == "ls" then
    local entries, notes = lists.all()
    for _, e in ipairs(entries) do
      ctx.say(table.concat({ e.name, e.source, lists.summary(e.def) }, "\t"))
    end
    for _, n in ipairs(notes) do
      ctx.warn("warn: " .. n)
    end
    return 0
  end
  local entry = LISTS_SUBS[sub]
  if not entry then
    ctx.warn("error: unknown lists command: " .. tostring(sub) .. " (save, delete, rename, show)")
    return 2
  end
  if args.pos[1 + entry.names] == nil or #args.pos > 1 + entry.names then
    ctx.warn("error: usage: " .. entry.usage)
    return 2
  end
  return entry.run(ctx, args.pos[2], args.pos[3])
end

---The usage line of `plan-new`, `project-new` and `path-new`.
---@type table<string, string>
local NEW_FILE_USAGE = {
  plan = 'plan-new <area> "<title>" [--slug=s] [--areas=a,b] [--target=id] [--phases=a,b,c] [--gate=hard] [--release=<repo>@<target>,...] [--template=learning]',
  project = 'project-new <area> "<title>" [--slug=s] [--areas=a,b] [--target=id] [--phases=a,b,c] [--gate=hard] [--requires=id,id] [--requires-gate=soft|hard] [--release=<repo>@<target>,...] [--template=learning]',
  path = 'path-new <area> "<title>" [--slug=s] [--areas=a,b] [--target=id] [--project=id] [--plan=id] [--phase=stage] [--requires=id,id] [--requires-gate=soft|hard] [--tags=a,b] [--template=learning] [--no-index] [--dry-run]',
}

---After a writing command (`done`, `reopen`, `new`, `path-new`, `plan-close`, `project-close`): the paths it wrote in
---the vault, as one line `commit-paths` to hand to `tasks commit` (TASKS-08), or with `--commit` committed at once from
---a staging area of their own (other sessions' files stay out). The generated index files are not in the list: `commit`
---renders them. The default message is `<verb>: <positional arguments>` (`done: lib.nvim/x`).
---A file the command wrote that git ignores is in neither snapshot: with `--commit` nothing is committed then (a
---`done` would else commit the task's removal and leave the finished file behind), the files stay as written.
---@param ctx Tasks.CliCtx
---@param vcommit table  `tasks_nvim.vault_commit`
---@param before { files: table<string, string>, ignored: table<string, string> }|nil  taken before the command
---@param verb string
---@return integer code
local function vault_commit_after(ctx, vcommit, before, verb)
  local args = ctx.args
  if not before then
    if args.opt.commit == true then
      ctx.warn("error: --commit: the vault is no git repository, nothing was committed")
      return 1
    end
    return 0
  end
  local root = vault.root({ root = ctx.eo.root })
  local after = {
    files = vcommit.snapshot({ root = ctx.eo.root, before = before.files }),
    ignored = vcommit.ignored_snapshot({ root = ctx.eo.root, before = before.ignored }),
  }
  if not root or not after.files or not after.ignored then
    ctx.warn(
      ("error: %s stands, but git cannot say what it wrote: nothing was committed"):format(verb)
    )
    return args.opt.commit == true and 1 or 0
  end
  local paths = vcommit.changed_since(before.files, after.files)
  local ignored = vcommit.ignored_writes(root, before, after, paths)
  for _, p in ipairs(ignored.left) do
    ctx.warn(("warn: not committed, git ignores %s"):format(p))
  end
  if #ignored.lost > 0 then
    local said = ("git ignores %s (`git check-ignore -v <path>` names the rule); the files are kept as written"):format(
      table.concat(ignored.lost, " ")
    )
    -- the whole list: `tasks commit` refuses the ignored ones until the rule is gone, never half of a move
    local all = vim.list_extend(vim.list_extend({}, paths), ignored.lost)
    table.sort(all)
    if args.opt.commit ~= true then
      ctx.warn("warn: " .. said)
      ctx.say("commit-paths	" .. table.concat(all, " "))
      return 0
    end
    ctx.warn(("error: %s stands, but nothing was committed: %s"):format(verb, said))
    ctx.say("commit-paths	" .. table.concat(all, " "))
    return 1
  end
  if #paths == 0 then
    return 0
  end
  if args.opt.commit ~= true then
    ctx.say("commit-paths	" .. table.concat(paths, " "))
    return 0
  end
  local res, err = vcommit.commit(paths, {
    root = ctx.eo.root,
    message = args.opt["commit-message"] or (verb .. ": " .. table.concat(args.pos, " ")),
  })
  if not res then
    ctx.warn(("error: %s stands, but the commit failed: %s"):format(verb, tostring(err)))
    ctx.say("commit-paths	" .. table.concat(paths, " "))
    return 1
  end
  ctx.say(("committed	%s	%d path(s)"):format(res.commit:sub(1, 9), #res.paths))
  if res.settle_error then
    ctx.warn(
      "warn: the shared staging area still holds the old version of the committed paths: "
        .. res.settle_error
    )
  end
  return 0
end

---Wrap a writing command so that it takes `--commit [--commit-message=text]` and otherwise prints `commit-paths`
---(`vault_commit_after`): what it wrote is what differs afterwards from what was there before. Only a command that
---ended with 0 is followed by the list or the commit.
---@param verb string
---@param run fun(ctx: Tasks.CliCtx): integer
---@return fun(ctx: Tasks.CliCtx): integer
local function committing(verb, run)
  return function(ctx)
    local args = ctx.args
    if args.opt["commit-message"] ~= nil and args.opt.commit ~= true then
      ctx.warn("error: --commit-message needs --commit")
      return 2
    end
    local vcommit = require("tasks_nvim.vault_commit")
    local files = vcommit.snapshot({ root = ctx.eo.root })
    local ignored = files and vcommit.ignored_snapshot({ root = ctx.eo.root })
    local before = ignored and { files = files, ignored = ignored } or nil
    local code = run(ctx)
    if code ~= 0 then
      return code
    end
    return vault_commit_after(ctx, vcommit, before, verb)
  end
end

---`plan-new`, `project-new` and `path-new`: make the file (`plans.new` with `kind`) and say its id.
---@param ctx Tasks.CliCtx
---@param kind "plan"|"project"|"path"
---@return integer code
local function new_file_command(ctx, kind)
  local args, eo = ctx.args, ctx.eo
  local area = args.pos[1]
  local title = args.pos[2] or args.opt.title
  if not area or not title or #args.pos > 2 then
    ctx.warn("error: usage: " .. NEW_FILE_USAGE[kind])
    return 2
  end
  local res, err = require("tasks_nvim.plans").new(area, {
    root = eo.root,
    today = eo.today,
    kind = kind ~= "plan" and kind or nil,
    title = title,
    areas = args.opt.areas --[[@as string|nil]],
    target = args.opt.target --[[@as string|nil]],
    phases = args.opt.phases --[[@as string|nil]],
    gate = args.opt.gate --[[@as string|nil]],
    status = args.opt.status --[[@as string|nil]],
    summary = args.opt.summary --[[@as string|nil]],
    slug = args.opt.slug --[[@as string|nil]],
    web_links = args.opt.links --[[@as string|nil]],
    icon = args.opt.icon --[[@as string|nil]],
    cover = args.opt.cover --[[@as string|nil]],
    project = args.opt.project --[[@as string|nil]],
    plan = args.opt.plan --[[@as string|nil]],
    phase = args.opt.phase --[[@as string|nil]],
    template = args.opt.template --[[@as "learning"|nil]],
    tags = args.opt.tags --[[@as string|nil]],
    requires = args.opt.requires --[[@as string|nil]],
    requires_gate = args.opt["requires-gate"] --[[@as string|nil]],
    release = args.opt.release --[[@as string|nil]],
    -- only `path-new` takes `--dry-run` (for `--from`); without it the flag must not write either
    dry_run = args.opt["dry-run"] == true,
  })
  if not res then
    ctx.warn("error: " .. tostring(err))
    return 1
  end
  if args.opt["dry-run"] == true then
    ctx.say(("would-create\t%s\t%s"):format(res.id, res.path))
    return 0
  end
  ctx.say(("created\t%s\t%s"):format(res.id, res.path))
  for _, note in ipairs(res.notes or {}) do
    ctx.warn("note: " .. note)
  end
  if res.ambiguous then
    ctx.warn("warn: " .. require("tasks_nvim.wikilinks").ambiguity_message(res.ambiguous))
  end
  return 0
end

commands["plan-new"] = function(ctx)
  return new_file_command(ctx, "plan")
end

commands["project-new"] = function(ctx)
  return new_file_command(ctx, "project")
end

---`path-new <area> --from=<draft.md> [--slug=s] [--dry-run]`: a whole path from a draft (`tasks_nvim.path_draft`).
---Exit 0: written (or, with `--dry-run`, it would be); 1: a finding refused it or the call failed; 2: usage.
---@param ctx Tasks.CliCtx
---@return integer code
local function path_from_draft(ctx)
  local args, eo = ctx.args, ctx.eo
  local usage = "path-new <area> --from=<draft.md> [--slug=s] [--dry-run]"
  local area = args.pos[1]
  local source = args.opt.from
  if not area or #args.pos > 1 or type(source) ~= "string" or source == "" then
    ctx.warn("error: usage: " .. usage)
    return 2
  end
  -- the draft holds the frontmatter: an option that would write one of its keys has no place beside it
  for _, key in ipairs({
    "title",
    "areas",
    "target",
    "status",
    "summary",
    "links",
    "icon",
    "cover",
    "project",
    "plan",
    "phase",
    "template",
    "tags",
  }) do
    if args.opt[key] ~= nil then
      ctx.warn(("error: --%s goes into the draft's frontmatter, not beside --from"):format(key))
      return 2
    end
  end
  local draft, rerr = fsio.read(source)
  if not draft then
    ctx.warn("error: cannot read " .. source .. ": " .. tostring(rerr))
    return 1
  end
  local res, err = require("tasks_nvim.path_draft").run(area, draft, {
    root = eo.root,
    today = eo.today,
    slug = args.opt.slug --[[@as string|nil]],
    dry_run = args.opt["dry-run"] == true,
    -- images and badges beside the draft go along (the path becomes a folder)
    assets_dir = fsio.dirname(vim.fn.fnamemodify(source, ":p")),
  })
  if not res then
    ctx.warn("error: " .. tostring(err))
    return 1
  end
  -- `<severity>\t<code>\tline N: <message>`: the line is the draft's, also when the message did not name one
  local function line_out(word, f)
    return ("%s\t%s\tline %d: %s"):format(word, f.code, f.line, (f.message:gsub("^line %d+: ", "")))
  end
  for _, f in ipairs(res.findings) do
    ctx.warn(line_out(f.severity, f))
  end
  for _, h in ipairs(res.hints) do
    ctx.warn(line_out("hint", h))
  end
  if #res.findings > 0 then
    ctx.warn(("refused\t%d finding(s); nothing written"):format(#res.findings))
    return 1
  end
  for _, rel in ipairs(res.assets or {}) do
    ctx.say(("%s\t%s"):format(res.written and "copied" or "would-copy", rel))
  end
  ctx.say(("%s\t%s\t%s"):format(res.written and "created" or "would-create", res.id, res.path))
  for _, t in ipairs(res.tasks) do
    ctx.say(
      ("%s\t%s\tline %d"):format(
        res.written and "created-task" or "would-create-task",
        t.id,
        t.line
      )
    )
  end
  for _, a in ipairs(res.index) do
    ctx.say(("%s\t%s"):format(res.written and "indexed" or "would-index", a))
  end
  if res.index_error then
    ctx.warn("warn: " .. res.index_error)
  end
  if res.renamed then
    ctx.warn("warn: the slug was taken: the path is " .. res.id)
  end
  return 0
end

commands["path-new"] = function(ctx)
  if ctx.args.opt.from ~= nil then
    return path_from_draft(ctx)
  end
  return new_file_command(ctx, "path")
end

---`point <area>/<slug> <key|#n> [--state=s] [--result=text] [--reason=text] [--ack]`: change one learning point through
---the operation `node_set`; `--result` writes the `Ergebnis` of its exercise block (with `--state=learned` in one call);
---closing a point under `{safety}` needs `--ack`.
---@param ctx Tasks.CliCtx
---@return integer code
commands.point = function(ctx)
  local args = ctx.args
  local id, ref = args.pos[1], args.pos[2]
  local state, result = args.opt.state, args.opt.result
  local h, done_h = args.opt.h, args.opt["done-h"]
  if
    not id
    or not ref
    or #args.pos > 2
    or (state ~= nil and type(state) ~= "string")
    or (result ~= nil and type(result) ~= "string")
    or (h ~= nil and type(h) ~= "string")
    or (done_h ~= nil and type(done_h) ~= "string")
    or (state == nil and result == nil and h == nil and done_h == nil)
  then
    ctx.warn(
      "error: usage: point <area>/<slug> <key|#n> [--state=open|learned|seen|dropped|blocked] [--result=text] [--reason=text] [--h=8-10] [--done-h=2] [--ack]  (a state, a result or hours)"
    )
    return 2
  end
  local doc, err = require("tasks_nvim.ops").run({
    ops = {
      {
        op = "node_set",
        id = id,
        point = ref,
        state = state,
        result = result,
        h = h,
        done_h = done_h,
        reason = args.opt.reason,
        ack = args.opt.ack == true or nil,
      },
    },
  }, { root = ctx.eo.root, today = ctx.eo.today })
  if not doc then
    ctx.warn("error: " .. tostring(type(err) == "table" and err.message or err))
    return 1
  end
  local entry = doc.results[1]
  if not entry.ok then
    ctx.warn(("error: %s (%s)"):format(tostring(entry.error.message), tostring(entry.error.code)))
    return entry.error.code == "invalid_argument" and 2 or 1
  end
  ctx.say(
    ("%s\t%s\t%s\t%s"):format(
      entry.outcome,
      entry.id,
      entry.node.key and ("#" .. entry.node.key) or ("line " .. entry.node.line),
      entry.node.state
    )
  )
  return 0
end

---`path <area>/<slug> [--machine=m] [--format=text|json]`: the XP overview of an open learning path (`path_stats`).
---`--schedule [--write]`: the table of `## Zeitplan` made from the tree (`path_schedule`), shown or written.
---@param ctx Tasks.CliCtx
---@return integer code
commands.path = function(ctx)
  local args, eo = ctx.args, ctx.eo
  if args.opt.verify then
    return require("tasks_nvim.path_verify").command(ctx)
  end
  for _, only in ipairs({ "point", "cwd", "yes", "on-workstation", "dry-run" }) do
    if args.opt[only] ~= nil then
      ctx.warn("error: --" .. only .. " goes with --verify")
      return 2
    end
  end
  local id = args.pos[1]
  local format = args.opt.format or "text"
  local schedule, write = args.opt.schedule == true, args.opt.write == true
  if
    not id
    or #args.pos > 1
    or (format ~= "text" and format ~= "json")
    or (write and not schedule)
    or (schedule and (args.opt.format ~= nil or args.opt.machine ~= nil))
  then
    ctx.warn(
      "error: usage: path <area>/<slug> [--machine=private|workstation|wsl|env|all] [--format=text|json]  |  path <area>/<slug> --schedule [--write]"
    )
    return 2
  end
  local lern = require("tasks_nvim.lernbaum")
  local machine, machine_note
  if args.opt.machine ~= nil then
    local m = tostring(args.opt.machine)
    if m ~= "all" then
      machine = lern.machine_of_role(m == "env" and (os.getenv("NVIM_MACHINE_ROLE") or "") or m)
      if not machine then
        ctx.warn("error: --machine takes private, workstation, wsl, env or all, not '" .. m .. "'")
        return 2
      end
    end
  elseif format == "text" and not schedule then
    -- without --machine the text shows what goes on this machine (`NVIM_MACHINE_ROLE`); JSON stays whole, a script
    -- reads the marks itself. An unknown role filters nothing and says so.
    local role = os.getenv("NVIM_MACHINE_ROLE") or ""
    machine = lern.machine_of_role(role)
    if machine then
      machine_note = "from NVIM_MACHINE_ROLE; --machine=all shows every point"
    else
      ctx.say(
        ("note\tNVIM_MACHINE_ROLE '%s' is no machine (private, workstation, wsl): nothing is filtered"):format(
          clean(role)
        )
      )
    end
  end
  if schedule then
    local sched = require("tasks_nvim.path_schedule")
    if write then
      local res, werr =
        require("tasks_nvim.paths").write_schedule(id, { root = eo.root, today = eo.today })
      if not res then
        ctx.warn("error: " .. tostring(werr))
        return 1
      end
      ctx.say(
        ("schedule\t%s\t%d rows\t%s"):format(
          res.id,
          res.rows,
          res.changed and "written" or "unchanged"
        )
      )
      return 0
    end
    local sfile, serr = require("tasks_nvim.paths").find(id, { root = eo.root })
    if not sfile then
      ctx.warn("error: " .. tostring(serr))
      return 1
    end
    local lines = sched.render(sched.rows(sfile.tree or require("tasks_nvim.lernbaum").parse("")))
    if not lines then
      ctx.warn("error: no point carries {h=…}: nothing to put in ## Zeitplan")
      return 1
    end
    for _, l in ipairs(lines) do
      ctx.say(l)
    end
    return 0
  end
  local file, err = require("tasks_nvim.paths").find(id, { root = eo.root })
  if not file then
    ctx.warn("error: " .. tostring(err))
    return 1
  end
  local tree = file.tree or require("tasks_nvim.lernbaum").parse("")
  -- what the path builds on: a hard gate keeps the line of the whole path open while it waits
  local req = require("tasks_nvim.requires")
  local rst = (req.names(file) or file.project) and req.state(file, req.index({ root = eo.root }))
    or nil
  local st = require("tasks_nvim.path_stats").compute(
    tree,
    file.levels,
    req.hold_levels(file.level_state, rst)
  )
  local marks = require("tasks_nvim.path_stats").marks(tree, machine)
  if format == "json" then
    ctx.say(vim.json.encode({
      safety = marks.safety,
      machine = machine and { role = machine, hidden = marks.hidden, todo = marks.todo } or nil,
      id = file.id,
      title = file.title,
      status = file.status,
      requires = rst and rst.requirements or nil,
      requires_gate = rst and rst.gate or nil,
      waiting_on = rst and rst.waiting or nil,
      has_xp = st.has_xp,
      points = st.points,
      xp = st.xp,
      optional = st.optional,
      level = st.level,
      stages = st.stages,
      without_xp = st.without_xp,
      levels = st.levels,
    }))
    return 0
  end
  ---@param pt? { key?: string, label: string, line: integer }
  ---@return string
  local function name(pt)
    if not pt then
      return "-"
    end
    return (pt.key and ("#" .. pt.key .. " ") or "")
      .. clean(pt.label)
      .. (" (line %d)"):format(pt.line)
  end
  local p, x = st.points, st.xp
  ctx.say(
    ("path\t%s\t%s\t%s"):format(file.id, tostring(file.status or "-"), clean(file.title or ""))
  )
  -- the safety points come first: a reader (or an AI) goes past none of them
  for _, sp in ipairs(marks.safety) do
    ctx.say(
      ("safety\t%s\t%s\t(line %d)"):format(
        sp.key and ("#" .. sp.key) or "-",
        clean(sp.label),
        sp.line
      )
    )
  end
  for _, r in ipairs(rst and rst.requirements or {}) do
    ctx.say(("requires\t%s\t%s\t%s\t%s"):format(
      r.id,
      -- `unknown`, `foreign` (an id of another vault), `bad` (a broken entry): never met
      (r.kind == "unknown" or r.kind == "foreign" or r.kind == "bad") and r.kind
        or (r.met and "done" or "open"),
      r.gate,
      clean(r.title or "")
    ))
  end
  if rst then
    ctx.say(("gate\t%s\t%s"):format(rst.gate, req.waiting_text(rst) or "nothing open"))
  end
  ctx.say(
    ("points\t%d\topen %d\tlearned %d\tseen %d\tdropped %d\twithout xp %d"):format(
      p.total,
      p.open,
      p.learned,
      p.seen,
      p.dropped,
      p.without_xp
    )
  )
  ctx.say(("xp\t%d\tearned %d\topen %d"):format(x.total, x.earned, x.open))
  -- optional points (`{optional}`): apart, never in the counts above, the levels in percent or the path being done
  local o = st.optional
  if o then
    ctx.say(
      ("optional\t%d\topen %d\tlearned %d\tseen %d\tdropped %d\txp %d\tearned %d"):format(
        o.points,
        o.open,
        o.learned,
        o.seen,
        o.dropped,
        o.xp,
        o.earned
      )
    )
  end
  for _, s in ipairs(st.stages) do
    ctx.say(
      ("stage\t%d\txp %d\tpoints %d\topen %d\twithout xp %d\t%s%s"):format(
        s.number,
        s.xp,
        s.points,
        s.open,
        s.without_xp,
        clean(s.label),
        s.optional and "\toptional" or ""
      )
    )
  end
  if machine then
    ctx.say(
      ("machine\t%s\thidden %d\topen here %d%s"):format(
        machine,
        marks.hidden,
        #marks.todo,
        machine_note and ("\t" .. machine_note) or ""
      )
    )
    for _, t in ipairs(marks.todo) do
      ctx.say(
        ("todo\t%s\t%s\t(line %d)%s%s"):format(
          t.key and ("#" .. t.key) or "-",
          clean(t.label),
          t.line,
          t.safety and "\tsafety" or "",
          t.under and ("\tunder: " .. clean(t.under.label)) or ""
        )
      )
    end
  end
  local counted = p.counted
  for _, l in ipairs(st.levels) do
    local what
    if l.kind == "xp" then
      what = ("%d XP"):format(l.threshold)
    elseif l.kind == "percent" then
      what = ("%d %%"):format(l.threshold)
        .. (l.needed and (st.has_xp and " = %g XP" or " = %g points"):format(l.needed) or "")
    else
      what = "path done"
    end
    local at
    if l.at_start then
      at = "at the start"
    elseif l.at then
      at = ("at point %d/%d, stage %d: %s"):format(l.at.index, counted, l.at.stage, name(l.at))
    else
      at = "not reachable"
    end
    ctx.say(
      ("level\t%s\t%s\t%s\t%s\t%s"):format(
        l.ref,
        what,
        l.name and clean(l.name) or "-",
        l.reached and "reached" or "open",
        at
      )
    )
  end
  local by_line = {}
  for _, n in ipairs(tree.nodes) do
    by_line[n.line] = n
  end
  for _, pt in ipairs(st.without_xp) do
    -- with --machine a point that does not go here is not shown (it is counted in `hidden`)
    local node = by_line[pt.line]
    if not (machine and node and not lern.on_machine(node, machine)) then
      ctx.say(("without-xp\tstage %d\t%s"):format(pt.stage, name(pt)))
    end
  end
  return 0
end

---`--attempts=<n>` of `commit --push` and `push`.
---@param ctx Tasks.CliCtx
---@return boolean ok
---@return integer|nil attempts
local function attempts_of(ctx)
  local given = ctx.args.opt.attempts
  local n = given and tonumber(given) or nil
  if given and (not n or n < 1 or n % 1 ~= 0) then
    ctx.warn("error: --attempts takes a whole number >= 1")
    return false
  end
  return true, n
end

---Say what a push did: `pushed` per commit, `skipped`, the sync, notes and worktrees.
---@param ctx Tasks.CliCtx
---@param res Tasks.PushResult
---@return integer code
local function say_push(ctx, res)
  for _, s in ipairs(res.pushed) do
    ctx.say(("pushed\t%s\ttry %d"):format(s:sub(1, 9), res.attempt))
  end
  for _, sk in ipairs(res.skipped or {}) do
    ctx.warn(("skipped\t%s\t%s (it stays local)"):format(sk.sha:sub(1, 9), sk.why))
  end
  ctx.say(res.sync == "synced" and "synced" or ("sync\t" .. res.sync))
  for _, n in ipairs(res.notes) do
    ctx.warn("note: " .. n)
  end
  for _, w in ipairs(res.swept or {}) do
    ctx.say("swept\t" .. w)
  end
  if res.leftover then
    ctx.warn("warn: the worktree could not be removed (remove it by hand): " .. res.leftover)
  end
  return res.sync:sub(1, 6) == "failed" and 1 or 0
end

---`commit <path>... --message=<text> [--push] [--dry-run]`: commit only these paths of the vault, with the generated index and
---Backlog README of the areas they touch, from a staging area of its own (`tasks_nvim.vault_commit`). Prints
---`committed`, then one `path` line per changed file, `index` per area, and a note for generated files whose copy in
---the tree differs from the committed one. `--push` then pushes that one commit (`tasks_nvim.vault_push`); the main
---checkout, which other sessions work in, is never rebased for it.
---@param ctx Tasks.CliCtx
---@return integer code
commands.commit = function(ctx)
  local args = ctx.args
  if #args.pos == 0 or not args.opt.message then
    ctx.warn("error: commit takes paths of the vault and --message=<text>")
    return 2
  end
  local push = args.opt.push == true
  if args.opt.attempts and not push then
    ctx.warn("error: --attempts needs --push")
    return 2
  end
  local attempts_ok, attempts = attempts_of(ctx)
  if not attempts_ok then
    return 2
  end
  local dry = args.opt["dry-run"] == true
  local res, err = require("tasks_nvim.vault_commit").commit(args.pos, {
    root = ctx.eo.root,
    message = args.opt.message --[[@as string]],
    dry_run = dry,
  })
  if not res then
    ctx.warn("error: " .. tostring(err))
    return 1
  end
  if dry then
    ctx.say(("would-commit\t%d path(s)"):format(#res.paths))
  else
    ctx.say(("committed\t%s\t%d path(s)"):format(res.commit:sub(1, 9), #res.paths))
  end
  for _, p in ipairs(res.paths) do
    ctx.say("path\t" .. p)
  end
  for _, r in ipairs(res.indexes) do
    ctx.say(("index\t%s\t%s\t%d open"):format(r.area, r.action, r.open))
  end
  for _, p in ipairs(res.ignored) do
    ctx.warn(("warn: not committed, git ignores %s"):format(p))
  end
  for _, p in ipairs(res.tree_differs) do
    ctx.warn(
      ("note: the tree's %s is not the committed one (it counts every session's files); leave it, or"):format(
        p
      ) .. (" `git checkout -- %s` in a checkout of your own"):format(p)
    )
  end
  if res.settle_error then
    ctx.warn(
      "warn: the shared staging area still holds the old version of the committed paths: "
        .. res.settle_error
    )
  end
  if not push or dry then
    return 0
  end
  local pushed, perr = require("tasks_nvim.vault_push").push({
    root = ctx.eo.root,
    shas = { res.commit },
    attempts = attempts,
    sync = "linked",
  })
  if not pushed then
    ctx.warn(
      ("error: the commit %s stands, but it was not pushed: %s"):format(
        res.commit:sub(1, 9),
        tostring(perr)
      )
    )
    ctx.warn(("try again with: tasks push %s --no-sync"):format(res.commit:sub(1, 9)))
    return 1
  end
  return say_push(ctx, pushed)
end

---`push [<sha>...]`: `tasks_nvim.vault_push`. Exit 1 when nothing could be pushed (the reason on stderr), 0 otherwise
---(also when there was nothing to push). Afterwards a linked worktree is brought to the remote; the main checkout, which
---other sessions work in, only with `--sync`.
---@param ctx Tasks.CliCtx
---@return integer code
commands.push = function(ctx)
  local args = ctx.args
  local attempts_ok, attempts = attempts_of(ctx)
  if not attempts_ok then
    return 2
  end
  if args.opt.sync and args.opt["no-sync"] then
    ctx.warn("error: --sync and --no-sync exclude each other")
    return 2
  end
  local sync = "linked"
  if args.opt.sync then
    sync = true
  elseif args.opt["no-sync"] then
    sync = false
  end
  local res, err = require("tasks_nvim.vault_push").push({
    root = ctx.eo.root,
    shas = args.pos,
    attempts = attempts,
    dry_run = args.opt["dry-run"] == true,
    sync = sync,
    with_parents = args.opt["with-parents"] == true,
  })
  if not res then
    ctx.warn("error: " .. tostring(err))
    return 1
  end
  for _, lo in ipairs(res.left_out or {}) do
    ctx.say(("left-out	%s	%s"):format(lo.sha:sub(1, 9), lo.why))
  end
  if #res.picked == 0 then
    ctx.say("nothing to push")
    return 0
  end
  if args.opt["dry-run"] == true then
    for _, s in ipairs(res.picked) do
      ctx.say("would-push	" .. s:sub(1, 9))
    end
    for _, n in ipairs(res.notes) do
      ctx.warn("note: " .. n)
    end
    return 0
  end
  return say_push(ctx, res)
end

---`merge-driver install|status`, or what git runs (`%O %A %B %P`).
---@param ctx Tasks.CliCtx
---@return integer code
commands["merge-driver"] = function(ctx)
  local pos = ctx.args.pos
  local vm = require("tasks_nvim.vault_merge")
  if #pos == 4 then
    local result, err = vm.driver(pos[1], pos[2], pos[3])
    if not result then
      ctx.warn("error: " .. tostring(err))
      return 1
    end
    return 0
  end
  local sub = pos[1]
  if (sub ~= "install" and sub ~= "status") or #pos > 1 then
    ctx.warn("error: merge-driver takes install or status")
    return 2
  end
  local res, err
  if sub == "install" then
    res, err = vm.install({ root = ctx.eo.root })
    if res then
      ctx.say(("%s	%s"):format(res.driver, vm.NAME))
      for _, l in ipairs(res.added) do
        ctx.say(("attribute	%s	%s"):format(res.file, l))
      end
      if #res.added > 0 then
        ctx.warn(
          "note: .gitattributes is changed in the working tree; commit it (`tasks commit .gitattributes`)"
        )
      end
      return 0
    end
  else
    res, err = vm.status({ root = ctx.eo.root })
    if res then
      ctx.say(
        ("%s	%s	attributes %s"):format(res.state, vm.NAME, res.attributes and "ok" or "missing")
      )
      return (res.state == "installed" and res.attributes) and 0 or 1
    end
  end
  ctx.warn("error: " .. tostring(err))
  return 1
end

---`hook install|status`: the vault's pre-commit hook (`tasks_nvim.vault_hook`). `status` prints the state
---(`installed`, `outdated`, `absent`, `foreign`) and the file, exit 1 unless installed; `install` writes it, exit 1
---when another pre-commit hook is in the way and nothing runs the check beside it. Lines `pre-rebase` and `post-merge`
---do the same for those hooks (another one is left alone with a warning), a line `pull.rebase` says when `install` set it or a pull would merge.
---@param ctx Tasks.CliCtx
---@return integer code
commands.hook = function(ctx)
  local sub = ctx.args.pos[1]
  if (sub ~= "install" and sub ~= "status") or #ctx.args.pos > 1 then
    ctx.warn("error: hook takes install or status")
    return 2
  end
  local vault_hook = require("tasks_nvim.vault_hook")
  local res, err
  if sub == "install" then
    res, err = vault_hook.install({ root = ctx.eo.root })
  else
    res, err = vault_hook.status({ root = ctx.eo.root })
  end
  if not res then
    ctx.warn("error: " .. tostring(err))
    return 1
  end
  local state = res.state --[[@as string]]
  if sub == "install" then
    state = ({ installed = "unchanged", outdated = "updated", absent = "installed" })[state]
      or state
  end
  ctx.say(("%s\t%s"):format(state, res.path))
  -- the pre-rebase hook of the shared checkout, and the setting that makes `git pull` rebase (a merge pull it misses)
  local rstate = res.rebase.state --[[@as string]]
  if sub == "install" then
    rstate = ({ installed = "unchanged", outdated = "updated", absent = "installed" })[rstate]
      or rstate
  end
  ctx.say(("pre-rebase\t%s\t%s"):format(rstate, res.rebase.path))
  local mstate = res.merge.state --[[@as string]]
  if sub == "install" then
    mstate = ({ installed = "unchanged", outdated = "updated", absent = "installed" })[mstate]
      or mstate
  end
  ctx.say(("post-merge\t%s\t%s"):format(mstate, res.merge.path))
  if res.pull_rebase_set then
    ctx.say("pull.rebase\tset true")
  elseif not res.pull_rebase_ok then
    ctx.say(
      ("pull.rebase\t%s\ta pull merges: set it with tasks hook install"):format(
        res.pull_rebase or "unset"
      )
    )
  end
  if res.extras_run and res.extra.state == "foreign" then
    ctx.warn(
      ("warn: %s is not a hook of tasks.nvim: not overwritten; move it away and run tasks hook install again"):format(
        res.extra.path
      )
    )
  elseif res.state == "foreign" then
    ctx.warn(
      ("warn: %s is another pre-commit hook: not overwritten; the staged index is not checked. After tasks hook install it is once this is the first command of that hook: %s"):format(
        res.other,
        vault_hook.CALL
      )
    )
    ctx.warn(
      "warn: or let the core.hooksPath folder run the files of <git-common-dir>/hooks/pre-commit.d after pre-commit, then run tasks hook install again"
    )
  elseif res.other then
    ctx.warn(("note: %s is another pre-commit hook: it runs beside this one"):format(res.other))
  end
  if res.rebase.state == "foreign" then
    ctx.warn(
      ("warn: %s is another pre-rebase hook: not overwritten; the shared checkout is not guarded"):format(
        res.rebase.path
      )
    )
  end
  if res.merge.state == "foreign" then
    ctx.warn(
      ("warn: %s is another post-merge hook: not overwritten; a pull in the shared checkout is not reported"):format(
        res.merge.path
      )
    )
  end
  if res.hooks_path then
    ctx.warn(
      ("note: core.hooksPath is %s: git runs these hooks only if that folder's pre-commit, pre-rebase and post-merge hand over to them"):format(
        res.hooks_path
      )
    )
  end
  if
    sub == "status"
    and (
      res.state ~= "installed"
      or res.rebase.state ~= "installed"
      or res.merge.state ~= "installed"
      or not res.pull_rebase_ok
    )
  then
    return 1
  end
  return res.state == "foreign" and 1 or 0
end

---`relink [<area>] [--dry-run]`: mend the dead relative links (`relink.repair`). One line per link: `relinked` (or
---`would-relink`), `ambiguous` with the candidates, `unresolved`; then a summary. Exit 1 when a file could not be
---written.
---@param ctx Tasks.CliCtx
---@return integer code
commands.relink = function(ctx)
  local area, area_ok = area_arg(ctx, "relink")
  if not area_ok then
    return 2
  end
  local root, rerr = vault.root(ctx.eo)
  if not root then
    ctx.warn("error: " .. tostring(rerr))
    return 1
  end
  local names
  if area then
    local scope = vault.area_scope(root, area)
    names = vim.tbl_keys(scope and scope.set or { [area] = true })
  end
  local dry = ctx.args.opt["dry-run"] == true
  local res = require("tasks_nvim.relink").repair(root, names, { dry_run = dry })
  local base = fsio.norm(root) .. "/"
  local function rel(p)
    p = fsio.norm(p)
    return p:sub(1, #base) == base and p:sub(#base + 1) or p
  end
  for _, e in ipairs(res.edits) do
    ctx.say(
      ("%s\t%s:%d\t%s\t%s"):format(
        dry and "would-relink" or "relinked",
        rel(e.path),
        e.line,
        e.from,
        e.to
      )
    )
  end
  for _, a in ipairs(res.ambiguous) do
    ctx.say(
      ("ambiguous\t%s:%d\t%s\t%s"):format(
        rel(a.path),
        a.line,
        a.target,
        table.concat(vim.tbl_map(rel, a.candidates), ", ")
      )
    )
  end
  for _, u in ipairs(res.unresolved) do
    ctx.say(("unresolved\t%s:%d\t%s"):format(rel(u.path), u.line, u.target))
  end
  for _, e in ipairs(res.errors) do
    ctx.warn("error: " .. e)
  end
  ctx.say(
    ("relink: %s %d link(s) in %d file(s); %d ambiguous, %d without a file of that slug"):format(
      dry and "would rewrite" or "rewrote",
      res.links,
      #res.files,
      #res.ambiguous,
      #res.unresolved
    )
  )
  return #res.errors > 0 and 1 or 0
end

---`topics [--format=tsv|json] | topics --write=<area>/<project>`: the topic map over the learning paths.
---@param ctx Tasks.CliCtx
---@return integer code
commands.topics = function(ctx)
  local args, eo = ctx.args, ctx.eo
  local format = args.opt.format or "tsv"
  if #args.pos > 0 or (format ~= "tsv" and format ~= "json") then
    ctx.warn("error: usage: topics [--format=tsv|json] | topics --write=<area>/<project>")
    return 2
  end
  local topics = require("tasks_nvim.topics")
  if args.opt.write ~= nil then
    local res, err = topics.write(tostring(args.opt.write), { root = eo.root })
    if not res then
      ctx.warn("error: " .. tostring(err))
      return 1
    end
    ctx.say(
      ("topics\t%s\t%d rows\t%s"):format(res.id, res.rows, res.changed and "written" or "unchanged")
    )
    return 0
  end
  local rows, err = topics.map({ root = eo.root })
  if not rows then
    ctx.warn("error: " .. tostring(err))
    return 1
  end
  if format == "json" then
    ctx.say(vim.json.encode({ topics = rows }))
    return 0
  end
  for _, r in ipairs(rows) do
    ctx.say(
      ("%s\t%d paths\t%s\t%s"):format(
        clean(r.topic),
        #r.paths,
        #r.paths > 0 and (r.percent .. " %") or "gap",
        clean(table.concat(r.paths, ",")) .. (r.listed and "" or "\tnot in topics.json")
      )
    )
  end
  return 0
end

---`paths [<area>] [--project=<id>] [--topic=<word>] [--format=tsv|json]`: the open learning paths (and, with `--project`,
---the finished ones of that project) with their progress: id, status, points, open points, percent, title.
---@param ctx Tasks.CliCtx
---@return integer code
commands.paths = function(ctx)
  local args, eo = ctx.args, ctx.eo
  local format = args.opt.format or "tsv"
  if format ~= "tsv" and format ~= "json" then
    ctx.warn("error: usage: paths [<area>] [--project=<id>] [--format=tsv|json]")
    return 2
  end
  local area, area_ok = area_arg(ctx, "paths")
  if not area_ok then
    return 2
  end
  local paths_mod = require("tasks_nvim.paths")
  local projects = require("tasks_nvim.projects")
  local root, rerr = vault.root(eo)
  if not root then
    ctx.warn("error: " .. tostring(rerr))
    return 1
  end
  local files, err = paths_mod.all({ root = root })
  if not files then
    ctx.warn("error: " .. tostring(err))
    return 1
  end
  -- an area group stands for its member areas
  local scope = area and vault.area_scope(root, area) or nil
  local in_area = area and (scope and scope.set or { [area] = true }) or nil
  local rows
  local project = args.opt.project
  if project ~= nil then
    local pid, perr = require("tasks_nvim.wikilinks").typed_id(
      tostring(project),
      "project",
      require("tasks_nvim.wikilinks").resolver(root)
    )
    if not pid then
      ctx.warn("error: " .. tostring(perr))
      return 2
    end
    if not projects.find(pid, { root = root }) then
      ctx.warn("error: no such open project: " .. pid)
      return 1
    end
    local finished = projects.finished_items({ root = root })
    local project_files = projects.all({ root = root }) or {}
    local idx = require("tasks_nvim.requires").any(files, project_files)
        and require("tasks_nvim.requires").index({
          root = root,
          paths = files,
          projects = project_files,
          finished = finished,
        })
      or nil
    rows = projects.path_rows(pid, files, finished, idx)
  else
    local project_files = projects.all({ root = root }) or {}
    local idx = require("tasks_nvim.requires").any(files, project_files)
        and require("tasks_nvim.requires").index({
          root = root,
          paths = files,
          projects = project_files,
        })
      or nil
    rows = {}
    for _, f in ipairs(files) do
      rows[#rows + 1] = projects.path_row(f, idx)
    end
  end
  if in_area then
    rows = vim.tbl_filter(function(r)
      return in_area[r.id:match("^([^/]+)/")] == true
    end, rows)
  end
  local topic = args.opt.topic
  if topic ~= nil then
    -- a project lists its finished paths too, so they are held against the word as well
    local named = {}
    for _, group in ipairs({ files, require("tasks_nvim.topics").finished(root) }) do
      for _, f in ipairs(group) do
        if vim.tbl_contains(f.topics or {}, tostring(topic)) then
          named[f.id] = true
        end
      end
    end
    rows = vim.tbl_filter(function(r)
      return named[r.id] == true
    end, rows)
  end
  if format == "json" then
    ctx.say(vim.json.encode({ paths = rows }))
    return 0
  end
  for _, r in ipairs(rows) do
    ctx.say(("%s\t%s\tpoints %d\topen %d\t%d %%\t%s%s"):format(
      clean(r.id),
      clean(r.status),
      r.points,
      r.open,
      r.percent,
      clean(r.title or ""),
      -- what the path waits for (or builds on), last, so the columns before stay where they were
      r.wait and ("\t" .. clean(r.wait)) or ""
    ))
  end
  return 0
end

-- ── meetings ─────────────────────────────────────────────────────────────────

---The options of `meeting new` and `meeting set` that are fields of the meeting (`--end` is `end`).
local MEETING_FIELD_OPTS = {
  "date",
  "time",
  "end",
  "duration",
  "tz",
  "location",
  "online",
  "tasks",
  "notify",
  "notify-to",
  "tags",
  "icon",
  "cover",
  "image",
  "recording",
  "transcript",
  "summary",
  "overlap",
  "status",
  "title",
}

---The fields the options name (`--tasks=a,b` a list; `--x=` an empty value, which `set` reads as "remove").
---@param opt table<string, any>
---@return table<string, any>
local function meeting_fields(opt)
  local out = {}
  for _, key in ipairs(MEETING_FIELD_OPTS) do
    local value = opt[key]
    if type(value) == "string" then
      local field = key:gsub("%-", "_")
      if field == "tasks" or field == "notify" or field == "notify_to" or field == "tags" then
        local list = {}
        for item in value:gmatch("[^,]+") do
          list[#list + 1] = vim.trim(item)
        end
        out[field] = list
      else
        out[field] = value
      end
    end
  end
  return out
end

---Send one operation through the write door and say how it went: `<outcome>\t<id>` and the notes; the error of a
---failed one. The entry, for more lines.
---@param ctx Tasks.CliCtx
---@param op table
---@param dry boolean
---@param upload_dir? string
---@return integer code
---@return table|nil entry
local function meeting_op(ctx, op, dry, upload_dir)
  local eo = ctx.eo
  local doc, err = require("tasks_nvim.ops").run(
    { ops = { op }, dry_run = dry or nil },
    { root = eo.root, today = eo.today, attach = upload_dir and { upload_dir = upload_dir } or nil }
  )
  if not doc then
    ctx.warn("error: " .. tostring(type(err) == "table" and err.message or err))
    return 1, nil
  end
  local entry = doc.results[1]
  if not entry.ok then
    ctx.warn(("error: %s (%s)"):format(tostring(entry.error.message), tostring(entry.error.code)))
    return entry.error.code == "invalid_argument" and 2 or 1, entry
  end
  ctx.say(("%s\t%s"):format(entry.outcome, entry.id or ""))
  for _, note in ipairs(entry.notes or {}) do
    ctx.warn("note: " .. note)
  end
  return 0, entry
end

---@type table<string, fun(ctx: Tasks.CliCtx, rest: string[]): integer>
local MEETING_SUBS = {}

MEETING_SUBS.new = function(ctx, rest)
  local opt = ctx.args.opt
  local area, title = rest[1], rest[2]
  local fields = meeting_fields(opt)
  if type(opt.quick) == "string" then
    -- the line of the quick capture first, the options win over it
    local proposal = require("tasks_nvim.meeting_quick").parse(opt.quick, { today = ctx.eo.today })
    for _, p in ipairs(proposal.problems) do
      ctx.warn("warn: not read: " .. p)
    end
    fields = vim.tbl_extend("force", proposal.fields, fields)
    title = title or (proposal.title ~= "" and proposal.title or nil)
  end
  fields.title = nil
  if not area or not title then
    ctx.warn(
      'error: usage: meeting new <area> "<title>" --date=YYYY-MM-DD [--time=HH:MM] [--end=HH:MM|--duration=45m] [--quick="<line>"]'
    )
    return 2
  end
  local code = meeting_op(ctx, {
    op = "meeting_new",
    area = area,
    title = title,
    fields = fields,
    slug = opt.slug,
    lang = opt.lang,
    -- a preparation task due the day before, named in `tasks:` of the meeting
    prep = opt.prep == true or nil,
    prep_title = opt["prep-title"],
  }, opt["dry-run"] == true)
  return code
end

MEETING_SUBS.set = function(ctx, rest)
  local id = rest[1]
  local patch = meeting_fields(ctx.args.opt)
  if not id or next(patch) == nil then
    ctx.warn(
      "error: usage: meeting set <area>/<slug> --<field>=<value> (an empty value removes the field)"
    )
    return 2
  end
  for key, value in pairs(patch) do
    if value == "" then
      patch[key] = vim.NIL
    end
  end
  return (
    meeting_op(ctx, { op = "meeting_set", id = id, patch = patch }, ctx.args.opt["dry-run"] == true)
  )
end

MEETING_SUBS.close = function(ctx, rest)
  local id = rest[1]
  if not id then
    ctx.warn('error: usage: meeting close <area>/<slug> [--result="<text>"]')
    return 2
  end
  local code, entry = meeting_op(ctx, {
    op = "meeting_close",
    id = id,
    result = ctx.args.opt.result,
  }, ctx.args.opt["dry-run"] == true)
  if entry and entry.ok and entry.without_result then
    ctx.say("without-result\t" .. entry.id)
  end
  return code
end

MEETING_SUBS.followups = function(ctx, rest)
  local id = rest[1]
  if not id then
    ctx.warn("error: usage: meeting followups <area>/<slug> [--n=<line>] [--area=<area>]")
    return 2
  end
  local n = ctx.args.opt.n and tonumber(ctx.args.opt.n) or nil
  local code, entry = meeting_op(ctx, {
    op = "meeting_followups",
    id = id,
    n = n,
    area = ctx.args.opt.area,
  }, ctx.args.opt["dry-run"] == true)
  for _, item in ipairs(entry and entry.items or {}) do
    if item.ok then
      ctx.say(("task\t%d\t%s"):format(item.n, item.id))
    else
      ctx.warn(("error: follow-up %d: %s"):format(item.n, tostring(item.error)))
      code = 1
    end
  end
  return code
end

MEETING_SUBS.attend = function(ctx, rest)
  local id, who = rest[1], rest[2]
  if not id or not who then
    ctx.warn("error: usage: meeting attend <area>/<slug> <number|name> [--absent]")
    return 2
  end
  local n = who:match("^%d+$") and tonumber(who) or nil
  return (
    meeting_op(ctx, {
      op = "meeting_attend",
      id = id,
      n = n,
      name = not n and who or nil,
      present = ctx.args.opt.absent ~= true,
    }, ctx.args.opt["dry-run"] == true)
  )
end

MEETING_SUBS.show = function(ctx, rest)
  local id = rest[1]
  if not id then
    ctx.warn("error: usage: meeting show <area>/<slug> [--format=json]")
    return 2
  end
  local doc, err = contract.meeting(id, { root = ctx.eo.root })
  if not doc then
    ctx.warn("error: " .. tostring(type(err) == "table" and err.message or err))
    return 1
  end
  if ctx.args.opt.format == "json" then
    ctx.out(vim.json.encode(doc) .. "\n")
    return 0
  end
  local m = doc.meeting or doc
  ctx.say(("%s\t%s\t%s %s\t%s"):format(m.id, m.status, m.date or "", m.time or "", m.title))
  -- the lists are the document's; the entry has their counts
  for _, p in ipairs(doc.participants or {}) do
    ctx.say(
      ("participant\t%d\t%s\t%s"):format(p.n, p.present and "x" or " ", p.name)
        .. (p.contact and ("\t" .. p.contact) or "")
    )
  end
  for _, f in ipairs(doc.followups or {}) do
    ctx.say(("followup\t%d\t%s\t%s\t%s"):format(f.n, f.ticked and "x" or " ", f.text, f.task or ""))
  end
  return 0
end

MEETING_SUBS.parse = function(ctx, rest)
  if #rest == 0 then
    ctx.warn('error: usage: meeting parse "<line>"')
    return 2
  end
  local proposal =
    require("tasks_nvim.meeting_quick").parse(table.concat(rest, " "), { today = ctx.eo.today })
  ctx.out(vim.json.encode(proposal) .. "\n")
  return 0
end

---`tasks meeting <new|show|set|close|followups|attend|parse> ...`
---@param ctx Tasks.CliCtx
---@return integer code
commands.meeting = function(ctx)
  local sub = ctx.args.pos[1]
  local run = sub and MEETING_SUBS[sub]
  if not run then
    ctx.warn("error: usage: meeting <new|show|set|close|followups|attend|parse> ...")
    return 2
  end
  return run(ctx, vim.list_slice(ctx.args.pos, 2))
end

---`tasks meetings [area] [--since= --until=] [--task=<id>] [--format=tsv|json]`: the meetings of a window, the earliest
---first (`tasks.meetings`).
---@param ctx Tasks.CliCtx
---@return integer code
commands.meetings = function(ctx)
  local opt = ctx.args.opt
  local doc, err = contract.meetings({
    area = ctx.args.pos[1],
    since = opt.since,
    ["until"] = opt["until"],
    task = opt.task,
  }, { root = ctx.eo.root, today = ctx.eo.today })
  if not doc then
    ctx.warn("error: " .. tostring(type(err) == "table" and err.message or err))
    return type(err) == "table" and err.code == "invalid_argument" and 2 or 1
  end
  if opt.format == "json" then
    ctx.out(vim.json.encode(doc) .. "\n")
    return 0
  end
  for _, m in ipairs(doc.items or {}) do
    ctx.say(("%s\t%s\t%s\t%s"):format(m.id, m.starts_at or m.date or "", m.status, m.title))
  end
  return 0
end

-- ── contacts ─────────────────────────────────────────────────────────────────

---The options of `contact new` and `contact set` that are fields of the contact.
local CONTACT_FIELD_OPTS = { "name", "org", "role", "emails", "phones", "tz", "tags" }

---The fields the options name (`--emails=a,b` a list; `--x=` an empty value, which `set` reads as "remove").
---@param opt table<string, any>
---@return table<string, any>
local function contact_fields(opt)
  local out = {}
  for _, key in ipairs(CONTACT_FIELD_OPTS) do
    local value = opt[key]
    if type(value) == "string" then
      if key == "emails" or key == "phones" or key == "tags" then
        local list = {}
        for item in value:gmatch("[^,]+") do
          list[#list + 1] = vim.trim(item)
        end
        out[key] = list
      else
        out[key] = value
      end
    end
  end
  return out
end

---@type table<string, fun(ctx: Tasks.CliCtx, rest: string[]): integer>
local CONTACT_SUBS = {}

CONTACT_SUBS.new = function(ctx, rest)
  local opt = ctx.args.opt
  local area, name = rest[1], rest[2] or opt.name
  if not area or not name then
    ctx.warn(
      'error: usage: contact new <area> "<name>" [--org=] [--emails=a@x,b@y] [--phones=] [--tz=]'
    )
    return 2
  end
  local fields = contact_fields(opt)
  fields.name = nil
  local code = meeting_op(ctx, {
    op = "contact_new",
    area = area,
    name = name,
    fields = fields,
    slug = opt.slug,
    lang = opt.lang,
  }, opt["dry-run"] == true)
  return code
end

CONTACT_SUBS.set = function(ctx, rest)
  local id = rest[1]
  local patch = contact_fields(ctx.args.opt)
  if not id or next(patch) == nil then
    ctx.warn(
      "error: usage: contact set <area>/<slug> --<field>=<value> (an empty value removes the field)"
    )
    return 2
  end
  for key, value in pairs(patch) do
    if value == "" then
      patch[key] = vim.NIL
    end
  end
  return (
    meeting_op(ctx, { op = "contact_set", id = id, patch = patch }, ctx.args.opt["dry-run"] == true)
  )
end

CONTACT_SUBS.delete = function(ctx, rest)
  local id = rest[1]
  if not id then
    ctx.warn("error: usage: contact delete <area>/<slug> [--dry-run]")
    return 2
  end
  return (meeting_op(ctx, { op = "contact_delete", id = id }, ctx.args.opt["dry-run"] == true))
end

CONTACT_SUBS.show = function(ctx, rest)
  local id = rest[1]
  if not id then
    ctx.warn("error: usage: contact show <area>/<slug> [--format=json]")
    return 2
  end
  local doc, err = contract.contact(id, { root = ctx.eo.root })
  if not doc then
    ctx.warn("error: " .. tostring(type(err) == "table" and err.message or err))
    return 1
  end
  if ctx.args.opt.format == "json" then
    ctx.out(vim.json.encode(doc) .. "\n")
    return 0
  end
  local c = doc.contact
  ctx.say(("%s\t%s\t%s"):format(c.id, c.name, c.org or ""))
  for _, e in ipairs(c.emails) do
    ctx.say("email\t" .. e)
  end
  for _, ph in ipairs(c.phones) do
    ctx.say("phone\t" .. ph)
  end
  for _, h in ipairs(doc.history or {}) do
    ctx.say(("meeting\t%s\t%s\t%s"):format(h.id, h.date or "", h.title))
  end
  return 0
end

---`tasks contact <new|set|delete|show> ...`
---@param ctx Tasks.CliCtx
---@return integer code
commands.contact = function(ctx)
  local sub = ctx.args.pos[1]
  local run = sub and CONTACT_SUBS[sub]
  if not run then
    ctx.warn("error: usage: contact <new|set|delete|show> ...")
    return 2
  end
  return run(ctx, vim.list_slice(ctx.args.pos, 2))
end

---`tasks contacts import <file> --area=<area> ...`: contact files from a vCard or CSV file (`contacts_io`).
---@param ctx Tasks.CliCtx
---@param rest string[]
---@return integer code
local function contacts_import(ctx, rest)
  local opt = ctx.args.opt
  local file = rest[1]
  if not file or not opt.area or #rest > 1 then
    ctx.warn(
      "error: usage: contacts import <file> --area=<area> [--as=vcf|csv] [--delimiter=,|;|tab] [--dry-run]"
    )
    return 2
  end
  local rep, err = require("tasks_nvim.contacts_io").import_file(
    require("tasks_nvim.fsio").doc_path(file),
    opt.area --[[@as string]],
    {
      root = ctx.eo.root,
      today = ctx.eo.today,
      dry_run = opt["dry-run"] == true,
      lang = opt.lang --[[@as "de"|"en"|nil]],
      format = opt["as"] --[[@as string|nil]],
      delimiter = opt.delimiter --[[@as string|nil]],
    }
  )
  if not rep then
    ctx.warn("error: " .. tostring(err))
    return 2
  end
  if opt.format == "json" then
    ctx.out(vim.json.encode(rep) .. "\n")
    return 0
  end
  for _, m in ipairs(rep.messages) do
    ctx.warn("note: " .. m)
  end
  local verb = rep.dry_run and "would-create" or "created"
  for _, c in ipairs(rep.created) do
    ctx.say(("%s\t%s\t#%d\t%s"):format(verb, c.id, c.index, c.name))
  end
  for _, d in ipairs(rep.duplicates) do
    ctx.say(("duplicate\t%s\t#%d\t%s"):format(d.of, d.index, d.name))
  end
  for _, r in ipairs(rep.refused) do
    ctx.say(("refused\t#%d\t%s\t%s"):format(r.index, r.name or "", r.reason))
  end
  for _, p in ipairs(rep.problems) do
    ctx.warn(("warn: #%d %s: %s"):format(p.index, p.name or "", p.text))
  end
  ctx.say(
    ("%s: %d, duplicates: %d, refused: %d"):format(
      verb,
      #rep.created,
      #rep.duplicates,
      #rep.refused
    )
  )
  return 0
end

---`tasks contacts export --format=vcf|csv [<area>] ...`: the contacts as a vCard or CSV text.
---@param ctx Tasks.CliCtx
---@param rest string[]
---@return integer code
local function contacts_export(ctx, rest)
  local opt = ctx.args.opt
  local io = require("tasks_nvim.contacts_io")
  if opt.format ~= "vcf" and opt.format ~= "csv" then
    ctx.warn(
      "error: usage: contacts export --format=vcf|csv [<area>] [--tag=] [--org=] [--out=<file>]"
    )
    return 2
  end
  local list, err
  if rest[1] then
    list, err = require("tasks_nvim.contacts").area(rest[1], { root = ctx.eo.root })
  else
    list, err = require("tasks_nvim.contacts").all({ root = ctx.eo.root })
  end
  if not list then
    ctx.warn("error: " .. require("tasks_nvim.contacts").scrub(tostring(err)))
    return 1
  end
  local kept, skipped = io.select(list, {
    tag = opt.tag --[[@as string|nil]],
    org = opt.org --[[@as string|nil]],
  })
  if #skipped > 0 then
    ctx.warn(
      ("warn: %d invalid contacts left out: %s"):format(#skipped, table.concat(skipped, ", "))
    )
  end
  local text, xerr = io.export(kept, {
    format = opt.format --[[@as string]],
    version = opt.version --[[@as string|nil]],
    delimiter = opt.delimiter --[[@as string|nil]],
    bom = opt.bom == true,
    raw = opt.raw == true,
  })
  if not text then
    ctx.warn("error: " .. tostring(xerr))
    return 2
  end
  if opt.out then
    local path = require("tasks_nvim.fsio").doc_path(opt.out --[[@as string]])
    local ok, werr = require("tasks_nvim.fsio").write_atomic(path, text)
    if not ok then
      ctx.warn("error: " .. require("tasks_nvim.contacts").scrub(tostring(werr)))
      return 1
    end
    ctx.say(("exported\t%d\t%s"):format(#kept, opt.format))
    return 0
  end
  -- vCard and CSV end their lines in CRLF, which `ctx.out` would turn into LF: each line is cleaned as any output is,
  -- and only the CR before an LF is kept, so stdout has the bytes `--out` writes
  local lines = vim.split(text, "\r\n", { plain = true })
  for i, l in ipairs(lines) do
    lines[i] = clean(l)
  end
  local put = ctx.io.bytes or ctx.io.out
  put(table.concat(lines, "\r\n"))
  return 0
end

---`tasks contacts [area] [--tag= --org=] [--format=tsv|json]`: the contacts by name (`tasks.contacts`); `import` and
---`export` read and write vCard and CSV. `--area=<area>` names the area as an option, so an area named `import` or
---`export` is listed with `tasks contacts --area=import`.
---@param ctx Tasks.CliCtx
---@return integer code
commands.contacts = function(ctx)
  local opt = ctx.args.opt
  local area = ctx.args.pos[1]
  if area == "import" then
    return contacts_import(ctx, vim.list_slice(ctx.args.pos, 2))
  elseif area == "export" then
    return contacts_export(ctx, vim.list_slice(ctx.args.pos, 2))
  end
  if opt.area ~= nil then
    -- the area as an option: the only way to list an area named `import` or `export`
    if type(opt.area) ~= "string" or opt.area == "" or (area ~= nil and area ~= opt.area) then
      ctx.warn("error: usage: contacts [<area> | --area=<area>] [--tag=] [--org=] [--format=json]")
      return 2
    end
    area = opt.area
  end
  local doc, err = contract.contacts(
    { area = area, tag = opt.tag, org = opt.org },
    { root = ctx.eo.root }
  )
  if not doc then
    ctx.warn("error: " .. tostring(type(err) == "table" and err.message or err))
    return type(err) == "table" and err.code == "invalid_argument" and 2 or 1
  end
  if opt.format == "json" then
    ctx.out(vim.json.encode(doc) .. "\n")
    return 0
  end
  for _, c in ipairs(doc.items or {}) do
    ctx.say(("%s\t%s\t%s"):format(c.id, c.name, c.org or ""))
  end
  return 0
end

-- ── calendar entries that are no meetings ───────────────────────────────────

---The text of a write that failed, and its exit code.
---@param ctx Tasks.CliCtx
---@param entry table
---@return integer
local function time_refused(ctx, entry)
  ctx.warn(("error: %s (%s)"):format(tostring(entry.error.message), tostring(entry.error.code)))
  return entry.error.code == "invalid_argument" and 2 or 1
end

---@type table<string, fun(ctx: Tasks.CliCtx, rest: string[]): integer>
local TIME_SUBS = {}

---The options of other `time` subcommands a read of the entries would silently ignore.
---@return boolean refused
local function foreign_opts(ctx, sub)
  for _, k in ipairs({ "from", "to", "tz", "reason", "titles", "out" }) do
    if ctx.args.opt[k] ~= nil then
      ctx.warn(("error: time %s does not take --%s"):format(sub, k))
      return true
    end
  end
  return false
end

---`time list [area] [--since=] [--until=] [--type=] [--tag=] [--source=] [--calendar=work|study] [--format=json]`: the
---entries of a window (default: today), one line each, then the minutes per type.
TIME_SUBS.list = function(ctx, rest)
  local opt = ctx.args.opt
  if foreign_opts(ctx, "list") then
    return 2
  end
  local since = opt.since or ctx.eo.today
  local doc, err = contract.time_entries({
    since = since,
    ["until"] = opt["until"] or since,
    area = rest[1] or opt.area,
    type = opt.type,
    tag = opt.tag,
    source = opt.source,
    calendar = opt.calendar,
  }, { root = ctx.eo.root })
  if not doc then
    ctx.warn("error: " .. tostring(type(err) == "table" and err.message or err))
    return type(err) == "table" and err.code == "invalid_argument" and 2 or 1
  end
  if opt.format == "json" then
    ctx.out(vim.json.encode(doc) .. "\n")
    return 0
  end
  for _, e in ipairs(doc.items) do
    local time = e.all_day and "all-day" or ((e.start or "") .. "-" .. (e["end"] or ""))
    local kind = e.type .. (e.reason and ("/" .. e.reason) or "")
    -- the learning path is a column of its own, only on a line that has one
    local path = e.path and ("\t" .. e.path) or ""
    ctx.say(
      ("%s\t%s\t%s\t%s\t%s%s"):format(e.id, time, kind, e.title, table.concat(e.tags, ","), path)
    )
  end
  for _, s in ipairs(doc.totals) do
    ctx.say(("total\t%s\t%d min\t%d day(s)"):format(s.type, s.minutes, s.days))
  end
  for _, p in ipairs(doc.problems) do
    ctx.warn(("warn: %s: %s"):format(p.file, p.msg))
  end
  return 0
end

---Minutes as `H:MM`.
---@param n integer
---@return string
local function h_mm(n)
  return ("%d:%02d"):format(math.floor(n / 60), n % 60)
end

---`time gaps [area] [--since=] [--until=] [--format=json]`: the stretches between the entries of a day that no entry
---covers (default: today), one line each: the day, from-to, the length (`gaps` of `tasks.time_entries`).
TIME_SUBS.gaps = function(ctx, rest)
  local opt = ctx.args.opt
  if foreign_opts(ctx, "gaps") then
    return 2
  end
  for _, k in ipairs({ "type", "tag", "source" }) do
    if opt[k] ~= nil then
      ctx.warn(("error: time gaps does not take --%s (every entry covers its time)"):format(k))
      return 2
    end
  end
  local since = opt.since or ctx.eo.today
  local doc, err = contract.time_entries({
    since = since,
    ["until"] = opt["until"] or since,
    area = rest[1] or opt.area,
  }, { root = ctx.eo.root })
  if not doc then
    ctx.warn("error: " .. tostring(type(err) == "table" and err.message or err))
    return type(err) == "table" and err.code == "invalid_argument" and 2 or 1
  end
  if opt.format == "json" then
    ctx.out(vim.json.encode(doc) .. "\n")
    return 0
  end
  for _, g in ipairs(doc.gaps) do
    ctx.say(("%s\t%s-%s\t%s"):format(g.date, g.start, g["end"], h_mm(g.minutes)))
  end
  for _, p in ipairs(doc.problems) do
    ctx.warn(("warn: %s: %s"):format(p.file, p.msg))
  end
  return 0
end

---The window of the figures: the first of this month to today; without `--since` it begins on the first of the month of
---`--until`; a `--since` after today without `--until` is that one day.
---@param ctx Tasks.CliCtx
---@return string since
---@return string until_
local function figures_window(ctx)
  local opt = ctx.args.opt
  local since, until_ = opt.since, opt["until"]
  -- `--month=YYYY-MM` is a window over that whole month, unless --since/--until say otherwise
  if type(opt.month) == "string" and since == nil and until_ == nil then
    local y, m = opt.month:match("^(%d%d%d%d)%-(%d%d)$")
    local mn = m and tonumber(m)
    if y and mn and mn >= 1 and mn <= 12 then
      since = opt.month .. "-01"
      local ny, nm = tonumber(y), mn + 1
      if nm == 13 then
        ny, nm = ny + 1, 1
      end
      until_ = model.add_days(("%04d-%02d-01"):format(ny, nm), -1)
    end
  end
  if since == nil then
    -- the first of the month the window ends in (of today when --until is not given either)
    local last = type(until_) == "string" and until_ or ctx.eo.today
    since = last:sub(1, 8) .. "01"
  end
  if until_ == nil then
    -- a window that begins after today (a month planned ahead) ends on its first day unless --until says more
    until_ = (type(since) == "string" and since > ctx.eo.today) and since or ctx.eo.today
  end
  return since, until_
end

---`time paths [area] [--since=] [--until=] [--format=json]`: the time per learning path (`tasks.time_by_path`, the window
---as in `time stats`): a line per path, each followed by its points when it has time at one, then the sum. The columns:
---what it is, the id, the work, the study time, the sum (the minutes recorded in both calendars at once named), the title.
TIME_SUBS.paths = function(ctx, rest)
  local opt = ctx.args.opt
  if foreign_opts(ctx, "paths") then
    return 2
  end
  for _, k in ipairs({ "type", "tag", "source", "by" }) do
    if opt[k] ~= nil then
      ctx.warn(("error: time paths does not take --%s"):format(k))
      return 2
    end
  end
  local since, until_ = figures_window(ctx)
  local doc, err = contract.time_by_path(
    { since = since, ["until"] = until_, area = rest[1] or opt.area },
    { root = ctx.eo.root }
  )
  if not doc then
    ctx.warn("error: " .. tostring(type(err) == "table" and err.message or err))
    return type(err) == "table" and err.code == "invalid_argument" and 2 or 1
  end
  if opt.format == "json" then
    ctx.out(vim.json.encode(doc) .. "\n")
    return 0
  end
  local function time(s)
    return h_mm(s.minutes) .. (s.days > 0 and ("+%dd"):format(s.days) or "")
  end
  local function line(kind, id, r, title)
    local both = r.overlap > 0 and (" (overlap %s)"):format(h_mm(r.overlap)) or ""
    ctx.say(
      ("%s\t%s\twork %s\tstudy %s\ttotal %s%s\t%s"):format(
        kind,
        id,
        time(r.work),
        time(r.study),
        time(r.total),
        both,
        title
      )
    )
  end
  for _, p in ipairs(doc.paths) do
    line("path", p.id, p, p.state == "missing" and "(missing)" or p.title or "")
    -- the row without a key alone says nothing the path's line does not
    if #p.points > 1 or (p.points[1] and p.points[1].key) then
      for _, n in ipairs(p.points) do
        local title = not n.key and "(no point)" or n.missing and "(missing)" or n.label or ""
        line("point", n.key and (p.id .. "#" .. n.key) or p.id, n, title)
      end
    end
  end
  line("total", "", doc.totals, "")
  for _, p in ipairs(doc.problems) do
    ctx.warn(("warn: %s: %s"):format(p.file, p.msg))
  end
  return 0
end

---`time stats [area] [--since=] [--until=] [--month=YYYY-MM] [--by=day|week|month|year] [--format=json]`: the figures of a
---window (default: the first of this month to today, by week; `--month` is that whole month; without `--since` the window
---begins on the first of the month of `--until`; a `--since` after today without `--until` is that one day;
---`tasks.time_stats`): a line per period with the work and the minutes per type, then the tags, the projects and the cases.
TIME_SUBS.stats = function(ctx, rest)
  if foreign_opts(ctx, "stats") then
    return 2
  end
  local opt = ctx.args.opt
  local by = opt.by or "week"
  local key = ({ day = "days", week = "weeks", month = "months", year = "years" })[by]
  if not key then
    ctx.warn("error: --by must be day, week, month or year")
    return 2
  end
  local since, until_ = figures_window(ctx)
  local doc, err = contract.time_stats({
    since = since,
    ["until"] = until_,
    area = rest[1] or opt.area,
  }, { root = ctx.eo.root })
  if not doc then
    ctx.warn("error: " .. tostring(type(err) == "table" and err.message or err))
    return type(err) == "table" and err.code == "invalid_argument" and 2 or 1
  end
  if opt.format == "json" then
    ctx.out(vim.json.encode(doc) .. "\n")
    return 0
  end
  local function kinds(list)
    local out = {}
    for _, s in ipairs(list) do
      local name = s.type .. (s.reason and ("/" .. s.reason) or "")
      out[#out + 1] = s.days > 0 and s.minutes == 0 and ("%s=%dd"):format(name, s.days)
        or s.days > 0 and ("%s=%s+%dd"):format(name, h_mm(s.minutes), s.days)
        or ("%s=%s"):format(name, h_mm(s.minutes))
    end
    return table.concat(out, " ")
  end
  for _, r in ipairs(doc[key]) do
    ctx.say(
      ("%s\t%s..%s\twork %s\t%s"):format(r.period, r.from, r.to, h_mm(r.work), kinds(r.by_type))
    )
  end
  for _, t in ipairs(doc.tags) do
    ctx.say(("tag\t%s\t%s\t%s"):format(t.tag or "(none)", h_mm(t.minutes), kinds(t.by_type)))
  end
  for _, p in ipairs(doc.projects or {}) do
    ctx.say(("project\t%s\t%s\t%s"):format(p.project, h_mm(p.minutes), kinds(p.by_type)))
  end
  for _, c in ipairs(doc.cases or {}) do
    ctx.say(
      ("case\t%s%s\t%s"):format(
        c.case_kind,
        c.case_flow and ("/" .. c.case_flow) or "",
        h_mm(c.minutes)
      )
    )
  end
  for _, p in ipairs(doc.problems) do
    ctx.warn(("warn: %s: %s"):format(p.file, p.msg))
  end
  return 0
end

---`time summary [area] [--month=YYYY-MM] [--since=] [--until=] [--by=project|case] [--format=json]`: the hours of a window
---(default: this month) summed per project (default; most hours first) or per case kind and flow (`--by=case`); one line
---each: the name, the hours, the number of entries. The window is as in `time stats` (`tasks.time_stats`). For the figures
---per type and period use `time stats`.
TIME_SUBS.summary = function(ctx, rest)
  if foreign_opts(ctx, "summary") then
    return 2
  end
  local opt = ctx.args.opt
  local by = opt.by or "project"
  if by ~= "project" and by ~= "case" then
    ctx.warn("error: --by must be project or case")
    return 2
  end
  local since, until_ = figures_window(ctx)
  local doc, err = contract.time_stats({
    since = since,
    ["until"] = until_,
    area = rest[1] or opt.area,
  }, { root = ctx.eo.root })
  if not doc then
    ctx.warn("error: " .. tostring(type(err) == "table" and err.message or err))
    return type(err) == "table" and err.code == "invalid_argument" and 2 or 1
  end
  if opt.format == "json" then
    ctx.out(vim.json.encode(doc) .. "\n")
    return 0
  end
  if by == "project" then
    for _, p in ipairs(doc.projects or {}) do
      ctx.say(("%s\t%s\t%dx"):format(p.project, h_mm(p.minutes), p.count))
    end
  else
    for _, c in ipairs(doc.cases or {}) do
      local name = c.case_kind .. (c.case_flow and ("/" .. c.case_flow) or "")
      ctx.say(("%s\t%s\t%dx"):format(name, h_mm(c.minutes), c.count))
    end
  end
  for _, p in ipairs(doc.problems) do
    ctx.warn(("warn: %s: %s"):format(p.file, p.msg))
  end
  return 0
end

---Name the point `--point` was, when it got its key by this command.
---@param ctx Tasks.CliCtx
---@param entry table|nil
local function say_linked(ctx, entry)
  local linked = entry and entry.linked
  if linked and linked.changed then
    ctx.warn(
      ("note: the learning point on line %d %s the key: %s#%s"):format(
        linked.line,
        ctx.args.opt["dry-run"] == true and "would get" or "got",
        linked.id,
        linked.key
      )
    )
  end
end

---`time add <area> <YYYY-MM-DD> <HH:MM-HH:MM|HH:MM-|-HH:MM|all-day> <type>[/<reason>] ["<title>"] [--tags=a,b] [--note=] [--path=<area>/<slug>(#<key>)] [--point=<key|#n>] [--calendar=work|study] [--dry-run]`:
---`HH:MM-` begins an open entry (it ends when `time_set` gives it its end), `-HH:MM` adds one of which only the end is
---known.
TIME_SUBS.add = function(ctx, rest)
  local opt = ctx.args.opt
  local area, date, time, kind, title = rest[1], rest[2], rest[3], rest[4], rest[5]
  if not area or not date or not time or not kind or #rest > 5 then
    ctx.warn(
      'error: usage: time add <area> <YYYY-MM-DD> <HH:MM-HH:MM|HH:MM-|-HH:MM|all-day> <type>[/<reason>] ["<title>"] [--tags=a,b] [--note=] [--path=<area>/<slug>(#<key>)] [--point=<key|#n>] [--calendar=work|study]'
    )
    return 2
  end
  local entry = require("tasks_nvim.time_entries").time_fields(time) or {}
  entry.title, entry.note, entry.path = title, opt.note, opt.path
  entry.project, entry.case_kind, entry.case_flow = opt.project, opt["case-kind"], opt["case-flow"]
  entry.type, entry.reason = kind:match("^([^/]+)/?(.*)$")
  if entry.reason == "" then
    entry.reason = nil
  end
  if type(opt.tags) == "string" and opt.tags ~= "" then
    entry.tags = vim.split(opt.tags, ",", { plain = true, trimempty = true })
  end
  local code, done = meeting_op(ctx, {
    op = "time_add",
    area = area,
    date = date,
    entry = entry,
    calendar = opt.calendar,
    point = opt.point,
  }, opt["dry-run"] == true)
  say_linked(ctx, done)
  return code
end

---`time log <area> "<line>" [--date=<YYYY-MM-DD>] [--type=] [--calendar=work|study] [--dry-run]`: begin an entry from
---the short form and end the running one there; without a time in the line it begins now, without `--date` today.
TIME_SUBS.log = function(ctx, rest)
  local opt = ctx.args.opt
  local area, line = rest[1], rest[2]
  if not area or not line or #rest > 2 then
    ctx.warn(
      'error: usage: time log <area> "[HH:MM] <title> [#tag]" [--date=<YYYY-MM-DD>] [--type=] [--calendar=work|study]'
    )
    return 2
  end
  local read = require("tasks_nvim.time_entries").parse_log(line)
  local code = meeting_op(ctx, {
    op = "time_log",
    area = area,
    date = opt.date or require("tasks_nvim.model").today(),
    text = line,
    at = read and not read.at and os.date("%H:%M") or nil,
    type = opt.type,
    calendar = opt.calendar,
  }, opt["dry-run"] == true)
  return code
end

---The options `time set` changes an entry by, in the order the messages name them.
local TIME_SET_OPTS = {
  "time",
  "start",
  "end",
  "type",
  "title",
  "tags",
  "note",
  "path",
  "project",
  "case-kind",
  "case-flow",
}

---The patch of `time_set` the options describe; an empty `--title=`, `--tags=`, `--note=` or `--path=` removes the field.
---@param opt table
---@return table|nil patch
---@return string|nil err
local function time_patch(opt)
  local patch = {}
  if opt.time then
    local fields = require("tasks_nvim.time_entries").time_fields(opt.time)
    if not fields then
      return nil, "--time takes HH:MM-HH:MM, HH:MM-, -HH:MM or all-day"
    end
    patch = fields
  end
  if opt.start then
    if opt.time then
      return nil, "--time and --start do not go together (--time=HH:MM-HH:MM holds the start)"
    elseif opt.start == "" then
      return nil, "--start takes HH:MM (--time=-HH:MM opens the beginning again)"
    end
    patch.start = opt.start
  end
  if opt["end"] then
    if opt.time then
      return nil, "--time and --end do not go together (--time=HH:MM-HH:MM holds the end)"
    elseif opt["end"] == "" then
      return nil, "--end takes HH:MM (--time=HH:MM- opens an entry again)"
    end
    patch["end"] = opt["end"]
  end
  if opt.type then
    local kind, reason = opt.type:match("^([^/]+)/?(.*)$")
    if not kind then
      return nil, "--type takes <type> or absence/<reason>"
    elseif reason ~= "" and kind ~= "absence" then
      -- the operation drops the reason of any other type without a word
      return nil, "only an absence has a reason"
    end
    patch.type, patch.reason = kind, reason ~= "" and reason or vim.NIL
  end
  for _, k in ipairs({ "title", "note", "path", "project" }) do
    if opt[k] then
      patch[k] = opt[k] ~= "" and opt[k] or vim.NIL
    end
  end
  -- the case fields: the option has a hyphen, the field an underscore
  for _, k in ipairs({ "case-kind", "case-flow" }) do
    if opt[k] then
      patch[(k:gsub("%-", "_"))] = opt[k] ~= "" and opt[k] or vim.NIL
    end
  end
  if opt.tags then
    local tags = vim.split(opt.tags, ",", { plain = true, trimempty = true })
    patch.tags = #tags > 0 and tags or vim.NIL
  end
  if next(patch) == nil then
    return nil, "nothing to change (--" .. table.concat(TIME_SET_OPTS, ", --") .. ")"
  end
  return patch
end

---`time set <area>/<YYYY-MM-DD>#<n> [--time=HH:MM-HH:MM|HH:MM-|-HH:MM|all-day] [--start=HH:MM] [--end=HH:MM] [--type=<type>|absence/<reason>]
---[--title=] [--tags=a,b] [--note=] [--path=] [--point=<key|#n>] [--dry-run]`: change an entry (`time_set`); `--end` closes an open one, `--start` an open beginning.
TIME_SUBS.set = function(ctx, rest)
  if not rest[1] or #rest > 1 then
    ctx.warn(
      "error: usage: time set <area>/<YYYY-MM-DD>#<n> [--time=HH:MM-HH:MM|HH:MM-|-HH:MM|all-day] [--start=HH:MM] [--end=HH:MM] [--type=<type>|absence/<reason>] [--title=] [--tags=a,b] [--note=] [--path=] [--point=<key|#n>] [--dry-run]"
    )
    return 2
  end
  if foreign_opts(ctx, "set") then
    return 2
  end
  local patch, err = time_patch(ctx.args.opt)
  if not patch then
    ctx.warn("error: time set: " .. err)
    return 2
  end
  local op = { op = "time_set", id = rest[1], patch = patch, point = ctx.args.opt.point }
  local code, entry = meeting_op(ctx, op, ctx.args.opt["dry-run"] == true)
  say_linked(ctx, entry)
  -- another beginning can move the entry past its neighbours: the next `time set` needs its new place
  local now = entry and entry.inverse and entry.inverse.id
  if now and now ~= rest[1] then
    ctx.warn("note: the entry is now " .. now)
  end
  return code
end

---`time remove <area>/<YYYY-MM-DD>#<n> [--dry-run]`
TIME_SUBS.remove = function(ctx, rest)
  if not rest[1] or #rest > 1 then
    ctx.warn("error: usage: time remove <area>/<YYYY-MM-DD>#<n> [--dry-run]")
    return 2
  end
  return (meeting_op(ctx, { op = "time_remove", id = rest[1] }, ctx.args.opt["dry-run"] == true))
end

---The options of `time type` and `time category`, as the keys of a patch.
local TIME_TYPE_OPTS = {
  ["label-de"] = "label",
  ["label-en"] = "label",
  category = "category",
  mark = "mark",
  colour = "colour",
  ["counts-as"] = "counts_as",
  ["counts-as-work"] = "counts_as_work",
  ["reduces-target"] = "reduces_target",
  hidden = "hidden",
  at = "at",
}

---The patch the options describe; an empty value takes the key away.
---@param opt table
---@return table|nil patch
---@return string|nil err
local function time_type_patch(opt)
  local patch = {}
  local names = vim.tbl_keys(TIME_TYPE_OPTS)
  table.sort(names)
  for _, name in ipairs(names) do
    local v, key = opt[name], TIME_TYPE_OPTS[name]
    if v ~= nil then
      if key == "label" then
        patch.label = patch.label or {}
        patch.label[name:sub(-2)] = v
      elseif v == "" then
        patch[key] = vim.NIL
      elseif key == "counts_as_work" or key == "reduces_target" or key == "hidden" then
        if v ~= "yes" and v ~= "no" then
          return nil, ("--%s takes yes or no"):format(name)
        end
        patch[key] = v == "yes"
      elseif key == "colour" or key == "at" then
        local n = tonumber(v)
        if not n then
          return nil, ("--%s takes a number"):format(name)
        end
        patch[key] = n
      else
        patch[key] = v
      end
    end
  end
  return patch
end

---`time type|category add|set|remove <name> [options] [--dry-run]`: a type or category of the vault (`time_type_set`,
---`time_type_remove`, `time_category_set`, `time_category_remove`), on the version of `time-types.json` read here.
---@param kind "type"|"category"
---@return fun(ctx: Tasks.CliCtx, rest: string[]): integer
local function time_kind(kind)
  local usage = kind == "type"
      and "time type add|set|remove <name> [--category=] [--label-de=] [--label-en=] [--mark=] [--counts-as-work=yes|no] [--reduces-target=yes|no] [--hidden=yes|no] [--at=<n>] [--dry-run]"
    or "time category add|set|remove <name> [--counts-as=work|break|absence|none] [--label-de=] [--label-en=] [--colour=1..12] [--hidden=yes|no] [--at=<n>] [--dry-run]"
  return function(ctx, rest)
    local verb, name = rest[1], rest[2]
    local known = verb == "add" or verb == "set" or verb == "remove"
    if not known or not name or #rest > 2 then
      ctx.warn("error: usage: " .. usage)
      return 2
    end
    local patch, err = time_type_patch(ctx.args.opt)
    if patch and verb == "remove" then
      err = next(patch) ~= nil and "remove takes no field" or nil
    elseif patch and next(patch) == nil then
      err = "nothing to write"
    end
    if err then
      ctx.warn(("error: time %s: %s"):format(kind, err))
      return 2
    end
    local doc, derr = contract.time_type_list({}, { root = ctx.eo.root })
    if not doc then
      ctx.warn("error: " .. tostring(type(derr) == "table" and derr.message or derr))
      return 1
    end
    local there = false
    for _, t in ipairs(kind == "type" and doc.time_types or doc.time_categories) do
      there = there or t.name == name
    end
    -- the operation makes a new one of a name it does not know: here the person says which of the two is meant. A file
    -- with a fault does not list everything: then the operation says so
    if doc.own and verb == "add" and there then
      ctx.warn(("error: there is a %s '%s' (time %s set changes it)"):format(kind, name, kind))
      return 2
    elseif doc.own and verb == "set" and not there then
      ctx.warn(("error: no %s '%s' (time %s add makes it)"):format(kind, name, kind))
      return 2
    end
    local op = {
      op = ("time_%s_%s"):format(kind, verb == "remove" and "remove" or "set"),
      id = name,
      patch = verb ~= "remove" and patch or nil,
      if_match = doc.etag or "",
    }
    local dry = ctx.args.opt["dry-run"] == true
    local code, entry = meeting_op(ctx, op, dry)
    local a = entry and entry.affected
    if a and a.entries > 0 then
      ctx.warn(
        ("note: %d entries (%s to %s) %s otherwise: %s"):format(
          a.entries,
          a.since,
          a["until"],
          dry and "would count" or "count",
          table.concat(a.changes, ", ")
        )
      )
    end
    if a and a.incomplete then
      ctx.warn("note: a day file cannot be read whole: there may be more entries")
    end
    return code
  end
end

TIME_SUBS.type = time_kind("type")
TIME_SUBS.category = time_kind("category")

---`time types [--format=json]`: the types and categories of the calendar entries (`tasks.time_type_list`), a line each.
TIME_SUBS.types = function(ctx, rest)
  if #rest > 0 then
    ctx.warn("error: usage: time types [--format=json]")
    return 2
  end
  local doc, err = contract.time_type_list({}, { root = ctx.eo.root })
  if not doc then
    ctx.warn("error: " .. tostring(type(err) == "table" and err.message or err))
    return 1
  end
  for _, note in ipairs(vim.list_extend(vim.list_slice(doc.incomplete, 1), doc.notes)) do
    ctx.warn("warn: " .. note)
  end
  if ctx.args.opt.format == "json" then
    ctx.out(vim.json.encode(doc) .. "\n")
    return 0
  end
  local function line(kind, item, words)
    words[#words + 1] = item.custom and "own" or nil
    words[#words + 1] = item.hidden and "hidden" or nil
    ctx.say(
      ("%s\t%s\t%s / %s\t%s"):format(
        kind,
        item.name,
        item.label.de,
        item.label.en,
        table.concat(words, " ")
      )
    )
  end
  for _, t in ipairs(doc.time_types) do
    local words = { t.category and ("in=" .. t.category) }
    words[#words + 1] = t.counts_as_work and "work" or nil
    words[#words + 1] = t.reduces_target and "lowers-target" or nil
    line("type", t, words)
  end
  for _, c in ipairs(doc.time_categories) do
    line("category", c, { c.counts_as and ("counts-as=" .. c.counts_as) })
  end
  return 0
end

---`time import <file> --area=<area> [--dry-run] [--format=json]`: the entries of a `time-blocks/1` file. An
---iCalendar file (`.ics`, or a text that begins with `BEGIN:VCALENDAR`) is refused: another program's calendar is
---laid over the views at run time and never written to the vault.
TIME_SUBS.import = function(ctx, rest)
  local opt = ctx.args.opt
  local file = rest[1]
  if not file or not opt.area or #rest > 1 then
    ctx.warn("error: usage: time import <file> --area=<area> [--dry-run] [--format=json]")
    return 2
  end
  local text, rerr = fsio.read(fsio.doc_path(file))
  if not text then
    ctx.warn("error: cannot read " .. file .. ": " .. tostring(rerr))
    return 2
  end
  local head = text:gsub("^\239\187\191", ""):match("^%s*([^\r\n]*)") or ""
  if file:lower():match("%.ics$") or head:upper():match("^BEGIN:VCALENDAR") then
    ctx.warn(
      "error: "
        .. file
        .. " is an iCalendar file: another program's calendar is shown as an overlay, never imported into the vault"
    )
    return 2
  end
  local ok, doc = pcall(vim.json.decode, text, { luanil = { object = true, array = true } })
  if not ok or type(doc) ~= "table" then
    ctx.warn("error: " .. file .. " is no JSON document")
    return 2
  end
  local result, err = require("tasks_nvim.ops").run({
    ops = { { op = "time_import", area = opt.area, doc = doc } },
    dry_run = opt["dry-run"] == true or nil,
  }, { root = ctx.eo.root, today = ctx.eo.today })
  if not result then
    ctx.warn("error: " .. tostring(type(err) == "table" and err.message or err))
    return 1
  end
  local entry = result.results[1]
  if not entry.ok then
    return time_refused(ctx, entry)
  end
  if opt.format == "json" then
    ctx.out(vim.json.encode(entry) .. "\n")
    return 0
  end
  local rep = entry.report
  for _, d in ipairs(rep.days) do
    ctx.say(
      ("%s\t%s\t+%d ~%d -%d =%d kept %d%s"):format(
        d.outcome,
        d.id,
        d.added,
        d.replaced,
        d.removed,
        d.unchanged,
        d.kept,
        d.error and ("\t" .. d.error) or ""
      )
    )
  end
  for _, c in ipairs(rep.conflicts) do
    ctx.warn(
      ("conflict: %s key %s (%s): changed by hand, left as it is"):format(c.id, c.key, c.why)
    )
  end
  return rep.failed > 0 and 1 or 0
end

---`time export [area] --from= --to= [--calendar=work|study|meetings|tasks] [--titles=full|busy] [--tz=] [--out=<file>]
---[--format=json]`: one calendar of a window as an iCalendar file (`tasks.time_export_ics`), the work time without a
---choice; stdout has the bytes `--out` writes.
TIME_SUBS.export = function(ctx, rest)
  local opt = ctx.args.opt
  if opt.format == "json" and opt.out then
    ctx.warn("error: time export writes --out or prints --format=json, not both")
    return 2
  end
  if #rest > 1 or not opt.from or not opt.to then
    ctx.warn(
      "error: usage: time export [area] --from= --to= [--calendar=work|study|meetings|tasks] [--titles=full|busy] [--tz=] [--out=<file>] [--format=json]"
    )
    return 2
  end
  local doc, err = contract.time_export_ics({
    from = opt.from,
    to = opt.to,
    area = rest[1],
    titles = opt.titles,
    tz = opt.tz,
    calendar = opt.calendar,
  }, { root = ctx.eo.root })
  if not doc then
    ctx.warn("error: " .. tostring(type(err) == "table" and err.message or err))
    return type(err) == "table" and err.code == "invalid_argument" and 2 or 1
  end
  for _, p in ipairs(doc.problems) do
    ctx.warn("warn: " .. p.file .. ": " .. p.msg)
  end
  if doc.open > 0 then
    ctx.warn(("warn: %d open entries (no end or no beginning) left out"):format(doc.open))
  end
  if opt.format == "json" then
    ctx.out(vim.json.encode(doc) .. "\n")
    return 0
  end
  if opt.out then
    local ok, werr = fsio.write_atomic(fsio.doc_path(opt.out --[[@as string]]), doc.text)
    if not ok then
      ctx.warn("error: " .. tostring(werr))
      return 1
    end
    ctx.say(("exported\t%d"):format(doc.count))
    return 0
  end
  -- the text ends its lines in CRLF, which `ctx.out` would turn into LF: each line is cleaned as any output is
  local lines = vim.split(doc.text, "\r\n", { plain = true })
  for i, l in ipairs(lines) do
    lines[i] = clean(l)
  end
  local put = ctx.io.bytes or ctx.io.out
  put(table.concat(lines, "\r\n"))
  return 0
end

---`time read <file.ics> [--from=] [--to=] [--tz=] [--type=] [--reason=] [--source=] [--format=json]`: the entries of
---an iCalendar file (`tasks.time_ics`), nothing written. With `--from` and `--to` the days of the window only, a
---series read in it.
TIME_SUBS.read = function(ctx, rest)
  local opt = ctx.args.opt
  local file = rest[1]
  if not file or #rest > 1 then
    ctx.warn(
      "error: usage: time read <file.ics> [--from=] [--to=] [--tz=] [--type=] [--reason=] [--source=] [--format=json]"
    )
    return 2
  end
  local text, rerr = fsio.read(fsio.doc_path(file))
  if not text then
    ctx.warn("error: cannot read " .. file .. ": " .. tostring(rerr))
    return 2
  end
  local doc, err = contract.time_read_ics({
    text = text,
    from = opt.from,
    to = opt.to,
    tz = opt.tz,
    type = opt.type,
    reason = opt.reason,
    source = opt.source,
  }, { root = ctx.eo.root })
  if not doc then
    ctx.warn("error: " .. tostring(type(err) == "table" and err.message or err))
    local code = type(err) == "table" and err.code
    return (code == "invalid_argument" or code == "payload_too_large") and 2 or 1
  end
  if opt.format == "json" then
    ctx.out(vim.json.encode(doc) .. "\n")
    return 0
  end
  for _, e in ipairs(doc.blocks.entries) do
    local time = e.all_day and "all-day" or (e.start .. "-" .. e["end"])
    ctx.say(("%s\t%s\t%s\t%s"):format(e.date, time, e.type, e.title or ""))
  end
  for _, m in ipairs(doc.report.messages) do
    ctx.warn("warn: " .. m)
  end
  return 0
end

---`tasks time list|stats|paths|gaps|add|set|remove|types|type|category|import|read|export ...`: the calendar entries that are no meetings (`<area>/TIME/<day>.md`)
---and the private study time (`<area>/STUDY/<day>.md`: `--calendar=study` of `list`, `add` and `export`, the id for `set` and
---`remove`).
---@param ctx Tasks.CliCtx
---@return integer code
commands.time = function(ctx)
  local sub = ctx.args.pos[1]
  local fn = sub and TIME_SUBS[sub]
  if sub ~= "set" then
    for _, k in ipairs({ "time", "start", "end", "title" }) do
      if ctx.args.opt[k] ~= nil then
        ctx.warn(("error: --%s belongs to time set"):format(k))
        return 2
      end
    end
  end
  if ctx.args.opt.date ~= nil and sub ~= "log" then
    ctx.warn("error: --date belongs to time log")
    return 2
  end
  if ctx.args.opt.path ~= nil and sub ~= "add" and sub ~= "set" then
    ctx.warn("error: --path belongs to time add and time set")
    return 2
  end
  if ctx.args.opt.point ~= nil and sub ~= "add" and sub ~= "set" then
    ctx.warn("error: --point belongs to time add and time set")
    return 2
  end
  if sub ~= "type" and sub ~= "category" then
    for k in pairs(TIME_TYPE_OPTS) do
      if ctx.args.opt[k] ~= nil then
        ctx.warn(("error: --%s belongs to time type and time category"):format(k))
        return 2
      end
    end
  end
  -- the figures, the gaps and an import are about the work time only: never study time without a word;
  -- `paths` always reads both and keeps them apart
  if
    ctx.args.opt.calendar ~= nil
    and fn
    and not vim.tbl_contains({ "list", "add", "export" }, sub)
  then
    ctx.warn(
      ("error: time %s does not take --calendar (list, add and export do; an id names its calendar)"):format(
        sub
      )
    )
    return 2
  end
  if fn then
    return fn(ctx, vim.list_slice(ctx.args.pos, 2))
  end
  -- `time` and `time <area>` are `time list`
  return TIME_SUBS.list(ctx, ctx.args.pos)
end

---`tasks decision add|list|show|answer`: what AI sessions decided, to be gone through later (`tasks_nvim.decisions`).
---@param ctx Tasks.CliCtx
---@return integer code
commands.decision = function(ctx)
  local decisions = require("tasks_nvim.decisions")
  local opt, pos = ctx.args.opt, ctx.args.pos
  local sub = pos[1]
  local usage =
    "error: usage: decision add <area> <title> | list [area] | show <id> | answer <id> (see --help)"
  local function str(name)
    local v = opt[name]
    return type(v) == "string" and v or nil
  end
  local function failed(err, info)
    ctx.warn("error: " .. tostring(type(err) == "table" and err.message or err))
    local code = type(info) == "table" and info.code or type(err) == "table" and err.code
    return code == "invalid_argument" and 2 or 1
  end

  if sub == "add" then
    if not pos[2] or not pos[3] or #pos > 3 then
      ctx.warn(usage)
      return 2
    end
    local d, err, info = decisions.add(pos[2], {
      title = pos[3],
      question = str("question"),
      options = opt.option or {},
      effects = opt.effect,
      chosen = tonumber(str("chosen")),
      why = str("why"),
      task = str("task"),
      refs = opt.ref,
      weight = str("weight"),
      reversible = not opt.irreversible,
      by = str("by"),
    }, { root = ctx.eo.root, dry_run = opt["dry-run"] == true })
    if not d then
      return failed(err, info)
    end
    ctx.say(("%s\t%s"):format(opt["dry-run"] and "would-record" or "recorded", d.id))
    return 0
  end

  if sub == "list" then
    if #pos > 2 then
      ctx.warn(usage)
      return 2
    end
    local doc, err = contract.decisions({
      area = pos[2],
      open = opt.open == true or nil,
      since = str("since"),
    }, { root = ctx.eo.root })
    if not doc then
      return failed(err)
    end
    if opt.format == "json" then
      ctx.out(vim.json.encode(doc) .. "\n")
      return 0
    end
    for _, d in ipairs(doc.items or {}) do
      local chose
      for _, o in ipairs(d.options) do
        chose = o.ai and o.text or chose
      end
      ctx.say(
        ("%s\t%s\t%s\t%s\t%s\t-> %s"):format(d.id, d.decided, d.weight, d.status, d.title, chose)
      )
    end
    ctx.say(("open\t%d"):format(doc.open_count))
    return 0
  end

  local id = pos[2]
  if (sub ~= "show" and sub ~= "answer") or not id or #pos > 2 then
    ctx.warn(usage)
    return 2
  end

  if sub == "show" then
    local d, err, info = decisions.read(id, { root = ctx.eo.root })
    if not d then
      return failed(err, info)
    end
    ctx.say(("%s\t%s\t%s\t%s\t%s"):format(d.id, d.decided, d.weight, d.status, d.title))
    ctx.say(
      ("by\t%s\t%s\t%s"):format(d.by, d.host or "", d.reversible and "reversible" or "irreversible")
    )
    if d.task then
      ctx.say("task\t" .. d.task)
    end
    for _, ref in ipairs(d.refs) do
      ctx.say("ref\t" .. ref)
    end
    for line in (d.why .. "\n"):gmatch("([^\n]*)\n") do
      ctx.say("why\t" .. line)
    end
    ctx.say("question\t" .. d.question)
    for _, o in ipairs(d.options) do
      local marks = (o.ai and " [chosen by the session]" or "")
        .. (o.chosen and " [answered]" or "")
      ctx.say(("option\t%d\t%s%s"):format(o.n, o.text, marks))
      if o.effect then
        ctx.say("effect\t" .. o.effect)
      end
    end
    if d.answer ~= "" then
      for line in (d.answer .. "\n"):gmatch("([^\n]*)\n") do
        ctx.say("answer\t" .. line)
      end
    end
    if d.follow then
      ctx.say("follow\t" .. d.follow)
    end
    ctx.say("etag\t" .. d.etag)
    return 0
  end

  local option = str("option") or (opt.option and opt.option[#opt.option])
  local d, err, info = decisions.answer(id, {
    ok = opt.ok == true or nil,
    option = option and (tonumber(option) or option) or nil,
    text = str("text"),
    other = str("other"),
    follow = str("follow"),
  }, { root = ctx.eo.root, dry_run = opt["dry-run"] == true, if_match = str("if-match") })
  if not d then
    return failed(err, info)
  end
  ---@cast info table
  ctx.say(("%s\t%s\t%s"):format(opt["dry-run"] and "would-answer" or "answered", d.id, d.status))
  if d.follow then
    ctx.say(("follow\t%s%s"):format(d.follow, info.followed and "" or "\t(made before, it stays)"))
  end
  -- the task written to is `followed`, also when the decision could not name it
  local area = info.followed and info.followed:match("^([^/]+)/")
  if area then
    require("tasks_nvim.index").write_area(area, { root = ctx.eo.root })
  end
  if info.follow_error then
    ctx.warn("warn: the follow-up: " .. tostring(info.follow_error))
  end
  return 0
end

---`tasks reports [area] [--kind=report|reference] [--format=json]`: the reports and reference works (`tasks.reports`).
---@param ctx Tasks.CliCtx
---@return integer code
commands.reports = function(ctx)
  local opt = ctx.args.opt
  if #ctx.args.pos > 1 then
    ctx.warn(
      "error: usage: reports [area] [--kind=report|reference] [--tag=<tag>] [--search=<words>] [--format=json]"
    )
    return 2
  end
  local doc, err = contract.reports({
    area = ctx.args.pos[1],
    kind = opt.kind --[[@as string|nil]],
    tag = opt.tag and tostring(opt.tag) or nil,
    search = opt.search and tostring(opt.search) or nil,
  }, { root = ctx.eo.root })
  if not doc then
    ctx.warn("error: " .. tostring(type(err) == "table" and err.message or err))
    return type(err) == "table" and err.code == "invalid_argument" and 2 or 1
  end
  if opt.format == "json" then
    ctx.out(vim.json.encode(doc) .. "\n")
    return 0
  end
  for _, r in ipairs(doc.items or {}) do
    ctx.say(("%s\t%s\t%s\t%s"):format(r.id, r.date or "", r.kind, r.title))
  end
  return 0
end

---`tasks note-new <area> --title=<text> [--tags=a,b] [--slug=<slug>] [--dry-run]`
---@param ctx Tasks.CliCtx
---@return integer code
commands["note-new"] = function(ctx)
  local opt = ctx.args.opt
  local area = ctx.args.pos[1]
  if not area or #ctx.args.pos > 1 or not opt.title then
    ctx.warn(
      "error: usage: note-new <area> --title=<text> [--tags=a,b] [--slug=<slug>] [--dry-run]"
    )
    return 2
  end
  local res, err = require("tasks_nvim.notes").new(area, {
    title = tostring(opt.title),
    tags = opt.tags and vim.split(tostring(opt.tags), ",", { plain = true }) or nil,
    slug = opt.slug and tostring(opt.slug) or nil,
    root = ctx.eo.root,
    today = ctx.eo.today,
    dry_run = opt["dry-run"] == true,
  })
  if not res then
    ctx.warn("error: " .. tostring(err))
    return 1
  end
  ctx.say(("note\t%s\t%s"):format(res.id, res.path))
  if opt["dry-run"] ~= true then
    -- the note is made either way: a failure of its table is a warning
    local root = vault.root({ root = ctx.eo.root })
    local _, ierr = require("tasks_nvim.notes_index").write(assert(root), area)
    if ierr then
      ctx.warn("warn: " .. ierr)
    end
  end
  return 0
end

---`tasks notes-index [area] [--dry-run]`: the generated table of the notes, of one area or of all.
---@param ctx Tasks.CliCtx
---@return integer code
commands["notes-index"] = function(ctx)
  if #ctx.args.pos > 1 then
    ctx.warn("error: usage: notes-index [area] [--dry-run]")
    return 2
  end
  local root, rerr = vault.root({ root = ctx.eo.root })
  if not root then
    ctx.warn("error: " .. tostring(rerr))
    return 1
  end
  local areas = ctx.args.pos[1] and { ctx.args.pos[1] }
    or vim.tbl_map(function(a)
      return a.name
    end, vault.areas(root))
  local code = 0
  for _, area in ipairs(areas) do
    local outcome, err = require("tasks_nvim.notes_index").write(
      root,
      area,
      { dry_run = ctx.args.opt["dry-run"] == true }
    )
    if not outcome then
      ctx.warn("error: " .. tostring(err))
      code = 1
    elseif outcome == "written" or outcome == "removed" then
      ctx.say(("notes-index\t%s\t%s"):format(outcome, area))
    end
  end
  return code
end

---`tasks report <area>/<name> [--format=json]`: the text of a report and its references (`tasks.report`).
---@param ctx Tasks.CliCtx
---@return integer code
commands.report = function(ctx)
  local id = ctx.args.pos[1]
  if not id or #ctx.args.pos > 1 then
    ctx.warn("error: usage: report <area>/<name> [--format=json]")
    return 2
  end
  local doc, err = contract.report(id, { root = ctx.eo.root })
  if not doc then
    ctx.warn("error: " .. tostring(type(err) == "table" and err.message or err))
    return type(err) == "table" and err.code == "invalid_argument" and 2 or 1
  end
  if ctx.args.opt.format == "json" then
    ctx.out(vim.json.encode(doc) .. "\n")
    return 0
  end
  ctx.say(("%s\t%s\t%s"):format(doc.report.id, doc.report.date or "", doc.report.title))
  for _, ref in ipairs(doc.refs or {}) do
    local target = ref.kind == "commit" and (ref.repo .. "@" .. ref.sha) or ref.target
    local extra = ref.done and "\tdone" or (ref.url and ("\t" .. ref.url) or "")
    ctx.say(("ref\t%s\t%s%s"):format(ref.kind, target, extra))
  end
  return 0
end

---`tasks report-named-by <area>/<name> [--finished] [--format=json]`: who names a report (`tasks.report_named_by`).
---@param ctx Tasks.CliCtx
---@return integer code
commands["report-named-by"] = function(ctx)
  local id = ctx.args.pos[1]
  if not id or #ctx.args.pos > 1 then
    ctx.warn("error: usage: report-named-by <area>/<name> [--finished] [--format=json]")
    return 2
  end
  local doc, err =
    contract.report_named_by(id, { root = ctx.eo.root, finished = ctx.args.opt.finished })
  if not doc then
    ctx.warn("error: " .. tostring(type(err) == "table" and err.message or err))
    return type(err) == "table" and err.code == "invalid_argument" and 2 or 1
  end
  if ctx.args.opt.format == "json" then
    ctx.out(vim.json.encode(doc) .. "\n")
    return 0
  end
  for _, item in ipairs(doc.items) do
    ctx.say(
      ("%s\t%s\t%s\t%s"):format(item.kind, item.id, item.date or item.status or "", item.title)
    )
  end
  return 0
end

---`tasks rule <ID> [--format=json]`: a rule of the rules-vault by its id (`tasks.rule`).
---@param ctx Tasks.CliCtx
---@return integer code
commands.rule = function(ctx)
  local id = ctx.args.pos[1]
  if not id or #ctx.args.pos > 1 then
    ctx.warn("error: usage: rule <ID> [--format=json]")
    return 2
  end
  local doc, err = contract.rule(id, { root = ctx.eo.root })
  if not doc then
    ctx.warn("error: " .. tostring(type(err) == "table" and err.message or err))
    return type(err) == "table" and err.code == "invalid_argument" and 2 or 1
  end
  if ctx.args.opt.format == "json" then
    ctx.out(vim.json.encode(doc) .. "\n")
    return 0
  end
  ctx.say(("%s\t%s\t%s"):format(doc.rule.id, doc.rule.ruleset, doc.rule.title))
  ctx.out(doc.text)
  return 0
end

---Say which milestones a write reached or opened again, one line each (`milestone-reached`, `milestone-reopened`).
---@param ctx table
---@param reached? string[]
---@param reopened? string[]
local function say_milestones(ctx, reached, reopened)
  for _, id in ipairs(reached or {}) do
    ctx.say(("milestone-reached\t%s"):format(id))
  end
  for _, id in ipairs(reopened or {}) do
    ctx.say(("milestone-reopened\t%s"):format(id))
  end
end

---`tasks milestone-new <area> "<title>" [--due= --includes= --close= --status= --summary= --slug=]`.
---@param ctx Tasks.CliCtx
---@return integer code
commands["milestone-new"] = function(ctx)
  local args, eo = ctx.args, ctx.eo
  local area = args.pos[1]
  local title = args.pos[2] or args.opt.title
  if not area or not title or #args.pos > 2 then
    ctx.warn(
      'error: usage: milestone-new <area> "<title>" [--due=YYYY-MM-DD] [--includes=a/b,c/d] [--close=manual]'
    )
    return 2
  end
  local res, err, info = require("tasks_nvim.milestones").new(area, {
    root = eo.root,
    today = eo.today,
    title = title,
    due = args.opt.due --[[@as string|nil]],
    includes = args.opt.includes --[[@as string|nil]],
    close = args.opt.close --[[@as string|nil]],
    status = args.opt.status --[[@as string|nil]],
    summary = args.opt.summary --[[@as string|nil]],
    slug = args.opt.slug --[[@as string|nil]],
  })
  if not res then
    ctx.warn("error: " .. tostring(err))
    for _, p in ipairs(info and info.details and info.details.problems or {}) do
      ctx.warn(("  %s\t%s"):format(p.code, p.target))
    end
    return info and info.code == "invalid_argument" and 2 or 1
  end
  ctx.say(("created\t%s\t%s"):format(res.id, res.path))
  -- made over members that are all done already: reached at once
  local settled = require("tasks_nvim.milestones").settle({ root = eo.root, today = eo.today })
  say_milestones(ctx, settled.reached, settled.reopened)
  return 0
end

---`tasks milestones [area] [--format=tsv|json]`: the milestones with status, due and progress (`tasks.milestones`).
---@param ctx Tasks.CliCtx
---@return integer code
commands.milestones = function(ctx)
  local doc, err = contract.milestones(
    { area = ctx.args.pos[1] },
    { root = ctx.eo.root, today = ctx.eo.today }
  )
  if not doc then
    ctx.warn("error: " .. tostring(type(err) == "table" and err.message or err))
    return type(err) == "table" and err.code == "not_found" and 2 or 1
  end
  if ctx.args.opt.format == "json" then
    ctx.out(vim.json.encode(doc) .. "\n")
    return 0
  end
  for _, m in ipairs(doc.items or {}) do
    ctx.say(
      ("%s\t%s\t%s\t%d/%d%s\t%s"):format(
        m.id,
        m.status or "?",
        m.due or "-",
        m.progress.members_done,
        m.progress.members,
        m.overdue and " overdue" or "",
        m.title
      )
    )
  end
  return 0
end

---Say what a hand-made close did, one line each.
---@param ctx table
---@param plans_closed string[]
---@param plan_summaries table<string, table>
---@param projects Tasks.ClosedProjects
local function say_closed(ctx, plans_closed, plan_summaries, projects)
  for _, plan_id in ipairs(plans_closed) do
    ctx.say(
      ("plan-closed\t%s\t%s"):format(
        plan_id,
        plan_view.plan_closed_text(plan_id, plan_summaries[plan_id])
      )
    )
  end
  for _, project_id in ipairs(projects.closed) do
    ctx.say(
      ("project-closed\t%s\t%s"):format(
        project_id,
        plan_view.project_closed_text(project_id, projects.summaries[project_id])
      )
    )
  end
  for _, note in ipairs(projects.notes) do
    ctx.warn("warn: " .. note)
  end
end

---`plan-close <id>` / `project-close <id>`: finish by hand (`done_flow.close_by_hand`), the same as `:Tasks plan-close`.
---@param ctx table
---@param kind "plan"|"project"
---@return integer
local function close_by_hand(ctx, kind)
  local args, eo = ctx.args, ctx.eo
  local id = args.pos[1]
  if not id or #args.pos > 1 then
    ctx.warn(("error: usage: %s-close <area>/<slug>"):format(kind))
    return 2
  end
  local res = done_flow.close_by_hand(kind, id, { root = eo.root, today = eo.today })
  if res.already then
    ctx.say(("already	%s	%s"):format(id, res.already))
    return 0
  end
  -- the notes of the plan or project come before the verdict (those of a project a plan took with it after it)
  for _, note in ipairs(res.notes) do
    ctx.warn("warn: " .. note)
  end
  if res.holding then
    local n = #res.holding
    local s = n == 1 and "" or "s"
    local what = kind == "plan" and ("task" .. s)
      or ("task" .. s .. ", plan" .. s .. ", learning path" .. s .. " or sub-project" .. s)
    ctx.warn(
      ("error: %s still has %d open %s: %s"):format(id, n, what, table.concat(res.holding, ", "))
    )
    return 1
  end
  if res.err then
    ctx.warn("error: " .. res.err)
    return 1
  end
  say_closed(ctx, res.plans_closed, res.plan_summaries, res.projects)
  say_milestones(ctx, res.milestones_reached)
  return 0
end

commands["plan-close"] = function(ctx)
  return close_by_hand(ctx, "plan")
end

commands["project-close"] = function(ctx)
  return close_by_hand(ctx, "project")
end

commands["next"] = function(ctx)
  local area, ok = area_arg(ctx, "next")
  if not ok then
    return 2
  end
  local machine = ctx.args.opt.machine --[[@as string|nil]]
  local why = ctx.args.opt.why == true
  local count = machine and 8 or 3
  if ctx.args.opt.n then
    local n, nerr = to_int(ctx.args.opt.n --[[@as string]], "--n")
    if not n or n < 1 then
      ctx.warn("error: " .. (nerr or "--n must be at least 1"))
      return 2
    end
    count = n
  end
  local actor = ctx.args.opt.actor --[[@as string|nil]]
  if actor and not (model.is_actor(actor) or actor == "none") then
    ctx.warn("error: unknown actor in --actor: " .. actor .. " (expected cdx, me, pair or none)")
    return 2
  end
  local format = ctx.args.opt.format or (ctx.args.opt.json and "json") or "text"
  if ctx.args.opt.json and format ~= "json" then
    ctx.warn("error: --json is --format=json: give one of them")
    return 2
  end
  if format ~= "text" and format ~= "json" and not (format == "list" and machine) then
    ctx.warn("error: --format must be text or json, with --machine also list")
    return 2
  end
  if why and not machine then
    ctx.warn("error: --why needs --machine")
    return 2
  end
  if why and format == "list" then
    ctx.warn("error: --why names private tasks: not in a list to send")
    return 2
  end
  if ctx.eo.today ~= nil and not model.is_date(ctx.eo.today) then
    ctx.warn("error: --today must be YYYY-MM-DD, got '" .. tostring(ctx.eo.today) .. "'")
    return 2
  end
  local want_model = nil
  if ctx.args.opt.model ~= nil then
    want_model = model.model_filter_word(ctx.args.opt.model)
    if not want_model then
      ctx.warn("error: --model takes one model word or none")
      return 2
    end
  end
  local not_category = nil
  if ctx.args.opt["not-category"] then
    not_category = {}
    for word in tostring(ctx.args.opt["not-category"]):gmatch("[^,]+") do
      local c = vim.trim(word)
      if not model.is_category(c) then
        ctx.warn("error: unknown category in --not-category: " .. c)
        return 2
      end
      not_category[#not_category + 1] = c
    end
  end
  local not_tag = nil
  if ctx.args.opt["no-tag"] ~= nil then
    not_tag = split_commas(tostring(ctx.args.opt["no-tag"]))
    if #not_tag == 0 then
      ctx.warn("error: --no-tag needs a value")
      return 2
    end
  end
  if format == "json" then
    return contract_cli.next_json(
      ctx,
      area,
      count,
      actor,
      not_category,
      not_tag,
      want_model,
      machine,
      why or nil
    )
  end
  local pick, err = next_pick.pick_from_vault({
    root = ctx.eo.root,
    today = ctx.eo.today,
    -- the reminders are for the person here, not for a machine
    reminders = machine == nil,
    area = area,
    actor = actor,
    not_category = not_category,
    not_tag = not_tag,
    model = want_model,
    machine = machine,
    sending = format == "list",
    n = count - 1,
    by = ctx.args.opt.by --[[@as string|nil]],
  })
  if not pick then
    ctx.warn("error: " .. tostring(type(err) == "table" and err.message or err))
    return 1
  end
  for _, note in ipairs(pick.file_notes or {}) do
    ctx.warn("warn: " .. note)
  end
  if format == "list" then
    for _, line in ipairs(require("tasks_nvim.next_list").lines(pick)) do
      ctx.say(line)
    end
    -- for whoever sends it: not a part of the list
    for _, e in ipairs(plan_view.omitted_counts(pick.omitted)) do
      ctx.warn(("left out: %d %s"):format(e.count, e.reason))
    end
  else
    for _, line in ipairs(plan_view.next_lines(pick, why)) do
      ctx.say(line)
    end
  end
  for _, e in ipairs(pick.incomplete or {}) do
    ctx.warn("warn: cannot read directory " .. e .. " (the answer may be incomplete)")
  end
  return 0
end

---`index [<area>] --staged --check`: whether the staged `ROADMAP/TASKS.md` of `area` (default: of every area with a
---staged change below `ROADMAP/`) is the one the staged tasks render to. Writes and stages nothing; one line `stale`
---per area that is not, with what to type, and exit 1. It reads only those areas, so it is fast enough for the
---vault's pre-commit hook (`tasks hook install`).
---@param ctx table
---@param area string|nil
---@return integer
local function staged_check(ctx, area)
  local root = ctx.eo.root
  local areas = { area }
  if not area then
    local found, err = index.staged_areas({ root = root })
    if not found then
      ctx.warn("error: " .. tostring(err))
      return 1
    end
    areas = found
  end
  local stale = {}
  for _, name in ipairs(areas) do
    local res, err = index.stage_area(name, { root = root, check = true })
    if not res then
      ctx.warn("error: " .. name .. ": " .. tostring(err))
      return 1
    end
    if res.action == "stale" then
      stale[#stale + 1] = name
      ctx.say(
        ("stale\t%s\t%d open\t%s (%s)"):format(res.area, res.open, res.path, tostring(res.reason))
      )
    end
  end
  if #stale == 0 then
    ctx.say(("index --staged --check: %d area(s) up to date"):format(#areas))
    return 0
  end
  ctx.warn("the staged index does not match the staged task files; to fix, from the vault root:")
  for _, name in ipairs(stale) do
    ctx.warn("  tasks index " .. name .. " --staged")
  end
  ctx.warn(
    "  then commit the staging area as it is (`git commit -m ...`, no paths: `git commit -- <paths>` takes the"
      .. " tree's TASKS.md, not the staged one)"
  )
  ctx.warn(
    "  or, in a vault shared by several sessions: `tasks commit <your paths>... --message=<text>`"
      .. " (commits them with an index generated from that commit)"
  )
  return 1
end

---Clear the claims of tasks another clone finished (`claims.sweep_orphans`), one line each; a vault that cannot be found
---is the caller's error to report.
---@param ctx table
local function sweep_orphan_claims(ctx)
  local root = vault.root({ root = ctx.eo.root })
  if not root then
    return
  end
  for _, id in ipairs(require("tasks_nvim.claims").sweep_orphans(root)) do
    ctx.say("released orphaned claim: " .. id)
  end
end

function commands.index(ctx)
  local args, eo = ctx.args, ctx.eo
  if #args.pos > 1 then
    ctx.warn("error: index takes at most one area")
    return 2
  end
  if not args.opt.check then
    sweep_orphan_claims(ctx)
  end
  if args.opt.staged and args.opt.check then
    if args.opt.all then
      ctx.warn("error: index --staged --check takes an area or none, and no --all")
      return 2
    end
    return staged_check(ctx, args.pos[1])
  end
  if args.opt.staged then
    if not args.pos[1] or args.opt.all then
      ctx.warn("error: index --staged takes one area, and no --all (--check only reports)")
      return 2
    end
    local res, err = index.stage_area(args.pos[1], { root = eo.root })
    if not res then
      ctx.warn("error: " .. tostring(err))
      return 1
    end
    ctx.say(("%s	%s	%d open	%s (staged)"):format(res.action, res.area, res.open, res.path))
    -- The index is built from these as well: a file that is not the caller's (an autostash that hit a conflict
    -- stages the whole tree) must be seen before the commit, not after the push.
    for _, path in ipairs(res.staged or {}) do
      ctx.say("staged	" .. path)
    end
    if res.staged and #res.staged > 0 then
      ctx.warn(
        "note: the index counts the staged files above; one that is not yours: `git restore --staged <path>`, then run again"
      )
    end
    if res.tree_differs then
      ctx.warn(
        (
          "note: the working tree keeps its %s, so `check` (it reads the tree) still calls it index-stale; the commit"
          .. " holds the staged one. Do not `git add` it now: that stages the tree's old index over this one."
          .. " In a checkout of your own: after the commit, `git checkout -- %s`"
        ):format(res.path, res.path)
      )
    end
    return 0
  end
  local opts = { root = eo.root, check = args.opt.check == true }
  local results, errors
  local whole_vault = not (args.pos[1] and not args.opt.all)
  if args.pos[1] and not args.opt.all then
    local res, err = index.write_area(args.pos[1], opts)
    results, errors = res and { res } or {}, err and { args.pos[1] .. ": " .. err } or {}
  else
    results, errors = index.write_all(opts)
  end
  if not results then
    ctx.warn("error: " .. tostring(errors[1]))
    return 1
  end

  local counts = { written = 0, removed = 0, unchanged = 0, stale = 0 }
  for _, r in ipairs(results) do
    counts[r.action] = counts[r.action] + 1
    if r.action ~= "unchanged" then
      local reason = r.reason and (" (" .. r.reason .. ")") or ""
      ctx.say(("%s\t%s\t%d open\t%s%s"):format(r.action, r.area, r.open, r.path, reason))
    end
  end
  for _, e in ipairs(errors) do
    ctx.warn("error: " .. e)
  end
  if opts.check then
    ctx.say(
      ("index --check: %d area(s), %d stale, %d error(s)"):format(#results, counts.stale, #errors)
    )
    return (counts.stale > 0 or #errors > 0) and 1 or 0
  end
  ctx.say(
    ("index: %d area(s), %d written, %d removed, %d unchanged, %d error(s)"):format(
      #results,
      counts.written,
      counts.removed,
      counts.unchanged,
      #errors
    )
  )
  -- A run over the whole vault is the moment the series of the figures grows by today (the count reads the vault
  -- once more, through the parse cache the index just filled).
  -- Only a vault that keeps a series (the folder is there), and never the reason for the index to fail.
  local root = vault.root(eo)
  if whole_vault and not args.opt["no-history"] and root and history.exists(root) then
    local recorded, rerr
    local view, verr = contract.view({ root = root })
    if view then
      recorded, rerr = history.record(view, { today = eo.today })
    end
    if recorded and recorded.rows > 0 then
      ctx.say(("history\t%d row(s)\t%s"):format(recorded.rows, recorded.file))
    elseif not recorded then
      ctx.warn("warn: history not recorded: " .. contract.redact(root, tostring(verr or rerr)))
    end
  end
  return #errors > 0 and 1 or 0
end

---@param ctx Tasks.CliCtx
---@param res table
local function report_index(ctx, res)
  if res.sync_copies then
    ctx.warn(
      ("warn: a sync service left a conflict copy beside this file (%s): what is only there is not in the task; run `check`"):format(
        fsio.clean(table.concat(res.sync_copies, ", "))
      )
    )
  end
  if res.index_err then
    ctx.warn("warn: index not updated: " .. res.index_err)
  elseif res.index and res.index.action ~= "unchanged" then
    ctx.say(("index\t%s\t%s"):format(res.index.action, res.index.path))
  end
end

---After `new`: open tasks of the area whose title the new one nearly repeats (`check`'s hint `title-near-duplicate`).
---The task is written all the same: a likeness is a suspicion. `warn: title-near-duplicate: <msg>` per task.
---@param ctx Tasks.CliCtx
---@param id string  # the new task
---@param title string
---@param root string|nil
local function near_duplicate_warnings(ctx, id, title, root)
  local area, slug = vault.parse_id(id)
  if not area then
    return
  end
  local tasks = require("tasks_nvim.scan").area(area, { root = root })
  local near_dup = require("tasks_nvim.near_dup")
  for _, m in ipairs(near_dup.matches(title, slug, tasks or {}, id)) do
    ctx.warn("warn: title-near-duplicate: " .. near_dup.message(m.task))
  end
end

function commands.new(ctx)
  local args, eo = ctx.args, ctx.eo
  local opt = args.opt
  local area = args.pos[1]
  local title = args.pos[2] or opt.title
  if not area or not title or #args.pos > 2 then
    ctx.warn('error: usage: new <area> "<title>" [options]')
    return 2
  end
  local new_opts = {
    root = eo.root,
    today = eo.today,
    title = title,
    kind = opt.kind --[[@as string|nil]],
    prio = opt.prio --[[@as string|nil]],
    effort = opt.effort --[[@as string|nil]],
    tags = opt.tags --[[@as string|nil]],
    category = opt.category --[[@as string|nil]],
    scope = opt.scope --[[@as string|nil]],
    severity = opt.severity --[[@as string|nil]],
    outcome = opt.outcome --[[@as string|nil]],
    outcome_reason = opt.reason --[[@as string|nil]],
    value = opt.value --[[@as string|nil]],
    xp = opt.xp --[[@as string|nil]],
    actor = opt.actor --[[@as string|nil]],
    model = opt.model --[[@as string|nil]],
    after = opt.after --[[@as string|nil]],
    order = opt.order --[[@as string|nil]],
    plan = opt.plan --[[@as string|nil]],
    touches = opt.touches --[[@as string|nil]],
    project = opt.project --[[@as string|nil]],
    phase = opt.phase --[[@as string|nil]],
    refs = opt.refs --[[@as string|nil]],
    web_links = opt.links --[[@as string|nil]],
    code = opt.code --[[@as string|nil]],
    icon = opt.icon --[[@as string|nil]],
    cover = opt.cover --[[@as string|nil]],
    due = opt.due --[[@as string|nil]],
    start = opt.start --[[@as string|nil]],
    created = opt.created --[[@as string|nil]],
    repeat_every = opt["repeat"] --[[@as string|nil]],
    repeat_from = opt["repeat-from"] --[[@as string|nil]],
    repeat_after = opt["repeat-after"] --[[@as string|nil]],
    lang = opt.lang --[[@as "de"|"en"|nil]],
    summary = opt.summary --[[@as string|nil]],
    slug = opt.slug --[[@as string|nil]],
    status = opt.status --[[@as string|nil]],
    waits_for = opt["waits-for"] --[[@as string|nil]],
    folder = opt.folder == true,
    index = not opt["no-index"],
  }
  -- the text of the sections, for a script that makes many tasks at once: beside it an empty section gets no
  -- template comment (`check` warns `empty-template-body` about those)
  local texts = {}
  for _, key in ipairs({ "context", "acceptance", "notes" }) do
    if opt[key] ~= nil then
      if type(opt[key]) ~= "string" or vim.trim(opt[key]) == "" then
        ctx.warn(("error: --%s needs a text"):format(key))
        return 2
      end
      texts[key] = opt[key]
    end
  end
  if next(texts) then
    new_opts.body = mutate.body_sections(texts, new_opts.lang)
  end
  -- `a,b`: one task in each area, the same text in all; every area is tried as a dry run first, so a bad one
  -- stops the whole thing before anything is written
  local made, merr = mutate.new_many(area, new_opts)
  if not made then
    ctx.warn("error: " .. tostring(merr))
    return 1
  end
  for _, res in ipairs(made) do
    ctx.say(("created\t%s\t%s"):format(res.id, res.path))
    if res.ambiguous then
      ctx.warn("warn: " .. require("tasks_nvim.wikilinks").ambiguity_message(res.ambiguous))
    end
    -- the file is written as asked (a plan may follow); a relation that names nothing is a word, as `check` would say
    if new_opts.plan or new_opts.project or new_opts.phase then
      local problems = require("tasks_nvim.edges").validate(res.id, {
        plan = new_opts.plan,
        project = new_opts.project,
        phase = new_opts.phase,
      }, { root = eo.root })
      for _, problem in ipairs(problems or {}) do
        ctx.warn("warn: " .. res.id .. ": " .. problem.message)
      end
    end
    -- the plans it plays into, read as `set` reads them (ids or wikilinks); a plan that does not exist yet is a word
    if new_opts.touches then
      local problems = require("tasks_nvim.edges").touches_problems(
        new_opts.touches,
        new_opts.plan,
        { root = eo.root }
      )
      for _, problem in ipairs(problems or {}) do
        ctx.warn("warn: " .. res.id .. ": " .. problem.message)
      end
    end
    near_duplicate_warnings(ctx, res.id, title, eo.root)
    report_index(ctx, res)
  end
  return 0
end

---The kind of the open plan, project or learning path file an id names (`nil`: none; an open task is looked for
---first by the caller).
---@param id string
---@param root? string
---@return "plan"|"project"|"path"|nil
local function file_kind_of(id, root)
  if require("tasks_nvim.paths").find(id, { root = root }) then
    return "path"
  elseif require("tasks_nvim.plans").find(id, { root = root }) then
    return "plan"
  elseif require("tasks_nvim.projects").find(id, { root = root }) then
    return "project"
  end
  return nil
end

---`set` on a plan, project or learning path file (`plans.set` with `kind`, the same as `plan_set`, `project_set` and
---`path_set` of the write door): its frontmatter keys (`plans.SET_KEYS`), an empty value removes one.
---@param ctx Tasks.CliCtx
---@param id string
---@param patch table<string, any>
---@param kind "plan"|"project"|"path"
---@return integer code
local function set_file(ctx, id, patch, kind)
  local file_patch = {}
  for key, value in pairs(patch) do
    file_patch[key] = value == mutate.REMOVE and vim.NIL or value
  end
  local res, err, info = require("tasks_nvim.plans").set(
    id,
    file_patch,
    { root = ctx.eo.root, today = ctx.eo.today, kind = kind }
  )
  if not res then
    ctx.warn("error: " .. tostring(err))
    return (info and info.code == "invalid_argument") and 2 or 1
  end
  ctx.say(("set\t%s\t%s\t%s"):format(res.id, res.changed and "changed" or "unchanged", res.path))
  for _, note in ipairs(res.notes or {}) do
    ctx.warn("note: " .. note)
  end
  return 0
end

function commands.set(ctx)
  local args, eo = ctx.args, ctx.eo
  local id = args.pos[1]
  if not id or #args.pos < 2 then
    ctx.warn("error: usage: set <area>/<slug> key=value [key=value ...]")
    return 2
  end
  local patch = {}
  for i = 2, #args.pos do
    local key, value = args.pos[i]:match("^([%w_]+)=(.*)$")
    if not key then
      ctx.warn("error: expected key=value, got " .. args.pos[i])
      return 2
    end
    patch[key] = value == "" and mutate.REMOVE or value
  end
  -- an id that names no open task may name a plan, project or learning path file: its frontmatter is set there
  if not scan.find(id, { root = eo.root }) then
    local kind = file_kind_of(id, eo.root)
    if kind then
      return set_file(ctx, id, patch, kind)
    end
  end
  if patch.status == "doing" then
    -- A guard rail, not a lock (nothing is refused because of plan or meta fields): a headless session that
    -- starts a task marked for the human gets told.
    local current = scan.find(id, { root = eo.root })
    if current and model.actor(current) == "me" then
      ctx.warn(
        ("warn: %s is for you (actor: me); a headless session should not start it"):format(id)
      )
    end
  end
  local co = claim_opts(args.opt)
  local before = co.force and claims.read(vault.root(eo) or "", id) or nil
  local res, err = mutate.set(
    id,
    patch,
    vim.tbl_extend(
      "force",
      { root = eo.root, today = eo.today, index = not args.opt["no-index"] },
      co
    )
  )
  if not res then
    ctx.warn("error: " .. tostring(err))
    return 1
  end
  claims.record_override(
    id,
    before,
    vim.tbl_extend("force", { root = eo.root, today = eo.today }, co)
  )
  ctx.say(("set\t%s\t%s\t%s"):format(res.id, res.changed and "changed" or "unchanged", res.path))
  if res.point_err then
    ctx.warn("note: " .. res.point_err)
  end
  report_index(ctx, res)
  return 0
end

---`waits [<area>] [--format=tsv|json]`: what the parked tasks wait for.
function commands.waits(ctx)
  local format = ctx.args.opt.format or "tsv"
  if format ~= "tsv" and format ~= "json" then
    ctx.warn("error: --format must be tsv or json")
    return 2
  end
  local area, area_ok = area_arg(ctx, "waits")
  if not area_ok then
    return 2
  end
  if format == "json" then
    return contract_cli.waits_json(ctx, area)
  end
  local open, skipped, errors = scan.open_tasks({ root = ctx.eo.root, area = area })
  if not open then
    ctx.warn("error: " .. tostring(skipped))
    return 1
  end
  local sum = waits.summary(open)
  for _, k in ipairs(sum.keys) do
    ctx.say(("%s\t%d\t%s"):format(k.key, k.count, fsio.clean(table.concat(k.areas, ","))))
  end
  ctx.say(("parked without a reason: %d"):format(sum.without))
  if sum.invalid > 0 then
    ctx.say(("parked with an invalid waits_for: %d (see check)"):format(sum.invalid))
  end
  ctx.say(("parked: %d"):format(sum.parked))
  if type(errors) == "table" and #errors > 0 then
    for _, e in ipairs(errors) do
      ctx.warn("warn: cannot read directory " .. e)
    end
    return 1
  end
  return 0
end

---`releases [<area>] [--format=tsv|json] [--repos-dir=path]`: where the release of the plans and projects stands.
function commands.releases(ctx)
  local format = ctx.args.opt.format or "tsv"
  if format ~= "tsv" and format ~= "json" then
    ctx.warn("error: --format must be tsv or json")
    return 2
  end
  local area, area_ok = area_arg(ctx, "releases")
  if not area_ok then
    return 2
  end
  local repos_dir = ctx.args.opt["repos-dir"] --[[@as string|nil]]
  if format == "json" then
    return contract_cli.release_state_json(ctx, area, repos_dir)
  end
  local doc, err = require("tasks_nvim.contract").release_state(
    { area = area },
    { root = ctx.eo.root, repos_dir = repos_dir }
  )
  if not doc then
    ctx.warn("error: " .. tostring(type(err) == "table" and err.message or err))
    return 1
  end
  for _, i in ipairs(doc.items) do
    ctx.say(
      ("%s\t%s@%s\t%s\t%s\t%s"):format(
        fsio.clean(i.id),
        fsio.clean(i.repo),
        i.want,
        i.state,
        fsio.clean(i.tag or ""),
        fsio.clean(i.suggest or "")
      )
    )
  end
  return 0
end

---`release-notes <repo>@<tag> [--format=tsv|json] [--repos-dir=path]`: the tasks and plans of a release tag.
commands["release-notes"] = function(ctx)
  local format = ctx.args.opt.format or "tsv"
  local spec = ctx.args.pos[1]
  if (format ~= "tsv" and format ~= "json") or not spec or #ctx.args.pos > 1 then
    ctx.warn("error: usage: release-notes <repo>@<vX.Y.Z> [--format=tsv|json] [--repos-dir=path]")
    return 2
  end
  local doc, err = require("tasks_nvim.release_notes").collect(spec, {
    root = ctx.eo.root,
    repos_dir = ctx.args.opt["repos-dir"] --[[@as string|nil]],
  })
  if not doc then
    ctx.warn("error: " .. tostring(err))
    return 2
  end
  if format == "json" then
    local json = require("lib.nvim.json.canonical")
    for _, key in ipairs({ "tasks", "targets", "incomplete" }) do
      doc[key] = json.array(doc[key])
    end
    ctx.say(json.encode(doc))
    return #doc.incomplete > 0 and 1 or 0
  end
  ctx.say(("%s@%s\tsince %s"):format(doc.repo, doc.tag, doc.previous or "the first commit"))
  for _, t in ipairs(doc.tasks) do
    ctx.say(
      ("task\t%s\t%s\t%s"):format(
        fsio.clean(t.id),
        t.done and "done" or "open",
        fsio.clean(t.title)
      )
    )
  end
  for _, p in ipairs(doc.targets) do
    ctx.say(
      ("%s\t%s\t%s\t%s"):format(
        p.kind,
        fsio.clean(p.id),
        p.finished and "done" or "open",
        fsio.clean(p.title)
      )
    )
  end
  for _, e in ipairs(doc.incomplete) do
    ctx.warn("warn: cannot read " .. e)
  end
  return #doc.incomplete > 0 and 1 or 0
end

---`release <key> [--dry-run]`: every parked task that waits for the key goes back to `open`.
function commands.release(ctx)
  local args, eo = ctx.args, ctx.eo
  local key = args.pos[1]
  if not key or #args.pos > 1 then
    ctx.warn("error: usage: release <key> [--dry-run]   (the keys: `waits`)")
    return 2
  end
  if not model.is_waits_for(key) then
    ctx.warn("error: " .. model.waits_for_error(key))
    return 2
  end
  local res, err = require("tasks_nvim.batch").release(key, {
    root = eo.root,
    today = eo.today,
    index = not args.opt["no-index"],
    dry_run = args.opt["dry-run"] == true,
  })
  if not res then
    ctx.warn("error: " .. tostring(err))
    return 1
  end
  for _, e in ipairs(res.incomplete) do
    ctx.warn("warn: cannot read directory " .. e .. " (tasks in it were not looked at)")
  end
  if #res.ids == 0 then
    ctx.warn(("error: no parked task waits for '%s' (the keys in use: `waits`)"):format(key))
    return 1
  end
  if res.dry_run then
    for _, id in ipairs(res.ids) do
      ctx.say("would-release\t" .. fsio.clean(id))
    end
    ctx.say(("release\t%s\tdry-run\t%d task(s); nothing written"):format(key, #res.ids))
    return #res.incomplete > 0 and 1 or 0
  end
  local done = assert(res.result)
  for _, changed in ipairs(done.changed) do
    ctx.say("released\t" .. fsio.clean(changed.id))
  end
  for _, id in ipairs(done.unchanged) do
    ctx.say("unchanged\t" .. fsio.clean(id))
  end
  for _, f in ipairs(done.failed) do
    ctx.warn(("error: %s: %s"):format(f.id, f.err))
  end
  for _, e in ipairs(done.index_errors) do
    ctx.warn("warn: index " .. e)
  end
  ctx.say(("release\t%s\t%d released, %d failed"):format(key, #done.changed, #done.failed))
  return (#done.failed > 0 or #res.incomplete > 0) and 1 or 0
end

---One line per member: the test sheets of the repos name a task by its id (`task = "<area>/<slug>"`), which the
---engine does not read, so the reader is told what to look for (the id has no shell character: it was checked).
---@param ctx table
---@param members { task: Tasks.Task }[]
local function say_sheet_hints(ctx, members)
  for _, m in ipairs(members) do
    local id = m.task.id
    ctx.say(
      ('search-repos\t%s\ta test sheet in a repo may name this task: for r in "$REPOS_DIR"/*/; do git -C "$r" grep -n -F \'%s\'; done'):format(
        fsio.clean(id),
        fsio.clean(id)
      )
    )
  end
end

---`merge <target>|--new=<area> "<title>" <id>... [--dry-run] [--force --note=<why>]`: acceptance tasks into one round.
function commands.merge(ctx)
  local args, eo = ctx.args, ctx.eo
  local merge = require("tasks_nvim.merge")
  local pos = vim.deepcopy(args.pos)
  local opts = {
    root = eo.root,
    today = eo.today or model.today(),
    by = args.opt.by --[[@as string|nil]],
    force = args.opt.force == true,
    note = args.opt.note --[[@as string|nil]],
  }
  local new = args.opt.new
  if new ~= nil then
    local title = table.remove(pos, 1)
    if type(new) ~= "string" or title == nil then
      ctx.warn('error: usage: merge --new=<area> "<title>" <id> <id> ...')
      return 2
    end
    opts.new = { area = new, title = title }
  else
    opts.target = table.remove(pos, 1)
    if opts.target == nil then
      ctx.warn(
        'error: usage: merge <target-id> <id> <id> ...   or   merge --new=<area> "<title>" <id> <id> ...'
      )
      return 2
    end
  end
  opts.ids = pos
  local plan, err = merge.plan(opts)
  if not plan then
    ctx.warn("error: " .. tostring(err))
    return 2
  end
  if #plan.refusals > 0 then
    for _, r in ipairs(plan.refusals) do
      ctx.warn(("refused\t%s\t%s"):format(fsio.clean(r.id), fsio.clean(r.why)))
    end
    ctx.warn(
      ("error: merge refused, nothing was written (%d task(s) in the way)"):format(#plan.refusals)
    )
    return 1
  end
  for _, w in ipairs(plan.warnings) do
    ctx.warn("warn: " .. fsio.clean(w))
  end
  if args.opt["dry-run"] then
    if plan.new and not plan.target then
      ctx.say(("would-create\t%s\t%d task(s)"):format(fsio.clean(plan.new.title), #plan.members))
    end
    for _, m in ipairs(plan.members) do
      ctx.say(("would-merge\t%s"):format(fsio.clean(m.task.id)))
    end
    for _, id in ipairs(plan.skipped) do
      ctx.say(("already-merged\t%s"):format(fsio.clean(id)))
    end
    for _, r in ipairs(plan.repoints) do
      ctx.say(("would-repoint\t%s\t%s"):format(fsio.clean(r.id), r.key))
    end
    for _, pn in ipairs(plan.plan_notes) do
      ctx.say(("would-note\t%s"):format(fsio.clean(pn.plan)))
    end
    say_sheet_hints(ctx, plan.members)
    ctx.say(("merge\tdry-run\t%d task(s); nothing written"):format(#plan.members))
    return 0
  end
  local log = merge.apply(plan)
  for _, line in ipairs(log.done) do
    ctx.say(line)
  end
  say_sheet_hints(ctx, plan.members)
  if log.failed then
    ctx.warn("error: merge stopped: " .. fsio.clean(log.failed) .. " (the same call continues it)")
    return 1
  end
  ctx.say(("merge\t%s\t%d task(s)"):format(fsio.clean(log.id or "?"), #plan.members))
  return 0
end

---`<container>#<ref>` of `promote` and `unpromote`: the container id and the key (or `n` / `#n`, a position).
---@param arg string|nil
---@return string|nil container
---@return string|integer|nil ref
local function point_arg(arg)
  local container, ref = (arg or ""):match("^([^#%s]+/[^#%s]+)#(%S+)$")
  if not container then
    return nil
  end
  return container, tonumber(ref) or ref
end

function commands.promote(ctx)
  local args, eo = ctx.args, ctx.eo
  local container, ref = point_arg(args.pos[1])
  if not container or #args.pos > 1 then
    ctx.warn(
      "error: usage: promote <area>/<slug>#<key|n> [--area=a] [--title=t] [--actor=cdx|me|pair] [--tags=a,b] [--after=id,id] [--effort=XS..XL] [--dry-run] [--no-index]"
    )
    return 2
  end
  local res, err = require("tasks_nvim.promote").promote(container, ref, {
    root = eo.root,
    today = eo.today,
    area = args.opt.area --[[@as string|nil]],
    title = args.opt.title --[[@as string|nil]],
    actor = args.opt.actor --[[@as string|nil]],
    tags = args.opt.tags --[[@as string|nil]],
    after = args.opt.after --[[@as string|nil]],
    effort = args.opt.effort --[[@as string|nil]],
    dry_run = args.opt["dry-run"] == true,
    index = not args.opt["no-index"],
  })
  if not res then
    ctx.warn("error: " .. tostring(err))
    return 1
  end
  ctx.say(
    ("%s\t%s\t%s\t%d line(s) moved"):format(
      res.dry_run and "would-promote" or "promoted",
      res.point,
      res.id,
      res.moved
    )
  )
  return 0
end

function commands.unpromote(ctx)
  local args, eo = ctx.args, ctx.eo
  local container, ref = point_arg(args.pos[1])
  if not container or #args.pos > 1 then
    ctx.warn("error: usage: unpromote <area>/<slug>#<key|n> [--dry-run]")
    return 2
  end
  local res, err = require("tasks_nvim.promote").unpromote(container, ref, {
    root = eo.root,
    today = eo.today,
    dry_run = args.opt["dry-run"] == true,
    index = not args.opt["no-index"],
  })
  if not res then
    ctx.warn("error: " .. tostring(err))
    return 1
  end
  ctx.say(
    ("%s\t%s#%s\t%s"):format(
      res.dry_run and "would-unpromote" or "unpromoted",
      res.container,
      tostring(res.key),
      res.id
    )
  )
  return 0
end

function commands.answer(ctx)
  local args, eo = ctx.args, ctx.eo
  local id, question, choice = args.pos[1], args.pos[2], args.pos[3]
  if not id or not question or not choice or #args.pos > 3 then
    ctx.warn("error: usage: answer <area>/<slug> <q1|#n> <n|clear>")
    return 2
  end
  local option = choice == "clear" and 0 or tonumber(choice)
  if option == nil or option % 1 ~= 0 or option < 0 then
    ctx.warn("error: the option is a whole number from 1, or `clear`")
    return 2
  end
  local res, err = mutate.edit_text(id, function(text)
    local new_text, info, qerr = questions.answer(text, question, option)
    if not new_text then
      return nil, qerr
    end
    return new_text, nil, { key = info and info.key or question }
  end, { root = eo.root, today = eo.today, index = not args.opt["no-index"] })
  if not res then
    ctx.warn("error: " .. tostring(err))
    return 1
  end
  ctx.say(
    ("answer\t%s\t%s\t%s\t%s"):format(
      res.id,
      res.extra and res.extra.key or question,
      choice,
      res.changed and "changed" or "unchanged"
    )
  )
  report_index(ctx, res)
  return 0
end

function commands.migrate_actor(ctx)
  local args, eo = ctx.args, ctx.eo
  local area, area_ok = area_arg(ctx, "migrate-actor")
  if not area_ok then
    return 2
  end
  local open, skipped, errors = scan.open_tasks({ root = eo.root, area = area })
  if not open then
    ctx.warn("error: " .. tostring(skipped))
    return 1
  end
  local batch = require("tasks_nvim.batch")
  local proposals, left = batch.plan_actor_migration(open)
  for _, p in ipairs(proposals) do
    ctx.say(
      ("%s\t%s\t%s\t%s"):format(args.opt.write and "set" or "propose", p.id, p.actor, p.reason)
    )
  end
  ctx.warn(
    ("%d proposed, %d left empty (of %d open)%s"):format(
      #proposals,
      left,
      #open,
      args.opt.write and "" or "; dry run, pass --write to apply"
    )
  )
  if errors and #errors > 0 then
    ctx.warn("warn: the result is incomplete, could not read: " .. table.concat(errors, ", "))
  end
  if args.opt.write and #proposals > 0 then
    local res = batch.set_many(
      batch.actor_steps(proposals),
      { root = eo.root, today = eo.today, index = not args.opt["no-index"] }
    )
    for _, f in ipairs(res.failed) do
      ctx.warn(("error: %s: %s"):format(f.id, f.err))
    end
    for _, e in ipairs(res.index_errors) do
      ctx.warn("warn: index " .. e)
    end
    return #res.failed > 0 and 1 or 0
  end
  return 0
end
commands["migrate-actor"] = commands.migrate_actor

---The line `relinked<TAB><n> link(s) in <m> file(s)` after a write that moved a file and mended links to it (only when
---there were some). `files` is a list (the engine) or a count (an entry of `tasks-ops/1`).
---@param ctx Tasks.CliCtx
---@param relinked? { links: integer, files: string[]|integer }
local function say_relinked(ctx, relinked)
  if not relinked or relinked.links == 0 then
    return
  end
  local files = type(relinked.files) == "table" and #relinked.files or relinked.files
  ctx.say(("relinked\t%d link(s) in %d file(s)"):format(relinked.links, files))
end

local function done_command(ctx)
  local args, eo = ctx.args, ctx.eo
  local id = args.pos[1]
  if not id or #args.pos > 1 then
    ctx.warn(
      "error: usage: done <area>/<slug> [--commits=repo@sha,...] [--done-in=text] [--date=YYYY-MM-DD] [--remind=7d|YYYY-MM-DD] [--outcome=learned|seen|not-applicable] [--reason=text] [--ci=pending|green|red] [--worked-on=a,b] [--finished-on=name] [--no-plan-close] [--commit] [--commit-message=text]"
    )
    return 2
  end
  local flow, err = done_flow.run(id, {
    root = eo.root,
    today = eo.today,
    done_in = args.opt["done-in"] --[[@as string|nil]],
    commits = args.opt.commits --[[@as string|nil]],
    outcome = args.opt.outcome --[[@as string|nil]],
    outcome_reason = args.opt.reason --[[@as string|nil]],
    ci = args.opt.ci --[[@as string|nil]],
    worked_on = args.opt["worked-on"] --[[@as string|nil]],
    finished_on = args.opt["finished-on"] --[[@as string|nil]],
    ack = args.opt.ack == true,
    remind = args.opt.remind
        and (args.opt.remind:match("^%d+[dw]$") and "+" .. args.opt.remind or args.opt.remind)
      or nil,
    date = args.opt.date --[[@as string|nil]],
    index = not args.opt["no-index"],
    last = args.opt.last == true,
    keep_plan = args.opt["no-plan-close"] == true,
    by = args.opt.by --[[@as string|nil]],
    force = args.opt.force == true,
    note = args.opt.note --[[@as string|nil]],
  })
  if not flow then
    ctx.warn("error: " .. tostring(err))
    return 1
  end
  local res = flow.done
  if res.already then
    ctx.say(("already\t%s\t%s"):format(res.id, res.to))
    return 0
  end
  ctx.say(("done\t%s\t%s"):format(res.id, res.to))
  say_relinked(ctx, res.relinked)
  if res.dead_links and #res.dead_links > 0 then
    ctx.warn(
      ("warn: %d relative link(s) of the task pointed nowhere before the move and stay as written: %s"):format(
        #res.dead_links,
        table.concat(res.dead_links, ", ")
      )
    )
  end
  if res.readme == "missing" then
    ctx.warn("warn: Backlog/README.md does not exist; no index row added")
  end
  if flow.steps_ticked > 0 then
    ctx.say(("steps\t%s\t%d"):format(res.id, flow.steps_ticked))
  end
  if flow.next_round then
    ctx.say(("next-round\t%s\t%s"):format(flow.next_round.id, flow.next_round.due))
  end
  if flow.routine_ended then
    ctx.say(("routine-ended\t%s\tthe last round of repeat"):format(id))
  end
  for _, r in ipairs(flow.routines_started or {}) do
    ctx.say(("routine-started\t%s\t%s\tafter %s"):format(r.id, r.due, r.after))
  end
  for _, plan_id in ipairs(flow.plans_kept) do
    ctx.say(
      ("plan-kept\t%s\tthe last open member is done, the plan stays open (--no-plan-close)"):format(
        plan_id
      )
    )
  end
  for _, plan_id in ipairs(flow.plans_closed) do
    ctx.say(
      ("plan-closed\t%s\t%s"):format(
        plan_id,
        plan_view.plan_closed_text(plan_id, flow.plan_summaries[plan_id])
      )
    )
  end
  for _, project_id in ipairs(flow.projects_closed) do
    ctx.say(
      ("project-closed\t%s\t%s"):format(
        project_id,
        plan_view.project_closed_text(project_id, flow.project_summaries[project_id])
      )
    )
  end
  say_milestones(ctx, flow.milestones_reached, flow.milestones_reopened)
  for _, doc in ipairs(flow.docs_refreshed) do
    ctx.say(("refreshed\t%s"):format(doc))
  end
  for _, note in ipairs(flow.notes) do
    ctx.warn(("warn: %s: %s"):format(res.id, note))
  end
  if args.opt.unblock and flow.next and #flow.next.freed_blocked > 0 then
    -- Never without being asked: only the tasks that waited on exactly this one and still read `blocked`.
    local unblocked = require("tasks_nvim.batch").unblock(
      flow.next.freed_blocked,
      res.id,
      { root = eo.root, today = eo.today, index = not args.opt["no-index"] }
    )
    for _, changed in ipairs(unblocked.changed) do
      ctx.say(("unblocked\t%s"):format(fsio.clean(changed.id)))
    end
    for _, f in ipairs(unblocked.failed) do
      ctx.warn(("warn: %s: %s"):format(f.id, f.err))
    end
    if #unblocked.changed > 0 and not args.opt["no-next"] then
      -- The advice below was worked out while the freed tasks still read `blocked`: they rank first once open.
      local pick = next_pick.pick_from_vault({
        root = eo.root,
        done = { id = res.id, area = flow.done.area },
      })
      if pick then
        flow.next = pick
      end
    end
  end
  if flow.next and not args.opt["no-next"] then
    for _, line in ipairs(plan_view.next_lines(flow.next)) do
      ctx.say(line)
    end
    for _, e in ipairs(flow.next.incomplete or {}) do
      ctx.warn("warn: cannot read directory " .. e .. " (the answer may be incomplete)")
    end
  end
  report_index(ctx, res)
  return 0
end
commands.done = committing("done", done_command)

---The id `reopen` is given, as an id: `<area>/<slug>`, also the name of the finished file (`<area>/2026-11-18_<slug>`,
---with or without `.md`) or its path below the vault (`<area>/Backlog/TASKS/2026-11-18_<slug>.md`).
---@param arg string
---@return string id
function M.reopen_id(arg)
  local norm = arg:gsub("\\", "/")
  local area, file = norm:match("^([^/]+)/Backlog/[^/]+/([^/]+)$")
  if not area then
    area, file = norm:match("^([^/]+)/([^/]+)$")
  end
  if not area then
    return arg
  end
  return area .. "/" .. model.slug_of(file, "backlog")
end

---`rename` of a learning path.
---@param ctx Tasks.CliCtx
---@param id string
---@param slug string
---@return integer
local function rename_path(ctx, id, slug)
  local args, eo = ctx.args, ctx.eo
  local path_rename = require("tasks_nvim.path_rename")
  local opts = {
    root = eo.root,
    today = eo.today,
    index = args.opt["no-index"] ~= true,
    by = args.opt.by --[[@as string|nil]],
    force = args.opt.force == true,
    note = args.opt.note --[[@as string|nil]],
  }
  local dry = args.opt["dry-run"] == true
  local result, err
  if dry then
    result, err = path_rename.preview(id, slug, opts)
  else
    result, err = path_rename.rename(id, slug, opts)
  end
  if not result then
    ctx.warn("error: " .. tostring(err))
    return 1
  end
  for _, c in ipairs(result.conflicts or {}) do
    ctx.warn(("error: %s (%s)"):format(c.message, c.code))
  end
  if result.ok == false then
    return 1
  end
  ctx.say(
    ("%s\t%s\t%s"):format(
      dry and "would-rename" or "renamed",
      fsio.clean(result.id),
      fsio.clean(result.new_id)
    )
  )
  for _, r in ipairs(dry and result.references or result.rewritten) do
    ctx.say(
      ("%s\t%s\t%s"):format(
        dry and "would-change" or "changed",
        r.kind,
        fsio.clean(r.id or r.path or "")
      )
    )
  end
  for _, n in ipairs(result.notes) do
    ctx.warn("warn: " .. fsio.clean(n))
  end
  return 0
end

---`tasks rename <area>/<slug> <new-slug> [--dry-run] [--no-index]`: an open task under another slug of its area, every
---reference along (`tasks_nvim.moves`). Exit 0 renamed (or would be), 1 refused, 2 usage.
---@param ctx Tasks.CliCtx
---@return integer code
function commands.rename(ctx)
  local args, eo = ctx.args, ctx.eo
  local id, slug = args.pos[1], args.pos[2]
  if not id or not slug or #args.pos > 2 then
    ctx.warn(
      "error: usage: rename <area>/<slug> <new-slug> [--dry-run] [--no-index] [--by=<name>] [--force --note=<why>]"
    )
    return 2
  end
  local area = id:match("^([^/]+)/")
  if not area then
    ctx.warn("error: not an id <area>/<slug>: " .. fsio.clean(id))
    return 2
  end
  local moves = require("tasks_nvim.moves")
  -- a learning path: the same words, its own module
  local paths = require("tasks_nvim.paths")
  if
    not require("tasks_nvim.scan").find(id, { root = eo.root })
    and paths.find(id, { root = eo.root })
  then
    return rename_path(ctx, id, slug)
  end
  local opts = {
    root = eo.root,
    today = eo.today,
    new_slug = slug,
    index = args.opt["no-index"] ~= true,
    by = args.opt.by --[[@as string|nil]],
    force = args.opt.force == true,
    note = args.opt.note --[[@as string|nil]],
  }
  if args.opt["dry-run"] == true then
    local report, err = moves.preview(id, area, opts)
    if not report then
      ctx.warn("error: " .. tostring(err))
      return 1
    end
    for _, c in ipairs(report.conflicts) do
      ctx.warn(("error: %s (%s)"):format(c.message, c.code))
    end
    if not report.ok then
      return 1
    end
    ctx.say(("would-rename\t%s\t%s"):format(fsio.clean(report.id), fsio.clean(report.new_id)))
    for _, r in ipairs(report.references) do
      ctx.say(("would-change\t%s\t%s"):format(r.kind, fsio.clean(r.id or r.path or "")))
    end
    for _, n in ipairs(report.notes) do
      ctx.warn("warn: " .. fsio.clean(n))
    end
    return 0
  end
  local res, err = moves.move(id, area, opts)
  if not res then
    ctx.warn("error: " .. tostring(err))
    return 1
  end
  ctx.say(
    ("renamed\t%s\t%s\t%s"):format(fsio.clean(res.id), fsio.clean(res.new_id), fsio.clean(res.to))
  )
  for _, w in ipairs(res.rewritten) do
    ctx.say(("changed\t%s\t%s"):format(w.kind, fsio.clean(w.id or "")))
  end
  say_relinked(ctx, res.relinked)
  for _, n in ipairs(res.notes or {}) do
    ctx.warn("warn: " .. fsio.clean(n))
  end
  return 0
end

---`tasks reopen <id> [--status=open|doing|blocked|parked|decision]`: a finished task back to `ROADMAP/tasks`, through
---the write door (`reopen` of `tasks-ops/1`): the index of its area and the milestones are brought in line there.
---@param ctx Tasks.CliCtx
---@return integer code
function commands.reopen(ctx)
  local args, eo = ctx.args, ctx.eo
  local status = args.opt.status --[[@as string|nil]]
  if not args.pos[1] or #args.pos > 1 then
    ctx.warn(
      ("error: usage: reopen <area>/<slug> [--status=%s]"):format(
        table.concat(model.OPEN_STATUSES, "|")
      )
    )
    return 2
  end
  if status ~= nil and not model.is_open_status(status) then
    ctx.warn(
      ("error: unknown status '%s' (expected %s)"):format(
        status,
        table.concat(model.OPEN_STATUSES, ", ")
      )
    )
    return 2
  end
  local id = M.reopen_id(args.pos[1])
  local doc, err = require("tasks_nvim.ops").run(
    { ops = { { op = "reopen", id = id, status = status } } },
    { root = eo.root, today = eo.today }
  )
  if not doc then
    ctx.warn("error: " .. tostring(type(err) == "table" and err.message or err))
    return 1
  end
  local entry = doc.results[1]
  if not entry.ok then
    ctx.warn(("error: %s (%s)"):format(tostring(entry.error.message), tostring(entry.error.code)))
    return 1
  end
  if entry.outcome == "unchanged" then
    ctx.say(("already-open\t%s"):format(fsio.clean(entry.id)))
    return 0
  end
  ctx.say(("reopened\t%s\t%s"):format(fsio.clean(entry.id), fsio.clean(entry.file or "")))
  say_relinked(ctx, entry.relinked)
  say_milestones(ctx, entry.milestones_reached, entry.milestones_reopened)
  for _, note in ipairs(entry.notes or {}) do
    ctx.warn(("warn: %s: %s"):format(entry.id, note))
  end
  -- relative to the vault, as `file` is: the root may come from $TASKS_VAULT, `eo.root` is nil then
  local area = entry.id:match("^([^/]+)/")
  if entry.index and entry.index.action == "error" then
    ctx.warn("warn: index not updated: " .. tostring(entry.index.error))
  elseif entry.index and entry.index.action ~= "unchanged" then
    ctx.say(("index\t%s\t%s/ROADMAP/TASKS.md"):format(entry.index.action, fsio.clean(area)))
  end
  return 0
end

-- The other commands that write files in a shared vault: like `done`, they list or commit what they wrote (TASKS-08).
commands.reopen = committing("reopen", commands.reopen)
commands.rename = committing("rename", commands.rename)
commands.new = committing("new", commands.new)
commands["path-new"] = committing("path-new", commands["path-new"])
commands["plan-close"] = committing("plan-close", commands["plan-close"])
commands["project-close"] = committing("project-close", commands["project-close"])

function commands.attach(ctx)
  local args, eo = ctx.args, ctx.eo
  local id, file = args.pos[1], args.pos[2]
  local from_clipboard, from_latest = args.opt.clipboard, args.opt.latest
  local sourced = from_clipboard or from_latest
  if from_clipboard and from_latest then
    ctx.warn("error: --clipboard and --latest exclude each other")
    return 2
  end
  if not id or (sourced and file) or (not sourced and not file) or #args.pos > 2 then
    ctx.warn(
      "error: usage: attach <area>/<slug> <file> [--name=n] [--kind=video|image|screenshot]  |  attach <area>/<slug> --clipboard|--latest[=<folder>]"
    )
    return 2
  end
  local kind = args.opt.kind --[[@as string|nil]]
  if kind ~= nil and not mutate.asset_dir(kind) then
    ctx.warn("error: --kind takes " .. mutate.ASSET_KINDS_TEXT)
    return 2
  end
  local res, err, too_old
  if sourced then
    res, err, too_old =
      require("tasks_nvim.attach_source").attach(id, from_clipboard and "clipboard" or "latest", {
        root = eo.root,
        today = eo.today,
        name = args.opt.name --[[@as string|nil]],
        kind = kind,
        dir = type(from_latest) == "string" and from_latest or nil,
        index = not args.opt["no-index"],
        by = args.opt.by --[[@as string|nil]],
        force = args.opt.force == true,
        note = args.opt.note --[[@as string|nil]],
      })
    if not res and too_old then
      err = tostring(err) .. " (pass the file, or raise attach.max_age_s)"
    end
  else
    res, err = mutate.attach(
      id,
      file,
      vim.tbl_extend("force", {
        root = eo.root,
        today = eo.today,
        name = args.opt.name --[[@as string|nil]],
        kind = kind,
        index = not args.opt["no-index"],
      }, claim_opts(args.opt))
    )
  end
  if not res then
    ctx.warn("error: " .. tostring(err))
    return 1
  end
  ctx.say(("attached\t%s\t%s\t%s"):format(res.id, res.rel, res.link))
  if res.updated_err then
    ctx.warn("warning: the asset is attached, but `updated` was not changed: " .. res.updated_err)
  end
  if res.folderized then
    ctx.say(("folderized\t%s\t%s"):format(res.id, res.path))
  end
  report_index(ctx, res)
  return 0
end

---`intent <file|-> [--yes]`: take an intent `wkd-intent/1`. Without `--yes` nothing is written.
function commands.intent(ctx)
  local args, eo = ctx.args, ctx.eo
  local source = args.pos[1]
  if not source or #args.pos > 1 then
    ctx.warn("error: usage: intent <file|-> [--yes] [--lang=de|en]")
    return 2
  end
  local intent = require("tasks_nvim.intent")
  local text
  if source == "-" then
    text = ((ctx.io and ctx.io.stdin) or io.stdin):read(intent.MAX_BYTES + 1)
  else
    local handle, oerr = io.open(source, "rb")
    if not handle then
      ctx.warn("error: cannot read " .. source .. ": " .. tostring(oerr))
      return 1
    end
    -- one byte more than the limit: enough to see that it is too big, never the whole of a huge file
    text = handle:read(intent.MAX_BYTES + 1)
    handle:close()
  end
  local res, err = intent.run(text or "", {
    root = eo.root,
    today = eo.today,
    yes = args.opt.yes == true,
    lang = args.opt.lang --[[@as "de"|"en"|nil]],
  })
  if not res then
    ctx.warn("error: " .. tostring(err))
    return 1
  end
  if res.outcome == "would_create" then
    ctx.say(("would_create\t%s\t%s"):format(res.area, fsio.clean(res.title)))
  elseif res.outcome == "created" then
    ctx.say(("created\t%s"):format(res.id))
  elseif res.outcome == "exists" or res.outcome == "shown" then
    ctx.say(("%s\t%s\t%s\t%s"):format(res.outcome, res.id, res.status, res.location))
  else
    ctx.say(("%s\t%s"):format(res.outcome, res.id))
  end
  return 0
end

---`claim <id> [--by=] [--for=] [--renew] [--force --note=] [--where=] [--session-title=] [--on=] [--ip]`: reserve a
---task while somebody works on it; the machine, the chat and the place of the work come by themselves (`claims.context`).
function commands.claim(ctx)
  local args, eo = ctx.args, ctx.eo
  local id = args.pos[1]
  if not id or #args.pos > 1 then
    ctx.warn(
      "error: usage: claim <area>/<slug> [--by=<name>] [--for=4h] [--renew] [--force --note=<why>] [--where=<text>] [--session-title=<text>] [--on=<host>] [--ip]"
    )
    return 2
  end
  -- what the claim says by itself (machine, chat, place of the work), then what the call says
  local here = claims.context()
  local where = args.opt.where --[[@as string|nil]]
  local title = args.opt["session-title"] --[[@as string|nil]]
  local session = here.session
  if title ~= nil then
    if not session then
      ctx.warn("error: --session-title needs a chat ($CLAUDE_CODE_SESSION_ID is not set)")
      return 2
    end
    session = { id = session.id, title = title }
  end
  local ip
  if args.opt.ip == true then
    ip = claims.local_ip()
    if not ip then
      ctx.warn("error: --ip: this machine has no address to name")
      return 1
    end
  end
  local res, err = claims.acquire(id, {
    root = eo.root,
    today = eo.today,
    by = args.opt.by --[[@as string|nil]],
    for_ = args.opt["for"] --[[@as string|nil]],
    renew = args.opt.renew == true,
    force = args.opt.force == true,
    note = args.opt.note --[[@as string|nil]],
    host = here.host,
    role = here.role,
    where = where ~= nil and { text = where } or here.where,
    session = session,
    on = args.opt.on --[[@as string|nil]],
    ip = ip,
  })
  if not res then
    ctx.warn("error: " .. tostring(err))
    return 1
  end
  if res.taken_over then
    ctx.warn(
      ("warn: took over the claim of %s (%s)"):format(
        res.taken_over.by,
        claims.describe(res.taken_over)
      )
    )
  end
  ctx.say(
    ("%s\t%s\t%s\t%s"):format(
      res.renewed and "renewed" or "claimed",
      id,
      res.claim.by,
      res.claim.until_
    )
  )
  return 0
end

---`busy <repo> [--since=2h] [--format=tsv|json] [--fetch] [--base=]`: who writes in a repository now (read only).
---Exit 0 `free`, 1 `busy`, 2 wrong use (a repository that is not there, a bad option).
function commands.busy(ctx)
  local args, eo = ctx.args, ctx.eo
  local repo = args.pos[1]
  if not repo or #args.pos > 1 then
    ctx.warn("error: usage: busy <repo> [--since=2h] [--format=tsv|json] [--fetch] [--base=<ref>]")
    return 2
  end
  local busy = require("tasks_nvim.busy")
  local since = busy.DEFAULT_SINCE
  if args.opt.since ~= nil then
    local s, serr = busy.parse_since(args.opt.since)
    if not s then
      ctx.warn("error: " .. tostring(serr))
      return 2
    end
    since = s
  end
  local format = args.opt.format or "tsv"
  if format ~= "tsv" and format ~= "json" then
    ctx.warn("error: --format must be tsv or json")
    return 2
  end
  -- without a vault the repository is still looked at; only the tasks are left out
  local root, rerr = vault.root(eo)
  if not root then
    ctx.warn("note: no vault (" .. tostring(rerr) .. "): tasks are not named")
  end
  local report, err = busy.collect({
    repo = repo,
    root = root,
    since = since,
    base = args.opt.base --[[@as string|nil]],
    fetch = args.opt.fetch == true,
  })
  if not report then
    ctx.warn("error: " .. tostring(err))
    return 2
  end
  for _, note in ipairs(report.notes) do
    ctx.warn("note: " .. note)
  end
  if format == "json" then
    ctx.out(vim.json.encode(busy.to_json(report)) .. "\n")
  else
    for _, line in ipairs(busy.lines(report)) do
      ctx.say(line)
    end
  end
  return report.busy and 1 or 0
end

---`unclaim <id> [--by=] [--status=] [--force --note=]`: give a task back (the name of the verb: `release` is taken by
---the parked tasks of `waits_for`).
function commands.unclaim(ctx)
  local args, eo = ctx.args, ctx.eo
  local id = args.pos[1]
  if not id or #args.pos > 1 then
    ctx.warn(
      "error: usage: unclaim <area>/<slug> [--by=<name>] [--status=open|parked|decision] [--worked] [--force --note=<why>]"
    )
    return 2
  end
  local res, err = claims.release(id, {
    root = eo.root,
    today = eo.today,
    by = args.opt.by --[[@as string|nil]],
    force = args.opt.force == true,
    note = args.opt.note --[[@as string|nil]],
    status = args.opt.status --[[@as string|nil]],
    worked = args.opt.worked == true,
  })
  if not res then
    ctx.warn("error: " .. tostring(err))
    return 1
  end
  if res.already_done then
    ctx.say(("unclaimed\t%s\tdone"):format(id))
    ctx.warn(
      ("note: %s is already done (%s): only the claim was removed, no file was written%s"):format(
        id,
        res.already_done,
        res.leftover and ("; the open file %s is left over, remove it by hand"):format(res.leftover)
          or ""
      )
    )
    return 0
  end
  ctx.say(("unclaimed\t%s\t%s"):format(id, res.status or "-"))
  return 0
end

---`badge-new <area>/<slug>`: the standard badges of a learning path (`tasks_nvim.badges`), and the lines of `## Level`
---that name them. The section itself is the author's: the thresholds are theirs, so nothing is written into it.
commands["badge-new"] = function(ctx)
  local args, eo = ctx.args, ctx.eo
  local id = args.pos[1]
  if not id or #args.pos > 1 then
    ctx.warn("error: usage: badge-new <area>/<slug>")
    return 2
  end
  local badges = require("tasks_nvim.badges")
  local res, err =
    badges.add(id, { root = eo.root, today = eo.today, index = not args.opt["no-index"] })
  if not res then
    ctx.warn("error: " .. tostring(err))
    return 1
  end
  for _, rel in ipairs(res.added) do
    ctx.say(("added\t%s\t%s"):format(res.id, rel))
  end
  for _, rel in ipairs(res.kept) do
    ctx.say(("kept\t%s\t%s"):format(res.id, rel))
  end
  if res.updated_err then
    ctx.warn("warning: the badges are there, but `updated` was not changed: " .. res.updated_err)
  end
  if res.folderized then
    ctx.say(("folderized\t%s\t%s"):format(res.id, res.path))
  end
  say_relinked(ctx, res.relinked)
  report_index(ctx, res)
  for _, b in ipairs(badges.LIST) do
    ctx.say(("level\t- [ ] %s · Badge assets/badges/%s.svg"):format(b.level, b.name))
  end
  return 0
end

function commands.folderize(ctx)
  local args, eo = ctx.args, ctx.eo
  local id = args.pos[1]
  if not id or #args.pos > 1 then
    ctx.warn("error: usage: folderize <area>/<slug>")
    return 2
  end
  local res, err = mutate.folderize(
    id,
    vim.tbl_extend(
      "force",
      { root = eo.root, index = not args.opt["no-index"] },
      claim_opts(args.opt)
    )
  )
  if not res then
    ctx.warn("error: " .. tostring(err))
    return 1
  end
  ctx.say(("%s\t%s\t%s"):format(res.changed and "folderized" or "unchanged", res.id, res.path))
  say_relinked(ctx, res.relinked)
  report_index(ctx, res)
  return 0
end

---`sheet-run <area>/<slug> [--testing-cli=<path>] [--dry-run]`: run the task's test sheets now through testing.nvim's
---`testing sheets run`, which writes their state into the task; its output and exit code are this command's.
commands["sheet-run"] = function(ctx)
  local args, eo = ctx.args, ctx.eo
  local id = args.pos[1]
  if not id or #args.pos > 1 or not id:match("^[%w_][^/]*/[^/]+$") or not vault.parse_id(id) then
    ctx.warn("error: usage: sheet-run <area>/<slug> [--testing-cli=<path>] [--dry-run]")
    return 2
  end
  local root, rerr = vault.root({ root = eo.root })
  if not root then
    ctx.warn("error: " .. tostring(rerr))
    return 1
  end
  local res = require("tasks_nvim.sheet_run").run(id, {
    vault = root,
    cli = args.opt["testing-cli"] --[[@as string|nil]],
    dry_run = args.opt["dry-run"] == true,
  })
  for _, line in ipairs(res.lines) do
    ctx.say(line)
  end
  if res.code ~= 0 then
    ctx.warn("sheet-run: " .. res.summary)
  end
  return res.code
end

---`sheet-ai draft|explain <id>` prints the hand-over document for an AI (testing.nvim's `testing sheets prompt`);
---`sheet-ai accept|bug <id> --from=<answer file>` shows the sheet or bug task of the AI's answer and writes it only with
---`--yes` (accept: testing.nvim's `testing sheets accept`, which writes only a sheet that loads).
commands["sheet-ai"] = function(ctx)
  local args, eo = ctx.args, ctx.eo
  local step, id = args.pos[1], args.pos[2]
  local sr = require("tasks_nvim.sheet_run")
  local usage =
    "error: usage: sheet-ai draft|explain <area>/<slug> | sheet-ai accept|bug <area>/<slug> --from=<file> [--yes]"
  if
    #args.pos ~= 2
    or not (sr.AI[step] or step == "bug")
    or not id:match("^[%w_][^/]*/[^/]+$")
    or ((step == "accept" or step == "bug") and not args.opt.from)
  then
    ctx.warn(usage)
    return 2
  end
  local root, rerr = vault.root({ root = eo.root })
  if not root then
    ctx.warn("error: " .. tostring(rerr))
    return 1
  end
  local opts = {
    vault = root,
    cli = args.opt["testing-cli"] --[[@as string|nil]],
  }
  if step == "draft" or step == "explain" then
    local res = sr.ai(step, id, opts)
    if res.code ~= 0 then
      ctx.warn("sheet-ai: " .. res.summary)
      return res.code
    end
    if (res.stdout or "") == "" then
      ctx.warn("sheet-ai: " .. (res.lines[1] or "nothing to hand over"))
      return 0
    end
    ctx.out(res.stdout)
    return 0
  end
  local from = tostring(args.opt.from)
  local f = io.open(from, "rb")
  if not f then
    ctx.warn("error: cannot read " .. from)
    return 2
  end
  local answer = f:read("*a")
  f:close()
  if step == "bug" then
    local proposal = sr.task_block(answer)
    if not proposal then
      ctx.warn("error: no ```task block (title:, summary:) in " .. from)
      return 1
    end
    if not args.opt.yes then
      ctx.say(("would create\t%s\tbug\t%s"):format(id:match("^[^/]+"), proposal.title))
      ctx.say("(add --yes to create it)")
      return 0
    end
    local made, merr = sr.create_bug(proposal, id, root)
    if not made then
      ctx.warn("error: " .. tostring(merr))
      return 1
    end
    ctx.say("created\t" .. made.id .. "\t" .. made.path)
    return 0
  end
  local lua = sr.lua_block(answer)
  if not lua then
    ctx.warn("error: no ```lua block in " .. from)
    return 1
  end
  if not args.opt.yes then
    ctx.say("would write the sheet:")
    ctx.out(lua .. "\n")
    ctx.say("(add --yes to write it; testing.nvim writes it only when it loads)")
    return 0
  end
  -- exactly the block shown above goes to testing.nvim, in a file of its own
  opts.from = sr.sheet_file(lua)
  local res = sr.ai("accept", id, opts)
  os.remove(opts.from)
  for _, line in ipairs(res.lines) do
    ctx.say(line)
  end
  if res.code ~= 0 then
    ctx.warn("sheet-ai: " .. sr.accept_reason(res))
  end
  return res.code
end

---`check --sources [<file|dir>]`: the web links of the Quellen tables, asked on purpose (`tasks_nvim.sources`).
---@param ctx Tasks.CliCtx
---@return integer
local function check_sources(ctx)
  local args, eo = ctx.args, ctx.eo
  if #args.pos > 1 or args.opt.all then
    ctx.warn("error: check --sources takes at most one file or folder")
    return 2
  end
  local timeout = args.opt.timeout and tonumber(args.opt.timeout)
  if args.opt.timeout and (not timeout or timeout < 1 or timeout > 120 or timeout % 1 ~= 0) then
    ctx.warn("error: --timeout must be a whole number of seconds from 1 to 120")
    return 2
  end
  local files = {}
  local given = args.pos[1]
  if given then
    local path = fsio.doc_path(given)
    if fsio.is_dir(path) then
      for name, kind in fsio.dir(path, { depth = math.huge }) do
        if kind == "file" and name:match("%.md$") then
          files[#files + 1] = path .. "/" .. name
        end
      end
      table.sort(files)
    else
      files = { path }
    end
  else
    local open, err = require("tasks_nvim.paths").all({ root = eo.root })
    if not open then
      ctx.warn("error: " .. tostring(err))
      return 1
    end
    for _, f in ipairs(open) do
      files[#files + 1] = f.path
    end
  end
  local sources = require("tasks_nvim.sources")
  local today = eo.today or model.today()
  local spa_hosts = vim.deepcopy(sources.SPA_HOSTS)
  local extra_spa = args.opt["spa-host"]
  if extra_spa ~= nil then
    if type(extra_spa) ~= "string" or vim.trim(extra_spa) == "" then
      ctx.warn("error: --spa-host takes host names, comma separated (--spa-host=docs.example.com)")
      return 2
    end
    for _, h in ipairs(vim.split(extra_spa, ",", { plain = true, trimempty = true })) do
      spa_hosts[#spa_hosts + 1] = vim.trim(h)
    end
  end
  local counts =
    { ok = 0, redirected = 0, blocked = 0, dead = 0, error = 0, unreachable = 0, unverified = 0 }
  local total, rewritten = 0, 0
  for _, path in ipairs(files) do
    local results, err = sources.check_file(path, {
      timeout = timeout,
      write = args.opt.write == true,
      fix = args.opt.fix == true,
      allow_host_change = args.opt["allow-host-change"] == true,
      allow_version_pin = args.opt["allow-version-pin"] == true,
      allow_broader = args.opt["allow-broader"] == true,
      spa_hosts = spa_hosts,
      spa_probe = args.opt["no-spa-probe"] ~= true,
      today = today,
    })
    if not results then
      ctx.warn("error: " .. tostring(err))
      return 1
    end
    for _, r in ipairs(results) do
      total = total + 1
      counts[r.state] = counts[r.state] + 1
      if r.fixed then
        rewritten = rewritten + 1
        ctx.say(("fixed\t%s:%d\t%s -> %s"):format(path, r.row.line, r.row.url, r.fixed))
      elseif r.kept and args.opt.fix then
        ctx.say(("kept\t%s:%d\t%s\t%s"):format(path, r.row.line, r.row.url, r.kept))
      end
      if r.state ~= "ok" then
        local note = r.state == "redirected"
            and (" -> " .. r.final .. (r.broader and " (broader page: check by hand)" or r.sideways and " (another page of the section: check by hand)" or ""))
          or r.state == "unverified" and (r.spa_host and (" (SPA: %s answers for an invented page, check in the browser)"):format(
            r.spa_host
          ) or " (SPA: check in the browser)")
          or (r.timeout and " (timeout)" or "")
        ctx.say(
          ("%s\t%s:%d\t%s%s\t%s"):format(
            r.state,
            path,
            r.row.line,
            r.code > 0 and tostring(r.code) or "-",
            note,
            r.row.url
          )
        )
      end
    end
  end
  ctx.say(
    ("sources: %d link(s) in %d file(s): %d ok, %d moved, %d blocked (not checkable), %d dead, %d other error, %d no answer, %d unverified (SPA)%s"):format(
      total,
      #files,
      counts.ok,
      counts.redirected,
      counts.blocked,
      counts.dead,
      counts.error,
      counts.unreachable,
      counts.unverified,
      (args.opt.write and "; column Geprüft written" or "")
        .. (args.opt.fix and ("; %d link(s) rewritten"):format(rewritten) or "")
    )
  )
  return counts.dead > 0 and 1 or 0
end

function commands.check(ctx)
  local args, eo = ctx.args, ctx.eo
  if args.opt.sources then
    return check_sources(ctx)
  elseif
    args.opt.write
    or args.opt.timeout
    or args.opt.fix
    or args.opt["allow-host-change"]
    or args.opt["allow-version-pin"]
    or args.opt["allow-broader"]
    or args.opt["spa-host"]
    or args.opt["no-spa-probe"]
  then
    ctx.warn(
      "error: --write, --fix, --allow-host-change, --allow-version-pin, --allow-broader, --spa-host, --no-spa-probe and --timeout"
        .. " belong to --sources"
    )
    return 2
  end
  if #args.pos > 1 then
    ctx.warn("error: check takes at most one area")
    return 2
  end
  local area = (not args.opt.all) and args.pos[1] or nil
  sweep_orphan_claims(ctx)
  local res, err = check.run({ root = eo.root, area = area, today = eo.today })
  if not res then
    ctx.warn("error: " .. tostring(err))
    return 1
  end
  local root = assert(vault.root({ root = eo.root }))
  for _, f in ipairs(res.findings) do
    ctx.say(check.format(f, root))
  end
  for _, f in ipairs(res.hints or {}) do
    ctx.say(check.format(f, root))
  end
  local empty_line = check.count_line(res.findings, "empty-template-body")
  if empty_line then
    ctx.say(empty_line)
  end
  for _, code in ipairs(check.COUNTED_HINTS) do
    local counted = check.count_line(res.hints or {}, code)
    if counted then
      ctx.say(counted)
    end
  end
  ctx.say(
    ("check: %d finding(s) (%d error, %d warning, %d info, %d hint) in %d area(s), %d task file(s) read"):format(
      #res.findings,
      res.errors,
      res.warnings - (res.infos or 0),
      res.infos or 0,
      #(res.hints or {}),
      res.areas,
      res.tasks
    )
  )
  -- --strict: a warning fails like the pre-push gate of a vault (`tasks ci --strict`, `check_strict` of the marker)
  if args.opt.strict and res.warnings > 0 then
    ctx.say(("check: --strict: %d warning(s) count as failures"):format(res.warnings))
    return 1
  end
  return res.ok and 0 or 1
end

function commands.ci(ctx)
  if #ctx.args.pos > 0 then
    ctx.warn("error: ci takes no positional argument")
    return 2
  end
  local opt = ctx.args.opt
  -- `$TASKS_CI_OWN_SINCE` is the same as `--own-since`: a vault's pipeline sets it in the environment of its step, so
  -- an older tasks.nvim (which refuses an unknown option) still runs the whole gate instead of failing every push
  local own_since = opt["own-since"] --[[@as string|nil]]
  if own_since == nil and vim.env.TASKS_CI_OWN_SINCE and vim.env.TASKS_CI_OWN_SINCE ~= "" then
    own_since = vim.env.TASKS_CI_OWN_SINCE
  end
  -- the parses of the last run: a fresh process does not read and parse every unchanged task file again
  local parse_store = require("tasks_nvim.parse_store")
  -- the same vault `ci.run` resolves (`--vault`, `$TASKS_VAULT`); none: the gate reports it, nothing is kept
  local kept_root = require("tasks_nvim.vault").root({ root = ctx.eo.root })
  if kept_root then
    parse_store.load(kept_root)
  end
  local res = require("tasks_nvim.ci").run({
    root = ctx.eo.root,
    strict = opt.strict == true,
    lint = opt["no-lint"] ~= true,
    trust_vault_lint = opt["trust-vault-lint"] == true,
    md_lint = opt["md-lint"] --[[@as string|nil]],
    own_since = own_since,
  }, ctx.say)
  if kept_root then
    parse_store.save(kept_root)
  end
  return res.code
end

---`models [--format=text|json]`, `models set "<text>"`, `models clear`: the user's rule about AI models on this machine
---(`tasks_nvim.model_rule`). Reads no vault.
commands.models = function(ctx)
  local opt, pos = ctx.args.opt, ctx.args.pos
  local verb = pos[1]
  if verb ~= nil and verb ~= "set" and verb ~= "clear" then
    ctx.warn('error: models takes nothing, `set "<text>"` or `clear`')
    return 2
  end
  local format = opt.format or "text"
  if format ~= "text" and format ~= "json" then
    ctx.warn("error: --format must be text or json")
    return 2
  end
  if verb == nil and opt.force then
    ctx.warn("error: --force goes with set and clear")
    return 2
  end
  if verb then
    -- the words may come without quotes: `models set prefer Opus`
    local text = vim.trim(table.concat(pos, " ", 2))
    if verb == "set" and text == "" then
      ctx.warn("error: models set needs the text of the rule (`models clear` takes it away)")
      return 2
    end
    if verb == "clear" and text ~= "" then
      ctx.warn("error: models clear takes no text")
      return 2
    end
    local ok, err = model_rule.write(text, opt.force == true)
    if not ok then
      ctx.warn("error: " .. tostring(err))
      return 1
    end
  end
  local state, core = model_rule.read()
  if not state or not core then
    ctx.warn("error: " .. model_rule.TOO_OLD)
    return 1
  end
  ctx.out(
    format == "json"
        and (require("lib.nvim.json.canonical").encode(model_rule.document(state, core)) .. "\n")
      or model_rule.text(state, core)
  )
  return 0
end

---`agent-brief [--format=md|json] [--by=<name>] [--repo=<dir>]`: the tasks-family brief for an AI agent
---(`tasks_nvim.agent_brief`), built from this file's USAGE so the command reference is never written twice; `--repo`
---adds the checks of that repository. Reads no vault.
commands["agent-brief"] = function(ctx)
  local opt = ctx.args.opt
  if #ctx.args.pos > 0 then
    ctx.warn("error: agent-brief takes no positional argument")
    return 2
  end
  local format = opt.format or "md"
  if format ~= "md" and format ~= "json" then
    ctx.warn("error: --format must be md or json")
    return 2
  end
  local by, berr = agent_brief.check_by(opt.by --[[@as string|nil]])
  if not by then
    ctx.warn("error: " .. berr)
    return 2
  end
  local checks ---@type tasks.AgentBriefChecks|nil
  if opt.repo ~= nil then
    local cerr
    checks, cerr = agent_brief.checks(opt.repo --[[@as string]])
    if not checks then
      ctx.warn("error: " .. cerr)
      return 2
    end
  end
  local brief_opts = { usage = USAGE, by = by, checks = checks }
  ctx.out(format == "json" and agent_brief.json(brief_opts) or agent_brief.markdown(brief_opts))
  return 0
end

function commands.template(ctx)
  local args, eo = ctx.args, ctx.eo
  local opt = args.opt
  if #args.pos > 0 then
    ctx.warn("error: template takes no positional argument (use --title=...)")
    return 2
  end
  local prio
  if opt.prio then
    prio = model.to_prio(opt.prio)
    if not prio then
      ctx.warn("error: --prio must be 1, 2 or 3")
      return 2
    end
  end
  if opt.lang ~= nil and opt.lang ~= "de" and opt.lang ~= "en" then
    ctx.warn("error: --lang must be de or en")
    return 2
  end
  ctx.out(mutate.template({
    lang = opt.lang --[[@as "de"|"en"|nil]],
    title = opt.title --[[@as string|nil]],
    kind = opt.kind --[[@as string|nil]],
    prio = prio,
    effort = opt.effort --[[@as string|nil]],
    tags = opt.tags and split_commas(opt.tags --[[@as string]]) or nil,
    today = eo.today,
    with_plan = opt["with-plan"] == true,
  }))
  return 0
end

function commands.areas(ctx)
  local format = ctx.args.opt.format or "names"
  if format ~= "names" and format ~= "tsv" and format ~= "json" then
    ctx.warn("error: --format must be names, tsv or json")
    return 2
  end
  if #ctx.args.pos > 0 then
    ctx.warn("error: areas takes no argument")
    return 2
  end
  if format ~= "names" then
    return contract_cli.areas(ctx, format)
  end
  local root, err = vault.root(ctx.eo)
  if not root then
    ctx.warn("error: " .. tostring(err))
    return 1
  end
  for _, a in ipairs(vault.areas(root)) do
    ctx.say(a.name)
  end
  return 0
end

function commands.export(ctx)
  local args, eo = ctx.args, ctx.eo
  local root, rerr = vault.root(eo)
  if not root then
    ctx.warn("error: " .. tostring(rerr))
    return 1
  end
  local top
  if args.opt.top then
    local n, err = to_int(args.opt.top --[[@as string]], "--top")
    if not n then
      ctx.warn("error: " .. err)
      return 2
    end
    top = n
  end
  local tasks, errors = scan.all({ root = root })
  if not tasks then
    ctx.warn("error: " .. tostring(errors))
    return 1
  end
  local names = {}
  for _, a in ipairs(vault.areas(root)) do
    names[#names + 1] = a.name
  end
  local text = index.render_global(tasks, {
    top = top,
    areas = names,
    links = not args.opt["no-links"],
    link_prefix = args.opt["link-prefix"] --[[@as string|nil]],
  })
  ctx.out(text)
  return 0
end

---The work list of `--from-rules`: a file, or stdin for `-` (one byte over the limit is read, so a larger one is
---refused, not cut).
---@param ctx Tasks.CliCtx
---@param source string
---@return string|nil text
---@return string|nil err
local function read_work_list(ctx, source)
  local rules_import = require("tasks_nvim.rules_import")
  if source == "-" then
    local stdin = ctx.io.stdin or io.stdin
    return stdin:read(rules_import.MAX_BYTES + 1) or "", nil
  end
  local text, err = fsio.read(source)
  if not text then
    return nil, "cannot read the work list: " .. tostring(err)
  end
  return text, nil
end

---`import` and `bootstrap`: the plan of a work list, printed one line per rule; written only with `--apply`.
---@param ctx Tasks.CliCtx
---@param make_area boolean  `bootstrap`: the area is made first
---@return integer
local function import_command(ctx, make_area)
  local rules_import = require("tasks_nvim.rules_import")
  local args, eo = ctx.args, ctx.eo
  local opt = args.opt
  local verb = make_area and "bootstrap" or "import"
  local area = args.pos[1]
  local source = opt["from-rules"]
  if not area or #args.pos > 1 or (not make_area and not source) then
    ctx.warn(
      make_area and "error: usage: bootstrap <area> [--from-rules=<file|->] [--apply]"
        or "error: usage: import <area> --from-rules=<file|-> [--apply]"
    )
    return 2
  end
  if opt.apply and opt["dry-run"] then
    ctx.warn("error: --apply and --dry-run exclude each other")
    return 2
  end
  local lang = opt.lang or "de"
  if lang ~= "de" and lang ~= "en" then
    ctx.warn("error: --lang must be de or en")
    return 2
  end
  local apply = opt.apply == true
  local root, rerr = vault.root(eo)
  if not root then
    ctx.warn("error: " .. tostring(rerr))
    return 1
  end
  -- the work list is read and checked before anything is made
  local doc
  if source then
    local text, terr = read_work_list(ctx, source --[[@as string]])
    if not text then
      ctx.warn("error: " .. terr)
      return 1
    end
    local perr
    doc, perr = rules_import.parse(text)
    if not doc then
      ctx.warn("error: " .. tostring(perr))
      return 1
    end
  end

  if make_area then
    local missing, berr = rules_import.bootstrap_plan(root, area)
    if not missing then
      ctx.warn("error: " .. tostring(berr))
      return 1
    end
    if apply then
      local made, merr = rules_import.bootstrap(root, area)
      if not made then
        ctx.warn("error: " .. tostring(merr))
        return 1
      end
      for _, p in ipairs(made) do
        ctx.say("made\t" .. p)
      end
    else
      for _, p in ipairs(missing) do
        ctx.say("would-make\t" .. p)
      end
    end
  elseif not vault.has_area(root, area) then
    ctx.warn("error: " .. vault.not_an_area_message(area, vault.area_names(root)))
    return 1
  end
  if not doc then
    if not apply then
      ctx.say(("%s\tdry-run\tnothing written; --apply makes it"):format(verb))
    end
    return 0
  end
  local plan, plerr =
    rules_import.plan(doc, area, { root = root, today = eo.today or model.today(), lang = lang })
  if not plan then
    ctx.warn("error: " .. tostring(plerr))
    return 1
  end
  if plan.target ~= area then
    ctx.warn(
      ("note: the work list checked %s, its tasks go to the area %s"):format(plan.target, area)
    )
  end
  local failed = {}
  if apply then
    local res = rules_import.apply(plan, { root = root })
    for _, f in ipairs(res.failed) do
      failed[f.rule_id] = f.err
    end
    if res.index_err then
      ctx.warn("warn: index not updated: " .. res.index_err)
    end
  end
  for _, item in ipairs(plan.items) do
    local a = item.action
    if a == "create" then
      if failed[item.rule_id] then
        ctx.say(("failed\t-\t%s\t%s"):format(item.rule_id, failed[item.rule_id]))
      else
        ctx.say(
          ("%s\t%s\t%s\t%s"):format(
            apply and "created" or "would-create",
            item.id,
            item.rule_id,
            item.title
          )
        )
      end
    elseif a == "exists" then
      ctx.say(("exists\t%s\t%s"):format(item.id, item.rule_id))
    elseif a == "done" then
      ctx.say(("done\t%s\t%s\tfinished, not opened again"):format(item.id, item.rule_id))
    elseif a == "waived" then
      ctx.say(("waived\t-\t%s\t%s"):format(item.rule_id, item.note or ""))
    elseif a == "pass" and item.id then
      ctx.say(
        ("passes\t%s\t%s\tthe rule passes now: the task may be finished"):format(
          item.id,
          item.rule_id
        )
      )
    elseif a == "invalid" then
      ctx.say(("invalid\t-\t%s\t%s"):format(item.rule_id or "-", item.note or ""))
    end
  end
  local c = plan.counts
  local nfailed = vim.tbl_count(failed)
  ctx.say(
    ("%s\t%s\t%d %s, %d exist, %d finished, %d waived, %d pass, %d invalid%s"):format(
      verb,
      apply and "applied" or "dry-run",
      c.create - nfailed,
      apply and "created" or "to create",
      c.exists,
      c.done,
      c.waived,
      c.pass,
      c.invalid,
      nfailed > 0 and (", " .. nfailed .. " failed") or ""
    )
  )
  if not apply and c.create > 0 then
    ctx.say(("%s\tdry-run\tnothing written; --apply creates the tasks"):format(verb))
  end
  return nfailed > 0 and 1 or 0
end

function commands.import(ctx)
  return import_command(ctx, false)
end

function commands.bootstrap(ctx)
  return import_command(ctx, true)
end

---The example task of `init-vault`, by language.
local FIRST_TASK = {
  de = {
    title = "Erste Task: anlegen, bearbeiten, erledigen",
    summary = "Eine Beispiel-Task: ändere sie, setze status=doing und schließe sie mit done ab.",
  },
  en = {
    title = "First task: create, edit, finish",
    summary = "An example task: change it, set status=doing and finish it with done.",
  },
}

---Whether `area` of the vault `root` holds a task (a file or a folder task).
---@param root string
---@param area string
---@return boolean
local function has_tasks(root, area)
  if not fsio.is_dir(root .. "/" .. area .. "/ROADMAP/tasks") then
    return false
  end
  local tasks = require("tasks_nvim.scan").area(area, { root = root })
  return tasks ~= nil and #tasks > 0
end

---Whether `root` is a folder with things in it that do not look like a vault: no `README.md` and no folder with a
---`ROADMAP/` or `Backlog/` in it. A home or project folder must not become a vault by a typo. Hidden entries
---(`.git`, `.obsidian`) do not count: `git init` first and the vault after is the usual order.
---@param root string
---@return boolean
local function is_foreign_folder(root)
  if not fsio.is_dir(root) or fsio.is_file(root .. "/README.md") then
    return false
  end
  local any = false
  for name, kind in fsio.dir(root) do
    any = any or name:sub(1, 1) ~= "."
    if kind == "directory" then
      local sub = root .. "/" .. name
      if fsio.is_dir(sub .. "/ROADMAP") or fsio.is_dir(sub .. "/Backlog") then
        return false
      end
    end
  end
  return any
end

---`init-vault <dir>`: a new vault in `dir` with a first area and an example task; nothing overwritten, a dry run
---unless `--apply`. The vault is the positional folder, not `--vault`.
---@param ctx Tasks.CliCtx
---@return integer
commands["init-vault"] = function(ctx)
  local args = ctx.args
  local opt = args.opt
  local dir = args.pos[1]
  if not dir or #args.pos > 1 then
    ctx.warn("error: usage: init-vault <dir> [--area=<name>] [--lang=de|en] [--force] [--apply]")
    return 2
  end
  if opt.vault then
    ctx.warn("warn: init-vault takes the folder as its argument; --vault is ignored")
  end
  if opt.apply and opt["dry-run"] then
    ctx.warn("error: --apply and --dry-run exclude each other")
    return 2
  end
  local lang = opt.lang or "de"
  if lang ~= "de" and lang ~= "en" then
    ctx.warn("error: --lang must be de or en")
    return 2
  end
  -- Checked before anything is made: a bad date would otherwise fail the example task after the vault exists.
  if ctx.eo.today ~= nil and not model.is_date(ctx.eo.today) then
    ctx.warn("error: --today must be YYYY-MM-DD, got '" .. tostring(ctx.eo.today) .. "'")
    return 2
  end
  local area = type(opt.area) == "string" and opt.area or "Inbox"
  local vault_ops = require("tasks_nvim.vault_ops")
  local rules_import = require("tasks_nvim.rules_import")
  local root, terr = vault_ops.check_vault_target(dir, { area })
  if not root then
    ctx.warn("error: " .. tostring(terr))
    return 1
  end
  if is_foreign_folder(root) and not opt.force then
    ctx.warn(
      ("error: %s has files and is no vault (no README.md, no area); --force makes the vault there anyway"):format(
        root
      )
    )
    return 1
  end

  if not opt.apply then
    if not fsio.is_file(root .. "/README.md") then
      ctx.say("would-make\tREADME.md")
    end
    if not fsio.lstat(root .. "/tasks-vault.json") then
      ctx.say("would-make\ttasks-vault.json")
    end
    local missing, berr = rules_import.bootstrap_plan(root, area)
    if not missing then
      ctx.warn("error: " .. tostring(berr))
      return 1
    end
    for _, p in ipairs(missing) do
      ctx.say("would-make\t" .. p)
    end
    if not has_tasks(root, area) then
      ctx.say(("would-make\t%s/ROADMAP/tasks/ (an example task)"):format(area))
    end
    ctx.say(("init-vault\tdry-run\tnothing written to %s; --apply makes it"):format(root))
    return 0
  end

  local res, cerr = vault_ops.create_vault(root, { area }, { lang = lang })
  if not res then
    ctx.warn("error: " .. tostring(cerr))
    return 1
  end
  for _, p in ipairs(res.created) do
    -- folders end in `/`, as `bootstrap` prints them
    ctx.say("made\t" .. p .. (p:match("%.md$") and "" or "/"))
  end
  local made, merr = rules_import.bootstrap(res.root, area)
  if not made then
    ctx.warn("error: " .. tostring(merr))
    return 1
  end
  for _, p in ipairs(made) do
    ctx.say("made\t" .. p)
  end
  if not has_tasks(res.root, area) then
    local first = FIRST_TASK[lang]
    local task, nerr = require("tasks_nvim.mutate").new(area, {
      root = res.root,
      title = first.title,
      summary = first.summary,
      lang = lang,
      today = ctx.eo.today,
    })
    if not task then
      ctx.warn("error: the vault is made, the example task is not: " .. tostring(nerr))
      return 1
    end
    ctx.say(("created\t%s\t%s"):format(task.id, task.path))
  end
  ctx.say(("init-vault\t%s\tuse it with --vault=%s or $TASKS_VAULT"):format(res.root, res.root))
  return 0
end

---The options of every CLI verb (`value`: needs `=value`; `flag`: none), a copy of the table the parser reads. The
---drift spec compares it with the routes of `:Tasks` (`tasks_verbs_drift_spec.lua`).
---@return table<string, Tasks.CliSpec>
function M.specs()
  return vim.deepcopy(SPECS)
end

---Run one command line. `argv[1]` is the subcommand.
---@param argv string[]
---@param io? Tasks.CliIO  defaults to stdout/stderr
---@return integer exit_code
contract_helpers.area_arg = area_arg
contract_helpers.filter_from = filter_from
contract_helpers.to_int = to_int
contract_helpers.cellv = cellv
contract_cli.register(commands, SPECS, contract_helpers)
require("tasks_nvim.cli_learn").register(commands, SPECS)

---The commands that show who holds a task: they ask `origin` for the claims of other machines first, when the vault
---shares them and that was not done within the last minute.
---@type table<string, boolean>
local READS_CLAIMS = { list = true, next = true, show = true }

---The commands that write or show the name of this machine: a `$TASKS_MACHINE` that is no name is said there.
local NAMES_MACHINE = { claim = true, done = true, machines = true, unclaim = true }

function M.run(argv, io)
  io = io or M.stdio
  local function say(line)
    io.out(clean(line) .. "\n")
  end
  local function warn(line)
    io.err(clean(line) .. "\n")
  end
  local function out(text)
    io.out(clean(text))
  end

  -- Global options may come before the command (`--vault=x list`): move them behind it.
  local lead = 0
  while
    argv[lead + 1] and (argv[lead + 1]:match("^%-%-vault=") or argv[lead + 1]:match("^%-%-today="))
  do
    lead = lead + 1
  end
  if lead > 0 and argv[lead + 1] then
    -- right behind the command name, NOT at the end: after a bare `--` everything is text (`new area -- --title`), and
    -- an option that landed there would be read as part of the title
    local moved = { argv[lead + 1] }
    for i = 1, lead do
      moved[#moved + 1] = argv[i]
    end
    for i = lead + 2, #argv do
      moved[#moved + 1] = argv[i]
    end
    argv = moved
  end

  if argv[1] == "--capabilities" then
    -- the handshake: `call hello` under a name that needs no method word
    local moved = { "call", "hello" }
    for i = 2, #argv do
      moved[#moved + 1] = argv[i]
    end
    argv = moved
  end

  local name = argv[1]
  if name == nil or name == "help" or name == "--help" or name == "-h" then
    io.out(USAGE)
    return name == nil and 2 or 0
  end
  local spec, handler = SPECS[name], commands[name]
  if not spec or not handler then
    warn("error: unknown command: " .. tostring(name))
    io.err(USAGE)
    return 2
  end

  local rest = {}
  for i = 2, #argv do
    rest[#rest + 1] = argv[i]
  end
  local args, perr = parse_args(rest, spec)
  if not args then
    warn("error: " .. perr)
    return 2
  end
  if args.opt.help then
    io.out(USAGE)
    return 0
  end

  if
    (name == "list" or name == "plan" or name == "estimate")
    and args.pos[1]
    and args.pos[1]:sub(1, 1) == "@"
  then
    local lerr = apply_list(args, args.pos[1]:sub(2), name)
    if lerr then
      warn("error: " .. lerr)
      return 2
    end
  end

  ---@type Tasks.CliCtx
  local ctx =
    { io = io, args = args, say = say, warn = warn, out = out, eo = engine_opts(args.opt) }
  if READS_CLAIMS[name] and not args.opt.done then
    local root = vault.root(ctx.eo)
    if root then
      claim_refs.refresh(root, { max_age = claim_refs.MAX_AGE })
    end
  end
  local unnamed = NAMES_MACHINE[name] and claims.machine_problem()
  if unnamed then
    warn("note: " .. unnamed)
  end
  local ok, code = pcall(handler, ctx)
  local problem = claim_refs.take_problem()
  if problem then
    warn("note: " .. problem)
  end
  if not ok then
    warn("error: " .. tostring(code))
    return 1
  end
  -- A handler that forgot its exit code must not read as success (`os.exit(nil)` is 0).
  return type(code) == "number" and code or 1
end

return M
