local agent = require("avim.agent")
local git = require("avim.core.git")
local keymaps = require("avim.core.keymaps")
local platform = require("avim.core.platform")
local workspace = require("avim.workspace")

local M = {}

local last_repro = {} -- path_key(root) -> { cmd, display_cmd, code, output_lines, diff_stat }
local active_procs = {} -- path_key(root) -> vim.SystemObj
local DEFAULT_REPRO_TIMEOUT_MS = 600000
local MAX_LOG_BYTES = 65536 -- read at most last 64KB of a log file

---Cancel any currently running debug reproduction process for a project root.
---Marks the job stopped and records a cancelled run immediately so Windows & POSIX behave identically.
---@param root? string
---@return boolean stopped
function M.stop(root)
  local target_root = root or workspace.root()
  local rkey = platform.path_key(target_root)
  local entry = active_procs[rkey]
  if not entry then
    return false
  end
  entry.stopped = true
  active_procs[rkey] = nil
  pcall(function() entry.proc:kill(15) end)
  last_repro[rkey] = {
    root = entry.root,
    cmd = entry.cmd,
    display_cmd = entry.display_cmd,
    code = -1,
    cancelled = true,
    output_lines = { "(stopped by user)" },
    diff_stat = nil,
  }
  vim.notify("aVim debug: stopped running reproduction command: " .. tostring(entry.display_cmd), vim.log.levels.INFO)
  return true
end

