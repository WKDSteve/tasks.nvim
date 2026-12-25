---@module 'tasks_nvim.file_attributes'
---@brief The Windows attributes of a file (`GetFileAttributesW`), which libuv does not hand out.
---@description
--- `fsio.online_only` needs them: the placeholder of a sync service looks like any other file to `fs_stat`, and reading
--- it would download it. Asking for the attributes does not open the file. Nil wherever they cannot be asked for:
--- another system, a host without the FFI (the web engine), a path that is not there.

local INVALID = 0xFFFFFFFF
local UTF8 = 65001

---@type table|false|nil  # false: this host cannot ask
local lib

---@return table|nil
local function load()
  if lib ~= nil then
    return lib or nil
  end
  lib = false
  if not require("lib.nvim.cross.platform.is_windows")() then
    return nil
  end
  local has, ffi = pcall(require, "ffi")
  if not has or type(ffi) ~= "table" then
    return nil
  end
  -- Declared under names of our own: another plugin may have declared the same functions with other types, and a
  -- second declaration raises.
  local declared = pcall(
    ffi.cdef,
    [[
      unsigned long __stdcall tasks_nvim_attributes(const uint16_t *path) __asm__("GetFileAttributesW");
      int __stdcall tasks_nvim_widen(unsigned int page, unsigned long flags, const char *text, int bytes,
                                     uint16_t *out, int room) __asm__("MultiByteToWideChar");
    ]]
  )
  local bound = declared
    and pcall(function()
      return ffi.C.tasks_nvim_attributes, ffi.C.tasks_nvim_widen
    end)
  if not bound then
    return nil
  end
  lib = ffi
  return lib
end

---@param path string
---@return integer|nil bits
return function(path)
  local ffi = load()
  if not ffi or path == "" then
    return nil
  end
  local native = path:gsub("/", "\\")
  -- beyond the old limit of 260 characters only the long form is understood
  if #native > 240 and native:match("^%a:\\") then
    native = "\\\\?\\" .. native
  end
  local room = #native + 1
  local wide = ffi.new("uint16_t[?]", room)
  local n = ffi.C.tasks_nvim_widen(UTF8, 0, native, #native, wide, room)
  if n <= 0 or n >= room then
    return nil
  end
  wide[n] = 0
  local bits = tonumber(ffi.C.tasks_nvim_attributes(wide))
  if bits == INVALID then
    return nil
  end
  return bits
end
