-- Unit tests for whisper.nvim
-- Run with: nvim --headless -u NONE -c "luafile tests/whisper_spec.lua" -c "qa!"

vim.opt.rtp:prepend('.')

local passed = 0
local failed = 0

local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    passed = passed + 1
    print('PASS: ' .. name)
  else
    failed = failed + 1
    print('FAIL: ' .. name .. ' -> ' .. tostring(err))
  end
end

local function eq(actual, expected, msg)
  if not vim.deep_equal(actual, expected) then
    error(
      string.format(
        '%s (expected %s, got %s)',
        msg or 'assertion failed',
        vim.inspect(expected),
        vim.inspect(actual)
      ),
      2
    )
  end
end

local audio = require('whisper.audio')
local config = require('whisper.config')
local model = require('whisper.model')
local state = require('whisper.state')
local whisper = require('whisper')

-- audio.filter_text
test('audio.filter_text strips bracket and paren markers, collapses whitespace, and trims', function()
  eq(audio.filter_text('  [BLANK_AUDIO] hello (beeping) world [MUSIC]  '), 'hello world')
  eq(audio.filter_text('[BLANK_AUDIO]'), '')
  eq(audio.filter_text('(silence)'), '')
  eq(audio.filter_text(nil), '')
end)

-- audio.should_insert_line
test('audio.should_insert_line rejects empty/filtered lines', function()
  local ok, text = audio.should_insert_line('[BLANK_AUDIO]  ')
  eq(ok, false)
  eq(text, nil)

  ok, text = audio.should_insert_line('  Hello world  ')
  eq(ok, true)
  eq(text, 'Hello world')
end)

-- audio.is_valid_language
test('audio.is_valid_language validates language codes safely', function()
  eq(audio.is_valid_language('en'), true)
  eq(audio.is_valid_language('en-US'), true)
  eq(audio.is_valid_language(''), true)
  eq(audio.is_valid_language(nil), true)
  eq(audio.is_valid_language('--model=/evil'), false)
  eq(audio.is_valid_language('-l'), false)
  eq(audio.is_valid_language('en;rm -rf /'), false)
  eq(audio.is_valid_language(123), false)
end)

