---@module 'tasks_nvim.ui.vault_cmd'
---@brief The handlers behind `:TasksVault` -- open, copy, paste and search the Backlog (or another part) of an area.
---@description
--- `:TasksVault <verb> [<area>] [<part>]`. The verb says what happens, the area (a folder of the vault; the
--- area of the current buffer when left out; a picker when that finds none) and the part (`backlog`,
--- `features`, `tasks`, `roadmap`, `all`; default `backlog`) say where.
---
---   open       the index of the part in a buffer (`Backlog/README.md`), else its folder in the explorer
---   clipboard  the path of the folder to the + register   (--rel: relative to the current file, --file: the index file)
---   paste      the same path at the cursor
---   link       a Markdown link to the part at the cursor, relative to the current file
---   find|grep  a pickers.nvim picker rooted at the folder (files by name, content)
---   tree       the folder in the file explorer
---   cdx        a ready prompt for Claude Code naming the folder to the + register
---   new        a dated note in Backlog/FEATURES|TASKS (`new feature|task <title...> [--area=]`)
---   create     a vault folder (and areas): says first what happens and what is left to you; used for this session
---   status     the vault in use
---
--- With no vault every verb but `create` says the same thing once and does nothing else (a stray word on the
--- command line included: the missing vault is what is reported).
---
--- Not its job: the paths and the writes (`tasks_nvim.vault_ops`), the grammar (`ui/vault_routes`).

local notify = require("lib.nvim.notify").create("[tasks vault]")

local fsio = require("tasks_nvim.fsio")
local ops = require("tasks_nvim.vault_ops")
local vault = require("tasks_nvim.vault")

local M = {}

---The one message every verb gives when no vault is set up.
M.NO_VAULT =
  "No task vault yet: create one with :TasksVault create <dir> (or set `vault` in tasks.nvim's setup(), or $TASKS_VAULT)"

