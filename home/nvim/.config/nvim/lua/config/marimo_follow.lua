-- The notebook's tab in the marimo-notebooks window (home/laptop) follows
-- the cursor: when the cursor moves into another cell, the tab's address
-- gets #cell-<cell id>, and Firefox scrolls to the element marimo gives
-- that id, without reloading the page (dotfiles#119). <leader>tp starts it
-- for a buffer; <leader>tf turns it off and on again.
--
-- The cell ids come from marimo's host protocol (marimo 0.26+), a local API
-- for editors: protocols/host/spec.md in marimo's repo. A server publishes a
-- record of its URL and token under hosts-v1/, and a notebook's event stream
-- (server-sent events) gives its cells' ids in document order, then the new
-- order after each change. The stream only reads.
local M = {}

local group = vim.api.nvim_create_augroup('marimo_follow', { clear = true })

-- A jump waits until the cursor rests, so holding j across cells makes one.
local SETTLE_MS = 100
local CATALOG_TIMEOUT_S = '5'
-- Group and other permission bits: a host record must have none (spec,
-- "Local discovery").
local SHARED_BITS = tonumber('077', 8)
local WINDOW = 'marimo-notebooks'

local HEADER_PATTERNS = {
  '^@app%.cell',
  '^@app%.function',
  '^@app%.class_definition',
  '^with app%.setup',
  '^app%._unparsable_cell',
}
local FOOTER_PATTERN = '^if __name__'

---Per buffer: the server and page address <leader>tp opened, whether
---following is on, the stream, the server's cell order and the cell shown.
local buffers = {}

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

---The host record of the server process `pid`, if it is one this user may
---trust: private to the user and naming a live process (spec, "Local
---discovery"). Servers before marimo 0.26 write none.
local function host_record(pid)
  local dir = hosts_dir()
  if not vim.uv.fs_stat(dir) then
    return nil
  end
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
        and record.process.pid == pid
        and vim.uv.kill(pid, 0) == 0
      then
        return record
      end
    end
  end
  return nil
end

---The id of the notebook a host serves at `path`, read from its catalog
---snapshot.
---@param callback fun(id: string?) called on the main loop
local function find_notebook(host, path, callback)
  local roots, notebooks = {}, {}
  local proc
  proc = stream(host, '/events?kinds=project,notebook', { '--max-time', CATALOG_TIMEOUT_S }, function(kind, data)
    if kind == 'ready' then
      proc:kill 'sigterm'
      return
    end
    local ok, message = pcall(vim.json.decode, data)
    local record = ok and type(message) == 'table' and message[kind]
    if type(record) ~= 'table' then
      return
    elseif kind == 'project' then
      roots[record.id] = record.root
    elseif kind == 'notebook' then
      notebooks[#notebooks + 1] = record
    end
  end, function()
    for _, notebook in ipairs(notebooks) do
      local root = roots[notebook.project_id]
      if type(root) == 'string' and type(notebook.path) == 'string' then
        if vim.uv.fs_realpath(root .. '/' .. notebook.path) == path then
          return callback(notebook.id)
        end
      end
    end
    callback(nil)
  end)
end

---The 1-based index of the cell holding 0-based `line`, or nil above the
---first cell and in the `if __name__` block, and the buffer's cell count.
local function cell_at(buf, line)
  local index, count = nil, 0
  for i, text in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
    if text:find(FOOTER_PATTERN) then
      if i - 1 <= line then
        index = nil
      end
      break
    end
    for _, pattern in ipairs(HEADER_PATTERNS) do
      if text:find(pattern) then
        count = count + 1
        if i - 1 <= line then
          index = count
        end
        break
      end
    end
  end
  return index, count
end

---Load the cell's address in the notebook's tab, which stays where it is
---in the window and does not take focus; nothing happens without one.
local function show_cell(state, cell_id)
  local url = state.page .. '#cell-' .. cell_id
  vim.system({ 'tabctl', '--instance', WINDOW, 'goto', url, '--match-param', 'file' }, { text = true })
end

---Show the cell under the cursor, when it is another cell than the one
---shown and the buffer's cells pair with the server's. Until a save, cells
---added or removed in the buffer leave no way to pair them.
local function follow_cursor(buf)
  local state = buffers[buf]
  if not state or not state.on or not state.order or buf ~= vim.api.nvim_get_current_buf() then
    return
  end
  local index, count = cell_at(buf, vim.api.nvim_win_get_cursor(0)[1] - 1)
  if not index or count ~= #state.order then
    return
  end
  local cell_id = state.order[index]
  if cell_id ~= state.shown then
    state.shown = cell_id
    show_cell(state, cell_id)
  end
end

local function stop(state)
  if state.timer then
    state.timer:close()
    state.timer = nil
  end
  local proc = state.proc
  state.proc, state.order, state.shown = nil, nil, nil
  if proc then
    proc:kill 'sigterm'
  end
end

local function attach(buf, state)
  local host = host_record(state.server.pid)
  if not host then
    vim.notify('marimo follow: this server has no host record (marimo 0.26+ writes one)', vim.log.levels.WARN)
    return
  end
  local path = vim.uv.fs_realpath(vim.api.nvim_buf_get_name(buf))
  find_notebook(host, path, function(id)
    if buffers[buf] ~= state or not state.on then
      return
    end
    if not id then
      vim.notify('marimo follow: the server does not list this notebook', vim.log.levels.WARN)
      return
    end
    local curl_args = {
      '--header', 'Marimo-Attachment-Kind: editor',
      '--header', 'Marimo-Attachment-Name: nvim follow',
    }
    local proc
    proc = stream(host, ('/notebooks/%s/events?kinds=document'):format(id), curl_args, function(kind, data)
      if state.proc ~= proc or kind ~= 'document' then
        return
      end
      local ok, message = pcall(vim.json.decode, data)
      local document = ok and type(message) == 'table' and message.document
      if type(document) == 'table' and type(document.order) == 'table' then
        state.order = document.order
        follow_cursor(buf)
      end
    end, function()
      -- A stream that ends by itself means its server stopped.
      if state.proc == proc then
        stop(state)
        state.on = false
        vim.notify('marimo follow: the server stopped', vim.log.levels.INFO)
      end
    end)
    state.proc = proc
  end)
end

---Follow the cursor in `buf` on the page <leader>tp opened, `page` on
---`server` (an entry of marimo's server registry, with its pid).
function M.start(buf, server, page)
  if vim.fn.executable(WINDOW) == 0 then
    return
  end
  local state = buffers[buf]
  if state then
    if state.on and state.page == page and state.server.pid == server.pid then
      return
    end
    stop(state)
  end
  state = { server = server, page = page, on = true }
  buffers[buf] = state
  attach(buf, state)
end

---Turn following off in the current buffer, or on again after
---<leader>tp started it there.
function M.toggle()
  local buf = vim.api.nvim_get_current_buf()
  local state = buffers[buf]
  if not state then
    vim.notify('marimo follow: <leader>tp starts it for this notebook', vim.log.levels.INFO)
  elseif state.on then
    stop(state)
    state.on = false
    vim.notify('marimo follow: off', vim.log.levels.INFO)
  else
    state.on = true
    attach(buf, state)
    vim.notify('marimo follow: on', vim.log.levels.INFO)
  end
end

---What following rests on in a buffer, for checking it.
function M.state(buf)
  return buffers[buf == 0 and vim.api.nvim_get_current_buf() or buf]
end

vim.api.nvim_create_autocmd('CursorMoved', {
  group = group,
  desc = 'marimo follow: show the cell under the cursor once it rests',
  callback = function(args)
    local state = buffers[args.buf]
    if not state or not state.proc then
      return
    end
    state.timer = state.timer or vim.uv.new_timer()
    state.timer:start(SETTLE_MS, 0, vim.schedule_wrap(function()
      follow_cursor(args.buf)
    end))
  end,
})

vim.api.nvim_create_autocmd('BufUnload', {
  group = group,
  callback = function(args)
    local state = buffers[args.buf]
    if state then
      stop(state)
      buffers[args.buf] = nil
    end
  end,
})

vim.api.nvim_create_autocmd('VimLeavePre', {
  group = group,
  callback = function()
    for _, state in pairs(buffers) do
      stop(state)
    end
  end,
})

return M
