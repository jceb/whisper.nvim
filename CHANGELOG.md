# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added
- `lua/whisper/state.lua`, `lua/whisper/audio.lua`, `lua/whisper/config.lua`, `tests/whisper_spec.lua`, `README.md`: Display a window-local `winbar` (when supported by Neovim) showing the current recording status and active keybindings to stop recording (`keybind`) and trigger immediate processing (`manual_trigger_key` in streaming mode), restoring the original `winbar` on stop/exit/failure. Configurable via `show_winbar`.
- `lua/whisper/audio.lua`, `lua/whisper/config.lua`, `tests/whisper_spec.lua`, `README.md`: Display an extmark cursor (`▏`, `WhisperCursor`) and label (`whisper text input`, `WhisperIndicator`) at the streaming insertion position using `virt_text_pos = 'inline'` on Neovim >= 0.10 (`'eol'` fallback on 0.8–0.9), configurable via `show_indicator` and `indicator_text`.
- `lua/whisper/audio.lua`: Print the debug log file path via `notify()` when a recording session starts with `debug = true`.
- `lua/whisper/state.lua`, `lua/whisper/init.lua`: Expose `require('whisper').status()` (`'idle'`, `'loading'`, `'recording'`, `'processing'`) and `require('whisper').is_recording()`, emit `User WhisperStatusChanged` autocmd on transitions, and set/restore the buffer-local `'busy'` option on Neovim versions that support it.
- `README.md`: Document the statusline API, `WhisperStatusChanged` autocmd, and automatic buffer `'busy'` option handling.
- `tests/whisper_spec.lua`: Add tests for `status()`, `is_recording()`, `WhisperStatusChanged`, and `'busy'` option save/restore.
- `plugin/whisper.vim`: Auto-configure the plugin with defaults, keybindings, and user commands on load unless `require('whisper').setup()` was already called.
- `README.md`: Add `vim.pack` installation instructions and simplify the `lazy.nvim` example (no explicit `config` or `keys` required).
- `tests/whisper_spec.lua`: Add tests covering auto-configuration via `plugin/whisper.vim`, preserving explicit `setup()` config, and replacing keymaps on subsequent `setup()` calls.
- `Justfile`: Add `test` (and default) recipe to run `tests/whisper_spec.lua` in headless Neovim.
- Follow-up code quality, security, and performance review tasks added to `ROADMAP.md` (no source code changes made yet).
- `tests/whisper_spec.lua`: Add headless Neovim unit tests covering `filter_text`, `should_insert_line`, `is_valid_language`, `config.defaults`/`config.setup`, `model` helpers, `notifications` suppression, incremental polling, `modifiable`/extmark-preserving streaming insertion, and duplicate trigger loop guarding.
- `stylua.toml` and `.luacheckrc`: Add Lua formatting and linting configuration.
- `CHANGELOG.md` to track repository changes.
- `ROADMAP.md` to track project tasks and progress.
- `AGENTS.md` with repository instructions for maintaining `CHANGELOG.md`, `ROADMAP.md`, and `README.md`.
- Code review improvement tasks added to `ROADMAP.md` (no source code changes made yet).
- Security review and additional reliability/performance improvement tasks added to `ROADMAP.md` (no source code changes made yet).

### Performance
- `lua/whisper/model.lua`:
  - Add `compute_sha256_async()`, `verify_sha256_async()`, and `validate_downloaded_file_async()` using `uv.spawn` and use async validation in `download_model()` so multi-GB model verification does not block the Neovim UI (while keeping synchronous helpers for backwards compatibility).
  - Replace `vim.fn.filereadable` + `vim.fn.getfsize` in `model_exists()` with a single `uv.fs_stat()` call checking `type == 'file'` and size.
- `lua/whisper/audio.lua`:
  - Keep the `debug_file` descriptor open for the recording session via `open_debug_file()` / `close_debug_file()` instead of calling `fs_lstat`/`fs_open`/`fs_fchmod`/`fs_write`/`fs_close` on every `debug_log()` call.
  - Remove the redundant `vim.fn.filereadable(temp_file)` check before `uv.fs_stat(temp_file)` in `poll_transcription_file()`.
