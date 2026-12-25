# aVim

[简体中文](./README.zh-CN.md)

<div align="center">
  <img src="https://img.shields.io/badge/Neovim-0.13%2B-57A143?logo=neovim&logoColor=white" alt="Neovim 0.13+" />
  <img src="https://img.shields.io/badge/Lua-%E2%9C%93-2C2D72?logo=lua&logoColor=white" alt="Lua" />
  <img src="https://img.shields.io/badge/Windows-%E2%9C%93-0078D4?logo=windows&logoColor=white" alt="Windows" />
  <img src="https://img.shields.io/badge/macOS-%E2%9C%93-000000?logo=apple&logoColor=white" alt="macOS" />
  <img src="https://img.shields.io/badge/Linux-%E2%9C%93-FCC624?logo=linux&logoColor=black" alt="Linux" />
  <img src="https://img.shields.io/badge/license-MIT-3DA639?logo=opensourceinitiative&logoColor=white" alt="MIT" />
</div>

**Built on Neovim. Designed for Agentic Development.**

**aVim** is an AI Native, lightweight, restrained Agentic Development Environment (ADE) built on Neovim **0.13+**.
It treats CLI coding Agents as first-class citizens inside native Neovim buffers, pairs them with a fixed
human-in-the-loop multi-agent workflow, and focuses editor investment on **planning, code review, testing, and debugging**
— accessible to developers new to Vim while preserving full native Neovim power for experienced users.

## Architecture

