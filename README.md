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

## Why aVim — Not Another Agent Control Plane

Many tools calling themselves "ADEs" are really **Agent Control Planes** or **chat wrappers** over Codex / Claude Code: they put task boards, worktrees, or chat cards around an Agent, yet leave you jumping back to a real editor the moment you need to trace a call chain, review a complex diff, or take over by hand.

**aVim takes the opposite stance: the editor is still the environment, and Agents are native citizens inside it.** No heavy desktop shell, no chat-protocol wrapper, no bloated IDE plugin stack — just Neovim 0.13+ running any CLI Agent unmodified in a real terminal buffer, purpose-built around planning (SDD), code navigation, side-by-side Diff Review, physical fresh-context blind audits, and Test/Debug handoff.

| | **aVim** | **[Orca](https://github.com/stablyai/orca)** | **[Herdr](https://github.com/ogulcancelik/herdr)** | **[Codex](https://github.com/openai/codex) / Chat Shells** | **[LazyVim](https://github.com/LazyVim/LazyVim)** |
|---|---|---|---|---|---|
| **Category** | Editor-first ADE | Desktop Agent Control Plane | Agent terminal multiplexer | Vendor desktop / chat wrapper | Traditional Neovim distro |
| **Code reading & editing** | Native Neovim 0.13+ (Treesitter, read-only LSP, Diff Review, Quickfix) | Diff & file preview (not a full editor) | None built in (bring your own editor) | Diff / preview cards (not a code editor) | Full IDE authoring stack (completion, linters, formatters) |
| **Agent runtime** | Unmodified CLI TUI in terminal buffers + zero-MCP RPC (any CLI) | Multi-CLI orchestration, worktrees & bots | Native CLI TUIs in persistent Rust PTYs | Locked to specific vendor SDK / chat UI | Opt-in community AI plugins |
| **Footprint & focus** | Single lightweight Neovim process; SDD + blind audit + verification | Heavy desktop workbench; async & remote task management | Lightweight client-server mux; session persistence | Standalone desktop app; single-vendor chat flow | Large plugin bundle; human typing speed |

## Architecture

| Layer | Component | Responsibility |
|---|---|---|
| **Product Layer** | `aVim` | Dashboard, aVim Menu, Side-by-Side Diff Review, Read-only LSP & Diagnostics handoff, Test/UAT/Debug, CLI Agent Config, Light Workspace |
| **Runtime Layer** | [agent-buffer.nvim](https://github.com/dusk1644/agent-buffer.nvim) | Native Terminal Buffer hosting for any CLI Agent (`claude`, `codex`, `opencode`, `pi`, `copilot`, `agy`), smart `<Esc>`, scroll forwarding, Agent ↔ Agent RPC |
| **Workflow Layer** | [agent-powers.nvim](https://github.com/dusk1644/agent-powers.nvim) | Native CLI Skill workflows (**`sdd`**, **`audit`**, **`wiki`**), 3-pane Role Composer (`preset` multi-Agent team / `simple` solo), `fresh = true` state-isolated blind audits, and live-linked bundled skills (`sdd`, `audit`, `wiki`, `engineering-principles`, `buffer`) |
| **Plugin Authoring** | [plugin-creator.nvim](https://github.com/dusk1644/plugin-creator.nvim) | AI-assisted local Neovim plugin scaffolding, built-in engineering skill, isolated headless verification, hot-reloading, and standalone git export |
| **Foundation Layer** | Neovim 0.13+ | Native Buffer/Window/Tab, filewatcher-driven `autoread`, built-in Treesitter & LSP APIs |

## Key Features

- **Zero-conflict coexistence (`NVIM_APPNAME=aVim`)** — Isolated config and data directories (`aVim-data` on Windows, `~/.local/share/aVim` on Linux/macOS) without touching your existing Neovim setup
- **Mouse + keyboard ergonomics & aVim Menu** — Full mouse support (click, scroll, resize splits, double-click Dashboard, Review sidebar, and Workflow rows) alongside native Vim keys and a searchable **aVim Menu** (`<leader>?`)
- **Curated default taste & semantic theming (`:AVimTheme`)** — Ships with [loong.nvim](https://github.com/dusk1644/loong.nvim) defaulting to the **只此青綠** (`song`) sub-theme (`loong` / `loong-blade` / `loong-paper`, falling back to `habamax` offline) plus unified `AVim*` highlights across Dashboard, Statusline, Menu, and workbenches with instant persisted theme switching (`<leader>uC`)
- **Native CLI Agent runtime & multi-agent routing** — Run multiple CLI Agents side by side with most-recently-focused routing and zero-MCP RPC coordination via `agent-buffer.nvim`
- **SDD, Fresh-Context Audit & LLM Wiki workflows (`agent-powers.nvim`)** — *Specify deeply. Implement continuously. Audit independently.* Native CLI Skill workflows (`sdd`, `audit`, and Git-backed `wiki`) launched in dedicated tabs with Pane Groups and Live Docs preview (`spec.md` / `AGENTS.md` / `README.md`), `submit = false` human-in-the-loop prefill, heterogeneous `fresh = true` blind audits, and state-isolated audit reports (`audit_storage = "state"`)
- **Side-by-side Git Diff Review & inline signs** — Three-pane workbench (UTF-8/rename-safe changed files list with `+N/-M` change scale, `HEAD` snapshot, live `autoread` working-tree buffer) with file/hunk stage & revert, file-level (`c`) and selection (`<leader>amc`) comment handoff, plus lightweight gutter signs & blame toggle via `gitsigns.nvim`
- **Sidebar File Tree, Lightweight Picker & read-only LSP** — Toggleable sidebar tree (`<leader>ue`, `nvim-tree.lua` with crisp Unicode guides & Git status), fuzzy files/grep/buffers via `mini.pick` (with zero-dependency native fallbacks), plus auto-enabled read-only LSP navigation (`gd`/`gr`/`K`) and diagnostic-to-Agent handoff (`<leader>amd`)
- **AI-driven Test, UAT & Debug** — Async test runner with Quickfix integration, failure handoff, interactive `uat.md` checklists, debug repro bundles (output + `git diff --stat`), plus opt-in lazy Extras for `neotest` and `nvim-dap`
- **Native CLI Agent Config editor** — Edit global/project CLI configs (`settings.json`, `config.toml`, `CLAUDE.md`, `AGENTS.md`) via native `:write` with pre-write JSON/JSONC structural checks (`:w!` to override) and one-key or on-close Agent restart
- **AI Self-Configuration & Plugin Authoring** — Customize themes, keymaps, workflows, or extras inside `lua/user/` with snapshots, rollback, and integrity verification (`:AVimCustomize`), or scaffold, headless-test, hot-reload, and export standalone local plugins via `plugin-creator.nvim` (`:PluginCreate`)

## Requirements

- **Neovim 0.13+** *(older Neovim versions emit a startup warning and run in degraded mode)*
- `git` on `PATH`
- At least one CLI coding Agent (`claude`, `codex`, `opencode`, `pi`, `copilot`, or `agy`)
- **Nerd Font** *(recommended for UI & file-tree icons; if unavailable, set `vim.g.have_nerd_font = false` in `lua/user/init.lua` to use plain Unicode glyphs)*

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
| `<leader>?` / `<leader>h` / `<C-/>` | **Help** (`:AVimHelp`) / **Dashboard** (`:AVimDashboard`, exits layout) / Toggle terminal |
| `<leader>c` / `<leader>A` / `<leader>W` | **Mode Layouts**: **Coding** (`:AVimCode`, tree + editor + agent) / **Agent** (`:AVimAgentMode`, list + chat) / **Workflow** (`:AVimWorkflowMode`, list + SDD/Audit/Wiki) |
| `<leader>aa` / `<M-a>` | **Open default Agent** in right vertical split (`<M-a>` toggles from Terminal Mode) |
| `<leader>av` / `<leader>as` / `<leader>at` / `<leader>af` | 3-key chord `<leader>a{v,s,t,f}{c,x,o,a,g,p}` (`c` claude, `x` codex, `o` opencode, `a` agy, `g` copilot, `p` pi, or repeat letter for default) in vertical split / horizontal split / new tab / chat with current file |
| `<leader>am` (`f` / `l` / `v` / `c` / `d` / `m`) | **Send to Agent**: file / line / selection / review comment / diagnostics / custom message |
| `<leader>pp` / `<leader>p` (`s`/`S` · `a`/`A` · `w`/`W`) | **Workflow**: Role Presets (`pp`), SDD Preset/Fast (`ps`/`pS` + live docs), Audit Preset/Fast (`pa`/`pA`), Wiki Bot/Init (`pw`/`pW`) |
| `<leader><space>` / `<leader>sg` / `<leader>gr` / `<leader>tt` | Find files (`<leader>ff`) / Grep project / Side-by-Side Git Diff Review / Run tests (`:AVimTest`) |
| `<leader>S` (`S`/`p`/`c`/`m`/`u`/`U`/`h`) · `<leader>u` (`C`/`l`/`e`/`n`/`w`/`d`) | **Settings Center** (`:AVimSettings`) & configs · **UI & Loong** (`:AVimTheme`, `<leader>ul*` Loong submenu) |

<details>
<summary>Full Keymaps & Commands Reference (grouped by workflow)</summary>

### Agent Workspace (`<leader>a*`)

| Keymap / Command | Action |
|---|---|
| `<leader>aa` / `<M-a>` | **Open default Agent** in right vertical split (toggle hide/show without killing process) |
| `<leader>av` / `<leader>as` / `<leader>at` / `<leader>af` | 3-key chord `<leader>a{v,s,t,f}{c,x,o,a,g,p}` (`c` claude, `x` codex, `o` opencode, `a` agy, `g` copilot, `p` pi, or repeat letter for default) in vertical split / horizontal split / new tab / chat with current file |
| `<leader>amf` / `<leader>aml` / `<leader>amv` / `<leader>amm` | Chat with current file / current line / visual selection / custom message |
| `<leader>amc` / `<leader>amd` | Chat with review comment / line diagnostics |
| `<leader>A` / `<leader>al` / `]a` / `[a` / `:AgentBufferRestart` / `:AgentBufferKill` | Enter **Agent layout** (`:AVimAgentMode`) / toggle Agent List (`:AVimAgentDock`, `d` set `MAIN`, `m` assign Role — persisted to `stdpath("state")/avim/roles.json` & exported as `AVIM_ROLES_FILE` / `AVIM_ROLE_*`) / cycle running Agents / restart / kill current Agent |

### Workflows: SDD, Blind Audit & LLM Wiki (`<leader>p*`)

| Keymap / Command | Action |
|---|---|
| `<leader>W` / `<leader>pp` / `<leader>pl` | Enter **Workflow layout** (`:AVimWorkflowMode`) / **Workflow Role Presets** (3-pane float for **SDD, Audit & Wiki**) / toggle **Workflow List** (`:AVimWorkflowDock`) |
| `<leader>ps` / `<leader>pS` | **SDD** (Preset multi-Agent) / **SDD Fast** (solo Agent) — Left Agent Pane Group + Right Live Docs Preview (`spec.md` / `AGENTS.md` / `README.md`) |
| `<leader>pa` / `<leader>pA` | **Audit** (Preset multi-Agent) / **Audit Fast** (solo blind audit) — dedicated tab with isolated `fresh = true` Agent Pane Group |
| `<leader>pw` / `<leader>pW` | **Wiki Bot** (File Tree + Agent Q&A / `git diff` sync) / **Wiki Init** (scaffold `raw/`, `wiki/`, `INDEX.md` + `git init`) |
| `]g` / `[g` / `<M-]>` / `<M-[>` / `z` | Cycle panes inside a **Pane Group** (or click Winbar pills) / expand-collapse group split (`<leader>gz`) |
| `:AgentPowersPresets` / `:AgentPowersLaunch` / `:AgentPowersLinkSkills` / `:AgentPowersSyncSkills` / `:AVimSpec` / `:AVimSpecAgent` | Direct workflow, skill sync & `spec.md` commands |

### Diff Review & Git (`<leader>g*`)

| Keymap / Command | Action |
|---|---|
| `<leader>gr` / `<leader>amc` | Open Side-by-Side Git Diff Review / send selection + review comment (`:AVimReviewComment[!]`) |
| `:AVimReviewFileComment[!] [msg]` | Send file-level architecture or style review comment to Agent (sidebar: `c`) |
| `:AVimReviewRefresh[!]` / `:AVimReviewClose` | Refresh Diff Review file list (`!` re-anchors cwd) / close Review tab |
| `:AVimReviewStage` / `:AVimReviewRevert[!]` | Stage / revert reviewed file |
| `<leader>gs` / `<leader>gu` / `<leader>gx` | Stage / unstage / revert diff hunk at cursor (saved Git files) |
| `<leader>gb` | Toggle inline Git blame (buffer-local via `gitsigns.nvim`) |

### Files, Search, Buffers, Windows, Tabs & Terminal (LazyVim-aligned)

| Keymap / Command | Action |
|---|---|
| `<C-/>` / `<leader>ft` / `<leader>c` / `<leader>ue` | Toggle persistent bottom terminal (`<Esc><Esc>` normal mode, `q` hide, `<C-h/j/k/l>` jump panes) / **Coding** (`:AVimCode`) / toggle file tree (`:AVimExplorer`, `h`/`l` folders, `?` keymaps) |
| `<leader><space>` / `<leader>ff` / `<leader>fr` / `<leader>fn` / `<leader>fb` / `<leader>fp` | Find files / recent files / new file / buffers / switch project (`:AVimConfigFiles` for aVim config) |
| `<leader>sg` / `<leader>sw` / `<leader>sb` / `<leader>sh` / `<leader>sk` / `<leader>sd` | Grep project / search word / buffer lines / help pages / keymaps / diagnostics (`:AVimCommands` / `:AVimCommandHistory` / `:AVimHighlights`) |
| `<S-h>` / `<S-l>` / `[b` / `]b` / `<leader>bb` / `<leader>bn` / `<leader>bw` / `<leader>bd` / `<leader>bo` | Prev / next / switch other / new / save / close / close other file buffers |
| `<C-h/j/k/l>` / `<C-Arrow>` / `<leader>-` / `<leader>\|` / `<leader>w-`/`w\|`/`wd`/`wo`/`w=`/`wm` | Focus / resize / split / close / equalize / maximize windows |
| `<leader><tab><tab>` / `<leader><tab>d` / `<leader><tab>]` / `<leader><tab>[` / `<leader><tab>o` / `<leader>ql` / `<leader>qc` / `<leader>qq` | Tabs (new/close/next/prev/only) / exit layout (`:AVimModeExit`) / close pane or buffer / quit aVim |
| `<leader>dd` / `]d` / `[d` / `<leader>amd` | Line diagnostic float / jump diagnostics / send diagnostics to Agent |

### Test, UAT & Debug (`<leader>t*` & `<leader>d*`)

| Keymap / Command | Action |
|---|---|
| `<leader>tt` / `<leader>tl` | Run project tests (`:AVimTest`, `:AVimTestStop` to cancel) / re-run last test |
| `<leader>ts` / `<leader>tq` | Send last test failure (`:AVimTestSend[!]`) / Quickfix items (`:AVimTestQuickfixSend`) to Agent |
| `<leader>tu` / `<leader>tx` | Open UAT checklist + Tester Agent / toggle `- [ ]` checkbox (inside `uat.md`) |
| `<leader>tn/tf/tS/to` | Opt-in `extras.test` Neotest runner (nearest / file / summary / output) |
| `<leader>dr` / `<leader>ds` / `<leader>dl` | Run debug repro (`:AVimDebugRun[!]`, `:AVimDebugStop`) / send repro bundle / send log tail (`:AVimDebugLog`) |
| `<leader>db/du/dA` | Opt-in `extras.debug` DAP (breakpoint / UI / send stack frame to Agent) |

### UI (`<leader>u*`) & Settings (`<leader>S*`)

| Keymap / Command | Action |
|---|---|
| `<leader>h` / `<leader>?` | Exit active layout to **Dashboard** (`:AVimDashboard`) / searchable **Help** (`:AVimHelp`) |
| `<leader>SS` / `<leader>Sp` / `<leader>Sh` | Floating **Settings Center** (`:AVimSettings`) / plugin manager (`:Lazy`) / `:checkhealth avim` |
| `<leader>Sc` / `<leader>Sm` / `<leader>Su` / `<leader>SU` | CLI configs / Vim or Mouse mode (`:AVimMode`) / AI customize (`:AVimCustomizeEdit` / `:AVimCustomizeVerify` / `:AVimCustomizeRollback` / `:AVimCustomizeRestore!`) / update aVim |
| `<leader>uC` / `<leader>ul*` / `<leader>ue` / `<leader>un` / `<leader>uw` / `<leader>ud` | Switch theme / Loong appearance submenu (`border`, `frame_corner`, `variant`, `accent`, `mode`, `components`) / file tree / line numbers / word wrap / diagnostics |
| `:PluginCreate` / `:PluginList` / `:AgentPowersLinkSkills` | Author or manage local plugins / live-link shared workflow skills |

</details>

## Customization

All personal customizations live inside `lua/user/` (ignored by git, never touching core `lua/avim/`):

- **`lua/user/config.lua`** — Declarative config table loaded **before** `aVim` initializes (`options`, `modules`, `extras`, `lazy`, `agent_powers`, `plugin_creator`, `core_plugin_opts`). Common tweaks take a few lines (or ask `:AVimCustomize`):

```lua
-- lua/user/config.lua
return {
  options = { relativenumber = false }, -- any vim.opt key + aVim specials
  extras = { ["which-key"] = true },    -- which-key enabled by default; opt-in: test, debug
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
    dialogs = true, -- set false to restore stock bottom-cmdline vim.ui.select / vim.ui.input
    updater = true,
    workspace = true,
    explorer = true,
    picker = true,
    gitsigns = true,
    im_switch = true, -- auto-switch English/CJK IME on Windows & macOS via im-switch.nvim
    plugin_creator = true,
    workflow = true,
    spec = true,
    review = true,
    diagnostics = true, -- or { lsp = false } to disable built-in read-only LSP presets
    test = true,
    debug = true,
    agent_config = true,
    customize = true,
    help = true,
    winbar = true,
    statusline = true, -- or { showmode = true, override_statusline = false }
    dashboard = true, -- or { tree = true, workflow_dock = true, agent_dock = true } to toggle cockpit sidebars
  },
  extras = {
    test = false,
    debug = false,
    ["which-key"] = true, -- enabled by default; set false to disable chord popup
  },
  -- Optional lazy.nvim setup() option overrides:
  -- lazy = {},
  -- agent-powers.nvim options (default workflow, mode, profile, audit_storage, role mapping & notes):
  agent_powers = {
    -- default_workflow = "sdd", -- "sdd" | "audit" | "wiki"
    -- mode = "preset",          -- "preset" (multi-role team) | "simple" (solo Agent)
    -- profile = "collaborative", -- "solo" | "collaborative" | "audit_focused"
    -- audit_storage = "state",  -- "state" (isolated outside repo) or "project"
    -- roles = { main = "claude", worker = nil, helper = nil, auditor = "codex" },
    -- role_notes = { worker = "Execute & code", helper = "Search & assist", auditor = "Review & guard" },
  },
  -- Optional per-plugin opts for locally authored plugins in lua/user/local/:
  plugin_creator = {
    -- plugin_opts = { my_tool = { enabled = true } },
  },
  -- Optional opts overrides for core bundled plugins (community specs belong in lua/user/plugins/*.lua):
  core_plugin_opts = {
    -- ["loong"] = { mode = "colorscheme", variant = "default" },
    -- ["im-switch"] = { on_enter = false },
    -- ["agent-buffer"] = { auto_insert = true },
    -- ["gitsigns"] = { current_line_blame = true },
    -- ["mini.pick"] = {},
    -- ["nvim-tree"] = {},
  },
}
```

</details>

- **`lua/user/init.lua`** — Imperative Lua loaded **after** `aVim` initializes (advanced keymaps, custom autocmds, or dynamic plugin hooks; standard `vim.opt` toggles like `number`, `relativenumber`, `cursorline`, or `wrap` can be set declaratively in `lua/user/config.lua`'s `options` table or here).
- **`lua/user/plugins/*.lua`** — `lazy.nvim` specs and overrides for additional community plugins (standalone custom Neovim plugins authored with AI live under `lua/user/local/` via `:PluginCreate`).

For classic Vim users editing plain-text project artifacts outside Neovim 0.13+, a minimal fallback config is provided at `vim/vimrc`.

## License

MIT
