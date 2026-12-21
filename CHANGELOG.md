# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added
- Follow-up code quality, security, and performance review tasks added to `ROADMAP.md` (no source code changes made yet).
- `tests/whisper_spec.lua`: Add headless Neovim unit tests covering `filter_text`, `should_insert_line`, `is_valid_language`, `config.defaults`/`config.setup`, `model` helpers, `notifications` suppression, incremental polling, `modifiable`/extmark-preserving streaming insertion, and duplicate trigger loop guarding.
- `stylua.toml` and `.luacheckrc`: Add Lua formatting and linting configuration.
- `CHANGELOG.md` to track repository changes.
- `ROADMAP.md` to track project tasks and progress.
- `AGENTS.md` with repository instructions for maintaining `CHANGELOG.md`, `ROADMAP.md`, and `README.md`.
- Code review improvement tasks added to `ROADMAP.md` (no source code changes made yet).
- Security review and additional reliability/performance improvement tasks added to `ROADMAP.md` (no source code changes made yet).

### Changed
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
