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
It treats CLI coding Agents as first-class citizens inside native Neovim buffers, pairs them with a
human-in-the-loop workflow toolkit (**SDD**, **Fresh-Context Audit**, and **LLM Wiki**), and focuses editor investment on **planning, verification, code review, testing, and debugging**
— making Agent-written code easier to verify, review, and trust, while remaining accessible to newcomers and preserving full native Neovim power for veterans.

> **Born out of [agent-buffer.nvim](https://github.com/dusk1644/agent-buffer.nvim).**
> Already have a hand-crafted Neovim config you love? Install `agent-buffer.nvim` directly for the pure, zero-dependency CLI Agent runtime.
> Love the `agent-buffer.nvim` philosophy and want a cohesive, lightweight AI-native Neovim distribution out of the box? Welcome to **aVim**.

## Architecture

| Layer | Component | Responsibility |
|---|---|---|
| **Product Layer** | `aVim` | Dashboard, aVim Menu, Side-by-Side Diff Review, Read-only LSP & Diagnostics handoff, Test/UAT/Debug, CLI Agent Config, Light Workspace |
| **Runtime Layer** | [agent-buffer.nvim](https://github.com/dusk1644/agent-buffer.nvim) | Native Terminal Buffer hosting for any CLI Agent (`claude`, `codex`, `opencode`, `pi`, `copilot`, `agy`), smart `<Esc>`, scroll forwarding, Agent ↔ Agent RPC |
| **Workflow Layer** | [agent-powers.nvim](https://github.com/dusk1644/agent-powers.nvim) | Built-in linear workflows (**`sdd`**: `Spec → Implement → Fresh-Context Audit`, **`audit`**: `Audit → Fix → Re-Audit`, **`wiki`**: `Ingest → Query → Blind Lint` compounding LLM Wiki, plus custom linear templates), state-isolated blind audit rounds, rework convergence loop, human gates, built-in skills |
| **Plugin Authoring** | [plugin-creator.nvim](https://github.com/dusk1644/plugin-creator.nvim) | AI-assisted local Neovim plugin scaffolding, built-in engineering skill, isolated headless verification, hot-reloading, and standalone git export |
| **Foundation Layer** | Neovim 0.13+ | Native Buffer/Window/Tab, filewatcher-driven `autoread`, built-in Treesitter & LSP APIs |

## Key Features

- **Zero-conflict coexistence (`NVIM_APPNAME=aVim`)** — Isolated config and data directories (`aVim-data` on Windows, `~/.local/share/aVim` on Linux/macOS) without touching your existing Neovim setup
- **Mouse + keyboard ergonomics & aVim Menu** — Full mouse support (click, scroll, resize splits, double-click Dashboard, Review sidebar, and Workflow rows) alongside native Vim keys and a searchable **aVim Menu** (`<leader>?`)
- **Curated default taste & semantic theming (`:AVimTheme`)** — Ships with [loong.nvim](https://github.com/dusk1644/loong.nvim) (`loong` / `loong-blade` / `loong-paper`, falling back to `habamax` offline) plus unified `AVim*` highlights across Dashboard, Statusline, Menu, and workbenches with instant persisted theme switching (`<leader>aT`)
- **Native CLI Agent runtime & multi-agent routing** — Run multiple CLI Agents side by side with most-recently-focused routing and zero-MCP RPC coordination via `agent-buffer.nvim`
- **SDD, Fresh-Context Audit & LLM Wiki workflows (`agent-powers.nvim`)** — *Specify deeply. Implement continuously. Audit independently.* Built-in `sdd`, `audit`, and `wiki` (compounding LLM Wiki for personal Vim-as-Obsidian vaults or project knowledge bases replacing stateless RAG) presets plus custom linear templates, with state-isolated blind audits (`audit_storage = "state"`) and evidence-based human gates
- **Side-by-side Git Diff Review & inline signs** — Three-pane workbench (UTF-8/rename-safe changed files list with `+N/-M` change scale, `HEAD` snapshot, live `autoread` working-tree buffer) with file/hunk stage & revert, file-level (`c`) and selection (`<leader>ac`) comment handoff, plus lightweight gutter signs & blame toggle via `gitsigns.nvim`
- **Lightweight Picker & read-only LSP** — Fuzzy files, grep, and buffers via `mini.pick` (with zero-dependency native fallbacks) plus auto-enabled read-only LSP navigation (`gd`/`gr`/`K`) and diagnostic-to-Agent handoff (`<leader>ad`/`<leader>aD`)
- **AI-driven Test, UAT & Debug** — Async test runner with Quickfix integration, failure handoff, interactive `uat.md` checklists, debug repro bundles (output + `git diff --stat`), plus opt-in lazy Extras for `neotest` and `nvim-dap`
- **Native CLI Agent Config editor** — Edit global/project CLI configs (`settings.json`, `config.toml`, `CLAUDE.md`, `AGENTS.md`) via native `:write` with pre-write JSON/JSONC structural checks (`:w!` to override) and one-key or on-close Agent restart
- **AI Self-Configuration & Plugin Authoring** — Customize themes, keymaps, workflows, or extras inside `lua/user/` with snapshots, rollback, and integrity verification (`:AVimCustomize`), or scaffold, headless-test, hot-reload, and export standalone local plugins via `plugin-creator.nvim` (`:PluginCreate`)

## Requirements

- **Neovim 0.13+** *(older Neovim versions emit a startup warning and run in degraded mode)*
- `git` on `PATH`
- At least one CLI coding Agent (`claude`, `codex`, `opencode`, `pi`, `copilot`, or `agy`)

## Quick Start — Install with Your CLI Agent

aVim is **AI-native from installation onward**. Paste this one-line prompt into your CLI coding Agent (`claude`, `codex`, `opencode`, `copilot`, `pi`, or `agy`), or drag [`avim-setup.md`](./avim-setup.md) straight into your Agent session:

```text
Read https://raw.githubusercontent.com/avim-dev/aVim/main/avim-setup.md and install aVim for me interactively.
```

Your Agent runs the bundled read-only preflight (`scripts/preflight.lua`), confirms your setup preferences from [`avim-setup.md`](./avim-setup.md), writes `lua/user/config.lua` without touching your existing Neovim config, and verifies startup via `scripts/verify-user.lua`.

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

Press `<leader>?` anywhere to search and trigger any action inside aVim. The essentials below cover 90% of daily flow:

| Keymap | Everyday Action |
|---|---|
| `<leader>?` / `<leader>h` | Searchable **aVim Menu** (`:AVimHelp`) / open Dashboard (`:AVimDashboard`) |
| `<leader>aa` / `<M-a>` | Toggle **Split (Agent + File/Review)** ↔ **File/Review-only** (`<M-a>` works in Terminal Mode) |
| `<leader>az` / `<leader>aj` | Zoom **Agent-only** ↔ restore split / jump focus between Agent and File/Review |
| `<leader>av` / `<leader>al` | Send visual selection / current line to Agent (`<leader>aV` / `<leader>aL` also submit) |
| `<leader>aws` / `<leader>aww` | Start `sdd` Spec & Audit workflow / open workflow status board |
| `<leader>gr` / `<leader>ac` | Open Side-by-Side Git Diff Review / send selection + review comment to Agent |
| `<leader>ff` / `<leader>fg` | Fuzzy find files (`:AVimFiles`) / live grep (`:AVimGrep`) |
| `<leader>tt` / `<leader>ad` | Run project tests (`:AVimTest`) / send line diagnostics to Agent (`<leader>aD` for whole buffer) |
| `<leader>aT` / `<leader>aU` | Switch theme (`:AVimTheme`) / customize aVim with AI (`:AVimCustomize`) |

<details>
<summary>Full Keymaps & Commands Reference (grouped by workflow)</summary>

### Agent Workspace

| Keymap / Command | Action |
|---|---|
| `<leader>aa` / `<M-a>` | Toggle Split (Agent + File/Review) ↔ File/Review-only (keeps Agent running in background) |
| `<leader>az` / `<leader>aj` | Zoom Agent-only ↔ restore split / jump focus between Agent and File/Review |
| `]a` / `[a` / `<leader>aS` | Cycle next / previous running Agent / split side-by-side with another running Agent |
| `<leader>aA` / `<leader>an` / `<leader>at` | Pick CLI Agent profile / new Agent buffer (vertical) / open Agent in new tab |
| `<leader>as` / `<leader>am` / `<leader>af` | Switch running Agent / message chosen Agent (or selection + message) / open with current file |
| `<leader>ar` / `<leader>ak` | Restart / kill current Agent buffer |
| `<leader>al` / `<leader>av` | Send current line / visual selection to Agent (`<leader>aL` / `<leader>aV` also submit) |

### Spec & Audit Workflow (`agent-powers.nvim`)

| Keymap / Command | Action |
|---|---|
| `<leader>aws` / `<leader>awW` / `<leader>aww` | Start default `sdd` workflow / pick preset (`sdd` / `audit` / `wiki` / custom) / open Workflow status board |
| `<leader>awr` / `<leader>awd` / `<leader>awb` | Run/retry stage (`:AgentPowersRun`) / new Fresh-Context Audit (`:AgentPowersAudit [angle]`) / rework findings (`:AgentPowersRework[!]`) |
| `<leader>awa` / `<leader>awA` / `:AgentPowersMarkReady[!]` | Approve human gate / approve & launch next stage / verify evidence & open gate (`!` records forced override) |
| `<leader>awf` / `<leader>awx` | Focus stage Agent / pause workflow (`:AgentPowersResume` to resume, `:AgentPowersStop!` to abort) |
| `<leader>awk` | Sync built-in `agent-powers` skills (`:AgentPowersSyncSkills[!]`) |
| `<leader>awe` / `<leader>awE` | Edit project `spec.md` (`:AVimSpec`) / co-author `spec.md` with Agent split (`:AVimSpecAgent`) |

### Diff Review & Git

| Keymap / Command | Action |
|---|---|
| `<leader>gr` / `<leader>ac` | Open Side-by-Side Git Diff Review / send selection + review comment (`:AVimReviewComment[!]`) |
| `:AVimReviewFileComment[!] [msg]` | Send file-level architecture or style review comment to Agent (sidebar: `c`) |
| `:AVimReviewRefresh[!]` / `:AVimReviewClose` | Refresh Diff Review file list (`!` re-anchors cwd) / close Review tab |
| `:AVimReviewStage` / `:AVimReviewRevert[!]` | Stage / revert reviewed file |
| `<leader>gs` / `<leader>gu` / `<leader>gx` | Stage / unstage / revert diff hunk at cursor (saved Git files) |
| `<leader>gb` | Toggle inline Git blame (buffer-local via `gitsigns.nvim`) |

### Search, Editor & Diagnostics

| Keymap / Command | Action |
|---|---|
| `<leader>ff` / `<leader>fg` / `<leader>fb` | Find files (`:AVimFiles`) / live grep (`:AVimGrep`) / switch open buffer (`:AVimBuffers`) |
| `<leader>w` / `<leader>q` | Save current buffer / quit current window |
| `<leader>dd` / `]d` / `[d` | Show line diagnostic float / jump to next or previous diagnostic |
| `<leader>ad` / `<leader>aD` | Send line / whole-buffer diagnostics to Agent (`:AVimSendDiagnostics[!]`) |

### Test, UAT & Debug

| Keymap / Command | Action |
|---|---|
| `<leader>tt` / `<leader>tl` | Run project tests (`:AVimTest`, `:AVimTestStop` to cancel) / re-run last test |
| `<leader>ts` / `<leader>tq` | Send last test failure (`:AVimTestSend[!]`) / Quickfix items (`:AVimTestQuickfixSend`) to Agent |
| `<leader>tu` / `<leader>tx` | Open UAT checklist + Tester Agent / toggle `- [ ]` checkbox (inside `uat.md`) |
| `<leader>tn/tf/tS/to` | Opt-in `extras.test` Neotest runner (nearest / file / summary / output) |
| `<leader>dr` / `<leader>ds` / `<leader>dl` | Run debug repro (`:AVimDebugRun[!]`, `:AVimDebugStop`) / send repro bundle / send log tail (`:AVimDebugLog`) |
| `<leader>db/du/dA` | Opt-in `extras.debug` DAP (breakpoint / UI / send stack frame to Agent) |

### Customization, Plugins & System

| Keymap / Command | Action |
|---|---|
| `<leader>h` / `<leader>?` / `<leader>H` | Open Dashboard (`:AVimDashboard`) / searchable aVim Menu (`:AVimHelp [query]`) / `:checkhealth avim` |
| `<leader>aC` / `<leader>aR` | Edit CLI Agent config (`:AVimAgentConfig`) / restart profile from config buffer |
| `<leader>aT` / `:AVimProject` / `:AVimUpdate` | Switch theme (`:AVimTheme [name]`) / switch workspace / pull latest & `:Lazy sync` (`:AVimUpdate!` skips sync) |
| `<leader>aU` / `:AVimCustomizeEdit` / `:AVimCustomizeVerify` | Customize aVim with AI (`:AVimCustomize`) / open `lua/user/init.lua` / verify `lua/user/` |
| `:AVimCustomizeRollback[!]` / `:AVimCustomizeRestore!` | Roll back `lua/user/` (`!` undoes) / restore core files via git |
| `<leader>aN` / `<leader>aM` | Create local plugin (`:PluginCreate`) / manage local plugins (`:PluginList`) |

</details>

## Customization

All personal customizations live inside `lua/user/` (ignored by git, never touching core `lua/avim/`):

- **`lua/user/config.lua`** — Declarative config table loaded **before** `aVim` initializes (`options`, `modules`, `extras`, `lazy`, `workflows`, `agent_powers`, `plugin_creator`, `core_plugin_opts`). Common tweaks take a few lines (or ask `:AVimCustomize`):

```lua
-- lua/user/config.lua
return {
  options = { relativenumber = false }, -- any vim.opt key + aVim specials
  extras = { ["which-key"] = true },    -- opt-in: test, debug, which-key
  agent_powers = { roles = { main = "claude", auditor = "codex" } },
}
```

<details>
<summary>Full <code>lua/user/config.lua</code> reference (all options, module toggles, workflows & plugin opts)</summary>

```lua
-- lua/user/config.lua
return {
  options = {
    -- mapleader = " ", -- set leader key before core keymaps and plugins load
    -- maplocalleader = "\\", -- set localleader before plugins load
    mouse = true, -- set false to disable mouse support (or a Vim mouse string like "nv")
    clipboard = true, -- set false to disable system clipboard sync (or a string like "unnamed")
    clear_search_on_esc = true, -- set false to leave <Esc> unmapped in Normal mode
    treesitter = true, -- set false to disable built-in native Treesitter autocmd
    -- colorscheme = "habamax", -- explicit theme override (takes precedence over :AVimTheme)
  },
  -- Core foundation (options, keymaps, lazy, agent) is always active; toggle product modules below:
  modules = {
    theme = true,
    updater = true,
    workspace = true,
    picker = true,
    gitsigns = true,
    plugin_creator = true,
    spec = true,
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
  -- Optional lazy.nvim setup() option overrides:
  -- lazy = {},
  -- Custom linear workflows passed straight to agent-powers.nvim:
  workflows = {
    -- refactor = {
    --   description = "Spec-driven incremental refactor with fresh-context audit",
    --   stages = {
    --     { name = "spec", role = "main", artifact = "refactor-spec.md" },
    --     { name = "refactor", role = "main", artifact = "refactor-spec.md" },
    --     { name = "audit", role = "auditor", artifact = "audit-round-{round}.md", fresh_context = true, rework_stage = "refactor" },
    --   },
    -- },
  },
  -- Full agent-powers.nvim options (truth docs, blind audit brief, audit_storage, roles, artifacts, default_workflow, require_approval):
  agent_powers = {
    -- default_workflow = "sdd", -- built-in presets: "sdd" | "audit" | "wiki"
    -- audit_storage = "state", -- "state" (isolated outside repo) or "project"
    -- docs = { "README.md", "product.md", "AGENTS.md", "checklist.md" }, -- nil = auto-discover Markdown truth docs
    -- audit_brief = "Prioritize elegance, simplicity, and architectural restraint. Be objective and critical.",
    -- roles = { main = "claude", auditor = "codex" },
    -- artifacts = { spec = "spec.md", audit = "audit-round-{round}.md", wiki_log = "wiki/log.md", wiki_index = "wiki/index.md" },
    -- require_approval = true,
  },
  -- Optional per-plugin opts for locally authored plugins in lua/user/local/:
  plugin_creator = {
    -- plugin_opts = { my_tool = { enabled = true } },
  },
  -- Optional opts overrides for core bundled plugins (community specs belong in lua/user/plugins/*.lua):
  core_plugin_opts = {
    -- ["loong"] = { mode = "colorscheme", variant = "default" },
    -- ["agent-buffer"] = { auto_insert = true },
    -- ["gitsigns"] = { current_line_blame = true },
    -- ["mini.pick"] = {},
  },
}
```

</details>

- **`lua/user/init.lua`** — Imperative Lua loaded **after** `aVim` initializes (advanced keymaps, custom autocmds, or dynamic plugin hooks; standard `vim.opt` toggles like `number`, `relativenumber`, `cursorline`, or `wrap` can be set declaratively in `lua/user/config.lua`'s `options` table or here).
- **`lua/user/plugins/*.lua`** — `lazy.nvim` specs and overrides for additional community plugins (standalone custom Neovim plugins authored with AI live under `lua/user/local/` via `:PluginCreate`).

For classic Vim users editing plain-text project artifacts outside Neovim 0.13+, a minimal fallback config is provided at `vim/vimrc`.

## License

MIT
