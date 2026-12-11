local function sync()
  local config = vim.fn.stdpath 'config'
  local pins = vim.json.decode(table.concat(vim.fn.readfile(config .. '/lazy-lock.json'), '\n'))
  -- Lazy's restore command reads its writable lockfile.
  local lockfile = require('lazy.core.config').options.lockfile
  vim.fn.mkdir(vim.fs.dirname(lockfile), 'p')
  vim.fn.writefile(vim.fn.readfile(config .. '/lazy-lock.json'), lockfile)
  require('lazy').install { wait = true, show = false, lockfile = true }
  require('lazy').restore { wait = true, show = false }

  for name, pin in pairs(pins) do
    local path = vim.fn.stdpath 'data' .. '/lazy/' .. name
    local head = vim.trim(vim.fn.system { 'git', '-C', path, 'rev-parse', 'HEAD' })
    assert(vim.v.shell_error == 0 and head == pin.commit, name .. ' is not at ' .. pin.commit)
  end

  require('lazy').load { plugins = { 'mason-tool-installer.nvim', 'nvim-treesitter' } }
  vim.cmd.MasonToolsInstallSync()
  for _, tool in ipairs(require 'custom.mason-tools') do
    if not tool.condition or tool.condition() then
      local path = vim.fn.stdpath 'data' .. '/mason/packages/' .. tool[1] .. '/mason-receipt.json'
      local receipt = vim.json.decode(table.concat(vim.fn.readfile(path), '\n'))
      assert(receipt.source.id:match '@([^#]+)' == tool.version, tool[1] .. ' did not install at ' .. tool.version)
    end
  end
  vim.cmd.TSInstallSync {
    'bash',
    'c',
    'cpp',
    'css',
    'diff',
    'html',
    'json',
    'lua',
    'luadoc',
    'markdown',
    'markdown_inline',
    'query',
    'vim',
    'vimdoc',
  }
  vim.cmd.TSUpdateSync()
end

local ok, err = xpcall(sync, debug.traceback)
if not ok then
  io.stderr:write(err .. '\n')
  vim.cmd.cquit()
end
