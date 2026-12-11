vim.g.mapleader = ' '
vim.g.maplocalleader = ' '

vim.g.have_nerd_font = true

require 'custom.options'
require 'custom.keymaps'
require 'custom.autocmds'

if vim.fn.has 'nvim-0.11.3' == 0 then
  error 'These dotfiles require Neovim 0.11.3 or newer'
end

local local_config = vim.fn.stdpath 'config' .. '/lua/local_config.lua'
if vim.uv.fs_stat(local_config) then
  require 'local_config'
end

local lockfile = vim.fn.stdpath 'config' .. '/lazy-lock.json'
local pins = vim.json.decode(table.concat(vim.fn.readfile(lockfile), '\n'))
local syncing = vim.env.DOTFILES_EDITOR_SYNC == '1'
local lazypath = vim.fn.stdpath 'data' .. '/lazy/lazy.nvim'
if not vim.uv.fs_stat(lazypath) then
  if not syncing then
    vim.notify('Run ./bootstrap.sh editor-sync to install the pinned Neovim plugins.', vim.log.levels.WARN)
    return
  end
  vim.fn.mkdir(vim.fs.dirname(lazypath), 'p')
  local stage = assert(vim.uv.fs_mkdtemp(lazypath .. '.install-XXXXXX'))
  local function git(...)
    local output = vim.fn.system { 'git', ... }
    if vim.v.shell_error ~= 0 then
      vim.fn.delete(stage, 'rf')
      error(output)
    end
  end
  git('clone', '--filter=blob:none', '--no-checkout', 'https://github.com/folke/lazy.nvim.git', stage)
  git('-C', stage, 'checkout', '--detach', pins['lazy.nvim'].commit)
  assert(vim.uv.fs_rename(stage, lazypath))
end

---@type vim.Option
local rtp = vim.opt.rtp
rtp:prepend(lazypath)

-- [[ Configure and install plugins ]]
--
--  To check the current status of your plugins, run
--    :Lazy
local spec = {
  { import = 'custom.plugins' },

  -- Kickstart optional plugins (uncomment to enable)
  require 'kickstart.plugins.debug',
  require 'kickstart.plugins.indent_line',
  require 'kickstart.plugins.lint',
  require 'kickstart.plugins.autopairs',
  --  require 'kickstart.plugins.neo-tree',
  require 'kickstart.plugins.gitsigns', -- adds gitsigns recommended keymaps
}
for name, pin in pairs(pins) do
  -- Resolve every plugin (including transitive dependencies) to its reviewed revision.
  spec[#spec + 1] = { name, name = name, commit = pin.commit, optional = true }
end
require('lazy').setup(spec, {
  lockfile = vim.fn.stdpath 'state' .. '/lazy-lock.json',
  install = { missing = syncing },
  checker = { enabled = false },
  change_detection = { enabled = false },
  ui = {
    -- If you are using a Nerd Font: set icons to an empty table which will use the
    -- default lazy.nvim defined Nerd Font icons, otherwise define a unicode icons table
    icons = vim.g.have_nerd_font and {} or {
      cmd = '⌘',
      config = '🛠',
      event = '📅',
      ft = '📂',
      init = '⚙',
      keys = '🗝',
      plugin = '🔌',
      runtime = '💻',
      require = '🌙',
      source = '📄',
      start = '🚀',
      task = '📌',
      lazy = '💤 ',
    },
  },
})

-- vim: ts=2 sts=2 sw=2 et
