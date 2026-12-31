-- Workflow-Native Workspace launcher for aVim (SDD, Fresh-Context Audit, Git-Backed Wiki).
-- All three workflows open in a dedicated clean tab when editing real files (or replace Dashboard
-- / an empty buffer in-place), each with its tailored native Neovim layout:
--   - SDD   : Left Agent Pane Group + Right Live Docs Preview Pane Group (spec.md / AGENTS.md / README.md)
--   - Audit : Full-width isolated (`fresh = true`) Agent Pane Group (Fast single-agent or Preset multi-role)
--   - Wiki  : Left File Tree + Right single Agent Buffer (Git history replaces log.md)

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

local function is_explorer_ft(ft)
  return ft == "snacks_picker_list" or ft == "snacks_picker_input" or ft == "snacks_layout_box" or ft == "NvimTree" or ft == "neo-tree"
end

local function is_sidebar_ft(ft)
  return is_explorer_ft(ft) or ft == "avim-agent-dock" or ft == "avim-workflow-dock" or ft == "avim-spacer"
end

local function apply_terminal_wo(win)
  if win and vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_set_option_value, "number", false, { scope = "local", win = win })
    pcall(vim.api.nvim_set_option_value, "relativenumber", false, { scope = "local", win = win })
    pcall(vim.api.nvim_set_option_value, "signcolumn", "no", { scope = "local", win = win })
    pcall(vim.api.nvim_set_option_value, "cursorline", false, { scope = "local", win = win })
    pcall(vim.api.nvim_set_option_value, "wrap", false, { scope = "local", win = win })
  end
end

local function refresh_chrome()
  local cf = package.loaded["loong.card_frame"]
  if type(cf) == "table" and type(cf.update) == "function" then
    vim.schedule(cf.update)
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
  -- and collapse extra right-side content panes so the newly chosen workflow gets its clean default layout.
  if opts.keep_workflow_dock then
    for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      if w ~= cur_win and vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
        local b = vim.api.nvim_win_get_buf(w)
        local ft = vim.api.nvim_buf_is_valid(b) and vim.bo[b].filetype or ""
        if ft ~= "avim-workflow-dock" and not (opts.keep_tree and is_explorer_ft(ft)) and #vim.api.nvim_tabpage_list_wins(0) > 1 then
          pcall(vim.api.nvim_win_close, w, true)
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

local function find_displayed_workflow_win(workflow, root, mode, role)
  local ok_ab, ab = pcall(require, "agent-buffer")
  if not (ok_ab and type(ab) == "table" and type(ab.list) == "function") then
    return nil, nil
  end
  local want_role = role or (workflow == "wiki" and "wiki" or (workflow == "audit" and "auditor" or "main"))
  local want_mode = workflow == "wiki" and "simple" or mode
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
  for _, w in ipairs(vim.api.nvim_list_wins()) do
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
  local supports_mode = cfg.supports_mode ~= false and workflow ~= "wiki"
  local mode = supports_mode and ((cfg.mode == "simple" or cfg.mode == "preset") and cfg.mode or snap.mode) or "simple"

  -- Reuse an already-displayed workflow workspace window instead of opening an empty tab
  local existing_win = nil
  if cfg.fresh ~= true then
    existing_win = find_displayed_workflow_win(workflow, root, mode, cfg.role)
  end

  local host_win = existing_win or prepare_workspace_win({
    dedicated_tab = cfg.dedicated_tab ~= false,
    keep_tree = cfg.keep_tree == true,
    keep_workflow_dock = cfg.keep_workflow_dock == true,
  })
  local bufnr, err, plan = ap.launch(workflow, {
    root = root,
    mode = supports_mode and mode or nil,
    profile = snap.profile,
    roles = snap.roles,
    args = cfg.args,
    fresh = cfg.fresh == true,
    submit = false,
    win = host_win,
  })
  if err or not (bufnr and vim.api.nvim_buf_is_valid(bufnr)) then
    return nil, nil, nil
  end

  local agent_win = vim.api.nvim_get_current_win()
  apply_terminal_wo(agent_win)

  local agent_grp = nil
  if cfg.attach_group then
    agent_grp = pane_group.attach_agent_group(agent_win, bufnr, {
      root = root,
      label = cfg.group_label(plan),
      title = cfg.group_title(mode),
    })
  end

  local extra = nil
  if type(cfg.after_open) == "function" and not existing_win then
    extra = cfg.after_open(agent_win, root)
  end

  if vim.api.nvim_win_is_valid(agent_win) then
    vim.api.nvim_set_current_win(agent_win)
    if not cfg.defer_insert and #vim.api.nvim_list_uis() > 0 then
      pcall(vim.cmd, "startinsert")
    end
  end

  refresh_chrome()
  vim.notify(cfg.notice(plan, mode), vim.log.levels.INFO)
  return bufnr, agent_grp, extra
end

