local M = {}

local uv = vim.uv or vim.loop
local active_downloads = {}

-- Model repository revision. Pin this to an immutable commit SHA and populate
-- `sha256` digests on each model entry when updating models.
local MODEL_REVISION = 'main'
local MODEL_BASE_URL = 'https://huggingface.co/ggerganov/whisper.cpp/resolve/' .. MODEL_REVISION .. '/'

local MODEL_ORDER = { 'tiny.en', 'base.en', 'small.en', 'medium.en', 'large-v1', 'large-v2', 'large-v3' }

local MODELS = {
  ['tiny.en'] = {
    url = MODEL_BASE_URL .. 'ggml-tiny.en.bin',
    size = 77 * 1024 * 1024, -- 77 MB
    filename = 'ggml-tiny.en.bin',
    sha256 = nil,
  },
  ['base.en'] = {
    url = MODEL_BASE_URL .. 'ggml-base.en.bin',
    size = 148 * 1024 * 1024, -- 148 MB
    filename = 'ggml-base.en.bin',
    sha256 = nil,
  },
  ['small.en'] = {
    url = MODEL_BASE_URL .. 'ggml-small.en.bin',
    size = 488 * 1024 * 1024, -- 488 MB
    filename = 'ggml-small.en.bin',
    sha256 = nil,
  },
  ['medium.en'] = {
    url = MODEL_BASE_URL .. 'ggml-medium.en.bin',
    size = 1500 * 1024 * 1024, -- 1.5 GB
    filename = 'ggml-medium.en.bin',
    sha256 = nil,
  },
  ['large-v1'] = {
    url = MODEL_BASE_URL .. 'ggml-large-v1.bin',
    size = 3100 * 1024 * 1024, -- 3.1 GB
    filename = 'ggml-large-v1.bin',
    sha256 = nil,
  },
  ['large-v2'] = {
    url = MODEL_BASE_URL .. 'ggml-large-v2.bin',
    size = 3100 * 1024 * 1024, -- 3.1 GB
    filename = 'ggml-large-v2.bin',
    sha256 = nil,
  },
  ['large-v3'] = {
    url = MODEL_BASE_URL .. 'ggml-large-v3.bin',
    size = 3100 * 1024 * 1024, -- 3.1 GB
    filename = 'ggml-large-v3.bin',
    sha256 = nil,
  },
}

M.get_model_dir = function()
  local data_path = vim.fn.stdpath('data')
  return data_path .. '/whisper/models'
end

M.ensure_model_dir = function()
  local dir = M.get_model_dir()
  vim.fn.mkdir(dir, 'p')
  return dir
end

M.get_model_path = function(model_name)
  local model_info = MODELS[model_name]
  if not model_info then
    return nil, 'Unknown model: ' .. tostring(model_name)
  end
  local dir = M.get_model_dir()
  return dir .. '/' .. model_info.filename
end

M.model_exists = function(model_name)
  local model_info = MODELS[model_name]
  if not model_info then
    return false
  end
  local path = M.get_model_path(model_name)
  if not path then
    return false
  end
  local stat = uv.fs_stat(path)
  if not stat or stat.type ~= 'file' or not stat.size or stat.size <= 0 then
    return false
  end
  -- Allow a small tolerance since listed sizes are approximate MiB values
  return stat.size >= math.floor(model_info.size * 0.9)
end

M.get_available_models = function()
  local list = {}
  for _, name in ipairs(MODEL_ORDER) do
    table.insert(list, name)
  end
  return list
end

M.get_model_info = function(model_name)
  return MODELS[model_name]
end

local function get_sha256_cmd(path)
  if vim.fn.executable('sha256sum') == 1 then
    return 'sha256sum', { path }
  elseif vim.fn.executable('shasum') == 1 then
    return 'shasum', { '-a', '256', path }
  elseif vim.fn.executable('openssl') == 1 then
    return 'openssl', { 'dgst', '-sha256', '-r', path }
  else
    return nil, 'SHA-256 tool not found (need sha256sum, shasum, or openssl)'
  end
