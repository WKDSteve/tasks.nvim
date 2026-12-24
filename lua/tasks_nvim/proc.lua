---@module 'tasks_nvim.proc'
---@brief The exit code of a finished process, also of one that was killed.
---@description
--- `vim.system` reports a process a signal ended (the OOM killer, `kill`) as `code = 0, signal = N`, with the output
--- up to that point: judged by `code` alone, half an answer counts as a whole one.

local M = {}

---`res.code`, or 128 + signal (what a shell says) for a process a signal ended.
---@param res vim.SystemCompleted
---@return integer
function M.code(res)
  local signal = res.signal or 0
  if res.code == 0 and signal ~= 0 then
    return 128 + signal
  end
  return res.code
end

return M
