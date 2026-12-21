-- TESTS/sheets/check-sources-live.sheet.lua -- `tasks check --sources` against the real servers (task
-- tasks.nvim/live-sheet-tasks-check-sources-gegen-echte-server-ok-blocked, for the two acceptances
-- abnahme-check-sources-gegen-echte-webseiten-https-windows and live-abnahme-check-sources-unverified-versions-pin-
-- oberseite). A learning path in a temp folder holds one link per verdict: ok, blocked (a server that refuses curl),
-- dead, unverified (an SPA), kept (only a query added; a version in the path; another page of the section). Without
-- --write the file stays as it is; with --write only the column "Geprüft" changes; with --fix --allow-version-pin the
-- two pinned links are rewritten.
-- Real servers change: when a link no longer gives its verdict, replace the link, do not loosen the check.
-- Runs only with `testing sheets run --live --sheet tasks.check-sources-live`.

local SETUP = [==[
  _G.dir = vim.fs.normalize(vim.fn.tempname()) .. "-sources"
  vim.fn.mkdir(_G.dir, "p")
  _G.doc = _G.dir .. "/pfad.md"
  local links = {
    { "ok", "https://www.lua.org/manual/5.1/" },
    { "rfc", "https://www.rfc-editor.org/rfc/rfc9110.html" },
    { "blocked", "https://stackoverflow.com/questions/1" },
    { "dead", "https://phoenixnap.com/kb/tee-command-linux" },
    { "spa", "https://help.sap.com/docs/NOT_A_PRODUCT_XYZ" },
    { "query", "https://learn.microsoft.com/en-us/aspnet/core/" },
    { "version", "https://modelcontextprotocol.io" },
    { "sideways", "https://www.etsi.org/technologies/multi-access-edge-computing" },
  }
  local rows = {
    "# Pfad", "", "## Quellen", "",
    "| Quelle | Typ | Worauf achten | Zugang | Geprüft |",
    "| --- | --- | --- | --- | --- |",
  }
  for _, l in ipairs(links) do
    rows[#rows + 1] = ("| [%s](%s) | Doku | x | frei | ungeprüft |"):format(l[1], l[2])
  end
  rows[#rows + 1] = ""
  _G.before = table.concat(rows, "\n")
  local f = assert(io.open(_G.doc, "wb"))
  f:write(_G.before)
  f:close()
  function _G.read()
    local h = assert(io.open(_G.doc, "rb"))
    local t = h:read("*a")
    h:close()
    return t
  end
  -- the CLI as a shell runs it, in this editor
  function _G.cli(argv)
    local out = {}
    local io_ = { out = function(s) out[#out + 1] = s end, err = function(s) out[#out + 1] = s end }
    return require("tasks_nvim.cli").run(argv, io_), table.concat(out)
  end
  -- the line of the report for a link: "<state>\t<file>:<line>\t..."
  function _G.line_of(state, url)
    for line in (_G.out .. "\n"):gmatch("([^\n]*)\n") do
      if line:find("^" .. state .. "\t") and line:find(url, 1, true) then
        return line
      end
    end
    return nil
  end
  -- the report in one line, for a failure (the sheet shows the first line of an error)
  function _G.shown()
    return (_G.out:gsub("[^\t\n]*pfad%.md:", "line "):gsub("\n", " | "))
  end
  -- every line without its last cell (the column "Geprüft")
  function _G.without_checked(text)
    return (text:gsub("[^|\n]*|%s*\n", "\n"):gsub("[^|\n]*|%s*$", ""))
  end
]==]

return {
  id = "tasks.check-sources-live",
  title = "tasks check --sources against the real servers: ok, blocked, dead, unverified, kept, --write, --allow-version-pin",
  task = "tasks.nvim/live-sheet-tasks-check-sources-gegen-echte-server-ok-blocked",
  engine = "rpc",
  live = {
    env = {},
    hosts = {
      "www.lua.org",
      "www.rfc-editor.org",
      "stackoverflow.com",
      "phoenixnap.com",
      "help.sap.com",
      "learn.microsoft.com",
      "modelcontextprotocol.io",
      "www.etsi.org",
    },
    cost = "nothing: about 20 GET and HEAD requests to public documentation pages",
  },
  steps = {
    { lua = SETUP, note = "a learning path with one link per verdict" },
    {
      lua = [[local from = (vim.uv or vim.loop).hrtime()
        _G.code, _G.out = _G.cli({ "check", "--sources", _G.doc })
        _G.ms = ((vim.uv or vim.loop).hrtime() - from) / 1e6]],
      timeout = 90000,
      note = "check --sources, no --write",
    },
    {
      measure = "_G.ms",
      name = "check --sources over the eight links",
      unit = "ms",
      max = 60000,
      note = "the run of the sheet stays below a minute",
    },
    { expect = [[_G.read() == _G.before]], note = "the file is as it was" },
    {
      expect = [[(_G.out:find("sources: 8 link(s) in 1 file(s): ", 1, true) and not _G.out:find("lua.org", 1, true) and not _G.out:find("rfc-editor.org", 1, true)) or error(_G.shown())]],
      note = "all eight asked; lua.org and rfc-editor.org ok (only the others get a line)",
    },
    {
      expect = [[_G.line_of("blocked", "stackoverflow.com") ~= nil or error(_G.shown())]],
      note = "blocked: a server that refuses curl",
    },
    {
      expect = [[_G.line_of("dead", "phoenixnap.com") ~= nil or error(_G.shown())]],
      note = "dead: the old phoenixnap link",
    },
    {
      expect = [[(_G.line_of("unverified", "help.sap.com") or ""):find("(SPA: check in the browser)", 1, true) ~= nil or error(_G.shown())]],
      note = "unverified: the SPA",
    },
    { expect = [[_G.code == 1]], note = "a dead link is an error" },
    {
      lua = [[_G.code, _G.out = _G.cli({ "check", "--sources", _G.doc, "--fix" })]],
      timeout = 90000,
      note = "--fix: what it would rewrite and what it keeps",
    },
    {
      expect = [[(_G.line_of("kept", "learn.microsoft.com") or ""):find("only a query was added", 1, true) ~= nil or error(_G.shown())]],
      note = "kept: only a query was added",
    },
    {
      expect = [[(_G.line_of("kept", "modelcontextprotocol.io") or ""):find("version or date", 1, true) ~= nil or error(_G.shown())]],
      note = "kept: the target path carries a version or date",
    },
    {
      expect = [[(_G.line_of("kept", "www.etsi.org") or ""):find("another page of the section", 1, true) ~= nil or error(_G.shown())]],
      note = "kept: the sideways case (another page of the section)",
    },
    { expect = [[_G.read() == _G.before]], note = "nothing kept was written" },
    {
      lua = [[_G.code, _G.out = _G.cli({ "check", "--sources", _G.doc, "--write" })]],
      timeout = 90000,
      note = "--write",
    },
    {
      expect = [[_G.without_checked(_G.read()) == _G.without_checked(_G.before)]],
      note = "only the column Geprüft changed",
    },
    {
      expect = [[_G.read():find("| erreichbar " .. os.date("%Y-%m-%d") .. " |", 1, true) ~= nil]],
      note = "it carries the state and today's date",
    },
    {
      expect = [[_G.read():find("tot (404) " .. os.date("%Y-%m-%d"), 1, true) ~= nil]],
      note = "the dead one too",
    },
    {
      lua = [[_G.code, _G.out = _G.cli({ "check", "--sources", _G.doc, "--fix", "--allow-version-pin" })]],
      timeout = 90000,
      note = "--fix --allow-version-pin",
    },
    {
      expect = [[_G.read():find("learn.microsoft.com/en-us/aspnet/core/?view=", 1, true) ~= nil]],
      note = "the query is written",
    },
    {
      expect = [[_G.read():find("modelcontextprotocol.io/docs/", 1, true) ~= nil]],
      note = "the versioned path is written",
    },
    {
      expect = [[_G.read():find("(https://www.etsi.org/technologies/multi-access-edge-computing)", 1, true) ~= nil]],
      note = "the sideways one is not",
    },
  },
}
