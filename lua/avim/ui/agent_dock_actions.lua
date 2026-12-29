-- Panel-native actions, floating Keymap Help (`?` / `g?`), and Agent Info Card (`K` / `i`)
-- for the right-docked CLI Agent Dock (`avim-agent-dock`).

local agent = require("avim.agent")
local board = require("avim.ui.board")
local roles = require("avim.agent.roles")

local M = {}

M.HELP_SECTIONS = {
  {
    title = "Navigation",
    items = {
      { key = "j / k", desc = "Next / previous Agent (skips headers & dividers)" },
      { key = "<Tab>", desc = "Jump between INSTALLED and DISCOVER sections" },
      { key = "gg / G", desc = "Jump to first / last Agent" },
      { key = "<C-h> / <C-l>", desc = "Switch focus between Explorer, Center, and Dock" },
    },
  },
  {
    title = "Launch & Open",
    items = {
      { key = "<CR> / o / l", desc = "Launch / focus Agent in-place (or install hint)" },
      { key = "1 - 9", desc = "Instant launch installed Agent #1 - #9" },
      { key = "n", desc = "Spawn a new instance of highlighted Agent" },
      { key = "v / s / t", desc = "Open Agent in vertical split / horizontal split / new tab" },
    },
  },
  {
    title = "Manage & Inspect",
    items = {
      { key = "K / i", desc = "Inspect Agent details (role, path, jobs, configs)" },
      { key = "d", desc = "Set highlighted Agent as MAIN (default)" },
      { key = "m", desc = "Assign global Role (worker / helper / auditor / none)" },
      { key = "c", desc = "Edit highlighted Agent's CLI config files" },
      { key = "R / x", desc = "Restart / kill running instance of highlighted Agent" },
      { key = "y", desc = "Copy binary path (or install command) to clipboard" },
    },
  },
  {
    title = "Filter & View",
    items = {
      { key = "/  or  f", desc = "Filter Agents by name or vendor (<Esc> clears)" },
      { key = "H", desc = "Toggle DISCOVER section visibility" },
      { key = "r", desc = "Rescan PATH and refresh running statuses" },
      { key = "? / g?", desc = "Toggle this keymap help popup" },
      { key = "q", desc = "Close CLI Agent Dock" },
    },
  },
}

local function bind_close_keys(buf, win, extra_keys)
  local function close()
    if vim.api.nvim_win_is_valid(win) then
      pcall(vim.api.nvim_win_close, win, true)
    end
  end
  local bopts = { buffer = buf, silent = true, nowait = true }
  for _, k in ipairs({ "q", "<Esc>", "<CR>" }) do
    vim.keymap.set("n", k, close, bopts)
  end
  for _, k in ipairs(extra_keys or {}) do
    vim.keymap.set("n", k, close, bopts)
  end
end

