// Checks the machine contract tasks-export/1 from the outside, the way a client would meet it.
//
//   npm ci && node check.mjs            checks everything, writes nothing, exit 1 on any failure
//   node check.mjs --write              also regenerates schemas/tasks-export/1/tasks-export.d.ts
//
// What it proves:
//  1. every golden document (TESTS/golden/tasks-export-1/*.json, made by the Lua engine) is valid against the JSON
//     Schema (draft 2020-12, Ajv in strict mode: a mistake in the schema itself fails too);
//  2. documents that break the contract are refused (a field nobody listed, a status outside the enum, ...), so the
//     schema is not just "accepts everything";
//  3. the rules for a reader hold: a higher schema is refused, unknown fields are ignored, an unknown enum word is
//     "unknown", a missing field is unknown and never 0;
//  4. the TypeScript types generated from the schema are the committed ones, and none of them is `never[]` (what the
//     generator makes of a tuple).

import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import Ajv2020 from "ajv/dist/2020.js";
import addFormats from "ajv-formats";
import { compile } from "json-schema-to-typescript";

const here = path.dirname(fileURLToPath(import.meta.url));
const repo = path.resolve(here, "..");
const schemaPath = path.join(
  repo,
  "schemas/tasks-export/1/tasks-export.schema.json",
);
const typesPath = path.join(repo, "schemas/tasks-export/1/tasks-export.d.ts");
const goldenDir = path.join(repo, "TESTS/golden/tasks-export-1");
const write = process.argv.includes("--write");

let failures = 0;
const report = (ok, name, detail = "") => {
  if (!ok) failures += 1;
  console.log(`${ok ? "PASS" : "FAIL"}  ${name}${detail ? ": " + detail : ""}`);
};

const schema = JSON.parse(fs.readFileSync(schemaPath, "utf8"));

// ---- 1. the schema compiles (strict) and the goldens validate
const ajv = new Ajv2020({ strict: true, allErrors: true });
addFormats(ajv);
let validate;
try {
  validate = ajv.compile(schema);
  report(true, "schema compiles in strict mode (draft 2020-12)");
} catch (e) {
  report(false, "schema compiles in strict mode", e.message);
  process.exit(1);
}

const goldens = fs
  .readdirSync(goldenDir)
  .filter((f) => f.endsWith(".json"))
  .sort();
report(
  goldens.length >= 8,
  "golden documents found",
  `${goldens.length} files`,
);
const docs = {};
for (const file of goldens) {
  const doc = JSON.parse(fs.readFileSync(path.join(goldenDir, file), "utf8"));
  docs[file.replace(/\.json$/, "")] = doc;
  const ok = validate(doc);
  report(
    ok,
    `golden ${file} (${doc.kind})`,
    ok
      ? ""
      : JSON.stringify(
          validate.errors
            .slice(0, 3)
            .map((e) => `${e.instancePath} ${e.message}`),
        ),
  );
}

