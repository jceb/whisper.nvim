local M = {}

local state = require('whisper.state')
local binary = require('whisper.binary')
local model = require('whisper.model')
local insert = require('whisper.insert')

local uv = vim.uv or vim.loop
local insert_pos_ns = vim.api.nvim_create_namespace('whisper_insert_pos')
local has_inline_virt_text = vim.fn.has('nvim-0.10') == 1
local DEBUG_FILE_MODE = tonumber('600', 8)
local debug_log_fd = nil
local debug_log_path = nil

local function setup_indicator_highlights()
  vim.api.nvim_set_hl(0, 'WhisperCursor', { link = 'IncSearch', default = true })
  vim.api.nvim_set_hl(0, 'WhisperIndicator', { link = 'Comment', default = true })
end

-- Create or update the streaming insert position extmark with optional cursor + label indicator
local function set_insert_extmark(buf, ns_id, row0, col, extmark_id, config)
  local opts = {
    right_gravity = true,
  }
  if extmark_id then
    opts.id = extmark_id
  end
  if config and config.show_indicator then
    setup_indicator_highlights()
    local virt_text = {
      { '▏', 'WhisperCursor' },
    }
    if config.indicator_text and config.indicator_text ~= '' then
      table.insert(virt_text, { ' ' .. config.indicator_text, 'WhisperIndicator' })
    end
    opts.virt_text = virt_text
    opts.virt_text_pos = has_inline_virt_text and 'inline' or 'eol'
  end
  return vim.api.nvim_buf_set_extmark(buf, ns_id, row0, col, opts)
end

M.set_insert_extmark = set_insert_extmark

setup_indicator_highlights()

-- Notification helper that respects config.notifications
local function notify(config, message, level)
  if config and config.notifications then
    vim.notify(message, level)
  end
end

-- Close cached debug log file descriptor if open
local function close_debug_file()
  if debug_log_fd then
    pcall(uv.fs_close, debug_log_fd)
    debug_log_fd = nil
    debug_log_path = nil
  end
end

M.close_debug_file = close_debug_file

-- Safely open debug_file for the session, refusing symlinks and enforcing 0600 permissions
local function open_debug_file(path, truncate)
  if not path or path == '' then
    return nil
  end

  local lstat = uv.fs_lstat(path)
  if lstat and lstat.type ~= 'file' then
    -- Refuse symlinks, FIFOs, directories, devices, etc.
    return nil
  end

  local flags = truncate and 'w' or 'a'
  local open_flags = flags
  if uv.constants and uv.constants.O_NOFOLLOW and bit then
    local base = truncate and bit.bor(uv.constants.O_WRONLY, uv.constants.O_CREAT, uv.constants.O_TRUNC)
      or bit.bor(uv.constants.O_WRONLY, uv.constants.O_CREAT, uv.constants.O_APPEND)
    open_flags = bit.bor(base, uv.constants.O_NOFOLLOW)
  end

  local fd = uv.fs_open(path, open_flags, DEBUG_FILE_MODE)
  if not fd then
    return nil
  end

  -- Enforce owner-only permissions even if the file already existed
  pcall(uv.fs_fchmod, fd, DEBUG_FILE_MODE)
  debug_log_fd = fd
  debug_log_path = path
  return fd
end

