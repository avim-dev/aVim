local platform = require("avim.core.platform")
local project = require("avim.core.project")

local function wire_keymaps()
  local actions = require("avim.core.actions")
  local function ap_caps()
    local ap = package.loaded["agent-powers"]
    if type(ap) ~= "table" then
      if not actions.plugin_available("agent-powers") then
        return false, nil
      end
      local ok_ap, loaded = pcall(require, "agent-powers")
      if not ok_ap or type(loaded) ~= "table" then
        return false, nil
      end
      ap = loaded
    end
    if type(ap.start) ~= "function" then
      return false, nil
    end
    return true, type(ap.capabilities) == "function" and ap.capabilities(project.workspace_root()) or nil
  end
  local function has_ap()
    return (ap_caps())
  end
  local function when_cap(pred)
    return function()
      local ok_avail, caps = ap_caps()
      if not ok_avail then return false end
      if not caps then return true end
      return pred(caps)
    end
  end
  -- Keep orchestrator commands searchable in aVim Menu without cluttering <leader>p or <leader>u
  actions.register_many({
    { group = "Workflow", key = ":AgentPowersWorkflow", label = "Pick workflow preset (sdd / audit / wiki / custom)", cmd = "AgentPowersWorkflow", when = has_ap },
    { group = "Workflow", key = ":AgentPowersStatus", label = "Open Workflow Status Board", cmd = "AgentPowersStatus", when = has_ap },
    { group = "Workflow", key = ":AgentPowersRun", label = "Run / retry current stage", cmd = "AgentPowersRun", when = when_cap(function(c) return c.active and c.status == "active" end) },
    { group = "Workflow", key = ":AgentPowersApprove!", label = "Approve gate & launch next stage", cmd = "AgentPowersApprove!", when = when_cap(function(c) return c.active and c.can_approve end) },
    { group = "Workflow", key = ":AgentPowersFocus", label = "Focus current stage Agent", cmd = "AgentPowersFocus", when = when_cap(function(c) return c.active end) },
    { group = "Workflow", key = ":AgentPowersStop", label = "Pause workflow for manual takeover", cmd = "AgentPowersStop", when = when_cap(function(c) return c.active and c.status == "active" end) },
    { group = "Workflow", key = ":AgentPowersStart", label = "Start default SDD workflow", cmd = "AgentPowersStart", when = has_ap },
    { group = "Workflow", key = ":AgentPowersAudit", label = "Launch new Fresh-Context Audit round", cmd = "AgentPowersAudit", when = when_cap(function(c) return c.active and c.can_audit_round end) },
    { group = "Workflow", key = ":AgentPowersRework", label = "Rework audit findings", cmd = "AgentPowersRework", when = when_cap(function(c) return c.active and c.can_rework end) },
    { group = "Workflow", key = ":AgentPowersMarkReady", label = "Mark current stage ready", cmd = "AgentPowersMarkReady", when = when_cap(function(c) return c.active and c.status == "active" and c.stage_status ~= "awaiting_approval" and c.stage_status ~= "pending" end) },
    { group = "Workflow", key = ":AgentPowersApprove", label = "Approve current human gate", cmd = "AgentPowersApprove", when = when_cap(function(c) return c.active and c.can_approve end) },
    { group = "Workflow", key = ":AgentPowersResume", label = "Resume paused workflow", cmd = "AgentPowersResume", when = when_cap(function(c) return c.active and c.can_resume end) },
    { group = "Settings", key = ":AgentPowersSyncSkills", label = "Sync built-in agent-powers skills", cmd = "AgentPowersSyncSkills", when = has_ap },
  })
end

local local_dir = platform.sibling_dir("agent-powers.nvim")

local function resolve_opts(base)
  return require("avim.core.lazy").merge_plugin_opts("agent-powers", nil, base)
end

local spec = {
  name = "agent-powers.nvim",
  dependencies = { "agent-buffer.nvim" },
  enabled = local_dir ~= nil or not vim.g.avim_no_bootstrap,
  lazy = false,
  opts = function(_, base)
    return resolve_opts(base)
  end,
  config = function(_, opts)
    local ok, ap = pcall(require, "agent-powers")
    if ok and type(ap) == "table" and type(ap.setup) == "function" then
      local ok_setup, err_setup = pcall(ap.setup, resolve_opts(opts))
      if not ok_setup then
        vim.notify("aVim: agent-powers.nvim setup failed: " .. tostring(err_setup), vim.log.levels.ERROR)
        return
      end
      wire_keymaps()
      local ok_ag, ag = pcall(require, "avim.agent")
      if ok_ag and type(ag) == "table" and type(ag.refresh_workflow_summary) == "function" then
        ag.refresh_workflow_summary()
      end
    else
      vim.notify("aVim: failed to load agent-powers.nvim: " .. tostring(ap), vim.log.levels.WARN)
    end
  end,
}

if local_dir then
  spec.dir = local_dir
else
  spec[1] = "dusk1644/agent-powers.nvim"
end

return spec
