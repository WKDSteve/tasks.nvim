/* Generated from schemas/tasks-export/1/tasks-export.schema.json by contract/check.mjs. Do not edit. */

/**
 * tasks-export/1: every document tasks.nvim hands to a machine. One of the kinds below, told apart by `kind`. The engine writes exactly these fields (a field that is not listed fails the contract tests); a reader ignores fields it does not know, because inside one version the contract only grows.
 */
export type TasksExport =
  | Hello
  | Snapshot
  | List
  | Order
  | NamedLists
  | Bodies
  | MeetingBodies
  | Estimate
  | PlanFor
  | PlanCompare
  | PlanHistory
  | Check
  | TaskDocument
  | AgentAnswer
  | Next
  | WorkOrder
  | ClaimsRefresh
  | Areas
  | ReleaseState
  | Finished
  | History
  | Activity
  | Machines
  | Links
  | Groupings
  | Views
  | Waits
  | Find
  | Intent
  | Meetings
  | MeetingDocument
  | MeetingParse
  | Contacts
  | ContactDocument
  | ChaptersDocument
  | ContactsExport
  | TimeEntries
  | TimeStats
  | TimeByPath
  | TimeTypes
  | Decisions
  | Reports
  | ReportDocument
  | ReportNamedByDocument
  | RuleDocument
  | CodePlacesDocument
  | Checklists
  | ChecklistDocument
  | Paths
  | PathDocument
  | TaskTree
  | LearnNext
  | LearnQuestions
  | LearnNotes
  | LearnEvidence
  | LearnHistory
  | Competences
  | TimeExportIcs
  | TimeIcs
  | Milestones
  | MilestoneDocument
  | DonePreview
  | Result
  | Error;
/**
 * tasks.hello: what this engine is and can do. Reads no task.
 */
export type Hello = Head & {
  kind: "tasks.hello";
  /**
   * The versions of the contract this engine speaks.
   */
  schemas: number[];
  /**
   * The day the engine counts as today: the local day of its machine (a `due:` or `remind:` day has come when it is this day or earlier). Additive.
   */
  today?: string;
  /**
   * The local time of day of the engine's machine, HH:MM, beside `today`: a caller without a time zone sends the reminders of the day from an hour of the person's choice. Additive.
   */
  time?: string;
  /**
   * What it can answer; show only what is listed.
   */
  capabilities: string[];
  /**
   * The intents tasks takes (`wkd-intent/1`, appkit/schemas/wkd-intent/1): a sender offers only these actions and modes. Additive; capability `intent`.
   */
  intents?: {
    schema: "wkd-intent/1";
    actions: string[];
    modes: string[];
  };
  /**
   * The marker file of the vault (schemas/tasks-vault/1). Additive; capability `vault_marker`.
   */
  marker?: {
    /**
     * The vault has a marker file `tasks-vault.json` (valid or refused).
     */
    present: boolean;
    /**
     * Version of the folder layout the file names; absent when there is no valid file.
     */
    layout_version?: number;
    /**
     * Why the file is refused (every other call then fails with `invalid_argument` and this message); no path.
     */
    problem?: string;
  };
  limits: {
    title: number;
    summary: number;
    body_bytes: number;
    list_items: number;
    batch_ops: number;
  };
  /**
   * The ranges of the fields, from the engine, so that nobody hard-codes them.
   */
  enums: {
    /**
     * The statuses of a meeting. Additive; capability `meetings`.
     */
    meeting_status?: string[];
    /**
     * The icons a meeting may name (`icon`). Additive; capability `meetings`. The same list as `icon_word`.
     */
    meeting_icon?: string[];
    /**
     * The words an `icon` of kind `word` may be (a front end draws its own sign for each). Additive; capability `icon`.
     */
    icon_word?: string[];
    /**
     * The services the address of a meeting is told as (`online_service`); `link` for any other. Additive; capability `meetings`.
     */
    online_service?: string[];
    status: string[];
    kind: string[];
    prio: number[];
    value: number[];
    effort: string[];
    actor: string[];
    category: string[];
    scope: string[];
    severity: string[];
    /**
     * The fixed acceptance lines a new task can start with, by kind, category and scope. A client joins the rows of what applies, each id once, in the order kind, category, scope (the order of the lists above); `implied` adds the rows of the named scopes when the kind and one of the categories match. The text follows the language of the task's headings (`de` or `en`).
     */
    scaffold?: {
      kind: ScaffoldRows;
      category: ScaffoldRows;
      scope: ScaffoldRows;
      implied: {
        kind: string;
        category: string[];
        scope: string[];
      }[];
    };
  };
};
/**
 * What the vault looked like: `rev:` and 6 hex digits, from every task by id and etag.
 */
export type Rev = string;
/**
 * The hash of the document's content (without `generated_at` and `engine`): the same vault gives the same digest.
 */
export type Digest = string;
/**
 * tasks.snapshot: one scan, one `rev`: counts, areas, the plan's head, the plan files and every open task with its readiness.
 */
export type Snapshot = Head & {
  kind: "tasks.snapshot";
  rev: Rev;
  /**
   * What the saved views looked like: the `rev` of `tasks.views` (`rev:` and 6 hex digits, from every file of a view by id and etag). A view changed outside changes it (and the digest), not `rev`: a reader that shows the views reads them again when it differs from the one it read.
   */
  views_rev?: string;
  digest: Digest;
  counts: {
    listed: number;
    unlisted: number;
    by_status: StatusCounts;
  };
  areas: Area[];
  /**
   * The area groups in force with their members; left out when the vault has none.
   */
  area_groups?: AreaGroup[];
  /**
   * Finished tasks that carry a reminder (`remind`), the oldest date first, at most 100. An open task's reminder is on its entry; a finished task is not in `tasks`, and a reminder is most often set when a task is finished.
   */
  reminders?: {
    id: string;
    area: string;
    title: string;
    remind: Date;
    remind_at?: string;
    /**
     * @maxItems 10
     */
    remind_to?:
      | []
      | [string]
      | [string, string]
      | [string, string, string]
      | [string, string, string, string]
      | [string, string, string, string, string]
      | [string, string, string, string, string, string]
      | [string, string, string, string, string, string, string]
      | [string, string, string, string, string, string, string, string]
      | [string, string, string, string, string, string, string, string, string]
      | [string, string, string, string, string, string, string, string, string, string];
    etag?: Etag;
    done_in?: string;
  }[];
  /**
   * Conflict copies a sync service made of files this snapshot lists (tasks, plans, projects, meetings, finished tasks), by `file`, at most 100 (capability `snapshot_sync_conflicts`); left out when there is none. A copy is no task and is not among them; `check` looks at every file of the vault and says what to do. Paths are relative to the vault.
   *
   * @maxItems 100
   */
  sync_conflicts?: {
    file: string;
    original: string;
    /**
     * False: the file the copy was made of is gone.
     */
    original_there: boolean;
  }[];
  /**
   * Task files in `ROADMAP/tasks` that are not open work: a finished task left there, a status nobody knows.
   */
  unlisted: {
    id: string;
    status: string;
    code: "done-in-roadmap" | "unknown-status" | "no-status";
  }[];
  plan: {
    summary: {
      tasks: number;
      ready: number;
      decision: number;
      waiting: number;
      stuck: number;
      freed: number;
      parked: number;
    };
    critical_path: {
      days: number;
      path: string[];
      /**
       * Tasks on the path without an effort (counted as one day each).
       */
      unknown_effort: number;
    };
    stage_sizes: number[];
    cycles: string[][];
    /**
     * Tasks of one stage that name the same file: not parallel work. A list of objects (a tuple would not survive the TypeScript generator).
     */
    conflict_groups: {
      stage: number;
      file: string;
      ids: string[];
    }[];
    warnings: {
      code: string;
      id?: string;
      msg: string;
    }[];
  };
  plans: {
    id: string;
    title: string;
    status?: "planning" | "doing" | "parked" | "done";
    areas: string[];
    target?: string;
    phase_order: string[];
    gate?: "hard";
    /**
     * The project the plan belongs to (capability `projects`).
     */
    project?: string;
    /**
     * The stage of that project the plan belongs to.
     */
    phase?: string;
    /**
     * The other plans this plan plays into (`touches:` of the plan file, capability `touches`); only when it names some.
     *
     * @minItems 1
     */
    touches?: [string, ...string[]];
    release?: Release;
    /**
     * The learning paths that name this plan (`plan:`; capability `path_plan`, derived, never written), apart from its tasks: `total` with the finished ones, `done` the finished ones, `percent` their mean progress (a finished one counts 100), `open` the ids of the open ones, `earlier` those of them (not parked) whose stage lies before the first stage with an open task: a hint, nothing waits for them. Only when a path names the plan.
     */
    learning_paths?: {
      total: number;
      done: number;
      percent: number;
      open: string[];
      earlier: string[];
    };
    /**
     * Who plays into this plan (capability `touches`, derived, never written): `plans` the open plans and `tasks` the open tasks whose `touches` name it (sorted), `open` the open tasks that play into it, each once (the tasks that name it and the open members of the plans that name it). Only when somebody names it.
     */
    touched_by?: {
      plans: string[];
      tasks: string[];
      open: number;
    };
    /**
     * The version of a file: `sha256:` and 16 hex digits of the hash of its bytes.
     */
    etag?: string;
    valid: boolean;
    links?: PlanLinks;
    icon?: Icon;
    cover?: Cover;
    folder?: PlanFolder;
    assets?: PlanAssets;
    assets_truncated?: PlanAssetsTruncated;
  }[];
  /**
   * The open project files (capability `projects`): a project groups plans and may hold tasks of its own.
   */
  projects: {
    id: string;
    title: string;
    status?: "planning" | "doing" | "parked" | "done";
    areas: string[];
    target?: string;
    /**
     * Capability `project_includes`: the projects this one is the overview of, in the order of its file; only when it names some.
     *
     * @minItems 1
     */
    includes?: [
      {
        id: string;
        /**
         * `unknown`: no project of that id, open or finished; then only `id` is there.
         */
        kind: "project" | "unknown";
        title?: string;
        /**
         * `done` for a finished project, which is not in `projects`.
         */
        status?: "planning" | "doing" | "parked" | "done";
        /**
         * The learning paths of it and of every project below it, open and finished, each once; only when there are some.
         */
        paths_total?: number;
        /**
         * The finished ones; with `paths_total`.
         */
        paths_done?: number;
        /**
         * Their mean progress (a finished one counts 100 %); with `paths_total`.
         */
        paths_percent?: number;
      },
      ...{
        id: string;
        /**
         * `unknown`: no project of that id, open or finished; then only `id` is there.
         */
        kind: "project" | "unknown";
        title?: string;
        /**
         * `done` for a finished project, which is not in `projects`.
         */
        status?: "planning" | "doing" | "parked" | "done";
        /**
         * The learning paths of it and of every project below it, open and finished, each once; only when there are some.
         */
        paths_total?: number;
        /**
         * The finished ones; with `paths_total`.
         */
        paths_done?: number;
        /**
         * Their mean progress (a finished one counts 100 %); with `paths_total`.
         */
        paths_percent?: number;
      }[]
    ];
    /**
     * Capability `project_includes`: the learning paths of an overview project together with those of everything below it; `rollup` keeps counting its own only. Absent without `includes` or without any path.
     */
    with_included?: {
      /**
       * The learning paths of it and of every project below it, open and finished, each once; only when there are some.
       */
      paths_total: number;
      /**
       * The finished ones; with `paths_total`.
       */
      paths_done: number;
      /**
       * Their mean progress (a finished one counts 100 %); with `paths_total`.
       */
      paths_percent: number;
    };
    /**
     * Capability `project_includes`: the projects whose `includes` names this one, sorted; only when there are some.
     *
     * @minItems 1
     */
    included_by?: [string, ...string[]];
    /**
     * Capability `project_kind`: a project of learning paths (a curriculum); absent for a project of work.
     */
    project_kind?: "learning";
    phase_order: string[];
    gate?: "hard";
    release?: Release;
    /**
     * The version of a file: `sha256:` and 16 hex digits of the hash of its bytes.
     */
    etag?: string;
    requires?: Requires;
    requires_gate?: RequiresGate;
    waiting_on?: WaitingOn;
    stage?: PathStage;
    valid: boolean;
    links?: PlanLinks;
    icon?: Icon;
    cover?: Cover;
    folder?: PlanFolder;
    assets?: PlanAssets;
    assets_truncated?: PlanAssetsTruncated;
    /**
     * The ids of the open plans of the project, sorted.
     */
    plans: string[];
    rollup: {
      plans_total: number;
      plans_done: number;
      plans_parked: number;
      tasks_open: number;
      tasks_done: number;
      own_open: number;
      days_open: number;
      /**
       * Capability `project_paths`: its learning paths, open and finished; only for a project that has some.
       */
      paths_total?: number;
      /**
       * The finished ones; with `paths_total`.
       */
      paths_done?: number;
      /**
       * The mean progress of its paths (a finished one counts 100 %); with `paths_total`.
       */
      paths_percent?: number;
    };
  }[];
  /**
   * In plan order.
   */
  tasks: TaskEntry[];
  /**
   * Folders that could not be read: the answer may be incomplete.
   */
  incomplete: string[];
  estimate: {
    tasks: number;
    days: number;
    n_with_effort: number;
    n_without_effort: number;
    value: number;
    n_with_value: number;
    roi?: number;
    quick_wins: string[];
    unestimated: string[];
  };
};
/**
 * A calendar day, YYYY-MM-DD.
 */
export type Date = string;
/**
 * The version of a file: `sha256:` and 16 hex digits of the hash of its bytes.
 */
export type Etag = string;
/**
 * The release a plan or project is due for once it is finished (`release: [<repo>@<target>, ...]`), in the order of the file: `repo` (a repository name, listed in `commit-links.json` or `check` says `release-unknown-repo`) and `want`: a stage (`major`, `minor`, `patch`: the next release of that size) or an exact tag `vX.Y.Z`. Only when the file names some; it never changes when the plan or project is done. Capability `release`.
 *
 * @minItems 1
 */
export type Release = [
  {
    repo: string;
    want: string;
  },
  ...{
    repo: string;
    want: string;
  }[]
];
/**
 * The web addresses of a plan or project file (`links:`, http/https only; capability `plan_links`). Absent when it has none.
 */
export type PlanLinks = string[];
/**
 * A large picture of the item (`cover:`; capability `icon`): an image (png, jpg, jpeg, webp, svg) below `assets/` of its folder. Absent when it has none.
 */
export type Cover = string;
/**
 * The plan or project file is in its folder form (`<slug>/<slug>.md`, made by `attach` or `folderize`): the other files of that folder are its assets. Absent for a plain file.
 */
export type PlanFolder = true;
/**
 * The files in the folder of a plan or project (folder form only), relative to that folder (`assets/screenshots/shot.png`), sorted; at most 100.
 */
export type PlanAssets = string[];
/**
 * The folder holds more than the 100 `assets` listed.
 */
export type PlanAssetsTruncated = true;
/**
 * What a requirement that is not finished does (`requires_gate`): `soft` (the default) is a hint only (the item keeps its stage), `hard` keeps the path or project from being finished and the line of the whole path in `## Level` open. Capability `requires`.
 */
export type RequiresGate = "soft" | "hard";
/**
 * What this path or project builds on (`requires:`), in the order of the file: `id`, `gate` (the file's `requires_gate`), `kind` (`path`, `project`; `unknown`: no learning path or project of that id, `check` says `requires-unknown`; `foreign`: an id of another vault, `<vault>:<area>/<slug>` or `<vault>/<area>/<slug>`, `id` as written; `bad`: a broken entry, `id` the text as written; the last two are the file's fault `path-bad-requires` / `project-bad-requires`, never met, never in `waiting_on`) and `met` (the requirement is finished, closed into a Backlog). Only when the file names some. Capability `requires`.
 */
export type Requires = {
  id: string;
  gate: RequiresGate;
  kind: "path" | "project" | "unknown" | "foreign" | "bad";
  met: boolean;
}[];
/**
 * The open HARD requirements: the item cannot be finished while one is listed (a path's `level` then reads `finished: false`, the line of the whole path not reached). A path also lists the open hard requirements of its project, with `via` the project (a `requires` of a project holds for its paths). Empty: it may be finished. Present when the item names a requirement or inherits one. Capability `requires`.
 */
export type WaitingOn = {
  id: string;
  via?: string;
}[];
/**
 * The stage of a path or project for a map of them: `done` (finished), `parked`, `waiting` (`waiting_on` not empty), `doing` (`status: doing`; a path: a point learned or seen; a project: a plan or task of it finished), else `idle`. An open soft requirement never makes it wait. Capability `requires`.
 */
export type PathStage = "done" | "parked" | "waiting" | "doing" | "idle";
/**
 * The CI state of a task's commits beside `commits` (capability `ci`): pending (pushed, no verdict yet), green (the CI passed on every system) or red (it failed). Absent: not known.
 */
export type Ci = "pending" | "green" | "red";
/**
 * How a finished task ended beside `status: done` (capability `outcome`): learned, seen (looked at, not done) or not-applicable. Absent: done as meant.
 */
export type Outcome = "learned" | "seen" | "not-applicable";
/**
 * The machines the task was worked on, oldest first. Absent when nobody wrote it. Capability `machines`.
 *
 * @minItems 1
 * @maxItems 20
 */
export type MachineNames =
  | [MachineName]
  | [MachineName, MachineName]
  | [MachineName, MachineName, MachineName]
  | [MachineName, MachineName, MachineName, MachineName]
  | [MachineName, MachineName, MachineName, MachineName, MachineName]
  | [MachineName, MachineName, MachineName, MachineName, MachineName, MachineName]
  | [MachineName, MachineName, MachineName, MachineName, MachineName, MachineName, MachineName]
  | [MachineName, MachineName, MachineName, MachineName, MachineName, MachineName, MachineName, MachineName]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ];
/**
 * A machine by name (the host name or a chosen one), never an address. Two names that differ in case only are one machine. Capability `machines`.
 */
export type MachineName = string;
/**
 * The machines its commits were checked on, from the run history of testing.nvim where the engine reads it; absent without one. Capability `checked_on`.
 *
 * @minItems 1
 * @maxItems 20
 */
export type MachineNames1 =
  | [MachineName]
  | [MachineName, MachineName]
  | [MachineName, MachineName, MachineName]
  | [MachineName, MachineName, MachineName, MachineName]
  | [MachineName, MachineName, MachineName, MachineName, MachineName]
  | [MachineName, MachineName, MachineName, MachineName, MachineName, MachineName]
  | [MachineName, MachineName, MachineName, MachineName, MachineName, MachineName, MachineName]
  | [MachineName, MachineName, MachineName, MachineName, MachineName, MachineName, MachineName, MachineName]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ];
/**
 * The learning point a task was promoted from: `<container id>#<key>`, the container a learning path or a task with `## Lernpunkte` (capability `outcome`).
 */
export type Point = string;
/**
 * The statuses of a task in `ROADMAP/tasks`. `done` is only seen on a task that was left there after it was finished (listed under `unlisted`).
 */
export type Status = "doing" | "decision" | "blocked" | "open" | "parked" | "done";
export type Kind = "feature" | "task" | "bug" | "idea" | "research";
/**
 * A size (XS to XL) or a duration in days (`3d`, `0.5d`). `effort_days` is always the figure.
 */
export type Effort = string;
export type Actor = "cdx" | "me" | "pair";
export type Severity = "low" | "medium" | "high" | "critical";
export type Category =
  | "bug"
  | "security"
  | "performance"
  | "docs"
  | "ruleset"
  | "ux"
  | "bindings"
  | "refactor"
  | "tests"
  | "ci"
  | "learning";
export type Scope =
  "usercmd" | "keymap" | "config" | "ui" | "api" | "docs" | "tests" | "health" | "migration" | "multi-repo";
/**
 * tasks.list: one page of tasks in plan order, or in the order the request named (`sort`).
 */
export type List = Head & {
  kind: "tasks.list";
  rev: Rev;
  digest: Digest;
  total: number;
  offset: number;
  limit: number;
  items: TaskEntry[];
  /**
   * Absent on the last page.
   */
  next_offset?: number;
  /**
   * Only with the parameter `group_by` `area` (capability `list_query`): every matching task (not only this page) by area, in the order of the area names, with its count and its effort in days (`with_effort` of them have one).
   */
  groups?: {
    area: string;
    count: number;
    days: number;
    with_effort: number;
  }[];
  incomplete: string[];
};
/**
 * tasks.order: the ids of the open tasks in the order the request named (`sort`; "default" is the plan's order), all in one document.
 */
export type Order = Head & {
  kind: "tasks.order";
  digest: Digest;
  sort:
    | "default"
    | "prio-effort"
    | "severity"
    | "frecency"
    | "roi"
    | "due"
    | "created-desc"
    | "created-asc"
    | "updated-desc"
    | "updated-asc"
    | "remind"
    | "title";
  total: number;
  ids: string[];
  incomplete: string[];
};
/**
 * tasks.lists: the named lists of the engine, read only: the built-in ones, the ones saved with the editor and the ones of the configuration (the later source wins by name), by name. `notes` tell what had to be left out (a rejected definition, a shadowed list, a state file that cannot be read), in the engine's words and without a path of this machine.
 */
export type NamedLists = Head & {
  kind: "tasks.lists";
  digest: Digest;
  lists: NamedList[];
  notes: string[];
};
/**
 * tasks.bodies: the text of many tasks, a page at a time, for a reader that searches it. Its `rev` is that of the snapshot of the same vault.
 */
export type Bodies = Head & {
  kind: "tasks.bodies";
  rev: Rev;
  digest: Digest;
  total: number;
  offset: number;
  limit: number;
  items: {
    id: string;
    etag: Etag;
    /**
     * The file after the frontmatter, untrusted text.
     */
    body: string;
    body_truncated: boolean;
  }[];
  /**
   * Absent on the last page; where to go on when a page ended early (it holds as many bytes as a page may).
   */
  next_offset?: number;
  incomplete: string[];
};
/**
 * tasks.meeting_bodies (capability `meeting_bodies`): the text of the meeting files, a page at a time by id, for a reader that searches it. A computed occurrence of a series has no file and is none of them; the engine reads no transcript, it names the file. The `rev` is over all meetings.
 */
export type MeetingBodies = Head & {
  kind: "tasks.meeting_bodies";
  rev: Rev;
  digest: Digest;
  total: number;
  offset: number;
  limit: number;
  items: {
    id: string;
    etag: Etag;
    title: string;
    date?: Date;
    /**
     * The file below the vault.
     */
    file: string;
    /**
     * The meeting is a folder: its transcript is below it.
     */
    folder?: true;
    /**
     * The transcript as `tasks.meetings` names it: an address, or a file below `assets/transcripts/` of the meeting folder.
     */
    transcript?: string;
    /**
     * The file after the frontmatter, untrusted text.
     */
    body: string;
    body_truncated: boolean;
  }[];
  /**
   * Absent on the last page; where to go on when a page ended early (it holds as many bytes as a page may).
   */
  next_offset?: number;
  incomplete: string[];
};
/**
 * tasks.estimate: the figures of an estimate for some open tasks, also as they would be with other efforts and values (`assume`; nothing is written). The same figures as `estimate` in the snapshot, with the range of the sizes.
 */
