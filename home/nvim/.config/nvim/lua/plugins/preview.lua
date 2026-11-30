-- Browser markdown preview (GFM, mermaid, KaTeX). Pure Lua; no Node.
return {
  {
    'selimacerbas/mdkite.nvim',
    cmd = 'MdKite',
    ft = 'markdown',
    dependencies = { 'selimacerbas/kitehost.nvim' },
    opts = {
      default_theme = 'dark',
      -- The default, 'takeover', shares one server between nvims, and one
      -- that joins it opens no tab, so a closed tab stays closed.
      instance_mode = 'multi',
    },
  },

  -- lang.markdown's preview plugin, replaced by mdkite.
  { 'iamcco/markdown-preview.nvim', enabled = false },
}
