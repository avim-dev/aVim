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

  -- Quick double-tap: open/toggle default Agent in right vertical split (+ <M-a> from terminal)
  amap("<leader>aa", agent.toggle_agent, {
    key = "<leader>aa / <M-a>",
    desc = "Open default Agent",
    label = "Open / toggle default Agent in right vertical split",
  })
  map("n", "<M-a>", agent.toggle_agent, { desc = "Toggle Agent split" })
  map("t", "<M-a>", function()
    vim.cmd("stopinsert")
    vim.schedule(agent.toggle_agent)
  end, { desc = "Toggle Agent split (terminal)" })

  -- Running-Agent cycling without polluting <leader>a menu
  amap("]a", function() agent.cycle_running(1) end, {
    desc = "Next running Agent",
    label = "Cycle to next running Agent buffer",
    replace_builtin_desc = ":next",
  })
  amap("[a", function() agent.cycle_running(-1) end, {
    desc = "Prev running Agent",
    label = "Cycle to previous running Agent buffer",
    replace_builtin_desc = ":previous",
  })

  -- Streamlined per-Agent submenus using standard split keys: v (vertical) / s (horizontal) / t (tab) / f (chat with file)
  local AGENT_KEYS = {
    { key = "c", profile = "claude", label = "Claude Code" },
    { key = "x", profile = "codex", label = "Codex" },
    { key = "o", profile = "opencode", label = "OpenCode" },
    { key = "a", profile = "agy", label = "Antigravity" },
    { key = "g", profile = "copilot", label = "Copilot" },
    { key = "p", profile = "pi", label = "Pi" },
  }
  local configured = {}
  for _, pname in ipairs(agent.profiles()) do
    configured[pname] = true
  end
  local OPEN_MODES = {
    {
      key = "v",
      label = "Vertical split Agent",
      default_desc = "Default Agent (vsplit)",
      open = function(prof) require("agent-buffer").open(prof, { smods = { vertical = true } }) end,
    },
    {
      key = "s",
      label = "Horizontal split Agent",
      default_desc = "Default Agent (hsplit)",
      open = function(prof) require("agent-buffer").open(prof, { smods = { horizontal = true } }) end,
    },
    {
      key = "t",
      label = "New tab Agent",
      default_desc = "Default Agent (tab)",
      open = function(prof) require("agent-buffer").open(prof, { smods = { tab = 0 } }) end,
    },
    {
      key = "f",
      label = "Chat with current file",
      default_desc = "Default Agent with current file",
      open = function(prof) require("agent-buffer").open_current_file({ profile = prof }) end,
    },
  }
  for _, om in ipairs(OPEN_MODES) do
    local prefix = "<leader>a" .. om.key
    map("n", prefix .. om.key, function() om.open(nil) end, { desc = om.default_desc })
    for _, ak in ipairs(AGENT_KEYS) do
      if configured[ak.profile] then
        map("n", prefix .. ak.key, function() om.open(ak.profile) end, { desc = ak.label })
      end
    end
    actions.register({
      group = "Agent",
      key = prefix,
      label = om.label,
      cmd = function() om.open(nil) end,
      when = has_ab,
    })
  end

  -- Send / Message to Agent submenu (<leader>am*)
  amap("<leader>amf", function() agent.send_current_file({ submit = false }) end, {
    desc = "Chat with current file",
    label = "Send current file to Agent",
  })
  amap("<leader>aml", function() agent.send_location({ submit = false }) end, {
    desc = "Chat with current line",
    label = "Send current file:line to Agent",
  })
  map("x", "<leader>amv", function() agent.send_visual({ submit = false }) end, { desc = "Chat with selection" })
  actions.register({
    group = "Agent",
    key = "<leader>amv",
    label = "Send visual selection to Agent",
    cmd = function() agent.send_visual({ submit = false }) end,
    when = has_ab,
  })
  amap("<leader>amm", function() agent.message_agent() end, {
    desc = "Send custom message",
    label = "Send custom message to Agent",
  })
  map("x", "<leader>amm", function()
    local mode = vim.fn.mode()
    local region = vim.fn.getregion(vim.fn.getpos("v"), vim.fn.getpos("."), { type = mode })
    local esc = vim.api.nvim_replace_termcodes("<Esc>", true, false, true)
    vim.api.nvim_feedkeys(esc, "nx", false)
    agent.message_agent({ selection = table.concat(region, "\n") })
  end, { desc = "Send selection + message" })

  -- Keep advanced Agent lifecycle actions searchable in aVim Menu without cluttering <leader>a
  actions.register_many({
    { group = "Agent", key = ":AgentBufferRestart", label = "Restart current Agent", cmd = function() require("agent-buffer").restart() end, when = has_ab },
    { group = "Agent", key = ":AgentBufferKill", label = "Kill current Agent", cmd = function() require("agent-buffer").kill() end, when = has_ab },
    { group = "Agent", key = ":AVimAgentDock", label = "Toggle CLI Agent Dock", cmd = "AVimAgentDock", when = has_ab },
  })
end

local local_dir = platform.sibling_dir("agent-buffer.nvim")

local spec = {
  name = "agent-buffer.nvim",
  lazy = false,
  opts = {
    auto_insert = true,
    close_on_exit = true,
    notify_on_exit = "hidden",
    normal_scroll = true,
    normal_scroll_keys = true,
  },
  config = function(_, opts)
    local merged = require("avim.core.lazy").merge_plugin_opts("agent-buffer", nil, opts)
    local ab = require("agent-buffer")
    if merged.default_profile == nil and ab.resolve_cmd("agy") then
      merged.default_profile = "agy"
    end
    ab.setup(merged)
    wire_keymaps()
  end,
}

if local_dir then
  spec.dir = local_dir
else
  spec[1] = "dusk1644/agent-buffer.nvim"
end

return spec
