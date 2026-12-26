local platform = require("avim.core.platform")

local M = {}

M.BUILTIN_PROFILES = { "claude", "codex", "opencode", "pi", "copilot", "agy" }

-- Buffers ordered by most recent focus (bufnr -> monotonic timestamp).
local focus_seq = 0
local focus_order = {}

-- Cached summaries for statusline (avoids calling ab.list() / disk reads on every redraw).
local cached_summary = "Agents: 0"
local cached_wf_summary = nil
local wired = false

local function refresh_wf_summary()
  local ap = package.loaded["agent-powers"]
  if type(ap) ~= "table" or type(ap.summary) ~= "function" then
    cached_wf_summary = nil
    return
  end
  -- Never force-require avim.workspace when the user disabled it
  local ws = package.loaded["avim.workspace"]
  local root = (ws and type(ws.root) == "function") and ws.root() or nil
  cached_wf_summary = ap.summary(root)
end

local function refresh_summary()
  local ok, ab = pcall(require, "agent-buffer")
  if not ok or type(ab.list) ~= "function" then
    cached_summary = "Agents: n/a"
    return
  end
  local running = {}
  for _, item in ipairs(ab.list()) do
    if item.status == "running" then
      running[#running + 1] = item.profile
    end
  end
  if #running == 0 then
    cached_summary = "Agents: 0"
  else
    cached_summary = ("Agents: %d (%s)"):format(#running, table.concat(running, ", "))
  end
end

---Record that an Agent buffer was just focused or opened.
---@param bufnr integer
function M.mark_focused(bufnr)
  if type(bufnr) ~= "number" or not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  if type(vim.b[bufnr].agent_buffer) == "table" then
    focus_seq = focus_seq + 1
    focus_order[bufnr] = focus_seq
  end
end

---Return cached running-agents statusline text (zero filesystem or prune work).
---@return string
function M.status_summary()
  return cached_summary
end

---Refresh cached workflow statusline summary (called when agent-powers loads or stage changes).
function M.refresh_workflow_summary()
  refresh_wf_summary()
end

---Return cached active workflow statusline text (or nil if none active).
---@return string|nil
function M.workflow_summary()
  return cached_wf_summary
end

---Return running Agent buffers sorted by most recently focused first, then most recently started.
---@return table[]
function M.running()
  local ok, ab = pcall(require, "agent-buffer")
  if not ok or type(ab.list) ~= "function" then
    return {}
  end
  local items = {}
  for _, item in ipairs(ab.list()) do
    if item.status == "running" and vim.api.nvim_buf_is_valid(item.bufnr) then
      items[#items + 1] = item
    end
  end
  table.sort(items, function(a, b)
    local fa = focus_order[a.bufnr] or 0
    local fb = focus_order[b.bufnr] or 0
    if fa ~= fb then
      return fa > fb
    end
    local sa = a.started_at or 0
    local sb = b.started_at or 0
    if sa ~= sb then
      return sa > sb
    end
    return a.bufnr > b.bufnr
  end)
  return items
end

---Return running Agent buffers associated with a specific project root (cwd inside root).
---Uses case-insensitive matching on Windows and case-sensitive matching on POSIX filesystems.
---@param root string
---@return table[]
function M.running_for(root)
  local out = {}
  for _, item in ipairs(M.running()) do
    if type(item.cwd) == "string" and platform.is_subpath(item.cwd, root) then
      out[#out + 1] = item
    end
  end
  return out
end

---Pick the target running Agent buffer (most recently focused, or prompt when requested).
---Returns `(ok_or_nil, status)`:
---  - `(true, "sent")`      when resolved synchronously to a target buffer
---  - `(false, "empty")`    when no running agent exists
---  - `(false, "cancelled")` when picker settled synchronously with cancellation
---  - `(nil, "pending")`    when async picker is still open awaiting user choice
---@param cb fun(bufnr: integer)
---@param opts? { prompt_multi?: boolean, prompt?: string, on_cancel?: fun() }
---@return boolean|nil, "sent"|"pending"|"empty"|"cancelled"
function M.with_target(cb, opts)
  opts = opts or {}
  local project_root = opts.root
  if not project_root then
    local ws = package.loaded["avim.workspace"]
    if type(ws) == "table" and type(ws.root) == "function" then
      project_root = ws.root()
    end
  end
  local items = project_root and M.running_for(project_root) or {}
  if #items == 0 then
    items = M.running()
  end
  if #items == 0 then
    vim.notify("aVim: no running agent buffer (press <leader>aa to open one)", vim.log.levels.WARN)
    if opts.on_cancel then opts.on_cancel() end
    return false, "empty"
  end
  if #items == 1 or not opts.prompt_multi then
    cb(items[1].bufnr)
    return true, "sent"
  end
  local settled = false
  local picked = false
  local top_recent_buf = focus_order[items[1].bufnr] and items[1].bufnr or nil
  vim.ui.select(items, {
    prompt = opts.prompt or "Select target Agent:",
    format_item = function(item)
      local recent = (item.bufnr == top_recent_buf) and " (recent)" or ""
      return ("%s@%d%s  %s"):format(item.profile, item.bufnr, recent, item.cwd or "")
    end,
  }, function(choice)
    settled = true
    if choice and vim.api.nvim_buf_is_valid(choice.bufnr) then
      picked = true
      M.mark_focused(choice.bufnr)
      cb(choice.bufnr)
    elseif opts.on_cancel then
      opts.on_cancel()
    end
  end)
  if settled then
    return picked, picked and "sent" or "cancelled"
  end
  return nil, "pending"
end

---Send text to the most recently focused running Agent buffer.
---Returns `(sent_or_nil, status)`:
---  - `(true, "sent")`       delivered synchronously
---  - `(nil, "pending")`     async multi-agent picker opened (final result delivered via `opts.on_done`)
---  - `(false, "empty"|"cancelled"|"failed")` failed or cancelled synchronously
---@param text string
---@param opts? { submit?: boolean, bufnr?: integer, prompt_multi?: boolean, on_sent?: fun(bufnr: integer), on_done?: fun(sent: boolean) }
---@return boolean|nil, "sent"|"pending"|"empty"|"cancelled"|"failed"
function M.send(text, opts)
  opts = opts or {}
  local ok, ab = pcall(require, "agent-buffer")
  if not ok then
    vim.notify("aVim: agent-buffer.nvim is not loaded", vim.log.levels.ERROR)
    if opts.on_done then opts.on_done(false) end
    return false, "failed"
  end
  local settled = false
  local settled_ok = false
  local function deliver(bufnr)
    local sent = ab.send(text, { bufnr = bufnr, submit = opts.submit }) == true
    settled = true
    settled_ok = sent
    if sent and opts.on_sent then
      opts.on_sent(bufnr)
    end
    if opts.on_done then
      opts.on_done(sent)
    end
    return sent
  end
  if opts.bufnr then
    local sent = deliver(opts.bufnr)
    return sent, sent and "sent" or "failed"
  end
  local _, target_status = M.with_target(function(bufnr)
    deliver(bufnr)
  end, {
    root = opts.root,
    prompt_multi = opts.prompt_multi,
    on_cancel = function()
      settled = true
      settled_ok = false
      if opts.on_done then
        opts.on_done(false)
      end
    end,
  })
  if not settled then
    return nil, "pending"
  end
  if settled_ok then
    return true, "sent"
  end
  return false, (target_status == "empty" or target_status == "cancelled") and target_status or "failed"
end

---Shared profile picker (consistent split behavior across keymaps and Dashboard).
---@param opts? { smods?: table }
function M.pick_profile(opts)
  opts = opts or {}
  local ok, ab = pcall(require, "agent-buffer")
  if not ok then
    vim.notify("aVim: agent-buffer.nvim is not loaded", vim.log.levels.ERROR)
    return
  end
  local cfg_ok, cfg = pcall(require, "agent-buffer.config")
  local names = {}
  if cfg_ok and cfg.options and type(cfg.options.profiles) == "table" then
    for name in pairs(cfg.options.profiles) do
      names[#names + 1] = name
    end
    table.sort(names)
  end
  if #names == 0 then
    ab.open(nil, { smods = opts.smods })
    return
  end
  vim.ui.select(names, { prompt = "Select CLI Agent profile:" }, function(choice)
    if choice then
      ab.open(choice, { smods = opts.smods })
    end
  end)
end

---Shared running Agent buffer switcher (filters strictly to running buffers with stable ordering).
function M.switch_running()
  local items = M.running()
  if #items == 0 then
    vim.notify("aVim: no running agent buffers (press <leader>aa to start one)", vim.log.levels.INFO)
    return
  end
  vim.ui.select(items, {
    prompt = "Switch to running Agent buffer:",
    format_item = function(item)
      return ("%s@%d [running]  %s"):format(item.profile, item.bufnr, item.cwd or "")
    end,
  }, function(choice)
    if choice and vim.api.nvim_buf_is_valid(choice.bufnr) then
      vim.cmd.buffer(choice.bufnr)
      M.mark_focused(choice.bufnr)
      vim.cmd.startinsert()
    end
  end)
end

---Reset internal state (intended for tests).
function M._reset_for_test()
  focus_seq = 0
  focus_order = {}
  refresh_summary()
  refresh_wf_summary()
end

function M.setup()
  refresh_summary()
  refresh_wf_summary()
  if wired then
    return
  end
  wired = true

  local group = vim.api.nvim_create_augroup("avim_agent_bridge", { clear = true })
  vim.api.nvim_create_autocmd({ "BufEnter", "WinEnter", "TermEnter" }, {
    group = group,
    callback = function(ev)
      M.mark_focused(ev.buf or vim.api.nvim_get_current_buf())
    end,
    desc = "Track most recently focused Agent buffer",
  })

  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "AgentBufferOpen",
    callback = function(ev)
      if ev.data and ev.data.bufnr then
        M.mark_focused(ev.data.bufnr)
      end
      refresh_summary()
      vim.schedule(function()
        pcall(vim.cmd.redrawstatus)
      end)
    end,
    desc = "Refresh cached agent summary on open",
  })

  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "AgentBufferExit",
    callback = function(ev)
      if ev.data and ev.data.bufnr then
        focus_order[ev.data.bufnr] = nil
      end
      refresh_summary()
      vim.schedule(function()
        pcall(vim.cmd.redrawstatus)
      end)
    end,
    desc = "Refresh cached agent summary on exit",
  })

  vim.api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, {
    group = group,
    callback = function(ev)
      if focus_order[ev.buf] then
        focus_order[ev.buf] = nil
        refresh_summary()
      end
    end,
  })

  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "AgentPowersStageChange",
    callback = function()
      refresh_wf_summary()
      vim.schedule(function()
        pcall(vim.cmd.redrawstatus)
      end)
    end,
    desc = "Refresh cached workflow badge on stage change",
  })

  vim.api.nvim_create_autocmd("DirChanged", {
    group = group,
    callback = function()
      refresh_wf_summary()
    end,
    desc = "Refresh cached workflow badge on project switch",
  })
end

return M