-- config.setup / config.defaults
test('config.defaults uses dynamic threads, cache debug_file, and drops show_whisper_output', function()
  assert(type(config.defaults.threads) == 'number' and config.defaults.threads >= 1, 'threads must be >= 1')
  eq(config.defaults.show_whisper_output, nil, 'show_whisper_output should be removed')
  local cache_prefix = vim.fn.stdpath('cache')
  assert(
    config.defaults.debug_file:sub(1, #cache_prefix) == cache_prefix,
    'debug_file should default under stdpath("cache")'
  )
end)

test('config.setup merges user options without mutating defaults', function()
  local orig_model = config.defaults.model
  local cfg = config.setup({ model = 'tiny.en', notifications = false })
  eq(cfg.model, 'tiny.en')
  eq(cfg.notifications, false)
  eq(config.defaults.model, orig_model)
  eq(config.get().model, 'tiny.en')
end)

test('config.setup validates option types and ranges', function()
  local invalid_configs = {
    { threads = 0 },
    { threads = 2.5 },
    { step_ms = -1 },
    { length_ms = 0 },
    { poll_interval_ms = '1000' },
    { vad_thold = 1.5 },
    { vad_thold = -0.1 },
    { modes = {} },
    { modes = { '' } },
    { notifications = 'yes' },
  }
  for _, bad in ipairs(invalid_configs) do
    local ok = pcall(config.setup, bad)
    eq(ok, false, 'expected config.setup to reject ' .. vim.inspect(bad))
  end
  -- Restore valid defaults
  config.setup({})
end)

-- model helpers
test('model.get_available_models returns ordered copy of known models', function()
  local list = model.get_available_models()
  assert(#list >= 7, 'expected at least 7 models')
  eq(list[1], 'tiny.en')
  eq(list[2], 'base.en')
  for _, name in ipairs(list) do
    assert(model.get_model_info(name) ~= nil, 'missing info for ' .. name)
  end
  list[1] = 'mutated'
  eq(model.get_available_models()[1], 'tiny.en', 'get_available_models should return a copy')
end)

test('model.get_model_path rejects unknown models', function()
  local path, err = model.get_model_path('does-not-exist')
  eq(path, nil)
  assert(type(err) == 'string' and err:match('Unknown model'), 'expected unknown model error')
end)

test('model.model_exists returns false for unknown models and is_downloading defaults false', function()
  eq(model.model_exists('does-not-exist'), false)
  eq(model.is_downloading(), false)
  eq(model.is_downloading('base.en'), false)
end)

test('model.verify_sha256 accepts empty expected hash and validates actual hash when tool exists', function()
  local tmp = vim.fn.tempname()
  local f = io.open(tmp, 'wb')
  f:write('whisper-test')
  f:close()

  local ok, err = model.verify_sha256(tmp, nil)
  eq(ok, true)
  eq(err, nil)

  local actual = model.compute_sha256(tmp)
  if actual then
    eq(model.verify_sha256(tmp, actual), true)
    local bad_ok, bad_err = model.verify_sha256(tmp, string.rep('0', 64))
    eq(bad_ok, false)
    assert(bad_err:match('mismatch'), 'expected checksum mismatch error')
  end

  vim.fn.delete(tmp)
end)

-- init notifications guard
test('whisper.download_model respects config.notifications = false', function()
  local notified = 0
  local orig_notify = vim.notify
  vim.notify = function()
    notified = notified + 1
  end

  config.setup({ notifications = false })
  whisper.download_model('not-a-real-model')
  vim.notify = orig_notify

  eq(notified, 0, 'expected no notifications when disabled')
end)

-- Incremental polling & streaming insertion
test('audio.poll_transcription_file reads incrementally, handles CRLF/no-newline/truncation', function()
  local cfg = { filter_markers = true, notifications = false, debug = false, enable_streaming = true }
  local tmp = vim.fn.tempname()
  local ns = vim.api.nvim_create_namespace('test_whisper_spec')
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'start ' })
  local mark = vim.api.nvim_buf_set_extmark(buf, ns, 0, 6, { right_gravity = true })

  state.clear()
  state.set_temp_file(tmp)
  state.set_insert_position({ buf = buf, ns_id = ns, extmark_id = mark })
  state.set_recording_buffer(buf)

  local f = io.open(tmp, 'wb')
  f:write('[BLANK_AUDIO]\nhello world\n')
  f:close()
  audio.poll_transcription_file(cfg)
  eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false)[1], 'start hello world')
  local off1 = state.get_last_read_offset()
  eq(off1, #('[BLANK_AUDIO]\nhello world\n'))

  -- Repeat poll with no changes
  audio.poll_transcription_file(cfg)
  eq(state.get_last_read_offset(), off1)
  eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false)[1], 'start hello world')

  -- Append CRLF and trailing partial line without newline
  f = io.open(tmp, 'ab')
  f:write('second line\r\nthird')
  f:close()
  -- Active poll holds back partial trailing line until newline or final flush
  audio.poll_transcription_file(cfg)
  eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false)[1], 'start hello world second line')
  eq(state.get_last_read_offset(), #('[BLANK_AUDIO]\nhello world\nsecond line\r\n'))

  -- Final flush reads the remaining partial line
  audio.poll_transcription_file(cfg, true)
  eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false)[1], 'start hello world second line third')
  eq(state.get_last_read_offset(), #('[BLANK_AUDIO]\nhello world\nsecond line\r\nthird'))

  -- Truncate and rewrite
  f = io.open(tmp, 'wb')
  f:write('reset\n')
  f:close()
  audio.poll_transcription_file(cfg)
  eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false)[1], 'start hello world second line third reset')
  eq(state.get_last_read_offset(), #'reset\n')

  vim.fn.delete(tmp)
  state.clear()
end)

