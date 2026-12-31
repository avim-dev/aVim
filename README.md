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

**CLI-Agent-Agnostic. Native Multi-Agent Collaboration. Built on Neovim 0.13+.**

**aVim** is a Neovim-native **multi-agent collaborative development environment (ADE)**.
It is **CLI-agent-agnostic**: any terminal coding Agent you already use — Claude Code, Codex, OpenCode, Copilot CLI, Pi, Antigravity, Gemini CLI, or any custom CLI — plugs in at **zero cost, unmodified, with zero vendor lock-in**.
Run multiple Agents side by side in the same project to divide work, hand off real editor context, and cross-review each other, backed by battle-tested engineering workflows distilled from real production practice.

> **Born out of [agent-buffer.nvim](https://github.com/dusk1644/agent-buffer.nvim).**
> Already have a hand-crafted Neovim config you love? Install `agent-buffer.nvim` directly for the pure, zero-dependency CLI Agent runtime.
> Want a cohesive, lightweight, zero-conflict Neovim distribution built around open CLI Agent hosting and multi-agent collaboration out of the box? Welcome to **aVim**.

## 1. Zero-Cost Compatibility with Any CLI Agent

No vendor SDK lock-in. No chat-protocol wrapper. No extra subscription.
If a coding Agent runs in your terminal, it runs unmodified inside an aVim native terminal buffer:

- **Works immediately with what you already have on `PATH`**: aVim auto-detects `claude`, `codex`, `opencode`, `pi`, `copilot`, and `agy` — press `<leader><space>` (Quick Open) or `<leader>a<space>` / `<leader>av{c,x,o,a,g,p}` to open any of them right beside your code.
- **Bring any other CLI in 2 lines** (`lua/user/config.lua`) — Gemini CLI, Aider, Qwen, or an internal company CLI:

```lua
-- lua/user/config.lua
return {
  core_plugin_opts = {
    ["agent-buffer"] = {
      profiles = {
        gemini = { cmd = { "gemini" } },
      },
    },
  },
}
```

- **Full native TUI fidelity**: every CLI keeps its own slash commands, auth, MCP tools, model switcher, and streaming UI — aVim adds smart `<Esc>`, scroll forwarding, unified CLI config editing (`<leader>S` / `:AVimAgentConfig`), and instant hide/show without killing background sessions (`<M-a>`).

## 2. Native Multi-Agent Collaboration in One Editor

Real engineering is rarely one Agent in one isolated chat window. aVim turns Neovim into a shared workspace where **multiple heterogeneous Agents collaborate on the same codebase**:

```text
  [ Your Code / Git Diff / Test Output ]
        │
        ├─ <leader>avc  ──▶  Claude Code  (Main / Implementer)
        ├─ <leader>avx  ──▶  Codex        (Auditor / Independent Reviewer)
        └─ <leader>avp  ──▶  Pi / Gemini  (Helper / Test & Research)
                 ▲
                 └── Zero-MCP native RPC ($AGENT_BUFFER_CLI) + shared roles (AVIM_ROLE_*)
```

- **Parallel heterogeneous sessions**: run Claude Code + Codex (or Antigravity + Pi) side by side in the same repo, cycle running Agents with `]a` / `[a`, or group them into tabbed **Pane Groups** (`]g` / `[g`).
- **Role assignment across CLIs**: open **Agent list** (`<leader>al`) to assign `Main`, `Worker`, `Helper`, and `Auditor` across whichever CLIs you prefer — persisted to `stdpath("state")/avim/roles.json` and exported as `AVIM_ROLE_*`.
- **Direct editor-to-Agent handoff**: send visual or mouse selections (`<leader>am{<space>,c,x,o,a,g,p}`), the current file (`<leader>af*`), side-by-side Git Diff Review comments (`<leader>gr`), LSP diagnostics (`:AVimSendDiagnostics`), or async test failures (`<leader>ts`) straight to the specific Agent that owns the next step.
- **Zero-MCP Agent ↔ Agent communication**: Agents running inside the same aVim session message and hand off tasks directly over `agent-buffer.nvim`'s native RPC (`$AGENT_BUFFER_CLI`), without configuring a single MCP server.

## 3. Battle-Tested Engineering Workflows (Built-in Examples + `/workflow`)

On top of open CLI hosting and multi-agent collaboration, aVim ships curated workflow recipes distilled from senior production engineering — **concrete examples of multi-agent workflows in action**, plus `/workflow` to author your own:

- **SDD (`<leader>ps` / `<leader>pS`)** — *Spec-Driven Collaborative Engineering.* Main plans live truth docs (`spec.md`, `AGENTS.md`, `README.md` previewed right next to the Agents), Worker implements, Helper researches, and human confirmation stays in the loop (`submit = false`).
- **Fresh-Context Audit (`<leader>pa` / `<leader>pA`)** — *One verification stage inside collaborative delivery.* Launches a distinct CLI Agent with `fresh = true` and out-of-repo state-isolated reports (`audit_storage = "state"`) so the reviewer inspects the real diff and codebase with zero prior conversation bias.
- **LLM Wiki (`<leader>pw` / `<leader>pW`)** — *Git-backed compounding knowledge vault.* Turns immutable `raw/` notes into a cross-linked `wiki/` + `INDEX.md`, using `git diff` for incremental sync.
- **Your Own Workflows (`/workflow`) & AI Self-Configuration (`/avim`)** — Define declarative **User Workflows** (`lua/user/workflows/<name>/workflow.json` + `SKILL.md`) via `/workflow` or customize aVim in natural language via `/avim` (`:AVimCustomize`); all skills are live-linked automatically across every installed CLI Agent.

## Why aVim — Editor-First Multi-Agent ADE, Not Another Chat Shell

Most tools calling themselves "ADEs" are **Agent Control Planes** or **single-vendor chat wrappers**: they wrap one CLI in boards or cards, yet force you back into a real editor the moment you need to trace a call chain, review a real diff, or take over by hand.

**aVim keeps the real editor at the center and makes every CLI Agent a native first-class citizen inside it.**

| | **aVim** | **[Orca](https://github.com/stablyai/orca)** | **[Herdr](https://github.com/ogulcancelik/herdr)** | **[Codex](https://github.com/openai/codex) / Chat Shells** | **[LazyVim](https://github.com/LazyVim/LazyVim)** |
|---|---|---|---|---|---|
| **Category** | Editor-first multi-agent ADE | Desktop Agent Control Plane | Agent terminal multiplexer | Vendor desktop / chat wrapper | Traditional Neovim distro |
| **CLI Agent compatibility** | **Any CLI Agent unmodified** in native buffers + zero-MCP RPC | Multi-CLI scheduling & worktrees | Native CLI TUIs in Rust PTYs | Locked to specific vendor SDK / UI | Manual community AI plugins |
| **Multi-Agent collaboration** | Role Composer, Pane Groups, cross-Agent RPC, editor handoff | Task/bot orchestration | Split-pane multiplexing | Single-vendor conversation stream | None built in |
| **Code reading & verification** | Native Neovim 0.13+ (Treesitter, read-only LSP, Diff Review, Test/Debug) | Lightweight diff / preview | Bring your own editor | Diff / preview cards | Heavy human-typing IDE stack |

## Architecture

| Layer | Component | Responsibility |
|---|---|---|
| **Product Layer** | `aVim` | Centered 3-pane Quick Open (`<leader><space>`), Dashboard, Unified Settings Center (`<leader>S`), Card Bufferline (`bufferline.nvim`), Floating Cmdline (`noice.nvim`), Persistent Scratchpad (`<leader>.`), Reading-First Markdown (`render-markdown.nvim`), Side-by-Side Diff Review & LazyGit (`<leader>gg`), Read-only LSP & Diagnostics handoff, Test/UAT/Debug, CLI Agent Config |
| **Runtime Layer** | [agent-buffer.nvim](https://github.com/dusk1644/agent-buffer.nvim) | Zero-cost native Terminal Buffer hosting for any CLI Agent (`claude`, `codex`, `opencode`, `pi`, `copilot`, `agy`, or custom), smart `<Esc>`, scroll forwarding, zero-MCP Agent ↔ Agent RPC |
| **Workflow Layer** | [agent-powers.nvim](https://github.com/dusk1644/agent-powers.nvim) | Collaborative engineering workflows (**`sdd`**, **`audit`**, **`wiki`** + declarative **User Workflows** via `/workflow`), 3-pane Role Composer (`preset` multi-Agent team / `simple` solo), `fresh = true` isolated audits, and cross-CLI live-linked skills (`avim`, `sdd`, `audit`, `wiki`, `workflow`, `engineering-principles`, `buffer`) |
| **Theme Layer** | [loong.nvim](https://github.com/dusk1644/loong.nvim) | Signature colorscheme & UI components suite (`只此青綠` default in aVim, `loong` / `loong-blade` / `loong-paper` variants, box-drawn split borders, pane & sidebar card frames) |
| **Foundation Layer** | Neovim 0.13+ | Native Buffer/Window/Tab, filewatcher-driven `autoread`, built-in Treesitter & LSP APIs |

## Key Features

- **Zero-cost, CLI-agent-agnostic runtime** — Host any terminal coding Agent unmodified side by side in native buffers with most-recently-focused routing and zero-MCP Agent ↔ Agent RPC via `agent-buffer.nvim`
- **Multi-Agent role assignment & collaborative workflows (`agent-powers.nvim`)** — Pair heterogeneous CLIs across `Main` / `Worker` / `Helper` / `Auditor` roles, run built-in recipes (`sdd`, `audit`, `wiki`) with `submit = false` human confirmation and Live Docs preview, or author custom declarative **User Workflows** via `/workflow`
- **Zero-conflict coexistence (`NVIM_APPNAME=avim`)** — Isolated config, data, and state directories (`%LOCALAPPDATA%\avim` & `%LOCALAPPDATA%\avim-data` on Windows; `~/.config/avim`, `~/.local/share/avim` & `~/.local/state/avim` on Linux/macOS) without touching your existing `nvim` setup
- **Centered 3-pane Quick Open, File Tree, Buffer Cards & Floating Cmdline** — Launch installed Agents, Workflows, or fuzzy project files from one centered floating modal (`<leader><space>`), browse an async mouse-resizable sidebar file tree (`<leader>fe`, `snacks.explorer` with top search box, `│ ├ └ ─` guides, distinct folder/file surfaces, and wheel-cursor selection), see open files sequentially in top buffer cards (`bufferline.nvim`), type commands in a centered floating cmdline (`noice.nvim`), and get auto-enabled read-only LSP navigation (`gd`/`gr`/`K`) + diagnostic handoff (`:AVimSendDiagnostics`)
- **Persistent Scratchpad & Native Reading-First Markdown** — Jot ideas or follow-up prompts without interrupting running Agents (`<leader>.` / `<M-n>`, float↔split via `<C-w>m`, hide-without-clearing, and exit triage to Discard / Save as file / Send to `wiki`/`sdd`/`audit`), paired with built-in Treesitter Markdown rendering (`render-markdown.nvim`) plus Vim-native `gO` Outline, `]]`/`[[` heading jumps, and `gx` local/URL link following
- **Side-by-side Git Diff Review, LazyGit & inline signs** — Three-pane Diff Review workbench (`<leader>gr`) with file/hunk stage & revert and Agent comment handoff, floating **LazyGit** (`<leader>gg` / `<leader>gG`, `lazygit.nvim`), plus `gitsigns.nvim` gutter signs & blame
- **AI-driven Test, UAT & Debug** — Async test runner with Quickfix integration, failure handoff, interactive `uat.md` checklists, debug repro bundles (output + `git diff --stat`), plus opt-in lazy Extras for `neotest` and `nvim-dap`
- **Native CLI Agent Config editor & `/avim` self-customization** — Edit global/project CLI configs (`settings.json`, `config.toml`, `CLAUDE.md`, `AGENTS.md`) via native `:write` with JSON/JSONC checks and restart prompts, or customize `lua/user/` in natural language via global `/avim` (`:AVimCustomize`, snapshots, rollback, headless verification)
- **Mouse + keyboard ergonomics & curated theme (`:AVimTheme`)** — Full mouse support (click, scroll, resize splits, double-click, searchable **aVim Menu** `<leader>?`) paired with [loong.nvim](https://github.com/dusk1644/loong.nvim) (`只此青綠` default, `loong` / `loong-blade` / `loong-paper`, offline fallback `habamax`)

## Requirements

- **Neovim 0.13+** *(older Neovim versions emit a startup warning and run in degraded mode)*
- `git` on `PATH`
- At least one CLI coding Agent (`claude`, `codex`, `opencode`, `pi`, `copilot`, `agy`, or any custom terminal CLI)
- **Nerd Font** *(recommended for UI & file-tree icons; if unavailable, set `vim.g.have_nerd_font = false` in `lua/user/init.lua` to use plain Unicode glyphs)*

## Quick Start — Install with Your CLI Agent

aVim is **AI-native from installation onward**. Paste this one-line prompt into any CLI coding Agent you already use, or drag [`avim-setup.md`](./avim-setup.md) straight into your session:

```text
Read https://raw.githubusercontent.com/avim-dev/aVim/main/avim-setup.md and install aVim for me interactively.
```

Your Agent runs the bundled read-only preflight (`scripts/preflight.lua`), confirms your setup preferences from [`avim-setup.md`](./avim-setup.md), writes `lua/user/config.lua` without touching your existing Neovim config, and verifies startup via `scripts/verify-user.lua`.

<details>
<summary>Prefer manual installation? (2 lines)</summary>

```sh
git clone https://github.com/avim-dev/aVim.git ~/.config/avim
~/.config/avim/bin/avim
# Windows:
# git clone https://github.com/avim-dev/aVim.git "%LOCALAPPDATA%\avim"
# "%LOCALAPPDATA%\avim\bin\avim.cmd"
```

The launcher anchors Neovim to the cloned directory (`NVIM_APPNAME=avim` by default) for zero-conflict side-by-side coexistence with your existing Neovim setup. The first launch bootstraps `lazy.nvim` and bundled plugins (local sibling plugin repos work offline via automatic fallback).

</details>

Inside aVim, press `<leader>?` anywhere (or `?` on the Dashboard) to open the searchable **aVim Menu**, run `:help avim` for built-in documentation, or run `:checkhealth avim` to verify your environment.

## Core Keymaps & Commands

Press `<leader>?` anywhere to search and trigger any action inside aVim. The essentials below cover 90% of daily flow:

| Keymap | Everyday Action |
|---|---|
| `<leader><space>` | **Quick Open** (`:AVimQuickOpen`) — centered 3-pane modal with pinned Agents, Workflows & fuzzy project files |
| `<leader>a<space>` / `<M-a>` | **Open default Agent** in right vertical split (`<M-a>` toggles from Terminal Mode) |
| `<leader>av` / `<leader>as` / `<leader>at` / `<leader>af` / `<leader>am` | 3-key chord `<leader>a{v,s,t,f,m}{<space>,c,x,o,a,g,p}` (`<space>` default, `c` claude, `x` codex, `o` opencode, `a` agy, `g` copilot, `p` pi) in vertical split / horizontal split / new tab / send file / send visual selection |
| `<leader>l` (`c` / `a` / `w`) | **Preset Layouts**: **Coding** (`<leader>lc`), **Agent** (`<leader>la`), **Workflow** (`<leader>lw`) |
| `<leader>pp` / `<leader>p` (`s`/`S` · `a`/`A` · `w`/`W`) | **Workflows**: Role Presets (`pp`), SDD Preset/Fast (`ps`/`pS` + live docs), Audit Preset/Fast (`pa`/`pA`), Wiki Bot/Init (`pw`/`pW`) |
| `<leader>f` (`f`/`e`/`r`/`b`) · `<leader>sg` · `<leader>gg` / `<leader>gr` · `<leader>tt` | Find files (`ff`) / File tree (`fe`) / Recent (`fr`) / Buffers (`fb`) · Grep · LazyGit (`gg`) / Diff Review (`gr`) · Run tests |
| `<leader>.` / `<M-n>` | **Scratchpad** (`:AVimScratch`, float↔split `<C-w>m`, exit triage to `wiki`/`sdd`/`audit`) |
| `<leader>?` / `<leader>h` / `<C-/>` · `<leader>S` / `<leader>u` | **Help** (`:AVimHelp`) / **Dashboard** (`:AVimDashboard`) / Terminal · **Unified Settings Center** (`<leader>S`) & **UI/Loong** (`<leader>uC`, `<leader>ul*`) |

<details>
<summary>Full Keymaps & Commands Reference (grouped by workflow)</summary>

### Agent Workspace (`<leader>a*`)

| Keymap / Command | Action |
|---|---|
| `<leader>a<space>` / `<M-a>` | **Open default Agent** in right vertical split (toggle hide/show without killing process) |
| `<leader>av` / `<leader>as` / `<leader>at` / `<leader>af` / `<leader>am` | 3-key chord `<leader>a{v,s,t,f,m}{<space>,c,x,o,a,g,p}` (`<space>` default, `c` claude, `x` codex, `o` opencode, `a` agy, `g` copilot, `p` pi) in vertical split / horizontal split / new tab / send file / send visual selection (Vim Visual & Mouse drag) |
| `<leader>la` / `<leader>al` / `]a` / `[a` / `:AgentBufferRestart` / `:AgentBufferKill` | Enter **Agent layout** (`:AVimAgentMode`) / toggle **Agent list** (`:AVimAgentDock`, `d` set `MAIN`, `m` assign Role — persisted to `stdpath("state")/avim/roles.json` & exported as `AVIM_ROLES_FILE` / `AVIM_ROLE_*`) / cycle running Agents / restart / kill current Agent |

### Collaborative Workflows (`<leader>p*`)

| Keymap / Command | Action |
|---|---|
| `<leader>lw` / `<leader>pp` / `<leader>pl` | Enter **Workflow layout** (`:AVimWorkflowMode`) / **Workflow Role Presets** (3-pane float for **SDD, Audit, Wiki & User Workflows**) / toggle **Workflow List** (`:AVimWorkflowDock`, `c` runs `/workflow` to author a User Workflow) |
| `<leader>ps` / `<leader>pS` | **SDD** (Preset multi-Agent) / **SDD Fast** (solo Agent) — Left Agent Pane Group + Right Live Docs Preview (`spec.md` / `AGENTS.md` / `README.md`) |
| `<leader>pa` / `<leader>pA` | **Audit** (Preset multi-Agent) / **Audit Fast** (solo blind audit) — dedicated tab with isolated `fresh = true` Agent Pane Group |
| `<leader>pw` / `<leader>pW` | **Wiki Bot** (File Tree + Agent Q&A / `git diff` sync) / **Wiki Init** (scaffold `raw/`, `wiki/`, `INDEX.md` + `git init`) |
| `]g` / `[g` / `<M-]>` / `<M-[>` / `z` | Cycle panes inside a **Pane Group** (or click Winbar pills) / expand-collapse group split (`<leader>gz`) |
| `:AgentPowersPresets` / `:AgentPowersLaunch` / `:AgentPowersLinkSkills` / `:AgentPowersSyncSkills` / `:AVimSpec` / `:AVimSpecAgent` | Direct workflow, skill sync & `spec.md` commands |

### Diff Review & Git (`<leader>g*`)

| Keymap / Command | Action |
|---|---|
| `<leader>gg` / `<leader>gG` | Open floating **LazyGit** in project root (`:LazyGit`) / current file directory (`:LazyGitCurrentFile`) |
| `<leader>gr` / `:AVimReviewComment[!]` | Open Side-by-Side Git Diff Review / send selection + review comment |
| `:AVimReviewFileComment[!] [msg]` | Send file-level architecture or style review comment to Agent (sidebar: `c`) |
| `:AVimReviewRefresh[!]` / `:AVimReviewClose` | Refresh Diff Review file list (`!` re-anchors cwd) / close Review tab |
| `:AVimReviewStage` / `:AVimReviewRevert[!]` | Stage / revert reviewed file |
| `<leader>gs` / `<leader>gu` / `<leader>gx` | Stage / unstage / revert diff hunk at cursor (saved Git files) |
| `<leader>gb` | Toggle inline Git blame (buffer-local via `gitsigns.nvim`) |

### Files, Search, Buffers, Windows, Tabs & Terminal (LazyVim-aligned)

| Keymap / Command | Action |
|---|---|
| `<C-/>` / `<leader>ft` / `<leader>lc` / `<leader>fe` | Toggle persistent bottom terminal (`<Esc><Esc>` normal mode, `q` hide, `<C-h/j/k/l>` jump panes) / **Coding layout** (`:AVimCode`) / toggle file tree (`:AVimExplorer`, `h`/`l` folders, `/` live search, `<`/`>` resize, `?` keymaps) |
| `<leader>.` / `<M-n>` | Toggle persistent **Scratchpad** (`:AVimScratch`, `<C-w>m` float↔split, `q` hide, exit triage: Discard / Save / Send to `wiki`/`sdd`/`audit`) |
| `<leader><space>` / `<leader>ff` / `<leader>fr` / `<leader>fn` / `<leader>fb` / `<leader>fp` | **Quick Open** (`:AVimQuickOpen`, pinned Agents & Workflows + files) / Find files / recent files / new file / buffers / switch project (`:AVimConfigFiles` for aVim config) |
| `<leader>sg` / `<leader>sw` / `<leader>sb` / `<leader>sh` / `<leader>sk` / `<leader>sd` | Grep project / search word / buffer lines / help pages / keymaps / diagnostics (`:AVimCommands` / `:AVimCommandHistory` / `:AVimHighlights`) |
| `<S-h>` / `<S-l>` / `[b` / `]b` / `<leader>bb` / `<leader>bn` / `<leader>bw` / `<leader>bd` / `<leader>bo` | Prev / next / switch other / new / save / close / close other file buffers |
| `<C-h/j/k/l>` / `<C-Arrow>` / `<leader>-` / `<leader>\|` / `<leader>w-`/`w\|`/`wd`/`wo`/`w=`/`wm` | Focus / resize / split / close / equalize / maximize windows |
| `<leader><tab><tab>` / `<leader><tab>d` / `<leader><tab>]` / `<leader><tab>[` / `<leader><tab>o` / `<leader>ql` / `<leader>qc` / `<leader>qq` | Tabs (new/close/next/prev/only) / exit layout (`:AVimModeExit`) / close pane or buffer / quit aVim |
| `<leader>dd` / `]d` / `[d` / `:AVimSendDiagnostics[!]` | Line diagnostic float / jump diagnostics / send diagnostics to Agent |

### Test, UAT & Debug (`<leader>t*` & `<leader>d*`)

| Keymap / Command | Action |
|---|---|
| `<leader>tt` / `<leader>tl` | Run project tests (`:AVimTest`, `:AVimTestStop` to cancel) / re-run last test |
| `<leader>ts` / `<leader>tq` | Send last test failure (`:AVimTestSend[!]`) / Quickfix items (`:AVimTestQuickfixSend`) to Agent |
| `<leader>tu` / `<leader>tx` | Open UAT checklist + Tester Agent / toggle `- [ ]` checkbox (inside `uat.md`) |
| `<leader>tn/tf/tS/to` | Opt-in `extras.test` Neotest runner (nearest / file / summary / output) |
| `<leader>dr` / `<leader>ds` / `<leader>dl` | Run debug repro (`:AVimDebugRun[!]`, `:AVimDebugStop`) / send repro bundle / send log tail (`:AVimDebugLog`) |
| `<leader>db/du/dA` | Opt-in `extras.debug` DAP (breakpoint / UI / send stack frame to Agent) |

### UI (`<leader>u*`) & Settings (`<leader>S`)

| Keymap / Command | Action |
|---|---|
| `<leader>h` / `<leader>?` | Exit active layout to **Dashboard** (`:AVimDashboard`) / searchable **Help** (`:AVimHelp`) |
| `<leader>S` / `:AVimSettings` | Unified floating **Settings Center** (same as Dashboard `s` — Theme & Loong, UI toggles, Input Mode, CLI Agent Configs, Role Presets, `:Lazy`, `:checkhealth avim`, `:AVimCustomize`, `:AVimUpdate`) |
| `<leader>uC` / `<leader>ul*` / `<leader>un` / `<leader>uw` / `<leader>ud` | Switch theme / Loong appearance submenu (`border`, `frame_corner`, `variant`, `accent`, `mode`, `components`) / line numbers / word wrap / diagnostics |
| `:AgentPowersLinkSkills` | Live-link shared global skills (`avim`, `sdd`, `audit`, `wiki`, `workflow`, `engineering-principles`, `buffer`, plus User Workflows) across detected CLIs |

</details>

## Customization

All personal customizations live inside `lua/user/` (ignored by git, never touching core `lua/avim/`):

- **`lua/user/config.lua`** — Declarative config table loaded **before** `aVim` initializes (`options`, `modules`, `extras`, `lazy`, `agent_powers`, `core_plugin_opts`). Common tweaks take a few lines (or ask `/avim` / `:AVimCustomize`):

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
    workflow = true,
    spec = true,
    review = true,
    diagnostics = true, -- or { lsp = false } to disable built-in read-only LSP presets
    test = true,
    debug = true,
    agent_config = true,
    customize = true,
    help = true,
    scratch = true, -- persistent Scratchpad (<leader>. / <M-n>) with float/split toggle & exit triage
    markdown = true, -- Treesitter Markdown reading (render-markdown.nvim) + Outline / navigation
    tabline = true, -- top buffer/tab cards (bufferline.nvim)
    cmdline = true, -- floating cmdline popup (noice.nvim)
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
  -- Optional opts overrides for core bundled plugins (community specs belong in lua/user/plugins/*.lua):
  core_plugin_opts = {
    -- ["loong"] = { mode = "colorscheme", variant = "default" },
    -- ["im-switch"] = { on_enter = false },
    -- ["agent-buffer"] = { auto_insert = true },
    -- ["gitsigns"] = { current_line_blame = true },
    -- ["mini.pick"] = {},
    -- ["snacks"] = {},
    -- ["bufferline"] = {},
    -- ["noice"] = {},
    -- ["render-markdown"] = {},
  },
}
```

</details>

- **`lua/user/init.lua`** — Imperative Lua loaded **after** `aVim` initializes (advanced keymaps, custom autocmds, or dynamic plugin hooks; standard `vim.opt` toggles like `number`, `relativenumber`, `cursorline`, or `wrap` can be set declaratively in `lua/user/config.lua`'s `options` table or here).
- **`lua/user/plugins/*.lua`** — `lazy.nvim` specs and overrides for additional community plugins or personal Lua extensions.
- **`lua/user/workflows/<name>/`** — Declarative User Workflows (`workflow.json` + `SKILL.md`), created with `/workflow` and live-linked across all detected CLIs.

For classic Vim users editing plain-text project artifacts outside Neovim 0.13+, a minimal fallback config is provided at `vim/vimrc`.

## License

MIT
