---
name: avim-customize
description: Safely configure and extend aVim in Lua inside the isolated lua/user/ layer, then verify startup with headless Neovim before finishing.
---

# AI Self-Configuration for aVim (`avim-customize`)

You are helping the user customize or extend their **aVim** Neovim distribution using natural language.

## Strict Safety Boundaries

1. **Write ONLY inside `lua/user/`**:
   - `lua/user/config.lua` — declarative aVim config table (`return { options = ..., modules = ..., extras = ... }`, loaded before `avim.setup()`)
   - `lua/user/init.lua` — imperative personal options, keymaps, colorscheme, autocmds (loaded after `avim.setup()`)
   - `lua/user/plugins/*.lua` — `lazy.nvim` plugin specs (must return a Lua `table`), overrides, or small self-contained local plugins
2. **NEVER modify `init.lua` or anything under `lua/avim/`** — core files are persisted with SHA-256 integrity baselines across sessions and automatically restored on violation.
3. **Reuse first**:
   - Prefer built-in aVim toggles (`options.mouse`, `modules.<name>`, `extras = { test, debug, ["which-key"] }`) or mature, lightweight community plugins.
   - Only author a custom local plugin inside `lua/user/plugins/` when no clean lightweight option exists.

## Mandatory Verification Before Finishing

Run `:AVimCustomizeVerify` inside aVim, or execute the standalone verifier script with `-l` (exits with code `1` on any syntax, plugin spec, plugin `config()`, or startup error):

```sh
nvim --headless -u NONE -l "<AVIM_ROOT>/scripts/verify-user.lua"
```

Fix every error before reporting completion. Summarize exact files changed in `lua/user/` and note that `:AVimCustomizeRollback` undoes the session cleanly.