test('audio.insert_streaming_text omits leading space when prior lines were filtered', function()
  local cfg = { filter_markers = true, notifications = false, debug = false, enable_streaming = true }
  local tmp = vim.fn.tempname()
  local ns = vim.api.nvim_create_namespace('test_whisper_leading_space')
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { '' })
  local mark = vim.api.nvim_buf_set_extmark(buf, ns, 0, 0, { right_gravity = true })

  state.clear()
  state.set_temp_file(tmp)
  state.set_insert_position({ buf = buf, ns_id = ns, extmark_id = mark })
  state.set_recording_buffer(buf)

  local f = io.open(tmp, 'wb')
  f:write('[BLANK_AUDIO]\n')
  f:close()
  audio.poll_transcription_file(cfg)
  eq(state.get_last_read_line(), 1)
  eq(state.has_inserted_text(), false)

  f = io.open(tmp, 'ab')
  f:write('first real text\n')
  f:close()
  audio.poll_transcription_file(cfg)
  eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false)[1], 'first real text')
  eq(state.has_inserted_text(), true)

  vim.fn.delete(tmp)
  state.clear()
end)

test('audio.on_recording_complete handles non-streaming multiline and streaming flush', function()
  -- Non-streaming collects and filters all lines
  local tmp = vim.fn.tempname()
  local f = io.open(tmp, 'wb')
  f:write('[BLANK_AUDIO]\nfirst line\n(coughing)\nsecond line\n')
  f:close()

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_current_buf(buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { '' })
  audio.on_recording_complete(tmp, { enable_streaming = false, filter_markers = true, notifications = false })
  eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false)[1], 'first line second line')

  -- Streaming finalizes trailing partial line
  local tmp2 = vim.fn.tempname()
  local f2 = io.open(tmp2, 'wb')
  f2:write('trailing partial')
  f2:close()

  local ns = vim.api.nvim_create_namespace('test_whisper_flush_exit')
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { '' })
  local mark = vim.api.nvim_buf_set_extmark(buf, ns, 0, 0, { right_gravity = true })
  state.clear()
  state.set_temp_file(tmp2)
  state.set_insert_position({ buf = buf, ns_id = ns, extmark_id = mark })
  state.set_recording_buffer(buf)
  audio.on_recording_complete(tmp2, { enable_streaming = true, filter_markers = true, notifications = false })
  eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false)[1], 'trailing partial')
  state.clear()
end)

test('audio.start_recording ignores re-entry when already recording', function()
  local orig_find = require('whisper.binary').find_binary
  local called = 0
  require('whisper.binary').find_binary = function()
    called = called + 1
    return nil
  end

  state.clear()
  state.set_recording(true)
  audio.start_recording({ notifications = false, debug = false })
  eq(called, 0)

  require('whisper.binary').find_binary = orig_find
  state.clear()
end)

test('insert.insert_text respects modifiable', function()
  local insert = require('whisper.insert')
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_current_buf(buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'hello' })
  vim.api.nvim_set_option_value('modifiable', false, { buf = buf })
  insert.insert_text(' world')
  eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false)[1], 'hello')
end)

test('model.validate_downloaded_file rejects symlinks and undersized files', function()
  local uv = vim.uv or vim.loop
  local target = vim.fn.tempname()
  local link = vim.fn.tempname()
  local f = io.open(target, 'wb')
  f:write('tiny')
  f:close()

  -- Undersized regular file rejected even when sha256 is nil
  local ok_small, err_small = model.validate_downloaded_file(target, { size = 1000, sha256 = nil })
  eq(ok_small, false)
  assert(err_small and err_small:match('too small'), 'expected too-small error')

  -- Valid size regular file accepted
  local ok_valid = model.validate_downloaded_file(target, { size = 4, sha256 = nil })
  eq(ok_valid, true)

  -- Symlink rejected
  local link_ok = uv.fs_symlink(target, link)
  if link_ok then
    local ok_sym, err_sym = model.validate_downloaded_file(link, { size = 4, sha256 = nil })
    eq(ok_sym, false)
    assert(err_sym and err_sym:match('regular file'), 'expected non-regular-file error')
    vim.fn.delete(link)
  end

  vim.fn.delete(target)
end)

