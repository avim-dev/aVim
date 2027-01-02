<div align="center">
  <img src="./assets/logo.svg" alt="aVim logo" width="160" />

  # aVim

  [English](./README.md)

  <p>
    <img src="https://img.shields.io/badge/Neovim-0.13%2B-57A143?logo=neovim&logoColor=white" alt="Neovim 0.13+" />
    <img src="https://img.shields.io/badge/Lua-%E2%9C%93-2C2D72?logo=lua&logoColor=white" alt="Lua" />
    <img src="https://img.shields.io/badge/Windows-%E2%9C%93-0078D4?logo=windows&logoColor=white" alt="Windows" />
    <img src="https://img.shields.io/badge/macOS-%E2%9C%93-000000?logo=apple&logoColor=white" alt="macOS" />
    <img src="https://img.shields.io/badge/Linux-%E2%9C%93-FCC624?logo=linux&logoColor=black" alt="Linux" />
    <img src="https://img.shields.io/badge/license-MIT-3DA639?logo=opensourceinitiative&logoColor=white" alt="MIT" />
  </p>
</div>

**CLI Agent 无关 · 原生多 Agent 协同 · 自配置、自生长的 Neovim 0.13+。**

**aVim** 是一个基于 Neovim **0.13+** 的**原生多 Agent 协同开发环境（ADE）**。
它坚持 **CLI Agent 无关**：无论你手头已经在用 Claude Code、Codex、OpenCode、Copilot CLI、Pi、Antigravity、Gemini CLI 还是任何终端 Coding Agent，都能**零成本、零改造、零厂商绑定**直接接入同一个 Neovim 编辑器；多个 Agent 可在同一项目里并行分工、交接上下文与交叉审阅，并内置老司机在产业界沉淀下来的工程工作流。

