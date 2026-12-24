-- TESTS/tasks_literal_names_spec.lua -- a vault in a folder that is really called `$NAME`, with NAME set: what is
-- listed, moved and deleted is what lies in that folder, never in the one the variable points at. What the user types or
-- configures is still expanded, exactly once.
-- @scans-data: the folders it lists are fixture vaults in the temp folder

---@diagnostic disable: need-check-nil, param-type-mismatch
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local checklist = require("tasks_nvim.checklist")
  local cli = require("tasks_nvim.cli")
  local config = require("tasks_nvim.config")
  local contacts = require("tasks_nvim.contacts")
  local fsio = require("tasks_nvim.fsio")
  local ops = require("tasks_nvim.ops")
  local vault = require("tasks_nvim.vault")

  local NAME, INNER = "TASKS_NVIM_LITERAL_SPEC", "TASKS_NVIM_LITERAL_SPEC_INNER"
  local base = H.tmpdir()
  local made = F.vault(H)
  local literal, other = base .. "/$" .. NAME, base .. "/val"
  local root, foreign = literal .. "/vault", other .. "/vault"
  vim.fn.mkdir(literal, "p")
  vim.fn.mkdir(other, "p")
  assert(vim.uv.fs_rename(made, root))
  assert(vim.uv.fs_rename(F.vault(H), foreign))
  local uploads = base .. "/uploads"
  H.write(uploads .. "/up", "a picture")

  ---Every file and folder below `dir` with its bytes.
  local function tree(dir)
    local out = {}
    local function walk(at, rel)
      local handle = assert(vim.uv.fs_scandir(at))
      while true do
        local name, kind = vim.uv.fs_scandir_next(handle)
        if not name then
          return
        end
        out[rel .. name] = kind == "directory" and "(folder)" or H.read(at .. "/" .. name)
        if kind == "directory" then
          walk(at .. "/" .. name, rel .. name .. "/")
        end
      end
    end
    walk(dir, "")
    return out
  end
  local function one(op, at)
    local doc, err = ops.run(
      { ops = { op } },
      { root = at or root, today = F.TODAY, attach = { upload_dir = uploads } }
    )
    ok(doc, vim.inspect(err, { newline = " " }))
    return doc.results[1]
  end
  local function good(op, at)
    local r = one(op, at)
    eq(r.ok, true, vim.inspect(r, { newline = " " }))
    return r
  end
  ---@return integer code
  ---@return string said
  local function run(args)
    local said = {}
    local function put(s)
      said[#said + 1] = s
    end
    local code = cli.run(args, { out = put, err = put })
    return code, table.concat(said, "\n")
  end
  ---An entry in the folder form: its text and one attachment.
  local function entry(list, title)
    local r = good({ op = "entry_add", list = list, title = title })
    good({ op = "attach", id = r.id, from = "upload", upload = "up", name = "shot.png" })
    ok(fsio.is_file(root .. "/" .. r.id .. "/assets/shot.png"), "the attachment is there")
    return r.id, r.id:match("([^/]+)$")
  end

  local saved_cwd = assert(vim.uv.cwd())
  local saved = { TASKS_VAULT = vim.env.TASKS_VAULT }
  vim.env.TASKS_VAULT = nil
  vim.env[NAME] = "val"
  local ran, failure = pcall(function()
    -- ── the listing itself ───────────────────────────────────────────────────
    H.write(base .. "/list/$" .. NAME .. "/sub/deep/x.txt", "x")
    H.write(base .. "/list/$" .. NAME .. "/top.txt", "x")
    local function listed(depth)
      local out = {}
      for name, kind in fsio.dir(base .. "/list/$" .. NAME, { depth = depth }) do
        out[name] = kind
      end
      return out
    end
    eq(listed(nil), { ["top.txt"] = "file", sub = "directory" })
    eq(listed(2), { ["top.txt"] = "file", sub = "directory", ["sub/deep"] = "directory" })
    eq(listed(9)["sub/deep/x.txt"], "file")
    for _ in fsio.dir(base .. "/nowhere") do
      error("a folder that is not there has no entries")
    end

    -- ── checklists: what an entry holds goes where the entry goes ────────────
    -- both vaults have the same two lists; the other one stays as it is
    local ids = {}
    for _, title in ipairs({ "Eins", "Zwei", "Leer" }) do
      ids[title] = good({ op = "checklist_new", title = title }).id
      good({ op = "checklist_new", title = title }, foreign)
    end
    -- a list more in the other vault, and one of its lists is full
    good({ op = "checklist_new", title = "Fremd" }, foreign)
    for n = 1, 4 do
      good({ op = "entry_add", list = ids.Zwei, title = "E" .. n }, foreign)
    end
    good({ op = "checklist_new", title = "Nur hier" })
    local before = tree(other)
    eq(#checklist.lists(root), 4)
    local max = checklist.MAX_ENTRIES
    checklist.MAX_ENTRIES = 3

    local id, slug = entry(ids.Eins, "Verschieben")
    eq(checklist.entry_ids(root), { id })
    eq(#(checklist.entries(root, ids.Eins)), 1)
    good({ op = "entry_relist", id = id, list = ids.Zwei })
    good({
      op = "entry_delete",
      id = good({ op = "entry_add", list = ids.Zwei, title = "Platz" }).id,
    })
    checklist.MAX_ENTRIES = max
    ok(fsio.is_file(root .. "/" .. ids.Zwei .. "/" .. slug .. "/assets/shot.png"), "relist: moved")
    ok(not fsio.is_dir(root .. "/" .. id), "relist: nothing is left behind")

    id = entry(ids.Eins, "Befoerdern")
    local task = good({ op = "entry_promote", id = id, area = "lib.nvim" })
    local promoted = root .. "/lib.nvim/ROADMAP/tasks/" .. task.id:match("([^/]+)$")
    ok(fsio.is_file(promoted .. "/assets/shot.png"), "promote: the attachment is in the task")
    ok(not fsio.is_dir(root .. "/" .. id), "promote: nothing is left behind")

    id = entry(ids.Eins, "Loeschen")
    good({ op = "entry_delete", id = id })
    ok(not fsio.is_dir(root .. "/" .. id), "delete: the attachments go with the entry")

    -- a list is deleted only when it is empty: its own entries count, not those of the other list
    id = entry(ids.Eins, "Bleibt")
    eq(one({ op = "checklist_delete", id = ids.Eins }).error.code, "conflict")
    ok(fsio.is_file(root .. "/" .. id .. "/assets/shot.png"), "the list is untouched")
    H.write(root .. "/" .. ids.Leer .. "/.DS_Store", "x")
    good({ op = "checklist_delete", id = ids.Leer })
    ok(
      not fsio.is_dir(root .. "/" .. ids.Leer),
      "the empty list goes, with what the system left in it"
    )

    eq(tree(other), before, "the other vault is as it was")

    -- ── a contact with an attachment is not deleted ──────────────────────────
    H.write(
      root .. "/lib.nvim/CONTACTS/rick.md",
      '---\nname: "Rick"\ncreated: 2026-01-02\nupdated: 2026-01-02\n---\n\nText.\n'
    )
    good({ op = "attach", id = "lib.nvim/rick", from = "upload", upload = "up", name = "card.png" })
    vim.fn.mkdir(foreign .. "/lib.nvim/CONTACTS/rick", "p")
    before = tree(other)
    eq(one({ op = "contact_delete", id = "lib.nvim/rick" }).error.code, "conflict")
    ok(contacts.find("lib.nvim/rick", { root = root }), "the contact is still there")
    eq(tree(other), before, "the other vault is as it was")

    -- ── what else the vault lists ────────────────────────────────────────────
    H.write(root .. "/lib.nvim/ROADMAP/reports/2026-11-17_mine.md", "# Mine\n")
    H.write(root .. "/lib.nvim/ROADMAP/reports/2026-11-17_mine/data/x.csv", "x\n")
    local found = require("tasks_nvim.reports").all(root)
    eq(#found, 1)
    eq(found[1].files, { "2026-11-17_mine/data/x.csv" })
    H.write(root .. "/lib.nvim/ROADMAP/plans/p/p.md", "# P\n")
    H.write(root .. "/lib.nvim/ROADMAP/plans/p/assets/y.png", "x\n")
    local plan = vault.plan_files(root .. "/lib.nvim/ROADMAP/plans")[1]
    eq(plan and plan.slug, "p")
    eq(require("tasks_nvim.plans").assets(plan), { "assets/y.png" })
    H.write(
      root .. "/lib.nvim/TIME/2026-01-04.md",
      "---\ndate: 2026-01-04\nupdated: 2026-01-04\n---\n"
    )
    eq(#assert(require("tasks_nvim.time_entries").area("lib.nvim", { root = root })), 1)

    H.write(root .. "/ALL/groups/perf.md", "# Perf\n")
    eq(#require("tasks_nvim.resolve").groups({ roots = { root } }), 1)

    -- ── a rename follows a name through the files of its own vault ───────────
    local at = root .. "/lib.nvim"
    local head = "---\ntitle: Old\nstatus: doing\ncreated: 2026-01-01\nupdated: 2026-01-01\n---\n\n"
    H.write(at .. "/ROADMAP/paths/old.md", head .. "## Lernpunkte\n\n- [ ] first {#one}\n")
    H.write(
      at .. "/TIME/2026-01-05.md",
      "---\ndate: 2026-01-05\nupdated: 2026-01-05\n---\n\n- 10:00-11:00 work: other {path=lib.nvim/old#one}\n"
    )
    local history = root .. "/_Telemetry/history/learn-2026-01.jsonl"
    H.write(history, '{"day":"2026-01-02","path":"lib.nvim/old"}\n')
    vim.fn.mkdir(foreign .. "/lib.nvim/TIME", "p")
    vim.fn.mkdir(foreign .. "/_Telemetry/history", "p")
    before = tree(other)
    local rcode, rsaid = run({ "rename", "lib.nvim/old", "new", "--vault=" .. root })
    eq(rcode, 0, rsaid)
    has(H.read(at .. "/TIME/2026-01-05.md"), "path=lib.nvim/new#one", "the calendar follows")
    has(H.read(history), '"path":"lib.nvim/new"', "the figures follow")
    eq(tree(other), before, "the other vault is as it was")

    -- ── init-vault looks into the folder it is given ────────────────────────
    H.write(literal .. "/home/letter.txt", "x")
    vim.fn.mkdir(other .. "/home", "p")
    before = tree(other)
    vim.uv.chdir(literal)
    rcode, rsaid = run({ "init-vault", literal .. "/home", "--apply" })
    eq(rcode, 1, rsaid)
    has(rsaid, "has files and is no vault")

    -- ── which vault and which repository it is ──────────────────────────────
    vim.uv.chdir(root)
    eq(vault.root({ root = "." }), root, "--vault=. is the working directory")
    eq(vault.root({ root = "../vault" }), root)
    local code, said = run({ "new", "lib.nvim", "Hier", "--vault=." })
    eq(code, 0, said)
    ok(fsio.is_file(root .. "/lib.nvim/ROADMAP/tasks/hier.md"), said)
    eq(tree(other), before, "the other vault is as it was")

    -- a linked worktree whose `.git` file names its clone relative to itself
    local clone, wt = literal .. "/clone", literal .. "/wt"
    vim.fn.mkdir(clone .. "/.git/worktrees/wt", "p")
    H.write(wt .. "/.git", "gitdir: ../clone/.git/worktrees/wt\n")
    eq(vault.worktree_vault(clone, wt), wt)

    vim.fn.mkdir(literal .. "/lib.nvim/.git", "p")
    vim.fn.mkdir(other .. "/lib.nvim/.git", "p")
    H.write(literal .. "/lib.nvim/lua/x.lua", "x")
    local where, top = require("tasks_nvim.code_ref").relative(literal .. "/lib.nvim/lua/x.lua")
    eq(
      { where, top },
      { "lua/x.lua", literal .. "/lib.nvim" },
      "git runs in the repository of the file"
    )
    -- ── what is started or handed on ────────────────────────────────────────
    local sheet_run = require("tasks_nvim.sheet_run")
    H.write(literal .. "/testing.nvim/scripts/testing.lua", "")
    H.write(other .. "/testing.nvim/scripts/testing.lua", "")
    local function none()
      return nil
    end
    local beside = { vault = root, getenv = none, data_dir = base .. "/no-data" }
    eq(sheet_run.locate(beside), literal .. "/testing.nvim/scripts/testing.lua")
    beside.cli = literal .. "/testing.nvim/scripts/testing.lua"
    eq(sheet_run.locate(beside), beside.cli)
    eq(require("tasks_nvim.agent").payload({ id = "lib.nvim/x" }, root, "", "run", "k").vault, root)
    eq(require("tasks_nvim.draft").payload("x", root, {}).vault, root)

    -- ── the other direction: what is typed or configured ────────────────────
    -- the value of the variable is a folder whose own name holds the name of another variable
    vim.env[INNER], vim.env[NAME] = literal, "val"
    local kept = config.validate({
      vault = "$" .. INNER .. "/vault",
      vaults = { a = "$" .. INNER .. "/vault" },
    })
    eq(kept.vault, root, "setup({ vault }) is expanded once")
    vault.configure(kept)
    eq(vault.root(), root)
    eq(vault.switch("a"), root)
    vault.configure({ vaults = {}, vault = "" })
    eq(
      config.validate({ vault = "~/tasks-nvim-literal-spec" }).vault,
      vim.fs.normalize(vim.uv.os_homedir()) .. "/tasks-nvim-literal-spec"
    )

    vim.uv.chdir(base)
    eq(vault.root({ root = "$" .. NAME .. "/vault" }), foreign, "a typed variable is expanded")
    eq(fsio.doc_path("$" .. INNER .. "/x.md"), literal .. "/x.md")
    local function getenv(name)
      return name == "TESTING_NVIM_DIR" and "$" .. INNER .. "/testing.nvim" or nil
    end
    eq(
      sheet_run.locate({ vault = foreign, getenv = getenv, data_dir = base }),
      literal .. "/testing.nvim/scripts/testing.lua"
    )
    -- a typed folder is searched as what it was expanded to: no Markdown file there, none of the other folder's
    vim.fn.mkdir(literal .. "/docs", "p")
    H.write(literal .. "/docs/mine.md", "no link\n")
    H.write(other .. "/docs/foreign.md", "no link\n")
    local seen = {}
    local real = fsio.read
    fsio.read = function(path, ...)
      seen[#seen + 1] = path
      return real(path, ...)
    end
    local called, cerr =
      pcall(run, { "check", "--sources", "$" .. INNER .. "/docs", "--vault=" .. root })
    fsio.read = real
    ok(called, tostring(cerr))
    has(table.concat(seen, "\n"), literal .. "/docs/mine.md")
    H.lacks(table.concat(seen, "\n"), "foreign.md")
  end)
  vim.uv.chdir(saved_cwd)
  vim.env[NAME], vim.env[INNER] = nil, nil
  vim.env.TASKS_VAULT = saved.TASKS_VAULT
  vault.configure({ vaults = {}, vault = "" })
  assert(ran, failure)
end
