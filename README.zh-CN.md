# aVim

[English](./README.md)

<div align="center">
  <img src="https://img.shields.io/badge/Neovim-0.13%2B-57A143?logo=neovim&logoColor=white" alt="Neovim 0.13+" />
  <img src="https://img.shields.io/badge/Lua-%E2%9C%93-2C2D72?logo=lua&logoColor=white" alt="Lua" />
  <img src="https://img.shields.io/badge/Windows-%E2%9C%93-0078D4?logo=windows&logoColor=white" alt="Windows" />
  <img src="https://img.shields.io/badge/macOS-%E2%9C%93-000000?logo=apple&logoColor=white" alt="macOS" />
  <img src="https://img.shields.io/badge/Linux-%E2%9C%93-FCC624?logo=linux&logoColor=black" alt="Linux" />
  <img src="https://img.shields.io/badge/license-MIT-3DA639?logo=opensourceinitiative&logoColor=white" alt="MIT" />
</div>

**Built on Neovim. Designed for Agentic Development.**

**aVim** 是一个基于 Neovim **0.13+** 构建的 **AI Native、轻量、克制** 的 Agentic Development Environment（ADE）。
它将任意 CLI Coding Agent 作为原生 Buffer 中的一等公民，配合固定的多 Agent 研发工作流，把编辑器体验聚焦在**规划、代码审阅、测试与调试**上——既让没有 Vim 经验的开发者可以直观上手，也为资深 Neovim 用户保留完整的键盘效率与可定制自由。

## 架构层次

