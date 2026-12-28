-- TESTS/tasks_path_verify_spec.lua -- `{check}` marks and `path <id> --verify`: the command comes from the note, runs
-- in bash, only exit 0 counts, nothing is ticked without --write, and neither a `{safety}` point nor the workstation
-- runs anything unasked.
-- @scans-data: the spec lists its fixture vault in the temp folder only

return function(H)
  local eq, ok, has, lacks = H.eq, H.ok, H.has, H.lacks
  local F = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/fixture.lua")
  local cli = require("tasks_nvim.cli")
  local verify = require("tasks_nvim.path_verify")
  local lern = require("tasks_nvim.lernbaum")
  local vault = require("tasks_nvim.vault")

  -- the command of a note
  eq(verify.command_of("Text\nPrüfung: `true`"), "true")
  eq(verify.command_of("**Check:** ``echo `date` ``"), "echo `date`")
  eq(verify.command_of("run `rm x` first"), nil, "only a marked line is a command")
  eq(verify.command_of(nil), nil)

  -- the mark survives a rewrite of its line
  local tree = lern.parse("## Lernpunkte\n\n- [ ] A {check} {#a}")
  ok(tree.nodes[1].check)
  lern.set_state(tree, "a", "learned")
  has(lern.render(tree), "{check}")

  -- an unset role on a work machine is unclear
  local function env(t)
    return function(k)
      return t[k]
    end
  end
  eq(verify.role(env({})), "private")
  eq(verify.role(env({ USERDOMAIN = "AzureAD" })), nil)
  eq(verify.role(env({ COMPUTERNAME = "TRI-123" })), nil)
  eq(verify.role(env({ NVIM_MACHINE_ROLE = "Workstation" })), "workstation")

  local root = F.vault(H)
  vault.set_root(root)
  local ID = "lib.nvim/shell"
  local file = root .. "/lib.nvim/ROADMAP/paths/shell.md"
  H.write(
    file,
    table.concat({
      "---",
      "title: Shell",
      "status: doing",
      "---",
      "",
      "## Lernpunkte",
      "",
      "- [ ] Passt {check} {#passt}",
      "  > Prüfung: `test -f marke`",
      "- [ ] Fehlt {check} {#offen}",
      "  > Prüfung: `false`",
      "- [ ] Netz {safety} {check} {#netz}",
      "  > Prüfung: `touch gefahr`",
      "- [ ] Ohne {check} {#ohne}",
      "",
    }, "\n")
  )
  local cwd = H.tmpdir()
  H.write(cwd .. "/marke", "")

  local saved = vim.env.NVIM_MACHINE_ROLE
  local function run(argv, role)
    vim.env.NVIM_MACHINE_ROLE = role or "default"
    local out, err = {}, {}
    vim.list_extend(argv, { "--vault=" .. root, "--today=" .. F.TODAY })
    local code = cli.run(argv, {
      out = function(t)
        out[#out + 1] = t
      end,
      err = function(t)
        err[#err + 1] = t
      end,
    })
    return code, table.concat(out, "\n"), table.concat(err, "\n")
  end
  local base = { "path", ID, "--verify", "--cwd=" .. cwd }
  local function args(...)
    return vim.list_extend(vim.deepcopy(base), { ... })
  end

  local before = H.read(file)
  local _out, out
  local code, err
  code, _out, err = run(args("--yes"), "workstation")
  eq(_out, "")
  eq(code, 2, "nothing runs on the workstation unasked")
  has(err, "--on-workstation")

  code, out = run(args("--dry-run"), "workstation")
  eq(code, 1, "a point without a command counts")
  has(out, "test -f marke")
  lacks(out, "passed")

  if not verify.bash() then
    print("n/a  no bash on this machine")
  else
    code, out = run(args())
    eq(code, 1, "without --yes nothing is run")
    has(out, "would-run")
    has(out, "add --yes")
    lacks(out, "passed")
    code, out = run(args("--yes"))
    eq(code, 1, "one command fails, one is missing")
    has(out, "passed\t" .. ID .. "#passt")
    has(out, "open\t" .. ID .. "#offen")
    has(out, "skipped\t" .. ID .. "#netz")
    has(out, "missing\t" .. ID .. "#ohne")
    eq(vim.fn.filereadable(cwd .. "/gefahr"), 0, "a {safety} command is never run")
    eq(H.read(file), before, "without --write nothing is ticked")

    code, out = run(args("--point=passt", "--write"))
    eq(code, 0)
    has(out, "ticked")
    local text = H.read(file)
    has(text, "- [x] Passt {check} {#passt}")
    has(text, "Nachweis " .. F.TODAY .. ": `test -f marke` Exit 0")
    has(text, "Prüfung: `test -f marke`")
    has(text, "- [ ] Fehlt")

    local limit = verify.TIMEOUT_MS
    verify.TIMEOUT_MS = 500
    local passed, why = verify.run(assert(verify.bash()), "sleep 5", cwd)
    verify.TIMEOUT_MS = limit
    eq(passed, false)
    has(why, "no end after")
  end

  -- the holes a review found: nothing below may run or lose a line
  local hard = root .. "/lib.nvim/ROADMAP/paths/hart.md"
  H.write(
    hard,
    table.concat({
      "---",
      "title: Hart",
      "status: doing",
      "---",
      "",
      "## Lernpunkte",
      "",
      "- [ ] Privat {machine=private} {check} {#privat}",
      "  > Prüfung: `touch a`",
      "- [ ] Viele {safety} {xp=1} {h=1} {done_h=1} {for=t4} {optional} {machine=private} {check} {#viele}",
      "  > Prüfung: `touch b`",
      "- [ ] Tippfehler {machine=privat} {check} {#tipp}",
      "  > Prüfung: `touch c`",
      "- [ ] Eltern {machine=privat} {#eltern}",
      "  - [ ] Kind {check} {#kind}",
      "    > Prüfung: `touch d`",
      "- [ ] Doppelt {safety} {xp=1} {xp=2} {check} {#doppelt}",
      "  > Prüfung: `touch e`",
      "",
    }, "\n")
  )
  if verify.bash() then
    local here = H.tmpdir()
    local hcode, hout = run(
      { "path", "lib.nvim/hart", "--verify", "--yes", "--on-workstation", "--cwd=" .. here },
      "murks"
    )
    eq(hcode, 0, hout)
    eq(vim.fn.filereadable(here .. "/a"), 0, "an unclear role runs nothing marked for one machine")
    run({ "path", "lib.nvim/hart", "--verify", "--yes", "--cwd=" .. here })
    eq(vim.fn.filereadable(here .. "/a"), 1)
    for _, name in ipairs({ "b", "c", "d", "e" }) do
      eq(vim.fn.filereadable(here .. "/" .. name), 0, "must not run: " .. name)
    end

    -- the command arrives in bash as it is written
    eq((verify.run(assert(verify.bash()), [[printf '%s' '\\' > bs]], here)), true)
    eq(H.read(here .. "/bs"), [[\\]])

    -- a timeout ends the whole tree
    local keep = verify.TIMEOUT_MS
    verify.TIMEOUT_MS = 500
    eq((verify.run(assert(verify.bash()), "sleep 3; touch late", here)), false)
    verify.TIMEOUT_MS = keep
    vim.wait(4000)
    eq(vim.fn.filereadable(here .. "/late"), 0, "the command goes on after its time limit")
  end

  -- a result written above the command line keeps it
  local exercise = require("tasks_nvim.exercise")
  local note =
    assert(exercise.with_result("**Aufgabe:** x\n**Ergebnis:**\nPrüfung: `true`", "gemacht"))
  has(note, "Prüfung: `true`")

  -- a mark written another way, or in the reason, still counts
  local odd = {
    "{Safety} {check}",
    "{SAFETY} {check}",
    "{safety } {check}",
    "{ safety } {check}",
    "{machine = workstation} {check}",
    "{Machine=workstation} {check}",
    "– Grund: x {safety} ! {check}",
  }
  local body = { "---", "title: Schief", "status: doing", "---", "", "## Lernpunkte", "" }
  for i, marks in ipairs(odd) do
    body[#body + 1] = ("- [ ] P%d %s"):format(i, marks)
    body[#body + 1] = ("  > Prüfung: `touch f%d`"):format(i)
  end
  H.write(root .. "/lib.nvim/ROADMAP/paths/schief.md", table.concat(body, "\n") .. "\n")
  if verify.bash() then
    local here = H.tmpdir()
    run({ "path", "lib.nvim/schief", "--verify", "--yes", "--cwd=" .. here })
    for i, marks in ipairs(odd) do
      eq(vim.fn.filereadable(here .. "/f" .. i), 0, "must not run: " .. marks)
    end
  end

  -- every way a command line is written keeps it out of the result, and only of the result
  for _, head in ipairs({ "**Prüfung**:", "*Check:*", "*Prüfung*:", "Prüfung:" }) do
    local line = head .. " `true`"
    local open = "**Aufgabe:** x\n**Nachweis:** y\n**Ergebnis:**\n" .. line
    eq(exercise.needs_result(open), true, "a command is no result: " .. head)
    has(assert(exercise.with_result(open, "gemacht")), line)
    eq(
      exercise.needs_result("**Aufgabe:** x\n**Nachweis:**\n" .. line),
      true,
      "a command below Nachweis is its content: " .. head
    )
  end
  eq(
    exercise.parse("**Aufgabe:** x\n**Ergebnis:**\nCheck: alles ging").ergebnis,
    "Check: alles ging",
    "without a code span it is a sentence of the result"
  )

  code, _out, err = run({ "path", ID, "--point=passt" })
  eq(_out, "")
  eq(code, 2)
  has(err, "--verify")
  vim.env.NVIM_MACHINE_ROLE = saved
end