---Open the 3-Pane Role Presets Composer (`<leader>pp`, for SDD, Audit & Wiki).
---@param opts? { workflow?: string }
function M.presets(opts)
  opts = opts or {}
  local ap = get_ap()
  if not ap then
    return
  end
  local root = project.root()
  if type(ap.presets_panel) == "function" then
    ap.presets_panel({
      root = root,
      workflow = opts.workflow,
      on_change = roles.apply_preset_change,
      on_prepare = function(wf_id, mode_id)
        M.open_workflow(wf_id, { root = root, mode = mode_id })
      end,
    })
  end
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

---Deterministically scaffold a Git-backed Wiki vault (`raw/`, `wiki/`, `INDEX.md`, async `git init`)
---and open the Wiki Workspace (Left File Tree + Right Agent).
---@param opts? { root?: string, open?: boolean, on_git_done?: fun(ok: boolean) }
---@return boolean ok, integer|nil agent_buf
function M.wiki_init(opts)
  opts = opts or {}
  local root = platform.normalize(opts.root or project.root())
  vim.fn.mkdir(root .. "/raw", "p")
  vim.fn.mkdir(root .. "/wiki", "p")

  local index_path = root .. "/INDEX.md"
  if vim.fn.filereadable(index_path) ~= 1 then
    vim.fn.writefile({
      "# Wiki Index",
      "",
      "> Master catalog of compiled pages in `wiki/`. Original sources live read-only in `raw/`.",
      "",
      "## Pages",
      "",
    }, index_path)
  end

  local has_git = vim.fn.isdirectory(root .. "/.git") == 1 or vim.fn.filereadable(root .. "/.git") == 1
  if not has_git then
    local git_exe = platform.resolve_executable("git")
    if git_exe then
      local ok_sys = pcall(vim.system, { git_exe, "-C", root, "init" }, { text = true, timeout = 5000 }, function(res)
        local git_ok = res ~= nil and res.code == 0
        vim.schedule(function()
          if git_ok then
            vim.notify("aVim Wiki: initialized git repo in " .. root, vim.log.levels.INFO)
          else
            vim.notify("aVim Wiki: git init failed in " .. root, vim.log.levels.WARN)
          end
          if type(opts.on_git_done) == "function" then
            opts.on_git_done(git_ok)
          end
        end)
      end)
      if not ok_sys and type(opts.on_git_done) == "function" then
        opts.on_git_done(false)
      end
    elseif type(opts.on_git_done) == "function" then
      opts.on_git_done(false)
    end
  elseif type(opts.on_git_done) == "function" then
    opts.on_git_done(true)
  end

  vim.notify("aVim Wiki: initialized raw/, wiki/, INDEX.md", vim.log.levels.INFO)
  if opts.open == false then
    return true, nil
  end
  local bufnr = M.wiki_bot({ root = root })
  return true, bufnr
end

---Open the Wiki Workspace: Left File Tree + Right single Agent Buffer prefilled with `/wiki `.
---@param opts? { root?: string, args?: string }
---@return integer|nil agent_buf
function M.wiki_bot(opts)
  opts = opts or {}
  local bufnr = open_skill_workspace("wiki", {
    root = opts.root,
    args = opts.args,
    dedicated_tab = opts.dedicated_tab ~= false,
    keep_tree = true,
    keep_workflow_dock = opts.keep_workflow_dock == true,
    defer_insert = opts.defer_insert == true,
    attach_group = false,
    after_open = function(_, root)
      if require("avim.core.actions").mod_enabled("explorer") then
        local ok_exp, explorer = pcall(require, "avim.explorer")
        if ok_exp and type(explorer.open_sidebar) == "function" then
          pcall(explorer.open_sidebar, { root = root, focus = false })
        end
      end
    end,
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
  local layout_kind = def.layout or "agent"
  local role_title = (def.role or "main"):gsub("^%l", string.upper)
  local after_open = nil
  if layout_kind == "docs" then
    after_open = function(_, root)
      vim.cmd("botright vertical split")
      return pane_group.open_docs_group(vim.api.nvim_get_current_win(), root, def.docs)
    end
  elseif layout_kind == "tree" then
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
    keep_tree = layout_kind == "tree",
    keep_workflow_dock = opts.keep_workflow_dock == true,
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

  -- Clean flat 2-key Workflow surface (lowercase = primary/preset, uppercase = fast/init)
  wmap("<leader>pp", function() M.presets() end, "Presets", "Workflow Role Presets (SDD, Audit & Wiki)")
  wmap("<leader>ps", function() M.sdd({ mode = "preset" }) end, "SDD", "SDD (Preset multi-Agent + Live Docs)")
  wmap("<leader>pS", function() M.sdd({ mode = "simple" }) end, "SDD fast", "SDD (Fast solo Agent + Live Docs)")
  wmap("<leader>pa", function() M.audit({ mode = "preset" }) end, "Audit", "Audit (Preset multi-Agent)")
  wmap("<leader>pA", function() M.audit({ mode = "simple" }) end, "Audit fast", "Audit (Fast single Agent blind audit)")
  wmap("<leader>pw", function() M.wiki_bot() end, "Wiki", "Wiki Bot (Tree + Agent Q&A / git-diff sync)")
  wmap("<leader>pW", function() M.wiki_init() end, "Wiki init", "Wiki Init (raw/ + wiki/ + INDEX.md + git init)")
end

return M
