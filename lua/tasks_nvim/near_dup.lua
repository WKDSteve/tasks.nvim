---@module 'tasks_nvim.near_dup'
---@brief Two open tasks of one area whose titles say nearly the same thing (`title-near-duplicate`).
---@description
--- A suspicion, never a verdict: `check` gives a hint (severity `info`) and `tasks new` a warning; neither fails.
---
--- The measure: the words of a title, folded like a slug (`vault.kebab`: lower case, umlauts as `ae`/`oe`/`ue`, `ß` as
--- `ss`) and without filler words (`STOP`) or lone letters (a lone digit stays). Two tasks are near duplicates when, for the title or
--- for the slug of the id, the Jaccard index of their word sets (shared words / all words) is at least `THRESHOLD`
--- and they share at least `MIN_SHARED` words. The slug counts because it holds the head of the title: two sessions
--- that write the same thing in different words start alike more often than they end alike (the pair this rule was
--- built from, `pre-push-prueft-arbeitsbaum-im-geteilten-vault` and
--- `pre-push-gate-des-tasks-vault-prueft-den-arbeitsbaum-statt`, scores 0.36 on the titles and 0.63 on the slugs).
---
--- A series is no duplicate: two word lists (of the titles or of the slugs) one or two edits apart (a word put in,
--- taken out or swapped: `nightly-kanal-fuer-x` / `stable-kanal-fuer-x`, `review-phase-2` / `review-phase-3`,
--- `Lernpfad Tosca Cloud` / `Lernpfad Tosca Cloud Agents`) are written that way on purpose. Titles whose word lists
--- are equal (they differ only in case, punctuation or filler words) are no series: they are always reported.
---
--- Measured on 2026-11-30 (`TESTS/tasks_near_dup_spec.lua` keeps the cases): over the tasks-vault (1418 open tasks)
--- and the tricentis-vault the rule reports nothing, and it reports the pair above.
local vault = require("tasks_nvim.vault")

local M = {}

---Jaccard index at or above which two word sets are near duplicates.
M.THRESHOLD = 0.6

---Fewest shared words: two short titles of two words each are alike too easily.
M.MIN_SHARED = 3

---Word edits (put in, take out, swap) at most between two word lists for them to be a series (no duplicate).
M.SERIES_MAX_EDITS = 2

---Filler words (German and English), folded like a slug.
---@type table<string, true>
M.STOP = {}
for w in
  (
    "der die das des dem den ein eine einen einem eines und oder im in am an auf aus bei mit nach von vom zu zum zur "
    .. "fuer ueber unter statt als auch nicht nur noch wie wenn dass ist sind wird werden "
    .. "the a an of to for in on at by with and or from is are be not no"
  ):gmatch("%S+")
do
  M.STOP[w] = true
end

---@class Tasks.NearDupWords
---@field seq string[]  # the words in order (with repeats)
---@field set table<string, true>
---@field n integer  # number of distinct words

---A character of more than one byte, folded by `vault.kebab` once (`ä` -> `ae`, unknown -> ``).
---@type table<string, string>
local folded = {}

---`vault.kebab` without its character loop: `check` folds every open title of the vault, and `kebab` costs about
---0.1 ms a title (`vim.fn.tolower` per character). Same words: ASCII by `string.lower`, every other character as
---`kebab` folds it on its own.
---@param text string
---@return string
local function fold(text)
  local lowered = text:lower():gsub("[\194-\244][\128-\191]*", function(ch)
    local f = folded[ch]
    if not f then
      f = vault.kebab(ch)
      f = f ~= "" and f or "-"
      folded[ch] = f
    end
    return f
  end)
  return (lowered:gsub("[^a-z0-9]+", "-"))
end