// ---- 2. documents that break the contract are refused
const mutate = (name, base, fn) => {
  const copy = structuredClone(docs[base]);
  fn(copy);
  report(!validate(copy), `refused: ${name}`);
};
mutate("an unknown top-level field", "snapshot", (d) => (d.surprise = 1));
mutate("an unknown task field", "snapshot", (d) => (d.tasks[0].surprise = 1));
mutate(
  "a status outside the enum",
  "snapshot",
  (d) => (d.tasks[0].status = "someday"),
);
mutate(
  "a readiness state nobody defined",
  "snapshot",
  (d) => (d.tasks[0].readiness.state = "maybe"),
);
mutate("a day of a path that is none", "path-hours", (d) => (d.path.due = "soon"));
mutate("a due_plan without its days", "path-hours", (d) => delete d.path.due_plan.in_days);
mutate("an unknown field in due_plan", "path-hours", (d) => (d.path.due_plan.weeks = 8));
mutate("a question with a state nobody listed", "learn-questions", (d) => (d.items[0].state = "soon"));
mutate("a question named by its number", "learn-questions", (d) => (d.items[0].key = "3"));
mutate("a question without its text", "learn-questions", (d) => delete d.items[0].text);
mutate("a prio of 4", "snapshot", (d) => (d.tasks[0].prio = 4));
mutate("an empty code place", "snapshot", (d) => (d.tasks.find((t) => t.code).code = [""]));
mutate("51 code places", "snapshot", (d) => (d.tasks.find((t) => t.code).code = Array(51).fill("lua/x.lua")));
mutate("a code place of 301 characters", "snapshot", (d) => (d.tasks.find((t) => t.code).code = ["a".repeat(301)]));
mutate("a ladder of 13 intervals", "task-ladder", (d) => (d.task.repeat = Array(13).fill("1w").join(",")));
mutate("a ladder with a space", "task-ladder", (d) => (d.task.repeat = "1w, 4w"));
mutate("a round 0 of a ladder", "task-ladder", (d) => (d.task.repeat_step = 0));
mutate("a last round that is not true", "donepreview-ladder-last", (d) => (d.ends_routine = false));
mutate("a claim role nobody defined", "claim-place", (d) => (d.task.claim.role = "server"));
mutate("a claim place with a field nobody defined", "claim-place", (d) => (d.task.claim.where.path = "x"));
mutate("an empty claim place", "claim-place", (d) => (d.task.claim.where = {}));
mutate("a claim session without id", "claim-place", (d) => delete d.task.claim.session.id);
mutate("a claim host with a blank", "claim-place", (d) => (d.task.claim.host = "two words"));
mutate("a sheet state nobody defined", "task-alpha", (d) => (d.task.sheets.state = "purple"));
mutate("sheet counts without a state", "task-alpha", (d) => delete d.task.sheets.counts.inbox);
mutate(
  "an effort that is no size or duration",
  "snapshot",
  (d) => (d.tasks[0].effort = "huge"),
);
mutate(
  "a task without its problems list",
  "snapshot",
  (d) => delete d.tasks[0].problems,
);
mutate("an empty touches of a task", "snapshot-touches", (d) => (d.tasks.find((t) => t.touches).touches = []));
mutate("touched_by without open", "snapshot-touches", (d) => delete d.plans.find((p) => p.touched_by).touched_by.open);
mutate("a touched_by of -1 open", "snapshot-touches", (d) => (d.plans.find((p) => p.touched_by).touched_by.open = -1));
mutate("paths_percent above 100", "snapshot-project-paths", (d) => (d.projects.find((p) => p.rollup.paths_total).rollup.paths_percent = 101));
mutate("paths_total of 0", "snapshot-project-paths", (d) => (d.projects.find((p) => p.rollup.paths_total).rollup.paths_total = 0));
mutate("a project_kind nobody defined", "snapshot-project-paths", (d) => (d.projects.find((p) => p.project_kind).project_kind = "work"));
const overview = (d) => d.projects.find((p) => p.includes);
mutate("an empty includes of a project", "snapshot-project-includes", (d) => (overview(d).includes = []));
mutate("an included project without its kind", "snapshot-project-includes", (d) => delete overview(d).includes[0].kind);
mutate("sums of an overview without paths_done", "snapshot-project-includes", (d) => delete overview(d).with_included.paths_done);
mutate("a grouping field nobody defined", "groupings-touches", (d) => (d.fields[0].field = "touched"));
mutate("study time that calls itself work", "time-study", (d) => (d.calendar = "work"));
mutate("a case kind nobody defined", "time-entries", (d) => (d.items.find((e) => e.case_kind).case_kind = "jira"));
mutate("a case flow nobody defined", "time-entries", (d) => (d.items.find((e) => e.case_flow).case_flow = "weekly"));
mutate("a project with a blank", "time-entries", (d) => (d.items.find((e) => e.project).project = "two words"));
mutate("a case row kind nobody defined", "time-stats", (d) => (d.cases[0].case_kind = "jira"));
mutate("a project row with a field nobody defined", "time-stats", (d) => (d.projects[0].surprise = 1));
mutate("an entry key with a capital letter", "time-entries", (d) => (d.items.find((e) => e.aid).aid = "AB12cd34"));
mutate("a time asset without its link", "time-entries", (d) => delete d.items.find((e) => e.assets).assets[0].link);
mutate("a time asset kind nobody defined", "time-entries", (d) => (d.items.find((e) => e.assets).assets[0].kind = "pdf"));
mutate("a study entry with an id of another folder", "time-study", (d) => (d.items[0].id = "lib.nvim/TIME/2026-01-05#1"));
mutate("time per path without the study time", "time-by-path", (d) => delete d.paths[0].study);
mutate("time per path of a point as a path", "time-by-path", (d) => (d.paths[0].id = "lib.nvim/rust#ownership"));
mutate("a path in a state nobody defined", "time-by-path", (d) => (d.paths[0].state = "gone"));
mutate("time per path in hours", "time-by-path", (d) => (d.totals.total.minutes = 1.5));
mutate("an unknown attribute without a value", "result-time-restore", (d) => (d.results[0].inverse.entry.extra = ["colour"]));
mutate("a linked point without its key", "result-time-point", (d) => delete d.results[0].linked.key);
mutate("a learning path that is a point only", "time-study", (d) => (d.items[0].path = "#ownership"));
mutate("a gap of no minute", "time-entries", (d) => (d.gaps[0].minutes = 0));
mutate("a colour place that is none", "time-custom-types", (d) => (d.time_categories.at(-1).colour = 0));
mutate("a category that counts as an unknown thing", "time-custom-types", (d) => (d.time_categories.at(-1).counts_as = "play"));
mutate("types without the categories", "time-types", (d) => delete d.time_categories);
mutate("an own category that counts as an unknown thing", "time-types", (d) => (d.own.categories[0].counts_as = "play"));
mutate("a type file version that is none", "time-types", (d) => (d.etag = ""));
mutate("a begun entry without its time", "result-time-log", (d) => delete d.results[0].logged.start);
mutate("an effect nobody defined", "result-time-types", (d) => (d.results[1].affected.changes = ["colour"]));
mutate("a built-in type that says custom: false", "time-custom-types", (d) => (d.time_types[0].custom = false));
mutate("a gap to the end of the day", "time-entries", (d) => (d.gaps[0].end = "24:00"));
mutate("a vault id that is not a string", "snapshot", (d) => (d.vault.id = 7));
mutate("a release state the engine does not have", "release-state", (d) => (d.items[0].state = "overdue"));
mutate("a release suggestion that is no tag", "release-state", (d) => (d.items[1].suggest = "next"));
mutate("a views_rev that is no rev", "snapshot", (d) => (d.views_rev = "views:3"));
mutate("schema 2", "hello", (d) => (d.schema = 2));
mutate("a milestone member of a kind the engine does not have", "milestone", (d) => (d.members[0].kind = "epic"));
mutate("a milestone without its progress", "milestones", (d) => delete d.items[0].progress);
mutate("a milestone closed in a way the engine does not have", "milestones", (d) => (d.items[0].close = "vote"));
mutate("a milestone reached on no date", "milestone", (d) => (d.milestone.reached = "soon"));
mutate("a list with an option the engine does not have", "lists-builtin", (d) => (d.lists[0].options.colour = "red"));
mutate("a list from a source of its own", "lists-builtin", (d) => (d.lists[0].source = "cloud"));
mutate("a checklist entry whose rank is text", "checklist-order", (d) => (d.items[2].rank = "1000"));
mutate("an inverse move of an operation the engine does not have", "result-entry-move", (d) => (d.results[0].inverse.op = "entry_shuffle"));
mutate("a checklist entry that is a favorite as false", "checklist-favorite", (d) => (d.items[0].favorite = false));
mutate("an inverse pin whose favorite is text", "result-entry-favorite", (d) => (d.results[0].inverse.favorite = "no"));
mutate("an inverse relist without a known field", "result-entry-favorite", (d) => (d.results[3].inverse.rank = 1000));
// every option a stored list can carry (lists.FIELD_ORDER) is one the schema takes
{
  const copy = structuredClone(docs["lists-builtin"]);
  copy.lists[0].options.overdue = true;
  report(validate(copy), "accepted: a list with the switch overdue");
}
mutate("a list that leaves out tags as a list, not a comma word", "lists-not-tag", (d) => (d.lists.find((l) => l.options.not_tag).options.not_tag = ["needs-live-test"]));
{
  const copy = structuredClone(docs["lists-not-tag"]);
  report(validate(copy), "accepted: a list with not_tag");
}
mutate("a plan release with a target the engine does not have", "snapshot-release", (d) => (d.plans[0].release[0].want = "huge"));
mutate("a plan release as text, not a list", "snapshot-release", (d) => (d.plans[0].release = "tasks.nvim@minor"));
mutate("a plan release entry without its repository", "snapshot-release", (d) => delete d.plans[0].release[0].repo);
mutate("an empty plan release (the field is left out instead)", "snapshot-release", (d) => (d.plans[0].release = []));
mutate("a project release with an option of its own", "snapshot-release", (d) => (d.projects[0].release[0].gate = "hard"));
mutate("a grouping by a field the engine does not have", "groupings", (d) => (d.fields[0].field = "colour"));
mutate("a grouping that is written by an operation the engine does not have", "groupings", (d) => (d.fields[0].mode = "drag"));
mutate("a view drawn in a way the engine does not have", "views", (d) => (d.views[0].display = "cube"));
mutate("a view grouped by a field the engine does not have", "views", (d) => (d.views[0].group_by = "colour"));
mutate("a view with rows by a misspelt touches", "views", (d) => (d.views.find((v) => v.group_by2).group_by2 = "touched"));
// a view grouped by the plans its tasks play into (capability `touches`), in columns and as matrix rows
{
  const copy = structuredClone(docs["views"]);
  copy.views[0].group_by = "touches";
  copy.views.find((v) => v.group_by2).group_by2 = "touches";
  report(validate(copy), "accepted: a view grouped by touches");
}
mutate("a view without the version of its file", "views", (d) => delete d.views[0].etag);
mutate("a routine the finish starts without what it waits for", "donepreview-starts-routines", (d) => delete d.starts_routines[0].after);
mutate("a learn point that needs a result said as false", "learn-next", (d) => (d.items.find((i) => i.path === "lib.nvim/uebungen").points[1].needs_result = false));
mutate("a view that leaves out a tag given as a word, not a list", "views", (d) => (d.views[0].select.no_tags = "needs-live-test"));
mutate("an inverse of a view that is neither a save nor a delete", "result-views", (d) => (d.results[0].inverse.op = "view_rename"));
mutate("an inverse delete of a view without the version it deletes", "result-views", (d) => delete d.results[0].inverse.if_match);
mutate("an order by a word the engine does not have", "order-roi", (d) => (d.sort = "sideways"));
mutate(
  "a conflict group as a tuple",
  "snapshot",
  (d) => (d.plan.conflict_groups = [[0, ["a/b"]]]),
);
mutate(
  "a digest that is not a digest",
  "areas",
  (d) => (d.digest = "sha256:XYZ"),
);
mutate(
  "an etag with the wrong length",
  "task-alpha",
  (d) => (d.task.etag = "sha256:abc"),
);
mutate(
  "an error code outside the list",
  "error-unsupported-schema",
  (d) => (d.code = "oops"),
);
mutate("a list page without its total", "list-page", (d) => delete d.total);
mutate("a project link that is no web address", "snapshot", (d) => (d.projects[0].links = ["ftp://example.org/x"]));
mutate("a plan folder that is false", "snapshot", (d) => (d.projects[0].folder = false));
mutate("a recording file outside its folders", "meeting-call-files", (d) => (d.meeting.recording = "assets/call.mp4"));
mutate("a transcript in a folder below", "meeting-call-files", (d) => (d.meeting.transcript = "assets/transcripts/a/call.vtt"));
mutate("a recap that is no text", "meeting-call-files", (d) => (d.recap = ["Alpha ships in March."]));
mutate("task assets that are no list", "task-folder-assets", (d) => (d.assets = "assets/boards/sketch.svg"));
mutate("task assets truncated that is false", "task-folder-assets", (d) => (d.assets_truncated = false));
mutate("an icon of a kind nobody defined", "snapshot", (d) => (d.projects[0].icon.kind = "sticker"));
mutate("an icon without its value", "snapshot", (d) => delete d.projects[0].icon.value);
mutate("an icon as plain text", "meeting", (d) => (d.meeting.icon = "handshake"));
mutate("a cover outside assets/", "snapshot", (d) => (d.projects[0].cover = "../x.png"));
mutate("a phase suggestion that is no kebab-case word", "result-projects", (d) => {
  const failed = d.results.find((r) => r.error && r.error.details && r.error.details.suggestion);
  failed.error.details.suggestion = "Einführung";
});
mutate("a meeting source that names no day", "meetings", (d) => (d.items[0].source = "uid-without-day"));
mutate("a meeting with an unknown field", "meetings", (d) => (d.items[0].surprise = 1));
mutate("a meeting of a status nobody defined", "meetings", (d) => (d.items[0].status = "held"));
mutate("a meeting address of a service nobody defined", "meetings", (d) => (d.items[1].online_service = "skype"));
mutate("a meeting address that is no web address", "meetings", (d) => (d.items[1].online = "javascript:alert(1)"));
mutate("a meeting beginning that is no time", "meetings", (d) => (d.items[1].starts_at = "soon"));
mutate("a meeting task that is no id", "meetings", (d) => (d.items[1].tasks = ["alpha"]));
mutate("a notification with a field nobody defined", "meetings", (d) => (d.items[1].notify[0].when = "now"));
mutate("a meetings page without undated", "meetings", (d) => delete d.undated);
mutate("time figures of a type that is no word", "time-stats", (d) => (d.totals[0].type = "Over Time"));
mutate("a calendar entry read with a type that is no word", "time-ics", (d) => (d.blocks.entries[0].type = "Over Time"));
mutate("a time figure in hours", "time-stats", (d) => (d.days[0].work = 1.5));
mutate("a week that is no ISO week", "time-stats", (d) => (d.weeks[0].period = "2026-1"));
mutate("a quarter hour past the day", "time-stats", (d) => (d.quarters[0].slot = 96));
mutate("a weekday 0", "time-stats", (d) => (d.weekdays[0].weekday = 0));
mutate("a day-long entry without its id", "time-stats", (d) => delete d.days[2].all_day[0].id);
mutate("time figures without quarters", "time-stats", (d) => delete d.quarters);
mutate("a calendar export that is no calendar", "time-export-ics", (d) => (d.text = "hello"));
mutate("a calendar export with a title choice nobody defined", "time-export-ics", (d) => (d.titles = "none"));
mutate("a calendar export of the work time by name", "time-export-ics-tasks", (d) => (d.calendar = "work"));
mutate("a calendar export of a calendar nobody defined", "time-export-ics-meetings", (d) => (d.calendar = "all"));
mutate("a calendar export without its count of open entries", "time-export-ics", (d) => delete d.open);
mutate("a calendar entry read without a key", "time-ics", (d) => delete d.blocks.entries[0].key);
mutate("a calendar report without what was left out", "time-ics", (d) => delete d.report.skipped);
mutate("a calendar with a time past the day", "time-ics", (d) => (d.blocks.entries[0].start = "25:00"));
mutate("an open entry that says it is not open", "time-open-entries", (d) => (d.items[2].open = false));
mutate("a sum that is open in words", "time-open-entries", (d) => (d.totals[1].open = "yes"));
mutate("time figures open in words", "time-open-stats", (d) => (d.open = 1));
mutate("an open beginning that says it is none", "time-open-start", (d) => (d.items[0].open_start = false));
mutate("a sum with an open beginning in words", "time-open-start", (d) => (d.totals[0].open_start = "yes"));
mutate("time figures with an open beginning in words", "time-open-start-stats", (d) => (d.open_start = 1));
mutate("a quick proposal without a day", "meeting-parse", (d) => delete d.fields.date);
mutate("a quick proposal with a field meeting_new does not take", "meeting-parse", (d) => (d.fields.status = "done"));
mutate("a quick proposal with a time that is none", "meeting-parse", (d) => (d.fields.time = "25:00"));
mutate("a quick proposal with an address that is no web address", "meeting-parse", (d) => (d.fields.online = "msteams:x"));
mutate("a quick proposal of a service nobody defined", "meeting-parse", (d) => (d.online_service = "skype"));
mutate("a quick proposal that assumed something nobody defined", "meeting-parse-assumed", (d) => (d.assumed = ["time"]));
mutate("a meeting document of a kind of document nobody defined", "meeting", (d) => (d.documents[0].kind = "fax"));
mutate("a participant without a name", "meeting", (d) => delete d.participants[0].name);
mutate("a follow-up task that is no id", "meeting", (d) => (d.followups[0].task = "gamma"));
mutate("an occurrence that says it is not virtual", "meetings-series", (d) => (d.items[0].virtual = false));
mutate("an occurrence on no day", "meeting-occurrence", (d) => (d.meeting.occurrence = "Monday"));
mutate("a contact with an unknown field", "contacts", (d) => (d.items[0].surprise = 1));
mutate("an artifact of a head with an index", "learn-evidence", (d) => (d.items.find((i) => i.head).index = 1));
mutate("a point of evidence without its index", "learn-evidence", (d) => delete d.items.find((i) => !i.head).index);
mutate("a finished task whose day is none", "report-named-by-finished", (d) => (d.items[1].date = "yesterday"));
mutate("a contact without a name", "contacts", (d) => delete d.items[0].name);
mutate("a contact whose mails are one text", "contacts", (d) => (d.items[0].emails = "a@example.org"));
mutate("a contact whose id is no id", "contacts", (d) => (d.items[0].id = "anna"));
mutate("a contact problem without a code", "contacts", (d) => delete d.items[1].problems[0].code);
mutate("a contacts page without a total", "contacts", (d) => delete d.total);
mutate("a contact document without its notes", "contact", (d) => delete d.notes);
mutate("a contact document that cuts nothing out", "contact", (d) => delete d.body_truncated);
mutate("a decision without its options", "decisions", (d) => delete d.items[0].options);
mutate("a decision of an unknown weight", "decisions", (d) => (d.items[0].weight = "high"));
mutate("a decision option that does not say whether the session chose it", "decisions", (d) => delete d.items[0].options[0].ai);
mutate("a decision list without the open count", "decisions", (d) => delete d.open_count);
mutate("a report of an unknown kind", "reports", (d) => (d.items[0].kind = "memo"));
mutate("a report without a title", "reports", (d) => delete d.items[0].title);
mutate("a report whose id is no id", "reports", (d) => (d.items[0].id = "status"));
mutate("a report list without its kind", "reports", (d) => delete d.kind);
mutate("a report document without its references", "report", (d) => delete d.refs);
mutate("a reference of an unknown kind", "report", (d) => (d.refs[0].kind = "url"));
mutate("a reference without its raw text", "report", (d) => delete d.refs[0].raw);
mutate("a commit whose sha is no hex", "report", (d) => (d.refs.find((r) => r.kind === "commit").sha = "zzzzzzz"));
mutate("a rule reference with a key the contract does not know", "report-rules", (d) => (d.refs[0].set = "work"));
mutate("a rule whose id is no rule id", "rule", (d) => (d.rule.id = "abc-12"));
mutate("a rule without its ruleset", "rule", (d) => delete d.rule.ruleset);
mutate("a rule document without its text", "rule", (d) => delete d.text);
mutate("a draft finding without its line", "result-path-from-draft", (d) => delete d.results[2].draft.findings[0].line);
mutate("a draft finding of a severity nobody knows", "result-path-from-draft", (d) => (d.results[2].draft.findings[0].severity = "fatal"));
mutate("a draft answer with a field nobody listed", "result-path-from-draft", (d) => (d.results[0].draft.path = "C:/x"));
mutate("a draft task whose id is no id", "result-path-from-draft", (d) => (d.results[0].draft.tasks[0].id = "tabellen"));
mutate("a draft answer without its tasks", "result-path-from-draft-dry", (d) => delete d.results[0].draft.tasks);
mutate("a history point with a kind nobody knows", "history-dimensions", (d) => (d.points[3].by_kind.epic = 1));
mutate("a history point with a negative count by prio", "history-dimensions", (d) => (d.points[3].by_prio["1"] = -1));
mutate("a history point with some figures by field but not all", "history-dimensions", (d) => delete d.points[3].by_severity);
mutate("a history point with figures by field and no open", "history-dimensions", (d) => delete d.points[0].open);
mutate("an inverse of a contact that is no operation", "result-contacts", (d) => (d.results[0].inverse.op = "contact_rename"));
mutate("a move that names a task without its version after", "result-run", (d) => (d.results.find((r) => r.outcome === "moved").versions = [{ id: "a/b", etag_before: "sha256:0123456789abcdef" }]));
mutate("claims asked for without a word on whether they are shared", "claims-refresh-off", (d) => delete d.shared);
mutate("claims not shared that say they were reached", "claims-refresh-off", (d) => (d.reached = true));
mutate("shared claims without their digest", "claims-refresh", (d) => delete d.claims_rev);
mutate("shared claims with a time but no age", "claims-refresh", (d) => delete d.age);
mutate("shared claims that say why git failed", "claims-refresh", (d) => (d.error = "C:/x"));
mutate("a working order without its variant", "work-order", (d) => delete d.variant);
mutate("a working order entry without its reason", "work-order", (d) => delete d.entries[0].why);
mutate("a held task with a code nobody knows", "work-order", (d) => (d.held[0].code = "odd"));
mutate("a chapter without its title", "chapters", (d) => delete d.recordings[0].chapters[0].title);
mutate("a chapter that begins at a fraction", "chapters", (d) => (d.recordings[0].chapters[0].start_ms = 0.5));
mutate("a chapters file outside assets", "chapters", (d) => (d.recordings[0].file = "one.chapters.vtt"));
mutate("a chapter problem nobody knows", "chapters", (d) => (d.recordings[2].problems[0].code = "odd"));
mutate("a participant whose contact is no id", "meeting-participants", (d) => (d.participants[0].contact = "rick"));
mutate("a participant with one candidate", "meeting-participants", (d) => (d.participants[1].contact_candidates = ["lib.nvim/anna-muster"]));
mutate("a history entry without its participant line", "contact-history", (d) => delete d.history[0].participant);
mutate("a history entry with a field nobody defined", "contact-history", (d) => (d.history[0].surprise = 1));
mutate("a series that is no id", "meeting-occurrence", (d) => (d.meeting.series = "one-on-one"));
mutate("a repeat as a word, not normalised", "meeting-occurrence", (d) => (d.meeting.repeat = "weekly"));
mutate("an except that is no list of days", "meeting-occurrence", (d) => (d.meeting.except = ["soon"]));
mutate("a task entry with more than 20 meetings", "task-with-meetings", (d) => {
  d.task.meetings = Array.from({ length: 21 }, (_, i) => `lib.nvim/m${i}`);
});
mutate("a check without its findings", "check", (d) => delete d.findings);
mutate("a machine by its address", "machines", (d) => (d.machines[0].name = "10.0.0.7"));
mutate("a machine by its address in a network", "machines", (d) => (d.machines[0].name = "alpha.tail1234.ts.net"));
mutate("a machine called none", "machines", (d) => (d.machines[0].name = "none"));
mutate("machines without the tasks that name none", "machines", (d) => delete d.unknown);
mutate("a claim that names an address", "machines", (d) => (d.machines.find((m) => m.claims.length).claims[0].ip = "10.0.0.7"));
mutate("a finished task worked on nowhere", "finished-machine", (d) => (d.items[0].worked_on = []));
mutate("a recommended model of two words", "list-model", (d) => (d.items[0].model = "claude opus"));
mutate("a recommended model called none", "list-model", (d) => (d.items[0].model = "none"));
mutate("a finished task with a list of models", "finished-model", (d) => (d.items[0].model = ["sonnet"]));
mutate("a finished list without its stats", "finished", (d) => delete d.stats);
mutate("a link of a kind nobody defined", "links", (d) => (d.pairs[0].edges[0].kind = "magic"));
mutate("a pair of areas without its count", "links", (d) => delete d.pairs[0].count);
mutate("a touched task with one area", "links", (d) => (d.tasks[0].areas = ["a"]));
mutate("a finished task with a made-up day", "finished", (d) => (d.items[0].done = "yesterday"));
mutate("a finished task made on a made-up day", "finished", (d) => (d.items[0].created = "last week"));
mutate("a negative count of tasks made in the window", "finished-window", (d) => (d.stats.created_in_window = -1));
mutate("a count row with a key nobody defined", "finished", (d) => (d.stats.by_area[0].colour = "red"));
mutate("a history without its points", "history", (d) => delete d.points);
mutate("a history point with a level but no states", "history", (d) => delete d.points[2].by_state);
mutate("a history point with a state nobody defined", "history", (d) => (d.points[2].by_state.frozen = 1));
mutate("a history point that counts below zero", "history", (d) => (d.points[2].open = -1));
mutate("a history by a resolution nobody defined", "history-weeks", (d) => (d.resolution = "month"));
mutate("a history point with a made-up day", "history-weeks", (d) => (d.points[0].day = "last week"));
mutate("an activity without its total", "activity", (d) => delete d.total);
mutate("an activity row without its balance", "activity", (d) => delete d.rows[0].balance);
mutate("an activity row with a field nobody defined", "activity", (d) => (d.rows[0].surprise = 1));
mutate("an activity row that counts below zero", "activity", (d) => (d.rows[0].finished = -1));
mutate("an activity lead time with a median but no p90", "activity-weeks", (d) => delete d.rows[1].lead_days.p90);
mutate("an activity whose commits count below zero", "activity-commits", (d) => (d.rows[0].commits = -1));
mutate("a session without its commits", "activity-sessions", (d) => delete d.sessions[0].commits);
mutate("a session that names a task twice", "activity-sessions", (d) => d.sessions[0].created_ids.push(d.sessions[0].created_ids[0]));
mutate("a session that says its ids were not cut", "activity-sessions", (d) => (d.sessions[0].ids_truncated = false));
mutate("an activity by a step nobody defined", "activity-weeks", (d) => (d.by = "month"));
mutate("rows of the series as text", "result-dry-run", (d) => (d.results.at(-1).rows = "one"));
mutate("a finding with a severity nobody defined", "check", (d) => (d.findings[0].severity = "fatal"));
mutate("a finding whose etag is a number", "check", (d) => (d.findings.find((f) => f.etag).etag = 7));
mutate("a plan graph without its edges", "planfor", (d) => delete d.edges);
mutate("a plan graph whose edge kind nobody defined", "planfor", (d) => (d.edges[0].kind = "soft"));
mutate("an estimate without its range", "estimate", (d) => delete d.range);
mutate("an estimate that counts assumptions as text", "estimate", (d) => (d.assumed = "two"));
mutate("a plan history without its basis", "planhistory", (d) => delete d.basis);
mutate("a plan history without a point", "planhistory", (d) => (d.points = []));
mutate("a plan history point without its finished tasks", "planhistory", (d) => delete d.points[0].done);
mutate("a plan history point that counts below zero", "planhistory", (d) => (d.points[0].total = -1));
mutate("a plan history without git for a reason nobody defined", "planhistory-created", (d) => (d.unavailable = "tired"));
mutate("a plan comparison without its pace", "plancompare", (d) => delete d.plans[0].weekly_done);
mutate("a plan comparison with progress over one", "plancompare", (d) => (d.plans[0].progress = 1.5));
mutate("a plan comparison with a forecast of no weeks", "plancompare", (d) => (d.plans[0].forecast_weeks.low = 0));
mutate("a plan comparison with a prio of zero", "plancompare", (d) => (d.plans[0].prio = 0));
mutate("a plan comparison with a value that lacks its sum", "plancompare", (d) => delete d.plans[0].value.sum);
mutate("a plan comparison with a due day that is no date", "plancompare", (d) => (d.plans[0].target_due = "soon"));
mutate("a meeting text without its title", "meeting-bodies", (d) => delete d.items[0].title);
mutate("a meeting text with a field nobody defined", "meeting-bodies", (d) => (d.items[0].path = "x"));
mutate("a body without its etag", "bodies-page", (d) => delete d.items[0].etag);
mutate("a body page with a field nobody defined", "bodies-page", (d) => (d.items[0].path = "x"));
mutate("a ci state nobody defined", "task-finished", (d) => (d.task.ci = "yellow"));
mutate("a ci state of a finished entry nobody defined", "finished-plan", (d) => (d.items[0].ci = "passed"));
mutate("a waits_for that is no key", "list-waits-for", (d) => (d.items[0].waits_for = "My Mac"));
mutate("a waits_for of the filter word none", "list-waits-for", (d) => (d.items[0].waits_for = "none"));
mutate("a waits_for that is a list of keys", "list-waits-for", (d) => (d.items[0].waits_for = ["mac", "licence"]));
mutate("a waits overview without the number of parked tasks", "waits", (d) => delete d.parked);
mutate("a waits key that no task waits for", "waits", (d) => (d.keys[0].count = 0));
mutate("a waits key without its areas", "waits", (d) => delete d.keys[0].areas);
mutate("a waits overview with the tasks of a key", "waits", (d) => (d.keys[0].ids = ["lib.nvim/delta"]));
mutate(
  "an operation outcome nobody defined",
  "result-run",
  (d) => (d.results[0].outcome = "mostly"),
);
mutate(
  "an operation result without its position",
  "result-run",
  (d) => delete d.results[0].n,
);
mutate(
  "an operation that is not in the catalog",
  "result-run",
  (d) => (d.results[0].op = "delete"),
);
mutate(
  "a failure with an error code outside the list",
  "result-run",
  (d) => (d.results[1].error.code = "oops"),
);
mutate(
  "an inverse that is no operation",
  "result-run",
  (d) => (d.results[0].inverse.op = "rm"),
);
mutate(
  "a confirm token of the wrong shape",
  "donepreview",
  (d) => (d.confirm = "yes"),
);
mutate(
  "a dry-run flag that is not a boolean",
  "result-dry-run",
  (d) => (d.dry_run = "yes"),
);
mutate(
  "an empty object where an array belongs",
  "areas",
  (d) => (d.areas = {}),
);
mutate(
  "an array where an object belongs",
  "snapshot",
  (d) => (d.counts.by_status = []),
);
mutate("an empty list of tags of a path (it has none then)", "path-xp", (d) => (d.path.tags = []));
mutate("a tag of a path that is no text", "path-xp", (d) => (d.path.tags = [3]));
mutate("negative XP of a point", "path-xp", (d) => (d.nodes[1].xp = -5));
mutate("XP from a source nobody defined", "path-xp", (d) => (d.nodes[1].xp_from = "ai"));
mutate("XP of a tree without its maximum", "path-xp", (d) => delete d.xp.possible);
mutate("a level of a kind nobody defined", "path-xp", (d) => (d.levels[0].kind = "stars"));
mutate("a level ref that is neither a number nor done", "path-xp", (d) => (d.levels[0].ref = "first"));
mutate("a level state above 100 percent", "path-xp", (d) => (d.path.level.percent = 140));
mutate("a level problem without its code prefix", "path-xp", (d) => (d.level_problems[0].code = "order"));
mutate("a self check without its questions", "path-xp", (d) => delete d.self_check.questions);
mutate("a question that is no text", "path-xp", (d) => (d.self_check.questions = [3]));
mutate("an inverse with XP that are no number", "result-path-xp-many", (d) => (d.results[1].inverse.points.plain = "15"));
mutate("an inverse reward that is no text", "result-path-xp-many", (d) => (d.results[1].inverse.rewards.done = 3));
mutate("an inverse that adds no texts", "result-path-questions", (d) => (d.results[2].inverse.add = [1]));
mutate("an inverse reward without its level", "result-path-xp", (d) => (d.results[2].inverse.level = "zwei"));
mutate("an xp_clear that is false", "result-path-xp", (d) => (d.results[0].inverse.xp_clear = false));