- `lua/whisper/binary.lua`:
  - Use `vim.system({ binary_path, '--help' }, { timeout = 5000, text = true })` (with `vim.fn.system` fallback on Neovim < 0.10) in `validate_binary()` so `:checkhealth` cannot hang on a broken binary.

### Security
- `lua/whisper/model.lua`:
  - Use `uv.fs_mkstemp` with `0600` permissions for a unique temporary download file in `download_model()` instead of a predictable `dest .. '.tmp'`, and clean it up on spawn failure.
  - Validate downloaded files via `validate_downloaded_file()`: verify `uv.fs_lstat(path).type == 'file'` (rejecting symlinks/non-regular files) and check file size against `model_info.size` (90% threshold) even when `sha256` is `nil`.
- `lua/whisper/audio.lua`:
  - Create recording transcription temp files via `create_secure_temp_file()` using `uv.fs_mkstemp` under `stdpath('cache')` with explicit `0600` permissions (`fs_fchmod`) instead of `vim.fn.tempname()`.
- `tests/whisper_spec.lua`:
  - Add tests for `model.validate_downloaded_file` (symlinks and undersized files) and `audio.create_secure_temp_file` (`0600` regular file).

### Changed
- `lua/whisper/insert.lua`: Rely solely on `nvim_buf_is_valid()`, `modifiable`, and `readonly` in `insert.is_writable(buf)` instead of hardcoding a `buftype` blocklist (`help`/`quickfix`/`terminal`), since those buffers are already non-`modifiable` by default and may be intentionally made editable.
- `lua/whisper/config.lua`, `lua/whisper/audio.lua`, `README.md`: Reduce default auto-insert timing from 20 s to 5 s (`step_ms = 5000`, `length_ms = 8000`, `poll_interval_ms = 5000`).
- `lua/whisper/audio.lua`, `lua/whisper/state.lua`, `README.md`: Remove the insert-mode `manual_trigger_key` mapping (now normal-mode only, with `nowait = true`).
- `lua/whisper/audio.lua`: Set `nowait = true` on the buffer-local `manual_trigger_key` mappings in normal and insert modes so `<Space>` triggers immediately even when it is mapped as `<leader>`.
- `lua/whisper/config.lua`, `README.md`, `tests/whisper_spec.lua`: Remove `'i'` from the default `modes` list (now `{ 'n' }`) so `gW` does not delay typing `g` in insert mode.
- `lua/whisper/config.lua`, `README.md`, `tests/whisper_spec.lua`: Change default `keybind` from `<C-g>` to `gW`.
- `README.md`: Expand the `manual_trigger_key` documentation with lifecycle, polling/timeout behavior, insert-mode `expr` behavior, and the `step_ms` vs. `poll_interval_ms` note.
- `lua/whisper/config.lua`, `README.md`, `tests/whisper_spec.lua`: Remove `'v'` from the default `modes` list (now `{ 'n', 'i' }`).
- `README.md`: Clarify `binary_path` (`whisper-stream`), `keybind` (toggle recording), `manual_trigger_key` (buffer-local streaming poll trigger), and `modes` (including how `v` mode behaves in streaming vs. non-streaming mode).
- `lua/whisper/init.lua`: Track and remove previously registered keymaps when `setup()` is called again so user overrides cleanly replace defaults.
- `README.md`: Update plugin repository reference to `jceb/whisper.nvim`.
- `LICENSE-MIT`, `LICENSE-APACHE`: Add `Jan Christoph Ebersbach` to copyright holders.
- `README.md`: Clarify installation steps (binary search paths, `curl` requirement, `:checkhealth whisper`, pre-downloading models), document `debug_log_transcript` and numeric `threads` fallback, list all 7 supported models, note `stdpath('data')` model storage path, and add a Development & Testing section (`just` / headless Neovim).
- `lua/whisper/audio.lua`:
  - Fix buffer-local keymap preservation by checking `existing.buffer == 1` via `vim.api.nvim_buf_call(buf, ...)` instead of comparing against the buffer handle `buf`.
  - Hold back incomplete trailing lines without `\n` in `read_new_lines_incremental()` during active polling and flush partial trailing lines on final poll (`stop_polling()` and `on_recording_complete()`).
  - Track `has_inserted_text` instead of `last_read_line > 0` before prepending a space in `insert_streaming_text()` so filtered-only lines don't cause a leading space.
  - Collapse repeated whitespace in `filter_text()` after stripping `[...]` and `(...)` markers.
  - Guard `start_recording()` against re-entry when already recording (including after async `auto_download_model` completion).
  - Perform a final `poll_transcription_file(config, true)` in `on_recording_complete()` (streaming mode) so text flushed before process exit isn't dropped.
  - Collect and filter all lines in `on_recording_complete()` (non-streaming mode) instead of only `lines[#lines]`, guarding `:match()` against `nil`.
  - Track and cancel the 2-second timeout message clear timer via `state.set_clear_msg_timer()` so it doesn't clear unrelated command-line messages after `state.clear()`.
