---@module 'tasks_nvim.model_rule'
---@brief The user's general rule about AI models on this machine (`tasks models`), as text for a person and for an agent.
---@description
--- The rule is plain words ("prefer Opus, no Fable") in one file all tools of the family share. lib.nvim keeps the file
--- (`lib.nvim.model_rule`) and reads the words (`lib.lua.model_rule`); this module only shows the result and never reads
--- the text a second way. A lib.nvim without the two modules is said, not taken for "no rule".

local fsio = require("tasks_nvim.fsio")
local soft = require("tasks_nvim.soft")

local M = {}

---The JSON schema name of `models --format=json`.
M.SCHEMA_NAME = "tasks-models/1"

---What is said when lib.nvim cannot read the rule.
M.TOO_OLD =
  "this lib.nvim cannot read the rule about models (it lacks lib.nvim.model_rule): update lib.nvim"

---@return table|nil file  # `lib.nvim.model_rule`
---@return table|nil core  # `lib.lua.model_rule`
local function lib()
  local file = soft.check({ "read", "write" }, pcall(require, "lib.nvim.model_rule"))
  local core =
    soft.check({ "FAMILIES", "decide", "describe" }, pcall(require, "lib.lua.model_rule"))
  if not file or not core then
    return nil, nil
  end
  return file, core
end

---The rule as it is now, or nil when lib.nvim is too old.
---@return table|nil state  # `Lib.ModelRule.State`
---@return table|nil core
function M.read()
  local file, core = lib()
  if not file then
    return nil, nil
  end
  return file.read(), core
end

---Keep a new text; "" takes the rule away. Written only over the state this call has read. A file that cannot be read
---is replaced only with `force`.
---@param text string
---@param force? boolean
---@return boolean ok
---@return string|nil err
function M.write(text, force)
  local file = lib()
  if not file then
    return false, M.TOO_OLD
  end
  local now = file.read()
  if now.state == "unreadable" and not force then
    return false,
      ("the rule there cannot be read (%s); --force replaces it"):format(
        fsio.clean(tostring(now.err))
      )
  end
  local ok, err = file.write(text, { by = "tasks", expect = now.etag })
  return ok, err and fsio.clean(err) or nil
end

---The text of the rule as Markdown quote lines: it stays data of the user, whatever it holds.
---@param text string
---@return string[]
local function quoted(text)
  local out = {}
  for _, line in ipairs(vim.split(text, "\n", { plain = true })) do
    out[#out + 1] = "> " .. fsio.clean(line)
  end
  return out
end

---What the rule comes to, in one line; "" when it limits and prefers nothing.
---@param state table
---@param core table
---@return string
local function result(state, core)
  return fsio.clean(core.describe(state.rule))
end

---The lines `tasks models` prints.
---@param state table
---@param core table
---@return string
function M.text(state, core)
  if state.state == "none" then
    return "no rule: every model is allowed\n"
  end
  local out = {}
  if state.state == "unreadable" then
    out[1] = "the rule cannot be read: " .. fsio.clean(tostring(state.err))
    out[2] = "file: " .. fsio.clean(tostring(state.path))
    out[3] =
      "until it is repaired every model in the cloud is asked about; `models set <text> --force` replaces it"
    return table.concat(out, "\n") .. "\n"
  end
  out[1] = "rule: " .. fsio.clean((state.text:gsub("\n", " / ")))
  local res = result(state, core)
  out[2] = "applies: " .. (res ~= "" and res or "nothing (it names no model)")
  if state.set_at then
    out[3] = "since: "
      .. fsio.clean(state.set_at)
      .. (state.set_by and (" by " .. fsio.clean(state.set_by)) or "")
  end
  return table.concat(out, "\n") .. "\n"
end

---The document of `models --format=json`: the text, what was read from it and the verdict per family.
---@param state table
---@param core table
---@return table
function M.document(state, core)
  local rule = state.rule
  local families = {}
  for i, family in ipairs(core.FAMILIES) do
    local verdict, why = core.decide(rule, family)
    families[i] = { family = family, verdict = verdict, why = why }
  end
  return {
    schema = M.SCHEMA_NAME,
    state = state.state,
    text = state.text,
    applies = core.describe(rule),
    set_at = state.set_at,
    set_by = state.set_by,
    err = state.err,
    families = families,
    prefer = #rule.prefer > 0 and rule.prefer or nil,
    unread = #rule.unread > 0 and rule.unread or nil,
    conflicts = #rule.conflicts > 0 and rule.conflicts or nil,
  }
end

---The section of the agent brief; nil without a rule.
---@return string[]|nil
function M.brief_lines()
  local state, core = M.read()
  if state and state.state == "none" then
    return nil
  end
  local lines = { "## Which AI model to use", "" }
  if not state or not core then
    lines[#lines + 1] =
      "A rule of the user about models could not be looked up here (lib.nvim is too old)."
    lines[#lines + 1] = ""
    return lines
  end
  if state.state == "unreadable" then
    vim.list_extend(lines, {
      "The user keeps a rule about models on this machine, but its file cannot be read. Ask the user before you start",
      "a model in the cloud (a subagent, another session).",
      "",
    })
    return lines
  end
  lines[#lines + 1] = "The user's rule for this machine, in their words:"
  lines[#lines + 1] = ""
  vim.list_extend(lines, quoted(state.text))
  lines[#lines + 1] = ""
  local res = result(state, core)
  if res ~= "" then
    lines[#lines + 1] = "Programs read it as: " .. res .. "."
    lines[#lines + 1] = ""
  end
  vim.list_extend(lines, {
    "It is about the choice of models only (a subagent, another session) and goes before the `model` of a task. Follow",
    "the words where programs did not understand them. Only the user changes it: never run `tasks models set|clear` on",
    "your own. `tasks models` shows it as it is now.",
    "",
  })
  return lines
end

return M