// ---- 3. what a reader does with a document (the rules of the contract)
const SUPPORTED = 1;
const KNOWN_STATUS = new Set([
  "doing",
  "decision",
  "blocked",
  "open",
  "parked",
  "done",
]);

/** A minimal reader: refuses a newer schema, ignores unknown fields, never turns "missing" into 0. */
function readTask(entry) {
  return {
    id: String(entry.id),
    title: String(entry.title ?? ""),
    status: KNOWN_STATUS.has(entry.status) ? entry.status : "unknown",
    effortDays:
      typeof entry.effort_days === "number" ? entry.effort_days : undefined,
    roi: typeof entry.roi === "number" ? entry.roi : undefined,
    valid: entry.valid !== false,
  };
}
function readSnapshot(doc) {
  if (typeof doc.schema !== "number" || doc.schema > SUPPORTED) {
    throw new Error(
      `the engine speaks schema ${doc.schema}, this app speaks ${SUPPORTED}: update the app`,
    );
  }
  return { rev: doc.rev, tasks: doc.tasks.map(readTask) };
}

{
  const snap = structuredClone(docs.snapshot);
  const base = readSnapshot(snap);
  report(
    base.tasks.length === snap.tasks.length,
    "reader reads every task, broken ones included",
  );

  const withUnknown = structuredClone(snap);
  withUnknown.new_in_a_later_release = { a: 1 };
  withUnknown.tasks[0].new_field = "x";
  const read = readSnapshot(withUnknown);
  report(
    !("new_in_a_later_release" in read) && !("new_field" in read.tasks[0]),
    "reader ignores unknown fields",
  );

  const odd = structuredClone(snap);
  odd.tasks[0].status = "someday";
  report(
    readSnapshot(odd).tasks[0].status === "unknown",
    "reader shows an unknown enum word as unknown",
  );

  const gamma = read.tasks.find((t) => t.id === "lib.nvim/gamma");
  report(
    gamma.effortDays === undefined && gamma.roi === undefined,
    "missing means unknown, never 0 (no effort, no roi)",
  );

  const future = structuredClone(snap);
  future.schema = 2;
  let refused = false;
  try {
    readSnapshot(future);
  } catch (e) {
    refused = /update the app/.test(e.message);
  }
  report(refused, "reader refuses schema 2 and says what to do");

  const broken = read.tasks.find((t) => t.id === "lib.nvim/broken");
  report(
    broken && broken.valid === false,
    "a broken task is read, flagged valid=false",
  );
}