export type Estimate = Head & {
  kind: "tasks.estimate";
  rev: Rev;
  digest: Digest;
  tasks: number;
  days: number;
  /**
   * The sum with every size at its low and at its high end: without it the sum looks more exact than it is.
   */
  range: {
    low: number;
    high: number;
  };
  n_with_effort: number;
  n_without_effort: number;
  value: number;
  n_with_value: number;
  n_without_value: number;
  roi?: number;
  quick_wins: string[];
  unestimated: string[];
  /**
   * How many of the tasks were taken with assumed values.
   */
  assumed: number;
  incomplete: string[];
};
/**
 * tasks.planfor: the tasks one task needs before it can start (`needs`) or the tasks that wait for it (`unlocks`), with the hard edges between them, in the order of their distance from the task. The same tasks as `plan --for`.
 */
export type PlanFor = Head & {
  kind: "tasks.planfor";
  rev: Rev;
  digest: Digest;
  id: string;
  direction: "needs" | "unlocks";
  /**
   * All the tasks in the graph; `nodes` holds at most 500 of them.
   */
  total: number;
  truncated: boolean;
  nodes: {
    id: string;
    title: string;
    status: string;
    state?: string;
    stage?: number;
    /**
     * Steps from the task itself (0).
     */
    distance: number;
    on_critical_path?: true;
  }[];
  edges: {
    /**
     * The task that has to be finished first.
     */
    from: string;
    /**
     * The task that waits.
     */
    to: string;
    kind: "blocked_by" | "gate";
  }[];
  /**
   * The cycles whose members are all among `nodes`.
   */
  cycles: string[][];
  incomplete: string[];
};
/**
 * tasks.plan_compare (capability `plan_compare`): the open plans side by side, one row each in the order of the vault (`ids` narrows it to some). The figures are the engine's; a page that compares plans only sorts and draws them. The finished tasks lie outside the revision, as in `tasks.finished`.
 */
export type PlanCompare = Head & {
  kind: "tasks.plan_compare";
  rev: Rev;
  digest: Digest;
  today: Date;
  weeks: number;
  plans: PlanCompareRow[];
  incomplete: string[];
};
/**
 * tasks.plan_history (capability `plan_history`): how one plan grew, open or finished. The members are those of today; a task that left the plan is in no point. Lies outside the revision, as `tasks.activity` does.
 */
export type PlanHistory = Head & {
  kind: "tasks.plan_history";
  digest: Digest;
  id: string;
  title: string;
  finished: boolean;
  /**
   * A calendar day, YYYY-MM-DD.
   */
  start: string;
  /**
   * A calendar day, YYYY-MM-DD.
   */
  closed?: string;
  /**
   * What the day a task joined on is read from: the first commit in which its file names the plan (one that is not committed joined today), or the `created` of the file.
   */
  basis: "git" | "created";
  /**
   * `basis: created` only: why there is no history to read.
   */
  unavailable?: "no_git" | "no_repository" | "shallow" | "git_failed";
  /**
   * Finished tasks whose file names no day: in `total` of the points, never in `done`.
   */
  undated: number;
  /**
   * Oldest first: `start`, every day on which a figure changed, and the last day (today, or `closed`). Between two points nothing changed.
   *
   * @minItems 1
   */
  points: [PlanHistoryPoint, ...PlanHistoryPoint[]];
  incomplete: string[];
};
/**
 * tasks.check: the rule check of the vault (`tasks check`), with `stale: refs` also the open tasks that name a file which changed after the task was updated. It reads every task file: a client runs it as a job.
 */
export type Check = Head & {
  kind: "tasks.check";
  rev: Rev;
  digest: Digest;
  /**
   * No finding of severity error.
   */
  ok: boolean;
  errors: number;
  warnings: number;
  /**
   * Areas checked.
   */
  areas: number;
  /**
   * Task files read, open and finished.
   */
  tasks: number;
  stale?: "refs";
  /**
   * All the findings; `findings` holds at most 1000 of them.
   */
  total: number;
  truncated: boolean;
  findings: {
    /**
     * A stable rule code, e.g. `unknown-status`.
     */
    code: string;
    severity: "error" | "warn";
    area: string;
    /**
     * The task the finding is about, when there is one.
     */
    id?: string;
    /**
     * The `etag` of that task as the document's `rev` has it (capability `check_etag`). Only on a finding about an open task; absent for a finding without a task or about a finished one.
     */
    etag?: string;
    /**
     * Relative to the vault.
     */
    file: string;
    /**
     * The engine's words; untrusted text.
     */
    message: string;
  }[];
  /**
   * What could not be checked (git missing, a budget used up).
   */
  notes: string[];
  incomplete: string[];
};
/**
 * tasks.task: one task with its body and steps.
 */
export type TaskDocument = Head & {
  kind: "tasks.task";
  rev: Rev;
  digest: Digest;
  task: TaskEntry;
  /**
   * The file after the frontmatter, untrusted text.
   */
  body: string;
  body_truncated: boolean;
  /**
   * Capability task_finished: the call named finished, and this is the finished task of the id, read from its area's Backlog/ (no readiness, no rounds).
   */
  finished?: true;
  steps: {
    n: number;
    text: string;
    ticked: boolean;
    dropped: boolean;
  }[];
  /**
   * The questions of the `## Offene Fragen` / `## Open questions` section, in the order written; empty without the section. A question is answered when exactly one option is ticked; `answer` writes it.
   */
  questions?: {
    n: number;
    /**
     * `q1`; absent for a question written without one (the first `answer` gives it one). `answer` takes the key.
     */
    key?: string;
    title: string;
    text: string;
    answered: boolean;
    options: {
      n: number;
      text: string;
      recommended: boolean;
      chosen: boolean;
    }[];
  }[];
  /**
   * Only for a routine (`task.repeat`; capability `rounds`): its finished rounds, newest first, at most 100. A round is a task file below `<area>/Backlog/` that carries `repeat` and shares the routine's slug without the due date a round adds. `done` is the date in its file name (absent without one). The rounds lie outside the revision, as in `tasks.finished`.
   */
  rounds?: {
    id: string;
    done?: Date;
    due?: Date;
    status?: Status;
    done_in?: string;
    commits?: string[];
  }[];
  /**
   * Present (true) when the routine has more finished rounds than `rounds` holds.
   */
  rounds_truncated?: true;
  /**
   * Capability `task_assets`: the task file is in its folder form (`<slug>/<slug>.md`) and these are the other files of that folder, relative to it (`assets/boards/sketch.ink.json`), sorted; at most 100. Absent for a plain file.
   */
  assets?: string[];
  /**
   * Present (true) when the folder holds more than the 100 `assets` listed.
   */
  assets_truncated?: true;
};
/**
 * tasks.agent_answer (capability agent_answer): the answer of an agent's job (kind review-done or prepare-decision) taken apart for one task by the rules of :Tasks agent, as the sections a caller writes with set_section after a yes. Nothing is written. The texts are untrusted.
 */
export type AgentAnswer = Head & {
  kind: "tasks.agent_answer";
  digest: Digest;
  answer_kind: "review-done" | "prepare-decision";
  /**
   * In the order to write them: the heading (one line, '## ' and a word) and the text below it, trimmed.
   *
   * @minItems 1
   * @maxItems 2
   */
  sections:
    | [
        {
          heading: string;
          text: string;
        }
      ]
    | [
        {
          heading: string;
          text: string;
        },
        {
          heading: string;
          text: string;
        }
      ];
  /**
   * review-done: the follow-up task the review proposes (create it only after a yes of its own).
   */
  follow_up?: {
    title: string;
    summary?: string;
  };
  /**
   * prepare-decision: whether the open questions are among the sections (only when the task has none of its own).
   */
  questions_added?: boolean;
};
/**
 * tasks.next: what to start, with the reason; or why there is nothing.
 */
export type Next = Head & {
  kind: "tasks.next";
  digest: Digest;
  task?: TaskBrief;
  alternatives: TaskBrief[];
  /**
   * Ready tasks an AI session could take, apart from yours.
   */
  cdx: TaskBrief[];
  freed: string[];
  ready: {
    area: number;
    vault: number;
  };
  open: {
    area: number;
    vault: number;
  };
  /**
   * Ready tasks left out because their `start` day has not come yet; absent when none.
   */
  later?: number;
  /**
   * Ready tasks left out because somebody else has claimed them (capability `claims`); absent when none.
   */
  claimed?: number;
  /**
   * Ready tasks left out because they are of a category the request named in `not_category` (capability `next_not_category`); absent when none.
   */
  left_out?: number;
  /**
   * Ready tasks left out because they recommend another model than the `model` of the request (capability `task_model`); absent when none.
   */
  left_out_model?: number;
  /**
   * The machine the request asked for (its id in the user's file about their machines). Only with `machine` in the request; capability `next_machine`.
   */
  machine?: {
    id: string;
    label: string;
  };
  /**
   * How many open tasks the machine is not offered, per reason, in the order the reasons are asked. Only with `machine`.
   */
  omitted?: {
    reason: OmitReason;
    count: number;
  }[];
  /**
   * The same tasks one by one. Only with `why`. It names tasks of private areas: for this machine, not to be sent.
   */
  omitted_tasks?: {
    id: string;
    reason: OmitReason;
  }[];
  /**
   * How many of the offered tasks name no system they need (`needs-windows`, `needs-linux`, `needs-macos`). Only with `machine`.
   */
  no_system?: number;
  /**
   * What looks wrong in the file about the machines, like a pattern that matches no area; absent when nothing does.
   */
  machine_notes?: string[];
  /**
   * Present when there is no task to start: which kind of nothing it is. `all_done` is only said when nothing is open at all.
   */
  empty?: {
    kind: "all_done" | "nothing_startable" | "only_cdx";
    waiting: number;
    for_me: number;
    blocked_status: number;
    parked: number;
    /**
     * Of the parked tasks: how many wait for each `waits_for` key. Left out when none of them names one.
     */
    waits_for?: {
      [k: string]: number;
    };
    unlisted: number;
    unreadable: number;
  };
  incomplete: string[];
};
/**
 * Why a machine is not offered an open task: the first that holds. `excluded` is what the request itself left out.
 */
export type OmitReason =
  | "private_area"
  | "area"
  | "workstation_only"
  | "not_on_workstation"
  | "system"
  | "actor"
  | "parked"
  | "blocked"
  | "decision"
  | "claimed"
  | "doing"
  | "later"
  | "effort"
  | "effort_unknown"
  | "model"
  | "excluded";
/**
 * tasks.work_order: the open tasks of an area in the order to work through them, and apart what cannot be started. Computed, stored nowhere; a place set by hand is the `order` of a task (`reorder`). Capability `work_order`.
 */
export type WorkOrder = Head & {
  kind: "tasks.work_order";
  digest: Digest;
  /**
   * The area or area group of the request.
   */
  area: string;
  /**
   * `default`: priority, the place set by hand, due date, value per effort, effort. `quick`: value per effort, effort, priority.
   */
  variant: "default" | "quick";
  /**
   * The plan whose tasks (and what they wait for) go first, when the request named one.
   */
  first_plan?: string;
  /**
   * Only the entries of this actor, when the request named one; `held` stays whole.
   */
  actor?: "cdx" | "me" | "pair" | "none";
  /**
   * In working order: no task before one it waits for or should come after.
   */
  entries: {
    id: string;
    /**
     * The figures that decided, who it is for and who has claimed it, in one line.
     */
    why: string;
    /**
     * Who it is for; absent when the task does not say.
     */
    actor?: "cdx" | "me" | "pair";
    /**
     * Who holds a valid claim on it.
     */
    claimed_by?: string;
    /**
     * The priority that decided: its own or, with `prio_behind`, that of a task that waits for it (capability `work_order_fields`, like the fields below).
     */
    prio?: number;
    /**
     * `prio` is that of a task that waits for it.
     */
    prio_behind?: true;
    /**
     * Placed by hand (`order`), and the variant counts it.
     */
    placed?: true;
    effort?: string;
    value?: number;
    due?: string;
    /**
     * Its status is `doing` and nobody holds a claim.
     */
    in_work?: true;
  }[];
  /**
   * What cannot be started, by id.
   */
  held: {
    id: string;
    /**
     * `external`: waits for a task outside the area; `start`: its day has not come; `blocked`: waits for another held task.
     */
    code: "cycle" | "parked" | "decision" | "unknown_status" | "unknown_blocker" | "external" | "start" | "blocked";
    why: string;
    /**
     * With `unknown_blocker`, `external` and `blocked`: the ids it waits for.
     */
    waits_for?: string[];
    /**
     * With `start`: the day it may start (capability `work_order_fields`).
     */
    start?: string;
  }[];
  incomplete: string[];
};
/**
 * tasks.claims_refresh: how fresh the claims of other machines are, after asking `origin` for them when nobody did within the last minute. Only fetches, never pushes. Capability `claims_refresh`.
 */
export type ClaimsRefresh = Head & {
  kind: "tasks.claims_refresh";
  digest: Digest;
  /**
   * Does the vault share its claims (`claims.json`)? When not, nothing was asked and the fields below are absent; when it does, `reached` and `claims_rev` are there.
   */
  shared: boolean;
  /**
   * Why a `claims.json` that is there does not count.
   */
  problem?: string;
  /**
   * `origin` answered when it was last asked. False: what is known is from `as_of`.
   */
  reached?: boolean;
  /**
   * When `origin` last answered; absent when it never did.
   */
  as_of?: string;
  /**
   * The seconds since `as_of`.
   */
  age?: number;
  /**
   * A digest of the claims `origin` held then: another one means the claims of the tasks may have changed, whoever asked.
   */
  claims_rev?: string;
};
/**
 * tasks.areas: the areas of the vault with their open counts.
 */
export type Areas = Head & {
  kind: "tasks.areas";
  /**
   * The area groups in force with their members; left out when the vault has none.
   */
  area_groups?: AreaGroup[];
  digest: Digest;
  areas: Area[];
};
/**
 * tasks.release_state: where the release of every plan and project that names one stands (capability `release_state`), one item per target `<repo>@<target>`.
 */
export type ReleaseState = Head & {
  kind: "tasks.release_state";
  digest: Digest;
  items: {
    id: string;
    kind: "plan" | "project";
    area: string;
    title: string;
    finished: boolean;
    /**
     * A finished one: the day it was finished.
     */
    since?: string;
    repo: string;
    want: string;
    /**
     * `tagged`: the tag exists; `due`: finished and the tag is missing; `open`: not finished; `unchecked`: the tags of the repository could not be read (no checkout).
     */
    state: "tagged" | "due" | "open" | "unchecked";
    /**
     * `tagged`: the tag that fulfils the target.
     */
    tag?: string;
    /**
     * The tag to make: a stage on the newest release tag of the checkout, or the exact tag.
     */
    suggest?: string;
  }[];
};
/**
 * tasks.finished: the finished tasks of the Backlogs, newest first, one page, and what ALL that match add up to. Asked with `since` and `until` (days, both included) it covers the tasks `done` ran for in that window; the area is the one the file is in now.
 */
export type Finished = Head & {
  kind: "tasks.finished";
  digest: Digest;
  total: number;
  offset: number;
  limit: number;
  items: FinishedItem[];
  /**
   * Absent on the last page.
   */
  next_offset?: number;
  /**
   * Finished files (of the area asked for) without a `YYYY-MM-DD_` in the name (with another `window` than `done`: without a valid day in that field of the frontmatter): they are in the figures only when no window is asked for.
   */
  undated: number;
  stats: FinishedStats;
  incomplete: string[];
};
/**
 * The machines the task was worked on, oldest first. Absent when nobody wrote it. Capability `machines`.
 *
 * @minItems 1
 * @maxItems 20
 */
export type MachineNames2 =
  | [MachineName]
  | [MachineName, MachineName]
  | [MachineName, MachineName, MachineName]
  | [MachineName, MachineName, MachineName, MachineName]
  | [MachineName, MachineName, MachineName, MachineName, MachineName]
  | [MachineName, MachineName, MachineName, MachineName, MachineName, MachineName]
  | [MachineName, MachineName, MachineName, MachineName, MachineName, MachineName, MachineName]
  | [MachineName, MachineName, MachineName, MachineName, MachineName, MachineName, MachineName, MachineName]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ];
/**
 * The machines its commits were checked on, from the run history of testing.nvim where the engine reads it; absent without one. Capability `checked_on`.
 *
 * @minItems 1
 * @maxItems 20
 */
export type MachineNames3 =
  | [MachineName]
  | [MachineName, MachineName]
  | [MachineName, MachineName, MachineName]
  | [MachineName, MachineName, MachineName, MachineName]
  | [MachineName, MachineName, MachineName, MachineName, MachineName]
  | [MachineName, MachineName, MachineName, MachineName, MachineName, MachineName]
  | [MachineName, MachineName, MachineName, MachineName, MachineName, MachineName, MachineName]
  | [MachineName, MachineName, MachineName, MachineName, MachineName, MachineName, MachineName, MachineName]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ]
  | [
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName,
      MachineName
    ];
/**
 * tasks.history (capability `history`): the figures of the overview over time, one point per day or week of the window `since`..`until` (both included), oldest first. The levels come from the series the engine writes down below `_Telemetry/history/` of the vault (a row per day and area whose figures changed; `first` and `last` are the first and last day that has a row of the areas asked for, absent without a series). The series lies outside the revision, as the finished tasks do.
 */
export type History = Head & {
  kind: "tasks.history";
  digest: Digest;
  since: Date;
  until: Date;
  resolution: "day" | "week";
  /**
   * The area or area group asked for; absent for the whole vault.
   */
  area?: string;
  first?: Date;
  last?: Date;
  /**
   * @maxItems 800
   */
  points: HistoryPoint[];
  /**
   * What was reached on a day of the window, oldest first (capability `history_events`).
   */
  events?: HistoryEvent[];
  /**
   * What was skipped: a line of the series that is no row (`<file>:<line>: <why>`, relative to the vault), a folder that could not be read.
   */
  incomplete: string[];
};
/**
 * tasks.activity (capability `activity`): what happened per day or week of the window `since`..`until` (both included; default: the 90 days up to today; at most 800 rows), oldest first, and the sum (`total`): tasks created and finished, the balance, the effort of both and the lead time. It comes from the files alone (no series, no git), so a reader fetches it once and plays it back. `undated` counts the Backlog files without a day in their name: in no row. Lies outside the revision, as `tasks.finished` does.
 */
export type Activity = Head & {
  kind: "tasks.activity";
  digest: Digest;
  since: Date;
  until: Date;
  by: "day" | "week" | "session";
  /**
   * The area or area group asked for; absent for the whole vault.
   */
  area?: string;
  /**
   * `by: session` only: the longest pause inside a session, in minutes.
   */
  gap?: number;
  /**
   * `by: session` only (capability `activity_sessions`), oldest first; `rows` is empty then.
   */
  sessions?: ActivitySession[];
  /**
   * `by: session` or `commits: true` only: the history was longer than what is read; the oldest commits are missing.
   */
  truncated?: boolean;
  /**
   * `by: session` or `commits: true` only: why there is no history to read.
   */
  unavailable?: "no_git" | "no_repository" | "git_failed";
  /**
   * @maxItems 800
   */
  rows: ActivityRow[];
  total: ActivityRow;
  undated: number;
  /**
   * What was skipped: a folder or a file that could not be read; the rest is still the answer.
   */
  incomplete: string[];
};
/**
 * tasks.machines: what each machine did in the window `since`..`until` (both included; default: the 90 days up to today; at most 800 days) and works on now. A machine is listed as soon as a finished task or a valid claim names it, so the names are all there is to choose from. Names only, never an address. Capability `machines`.
 */
export type Machines = Head & {
  kind: "tasks.machines";
  digest: Digest;
  since: Date;
  until: Date;
  /**
   * The area or area group of the request; it narrows all of the document.
   */
  area?: string;
  /**
   * Tasks finished in the window, each once: less than the sum of the machines when a task was worked on several.
   */
  total: number;
  /**
   * The vault shares its claims (`claims.json`). False: only the claims of this clone are known, so no claim on another machine means nothing.
   */
  claims_shared: boolean;
  /**
   * Most `finished` first, then by name.
   */
  machines: MachineSum[];
  unknown: MachineSum1;
  /**
   * Finished tasks without a day in the file name: in no window.
   */
  undated: number;
  /**
   * Folders that could not be read.
   */
  incomplete: string[];
};
/**
 * tasks.links: where the areas hang together. A link is a `blocked_by` or `after` to an open task of another area, a ref that names another area (`lib.nvim@803de65`, `lib.nvim:anchor`; a path says nothing about the repo), or a plan whose open tasks lie in several areas. `pairs` groups the edges by the two areas (`a` sorts before `b`, the busiest pair first); `tasks` lists, for every open task that touches two or more areas, the areas it touches (its own and those of every link it is part of, in both directions). The edges of the pairs are cut at 2000 (`truncated`); `edge_count`, the counts and `tasks` cover all of them.
 */
export type Links = Head & {
  kind: "tasks.links";
  rev: Rev;
  digest: Digest;
  edge_count: number;
  truncated: boolean;
  pairs: {
    a: string;
    b: string;
    count: number;
    kinds: {
      [k: string]: number;
    };
    edges: LinkEdge[];
  }[];
  tasks: {
    id: string;
    /**
     * @minItems 2
     */
    areas: [string, string, ...string[]];
  }[];
  incomplete: string[];
};
/**
 * tasks.groupings: the fields the open tasks can be grouped by, with the values each can have and how a reader writes it. `status`, `prio`, `actor`, `kind`, `effort` and `value` are the model's; `tags`, `plan`, `phase`, `touches` (the plans the open tasks play into: `multi`, a task stands in each group, one `set` writes the whole list; capability `touches`) and `project` (derived: the project of the task's plan, or its own) are the ones the open tasks name (at most 200, `truncated` says the rest); `area` is the areas of the vault; `state` and `cross` are derived (`cross`: `several` for a task `tasks.links` names among the tasks that touch two or more areas, else `one`). `mode` says which operation writes the field: `set` (a field of the file), `tags` (the list of tags: leaving one and taking another is one `set` of the whole list) or `move_area`; a field without `mode` is read only. The same `rev` as the snapshot of the same vault.
 */
export type Groupings = Head & {
  kind: "tasks.groupings";
  rev: Rev;
  digest: Digest;
  fields: {
    field:
      | "status"
      | "prio"
      | "actor"
      | "kind"
      | "effort"
      | "value"
      | "outcome"
      | "tags"
      | "plan"
      | "phase"
      | "project"
      | "touches"
      | "area"
      | "state"
      | "cross";
    values: string[];
    truncated: boolean;
    writable: boolean;
    value_type: "string" | "number";
    mode?: "set" | "tags" | "move_area";
    multi?: boolean;
  }[];
};
/**
 * tasks.views: the saved views of the vault (`<area>/ROADMAP/views/<slug>.md`), sorted by id. A file that cannot be read as a view is no view but a line of `problems`. The `rev` is that of the views, not of the tasks.
 */
