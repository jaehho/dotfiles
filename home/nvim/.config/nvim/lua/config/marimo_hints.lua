-- Hints in a marimo notebook's buffer from the marimo server that serves
-- it: a sign by each cell for its state, its run time and a line of its
-- result after its def, and marimo's errors as diagnostics. <leader>tp
-- (config.preview) opens the full render, as MdKite does for markdown
-- beside render-markdown.
--
-- They come from marimo's host protocol (marimo 0.26+), a local API for
-- editors: protocols/host/spec.md in marimo's repo. A server publishes a
-- record of its URL and token under hosts-v1/, and a notebook's event stream
-- (server-sent events) gives a snapshot of its cells and results, then each
-- change. Following the stream only reads: it starts no kernel and runs
-- nothing in one.
local M = {}

local ns = vim.api.nvim_create_namespace 'marimo_hints'
local group = vim.api.nvim_create_augroup('marimo_hints', { clear = true })

-- Events arrive in bursts (a run reports each cell); draw once per burst.
local RENDER_DELAY_MS = 30
-- Writing one host record fires several file events; look once they settle.
local DISCOVER_DELAY_MS = 300
local CATALOG_TIMEOUT_S = '5'
local RESULT_WIDTH = 60
local SCAN_LINES = 200
-- Group and other permission bits: a host record must have none (spec,
-- "Local discovery").
local SHARED_BITS = tonumber('077', 8)

local NOTEBOOK_KINDS = 'document,cell,analysis,execution,output,console,variable'
local HEADER_PATTERNS = {
  '^@app%.cell',
  '^@app%.function',
  '^@app%.class_definition',
  '^with app%.setup',
  '^app%._unparsable_cell',
}
local STATUS = {
  running = { '●', 'MarimoHintRunning' },
  queued = { '◌', 'MarimoHintQueued' },
  failed = { '✗', 'MarimoHintFailed' },
  skipped = { '⊘', 'MarimoHintSkipped' },
  outdated = { '~', 'MarimoHintOutdated' },
  succeeded = { '✓', 'MarimoHintOk' },
}
local HIGHLIGHTS = {
  MarimoHintRunning = 'DiagnosticInfo',
  MarimoHintQueued = 'DiagnosticHint',
  MarimoHintFailed = 'DiagnosticError',
  MarimoHintSkipped = 'Comment',
  MarimoHintOutdated = 'DiagnosticWarn',
  MarimoHintOk = 'DiagnosticOk',
  MarimoHintText = 'Comment',
  MarimoHintError = 'DiagnosticError',
}
-- marimo's "information" and "hint" findings are notes, such as a function
-- being importable, and stay out of the diagnostics.
local SEVERITY = {
  error = vim.diagnostic.severity.ERROR,
  warning = vim.diagnostic.severity.WARN,
}

---@class marimo_hints.State
---@field proc vim.SystemObj? curl following the notebook's event stream
---@field discovering boolean
---@field render_pending boolean
---@field order string[] cell ids in file order
---@field cells table<string, table> by cell id
---@field analysis table<string, table> by cell id
---@field executions table<string, table> by execution id
---@field outputs table<string, table> by output id
---@field consoles table<string, table> latest console entry, by execution id
---@field variables table<string, table> by variable id

---@type table<integer, marimo_hints.State>
local buffers = {}

local function new_state()
  return {
    discovering = false,
    render_pending = false,
    order = {},
    cells = {},
    analysis = {},
    executions = {},
    outputs = {},
    consoles = {},
    variables = {},
  }
end

local function is_notebook(buf)
  for _, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, SCAN_LINES, false)) do
    if line:find('marimo.App(', 1, true) then
      return true
    end
  end
  return false
end


