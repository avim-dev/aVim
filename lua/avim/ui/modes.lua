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
local workflow_dock = require("avim.ui.workflow_dock")

local M = {}

local wired = false
local transitioning_depth = 0
-- Per-(root, mode) window-tree snapshots captured right before collapsing a mode tab,
-- so multi-pane Coding / Agent split trees restore verbatim when switching back or jumping via :AVimAgents.
local saved_mode_trees = {}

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

local function tree_key(root, mode)
  local norm = (type(root) == "string" and root ~= "") and platform.path_key(root) or ""
  return norm .. "::" .. tostring(mode or "")
end

local function is_ephemeral_leaf_ft(ft)
  return is_explorer_ft(ft)
    or ft == agent_dock.FILETYPE
    or ft == workflow_dock.FILETYPE
    or ft == "avim-dashboard"
    or ft == "avim-mode-placeholder"
    or ft == "avim-docs-waiting"
end

local function capture_node(wl)
  if type(wl) ~= "table" then
    return nil
  end
  local kind, payload = wl[1], wl[2]
  if kind == "leaf" then
    local win = payload
    if type(win) ~= "number" or not vim.api.nvim_win_is_valid(win) then
      return nil
    end
    if vim.api.nvim_win_get_config(win).relative ~= "" then
      return nil
    end
    local buf = vim.api.nvim_win_get_buf(win)
    if not vim.api.nvim_buf_is_valid(buf) then
      return nil
    end
    local ft = vim.bo[buf].filetype
    if is_ephemeral_leaf_ft(ft) then
      return nil
    end
    local pg = package.loaded["avim.ui.pane_group"]
    local pg_grp = (type(pg) == "table" and type(pg.for_win) == "function") and pg.for_win(win) or nil
    local pg_members = nil
    if pg_grp and pg_grp.kind == "agent" and pg_grp.auto_adopt == false and type(pg_grp.members) == "table" and #pg_grp.members > 1 then
      pg_members = {}
      for _, m in ipairs(pg_grp.members) do
        if type(m.buf) == "number" and vim.api.nvim_buf_is_valid(m.buf) then
          pg_members[#pg_members + 1] = { buf = m.buf, label = m.label }
        end
      end
    end
    return {
      type = "leaf",
      buf = buf,
      was_agent = agent.is_agent_buf(buf),
      pg_members = pg_members,
      width = vim.api.nvim_win_get_width(win),
      height = vim.api.nvim_win_get_height(win),
    }
  elseif kind == "row" or kind == "col" then
    local children = {}
    for _, child in ipairs(type(payload) == "table" and payload or {}) do
      local c = capture_node(child)
      if c then
        children[#children + 1] = c
      end
    end
    if #children == 0 then
      return nil
    end
    if #children == 1 then
      return children[1]
    end
    return { type = kind, children = children }
  end
  return nil
end

local function snapshot_tab_mode_tree(tab)
  if not (tab and vim.api.nvim_tabpage_is_valid(tab)) then
    return
  end
  local mode = vim.t[tab].avim_mode
  if mode ~= "code" and mode ~= "agent" and mode ~= "workflow" then
    return
  end
  local root = vim.t[tab].avim_mode_root or project.workspace_root() or project.root()
  local ok_wl, wl = pcall(vim.fn.winlayout, vim.api.nvim_tabpage_get_number(tab))
  if not ok_wl or type(wl) ~= "table" then
    return
  end
  local tree = capture_node(wl)
  if tree then
    saved_mode_trees[tree_key(root, mode)] = tree
  end
end

local function prune_tree(node, target_buf)
  if type(node) ~= "table" then
    return nil
  end
  if node.type == "leaf" then
    local kept_pg = nil
    if type(node.pg_members) == "table" and #node.pg_members > 0 then
      kept_pg = {}
      for _, m in ipairs(node.pg_members) do
        if type(m.buf) == "number" and vim.api.nvim_buf_is_valid(m.buf) then
          local st = agent.status(m.buf)
          if m.buf == target_buf or (st and st.status == "running") then
            kept_pg[#kept_pg + 1] = { buf = m.buf, label = m.label }
          end
        end
      end
      if #kept_pg == 0 then
        kept_pg = nil
      end
    end
    local b = node.buf
    local b_alive = type(b) == "number" and vim.api.nvim_buf_is_valid(b)
    if b_alive and node.was_agent and b ~= target_buf then
      local st = agent.status(b)
      if not st or st.status ~= "running" then
        b_alive = false
      end
    end
    if not b_alive then
      if kept_pg and #kept_pg > 0 then
        b = kept_pg[1].buf
      else
        return nil
      end
    end
    return {
      type = "leaf",
      buf = b,
      was_agent = node.was_agent,
      pg_members = (kept_pg and #kept_pg > 1) and kept_pg or nil,
      width = node.width,
      height = node.height,
    }
  end
  local children = {}
  for _, child in ipairs(node.children or {}) do
    local p = prune_tree(child, target_buf)
    if p then
      children[#children + 1] = p
    end
  end
  if #children == 0 then
    return nil
  end
  if #children == 1 then
    return children[1]
  end
  return { type = node.type, children = children }
end

local function tree_contains(node, buf)
  if type(node) ~= "table" or type(buf) ~= "number" then
    return false
  end
  if node.type == "leaf" then
    if node.buf == buf then
      return true
    end
    for _, m in ipairs(node.pg_members or {}) do
      if m.buf == buf then
        return true
      end
    end
    return false
  end
  for _, child in ipairs(node.children or {}) do
    if tree_contains(child, buf) then
      return true
    end
  end
  return false
end

local function tree_has_code_buf(node)
  if type(node) ~= "table" then
    return false
  end
  if node.type == "leaf" then
    return not node.was_agent and vim.api.nvim_buf_is_valid(node.buf) and vim.bo[node.buf].buftype == ""
  end
  for _, child in ipairs(node.children or {}) do
    if tree_has_code_buf(child) then
      return true
    end
  end
  return false
end

local function replay_tree(win, node, buf_to_win, root)
  if type(node) ~= "table" or not vim.api.nvim_win_is_valid(win) then
    return
  end
  if node.type == "leaf" then
    if vim.api.nvim_buf_is_valid(node.buf) then
      vim.api.nvim_win_set_buf(win, node.buf)
      if not node.was_agent and vim.bo[node.buf].buftype == "" then
        apply_editor_wo(win)
      end
      buf_to_win[node.buf] = win
      if type(node.pg_members) == "table" and #node.pg_members > 1 then
        local pg = require("avim.ui.pane_group")
        local grp = nil
        for i, m in ipairs(node.pg_members) do
          if vim.api.nvim_buf_is_valid(m.buf) then
            if i == 1 then
              vim.api.nvim_win_set_buf(win, m.buf)
            elseif grp then
              grp._restoring = true
            end
            grp = pg.attach_agent_group(win, m.buf, {
              root = root,
              label = m.label,
              title = "Chat",
              auto_adopt = false,
            })
            buf_to_win[m.buf] = win
          end
        end
        if grp then
          for i, m in ipairs(grp.members or {}) do
            if m.buf == node.buf then
              grp.active = i
              break
            end
          end
          grp._restoring = nil
        end
        vim.api.nvim_win_set_buf(win, node.buf)
        pcall(vim.cmd, "redrawstatus")
      end
    end
    return
  end
  local children = node.children or {}
  if #children == 0 then
    return
  end
  local child_wins = { win }
  local split_cmd = node.type == "row" and "rightbelow vsplit" or "rightbelow split"
  for i = 2, #children do
    if vim.api.nvim_win_is_valid(child_wins[i - 1]) then
      vim.api.nvim_set_current_win(child_wins[i - 1])
      vim.cmd(split_cmd)
      child_wins[i] = vim.api.nvim_get_current_win()
    end
  end
  for i, child in ipairs(children) do
    if child_wins[i] and vim.api.nvim_win_is_valid(child_wins[i]) then
      replay_tree(child_wins[i], child, buf_to_win, root)
    end
  end
end

---Collapse all windows in `tab` down to a single clean host window without killing background Agents
---or discarding user file buffers (they stay alive in the buffer list).
---@param tab integer
---@return integer host_win
local function collapse_tab_to_single_win(tab)
  snapshot_tab_mode_tree(tab)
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
    pcall(vim.api.nvim_set_option_value, "winfixbuf", false, { scope = "local", win = host_win })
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

local function make_placeholder_buf(kind)
  local buf = board.create_scratch("avim-mode-placeholder")
  local ns = vim.api.nvim_create_namespace("avim_mode_ph_" .. buf)
  local is_wf = kind == "workflow"
  vim.b[buf].avim_placeholder_title = is_wf and "Workflows" or "Agents"
  local title = is_wf and "Select a Workflow on the left" or "Select a CLI Agent on the left"
  local hint = is_wf
      and "1-5 / ↵ launch  ·  p Role Settings  ·  c New Workflow"
    or "1-9 / ↵ launch  ·  n new instance  ·  d set Main  ·  m assign Role"
  local lines = {
    "",
    "",
    "   " .. title,
    "",
    "   " .. hint,
  }
  local spans = {
    [3] = { { hl = "AVimTitle", start_col = 3, end_col = #lines[3] } },
    [5] = { { hl = "AVimMuted", start_col = 3, end_col = #lines[5] } },
  }
  board.render(buf, ns, lines, spans)
  return buf
end

local function apply_placeholder_wo(win)
  if win and vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_set_option_value, "number", false, { scope = "local", win = win })
    pcall(vim.api.nvim_set_option_value, "relativenumber", false, { scope = "local", win = win })
    pcall(vim.api.nvim_set_option_value, "signcolumn", "no", { scope = "local", win = win })
    pcall(vim.api.nvim_set_option_value, "cursorline", false, { scope = "local", win = win })
  end
end

---Mode 1: Coding Layout
---  Left  : File Tree (snacks.explorer)
---  Right : Edit Buffer (existing project file, spec.md/README.md, or clean buffer)
---  Optional `opts.agent_buf`: mounts a running Agent cleanly in a split beside the file (honoring `opts.split_dir`).
---@param opts? { root?: string, code_buf?: integer, agent_buf?: integer, split_dir?: "vertical"|"horizontal" }
function M.open_code(opts)
  opts = opts or {}
  local focus_agent = type(opts.agent_buf) == "number" and vim.api.nvim_buf_is_valid(opts.agent_buf)
  local split_cmd = opts.split_dir == "horizontal" and "belowright sbuffer " or "botright vertical sbuffer "
  local ok, err = with_atomic_layout(function()
    local tab = vim.api.nvim_get_current_tabpage()
    local root = opts.root or project.workspace_root() or project.root()

    local function mount_agent_split(base_win)
      if not focus_agent then
        return
      end
      -- Focus existing window if this agent buffer is already visible in this tab
      for _, w in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
        if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_buf(w) == opts.agent_buf then
          vim.api.nvim_set_current_win(w)
          agent.mark_focused(opts.agent_buf)
          return
        end
      end
      if base_win and vim.api.nvim_win_is_valid(base_win) then
        vim.api.nvim_set_current_win(base_win)
      end
      vim.cmd(split_cmd .. opts.agent_buf)
      agent.mark_focused(opts.agent_buf)
    end

    -- Already in Coding layout for this project: idempotently ensure File Tree is open
    -- and focus the active editing window (or paired Agent split) without tearing down buffers.
    if vim.t[tab].avim_mode == "code" then
      local keep_win = find_active_code_win(tab, root)
      if keep_win then
        vim.api.nvim_set_current_win(keep_win)
        if type(opts.code_buf) == "number" and vim.api.nvim_buf_is_valid(opts.code_buf) and vim.bo[opts.code_buf].buftype == "" then
          vim.api.nvim_win_set_buf(keep_win, opts.code_buf)
        end
        if actions.mod_enabled("explorer") then
          local ok_exp, explorer = pcall(require, "avim.explorer")
          if ok_exp and type(explorer.open_sidebar) == "function" then
            explorer.open_sidebar({ root = root, focus = false, defer_git = true })
          end
        end
        if vim.api.nvim_win_is_valid(keep_win) then
          apply_editor_wo(keep_win)
          vim.api.nvim_set_current_win(keep_win)
          if focus_agent then
            mount_agent_split(keep_win)
          else
            pcall(vim.cmd, "stopinsert")
          end
        end
        return
      end
    end

    local host_win, detected_root = prepare_mode_host("code")
    tab = vim.api.nvim_get_current_tabpage()
    root = opts.root or detected_root
    vim.t[tab].avim_mode_root = root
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

    -- Right: replay saved Coding split tree when it still holds valid panes (preserving multi-agent splits
    -- like [Explorer | File | (pi / claude)]), otherwise load preferred code_buf / project file / blank buffer.
    local saved_tree = prune_tree(saved_mode_trees[tree_key(root, "code")], opts.agent_buf)
    local use_saved_tree = saved_tree ~= nil
      and (
        (focus_agent and tree_contains(saved_tree, opts.agent_buf))
        or (tree_has_code_buf(saved_tree) and (type(opts.code_buf) ~= "number" or tree_contains(saved_tree, opts.code_buf)))
      )

    if use_saved_tree then
      local buf_to_win = {}
      replay_tree(edit_win, saved_tree, buf_to_win, root)
      if focus_agent then
        if buf_to_win[opts.agent_buf] and vim.api.nvim_win_is_valid(buf_to_win[opts.agent_buf]) then
          vim.api.nvim_set_current_win(buf_to_win[opts.agent_buf])
          agent.mark_focused(opts.agent_buf)
        else
          local code_w = find_active_code_win(tab, root) or edit_win
          mount_agent_split(code_w)
        end
      else
        local code_w = (type(opts.code_buf) == "number" and buf_to_win[opts.code_buf])
          or find_active_code_win(tab, root)
          or edit_win
        if code_w and vim.api.nvim_win_is_valid(code_w) then
          vim.api.nvim_set_current_win(code_w)
        end
        pcall(vim.cmd, "stopinsert")
      end
      return
    end

    local existing_buf = (type(opts.code_buf) == "number" and vim.api.nvim_buf_is_valid(opts.code_buf) and vim.bo[opts.code_buf].buftype == "")
        and opts.code_buf
      or find_existing_edit_buf(root)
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

    if vim.api.nvim_win_is_valid(edit_win) then
      apply_editor_wo(edit_win)
      vim.api.nvim_set_current_win(edit_win)
      if focus_agent then
        mount_agent_split(edit_win)
      else
        pcall(vim.cmd, "stopinsert")
      end
    end
  end)
  if ok and focus_agent and #vim.api.nvim_list_uis() > 0 then
    pcall(vim.cmd, "startinsert")
  end
  if not ok then
    vim.notify("aVim: failed to open Coding layout: " .. tostring(err), vim.log.levels.ERROR)
  end
end

---Mode 2: Agent Layout
---  Left  : Agent List (installed CLIs + custom CLI import + role assignment via d/m)
---  Right : Live Agent Terminal Buffer (restores existing Agent-mode session, or calm landing canvas — never auto-spawns)
---@param opts? { root?: string, bufnr?: integer, profile?: string, peer_buf?: integer, split_dir?: "vertical"|"horizontal" }
function M.open_agent(opts)
  opts = opts or {}
  local agent_win = nil
  local dock_win = nil
  local launched_agent = false

  local ok, err = with_atomic_layout(function()
    local host_win, detected_root = prepare_mode_host("agent")
    local root = opts.root or detected_root
    vim.t[vim.api.nvim_get_current_tabpage()].avim_mode_root = root
    agent_win = host_win
    vim.api.nvim_set_current_win(agent_win)

    -- Left FIRST: pin Agent List before mounting the right pane so geometry settles cleanly on frame 1.
    local dock_w = math.min(34, math.max(28, math.floor(vim.o.columns * 0.24)))
    dock_win = agent_dock.open({
      side = "left",
      focus = false,
      width = dock_w,
    })

    if vim.api.nvim_win_is_valid(agent_win) then
      vim.api.nvim_set_current_win(agent_win)
    end

    local function mount_buf_with_optional_peer(target_buf)
      local saved_agent_tree = prune_tree(saved_mode_trees[tree_key(root, "agent")], target_buf)
      if saved_agent_tree and tree_contains(saved_agent_tree, target_buf) then
        local buf_to_win = {}
        replay_tree(agent_win, saved_agent_tree, buf_to_win, root)
        if buf_to_win[target_buf] and vim.api.nvim_win_is_valid(buf_to_win[target_buf]) then
          agent_win = buf_to_win[target_buf]
          vim.api.nvim_set_current_win(agent_win)
          local pg = package.loaded["avim.ui.pane_group"]
          local hit = (type(pg) == "table" and type(pg.find_buf) == "function") and pg.find_buf(target_buf) or nil
          if hit and hit.win == agent_win and type(pg.select) == "function" then
            pg.select(hit.group_id, hit.member_idx)
          else
            vim.api.nvim_win_set_buf(agent_win, target_buf)
          end
        end
      else
        local peer = opts.peer_buf
        local has_peer = type(peer) == "number"
          and peer ~= target_buf
          and vim.api.nvim_buf_is_valid(peer)
          and agent.is_agent_buf(peer)
          and (opts.split_dir == "vertical" or opts.split_dir == "horizontal")
        if has_peer then
          vim.api.nvim_win_set_buf(agent_win, peer)
          local cmd = opts.split_dir == "horizontal" and "belowright sbuffer " or "botright vertical sbuffer "
          vim.cmd(cmd .. target_buf)
          agent_win = vim.api.nvim_get_current_win()
        else
          vim.api.nvim_win_set_buf(agent_win, target_buf)
        end
      end
      agent.mark_focused(target_buf)
      if not vim.b[target_buf].avim_workflow and not vim.b[target_buf].avim_origin_mode then
        vim.b[target_buf].avim_origin_mode = "agent"
      end
      launched_agent = true
      agent_dock.refresh_all()
    end

    if type(opts.bufnr) == "number" and vim.api.nvim_buf_is_valid(opts.bufnr) then
      mount_buf_with_optional_peer(opts.bufnr)
    elseif type(opts.profile) == "string" and opts.profile ~= "" then
      local bufnr = agent.open_for_mode(opts.profile, {
        mode = "agent",
        smods = {},
        cwd = root,
        defer_insert = true,
      })
      if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
        agent_win = vim.api.nvim_get_current_win()
        launched_agent = true
        agent_dock.refresh_all()
      end
    else
      -- Bare `<leader>la`: restore an already-running Agent-mode session if present, else show calm placeholder
      local existing_buf = nil
      for _, item in ipairs(agent.running_for(root)) do
        if not vim.b[item.bufnr].avim_workflow and vim.b[item.bufnr].avim_origin_mode == "agent" then
          existing_buf = item.bufnr
          break
        end
      end
      if existing_buf and vim.api.nvim_buf_is_valid(existing_buf) then
        mount_buf_with_optional_peer(existing_buf)
      else
        local ph = make_placeholder_buf("agent")
        vim.api.nvim_win_set_buf(agent_win, ph)
        apply_placeholder_wo(agent_win)
      end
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
---  Right : Active Workflow's orchestration layout (restores running workflow, or calm landing canvas — never auto-spawns)
---@param opts? { root?: string, workflow?: string, mode?: string, reuse_bufnr?: integer }
function M.open_workflow(opts)
  opts = opts or {}
  if not actions.mod_enabled("workflow") then
    vim.notify("aVim: workflow module is disabled", vim.log.levels.WARN)
    return
  end

  local ok_wf, wf_mod = pcall(require, "avim.workflow")
  if not (ok_wf and type(wf_mod) == "table" and type(wf_mod.open_workflow) == "function") then
    vim.notify("aVim: workflow module is unavailable", vim.log.levels.ERROR)
    return
  end

  local explicit_wf = type(opts.workflow) == "string" and opts.workflow ~= "" and opts.workflow or nil
  local explicit_reuse = type(opts.reuse_bufnr) == "number" and vim.api.nvim_buf_is_valid(opts.reuse_bufnr) and opts.reuse_bufnr or nil
  if explicit_wf then
    local ok_ap, ap = pcall(require, "agent-powers")
    if ok_ap and type(ap) == "table" and type(ap.workflows) == "function" then
      local valid = false
      for _, wf in ipairs(ap.workflows()) do
        if wf.name == explicit_wf then
          valid = true
          break
        end
      end
      if not valid then
        explicit_wf = "sdd"
      end
    end
  end

  local focus_insert_win = nil
  local ok, err = with_atomic_layout(function()
    local host_win, detected_root = prepare_mode_host("workflow")
    local root = opts.root or detected_root
    vim.t[vim.api.nvim_get_current_tabpage()].avim_mode_root = root
    vim.api.nvim_set_current_win(host_win)

    -- Left FIRST: pin Workflow List so every pane lands at its final geometry on frame 1.
    local dock_w = math.min(32, math.max(26, math.floor(vim.o.columns * 0.22)))
    local dock_win = workflow_dock.open({
      side = "left",
      focus = false,
      width = dock_w,
    })

    if vim.api.nvim_win_is_valid(host_win) then
      vim.api.nvim_set_current_win(host_win)
    end

    local focus_buf = (type(opts.focus_bufnr) == "number" and vim.api.nvim_buf_is_valid(opts.focus_bufnr)) and opts.focus_bufnr or nil
    local wf_id = explicit_wf
    local reuse_buf = explicit_reuse
    local wf_mode = opts.mode

    -- Bare `<leader>lw` (or jumping to an ad-hoc split opened inside a Workflow): locate an existing live workflow
    -- session first so native Agent + Live Docs PaneGroups are restored cleanly without ever auto-spawning.
    if not reuse_buf and (focus_buf or not wf_id) then
      for _, item in ipairs(agent.running_for(root)) do
        local b = item.bufnr
        local b_wf = b and vim.api.nvim_buf_is_valid(b) and vim.b[b].avim_workflow or nil
        if type(b_wf) == "string" and b_wf ~= "" and (not wf_id or b_wf == wf_id) then
          wf_id = b_wf
          reuse_buf = b
          wf_mode = wf_mode or vim.b[b].avim_workflow_mode
          break
        end
      end
    elseif not wf_id and reuse_buf then
      wf_id = vim.b[reuse_buf].avim_workflow or "sdd"
    end

    -- Jumping to an ad-hoc split when its parent workflow is no longer running: replay saved split tree or focus directly
    -- (never auto-spawn a fresh workflow session as a side effect of jumping to an existing agent).
    if focus_buf and not reuse_buf then
      local saved_wf_tree = prune_tree(saved_mode_trees[tree_key(root, "workflow")], focus_buf)
      if saved_wf_tree and tree_contains(saved_wf_tree, focus_buf) then
        local buf_to_win = {}
        replay_tree(host_win, saved_wf_tree, buf_to_win, root)
        workflow_dock.refresh_all()
        if buf_to_win[focus_buf] and vim.api.nvim_win_is_valid(buf_to_win[focus_buf]) then
          vim.api.nvim_set_current_win(buf_to_win[focus_buf])
          agent.mark_focused(focus_buf)
          focus_insert_win = buf_to_win[focus_buf]
        end
        return
      end
      vim.api.nvim_win_set_buf(host_win, focus_buf)
      agent.mark_focused(focus_buf)
      workflow_dock.refresh_all()
      vim.api.nvim_set_current_win(host_win)
      focus_insert_win = host_win
      return
    end

    if not wf_id then
      local ph = make_placeholder_buf("workflow")
      vim.api.nvim_win_set_buf(host_win, ph)
      apply_placeholder_wo(host_win)
      workflow_dock.refresh_all()
      if dock_win and vim.api.nvim_win_is_valid(dock_win) then
        vim.api.nvim_set_current_win(dock_win)
        pcall(vim.cmd, "stopinsert")
      end
      return
    end

    local wf_buf = wf_mod.open_workflow(wf_id, {
      root = root,
      mode = wf_mode,
      reuse_bufnr = reuse_buf,
      keep_workflow_dock = true,
      dedicated_tab = false,
      defer_insert = true,
    })
    local active_win = vim.api.nvim_get_current_win()
    if focus_buf and vim.api.nvim_buf_is_valid(focus_buf) and focus_buf ~= wf_buf then
      local pg = require("avim.ui.pane_group")
      local hit = pg.find_buf(focus_buf)
      if hit and hit.win and vim.api.nvim_win_is_valid(hit.win) then
        pg.select(hit.group_id, hit.member_idx)
        active_win = hit.win
        vim.api.nvim_set_current_win(active_win)
        agent.mark_focused(focus_buf)
      else
        local split_cmd = opts.split_dir == "horizontal" and "belowright sbuffer " or "botright vertical sbuffer "
        vim.cmd(split_cmd .. focus_buf)
        active_win = vim.api.nvim_get_current_win()
        agent.mark_focused(focus_buf)
        workflow_dock.refresh_all()
        focus_insert_win = active_win
        return
      end
    end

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
