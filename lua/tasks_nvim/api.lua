---@module 'tasks_nvim.api'
---@brief The one door of the machine contract: `call(method, request)` answers with a JSON document, never with a throw.
---@description
--- Everything outside the engine (an app, an agent, CI) asks through here and gets the canonical bytes of one document
--- of the contract (`tasks_nvim.contract`): the answer, or a `tasks.error` that says what went wrong in a code that
--- is stable (`invalid_argument`, `not_found`, `unsupported_schema`, `payload_too_large`, `io`, `internal`) and
--- whether asking again can help (`retryable`).
---
--- A request is a JSON object: `{ "schema": 1, "params": { ... } }`. `schema` may be left out (it is 1), a higher one
--- is `unsupported_schema`; `params` may be left out too. A parameter the method does not know is `invalid_argument`:
--- a request that is silently half-understood is worse than one that is refused. A request is at most 256 KiB.
---
--- Read methods (`hello`, `snapshot`, `list`, `task`, `next`, `areas`, `finished`, `history`, `activity`, `links`, `groupings`, `waits`, `meetings`, `meeting`, `meeting_parse`, `contacts`, `contact`, `contacts_export`, `time_entries`, `time_export_ics`, `time_read_ics`, `reports`, `report`,
--- `paths`, `path`, `milestones`, `milestone`, `done_preview`), `claims_refresh` (asks `origin`, may take seconds) and the write door `ops`
--- (`tasks_nvim.ops`: the fields of the request are its own, `null` is kept because it means "remove" in a patch).
---
--- Not its job: building a document (`contract`), the command line (`cli`: `tasks call`, `--format=json`).

local contract = require("tasks_nvim.contract")
local ops = require("tasks_nvim.ops")
local errors = require("lib.nvim.contract.errors")

---The most folders a caller names for `attach` (`attach_dirs`).
local MAX_ATTACH_DIRS = 8

---Is `path` absolute (`/x`, `C:/x`, `C:\x`, `\\server\x`)? A folder of the caller is never one relative to the engine.
---@param path string
---@return boolean
local function absolute(path)
  return path:match("^/") ~= nil
    or path:match("^%a:[/\\]") ~= nil
    or path:match("^[/\\][/\\]") ~= nil
end

local api_mod = require("lib.nvim.contract.api")

local M = {}