local function git_summary_async(root, cb)
  -- Captures staged, unstaged, and untracked files in one shot
  git.run_async(root, { "status", "--short" }, { timeout = 10000, schedule = false }, function(ok1, st_out)
    local status_txt = ok1 and vim.trim(st_out) or ""
    git.run_async(root, { "diff", "HEAD", "--stat" }, { timeout = 10000, schedule = false }, function(ok2, df_out)
      local diff_txt = ok2 and vim.trim(df_out) or ""
      local parts = {}
      if status_txt ~= "" then
        parts[#parts + 1] = status_txt
      end
      if diff_txt ~= "" then
        parts[#parts + 1] = diff_txt
      end
      cb(#parts > 0 and table.concat(parts, "\n\n") or nil)
    end)
  end)
end

local function read_file_tail_lines(path, max_lines)
  local uv = vim.uv or vim.loop
  local fd = uv.fs_open(path, "r", 438)
  if not fd then
    return nil
  end
  local stat = uv.fs_fstat(fd)
  local size = stat and stat.size or 0
  local offset = math.max(0, size - MAX_LOG_BYTES)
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
  local start_idx = math.max(1, #all - max_lines + 1)
  local tail = {}
  for i = start_idx, #all do
    tail[#tail + 1] = all[i]
  end
  return tail
end

---Format a structured debug context bundle (repro command + logs + git status/diff summary).
---@param record table
---@return string
function M.format_debug_payload(record)
  local lines = record.output_lines or {}
  local max_tail = 80
  local start_idx = math.max(1, #lines - max_tail + 1)
  local tail = {}
  for i = start_idx, #lines do
    tail[#tail + 1] = lines[i]
  end

  local parts = {
    ("Debug reproduction report in `%s`:"):format(record.root or ""),
    ("Command: `%s` (exit code %d)"):format(record.display_cmd or "", record.code or -1),
  }
  if record.diff_stat and record.diff_stat ~= "" then
    parts[#parts + 1] = "Git status & diff summary:"
    parts[#parts + 1] = "```"
    parts[#parts + 1] = record.diff_stat
    parts[#parts + 1] = "```"
  end
  parts[#parts + 1] = "Output / Traceback:"
  parts[#parts + 1] = "```"
  parts[#parts + 1] = table.concat(tail, "\n")
  parts[#parts + 1] = "```"
  parts[#parts + 1] = "Please identify the root cause, propose or apply a minimal fix, and tell me how to re-verify."
  return table.concat(parts, "\n")
end

---Run a reproduction command asynchronously and record logs + git status/diff for Debug Agent.
---@param cmd string|string[]
---@param opts? { root?: string, auto_send?: boolean, target_bufnr?: integer, on_done?: fun(record: table) }
function M.run_repro(cmd, opts)
  opts = opts or {}
  local root = opts.root or workspace.root()
  if not cmd or cmd == "" then
    vim.ui.input({ prompt = "Reproduction command: " }, function(input)
      if input and input ~= "" then
        M.run_repro(input, opts)
      end
    end)
    return
  end

  local argv, display_cmd
  if type(cmd) == "table" then
    argv = cmd
    display_cmd = table.concat(cmd, " ")
  else
    display_cmd = cmd
    if platform.is_windows then
      local shell = platform.resolve_executable("cmd.exe") or "cmd.exe"
      argv = { shell, "/C", cmd }
    else
      local shell = platform.resolve_executable("sh") or "sh"
      argv = { shell, "-c", cmd }
    end
  end

  local resolved_argv = vim.deepcopy(argv)
  if type(resolved_argv[1]) == "string" then
    resolved_argv[1] = platform.resolve_executable(resolved_argv[1]) or resolved_argv[1]
  end

  local rkey = platform.path_key(root)
  if active_procs[rkey] then
    active_procs[rkey].stopped = true
    pcall(function() active_procs[rkey].proc:kill(15) end)
    active_procs[rkey] = nil
  end

  local job_entry = {
    proc = nil,
    stopped = false,
    root = root,
    cmd = cmd,
    display_cmd = display_cmd,
  }
  local ok_spawn, proc_or_err = pcall(
    vim.system,
    resolved_argv,
    { cwd = root, text = true, timeout = opts.timeout or DEFAULT_REPRO_TIMEOUT_MS },
    function(res)
      if active_procs[rkey] == job_entry then
        active_procs[rkey] = nil
      end
      if job_entry.stopped then
        return
      end
      local exit_code = type(res.code) == "number" and res.code or -1
      local raw = (res.stdout or "")
      if res.stderr and res.stderr ~= "" then
        if raw ~= "" and raw:sub(-1) ~= "\n" then
          raw = raw .. "\n"
        end
        raw = raw .. res.stderr
      end
      local lines = raw ~= "" and vim.split(raw:gsub("\r\n", "\n"), "\n", { plain = true }) or { "(no output)" }
      vim.schedule(function()
        git_summary_async(root, function(diff_stat)
          if job_entry.stopped then
            return
          end
          local record = {
            root = root,
            cmd = cmd,
            display_cmd = display_cmd,
            code = exit_code,
            signal = res.signal,
            output_lines = lines,
            diff_stat = diff_stat,
          }
          last_repro[rkey] = record

          vim.schedule(function()
            if exit_code == 0 then
              vim.notify(("aVim debug: repro exited cleanly (0): %s"):format(display_cmd), vim.log.levels.INFO)
            else
              vim.notify(
                ("aVim debug: repro failed (code %s) — press <leader>ds to send to Debug Agent"):format(tostring(exit_code)),
                vim.log.levels.WARN
              )
              if opts.auto_send then
                M.send_last_repro({ root = root, target_bufnr = opts.target_bufnr })
              end
            end
            if opts.on_done then
              opts.on_done(record)
            end
          end)
        end)
      end)
    end
  )
  if ok_spawn and proc_or_err then
    job_entry.proc = proc_or_err
    active_procs[rkey] = job_entry
  end
  if not ok_spawn then
    local spawn_err = proc_or_err
    local msg = ("aVim debug: failed to start '%s': %s"):format(tostring(resolved_argv[1]), tostring(spawn_err))
    vim.notify(msg, vim.log.levels.ERROR)
    local err_record = {
      root = root,
      cmd = cmd,
      display_cmd = display_cmd,
      code = -1,
      output_lines = { msg },
      diff_stat = nil,
    }
    last_repro[platform.path_key(root)] = err_record
    if opts.on_done then
      opts.on_done(err_record)
    end
  end
end

---Return the last reproduction record for a project root.
---@param root? string
---@return table|nil
function M.last_repro(root)
  return last_repro[platform.path_key(root or workspace.root())]
end

---Send the last reproduction log + diff summary to the most recently focused running Agent.
---@param opts? { root?: string, submit?: boolean, target_bufnr?: integer }
---@return boolean
function M.send_last_repro(opts)
  opts = opts or {}
  local rec = M.last_repro(opts.root)
  if not rec then
    vim.notify("aVim debug: no reproduction captured yet (run :AVimDebugRun first)", vim.log.levels.INFO)
    return false
  end
  local payload = M.format_debug_payload(rec)
  return agent.send(payload, {
    bufnr = opts.target_bufnr,
    submit = opts.submit ~= false,
    on_sent = function()
      vim.notify("aVim debug: sent reproduction bundle to agent", vim.log.levels.INFO)
    end,
  })
end

---Send the tail of a log file (capped to last 64KB, zero giant-file blowup) or current buffer to Debug Agent.
---@param path? string
---@param opts? { lines?: integer, submit?: boolean, target_bufnr?: integer }
---@return boolean
function M.send_log(path, opts)
  opts = opts or {}
  local max_lines = opts.lines or 80
  local label, tail
  if path and path ~= "" then
    local expanded = vim.fn.expand(path)
    if vim.fn.filereadable(expanded) == 0 and not expanded:match("^/") and not expanded:match("^%a:[/\\]") then
      local ws_candidate = workspace.root() .. "/" .. expanded
      if vim.fn.filereadable(ws_candidate) == 1 then
        expanded = ws_candidate
      end
    end
    if vim.fn.filereadable(expanded) == 0 then
      vim.notify("aVim debug: log file not readable: " .. expanded, vim.log.levels.WARN)
      return false
    end
    label = vim.fn.fnamemodify(expanded, ":~:.")
    tail = read_file_tail_lines(expanded, max_lines)
    if not tail then
      vim.notify("aVim debug: failed to read log file: " .. expanded, vim.log.levels.ERROR)
      return false
    end
  else
    local buf = vim.api.nvim_get_current_buf()
    local name = vim.api.nvim_buf_get_name(buf)
    label = name ~= "" and vim.fn.fnamemodify(name, ":~:.") or "[current buffer]"
    local all = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    local start_idx = math.max(1, #all - max_lines + 1)
    tail = {}
    for i = start_idx, #all do
      tail[#tail + 1] = all[i]
    end
  end

  local payload = table.concat({
    ("Please analyze the following log/traceback from `%s`:"):format(label),
    "```",
    table.concat(tail, "\n"),
    "```",
  }, "\n")

  return agent.send(payload, {
    bufnr = opts.target_bufnr,
    submit = opts.submit ~= false,
    on_sent = function()
      vim.notify("aVim debug: sent log excerpt to agent", vim.log.levels.INFO)
    end,
  })
end

function M.setup()
  vim.api.nvim_create_user_command("AVimDebugRun", function(cmd_opts)
    M.run_repro(cmd_opts.args ~= "" and cmd_opts.args or nil, { auto_send = cmd_opts.bang })
  end, { bang = true, nargs = "?", desc = "Run reproduction command for Debug Agent (! = auto-send on failure)" })

  vim.api.nvim_create_user_command("AVimDebugStop", function()
    if not M.stop() then
      vim.notify("aVim debug: no reproduction command currently running", vim.log.levels.INFO)
    end
  end, { desc = "Stop currently running debug reproduction command" })

  vim.api.nvim_create_user_command("AVimDebugSend", function()
    M.send_last_repro()
  end, { desc = "Send last debug reproduction bundle to active Agent" })

  vim.api.nvim_create_user_command("AVimDebugLog", function(cmd_opts)
    M.send_log(cmd_opts.args ~= "" and cmd_opts.args or nil)
  end, { nargs = "?", complete = "file", desc = "Send tail of log file or current buffer to Debug Agent" })

  local map = keymaps.map_default
  map("n", "<leader>dr", "<cmd>AVimDebugRun<cr>", { desc = "Debug: run reproduction command" })
  map("n", "<leader>ds", "<cmd>AVimDebugSend<cr>", { desc = "Debug: send repro bundle to Agent" })
  map("n", "<leader>dl", "<cmd>AVimDebugLog<cr>", { desc = "Debug: send current buffer log to Agent" })
end

return M
