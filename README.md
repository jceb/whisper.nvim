# whisper.nvim

Speech-to-text for Neovim using whisper.cpp.

![whisper screenshot](./figures/whisper.png)

Press `gW` to toggle recording. Press `<Space>` to process and insert transcription at your cursor.

## Usage

1. Press `gW` to start recording
2. Speak into your microphone
3. Press `<Space>` to insert transcription (continues recording)
4. Press `gW` again to stop recording

Text is also auto-inserted every 5 seconds if you don't manually trigger it.

On first use, the plugin downloads the whisper base.en model (~148 MB).

## Installation

### 1. Install whisper.cpp

You need the `whisper-stream` binary available in `/opt/homebrew/bin`, `/usr/local/bin`, `/usr/bin`, or anywhere on your `$PATH` (or configured via `binary_path`).

```bash
# macOS (Homebrew)
brew install whisper-cpp

# Linux
# Install whisper.cpp from your distribution's package manager or build from source:
# https://github.com/ggerganov/whisper.cpp
```

`curl` is also required if you want automatic model downloads (`auto_download_model = true`).

### 2. Install plugin

The plugin auto-configures itself with default settings, keybindings (`gW` in `n`), and commands on startup.

#### lazy.nvim

```lua
{
  'jceb/whisper.nvim',
}
```

#### vim.pack (Neovim >= 0.12)

```lua
vim.pack.add({
  'https://github.com/jceb/whisper.nvim',
})
```