export type Views = Head & {
  kind: "tasks.views";
  rev: Rev;
  digest: Digest;
  views: View[];
  problems: {
    id: string;
    file: string;
    message: string;
  }[];
};
export type GroupField =
  | "status"
  | "prio"
  | "actor"
  | "kind"
  | "effort"
  | "value"
  | "tags"
  | "plan"
  | "phase"
  | "touches"
  | "project"
  | "area"
  | "state"
  | "cross";
/**
 * tasks.waits: what the parked tasks wait for, of the vault or of one area (or area group). `keys` are the `waits_for` keys in use, the one with the most tasks first (then by name), each with its number of parked tasks and their areas. `parked` counts every parked task: the ones of `keys`, `without_reason` (parked by choice, no `waits_for`) and `invalid` (a `waits_for` that is no key, the `invalid-waits-for` finding). Same `rev` as the snapshot of the same state.
 */
export type Waits = Head & {
  kind: "tasks.waits";
  rev: Rev;
  digest: Digest;
  parked: number;
  without_reason: number;
  invalid: number;
  keys: {
    key: WaitsKey;
    count: number;
    areas: string[];
  }[];
  /**
   * Folders that could not be read: the answer may be incomplete.
   */
  incomplete: string[];
};
/**
 * What a parked task waits for from outside (`waits_for`): one word of the vault's own, lower-case letters, digits and `-`. `none` is no key (it is what a filter calls a parked task without one).
 */
export type WaitsKey = string;
/**
 * tasks.find: the tasks, open and finished, whose `refs` name one of the refs asked for (capability `find`), and with `code` (capability `code_places`) whose `code` holds a place one of the places asked for covers (the same node, a node below it, a function of it). Open tasks first, then by id.
 */
export type Find = Head & {
  kind: "tasks.find";
  matches: FindMatch[];
};
/**
 * tasks.intent: what tasks did with an intent `wkd-intent/1` (capability `intent`): `would_create` (a dry run), `created` (with `yes`), `exists` (a task holds the ref `testing-finding:<fp>` already: `matches`), `shown` or `not_found` (`tasks.show`). A refused intent is an error (`invalid_argument`, every problem in the message), nothing written.
 */
export type Intent = Head & {
  kind: "tasks.intent";
  action: "tasks.new" | "tasks.show";
  outcome: "would_create" | "created" | "exists" | "shown" | "not_found";
  id?: string;
  area?: string;
  title?: string;
  status?: string;
  location?: "open" | "done";
  matches?: FindMatch[];
};
/**
 * tasks.meetings: the meetings whose days touch the window `since`..`until`, the earliest first, one page. Capability `meetings`.
 */
export type Meetings = Head & {
  kind: "tasks.meetings";
  rev: Rev;
  digest: Digest;
  since: Date;
  until: Date;
  area?: string;
  task?: string;
  total: number;
  offset: number;
  limit: number;
  next_offset?: number;
  /**
   * Meetings that match but have no valid date: in no window.
   */
  undated: number;
  items: MeetingEntry[];
  incomplete: string[];
};
/**
 * tasks.meeting: one meeting with its body and the sections the engine reads. Capability `meeting`.
 */
export type MeetingDocument = Head & {
  kind: "tasks.meeting";
  rev: Rev;
  digest: Digest;
  meeting: MeetingEntry;
  /**
   * The file after the frontmatter, untrusted text.
   */
  body: string;
  body_truncated: boolean;
  agenda: {
    n: number;
    text: string;
    ticked: boolean;
  }[];
  participants: {
    n: number;
    name: string;
    email?: string;
    role?: string;
    /**
     * Ticked in `## Teilnehmer`.
     */
    present: boolean;
    /**
     * The id of the contact the participant is (capability `participant_contacts`): the name links to it (`[Rick](<area>/rick)`) or exactly one contact holds the address (case does not matter). Derived when the meeting is read, never written into a file. Absent: the line stays text.
     */
    contact?: string;
    /**
     * Several contacts hold the address and the name links to none of them: their ids, sorted. The participant is not resolved (`contact` is absent); nothing is guessed.
     *
     * @minItems 2
     */
    contact_candidates?: [string, string, ...string[]];
  }[];
  documents: {
    n: number;
    text: string;
    kind: "web" | "asset" | "path" | "text";
    /**
     * The address, or the path below the meeting folder; a path of a machine is never named.
     */
    href?: string;
  }[];
  followups: {
    n: number;
    text: string;
    ticked: boolean;
    /**
     * The task made of the line (`-> <id>`).
     */
    task?: string;
  }[];
  /**
   * The text of `## Zusammenfassung` / `## Recap` without comments (capability `meeting_call_files`): the summary of the call, pasted or taken from a file; absent when the section is empty or missing. Written with `set_section` (heading `## Zusammenfassung` or `## Recap`).
   */
  recap?: string;
  /**
   * What the agenda could take from the tasks of the meeting (capability `meeting_agenda_proposals`): each open task it names (its title), then each open question of that task (`<question> (<task title>)`), in the order of `tasks:`; a finished task proposes nothing, a text the agenda already has is left out. Nothing is written: the front end lets the person choose and writes the chosen texts with `add_steps` (section `agenda`).
   *
   * @maxItems 50
   */
  agenda_proposals?: {
    /**
     * The line the agenda would get.
     */
    text: string;
    /**
     * The task the proposal comes from.
     */
    task: string;
    kind: "task" | "question";
    /**
     * A question: its key (`q1`), when it has one.
     */
    key?: string;
  }[];
};
/**
 * tasks.meetingparse: one line of the quick capture read into a proposal of a meeting (capability `meeting_parse`). Nothing is written and no file is read: the front end shows the proposal in its form and sends `meeting_new` only when the person says so. `fields` are the keys `meeting_new` takes, as far as the line names them; `date` is always there (`assumed` holds `date` when the line named no day: today). `problems` are words that looked like a field but are none (`!soon`, `#nothing`); they are not in the title.
 */
export type MeetingParse = Head & {
  kind: "tasks.meetingparse";
  /**
   * The words that are no field, in their order; may be empty.
   */
  title: string;
  fields: {
    date: Date;
    time?: string;
    end?: string;
    /**
     * As written: `90m`, `2h`, `1h30m`.
     */
    duration?: string;
    location?: string;
    /**
     * An http or https address, untrusted text.
     */
    online?: string;
    tasks?: string[];
    /**
     * @maxItems 5
     */
    notify?:
      | []
      | [string]
      | [string, string]
      | [string, string, string]
      | [string, string, string, string]
      | [string, string, string, string, string];
  };
  /**
   * The service of `fields.online`, as a meeting entry tells it; absent without an address.
   */
  online_service?: "teams" | "zoom" | "meet" | "webex" | "jitsi" | "link";
  /**
   * The line names no time (or says `ganztägig`).
   */
  all_day: boolean;
  assumed: "date"[];
  problems: string[];
};
/**
 * tasks.contacts: the contacts of the vault (or of an area, a tag, an organisation), by name, one page. Capability `contacts`.
 */
export type Contacts = Head & {
  kind: "tasks.contacts";
  rev: Rev;
  digest: Digest;
  area?: string;
  tag?: string;
  org?: string;
  total: number;
  offset: number;
  limit: number;
  next_offset?: number;
  items: ContactEntry[];
  incomplete: string[];
};
/**
 * tasks.contact: one contact with its text and its notes (`## Notizen` / `## Notes`). Capability `contacts`.
 */
export type ContactDocument = Head & {
  kind: "tasks.contact";
  rev: Rev;
  digest: Digest;
  contact: ContactEntry;
  /**
   * The file after the frontmatter, untrusted text.
   */
  body: string;
  body_truncated: boolean;
  /**
   * The text of the notes section, trimmed; empty when there is none.
   */
  notes: string;
  /**
   * The meetings whose participant lines name this contact (capability `participant_contacts`), the latest first: derived when the contact is read, never written. A participant whose address several contacts hold is in no one's history.
   */
  history?: {
    id: string;
    title: string;
    status?: "planned" | "done" | "cancelled";
    date?: Date;
    starts_at?: string;
    /**
     * The `n` of the participant line.
     */
    participant: number;
    role?: string;
    present: boolean;
  }[];
  /**
   * More meetings than the list holds.
   */
  history_truncated?: true;
};
/**
 * tasks.chapters: the video and sound files below `assets/` of a task, plan, project, path, meeting, contact or checklist entry, each with its chapters from `<name>.chapters.vtt` (WebVTT) beside it. Capability `chapters`.
 */
export type ChaptersDocument = Head & {
  kind: "tasks.chapters";
  rev: Rev;
  digest: Digest;
  id: string;
  /**
   * At most 100, by name.
   */
  recordings: {
    /**
     * The recording, relative to the folder of its file.
     */
    asset: string;
    /**
     * Its chapters file, there or not. Two recordings that differ only in their ending share one.
     */
    file: string;
    /**
     * The version of a file: `sha256:` and 16 hex digits of the hash of its bytes.
     */
    etag?: string;
    /**
     * By start, at most 500.
     */
    chapters: Chapter[];
    /**
     * What the file holds and the chapters do not say as written: a write of the chapters loses it and has no inverse.
     */
    problems: {
      code: "bad-header" | "bad-cue" | "order" | "overlap" | "too-many";
      line: number;
    }[];
  }[];
  /**
   * There are more than 100 recordings.
   */
  recordings_truncated?: true;
};
/**
 * tasks.contacts_export: the valid contacts of the vault (or of an area or group, a tag, an organisation) as one vCard or CSV text, by id, as `tasks contacts export` writes it: a CSV cell that starts like a spreadsheet formula gets a leading `'` unless `raw`. The text holds the mail addresses and numbers of third parties: a reader saves it for the person and never logs it. Capability `contacts_export`.
 */
export type ContactsExport = Head & {
  kind: "tasks.contacts_export";
  rev: Rev;
  digest: Digest;
  format: "vcf" | "csv";
  area?: string;
  tag?: string;
  org?: string;
  /**
   * The contacts in the text.
   */
  count: number;
  /**
   * The ids of the contacts in scope (area, tag, organisation) left out of the text because they are not valid (a broken mail, number or zone), by id; never a mail address or a number. Capability `contacts_export_skipped`.
   */
  skipped?: string[];
  /**
   * The whole file: vCard 3.0 or 4.0, or CSV with a header row; lines end in CRLF, a CSV with `bom` starts with the byte order mark.
   */
  text: string;
  incomplete: string[];
};
/**
 * tasks.time_entries: the calendar entries that are no meetings of a window of days, by day, the day-long first, then by beginning, then area; with the sums per day and type (`sums`) and over the window (`totals`, by type). A day file with a line the engine cannot read keeps the entries it could read and names the line in `problems`. Capability `time_entries`.
 */
export type TimeEntries = Head & {
  kind: "tasks.time_entries";
  rev: Rev;
  digest: Digest;
  since: Date;
  until: Date;
  area?: string;
  type?: TimeType;
  tag?: string;
  source?: string;
  /**
   * The read was of the private study time (`<area>/STUDY/`, param `calendar`; capability `time_study`), which is no work time: no type of `time_types` counts as work time or lowers the target here, and `gaps` is empty. Absent for the work time.
   */
  calendar?: "study";
  /**
   * The types this engine knows, in its order.
   */
  types: string[];
  /**
   * The types with their category and labels, in the order of `types`: a reader shows these names and copies nothing.
   */
  time_types: TimeTypeInfo[];
  /**
   * The categories of the types: `work_time`, `break`, `absence`, then those of the vault (capability `time_custom_types`).
   */
  time_categories: TimeCategoryInfo[];
  /**
   * The reasons of an absence this engine knows.
   */
  reasons: string[];
  items: TimeEntryItem[];
  /**
   * The window holds more entries than one read lists (5000); `sums` and `totals` still count them all. Ask for a smaller window.
   */
  truncated?: true;
  sums: TimeSum[];
  totals: TimeSum[];
  /**
   * The stretches between two timed entries of a date that no entry covers, by date and beginning (capability `time_gaps`; an older engine gives none): over every entry of the window and area, whatever `type`, `tag` and `source` leave out of `items`. None before the first entry of a date, after its last, or after the beginning of an open one.
   */
  gaps?: TimeGap[];
  problems: {
    id: string;
    file: string;
    code: string;
    msg: string;
  }[];
  incomplete: string[];
};
/**
 * The type of a calendar entry that is no meeting: `work` (proof of work time), `meeting`, `customer_call`, `internal_call`, `online_meeting`, `training` (further training), `online_training` and `administrative` (all seven count as work time), `break` (short break, counts as work time), `lunch_break` (does not), `away` (away from the work at hand), `absence` (with a `reason`; the older form), `pto`, `vacation`, `paid_absence` (these three lower the target), `unpaid` (does not), `travel`, `note`. A vault may have types of its own (`time-types.json`, capability `time_custom_types`): `time_types` of the document lists every type that is known. A day file may hold another word (written by a newer engine): it is listed as it is, counts neither as work time nor against the target, and a reader shows it as unknown. New words may be added.
 */
export type TimeType = string;
/**
 * tasks.time_stats: the figures of the calendar entries that are no meetings of a window of days (at most 400): the sums per day, ISO week, month and year by type (`days`, `weeks`, `months`, `years`: the series for a heatmap and a trend), per tag (`tags`, the entries without a tag in the last row, which has no `tag`; an entry with two tags counts in both), per ISO weekday (`weekdays`, 1 Monday .. 7 Sunday) and per quarter hour of the day (`quarters`, 96 slots, `first`/`last`: the days whose first `work` begins or whose last `work` ends there). The times are the wall times of the day files as written; `zones` names the zones the window's days give. A day file with a line the engine cannot read counts with the entries it could read and is named in `problems`. Capability `time_stats`.
 */
export type TimeStats = Head & {
  kind: "tasks.time_stats";
  rev: Rev;
  digest: Digest;
  since: Date;
  until: Date;
  area?: string;
  /**
   * The types this engine knows, in its order (the order of every `by_type`).
   */
  types: string[];
  /**
   * The types with their category and labels, in the order of `types`: a reader shows these names and copies nothing.
   */
  time_types: TimeTypeInfo[];
  /**
   * The categories of the types: `work_time`, `break`, `absence`, then those of the vault (capability `time_custom_types`).
   */
  time_categories: TimeCategoryInfo[];
  reasons: string[];
  zones: string[];
  /**
   * An open entry of today counts in the figures, with its minutes up to now: they grow until it has its end (capability `time_open_entries`).
   */
  open?: true;
  /**
   * An entry with an open beginning is in the window: its length is not known and missing in the minutes (capability `time_open_start`).
   */
  open_start?: true;
  totals: TimeStatsSum[];
  /**
   * The totals per category, in the order of `time_categories`.
   */
  by_category?: TimeStatsCategorySum[];
  days: TimeStatsPeriod[];
  weeks: TimeStatsPeriod[];
  months: TimeStatsPeriod[];
  years: TimeStatsPeriod[];
  tags: {
    tag?: string;
    minutes: number;
    days: number;
    count: number;
    by_type: TimeStatsSum[];
  }[];
  /**
   * More than 500 tags: the ones with the fewest minutes are left out (the row without a tag stays).
   */
  tags_truncated?: true;
  /**
   * The time per project over the window (capability `time_projects`): an entry without a project is in no row, most minutes first.
   */
  projects: TimeProjectRow[];
  /**
   * The time per case kind and flow over the window (capability `time_cases`): an entry without a `case_kind` is in no row.
   */
  cases: TimeCaseRow[];
  weekdays: {
    weekday: number;
    /**
     * The days of this weekday in the window.
     */
    dates: number;
    /**
     * Of them, the days with a `work` entry.
     */
    worked: number;
    work: number;
    by_type: TimeStatsSum[];
  }[];
  quarters: {
    slot: number;
    start: string;
    first: number;
    last: number;
    by_type: TimeStatsSum[];
  }[];
  problems: {
    id: string;
    file: string;
    code: string;
    msg: string;
  }[];
  incomplete: string[];
};
/**
 * tasks.time_by_path: the recorded time per learning path over a window of days (at most 400) and per point of it, from the work time and from the private study time apart, and their sum. Only entries that name a path (`path`, capability `time_path`) are in it, whatever their type: the calendar an entry stands in decides between `work` and `study`. The hours noted by hand at the points (`{done_h=N}`) are not in it, `tasks.path` has them. Capability `time_by_path`.
 */
export type TimeByPath = Head & {
  kind: "tasks.time_by_path";
  rev: Rev;
  digest: Digest;
  since: Date;
  until: Date;
  /**
   * The area (or group) of the day files read; the paths may be of any area.
   */
  area?: string;
  totals: TimeByPathTotals;
  /**
   * Most minutes first, then most days, then by id.
   */
  paths: TimeByPathRow[];
  /**
   * More than 500 paths: the ones with the least time are left out (`totals` counts them).
   */
  truncated?: true;
  problems: {
    id: string;
    file: string;
    code: string;
    msg: string;
  }[];
  incomplete: string[];
};
/**
 * tasks.time_type_list: the types and categories of the calendar entries of the vault, built in and its own, and what its file `time-types.json` says itself, to change it with `time_type_set`, `time_type_remove`, `time_category_set` and `time_category_remove` (capability `time_types_edit`). Capability `time_type_list`.
 */
export type TimeTypes = Head & {
  kind: "tasks.time_type_list";
  rev: Rev;
  digest: Digest;
  /**
   * The version of a file: `sha256:` and 16 hex digits of the hash of its bytes.
   */
  etag?: string;
  time_types: TimeTypeInfo[];
  time_categories: TimeCategoryInfo[];
  own?: TimeTypesOwn;
  /**
   * The entries of the file that were left out, and why.
   */
  notes: string[];
  /**
   * Why the file cannot be used at all (then only the built-in ones are listed).
   */
  incomplete: string[];
};
/**
 * tasks.decisions: the decisions of the vault or of an area, newest first. Capability `decisions`.
 */
export type Decisions = Head & {
  kind: "tasks.decisions";
  rev: Rev;
  digest: Digest;
  area?: string;
  since?: string;
  open_only?: true;
  items: Decision[];
  /**
   * Unanswered decisions of the areas asked, whatever the filters.
   */
  open_count: number;
  open_by_area: {
    [k: string]: number;
  };
  /**
   * Files of a decisions folder that are no decision.
   */
  incomplete: string[];
};
/**
 * tasks.reports: the reports and reference works of the vault or of an area, by area, newest first. Capability `reports`.
 */
export type Reports = Head & {
  kind: "tasks.reports";
  rev: Rev;
  digest: Digest;
  area?: string;
  /**
   * The `kind` asked for.
   */
  report_kind?: "report" | "reference";
  items: ReportEntry[];
  /**
   * Folders that lead out of the vault (not read).
   */
  incomplete: string[];
};
/**
 * tasks.report: one report or reference work with its text and the table of its references. Capability `reports`.
 */
export type ReportDocument = Head & {
  kind: "tasks.report";
  rev: Rev;
  digest: Digest;
  report: ReportEntry;
  /**
   * The whole file (LF), untrusted Markdown.
   */
  text: string;
  text_truncated: boolean;
  /**
   * @maxItems 2000
   */
  refs: ReportRef[];
  refs_truncated?: true;
};
/**
 * tasks.report_named_by: the reports, reference works and open tasks whose text names one document (`id`), by its id or by a link to its file: the documents newest first, then the open tasks by id. Finished tasks are only in it when asked for (`finished`, capability `report_named_by_finished`): behind the open ones, newest `done` day first, with `status` `done` and that day as `date`. Capability `report_named_by`.
 */
export type ReportNamedByDocument = Head & {
  kind: "tasks.report_named_by";
  rev: Rev;
  digest: Digest;
  id: string;
  /**
   * @maxItems 500
   */
  items: ReportNamedByItem[];
  /**
   * How many there are, also those beyond the 500 listed.
   */
  total: number;
  /**
   * Folders that could not be read.
   */
  incomplete: string[];
};
/**
 * tasks.rule: one rule of the rules-vault (setting `reports.rules_vault`, else `$RULES_VAULT`) by its id, with its text. An id that is not there, that two rulesets have, or no rules-vault at all is `not_found`. Capability `rule`.
 */
export type RuleDocument = Head & {
  kind: "tasks.rule";
  rev: Rev;
  digest: Digest;
  rule: RuleEntry;
  /**
   * The Markdown below the frontmatter (LF), untrusted.
   */
  text: string;
  text_truncated: boolean;
};
/**
 * tasks.code_places: the places in code an open task names (`code:`), each resolved: its repo, the state of the docmap map of that repo, its address on GitHub. Capability `code_places`.
 */
export type CodePlacesDocument = Head & {
  kind: "tasks.code_places";
  rev: Rev;
  digest: Digest;
  id: string;
  /**
   * @maxItems 50
   */
  places: CodePlaceResolved[];
};
/**
 * tasks.checklists: the checklists of the vault (`_list-<slug>/`), by title, with how many entries each holds and how many are open. Capability `checklists`; written with `checklist_new`, `checklist_set`, `checklist_delete`.
 */
export type Checklists = Head & {
  kind: "tasks.checklists";
  rev: Rev;
  digest: Digest;
  items: {
    id: string;
    title: string;
    created: string;
    /**
     * `class:` of the list's `list.md` as written (also empty or a word the engine does not know; `check` warns), `internal` when the key is missing. Always there (capability `checklist_class`): a front end reads a missing field as an engine too old to tell and keeps the list closed. Never written by the engine.
     */
    class: string;
    total: number;
    open: number;
    etag: Etag;
  }[];
};
/**
 * tasks.checklist: the entries of one checklist in the list's own order (the favorites first, capability `entry_favorite`; in each part those without a `rank` first, newest first, then those with one, the lowest first; capability `entry_order`) that the filter lets through (`since`, `until`: the day made; `tag`; `q`: every word in the title, text or tags; `state`), one page. `tags` counts the tags of the whole list. Capability `checklists`; entries are written with `entry_add`, `entry_set`, `entry_delete`, `entry_move`, `entry_relist`, `entry_promote`, attachments with `attach` and `board_save`.
 */
export type ChecklistDocument = Head & {
  kind: "tasks.checklist";
  rev: Rev;
  digest: Digest;
  list: {
    id: string;
    title: string;
    created: string;
    /**
     * As in `tasks.checklists`: `class:` of `list.md` as written, `internal` when the key is missing; always there (capability `checklist_class`).
     */
    class: string;
    etag: Etag;
  };
  since?: Date;
  until?: Date;
  tag?: string;
  q?: string;
  state: "open" | "done" | "all";
  total: number;
  matching: number;
  offset: number;
  limit: number;
  next_offset?: number;
  tags: {
    tag: string;
    count: number;
  }[];
  items: ChecklistEntry[];
  incomplete: string[];
};
/**
 * tasks.paths: the open learning paths of the vault or of an area (with `include_done` the finished ones too, `stage: done`, after them), each with its progress; no tree (that is tasks.path). Capability `paths`.
 */
