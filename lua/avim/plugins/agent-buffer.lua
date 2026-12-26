local platform = require("avim.core.platform")

local function wire_keymaps()
  local map = require("avim.core.keymaps").map_default
  local agent = require("avim.agent")

  map("n", "<leader>aa", function()
    require("agent-buffer").open(nil, { smods = { vertical = true } })
  end, { desc = "Agent: open default (vertical)" })

  map("n", "<leader>aA", function()
    agent.pick_profile({ smods = { vertical = true } })
  end, { desc = "Agent: pick profile (vertical)" })

  map("n", "<leader>an", function()
    require("agent-buffer").new(nil, { smods = { vertical = true } })
  end, { desc = "Agent: new buffer (vertical)" })

  map("n", "<leader>at", function()
    require("agent-buffer").open(nil, { smods = { tab = 0 } })
  end, { desc = "Agent: open in new tab" })

  map("n", "<leader>af", function()
    require("agent-buffer").open_current_file()
  end, { desc = "Agent: open with current file" })

  map("n", "<leader>ar", "<cmd>AgentBufferRestart<cr>", { desc = "Agent: restart current" })
  map("n", "<leader>ak", "<cmd>AgentBufferKill<cr>", { desc = "Agent: kill current" })
  map("n", "<leader>as", agent.switch_running, { desc = "Agent: switch running buffer" })

  map("n", "<leader>al", "<Plug>(AgentBufferSendLine)", { remap = true, desc = "Agent: send line" })
  map("n", "<leader>aL", "<Plug>(AgentBufferSendLineAndSubmit)", { remap = true, desc = "Agent: send line & submit" })
  map("x", "<leader>av", "<Plug>(AgentBufferSendVisual)", { remap = true, desc = "Agent: send selection" })
  map("x", "<leader>aV", "<Plug>(AgentBufferSendVisualAndSubmit)", { remap = true, desc = "Agent: send selection & submit" })
end

local local_dir = platform.sibling_dir("agent-buffer.nvim")

local spec = {
  name = "agent-buffer.nvim",
  lazy = false,
  opts = {
    auto_insert = true,
    notify_on_exit = "hidden",
    normal_scroll = true,
    normal_scroll_keys = true,
  },
  config = function(_, opts)
    local all = vim.g.avim_plugin_opts
    local user_opts = (type(all) == "table" and type(all["agent-buffer"]) == "table") and all["agent-buffer"] or {}
    require("agent-buffer").setup(vim.tbl_deep_extend("force", type(opts) == "table" and opts or {}, user_opts))
    wire_keymaps()
  end,
}

if local_dir then
  spec.dir = local_dir
else
  spec[1] = "pyman666/agent-buffer.nvim"
end

return spec
