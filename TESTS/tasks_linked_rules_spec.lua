-- TESTS/tasks_linked_rules_spec.lua -- `vault_rules` with a folder that is a symbolic link: the working directory comes
-- resolved, the rule as it was written. The rule applies all the same, and never takes a folder from a private vault.

return function(H)
  local eq = H.eq
  local vault = require("tasks_nvim.vault")
  local config = require("tasks_nvim.config")

  local base = H.tmpdir()
  local dirs = { "data/work/project", "data/hidden/project", "v/open", "v/secret", "v/diary" }
  for _, dir in ipairs(dirs) do
    vim.fn.mkdir(base .. "/" .. dir, "p")
  end
  local work = base .. "/work-link"
  if not vim.uv.fs_symlink(base .. "/data/work", work, { dir = true, junction = true }) then
    print("n/a  no symbolic link or junction can be made here")
    return
  end
  local into_hidden = base .. "/hidden-link"
  assert(vim.uv.fs_symlink(base .. "/data/hidden", into_hidden, { dir = true, junction = true }))
  local diary = base .. "/diary-link"
  assert(vim.uv.fs_symlink(base .. "/v/diary", diary, { dir = true, junction = true }))

  local saved_env, cwd = vim.env.TASKS_VAULT, vim.fn.getcwd()
  vim.env.TASKS_VAULT = nil
  local vaults = { open = base .. "/v/open", secret = base .. "/v/secret", diary = diary }

  local fine, why = pcall(function()
    -- ── the way a person has it: cd over the link, then setup ──────────────────
    vim.cmd.cd(vim.fn.fnameescape(work .. "/project"))
    vault.configure(config.merge({
      vaults = vaults,
      vault = "open",
      vault_rules = { { match = work, vault = "secret" } },
    }))
    eq(vault.active_name(), "secret", "the rule of a linked folder applies")
    vim.cmd.cd(vim.fn.fnameescape(cwd))

    -- ── the first rule still wins, a linked one before a wider one too ─────────
    local here = base .. "/data/work/project"
    local rules = { { match = work, vault = "secret" }, { match = base, vault = "open" } }
    eq(vault.for_cwd(here, rules), "secret", "before a wider folder")
    eq(vault.for_cwd(base .. "/data", rules), "open", "beside the linked folder")
    eq(
      vault.for_cwd(work .. "/project", { { match = base .. "/data/work", vault = "secret" } }),
      "secret"
    )
    eq(vault.for_cwd(base .. "/data/workshop", { { match = work, vault = "secret" } }), nil)
    eq(vault.for_cwd(here, { { match = work, vault = "missing" } }), nil, "an unnamed vault")
    eq(vault.for_cwd(here, { { match = base .. "/gone", vault = "open" } }), nil, "no such folder")

    -- ── a link into the folder of a private vault does not open it up ──────────
    local hidden = base .. "/data/hidden/project"
    local over = {
      { match = into_hidden, vault = "open" },
      { match = base .. "/data/hidden", vault = "secret" },
    }
    eq(vault.for_cwd(hidden, over, { "secret" }), "secret", "the private vault keeps its folder")
    eq(vault.for_cwd(hidden, over, {}), "open", "without a private vault the first rule wins")
    over[2].vault = "diary"
    eq(vault.for_cwd(hidden, over, { "diary" }), "diary", "private by the real name of its folder")
    eq(vault.for_cwd(hidden, over, { "diary-link" }), "diary", "and by the name of the link")
    local merged = config.merge({
      vaults = vaults,
      vault = "open",
      vault_rules = over,
      new = { private_vaults = { "diary" } },
    })
    vault.configure(vim.tbl_extend("force", merged, { cwd = hidden }))
    eq(vault.active_name(), "diary", "setup hands the private names on")
  end)
  pcall(vim.cmd.cd, vim.fn.fnameescape(cwd))
  vim.env.TASKS_VAULT = saved_env
  vault.configure({ vaults = {}, vault = "" })
  config.merge({})
  if not fine then
    error(why, 0)
  end
end