export type Paths = Head & {
  kind: "tasks.paths";
  rev: Rev;
  digest: Digest;
  items: PathEntry[];
  incomplete: string[];
  /**
   * The circles of requirements among the open paths and projects (those `check` reports as `requires-cycle`), each starting at its smallest id. Only when a path or project names a requirement. Capability `requires`.
   */
  requires_cycles?: [string, ...string[]][];
  /**
   * With `include_done`: the finished projects a requirement names, so that an arrow of a map ends in a box. Only when a path or project names a requirement. Capability `requires`.
   */
  done_projects?: {
    id: string;
    area: string;
    title: string;
  }[];
};
/**
 * A stage of the scale of the competences, 0 (unknown) to 8 (mastermind), in halves (3.5: the evidence for 4 begun).
 */
export type CompetenceLevel = number;
/**
 * tasks.path: one learning path with its body and its tree as a flat list in document order. Capability `path`.
 */
export type PathDocument = Head & {
  kind: "tasks.path";
  rev: Rev;
  digest: Digest;
  path: PathEntry;
  /**
   * The file after the frontmatter, untrusted text.
   */
  body: string;
  body_truncated: boolean;
  nodes: PathNode[];
  progress: PathProgress;
  /**
   * The questions of `## Selbstcheck` and how many there should be. Capability `path_questions`.
   */
  self_check?: {
    /**
     * One line each, as written (untrusted), in file order.
     */
    questions: string[];
    min: number;
    max: number;
  };
  xp?: PathXp3;
  /**
   * The lines of `## Level` in file order, the line of the whole path last; only when the file has the section. Capability `xp`.
   */
  levels?: PathLevel[];
  /**
   * The sessions of `## Zeitplan`: the points with planned hours that are a root or one level below, in file order, each with its hours, its result (the text after `Nachweis:`, `Aufgabe:` or `Ergebnis:` of its first such child) and its state (`partial`: some of its leaves closed). Only when the path has `hours`. Capability `path_hours`.
   */
  schedule?: (PathHours & {
    index: number;
    key?: string;
    /**
     * As written (untrusted).
     */
    label: string;
    result?: string;
    state: "open" | "partial" | "done";
    /**
     * Its leaves closed (learned, seen, dropped).
     */
    closed: number;
    total: number;
  })[];
  /**
   * The problems of `## Level` (`level-...` codes); with `levels`. Capability `xp`.
   */
  level_problems?: {
    code: string;
    line: number;
    message: string;
  }[];
  tree_problems: {
    code: string;
    line: number;
    key?: string;
    message: string;
  }[];
};
/**
 * tasks.task_tree: the learning tree of an open task, the section `## Lernpunkte` of its file, as a flat list in document order (the points of tasks.path). `etag` is the version of the task file, the `if_match` of `node_set`, `promote` and `unpromote` with this task as the container. A task without the section has `has_tree: false` and no points. Capability `task_tree`.
 */
export type TaskTree = Head & {
  kind: "tasks.task_tree";
  rev: Rev;
  digest: Digest;
  /**
   * The task, `<area>/<slug>`.
   */
  id: string;
  /**
   * The title of the task (untrusted).
   */
  title: string;
  etag: Etag;
  /**
   * The file has a `## Lernpunkte` section.
   */
  has_tree: boolean;
  nodes: PathNode[];
  progress: PathProgress;
  xp?: PathXp4;
  tree_problems: {
    code: string;
    line: number;
    key?: string;
    message: string;
  }[];
};
/**
 * tasks.learn_next: for every running learning path (stage `doing`, or `idle` with its project's `status: doing`) the first `n` points (default 3) that may be learned now, in document order: open (not blocked), not optional, on the machine when one is asked for. Only paths with such a point; `doing` before `idle`, then the most recently active first (the last day the series of the learning figures saw a change, else `updated`), then by id. Capability `learn_next`.
 */
export type LearnNext = Head & {
  kind: "tasks.learn_next";
  rev: Rev;
  digest: Digest;
  /**
   * The machine asked for; absent: every machine.
   */
  machine?: "private" | "workstation" | "wsl";
  items: {
    path: string;
    area: string;
    title: string;
    icon?: Icon;
    project?: string;
    stage: "doing" | "idle";
    /**
     * The version of a file: `sha256:` and 16 hex digits of the hash of its bytes.
     */
    etag?: string;
    /**
     * @minItems 1
     */
    points: [LearnPoint, ...LearnPoint[]];
  }[];
  incomplete: string[];
};
/**
 * tasks.learn_questions: the questions of `## Selbstcheck` of the learning paths one by one, finished paths included, with what was answered so far: those due on `today` (with `all` every question), the longest due first, then what comes later, the ones without an answer last. `paths` counts per path that has questions. Capability `learn_questions`.
 */
export type LearnQuestions = Head & {
  kind: "tasks.learn_questions";
  rev: Rev;
  digest: Digest;
  today: Date;
  /**
   * @maxItems 1000
   */
  items: {
    path: string;
    area: string;
    title: string;
    /**
     * The path is finished (from a Backlog).
     */
    path_done?: true;
    /**
     * Its place in the section now.
     */
    index: number;
    /**
     * What the author wrote below the question, indented (Markdown, untrusted), at most 4096 bytes: shown only after the person has answered.
     */
    answer?: string;
    /**
     * Names the question by its text, whatever its number: what `question_answer` takes.
     */
    key: string;
    /**
     * The question, one line (Markdown, untrusted).
     */
    text: string;
    /**
     * `new`: never answered, and so never due.
     */
    state: "due" | "later" | "new";
    /**
     * A calendar day, YYYY-MM-DD.
     */
    answered?: string;
    /**
     * Whether it was known then.
     */
    known?: boolean;
    /**
     * Known so many times in a row, each time when it was due (known before its day counts for nothing).
     */
    streak: number;
    /**
     * A calendar day, YYYY-MM-DD.
     */
    due?: string;
  }[];
  total: number;
  truncated: boolean;
  paths: {
    path: string;
    area: string;
    title: string;
    path_done?: true;
    total: number;
    due: number;
    new: number;
    /**
     * A calendar day, YYYY-MM-DD.
     */
    next_due?: string;
  }[];
  incomplete: string[];
};
/**
 * tasks.learn_notes: the points of all learning paths that carry a note (`> ` lines), a link or an image, narrowed to a `kind` and a search text (`query`: a part of the label, the note or the link, without case), each with its path, stage and state; open paths by id, then with `include_done` the finished ones, each in document order. At most `limit` (default 200); `total` counts every hit. Capability `learn_notes`.
 */
export type LearnNotes = Head & {
  kind: "tasks.learn_notes";
  rev: Rev;
  digest: Digest;
  items: {
    path: string;
    area: string;
    title: string;
    /**
     * The path is finished (from a Backlog, `include_done`).
     */
    path_done?: true;
    /**
     * The version of a file: `sha256:` and 16 hex digits of the hash of its bytes.
     */
    etag?: string;
    index: number;
    key?: string;
    /**
     * As written (Markdown, untrusted).
     */
    label: string;
    stage_index: number;
    stage_label: string;
    /**
     * The state shown (`PathNode.derived`).
     */
    state: "open" | "learned" | "seen" | "dropped" | "blocked" | "partial";
    /**
     * The `> ` lines below the point, joined by newlines (Markdown, untrusted).
     */
    note?: string;
    link?: string;
    /**
     * A file below `assets/` of the path; a client draws it as an image only.
     */
    image?: string;
  }[];
  total: number;
  truncated: boolean;
  incomplete: string[];
};
/**
 * tasks.learn_evidence: the evidence of all learning paths: what a path delivers as a whole (`head`, the bullet `**Ergebnis-Artefakt:**` of its `## Ziel und Kompetenzstufe`, before its points) and the points whose label starts with `Nachweis:`, `Aufgabe:` or `Ergebnis:` (`Evidence:`, `Result:`), each with its path, the competences the path serves, its stage, state, link and the stage of the competence scale it proves (`{for=t4}`). Narrowed to the paths that serve `competence`, to areas and paths; with `include_done` the finished paths too. Open paths by id, then the finished ones, each in document order. Capability `learn_evidence`.
 */
export type LearnEvidence = Head & {
  kind: "tasks.learn_evidence";
  rev: Rev;
  digest: Digest;
  /**
   * The competence asked for.
   */
  competence?: string;
  items: ((
    | {
        head?: never;
        index: unknown;
        stage_index: unknown;
        stage_label: unknown;
      }
    | {
        head: unknown;
        index?: never;
        stage_index?: never;
        stage_label?: never;
      }
  ) & {
    /**
     * What the path delivers as a whole, from its head: no point, so without `index`, `key` and stage.
     */
    head?: true;
    path: string;
    area: string;
    title: string;
    /**
     * The path is finished (from a Backlog, `include_done`).
     */
    path_done?: true;
    /**
     * The competences the path serves (`competence:`).
     *
     * @minItems 1
     */
    competence?: [string, ...string[]];
    index?: number;
    key?: string;
    /**
     * As written (Markdown, untrusted), the word `Nachweis:` and the like included.
     */
    label: string;
    stage_index?: number;
    stage_label?: string;
    /**
     * The state shown (`PathNode.derived`): `learned` is evidence given.
     */
    state: "open" | "learned" | "seen" | "dropped" | "blocked" | "partial";
    /**
     * The first link of the label: where the evidence lies.
     */
    link?: string;
    /**
     * The stage it proves (`{for=t4}`): `t` theory or `p` practice.
     */
    for?: {
      axis: "t" | "p";
      level: CompetenceLevel;
    };
  })[];
  incomplete: string[];
};
/**
 * tasks.learn_history: what the series of the learning figures (`_Telemetry/history/learn-YYYY-MM.jsonl`, one row per day and path, written by `history_record`, `tasks history record` and `tasks index`) says over a window `since`..`until` in steps of a `day`, `week` (from Monday) or `month`. The series exists from the day it was introduced: a step before its first day (`first`) is absent, never 0; without any row there are no `points`, no `first`, no `streak`. A path's first row on the first day of the series is where it starts (nothing learned that day); a path that appears later counts from nothing. Capability `learn_history`.
 */
export type LearnHistory = Head & {
  kind: "tasks.learn_history";
  rev: Rev;
  digest: Digest;
  since: string;
  until: string;
  step: "day" | "week" | "month";
  /**
   * The first day of the series in the scope.
   */
  first?: string;
  /**
   * Learning days in a row (a day on which a point was learned or seen): `current` the run that ends on `until` or the day before (today not learned yet keeps it), `longest` the longest run since `first`, `last_day` the last learning day.
   */
  streak?: {
    current: number;
    longest: number;
    last_day?: string;
  };
  /**
   * One per step from the step of `first` on, `date` its first day: the sums over the paths, `days` the learning days of the step, `paths` the paths that changed in it (with the level reached at its end).
   */
  points: (LearnStepFigures & {
    date: string;
    days: number;
    paths: (LearnStepFigures & {
      id: string;
      level?: number;
    })[];
  })[];
  /**
   * Every path of the scope with a row, by id: its first row, the last day something changed (up to `until`), the level at `until`, the day each level was first reached (`ref` as `PathLevel.ref`) and each reward first granted, and once the series reaches four weeks back the pace of those weeks (`points` closed and `hours` done per week) and `forecast_weeks`: the weeks the open points (and open hours, `hours_min`/`hours_max`) of an open path take at that pace (absent at a pace of 0).
   */
  paths: {
    id: string;
    area: string;
    /**
     * The title of the path as it is now (open or finished); absent when it is gone.
     */
    title?: string;
    first: string;
    last_active?: string;
    level?: number;
    levels: {
      ref: string;
      reached_on: string;
    }[];
    rewards: {
      ref: string;
      given_on: string;
    }[];
    pace?: {
      points: number;
      hours: number;
    };
    forecast_weeks?: {
      points?: number;
      hours_min?: number;
      hours_max?: number;
    };
    /**
     * Whether `forecast_weeks`, counted from `until`, ends by the `due` of the path: `tight` when only the lower end of the hours does. Absent without a day or a forecast. Capability `path_due`.
     */
    due_outlook?: "in_time" | "tight" | "late";
  }[];
  /**
   * Lines and files of the series that were skipped, relative to the vault.
   */
  incomplete: string[];
};
/**
 * tasks.competences: the fields of knowledge of the vault (`<area>/ROADMAP/competences/<slug>.md`), each with its stage in theory (`t`) and practice (`p`; absent: not assessed, `?`), its targets in 12 and 24 months, the day it was assessed, its text (untrusted, cut at 16 KiB) and the open learning paths that name it (`competence:`), plus the scale (0..8 with the names of the stages) in the language of the vault. A broken file is still here (`valid: false`, `problems`). Capability `competences`.
 */
export type Competences = Head & {
  kind: "tasks.competences";
  rev: Rev;
  digest: Digest;
  /**
   * The language of the names of the scale: the vault's (`tasks-vault.json`), else German.
   */
  lang: "de" | "en";
  /**
   * @minItems 9
   * @maxItems 9
   */
  scale: [
    {
      level: number;
      name: string;
    },
    {
      level: number;
      name: string;
    },
    {
      level: number;
      name: string;
    },
    {
      level: number;
      name: string;
    },
    {
      level: number;
      name: string;
    },
    {
      level: number;
      name: string;
    },
    {
      level: number;
      name: string;
    },
    {
      level: number;
      name: string;
    },
    {
      level: number;
      name: string;
    }
  ];
  items: {
    id: string;
    area: string;
    slug: string;
    title: string;
    group?: string;
    t?: CompetenceLevel;
    p?: CompetenceLevel;
    target_12?: CompetenceTarget1;
    target_24?: CompetenceTarget1;
    assessed?: string;
    /**
     * The text after the frontmatter, trimmed (Markdown, untrusted): why, and the next evidence.
     */
    body: string;
    body_truncated?: true;
    /**
     * The open learning paths that name it, by id.
     */
    paths: string[];
    file: string;
    etag?: string;
    valid: boolean;
    problems: string[];
  }[];
  incomplete: string[];
};
/**
 * tasks.time_export_ics: one calendar of a window of days (the calendar entries of the work time, or the one `calendar` names) as one iCalendar text (capability `time_export_ics`), for another program to subscribe to: times and titles only, no note, person or place. `count` events written, `open` entries without an end left out, `floating` events whose zone the engine cannot compute (written without one). The same entries give the same `text`.
 */
export type TimeExportIcs = Head & {
  kind: "tasks.time_export_ics";
  rev: Rev;
  digest: Digest;
  from: Date;
  until: Date;
  area?: string;
  /**
   * Which calendar the text is (param `calendar`, capability `time_export_calendars`): the private study time, the meetings or the open tasks with a date. Absent for the work time. A text never holds two of them.
   */
  calendar?: "study" | "meetings" | "tasks";
  /**
   * `busy`: every title is replaced by one word and no category is written.
   */
  titles: "full" | "busy";
  count: number;
  open: number;
  floating: number;
  /**
   * Timed events of no named zone, written as the wall time of the machine of the engine.
   */
  local_zone: number;
  /**
   * More than 5000 entries: only the first are written.
   */
  truncated: boolean;
  /**
   * The iCalendar file, lines ending in CRLF and folded at 75 octets.
   */
  text: string;
  problems: {
    id: string;
    file: string;
    code: string;
    msg: string;
  }[];
  incomplete: string[];
};
/**
 * tasks.time_ics: the events of an iCalendar text as calendar entries (capability `time_read_ics`), for an overlay of another program's calendar. Nothing is written and no file of the vault is read. With `from` and `until` (the params `from` and `to`) only the days of the window are listed and a repeating event is read in it.
 */
export type TimeIcs = Head & {
  kind: "tasks.time_ics";
  from?: Date;
  until?: Date;
  blocks: TimeBlocks;
  report: TimeIcsReport;
};
/**
 * A type the engine knows for this vault, built in or of its `time-types.json` (`time_types` lists them; see `TimeType`): the only ones `time_add`, `time_set` and an import take (an undo puts another word back, capability `time_restore`). A word pattern since capability `time_custom_types`: which words are known is for the engine to say, not for the schema.
 */
export type TimeKnownType = string;
/**
 * tasks.milestones: the milestones of the vault or of an area (`<area>/ROADMAP/milestones/`), each with its progress over its members. Capability `milestones`.
 */
export type Milestones = Head & {
  kind: "tasks.milestones";
  rev: Rev;
  digest: Digest;
  items: MilestoneEntry[];
  incomplete: string[];
};
/**
 * tasks.milestone: one milestone with its body, its members (kind, state, what each counts), the lines of its `## Verlauf` and the members that are in it twice. Capability `milestone`.
 */
export type MilestoneDocument = Head & {
  kind: "tasks.milestone";
  rev: Rev;
  digest: Digest;
  milestone: MilestoneEntry;
  /**
   * The file after the frontmatter, untrusted text.
   */
  body: string;
  body_truncated: boolean;
  /**
   * The members in the order of `includes`.
   */
  members: {
    id: string;
    /**
     * What the id names: a member (`task`, `plan`, `project`, `path`, `meeting`) or a fault (`milestone`: another milestone; `unknown`: nothing; `foreign`: an id of another vault; `bad`: no `<area>/<slug>`).
     */
    kind: "task" | "plan" | "project" | "path" | "meeting" | "milestone" | "unknown" | "foreign" | "bad";
    /**
     * Only for a member: finished or not.
     */
    state?: "open" | "done";
    title?: string;
    /**
     * What it counts as done (a plan or project: its finished tasks).
     */
    done: number;
    /**
     * What it counts in all (a plan or project: its tasks, at least one; a fault: 0).
     */
    total: number;
  }[];
  /**
   * The lines of `## Verlauf` (`YYYY-MM-DD reached`, `YYYY-MM-DD opened again: ...`), without the dash.
   */
  history: string[];
  /**
   * Members that are in it twice: `id` is already part of `via`, a plan or project it names too.
   */
  overlaps: {
    id: string;
    via: string;
  }[];
};
/**
 * tasks.donepreview: what finishing a task would do, with nothing written, and the `confirm` token that `done` needs for exactly this version of the file.
 */
export type DonePreview = Head & {
  kind: "tasks.donepreview";
  digest: Digest;
  id: string;
  /**
   * The task is finished already: nothing to confirm.
   */
  already?: true;
  area?: string;
  bucket?: "FEATURES" | "TASKS";
  from?: string;
  to: string;
  resumed?: boolean;
  steps_ticked?: number;
  outcome?: Outcome;
  /**
   * Why it ended so (required by the engine for `seen` and `not-applicable`). Capability `outcome`.
   */
  outcome_reason?: string;
  point?: Point;
  readme?: {
    state: "missing" | "updated" | "unchanged";
    row?: string;
  };
  plan?: string;
  /**
   * The plan this finish closes: the task is its last open member.
   */
  closes_plan?: string;
  /**
   * The learning paths of the plan this finish closes: they stay open (capability `path_plan`; only when there are some).
   *
   * @minItems 1
   */
  paths_open?: [string, ...string[]];
  /**
   * The project this finish closes after that: no other plan (a parked one does not count) and no task of its own is open (capability `projects`).
   */
  closes_project?: string;
  /**
   * The task is the last round of a ladder (`repeat: 1w,4w,12w`): the finish starts no next round (capability `repeat_steps`; only when true).
   */
  ends_routine?: true;
  /**
   * Present when the task is a routine (`repeat`): the due date of the round the finish starts.
   */
  next_round?: {
    due: Date;
  };
  /**
   * The routines that wait with their first round for this task, or for the learning point it was promoted from (`repeat_after`), sorted by id: `done` starts them (`routines_started` in its result), and an inverse does not take that back, so a reader that finishes without asking asks when the list is not empty. One that waits for a point starts only when that point counts as finished then. Capability `done_preview_routines`; empty when none waits.
   */
  starts_routines?: {
    id: string;
    after: string;
  }[];
  /**
   * Open tasks that wait on nothing but this one.
   */
  freed?: string[];
  etag?: Etag;
  confirm?: string;
};
/**
 * tasks.result: the answer to a request of `tasks-ops/1`, one entry per operation. `ok` is true only when every operation was.
 */
export type Result = Head & {
  kind: "tasks.result";
  digest: Digest;
  client_op_id?: string;
  dry_run: boolean;
  ok: boolean;
  results: ResultEntry[];
};
/**
 * Why something failed, in a word that is stable. A reader treats a word it does not know as `internal`.
 */
export type ErrorCode =
  | "invalid_argument"
  | "not_found"
  | "conflict"
  | "exists"
  | "forbidden"
  | "locked"
  | "lock_stuck"
  | "unsupported_schema"
  | "payload_too_large"
  | "rollback_incomplete"
  | "io"
  | "internal";
/**
 * tasks.error: what went wrong, in a code that is stable. `message` carries no path of the machine.
 */
export type Error = Head & {
  kind: "tasks.error";
  code: ErrorCode;
  message: string;
  retryable: boolean;
  details?: {};
};

/**
 * What every document starts with.
 */
export interface Head {
  schema: 1;
  plugin: "tasks.nvim";
  kind: string;
  generated_at: string;
  vault: {
    id: string;
  };
  engine: {
    version: string;
    git: string;
    nvim: string;
  };
  rev?: Rev;
  digest?: Digest;
}
/**
 * Acceptance lines by word of a list (a kind, a category or a scope).
 */
export interface ScaffoldRows {
  [k: string]: {
    id: string;
    de: string;
    en: string;
  }[];
}
export interface StatusCounts {
  [k: string]: number;
}
export interface Area {
  name: string;
  open: number;
  by_status: StatusCounts;
}
/**
 * An area group (`<vault>/area-groups.json`, in Neovim also `setup({ area_groups })`): a filter name that stands for several areas. The methods `list`, `order`, `next` and `finished` take a group name for `area` too (`check` takes one area); a write target never is one. Only groups in force are listed (an area of the same name wins).
 */
export interface AreaGroup {
  name: string;
  /**
   * The areas of the vault the group stands for, sorted.
   */
  members: string[];
  open: number;
  by_status: StatusCounts;
  desc?: string;
}
/**
 * What an item stands for (`icon:`; capability `icon`): an emoji (one grapheme cluster), an image below `assets/` of the item's folder, or a word of `hello.enums.icon_word`. Absent when the item has none.
 */
export interface Icon {
  kind: "emoji" | "asset" | "word";
  value: string;
}
/**
 * One task. A broken task is still here (`valid: false`, `problems`); a field that is missing is unknown, never 0 (no `effort` means no `effort_days` and no `roi`).
 */