| 层次 | 组件 | 职责 |
|---|---|---|
| **Product Layer** | `aVim` | AI Native Dashboard、操作速查面板、左右分栏 Diff Review、只读 LSP 与诊断投喂、Test/UAT/Debug、CLI Agent 配置编辑、轻量 Workspace |
| **Workflow Layer** | [agent-powers.nvim](https://github.com/pyman666/agent-powers.nvim) | 固定 `Plan → Implement → Cross-Review → Verify` 多 Agent 工作流、异构角色映射、人工确认门禁、内置生命周期 Skills |
| **Runtime Layer** | [agent-buffer.nvim](https://github.com/pyman666/agent-buffer.nvim) | 任意 CLI Agent 原生 Terminal Buffer 托管（`claude`、`codex`、`opencode`、`pi`、`copilot`、`agy`）、智能 `<Esc>`、滚动转发、无 MCP 的 Agent ↔ Agent RPC |
| **Foundation Layer** | Neovim 0.13+ | 原生 Buffer/Window/Tab、filewatcher 驱动的 `autoread`、内置 Treesitter 与 LSP API |

## 核心特性

- **零冲突共存（`NVIM_APPNAME=aVim`）** — 配置与数据目录完全独立（Windows 下为 `aVim-data`，Linux/macOS 下为 `~/.local/share/aVim`），不碰原有 Neovim 配置
- **双轨互补交互** — 默认开启鼠标支持（点击聚焦、滚轮滚动、拖拽分屏、双击 Dashboard/Review/Workflow 条目），同时完整保留原生 Vim 键盘体验，并内置交互式操作速查面板（`<leader>?`）
- **原生 CLI Agent 与多 Agent 协同** — 支持多 Agent 并行运行、按最近聚焦精准投递消息，并复用 `agent-buffer.nvim` 原生 RPC 跨 Agent 通信
- **固定多 Agent 研发工作流（`agent-powers.nvim`）** — `Plan → Implement → Cross-Review → Verify` 四阶段主干闭环，纯文本 Markdown 产物、人工确认门禁、异常退出安全接管，以及一键同步内置 Skills（`:AgentPowersSyncSkills`）
- **原生左右分栏 Git Diff Review** — 三窗格工作台（完整支持中文/空格/重命名的变更文件树、`HEAD` 基准窗格、依托 `autoread` 自动刷新的真实工作树 Buffer），支持文件暂存/还原及 `<leader>ac` 带路径、行号与评论一键投喂 Agent
- **内置轻量只读 LSP 与诊断投喂** — PATH 检测到已安装的语言服务器（`lua_ls`、`basedpyright`、`pyright`、`ts_ls`、`gopls`、`rust_analyzer`、`clangd`）时零配置启用 `gd`/`gr`/`K` 阅读导航，并支持 `<leader>ad`/`<leader>aD` 一键将诊断报错发给 Agent
- **AI 驱动的 Test、UAT 与 Debug** — 异步测试执行与 Quickfix 集成、失败输出一键投喂、可交互 UAT 清单（`<leader>tx` 勾选）、复现命令捕获（日志 + `git diff --stat`），以及按需懒加载的 `neotest` 和 `nvim-dap` Extras
- **原生 CLI Agent 配置编辑** — 统一发现并原生编辑各 CLI 全局与项目配置文件（`settings.json`、`config.toml`、`CLAUDE.md`、`AGENTS.md` 等），写盘前内置 JSON/JSONC/TOML 语法校验，`<leader>aR` 一键重启对应 Agent
- **AI 自配置与自写插件（`:AVimCustomize`）** — 用自然语言让 Agent 在严格隔离的 `lua/user/` 层修改主题/键位/Extras 或编写轻量本地插件，自带自动备份回滚（`:AVimCustomizeRollback`）与无头 Neovim 启动校验（`:AVimCustomizeVerify`）

## 环境要求

- **Neovim 0.13+**
- `PATH` 上可用的 `git`
- 至少安装一个 CLI Coding Agent（`claude`、`codex`、`opencode`、`pi`、`copilot` 或 `agy`）

## 快速开始

```sh
git clone https://github.com/avim-dev/aVim.git
cd aVim
```

零冲突启动（不影响现有 Neovim 配置；启动脚本默认以仓库目录名作为 `NVIM_APPNAME`，默认为 `aVim`，也可通过环境变量覆盖）：

```powershell
# Windows
.\bin\avim.cmd
```

```sh
# macOS / Linux
./bin/avim
```

进入后可在任意位置按 `<leader>?`（或在 Dashboard 内按 `?`）打开交互式**操作速查面板**，或运行 `:checkhealth avim` 一键自检环境。

## 核心键位与命令

| 键位 / 命令 | 说明 |
|---|---|
| `<leader>h` / `<leader>?` | 打开 Dashboard（`:AVimDashboard`，其内可用 `?`） / 全局操作速查面板（`:AVimHelp`） |
| `<leader>aa` / `<leader>aA` | 打开默认 CLI Agent / 选择 Profile（垂直分屏） |
| `<leader>an` / `<leader>at` | 新建 Agent Buffer（垂直分屏） / 新 Tab 打开 Agent |
| `<leader>ar` / `<leader>ak` | 重启 / 终止当前 Agent Buffer |
| `<leader>as` / `<leader>af` | 切换运行中的 Agent / 带当前文件路径打开 Agent |
| `<leader>al` / `<leader>av` | 发送当前行 / Visual 选区给 Agent（`<leader>aL` / `<leader>aV` 同时回车提交） |
| `<leader>aws` / `<leader>aww` | 启动 `agent-powers` 工作流 / 打开可视化工作流状态板 |
| `<leader>awr` / `:AgentPowersMarkReady` | 运行/重试当前阶段 / 标记阶段完成进入人工门禁 |
| `<leader>awa` / `<leader>awA` | 通过当前人工门禁 / 通过并立即启动下一阶段 |
| `<leader>awf` / `<leader>awx` | 聚焦阶段 Agent / 暂停工作流（`:AgentPowersResume` 恢复，`:AgentPowersStop!` 终止） |
| `<leader>awk` | 同步内置 `agent-powers` Skills（`:AgentPowersSyncSkills[!]`） |
| `<leader>ap` / `<leader>aP` | 编辑项目计划 / 分屏打开 Planner Agent 共创 |
| `<leader>gr` / `<leader>ac` | 打开左右分栏 Git Diff Review（`:AVimReviewStage`、`:AVimReviewRevert[!]`） / 发送选区与评论（`:AVimReviewComment[!]`） |
| `<leader>ad` / `<leader>aD` | 发送当前行 / 整文件诊断报错给 Agent（`:AVimSendDiagnostics[!]`） |
| `<leader>tt` / `<leader>tl` | 异步运行项目测试 / 重跑上次测试（`:AVimTest`） |
| `<leader>ts` / `<leader>tq` | 发送上次测试失败输出（`:AVimTestSend[!]`） / Quickfix 列表给 Agent |
| `<leader>tu` / `<leader>tx` | 打开 UAT 验收清单 + Tester Agent / 切换 `- [ ]` 勾选项（`uat.md` 内生效） |
| `<leader>dr` / `<leader>ds` / `<leader>dl` | 运行调试复现（`:AVimDebugRun[!]`） / 发送复现包 / 发送日志尾部（`:AVimDebugLog`） |
| `<leader>aC` / `<leader>aR` | 编辑 CLI Agent 配置（`:AVimAgentConfig`） / 在配置 Buffer 内一键重启对应 Agent |
| `<leader>aU` | AI 自配置 aVim（`:AVimCustomize`、`:AVimCustomizeVerify`、`:AVimCustomizeRollback[!]`、`:AVimCustomizeEdit`） |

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
  },
  modules = {
    workspace = true,
    plan = true,
    review = true,
    diagnostics = true, -- 传 { lsp = false } 可关闭内置只读 LSP 预设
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

- **`lua/user/init.lua`** — 命令式配置入口，在 `aVim` 初始化**之后**执行（主题配色、自定义键位、autocmd）。
- **`lua/user/plugins/*.lua`** — `lazy.nvim` 插件 Spec、覆写或轻量本地自用插件。

若需在传统 Vim 下编辑项目纯文本工作流文件，仓库附带一份极简基础配置 `vim/vimrc`。

## 许可

MIT