test('audio.create_secure_temp_file creates a 0600 regular file', function()
  local uv = vim.uv or vim.loop
  local path, err = audio.create_secure_temp_file()
  eq(err, nil)
  assert(type(path) == 'string' and path ~= '', 'expected temp file path')

  local lstat = uv.fs_lstat(path)
  assert(lstat ~= nil, 'expected temp file to exist')
  eq(lstat.type, 'file')
  -- Check permission bits (0600 == 384)
  eq(bit.band(lstat.mode, tonumber('777', 8)), tonumber('600', 8))

  vim.fn.delete(path)
end)

test('audio.insert_streaming_text respects modifiable and preserves extmarks', function()
  local ns = vim.api.nvim_create_namespace('test_whisper_insert')
  local other_ns = vim.api.nvim_create_namespace('test_whisper_other')
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'abcdef' })

  local mark_start = vim.api.nvim_buf_set_extmark(buf, other_ns, 0, 1, { right_gravity = false })
  local mark_end = vim.api.nvim_buf_set_extmark(buf, other_ns, 0, 5, { right_gravity = true })
  local ins_mark = vim.api.nvim_buf_set_extmark(buf, ns, 0, 3, { right_gravity = true })

  config.setup({ notifications = false, debug = false })
  state.clear()
  state.set_insert_position({ buf = buf, ns_id = ns, extmark_id = ins_mark })

  -- Read-only buffer should not be modified
  vim.api.nvim_set_option_value('modifiable', false, { buf = buf })
  audio.insert_streaming_text('NOPE')
  eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false)[1], 'abcdef')

  -- Modifiable buffer should insert via nvim_buf_set_text preserving extmarks
  vim.api.nvim_set_option_value('modifiable', true, { buf = buf })
  audio.insert_streaming_text('XYZ')
  eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false)[1], 'abcXYZdef')
  eq(vim.api.nvim_buf_get_extmark_by_id(buf, other_ns, mark_start, {})[2], 1)
  eq(vim.api.nvim_buf_get_extmark_by_id(buf, other_ns, mark_end, {})[2], 8)

  state.clear()
end)

