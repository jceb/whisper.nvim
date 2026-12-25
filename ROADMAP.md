# Roadmap

Completed tasks are marked as `- [x]` and never deleted.

- [x] Add `AGENTS.md` with repository instructions (`CHANGELOG.md`, `ROADMAP.md`, `README.md`)
- [x] Create `CHANGELOG.md`
- [x] Create `ROADMAP.md`
- [x] Maintain `README.md` with usage, installation, configuration, and troubleshooting documentation

## Code Improvements (Planned)

### Bugs & Correctness
- [x] Fix Neovim version check in `lua/whisper/health.lua` so Neovim 1.0+ is accepted (`vim.fn.has('nvim-0.8') == 1`)
- [x] Fix typo in `lua/whisper/audio.lua` error message (`:SpeakToDownloadModel` → `:WhisperDownloadModel`)
- [x] Check for `nil` `model_info` before accessing `model_info.size` in `lua/whisper/audio.lua` when `auto_download_model` is enabled
- [x] Stop silently falling back to `base.en` in `lua/whisper/model.lua` `get_model_path()` for unknown model names
- [x] Reset `model_loaded` in `lua/whisper/state.lua` `clear()` since `whisper-stream` is restarted each recording session
- [x] Pass argument lists instead of shell command strings in `lua/whisper/audio.lua` (`jobstart`), `lua/whisper/model.lua` (`spawn` `curl` directly), and `lua/whisper/binary.lua` (`system`) to prevent quoting/injection issues
- [x] Use `curl -fL` with a temporary download file and atomic rename in `lua/whisper/model.lua`, and verify file size/integrity in `model_exists()`
- [x] Clean up temp file, keymaps, and state in `lua/whisper/audio.lua` when `vim.fn.jobstart` fails (`job_id <= 0`)
- [x] Guard `vim.fn.readfile(temp_file)` in `lua/whisper/audio.lua` `on_recording_complete()` with `pcall` and readability check
- [x] Avoid clobbering the `"a` register in `lua/whisper/insert.lua` normal-mode paste (use `vim.api.nvim_put`)
- [x] Schedule `manual_trigger_insertion()` side effects when invoked from the insert-mode `expr` keymap in `lua/whisper/audio.lua`
- [x] Preserve `noremap`/`nowait`/`script` flags and avoid empty-string `rhs` bugs when restoring keymaps in `lua/whisper/state.lua`
- [x] Track streaming insertion position with a buffer extmark instead of raw `{ row, col }` in `lua/whisper/audio.lua` so edits don't misplace text
- [x] Guard against concurrent model downloads in `lua/whisper/model.lua`

### Configuration, API & Maintainability
- [x] Respect `config.notifications` consistently across `lua/whisper/init.lua` and `lua/whisper/audio.lua`
- [x] Export a single-source-of-truth model list helper from `lua/whisper/model.lua` and reuse it in `lua/whisper/init.lua`
- [x] Implement or remove the unused `show_whisper_output` option in `lua/whisper/config.lua`
- [x] Compute default `threads` dynamically from available CPU cores instead of hardcoding `8` in `lua/whisper/config.lua`
- [x] Default `debug_file` to `vim.fn.stdpath('cache') .. '/whisper-debug.log'` instead of `/tmp/whisper-debug.log` in `lua/whisper/config.lua`
- [x] Use `local uv = vim.uv or vim.loop` in `lua/whisper/audio.lua` and `lua/whisper/model.lua` to avoid Neovim deprecation warnings
- [x] Replace `.test` write check in `lua/whisper/health.lua` with a safe writability check
- [x] Add unit tests (e.g., for `filter_text`, `should_insert_line`, `config.setup`, `model`) and Lua lint/format config (`stylua.toml` / `luacheck`)

### Security
- [x] Enforce HTTPS-only redirects (`--proto =https --proto-redir =https`), pin model revision, and verify SHA-256 checksums for downloaded models in `lua/whisper/model.lua`
- [ ] Populate immutable HuggingFace commit SHA for `MODEL_REVISION` and verified `sha256` digests in `lua/whisper/model.lua`
- [x] Validate `config.language` against an allowlist/pattern (e.g., `^[a-zA-Z%-]+$`) in `lua/whisper/audio.lua` to prevent CLI flag injection
- [x] Delete `temp_file` on abnormal `whisper-stream` exit codes (`exit_code ~= 0 and exit_code ~= 143`) in `lua/whisper/audio.lua` so speech transcripts aren't left on disk
- [x] Guard against symlink attacks and overly broad file permissions for `debug_file`, and avoid logging raw transcribed text by default in `lua/whisper/audio.lua`
- [x] Clean up partially downloaded model files on failure in `lua/whisper/model.lua`

