local platform = require("avim.core.platform")

local function wire_keymaps()
  local map = vim.keymap.set
  map("n", "<leader>aws", "<cmd>AgentPowersStart<cr>", { desc = "Workflow: start new run" })
  map("n", "<leader>aww", "<cmd>AgentPowersStatus<cr>", { desc = "Workflow: open status board" })
  map("n", "<leader>awr", "<cmd>AgentPowersRun<cr>", { desc = "Workflow: run/retry current stage" })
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
  opts = {},
  config = function(_, opts)
    local ok, ap = pcall(require, "agent-powers")
    if ok and type(ap.setup) == "function" then
      ap.setup(opts)
      wire_keymaps()
    end
  end,
}

if local_dir then
  spec.dir = local_dir
else
  spec[1] = "pyman666/agent-powers.nvim"
end

return spec
