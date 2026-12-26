local platform = require("avim.core.platform")

local function wire_keymaps()
  local map = require("avim.core.keymaps").map_default
  map("n", "<leader>aws", "<cmd>AgentPowersStart<cr>", { desc = "Workflow: start new run" })
  map("n", "<leader>awW", "<cmd>AgentPowersWorkflow<cr>", { desc = "Workflow: pick preset/custom workflow" })
  map("n", "<leader>aww", "<cmd>AgentPowersStatus<cr>", { desc = "Workflow: open status board" })
  map("n", "<leader>awr", "<cmd>AgentPowersRun<cr>", { desc = "Workflow: run/retry current stage" })
  map("n", "<leader>awd", "<cmd>AgentPowersAudit<cr>", { desc = "Workflow: new fresh-context audit round" })
  map("n", "<leader>awb", "<cmd>AgentPowersRework<cr>", { desc = "Workflow: rework findings in implement/fix" })
  map("n", "<leader>awa", "<cmd>AgentPowersApprove<cr>", { desc = "Workflow: approve human gate" })
  map("n", "<leader>awA", "<cmd>AgentPowersApprove!<cr>", { desc = "Workflow: approve & launch next stage" })
  map("n", "<leader>awf", "<cmd>AgentPowersFocus<cr>", { desc = "Workflow: focus stage Agent" })
  map("n", "<leader>awx", "<cmd>AgentPowersStop<cr>", { desc = "Workflow: pause for human takeover" })
  map("n", "<leader>awk", "<cmd>AgentPowersSyncSkills<cr>", { desc = "Workflow: sync built-in skills" })
end

local local_dir = platform.sibling_dir("agent-powers.nvim")

local spec = {
  name = "agent-powers.nvim",
  dependencies = { "agent-buffer.nvim" },
  enabled = local_dir ~= nil or not vim.g.avim_no_bootstrap,
  lazy = false,
  opts = function(_, base)
    local all = vim.g.avim_plugin_opts
    local user_opts = (type(all) == "table" and type(all["agent-powers"]) == "table") and all["agent-powers"] or {}
    return vim.tbl_deep_extend("force", type(base) == "table" and base or {}, user_opts)
  end,
  config = function(_, opts)
    local ok, ap = pcall(require, "agent-powers")
    if ok and type(ap) == "table" and type(ap.setup) == "function" then
      local all = vim.g.avim_plugin_opts
      local user_opts = (type(all) == "table" and type(all["agent-powers"]) == "table") and all["agent-powers"] or {}
      local final_opts = vim.tbl_deep_extend("force", type(opts) == "table" and opts or {}, user_opts)
      ap.setup(final_opts)
      wire_keymaps()
      local ok_ag, ag = pcall(require, "avim.agent")
      if ok_ag and type(ag) == "table" and type(ag.refresh_workflow_summary) == "function" then
        ag.refresh_workflow_summary()
      end
    end
  end,
}

if local_dir then
  spec.dir = local_dir
else
  spec[1] = "pyman666/agent-powers.nvim"
end

return spec