test('audio.manual_trigger_insertion guards against duplicate poll loops', function()
  local defer_calls = 0
  local orig_defer = vim.defer_fn
  vim.defer_fn = function()
    defer_calls = defer_calls + 1
  end

  local tmp = vim.fn.tempname()
  local f = io.open(tmp, 'wb')
  f:write('existing\n')
  f:close()

  config.setup({ enable_streaming = true, notifications = false, debug = false })
  state.clear()
  state.set_recording(true)
  state.set_temp_file(tmp)
  state.set_last_read_line(1)
  state.set_last_read_offset(#'existing\n')

  audio.manual_trigger_insertion()
  eq(defer_calls, 1)
  eq(state.is_processing(), true)

  audio.manual_trigger_insertion()
  eq(defer_calls, 1)

  vim.defer_fn = orig_defer
  vim.fn.delete(tmp)
  state.clear()
end)

-- Auto-configuration via plugin/whisper.vim and keymap replacement on setup()
test('plugin/whisper.vim auto-configures defaults, keymaps, and commands', function()
  local saved_config = config.config
  local saved_loaded = vim.g.loaded_whisper_nvim

  config.config = nil
  vim.g.loaded_whisper_nvim = nil
  vim.cmd('source plugin/whisper.vim')

  assert(config.config ~= nil, 'config should be initialized by plugin/whisper.vim')
  eq(config.config.keybind, 'gW')
  eq(config.config.modes, { 'n' })
  eq(config.config.model, 'base.en')
  assert(vim.fn.exists(':WhisperToggle') == 2, ':WhisperToggle command should exist')
  assert(vim.fn.exists(':WhisperDownloadModel') == 2, ':WhisperDownloadModel command should exist')
  assert(vim.fn.maparg('gW', 'n') ~= '', 'default gW normal-mode mapping should be set')

  -- Calling setup() again should replace previous keymaps
  whisper.setup({ keybind = '<F9>', modes = { 'n' } })
  eq(vim.fn.maparg('gW', 'n'), '', 'previous gW mapping should be removed')
  assert(vim.fn.maparg('<F9>', 'n') ~= '', 'new <F9> mapping should be set')

  -- Sourcing plugin/whisper.vim after explicit setup() should not overwrite user config
  vim.g.loaded_whisper_nvim = nil
  vim.cmd('source plugin/whisper.vim')
  eq(config.config.keybind, '<F9>', 'plugin/whisper.vim must not overwrite existing setup() config')

  -- Cleanup
  pcall(vim.keymap.del, 'n', '<F9>')
  config.config = saved_config
  vim.g.loaded_whisper_nvim = saved_loaded
end)

-- model.compute_sha256_async / model.verify_sha256_async / model.validate_downloaded_file_async
test('model async SHA-256 helpers validate hashes without blocking', function()
  local tmp = vim.fn.tempname()
  local f = io.open(tmp, 'wb')
  f:write('whisper-async-sha256-test')
  f:close()

  local sync_hash = model.compute_sha256(tmp)
  if sync_hash then
    local done = false
    local got_hash, got_err
    model.compute_sha256_async(tmp, function(hash, err)
      got_hash = hash
      got_err = err
      done = true
    end)
    vim.wait(5000, function()
      return done
    end, 10)
    eq(done, true, 'compute_sha256_async should complete')
    eq(got_err, nil)
    eq(got_hash, sync_hash)

    local verify_done = false
    local verify_ok
    model.validate_downloaded_file_async(tmp, { size = 4, sha256 = sync_hash }, function(ok, _err)
      verify_ok = ok
      verify_done = true
    end)
    vim.wait(5000, function()
      return verify_done
    end, 10)
    eq(verify_done, true, 'validate_downloaded_file_async should complete')
    eq(verify_ok, true)

    local bad_done = false
    local bad_ok
    model.verify_sha256_async(tmp, string.rep('0', 64), function(ok, _err)
      bad_ok = ok
      bad_done = true
    end)
    vim.wait(5000, function()
      return bad_done
    end, 10)
    eq(bad_done, true, 'verify_sha256_async should complete on mismatch')
    eq(bad_ok, false)
  end

  vim.fn.delete(tmp)
end)

-- binary.validate_binary
test('binary.validate_binary returns false for missing or invalid binary', function()
  local binary = require('whisper.binary')
  eq(binary.validate_binary(''), false)
  eq(binary.validate_binary(nil), false)
  eq(binary.validate_binary('/nonexistent/whisper-stream-binary'), false)
end)

-- Status API, WhisperStatusChanged autocmd, and buffer 'busy' option
test('status API emits WhisperStatusChanged and manages buffer busy option', function()
  local buf = vim.api.nvim_create_buf(true, false)
  local has_busy = vim.fn.exists('&busy') == 1
  if has_busy then
    vim.api.nvim_set_option_value('busy', 0, { buf = buf })
  end

  local events = {}
  local aug = vim.api.nvim_create_augroup('WhisperStatusTest', { clear = true })
  vim.api.nvim_create_autocmd('User', {
    group = aug,
    pattern = 'WhisperStatusChanged',
    callback = function(ev)
      table.insert(events, ev.data and ev.data.status or nil)
    end,
  })

  state.clear()
  eq(whisper.status(), 'idle')
  eq(whisper.is_recording(), false)

  state.set_recording_buffer(buf)
  state.set_recording(true)
  eq(whisper.status(), 'loading')
  eq(whisper.is_recording(), true)
  if has_busy then
    eq(vim.api.nvim_get_option_value('busy', { buf = buf }), 1)
  end

  state.set_model_loaded(true)
  eq(whisper.status(), 'recording')

  state.set_processing(true)
  eq(whisper.status(), 'processing')

  state.clear()
  eq(whisper.status(), 'idle')
  eq(whisper.is_recording(), false)
  if has_busy then
    eq(vim.api.nvim_get_option_value('busy', { buf = buf }), 0)
  end

  eq(events, { 'loading', 'recording', 'processing', 'idle' })

  vim.api.nvim_del_augroup_by_id(aug)
  vim.api.nvim_buf_delete(buf, { force = true })
end)

-- Streaming insert indicator extmark
test('audio.set_insert_extmark renders cursor + label indicator and persists across streaming inserts', function()
  local ns = vim.api.nvim_create_namespace('test_whisper_indicator')
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'hello world' })

  local cfg = config.setup({
    notifications = false,
    debug = false,
    show_indicator = true,
    indicator_text = 'whisper text input',
  })
  local expected_pos = vim.fn.has('nvim-0.10') == 1 and 'inline' or 'eol'

  state.clear()
  local ext_id = audio.set_insert_extmark(buf, ns, 0, 5, nil, cfg)
  state.set_insert_position({ buf = buf, ns_id = ns, extmark_id = ext_id })

  local mark = vim.api.nvim_buf_get_extmark_by_id(buf, ns, ext_id, { details = true })
  eq(mark[1], 0)
  eq(mark[2], 5)
  eq(mark[3].virt_text_pos, expected_pos)
  eq(mark[3].virt_text, {
    { '▏', 'WhisperCursor' },
    { ' whisper text input', 'WhisperIndicator' },
  })

  -- Inserting streaming text should move the extmark and keep the indicator intact
  audio.insert_streaming_text(' dear')
  eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false)[1], 'hello dear world')
  mark = vim.api.nvim_buf_get_extmark_by_id(buf, ns, ext_id, { details = true })
  eq(mark[1], 0)
  eq(mark[2], 10)
  eq(mark[3].virt_text, {
    { '▏', 'WhisperCursor' },
    { ' whisper text input', 'WhisperIndicator' },
  })

  -- Empty indicator_text shows only the cursor glyph
  local cursor_only_cfg = config.setup({
    notifications = false,
    debug = false,
    show_indicator = true,
    indicator_text = '',
  })
  audio.set_insert_extmark(buf, ns, 0, 10, ext_id, cursor_only_cfg)
  mark = vim.api.nvim_buf_get_extmark_by_id(buf, ns, ext_id, { details = true })
  eq(mark[3].virt_text, { { '▏', 'WhisperCursor' } })

  -- show_indicator = false omits virtual text
  local hidden_cfg = config.setup({
    notifications = false,
    debug = false,
    show_indicator = false,
  })
  audio.set_insert_extmark(buf, ns, 0, 10, ext_id, hidden_cfg)
  mark = vim.api.nvim_buf_get_extmark_by_id(buf, ns, ext_id, { details = true })
  eq(mark[3].virt_text, nil)

  -- state.clear() deletes the extmark
  state.clear()
  eq(vim.api.nvim_buf_get_extmark_by_id(buf, ns, ext_id, {}), {})

  -- Restore defaults
  config.setup({})
  vim.api.nvim_buf_delete(buf, { force = true })
