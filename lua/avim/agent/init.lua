local custom = require("avim.agent.custom")
local layout = require("avim.agent.layout")
local platform = require("avim.core.platform")
local project = require("avim.core.project")

local M = {}

---Return configured CLI Agent profile names from the agent-buffer.nvim runtime (single source of truth).
---@return string[]
function M.profiles()
  local ok, ab = pcall(require, "agent-buffer")
  if ok and type(ab) == "table" and type(ab.profiles) == "function" then
    return ab.profiles()
  end
  return {}
end

---Return runnable CLI Agent profiles and default profile from the agent-buffer.nvim runtime.
---@return string[], string|nil
function M.runnable_profiles()
  local ab = package.loaded["agent-buffer"]
  if type(ab) ~= "table" then
    local ok, loaded = pcall(require, "agent-buffer")
    if ok and type(loaded) == "table" then
      ab = loaded
    end
  end
  if type(ab) == "table" and type(ab.runnable_profiles) == "function" then
    local runnable, default_prof = ab.runnable_profiles()
    return runnable or {}, default_prof
  end
  local found = {}
  for _, name in ipairs(M.profiles()) do
    if platform.resolve_executable(name) then
      found[#found + 1] = name
    end
  end
  return found, nil
end

---Return runtime status snapshot for an Agent buffer (nil if not an Agent buffer or runtime unloaded).
---@param bufnr? integer
---@return table|nil
function M.status(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if type(bufnr) ~= "number" or not vim.api.nvim_buf_is_valid(bufnr) then
    return nil
  end
  local ab = package.loaded["agent-buffer"]
  if type(ab) == "table" and type(ab.status) == "function" then
    return ab.status(bufnr)
  end
  return nil
end

---Single canonical check for whether a buffer is an Agent buffer.
---@param bufnr? integer
---@return boolean
function M.is_agent_buf(bufnr)
  return M.status(bufnr) ~= nil
end

-- Cached summaries for statusline (avoids calling ab.list() / disk reads on every redraw).
local cached_summary = "Agents: 0"
local cached_running_count = 0
local cached_wf_summary = nil
local wired = false

local function refresh_wf_summary()
  local root = project.workspace_root() or project.root()
  local items = M.running_for(root)
  for _, item in ipairs(items) do
    if item.bufnr and vim.api.nvim_buf_is_valid(item.bufnr) then
      local wf = vim.b[item.bufnr].avim_workflow
      if type(wf) == "string" and wf ~= "" then
        local mode = vim.b[item.bufnr].avim_workflow_mode
        local show_tag = false
        if type(mode) == "string" and mode ~= "" then
          local ap = package.loaded["agent-powers"]
          local def = nil
          if type(ap) == "table" and type(ap.workflows) == "function" then
            for _, wdef in ipairs(ap.workflows()) do
              if wdef.name == wf then
                def = wdef
                break
              end
            end
          end
          if def then
            show_tag = def.supports_mode == true or def.supports_policy == true
          else
            show_tag = wf ~= "wiki"
          end
        end
        cached_wf_summary = show_tag and ("%s [%s]"):format(wf, mode) or wf
        return
      end
    end
  end
  cached_wf_summary = nil
end

local function refresh_summary()
  local ok, ab = pcall(require, "agent-buffer")
  if not ok or type(ab.list) ~= "function" then
    cached_running_count = 0
    cached_summary = "Agents: n/a"
    return
  end
  local running = {}
  for _, item in ipairs(ab.list()) do
    if item.status == "running" then
      running[#running + 1] = item.profile
    end
  end
  cached_running_count = #running
  if #running == 0 then
    cached_summary = "Agents: 0"
  else
    cached_summary = ("Agents: %d (%s)"):format(#running, table.concat(running, ", "))
  end
end

---Record that an Agent buffer was just focused or targeted, delegating to agent-buffer's authoritative `focused_at`.
---@param bufnr integer
function M.mark_focused(bufnr)
  local ab = package.loaded["agent-buffer"]
  if type(ab) == "table" and type(ab.mark_focused) == "function" then
    ab.mark_focused(bufnr)
  end
end

---Return cached running-agents statusline text (zero filesystem or prune work).
---@return string
function M.status_summary()
  return cached_summary
end

---Return cached count of currently running Agent buffers.
---@return integer
function M.running_count()
  return cached_running_count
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
    local fa = a.focused_at or 0
    local fb = b.focused_at or 0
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
  local project_root = opts.root or project.workspace_root()
  local items = project_root and M.running_for(project_root) or {}
  if #items == 0 then
    items = M.running()
  end
  if #items == 0 then
    vim.notify("aVim: no running agent buffer (press <leader>a<space> to open one)", vim.log.levels.WARN)
    if opts.on_cancel then opts.on_cancel() end
    return false, "empty"
  end
  if #items == 1 or not opts.prompt_multi then
    cb(items[1].bufnr)
    return true, "sent"
  end
  local settled = false
  local picked = false
  local top_recent_buf = ((items[1].focused_at or 0) > 0) and items[1].bufnr or nil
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

---Ensure a running Agent exists (auto-opening a vertical split if none is running) and send `text`.
---@param text string
---@param opts? { profile?: string, submit?: boolean, cwd?: string, root?: string, prompt_multi?: boolean, focus?: boolean }
---@return boolean|nil, string
function M.send_or_open(text, opts)
  opts = opts or {}
  local ok, ab = pcall(require, "agent-buffer")
  if not ok then
    vim.notify("aVim: agent-buffer.nvim is not loaded", vim.log.levels.ERROR)
    return false, "failed"
  end
  local target_root = opts.root or opts.cwd or project.workspace_root()
  local function filter_profile(list)
    if type(opts.profile) ~= "string" or opts.profile == "" then
      return list
    end
    local out = {}
    for _, item in ipairs(list) do
      if item.profile == opts.profile then
        out[#out + 1] = item
      end
    end
    return out
  end
  local items = target_root and filter_profile(M.running_for(target_root)) or {}
  if #items == 0 then
    items = filter_profile(M.running())
  end
  if #items > 0 then
    local bufnr = items[1].bufnr
    -- Make sure the target Agent is visible in a vertical split if currently hidden
    local target_win = nil
    for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      if vim.api.nvim_win_get_buf(w) == bufnr then
        target_win = w
        break
      end
    end
    if not target_win and vim.api.nvim_buf_is_valid(bufnr) then
      pcall(vim.cmd, "botright vertical sbuffer " .. bufnr)
      target_win = vim.api.nvim_get_current_win()
      M.mark_focused(bufnr)
    elseif opts.focus and target_win and vim.api.nvim_win_is_valid(target_win) then
      vim.api.nvim_set_current_win(target_win)
      M.mark_focused(bufnr)
    end
    local sent, st = M.send(text, { bufnr = bufnr, submit = opts.submit, prompt_multi = opts.prompt_multi })
    if sent and opts.focus and #vim.api.nvim_list_uis() > 0 then
      pcall(vim.cmd, "startinsert")
    end
    return sent, st
  end

  local dock = package.loaded["avim.ui.agent_dock"]
  local dock_win = (type(dock) == "table" and type(dock.morphable_right_win) == "function")
      and dock.morphable_right_win()
    or nil
  local has_text = type(text) == "string" and text ~= ""
  local open_opts = {
    smods = (dock_win and vim.api.nvim_win_is_valid(dock_win)) and {} or { vertical = true },
    cwd = opts.cwd or target_root,
    prompt = has_text and text or nil,
    submit = opts.submit == true,
  }
  local new_buf
  if dock_win and vim.api.nvim_win_is_valid(dock_win) then
    vim.api.nvim_set_current_win(dock_win)
    dock.prepare_win_for_agent(dock_win)
    new_buf = ab.open(opts.profile, open_opts)
  else
    new_buf = ab.open(opts.profile, open_opts)
  end
  if not new_buf or not vim.api.nvim_buf_is_valid(new_buf) then
    return false, "failed"
  end
  M.mark_focused(new_buf)
  return true, has_text and "queued" or "sent"
end

---Send the current file path to an Agent (opening a vertical split automatically if needed).
---@param opts? { profile?: string, submit?: boolean }
function M.send_current_file(opts)
  opts = opts or {}
  local buf = vim.api.nvim_get_current_buf()
  local name = vim.api.nvim_buf_get_name(buf)
  if name == "" or vim.bo[buf].buftype ~= "" then
    vim.notify("aVim: current buffer has no file on disk to send", vim.log.levels.WARN)
    return
  end
  local rel = project.relative_path(name)
  M.send_or_open("@" .. rel .. " ", { profile = opts.profile, submit = opts.submit == true })
end

---Send the current file:line location (and line content) to an Agent, opening a vertical split if needed.
---@param opts? { profile?: string, submit?: boolean }
function M.send_location(opts)
  opts = opts or {}
  local buf = vim.api.nvim_get_current_buf()
  local name = vim.api.nvim_buf_get_name(buf)
  local lnum = vim.api.nvim_win_get_cursor(0)[1]
  local line = vim.api.nvim_buf_get_lines(buf, lnum - 1, lnum, false)[1] or ""
  local loc = (name ~= "" and vim.bo[buf].buftype == "")
      and ("@" .. project.relative_path(name) .. ":L" .. tostring(lnum))
    or ("L" .. tostring(lnum))
  local payload = ("%s\n```\n%s\n```"):format(loc, line)
  M.send_or_open(payload, { profile = opts.profile, submit = opts.submit == true })
end

---Send the active (or last) visual/mouse selection with file:L1-L2 location to an Agent,
---opening a vertical split automatically if needed.
---@param opts? { profile?: string, submit?: boolean }
---@return boolean
function M.send_visual(opts)
  opts = opts or {}
  local buf = vim.api.nvim_get_current_buf()
  local name = vim.api.nvim_buf_get_name(buf)
  local ok_ab, ab = pcall(require, "agent-buffer")
  local sel = (ok_ab and type(ab) == "table" and type(ab.get_visual_selection) == "function")
      and ab.get_visual_selection()
    or nil

  if not sel then
    vim.notify("aVim: no visual selection in current buffer", vim.log.levels.WARN)
    return false
  end
  if sel.text == "" then
    vim.notify("aVim: visual selection is empty", vim.log.levels.WARN)
    return false
  end

  local range = sel.l1 == sel.l2 and ("L" .. tostring(sel.l1)) or ("L" .. tostring(sel.l1) .. "-L" .. tostring(sel.l2))
  local loc = (name ~= "" and vim.bo[buf].buftype == "")
      and ("@" .. project.relative_path(name) .. ":" .. range)
    or range
  local payload = ("%s\n```\n%s\n```"):format(loc, sel.text)
  local ok_send = M.send_or_open(payload, { profile = opts.profile, submit = opts.submit == true, focus = true })
  return ok_send ~= false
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
  local names = M.profiles()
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

-- Window-layout operations delegated cleanly to avim.agent.layout
function M.toggle_agent() return layout.toggle_agent(M) end
function M.toggle_zoom_agent() return layout.toggle_zoom_agent(M) end
function M.jump_focus() return layout.jump_focus(M) end
function M.cycle_running(delta) return layout.cycle_running(M, delta) end
function M.split_running() return layout.split_running(M) end

---Prompt for a message (optionally prefixed with current visual selection) and send to a chosen/active Agent.
---@param opts? { selection?: string }
function M.message_agent(opts)
  opts = opts or {}
  vim.ui.input({ prompt = "Message to Agent: " }, function(input)
    if not input or vim.trim(input) == "" then
      return
    end
    local payload = input
    if type(opts.selection) == "string" and opts.selection ~= "" then
      payload = opts.selection .. "\n\n" .. input
    end
    local running_list = M.running()
    M.send(payload, { submit = true, prompt_multi = #running_list > 1 })
  end)
end

---Shared running Agent buffer switcher (filters strictly to running buffers with stable ordering).
function M.switch_running()
  local items = M.running()
  if #items == 0 then
    vim.notify("aVim: no running agent buffers (press <leader>a<space> to start one)", vim.log.levels.INFO)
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
  layout.reset()
  refresh_summary()
  refresh_wf_summary()
end

---Register any known catalog CLIs currently present on PATH into `agent-buffer` (without overwriting existing profiles).
function M.sync_detected_catalog()
  custom.sync_runtime()
  local ok_ab, ab = pcall(require, "agent-buffer")
  if not (ok_ab and type(ab) == "table" and type(ab.ensure_profile) == "function") then
    return
  end
  local catalog = require("avim.agent.catalog").ENTRIES
  local existing = {}
  if type(ab.profiles) == "function" then
    for _, pname in ipairs(ab.profiles()) do
      existing[pname] = true
    end
  end
  for _, item in ipairs(catalog) do
    if not existing[item.id] then
      for _, candidate in ipairs(item.cmds or { item.id }) do
        local hit = (type(ab.resolve_cmd) == "function" and ab.resolve_cmd(candidate))
          or platform.resolve_executable(candidate)
        if hit then
          local spec = { cmd = { candidate } }
          if item.skill_dir then
            spec.skill_dir = item.skill_dir
          end
          if item.skill_prefix ~= nil then
            spec.skill_prefix = item.skill_prefix
          end
          pcall(ab.ensure_profile, item.id, spec)
          break
        end
      end
    end
  end
end

---Clear cached PATH indexes, re-sync custom & known CLIs, and refresh Agent/Workflow docks.
---@return string[] runnable, string|nil default_profile
function M.rescan()
  platform.invalidate_path_cache()
  local ok_ab, ab = pcall(require, "agent-buffer")
  if ok_ab and type(ab) == "table" and type(ab.refresh_path) == "function" then
    pcall(ab.refresh_path)
  end
  M.sync_detected_catalog()
  local dock = package.loaded["avim.ui.agent_dock"]
  if type(dock) == "table" and type(dock.refresh_all) == "function" then
    vim.schedule(dock.refresh_all)
  end
  local wdock = package.loaded["avim.ui.workflow_dock"]
  if type(wdock) == "table" and type(wdock.refresh_all) == "function" then
    vim.schedule(wdock.refresh_all)
  end
  return M.runnable_profiles()
end

function M.setup()
  custom.sync_runtime()
  M.sync_detected_catalog()
  refresh_summary()
  refresh_wf_summary()
  local ok_roles, roles_mod = pcall(require, "avim.agent.roles")
  if ok_roles and type(roles_mod) == "table" and type(roles_mod.sync_runtime) == "function" then
    pcall(roles_mod.sync_runtime, { persist = false })
  end
  if wired then
    return
  end
  wired = true

  local group = vim.api.nvim_create_augroup("avim_agent_bridge", { clear = true })
  vim.api.nvim_create_autocmd({ "BufEnter", "WinEnter", "TermEnter" }, {
    group = group,
    callback = function(ev)
      local buf = ev.buf or vim.api.nvim_get_current_buf()
      if not M.is_agent_buf(buf) then
        layout.track_code_focus(vim.api.nvim_get_current_win(), buf)
      end
    end,
    desc = "Track last focused File/Review window for Agent layout toggles",
  })

  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "AgentBufferOpen",
    callback = function()
      refresh_summary()
      refresh_wf_summary()
      vim.schedule(function()
        pcall(vim.cmd.redrawstatus)
      end)
    end,
    desc = "Refresh cached agent & workflow summary on open",
  })

  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "AgentBufferExit",
    callback = function()
      refresh_summary()
      refresh_wf_summary()
      vim.schedule(function()
        pcall(vim.cmd.redrawstatus)
      end)
    end,
    desc = "Refresh cached agent & workflow summary on exit",
  })

  vim.api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, {
    group = group,
    callback = function(ev)
      if M.is_agent_buf(ev.buf) then
        vim.schedule(function()
          refresh_summary()
          refresh_wf_summary()
        end)
      end
    end,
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