### Additional Reliability & Performance
- [x] Close `stdout` and `stderr` pipes when `vim.loop.spawn` fails in `lua/whisper/model.lua` to prevent file descriptor leaks
- [x] Guard `manual_trigger_insertion()` in `lua/whisper/audio.lua` against starting duplicate concurrent `vim.defer_fn` polling loops when already processing
- [x] Read transcription temp file incrementally (by byte offset or line count) in `lua/whisper/audio.lua` instead of re-reading the entire file on every poll
- [x] Use `vim.api.nvim_buf_set_text` (and check `modifiable`) in `lua/whisper/audio.lua` `insert_streaming_text()` to preserve extmarks/undo and handle read-only buffers gracefully

## Follow-up Code Review Improvements (Planned)

### Code Quality & Correctness
- [x] Fix buffer-local keymap preservation in `lua/whisper/audio.lua`: `vim.fn.maparg(..., true)` returns `buffer = 1` (flag), not the buffer number `buf`, so `existing_n.buffer == buf` fails for every buffer other than buffer 1
- [x] Avoid splitting incomplete lines in `lua/whisper/audio.lua` `read_new_lines_incremental()` by advancing `last_read_offset` only up to the last `\n` during active polling and flushing any trailing partial line on final poll
- [x] Track whether any text was actually inserted (instead of `state.get_last_read_line() > 0`) in `lua/whisper/audio.lua` `insert_streaming_text()` so filtered-only earlier lines don't cause a leading space on the first inserted chunk
- [x] Collapse repeated whitespace in `lua/whisper/audio.lua` `filter_text()` after stripping `[...]` and `(...)` markers
- [x] Guard `start_recording()` in `lua/whisper/audio.lua` against re-entry when recording is already active (including after async `auto_download_model` completion)
- [x] Poll any remaining transcription output after `whisper-stream` exits in `lua/whisper/audio.lua` `on_recording_complete()` (streaming mode) so text flushed between `stop_polling()` and `SIGTERM` exit isn't dropped
- [x] Collect and filter all lines instead of only `lines[#lines]` in `lua/whisper/audio.lua` `on_recording_complete()` non-streaming mode, and guard against `nil` from `:match()`
- [x] Handle multi-line text, check `modifiable`, use `vim.api.nvim_buf_set_text` in insert mode, and avoid clobbering the unnamed register in visual mode (`"_c`) in `lua/whisper/insert.lua`
- [x] Capture and surface bounded `curl` `stderr` output in `lua/whisper/model.lua` `download_model()` so failed downloads include actionable error details
- [x] Track/cancel the 2-second timeout message clear timer in `lua/whisper/audio.lua` `manual_trigger_insertion()` so it doesn't clear unrelated command-line messages after `state.clear()`
- [x] Validate `user_config` option types/ranges (e.g., `poll_interval_ms`, `step_ms`, `length_ms`, `vad_thold`, `threads`, `modes`) in `lua/whisper/config.lua` `setup()`

### Security
- [x] Prevent symlink clobbering on `tmp_dest` in `lua/whisper/model.lua` `download_model()` by using a unique temp file or removing/verifying `tmp_dest` with `fs_lstat` (`type == 'file'`) before renaming, and validate downloaded file size against `model_info.size` even when `sha256` is `nil`
- [x] Create recording `temp_file` in `lua/whisper/audio.lua` with owner-only `0600` permissions (e.g., `uv.fs_mkstemp` or `fs_open` + `fs_fchmod`) instead of relying solely on `vim.fn.tempname()`

### Performance
- [x] Run SHA-256 checksum computation asynchronously via `uv.spawn` in `lua/whisper/model.lua` `compute_sha256()` so verifying multi-GB models (`large-v1`/`v2`/`v3`) does not block the Neovim UI
- [x] Keep `debug_file` handle open for the session (or buffer writes) in `lua/whisper/audio.lua` instead of calling `fs_lstat`/`fs_open`/`fs_fchmod`/`fs_write`/`fs_close` on every `debug_log()` line
- [x] Remove the redundant `vim.fn.filereadable(temp_file)` check before `uv.fs_stat(temp_file)` in `lua/whisper/audio.lua` `poll_transcription_file()`
- [x] Add a timeout when running `whisper-stream --help` in `lua/whisper/binary.lua` `validate_binary()` (e.g., via `vim.system(..., { timeout = ... })`) so `:checkhealth` cannot hang on a broken binary
- [x] Use a single `uv.fs_stat` call instead of `vim.fn.filereadable` + `vim.fn.getfsize` in `lua/whisper/model.lua` `model_exists()`

## UI Enhancements
- [x] Display an extmark cursor and label indicator at the streaming insertion position (`show_indicator`, `indicator_text`, `WhisperCursor`, `WhisperIndicator`)
- [x] Display active stop/process keybindings in a window-local `winbar` while recording when supported (`show_winbar`)
- [x] Restrict recording and text insertion to writable buffers (`modifiable`, not `readonly`, and excluding `help`/`quickfix`/`terminal` buftypes)
- [x] Simplify `insert.is_writable(buf)` to rely on `modifiable` and `readonly` instead of blocking `buftype` unconditionally
