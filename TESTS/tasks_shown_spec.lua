-- TESTS/tasks_shown_spec.lua -- a value from a file that is cut for a message is cut between two characters: in the
-- messages of the marker file and of the machine rights, and in the document `tasks.hello` that carries the first.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local valid_utf8 = require("tasks_nvim.code_ref").valid_utf8
  local A_UMLAUT = "\195\164"

  ok(not valid_utf8("a\195"), "the check sees half a character")

  -- 39 bytes and a character of two: the limit of 40 bytes lies in the middle of it
  local long = ("a"):rep(39) .. A_UMLAUT .. " und mehr"
  local cut = ("a"):rep(39) .. "..."

  -- ── the function ───────────────────────────────────────────────────────────
  local shown = require("tasks_nvim.shown")
  eq(shown(long), cut, "the character at the limit goes as a whole")
  eq(
    shown(("a"):rep(38) .. A_UMLAUT .. "b"),
    ("a"):rep(38) .. A_UMLAUT .. "...",
    "it stays when it fits"
  )
  eq(shown(("a"):rep(38) .. A_UMLAUT), ("a"):rep(38) .. A_UMLAUT, "40 bytes are not cut")
  eq(shown(("a"):rep(41)), ("a"):rep(40) .. "...", "plain text is cut at 40")
  eq(
    shown(("a"):rep(38) .. "\240\159\152\128"),
    ("a"):rep(38) .. "...",
    "a character of four bytes"
  )
  eq(shown("a\27[2Jb"), "a [2Jb", "control characters go")
  eq(shown(12), "12", "a number")
  eq(shown(("\128"):rep(50)), "...", "nothing but continuation bytes ends too")

  -- ── the marker file ────────────────────────────────────────────────────────
  local marker = require("tasks_nvim.vault_marker")
  local text = '{"schema":1,"plugin":"tasks.nvim","kind":"tasks.vault","layout_version":1,"lang":"'
    .. long
    .. '"}'
  local got, err = marker.validate(text)
  eq(got, nil)
  has(err, "lang '" .. cut .. "' is none of")
  ok(valid_utf8(err), "the message of the marker file is UTF-8")

  -- ── the machine rights ─────────────────────────────────────────────────────
  local rights, rerr =
    require("tasks_nvim.machine_rights").validate(vim.json.encode({ [long] = 1 }))
  eq(rights, nil)
  has(rerr, "unknown key '" .. cut .. "'")
  ok(valid_utf8(rerr), "the message of the machine rights is UTF-8")

  -- ── tasks.hello ────────────────────────────────────────────────────────────
  local root = vim.fs.normalize(vim.fn.tempname())
  vim.fn.mkdir(root .. "/demo.nvim/ROADMAP/tasks", "p")
  vim.fn.writefile({ text }, marker.path(root))
  local doc = require("tasks_nvim.contract").hello({ root = root })
  local json = require("tasks_nvim.contract").encode(doc)
  vim.fn.delete(root, "rf")
  has(json, "is none of", "hello names the problem")
  ok(not json:find("\239\191\189", 1, true), "tasks.hello has no U+FFFD at the cut")
end
