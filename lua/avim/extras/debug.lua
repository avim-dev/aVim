-- Optional lazy-loaded Debug Extra (nvim-dap + nvim-dap-ui + Agent stack handoff).
-- Enable via lua/user/config.lua: `return { extras = { debug = true } }`.

return {
  {
    "mfussenegger/nvim-dap",
    lazy = true,
    dependencies = {
      {
        "rcarriga/nvim-dap-ui",
        dependencies = { "nvim-neotest/nvim-nio" },
        opts = {},
      },
    },
    keys = {
      { "<F5>", function() require("dap").continue() end, desc = "DAP: continue / start" },
      { "<F10>", function() require("dap").step_over() end, desc = "DAP: step over" },
      { "<F11>", function() require("dap").step_into() end, desc = "DAP: step into" },
      { "<F12>", function() require("dap").step_out() end, desc = "DAP: step out" },
      { "<leader>db", function() require("dap").toggle_breakpoint() end, desc = "DAP: toggle breakpoint" },
      { "<leader>du", function() require("dapui").toggle() end, desc = "DAP: toggle UI" },
      { "<leader>dA", function() require("avim.review.diagnostics").send_dap_context() end, desc = "DAP: send breakpoint stack to Agent" },
    },
    config = function()
      local dap = require("dap")
      local ok_ui, dapui = pcall(require, "dapui")
      if ok_ui then
        dap.listeners.after.event_initialized["avim_dapui"] = function() dapui.open() end
        dap.listeners.before.event_terminated["avim_dapui"] = function() dapui.close() end
        dap.listeners.before.event_exited["avim_dapui"] = function() dapui.close() end
      end
    end,
  },
}
