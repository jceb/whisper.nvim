local M = {}

local uv = vim.uv or vim.loop

local function get_default_threads()
  if uv.available_parallelism then
    local ok, n = pcall(uv.available_parallelism)
    if ok and type(n) == 'number' and n > 0 then
      return n
    end
  end
  if uv.cpu_info then
    local ok, cpus = pcall(uv.cpu_info)
    if ok and type(cpus) == 'table' and #cpus > 0 then
      return #cpus
    end
  end
  return 4
end

M.defaults = {
  -- Binary detection
  binary_path = nil, -- Auto-detect if nil

  -- Model settings
  model = 'base.en', -- Options: 'tiny.en', 'base.en', 'small.en', 'medium.en', 'large-v1', 'large-v2', 'large-v3'
  auto_download_model = true,

  -- Whisper parameters
  threads = get_default_threads(), -- Auto-detected from available CPU cores
  step_ms = 5000, -- Process audio every 5 seconds
  length_ms = 8000, -- 8 second audio buffer (longer context than step for overlap)
  vad_thold = 0.60, -- Voice activity detection threshold (0.0-1.0)
  language = 'en',

  -- Streaming parameters (v0.1.1)
  enable_streaming = true, -- Incrementally insert text as it's transcribed
  poll_interval_ms = 5000, -- Auto-insert every 5 seconds
  filter_markers = true, -- Remove [BLANK_AUDIO], [MUSIC], (beeping), etc.
  manual_trigger_key = '<Space>', -- Key to manually trigger inference during recording

  -- UI settings
  notifications = true,
  show_indicator = true, -- Show extmark cursor and label at the streaming insertion position
  indicator_text = 'whisper text input', -- Label displayed next to the insertion cursor indicator
  show_winbar = true, -- Show winbar with active stop/process keybindings when available
  debug = false, -- Enable debug messages
  debug_file = vim.fn.stdpath('cache') .. '/whisper-debug.log', -- Debug log file path

  -- Keybindings
  keybind = 'gW',
  modes = { 'n' },

  -- Future: LLM settings (v0.2+)
  llm = {
    enabled = false, -- Not implemented in v0.1
  },
}

M.config = nil

local function validate_config(cfg)
  local function assert_cond(cond, msg)
    if not cond then
      error('whisper.nvim: invalid config - ' .. msg, 3)
    end
  end

  assert_cond(
    type(cfg.threads) == 'number' and cfg.threads >= 1 and math.floor(cfg.threads) == cfg.threads,
    'threads must be a positive integer'
  )
  assert_cond(type(cfg.step_ms) == 'number' and cfg.step_ms > 0, 'step_ms must be a positive number')
  assert_cond(type(cfg.length_ms) == 'number' and cfg.length_ms > 0, 'length_ms must be a positive number')
  assert_cond(
    type(cfg.poll_interval_ms) == 'number' and cfg.poll_interval_ms > 0,
    'poll_interval_ms must be a positive number'
  )
  assert_cond(
    type(cfg.vad_thold) == 'number' and cfg.vad_thold >= 0 and cfg.vad_thold <= 1,
    'vad_thold must be a number between 0 and 1'
  )
  assert_cond(type(cfg.modes) == 'table' and #cfg.modes > 0, 'modes must be a non-empty list of strings')
  for i, mode in ipairs(cfg.modes) do
    assert_cond(type(mode) == 'string' and mode ~= '', 'modes[' .. i .. '] must be a non-empty string')
  end
  assert_cond(type(cfg.keybind) == 'string' and cfg.keybind ~= '', 'keybind must be a non-empty string')
  assert_cond(
    type(cfg.manual_trigger_key) == 'string' and cfg.manual_trigger_key ~= '',
    'manual_trigger_key must be a non-empty string'
  )
  assert_cond(type(cfg.model) == 'string' and cfg.model ~= '', 'model must be a non-empty string')
  assert_cond(type(cfg.indicator_text) == 'string', 'indicator_text must be a string')
  assert_cond(cfg.language == nil or type(cfg.language) == 'string', 'language must be a string or nil')
  assert_cond(cfg.binary_path == nil or type(cfg.binary_path) == 'string', 'binary_path must be a string or nil')
  assert_cond(cfg.debug_file == nil or type(cfg.debug_file) == 'string', 'debug_file must be a string or nil')

  for _, key in ipairs({
    'notifications',
    'show_indicator',
    'show_winbar',
    'auto_download_model',
    'enable_streaming',
    'filter_markers',
    'debug',
  }) do
    assert_cond(type(cfg[key]) == 'boolean', key .. ' must be a boolean')
  end
end

M.setup = function(user_config)
  if user_config ~= nil and type(user_config) ~= 'table' then
    error('whisper.nvim: invalid config - expected table or nil', 2)
  end
  local merged = vim.tbl_deep_extend('force', M.defaults, user_config or {})
  validate_config(merged)
  M.config = merged
  return M.config
end

M.get = function()
  return M.config or M.defaults
end

return M
