-- Browser markdown preview (GFM, mermaid, KaTeX). Pure Lua; no Node.
-- Commands match iamcco's start/stop/refresh names but there is no
-- Toggle; config/preview.lua tracks session state via the hooks below.
return {
  {
    'selimacerbas/markdown-preview.nvim',
    -- Distinct from iamcco/markdown-preview.nvim (lang.markdown); lazy keys
    -- by the trailing name and would otherwise merge the two. Custom name
    -- means opts needs an explicit main (README: "Lua module not found").
    name = 'markdown-preview-selimacerbas',
    main = 'mdkite',
    cmd = { 'MarkdownPreview', 'MarkdownPreviewRefresh', 'MarkdownPreviewStop' },
    ft = 'markdown',
    dependencies = { 'selimacerbas/live-server.nvim' },
    opts = {
      default_theme = 'dark',
      -- The default, 'takeover', shares one server between nvims, and one
      -- that joins it opens no tab, so a closed tab stays closed.
      instance_mode = 'multi',
      hooks = {
        on_start = function() vim.g.markdown_preview_on = true end,
        on_stop = function() vim.g.markdown_preview_on = false end,
      },
    },
  },

  { 'iamcco/markdown-preview.nvim', enabled = false },
}
