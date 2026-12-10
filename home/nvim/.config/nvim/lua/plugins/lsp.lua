-- LSP / format / treesitter / completion overrides on top of LazyVim.

---Obsidian lets a [[link]] name a note that is not written yet, so marksman's
---"Link to non-existent document" on a wiki-link is noise. A [text](path) link
---to a missing file is a real mistake and keeps its diagnostic.
---@param bufnr integer
---@param diagnostic lsp.Diagnostic
---@return boolean
local function is_unwritten_wikilink(bufnr, diagnostic)
  if not diagnostic.message:find '^Link to non%-existent document' then
    return false
  end
  local start = diagnostic.range.start
  local line = vim.api.nvim_buf_get_lines(bufnr, start.line, start.line + 1, false)[1] or ''
  local ok, col = pcall(vim.str_byteindex, line, 'utf-16', start.character)
  return ok and line:sub(col + 1, col + 2) == '[['
end

-- Cells of the `└──── ` the virtual_lines handler draws before a message.
local VIRT_LINES_CONNECTOR_WIDTH = 6
-- Narrowest message in a 'nowrap' window, where a far-right diagnostic
-- would otherwise get one word a row.
local VIRT_LINES_NOWRAP_MIN_WIDTH = 20

return {
  {
    'neovim/nvim-lspconfig',
    opts = {
      -- Ghosts on their own rows instead of eol virtual_text (which
      -- hard-cuts at the window edge). Stock virt_lines are cut at the
      -- window edge too, and where 'wrap' is on Neovim 0.13 continues them
      -- mid-word at the text's left edge. So format wraps each message at
      -- words to the room after the handler's indent: the diagnostic's
      -- screen column, on its own screen row when the line wraps, and the
      -- connector. Past a 'nowrap' window's edge, text is cut (0.12) or
      -- scrolled to (0.13), not broken. The handler puts each \n-separated
      -- line under the last.
      diagnostics = {
        virtual_text = false,
        virtual_lines = {
          format = function(diagnostic)
            local win = vim.api.nvim_get_current_win()
            if vim.api.nvim_win_get_buf(win) ~= diagnostic.bufnr then
              local shown = vim.fn.bufwinid(diagnostic.bufnr)
              win = shown ~= -1 and shown or vim.fn.win_findbuf(diagnostic.bufnr)[1] or win
            end
            local text_width = vim.api.nvim_win_get_width(win) - vim.fn.getwininfo(win)[1].textoff
            local col = vim.api.nvim_buf_call(diagnostic.bufnr, function()
              return vim.fn.virtcol { diagnostic.lnum + 1, diagnostic.col + 1 } - 1
            end)
            local start = math.max(col, 0) + VIRT_LINES_CONNECTOR_WIDTH
            local width
            if vim.wo[win].wrap and text_width > 0 then
              width = text_width - start % text_width
            else
              width = math.max(VIRT_LINES_NOWRAP_MIN_WIDTH, text_width - start)
            end
            local lines, cur = {}, ''
            for word in diagnostic.message:gmatch '%S+' do
              if cur == '' then
                cur = word
              elseif #cur + 1 + #word <= width then
                cur = cur .. ' ' .. word
              else
                lines[#lines + 1] = cur
                cur = word
              end
            end
            if cur ~= '' then
              lines[#lines + 1] = cur
            end
            return table.concat(lines, '\n')
          end,
        },
      },
      servers = {
        bashls = {},
        -- Off until Neovim wraps Copilot's ghost text: it draws a suggestion
        -- that replaces text from the line's start as overlay virtual text,
        -- which is cut at the window edge (neovim#42841, dotfiles#39).
        -- Without this, mason-lspconfig still starts the installed server.
        copilot = { enabled = false },
        marksman = {
          handlers = {
            ['textDocument/publishDiagnostics'] = function(err, result, ctx)
              local bufnr = result and vim.uri_to_bufnr(result.uri)
              if bufnr and vim.api.nvim_buf_is_loaded(bufnr) then
                result.diagnostics = vim.tbl_filter(function(diagnostic)
                  return not is_unwritten_wikilink(bufnr, diagnostic)
                end, result.diagnostics)
              end
              vim.lsp.diagnostic.on_publish_diagnostics(err, result, ctx)
            end,
          },
        },
        -- Arch ships qmlls as qmlls6 (qt6-declarative). mason = false keeps
        -- LazyVim from installing mason's qmlls, a Qt nightly build: qmlls
        -- should match the Qt that Quickshell runs on, whose import paths
        -- Quickshell writes into each shell's .qmlls.ini.
        qmlls = { cmd = { 'qmlls6' }, mason = false },
        rust_analyzer = {},
        tinymist = {},
        ty = {},
      },
    },
  },

  {
    'stevearc/conform.nvim',
    optional = true,
    opts = function(_, opts)
      opts.formatters_by_ft = opts.formatters_by_ft or {}
      -- markdown formatters stay LazyVim lang.markdown stock
      -- (prettier + markdownlint-cli2 + markdown-toc).
      -- markdownlint config is per project (.markdownlint.yaml).
      opts.formatters_by_ft.lua = { 'stylua' }
      opts.formatters_by_ft.python = { 'ruff_organize_imports', 'ruff_format' }
      opts.formatters_by_ft.sh = { 'shfmt' }
      opts.formatters_by_ft.bash = { 'shfmt' }
      opts.formatters_by_ft.typst = { 'typstyle' }
    end,
  },

  {
    'saghen/blink.cmp',
    optional = true,
    opts = {
      keymap = {
        -- 'default' preset: <c-y> accept, <c-n>/<c-p> select, <c-space> docs
        preset = 'default',
      },
      appearance = {
        nerd_font_variant = 'mono',
      },
      fuzzy = { implementation = 'prefer_rust_with_warning' },
      signature = {
        enabled = true,
        window = { show_documentation = false },
      },
    },
  },

  {
    'nvim-treesitter/nvim-treesitter',
    opts = function(_, opts)
      opts.ensure_installed = opts.ensure_installed or {}
      vim.list_extend(opts.ensure_installed, vim.g.ts_parsers or {})
    end,
  },

  { -- Install or update with :MasonToolsUpdateSync.
    -- run_on_start off: a startup install would run on every nvim launch,
    -- headless `+qa` included.
    'WhoIsSethDaniel/mason-tool-installer.nvim',
    dependencies = { 'mason-org/mason.nvim' },
    opts = {
      run_on_start = false,
      ensure_installed = {
        'bash-language-server',
        'copilot-language-server',
        'lua-language-server',
        'marksman',
        'ty',
        'rust-analyzer',
        'tinymist',
        'debugpy',
        'ruff',
        'stylua',
        'shfmt',
        'typstyle',
      },
    },
  },

  { -- Debug adapter protocol (Python) — maps come from extras.dap.core
    'mfussenegger/nvim-dap-python',
    dependencies = {
      'mfussenegger/nvim-dap',
      {
        -- debugpy is in mason-tool-installer; do not start a second install here.
        'jay-babu/mason-nvim-dap.nvim',
        opts = { ensure_installed = { 'debugpy' }, automatic_installation = false },
      },
    },
    config = function()
      local mason_debugpy = vim.fn.stdpath 'data' .. '/mason/packages/debugpy/venv/bin/python'
      local dap_python = require 'dap-python'
      dap_python.setup(mason_debugpy)
      dap_python.resolve_python = function()
        local root = vim.fs.root(0, { 'pyproject.toml', '.venv' })
        if root and vim.uv.fs_stat(root .. '/.venv/bin/python') then
          return root .. '/.venv/bin/python'
        end
        return vim.fn.exepath 'python3'
      end
    end,
  },
}
