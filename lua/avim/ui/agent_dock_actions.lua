-- Panel-native actions, floating Keymap Help (`?` / `g?`), and Agent Info Card (`K` / `i`)
-- shared by the CLI Agent Dock (`avim-agent-dock`) and Running Agents Monitor (`avim-agent-monitor`).

local agent = require("avim.agent")
local board = require("avim.ui.board")
local roles = require("avim.agent.roles")

local M = {}

M.HELP_SECTIONS = {
  {
    title = "Navigation",
    items = {
      { key = "j / k", desc = "Next / previous item" },
      { key = "gg / G", desc = "Jump to first / last item" },
      { key = "⌃h / ⌃l", desc = "Switch focus between adjacent panes" },
    },
  },
  {
    title = "Launch & Open",
    items = {
      { key = "↵ / o / l", desc = "Jump to running Agent / launch CLI / run action" },
      { key = "1 - 9", desc = "Instant launch installed Agent #1 - #9" },
      { key = "n", desc = "Spawn a new instance of highlighted Agent" },
      { key = "v / s", desc = "Open Agent in vertical split / horizontal split" },
    },
  },
  {
    title = "Manage & Inspect",
    items = {
      { key = "K / i", desc = "Inspect Agent details (state, location, path, configs)" },
      { key = "d", desc = "Set highlighted Agent as Main (default)" },
      { key = "m / p", desc = "Assign global Role / open Role Settings" },
      { key = "c", desc = "Edit highlighted Agent's CLI config files" },
      { key = "R / x", desc = "Restart / kill highlighted Agent (instance or profile)" },
      { key = "a / D", desc = "Add custom CLI Agent / remove custom CLI" },
      { key = "y", desc = "Copy executable path to clipboard" },
    },
  },
  {
    title = "Filter & Refresh",
    items = {
      { key = "/  or  f", desc = "Filter Agents by name or vendor (⎋ clears)" },
      { key = "r", desc = "Rescan PATH and refresh running statuses" },
      { key = "? / g?", desc = "Toggle this keymap help popup" },
      { key = "q", desc = "Close CLI Agent List" },
    },
  },
}

