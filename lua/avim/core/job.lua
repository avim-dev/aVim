-- Shared per-project asynchronous job runner and log/output helpers for aVim subsystems (test, debug).
-- Unifies shell normalization, executable resolution, single-job-per-root cancellation,
-- cross-platform stop semantics, stdout/stderr normalization, and bounded UTF-8 tail reading.

local platform = require("avim.core.platform")

local M = {}

local DEFAULT_TIMEOUT_MS = 600000
local DEFAULT_MAX_LOG_BYTES = 65536 -- read at most last 64KB of a log file

---Return at most the last `max_lines` entries of `lines`.
---@param lines string[]|nil
---@param max_lines? integer
---@return string[]
function M.tail_lines(lines, max_lines)
  local src = lines or {}
  local limit = max_lines or 80
  local start_idx = math.max(1, #src - limit + 1)
  local tail = {}
  for i = start_idx, #src do
    tail[#tail + 1] = src[i]
  end
  return tail
end

---Read up to the last `max_lines` lines from the final `max_bytes` of `path` (UTF-8 boundary safe).
---@param path string
---@param max_lines? integer
---@param max_bytes? integer
---@return string[]|nil
function M.read_file_tail_lines(path, max_lines, max_bytes)
  local uv = vim.uv or vim.loop
  local fd = uv.fs_open(path, "r", 438)
  if not fd then
    return nil
  end
  local stat = uv.fs_fstat(fd)
  local size = stat and stat.size or 0
  local cap = max_bytes or DEFAULT_MAX_LOG_BYTES
  local offset = math.max(0, size - cap)
  local to_read = size - offset
  local data = to_read > 0 and (uv.fs_read(fd, to_read, offset) or "") or ""
  uv.fs_close(fd)

  if offset > 0 and #data > 0 then
    -- Advance past any leading UTF-8 continuation bytes (0x80..0xBF) when seeking mid-file
    local idx = 1
    while idx <= #data do
      local b = data:byte(idx)
      if b and b >= 0x80 and b <= 0xBF then
        idx = idx + 1
      else
        break
      end
    end
    if idx > 1 then
      data = data:sub(idx)
    end
  end

  local all = vim.split(data:gsub("\r\n", "\n"), "\n", { plain = true })
  if offset > 0 and #all > 1 then
    -- Drop partial first line when seeking into middle of file
    table.remove(all, 1)
  end
  return M.tail_lines(all, max_lines or 80)
end

---Normalize a string or argv table into a resolved argv table and human-readable display string.
---@param cmd string|string[]
---@return string[] resolved_argv, string display_cmd
function M.resolve_cmd(cmd)
  local argv, display_cmd
  if type(cmd) == "table" then
    argv = vim.deepcopy(cmd)
    display_cmd = table.concat(cmd, " ")
  else
    display_cmd = tostring(cmd)
    if platform.is_windows then
      local shell = platform.resolve_executable("cmd.exe") or "cmd.exe"
      argv = { shell, "/C", display_cmd }
    else
      local shell = platform.resolve_executable("sh") or "sh"
      argv = { shell, "-c", display_cmd }
    end
  end
  if type(argv[1]) == "string" then
    argv[1] = platform.resolve_executable(argv[1]) or argv[1]
  end
  return argv, display_cmd
end

---Merge stdout and stderr into LF-normalized output lines.
---@param stdout? string
---@param stderr? string
---@return string[]
function M.collect_lines(stdout, stderr)
  local raw = stdout or ""
  if stderr and stderr ~= "" then
    if raw ~= "" and raw:sub(-1) ~= "\n" then
      raw = raw .. "\n"
    end
    raw = raw .. stderr
  end
  if raw == "" then
    return { "(no output)" }
  end
  return vim.split(raw:gsub("\r\n", "\n"), "\n", { plain = true })
end

local function kill_process_tree(proc)
  if not proc then
    return
  end
  if platform.is_windows and type(proc.pid) == "number" and proc.pid > 0 then
    local taskkill = platform.resolve_executable("taskkill")
    if taskkill then
      pcall(vim.system, { taskkill, "/PID", tostring(proc.pid), "/T", "/F" })
    end
  end
  pcall(function() proc:kill(15) end)
end

---Create an isolated per-root async job tracker.
---@return table runner
function M.new()
  local active = {} -- path_key(root) -> entry
  local runner = {}

  ---Cancel any running job for `root` and return its entry (or nil if none active).
  ---@param root string
  ---@return table|nil entry
  function runner.stop(root)
    local rkey = platform.path_key(root)
    local entry = active[rkey]
    if not entry then
      return nil
    end
    entry.stopped = true
    active[rkey] = nil
    kill_process_tree(entry.proc)
    return entry
  end

  ---Cancel any running job for `root`, build a standard cancelled record, notify, and fire `on_done`.
  ---@param root string
  ---@param opts? { extra?: table, notify_prefix?: string, on_record?: fun(record: table, entry: table) }
  ---@return table|nil record
  function runner.stop_record(root, opts)
    opts = opts or {}
    local entry = runner.stop(root)
    if not entry then
      return nil
    end
    local record = vim.tbl_extend("force", {
      root = entry.root,
      cmd = entry.cmd,
      display_cmd = entry.display_cmd,
      code = -1,
      cancelled = true,
      output_lines = { "(stopped by user)" },
      duration_ms = 0,
    }, type(opts.extra) == "table" and opts.extra or {})
    if type(opts.on_record) == "function" then
      opts.on_record(record, entry)
    end
    if type(opts.notify_prefix) == "string" and opts.notify_prefix ~= "" then
      vim.notify(opts.notify_prefix .. tostring(entry.display_cmd), vim.log.levels.INFO)
    end
    if type(entry.on_done) == "function" then
      entry.on_done(record)
    end
    return record
  end

  ---Start a new async command for `root`, cancelling any previous job in that root.
  ---@param root string
  ---@param cmd string|string[]
  ---@param opts? { timeout?: integer, on_done?: fun(record: table) }
  ---@param on_finish fun(result: { entry: table, code: integer, signal: integer|nil, lines: string[], duration_ms: integer })
  ---@param on_spawn_error fun(info: { entry: table, executable: string, err: any })
  function runner.run(root, cmd, opts, on_finish, on_spawn_error)
    opts = opts or {}
    local resolved_argv, display_cmd = M.resolve_cmd(cmd)
    local uv = vim.uv or vim.loop
    local started = uv.now()
    local rkey = platform.path_key(root)

    if active[rkey] then
      local prev = active[rkey]
      prev.stopped = true
      kill_process_tree(prev.proc)
      active[rkey] = nil
      if type(prev.on_done) == "function" then
        local elapsed = math.max(0, uv.now() - (prev.started or uv.now()))
        vim.schedule(function()
          prev.on_done({
            root = prev.root,
            cmd = prev.cmd,
            display_cmd = prev.display_cmd,
            code = -1,
            cancelled = true,
            superseded = true,
            output_lines = { "(superseded by new command)" },
            duration_ms = elapsed,
          })
        end)
      end
    end

    local entry = {
      proc = nil,
      stopped = false,
      started = started,
      root = root,
      rkey = rkey,
      cmd = cmd,
      display_cmd = display_cmd,
      on_done = opts.on_done,
    }

    local ok_spawn, proc_or_err = pcall(
      vim.system,
      resolved_argv,
      { cwd = root, text = true, timeout = opts.timeout or DEFAULT_TIMEOUT_MS },
      function(res)
        if active[rkey] == entry then
          active[rkey] = nil
        end
        if entry.stopped then
          return
        end
        local result = {
          entry = entry,
          code = type(res.code) == "number" and res.code or -1,
          signal = res.signal,
          lines = M.collect_lines(res.stdout, res.stderr),
          duration_ms = uv.now() - started,
        }
        vim.schedule(function()
          if not entry.stopped then
            on_finish(result)
          end
        end)
      end
    )

    if ok_spawn and proc_or_err then
      entry.proc = proc_or_err
      active[rkey] = entry
      return true
    end

    on_spawn_error({
      entry = entry,
      executable = tostring(resolved_argv[1]),
      err = proc_or_err,
    })
    return false
  end

  return runner
end

return M