To customize options, call `require('whisper').setup({ ... })` (see [Configuration](#configuration) below). Re-calling `setup()` automatically replaces the default keybindings and commands.

### 3. Verify setup

Run `:checkhealth whisper` in Neovim to confirm `whisper-stream`, the model directory, and your Neovim version are ready.

On first use, the plugin automatically downloads the configured model (default `base.en`, ~148 MB). You can also pre-download a model with `:WhisperDownloadModel base.en`.

## Configuration

Default configuration:

```lua
require('whisper').setup({
  -- Binary detection
  binary_path = nil,  -- Path to the `whisper-stream` binary (auto-detected if nil)

  -- Model settings
  model = 'base.en',  -- Options: 'tiny.en', 'base.en', 'small.en', 'medium.en', etc.
  auto_download_model = true,

  -- Keybindings
  keybind = 'gW',                 -- Mapping that toggles recording (same as :WhisperToggle)
  manual_trigger_key = '<Space>', -- Buffer-local trigger while streaming to flush text now
  modes = {'n'},                  -- Modes where `keybind` is mapped

  -- Whisper parameters
  threads = 4,         -- Auto-detected from available CPU cores (falls back to 4)
  step_ms = 5000,      -- Process audio every 5 seconds
  length_ms = 8000,    -- 8 second audio buffer
  vad_thold = 0.60,    -- Voice activity detection threshold (0.0-1.0)
  language = 'en',

  -- Streaming parameters
  enable_streaming = true,
  poll_interval_ms = 5000,      -- Auto-insert every 5 seconds
  filter_markers = true,        -- Remove [BLANK_AUDIO], [MUSIC], etc.

  -- UI settings
  notifications = true,
  show_indicator = true,                -- Show cursor + label extmark at streaming insert position
  indicator_text = 'whisper text input', -- Label next to the cursor indicator ('' for cursor only)
  show_winbar = true,                   -- Show winbar with stop/process keybindings when available

  -- Debug settings
  debug = false,
  debug_file = vim.fn.stdpath('cache') .. '/whisper-debug.log',
  debug_log_transcript = false, -- Transcribed text is redacted unless true
})
```

### Key Options Explained

- **`binary_path`**: Path to the `whisper-stream` executable from `whisper.cpp` (for example, `'/opt/homebrew/bin/whisper-stream'` or `'/path/to/whisper.cpp/build/bin/whisper-stream'`). When `nil`, the plugin searches `/opt/homebrew/bin/whisper-stream`, `/usr/local/bin/whisper-stream`, `/usr/bin/whisper-stream`, and then `$PATH`.
- **`keybind`**: The mapping that starts and stops recording (equivalent to `:WhisperToggle`). It is registered globally for every mode listed in `modes`.
- **`modes`**: The Vim modes where `keybind` is registered (default `{ 'n' }`).
  - In **normal (`n`)** mode (or **insert (`i`)** mode if you add `'i'`), pressing `keybind` toggles recording. Note: avoid printable multi-key mappings like `gW` in insert mode to prevent typing delays on `g`.
  - If you add **visual (`v`)** mode to `modes`, pressing `keybind` also toggles recording. With **non-streaming mode** (`enable_streaming = false`), if you are still in visual mode (`v`, `V`, or `<C-v>`) when recording finishes, the plugin replaces the visual selection with the transcribed text without clobbering the unnamed register. With **streaming mode** (`enable_streaming = true`, the default), text is inserted at an extmark placed at the cursor when recording started, so `v` mode simply lets you toggle recording without leaving visual mode.
- **`manual_trigger_key`** (default `'<Space>'`): Pulls transcribed text into your buffer right away while recording, instead of waiting for the periodic auto-insert timer (`poll_interval_ms`, default 5 s).
  - **When active:** Only while recording with `enable_streaming = true`. It temporarily registers a **buffer-local** normal-mode (`n`) mapping with `nowait = true` (saving any existing buffer-local mapping and restoring it when recording stops or fails).
  - **What it does:** Immediately checks the transcription temp file for new complete lines and inserts them at the tracked extmark while keeping recording running. If no new text is ready yet (because `whisper-stream` is still processing audio), it keeps polling every 500 ms for up to 15 seconds (and notifies `"No speech detected"` on timeout). Pressing it again while a manual poll is already running is ignored to avoid duplicate poll loops.
  - **Timing note:** It does not force `whisper-stream` to transcribe faster than `step_ms`; it only makes Neovim check for and insert newly flushed output sooner than `poll_interval_ms`.
- **`show_indicator`** (default `true`) / **`indicator_text`** (default `'whisper text input'`): In streaming mode, displays a virtual cursor (`▏`) and text label at the exact insertion extmark using `virt_text_pos = 'inline'` on Neovim >= 0.10 (`'eol'` on 0.8–0.9). Set `indicator_text = ''` to show only the cursor, or customize the `WhisperCursor` (linked to `IncSearch`) and `WhisperIndicator` (linked to `Comment`) highlight groups.
- **`show_winbar`** (default `true`): On Neovim versions that support `&winbar`, displays a window-local winbar while recording with the current status, stop keybinding (`keybind`), and (in streaming mode) immediate processing keybinding (`manual_trigger_key`). The window's original `winbar` is restored when recording ends or fails.

Recording and text insertion are skipped with a warning when the target buffer is not `modifiable` or is `readonly` (which also covers default `help`, `quickfix`, and `terminal` buffers unless explicitly made editable).

### Performance Tuning

The trigger key responsiveness depends on `step_ms`:

**Battery friendly**:
```lua
step_ms = 20000,  -- Space may take up to 20s to respond
length_ms = 25000,
poll_interval_ms = 20000,
```

**Responsive** (default):
```lua
step_ms = 5000,
length_ms = 8000,
poll_interval_ms = 5000,
```

**Real-time** (higher CPU usage):
```lua
step_ms = 3000,
length_ms = 5000,
```

## Statusline Integration

For any statusline plugin (or a custom Neovim `statusline`), use:

- `require('whisper').status()` — returns `'idle'`, `'loading'`, `'recording'`, or `'processing'`.
- `require('whisper').is_recording()` — returns `true` while recording is active.
- `User WhisperStatusChanged` autocmd — fired whenever the status changes (with `ev.data.status`).
- On Neovim versions that support the buffer-local `'busy'` option, the recording buffer's `'busy'` flag is automatically set to `1` while active and restored when finished.

### Lualine

```lua
require('lualine').setup({
  sections = {
    lualine_x = {
      require('whisper').lualine_component,
      'encoding',
      'fileformat',
      'filetype'
    }
  }
})
```

Shows: `🎤 Loading...`, `🎤 Recording`, or `🎤 Processing...`

## Commands

- `:WhisperToggle` - Toggle recording
- `:WhisperDownloadModel [model]` - Download a specific model
- `:checkhealth whisper` - Check plugin health

## Troubleshooting

Run `:checkhealth whisper` to verify setup.

**"whisper-stream not found"**
- Install whisper-cpp: `brew install whisper-cpp`

**"No speech detected"**
- Check microphone permissions (macOS: System Settings → Privacy & Security → Microphone)

**"Model download failed"**
- Manually download from: https://huggingface.co/ggerganov/whisper.cpp
- Place in: `~/.local/share/nvim/whisper/models/`

## Models

- **tiny.en** (77 MB) - Fastest
- **base.en** (148 MB) - Default, good balance
- **small.en** (488 MB) - Higher accuracy
- **medium.en** (1.5 GB) - High accuracy, slower
- **large-v1** (3.1 GB) - Very high accuracy
- **large-v2** (3.1 GB) - Very high accuracy
- **large-v3** (3.1 GB) - Highest accuracy, slowest

Models are stored in `vim.fn.stdpath('data') .. '/whisper/models'` (typically `~/.local/share/nvim/whisper/models/` on Linux/macOS).

## Requirements

- Neovim >= 0.8.0
- whisper-cpp (`whisper-stream`)
- `curl` (for automatic model downloads)
- Working microphone

## Development & Testing

Run the headless Neovim test suite with `just` (see `Justfile`):

```bash
just        # or: just test
```

Or run Neovim directly:

```bash
nvim --headless -u NONE -c "luafile tests/whisper_spec.lua" -c "qa!"
```

## License

MIT + Apache-2.0

## Credits

- [whisper.cpp](https://github.com/ggerganov/whisper.cpp) - High-performance inference of OpenAI's Whisper model
- Inspired by the [whisper.nvim example](https://github.com/ggml-org/whisper.cpp/tree/master/examples/whisper.nvim) in whisper.cpp repository