| Layer | Component | Responsibility |
|---|---|---|
| **Product Layer** | `aVim` | Dashboard, Action Palette, Side-by-Side Diff Review, Read-only LSP & Diagnostics handoff, Test/UAT/Debug, CLI Agent Config, Light Workspace |
| **Workflow Layer** | [agent-powers.nvim](https://github.com/pyman666/agent-powers.nvim) | Fixed `Plan → Implement → Cross-Review → Verify` multi-agent workflow, heterogeneous role mapping, human gates, built-in lifecycle skills |
| **Runtime Layer** | [agent-buffer.nvim](https://github.com/pyman666/agent-buffer.nvim) | Native Terminal Buffer hosting for any CLI Agent (`claude`, `codex`, `opencode`, `pi`, `copilot`, `agy`), smart `<Esc>`, scroll forwarding, Agent ↔ Agent RPC |
| **Foundation Layer** | Neovim 0.13+ | Native Buffer/Window/Tab, filewatcher-driven `autoread`, built-in Treesitter & LSP APIs |

## Key Features

- **Side-by-side coexistence (`NVIM_APPNAME=aVim`)** — Isolated config and data directories (`aVim-data` on Windows, `~/.local/share/aVim` on Linux/macOS), never touching your existing Neovim setup
- **Dual-mode interaction** — Mouse support enabled by default (click to focus, scroll, resize splits, double-click Dashboard/Review/Workflow rows) alongside full native Vim keyboard ergonomics and a built-in Action Palette (`<leader>?`)
- **Native CLI Agent runtime & multi-agent collaboration** — Run multiple CLI Agents side by side with most-recently-focused routing and zero-MCP RPC coordination via `agent-buffer.nvim`
- **Fixed multi-agent workflow (`agent-powers.nvim`)** — `Plan → Implement → Cross-Review → Verify` with plain Markdown artifacts, explicit human approval gates, safe takeover on errors, and one-command skill sync (`:AgentPowersSyncSkills`)
- **Side-by-side Git Diff Review** — Native three-pane workbench (changed files list with UTF-8/rename support, `HEAD` snapshot, and live working-tree buffer that auto-refreshes via `autoread`), file stage/revert, and `<leader>ac` to send code selections with exact path, lines, and review comment to the active Agent
- **Built-in read-only LSP & Diagnostics handoff** — Automatically enables installed language servers (`lua_ls`, `basedpyright`, `pyright`, `ts_ls`, `gopls`, `rust_analyzer`, `clangd`) for `gd`/`gr`/`K` navigation and sends line/buffer diagnostics straight to your Agent (`<leader>ad` / `<leader>aD`)
- **AI-driven Test, UAT & Debug** — Async project test runner with Quickfix integration, failure-to-Agent handoff, interactive UAT checklists (`<leader>tx`), debug reproduction bundles (command output + `git diff --stat`), plus opt-in lazy Extras for `neotest` and `nvim-dap`
- **Native CLI Agent Config editor** — Discover and edit global/project config files (`settings.json`, `config.toml`, `CLAUDE.md`, `AGENTS.md`, etc.) in native buffers with pre-write JSON/JSONC/TOML validation and one-key Agent restart (`<leader>aR`)
- **AI Self-Configuration (`:AVimCustomize`)** — Customize themes, keymaps, extras, or author lightweight personal plugins via natural language inside the strictly isolated `lua/user/` layer, backed by automatic snapshots (`:AVimCustomizeRollback`) and headless Neovim verification (`:AVimCustomizeVerify`)

## Requirements

- **Neovim 0.13+**
- `git` on `PATH`
- At least one CLI coding Agent (`claude`, `codex`, `opencode`, `pi`, `copilot`, or `agy`)

## Quick Start

```sh
git clone https://github.com/avim-dev/aVim.git
cd aVim
```

Launch with zero conflict against your existing Neovim config (the launcher derives `NVIM_APPNAME` from the cloned directory name — `aVim` by default — or respects an explicit `NVIM_APPNAME` env var):

```powershell
# Windows
.\bin\avim.cmd
```

```sh
# macOS / Linux
./bin/avim
```

Inside aVim, press `<leader>?` anywhere (or `?` on the Dashboard) to open the interactive **Action Palette**, or run `:checkhealth avim` to verify your environment.

## Core Keymaps & Commands

| Keymap / Command | Action |
|---|---|
| `<leader>h` / `<leader>?` | Open Dashboard (`:AVimDashboard`, `?` inside Dashboard) / Action Palette (`:AVimHelp`) |
| `<leader>aa` / `<leader>aA` | Open default CLI Agent / pick profile (vertical split) |
| `<leader>an` / `<leader>at` | New Agent buffer (vertical) / open Agent in new tab |
| `<leader>ar` / `<leader>ak` | Restart / kill current Agent buffer |
| `<leader>as` / `<leader>af` | Switch running Agent / open Agent with current file |
| `<leader>al` / `<leader>av` | Send current line / visual selection to Agent (`<leader>aL` / `<leader>aV` also submit) |
| `<leader>aws` / `<leader>aww` | Start `agent-powers` workflow / open workflow status board |
| `<leader>awr` / `:AgentPowersMarkReady` | Run/retry current stage / mark running stage ready for human gate |
| `<leader>awa` / `<leader>awA` | Approve current human gate / approve & launch next stage |
| `<leader>awf` / `<leader>awx` | Focus stage Agent / pause workflow (`:AgentPowersResume` to resume, `:AgentPowersStop!` to abort) |
| `<leader>awk` | Sync built-in `agent-powers` skills (`:AgentPowersSyncSkills[!]`) |
| `<leader>ap` / `<leader>aP` | Edit project plan / co-author with Planner Agent split |
| `<leader>gr` / `<leader>ac` | Open Side-by-Side Git Diff Review (`:AVimReviewStage`, `:AVimReviewRevert[!]`) / send selection + review comment (`:AVimReviewComment[!]`) |
| `<leader>ad` / `<leader>aD` | Send line / whole-buffer diagnostics to Agent (`:AVimSendDiagnostics[!]`) |
| `<leader>tt` / `<leader>tl` | Run project tests / re-run last test (`:AVimTest`) |
| `<leader>ts` / `<leader>tq` | Send last test failure (`:AVimTestSend[!]`) / Quickfix items to Agent |
| `<leader>tu` / `<leader>tx` | Open UAT checklist + Tester Agent / toggle `- [ ]` checkbox (inside `uat.md`) |
| `<leader>dr` / `<leader>ds` / `<leader>dl` | Run debug repro (`:AVimDebugRun[!]`) / send repro bundle / send log tail (`:AVimDebugLog`) |
| `<leader>aC` / `<leader>aR` | Edit CLI Agent config (`:AVimAgentConfig`) / restart profile from config buffer |
| `<leader>aU` | Customize aVim with AI (`:AVimCustomize`, `:AVimCustomizeVerify`, `:AVimCustomizeRollback[!]`, `:AVimCustomizeEdit`) |

## Customization

All personal customizations live inside `lua/user/` (ignored by git, never touching core `lua/avim/`):

- **`lua/user/config.lua`** — Declarative config table loaded **before** `aVim` initializes (`options`, `modules`, `extras`):

```lua
-- lua/user/config.lua
return {
  options = {
    mouse = true, -- set false to disable mouse support (or a Vim mouse string like "nv")
    clipboard = true, -- set false to disable system clipboard sync (or a string like "unnamed")
    clear_search_on_esc = true, -- set false to leave <Esc> unmapped in Normal mode
  },
  modules = {
    workspace = true,
    plan = true,
    review = true,
    diagnostics = true, -- or { lsp = false } to disable built-in read-only LSP presets
    test = true,
    debug = true,
    agent_config = true,
    customize = true,
    help = true,
    statusline = true,
    dashboard = true,
  },
  extras = {
    test = false,
    debug = false,
    ["which-key"] = false,
  },
}
```

- **`lua/user/init.lua`** — Imperative Lua loaded **after** `aVim` initializes (colorscheme, keymaps, autocmds).
- **`lua/user/plugins/*.lua`** — `lazy.nvim` plugin specs, overrides, or lightweight local plugins.

For classic Vim users editing plain-text project artifacts outside Neovim 0.13+, a minimal fallback config is provided at `vim/vimrc`.

## License

MIT
