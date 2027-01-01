-- Full-height Workflow Tree column for aVim (:AVimWorkflowDock / <leader>W).
-- Renders SDD, Audit, and Wiki as a calm tree-structured engine column alongside Explorer
-- and CLI Agents on the Dashboard (or standalone via <leader>W), with live active indicators,
-- mode/CLI branches, bottom-pinned status footer, and one-key launch / Role Composer access.

local agent = require("avim.agent")
local board = require("avim.ui.board")
local icons = require("avim.ui.icons")
local project = require("avim.core.project")
local roles = require("avim.agent.roles")

local M = {}

M.FILETYPE = "avim-workflow-dock"
M.DEFAULT_WIDTH = 32

M.ITEMS = {
  {
    id = "sdd_preset",
    workflow = "sdd",
    mode = "preset",
    mode_badge = "team",
    num = "01",
    name = "SDD Preset",
    icon = "spec",
    hl = "AVimBrandGreen",
    hotkey = "1",
    supports_mode = true,
    idle_hint = "spec.md · docs",
  },
  {
    id = "sdd_fast",
    workflow = "sdd",
    mode = "simple",
    mode_badge = "solo",
    num = "02",
    name = "SDD Fast",
    icon = "spec",
    hl = "AVimBrandGreen",
    hotkey = "2",
    supports_mode = true,
    idle_hint = "spec.md · docs",
  },
  {
    id = "audit_preset",
    workflow = "audit",
    mode = "preset",
    mode_badge = "team",
    num = "03",
    name = "Audit Preset",
    icon = "review",
    hl = "AVimBrandTeal",
    hotkey = "3",
    supports_mode = true,
    idle_hint = "blind audit",
  },
  {
    id = "audit_fast",
    workflow = "audit",
    mode = "simple",
    mode_badge = "solo",
    num = "04",
    name = "Audit Fast",
    icon = "review",
    hl = "AVimBrandTeal",
    hotkey = "4",
    supports_mode = true,
    idle_hint = "blind audit",
  },
  {
    id = "wiki",
    workflow = "wiki",
    mode = "simple",
    mode_badge = "solo",
    num = "05",
    name = "Wiki",
    icon = "project",
    hl = "AVimBrandCyan",
    hotkey = "5",
    supports_mode = false,
    idle_hint = "raw/ → wiki/",
  },
  {
    id = "latchkey_auto",
    workflow = "latchkey",
    mode = "auto",
    policy = "auto",
    mode_badge = "pair",
    num = "06",
    name = "Latchkey Auto",
    icon = "agent",
    hl = "AVimBrandTeal",
    hotkey = "6",
    supports_mode = false,
    supports_policy = true,
    idle_hint = "smart guard",
  },
  {
    id = "latchkey_allow",
    workflow = "latchkey",
    mode = "allow_all",
    policy = "allow_all",
    mode_badge = "pair",
    num = "07",
    name = "Latchkey Allow",
    icon = "agent",
    hl = "AVimBrandTeal",
    hotkey = "7",
    supports_mode = false,
    supports_policy = true,
    idle_hint = "approve all",
  },
  {
    id = "latchkey_safe",
    workflow = "latchkey",
    mode = "conservative",
    policy = "conservative",
    mode_badge = "pair",
    num = "08",
    name = "Latchkey Safe",
    icon = "agent",
    hl = "AVimBrandTeal",
    hotkey = "8",
    supports_mode = false,
    supports_policy = true,
    idle_hint = "read & test",
  },
}

local wired = false
local dock_states = {} -- bufnr -> state table

local truncate_display = board.truncate_display

local function resolve_auditor_cli(snap)
  if type(snap.roles.auditor) == "string" and snap.roles.auditor ~= "" then
    return snap.roles.auditor
  end
  local main_id = snap.roles.main
  if snap.profile ~= "solo" then
    local runnable = agent.runnable_profiles()
    for _, name in ipairs(runnable) do
      if name ~= main_id then
        return name
      end
    end
  end
  return main_id or "auto"
end

local function resolve_role_cli(role, snap)
  if role == "auditor" then
    return resolve_auditor_cli(snap)
  elseif role == "doer" then
    local lk = type(snap.latchkey) == "table" and snap.latchkey or {}
    return lk.doer or snap.roles.main or "auto"
  elseif role == "watcher" then
    local lk = type(snap.latchkey) == "table" and snap.latchkey or {}
    return lk.watcher or snap.roles.helper or snap.roles.main or "auto"
  elseif role == "wiki" then
    return snap.roles.wiki or snap.roles.main or "auto"
  elseif type(role) == "string" and type(snap.roles[role]) == "string" and snap.roles[role] ~= "" then
    return snap.roles[role]
  end
  return snap.roles.main or "auto"
