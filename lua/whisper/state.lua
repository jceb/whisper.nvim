local M = {}

local has_busy_option = vim.fn.exists('&busy') == 1

local state = {
  recording = false,
  job_id = nil,
  temp_file = nil,

  -- Status / UI state
  last_status = 'idle',
  busy_buf = nil,
  original_busy = nil,

  -- Streaming state
  poll_timer = nil, -- uv_timer_t handle
  last_read_line = 0, -- Track file position (line count)
  last_read_offset = 0, -- Track file position (byte offset)
  insert_position = nil, -- { buf, row, col } - where to insert next chunk
  recording_buffer = nil, -- Buffer where recording started
  processing = false, -- True when manual trigger is waiting for text
  model_loaded = false, -- True when whisper model is loaded and ready
  has_inserted_text = false, -- True once streaming insertion has actually inserted text
  clear_msg_timer = nil, -- uv_timer_t handle to clear transient timeout message
  trigger_key = nil, -- The configured trigger key
  original_keymaps = nil, -- Original keymaps to restore { n = ..., i = ... }
}

M.is_recording = function()
  return state.recording
end

M.get_job_id = function()
  return state.job_id
end

M.get_temp_file = function()
  return state.temp_file
end

M.get_status = function()
  if state.processing then
    return 'processing'
  elseif state.recording then
    if state.model_loaded then
      return 'recording'
    else
      return 'loading'
    end
  end
  return 'idle'
end

local function update_busy_option(new_status)
  if not has_busy_option then
    return
  end

  if new_status ~= 'idle' and not state.busy_buf then
    local buf = state.recording_buffer or vim.api.nvim_get_current_buf()
    if buf and vim.api.nvim_buf_is_valid(buf) then
      local ok, prev = pcall(vim.api.nvim_get_option_value, 'busy', { buf = buf })
      state.original_busy = ok and prev or 0
      pcall(vim.api.nvim_set_option_value, 'busy', 1, { buf = buf })
      state.busy_buf = buf
    end
  elseif new_status == 'idle' and state.busy_buf then
    if vim.api.nvim_buf_is_valid(state.busy_buf) then
      pcall(vim.api.nvim_set_option_value, 'busy', state.original_busy or 0, { buf = state.busy_buf })
    end
    state.busy_buf = nil
    state.original_busy = nil
  end
end

local function sync_status()
  local new_status = M.get_status()
  if new_status == state.last_status then
    return
  end
  state.last_status = new_status
  update_busy_option(new_status)
  pcall(vim.api.nvim_exec_autocmds, 'User', {
    pattern = 'WhisperStatusChanged',
    data = { status = new_status },
  })
  pcall(vim.cmd, 'redrawstatus')
end

M.set_recording = function(val)
  state.recording = val
  sync_status()
end

M.set_job_id = function(id)
  state.job_id = id
end

M.set_temp_file = function(file)
  state.temp_file = file
end

M.get_poll_timer = function()
  return state.poll_timer
end

M.set_poll_timer = function(timer)
  state.poll_timer = timer
end

M.get_last_read_line = function()
  return state.last_read_line
end

M.set_last_read_line = function(line_num)
  state.last_read_line = line_num
end

M.get_last_read_offset = function()
  return state.last_read_offset
end

M.set_last_read_offset = function(offset)
  state.last_read_offset = offset
end

M.get_insert_position = function()
  return state.insert_position
end

M.set_insert_position = function(pos)
  state.insert_position = pos
end

M.get_recording_buffer = function()
  return state.recording_buffer
end

M.set_recording_buffer = function(buf)
  state.recording_buffer = buf
end

M.is_processing = function()
  return state.processing
end

M.set_processing = function(val)
  state.processing = val
  sync_status()
end

M.is_model_loaded = function()
  return state.model_loaded
end

M.set_model_loaded = function(val)
  state.model_loaded = val
  sync_status()
end

M.has_inserted_text = function()
  return state.has_inserted_text
end

M.set_has_inserted_text = function(val)
  state.has_inserted_text = val
end

M.get_clear_msg_timer = function()
  return state.clear_msg_timer
end

M.set_clear_msg_timer = function(timer)
  state.clear_msg_timer = timer
end

M.get_trigger_key = function()
  return state.trigger_key
end

M.set_trigger_key = function(key)
  state.trigger_key = key
end

M.get_original_keymaps = function()
  return state.original_keymaps
end

M.set_original_keymaps = function(keymaps)
  state.original_keymaps = keymaps
end

M.clear = function()
  -- Stop timer if running
  if state.poll_timer then
    state.poll_timer:stop()
    state.poll_timer:close()
  end

  -- Stop clear-message timer if running
  if state.clear_msg_timer then
    state.clear_msg_timer:stop()
    state.clear_msg_timer:close()
  end

  -- Remove manual trigger keymaps and restore originals
  if state.recording_buffer and vim.api.nvim_buf_is_valid(state.recording_buffer) and state.trigger_key then
    local key = state.trigger_key
    local buf = state.recording_buffer

    -- Delete our keymaps
    pcall(vim.keymap.del, 'n', key, { buffer = buf })
    pcall(vim.keymap.del, 'i', key, { buffer = buf })

    -- Restore original keymaps if they existed
    if state.original_keymaps then
      local function restore_keymap(mode, m)
        if not m then
          return
        end
        local rhs = m.callback or (m.rhs and m.rhs ~= '' and m.rhs) or nil
        if not rhs then
          return
        end
        pcall(vim.keymap.set, mode, key, rhs, {
          buffer = buf,
          expr = m.expr == 1,
          silent = m.silent == 1,
          remap = m.noremap == 0,
          nowait = m.nowait == 1,
          script = m.script == 1,
          desc = m.desc,
        })
      end

      restore_keymap('n', state.original_keymaps.n)
      restore_keymap('i', state.original_keymaps.i)
    end
  end

  -- Clean up streaming insert extmark if present
  if
    state.insert_position
    and state.insert_position.extmark_id
    and state.insert_position.ns_id
    and state.insert_position.buf
    and vim.api.nvim_buf_is_valid(state.insert_position.buf)
  then
    pcall(
      vim.api.nvim_buf_del_extmark,
      state.insert_position.buf,
      state.insert_position.ns_id,
      state.insert_position.extmark_id
    )
  end

  state.recording = false
  state.job_id = nil
  state.temp_file = nil
  state.poll_timer = nil
  state.last_read_line = 0
  state.last_read_offset = 0
  state.insert_position = nil
  state.recording_buffer = nil
  state.processing = false
  state.model_loaded = false
  state.has_inserted_text = false
  state.clear_msg_timer = nil
  state.trigger_key = nil
  state.original_keymaps = nil
  sync_status()
end

return M
