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
local cached_busy_count = 0
local cached_dialog_count = 0
local cached_watched_count = 0
local cached_wf_summary = nil
local wired = false

---Return true when `bufnr` is a hidden background Dialog Watcher (excluded from foreground UI counts/lists).
---@param bufnr? integer
---@return boolean
function M.is_watcher(bufnr)
  if type(bufnr) ~= "number" or not vim.api.nvim_buf_is_valid(bufnr) then
    return false
  end
  local ap = package.loaded["agent-powers"]
  if type(ap) == "table" and type(ap.is_watcher) == "function" and ap.is_watcher(bufnr) then
    return true
  end
  return vim.b[bufnr].avim_agent_role == "watcher"
end

local function is_bg_watcher(bufnr)
  return M.is_watcher(bufnr)
end

---Return active 1-to-1 dialog Watch info for `bufnr` (or nil if not watched / agent-powers unloaded).
---@param bufnr? integer
---@return { target_buf: integer, bufnr: integer, watcher: string, policy: string, root: string }|nil
function M.watch_status(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local ap = package.loaded["agent-powers"]
  if type(ap) == "table" and type(ap.watch_status) == "function" then
    return ap.watch_status(bufnr)
  end
  return nil
end

---Return cached count of currently watched foreground Agents (for statusline / monitor).
---@return integer
function M.watched_count()
  return cached_watched_count
end

---Toggle 1-to-1 background dialog Watch for `target_buf` (or the focused / sole visible running Agent
---in the current tabpage). Never guesses a background target: when 0 or 2+ visible Agents exist and
---the cursor is not inside one, opens `:AVimAgents` so the user picks explicitly.
---Stops immediately if already watched; prompts the user to choose `auto` vs `allow_all` when starting.
---@param target_buf? integer
---@param opts? { label?: string, policy?: "auto"|"allow_all", on_done?: fun(active: boolean) }
---@return boolean handled
function M.toggle_watch(target_buf, opts)
  opts = opts or {}
  local ok_ap, ap = pcall(require, "agent-powers")
  if not (ok_ap and type(ap) == "table" and type(ap.watch) == "function") then
    vim.notify("aVim: agent-powers.nvim is required for dialog Watch", vim.log.levels.WARN)
    return false
  end

  if type(target_buf) ~= "number" then
    local cur = vim.api.nvim_get_current_buf()
    local cur_st = M.status(cur)
    if cur_st and cur_st.status == "running" and not is_bg_watcher(cur) then
      target_buf = cur
    else
      local visible = {}
      local seen = {}
      for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
          local b = vim.api.nvim_win_get_buf(w)
          if not seen[b] and not is_bg_watcher(b) then
            local st = M.status(b)
            if st and st.status == "running" then
              seen[b] = true
              visible[#visible + 1] = b
            end
          end
        end
      end
      if #visible == 1 then
        target_buf = visible[1]
      else
        require("avim.ui.agent_monitor").open()
        return false
      end
    end
  end

  if not vim.api.nvim_buf_is_valid(target_buf) or is_bg_watcher(target_buf) then
    return false
  end
  local st = M.status(target_buf)
  if not st or st.status ~= "running" then
    vim.notify("aVim: target Agent is not running", vim.log.levels.WARN)
    return false
  end

  if type(opts.policy) == "string" and opts.policy ~= "" then
    local live_snap = require("avim.agent.roles").snapshot()
    local active = ap.watch(target_buf, {
      policy = opts.policy,
      roles = live_snap.roles,
      watch = live_snap.watch,
      toggle = false,
    })
    if type(opts.on_done) == "function" then
      opts.on_done(active == true)
    end
    return active == true
  end

  if type(ap.watch_status) == "function" and ap.watch_status(target_buf) then
    if type(ap.unwatch) == "function" then
      ap.unwatch(target_buf)
    end
    if type(opts.on_done) == "function" then
      opts.on_done(false)
    end
    return true
  end

  local snap = require("avim.agent.roles").snapshot()
  local default_policy = (type(snap.watch) == "table" and snap.watch.policy == "allow_all") and "allow_all" or "auto"
  local display = opts.label or st.profile or "agent"
  local choices = {
    { id = "auto", label = "Auto", key = "a", hl = "AVimBadgeActive" },
    { id = "allow_all", label = "Allow All", key = "y", hl = "AVimBadgeError" },
  }
  local function apply_choice(choice)
    if not choice or not vim.api.nvim_buf_is_valid(target_buf) then
      return
    end
    local live_snap = require("avim.agent.roles").snapshot()
    local active = ap.watch(target_buf, {
      policy = choice.id,
      roles = live_snap.roles,
      watch = live_snap.watch,
    })
    if type(opts.on_done) == "function" then
      opts.on_done(active == true)
    end
  end

  require("avim.ui.dialogs").confirm({
    title = ("Watch · %s"):format(tostring(display)),
    default_id = default_policy,
    choices = choices,
  }, apply_choice)
  return true
end

local function refresh_wf_summary()
  local root = project.workspace_root() or project.root()
  local ap = package.loaded["agent-powers"]
  local items = M.running_for(root)
  local base = nil
  for _, item in ipairs(items) do
    if item.bufnr and vim.api.nvim_buf_is_valid(item.bufnr) then
      local wf = vim.b[item.bufnr].avim_workflow
      if type(wf) == "string" and wf ~= "" then
        local mode = vim.b[item.bufnr].avim_workflow_mode
        local show_tag = false
        if type(mode) == "string" and mode ~= "" then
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
            show_tag = def.supports_mode == true
          else
            show_tag = wf ~= "wiki"
          end
        end
        base = show_tag and ("%s [%s]"):format(wf, mode) or wf
        break
      end
    end
  end
  cached_wf_summary = base
end

local function refresh_summary()
  local ok, ab = pcall(require, "agent-buffer")
  if not ok or type(ab.list) ~= "function" then
    cached_running_count = 0
    cached_busy_count = 0
    cached_dialog_count = 0
    cached_watched_count = 0
    cached_summary = "Agents: n/a"
    return
  end
  local running = {}
  local busy_n = 0
  local dialog_n = 0
  for _, item in ipairs(ab.list()) do
    if item.status == "running" and vim.api.nvim_buf_is_valid(item.bufnr) and not is_bg_watcher(item.bufnr) then
      running[#running + 1] = item.profile
      if item.busy == true then
        busy_n = busy_n + 1
      end
      if item.in_dialog == true then
        dialog_n = dialog_n + 1
      end
    end
  end
  local ap = package.loaded["agent-powers"]
  cached_watched_count = (type(ap) == "table" and type(ap.watch_count) == "function") and (ap.watch_count() or 0) or 0
  cached_running_count = #running
  cached_busy_count = busy_n
  cached_dialog_count = dialog_n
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

---Return cached global Agent activity counts (for statusline indicators).
---@return { running: integer, busy: integer, dialog: integer, watched: integer }
function M.activity_summary()
  return {
    running = cached_running_count,
    busy = cached_busy_count,
    dialog = cached_dialog_count,
    watched = cached_watched_count,
  }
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

---Return running foreground Agent buffers sorted by most recently focused first, then most recently started.
---Hidden background dialog Watchers are excluded automatically.
---@return table[]
function M.running()
  local ok, ab = pcall(require, "agent-buffer")
  if not ok or type(ab.list) ~= "function" then
    return {}
  end
  local items = {}
  for _, item in ipairs(ab.list()) do
    if item.status == "running"
      and vim.api.nvim_buf_is_valid(item.bufnr)
      and not is_bg_watcher(item.bufnr)
    then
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
    vim.notify("aVim: no running agent buffer (press <leader>a␣ to open one)", vim.log.levels.WARN)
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
    for _, item in ipairs(filter_profile(M.running())) do
      if not target_root or type(item.cwd) ~= "string" or item.cwd == "" then
        items[#items + 1] = item
      end
    end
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
  local replace_in_place = dock_win ~= nil and vim.api.nvim_win_is_valid(dock_win)
  if not replace_in_place then
    local cur_win = vim.api.nvim_get_current_win()
    local cur_buf = vim.api.nvim_win_get_buf(cur_win)
    if vim.api.nvim_buf_is_valid(cur_buf) and require("avim.ui.board").is_sidebar_ft(vim.bo[cur_buf].filetype) then
      local cw = require("avim.ui.agent_dock_actions").find_content_win(cur_win)
      if cw and vim.api.nvim_win_is_valid(cw) then
        vim.api.nvim_set_current_win(cw)
        cur_buf = vim.api.nvim_win_get_buf(cw)
      end
    end
    if vim.api.nvim_buf_is_valid(cur_buf) and vim.bo[cur_buf].filetype == "avim-mode-placeholder" then
      replace_in_place = true
    end
  end
  local has_text = type(text) == "string" and text ~= ""
  local open_opts = {
    smods = replace_in_place and {} or { vertical = true },
    cwd = opts.cwd or target_root,
    prompt = has_text and text or nil,
    submit = opts.submit == true,
  }
  local open_fn = ab.open
  if target_root and type(ab.new) == "function" then
    local want_profile = opts.profile
    if type(want_profile) ~= "string" or want_profile == "" then
      local _, def_p = M.runnable_profiles()
      want_profile = def_p
    end
    for _, item in ipairs(M.running()) do
      if (not want_profile or item.profile == want_profile) and type(item.cwd) == "string" and item.cwd ~= "" and not platform.is_subpath(item.cwd, target_root) then
        open_fn = ab.new
        break
      end
    end
  end
  local new_buf
  if dock_win and vim.api.nvim_win_is_valid(dock_win) then
    vim.api.nvim_set_current_win(dock_win)
    dock.prepare_win_for_agent(dock_win)
    new_buf = open_fn(opts.profile, open_opts)
  else
    new_buf = open_fn(opts.profile, open_opts)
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

---Find the first non-floating window displaying `bufnr` across all tabpages (preferring current tab).
---@param bufnr integer
---@return integer|nil win, integer|nil tab, integer|nil tabnr
local function find_displayed_win(bufnr)
  local cur_tab = vim.api.nvim_get_current_tabpage()
  local tabs = { cur_tab }
  for _, t in ipairs(vim.api.nvim_list_tabpages()) do
    if t ~= cur_tab then
      tabs[#tabs + 1] = t
    end
  end
  for _, tab in ipairs(tabs) do
    if vim.api.nvim_tabpage_is_valid(tab) then
      for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
        if vim.api.nvim_win_is_valid(win)
          and vim.api.nvim_win_get_config(win).relative == ""
          and vim.api.nvim_win_get_buf(win) == bufnr
        then
          return win, tab, vim.api.nvim_tabpage_get_number(tab)
        end
      end
    end
  end
  return nil, nil, nil
end

local function find_code_buf_in_tab(tab)
  local board = require("avim.ui.board")
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
    if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_config(win).relative == "" then
      local b = vim.api.nvim_win_get_buf(win)
      if vim.api.nvim_buf_is_valid(b) and not M.is_agent_buf(b) and vim.bo[b].buftype == "" then
        local ft = vim.bo[b].filetype
        if ft ~= "avim-dashboard" and ft ~= "avim-docs-waiting" and not board.is_sidebar_ft(ft) then
          return b
        end
      end
    end
  end
  return nil
end

local function tab_has_code_pane(tab)
  return find_code_buf_in_tab(tab) ~= nil
end

local function find_workflow_in_tab(tab)
  if not (tab and vim.api.nvim_tabpage_is_valid(tab)) then
    return nil
  end
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
    if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_config(win).relative == "" then
      local b = vim.api.nvim_win_get_buf(win)
      if vim.api.nvim_buf_is_valid(b) then
        local wf = vim.b[b].avim_workflow
        if type(wf) == "string" and wf ~= "" then
          return wf
        end
      end
    end
  end
  return nil
end

local function record_origin_mode(bufnr)
  if type(bufnr) ~= "number" or not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  if type(vim.b[bufnr].avim_workflow) == "string" and vim.b[bufnr].avim_workflow ~= "" then
    vim.b[bufnr].avim_origin_mode = "workflow"
    return
  end
  if type(vim.b[bufnr].avim_origin_mode) == "string" and vim.b[bufnr].avim_origin_mode ~= "" then
    return
  end
  local _, tab = find_displayed_win(bufnr)
  tab = tab or vim.api.nvim_get_current_tabpage()
  if not vim.api.nvim_tabpage_is_valid(tab) then
    return
  end
  local tab_mode = vim.t[tab].avim_mode
  local tab_wf = find_workflow_in_tab(tab)
  if tab_mode == "workflow" or tab_wf then
    vim.b[bufnr].avim_origin_mode = "workflow"
    if tab_wf then
      vim.b[bufnr].avim_origin_workflow = tab_wf
    end
  elseif tab_mode == "agent" then
    vim.b[bufnr].avim_origin_mode = "agent"
  elseif tab_mode == "code" then
    vim.b[bufnr].avim_origin_mode = "code"
    local cb = find_code_buf_in_tab(tab)
    if cb then
      vim.b[bufnr].avim_origin_code_buf = cb
    end
  else
    local cb = find_code_buf_in_tab(tab)
    if cb then
      vim.b[bufnr].avim_origin_mode = "code"
      vim.b[bufnr].avim_origin_code_buf = cb
    else
      vim.b[bufnr].avim_origin_mode = "agent"
    end
  end
end

---Describe where a live Agent buffer currently resides (visible window, folded PaneGroup, or background)
---and compute a concise context tag for sidebar / switcher display.
---@param bufnr integer
---@return table
function M.locate(bufnr)
  local valid = type(bufnr) == "number" and vim.api.nvim_buf_is_valid(bufnr)
  local wf = valid and vim.b[bufnr].avim_workflow or nil
  local role = valid and vim.b[bufnr].avim_agent_role or nil
  local origin_mode = valid and vim.b[bufnr].avim_origin_mode or nil
  if type(wf) ~= "string" or wf == "" then wf = nil end
  if type(role) ~= "string" or role == "" then role = nil end
  if type(origin_mode) ~= "string" or origin_mode == "" then origin_mode = nil end

  local win, tab, tabnr = nil, nil, nil
  if valid then
    win, tab, tabnr = find_displayed_win(bufnr)
  end
  local pg = package.loaded["avim.ui.pane_group"]
  local pg_hit = (valid and type(pg) == "table" and type(pg.find_buf) == "function")
      and pg.find_buf(bufnr)
    or nil

  local location = "hidden"
  if win then
    location = "window"
  elseif pg_hit then
    location = "pane_group"
    win = pg_hit.win
    tab = pg_hit.tab
    tabnr = vim.api.nvim_tabpage_is_valid(tab) and vim.api.nvim_tabpage_get_number(tab) or nil
  end

  local origin_wf = valid and vim.b[bufnr].avim_origin_workflow or nil
  if type(origin_wf) ~= "string" or origin_wf == "" then origin_wf = nil end

  local multi_tab = #vim.api.nvim_list_tabpages() > 1
  -- Stable origin-based tags (never flip between chat/agent or split/code when hiding/showing):
  --   <workflow> | code | chat
  local base_tag
  if wf then
    base_tag = wf
  elseif origin_mode == "workflow" then
    base_tag = origin_wf or "workflow"
  elseif origin_mode == "code" or (location == "window" and tab and tab_has_code_pane(tab)) then
    base_tag = "code"
  else
    base_tag = "chat"
  end

  local context_tag = (multi_tab and tabnr) and (base_tag .. "·T" .. tostring(tabnr)) or base_tag
  return {
    location = location,
    win = win,
    tab = tab,
    tabnr = tabnr,
    in_current_tab = tab ~= nil and tab == vim.api.nvim_get_current_tabpage(),
    group_id = pg_hit and pg_hit.group_id or nil,
    member_idx = pg_hit and pg_hit.member_idx or nil,
    group_title = pg_hit and pg_hit.title or nil,
    workflow = wf,
    role = role,
    origin_mode = origin_mode,
    context_tag = context_tag,
  }
end

---Smart Jump directly to a running Agent buffer in its own layout/window:
---  1) Displayed in any window/tab -> closes transient right dock, switches tab, focuses that window.
---  2) Folded inside a PaneGroup -> closes transient right dock, switches tab, selects its pill.
---  3) Hidden in background -> restores its original Mode layout (Workflow / Coding+Agent / Agent Mode)
---     reusing the exact running buffer without duplicating windows inside an unrelated layout.
---@param bufnr integer
---@param opts? { dock_win?: integer, dock_side?: "left"|"right", mode?: "inplace"|"vsplit"|"hsplit"|"tab" }
---@return boolean
function M.jump_to(bufnr, opts)
  opts = opts or {}
  if type(bufnr) ~= "number" or not vim.api.nvim_buf_is_valid(bufnr) then
    return false
  end

  local mode = opts.mode or "inplace"
  if mode ~= "inplace" then
    if mode ~= "tab" and opts.dock_win and vim.api.nvim_win_is_valid(opts.dock_win) then
      local dock_actions = require("avim.ui.agent_dock_actions")
      local cw = dock_actions.find_content_win(opts.dock_win)
      if cw and vim.api.nvim_win_is_valid(cw) then
        vim.api.nvim_set_current_win(cw)
      end
    end
    if mode == "vsplit" then
      vim.cmd("vertical sbuffer " .. bufnr)
    elseif mode == "hsplit" then
      vim.cmd("sbuffer " .. bufnr)
    elseif mode == "tab" then
      vim.cmd("tab sbuffer " .. bufnr)
    end
    M.mark_focused(bufnr)
    if #vim.api.nvim_list_uis() > 0 then
      pcall(vim.cmd, "startinsert")
    end
    return true
  end

  -- Close any transient right-side Agent Dock before jumping so it never lingers or duplicates splits
  if opts.dock_side ~= "left" and opts.dock_win and vim.api.nvim_win_is_valid(opts.dock_win) then
    local dock_tab = vim.api.nvim_win_get_tabpage(opts.dock_win)
    if #vim.api.nvim_tabpage_list_wins(dock_tab) > 1 then
      pcall(vim.api.nvim_win_close, opts.dock_win, true)
    end
  end

  local loc = M.locate(bufnr)
  if loc.location == "window" and loc.win and vim.api.nvim_win_is_valid(loc.win) then
    if loc.tab and vim.api.nvim_tabpage_is_valid(loc.tab) then
      vim.api.nvim_set_current_tabpage(loc.tab)
    end
    vim.api.nvim_set_current_win(loc.win)
    M.mark_focused(bufnr)
    if #vim.api.nvim_list_uis() > 0 then
      pcall(vim.cmd, "startinsert")
    end
    return true
  end

  if loc.location == "pane_group" and loc.win and vim.api.nvim_win_is_valid(loc.win) then
    if loc.tab and vim.api.nvim_tabpage_is_valid(loc.tab) then
      vim.api.nvim_set_current_tabpage(loc.tab)
    end
    vim.api.nvim_set_current_win(loc.win)
    local pg = package.loaded["avim.ui.pane_group"]
    if type(pg) == "table" and type(pg.select) == "function" and loc.group_id and loc.member_idx then
      pg.select(loc.group_id, loc.member_idx)
    else
      vim.api.nvim_win_set_buf(loc.win, bufnr)
    end
    M.mark_focused(bufnr)
    if #vim.api.nvim_list_uis() > 0 then
      pcall(vim.cmd, "startinsert")
    end
    return true
  end

  -- Hidden / backgrounded buffer: restore its own layout cleanly (never dump into an unrelated layout)
  local st = M.status(bufnr)
  local root = (st and st.cwd) or project.workspace_root() or project.root()
  local modes = require("avim.ui.modes")

  if loc.workflow then
    local wf_mode = vim.b[bufnr].avim_workflow_mode
    modes.open_workflow({
      workflow = loc.workflow,
      mode = wf_mode,
      root = root,
      reuse_bufnr = bufnr,
    })
    return true
  end

  if loc.origin_mode == "workflow" then
    modes.open_workflow({
      workflow = vim.b[bufnr].avim_origin_workflow,
      root = root,
      focus_bufnr = bufnr,
      split_dir = vim.b[bufnr].avim_origin_split,
    })
    return true
  end

  if loc.origin_mode == "code" then
    modes.open_code({
      root = root,
      code_buf = vim.b[bufnr].avim_origin_code_buf,
      agent_buf = bufnr,
      split_dir = vim.b[bufnr].avim_origin_split,
    })
    return true
  end

  modes.open_agent({
    root = root,
    bufnr = bufnr,
    peer_buf = vim.b[bufnr].avim_origin_peer_buf,
    split_dir = vim.b[bufnr].avim_origin_split,
  })
  return true
end

---Restart a running Agent buffer in its own layout/window while preserving its PaneGroup
---membership and all aVim origin/workflow buffer metadata (safe to invoke from `winfixbuf` sidebars
---or config file buffers without ever clobbering the caller's window).
---@param old_buf integer
---@return integer|nil new_buf
function M.restart_buf(old_buf)
  if type(old_buf) ~= "number" or not vim.api.nvim_buf_is_valid(old_buf) then
    return nil
  end
  if not M.is_agent_buf(old_buf) or is_bg_watcher(old_buf) then
    vim.notify("aVim: current buffer is not an Agent buffer", vim.log.levels.WARN)
    return nil
  end
  local ok_ab, ab = pcall(require, "agent-buffer")
  if not (ok_ab and type(ab) == "table" and type(ab.restart) == "function") then
    return nil
  end

  local carry_keys = {
    "avim_workflow",
    "avim_workflow_mode",
    "avim_agent_role",
    "avim_origin_mode",
    "avim_origin_workflow",
    "avim_origin_code_buf",
    "avim_origin_peer_buf",
    "avim_origin_split",
  }
  local carried = {}
  for _, k in ipairs(carry_keys) do
    if vim.b[old_buf][k] ~= nil then
      carried[k] = vim.b[old_buf][k]
    end
  end

  M.jump_to(old_buf)
  if vim.api.nvim_get_current_buf() ~= old_buf then
    return nil
  end
  local target_win = vim.api.nvim_get_current_win()
  local pg = package.loaded["avim.ui.pane_group"]
  local grp = (type(pg) == "table" and type(pg.for_win) == "function") and pg.for_win(target_win) or nil
  if grp then
    grp._restoring = true
  end

  local ok_r, new_buf = pcall(ab.restart, { smods = {} })
  local restarted = ok_r and type(new_buf) == "number" and vim.api.nvim_buf_is_valid(new_buf)
  if restarted then
    for k, v in pairs(carried) do
      vim.b[new_buf][k] = v
    end
  end
  if grp then
    if restarted and type(pg.replace_member) == "function" then
      pg.replace_member(grp.id, old_buf, new_buf)
    else
      grp._restoring = nil
    end
  end
  if restarted then
    M.mark_focused(new_buf)
    return new_buf
  end
  return nil
end

---Open (or reuse within the same Mode) an Agent buffer without hijacking sessions from other Modes.
---For example, opening `<leader>av` in Coding Mode never steals a Workflow or Agent-Mode session,
---and opening `<leader>av` inside Workflow Mode spawns an isolated instance belonging to that Workflow layout.
---@param profile? string
---@param opts? { mode?: "code"|"agent"|"workflow", smods?: table, cwd?: string, defer_insert?: boolean, force_new?: boolean, code_buf?: integer }
---@return integer|nil bufnr
function M.open_for_mode(profile, opts)
  opts = opts or {}
  local ok_ab, ab = pcall(require, "agent-buffer")
  if not (ok_ab and type(ab) == "table" and type(ab.open) == "function") then
    vim.notify("aVim: agent-buffer.nvim is not loaded", vim.log.levels.ERROR)
    return nil
  end
  local target_mode = (opts.mode == "agent" or opts.mode == "workflow") and opts.mode or "code"
  local cwd = opts.cwd or project.workspace_root() or project.root()
  local cur_tab = vim.api.nvim_get_current_tabpage()
  local cur_win_before = vim.api.nvim_get_current_win()
  local cur_buf_before = vim.api.nvim_get_current_buf()
  local smods = opts.smods or {}
  local split_dir = smods.horizontal and "horizontal" or (smods.vertical and "vertical" or nil)
  -- Never split a narrow left-pinned sidebar when invoking <leader>av / <leader>as from the sidebar
  if split_dir and vim.api.nvim_buf_is_valid(cur_buf_before) and require("avim.ui.board").is_sidebar_ft(vim.bo[cur_buf_before].filetype) then
    local cw = require("avim.ui.agent_dock_actions").find_content_win(cur_win_before)
    if cw and vim.api.nvim_win_is_valid(cw) then
      vim.api.nvim_set_current_win(cw)
      cur_buf_before = vim.api.nvim_win_get_buf(cw)
    end
  end
  -- Replace an empty mode landing placeholder in-place instead of splitting it beside the new Agent
  if split_dir and vim.api.nvim_buf_is_valid(cur_buf_before) and vim.bo[cur_buf_before].filetype == "avim-mode-placeholder" then
    smods = {}
    split_dir = nil
  end
  local code_buf = opts.code_buf or (target_mode == "code" and find_code_buf_in_tab(cur_tab) or nil)
  local active_wf = target_mode == "workflow" and find_workflow_in_tab(cur_tab) or nil
  local peer_buf = (split_dir and target_mode == "agent" and M.is_agent_buf(cur_buf_before)) and cur_buf_before or nil

  local resolved_prof = profile
  if type(resolved_prof) ~= "string" or resolved_prof == "" then
    local _, def_p = M.runnable_profiles()
    resolved_prof = def_p or M.profiles()[1]
  end

  local live_all = M.running()
  local matching_buf = nil
  local any_same_profile = false
  for _, item in ipairs(live_all) do
    if not resolved_prof or item.profile == resolved_prof then
      any_same_profile = true
      local b = item.bufnr
      local wf = vim.b[b].avim_workflow
      local om = vim.b[b].avim_origin_mode
      local is_wf_role = (type(wf) == "string" and wf ~= "")
      local same_project = type(item.cwd) == "string" and platform.is_subpath(item.cwd, cwd)
      local mode_matches = same_project and (not is_wf_role) and (om == target_mode or (target_mode == "code" and om == nil))
      if mode_matches and target_mode == "workflow" and active_wf then
        local owf = vim.b[b].avim_origin_workflow
        if type(owf) == "string" and owf ~= "" and owf ~= active_wf then
          mode_matches = false
        end
      end
      -- When explicitly splitting, never re-mount a buffer that is already displayed in a window or folded in a PaneGroup
      if mode_matches and split_dir then
        local shown_w = find_displayed_win(b)
        local pg = package.loaded["avim.ui.pane_group"]
        local in_pg = (type(pg) == "table" and type(pg.find_buf) == "function") and pg.find_buf(b) ~= nil or false
        if shown_w ~= nil or in_pg then
          mode_matches = false
        end
      end
      if mode_matches and not matching_buf then
        matching_buf = b
      end
    end
  end

  local function tag_origin(b)
    if vim.b[b].avim_workflow then
      return
    end
    if not vim.b[b].avim_origin_mode then
      vim.b[b].avim_origin_mode = target_mode
    end
    if split_dir then
      vim.b[b].avim_origin_split = split_dir
    end
    if target_mode == "workflow" and active_wf then
      vim.b[b].avim_origin_workflow = active_wf
    elseif target_mode == "code" and code_buf and vim.api.nvim_buf_is_valid(code_buf) then
      vim.b[b].avim_origin_code_buf = code_buf
    elseif peer_buf and peer_buf ~= b and vim.api.nvim_buf_is_valid(peer_buf) then
      vim.b[b].avim_origin_peer_buf = peer_buf
    end
  end

  if matching_buf and not opts.force_new and vim.api.nvim_buf_is_valid(matching_buf) then
    if smods.tab and smods.tab >= 0 then
      vim.cmd("tab sbuffer " .. matching_buf)
    elseif smods.vertical then
      vim.cmd("vertical sbuffer " .. matching_buf)
    elseif smods.horizontal then
      vim.cmd("sbuffer " .. matching_buf)
    else
      vim.api.nvim_set_current_buf(matching_buf)
    end
    tag_origin(matching_buf)
    M.mark_focused(matching_buf)
    if not opts.defer_insert and #vim.api.nvim_list_uis() > 0 then
      pcall(vim.cmd, "startinsert")
    end
    return matching_buf
  end

  local use_new = (opts.force_new == true or any_same_profile) and type(ab.new) == "function"
  local bufnr = use_new
      and ab.new(resolved_prof, { smods = smods, cwd = cwd, defer_insert = opts.defer_insert == true })
    or ab.open(resolved_prof, { smods = smods, cwd = cwd, defer_insert = opts.defer_insert == true })
  if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
    tag_origin(bufnr)
    M.mark_focused(bufnr)
  end
  return bufnr
end

---Shared running Agent buffer switcher (lists every live foreground Agent with state & location, Smart Jumps on pick).
function M.switch_running()
  local items = M.running()
  if #items == 0 then
    vim.notify("aVim: no running agent buffers (press <leader>a␣ to start one)", vim.log.levels.INFO)
    return
  end
  vim.ui.select(items, {
    prompt = "Jump to running Agent:",
    format_item = function(item)
      local loc = M.locate(item.bufnr)
      local st_tag = item.in_dialog and "wait" or (item.busy and "busy" or "idle")
      local role = loc.role and (loc.role:gsub("^%l", string.upper) .. " · ") or ""
      return ("%s%s@%d [%s · %s]  %s"):format(role, item.profile, item.bufnr, st_tag, loc.context_tag, item.cwd or "")
    end,
  }, function(choice)
    if choice and vim.api.nvim_buf_is_valid(choice.bufnr) then
      M.jump_to(choice.bufnr)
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
  local ok_roles, roles_mod = pcall(require, "avim.agent.roles")
  if ok_roles and type(roles_mod) == "table" and type(roles_mod.sync_runtime) == "function" then
    pcall(roles_mod.sync_runtime, { persist = false })
  end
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
    callback = function(ev)
      local opened_buf = type(ev.data) == "table" and ev.data.bufnr or nil
      -- Defer until after callers (e.g. agent-powers) finish tagging avim_agent_role / avim_workflow
      vim.schedule(function()
        if opened_buf then
          record_origin_mode(opened_buf)
        end
        refresh_summary()
        refresh_wf_summary()
        pcall(vim.cmd.redrawstatus)
      end)
    end,
    desc = "Record Agent origin layout & refresh cached agent/workflow summary on open",
  })

  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "AgentBufferExit",
    callback = function()
      if type(vim.v.exiting) == "number" then
        return
      end
      refresh_summary()
      refresh_wf_summary()
      vim.schedule(function()
        if type(vim.v.exiting) ~= "number" then
          pcall(vim.cmd.redrawstatus)
        end
      end)
    end,
    desc = "Refresh cached agent & workflow summary on exit",
  })

  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "AgentBufferActivity",
    callback = function()
      if type(vim.v.exiting) == "number" then
        return
      end
      refresh_summary()
      vim.schedule(function()
        if type(vim.v.exiting) ~= "number" then
          pcall(vim.cmd.redrawstatus)
        end
      end)
    end,
    desc = "Refresh cached agent busy/dialog indicators on activity change",
  })

  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "AgentPowersWatchChanged",
    callback = function()
      if type(vim.v.exiting) == "number" then
        return
      end
      refresh_summary()
      vim.schedule(function()
        if type(vim.v.exiting) ~= "number" then
          pcall(vim.cmd.redrawstatus)
        end
      end)
    end,
    desc = "Refresh cached agent Watch indicator when Watch toggles",
  })

  vim.api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, {
    group = group,
    callback = function(ev)
      if type(vim.v.exiting) == "number" then
        return
      end
      -- AgentBufferCleanup may run before this handler and clear agent-buffer state,
      -- so also refresh whenever any Agent was tracked as running or a terminal buffer closes.
      local is_term = vim.api.nvim_buf_is_valid(ev.buf) and vim.bo[ev.buf].buftype == "terminal"
      if cached_running_count > 0 or M.is_agent_buf(ev.buf) or is_term then
        vim.schedule(function()
          if type(vim.v.exiting) == "number" then
            return
          end
          refresh_summary()
          refresh_wf_summary()
          pcall(vim.cmd.redrawstatus)
          local dock = package.loaded["avim.ui.agent_dock"]
          if type(dock) == "table" and type(dock.refresh_all) == "function" then
            dock.refresh_all()
          end
          local wdock = package.loaded["avim.ui.workflow_dock"]
          if type(wdock) == "table" and type(wdock.refresh_all) == "function" then
            wdock.refresh_all()
          end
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