local function bind_close_keys(buf, win, extra_keys)
  local function close()
    if vim.api.nvim_win_is_valid(win) then
      pcall(vim.api.nvim_win_close, win, true)
    end
  end
  local extra = { "<CR>" }
  for _, k in ipairs(extra_keys or {}) do
    extra[#extra + 1] = k
  end
  board.bind_modal_keys(buf, close, {
    extra_close_keys = extra,
    close_on_leave = true,
  })
end

---Open buffer-local Keymap Help for the CLI Agent Dock (`?` / `g?`).
---@return integer|nil win, integer|nil buf
function M.show_help()
  return board.show_keymap_help({
    title = " CLI Agent Dock · Keymaps ",
    ns = "avim_agent_dock_help",
    sections = M.HELP_SECTIONS,
    key_width = 16,
  })
end

---Open a floating Agent Info Card (`K` / `i`) inspecting binary path, running jobs, and configs.
---@param entry table
---@return integer|nil win, integer|nil buf
function M.show_info(entry)
  if type(entry) ~= "table" then
    return nil, nil
  end
  local buf = board.create_scratch("avim-help")
  local ns = vim.api.nvim_create_namespace("avim_agent_dock_info")
  local lines = { "" }
  local spans_by_row = {}

  local function push(segs)
    local l, sp = board.build_row(segs)
    lines[#lines + 1] = l
    if sp and #sp > 0 then
      spans_by_row[#lines] = sp
    end
  end

  local function kv(label, val, val_hl)
    push({
      { "  " },
      { label, "AVimMuted", 13 },
      { tostring(val or "-"), val_hl or "AVimLabel" },
    })
  end

  local profile_id = entry.profile or entry.id
  local is_instance = entry.kind == "running" and type(entry.bufnr) == "number"

  push({
    { "  " },
    { entry.logo or "", (entry.installed or entry.running) and (entry.hl or "AVimAgentCustom") or "AVimMuted" },
    { "  " },
    { entry.name, "AVimTitle" },
    { entry.vendor and ("   (" .. entry.vendor .. ")") or "", "AVimMuted" },
  })
  lines[#lines + 1] = ""

  local status_label, status_hl
  if is_instance then
    if entry.in_dialog then
      status_label = "waiting on dialog"
      status_hl = "AVimBadgeGate"
    elseif entry.busy then
      status_label = "working (active output)"
      status_hl = "AVimBadgeActive"
    else
      status_label = "running · idle"
      status_hl = "AVimBadgeActive"
    end
  else
    status_label = entry.running and ("running (" .. tostring(entry.running_count) .. " active)")
      or (entry.installed and (entry.is_default and "installed · session default" or "installed · ready") or "not installed on PATH")
    status_hl = entry.running and "AVimBadgeActive" or (entry.installed and "AVimLabel" or "AVimBadgeGate")
  end

  local watch_info = is_instance and (entry.watch or agent.watch_status(entry.bufnr)) or nil
  kv("Profile:", profile_id, "AVimKey")
  kv("Status:", status_label, status_hl)
  if is_instance then
    local loc = entry.loc or agent.locate(entry.bufnr)
    kv("Buffer:", "#" .. tostring(entry.bufnr), "AVimKey")
    kv("Location:", loc.context_tag or loc.location or "hidden", "AVimBrandTeal")
    if watch_info then
      kv("Watch:", ("active (%s · %s)"):format(tostring(watch_info.watcher), tostring(watch_info.policy)), "AVimBrandTeal")
    end
    if entry.cwd and entry.cwd ~= "" then
      kv("Directory:", entry.cwd, "AVimMuted")
    end
  end
  local spawn_cmd = entry.spawn_cmd
  local resolved_path = entry.resolved_path
  if not resolved_path or not spawn_cmd then
    local ok_ab, ab = pcall(require, "agent-buffer")
    if ok_ab and type(ab) == "table" then
      local prof = type(ab.profile) == "function" and ab.profile(profile_id) or nil
      local cmd_bin = (type(prof) == "table" and type(prof.cmd) == "table" and type(prof.cmd[1]) == "string")
          and prof.cmd[1]
        or spawn_cmd
        or profile_id
      spawn_cmd = spawn_cmd or cmd_bin
      if not resolved_path and type(cmd_bin) == "string" and cmd_bin ~= "" then
        resolved_path = (type(ab.resolve_cmd) == "function" and ab.resolve_cmd(cmd_bin, prof and prof.cwd))
          or require("avim.core.platform").resolve_executable(cmd_bin)
      end
    end
  end
  kv("Command:", spawn_cmd or profile_id)
  kv("Executable:", resolved_path or "(not found on PATH)", resolved_path and "AVimLabel" or "AVimMuted")

  -- Compact live screen tail preview (and on-demand Watch activity) when inspecting a running instance
  if is_instance then
    local ok_ab, ab = pcall(require, "agent-buffer")
    if ok_ab and type(ab) == "table" and type(ab.read) == "function" then
      local function push_tail_section(section_title, target_buf, max_rows)
        local tail_txt = ab.read(target_buf, { lines = 16 })
        if type(tail_txt) == "string" and tail_txt:find("%S") then
          local tail_lines = {}
          for _, l in ipairs(vim.split(tail_txt, "\n", { plain = true })) do
            if l:find("%S") then
              tail_lines[#tail_lines + 1] = l
            end
          end
          if #tail_lines > 0 then
            local start_i = math.max(1, #tail_lines - max_rows + 1)
            lines[#lines + 1] = ""
            push({ { "  " }, { section_title, "AVimSection" } })
            for i = start_i, #tail_lines do
              push({ { "    " }, { board.truncate_display(tail_lines[i], 74), "AVimMuted" } })
            end
          end
        end
      end
      push_tail_section("Recent Output", entry.bufnr, 8)
      if watch_info and type(watch_info.bufnr) == "number" and vim.api.nvim_buf_is_valid(watch_info.bufnr) then
        push_tail_section(
          ("Watch Activity (%s · %s)"):format(tostring(watch_info.watcher), tostring(watch_info.policy)),
          watch_info.bufnr,
          6
        )
      end
    end
  end

  -- Running instances detail (for profile rows)
  if not is_instance then
    local active_jobs = {}
    for _, item in ipairs(agent.running()) do
      if item.profile == profile_id then
        active_jobs[#active_jobs + 1] = item
      end
    end
    if #active_jobs > 0 then
      lines[#lines + 1] = ""
      push({ { "  " }, { "Running Instances", "AVimSection" } })
      for _, job in ipairs(active_jobs) do
        local loc = agent.locate(job.bufnr)
        local dot = job.in_dialog and "◆" or "●"
        local dhl = job.in_dialog and "AVimBadgeGate" or "AVimBadgeActive"
        push({
          { "    " .. dot .. " ", dhl },
          { ("buf #%d"):format(job.bufnr), "AVimKey", 10 },
          { ("[%s] "):format(loc.context_tag), "AVimBrandTeal" },
          { job.cwd or "", "AVimMuted" },
        })
      end
    end
  end

  -- Known config files (if agent_config module is available)
  local has_configs = false
  local ok_ac, ac = pcall(require, "avim.agent_config")
  if ok_ac and type(ac.discover) == "function" then
    local cfg_hits = {}
    for _, cf in ipairs(ac.discover()) do
      if cf.profile == profile_id then
        cfg_hits[#cfg_hits + 1] = cf
      end
    end
    if #cfg_hits > 0 then
      has_configs = true
      lines[#lines + 1] = ""
      push({ { "  " }, { "Config Files (press c to edit)", "AVimSection" } })
      for _, cf in ipairs(cfg_hits) do
        push({
          { "    " },
          { cf.exists and "✓" or "·", cf.exists and "AVimBadgeActive" or "AVimMuted", 2 },
          { cf.label, "AVimLabel", 26 },
          { " " },
          { cf.path, "AVimMuted" },
        })
      end
    end
  end

  lines[#lines + 1] = ""
  push({
    { "  " },
    { has_configs and "Press c to edit config · q, K, or ⎋ to close" or "Press q, K, or ⎋ to close", "AVimMuted" },
  })

  board.render(buf, ns, lines, spans_by_row)
  local win = board.open_centered_float(buf, {
    title = (" Agent Info · %s "):format(entry.name),
    max_width = 82,
    min_width = 58,
    target_height = math.min(#lines + 1, 26),
    min_height = 10,
  })
  bind_close_keys(buf, win, { "K", "i" })
  if has_configs then
    vim.keymap.set("n", "c", function()
      if vim.api.nvim_win_is_valid(win) then
        pcall(vim.api.nvim_win_close, win, true)
      end
      local mon = package.loaded["avim.ui.agent_monitor"]
      if type(mon) == "table" and type(mon.close) == "function" then
        pcall(mon.close, { restore_focus = true })
      end
      M.edit_config(entry)
    end, { buffer = buf, silent = true, nowait = true, desc = "Edit Agent config file" })
  end
  return win, buf
end

---Find a non-sidebar editing window in the current tabpage (e.g. Center Dashboard or code buffer).
---@param exclude_win? integer
---@return integer|nil
function M.find_content_win(exclude_win)
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if w ~= exclude_win and vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
      local b = vim.api.nvim_win_get_buf(w)
      local ft = vim.api.nvim_buf_is_valid(b) and vim.bo[b].filetype or ""
      if not board.is_sidebar_ft(ft) then
        return w
      end
    end
  end
  return nil
end

---Set `entry` as the sole MAIN Agent (and default agent-buffer profile), persisted in roles.json.
---@param entry table
---@param ensure_registered fun(entry: table): boolean
---@param on_refresh? fun()
---@return boolean
function M.set_default(entry, ensure_registered, on_refresh)
  if type(entry) ~= "table" or (not entry.installed and not entry.running) then
    vim.notify("aVim: only an installed Agent can be set as Main", vim.log.levels.WARN)
    return false
  end
  if not entry.configured then
    ensure_registered(entry)
  end
  roles.set_main(entry.id)
  vim.notify("aVim: Main Agent set to " .. entry.name .. " (" .. entry.id .. ")", vim.log.levels.INFO)
  if type(on_refresh) == "function" then
    on_refresh()
  end
  return true
end

---Interactively assign or toggle a global Role (`main`/`worker`/`helper`/`auditor`/`none`) for `entry`.
---@param entry table
---@param ensure_registered fun(entry: table): boolean
---@param on_refresh? fun()
function M.assign_role(entry, ensure_registered, on_refresh)
  if type(entry) ~= "table" or (not entry.installed and not entry.running) then
    vim.notify("aVim: install an Agent first before assigning a role", vim.log.levels.WARN)
    return
  end
  if not entry.configured then
    ensure_registered(entry)
  end
  local cur_roles = roles.roles_for(entry.id)
  local has = {}
  for _, r in ipairs(cur_roles) do
    has[r] = true
  end
  local items = {
    { id = "main", label = "Main      — Planner & orchestrator (unique)" .. (has.main and "  [active]" or "") },
    { id = "worker", label = "Worker    — Primary executor & code builder" .. (has.worker and "  [active]" or "") },
    { id = "helper", label = "Helper    — Read-only file / docs / web assistant" .. (has.helper and "  [active]" or "") },
    { id = "auditor", label = "Auditor   — Independent quality gatekeeper & critic" .. (has.auditor and "  [active]" or "") },
    { id = "wiki", label = "Wiki      — Dedicated Wiki vault & incremental sync" .. (has.wiki and "  [active]" or "") },
    { id = "none", label = "None      — Clear secondary roles (manual summon only)" },
  }
  vim.ui.select(items, {
    prompt = ("Assign global Role for %s (%s):"):format(entry.name, entry.id),
    format_item = function(item) return item.label end,
  }, function(choice)
    if not choice then
      return
    end
    roles.assign(entry.id, choice.id)
    local badge = roles.badge_for(entry.id) or "none"
    vim.notify(("aVim: %s role updated -> [%s]"):format(entry.name, badge), vim.log.levels.INFO)
    if type(on_refresh) == "function" then
      on_refresh()
    end
  end)
end

---Open the CLI config picker scoped to `entry.id` inside the center content window.
---@param entry table
---@param dock_win? integer
function M.edit_config(entry, dock_win)
  if type(entry) ~= "table" then
    return
  end
  local ok_ac, ac = pcall(require, "avim.agent_config")
  if not (ok_ac and type(ac.pick) == "function") then
    vim.notify("aVim: agent_config module is disabled", vim.log.levels.WARN)
    return
  end
  local target_win = M.find_content_win(dock_win)
  if target_win and vim.api.nvim_win_is_valid(target_win) then
    vim.api.nvim_set_current_win(target_win)
  end
  ac.pick(entry.profile or entry.id)
end

---Kill the highlighted running Agent instance (for `kind == "running"`) or all running instances of `entry.id`.
---@param entry table
---@param on_refresh? fun()
---@return integer killed_count
function M.kill_agent(entry, on_refresh)
  if type(entry) ~= "table" or not entry.running then
    vim.notify(("aVim: no running '%s' agent to stop"):format(entry and entry.name or ""), vim.log.levels.INFO)
    return 0
  end
  local ok_ab, ab = pcall(require, "agent-buffer")
  if not ok_ab then
    return 0
  end
  local killed = 0
  if entry.kind == "running" and type(entry.bufnr) == "number" then
    if vim.api.nvim_buf_is_valid(entry.bufnr) then
      local ok_k, stopped = pcall(ab.kill, { bufnr = entry.bufnr })
      if not ok_k or not stopped then
        pcall(vim.api.nvim_buf_delete, entry.bufnr, { force = true })
      end
      killed = 1
    end
    if killed > 0 then
      vim.notify(("aVim: stopped %s (#%d)"):format(entry.name or entry.profile or "agent", entry.bufnr), vim.log.levels.INFO)
    end
  else
    for _, item in ipairs(agent.running()) do
      if item.profile == entry.id and vim.api.nvim_buf_is_valid(item.bufnr) then
        local ok_k, stopped = pcall(ab.kill, { bufnr = item.bufnr })
        if not ok_k or not stopped then
          pcall(vim.api.nvim_buf_delete, item.bufnr, { force = true })
        end
        killed = killed + 1
      end
    end
    if killed > 0 then
      vim.notify(("aVim: stopped %d running '%s' instance(s)"):format(killed, entry.name), vim.log.levels.INFO)
    end
  end
  if type(on_refresh) == "function" then
    vim.schedule(on_refresh)
  end
  return killed
end

---Restart the highlighted running Agent instance (or most recently focused instance of `entry.id`).
---@param entry table
---@param on_refresh? fun()
---@return boolean
function M.restart_agent(entry, on_refresh)
  if type(entry) ~= "table" or not entry.running then
    vim.notify(("aVim: no running '%s' agent to restart"):format(entry and entry.name or ""), vim.log.levels.INFO)
    return false
  end
  local target_buf = nil
  if entry.kind == "running" and type(entry.bufnr) == "number" and vim.api.nvim_buf_is_valid(entry.bufnr) then
    target_buf = entry.bufnr
  else
    local profile_id = entry.profile or entry.id
    for _, item in ipairs(agent.running()) do
      if item.profile == profile_id and vim.api.nvim_buf_is_valid(item.bufnr) then
        target_buf = item.bufnr
        break
      end
    end
  end
  if not target_buf then
    vim.notify(("aVim: no running '%s' agent to restart"):format(entry.name or entry.id or ""), vim.log.levels.INFO)
    return false
  end
  local new_buf = agent.restart_buf(target_buf)
  if type(on_refresh) == "function" then
    vim.schedule(on_refresh)
  end
  return new_buf ~= nil
end

---Copy executable path to clipboard.
---@param entry table
---@return boolean
function M.yank(entry)
  if type(entry) ~= "table" then
    return false
  end
  local text = entry.resolved_path
  if not text or text == "" then
    vim.notify("aVim: no executable path to copy for " .. tostring(entry.name), vim.log.levels.INFO)
    return false
  end
  pcall(vim.fn.setreg, "+", text)
  pcall(vim.fn.setreg, '"', text)
  vim.notify(("aVim: copied executable path — %s"):format(text), vim.log.levels.INFO)
  return true
end

return M
