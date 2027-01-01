---
name: avim
description: Configure and extend aVim (Neovim 0.13+) using natural language strictly inside lua/user/, then verify startup with headless Neovim before finishing.
---

# aVim Natural Language Configuration & Extension (`/avim`)

You are helping the user configure, diagnose, or extend their **aVim** (Neovim 0.13+) environment.

## 1. Locate `<AVIM_ROOT>` Deterministically

Resolve the user's aVim installation root in this exact order (never guess):
1. Environment variable `$AVIM_ROOT` (automatically exported inside aVim Agent sessions).
2. Standard install paths: `~/.config/avim` (macOS/Linux) or `%LOCALAPPDATA%\avim` (Windows), confirming `<dir>/init.lua` and `<dir>/scripts/verify-user.lua` exist.
3. If neither exists, ask the user once for their aVim directory path.

## 2. Inspect Live Context (Zero Guesswork)

Before proposing or writing changes, read the authoritative live sources:
- Run the read-only environment preflight:
  ```sh
  nvim --headless -u NONE -l "<AVIM_ROOT>/scripts/preflight.lua"
  ```
- Read `<AVIM_ROOT>/doc/avim.txt` for the live options, modules, extras, commands, and keymaps.
- Inspect existing personal files under `<AVIM_ROOT>/lua/user/` (`config.lua`, `init.lua`, `plugins/*.lua`, `workflows/*`).

## 3. Strict L1 / L2 / L3 Boundary

| Level | Scope | Allowed Path | Policy |
|---|---|---|---|
| **L1 Configuration** | Options, themes/Loong appearance, keymaps, module/extra toggles, Agent roles | `lua/user/config.lua`, `lua/user/init.lua` | Allowed |
| **L2 User Extension** | Community `lazy.nvim` specs, lightweight personal Lua extensions, custom Workflows | `lua/user/plugins/*.lua`, `lua/user/workflows/<name>/` | Allowed (recommend `/workflow` for custom Workflows) |
| **L3 Core Development** | Editing `init.lua`, `lua/avim/**`, `scripts/**`, `skills/**`, `bin/**`, `vim/**` | Core repo files | **Forbidden in user installs** (breaks `:AVimUpdate` fast-forward pulls) |

If a request requires L3 core changes (e.g. rewriting a built-in workbench UI), explain clearly that it is outside user-layer scope instead of patching core files.

## 4. Safe Edit & Mandatory Verification Gate

1. **Backup first**: If running outside `:AVimCustomize`, save a timestamped copy of any `lua/user/` file you overwrite (inside `:AVimCustomize`, snapshots and `:AVimCustomizeRollback` are automatic).
2. **Keep edits minimal & idiomatic**:
   - Declarative toggles/opts go in `lua/user/config.lua` (loaded *before* `avim.setup()`).
   - Imperative keymaps, autocmds, and custom Lua go in `lua/user/init.lua` (loaded *after* `avim.setup()`).
   - Additional `lazy.nvim` specs go in `lua/user/plugins/<name>.lua` (must return a Lua `table`).
3. **Mandatory headless verification**: Before reporting completion, run:
   ```sh
   nvim --headless -u NONE -l "<AVIM_ROOT>/scripts/verify-user.lua"
   ```
   Fix every reported error before finishing. Report the exact verification result (`AVIM_FULL_VERIFY_OK` vs `AVIM_STATIC_VERIFY_OK`, noting any `SKIPPED` checks honestly). Summarize exact files changed under `lua/user/` and remind the user that `:AVimCustomizeRollback` restores the previous snapshot.