- `lua/whisper/state.lua`:
  - Track `has_inserted_text` (`has_inserted_text()` / `set_has_inserted_text()`) and `clear_msg_timer` (`get_clear_msg_timer()` / `set_clear_msg_timer()`), stopping/closing/resetting both in `clear()`.
- `lua/whisper/insert.lua`:
  - Check `modifiable` before mutating buffers, handle multi-line text using `vim.api.nvim_buf_set_text` in insert mode (preserving extmarks/undo), and use `"_c` in visual mode to avoid clobbering the unnamed register.
- `lua/whisper/model.lua`:
  - Capture bounded `curl` `stderr` output (up to 4096 bytes) in `download_model()` and append it to failure messages.
- `lua/whisper/config.lua`:
  - Validate `user_config` option types and ranges in `setup()` (`threads`, `step_ms`, `length_ms`, `poll_interval_ms`, `vad_thold`, `modes`, `keybind`, `manual_trigger_key`, `model`, `language`, `binary_path`, `debug_file`, and boolean flags).
- `tests/whisper_spec.lua`:
  - Update whitespace collapse and partial-line polling assertions; add tests for `config.setup` validation, leading-space tracking after filtered lines, `on_recording_complete` non-streaming/streaming behavior, `start_recording` re-entry guard, and `insert.insert_text` `modifiable` check.
- `AGENTS.md`: Expand repository instructions with project overview, module map, Neovim/security/safety conventions, code style rules, and testing commands; clarify using `jj` and creating a new Conventional Commits change for every significant change.
- `lua/whisper/config.lua`:
  - Compute default `threads` dynamically from available CPU cores (`uv.available_parallelism()` / `uv.cpu_info()`, falling back to `4`).
  - Default `debug_file` to `vim.fn.stdpath('cache') .. '/whisper-debug.log'` instead of `/tmp/whisper-debug.log`.
  - Remove the unused `show_whisper_output` option.
- `lua/whisper/model.lua`:
  - Export `get_available_models()` as the single source of truth for ordered model names and reuse it in `lua/whisper/init.lua`.
  - Move `local uv = vim.uv or vim.loop` to module scope.
- `lua/whisper/init.lua` & `lua/whisper/audio.lua`:
  - Route all `vim.notify` calls through a `notify()` helper that respects `config.notifications`.
  - Replace `vim.loop.new_timer()` in `lua/whisper/audio.lua` with `uv.new_timer()` (`vim.uv or vim.loop`).
- `lua/whisper/health.lua`:
  - Replace `.test` file creation write check with `vim.fn.filewritable(model_dir) == 2`.
- `README.md`:
  - Update default configuration documentation for dynamic `threads`, `debug_file`, and removal of `show_whisper_output`.