-- Helper to avoid logging raw transcribed text unless explicitly opted in
local function format_transcript_for_log(config, text)
  if not text then
    return 'nil'
  end
  if config and config.debug_log_transcript then
    return '"' .. text .. '"'
  end
  return string.format('<redacted, %d bytes>', #text)
end

-- Debug logging helper (reuses session file handle)
local function debug_log(config, message)
  if config and config.debug then
    local timestamp = os.date('%Y-%m-%d %H:%M:%S')
    local log_message = string.format('[%s] %s', timestamp, message)

    -- Write to debug file only (no notifications)
    if config.debug_file then
      if not debug_log_fd or debug_log_path ~= config.debug_file then
        close_debug_file()
        open_debug_file(config.debug_file, false)
      end
      if debug_log_fd then
        uv.fs_write(debug_log_fd, log_message .. '\n', -1)
      end
    end
  end
end

-- Clear debug file at start of recording session and keep handle open
local function clear_debug_file(config)
  close_debug_file()
  if config and config.debug and config.debug_file then
    local fd = open_debug_file(config.debug_file, true)
    if fd then
      uv.fs_write(
        fd,
        string.format('=== whisper.nvim debug session started at %s ===\n', os.date('%Y-%m-%d %H:%M:%S')),
        -1
      )
      notify(config, 'Debug log: ' .. config.debug_file, vim.log.levels.INFO)
    end
  end
end

-- Create a recording temp file with owner-only 0600 permissions
M.create_secure_temp_file = function()
  local base_dir = vim.fn.stdpath('cache')
  if type(base_dir) ~= 'string' or base_dir == '' then
    base_dir = '/tmp'
  else
    vim.fn.mkdir(base_dir, 'p')
  end

  local fd, path = uv.fs_mkstemp(base_dir .. '/whisper-transcript-XXXXXX')
  if not fd or not path then
    return nil, 'Failed to create secure temporary transcription file'
  end

  pcall(uv.fs_fchmod, fd, DEBUG_FILE_MODE)
  uv.fs_close(fd)
  return path, nil
end

-- Validate language code to prevent CLI flag injection
M.is_valid_language = function(language)
  if language == nil or language == '' then
    return true
  end
  return type(language) == 'string' and language:match('^[a-zA-Z][a-zA-Z%-]*$') ~= nil
end

M.toggle_recording = function(config)
  if state.is_recording() then
    M.stop_recording()
  else
    M.start_recording(config)
  end
end

-- Text filtering functions (v0.1.1)
M.filter_text = function(text)
  if not text then
    return ''
  end

  -- Remove all [...] markers
  text = text:gsub('%[.-%]', '')

  -- Remove all (...) markers like (beeping)
  text = text:gsub('%(.-%)', '')

  -- Collapse repeated whitespace and trim
  text = text:gsub('%s+', ' ')
  text = text:match('^%s*(.-)%s*$') or ''

  return text
end

M.should_insert_line = function(line)
  local filtered = M.filter_text(line)
  if filtered == '' then
    return false, nil
  end
  return true, filtered
end

-- Incremental text insertion (v0.1.1)
M.insert_streaming_text = function(text)
  local config = require('whisper.config').get()
  debug_log(config, '>>> insert_streaming_text called with: ' .. format_transcript_for_log(config, text))

  if not text or text == '' then
    debug_log(config, 'Text is empty, skipping insertion')
    return
  end

  -- Add space prefix if text has already been inserted in this session
  if state.has_inserted_text() then
    text = ' ' .. text
    debug_log(config, 'Added space prefix: ' .. format_transcript_for_log(config, text))
  end

  local insert_pos = state.get_insert_position()
  if not insert_pos then
    debug_log(config, 'No insert position, using fallback insert.insert_text')
    insert.insert_text(text)
    state.set_has_inserted_text(true)
    return
  end

  local buf = insert_pos.buf
  -- Validate buffer still exists
  local ok, valid = pcall(vim.api.nvim_buf_is_valid, buf)
  if not ok or not valid then
    debug_log(config, 'Buffer invalid, using fallback insert.insert_text')
    insert.insert_text(text)
    state.set_has_inserted_text(true)
    return
  end

  -- Check if buffer can accept text input before editing
  local writable, reason = insert.is_writable(buf)
  if not writable then
    debug_log(config, 'Buffer is not writable (' .. tostring(reason) .. '), skipping streaming insertion')
    notify(config, 'Cannot insert transcription: ' .. tostring(reason), vim.log.levels.WARN)
    return
  end

  local row, col
  if insert_pos.extmark_id and insert_pos.ns_id then
    local mark_ok, mark_pos =
      pcall(vim.api.nvim_buf_get_extmark_by_id, buf, insert_pos.ns_id, insert_pos.extmark_id, {})
    if not mark_ok or not mark_pos or #mark_pos < 2 then
      debug_log(config, 'Extmark unavailable, using fallback insert.insert_text')
      insert.insert_text(text)
      return
    end
    row = mark_pos[1] + 1 -- Convert 0-indexed extmark row to 1-indexed
    col = mark_pos[2]
  else
    row = insert_pos.row
    col = insert_pos.col
  end
  debug_log(config, string.format('Insert position: buf=%d, row=%d, col=%d', buf, row, col))

  -- Get current line length to clamp column safely
  local line
  ok, line = pcall(vim.api.nvim_buf_get_lines, buf, row - 1, row, false)
  if not ok or not line or not line[1] then
    debug_log(config, 'Failed to get current line')
    return
  end

  local line_len = #line[1]
  if col < 0 then
    col = 0
  elseif col > line_len then
    col = line_len
  end

  debug_log(config, 'Current line length: ' .. line_len)

  -- Insert text at position using nvim_buf_set_text to preserve extmarks and undo
  local replacement = vim.split(text, '\n', { plain = true })
  local set_ok, set_err =
    pcall(vim.api.nvim_buf_set_text, buf, row - 1, col, row - 1, col, replacement)
  if not set_ok then
    debug_log(config, 'Failed to insert buffer text: ' .. tostring(set_err))
    return
  end

  state.set_has_inserted_text(true)

  -- Update insert position
  local new_row = row + #replacement - 1
  local new_col
  if #replacement == 1 then
    new_col = col + #replacement[1]
  else
    new_col = #replacement[#replacement]
  end

  if insert_pos.extmark_id and insert_pos.ns_id then
    pcall(set_insert_extmark, buf, insert_pos.ns_id, new_row - 1, new_col, insert_pos.extmark_id, config)
  else
    state.set_insert_position({
      buf = buf,
      row = new_row,
      col = new_col,
    })
  end
  debug_log(config, string.format('Updated insert position to row=%d, col=%d', new_row, new_col))
  debug_log(config, '<<< insert_streaming_text complete')
end

-- Read newly appended lines incrementally from start_offset using libuv.
-- When flush_partial is false/nil, only complete newline-terminated lines are consumed.
local function read_new_lines_incremental(temp_file, start_offset, flush_partial)
  local stat = uv.fs_stat(temp_file)
  if not stat or not stat.size then
    return nil, start_offset or 0, 'stat failed'
  end

  local size = stat.size
  local offset = start_offset or 0

  -- Handle file truncation or replacement
  if size < offset then
    offset = 0
  end

  if size == offset then
    return {}, offset, nil
  end

  local fd, open_err = uv.fs_open(temp_file, 'r', tonumber('444', 8))
  if not fd then
    return nil, offset, open_err or 'open failed'
  end

  local chunks = {}
  local pos = offset
  local remaining = size - offset
  local read_err = nil

  while remaining > 0 do
    local chunk, err = uv.fs_read(fd, remaining, pos)
    if not chunk then
      read_err = err or 'read failed'
      break
    end
    if #chunk == 0 then
      break
    end
    table.insert(chunks, chunk)
    pos = pos + #chunk
    remaining = remaining - #chunk
  end

  uv.fs_close(fd)

  if read_err then
    return nil, offset, read_err
  end

  local data = table.concat(chunks)
  local consumed_len = #data

  if not flush_partial then
    local last_nl = data:match('.*\n()')
    if not last_nl then
      -- No complete newline yet; wait for more data
      return {}, offset, nil
    end
    consumed_len = last_nl - 1
    data = data:sub(1, consumed_len)
  end

  local lines = {}
  for line in (data .. '\n'):gmatch('(.-)\n') do
    if line:sub(-1) == '\r' then
      line = line:sub(1, -2)
    end
    table.insert(lines, line)
  end

  -- Remove the synthetic trailing empty line created when data ends with '\n'
  if data:sub(-1) == '\n' and #lines > 0 then
    table.remove(lines, #lines)
  end

  return lines, offset + consumed_len, nil
end

-- File polling (v0.1.1)
M.poll_transcription_file = function(config, flush_partial)
  debug_log(config, '--- poll_transcription_file called ---')

  local temp_file = state.get_temp_file()
  debug_log(config, 'Temp file: ' .. (temp_file or 'nil'))

  if not temp_file then
    debug_log(config, 'No temp file, skipping poll')
    return
  end

  local last_offset = state.get_last_read_offset()
  local lines, new_offset, read_err = read_new_lines_incremental(temp_file, last_offset, flush_partial)
  if not lines then
    debug_log(config, 'Failed to read file incrementally: ' .. tostring(read_err))
    return
  end

  debug_log(config, string.format('Incremental read: %d new lines (%d -> %d bytes)', #lines, last_offset, new_offset))
  local last_read = state.get_last_read_line()
  debug_log(config, 'Last read line: ' .. last_read)
  local new_lines = {}

  -- Collect new lines
  for i, line in ipairs(lines) do
    debug_log(config, 'Line ' .. (last_read + i) .. ': ' .. format_transcript_for_log(config, line))
    if config.filter_markers then
      local should_insert, filtered = M.should_insert_line(line)
      if should_insert then
        debug_log(config, 'After filter: ' .. format_transcript_for_log(config, filtered))
        table.insert(new_lines, filtered)
      else
        debug_log(config, 'Filtered out (empty after filter)')
      end
    else
      -- No filtering, just trim
      local trimmed = line:match('^%s*(.-)%s*$') or ''
      if trimmed ~= '' then
        table.insert(new_lines, trimmed)
      end
    end
  end

  debug_log(config, 'New lines to insert: ' .. #new_lines)

  -- Insert new text if any
  if #new_lines > 0 then
    local text = table.concat(new_lines, ' ')
    debug_log(config, 'Inserting text: ' .. format_transcript_for_log(config, text))
    M.insert_streaming_text(text)
  else
    debug_log(config, 'No new text to insert')
  end

  -- Update positions
  state.set_last_read_offset(new_offset)
  state.set_last_read_line(last_read + #lines)
  debug_log(
    config,
    string.format('Updated last_read_offset=%d, last_read_line=%d', new_offset, last_read + #lines)
  )
end

-- Manual trigger for insertion (v0.1.1)
M.manual_trigger_insertion = function()
  local config = require('whisper.config').get()
  debug_log(config, '=== MANUAL TRIGGER pressed ===')
  if state.is_recording() then
    debug_log(config, 'Recording active, triggering poll')
    if config.enable_streaming then
      if state.is_processing() then
        debug_log(config, 'Already processing manual trigger, skipping duplicate poll loop')
        return
      end

      -- Set processing state
      state.set_processing(true)

      -- Show processing message
      if config.notifications then
        vim.cmd('echohl WarningMsg | echo "Processing..." | echohl None')
      end

      local last_read_start = state.get_last_read_line()
      local poll_count = 0
      local max_polls = 30 -- Poll for up to 15 seconds (30 * 500ms)

      -- Poll repeatedly until text appears
      local function poll_until_text()
        if not state.is_recording() or not state.is_processing() then
          debug_log(config, 'Recording or processing stopped, ending manual trigger poll loop')
          return
        end

        poll_count = poll_count + 1
        M.poll_transcription_file(config)
        local current_read = state.get_last_read_line()

        if current_read > last_read_start then
          -- Text inserted! Clear message and processing state
          debug_log(config, 'Text found and inserted after ' .. (poll_count * 500) .. 'ms')
          state.set_processing(false)
          if config.notifications then
            vim.cmd('echo ""')
          end
        elseif poll_count < max_polls then
          -- Keep polling
          vim.defer_fn(poll_until_text, 500)
        else
          -- Timeout - no text after 15 seconds
          debug_log(config, 'Timeout: no new text after 15 seconds')
          state.set_processing(false)
          if config.notifications then
            vim.cmd('echohl WarningMsg | echo "No transcription (silence or timeout)" | echohl None')
            local prev_timer = state.get_clear_msg_timer()
            if prev_timer then
              prev_timer:stop()
              prev_timer:close()
              state.set_clear_msg_timer(nil)
            end
            local clear_timer = uv.new_timer()
            state.set_clear_msg_timer(clear_timer)
            clear_timer:start(
              2000,
              0,
              vim.schedule_wrap(function()
                clear_timer:stop()
                clear_timer:close()
                if state.get_clear_msg_timer() == clear_timer then
                  state.set_clear_msg_timer(nil)
                  vim.cmd('echo ""')
                end
              end)
            )
          end
        end
      end

      -- Start polling immediately
      poll_until_text()
    else
      debug_log(config, 'Streaming disabled, ignoring manual trigger')
    end
  else
    debug_log(config, 'Not recording, ignoring manual trigger')
  end
end

-- Timer management (v0.1.1)
M.start_polling = function(config)
  debug_log(config, '*** Starting polling timer ***')
  local timer = uv.new_timer()
  local poll_interval = config.poll_interval_ms or 5000
  debug_log(config, 'Poll interval: ' .. poll_interval .. 'ms')

  timer:start(
    poll_interval,
    poll_interval,
    vim.schedule_wrap(function()
      debug_log(config, '### TIMER FIRED (auto-insert) ###')
      if not state.is_recording() then
        debug_log(config, 'Not recording, stopping timer')
        timer:stop()
        timer:close()
        return
      end
      M.poll_transcription_file(config)
    end)
  )

  state.set_poll_timer(timer)
  debug_log(config, 'Timer started successfully')
end

M.stop_polling = function(config)
  local timer = state.get_poll_timer()
  if timer then
    timer:stop()
    timer:close()
    state.set_poll_timer(nil)
  end

  -- Final poll to catch remaining text (including any partial trailing line)
  M.poll_transcription_file(config, true)
end

M.start_recording = function(config)
  if state.is_recording() then
    debug_log(config, 'Already recording, ignoring start_recording')
    return
  end

  local initial_buf = vim.api.nvim_get_current_buf()
  local writable, write_reason = insert.is_writable(initial_buf)
  if not writable then
    debug_log(config, 'Cannot start recording: ' .. tostring(write_reason))
    notify(config, 'Cannot start speech-to-text input: ' .. tostring(write_reason), vim.log.levels.WARN)
    return
  end

  -- Clear debug file for fresh session
  clear_debug_file(config)
  debug_log(config, '@@@ START_RECORDING called @@@')

  -- Check prerequisites
  local binary_path, err = binary.find_binary(config)
  if not binary_path then
    notify(config, 'whisper-stream not found. Install via: brew install whisper-cpp', vim.log.levels.ERROR)
    return
  end
  debug_log(config, 'Binary path: ' .. binary_path)

  local model_path, model_err = model.get_model_path(config.model)
  if not model_path then
    notify(config, model_err or ('Unknown model: ' .. tostring(config.model)), vim.log.levels.ERROR)
    return
  end

  if not model.model_exists(config.model) then
    if config.auto_download_model then
      local model_info = model.get_model_info(config.model)
      if not model_info then
        notify(config, 'Unknown model: ' .. tostring(config.model), vim.log.levels.ERROR)
        return
      end
      local size_mb = math.floor(model_info.size / 1024 / 1024)
      notify(
        config,
        string.format('Downloading %s model (%d MB)...', config.model, size_mb),
        vim.log.levels.INFO
      )

      model.download_model(config.model, nil, function(success, msg)
        if success then
          notify(config, 'Model downloaded successfully!', vim.log.levels.INFO)
          if not state.is_recording() then
            M.start_recording(config) -- Retry after download
          end
        else
          notify(config, 'Model download failed: ' .. msg, vim.log.levels.ERROR)
        end
      end)
      return
    else
      notify(config, 'Model not found. Run :WhisperDownloadModel to download.', vim.log.levels.ERROR)
      return
    end
  end

  -- Create temp file for output with owner-only 0600 permissions
  local temp_file, temp_err = M.create_secure_temp_file()
  if not temp_file then
    notify(config, temp_err or 'Failed to create temporary transcription file', vim.log.levels.ERROR)
    debug_log(config, 'Failed to create secure temp file: ' .. tostring(temp_err))
    return
  end
  state.set_temp_file(temp_file)
  local win = vim.api.nvim_get_current_win()
  state.set_recording_window(win)
  state.set_winbar_config(config)

  -- Initialize streaming state if enabled (v0.1.1)
  if config.enable_streaming then
    debug_log(config, 'Streaming enabled, setting up state')
    local buf = vim.api.nvim_win_get_buf(win)
    local cursor = vim.api.nvim_win_get_cursor(win)

    debug_log(config, string.format('Initial cursor position: row=%d, col=%d', cursor[1], cursor[2]))

    local extmark_id = set_insert_extmark(buf, insert_pos_ns, cursor[1] - 1, cursor[2], nil, config)

    state.set_insert_position({
      buf = buf,
      ns_id = insert_pos_ns,
      extmark_id = extmark_id,
    })

    state.set_last_read_line(0)
    state.set_last_read_offset(0)
    state.set_has_inserted_text(false)
    state.set_recording_buffer(buf)

    -- Set up manual trigger keybind
    local trigger_key = config.manual_trigger_key or '<Space>'
    local trigger_desc = 'Insert transcribed text'
    debug_log(config, 'Setting up ' .. trigger_key .. ' keybind for buffer ' .. buf)

    -- Store the trigger key for later cleanup
    state.set_trigger_key(trigger_key)

    -- Save original buffer-local keymap before overriding.
    -- vim.fn.maparg(..., true) sets `buffer = 1` (flag, not bufnr) for buffer-local maps.
    local original_keymaps = {}
    local existing_n
    vim.api.nvim_buf_call(buf, function()
      existing_n = vim.fn.maparg(trigger_key, 'n', false, true)
    end)
    if existing_n and existing_n.buffer == 1 then
      original_keymaps.n = existing_n
    end
    state.set_original_keymaps(original_keymaps)

    -- Set our keymap
    vim.keymap.set('n', trigger_key, M.manual_trigger_insertion, { buffer = buf, nowait = true, desc = trigger_desc })
    debug_log(config, trigger_key .. ' keybind configured')
  else
    debug_log(config, 'Streaming disabled')
  end

  -- Build command as argument list to avoid shell quoting/injection issues
  local cmd = {
    binary_path,
    '-m',
    model_path,
    '-t',
    tostring(config.threads or 4),
    '--step',
    tostring(config.step_ms or 5000),
    '--length',
    tostring(config.length_ms or 8000),
    '--vad-thold',
    string.format('%.2f', config.vad_thold or 0.60),
    '-f',
    temp_file,
  }

  -- Add language if specified (validated to prevent CLI flag injection)
  if config.language and config.language ~= '' then
    if not M.is_valid_language(config.language) then
      notify(
        config,
        'Invalid language value: ' .. tostring(config.language) .. ' (expected letters/hyphens only)',
        vim.log.levels.ERROR
      )
      debug_log(config, 'Rejected invalid language value')
      vim.fn.delete(temp_file)
      state.clear()
      return
    end
    table.insert(cmd, '-l')
    table.insert(cmd, config.language)
  end

  -- Show loading message if model not loaded yet
  if not state.is_model_loaded() then
    notify(config, 'Loading model...', vim.log.levels.INFO)
  end

  -- Start process using jobstart (non-blocking)
  debug_log(config, 'Starting whisper-stream job with command: ' .. table.concat(cmd, ' '))
  local job_id = vim.fn.jobstart(cmd, {
    on_stderr = function(_, data)
      if data then
        vim.schedule(function()
          for _, line in ipairs(data) do
            if line ~= '' then
              -- Debug log all stderr
              if config.debug then
                debug_log(config, '[whisper-stream stderr] ' .. line)
              end

              -- Detect when model is ready (look for "main: processing" message)
              if not state.is_model_loaded() and line:match('main: processing') then
                state.set_model_loaded(true)
                notify(config, 'Ready to record', vim.log.levels.INFO)
                debug_log(config, 'Model loaded and ready')
              end
            end
          end
        end)
      end
    end,
    on_exit = function(_, exit_code)
      vim.schedule(function()
        debug_log(config, 'Job exited with code: ' .. exit_code)
        if exit_code == 0 or exit_code == 143 then -- 143 is SIGTERM
          M.on_recording_complete(temp_file, config)
        else
          notify(config, 'Recording failed with exit code: ' .. exit_code, vim.log.levels.ERROR)
          vim.fn.delete(temp_file)
        end
        close_debug_file()
        state.clear()
      end)
    end,
  })

  if job_id <= 0 then
    notify(config, 'Failed to start recording', vim.log.levels.ERROR)
    debug_log(config, 'Failed to start job, job_id=' .. job_id)
    vim.fn.delete(temp_file)
    close_debug_file()
    state.clear()
    return
  end

  debug_log(config, 'Job started successfully, job_id=' .. job_id)
  state.set_job_id(job_id)
  state.set_recording(true)

  -- Start polling if streaming enabled (v0.1.1)
  if config.enable_streaming then
    M.start_polling(config)
  end

  local trigger_key = config.manual_trigger_key or '<Space>'
  -- Format the key nicely for display (remove < and >)
  local display_key = trigger_key:gsub('[<>]', '')
  notify(
    config,
    'Recording... (' .. display_key .. '=insert, ' .. config.keybind .. '=stop)',
    vim.log.levels.INFO
  )
end

M.stop_recording = function()
  local config = require('whisper.config').get()
  debug_log(config, '@@@ STOP_RECORDING called @@@')

  local job_id = state.get_job_id()
  if job_id then
    debug_log(config, 'Stopping job_id=' .. job_id)
    -- Stop polling first if streaming enabled (v0.1.1)
    if config.enable_streaming then
      debug_log(config, 'Stopping polling timer')
      M.stop_polling(config)
    end

    vim.fn.jobstop(job_id) -- Send SIGTERM, triggers on_exit
    debug_log(config, 'Sent SIGTERM to job')
  else
    debug_log(config, 'No job_id found, nothing to stop')
  end
end

M.on_recording_complete = function(temp_file, config)
  -- For non-streaming mode, use old behavior (v0.1.1)
  if not config.enable_streaming then
    if not temp_file or vim.fn.filereadable(temp_file) ~= 1 then
      notify(config, 'No transcription result', vim.log.levels.WARN)
      if temp_file then
        vim.fn.delete(temp_file)
      end
      return
    end

    local ok, lines = pcall(vim.fn.readfile, temp_file)
    if not ok or not lines or #lines == 0 then
      notify(config, 'No transcription result', vim.log.levels.WARN)
      vim.fn.delete(temp_file)
      return
    end

    local collected = {}
    for _, line in ipairs(lines) do
      if config.filter_markers then
        local should_insert, filtered = M.should_insert_line(line)
        if should_insert then
          table.insert(collected, filtered)
        end
      else
        local trimmed = line:match('^%s*(.-)%s*$') or ''
        if trimmed ~= '' then
          table.insert(collected, trimmed)
        end
      end
    end

    local text = table.concat(collected, ' ')

    if text == '' then
      notify(config, 'Transcription was empty', vim.log.levels.WARN)
      vim.fn.delete(temp_file)
      return
    end

    insert.insert_text(text)

    notify(
      config,
      'Transcribed: ' .. text:sub(1, 50) .. (text:len() > 50 and '...' or ''),
      vim.log.levels.INFO
    )
  else
    -- Streaming mode: poll any remaining output flushed before process exit
    M.poll_transcription_file(config, true)
    notify(config, 'Transcription complete', vim.log.levels.INFO)
  end

  -- Cleanup temp file
  vim.fn.delete(temp_file)
end

return M
