-- TESTS/tasks_commit_snapshot_spec.lua -- `vault_commit.snapshot` / `changed_since`: what a command wrote is what stands
-- differently afterwards, and finding that out reads no file another session left uncommitted, however many there are.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq = H.eq
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local vcommit = require("tasks_nvim.vault_commit")
  local fsio = require("tasks_nvim.fsio")

  -- the clock of the "young" files stands still: on a busy machine more than two seconds pass between two steps
  local started = os.time()
  local root = F.vault(H)
  ---@param args string[]
  local function git(args)
    local res = vim.system(vim.list_extend({ "git", "-C", root }, args), { text = true }):wait()
    eq(res.code, 0, table.concat(args, " ") .. ": " .. tostring(res.stderr))
  end
  git({ "init", "-q" })
  git({ "config", "core.autocrlf", "false" })
  git({ "config", "user.name", "t" })
  git({ "config", "user.email", "t@example.org" })
  git({ "config", "commit.gpgsign", "false" })
  H.write(root .. "/lib.nvim/tracked.md", "tracked\n")
  git({ "add", "." })
  git({ "commit", "-q", "-m", "seed" })

  local dir = root .. "/lib.nvim/notes/"
  for _, name in ipairs({ "theirs", "same-size", "gone", "grown" }) do
    H.write(dir .. name .. ".md", "one\n")
  end
  H.write(root .. "/lib.nvim/tracked.md", "their edit\n")

  local real_clock, real_sha, real_builtin = vcommit.clock, fsio.sha256, vim.fn.sha256
  local reads = 0
  fsio.sha256 = function(...)
    reads = reads + 1
    return real_sha(...)
  end
  -- Neovim 0.11 refuses a text with a NUL byte
  vim.fn.sha256 = function(text)
    if text:find("\0", 1, true) then
      error("E976: Using a Blob as a String")
    end
    return real_builtin(text)
  end

  ---Changed by "a command" between two snapshots.
  local function command()
    H.write(dir .. "same-size.md", "two\n")
    H.write(dir .. "grown.md", "one and more\n")
    H.write(dir .. "new.md", "new\n")
    vim.fn.delete(dir .. "gone.md")
    vim.fn.delete(root .. "/lib.nvim/tracked.md")
  end
  local want = {
    "lib.nvim/notes/grown.md",
    "lib.nvim/notes/new.md",
    "lib.nvim/notes/same-size.md",
    "lib.nvim/tracked.md",
  }
  local function restore()
    vim.fn.delete(dir .. "new.md")
    for _, name in ipairs({ "same-size", "gone", "grown" }) do
      H.write(dir .. name .. ".md", "one\n")
    end
    H.write(root .. "/lib.nvim/tracked.md", "their edit\n")
  end

  local passed, err = pcall(function()
    -- Files that have been lying there for a while: nothing is read, before or after.
    vcommit.clock = function()
      return os.time() + 60
    end
    local before = vcommit.snapshot({ root = root })
    eq(vim.tbl_count(before), 5, "all uncommitted files")
    eq(vcommit.changed_since(before, vcommit.snapshot({ root = root, before = before })), {})
    command()
    local after = vcommit.snapshot({ root = root, before = before })
    eq(vcommit.changed_since(before, after), want, "what the command wrote")
    eq(reads, 0, "no file was read for it")

    -- Files written a moment ago: the time alone could hide a second write, so their contents decide.
    restore()
    vcommit.clock = function()
      return started
    end
    before = vcommit.snapshot({ root = root })
    eq(reads, 5, "five young files are read")
    H.write(dir .. "theirs.md", "one\n")
    after = vcommit.snapshot({ root = root, before = before })
    eq(vcommit.changed_since(before, after), {}, "written again with the same contents")
    local st = vim.uv.fs_stat(dir .. "same-size.md")
    command()
    vim.uv.fs_utime(dir .. "same-size.md", st.atime.sec, st.mtime.sec)
    after = vcommit.snapshot({ root = root, before = before })
    eq(vcommit.changed_since(before, after), want, "the same list")

    -- A repository of its own inside the vault is one entry of `git status`; its files are not this vault's.
    restore()
    vim.fn.mkdir(dir .. "nested", "p")
    vim.system({ "git", "init", "-q", dir .. "nested" }):wait()
    H.write(dir .. "nested/a.md", "a\n")
    before = vcommit.snapshot({ root = root })
    H.write(dir .. "nested/b.md", "b\n")
    after = vcommit.snapshot({ root = root, before = before })
    eq(vcommit.changed_since(before, after), {}, "nothing of the nested repository")

    -- A picture, a PDF: a NUL byte is no error, and what stands behind it counts.
    H.write(dir .. "shot.png", "PNG\0one")
    before = vcommit.snapshot({ root = root })
    H.write(dir .. "shot.png", "PNG\0two")
    after = vcommit.snapshot({ root = root, before = before })
    eq(vcommit.changed_since(before, after), { "lib.nvim/notes/shot.png" }, "behind the NUL")

    -- Two snapshots without `before`, the files young for the first one only: the wait is no change.
    before = vcommit.snapshot({ root = root })
    vcommit.clock = function()
      return os.time() + 60
    end
    eq(vcommit.changed_since(before, vcommit.snapshot({ root = root })), {}, "only time went by")
    command()
    local list = vcommit.changed_since(before, vcommit.snapshot({ root = root }))
    eq(list, want, "a real change is seen all the same")
  end)
  vcommit.clock, fsio.sha256, vim.fn.sha256 = real_clock, real_sha, real_builtin
  assert(passed, err)
end
