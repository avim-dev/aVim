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
    id = "sdd",
    num = "01",
    name = "SDD",
    icon = "spec",
    hl = "AVimBrandGreen",
    hotkey = "1",
    supports_mode = true,
    idle_hint = "spec.md · docs",
  },
  {
    id = "audit",
    num = "02",
    name = "Audit",
    icon = "review",
    hl = "AVimBrandTeal",
    hotkey = "2",
    supports_mode = true,
    idle_hint = "blind audit",
  },
  {
    id = "wiki",
    num = "03",
    name = "Wiki",
    icon = "project",
    hl = "AVimBrandCyan",
    hotkey = "3",
    supports_mode = false,
    idle_hint = "raw/ → wiki/",
  },
}

local wired = false
local dock_states = {} -- bufnr -> state table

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

---Collect live Workflow entries with active session flags, effective mode, and resolved CLI Agent.
---@return table[]
function M.entries()
  local snap = roles.snapshot()
  local root = project.workspace_root() or project.root()
  local running_wfs = {}
  for _, item in ipairs(agent.running_for(root)) do
    if item.bufnr and vim.api.nvim_buf_is_valid(item.bufnr) then
      local wf = vim.b[item.bufnr].avim_workflow
      if type(wf) == "string" and wf ~= "" then
        running_wfs[wf] = item.bufnr
      end
    end
  end

  local out = {}
  for _, def in ipairs(M.ITEMS) do
    local mode, cli
    if def.id == "sdd" then
      mode = (snap.workflow_modes and snap.workflow_modes.sdd) or snap.mode or "preset"
      cli = snap.roles.main or "auto"
    elseif def.id == "audit" then
      mode = (snap.workflow_modes and snap.workflow_modes.audit) or snap.mode or "preset"
      cli = resolve_auditor_cli(snap)
    else
      mode = "simple"
      cli = snap.roles.wiki or snap.roles.main or "auto"
    end
    out[#out + 1] = {
      id = def.id,
      num = def.num,
      name = def.name,
      icon = icons.get(def.icon),
      hl = def.hl,
      hotkey = def.hotkey,
      supports_mode = def.supports_mode,
      idle_hint = def.idle_hint,
      mode = mode,
      cli = cli,
      running = running_wfs[def.id] ~= nil,
      running_bufnr = running_wfs[def.id],
    }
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
      if vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].filetype == "NvimTree" then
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

  -- Explicit Mode Switcher at top (Preset multi-Agent vs Simple solo; press <CR>, click, or `m` to toggle)
  local snap = roles.snapshot()
  local is_preset = (snap.mode or "preset") == "preset"
  local mode_hdr_r = "m"
  local mhdr_gap = math.max(1, inner_w - vim.fn.strdisplaywidth("MODE") - vim.fn.strdisplaywidth(mode_hdr_r))
  push({
    { pad },
    { "MODE", "AVimSection" },
    { string.rep(" ", mhdr_gap) },
    { mode_hdr_r, "AVimKey" },
  })
  local preset_lbl = is_preset and "● Preset" or "○ Preset"
  local simple_lbl = (not is_preset) and "● Simple" or "○ Simple"
  local mode_entry = {
    id = "_mode_toggle",
    kind = "action",
    name = "Toggle Preset / Simple Mode",
    run = function()
      local next_m = roles.toggle_mode()
      vim.notify("aVim: Workflow mode -> " .. (next_m == "preset" and "Preset (multi-Agent)" or "Simple (solo)"), vim.log.levels.INFO)
      M.refresh_all()
    end,
  }
  local r_mode = push({
    { pad },
    { preset_lbl, is_preset and "AVimBrandGreen" or "AVimMuted" },
    { "   " },
    { simple_lbl, (not is_preset) and "AVimBrandGreen" or "AVimMuted" },
  })
  row_entries[r_mode] = mode_entry
  nav_items[#nav_items + 1] = { row = r_mode, entry = mode_entry }
  push_blank()

  -- Workflows section header
  local hdr_left = "WORKFLOWS"
  local hdr_right = active_count > 0 and (active_count .. " active") or (#items .. " ready")
  local hdr_gap = math.max(1, inner_w - vim.fn.strdisplaywidth(hdr_left) - vim.fn.strdisplaywidth(hdr_right))
  push({
    { pad },
    { hdr_left, "AVimSection" },
    { string.rep(" ", hdr_gap) },
    { hdr_right, active_count > 0 and "AVimBadgeActive" or "AVimMuted" },
  })
  push_blank()

  -- Clean 2-row workflow cards matching CLI Agents visual language (dot + name + mode badge / cli + hint + key)
  for idx, entry in ipairs(items) do
    local dot = entry.running and "●" or "○"
    local dot_hl = entry.running and "AVimBadgeActive" or "AVimSubtle"
    local mode_tag = entry.supports_mode and entry.mode or "solo"
    local mode_hl = (entry.supports_mode and entry.mode == "preset") and "AVimBrandTeal" or "AVimMuted"
    local prefix = dot .. " " .. entry.num .. " "
    local name_max = math.max(6, inner_w - vim.fn.strdisplaywidth(prefix) - vim.fn.strdisplaywidth(mode_tag) - 1)
    local name_txt = truncate_display(entry.name, name_max)
    local gap = math.max(1, inner_w - vim.fn.strdisplaywidth(prefix) - vim.fn.strdisplaywidth(name_txt) - vim.fn.strdisplaywidth(mode_tag))

    local r1 = push({
      { pad },
      { dot, dot_hl },
      { " " },
      { entry.num .. " ", "AVimSubtle" },
      { name_txt, "AVimLabel" },
      { string.rep(" ", gap) },
      { mode_tag, mode_hl },
    })

    local sub_left = entry.running and ("running · " .. entry.cli) or (entry.cli .. " · " .. entry.idle_hint)
    local key_txt = entry.hotkey
    local sub_max = math.max(8, inner_w - 4 - vim.fn.strdisplaywidth(key_txt) - 2)
    local sub_txt = truncate_display(sub_left, sub_max)
    local sub_gap = math.max(1, inner_w - 4 - vim.fn.strdisplaywidth(sub_txt) - vim.fn.strdisplaywidth(key_txt))
    local r2 = push({
      { pad .. "    " },
      { sub_txt, entry.running and "AVimBadgeActive" or "AVimMuted" },
      { string.rep(" ", sub_gap) },
      { key_txt, "AVimSubtle" },
    })

    row_entries[r1] = entry
    row_entries[r2] = entry
    nav_items[#nav_items + 1] = { row = r1, entry = entry }

    if idx < #items then
      push_blank()
    end
  end

  -- Settings & Custom Workflow section
  push_blank()
  push({ { pad }, { "CONFIGURE", "AVimSection" } })
  push_blank()

  local cfg_entries = {
    {
      id = "_presets",
      kind = "action",
      name = "Role & Mode Presets",
      hotkey = "p",
      run = function()
        local ok_wf, wf_mod = pcall(require, "avim.workflow")
        if ok_wf and type(wf_mod) == "table" and type(wf_mod.presets) == "function" then
          wf_mod.presets()
        end
      end,
    },
    {
      id = "_custom",
      kind = "action",
      name = "Custom Workflow",
      hotkey = "c",
      run = function()
        if vim.fn.exists(":AVimCustomize") == 2 then
          vim.cmd("AVimCustomize")
        else
          vim.notify("aVim: add custom workflows in lua/user/config.lua or .agents/skills/<name>/SKILL.md", vim.log.levels.INFO)
        end
      end,
    },
  }

  for _, ce in ipairs(cfg_entries) do
    local key_txt = ce.hotkey
    local prefix = "· "
    local name_max = math.max(6, inner_w - vim.fn.strdisplaywidth(prefix) - vim.fn.strdisplaywidth(key_txt) - 2)
    local name_txt = truncate_display(ce.name, name_max)
    local gap = math.max(1, inner_w - vim.fn.strdisplaywidth(prefix) - vim.fn.strdisplaywidth(name_txt) - vim.fn.strdisplaywidth(key_txt))
    local rc = push({
      { pad },
      { prefix, "AVimSubtle" },
      { name_txt, "AVimLabel" },
      { string.rep(" ", gap) },
      { key_txt, "AVimKey" },
    })
    row_entries[rc] = ce
    nav_items[#nav_items + 1] = { row = rc, entry = ce }
  end

  push_blank()
  local foot_txt = truncate_display("↵ run · m mode · p presets", inner_w)
  push({
    { pad },
    { foot_txt, "AVimSubtle" },
  })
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

  local cf = package.loaded["loong.card_frame"]
  if type(cf) == "table" and type(cf.update) == "function" then
    vim.schedule(cf.update)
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
  if opts.init and entry.id == "wiki" and type(wf_mod.wiki_init) == "function" then
    wf_mod.wiki_init()
    return true
  end
  local launch_opts = {}
  if entry.supports_mode then
    launch_opts.mode = opts.mode or entry.mode
  end
  if opts.keep_workflow_dock then
    launch_opts.keep_workflow_dock = true
    launch_opts.dedicated_tab = false
  end
  wf_mod.open_workflow(entry.id, launch_opts)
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

  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = "no"
  vim.wo[win].foldcolumn = "0"
  vim.wo[win].cursorline = true
  vim.wo[win].wrap = false
  vim.wo[win].winfixwidth = true
  vim.wo[win].winhighlight = "Normal:AVimDockNormal,NormalNC:AVimDockNormalNC,EndOfBuffer:AVimDockEndOfBuffer"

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
    local target_idx = idx and math.max(1, math.min(#items, idx + delta)) or (delta > 0 and 1 or #items)
    pcall(vim.api.nvim_win_set_cursor, cur_win, { items[target_idx].row, 2 })
  end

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

  local function trigger_current(lopts)
    local entry = current_entry()
    if entry then
      lopts = vim.tbl_extend("force", {}, lopts or {}, {
        keep_workflow_dock = state.side == "left",
      })
      launch_entry(entry, lopts)
    end
  end

  vim.keymap.set("n", "<CR>", function() trigger_current() end, bopts)
  vim.keymap.set("n", "<2-LeftMouse>", function() trigger_current() end, bopts)
  vim.keymap.set("n", "o", function() trigger_current() end, bopts)
  vim.keymap.set("n", "l", function() trigger_current() end, bopts)
  vim.keymap.set("n", "s", function() trigger_current({ mode = "simple" }) end, bopts)
  vim.keymap.set("n", "f", function() trigger_current({ mode = "simple" }) end, bopts)
  vim.keymap.set("n", "c", function()
    if vim.fn.exists(":AVimCustomize") == 2 then
      vim.cmd("AVimCustomize")
    else
      vim.notify("aVim: add custom workflows in lua/user/config.lua or .agents/skills/<name>/SKILL.md", vim.log.levels.INFO)
    end
  end, bopts)
  vim.keymap.set("n", "p", function()
    local entry = current_entry()
    local ok_wf, wf_mod = pcall(require, "avim.workflow")
    if ok_wf and type(wf_mod) == "table" and type(wf_mod.presets) == "function" then
      wf_mod.presets({ workflow = entry and entry.id or nil })
    end
  end, bopts)
  vim.keymap.set("n", "i", function()
    local entry = current_entry()
    if entry and entry.id == "wiki" then
      launch_entry(entry, { init = true })
    else
      local ok_wf, wf_mod = pcall(require, "avim.workflow")
      if ok_wf and type(wf_mod) == "table" and type(wf_mod.presets) == "function" then
        wf_mod.presets({ workflow = entry and entry.id or nil })
      end
    end
  end, bopts)
  vim.keymap.set("n", "m", function()
    local next_mode = roles.toggle_mode()
    vim.notify("aVim: Workflow mode -> " .. next_mode, vim.log.levels.INFO)
    rerender()
  end, bopts)
  vim.keymap.set("n", "r", rerender, bopts)
  vim.keymap.set("n", "q", function() M.close() end, bopts)

  for i = 1, #M.ITEMS do
    vim.keymap.set("n", tostring(i), function()
      local item = state.items and state.items[i]
      if item then
        launch_entry(item)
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

---Toggle the Workflow List panel.
---@return boolean opened
function M.toggle()
  local dash = package.loaded["avim.ui.dashboard"]
  if type(dash) == "table" and type(dash.mark_sidebar_manual) == "function" then
    dash.mark_sidebar_manual("workflow_dock")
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

  vim.api.nvim_create_user_command("AVimWorkflowDock", function()
    M.toggle()
  end, { desc = "Toggle the Workflow List panel" })

  local actions = require("avim.core.actions")
  actions.map("n", "<leader>pl", "<cmd>AVimWorkflowDock<cr>", {
    group = "Workflow",
    module = "workflow",
    desc = "Workflow list",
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
