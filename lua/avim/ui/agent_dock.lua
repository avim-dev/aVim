-- Right-docked CLI Agent Launcher & Discovery panel for aVim (:AVimAgentDock / <leader>A).
-- Scans installed CLI coding Agents (merging agent-buffer.nvim profiles with a curated market catalog),
-- renders branded emblems for INSTALLED and DISCOVER sections, and morphs in-place into the live
-- Agent terminal buffer when an installed Agent is selected.

local agent = require("avim.agent")
local board = require("avim.ui.board")
local dock_actions = require("avim.ui.agent_dock_actions")
local icons = require("avim.ui.icons")
local platform = require("avim.core.platform")
local project = require("avim.core.project")
local roles = require("avim.agent.roles")

local M = {}

M.FILETYPE = "avim-agent-dock"
M.DEFAULT_WIDTH = 32

---Curated catalog of mainstream CLI coding Agents with distinct brand emblems and install hints.
---All glyphs stay within crisp single-cell Unicode / Nerd Font icons to avoid terminal width drift.
M.CATALOG = {
  {
    id = "claude",
    name = "Claude Code",
    vendor = "Anthropic",
    cmds = { "claude" },
    logo = "✽",
    hl = "AVimAgentClaude",
    install = "npm install -g @anthropic-ai/claude-code",
  },
  {
    id = "codex",
    name = "OpenAI Codex",
    vendor = "OpenAI",
    cmds = { "codex" },
    logo = "◎",
    hl = "AVimAgentCodex",
    install = "npm install -g @openai/codex",
  },
  {
    id = "opencode",
    name = "OpenCode",
    vendor = "OpenCode",
    cmds = { "opencode" },
    logo = "◈",
    hl = "AVimAgentOpenCode",
    install = "npm install -g opencode-ai",
  },
  {
    id = "agy",
    name = "Antigravity",
    vendor = "Google",
    cmds = { "agy" },
    logo = "✦",
    hl = "AVimAgentAgy",
    install = "Install Google Antigravity CLI (agy)",
  },
  {
    id = "gemini",
    name = "Gemini CLI",
    vendor = "Google",
    cmds = { "gemini" },
    logo = "✧",
    hl = "AVimAgentGemini",
    install = "npm install -g @google/gemini-cli",
  },
  {
    id = "copilot",
    name = "Copilot CLI",
    vendor = "GitHub",
    cmds = { "copilot" },
    logo = "",
    logo_unicode = "◆",
    hl = "AVimAgentCopilot",
    install = "npm install -g @github/copilot",
  },
  {
    id = "pi",
    name = "Pi",
    vendor = "Pi",
    cmds = { "pi" },
    logo = "π",
    hl = "AVimAgentPi",
    install = "npm install -g @mariozechner/pi-coding-agent",
  },
  {
    id = "aider",
    name = "Aider",
    vendor = "Aider",
    cmds = { "aider" },
    logo = "⌘",
    hl = "AVimAgentAider",
    install = "pip install aider-install && aider-install",
  },
  {
    id = "qwen",
    name = "Qwen Code",
    vendor = "Alibaba",
    cmds = { "qwen" },
    logo = "❖",
    hl = "AVimAgentQwen",
    install = "npm install -g @qwen-code/qwen-code",
  },
  {
    id = "kimi",
    name = "Kimi CLI",
    vendor = "Moonshot",
    cmds = { "kimi" },
    logo = "☾",
    hl = "AVimAgentKimi",
    install = "uv tool install kimi-cli",
  },
  {
    id = "goose",
    name = "Goose",
    vendor = "Block",
    cmds = { "goose" },
    logo = "❯",
    hl = "AVimAgentGoose",
    install = "brew install block-goose-cli",
  },
  {
    id = "amp",
    name = "Amp",
    vendor = "Sourcegraph",
    cmds = { "amp" },
    logo = "Δ",
    hl = "AVimAgentAmp",
    install = "npm install -g @sourcegraph/amp",
  },
  {
    id = "kiro",
    name = "Kiro CLI",
    vendor = "AWS",
    cmds = { "kiro-cli", "kiro" },
    logo = "◇",
    hl = "AVimAgentKiro",
    install = "https://kiro.dev/cli/",
  },
  {
    id = "cursor-agent",
    name = "Cursor Agent",
    vendor = "Cursor",
    cmds = { "cursor-agent" },
    logo = "▸",
    hl = "AVimAgentCursor",
    install = "curl https://cursor.com/install -fsS | bash",
  },
}

local wired = false
local dock_states = {} -- bufnr -> state table

local function resolve_logo(item)
  if not icons.use_nerd() and item.logo_unicode then
    return item.logo_unicode
  end
  return item.logo or icons.get("agent")
end

