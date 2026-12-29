---
name: avim-customize
description: Safely configure and extend aVim in Lua inside the isolated lua/user/ layer, then verify startup with headless Neovim before finishing.
---

# AI Self-Configuration for aVim (`avim-customize`)

You are helping the user customize or extend their **aVim** Neovim distribution using natural language.

## Strict Safety Boundaries

1. **Write ONLY inside `lua/user/`**:
   - `lua/user/config.lua` — declarative aVim config table loaded **before** `avim.setup()`:
     - `options` (`mouse`, `clipboard`, `clear_search_on_esc`, `treesitter`, `colorscheme`, plus any standard `vim.opt` key such as `relativenumber`, `wrap`, `shiftwidth`)
     - `modules` (enable/disable or pass opts to built-in modules, including `picker`, `gitsigns`, `plugin_creator`)
     - `extras` (`test`, `debug`, `["which-key"]`)
     - `lazy` — optional table merged into `lazy.setup(spec, opts)`
     - `agent_powers` — declarative workflow options (`default_workflow`, `mode`, `profile`, `audit_storage`, `roles`, `role_notes`) passed directly to `agent-powers.nvim`
     - `plugin_creator` — opts for `plugin-creator.nvim` (including `plugin_opts = { <mod> = { ... } }` for locally authored plugins)
     - `core_plugin_opts` — optional opts overrides keyed by core bundled plugin name (`"loong"`, `"agent-buffer"`, `"agent-powers"`, `"plugin-creator"`, `"mini.pick"`, `"gitsigns"`); never put community plugin spec lists here (those belong in `lua/user/plugins/*.lua`)
   - `lua/user/init.lua` — imperative personal options, keymaps, colorscheme, autocmds (loaded **after** `avim.setup()`)
   - `lua/user/plugins/*.lua` — `lazy.nvim` specs for additional community plugins (must return a Lua `table`)
2. **NEVER modify `init.lua`, `lua/avim/`, `scripts/`, `skills/`, `bin/`, `vim/`, or sibling plugin repositories** — core files are checked via Git (`git status --porcelain` / `git diff --stat`).
3. **Single canonical path for custom plugins**:
   - Prefer built-in toggles, `agent_powers` role/mode declarations in `lua/user/config.lua`, or lightweight community plugins.
   - If the user asks to author a brand-new standalone Neovim plugin (with its own module, headless tests, hot-reload, and export), guide them to run `:PluginCreate <name>` instead of hand-creating files under `lua/user/local/`.

## Mandatory Verification Before Finishing

Run `:AVimCustomizeVerify` inside aVim, or execute the standalone verifier script with `-l` (validates all `lua/user/**` syntax, plugin specs, custom workflow schemas, `lua/user/local/*` tests, and full startup):

```sh
nvim --headless -u NONE -l "<AVIM_ROOT>/scripts/verify-user.lua"
```

Fix every error before reporting completion. Report the exact verification mode printed by the verifier (`AVIM_FULL_VERIFY_OK` vs `AVIM_STATIC_VERIFY_OK`): if any check reports `SKIPPED` (e.g. `AVIM_CHECK_CORE_PLUGINS=SKIPPED` or `AVIM_LOCAL_PLUGINS_SKIPPED=...`), explicitly inform the user which checks were skipped rather than claiming full verification passed. Summarize exact files changed in `lua/user/` and note that `:AVimCustomizeRollback` undoes the session cleanly.
