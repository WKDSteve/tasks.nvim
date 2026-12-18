-- TESTS/tasks_checklist_cache_spec.lua -- `checklist.entries` reads an entry file only when its stat changed: a second
-- scan of an untouched list reads nothing, an own write re-reads that one entry, a file changed on the disk (also one
-- of the same size) is seen, a deleted one leaves, and a changed result never leaks into the cache.

return function(H)
  local eq, ok = H.eq, H.ok
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local checklist = require("tasks_nvim.checklist")
  local fsio = require("tasks_nvim.fsio")
  local uv = vim.uv or vim.loop

  local root = F.vault(H)
  local made = assert(
    require("tasks_nvim.ops").run(
      { ops = { { op = "checklist_new", title = "Cache" } } },
      { root = root, today = F.TODAY }
    )
  )
  local list = { id = made.results[1].id }
  ok(list.id, vim.inspect(made))
  local N = 40
  for i = 1, N do
    assert(checklist.add(list.id, ("Eintrag %02d"):format(i), { root = root, today = F.TODAY }))
  end

  -- count the reads the scan makes
  local reads = 0
  local read_was = fsio.read
  fsio.read = function(...)
    reads = reads + 1
    return read_was(...)
  end
  local function scan()
    reads = 0
    local all = checklist.entries(root, list.id)
    return all, reads
  end

  local first, n1 = scan()
  eq(#first, N)
  ok(n1 <= N, "the first scan reads each file at most once: " .. n1)
  local _, n2 = scan()
  eq(n2, 0, "an untouched list is not read again")

  -- an own write: only that entry is read again, and its change is seen
  local victim = first[3].id
  assert(checklist.set(victim, { done = true }, { root = root, today = F.TODAY }))
  local all, n3 = scan()
  eq(n3, 1, "one changed entry, one read")
  for _, e in ipairs(all) do
    eq(e.done ~= nil, e.id == victim, e.id)
  end

  -- a file changed on the disk with the same size and its mtime put back by hand is the limit; with a new mtime it is seen
  local path = first[5].path
  local text = assert(fsio.read(path))
  local old_title = first[5].title
  local new_title = old_title:gsub("%d%d$", "XX")
  local changed = text:gsub(vim.pesc(old_title), function()
    return new_title
  end)
  eq(#changed, #text, "same size")
  local st = assert(uv.fs_stat(path))
  local f = assert(io.open(path, "wb"))
  f:write(changed)
  f:close()
  assert(uv.fs_utime(path, st.atime.sec + 5, st.mtime.sec + 5))
  all, n3 = scan()
  eq(n3, 1, "the file changed on the disk is read again")
  local seen = false
  for _, e in ipairs(all) do
    seen = seen or e.title == new_title
  end
  ok(seen, "and its new title is shown")

  -- a deleted file leaves, a new one comes
  assert(uv.fs_unlink(first[7].path))
  all = scan()
  eq(#all, N - 1)
  assert(checklist.add(list.id, "Neu", { root = root, today = F.TODAY }))
  all, n3 = scan()
  eq(#all, N)
  eq(n3, 1, "only the new entry is read")

  -- what a caller does to an entry does not reach the cache
  all = scan()
  all[1].title = "VERÄNDERT"
  table.insert(all[1].tags, "x")
  local again = scan()
  for _, e in ipairs(again) do
    ok(
      e.title ~= "VERÄNDERT" and #e.tags == 0 or e.id ~= all[1].id,
      "the cache is not shared with callers"
    )
  end

  fsio.read = read_was
end