- `lua/whisper/audio.lua`:
  - Read transcription temp files incrementally by byte offset via libuv (`read_new_lines_incremental()`) instead of re-reading the entire file on every poll, handling CRLF line endings, missing trailing newlines, and file truncation/replacement.
  - Use `vim.api.nvim_buf_set_text` in `insert_streaming_text()` to preserve extmarks and undo history, clamp insertion columns safely, handle multiline text, and skip insertion with a warning when the target buffer is not `modifiable`.
  - Guard `manual_trigger_insertion()` against starting duplicate concurrent `vim.defer_fn` polling loops when already processing, and stop polling early if recording or processing stops.
- `lua/whisper/state.lua`:
  - Track `last_read_offset` (with `get_last_read_offset()` / `set_last_read_offset()`) and reset it in `clear()`.

### Fixed
- `lua/whisper/insert.lua`, `lua/whisper/audio.lua`: Centralize buffer writability checks in `insert.is_writable(buf)` (rejecting invalid, non-`modifiable`, and `readonly` buffers) and enforce it before starting recording, during streaming insertion, and in `insert.insert_text()`.
- `lua/whisper/health.lua`: Use `vim.fn.has('nvim-0.8') == 1` so Neovim 1.0+ passes the version check, and report an error when `config.model` is unknown.
- `lua/whisper/audio.lua`:
  - Fix `:SpeakToDownloadModel` typo in error message to `:WhisperDownloadModel`.
  - Handle `nil` `model_path` / `model_info` before accessing `model_info.size` during auto-download.
  - Pass an argument list to `vim.fn.jobstart` instead of a shell command string.
  - Clean up temp file, keymaps, and state when `vim.fn.jobstart` fails (`job_id <= 0`).
  - Guard `vim.fn.readfile(temp_file)` in `on_recording_complete()` with `pcall` and `filereadable`.
  - Schedule `manual_trigger_insertion()` via `vim.schedule` when invoked from the insert-mode `expr` keymap.
  - Track streaming insertion position with a buffer extmark instead of raw `{ row, col }`.
- `lua/whisper/model.lua`:
  - Return `nil, err` from `get_model_path()` for unknown models instead of falling back to `base.en`.
  - Check file size in `model_exists()` to reject empty or truncated downloads.
  - Spawn `curl -fL` directly with an argument list instead of `sh -c`, write to a `.tmp` file with atomic rename on success, and delete partial downloads on failure.
  - Close `stdout`/`stderr` pipes when `uv.spawn` fails and use `vim.uv or vim.loop`.
  - Guard against concurrent downloads of the same model and expose `is_downloading()`.
- `lua/whisper/binary.lua`: Pass an argument list to `vim.fn.system` in `validate_binary()` and guard with `pcall`.
- `lua/whisper/insert.lua`: Use `vim.api.nvim_put` in normal mode instead of clobbering register `"a` (and split multiline text safely in normal and visual modes).
- `lua/whisper/state.lua`:
  - Reset `model_loaded` in `clear()`.
  - Preserve `expr`, `silent`, `remap` (`noremap`), `nowait`, and `script` flags and handle callback/empty-`rhs` keymaps when restoring keymaps.
  - Delete the streaming insert extmark in `clear()`.

### Security
- `lua/whisper/model.lua`:
  - Enforce HTTPS-only protocol and redirects in `curl` (`--proto =https --proto-redir =https`).
  - Centralize model URLs around `MODEL_REVISION` (currently `'main'`) and add optional per-model `sha256` fields.
  - Add `compute_sha256()` and `verify_sha256()` (using `sha256sum`, `shasum`, or `openssl` with argument lists) and verify downloaded `.tmp` files before atomic rename when `sha256` is set.
- `lua/whisper/audio.lua`:
  - Add `is_valid_language()` and validate `config.language` against `^[a-zA-Z][a-zA-Z%-]*$` before invoking `whisper-stream` to prevent CLI flag injection (including leading hyphens).
  - Delete `temp_file` on abnormal `whisper-stream` exit codes (`exit_code ~= 0 and exit_code ~= 143`).
  - Guard `debug_file` writes against symlinks/non-regular files (`fs_lstat` + `O_NOFOLLOW`), enforce owner-only `0600` permissions via `fs_fchmod`, and redact raw transcribed text in debug logs unless `debug_log_transcript = true`.
