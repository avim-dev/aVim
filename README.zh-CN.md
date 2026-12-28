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

**Built on Neovim. Designed for Agentic Development.**

**aVim** 是一个基于 Neovim **0.13+** 构建的 **AI Native、轻量、克制** 的 Agentic Development Environment（ADE）。
它将任意 CLI Coding Agent 作为原生 Buffer 中的一等公民，配合人机协同的 AI 工作流工具包（内置 **SDD**、**Fresh-Context Audit** 与 **LLM Wiki**），把编辑器体验聚焦在**规划、验证、代码审阅、测试与调试**上——让 Agent 写出的代码更容易被验证、审查和信任，同时兼顾新手友好与资深 Neovim 用户的完整键盘自由。

> **脱胎于 [agent-buffer.nvim](https://github.com/dusk1644/agent-buffer.nvim)。**
> 如果你喜欢自己搭建、打磨个人 Neovim 配置，直接单独安装 `agent-buffer.nvim` 即可享受纯粹、零依赖的原生 CLI Agent Runtime；
> 如果你认同 `agent-buffer.nvim` 的理念，想开箱体验一整套轻量、克制的 AI-Native Neovim 开发环境，**aVim** 正是为你准备的。

## 架构层次

| 层次 | 组件 | 职责 |
|---|---|---|
| **Product Layer** | `aVim` | AI Native Dashboard、aVim Menu 命令中心、左右分栏 Diff Review、只读 LSP 与诊断投喂、Test/UAT/Debug、CLI Agent 配置编辑、轻量 Workspace |
| **Runtime Layer** | [agent-buffer.nvim](https://github.com/dusk1644/agent-buffer.nvim) | 任意 CLI Agent 原生 Terminal Buffer 托管（`claude`、`codex`、`opencode`、`pi`、`copilot`、`agy`）、智能 `<Esc>`、滚动转发、无 MCP 的 Agent ↔ Agent RPC |
| **Workflow Layer** | [agent-powers.nvim](https://github.com/dusk1644/agent-powers.nvim) | 内置三套线性工作流（**`sdd`**：`Spec → Implement → 零上下文收敛审计`、**`audit`**：`Audit → Fix → Re-Audit`、**`wiki`**：`Ingest → Query → 盲检` 复利式 LLM Wiki 知识库，外加自定义线性模板）、仓库外隔离盲审、返工闭环、人工门禁与内置 Skills |
| **Plugin Authoring** | [plugin-creator.nvim](https://github.com/dusk1644/plugin-creator.nvim) | AI 辅助本地 Neovim 插件脚手架、内置工程 Skill、隔离无头测试验证、热重载与独立仓库导出 |
| **Foundation Layer** | Neovim 0.13+ | 原生 Buffer/Window/Tab、filewatcher 驱动的 `autoread`、内置 Treesitter 与 LSP API |

## 核心特性

- **零冲突共存（`NVIM_APPNAME=aVim`）** — 配置与数据目录完全独立（Windows 下为 `aVim-data`，Linux/macOS 下为 `~/.local/share/aVim`），不碰原有 Neovim 配置
- **鼠标 + 原生键盘与 aVim Menu** — 默认开启鼠标支持（点击、滚轮、拖拽分屏、双击 Dashboard / Review 侧栏 / Workflow 状态板），完整保留原生 Vim 键盘体验与可模糊搜索的 **aVim Menu**（`<leader>?`）
- **策展默认审美与统一语义主题（`:AVimTheme`）** — 开箱内置 [loong.nvim](https://github.com/dusk1644/loong.nvim) 签名主题，默认采用 **只此青綠**（`song`）子主题（`loong` / `loong-blade` / `loong-paper`，离线自动回退 `habamax`），Dashboard、状态栏、Menu 与各工作台共享 `AVim*` 语义高亮，`<leader>uC` 一键切换并持久化至状态目录
- **原生 CLI Agent 与多 Agent 协同** — 多 Agent 并行运行、按最近聚焦精准投递，复用 `agent-buffer.nvim` 无 MCP 原生 RPC 跨 Agent 通信
- **SDD、Fresh-Context Audit 与 LLM Wiki 工作流（`agent-powers.nvim`）** — *充分定义，持续实现，独立审计。* 开箱内置 `sdd`、`audit` 与 `wiki`（既可配合 Vim 替代 Obsidian 管理个人知识库，也可作为项目知识库替代无状态 RAG）预设及自定义线性模板，默认将盲审报告隔离存放在仓库外状态目录（`audit_storage = "state"`），由证据预检与人工门禁把关收敛
- **原生左右分栏 Git Diff Review 与行内标记** — 三窗格工作台（支持中文/空格/重命名与 `+N/-M` 改动规模轮廓的变更文件树、`HEAD` 基准、依托 `autoread` 自动刷新的真实工作树 Buffer），支持文件/Hunk 级暂存与还原、文件级（`c`）与选区级（`<leader>ac`）评论投喂，以及 `gitsigns.nvim` 轻量行内标记与 Blame 切换
- **侧边栏文件树、轻量 Picker 与只读 LSP** — 一键开关侧边栏目录树（`<leader>e`，`nvim-tree.lua` 自带清晰 Unicode 缩进线与 Git 状态）、基于 `mini.pick` 的模糊找文件/搜索/切缓冲区（离线自动回退原生实现），并自动启用本机已安装的只读 LSP 导航（`gd`/`gr`/`K`）与诊断投喂（`<leader>ad`/`<leader>aD`）
- **AI 驱动的 Test、UAT 与 Debug** — 异步测试与 Quickfix 集成、失败输出投喂、可交互 `uat.md` 清单、复现上下文包（输出 + `git diff --stat`），以及按需懒加载的 `neotest` 和 `nvim-dap` Extras
- **原生 CLI Agent 配置编辑** — 统一编辑各 CLI 全局与项目配置（`settings.json`、`config.toml`、`CLAUDE.md`、`AGENTS.md`），走 Neovim 原生 `:write` 写盘并内置 JSON/JSONC 写前结构校验（`:w!` 强制写盘）及一键/关闭重启提示
- **AI 自配置与本地插件创作** — 在 `lua/user/` 内通过 `:AVimCustomize` 自然语言定制主题、键位、工作流或 Extras（自带快照回滚与核心完整性校验），或经 `plugin-creator.nvim`（`:PluginCreate`）脚手架生成、无头测试、热重载与独立导出本地插件

## 环境要求

- **Neovim 0.13+** *（更低版本会给出启动告警并以降级模式运行）*
- `PATH` 上可用的 `git`
- 至少安装一个 CLI Coding Agent（`claude`、`codex`、`opencode`、`pi`、`copilot` 或 `agy`）

## 快速开始 — 用你的 CLI Agent 安装

aVim 从**安装的第一步起就是 AI Native**。把下面这句 Prompt 直接丢进你的 CLI Coding Agent（`claude`、`codex`、`opencode`、`copilot`、`pi` 或 `agy`），或者直接把 [`avim-setup.md`](./avim-setup.md) 拖进会话：

```text
Read https://raw.githubusercontent.com/avim-dev/aVim/main/avim-setup.md and install aVim for me interactively.
```

你的 Agent 会先运行内置只读体检脚本（`scripts/preflight.lua`），按 [`avim-setup.md`](./avim-setup.md) 确认你的偏好，在不触碰原有 Neovim 配置的前提下生成 `lua/user/config.lua`，并通过 `scripts/verify-user.lua` 无头校验门禁。

<details>
<summary>更偏好手动安装？（3 行命令）</summary>

```sh
git clone https://github.com/avim-dev/aVim.git
cd aVim
./bin/avim          # macOS / Linux（Windows 运行 .\bin\avim.cmd）
```

启动脚本默认以 `NVIM_APPNAME=aVim` 隔离运行，与你现有的 Neovim 配置零冲突共存。首次启动需要联网自动引导 `lazy.nvim` 并拉取内置插件（若同级目录存在本地插件仓库，离线时自动回退加载）。

</details>

进入后可在任意位置按 `<leader>?`（或在 Dashboard 内按 `?`）打开可搜索的 **aVim Menu**，运行 `:help avim` 查看内置帮助，或运行 `:checkhealth avim` 一键自检环境。

## 核心键位与命令

随时按 `<leader>?` 可模糊搜索并执行任意功能。下面 9 组快捷键覆盖 90% 的日常流程：

| 键位 | 高频场景 |
|---|---|
| `<leader>?` / `<leader>h` / `<C-/>` | 可搜索 **aVim Menu**（`:AVimHelp`） / Dashboard（`:AVimDashboard`） / 开关底部终端 |
| `<leader>aa` / `<M-a>` | **右侧垂直分屏打开默认 Agent**（`<M-a>` 支持在 Terminal Mode 下快速收放） |
| `<leader>av` / `<leader>as` / `<leader>at` / `<leader>af` | 选择 Agent（`c` claude / `x` codex / `o` opencode / `a` agy / `g` copilot / `p` pi）垂直分屏 / 水平分屏 / 新标签页 / 带当前文件聊天 |
| `<leader>am`（`f` / `l` / `v` / `c` / `d` / `m`） | **发送到 Agent**：当前文件 / 当前行 / 选区 / 审阅评论 / 诊断 / 自定义消息 |
| `<leader>pp` / `<leader>p`（`s` / `a` / `w`） | **工作流**：运行默认（`<leader>pp`）、SDD（`<leader>psc`/`psa`/`pss`）、Audit（`<leader>par`/`pap`/`pas`）、Wiki（`<leader>pwr`/`pws`/`pwa`） |
| `<leader>e` / `<leader><space>` / `<leader>sg` | 开关文件树 / 找文件（`<leader>ff`） / 全局搜索 |
| `<leader>gr` / `<leader>tt` | 打开左右分栏 Git Diff Review / 异步运行项目测试（`:AVimTest`） |
| `<leader>u`（`C` / `m` / `c` / `u`） | **UI 与设置**：切换主题（`:AVimTheme`）、鼠标/Vim 模式（`:AVimMode`）、CLI 配置、AI 自配置 |

<details>
<summary>完整键位与命令参考（按场景分组，亦可在编辑器内按 &lt;leader&gt;? 搜索）</summary>

### Agent 工作区（`<leader>a*`）

| 键位 / 命令 | 说明 |
|---|---|
| `<leader>aa` / `<M-a>` | **右侧垂直分屏打开默认 Agent**（收放不杀后台进程） |
| `<leader>av` / `<leader>as` / `<leader>at` / `<leader>af` | 选择 Agent（`c` claude / `x` codex / `o` opencode / `a` agy / `g` copilot / `p` pi / 连按同键为默认）垂直分屏 / 水平分屏 / 新 Tab / 带当前文件聊天 |
| `<leader>amf` / `<leader>aml` / `<leader>amv` / `<leader>amm` | 带当前文件 / 当前行 / Visual 选区 / 自定义消息发给 Agent |
| `<leader>amc` / `<leader>amd` | 带审阅评论 / 当前行诊断发给 Agent |
| `]a` / `[a` / `:AVimAgentDock` / `:AgentBufferRestart` / `:AgentBufferKill` | 切换运行中 Agent / 开关右侧 Agent Dock / 重启 / 终止当前 Agent |

### 工作流：SDD、盲审 Audit 与 LLM Wiki（`<leader>p*`）

| 键位 / 命令 | 说明 |
|---|---|
| `<leader>pp` | **运行默认工作流**（默认 Agent 右侧分屏启动，进行中则打开下一步引导） |
| `<leader>psc` / `<leader>psa` / `<leader>pss` | **SDD**：初始化 SDD（对话生成 `spec.md`/`AGENTS.md`/`README.md`） / 修改已有 `spec.md`（+Agent） / Start develop（按 SDD 文档开始开发） |
| `<leader>par` / `<leader>pap` / `<leader>pas` | **Audit**：运行零上下文盲审 / 设置审计重点与提示语 / 角色与存储设置 |
| `<leader>pwr` / `<leader>pws` / `<leader>pwa` | **Wiki**：新建 raw 笔记并在保存时自动同步 / 同步 wiki / Wiki chatbot |
| `:AVimWorkflowNext` / `:AgentPowersStatus` / `:AgentPowersApprove!` / `:AgentPowersWorkflow` | 编排层直达命令（`agent-powers.nvim`） |

### Diff Review 与 Git（`<leader>g*`）

| 键位 / 命令 | 说明 |
|---|---|
| `<leader>gr` / `<leader>asc` | 打开左右分栏 Git Diff Review / 发送选区与评论（`:AVimReviewComment[!]`） |
| `:AVimReviewFileComment[!] [msg]` | 发送文件级架构或风格评论给 Agent（侧栏快捷键：`c`） |
| `:AVimReviewRefresh[!]` / `:AVimReviewClose` | 刷新 Diff Review 变更列表（`!` 重锚定 cwd） / 关闭 Review 标签页 |
| `:AVimReviewStage` / `:AVimReviewRevert[!]` | 暂存 / 还原当前审阅文件 |
| `<leader>gs` / `<leader>gu` / `<leader>gx` | 暂存 / 取消暂存 / 还原光标所在 Hunk（已保存的 Git 文件） |
| `<leader>gb` | 切换行内 Git Blame（Git 缓冲区内由 `gitsigns.nvim` 提供） |

### 文件、搜索、缓冲区、窗口、标签页与终端（对齐 LazyVim）

| 键位 / 命令 | 说明 |
|---|---|
| `<C-/>` / `<leader>e` | 开关底部常驻终端 / 开关文件树（`:AVimExplorer`） |
| `<leader><space>` / `<leader>ff` / `<leader>fr` / `<leader>fn` / `<leader>fb` / `<leader>fp` | 模糊找文件 / 最近文件 / 新建文件 / 缓冲区 / 切换项目 |
| `<leader>sg` / `<leader>sw` / `<leader>sb` / `<leader>sh` / `<leader>sk` / `<leader>sd` | 全局搜索 / 搜光标词或选区 / 搜当前缓冲行 / 搜帮助 / 搜快捷键 / 搜诊断 |
| `<S-h>` / `<S-l>` / `[b` / `]b` / `<leader>bb` / `<leader>bn` / `<leader>bw` / `<leader>bd` / `<leader>bo` | 上/下缓冲 / 切上一缓冲 / 新建 / 保存 / 关闭 / 关闭其余文件缓冲 |
| `<C-h/j/k/l>` / `<C-方向键>` / `<leader>-` / `<leader>\|` / `<leader>w*`（`w-`/`w\|`/`wd`/`wo`/`w=`/`wm`） | 切换焦点 / 调整大小 / 水平或垂直分屏 / 关窗 / 均分 / 最大化还原 |
| `<leader><tab>`（`<tab>`/`d`/`]`/`[`/`o`） / `<leader>qc` / `<leader>qq` | 标签页（新建/关闭/下/上/仅留当前） / 智能关窗 / 退出 aVim |
| `<leader>dd` / `]d` / `[d` / `<leader>amd` | 浮窗查看诊断 / 跳转诊断 / 发送当前行诊断给 Agent |

### Test、UAT 与 Debug（`<leader>t*` 与 `<leader>d*`）

| 键位 / 命令 | 说明 |
|---|---|
| `<leader>tt` / `<leader>tl` | 异步运行项目测试（`:AVimTest`，`:AVimTestStop` 中止运行） / 重跑上次测试 |
| `<leader>ts` / `<leader>tq` | 发送上次测试失败输出（`:AVimTestSend[!]`） / Quickfix 列表（`:AVimTestQuickfixSend`）给 Agent |
| `<leader>tu` / `<leader>tx` | 打开 UAT 验收清单 + Tester Agent / 切换 `- [ ]` 勾选项（`uat.md` 内生效） |
| `<leader>tn/tf/tS/to` | 按需启用 `extras.test` Neotest（最近测试 / 文件 / 摘要 / 输出） |
| `<leader>dr` / `<leader>ds` / `<leader>dl` | 运行调试复现（`:AVimDebugRun[!]`，`:AVimDebugStop`） / 发送复现包 / 发送日志尾部（`:AVimDebugLog`） |
| `<leader>db/du/dA` | 按需启用 `extras.debug` DAP（断点 / UI / 发送调用栈给 Agent） |

### UI、设置、自配置与插件（`<leader>u*`）

| 键位 / 命令 | 说明 |
|---|---|
| `<leader>h` / `<leader>?` / `<leader>uh` | 打开 Dashboard（`:AVimDashboard`） / 可搜索 aVim Menu（`:AVimHelp`） / `:checkhealth avim` |
| `<leader>uC` / `<leader>um` / `<leader>uc` / `<leader>uu` / `<leader>uU` | 切换主题 / 鼠标或 Vim 模式（`:AVimMode`） / 编辑 CLI 配置 / AI 自配置 / 更新 aVim |
| `<leader>ul` / `<leader>uw` / `<leader>ud` | 开关行号 / 自动折行 / 诊断显示 |
| `:PluginCreate` / `:PluginList` / `:AgentPowersSyncSkills` | AI 创建或管理本地插件 / 同步工作流 Skills |

</details>

## 自定义配置

所有个人定制统一放在 `lua/user/` 目录内（默认由 `.gitignore` 忽略，绝不触碰核心 `lua/avim/`）：

- **`lua/user/config.lua`** — 声明式配置表，在 `aVim` 初始化**之前**自动读取（控制 `options`、`modules`、`extras`、`lazy`、`workflows`、`agent_powers`、`plugin_creator`、`core_plugin_opts`）。常见调整只需几行（也可直接运行 `:AVimCustomize` 让 AI 代改）：

```lua
-- lua/user/config.lua
return {
  options = { relativenumber = false }, -- 任意 vim.opt 键 + aVim 专属选项
  extras = { ["which-key"] = true },    -- 按需启用：test、debug、which-key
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
    updater = true,
    workspace = true,
    explorer = true,
    picker = true,
    gitsigns = true,
    plugin_creator = true,
    workflow = true,
    spec = true,
    review = true,
    diagnostics = true, -- 传 { lsp = false } 可关闭内置只读 LSP 预设
    test = true,
    debug = true,
    agent_config = true,
    customize = true,
    help = true,
    winbar = true,
    statusline = true, -- 可传 { showmode = true, override_statusline = false }
    dashboard = true, -- 可传 { tree = true, agent_dock = true } 单独开关三栏驾驶舱侧栏
  },
  extras = {
    test = false,
    debug = false,
    ["which-key"] = true, -- 默认开启快捷键提示弹窗，设为 false 可关闭
  },
  -- 可选覆盖 lazy.nvim setup() 参数：
  -- lazy = {},
  -- 直接透传给 agent-powers.nvim 的自定义线性工作流：
  workflows = {
    -- refactor = {
    --   description = "基于规格的渐进式安全重构（含零上下文审计）",
    --   stages = {
    --     { name = "spec", role = "main", artifact = "refactor-spec.md" },
    --     { name = "refactor", role = "main", artifact = "refactor-spec.md" },
    --     { name = "audit", role = "auditor", artifact = "audit-round-{round}.md", fresh_context = true, rework_stage = "refactor" },
    --   },
    -- },
  },
  -- agent-powers.nvim 完整选项（多维真相文档集、全量盲审北极星、audit_storage、角色映射、产物文件名、默认工作流、门禁开关）：
  agent_powers = {
    -- default_workflow = "sdd", -- 内置预设："sdd" | "audit" | "wiki"
    -- audit_storage = "state", -- "state"（默认隔离在仓库外 state 目录）或 "project"
    -- docs = { "README.md", "product.md", "AGENTS.md", "checklist.md" }, -- 默认 nil 自动发现项目真相 Markdown
    -- audit_brief = "客观、批判性审计代码与架构，追求优雅简洁与职责边界清晰。",
    -- roles = { main = "claude", auditor = "codex" },
    -- artifacts = { spec = "spec.md", audit = "audit-round-{round}.md", wiki_log = "wiki/log.md", wiki_index = "wiki/index.md" },
    -- require_approval = true,
  },
  -- 为 lua/user/local/ 下的本地自造插件透传显式配置：
  plugin_creator = {
    -- plugin_opts = { my_tool = { enabled = true } },
  },
  -- 内置核心插件参数覆盖（新增社区插件 Spec 请放在 lua/user/plugins/*.lua）：
  core_plugin_opts = {
    -- ["loong"] = { mode = "colorscheme", variant = "default" },
    -- ["agent-buffer"] = { auto_insert = true },
    -- ["gitsigns"] = { current_line_blame = true },
    -- ["mini.pick"] = {},
    -- ["nvim-tree"] = {},
  },
}
```

</details>

- **`lua/user/init.lua`** — 命令式配置入口，在 `aVim` 初始化**之后**执行（适合自定义键位、autocmd 或动态插件逻辑；常规 `vim.opt` 选项如 `number`/`relativenumber`/`cursorline`/`wrap` 既可在 `lua/user/config.lua` 的 `options` 中声明，也可在此覆写）。
- **`lua/user/plugins/*.lua`** — 额外社区插件的 `lazy.nvim` Spec 与覆写（使用 AI 从零创作的独立本地插件统一放在 `lua/user/local/`，通过 `:PluginCreate` 管理）。

若需在传统 Vim 下编辑项目纯文本工作流文件，仓库附带一份极简基础配置 `vim/vimrc`。

## 许可

MIT