// ---- 5. the marker file tasks-vault.json (schemas/tasks-vault/1)
{
  const vaultDir = path.join(repo, "schemas/tasks-vault/1");
  const vaultSchema = JSON.parse(
    fs.readFileSync(path.join(vaultDir, "tasks-vault.schema.json"), "utf8"),
  );
  const vajv = new Ajv2020({ strict: true, allErrors: true });
  let vvalidate;
  try {
    vvalidate = vajv.compile(vaultSchema);
    report(true, "marker schema compiles in strict mode");
  } catch (e) {
    report(false, "marker schema compiles in strict mode", e.message);
    process.exit(1);
  }
  const example = JSON.parse(
    fs.readFileSync(path.join(vaultDir, "example.json"), "utf8"),
  );
  report(vvalidate(example), "marker example.json is valid");
  const minimal = {
    schema: 1,
    plugin: "tasks.nvim",
    kind: "tasks.vault",
    layout_version: 1,
  };
  report(vvalidate(minimal), "the four required keys alone are valid");
  const bad = {
    "an unknown key": { ...minimal, colour: "red" },
    "trust_vault_lint in the file": { ...minimal, ci: { trust_vault_lint: true } },
    "an unknown key in ci": { ...minimal, ci: { strict: true, x: 1 } },
    "a path as an area": { ...minimal, extra_areas: ["../x"] },
    "an absolute path as an area": { ...minimal, extra_areas: ["/etc"] },
    "a duplicate area": { ...minimal, extra_areas: ["ALL", "ALL"] },
    "a newer layout_version": { ...minimal, layout_version: 2 },
    "a newer schema": { ...minimal, schema: 2 },
    "a foreign plugin": { ...minimal, plugin: "obsidian-git" },
    "a foreign kind": { ...minimal, kind: "other" },
    "an unknown lang": { ...minimal, lang: "fr" },
    "a string for strict": { ...minimal, ci: { strict: "yes" } },
    "no layout_version": { schema: 1, plugin: "tasks.nvim", kind: "tasks.vault" },
  };
  for (const [name, doc] of Object.entries(bad)) {
    report(!vvalidate(doc), `marker schema refuses ${name}`);
  }
}

