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

---Copilot sends each inline suggestion with a range that starts at the line's
---start, and Neovim draws any suggestion with a nonempty range as 'overlay'
---ghost text, which is cut at the window edge instead of wrapping
---(neovim#42841). When the suggestion replaces nothing to the right of where
---its ghost text starts, 'inline' draws the same text and wraps with the line.
---Remove once Neovim wraps or stops using overlay for such ranges.
local function wrap_inline_completion()
  require 'vim.lsp.inline_completion'
  local Completor = require('vim.lsp._capability').all.inline_completion
  local namespace = vim.api.nvim_create_namespace 'nvim.lsp.inline_completion'
  local show = Completor.show
  Completor.show = function(self, ...)
    show(self, ...)
    local range = self.current and self.current.range
    local mark = vim.api.nvim_buf_get_extmarks(self.bufnr, namespace, 0, -1, { details = true, limit = 1 })[1]
    if not (range and mark) then
      return
    end
    local id, row, col, details = unpack(mark)
    local _, _, end_row, end_col = range:to_extmark()
    if details.virt_text_pos == 'overlay' and end_row == row and end_col <= col then
      vim.api.nvim_buf_set_extmark(self.bufnr, namespace, row, col, {
        id = id,
        virt_text = details.virt_text,
        virt_lines = details.virt_lines,
        virt_text_pos = 'inline',
        hl_mode = details.hl_mode,
      })
    end
  end
end

return {
  {
    'neovim/nvim-lspconfig',
    init = wrap_inline_completion,
    opts = {
      -- Ghosts on their own rows instead of eol virtual_text (which
      -- hard-cuts at the window edge). Stock virt_lines also trunc at the
      -- window edge (no wrap until neovim#41369), so wrap in format and
      -- let the handler split on \n.
      diagnostics = {
        virtual_text = false,
        virtual_lines = {
          format = function(diagnostic)
            local width = math.max(20, vim.api.nvim_win_get_width(0) - 12)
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
