---@module 'tasks_nvim.badges'
---@brief The standard badges of a learning path: bronze, silber, gold and siegel as SVG, put into its `assets/badges/`.
---@description
--- A level of a path (`## Level`, `tasks_nvim.lernlevel`) names a picture below `assets/badges/`. `add` writes the four
--- standard ones there through `mutate.attach`, so a plain path becomes its folder form and nothing that exists is
--- replaced. The rank is not told by the colour alone: bronze, silber and gold carry one, two and three stars, the seal
--- of a finished path a check mark. The background is transparent, for light and dark pages.
---
--- The drawings are part of this repository (its license); a file changed or replaced afterwards stays as it is.

local fsio = require("tasks_nvim.fsio")
local mutate = require("tasks_nvim.mutate")
local vault = require("tasks_nvim.vault")

local M = {}

---@class Tasks.Badge
---@field name string   # The file name without `.svg`.
---@field level string  # The level it is meant for, as `## Level` writes its threshold.

---The badges in the order of the levels.
---@type Tasks.Badge[]
M.LIST = {
  { name = "bronze", level = "25 %" },
  { name = "silber", level = "50 %" },
  { name = "gold", level = "75 %" },
  { name = "siegel", level = "Pfad fertig" },
}

local STAR = "M0 -8 L2.4 -2.6 L8 -2.5 L3.6 1.1 L5 7 L0 3.8 L-5 7 L-3.6 1.1 L-8 -2.5 L-2.4 -2.6 z"

---The colours of a medal (light, mid, dark, line) and where its stars stand.
local MEDALS = {
  bronze = { "#f3c79b", "#cd7f32", "#8a4f1d", "#5c3310", { { 50, 58 } } },
  silber = { "#ffffff", "#bcc3cc", "#7d8794", "#4b5563", { { 40, 58 }, { 60, 58 } } },
  gold = { "#fff3b0", "#f2b90f", "#b07d05", "#6f4e00", { { 50, 47 }, { 39, 65 }, { 61, 65 } } },
}

---@param name string
---@param body string
---@return string
local function svg(name, body)
  local title = name:sub(1, 1):upper() .. name:sub(2)
  return ('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100" width="96" height="96" role="img">\n<title>%s</title>\n%s\n</svg>\n'):format(
    title,
    body
  )
end

---The gradient of a badge; its id carries the name, so that several drawings may stand in one page.
---@param name string
---@param c string[]
---@return string
local function gradient(name, c)
  return ('<defs><linearGradient id="badge-%s" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="%s"/><stop offset=".5" stop-color="%s"/><stop offset="1" stop-color="%s"/></linearGradient></defs>'):format(
    name,
    c[1],
    c[2],
    c[3]
  )
end

---@param name string
---@return string
local function medal(name)
  local c = MEDALS[name]
  local out = {
    gradient(name, c),
    '<path d="M28 4 H45 L55 32 H41 z" fill="#2563eb"/><path d="M72 4 H55 L45 32 H59 z" fill="#1d4ed8"/>',
    ('<circle cx="50" cy="58" r="35" fill="url(#badge-%s)" stroke="%s" stroke-width="3"/>'):format(
      name,
      c[4]
    ),
    ('<circle cx="50" cy="58" r="27" fill="none" stroke="%s" stroke-width="1.5"/>'):format(c[4]),
  }
  for _, at in ipairs(c[5]) do
    out[#out + 1] = ('<path transform="translate(%d %d)" d="%s" fill="%s"/>'):format(
      at[1],
      at[2],
      STAR,
      c[4]
    )
  end
  return svg(name, table.concat(out, "\n"))
end

---@return string
local function seal()
  local points = {}
  for i = 0, 31 do
    local r = i % 2 == 0 and 46 or 39
    local a = math.pi * i / 16
    points[#points + 1] = ("%.1f,%.1f"):format(50 + r * math.sin(a), 50 - r * math.cos(a))
  end
  return svg(
    "siegel",
    table.concat({
      gradient("siegel", { "#6ee7b7", "#10b981", "#047857" }),
      ('<polygon points="%s" fill="url(#badge-siegel)" stroke="#064e3b" stroke-width="3" stroke-linejoin="round"/>'):format(
        table.concat(points, " ")
      ),
      '<circle cx="50" cy="50" r="29" fill="#ecfdf5" stroke="#064e3b" stroke-width="2"/>',
      '<path d="M36 51 L46 61 L65 39" fill="none" stroke="#047857" stroke-width="7" stroke-linecap="round" stroke-linejoin="round"/>',
    }, "\n")
  )
end

---The drawing of a badge of `M.LIST`.
---@param name string
---@return string
function M.svg(name)
  return name == "siegel" and seal() or medal(name)
end

---@class Tasks.BadgesResult
---@field id string
---@field path string          # The path file, in its folder form.
---@field added string[]       # `assets/badges/<name>.svg` written now.
---@field kept string[]        # Those that were there already.
---@field folderized boolean
---@field relinked? table      # See `mutate.folderize`.
---@field updated_err? string
---@field index? Tasks.IndexResult
---@field index_err? string

---Put the standard badges into `assets/badges/` of an open learning path. One that is there already is kept as it is;
---when all are, nothing is written.
---@param id string
---@param opts? { root?: string, today?: string, index?: boolean }
---@return Tasks.BadgesResult|nil result
---@return string|nil err
function M.add(id, opts)
  opts = opts or {}
  local root, rerr = vault.root(opts)
  if not root then
    return nil, rerr
  end
  local target, ferr = mutate.attach_target(id, root)
  if not target then
    return nil, ferr
  end
  if target.file_kind ~= "path" then
    return nil, id .. " is no learning path: only a path has levels with badges"
  end
  local res = { id = target.id, path = target.path, added = {}, kept = {}, folderized = false }
  local missing = {}
  for _, b in ipairs(M.LIST) do
    local rel = "assets/badges/" .. b.name .. ".svg"
    if target.folder and (vim.uv or vim.loop).fs_lstat(fsio.dirname(target.path) .. "/" .. rel) then
      res.kept[#res.kept + 1] = rel
    else
      missing[#missing + 1] = b.name
    end
  end
  local tmp = fsio.norm(vim.fn.tempname())
  local err
  for i, name in ipairs(missing) do
    local src = tmp .. "-" .. name .. ".svg"
    local wrote, werr = fsio.write_atomic(src, M.svg(name))
    local one
    if wrote then
      one, err = mutate.attach(id, src, {
        root = root,
        today = opts.today,
        name = name .. ".svg",
        kind = "badge",
        -- once, with the last file
        index = opts.index ~= false and i == #missing,
      })
    else
      err = "cannot write " .. src .. ": " .. tostring(werr)
    end
    pcall(fsio.remove, src)
    if not one then
      if #res.added > 0 then
        err = ("%s (written before: %s)"):format(tostring(err), table.concat(res.added, ", "))
      end
      return nil, err
    end
    res.path = one.path
    res.added[#res.added + 1] = one.rel
    res.folderized = res.folderized or one.folderized
    res.relinked = res.relinked or one.relinked
    res.updated_err = res.updated_err or one.updated_err
    res.index, res.index_err = one.index, one.index_err
  end
  return res, nil
end

return M