---Open the floating rounded Keymap Help popup for the CLI Agent Dock (`?` / `g?`).
---@return integer win, integer buf
function M.show_help()
  local buf = board.create_scratch("avim-help")
  local ns = vim.api.nvim_create_namespace("avim_agent_dock_help")
  local lines = { "" }
  local spans_by_row = {}

  local function push(segs)
    local l, sp = board.build_row(segs)
    lines[#lines + 1] = l
    if sp and #sp > 0 then
      spans_by_row[#lines] = sp
    end
  end

  for idx, sec in ipairs(M.HELP_SECTIONS) do
    if idx > 1 then
      lines[#lines + 1] = ""
    end
    push({ { "  " }, { sec.title, "AVimSection" } })
    for _, item in ipairs(sec.items) do
      push({
        { "    " },
        { item.key, "AVimKey", 16 },
        { "  " },
        { item.desc, "AVimLabel" },
      })
    end
  end
  lines[#lines + 1] = ""
  push({ { "  " }, { "Press ?, q, or <Esc> to close", "AVimMuted" } })

  board.render(buf, ns, lines, spans_by_row)
  local win = board.open_centered_float(buf, {
    title = " CLI Agent Dock · Keymaps ",
    max_width = 74,
    min_width = 56,
    target_height = math.min(#lines + 1, 30),
    min_height = 14,
  })
  bind_close_keys(buf, win, { "?" })
  return win, buf
end

---Open a floating Agent Info Card (`K` / `i`) inspecting binary path, running jobs, configs, and install command.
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

  push({
    { "  " },
    { entry.logo or "", entry.installed and (entry.hl or "AVimAgentCustom") or "AVimMuted" },
    { "  " },
    { entry.name, "AVimTitle" },
    { "   (" .. entry.vendor .. ")", "AVimMuted" },
  })
  lines[#lines + 1] = ""

  local status_label = entry.running and ("running (" .. tostring(entry.running_count) .. " active)")
    or (entry.installed and (entry.is_default and "installed · session default" or "installed · ready") or "not installed on PATH")
  local status_hl = entry.running and "AVimBadgeActive" or (entry.installed and "AVimLabel" or "AVimBadgeGate")

  kv("Profile:", entry.id, "AVimKey")
  kv("Status:", status_label, status_hl)
  kv("Command:", entry.spawn_cmd or entry.id)
  kv("Executable:", entry.resolved_path or "(not found on PATH)", entry.resolved_path and "AVimLabel" or "AVimMuted")
  if entry.install then
    kv("Install:", entry.install, "AVimMuted")
  end

  -- Running instances detail
  local active_jobs = {}
  for _, item in ipairs(agent.running()) do
    if item.profile == entry.id then
      active_jobs[#active_jobs + 1] = item
    end
  end
  if #active_jobs > 0 then
    lines[#lines + 1] = ""
    push({ { "  " }, { "Running Instances", "AVimSection" } })
    for _, job in ipairs(active_jobs) do
      push({
        { "    ● ", "AVimBadgeActive" },
        { ("buf #%d"):format(job.bufnr), "AVimKey", 10 },
        { job.cwd or "", "AVimMuted" },
      })
    end
  end

  -- Known config files (if agent_config module is available)
  local ok_ac, ac = pcall(require, "avim.agent_config")
  if ok_ac and type(ac.discover) == "function" then
    local cfg_hits = {}
    for _, cf in ipairs(ac.discover()) do
      if cf.profile == entry.id then
        cfg_hits[#cfg_hits + 1] = cf
      end
    end
    if #cfg_hits > 0 then
      lines[#lines + 1] = ""
      push({ { "  " }, { "Config Files (press c in dock to edit)", "AVimSection" } })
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
  push({ { "  " }, { "Press q, K, or <Esc> to close", "AVimMuted" } })

  board.render(buf, ns, lines, spans_by_row)
  local win = board.open_centered_float(buf, {
    title = (" Agent Info · %s "):format(entry.name),
    max_width = 82,
    min_width = 58,
    target_height = math.min(#lines + 1, 26),
    min_height = 10,
  })
  bind_close_keys(buf, win, { "K", "i" })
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
      if ft ~= "NvimTree" and ft ~= "neo-tree" and ft ~= "avim-agent-dock" and ft ~= "avim-workflow-dock" and ft ~= "avim-spacer" then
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
    vim.notify("aVim: only an installed Agent can be set as MAIN", vim.log.levels.WARN)
    return false
  end
  if not entry.configured then
    ensure_registered(entry)
  end
  roles.set_main(entry.id)
  vim.notify("aVim: MAIN Agent set to " .. entry.name .. " (" .. entry.id .. ")", vim.log.levels.INFO)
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
    { id = "main", label = "main      — Planner & orchestrator (unique)" .. (has.main and "  [active]" or "") },
    { id = "worker", label = "worker    — Primary executor & code builder" .. (has.worker and "  [active]" or "") },
    { id = "helper", label = "helper    — Read-only file / docs / web assistant" .. (has.helper and "  [active]" or "") },
    { id = "auditor", label = "auditor   — Independent quality gatekeeper & critic" .. (has.auditor and "  [active]" or "") },
    { id = "none", label = "none      — Clear secondary roles (manual summon only)" },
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
  ac.pick(entry.id)
end

---Kill all running Agent buffer instance(s) belonging to `entry.id`.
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
  if type(on_refresh) == "function" then
    vim.schedule(on_refresh)
  end
  return killed
end

---Restart the most recently focused running instance of `entry.id`.
---@param entry table
---@param on_refresh? fun()
---@return boolean
function M.restart_agent(entry, on_refresh)
  if type(entry) ~= "table" or not entry.running then
    vim.notify(("aVim: no running '%s' agent to restart"):format(entry and entry.name or ""), vim.log.levels.INFO)
    return false
  end
  local ok_ac, ac = pcall(require, "avim.agent_config")
  if ok_ac and type(ac.restart_profile) == "function" then
    local ok = ac.restart_profile(entry.id)
    if type(on_refresh) == "function" then
      vim.schedule(on_refresh)
    end
    return ok == true
  end
  return false
end

---Copy executable path (installed) or install command (discover) to clipboard.
---@param entry table
---@return boolean
function M.yank(entry)
  if type(entry) ~= "table" then
    return false
  end
  local text = entry.resolved_path or entry.install
  if not text or text == "" then
    vim.notify("aVim: nothing to copy for " .. tostring(entry.name), vim.log.levels.INFO)
    return false
  end
  pcall(vim.fn.setreg, "+", text)
  pcall(vim.fn.setreg, '"', text)
  local kind = entry.resolved_path and "executable path" or "install command"
  vim.notify(("aVim: copied %s — %s"):format(kind, text), vim.log.levels.INFO)
  return true
end

return M
