-- Dedicated Workspace Mode layouts launched from the minimalist aVim Dashboard:
--   1. Coding   : Left File Tree | Right Edit Buffer
--   2. Agent    : Left Agent List (installed, discover & roles) | Right Agent Buffer
--   3. Workflow : Left Workflow List (engines, presets & custom) | Right Workflow Layout

local actions = require("avim.core.actions")
local agent = require("avim.agent")
local agent_dock = require("avim.ui.agent_dock")
local board = require("avim.ui.board")
local fs = require("avim.core.fs")
local platform = require("avim.core.platform")
local project = require("avim.core.project")
local roles = require("avim.agent.roles")
local workflow_dock = require("avim.ui.workflow_dock")

local M = {}

local wired = false
local transitioning_depth = 0

---Return whether a layout transition (`with_atomic_layout`) is currently in progress.
---@return boolean
function M.is_transitioning()
  return transitioning_depth > 0
end

local function set_chrome_suspended(flag)
  local loong = package.loaded["loong"]
  if type(loong) == "table" and type(loong.suspend_chrome) == "function" then
    pcall(loong.suspend_chrome, flag)
  end
end

local function refresh_chrome(sync)
  pcall(vim.api.nvim_exec_autocmds, "User", { pattern = "AVimModeChanged" })
  local loong = package.loaded["loong"]
  if type(loong) == "table" and type(loong.refresh_chrome) == "function" then
    if sync then
      pcall(loong.refresh_chrome)
    else
      vim.schedule(loong.refresh_chrome)
    end
  end
  if sync then
    pcall(vim.cmd.redrawstatus)
  else
    vim.schedule(function()
      pcall(vim.cmd.redrawstatus)
    end)
  end
end

---Execute a full layout transition atomically without intermediate redraw flashes
---or synchronous cmdheight=0 Hit-Enter prompts from mid-transition vim.notify calls.
---@param fn fun()
---@return boolean ok, any err
local function with_atomic_layout(fn)
  local prev_lr = vim.o.lazyredraw
  local prev_notify = vim.notify
  local queued_notifs = {}
  vim.o.lazyredraw = true
  transitioning_depth = transitioning_depth + 1
  set_chrome_suspended(true)
  vim.notify = function(msg, level, nopts)
    queued_notifs[#queued_notifs + 1] = { msg = msg, level = level, opts = nopts }
  end

  local ok, err = pcall(fn)

  vim.notify = prev_notify
  set_chrome_suspended(false)
  transitioning_depth = math.max(0, transitioning_depth - 1)
  refresh_chrome(true)
  vim.o.lazyredraw = prev_lr
  if #vim.api.nvim_list_uis() > 0 then
    pcall(vim.cmd, "redraw")
  end

  if #queued_notifs > 0 then
    local flush = function()
      for _, item in ipairs(queued_notifs) do
        pcall(vim.notify, item.msg, item.level, item.opts)
      end
    end
    if #vim.api.nvim_list_uis() > 0 then
      vim.schedule(flush)
    else
      flush()
    end
  end
  return ok, err
end

local function apply_editor_wo(win)
  if win and vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_set_option_value, "number", vim.go.number, { scope = "local", win = win })
    pcall(vim.api.nvim_set_option_value, "relativenumber", vim.go.relativenumber, { scope = "local", win = win })
    pcall(vim.api.nvim_set_option_value, "signcolumn", vim.go.signcolumn, { scope = "local", win = win })
    pcall(vim.api.nvim_set_option_value, "cursorline", vim.go.cursorline, { scope = "local", win = win })
  end
end

local is_explorer_ft = board.is_explorer_ft

local function close_explorer_in_tab(tab)
  local ok_exp, explorer = pcall(require, "avim.explorer")
  if ok_exp and type(explorer.close_in_tab) == "function" then
    pcall(explorer.close_in_tab, tab)
  end
end

