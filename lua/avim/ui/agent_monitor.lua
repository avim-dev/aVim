-- First-class floating Running Agents Monitor & Smart Switcher (:AVimAgents / <leader><space>).
-- Lists every live foreground Agent instance across all tabs, workflows, and Coding splits
-- with 450ms breathing activity lights, amber dialog alerts, 1-9 instant jump, per-instance
-- 1-to-1 dialog Watch (`w`), and on-demand Inspect (`K`).

local agent = require("avim.agent")
local board = require("avim.ui.board")
local catalog = require("avim.agent.catalog")
local dock_actions = require("avim.ui.agent_dock_actions")
local icons = require("avim.ui.icons")

local M = {}

M.FILETYPE = "avim-agent-monitor"

local PULSE_INTERVAL_MS = 450

local wired = false
local active_state = nil -- { buf, win, ns, augroup, prev_win, pulse_timer, pulse_phase, row_entries, nav_items, entries }

local catalog_by_id = nil
local function lookup_catalog(profile)
  if not catalog_by_id then
    catalog_by_id = {}
    for _, item in ipairs(catalog.ENTRIES) do
      catalog_by_id[item.id] = item
    end
  end
  return catalog_by_id[profile]
end

local function resolve_logo(cat)
  if not cat then
    return icons.get("agent")
  end
  if not icons.use_nerd() and cat.logo_unicode then
    return cat.logo_unicode
  end
  return cat.logo or icons.get("agent")
end

local function stop_pulse(st)
  if st and st.pulse_timer then
    pcall(function()
      st.pulse_timer:stop()
      st.pulse_timer:close()
    end)
    st.pulse_timer = nil
  end
end