export interface TaskEntry {
  /**
   * The meetings that name the task (`tasks:` of a meeting file), the earliest first, at most 20. Only when there are some. Additive; capability `meetings`.
   *
   * @maxItems 20
   */
  meetings?:
    | []
    | [string]
    | [string, string]
    | [string, string, string]
    | [string, string, string, string]
    | [string, string, string, string, string]
    | [string, string, string, string, string, string]
    | [string, string, string, string, string, string, string]
    | [string, string, string, string, string, string, string, string]
    | [string, string, string, string, string, string, string, string, string]
    | [string, string, string, string, string, string, string, string, string, string]
    | [string, string, string, string, string, string, string, string, string, string, string]
    | [string, string, string, string, string, string, string, string, string, string, string, string]
    | [string, string, string, string, string, string, string, string, string, string, string, string, string]
    | [string, string, string, string, string, string, string, string, string, string, string, string, string, string]
    | [
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string
      ]
    | [
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string
      ]
    | [
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string
      ]
    | [
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string
      ]
    | [
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string
      ]
    | [
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string,
        string
      ];
  /**
   * The task has more meetings than `meetings` names.
   */
  meetings_truncated?: true;
  /**
   * A calendar day, YYYY-MM-DD.
   */
  done?: string;
  ci?: Ci;
  outcome?: Outcome;
  /**
   * Why it ended so (required by the engine for `seen` and `not-applicable`). Capability `outcome`.
   */
  outcome_reason?: string;
  /**
   * `model:` of the file, absent when it has none. Capability `task_model`.
   */
  model?: string;
  worked_on?: MachineNames;
  /**
   * A machine by name (the host name or a chosen one), never an address. Two names that differ in case only are one machine. Capability `machines`.
   */
  finished_on?: string;
  checked_on?: MachineNames1;
  point?: Point;
  /**
   * The XP of a learning task, as written; its learning point counts them after the outcome. Capability `xp`.
   */
  xp?: number;
  id: string;
  area: string;
  slug: string;
  title: string;
  status?: Status;
  kind?: Kind;
  prio?: number;
  /**
   * A tie-breaker inside a stage; a fraction slots a task in between.
   */
  order?: number;
  effort?: Effort;
  effort_days?: number;
  value?: number;
  /**
   * Value per effort day (never less than a quarter of a day), rounded to two places.
   */
  roi?: number;
  actor?: Actor;
  /**
   * True when `actor` is what the file says, absent when it was derived.
   */
  actor_written?: boolean;
  severity?: Severity;
  /**
   * What the task waits for from outside, as its file says; meant for a `parked` task (the engine drops it when the status leaves `parked`). Absent for a task that names none, and for a value that is no key (the `invalid-waits-for` problem).
   */
  waits_for?: string;
  created?: Date;
  updated?: Date;
  /**
   * A calendar day, YYYY-MM-DD.
   */
  remind?: string;
  /**
   * The local time of day (HH:MM) the reminder of the `remind` day is sent; only beside `remind`. Without it the reminder goes with the notice of the day. Additive.
   */
  remind_at?: string;
  /**
   * The e-mail addresses the reminder of the `remind` day is sent to (only valid ones, only beside `remind`). Additive.
   *
   * @maxItems 10
   */
  remind_to?:
    | []
    | [string]
    | [string, string]
    | [string, string, string]
    | [string, string, string, string]
    | [string, string, string, string, string]
    | [string, string, string, string, string, string]
    | [string, string, string, string, string, string, string]
    | [string, string, string, string, string, string, string, string]
    | [string, string, string, string, string, string, string, string, string]
    | [string, string, string, string, string, string, string, string, string, string];
  /**
   * A calendar day, YYYY-MM-DD.
   */
  due?: string;
  /**
   * A calendar day, YYYY-MM-DD.
   */
  start?: string;
  /**
   * A calendar day, YYYY-MM-DD.
   */
  started?: string;
  /**
   * Somebody works on the task (optional; capability `claims`): who, since when, until when (UTC). `expired` is the engine's judgement when the document was made; a reader that keeps it compares `until` with its own clock. An expired claim counts as free. With capability `claim_place` also where, on which machine and from which chat, each only when the claim says it.
   */
  claim?: {
    by: string;
    since: string;
    until: string;
    expired: boolean;
    /**
     * The machine the claim was made on (optional; capability `claim_place`).
     */
    host?: string;
    /**
     * The role of that machine, from `NVIM_MACHINE_ROLE` (optional; capability `claim_place`).
     */
    role?: "workstation" | "private";
    /**
     * Where the work happens (optional; capability `claim_place`): the repository, the linked worktree and the branch, names only, never a path; or `text`, said by hand.
     */
    where?: {
      repo?: string;
      worktree?: string;
      branch?: string;
      text?: string;
    };
    /**
     * The Claude chat that works on the task (optional; capability `claim_place`); absent: a person, or a claim that does not say.
     */
    session?: {
      id: string;
      title?: string;
    };
    /**
     * The machine that runs the work when it is not `host` (optional; capability `claim_place`).
     */
    on?: string;
    /**
     * The address of `host`, only when the claim asked for it (optional; capability `claim_place`).
     */
    ip?: string;
  };
  /**
   * A routine (optional): every N days, weeks, months or years (`8w`). Finishing the task starts the next round. Capability `repeat`. With capability `repeat_steps` also a ladder of 2 to 12 intervals (`1w,4w,12w`): each round takes the next interval, the last round ends the routine.
   */
  repeat?: string;
  /**
   * A ladder (`repeat: 1w,4w,12w`): the round the open task is, 1-based; absent: 1 (capability `repeat_steps`).
   */
  repeat_step?: number;
  /**
   * A routine that starts when something is finished (capability `repeat_steps`): a task or learning path id (`<area>/<slug>`) or a point of a path (`<area>/<slug>#<key>`). While it has no `due` it waits; the finish writes due = that day + the first interval.
   */
  repeat_after?: string;
  /**
   * Where the next round counts from: the day the round was finished (`done`, the default) or the due date of the finished round (`due`, a fixed rhythm).
   */
  repeat_from?: "done" | "due";
  plan?: string;
  /**
   * The project the task belongs to directly, instead of a plan (capability `projects`).
   */
  project?: string;
  phase?: string;
  /**
   * The other plans the task plays into (`touches:` of the file, capability `touches`): plan ids, each once. Never a membership: the task does not count in them, does not keep them open and does not wait on them. Only when the file names some.
   *
   * @minItems 1
   */
  touches?: [string, ...string[]];
  done_in?: string;
  commits?: string[];
  tags: string[];
  category: Category[];
  /**
   * What the task touches (optional, only when the task names a scope).
   */
  scope?: Scope[];
  blocked_by: string[];
  after: string[];
  /**
   * The open blockers (`blocked_by` hard, `after` soft) due after the task begins: after its `start`, else after its `due` (`against` says which). Only when there are some (capability `late_blockers`); a parked task has none.
   *
   * @minItems 1
   */
  late_blockers?: [
    {
      id: string;
      kind: "blocked_by" | "after";
      due: Date;
      against: "start" | "due";
    },
    ...{
      id: string;
      kind: "blocked_by" | "after";
      due: Date;
      against: "start" | "due";
    }[]
  ];
  /**
   * As written, but a path of the machine shows as `<external>/<name>`.
   */
  refs: string[];
  /**
   * Web addresses of the task (`http://` or `https://`), apart from `refs`. Only when the task lists any.
   */
  links?: string[];
  /**
   * Files in the folder of a sync service, `<service>:<path>` with `/` between the names; each device resolves them against its own folder. Only when the task names some. Capability `cloud_refs`.
   */
  cloud_refs?: string[];
  /**
   * Places in code the task is about (capability `code_places`), each `[<repo>:]<repo-relative path>[#<name>]`: the id of a docmap node and the declared name of a function in it, no line number. Without `<repo>` the repo of the task's area (the repo named like the area). `<repo>:` alone is the root of a repo. Only when the task names any; a place that breaks a rule is the task's `bad-code` problem and is left out.
   *
   * @maxItems 50
   */
  code?: string[];
  icon?: Icon;
  cover?: Cover;
  summary: string;
  folder: boolean;
  /**
   * Relative to the vault, with `/`.
   */
  file: string;
  valid: boolean;
  problems: Problem[];
  steps?: Steps;
  sheets?: Sheets;
  /**
   * How many questions of the `## Offene Fragen` section of the task are not answered; absent when none is open.
   */
  open_questions?: number;
  etag?: Etag;
  readiness?: Readiness;
  /**
   * `status|eff_prio`: inside one group `order` decides.
   */
  group?: string;
}
export interface Problem {
  code: string;
  msg: string;
}
/**
 * The steps of the optional `## Plan` section; a dropped one is not counted.
 */
export interface Steps {
  total: number;
  ticked: number;
  dropped: number;
}
/**
 * The test-sheet block testing.nvim writes into the task (`testing sheets report --tasks`), from its states line; absent without the block. `state` is the worst sheet (red, stale, never, inbox = green and waiting for a person's judgement, manual, green), `unknown` for a block without a states line. Nothing is run: it is what the last report wrote.
 */
export interface Sheets {
  state: "red" | "stale" | "never" | "inbox" | "manual" | "green" | "unknown";
  total: number;
  counts: {
    red: number;
    stale: number;
    never: number;
    inbox: number;
    manual: number;
    green: number;
  };
  /**
   * Why the state is `unknown`: the block has no states line (an older testing.nvim), no state this engine knows is in it (a newer testing.nvim), or its markers are broken (two blocks, a begin without its end; testing.nvim does not write such a body). Absent otherwise.
   */
  reason?: "no-states-line" | "no-known-state" | "broken-markers";
}
/**
 * Where a task stands in the plan, from `blocked_by` alone.
 */
export interface Readiness {
  state: "ready" | "decision" | "waiting" | "stuck" | "freed" | "parked" | "unknown";
  /**
   * Absent for a task in a cycle.
   */
  stage?: number;
  /**
   * Position in plan order, 1 is first.
   */
  rank: number;
  eff_prio?: number;
  leverage: number;
  open_blockers: string[];
  inversion?: {
    from?: number;
    to: number;
    because: string;
  };
  in_cycle?: true;
  same_file?: string[];
}
/**
 * A named list: a filter and an order under a name. `options` are the option words of the command line (`tasks list --effort=<=S --sort=roi`), a switch is present as `true` and absent when off; a list the engine rejects is not here but in `notes` of the document. `summary` is the one line the engine shows for it (its description, else the words).
 */
export interface NamedList {
  name: string;
  source: "builtin" | "saved" | "config";
  desc?: string;
  summary: string;
  options: {
    area?: string;
    sort?: string;
    status?: string;
    prio?: string;
    effort?: string;
    kind?: string;
    category?: string;
    severity?: string;
    waits_for?: string;
    value?: string;
    actor?: string;
    tag?: string;
    not_tag?: string;
    sheet?: string;
    claimed?: string;
    stale?: string;
    plan?: string;
    phase?: string;
    blocked?: true;
    reminders?: true;
    overdue?: true;
    unestimated?: true;
    missing?: string;
    stale_refs?: true;
    quick_win?: true;
    readiness?: "ready" | "waiting";
    group_by?: "area";
  };
}
/**
 * One open plan of tasks.plan_compare. `tasks`: its open and finished tasks, the open ones by readiness state. `effort`: open days (with the range of the sizes), finished days, open tasks without an effort. `path`: the critical path of the plan's open tasks alone (a blocker outside the plan takes no part). `weekly_done`: members finished in each of the last `weeks` weeks, oldest first (the last week ends `today`). `forecast_weeks`: weeks the open tasks would still take, `low` at the pace of the best of those weeks, `high` at their average; absent when nothing was finished in them or nothing is open. `phase_now`: the first stage of the plan's `phase_order` that still has an open task. `value`: over the open tasks, the sum of their `value`, the average of those that carry one (two decimals, absent when none does) and how many carry none; `prio`: the best (lowest) prio among them. `areas`: the plan's own area, then the other areas it names (a plan that names none is one of its own area). `target_due`: the `due` of the plan's `target` task while it is open, `due_in_days` from `today` (negative when it has passed), and `forecast_late`: `forecast_weeks.high` weeks from `today` end after that day (only with both a due day and a forecast).
 */
export interface PlanCompareRow {
  id: string;
  title: string;
  status?: string;
  project?: string;
  stages: number;
  phase_now?: string;
  tasks: {
    open: number;
    done: number;
    ready: number;
    decision: number;
    waiting: number;
    stuck: number;
    freed: number;
    parked: number;
  };
  progress: number;
  effort: {
    open_days: number;
    open_low: number;
    open_high: number;
    done_days: number;
    open_without: number;
  };
  path: {
    days: number;
    unknown_effort: number;
  };
  last_done?: Date;
  weekly_done: number[];
  forecast_weeks?: {
    low: number;
    high: number;
  };
  areas?: string[];
  value?: {
    sum: number;
    avg?: number;
    without: number;
  };
  prio?: number;
  target?: string;
  target_due?: Date;
  due_in_days?: number;
  forecast_late?: boolean;
}
/**
 * The end of a day: how many tasks the plan had and how many of them were finished. `done` never exceeds `total`, neither ever falls.
 */
export interface PlanHistoryPoint {
  day: Date;
  total: number;
  done: number;
}
export interface TaskBrief {
  id: string;
  title: string;
  status?: Status;
  prio?: number;
  effort?: string;
  reason?: "freed" | "area" | "vault";
}
/**
 * A finished task of `Backlog/`: what the engine knows without the plan (a finished task has no readiness). `done` is the day in the file's name; absent for a file without one.
 */
export interface FinishedItem {
  id: string;
  area: string;
  slug: string;
  title: string;
  done?: Date;
  /**
   * A calendar day, YYYY-MM-DD.
   */
  created?: string;
  /**
   * A calendar day, YYYY-MM-DD.
   */
  start?: string;
  /**
   * A calendar day, YYYY-MM-DD.
   */
  started?: string;
  /**
   * A calendar day, YYYY-MM-DD.
   */
  due?: string;
  /**
   * A calendar day, YYYY-MM-DD.
   */
  updated?: string;
  /**
   * A calendar day, YYYY-MM-DD.
   */
  remind?: string;
  /**
   * Who it is for, as an open task's `actor` (the written one, else derived); absent when nobody is. Capability `finished_dates`.
   */
  actor?: "cdx" | "me" | "pair";
  /**
   * The effective categories, as an open task's `category`; absent when there are none. Capability `finished_dates`.
   *
   * @minItems 1
   */
  category?: [Category, ...Category[]];
  /**
   * `severity:` of the file, absent when it has none. Capability `finished_dates`.
   */
  severity?: "low" | "medium" | "high" | "critical";
  kind?: Kind;
  prio?: number;
  effort?: Effort;
  effort_days?: number;
  value?: number;
  tags: string[];
  plan?: string;
  phase?: string;
  done_in?: string;
  commits?: string[];
  ci?: Ci;
  outcome?: Outcome;
  /**
   * Why it ended so (required by the engine for `seen` and `not-applicable`). Capability `outcome`.
   */
  outcome_reason?: string;
  /**
   * `model:` of the file, absent when it has none. Capability `task_model`.
   */
  model?: string;
  worked_on?: MachineNames2;
  /**
   * A machine by name (the host name or a chosen one), never an address. Two names that differ in case only are one machine. Capability `machines`.
   */
  finished_on?: string;
  checked_on?: MachineNames3;
  point?: Point;
  /**
   * The XP of a learning task, as written; its learning point counts them after the outcome. Capability `xp`.
   */
  xp?: number;
  file: string;
}
/**
 * What the finished tasks add up to, over ALL that match the window (not the page). A task that does not carry the field has a row without the key (missing means unknown). The rows of `by_month` and `by_week` are oldest first, the others the biggest first.
 */
export interface FinishedStats {
  /**
   * The sum of the efforts that are written down.
   */
  effort_days: number;
  /**
   * Tasks without an effort (not counted in `effort_days`).
   */
  without_effort: number;
  /**
   * Of the tasks that match, those whose `created` lies in the same window `since`..`until` too (made and finished in it); an open side of the window holds every day, so without a window it counts those with a `created`. Capability `finished_created`.
   */
  created_in_window?: number;
  by_area: {
    area: string;
    count: number;
    effort_days: number;
  }[];
  by_kind: {
    kind?: Kind;
    count: number;
    effort_days: number;
  }[];
  by_prio: {
    prio?: number;
    count: number;
    effort_days: number;
  }[];
  by_month: {
    month?: string;
    count: number;
    effort_days: number;
  }[];
  by_week: {
    /**
     * A calendar day, YYYY-MM-DD.
     */
    week?: string;
    count: number;
    effort_days: number;
  }[];
}
/**
 * One day (or one week, named by its Monday) of `tasks.history`. `done` and `created` are what the files say about the day and are always there. The level (`open` and the fields beside it) is the sum over the areas of the last row each of them has up to that day: absent before the first row (unknown, never 0), all of it or none. The figures by field (`by_kind` ... `by_severity`, capability `history_dimensions`) are there only when every row that is summed has them: a row of an older engine has none, and then the point has none (never zeros made up). `recorded` is false for a level that was carried over (no row of the areas asked for was written on that day).
 */
export interface HistoryPoint {
  day: Date;
  recorded: boolean;
  /**
   * Tasks finished on the day (the date in the name of the Backlog file); for a week their sum.
   */
  done: number;
  /**
   * Tasks, open or finished, whose `created` is the day; for a week their sum.
   */
  created: number;
  /**
   * Open tasks.
   */
  open?: number;
  by_status?: {
    [k: string]: number;
  };
  /**
   * By readiness, the figures of the plan head of the snapshot (`plan.summary`).
   */
  by_state?: {
    ready: number;
    decision: number;
    waiting: number;
    stuck: number;
    freed: number;
    parked: number;
  };
  /**
   * Open tasks by `kind`; one without the field counts under `none` (capability `history_dimensions`).
   */
  by_kind?: {
    [k: string]: number;
  };
  /**
   * Open tasks by `prio`.
   */
  by_prio?: {
    [k: string]: number;
  };
  /**
   * Open tasks by who does them (`actor`, derived as `model.actor` does: a decision or `needs-user` is `me`).
   */
  by_actor?: {
    [k: string]: number;
  };
  /**
   * Open tasks by the size of their `effort`; `days` is a written number of days.
   */
  by_effort?: {
    [k: string]: number;
  };
  /**
   * Open tasks by `value`.
   */
  by_value?: {
    [k: string]: number;
  };
  /**
   * Open tasks by `severity`.
   */
  by_severity?: {
    [k: string]: number;
  };
  /**
   * Open tasks that carry an effort.
   */
  with_effort?: number;
  /**
   * Open tasks that carry a value.
   */
  with_value?: number;
  /**
   * The sum of the written efforts of the open tasks.
   */
  effort_days?: number;
  /**
   * The sum of the written values of the open tasks.
   */
  value?: number;
}
/**
 * A plan or project that was finished, or a stage of a plan whose last open task was finished (capability `history_events`). The day comes from the date in the name of the Backlog file.
 */
export interface HistoryEvent {
  day: Date;
  kind: "plan_done" | "phase_done" | "project_done";
  /**
   * The plan or project; for `phase_done` the plan of the stage.
   */
  id: string;
  area: string;
  /**
   * `phase_done` only: the stage.
   */
  phase?: string;
  /**
   * The project of the plan, when it names one.
   */
  project?: string;
}
/**
 * A run of commits of the vault with at most `gap` minutes between two of them. It belongs to the day it began; one commit gives `start` equal to `end`.
 */
export interface ActivitySession {
  /**
   * `YYYY-MM-DDTHH:MM`, the clock of the machine of the engine.
   */
  start: string;
  end: string;
  commits: number;
  created: number;
  finished: number;
  /**
   * The tasks made in the session (capability `activity_session_ids`), as `<area>/<slug>` where the commit put the file: a task moved or renamed since then has another id now. Each once, so there may be fewer than `created` counts; a file whose name is no slug is counted and not named.
   *
   * @maxItems 200
   */
  created_ids?: string[];
  /**
   * The same for the tasks finished in the session.
   *
   * @maxItems 200
   */
  finished_ids?: string[];
  /**
   * One of the two lists was cut at 200; the counts were not.
   */
  ids_truncated?: true;
}
/**
 * One day, or one week from Monday to Sunday cut to the window, of `tasks.activity` (or the sum of the window, `total`). `created` counts the tasks, open or finished, whose `created` is a day of the row; `finished` the tasks whose Backlog file names a day of the row.
 */
export interface ActivityRow {
  start: Date;
  end: Date;
  created: number;
  finished: number;
  /**
   * The tasks every machine finished; only when the request named a `machine`, which then narrows `finished`, the effort and the lead time. `balance` and `ratio` are always those of all. Capability `machines`.
   */
  finished_all?: number;
  /**
   * finished minus created: positive when the backlog shrinks.
   */
  balance: number;
  /**
   * finished per created, to the hundredth; absent when nothing was created (no quotient of 0).
   */
  ratio?: number;
  /**
   * The sum of the written efforts of the finished tasks, in days.
   */
  effort_days_done: number;
  done_without_effort: number;
  /**
   * The sum of the written efforts of the created tasks, in days.
   */
  effort_days_new: number;
  new_without_effort: number;
  /**
   * The commits of the vault in the row, by the day of each commit on the clock of the machine of the engine (capability `activity_commits`): in every row and `total` with `commits: true`, in `total` with `by: session` (with the `commit_times` of the caller); absent otherwise and when there is no history to read.
   */
  commits?: number;
  /**
   * The lead time of the finished tasks, whole days from `created` to the day in the name of the Backlog file. `missing` counts the finished tasks without a `created` day or with one after that day (never estimated); `median` and `p90` (nearest rank) are absent when `count` is 0.
   */
  lead_days: {
    count: number;
    missing: number;
    median?: number;
    p90?: number;
  };
}
/**
 * What one machine did and does. A finished task counts for every machine of its `worked_on`; without any, for its `finished_on` (`by_finish`). Capability `machines`.
 */
export interface MachineSum {
  /**
   * A machine by name (the host name or a chosen one), never an address. Two names that differ in case only are one machine. Capability `machines`.
   */
  name?: string;
  /**
   * The machine that wrote the document.
   */
  here?: true;
  /**
   * Tasks finished in the window that count for it.
   */
  finished: number;
  /**
   * Of `finished`, the tasks known only by where they were finished: say "finished on", not "worked on".
   */
  by_finish: number;
  /**
   * Tasks of the window that were finished on it, whoever worked on them.
   */
  closed: number;
  /**
   * `finished` per day, oldest first; a day without a task is not listed.
   */
  days: {
    day: Date;
    count: number;
  }[];
  /**
   * `finished` per area, the largest first.
   */
  areas: {
    area: string;
    count: number;
  }[];
  /**
   * The last task that counts for it, of all days (a finish has a day and no hour).
   */
  last?: {
    id: string;
    title?: string;
    done: Date;
  };
  /**
   * The valid claims of open tasks it works on, the latest first.
   */
  claims: {
    id: string;
    title?: string;
    by: string;
    since: string;
    until: string;
    session_title?: string;
  }[];
}
/**
 * What one machine did and does. A finished task counts for every machine of its `worked_on`; without any, for its `finished_on` (`by_finish`). Capability `machines`.
 */
export interface MachineSum1 {
  /**
   * A machine by name (the host name or a chosen one), never an address. Two names that differ in case only are one machine. Capability `machines`.
   */
  name?: string;
  /**
   * The machine that wrote the document.
   */
  here?: true;
  /**
   * Tasks finished in the window that count for it.
   */
  finished: number;
  /**
   * Of `finished`, the tasks known only by where they were finished: say "finished on", not "worked on".
   */
  by_finish: number;
  /**
   * Tasks of the window that were finished on it, whoever worked on them.
   */
  closed: number;
  /**
   * `finished` per day, oldest first; a day without a task is not listed.
   */
  days: {
    day: Date;
    count: number;
  }[];
  /**
   * `finished` per area, the largest first.
   */
  areas: {
    area: string;
    count: number;
  }[];
  /**
   * The last task that counts for it, of all days (a finish has a day and no hour).
   */
  last?: {
    id: string;
    title?: string;
    done: Date;
  };
  /**
   * The valid claims of open tasks it works on, the latest first.
   */
  claims: {
    id: string;
    title?: string;
    by: string;
    since: string;
    until: string;
    session_title?: string;
  }[];
}
/**
 * One link between the open tasks of two areas, seen from the task it starts at. `to` is the other task (`blocked_by`, `after`) or the plan (`plan`); `ref` is the ref as written (`refs`).
 */