local function truncate_display(text, max_w)
  local s = tostring(text or "")
  if vim.fn.strdisplaywidth(s) <= max_w then
    return s
  end
  if max_w <= 1 then
    return "…"
  end
  local out = ""
  local w = 0
  local n = vim.fn.strchars(s)
  for i = 0, n - 1 do
    local ch = vim.fn.strcharpart(s, i, 1)
    local cw = vim.fn.strdisplaywidth(ch)
    if w + cw + 1 > max_w then
      break
    end
    out = out .. ch
    w = w + cw
  end
  return out .. "…"
end

local function resolve_cmd(cmd, cwd)
  local ok_ab, ab = pcall(require, "agent-buffer")
  if ok_ab and type(ab) == "table" and type(ab.resolve_cmd) == "function" then
    local found = ab.resolve_cmd(cmd, cwd)
    if found then
      return found
    end
  end
  return platform.resolve_executable(cmd)
end

local function agent_buffer_profiles()
  local ab = package.loaded["agent-buffer"]
  if type(ab) ~= "table" then
    local ok, loaded = pcall(require, "agent-buffer")
    if ok and type(loaded) == "table" then
      ab = loaded
    end
  end
  local out = {}
  local default_prof = nil
  if type(ab) == "table" and type(ab.profiles) == "function" then
    for _, name in ipairs(ab.profiles()) do
      if type(ab.profile) == "function" then
        out[name] = ab.profile(name)
      else
        out[name] = { name = name, cmd = { name } }
      end
    end
    if type(ab.runnable_profiles) == "function" then
      local _, dp = ab.runnable_profiles()
      default_prof = dp
    end
  end
  return out, default_prof
end

