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

-- One uv pip install per interpreter so edit --watch has real file events.
local watchdog_checked = {}
local function ensure_watchdog(py)
  if watchdog_checked[py] then
    return
  end
  watchdog_checked[py] = true
  local probe = vim.system({
    py,
    '-c',
    "import importlib.util, sys; sys.exit(0 if importlib.util.find_spec('watchdog') else 1)",
  }):wait()
  if probe.code == 0 then
    return
  end
  local install = vim.system({ 'uv', 'pip', 'install', '--python', py, 'watchdog' }):wait()
  if install.code == 0 then
    vim.notify('watchdog installed for marimo --watch', vim.log.levels.INFO)
  else
    vim.notify('watchdog install failed; marimo --watch will poll', vim.log.levels.WARN)
  end
end

-- marimo discovery uses the local server registry
-- (~/.local/state/marimo/servers). marimo only registers servers started
-- with --no-token; that is also what keeps ?file= URLs free of a login
-- page. Open is not a toggle: each use reveals the notebook in an
-- existing window, or opens one.
local function marimo_servers_dir()
  local state = vim.env.XDG_STATE_HOME
  if state and state ~= '' then
    return state .. '/marimo/servers'
  end
  return vim.fn.expand '~/.local/state/marimo/servers'
end

-- A coding agent's commands inherit a variable naming the agent, which
-- the server keeps even after the agent's shell is gone: AI_AGENT (a
-- cross-agent convention Claude Code sets), CLAUDECODE, and Codex's
-- CODEX_THREAD_ID. An agent's test server is its own, so <leader>tp
-- leaves it alone and starts or reuses one of mine.
local AGENT_VARIABLES = { 'AI_AGENT', 'CLAUDECODE', 'CODEX_THREAD_ID' }

local function started_by_agent(pid)
  local file = io.open(('/proc/%d/environ'):format(pid), 'rb')
  if not file then
    return false
  end
  local environ = '\0' .. file:read '*a'
  file:close()
  for _, name in ipairs(AGENT_VARIABLES) do
    if environ:find('\0' .. name .. '=', 1, true) then
      return true
    end
  end
  return false
end