end

local function parse_sha256_output(output)
  if type(output) ~= 'string' then
    return nil, 'Unexpected SHA-256 output format'
  end
  local hash = output:match('(%x+)')
  if not hash or #hash ~= 64 then
    return nil, 'Unexpected SHA-256 output format'
  end
  return hash:lower()
end

M.compute_sha256 = function(path)
  if not path or vim.fn.filereadable(path) ~= 1 then
    return nil, 'File not readable'
  end

  local bin, args_or_err = get_sha256_cmd(path)
  if not bin then
    return nil, args_or_err
  end

  local cmd = { bin }
  for _, arg in ipairs(args_or_err) do
    table.insert(cmd, arg)
  end

  local ok, output = pcall(vim.fn.system, cmd)
  if not ok or vim.v.shell_error ~= 0 or type(output) ~= 'string' then
    return nil, 'Failed to compute SHA-256 checksum'
  end

  return parse_sha256_output(output)
end

M.compute_sha256_async = function(path, callback)
  local stat = path and uv.fs_stat(path) or nil
  if not stat or stat.type ~= 'file' then
    callback(nil, 'File not readable')
    return nil
  end

  local bin, args_or_err = get_sha256_cmd(path)
  if not bin then
    callback(nil, args_or_err)
    return nil
  end

  local stdout = uv.new_pipe(false)
  local stderr = uv.new_pipe(false)
  local stdout_chunks = {}
  local handle

  handle = uv.spawn(
    bin,
    {
      args = args_or_err,
      stdio = { nil, stdout, stderr },
    },
    vim.schedule_wrap(function(code, _signal)
      stdout:read_stop()
      stderr:read_stop()
      stdout:close()
      stderr:close()
      if handle then
        handle:close()
      end

      if code ~= 0 then
        callback(nil, 'Failed to compute SHA-256 checksum')
        return
      end

      local hash, parse_err = parse_sha256_output(table.concat(stdout_chunks))
      callback(hash, parse_err)
    end)
  )

  if not handle then
    stdout:close()
    stderr:close()
    callback(nil, 'Failed to spawn SHA-256 process')
    return nil
  end

  stdout:read_start(function(_err, data)
    if data then
      table.insert(stdout_chunks, data)
    end
  end)
  stderr:read_start(function(_err, _data) end)

  return handle
end

M.verify_sha256 = function(path, expected_sha256)
  if not expected_sha256 or expected_sha256 == '' then
    return true
  end

  local actual, err = M.compute_sha256(path)
  if not actual then
    return false, err
  end

  if actual ~= expected_sha256:lower() then
    return false,
      string.format('SHA-256 checksum mismatch (expected %s, got %s)', expected_sha256:lower(), actual)
  end

  return true
end

M.verify_sha256_async = function(path, expected_sha256, callback)
  if not expected_sha256 or expected_sha256 == '' then
    callback(true)
    return nil
  end

  return M.compute_sha256_async(path, function(actual, err)
    if not actual then
      callback(false, err)
      return
    end

    if actual ~= expected_sha256:lower() then
      callback(
        false,
        string.format('SHA-256 checksum mismatch (expected %s, got %s)', expected_sha256:lower(), actual)
      )
      return
    end

    callback(true)
  end)
end

M.is_downloading = function(model_name)
  if model_name then
    return active_downloads[model_name] == true
  end
  return next(active_downloads) ~= nil
end

local function validate_downloaded_file_meta(path, model_info)
  if not path or not model_info then
    return false, 'Invalid download path or model info'
  end

  local lstat = uv.fs_lstat(path)
  if not lstat or lstat.type ~= 'file' then
    return false, 'Downloaded file is not a regular file'
  end

  local min_size = math.floor(model_info.size * 0.9)
  if not lstat.size or lstat.size < min_size then
    return false,
      string.format('Downloaded model file is too small (%d bytes, expected at least %d)', lstat.size or 0, min_size)
  end

  return true
end

