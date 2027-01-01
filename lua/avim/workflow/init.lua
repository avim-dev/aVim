-- Workflow-Native Workspace launcher for aVim (SDD, Fresh-Context Audit, Git-Backed Wiki).
-- All three workflows open in a dedicated clean tab when editing real files (or replace Dashboard
-- / an empty buffer in-place), each with its tailored native Neovim layout:
--   - SDD   : Left Agent Pane Group + Right Live Docs Preview Pane Group (spec.md / AGENTS.md / README.md)
--   - Audit : Full-width isolated (`fresh = true`) Agent Pane Group (Fast single-agent or Preset multi-role)
--   - Wiki  : Left File Tree + Right single Agent Buffer (Git history replaces log.md)

local board = require("avim.ui.board")
local pane_group = require("avim.ui.pane_group")
local platform = require("avim.core.platform")
local project = require("avim.core.project")
local roles = require("avim.agent.roles")

local M = {}

local function get_ap()
  local ok, ap = pcall(require, "agent-powers")
  if not ok or type(ap) ~= "table" or type(ap.launch) ~= "function" then
    vim.notify("aVim workflow: agent-powers.nvim is not loaded (run :checkhealth avim)", vim.log.levels.ERROR)
    return nil
  end
  return ap
end

local is_explorer_ft = board.is_explorer_ft
local is_sidebar_ft = board.is_sidebar_ft

local function refresh_chrome()
  local loong = package.loaded["loong"]
  if type(loong) == "table" and type(loong.refresh_chrome) == "function" then
    vim.schedule(loong.refresh_chrome)
  end
  local ag = package.loaded["avim.agent"]
  if type(ag) == "table" and type(ag.refresh_workflow_summary) == "function" then
    ag.refresh_workflow_summary()
  end
  vim.schedule(function()
    pcall(vim.cmd.redrawstatus)
  end)
end

