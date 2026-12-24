-- TESTS/tasks_task_delete_spec.lua -- `task_delete` of the write door: a task just made (`new`, then `attach`) is
-- taken back on the version the caller knows, its file or its folder whole; a stale version, a claim of somebody else,
-- a link and a finished task are refused and nothing is deleted.

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local ops = require("tasks_nvim.ops")
  local fsio = require("tasks_nvim.fsio")
  local scan = require("tasks_nvim.scan")
  local claims = require("tasks_nvim.claims")

  local root = F.vault(H)
  local uploads = H.tmpdir() .. "/uploads"
  vim.fn.mkdir(uploads, "p")

  ---@param list table[]
  ---@param extra? table  # request fields (`dry_run`)
  ---@return table[] results
  local function run(list, extra)
    local doc, err = ops.run(
      vim.tbl_extend("force", { ops = list }, extra or {}),
      { root = root, today = F.TODAY, attach = { upload_dir = uploads } }
    )
    assert(doc and doc.kind == "tasks.result", (vim.inspect(err):gsub("\n", " ")))
    return doc.results
  end
  local function one(op, extra)
    return run({ op }, extra)[1]
  end
  local function index_text()
    return fsio.read(root .. "/lib.nvim/ROADMAP/TASKS.md") or ""
  end

  -- ── a plain task: made, then taken back on the version `new` named ───────────
  local made = one({ op = "new", area = "lib.nvim", title = "Delete me plain" })
  eq(made.ok, true, vim.inspect(made))
  local path = root .. "/" .. made.file
  ok(fsio.is_file(path), "the task is there")
  ok(index_text():find("Delete me plain", 1, true), "the index lists it")

  local no_version = one({ op = "task_delete", id = made.id })
  eq(no_version.ok, false)
  eq(no_version.error.code, "invalid_argument", "without if_match nothing goes")
  local stale = one({ op = "task_delete", id = made.id, if_match = "sha256:0" })
  eq(stale.error and stale.error.code, "conflict", vim.inspect(stale))
  ok(fsio.is_file(path), "a stale version deletes nothing")

  local dry = one(
    { op = "task_delete", id = made.id, if_match = made.etag_after },
    { dry_run = true }
  )
  eq(dry.outcome, "would_delete", vim.inspect(dry))
  eq(dry.changed_ids, {})
  ok(fsio.is_file(path), "a dry run deletes nothing")

  local gone = one({ op = "task_delete", id = made.id, if_match = made.etag_after })
  eq(gone.ok, true, vim.inspect(gone))
  eq(gone.outcome, "deleted")
  eq(gone.changed_ids, { made.id })
  eq(gone.file, made.file)
  eq(gone.inverse, nil, "the files are gone: no inverse")
  ok(vim.uv.fs_stat(path) == nil, "the file is gone")
  eq(scan.find(made.id, { root = root }), nil)
  ok(not index_text():find("Delete me plain", 1, true), "the index of the area no longer lists it")
  eq(one({ op = "task_delete", id = made.id, if_match = made.etag_after }).error.code, "not_found")

  -- ── a folder task with attachments: the folder goes whole ────────────────────
  local folder_task = one({ op = "new", area = "lib.nvim", title = "Delete me folder" })
  H.write(uploads .. "/u1", "a picture")
  H.write(uploads .. "/u2", "some notes")
  local results = run({
    {
      op = "attach",
      id = folder_task.id,
      from = "upload",
      upload = "u1",
      name = "shot.png",
      kind = "screenshot",
    },
    { op = "attach", id = folder_task.id, from = "upload", upload = "u2", name = "notes.txt" },
  })
  eq(results[2].ok, true, vim.inspect(results))
  local task = assert(scan.find(folder_task.id, { root = root }))
  eq(task.folder, true)
  local dir = vim.fs.dirname(task.path)
  ok(fsio.is_file(dir .. "/assets/screenshots/shot.png"))
  -- on the version the last attachment left (the caller chains `etag_after`)
  local folder_gone =
    one({ op = "task_delete", id = folder_task.id, if_match = results[2].etag_after })
  eq(folder_gone.ok, true, vim.inspect(folder_gone))
  ok(vim.uv.fs_stat(dir) == nil, "the folder with the attachments is gone")
  ok(fsio.is_dir(root .. "/lib.nvim/ROADMAP/tasks"), "the folder of the tasks stays")

  -- ── a link in the folder: nothing is deleted, nothing behind it touched ──────
  local linked = one({ op = "new", area = "lib.nvim", title = "Delete me linked" })
  H.write(uploads .. "/u3", "x")
  local att = one({ op = "attach", id = linked.id, from = "upload", upload = "u3", name = "x.txt" })
  eq(att.ok, true, vim.inspect(att))
  local ltask = assert(scan.find(linked.id, { root = root }))
  local outside = H.tmpdir() .. "/outside"
  H.write(outside .. "/keep.txt", "keep")
  local link = vim.fs.dirname(ltask.path) .. "/assets/link"
  if not vim.uv.fs_symlink(outside, link, { junction = true, dir = true }) then
    print("n/a  no symbolic link or junction can be made here")
  else
    local dry_denied = one(
      { op = "task_delete", id = linked.id, if_match = att.etag_after },
      { dry_run = true }
    )
    eq(dry_denied.error and dry_denied.error.code, "forbidden", "the dry run tells it")
    local denied = one({ op = "task_delete", id = linked.id, if_match = att.etag_after })
    eq(denied.error and denied.error.code, "forbidden", vim.inspect(denied))
    ok(fsio.is_file(ltask.path), "the task stays")
    ok(fsio.is_file(vim.fs.dirname(ltask.path) .. "/assets/x.txt"), "its attachment stays")
    ok(fsio.is_file(outside .. "/keep.txt"), "what the link points at is untouched")
    vim.uv.fs_unlink(link)
  end

  -- ── a task somebody else has claimed stays ───────────────────────────────────
  local held = one({ op = "new", area = "lib.nvim", title = "Delete me claimed" })
  local claimed = one({ op = "claim", id = held.id, by = "other-session", ["for"] = "1h" })
  eq(claimed.ok, true, vim.inspect(claimed))
  local fresh = assert(scan.find(held.id, { root = root }))
  local refused = one({
    op = "task_delete",
    id = held.id,
    if_match = fsio.etag(assert(fsio.read(fresh.path))),
    by = "me",
  })
  eq(refused.error and refused.error.code, "conflict", vim.inspect(refused))
  ok(fsio.is_file(fresh.path), "a claimed task stays")
  ok(claims.read(root, held.id) ~= nil, "a refused delete leaves the claim")

  -- ── the own claim goes with the task: the same id made again is free ─────────
  local mine = one({ op = "new", area = "lib.nvim", title = "Delete me mine" })
  eq(one({ op = "claim", id = mine.id, by = "me", ["for"] = "1h" }).ok, true)
  ok(claims.read(root, mine.id) ~= nil, "the task is claimed")
  local mine_task = assert(scan.find(mine.id, { root = root }))
  local mine_dry = one({
    op = "task_delete",
    id = mine.id,
    if_match = fsio.etag(assert(fsio.read(mine_task.path))),
    by = "me",
  }, { dry_run = true })
  eq(mine_dry.outcome, "would_delete", vim.inspect(mine_dry))
  ok(claims.read(root, mine.id) ~= nil, "a dry run leaves the claim")
  local mine_gone = one({
    op = "task_delete",
    id = mine.id,
    if_match = fsio.etag(assert(fsio.read(mine_task.path))),
    by = "me",
  })
  eq(mine_gone.ok, true, vim.inspect(mine_gone))
  eq(claims.read(root, mine.id), nil, "the claim of the deleted task is gone")
  local again = one({ op = "new", area = "lib.nvim", title = "Delete me mine" })
  eq(again.id, mine.id, "the same title makes the same id")
  eq(claims.read(root, again.id), nil, "the task made again is not claimed")

  -- ── a finished task is no open task ──────────────────────────────────────────
  local finished = root .. "/lib.nvim/Backlog/TASKS/2026-10-01_finished-one.md"
  H.write(finished, F.text(F.meta("Finished one", "done")))
  local done_refused = one({
    op = "task_delete",
    id = "lib.nvim/finished-one",
    if_match = fsio.etag(fsio.read(finished)),
  })
  eq(done_refused.error and done_refused.error.code, "not_found", vim.inspect(done_refused))
  ok(fsio.is_file(finished))

  -- ── in one dry run: a task a `new` before it would make can be taken back ────
  local both = run({
    { op = "new", area = "lib.nvim", title = "Delete me draft" },
    { op = "task_delete", id = "lib.nvim/delete-me-draft", if_match = "sha256:any" },
  }, { dry_run = true })
  eq(
    both[2].error and both[2].error.code,
    "conflict",
    "the draft has its own version: " .. vim.inspect(both[2])
  )

  -- ── a delete while an attach copies: never an attachment without its task ───
  local mutate = require("tasks_nvim.mutate")
  local raced = one({ op = "new", area = "lib.nvim", title = "Delete me while attaching" })
  local raced_dir = root .. "/lib.nvim/ROADMAP/tasks/delete-me-while-attaching"
  H.write(uploads .. "/u4", "a picture")
  local real_copy = fsio.copy_whole
  local deleted, delete_err
  fsio.copy_whole = function(from, to)
    fsio.copy_whole = real_copy
    -- the other writer comes in now, on the version it knows (the folder form `attach` just made)
    local cur = assert(scan.find(raced.id, { root = root }))
    deleted, delete_err =
      mutate.delete(raced.id, { root = root, if_match = fsio.etag(assert(fsio.read(cur.path))) })
    return real_copy(from, to)
  end
  local attached, attach_err = mutate.attach(raced.id, uploads .. "/u4", { root = root })
  fsio.copy_whole = real_copy
  local task_file = raced_dir .. "/delete-me-while-attaching.md"
  local asset_file = raced_dir .. "/assets/u4"
  if fsio.is_file(task_file) then
    -- the delete waited for the attach and gave up: the task stays, with its attachment
    eq(deleted, nil, "the delete did not happen: " .. tostring(delete_err))
    ok(attached ~= nil, "the attach went through: " .. tostring(attach_err))
    ok(fsio.is_file(asset_file), "the attachment lies beside its task")
    eq(attached and attached.updated_err, nil, "the bump under the lock went through")
  else
    -- the delete won: the attach reports it and leaves nothing behind
    eq(attached, nil, "an attach to a deleted task is no success: " .. vim.inspect(attached))
    ok(deleted ~= nil, tostring(delete_err))
    ok(not fsio.is_file(asset_file), "no attachment without its task")
    ok(vim.uv.fs_stat(raced_dir) == nil, "no folder without its task")
  end

  -- ── a delete before one of the two locks of an attach: nothing attached ──────
  -- the first lock is the one of the folder form, the second the one of the copy
  for nth = 1, 2 do
    local early =
      one({ op = "new", area = "lib.nvim", title = "Delete me before the lock " .. nth })
    local early_dir = root .. "/lib.nvim/ROADMAP/tasks/delete-me-before-the-lock-" .. nth
    local real_lock = fsio.with_lock
    local early_deleted, early_err
    local calls = 0
    fsio.with_lock = function(...)
      calls = calls + 1
      if calls == nth then
        fsio.with_lock = real_lock
        local cur = assert(scan.find(early.id, { root = root }))
        eq(cur.folder == true, nth == 2, "the folder form is there before the second lock only")
        early_deleted, early_err = mutate.delete(
          early.id,
          { root = root, if_match = fsio.etag(assert(fsio.read(cur.path))) }
        )
      end
      return real_lock(...)
    end
    local early_attached, early_attach_err =
      mutate.attach(early.id, uploads .. "/u4", { root = root, name = "late.txt" })
    fsio.with_lock = real_lock
    ok(early_deleted ~= nil, "the delete went first: " .. tostring(early_err))
    eq(early_attached, nil, "an attach to a deleted task is no success")
    ok(tostring(early_attach_err):find("deleted meanwhile", 1, true), tostring(early_attach_err))
    ok(vim.uv.fs_stat(early_dir) == nil, "no folder without its task")
  end
end