export interface LinkEdge {
  from: string;
  from_area: string;
  to_area: string;
  kind: "blocked_by" | "after" | "refs" | "plan";
  to?: string;
  ref?: string;
}
/**
 * One saved view: a selection (which tasks), a grouping (by which field, a matrix by a second one) and how it is drawn. It holds no task and no rule. `etag` is the version of its file: a change is made on it (`view_save`, `view_delete`).
 */
export interface View {
  /**
   * `<area>/<slug>`.
   */
  id: string;
  area: string;
  title: string;
  display: "columns" | "list" | "matrix";
  group_by: GroupField;
  /**
   * The field of the rows of a matrix (never the field of the columns).
   */
  group_by2?:
    | "status"
    | "prio"
    | "actor"
    | "kind"
    | "effort"
    | "value"
    | "tags"
    | "plan"
    | "phase"
    | "touches"
    | "project"
    | "area"
    | "state"
    | "cross";
  /**
   * The groups that are folded (the values as `tasks.groupings` names them).
   */
  collapsed: string[];
  select: ViewSelect;
  etag: Etag;
  created?: string;
  updated?: string;
}
/**
 * Which tasks a view shows: every list narrows (an empty list does not), `query` is a word the title must hold. `no_tags` (capability `view_no_tags`) leaves out every task that carries one of its tags, also one that carries a tag of `tags`: the exclusion wins, a tag in both lists means the view never shows a task with it.
 */
export interface ViewSelect {
  areas: string[];
  statuses: string[];
  actors: string[];
  kinds: string[];
  tags: string[];
  no_tags?: string[];
  plans: string[];
  projects?: string[];
  query?: string;
}
/**
 * A task that names a ref: the ref, the task (id, area, status) and where it is, `open` (ROADMAP) or `done` (Backlog). Never a path. A meeting (`kind` `meeting`, capability `meeting_ops`) matches a task id it names in `tasks:` or behind a follow-up; it is `open` while planned. A match of a place asked for in `code` (capability `code_places`) has the place asked for as `ref` and the task's place it covers as `place`.
 */
export interface FindMatch {
  ref: string;
  place?: string;
  id: string;
  area: string;
  status: string;
  location: "open" | "done";
  kind?: "task" | "meeting";
}
/**
 * One meeting (`<area>/MEETINGS/<slug>.md`). A broken meeting is still here (`valid: false`, `problems`); a field that is missing is unknown. Nothing changes with the day: whether a meeting is past is for the reader to say from `starts_at` and `ends_at` (local wall time, or the time of `tz`).
 */
export interface MeetingEntry {
  id: string;
  area: string;
  slug: string;
  title: string;
  /**
   * Absent for a file with no valid status.
   */
  status?: "planned" | "done" | "cancelled";
  date?: Date;
  /**
   * The beginning; absent: all day.
   */
  time?: string;
  /**
   * The end as written (`end:`), when the file names one.
   */
  end?: string;
  /**
   * From `duration`, or from `time` and `end`.
   */
  duration_min?: number;
  /**
   * Only beside a valid date.
   */
  all_day?: boolean;
  /**
   * `YYYY-MM-DDTHH:MM`, or the day of an all-day meeting.
   */
  starts_at?: string;
  /**
   * The end in the same form (an all-day meeting: its last day).
   */
  ends_at?: string;
  /**
   * An IANA time zone the times are written in (only its form is checked).
   */
  tz?: string;
  location?: string;
  online?: string;
  online_service?: "teams" | "zoom" | "meet" | "webex" | "jitsi" | "link";
  tasks: string[];
  notify: {
    spec: string;
    before_min?: number;
    days_before?: number;
    at?: string;
  }[];
  /**
   * Only when the file names `notify`: then an empty `notify` means no notice; without it the vault's default applies.
   */
  notify_set?: true;
  /**
   * @maxItems 10
   */
  notify_to?:
    | []
    | [string]
    | [string, string]
    | [string, string, string]
    | [string, string, string, string]
    | [string, string, string, string, string]
    | [string, string, string, string, string, string]
    | [string, string, string, string, string, string, string]
    | [string, string, string, string, string, string, string, string]
    | [string, string, string, string, string, string, string, string, string]
    | [string, string, string, string, string, string, string, string, string, string];
  /**
   * The old name of `cover`, kept for the readers of before: the same value.
   */
  image?: string;
  cover?: Cover;
  icon?: Icon;
  tags: string[];
  /**
   * The recording of the meeting: an http(s) address, or (capability `meeting_call_files`) a file below `assets/videos/` or `assets/audio/` of the meeting folder (`mp4`, `webm`, `mov`, `mkv`, `m4a`, `mp3`, `wav`, `ogg`).
   */
  recording?: string;
  /**
   * The transcript of the call (capability `meeting_call_files`): an http(s) address, or a file below `assets/transcripts/` of the meeting folder (`vtt`, `srt`, `txt`, `docx`, `md`).
   */
  transcript?: string;
  /**
   * The body has a section `## Zusammenfassung` / `## Recap` with text (capability `meeting_call_files`).
   */
  has_recap?: boolean;
  /**
   * `overlap: ok`: the meeting may share its time with another one; `check` gives no `meeting-overlap` for it and a front end draws no conflict (capability `meeting_overlap_ok`). Absent: a meeting at the same time as another one of its area is a conflict.
   */
  overlap?: "ok";
  /**
   * The outside appointment this meeting was taken over from, as the calendar reader keys it (`<uid>:<YYYY-MM-DD>`; capability `meeting_source`). A mark, no sync: the appointment changing changes nothing here. A second `meeting_new` with the same `source` is `exists` with `details { id, source }`.
   */
  source?: string;
  created?: Date;
  updated?: Date;
  summary: string;
  participants: {
    total: number;
    present?: number;
    ticked?: number;
  };
  agenda: {
    total: number;
    present?: number;
    ticked?: number;
  };
  followups: {
    total: number;
    present?: number;
    ticked?: number;
  };
  /**
   * A series (capability `meeting_series`): its interval as the routines write it (`1w`, `2w`, `1m`; `daily`, `weekly`, `monthly`, `yearly` are read as `1d`, `1w`, `1m`, `1y`). A series is the template of its occurrences: `meetings` lists the occurrences, not the series.
   */
  repeat?: string;
  /**
   * A calendar day, YYYY-MM-DD.
   */
  repeat_until?: string;
  /**
   * A series: the days without an occurrence, in order.
   */
  except?: Date[];
  /**
   * An occurrence of a series: the id of the series.
   */
  series?: string;
  /**
   * A calendar day, YYYY-MM-DD.
   */
  occurrence?: string;
  /**
   * An occurrence without a file yet, computed from the series: `etag` is the version of the series file, `file` the file it gets on the first entry (an operation on its id makes it).
   */
  virtual?: true;
  has_result: boolean;
  has_decisions: boolean;
  has_protocol: boolean;
  folder?: true;
  assets?: PlanAssets;
  assets_truncated?: PlanAssetsTruncated;
  file: string;
  etag?: Etag;
  valid: boolean;
  problems: Problem[];
}
/**
 * One contact (`<area>/CONTACTS/<slug>.md`, capability `contacts`): a person, not a task. A broken contact is still here (`valid: false`, `problems`); a problem never names a mail address or a phone number. The addresses and numbers of `emails` and `phones` are the data of a third party: a reader that logs or sends them on is answerable for them.
 */
export interface ContactEntry {
  id: string;
  area: string;
  slug: string;
  name: string;
  org?: string;
  role?: string;
  emails: string[];
  phones: string[];
  /**
   * An IANA time zone (only its form is checked).
   */
  tz?: string;
  tags: string[];
  /**
   * The first paragraph of the text.
   */
  summary: string;
  created?: Date;
  updated?: Date;
  folder?: true;
  assets?: PlanAssets;
  assets_truncated?: PlanAssetsTruncated;
  file: string;
  etag?: Etag;
  valid: boolean;
  problems: Problem[];
}
/**
 * A named stretch of a recording, in whole milliseconds.
 */
export interface Chapter {
  start_ms: number;
  /**
   * Absent: up to the end of the recording.
   */
  end_ms?: number;
  /**
   * Untrusted text, one line.
   */
  title: string;
}
export interface TimeTypeInfo {
  name: string;
  /**
   * The category of the type (`work_time`, `break`, `absence`, or one of the vault, a row of `time_categories`); absent for a type outside every category (`away`, `travel`, `note`).
   */
  category?: string;
  /**
   * The minutes of the type count as work time (`work` of `tasks.time_stats`): the types of `work_time` and the short `break`, not `lunch_break`. Per type, not per category: `break` and `lunch_break` share a category.
   */
  counts_as_work?: boolean;
  /**
   * The type lowers the target (Soll) of its day: `pto`, `vacation`, `paid_absence`. `unpaid` and a plain `absence` do not. The engine computes no target; a reader that does applies this flag.
   */
  reduces_target?: boolean;
  label: TimeLabel;
  /**
   * A type of the vault (`time-types.json`), not of the engine (capability `time_custom_types`).
   */
  custom?: true;
  /**
   * The short sign of a type of the vault, 1 to 4 characters without a blank; untrusted text.
   */
  mark?: string;
  /**
   * Not to be offered for a new entry any more (the type or its category is hidden in `time-types.json`). Entries of it keep their name and effect, and a write still takes the word.
   */
  hidden?: true;
}
export interface TimeLabel {
  de: string;
  en: string;
}
export interface TimeCategoryInfo {
  name: string;
  label: TimeLabel;
  /**
   * A category of the vault (`time-types.json`), not of the engine (capability `time_custom_types`).
   */
  custom?: true;
  /**
   * What a category of the vault gives its types; a type may differ, so a reader takes the flags of the type (`time_types`). Absent for a built-in category.
   */
  counts_as?: "work" | "break" | "absence" | "none";
  /**
   * The colour place of a category of the vault; which colour it is, is the reader's.
   */
  colour?: number;
  /**
   * Not to be offered any more; its types say `hidden` too.
   */
  hidden?: true;
}
/**
 * One calendar entry that is no meeting (`<area>/TIME/<YYYY-MM-DD>.md`, one list line; capability `time_entries`): what was or is, without participants or notices. Its id is `<area>/<date>#<n>`, `n` its place in the day file: change it on the version of that file (`etag`).
 */
export interface TimeEntryItem {
  id: string;
  /**
   * The day file, `<area>/<date>`, of study time `<area>/STUDY/<date>`.
   */
  day: string;
  area: string;
  date: Date;
  all_day: boolean;
  /**
   * Absent for a day-long entry and for one with an open beginning (`open_start`). The wall time of the day's `tz`, else of the reader's zone.
   */
  start?: string;
  /**
   * Absent for a day-long entry and for an open one.
   */
  end?: string;
  /**
   * An entry begun and not yet ended (`- HH:MM- type: title`; capability `time_open_entries`): it has a `start` and no `end`. On its own day it counts up to now (`minutes`); on any other day it counts nothing, and check names it when its day is gone.
   */
  open?: true;
  /**
   * An entry of which only the end is known (`- -HH:MM type: title`; capability `time_open_start`): it has an `end` and no `start`, never together with `open`. It stands at its end, counts nothing on any day (`minutes` is 0, its length is not known), and check names it when its day is gone.
   */
  open_start?: true;
  /**
   * Length; 0 for a day-long entry; for an open entry the minutes up to now on its own day, else 0; 0 for an open beginning.
   */
  minutes: number;
  /**
   * The minutes of the entry that count in the sums: an imported entry counts only where no hand-made entry (no `source`, or `edited`) of the types work, meeting, customer_call, internal_call, online_meeting, break, away or travel is, and no minute of a type or of the category work_time counts twice. Absent for a day-long entry.
   */
  counted?: number;
  /**
   * Timed entry of which no minute counts (`counted` is 0): a hand-made entry or one of the same type covers it.
   */
  covered?: true;
  type: TimeType;
  /**
   * Only for an `absence`.
   */
  reason?: "vacation" | "sick" | "holiday" | "comp_time";
  title: string;
  tags: string[];
  /**
   * The lines indented under the entry; untrusted text.
   */
  note?: string;
  /**
   * Where an imported entry came from (`time_import`); absent for an entry made here.
   */
  source?: string;
  /**
   * The key of the entry at its source: an import replaces by it.
   */
  key?: string;
  certainty?: "measured" | "likely" | "manual";
  /**
   * The stable key of the entry (capability `time_assets`): engine-assigned the first time a file is attached, kept when the entry moves (`#n` changes) or an import rewrites its line. Attachments are bound to it, not to `#n`.
   */
  aid?: string;
  /**
   * The files attached to the entry (capability `time_assets`), by kind then name; absent when there are none. Each `link` is a vault-relative path, never a path of a machine.
   */
  assets?: TimeAsset[];
  /**
   * The learning path the time was spent on, `<area>/<slug>`, or one point of it, `<area>/<slug>#<key>` (capability `time_path`). It may name a path that is gone: `check` says so.
   */
  path?: string;
  /**
   * The project/working area the entry belongs to (a claim/slug; capability `time_projects`). Its known values are the autocomplete source; the engine does not check it against a list.
   */
  project?: string;
  /**
   * The kind of case (capability `time_cases`): a SAP case or a Customer Support case. A free-form engine field that sits beside the tags `sap-<nr>`/`cs-<nr>`; how a vault maps it to its cases is the vault's affair, no customer data here.
   */
  case_kind?: "sap" | "cs";
  /**
   * The flow marker of a case entry (capability `time_cases`): a handover, or Follow the Sun.
   */
  case_flow?: "handover" | "fts";
  /**
   * Imported and changed by hand since: an import leaves it as it is.
   */
  edited: boolean;
  /**
   * The zone of the day file, when it names one.
   */
  tz?: string;
  etag: Etag;
}
/**
 * One file attached to a calendar entry (capability `time_assets`): a screenshot or another file in the entry's asset folder.
 */
export interface TimeAsset {
  /**
   * The file name within its kind folder.
   */
  name: string;
  /**
   * The kind of asset; it is the subfolder the file lies in.
   */
  kind: "video" | "image" | "screenshot" | "audio" | "board" | "transcript" | "badge";
  /**
   * The vault-relative path of the file (`<area>/<TIME|STUDY>/assets/<aid>/<kind>/<name>`), never a path of a machine.
   */
  link: string;
}
export interface TimeSum {
  date?: Date;
  type: TimeType;
  /**
   * The minutes of the timed entries.
   */
  minutes: number;
  /**
   * The day-long entries.
   */
  days: number;
  count: number;
  /**
   * An open entry of today counts in here, with its minutes up to now: they grow until it has its end.
   */
  open?: true;
  /**
   * An entry with an open beginning is in here, of any day: its length is not known and missing in the minutes (capability `time_open_start`).
   */
  open_start?: true;
}
/**
 * A stretch of a date between two timed calendar entries that no entry covers (capability `time_gaps`).
 */
export interface TimeGap {
  date: Date;
  /**
   * The end of what came before.
   */
  start: string;
  /**
   * The beginning of the next entry.
   */
  end: string;
  minutes: number;
}
/**
 * The entries of one type in a row of `tasks.time_stats` (an absence per `reason`): the minutes of the timed entries and the day-long ones as days. In `quarters` the minutes are the ones the entries cover in that quarter hour.
 */
export interface TimeStatsSum {
  type: TimeType;
  reason?: string;
  minutes: number;
  /**
   * The day-long entries; they never count as minutes.
   */
  days: number;
  count: number;
  /**
   * An open entry of today counts in here, with its minutes up to now: they grow until it has its end.
   */
  open?: true;
  /**
   * An entry with an open beginning is in here, of any day: its length is not known and missing in the minutes (capability `time_open_start`).
   */
  open_start?: true;
}
/**
 * The entries of one category (`time_categories`) in a row of `tasks.time_stats`: the minutes of the timed entries and the day-long ones as days. A type outside every category is in none.
 */
export interface TimeStatsCategorySum {
  category: string;
  minutes: number;
  days: number;
  count: number;
  open?: true;
  /**
   * An entry with an open beginning is in here, of any day: its length is not known and missing in the minutes (capability `time_open_start`).
   */
  open_start?: true;
}
/**
 * A day, ISO week (`YYYY-Www`, Monday to Sunday), month (`YYYY-MM`) or year (`YYYY`) of `tasks.time_stats`, cut to the window: `from` and `to` are its days inside the window, `dates` how many, `partial` when the period reaches beyond it. Every period of the window is a row, also without entries.
 */
export interface TimeStatsPeriod {
  period: string;
  from: Date;
  to: Date;
  dates: number;
  partial?: true;
  /**
   * An open entry of today counts in the figures of the period, with its minutes up to now.
   */
  open?: true;
  /**
   * An entry with an open beginning is in the period: its length is not known and missing in the minutes (capability `time_open_start`).
   */
  open_start?: true;
  /**
   * The minutes of the types that count as work time (`time_types[].counts_as_work`).
   */
  work: number;
  /**
   * A day only: the beginning of its first `work` entry (wall time as written); an entry with an open beginning stands with its end. Absent when all the day has is such an end at 24:00.
   */
  first?: string;
  /**
   * A day only: the end of its last `work` entry.
   */
  last?: string;
  by_type: TimeStatsSum[];
  /**
   * The sums per category, in the order of `time_categories`.
   */
  by_category?: TimeStatsCategorySum[];
  /**
   * A day only (always there, maybe empty): its day-long entries, by id.
   */
  all_day?: {
    id: string;
    area: string;
    type: TimeType;
    reason?: string;
    title: string;
  }[];
}
/**
 * The time of one project over the window (capability `time_projects`): an entry without a project is in no row. Rows come most minutes first, then most days, then by name.
 */
export interface TimeProjectRow {
  project: string;
  minutes: number;
  /**
   * The day-long entries of the project.
   */
  days: number;
  count: number;
  open?: true;
  open_start?: true;
  /**
   * The minutes per type within the project.
   */
  by_type: TimeStatsSum[];
}
/**
 * The time of one case kind and flow over the window (capability `time_cases`): an entry without a `case_kind` is in no row. Rows come by kind, then by flow (no flow last).
 */
export interface TimeCaseRow {
  case_kind: "sap" | "cs";
  /**
   * Absent when the entries of this kind name no flow.
   */
  case_flow?: "handover" | "fts";
  minutes: number;
  days: number;
  count: number;
  open?: true;
  open_start?: true;
}
/**
 * The time of every entry of the window that names a learning path, also of the paths a truncated list leaves out.
 */
export interface TimeByPathTotals {
  work: TimeByPathSum;
  study: TimeByPathSum;
  total: TimeByPathSum;
  overlap: number;
}
/**
 * Recorded time in a row of `tasks.time_by_path`: the minutes that count of the timed entries (as in `tasks.time_stats`) and the day-long ones as days.
 */
export interface TimeByPathSum {
  minutes: number;
  /**
   * The day-long entries; they never count as minutes.
   */
  days: number;
  /**
   * The entries, also those that count no minute.
   */
  count: number;
  /**
   * An open entry of today counts in here, with its minutes up to now: they grow until it has its end.
   */
  open?: true;
  /**
   * An entry with an open beginning is in here, of any day: its length is not known and missing in the minutes.
   */
  open_start?: true;
}
/**
 * The recorded time of one learning path: `work` from the work time (`<area>/TIME/`), `study` from the private study time (`<area>/STUDY/`), `total` always the sum of the two. `overlap` are the minutes the path has in both calendars at the same time: they are in `total` twice.
 */
export interface TimeByPathRow {
  id: string;
  /**
   * `done`: finished, its points are not looked up. `missing`: no learning path of that id; its time counts as before.
   */
  state: "open" | "done" | "missing";
  /**
   * Absent for a missing path.
   */
  title?: string;
  work: TimeByPathSum;
  study: TimeByPathSum;
  total: TimeByPathSum;
  overlap: number;
  /**
   * The points with time, most minutes first, then the time without a point. Their sums add up to those of the path.
   */
  points: TimeByPathPoint[];
  /**
   * More than 500 points: the ones with the least time are left out.
   */
  points_truncated?: true;
}
/**
 * The recorded time at one point of a learning path; the row without `key` (the last one) is the time at the path that names no point.
 */
export interface TimeByPathPoint {
  key?: string;
  /**
   * The text of the point; absent when it does not exist and when the path is not open.
   */
  label?: string;
  /**
   * The open path has no point of that key (any more). Its time counts as before.
   */
  missing?: true;
  work: TimeByPathSum;
  study: TimeByPathSum;
  total: TimeByPathSum;
  overlap: number;
}
/**
 * What `time-types.json` says, as it is written there: a key that is not there is not given (the type then does as its category). Absent when the file cannot be used or something of it is left out: it is not written then, it is mended by hand first.
 */
export interface TimeTypesOwn {
  types: {
    name: string;
    category: string;
    label: TimeLabel;
    mark?: string;
    counts_as_work?: boolean;
    reduces_target?: boolean;
  }[];
  categories: {
    name: string;
    label: TimeLabel;
    counts_as: "work" | "break" | "absence" | "none";
    colour?: number;
  }[];
  hidden: {
    types: string[];
    categories: string[];
  };
}
/**
 * A decision an AI session made. It records and is answered; it never grants a permission, a deletion or a release. All texts are untrusted.
 */
export interface Decision {
  id: string;
  area: string;
  title: string;
  /**
   * ISO 8601 with the offset of the machine.
   */
  decided: string;
  by: string;
  host?: string;
  task?: string;
  refs: string[];
  weight: "important" | "normal";
  reversible: boolean;
  status: "open" | "ok" | "other";
  why: string;
  question: string;
  options: DecisionOption[];
  answer?: string;
  answered?: string;
  /**
   * The task an answer that differed left.
   */
  follow?: string;
  /**
   * The version to give as `if_match` of `decision_answer`.
   */
  etag: string;
  file: string;
}
/**
 * One option of a decision. `ai`: the one the session chose. `chosen`: the one the person ticked. Untrusted text.
 */
export interface DecisionOption {
  n: number;
  text: string;
  /**
   * What it means for the person.
   */
  effect?: string;
  ai: boolean;
  chosen: boolean;
}
/**
 * A report (`<area>/ROADMAP/reports/`) or reference work (`<area>/ROADMAP/nachschlagewerke/`). A file that does not follow the form is listed all the same.
 */
