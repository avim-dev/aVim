-- Pure data catalog of known mainstream CLI coding Agents used for PATH auto-detection
-- and sidebar brand emblems. Shared by `avim.agent` (core) and `avim.ui.agent_dock` (UI)
-- so core detection never depends on UI modules.

local M = {}

M.ENTRIES = {
  { id = "claude", name = "Claude Code", vendor = "Anthropic", cmds = { "claude" }, logo = "✽", hl = "AVimAgentClaude" },
  { id = "codex", name = "OpenAI Codex", vendor = "OpenAI", cmds = { "codex" }, logo = "◎", hl = "AVimAgentCodex" },
  { id = "opencode", name = "OpenCode", vendor = "OpenCode", cmds = { "opencode" }, logo = "◈", hl = "AVimAgentOpenCode" },
  { id = "agy", name = "Antigravity", vendor = "Google", cmds = { "agy" }, logo = "✦", hl = "AVimAgentAgy" },
  { id = "gemini", name = "Gemini CLI", vendor = "Google", cmds = { "gemini" }, skill_dir = "~/.gemini/config/skills", logo = "✧", hl = "AVimAgentGemini" },
  { id = "copilot", name = "Copilot CLI", vendor = "GitHub", cmds = { "copilot" }, logo = "", logo_unicode = "◆", hl = "AVimAgentCopilot" },
  { id = "pi", name = "Pi", vendor = "Pi", cmds = { "pi" }, logo = "π", hl = "AVimAgentPi" },
  { id = "aider", name = "Aider", vendor = "Aider", cmds = { "aider" }, logo = "⌘", hl = "AVimAgentAider" },
  { id = "qwen", name = "Qwen Code", vendor = "Alibaba", cmds = { "qwen" }, logo = "❖", hl = "AVimAgentQwen" },
  { id = "kimi", name = "Kimi CLI", vendor = "Moonshot", cmds = { "kimi" }, logo = "☾", hl = "AVimAgentKimi" },
  { id = "goose", name = "Goose", vendor = "Block", cmds = { "goose" }, logo = "❯", hl = "AVimAgentGoose" },
  { id = "amp", name = "Amp", vendor = "Sourcegraph", cmds = { "amp" }, logo = "Δ", hl = "AVimAgentAmp" },
  { id = "kiro", name = "Kiro CLI", vendor = "AWS", cmds = { "kiro-cli", "kiro" }, logo = "◇", hl = "AVimAgentKiro" },
  { id = "cursor-agent", name = "Cursor Agent", vendor = "Cursor", cmds = { "cursor-agent" }, logo = "▸", hl = "AVimAgentCursor" },
}

return M