---The words of a title or a slug that count.
---@param text string|nil
---@return Tasks.NearDupWords
function M.words(text)
  local seq, set, n = {}, {}, 0
  for w in fold(type(text) == "string" and text or ""):gmatch("[^-]+") do
    -- a lone letter says nothing; a lone digit tells the parts of a series apart (`review-phase-2`)
    if (#w >= 2 or w:match("^%d$")) and not M.STOP[w] then
      seq[#seq + 1] = w
      if not set[w] then
        set[w] = true
        n = n + 1
      end
    end
  end
  return { seq = seq, set = set, n = n }
end

---@class Tasks.NearDupSig
---@field title Tasks.NearDupWords
---@field slug Tasks.NearDupWords

---The signature of a task: the words of its title and of its slug.
---@param title string|nil
---@param slug string|nil
---@return Tasks.NearDupSig
function M.signature(title, slug)
  return { title = M.words(title), slug = M.words(slug) }
end

---@param a Tasks.NearDupWords
---@param b Tasks.NearDupWords
---@return number jaccard
---@return integer shared
local function jaccard(a, b)
  if a.n == 0 or b.n == 0 then
    return 0, 0
  end
  local small, large = a, b
  if small.n > large.n then
    small, large = b, a
  end
  local shared = 0
  for w in pairs(small.set) do
    if large.set[w] then
      shared = shared + 1
    end
  end
  return shared / (a.n + b.n - shared), shared
end

---The word edit distance of two lists (insert, delete, swap one word), or `cap + 1` once it is over `cap`.
---@param a string[]
---@param b string[]
---@param cap integer
---@return integer
local function distance(a, b, cap)
  if math.abs(#a - #b) > cap then
    return cap + 1
  end
  local prev = {}
  for j = 0, #b do
    prev[j] = j
  end
  for i = 1, #a do
    local cur, low = { [0] = i }, i
    for j = 1, #b do
      local cost = a[i] == b[j] and 0 or 1
      local v = math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost)
      cur[j] = v
      if v < low then
        low = v
      end
    end
    if low > cap then
      return cap + 1
    end
    prev = cur
  end
  return prev[#b]
end

---One or two words apart (`SERIES_MAX_EDITS`), never zero.
---@param a string[]
---@param b string[]
---@return boolean
local function series(a, b)
  local d = distance(a, b, M.SERIES_MAX_EDITS)
  return d > 0 and d <= M.SERIES_MAX_EDITS
end

---@param a Tasks.NearDupWords
---@param b Tasks.NearDupWords
---@return number|nil
local function part_score(a, b)
  -- the Jaccard index is at most small/large: most pairs end here without a look at their words
  local small, large = math.min(a.n, b.n), math.max(a.n, b.n)
  if small < M.MIN_SHARED or small < M.THRESHOLD * large then
    return nil
  end
  local j, shared = jaccard(a, b)
  if j >= M.THRESHOLD and shared >= M.MIN_SHARED then
    return j
  end
  return nil
end

---How alike two signatures are: the score (Jaccard) when they are near duplicates, else nil.
---@param a Tasks.NearDupSig
---@param b Tasks.NearDupSig
---@return number|nil
function M.score(a, b)
  local best = part_score(a.title, b.title)
  local s = part_score(a.slug, b.slug)
  if s and (not best or s > best) then
    best = s
  end
  if not best then
    return nil
  end
  if series(a.title.seq, b.title.seq) or series(a.slug.seq, b.slug.seq) then
    return nil
  end
  return best
end

---@param id string
---@return string
local function slug_of(id)
  local _, slug = vault.parse_id(id)
  return slug or id
end

---@class Tasks.NearDupPair
---@field a Tasks.Task  # the older of the two (by `created`, then id)
---@field b Tasks.Task  # the newer one: the hint is its
---@field score number

---The near duplicates among the open tasks of one area (status not `done`, readable as a task).
---@param tasks Tasks.Task[]
---@return Tasks.NearDupPair[]
function M.pairs(tasks)
  local open = {}
  for _, t in ipairs(tasks) do
    if t.valid ~= false and t.status ~= "done" and type(t.title) == "string" then
      open[#open + 1] = { t = t, sig = M.signature(t.title, slug_of(t.id)) }
    end
  end
  local out = {}
  for i = 1, #open do
    for j = i + 1, #open do
      local s = M.score(open[i].sig, open[j].sig)
      if s then
        local a, b = open[i].t, open[j].t
        local ka, kb = (a.created or "") .. "\0" .. a.id, (b.created or "") .. "\0" .. b.id
        if ka > kb then
          a, b = b, a
        end
        out[#out + 1] = { a = a, b = b, score = s }
      end
    end
  end
  table.sort(out, function(x, y)
    if x.b.id ~= y.b.id then
      return x.b.id < y.b.id
    end
    return x.a.id < y.a.id
  end)
  return out
end

---The open tasks of `tasks` (not `skip_id`) that a new title (and slug) nearly duplicates, best first.
---@param title string
---@param slug string|nil
---@param tasks Tasks.Task[]
---@param skip_id string|nil
---@return { task: Tasks.Task, score: number }[]
function M.matches(title, slug, tasks, skip_id)
  local sig = M.signature(title, slug or vault.kebab(title))
  local out = {}
  for _, t in ipairs(tasks) do
    if
      t.id ~= skip_id
      and t.valid ~= false
      and t.status ~= "done"
      and type(t.title) == "string"
    then
      local s = M.score(sig, M.signature(t.title, slug_of(t.id)))
      if s then
        out[#out + 1] = { task = t, score = s }
      end
    end
  end
  table.sort(out, function(x, y)
    if x.score ~= y.score then
      return x.score > y.score
    end
    return x.task.id < y.task.id
  end)
  return out
end

---The message of the hint / the warning.
---@param other Tasks.Task
---@return string
function M.message(other)
  return ('the title is nearly that of open task %s ("%s"): a duplicate? merge them or sharpen a title'):format(
    other.id,
    other.title
  )
end

return M
