-- Optional lazy-loaded Debug Extra (nvim-dap + nvim-dap-ui + Agent stack handoff).
-- Enable via lua/user/config.lua: `return { extras = { debug = true } }`.

local function send_dap_context_to_agent()
  local ok_dap, dap = pcall(require, "dap")
  if not ok_dap then
    vim.notify("aVim debug: nvim-dap is not loaded", vim.log.levels.WARN)
    return
  end
  local session = dap.session()
  if not session then
    vim.notify("aVim debug: no active DAP session", vim.log.levels.INFO)
    return
  end
  local threads = session.threads or {}
  local frame = session.current_frame
  if not frame then
    for _, th in pairs(threads) do
      if th.frames and th.frames[1] then
        frame = th.frames[1]
        break
      end
    end
  end
  local parts = { "Active DAP breakpoint context:" }
  if frame then
    local src = frame.source and (frame.source.path or frame.source.name) or "[unknown]"
    parts[#parts + 1] = ("- Frame: %s at `%s:%s`"):format(tostring(frame.name), tostring(src), tostring(frame.line))
  end
  for _, th in pairs(threads) do
    if th.frames and #th.frames > 0 then
      parts[#parts + 1] = "Stack frames:"
      for i = 1, math.min(#th.frames, 12) do
        local f = th.frames[i]
        local src = f.source and (f.source.path or f.source.name) or "?"
        parts[#parts + 1] = ("  #%d %s (%s:%s)"):format(i, tostring(f.name), tostring(src), tostring(f.line))
      end
      break
    end
  end
  parts[#parts + 1] = "Please help diagnose the issue at this breakpoint."
  require("avim.agent").send(table.concat(parts, "\n"), { submit = true })
end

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
      { "<leader>dA", send_dap_context_to_agent, desc = "DAP: send breakpoint stack to Agent" },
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
