-- [[ Setting options ]]
-- Line number settings
vim.o.number = true
vim.o.relativenumber = true

-- Tab stop settings
vim.o.expandtab = true
vim.o.tabstop = 2
vim.o.softtabstop = 2
vim.o.shiftwidth = 2

-- Other settings
vim.o.mouse = 'a'
vim.o.showmode = false

-- Clipboard settings
-- Prefer a real clipboard tool. Fall back to OSC 52 (SSH, herdr, a headless
-- TTY) only when nothing else is available. 'clipboard' is unnamedplus, which
-- disables Neovim's automatic OSC 52 provider, so the fallback is explicit.
-- Inside tmux ($TMUX), leave the provider unset and let Neovim use tmux.
local function is_wsl()
  local ok, lines = pcall(vim.fn.readfile, '/proc/version')
  local version = (ok and lines[1] or ''):lower()
  return version:match 'microsoft' ~= nil
end

local function has_wayland()
  return (vim.env.WAYLAND_DISPLAY or '') ~= ''
    and vim.fn.executable 'wl-copy' == 1
    and vim.fn.executable 'wl-paste' == 1
end

local function has_x11()
  return (vim.env.DISPLAY or '') ~= ''
    and (vim.fn.executable 'xclip' == 1 or vim.fn.executable 'xsel' == 1)
end

local function use_osc52()
  if vim.fn.has 'nvim-0.10' ~= 1 then
    return
  end
  local ok, osc52 = pcall(require, 'vim.ui.clipboard.osc52')
  if not ok then
    return
  end
  vim.g.clipboard = {
    name = 'OSC 52',
    copy = {
      ['+'] = osc52.copy '+',
      ['*'] = osc52.copy '*',
    },
    paste = {
      ['+'] = osc52.paste '+',
      ['*'] = osc52.paste '*',
    },
  }
end

if is_wsl() and vim.fn.executable 'win32yank.exe' == 1 then
  vim.g.clipboard = {
    name = 'win32yank-wsl',
    copy = {
      ['+'] = { 'win32yank.exe', '-i', '--crlf' },
      ['*'] = { 'win32yank.exe', '-i', '--crlf' },
    },
    paste = {
      ['+'] = { 'win32yank.exe', '-o', '--lf' },
      ['*'] = { 'win32yank.exe', '-o', '--lf' },
    },
    cache_enabled = 0,
  }
elseif
  is_wsl()
  and vim.fn.executable 'clip.exe' == 1
  and vim.fn.executable 'powershell.exe' == 1
then
  vim.g.clipboard = {
    name = 'wsl-clip',
    copy = {
      ['+'] = { 'clip.exe' },
      ['*'] = { 'clip.exe' },
    },
    paste = {
      ['+'] = {
        'powershell.exe',
        '-NoLogo',
        '-NoProfile',
        '-Command',
        '[Console]::Out.Write($(Get-Clipboard -Raw).tostring().replace("`r", ""))',
      },
      ['*'] = {
        'powershell.exe',
        '-NoLogo',
        '-NoProfile',
        '-Command',
        '[Console]::Out.Write($(Get-Clipboard -Raw).tostring().replace("`r", ""))',
      },
    },
    cache_enabled = 0,
  }
elseif has_wayland() or has_x11() or ((vim.env.TMUX or '') ~= '' and vim.fn.executable 'tmux' == 1) then
  -- Neovim auto-detects wl-copy, xclip/xsel, or the tmux provider.
else
  -- No display tool. Covers a headless SSH session and herdr, which forwards
  -- OSC 52 from pane programs to the outer terminal (herdr 0.4.7+).
  use_osc52()
end

vim.opt.clipboard = 'unnamedplus'

-- Enable break indent
vim.o.breakindent = true

-- Save undo history
vim.o.undofile = true

-- Case-insensitive searching UNLESS \C or one or more capital letters in the search term
vim.o.ignorecase = true
vim.o.smartcase = true

-- Keep signcolumn on by default
vim.o.signcolumn = 'yes'

-- Decrease update time
vim.o.updatetime = 250

-- Decrease mapped sequence wait time
vim.o.timeoutlen = 300

-- Configure how new splits should be opened
vim.o.splitright = true
vim.o.splitbelow = true

-- Sets how neovim will display certain whitespace characters in the editor.
vim.o.list = true
vim.opt.listchars = { tab = '» ', trail = '·', nbsp = '␣' }

-- Preview substitutions live, as you type!
vim.o.inccommand = 'split'

-- Show which line your cursor is on
vim.o.cursorline = true

-- Minimal number of screen lines to keep above and below the cursor.
vim.o.scrolloff = 10

-- if performing an operation that would fail due to unsaved changes in the buffer (like `:q`),
-- instead raise a dialog asking if you wish to save the current file(s)
vim.o.confirm = true
