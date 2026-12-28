local platform = require("avim.core.platform")

local function wire_keymaps()
  local actions = require("avim.core.actions")
  local map = require("avim.core.keymaps").map_default
  local agent = require("avim.agent")
  local has_ab = function()
    return actions.plugin_available("agent-buffer")
  end
  local function amap(lhs, rhs, opts)
    opts.group = "Agent"
    opts.when = has_ab
    actions.map("n", lhs, rhs, opts)
  end

  -- Core tri-state workspace switching: Split <-> File-only, Agent-only Zoom, Agent <-> File focus jump
  amap("<leader>aa", agent.toggle_agent, {
    key = "<leader>aa / <M-a>",
    desc = "Agent: toggle split / File-only view",
    label = "Toggle Agent split <-> File/Review-only (keeps job running)",
  })
  map("n", "<M-a>", agent.toggle_agent, { desc = "Agent: toggle split / File-only view" })
  map("t", "<M-a>", function()
    vim.cmd("stopinsert")
    vim.schedule(agent.toggle_agent)
  end, { desc = "Agent: toggle split / File-only view (from terminal)" })
  amap("<leader>az", agent.toggle_zoom_agent, {
    desc = "Agent: zoom Agent-only / restore split",
    label = "Zoom Agent-only <-> restore Agent + File/Review split",
  })
  amap("<leader>aj", agent.jump_focus, {
    desc = "Agent: jump focus between Agent and File/Review",
    label = "Jump focus between Agent and File/Review workspace",
  })

  -- Multi-Agent orchestration & coordination
  -- Replace stock Neovim 0.13 arglist defaults (:next / :previous) while still preserving any user mapping on ]a / [a
  amap("]a", function() agent.cycle_running(1) end, {
    desc = "Agent: next running Agent buffer",
    label = "Cycle to next running Agent buffer",
    replace_builtin_desc = ":next",
  })
  amap("[a", function() agent.cycle_running(-1) end, {
    desc = "Agent: previous running Agent buffer",
    label = "Cycle to previous running Agent buffer",
    replace_builtin_desc = ":previous",
  })
  amap("<leader>aA", function() agent.pick_profile({ smods = { vertical = true } }) end, {
    desc = "Agent: pick profile (vertical)",
    label = "Pick CLI Agent profile (vertical split)",
  })
  amap("<leader>an", function() require("agent-buffer").new(nil, { smods = { vertical = true } }) end, {
    desc = "Agent: new buffer (vertical)",
    label = "New CLI Agent buffer (vertical)",
  })
  amap("<leader>at", function() require("agent-buffer").open(nil, { smods = { tab = 0 } }) end, {
    desc = "Agent: open in new tab",
    label = "Open CLI Agent in new tab",
  })
  amap("<leader>as", agent.switch_running, {
    desc = "Agent: switch running buffer",
    label = "Switch running Agent buffer (picker)",
  })
  amap("<leader>aS", agent.split_running, {
    desc = "Agent: split side-by-side with another running Agent",
    label = "Split side-by-side with another running Agent",
  })
  amap("<leader>am", function() agent.message_agent() end, {
    desc = "Agent: send message to chosen/active Agent",
    label = "Send message to chosen/active Agent",
  })
  map("x", "<leader>am", function()
    local mode = vim.fn.mode()
    local region = vim.fn.getregion(vim.fn.getpos("v"), vim.fn.getpos("."), { type = mode })
    local esc = vim.api.nvim_replace_termcodes("<Esc>", true, false, true)
    vim.api.nvim_feedkeys(esc, "nx", false)
    agent.message_agent({ selection = table.concat(region, "\n") })
  end, { desc = "Agent: send selection + message to chosen/active Agent" })
  amap("<leader>af", function() require("agent-buffer").open_current_file() end, {
    desc = "Agent: open with current file",
    label = "Open Agent with current file",
  })
  amap("<leader>ar", "<cmd>AgentBufferRestart<cr>", {
    desc = "Agent: restart current",
    label = "Restart current Agent buffer",
    cmd = function() require("agent-buffer").restart() end,
  })
  amap("<leader>ak", "<cmd>AgentBufferKill<cr>", {
    desc = "Agent: kill current",
    label = "Kill current Agent buffer",
    cmd = function() require("agent-buffer").kill() end,
  })
  amap("<leader>al", "<Plug>(AgentBufferSendLine)", {
    remap = true,
    desc = "Agent: send line",
    label = "Send current line to Agent (Visual: <leader>av)",
    cmd = function()
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Plug>(AgentBufferSendLine)", true, true, true), "m", false)
    end,
  })
  amap("<leader>aL", "<Plug>(AgentBufferSendLineAndSubmit)", {
    remap = true,
    desc = "Agent: send line & submit",
    label = "Send current line & submit to Agent (Visual: <leader>aV)",
    cmd = function()
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Plug>(AgentBufferSendLineAndSubmit)", true, true, true), "m", false)
    end,
  })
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
    local merged = require("avim.core.lazy").merge_plugin_opts("agent-buffer", nil, opts)
    require("agent-buffer").setup(merged)
    wire_keymaps()
  end,
}

if local_dir then
  spec.dir = local_dir
else
  spec[1] = "dusk1644/agent-buffer.nvim"
end

return spec
