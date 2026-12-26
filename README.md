<div align="center">
  <img src="./assets/logo.svg" alt="aVim logo" width="160" />

  # aVim

  [简体中文](./README.zh-CN.md)

  <p>
    <img src="https://img.shields.io/badge/Neovim-0.13%2B-57A143?logo=neovim&logoColor=white" alt="Neovim 0.13+" />
    <img src="https://img.shields.io/badge/Lua-%E2%9C%93-2C2D72?logo=lua&logoColor=white" alt="Lua" />
    <img src="https://img.shields.io/badge/Windows-%E2%9C%93-0078D4?logo=windows&logoColor=white" alt="Windows" />
    <img src="https://img.shields.io/badge/macOS-%E2%9C%93-000000?logo=apple&logoColor=white" alt="macOS" />
    <img src="https://img.shields.io/badge/Linux-%E2%9C%93-FCC624?logo=linux&logoColor=black" alt="Linux" />
    <img src="https://img.shields.io/badge/license-MIT-3DA639?logo=opensourceinitiative&logoColor=white" alt="MIT" />
  </p>
</div>

**Built on Neovim. Designed for Agentic Development.**

**aVim** is an AI Native, lightweight, restrained Agentic Development Environment (ADE) built on Neovim **0.13+**.
It treats CLI coding Agents as first-class citizens inside native Neovim buffers, pairs them with a fixed
human-in-the-loop multi-agent workflow, and focuses editor investment on **planning, code review, testing, and debugging**
— accessible to developers new to Vim while preserving full native Neovim power for experienced users.