// ---- 6. the user's file about their machines (schemas/tasks-machines/1)
{
  const dir = path.join(repo, "schemas/tasks-machines/1");
  const read = (name) =>
    JSON.parse(fs.readFileSync(path.join(dir, name), "utf8"));
  const mvalidate = new Ajv2020({ strict: true, allErrors: true }).compile(
    read("tasks-machines.schema.json"),
  );
  report(mvalidate(read("example.json")), "machines example.json is valid");
  const one = { id: "box1", role: "private", systems: ["linux"] };
  const file = (m, more = {}) => ({ version: 1, machines: [m], ...more });
  report(mvalidate(file(one)), "a machine with the three required keys is valid");
  const bad = {
    "an unknown key": file(one, { colour: "red" }),
    "a misspelt key of a machine": file({ ...one, not_area: ["x"] }),
    "a newer version": { ...file(one), version: 2 },
    "no version": { machines: [] },
    "an id in capitals": file({ ...one, id: "BOX1" }),
    "the reserved id here": file({ ...one, id: "here" }),
    "an address as a name": file({ ...one, names: ["192.0.2.7"] }),
    "an unknown role": file({ ...one, role: "server" }),
    "an unknown system": file({ ...one, systems: ["beos"] }),
    "no system": file({ ...one, systems: [] }),
    "a word for private": file({ ...one, private: "yes" }),
    "a path as an area": file({ ...one, areas: ["../x"] }),
    "an unknown effort": file({ ...one, max_effort: "XXL" }),
  };
  for (const [name, doc] of Object.entries(bad)) {
    report(!mvalidate(doc), `machines schema refuses ${name}`);
  }
}

// ---- 4. the generated TypeScript
const types = await compile(schema, "TasksExport", {
  additionalProperties: false,
  bannerComment:
    "/* Generated from schemas/tasks-export/1/tasks-export.schema.json by contract/check.mjs. Do not edit. */",
});
report(
  !/never\[\]/.test(types),
  "generated types contain no never[] (the generator's answer to a tuple)",
);
report(
  /kind: "tasks\.snapshot"/.test(types) && /kind: "tasks\.error"/.test(types),
  "generated types carry the kinds",
);
if (write) {
  fs.writeFileSync(typesPath, types);
  console.log(`wrote ${path.relative(repo, typesPath)}`);
} else {
  const committed = fs.existsSync(typesPath)
    ? fs.readFileSync(typesPath, "utf8")
    : "";
  report(
    committed === types,
    "generated types equal the committed ones",
    committed === types
      ? ""
      : "run `node check.mjs --write` and commit schemas/tasks-export/1/tasks-export.d.ts",
  );
}

console.log(
  failures === 0
    ? "\nall contract checks passed"
    : `\n${failures} contract check(s) FAILED`,
);
process.exit(failures === 0 ? 0 : 1);
