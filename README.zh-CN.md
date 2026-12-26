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
它将任意 CLI Coding Agent 作为原生 Buffer 中的一等公民，配合固定的多 Agent 研发工作流，把编辑器体验聚焦在**规划、代码审阅、测试与调试**上——既让没有 Vim 经验的开发者可以直观上手，也为资深 Neovim 用户保留完整的键盘效率与可定制自由。

> **脱胎于 [agent-buffer.nvim](https://github.com/pyman666/agent-buffer.nvim)。**
> 如果你喜欢自己搭建、打磨个人 Neovim 配置，直接单独安装 `agent-buffer.nvim` 即可享受纯粹、零依赖的原生 CLI Agent Runtime；
> 如果你认同 `agent-buffer.nvim` 的理念，想开箱体验一整套轻量、克制的 AI-Native Neovim 开发环境，**aVim** 正是为你准备的。

## 架构层次

| 层次 | 组件 | 职责 |
|---|---|---|
| **Product Layer** | `aVim` | AI Native Dashboard、aVim Menu 命令中心、左右分栏 Diff Review、只读 LSP 与诊断投喂、Test/UAT/Debug、CLI Agent 配置编辑、轻量 Workspace |
| **Runtime Layer** | [agent-buffer.nvim](https://github.com/pyman666/agent-buffer.nvim) | 任意 CLI Agent 原生 Terminal Buffer 托管（`claude`、`codex`、`opencode`、`pi`、`copilot`、`agy`）、智能 `<Esc>`、滚动转发、无 MCP 的 Agent ↔ Agent RPC |
| **Workflow Layer** | [agent-powers.nvim](https://github.com/pyman666/agent-powers.nvim) | **Spec-Driven, Audit-Centered** 工作流（`sdd`：`Spec → Implement → 零上下文收敛审计`，`audit`：`Audit → Fix → Re-Audit`，支持自定义线性模板）、快照绑定独立审计轮次、返工修复闭环、人工门禁与内置 Skills |
| **Plugin Authoring** | [plugin-creator.nvim](https://github.com/pyman666/plugin-creator.nvim) | AI 辅助本地 Neovim 插件脚手架、内置工程 Skill、隔离无头测试验证、热重载与独立仓库导出 |
| **Foundation Layer** | Neovim 0.13+ | 原生 Buffer/Window/Tab、filewatcher 驱动的 `autoread`、内置 Treesitter 与 LSP API |

## 核心特性

- **零冲突共存（`NVIM_APPNAME=aVim`）** — 配置与数据目录完全独立（Windows 下为 `aVim-data`，Linux/macOS 下为 `~/.local/share/aVim`），不碰原有 Neovim 配置
- **双轨互补交互与单一命令中心** — 默认开启鼠标支持（点击聚焦、滚轮滚动、拖拽分屏、双击 Dashboard/Review/Workflow 条目），同时完整保留原生 Vim 键盘体验，并提供可模糊搜索的 **aVim Menu**（`<leader>?` / `:AVimHelp [query]`）
- **统一视觉语言与主题切换（`:AVimTheme`）** — Dashboard、状态栏与各面板共享 `AVim*` 语义高亮，`<leader>aT` 一键切换内置/社区主题并持久化至状态目录，零重依赖
- **原生 CLI Agent 与多 Agent 协同** — 支持多 Agent 并行运行、按最近聚焦精准投递消息，并复用 `agent-buffer.nvim` 原生 RPC 跨 Agent 通信
- **SDD + 零上下文收敛审计工作流（`agent-powers.nvim`）** — 内置 `sdd`（`Spec → Implement → Fresh-Context Audit`）与独立 `audit`（`Audit → Fix → Re-Audit`）两套核心预设并支持自定义线性模板：单 Agent 持续实现，多轮物理清零上下文的独立只读审计（`audit-round-N.md`，多 CLI 自动异构）绑定代码快照反复挑刺，通过 `:AgentPowersRework` 修复并再次审计直到收敛
- **原生左右分栏 Git Diff Review 与行内变更标记** — 三窗格工作台（完整支持中文/空格/重命名的变更文件树、`HEAD` 基准窗格、依托 `autoread` 自动刷新的真实工作树 Buffer），支持文件级暂存/还原与 Hunk 级暂存/取消暂存/还原（`<leader>gs` / `gu` / `gx`）、`<leader>ac` 评论投喂，以及 `gitsigns.nvim` 提供的轻量行内变更标记与 Blame 切换（`<leader>gb`）
- **轻量模糊查找与全局搜索（Picker）** — 基于零依赖 `mini.pick`（`<leader>ff` / `<leader>fg` / `<leader>fb`），离线无插件时无缝回退至 Neovim 原生选择与 `:vimgrep`
- **内置轻量只读 LSP 与诊断投喂** — PATH 检测到已安装的语言服务器（`lua_ls`、`basedpyright`、`pyright`、`ts_ls`、`gopls`、`rust_analyzer`、`clangd`）时零配置启用 `gd`/`gr`/`K` 阅读导航，并支持 `<leader>ad`/`<leader>aD` 一键将诊断报错发给 Agent
- **AI 驱动的 Test、UAT 与 Debug** — 异步测试执行与 Quickfix 集成、失败输出一键投喂、可交互 UAT 清单（`<leader>tx` 勾选）、复现命令捕获（日志 + `git diff --stat`），以及按需懒加载的 `neotest` 和 `nvim-dap` Extras
- **原生 CLI Agent 配置编辑** — 统一发现并原生编辑各 CLI 全局与项目配置文件（`settings.json`、`config.toml`、`CLAUDE.md`、`AGENTS.md` 等），写盘前内置轻量 JSON/JSONC/TOML 结构校验（支持 `:w!` 强制写盘）与原子临时文件替换、`<leader>aR` 一键重启及保存关闭后自动询问重启
- **AI 自配置与自写插件（`:AVimCustomize` / `:PluginCreate`）** — 用自然语言通过 `:AVimCustomize` 在 `lua/user/` 层定制主题、键位、自定义工作流或 Extras（自带快照回滚 `:AVimCustomizeRollback[!]`、事后完整性校验与恢复 `:AVimCustomizeVerify` / `:AVimCustomizeRestore!` / `:AVimCustomizeAcceptBaseline!`）；需要从零编写独立小插件时，通过 `plugin-creator.nvim`（`<leader>aN` / `<leader>aM`）完成脚手架生成、无头测试、热重载与独立仓库导出

## 环境要求

- **Neovim 0.13+**
- `PATH` 上可用的 `git`
- 至少安装一个 CLI Coding Agent（`claude`、`codex`、`opencode`、`pi`、`copilot` 或 `agy`）

## 快速开始 — 用你的 CLI Agent 安装

aVim 从**安装的第一步起就是 AI Native**。把下面这句 Prompt 直接丢进你的 CLI Coding Agent（`claude`、`codex`、`opencode`、`copilot`、`pi` 或 `agy`），或者直接把 [`avim-setup.md`](./avim-setup.md) 拖进会话：

```text
Read https://raw.githubusercontent.com/avim-dev/aVim/main/avim-setup.md and install aVim for me interactively.
```

你的 Agent 会先运行内置只读体检脚本（`scripts/preflight.lua`），逐项向你确认共存方式、档位、主力与审阅 CLI Agent、主题及可选 Extras，在不触碰你原有 Neovim 配置的前提下生成 `lua/user/config.lua`，并强制通过 `scripts/verify-user.lua` 无头校验门禁。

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

| 键位 / 命令 | 说明 |
|---|---|
| `<leader>h` / `<leader>?` / `<leader>H` | 打开 Dashboard（`:AVimDashboard`，其内可用 `?`） / 可搜索 aVim Menu（`:AVimHelp [query]`，`/` 关键字过滤） / `:checkhealth avim` |
| `<leader>aa` / `<leader>aA` | 打开默认 CLI Agent / 选择 Profile（垂直分屏） |
| `<leader>an` / `<leader>at` | 新建 Agent Buffer（垂直分屏） / 新 Tab 打开 Agent |
| `<leader>ar` / `<leader>ak` | 重启 / 终止当前 Agent Buffer |
| `<leader>as` / `<leader>af` | 切换运行中的 Agent / 带当前文件路径打开 Agent |
| `<leader>al` / `<leader>av` | 发送当前行 / Visual 选区给 Agent（`<leader>aL` / `<leader>aV` 同时回车提交） |
| `<leader>aws` / `<leader>awW` / `<leader>aww` | 启动默认 `sdd` 工作流 / 选择工作流（`sdd` / `audit` / 自定义） / 打开 Spec & Audit 状态板 |
| `<leader>awr` / `<leader>awd` / `<leader>awb` | 运行/重试当前阶段（`:AgentPowersRun`） / 开启新一轮零上下文独立审计（`:AgentPowersAudit [angle]`） / 打回修复审计发现（`:AgentPowersRework[!]`） |
| `<leader>awa` / `<leader>awA` / `:AgentPowersMarkReady` | 通过当前人工门禁 / 通过并启动下一阶段 / 标记当前阶段就绪进入门禁 |
| `<leader>awf` / `<leader>awx` | 聚焦阶段 Agent / 暂停工作流（`:AgentPowersResume` 恢复，`:AgentPowersStop!` 终止） |
| `<leader>awk` | 同步内置 `agent-powers` Skills（`:AgentPowersSyncSkills[!]`） |
| `<leader>ap` / `<leader>aP` | 编辑项目计划 / 分屏打开 Planner Agent 共创 |
| `<leader>gr` / `<leader>ac` | 打开左右分栏 Git Diff Review（`:AVimReviewRefresh`、`:AVimReviewStage`、`:AVimReviewRevert[!]`） / 发送选区与评论（`:AVimReviewComment[!]`） |
| `<leader>gs` / `<leader>gu` / `<leader>gx` / `<leader>gb` | 暂存 / 取消暂存 / 还原光标所在 Hunk / 切换行内 Git Blame（Git 缓冲区内生效） |
| `<leader>ff` / `<leader>fg` / `<leader>fb` | 模糊找文件（`:AVimFiles`） / 全局搜索（`:AVimGrep`） / 切换缓冲区（`:AVimBuffers`） |
| `<leader>w` / `<leader>q` | 保存当前缓冲区 / 关闭当前窗口 |
| `<leader>dd` / `]d` / `[d` | 浮窗查看当前行诊断 / 跳转下一条或上一条诊断 |
| `<leader>ad` / `<leader>aD` | 发送当前行 / 整文件诊断报错给 Agent（`:AVimSendDiagnostics[!]`） |
| `<leader>tt` / `<leader>tl` | 异步运行项目测试 / 重跑上次测试（`:AVimTest`，`:AVimTestStop` 中止运行） |
| `<leader>ts` / `<leader>tq` | 发送上次测试失败输出（`:AVimTestSend[!]`） / Quickfix 列表（`:AVimTestQuickfixSend`）给 Agent |
| `<leader>tu` / `<leader>tx` | 打开 UAT 验收清单 + Tester Agent / 切换 `- [ ]` 勾选项（`uat.md` 内生效） |
| `<leader>dr` / `<leader>ds` / `<leader>dl` / `<leader>dA` | 运行调试复现（`:AVimDebugRun[!]`，`:AVimDebugStop` 中止运行） / 发送复现包 / 发送日志尾部（`:AVimDebugLog`） / 发送 DAP 调用栈（`extras.debug`） |
| `<leader>aC` / `<leader>aR` | 编辑 CLI Agent 配置（`:AVimAgentConfig`） / 在配置 Buffer 内一键重启对应 Agent |
| `<leader>aT` / `:AVimUpdate` | 切换配色主题（`:AVimTheme [name]`） / 更新 aVim（`git pull --ff-only`）并同步插件（`:AVimUpdate!` 跳过 `:Lazy sync`） |
| `<leader>aU` / `<leader>aN` / `<leader>aM` | AI 自配置 aVim（`:AVimCustomize`） / AI 创建本地插件（`:PluginCreate`） / 管理本地插件（`:PluginList`） |

## 自定义配置

所有个人定制统一放在 `lua/user/` 目录内（默认由 `.gitignore` 忽略，绝不触碰核心 `lua/avim/`）：

- **`lua/user/config.lua`** — 声明式配置表，在 `aVim` 初始化**之前**自动读取（控制 `options`、`modules`、`extras`）：

```lua
-- lua/user/config.lua
return {
  options = {
    mouse = true, -- 设为 false 关闭鼠标支持（或传 Vim mouse 模式字符串如 "nv"）
    clipboard = true, -- 设为 false 关闭系统剪贴板同步（或传字符串如 "unnamed"）
    clear_search_on_esc = true, -- 设为 false 不绑定 Normal 模式 <Esc> 清高亮
    treesitter = true, -- 设为 false 关闭内置原生 Treesitter 高亮 autocmd
    -- colorscheme = "habamax", -- 显式指定主题（优先于 :AVimTheme 持久化选择）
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
    diagnostics = true, -- 传 { lsp = false } 可关闭内置只读 LSP 预设
    test = true,
    debug = true,
    agent_config = true,
    customize = true,
    help = true,
    statusline = true, -- 可传 { showmode = true, override_statusline = false }
    dashboard = true,
  },
  extras = {
    test = false,
    debug = false,
    ["which-key"] = false,
  },
  -- 直接透传给 agent-powers.nvim 的自定义线性工作流：
  workflows = {
    -- refactor = {
    --   description = "基于规格的渐进式安全重构（含零上下文审计）",
    --   stages = {
    --     { name = "spec", role = "main", artifact = "refactor-spec.md" },
    --     { name = "refactor", role = "main", artifact = "refactor-spec.md" },
    --     { name = "audit", role = "auditor", artifact = "audit-round-{round}.md", fresh_context = true, rework_to = "refactor" },
    --   },
    -- },
  },
  -- agent-powers.nvim 完整选项（角色映射、产物文件名、默认工作流、门禁开关）：
  agent_powers = {
    -- default_workflow = "sdd", -- 内置预设："sdd" | "audit"
    -- roles = { main = "claude", auditor = "codex" },
    -- artifacts = { spec = "spec.md", audit = "audit-round-{round}.md" },
    -- require_approval = true,
  },
  -- 为 lua/user/local/ 下的本地自造插件透传显式配置：
  plugin_creator = {
    -- plugin_opts = { my_tool = { enabled = true } },
  },
  -- 内置核心插件参数覆盖（新增社区插件 Spec 请放在 lua/user/plugins/*.lua）：
  core_plugin_opts = {
    -- ["agent-buffer"] = { auto_insert = true },
    -- ["gitsigns"] = { current_line_blame = true },
    -- ["mini.pick"] = {},
  },
}
```

- **`lua/user/init.lua`** — 命令式配置入口，在 `aVim` 初始化**之后**执行（可覆写 `number`/`relativenumber`/`cursorline`/`wrap` 等默认编辑选项、主题配色、自定义键位与 autocmd）。
- **`lua/user/plugins/*.lua`** — 额外社区插件的 `lazy.nvim` Spec 与覆写（使用 AI 从零创作的独立本地插件统一放在 `lua/user/local/`，通过 `:PluginCreate` 管理）。

若需在传统 Vim 下编辑项目纯文本工作流文件，仓库附带一份极简基础配置 `vim/vimrc`。

## 许可

MIT