export interface ReportEntry {
  /**
   * `<area>/<file name without .md>` of a report, `<area>/ref/<file name without .md>` of a reference work.
   */
  id: string;
  area: string;
  kind: "report" | "reference";
  /**
   * `title:` of the frontmatter, else the first `# ` line, else the file name. Untrusted text.
   */
  title: string;
  /**
   * A calendar day, YYYY-MM-DD.
   */
  date?: string;
  /**
   * `tags:` of the frontmatter; only when there are any (capability `reports_filter`). Untrusted text.
   *
   * @minItems 1
   */
  tags?: [string, ...string[]];
  /**
   * The file, relative to the vault.
   */
  file: string;
  /**
   * The files of the folders beside it that belong to it (named like it, or like it with more after `-` or `_`), relative to the folder of the report.
   *
   * @maxItems 100
   */
  files: string[];
  files_truncated?: true;
}
/**
 * A reference of a report that leads somewhere: the raw string as it stands in the text (a front end finds it in the Markdown it parses) and its target. Only targets that exist are listed.
 */
export interface ReportRef {
  raw: string;
  kind: "task" | "report" | "file" | "commit" | "rule";
  /**
   * task, report: the id; file: the path relative to the vault; rule: the id of the rule (capability `rule`).
   */
  target?: string;
  /**
   * A task that is finished.
   */
  done?: true;
  /**
   * commit: the repository as written.
   */
  repo?: string;
  /**
   * commit: as written, not looked up.
   */
  sha?: string;
  /**
   * commit: its address on GitHub, when `<vault>/commit-links.json` names the repository (any other commit has none).
   */
  url?: string;
  /**
   * rule: the ruleset of the rules-vault that has it (only one does).
   */
  ruleset?: string;
}
/**
 * A document or a task whose text names a report. Titles are untrusted text.
 */
export interface ReportNamedByItem {
  kind: "report" | "reference" | "task";
  /**
   * `<area>/<name>`, `<area>/ref/<name>` or `<area>/<slug>`.
   */
  id: string;
  title: string;
  /**
   * The day of a document, or the day a finished task was finished.
   */
  date?: string;
  /**
   * The status of a task; `done`: a finished one.
   */
  status?: string;
}
/**
 * A rule of the rules-vault: its id, the ruleset that has it, its family (the part before the number), its title (its first heading without the id) and its severity when the file names one.
 */
export interface RuleEntry {
  id: string;
  ruleset: string;
  family: string;
  title: string;
  severity?: string;
}
/**
 * A place in code of a task (`code:`) as the engine finds it: its repo (the area's when the place names none), whether the docmap map of that repo knows it, and its address on GitHub. No path of the machine.
 */
export interface CodePlaceResolved {
  /**
   * As written in `code:`.
   */
  place: string;
  /**
   * The repo folder name; the area's name when the place names no repo (a place is at most 300 bytes).
   */
  repo: string;
  /**
   * Repo-relative, `/` between the parts; empty: the root of the repo.
   */
  path: string;
  /**
   * The declared name of a function in the node, behind `#`.
   */
  name?: string;
  /**
   * `found`: `<repo>/docs/map/module_map.json` names the node (and the function); `stale`: the map is there and does not; `no_map`: no map (or one that cannot be read).
   */
  docmap: "found" | "stale" | "no_map";
  /**
   * The repository on GitHub: from `<vault>/commit-links.json`, else from `meta.repo_url` of the map.
   */
  github?: string;
  /**
   * The file or folder on GitHub (`<github>/blob/HEAD/<path>`, each part percent-encoded); the root of the repo is the repository.
   */
  github_file?: string;
}
/**
 * One entry of a checklist (`_list-<list>/<slug>.md`, capability `checklists`): a short note without the weight of a task. With attachments it is in the folder form (`_list-<list>/<slug>/<slug>.md`, `assets/<kind>/...`).
 */
export interface ChecklistEntry {
  id: string;
  slug: string;
  title: string;
  /**
   * When the entry was made, `YYYY-MM-DDTHH:MM:SSZ` (among the entries without a `rank`, the newest stands first); what the file says when it was written by hand, empty when it says nothing.
   */
  created: string;
  /**
   * Its place in the list's own order (`entry_move`, capability `entry_order`): the entries without a rank stand first, newest first, then those with one, the lowest first. Absent while it has none (a new entry).
   */
  rank?: number;
  /**
   * A calendar day, YYYY-MM-DD.
   */
  done?: string;
  /**
   * Pinned on top of its list (`entry_set` with `favorite`, capability `entry_favorite`): the favorites stand before the other entries, each part in the list's own order. Absent on the others.
   */
  favorite?: true;
  /**
   * `tasks.checklist`: the id of the entry it stands nested under (`entry_set` with `parent`, capability `entry_nest`); absent at the top, also when its parent is not on the list or is filtered out.
   */
  parent?: string;
  /**
   * `tasks.checklist`: how deep it stands in the tree of the list (0 at the top, 1 below one parent, ...; capability `entry_nest`).
   */
  depth?: number;
  /**
   * `tasks.checklist`: how many entries stand below it, every level, over the whole list whatever the filter (capability `entry_children`); absent on an entry without children.
   */
  children?: number;
  /**
   * `tasks.checklist`: how many of `children` are open (capability `entry_children`).
   */
  children_open?: number;
  /**
   * `tasks.checklist`: the titles of the points of its text (a line `- `, `* ` or `+ ` at the left edge, with the lines indented below it), in their order: `entry_from_item` with `item` n makes the n-th an entry nested under it (capability `entry_children`); absent when the text has none. Untrusted text.
   */
  points?: string[];
  tags: string[];
  /**
   * The Markdown after the frontmatter, trimmed and cut; untrusted text.
   */
  text: string;
  folder?: true;
  assets?: PlanAssets;
  assets_truncated?: PlanAssetsTruncated;
  file: string;
  etag: Etag;
}
/**
 * A learning path (`<area>/ROADMAP/paths/<slug>.md`): the head of its file, its progress over the leaves of its tree (optional ones apart, `optional`), its version.
 */
export interface PathEntry {
  id: string;
  area: string;
  slug: string;
  title: string;
  status?: "planning" | "doing" | "parked" | "done";
  areas: string[];
  target?: string;
  project?: string;
  /**
   * The plan the path is part of (`plan:`). Capability `path_plan`.
   */
  plan?: string;
  /**
   * Its stage in the `phase_order` of that plan, or without a plan in that of its project. Capability `path_plan`.
   */
  phase?: string;
  created?: Date;
  updated?: Date;
  summary: string;
  /**
   * The file has a `## Lernpunkte` section.
   */
  has_tree: boolean;
  /**
   * The learning points of the tree, parents included.
   */
  points: number;
  progress: PathProgress;
  xp?: PathXp;
  level?: PathLevelState;
  optional?: PathOptional;
  /**
   * How many leaves are `{safety}` or below one; only when there are some. Capability `path_marks`.
   */
  safety?: number;
  /**
   * How many leaves are for each machine (`{machine=…}` on the leaf or the nearest parent; a leaf for two machines counts for both); only when a leaf names one. Capability `path_marks`.
   */
  machines?: {
    [k: string]: number;
  };
  requires?: Requires;
  requires_gate?: RequiresGate;
  waiting_on?: WaitingOn;
  stage?: PathStage;
  /**
   * With `levels: true` of `tasks.paths`: every line of `## Level` in file order, the line of the whole path last; only when the file has the section. Capability `paths_levels`.
   */
  levels?: PathEntryLevel[];
  /**
   * The competences the path serves (`competence:`, ids of `<area>/ROADMAP/competences/<slug>.md`); only when the file names some. Capability `competences`.
   *
   * @minItems 1
   */
  competence?: [string, ...string[]];
  /**
   * A calendar day, YYYY-MM-DD.
   */
  due?: string;
  /**
   * What `due` asks for while the path is open: the days from today (negative when it has passed) and the hours a week the open planned hours take until then (the whole rest when less than a week is left; absent when the path plans no hours or the day has passed). Capability `path_due`.
   */
  due_plan?: {
    in_days: number;
    weekly_min?: number;
    weekly_max?: number;
  };
  competence_target?: CompetenceTarget;
  /**
   * The hours of the path; only when a point carries `{h=…}` or `{done_h=…}`. Capability `path_hours`.
   */
  hours?: PathHours;
  /**
   * The `tags:` of the file (`on-workstation` and `not-on-workstation` go to the tasks its points are promoted to); only when it has some. Capability `path_tags`.
   *
   * @minItems 1
   */
  tags?: [string, ...string[]];
  links?: string[];
  icon?: Icon;
  cover?: Cover;
  folder?: boolean;
  assets?: PlanAssets;
  assets_truncated?: PlanAssetsTruncated;
  file: string;
  etag?: Etag;
  valid: boolean;
  problems: string[];
}
/**
 * Progress over leaves, counted apart: learned, seen, dropped, open (blocked ones counted as open and once more as blocked).
 */
export interface PathProgress {
  learned: number;
  seen: number;
  dropped: number;
  open: number;
  blocked: number;
  total: number;
}
/**
 * The XP of the tree; only when a point carries XP. Capability `xp`.
 */
export interface PathXp {
  earned: number;
  /**
   * Every leaf but the dropped ones.
   */
  possible: number;
  /**
   * The XP of the open and blocked leaves.
   */
  open: number;
  /**
   * Leaves (not dropped) with XP.
   */
  points: number;
  /**
   * Leaves (not dropped) without XP.
   */
  missing: number;
}
/**
 * The level reached and what comes next; only when the file has levels. Capability `xp`.
 */
export interface PathLevelState {
  level: number;
  name?: string;
  /**
   * The badge of the level reached, a file below `assets/badges/`; a client draws it as an image only.
   */
  badge?: string;
  /**
   * Of the possible XP; a tree without XP counts its points (learned 1, seen one half).
   */
  percent: number;
  /**
   * Every point closed.
   */
  finished: boolean;
  next?: {
    number: number;
    name?: string;
    missing_xp?: number;
    missing_percent?: number;
  };
  open_rewards: {
    ref: string;
    reward: string;
  }[];
}
/**
 * The optional points of a tree (`{optional}` on a node, and its subtree), apart: `progress` and `xp` of the path leave them out, so they count for no level in percent and not for the path being finished; their XP count for a level in XP once earned (`xp` only when the tree has XP). Only when the tree has optional points. Capability `optional_points`.
 */
export interface PathOptional {
  progress: PathProgress;
  xp?: PathXp1;
}
/**
 * XP of a tree or a point (capability `xp`): learned counts in full, seen half (rounded down), dropped leaves sum and maximum.
 */
export interface PathXp1 {
  earned: number;
  /**
   * Every leaf but the dropped ones.
   */
  possible: number;
  /**
   * The XP of the open and blocked leaves.
   */
  open: number;
  /**
   * Leaves (not dropped) with XP.
   */
  points: number;
  /**
   * Leaves (not dropped) without XP.
   */
  missing: number;
}
/**
 * One line of `## Level` as `tasks.paths` carries it with `levels: true` (capability `paths_levels`): what `PathLevel` says, plus for a level not reached what is missing (`missing_xp`: the XP of a level in XP, or of a level in percent when the tree has XP; `missing_percent`: of a level in percent without XP, and of the line of the whole path), and from the series of the learning figures (`tasks.learn_history`) the day it was first reached (`reached_on`, only while it is reached) and its reward first granted (`given_on`, only while it is granted); absent before the series knew it.
 */
export interface PathEntryLevel {
  ref: string;
  number?: number;
  line: number;
  kind: "xp" | "percent" | "done";
  threshold?: number;
  name?: string;
  /**
   * As written; a file below `assets/badges/` (a client draws it as an image only).
   */
  badge?: string;
  /**
   * What one grants oneself, untrusted text.
   */
  reward?: string;
  given: boolean;
  reached: boolean;
  missing_xp?: number;
  missing_percent?: number;
  reached_on?: string;
  given_on?: string;
}
/**
 * The stages the path aims at (`competence_target:`). Capability `competences`.
 */
export interface CompetenceTarget {
  t?: CompetenceLevel;
  p?: CompetenceLevel;
}
/**
 * Hours of a path or a session: planned (`{h=N}`, `{h=N-M}` on the outermost point that carries it: an inner one is part of it), done (`{done_h=N}`, the outermost too) and open (the planned hours of the points not closed, less what was done on each, never below 0). A point whose leaves are all dropped plans nothing; optional points count for nothing. Two decimal places at most.
 */
export interface PathHours {
  planned_min: number;
  planned_max: number;
  done: number;
  open_min: number;
  open_max: number;
}
/**
 * One learning point of a tree. A parent has no mark of its own: its `derived` state comes from its leaves (learned, partial, open); `closed` when every leaf is (a parent with points that are not optional: every one of those).
 */
export interface PathNode {
  /**
   * Position in document order; `#<index>` names the point where it has no key.
   */
  index: number;
  /**
   * The line of the body it stands on.
   */
  line: number;
  depth: number;
  /**
   * The `index` of its parent; absent for a root.
   */
  parent?: number;
  children: number;
  mark: string;
  /**
   * Absent for an unknown mark (a tree problem).
   */
  state?: "open" | "learned" | "seen" | "dropped" | "blocked";
  derived: "open" | "learned" | "seen" | "dropped" | "blocked" | "partial";
  closed: boolean;
  /**
   * As written (Markdown, untrusted).
   */
  label: string;
  key?: string;
  reason?: string;
  /**
   * The task the point was promoted to; it owns the point's state.
   */
  promoted?: string;
  link?: string;
  /**
   * A file below `assets/` of the path; a client draws it as an image only.
   */
  image?: string;
  note?: string;
  progress: PathProgress1;
  optional_progress?: PathProgress2;
  /**
   * The planned hours of the point ({h=8} or {h=8-10}). Capability `path_hours`.
   */
  h?: {
    min: number;
    max: number;
  };
  /**
   * The hours the point took ({done_h=N}). Capability `path_hours`.
   */
  done_h?: number;
  /**
   * The point is `{optional}` or below one: it counts for nothing that says how far the path is. Capability `optional_points`.
   */
  optional?: true;
  /**
   * The machines the point may be practised on (`{machine=a,b}` on it, else on the nearest parent that has one); absent: every machine. Capability `path_marks`.
   *
   * @minItems 1
   */
  machine?: ["private" | "workstation" | "wsl", ...("private" | "workstation" | "wsl")[]];
  /**
   * The point is `{safety}` or below one: closing it needs `ack` (it was read). Capability `path_marks`.
   */
  safety?: true;
  /**
   * The leaf is an exercise whose note names a `Nachweis` and has no `Ergebnis` yet: it is learned with a result (`node_result`), a `node_set` to `learned` without one is refused (as `needs_result` of a learn point). A reader offers no plain tick for it but leads to where the result is written. Capability `path_needs_result`; only when true.
   */
  needs_result?: true;
  /**
   * The XP the leaf counts: its task's when it was promoted and the task has `xp`, else its own `{xp=N}`. Capability `xp`.
   */
  xp?: number;
  /**
   * Where `xp` comes from. Capability `xp`.
   */
  xp_from?: "point" | "task";
  /**
   * A leaf without XP: a suggestion to fill a form in beforehand (never stored). Capability `xp`.
   */
  xp_suggest?: number;
  xp_progress?: PathXp2;
}
/**
 * Progress over leaves, counted apart: learned, seen, dropped, open (blocked ones counted as open and once more as blocked).
 */
export interface PathProgress1 {
  learned: number;
  seen: number;
  dropped: number;
  open: number;
  blocked: number;
  total: number;
}
/**
 * Progress over leaves, counted apart: learned, seen, dropped, open (blocked ones counted as open and once more as blocked).
 */
export interface PathProgress2 {
  learned: number;
  seen: number;
  dropped: number;
  open: number;
  blocked: number;
  total: number;
}
/**
 * XP of a tree or a point (capability `xp`): learned counts in full, seen half (rounded down), dropped leaves sum and maximum.
 */
export interface PathXp2 {
  earned: number;
  /**
   * Every leaf but the dropped ones.
   */
  possible: number;
  /**
   * The XP of the open and blocked leaves.
   */
  open: number;
  /**
   * Leaves (not dropped) with XP.
   */
  points: number;
  /**
   * Leaves (not dropped) without XP.
   */
  missing: number;
}
/**
 * XP of a tree or a point (capability `xp`): learned counts in full, seen half (rounded down), dropped leaves sum and maximum.
 */
export interface PathXp3 {
  earned: number;
  /**
   * Every leaf but the dropped ones.
   */
  possible: number;
  /**
   * The XP of the open and blocked leaves.
   */
  open: number;
  /**
   * Leaves (not dropped) with XP.
   */
  points: number;
  /**
   * Leaves (not dropped) without XP.
   */
  missing: number;
}
/**
 * One line of `## Level` (capability `xp`): a threshold in XP or percent, or the line of the whole path (`kind: done`, `ref: done`).
 */
export interface PathLevel {
  /**
   * What `path_reward` takes.
   */
  ref: string;
  number?: number;
  /**
   * The line of the body it stands on.
   */
  line: number;
  kind: "xp" | "percent" | "done";
  threshold?: number;
  name?: string;
  /**
   * As written; a file below `assets/badges/` (a client draws it as an image only).
   */
  badge?: string;
  /**
   * What one grants oneself, untrusted text.
   */
  reward?: string;
  /**
   * `[x]`: the reward was granted.
   */
  given: boolean;
  reached: boolean;
}
/**
 * XP of a tree or a point (capability `xp`): learned counts in full, seen half (rounded down), dropped leaves sum and maximum.
 */
export interface PathXp4 {
  earned: number;
  /**
   * Every leaf but the dropped ones.
   */
  possible: number;
  /**
   * The XP of the open and blocked leaves.
   */
  open: number;
  /**
   * Leaves (not dropped) with XP.
   */
  points: number;
  /**
   * Leaves (not dropped) without XP.
   */
  missing: number;
}
/**
 * A learning point as the learning views over all paths carry it: where it stands, its stage (the root it stands below) and what its marks say.
 */
export interface LearnPoint {
  /**
   * Position in document order (`PathNode.index`); `#<index>` names the point where it has no key.
   */
  index: number;
  key?: string;
  /**
   * As written (Markdown, untrusted).
   */
  label: string;
  /**
   * The `index` of the root it stands below (its own for a root).
   */
  stage_index: number;
  /**
   * The label of that root (untrusted).
   */
  stage_label: string;
  link?: string;
  /**
   * The task the point was promoted to.
   */
  promoted?: string;
  /**
   * Planned hours (`{h=N}` or the lower end of `{h=N-M}`).
   */
  h_min?: number;
  h_max?: number;
  /**
   * The XP the point counts (`PathNode.xp`).
   */
  xp?: number;
  /**
   * The point is `{safety}` or below one: closing it needs `ack`.
   */
  safety?: true;
  /**
   * The machines the point may be practised on; absent: every machine.
   *
   * @minItems 1
   */
  machine?: ["private" | "workstation" | "wsl", ...("private" | "workstation" | "wsl")[]];
  /**
   * The point is an exercise whose note names a `Nachweis` and has no `Ergebnis` yet: it is learned with a result (`node_result`), a `node_set` to `learned` without one is refused. A reader offers no plain tick for it but leads to where the result is written. Capability `learn_next_needs_result`; only when true.
   */
  needs_result?: true;
}
/**
 * What changed in a step: points learned, seen and dropped, XP earned and hours done (differences of the series, may be negative when a mark was taken back).
 */
export interface LearnStepFigures {
  learned: number;
  seen: number;
  dropped: number;
  xp: number;
  done_h: number;
}
/**
 * Stages aimed at, in theory (`t`) and practice (`p`); a target written as one stage holds for both.
 */
export interface CompetenceTarget1 {
  t?: CompetenceLevel;
  p?: CompetenceLevel;
}
/**
 * A `time-blocks/1` document: calendar entries of one source.
 */
export interface TimeBlocks {
  schema: "time-blocks/1";
  source: string;
  /**
   * The zone of the times; absent when no time was read in a zone.
   */
  tz?: string;
  entries: TimeBlockEntry[];
}
/**
 * One entry of a `time-blocks/1` document, as the reader of an iCalendar text makes it (an entry over midnight or over several days is one per day).
 */
export interface TimeBlockEntry {
  date: Date;
  start?: string;
  end?: string;
  all_day?: true;
  type: TimeKnownType;
  reason?: string;
  title?: string;
  tags?: string[];
  /**
   * The one link of the event: its `URL`, else the Teams property, else a Teams or Zoom link from its place or description.
   */
  link?: string;
  /**
   * Stable per event and day: the UID of the event (or a hash of it) and the day.
   */
  key: string;
}
/**
 * What the reader made of an iCalendar text: `events` read, `entries` made, `skipped` events left out; `messages` name an event left out or read in part by its number, never its title.
 */
export interface TimeIcsReport {
  events: number;
  entries: number;
  skipped: number;
  messages: string[];
}
/**
 * A milestone (`<area>/ROADMAP/milestones/<slug>.md`): the head of its file, its progress, whether it is overdue, its version.
 */
export interface MilestoneEntry {
  id: string;
  area: string;
  slug: string;
  title: string;
  status?: "planning" | "doing" | "parked" | "done";
  due?: Date;
  /**
   * A calendar day, YYYY-MM-DD.
   */
  reached?: string;
  /**
   * `auto`: reached by the engine when the last member is done; `manual`: by `milestone_set` status `done`.
   */
  close: "auto" | "manual";
  includes: string[];
  progress: {
    members: number;
    members_done: number;
    /**
     * Units done: a plan or project counts its tasks, the others one each.
     */
    done: number;
    total: number;
  };
  /**
   * Every member is done (a milestone without members never is).
   */
  complete: boolean;
  /**
   * `due` is before today and it is neither done nor parked.
   */
  overdue: boolean;
  summary: string;
  created?: Date;
  updated?: Date;
  folder?: boolean;
  file: string;
  etag?: Etag;
  valid: boolean;
  problems: string[];
}
/**
 * What happened to one operation of a request, in the order they were sent. A failed operation does not stop the others.
 */
