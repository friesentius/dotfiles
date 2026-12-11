local function smoke()
  require('lazy').load { plugins = { 'telescope.nvim', 'blink.cmp' } }
  assert(require('telescope').load_extension 'fzf')
  assert(require('blink.cmp.config').fuzzy.implementation == 'lua')
  assert(vim.treesitter.language.add 'lua')

  vim.fn.writefile({ '{}' }, '.luarc.json')
  vim.fn.writefile({ 'local x={1,2}' }, 'example.lua')
  vim.cmd.edit 'example.lua'
  assert(
    vim.wait(20000, function()
      return #vim.lsp.get_clients { name = 'lua_ls', bufnr = 0 } == 1
    end),
    'lua_ls did not attach'
  )
  require('conform').format { async = false, lsp_format = 'never' }
  assert(vim.api.nvim_get_current_line() ~= 'local x={1,2}', 'StyLua did not format')

  vim.fn.writefile({ '-xc' }, 'compile_flags.txt')
  vim.fn.writefile({ 'int main(void) { return 0; }' }, 'example.c')
  vim.cmd.edit { args = { 'example.c' }, bang = true }
  assert(
    vim.wait(20000, function()
      return #vim.lsp.get_clients { name = 'clangd', bufnr = 0 } == 1
    end),
    'clangd did not attach'
  )

  vim.fn.writefile({ '# Heading', '', 'trailing whitespace ' }, 'example.md')
  vim.cmd.edit 'example.md'
  require('lint').try_lint 'markdownlint'
  assert(
    vim.wait(10000, function()
      return #vim.diagnostic.get(0, { namespace = require('lint').get_namespace 'markdownlint' }) > 0
    end),
    'Markdownlint did not report the fixture'
  )
end

local ok, err = xpcall(smoke, debug.traceback)
if not ok then
  io.stderr:write(err .. '\n')
  vim.cmd.cquit()
end
