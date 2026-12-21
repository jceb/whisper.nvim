std = "luajit"

globals = {
  "vim",
  "bit",
}

max_line_length = 120

ignore = {
  -- Unused arguments in callbacks (e.g. Neovim jobstart/uv handlers)
  "212/_.*",
}
