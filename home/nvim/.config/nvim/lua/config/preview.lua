-- Unified preview toggle: dispatches by filetype (typst, tex, markdown, marimo, python, html).
-- Typst/TeX PDF-in-zathura is gone; typst-preview and vimtex own those.
local M = {}

local function is_marimo_notebook()
  local markers = {
    'import marimo',
    'from marimo',
    '__generated_with',
    'marimo.App',
    '@app.cell',
  }
  local lines = vim.api.nvim_buf_get_lines(0, 0, 200, false)
  for _, line in ipairs(lines) do
    for _, m in ipairs(markers) do
      if line:find(m, 1, true) then
        return true
      end
    end
  end
  return false
end

-- How long config.marimo_follow retries a server that has registered but
-- not yet written its host record.
M.MARIMO_POLL_MS = 200
M.MARIMO_START_TIMEOUT_MS = 30000

-- marimo-notebooks (home/laptop) takes a marimo:/// link to the notebook,
-- finds the server that serves its checkout or starts one (marimo-servers:
-- a systemd user unit per served folder, stopped once idle, never one
-- started by hand), opens the notebook in its Firefox window, and prints
-- the server as JSON before it opens the tab. When only the window fails,
-- xdg-open opens the page in the default browser. MARIMO_SERVERS_QUIET
-- leaves the progress to this notify instead of a desktop notice.
-- marimo-view (home/laptop) is an unused WebKit experiment.
local function open_marimo(buf, src)
  if vim.fn.executable 'marimo-notebooks' == 0 then
    vim.notify('marimo: marimo-notebooks (home/laptop) is not installed here', vim.log.levels.WARN)
    return
  end
  local link = vim.uri_from_fname(src):gsub('^file:', 'marimo:')
  vim.notify('Opening in marimo…', vim.log.levels.INFO)
  local opts = { text = true, env = { MARIMO_SERVERS_QUIET = '1' } }
  vim.system({ 'marimo-notebooks', link }, opts, function(out)
    vim.schedule(function()
      local ok, server = pcall(vim.json.decode, (out.stdout or ''):match '^[^\n]*')
      if not ok or type(server) ~= 'table' or type(server.url) ~= 'string' then
        vim.notify('marimo: ' .. vim.trim(out.stderr or ''), vim.log.levels.WARN)
        return
      end
      if out.code ~= 0 then
        vim.fn.jobstart({ 'xdg-open', server.url }, { detach = true })
      end
      require('config.marimo_follow').start(buf, server, server.url)
      vim.notify(('Opened in marimo workspace :%d'):format(server.port), vim.log.levels.INFO)
    end)
  end)
end

function M.toggle()
  local ft = vim.bo.filetype

  if ft == 'typst' then
    vim.cmd 'TypstPreviewToggle'
  elseif ft == 'tex' then
    -- vimtex continuous compile; <localLeader>lv opens the PDF viewer
    vim.cmd 'VimtexCompile'
  elseif ft == 'markdown' then
    vim.cmd 'MdKite toggle'
  elseif ft == 'python' then
    if is_marimo_notebook() then
      local buf = vim.api.nvim_get_current_buf()
      open_marimo(buf, vim.api.nvim_buf_get_name(buf))
    else
      local dap = require 'dap'
      if dap.session() then
        dap.terminate()
        require('dapui').close()
        vim.notify('Debug stopped', vim.log.levels.INFO)
        return
      end
      dap.run {
        type = 'python',
        request = 'launch',
        name = 'tp: Launch file',
        program = '${file}',
        console = 'integratedTerminal',
      }
    end
  elseif ft == 'html' then
    local src = vim.api.nvim_buf_get_name(0)
    vim.fn.jobstart({ 'xdg-open', src }, { detach = true })
  else
    vim.notify('No preview for filetype: ' .. ft, vim.log.levels.WARN)
  end
end

return M
