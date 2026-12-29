-- Dashboard action dispatch, pickers, and entry definitions for aVim.
-- Keeps `avim.ui.dashboard` focused on surface rendering and window lifecycle.

local actions_mod = require("avim.core.actions")
local agent = require("avim.agent")
local fs = require("avim.core.fs")
local project = require("avim.core.project")

local M = {}

local loaded_workspace = project.workspace

M.project_name = project.name
M.mod_enabled = actions_mod.mod_enabled

function M.spec_file(root)
  if M.mod_enabled("spec") then
    return require("avim.spec").spec_path(root)
  end
  return project.file("spec", root)
end

local function get_ab()
  local ok, ab = pcall(require, "agent-buffer")
  if not ok then
    vim.notify("aVim: agent-buffer.nvim is not loaded (run :checkhealth avim)", vim.log.levels.ERROR)
    return nil
  end
  return ab
end

function M.action_continue()
  local ws = loaded_workspace()
  local root = project.root()
  local ctx = (ws and type(ws.context) == "function") and ws.context() or {
    root = root,
    agents = agent.running_for(root),
  }
  -- Scope Continue strictly to the current project's running agents (including active SDD/Audit/Wiki sessions)
  local target_buf = nil
  if type(ctx.workflow) == "table" and type(ctx.workflow.bufnr) == "number" and vim.api.nvim_buf_is_valid(ctx.workflow.bufnr) then
    target_buf = ctx.workflow.bufnr
  elseif type(ctx.agents) == "table" and #ctx.agents > 0 and vim.api.nvim_buf_is_valid(ctx.agents[1].bufnr) then
    target_buf = ctx.agents[1].bufnr
  end
  if target_buf then
    vim.cmd.buffer(target_buf)
    agent.mark_focused(target_buf)
    if #vim.api.nvim_list_uis() > 0 then
      pcall(vim.cmd, "startinsert")
    end
    return
  end
  local spec = M.spec_file(ctx.root)
  if vim.fn.filereadable(spec) == 1 then
    fs.open_file(spec)
    return
  end
  local recent = (ws and type(ws.recent_projects) == "function") and ws.recent_projects() or {}
  if #recent > 1 and ws and type(ws.switch) == "function" then
    vim.ui.select(recent, {
      prompt = "Continue recent project:",
      format_item = function(item)
        return ("%s  (%s)"):format(item.name, item.path)
      end,
    }, function(choice)
      if choice and ws.switch(choice.path) then
        local s = M.spec_file(choice.path)
        if vim.fn.filereadable(s) == 1 then
          fs.open_file(s)
        else
          local ab = get_ab()
          if ab then
            ab.open(nil, { smods = { vertical = true } })
          end
        end
      end
    end)
    return
  end
  local ab = get_ab()
  if ab then
    ab.open(nil, { smods = { vertical = true } })
  end
end

function M.action_agent(pick)
  local dock = package.loaded["avim.ui.agent_dock"]
  local dock_win = (type(dock) == "table" and type(dock.find_win) == "function") and dock.find_win() or nil
  if pick then
    if dock_win and vim.api.nvim_win_is_valid(dock_win) then
      vim.api.nvim_set_current_win(dock_win)
      return
    end
    agent.pick_profile({ smods = { vertical = true } })
    return
  end
  local ab = get_ab()
  if not ab then
    return
  end
  -- Open default Agent directly in the center workspace (Dashboard + transient Tree/Dock fold automatically)
  ab.open(nil, { smods = {}, cwd = project.workspace_root() or project.root() })
end

function M.action_spec(with_agent)
  if not M.mod_enabled("spec") then
    vim.notify("aVim: spec module is disabled", vim.log.levels.WARN)
    return
  end
  local spec_mod = require("avim.spec")
  if with_agent then
    spec_mod.open_with_agent()
  else
    spec_mod.open()
  end
end

function M.action_review()
  if not M.mod_enabled("review") then
    vim.notify("aVim: review module is disabled", vim.log.levels.WARN)
    return
  end
  require("avim.review").open_async()
end

function M.action_uat()
  if not M.mod_enabled("test") then
    vim.notify("aVim: test module is disabled", vim.log.levels.WARN)
    return
  end
  require("avim.test").open_uat({ with_agent = true })
end

function M.action_workflow()
  if M.mod_enabled("workflow") then
    require("avim.workflow").presets()
    return
  end
  local ap_ok, ap = pcall(require, "agent-powers")
  if ap_ok and type(ap.presets_panel) == "function" then
    ap.presets_panel()
  end
end

function M.action_project(on_refresh)
  local ws = loaded_workspace()
  if not ws or type(ws.pick_project) ~= "function" then
    vim.notify("aVim: workspace module is disabled", vim.log.levels.WARN)
    return
  end
  ws.pick_project(function()
    if vim.bo.filetype == "avim-dashboard" and type(on_refresh) == "function" then
      on_refresh()
    end
  end)
end

function M.action_settings()
  require("avim.ui.settings").open()
end

function M.action_explorer()
  if not M.mod_enabled("explorer") then
    vim.notify("aVim: explorer module is disabled", vim.log.levels.WARN)
    return
  end
  require("avim.explorer").toggle()
end

function M.action_open_file()
  if M.mod_enabled("picker") then
    require("avim.picker").files()
    return
  end
  vim.ui.input({ prompt = "Open file: ", completion = "file" }, function(input)
    if input and input ~= "" then
      fs.open_file(input)
    end
  end)
end

---@param on_refresh? fun()
---@return table[]
function M.entries(on_refresh)
  local modes = require("avim.ui.modes")
  local list = {
    {
      key = "c",
      alias = "r",
      label = "Coding",
      desc = "Browse, edit & review",
      run = function() modes.open_code() end,
    },
    {
      key = "a",
      label = "Agent",
      desc = "Manage agents & conversations",
      run = function() modes.open_agent() end,
    },
    {
      key = "w",
      label = "Workflow",
      desc = "Run & manage workflows",
      run = function() modes.open_workflow() end,
    },
    {
      key = "s",
      label = "Settings",
      desc = "Appearance & configuration",
      run = M.action_settings,
    },
  }
  return list
end

return M
