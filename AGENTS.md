# Repository Instructions

## Workflow

When making changes to this repository, follow these guidelines:

- **Commit:** Create a new commit/change for every significant change (and
  before making any edits). This repository uses Jujutsu (`jj`) on top of Git
  (e.g., `jj new -m "<type>(<scope>): <summary>"`).
- **Update commit message:** Record changes following the
  [Conventional Commits](https://www.conventionalcommits.org/) convention
  (e.g., `feat:`, `fix:`, `refactor:`, `perf:`, `docs:`, `test:`, `chore:`).
- **Changelog (`CHANGELOG.md`):** Record every change performed in
  `CHANGELOG.md` under `[Unreleased]` using Keep a Changelog categories.
- **Roadmap (`ROADMAP.md`):** Create and maintain a roadmap as Markdown task
  items (`- [ ]` / `- [x]`) in `ROADMAP.md`, updating it as work progresses.
- **Preserve roadmap history:** Never delete entries from `ROADMAP.md`; mark
  completed tasks as done (`- [x]`).
- **Documentation (`README.md`):** Write or update `README.md` after relevant
  changes (e.g., configuration defaults, commands, requirements, behavior).

## Project Overview

`whisper.nvim` is a Neovim plugin (>= 0.8.0) that provides speech-to-text using
`whisper.cpp` (`whisper-stream`). Dual-licensed under MIT and Apache-2.0.

Public commands and API:
- `require('whisper').setup(user_config)` — configures options, keymaps, and commands.
- `require('whisper').toggle()` / `:WhisperToggle` — toggles audio recording.
- `require('whisper').download_model(name)` / `:WhisperDownloadModel [model]` — downloads a model.
- `require('whisper').lualine_component()` — returns statusline state (`Loading...`, `Recording`, `Processing...`, or `''`).
- `:checkhealth whisper` — runs health checks via `lua/whisper/health.lua`.

## Repository Structure

- `plugin/whisper.vim` — guards duplicate loading (`g:loaded_whisper_nvim`).
- `lua/whisper/init.lua` — public API, keymap setup, user commands, lualine component.
- `lua/whisper/config.lua` — `defaults` table, dynamic `threads` detection, `setup()`, `get()`.
- `lua/whisper/audio.lua` — recording lifecycle, `whisper-stream` job management, incremental temp-file polling, text filtering, streaming insertion with extmarks, manual trigger keymap handling, and debug logging.
- `lua/whisper/state.lua` — centralized runtime state getters/setters and `clear()` cleanup (timer stop/close, keymap restoration, extmark deletion).
- `lua/whisper/model.lua` — model catalog (`MODEL_ORDER`, `MODELS`), path resolution, size checks, SHA-256 verification, and concurrent-safe HTTPS downloads via `curl`.
- `lua/whisper/binary.lua` — `whisper-stream` lookup and `--help` validation.
- `lua/whisper/insert.lua` — mode-aware text insertion (`n`, `i`, `v`/`V`/`<C-v>`).
- `lua/whisper/health.lua` — `:checkhealth whisper` diagnostics.
- `tests/whisper_spec.lua` — headless Neovim unit tests.
- `stylua.toml` / `.luacheckrc` — formatting and linting configuration.

## Conventions & Safety Rules

- **Subprocess calls:** Always pass argument lists (e.g., `vim.fn.jobstart({ ... })`, `vim.fn.system({ ... })`, `uv.spawn(...)`) rather than shell command strings to prevent quoting and injection bugs.
- **Neovim compatibility:** Use `local uv = vim.uv or vim.loop` to avoid deprecation warnings. Check version compatibility with `vim.fn.has('nvim-0.8') == 1`.
- **Notifications:** Route all user-facing `vim.notify()` calls through a `notify(config, message, level)` helper that respects `config.notifications`.
- **Buffer edits & keymaps:** Preserve extmarks and undo history with `vim.api.nvim_buf_set_text` (or `vim.api.nvim_put` in normal/visual mode to avoid clobbering registers). Check `modifiable` before mutating buffers. Schedule side effects when invoked from `expr` mappings.
- **State cleanup:** Ensure timers, extmarks, temporary files, and buffer-local trigger keymaps (including original keymap flags) are cleaned up on stop, completion, or startup failure via `state.clear()`.
- **Model downloads & security:** Reject unknown model names instead of falling back to defaults. Enforce HTTPS-only redirects (`--proto =https --proto-redir =https`), atomic temp-file renames, and SHA-256 verification when configured. Validate `language` codes with `audio.is_valid_language()`. Keep debug logs under `stdpath('cache')`, refuse symlinks/non-files, enforce `0600` permissions, and redact transcribed text unless `debug_log_transcript` is enabled.
- **Single source of truth:** Reuse `model.get_available_models()` for model lists rather than duplicating them.

## Code Style

Follow `stylua.toml` and `.luacheckrc`:
- LuaJIT standard; globals: `vim`, `bit`.
- 2-space indentation, Unix line endings, max line length 120.
- Prefer single quotes and always use call parentheses.
- Prefix intentionally unused callback arguments with `_` (matches luacheck ignore `212/_.*`).

## Testing

Run the unit test suite in headless Neovim after changes:

```sh
nvim --headless -u NONE -c "luafile tests/whisper_spec.lua" -c "qa!"
```

If installed, check formatting and linting with `stylua --check .` and `luacheck .`.
