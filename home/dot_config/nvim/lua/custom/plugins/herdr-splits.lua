return {
  'lmilojevicc/herdr-splits.nvim',
  name = 'herdr-splits.nvim',
  event = 'VeryLazy',
  config = function()
    if vim.env.HERDR_ENV ~= '1' then
      return
    end
    local splits = require 'herdr-splits'
    splits.setup { auto_sync_herdr = false }
    for key, direction in pairs { h = 'left', j = 'down', k = 'up', l = 'right' } do
      vim.keymap.set('n', '<C-' .. key .. '>', splits['move_cursor_' .. direction], { desc = 'Focus ' .. direction })
      vim.keymap.set('n', '<M-' .. key .. '>', splits['resize_' .. direction], { desc = 'Resize ' .. direction })
    end
  end,
}
