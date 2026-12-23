-- TESTS/tasks_path_from_draft_op_spec.lua -- the operation `path_from_draft` of `tasks-ops/1` (capability
-- `path_from_draft`): a whole learning path from the text of a draft, what `tasks path-new --from` does for a front end that
-- cannot start the CLI. A sound draft is written (a dry run writes nothing: the vault tree is the same before and after),
-- a draft with findings is an answer with findings and writes nothing, also without `dry_run`; the limits and the
-- usage errors of the other operations with a text hold, and no answer names a path of this machine.
-- @scans-data: the spec lists its fixture vault in the temp folder only

---@diagnostic disable: need-check-nil
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local api = require("tasks_nvim.api")
  local contract = require("tasks_nvim.contract")
  local ops_mod = require("tasks_nvim.ops")
  local fsio = require("tasks_nvim.fsio")

  local A = "lib.nvim"
  local root = F.vault(H)

  eq(
    vim.tbl_contains(contract.CAPABILITIES, "path_from_draft"),
    true,
    "the capability is announced"
  )

  ---@param list table[]
  ---@param dry boolean
  ---@return table[] results
  ---@return string text
  local function run(list, dry)
    local text = api.call(
      "ops",
      vim.json.encode({ ops = list, dry_run = dry }),
      { root = root, today = F.TODAY }
    )
    local doc = vim.json.decode(text)
    eq(doc.kind, "tasks.result", text)
    return doc.results, text
  end

  ---Every file of the vault with its version: what a dry run must leave as it is.
  ---@return table<string, string>
  local function tree()
    local out = {}
    local function walk(dir)
      for name, kind in vim.fs.dir(dir) do
        local p = dir .. "/" .. name
        if name ~= ".git" then
          if kind == "directory" then
            walk(p)
          else
            out[p] = fsio.etag(fsio.read(p) or "")
          end
        end
      end
    end
    walk(root)
    return out
  end

  ---@param title string
  ---@param last string|nil  # The last point of the draft.
  ---@return string
  local function draft(title, last)
    return table.concat({
      "---",
      "title: " .. title,
      "areas: [lib.nvim]",
      "---",
      "",
      "Lua so weit lernen, dass sich ein Plugin lesen lässt.",
      "",
      "## Lernpunkte",
      "",
      "- [ ] Grundlagen {#grundlagen}",
      "  - [ ] Typen und Werte {xp=5} {#typen}",
      last or "  - [ ] Tabellen {xp=5} {#tabellen}",
      "",
    }, "\n")
  end

  local function op(text, extra)
    return vim.tbl_extend("force", { op = "path_from_draft", area = A, text = text }, extra or {})
  end

  -- ── a sound draft: a dry run names the path and writes nothing ──
  local sound = draft("Lua lernen aus einem Entwurf")
  local before = tree()
  local dry, dry_text = run({ op(sound) }, true)
  eq(dry[1].ok, true, dry_text)
  eq(dry[1].outcome, "would_create")
  eq(dry[1].id, A .. "/lua-lernen-aus-einem-entwurf")
  eq(dry[1].file, A .. "/ROADMAP/paths/lua-lernen-aus-einem-entwurf.md", "the file is relative")
  eq(dry[1].draft.findings, {}, "no finding")
  eq(dry[1].changed_ids, {}, "a dry run changes nothing")
  eq(tree(), before, "a dry run leaves the vault tree as it was")

  -- ── the same request for real ──
  local real, real_text = run({ op(sound) }, false)
  eq(real[1].ok, true, real_text)
  eq(real[1].outcome, "created")
  eq(real[1].id, dry[1].id, "the dry run named the id the real run makes")
  eq(real[1].changed_ids, { real[1].id })
  local written = assert(H.read(root .. "/" .. real[1].file), "the path is written")
  has(written, "title: Lua lernen aus einem Entwurf\nareas: [lib.nvim]\nstatus: planning\n")
  has(written, "- [ ] Tabellen {xp=5} {#tabellen}\n")

  -- a second one of the same title: the slug was taken, `-2`, and it says so
  local again = run({ op(sound) }, false)
  eq(again[1].id, A .. "/lua-lernen-aus-einem-entwurf-2")
  eq(again[1].renamed, true)

  -- ── a draft with findings is an answer, not a failure: nothing written, in a dry run or not ──
  local broken = table.concat({
    "---", -- 1
    "title: Kaputter Entwurf", -- 2
    "---", -- 3
    "", -- 4
    "## Lernpunkte", -- 5
    "", -- 6
    "- [ ] eins {#a}", -- 7
    "- [ ] zwei {#a}", -- 8
    "- [ ] Pfeil ins Leere → lib.nvim/gibt-es-nicht", -- 9
    "",
  }, "\n")
  for _, dry_run in ipairs({ true, false }) do
    local b = tree()
    local res, text = run({ op(broken) }, dry_run)
    eq(res[1].ok, true, "a draft with findings is no failure of the request: " .. text)
    eq(res[1].outcome, "blocked")
    eq(res[1].changed_ids, {})
    local codes = {}
    for _, f in ipairs(res[1].draft.findings) do
      codes[f.code] = f
      eq(type(f.line), "number")
      ok(f.severity == "error" or f.severity == "warn", f.severity)
      eq(type(f.message), "string")
    end
    eq(codes["path-duplicate-key"].line, 8)
    eq(codes["path-arrow-dangling"].line, 9)
    eq(tree(), b, "a draft with findings writes nothing (dry_run " .. tostring(dry_run) .. ")")
  end

  -- no frontmatter, no title: a finding of line 1, no id
  local bare = run({ op("## Lernpunkte\n\n- [ ] x\n") }, false)
  eq(bare[1].ok, true)
  eq(bare[1].outcome, "blocked")
  eq(bare[1].id, nil)
  eq(bare[1].draft.findings[1].code, "frontmatter-missing")
  eq(bare[1].draft.findings[1].line, 1)

  -- ── a marked point becomes a task: named in `draft.tasks`, made only for real ──
  local promoted = draft("Mit Aufgabe", "  - [ ] Tabellen {xp=5} {#tabellen} {promote effort=S}")
  local b2 = tree()
  local pdry = run({ op(promoted) }, true)
  eq(pdry[1].outcome, "would_create")
  eq(#pdry[1].draft.tasks, 1, "the task that would be made")
  eq(pdry[1].draft.tasks[1].area, A)
  eq(tree(), b2, "a dry run makes no task either")
  local preal = run({ op(promoted) }, false)
  eq(preal[1].outcome, "created")
  eq(#preal[1].draft.tasks, 1)
  local task_id = preal[1].draft.tasks[1].id
  ok(vim.tbl_contains(preal[1].changed_ids, task_id), "the task is among the changed ids")
  local task_file = root .. "/" .. A .. "/ROADMAP/tasks/" .. task_id:match("/(.+)$") .. ".md"
  ok(H.read(task_file) ~= nil, "the task file is written: " .. task_file)

  -- ── the slug is judged as `path_new` judges it ──
  local slugged = run({ op(draft("Mit Slug"), { slug = "mein-pfad" }) }, false)
  eq(slugged[1].id, A .. "/mein-pfad")
  local bad = run({ op(draft("Schlechter Slug"), { slug = "Nicht Erlaubt/../x" }) }, false)
  eq(bad[1].ok, false)
  eq(bad[1].error.code, "invalid_argument")

  -- ── limits and usage errors, as the other operations with a text ──
  local b3 = tree()
  local big = run({ op(draft("Gross") .. ("x"):rep(ops_mod.MAX_DRAFT + 1)) }, false)
  eq(big[1].ok, false)
  eq(big[1].error.code, "payload_too_large")
  local ctrl = run({ op(draft("Steuerzeichen") .. "\0") }, false)
  eq(ctrl[1].ok, false)
  eq(ctrl[1].error.code, "invalid_argument")
  local missing = run({ { op = "path_from_draft", area = A } }, false)
  eq(missing[1].ok, false)
  eq(missing[1].error.code, "invalid_argument")
  local no_area = run({ op(sound, { area = "gibt-es-nicht" }) }, false)
  eq(no_area[1].ok, false)
  eq(no_area[1].error.code, "not_found")
  eq(tree(), b3, "a refused request writes nothing")

  -- ── no answer names a path of this machine ──
  local _, all_text = run({ op(broken), op(sound, { slug = "nochmal" }) }, true)
  ok(not all_text:find(root, 1, true), "the vault path is not in the answer")
  ok(not all_text:find(vim.fs.normalize(root), 1, true), "nor in its slashed form")
end
