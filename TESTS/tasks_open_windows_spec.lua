---@diagnostic disable: duplicate-set-field, need-check-nil
-- TESTS/tasks_open_windows_spec.lua -- on Windows and WSL the address of the page
-- goes to a program as one argument, never through one that reads it as command text (cmd.exe, wslview). Nothing is
-- started: the platform, `vim.system` and `jobstart` are replaced.

---Run `fn` as on `os_name` ("windows"|"wsl"|"linux") and return the argv of what it started.
---@param os_name string
---@param fn fun()
---@return string[][]
local function started(os_name, fn)
  local seen = {}
  local real = {
    has = vim.fn.has,
    executable = vim.fn.executable,
    jobstart = vim.fn.jobstart,
    system = vim.system,
  }
  local names, saved = { "is_windows", "is_wsl", "is_macos" }, {}
  for _, name in ipairs(names) do
    saved[name] = package.loaded["lib.nvim.cross.platform." .. name]
    package.loaded["lib.nvim.cross.platform." .. name] = function()
      return name == "is_" .. os_name
    end
  end
  local flags =
    { win32 = os_name == "windows", wsl = os_name == "wsl", mac = false, macunix = false }
  vim.fn.has = function(feature)
    if flags[feature] ~= nil then
      return flags[feature] and 1 or 0
    end
    return real.has(feature)
  end
  vim.fn.executable = function()
    return 1
  end
  vim.fn.jobstart = function(argv)
    seen[#seen + 1] = argv
    return 1
  end
  vim.system = function(argv)
    seen[#seen + 1] = argv
    return { pid = 1 }
  end
  local ok, err = pcall(fn)
  vim.fn.has, vim.fn.executable, vim.fn.jobstart, vim.system =
    real.has, real.executable, real.jobstart, real.system
  for _, name in ipairs(names) do
    package.loaded["lib.nvim.cross.platform." .. name] = saved[name]
  end
  if not ok then
    error(err, 0)
  end
  return seen
end

return function(H)
  local app = require("tasks_nvim.open_app")
  local config = require("tasks_nvim.config")
  local before = vim.deepcopy(config.get())
  local web = H.tmpdir() .. "/tasks&web"
  vim.fn.mkdir(web, "p")
  vim.fn.writefile({ "" }, web .. "/tasks.html")
  local real_opener = app.opener
  app.opener = nil
  config.merge({ open = { web_dir = web } })
  local url = assert(app.web_url(web, nil))
  for _, os_name in ipairs({ "windows", "wsl", "linux" }) do
    local seen = started(os_name, function()
      H.eq(app.open_web_page(), true, os_name .. ": opened")
    end)
    H.eq(#seen, 1, os_name .. ": one program")
    -- lib.nvim names the program of Windows with its full path where it knows the folder, else by its bare name
    H.eq(
      seen[1][1]:match("[^/\\]*$"):lower(),
      os_name == "linux" and "xdg-open" or "rundll32.exe",
      os_name .. ": the program"
    )
    H.eq(seen[1][#seen[1]], url, os_name .. ": the address as one argument")
  end
  app.opener = real_opener
  config.merge(before)
end