end

---Collect live Workflow entries (Built-in + declarative User Workflows) with active session flags.
---@return table[]
function M.entries()
  local snap = roles.snapshot()
  local root = project.workspace_root() or project.root()
  local wf_by_name = {}
  local user_wfs = {}
  local ok_ap, ap = pcall(require, "agent-powers")
  if ok_ap and type(ap) == "table" and type(ap.workflows) == "function" then
    for _, wf in ipairs(ap.workflows()) do
      wf_by_name[wf.name] = wf
      if wf.builtin == false then
        user_wfs[#user_wfs + 1] = wf
      end
    end
    table.sort(user_wfs, function(a, b) return a.name < b.name end)
  end

  local running_wfs = {}
  for _, item in ipairs(agent.running_for(root)) do
    if item.bufnr and vim.api.nvim_buf_is_valid(item.bufnr) then
      local wf = vim.b[item.bufnr].avim_workflow
      if type(wf) == "string" and wf ~= "" then
        local wdef = wf_by_name[wf]
        local fixed_simple = wdef and wdef.supports_mode == false and not wdef.supports_policy
        local wf_mode = fixed_simple and "simple" or (vim.b[item.bufnr].avim_workflow_mode or "preset")
        running_wfs[wf .. ":" .. wf_mode] = item.bufnr
      end
    end
  end

  local out = {}
  for _, def in ipairs(M.ITEMS) do
    local ap_def = wf_by_name[def.workflow]
    local role_for_def = (ap_def and ap_def.role) or "main"
    local cli = resolve_role_cli(role_for_def, snap)
    local run_key = def.workflow .. ":" .. def.mode
    local running_buf = running_wfs[run_key]
    out[#out + 1] = {
      id = def.id,
      workflow = def.workflow,
      builtin = true,
      num = def.num,
      name = def.name,
      icon = icons.get(def.icon),
      hl = def.hl,
      hotkey = def.hotkey,
      supports_mode = def.supports_mode,
      supports_policy = def.supports_policy == true,
      policy = def.policy,
      idle_hint = def.idle_hint,
      mode = def.mode,
      mode_badge = def.mode_badge,
      cli = cli,
      running = running_buf ~= nil,
      running_bufnr = running_buf,
    }
  end

  -- Dynamically append declarative User Workflows from agent-powers (strictly separated from Built-in)
  if #user_wfs > 0 then
    local function push_user_card(wf, mode_id, name_suffix, badge)
      local idx = #out + 1
      local cli = resolve_role_cli(wf.role, snap)
      local run_key = wf.name .. ":" .. mode_id
      out[idx] = {
        id = wf.supports_mode and (wf.name .. "_" .. mode_id) or wf.name,
        workflow = wf.name,
        builtin = false,
        num = ("%02d"):format(idx),
        name = name_suffix and (wf.label .. " " .. name_suffix) or wf.label,
        icon = icons.get("workflow"),
        hl = "AVimBrandCyan",
        hotkey = idx <= 9 and tostring(idx) or nil,
        supports_mode = wf.supports_mode == true,
        idle_hint = wf.layout or "agent",
        mode = mode_id,
        mode_badge = badge,
        cli = cli,
        running = running_wfs[run_key] ~= nil,
        running_bufnr = running_wfs[run_key],
      }
    end
    for _, wf in ipairs(user_wfs) do
      if wf.supports_mode then
        push_user_card(wf, "preset", "Preset", "team")
        push_user_card(wf, "simple", "Fast", "solo")
      else
        push_user_card(wf, "simple", nil, "solo")
      end
    end
  end

  return out
end

---Find an existing Workflow List window in the current tabpage (or nil).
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

local function find_tree_win()
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_config(win).relative == "" then
      local buf = vim.api.nvim_win_get_buf(win)
      local ft = vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].filetype or ""
      if ft == "snacks_picker_list" then
        return win
      end
    end
  end
  return nil
end