M.validate_downloaded_file = function(path, model_info)
  local meta_ok, meta_err = validate_downloaded_file_meta(path, model_info)
  if not meta_ok then
    return false, meta_err
  end

  if model_info.sha256 then
    local checksum_ok, checksum_err = M.verify_sha256(path, model_info.sha256)
    if not checksum_ok then
      return false, checksum_err
    end
  end

  return true
end

M.validate_downloaded_file_async = function(path, model_info, callback)
  local meta_ok, meta_err = validate_downloaded_file_meta(path, model_info)
  if not meta_ok then
    callback(false, meta_err)
    return nil
  end

  if model_info.sha256 then
    return M.verify_sha256_async(path, model_info.sha256, callback)
  end

  callback(true)
  return nil
end

M.download_model = function(model_name, on_progress, on_complete)
  local model_info = MODELS[model_name]
  if not model_info then
    if on_complete then
      on_complete(false, 'Unknown model: ' .. tostring(model_name))
    end
    return
  end

  if active_downloads[model_name] then
    if on_complete then
      on_complete(false, 'Download already in progress for model: ' .. model_name)
    end
    return
  end

  M.ensure_model_dir()
  local dest = M.get_model_path(model_name)
  local tmp_fd, tmp_dest = uv.fs_mkstemp(dest .. '.XXXXXX')
  if not tmp_fd or not tmp_dest then
    if on_complete then
      on_complete(false, 'Failed to create temporary download file')
    end
    return
  end
  pcall(uv.fs_fchmod, tmp_fd, tonumber('600', 8))
  uv.fs_close(tmp_fd)

  -- Show initial notification
  if on_progress then
    on_progress(0)
  end

  local stdout = uv.new_pipe(false)
  local stderr = uv.new_pipe(false)
  local stderr_chunks = {}
  local stderr_bytes = 0
  local max_stderr_bytes = 4096

  active_downloads[model_name] = true

  local handle
  handle = uv.spawn(
    'curl',
    {
      args = { '-fL', '--proto', '=https', '--proto-redir', '=https', '-o', tmp_dest, model_info.url },
      stdio = { nil, stdout, stderr },
    },
    vim.schedule_wrap(function(code, _signal)
      stdout:read_stop()
      stderr:read_stop()
      stdout:close()
      stderr:close()
      handle:close()

      if code == 0 then
        M.validate_downloaded_file_async(tmp_dest, model_info, function(valid_ok, valid_err)
          active_downloads[model_name] = nil
          if not valid_ok then
            vim.fn.delete(tmp_dest)
            if on_complete then
              on_complete(false, valid_err)
            end
            return
          end

          local renamed, rename_err = uv.fs_rename(tmp_dest, dest)
          if renamed then
            if on_complete then
              on_complete(true, 'Model downloaded successfully')
            end
          else
            vim.fn.delete(tmp_dest)
            if on_complete then
              on_complete(false, 'Failed to finalize downloaded model: ' .. tostring(rename_err))
            end
          end
        end)
      else
        active_downloads[model_name] = nil
        vim.fn.delete(tmp_dest)
        if on_complete then
          local detail = vim.trim(table.concat(stderr_chunks))
          local msg = 'Download failed with code: ' .. code
          if detail ~= '' then
            msg = msg .. ' (' .. detail .. ')'
          end
          on_complete(false, msg)
        end
      end
    end)
  )

  if not handle then
    active_downloads[model_name] = nil
    stdout:close()
    stderr:close()
    vim.fn.delete(tmp_dest)
    if on_complete then
      on_complete(false, 'Failed to start download process')
    end
    return
  end

  stdout:read_start(function(err, data) end)
  stderr:read_start(function(_err, data)
    if data and stderr_bytes < max_stderr_bytes then
      local remaining = max_stderr_bytes - stderr_bytes
      if #data > remaining then
        data = data:sub(1, remaining)
      end
      table.insert(stderr_chunks, data)
      stderr_bytes = stderr_bytes + #data
    end
  end)

  return handle
end

return M