local function marimo_registry()
  local entries = {}
  for name, kind in vim.fs.dir(marimo_servers_dir()) do
    if kind == 'file' and name:match '%.json$' then
      local path = marimo_servers_dir() .. '/' .. name
      local lines = vim.fn.readfile(path)
      local ok, data = pcall(vim.json.decode, table.concat(lines, '\n'))
      if ok and type(data) == 'table' and type(data.port) == 'number' and type(data.pid) == 'number' then
        if vim.uv.kill(data.pid, 0) == 0 and not started_by_agent(data.pid) then
          entries[#entries + 1] = data
        end
      end
    end
  end
  return entries
end

local function marimo_url_host(host)
  if not host or host == '*' or host == '0.0.0.0' or host == '::' or host == '' then
    return '127.0.0.1'
  end
  if host:find ':' and not host:find '^%[' then
    return '[' .. host .. ']'
  end
  return host
end

-- What the server serves, from the registered pid: directory operand of
-- `marimo edit [NAME]` or `marimo run [NAME]`, or the single file.
-- Registry entries do not carry a root, and the workspace_files API wants
-- a skew-protection token. The subcommand must follow the marimo (or
-- marimo-writelog) token, so the `run` of a `uv run` wrapper is not
-- taken for it.
local function marimo_workspace_root(server)
  local proc = '/proc/' .. server.pid
  local fd = vim.uv.fs_open(proc .. '/cmdline', 'r', 0)
  if not fd then
    return nil
  end
  -- /proc files report size 0; read a fixed cap.
  local data = vim.uv.fs_read(fd, 65536, 0) or ''
  vim.uv.fs_close(fd)
  local tokens = vim.split((data:gsub('%z', ' ')), '%s+', { trimempty = true })
  local cwd = vim.uv.fs_realpath(proc .. '/cwd') or ''

  local name
  for i, t in ipairs(tokens) do
    local prev = tokens[i - 1] or ''
    if (t == 'edit' or t == 'run') and (prev:match 'marimo$' or prev:match 'marimo%-writelog$') then
      local j = i + 1
      while j <= #tokens do
        local a = tokens[j]
        if a:sub(1, 1) ~= '-' then
          name = a
          break
        end
        if not a:match '^%-%-%w+=' then
          local takes_value = a == '-p'
            or a == '--port'
            or a == '--host'
            or a == '--proxy'
            or a == '--base-url'
            or a == '--token-password'
            or a == '--token-password-file'
            or a == '--allow-origins'
            or a == '--session-ttl'
          if takes_value then
            j = j + 1
          end
        end
        j = j + 1
      end
      break
    end
  end

  if not name then
    return cwd, nil
  end
  local abs = name:sub(1, 1) == '/' and vim.fs.normalize(name) or vim.fs.normalize(cwd .. '/' .. name)
  local st = vim.uv.fs_stat(abs)
  if st and st.type == 'directory' then
    return abs, nil
  end
  return nil, abs
end

-- A registered marimo server that covers src, deepest root first.
local function find_marimo_workspace(src)
  src = vim.fs.normalize(src)
  local best, best_score = nil, -1
  for _, server in ipairs(marimo_registry()) do
    local root, only_file = marimo_workspace_root(server)
    local score = -1
    local file_key = src
    if only_file then
      if only_file == src then
        score = 1
      end
    elseif root and (src == root or vim.startswith(src, root .. '/')) then
      score = #root
      file_key = src:sub(#root + 2)
      if file_key == '' then
        file_key = src
      end
    end
    if score > best_score then
      best_score = score
      best = {
        pid = server.pid,
        version = server.version,
        host = server.host,
        port = server.port,
        base_url = server.base_url or '',
        root = root or '',
        file_key = file_key,
      }
    end
  end
  return best
end

-- One server per project, which every notebook in it opens on. It
-- serves the project's notebooks/ when the notebook is in it, as
-- `marimo run notebooks/` did, so a ?file= link resolves from there;
-- otherwise the project root.
local function marimo_serve_dir(src)
  local root = vim.fs.root(src, { 'pyproject.toml', '.venv' }) or vim.fs.dirname(src)
  local notebooks = root .. '/notebooks'
  if vim.startswith(src, notebooks .. '/') then
    return root, notebooks
  end
  return root, root
end

-- tmux panes of the servers <leader>tp started, by the folder they
-- serve. A server stops when nvim quits or when its pane is stopped or
-- killed by hand; killing a pane that is already gone does nothing.
local spawned = {}

-- marimo writes its registry entry about 3 s after launch (2.85 s
-- measured), later on a cold cache, so the wait polls on a timer
-- instead of blocking the editor. A folder whose server is still
-- starting gets no second one from a repeated <leader>tp.
local MARIMO_POLL_MS = 200
local MARIMO_START_TIMEOUT_MS = 30000
-- config.marimo_follow waits as long for the server's host record.
M.MARIMO_POLL_MS = MARIMO_POLL_MS
M.MARIMO_START_TIMEOUT_MS = MARIMO_START_TIMEOUT_MS
local starting = {}

vim.api.nvim_create_autocmd('VimLeavePre', {
  callback = function()
    for _, pane in pairs(spawned) do
      vim.system({ 'tmux', 'kill-pane', '-t', pane }):wait()
    end
  end,
})

-- Open the notebook in the marimo-notebooks window (home/laptop), a
-- Firefox of its own that brings forward the tab already showing it,
-- matched on server and file since marimo rewrites its other query
-- parameters, or opens a new one. Without it, or when it fails,
-- xdg-open opens a tab in the default browser. marimo-view
-- (home/laptop) is an unused WebKit experiment.
local function show_marimo(server, src)
  local host = marimo_url_host(server.host)
  local file = server.file_key or src
  local url = ('http://%s:%d%s/?file=%s'):format(
    host,
    server.port,
    server.base_url or '',
    vim.uri_encode(file, true)
  )
  local function xdg_open()
    vim.fn.jobstart({ 'xdg-open', url }, { detach = true })
  end
  if vim.fn.executable 'marimo-notebooks' == 1 then
    vim.system({ 'marimo-notebooks', url }, { text = true }, function(out)
      if out.code ~= 0 then
        vim.schedule(xdg_open)
      end
    end)
  else
    xdg_open()
  end
  return url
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
      local src = vim.api.nvim_buf_get_name(buf)
      local root, dir = marimo_serve_dir(src)

      -- Any live server that serves this notebook, ours or one started in
      -- a terminal: open the notebook there. <leader>tp never stops one.
      local server = find_marimo_workspace(src)
      if server then
        require('config.marimo_follow').start(buf, server, show_marimo(server, src))
        vim.notify(('Opened in marimo workspace :%d'):format(server.port), vim.log.levels.INFO)
        return
      end

      local venv_marimo = root .. '/.venv/bin/marimo'
      local marimo_bin = vim.uv.fs_stat(venv_marimo) and venv_marimo or 'marimo'
      local venv_python = root .. '/.venv/bin/python'
      local py = vim.uv.fs_stat(venv_python) and venv_python or 'python3'
      ensure_watchdog(py)
      -- edit --watch: on an nvim save, the editor patches the changed
      -- cells in place and runs them and their dependents
      -- (watcher_on_save), where run mode reloaded the whole page. Edit
      -- mode can write the file: :w or Ctrl-S in the tab, the app
      -- settings, and code_mode edits save (autosave is off).
      -- marimo-writelog (home/bin) logs each write and what triggered it
      -- to ~/.cache/marimo/logs/notebook-writes.log; without it, or
      -- without a project venv, plain marimo runs.
      -- --no-token registers the server; --headless stops marimo opening
      -- its own tab at the bare root URL, since show_marimo opens one.
      -- It runs from the project root, as
      -- `uv run marimo edit notebooks/` from a terminal would.
      local writelog = vim.fn.exepath 'marimo-writelog'
      local marimo_cmd = vim.fn.shellescape(marimo_bin)
      if writelog ~= '' and vim.uv.fs_stat(venv_marimo) then
        marimo_cmd = vim.fn.shellescape(venv_python) .. ' ' .. vim.fn.shellescape(writelog)
      end
      local cmd = marimo_cmd .. ' edit --watch --no-token --headless ' .. vim.fn.shellescape(dir)
      if starting[dir] then
        vim.notify('marimo is still starting', vim.log.levels.INFO)
        return
      end
      local result = vim.system {
        'tmux', 'split-window', '-v', '-d', '-l', '10', '-c', root,
        '-P', '-F', '#{pane_id}', cmd,
      }:wait()
      spawned[dir] = vim.trim(result.stdout or '')
      starting[dir] = true
      vim.notify('Starting marimo…', vim.log.levels.INFO)
      local waited = 0
      local timer = vim.uv.new_timer()
      timer:start(MARIMO_POLL_MS, MARIMO_POLL_MS, vim.schedule_wrap(function()
        if timer:is_closing() then
          return
        end
        waited = waited + MARIMO_POLL_MS
        local started = find_marimo_workspace(src)
        if started or waited >= MARIMO_START_TIMEOUT_MS then
          timer:close()
          starting[dir] = nil
        end
        if started then
          require('config.marimo_follow').start(buf, started, show_marimo(started, src))
          vim.notify(('Opened in marimo workspace :%d'):format(started.port), vim.log.levels.INFO)
        elseif waited >= MARIMO_START_TIMEOUT_MS then
          vim.notify(
            ('marimo has not registered after %d s; see its tmux pane'):format(MARIMO_START_TIMEOUT_MS / 1000),
            vim.log.levels.WARN
          )
        end
      end))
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
