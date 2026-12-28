local agent = require("avim.agent")
local git = require("avim.core.git")
local job = require("avim.core.job")
local platform = require("avim.core.platform")
local project = require("avim.core.project")

local M = {}

local last_repro = {} -- path_key(root) -> { cmd, display_cmd, code, output_lines, diff_stat }
local runner = job.new()

---Cancel any currently running debug reproduction process for a project root.
---Marks the job stopped and records a cancelled run immediately so Windows & POSIX behave identically.
---@param root? string
---@return boolean stopped
function M.stop(root)
  local target_root = root or project.root()
  local record = runner.stop_record(target_root, {
    extra = { diff_stat = nil },
    notify_prefix = "aVim debug: stopped running reproduction command: ",
    on_record = function(rec, entry)
      last_repro[entry.rkey] = rec
    end,
  })
  return record ~= nil
end

local function git_summary_async(root, cb)
  -- Captures staged, unstaged, and untracked files in one shot
  git.run_async(root, { "status", "--short" }, { timeout = 10000 }, function(ok1, st_out)
    local status_txt = ok1 and vim.trim(st_out) or ""
    git.run_async(root, { "diff", "HEAD", "--stat" }, { timeout = 10000 }, function(ok2, df_out)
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

---Format a structured debug context bundle (repro command + logs + git status/diff summary).
---@param record table
---@return string
function M.format_debug_payload(record)
  local tail = job.tail_lines(record.output_lines, 80)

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
  local root = opts.root or project.root()
  if not cmd or cmd == "" then
    vim.ui.input({ prompt = "Reproduction command: " }, function(input)
      if input and input ~= "" then
        M.run_repro(input, opts)
      end
    end)
    return
  end

  runner.run(root, cmd, { timeout = opts.timeout, on_done = opts.on_done }, function(res)
    local entry = res.entry
    local exit_code = res.code
    local display_cmd = entry.display_cmd
    vim.schedule(function()
      git_summary_async(root, function(diff_stat)
        if entry.stopped then
          return
        end
        local record = {
          root = root,
          cmd = cmd,
          display_cmd = display_cmd,
          code = exit_code,
          signal = res.signal,
          output_lines = res.lines,
          diff_stat = diff_stat,
        }
        last_repro[entry.rkey] = record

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
  end, function(info)
    local msg = ("aVim debug: failed to start '%s': %s"):format(info.executable, tostring(info.err))
    vim.notify(msg, vim.log.levels.ERROR)
    local err_record = {
      root = root,
      cmd = cmd,
      display_cmd = info.entry.display_cmd,
      code = -1,
      output_lines = { msg },
      diff_stat = nil,
    }
    last_repro[info.entry.rkey] = err_record
    if opts.on_done then
      opts.on_done(err_record)
    end
  end)
end

---Return the last reproduction record for a project root.
---@param root? string
---@return table|nil
function M.last_repro(root)
  return last_repro[platform.path_key(root or project.root())]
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
      local ws_candidate = project.root() .. "/" .. expanded
      if vim.fn.filereadable(ws_candidate) == 1 then
        expanded = ws_candidate
      end
    end
    if vim.fn.filereadable(expanded) == 0 then
      vim.notify("aVim debug: log file not readable: " .. expanded, vim.log.levels.WARN)
      return false
    end
    label = vim.fn.fnamemodify(expanded, ":~:.")
    tail = job.read_file_tail_lines(expanded, max_lines)
    if not tail then
      vim.notify("aVim debug: failed to read log file: " .. expanded, vim.log.levels.ERROR)
      return false
    end
  else
    local buf = vim.api.nvim_get_current_buf()
    local name = vim.api.nvim_buf_get_name(buf)
    label = name ~= "" and vim.fn.fnamemodify(name, ":~:.") or "[current buffer]"
    tail = job.tail_lines(vim.api.nvim_buf_get_lines(buf, 0, -1, false), max_lines)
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

---Send the active nvim-dap breakpoint & stack frame context to the target Agent.
function M.send_dap_context()
  local ok_dap, dap = pcall(require, "dap")
  if not ok_dap then
    vim.notify("aVim debug: nvim-dap is not loaded", vim.log.levels.WARN)
    return
  end
  local session = dap.session()
  if not session then
    vim.notify("aVim debug: no active DAP session", vim.log.levels.INFO)
    return
  end
  local threads = session.threads or {}
  local frame = session.current_frame
  if not frame then
    for _, th in pairs(threads) do
      if th.frames and th.frames[1] then
        frame = th.frames[1]
        break
      end
    end
  end
  local parts = { "Active DAP breakpoint context:" }
  if frame then
    local src = frame.source and (frame.source.path or frame.source.name) or "[unknown]"
    parts[#parts + 1] = ("- Frame: %s at `%s:%s`"):format(tostring(frame.name), tostring(src), tostring(frame.line))
  end
  for _, th in pairs(threads) do
    if th.frames and #th.frames > 0 then
      parts[#parts + 1] = "Stack frames:"
      for i = 1, math.min(#th.frames, 12) do
        local f = th.frames[i]
        local src = f.source and (f.source.path or f.source.name) or "?"
        parts[#parts + 1] = ("  #%d %s (%s:%s)"):format(i, tostring(f.name), tostring(src), tostring(f.line))
      end
      break
    end
  end
  parts[#parts + 1] = "Please help diagnose the issue at this breakpoint."
  agent.send(table.concat(parts, "\n"), { submit = true })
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

  local actions = require("avim.core.actions")
  actions.map("n", "<leader>dr", "<cmd>AVimDebugRun<cr>", { group = "Debug", module = "debug", desc = "Debug: run reproduction command", label = "Run debug reproduction command", cmd = "AVimDebugRun" })
  actions.register({ group = "Debug", module = "debug", key = ":AVimDebugStop", label = "Stop running debug reproduction command", cmd = "AVimDebugStop" })
  actions.map("n", "<leader>ds", "<cmd>AVimDebugSend<cr>", { group = "Debug", module = "debug", desc = "Debug: send repro bundle to Agent", label = "Send debug bundle to Agent", cmd = "AVimDebugSend" })
  actions.map("n", "<leader>dl", "<cmd>AVimDebugLog<cr>", { group = "Debug", module = "debug", desc = "Debug: send current buffer log to Agent", label = "Send log file tail to Agent", cmd = "AVimDebugLog" })
  local has_dap = function() return actions.plugin_available("dap", nil, "debug") end
  actions.register_many({
    { group = "Debug", module = "debug", key = "<leader>db", label = "DAP: toggle breakpoint (extras.debug)", cmd = function() require("dap").toggle_breakpoint() end, when = has_dap },
    { group = "Debug", module = "debug", key = "<leader>du", label = "DAP: toggle debug UI (extras.debug)", cmd = function() require("dapui").toggle() end, when = has_dap },
    { group = "Debug", module = "debug", key = "<leader>dA", label = "DAP: send active stack frame to Agent (extras.debug)", cmd = M.send_dap_context, when = has_dap },
  })
end

return M
