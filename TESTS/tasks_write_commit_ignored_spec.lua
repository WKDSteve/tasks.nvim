-- TESTS/tasks_write_commit_ignored_spec.lua -- a file a command wrote that git ignores is in no `git status`: with
-- `--commit` the command says so, commits nothing and keeps the file (not rc 0 without a commit, and no `done` that
-- commits the removal of a task and leaves the finished file behind).

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq, ok = H.eq, H.ok
  local W =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/write_commit_fixture.lua")(H)
  local root, area, git, run, head, head_files = W.root, W.area, W.git, W.run, W.head, W.head_files
  local exclude = root .. "/.git/info/exclude"
  ---@param ... string
  local function ignore(...)
    H.write(exclude, table.concat({ ... }, "\n") .. "\n")
  end
  ---@param rel string
  ---@return boolean
  local function exists(rel)
    return vim.uv.fs_stat(root .. "/" .. rel) ~= nil
  end
  ---@param said string
  ---@param needle string
  local function says(said, needle)
    ok(said:find(needle, 1, true), ("expected %q in: %s"):format(needle, said))
  end

  local tasks = area .. "/ROADMAP/tasks/"
  local done_dir = area .. "/Backlog/TASKS/"

  -- new --commit: the file is ignored.
  ignore("*hidden*")
  local before = head()
  local code, said = run({ "new", area, "Hidden one", "--slug=hidden-one", "--commit" })
  eq(code, 1, said)
  says(said, "git ignores " .. tasks .. "hidden-one.md")
  says(said, "nothing was committed")
  ok(not said:find("committed\t", 1, true), "claims no commit: " .. said)
  eq(head(), before, "new: no commit")
  ok(exists(tasks .. "hidden-one.md"), "new: the file is kept")

  -- without --commit: the list has it (so `tasks commit` refuses it) and a warning says why.
  code, said = run({ "new", area, "Hidden two", "--slug=hidden-two" })
  eq(code, 0, said)
  says(said, "warn: git ignores " .. tasks .. "hidden-two.md")
  says(said, "commit-paths\t" .. tasks .. "hidden-two.md")

  -- done --commit of a task whose file was never committed because it is ignored.
  code, said = run({ "done", area .. "/hidden-one", "--commit" })
  eq(code, 1, said)
  says(said, "git ignores " .. done_dir)
  eq(head(), before, "done of an ignored task: no commit")

  -- done --commit where only the destination is ignored: never commit the removal alone.
  ignore()
  code, said = run({ "new", area, "Moves", "--slug=moves", "--commit" })
  eq(code, 0, said)
  ignore(done_dir)
  before = head()
  code, said = run({ "done", area .. "/moves", "--commit" })
  eq(code, 1, said)
  says(said, "git ignores " .. done_dir .. "2026-10-03_moves.md")
  eq(head(), before, "done into an ignored folder: no commit")
  ok(exists(done_dir .. "2026-10-03_moves.md"), "done: the finished file is kept")
  local listed = W.listed(said)
  eq(
    table.concat(listed, ","),
    done_dir .. "2026-10-03_moves.md," .. tasks .. "moves.md",
    "both halves of the move are listed"
  )
  -- the rule gone, the list commits the whole move
  ignore()
  code, said = run(vim.list_extend({ "commit", "--message=moved" }, listed))
  eq(code, 0, said)
  ok(W.any(head_files(), done_dir .. "2026-10-03_moves.md"), "the finished file landed")
  ok(W.any(head_files(), tasks .. "moves.md"), "with the removal")

  -- A tracked attachment that would move into an ignored place is a removal in history too.
  local dir = tasks .. "folded"
  local meta =
    "---\ntitle: Folded\nstatus: open\nprio: 2\ncreated: 2026-01-01\nupdated: 2026-01-01\n---\n\nx\n"
  H.write(root .. "/" .. dir .. "/folded.md", meta)
  H.write(root .. "/" .. dir .. "/assets/shot.png", "png")
  git({ "add", "--", dir })
  eq(select(2, git({ "commit", "-q", "-m", "folded", "--", dir })), 0, "seed folder task")
  ignore(done_dir .. "**/*.png")
  before = head()
  code, said = run({ "done", area .. "/folded", "--commit" })
  eq(code, 1, said)
  says(said, "assets/shot.png")
  eq(head(), before, "tracked attachment into an ignored place: no commit")

  -- An attachment that was ignored and stays ignored is nothing git ever had: committed, without a word about it.
  -- A note ignored before and moved along is named.
  dir = tasks .. "clip"
  ignore("*.mp4", "scratch.md")
  H.write(root .. "/" .. dir .. "/clip.md", (meta:gsub("Folded", "Clip")))
  H.write(root .. "/" .. dir .. "/assets/movie.mp4", "mp4")
  H.write(root .. "/" .. dir .. "/scratch.md", "mine\n")
  git({ "add", "--", dir })
  eq(
    select(2, git({ "commit", "-q", "-m", "clip", "--", dir })),
    0,
    "seed folder task with ignored files"
  )

  -- commit <folder>: an ignored .md below it is named, not passed over.
  H.write(root .. "/" .. dir .. "/clip.md", (meta:gsub("Folded", "Clip again")))
  code, said = run({ "commit", dir, "--message=clip" })
  eq(code, 0, said)
  says(said, "warn: not committed, git ignores " .. dir .. "/scratch.md")
  ok(not said:find("movie.mp4", 1, true), "an ignored attachment is no news: " .. said)
  code, said = run({ "commit", dir, "--message=again" })
  eq(code, 1, said)
  says(said, "nothing to commit: git ignores " .. dir .. "/scratch.md")

  code, said = run({ "done", area .. "/clip", "--commit" })
  eq(code, 0, said)
  says(said, "committed\t")
  says(said, "warn: not committed, git ignores " .. done_dir)
  says(said, "scratch.md")
  ok(not said:find("movie.mp4", 1, true), "moved ignored attachment: no news: " .. said)

  -- plan-close moves the plan into the Backlog: ignored there, nothing of it would land.
  H.write(
    root .. "/" .. area .. "/ROADMAP/plans/quiet.md",
    "---\ntitle: quiet\nstatus: doing\nareas: [lib.nvim]\nphase_order: []\ncreated: 2026-01-01\nupdated: 2026-01-01\n---\n\nx\n"
  )
  ignore("*quiet*")
  before = head()
  code, said = run({ "plan-close", area .. "/quiet", "--commit" })
  eq(code, 1, said)
  says(said, "git ignores " .. area .. "/Backlog/")
  eq(head(), before, "plan-close of an ignored plan: no commit")
end
