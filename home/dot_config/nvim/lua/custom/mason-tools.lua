local machine = vim.uv.os_uname().machine
local glibc = vim.fn.executable 'getconf' == 1 and vim.system({ 'getconf', 'GNU_LIBC_VERSION' }):wait().code == 0

return {
  {
    'clangd',
    version = '22.1.6',
    condition = function()
      return machine == 'x86_64' and glibc
    end,
  },
  {
    'lua-language-server',
    version = '3.19.1',
    condition = function()
      return machine == 'x86_64' or glibc
    end,
  },
  { 'stylua', version = 'v2.3.1' },
  { 'markdownlint', version = '0.49.1' },
  {
    'delve',
    version = 'v1.27.1',
    condition = function()
      return vim.fn.executable 'go' == 1
    end,
  },
}