---Seam for the clipboard (`nil`: lib.nvim's `cross.copy_to_clipboard`); specs replace it.
---@type (fun(text: string): boolean)|nil
M.copy = nil

---Seam for the area picker (`nil`: `vim.ui.select`); specs replace it.
---@type (fun(items: string[], opts: table, cb: fun(choice: string|nil)))|nil
M.select = nil

---@param text string
---@return boolean
local function copy(text)
  if M.copy then
    return M.copy(text)
  end
  return require("lib.nvim.cross.copy_to_clipboard")(text) and true or false
end

---The vault root, or the one "no vault" notice.
---@return string|nil root
local function vault_root()
  local root, err = vault.root()
  if root then
    return root
  end
  err = tostring(err or "")
  if err:find("vault not found", 1, true) then
    notify.warn(M.NO_VAULT)
  else
    -- a vault is named but the folder is gone
    notify.warn(err .. " -- :TasksVault create <dir> makes it")
  end
  return nil
end

---Report words after the arguments a verb does not take (the command line splits at spaces).
---@param ctx table
---@return boolean ok
local function no_stray_words(ctx)
  if ctx.rest and #ctx.rest > 0 then
    notify.error("unexpected argument: " .. table.concat(ctx.rest, " "))
    return false
  end
  return true
end

---Whether `word` is the name of an area, in any case (no prefix: `tasks` is a part although `tasks.nvim` is an
---area it starts).
---@param names string[]
---@param word string
---@return boolean
local function is_area_name(names, word)
  local low = word:lower()
  for _, name in ipairs(names) do
    if name:lower() == low then
      return true
    end
  end
  return false
end

---Which area and part the typed words mean. `:TasksVault open features` is the part of the area of the
---buffer, `:TasksVault open lib features` area and part. A single word that is a part and also the name of an
---area (`all` and the area `ALL`) means the area; the part is still there as the second word.
---@param root string
---@param first string|nil
---@param second string|nil
---@return string|nil area   nil: not given (ask the buffer, then the user)
---@return string|nil part
---@return string|nil err
local function split_words(root, first, second)
  local names = vault.area_names(root)
  if first and ops.is_part(first) and second == nil and not is_area_name(names, first) then
    return nil, first, nil
  end
  local area
  if first then
    local match, many = ops.match_area(names, first)
    if not match then
      if many then
        return nil, nil, ("'%s' fits several areas: %s"):format(first, table.concat(many, ", "))
      end
      return nil, nil, vault.not_an_area_message(first, names)
    end
    area = match
  end
  if second and not ops.is_part(second) then
    return nil,
      nil,
      ("unknown part '%s' (expected %s)"):format(second, table.concat(ops.PART_NAMES, "|"))
  end
  return area, second, nil
end

---Where a verb was typed. The area picker stays open while another window is visited, so what a verb writes, and
---what `--rel` is relative to, is this place and not the window that is current when the answer comes.
---@class Tasks.VaultCmd.Asked
---@field win integer
---@field buf integer
---@field name string               the file of the buffer, "" for none
---@field cursor integer[]|nil      (1,0)-based; nil: the line was replaced or deleted since, or the buffer is gone or was read again

---@return Tasks.VaultCmd.Asked
local function asked_here()
  local buf = vim.api.nvim_get_current_buf()
  return {
    win = vim.api.nvim_get_current_win(),
    buf = buf,
    name = vim.api.nvim_buf_get_name(buf),
    cursor = vim.api.nvim_win_get_cursor(0),
  }
end

local asked_ns = vim.api.nvim_create_namespace("tasks_nvim.vault_cmd.asked")

---Hold the line of `asked` while a question is open. The returned function lets go of it and brings `asked.cursor`
---up to date: the line may have moved or been typed in, but not have been replaced, and not have been read again.
---(A copy of `lib.nvim.buffer.hold`, for a place only; that one replaces it as soon as lib's ci-verified has it.)
---@param asked Tasks.VaultCmd.Asked
---@return fun()
local function hold_line(asked)
  local buf, row, col = asked.buf, asked.cursor[1] - 1, asked.cursor[2]
  local length = #(vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or "")
  local place = vim.api.nvim_buf_set_extmark(buf, asked_ns, row, math.min(col, length), {})
  -- A mark without length is not removed with the text around it, so a second one covers the line. An empty line has
  -- no text to cover: 0.12 removes a mark over its line break only with the line, 0.11 one over nothing.
  local line_end = { row, length }
  if length == 0 and vim.fn.has("nvim-0.12") == 1 then
    line_end = { row + 1, 0 }
  end
  local line = vim.api.nvim_buf_set_extmark(buf, asked_ns, row, 0, {
    end_row = line_end[1],
    end_col = line_end[2],
    right_gravity = false,
    end_right_gravity = true,
    invalidate = true,
    undo_restore = false,
  })
  -- Marks outlive a buffer that is read again (`:edit!`, `:checktime`), at places that mean nothing any more.
  local released, read_again = false, false
  local function on_reload()
    read_again = true
  end
  vim.api.nvim_buf_attach(buf, false, {
    on_reload = on_reload,
    on_detach = on_reload,
    on_lines = function()
      return released -- true detaches
    end,
  })
  return function()
    released, asked.cursor = true, nil
    if not vim.api.nvim_buf_is_loaded(buf) then
      return
    end
    local at = vim.api.nvim_buf_get_extmark_by_id(buf, asked_ns, place, {})
    local covered = vim.api.nvim_buf_get_extmark_by_id(buf, asked_ns, line, {})
    vim.api.nvim_buf_del_extmark(buf, asked_ns, place)
    vim.api.nvim_buf_del_extmark(buf, asked_ns, line)
    if not read_again and at[1] and covered[1] then
      asked.cursor = { at[1] + 1, at[2] }
    end
  end
end

---Settle area and part, asking the buffer and then a picker when the area was not typed.
---@param ctx table
---@param root string
---@param cb fun(area: string, part: string, dir: string, asked: Tasks.VaultCmd.Asked)
local function with_target(ctx, root, cb)
  local area, part, err = split_words(root, ctx.args.target, ctx.args.part)
  if err then
    notify.error(err)
    return
  end
  part = part or ops.DEFAULT_PART
  local asked = asked_here()
  local function go(chosen)
    local dir, derr = ops.part_dir(root, chosen, part)
    if not dir then
      notify.error(derr or "no such part")
      return
    end
    cb(chosen, part, dir, asked)
  end
  if area then
    return go(area)
  end
  area = ops.area_of_buffer(root)
  if area then
    return go(area)
  end
  local names = vault.area_names(root)
  if #names == 0 then
    notify.warn(("The vault has no area yet: :TasksVault create %s <area> makes one"):format(root))
    return
  end
  local let_go = hold_line(asked)
  local select = M.select or vim.ui.select
  select(names, { prompt = "Area> " }, function(choice)
    let_go()
    if choice then
      go(choice)
    end
  end)
end

---Settle the vault and the words of a verb that takes no free text: the vault first, so a missing vault is the
---one thing reported.
---@param ctx table
---@return string|nil root
local function prepare(ctx)
  local root = vault_root()
  if not root then
    return nil
  end
  if not no_stray_words(ctx) then
    return nil
  end
  return root
end

---The file or folder a path verb works on: the folder, or with `--file` the index file of the part.
---@param root string
---@param area string
---@param part string
---@param dir string
---@param ctx table
---@return string|nil path
local function subject(root, area, part, dir, ctx)
  if ctx.flags and ctx.flags.file then
    local entry = ops.part_entry(root, area, part)
    if not entry then
      notify.warn(("%s has no index file for %s"):format(area, part))
      return nil
    end
    return entry
  end
  if not fsio.is_dir(dir) then
    notify.warn(("%s has no %s folder yet (%s)"):format(area, part, dir))
    return nil
  end
  return dir
end

---The path as the verb writes it: absolute, or with `--rel` relative to the file the verb was typed in.
---@param path string
---@param ctx table
---@param asked Tasks.VaultCmd.Asked
---@return string
local function shown(path, ctx, asked)
  if ctx.flags and ctx.flags.rel then
    return ops.relative_to(asked.name, path)
  end
  return fsio.norm(path)
end

---@param path string
local function open_file(path)
  local ok, err = pcall(vim.cmd, "edit " .. vim.fn.fnameescape(path))
  if not ok then
    notify.error(("cannot open %s: %s"):format(path, tostring(err)))
  end
end

---Put `text` at the cursor of the place the verb was typed in, without taking the focus there. A buffer that cannot
---take it, or whose line is not the same any more, gets the clipboard instead.
---@param text string
---@param what string
---@param asked Tasks.VaultCmd.Asked
local function insert_at_cursor(text, what, asked)
  local buf, cursor = asked.buf, asked.cursor
  local function put()
    local view = vim.fn.winsaveview()
    local waiting_here = vim.api.nvim_get_current_win() == asked.win and view.lnum == cursor[1]
    vim.api.nvim_win_set_cursor(0, cursor)
    vim.api.nvim_put({ text }, "c", true, true)
    if not waiting_here then
      vim.fn.winrestview(view)
    end
  end
  local why = "This buffer cannot take text"
  if not cursor then
    why = "The line this was asked for has changed or is gone"
  elseif vim.bo[buf].modifiable and vim.bo[buf].buftype ~= "terminal" then
    local shows = vim.api.nvim_win_is_valid(asked.win)
      and vim.api.nvim_win_get_buf(asked.win) == buf
    local ok
    if shows then
      ok = pcall(vim.api.nvim_win_call, asked.win, put)
    else
      ok = pcall(vim.api.nvim_buf_call, buf, put)
    end
    if ok then
      return
    end
  end
  if copy(text) then
    notify.warn(("%s; %s is in the + register instead"):format(why, what))
  else
    notify.error(("%s and the clipboard is not available: %s"):format(why, text))
  end
end

-- ── verbs ────────────────────────────────────────────────────────────────────

---`:TasksVault open [<area>] [<part>]`
---@param ctx table
function M.open(ctx)
  local root = prepare(ctx)
  if not root then
    return
  end
  with_target(ctx, root, function(area, part, dir)
    local entry = ops.part_entry(root, area, part)
    if entry then
      return open_file(entry)
    end
    if not fsio.is_dir(dir) then
      notify.warn(("%s has no %s folder yet (%s)"):format(area, part, dir))
      return
    end
    require("tasks_nvim.ui.cmd").open_explorer(dir)
  end)
end

---`:TasksVault clipboard [<area>] [<part>] [--rel] [--file]`
---@param ctx table
function M.clipboard(ctx)
  local root = prepare(ctx)
  if not root then
    return
  end
  with_target(ctx, root, function(area, part, dir, asked)
    local path = subject(root, area, part, dir, ctx)
    if not path then
      return
    end
    local text = shown(path, ctx, asked)
    if copy(text) then
      notify.info("Copied " .. text)
    else
      notify.error("Could not write to the clipboard")
    end
  end)
end

---`:TasksVault paste [<area>] [<part>] [--rel] [--file]`
---@param ctx table
function M.paste(ctx)
  local root = prepare(ctx)
  if not root then
    return
  end
  with_target(ctx, root, function(area, part, dir, asked)
    local path = subject(root, area, part, dir, ctx)
    if not path then
      return
    end
    insert_at_cursor(shown(path, ctx, asked), "the path", asked)
  end)
end

---`:TasksVault link [<area>] [<part>]` -- `[lib.nvim backlog](../tasks-vault/lib.nvim/Backlog/README.md)`.
---@param ctx table
function M.link(ctx)
  local root = prepare(ctx)
  if not root then
    return
  end
  with_target(ctx, root, function(area, part, dir, asked)
    local path = ops.part_entry(root, area, part) or (fsio.is_dir(dir) and dir or nil)
    if not path then
      notify.warn(("%s has no %s folder yet (%s)"):format(area, part, dir))
      return
    end
    local target = ops.relative_to(asked.name, path)
    insert_at_cursor(ops.markdown_link(("%s %s"):format(area, part), target), "the link", asked)
  end)
end

---The shared body of `find` and `grep`.
---@param ctx table
---@param action "files"|"grep"
local function pick(ctx, action)
  local root = prepare(ctx)
  if not root then
    return
  end
  with_target(ctx, root, function(area, part, dir)
    if not fsio.is_dir(dir) then
      notify.warn(("%s has no %s folder yet (%s)"):format(area, part, dir))
      return
    end
    local command, engine = require("tasks_nvim.ui.cmd").pickers_backend()
    if not command then
      notify.warn("pickers.nvim is not available: opening the folder in the explorer instead")
      require("tasks_nvim.ui.cmd").open_explorer(dir)
      return
    end
    command.dispatch(action, {
      roots = { dir },
      prompt = ("%s/%s> "):format(area, part),
    }, engine)
  end)
end

---`:TasksVault find [<area>] [<part>]`
---@param ctx table
function M.find(ctx)
  pick(ctx, "files")
end

---`:TasksVault grep [<area>] [<part>]`
---@param ctx table
function M.grep(ctx)
  pick(ctx, "grep")
end

---`:TasksVault tree [<area>] [<part>]`
---@param ctx table
function M.tree(ctx)
  local root = prepare(ctx)
  if not root then
    return
  end
  with_target(ctx, root, function(area, part, dir)
    if not fsio.is_dir(dir) then
      notify.warn(("%s has no %s folder yet (%s)"):format(area, part, dir))
      return
    end
    require("tasks_nvim.ui.cmd").open_explorer(dir)
  end)
end

---The prompt `cdx` copies.
---@param area string
---@param part string
---@param path string
---@return string
function M.cdx_prompt(area, part, path)
  return ("Read %s (the %s of %s) and continue the work listed there; summarise what is open before you change anything."):format(
    path,
    part,
    area
  )
end

---`:TasksVault cdx [<area>] [<part>] [--rel]`
---@param ctx table
function M.cdx(ctx)
  local root = prepare(ctx)
  if not root then
    return
  end
  with_target(ctx, root, function(area, part, dir, asked)
    local path = subject(root, area, part, dir, ctx)
    if not path then
      return
    end
    local text = M.cdx_prompt(area, part, shown(path, ctx, asked))
    if copy(text) then
      notify.info("Copied a prompt for " .. area .. " " .. part)
    else
      notify.error("Could not write to the clipboard")
    end
  end)
end

---`:TasksVault new feature|task <title...> [--area=<area>]`
---@param ctx table
function M.new(ctx)
  local root = vault_root()
  if not root then
    return
  end
  local title = vim.trim(table.concat(ctx.rest or {}, " "))
  title = title:match('^"(.*)"$') or title
  if title == "" then
    notify.error(
      "a note needs a title: :TasksVault new " .. tostring(ctx.args.kind) .. " <title...>"
    )
    return
  end
  local given = ctx.flags and ctx.flags.area
  local function make(area)
    local res, err = ops.new_note(root, area, ctx.args.kind, title)
    if not res then
      notify.error(tostring(err))
      return
    end
    notify.info(("Created %s/Backlog/%s/%s"):format(area, res.bucket, res.file))
    open_file(res.path)
  end
  if given then
    local match, many = ops.match_area(vault.area_names(root), given)
    if not match then
      notify.error(
        many and ("'%s' fits several areas: %s"):format(given, table.concat(many, ", "))
          or vault.not_an_area_message(given, vault.area_names(root))
      )
      return
    end
    return make(match)
  end
  local area = ops.area_of_buffer(root)
  if area then
    return make(area)
  end
  local names = vault.area_names(root)
  if #names == 0 then
    notify.warn(("The vault has no area yet: :TasksVault create %s <area>"):format(root))
    return
  end
  local select = M.select or vim.ui.select
  select(names, { prompt = "Area> " }, function(choice)
    if choice then
      make(choice)
    end
  end)
end

---The setup line that keeps a vault.
---@param root string
---@return string
function M.setup_line(root)
  return ("vault = %q,"):format(root)
end

---What `create` is about to do and what is left to the user, in the order it happens. The last step is the one
---that is easy to forget and has no effect until it is done, so it is the one that is marked.
---@param root string
---@param areas string[]
---@return string
function M.create_plan(root, areas)
  return table.concat({
    "Create a task vault",
    "",
    "  1. Folder (name and location):",
    "       " .. root,
    "       (a README.md and a tasks-vault.json are added when there are none)",
    "  2. Areas to make:  "
      .. (
        #areas > 0 and table.concat(areas, ", ")
        or "none yet (name them: :TasksVault create <dir> <area>...)"
      ),
    "  3. In use for this session at once.",
    "",
    "  >>> 4. REQUIRED, and done by you afterwards <<<",
    "       Write the path into the setup of tasks.nvim:",
    "           " .. M.setup_line(root),
    "       (or set $TASKS_VAULT). Without this step nvim will NOT find",
    "       the vault again after a restart.",
  }, "\n")
end

---The message after the vault was made: the same required step, once more and impossible to miss.
---@param res { root: string, existed: boolean, created: string[] }
---@param copied? boolean  false when the line could not be put in the register (nil counts as copied)
---@return string
function M.created_message(res, copied)
  return table.concat({
    (res.existed and "Using the existing folder " or "Created the vault ") .. res.root,
    #res.created > 0 and ("made: " .. table.concat(res.created, ", ")) or "nothing new to make",
    "",
    "!! ONE STEP IS LEFT, AND IT IS YOURS !!",
    "Without it nvim does not find this vault after a restart:",
    "  add   " .. M.setup_line(res.root),
    "  to the setup (opts) of tasks.nvim, or set $TASKS_VAULT.",
    (
      copied == false and "The + register could not be written, copy the line yourself."
      or "The line is in the + register."
    ) .. " Until then the vault is in use for this session only.",
  }, "\n")
end

---`:TasksVault create [<dir>] [<area>...] [--force] [--yes]`
---
---Says first what will happen and what is left to the user (confirmation; `--yes` skips it), makes the vault
---folder and the areas, and uses it for this session. What survives the session is the `vault` option of
---`setup()` (or `$TASKS_VAULT`): the plan names that step before and the result names it again.
---@param ctx table
function M.create(ctx)
  local current = vault.root()
  local force = ctx.flags and ctx.flags.force
  -- The folder in use, named again, is the way to add an area to it: nothing else is made or switched.
  local adds_to_current = false
  if current and ctx.args and ctx.args.dir then
    local named = ops.check_vault_target(ctx.args.dir, {})
    adds_to_current = named ~= nil and fsio.norm(named) == fsio.norm(current)
  end
  -- Another vault is in use: the plan question below says so and asks. With `--yes` (no question) or with nobody to ask,
  -- `--force` stays the only way, as it was.
  local switching = current ~= nil and not force and not adds_to_current
  local yes = ctx.flags and ctx.flags.yes
  if switching and (yes or #vim.api.nvim_list_uis() == 0) then
    notify.warn(
      ("A vault is in use already (%s). :TasksVault create --force <dir> makes and uses another one"):format(
        current
      )
    )
    return
  end
  local areas = {}
  for _, name in ipairs(ctx.rest or {}) do
    areas[#areas + 1] = name
  end
  local function make(root)
    local res, err = ops.create_vault(root, areas)
    if not res then
      notify.error(tostring(err))
      return
    end
    vault.configure({ vault = res.root })
    local copied = copy(M.setup_line(res.root))
    notify.warn(M.created_message(res, copied))
  end
  local function plan_and_make(dir)
    -- Checked before the question, so a folder or an area that is refused is not first offered.
    local root, target_err = ops.check_vault_target(dir, areas)
    if not root then
      notify.error(tostring(target_err))
      return
    end
    if ctx.flags and ctx.flags.yes then
      return make(dir)
    end
    local confirm = require("tasks_nvim.ui.confirm")
    local question = M.create_plan(root, areas)
    if switching then
      local note = "A vault is in use already (%s). This makes and uses another one for this session;"
        .. " the one in use stays what setup() or $TASKS_VAULT names.\n\n"
      question = note:format(current) .. question
    end
    confirm.yesno(
      question,
      switching and "make and use another vault" or "create it",
      function(accepted)
        if accepted then
          make(dir)
        end
      end
    )
  end
  local dir = ctx.args.dir
  if dir and dir ~= "" then
    return plan_and_make(dir)
  end
  vim.ui.input({
    prompt = "Vault folder (name and location): ",
    default = vim.fs.joinpath(vim.fn.expand("~"), "tasks-vault"),
    completion = "dir",
  }, function(input)
    if input and vim.trim(input) ~= "" then
      plan_and_make(vim.trim(input))
    end
  end)
end

---`:TasksVault` and `:TasksVault status`
---@param ctx table
function M.status(ctx)
  local root = prepare(ctx)
  if not root then
    return
  end
  local names = vault.area_names(root)
  local here = ops.area_of_buffer(root)
  local active = vault.active_name()
  local all = vault.vault_names()
  notify.info(
    ("Vault: %s%s%s\n%d area%s%s\n:TasksVault open|clipboard|paste|link|find|grep|tree|cdx|new <area> [backlog|features|tasks|roadmap|all]"):format(
      active and (active .. " = ") or "",
      root,
      #all > 1 and ("  (switch: " .. table.concat(all, ", ") .. ")") or "",
      #names,
      #names == 1 and "" or "s",
      here and (", this buffer: " .. here) or ""
    )
  )
end

---`:TasksVault switch <name>`: work on another named vault in this session.
---@param ctx table
---@return nil
function M.switch(ctx)
  local name = ctx.args and ctx.args.name
  if type(name) ~= "string" or name == "" then
    notify.warn(":TasksVault switch <name>  (" .. table.concat(vault.vault_names(), ", ") .. ")")
    return
  end
  local root, err = vault.switch(name)
  if not root then
    notify.warn(tostring(err))
    return
  end
  -- an open dashboard follows (closed and opened again on the new vault); `package.loaded` keeps this from
  -- loading the UI for a headless switch
  local dash = package.loaded["tasks_nvim.ui.dash"]
  local reopened = dash and dash.follow_vault(root) or 0
  -- the badges and the view of a tree follow too (only when a tree ever asked for them)
  local tree_counts = package.loaded["tasks_nvim.integrations.tree_counts"]
  if tree_counts then
    tree_counts.reload()
  end
  notify.info(
    ("Vault: %s = %s%s"):format(
      name,
      root,
      reopened > 0 and ("\n%d open dashboard(s) moved to it."):format(reopened) or ""
    )
  )
end

return M
