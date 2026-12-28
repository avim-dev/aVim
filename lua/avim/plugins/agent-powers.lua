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
  local function wmap(lhs, cmd_name, desc, label, cond)
    actions.map("n", lhs, "<cmd>" .. cmd_name .. "<cr>", {
      group = "Workflow",
      desc = desc,
      label = label,
      cmd = cmd_name,
      when = cond or has_ap,
    })
  end

  wmap("<leader>aws", "AgentPowersStart", "Workflow: start new run", "Start default SDD workflow (Spec -> Implement -> Audit)")
  wmap("<leader>awW", "AgentPowersWorkflow", "Workflow: pick preset/custom workflow", "Pick workflow preset (sdd / audit / wiki / custom)")
  wmap("<leader>aww", "AgentPowersStatus", "Workflow: open status board", "Open Spec & Audit status board")
  wmap("<leader>awr", "AgentPowersRun", "Workflow: run/retry current stage", "Run / retry current stage", when_cap(function(c) return c.active and c.status == "active" end))
  wmap("<leader>awd", "AgentPowersAudit", "Workflow: new fresh-context audit round", "Launch new Fresh-Context Full Project Audit round", when_cap(function(c) return c.active and c.can_audit_round end))
  wmap("<leader>awb", "AgentPowersRework", "Workflow: rework findings in implement/fix", "Rework: send audit findings back to implement/fix", when_cap(function(c) return c.active and c.can_rework end))
  actions.register({
    group = "Workflow",
    key = ":AgentPowersMarkReady",
    label = "Mark current stage ready for human gate",
    cmd = "AgentPowersMarkReady",
    when = when_cap(function(c) return c.active and c.status == "active" and c.stage_status ~= "awaiting_approval" and c.stage_status ~= "pending" end),
  })
  wmap("<leader>awa", "AgentPowersApprove", "Workflow: approve human gate", "Approve current human gate", when_cap(function(c) return c.active and c.can_approve end))
  wmap("<leader>awA", "AgentPowersApprove!", "Workflow: approve & launch next stage", "Approve gate & launch next stage", when_cap(function(c) return c.active and c.can_approve end))
  wmap("<leader>awf", "AgentPowersFocus", "Workflow: focus stage Agent", "Focus current stage Agent", when_cap(function(c) return c.active end))
  wmap("<leader>awx", "AgentPowersStop", "Workflow: pause for human takeover", "Pause workflow for human takeover", when_cap(function(c) return c.active and c.status == "active" end))
  actions.register({
    group = "Workflow",
    key = ":AgentPowersResume",
    label = "Resume paused workflow",
    cmd = "AgentPowersResume",
    when = when_cap(function(c) return c.active and c.can_resume end),
  })
  wmap("<leader>awk", "AgentPowersSyncSkills", "Workflow: sync built-in skills", "Sync built-in agent-powers skills")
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
