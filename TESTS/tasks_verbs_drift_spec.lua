-- TESTS/tasks_verbs_drift_spec.lua -- the verbs of `:Tasks` (the composer routes of `ui/routes.lua`) and of the CLI
-- (`SPECS` of `cli.lua`) are two tables that name the same things. They differ on purpose in places (the editor delivers
-- to buffers, quickfix and files with `--to`, `--force` and asks with `--yes`; the CLI takes every field as an option
-- where the editor opens a form), and by accident in others; `--stale-refs` of the CLI is `--stale=refs` in the editor.
--
-- This spec pins the difference as it is. It turns red when it changes: a verb or an option that is added to one table
-- only. Then either add it to the other table, or - if the difference is meant - change the pinned table below in the
-- same commit and say why.

return function(H)
  local eq = H.eq
  local routes = require("tasks_nvim.ui.routes")
  routes.register_types()
  local specs = require("tasks_nvim.cli").specs()

  local ONLY_CLI = {
    -- `agent-brief` is read by another program (ai-desktop starting an agent), not by a person in the editor
    "agent-brief",
    "areas",
    -- `badge-new` writes a standard set of badges into a learning path file, once, from a shell
    "badge-new",
    "bootstrap",
    -- `busy` says, before a brief, who writes in a repository now (for an orchestrator in a shell or a script)
    "busy",
    "call",
    "check",
    "ci",
    -- `commit` is for the shared vault in a shell (agents, scripts); the editor has git plugins of its own
    "commit",
    -- `competences` lists the competence files for a shell or a script; the desktop app has the catalogue
    "competences",
    -- `contact` and `contacts` make, change, delete and list the contact files from a shell or a hub; the editor has no
    -- view of them (the desktop app has the Office tab)
    "contact",
    "contacts",
    -- `decision` records and lists what AI sessions decided; the person goes through it in tasks-desktop
    "decision",
    "export",
    -- `history` reads and writes the series of the figures for a hub, a script or a chart of tasks-desktop; the
    -- editor has no view of it
    "history",
    -- `hook` installs the vault's pre-commit hook once per machine from a shell
    "hook",
    "import",
    "init-vault",
    -- `machines` prints what each machine did, for a script or a hub; tasks-desktop draws the page of it
    "machines",
    -- `meetings` lists a window of meetings for a script or a hub; the editor picks one with `:Tasks meeting list`
    "meetings",
    -- `merge` folds acceptance tasks into a collection round from a shell (the vault's hand-acceptance campaign); the
    -- editor has no screen for it
    "merge",
    -- `merge-driver` is what git runs (and its one-time setup) in a shell; no editor action
    "merge-driver",
    "migrate-actor",
    -- `milestone-new` makes a milestone file from a shell; the editor shows them with `:Tasks milestones`
    "milestone-new",
    -- `models` reads and writes the rule about AI models of the machine, for a shell and for programs; no task is concerned
    "models",
    -- `path` prints the XP overview of a learning path for a person planning it in a shell; the editor shows XP and
    -- levels in `:Tasks learn`
    "note-new",
    -- `notes-index` writes the generated table of the notes; the editor lists them itself (`:Tasks notes`)
    "notes-index",
    "path",
    -- `paths` lists the learning paths with their progress for a shell, like `plans` and `projects`
    "paths",
    "plan-new",
    "plan-stats",
    "plans",
    -- `project-new` makes a project file like `plan-new`; the editor makes neither
    "project-new",
    "projects",
    -- `push` sends the own commits of a shared vault from a shell (agents, scripts)
    "push",
    -- `release-notes` prints what is in a tag: the raw material of a release text, for a shell or a script
    "release-notes",
    -- `releases` says where the `release:` of the plans and projects stands, from the tags of the local checkouts: for a shell or a hub
    "releases",
    -- `relink` mends the links of a vault once from a shell; done, reopen, move and folderize keep them by themselves
    "relink",
    -- `rename` gives a task another slug from a shell; the pickers only move between areas, and tasks-ops/1 has
    -- no op for it
    "rename",
    -- `reports` and `report` list and read the reports and reference works for a shell or a hub; the editor opens the
    -- files themselves (tasks-desktop has the tab Documents)
    "report",
    "report-named-by",
    "reports",
    -- `rule` shows a rule of the rules-vault the reports name, for a shell or a hub
    "rule",
    "show",
    -- `time` lists, adds, removes and imports the calendar entries that are no meetings from a shell or a script (a
    -- `time-blocks/1` file of casedesk); the calendar of tasks-desktop and tasks-web shows them, the editor has no view
    "topics",
  }
  local ONLY_COMPOSER = {
    -- `agent` hands the task of the editor to ai-desktop (or ai.nvim); tasks-desktop has its own button
    "agent",
    -- `checklist` shows a checklist in a buffer of its own (pick, add, tick, filter, promote); the CLI and the hubs
    -- write through `tasks call` (entry_*, checklist_*) and read `tasks.checklists` / `tasks.checklist`
    "checklist",
    "folder",
    -- `notes` lists the notes in a float; the CLI has `reports --kind=reference`
    "notes",
    -- `point` works on the learning tree in the buffer under the cursor; tasks-ops/1 `node_set` is the headless way
    -- to change a mark (`learn` is in both tables, see OPTIONS); the hours of a point (`h`, `done_h`) are written the
    -- same way (`tasks point --h= --done-h=`), the buffer is edited by hand
    "open",
    "planfile",
    "preview",
    -- `xp` and `reward` work on the point (and the path) in the buffer under the cursor; tasks-ops/1 `node_set` (`xp`)
    -- and `path_reward` are the headless way
    "reward",
    -- `touches` ticks plans in a list; the CLI sets the field with `set <id> touches=...`
    "touches",
    -- `web` opens tasks.html of the tasks-web checkout in the browser: an editor convenience, nothing for a shell
    "web",
    "xp",
  }
  local OPTIONS = {
    -- `:Tasks learn` changes the mark of the point under the cursor; `tasks learn next` asks what to learn next over
    -- all paths (`tasks.learn_next`) and `learn export` writes a vault: for a shell or a script, no change in a buffer
    -- (`learn questions` and `learn answer` as well: the answers lie in a series, not in the path)
    ["learn"] = {
      composer = {},
      cli = {
        "all",
        "area",
        "competence",
        "done",
        "dry-run",
        "format",
        "kind",
        "known",
        "limit",
        "machine",
        "missed",
        "n",
        "paths",
        "remove",
        "since",
        "step",
        "to",
        "until",
      },
    },
    -- the float takes its period as words (`week`, `month`, a first and a last day) and the area as an option, and shows
    -- the days and the sessions together
    -- `--commits` is asked for, as it costs a `git log`; the float lists the runs of commits with their numbers anyway
    ["activity"] = {
      composer = { "area" },
      cli = { "by", "commits", "format", "machine", "since", "until" },
    },
    -- the editor shows the order in a float; `--format=json` is for a script
    ["order"] = { composer = {}, cli = { "format" } },
    ["answer"] = { composer = {}, cli = { "no-index" } },
    ["attach"] = {
      composer = {},
      cli = { "by", "clipboard", "force", "kind", "latest", "name", "no-index", "note" },
    },
    -- the editor asks before it finishes; the CLI never asks
    -- the editor shows them in a float; `--format=json` is for a script
    ["milestones"] = { composer = {}, cli = { "format" } },
    -- the editor asks the reason and the ack; the command takes them as options
    ["point"] = { composer = {}, cli = { "ack", "done-h", "h", "reason", "result", "state" } },
    -- `--commit` as in `done`: only the CLI guards a shared checkout
    ["plan-close"] = { composer = { "yes" }, cli = { "commit", "commit-message" } },
    ["project-close"] = { composer = { "yes" }, cli = { "commit", "commit-message" } },
    ["done"] = {
      composer = { "yes" },
      cli = {
        -- the editor asks before it closes a point under `{safety}`; the CLI is told with `--ack`
        "ack",
        "by",
        -- `ci=` is a key=value word of `:Tasks done`, as `commits=` and `remind=` are
        "ci",
        -- the CLI commits what the finish wrote in the vault (`tasks commit`); the editor has no shared checkout to guard
        "commit",
        "commit-message",
        "commits",
        "date",
        "done-in",
        -- where it was finished and worked on: the engine knows it by itself, a script may say otherwise
        "finished-on",
        "force",
        "last",
        "no-index",
        "no-next",
        -- a task merged into another does not finish its plan: for scripts and agents, not asked in the editor
        "no-plan-close",
        "note",
        -- `outcome=` and `reason=` are key=value words of `:Tasks done`, as `commits=` and `remind=` are
        "outcome",
        "reason",
        "remind",
        "unblock",
        "worked-on",
      },
    },
    ["estimate"] = { composer = { "list", "walk" }, cli = { "stale-refs" } },
    -- a new path is in no index: the CLI takes `--no-index` only so that scripts may pass it to every writing verb;
    -- `--from=<draft.md> [--dry-run]` reads a whole draft file, a step for scripts and agents, not for the editor
    -- `--commit` as in `done`: only the CLI guards a shared checkout
    ["path-new"] = {
      composer = {},
      cli = { "commit", "commit-message", "dry-run", "from", "no-index" },
    },
    ["folderize"] = { composer = {}, cli = { "by", "force", "no-index", "note" } },
    -- `--staged` is for the shell around a commit; the editor has no staging step of its own.
    -- `--no-history`: only the CLI's index writes down the figures of the day (`tasks history`), so only it can skip it.
    ["index"] = { composer = {}, cli = { "no-history", "staged" } },
    -- the editor answers with the form (nothing to confirm with `--yes`); its headings are German, like `:Tasks new`
    ["intent"] = { composer = {}, cli = { "lang", "yes" } },
    ["list"] = {
      composer = { "force", "list", "to" },
      cli = {
        "all",
        "by",
        -- goes with `--done`, which only the CLI lists
        "ci",
        "done",
        "due-before",
        "limit",
        -- goes with `--done`, which only the CLI lists
        "machine",
        -- which model suits a task is asked by an agent or a script, not in the editor
        "model",
        "offset",
        -- goes with `--done`, which only the CLI lists
        "outcome",
        "stale-refs",
        "starts-after",
      },
    },
    ["lists"] = {
      composer = {},
      cli = {
        "actor",
        "area",
        "blocked",
        "category",
        "claimed",
        "desc",
        "effort",
        "group-by",
        "kind",
        "missing",
        "phase",
        "plan",
        "prio",
        "quick-win",
        "ready",
        "reminders",
        "severity",
        "sheet",
        "sort",
        "stale",
        "stale-refs",
        "status",
        "tag",
        "unestimated",
        "value",
        "waiting",
        "waits-for",
      },
    },
    ["new"] = {
      -- `--draft` asks ai-desktop or ai.nvim for the fields of the form: the editor's form only, the CLI has none
      composer = { "draft" },
      cli = {
        -- the section texts of a script; the editor's form has the sections themselves
        "acceptance",
        "actor",
        "after",
        "category",
        -- `code=` in the editor, as `links=`
        "code",
        -- the CLI commits what it wrote in the vault, as `done --commit`; the editor has no shared checkout to guard
        "commit",
        "commit-message",
        "context",
        -- history written down later: a shell flag, not a field of the form
        "cover",
        "created",
        "due",
        "effort",
        "icon",
        "kind",
        "lang",
        "links",
        -- `model=` in the editor, as `actor=`
        "model",
        "no-index",
        "notes",
        "order",
        -- `outcome=` / `outcome_reason=` in the editor, as every field of `new` there
        "outcome",
        "phase",
        "plan",
        "prio",
        -- a task of a project itself: a field of `new` on the command line, not of the form
        "project",
        "reason",
        "refs",
        "repeat",
        -- `repeat_after=` in the editor, as `repeat_from=`
        "repeat-after",
        "repeat-from",
        "scope",
        "severity",
        "slug",
        "start",
        "status",
        "summary",
        "tags",
        "title",
        -- `touches=` in the editor, as `plan=`
        "touches",
        "value",
        -- `waits_for=<key>` in the editor, as every field of `new` there
        "waits-for",
        -- the XP of a learning task: the command line, `set` and `promote` for now; the editor gets the field with
        -- `tasks.nvim/lernpfad-xp-im-editor`
        "xp",
      },
    },
    -- `:Tasks meeting` picks, opens at a section and makes a meeting from one line; the CLI sets every field (the
    -- editor's side here is the options of all its routes together). `new` takes `--prep`, `--prep-title=` and
    -- `--overlap=ok` like the CLI; the other fields are words of the quick line there
    ["meeting"] = {
      composer = { "section" },
      cli = {
        "absent",
        "area",
        "cover",
        "date",
        "dry-run",
        "duration",
        "end",
        "format",
        "icon",
        "image",
        "lang",
        "location",
        "n",
        "notify",
        "notify-to",
        "online",
        "quick",
        "recording",
        "slug",
        "status",
        "summary",
        "tags",
        "tasks",
        "time",
        "title",
        "transcript",
        "tz",
      },
    },
    -- `--not-category` serves a client (the app hides learning tasks), `--no-tag` a script that hides the acceptance
    -- lists; the editor's `:Tasks next` is the human's own ask (the dashboard's `f` menu has `no-tag`)
    -- `--model` is an agent's ask for the tasks that suit it
    -- `--machine`, `--why` and `--json` are for whoever hands tasks to a pool of machines, from a shell or an app
    ["next"] = {
      composer = {},
      cli = { "by", "format", "json", "machine", "model", "no-tag", "not-category", "why" },
    },
    ["plan"] = { composer = { "force", "list", "to" }, cli = { "stale-refs" } },
    ["quickwins"] = {
      composer = { "force", "phase", "to" },
      cli = { "max-effort", "min-value", "stale-refs" },
    },
    -- the editor asks before it changes many tasks (`--yes` skips the question)
    ["release"] = { composer = { "yes" }, cli = { "no-index" } },
    -- the editor asks before it brings a task back; `status=` is a key=value word of `:Tasks reopen`
    -- `--commit` as in `done`: only the CLI guards a shared checkout
    ["reopen"] = { composer = { "yes" }, cli = { "commit", "commit-message", "status" } },
    -- the editor names itself (`cdx:<session>` or user@host), the CLI takes `--by`; `for` and `note` are key=value
    -- words in the editor, so they count with the options of the CLI that the editor's flags do not name;
    -- where/on/ip/session-title name the place of an agent's claim, the editor does not write them yet
    ["claim"] = {
      composer = {},
      cli = { "by", "for", "ip", "note", "on", "session-title", "where" },
    },
    ["set"] = { composer = {}, cli = { "by", "force", "no-index", "note" } },
    -- the editor takes testing.nvim's path from setup({ sheet_run = { testing_cli } })
    ["sheet-run"] = { composer = {}, cli = { "testing-cli" } },
    -- the editor asks in a dialog and reads the answer from the buffer
    ["sheet-ai"] = { composer = {}, cli = { "from", "testing-cli", "yes" } },
    -- the editor looks at a window, adds and ends an entry; changing, removing, the figures and the exchange files are the
    -- CLI's, `time types` asks in the editor what the options of `time type` and `time category` say in the CLI. The day of
    -- `time add` is a word of the CLI and `--date` in the editor (default: today)
    ["time"] = {
      composer = {},
      cli = {
        "area",
        "at",
        "by",
        "case-flow",
        "case-kind",
        "category",
        "colour",
        "counts-as",
        "counts-as-work",
        "dry-run",
        "end",
        "format",
        "from",
        "hidden",
        "label-de",
        "label-en",
        "mark",
        "month",
        "note",
        "out",
        "path",
        "point",
        "project",
        "reason",
        "reduces-target",
        "source",
        "start",
        "tag",
        "title",
        "titles",
        "to",
        "tz",
      },
    },
    -- `--worked` writes the machine for a task that goes on elsewhere: for scripts and agents, as `--worked-on` of `done`
    ["unclaim"] = { composer = {}, cli = { "by", "note", "status", "worked" } },
    ["template"] = {
      composer = { "force", "to" },
      cli = { "effort", "kind", "lang", "prio", "tags", "title" },
    },
    -- the JSON form is the contract's document; the editor shows the text
    ["waits"] = { composer = {}, cli = { "format" } },
  }

  -- the composer side: the first word of each flat route and the names of its options
  local composer, composer_flags = {}, {}
  for _, route in ipairs(routes.routes({ flat = true })) do
    -- the options of all routes of a verb together (`meeting list|open|new|close` are one verb here)
    local names, flags = composer[route.path[1]] or {}, composer_flags[route.path[1]] or {}
    for _, flag in ipairs(route.flags or {}) do
      names[flag.name] = true
      flags[flag.name] = flag.bool and true or false
    end
    composer[route.path[1]] = names
    composer_flags[route.path[1]] = flags
  end

  ---@param set table<string, boolean>
  ---@return string[]
  local function sorted(set)
    local out = {}
    for name in pairs(set) do
      out[#out + 1] = name
    end
    table.sort(out)
    return out
  end

  local only_cli, only_composer = {}, {}
  for verb in pairs(specs) do
    if not composer[verb] then
      only_cli[verb] = true
    end
  end
  for verb in pairs(composer) do
    if not specs[verb] then
      only_composer[verb] = true
    end
  end
  eq(sorted(only_cli), ONLY_CLI, "verbs only the CLI has: add the route, or pin the difference")
  eq(sorted(only_composer), ONLY_COMPOSER, "verbs only :Tasks has: add the CLI verb, or pin it")

  -- the options of the verbs both have
  local seen = {}
  for verb, cli in pairs(specs) do
    if composer[verb] then
      local in_cli = {}
      for _, name in ipairs(cli.value) do
        in_cli[name] = true
      end
      for _, name in ipairs(cli.flag) do
        in_cli[name] = true
      end
      local composer_only, cli_only = {}, {}
      for name in pairs(composer[verb]) do
        if not in_cli[name] then
          composer_only[name] = true
        end
      end
      for name in pairs(in_cli) do
        if not composer[verb][name] then
          cli_only[name] = true
        end
      end
      if next(composer_only) or next(cli_only) then
        seen[verb] = { composer = sorted(composer_only), cli = sorted(cli_only) }
      end
    end
  end
  eq(
    seen,
    OPTIONS,
    "the options of a verb differ between :Tasks and the CLI in a way that is not pinned"
  )

  -- an option both have takes a value in both or in neither (`--blocked` is not `--blocked=x` in the editor)
  local arity = {}
  for verb, cli in pairs(specs) do
    if composer[verb] then
      local cli_flag, cli_value = {}, {}
      for _, name in ipairs(cli.flag) do
        cli_flag[name] = true
      end
      for _, name in ipairs(cli.value) do
        cli_value[name] = true
      end
      for name, is_flag in pairs(composer_flags[verb]) do
        if (is_flag and cli_value[name]) or (not is_flag and cli_flag[name]) then
          arity[#arity + 1] = ("%s --%s: %s in :Tasks, %s in the CLI"):format(
            verb,
            name,
            is_flag and "a flag" or "a value",
            is_flag and "a value" or "a flag"
          )
        end
      end
    end
  end
  table.sort(arity)
  eq(arity, {}, "an option is a flag in one table and takes a value in the other")
end