---@type table<string, Lib.Contract.ApiMethod>
local methods = {
  hello = {
    params = {},
    run = function(_, opts)
      return contract.hello(opts), nil
    end,
  },
  snapshot = {
    params = {},
    run = function(_, opts)
      return contract.snapshot(opts)
    end,
  },
  list = {
    params = {
      area = "string",
      status = "string_list",
      waits_for = "string_list",
      project = "string_list",
      limit = "integer",
      offset = "integer",
      sort = "string",
      effort = "string",
      missing = "string_list",
      model = "string_list",
      group_by = "string",
    },
    run = function(params, opts)
      return contract.list(params, opts)
    end,
  },
  groupings = {
    params = {},
    run = function(_, opts)
      return contract.groupings(opts)
    end,
  },
  views = {
    params = {},
    run = function(_, opts)
      return contract.views(opts)
    end,
  },
  lists = {
    params = {},
    run = function(_, opts)
      return contract.lists(opts)
    end,
  },
  order = {
    params = {
      area = "string",
      status = "string_list",
      waits_for = "string_list",
      project = "string_list",
      sort = "string",
    },
    run = function(params, opts)
      return contract.order(params, opts)
    end,
  },
  claims_refresh = {
    params = {},
    run = function(_, opts)
      return contract.claims_refresh(opts)
    end,
  },
  work_order = {
    params = { area = "string", variant = "string", first_plan = "string", actor = "string" },
    required = { "area" },
    run = function(params, opts)
      return contract.work_order(params, opts)
    end,
  },
  task = {
    params = { id = "string", finished = "boolean" },
    required = { "id" },
    run = function(params, opts)
      return contract.task(
        params.id,
        vim.tbl_extend("force", opts or {}, { finished = params.finished })
      )
    end,
  },
  agent_answer = {
    params = { kind = "string", output = "string", id = "string" },
    required = { "kind", "output", "id" },
    run = function(params, opts)
      return contract.agent_answer(params, opts)
    end,
  },
  bodies = {
    params = { ids = "string_list", limit = "integer", offset = "integer" },
    run = function(params, opts)
      return contract.bodies(params, opts)
    end,
  },
  meeting_bodies = {
    params = { limit = "integer", offset = "integer" },
    run = function(params, opts)
      return contract.meeting_bodies(params, opts)
    end,
  },
  estimate = {
    params = { ids = "string_list", assume = "object_list" },
    run = function(params, opts)
      return contract.estimate(params, opts)
    end,
  },
  plan_compare = {
    params = { ids = "string_list" },
    run = function(params, opts)
      return contract.plan_compare(params, opts)
    end,
  },
  plan_history = {
    params = { id = "string" },
    run = function(params, opts)
      return contract.plan_history(params, opts)
    end,
  },
  plan_for = {
    params = { id = "string", direction = "string" },
    run = function(params, opts)
      return contract.plan_for(params, opts)
    end,
  },
  check = {
    params = { area = "string", stale = "string" },
    run = function(params, opts)
      return contract.check(params, opts)
    end,
  },
  next = {
    params = {
      n = "integer",
      actor = "string",
      area = "string",
      not_category = "string_list",
      model = "string",
      machine = "string",
      why = "boolean",
    },
    run = function(params, opts)
      return contract.next(params, opts)
    end,
  },
  areas = {
    params = {},
    run = function(_, opts)
      return contract.areas(opts)
    end,
  },
  release_state = {
    params = { area = "string" },
    run = function(params, opts)
      return contract.release_state(params, opts)
    end,
  },
  links = {
    params = {},
    run = function(_, opts)
      return contract.links(opts)
    end,
  },
  find = {
    params = { refs = "string_list", code = "string_list" },
    run = function(params, opts)
      return contract.find(params, opts)
    end,
  },
  intent = {
    params = { intent = "object", yes = "boolean", lang = "string" },
    run = function(params, opts)
      return contract.intent(params, opts)
    end,
  },
  waits = {
    params = { area = "string" },
    run = function(params, opts)
      return contract.waits(params, opts)
    end,
  },
  finished = {
    params = {
      area = "string",
      plan = "string",
      since = "string",
      ["until"] = "string",
      limit = "integer",
      offset = "integer",
      ci = "string_list",
      machine = "string_list",
      window = "string",
    },
    run = function(params, opts)
      return contract.finished(params, opts)
    end,
  },
  activity = {
    params = {
      area = "string",
      since = "string",
      ["until"] = "string",
      by = "string",
      gap = "integer",
      commits = "boolean",
      commit_times = "integer_list",
      machine = "string_list",
    },
    run = function(params, opts)
      return contract.activity(params, opts)
    end,
  },
  machines = {
    params = { area = "string", since = "string", ["until"] = "string" },
    run = function(params, opts)
      return contract.machines(params, opts)
    end,
  },
  history = {
    params = {
      area = "string",
      since = "string",
      ["until"] = "string",
      resolution = "string",
    },
    run = function(params, opts)
      return contract.history(params, opts)
    end,
  },
  meetings = {
    params = {
      area = "string",
      status = "string_list",
      task = "string",
      since = "string",
      ["until"] = "string",
      limit = "integer",
      offset = "integer",
    },
    run = function(params, opts)
      return contract.meetings(params, opts)
    end,
  },
  meeting = {
    params = { id = "string" },
    required = { "id" },
    run = function(params, opts)
      return contract.meeting(params.id, opts)
    end,
  },
  meeting_parse = {
    params = { text = "string" },
    required = { "text" },
    run = function(params, opts)
      return contract.meeting_parse(params, opts)
    end,
  },
  contacts = {
    params = {
      area = "string",
      tag = "string",
      org = "string",
      limit = "integer",
      offset = "integer",
    },
    run = function(params, opts)
      return contract.contacts(params, opts)
    end,
  },
  contacts_export = {
    params = {
      format = "string",
      area = "string",
      tag = "string",
      org = "string",
      version = "string",
      delimiter = "string",
      bom = "boolean",
      raw = "boolean",
    },
    required = { "format" },
    run = function(params, opts)
      return contract.contacts_export(params, opts)
    end,
  },
  checklists = {
    params = {},
    run = function(params, opts)
      return contract.checklists(params, opts)
    end,
  },
  checklist = {
    params = {
      id = "string",
      since = "string",
      ["until"] = "string",
      tag = "string",
      q = "string",
      state = "string",
      limit = "integer",
      offset = "integer",
    },
    required = { "id" },
    run = function(params, opts)
      return contract.checklist(params, opts)
    end,
  },
  chapters = {
    params = { id = "string" },
    required = { "id" },
    run = function(params, opts)
      return contract.chapters(params.id, opts)
    end,
  },
  contact = {
    params = { id = "string" },
    required = { "id" },
    run = function(params, opts)
      return contract.contact(params.id, opts)
    end,
  },
  time_entries = {
    params = {
      since = "string",
      ["until"] = "string",
      area = "string",
      type = "string",
      tag = "string",
      source = "string",
      calendar = "string",
    },
    required = { "since", "until" },
    run = function(params, opts)
      return contract.time_entries(params, opts)
    end,
  },
  time_export_ics = {
    params = {
      from = "string",
      to = "string",
      area = "string",
      titles = "string",
      tz = "string",
      calendar = "string",
    },
    required = { "from", "to" },
    run = function(params, opts)
      return contract.time_export_ics(params, opts)
    end,
  },
  time_read_ics = {
    params = {
      text = "string",
      tz = "string",
      type = "string",
      reason = "string",
      source = "string",
      from = "string",
      to = "string",
    },
    required = { "text" },
    run = function(params, opts)
      return contract.time_read_ics(params, opts)
    end,
  },
  time_by_path = {
    params = {
      since = "string",
      ["until"] = "string",
      area = "string",
    },
    required = { "since", "until" },
    run = function(params, opts)
      return contract.time_by_path(params, opts)
    end,
  },
  time_type_list = {
    params = {},
    run = function(params, opts)
      return contract.time_type_list(params, opts)
    end,
  },
  time_stats = {
    params = {
      since = "string",
      ["until"] = "string",
      area = "string",
    },
    required = { "since", "until" },
    run = function(params, opts)
      return contract.time_stats(params, opts)
    end,
  },
  decisions = {
    params = { area = "string", open = "boolean", since = "string" },
    run = function(params, opts)
      return contract.decisions(params, opts)
    end,
  },
  reports = {
    params = { area = "string", kind = "string", tag = "string", search = "string" },
    run = function(params, opts)
      return contract.reports(params, opts)
    end,
  },
  report = {
    params = { id = "string" },
    required = { "id" },
    run = function(params, opts)
      return contract.report(params.id, opts)
    end,
  },
  report_named_by = {
    params = { id = "string", finished = "boolean" },
    required = { "id" },
    run = function(params, opts)
      opts.finished = params.finished
      return contract.report_named_by(params.id, opts)
    end,
  },
  rule = {
    params = { id = "string" },
    required = { "id" },
    run = function(params, opts)
      return contract.rule(params.id, opts)
    end,
  },
  code_places = {
    params = { id = "string" },
    required = { "id" },
    run = function(params, opts)
      return contract.code_places(params.id, opts)
    end,
  },
  paths = {
    params = { area = "string", include_done = "boolean", levels = "boolean" },
    required = {},
    run = function(params, opts)
      return contract.paths(params, opts)
    end,
  },
  path = {
    params = { id = "string" },
    required = { "id" },
    run = function(params, opts)
      return contract.path(params.id, opts)
    end,
  },
  task_tree = {
    params = { id = "string" },
    required = { "id" },
    run = function(params, opts)
      return contract.task_tree(params.id, opts)
    end,
  },
  learn_history = {
    params = {
      since = "string",
      ["until"] = "string",
      step = "string",
      area = "string",
      areas = "string_list",
      paths = "string_list",
    },
    run = function(params, opts)
      return require("tasks_nvim.contract_learn").history(params, opts)
    end,
  },
  learn_questions = {
    params = { area = "string", areas = "string_list", paths = "string_list", all = "boolean" },
    run = function(params, opts)
      return require("tasks_nvim.contract_learn").questions(params, opts)
    end,
  },
  learn_next = {
    params = {
      area = "string",
      areas = "string_list",
      paths = "string_list",
      machine = "string",
      n = "integer",
    },
    run = function(params, opts)
      return require("tasks_nvim.contract_learn").next(params, opts)
    end,
  },
  competences = {
    params = { area = "string", areas = "string_list" },
    run = function(params, opts)
      return require("tasks_nvim.contract_learn").competences(params, opts)
    end,
  },
  learn_evidence = {
    params = {
      competence = "string",
      area = "string",
      areas = "string_list",
      paths = "string_list",
      include_done = "boolean",
    },
    run = function(params, opts)
      return require("tasks_nvim.contract_learn").evidence(params, opts)
    end,
  },
  learn_notes = {
    params = {
      query = "string",
      kind = "string",
      area = "string",
      areas = "string_list",
      paths = "string_list",
      include_done = "boolean",
      limit = "integer",
    },
    run = function(params, opts)
      return require("tasks_nvim.contract_learn").notes(params, opts)
    end,
  },
  milestones = {
    params = { area = "string" },
    required = {},
    run = function(params, opts)
      return contract.milestones(params, opts)
    end,
  },
  milestone = {
    params = { id = "string" },
    required = { "id" },
    run = function(params, opts)
      return contract.milestone(params.id, opts)
    end,
  },
  done_preview = {
    params = { id = "string", outcome = "string", outcome_reason = "string", by = "string" },
    required = { "id" },
    run = function(params, opts)
      return contract.done_preview(
        params.id,
        vim.tbl_extend("force", opts or {}, {
          outcome = params.outcome,
          outcome_reason = params.outcome_reason,
          by = params.by,
        })
      )
    end,
  },
  ops = {
    flat = true,
    keep_null = true,
    params = {
      client_op_id = "string",
      dry_run = "boolean",
      ops = "object_list",
      attach_dirs = "string_list",
      upload_dir = "string",
    },
    run = function(params, opts)
      -- The folders `attach` may take the newest image from, named by the caller that runs the engine for a page (the
      -- hub, from its own settings; its door refuses the field from a page). Given, they are the only ones: an empty
      -- list is no `latest` at all, never the folders of the system.
      if params.attach_dirs ~= nil then
        local dirs = params.attach_dirs
        if #dirs > MAX_ATTACH_DIRS then
          return nil,
            errors.fail(
              "invalid_argument",
              ("attach_dirs: at most %d folders"):format(MAX_ATTACH_DIRS)
            )
        end
        for _, dir in ipairs(dirs) do
          if not absolute(dir) then
            return nil,
              errors.fail("invalid_argument", "attach_dirs: every folder must be an absolute path")
          end
        end
        params = vim.tbl_extend("force", {}, params)
        params.attach_dirs = nil
        opts = vim.tbl_extend("force", {}, opts or {})
        opts.attach = vim.tbl_extend("force", opts.attach or {}, { dirs = dirs, dirs_given = true })
      end
      -- The folder `attach` with `from: upload` takes its file from, named by the caller that runs the engine for a
      -- page (the hub, a folder of its own; its door refuses the field from a page).
      if params.upload_dir ~= nil then
        if not absolute(params.upload_dir) then
          return nil,
            errors.fail("invalid_argument", "upload_dir: the folder must be an absolute path")
        end
        local dir = params.upload_dir
        params = vim.tbl_extend("force", {}, params)
        params.upload_dir = nil
        opts = vim.tbl_extend("force", {}, opts or {})
        opts.attach = vim.tbl_extend("force", opts.attach or {}, { upload_dir = dir })
      end
      return ops.run(params, opts)
    end,
  },
}