> **Born out of [agent-buffer.nvim](https://github.com/pyman666/agent-buffer.nvim).**
> Already have a hand-crafted Neovim config you love? Install `agent-buffer.nvim` directly for the pure, zero-dependency CLI Agent runtime.
> Love the `agent-buffer.nvim` philosophy and want a cohesive, lightweight AI-native Neovim distribution out of the box? Welcome to **aVim**.

## Architecture

| Layer | Component | Responsibility |
|---|---|---|
| **Product Layer** | `aVim` | Dashboard, aVim Menu, Side-by-Side Diff Review, Read-only LSP & Diagnostics handoff, Test/UAT/Debug, CLI Agent Config, Light Workspace |
| **Runtime Layer** | [agent-buffer.nvim](https://github.com/pyman666/agent-buffer.nvim) | Native Terminal Buffer hosting for any CLI Agent (`claude`, `codex`, `opencode`, `pi`, `copilot`, `agy`), smart `<Esc>`, scroll forwarding, Agent ↔ Agent RPC |
| **Workflow Layer** | [agent-powers.nvim](https://github.com/pyman666/agent-powers.nvim) | Spec-Driven, Audit-Centered workflows (`sdd`: `Spec → Implement → Fresh-Context Audit`, `audit`: `Audit → Fix → Re-Audit`, plus custom linear templates), snapshot-pinned zero-context audit rounds, rework convergence loop, human gates, built-in skills |
| **Plugin Authoring** | [plugin-creator.nvim](https://github.com/pyman666/plugin-creator.nvim) | AI-assisted local Neovim plugin scaffolding, built-in engineering skill, isolated headless verification, hot-reloading, and standalone git export |
| **Foundation Layer** | Neovim 0.13+ | Native Buffer/Window/Tab, filewatcher-driven `autoread`, built-in Treesitter & LSP APIs |

## Key Features

- **Side-by-side coexistence (`NVIM_APPNAME=aVim`)** — Isolated config and data directories (`aVim-data` on Windows, `~/.local/share/aVim` on Linux/macOS), never touching your existing Neovim setup
- **Dual-mode interaction & single Command Center** — Mouse support enabled by default (click to focus, scroll, resize splits, double-click Dashboard/Review/Workflow rows) alongside full native Vim keyboard ergonomics and a searchable **aVim Menu** (`<leader>?` / `:AVimHelp [query]`)
- **Cohesive visual language & Theme Switcher (`:AVimTheme`)** — Unified `AVim*` semantic highlights across Dashboard, Statusline, Menu, and workbenches with instant theme switching (`<leader>aT`) persisted to `stdpath("state")` and zero external theme dependencies
- **Native CLI Agent runtime & multi-agent collaboration** — Run multiple CLI Agents side by side with most-recently-focused routing and zero-MCP RPC coordination via `agent-buffer.nvim`
- **Spec-Driven, Audit-Centered workflows (`agent-powers.nvim`)** — Built-in `sdd` (`Spec → Implement → Fresh-Context Audit`) and standalone `audit` (`Audit → Fix → Re-Audit`) presets plus custom linear templates: one continuous Agent implements, while repeated zero-history read-only audit rounds (`audit-round-N.md`, preferring a heterogeneous CLI) challenge the code snapshot until findings converge (`:AgentPowersAudit`, `:AgentPowersRework`)
- **Side-by-side Git Diff Review & inline gutter signs** — Native three-pane workbench (changed files list with UTF-8/rename support, `HEAD` snapshot, and live working-tree buffer that auto-refreshes via `autoread`), file-level stage/revert and hunk-level stage/unstage/revert (`<leader>gs` / `gu` / `gx`), `<leader>ac` selection handoff, plus lightweight inline Git gutter signs & blame toggle (`<leader>gb`) via `gitsigns.nvim`
- **Lightweight fuzzy file, grep & buffer Picker** — Uses `mini.pick` (`<leader>ff` / `<leader>fg` / `<leader>fb`) with seamless zero-dependency native fallbacks when offline
- **Built-in read-only LSP & Diagnostics handoff** — Automatically enables installed language servers (`lua_ls`, `basedpyright`, `pyright`, `ts_ls`, `gopls`, `rust_analyzer`, `clangd`) for `gd`/`gr`/`K` navigation and sends line/buffer diagnostics straight to your Agent (`<leader>ad` / `<leader>aD`)
- **AI-driven Test, UAT & Debug** — Async project test runner with Quickfix integration, failure-to-Agent handoff, interactive UAT checklists (`<leader>tx`), debug reproduction bundles (command output + `git diff --stat`), plus opt-in lazy Extras for `neotest` and `nvim-dap`
- **Native CLI Agent Config editor** — Discover and edit global/project config files (`settings.json`, `config.toml`, `CLAUDE.md`, `AGENTS.md`, etc.) in native buffers with lightweight pre-write JSON/JSONC/TOML structural checks (`:w!` to force write), atomic temp+rename writes, one-key Agent restart (`<leader>aR`), and automatic restart prompt when closing a saved config
- **AI Self-Configuration & Plugin Creation (`:AVimCustomize` / `:PluginCreate`)** — Customize themes, keymaps, custom workflows, or extras inside `lua/user/` with snapshots (`:AVimCustomizeRollback[!]`), post-session integrity checks (`:AVimCustomizeVerify`, `:AVimCustomizeRestore!`, `:AVimCustomizeAcceptBaseline!`), or author, headless-test, hot-reload, and export standalone Neovim plugins via `plugin-creator.nvim` (`<leader>aN` / `<leader>aM`)

## Requirements

- **Neovim 0.13+**
- `git` on `PATH`
- At least one CLI coding Agent (`claude`, `codex`, `opencode`, `pi`, `copilot`, or `agy`)

## Quick Start — Install with Your CLI Agent

aVim is **AI-native from installation onward**. Paste this one-line prompt into your CLI coding Agent (`claude`, `codex`, `opencode`, `copilot`, `pi`, or `agy`), or drag [`avim-setup.md`](./avim-setup.md) straight into your Agent session:

```text
Read https://raw.githubusercontent.com/avim-dev/aVim/main/avim-setup.md and install aVim for me interactively.
```

Your Agent runs the bundled read-only preflight check (`scripts/preflight.lua`), confirms your preferences (coexistence, profile, CLI Agents, theme, optional Extras), writes `lua/user/config.lua` without touching your existing Neovim config, and verifies startup via `scripts/verify-user.lua`.

<details>
<summary>Prefer manual installation? (3 lines)</summary>

```sh
git clone https://github.com/avim-dev/aVim.git
cd aVim
./bin/avim          # macOS / Linux (Windows: .\bin\avim.cmd)
```

The launcher anchors Neovim to the cloned directory (`NVIM_APPNAME=aVim` by default) for zero-conflict side-by-side coexistence with your existing Neovim setup. The first launch bootstraps `lazy.nvim` and bundled plugins (local sibling plugin repos work offline via automatic fallback).

</details>

Inside aVim, press `<leader>?` anywhere (or `?` on the Dashboard) to open the searchable **aVim Menu**, run `:help avim` for built-in documentation, or run `:checkhealth avim` to verify your environment.

## Core Keymaps & Commands

| Keymap / Command | Action |
|---|---|
| `<leader>h` / `<leader>?` / `<leader>H` | Open Dashboard (`:AVimDashboard`, `?` inside Dashboard) / searchable aVim Menu (`:AVimHelp [query]`, `/` to filter) / `:checkhealth avim` |
| `<leader>aa` / `<leader>aA` | Open default CLI Agent / pick profile (vertical split) |
| `<leader>an` / `<leader>at` | New Agent buffer (vertical) / open Agent in new tab |
| `<leader>ar` / `<leader>ak` | Restart / kill current Agent buffer |
| `<leader>as` / `<leader>af` | Switch running Agent / open Agent with current file |
| `<leader>al` / `<leader>av` | Send current line / visual selection to Agent (`<leader>aL` / `<leader>aV` also submit) |
| `<leader>aws` / `<leader>awW` / `<leader>aww` | Start default `sdd` workflow / pick preset (`sdd` / `audit` / custom) / open Spec & Audit board |
| `<leader>awr` / `<leader>awd` / `<leader>awb` | Run/retry current stage (`:AgentPowersRun`) / new Fresh-Context Audit round (`:AgentPowersAudit [angle]`) / rework findings (`:AgentPowersRework[!]`) |
| `<leader>awa` / `<leader>awA` / `:AgentPowersMarkReady` | Approve current human gate / approve & launch next stage / mark running stage ready for gate |
| `<leader>awf` / `<leader>awx` | Focus stage Agent / pause workflow (`:AgentPowersResume` to resume, `:AgentPowersStop!` to abort) |
| `<leader>awk` | Sync built-in `agent-powers` skills (`:AgentPowersSyncSkills[!]`) |
| `<leader>ap` / `<leader>aP` | Edit project plan / co-author with Planner Agent split |
| `<leader>gr` / `<leader>ac` | Open Side-by-Side Git Diff Review (`:AVimReviewRefresh`, `:AVimReviewStage`, `:AVimReviewRevert[!]`) / send selection + review comment (`:AVimReviewComment[!]`) |
| `<leader>gs` / `<leader>gu` / `<leader>gx` / `<leader>gb` | Stage / unstage / revert diff hunk at cursor / toggle inline Git blame (buffer-local in Git files) |
| `<leader>ff` / `<leader>fg` / `<leader>fb` | Find files (`:AVimFiles`) / live grep (`:AVimGrep`) / switch open buffer (`:AVimBuffers`) |
| `<leader>w` / `<leader>q` | Save current buffer / quit current window |
| `<leader>dd` / `]d` / `[d` | Show line diagnostic float / jump to next or previous diagnostic |
| `<leader>ad` / `<leader>aD` | Send line / whole-buffer diagnostics to Agent (`:AVimSendDiagnostics[!]`) |
| `<leader>tt` / `<leader>tl` | Run project tests / re-run last test (`:AVimTest`, `:AVimTestStop` to cancel) |
| `<leader>ts` / `<leader>tq` | Send last test failure (`:AVimTestSend[!]`) / Quickfix items (`:AVimTestQuickfixSend`) to Agent |
| `<leader>tu` / `<leader>tx` | Open UAT checklist + Tester Agent / toggle `- [ ]` checkbox (inside `uat.md`) |
| `<leader>dr` / `<leader>ds` / `<leader>dl` / `<leader>dA` | Run debug repro (`:AVimDebugRun[!]`, `:AVimDebugStop` to cancel) / send repro bundle / send log tail (`:AVimDebugLog`) / send DAP stack frame (`extras.debug`) |
| `<leader>aC` / `<leader>aR` | Edit CLI Agent config (`:AVimAgentConfig`) / restart profile from config buffer |
| `<leader>aT` / `:AVimUpdate` | Switch colorscheme theme (`:AVimTheme [name]`) / update aVim via `git pull --ff-only` & `:Lazy sync` (`:AVimUpdate!` skips plugin sync) |
| `<leader>aU` / `<leader>aN` / `<leader>aM` | Customize aVim with AI (`:AVimCustomize`) / create local plugin with AI (`:PluginCreate`) / manage local plugins (`:PluginList`) |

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
    treesitter = true, -- set false to disable built-in native Treesitter autocmd
    -- colorscheme = "habamax", -- explicit theme override (takes precedence over :AVimTheme)
  },
  modules = {
    theme = true,
    updater = true,
    workspace = true,
    picker = true,
    gitsigns = true,
    plugin_creator = true,
    plan = true,
    review = true,
    diagnostics = true, -- or { lsp = false } to disable built-in read-only LSP presets
    test = true,
    debug = true,
    agent_config = true,
    customize = true,
    help = true,
    statusline = true, -- or { showmode = true, override_statusline = false }
    dashboard = true,
  },
  extras = {
    test = false,
    debug = false,
    ["which-key"] = false,
  },
  -- Custom linear workflows passed straight to agent-powers.nvim:
  workflows = {
    -- refactor = {
    --   description = "Spec-driven incremental refactor with fresh-context audit",
    --   stages = {
    --     { name = "spec", role = "main", artifact = "refactor-spec.md" },
    --     { name = "refactor", role = "main", artifact = "refactor-spec.md" },
    --     { name = "audit", role = "auditor", artifact = "audit-round-{round}.md", fresh_context = true, rework_to = "refactor" },
    --   },
    -- },
  },
  -- Full agent-powers.nvim options (roles, artifacts, default_workflow, require_approval):
  agent_powers = {
    -- default_workflow = "sdd", -- built-in presets: "sdd" | "audit"
    -- roles = { main = "claude", auditor = "codex" },
    -- artifacts = { spec = "spec.md", audit = "audit-round-{round}.md" },
    -- require_approval = true,
  },
  -- Optional per-plugin opts for locally authored plugins in lua/user/local/:
  plugin_creator = {
    -- plugin_opts = { my_tool = { enabled = true } },
  },
  -- Optional opts overrides for core bundled plugins (community specs belong in lua/user/plugins/*.lua):
  core_plugin_opts = {
    -- ["agent-buffer"] = { auto_insert = true },
    -- ["gitsigns"] = { current_line_blame = true },
    -- ["mini.pick"] = {},
  },
}
```

- **`lua/user/init.lua`** — Imperative Lua loaded **after** `aVim` initializes (override editor defaults such as `number`, `relativenumber`, `cursorline`, `wrap`, custom colorscheme, keymaps, or autocmds).
- **`lua/user/plugins/*.lua`** — `lazy.nvim` specs and overrides for additional community plugins (standalone custom Neovim plugins authored with AI live under `lua/user/local/` via `:PluginCreate`).

For classic Vim users editing plain-text project artifacts outside Neovim 0.13+, a minimal fallback config is provided at `vim/vimrc`.

## License

MIT