end)

-- Winbar keybinding indicator
test('state manages winbar keybinding display across status transitions and restores original value', function()
  if vim.fn.exists('&winbar') ~= 1 then
    return
  end

  local win = vim.api.nvim_get_current_win()
  local saved_winbar = vim.api.nvim_get_option_value('winbar', { scope = 'local', win = win })
  vim.api.nvim_set_option_value('winbar', 'custom winbar', { scope = 'local', win = win })

  state.clear()
  state.set_recording_window(win)
  state.set_winbar_config({
    show_winbar = true,
    enable_streaming = true,
    keybind = 'gW',
    manual_trigger_key = '<Space>',
  })

  state.set_recording(true)
  eq(
    vim.api.nvim_get_option_value('winbar', { scope = 'local', win = win }),
    'whisper: Loading... | gW: stop | Space: process'
  )

  state.set_model_loaded(true)
  eq(
    vim.api.nvim_get_option_value('winbar', { scope = 'local', win = win }),
    'whisper: Recording | gW: stop | Space: process'
  )

  state.set_processing(true)
  eq(
    vim.api.nvim_get_option_value('winbar', { scope = 'local', win = win }),
    'whisper: Processing... | gW: stop | Space: process'
  )

  state.clear()
  eq(vim.api.nvim_get_option_value('winbar', { scope = 'local', win = win }), 'custom winbar')

  -- Non-streaming mode omits the manual trigger keybinding
  state.set_recording_window(win)
  state.set_winbar_config({
    show_winbar = true,
    enable_streaming = false,
    keybind = 'gW',
    manual_trigger_key = '<Space>',
  })
  state.set_recording(true)
  eq(vim.api.nvim_get_option_value('winbar', { scope = 'local', win = win }), 'whisper: Loading... | gW: stop')
  state.clear()
  eq(vim.api.nvim_get_option_value('winbar', { scope = 'local', win = win }), 'custom winbar')

  -- show_winbar = false leaves winbar untouched
  state.set_recording_window(win)
  state.set_winbar_config({
    show_winbar = false,
    enable_streaming = true,
    keybind = 'gW',
    manual_trigger_key = '<Space>',
  })
  state.set_recording(true)
  eq(vim.api.nvim_get_option_value('winbar', { scope = 'local', win = win }), 'custom winbar')
  state.clear()

  -- Restore original winbar from before test
  vim.api.nvim_set_option_value('winbar', saved_winbar, { scope = 'local', win = win })
end)

