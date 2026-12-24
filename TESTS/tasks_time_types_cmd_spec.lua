-- TESTS/tasks_time_types_cmd_spec.lua -- the types and categories of a vault from the command line (`tasks time types`,
-- `time type|category add|set|remove`) and in the editor (`:Tasks time types`).
-- @scans-data (what it lists is a fixture vault in a temp folder)

---@diagnostic disable: need-check-nil, duplicate-set-field
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has, lacks = H.eq, H.ok, H.has, H.lacks
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local cli = require("tasks_nvim.cli")
  local fsio = require("tasks_nvim.fsio")
  local tt = require("tasks_nvim.time_types")

  local root = F.vault(H)
  local FILE = root .. "/time-types.json"
  local function run(...)
    local out, err = {}, {}
    local code =
      cli.run(vim.list_extend({ "time", ... }, { "--vault=" .. root, "--today=" .. F.TODAY }), {
        out = function(s)
          out[#out + 1] = s
        end,
        err = function(s)
          err[#err + 1] = s
        end,
      })
    return { code = code, out = table.concat(out), err = table.concat(err) }
  end
  local function fine(...)
    local r = run(...)
    eq(r.code, 0, r.err)
    return r
  end

  -- ── the command line ──
  has(fine("types").out, "type\tlunch_break\tMittagspause / Lunch break\tin=break")
  local dry = fine(
    "category",
    "add",
    "volunteering",
    "--counts-as=none",
    "--label-de=Ehrenamt",
    "--label-en=Volunteering",
    "--colour=3",
    "--dry-run"
  )
  has(dry.out, "would_create\tvolunteering")
  eq(fsio.read(FILE), nil)
  fine(
    "category",
    "add",
    "volunteering",
    "--counts-as=none",
    "--label-de=Ehrenamt",
    "--label-en=Volunteering",
    "--colour=3"
  )
  fine(
    "type",
    "add",
    "club",
    "--category=volunteering",
    "--label-de=Verein",
    "--label-en=Club",
    "--mark=V"
  )
  has(fine("types").out, "type\tclub\tVerein / Club\tin=volunteering own")
  has(fine("types").out, "category\tvolunteering\tEhrenamt / Volunteering\tcounts-as=none own")
  eq(vim.json.decode(fine("types", "--format=json").out).own.types[1].mark, "V")
  H.write(
    root .. "/lib.nvim/TIME/2026-11-02.md",
    "---\ndate: 2026-11-02\n---\n\n- 08:00-09:00 club\n"
  )
  local changed = fine("type", "set", "club", "--counts-as-work=yes", "--mark=", "--dry-run")
  has(changed.err, "1 entries (2026-11-02 to 2026-11-02) would count otherwise: counts_as_work")
  eq(tt.load(root).book.marks.club, "V")
  fine("type", "set", "club", "--counts-as-work=yes", "--mark=")
  eq(tt.load(root).book.marks.club, nil)
  eq(tt.load(root).book.work.club, true)
  fine("type", "set", "travel", "--hidden=yes")
  eq(tt.load(root).book.hidden.travel, true)

  local before = fsio.read(FILE)
  for _, case in ipairs({
    { 2, "there is a type 'club'", "type", "add", "club", "--mark=C" },
    { 2, "no type 'clib'", "type", "set", "clib", "--mark=C" },
    { 2, "nothing to write", "type", "set", "club" },
    { 2, "yes or no", "type", "set", "club", "--hidden=maybe" },
    { 2, "takes a number", "category", "set", "volunteering", "--colour=red" },
    { 2, "remove takes no field", "type", "remove", "club", "--mark=C" },
    { 2, "1 entries are of the type 'club'", "type", "remove", "club" },
    { 1, "no category 'nothing'", "category", "remove", "nothing" },
    { 2, "usage: time type", "type", "rename", "club" },
    { 2, "usage: time type", "type" },
    { 2, "belongs to time type and time category", "list", "--mark=C" },
  }) do
    local r = run(unpack(case, 3))
    eq(r.code, case[1], r.err)
    has(r.err, case[2])
    eq(fsio.read(FILE), before)
  end

  -- ── the editor ──
  local was = {
    vault = vim.env.TASKS_VAULT,
    select = vim.ui.select,
    input = vim.ui.input,
    notify = vim.notify,
  }
  vim.env.TASKS_VAULT = root
  local confirm = require("tasks_nvim.ui.confirm")
  was.yesno = confirm.yesno
  local said, picks, lines, asked, accept = {}, {}, {}, nil, true
  vim.notify = function(msg)
    said[#said + 1] = tostring(msg)
  end
  vim.ui.select = function(items, opts, on_choice)
    local want = table.remove(picks, 1)
    for _, item in ipairs(items) do
      if want and opts.format_item(item):find(want, 1, true) then
        return on_choice(item)
      end
    end
    on_choice(nil)
  end
  vim.ui.input = function(_, on_text)
    on_text(table.remove(lines, 1))
  end
  confirm.yesno = function(msg, _, cb)
    asked = msg
    cb(accept)
  end
  local function use(choices, texts)
    picks, lines, asked = choices, texts or {}, nil
    vim.cmd("Tasks time types")
    local heard = table.concat(said, "\n")
    said = {}
    return heard
  end
  local done, err = pcall(function()
    require("tasks_nvim.bindings.usrcmds").register()
    -- a new one, of a new category
    has(use({ "+ new category", "a break" }, { "pause", "Pause", "Pause" }), "pause: created")
    has(use({ "+ new type", "pause" }, { "coffee", "Kaffee", "Coffee" }), "coffee: created")
    eq(tt.load(root).book.category_of.coffee, "pause")
    has(use({ "+ new type" }, { "coffee" }), "there is a type coffee")
    -- a built-in one is hidden and shown, nothing else is offered
    eq(use({ "  lunch_break  ", "its name" }), "")
    has(use({ "  lunch_break  ", "hide it" }), "lunch_break: changed")
    eq(tt.load(root).book.hidden.lunch_break, true)
    use({ "  lunch_break  ", "show it again" })
    eq(tt.load(root).book.hidden.lunch_break, nil)
    -- entries that would count otherwise: it asks, and a no writes nothing
    local text = fsio.read(FILE)
    accept = false
    use({ "  club  ", "not work time" })
    has(asked, "1 entries (2026-11-02 to 2026-11-02) count otherwise")
    eq(fsio.read(FILE), text)
    accept = true
    has(use({ "  club  ", "not work time" }), "club: changed")
    eq(tt.load(root).book.work.club, nil)
    use({ "  club  ", "as its category" })
    lacks(fsio.read(FILE), "counts_as_work")
    -- the rest of the fields, and away
    use({ "  coffee  ", "its mark" }, { "K" })
    eq(tt.load(root).book.marks.coffee, "K")
    use({ "  pause  ", "its colour" }, { "7" })
    has(fsio.read(FILE), '"colour": 7')
    has(use({ "  pause  ", "its colour" }, { "red" }), "colour must be")
    has(use({ "category  pause", "remove it" }), "1 type(s) are in the category")
    has(use({ "  coffee  ", "remove it" }), "coffee: removed")
    has(use({ "  pause  ", "remove it" }), "pause: removed")
    -- a file with a fault is looked at, not written
    H.write(FILE, "{")
    has(use({ "  club  ", "remove it" }), "not a JSON object")
    has(use({ "  work  ", "hide it" }), "not written before it is mended")
    eq(fsio.read(FILE), "{")
  end)
  vim.env.TASKS_VAULT = was.vault
  vim.ui.select, vim.ui.input, vim.notify = was.select, was.input, was.notify
  confirm.yesno = was.yesno
  ok(done, tostring(err))
end