---Split server-sent events out of curl's output chunks.
---@param on_event fun(kind: string, data: string)
local function sse_parser(on_event)
  local pending, kind, data = '', nil, {}
  return function(chunk)
    pending = pending .. chunk
    local start = 1
    while true do
      local newline = pending:find('\n', start, true)
      if not newline then
        break
      end
      local line = pending:sub(start, newline - 1):gsub('\r$', '')
      start = newline + 1
      if line == '' then
        if kind then
          on_event(kind, table.concat(data, '\n'))
        end
        kind, data = nil, {}
      elseif line:sub(1, 1) ~= ':' then
        local field, value = line:match '^([^:]*):? ?(.*)$'
        if field == 'event' then
          kind = value
        elseif field == 'data' then
          data[#data + 1] = value
        end
      end
    end
    pending = pending:sub(start)
  end
end

---Follow a host API stream. The token goes to curl on stdin, so it stays
---out of the process list.
---@param curl_args string[]
---@param on_event fun(kind: string, data: string) called on the main loop
---@param on_exit fun() called on the main loop
local function stream(host, path, curl_args, on_event, on_exit)
  local args = { 'curl', '--silent', '--no-buffer', '--fail', '--header', '@-' }
  vim.list_extend(args, curl_args)
  args[#args + 1] = host.url .. path
  local parse = sse_parser(function(kind, data)
    vim.schedule(function()
      on_event(kind, data)
    end)
  end)
  return vim.system(args, {
    stdin = 'Authorization: Bearer ' .. host.token .. '\n',
    stdout = function(_, chunk)
      if chunk then
        parse(chunk)
      end
    end,
  }, function()
    vim.schedule(on_exit)
  end)
end


local function hosts_dir()
  local state = vim.env.XDG_STATE_HOME
  if not state or state == '' then
    state = vim.fn.expand '~/.local/state'
  end
  return state .. '/marimo/hosts-v1'
end

---Host records this user may trust: private to the user and naming a live
---process (spec, "Local discovery").
local function hosts()
  local dir = hosts_dir()
  if not vim.uv.fs_stat(dir) then
    return {}
  end
  local found = {}
  for name, kind in vim.fs.dir(dir) do
    local path = dir .. '/' .. name
    local stat = kind == 'file' and name:match '%.json$' and vim.uv.fs_stat(path)
    if stat and stat.uid == vim.uv.getuid() and bit.band(stat.mode, SHARED_BITS) == 0 then
      local ok, record = pcall(vim.json.decode, table.concat(vim.fn.readfile(path), '\n'))
      if
        ok
        and type(record) == 'table'
        and record.version == 1
        and type(record.url) == 'string'
        and type(record.token) == 'string'
        and type(record.process) == 'table'
        and type(record.process.pid) == 'number'
        and vim.uv.kill(record.process.pid, 0) == 0
      then
        found[#found + 1] = record
      end
    end
  end
  return found
end

---The notebook a host serves at `path`, read from its catalog snapshot.
---@param callback fun(found: table?) called on the main loop
local function find_notebook(host, path, callback)
  local roots, notebooks, live = {}, {}, {}
  local proc
  local curl_args = { '--max-time', CATALOG_TIMEOUT_S }
  proc = stream(host, '/events?kinds=project,notebook,runtime', curl_args, function(kind, data)
    if kind == 'ready' then
      proc:kill 'sigterm'
      return
    end
    local ok, message = pcall(vim.json.decode, data)
    if not ok or type(message) ~= 'table' then
      return
    end
    local record = message[kind]
    if type(record) ~= 'table' then
      return
    elseif kind == 'project' then
      roots[record.id] = record.root
    elseif kind == 'notebook' then
      notebooks[#notebooks + 1] = record
    elseif kind == 'runtime' then
      live[record.notebook_id] = true
    end
  end, function()
    for _, notebook in ipairs(notebooks) do
      local root = roots[notebook.project_id]
      if type(root) == 'string' and type(notebook.path) == 'string' then
        if vim.uv.fs_realpath(root .. '/' .. notebook.path) == path then
          return callback { id = notebook.id, root = root, live = live[notebook.id] == true }
        end
      end
    end
    callback(nil)
  end)
end

---Of the servers that serve one notebook, the one to follow: one running
---its kernel, then one of mine over an agent's (config.preview leaves an
---agent's server alone), then the one serving the deepest folder.
local function better(a, b)
  if a.live ~= b.live then
    return a.live
  end
  if a.by_agent ~= b.by_agent then
    return not a.by_agent
  end
  return #a.root > #b.root
end

local follow

local function discover(buf)
  local state = buffers[buf]
  if not state or state.proc or state.discovering then
    return
  end
  local path = vim.uv.fs_realpath(vim.api.nvim_buf_get_name(buf))
  local candidates = hosts()
  if not path or #candidates == 0 then
    return
  end
  state.discovering = true
  local best, waiting = nil, #candidates
  for _, host in ipairs(candidates) do
    find_notebook(host, path, function(found)
      if found then
        found.host = host
        found.by_agent = require('config.preview').started_by_agent(host.process.pid)
        if not best or better(found, best) then
          best = found
        end
      end
      waiting = waiting - 1
      if waiting == 0 then
        state.discovering = false
        if best and buffers[buf] == state then
          follow(buf, best)
        end
      end
    end)
  end
end


---A result is outdated once its cell's code or a value it read has changed
---(spec, "Variables and result freshness").
local function outdated(state, execution, by_name, seen)
  local cell = state.cells[execution.cell_id]
  if cell and cell.code_fingerprint ~= execution.code_fingerprint then
    return true
  end
  local depends_on = execution.state.depends_on
  for name, revision in pairs(type(depends_on) == 'table' and depends_on or {}) do
    local variable = by_name[name]
    if type(revision) ~= 'table' then
      if variable then
        return true
      end
    elseif
      not variable
      or variable.revision.execution_id ~= revision.execution_id
      or variable.revision.update > revision.update
    then
      return true
    else
      local binder = state.executions[variable.execution_id]
      if binder and not seen[binder.id] then
        seen[binder.id] = true
        if binder.state.status == 'completed' and outdated(state, binder, by_name, seen) then
          return true
        end
      end
    end
  end
  return false
end

local function status_of(state, execution, by_name)
  local s = execution.state
  if s.status ~= 'completed' then
    return s.status
  end
  local kind = type(s.outcome) == 'table' and s.outcome.kind
  if kind == 'skipped' or kind == 'cancelled' then
    return 'skipped'
  elseif kind == 'failed' then
    local cell = state.cells[execution.cell_id]
    local edited = cell and cell.code_fingerprint ~= execution.code_fingerprint
    return edited and 'outdated' or 'failed'
  end
  return outdated(state, execution, by_name, { [execution.id] = true }) and 'outdated' or 'succeeded'
end

local function seconds_of_day(timestamp)
  local h, m, s = tostring(timestamp):match 'T(%d+):(%d+):([%d.]+)'
  return h and (tonumber(h) * 3600 + tonumber(m) * 60 + tonumber(s))
end

local function duration(s)
  local from, to = seconds_of_day(s.started_at), seconds_of_day(s.completed_at)
  if not from or not to then
    return nil
  end
  local elapsed = (to - from) % 86400
  if elapsed < 0.001 then
    return '<1ms'
  elseif elapsed < 1 then
    return ('%dms'):format(math.floor(elapsed * 1000))
  elseif elapsed < 60 then
    return ('%.1fs'):format(elapsed)
  end
  return ('%dm %ds'):format(math.floor(elapsed / 60), math.floor(elapsed % 60))
end

local ENTITIES = { lt = '<', gt = '>', amp = '&', quot = '"', ['#39'] = "'", nbsp = ' ' }
local BLOCK_TAGS = {
  br = true, div = true, p = true, pre = true, li = true, tr = true, table = true,
  h1 = true, h2 = true, h3 = true, h4 = true, h5 = true, h6 = true, blockquote = true,
}

local function first_text_line(html)
  local text = html:gsub('<%s*/?%s*([%w%-]*)[^>]*>', function(tag)
    return BLOCK_TAGS[tag:lower()] and '\n' or ''
  end)
  text = text:gsub('&(#?%w+);', function(name)
    return ENTITIES[name]
  end)
  for line in text:gmatch '[^\n]+' do
    if line:find '%S' then
      return vim.trim(line)
    end
  end
end

---One line for what a cell shows: its text, or what kind of thing it is.
local function media_summary(media)
  if type(media) ~= 'table' or type(media.data) ~= 'string' or media.data == '' then
    return nil
  end
  local mimetype = type(media.mimetype) == 'string' and media.mimetype or ''
  local data = media.data
  if mimetype == 'application/vnd.marimo+mimebundle' then
    local ok, bundle = pcall(vim.json.decode, data)
    if not ok or type(bundle) ~= 'table' then
      return nil
    end
    for kind in pairs(bundle) do
      if kind:match '^image/' then
        return 'image'
      end
    end
    for _, kind in ipairs { 'text/markdown', 'text/html', 'text/plain' } do
      if bundle[kind] then
        return media_summary { mimetype = kind, data = bundle[kind] }
      end
    end
    return nil
  elseif mimetype:match '^image/' then
    return 'image'
  elseif mimetype:find 'vegalite' then
    return 'chart'
  elseif not mimetype:match '^text/' then
    return mimetype:match '/(.*)$'
  end
  for tag in data:gmatch '<marimo%-([%w%-]+)' do
    if tag ~= 'ui-element' then
      local rows = data:match 'data%-total%-rows=[\'"]?(%d+)'
      return rows and ('%s · %s rows'):format(tag, rows) or tag
    end
  end
  return first_text_line(data)
    or (data:find '<img' or data:find '<svg') and 'image'
    or (data:find '<table' and 'table')
    or nil
end

local function console_summary(entry)
  local content = entry and entry.content
  if type(content) ~= 'table' then
    return nil
  elseif content.kind == 'media' then
    return media_summary(content.media)
  end
  local last
  for line in tostring(content.text):gmatch '[^\n]+' do
    if line:find '%S' then
      last = vim.trim(line)
    end
  end
  return last
end

local function truncate(text)
  if vim.fn.strdisplaywidth(text) <= RESULT_WIDTH then
    return text
  end
  return vim.fn.strcharpart(text, 0, RESULT_WIDTH - 1) .. '…'
end


---Each cell's header line (0-based), in file order.
local function header_lines(lines)
  local found = {}
  for i, line in ipairs(lines) do
    for _, pattern in ipairs(HEADER_PATTERNS) do
      if line:find(pattern) then
        found[#found + 1] = i - 1
        break
      end
    end
  end
  return found
end

---The buffer position of a 0-based line and column in a cell's code.
---marimo keeps the code dedented, so the cell's first code line, found
---between its header and the next, anchors it.
local function locate(lines, first, last, code, line, col)
  local code_lines = vim.split(code, '\n', { plain = true })
  for k, text in ipairs(code_lines) do
    if text:find '%S' then
      for l = first, last do
        if vim.trim(lines[l + 1]) == vim.trim(text) then
          local indent = #lines[l + 1]:match '^%s*' - #text:match '^%s*'
          return math.min(l - (k - 1) + line, last), math.max(indent, 0) + col
        end
      end
      break
    end
  end
  return first, 0
end

---The line in a cell's code where an exception was raised, 0-based.
local function error_line(error, cell_id)
  if type(error.range) == 'table' then
    return error.range.start.line, error.range.start.character
  end
  local traceback = type(error.traceback) == 'table' and error.traceback.data
  if type(traceback) ~= 'string' then
    return nil
  end
  local line
  local frame = '__marimo__cell_' .. vim.pesc(cell_id) .. '_%.py", line (%d+)'
  for n in traceback:gsub('<[^>]*>', ''):gmatch(frame) do
    line = tonumber(n) - 1
  end
  return line, 0
end

local function render(buf, state)
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local headers = header_lines(lines)
  -- Until a save, cells added or removed in the buffer leave no way to
  -- pair the server's cells with the buffer's.
  if #headers ~= #state.order then
    vim.diagnostic.reset(ns, buf)
    return
  end

  local by_cell, output_of, by_name = {}, {}, {}
  for _, execution in pairs(state.executions) do
    if type(execution.cell_id) == 'string' then
      by_cell[execution.cell_id] = execution
    end
  end
  for _, output in pairs(state.outputs) do
    output_of[output.execution_id] = output
  end
  for _, variable in pairs(state.variables) do
    if type(variable.revision) == 'table' then
      by_name[variable.name] = variable
    end
  end

  local diagnostics = {}
  local function add(lnum, col, severity, message, code)
    diagnostics[#diagnostics + 1] =
      { lnum = lnum, col = col, severity = severity, message = message, source = 'marimo', code = code }
  end

  for k, id in ipairs(state.order) do
    local first, last = headers[k], (headers[k + 1] or #lines) - 1
    local cell = state.cells[id]
    local code = cell and type(cell.code) == 'string' and cell.code
    local function at(line, col)
      if code and line then
        return locate(lines, first, last, code, line, col or 0)
      end
      return first, 0
    end

    local analysis = state.analysis[id]
    for _, d in ipairs(analysis and analysis.diagnostics or {}) do
      local start = type(d.range) == 'table' and d.range.start or {}
      if SEVERITY[d.severity] then
        local lnum, col = at(start.line, start.character)
        add(lnum, col, SEVERITY[d.severity], d.message, d.kind)
      end
    end

    local execution = by_cell[id]
    if execution then
      local status = status_of(state, execution, by_name)
      local s = execution.state
      local outcome = type(s.outcome) == 'table' and s.outcome or {}
      local chunks = {}
      local took = s.status == 'completed' and duration(s)
      if took then
        chunks[#chunks + 1] = { took, 'MarimoHintText' }
      end
      local result, result_hl = nil, 'MarimoHintText'
      if status == 'failed' then
        local error = type(outcome.error) == 'table' and outcome.error or {}
        result, result_hl = error.name or error.message, 'MarimoHintError'
        if error.kind == 'exception' or type(error.range) == 'table' then
          local lnum, col = at(error_line(error, id))
          local message = error.name and (error.name .. ': ' .. tostring(error.message)) or tostring(error.message)
          add(lnum, col, vim.diagnostic.severity.ERROR, message, error.name)
        end
      elseif status == 'skipped' then
        result = outcome.kind == 'cancelled' and 'cancelled' or outcome.message or outcome.reason
      elseif status == 'succeeded' or status == 'outdated' then
        local output = output_of[execution.id]
        result = media_summary(output and output.media) or console_summary(state.consoles[execution.id])
      end
      if type(result) == 'string' and result ~= '' then
        if #chunks > 0 then
          chunks[#chunks + 1] = { ' · ', 'MarimoHintText' }
        end
        chunks[#chunks + 1] = { truncate(result), result_hl }
      end

      local sign = STATUS[status] or STATUS.queued
      vim.api.nvim_buf_set_extmark(buf, ns, first, 0, { sign_text = sign[1], sign_hl_group = sign[2] })
      if #chunks > 0 then
        local after_header = lines[first + 2] or ''
        local is_def = after_header:match '^def ' or after_header:match '^async def ' or after_header:match '^class '
        local text_line = is_def and first + 1 or first
        table.insert(chunks, 1, { '  ', 'MarimoHintText' })
        vim.api.nvim_buf_set_extmark(buf, ns, text_line, 0, { virt_text = chunks, virt_text_pos = 'eol' })
      end
    end
  end
  vim.diagnostic.set(ns, buf, diagnostics)
end

local function schedule_render(buf)
  local state = buffers[buf]
  if not state or state.render_pending then
    return
  end
  state.render_pending = true
  vim.defer_fn(function()
    state.render_pending = false
    if buffers[buf] == state and vim.api.nvim_buf_is_loaded(buf) then
      render(buf, state)
    end
  end, RENDER_DELAY_MS)
end


local RECORDS = { cell = 'cells', execution = 'executions', output = 'outputs', variable = 'variables' }

local function apply(state, kind, data)
  local ok, message = pcall(vim.json.decode, data)
  if not ok or type(message) ~= 'table' then
    return
  end
  local removed = kind:match '^(%w+)%.removed$'
  if removed == 'console' then
    for execution_id, entry in pairs(state.consoles) do
      if entry.id == message.id then
        state.consoles[execution_id] = nil
      end
    end
  elseif removed and RECORDS[removed] then
    state[RECORDS[removed]][message.id] = nil
  end
  local record = message[kind]
  if type(record) ~= 'table' then
    return
  end
  if kind == 'document' then
    state.order = record.order
  elseif kind == 'analysis' then
    state.analysis = record.cells
  elseif kind == 'console' then
    local latest = state.consoles[record.execution_id]
    if not latest or record.seq >= latest.seq then
      state.consoles[record.execution_id] = record
    end
  elseif RECORDS[kind] then
    state[RECORDS[kind]][record.id] = record
  end
end

local function clear(buf)
  if vim.api.nvim_buf_is_valid(buf) then
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    vim.diagnostic.reset(ns, buf)
  end
end

local function stop(buf)
  local state = buffers[buf]
  local proc = state and state.proc
  if proc then
    state.proc = nil
    proc:kill 'sigterm'
  end
end

function follow(buf, target)
  local state = buffers[buf]
  local curl_args = {
    '--header', 'Marimo-Attachment-Kind: editor',
    '--header', 'Marimo-Attachment-Name: nvim',
  }
  local path = ('/notebooks/%s/events?kinds=%s'):format(target.id, NOTEBOOK_KINDS)
  local proc
  proc = stream(target.host, path, curl_args, function(kind, data)
    if state.proc == proc then
      apply(state, kind, data)
      schedule_render(buf)
    end
  end, function()
    -- A stream that ends by itself means its server stopped; a new server
    -- writes a new record, which the watch on hosts-v1 picks up.
    if buffers[buf] == state and state.proc == proc then
      buffers[buf] = new_state()
      clear(buf)
    end
  end)
  state.proc = proc
end


local function track(buf)
  if buffers[buf] or not is_notebook(buf) then
    return
  end
  buffers[buf] = new_state()
  discover(buf)
end

local function untrack(buf)
  stop(buf)
  buffers[buf] = nil
end

local watcher
local function watch_hosts()
  if watcher or not vim.uv.fs_stat(hosts_dir()) then
    return
  end
  watcher = vim.uv.new_fs_event()
  local pending = false
  watcher:start(hosts_dir(), {}, function()
    if pending then
      return
    end
    pending = true
    vim.defer_fn(function()
      pending = false
      for buf in pairs(buffers) do
        discover(buf)
      end
    end, DISCOVER_DELAY_MS)
  end)
end

function M.setup()
  local function link_highlights()
    for name, target in pairs(HIGHLIGHTS) do
      vim.api.nvim_set_hl(0, name, { link = target, default = true })
    end
  end
  link_highlights()
  vim.api.nvim_create_autocmd('ColorScheme', { group = group, callback = link_highlights })

  vim.api.nvim_create_autocmd('FileType', {
    group = group,
    pattern = 'python',
    desc = 'marimo hints: follow the server that serves this notebook',
    callback = function(args)
      watch_hosts()
      track(args.buf)
    end,
  })
  vim.api.nvim_create_autocmd('BufWritePost', {
    group = group,
    pattern = '*.py',
    desc = 'marimo hints: look again for a server, or a notebook just written',
    callback = function(args)
      watch_hosts()
      if buffers[args.buf] then
        discover(args.buf)
      else
        track(args.buf)
      end
    end,
  })
  vim.api.nvim_create_autocmd({ 'TextChanged', 'InsertLeave' }, {
    group = group,
    callback = function(args)
      if buffers[args.buf] and buffers[args.buf].proc then
        schedule_render(args.buf)
      end
    end,
  })
  vim.api.nvim_create_autocmd('BufUnload', {
    group = group,
    callback = function(args)
      untrack(args.buf)
    end,
  })
  vim.api.nvim_create_autocmd('VimLeavePre', {
    group = group,
    callback = function()
      for buf in pairs(buffers) do
        stop(buf)
      end
    end,
  })

  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].filetype == 'python' then
      watch_hosts()
      track(buf)
    end
  end
end

---What the hints for a buffer rest on, for checking them.
function M.state(buf)
  return buffers[buf == 0 and vim.api.nvim_get_current_buf() or buf]
end

return M