local api = api_mod.make({
  doc = contract.doc,
  methods = methods,
  types = {
    integer_list = function(value)
      if type(value) ~= "table" or not vim.islist(value) then
        return false
      end
      for _, v in ipairs(value) do
        if type(v) ~= "number" or v % 1 ~= 0 then
          return false
        end
      end
      return true
    end,
  },
  engine_opts = { "root", "today", "time", "repos_dir" },
  patterns = contract.ERROR_PATTERNS,
  root_of = function(engine_opts, opts)
    local root = require("tasks_nvim.vault").root(engine_opts)
    -- a vault that cannot be found is named in the message the engine gives: the path the caller handed in is still
    -- a path of this machine, so it is what gets hidden
    if not root then
      local given = opts.root or vim.env.TASKS_VAULT
      root = given and given ~= "" and require("tasks_nvim.fsio").norm(given) or nil
    end
    return root
  end,
})

---The methods and their parameters.
---@type table<string, Lib.Contract.ApiMethod>
M.METHODS = api.METHODS

---A request bigger than this is refused before it is parsed.
M.MAX_REQUEST_BYTES = api.MAX_REQUEST_BYTES

---The names of the methods, sorted.
---@return string[]
function M.methods()
  return api.methods()
end

---Answer one request. `request` is the JSON text (or an already decoded table), `opts` is `{ root?, today?, time?, indent? }`.
---@param name string
---@param request string|table|nil
---@param opts? { root?: string, today?: string, time?: string, indent?: integer }
---@return string text   # the canonical bytes of one document (an answer or a `tasks.error`)
---@return string|nil code  # the code of the error document
function M.call(name, request, opts)
  return api.call(name, request, opts or {})
end

---The smallest valid error document, as text: for the moment the real one cannot be made.
M.minimal_error = api.minimal_error

return M
