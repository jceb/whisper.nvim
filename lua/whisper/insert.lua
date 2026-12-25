local M = {}

local NON_EDITABLE_BUFTYPES = {
  help = 'buffer is a help buffer',
  quickfix = 'buffer is a quickfix/location list',
  terminal = 'buffer is a terminal',
}

-- Check whether a buffer can safely accept text input.
-- Returns true, nil when writable; false, reason otherwise.
M.is_writable = function(buf)
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    return false, 'invalid buffer'
  end

  local bt_ok, buftype = pcall(vim.api.nvim_get_option_value, 'buftype', { buf = buf })
  if bt_ok and NON_EDITABLE_BUFTYPES[buftype] then
    return false, NON_EDITABLE_BUFTYPES[buftype]
  end

  local mod_ok, modifiable = pcall(vim.api.nvim_get_option_value, 'modifiable', { buf = buf })
  if not mod_ok or not modifiable then
    return false, 'buffer is not modifiable'
  end

  local ro_ok, readonly = pcall(vim.api.nvim_get_option_value, 'readonly', { buf = buf })
  if ro_ok and readonly then
    return false, 'buffer is read-only'
  end

  return true, nil
end

M.insert_text = function(text)
  if not text or text == '' then
    return
  end

  local buf = vim.api.nvim_get_current_buf()
  local writable = M.is_writable(buf)
  if not writable then
    return
  end

  local mode = vim.api.nvim_get_mode().mode

  if mode == 'i' then
    -- Insert mode: insert at cursor using nvim_buf_set_text to preserve extmarks and undo
    local row, col = unpack(vim.api.nvim_win_get_cursor(0))
    local line = vim.api.nvim_get_current_line()
    if col < 0 then
      col = 0
    elseif col > #line then
      col = #line
    end
    local replacement = vim.split(text, '\n', { plain = true })
    vim.api.nvim_buf_set_text(buf, row - 1, col, row - 1, col, replacement)
    local new_row = row + #replacement - 1
    local new_col = #replacement == 1 and (col + #replacement[1]) or #replacement[#replacement]
    vim.api.nvim_win_set_cursor(0, { new_row, new_col })
  elseif mode == 'n' then
    -- Normal mode: paste after cursor without clobbering registers
    local lines = vim.split(text, '\n', { plain = true })
    vim.api.nvim_put(lines, 'c', true, true)
  elseif mode == 'v' or mode == 'V' or mode == '\22' then -- \22 is visual block mode
    -- Visual mode: replace selection without clobbering unnamed register
    vim.cmd('normal! "_c')
    local lines = vim.split(text, '\n', { plain = true })
    vim.api.nvim_put(lines, 'c', true, true)
  end
end

return M