local function render_dock(buf, win, state)
  if not (vim.api.nvim_buf_is_valid(buf) and vim.api.nvim_win_is_valid(win)) then
    return
  end

  local win_w = math.max(22, vim.api.nvim_win_get_width(win))
  local win_h = math.max(10, vim.api.nvim_win_get_height(win))
  local inner_w = math.max(16, win_w - 4)
  local pad = "  "

  local items = M.entries()
  state.items = items

  local active_count = 0
  for _, it in ipairs(items) do
    if it.running then
      active_count = active_count + 1
    end
  end

  local prev_id = nil
  local ok_cur, cur_pos = pcall(vim.api.nvim_win_get_cursor, win)
  if ok_cur and type(state.row_entries) == "table" and state.row_entries[cur_pos[1]] then
    prev_id = state.row_entries[cur_pos[1]].id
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
    return #lines
  end

  push_blank()

  -- Calm single-line grouped list (panel title lives in the top header bar; body uses section eyebrows)
  local hdr_left = "BUILT-IN"
  local hdr_right = active_count > 0 and (active_count .. " active") or ""
  if hdr_right ~= "" then
    local hdr_gap = math.max(1, inner_w - vim.fn.strdisplaywidth(hdr_left) - vim.fn.strdisplaywidth(hdr_right))
    push({
      { pad },
      { hdr_left, "AVimSection" },
      { string.rep(" ", hdr_gap) },
      { hdr_right, "AVimBadgeActive" },
    })
  else
    push({ { pad }, { hdr_left, "AVimSection" } })
  end
  push_blank()

  local builtin_items = {}
  local user_items = {}
  for _, entry in ipairs(items) do
    if entry.builtin == false then
      user_items[#user_items + 1] = entry
    else
      builtin_items[#builtin_items + 1] = entry
    end
  end

  local function push_rows(row_list)
    for _, entry in ipairs(row_list) do
      local dot = entry.running and "●" or "○"
      local dot_hl = entry.running and "AVimBadgeActive" or "AVimSubtle"
      local mode_tag = entry.mode_badge or (entry.mode == "preset" and "team" or "solo")
      local mode_hl = ((entry.supports_mode and entry.mode == "preset") or (entry.supports_policy and entry.mode == "auto"))
          and "AVimBrandTeal"
        or "AVimMuted"
      local prefix = dot .. "  "
      local name_max = math.max(6, inner_w - vim.fn.strdisplaywidth(prefix) - vim.fn.strdisplaywidth(mode_tag) - 2)
      local name_txt = truncate_display(entry.name, name_max)
      local gap = math.max(1, inner_w - vim.fn.strdisplaywidth(prefix) - vim.fn.strdisplaywidth(name_txt) - vim.fn.strdisplaywidth(mode_tag))

      local r1 = push({
        { pad },
        { dot, dot_hl },
        { "  " },
        { name_txt, entry.running and "AVimTitle" or "AVimLabel" },
        { string.rep(" ", gap) },
        { mode_tag, mode_hl },
      })

      row_entries[r1] = entry
      nav_items[#nav_items + 1] = { row = r1, entry = entry }
    end
  end

  push_rows(builtin_items)

  if #user_items > 0 then
    push_blank()
    push_blank()
    push({ { pad }, { "CUSTOM", "AVimSection" } })
    push_blank()
    push_rows(user_items)
  end

  push_blank()
  push_blank()
  push({ { pad }, { "ACTIONS", "AVimSection" } })
  push_blank()

  local cfg_entries = {
    {
      id = "_presets",
      kind = "action",
      name = "Role Settings",
      hotkey = "p",
      run = function()
        require("avim.ui.settings").open({ tab = "agents" })
      end,
    },
    {
      id = "_custom",
      kind = "action",
      name = "New Workflow",
      hotkey = "c",
      run = function()
        local ok_wf, wf_mod = pcall(require, "avim.workflow")
        if ok_wf and type(wf_mod) == "table" and type(wf_mod.create_custom) == "function" then
          wf_mod.create_custom()
        end
      end,
    },
  }

  for _, ce in ipairs(cfg_entries) do
    local key_txt = ce.hotkey
    local prefix = "·  "
    local name_max = math.max(6, inner_w - vim.fn.strdisplaywidth(prefix) - vim.fn.strdisplaywidth(key_txt) - 2)
    local name_txt = truncate_display(ce.name, name_max)
    local gap = math.max(1, inner_w - vim.fn.strdisplaywidth(prefix) - vim.fn.strdisplaywidth(name_txt) - vim.fn.strdisplaywidth(key_txt))
    local rc = push({
      { pad },
      { prefix, "AVimSubtle" },
      { name_txt, "AVimMuted" },
      { string.rep(" ", gap) },
      { key_txt, "AVimKey" },
    })
    row_entries[rc] = ce
    nav_items[#nav_items + 1] = { row = rc, entry = ce }
  end

  push_blank()

  vim.b[buf].loong_card_top_offset = nil
  board.render(buf, state.ns, lines, spans_by_row)
  state.row_entries = row_entries
  state.nav_items = nav_items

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
    pcall(vim.api.nvim_win_set_cursor, win, { target_row, 2 })
  end

  local loong = package.loaded["loong"]
  if type(loong) == "table" and type(loong.refresh_chrome) == "function" then
    vim.schedule(loong.refresh_chrome)
  end
end

---Refresh every open Workflow List buffer.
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

---Close the Workflow List window in the current tabpage if open.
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

local function launch_entry(entry, opts)
  if type(entry) ~= "table" then
    return false
  end
  if entry.kind == "action" and type(entry.run) == "function" then
    entry.run()
    return true
  end
  opts = opts or {}
  local ok_wf, wf_mod = pcall(require, "avim.workflow")
  if not (ok_wf and type(wf_mod) == "table" and type(wf_mod.open_workflow) == "function") then
    vim.notify("aVim: workflow module is unavailable", vim.log.levels.WARN)
    return false
  end
  local wf_id = entry.workflow or entry.id
  if opts.init and wf_id == "wiki" and type(wf_mod.wiki_init) == "function" then
    wf_mod.wiki_init()
    return true
  end
  local launch_opts = {}
  if entry.supports_policy then
    launch_opts.policy = opts.policy or entry.policy or entry.mode
  elseif entry.supports_mode then
    launch_opts.mode = opts.mode or entry.mode
  end
  if opts.keep_workflow_dock then
    launch_opts.keep_workflow_dock = true
    launch_opts.dedicated_tab = false
  end
  wf_mod.open_workflow(wf_id, launch_opts)
  return true
end

---Open (or refresh) the full-height Workflow Tree panel.
---Supports `opts.side == "left"` (pinned Workflow Mode sidebar), `opts.placement == "right_of_tree"`,
---or default right-docked vertical sidebar.
---@param opts? { focus?: boolean, width?: integer, side?: "left"|"right", placement?: "right_of_tree"|"sidebar" }
---@return integer|nil win, integer|nil buf
function M.open(opts)
  opts = opts or {}
  local focus = opts.focus ~= false
  local side = opts.side == "left" and "left" or "right"
  local width = math.max(22, tonumber(opts.width) or M.DEFAULT_WIDTH)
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
  local win
  if side == "left" then
    vim.cmd(("topleft vertical %dsplit"):format(width))
    win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(win, buf)
  elseif opts.placement == "right_of_tree" then
    local tree_win = find_tree_win()
    if tree_win and vim.api.nvim_win_is_valid(tree_win) then
      vim.api.nvim_set_current_win(tree_win)
    end
    vim.cmd(("rightbelow vertical %dsplit"):format(width))
    win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(win, buf)
  else
    vim.cmd(("botright vertical %dsplit"):format(width))
    win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(win, buf)
  end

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
  lwo("winhighlight", "Normal:AVimDockNormal,NormalNC:AVimDockNormalNC,EndOfBuffer:AVimDockEndOfBuffer")

  local ns = vim.api.nvim_create_namespace("avim_workflow_dock_" .. buf)
  local state = {
    ns = ns,
    side = side,
    items = {},
    row_entries = {},
    nav_items = {},
  }
  dock_states[buf] = state

  render_dock(buf, win, state)

  local bopts = { buffer = buf, silent = true, nowait = true }
  local function current_entry()
    local cur_win = vim.api.nvim_get_current_win()
    local lnum = vim.api.nvim_win_get_cursor(cur_win)[1]
    return state.row_entries[lnum], cur_win
  end

  local function rerender()
    local wins = vim.fn.win_findbuf(buf)
    if type(wins) == "table" and wins[1] and vim.api.nvim_win_is_valid(wins[1]) then
      render_dock(buf, wins[1], state)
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
      target_idx = delta > 0 and 1 or #items
    elseif wrap then
      target_idx = ((idx - 1 + delta) % #items) + 1
    else
      target_idx = math.max(1, math.min(#items, idx + delta))
    end
    pcall(vim.api.nvim_win_set_cursor, cur_win, { items[target_idx].row, 2 })
  end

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

  local function trigger_current(lopts)
    local entry = current_entry()
    if entry then
      lopts = vim.tbl_extend("force", {}, lopts or {}, {
        keep_workflow_dock = state.side == "left",
      })
      launch_entry(entry, lopts)
    end
  end

  local function wopt(desc)
    return vim.tbl_extend("force", bopts, { desc = desc })
  end
  vim.keymap.set("n", "<CR>", function() trigger_current() end, wopt("Launch workflow"))
  vim.keymap.set("n", "<2-LeftMouse>", function() trigger_current() end, bopts)
  vim.keymap.set("n", "o", function() trigger_current() end, wopt("Launch workflow"))
  vim.keymap.set("n", "l", function() trigger_current() end, wopt("Launch workflow"))
  vim.keymap.set("n", "s", function() trigger_current({ mode = "simple" }) end, wopt("Launch solo / fast"))
  vim.keymap.set("n", "f", function() trigger_current({ mode = "simple" }) end, wopt("Launch solo / fast"))
  vim.keymap.set("n", "c", function()
    local ok_wf, wf_mod = pcall(require, "avim.workflow")
    if ok_wf and type(wf_mod) == "table" and type(wf_mod.create_custom) == "function" then
      wf_mod.create_custom()
    end
  end, wopt("New User Workflow (/workflow)"))
  vim.keymap.set("n", "p", function()
    require("avim.ui.settings").open({ tab = "agents" })
  end, wopt("Open Role Settings"))
  vim.keymap.set("n", "i", function()
    local entry = current_entry()
    if entry and (entry.workflow or entry.id) == "wiki" then
      launch_entry(entry, { init = true, keep_workflow_dock = state.side == "left" })
    else
      require("avim.ui.settings").open({ tab = "agents" })
    end
  end, wopt("Init Wiki / Role Settings"))
  vim.keymap.set("n", "r", rerender, wopt("Refresh list"))
  vim.keymap.set("n", "?", function()
    board.show_keymap_help({
      title = " Workflows · Keymaps ",
      ns = "avim_workflow_dock_help",
      sections = {
        {
          title = "Workflows",
          items = {
            { key = "<CR> / o / l", desc = "Launch highlighted workflow" },
            { key = "1 - 9", desc = "Instant launch workflow #1 - #9" },
            { key = "s / f", desc = "Launch in solo (Fast) mode" },
            { key = "i", desc = "Initialize Wiki vault (on Wiki) or open Role Settings" },
            { key = "p", desc = "Open Role & Workflow Settings" },
            { key = "c", desc = "Create custom User Workflow (/workflow)" },
            { key = "r / q", desc = "Refresh list / close panel" },
          },
        },
      },
    })
  end, wopt("Show keymaps"))
  vim.keymap.set("n", "q", function() M.close() end, wopt("Close panel"))

  for i = 1, 9 do
    vim.keymap.set("n", tostring(i), function()
      local item = state.items and state.items[i]
      if item then
        launch_entry(item, { keep_workflow_dock = state.side == "left" })
      end
    end, bopts)
  end

  local group = vim.api.nvim_create_augroup("avim_workflow_dock_buf_" .. buf, { clear = true })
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

---Toggle the Workflow List panel (pins left inside Workflow layout, right standalone).
---@param opts? { side?: "left"|"right", width?: integer, focus?: boolean }
---@return boolean opened
function M.toggle(opts)
  opts = opts or {}
  local dash = package.loaded["avim.ui.dashboard"]
  if type(dash) == "table" and type(dash.mark_sidebar_manual) == "function" then
    dash.mark_sidebar_manual("workflow_dock")
  end
  if M.find_win() then
    M.close()
    return false
  end
  local tab_mode = vim.t[vim.api.nvim_get_current_tabpage()].avim_mode
  local side = opts.side or (tab_mode == "workflow" and "left" or "right")
  local width = opts.width
    or (side == "left" and math.min(32, math.max(26, math.floor(vim.o.columns * 0.22))) or nil)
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

  vim.api.nvim_create_user_command("AVimWorkflowDock", function()
    M.toggle()
  end, { desc = "Toggle the Workflow List panel" })

  local actions = require("avim.core.actions")
  actions.map("n", "<leader>wl", "<cmd>AVimWorkflowDock<cr>", {
    group = "Workflow",
    module = "workflow",
    desc = "List",
    label = "Toggle Workflow list (:AVimWorkflowDock)",
    cmd = "AVimWorkflowDock",
  })

  local group = vim.api.nvim_create_augroup("avim_workflow_dock_sync", { clear = true })
  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = { "AgentBufferOpen", "AgentBufferExit", "AgentBufferClosed" },
    callback = function()
      vim.schedule(M.refresh_all)
    end,
    desc = "Refresh open aVim Workflow List badges when Agent jobs change",
  })
  vim.api.nvim_create_autocmd("DirChanged", {
    group = group,
    callback = function()
      vim.schedule(M.refresh_all)
    end,
    desc = "Refresh open aVim Workflow List on directory change",
  })
end

return M
