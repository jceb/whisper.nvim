local M = {}

local registered_keymaps = {}

local function clear_registered_keymaps()
  for _, km in ipairs(registered_keymaps) do
    pcall(vim.keymap.del, km.mode, km.lhs)
  end
  registered_keymaps = {}
end

local function notify(config, message, level)
  if config and config.notifications then
    vim.notify(message, level)
  end
end

M.setup = function(user_config)
  local config = require('whisper.config').setup(user_config)

  -- Replace any previously registered keybindings
  clear_registered_keymaps()
  for _, mode in ipairs(config.modes) do
    vim.keymap.set(mode, config.keybind, function()
      require('whisper.audio').toggle_recording(config)
    end, { desc = 'Toggle speech-to-text recording' })
    table.insert(registered_keymaps, { mode = mode, lhs = config.keybind })
  end

  -- Register user commands
  vim.api.nvim_create_user_command('WhisperToggle', function()
    require('whisper.audio').toggle_recording(config)
  end, { desc = 'Toggle speech-to-text recording' })

  vim.api.nvim_create_user_command('WhisperDownloadModel', function(opts)
    local model_name = opts.args ~= '' and opts.args or config.model
    M.download_model(model_name)
  end, {
    nargs = '?',
    desc = 'Download a whisper model',
    complete = function()
      return require('whisper.model').get_available_models()
    end,
  })
end

-- Expose commands
M.toggle = function()
  local config = require('whisper.config').get()
  require('whisper.audio').toggle_recording(config)
end

M.download_model = function(model_name)
  local config = require('whisper.config').get()
  local model = require('whisper.model')

  model_name = model_name or config.model

  local model_info = model.get_model_info(model_name)
  if not model_info then
    notify(config, 'Unknown model: ' .. model_name, vim.log.levels.ERROR)
    notify(
      config,
      'Available models: ' .. table.concat(model.get_available_models(), ', '),
      vim.log.levels.INFO
    )
    return
  end

  if model.model_exists(model_name) then
    notify(config, 'Model already exists: ' .. model_name, vim.log.levels.INFO)
    return
  end

  local size_mb = math.floor(model_info.size / 1024 / 1024)
  notify(config, string.format('Downloading %s model (%d MB)...', model_name, size_mb), vim.log.levels.INFO)

  model.download_model(model_name, function(progress)
    -- Progress callback (currently not used, curl doesn't provide easy progress)
  end, function(success, msg)
    if success then
      notify(config, 'Model downloaded: ' .. model_name, vim.log.levels.INFO)
    else
      notify(config, 'Download failed: ' .. msg, vim.log.levels.ERROR)
    end
  end)
end

-- Status API for statusline plugins
M.status = function()
  return require('whisper.state').get_status()
end

M.is_recording = function()
  return require('whisper.state').is_recording()
end

-- Lualine component
M.lualine_component = function()
  local status = M.status()

  if status == 'processing' then
    return '🎤 Processing...'
  elseif status == 'recording' then
    return '🎤 Recording'
  elseif status == 'loading' then
    return '🎤 Loading...'
  else
    return ''
  end
end

return M
