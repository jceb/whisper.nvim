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
