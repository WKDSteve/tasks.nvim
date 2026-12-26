---@module 'tasks_nvim.next_list'
---@brief The list of next tasks to send to a machine that has no vault (`next --machine=<id> --format=list`).
---@description
--- It leaves this machine, so nothing private may be in it, whatever the machine may have:
---  - a task of an area that is not public is never in it (`next_pick`, `sending`);
---  - a public task whose title or slug names an area that is not public is left out (`private_text`);
---  - a summary that names one is left out, the task stays;
---  - the host names of your machines (`names` in the file) are kept back the same way: the list says labels only;
---  - so is an IPv4 address (a version number of four parts counts as one);
---  - and a path of a machine: a drive letter, a UNC share, `/home/<name>` or `/Users/<name>`;
---  - no body, no path, no link, no other id, and not how many tasks are missing or why.
---
--- "Names an area" is asked generously: the words of the name in any case and with any punctuation between them
--- (`casedesk.nvim`, `casedesk-nvim`, `Casedesk nvim`), and for a plugin also the name without `.nvim` when it has four
--- letters or more. Rather a harmless task too few than a private name too many; an area called like a common word
--- (`mobile`) costs tasks until it is public. `ALL` is a common word and counts only as `ALL/`.
---
--- Not its job: which tasks suit (`machine_rights`), their order (`next_pick`).

local fsio = require("tasks_nvim.fsio")

local M = {}

---The area for what belongs to several areas; its name is a word of every other title.
M.SHARED = "ALL"

---The shortest name of a plugin that counts without its `.nvim`.
M.MIN_STEM = 4

---A text as its words: lower case, everything that is no letter or digit is one space.
---@param text string
---@return string  # With a space at both ends.
local function words(text)
  return " " .. text:lower():gsub("[^%w]+", " ") .. " "
end

-- What a path of a machine looks like: it names the account or the layout of the disks.
local LOCAL_PATHS = {
  "%f[%a]%a:[\\/]", -- C:\ and e:/, not the ':/' of a URL scheme
  "\\\\[%w_.$-]+\\", -- \\server\
  "/home/[^/%s]",
  "/Users/[^/%s]",
}

---@param text string
---@return boolean
local function local_path(text)
  for _, pattern in ipairs(LOCAL_PATHS) do
    if text:find(pattern) then
      return true
    end
  end
  return false
end

---Whether a text names an area that is not public, one of the machines by its host name, an IPv4 address or a path of a
---machine.
---@param file Tasks.MachineFile
---@param areas string[]  # The areas of the vault.
---@return fun(...: string|nil): boolean
function M.private_text(file, areas)
  local needles, shared = {}, not file.is_public(M.SHARED)
  local function add(name)
    local needle = words(name):gsub("%s+", " ")
    if needle ~= " " then
      needles[#needles + 1] = needle
    end
  end
  for _, area in ipairs(areas) do
    if area ~= M.SHARED and not file.is_public(area) then
      add(area)
      local stem = area:lower():match("^(.+)%.nvim$")
      if stem and #stem >= M.MIN_STEM then
        add(stem)
      end
    end
  end
  -- a name the file keeps back may be of an area this vault does not have (any more)
  for _, pattern in ipairs(file.patterns.private_areas) do
    if not pattern:find("[*?]") then
      add(pattern)
    end
  end
  for _, machine in ipairs(file.machines) do
    for _, name in ipairs(machine.names) do
      add(name)
    end
  end
  return function(...)
    for i = 1, select("#", ...) do
      local text = select(i, ...)
      if type(text) == "string" then
        if
          text:find("%d+%.%d+%.%d+%.%d+")
          or local_path(text)
          or shared and text:find(M.SHARED .. "/", 1, true)
        then
          return true
        end
        local folded = words(text)
        for _, needle in ipairs(needles) do
          if folded:find(needle, 1, true) then
            return true
          end
        end
      end
    end
    return false
  end
end

---A text as one line without its links: `[words](target)` keeps the words, an address goes.
---@param text string
---@return string
local function plain(text)
  text = fsio.clean(text):gsub("!?%[([^%]]*)%]%([^)]*%)", "%1"):gsub("%a[%w+.-]*://%S+", "")
  return vim.trim((text:gsub("%s+", " ")))
end

M.plain = plain

---The list as Markdown.
---@param pick Tasks.NextPick  # Of `pick_from_vault` with `machine` and `sending`.
---@return string[]
function M.lines(pick)
  local machine = pick.machine --[[@as Tasks.NextMachine]]
  local tasks = vim.list_extend({ pick.task }, pick.alternatives)
  local out = { ("# Next tasks for %s"):format(machine.rights.label), "" }
  if #tasks == 0 then
    out[#out + 1] = "Nothing to start."
    return out
  end
  for i, t in ipairs(tasks) do
    -- asked again here, also by the text that is really written: this is the last place before it leaves
    assert(
      machine.private_text and not machine.private_text(t.slug, t.title, plain(t.title)),
      "a list to send needs a pick made for sending"
    )
    local facts = {}
    for _, value in ipairs({ t.effort or false, t.model or false }) do
      -- `model:` is any one word: it may name a private area or a machine as a title does
      if value and not machine.private_text(value, plain(value)) then
        facts[#facts + 1] = value
      end
    end
    for _, system in ipairs(require("tasks_nvim.machine_rights").needs(t)) do
      facts[#facts + 1] = "needs " .. system
    end
    out[#out + 1] = ("%d. `%s` %s%s"):format(
      i,
      fsio.clean(t.id),
      plain(t.title),
      #facts > 0 and fsio.clean((" (%s)"):format(table.concat(facts, ", "))) or ""
    )
    local summary = plain(t.summary or "")
    if summary ~= "" and not machine.private_text(t.summary, summary) then
      out[#out + 1] = "   " .. summary
    end
  end
  return out
end

return M