---Scan PATH and configured agent-buffer profiles to build INSTALLED and DISCOVER lists.
---@return { installed: table[], discover: table[], default_profile: string|nil }
function M.scan()
  local profiles, default_prof = agent_buffer_profiles()
  local snap = roles.snapshot()
  local effective_main = (type(snap) == "table" and snap.main) or default_prof
  local running_map = {} -- profile -> { count = N, latest_buf = bufnr }
  for _, item in ipairs(agent.running()) do
    local p = item.profile
    if type(p) == "string" and p ~= "" then
      local cur = running_map[p]
      if not cur then
        running_map[p] = { count = 1, latest_buf = item.bufnr }
      else
        cur.count = cur.count + 1
      end
    end
  end

  local installed = {}
  local discover = {}
  local seen = {}

  for idx, item in ipairs(M.CATALOG) do
    seen[item.id] = true
    local prof = profiles[item.id]
    local resolved_bin = nil
    local spawn_cmd = nil

    if type(prof) == "table" and type(prof.cmd) == "table" and type(prof.cmd[1]) == "string" then
      resolved_bin = resolve_cmd(prof.cmd[1], prof.cwd)
      spawn_cmd = prof.cmd[1]
    end
    if not resolved_bin then
      for _, candidate in ipairs(item.cmds or { item.id }) do
        local hit = resolve_cmd(candidate)
        if hit then
          resolved_bin = hit
          spawn_cmd = candidate
          break
        end
      end
    end

    local run_info = running_map[item.id]
    local entry = {
      id = item.id,
      name = item.name,
      vendor = item.vendor,
      logo = resolve_logo(item),
      hl = item.hl or "AVimAgentCustom",
      install = item.install,
      configured = prof ~= nil,
      installed = resolved_bin ~= nil,
      resolved_path = resolved_bin,
      spawn_cmd = spawn_cmd or (item.cmds and item.cmds[1]) or item.id,
      running = run_info ~= nil,
      running_count = run_info and run_info.count or 0,
      running_bufnr = run_info and run_info.latest_buf or nil,
      is_default = (item.id == effective_main),
      order = idx,
    }
    if entry.installed or entry.running then
      installed[#installed + 1] = entry
    else
      discover[#discover + 1] = entry
    end
  end

  -- Append any custom user-defined agent-buffer profiles not in the built-in catalog
  local custom_names = {}
  for name in pairs(profiles) do
    if not seen[name] then
      custom_names[#custom_names + 1] = name
    end
  end
  table.sort(custom_names)

  for i, name in ipairs(custom_names) do
    local prof = profiles[name]
    local bin = type(prof) == "table" and type(prof.cmd) == "table" and prof.cmd[1] or name
    local resolved_bin = type(bin) == "string" and resolve_cmd(bin, prof and prof.cwd) or nil
    local run_info = running_map[name]
    if resolved_bin or run_info then
      installed[#installed + 1] = {
        id = name,
        name = name,
        vendor = "Custom",
        logo = icons.get("agent"),
        hl = "AVimAgentCustom",
        configured = true,
        installed = true,
        resolved_path = resolved_bin,
        spawn_cmd = bin,
        running = run_info ~= nil,
        running_count = run_info and run_info.count or 0,
        running_bufnr = run_info and run_info.latest_buf or nil,
        is_default = (name == effective_main),
        order = #M.CATALOG + i,
      }
    end
  end

  -- Running agents rise to top, then default profile, then curated catalog order
  table.sort(installed, function(a, b)
    if a.running ~= b.running then
      return a.running
    end
    if a.is_default ~= b.is_default then
      return a.is_default
    end
    return a.order < b.order
  end)

  for idx, entry in ipairs(installed) do
    if idx <= 9 then
      entry.hotkey = tostring(idx)
    end
  end

  return {
    installed = installed,
    discover = discover,
    default_profile = effective_main,
    roles_snapshot = snap,
  }
end

---Find an existing Agent Dock window in the current tabpage (or nil).
---@return integer|nil win, integer|nil buf
function M.find_win()
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_config(win).relative == "" then
      local buf = vim.api.nvim_win_get_buf(win)
      if vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].filetype == M.FILETYPE then
        return win, buf
      end
    end
  end
  return nil, nil
end

---Ensure a discovered CLI Agent is registered in agent-buffer.nvim's runtime profiles before launching.
---@param entry table
---@return boolean
local function ensure_profile_registered(entry)
  local ok_ab, ab = pcall(require, "agent-buffer")
  if not (ok_ab and type(ab) == "table" and type(ab.ensure_profile) == "function") then
    return false
  end
  return ab.ensure_profile(entry.id, {
    cmd = { entry.spawn_cmd or entry.id },
  })
end

---Prepare the right-side dock window before morphing it in-place into a live CLI Agent terminal.
---Releases `winfixwidth` and widens the pane comfortably so Agent TUIs have ample horizontal room.
---@param dock_win integer
function M.prepare_win_for_agent(dock_win)
  if not (dock_win and vim.api.nvim_win_is_valid(dock_win)) then
    return
  end
  vim.wo[dock_win].winfixwidth = false
  vim.wo[dock_win].winhighlight = ""
  local total_cols = vim.o.columns
  if total_cols >= 100 then
    local cur_w = vim.api.nvim_win_get_width(dock_win)
    local target_w = math.min(72, math.max(50, math.floor(total_cols * 0.42)))
    -- Keep at least ~44 cols for the center editing pane when possible
    local max_safe = math.max(cur_w, total_cols - 48)
    local desired = math.min(target_w, max_safe)
    if desired > cur_w then
      pcall(vim.api.nvim_win_set_width, dock_win, desired)
    end
  end
end

---Show install hint for a DISCOVER entry (with one-click clipboard copy).
---@param entry table
local function show_discover_action(entry)
  local hint = entry.install or ("Install " .. entry.name .. " and add it to PATH")
  vim.ui.select({
    { id = "copy", label = "Copy install command: " .. hint },
    { id = "close", label = "Close" },
  }, {
    prompt = ("%s (%s) is not installed on PATH:"):format(entry.name, entry.vendor),
    format_item = function(item)
      return item.label
    end,
  }, function(choice)
    if choice and choice.id == "copy" then
      pcall(vim.fn.setreg, "+", hint)
      pcall(vim.fn.setreg, '"', hint)
      vim.notify("aVim: copied to clipboard — " .. hint, vim.log.levels.INFO)
    end
  end)
end

---Launch an Agent entry, morphing the Agent Dock window in-place (or opening in split/tab via `opts.mode`).
---@param entry table
---@param opts? { win?: integer, force_new?: boolean, mode?: "inplace"|"vsplit"|"hsplit"|"tab" }
---@return boolean
function M.launch(entry, opts)
  opts = opts or {}
  if type(entry) ~= "table" then
    return false
  end
  if not entry.installed and not entry.running then
    show_discover_action(entry)
    return false
  end

  local ok_ab, ab = pcall(require, "agent-buffer")
  if not ok_ab or type(ab.open) ~= "function" then
    vim.notify("aVim: agent-buffer.nvim is not loaded (run :checkhealth avim)", vim.log.levels.ERROR)
    return false
  end

  if not entry.configured then
    ensure_profile_registered(entry)
  end

  local cwd = project.workspace_root() or project.root()
  local mode = opts.mode or "inplace"

  -- Explicit split/tab modes keep the Agent Dock intact and open the Agent from the center content pane
  if mode ~= "inplace" then
    local dock_win = opts.win or M.find_win()
    if mode ~= "tab" then
      local content_win = dock_actions.find_content_win(dock_win)
      if content_win and vim.api.nvim_win_is_valid(content_win) then
        vim.api.nvim_set_current_win(content_win)
      end
    end
    local smods = mode == "vsplit" and { vertical = true }
      or (mode == "hsplit" and { horizontal = true } or { tab = 0 })
    local bufnr = opts.force_new and ab.new(entry.id, { smods = smods, cwd = cwd })
      or ab.open(entry.id, { smods = smods, cwd = cwd })
    if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
      agent.mark_focused(bufnr)
      if #vim.api.nvim_list_uis() > 0 then
        pcall(vim.cmd, "startinsert")
      end
      return true
    end
    return false
  end

  local dock_win = opts.win
  if not (dock_win and vim.api.nvim_win_is_valid(dock_win)) then
    dock_win = M.find_win()
  end

  if dock_win and vim.api.nvim_win_is_valid(dock_win) then
    local dock_buf = vim.api.nvim_win_get_buf(dock_win)
    local st = dock_states[dock_buf]
    -- When pinned on the left (Agent Mode), keep the Agent List intact and mount/switch the Agent on the right pane
    if st and st.side == "left" then
      local content_win = dock_actions.find_content_win(dock_win)
      local open_smods
      if content_win and vim.api.nvim_win_is_valid(content_win) then
        vim.api.nvim_set_current_win(content_win)
        open_smods = {}
      else
        vim.api.nvim_set_current_win(dock_win)
        open_smods = { vertical = true }
      end
      local bufnr = opts.force_new and ab.new(entry.id, { smods = open_smods, cwd = cwd })
        or ab.open(entry.id, { smods = open_smods, cwd = cwd })
      if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
        local target_w = vim.api.nvim_get_current_win()
        vim.wo[target_w].number = false
        vim.wo[target_w].relativenumber = false
        vim.wo[target_w].signcolumn = "no"
        vim.wo[target_w].cursorline = false
        vim.wo[target_w].wrap = false
        agent.mark_focused(bufnr)
        if #vim.api.nvim_list_uis() > 0 then
          pcall(vim.cmd, "startinsert")
        end
        return true
      end
      return false
    end

    local dash = package.loaded["avim.ui.dashboard"]
    if type(dash) == "table" then
      if type(dash.mark_sidebar_manual) == "function" then
        dash.mark_sidebar_manual("dock")
      end
      if type(dash.dismiss_cockpit) == "function" then
        dash.dismiss_cockpit({
          only = { "tree", "workflow_dock", "spacers" },
          keep_win = dock_win,
          close_dashboard = true,
        })
      end
    end
    vim.api.nvim_set_current_win(dock_win)
    M.prepare_win_for_agent(dock_win)
    local bufnr = opts.force_new and ab.new(entry.id, { smods = {}, cwd = cwd })
      or ab.open(entry.id, { smods = {}, cwd = cwd })
    if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
      agent.mark_focused(bufnr)
      if #vim.api.nvim_list_uis() > 0 then
        pcall(vim.cmd, "startinsert")
      end
      return true
    end
    if type(dash) == "table" and type(dash.open_if_empty) == "function" then
      dash.open_if_empty()
    end
    return false
  end

  local bufnr = opts.force_new and ab.new(entry.id, { smods = { vertical = true }, cwd = cwd })
    or ab.open(entry.id, { smods = { vertical = true }, cwd = cwd })
  if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
    agent.mark_focused(bufnr)
    return true
  end
  return false
end

local function matches_filter(entry, query)
  if type(query) ~= "string" or query == "" then
    return true
  end
  local q = query:lower()
  return (entry.name or ""):lower():find(q, 1, true) ~= nil
    or (entry.id or ""):lower():find(q, 1, true) ~= nil
    or (entry.vendor or ""):lower():find(q, 1, true) ~= nil
end

---Render the Agent Dock buffer contents into `buf` sized cleanly to `win`.
---@param buf integer
---@param win integer
---@param state table
local function render_dock(buf, win, state)
  if not (vim.api.nvim_buf_is_valid(buf) and vim.api.nvim_win_is_valid(win)) then
    return
  end

  local win_w = math.max(24, vim.api.nvim_win_get_width(win))
  -- Reserve 2-cell left/right margins so the 4-sided sidebar box border never clips content
  local inner_w = math.max(18, win_w - 4)
  local pad = "  "
  local scan = M.scan()
  state.scan = scan

  local filter = type(state.filter) == "string" and vim.trim(state.filter) or ""
  local show_discover = state.show_discover ~= false

  local installed_list = {}
  for _, e in ipairs(scan.installed) do
    if matches_filter(e, filter) then
      installed_list[#installed_list + 1] = e
    end
  end
  local discover_list = {}
  if show_discover then
    for _, e in ipairs(scan.discover) do
      if matches_filter(e, filter) then
        discover_list[#discover_list + 1] = e
      end
    end
  end

  local body_lines = {}
  local body_spans = {}
  local body_row_entries = {}
  local body_nav_items = {} -- ordered list of { rel_row = r1, section = "installed"|"discover", entry = entry }
  local prev_selected_id = nil
  local ok_cur, cur_pos = pcall(vim.api.nvim_win_get_cursor, win)
  if ok_cur and type(state.row_entries) == "table" and state.row_entries[cur_pos[1]] then
    prev_selected_id = state.row_entries[cur_pos[1]].id
  end

  local function push(segments)
    local l, sp = board.build_row(segments)
    body_lines[#body_lines + 1] = l
    if sp and #sp > 0 then
      body_spans[#body_lines] = sp
    end
    return #body_lines
  end

  local function push_blank()
    body_lines[#body_lines + 1] = ""
    return #body_lines
  end

  -- Active filter pill (when filtering)
  if filter ~= "" then
    local f_txt = truncate_display("Filter: " .. filter .. " (<Esc> clear)", inner_w)
    push({ { pad }, { f_txt, "AVimBadgeGate" } })
    push_blank()
  end

  -- INSTALLED section header with ready count (no inner horizontal bar, matching Explorer & Workflows)
  local inst_left = "INSTALLED"
  local inst_right = ("%d ready"):format(#installed_list)
  local hdr_gap = math.max(1, inner_w - vim.fn.strdisplaywidth(inst_left) - vim.fn.strdisplaywidth(inst_right))
  push({
    { pad },
    { inst_left, "AVimSection" },
    { string.rep(" ", hdr_gap) },
    { inst_right, #installed_list > 0 and "AVimBadgeActive" or "AVimMuted" },
  })
  push_blank()

  if #installed_list == 0 then
    local empty_msg = filter ~= "" and "No matching installed CLI" or "No CLI Agent on PATH"
    push({ { pad }, { truncate_display(empty_msg, inner_w), "AVimBadgeGate" } })
    if filter == "" then
      push({ { pad }, { truncate_display("Select below for install", inner_w), "AVimMuted" } })
    end
    push_blank()
  else
    for idx, entry in ipairs(installed_list) do
      local dot = entry.running and "●" or "○"
      local dot_hl = entry.running and "AVimBadgeActive" or "AVimSubtle"
      local role_badge, is_main_role = roles.badge_for(entry.id, scan.roles_snapshot)
      -- Only render explicit role badges (omit noisy default [READY] tags so real roles pop clearly)
      local tag_txt, tag_hl = "", nil
      if role_badge then
        tag_txt = role_badge
        tag_hl = is_main_role and "AVimBrandGreen" or "AVimBadgeGate"
      elseif entry.is_default then
        tag_txt = "MAIN"
        tag_hl = "AVimBrandGreen"
      end

      local prefix_w = 1 + 1 + vim.fn.strdisplaywidth(entry.logo) + 1 -- "● ✽ "
      local tag_w = vim.fn.strdisplaywidth(tag_txt)
      local name_max = math.max(7, inner_w - prefix_w - (tag_w > 0 and (tag_w + 1) or 0))
      local name_txt = truncate_display(entry.name, name_max)
      local segs1 = {
        { pad },
        { dot, dot_hl },
        { " " },
        { entry.logo, entry.hl },
        { " " },
        { name_txt, "AVimLabel" },
      }
      if tag_w > 0 then
        local gap = math.max(1, inner_w - prefix_w - vim.fn.strdisplaywidth(name_txt) - tag_w)
        segs1[#segs1 + 1] = { string.rep(" ", gap) }
        segs1[#segs1 + 1] = { tag_txt, tag_hl }
      end
      local r1 = push(segs1)

      local state_txt = entry.running
          and (entry.running_count > 1 and ("running ×" .. tostring(entry.running_count)) or "running")
        or "idle"
      local state_hl = entry.running and "AVimBadgeActive" or "AVimSubtle"
      local key_txt = entry.hotkey or ""
      local key_w = key_txt ~= "" and (vim.fn.strdisplaywidth(key_txt) + 1) or 0
      local vendor_max = math.max(5, inner_w - 4 - vim.fn.strdisplaywidth(state_txt) - 3 - key_w)
      local vendor_txt = truncate_display(entry.vendor, vendor_max)
      local sub_left_w = 4 + vim.fn.strdisplaywidth(state_txt) + 3 + vim.fn.strdisplaywidth(vendor_txt)
      local sub_gap = math.max(1, inner_w - sub_left_w - vim.fn.strdisplaywidth(key_txt))
      local r2 = push({
        { pad .. "    " },
        { state_txt, state_hl },
        { " · ", "AVimSubtle" },
        { vendor_txt, "AVimMuted" },
        { string.rep(" ", sub_gap) },
        { key_txt, "AVimSubtle" },
      })

      body_row_entries[r1] = entry
      body_row_entries[r2] = entry
      body_nav_items[#body_nav_items + 1] = { rel_row = r1, section = "installed", entry = entry }

      if idx < #installed_list then
        push_blank()
      end
    end
  end

  -- DISCOVER section (collapsed by default for clean vertical breathing; press `H` to expand/collapse)
  if #scan.discover > 0 then
    push_blank()
    local disc_left = (show_discover and "▾ " or "▸ ") .. "DISCOVER"
    local disc_right = show_discover and tostring(#discover_list) or (tostring(#scan.discover) .. " [H]")
    local d_gap = math.max(1, inner_w - vim.fn.strdisplaywidth(disc_left) - vim.fn.strdisplaywidth(disc_right))
    push({
      { pad },
      { disc_left, "AVimSection" },
      { string.rep(" ", d_gap) },
      { disc_right, "AVimMuted" },
    })

    if show_discover then
      push_blank()
      if #discover_list == 0 then
        push({ { pad }, { truncate_display("No matching CLI", inner_w), "AVimMuted" } })
      else
        for _, entry in ipairs(discover_list) do
          local logo_w = vim.fn.strdisplaywidth(entry.logo)
          local left_fixed = 1 + 1 + logo_w + 1 -- "· ✧ "
          local vendor_w = vim.fn.strdisplaywidth(entry.vendor)
          local show_vendor = (inner_w - left_fixed - vendor_w - 2) >= 10
          local name_max = show_vendor and (inner_w - left_fixed - vendor_w - 1) or math.max(8, inner_w - left_fixed)
          local name_txt = truncate_display(entry.name, name_max)
          local segs = {
            { pad .. "· ", "AVimSubtle" },
            { entry.logo, "AVimMuted" },
            { " " },
            { name_txt, "AVimMuted" },
          }
          if show_vendor then
            local gap = math.max(1, inner_w - left_fixed - vim.fn.strdisplaywidth(name_txt) - vendor_w)
            segs[#segs + 1] = { string.rep(" ", gap) }
            segs[#segs + 1] = { entry.vendor, "AVimSubtle" }
          end
          local r = push(segs)
          body_row_entries[r] = entry
          body_nav_items[#body_nav_items + 1] = { rel_row = r, section = "discover", entry = entry }
        end
      end
    end
  end

  push_blank()
  local foot_raw = inner_w >= 26 and "d main · m role · H more" or "d main · m role · ? help"
  local foot = truncate_display(foot_raw, inner_w)
  push({ { pad }, { foot, "AVimSubtle" } })

  -- Top-anchored dynamic height: row 0 is reserved by winbar for the titled top border;
  -- append one trailing blank row so the dynamic bottom border never overlaps the footer hint.
  local lines = body_lines
  local spans_by_row = body_spans
  local row_entries = body_row_entries
  local nav_items = {}
  lines[#lines + 1] = ""

  for _, ni in ipairs(body_nav_items) do
    nav_items[#nav_items + 1] = {
      row = ni.rel_row,
      section = ni.section,
      entry = ni.entry,
    }
  end

  vim.b[buf].loong_card_top_offset = nil
  board.render(buf, state.ns, lines, spans_by_row)
  state.row_entries = row_entries
  state.nav_items = nav_items

  -- Keep cursor anchored on previously selected Agent (or snap to first item)
  if #nav_items > 0 then
    local target_row = nav_items[1].row
    if prev_selected_id then
      for _, ni in ipairs(nav_items) do
        if ni.entry.id == prev_selected_id then
          target_row = ni.row
          break
        end
      end
    end
    pcall(vim.api.nvim_win_set_cursor, win, { target_row, 2 })
  end
  local cf = package.loaded["loong.card_frame"]
  if type(cf) == "table" and type(cf.update) == "function" then
    vim.schedule(cf.update)
  end
end

---Refresh every open Agent Dock buffer (e.g. after Agent start/exit or resize).
function M.refresh_all()
  for buf, state in pairs(dock_states) do
    if not vim.api.nvim_buf_is_valid(buf) then
      dock_states[buf] = nil
    else
      local wins = vim.fn.win_findbuf(buf)
      if type(wins) == "table" and wins[1] and vim.api.nvim_win_is_valid(wins[1]) then
        render_dock(buf, wins[1], state)
      end
    end
  end
end

---Close the Agent Dock window in the current tabpage if open.
---@return boolean closed
function M.close()
  local win = M.find_win()
  if not win then
    return false
  end
  if #vim.api.nvim_tabpage_list_wins(0) > 1 then
    pcall(vim.api.nvim_win_close, win, true)
  else
    vim.cmd("enew")
  end
  return true
end

---Open (or refresh) the CLI Agent Launcher panel (`opts.side = "left" | "right"`).
---@param opts? { focus?: boolean, width?: integer, side?: "left"|"right", show_discover?: boolean }
---@return integer|nil win, integer|nil buf
function M.open(opts)
  opts = opts or {}
  local focus = opts.focus ~= false
  local side = opts.side == "left" and "left" or "right"
  local width = tonumber(opts.width) or M.DEFAULT_WIDTH
  local prev_win = vim.api.nvim_get_current_win()

  local existing_win, existing_buf = M.find_win()
  if existing_win and existing_buf then
    local st = dock_states[existing_buf]
    if st then
      if opts.side ~= nil then
        st.side = side
      end
      if opts.show_discover ~= nil then
        st.show_discover = opts.show_discover == true
      end
      render_dock(existing_buf, existing_win, st)
    end
    if focus then
      vim.api.nvim_set_current_win(existing_win)
    end
    return existing_win, existing_buf
  end

  local buf = board.create_scratch(M.FILETYPE)
  local split_prefix = side == "left" and "topleft" or "botright"
  vim.cmd(("%s vertical %dsplit"):format(split_prefix, math.max(24, width)))
  local win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(win, buf)

  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = "no"
  vim.wo[win].foldcolumn = "0"
  vim.wo[win].cursorline = true
  vim.wo[win].wrap = false
  vim.wo[win].winfixwidth = true
  vim.wo[win].winhighlight = "Normal:AVimDockNormal,NormalNC:AVimDockNormalNC,EndOfBuffer:AVimDockEndOfBuffer"

  local ns = vim.api.nvim_create_namespace("avim_agent_dock_" .. buf)
  local state = {
    ns = ns,
    side = side,
    row_entries = {},
    nav_items = {},
    scan = nil,
    show_discover = opts.show_discover == true,
    filter = "",
  }
  dock_states[buf] = state

  render_dock(buf, win, state)

  local bopts = { buffer = buf, silent = true, nowait = true }
  local function current_entry()
    local cur_win = vim.api.nvim_get_current_win()
    local lnum = vim.api.nvim_win_get_cursor(cur_win)[1]
    return state.row_entries[lnum], cur_win, lnum
  end

  local function rerender()
    local wins = vim.fn.win_findbuf(buf)
    if type(wins) == "table" and wins[1] and vim.api.nvim_win_is_valid(wins[1]) then
      render_dock(buf, wins[1], state)
    end
  end

  local function move_item(delta)
    local items = state.nav_items or {}
    if #items == 0 then
      return
    end
    local cur_win = vim.api.nvim_get_current_win()
    local cur_row = vim.api.nvim_win_get_cursor(cur_win)[1]
    local idx = nil
    for i, ni in ipairs(items) do
      if ni.row == cur_row or (state.row_entries[cur_row] and state.row_entries[cur_row].id == ni.entry.id) then
        idx = i
        break
      end
    end
    local target_idx
    if not idx then
      if delta > 0 then
        target_idx = 1
        for i, ni in ipairs(items) do
          if ni.row > cur_row then
            target_idx = i
            break
          end
        end
      else
        target_idx = #items
        for i = #items, 1, -1 do
          if items[i].row < cur_row then
            target_idx = i
            break
          end
        end
      end
    else
      target_idx = math.max(1, math.min(#items, idx + delta))
    end
    pcall(vim.api.nvim_win_set_cursor, cur_win, { items[target_idx].row, 2 })
  end

  local function jump_section()
    local items = state.nav_items or {}
    if #items == 0 then
      return
    end
    local cur_win = vim.api.nvim_get_current_win()
    local cur_row = vim.api.nvim_win_get_cursor(cur_win)[1]
    local cur_sec = "installed"
    for _, ni in ipairs(items) do
      if ni.row == cur_row or (state.row_entries[cur_row] and state.row_entries[cur_row].id == ni.entry.id) then
        cur_sec = ni.section
        break
      end
    end
    local want_sec = cur_sec == "installed" and "discover" or "installed"
    for _, ni in ipairs(items) do
      if ni.section == want_sec then
        pcall(vim.api.nvim_win_set_cursor, cur_win, { ni.row, 2 })
        return
      end
    end
  end

  local function trigger_current(force_new, mode)
    local entry, cur_win = current_entry()
    if entry then
      M.launch(entry, { win = cur_win, force_new = force_new, mode = mode })
    end
  end

  -- Smart item-jumping navigation (skips headers, blank lines, and dividers)
  vim.keymap.set("n", "j", function() move_item(1) end, bopts)
  vim.keymap.set("n", "<Down>", function() move_item(1) end, bopts)
  vim.keymap.set("n", "k", function() move_item(-1) end, bopts)
  vim.keymap.set("n", "<Up>", function() move_item(-1) end, bopts)
  vim.keymap.set("n", "gg", function()
    if state.nav_items and state.nav_items[1] then
      pcall(vim.api.nvim_win_set_cursor, 0, { state.nav_items[1].row, 2 })
    end
  end, bopts)
  vim.keymap.set("n", "G", function()
    if state.nav_items and #state.nav_items > 0 then
      pcall(vim.api.nvim_win_set_cursor, 0, { state.nav_items[#state.nav_items].row, 2 })
    end
  end, bopts)
  vim.keymap.set("n", "<Tab>", jump_section, bopts)

  -- Launch & open modes (consistent with NvimTree's <CR>/o/v/s/t)
  vim.keymap.set("n", "<CR>", function() trigger_current(false, "inplace") end, bopts)
  vim.keymap.set("n", "<2-LeftMouse>", function() trigger_current(false, "inplace") end, bopts)
  vim.keymap.set("n", "o", function() trigger_current(false, "inplace") end, bopts)
  vim.keymap.set("n", "l", function() trigger_current(false, "inplace") end, bopts)
  vim.keymap.set("n", "n", function() trigger_current(true, "inplace") end, bopts)
  vim.keymap.set("n", "v", function() trigger_current(false, "vsplit") end, bopts)
  vim.keymap.set("n", "s", function() trigger_current(false, "hsplit") end, bopts)
  vim.keymap.set("n", "t", function() trigger_current(false, "tab") end, bopts)

  -- Manage & inspect highlighted Agent
  vim.keymap.set("n", "K", function()
    local entry = current_entry()
    if entry then
      dock_actions.show_info(entry)
    end
  end, bopts)
  vim.keymap.set("n", "i", function()
    local entry = current_entry()
    if entry then
      dock_actions.show_info(entry)
    end
  end, bopts)
  vim.keymap.set("n", "d", function()
    local entry = current_entry()
    if entry then
      dock_actions.set_default(entry, ensure_profile_registered, rerender)
    end
  end, bopts)
  vim.keymap.set("n", "m", function()
    local entry = current_entry()
    if entry then
      dock_actions.assign_role(entry, ensure_profile_registered, rerender)
    end
  end, bopts)
  vim.keymap.set("n", "c", function()
    local entry, cur_win = current_entry()
    if entry then
      dock_actions.edit_config(entry, cur_win)
    end
  end, bopts)
  vim.keymap.set("n", "x", function()
    local entry = current_entry()
    if entry then
      dock_actions.kill_agent(entry, rerender)
    end
  end, bopts)
  vim.keymap.set("n", "R", function()
    local entry = current_entry()
    if entry then
      dock_actions.restart_agent(entry, rerender)
    end
  end, bopts)
  vim.keymap.set("n", "y", function()
    local entry = current_entry()
    if entry then
      dock_actions.yank(entry)
    end
  end, bopts)

  -- Filter, toggle DISCOVER, rescan, help popup (`?` / `g?`), and close
  local function prompt_filter()
    vim.ui.input({ prompt = "Filter CLI Agents (empty clears): ", default = state.filter or "" }, function(input)
      if input ~= nil then
        state.filter = vim.trim(input)
        rerender()
      end
    end)
  end
  vim.keymap.set("n", "/", prompt_filter, bopts)
  vim.keymap.set("n", "f", prompt_filter, bopts)
  vim.keymap.set("n", "<Esc>", function()
    if state.filter ~= "" then
      state.filter = ""
      rerender()
    else
      pcall(vim.cmd, "nohlsearch")
    end
  end, bopts)
  vim.keymap.set("n", "H", function()
    state.show_discover = not state.show_discover
    rerender()
  end, bopts)
  vim.keymap.set("n", "r", rerender, bopts)
  vim.keymap.set("n", "?", function() dock_actions.show_help() end, bopts)
  vim.keymap.set("n", "g?", function() dock_actions.show_help() end, bopts)
  vim.keymap.set("n", "q", function() M.close() end, bopts)

  for i = 1, 9 do
    vim.keymap.set("n", tostring(i), function()
      local inst = state.scan and state.scan.installed or {}
      if inst[i] then
        M.launch(inst[i], { win = vim.api.nvim_get_current_win(), mode = "inplace" })
      end
    end, bopts)
  end

  local group = vim.api.nvim_create_augroup("avim_agent_dock_buf_" .. buf, { clear = true })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group,
    buffer = buf,
    once = true,
    callback = function()
      dock_states[buf] = nil
      pcall(vim.api.nvim_del_augroup_by_id, group)
    end,
  })
  vim.api.nvim_create_autocmd("VimResized", {
    group = group,
    callback = function()
      if not vim.api.nvim_buf_is_valid(buf) then
        dock_states[buf] = nil
        pcall(vim.api.nvim_del_augroup_by_id, group)
        return
      end
      local wins = vim.fn.win_findbuf(buf)
      if type(wins) == "table" and wins[1] and vim.api.nvim_win_is_valid(wins[1]) then
        render_dock(buf, wins[1], state)
      end
    end,
  })

  if not focus and prev_win and vim.api.nvim_win_is_valid(prev_win) then
    vim.api.nvim_set_current_win(prev_win)
  end

  return win, buf
end

---Toggle the right-docked Agent Launcher panel.
---@return boolean opened
function M.toggle()
  local dash = package.loaded["avim.ui.dashboard"]
  if type(dash) == "table" and type(dash.mark_sidebar_manual) == "function" then
    dash.mark_sidebar_manual("dock")
  end
  if M.find_win() then
    M.close()
    return false
  end
  M.open({ focus = true })
  return true
end

function M.setup()
  if wired then
    return
  end
  wired = true

  vim.api.nvim_create_user_command("AVimAgentDock", function()
    M.toggle()
  end, { desc = "Toggle the right-docked CLI Agent Launcher panel" })

  local actions = require("avim.core.actions")
  actions.map("n", "<leader>al", "<cmd>AVimAgentDock<cr>", {
    group = "Agent",
    module = "dashboard",
    desc = "Agent list",
    label = "Toggle Agent list (:AVimAgentDock)",
    cmd = "AVimAgentDock",
  })

  local group = vim.api.nvim_create_augroup("avim_agent_dock_sync", { clear = true })
  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = { "AgentBufferOpen", "AgentBufferExit", "AgentBufferClosed" },
    callback = function()
      vim.schedule(M.refresh_all)
    end,
    desc = "Refresh open aVim Agent Dock status badges when Agent jobs change",
  })
  vim.api.nvim_create_autocmd("DirChanged", {
    group = group,
    callback = function()
      vim.schedule(M.refresh_all)
    end,
    desc = "Refresh open aVim Agent Dock on directory change",
  })
end

return M