---Prepare a clean workspace host window:
---  - If Dashboard is open in this tab, replace Dashboard in-place AND auto-hide transient sidebars.
---  - If currently inside a sidebar, focus a real content window so sidebars are never fractured.
---  - If already editing a real code file, open a clean dedicated tab (when `dedicated_tab` is true).
---@param opts? { dedicated_tab?: boolean, keep_tree?: boolean, keep_workflow_dock?: boolean }
---@return integer|nil target_win, boolean replaced_dashboard
local function prepare_workspace_win(opts)
  opts = opts or {}
  local dash_win = nil
  local content_win = nil
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
      local b = vim.api.nvim_win_get_buf(w)
      local ft = vim.api.nvim_buf_is_valid(b) and vim.bo[b].filetype or ""
      if ft == "avim-dashboard" then
        dash_win = w
        break
      elseif not is_sidebar_ft(ft) and not content_win then
        content_win = w
      end
    end
  end

  local dash = package.loaded["avim.ui.dashboard"]
  if dash_win and vim.api.nvim_win_is_valid(dash_win) then
    if type(dash) == "table" and type(dash.dismiss_cockpit) == "function" then
      local dismiss_only = nil
      if opts.keep_tree or opts.keep_workflow_dock then
        dismiss_only = { "dock", "spacers" }
        if not opts.keep_tree then dismiss_only[#dismiss_only + 1] = "tree" end
        if not opts.keep_workflow_dock then dismiss_only[#dismiss_only + 1] = "workflow_dock" end
      end
      dash.dismiss_cockpit({
        keep_win = dash_win,
        force_sidebars = true,
        only = dismiss_only,
      })
    end
    vim.api.nvim_set_current_win(dash_win)
    return dash_win, true
  end

  local cur_win = vim.api.nvim_get_current_win()
  local cur_buf = vim.api.nvim_win_get_buf(cur_win)
  local cur_ft = vim.api.nvim_buf_is_valid(cur_buf) and vim.bo[cur_buf].filetype or ""
  if is_sidebar_ft(cur_ft) and content_win and vim.api.nvim_win_is_valid(content_win) then
    vim.api.nvim_set_current_win(content_win)
    cur_win = content_win
    cur_buf = vim.api.nvim_win_get_buf(cur_win)
  elseif is_sidebar_ft(cur_ft) and opts.keep_workflow_dock then
    vim.cmd("rightbelow vertical split")
    cur_win = vim.api.nvim_get_current_win()
    cur_buf = vim.api.nvim_win_get_buf(cur_win)
  end

  -- When switching workflows inside Workflow Mode (left Workflow List pinned), keep the left list
  -- and collapse all extra right-side content panes (including previous Live Docs / spec.md / Handoff Log)
  -- and detach stale PaneGroups so the newly chosen workflow gets its clean default layout.
  if opts.keep_workflow_dock then
    if not opts.keep_tree then
      local ok_exp, explorer = pcall(require, "avim.explorer")
      if ok_exp and type(explorer.close_in_tab) == "function" then
        pcall(explorer.close_in_tab, 0)
      end
    end
    -- Prefer keeping a non-docs window as the host pane when multiple right-side panes exist
    local cur_grp = pane_group.for_win(cur_win)
    if (cur_grp and cur_grp.kind == "docs") or vim.bo[cur_buf].filetype == "avim-docs-waiting" then
      for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        if w ~= cur_win and vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
          local b = vim.api.nvim_win_get_buf(w)
          local ft = vim.api.nvim_buf_is_valid(b) and vim.bo[b].filetype or ""
          local wg = pane_group.for_win(w)
          if not is_sidebar_ft(ft) and ft ~= "avim-docs-waiting" and not (wg and wg.kind == "docs") then
            cur_win = w
            cur_buf = b
            break
          end
        end
      end
    end
    for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
        local b = vim.api.nvim_win_get_buf(w)
        local ft = vim.api.nvim_buf_is_valid(b) and vim.bo[b].filetype or ""
        if ft ~= "avim-workflow-dock" and not (opts.keep_tree and is_explorer_ft(ft)) then
          pane_group.detach(w)
          if w ~= cur_win and #vim.api.nvim_tabpage_list_wins(0) > 1 then
            pcall(vim.api.nvim_win_close, w, true)
          end
        end
      end
    end
    if vim.api.nvim_win_is_valid(cur_win) then
      vim.api.nvim_set_current_win(cur_win)
      return cur_win, false
    end
  end

  -- Hide any open transient sidebars when entering a workflow so it owns the full tab cleanly
  if not opts.keep_tree and not opts.keep_workflow_dock and type(dash) == "table" and type(dash.dismiss_cockpit) == "function" then
    dash.dismiss_cockpit({ keep_win = cur_win, force_sidebars = true })
  end

  if opts.dedicated_tab then
    local is_empty = vim.bo[cur_buf].buftype == ""
      and not vim.bo[cur_buf].modified
      and vim.api.nvim_buf_get_name(cur_buf) == ""
    if is_empty then
      local lines = vim.api.nvim_buf_get_lines(cur_buf, 0, 2, false)
      is_empty = #lines <= 1 and (lines[1] == nil or lines[1] == "")
    end
    if is_empty then
      return cur_win, false
    end
    vim.cmd("tabnew")
    return vim.api.nvim_get_current_win(), false
  end

  return nil, false
end

local function has_workflow_dock_in_tab()
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
      local b = vim.api.nvim_win_get_buf(w)
      if vim.api.nvim_buf_is_valid(b) and vim.bo[b].filetype == "avim-workflow-dock" then
        return true
      end
    end
  end
  return false
end

local function lookup_workflow_def(name)
  local ok_ap, ap = pcall(require, "agent-powers")
  if ok_ap and type(ap) == "table" and type(ap.workflows) == "function" then
    for _, wf in ipairs(ap.workflows()) do
      if wf.name == name then
        return wf
      end
    end
  end
  return nil
end

local function find_displayed_workflow_win(workflow, root, mode, role, current_tab_only)
  local ok_ab, ab = pcall(require, "agent-buffer")
  if not (ok_ab and type(ab) == "table" and type(ab.list) == "function") then
    return nil, nil
  end
  local def = lookup_workflow_def(workflow)
  local want_role = role or (def and def.role) or "main"
  local want_mode = (def and def.supports_mode == false and not def.supports_policy) and "simple" or mode
  local want_key = platform.path_key(root)
  local live_set = {}
  for _, item in ipairs(ab.list()) do
    if item.status == "running" and item.bufnr and vim.api.nvim_buf_is_valid(item.bufnr) then
      local same_wf = vim.b[item.bufnr].avim_workflow == workflow
      local same_root = type(item.cwd) == "string" and platform.path_key(item.cwd) == want_key
      local same_mode = vim.b[item.bufnr].avim_workflow_mode == want_mode
      local same_role = vim.b[item.bufnr].avim_agent_role == want_role
      if same_wf and same_root and same_mode and same_role then
        live_set[item.bufnr] = true
      end
    end
  end
  local wins = current_tab_only and vim.api.nvim_tabpage_list_wins(0) or vim.api.nvim_list_wins()
  for _, w in ipairs(wins) do
    if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
      local b = vim.api.nvim_win_get_buf(w)
      if live_set[b] then
        return w, b
      end
    end
  end
  return nil, nil
end

---Shared workspace launcher for built-in and declarative User Workflows.
---@param workflow string
---@param cfg { root?: string, mode?: "preset"|"simple", role?: string, supports_mode?: boolean, args?: string, fresh?: boolean, dedicated_tab?: boolean, keep_tree?: boolean, keep_workflow_dock?: boolean, attach_group?: boolean, group_label?: fun(plan: table|nil): string, group_title?: fun(mode: string): string, after_open?: fun(agent_win: integer, root: string): any, notice: fun(plan: table|nil, mode: string): string }
---@return integer|nil bufnr, table|nil agent_grp, any extra
local function open_skill_workspace(workflow, cfg)
  local ap = get_ap()
  if not ap then
    return nil, nil, nil
  end
  local snap = roles.snapshot()
  local root = platform.normalize(cfg.root or project.root())
  local is_latchkey = workflow == "latchkey"
  local supports_mode = cfg.supports_mode ~= false and workflow ~= "wiki" and not is_latchkey
  local mode = is_latchkey
      and ((cfg.policy == "auto" or cfg.policy == "allow_all" or cfg.policy == "conservative") and cfg.policy or (snap.latchkey and snap.latchkey.policy) or "auto")
    or (supports_mode and ((cfg.mode == "simple" or cfg.mode == "preset") and cfg.mode or snap.mode) or "simple")

  local keep_wf_dock = cfg.keep_workflow_dock == true or has_workflow_dock_in_tab()
  local dedicated_tab = keep_wf_dock and false or (cfg.dedicated_tab ~= false)

  -- Reuse an already-displayed workflow workspace window instead of opening an empty tab
  local existing_win = nil
  if cfg.fresh ~= true then
    existing_win = find_displayed_workflow_win(workflow, root, mode, cfg.role, keep_wf_dock)
  end

  local host_win = existing_win or prepare_workspace_win({
    dedicated_tab = dedicated_tab,
    keep_tree = (not keep_wf_dock) and cfg.keep_tree == true,
    keep_workflow_dock = keep_wf_dock,
  })
  local bufnr, err, plan = ap.launch(workflow, {
    root = root,
    mode = supports_mode and mode or nil,
    policy = is_latchkey and mode or nil,
    latchkey = is_latchkey and snap.latchkey or nil,
    profile = snap.profile,
    roles = snap.roles,
    args = cfg.args,
    fresh = cfg.fresh == true,
    submit = false,
    defer_insert = cfg.defer_insert == true,
    win = host_win,
  })
  if err or not (bufnr and vim.api.nvim_buf_is_valid(bufnr)) then
    return nil, nil, nil
  end

  local agent_win = vim.api.nvim_get_current_win()

  local agent_grp = nil
  if cfg.attach_group then
    agent_grp = pane_group.attach_agent_group(agent_win, bufnr, {
      root = root,
      label = cfg.group_label(plan),
      title = cfg.group_title(mode),
      companion_bufs = (plan and type(plan.watcher_bufnr) == "number") and { plan.watcher_bufnr } or nil,
    })
  end

  local extra = nil
  if type(cfg.after_open) == "function" and not existing_win then
    extra = cfg.after_open(agent_win, root, plan)
  end

  if vim.api.nvim_win_is_valid(agent_win) then
    vim.api.nvim_set_current_win(agent_win)
    if not cfg.defer_insert and #vim.api.nvim_list_uis() > 0 then
      pcall(vim.cmd, "startinsert")
    end
  end

  refresh_chrome()
  local notice_msg = type(cfg.notice) == "function" and cfg.notice(plan, mode) or nil
  if type(notice_msg) == "string" and notice_msg ~= "" then
    if #vim.api.nvim_list_uis() > 0 then
      vim.schedule(function()
        vim.notify(notice_msg, vim.log.levels.INFO)
      end)
    else
      vim.notify(notice_msg, vim.log.levels.INFO)
    end
  end
  return bufnr, agent_grp, extra
end

---Open the unified Settings Center directly on the Agents & Roles tab (replaces standalone `<leader>pp`).
---@param opts? { workflow?: string }
function M.presets(opts)
  opts = opts or {}
  require("avim.ui.settings").open({ tab = "agents" })
end

---Open the SDD Workspace:
---  Left  = Agent Pane Group (Main + auto-tracked spawned helpers)
---  Right = Live Docs Preview Pane Group (spec.md / AGENTS.md / README.md via native autoread)
---@param opts? { root?: string, mode?: "preset"|"simple", args?: string }
---@return integer|nil agent_buf, table|nil agent_group, table|nil docs_group
function M.sdd(opts)
  opts = opts or {}
  return open_skill_workspace("sdd", {
    root = opts.root,
    mode = opts.mode,
    args = opts.args,
    dedicated_tab = opts.dedicated_tab ~= false,
    keep_workflow_dock = opts.keep_workflow_dock == true,
    defer_insert = opts.defer_insert == true,
    attach_group = true,
    group_label = function(plan)
      return "Main · " .. (plan and plan.cli or "agent")
    end,
    group_title = function(mode)
      return mode == "preset" and "SDD · Team" or "SDD · Fast"
    end,
    after_open = function(_, root)
      vim.cmd("botright vertical split")
      return pane_group.open_docs_group(vim.api.nvim_get_current_win(), root)
    end,
    notice = function(plan, mode)
      return ("aVim SDD (%s · %s) — type request & press Enter"):format(plan and plan.cli or "agent", mode)
    end,
  })
end

---Open the Audit Workspace:
---  Full-width isolated (`fresh = true`) Agent Pane Group (Fast single-agent or Preset multi-role).
---@param opts? { root?: string, mode?: "preset"|"simple", args?: string }
---@return integer|nil agent_buf, table|nil agent_group
function M.audit(opts)
  opts = opts or {}
  local bufnr, agent_grp = open_skill_workspace("audit", {
    root = opts.root,
    mode = opts.mode,
    args = opts.args,
    fresh = true,
    dedicated_tab = opts.dedicated_tab ~= false,
    keep_workflow_dock = opts.keep_workflow_dock == true,
    defer_insert = opts.defer_insert == true,
    attach_group = true,
    group_label = function(plan)
      return "Auditor · " .. (plan and plan.cli or "agent")
    end,
    group_title = function(mode)
      return mode == "preset" and "Audit · Team" or "Audit · Fast"
    end,
    notice = function(plan, mode)
      return ("aVim Audit (%s · %s · fresh) — type focus or press Enter"):format(plan and plan.cli or "agent", mode)
    end,
  })
  return bufnr, agent_grp
end

---Open the Latchkey Workspace:
---  Left  = Agent Pane Group (foreground Doer/main + auto-tracked background Watcher)
---  Right = Live Docs Preview Pane Group (state-isolated Handoff Log)
---@param opts? { root?: string, policy?: "auto"|"allow_all"|"conservative", args?: string }
---@return integer|nil agent_buf, table|nil agent_group, table|nil docs_group
function M.latchkey(opts)
  opts = opts or {}
  return open_skill_workspace("latchkey", {
    root = opts.root,
    policy = opts.policy,
    role = "doer",
    supports_mode = false,
    args = opts.args,
    dedicated_tab = opts.dedicated_tab ~= false,
    keep_workflow_dock = opts.keep_workflow_dock == true,
    defer_insert = opts.defer_insert == true,
    attach_group = true,
    group_label = function(plan)
      return "Doer · " .. (plan and plan.cli or "agent")
    end,
    group_title = function(policy)
      return "Latchkey · " .. tostring(policy or "auto")
    end,
    after_open = function(_, root, plan)
      if not (plan and type(plan.log_path) == "string" and plan.log_path ~= "") then
        return nil
      end
      vim.cmd("botright vertical split")
      return pane_group.open_docs_group(vim.api.nvim_get_current_win(), root, {
        { path = plan.log_path, label = "Handoff Log" },
      })
    end,
    notice = function(plan, policy)
      local doer = plan and plan.cli or "agent"
      local watcher = plan and plan.watcher or "helper"
      return ("aVim Latchkey (doer:%s · watcher:%s · %s) — confirm task & press Enter"):format(
        doer,
        watcher,
        tostring(policy or "auto")
      )
    end,
  })
end

---Deterministically scaffold a Git-backed Wiki vault (`raw/`, `wiki/`, `INDEX.md`, async `git init`)
---via `agent-powers.wiki_init()` and open the Wiki Workspace (Left File Tree + Right Agent).
---@param opts? { root?: string, open?: boolean, on_git_done?: fun(ok: boolean) }
---@return boolean ok, integer|nil agent_buf
function M.wiki_init(opts)
  opts = opts or {}
  local ap = get_ap()
  if not ap or type(ap.wiki_init) ~= "function" then
    return false, nil
  end
  local root = platform.normalize(opts.root or project.root())
  local ok = ap.wiki_init({
    root = root,
    on_git_done = opts.on_git_done,
  })
  if not ok then
    return false, nil
  end
  if opts.open == false then
    return true, nil
  end
  local bufnr = M.wiki_bot({
    root = root,
    keep_workflow_dock = opts.keep_workflow_dock == true,
    dedicated_tab = opts.dedicated_tab,
  })
  return true, bufnr
end

---Open the Wiki Workspace: Left File Tree (standalone) + Right single Agent Buffer prefilled with `/wiki `.
---Inside Workflow Mode (`keep_workflow_dock = true`), the left sidebar is already Workflows, so File Tree is not duplicated.
---@param opts? { root?: string, args?: string, keep_workflow_dock?: boolean, dedicated_tab?: boolean, defer_insert?: boolean }
---@return integer|nil agent_buf
function M.wiki_bot(opts)
  opts = opts or {}
  local keep_dock = opts.keep_workflow_dock == true or has_workflow_dock_in_tab()
  local bufnr = open_skill_workspace("wiki", {
    root = opts.root,
    args = opts.args,
    dedicated_tab = opts.dedicated_tab ~= false,
    keep_tree = not keep_dock,
    keep_workflow_dock = keep_dock,
    defer_insert = opts.defer_insert == true,
    attach_group = false,
    after_open = not keep_dock and function(_, root)
      if require("avim.core.actions").mod_enabled("explorer") then
        local ok_exp, explorer = pcall(require, "avim.explorer")
        if ok_exp and type(explorer.open_sidebar) == "function" then
          pcall(explorer.open_sidebar, { root = root, focus = false })
        end
      end
    end or nil,
    notice = function(plan)
      return ("aVim Wiki (%s) — ask a question or say 'sync'"):format(plan and plan.cli or "agent")
    end,
  })
  return bufnr
end

---Launch a guided `/workflow` authoring session to design and register a User Workflow.
---@param opts? { root?: string }
function M.create_custom(opts)
  opts = opts or {}
  local ap = get_ap()
  local snap = roles.snapshot()
  local cli = snap.main
  local invoke = (ap and type(ap.format_invoke) == "function")
      and ap.format_invoke("workflow", cli, nil, nil)
    or "/workflow "
  require("avim.agent").send_or_open(invoke, {
    profile = cli,
    root = opts.root or project.root(),
    submit = false,
    focus = true,
  })
end

---Open a declarative User Workflow using its declared layout (`agent` | `docs` | `tree`).
---@param def table
---@param opts? table
function M.open_user_workflow(def, opts)
  opts = opts or {}
  local keep_dock = opts.keep_workflow_dock == true
  local layout_kind = def.layout or "agent"
  local role_title = (def.role or "main"):gsub("^%l", string.upper)
  local after_open = nil
  if layout_kind == "docs" then
    after_open = function(_, root)
      vim.cmd("botright vertical split")
      return pane_group.open_docs_group(vim.api.nvim_get_current_win(), root, def.docs)
    end
  elseif layout_kind == "tree" and not keep_dock then
    after_open = function(_, root)
      if require("avim.core.actions").mod_enabled("explorer") then
        local ok_exp, explorer = pcall(require, "avim.explorer")
        if ok_exp and type(explorer.open_sidebar) == "function" then
          pcall(explorer.open_sidebar, { root = root, focus = false })
        end
      end
    end
  end
  return open_skill_workspace(def.name, {
    root = opts.root,
    mode = opts.mode,
    role = def.role,
    supports_mode = def.supports_mode == true,
    args = opts.args,
    fresh = def.fresh == true,
    dedicated_tab = opts.dedicated_tab ~= false,
    keep_tree = layout_kind == "tree" and not keep_dock,
    keep_workflow_dock = keep_dock,
    defer_insert = opts.defer_insert == true,
    attach_group = layout_kind ~= "tree",
    group_label = function(plan)
      return role_title .. " · " .. (plan and plan.cli or "agent")
    end,
    group_title = function(mode)
      if def.supports_mode then
        return def.label .. (mode == "preset" and " · Team" or " · Fast")
      end
      return def.label
    end,
    after_open = after_open,
    notice = function(plan, mode)
      local tag = def.supports_mode and (" · " .. mode) or ""
      return ("aVim %s (%s%s) — type request & press Enter"):format(def.label, plan and plan.cli or "agent", tag)
    end,
  })
end

---Unified dispatcher used by Composer Prepare, Workflow Dock, Quick Open, and direct API callers.
---@param workflow string
---@param opts? table
function M.open_workflow(workflow, opts)
  if workflow == "audit" then
    return M.audit(opts)
  elseif workflow == "latchkey" then
    return M.latchkey(opts)
  elseif workflow == "wiki" then
    return M.wiki_bot(opts)
  elseif workflow == "sdd" or workflow == nil then
    return M.sdd(opts)
  end
  local ap = get_ap()
  if ap and type(ap.workflows) == "function" then
    for _, wf in ipairs(ap.workflows()) do
      if wf.name == workflow then
        return M.open_user_workflow(wf, opts)
      end
    end
  end
  vim.notify("aVim workflow: unknown workflow '" .. tostring(workflow) .. "'", vim.log.levels.WARN)
  return nil
end

-- Backwards-compatible alias for callers invoking workflow.launch()
M.launch = M.open_workflow

function M.setup()
  local actions = require("avim.core.actions")
  local has_ap = function()
    return actions.plugin_available("agent-powers")
  end
  local function wmap(lhs, rhs, desc, label)
    actions.map("n", lhs, rhs, {
      group = "Workflow",
      module = "workflow",
      desc = desc,
      label = label or desc,
      cmd = rhs,
      when = has_ap,
    })
  end

  -- 3-key <leader>w{s,a,k,w}* Workflow submenus (zero Shift, zero prefix lag)
  wmap("<leader>wst", function() M.sdd({ mode = "preset" }) end, "Team", "SDD Team (Preset multi-Agent + Live Docs)")
  wmap("<leader>wss", function() M.sdd({ mode = "simple" }) end, "Solo", "SDD Solo (Fast single Agent + Live Docs)")
  wmap("<leader>wat", function() M.audit({ mode = "preset" }) end, "Team", "Audit Team (Preset multi-Agent)")
  wmap("<leader>was", function() M.audit({ mode = "simple" }) end, "Solo", "Audit Solo (Fast single Agent blind audit)")
  wmap("<leader>wka", function() M.latchkey({ policy = "auto" }) end, "Auto", "Latchkey Auto (Smart guard relay)")
  wmap("<leader>wky", function() M.latchkey({ policy = "allow_all" }) end, "Allow all", "Latchkey Allow all (Approve all prompts)")
  wmap("<leader>wks", function() M.latchkey({ policy = "conservative" }) end, "Safe", "Latchkey Safe (Read & test only)")
  wmap("<leader>wwc", function() M.wiki_bot() end, "Chat", "Wiki Chat (Tree + Agent Q&A / git-diff sync)")
  wmap("<leader>wwi", function() M.wiki_init() end, "Init", "Wiki Init (raw/ + wiki/ + INDEX.md + git init)")
end

return M
