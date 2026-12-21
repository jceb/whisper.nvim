# whisper.nvim

Speech-to-text for Neovim using whisper.cpp.

Press `<C-g>` to toggle recording. Press `<Space>` to process and insert transcription at your cursor.

## Usage

1. Press `<C-g>` to start recording
2. Speak into your microphone
3. Press `<Space>` to insert transcription (continues recording)
4. Press `<C-g>` again to stop recording

Text is also auto-inserted every 20 seconds if you don't manually trigger it.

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

The plugin auto-configures itself with default settings, keybindings (`<C-g>` in `n`, `i`, `v`), and commands on startup.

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
  binary_path = nil,  -- Auto-detect if nil

  -- Model settings
  model = 'base.en',  -- Options: 'tiny.en', 'base.en', 'small.en', 'medium.en', etc.
  auto_download_model = true,

  -- Keybindings
  keybind = '<C-g>',
  manual_trigger_key = '<Space>',
  modes = {'n', 'i', 'v'},

  -- Whisper parameters
  threads = 4,         -- Auto-detected from available CPU cores (falls back to 4)
  step_ms = 20000,     -- Process audio every 20 seconds
  length_ms = 25000,   -- 25 second audio buffer
  vad_thold = 0.60,    -- Voice activity detection threshold (0.0-1.0)
  language = 'en',

  -- Streaming parameters
  enable_streaming = true,
  poll_interval_ms = 20000,     -- Auto-insert every 20 seconds
  filter_markers = true,        -- Remove [BLANK_AUDIO], [MUSIC], etc.

  -- UI settings
  notifications = true,

  -- Debug settings
  debug = false,
  debug_file = vim.fn.stdpath('cache') .. '/whisper-debug.log',
  debug_log_transcript = false, -- Transcribed text is redacted unless true
})
```

### Performance Tuning

The trigger key responsiveness depends on `step_ms`:

**Battery friendly** (default):
```lua
step_ms = 20000,  -- Space may take up to 20s to respond
```

**Responsive** (recommended for interactive use):
```lua
step_ms = 5000,
length_ms = 8000,
```

**Real-time** (higher CPU usage):
```lua
step_ms = 3000,
length_ms = 5000,
```

## Lualine Integration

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
