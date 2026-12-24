-- TESTS/tasks_learn_links_spec.lua -- the links of a learning point as their labels (`tasks_nvim.ui.learn_links`, the
-- view of `:Tasks learn`): where the links of a line are (`mdlinks.inline`), what the screen shows for a point with one
-- link and for one with many, on the line of the cursor (the text as written, `gx` on its target), in a closed fold,
-- after a resize, and that neither the buffer nor the file changes.

---@diagnostic disable: need-check-nil, duplicate-set-field
-- Why: a value is bound with assert()/ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has, lacks = H.eq, H.ok, H.has, H.lacks
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local learn = require("tasks_nvim.ui.learn")
  local links = require("tasks_nvim.ui.learn_links")
  local mdlinks = require("tasks_nvim.mdlinks")
  local vault = require("tasks_nvim.vault")

  -- ── the links of a line ──
  local function labels(line)
    return vim.tbl_map(function(l)
      eq(line:sub(l.label_from, l.label_to), l.label)
      return { line:sub(l.from, l.to), l.label, l.target, l.image }
    end, mdlinks.inline(line))
  end
  eq(labels("- [ ] Read [a](x.md)."), { { "[a](x.md)", "a", "x.md", false } })
  eq(labels('[a](<b c.md>), [d [e]](f(1).pdf#page=2 "T") [g]( )'), {
    { "[a](<b c.md>)", "a", "b c.md", false },
    { '[d [e]](f(1).pdf#page=2 "T")', "d [e]", "f(1).pdf#page=2", false },
  })
  eq(
    labels("![pic](a.png) `[no](x)` \\[no](y) [open](z"),
    { { "![pic](a.png)", "pic", "a.png", true } }
  )
  eq(labels("[no\\](x)"), {}, "an escaped bracket closes no label")
  eq(labels("[id]: target.md"), {}, "a reference definition is no link in the text")
  eq(
    labels("[![pic](a.png)](b.md)"),
    { { "[![pic](a.png)](b.md)", "![pic](a.png)", "b.md", false } }
  )

  -- ── the wrap: every character once, no line too wide, a long word cut ──
  local function flat(lines)
    return vim.tbl_map(function(line)
      return table.concat(vim.tbl_map(function(c)
        return c[1]
      end, line))
    end, lines)
  end
  eq(
    flat(links.wrap({ { "- [ ] aa " }, { "bb", "X" }, { " cc dd" } }, 11, 2)),
    { "- [ ] aa bb", "  cc dd" }
  )
  eq(flat(links.wrap({ { "abcdefghij" } }, 4, 0)), { "abcd", "efgh", "ij" })
  eq(flat(links.wrap({ { "\228\184\150\231\149\140" } }, 1, 0)), { "\228\184\150", "\231\149\140" })
  eq(flat(links.wrap({ { "" } }, 4, 2)), { "" })

  -- ── the view ──
  local root = F.vault(H)
  vault.set_root(root)
  local BOOK =
    "../../../../Literatur/01_Fundamentals/Operating_Systems/Stallings_2018_9ed.pdf#page="
  local function reading(from, to)
    local out = {}
    for i = from, to do
      out[#out + 1] = ("[3.%d Teil](%s%d)"):format(i, BOOK, 100 + i)
    end
    return table.concat(out, " \194\183 ")
  end
  local file = root .. "/lib.nvim/ROADMAP/paths/os.md"
  local original = table.concat({
    "---", -- 1
    "title: OS", -- 2
    "status: doing", -- 3
    "---", -- 4
    "", -- 5
    "## Lernpunkte", -- 6
    "", -- 7
    "- [ ] Prozesse", -- 8
    "  - [ ] Lesen: " .. reading(1, 9) .. " {xp=5}", -- 9
    "  - [x] Kurz: " .. reading(10, 14), -- 10
    "    > Notiz dazu", -- 11
    "  - [ ] [Manual](https://e.org/m)", -- 12
    "- [ ] Danach " .. reading(15, 19), -- 13
    "- [ ] Ende", -- 14
    "", -- 15
  }, "\n")
  H.write(file, original)
  local columns, height = vim.o.columns, vim.o.lines
  vim.o.columns, vim.o.lines = 70, 45
  vim.cmd("silent only!")
  vim.cmd("silent edit! " .. vim.fn.fnameescape(file))
  local buf, win = vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win()
  vim.wo[win].wrap = true
  vim.wo[win].conceallevel = 0
  local function at(row, col)
    vim.api.nvim_win_set_cursor(win, { row, col or 0 })
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = buf })
  end
  ---The rows of the screen that belong to the window, without blanks at their end.
  local function screen()
    vim.cmd("redraw!")
    local out = {}
    for r = 1, vim.api.nvim_win_get_height(win) do
      local cells = {}
      for c = 1, vim.api.nvim_win_get_width(win) do
        cells[c] = vim.fn.screenstring(r, c)
      end
      out[r] = (table.concat(cells):gsub("%s+$", ""))
    end
    return out
  end
  ---@return integer|nil row, integer count
  local function where(rows, needle)
    local first, n = nil, 0
    for i, text in ipairs(rows) do
      if text:find(needle, 1, true) then
        first, n = first or i, n + 1
      end
    end
    return first, n
  end

  at(1)
  learn.attach(buf)
  local shown = screen()
  local all = table.concat(shown, "\n")
  lacks(all, "Literatur", "no target on the screen")
  lacks(all, "](")
  for i = 1, 19 do
    has(all, "3." .. i)
  end
  local p1, p2 = where(shown, "Lesen: 3.1 Teil"), where(shown, "Kurz: 3.10 Teil")
  local note, single = where(shown, "> Notiz dazu"), where(shown, "[ ] Manual")
  local after, last = where(shown, "Danach 3.15 Teil"), where(shown, "[ ] Ende")
  ok(p1 and p2 and note and single and after and last, all)
  ok(p1 < p2 and p2 < note and note < single and single < after and after < last, all)
  eq(p2 - p1, 2, "nine labels take two rows, not the dozen of their targets: " .. all)
  has(all, "5 XP", "what stands behind the line stands behind its labels")
  ok(not all:find("e.org", 1, true), "a single link shows its label only")

  -- the line of the cursor: as written, once, at its place
  at(9)
  shown = screen()
  has(table.concat(shown, "\n"), "[3.1 Teil](../../")
  eq(select(2, where(shown, "Lesen:")), 1, "the labels do not stand beside the text")
  ok(where(shown, "Prozesse") < where(shown, "Lesen:"))
  ok(where(shown, "Lesen:") < where(shown, "Kurz: 3.10 Teil"), "the next point stands below it")
  -- `gx` on a target there gives that target
  local opened = {}
  local real_open = vim.ui.open
  vim.ui.open = function(target)
    opened[#opened + 1] = target
    return nil, nil
  end
  local line = vim.api.nvim_get_current_line()
  at(9, line:find(BOOK .. "103", 1, true) + 10)
  vim.cmd("normal gx")
  at(12, 20)
  vim.cmd("normal gx")
  vim.ui.open = real_open
  has(table.concat(opened, "\n"), BOOK:match("^[^#]+"))
  has(table.concat(opened, "\n"), "https://e.org/m")
  at(1)
  eq(where(screen(), "](../../"), nil, "hidden again when the cursor leaves")

  -- a closed fold takes its own points along and no other
  at(8)
  vim.cmd("9foldclose")
  shown = screen()
  eq(where(shown, "3.1 Teil"), nil)
  eq(select(2, where(shown, "Danach 3.15 Teil")), 1, table.concat(shown, "\n"))
  vim.cmd("normal! zR")

  -- a wider window: wrapped anew
  vim.o.columns = 140
  vim.api.nvim_exec_autocmds("WinResized", { buffer = buf })
  at(1)
  shown = screen()
  local wide = where(shown, "Lesen: 3.1 Teil")
  eq(where(shown, "Kurz: 3.10 Teil") - wide, 1, table.concat(shown, "\n"))
  -- without wrap a line is one row anyway: only the targets are hidden
  vim.wo[win].wrap = false
  learn.refresh(buf)
  lacks(table.concat(screen(), "\n"), "Literatur")
  vim.wo[win].wrap = true

  -- an image below a point stands before the labels of the next one
  vim.o.columns = 70
  vim.api.nvim_buf_set_lines(buf, 13, 14, false, {
    "- [ ] ![Bild](assets/images/a.svg)",
    "- [ ] Zuletzt " .. reading(20, 26),
  })
  learn.refresh(buf)
  shown = screen()
  ok(where(shown, "[image]") < where(shown, "Zuletzt 3.20 Teil"), table.concat(shown, "\n"))
  vim.cmd("silent undo")

  -- below the line of a code fence (hidden by the Markdown highlighting) no labels stand: the point stays a line
  vim.api.nvim_buf_set_lines(buf, 13, 14, false, {
    "- [ ] Code",
    "  ```",
    "  x",
    "  ```",
    "- [ ] Zuletzt " .. reading(20, 26),
  })
  at(1)
  learn.refresh(buf)
  local function hidden_rows()
    local out = {}
    for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, links.ns, 0, -1, { details = true })) do
      if m[4].conceal_lines then
        out[#out + 1] = m[2] + 1
      end
    end
    return out
  end
  -- (13 follows a fold and keeps its own line as well, see above)
  eq(hidden_rows(), { 9, 10 }, "18 stands below a fence")
  vim.cmd("silent undo")

  -- two windows: the labels fit the narrower one
  learn.refresh(buf)
  vim.cmd("silent 40vsplit")
  vim.wo.wrap = true
  local narrow = math.min(vim.api.nvim_win_get_width(0), vim.api.nvim_win_get_width(win))
  ok(vim.api.nvim_win_get_width(0) ~= vim.api.nvim_win_get_width(win))
  vim.api.nvim_set_current_win(win)
  learn.refresh(buf)
  for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, links.ns, 0, -1, { details = true })) do
    for _, text in ipairs(flat(m[4].virt_lines or {})) do
      ok(vim.fn.strdisplaywidth(text) <= narrow, "cut off in the narrow window: " .. text)
    end
  end
  vim.cmd("silent only")
  at(1)

  -- a long line is read in one pass
  local t0 = vim.uv.hrtime()
  eq(#mdlinks.inline("[a" .. ("](x)"):rep(20000)), 1)
  ok((vim.uv.hrtime() - t0) / 1e9 < 5, "quadratic: " .. (vim.uv.hrtime() - t0) / 1e9 .. " s")

  -- ── nothing was changed, and `off` gives everything back ──
  eq(table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n") .. "\n", original)
  eq(H.read(file), original)
  eq(vim.wo[win].conceallevel, 2)
  learn.detach(buf)
  eq(vim.wo[win].conceallevel, 0)
  eq(vim.api.nvim_buf_get_extmarks(buf, links.ns, 0, -1, {}), {})
  has(table.concat(screen(), "\n"), "Literatur")

  vim.cmd("silent bwipeout!")
  vim.o.columns, vim.o.lines = columns, height
  vault.set_root(nil)
end