> **脱胎于 [agent-buffer.nvim](https://github.com/dusk1644/agent-buffer.nvim)。**
> 如果你喜欢自己搭建个人 Neovim 配置，直接单独安装 `agent-buffer.nvim` 即可享受纯粹、零依赖的原生 CLI Agent Runtime；
> 如果你想要一套开箱即用、轻量克制、与原有 `nvim` 零冲突共存的多 Agent 协同 Neovim 发行版，**aVim** 正是为你准备的。

## 1. 零成本兼容任意 CLI Agent（开放接入层）

不绑死某家厂商 SDK，不做套壳聊天 UI，不收额外订阅费。
只要一个 Coding Agent 能在终端里跑，就能原封不动地跑在 aVim 的原生终端缓冲区里：

- **装好即认本机已有 CLI**：aVim 自动检测 `PATH` 上的 `claude`、`codex`、`opencode`、`pi`、`copilot`、`agy`——按 `<leader>a<space>` / `<leader>av{c,x,o,a,g,p}` 立刻把你正在用的 CLI 拉到代码旁边，随时双击 `<leader><space>` 即可在所有运行中的 Agent 之间直达切换。
- **2 行配置接入任何其他 CLI**（`lua/user/config.lua`）——不管是 Gemini CLI、Aider、Qwen 还是公司内部自研 CLI：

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

- **原汁原味保留完整原生 TUI**：每个 CLI 自身的斜杠命令、鉴权、MCP、模型切换与流式渲染零阉割；aVim 在此基础上补齐智能 `<Esc>`、滚轮透传、统一 CLI 配置编辑（`<leader>S` / `:AVimAgentConfig`）以及后台保活收放（`<M-a>`）。

## 2. 同一编辑器内的原生多 Agent 协同（编排协同层）

真实研发很少靠单个 Agent 闷头写完所有事。aVim 把 Neovim 变成**多个异构 Agent 在同一份代码上分工协作的共享工作台**：

```text
  [ 你的代码 / Git Diff / 测试输出 / LSP 诊断 ]
        │
        ├─ <leader>avc  ──▶  Claude Code  (Main / 实现者)
        ├─ <leader>avx  ──▶  Codex        (Auditor / 独立审阅)
        └─ <leader>avp  ──▶  Pi / Gemini  (Helper / 调研与测试)
                 ▲
                 └── 无 MCP 原生 RPC ($AGENT_BUFFER_CLI) + 统一角色映射 (AVIM_ROLE_*)
```

- **多 CLI 异构并行**：在同一个仓库里同时拉起 Claude Code + Codex（或 Antigravity + Pi），用 `]a` / `[a` 快速切换，或用标签式 **Pane 组**（`]g` / `[g`）成组管理。
- **跨 CLI 角色分工**：在 **Agent list**（`<leader>al`）里按需指派 `Main`、`Worker`、`Helper`、`Auditor`（持久化在 `stdpath("state")/avim/roles.json` 并导出 `AVIM_ROLE_*`），随时替换任意角色的底层 CLI。
- **精准上下文投喂**：把 Visual / 鼠标选中的代码（`<leader>am{<space>,c,x,o,a,g,p}`）、当前文件（`<leader>af*`）、左右分栏 Git Diff Review 评论（`<leader>gr`）、LSP 诊断（`<leader>da` / `<leader>df`）或 Quickfix 列表（`<leader>dq`）一键定向发给负责下一环的 Agent。
- **零 MCP 的 Agent ↔ Agent 通信**：同一 aVim 会话里的多个 Agent 可通过 `agent-buffer.nvim` 原生 RPC（`$AGENT_BUFFER_CLI`）直接互相发消息与交接任务，无需配置任何 MCP Server。

## 3. 产业界老司机工作流沉淀（内置协同范例 + `/workflow`）

建立在开放 CLI 接入与多 Agent 协同之上，aVim 沉淀了几套经过真实工程打磨的协同工作流**作为开箱范例**，同时允许你通过 `/workflow` 沉淀自己的团队流程：

- **SDD（`<leader>wst` / `<leader>wss`）** — *规范驱动的协同研发范例。* Main 维护实时真相文档（右侧同屏预览 `spec.md`、`AGENTS.md`、`README.md`），Worker 实现，Helper 调研，默认 `submit = false` 保留关键节点人工拍板。
- **Fresh-Context Audit（`<leader>wat` / `<leader>was`）** — *协同交付中的独立审计环节。* 用异构 CLI 以 `fresh = true` 零上下文隔离启动，报告写入仓库外状态目录（`audit_storage = "state"`）。**审计是一门随实践不断累积经验的手艺，靠一条所谓“铁律”就宣称精通审计是幼稚的**——内置 `/audit` 沉淀了一整套实战纪律：日常默认带明确目标与 diff Scope 的定向审计（全量盲审留给里程碑体检）、静态审计专攻核心逻辑/状态机/机械契约而把视觉与交互体感交给真人实测、修 Bug 只动坏处不乱做微优化，以及**双层熔断**（单模块反复上榜提请重构/砍掉 + 逐轮缩圈的 3 轮收敛上限）。
- **一对一弹窗值守 Watch（`<leader>aw` / `<leader><space>` 内按 `w`）** — *定向给单个 Agent 挂后台弹窗值班员。* 随时对当前（或任意指定的）运行中 Agent 开关 `:AgentPowersWatch`（开启时弹窗由你明确拍板 `Auto` 单次 fail-closed 或 `Allow All`）；Watcher 随目标退出自动销毁、不污染前台列表，需要时在 `:AVimAgents` 按 `K` 查看 `[watch]` 决策记录。
- **LLM Wiki（`<leader>wwc` / `<leader>wwi`）** — *Git 驱动的复利式项目知识库。* 从不可变 `raw/` 提炼交叉链接的 `wiki/` + `INDEX.md`，基于 `git diff` 增量同步（首次 `/wiki` 自动静默补齐脚手架）。

## 4. 自配置、自生长的 Vim（`/avim` + `/workflow`）

传统 Neovim 的最大门槛，是动辄手写几百行 Lua 配置、装个插件一不小心就把启动改崩。**aVim 从底子上设计成一台能让 Agent 安全接管、持续自我生长的编辑器：**

- **自然语言改编辑器（`/avim` / `:AVimCustomize`）**：不用翻配置文件，直接对 Agent 说 *"帮我装个 `smear-cursor.nvim`、关掉相对行号、调整某某快捷键"*，编辑器自己改好。
- **核心/个人层硬隔离 + 自动快照 + 无头校验门禁**：`/avim` 严格只写 git 忽略的 `lua/user/`（`config.lua`、`init.lua`、`plugins/*.lua`），绝不污染核心 `lua/avim/`；每次改动前自动打快照（`:AVimCustomizeRollback` 一键回滚），改完自动跑无头启动校验（`:AVimCustomizeVerify`）兜底，改坏直接拦住。
- **能力随团队习惯自生长（`/workflow`）**：不只改配置，还能让 Agent 把你常用的研发套路直接沉淀成声明式 **User Workflows**（`lua/user/workflows/<name>/workflow.json` + `SKILL.md`），写完立刻出现在 Workflow 侧栏并自动软链到本机所有 CLI Agent。

## 为什么是 aVim — 编辑器原生的多 Agent ADE，不做聊天套壳

市面上不少自称“ADE”的工具，本质上是 **Agent Control Plane** 或**单厂商聊天套壳**：它们在某个 CLI 外面套了看板或卡片，但只要你需要顺着调用链排查、细审复杂 Diff 或亲手改几行代码，依然得切回真正的编辑器。

**aVim 把真正的编辑器留在中心，更把 Agent 确立为第一公民。**

不同于 LazyVim 等传统发行版以“找文件 / 搜关键字”驱动工作状态，**aVim 反转了交互主轴**：任意界面按下 `<leader><space>`（`:AVimAgents`）打开 **Running Agents** 浮窗，**通过切换不同的运行中 Agent 直接进入对应的动作、状态（工作中 / 弹窗等待 / 空闲）与专属 Layout**（Coding 代码分屏、Agent 会话、或 SDD / Audit / Wiki 工作流）；找文件（`<leader>ff`）、切缓冲（`<leader>fb`）、全局搜索（`<leader>sg`）各归其位，收拢在 `<leader>f` 与 `<leader>s` 下，不再与第一公民争抢顶层入口。

| | **aVim** | **[Orca](https://github.com/stablyai/orca)** | **[Herdr](https://github.com/ogulcancelik/herdr)** | **[Codex](https://github.com/openai/codex) / 聊天套壳** | **[LazyVim](https://github.com/LazyVim/LazyVim)** |
|---|---|---|---|---|---|
| **本质定位** | 编辑器原生的多 Agent ADE | 桌面端 Agent Control Plane | 面向 Agent 的终端复用器 | 厂商桌面端 / 聊天 UI 壳 | 传统全功能 Neovim 发行版 |
| **CLI Agent 兼容性** | **零成本接入任意原生 CLI** + 无 MCP 原生 RPC | 多 CLI 调度与 Worktree | Rust PTY 托管原生 TUI | 深度绑定特定厂商 SDK / UI | 需自行拼装社区 AI 插件 |
| **多 Agent 协同** | 角色预设、Pane 组、跨 Agent RPC、编辑器上下文投喂 | 异步任务与 Bot 编排 | 多窗格复用 | 单厂商单对话流 | 无内置协同层 |
| **代码阅读与验证** | 原生 Neovim 0.13+（Treesitter、只读 LSP、左右 Diff Review、诊断与 Quickfix 投喂） | 轻量 Diff / 文件预览 | 需自备编辑器 | Diff / 卡片预览 | 重型人工手写补全 IDE 栈 |

## 架构层次

| 层次 | 组件 | 职责 |
|---|---|---|
| **Product Layer** | `aVim` | 悬浮 **Running Agents** 指挥台（`<leader><space>` / `:AVimAgents`）、Dashboard、统一设置中心（`<leader>S`）、顶部标签卡（`bufferline.nvim`）、悬浮命令行（`noice.nvim`）、持久速记本（`<leader>.`）、阅读优先 Markdown（`render-markdown.nvim`）、左右分栏 Diff Review 与 LazyGit（`<leader>gg`）、只读 LSP 与诊断/Quickfix 投喂、CLI Agent 配置编辑 |
| **Runtime Layer** | [agent-buffer.nvim](https://github.com/dusk1644/agent-buffer.nvim) | 零成本托管任意 CLI Agent 原生 Terminal Buffer（`claude`、`codex`、`opencode`、`pi`、`copilot`、`agy` 或自定义 CLI）、智能 `<Esc>`、滚轮透传、无 MCP 的 Agent ↔ Agent RPC |
| **Workflow Layer** | [agent-powers.nvim](https://github.com/dusk1644/agent-powers.nvim) | 多 Agent 协同工程工作流（**`sdd`**、**`audit`**、**`wiki`**、一对一弹窗 **Watch** `<leader>aw` 及 `/workflow` 定义的声明式 **User Workflows**）、3 窗格角色预设编排（`preset` 协同 / `simple` 单人）、`fresh = true` 隔离盲审与跨 CLI 软链全局 Skills（`avim`、`sdd`、`audit`、`wiki`、`workflow`、`engineering-principles`、`buffer`） |
| **Theme Layer** | [loong.nvim](https://github.com/dusk1644/loong.nvim) | 签名配色主题与 UI 组件套件（aVim 默认选用 `只此青綠` 子主题，支持 `loong` / `loong-blade` / `loong-paper` 变体、回纹分屏边线与侧栏卡片边框） |
| **Foundation Layer** | Neovim 0.13+ | 原生 Buffer/Window/Tab、filewatcher 驱动的 `autoread`、内置 Treesitter 与 LSP API |

## 核心特性

- **零成本兼容任意 CLI Agent** — 原生终端缓冲区直接托管任意未阉割 CLI TUI，多 Agent 并行运行、按最近聚焦精准投递，依托 `agent-buffer.nvim` 无 MCP 原生 RPC 跨 Agent 通信
- **原生多 Agent 协同与工程工作流（`agent-powers.nvim`）** — 跨 CLI 指派 `Main` / `Worker` / `Helper` / `Auditor` 角色，内置 `sdd` / `audit` / `wiki` 协同范例（默认 `submit = false` 人工确认与实时文档预览），支持一对一弹窗 **Watch**（`<leader>aw` 或 `:AVimAgents` 内 `w`），并可通过 `/workflow` 沉淀声明式 **User Workflows**
- **零冲突共存（`NVIM_APPNAME=avim`）** — 配置、数据与状态目录完全独立（Windows 下为 `%LOCALAPPDATA%\avim` 与 `%LOCALAPPDATA%\avim-data`，Linux/macOS 下为 `~/.config/avim`、`~/.local/share/avim` 与 `~/.local/state/avim`），绝不碰原有 `nvim` 配置
- **Agent 优先的全局切换、文件树、顶部标签卡与悬浮命令行** — 任意位置双击 `<leader><space>`（`:AVimAgents`）打开带呼吸灯与弹窗警示的实时 Agent 监控浮窗，`1`-`9` 一键直达对应 Agent 的原 Layout；文件/缓冲/全文搜索清晰归入 `<leader>f`（`ff`/`fe`/`fb`）与 `<leader>s`（`sg`/`sw`/`ss`）；`<leader>fe` 一键开关侧边栏文件树（`snacks.explorer`，顶部常驻搜索框、`│ ├ └ ─` 树线、鼠标拖拽调宽窄、滚轮移动选中文件），顶部 `bufferline.nvim` 展示标签卡，`noice.nvim` 居中悬浮命令行，自动启用只读 LSP（`gd`/`gr`/`K`）与诊断投喂（`:AVimSendDiagnostics`）
- **持久速记本与内生阅读优先 Markdown** — Agent 执行任务时随时按 `<leader>.` / `<M-n>` 呼出持久速记本（`snacks.scratch`）；开箱即用 `render-markdown.nvim` 渲染标题色带、代码块、Callout、表格与复选框，并原生支持 `gO` 大纲与 `]]`/`[[` 跳标题
- **原生左右分栏 Git Diff Review、LazyGit 与行内标记** — 三窗格 Diff Review 工作台（`<leader>gr`）支持文件/Hunk 暂存还原与评论投喂，`<leader>gg` / `<leader>gG` 一键呼出悬浮 **LazyGit**（`snacks.lazygit`），外加 `gitsigns.nvim` 行内标记与 Blame
- **LSP 诊断、Quickfix 投喂与按需 Extras** — 只读 LSP 跳转（`gd`/`gr`/`K`），行级/文件级诊断与 Quickfix 列表一键发给运行中 Agent（`<leader>dd`/`dl`/`da`/`df`/`dq`），以及按需懒加载的 `neotest`（`extras.test`）和 `nvim-dap`（`extras.debug`）Extras
- **原生 CLI Agent 配置编辑与 `/avim` 自配置** — 统一编辑各 CLI 全局与项目配置（`settings.json`、`config.toml`、`CLAUDE.md`、`AGENTS.md`）并带 JSON/JSONC 写前校验与重启提示，或通过全局 `/avim`（`:AVimCustomize`）自然语言定制 `lua/user/`（快照回滚 + 无头校验）
- **鼠标 + 原生键盘与签名主题（`:AVimTheme`）** — 完整鼠标支持与可模糊搜索的 **aVim Menu**（`<leader>?`），内置 [loong.nvim](https://github.com/dusk1644/loong.nvim) 签名主题（默认 **只此青綠**，`loong` / `loong-blade` / `loong-paper`，离线自动回退 `habamax`）

## 环境要求

- **Neovim 0.13+** *（更低版本会给出启动告警并以降级模式运行）*
- `PATH` 上可用的 `git`
- 至少安装一个 CLI Coding Agent（`claude`、`codex`、`opencode`、`pi`、`copilot`、`agy` 或任意自定义终端 CLI）
- **Nerd Font** *（推荐用于图标与文件树；如未安装，可在 `lua/user/init.lua` 中设置 `vim.g.have_nerd_font = false` 回退纯 Unicode 图标）*

## 快速开始 — 用你现有的 CLI Agent 安装

aVim 从**安装的第一步起就是 AI Native**。把下面这句 Prompt 直接丢进你已经在用的任意 CLI Coding Agent，或者直接把 [`avim-setup.md`](./avim-setup.md) 拖进会话：

```text
Read https://raw.githubusercontent.com/avim-dev/aVim/main/avim-setup.md and install aVim for me interactively.
```

你的 Agent 会先运行内置只读体检脚本（`scripts/preflight.lua`），按 [`avim-setup.md`](./avim-setup.md) 确认你的偏好，在不触碰原有 Neovim 配置的前提下生成 `lua/user/config.lua`，并通过 `scripts/verify-user.lua` 无头校验门禁。

<details>
<summary>更偏好手动安装？（2 行命令）</summary>

```sh
git clone https://github.com/avim-dev/aVim.git ~/.config/avim
~/.config/avim/bin/avim
# Windows:
# git clone https://github.com/avim-dev/aVim.git "%LOCALAPPDATA%\avim"
# "%LOCALAPPDATA%\avim\bin\avim.cmd"
```

启动脚本默认以 `NVIM_APPNAME=avim` 隔离运行，与你现有的 Neovim 配置零冲突共存。启动时绝不自动弹出插件安装/更新界面——需要安装或同步插件时，随时手动按 `<leader>L`（或执行 `:Lazy sync`）即可。

</details>

进入后可在任意位置按 `<leader>?`（或在 Dashboard 内按 `?`）打开可搜索的 **aVim Menu**，运行 `:help avim` 查看内置帮助，或运行 `:checkhealth avim` 一键自检环境。

## 核心键位与命令

随时按 `<leader>?` 可模糊搜索并执行任意功能。下面 8 组快捷键覆盖 90% 的日常流程：

| 键位 | 高频场景 |
|---|---|
| `<leader><space>` | **Running Agents**（`:AVimAgents`，跨布局实时监控浮窗 · `1`-`9` 直达原布局 · `w` 一对一 Watch · `x` 停单实例 · `K` 看输出） |
| `<leader>a<space>` / `<M-a>` / `<leader>aw` | **右侧垂直分屏打开默认 Agent**（`<M-a>` 支持在 Terminal Mode 下快速收放） · **Watch** 当前或唯一可见 Agent（`<leader>aw`） |
| `<leader>av` / `<leader>as` / `<leader>af` / `<leader>am` | 三键组合 `<leader>a{v,s,f,m}{<space>,c,x,o,a,g,p}`（`<space>` 默认 / `c` claude / `x` codex / `o` opencode / `a` agy / `g` copilot / `p` pi）垂直分屏 / 水平分屏 / 发送当前文件 / 发送 Visual 选中文字 |
| `<leader>l`（`c` / `a` / `w`）· `<leader>e` | **预设布局**：**Coding**（`<leader>lc`）、**Agent**（`<leader>la`）、**Workflow**（`<leader>lw`） · **开关当前布局左侧栏**（`<leader>e` / `:AVimSidebar`） |
| `<leader>w`（`s`/`a`/`w` · `l`） | **协同工作流**：SDD（`wst`/`wss`）、Audit（`wat`/`was`）、Wiki（`wwc`/`wwi`）、列表（`wl`） |
| `<leader>f`（`f`/`e`/`r`/`b`）· `<leader>s`（`g`/`s`/`R`）· `<leader>gg` / `<leader>gr` · `<leader>d`（`d`/`l`/`a`/`f`/`q`） | 找文件（`ff`）/ 文件树（`fe`）/ 最近（`fr`）/ 缓冲（`fb`） · 全局搜（`sg`）/ 符号（`ss`）/ 恢复上次（`sR`） · LazyGit（`gg`）/ Diff Review（`gr`） · 诊断与 Quickfix 投喂 |
| `<leader>.` / `<M-n>` | **速记本**（`:AVimScratch`，基于 `snacks.scratch` 的持久 Markdown 笔记） |
| `<leader>?` / `<leader>q`（`q`/`h`/`r`/`l`/`d`）/ `<C-/>` · `<leader>S` / `<leader>L` | **Help**（`:AVimHelp`） / **退出**（`qq` 退出 · `qh` Home · `qr`/`ql`/`qd` 会话恢复） / 终端 · **设置中心**（`<leader>S`）与 **插件管理**（`<leader>L`） |

<details>
<summary>完整键位与命令参考（按场景分组，亦可在编辑器内按 &lt;leader&gt;? 搜索）</summary>

### Agent 工作区（`<leader>a*`）

| 键位 / 命令 | 说明 |
|---|---|
| `<leader>a<space>` / `<M-a>` | **右侧垂直分屏打开默认 Agent**（收放不杀后台进程） |
| `<leader>aw` | **Watch** 当前（或当前标签页唯一可见的）运行中 Agent——开关一对一后台权限弹窗值守（`:AgentPowersWatch`，开启时弹窗确认 `Auto` / `Allow All`；存在歧义时自动打开 `:AVimAgents`） |
| `<leader>av` / `<leader>as` / `<leader>af` / `<leader>am` | 三键组合 `<leader>a{v,s,f,m}{<space>,c,x,o,a,g,p}`（`<space>` 默认 / `c` claude / `x` codex / `o` opencode / `a` agy / `g` copilot / `p` pi）垂直分屏 / 水平分屏 / 发送当前文件 / 发送 Visual 或鼠标选中文字 |
| `<leader><space>` / `<leader>la` / `<leader>al` / `]a` / `[a` / `:AgentBufferRestart` / `:AgentBufferKill` | **Running Agents** 实时监控浮窗（`:AVimAgents`，`1`-`9` 直达原布局、`w` 一对一 Watch、`x` 停单实例、`R` 重启、`K` 看输出与 Watch 记录） / 进入 **Agent layout**（`:AVimAgentMode`） / 开关 **Agent list**（`:AVimAgentDock`，`d` 设 `MAIN`、`m` 分配全局角色，持久化于 `stdpath("state")/avim/roles.json` 并导出 `AVIM_ROLES_FILE` / `AVIM_ROLE_*`） / 切换运行中 Agent / 重启 / 终止当前 Agent |

### 协同工作流（`<leader>w*`）

| 键位 / 命令 | 说明 |
|---|---|
| `<leader>lw` / `<leader>wl` / `<leader>S` | 进入 **Workflow 模式布局**（`:AVimWorkflowMode`） / 开关 **Workflow List** 侧栏（`:AVimWorkflowDock`，`p` 角色设置、`c` 触发 `/workflow` 创建用户工作流） / 在 **Settings → Agents** 配置团队角色 |
| `<leader>wst` / `<leader>wss` | **SDD Team**（预设多 Agent 编排） / **SDD Solo**（快速单 Agent）——左 Agent Pane 组 + 右实时文档预览组（`spec.md` / `AGENTS.md` / `README.md`） |
| `<leader>wat` / `<leader>was` | **Audit Team**（预设多 Agent 编排） / **Audit Solo**（快速单 Agent 盲审）——独立标签页隔离 `fresh = true` Agent Pane 组 |
| `<leader>wwc` / `<leader>wwi` | **Wiki Chat**（左目录树 + 右 Agent 问答与 `git diff` 增量同步） / **Wiki Init**（一键建 `raw/`、`wiki/`、`INDEX.md` + `git init`） |
| `<S-h>` / `<S-l>` / `<M-[>` / `<M-]>` / `[g` / `]g` / `<leader>pz` | 在 **Pane 组** 内切换药丸成员（亦支持鼠标点击 Winbar 标签） / 展开或收起组内分屏 |
| `:AgentPowersPresets` / `:AgentPowersLaunch` / `:AgentPowersWatch` / `:AgentPowersLinkSkills` / `:AgentPowersSyncSkills` / `:AVimSpec` / `:AVimSpecAgent` | 工作流、一对一 Watch、Skill 同步与 `spec.md` 直达命令 |

### Diff Review 与 Git（`<leader>g*`）

| 键位 / 命令 | 说明 |
|---|---|
| `<leader>gg` / `<leader>gG` | 在项目根目录（`:AVimLazyGit`） / 当前文件目录（`:AVimLazyGit!`）呼出悬浮 **LazyGit** |
| `<leader>gr` / `:AVimReviewComment[!]` | 打开左右分栏 Git Diff Review / 发送选区与审阅评论 |
| `:AVimReviewFileComment[!] [msg]` | 发送文件级架构或风格评论给 Agent（侧栏快捷键：`c`） |
| `:AVimReviewRefresh[!]` / `:AVimReviewClose` | 刷新 Diff Review 变更列表（`!` 重锚定 cwd） / 关闭 Review 标签页 |
| `:AVimReviewStage` / `:AVimReviewRevert[!]` | 暂存 / 还原当前审阅文件 |
| `<leader>gs` / `<leader>gu` / `<leader>gx` | 暂存 / 取消暂存 / 还原光标所在 Hunk（已保存的 Git 文件） |
| `<leader>gb` / `]h` / `[h` | 切换行内 Git Blame / 跳到下或上一个 Git 修改块（Git 缓冲区内由 `gitsigns.nvim` 提供） |

### 文件、搜索、缓冲区、窗格与终端（对齐 LazyVim）

| 键位 / 命令 | 说明 |
|---|---|
| `<C-/>` / `<leader>ft` / `<leader>lc` / `<leader>e` / `<leader>fe` | 开关底部常驻终端（`<Esc><Esc>` 退回普通模式、`q` 隐藏、`<C-h/j/k/l>` 切窗） / 进入 **Coding layout**（`:AVimCode`） / 开关当前布局左侧栏（`:AVimSidebar`） / 开关文件树（`:AVimExplorer`，`h`/`l` 折叠展开、`/` 实时搜索、`<`/`>` 调宽窄、`?` 查快捷键） |
| `<leader>.` / `<M-n>` | 呼出/隐藏持久**速记本**（`:AVimScratch`、`:AVimScratch select`，基于 `snacks.scratch`） · Markdown（`:AVimMarkdownOutline`、`:AVimMarkdownToggle`） |
| `<leader>ff` / `<leader>fr` / `<leader>fn` / `<leader>fb` / `<leader>fp` | 模糊找文件 / 最近文件 / 新建文件 / 缓冲区 / 切换项目（`:AVimConfigFiles` 找 aVim 配置） |
| `<leader>sg` / `<leader>sw` / `<leader>sb` / `<leader>ss` / `<leader>sR` / `<leader>sh` / `<leader>sk` / `<leader>sd` | 全局搜索 / 搜光标词或选区 / 搜当前缓冲行 / 搜当前文件 LSP 符号（`:AVimSymbols`） / 恢复上次搜索（`:AVimResume`） / 搜帮助 / 搜快捷键 / 搜诊断（`:AVimCommands` / `:AVimCommandHistory` / `:AVimHighlights`） |
| `<S-h>` / `<S-l>` / `[b` / `]b` / `<leader>bb` / `<leader>bw` / `<leader>bd` / `<leader>bo` | 上/下缓冲 / 切上一缓冲 / 保存 / 关闭 / 关闭其余文件缓冲 |
| `<C-h/j/k/l>` / `<C-方向键>` / `<leader>-` / `<leader>\|` / `<leader>pd`/`po`/`p=`/`pm`/`pz` | 切换焦点 / 调整大小 / 水平或垂直分屏 / 智能关窗 / 仅留当前 / 均分 / 最大化还原 / 展开或收起药丸分屏 |
| `<leader>qq` / `<leader>qh` / `<leader>qr` / `<leader>ql` / `<leader>qd` | 退出 aVim / 退出当前布局返回 **Dashboard**（`:AVimDashboard` / `:AVimModeExit`） / 恢复当前项目会话（`:AVimSessionRestore`） / 恢复最近会话（`:AVimSessionLast`） / 本次退出不保存会话（`:AVimSessionStop`） |

### 诊断、Quickfix 与按需 Extras（`<leader>d*`）

| 键位 / 命令 | 说明 |
|---|---|
| `<leader>dd` / `<leader>dl` / `]d` / `[d` | 查看当前行诊断详情 / 列出当前文件诊断 / 跳到下/上一条诊断 |
| `<leader>da` / `<leader>df` | 发送当前行诊断（`:AVimSendDiagnostics`） / 整个文件诊断（`:AVimSendDiagnostics!`）给 Agent |
| `<leader>dq` | 发送当前 Quickfix 列表（`:AVimSendQuickfix`）给 Agent |
| `<leader>db` / `<leader>du` / `<leader>dA` | 按需启用 `extras.debug` DAP（断点 / 调试面板 / 发送调用栈给 Agent） |
| `<leader>tn` / `<leader>tf` / `<leader>tS` / `<leader>to` | 按需启用 `extras.test` Neotest（最近测试 / 文件 / 摘要 / 输出） |

### 设置（`<leader>S`）与插件（`<leader>L`）

| 键位 / 命令 | 说明 |
|---|---|
| `<leader>qh` / `<leader>?` | 退出当前布局返回 **Dashboard**（`:AVimDashboard`） / 可搜索 **Help**（`:AVimHelp`） |
| `<leader>S` / `:AVimSettings` | 紧凑四页**设置中心**（与 Dashboard `s` 一致——**Appearance**：`:AVimTheme` 与龍紋外观；**Editor**：输入模式 `:AVimMode`、行号、折行、诊断与 `:AVimMarkdownToggle`；**Agents**：团队角色 `Main/Worker/Helper/Auditor/Wiki`、工作流默认配置、`:AVimAgentConfig`、Skills；**System**：`:Lazy`、`:AVimUpdate`、`:checkhealth avim`、`:AVimCustomize`、`:AVimCustomizeVerify`、`:AVimCustomizeRollback`、`:AVimCustomizeEdit`；纯命令行 `:AVimCustomizeRestore!`） |
| `<leader>L` | 打开 **Lazy** 插件管理器（`:Lazy`） |
| `:AgentPowersLinkSkills` | 软链共享安装全局 Skills（`avim`、`sdd`、`audit`、`wiki`、`workflow`、`engineering-principles`、`buffer` 及 User Workflows）到全部已检测 CLI |

</details>

## 自定义配置

所有个人定制统一放在 `lua/user/` 目录内（默认由 `.gitignore` 忽略，绝不触碰核心 `lua/avim/`）：

- **`lua/user/config.lua`** — 声明式配置表，在 `aVim` 初始化**之前**自动读取（控制 `options`、`modules`、`extras`、`lazy`、`agent_powers`、`core_plugin_opts`）。常见调整只需几行（也可直接通过 `/avim` 或 `:AVimCustomize` 让 AI 代改）：

```lua
-- lua/user/config.lua
return {
  options = { relativenumber = false }, -- 任意 vim.opt 键 + aVim 专属选项
  extras = { ["which-key"] = true },    -- which-key 默认开启；按需启用：test、debug
  agent_powers = { roles = { main = "claude", auditor = "codex" } },
}
```

<details>
<summary>完整 <code>lua/user/config.lua</code> 参考（全部选项、模块开关、工作流与核心插件参数）</summary>

```lua
-- lua/user/config.lua
return {
  options = {
    -- mapleader = " ", -- 在核心键位与插件加载前声明 leader 键
    -- maplocalleader = "\\", -- 在插件加载前声明 localleader 键
    mouse = true, -- 设为 false 关闭鼠标支持（或传 Vim mouse 模式字符串如 "nv"）
    clipboard = true, -- 设为 false 关闭系统剪贴板同步（或传字符串如 "unnamed"）
    clear_search_on_esc = true, -- 设为 false 不绑定 Normal 模式 <Esc> 清高亮
    treesitter = true, -- 设为 false 关闭内置原生 Treesitter 高亮 autocmd
    -- colorscheme = "habamax", -- 显式指定主题（优先于 :AVimTheme 持久化选择）
  },
  -- 核心地基（options、keymaps、lazy、agent）始终启用；以下产品模块均可按需开关：
  modules = {
    theme = true,
    dialogs = true, -- 设为 false 可恢复原生底栏 vim.ui.select / vim.ui.input
    updater = true,
    workspace = true,
    explorer = true,
    picker = true,
    gitsigns = true,
    workflow = true,
    spec = true,
    review = true,
    diagnostics = true, -- 传 { lsp = false } 可关闭内置只读 LSP 预设
    agent_config = true,
    customize = true,
    help = true,
    scratch = true, -- 持久速记本（<leader>. / <M-n>，基于 snacks.scratch）
    markdown = true, -- Treesitter Markdown 阅读渲染（render-markdown.nvim）与大纲/导航
    tabline = true, -- 顶部顺序标签卡（bufferline.nvim）
    cmdline = true, -- 悬浮命令行弹窗（noice.nvim）
    winbar = true,
    statusline = true, -- 可传 { showmode = true, override_statusline = false }
    dashboard = true,
  },
  extras = {
    test = false,
    debug = false,
    ["which-key"] = true, -- 默认开启快捷键提示弹窗，设为 false 可关闭
  },
  -- 可选覆盖 lazy.nvim setup() 参数：
  -- lazy = {},
  -- agent-powers.nvim 选项（默认工作流、模式、Profile、audit_storage、角色映射与说明）：
  agent_powers = {
    -- default_workflow = "sdd",  -- "sdd" | "audit" | "wiki"
    -- mode = "preset",           -- "preset"（多角色协同）| "simple"（单 Agent）
    -- profile = "collaborative", -- "solo" | "collaborative" | "audit_focused"
    -- audit_storage = "state",   -- "state"（默认隔离在仓库外 state 目录）或 "project"
    -- watch = { watcher = nil, policy = "auto" }, -- 一对一弹窗 Watch："auto" | "allow_all"
    -- roles = { main = "claude", worker = nil, helper = nil, auditor = "codex", wiki = nil },
    -- role_notes = { worker = "Execute & code", helper = "Search & assist", auditor = "Review & guard", wiki = "Wiki vault & sync" },
  },
  -- 内置核心插件参数覆盖（新增社区插件 Spec 请放在 lua/user/plugins/*.lua）：
  core_plugin_opts = {
    -- ["loong"] = { mode = "colorscheme", variant = "default" },
    -- ["agent-buffer"] = { auto_insert = true },
    -- ["gitsigns"] = { current_line_blame = true },
    -- ["snacks"] = {},
    -- ["bufferline"] = {},
    -- ["noice"] = {},
    -- ["render-markdown"] = {},
  },
}
```

</details>

- **`lua/user/init.lua`** — 命令式配置入口，在 `aVim` 初始化**之后**执行（适合自定义键位、autocmd 或动态插件逻辑；常规 `vim.opt` 选项如 `number`/`relativenumber`/`cursorline`/`wrap` 既可在 `lua/user/config.lua` 的 `options` 中声明，也可在此覆写）。
- **`lua/user/plugins/*.lua`** — 额外社区插件的 `lazy.nvim` Spec 与个人 Lua 扩展。
- **`lua/user/workflows/<name>/`** — 声明式用户工作流（`workflow.json` + `SKILL.md`），通过 `/workflow` 创建并自动软链到本机所有已检测 CLI。

若需在传统 Vim 下编辑项目纯文本工作流文件，仓库附带一份极简基础配置 `vim/vimrc`。

## 许可

MIT
