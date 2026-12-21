# Run unit tests in headless Neovim
default: test

test:
    nvim --headless -u NONE -c "luafile tests/whisper_spec.lua" -c "qa!"