-- Writable buffer checks
test('insert.is_writable and audio.start_recording reject unmodifiable, readonly, and special buffers', function()
  local insert = require('whisper.insert')

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_current_buf(buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'hello' })

  -- Default scratch buffer (nofile, modifiable, not readonly) is writable
  local ok, reason = insert.is_writable(buf)
  eq(ok, true)
  eq(reason, nil)

  -- Unmodifiable
  vim.api.nvim_set_option_value('modifiable', false, { buf = buf })
  ok, reason = insert.is_writable(buf)
  eq(ok, false)
  eq(reason, 'buffer is not modifiable')
  vim.api.nvim_set_option_value('modifiable', true, { buf = buf })

  -- Readonly
  vim.api.nvim_set_option_value('readonly', true, { buf = buf })
  ok, reason = insert.is_writable(buf)
  eq(ok, false)
  eq(reason, 'buffer is read-only')
  insert.insert_text(' NOPE')
  eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false)[1], 'hello')

  -- start_recording should exit early before calling find_binary
  local orig_find = require('whisper.binary').find_binary
  local called = 0
  require('whisper.binary').find_binary = function()
    called = called + 1
    return nil
  end
  state.clear()
  audio.start_recording({ notifications = false, debug = false })
  eq(called, 0)
  require('whisper.binary').find_binary = orig_find

  -- Special buftypes are allowed when explicitly modifiable and not readonly
  vim.api.nvim_set_option_value('readonly', false, { buf = buf })
  for _, bt in ipairs({ 'help', 'quickfix' }) do
    vim.api.nvim_set_option_value('buftype', bt, { buf = buf })
    ok = insert.is_writable(buf)
    eq(ok, true, 'expected modifiable buftype=' .. bt .. ' to be allowed')
  end

  vim.api.nvim_buf_delete(buf, { force = true })

  -- Terminal buffer is unmodifiable by default, so it is rejected via modifiable
  local term_buf = vim.api.nvim_create_buf(false, true)
  local term_ok = pcall(vim.api.nvim_open_term, term_buf, {})
  if term_ok then
    ok, reason = insert.is_writable(term_buf)
    eq(ok, false, 'expected default terminal buffer to be rejected')
    eq(reason, 'buffer is not modifiable')
  end
  vim.api.nvim_buf_delete(term_buf, { force = true })
end)

print(string.format('Tests finished: %d passed, %d failed', passed, failed))
if failed > 0 then
  vim.cmd('cquit 1')
end