---Collect all currently running foreground Agent instances sorted stably by launch order.
---@return table[]
function M.entries()
  local live = agent.running()
  table.sort(live, function(a, b)
    local sa = a.started_at or 0
    local sb = b.started_at or 0
    if sa ~= sb then
      return sa < sb
    end
    return a.bufnr < b.bufnr
  end)

  local untagged_counts = {}
  local located = {}
  for _, item in ipairs(live) do
    local loc = agent.locate(item.bufnr)
    located[#located + 1] = { item = item, loc = loc }
    if not loc.role then
      local p = item.profile or "?"
      untagged_counts[p] = (untagged_counts[p] or 0) + 1
    end
  end

  local untagged_seen = {}
  local out = {}
  for idx, pair in ipairs(located) do
    local item = pair.item
    local loc = pair.loc
    local p = item.profile or "agent"
    local cat = lookup_catalog(p)
    local is_busy = item.busy == true
    local in_dialog = item.in_dialog == true

    local display_name
    if loc.role then
      display_name = loc.role:gsub("^%l", string.upper) .. " · " .. p
    elseif (untagged_counts[p] or 0) > 1 then
      untagged_seen[p] = (untagged_seen[p] or 0) + 1
      display_name = ("%s · %d"):format(p, untagged_seen[p])
    else
      display_name = p
    end

    out[#out + 1] = {
      id = "run:" .. tostring(item.bufnr),
      kind = "running",
      bufnr = item.bufnr,
      profile = p,
      name = display_name,
      vendor = cat and cat.vendor or "Running",
      logo = resolve_logo(cat),
      hl = (cat and cat.hl) or "AVimAgentCustom",
      hotkey = idx <= 9 and tostring(idx) or nil,
      running = true,
      running_count = 1,
      busy = is_busy,
      in_dialog = in_dialog,
      watch = agent.watch_status(item.bufnr),
      cwd = item.cwd,
      loc = loc,
    }
  end
  return out
end

local function dot_style(entry, phase)
  if entry.in_dialog then
    return "◆", "AVimBadgeGate", "needs input", "AVimBadgeGate"
  end
  if entry.busy then
    if (phase % 2) == 0 then
      return "●", "AVimAgentBusyBright", "working", "AVimBadgeActive"
    end
    return "◉", "AVimAgentBusyDim", "working", "AVimBadgeActive"
  end
  return "●", "AVimBadgeActive", "zZ", "AVimSubtle"
end

local function format_title(entries, wait_n, watched_n)
  local parts = { "Running Agents" }
  if wait_n > 0 then
    parts[#parts + 1] = ("%d needs input"):format(wait_n)
  elseif #entries > 0 then
    parts[#parts + 1] = ("%d live"):format(#entries)
  end
  if watched_n > 0 then
    parts[#parts + 1] = ("%d watched"):format(watched_n)
  end
  return " " .. table.concat(parts, " · ") .. " "
end

local function render(st)
  if not (st and vim.api.nvim_buf_is_valid(st.buf) and vim.api.nvim_win_is_valid(st.win)) then
    return
  end

  local entries = M.entries()
  st.entries = entries

  local win_w = math.max(32, vim.api.nvim_win_get_width(st.win))
  local inner_w = math.max(28, win_w - 4)
  local pad = "  "

  local prev_id = nil
  local ok_c, cur_pos = pcall(vim.api.nvim_win_get_cursor, st.win)
  if ok_c and type(st.row_entries) == "table" and st.row_entries[cur_pos[1]] then
    prev_id = st.row_entries[cur_pos[1]].id
  end

  local lines = {}
  local spans_by_row = {}
  local row_entries = {}
  local nav_items = {}

  local function push(segments)
    local l, sp = board.build_row(segments)
    lines[#lines + 1] = l
    if sp and #sp > 0 then
      spans_by_row[#lines] = sp
    end
    return #lines
  end

  local function push_blank()
    lines[#lines + 1] = ""
  end

  local wait_n = 0
  local busy_n = 0
  local watched_n = 0
  for _, e in ipairs(entries) do
    if e.in_dialog then wait_n = wait_n + 1 end
    if e.busy then busy_n = busy_n + 1 end
    if e.watch then watched_n = watched_n + 1 end
  end
  local title_str = format_title(entries, wait_n, watched_n)

  push_blank()

  if #entries == 0 then
    push({
      { pad },
      { "·  ", "AVimSubtle" },
      { "No running agents — press ", "AVimMuted" },
      { "<leader>a␣", "AVimKey" },
      { " to start one", "AVimMuted" },
    })
  else
    -- Keep fixed 3-column geometry (name | context | state) so columns never shift when activity or Watch changes
    local ctx_col_w = 12
    local watch_col_w = 2
    local state_col_w = 11
    local key_col_w = 4 -- "[1] " or " ·  "
    local phase = st.pulse_phase or 0
    local watch_icon = icons.get("watch")

    for _, entry in ipairs(entries) do
      local key_txt = entry.hotkey and ("[" .. entry.hotkey .. "]") or " · "
      local key_hl = entry.hotkey and "AVimKey" or "AVimSubtle"
      local dot, dot_hl, state_txt, state_hl = dot_style(entry, phase)
      local loc = entry.loc or {}
      local ctx_txt = board.truncate_display(loc.context_tag or "bg", ctx_col_w)
      local ctx_hl = loc.workflow and "AVimBrandTeal" or "AVimMuted"
      local w_txt = entry.watch and watch_icon or " "
      local w_hl = entry.watch and (entry.watch.policy == "allow_all" and "AVimBadgeGate" or "AVimBrandTeal") or nil

      local logo_w = vim.fn.strdisplaywidth(entry.logo)
      local dot_w = vim.fn.strdisplaywidth(dot)
      local right_block_w = ctx_col_w + 2 + watch_col_w + state_col_w
      local fixed_w = key_col_w + dot_w + 1 + logo_w + 1 + 2 + right_block_w
      local name_max = math.max(10, inner_w - fixed_w)
      local name_txt = board.truncate_display(entry.name, name_max)
      local gap = math.max(2, inner_w - key_col_w - dot_w - 1 - logo_w - 1 - vim.fn.strdisplaywidth(name_txt) - right_block_w)

      local r = push({
        { pad },
        { key_txt, key_hl, key_col_w },
        { dot, dot_hl },
        { " " },
        { entry.logo, entry.hl },
        { " " },
        { name_txt, entry.in_dialog and "AVimBadgeGate" or "AVimTitle" },
        { string.rep(" ", gap) },
        { ctx_txt, ctx_hl, ctx_col_w },
        { "  " },
        { w_txt, w_hl, watch_col_w },
        { state_txt, state_hl, state_col_w },
      })
      row_entries[r] = entry
      nav_items[#nav_items + 1] = { row = r, entry = entry }
    end
  end

  push_blank()
  local sep = win_w >= 64 and "  " or " "
  local foot_segs = {
    { pad },
    { "1-9/↵", "AVimKey" },
    { " jump" .. sep, "AVimMuted" },
    { "w", "AVimKey" },
    { " watch" .. sep, "AVimMuted" },
    { "x", "AVimKey" },
    { " kill" .. sep, "AVimMuted" },
    { "K", "AVimKey" },
    { " inspect" .. sep, "AVimMuted" },
    { "R", "AVimKey" },
    { " restart" .. sep, "AVimMuted" },
    { "q", "AVimKey" },
    { " close", "AVimMuted" },
  }
  push(foot_segs)
  push_blank()

  board.render(st.buf, st.ns, lines, spans_by_row)
  st.row_entries = row_entries
  st.nav_items = nav_items

  -- Dynamically update border title & fit height cleanly
  local desired_h = math.min(math.max(6, #lines), math.max(6, vim.o.lines - 6))
  local cur_h = vim.api.nvim_win_get_height(st.win)
  if cur_h ~= desired_h or st.last_title ~= title_str then
    st.last_title = title_str
    local row = math.max(0, math.floor((vim.o.lines - desired_h) / 2) - 1)
    local cur_cfg = vim.api.nvim_win_get_config(st.win)
    pcall(vim.api.nvim_win_set_config, st.win, {
      relative = "editor",
      width = cur_cfg.width,
      height = desired_h,
      row = row,
      col = cur_cfg.col,
      title = title_str,
      title_pos = "center",
    })
  end

  if #nav_items > 0 then
    local target_row = nav_items[1].row
    if prev_id then
      for _, ni in ipairs(nav_items) do
        if ni.entry.id == prev_id then
          target_row = ni.row
          break
        end
      end
    end
    pcall(vim.api.nvim_win_set_cursor, st.win, { target_row, 2 })
  end

  -- Run 450ms breathing light ONLY while open in interactive UI and at least one Agent is busy
  if busy_n > 0 and #vim.api.nvim_list_uis() > 0 then
    if not st.pulse_timer then
      local uv = vim.uv or vim.loop
      if uv and type(uv.new_timer) == "function" then
        local t = uv.new_timer()
        st.pulse_timer = t
        pcall(function()
          t:start(PULSE_INTERVAL_MS, PULSE_INTERVAL_MS, vim.schedule_wrap(function()
            if active_state ~= st or not vim.api.nvim_win_is_valid(st.win) or type(vim.v.exiting) == "number" then
              stop_pulse(st)
              return
            end
            st.pulse_phase = ((st.pulse_phase or 0) + 1) % 4
            render(st)
          end))
        end)
      end
    end
  else
    stop_pulse(st)
  end
end

---Close the Running Agents Monitor float cleanly.
---@param opts? { restore_focus?: boolean }
---@return boolean closed
function M.close(opts)
  opts = opts or {}
  local st = active_state
  if not st then
    return false
  end
  active_state = nil
  stop_pulse(st)
  if st.augroup then
    pcall(vim.api.nvim_del_augroup_by_id, st.augroup)
    st.augroup = nil
  end
  if st.win and vim.api.nvim_win_is_valid(st.win) then
    pcall(vim.api.nvim_win_close, st.win, true)
  end
  if opts.restore_focus ~= false and st.prev_win and vim.api.nvim_win_is_valid(st.prev_win) then
    pcall(vim.api.nvim_set_current_win, st.prev_win)
  end
  return true
end

---Refresh the currently open Running Agents Monitor float (no-op when closed).
function M.refresh()
  if type(vim.v.exiting) == "number" then
    return
  end
  if active_state then
    if not (vim.api.nvim_buf_is_valid(active_state.buf) and vim.api.nvim_win_is_valid(active_state.win)) then
      M.close({ restore_focus = false })
      return
    end
    render(active_state)
  end
end

---Open (or refresh) the centered floating Running Agents Monitor (:AVimAgents).
---@return integer|nil win, integer|nil buf
function M.open()
  if active_state and vim.api.nvim_win_is_valid(active_state.win) and vim.api.nvim_buf_is_valid(active_state.buf) then
    vim.api.nvim_set_current_win(active_state.win)
    render(active_state)
    return active_state.win, active_state.buf
  end
  M.close({ restore_focus = false })

  if vim.api.nvim_get_mode().mode == "t" then
    pcall(vim.cmd, "stopinsert")
  end

  local prev_win = vim.api.nvim_get_current_win()
  local buf = board.create_scratch(M.FILETYPE)
  local ns = vim.api.nvim_create_namespace("avim_agent_monitor_" .. buf)
  local win = board.open_centered_float(buf, {
    title = " Running Agents ",
    max_width = 76,
    min_width = 58,
    target_height = 10,
    min_height = 6,
  })

  local st = {
    buf = buf,
    win = win,
    ns = ns,
    prev_win = prev_win,
    pulse_timer = nil,
    pulse_phase = 0,
    row_entries = {},
    nav_items = {},
    entries = {},
    augroup = vim.api.nvim_create_augroup("avim_agent_monitor_live_" .. buf, { clear = true }),
  }
  active_state = st

  render(st)

  local bopts = { buffer = buf, silent = true, nowait = true }
  local function current_entry()
    if not vim.api.nvim_win_is_valid(win) then
      return nil
    end
    local lnum = vim.api.nvim_win_get_cursor(win)[1]
    return st.row_entries[lnum]
  end

  local function move_item(delta, wrap)
    local items = st.nav_items or {}
    if #items == 0 then
      return
    end
    local cur_row = vim.api.nvim_win_get_cursor(win)[1]
    local idx = nil
    for i, ni in ipairs(items) do
      if ni.row == cur_row then
        idx = i
        break
      end
    end
    local target_idx
    if not idx then
      target_idx = delta > 0 and 1 or #items
    elseif wrap then
      target_idx = ((idx - 1 + delta) % #items) + 1
    else
      target_idx = math.max(1, math.min(#items, idx + delta))
    end
    pcall(vim.api.nvim_win_set_cursor, win, { items[target_idx].row, 2 })
  end

  local function jump_entry(entry)
    if not (entry and type(entry.bufnr) == "number" and vim.api.nvim_buf_is_valid(entry.bufnr)) then
      return
    end
    local target_buf = entry.bufnr
    M.close({ restore_focus = true })
    agent.jump_to(target_buf)
  end

  vim.keymap.set("n", "j", function() move_item(1, true) end, bopts)
  vim.keymap.set("n", "<Down>", function() move_item(1, true) end, bopts)
  vim.keymap.set("n", "<ScrollWheelDown>", function() move_item(1, false) end, bopts)
  vim.keymap.set("n", "k", function() move_item(-1, true) end, bopts)
  vim.keymap.set("n", "<Up>", function() move_item(-1, true) end, bopts)
  vim.keymap.set("n", "<ScrollWheelUp>", function() move_item(-1, false) end, bopts)
  vim.keymap.set("n", "gg", function()
    if st.nav_items and st.nav_items[1] then
      pcall(vim.api.nvim_win_set_cursor, win, { st.nav_items[1].row, 2 })
    end
  end, bopts)
  vim.keymap.set("n", "G", function()
    if st.nav_items and #st.nav_items > 0 then
      pcall(vim.api.nvim_win_set_cursor, win, { st.nav_items[#st.nav_items].row, 2 })
    end
  end, bopts)

  vim.keymap.set("n", "<CR>", function() jump_entry(current_entry()) end, bopts)
  vim.keymap.set("n", "<2-LeftMouse>", function() jump_entry(current_entry()) end, bopts)
  vim.keymap.set("n", "o", function() jump_entry(current_entry()) end, bopts)
  vim.keymap.set("n", "l", function() jump_entry(current_entry()) end, bopts)

  for i = 1, 9 do
    vim.keymap.set("n", tostring(i), function()
      local entry = st.entries and st.entries[i]
      if entry then
        jump_entry(entry)
      end
    end, bopts)
  end

  vim.keymap.set("n", "x", function()
    local entry = current_entry()
    if entry then
      dock_actions.kill_agent(entry, function()
        M.refresh()
      end)
    end
  end, bopts)

  vim.keymap.set("n", "R", function()
    local entry = current_entry()
    if entry then
      M.close({ restore_focus = true })
      dock_actions.restart_agent(entry)
    end
  end, bopts)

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

  vim.keymap.set("n", "w", function()
    local entry = current_entry()
    if entry and type(entry.bufnr) == "number" then
      agent.toggle_watch(entry.bufnr, {
        label = entry.name or entry.profile,
        on_done = function()
          vim.schedule(M.refresh)
        end,
      })
    end
  end, bopts)

  vim.keymap.set("n", "r", function() M.refresh() end, bopts)
  board.bind_modal_keys(buf, function() M.close({ restore_focus = true }) end)

  vim.api.nvim_create_autocmd("User", {
    group = st.augroup,
    pattern = {
      "AgentBufferOpen",
      "AgentBufferActivity",
      "AgentBufferExit",
      "AgentBufferClosed",
      "AgentPowersWatchChanged",
    },
    callback = function()
      if type(vim.v.exiting) ~= "number" then
        vim.schedule(M.refresh)
      end
    end,
  })
  vim.api.nvim_create_autocmd({ "BufWipeout", "WinClosed" }, {
    group = st.augroup,
    callback = function(ev)
      if ev.event == "BufWipeout" and ev.buf ~= buf then
        return
      end
      if ev.event == "WinClosed" and tonumber(ev.match) ~= win then
        return
      end
      if active_state == st then
        active_state = nil
        stop_pulse(st)
        pcall(vim.api.nvim_del_augroup_by_id, st.augroup)
        st.augroup = nil
      end
    end,
  })
  vim.api.nvim_create_autocmd("VimResized", {
    group = st.augroup,
    callback = function()
      if active_state ~= st or not vim.api.nvim_win_is_valid(win) then
        return
      end
      local max_w = math.max(20, vim.o.columns - 4)
      local new_w = math.min(max_w, math.min(76, math.max(58, vim.o.columns - 6)))
      local cur_h = vim.api.nvim_win_get_height(win)
      local new_h = math.min(cur_h, math.max(6, vim.o.lines - 4))
      pcall(vim.api.nvim_win_set_config, win, {
        relative = "editor",
        width = new_w,
        height = new_h,
        row = math.max(0, math.floor((vim.o.lines - new_h) / 2) - 1),
        col = math.max(0, math.floor((vim.o.columns - new_w) / 2)),
      })
      render(st)
    end,
  })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = st.augroup,
    once = true,
    callback = function()
      stop_pulse(st)
    end,
  })

  return win, buf
end

---Toggle the floating Running Agents Monitor.
---@return boolean opened
function M.toggle()
  if active_state and vim.api.nvim_win_is_valid(active_state.win) then
    M.close({ restore_focus = true })
    return false
  end
  M.open()
  return true
end

function M.setup()
  if wired then
    return
  end
  wired = true

  vim.api.nvim_create_user_command("AVimAgents", function()
    M.toggle()
  end, { desc = "Toggle floating Running Agents monitor & switcher" })

  local actions = require("avim.core.actions")
  actions.map("n", "<leader><space>", "<cmd>AVimAgents<cr>", {
    group = "Agent",
    desc = "Running Agents",
    label = "Running Agents monitor (:AVimAgents)",
    cmd = "AVimAgents",
  })
end

return M
