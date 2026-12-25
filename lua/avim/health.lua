-- :checkhealth avim
-- Strictly read-only: checks package.loaded and avim.is_enabled() without side-effect require() calls.

local platform = require("avim.core.platform")

local M = {}

local BUILTIN_CLI_AGENTS = { "claude", "codex", "opencode", "pi", "copilot", "agy" }

function M.check()
  local health = vim.health
  local avim = package.loaded["avim"]
  local function enabled(mod_name)
    if avim and type(avim.is_enabled) == "function" then
      return avim.is_enabled(mod_name)
    end
    return package.loaded["avim." .. mod_name] ~= nil
  end

  health.start("aVim Environment")
  if vim.fn.has("nvim-0.13") == 1 then
    health.ok("Neovim " .. tostring(vim.version()) .. " (>= 0.13)")
  else
    health.warn("Neovim " .. tostring(vim.version()) .. " (< 0.13; native filewatcher autoread requires 0.13+)")
  end

  if vim.o.autoread then
    health.ok("'autoread' is enabled")
  else
    health.warn("'autoread' is disabled; external agent edits will not reload automatically")
  end

  local appname = vim.env.NVIM_APPNAME or "nvim"
  if appname == "aVim" then
    health.ok("NVIM_APPNAME=aVim (isolated coexistence mode)")
  else
    health.info("NVIM_APPNAME=" .. appname .. " (use NVIM_APPNAME=aVim for side-by-side coexistence)")
  end
  health.info("config: " .. platform.normalize(vim.fn.stdpath("config")))
  health.info("data:   " .. platform.normalize(vim.fn.stdpath("data")))
  health.info("state:  " .. platform.state_dir_path())

  if avim and avim.user_load_error then
    health.error("lua/user/ (config.lua / init.lua) failed to load: " .. tostring(avim.user_load_error))
  end

  health.start("Core Runtime & Tools")
  local git_exe = platform.resolve_executable("git")
  if git_exe then
    health.ok("git: " .. git_exe)
  else
    health.error("git not found on PATH")
  end

  if package.loaded["lazy"] then
    health.ok("lazy.nvim loaded")
  else
    health.warn("lazy.nvim not loaded (offline fallback mode)")
  end

  local ab = package.loaded["agent-buffer"]
  if ab and type(ab.list) == "function" then
    local running = 0
    for _, item in ipairs(ab.list()) do
      if item.status == "running" then
        running = running + 1
      end
    end
    health.ok(("agent-buffer.nvim loaded (%d running agent(s))"):format(running))
  else
    health.error("agent-buffer.nvim is not loaded")
  end

  if package.loaded["agent-powers"] then
    health.ok("agent-powers.nvim loaded")
  else
    health.info("agent-powers.nvim not loaded")
  end

  if enabled("diagnostics") then
    local diag_mod = package.loaded["avim.review.diagnostics"]
    if diag_mod and type(diag_mod.enabled_servers) == "function" then
      local srvs = diag_mod.enabled_servers()
      if #srvs > 0 then
        health.ok("Read-only LSP enabled: " .. table.concat(srvs, ", "))
      else
        health.info("No built-in LSP server binaries detected on PATH (install e.g. lua-language-server / basedpyright / gopls)")
      end
    end
  else
    health.info("diagnostics module disabled")
  end

  health.start("CLI Agents")
  local found_any = false
  for _, name in ipairs(BUILTIN_CLI_AGENTS) do
    local exe = platform.resolve_executable(name)
    if exe then
      found_any = true
      health.ok(name .. ": " .. exe)
    else
      health.info(name .. ": not found")
    end
  end
  if not found_any then
    health.warn("No built-in CLI Agent executables found on PATH (claude/codex/opencode/pi/copilot/agy)")
  end

  health.start("Workspace, Verification & Configs")
  local ws = enabled("workspace") and package.loaded["avim.workspace"] or nil
  local root = ws and ws.root() or platform.normalize(vim.fn.getcwd())
  health.info("project root: " .. root)
  if ws then
    health.info("plan.md: " .. (vim.fn.filereadable(ws.plan_file(root)) == 1 and "present" or "not present"))
    health.info("uat.md:  " .. (vim.fn.filereadable(ws.uat_file(root)) == 1 and "present" or "not present"))
    health.info("recent projects recorded: " .. tostring(#ws.recent_projects()))
  else
    health.info("workspace module disabled")
  end

  if enabled("test") then
    local test_mod = package.loaded["avim.test"]
    if test_mod and type(test_mod.detect_command) == "function" then
      local detected = test_mod.detect_command(root)
      if detected then
        health.ok("Detected test command: " .. table.concat(detected, " "))
      else
        health.info("No default test runner auto-detected in " .. root .. " (:AVimTest will prompt)")
      end
    end
  else
    health.info("test module disabled")
  end

  health.info(
    ("Optional Extras: neotest=%s, dap=%s, which-key=%s"):format(
      package.loaded["neotest"] and "loaded" or "opt-in",
      package.loaded["dap"] and "loaded" or "opt-in",
      package.loaded["which-key"] and "loaded" or "opt-in"
    )
  )

  if enabled("customize") then
    local cust_mod = package.loaded["avim.customize"]
    if cust_mod then
      local ufiles = cust_mod.user_lua_files()
      if #ufiles == 0 then
        health.info("lua/user/ has no personal overrides yet (run :AVimCustomize to configure with AI)")
      else
        local syn_ok, syn_errs = cust_mod.check_user_syntax()
        if syn_ok then
          health.ok(("lua/user/ syntax OK (%d file(s))"):format(#ufiles))
        else
          health.error(("lua/user/ has %d Lua syntax error(s) — run :AVimCustomizeVerify or :AVimCustomizeRollback"):format(#syn_errs))
        end
      end
    end
  else
    health.info("customize module disabled")
  end

  if enabled("agent_config") then
    local agent_cfg = package.loaded["avim.agent_config"]
    local found_cfg = 0
    if agent_cfg then
      for _, cfg in ipairs(agent_cfg.discover(root)) do
        if cfg.exists then
          found_cfg = found_cfg + 1
          health.ok(("[%s] %s (%s)"):format(cfg.scope, cfg.label, cfg.path))
        end
      end
    end
    if found_cfg == 0 then
      health.info("No CLI Agent config files detected yet")
    end
  else
    health.info("agent_config module disabled")
  end
end

return M
