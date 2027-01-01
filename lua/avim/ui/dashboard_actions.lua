-- Dashboard entry definitions and action dispatch for aVim.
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

function M.action_settings()
  require("avim.ui.settings").open()
end

---@return table[]
function M.entries()
  local modes = require("avim.ui.modes")
  return {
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
end

return M
