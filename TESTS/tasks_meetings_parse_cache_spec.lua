-- TESTS/tasks_meetings_parse_cache_spec.lua -- the parse cache of the meeting files (`meetings.from_file`), full: it
-- keeps what it has (clearing it emptied it on every scan of a vault with more meetings than it holds), and it drops
-- the entries of files that are gone to make room for new ones.

return function(H)
  local eq, ok = H.eq, H.ok
  local meetings = require("tasks_nvim.meetings")
  local uv = vim.uv or vim.loop

  local dir = H.tmpdir() .. "/meetings"
  vim.fn.mkdir(dir, "p")
  local old = os.time() - 5000
  local paths = {}
  for i = 1, 4 do
    paths[i] = ("%s/2026-11-0%d_meeting-%d.md"):format(dir, i, i)
    H.write(paths[i], ("---\ntitle: Meeting %d\ndate: 2026-11-0%d\n---\n\nNotes.\n"):format(i, i))
    -- an old file time, so the cache keeps it (a young file is never trusted)
    assert(uv.fs_utime(paths[i], old, old))
  end

  local max, prune_seconds = meetings.PARSE_CACHE_MAX, meetings.PARSE_CACHE_PRUNE_SECONDS
  meetings.PARSE_CACHE_MAX = 3
  meetings.reset_cache()
  local parse, parses = meetings.parse, 0
  meetings.parse = function(...)
    parses = parses + 1
    return parse(...)
  end
  local function read(path)
    return meetings.from_file(path, { area = "lib.nvim" })
  end

  for _ = 1, 2 do
    for _, p in ipairs(paths) do
      read(p)
    end
  end
  eq(parses, 5, "four files, three kept: the second round parses only the one that did not fit")
  eq(read(paths[2]).title, "Meeting 2", "a kept meeting reads as before")

  -- full of a file that is gone: the dead entry makes room for a new one
  ok(os.remove(paths[1]))
  meetings.PARSE_CACHE_PRUNE_SECONDS = 0
  parses = 0
  read(paths[4])
  read(paths[4])
  eq(parses, 1, "the dead entry was dropped, the new file is kept: the second look is no parse")

  meetings.parse = parse
  meetings.PARSE_CACHE_MAX = max
  meetings.PARSE_CACHE_PRUNE_SECONDS = prune_seconds
  meetings.reset_cache()
end
