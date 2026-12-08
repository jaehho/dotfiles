-- Keymaps load on VeryLazy. LazyVim defaults:
-- https://github.com/LazyVim/LazyVim/blob/main/lua/lazyvim/config/keymaps.lua

-- Navigate by visual lines (includes wrapped lines)
vim.keymap.set({ 'n', 'v' }, 'j', function() return vim.v.count == 0 and 'gj' or 'j' end, { expr = true })
vim.keymap.set({ 'n', 'v' }, 'k', function() return vim.v.count == 0 and 'gk' or 'k' end, { expr = true })
vim.keymap.set('i', '<Down>', '<C-o>gj')
vim.keymap.set('i', '<Up>', '<C-o>gk')

-- Move lines up/down with Alt+j/k
vim.keymap.set('n', '<A-j>', ':m .+1<CR>==', { desc = 'Move line down' })
vim.keymap.set('n', '<A-k>', ':m .-2<CR>==', { desc = 'Move line up' })
vim.keymap.set('v', '<A-j>', ":m '>+1<CR>gv=gv", { desc = 'Move selection down' })
vim.keymap.set('v', '<A-k>', ":m '<-2<CR>gv=gv", { desc = 'Move selection up' })

vim.keymap.set('n', '<Esc>', '<cmd>nohlsearch<CR>')

-- Exit terminal mode with <Esc><Esc>
vim.keymap.set('t', '<Esc><Esc>', '<C-\\><C-n>', { desc = 'Exit terminal mode' })

-- Unified preview toggle (typst/tex/markdown/marimo/python/html)
vim.keymap.set('n', '<leader>tp', function() require('config.preview').toggle() end, { desc = '[T]oggle [P]review' })
-- Off and on again for the marimo notebook <leader>tp opened (config.marimo_follow)
vim.keymap.set('n', '<leader>tf', function() require('config.marimo_follow').toggle() end, { desc = '[T]oggle marimo [F]ollow' })

-- Git worktrees of this repository, and the explorations their branches add
vim.keymap.set('n', '<leader>gw', function() require('config.worktrees').pick() end, { desc = '[G]it [W]orktrees' })

-- Zotero annotation → markdown blockquote at cursor (stock local API :23119)
vim.keymap.set('n', '<leader>zq', function() require('zotero_quotes').pick() end, { desc = 'Zotero Quote' })

-- Agent files (AGENTS.md, CLAUDE.md, local ones) and Claude Code memory across projects (<c-x> deletes, <c-g> toggles full-text grep)
vim.api.nvim_create_user_command('ClaudeMemory', function() require('claude_memory').pick() end, {})