---Collapse all windows in `tab` down to a single clean host window without killing background Agents
---or discarding user file buffers (they stay alive in the buffer list).
---@param tab integer
---@return integer host_win
local function collapse_tab_to_single_win(tab)
  close_explorer_in_tab(tab)
  pcall(vim.cmd, "diffoff!")

  local wins = {}
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
    if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
      wins[#wins + 1] = w
    end
  end

  local host_win = vim.api.nvim_get_current_win()
  local host_valid = false
  for _, w in ipairs(wins) do
    local b = vim.api.nvim_win_get_buf(w)
    local ft = vim.api.nvim_buf_is_valid(b) and vim.bo[b].filetype or ""
    if w == host_win and not is_explorer_ft(ft) and ft ~= agent_dock.FILETYPE and ft ~= workflow_dock.FILETYPE then
      host_valid = true
      break
    end
  end
  if not host_valid then
    for _, w in ipairs(wins) do
      local b = vim.api.nvim_win_get_buf(w)
      local ft = vim.api.nvim_buf_is_valid(b) and vim.bo[b].filetype or ""
      if not is_explorer_ft(ft) and ft ~= agent_dock.FILETYPE and ft ~= workflow_dock.FILETYPE then
        host_win = w
        host_valid = true
        break
      end
    end
  end
  if not host_valid then
    host_win = wins[1] or vim.api.nvim_get_current_win()
  end

  local pg = package.loaded["avim.ui.pane_group"]
  for _, w in ipairs(wins) do
    if type(pg) == "table" and type(pg.detach) == "function" then
      pg.detach(w)
    end
    if w ~= host_win and vim.api.nvim_win_is_valid(w) and #vim.api.nvim_tabpage_list_wins(tab) > 1 then
      pcall(vim.api.nvim_win_close, w, true)
    end
  end

  if vim.api.nvim_win_is_valid(host_win) then
    vim.api.nvim_set_current_win(host_win)
  end
  return vim.api.nvim_get_current_win()
end

---Exit the entire active layout (Code / Agent / Workflow / Review / custom splits) cleanly
---and return to the single-window minimalist Dashboard.
---Background Agent processes and edited file buffers stay alive in the buffer list.
function M.exit_layout()
  local tab = vim.api.nvim_get_current_tabpage()
  local cur_buf = vim.api.nvim_get_current_buf()
  local cur_ft = vim.api.nvim_buf_is_valid(cur_buf) and vim.bo[cur_buf].filetype or ""

  -- Already on clean single-window Dashboard: nothing to tear down
  if cur_ft == "avim-dashboard" then
    local normal_wins = 0
    for _, w in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
      if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
        normal_wins = normal_wins + 1
      end
    end
    if normal_wins == 1 then
      vim.t[tab].avim_mode = nil
      return
    end
  end

  pcall(vim.cmd, "stopinsert")
  with_atomic_layout(function()
    local host_win = collapse_tab_to_single_win(tab)
    vim.t[tab].avim_mode = nil
    vim.api.nvim_set_current_win(host_win)
    require("avim.ui.dashboard").open()
  end)
end

---Prepare a clean single host window for a mode layout:
---  - On Dashboard or inside an existing aVim Mode tab (`vim.t.avim_mode ~= nil`): cleanly replaces
---    the previous mode layout in-place so switching Code <-> Agent <-> Workflow never orphans sidebars.
---  - On an empty single-window tab: reuses it in-place.
---  - On a manual user editing tab with real files: opens a clean dedicated tab.
---@param target_mode "code"|"agent"|"workflow"
---@return integer host_win, string root
local function prepare_mode_host(target_mode)
  local root = project.workspace_root() or project.root()
  local tab = vim.api.nvim_get_current_tabpage()
  local cur_win = vim.api.nvim_get_current_win()
  local cur_buf = vim.api.nvim_win_get_buf(cur_win)
  local cur_ft = vim.api.nvim_buf_is_valid(cur_buf) and vim.bo[cur_buf].filetype or ""

  if cur_ft == "avim-dashboard" or vim.t[tab].avim_mode ~= nil then
    pcall(vim.cmd, "stopinsert")
    local host = collapse_tab_to_single_win(tab)
    vim.t[tab].avim_mode = target_mode
    return host, root
  end

  local is_empty = vim.bo[cur_buf].buftype == ""
    and not vim.bo[cur_buf].modified
    and vim.api.nvim_buf_get_name(cur_buf) == ""
  if is_empty then
    local lines = vim.api.nvim_buf_get_lines(cur_buf, 0, 2, false)
    is_empty = #lines <= 1 and (lines[1] == nil or lines[1] == "")
  end
  if is_empty and #vim.api.nvim_tabpage_list_wins(tab) == 1 then
    vim.t[tab].avim_mode = target_mode
    return cur_win, root
  end

  vim.cmd("tabnew")
  local new_tab = vim.api.nvim_get_current_tabpage()
  vim.t[new_tab].avim_mode = target_mode
  return vim.api.nvim_get_current_win(), root
end

local function find_existing_edit_buf(root)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.bo[b].buflisted and vim.bo[b].buftype == "" then
      local name = vim.api.nvim_buf_get_name(b)
      if name ~= "" and vim.fn.isdirectory(name) == 0 and (not root or platform.is_subpath(name, root)) then
        return b
      end
    end
  end
  return nil
end

local function pick_initial_project_file(root)
  for _, rel in ipairs({ "spec.md", "README.md", "README.zh-CN.md", "init.lua", "package.json", "Cargo.toml", "go.mod" }) do
    local p = root .. "/" .. rel
    if vim.fn.filereadable(p) == 1 then
      return p
    end
  end
  return nil
end

local function get_ab()
  local ok, ab = pcall(require, "agent-buffer")
  if ok and type(ab) == "table" and type(ab.open) == "function" then
    return ab
  end
  return nil
end

local function is_blank_normal_buf(buf)
  if not (buf and vim.api.nvim_buf_is_valid(buf)) then
    return false
  end
  if vim.bo[buf].buftype ~= "" or vim.bo[buf].filetype ~= "" or vim.bo[buf].modified then
    return false
  end
  if vim.api.nvim_buf_get_name(buf) ~= "" then
    return false
  end
  local lines = vim.api.nvim_buf_get_lines(buf, 0, 2, false)
  return #lines <= 1 and (lines[1] == nil or lines[1] == "")
end

---Find an active non-sidebar editing window in `tab` that already belongs to `root`.
---@param tab integer
---@param root string
---@return integer|nil
local function find_active_code_win(tab, root)
  local candidates = {}
  local cur_win = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_is_valid(cur_win) and vim.api.nvim_win_get_tabpage(cur_win) == tab then
    candidates[#candidates + 1] = cur_win
  end
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
    if w ~= cur_win then
      candidates[#candidates + 1] = w
    end
  end
  for _, w in ipairs(candidates) do
    if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
      local b = vim.api.nvim_win_get_buf(w)
      if vim.api.nvim_buf_is_valid(b) then
        local ft = vim.bo[b].filetype
        local bt = vim.bo[b].buftype
        if bt == "" and ft ~= "avim-dashboard" and not is_explorer_ft(ft)
          and ft ~= agent_dock.FILETYPE and ft ~= workflow_dock.FILETYPE
        then
          local bname = vim.api.nvim_buf_get_name(b)
          if bname == "" or platform.is_subpath(bname, root) then
            return w
          end
        end
      end
    end
  end
  return nil
end

---Mode 1: Coding Layout
---  Left  : File Tree (snacks.explorer)
---  Right : Edit Buffer (existing project file, spec.md/README.md, or clean buffer)
---@param opts? { root?: string }
function M.open_code(opts)
  opts = opts or {}
  local ok, err = with_atomic_layout(function()
    local tab = vim.api.nvim_get_current_tabpage()
    local root = opts.root or project.workspace_root() or project.root()

    -- Already in Coding layout for this project: idempotently ensure File Tree is open
    -- and focus the active editing window without tearing down buffers.
    if vim.t[tab].avim_mode == "code" then
      local keep_win = find_active_code_win(tab, root)
      if keep_win then
        vim.api.nvim_set_current_win(keep_win)
        if actions.mod_enabled("explorer") then
          local ok_exp, explorer = pcall(require, "avim.explorer")
          if ok_exp and type(explorer.open_sidebar) == "function" then
            explorer.open_sidebar({ root = root, focus = false, defer_git = true })
          end
        end
        if vim.api.nvim_win_is_valid(keep_win) then
          apply_editor_wo(keep_win)
          vim.api.nvim_set_current_win(keep_win)
          pcall(vim.cmd, "stopinsert")
        end
        return
      end
    end

    local host_win, detected_root = prepare_mode_host("code")
    root = opts.root or detected_root
    local edit_win = host_win
    vim.api.nvim_set_current_win(edit_win)

    -- Left FIRST: anchor the File Tree before opening the edit file so the right pane
    -- loads directly at its final position and width without a full-width flash/jump.
    if actions.mod_enabled("explorer") then
      local ok_exp, explorer = pcall(require, "avim.explorer")
      if ok_exp and type(explorer.open_sidebar) == "function" then
        explorer.open_sidebar({ root = root, focus = false, defer_git = true })
      end
    end

    if vim.api.nvim_win_is_valid(edit_win) then
      vim.api.nvim_set_current_win(edit_win)
    else
      edit_win = vim.api.nvim_get_current_win()
    end

    -- Right: load an existing real buffer inside `root`, a canonical project file, or a clean editing buffer
    local existing_buf = find_existing_edit_buf(root)
    if existing_buf then
      vim.api.nvim_win_set_buf(edit_win, existing_buf)
    else
      local candidate = pick_initial_project_file(root)
      if candidate then
        fs.open_file(candidate, edit_win)
      elseif not is_blank_normal_buf(vim.api.nvim_win_get_buf(edit_win)) then
        vim.cmd("enew")
        edit_win = vim.api.nvim_get_current_win()
      end
    end

    -- Keep focus in the Edit Buffer in Normal mode with line numbers & gutter restored immediately
    if vim.api.nvim_win_is_valid(edit_win) then
      apply_editor_wo(edit_win)
      vim.api.nvim_set_current_win(edit_win)
      pcall(vim.cmd, "stopinsert")
    end
  end)
  if not ok then
    vim.notify("aVim: failed to open Coding layout: " .. tostring(err), vim.log.levels.ERROR)
  end
end

---Mode 2: Agent Layout
---  Left  : Agent List (installed CLIs + custom CLI import + role assignment via d/m)
---  Right : Live Agent Terminal Buffer
---@param opts? { root?: string }
function M.open_agent(opts)
  opts = opts or {}
  local agent_win = nil
  local dock_win = nil
  local launched_agent = false

  local ok, err = with_atomic_layout(function()
    local host_win, detected_root = prepare_mode_host("agent")
    local root = opts.root or detected_root
    agent_win = host_win
    vim.api.nvim_set_current_win(agent_win)

    -- Left FIRST: pin Agent List before spawning the CLI Agent so the terminal PTY boots
    -- at its exact final width without a full-width flash or mid-boot SIGWINCH resize.
    local dock_w = math.min(34, math.max(28, math.floor(vim.o.columns * 0.24)))
    dock_win = agent_dock.open({
      side = "left",
      focus = false,
      width = dock_w,
    })

    if vim.api.nvim_win_is_valid(agent_win) then
      vim.api.nvim_set_current_win(agent_win)
    end

    -- Right: launch/focus MAIN (or most recently running) CLI Agent in the main pane
    local ab = get_ab()
    local runnable = agent.runnable_profiles()
    if ab and #runnable > 0 then
      local snap = roles.snapshot()
      local target_prof = snap.main
      local running = agent.running_for(root)
      if #running > 0 and running[1].profile then
        target_prof = running[1].profile
      end
      local bufnr = ab.open(target_prof, { smods = {}, cwd = root, defer_insert = true })
      if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
        agent_win = vim.api.nvim_get_current_win()
        agent.mark_focused(bufnr)
        launched_agent = true
        agent_dock.refresh_all()
      end
    else
      vim.cmd("enew")
      agent_win = vim.api.nvim_get_current_win()
    end

    if launched_agent and vim.api.nvim_win_is_valid(agent_win) then
      vim.api.nvim_set_current_win(agent_win)
    elseif dock_win and vim.api.nvim_win_is_valid(dock_win) then
      vim.api.nvim_set_current_win(dock_win)
      pcall(vim.cmd, "stopinsert")
    end
  end)
  if ok and launched_agent and vim.api.nvim_win_is_valid(agent_win) and #vim.api.nvim_list_uis() > 0 then
    pcall(vim.cmd, "startinsert")
  end
  if not ok then
    vim.notify("aVim: failed to open Agent layout: " .. tostring(err), vim.log.levels.ERROR)
  end
end

---Mode 3: Workflow Layout
---  Left  : Workflow List (SDD / Audit / Wiki + Role Presets + Custom Workflow)
---  Right : Active Workflow's default orchestration layout (e.g. SDD = Agent Group + Live Docs)
---@param opts? { root?: string, workflow?: "sdd"|"audit"|"wiki" }
function M.open_workflow(opts)
  opts = opts or {}
  if not actions.mod_enabled("workflow") then
    vim.notify("aVim: workflow module is disabled", vim.log.levels.WARN)
    return
  end

  local snap = roles.snapshot()
  local wf_id = opts.workflow or snap.default_workflow or "sdd"
  if type(wf_id) ~= "string" or wf_id == "" then
    wf_id = "sdd"
  elseif wf_id ~= "sdd" and wf_id ~= "audit" and wf_id ~= "wiki" then
    local ok_ap, ap = pcall(require, "agent-powers")
    local valid_user = false
    if ok_ap and type(ap) == "table" and type(ap.workflows) == "function" then
      for _, wf in ipairs(ap.workflows()) do
        if wf.name == wf_id then
          valid_user = true
          break
        end
      end
    end
    if not valid_user then
      wf_id = "sdd"
    end
  end

  local ok_wf, wf_mod = pcall(require, "avim.workflow")
  if not (ok_wf and type(wf_mod) == "table" and type(wf_mod.open_workflow) == "function") then
    vim.notify("aVim: workflow module is unavailable", vim.log.levels.ERROR)
    return
  end

  local focus_insert_win = nil
  local ok, err = with_atomic_layout(function()
    local host_win, detected_root = prepare_mode_host("workflow")
    local root = opts.root or detected_root
    vim.api.nvim_set_current_win(host_win)

    -- Left FIRST: pin Workflow List before launching the Workflow Agent + Live Docs so every
    -- pane lands at its final geometry on the first painted frame with zero jump/resize stutter.
    local dock_w = math.min(32, math.max(26, math.floor(vim.o.columns * 0.22)))
    local dock_win = workflow_dock.open({
      side = "left",
      focus = false,
      width = dock_w,
    })

    if vim.api.nvim_win_is_valid(host_win) then
      vim.api.nvim_set_current_win(host_win)
    end

    local wf_buf = wf_mod.open_workflow(wf_id, {
      root = root,
      keep_workflow_dock = true,
      dedicated_tab = false,
      defer_insert = true,
    })
    local active_win = vim.api.nvim_get_current_win()

    -- Give the active Workflow Agent pane generous horizontal room when Live Docs is split beside it
    if wf_buf and vim.api.nvim_buf_is_valid(wf_buf) and vim.api.nvim_win_is_valid(active_win) then
      local right_wins = {}
      for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        if w ~= dock_win and vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
          right_wins[#right_wins + 1] = w
        end
      end
      if #right_wins >= 2 then
        local avail = math.max(60, vim.o.columns - dock_w - #right_wins)
        pcall(vim.api.nvim_win_set_width, active_win, math.floor(avail * 0.56))
      end
      workflow_dock.refresh_all()
      vim.api.nvim_set_current_win(active_win)
      focus_insert_win = active_win
    elseif dock_win and vim.api.nvim_win_is_valid(dock_win) then
      vim.api.nvim_set_current_win(dock_win)
      pcall(vim.cmd, "stopinsert")
    end
  end)
  if ok and focus_insert_win and vim.api.nvim_win_is_valid(focus_insert_win) and #vim.api.nvim_list_uis() > 0 then
    pcall(vim.cmd, "startinsert")
  end
  if not ok then
    vim.notify("aVim: failed to open Workflow layout: " .. tostring(err), vim.log.levels.ERROR)
  end
end

---Context-aware toggle for the active layout's left sidebar (`<leader>e` / `:AVimSidebar`):
---  - Agent layout    -> toggles left CLI Agent List
---  - Workflow layout -> toggles left Workflow List
---  - Coding / other  -> toggles left File Tree
---@return boolean opened
function M.toggle_sidebar()
  local cur_mode = vim.t[vim.api.nvim_get_current_tabpage()].avim_mode
  if cur_mode == "agent" then
    return agent_dock.toggle({ side = "left" })
  elseif cur_mode == "workflow" then
    return workflow_dock.toggle({ side = "left" })
  end
  if actions.mod_enabled("explorer") then
    local ok_exp, explorer = pcall(require, "avim.explorer")
    if ok_exp and type(explorer.toggle) == "function" then
      return explorer.toggle()
    end
  end
  vim.notify("aVim: explorer module is disabled", vim.log.levels.WARN)
  return false
end

function M.setup()
  if wired then
    return
  end
  wired = true

  vim.api.nvim_create_user_command("AVimCode", function() M.open_code() end, { desc = "Enter Code / Review mode layout" })
  vim.api.nvim_create_user_command("AVimAgentMode", function() M.open_agent() end, { desc = "Enter Agent mode layout" })
  vim.api.nvim_create_user_command("AVimWorkflowMode", function() M.open_workflow() end, { desc = "Enter Workflow mode layout" })
  vim.api.nvim_create_user_command("AVimModeExit", function() M.exit_layout() end, { desc = "Exit active mode layout and return to Dashboard" })
  vim.api.nvim_create_user_command("AVimSidebar", function() M.toggle_sidebar() end, { desc = "Toggle active layout left sidebar (Explorer / Agents / Workflows)" })

  -- Context-aware primary sidebar toggle (<leader>e, LazyVim-aligned)
  actions.map("n", "<leader>e", "<cmd>AVimSidebar<cr>", {
    group = "Project",
    desc = "Sidebar",
    label = "Toggle active layout sidebar (:AVimSidebar)",
    cmd = "AVimSidebar",
  })

  -- Preset mode layout submenu (<leader>l*)
  actions.map("n", "<leader>lc", "<cmd>AVimCode<cr>", {
    group = "Project",
    desc = "Coding",
    label = "Enter Coding layout (:AVimCode)",
    cmd = "AVimCode",
  })
  actions.map("n", "<leader>la", "<cmd>AVimAgentMode<cr>", {
    group = "Agent",
    desc = "Agent",
    label = "Enter Agent layout (:AVimAgentMode)",
    cmd = "AVimAgentMode",
  })
  actions.map("n", "<leader>lw", "<cmd>AVimWorkflowMode<cr>", {
    group = "Workflow",
    module = "workflow",
    desc = "Workflow",
    label = "Enter Workflow layout (:AVimWorkflowMode)",
    cmd = "AVimWorkflowMode",
  })
  actions.register({
    group = "Editor & System",
    key = ":AVimModeExit",
    desc = "Exit layout",
    label = "Exit active layout and return to Dashboard (:AVimModeExit)",
    cmd = "AVimModeExit",
  })
end

return M