export interface ResultEntry {
  n: number;
  op:
    | "set"
    | "new"
    | "reorder"
    | "done"
    | "move_area"
    | "plan_new"
    | "plan_set"
    | "plan_close"
    | "project_new"
    | "project_set"
    | "project_close"
    | "tick_step"
    | "add_steps"
    | "answer"
    | "append_note"
    | "reopen"
    | "set_body"
    | "set_section"
    | "view_save"
    | "view_delete"
    | "attach"
    | "claim"
    | "release"
    | "history_record"
    | "meeting_new"
    | "meeting_set"
    | "meeting_close"
    | "meeting_capture"
    | "meeting_attend"
    | "meeting_followups"
    | "board_save"
    | "chapters_set"
    | "path_new"
    | "path_set"
    | "path_close"
    | "node_set"
    | "promote"
    | "unpromote"
    | "path_reward"
    | "path_levels"
    | "path_questions"
    | "question_answer"
    | "path_xp"
    | "path_from_draft"
    | "milestone_new"
    | "milestone_set"
    | "contact_new"
    | "contact_set"
    | "contact_delete"
    | "contacts_import"
    | "time_add"
    | "time_set"
    | "time_remove"
    | "time_log"
    | "time_import"
    | "time_type_set"
    | "time_type_remove"
    | "time_category_set"
    | "time_category_remove"
    | "checklist_new"
    | "checklist_set"
    | "checklist_delete"
    | "entry_add"
    | "entry_set"
    | "entry_delete"
    | "entry_move"
    | "entry_relist"
    | "entry_promote"
    | "entry_from_item"
    | "entry_to_item"
    | "task_delete";
  id?: string;
  draft?: PathDraftReport;
  /**
   * `contacts_import`: what was made of the text; `time_import`: what was made of the document (a dry run: what would be).
   */
  report?: ContactImportReport | TimeImportReport;
  /**
   * `meeting_close`: the meeting has no `## Ergebnis` afterwards (allowed: a hint for the front end).
   */
  without_result?: boolean;
  /**
   * `meeting_followups`: one entry per follow-up line it worked on: the task made of it (`id`) or why not (`error`).
   */
  items?: {
    n: number;
    ok: boolean;
    id?: string;
    error?: string;
    note?: string;
  }[];
  /**
   * `board_save`: the preview of the board below its folder (`assets/boards/<name>.svg`).
   */
  preview?: string;
  /**
   * The version of a file: `sha256:` and 16 hex digits of the hash of its bytes.
   */
  etag?: string;
  /**
   * `board_save`: true when the board was new, false when it replaced one. A meeting operation on an occurrence of a series without a file: true when the operation made (a dry run: would make) its file (capability `meeting_series`). `time_add`: always true (an entry was added, the day file may have been there).
   */
  created?: boolean;
  ok: boolean;
  /**
   * `would_*` is what a dry run says; `blocked` is a move that cannot be made, or a `path_from_draft` draft with findings (nothing written).
   */
  outcome:
    | "changed"
    | "unchanged"
    | "created"
    | "done"
    | "would_change"
    | "would_create"
    | "would_done"
    | "would_move"
    | "moved"
    | "deleted"
    | "would_delete"
    | "closed"
    | "would_close"
    | "removed"
    | "would_remove"
    | "blocked"
    | "failed";
  /**
   * `node_set`: the learning point as it is now (capability `node_set`).
   */
  node?: {
    line: number;
    key?: string;
    state: "open" | "learned" | "seen" | "dropped" | "blocked";
    /**
     * `node_set` that wrote XP: the point's own XP now; absent when removed (capability `xp`).
     */
    xp?: number;
  };
  affected?: TimeTypesAffected;
  /**
   * `time_log`: the entry it began, as it is written, and the running one it ended (capability `time_log_entry`). A dry run says the same with nothing written: the preview of a line.
   */
  logged?: {
    /**
     * The time after rounding to the quarter hour.
     */
    start: string;
    /**
     * Absent for an open entry (`open`).
     */
    end?: string;
    /**
     * The entry has no end yet; absent otherwise.
     */
    open?: true;
    type: TimeType;
    /**
     * May be empty (`Pause`).
     */
    title: string;
    tags: string[];
    /**
     * The entry that ran and ends now where the new one begins; absent when none ran.
     */
    ended?: {
      start: string;
      end: string;
      type: TimeType;
      title: string;
    };
  };
  /**
   * `time_add`, `time_set` with `point`: the learning point the entry names now (capability `time_point`). `changed`: the point got its key by this operation (a dry run: would get it), so the path file changed too and `changed_ids` names the path.
   */
  linked?: {
    /**
     * The learning path, `<area>/<slug>`.
     */
    id: string;
    key: string;
    /**
     * The line of the point in the text below the frontmatter.
     */
    line: number;
    changed: boolean;
    /**
     * The version of a file: `sha256:` and 16 hex digits of the hash of its bytes.
     */
    etag_after?: string;
  };
  progress?: PathProgress3;
  /**
   * `path_reward`: the level as it is now (capability `path_reward`).
   */
  level?: {
    ref: string;
    line: number;
    given: boolean;
  };
  /**
   * `entry_promote`: the entry of a checklist the new task was made from, `_list-<list>/<slug>` (capability `checklists`); `id` is the new task. `entry_relist`: the entry where it was (capability `entry_relist`); `id` is the entry in its new list. `entry_from_item`: the entry whose text the point left; `id` is the new entry. `entry_to_item`: the entry that is gone; `id` is the entry whose text took it (capability `entry_children`).
   */
  from?: string;
  /**
   * The learning point a task was promoted from: `<container id>#<key>`, the container a learning path or a task with `## Lernpunkte` (capability `outcome`).
   */
  promoted_from?: string;
  /**
   * `promote`: the lines of the point's subtree that moved into the task.
   */
  moved?: number;
  /**
   * `promote`, `unpromote`: the open tasks of points promoted below the moved one, whose `point` now names the new container.
   */
  repointed?: string[];
  /**
   * `unpromote`: the path or task the point is in.
   */
  container?: string;
  etag_before?: Etag;
  etag_after?: Etag;
  /**
   * `entry_promote` with `children`: the entries below it that could not be deleted (`take`) or moved up (`keep`) after the task was made; they stand in the list (capability `entry_children`).
   */
  left?: string[];
  inverse?: Inverse;
  /**
   * What a reorder wrote: these `set` operations give every file it wrote its old `order` back (send them all instead of `inverse`, which only restores the place: a task that had no `order` would keep one, and the neighbours the move numbered stay numbered).
   */
  restore?: Inverse[];
  /**
   * `question_answer`: the question after the answer (capability `learn_questions`).
   */
  question?: {
    /**
     * Names the question by its text, whatever its number: what `question_answer` takes.
     */
    key: string;
    /**
     * The question, one line (Markdown, untrusted).
     */
    text: string;
    /**
     * `new`: never answered, and so never due.
     */
    state: "due" | "later" | "new";
    /**
     * A calendar day, YYYY-MM-DD.
     */
    answered: string;
    /**
     * Whether it was known then.
     */
    known: boolean;
    /**
     * Known so many times in a row, each time when it was due (known before its day counts for nothing).
     */
    streak: number;
    /**
     * A calendar day, YYYY-MM-DD.
     */
    due: string;
  };
  /**
   * `path_questions`: the questions written or taken out, as they stand in the file (capability `path_questions`).
   */
  questions?: string[];
  /**
   * Ids whose files this operation wrote (a dry run: none).
   */
  changed_ids: string[];
  /**
   * What happened to the generated index of the area, once for the whole request.
   */
  index?: {
    action: "written" | "removed" | "unchanged" | "stale" | "error";
    error?: string;
  };
  error?: OperationError;
  file?: string;
  /**
   * `reorder`: the group the move happened in, `status|eff_prio` of the plan; `work_order|eff_prio` for a move in the working order of an area (capability `reorder_area`).
   */
  group?: string;
  renumbered?: boolean;
  /**
   * `plan_new`: the file name (without `.md`) the plan got or would get.
   */
  slug?: string;
  /**
   * `meeting_new` with `prep` (capability `meeting_prep`): the preparation task made with the meeting (due the day before it, named in its `tasks:`). A dry run names the id it would get.
   */
  prep?: {
    id: string;
    file?: string;
  };
  /**
   * `plan_new`: the slug asked for was taken, so another one was chosen.
   */
  renamed?: boolean;
  /**
   * `attach`: the path of the new asset below the task folder, e.g. `assets/shot.png`.
   */
  asset?: string;
  /**
   * `attach`: the Markdown that links the asset (an image gets `![name](path)`), to put into the task.
   */
  link?: string;
  writes?: number;
  /**
   * `history_record`: the rows written into the series (a dry run: that would be written).
   */
  rows?: number;
  /**
   * `history_record`: the rows written into the series of the learning paths (`_Telemetry/history/learn-YYYY-MM.jsonl`; a dry run: that would be written). Capability `learn_history`.
   */
  learn_rows?: number;
  /**
   * `history_record`: the month file of the learning series, relative to the vault. Capability `learn_history`.
   */
  learn_file?: string;
  to?: string;
  steps_ticked?: number;
  plans_closed?: string[];
  /**
   * `done` with `keep_plan`: the plans this finish would have closed and left open (only when there are some).
   */
  plans_kept?: string[];
  /**
   * The learning paths the closed plans leave open (capability `path_plan`; only when there are some).
   *
   * @minItems 1
   */
  paths_open?: [string, ...string[]];
  /**
   * The projects this finish closed after the plan (capability `projects`).
   */
  projects_closed?: string[];
  /**
   * `done`, `reopen`, `move_area` and `attach`: how many relative links of other files were mended because the task's file moved, and in how many files (only when there were some; capability `relinked`).
   */
  relinked?: {
    links: number;
    files: number;
  };
  /**
   * `move_area`, `done`, `reopen` and `attach`: the files of other tasks this operation wrote to (a changed id, a mended link), each with its version before and after. A caller that holds `etag_before` of such a task may send `etag_after` in the next request; within one request the engine does so itself (capability `move_versions`; only when there were some).
   *
   * @minItems 1
   */
  versions?: [
    {
      id: string;
      etag_before: Etag;
      etag_after: Etag;
    },
    ...{
      id: string;
      etag_before: Etag;
      etag_after: Etag;
    }[]
  ];
  /**
   * The milestones this operation reached: their last member was finished by it (capability `milestones`; only when there is one).
   */
  milestones_reached?: string[];
  /**
   * The reached milestones this operation set back to `doing`: a member of theirs is open again; `reached` stays (capability `milestones`; only when there is one).
   */
  milestones_reopened?: string[];
  /**
   * `done`, `node_set`, `path_close`: the routines that waited for what this operation finished (`repeat_after`) and got their first `due` (capability `repeat_steps`; only when there is one). Their ids are in `changed_ids`.
   */
  routines_started?: {
    id: string;
    due: Date;
    after: string;
  }[];
  /**
   * `done`: the learning point the task was promoted from, set to the state of the finish (capability `outcome`).
   */
  point?: {
    container: string;
    key: string;
    state: "open" | "learned" | "seen" | "dropped" | "blocked";
    changed: boolean;
    /**
     * The point was left as it was: it is on or under a `{safety}` mark and the finish carried no `ack`; the notes say so (capability `path_marks`).
     */
    held?: true;
  };
  notes?: string[];
  move?: MovePlan;
  /**
   * `move_area`: the id the task has after the move.
   */
  new_id?: string;
  /**
   * `move_area`: the places that named the old id and now name the new one.
   */
  rewritten?: {
    kind: "blocked_by" | "after" | "refs" | "plan_target" | "meeting" | "milestone";
    id: string;
  }[];
}
/**
 * `path_from_draft`: what the draft was found to be (capability `path_from_draft`).
 */
export interface PathDraftReport {
  findings: {
    line: number;
    code: string;
    severity: "error" | "warn" | "info";
    message: string;
  }[];
  hints: {
    line: number;
    code: string;
    severity: "error" | "warn" | "info";
    message: string;
  }[];
  tasks: {
    id: string;
    area: string;
    line: number;
  }[];
}
/**
 * What `contacts_import` made of a vCard or CSV text (capability `contacts_import`): the contacts made (a dry run: would make, with the ids they would get), the duplicates (a mail a contact of the vault or an earlier record holds; `of` is the holder, which is never overwritten), the refused records, what was not taken over, and notes on the file (the delimiter found). `index` is the number of the card or row. No text names a mail address or a number.
 */
export interface ContactImportReport {
  created: {
    index: number;
    id: string;
    name: string;
  }[];
  duplicates: {
    index: number;
    name: string;
    of: string;
  }[];
  refused: {
    index: number;
    name?: string;
    reason: string;
  }[];
  problems: {
    index: number;
    name?: string;
    text: string;
  }[];
  messages: string[];
}
/**
 * What `time_import` made of a `time-blocks/1` document (capability `time_ops`; a dry run: what it would make), per day and in all. An entry of the source changed by hand stays and is named in `conflicts` (`edited`: the document has a new version of it; `edited_gone`: the document has none). A day that failed (a line the engine cannot read, another zone) is named with its `error` and the others go on.
 */
export interface TimeImportReport {
  source: string;
  added: number;
  replaced: number;
  removed: number;
  unchanged: number;
  kept: number;
  failed: number;
  conflicts: {
    id: string;
    key: string;
    why: "edited" | "edited_gone";
  }[];
  days: {
    id: string;
    date: Date;
    outcome: "changed" | "unchanged" | "would_change" | "failed";
    added: number;
    replaced: number;
    removed: number;
    unchanged: number;
    kept: number;
    etag_after?: Etag;
    error?: string;
    code?: string;
  }[];
  /**
   * No longer given (since 2026-12-07 `time_import` refuses an iCalendar text, `details.problem` `ics_overlay_only`; the capability `time_import_ics` is gone): what the engine made of the iCalendar text. `events` read, `entries` made of them (an event over midnight or over several days is one per day), `skipped` events left out; `messages` name an event left out or read in part (a repeat read only once) by its number, never its title.
   */
  ics?: {
    events: number;
    entries: number;
    skipped: number;
    messages: string[];
  };
}
/**
 * `time_type_set`, `time_category_set` that change what a type counts as, a dry run too: the entries it changes (capability `time_types_edit`); absent when no effect changes.
 */
export interface TimeTypesAffected {
  entries: number;
  /**
   * A calendar day, YYYY-MM-DD.
   */
  since?: string;
  /**
   * A calendar day, YYYY-MM-DD.
   */
  until?: string;
  /**
   * The types that count otherwise, with or without entries.
   */
  types: string[];
  /**
   * What changes. `shared_minutes`: with which other entries a minute is counted once.
   */
  changes: ("counts_as_work" | "reduces_target" | "shared_minutes")[];
  /**
   * A day file could not be read whole: there may be more.
   */
  incomplete?: true;
}
/**
 * Progress over leaves, counted apart: learned, seen, dropped, open (blocked ones counted as open and once more as blocked).
 */
export interface PathProgress3 {
  learned: number;
  seen: number;
  dropped: number;
  open: number;
  blocked: number;
  total: number;
}
/**
 * The operation that undoes a change: send it as a new operation (its `if_match` is the version the change left). A key the change added is `null` in the patch of a `set`.
 */
export interface Inverse {
  op:
    | "set"
    | "reorder"
    | "tick_step"
    | "answer"
    | "set_body"
    | "set_section"
    | "move_area"
    | "view_save"
    | "view_delete"
    | "plan_set"
    | "project_set"
    | "meeting_set"
    | "meeting_attend"
    | "path_set"
    | "node_set"
    | "unpromote"
    | "path_reward"
    | "path_levels"
    | "path_questions"
    | "path_xp"
    | "milestone_set"
    | "contact_new"
    | "contact_set"
    | "contact_delete"
    | "time_add"
    | "time_set"
    | "time_remove"
    | "time_type_set"
    | "time_type_remove"
    | "time_category_set"
    | "time_category_remove"
    | "checklist_new"
    | "checklist_set"
    | "checklist_delete"
    | "entry_add"
    | "entry_set"
    | "entry_delete"
    | "entry_move"
    | "entry_relist"
    | "entry_from_item"
    | "entry_to_item"
    | "chapters_set";
  /**
   * `chapters_set`: the recording (capability `chapters`).
   */
  asset?: string;
  /**
   * `chapters_set`: the chapters there were (capability `chapters`); an empty list when there was no file.
   */
  chapters?: {
    list: Chapter[];
  };
  /**
   * `time_add` as the inverse of `time_remove`: the calendar entry as it was, with where it came from (capability `time_ops`); `id` is its day. `extra` and `unknown_type` are what the engine does not know of it (capability `time_restore`): send them back as they are.
   */
  entry?: {
    /**
     * The unknown attributes, `key=value` each.
     */
    extra?: string[];
    /**
     * `type` is a word the engine does not know.
     */
    unknown_type?: true;
    [k: string]: unknown;
  };
  /**
   * `node_set` that wrote XP: the XP the point had (capability `xp`).
   */
  xp?: number;
  /**
   * `node_set` that reopens a point closed under `{safety}`: the inverse closes it again and carries the ack (capability `path_marks`).
   */
  ack?: true;
  /**
   * `node_set` that wrote XP on a point that had none: remove them again (capability `xp`).
   */
  xp_clear?: true;
  /**
   * `path_reward`: the level, its number or `done` (capability `path_reward`).
   */
  level?: string;
  /**
   * `path_reward`: whether the reward was granted before.
   */
  given?: boolean;
  levels?: LevelsSpec;
  /**
   * `path_questions` that took questions out: they come back at the end of the list (capability `path_questions`).
   */
  add?: string[];
  /**
   * `path_questions` that added questions: take them out again (capability `path_questions`).
   */
  remove?: string[];
  /**
   * `path_xp`: the XP each point had, by its key or `#<index>`; `""` where it had none (capability `path_xp`).
   */
  points?: {
    [k: string]: number | "";
  };
  /**
   * `path_xp`: the reward each level had, by its number or `done`; `""` where it had none (capability `path_xp`).
   */
  rewards?: {
    [k: string]: string;
  };
  /**
   * `unpromote`: the path or task the learning point is in.
   */
  container?: string;
  /**
   * `node_set`, `unpromote`: the learning point, its key or `#<index>`.
   */
  point?: string;
  /**
   * `node_set`: the state the point had.
   */
  state?: "open" | "learned" | "seen" | "dropped" | "blocked";
  /**
   * `node_set`: the reason the point had.
   */
  reason?: string;
  /**
   * `node_set` that wrote a note or a `result`: the note the point had, `""` when it had none (capabilities `node_note`, `node_result`).
   */
  note?: string;
  /**
   * `tick_step` of a meeting: the section of the item (`agenda`, `followups`).
   */
  section?: "agenda" | "followups";
  /**
   * `meeting_attend`: the participant, by name.
   */
  name?: string;
  /**
   * `meeting_attend`: whether the participant is to be ticked present.
   */
  present?: boolean;
  id: string;
  /**
   * `tick_step`: the number of the step.
   */
  n?: number;
  /**
   * `tick_step`: whether the step is to be ticked (true) or open (false).
   */
  done?: boolean;
  /**
   * `answer`: the key (`q1`) of the question.
   */
  question?: string;
  /**
   * `answer`: the option that was ticked.
   */
  option?: number;
  /**
   * `answer`: true when no option was ticked, the question was open.
   */
  clear?: boolean;
  /**
   * `set_body`: the text below the frontmatter that the task had.
   */
  body?: string;
  /**
   * `set_section`: the heading of the section that was replaced.
   */
  heading?: string;
  /**
   * `set_section`: the text the section had below its heading.
   */
  text?: string;
  /**
   * `move_area`: the area the task came from (`id` is the id it has now).
   */
  to_area?: string;
  /**
   * `view_save`: the view as it was (a `view_save` with it puts it back).
   */
  view?: {};
  patch?: {};
  /**
   * `contact_new` as the inverse of `contact_delete`: the frontmatter fields the contact had; `checklist_new` and `entry_add` as the inverse of a delete: `created` (and `done`) of the list or entry (capability `checklists`), and the entry's `rank` as a number (capability `entry_order`), `favorite` as true (capability `entry_favorite`) and `parent`, the slug of the entry it stood under (capability `entry_nest`); `entry_relist`: the `rank` the entry had in the list it came from, absent when it had none (capability `entry_relist`).
   */
  fields?: {};
  /**
   * `checklist_new`, `checklist_set`, `entry_add`, `entry_set`: the title the list or entry had (capability `checklists`).
   */
  title?: string;
  /**
   * A calendar day, YYYY-MM-DD.
   */
  done_on?: string;
  /**
   * `entry_set`: whether the entry was pinned on top of its list (capability `entry_favorite`).
   */
  favorite?: boolean;
  /**
   * `entry_set`: the id of the entry it stood nested under, empty when it stood at the top (capability `entry_nest`).
   */
  parent?: string;
  /**
   * `entry_from_item`: the point of the entry's text to make an entry again, 1-based (capability `entry_children`).
   */
  item?: number;
  /**
   * `entry_to_item`: the place among the points of the text the entry goes back to, 1-based (capability `entry_children`).
   */
  at?: number;
  /**
   * `entry_relist`: the list the entry came from (capability `entry_relist`); `id` is the entry where it is now.
   */
  list?: string;
  /**
   * `entry_add`, `entry_set`: the tags the entry had (capability `checklists`).
   */
  tags?: string[];
  /**
   * `reorder`, `entry_move`: the task or entry to go right after (capability `entry_order` for an entry).
   */
  after?: string;
  /**
   * `reorder`, `entry_move`: the task or entry to go right before (capability `entry_order` for an entry).
   */
  before?: string;
  /**
   * `reorder`: the list the caller moved in, for the tasks the move has to number (capability `reorder_basis`). `plan` (the default): the order of the plan; `work_order`: the order `tasks.work_order` lists them in the `area`.
   */
  basis?: "plan" | "work_order";
  /**
   * `reorder` with the basis `work_order`: the area (or group) whose working order the move was made in (capability `reorder_area`).
   */
  area?: string;
  /**
   * `time_remove` as the inverse of `time_log`: the entry that `time_log` ended (its place in the day) and the end it had, or `open` (capability `time_log`). Send it back as it is.
   */
  previous?: {
    n: number;
    patch: {};
  };
  if_match?: Etag;
}
/**
 * `path_levels`: the levels the path had (capability `path_levels`); absent when its `## Level` held lines a spec cannot carry.
 */
export interface LevelsSpec {
  /**
   * At most 20 levels (no `maxItems`: the type generator would make tuples of it).
   */
  list: {
    /**
     * XP, or percent (1 to 100).
     */
    threshold: number;
    unit: "xp" | "percent";
    name?: string;
    /**
     * A picture below `assets/badges/` of the path.
     */
    badge?: string;
    reward?: string;
    /**
     * The reward was granted (only with a reward).
     */
    given?: boolean;
  }[];
  done?: {
    reward?: string;
    given?: boolean;
  };
}
/**
 * Why an operation did not happen. `details` names ids, keys and values (`expected` and `actual` of a conflict, the `problems` of a refused relation, `field`/`value`/`char`/`suggestion` of a word that is no kebab-case word), never a path.
 */
export interface OperationError {
  code: ErrorCode;
  message: string;
  retryable: boolean;
  details?: {
    /**
     * What to do instead, in words (`milestone_set` that would keep a complete milestone of `close: auto` open: set `close: manual`).
     */
    hint?: string;
    /**
     * A word that must be kebab-case (a phase, an entry of the phases) was not: the field it was given for (`phase`). Of `time_type_set` and `time_category_set`: the field whose value is refused (`name` for the `id`, a key of the `patch`, `label.de`, `label.en`), absent when it is no single field.
     */
    field?: string;
    /**
     * The word as it was given.
     */
    value?: string;
    /**
     * The first character that is not allowed (`-` when the hyphens are wrong); absent for an empty word.
     */
    char?: string;
    /**
     * A word that would do: umlauts and ß written out (`ü` -> `ue`), lower case, other characters as single hyphens. Absent when nothing usable is left.
     */
    suggestion?: string;
  };
}
/**
 * What moving a task to another area would do and break (stage 1 of `move_area`: a report, nothing is written).
 */
export interface MovePlan {
  new_id: string;
  to_area: string;
  from: string;
  to: string;
  folder: boolean;
  conflicts: {
    code: string;
    message: string;
  }[];
  /**
   * Places that name the old id and would dangle.
   */
  references: {
    kind: "blocked_by" | "after" | "plan_target" | "refs" | "document" | "meeting" | "milestone";
    id?: string;
    path?: string;
  }[];
  notes: string[];
}
