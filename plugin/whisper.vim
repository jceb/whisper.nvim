" whisper.nvim - Speech-to-text for Neovim using whisper.cpp
" Maintainer: Avi D
" Version: 0.1.1

if exists('g:loaded_whisper_nvim')
  finish
endif
let g:loaded_whisper_nvim = 1

" Auto-configure with defaults unless the user already called require('whisper').setup()
lua << EOF
if require('whisper.config').config == nil then
  require('whisper').setup()
end
EOF
