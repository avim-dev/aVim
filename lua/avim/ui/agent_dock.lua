-- CLI Agent List sidebar panel for aVim (:AVimAgentDock / <leader>al).
-- Scans installed CLI coding Agents (merging agent-buffer.nvim profiles, persisted custom CLIs,
-- and a lightweight known-CLI icon catalog) and launches or switches live Agent buffers.

local agent = require("avim.agent")
local board = require("avim.ui.board")
local catalog = require("avim.agent.catalog")
local custom_agents = require("avim.agent.custom")
local dock_actions = require("avim.ui.agent_dock_actions")
local icons = require("avim.ui.icons")
local platform = require("avim.core.platform")
local project = require("avim.core.project")
local roles = require("avim.agent.roles")

local M = {}

M.FILETYPE = "avim-agent-dock"
M.DEFAULT_WIDTH = 32

---Known mainstream CLI coding Agents (shared with `avim.agent.catalog`).
M.CATALOG = catalog.ENTRIES

local wired = false
local dock_states = {} -- bufnr -> state table

local function resolve_logo(item)
  if not icons.use_nerd() and item.logo_unicode then
    return item.logo_unicode
  end
  return item.logo or icons.get("agent")
end

local truncate_display = board.truncate_display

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

---Scan PATH, persisted custom CLIs, and configured agent-buffer profiles to build the INSTALLED list.
---@return { installed: table[], default_profile: string|nil, roles_snapshot: table }
function M.scan()
  custom_agents.sync_runtime()
  local profiles, default_prof = agent_buffer_profiles()
  local snap = roles.snapshot()
  local effective_main = (type(snap) == "table" and snap.main) or default_prof
  local live_items = agent.running()
  local running_map = {} -- profile -> { count = N, latest_buf = bufnr }
  for _, item in ipairs(live_items) do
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

  local custom_map = {}
  for _, ce in ipairs(custom_agents.list()) do
    custom_map[ce.id] = ce
  end

  local installed = {}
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
    if resolved_bin or run_info then
      local entry = {
        id = item.id,
        name = item.name,
        vendor = item.vendor,
        logo = resolve_logo(item),
        hl = item.hl or "AVimAgentCustom",
        configured = prof ~= nil,
        installed = resolved_bin ~= nil,
        custom = custom_map[item.id] ~= nil,
        resolved_path = resolved_bin,
        spawn_cmd = spawn_cmd or (item.cmds and item.cmds[1]) or item.id,
        running = run_info ~= nil,
        running_count = run_info and run_info.count or 0,
        running_bufnr = run_info and run_info.latest_buf or nil,
        is_default = (item.id == effective_main),
        order = idx,
      }
      installed[#installed + 1] = entry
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
      local entry = {
        id = name,
        name = (custom_map[name] and custom_map[name].name) or name,
        vendor = "Custom",
        logo = icons.get("agent"),
        hl = "AVimAgentCustom",
        configured = true,
        installed = resolved_bin ~= nil,
        custom = custom_map[name] ~= nil,
        resolved_path = resolved_bin,
        spawn_cmd = bin,
        running = run_info ~= nil,
        running_count = run_info and run_info.count or 0,
        running_bufnr = run_info and run_info.latest_buf or nil,
        is_default = (name == effective_main),
        order = #M.CATALOG + i,
      }
      installed[#installed + 1] = entry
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

---Return the Agent Dock window only when it is standalone on the right and safe to morph
---in-place into an Agent terminal (never hijacks the left-pinned Agent List sidebar).
---@return integer|nil win
function M.morphable_right_win()
  local win, buf = M.find_win()
  if not (win and buf) then
    return nil
  end
  local st = dock_states[buf]
  if st and st.side == "left" then
    return nil
  end
  return win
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

---Launch an Agent entry (or execute an ACTIONS row), morphing the Agent Dock window in-place
---(or opening in split/tab via `opts.mode`).
---@param entry table
---@param opts? { win?: integer, force_new?: boolean, mode?: "inplace"|"vsplit"|"hsplit"|"tab" }
---@return boolean
function M.launch(entry, opts)
  opts = opts or {}
  if type(entry) ~= "table" then
    return false
  end
  if entry.kind == "action" and type(entry.run) == "function" then
    entry.run()
    return true
  end
  if not entry.installed and not entry.running then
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

  -- Explicit split modes keep the Agent Dock intact and open the Agent via mode-scoped isolation
  if mode ~= "inplace" then
    local dock_win = opts.win or M.find_win()
    local content_win = dock_actions.find_content_win(dock_win)
    if content_win and vim.api.nvim_win_is_valid(content_win) then
      vim.api.nvim_set_current_win(content_win)
    end
    local tm = vim.t[vim.api.nvim_get_current_tabpage()].avim_mode
    local target_mode = (tm == "agent" or tm == "workflow") and tm or "code"
    local smods = mode == "hsplit" and { horizontal = true } or { vertical = true }
    local bufnr = agent.open_for_mode(entry.id, {
      mode = target_mode,
      smods = smods,
      cwd = cwd,
      force_new = opts.force_new == true,
    })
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

  local dock_side = nil
  if dock_win and vim.api.nvim_win_is_valid(dock_win) then
    local st = dock_states[vim.api.nvim_win_get_buf(dock_win)]
    dock_side = st and st.side or nil
  end

  -- From a transient right-side dock, Smart Jump to an existing running instance instead of duplicating the split
  if dock_side ~= "left" and entry.running and not opts.force_new and type(entry.running_bufnr) == "number" and vim.api.nvim_buf_is_valid(entry.running_bufnr) then
    return agent.jump_to(entry.running_bufnr, {
      dock_win = dock_win,
      dock_side = dock_side,
      mode = "inplace",
    })
  end

  if dock_win and vim.api.nvim_win_is_valid(dock_win) then
    local dock_buf = vim.api.nvim_win_get_buf(dock_win)
    local st = dock_states[dock_buf]
    -- When pinned on the left (Agent Mode), keep the Agent List intact and fold multiple opened Agents
    -- into a PaneGroup pill strip on the right content pane instead of silently overwriting the previous Agent.
    if st and st.side == "left" then
      local pg = require("avim.ui.pane_group")
      local content_win = dock_actions.find_content_win(dock_win)
      local prev_agent_buf = nil
      local pre_pg = nil
      local open_smods
      if content_win and vim.api.nvim_win_is_valid(content_win) then
        local cur_b = vim.api.nvim_win_get_buf(content_win)
        if vim.api.nvim_buf_is_valid(cur_b) and agent.is_agent_buf(cur_b) then
          prev_agent_buf = cur_b
        end
        pre_pg = pg.for_win(content_win)
        if pre_pg then
          -- Guard against mid-launch %!winbar evaluation detaching the PaneGroup before the new buffer is registered
          pre_pg._restoring = true
        end
        vim.api.nvim_set_current_win(content_win)
        open_smods = {}
      else
        vim.api.nvim_set_current_win(dock_win)
        open_smods = { vertical = true }
      end
      local bufnr = agent.open_for_mode(entry.id, {
        mode = "agent",
        smods = open_smods,
        cwd = cwd,
        force_new = opts.force_new == true,
      })
      if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
        local target_win = vim.api.nvim_get_current_win()
        local existing_pg = pg.for_win(target_win)
        local function chat_label(b)
          local meta = agent.status(b)
          return (meta and meta.profile) or entry.id
        end
        if existing_pg or (prev_agent_buf and prev_agent_buf ~= bufnr and vim.api.nvim_buf_is_valid(prev_agent_buf)) then
          local grp = pg.attach_agent_group(target_win, bufnr, {
            root = cwd,
            label = chat_label(bufnr),
            prepend_buf = (not existing_pg) and prev_agent_buf or nil,
            prepend_label = (not existing_pg and prev_agent_buf) and chat_label(prev_agent_buf) or nil,
            title = "Chat",
            auto_adopt = false,
          })
          if grp then
            grp._restoring = nil
          end
          vim.api.nvim_win_set_buf(target_win, bufnr)
          pcall(vim.cmd, "redrawstatus")
        elseif pre_pg then
          pre_pg._restoring = nil
        end
        agent.mark_focused(bufnr)
        if #vim.api.nvim_list_uis() > 0 then
          pcall(vim.cmd, "startinsert")
        end
        return true
      end
      if pre_pg then
        pre_pg._restoring = nil
      end
      return false
    end

    -- Never morph a transient right-side dock inside a Workflow tab; switch cleanly to Agent Mode instead
    if vim.t[vim.api.nvim_get_current_tabpage()].avim_mode == "workflow" then
      if #vim.api.nvim_tabpage_list_wins(0) > 1 then
        pcall(vim.api.nvim_win_close, dock_win, true)
      end
      require("avim.ui.modes").open_agent({ profile = entry.id, root = cwd })
      return true
    end

    local dash = package.loaded["avim.ui.dashboard"]
    if type(dash) == "table" then
      if type(dash.mark_sidebar_manual) == "function" then
        dash.mark_sidebar_manual("dock")
      end
      if type(dash.dismiss_cockpit) == "function" then
        dash.dismiss_cockpit({
          keep_win = dock_win,
          close_dashboard = true,
        })
      end
    end
    vim.api.nvim_set_current_win(dock_win)
    M.prepare_win_for_agent(dock_win)
    local bufnr = (opts.force_new and type(ab.new) == "function") and ab.new(entry.id, { smods = {}, cwd = cwd })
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

  local bufnr = (opts.force_new and type(ab.new) == "function") and ab.new(entry.id, { smods = { vertical = true }, cwd = cwd })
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
    or (entry.profile or ""):lower():find(q, 1, true) ~= nil
    or (entry.vendor or ""):lower():find(q, 1, true) ~= nil
end

---Render the Agent Dock buffer contents into `buf` sized cleanly to `win`.
---@param buf integer
---@param win integer
---@param state table
---@param opts? { reuse_scan?: boolean }
local function render_dock(buf, win, state, opts)
  if not (vim.api.nvim_buf_is_valid(buf) and vim.api.nvim_win_is_valid(win)) then
    return
  end

  local win_w = math.max(24, vim.api.nvim_win_get_width(win))
  -- Reserve 2-cell left/right margins so the 4-sided sidebar box border never clips content
  local inner_w = math.max(18, win_w - 4)
  local pad = "  "
  local scan = (opts and opts.reuse_scan and type(state.scan) == "table") and state.scan or M.scan()
  state.scan = scan

  local filter = type(state.filter) == "string" and vim.trim(state.filter) or ""

  local installed_list = {}
  for _, e in ipairs(scan.installed) do
    if matches_filter(e, filter) then
      installed_list[#installed_list + 1] = e
    end
  end
  state.visible_installed = installed_list

  local body_lines = {}
  local body_spans = {}
  local body_row_entries = {}
  local body_nav_items = {} -- ordered list of { rel_row = r1, section = "installed"|"actions", entry = entry }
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

  push_blank()

  -- Active filter pill (when filtering)
  if filter ~= "" then
    local f_txt = truncate_display("Filter: " .. filter .. " (⎋ clear)", inner_w)
    push({ { pad }, { f_txt, "AVimBadgeGate" } })
    push_blank()
  end

  -- Calm single-line grouped list (panel title lives in the top header bar; body uses section eyebrows)
  local inst_left = "INSTALLED"
  local inst_right = #installed_list > 0 and ("%d ready"):format(#installed_list) or ""
  if inst_right ~= "" then
    local hdr_gap = math.max(1, inner_w - vim.fn.strdisplaywidth(inst_left) - vim.fn.strdisplaywidth(inst_right))
    push({
      { pad },
      { inst_left, "AVimSection" },
      { string.rep(" ", hdr_gap) },
      { inst_right, "AVimBadgeActive" },
    })
  else
    push({ { pad }, { inst_left, "AVimSection" } })
  end
  push_blank()

  if #installed_list == 0 then
    local empty_msg = filter ~= "" and "No matching CLI" or "None on PATH (press a)"
    push({ { pad }, { truncate_display(empty_msg, inner_w), "AVimBadgeGate" } })
  else
    for _, entry in ipairs(installed_list) do
      local dot = entry.running and "●" or "○"
      local dot_hl = entry.running and "AVimBadgeActive" or "AVimSubtle"
      local role_badge, is_main_role = roles.badge_for(entry.id, scan.roles_snapshot)
      local tag_txt, tag_hl = "", nil
      if entry.running and entry.running_count > 1 then
        tag_txt = "×" .. tostring(entry.running_count)
        tag_hl = "AVimBadgeActive"
      elseif role_badge then
        tag_txt = role_badge
        tag_hl = is_main_role and "AVimBrandGreen" or "AVimBadgeGate"
      elseif entry.is_default then
        tag_txt = "Main"
        tag_hl = "AVimBrandGreen"
      end

      local prefix_w = 1 + 1 + vim.fn.strdisplaywidth(entry.logo) + 1 -- "● ✽ "
      local tag_w = vim.fn.strdisplaywidth(tag_txt)
      local name_max = math.max(7, inner_w - prefix_w - (tag_w > 0 and (tag_w + 2) or 0))
      local name_txt = truncate_display(entry.name, name_max)
      local segs1 = {
        { pad },
        { dot, dot_hl },
        { " " },
        { entry.logo, entry.hl },
        { " " },
        { name_txt, entry.running and "AVimTitle" or "AVimLabel" },
      }
      if tag_w > 0 then
        local gap = math.max(1, inner_w - prefix_w - vim.fn.strdisplaywidth(name_txt) - tag_w)
        segs1[#segs1 + 1] = { string.rep(" ", gap) }
        segs1[#segs1 + 1] = { tag_txt, tag_hl }
      end
      local r1 = push(segs1)

      body_row_entries[r1] = entry
      body_nav_items[#body_nav_items + 1] = { rel_row = r1, section = "installed", entry = entry }
    end
  end

  -- Compact ACTIONS footer matching Workflow List sidebar grammar
  push_blank()
  push_blank()
  push({ { pad }, { "ACTIONS", "AVimSection" } })
  push_blank()

  local action_entries = {
    {
      id = "_add_custom",
      kind = "action",
      name = "Add Custom CLI",
      hotkey = "a",
      run = function()
        custom_agents.prompt_add(function(ok)
          if ok then
            M.refresh_all()
          end
        end)
      end,
    },
    {
      id = "_rescan",
      kind = "action",
      name = "Rescan PATH",
      hotkey = "r",
      run = function()
        local found = agent.rescan()
        M.refresh_all()
        vim.notify(("aVim: detected %d CLI Agent(s) on PATH"):format(#found), vim.log.levels.INFO)
      end,
    },
    {
      id = "_role_settings",
      kind = "action",
      name = "Role Settings",
      hotkey = "p",
      run = function()
        require("avim.ui.settings").open({ tab = "agents" })
      end,
    },
  }

  for _, ae in ipairs(action_entries) do
    local key_txt = ae.hotkey
    local prefix = "·  "
    local name_max = math.max(6, inner_w - vim.fn.strdisplaywidth(prefix) - vim.fn.strdisplaywidth(key_txt) - 2)
    local name_txt = truncate_display(ae.name, name_max)
    local gap = math.max(1, inner_w - vim.fn.strdisplaywidth(prefix) - vim.fn.strdisplaywidth(name_txt) - vim.fn.strdisplaywidth(key_txt))
    local ra = push({
      { pad },
      { prefix, "AVimSubtle" },
      { name_txt, "AVimMuted" },
      { string.rep(" ", gap) },
      { key_txt, "AVimKey" },
    })
    body_row_entries[ra] = ae
    body_nav_items[#body_nav_items + 1] = { rel_row = ra, section = "actions", entry = ae }
  end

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
  local loong = package.loaded["loong"]
  if type(loong) == "table" and type(loong.refresh_chrome) == "function" then
    vim.schedule(loong.refresh_chrome)
  end
end

---Refresh every open Agent Dock buffer (e.g. after Agent start/exit or resize).
function M.refresh_all()
  if type(vim.v.exiting) == "number" then
    return
  end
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
    pcall(vim.api.nvim_set_option_value, "winfixbuf", false, { scope = "local", win = win })
    vim.cmd("enew")
  end
  return true
end

---Open (or refresh) the CLI Agent Launcher panel (`opts.side = "left" | "right"`).
---@param opts? { focus?: boolean, width?: integer, side?: "left"|"right" }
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

  local function lwo(k, v)
    pcall(vim.api.nvim_set_option_value, k, v, { scope = "local", win = win })
  end
  lwo("number", false)
  lwo("relativenumber", false)
  lwo("signcolumn", "no")
  lwo("foldcolumn", "0")
  lwo("cursorline", true)
  lwo("wrap", false)
  lwo("winfixwidth", true)
  if side == "left" then
    lwo("winfixbuf", true)
  end
  lwo("winhighlight", "Normal:AVimDockNormal,NormalNC:AVimDockNormalNC,EndOfBuffer:AVimDockEndOfBuffer")

  local ns = vim.api.nvim_create_namespace("avim_agent_dock_" .. buf)
  local state = {
    ns = ns,
    side = side,
    row_entries = {},
    nav_items = {},
    scan = nil,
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

  local function rerender(ropts)
    local wins = vim.fn.win_findbuf(buf)
    if type(wins) == "table" and wins[1] and vim.api.nvim_win_is_valid(wins[1]) then
      render_dock(buf, wins[1], state, ropts)
    end
  end

  local function move_item(delta, wrap)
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
    elseif wrap then
      target_idx = ((idx - 1 + delta) % #items) + 1
    else
      target_idx = math.max(1, math.min(#items, idx + delta))
    end
    pcall(vim.api.nvim_win_set_cursor, cur_win, { items[target_idx].row, 2 })
  end

  -- Smart item-jumping navigation (skips headers, blank lines, and dividers; j/k wrap top <-> bottom)
  vim.keymap.set("n", "j", function() move_item(1, true) end, bopts)
  vim.keymap.set("n", "<Down>", function() move_item(1, true) end, bopts)
  vim.keymap.set("n", "<ScrollWheelDown>", function() move_item(1, false) end, bopts)
  vim.keymap.set("n", "k", function() move_item(-1, true) end, bopts)
  vim.keymap.set("n", "<Up>", function() move_item(-1, true) end, bopts)
  vim.keymap.set("n", "<ScrollWheelUp>", function() move_item(-1, false) end, bopts)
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

  local function trigger_current(force_new, mode)
    local entry, cur_win = current_entry()
    if entry then
      M.launch(entry, { win = cur_win, force_new = force_new, mode = mode })
    end
  end

  local function dopt(desc)
    return vim.tbl_extend("force", bopts, { desc = desc })
  end

  -- Launch & open modes
  vim.keymap.set("n", "<CR>", function() trigger_current(false, "inplace") end, dopt("Open Agent"))
  vim.keymap.set("n", "<2-LeftMouse>", function() trigger_current(false, "inplace") end, bopts)
  vim.keymap.set("n", "o", function() trigger_current(false, "inplace") end, dopt("Open Agent"))
  vim.keymap.set("n", "l", function() trigger_current(false, "inplace") end, dopt("Open Agent"))
  vim.keymap.set("n", "n", function() trigger_current(true, "inplace") end, dopt("New instance"))
  vim.keymap.set("n", "v", function() trigger_current(false, "vsplit") end, dopt("Open in vsplit"))
  vim.keymap.set("n", "s", function() trigger_current(false, "hsplit") end, dopt("Open in split"))

  -- Manage & inspect highlighted Agent
  vim.keymap.set("n", "K", function()
    local entry = current_entry()
    if entry and entry.kind ~= "action" then
      dock_actions.show_info(entry)
    end
  end, dopt("Inspect Agent info"))
  vim.keymap.set("n", "i", function()
    local entry = current_entry()
    if entry and entry.kind ~= "action" then
      dock_actions.show_info(entry)
    end
  end, dopt("Inspect Agent info"))
  vim.keymap.set("n", "d", function()
    local entry = current_entry()
    if entry and entry.kind ~= "action" then
      dock_actions.set_default(entry, ensure_profile_registered, rerender)
    end
  end, dopt("Set as Main Agent"))
  vim.keymap.set("n", "m", function()
    local entry = current_entry()
    if entry and entry.kind ~= "action" then
      dock_actions.assign_role(entry, ensure_profile_registered, rerender)
    end
  end, dopt("Assign global role"))
  vim.keymap.set("n", "c", function()
    local entry, cur_win = current_entry()
    if entry and entry.kind ~= "action" then
      dock_actions.edit_config(entry, cur_win)
    end
  end, dopt("Edit CLI config"))
  vim.keymap.set("n", "x", function()
    local entry = current_entry()
    if entry and entry.kind ~= "action" then
      dock_actions.kill_agent(entry, rerender)
    end
  end, dopt("Kill running Agent"))
  vim.keymap.set("n", "R", function()
    local entry = current_entry()
    if entry and entry.kind ~= "action" then
      dock_actions.restart_agent(entry, rerender)
    end
  end, dopt("Restart running Agent"))
  vim.keymap.set("n", "y", function()
    local entry = current_entry()
    if entry and entry.kind ~= "action" then
      dock_actions.yank(entry)
    end
  end, dopt("Copy binary path"))

  -- Filter, import custom CLI, rescan PATH, role settings, help (`?` / `g?`), and close
  local function prompt_filter()
    vim.ui.input({ prompt = "Filter CLI Agents (empty clears): ", default = state.filter or "" }, function(input)
      if input ~= nil then
        state.filter = vim.trim(input)
        rerender({ reuse_scan = true })
      end
    end)
  end
  vim.keymap.set("n", "/", prompt_filter, dopt("Filter Agents"))
  vim.keymap.set("n", "f", prompt_filter, dopt("Filter Agents"))
  vim.keymap.set("n", "<Esc>", function()
    if state.filter ~= "" then
      state.filter = ""
      rerender({ reuse_scan = true })
    else
      pcall(vim.cmd, "nohlsearch")
    end
  end, bopts)
  vim.keymap.set("n", "a", function()
    custom_agents.prompt_add(function(ok)
      if ok then
        rerender()
      end
    end)
  end, dopt("Add custom CLI Agent"))
  vim.keymap.set("n", "D", function()
    local entry = current_entry()
    if not entry or entry.kind == "action" then
      return
    end
    if custom_agents.remove(entry.id) then
      vim.notify("aVim: removed custom CLI Agent '" .. entry.id .. "'", vim.log.levels.INFO)
      rerender()
    else
      vim.notify("aVim: only user-added custom CLIs can be removed here", vim.log.levels.INFO)
    end
  end, dopt("Remove custom CLI"))
  vim.keymap.set("n", "p", function()
    require("avim.ui.settings").open({ tab = "agents" })
  end, dopt("Open Role Settings"))
  vim.keymap.set("n", "r", function()
    local found = agent.rescan()
    rerender()
    vim.notify(("aVim: detected %d CLI Agent(s) on PATH"):format(#found), vim.log.levels.INFO)
  end, dopt("Rescan PATH"))
  vim.keymap.set("n", "?", function() dock_actions.show_help() end, dopt("Show keymaps"))
  vim.keymap.set("n", "g?", function() dock_actions.show_help() end, dopt("Show keymaps"))
  vim.keymap.set("n", "q", function() M.close() end, dopt("Close panel"))

  for i = 1, 9 do
    vim.keymap.set("n", tostring(i), function()
      local inst = state.visible_installed or (state.scan and state.scan.installed) or {}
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
        render_dock(buf, wins[1], state, { reuse_scan = true })
      end
    end,
  })

  if not focus and prev_win and vim.api.nvim_win_is_valid(prev_win) then
    vim.api.nvim_set_current_win(prev_win)
  end

  return win, buf
end

---Toggle the CLI Agent Launcher panel (pins left inside Agent layout, right standalone).
---@param opts? { side?: "left"|"right", width?: integer, focus?: boolean }
---@return boolean opened
function M.toggle(opts)
  opts = opts or {}
  local dash = package.loaded["avim.ui.dashboard"]
  if type(dash) == "table" and type(dash.mark_sidebar_manual) == "function" then
    dash.mark_sidebar_manual("dock")
  end
  if M.find_win() then
    M.close()
    return false
  end
  local tab_mode = vim.t[vim.api.nvim_get_current_tabpage()].avim_mode
  local side = opts.side or (tab_mode == "agent" and "left" or "right")
  local width = opts.width
    or (side == "left" and math.min(34, math.max(28, math.floor(vim.o.columns * 0.24))) or nil)
  M.open({
    focus = opts.focus ~= false,
    side = side,
    width = width,
  })
  return true
end

function M.setup()
  if wired then
    return
  end
  wired = true

  vim.api.nvim_create_user_command("AVimAgentDock", function()
    M.toggle()
  end, { desc = "Toggle the CLI Agent Launcher sidebar" })

  local actions = require("avim.core.actions")
  actions.map("n", "<leader>al", "<cmd>AVimAgentDock<cr>", {
    group = "Agent",
    desc = "Agent list",
    label = "Toggle Agent list (:AVimAgentDock)",
    cmd = "AVimAgentDock",
  })

  local group = vim.api.nvim_create_augroup("avim_agent_dock_sync", { clear = true })
  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = {
      "AgentBufferOpen",
      "AgentBufferExit",
      "AgentBufferClosed",
    },
    callback = function()
      if type(vim.v.exiting) ~= "number" and next(dock_states) ~= nil then
        vim.schedule(M.refresh_all)
      end
    end,
    desc = "Refresh open aVim Agent Dock status badges when Agent jobs change",
  })
  vim.api.nvim_create_autocmd("DirChanged", {
    group = group,
    callback = function()
      if type(vim.v.exiting) ~= "number" and next(dock_states) ~= nil then
        vim.schedule(M.refresh_all)
      end
    end,
    desc = "Refresh open aVim Agent Dock on directory change",
  })
end

return M
