local agent = require("avim.agent")
local platform = require("avim.core.platform")
local workspace = require("avim.workspace")

local M = {}

local last_repro = {} -- root -> { cmd, display_cmd, code, output_lines, diff_stat }
local MAX_LOG_BYTES = 65536 -- read at most last 64KB of a log file

local function git_summary_async(root, cb)
  local git_exe = platform.resolve_executable("git")
  if not git_exe then
    cb(nil)
    return
  end
  -- Captures staged, unstaged, and untracked files in one shot
  local ok1 = pcall(
    vim.system,
    { git_exe, "-C", root, "-c", "core.quotepath=false", "status", "--short" },
    { text = true },
    function(st_res)
      local status_txt = (st_res.code == 0 and st_res.stdout) and vim.trim(st_res.stdout) or ""
      local ok2 = pcall(
        vim.system,
        { git_exe, "-C", root, "-c", "core.quotepath=false", "diff", "HEAD", "--stat" },
        { text = true },
        function(df_res)
          local diff_txt = (df_res.code == 0 and df_res.stdout) and vim.trim(df_res.stdout) or ""
          local parts = {}
          if status_txt ~= "" then
            parts[#parts + 1] = status_txt
          end
          if diff_txt ~= "" then
            parts[#parts + 1] = diff_txt
          end
          cb(#parts > 0 and table.concat(parts, "\n\n") or nil)
        end
      )
      if not ok2 then
        cb(status_txt ~= "" and status_txt or nil)
      end
    end
  )
  if not ok1 then
    cb(nil)
  end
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
    if vim.fn.has("win32") == 1 or vim.fn.has("win64") == 1 then
      argv = { "cmd.exe", "/C", cmd }
    else
      argv = { "sh", "-c", cmd }
    end
  end

  local resolved_argv = vim.deepcopy(argv)
  if type(resolved_argv[1]) == "string" then
    resolved_argv[1] = platform.resolve_executable(resolved_argv[1]) or resolved_argv[1]
  end

  local ok_spawn, spawn_err = pcall(vim.system, resolved_argv, { cwd = root, text = true }, function(res)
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
        local record = {
          root = root,
          cmd = cmd,
          display_cmd = display_cmd,
          code = res.code,
          output_lines = lines,
          diff_stat = diff_stat,
        }
        last_repro[root] = record

        vim.schedule(function()
          if res.code == 0 then
            vim.notify(("aVim debug: repro exited cleanly (0): %s"):format(display_cmd), vim.log.levels.INFO)
          else
            vim.notify(
              ("aVim debug: repro failed (code %d) — press <leader>ds to send to Debug Agent"):format(res.code),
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
  end)
  if not ok_spawn then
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
    last_repro[root] = err_record
    if opts.on_done then
      opts.on_done(err_record)
    end
  end
end

---Return the last reproduction record for a project root.
---@param root? string
---@return table|nil
function M.last_repro(root)
  return last_repro[root or workspace.root()]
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

  vim.api.nvim_create_user_command("AVimDebugSend", function()
    M.send_last_repro()
  end, { desc = "Send last debug reproduction bundle to active Agent" })

  vim.api.nvim_create_user_command("AVimDebugLog", function(cmd_opts)
    M.send_log(cmd_opts.args ~= "" and cmd_opts.args or nil)
  end, { nargs = "?", complete = "file", desc = "Send tail of log file or current buffer to Debug Agent" })

  local map = vim.keymap.set
  map("n", "<leader>dr", "<cmd>AVimDebugRun<cr>", { desc = "Debug: run reproduction command" })
  map("n", "<leader>ds", "<cmd>AVimDebugSend<cr>", { desc = "Debug: send repro bundle to Agent" })
  map("n", "<leader>dl", "<cmd>AVimDebugLog<cr>", { desc = "Debug: send current buffer log to Agent" })
end

return M
