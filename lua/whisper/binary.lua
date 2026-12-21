local M = {}

M.find_binary = function(config)
  -- Priority 1: User-configured path
  if config.binary_path and vim.fn.executable(config.binary_path) == 1 then
    return config.binary_path
  end

  -- Priority 2: Standard locations
  local paths = {
    '/opt/homebrew/bin/whisper-stream', -- macOS ARM
    '/usr/local/bin/whisper-stream', -- macOS Intel, Linux brew
    '/usr/bin/whisper-stream', -- Linux package
  }

  for _, path in ipairs(paths) do
    if vim.fn.executable(path) == 1 then
      return path
    end
  end

  -- Priority 3: System PATH
  if vim.fn.executable('whisper-stream') == 1 then
    return 'whisper-stream'
  end

  return nil, 'whisper-stream binary not found'
end

local VALIDATE_TIMEOUT_MS = 5000

M.validate_binary = function(binary_path)
  if not binary_path or binary_path == '' then
    return false
  end
  -- Run with --help using an argument list to avoid shell quoting/injection issues
  if vim.system then
    local ok, obj = pcall(function()
      return vim.system({ binary_path, '--help' }, { timeout = VALIDATE_TIMEOUT_MS, text = true }):wait()
    end)
    if not ok or type(obj) ~= 'table' then
      return false
    end
    local output = (obj.stdout or '') .. (obj.stderr or '')
    return output:match('[Uu]sage:') ~= nil
  end
  local ok, result = pcall(vim.fn.system, { binary_path, '--help' })
  if not ok or type(result) ~= 'string' then
    return false
  end
  return result:match('[Uu]sage:') ~= nil
end

return M
